# Where the time of an Example 1 frame goes: the frame of lowpass_loop.rb,
# with the clocks read between its steps.
#
#   mruby profile_frame.rb [source] [frames] [option ...]
#
#   source   as for lowpass_loop.rb: a V4L2 device, or a file of raw 640x480
#            YUYV frames (the default is frames_640x480.yuyv)
#   frames   how many frames to filter; the default is 200
#   options  noprofile      run the steps without GPU.profile around them
#            samples=FILE   also sample the stack, and write the samples to
#                           FILE for profile/report.py
#            every=N        the time between two samples, in microseconds
#                           (the default is 500)
#
# The steps are the calls of lowpass_loop.rb's frame, in the same order, each
# as a statement of its own, so that a clock can be read between two of them.
# For each step it prints the median, over the frames after the first, of
#
#   wall     the time the step took
#   CPU      the CPU time of this thread in it (user and system)
#   blocked  wall - CPU: the thread waited, for the GPU or for a file
#   others   the CPU time of the process's other threads, which are the
#            driver's
#
# With an mruby built with profile/build_config.rb, the clocks come from the
# frame-profile gem (CLOCK_MONOTONIC, CLOCK_THREAD_CPUTIME_ID,
# CLOCK_PROCESS_CPUTIME_ID), and a last line says how much of the CPU time was
# spent in the kernel (getrusage). With any other mruby they come from
# Time.now, and only the wall column is filled.

STEPS = [
  "GPU.profile starts",
  "cam.read_gray",
  "GPU::SFloat.cast(frame)",
  "[112...368, 192...448]",
  "img.fft2",
  "f.reshape, twice",
  "low.(x, y)",
  "*",
  ".ifft2",
  ".real",
  "out.colormap",
  ".write_png(\"lowpass.png\")",
  "GPU.profile ends",
  "(between two frames)"
]
BETWEEN = STEPS.size - 1

unless Object.const_defined?(:FrameProfile)
  # Wall time only, from Time.now.
  module FrameProfile
    @marks = []
    def self.mark(step)
      @marks << step << Time.now.to_f
    end

    def self.marks(first, count)
      flat = []
      count.times do |i|
        flat << @marks[(first + i) * 2] << @marks[(first + i) * 2 + 1] << nil << nil << nil
      end
      flat
    end

    def self.count
      @marks.size / 2
    end

    def self.sampler?
      false
    end
  end
  wall_only = true
end

source  = "frames_640x480.yuyv"
count   = 200
profile = true
samples = nil
every   = 500
words = ARGV.dup
source = words.shift if words[0] && !words[0].include?("=") && words[0] != "noprofile" && words[0].to_i.to_s != words[0]
count  = words.shift.to_i if words[0] && words[0].to_i > 0
words.each do |word|
  if word == "noprofile"
    profile = false
  elsif word[0, 8] == "samples="
    samples = word[8..-1]
  elsif word[0, 6] == "every="
    every = word[6..-1].to_i
  else
    raise ArgumentError, "unknown option #{word}"
  end
end
raise "this mruby has no sampler: build it with profile/build_config.rb, on Linux arm64" if samples && !FrameProfile.sampler?

info = GPU.info
puts "GPU device: #{info[:device]} (#{info[:backend]})"
is_file = source[0, 5] != "/dev/"
cam = is_file ? GPU::Camera.open_file(source, 640, 480) : GPU::Camera.open(source, 640, 480)
raise "#{source} gives #{cam.width}x#{cam.height}, not 640x480" unless cam.width == 640 && cam.height == 480

f   = GPU.fftfreq(256)
low = GPU.fuse { |x, y| where(x * x + y * y < 0.01, 1.0, 0.0) } # one kernel

# The frame of lowpass_loop.rb.
steps = proc do
  FrameProfile.mark(1)
  frame = cam.read_gray
  if frame.nil? && is_file          # the end of the file: start again
    cam.rewind
    frame = cam.read_gray
  end
  FrameProfile.mark(2)
  cast = GPU::SFloat.cast(frame)
  FrameProfile.mark(3)
  img = cast[112...368, 192...448]
  FrameProfile.mark(4)
  spectrum = img.fft2
  FrameProfile.mark(5)
  x = f.reshape(1, 256)
  y = f.reshape(256, 1)
  FrameProfile.mark(6)
  mask = low.(x, y)
  FrameProfile.mark(7)
  kept = spectrum * mask
  FrameProfile.mark(8)
  back = kept.ifft2
  FrameProfile.mark(9)
  out = back.real
  FrameProfile.mark(10)
  colors = out.colormap
  FrameProfile.mark(11)
  colors.write_png("lowpass.png")
  FrameProfile.mark(12)
