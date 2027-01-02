#!/bin/zsh
# Tests of the code that both apps share and of where the command is put, without opening either.
set -eo pipefail
cd "${0:A:h}"
code=../TimeBlocks
made=$(mktemp -d)
trap 'rm -rf $made' EXIT
sync() {
  swiftc -swift-version 6 -default-isolation MainActor -o $made/merge SyncMerge/main.swift \
    $code/{TaskStore,TaskEvent,TaskFacts,DurationText,Milestone}.swift $code/Sync/*.swift
  $made/merge
}
installer() {
  swiftc -swift-version 6 -default-isolation MainActor -o $made/installer CommandInstaller/main.swift \
    $code/Command/CommandInstaller.swift
  $made/installer
}
# At the same time, as they have nothing to do with each other.
sync & first=$!
installer & second=$!
wait $first && wait $second
