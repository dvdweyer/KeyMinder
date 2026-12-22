# SPDX-License-Identifier: GPL-3.0-or-later
cask "keyminder" do
  version "1.1,745"
  sha256 "7a5c19af9f230619f4600dab144f246d17a1e5265c8322dff6f18c5f11a417aa"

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
