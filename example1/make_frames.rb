# Writes frames_640x480.yuyv: synthetic camera frames for running Example 1
# without a camera. Run it with mruby or ruby, from anywhere:
#
#   mruby example1/make_frames.rb [frames]     # the default is 4 frames
#
# The file is raw YUYV, as GPU::Camera.open_file reads it and as
# `v4l2-ctl --stream-to` writes it: frame after frame, 640 * 480 * 2 bytes
# each, with no header. It is written next to this script, and git ignores it
# (4 frames are 2.4 MB).
#
# A frame is made with integer arithmetic only, so every machine writes the
# same bytes. It has things a low-pass filter keeps and things it removes:
#
#   kept      a slow gradient, two soft discs that move from frame to frame
#   blurred   a bright rectangle with sharp edges
#   removed   diagonal stripes 4 pixels apart (frequency 0.25), and noise

WIDTH  = 640
HEIGHT = 480

# A pseudo-random integer in 0...2**32 for pixel (x, y) of frame t.
def noise(x, y, t)
  h = (x * 374761393 + y * 668265263 + t * 2147483647) & 0xffffffff
  h = ((h ^ (h >> 13)) * 1274126177) & 0xffffffff
  h ^ (h >> 16)
end

# A soft disc: `peak` at (cx, cy), falling to 0 at `radius`.
def disc(x, y, cx, cy, radius, peak)
  d2 = (x - cx) * (x - cx) + (y - cy) * (y - cy)
  r2 = radius * radius
  d2 < r2 ? peak * (r2 - d2) / r2 : 0
end

def luma(x, y, t)
  v  = 50 + x * 50 / WIDTH + y * 30 / HEIGHT                 # the gradient
  v += disc(x, y, 260 + 12 * t, 200 + 6 * t, 70, 90)         # two discs
  v += disc(x, y, 390 - 8 * t, 290 - 10 * t, 45, 70)
  v += 60 if x >= 330 && x < 400 && y >= 140 && y < 190      # the rectangle
  v += ((x + y + t) & 3) < 2 ? 14 : -14                      # the stripes
  v += noise(x, y, t) % 25 - 12                              # the noise
  v < 0 ? 0 : (v > 255 ? 255 : v)
end

# Frame t as a binary String: Y0 U Y1 V for each pair of pixels. It is packed
# row by row, because an mruby Array holds fewer elements than a frame has
# bytes. The chroma is not grey, so that a reader that took a chroma byte for
# luma would show.
def yuyv_frame(t)
  frame = ""
  HEIGHT.times do |y|
    row = []
    (WIDTH / 2).times do |pair|
      x = pair * 2
      row << luma(x, y, t) << ((90 + pair / 4) & 255) << luma(x + 1, y, t) << ((170 - y / 4) & 255)
    end
    frame << row.pack("C*")
  end
  frame
end

count = (ARGV[0] || 4).to_i
path = File.join(File.dirname(__FILE__), "frames_640x480.yuyv")
File.open(path, "wb") do |file|
  count.times { |t| file.write(yuyv_frame(t)) }
end
puts "wrote #{path}: #{count} frames of #{WIDTH}x#{HEIGHT}, #{count * WIDTH * HEIGHT * 2} bytes"
