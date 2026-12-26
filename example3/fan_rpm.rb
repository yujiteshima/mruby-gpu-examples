# Example 3: how fast a desk fan turns, by a camera and by a single-point LiDAR.
#
# From a recording (any system):
#
#   mruby example3/fan_rpm.rb --recording DIR [options]
#
# From the devices (Linux: a V4L2 camera and a PONO TSD20 on a serial port):
#
#   mruby example3/fan_rpm.rb --camera /dev/video0 --lidar /dev/ttyUSB0 \
#     --roi Y0,Y1,X0,X1 --blades N [--size WxH] [--duration SECONDS] [options]
#
# Options:
#   --out DIR            write result.json, the series (.csv) and the arrays (.npy)
#   --n N, --rate HZ     the common grid: N times (a power of two), HZ a second
#   --blade bright|dark  a blade is brighter (default) or darker than what is behind it
#   --profile            measure the GPU work with GPU.profile
#
# Steps (fan_rpm_numpy.py does the same with NumPy):
#   1. Camera: the mean brightness of the region in each frame, on the GPU, with
#      the frame's timestamp.
#   2. LiDAR: the distances in the TSD20's bytes, each with the time it was read.
#   3. Both series on one grid of N times inside the time they share, without
#      their means, and how far the camera is behind the LiDAR.
#   4. Hann window and FFT of both on the GPU, and the strongest frequency of
#      each: that is how many blades pass in a second.
#   5. passes a second / blades * 60 = rpm, whether the fan is too fast for the
#      camera (the LiDAR alone tells), and whether the two agree.
#
# Both sensors are on one clock, CLOCK_MONOTONIC: GPU::Camera#timestamp and
# TSD.now. The script fails (exit status 1) when the two do not agree.

GRID_N    = 512
GRID_RATE = 100.0
OWN_N     = 256       # the LiDAR alone, at its own rate: samples in each stretch

TOLERANCE_HZ  = 0.25  # the camera and the LiDAR agree when they are this close,
TOLERANCE_RPM = 5.0   # in both units

MIN_HZ     = 1.0      # below this: slow changes of the light, not blades
CLEAR_PEAK = 5.0      # how far a peak stands above the mean of its band; noise alone gives 2 to 3
TOO_FAST   = 0.8      # too fast when the LiDAR's strongest line that the camera cannot show is at
                      # least this part of the strongest that it can
SETTLE_S   = 1.0      # live: the camera's exposure settles, and the GPU's pipelines are built

USAGE = "usage: mruby fan_rpm.rb --recording DIR [options], or\n" \
        "       mruby fan_rpm.rb --camera DEV --lidar DEV --roi Y0,Y1,X0,X1 --blades N " \
        "[--size WxH] [--duration SECONDS] [options]\n" \
        "options: --out DIR, --n N, --rate HZ, --blade bright|dark, --profile"

def parse_args(argv)
  o = { "size" => "640x480", "duration" => "6", "n" => GRID_N.to_s, "rate" => GRID_RATE.to_s, "blade" => "bright" }
  names = %w[recording camera lidar roi blades size duration out n rate blade]
  i = 0
  while i < argv.size
    name = argv[i].start_with?("--") ? argv[i][2..-1] : nil
    if name == "profile"
      o["profile"] = true
    elsif names.include?(name)
      i += 1
      raise "missing value for --#{name}" unless i < argv.size
      o[name] = argv[i]
    else
      raise "unknown argument #{argv[i]}\n#{USAGE}"
    end
    i += 1
  end
  live = o["camera"] || o["lidar"]
  raise USAGE if live ? o["recording"] || !(o["camera"] && o["lidar"] && o["roi"] && o["blades"]) : !o["recording"]

  o["n"] = Integer(o["n"])
  o["rate"] = Float(o["rate"])
  o["duration"] = Float(o["duration"])
  o["blades"] = Integer(o["blades"]) if o["blades"]
  raise "--n must be a power of two, 64 or more" unless o["n"] >= 64 && (o["n"] & (o["n"] - 1)) == 0
  raise "--rate must be 10 or more" unless o["rate"] >= 10
  raise "--n / --rate must be 2 s or more" if o["n"] / o["rate"] < 2.0
  raise "--blades must be 1 or more" if o["blades"] && o["blades"] < 1
  raise "--blade must be bright or dark" unless %w[bright dark].include?(o["blade"])
  if live && o["duration"] <= o["n"] / o["rate"]
    raise "--duration must be more than the %.2f s of the grid (--n / --rate)" % (o["n"] / o["rate"])
  end
  o
