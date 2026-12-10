#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
swift build -c release --product VivoTWSMenu
swift build -c release --product VivoTWSWidget
bin_dir="$(swift build -c release --show-bin-path)"
identity="${VIVOTWS_SIGN_IDENTITY:--}"
if [[ -n "${VIVOTWS_TEAM_ID:-}" ]]; then
    if [[ "$identity" == '-' || ! "$VIVOTWS_TEAM_ID" =~ ^[A-Z0-9]{10}$ ]]; then
        echo 'VIVOTWS_TEAM_ID requires a matching code signing identity and a 10-character team ID.' >&2
        exit 2
    fi
    group="$VIVOTWS_TEAM_ID.local.vivotws"
else
    group=''
fi

mkdir -p .build/package
# Keep build artifacts out of Spotlight and Launch Services discovery.
app='.build/package/Vivo TWS.app'
widget="$app/Contents/PlugIns/Vivo TWS Widget.appex"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$widget/Contents/MacOS"
install -m 755 "$bin_dir/VivoTWSMenu" "$app/Contents/MacOS/VivoTWSMenu"
install -m 755 "$bin_dir/VivoTWSWidget" "$widget/Contents/MacOS/VivoTWSWidget"
install -m 644 Support/Assets/VivoTWS.icns "$app/Contents/Resources/VivoTWS.icns"
install -m 644 Support/Menu-Info.plist "$app/Contents/Info.plist"
install -m 644 Support/Widget-Info.plist "$widget/Contents/Info.plist"
entitlements=$(mktemp -d)
trap 'rm -rf "$entitlements"' EXIT
plutil -create xml1 "$entitlements/widget.plist"
plutil -insert 'com\.apple\.security\.app-sandbox' -bool true "$entitlements/widget.plist"
app_entitlements=()
if [[ -n "$group" ]]; then
    plutil -insert VivoTWSAppGroup -string "$group" "$app/Contents/Info.plist"
    plutil -insert VivoTWSAppGroup -string "$group" "$widget/Contents/Info.plist"
    plutil -create xml1 "$entitlements/app.plist"
    for file in app widget; do
        plutil -insert 'com\.apple\.security\.application-groups' -json "[\"$group\"]" "$entitlements/$file.plist"
    done
    app_entitlements=(--entitlements "$entitlements/app.plist")
else
    plutil -insert 'com\.apple\.security\.temporary-exception\.files\.home-relative-path\.read-only' \
        -json '["/Library/Application Support/VivoTWS/Widget/earbuds.json"]' "$entitlements/widget.plist"
fi
Scripts/extract-widget-intent.sh "$bin_dir" "$widget/Contents/Resources" "$entitlements"
codesign --force --sign "$identity" --entitlements "$entitlements/widget.plist" "$widget"
codesign --force --sign "$identity" ${app_entitlements[@]+"${app_entitlements[@]}"} "$app"
codesign --verify --deep --strict "$app"
printf '%s\n' "$PWD/$app"
