# analyze.py on the logs of session1

Made with `python3 analyze.py logs/session1`; the logs are on the Pi, in ~/ra-grant/w-png-write-stalls/logs/session1.

## Runs, in the order they ran (ms; frames after the first; bursts: 3 or more frames in a row over 100 ms)

| run | median | mean | p99 | slowest | >100 | >300 | >1000 | bursts | longest | lost s | in file | MB to card | ms/write | card stall max | commits | jbd2 D | min avail MB | reclaim | load |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| warmup | 28.44 | 28.66 | 31.7 | 32.3 | 0 | 0 | 0 | 0 | 0 | 0.05 | 52 % | 6.9 | 9.60 | 0 | 1 | 0 % | 1425 | 0 | 0.43 |
| sd-on-1 | 28.13 | 28.98 | 49.6 | 212.5 | 2 | 0 | 0 | 0 | 1 | 1.28 | 94 % | 84.4 | 14.89 | 220 | 7 | 0 % | 1406 | 0 | 0.43 |
| sd-off-1 | 30.79 | 31.44 | 49.1 | 87.2 | 0 | 0 | 0 | 0 | 0 | 1.08 | 69 % | 83.8 | 11.38 | 80 | 7 | 0 % | 1366 | 0 | 0.74 |
| sd-off-2 | 30.75 | 31.67 | 49.8 | 96.1 | 0 | 0 | 0 | 0 | 0 | 1.37 | 73 % | 83.8 | 11.64 | 110 | 9 | 0 % | 1349 | 0 | 0.69 |
| sd-on-2 | 28.20 | 28.49 | 36.5 | 74.5 | 0 | 0 | 0 | 0 | 0 | 0.64 | 90 % | 83.7 | 9.36 | 70 | 6 | 0 % | 1400 | 0 | 0.87 |
| sd-on-3 | 28.27 | 29.41 | 55.2 | 204.1 | 3 | 0 | 0 | 0 | 2 | 1.68 | 95 % | 84.9 | 20.21 | 210 | 7 | 0 % | 1390 | 0 | 0.97 |
| sd-off-3 | 30.71 | 31.50 | 50.0 | 83.1 | 0 | 0 | 0 | 0 | 0 | 1.24 | 71 % | 84.4 | 14.70 | 70 | 7 | 0 % | 1322 | 0 | 1.15 |
| sd-off-4 | 30.79 | 31.61 | 49.9 | 89.4 | 0 | 0 | 0 | 0 | 0 | 1.27 | 71 % | 84.3 | 12.71 | 100 | 11 | 0 % | 1335 | 0 | 1.12 |
| sd-on-4 | 28.10 | 28.82 | 45.5 | 110.7 | 1 | 0 | 0 | 0 | 1 | 1.12 | 95 % | 84.5 | 15.24 | 110 | 7 | 0 % | 1407 | 0 | 1.09 |
| shm-on-1 | 27.95 | 28.04 | 31.0 | 32.2 | 0 | 0 | 0 | 0 | 0 | 0.39 | 82 % | 0.1 | 12.32 | 0 | 2 | 0 % | 1382 | 0 | 0.96 |
| shm-off-1 | 30.55 | 30.97 | 44.1 | 54.9 | 0 | 0 | 0 | 0 | 0 | 0.77 | 55 % | 0.1 | 10.00 | 0 | 1 | 0 % | 1363 | 0 | 0.81 |
| ren-on-1 | 28.40 | 32.31 | 134.6 | 632.6 | 18 | 2 | 0 | 1 | 18 | 5.00 | 98 % | 84.0 | 18.82 | 370 | 7 | 2 % | 1407 | 0 | 1.10 |
| ren-off-1 | 30.92 | 31.95 | 51.5 | 86.2 | 0 | 0 | 0 | 0 | 0 | 1.51 | 74 % | 84.6 | 16.37 | 100 | 7 | 0 % | 1335 | 0 | 0.98 |
| split-on-1 | 28.16 | 29.08 | 41.3 | 403.0 | 1 | 1 | 0 | 0 | 1 | 1.39 | 95 % | 84.5 | 24.14 | 80 | 7 | 0 % | 1397 | 0 | 0.65 |
| split-off-1 | 30.77 | 31.57 | 45.5 | 123.4 | 1 | 0 | 0 | 0 | 1 | 1.23 | 74 % | 83.8 | 12.23 | 90 | 8 | 0 % | 1363 | 0 | 0.89 |
| inplace-on-1 | 27.91 | 28.06 | 31.7 | 47.3 | 0 | 0 | 0 | 0 | 0 | 0.45 | 86 % | 1.0 | 16.92 | 0 | 7 | 0 % | 1422 | 0 | 0.89 |
| inplace-off-1 | 30.61 | 31.12 | 43.9 | 74.0 | 0 | 0 | 0 | 0 | 0 | 0.90 | 54 % | 1.1 | 12.97 | 0 | 7 | 0 % | 1356 | 0 | 0.90 |
| inplace-off-2 | 30.61 | 31.10 | 43.2 | 61.5 | 0 | 0 | 0 | 0 | 0 | 0.86 | 53 % | 0.4 | 10.47 | 0 | 7 | 0 % | 1335 | 0 | 0.79 |
| inplace-on-2 | 27.89 | 28.03 | 31.4 | 78.5 | 0 | 0 | 0 | 0 | 0 | 0.44 | 85 % | 0.5 | 12.62 | 60 | 6 | 0 % | 1419 | 0 | 0.80 |
| split-off-2 | 30.81 | 31.99 | 49.9 | 165.1 | 3 | 0 | 0 | 0 | 1 | 1.68 | 80 % | 84.4 | 19.44 | 130 | 7 | 0 % | 1330 | 0 | 0.89 |
| split-on-2 | 28.15 | 28.63 | 42.7 | 78.5 | 0 | 0 | 0 | 0 | 0 | 0.87 | 92 % | 84.4 | 13.11 | 90 | 6 | 0 % | 1395 | 0 | 1.17 |
| ren-off-2 | 30.80 | 31.42 | 47.7 | 77.2 | 0 | 0 | 0 | 0 | 0 | 0.99 | 62 % | 84.1 | 9.85 | 70 | 8 | 0 % | 1351 | 0 | 1.00 |
| ren-on-2 | 28.37 | 29.43 | 55.1 | 85.6 | 0 | 0 | 0 | 0 | 0 | 1.58 | 96 % | 84.7 | 16.87 | 100 | 7 | 0 % | 1408 | 0 | 1.08 |
| shm-off-2 | 30.55 | 30.97 | 44.4 | 53.9 | 0 | 0 | 0 | 0 | 0 | 0.80 | 56 % | 0.8 | 18.05 | 0 | 4 | 0 % | 1358 | 0 | 1.05 |
| shm-on-2 | 27.89 | 27.98 | 30.7 | 32.4 | 0 | 0 | 0 | 0 | 0 | 0.40 | 84 % | 0.1 | 8.85 | 0 | 2 | 0 % | 1382 | 0 | 1.22 |
| sd-off-5 | 30.77 | 35.31 | 107.7 | 1508.6 | 13 | 6 | 1 | 1 | 12 | 5.70 | 94 % | 83.8 | 21.76 | 500 | 8 | 1 % | 1367 | 0 | 0.97 |
| sd-on-5 | 28.15 | 28.87 | 41.1 | 119.2 | 1 | 0 | 0 | 0 | 1 | 1.14 | 94 % | 84.4 | 14.82 | 120 | 7 | 0 % | 1402 | 0 | 0.72 |

