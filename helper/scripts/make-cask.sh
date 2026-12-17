#!/bin/sh
#
# Render the Homebrew cask for a released version. Ported from kairyu/anyway-connect.
#
#   sh scripts/make-cask.sh <version> <sha256> [url]
#
# Prints the cask to stdout. The release workflow attaches it to the release and the
# approval-gated job copies that asset into kairyu/homebrew-tap.
set -eu

VERSION="${1:?usage: make-cask.sh <version> <sha256> [url]}"
SHA="${2:?usage: make-cask.sh <version> <sha256> [url]}"
# Keeps Homebrew's #{version} interpolation so a bump only touches version and sha256.
# A plain if rather than "${3:-...}", because that form ends at the } inside #{version}.
if [ "$#" -ge 3 ]; then
    URL="$3"
else
    URL='https://github.com/kairyu/kiro-meter/releases/download/v#{version}/KiroMeter-v#{version}.zip'
fi

cat <<CASK
cask "kiro-meter" do
  version "${VERSION}"
  sha256 "${SHA}"

  url "${URL}"
  name "Kiro Meter"
  desc "Ghost meter overlay showing what each Kiro IDE window is doing (unofficial)"
  homepage "https://github.com/kairyu/kiro-meter"

  livecheck do
    url :url
    strategy :github_latest
  end

  # The app updates itself with Sparkle, so brew upgrade leaves a self-updated copy
  # alone (brew upgrade --greedy always reinstalls).
  auto_updates true
  depends_on macos: :sonoma

  app "Kiro Meter.app"

  uninstall quit: "me.kairyu.kiro-meter"

  zap trash: [
    "~/Library/Application Support/me.kairyu.kiro-meter",
    "~/Library/Caches/me.kairyu.kiro-meter",
    "~/Library/HTTPStorages/me.kairyu.kiro-meter",
    "~/Library/Preferences/me.kairyu.kiro-meter.plist",
  ]

  caveats <<~EOS
    Kiro Meter needs Accessibility permission to see the key combo and read Kiro
    window titles. macOS asks on first launch.

    It also needs its Kiro extension in every Kiro window. It offers to install
    it on first launch (later: "Install Kiro Extension" in the menu-bar icon's
    menu); then reload each Kiro window (Developer: Reload Window).
  EOS
end
CASK
