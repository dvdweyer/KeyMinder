# Changelog

All notable changes to KeyMinder are listed here. Grouped by significant milestone; each uploaded build is tagged `v<version>-<build>` in git (patch releases before 1.0.232 as `vX.Y.Z`).

## [Unreleased]

- When several commands in the popup share the keys you press, KeyMinder asks which one to run. Before, nothing happened.
- “Show Shortcuts” in the menu-bar menu opens the popup, and names the double-tap when no shortcut is set.
- A click on the menu-bar icon in an ignored app says that KeyMinder ignores it, with a way to your ignored apps. The shortcut and the double-tap stay silent there.
- Quiz Mode shows its progress while it reads the menus of a slow app; Esc cancels.
- In the quiz, a wrong answer stays until you press a key. “Show Answer” gives the answer away, and the result lists the shortcuts you missed. Holding a key a little too long no longer answers the next question, and the result is a whole percentage.
- The popup text size also applies to tips, notices, messages and choices, and there is an Extra Large size.
- The app icon returns to the default when you turn off “Match app icon to trigger key” or the double-tap trigger.
- The system shortcuts include switching between Spaces (⌃← and ⌃→), Dock hiding, the Help menu, Tab focus, the Accessibility controls and Zoom.
- When an app isn’t responding, the popup and Quiz Mode say so. Before, they said it had no shortcuts.
- When an app has nothing to quiz, Return or Esc closes the message.
- Settings: the double-tap trigger is next to the global shortcut, the text size is under Appearance, and the conflict indicator is explained.
- While you type Japanese, Chinese or Korean in the filter, Esc and Tab work on the text you are composing. Before, they cleared the filter, closed the popup or moved the selection.
- Sparkle, the updater, is now version 2.11.1, which includes security fixes. It refuses updates that come as installer packages, which KeyMinder doesn’t use.

## v1.1 — macOS 27.3 onboarding and editing shortcuts in the popup (2026-12-26)

### New since build 745

- ← and → move the selection to the neighbouring column of the popup. While you edit the filter text, they still move the cursor.
- Space opens a list of actions for the selected command: run, favourite, copy, hide, change the shortcut, export and settings. It replaces the keys F, E and S, so that letters always go into the filter.
- Two new tips explain Return with the arrow keys, and Space with the right-click menu.
- While you record a shortcut in the popup, the instructions and warnings have a line of their own and are no longer cut off. The row keeps showing the command’s name.
- Notes, badges and quiz results are easier to read in Light Mode: the text uses the normal colour, and orange, green or red only marks it. Keys in the popup are darkened or lightened when the accent colour, such as yellow, would make them hard to read.
- VoiceOver speaks the notes while you record a shortcut, unavailable commands, and the questions and results in Quiz Mode. It says when a system shortcut is deactivated, and “Restore Default Shortcut” is among a command’s actions.
- Hiding a command in the popup hides only that command. Before, it also switched on the built-in rules for Minimize, Fill, Center and Move & Resize. A notice confirms it, with Undo and a way to your ignored commands.
- Importing settings or receiving them through iCloud no longer turns ignore-list settings you never touched into “off” on your other Macs. A backup without an ignore list restores the default rules, and the defaults no longer replace imported ones.
- A favourite stays a favourite when you change its shortcut in the popup, and when you restore the default.
- While you type a filter, an outline marks the command that Return will run.
- App shortcuts with Return or Tab, such as ⌘↩ or ⌃⇥, work while the popup is open. Before, they ran the first match or moved the selection.
- With “Always show favourites” on, Return runs only a command that matches the filter, no longer a pinned one that doesn’t. The match count and the “No matching shortcuts” message leave such favourites out too.
- Shortcut editing refuses an app whose preferences file is a link, so an app can’t use KeyMinder’s Full Disk Access to get a copy of protected settings.
- A changed shortcut is read back after saving, and the popup says so if it wasn’t kept.
- Shortcuts saved in the wrong place by the first builds of 1.1 are moved once per app, and only valid ones. Shortcuts you have removed since don’t come back.

