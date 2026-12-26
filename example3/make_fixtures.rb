# Writes synthetic recordings of a turning fan for Example 3 into fixtures/.
# Run with mruby or ruby, from anywhere:
#
#   mruby example3/make_fixtures.rb [out_dir]
#
# One fan is seen by two sensors at once: a camera whose picture has the blades
# in it, and a PONO TSD20 whose beam the blades cross. Everything is computed
# from the fan's angle, so the speed and the time between the two are known
# exactly. No sensor was involved: these files are not measurements.
#
# Each recording is a directory:
#   camera.yuyv      raw YUYV frames, for GPU::Camera.open_file
#   lidar.bin        the bytes the TSD20 sent, 4 per measurement
#   lidar_reads.csv  time,bytes: when the host read them, and how many each time
#   recording.csv    key,value: what fan_rpm.rb needs to read the files above
#   truth.json       what the answer is. compare.py reads it; fan_rpm.rb does not
#
# The TSD20's frame is 5C, the distance in mm (low byte, high byte), and
# ~(low + high) & 0xFF. It sends 50000 when nothing is in range.

WIDTH    = 64
HEIGHT   = 48
FPS      = 60.0
SECONDS  = 6.0
EXPOSURE = 0.008            # seconds each frame collects light for

LIDAR_RATE = 200.0
BYTE_TIME  = 10 / 460_800.0 # a byte on the wire: 8N1 at 460800 baud
OUT_OF_RANGE = 50_000

# The fan in the picture. No two blades of a real fan look the same: the three
# differ a little, in how bright and in how near they are.
HUB_X = 24.0
HUB_Y = 24.0
HUB_RADIUS = 5.0
TIP_RADIUS = 22.0
DUTY       = 0.35           # the part of the circle that is blade
GAINS      = [1.0, 0.94, 1.05]
BACKGROUND = 60.0
HUB        = 95.0
CHROMA     = [112, 144]     # not neutral, so that a luma mix-up shows

# The region fan_rpm.rb averages: y0, y1, x0, x1. It lies on the hub's row, so
# its brightness peaks when a blade points straight to the right.
ROI = [18, 30, 32, 42]

# The fan as the TSD20 sees it. The wall is not at a round number, so that no
# distance falls midway between two millimetres: there the last digit of a
# float would decide, and it is not the same on every Ruby.
WALL_MM  = 310.17
BLADE_MM = 60.0             # how much nearer than the wall a blade is

# contrast: how much brighter than the background a blade is.
# light: how far the light of the room goes up and down, once in 3 seconds. In
#   the noisy recording that is more than the blades do.
# lidar_offset: when the TSD20's first sample is, in seconds after the camera's.
# lag: how much later than in the beam a blade passes in the region. The beam
#   is placed on the circle so that this comes out.
# window: the seconds of blades and wall that are averaged into one distance: all
#   of the time until the next one, or only a moment, as in tsd_sim.rb of
#   picoruby-pono_tsd. What a real TSD20 does is not known here.
# stall: when one read of the serial port comes 0.1 s late.
CASES = [
  { name: "clean_180rpm", rpm: 180, camera_start: 5231.48, lidar_offset: 0.25, lag: 0.020,
    contrast: 110.0, light: 0.0, luma_noise: 0.0, lidar_noise: 0.0, window: 1 / LIDAR_RATE,
    out_of_range: 0.0, garbage: 0.0, corrupted: 0.0, stall: nil, seed: 1, expect: "agree" },
  { name: "noisy_270rpm", rpm: 270, camera_start: 864_000.25, lidar_offset: -0.18, lag: -0.015,
    contrast: 50.0, light: 25.0, luma_noise: 4.0, lidar_noise: 3.0, window: 1 / LIDAR_RATE,
    out_of_range: 0.02, garbage: 0.02, corrupted: 0.005, stall: 2.0, seed: 2, expect: "agree" },
  # 80 passes a second. A 60 fps camera shows them as 20, and so does a TSD20
  # that is resampled to 100 Hz: the two agree on a speed that is wrong.
  { name: "fast_1600rpm", rpm: 1600, camera_start: 77.5, lidar_offset: 0.1, lag: 0.002,
    contrast: 110.0, light: 0.0, luma_noise: 0.0, lidar_noise: 0.0, window: 1 / LIDAR_RATE,
    out_of_range: 0.0, garbage: 0.0, corrupted: 0.0, stall: nil, seed: 3, expect: "too_fast" },
  # 86.65 passes a second. The camera shows them as 26.65. The distances have an
  # overtone at 173.3, and 200 distances a second show that as 26.7: the two
  # agree again, and this time the false speed is in the LiDAR's own samples too.
  { name: "fast_1733rpm", rpm: 1733, camera_start: 90.25, lidar_offset: -0.07, lag: 0.001,
    contrast: 110.0, light: 0.0, luma_noise: 0.0, lidar_noise: 0.0, window: 0.0001,
    out_of_range: 0.0, garbage: 0.0, corrupted: 0.0, stall: nil, seed: 4, expect: "too_fast" },
].freeze

