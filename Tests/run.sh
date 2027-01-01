#!/bin/zsh
# Tests of the code that both apps share, without opening either.
set -eo pipefail
cd "${0:A:h}"
code=../TimeBlocks
made=$(mktemp -d)
trap 'rm -rf $made' EXIT
swiftc -swift-version 6 -default-isolation MainActor -o $made/merge SyncMerge/main.swift \
    $code/{TaskStore,TaskEvent,TaskFacts,DurationText,Milestone}.swift $code/Sync/*.swift
$made/merge
