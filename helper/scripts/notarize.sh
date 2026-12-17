#!/bin/sh
#
# Notarize and staple a built "Kiro Meter.app". Ported from kairyu/anyway-connect.
#
#   sh scripts/notarize.sh ["build/Kiro Meter.app"]      (from helper/)
#
# Kept out of bundle.sh: it needs credentials and the network, and waits on Apple.
#
# One-time local setup (the release job does the same with its own API key):
#
#   xcrun notarytool store-credentials kiro-meter-notary \
#       --key ~/private_keys/AuthKey_XXXXXXXXXX.p8 \
#       --key-id XXXXXXXXXX \
#       --issuer aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee
#
# Override the profile name with KIRO_METER_NOTARY_PROFILE. On success the stapled bundle is
# re-packaged as build/KiroMeter-notarized.zip.
set -eu

APP="${1:-build/Kiro Meter.app}"
PROFILE="${KIRO_METER_NOTARY_PROFILE:-kiro-meter-notary}"

[ -d "$APP" ] || { echo "notarize: no bundle at $APP" >&2; exit 1; }

if ! codesign -dv --verbose=4 "$APP" 2>&1 | grep -q "^Authority=Developer ID Application"; then
    echo "notarize: $APP is not signed with a Developer ID." >&2
    echo "          Build with KIRO_METER_SIGN=developer-id scripts/bundle.sh" >&2
    exit 1
fi
if ! codesign -dv --verbose=4 "$APP" 2>&1 | grep -q "flags=.*runtime"; then
    echo "notarize: $APP lacks the hardened runtime, which notarization requires." >&2
    exit 1
fi

if ! xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
    echo "notarize: no keychain profile '$PROFILE'. See the setup notes at the top of this script." >&2
    exit 1
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
ZIP="$WORK/KiroMeter.zip"

# ditto, not zip: the bundle contains symlinks and its signature covers them.
echo "==> packaging"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

echo "==> submitting to Apple (this waits; typically a few minutes)"
set +e
OUT=$(xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait 2>&1)
rc=$?
set -e
echo "$OUT" | sed 's/^/    /'

if [ $rc -ne 0 ] || ! echo "$OUT" | grep -q "status: Accepted"; then
    ID=$(echo "$OUT" | sed -n 's/^ *id: \([0-9a-f-]*\)$/\1/p' | head -1)
    if [ -n "$ID" ]; then
        echo "==> rejected; fetching the log" >&2
        xcrun notarytool log "$ID" --keychain-profile "$PROFILE" 2>&1 | sed 's/^/    /' >&2
    fi
    echo "notarize: submission did not succeed" >&2
    exit 1
fi

echo "==> stapling"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"

echo "==> verifying as Gatekeeper would"
spctl -a -vvv --type exec "$APP" 2>&1 | sed 's/^/    /'

# Re-packaged after stapling: the earlier zip predates the ticket.
DIST="$(dirname "$APP")/KiroMeter-notarized.zip"
rm -f "$DIST"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$DIST"

echo
echo "notarize: done. $APP is stapled, and $DIST is ready to distribute"