# The generator of picoruby-pono_tsd/sim/tsd_sim.rb: the same numbers on every
# Ruby, which Kernel#rand does not promise.
class Noise
  M = 2**31

  def initialize(seed)
    @s = seed
  end

  def uniform
    @s = (1_103_515_245 * @s + 12_345) % M
    @s.to_f / M
  end

  def gauss
    u = uniform
    u = 1.0e-9 if u <= 0.0
    Math.sqrt(-2.0 * Math.log(u)) * Math.cos(2.0 * Math::PI * uniform)
  end

  def below(n)
    (uniform * n).to_i
  end
end

# How much blade a sensor sees at a place while the fan turns by `turn`, both
# counted in blades: blade k covers k - DUTY / 2 to k + DUTY / 2.
def coverage(place, turn)
  from = place - turn / 2.0
  to = place + turn / 2.0
  sum = 0.0
  k = (from - DUTY / 2.0).floor
  last = (to + DUTY / 2.0).ceil
  while k <= last
    lo = k - DUTY / 2.0
    hi = k + DUTY / 2.0
    lo = from if from > lo
    hi = to if to < hi
    sum += (hi - lo) * GAINS[k % GAINS.size] if hi > lo
    k += 1
  end
  sum / turn
end

def clamp(v, lo, hi)
  v < lo ? lo : (v > hi ? hi : v)
end

def write_camera(path, c, passes_hz, noise)
  blades = GAINS.size
  steps = 1024
  # The luma against the place on the circle, for one full turn.
  luma = Array.new(blades * steps) do |i|
    BACKGROUND + c[:contrast] * coverage(i / steps.to_f, passes_hz * EXPOSURE)
  end
  still = Array.new(WIDTH * HEIGHT, BACKGROUND)
  moving = [] # [pixel, its place in luma]
  HEIGHT.times do |y|
    WIDTH.times do |x|
      dx = x + 0.5 - HUB_X
      dy = y + 0.5 - HUB_Y
      r = Math.sqrt(dx * dx + dy * dy)
      if r < HUB_RADIUS
        still[y * WIDTH + x] = HUB
      elsif r < TIP_RADIUS
        place = Math.atan2(dy, dx) / (2.0 * Math::PI) * blades
        moving << [y * WIDTH + x, (place * steps).round]
      end
    end
  end
  grain = Array.new(5003) { noise.gauss * c[:luma_noise] }

  frames = (FPS * SECONDS).round
  File.open(path, "wb") do |file|
    frames.times do |n|
      turned = (passes_hz * n / FPS * steps).round
      picture = still.dup
      moving.each { |pixel, place| picture[pixel] = luma[(place - turned) % luma.size] }
      light = c[:light] * Math.sin(2.0 * Math::PI * n / FPS / 3.0) + 0.5
      g = noise.below(grain.size)
      bytes = []
      picture.each_with_index do |v, i|
        bytes << clamp((v + light + grain[(g + i) % grain.size]).floor, 16, 235) << CHROMA[i & 1]
      end
      file.write(bytes.pack("C*"))
    end
  end
  frames
end

# The bytes, with the time each one reaches the host (0 is the first frame of
# the camera), and what was done to them on the way.
def lidar_bytes(c, passes_hz, noise)
  bytes = []
  arrivals = []
  count = { samples: 0, out_of_range: 0, garbage: 0, corrupted: 0 }
  samples = (LIDAR_RATE * SECONDS).round
  samples.times do |k|
    t = c[:lidar_offset] + k / LIDAR_RATE
    frame = []
    if noise.uniform < c[:garbage]
      extra = 1 + noise.below(3)
      extra.times { frame << noise.below(256) }
      count[:garbage] += extra
    end

    mm = WALL_MM - BLADE_MM * coverage(-passes_hz * (t + c[:lag]), passes_hz * c[:window])
    mm = (mm + noise.gauss * c[:lidar_noise] + 0.5).floor
    if noise.uniform < c[:out_of_range]
      mm = OUT_OF_RANGE
    end
    lo = mm & 0xFF
    hi = mm >> 8
    data = [0x5C, lo, hi, ~(lo + hi) & 0xFF]
    if noise.uniform < c[:corrupted]
      # In steps: mruby 4.0.0 evaluates the index of `data[index] ^= bit` twice.
      hit = noise.below(4)
      bit = noise.below(8)
      data[hit] ^= 1 << bit
      count[:corrupted] += 1
    else
      count[:samples] += 1
      count[:out_of_range] += 1 if mm == OUT_OF_RANGE
    end
    frame.concat(data)
    frame.each_with_index do |b, i|
      bytes << b
      arrivals << t + (i + 1) * BYTE_TIME
    end
  end
  [bytes, arrivals, count]
