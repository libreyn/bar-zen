"""Stage and verify a draft from the tested commit before publishing."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import sys
import tempfile
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import release as r

LEGACY = ROOT / "ci/legacy.xml"
LEGACY_HASH = "5e773ab4ed5cb8873cd3262701af3690105182d334a1157a44bf41dfb0cdfc54"
FEED = "appcast-v2.xml"
OLD = "appcast.xml"
SPEC = json.loads((ROOT / "ZenApp.json").read_text())
check = r.require


def baseline():
    check(r.digest(LEGACY) == LEGACY_HASH, "Previous signed feed changed")
    channel = ET.parse(LEGACY).find("channel")
    check(channel.findtext(r.SPARKLE + "bundleIdentifier") == SPEC["sparkleSigningAccount"],
          "Unexpected legacy identity")
    item = channel.find("item")
    return item.findtext(r.SPARKLE + "shortVersionString"), int(item.findtext(r.SPARKLE + "version"))


def candidate(previous):
    base, build = baseline()
    check(previous.startswith("v"), "Expected a release tag")
    version = r.next_version(previous[1:], "patch")
    check(version.rsplit(".", 1)[0] == base.rsplit(".", 1)[0], "Review the new version series")
    delta = int(version.split(".")[-1]) - int(base.split(".")[-1])
    check(delta > 0, "Refuse a version rollback")
    p = r.info(ROOT)
    check(p["CFBundleIdentifier"] == SPEC["bundleID"] and SPEC["repository"] == r.REPO,
          "Unexpected application identity")
    p[r.VERSION] = version
    p[r.BUILD] = str(build + delta)
    p["SUFeedURL"] = f"{r.BASE}/releases/latest/download/{FEED}"
    return p


def assert_origin(repo, ref, event, publish=False):
    check(repo == r.REPO and ref == "refs/heads/main", "Release restricted to upstream main")
    check(event == "push" or (event == "workflow_dispatch" and not publish), "Wrong event")


def guard(publish=False):
    e = os.environ
    assert_origin(e["GITHUB_REPOSITORY"], e["GITHUB_REF"], e["GITHUB_EVENT_NAME"], publish)
    sha = e["GITHUB_SHA"]
    check(re.fullmatch("[a-f0-9]{40}", sha) and r.git("rev-parse", "HEAD") == sha, "Wrong checkout")
    branch = r.api("branches/main")
    check(branch["protected"], "Restore protection on main before a release")
    check(branch["commit"]["sha"] == sha, "A newer main commit superseded this run")
    return sha


def current_release():
    sha = guard()
    previous = r.api("releases/latest")["tag_name"]
    check(r.api("commits/" + previous)["sha"] != sha, "Commit already published")
    return sha, previous


def plan():
    sha, previous = current_release()
    p = candidate(previous)
    print(f"Preparing {r.APP} {p[r.VERSION]} ({p[r.BUILD]}) from {sha}")
    with open(os.environ["GITHUB_OUTPUT"], "a") as out:
        print(f"previous={previous}", file=out)


def prepare(previous, output):
    p = candidate(previous)
    # Change only the disposable checkout. No version commits or pushes to main.
    with tempfile.TemporaryDirectory() as tmp:
        src = Path(tmp)
        r.git("checkout-index", "--all", f"--prefix={src}/")
        (src / "Info.plist").write_bytes(plistlib.dumps(p, sort_keys=False))
        r.run("./build.sh", "dev", cwd=src)
        check((src / "Package.resolved").read_bytes() == (ROOT / "Package.resolved").read_bytes(),
              "Dependencies changed during build")
        app = src / ("dist/dev" if r.UNIVERSAL else "dist") / (r.APP + ".app")
        validate_app(app, p)
        r.verify_licenses(src, app / "Contents/Resources")
        output.mkdir(exist_ok=False)
        r.run("ditto", "-c", "-k", "--keepParent", app, output / "candidate.zip")


def validate_app(app, p):
    check(plistlib.loads((app / "Contents/Info.plist").read_bytes()) == p, "Wrong app metadata")
    archs = r.run("lipo", "-archs", app / "Contents/MacOS" / r.APP, capture=True).split()
    check(set(archs) == ({"arm64", "x86_64"} if r.UNIVERSAL else {"arm64"}), "Wrong slices")
    r.run("codesign", "--verify", "--strict", "--deep", "--all-architectures", app)


def validate_dmg(dmg, p):
    r.run("hdiutil", "verify", "-quiet", dmg)
    r.run("ci/notarize.sh", "verify-image", dmg)
    with tempfile.TemporaryDirectory() as folder:
        app = Path(folder) / (r.APP + ".app")
        r.run("hdiutil", "attach", "-readonly", "-nobrowse", "-quiet", "-mountpoint", folder, dmg)
        try:
            validate_app(app, p)
            r.run("ci/notarize.sh", "verify-app", app)
        finally:
            r.run("hdiutil", "detach", "-quiet", folder)


def verify_set(folder, p):
    name, checksum, _ = r.files(p[r.VERSION])
    names = {name, checksum, OLD, FEED}
    check({x.name for x in folder.iterdir()} == names, "Incomplete or unexpected assets")
    check(all((folder / x).is_file() and not (folder / x).is_symlink() for x in names), "Invalid asset")
    check(r.digest(folder / OLD) == LEGACY_HASH, "Legacy feed mismatch")
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        for item in (name, checksum, FEED):
            shutil.copyfile(folder / item, root / (OLD if item == FEED else item))
        r.verify(root, p)
    return {item: "sha256:" + r.digest(folder / item) for item in names}


def manifest_digest(digests):
    return hashlib.sha256(json.dumps(digests, sort_keys=True).encode()).hexdigest()


def draft_ok(draft, tag, sha, expected):
    check(draft["draft"] and not draft["prerelease"] and draft["tag_name"] == tag
          and draft["target_commitish"] == sha, "Wrong draft or target")
    check(len(draft["assets"]) == len(expected) and
          {a["name"]: a["digest"] for a in draft["assets"] if a["state"] == "uploaded"} == expected,
          "GitHub draft asset verification failed")


def publish(previous, folder):
    sha = guard(publish=True)
    p = candidate(previous)
    tag = "v" + p[r.VERSION]
    digests = verify_set(folder, p)
    check(manifest_digest(digests) == os.environ["SIGNED_DIGEST"], "Signed artifact changed")
    check(r.api("releases/latest")["tag_name"] == previous, "New release already available")
    check(not r.release_for(tag), "Existing release or draft requires inspection")
    check(not r.api("git/matching-refs/tags/" + tag), "Tag already exists")
    r.gh("create", tag, "--draft", "--target", sha, "--title", f"{r.APP} {p[r.VERSION]}",
         "--generate-notes", "--notes", "Developer ID signed and notarized. Users of the former bundle ID "
         "must quit the previous app and install this DMG once. Check Accessibility and login settings.",
         *(folder / name for name in sorted(digests)))
    draft = r.wait_for_draft(tag, sha, assets=digests)
    draft_ok(draft, tag, sha, digests)
    guard(publish=True)
    check(r.api("releases/latest")["tag_name"] == previous, "Release changed during upload")
    check(not r.api("git/matching-refs/tags/" + tag), "Conflicting tag appeared")
    r.run("gh", "api", "--method", "PATCH", f"repos/{r.REPO}/releases/{draft['id']}",
          "-F", "draft=false", "-f", "make_latest=true", "--silent")
    r.wait_for_latest(previous, tag, sha)
    check(r.api("commits/" + tag)["sha"] == sha, "Published tag mismatch")
    check(r.api("releases/latest")["id"] == draft["id"], "Check the latest release")


if __name__ == "__main__":
    action = sys.argv[1]
    previous = os.environ.get("PREVIOUS", "")
    tmp = Path(os.environ["RUNNER_TEMP"])
    if action == "plan":
        plan()
    elif action == "before-sign":
        check(current_release()[1] == previous, "Release changed since packaging")
    elif action == "prepare":
        prepare(previous, tmp / "unsigned")
    elif action == "filename":
        print(r.files(candidate(previous)[r.VERSION])[0])
    elif action == "inspect":
        validate_app(tmp / "image" / (r.APP + ".app"), candidate(previous))
    elif action == "validate":
        p = candidate(previous)
        validate_dmg(tmp / "final" / r.files(p[r.VERSION])[0], p)
    elif action == "digest":
        digest = manifest_digest(verify_set(tmp / "final", candidate(previous)))
        with open(os.environ["GITHUB_OUTPUT"], "a") as out:
            print(f"digest={digest}", file=out)
    elif action == "verify":
        verify_set(tmp / "final", candidate(previous))
    elif action == "publish":
        publish(previous, tmp / "final")
    else:
        raise SystemExit("Unsupported release operation")