## Variants

| variant | runs | medians | means | slowest | >100 | >300 | >1000 | bursts | lost s | file step, median | file step, slowest |
|---|---|---|---|---|---|---|---|---|---|---|---|
| warmup | 1 | 28.44 | 28.66 | 32 | 0 | 0 | 0 | 0 | 0.0 | 27.05 | 29 |
| sd-on | 5 | 28.13, 28.20, 28.27, 28.10, 28.15 | 28.98, 28.49, 29.41, 28.82, 28.87 | 212, 74, 204, 111, 119 | 7 | 0 | 0 | 0 | 1.3, 0.6, 1.7, 1.1, 1.1 | 26.80, 26.85, 26.93, 26.80, 26.79 | 211, 73, 203, 109, 118 |
| sd-off | 5 | 30.79, 30.75, 30.71, 30.79, 30.77 | 31.44, 31.67, 31.50, 31.61, 35.31 | 87, 96, 83, 89, 1509 | 13 | 6 | 1 | 1 | 1.1, 1.4, 1.2, 1.3, 5.7 | 26.90, 26.91, 26.88, 26.91, 26.92 | 83, 92, 78, 85, 1503 |
| shm-on | 2 | 27.95, 27.89 | 28.04, 27.98 | 32, 32 | 0 | 0 | 0 | 0 | 0.4, 0.4 | 26.60, 26.54 | 29, 30 |
| shm-off | 2 | 30.55, 30.55 | 30.97, 30.97 | 55, 54 | 0 | 0 | 0 | 0 | 0.8, 0.8 | 26.67, 26.70 | 51, 50 |
| ren-on | 2 | 28.40, 28.37 | 32.31, 29.43 | 633, 86 | 18 | 2 | 0 | 1 | 5.0, 1.6 | 27.06, 27.07 | 631, 84 |
| ren-off | 2 | 30.92, 30.80 | 31.95, 31.42 | 86, 77 | 0 | 0 | 0 | 0 | 1.5, 1.0 | 27.02, 26.96 | 82, 74 |
| split-on | 2 | 28.16, 28.15 | 29.08, 28.63 | 403, 79 | 1 | 1 | 0 | 0 | 1.4, 0.9 | 26.85, 26.86 | 402, 75 |
| split-off | 2 | 30.77, 30.81 | 31.57, 31.99 | 123, 165 | 4 | 0 | 0 | 0 | 1.2, 1.7 | 26.92, 26.93 | 119, 161 |
| inplace-on | 2 | 27.91, 27.89 | 28.06, 28.03 | 47, 78 | 0 | 0 | 0 | 0 | 0.4, 0.4 | 26.58, 26.56 | 46, 77 |
| inplace-off | 2 | 30.61, 30.61 | 31.12, 31.10 | 74, 62 | 0 | 0 | 0 | 0 | 0.9, 0.9 | 26.71, 26.74 | 70, 48 |

