# analyze.py on the logs of session2

Made with `python3 analyze.py logs/session2`; the logs are on the Pi, in ~/ra-grant/w-png-write-stalls/logs/session2.

## Runs, in the order they ran (ms; frames after the first; bursts: 3 or more frames in a row over 100 ms)

| run | median | mean | p99 | slowest | >100 | >300 | >1000 | bursts | longest | lost s | in file | MB to card | ms/write | card stall max | commits | jbd2 D | min avail MB | reclaim | load |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| b-on-1 | 28.31 | 29.06 | 48.0 | 96.9 | 0 | 0 | 0 | 0 | 0 | 2.03 | 94 % | 141.0 | 16.18 | 110 | 11 | 0 % | 1386 | 0 | 0.09 |
| b-off-1 | 30.78 | 31.71 | 49.8 | 193.5 | 2 | 0 | 0 | 0 | 1 | 2.33 | 65 % | 142.5 | 12.88 | 210 | 14 | 0 % | 1316 | 0 | 0.86 |
| b-off-2 | 30.82 | 32.09 | 53.6 | 239.8 | 4 | 0 | 0 | 0 | 2 | 2.99 | 72 % | 142.6 | 16.30 | 250 | 13 | 0 % | 1332 | 0 | 0.92 |
| b-on-2 | 28.28 | 29.94 | 57.5 | 450.4 | 8 | 1 | 0 | 1 | 7 | 3.81 | 97 % | 142.4 | 16.28 | 260 | 12 | 1 % | 1374 | 0 | 1.04 |
| b-on-3 | 28.25 | 29.10 | 43.3 | 180.8 | 2 | 0 | 0 | 0 | 1 | 2.18 | 95 % | 142.2 | 13.84 | 180 | 14 | 0 % | 1381 | 0 | 1.21 |
| b-off-3 | 30.73 | 31.85 | 51.2 | 259.9 | 2 | 0 | 0 | 0 | 2 | 2.68 | 68 % | 142.4 | 12.83 | 270 | 14 | 0 % | 1304 | 0 | 1.12 |
| b-off-4 | 30.79 | 31.68 | 50.1 | 153.7 | 1 | 0 | 0 | 0 | 1 | 2.24 | 64 % | 142.7 | 13.08 | 150 | 13 | 0 % | 1314 | 0 | 1.29 |
| b-on-4 | 28.24 | 29.04 | 45.2 | 199.3 | 2 | 0 | 0 | 0 | 1 | 2.13 | 96 % | 142.3 | 15.26 | 210 | 12 | 0 % | 1358 | 0 | 1.29 |

## Variants

| variant | runs | medians | means | slowest | >100 | >300 | >1000 | bursts | lost s | file step, median | file step, slowest |
|---|---|---|---|---|---|---|---|---|---|---|---|
| b-on | 4 | 28.31, 28.28, 28.25, 28.24 | 29.06, 29.94, 29.10, 29.04 | 97, 450, 181, 199 | 12 | 1 | 0 | 1 | 2.0, 3.8, 2.2, 2.1 | 27.01, 26.94, 26.92, 26.91 | 95, 449, 179, 198 |
| b-off | 4 | 30.78, 30.82, 30.73, 30.79 | 31.71, 32.09, 31.85, 31.68 | 194, 240, 260, 154 | 9 | 0 | 0 | 0 | 2.3, 3.0, 2.7, 2.2 | 26.91, 26.91, 26.90, 26.90 | 190, 236, 256, 148 |

## The pool on against off

| writing | pool | runs | lost s, each run | mean | frames over 100 ms, each run | mean | p (lost s) | p (over 100) |
|---|---|---|---|---|---|---|---|---|
| b | on | 4 | 2.03, 3.81, 2.18, 2.13 | 2.54 | 0, 8, 2, 2 | 3.0 | 0.97 | 0.89 |
| b | off | 4 | 2.33, 2.99, 2.68, 2.24 | 2.56 | 2, 4, 2, 1 | 2.2 |  |  |

## Slow frames (over 100 ms)

| run | slow frames | by quarter of the run | in file step | CPU ms, all frames | CPU ms, slow frames | slow frames in a card stall | where the thread slept (samples in the file step of slow frames) |
|---|---|---|---|---|---|---|---|
| b-on-1 | 0 | 0 0 0 0 | – | 21.4 | – | 0 | – |
| b-off-1 | 2 | 1 0 1 0 | 100 % | 24.1 | 44.0 | 2 | D:folio_wait_bit_common 20, S:drm_syncobj_array_wait_timeout.constprop.0 1 |
| b-off-2 | 4 | 1 0 0 3 | 100 % | 24.2 | 24.0 | 2 | D:folio_wait_bit_common 54, S:drm_syncobj_array_wait_timeout.constprop.0 3 |
| b-on-2 | 8 | 1 7 0 0 | 100 % | 21.4 | 23.4 | 7 | D:folio_wait_bit_common 136, D:do_get_write_access 12, S:drm_syncobj_array_wait_timeout.constprop.0 8, D:mmc_blk_rw_wait 7 |
| b-on-3 | 2 | 0 1 1 0 | 100 % | 21.4 | 22.1 | 1 | D:folio_wait_bit_common 22, S:drm_syncobj_array_wait_timeout.constprop.0 1 |
| b-off-3 | 2 | 0 0 2 0 | 100 % | 24.1 | 23.2 | 2 | D:folio_wait_bit_common 33, S:drm_syncobj_array_wait_timeout.constprop.0 2 |
| b-off-4 | 1 | 0 0 0 1 | 99 % | 24.2 | 27.4 | 1 | D:folio_wait_bit_common 11 |
| b-on-4 | 2 | 0 1 0 1 | 100 % | 21.4 | 22.4 | 1 | D:folio_wait_bit_common 27, D:do_get_write_access 5, S:drm_syncobj_array_wait_timeout.constprop.0 2, D:mmc_blk_rw_wait 1 |
