# Contributing to KeyMinder

## Prerequisites

- macOS 14 (Sonoma) or later
- Xcode 16 or later

## Building

Open `KeyMinder.xcodeproj` in Xcode and press ⌘R.

Choose your own signing team in Signing & Capabilities for local development. Leave that change out of your pull request.

**Do not build into the project folder** if it lives in iCloud Drive — build products acquire iCloud extended attributes that cause `codesign` to fail. Build to the default DerivedData location or `/tmp`.

## Installing a development build for testing

KeyMinder needs Accessibility permission to read other apps' menus. macOS TCC only registers apps that run from a stable path — copy to `/Applications` before granting:

```bash
cp -R ~/Library/Developer/Xcode/DerivedData/KeyMinder-*/Build/Products/Debug/KeyMinder.app /Applications/
xattr -cr /Applications/KeyMinder.app
open /Applications/KeyMinder.app
```

## Versioning

Don't change the version in a pull request; the maintainer sets `MARKETING_VERSION` when preparing a release. The build number is the commit count, set by a build phase. Each published build is tagged `v<version>-<build>`. Check the latest with:

```bash
git describe --tags --abbrev=0
```

## Submitting changes

1. Fork the repository and create a branch from `main`.
2. Make your changes.
3. Build and run the tests yourself before you open the pull request; there is no CI. Most tests run without the app:

   ```bash
   swift test --scratch-path "${TMPDIR%/}/KeyMinder-swiftpm-tests"
   ```

   The tests for the popup, quiz, conflict indicator and double-tap trigger run only inside KeyMinder. If you change one of these, run the full set too; it launches KeyMinder:

   ```bash
   xcodebuild test -project KeyMinder.xcodeproj -scheme KeyMinder -destination platform=macOS
   ```

4. Open a pull request against `main`.

## Filing issues

Open an issue on [GitHub](https://github.com/dvdweyer/KeyMinder/issues). Please include your macOS version and the name of the app whose shortcuts are affected. Keep in mind I am one person doing this in my free time.