### New since build 655

- Invalid or unsupported settings backups are rejected before they can change your current settings.
- Imported hotkeys, triggers, and settings take effect immediately. Relaunch Now waits for the current instance to quit before reopening KeyMinder.
- Popup settings offers small, default, and large text sizes
- Settings has labelled tabs. Shortcut editing is in Shortcuts, popup appearance is in Popup, and iCloud settings are in Advanced.
- The app menu’s Settings command and ⌘, open the settings window. Login-item controls reflect when macOS still requires approval.
- Settings keeps the Full Disk Access status visible after shortcut editing is turned off and offers to open System Settings so you can remove the grant.
- An unavailable global shortcut is shown in Settings and the menu bar, and cannot leave both icons hidden
- The global hotkey recorder explains when a key needs a modifier. The welcome wizard confirms the trigger only after it fires and shows its menu-bar hint after the first popup closes.
- Shortcuts that use keys such as Ü, Ö, ß, and É appear in the popup
- Shortcut editing supports Apple’s Mac App Store apps, checks the target app’s identity, and uses the original menu path. Relaunching targets the copy whose menus were shown. The recorder displays special keys consistently and explains when App Shortcuts cannot use a key.
- Unavailable commands keep the popup open. Running an available command leaves KeyMinder responsive.
- The popup checks that menu commands belong to the app it read. Switching apps cancels a pending popup, and slow scans show a dismissible progress panel.
- Export dialogs and other KeyMinder windows receive their own keyboard input while the popup is open
- Up and Down select popup rows, and Return opens the first actionable result when a search has no selection
- The popup shows a clear-filter action when a filter has no matches, counts only eligible rows, and gives single-column layouts more room for the header. Standard editing shortcuts edit a non-empty filter.
- Right-click a command to run it, copy its shortcut, add or remove a favourite, or hide the command in the current app or all apps.
- With a row selected and the filter field empty, F toggles that row’s favourite, E opens Export, and S opens Settings.
- VoiceOver announces the selected command, shortcut conflicts, and localized key names. Popup controls have clearer labels and tooltips, and shortcut glyphs keep their order in right-to-left layouts.
- The popup and welcome wizard respect Reduce Motion. Submenu headings and active filter buttons have better contrast.
- Modifier-clicks, active scrolling, and long presses no longer trigger false double-taps. Trackpad momentum leaves double-taps intact. Pressing another modifier with the trigger key cancels the tap, and the trigger works fully as soon as you have given access.
- Enabling iCloud sync on a second Mac fills unset preferences from iCloud
- iCloud sync starts after you resolve any conflict with existing local settings. Automatic update checks stay local to each Mac, including after a settings import.
- Markdown exports format active shortcuts as lists and omit deactivated system shortcuts
- Quiz rounds default to 15 answerable questions and offer an All option. The quiz takes the keyboard when it opens, answers such as ⌘Q no longer quit KeyMinder, ignored menus are left out, and blocked apps show access guidance.
- The access guide explains how to add a blocked app and clarifies the difference between access to all apps and to selected apps.
- System shortcuts and menu wrapping are out of Experimental. The About feedback label and suggested export filenames are localized.
- Shortcuts changed for sandboxed apps such as Safari or TextEdit now take effect. Ones saved with the first builds of 1.1 are moved to the right place when you open the popup in that app, and work after its next start. The Full Disk Access instructions name the extra step of macOS 27.3.
- Editing an app shortcut preserves its other entries and keeps All Applications shortcuts in the global list
- Sparkle uses the bundled update feed and verifies update archives before extracting them.
- The Homebrew cask quits KeyMinder before uninstalling and removes its support files when you use `--zap`.
- **Automatic update checks** start when KeyMinder launches. Until now they began only after the right-click menu had been opened or an update channel changed, and not at all if the update setting had never been touched, although Settings showed it as on. Turning them off is still respected
- **The popup shows current menus**: the first popup after switching to an app could show its menus as they were at the switch, however long ago that was. A menu scan is now reused for at most 20 seconds, and one that found nothing isn't reused at all
- **Shift-Tab** steps back through the popup's rows, and typing a capital letter no longer makes the list flash: ⇧ held on its own isn't a filter any more. The ⇧ button, and ⇧ held together with ⌘, ⌥ or ⌃, filter as before
- **Double-tap trigger**: it now also works while KeyMinder has the keyboard, so a second double-tap closes the popup and the trigger can be tried in the welcome wizard
- Sparkle, the updater, is now version 2.11.0, which includes security fixes

