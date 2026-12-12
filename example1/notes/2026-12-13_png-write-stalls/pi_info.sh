#!/bin/sh
# What the runs of examples#11 depend on, on the Raspberry Pi 5: the system,
# the SD card and its file system, the kernel's writeback settings, the tools
# that are there, and the commits of the build. Reads only; needs no sudo.
#
#   sh pi_info.sh [W]        W: the work directory (default: none)
DISK=${DISK:-mmcblk0}
W=${1:-}
show() { printf '%s: ' "$1"; shift; "$@" 2>&1 | tr '\n' ' '; echo; }
show date date '+%Y-%m-%dT%H:%M:%S%z'
show kernel uname -a
show os sh -c '. /etc/os-release && echo "$PRETTY_NAME"'
show model cat /proc/device-tree/model
show uptime uptime
echo "== memory"
free -m
cat /proc/swaps
echo "== file systems"
df -h / /dev/shm
grep -E ' / | /dev/shm ' /proc/mounts
show "ext4 options" cat /proc/fs/ext4/${DISK}p2/options
for f in /sys/fs/ext4/${DISK}p2/lifetime_write_kbytes; do show "$f" cat "$f"; done
for f in /proc/fs/jbd2/${DISK}p2-*/info; do echo "== $f"; cat "$f"; done
echo "== the card"
for f in name type manfid oemid date hwrev fwrev preferred_erase_size erase_size; do
  [ -r /sys/block/$DISK/device/$f ] && show "device/$f" cat /sys/block/$DISK/device/$f
done
for f in scheduler nr_requests max_sectors_kb write_cache rotational; do
  [ -r /sys/block/$DISK/queue/$f ] && show "queue/$f" cat /sys/block/$DISK/queue/$f
done
show "bdi" sh -c "grep -H . /sys/block/$DISK/bdi/* 2>/dev/null"
echo "== writeback"
for f in dirty_ratio dirty_background_ratio dirty_bytes dirty_background_bytes dirty_expire_centisecs \
         dirty_writeback_centisecs swappiness; do
  show "vm.$f" cat /proc/sys/vm/$f
done
grep -E '^nr_dirty(_background)?_threshold ' /proc/vmstat
echo "== what can be measured without sudo"
for t in strace perf iostat vmstat pidstat gcc python3 ruby; do show "$t" sh -c "command -v $t || echo none"; done
show "kernel.perf_event_paranoid" cat /proc/sys/kernel/perf_event_paranoid
show "kernel.yama.ptrace_scope" cat /proc/sys/kernel/yama/ptrace_scope
show "PSI" sh -c 'cat /proc/pressure/io || echo none'
show "/proc/self/wchan readable" sh -c 'cat /proc/1/wchan; echo'
show "delay accounting" sh -c 'cat /proc/sys/kernel/task_delayacct || echo none'
echo "== the GPU"
show vulkaninfo sh -c "vulkaninfo --summary 2>/dev/null | grep -E 'deviceName|driverName|driverInfo|apiVersion' || echo none"
if [ -n "$W" ]; then
  echo "== the build in $W"
  for g in "$W"/gems/mruby-gpu-*; do show "$(basename "$g")" git -C "$g" log -1 --format='%h %s'; done
  show mruby git -C "$W/mruby" log -1 --format='%h %d %s'
  show examples sh -c "git -C '$W/examples' log -1 --format='%h %s' 2>/dev/null || cat '$W/examples/COMMIT'"
fi
echo "== other processes (the busiest)"
ps -eo pid,user,stat,pcpu,rss,etime,comm --sort=-pcpu | head -15
