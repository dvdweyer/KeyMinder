# SPDX-License-Identifier: GPL-3.0-or-later
cask "keyminder" do
  version "1.1"
  sha256 "28f280ac40b6229939ebd76417517459d28df3a7a6eef64914479c6b7b325d14"

  url "https://keyminder.app/KeyMinder_#{version}.dmg"
  name "KeyMinder"
  desc "Menu-bar app that shows keyboard shortcuts of the frontmost app"
  homepage "https://keyminder.app"

  auto_updates true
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
