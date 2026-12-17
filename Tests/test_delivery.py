"""Verify release gates without network, real credentials, or a write token."""
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))
import delivery as d
import reuse

r = d.r


class DeliveryTests(unittest.TestCase):
    def setUp(self):
        base, self.build = d.baseline()
        self.previous = "v" + base
        self.p = d.candidate(self.previous)
        self.tag = "v" + self.p[r.VERSION]
        self.sha = "1" * 40
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.out = Path(tmp.name)

    def test_versions_and_channels(self):
        self.assertEqual(self.p[r.VERSION], r.next_version(self.previous[1:], "patch"))
        self.assertEqual(self.p[r.BUILD], str(self.build + 1))
        self.assertEqual(d.candidate(self.tag)[r.BUILD], str(self.build + 2))
        self.assertTrue(self.p["SUFeedURL"].endswith("/latest/download/appcast-v2.xml"))
        self.assertNotEqual(d.SPEC["sparkleSigningAccount"], self.p["CFBundleIdentifier"])
        self.assertEqual(self.p["SUPublicEDKey"], r.info(r.ROOT)["SUPublicEDKey"])
        for invalid in ["v0.0.0", "v9.0.0", "latest", "v1.2.3\n", "v1.2.3-beta"]:
            with self.assertRaises(ValueError):
                d.candidate(invalid)

    def test_only_push_to_upstream_main_can_publish(self):
        for repo, ref, event in [
            ("fork/app", "refs/heads/main", "push"),
            (r.REPO, "refs/tags/main", "push"),
            (r.REPO, "refs/heads/main", "pull_request_target"),
            (r.REPO, "refs/heads/main", "workflow_dispatch"),
            (r.REPO, "refs/heads/main", "pull_request"),
        ]:
            with self.assertRaises(ValueError):
                d.assert_origin(repo, ref, event, publish=True)
        d.assert_origin(r.REPO, "refs/heads/main", "workflow_dispatch")
        d.assert_origin(r.REPO, "refs/heads/main", "push", publish=True)

    def test_main_must_be_protected_and_current(self):
        with patch.dict(os.environ, GITHUB_REF="refs/heads/main", GITHUB_REPOSITORY=r.REPO,
                        GITHUB_EVENT_NAME="push", GITHUB_SHA=self.sha), \
                patch.object(r, "git", return_value=self.sha), patch.object(r, "api") as api:
            for protected, sha in [(False, self.sha), (True, "2" * 40)]:
                api.return_value = {"protected": protected, "commit": {"sha": sha}}
                with self.assertRaises(ValueError):
                    d.guard()

    def test_retry_must_still_target_an_unpublished_commit(self):
        with patch.object(d, "guard", return_value=self.sha), patch.object(r, "api") as api:
            api.side_effect = [{"tag_name": self.previous}, {"sha": "0" * 40},
                               {"tag_name": self.tag}, {"sha": self.sha}]
            self.assertEqual(d.current_release(), (self.sha, self.previous))
            with self.assertRaisesRegex(ValueError, "already published"):
                d.current_release()

    def fixture(self):
        name, checksum, _ = r.files(self.p[r.VERSION])
        (self.out / name).write_bytes(b"test")
        (self.out / checksum).write_text(f"{r.digest(self.out / name)}  {name}\n")
        (self.out / d.OLD).write_bytes(d.LEGACY.read_bytes())
        channel = ET.Element("channel")
        ET.SubElement(channel, r.SPARKLE + "bundleIdentifier").text = self.p["CFBundleIdentifier"]
        item = ET.SubElement(channel, "item")
        for key, field in [("version", r.BUILD), ("shortVersionString", r.VERSION),
                           ("minimumSystemVersion", "LSMinimumSystemVersion")]:
            ET.SubElement(item, r.SPARKLE + key).text = self.p[field]
        if not r.UNIVERSAL:
            ET.SubElement(item, r.SPARKLE + "hardwareRequirements").text = "arm64"
        ET.SubElement(item, "enclosure", {r.SPARKLE + "edSignature": "fixture", "length": "4",
                                          "url": f"{r.BASE}/releases/download/{self.tag}/{name}"})
        rss = ET.Element("rss")
        rss.append(channel)
        ET.ElementTree(rss).write(self.out / d.FEED)
        return d.verify_set(self.out, self.p)

    def test_no_extra_files_or_tampering(self):
        digests = self.fixture()
        self.assertEqual(len(digests), 4)
        for name in digests:
            path = self.out / name
            original = path.read_bytes()
            path.write_bytes(b"")
            with self.assertRaises((ValueError, ET.ParseError)):
                d.verify_set(self.out, self.p)
            path.write_bytes(original)
        (self.out / "extra.txt").write_text("Must not ship")
        with self.assertRaises(ValueError):
            d.verify_set(self.out, self.p)

    def test_draft_and_mismatch(self):
        digests = self.fixture()
        draft = dict(id=24, draft=True, prerelease=False, tag_name=self.tag, target_commitish=self.sha,
                     assets=[dict(name=n, digest=v, state="uploaded") for n, v in digests.items()])
        with patch.dict(os.environ, SIGNED_DIGEST=d.manifest_digest(digests)), \
                patch.object(d, "guard", return_value=self.sha), \
                patch.object(r, "release_for", return_value=None), \
                patch.object(r, "wait_for_draft", return_value=draft), \
                patch.object(r, "wait_for_latest"), patch.object(r, "gh") as gh, \
                patch.object(r, "run") as run, patch.object(r, "api") as api:
            api.side_effect = [{"tag_name": self.previous}, [], {"tag_name": self.previous}, [],
                               {"sha": self.sha}, {"id": 24}]
            d.publish(self.previous, self.out)
            self.assertIn("--draft", gh.call_args.args)
            self.assertIn("draft=false", run.call_args.args)
            run.reset_mock()
            draft["assets"][0]["digest"] = "changed"
            api.side_effect = [{"tag_name": self.previous}, []]
            with self.assertRaises(ValueError):
                d.publish(self.previous, self.out)
            run.assert_not_called()

    def test_pinned_actions_and_job_boundaries(self):
        wf = r.ROOT / ".github/workflows"
        caller = (wf / "build.yml").read_text()
        release = (wf / "release.yml").read_text()
        for line in (caller + release).splitlines():
            if "uses: actions/" in line:
                self.assertRegex(line, r"@[a-f0-9]{40} ")
        prepare, rest = release.split("\n  sign:\n")
        signing, publish = rest.split("\n  publish:\n")
        self.assertIn("environment: release", signing)
        self.assertNotIn("contents: write", prepare + signing)
        unprivileged, delivery = caller.split("\n  deliver:\n")
        self.assertNotIn("secrets.", prepare + publish + unprivileged)
        self.assertNotIn("environment: release", prepare + publish + caller)
        keys = {"APPLE_P12_BASE64", "APPLE_P12_PASSWORD", "APPLE_TEAM_ID",
                "ASC_KEY_BASE64", "ASC_KEY_ID", "ASC_ISSUER_ID", "SPARKLE_PRIVATE_KEY"}
        passed = delivery.split("    secrets:\n")[1].split("    with:\n")[0]
        expected = {key + ": ${{ secrets." + key + " }}" for key in keys}
        self.assertEqual({line.strip() for line in passed.splitlines()}, expected)
        self.assertEqual({line.strip() for line in signing.splitlines() if "secrets." in line}, expected)
        declared = prepare.split("    secrets:\n")[1].split("    inputs:\n")[0]
        self.assertEqual(set(declared.split("        required: true\n")), {""} | {"      " + k + ":\n" for k in keys})
        self.assertIn("github.event_name == 'push'", publish)
        self.assertIn("vars.ZEN_AUTO_RELEASE == 'true'", publish)
        self.assertIn(r.REPO, caller)
        self.assertNotIn("pull_request_target", caller)
        self.assertNotIn("secrets: inherit", caller)


