# lowpass_loop.rb's frame with clocks around its steps, for examples#11:
# frames that block while lowpass.png is written on a Raspberry Pi 5. The
# report is ../2026-12-13_png-write-stalls.md.
#
#   mruby stall_loop.rb [key=value ...]
#
#   source=FILE   raw 640x480 YUYV frames (default frames_640x480.yuyv); it
#                 starts again from the first frame at the end of the file
#   frames=N      how many frames (default 600)
#   out=PATH      the PNG file (default lowpass.png)
#   write=MODE    how the PNG goes to the file (default trunc):
#                   trunc   colors.write_png(out), as lowpass_loop.rb does:
#                           fopen "wb" truncates the file, then writes it again
#                   rename  colors.write_png(out + ".tmp"), then
#                           File.rename(out + ".tmp", out)
#                   split   colors.encode_png, then File.open(out, "wb"), write
#                           and close, timed apart: the system calls of
#                           write_png's fopen, fwrite and fclose
#                   inplace colors.encode_png, then the file opened without
#                           O_TRUNC, written over from its start, cut to the
#                           new length with ftruncate, and closed
#                   none    colors.encode_png only, and no file
#   pool=SIZE     GPU.pool_limit: default, off (0), or a size in MiB
#   ballast=MIB   hold this much memory, written, while it runs (default 0)
#   pace=MS       make each frame last at least MS ms, by waiting at its end
#   log=PATH      write one line per frame there, at the end
#
# The frame is lowpass_loop.rb's, inside GPU.profile as there, with
# `out.colormap.write_png(...)` as two statements so that a clock can be read
# between them. The clocks are Time.now (CLOCK_REALTIME, the clock of the
# sampler), and the thread's CPU time from /proc/thread-self/schedstat where
# there is one (Linux). Nothing is written to a file while the frames run,
# except the PNG: the lines of the log are kept in memory until the end.
#
# The columns of the log, in ms:
#
#   frame t_start           the frame, and when it started (s, CLOCK_REALTIME)
#   wall                    the frame, from before read_gray to after GPU.profile
#   prof gpu waits          GPU.profile's time of the frame, its GPU time, its waits
#   read                    cam.read_gray
#   record                  the cast, the slice, fft2, the mask, ifft2 and real,
#                           which are only recorded
#   colormap                out.colormap: runs the first batch, reads out back
#   file                    everything after colormap: the write of `write=`
#   s1 s2 s3 s4             its parts: trunc: write_png; rename: write_png to
#                           the .tmp file, rename; split: encode, open, write,
#                           close; inplace: encode, open, write, ftruncate and
#                           close; none: encode
#   cpu file_cpu            the CPU time of this thread in the frame, and in
#                           `file` (empty without /proc)
#   bytes                   the size of the PNG

def now
  Time.now.to_f
end

SCHEDSTAT = "/proc/thread-self/schedstat"
HAS_SCHEDSTAT = File.exist?(SCHEDSTAT)

# This thread's CPU time in s, or nil.
def cpu_s
  return nil unless HAS_SCHEDSTAT
  File.open(SCHEDSTAT, "r") { |f| f.read }.split(" ")[0].to_i / 1.0e9
end

opts = {
  "source" => "frames_640x480.yuyv", "frames" => "600", "out" => "lowpass.png",
  "write" => "trunc", "pool" => "default", "ballast" => "0", "pace" => "0", "log" => nil
}
ARGV.each do |arg|
  key, value = arg.split("=", 2)
  raise ArgumentError, "unknown option #{arg} (see the comment at the top)" unless value && opts.key?(key)
  opts[key] = value
end
source = opts["source"]
count  = opts["frames"].to_i
path   = opts["out"]
mode   = opts["write"]
pace   = opts["pace"].to_f / 1000.0
raise ArgumentError, "write= is trunc, rename, split, inplace or none" unless %w[trunc rename split inplace none].include?(mode)
tmp = path + ".tmp"

case opts["pool"]
when "default" then GPU.pool_limit = nil
when "off"     then GPU.pool_limit = 0
else                GPU.pool_limit = (opts["pool"].to_f * 1024 * 1024).to_i
end

ballast = nil
mib = opts["ballast"].to_i
ballast = "b" * (mib * 1024 * 1024) if mib > 0    # written, so it is resident

