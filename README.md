# mruby-gpu-examples

> **Proofs of concept written in mruby with the mruby GPU gems, and how they run on each device.**

🚧 **Planned** as part of the Ruby Association Grant 2026 project "Expanding GPU computing libraries for mruby" ([selection result](https://www.ruby.or.jp/en/news/20261102)). Example 1 runs; the other two are planned.

## Examples

1. [A low-pass filter on camera frames with a 2-D FFT](example1/) (`ifft2(fft2(img) * mask).real` in NumPy): runs on recorded frames on macOS and on Mesa lavapipe, and matches NumPy; also packaged as a [Spinel binary with an AOT kernel table and twin test](example1/README.md#the-spinel-form); the runs with a camera and Spinel Pi 5 measurements are next
2. Aligning two images with phase-only correlation
3. Measuring a desk fan's rotation with both a camera and a single-point LiDAR (PONO TSD20)

Each example is meant to run unchanged on Raspberry Pi, an AMD mini PC, and NVIDIA Jetson AGX Orin. The results for each device will be published here.

## Build

[build_config.rb](build_config.rb) builds mruby with the five GPU gems the examples use: [mruby-gpu-runtime](https://github.com/yujiteshima/mruby-gpu-runtime), [mruby-gpu-narray](https://github.com/yujiteshima/mruby-gpu-narray), [mruby-gpu-kernel](https://github.com/yujiteshima/mruby-gpu-kernel), [mruby-gpu-camera](https://github.com/yujiteshima/mruby-gpu-camera) and [mruby-gpu-image](https://github.com/yujiteshima/mruby-gpu-image).

```sh
git clone --depth 1 --branch 4.0.0 https://github.com/mruby/mruby.git
cd mruby && MRUBY_CONFIG=/path/to/mruby-gpu-examples/build_config.rb rake
```

Each example's README says how to run it. CI runs the examples without a camera, on Mesa lavapipe, with mruby 3.4.0 and 4.0.0.

Progress is tracked in the [GitHub Project](https://github.com/users/yujiteshima/projects/3).

## License

MIT
