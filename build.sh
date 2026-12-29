#!/bin/sh
# Builds PhotoDisks.app next to this script.
set -e
cd "$(dirname "$0")"
swift build -c release --product PhotoDisks
app=PhotoDisks.app
mkdir -p $app/Contents/MacOS
cp Info.plist $app/Contents/Info.plist
# Replace rather than overwrite, so a running copy is not disturbed.
rm -f $app/Contents/MacOS/PhotoDisks
cp .build/release/PhotoDisks $app/Contents/MacOS/PhotoDisks
# A fixed requirement keeps the camera permission across rebuilds.
codesign --force --sign - -r='designated => identifier "local.photodisks"' $app
echo "Built $PWD/$app"
