#!/usr/bin/env bash
# One slot of the mutation audit (.github/workflows/mutation-weekly.yml, through .miren/check),
# inside the swift image. Mutates the engine and store with xcmutate and runs the package tests
# against each mutant. Reports go to mutation-report/. Pass Swift files to mutate fewer than all
# of them, for a quick local try.
#
# A full audit takes longer than one job may run, so it runs in slots. xcmutate records each
# mutant's result in the journal of its work directory as it goes, takes no new mutant after
# MUTATION_TIME_LIMIT (default 5h) and then writes a report of what it judged. When the work
# directory already holds a journal, this slot continues it; xcmutate refuses unless the
# sources, the options and its version are those of the slot that started the audit.
#
# Exit status: 0 when the slot ran out of time and the audit is paused (it then writes
# mutation-report/paused) or when the audit ended with no open mutant. Otherwise xcmutate's:
# 3 when mutants survived or were not reached, 7 when some could not be judged.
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
work=/tmp/xcmutate-work
resume=()
if [ -n "$(ls -A "$work/journal" 2>/dev/null)" ]; then
  resume=(--resume)
fi
rm -f mutation-report/paused
# xcmutate 0.18.0 finds the test products of SwiftPM's native build system only on Linux.
# Two compile jobs keep the build inside a small runner's memory.
# One run of all tests takes about 24 s, so each mutant gets one: --confirm-kills none skips the
# run without mutants that xcmutate otherwise makes after every detection. Every mutant runs in
# a fresh process with fixed seeds, and in the 25 Dec 2026 run that check confirmed all 424.
status=0
"$tool/.build/debug/xcmutate" run --package . --runner swiftpm \
  --build-arg=--build-system=native --build-arg=--jobs=2 --test-arg=--build-system=native \
  --work-dir "$work" "${resume[@]}" --confirm-kills none \
  --time-limit "${MUTATION_TIME_LIMIT:-5h}" --fail-on-survived \
  --reporter text \
  --report markdown:mutation-report/report.md --report json:mutation-report/report.json \
  "${files[@]}" || status=$?

# A slot cut short by the time limit lists the mutants it did not get to as pendingKeys.
if [ -f mutation-report/report.json ] && python3 -c '
import json, sys
report = json.load(open(sys.argv[1]))
sys.exit(0 if report.get("pendingKeys") else 1)' mutation-report/report.json; then
  touch mutation-report/paused
  exit 0
fi
exit "$status"
