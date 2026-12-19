#!/bin/sh
# App Store edition builds must set OPENSKY_EDITION so OpenSkyCore's
# Package.swift defines APPSTORE_EDITION (see ios/Packages/OpenSkyCore/README.md).
set -e
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode-27.2.app/Contents/Developer}"
export OPENSKY_EDITION=appstore
cd "$(dirname "$0")/.."
# Drop cached open-source package products so Edition.current matches the app.
rm -rf ~/Library/Developer/Xcode/DerivedData/OpenSky-*/SourcePackages
rm -rf ~/Library/Developer/Xcode/DerivedData/OpenSky-*/Build/Products/*AppStore*
xcodebuild -project OpenSky.xcodeproj -scheme OpenSky-AppStore \
  -destination "${DESTINATION:-platform=iOS Simulator,name=iPhone 18 Pro,OS=27.2}" \
  -configuration AppStore-Debug \
  CODE_SIGNING_ALLOWED=NO \
  "$@"
