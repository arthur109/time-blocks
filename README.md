# Time Blocks

A small time tracker that lives in the Mac menu bar. Add a task, say how long it should take, and start it.

[Download](https://github.com/arthur109/time-blocks/releases/latest/download/Time-Blocks.dmg), open the disk image and drag Time Blocks to Applications. It needs macOS 26 or later and keeps itself up to date.

## Building

Run `xcodegen`, then open `TimeBlocks.xcodeproj`. `./release.sh 1.2` builds, signs and publishes a version, which installed copies pick up by themselves.
