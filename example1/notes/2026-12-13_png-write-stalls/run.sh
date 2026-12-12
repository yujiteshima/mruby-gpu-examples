#!/bin/sh
# One run of stall_loop.rb with the sampler beside it, on the Raspberry Pi 5.
#
#   run.sh NAME [key=value ...]          the options go to stall_loop.rb
#
# Environment (matrix.sh sets them):
#   M        the mruby to run
#   SAMPLER  the sampler, built from sampler.c
#   FRAMES   the file of recorded frames
#   LOGS     where the logs go, on the SD card
#   TMPD     a directory in tmpfs for the logs while the run goes
#   DISK     the disk to sample (default mmcblk0)
#   SETTLE   0: start at once, as the runs of mruby-gpu-runtime#29 did
#
# Before the run it calls sync and waits until Dirty + Writeback in
# /proc/meminfo are below 1 MB (at most 120 s), and then 5 s more, so that no
# run starts while an earlier one is still writing to the card; with
# SETTLE=0 it does none of this. While the run
# goes, the loop and the sampler keep their lines in memory, and the files
# they write at the end go to TMPD; they are moved to LOGS after the run.
#
# Files, in LOGS:
#   NAME.frames.tsv   one line per frame (stall_loop.rb)
#   NAME.samples.tsv  one line every 10 ms (sampler.c)
#   NAME.out          what the loop printed
#   NAME.before, NAME.after   the state of the system around the run: the
#                     journal's statistics, the bytes the file system has
#                     written in its life, memory, the busiest processes
set -eu
name=$1
shift
here=$(cd "$(dirname "$0")" && pwd)
DISK=${DISK:-mmcblk0}
: "${M:?}" "${SAMPLER:?}" "${FRAMES:?}" "${LOGS:?}" "${TMPD:?}"
mkdir -p "$LOGS" "$TMPD"

state() {
  echo "date: $(date '+%Y-%m-%dT%H:%M:%S.%N%z')"
  echo "uptime: $(cat /proc/uptime) loadavg: $(cat /proc/loadavg)"
  grep -E '^(MemFree|MemAvailable|Cached|Dirty|Writeback|Shmem|AnonPages):' /proc/meminfo
  echo "inflight: $(cat /sys/block/$DISK/inflight)"
  echo "stat: $(cat /sys/block/$DISK/stat)"
  for f in /sys/fs/ext4/${DISK}p2/lifetime_write_kbytes; do
    if [ -r "$f" ]; then echo "lifetime_write_kbytes: $(cat "$f")"; fi
  done
  for f in /proc/fs/jbd2/${DISK}p2-*/info; do
    if [ -r "$f" ]; then echo "jbd2 info:"; sed 's/^/  /' "$f"; fi
  done
  echo "busiest processes:"
  ps -eo pid,stat,pcpu,rss,comm --sort=-pcpu | head -8 | sed 's/^/  /'
  return 0
}

if [ "${SETTLE:-1}" != 0 ]; then
  sync
  i=0
  while :; do
    dw=$(awk '/^(Dirty|Writeback):/ { s += $2 } END { print s + 0 }' /proc/meminfo)
    if [ "$dw" -lt 1024 ]; then break; fi
    i=$((i + 1))
    if [ "$i" -ge 240 ]; then echo "run.sh: Dirty + Writeback still $dw kB after 120 s" >&2; break; fi
    sleep 0.5
  done
  sleep 5
fi

state > "$TMPD/$name.before"
status=0
"$SAMPLER" -i 10 -d "$DISK" -j "jbd2/${DISK}p2" -o "$TMPD/$name.samples.tsv" -- \
  "$M" "$here/stall_loop.rb" source="$FRAMES" log="$TMPD/$name.frames.tsv" "$@" \
  > "$TMPD/$name.out" 2>&1 || status=$?
state > "$TMPD/$name.after"
echo "exit status: $status" >> "$TMPD/$name.out"
for f in "$TMPD/$name".*; do
  cp "$f" "$LOGS/"
  rm "$f"
done
grep '^frames 1' "$LOGS/$name.out" || true
exit "$status"