end

# fan_rpm.rb reads the serial port once per camera frame, so a read finds three
# or four measurements, and may end in the middle of one.
def read_log(c, arrivals, noise)
  reads = []
  t = c[:lidar_offset]
  taken = 0
  stalled = c[:stall].nil?
  while taken < arrivals.size
    t += 1 / FPS
    if !stalled && t >= c[:stall]
      t += 0.1 # one read that came late
      stalled = true
    end
    now = t + noise.uniform * 0.0015
    upto = taken
    upto += 1 while upto < arrivals.size && arrivals[upto] <= now
    reads << [c[:camera_start] + now, upto - taken] if upto > taken
    taken = upto
  end
  reads
end

def json(hash)
  lines = hash.map do |key, value|
    text = value.is_a?(String) ? "\"#{value}\"" : (value.is_a?(Array) ? "[#{value.join(", ")}]" : value.to_s)
    "  \"#{key}\": #{text}"
  end
  "{\n#{lines.join(",\n")}\n}\n"
end

def write(path, text)
  File.open(path, "wb") { |file| file.write(text) }
end

def write_case(dir, c)
  Dir.mkdir(dir) unless File.directory?(dir)
  noise = Noise.new(c[:seed])
  blades = GAINS.size
  passes_hz = c[:rpm] * blades / 60.0

  frames = write_camera(File.join(dir, "camera.yuyv"), c, passes_hz, noise)
  bytes, arrivals, count = lidar_bytes(c, passes_hz, noise)
  reads = read_log(c, arrivals, noise)
  lidar_start = c[:camera_start] + c[:lidar_offset]

  write(File.join(dir, "lidar.bin"), bytes.pack("C*"))
  write(File.join(dir, "lidar_reads.csv"), "time,bytes\n" + reads.map { |t, n| "%.6f,%d\n" % [t, n] }.join)
  write(File.join(dir, "recording.csv"), [
    ["camera", "camera.yuyv"], ["width", WIDTH], ["height", HEIGHT], ["fps", FPS],
    ["camera_start", c[:camera_start]], ["lidar", "lidar.bin"], ["lidar_reads", "lidar_reads.csv"],
    ["lidar_rate", LIDAR_RATE], ["roi", ROI.join(",")], ["blades", blades]
  ].map { |pair| pair.join(",") + "\n" }.join)
  write(File.join(dir, "truth.json"), json(
    "case" => c[:name], "expect" => c[:expect],
    "rpm" => c[:rpm], "blades" => blades, "blade_pass_hz" => passes_hz,
    "camera_fps" => FPS, "camera_start" => c[:camera_start], "camera_frames" => frames,
    "lidar_rate" => LIDAR_RATE, "lidar_start" => lidar_start, "lidar_samples" => count[:samples],
    "start_offset_s" => c[:lidar_offset], "camera_lag_s" => c[:lag], "roi" => ROI,
    "out_of_range_frames" => count[:out_of_range], "garbage_bytes" => count[:garbage],
    "corrupted_frames" => count[:corrupted], "dropped_bytes" => count[:garbage] + 4 * count[:corrupted]
  ))
  puts "wrote %s: %g rpm, %d blades, %g passes/s; %d frames %dx%d at %g fps; %d LiDAR bytes in %d reads " \
       "(%d out of range, %d garbage bytes, %d corrupted frames)" % [
         dir, c[:rpm], blades, passes_hz, frames, WIDTH, HEIGHT, FPS, bytes.size, reads.size,
         count[:out_of_range], count[:garbage], count[:corrupted]
       ]
end

out_dir = ARGV[0] || File.join(File.dirname(__FILE__), "fixtures")
Dir.mkdir(out_dir) unless File.directory?(out_dir)
CASES.each { |c| write_case(File.join(out_dir, c[:name]), c) }
