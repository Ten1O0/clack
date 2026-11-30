#!/bin/bash
set -euo pipefail

root="$(cd -- "$(dirname -- "$0")/.." && pwd)"
cd "$root"
mkdir -p dist .build/ModuleCache

export CLANG_MODULE_CACHE_PATH="$root/.build/ModuleCache"

stage="$(mktemp -d "$root/dist/.package.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/Clack.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$stage/AppIcon.iconset"

sdk="$(xcrun --sdk macosx --show-sdk-path)"
for arch in arm64 x86_64; do
    xcrun swiftc -O -swift-version 6 -module-name Tacto -module-cache-path "$root/.build/ModuleCache" \
        -sdk "$sdk" -target "$arch-apple-macosx14.0" Sources/Tacto/*.swift -o "$stage/Clack-$arch"
done
xcrun lipo -create "$stage/Clack-arm64" "$stage/Clack-x86_64" -output "$app/Contents/MacOS/Clack"
cp Packaging/Info.plist "$app/Contents/Info.plist"
cp -R Sources/Tacto/Recordings "$app/Contents/Resources/"
swift -module-cache-path "$root/.build/ModuleCache" Packaging/DrawIcon.swift "$stage/AppIcon.iconset"
iconutil -c icns -o "$app/Contents/Resources/AppIcon.icns" "$stage/AppIcon.iconset"
identity="${CLACK_SIGN_IDENTITY:-${TACTO_SIGN_IDENTITY:-}}"
if [[ -z "$identity" ]] && security find-identity -v -p codesigning 2>/dev/null | grep -qF '"Clack Local"'; then
    identity="Clack Local"
fi
codesign --sign "${identity:--}" --timestamp=none "$app"
codesign --verify --strict "$app"

output="$root/dist/Clack.app"
if [[ -e "$output" || -L "$output" ]]; then
    if [[ -L "$output" ]] || [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$output/Contents/Info.plist")" != local.tacto.keyboard ]]; then
        printf '%s\n' "Ya existe otro archivo en $output" >&2
        exit 1
    fi
    mv "$output" "$stage/previous.app"
fi
if ! mv "$app" "$output"; then
    if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$output"; fi
    exit 1
fi
printf '%s\n' "$output"