## The pool on against off

| writing | pool | runs | lost s, each run | mean | frames over 100 ms, each run | mean | p (lost s) | p (over 100) |
|---|---|---|---|---|---|---|---|---|
| sd | on | 5 | 1.28, 0.64, 1.68, 1.12, 1.14 | 1.17 | 2, 0, 3, 1, 1 | 1.4 | 0.37 | 1.00 |
| sd | off | 5 | 1.08, 1.37, 1.24, 1.27, 5.70 | 2.13 | 0, 0, 0, 0, 13 | 2.6 |  |  |
| shm | on | 2 | 0.39, 0.40 | 0.40 | 0, 0 | 0.0 | 0.33 | 1.00 |
| shm | off | 2 | 0.77, 0.80 | 0.78 | 0, 0 | 0.0 |  |  |
| ren | on | 2 | 5.00, 1.58 | 3.29 | 18, 0 | 9.0 | 0.33 | 1.00 |
| ren | off | 2 | 1.51, 0.99 | 1.25 | 0, 0 | 0.0 |  |  |
| split | on | 2 | 1.39, 0.87 | 1.13 | 1, 0 | 0.5 | 0.67 | 0.67 |
| split | off | 2 | 1.23, 1.68 | 1.46 | 1, 3 | 2.0 |  |  |
| inplace | on | 2 | 0.45, 0.44 | 0.44 | 0, 0 | 0.0 | 0.33 | 1.00 |
| inplace | off | 2 | 0.90, 0.86 | 0.88 | 0, 0 | 0.0 |  |  |

## Slow frames (over 100 ms)

