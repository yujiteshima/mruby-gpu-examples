# Example 1: a low-pass filter on a camera frame with a 2-D FFT.
#
#   cd example1 && mruby lowpass.rb        # writes lowpass.png
#
# In NumPy this is ifft2(fft2(img) * mask).real, with the mask built from
# fftfreq; lowpass_numpy.py is that program. The six lines below are the code
# of the grant application, as it was written there. lowpass_file.rb is the
# same program for a machine without a camera: only its first line differs.

cam = GPU::Camera.open("/dev/video0", 640, 480)
img = GPU::SFloat.cast(cam.read_gray)[112...368, 192...448]    # the central 256 x 256 (FFT lengths are powers of two)
f   = GPU.fftfreq(256)
low = GPU.fuse { |x, y| where(x * x + y * y < 0.01, 1.0, 0.0) } # one kernel
out = (img.fft2 * low.(f.reshape(1, 256), f.reshape(256, 1))).ifft2.real   # drop the high frequencies and go back
out.colormap.write_png("lowpass.png")
