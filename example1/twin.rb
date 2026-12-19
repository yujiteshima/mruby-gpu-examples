# Twin test program for Example 1: runs Example 1's pipeline over N frames of a
# raw 640x480 YUYV file and writes each frame's filtered float32 result and
# PNG, plus stdout lines without Floats so mruby and Spinel print the exact
# same bytes (see mruby-gpu-runtime's docs/spinel.md, section 11).
#
#   mruby example1/twin.rb [source] [frames] [out_dir]
#   example1/spinel/build/bin/twin [source] [frames] [out_dir]
#
# Defaults: frames_640x480.yuyv, 4 frames, current directory.

source  = ARGV[0] || "frames_640x480.yuyv"
count   = (ARGV[1] || 4).to_i
out_dir = ARGV[2] || "."

cam = GPU::Camera.open_file(source, 640, 480)
raise "#{source} gives #{cam.width}x#{cam.height}, not 640x480" unless cam.width == 640 && cam.height == 480

f   = GPU.fftfreq(256)
low = GPU.fuse { |x, y| where(x * x + y * y < 0.01, 1.0, 0.0) } # one kernel

count.times do |i|
  frame = cam.read_gray
  if frame.nil?
    cam.rewind
    frame = cam.read_gray
  end
  img = GPU::SFloat.cast(frame)[112...368, 192...448]
  out = (img.fft2 * low.(f.reshape(1, 256), f.reshape(256, 1))).ifft2.real
  png_path = File.join(out_dir, "lowpass_#{i}.png")
  f32_path = File.join(out_dir, "out_#{i}.f32")
  out.colormap.write_png(png_path)
  File.open(f32_path, "wb") do |file|
    out.to_a.each { |row| file.write(row.pack("e*")) }
  end
  puts "frame #{i}: out_#{i}.f32 #{File.size(f32_path)} bytes, lowpass_#{i}.png #{File.size(png_path)} bytes"
end
cam.close
puts "frames: #{count}"
