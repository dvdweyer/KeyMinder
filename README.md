# KeyMinder

A macOS menu bar app that instantly shows the keyboard shortcuts of whichever app you're currently using, grouped by menu.

## Why KeyMinder?

Instead of hunting through menus to find shortcuts, KeyMinder pops up a clean overview of every keyboard shortcut in the frontmost app — triggered by a global hotkey (default ⌥⌘K) or a double-tap of a modifier key, dismissed the same way. Type to filter the list instantly, or hold/toggle modifier keys (⌃ ⌥ ⇧ ⌘) to filter by exact modifier combination. When all shortcuts fit on screen without scrolling, non-matching rows dim in place instead of collapsing, keeping the layout stable.

Pin frequently used shortcuts as favourites (hover a row for the star button) and filter to them instantly with the ★ header button. Suppress noisy commands globally or per-app with Ignored Commands in Settings → Advanced. Use the gear button in the popup header to jump straight to Settings.

KeyMinder checks for updates automatically and notifies you when a new version is available. Use "Check for Updates…" in the right-click context menu to check manually.

## Requirements

- macOS 14 (Sonoma) or later
- Accessibility permission (required to read other apps' menus); on macOS 27.3 or later this is System & App Protection Override, and the setup assistant shows how to grant it

## Languages

KeyMinder is fully localized. The interface adapts automatically to your Mac's system language:

Arabic, Bengali, Danish, Dutch, English, Finnish, French, German, Hebrew, Hindi, Indonesian, Italian, Japanese, Korean, Norwegian, Polish, Portuguese (Brazil and Portugal), Russian, Simplified Chinese, Spanish, Swedish, Thai, Traditional Chinese, Turkish, and Vietnamese.

## Why not on the App Store?

KeyMinder reads other apps' menus via the macOS Accessibility API. This is fundamentally incompatible with the App Store's mandatory App Sandbox — no entitlement exists to re-open this capability inside the sandbox. The same constraint applies to similar tools like KeyCue and Shortcat.

KeyMinder is distributed as a notarized Developer ID build.

## Installation

Download KeyMinder from [keyminder.app](https://keyminder.app/) or install it with Homebrew.

```bash
brew install --cask dvdweyer/tap/keyminder
```

## Uninstalling

Quit KeyMinder and move it from Applications to the Trash. For a Homebrew installation, run `brew uninstall --cask --zap keyminder` to remove the app and its cask-listed files. Remove KeyMinder from Accessibility or System & App Protection Override in System Settings → Privacy & Security.

## Building from source

Open `KeyMinder.xcodeproj` in Xcode 16 or later and build with ⌘B. See [Contributing](CONTRIBUTING.md) for signing and testing.

**Important:** do not build into the project folder if it lives in iCloud Drive — build products acquire iCloud extended attributes that cause codesign to fail. Build to the default DerivedData location or `/tmp`.

## Installing a development build

After building, copy to `/Applications` before granting Accessibility permission — macOS TCC does not register apps run from DerivedData or `/tmp`. On first launch a welcome wizard guides you through granting Accessibility access and choosing a trigger:

```bash
cp -R ~/Library/Developer/Xcode/DerivedData/KeyMinder-*/Build/Products/Debug/KeyMinder.app /Applications/
xattr -cr /Applications/KeyMinder.app
open /Applications/KeyMinder.app
```

## Tests

Run `swift test --scratch-path "${TMPDIR%/}/KeyMinder-swiftpm-tests"` from the repository root to test shortcut formatting, VoiceOver key names, menu layout, settings, and other logic without launching KeyMinder. Maintainers can also run `dev test`. The Xcode test target launches the app and includes tests for the popup, quiz, conflicts, and double-tap trigger.

## License

[![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](https://www.gnu.org/licenses/gpl-3.0)

GPL-3.0-or-later

As of v1.0.129, KeyMinder is licensed under the GNU General Public License v3 (GPLv3). Prior releases remain available under the MIT License.
