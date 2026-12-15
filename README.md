<p align="center"><img src="Resources/AppIcon.png" width="108" alt="BarZen icon"></p>
<h1 align="center">BarZen</h1>
<p align="center">A quieter menu bar for macOS.</p>
<p align="center">macOS 15 and 26 · Apple silicon · English · GPL-3.0-only</p>

Move selected menu bar apps into a compact panel and open their own menus from there. BarZen uses an English interface. It targets macOS 15 and 26, with hands-on testing on macOS 15.1 on Apple silicon. macOS 27 hiding is disabled.

## Download and install

[Download BarZen 0.6.1 for Apple silicon](https://github.com/libreyn/bar-zen/releases/download/v0.6.1/BarZen-0.6.1-arm64.dmg) · [SHA-256 checksum](https://github.com/libreyn/bar-zen/releases/download/v0.6.1/BarZen-0.6.1-arm64.dmg.sha256) · [All releases](https://github.com/libreyn/bar-zen/releases)

1. Open the DMG, drag BarZen into Applications, then launch it from Applications. Quit any previous version before replacing it.
2. Releases through v0.6.1 are ad hoc signed and have no Apple notarization. If macOS blocks an older release, verify the download and use **System Settings → Privacy & Security → Open Anyway** if you trust the app.

3. Allow BarZen in System Settings → Privacy & Security → Accessibility. This lets it move and click status items. No Screen Recording permission is needed. Replacing an ad hoc build can require removing and adding the app again in Accessibility.
4. Right-click BarZen and choose **Settings…**, or click the sliders in its popover. The separate settings window always opens on **Layout**. Drag icons between **Menu Bar** and **Hidden**, or right-click an icon to move it. Drop onto a neighbor to reorder. The BarZen button stays in the menu bar and can be used as an ordering reference. Click the status icon to open the hidden grid.
5. Click a tile to open its app’s menu. Right-click for secondary actions, individual items and **Restore to Menu Bar** to put the app back. Drag tiles within the panel to reorder them.

Adjust icon size in **Layout**. Open **System** for login, Accessibility and updates. Press Esc to dismiss the panel. Relaunch BarZen from Finder to reopen it if its icon is out of reach.

## Updates

Install the latest DMG manually if upgrading from a version before 0.4.0. Starting with 0.4.0, [Sparkle](https://sparkle-project.org/) checks GitHub Releases daily and downloads verified updates for installation when you quit. You may also be prompted to restart. Use **Auto Update** to disable scheduled checks and downloads, or **Check Now** to check manually. An update can still require renewing Accessibility access.

## Build from source

With Xcode 15.4 or newer installed, run the following commands. The app and disk image in `dist/` target the build machine’s architecture. Set `SIGN_IDENTITY` to use your own signing identity.

```sh
git clone https://github.com/libreyn/bar-zen.git
cd bar-zen
swift test
./build.sh
```

### Test a running build

See the [end-to-end test guide](Tests/E2E.md) for Smoke, Full and individual cases. Use `./Tests/Live/status-item.sh --fixture` for a temporary icon with its own menu.

On a Mac with BarZen running and at least one icon hidden, run `./Tests/Live/status-item.sh` from the repository root. Leave the menu bar alone for about 20 seconds. A temporary app adds and removes a checkmark icon three times. The test verifies that the new icon appears, previously hidden icons stay hidden, and visible icons stay visible. It makes no preference changes. A failed run on an older version may require **Resume Hiding**.

Forks must replace the feed URL, download base, bundle ID and public key before distributing builds.

### Shared interface

Left-click opens the hidden icon grid. Right-click or Control-click opens the menu. Press ⌘, from the panel or choose **Settings…**. Each settings session starts on **Layout** and ends with **System**. Press Escape to dismiss the panel without selecting anything.

The app pins [ZenKit](https://github.com/libreyn/zen-kit) in Swift Package Manager. Follow the [design conventions](https://github.com/libreyn/zen-kit/blob/0.1.0/DESIGN.md) for shared controls and icon exports. Product behavior stays in this repository. See [ZenApp.json](ZenApp.json) and [the light and dark settings snapshots](Tests/References).

Run `swift test` for the logic and offscreen UI tests. CI compares snapshots on macOS 15. Run `python3 -B .build/checkouts/zen-kit/Tools/verify_app.py` after resolving dependencies to check metadata, the icon master and tracked text. [Device E2E](Tests/E2E.md) is separate.

### Release automation

Use an Apple silicon Mac with Xcode, Python 3.9+, Git and the matching Sparkle key in the login Keychain. Start from a clean feature branch containing the latest `origin/main`.

```sh
./release.py patch
```

This local rehearsal uses a temporary copy of tracked files, runs the release tests and both Swift test configurations, and checks the DMG, app metadata, architecture, licenses, checksum and Sparkle signatures. It creates development artifacts under `dist/releases/` without submitting to Apple or publishing. Do not distribute these files.

For Apple distribution, install the Developer ID Application certificate and private key in the signing Mac’s Keychain. Use the same team across releases. Create a [notarytool Keychain profile](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) once. Enter credentials interactively and keep them out of Git and CI.

```sh
security find-identity -v -p codesigning
xcrun notarytool store-credentials zen-suite
export SIGN_IDENTITY='Developer ID Application: Your Name (ABCDE12345)'
export NOTARY_PROFILE='zen-suite'
./release.py patch --notarize
```

Replace the example identity with the full certificate name. The last command **uploads the DMG to Apple** without publishing to GitHub. It signs Sparkle’s helpers, the framework and the app with hardened runtime and secure timestamps, signs the DMG, waits for acceptance, staples the ticket and checks Gatekeeper. The checksum and Sparkle signatures cover the stapled DMG. If Apple rejects it, inspect the submission with `xcrun notarytool log SUBMISSION_ID --keychain-profile "$NOTARY_PROFILE"`.

For a public release, authenticate GitHub CLI with push and release access, check your Git author and prepare English Markdown notes outside the checkout. Run **one** command with the intended version. Use `patch`, `minor`, `major` or a higher stable `X.Y.Z`.

```sh
./release.py patch --publish --notes /path/to/notes.md
```

Publication always builds and notarizes a fresh candidate, commits only the version metadata and README, pushes the current branch and waits for its GitHub build. It verifies a draft by downloading all three assets, fast-forwards `main`, publishes the latest stable release and checks the public downloads. It never force-pushes or overwrites an asset. If interrupted after the version commit, keep the same branch and use the printed `./release.py --publish --resume DIR` command. Resume rechecks the saved image and mounted app with the configured signing team. Check any reported tag, draft or branch mismatch before retrying. Keep private keys out of Git.

## Recovery

Press **Control + Option + Command + H** to expand the bar and pause hiding. Choose **Resume Hiding** to resume. If an older version paused hiding after a display change, choose **Resume Hiding** once after updating. If that shortcut cannot register, BarZen leaves hiding off. Use one menu bar manager at a time.

The divider belongs to BarZen and disappears if the process exits. After an unexpected exit, reopen BarZen to start paused and attempt to return previously moved items to their neighbors. Screen space, missing apps and changed window IDs can prevent exact restoration. Hold Command and drag items in the menu bar to adjust positions manually.

## Scope and limitations

- BarZen manages third-party app icons grouped by bundle identifier. The layout editor automatically discovers Control Center menu extras with distinct Accessibility identifiers and matching status windows. Choices are saved per module. Enable a missing module in macOS menu bar settings first. The clock, Control Center button, protected indicators and items without a usable identifier are excluded. Some modules only appear while active. Panel icons are static symbols or app icons and do not show live status.
- A status item acts as a spacer. BarZen requests Command-drags with Quartz events, checks placement and folds only after verifying the boundary. Event routing depends on undocumented macOS window behavior and can change with OS updates.
- Opening a tile temporarily brings just that item next to BarZen while the divider stays folded. BarZen tries the Accessibility press action first for primary menus. Synthetic mouse events briefly mask and restore the pointer. A small shift is still possible, particularly on multi-display setups. BarZen tracks windows belonging to the app to estimate when its menu closes. Apps with unusual popovers may behave differently. Use the recovery shortcut if needed.
- Menu bar space, multiple displays, full-screen apps and automatic menu bar hiding can affect item placement. After wake or display changes, BarZen waits for the bar to settle and reapplies your choices unless paused. The first manual visible reorder or drag back to the bar saves the relative order of managed icons. The editor omits unmanaged items, so spacing and absolute positions may vary.
- If a new app starts behind the folded divider, BarZen brings its icon into view without unfolding the other icons. When a move fails, BarZen leaves that item visible and continues when possible. An unknown item on the hidden side triggers a fresh divider and rescan. If the boundary still cannot be verified, hiding pauses to keep other icons accessible. BarZen can retry up to twice after two matching, safe scans. A manual pause stays in effect until you resume.
- Choices, order and recovery metadata stay in local preferences. BarZen has no accounts or analytics. Update checks and downloads contact GitHub Releases.

## License

Starting with v0.6.1, BarZen is licensed under the [GNU General Public License, version 3 only](LICENSE) (`GPL-3.0-only`). Earlier releases through v0.6.0 retain their MIT terms. The [notices](NOTICE) preserve the original copyright and permission notice.

For the corresponding source, open the [release for your version](https://github.com/libreyn/bar-zen/releases) and download **Source code (zip)** or **Source code (tar.gz)**. The app includes the license and notices for BarZen, ZenKit and Sparkle in `Contents/Resources`.

---

Made by [Libreyn](https://github.com/libreyn) · *Software should be as free as rain.*