end

def parse_roi(text, height, width)
  y0, y1, x0, x1 = roi = text.split(",").map { |v| Integer(v) }
  raise "a region is Y0,Y1,X0,X1, not #{text}" unless roi.size == 4
  unless 0 <= y0 && y0 < y1 && y1 <= height && 0 <= x0 && x0 < x1 && x1 <= width
    raise "the region y=#{y0}...#{y1}, x=#{x0}...#{x1} is not inside the frame (#{height} rows, #{width} columns)"
  end
  roi
end

# What one sensor measured, and when: seconds on CLOCK_MONOTONIC.
class Series
  attr_reader :times, :values

  def initialize
    @times = []
    @values = []
  end

  def add(time, value)
    @times << time
    @values << value
  end

  def rate
    (@times.size - 1) / (@times.last - @times.first)
  end

  def largest_gap
    (1...@times.size).map { |i| @times[i] - @times[i - 1] }.max
  end
end

# ---- 1 and 2: the sensors ----

# The mean brightness of the region in the next frame. false after the last
# frame of a recording.
def take_frame(cam, roi, camera)
  frame = cam.read_gray
  return false unless frame
  y0, y1, x0, x1 = roi
  camera.add(cam.timestamp, frame[y0...y1, x0...x1].mean)
  true
end

# Every distance that has arrived since the last call. One that is out of range
# repeats the distance before it: 50000 mm would drown the blades. Returns how
# many did.
def take_distances(tsd, lidar)
  held = 0
  tsd.pump
  while (mm = tsd.parser.pop_distance)
    if mm == TSD::OUT_OF_RANGE
      next if lidar.values.empty? # nothing to repeat yet
      mm = lidar.values.last
      held += 1
    end
    lidar.add(tsd.parser.last_time, mm)
  end
  held
end

# Gives the driver a recorded serial port, one recorded read at a time, and the
# clock as it was at that read. The driver then does what it does live.
class Replay
  attr_reader :now

  def initialize(bytes, log)
    @bytes = bytes
    @reads = log.split("\n")[1..-1].map do |line|
      time, size = line.split(",")
      [Float(time), Integer(size)]
    end
    @reads.reverse!
  end

  def done?
    @reads.empty?
  end

  def read
    return nil if done?
    @now, size = @reads.pop
    data = @bytes.byteslice(0, size)
    @bytes = @bytes.byteslice(size, @bytes.bytesize - size)
    data
  end
end

def read_recording(o, camera, lidar)
  dir = o["recording"]
  s = {}
  File.read(File.join(dir, "recording.csv")).split("\n").each do |line|
    key, value = line.split(",", 2)
    s[key] = value
  end
  cam = GPU::Camera.open_file(File.join(dir, s["camera"]), Integer(s["width"]), Integer(s["height"]),
                              fps: Float(s["fps"]), start: Float(s["camera_start"]))
  port = Replay.new(File.open(File.join(dir, s["lidar"]), "rb") { |file| file.read },
                    File.read(File.join(dir, s["lidar_reads"])))
  tsd = TSD.new(uart: port, clock: port, frequency: Float(s["lidar_rate"]))
  o["blades"] ||= Integer(s["blades"])
  o["roi"] = parse_roi(o["roi"] || s["roi"], cam.height, cam.width)

  nil while take_frame(cam, o["roi"], camera)
  held = 0
  held += take_distances(tsd, lidar) until port.done?
  [cam, tsd, held]
end

def read_devices(o, camera, lidar)
  width, height = o["size"].split("x").map { |v| Integer(v) }
  raise "--size must be WxH, like 640x480" unless width && height
  cam = GPU::Camera.open(o["camera"], width, height)
  o["roi"] = parse_roi(o["roi"], cam.height, cam.width) # the driver may have chosen another size
  tsd = TSD.open(path: o["lidar"])
  # It measures at 200 Hz from power-on, unless it was told another rate or to stop.
  tsd.set_frequency(TSD::DEFAULT_FREQUENCY)
  if tsd.read_distance(timeout_ms: 300, raw: true).nil?
    tsd.start_ranging(timeout_ms: 500)
    raise "no distances from #{o["lidar"]}" if tsd.read_distance(timeout_ms: 300, raw: true).nil?
  end

  start = GPU::Camera.now + SETTLE_S
  while GPU::Camera.now < start
    take_frame(cam, o["roi"], Series.new)
    tsd.drain
  end

  # The serial port is read once per frame; the system keeps what arrives in
  # between. Nothing is written to a file until this is over.
  held = 0
  stop = GPU::Camera.now + o["duration"]
  while GPU::Camera.now < stop
    take_frame(cam, o["roi"], camera)
    held += take_distances(tsd, lidar)
  end
  [cam, tsd, held]