| run | slow frames | by quarter of the run | in file step | CPU ms, all frames | CPU ms, slow frames | slow frames in a card stall | where the thread slept (samples in the file step of slow frames) |
|---|---|---|---|---|---|---|---|
| warmup | 0 | 0 0 0 0 | – | 21.4 | – | 0 | – |
| sd-on-1 | 2 | 2 0 0 0 | 100 % | 21.4 | 22.5 | 2 | D:folio_wait_bit_common 26, S:drm_syncobj_array_wait_timeout.constprop.0 1 |
| sd-off-1 | 0 | 0 0 0 0 | – | 24.2 | – | 0 | – |
| sd-off-2 | 0 | 0 0 0 0 | – | 24.2 | – | 0 | – |
| sd-on-2 | 0 | 0 0 0 0 | – | 21.4 | – | 0 | – |
| sd-on-3 | 3 | 2 1 0 0 | 100 % | 21.4 | 21.9 | 2 | D:folio_wait_bit_common 35, S:drm_syncobj_array_wait_timeout.constprop.0 2 |
| sd-off-3 | 0 | 0 0 0 0 | – | 24.1 | – | 0 | – |
| sd-off-4 | 0 | 0 0 0 0 | – | 24.2 | – | 0 | – |
| sd-on-4 | 1 | 1 0 0 0 | 99 % | 21.4 | 24.5 | 0 | D:folio_wait_bit_common 7, S:drm_syncobj_array_wait_timeout.constprop.0 1 |
| shm-on-1 | 0 | 0 0 0 0 | – | 21.3 | – | 0 | – |
| shm-off-1 | 0 | 0 0 0 0 | – | 23.7 | – | 0 | – |
| ren-on-1 | 18 | 0 5 13 0 | 100 % | 21.4 | 23.9 | 18 | D:mmc_blk_rw_wait 323, D:do_get_write_access 38, S:drm_syncobj_array_wait_timeout.constprop.0 18 |
| ren-off-1 | 0 | 0 0 0 0 | – | 24.3 | – | 0 | – |
| split-on-1 | 1 | 0 0 0 1 | 100 % | 21.4 | 21.5 | 0 | D:folio_wait_bit_common 37, S:drm_syncobj_array_wait_timeout.constprop.0 1 |
| split-off-1 | 1 | 0 0 1 0 | 100 % | 24.2 | 23.4 | 1 | D:folio_wait_bit_common 10, S:drm_syncobj_array_wait_timeout.constprop.0 1 |
| inplace-on-1 | 0 | 0 0 0 0 | – | 21.3 | – | 0 | – |
| inplace-off-1 | 0 | 0 0 0 0 | – | 24.0 | – | 0 | – |
| inplace-off-2 | 0 | 0 0 0 0 | – | 24.0 | – | 0 | – |
| inplace-on-2 | 0 | 0 0 0 0 | – | 21.3 | – | 0 | – |
| split-off-2 | 3 | 1 1 0 1 | 100 % | 24.2 | 24.3 | 2 | D:folio_wait_bit_common 26, S:drm_syncobj_array_wait_timeout.constprop.0 3, D:rq_qos_wait 2, D:do_get_write_access 2 |
| split-on-2 | 0 | 0 0 0 0 | – | 21.4 | – | 0 | – |
| ren-off-2 | 0 | 0 0 0 0 | – | 24.2 | – | 0 | – |
| ren-on-2 | 0 | 0 0 0 0 | – | 21.4 | – | 0 | – |
| shm-off-2 | 0 | 0 0 0 0 | – | 23.7 | – | 0 | – |
| shm-on-2 | 0 | 0 0 0 0 | – | 21.3 | – | 0 | – |
| sd-off-5 | 13 | 13 0 0 0 | 100 % | 24.2 | 26.0 | 13 | D:folio_wait_bit_common 419, D:do_get_write_access 13, S:drm_syncobj_array_wait_timeout.constprop.0 12, D:mmc_blk_rw_wait 12 |
| sd-on-5 | 1 | 1 0 0 0 | 100 % | 21.4 | 20.6 | 1 | D:folio_wait_bit_common 9 |

