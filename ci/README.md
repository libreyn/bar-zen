# Releasing from protected main

## One-time setup

1. Require a PR, resolved conversations and the three existing GitHub Actions matrix checks on main, including for administrators. Disable force pushes, deletion and direct pushes. For a solo maintainer zero external approvals allows merging your own PR. Require independent review if other people gain write access.
2. Use an environment named `release` with only the branch `main` permitted. Do not add a tag pattern. Keep default workflow permissions read-only. Leave the repository variable `ZEN_AUTO_RELEASE` unset during setup.
3. Review the release code on main. In this repository's **Settings → Environments → release** add the seven environment secrets below. Use a trusted Mac, the matching existing signing identity and the correct product key. Never put private values in Git, logs, a chat or a shell command argument.

| Environment secret | Value |
| --- | --- |
| APPLE_P12_BASE64 | Base64 of a password-protected Developer ID Application certificate and private key exported as a single .p12 |
| APPLE_P12_PASSWORD | Export password for that file |
| APPLE_TEAM_ID | Ten-character Apple developer team identifier |
| ASC_KEY_BASE64 | Base64 of the App Store Connect team API .p8 key authorized for notarization |
| ASC_KEY_ID | API key ID |
| ASC_ISSUER_ID | Team API issuer UUID |
| SPARKLE_PRIVATE_KEY | Contents of the existing product's Sparkle export, without a second base64 encoding |

The local notarytool profile stays on your Mac. Choose a dedicated team API key with only the necessary access. On a trusted checkout compare the repository and public key before entering anything. Example commands for GitHub CLI follow. Set P12 and P8 to the local file paths. The other four values use hidden prompts.

~~~sh
set -euo pipefail
repo=$(plutil -extract repository raw ZenApp.json)
test "$(gh repo view --json nameWithOwner --jq .nameWithOwner)" = "$repo"
echo "$repo"
gh secret set APPLE_P12_BASE64 --repo "$repo" --env release < <(base64 < "$P12" | tr -d '\n')
gh secret set ASC_KEY_BASE64 --repo "$repo" --env release < <(base64 < "$P8" | tr -d '\n')
for field in APPLE_P12_PASSWORD APPLE_TEAM_ID ASC_KEY_ID ASC_ISSUER_ID; do
    gh secret set "$field" --repo "$repo" --env release
done
~~~

Use the exact `sparkleSigningAccount` in ZenApp.json. Never generate a replacement. The following optional Bash example uses the pinned Sparkle tool from a trusted, resolved checkout. It exports this app's key only for the duration of the upload. Run it yourself once per product, only after verifying the target.

~~~bash
(
    set -euo pipefail
    umask 077
    repo=$(plutil -extract repository raw ZenApp.json)
    test "$(gh repo view --json nameWithOwner --jq .nameWithOwner)" = "$repo"
    account=$(plutil -extract sparkleSigningAccount raw ZenApp.json)
    tool=.build/artifacts/zen-kit/Sparkle/bin/generate_keys
    test "$("$tool" --account "$account" -p)" = "$(plutil -extract SUPublicEDKey raw Info.plist)"
    tmp=$(mktemp -d)
    trap 'rm -f "$tmp/update-key"; rmdir "$tmp"' EXIT
    "$tool" --account "$account" -x "$tmp/update-key"
    gh secret set SPARKLE_PRIVATE_KEY --repo "$repo" --env release < "$tmp/update-key"
)
~~~

## Manual release

A merge never publishes an app. Run the local checks while developing. Draft PRs run only macOS 15 for early feedback. Marking the PR ready for review starts macOS 15, macOS 26 and Xcode 27. Subsequent pushes to a ready PR repeat the full matrix. All three checks remain required for merge. Converting back to draft cancels the active PR run and returns to the single image. Manual tests still run the full matrix.

A release reuses the successful checks only when the Git tree of each tested checkout matches the current protected main. Otherwise it runs the full matrix. No PR archive is used to build the app.

1. Open Actions and run the build workflow on main. Select **rehearse**, the desired patch, minor or major increment, and the latest stable tag including its v prefix. For unattended use supply the expected main SHA. The default **test** operation has no release authority.
2. Confirm the signing job passed. Rehearsal builds a fresh archive, verifies the digest on an isolated signing Mac, notarizes the disk image, checks Gatekeeper and signs the feed and update. It does not publish. Record the run ID from the Actions URL.
3. Run **publish** with that ID, the same main commit, previous tag and bump. A Linux job checks the successful signing run and manifest, verifies the four draft assets and promotes the rehearsed files. It refuses stale commits, changed tags, existing drafts or releases, mismatched versions and expired artifacts.
4. Confirm the public tag, checksum, stapled ticket, Gatekeeper assessment, Sparkle signatures and website links. A new release requires a new commit.

The legacy signed feed stays frozen. The new bundle uses appcast-v2.xml and its existing signing key. Marketing versions increase independently per app. Sparkle builds preserve the previous patch sequence, reserving 1,000 patch slots per minor and 1,000 minors per major. No version commit is needed.

## Recovery

- Re-run failed jobs for runner shortages. Signing reuses the exact uploaded candidate ID and digest. Inspect Apple submission history before repeating a timed-out submission.
- Publish only a successful rehearsal of the same SHA. The artifact expires after seven days. If absent, rehearse again. If a draft or tag exists, inspect it before recovery. Never force a tag or overwrite a published asset.
- For a regression, merge a fix or revert and ship a higher version. Do not downgrade the feed.
- Run the two local suites with `python3 -B Tests/test_delivery.py` and `python3 -B Tests/test_release.py`. Keep the app check and release workflow pinned to the same reviewed zen-workflows commit.

## Optional Zen Suite plugin

After the standalone workflow finishes, the separate **Zen Suite plugin** workflow
checks for a successful publication on main. It builds the exact released commit
using an immutable Zen Suite SDK revision, signs and notarizes the module in
this repository's release environment, then verifies it on a clean Mac before
adding one API 1 arm64 dylib to the same release. The standalone job does not
wait for this workflow. The plugin has no Sparkle key and cannot replace an
existing asset. A failure leaves standalone downloads and updates untouched.

For an initial backfill or retry, dispatch **Zen Suite plugin** on main. It
selects only the latest published stable release. Confirm its tag and SHA first.
An existing plugin is a no-op. A changed SDK requires a new reviewed pin.
