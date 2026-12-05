#!/bin/bash
# Builds an UNSIGNED .ipa for sideloading tools (AltStore/SideStore re-sign it; TrollStore installs it as-is).
set -euo pipefail
cd "$(dirname "$0")/.."
command -v xcodegen >/dev/null || { echo "install xcodegen: brew install xcodegen"; exit 1; }
mkdir -p build
# project.yml references this as a folder resource; xcodegen and xcodebuild both fail when it is absent.
mkdir -p Frameworks/QEMU/qemu-share
xcodegen generate
xcodebuild -project DroidBox.xcodeproj -scheme DroidBox -configuration Release -sdk iphoneos \
  -derivedDataPath build/dd CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" build 2>&1 | tee build/xcodebuild.log
rm -rf build/ipa && mkdir -p build/ipa/Payload
cp -R build/dd/Build/Products/Release-iphoneos/DroidBox.app build/ipa/Payload/
# Optional (TrollStore-style installers): bake in the richer entitlement set
if [ "${TROLLSTORE:-0}" = "1" ]; then
  command -v ldid >/dev/null || { echo "brew install ldid"; exit 1; }
  ldid -SConfig/DroidBox-TrollStore.entitlements build/ipa/Payload/DroidBox.app/DroidBox
fi
(cd build/ipa && zip -qry ../DroidBox.ipa Payload)
echo "wrote build/DroidBox.ipa"