### New in 1.1

- **macOS 27.3 onboarding**: the setup assistant follows macOS 27.3's new System & App Protection Override flow. "Show me how" opens a step-by-step guide with screenshots for giving access to all apps or only selected ones (several at once), also available from the menu-bar icon's right-click menu ("Show Me How to Give Access…") and from the popup's access screens; Next stays disabled until access is granted; the popup says when KeyMinder can't read the current app
- **Edit shortcuts in the popup** (experimental): turn on "Edit shortcuts in the popup" in Settings → Shortcuts, then right-click a command and choose "Set Shortcut…" or "Change Shortcut…" and press the new keys. KeyMinder saves the shortcut in the app's settings, as System Settings → Keyboard → App Shortcuts does, and offers to relaunch the app so it takes effect; "Restore Default Shortcut" removes it again. Sandboxed apps such as Safari, Mail or Notes also need Full Disk Access, which KeyMinder explains when it's needed; Settings shows whether it is granted. Without it, or with the setting off, "Change Shortcut in CustomShortcuts…" stays available when CustomShortcuts is installed
- **Conflict indicator** (experimental): the tooltip names the other commands that use the same keys, with their menu, and says when a system-wide shortcut takes precedence; ignored menu items, items the app has greyed out and "All Applications" App Shortcuts no longer count as conflicts
- **Hide from Dock and menu bar**: with a global shortcut or the double-tap trigger set, Settings → General (or the last step of the welcome wizard) can hide KeyMinder's menu-bar and Dock icons; the Dock icon goes once the Settings window closes. Settings stays reachable from the popup's gear button, or by opening KeyMinder again from the Applications folder or Spotlight
- **Homebrew tap moved** to `dvdweyer/tap`: install with `brew install --cask dvdweyer/tap/keyminder`. If you installed from `dvdweyer/keyminder`, `brew update` now lists KeyMinder as deleted; run `brew tap dvdweyer/tap`, `brew trust dvdweyer/tap/keyminder` and `brew reinstall keyminder` once to move it. The app keeps updating itself either way
- The guide's screenshots and steps match macOS 27.3 as released: KeyMinder is picked from "Recently Requested" in the + menu, and "Always" replaces "At Any Time"; the setup assistant names the settings as macOS shows them in your language
- The welcome window opens in front of other apps, and its last step is no longer cut off
- **Version numbers** have two parts now, with the build in parentheses: About and the update dialog show the version followed by the build number, as in "1.1 (650)"; an alpha or beta also names its channel
- **Portuguese** comes in two variants, Brazilian and European; macOS picks the one that matches your system language
- Translations for all new strings in every supported language

## v1.0.196–v1.0.228 — Change shortcuts from the popup, update checks and reliability fixes (2026-11-18)