| run | encode: median, slowest, lost s | open (truncates): median, slowest, lost s | write: median, slowest, lost s | close: median, slowest, lost s |
|---|---|---|---|---|
| split-on-1 | 26.510, 34.9, 0.45 | 0.109, 374.6, 0.81 | 0.094, 0.2, 0.00 | 0.102, 46.3, 0.11 |
| split-off-1 | 26.598, 42.3, 0.40 | 0.108, 93.3, 0.43 | 0.089, 0.1, 0.00 | 0.100, 47.7, 0.11 |
| split-off-2 | 26.586, 42.5, 0.42 | 0.109, 112.0, 0.80 | 0.090, 0.2, 0.00 | 0.100, 47.5, 0.15 |
| split-on-2 | 26.531, 33.3, 0.37 | 0.108, 32.9, 0.30 | 0.094, 0.2, 0.00 | 0.103, 46.3, 0.16 |

| run | encode: median, slowest, lost s | open (no O_TRUNC): median, slowest, lost s | write: median, slowest, lost s | ftruncate and close: median, slowest, lost s |
|---|---|---|---|---|
| inplace-on-1 | 26.453, 33.0, 0.33 | 0.040, 0.4, 0.00 | 0.042, 0.1, 0.01 | 0.029, 19.4, 0.06 |
| inplace-off-1 | 26.589, 38.1, 0.34 | 0.040, 19.7, 0.04 | 0.039, 11.1, 0.02 | 0.028, 31.7, 0.10 |
| inplace-off-2 | 26.611, 37.1, 0.35 | 0.040, 20.5, 0.04 | 0.039, 0.1, 0.01 | 0.028, 22.1, 0.08 |
| inplace-on-2 | 26.434, 32.3, 0.30 | 0.039, 0.4, 0.00 | 0.042, 0.1, 0.01 | 0.029, 51.6, 0.09 |

| run | write_png to .tmp: median, slowest, lost s | rename: median, slowest, lost s |
|---|---|---|
| ren-on-1 | 26.803, 36.5, 0.58 | 0.199, 597.1, 4.41 |
| ren-off-1 | 26.773, 43.5, 0.48 | 0.195, 54.9, 0.69 |
| ren-off-2 | 26.754, 43.1, 0.41 | 0.194, 46.4, 0.22 |
| ren-on-2 | 26.792, 34.5, 0.58 | 0.198, 57.9, 1.02 |

## The timeline of the slowest frame (sd-off-5, frame 276)

`python3 analyze.py logs/session1 --timeline sd-off-5 --span 0.15`, every row:

Run sd-off-5, frame 276: wall 1508.6 ms, file step 1503.1 ms, CPU 26.5 ms

