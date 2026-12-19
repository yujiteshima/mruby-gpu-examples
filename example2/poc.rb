# Example 2: align two images with phase-only correlation.
#
#   mruby example2/poc.rb REF.npy MOVED.npy [--corr out.npy] [--crop Y0,X0,SIZE] [--eps EPS] [--profile]
#
# Both input files must be 2-D .npy arrays of the same shape (uint8, uint16,
# int32 or float32), at least SIZE x SIZE (default 256, centered).
#
# Steps (same as poc_numpy.py):
#   1. Crop the same SIZE x SIZE region from both frames and cast to float32.
#   2. cross = fft2(moved) * conj(fft2(ref))
#      corr  = ifft2(cross / (abs(cross) + eps)).real
#   3. Peak index: py, px = GPU.unravel_index(corr.argmax, corr.shape)
#   4. Wrap (py, px) to signed integer shift (iy, ix) in [-size/2, size/2).
#   5. Refine below one pixel with a separable 3-point quadratic (parabolic)
#      fit around the peak using periodic wrapping.
#
# Sign convention: when moved(y, x) = ref(y - dy, x - dx), the correlation
# peak sits at (+dy, +dx) mod (size, size).

DEFAULT_SIZE = 256
DEFAULT_EPS  = 1.0e-7

def parse_args(argv)
  pos = []
  opts = { corr: nil, crop: nil, eps: DEFAULT_EPS, profile: false }
  i = 0
  while i < argv.size
    arg = argv[i]
    if arg == "--corr"
      i += 1
      raise "missing value for --corr" unless i < argv.size
      opts[:corr] = argv[i]
    elsif arg == "--crop"
      i += 1
      raise "missing value for --crop" unless i < argv.size
      parts = argv[i].split(",")
      raise "--crop must be Y0,X0,SIZE" unless parts.size == 3
      opts[:crop] = parts.map { |p| p.to_i }
    elsif arg == "--eps"
      i += 1
      raise "missing value for --eps" unless i < argv.size
      opts[:eps] = argv[i].to_f
      raise "--eps must be > 0" unless opts[:eps] > 0.0
    elsif arg == "--profile"
      opts[:profile] = true
    else
      pos << arg
    end
    i += 1
  end
  unless pos.size == 2
    raise "usage: mruby poc.rb REF.npy MOVED.npy [--corr out.npy] [--crop Y0,X0,SIZE] [--eps EPS] [--profile]"
  end
  [pos[0], pos[1], opts]
end

def load_frame(path)
  arr = GPU::NArray.load_npy(path)
  unless arr.ndim == 2 && !arr.is_a?(GPU::SComplex)
    raise "#{path} must be a 2-D real .npy array, got #{arr.class} shape #{arr.shape.inspect}"
  end
  arr
end

def parabolic_offset(vm, v0, vp)
  denom = vm - 2.0 * v0 + vp
  denom == 0.0 ? 0.0 : 0.5 * (vm - vp) / denom
end

def wrap_signed(index, length)
  index >= length / 2 ? index - length : index
end

def phase_only_correlation(ref_raw, mov_raw, y0, x0, size, eps)
  ref_f = ref_raw.is_a?(GPU::SFloat) ? ref_raw : GPU::SFloat.cast(ref_raw)
  mov_f = mov_raw.is_a?(GPU::SFloat) ? mov_raw : GPU::SFloat.cast(mov_raw)
  ref_crop = ref_f[y0...(y0 + size), x0...(x0 + size)]
  mov_crop = mov_f[y0...(y0 + size), x0...(x0 + size)]

  cross = mov_crop.fft2 * ref_crop.fft2.conj
  # Adding eps avoids 0 / 0 -> NaN on zero-magnitude bins (e.g. constant images).
  corr = (cross / (cross.abs + eps)).ifft2.real

  flat_idx = corr.argmax
  py, px = GPU.unravel_index(flat_idx, corr.shape)
  h, w = corr.shape

  v0 = corr[py, px]
  ym = corr[(py - 1) % h, px]
  yp = corr[(py + 1) % h, px]
  xm = corr[py, (px - 1) % w]
  xp = corr[py, (px + 1) % w]

  iy = wrap_signed(py, h)
  ix = wrap_signed(px, w)
  oy = parabolic_offset(ym, v0, yp)
  ox = parabolic_offset(xm, v0, xp)

  [corr, flat_idx, py, px, v0, iy, ix, oy, ox]
end

ref_path, mov_path, opts = parse_args(ARGV)
ref_raw = load_frame(ref_path)
mov_raw = load_frame(mov_path)
if ref_raw.shape != mov_raw.shape
  raise "shape mismatch: #{ref_path} is #{ref_raw.shape.inspect}, #{mov_path} is #{mov_raw.shape.inspect}"
end

h, w = ref_raw.shape
if opts[:crop]
  y0, x0, size = opts[:crop]
else
  size = DEFAULT_SIZE
  y0 = (h - size) / 2
  x0 = (w - size) / 2
end
if y0 < 0 || x0 < 0 || size <= 0 || y0 + size > h || x0 + size > w
  raise "crop y=#{y0}...#{y0 + size}, x=#{x0}...#{x0 + size} is outside frame #{h}x#{w}"
end

info = GPU.info
result = nil
prof = nil
if opts[:profile]
  prof = GPU.profile do
    result = phase_only_correlation(ref_raw, mov_raw, y0, x0, size, opts[:eps])
  end
else
  result = phase_only_correlation(ref_raw, mov_raw, y0, x0, size, opts[:eps])
end

corr, flat_idx, py, px, v0, iy, ix, oy, ox = result
sy = iy + oy
sx = ix + ox

puts "GPU device: #{info[:device]} (#{info[:backend]})"
puts "crop: y=#{y0}...#{y0 + size}, x=#{x0}...#{x0 + size} (#{size}x#{size})"
puts "eps: #{opts[:eps]}"
puts "peak index: [#{py}, #{px}] (flat #{flat_idx}), value %.8f" % [v0]
puts "integer shift (dy, dx): (#{iy}, #{ix})"
puts "subpixel offset (dy, dx): (%.8f, %.8f)" % [oy, ox]
puts "subpixel shift (dy, dx): (%.8f, %.8f)" % [sy, sx]

if opts[:corr]
  corr.save_npy(opts[:corr])
  puts "wrote #{opts[:corr]}"
end

if prof
  gpu_us = 0.0
  prof.dispatches.each { |d| gpu_us += d[:time_us] }
  puts "profile: %d dispatches, %d waits, GPU %.3f ms, wall %.3f ms (%s)" % [
    prof.dispatches.size, prof.waits.size, gpu_us / 1000.0, prof.time_us / 1000.0,
    prof.clock == :gpu ? "timestamp queries" : "CPU-side"
  ]
  puts prof.table
end
