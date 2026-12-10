#!/bin/bash
set -euo pipefail

bin_dir=$1
resources=$2
scratch=$3
sdk=$(xcrun --sdk macosx --show-sdk-path)
compiler=$(xcrun --find swiftc)
triple=$(swift -print-target-info | plutil -extract target.unversionedTriple raw -o - -)14.0
xcode_build=$(xcodebuild -version | awk '/^Build version / {print $3}')
# Extract the intent into the widget only, so WidgetKit executes it inside the extension.
source="$PWD/Sources/VivoTWSWidget/WidgetNoiseModeIntent.swift"

printf '["AppIntent"]\n' > "$scratch/protocols.json"
printf '%s\n' "$source" > "$scratch/sources"
printf '%s\n' "$scratch/intent.swiftconstvalues" > "$scratch/values"
xcrun swiftc -c -parse-as-library -application-extension -swift-version 6 \
    -sdk "$sdk" -target "$triple" -module-name VivoTWSWidget -I "$bin_dir" -I "$bin_dir/Modules" \
    -Xfrontend -const-gather-protocols-file -Xfrontend "$scratch/protocols.json" \
    -emit-const-values-path "$scratch/intent.swiftconstvalues" \
    -o "$scratch/intent.o" "$source"
mkdir -p "$resources"
xcrun appintentsmetadataprocessor --output "$resources" --toolchain-dir "${compiler%/usr/bin/swiftc}" \
    --module-name VivoTWSWidget --sdk-root "$sdk" --xcode-version "$xcode_build" \
    --platform-family macOS --deployment-target 14.0 --target-triple "$triple" \
    --source-file-list "$scratch/sources" --swift-const-vals-list "$scratch/values"
test -s "$resources/Metadata.appintents/extract.actionsdata"