| t (ms) | frame | Dirty kB | Writeback kB | in flight | writes done | flushes | thread | wchan | jbd2 |
|---|---|---|---|---|---|---|---|---|---|
| -141 | 275 file | 4 | 92 | 2 |  |  | D | folio_wait_bit_common | S |
| -131 | 275 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| -121 | 275 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| -111 | 275 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| -101 | 275 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| -91 | 275 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| -81 | 275 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| -71 | 275 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| -61 | 275 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| -51 | 275 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| -41 | 275 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| -31 | 275 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| -21 | 275 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| -11 | 275 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| -1 | 275 file | 4 | 92 | 2 | +1 | +0 | R | 0 | S |
| 9 | 276 file | 4 | 28 | 2 | +0 | +0 | S | drm_syncobj_array_wait_timeout.constprop.0 | S |
| 19 | 276 file | 4 | 28 | 2 | +0 | +0 | R | 0 | S |
| 29 | 276 file | 4 | 28 | 2 | +0 | +0 | R | 0 | S |
| 39 | 276 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 49 | 276 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 59 | 276 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 69 | 276 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 79 | 276 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 89 | 276 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 99 | 276 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 109 | 276 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 119 | 276 file | 4 | 92 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 129 | 276 file | 4 | 88 | 2 | +1 | +0 | D | folio_wait_bit_common | S |
| 139 | 276 file | 4 | 88 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 149 | 276 file | 4 | 88 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 159 | 276 file | 4 | 88 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 169 | 276 file | 4 | 88 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 179 | 276 file | 4 | 88 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 189 | 276 file | 4 | 88 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 199 | 276 file | 4 | 88 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 209 | 276 file | 4 | 88 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 219 | 276 file | 4 | 88 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 229 | 276 file | 4 | 88 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 239 | 276 file | 4 | 88 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 249 | 276 file | 4 | 88 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 259 | 276 file | 4 | 84 | 2 | +1 | +0 | D | folio_wait_bit_common | S |
| 269 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 279 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 289 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 299 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 309 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 319 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 329 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 339 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 349 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 359 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 369 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 379 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 389 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 399 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 409 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 419 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 429 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 439 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 449 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 459 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 469 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 479 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 489 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 499 | 276 file | 4 | 84 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 509 | 276 file | 4 | 80 | 2 | +1 | +0 | D | folio_wait_bit_common | S |
| 519 | 276 file | 4 | 80 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 529 | 276 file | 4 | 80 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 539 | 276 file | 4 | 80 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 549 | 276 file | 4 | 80 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 559 | 276 file | 4 | 80 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 569 | 276 file | 4 | 80 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 579 | 276 file | 4 | 80 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 589 | 276 file | 4 | 80 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 599 | 276 file | 4 | 80 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 609 | 276 file | 4 | 80 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 619 | 276 file | 4 | 80 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 629 | 276 file | 4 | 80 | 2 | +1 | +0 | D | folio_wait_bit_common | S |
| 639 | 276 file | 4 | 76 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 649 | 276 file | 4 | 76 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 659 | 276 file | 4 | 76 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 669 | 276 file | 4 | 76 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 679 | 276 file | 4 | 76 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 689 | 276 file | 4 | 76 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 699 | 276 file | 4 | 76 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 709 | 276 file | 4 | 76 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 719 | 276 file | 4 | 76 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 729 | 276 file | 4 | 76 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 739 | 276 file | 4 | 76 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 749 | 276 file | 4 | 76 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 759 | 276 file | 4 | 76 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 769 | 276 file | 4 | 72 | 2 | +1 | +0 | D | folio_wait_bit_common | S |
| 779 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 789 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 799 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 809 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 819 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 829 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 839 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 849 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 859 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 869 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 879 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 889 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 899 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 909 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 919 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 929 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 939 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 949 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 959 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 969 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 979 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 989 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 999 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 1009 | 276 file | 4 | 72 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 1019 | 276 file | 4 | 68 | 2 | +1 | +0 | D | folio_wait_bit_common | S |
| 1029 | 276 file | 4 | 68 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 1039 | 276 file | 4 | 68 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 1049 | 276 file | 4 | 68 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 1059 | 276 file | 4 | 68 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 1069 | 276 file | 4 | 68 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 1079 | 276 file | 4 | 68 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 1089 | 276 file | 4 | 68 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 1099 | 276 file | 4 | 68 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 1109 | 276 file | 4 | 68 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 1119 | 276 file | 4 | 68 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 1129 | 276 file | 4 | 68 | 2 | +0 | +0 | D | folio_wait_bit_common | S |
| 1139 | 276 file | 4 | 64 | 1 | +1 | +0 | D | folio_wait_bit_common | S |
| 1149 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1159 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1169 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1179 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1189 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1199 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1209 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1219 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1229 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1239 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1249 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1259 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1269 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1279 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1289 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1299 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1309 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1319 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1329 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1339 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1349 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1359 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1369 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1379 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1389 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1399 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1409 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1419 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1429 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1439 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1449 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1459 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1469 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1479 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1489 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1499 | 276 file | 4 | 64 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1509 | 277 | 4 | 0 | 1 | +1 | +0 | R | 0 | S |
| 1519 | 277 file | 4 | 0 | 1 | +0 | +0 | S | drm_syncobj_array_wait_timeout.constprop.0 | S |
| 1529 | 277 file | 4 | 0 | 1 | +0 | +0 | R | 0 | S |
| 1539 | 277 file | 4 | 0 | 1 | +0 | +0 | R | 0 | S |
| 1549 | 277 file | 4 | 72 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1559 | 277 file | 4 | 72 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1569 | 277 file | 4 | 72 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1579 | 277 file | 4 | 72 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1589 | 277 file | 4 | 72 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1599 | 277 file | 4 | 72 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1609 | 277 file | 4 | 72 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1619 | 277 file | 4 | 72 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1629 | 277 file | 4 | 72 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1639 | 277 file | 4 | 72 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
| 1649 | 277 file | 4 | 72 | 1 | +0 | +0 | D | folio_wait_bit_common | S |
