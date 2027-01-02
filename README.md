# Time Blocks

A small time tracker that lives in the Mac menu bar. Add a task, say how long it should take, and start it.

[Download](https://github.com/arthur109/time-blocks/releases/latest/download/Time-Blocks.dmg), open the disk image and drag Time Blocks to Applications. It needs macOS 26 or later and keeps itself up to date.

## For terminals and agents

The app comes with a `timeblocks` command, and with a skill of the same name for OpenClaw, Claude Code, Codex and other agents that read `~/.agents/skills`. Both are put in place when the app opens, and stay as new as the app. Run `timeblocks help` to see what it does.

The command is a link in `~/.local/bin`, and in Homebrew's folder or `/usr/local/bin` if that needs no password. Files of the same name that aren't from the app stay as they are, and so do skills you changed. If you remove either, it stays away.

## Building

Run `xcodegen`, then open `TimeBlocks.xcodeproj`.

## Publishing

`git push origin main:release` builds, signs, notarizes and publishes the commit, all on the Mac it is pushed from. Installed copies pick it up by themselves. If anything fails, the push is refused and nothing is published. The version is the one in `project.yml`, or the next number if that one is already out.

Add `--dry-run` to go through everything but publishing. `cp Tools/pre-push .git/hooks/` turns this on in a new clone. `./release.sh 1.2` still publishes a version by hand.
