# Writes synthetic 640x480 uint8 .npy frame pairs for Example 2 into frames/.
# Run with mruby or ruby, from anywhere:
#
#   mruby example2/make_frames.rb [out_dir]
#
# Each file is a NumPy v1.0 array of shape (480, 640), dtype uint8 ('|u1'),
# C order, matching the luma shape and dtype that mruby-gpu-camera returns.
# Writing the .npy header directly avoids needing a GPU to generate test data.
#
# Shift convention: moved(y, x) = scene(x - dx, y - dy), so features move by
# (+dy, +dx) from ref to moved.
#
# Pairs written:
#   ref.npy, shift_zero.npy         (0.0,  0.0)   identical pair
#   ref.npy, shift_int.npy          (+12.0, -7.0) integer shift
#   ref.npy, shift_sub.npy          (+5.3,  -2.7) sub-pixel shift
#   noisy_ref.npy, noisy_sub.npy    (+5.3,  -2.7) sub-pixel shift with noise
#   flat.npy, flat.npy              (0.0,  0.0)   constant 128 (zero-magnitude bins)

WIDTH  = 640
HEIGHT = 480

BLOBS = [
  [270.0, 190.0, 38.0, 95.0],
  [365.0, 275.0, 24.0, 85.0],
  [240.0, 305.0, 18.0, 75.0],
  [395.0, 175.0, 14.0, 80.0],
  [315.0, 235.0, 10.0, 90.0],
  [295.0, 155.0,  8.0, 65.0],
  [345.0, 325.0, 12.0, 70.0],
  [255.0, 245.0,  7.0, 60.0],
].freeze

# Deterministic integer hash matching example1/make_frames.rb.
def noise_hash(x, y, seed)
  h = (x * 374761393 + y * 668265263 + seed * 2147483647) & 0xffffffff
  h = ((h ^ (h >> 13)) * 1274126177) & 0xffffffff
  h ^ (h >> 16)
end

def clamp_unit(v)
  v < 0.0 ? 0.0 : (v > 1.0 ? 1.0 : v)
end

def smooth_box(x, y, x0, x1, y0, y1, amp)
  mx = x - x0 < x1 - x ? x - x0 : x1 - x
  my = y - y0 < y1 - y ? y - y0 : y1 - y
  rx = clamp_unit(mx / 1.5)
  ry = clamp_unit(my / 1.5)
  amp * rx * ry
end

# Continuous analytic scene evaluated at (x, y), so sub-pixel shifts are exact.
def scene(x, y)
  v = 40.0 + x * 30.0 / WIDTH + y * 20.0 / HEIGHT
  BLOBS.each do |cx, cy, r, peak|
    dx = x - cx
    dy = y - cy
    v += peak * Math.exp(-(dx * dx + dy * dy) / (2.0 * r * r))
  end
  v += smooth_box(x, y, 320.0, 385.0, 150.0, 200.0,  55.0)
  v += smooth_box(x, y, 220.0, 265.0, 260.0, 315.0, -35.0)

  rx = x - 310.0
  ry = y - 250.0
  dr2 = rx * rx + ry * ry
  v += 18.0 * Math.cos(Math.sqrt(dr2) * 0.45) * Math.exp(-dr2 / (2.0 * 95.0 * 95.0))

  ex = x - 320.0
  ey = y - 240.0
  env = Math.exp(-(ex * ex + ey * ey) / (2.0 * 100.0 * 100.0))
  v += env * (
    10.0 * Math.sin(0.37 * x + 0.21 * y) +
     8.0 * Math.cos(-0.29 * x + 0.53 * y) +
     6.0 * Math.sin(0.71 * x - 0.43 * y) +
    10.0 * Math.sin(1.23 * x + 0.87 * y) +
     8.0 * Math.cos(-1.41 * x + 1.13 * y)
  )
  v
end

def clamp_u8(v)
  n = (v + 0.5).floor
  n < 0 ? 0 : (n > 255 ? 255 : n)
end

# NumPy v1.0 header padded with spaces and trailing newline to a 64-byte multiple.
def npy_header_u8(height, width)
  dict = "{'descr': '|u1', 'fortran_order': False, 'shape': (#{height}, #{width}), }"
  prefix_len = 10 # "\x93NUMPY" (6) + version (2) + uint16 header_len (2)
  pad = 64 - ((prefix_len + dict.bytesize + 1) % 64)
  pad = 0 if pad == 64
  body = dict + (" " * pad) + "\n"
  "\x93NUMPY\x01\x00".b + [body.bytesize].pack("v") + body
end

def write_scene_npy(path, dy, dx, noise_seed = nil, noise_amp = 4)
  header = npy_header_u8(HEIGHT, WIDTH)
  span = noise_amp * 2 + 1
  File.open(path, "wb") do |file|
    file.write(header)
    HEIGHT.times do |y|
      row = Array.new(WIDTH)
      sy = y - dy
      WIDTH.times do |x|
        v = scene(x - dx, sy)
        v += (noise_hash(x, y, noise_seed) % span) - noise_amp if noise_seed
        row[x] = clamp_u8(v)
      end
      file.write(row.pack("C*"))
    end
  end
  puts "wrote #{path}: uint8 (#{HEIGHT}, #{WIDTH}), shift=(#{dy}, #{dx})#{noise_seed ? ", noise=+-#{noise_amp}" : ""}"
end

def write_flat_npy(path, value)
  header = npy_header_u8(HEIGHT, WIDTH)
  row = Array.new(WIDTH, value).pack("C*")
  File.open(path, "wb") do |file|
    file.write(header)
    HEIGHT.times { file.write(row) }
  end
  puts "wrote #{path}: uint8 (#{HEIGHT}, #{WIDTH}), constant=#{value}"
end

def ensure_dir(dir)
  return if File.directory?(dir)
  if defined?(Dir) && Dir.respond_to?(:mkdir)
    Dir.mkdir(dir)
  else
    raise "directory does not exist: #{dir} (create it before running make_frames.rb)"
  end
end

out_dir = ARGV[0] || File.join(File.dirname(__FILE__), "frames")
ensure_dir(out_dir)

write_scene_npy(File.join(out_dir, "ref.npy"),        0.0,  0.0)
write_scene_npy(File.join(out_dir, "shift_zero.npy"), 0.0,  0.0)
write_scene_npy(File.join(out_dir, "shift_int.npy"), 12.0, -7.0)
write_scene_npy(File.join(out_dir, "shift_sub.npy"),  5.3, -2.7)
write_scene_npy(File.join(out_dir, "noisy_ref.npy"),  0.0,  0.0, 0, 4)
write_scene_npy(File.join(out_dir, "noisy_sub.npy"),  5.3, -2.7, 1, 4)
write_flat_npy(File.join(out_dir, "flat.npy"),      128)
