#!/usr/bin/env bash
# The weekly mutation run (.github/workflows/mutation-weekly.yml), inside the swift image.
# Mutates the engine and store with xcmutate, runs the package tests against each mutant, and
# exits non-zero when any mutant survives or could not be judged. Reports go to mutation-report/.
# Pass Swift files to mutate fewer than all of them, for a quick local try.
set -euo pipefail

XCMUTATE_VERSION=0.18.0

files=("$@")
if [ ${#files[@]} -eq 0 ]; then
  files=(Sources/TaskPriorityCore/*.swift Sources/TaskPriorityStore/*.swift)
fi

git config --global --add safe.directory '*'

# There is no Linux release binary. A debug build needs far less memory than a release build of
# swift-syntax, and _GNU_SOURCE declares posix_spawn_file_actions_addchdir_np on glibc. The
# default build system loses swift-syntax object files on small machines; the native one doesn't.
tool=/tmp/xcmutate-tool
if [ ! -x "$tool/.build/debug/xcmutate" ]; then
  rm -rf "$tool"
  git clone -q --depth 1 --branch "v$XCMUTATE_VERSION" https://github.com/RyoHirota68/xcmutate "$tool"
  swift build --package-path "$tool" --build-system native --jobs 2 \
    -Xcc -D_GNU_SOURCE -Xswiftc -Xcc -Xswiftc -D_GNU_SOURCE
fi

mkdir -p mutation-report
# Every generated-input test draws the same inputs on every run (Tests/TaskPriorityInvariants/
# Seeds.swift), so a mutant is killed only by a failure that repeats. Normal test runs keep a
# fresh seed each time.
export TP_PROPERTY_SEED="${TP_PROPERTY_SEED:-20261225}"
# xcmutate 0.18.0 finds the test products of SwiftPM's native build system only on Linux.
# Two compile jobs keep the build inside a small runner's memory.
"$tool/.build/debug/xcmutate" run --package . --runner swiftpm \
  --build-arg=--build-system=native --build-arg=--jobs=2 --test-arg=--build-system=native \
  --work-dir /tmp/xcmutate-work --fail-on-survived \
  --reporter text \
  --report markdown:mutation-report/report.md --report json:mutation-report/report.json \
  "${files[@]}"
