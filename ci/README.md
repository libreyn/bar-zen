# Releasing from protected main

The release path starts disabled. A maintainer enables it only after a successful signed rehearsal. Once enabled, any accepted push to main, including a documentation change, can produce a public patch. Review workflows, scripts, source and dependency changes as release-critical. Keep write access restricted and protect the maintainer account with a passkey or strong two-factor authentication.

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

## Rehearsal and activation

1. Merge the reviewed workflow via PR with automation disabled. From Actions, manually run the build workflow on main and select **Sign and verify main without publishing**. This submits a real DMG to Apple. Manual dispatch never publishes.
2. Check the candidate version, signing identity, notarization, Gatekeeper assessment, architectures and both Sparkle signatures. Inspect the verified artifact. Test the first upgrade with disposable data on a dedicated Mac. The old bundle ID requires a one-time manual install.
3. To allow future merges to publish, set the **repository variable** `ZEN_AUTO_RELEASE` to `true` under Settings → Secrets and variables → Actions → Variables. Do not set it on the environment. Delete the variable to stop future releases. Cancel any already running release separately.
4. Merge a normal PR. The build matrix must pass on the tested tree. A fresh macOS runner packages the tested commit without secrets. The caller explicitly forwards only the seven required secret names. Only the signing job selects the release environment. Its runner checks the archive hash and Apple Developer ID G2 fingerprint, imports the intermediate and signing identity into a temporary keychain, signs nested code, submits the DMG, staples the ticket, checks Gatekeeper and signs the update. Only the final Ubuntu job gets write permission. It verifies the manifest digest and the four draft asset digests before publishing.

## CI and delivery

- Pull requests run the full platform matrix. A newer commit cancels the previous PR run. Branch pushes do not start a duplicate build. Use **Run workflow** for a branch without a PR.
- For an automatic release, a read-only Ubuntu job checks the merged PR, its successful workflow run, and the Git tree IDs of both the PR head and every tested checkout. It reads the names of the UI artifacts, without downloading PR content. Forks, changed trees, expired evidence and lookup failures fall back to the full matrix on main. Manual dispatch always runs the full matrix.
- Release builds always use a fresh checkout of protected main. The two Mac jobs keep packaging separate from signing. The Ubuntu publish job verifies the signed files before creating a release.

## Versions and recovery

- The latest stable release tag is authoritative. Each new release increments its patch and the corresponding Sparkle build number relative to the frozen legacy feed. The release checkout changes its Info.plist in temporary storage. Tags point to the tested commit. The source plist stays at its development baseline. Review the version policy before changing the major or minor series.
- The old signed appcast.xml is preserved byte for byte. The packaged app uses appcast-v2.xml on the same repository with the existing product key. Keep the older releases and redirect available. The two feeds target different bundle IDs.
- Releases are serialized. A newer main SHA supersedes a pending older one. Re-running a published SHA, a conflicting tag, changed main, missing credentials, an invalid signature or an unexpected file stops publication. Check Apple history before resubmitting after a timeout. Inspect any existing draft manually. Never force a tag, replace a key or overwrite a published asset. Before signing, the workflow rechecks protected main and the previous release.

### Retrying after runner shortages

Use **Re-run failed jobs** on the same workflow run. Each consumer requests the immutable artifact ID from its successful producer and checks its digest. Both artifacts are retained for seven days.

| Failure | Recovery |
| --- | --- |
| Signing runner unavailable | Retry signing using the existing unsigned archive. |
| Publishing runner unavailable | Retry publication using the existing signed assets. |
| Artifact expired or missing | Check main, the latest release, drafts, tags and any Apple submission before rerunning the producer and dependent jobs. |

## Local checks

- Run `python3 -B Tests/test_delivery.py` and `python3 -B Tests/test_release.py` for local policy tests. Signing jobs never run untrusted PR builds. A malicious change merged into the release workflow could still access environment secrets. Rotate affected credentials if a maintainer account or release job is compromised.