end

# ---- 3: one grid for both ----

# A series at n times from t0 on, rate a second, without its mean.
def resample(series, t0, n, rate)
  # A Buffer holds float32. That cannot tell the milliseconds of a clock that
  # has run for days, so the times start at t0 before they go in.
  times = DSP::Buffer.from_array(series.times.map { |t| t - t0 })
  grid = DSP::Buffer.from_array(series.values).interp(n, 0.0, 1.0 / rate, times)
  grid.remove_mean!
  grid
end

# How many grid steps the camera is behind the LiDAR, and how alike the two are
# there (1.0: the same shape). pass: grid steps from one blade to the next.
def alignment(camera, lidar, blade, pass)
  # A blade is nearer than what is behind it, so the distance falls when a
  # bright blade raises the brightness. #lag needs both to move the same way.
  lidar = DSP::Buffer.from_array(lidar.to_a.map { |mm| -mm }) if blade == "bright"
  # The correlation peaks once a pass, and #lag gives nil while the largest peak
  # is at the end of the range it searches: then search a little further.
  max_lag = (pass / 2).ceil
  max_lag += 1 until (lag = camera.lag(lidar, max_lag)) || max_lag > 2 * pass
  return [nil, nil] unless lag
  energy = camera.xcorr(camera, 0)[0] * lidar.xcorr(lidar, 0)[0]
  correlation = camera.xcorr(lidar, max_lag).to_a.max / Math.sqrt(energy)
  # Nothing tells one blade from the next: the lag is the one within half a pass.
  [lag - (lag / pass).round * pass, correlation]
end

# Stretches of size values, each from the middle of the one before, without
# their means.
def stretches(values, size)
  (0..(values.size - size) * 2 / size).map do |i|
    stretch = DSP::Buffer.from_array(values[i * size / 2, size])
    stretch.remove_mean!
    stretch
  end
end

# ---- 4: spectra on the GPU ----

# The magnitudes of the FFT of each series, one row each: [rows, n / 2 + 1].
def spectra(grids)
  n = grids[0].size
  x = GPU::SFloat.cast(grids.map { |grid| grid.to_a })
  (x * GPU.hanning(n)).rfft(axis: 1).abs[true, 0..(n / 2)]
end

# The strongest bin of each row between MIN_HZ and limit, placed between the
# bins by the parabola through it and its two neighbours.
def peaks(spectra, bin_hz, limit)
  first = (MIN_HZ / bin_hz).ceil
  last = (limit / bin_hz).ceil - 1
  band = spectra[true, first..last]
  strongest = band.argmax(axis: 1)
  means = band.mean(axis: 1)
  strongest.to_a.zip(means.to_a).each_with_index.map do |(k, mean), row|
    bin = first + k
    left, top, right = spectra[row, (bin - 1)..(bin + 1)].to_a
    bend = left - 2.0 * top + right
    offset = bend == 0.0 ? 0.0 : 0.5 * (left - right) / bend
    { "hz" => (bin + offset) * bin_hz, "bin" => bin, "magnitude" => top,
      "over_mean" => mean > 0.0 ? top / mean : 0.0 }
  end
end

# ---- the report ----

def json(v, indent = "")
  inner = indent + "  "
  case v
  when Hash
    "{\n" + v.map { |key, x| "#{inner}\"#{key}\": #{json(x, inner)}" }.join(",\n") + "\n#{indent}}"
  when Array then "[" + v.map { |x| json(x, inner) }.join(", ") + "]"
  when String then "\"" + v.gsub("\\") { "\\\\" }.gsub("\"") { "\\\"" } + "\""
  when Float then v.nan? || v.infinite? ? "null" : v.to_s
  when nil then "null"
  else v.to_s
  end
end

def make_dir(path)
  return if File.directory?(path)
  make_dir(File.dirname(path))
  Dir.mkdir(path)
end

def write_series(path, name, series)
  File.open(path, "w") do |file|
    file.write("time,#{name}\n")
    series.times.zip(series.values).each { |pair| file.write("%.9f,%.9f\n" % pair) }
  end
end

# Runs the block, under GPU.profile when that is asked for.
def measured(profile)
  return [yield, nil] unless profile
  result = nil
  prof = GPU.profile { result = yield }
  [result, prof]
