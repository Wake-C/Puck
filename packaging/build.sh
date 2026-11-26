#!/bin/sh
# Build from the project root. Only the canonical path ever becomes an app bundle.
set -eu
app="${PUCK_INSTALL_PATH:-$HOME/Applications/Puck.app}"
install_root=$(dirname "$app")
[ -s packaging/signing.sha1 ] || {
    printf '%s\n' 'Run security find-identity -v -p codesigning. Save the uppercase SHA-1 of your chosen identity in packaging/signing.sha1.' >&2
    exit 1
}
signer=$(cat packaging/signing.sha1)
id=local.solo.puck
policy="identifier \"$id\" and certificate leaf = H\"$signer\""
fail() { printf '%s\n' "$*" >&2; exit 1; }
designated() { /usr/bin/codesign -d -r- "$1" 2>&1 | awk '/^(# )?designated => / {sub(/^(# )?designated => /, ""); print}'; }

printf '%s\n' "$signer" | grep -Eq '^[A-F0-9]{40}$' || fail 'Invalid pinned signing certificate fingerprint.'
/usr/bin/security find-identity -v -p codesigning | awk -v id="$signer" '$2 == id {found=1} END {exit !found}' ||
    fail "Puck signing identity $signer is unavailable. Refusing an ad hoc or differently signed release."
[ ! -L "$app" ] || fail "$app is a symlink; refusing to replace it."
previous=''
if [ -d "$app/Contents" ]; then
    /usr/bin/codesign --verify --strict -R "=$policy" "$app" || fail 'Installed Puck does not match the pinned signer and bundle ID; refusing to replace it.'
    previous=$(designated "$app"); [ -n "$previous" ] || fail 'Cannot read the installed designated requirement.'
fi

mkdir -p build
work=$(mktemp -d build/.puck-release.XXXXXXXX)
publishing=no
cleanup() {
    rc=$?
    trap - EXIT HUP INT TERM
    if [ "$rc" -ne 0 ] && [ "$publishing" = yes ]; then
        if [ ! -d "$work/next" ] && [ -d "$app/Contents" ]; then mv "$app/Contents" "$work/rejected" || exit 1; fi
        if [ -d "$work/prior" ]; then mv "$work/prior" "$app/Contents" || exit 1; else rmdir "$app" 2>/dev/null || :; fi
    fi
    rm -rf "$work"
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$work/next/MacOS" "$work/next/Resources" "$work/Puck.iconset"
for pt in 16 32 128 256 512; do
    stem="$work/Puck.iconset/icon_${pt}x${pt}"
    /usr/bin/sips -z "$pt" "$pt" web/hotkey.png --out "$stem.png" >/dev/null
    /usr/bin/sips -z "$((pt*2))" "$((pt*2))" web/hotkey.png --out "$stem@2x.png" >/dev/null
done
/usr/bin/iconutil -c icns -o "$work/next/Resources/Puck.icns" "$work/Puck.iconset"
cp packaging/Info.plist "$work/next/Info.plist"
CGO_ENABLED=1 "${GO:-go}" build -trimpath -o "$work/next/MacOS/Puck" .
if pgrep -x Puck >/dev/null; then fail 'Quit Puck before updating it in place.'; fi
mkdir -p "$install_root" "$app"
publishing=yes
if [ -d "$app/Contents" ]; then mv "$app/Contents" "$work/prior"; fi
mv "$work/next" "$app/Contents"
/usr/bin/codesign --force --sign "$signer" --timestamp=none "$app"
/usr/bin/codesign --verify --strict -R "=$policy" "$app"
if [ -n "$previous" ]; then
    /usr/bin/codesign --verify --strict -R "=$previous" "$app"
    [ "$(designated "$app")" = "$previous" ] || fail 'Designated requirement changed; restoring the previous release.'
fi
printf 'Verified %s (%s), signer %s\n' "$app" "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" "$signer"
