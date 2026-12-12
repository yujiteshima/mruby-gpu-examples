# Example 1 over many frames, with the time of each frame from GPU.profile.
#
#   mruby lowpass_loop.rb [source] [frames] [prefix]
#
#   source   a V4L2 device (the default is /dev/video0), or a file of raw
#            640x480 YUYV frames; anything that does not start with /dev/ is
#            a file, and it starts again from its first frame when it ends
#   frames   how many frames to filter; the default is 30
#   prefix   if given, the last frame is also written for the comparison with
#            NumPy: <prefix>frame.png is the luma that was read (640x480,
#            grey), and <prefix>out.f32 is the filtered 256x256 before the
#            colormap, as little-endian float32, row after row
#
# Each frame runs the lines of lowpass.rb, and lowpass.png is written again
# for each one. The camera, the frequencies and the fused kernel are made
# once, before the loop.
#
# For each frame it prints the number of dispatches, the time the GPU spent
# on them, and the wall time of the whole frame, the read and the PNG
# included. The first frame also creates the pipelines, so the summary leaves
# it out.

source = ARGV[0] || "/dev/video0"
count  = (ARGV[1] || 30).to_i
prefix = ARGV[2]

info = GPU.info
puts "GPU device: #{info[:device]} (#{info[:backend]})"
is_file = source[0, 5] != "/dev/"
cam = is_file ? GPU::Camera.open_file(source, 640, 480) : GPU::Camera.open(source, 640, 480)
raise "#{source} gives #{cam.width}x#{cam.height}, not 640x480" unless cam.width == 640 && cam.height == 480

f   = GPU.fftfreq(256)
low = GPU.fuse { |x, y| where(x * x + y * y < 0.01, 1.0, 0.0) } # one kernel

frame = out = prof = nil
rows = []
count.times do |i|
  prof = GPU.profile do
    frame = cam.read_gray
    if frame.nil? && is_file          # the end of the file: start again
      cam.rewind
      frame = cam.read_gray
    end
    img = GPU::SFloat.cast(frame)[112...368, 192...448]
    out = (img.fft2 * low.(f.reshape(1, 256), f.reshape(256, 1))).ifft2.real
    out.colormap.write_png("lowpass.png")
  end
  gpu_us = 0.0
  prof.dispatches.each { |d| gpu_us += d[:time_us] }
  rows << [prof.dispatches.size, gpu_us, prof.time_us, prof.waits.size]
  puts "frame %3d: %3d dispatches, %d waits, GPU %9.3f ms, wall %9.3f ms" %
       [i, rows[-1][0], rows[-1][3], gpu_us / 1000.0, prof.time_us / 1000.0]

  # Until mruby-gpu-runtime#24 is fixed, the GC does not know how much
  # device memory an array holds, so it runs too late and a long loop runs
  # out of device memory on a Raspberry Pi. Collect after every frame for now.
  GC.start
end
cam.close

def median(values)
  sorted = values.sort
  n = sorted.size
  n.odd? ? sorted[n / 2] : (sorted[n / 2 - 1] + sorted[n / 2]) / 2.0
end

later = rows[1..-1] || []
if later.empty?
  puts "one frame only: no summary (the first frame also creates the pipelines)"
else
  wall = later.map { |r| r[2] }
  puts "frames 1..#{rows.size - 1}: #{later[0][0]} dispatches a frame; " +
       "GPU median %.3f ms; wall median %.3f ms, min %.3f, max %.3f; %.1f frames/s" %
       [median(later.map { |r| r[1] }) / 1000.0, median(wall) / 1000.0,
        wall.min / 1000.0, wall.max / 1000.0, 1.0e6 / median(wall)]
end
puts "dispatch time: " + (prof.clock == :gpu ? "GPU time from timestamp queries" :
                          "CPU-side, an equal share of each batch (no timestamp queries)")
puts
puts "The last frame:"
puts prof.table

if prefix
  frame.write_png(prefix + "frame.png")
  File.open(prefix + "out.f32", "wb") do |file|
    out.to_a.each { |row| file.write(row.pack("e*")) }
  end
  puts
  puts "wrote #{prefix}frame.png (the luma that was read) and #{prefix}out.f32 (the result, float32 [256, 256])"
end
