#!/bin/zsh
# Makes the disk image that people download: the app, and the Applications folder to drag it to.
#   Tools/dmg/make.sh "<Time Blocks.app>" <out.dmg>
set -euo pipefail
here="${0:A:h}"

folder=$(mktemp -d)
trap 'rm -rf "${folder:?}"' EXIT
ditto "$1" "$folder/Time Blocks.app"
ln -s /Applications "$folder/Applications"
# The window's size and icons, and what is behind them. See layout.py.
cp "$here/background.tiff" "$folder/.background.tiff"
cp "$here/DS_Store" "$folder/.DS_Store"
hdiutil create -quiet -ov -volname "Time Blocks" -srcfolder "$folder" -fs HFS+ -format UDZO "$2"
