#!/bin/sh
# Builds dist/PhotoDisks-<version>.zip for Apple silicon and Intel Macs.
set -e
cd "$(dirname "$0")"
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
app=dist/PhotoDisks.app
rm -rf dist
mkdir -p $app/Contents/MacOS
cp Info.plist $app/Contents/Info.plist
for arch in arm64 x86_64; do
    swift build -c release --product PhotoDisks --triple $arch-apple-macosx14.0 --scratch-path .build/$arch
done
lipo -create .build/arm64/release/PhotoDisks .build/x86_64/release/PhotoDisks -output $app/Contents/MacOS/PhotoDisks
strip -S $app/Contents/MacOS/PhotoDisks
# Ad-hoc signature: not notarized, so macOS warns on first open.
codesign --force --sign - $app
ditto -c -k --keepParent $app dist/PhotoDisks-$version.zip
echo "Built $PWD/dist/PhotoDisks-$version.zip"