end

def totals(prof)
  gpu_us = 0.0
  prof.dispatches.each { |d| gpu_us += d[:time_us] }
  { "dispatches" => prof.dispatches.size, "waits" => prof.waits.size,
    "gpu_ms" => gpu_us / 1000.0, "wall_ms" => prof.time_us / 1000.0,
    "clock" => prof.clock.to_s }
end

def show_totals(what, t)
  puts "profile, %s: %d dispatches, %d waits, GPU %.3f ms (%s), wall %.3f ms" % [
    what, t["dispatches"], t["waits"], t["gpu_ms"],
    t["clock"] == "gpu" ? "timestamp queries" : "CPU-side", t["wall_ms"]
  ]
end

o = parse_args(ARGV)
info = GPU.info
puts "GPU device: #{info[:device]} (#{info[:backend]})"

camera = Series.new
lidar = Series.new
sensors, reading = measured(o["profile"]) do
  o["recording"] ? read_recording(o, camera, lidar) : read_devices(o, camera, lidar)
end
cam, tsd, held = sensors
if camera.times.size < 2 || lidar.times.size < 2
  raise "too little to measure: #{camera.times.size} frames, #{lidar.times.size} distances"
end

if (lidar.rate / tsd.frequency - 1.0).abs > 0.1
  raise "the LiDAR gave %.1f distances a second and not %d, its rate after power-on" % [lidar.rate, tsd.frequency]
end

puts "camera: %d frames of %dx%d, %.2f fps (largest gap %.1f ms, timestamps: %s), brightness %.1f to %.1f in y=%d...%d x=%d...%d" % [
  camera.times.size, cam.width, cam.height, camera.rate, camera.largest_gap * 1000.0, cam.timestamp_source,
  camera.values.min, camera.values.max, *o["roi"]
]
puts "lidar: %d distances, %.2f Hz (largest gap %.1f ms), %d to %d mm, %d out of range, %d bytes dropped" % [
  lidar.times.size, lidar.rate, lidar.largest_gap * 1000.0, lidar.values.min, lidar.values.max,
  held, tsd.parser.dropped_bytes
]

n = o["n"]
rate = o["rate"]
blades = o["blades"]
t0 = [camera.times.first, lidar.times.first].max
shared = [camera.times.last, lidar.times.last].min - t0
if shared < (n - 1) / rate
  raise "the two series share %.2f s, and %d times at %g Hz need %.2f s: record for longer, or lower --n" % [
    shared, n, rate, (n - 1) / rate
  ]
end
bin_hz = rate / n
puts "grid: %d times at %g Hz from %.6f s (%.2f s of the %.2f s both share), %.4f Hz a bin" % [
  n, rate, t0, n / rate, shared, bin_hz
]
camera_grid = resample(camera, t0, n, rate)
lidar_grid = resample(lidar, t0, n, rate)

# The LiDAR once more, alone. Blades that pass faster than half the frame rate
# look slower to the camera, and the LiDAR can show the same slower speed on the
# grid: the two would agree, and be wrong. The distances as they came are evenly
# spaced by the sensor's own clock, and there the real speed is a strong line, up
# to half of the LiDAR's rate. A lost distance shifts the ones after it, so this
# takes the mean of the spectra of short stretches.
own_rate = lidar.rate
own_bin_hz = own_rate / OWN_N
from = lidar.times.index { |t| t >= t0 }
own = stretches(lidar.values[from, (n / rate * own_rate).round], OWN_N)
# The most passes a second that the camera, and the grid, can show.
limit = [camera.rate, rate].min / 2.0

found, transforming = measured(o["profile"]) do
  both = spectra([camera_grid, lidar_grid])
  alone = spectra(own).mean(axis: 0, keepdims: true)
  split = [(limit / own_bin_hz).ceil, OWN_N / 2].min
  beyond = alone[true, split..(OWN_N / 2)].max / alone[true, (MIN_HZ / own_bin_hz).ceil...split].max
  [both, beyond] + peaks(both, bin_hz, limit) + peaks(alone, own_bin_hz, own_rate / 2.0)
end
both, beyond, camera_peak, lidar_peak, own_peak = found
[["camera", camera_peak], ["lidar", lidar_peak], ["lidar alone, at its own %.1f Hz" % own_rate, own_peak]].each do |name, peak|
  peak["rpm"] = peak["hz"] / blades * 60.0
  puts "%s: %.4f Hz = %.2f rpm (bin %d, %.1f times the mean of its band)" % [
    name, peak["hz"], peak["rpm"], peak["bin"], peak["over_mean"]
  ]
