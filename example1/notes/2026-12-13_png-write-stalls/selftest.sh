#!/bin/sh
# The self-test of the tools of examples#11. It needs no /proc, so it runs on
# a Mac as well as on the Raspberry Pi:
#
#   MRUBY=/path/to/mruby [PYTHON=python3] [CC=cc] sh selftest.sh
#
# MRUBY is an mruby built with ../../../build_config.rb. The test builds the
# sampler with -Werror, runs it over a made-up /proc and checks what it read,
# runs stall_loop.rb in its four write modes beside the sampler and checks
# their PNG against the one lowpass_loop.rb writes for the same frame, and
# runs analyze.py on the logs. The last line is ALL TESTS PASSED.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
ex1=$(cd "$here/../.." && pwd)
MRUBY=${MRUBY:-mruby}
PYTHON=${PYTHON:-python3}
CC=${CC:-cc}
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
fail=0
check() {
  if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected '$3', got '$2'"; fail=1; fi
}

echo "== the sampler"
$CC -O2 -Wall -Wextra -Werror -o "$T/sampler" "$here/sampler.c"
P="$T/root/proc"
mkdir -p "$P/pressure" "$P/4242/task/4242" "$P/77"
printf 'MemTotal:        2021392 kB\nMemFree:          912345 kB\nMemAvailable:    1500000 kB\nBuffers:           12345 kB\nCached:           600000 kB\nSwapCached:            0 kB\nDirty:               180 kB\nWriteback:            64 kB\nAnonPages:        150000 kB\nMapped:            90000 kB\nShmem:            130000 kB\nWritebackTmp:          0 kB\n' > "$P/meminfo"
printf 'nr_free_pages 228086\nnr_dirty 45\nnr_writeback 16\nnr_writeback_temp 0\nnr_dirtied 123456\nnr_written 120000\nnr_dirty_threshold 60000\nnr_dirty_background_threshold 30000\npgpgout 2\npgmajfault 345\npgsteal_kswapd 10\npgsteal_direct 0\npgscan_kswapd 20\npgscan_direct 1\nallocstall_dma 0\nallocstall_dma32 0\nallocstall_normal 3\nallocstall_movable 4\nworkingset_refault_anon 5\nworkingset_refault_file 99\n' > "$P/vmstat"
printf '   7       0 loop0 10 0 20 1 0 0 0 0 0 1 1 0 0 0 0 0 0\n 179       0 mmcblk0 49506 15230 3399574 73560 389012 238511 9937274 1729346 2 491072 1825012 0 0 0 0 30215 22105\n 179       2 mmcblk0p2 49000 15000 3300000 73000 388000 238000 9930000 1729000 2 490000 1824000 0 0 0 0 0 0\n' > "$P/diskstats"
printf 'some avg10=0.00 avg60=0.00 avg300=0.00 total=123456\nfull avg10=0.00 avg60=0.00 avg300=0.00 total=65432\n' > "$P/pressure/io"
printf 'some avg10=0.00 avg60=0.00 avg300=0.00 total=111\nfull avg10=0.00 avg60=0.00 avg300=0.00 total=22\n' > "$P/pressure/memory"
printf '4242 (mruby (x)) D 4000 4242 4000 34816 4242 4194304 1500 0 7 0 120 30 0 0 20 0 9 0 123456\n' > "$P/4242/task/4242/stat"
printf '1234567890 2345678 9999\n' > "$P/4242/schedstat"
printf 'folio_wait_bit_common' > "$P/4242/wchan"
printf 'rchar: 1\nwchar: 2\nsyscr: 3\nsyscw: 4\nread_bytes: 5\nwrite_bytes: 6\ncancelled_write_bytes: 7\n' > "$P/4242/io"
printf 'mruby\n' > "$P/4242/comm"
printf 'jbd2/mmcblk0p2-\n' > "$P/77/comm"
printf '77 (jbd2/mmcblk0p2-) S 2 0 0 0 -1 2129984 0 0 0 0 0 52 0 0 20 0 1 0 75\n' > "$P/77/stat"

