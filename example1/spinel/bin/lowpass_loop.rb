# Spinel version of ../../lowpass_loop.rb.
#
# Differences from ../../lowpass_loop.rb:
# - Loads the Spinel packages with require (mruby compiles the gems in).
# - Times each frame on the host with GPU::Camera.now instead of GPU.profile,
#   because mruby-gpu-runtime's Spinel binding does not have GPU.profile yet.
#   Per-dispatch GPU times, wait counts, and prof.table are omitted.
#
#   example1/spinel/build/bin/lowpass_loop [source] [frames] [prefix]
require "gpu_camera"
require "gpu_kernel"
require "gpu_image"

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

frame = out = nil
walls = []
count.times do |i|
  t0 = GPU::Camera.now
  frame = cam.read_gray
  if frame.nil? && is_file          # the end of the file: start again
    cam.rewind
    frame = cam.read_gray
  end
  img = GPU::SFloat.cast(frame)[112...368, 192...448]
  out = (img.fft2 * low.(f.reshape(1, 256), f.reshape(256, 1))).ifft2.real
  out.colormap.write_png("lowpass.png")
  GPU.sync
  wall_ms = (GPU::Camera.now - t0) * 1000.0
  walls << wall_ms
  puts "frame %3d: wall %9.3f ms" % [i, wall_ms]
end
cam.close

def median(values)
  sorted = values.sort
  n = sorted.size
  n.odd? ? sorted[n / 2] : (sorted[n / 2 - 1] + sorted[n / 2]) / 2.0
end

later = walls[1..-1] || []
if later.empty?
  puts "one frame only: no summary (the first frame also creates the pipelines)"
else
  med = median(later)
  puts "frames 1..#{walls.size - 1}: wall median %.3f ms, min %.3f, max %.3f; %.1f frames/s" %
       [med, later.min, later.max, 1000.0 / med]
end
puts "timing: host wall clock via GPU::Camera.now (GPU.profile is not yet in Spinel)"

if prefix
  frame.write_png(prefix + "frame.png")
  File.open(prefix + "out.f32", "wb") do |file|
    out.to_a.each { |row| file.write(row.pack("e*")) }
  end
  puts
  puts "wrote #{prefix}frame.png (the luma that was read) and #{prefix}out.f32 (the result, float32 [256, 256])"
end
