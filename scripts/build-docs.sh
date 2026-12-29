#!/usr/bin/env bash
# Builds the DocC documentation of every library into ./public, ready for static hosting.
#
#   scripts/build-docs.sh [hosting-base-path]     # GitHub Pages: openpushhub-kit
#
# macOS only (xcodebuild docbuild). The modules are merged into one site (docc merge).
set -euo pipefail

hosting_base_path="${1:-}"
derived_data=".build/docc-derived-data"
archives=".build/docc-archives"
modules=(PushNotificationShared PushNotificationCore PushNotificationKit PushNotificationServiceExtensionKit
  PushNotificationServerKit)

rm -rf "$archives" public
mkdir -p "$archives"
for module in "${modules[@]}"; do
  xcodebuild docbuild -scheme "$module" -destination 'generic/platform=iOS' \
    -derivedDataPath "$derived_data" -quiet
  cp -R "$(find "$derived_data" -type d -name "$module.doccarchive" | head -1)" "$archives/"
done

docc=$(xcrun --find docc)
"$docc" merge "$archives"/*.doccarchive --synthesized-landing-page-name openpushhub-kit \
  --output-path "$archives/openpushhub-kit.doccarchive"
if [[ -n "$hosting_base_path" ]]; then
  "$docc" process-archive transform-for-static-hosting "$archives/openpushhub-kit.doccarchive" \
    --output-path public --hosting-base-path "$hosting_base_path"
else
  "$docc" process-archive transform-for-static-hosting "$archives/openpushhub-kit.doccarchive" --output-path public
fi
echo "Documentation in ./public"