- **Change a shortcut from the popup**: with CustomShortcuts installed, a menu command's shortcut can be changed there straight from KeyMinder's popup
- **Check for Updates** button in Settings
- The Fn/Globe modifier is shown in menu shortcuts, and the Start Dictation shortcut is listed
- App Shortcut menu paths read "File › Save"
- The System shortcuts section is localized
- Chords and quiz answers match on non-Latin keyboard layouts; the recorded global hotkey label shows the unshifted key
- Long menus keep every row when wrapped in all-entries mode
- A user key equivalent with the keypad flag no longer loses its key
- Disabled shortcuts no longer count in the conflict indicator
- iCloud settings sync (experimental): a pending change is pushed before quitting, settings edited while sync was off are pushed when it is turned on, a remote change refreshes an open Settings window, quota violations and account changes are handled, and update channels and debug logging stay per Mac
- The display-mode setting is part of settings export and import
- Opting into alpha builds also delivers beta builds, and Settings shows that
- "Quiz Again" works for apps without a bundle identifier
- Hotkey recording stops when you leave the onboarding trigger step or the Settings tab
- Every Accessibility call has a timeout, so an unresponsive app can no longer stall the popup; a cancelled menu scan can't interfere with a newer one
- App names are sanitised before they are shown in the popup and the quiz
- Remaining hard-coded strings are localized
- Internal: all strict-concurrency diagnostics cleared ahead of Swift 6
- Translations for all new strings in every supported language

## v1.0.176–v1.0.195 — Popup display, sync and reliability fixes (2026-09-14)

- **Popup display**: the popup opens on the active app's screen by default; a display-mode setting chooses otherwise
- Fixed: favourites orphaned by the v1.0.185 pin-key change are recovered automatically; a `|` in a favourite's key is escaped
- Fixed: iCloud settings sync no longer compares a deletion against a stale timestamp, a local deletion can't overwrite a newer remote edit, and "Keep Local Settings" also wins for keys that are unset locally
- Fixed: two race conditions that could let concurrent menu scans run at once
- Fixed: the live keypress key is derived from the unshifted base character
- Fixed: the live menu title is sanitised before it is compared with the stored title
- Fixed: window-management shortcut titles are recognised in both US and UK English
- Fixed: a failed settings export shows an alert instead of failing silently
- Fixed: Quiz mode manual skip no longer double-advances
- Fixed: Settings tabs scroll, so content can't be clipped
- Fixed: Popup Display and modifier-key picker labels and the settings-tab tooltips are localized
- Fixed: settings are flushed before quit and relaunch; sync logs persist
- Improved: system and third-party shortcuts load off the main thread
- Improved: ignore-list matching is faster for exact-match patterns

## v1.0.174–v1.0.175 — Security hardening (2026-07-06)

- Third-party shortcut registry entries are sanitised (title, keys, group, app name) and capped at 500 per file, closing a same-user JSON injection channel
- The release tooling installs a pinned, hash-verified version of the Sparkle signing tools instead of the latest release
- Diagnostic logging for settings sync

## v1.0.158–v1.0.173 — iCloud settings sync, export and import (2026-06-29)

- **iCloud settings sync (experimental)**: a toggle in Settings → General keeps the hotkey, ignored commands, favourites and other preferences in step across Macs
- When sync is turned on and iCloud already holds settings from another Mac, a prompt asks whether to keep the local settings or take those
- **Clear iCloud Settings** in Settings → Developer removes all KeyMinder data from iCloud and turns sync off
- **Export and import settings**: save all preferences to a JSON file and restore them on any Mac, in Settings → General
- Favourites stay visible while a modifier filter or a text search is active
- Fixed: the menu bar icon and the Dock icon are applied correctly on launch and after an import
- All new strings translated into the 24 supported languages

## v1.0.154–v1.0.157 — Alpha channel, compatibility (2026-06-18)

- **Alpha release channel**: opt into alpha builds via Settings → Developer; independent of the existing beta toggle
- Quiz mode: score percentage now formatted with locale-correct number style
- Fixed: explicit type annotation in `consolidateTrailing` for Xcode 16.4 compatibility
- Resolved Swift Sendable warnings in `QuizWindowController` and `NSWindow` event handling

