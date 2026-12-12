#!/bin/sh
# The runs of a plan, one after another, on the Raspberry Pi 5.
#
#   matrix.sh PLAN LOGS
#
# PLAN has one run a line: a name, then the options of stall_loop.rb, in
# which $SD and $SHM stand for the directories of the PNG on the SD card and
# in tmpfs. Blank lines and lines that start with # are skipped. The runs go
# in the order of the file (session1.plan is ABBA).
#
# Environment: M, SAMPLER, FRAMES and SETTLE as for run.sh; SD and SHM.
#
# It writes LOGS/matrix.log as it goes, its pid to LOGS/matrix.pid, and on
# every exit LOGS/matrix.done (all runs ended with status 0) or
# LOGS/matrix.failed (with the status), so that whoever waits for it can wait
# for one of those two files.
set -eu
plan=$1
LOGS=$2
here=$(cd "$(dirname "$0")" && pwd)
: "${M:?}" "${SAMPLER:?}" "${FRAMES:?}" "${SD:?}" "${SHM:?}"
mkdir -p "$LOGS" "$SD" "$SHM"
rm -f "$LOGS/matrix.done" "$LOGS/matrix.failed"
echo $$ > "$LOGS/matrix.pid"

finish() {
  status=$?
  if [ "$status" -eq 0 ]; then
    echo "done $(date '+%Y-%m-%dT%H:%M:%S%z')" > "$LOGS/matrix.done"
  else
    echo "failed with status $status at $(date '+%Y-%m-%dT%H:%M:%S%z')" > "$LOGS/matrix.failed"
  fi
}
trap finish EXIT
trap 'exit 143' TERM
trap 'exit 130' INT
trap 'exit 129' HUP

export M SAMPLER FRAMES LOGS
export TMPD="$SHM/logs"
grep -v -e '^#' -e '^[[:space:]]*$' "$plan" > "$LOGS/plan.txt"
n=$(wc -l < "$LOGS/plan.txt")
k=0
while read -r name args; do
  k=$((k + 1))
  args=$(echo "$args" | sed -e "s|\$SD|$SD|g" -e "s|\$SHM|$SHM|g")
  echo "$(date '+%Y-%m-%dT%H:%M:%S%z') run $k of $n: $name $args" >> "$LOGS/matrix.log"
  # shellcheck disable=SC2086
  sh "$here/run.sh" "$name" $args < /dev/null >> "$LOGS/matrix.log" 2>&1
done < "$LOGS/plan.txt"
echo "$(date '+%Y-%m-%dT%H:%M:%S%z') all $n runs ended" >> "$LOGS/matrix.log"
