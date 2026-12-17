#!/bin/sh
# Build "Kiro Meter.app": the SwiftPM executable, Sparkle (in-app updates), the bundled
# Kiro extension, the app icon, and the signature.
#
#   scripts/bundle.sh [debug|release]          (from helper/) -> build/Kiro Meter.app
#
# Environment:
#   KIRO_METER_VERSION        version to stamp, without a leading v (the release job passes the
#                        tag). Default: <VERSION file>-dev, which has updates turned off.
#   KIRO_METER_SIGN           development (default) | developer-id | adhoc
#   KIRO_METER_SIGN_IDENTITY  explicit codesign identity (overrides KIRO_METER_SIGN's lookup)
#   KIRO_METER_VSIX           a prebuilt kiro-meter .vsix to bundle. Default: package the
#                        extension when extension/node_modules exists, else skip it.
set -eu
cd "$(dirname "$0")/.."
config="${1:-release}"
. scripts/sparkle.sh

VERSION="${KIRO_METER_VERSION:-$(tr -d '[:space:]' < ../VERSION)-dev}"
case "$VERSION" in
    v*) echo "error: KIRO_METER_VERSION must not start with v: $VERSION" >&2; exit 1 ;;
esac

# --- Signing identity --------------------------------------------------------
# Accessibility permission is tied to the designated requirement. An ad-hoc signature's
# requirement is its cdhash, which changes every build, so the grant silently stops
# working. A real certificate gives a stable requirement. Local builds default to the
# Apple Development identity (the grant you already gave stays valid); releases use
# Developer ID, which notarization requires.
find_identity() {
    security find-identity -v -p codesigning 2>/dev/null | grep -v REVOKED | grep "$1" | head -1 | awk '{print $2}'
}
identity="${KIRO_METER_SIGN_IDENTITY:-}"
mode="${KIRO_METER_SIGN:-development}"
if [ -z "$identity" ]; then
    case "$mode" in
        developer-id) identity=$(find_identity 'Developer ID Application')
                      [ -n "$identity" ] || { echo "error: no Developer ID Application identity" >&2; exit 1; } ;;
        development)  identity=$(find_identity 'Apple Development') ;;
        adhoc)        identity=- ;;
        *) echo "error: KIRO_METER_SIGN must be development, developer-id or adhoc" >&2; exit 1 ;;
    esac
fi
if [ -z "$identity" ]; then
    echo "warning: no signing identity, using ad-hoc (Accessibility must be re-granted after each build)"
    identity=-
fi

# --- Sparkle ------------------------------------------------------------------
# Extracted to .sparkle, where Package.swift links it from. Re-extracted only when the
# pin changes; the archive itself is re-hashed on every fetch.
pin="$SPARKLE_VERSION $SPARKLE_SHA256"
if [ ! -d .sparkle/Sparkle.framework ] || [ "$(cat .sparkle/.pin 2>/dev/null)" != "$pin" ]; then
    sparkle_extract_to .sparkle
    printf '%s\n' "$pin" > .sparkle/.pin
fi
PUBKEY=$(sparkle_public_key)
if ! sparkle_version_is_release "$VERSION"; then
    echo "  updates: disabled in this build (version $VERSION is not a release)"
elif ! sparkle_key_is_real "$PUBKEY"; then
    echo "  updates: disabled in this build (placeholder public key)"
else
    echo "  updates: enabled"
fi

# --manifest-cache none: Package.swift links Sparkle only when .sparkle exists, and a
# cached manifest would not notice it appear.
swift build -c "$config" --manifest-cache none
bin="$(swift build -c "$config" --manifest-cache none --show-bin-path)/KiroMeter"

app="build/Kiro Meter.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/KiroMeter"

plist="$app/Contents/Info.plist"
cp Resources/Info.plist "$plist"
plutil -replace CFBundleVersion -string "$VERSION" "$plist"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$plist"
sparkle_plist_apply "$plist" "$SPARKLE_FEED_URL" "$PUBKEY"

# --- Bundled Kiro extension --------------------------------------------------
# The app installs and updates the extension from this copy, so both halves ship
# together. Its version in Info.plist gets "-dev" in a non-release build, which keeps a
# local build from overwriting an installed extension on its own.
vsix="${KIRO_METER_VSIX:-}"
if [ -z "$vsix" ] && [ -d ../extension/node_modules ]; then
    echo "  packaging the Kiro extension"
    (cd ../extension && npm run --silent build >/dev/null &&
        npx --no-install vsce package --no-dependencies --allow-missing-repository \
            -o ../helper/build/kiro-meter.vsix >/dev/null)
    vsix=build/kiro-meter.vsix
fi
if [ -n "$vsix" ]; then
    cp "$vsix" "$app/Contents/Resources/kiro-meter.vsix"
    ext_version=$(unzip -p "$vsix" extension/package.json | plutil -extract version raw -o - - 2>/dev/null) || ext_version=
    [ -n "$ext_version" ] || { echo "error: could not read the version inside $vsix" >&2; exit 1; }
    sparkle_version_is_release "$VERSION" || ext_version="$ext_version-dev"
    plutil -replace KiroMeterExtensionVersion -string "$ext_version" "$plist"
    echo "  bundled Kiro extension $ext_version"
else
    echo "  warning: no Kiro extension bundled (run npm install in extension/, or set KIRO_METER_VSIX)"
fi

# --- Sparkle framework -------------------------------------------------------
sparkle_embed "$app" .sparkle

# --- App icon ----------------------------------------------------------------
# Drawn by the app itself (Ghost.swift), so it always matches the menu-bar icon. Run
# from inside the bundle, where the executable finds Sparkle.framework.
mkdir -p build/AppIcon.iconset
"$app/Contents/MacOS/KiroMeter" --write-iconset build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"

# --- Signatures, inner to outer ----------------------------------------------
sparkle_sign "$app" "$identity"

# Hardened runtime's library validation refuses a framework whose Team ID differs from
# the app's, and an ad-hoc signature has none, so ad-hoc builds turn it off. Signed
# builds carry no entitlements.
entitlements=
if [ "$identity" = - ]; then
    entitlements=build/adhoc.entitlements
    cat > "$entitlements" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.cs.disable-library-validation</key><true/>
</dict>
</plist>
PLIST
fi
codesign --force --timestamp --options runtime --identifier me.kairyu.kiro-meter \
    ${entitlements:+--entitlements "$entitlements"} --sign "$identity" "$app"
# macOS keeps one Accessibility entry per bundle ID and checks the running app against the
# designated requirement stored when it was granted. The default requirement names the
# certificate type (Apple Development vs Developer ID), so switching between a local build
# and a release left the switch on in System Settings but the app untrusted ("no status").
# Both certificates carry the team ID, so require that instead: any build signed by this
# team, local or released, keeps the one grant.
if [ "$identity" != - ]; then
    team=$(codesign -dv "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p')
    [ -n "$team" ] && [ "$team" != "not set" ] || { echo "error: no team ID in the signature" >&2; exit 1; }
    codesign --force --timestamp --options runtime --identifier me.kairyu.kiro-meter \
        "-r=designated => identifier \"me.kairyu.kiro-meter\" and anchor apple generic and certificate leaf[subject.OU] = \"$team\"" \
        --sign "$identity" "$app"
fi
codesign --verify --strict "$app"
echo "built $app ($VERSION)"
