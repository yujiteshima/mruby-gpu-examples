# Why Example 1's frames block while lowpass.png is written (Raspberry Pi 5)

examples#11, Linear MRBGPU-91. Measured on 2026-12-13.

## The answer

- **What blocks.** `write_png` opens `lowpass.png` with `O_TRUNC` (C's `fopen(path, "wb")`). The root file system is ext4 on the SD card, and it is mounted with `auto_da_alloc`. With that option, closing a file that was truncated to 0 starts writing it to the card at once. In the next frame, the truncation has to drop the previous PNG's pages, and it waits until that write has ended. The thread sleeps in `folio_wait_bit_common`, in state D. Most of the time the card has written the 62 to 70 kB long before. Now and then it is slow and finishes one write about every 125 ms, and then a frame waits 0.1 to 1.5 s, in steps of about 125 ms.
- **The buffer pool does not make it worse.** I ran `write_png` as the example calls it with the pool on and off: 18 runs in ABBA order, with and without a pause between runs. There were 19 frames over 100 ms with the pool on and 22 with it off, in 13,991 frames each (p = 0.93). The longest burst in a run of `write_png`, 12 frames in a row of up to 1509 ms, came with the pool off. Where the card plays no part, the pool makes frames faster: 27.9 ms against 30.6 ms at the median. It also removes the frames of 40 to 55 ms that come about every 40th frame without it: 0 to 2 such frames per 1200 against 28 to 31 (p = 0.029).
- **The fix belongs in mruby-gpu-image's `write_png`.** It should write the PNG over the old file and then cut the file to the new length: `open` without `O_TRUNC`, `write`, `ftruncate`, `close`. I measured exactly these system calls on the Pi in 4 runs of 1200 frames. No frame took over 100 ms (the slowest was 78.5 ms). The card received 0.4 to 1.1 MB per run instead of 84 MB. The patch is [write_png_inplace.patch](2026-12-13_png-write-stalls/write_png_inplace.patch); with it, the gem's tests and Example 1's `check.sh` pass on mruby 4.0.0 and 3.4.0. The example and the pool need no change.

## The question

On a Raspberry Pi 5, the slowest frames of Example 1 wait, with their usual CPU time, while `lowpass_loop.rb` writes `lowpass.png` (line 47: `out.colormap.write_png("lowpass.png")`, the same file in every frame). In mruby-gpu-runtime#29 the waits were longer in the runs with the buffer pool. Without it, there were single frames of 100 to 320 ms. With it, there were also bursts of 10 to 20 frames of 125 to 520 ms each, and single frames of 1.3 and 2.1 s. What blocks the write, does the pool make it worse, and what is the fix?

## What ran

| | commit |
|---|---|
| mruby-gpu-examples | this branch, with PR #7's head 159dc3a merged in (it was a fast-forward). On the Pi, the loop and the sampler ran as of 69e8706, with the plans and `run.sh` of 89c4166 (session 1) and 2a6fab6 (session 2). |
| mruby | 4.0.0 (831da26) on the Pi; 4.0.0 and 3.4.0 (a309524) on the Mac |
| mruby-gpu-runtime | 9acb2ce (main, with the buffer pool of #29) |
| mruby-gpu-narray | f23a588 |
| mruby-gpu-kernel | fc93893 |
| mruby-gpu-camera | 2bc4fa3 |
| mruby-gpu-image | f9475a8 (main; the encoder rewrite of #9 is not merged) |

**The Pi.** A Raspberry Pi 5 Model B Rev 1.1 with 2 GB (1974 MB), running Ubuntu 24.04.4 with kernel 6.8.0-1068-raspi and Mesa 25.2.8 (V3DV on V3D 7.1.10.2).

**Its file system.** The root file system is on the SD card, a SanDisk SK64G made in 09/2025. It is ext4 with `data=ordered`, `delalloc`, `auto_da_alloc` and `commit=5`, and it is 95 % full, with 3.0 GB free. The scheduler is mq-deadline, and `stable_pages_required` is 0. The swap is an 8 GB file on the same card, with 513 MB used. Writeback runs with `dirty_ratio` 20, `dirty_background_ratio` 10, an expiry of 30 s and a period of 5 s. `/dev/shm` is tmpfs, with 988 MB free.

**The frames.** They are the 4 recorded frames of `make_frames.rb`, read over and over; no camera was used. The PNGs are 61,813 to 70,038 bytes.

**The tools.** I installed nothing. strace, iostat, vmstat and pidstat are on the Pi. perf is not, and `perf_event_paranoid` is 4. PSI is on, and delay accounting is off. I did not need strace: the sampler's `wchan` showed where the thread slept, without slowing its system calls.

## Method

The tools are in [2026-12-13_png-write-stalls/](2026-12-13_png-write-stalls/):

| | |
|---|---|
| `stall_loop.rb` | `lowpass_loop.rb`'s frame, inside `GPU.profile` as there, with `Time.now` read between its steps and the thread's CPU time from `/proc/thread-self/schedstat`. The PNG goes to the file in one of five ways (`write=`). `trunc` is `write_png` as the example calls it. `rename` writes `lowpass.png.tmp` with `write_png` and renames it over `lowpass.png`. `split` encodes with `encode_png` and then times `open(O_WRONLY\|O_CREAT\|O_TRUNC)`, `write` and `close` apart: the system calls of `write_png`'s `fopen`, `fwrite` and `fclose`. `inplace` opens the file without `O_TRUNC`, writes over it and cuts it with `ftruncate`: the proposed fix. `none` only encodes. `pool=off` sets `GPU.pool_limit = 0`. It keeps a line per frame in memory and writes them at the end. |
| `sampler.c` | Starts the loop and reads, every 10 ms: `/proc/meminfo` (Dirty, Writeback, MemAvailable, ...); `/proc/vmstat` (the dirty thresholds, reclaim, major faults); the card's line of `/proc/diskstats` (writes completed, requests in flight, flushes); and `/proc/pressure/io` and `memory`. For the loop's main thread it reads the state, the CPU time and `wchan` (the kernel function it sleeps in), and it reads the state of the journal thread `jbd2/mmcblk0p2-8`. Each sample is stamped with `CLOCK_REALTIME`, the clock of `Time.now`. It keeps the samples in memory and writes them when the loop has ended. |
| `run.sh`, `matrix.sh` | One run, and the runs of a plan in order. Before each run: `sync`, then wait until Dirty + Writeback are under 1 MB, then 5 s; with `SETTLE=0`, none of this. While a run goes, nothing but the PNG is written to the card: the logs go to tmpfs and are moved after the run. Around each run, the journal's statistics (`/proc/fs/jbd2/mmcblk0p2-8/info`) and the bytes the file system has written (`lifetime_write_kbytes`). `matrix.sh` writes `matrix.done` or `matrix.failed` on every exit. |
| `analyze.py`, `plot.py` | The tables and the figures, from the logs. |
| `setup.sh`, `pi_info.sh`, `selftest.sh` | The build on the Pi; what the system, the card and its file system are; the tools' own test, which needs no `/proc`. |

There were two sessions, and nothing else ran on the Pi during them:

- **Session 1** (03:25 to 03:44) had a warm-up of 100 frames, then 26 runs of 1200 frames, each about 36 s, each after the settling of `run.sh`. First came `write_png` as the example calls it, with the pool on and off in ABBA order twice. Then came the four other ways of writing, in pairs, going up and back down: tmpfs, rename, split, in place, in place, split, rename, tmpfs. The pairs went on/off going up and off/on coming down. The session ended with one more off/on pair of `write_png`.
- **Session 2** (03:47 to 03:56) had 8 runs of 2000 frames, each about 60 s. It used `write_png` as the example calls it, with the pool on and off in ABBA order twice. Each run started straight after the last, with `SETTLE=0`, as in the runs of runtime#29.

**The measures.**
- A *slow frame* is one over 100 ms; the median frame is 28 to 31 ms.
- The *time lost* by a run is the sum, over its frames, of how much each one took over the run's median.
- The p values are exact permutation tests of the means, with each run one value.

The tables of every run are in [results_session1.md](2026-12-13_png-write-stalls/results_session1.md) and [results_session2.md](2026-12-13_png-write-stalls/results_session2.md). The logs (45 MB) are on the Pi, in `~/ra-grant/w-png-write-stalls/logs/`.

## What blocks the write

**Where the time goes.** In every slow frame, 99 to 100 % of the time over the median was in the file step, and the frame used its usual CPU time. In sd-off-5, for example, its slow frames used 26.0 ms of CPU at the median, against 24.2 ms for all its frames. The thread was in state D, in `folio_wait_bit_common`, waiting for pages to finish their writeback.

**Which call.** The `split` runs time the system calls apart. The long wait was in `open` with `O_TRUNC`, the truncation, and not in `write` or `close`:

| run | `open` with `O_TRUNC`: median, slowest | `write`: median, slowest | `close`: median, slowest |
|---|---|---|---|
| split-on-1 | 0.109 ms, 374.6 ms | 0.094 ms, 0.2 ms | 0.102 ms, 46.3 ms |
| split-off-1 | 0.108 ms, 93.3 ms | 0.089 ms, 0.1 ms | 0.100 ms, 47.7 ms |
| split-off-2 | 0.109 ms, 112.0 ms | 0.090 ms, 0.2 ms | 0.100 ms, 47.5 ms |
| split-on-2 | 0.108 ms, 32.9 ms | 0.094 ms, 0.2 ms | 0.103 ms, 46.3 ms |

(Encoding, with the wait for the GPU, takes 26.5 ms of the 28 ms frame. The file's own system calls take 0.3 ms.)

**What the card did.** The slowest frame of all is frame 276 of sd-off-5, at 1509 ms. During it, the card had 1 or 2 writes in flight and finished one about every 125 ms. Writeback fell by 4 kB at a time. The frame went on when the write that held the old PNG's pages had ended.

![Run sd-off-5 from 7.5 to 12.5 s: each frame's time, Writeback, and the card's requests in flight](2026-12-13_png-write-stalls/timeline_sd-off-5.png)

That 125 ms is the card's own step:
- Over the runs of session 1 that wrote to the card, I took the time between two finished writes while the card had writes in flight. Of 1249 such gaps, 58 were 60 ms or longer.
- These had peaks at 120 to 140 ms (15 gaps) and 240 to 260 ms (15). A few more fell at 360 to 400 ms (4) and at 500 to 520 ms (1).
- So most slow frames come in steps. 46 of the 64 slow frames in the runs that wrote to the card were within 15 ms of a multiple of 125 ms: 123 to 134, 240 to 262, 370 to 381, 504, 633 and 1509 ms. The waits that runtime#29 saw on top of the frame, about 95, 220 and 480 ms, fit the same steps.

**Why a truncation waits.** It is how ext4 replaces a file that a program truncates:
1. `fopen(path, "wb")` truncates the file to 0. ext4 marks such a file, and `close` starts writing it to the disk at once (`auto_da_alloc`, which keeps programs that replace a file this way from losing it in a crash). So every frame's PNG goes to the card when `write_png` returns. That is 84 MB in 1200 frames, as many bytes as the PNGs, against 0.1 MB when the PNG goes to tmpfs.
2. In the next frame, the truncation must drop the previous PNG's pages. Any page still under writeback makes it wait (`truncate_inode_pages` → `folio_wait_writeback`).
3. Normally that write ended a few ms after it started. When the card is busy inside, the truncation waits for as long as the card takes.

**What the card was doing inside cannot be seen from Linux.** SD cards move data out of a fast cache and collect free blocks, and this card does that now and then, for up to 1.5 s. When the runs settled first, the slow frames of `write_png` came in the first 10 s of a run, at frames 48 to 316. When the runs came back to back, they came anywhere in the run. In one case (split-on-1, frame 995, 403 ms), the flusher was writing about 400 kB of other dirty data, probably ext4's metadata, and the PNG's pages waited behind it.

## Each way of writing

Session 1 (1200 frames a run, settled before each run), and session 2 (2000 frames a run, back to back):

| way of writing | pool | runs | median frame | slowest frame, each run (ms) | frames over 100 ms | time lost, each run (s) | MB to the card, each run |
|---|---|---|---|---|---|---|---|
| `write_png`, as now | on | 5 | 28.1–28.3 ms | 212, 74, 204, 111, 119 | 7 (2, 0, 3, 1, 1) | 1.28, 0.64, 1.68, 1.12, 1.14 | 84 |
| | off | 5 | 30.7–30.8 ms | 87, 96, 83, 89, 1509 | 13 (0, 0, 0, 0, 13) | 1.08, 1.37, 1.24, 1.27, 5.70 | 84 |
| `write_png` to tmpfs | on | 2 | 27.9–28.0 ms | 32, 32 | 0 | 0.39, 0.40 | 0.1 |
| | off | 2 | 30.6 ms | 55, 54 | 0 | 0.77, 0.80 | 0.1, 0.8 |
| temporary file, `rename` | on | 2 | 28.4 ms | 633, 86 | 18 (18, 0) | 5.00, 1.58 | 84 |
| | off | 2 | 30.8–30.9 ms | 86, 77 | 0 | 1.51, 0.99 | 84 |
| `open`, `write`, `close` | on | 2 | 28.2 ms | 403, 79 | 1 (1, 0) | 1.39, 0.87 | 84 |
| | off | 2 | 30.8 ms | 123, 165 | 4 (1, 3) | 1.23, 1.68 | 84 |
| written over, `ftruncate` | on | 2 | 27.9 ms | 47, 79 | 0 | 0.45, 0.44 | 1.0, 0.5 |
| | off | 2 | 30.6 ms | 74, 62 | 0 | 0.90, 0.86 | 1.1, 0.4 |
| `write_png`, back to back, 2000 frames | on | 4 | 28.2–28.3 ms | 97, 450, 181, 199 | 12 (0, 8, 2, 2) | 2.03, 3.81, 2.18, 2.13 | 141–142 |
| | off | 4 | 30.7–30.8 ms | 194, 240, 260, 154 | 9 (2, 4, 2, 1) | 2.33, 2.99, 2.68, 2.24 | 142–143 |

![The slowest frame of each run, by way of writing, with the pool on and off](2026-12-13_png-write-stalls/slowest_frames.png)

- **`write_png`, as now:** slow frames in 5 of 10 settled runs and in 7 of 8 back-to-back runs. There were two bursts: 12 frames in a row of up to 1509 ms (pool off), and 7 in a row of up to 450 ms (pool on).
- **To tmpfs:** no frame over 55 ms, and nothing went to the card. This is the lower bound: the PNG costs the same, and the file costs nothing.
- **A temporary file and `rename`:** no better, and it had the longest burst of session 1, 18 frames of 125 to 633 ms. ext4 also starts writing a file renamed over an existing one, in the thread that renames. Dropping the old file waits for that file's writeback in the same way. The wait moved into `rename` (up to 597 ms), where the thread slept in `mmc_blk_rw_wait` (submitting the write) and `do_get_write_access` (the journal). The narray#33 worker found the same on this card: a rename over an existing file is slow.
- **`open`, `write`, `close`:** the same as `write_png`, as it should be; the wait is in the truncating `open`.
- **Written over, then `ftruncate`:** no frame over 80 ms in 4796 frames, and the same frame times as tmpfs. The steps:
  - `open` without `O_TRUNC` took 0.04 ms at the median. Twice, with the pool off, it took 20 ms. That was probably a garbage collection that freed GPU buffers: the steps are timed in Ruby, so a step includes any collection that runs inside it.
  - `write` took 0.04 ms.
  - `ftruncate` and `close` took 0.03 ms at the median, and 52 ms at the most, once.
  - The card received 0.4 to 1.1 MB in a run. The pages stay dirty in memory, and the flusher writes the file now and then, not every frame. `close` starts no write, and the truncation no longer waits for one.

## The buffer pool

| `write_png`, as the example calls it | pool on | pool off | p |
|---|---|---|---|
| settled runs (session 1): frames over 100 ms | 7 in 5 runs | 13 in 5 runs | 1.00 |
| settled runs (session 1): time lost a run, mean | 1.17 s | 2.13 s | 0.37 |
| back to back, as in runtime#29 (session 2): frames over 100 ms | 12 in 4 runs | 9 in 4 runs | 0.89 |
| back to back (session 2): time lost a run, mean | 2.54 s | 2.56 s | 0.97 |
| both: frames over 100 ms, per 1000 frames | 19 in 13,991 | 22 in 13,991 | 0.93 |

The pool does not make the stalls worse:
- It does not change the stalls whether the runs settle first or come back to back.
- The longest burst came with the pool off.
- The image#5 worker saw frames of 2177 and 727 ms with runtime b8ec9c7, which has no pool.
- No run reclaimed memory: `pgscan` stayed at 0, and MemAvailable stayed over 1.3 GB, with the pool's 123 MiB or without it.
- With the pool, the loop writes 9 % more PNGs a second (35.5 frames a second against 32.5). That did not show in the stalls.

Why runtime#29 saw more stalls with the pool, I cannot say for sure:
- Its 2000-frame runs had 60 frames over 100 ms in the 8 pool runs and 11 in the 8 runs without the pool.
- A burst adds 7 to 18 slow frames to one run, so a few runs per arm can differ by chance. Here, one run of 18 held 13 of the 22 slow frames without the pool.
- In those runs, the pool run always came first in its pair, and one of them started right after 60 MB of sample files had been written to the card.
- With ABBA order, and nothing but the PNG written to the card during a run, the difference was gone.

Where the card plays no part (tmpfs and written over: 4 runs against 4), the pool makes the loop better:

| | pool on | pool off | p |
|---|---|---|---|
| median frame | 27.9 ms | 30.6 ms | |
| CPU a frame | 21.3 ms | 23.7–24.0 ms | |
| frames over 40 ms, each run of 1200 | 0, 2, 1, 0 | 28, 31, 31, 28 | 0.029 |
| time lost, each run | 0.39, 0.45, 0.44, 0.40 s | 0.77, 0.90, 0.86, 0.80 s | 0.029 |

Without the pool, about every 40th frame takes over 40 ms (up to 55 ms in tmpfs), from freeing and allocating GPU buffers. The image#5 worker saw the same: +45 ms about every 30th frame. A smaller `GPU.pool_limit` would not help the writes, so I did not try one.

## A smaller PNG (mruby-gpu-image#9)

The conclusion would not change:
- The wait is the time the card takes to finish a write when it is slow, in steps of about 125 ms. A smaller file does not shorten a step: it waits behind the card's own work.
- With `O_TRUNC`, each frame still truncates a file whose last version may be under writeback.
- A smaller file means fewer bytes for the card, and perhaps fewer slow phases.
- The image#5 worker saw the write block for 5 to 72 ms in 4 to 13 of 300 frames with both encoders, the current one and #9's.
- With the fix, the size matters even less: the card gets one version of the file every few seconds, not one every frame.

## The fix

**In mruby-gpu-image, `GPU::Image.write_png`** (`src/png.c`, `image_write_png`). The full patch against f9475a8 is [write_png_inplace.patch](2026-12-13_png-write-stalls/write_png_inplace.patch): `src/png.c`, two paragraphs of `README.md`, and one test. The new write, for everything but Windows:

```c
int fd = open(path, O_WRONLY | O_CREAT, 0666);          /* no O_TRUNC */
if (fd < 0) goto fail;
while (left > 0) {                                       /* write it all */
  ssize_t n = write(fd, p, left);
  if (n < 0 && errno == EINTR) continue;
  if (n < 0) goto fail_fd;
  if (n == 0) { errno = EIO; goto fail_fd; }
  p += n;
  left -= (size_t)n;
}
if (fstat(fd, &st) != 0) goto fail_fd;
/* Only a regular file has a length to cut: a FIFO or /dev/stdout is only written to. */
if (S_ISREG(st.st_mode) && st.st_size > (off_t)len && ftruncate(fd, (off_t)len) != 0) goto fail_fd;
if (close(fd) != 0) goto fail;
```

On Windows it keeps `fopen(path, "wb")`, `fwrite` and `fclose`. It uses POSIX calls, not mruby-io, so the gem still needs no mruby-io, as its README promises.

What changes for a program that uses `write_png`:
- **Readers.** A program that reads the file while `write_png` rewrites it can see the start of the new PNG and the end of the old one. Until now it could see an empty or cut-off file. Neither was atomic.
- **A failed write** (a full disk) leaves the start of the new PNG, and perhaps the end of the old one, instead of a cut-off file.
- **After a crash**, the file may hold old and new bytes, because ext4 no longer writes it out at `close`.
- **Links, FIFOs and devices.** Hard links and symbolic links behave as before: the same file is written. FIFOs, `/dev/stdout` and other files that are not regular are written to and never cut.

Tested on this Mac, with mruby 4.0.0 and 3.4.0:
- The gem's tests pass: 139 tests (138 and the new one, which writes to `/dev/null`), ALL TESTS PASSED with both.
- Example 1's `check.sh` passes with the patched gem (ALL CHECKS PASSED with both). It compares `lowpass.png` with NumPy and with the reference.
- A FIFO with a reader got exactly the PNG.
- On the Pi I ran the same system calls through `stall_loop.rb write=inplace`, not the patched gem itself (the numbers above).

**Not in the example.** Line 47 of `lowpass_loop.rb` is the line of the grant's code, and it can stay. If the gem should keep `O_TRUNC`, the example can do the same itself, in place of line 47:

```ruby
png = out.colormap.encode_png
File.open("lowpass.png", File::WRONLY | File::CREAT) do |file|
  file.write(png)
  file.truncate(png.size)
end
```

Writing the PNG to tmpfs (`/dev/shm`) also works, but `check.sh` and the README expect `lowpass.png` in `example1/`.

**Not in the pool.** `GPU.pool_limit` stays at its default (123 MiB on the Pi). The pool is not the cause, and without it the frames are slower and less even.

As now, the example writes about 2.5 MB a second to the card, 9 GB an hour. Written over, it writes about 0.03 MB a second.

## Tests

- **Mac, this branch.**
  - The five gems' suites passed with mruby 4.0.0 and 3.4.0: runtime 316, narray 761, kernel 313, camera 215 and image 138 tests, ALL TESTS PASSED in each.
  - Example 1's `check.sh` passed with both (ALL CHECKS PASSED).
  - The tools' `selftest.sh` passed with both: 66 checks, ALL TESTS PASSED.
  - All gems were listed by path, in a build directory that git ignores.
- **Mac, the patched mruby-gpu-image:** as above, under "The fix".
- **The Pi.**
  - `setup.sh` built mruby 4.0.0 and the sampler with no warnings (`gcc -Werror`).
  - `selftest.sh`: ALL TESTS PASSED.
  - A smoke run of 2 × 60 frames, then session 1 (27 runs) and session 2 (8 runs). Every run ended with status 0, and every session wrote `matrix.done`.
  - Afterwards I removed the build and the PNGs; the logs are kept.
- **CI** did not run. `ci.yml` runs on pushes to main, on pull requests and by hand, and there is no pull request. This branch adds only files under `example1/notes/`, which CI does not run.

## To run it again

On the Pi, in a directory `W` of your own. Put mruby 4.0.0 in `W/mruby`, the five gems in `W/gems`, and this repository's tree in `W/examples`, with a file `COMMIT` that names its commit:

```sh
N=$W/examples/example1/notes/2026-12-13_png-write-stalls
sh $N/setup.sh $W               # builds mruby and the sampler, runs selftest.sh, writes the frames
export M=$W/mruby/build/host/bin/mruby SAMPLER=$W/bin/sampler \
       FRAMES=$W/examples/example1/frames_640x480.yuyv SD=$W/out SHM=/dev/shm/$USER-png
sh $N/matrix.sh $N/session1.plan $W/logs/session1           # about 20 min
SETTLE=0 sh $N/matrix.sh $N/session2.plan $W/logs/session2  # about 9 min
python3 $N/analyze.py $W/logs/session1
```

The figures, on a machine with matplotlib (`example1/requirements.txt`):

```sh
python plot.py summary logs/session1 logs/session2 slowest_frames.png
python plot.py timeline logs/session1 sd-off-5 timeline_sd-off-5.png --from 7.5 --to 12.5
```

## Found on the way

- gcc 13 on the Pi failed to build the sampler with `-Werror=format-truncation`, over a 128-byte buffer for `"%s/task/%s/stat"`. It is 256 bytes now.
- The Pi's card is 95 % full, and the swap file (8 GB, 513 MB in use) is on the same card.
- In runtime#29's runs, the order was ABAB, with the pool run first in each pair. Here, in ABBA order, the difference between pool and no pool was gone.
- The card finishes writes in steps of about 125 ms when it is slow, so the stalls come in the same steps.
- When the card had rested for 5 s before a run, the slow frames came early in the run. With no rest, they came anywhere.
- On ext4, a rename over the old file is no cure for a truncation: it starts the same write and waits in the same way.
- Example 1 now makes 29 dispatches a frame, not the 26 its README says. Since image f9475a8, `colormap` finds its limits on the GPU: four dispatches for a 256 × 256 image, where there was one dispatch and a read-back of `out`. So a frame is one batch of GPU work, waited for inside `write_png`.

## What is left

- To open the pull request on mruby-gpu-image with [write_png_inplace.patch](2026-12-13_png-write-stalls/write_png_inplace.patch), or, if the gem should keep `O_TRUNC`, to change line 47 of the example as above.
- Once it is merged, to run `lowpass_loop.rb` on the Pi once more with the patched gem. On the Pi I measured the same system calls, not the gem.
- To fix Example 1's README: 26 dispatches a frame becomes 29.