end

lag, correlation = alignment(camera_grid, lidar_grid, o["blade"], rate / lidar_peak["hz"])
if lag
  puts "alignment: a blade reaches the region %.2f ms %s the beam (%.3f grid steps), correlation %.4f" % [
    lag.abs / rate * 1000.0, lag < 0 ? "before" : "after", lag, correlation
  ]
else
  puts "alignment: no peak in the cross-correlation"
end

diff_hz = (camera_peak["hz"] - lidar_peak["hz"]).abs
diff_rpm = (camera_peak["rpm"] - lidar_peak["rpm"]).abs
if own_peak["over_mean"] < CLEAR_PEAK
  verdict = "no_peak"
  reason = "nothing periodic in the distances: does the beam cross the blades, with something in range behind them?"
elsif beyond >= TOO_FAST
  verdict = "too_fast"
  reason = "it may be too fast for this camera: %.2f fps on a grid of %g Hz show up to %.2f passes a second " \
           "(%.0f rpm), and the LiDAR's strongest line beyond that is %.2f times the strongest below" % [
             camera.rate, rate, limit, limit / blades * 60.0, beyond
           ]
elsif camera_peak["over_mean"] < CLEAR_PEAK
  verdict = "no_peak"
  reason = "nothing periodic in the brightness: is the region on the blades?"
elsif diff_hz > TOLERANCE_HZ || diff_rpm > TOLERANCE_RPM || (own_peak["hz"] - lidar_peak["hz"]).abs > own_bin_hz
  verdict = "disagree"
  reason = "the camera and the LiDAR do not agree"
else
  verdict = "agree"
end
puts "agreement: %.4f Hz, %.3f rpm apart (tolerance %.2f Hz and %.1f rpm): %s" % [
  diff_hz, diff_rpm, TOLERANCE_HZ, TOLERANCE_RPM, verdict == "agree" ? "ok" : "FAILED, #{reason}"
]

if o["profile"]
  profile = { "reading" => totals(reading), "spectra" => totals(transforming) }
  show_totals("reading the sensors", profile["reading"])
  show_totals("spectra and peaks", profile["spectra"])
  puts transforming.table
end

if o["out"]
  make_dir(o["out"])
  write_series(File.join(o["out"], "camera_series.csv"), "brightness", camera)
  write_series(File.join(o["out"], "lidar_series.csv"), "distance_mm", lidar)
  GPU::SFloat.cast([camera_grid.to_a, lidar_grid.to_a]).save_npy(File.join(o["out"], "aligned.npy"))
  both.save_npy(File.join(o["out"], "spectrum.npy"))
  result = {
    "verdict" => verdict,
    "source" => o["recording"] ? "recording" : "devices",
    "device" => info[:device], "backend" => info[:backend].to_s, "mruby" => MRUBY_VERSION,
    "blades" => blades, "blade" => o["blade"], "roi" => o["roi"],
    "camera" => camera_peak.merge(
      "frames" => camera.times.size, "width" => cam.width, "height" => cam.height, "fps" => camera.rate,
      "largest_gap_ms" => camera.largest_gap * 1000.0, "timestamps" => cam.timestamp_source.to_s
    ),
    "lidar" => lidar_peak.merge(
      "samples" => lidar.times.size, "rate" => lidar.rate, "largest_gap_ms" => lidar.largest_gap * 1000.0,
      "out_of_range" => held, "dropped_bytes" => tsd.parser.dropped_bytes
    ),
    "lidar_alone" => own_peak.merge("n" => OWN_N, "stretches" => own.size, "rate" => own_rate,
                                    "beyond_limit" => beyond),
    "grid" => { "n" => n, "rate" => rate, "start" => t0, "shared_s" => shared, "bin_hz" => bin_hz },
    "alignment" => { "camera_lag_steps" => lag, "camera_lag_ms" => lag && lag / rate * 1000.0,
                     "correlation" => correlation },
    "agreement" => { "diff_hz" => diff_hz, "diff_rpm" => diff_rpm,
                     "tolerance_hz" => TOLERANCE_HZ, "tolerance_rpm" => TOLERANCE_RPM },
    "profile" => profile
  }
  File.open(File.join(o["out"], "result.json"), "w") { |file| file.write(json(result) + "\n") }
  puts "wrote #{o["out"]}: result.json, camera_series.csv, lidar_series.csv, aligned.npy, spectrum.npy"
end
cam.close

raise "no agreement: #{reason}" unless verdict == "agree"