status=0
"$T/sampler" -r "$T/root" -P 4242 -i 10 -t 0.2 -o "$T/s.tsv" -- sleep 0.3 || status=$?
check "the sampler's exit status is the command's" "$status" 0
lines=$(grep -c -v '^#' "$T/s.tsv")
check "at least 30 samples in 0.5 s at 10 ms" "$([ "$lines" -ge 31 ] && echo yes || echo "no ($lines lines)")" yes
col() {   # the value of column $1 in the first sample
  awk -F'\t' -v name="$1" '/^#/ { next } !h { for (i = 1; i <= NF; i++) c[$i] = i; h = 1; next } { print $c[name]; exit }' "$T/s.tsv"
}
for kv in mem_free=912345 mem_avail=1500000 cached=600000 dirty=180 writeback=64 shmem=130000 anon=150000 \
          nr_dirty=45 nr_writeback=16 dirty_thresh=60000 dirty_bg_thresh=30000 nr_dirtied=123456 \
          nr_written=120000 pgmajfault=345 pgscan_kswapd=20 pgscan_direct=1 pgsteal_kswapd=10 \
          pgsteal_direct=0 allocstall=7 refault_file=99 wr_ios=389012 wr_sectors=9937274 wr_ms=1729346 \
          in_flight=2 io_ms=491072 flush_ios=30215 flush_ms=22105 io_some_us=123456 io_full_us=65432 \
          mem_some_us=111 mem_full_us=22 state=D cpu_ns=1234567890 runq_ns=2345678 majflt=7 \
          wchan=folio_wait_bit_common write_bytes=6 cancelled_bytes=7 jbd2_state=S; do
  check "sampler column ${kv%%=*}" "$(col "${kv%%=*}")" "${kv#*=}"
done
status=0
"$T/sampler" -r "$T/root" -P 4242 -o "$T/s2.tsv" -- sh -c 'exit 3' || status=$?
check "the sampler passes on a failed command's status" "$status" 3

echo "== stall_loop.rb, in its four write modes, beside the sampler"
frames="$ex1/frames_640x480.yuyv"
[ -f "$frames" ] || "$MRUBY" "$ex1/make_frames.rb" 4 > /dev/null
mkdir -p "$T/logs" "$T/run"
for mode in trunc rename split inplace none; do
  case $mode in
    trunc) name=sd-1 ;; rename) name=ren-1 ;; split) name=split-1 ;; inplace) name=inplace-1 ;; none) name=none-1 ;;
  esac
  echo "$name" >> "$T/logs/plan.txt"
  status=0
  (cd "$T/run" && "$T/sampler" -r "$T/root" -P 4242 -t 0.1 -o "$T/logs/$name.samples.tsv" -- \
     "$MRUBY" "$here/stall_loop.rb" source="$frames" frames=8 write=$mode pool=off \
     out="$T/run/$mode.png" log="$T/logs/$name.frames.tsv" > "$T/logs/$name.out" 2>&1) || status=$?
  check "stall_loop.rb write=$mode: exit status" "$status" 0
  check "stall_loop.rb write=$mode: a line per frame" "$(wc -l < "$T/logs/$name.frames.tsv" | tr -d ' ')" 9
done
(cd "$T/run" && "$MRUBY" "$ex1/lowpass_loop.rb" "$frames" 8 > /dev/null)
# A longer file first, so that inplace must cut it to the PNG's length.
head -c 200000 "$frames" > "$T/run/inplace2.png"
(cd "$T/run" && "$MRUBY" "$here/stall_loop.rb" source="$frames" frames=8 write=inplace pool=off \
   out="$T/run/inplace2.png" > /dev/null 2>&1)
for mode in trunc rename split inplace inplace2; do
  check "write=$mode writes lowpass_loop.rb's PNG of the same frame" \
    "$(cmp -s "$T/run/lowpass.png" "$T/run/$mode.png" && echo same || echo different)" same
done
check "write=rename leaves no .tmp file" "$([ -e "$T/run/rename.png.tmp" ] && echo left || echo none)" none
check "write=none writes no file" "$([ -e "$T/run/none.png" ] && echo written || echo none)" none
"$MRUBY" "$here/stall_loop.rb" frames=1 bogus=1 > "$T/bogus.out" 2>&1 && status=0 || status=$?
check "stall_loop.rb refuses an unknown option" "$([ "$status" -ne 0 ] && grep -q 'unknown option bogus=1' "$T/bogus.out" && echo refused || echo accepted)" refused

echo "== analyze.py"
status=0
"$PYTHON" "$here/analyze.py" "$T/logs" > "$T/analysis.md" 2>&1 || status=$?
check "analyze.py: exit status" "$status" 0
check "analyze.py: a row for each run" \
  "$(awk '/^## Runs/ { s = 1; next } /^## / { s = 0 } s && /^\| (sd|ren|split|inplace|none)-1 \|/' "$T/analysis.md" | wc -l | tr -d ' ')" 5
check "analyze.py: the split run's calls" "$(grep -c '^| split-1 | [0-9.]*, ' "$T/analysis.md")" 1
check "analyze.py: the inplace run's calls" "$(grep -c '^| inplace-1 | [0-9.]*, ' "$T/analysis.md")" 1
status=0
"$PYTHON" "$here/analyze.py" "$T/logs" --timeline split-1 > "$T/timeline.md" 2>&1 || status=$?
check "analyze.py --timeline: exit status" "$status" 0
check "analyze.py --timeline: samples in the window" "$([ "$(grep -c '^| [0-9-]' "$T/timeline.md")" -ge 10 ] && echo yes || echo no)" yes

if [ "$fail" -eq 0 ]; then echo "ALL TESTS PASSED"; else echo "SOME TESTS FAILED"; exit 1; fi
