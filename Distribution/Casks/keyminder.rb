# SPDX-License-Identifier: GPL-3.0-or-later
cask "keyminder" do
  version "1.1,762"
  sha256 "2e90e01fb32321837c65237e028a4bed8616801eea841cbf1107bca3658a24a4"

  url "https://keyminder.app/KeyMinder_#{version.csv.first}.dmg"
  name "KeyMinder"
  desc "Menu-bar app that shows keyboard shortcuts of the frontmost app"
  homepage "https://keyminder.app"

  depends_on macos: :sonoma

  app "KeyMinder.app"

  uninstall quit: "org.afaik.KeyMinder"

  zap trash: [
    "~/Library/Application Support/KeyMinder",
    "~/Library/Caches/org.afaik.KeyMinder",
    "~/Library/HTTPStorages/org.afaik.KeyMinder",
    "~/Library/Preferences/org.afaik.KeyMinder.plist",
    "~/Library/SyncedPreferences/org.afaik.KeyMinder*.plist",
    "~/Library/WebKit/org.afaik.KeyMinder",
  ]
end
