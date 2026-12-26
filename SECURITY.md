# Security Policy

## Supported Versions

Only the latest release of KeyMinder receives security fixes.  
Older versions are unsupported; please upgrade before filing a report.

| Version | Supported |
|---------|-----------|
| Latest  | ✓         |
| Older   | ✗         |

## Reporting a Vulnerability

**Do not open a public GitHub issue for security vulnerabilities.**

Report privately by emailing **info@keyminder.app**.

Please include:

- A description of the vulnerability and its potential impact
- macOS version and KeyMinder version
- Step-by-step reproduction instructions
- Proof-of-concept code or screenshots, if available

We aim to acknowledge reports within **3 business days** and to provide an
initial assessment within **7 business days**.

## Disclosure Policy

We follow **coordinated disclosure**:

1. Reporter notifies us privately.
2. We investigate and, if confirmed, develop a fix.
3. A patched release ships within **90 days** of confirmation, usually sooner.
4. Reporter and we agree on a disclosure date (typically when the fix is
   published).
5. A GitHub Security Advisory is published at release time.

If we cannot meet the 90-day window we will explain why and propose a revised
timeline.

## Scope

### In scope

- **Privilege escalation or sandbox escape** — anything that lets a malicious
  app or local user gain elevated privileges via KeyMinder.
- **Accessibility API misuse** — KeyMinder requests the Accessibility permission
  to read the frontmost app's menu bar. Any path by which a third party could
  leverage that grant to exfiltrate data or control the user's machine is in
  scope.
- **Global hotkey / event monitor hijacking** — KeyMinder installs a system-wide
  keyboard listener (Carbon `RegisterEventHotKey` + `NSEvent.addGlobalMonitorForEvents`).
  Vulnerabilities that let an attacker intercept keystrokes beyond the registered
  hotkey or double-tap modifier are in scope.
- **Code-execution via malformed input** — crashes or code execution triggered
  by specially crafted app names, menu titles, or shortcut strings scraped from
  a target application.
- **Supply-chain issues** — compromised release artifacts or build toolchain
  tampering.

### Out of scope

- Theoretical attacks that require the attacker to already have local admin
  access or the ability to run arbitrary code on the machine.
- UI redressing / "clickjacking" of the popup panel.
- Reports against macOS itself or third-party applications whose menu data
  KeyMinder reads.
- Missing security headers, certificate pinning, or other web/network hardening
  beyond Sparkle's existing Ed25519 + HTTPS baseline.
- Denial-of-service via the Accessibility API that requires the attacker to
  already control the target application.

## Threat Model

KeyMinder is a local, non-sandboxed macOS utility. Its attack surface is:

1. **The Accessibility API grant** — KeyMinder reads menu-bar structure from
   the frontmost app and can read its window positions to place the popup. It
   presses a menu item via Accessibility when the user chooses the item.
2. **Scraped strings from the frontmost app** — Menu item titles, app names, and
   `NSUserKeyEquivalents` keys are **attacker-controlled** when a hostile app is
   frontmost (or has written to `.GlobalPreferences.plist`, which requires no
   elevated privilege). A hostile frontmost app is the normal operating condition
   for an app in this category, not an "attacker already won" scenario. Scraped
   strings are sanitized at the scrape boundary (`ScrapedStringPolicy`) and escaped
   when exported to Markdown (`ShortcutExporter`).
3. **Global NSEvent monitors** (`NSEvent.addGlobalMonitorForEvents`) registered for
   double-tap trigger detection (`.flagsChanged` + `.keyDown`) and for modifier key
   filter state while the popup is visible (`.flagsChanged` only — reads which modifier
   keys are held, not what the user types). All monitors are passive-only; they cannot
   suppress or synthesize events. No CGEventTap is used.
4. **Sparkle auto-updater** — Sparkle fetches `https://keyminder.app/appcast.xml`
   over HTTPS and verifies each update archive with Ed25519 before extraction.
   Sparkle checks the archive signature and compares the installed and candidate
   bundle versions. The appcast and release notes are served over HTTPS.
5. **Native shortcut editing** (experimental, off by default; Settings → Shortcuts
   → "Edit shortcuts in the popup") — when the user records a shortcut, KeyMinder
   writes that one menu item's entry into the target app's `NSUserKeyEquivalents`
   preference through CFPreferences, as System Settings → Keyboard → App Shortcuts
   does, adds the app to that System Settings list, and may relaunch the app on
   request. It refuses preferences files that are links or belong to another user.
   Shortcuts that the first 1.1 builds saved outside a sandboxed app's container
   are moved into it once per app, when the popup opens; only full menu paths with
   a valid shortcut are moved. For sandboxed apps this needs Full
   Disk Access, which the user grants by hand; KeyMinder uses it only for those
   preferences and checks for it by listing a protected folder such as
   `~/Library/Safari` without opening files there.
6. **Optional iCloud sync** — Enabling sync copies favourites, ignore rules, and
   selected preferences to the user's other Macs through iCloud key-value storage.

## Security Best Practices for Users

- Download KeyMinder from the [project website](https://keyminder.app/). All
  release builds are notarized by Apple.
- Verify the Developer ID signature before running:
  ```
  codesign -dv --verbose=4 /Applications/KeyMinder.app
  spctl --assess --type execute /Applications/KeyMinder.app
  ```
- Grant the Accessibility permission only to the copy installed in
  `/Applications`. KeyMinder needs no other TCC permission, except Full Disk
  Access if you choose to edit the shortcuts of sandboxed apps; it never needs
  Screen Recording.
- When you stop using native shortcut editing, you can remove KeyMinder under
  System Settings → Privacy & Security → Full Disk Access. The Shortcuts
  settings tab shows whether the grant is still active.
- If you no longer use KeyMinder, revoke its Accessibility permission:
  ```
  tccutil reset Accessibility org.afaik.KeyMinder
  ```