## v1.0.149–v1.0.153 — Security hardening (2026-06-16)

- Scraped menu-item titles and `NSUserKeyEquivalents` keys sanitised at the AX trust boundary (bidi overrides, C0/C1 controls, strings longer than 256 characters stripped)
- Markdown export escapes special characters; double-backtick fencing for shortcut keys containing a backtick
- Shortcut activation re-reads the live enabled state and title of the target menu item at press time; disabled items are skipped, title mismatches logged
- Sparkle appcast now carries a `minimumAutoupdateVersion` floor, blocking silent rollback to a prior release
- Carbon hotkey handler verifies event signature before acting

## v1.0.120–v1.0.148 — Quiz mode, alternate icons, performance (2026-06-13–15)

- **Quiz mode**: test yourself on keyboard shortcuts for the frontmost app; favourites-only toggle; keyboard-driven with auto-advance
- **Alternate menu bar icons**: choose ⌘, ⌥, or ⌃ icon variants in Settings
- **Disambiguation overlay**: clicking a shortcut on an ignored-menu item shows an overlay explaining why it is suppressed
- Dock icon shown while Settings or About window is open
- Pre-cache: menus are scraped in the background the moment an app becomes frontmost, eliminating popup latency on subsequent trigger
- Filter: dim mode correctly stays off while a query is active (regression fix from v1.0.130)
- Extensive performance pass: reduced allocations in PopupFilterModel, SettingsModel, and the AX traversal path
- Beta release channel: Settings toggle opts into beta builds via Sparkle

## v1.0.104–v1.0.119 — Homebrew, separators, widescreen layout (2026-06-10–11)

- Homebrew tap (`dvdweyer/keyminder`) with copy-button install instructions on website
- Menu separators rendered as horizontal rules in the popup
- Popup widens to maximise columns when screen space allows
- "Show All Menu Entries" setting to list items without shortcuts

## v0.1.84–v0.1.106 — Auto-updater, system shortcuts, ignored lists (2026-06-07–10)

- **Sparkle auto-updater**: background update checks with user notification
- **System shortcuts**: queries Window Server live for enabled/disabled state; toggle to hide deactivated entries
- **Ignored Commands** and **Ignored Apps**: suppress noisy entries globally or per-app
- **Favourites**: pin shortcuts with a star button; ⌘D toggles favourite for the keyboard-selected row; ★ header button filters to pinned items
- **Export cheat sheet**: copy or save shortcuts as Markdown
- Click a shortcut row to invoke it in the target app (`AXPress`)
- Settings tabs; user-selectable key-badge accent colour
- Localisation: 17 languages (Arabic, Danish, Dutch, Finnish, French, German, Hebrew, Hindi, Italian, Japanese, Norwegian, Portuguese, Simplified Chinese, Spanish, Swedish, Traditional Chinese, English)

## v0.1.58–v0.1.83 — Modifier filter, dim mode, VoiceOver (2026-06-02–07)

- **Modifier key filter**: hold or toggle ⌃ ⌥ ⇧ ⌘ in the popup to filter by exact modifier combination
- **Dim mode**: when all shortcuts fit without scrolling, non-matching rows dim in place instead of collapsing — keeps layout stable
- **Double-tap trigger**: double-tap a modifier key to show/hide the popup
- VoiceOver labels and accessibility states on all interactive elements
- Type-to-filter with match highlighting

## v0.1.1–v0.1.57 — Initial release and foundations (2026-05-23–06-02)

- Initial menu-bar app: scrapes the frontmost app's menus via the Accessibility API and shows all keyboard shortcuts grouped by menu
- Global hotkey (⌥⌘K default, user-configurable)
- Multi-column layout sized to content; multi-display centering
- Launch at Login (SMAppService)
- Unit test suite (DoubleTapTrigger state machine, PopupFilterModel, MenuLayout, shortcut formatting)
- Deployment target: macOS 14 (Sonoma)