class ReuseTests(unittest.TestCase):
    def setUp(self):
        self.sha, self.tree = "1" * 40, "2" * 40
        self.pr = dict(number=42, merged_at="today", merge_commit_sha=self.sha, base={"ref": "main"},
                       head={"repo": {"full_name": r.REPO}, "sha": "3" * 40})
        self.run_info = dict(id=37, event="pull_request", head_sha=self.pr["head"]["sha"],
                             head_repository=self.pr["head"]["repo"].copy(),
                             status="completed", conclusion="success", head_commit={"tree_id": self.tree})
        self.artifacts = [dict(name=f"settings-{label}-pr42-{self.tree}-{i+1}", expired=False)
                          for i, label in enumerate(sorted(reuse.RUNNERS))]

    def result(self):
        replies = [[self.pr], {"workflow_runs": [self.run_info]}, {"artifacts": self.artifacts}]
        with patch.object(r, "api", side_effect=replies):
            return reuse.verified_run(self.sha, self.tree)

    def test_reuse_only_the_merged_pull_request(self):
        self.assertEqual(self.result(), 37)
        for key, value in (("merged_at", None), ("merge_commit_sha", "0" * 40),
                           ("base", {"ref": "feature"}), ("head", {"repo": {"full_name": "fork/app"}})):
            with self.subTest(key=key), patch.dict(self.pr, {key: value}):
                self.assertIsNone(self.result())
        for key, value in (("event", "push"), ("status", "in_progress"), ("conclusion", "failure"),
                           ("head_sha", "0" * 40), ("head_commit", {"tree_id": "0" * 40}),
                           ("head_repository", {"full_name": "fork/app"})):
            with self.subTest(key=key), patch.dict(self.run_info, {key: value}):
                self.assertIsNone(self.result())

    def test_complete_platform_coverage_for_the_tested_tree(self):
        for item in self.artifacts:
            for field in ({"expired": True}, {"name": item["name"].replace("pr42", "pr41")},
                          {"name": item["name"].replace(self.tree, "0" * 40)}):
                with patch.dict(item, field):
                    self.assertIsNone(self.result())
        self.artifacts.pop()
        self.assertIsNone(self.result())

    def test_unavailable_or_incomplete_evidence_runs_all_checks(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "output"
            output.touch()
            with patch.dict(os.environ, GITHUB_OUTPUT=str(output)), \
                    patch.object(d, "guard", return_value=self.sha), patch.object(r, "git", return_value=self.tree), \
                    patch.object(r, "api", side_effect=[[], [{}], subprocess.CalledProcessError(1, "gh")]):
                for _ in range(3):
                    reuse.main()
                self.assertEqual(output.read_text(), "")
                with patch.object(reuse, "verified_run", return_value=37):
                    reuse.main()
                self.assertEqual(output.read_text(), "verified=true\n")

    def test_required_matrix_and_partial_retries(self):
        workflows = r.ROOT / ".github/workflows"
        build = (workflows / "build.yml").read_text()
        self.assertEqual(set(re.findall(r"runner: ([\w-]+), major:", build)), reuse.RUNNERS)
        self.assertIn("push:\n    branches: [main]\n  pull_request:", build)
        self.assertIn("github.event.pull_request.number || 0", build)
        self.assertIn("steps.source.outputs.tree", build)
        self.assertIn("needs.reuse.outputs.verified != 'true'", build)
        self.assertIn("needs.reuse.result == 'success' && needs.reuse.outputs.verified == 'true'", build)
        release = (workflows / "release.yml").read_text()
        prepare, rest = release.split("\n  sign:\n")
        sign, publish = rest.split("\n  publish:\n")
        self.assertLess(sign.index("ci/delivery.py before-sign"), sign.index("run: ci/sign.sh"))
        for producer, consumer, job in [(prepare, sign, "prepare"), (sign, publish, "sign")]:
            self.assertIn("artifact: ${{ steps.upload.outputs.artifact-id }}", producer)
            self.assertIn("retention-days: 7", producer)
            download = consumer.split("actions/download-artifact@", 1)[1].split("\n      - ", 1)[0]
            self.assertIn("artifact-ids: ${{ needs." + job + ".outputs.artifact || '0' }}", download)
            self.assertNotIn("github.run_attempt", download)
            self.assertIn("needs." + job + ".outputs.digest", consumer)
            self.assertIn("actions: read", consumer)


if __name__ == "__main__":
    unittest.main()