end

prof_wall = []      # GPU.profile's own time of each frame
gpu_wait  = []      # the time of its waits
gpu_busy  = []      # the GPU time of its batches
transfer  = []      # the time of its transfers
count.times do |i|
  FrameProfile.sample(every) if samples && i == 1      # not the first frame
  FrameProfile.mark(0)
  if profile
    prof = GPU.profile(&steps)
    FrameProfile.mark(BETWEEN)
    w = g = t = 0.0
    prof.waits.each { |wait| w += wait[:time_us]; g += wait[:gpu_us] || 0.0 }
    prof.transfers.each { |tr| t += tr[:time_us] }
    prof_wall << prof.time_us
    gpu_wait << w
    gpu_busy << g
    transfer << t
  else
    steps.call
    FrameProfile.mark(BETWEEN)
  end
end
FrameProfile.mark(0)       # ends the last "between two frames"
if samples
  FrameProfile.stop
  puts "wrote #{FrameProfile.write_samples(samples)} samples to #{samples}, one every #{every} us"
end
cam.close

def median(values)
  sorted = values.sort
  n = sorted.size
  n.odd? ? sorted[n / 2] : (sorted[n / 2 - 1] + sorted[n / 2]) / 2.0
end

def mean(values)
  sum = 0.0
  values.each { |v| sum += v }
  sum / values.size
end

if count < 2
  puts "one frame only: no table (the first frame also creates the pipelines)"
else
  # columns[c][step] is the list of values, one for each frame after the first.
  per_frame = STEPS.size
  names   = ["wall", "CPU", "blocked", "others"]
  columns = Array.new(4) { Array.new(STEPS.size) { [] } }
  totals  = Array.new(4) { [] }
  (1...count).each do |i|
    m = FrameProfile.marks(i * per_frame, per_frame + 1)
    sum = [0.0, 0.0, 0.0, 0.0]
    STEPS.size.times do |s|
      wall = (m[(s + 1) * 5 + 1] - m[s * 5 + 1]) * 1000.0
      if wall_only
        row = [wall]
      else
        cpu     = (m[(s + 1) * 5 + 2] - m[s * 5 + 2]) * 1000.0
        process = (m[(s + 1) * 5 + 3] - m[s * 5 + 3]) * 1000.0
        row = [wall, cpu, wall - cpu, process - cpu]
      end
      row.each_with_index do |v, c|
        columns[c][s] << v
        sum[c] += v unless s == BETWEEN
      end
    end
    row_size = wall_only ? 1 : 4
    row_size.times { |c| totals[c] << sum[c] }
  end

  line = proc do |label, lists, fn|
    puts "%-28s %s" % [label, lists.map { |v| v.empty? ? "        " : "%8.3f" % fn.call(v) }.join(" ")]
  end
  med = proc { |v| median(v) }
  puts
  puts "frames 1..#{count - 1}, ms a frame; the median of each step" + (profile ? "" : "; no GPU.profile")
  puts "%-28s %8s %8s %8s %8s" % (["step"] + names)
  STEPS.size.times do |s|
    puts "" if s == BETWEEN
    line.call(STEPS[s], columns.map { |c| c[s] }, med)
  end
  puts
  line.call("a frame: median", totals, med)
  line.call("a frame: mean", totals, proc { |v| mean(v) })
  puts "%-28s %s" % ["a frame: sum of the medians",
                     columns.map { |c| c[0].empty? ? "        " : "%8.3f" % c[0...BETWEEN].inject(0.0) { |a, v| a + median(v) } }.join(" ")]
  puts "a frame's wall time: min %.3f, max %.3f; %.1f frames/s" %
       [totals[0].min, totals[0].max, 1000.0 / median(totals[0])]
  unless wall_only
    # The kernel counts system time in ticks of 4 ms, so only the whole run says something.
    first = FrameProfile.marks(per_frame, 1)
    last  = FrameProfile.marks(count * per_frame, 1)
    puts "system time: %.1f%% of this thread's CPU time, over frames 1..#{count - 1} and the time between them" %
         [100.0 * (last[4] - first[4]) / (last[2] - first[2])]
  end
  if profile
    puts
    puts "GPU.profile, medians of frames 1..#{count - 1}: its own time of a frame %.3f ms; " \
         "waits %.3f ms, of which the GPU was busy %.3f ms; transfers %.3f ms" %
         [median(prof_wall[1..-1]) / 1000.0, median(gpu_wait[1..-1]) / 1000.0,
          median(gpu_busy[1..-1]) / 1000.0, median(transfer[1..-1]) / 1000.0]
  end
end
