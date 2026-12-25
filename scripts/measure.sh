#!/bin/bash
# Measures a running process over a quiet interval: average CPU and memory. Not in it: other processes (Tishka asks
# `claude` for the list of its sessions, some 70 ms each time; every hook of Claude Code runs a `curl`, some 5 ms).
#
#   scripts/measure.sh            the running Tishka, for 60 seconds
#   scripts/measure.sh 120        for 120 seconds
#   scripts/measure.sh 60 Bob     another app, by process name (every process of it is added up)
#
# Leave the Mac alone while it runs: the point is what the app costs when nothing happens.
set -euo pipefail
seconds=${1:-60}
name=${2:-tishka}

pids=$(pgrep -f "$name" | grep -v "^$$\$" || true)
pids=$(for p in $pids; do ps -o comm= -p "$p" | grep -qi "$name" && echo "$p"; done || true)
if [ -z "$pids" ]; then echo "No process named $name is running." >&2; exit 1; fi

cpu_seconds() {   # total CPU time of all pids, in seconds
  local total=0
  for p in $pids; do
    t=$(ps -o cputime= -p "$p" 2>/dev/null | tr -d ' ' || true)
    [ -z "$t" ] && continue
    total=$(echo "$t" | awk -v acc="$total" -F: '{ s = 0; for (i = 1; i <= NF; i++) s = s * 60 + $i; printf "%.2f", acc + s }')
  done
  echo "$total"
}
rss_mb() {
  local total=0
  for p in $pids; do
    r=$(ps -o rss= -p "$p" 2>/dev/null | tr -d ' ' || true)
    total=$((total + ${r:-0}))
  done
  awk -v kb="$total" 'BEGIN { printf "%.1f", kb / 1024 }'
}

before=$(cpu_seconds)
sleep "$seconds"
after=$(cpu_seconds)

count=$(echo "$pids" | wc -l | tr -d ' ')
awk -v a="$before" -v b="$after" -v s="$seconds" -v n="$count" -v name="$name" -v rss="$(rss_mb)" 'BEGIN {
  printf "%s: %d process%s, %.2f%% of one core on average over %d s, %s MB resident\n", name, n, (n == 1 ? "" : "es"), (b - a) / s * 100, s, rss
}'