info = GPU.info
puts "GPU device: #{info[:device]} (#{info[:backend]})"
puts "options: " + opts.keys.map { |k| "#{k}=#{opts[k]}" }.join(" ")
cam = GPU::Camera.open_file(source, 640, 480)
raise "#{source} gives #{cam.width}x#{cam.height}, not 640x480" unless cam.width == 640 && cam.height == 480

f   = GPU.fftfreq(256)
low = GPU.fuse { |x, y| where(x * x + y * y < 0.01, 1.0, 0.0) } # one kernel

rows = []
memory_before = GPU.memory
count.times do |i|
  t0 = now
  c0 = cpu_s
  t1 = t2 = t3 = t4 = c3 = c4 = bytes = nil
  parts = nil
  prof = GPU.profile do
    frame = cam.read_gray
    if frame.nil?                     # the end of the file: start again
      cam.rewind
      frame = cam.read_gray
    end
    t1 = now
    img = GPU::SFloat.cast(frame)[112...368, 192...448]
    out = (img.fft2 * low.(f.reshape(1, 256), f.reshape(256, 1))).ifft2.real
    t2 = now
    colors = out.colormap
    t3 = now
    c3 = cpu_s
    case mode
    when "trunc"
      bytes = colors.write_png(path)
      t4 = now
      parts = [t4 - t3]
    when "rename"
      bytes = colors.write_png(tmp)
      ta = now
      File.rename(tmp, path)
      t4 = now
      parts = [ta - t3, t4 - ta]
    when "split"
      png = colors.encode_png
      ta = now
      file = File.open(path, "wb")
      tb = now
      bytes = file.write(png)
      tc = now
      file.close
      t4 = now
      parts = [ta - t3, tb - ta, tc - tb, t4 - tc]
    when "inplace"
      png = colors.encode_png
      ta = now
      file = File.open(path, File::WRONLY | File::CREAT)
      tb = now
      bytes = file.write(png)
      tc = now
      file.truncate(bytes)
      file.close
      t4 = now
      parts = [ta - t3, tb - ta, tc - tb, t4 - tc]
    when "none"
      png = colors.encode_png
      bytes = png.size
      t4 = now
      parts = [t4 - t3]
    end
    c4 = cpu_s
  end
  t5 = now
  c5 = cpu_s
  gpu_us = 0.0
  prof.dispatches.each { |d| gpu_us += d[:time_us] }
  ms = proc { |s| s ? "%.3f" % (s * 1000.0) : "" }
  rows << [i.to_s, "%.6f" % t0, ms.(t5 - t0), "%.3f" % (prof.time_us / 1000.0),
           "%.3f" % (gpu_us / 1000.0), prof.waits.size.to_s,
           ms.(t1 - t0), ms.(t2 - t1), ms.(t3 - t2), ms.(t4 - t3),
           ms.(parts[0]), ms.(parts[1]), ms.(parts[2]), ms.(parts[3]),
           ms.(c0 && c5 ? c5 - c0 : nil), ms.(c3 && c4 ? c4 - c3 : nil), bytes.to_s].join("\t")
  if pace > 0
    left = t0 + pace - now
    IO.select(nil, nil, nil, left) if left > 0
  end
end
cam.close
memory_after = GPU.memory

if opts["log"]
  File.open(opts["log"], "w") do |log|
    log.write("frame\tt_start\twall\tprof\tgpu\twaits\tread\trecord\tcolormap\tfile\t" \
              "s1\ts2\ts3\ts4\tcpu\tfile_cpu\tbytes\n")
    rows.each { |row| log.write(row + "\n") }
  end
end

def median(values)
  sorted = values.sort
  n = sorted.size
  n.odd? ? sorted[n / 2] : (sorted[n / 2 - 1] + sorted[n / 2]) / 2.0
end

# The summary leaves the first frame out: it also creates the pipelines.
later = rows[1..-1] || []
if later.empty?
  puts "one frame only: no summary"
else
  wall    = later.map { |r| r.split("\t")[2].to_f }
  file_ms = later.map { |r| r.split("\t")[9].to_f }
  sum = 0.0
  wall.each { |w| sum += w }
  puts "frames 1..#{rows.size - 1}: wall median %.3f ms, mean %.3f, max %.3f; " \
       "file median %.3f ms, max %.3f; frames over 100 ms: %d" %
       [median(wall), sum / wall.size, wall.max, median(file_ms), file_ms.max,
        wall.count { |w| w > 100.0 }]
end
puts "GPU.memory before: #{memory_before.inspect}"
puts "GPU.memory after:  #{memory_after.inspect}"
puts "ballast: #{ballast ? ballast.size : 0} bytes"
