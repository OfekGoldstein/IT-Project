#!/usr/bin/env bash
# bin/gaps.sh - lists the collection runs that are missing from raw/. Takes no arguments.
#
# The expected runs come from the cron schedule of bin/collect.sh on the course server,
# as documented in SOURCE.md and README.md (all times UTC). Collection has ended, so the
# schedule is fixed and written out below. The four manual samples of 16-19 Nov were not
# run by cron, so they are not checked.
#
# Output: one line per missing run (date, time and the file that should exist),
# then a summary line. Gaps are only reported, never filled.
set -euo pipefail
cd "$(dirname "$0")/.."

expected=0
missing=0

# check START END STEP_MINUTES - checks every expected run from START to END (inclusive)
check() {
  local t end step file
  t=$(date -u -d "$1" +%s)
  end=$(date -u -d "$2" +%s)
  step=$(( $3 * 60 ))
  while [ "$t" -le "$end" ]; do
    expected=$((expected + 1))
    file="raw/$(date -u -d "@$t" +%Y-%m-%d/%H%M).json"
    if [ ! -e "$file" ]; then
      echo "$(date -u -d "@$t" '+%Y-%m-%d %H:%M') UTC  $file"
      missing=$((missing + 1))
    fi
    t=$((t + step))
  done
}

check '2026-11-19 19:20' '2026-11-22 22:00' 5    # Las Vegas window, every 5 minutes
check '2026-11-22 23:00' '2026-11-26 23:00' 60   # hourly at minute :00
check '2026-11-26 23:45' '2026-11-30 22:15' 5    # Qatar window, every 5 minutes
check '2026-11-30 23:15' '2026-12-03 21:15' 60   # hourly at minute :15
check '2026-12-03 22:05' '2026-12-07 22:15' 5    # Abu Dhabi window, every 5 minutes
check '2026-12-07 23:15' '2026-12-09 13:15' 60   # hourly at minute :15, until the last run

echo "$missing of $expected expected runs are missing"
