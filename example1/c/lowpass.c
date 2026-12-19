/* lowpass.c -- Example 1 in plain C on the five mruby-gpu cores.
 *
 * No mruby VM and no Spinel: calls gpu_core.h, gpu_narray_core.h,
 * gpu_kernel_core.h, gpu_image_core.h and gpu_camera_core.h directly.
 *
 * Usage:
 *   lowpass [source] [frames] [prefix]
 *
 *   source   a raw 640x480 YUYV recording (default: frames_640x480.yuyv), or
 *            a V4L2 device path starting with /dev/ (Linux only); a file
 *            starts again from frame 0 when it reaches the end
 *   frames   number of frames to filter (default: 1)
 *   prefix   if given, writes <prefix>frame.png (640x480 grey luma) and
 *            <prefix>out.f32 (little-endian float32 [256, 256], row-major)
 *            for the last frame, matching example1/lowpass_loop.rb
 *
 * Every frame writes lowpass.png in the current directory and runs the same
 * 26 dispatches as lowpass.rb / lowpass_loop.rb:
 *   read_gray -> cast(f32) -> slice([112...368, 192...448]) -> fft2
 *   -> mask = low.(f.reshape(1, 256), f.reshape(256, 1))
 *   -> mul -> ifft2 -> real -> colormap -> write_png("lowpass.png")
 */
#define _POSIX_C_SOURCE 200809L

#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "gpu_camera_core.h"
#include "gpu_core.h"
#include "gpu_image_core.h"
#include "gpu_kernel_core.h"
#include "gpu_narray_core.h"
#include "lowpass_mask_glsl.h"

#define FRAME_WIDTH  640
#define FRAME_HEIGHT 480
#define CROP_SIZE    256
#define CROP_Y0      112
#define CROP_Y1      368
#define CROP_X0      192
#define CROP_X1      448

static double now_ms(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    return 0.0;
  }
  return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1.0e6;
}

static void print_core_error(const char *what) {
  long kind = gpu_core_last_error_kind();
  const char *msg = gpu_core_last_error_message();
  if (kind == GPU_CORE_COMPILE) {
    const char *full = gpu_kn_compile_message();
    if (full && full[0] != '\0') {
      msg = full;
    }
  }
  fprintf(stderr, "error: %s: %s (kind %ld)\n", what, msg ? msg : "(no message)", kind);
}

static int cmp_double(const void *a, const void *b) {
  double da = *(const double *)a;
  double db = *(const double *)b;
  return (da > db) - (da < db);
}

static double median_value(double *values, size_t n) {
  qsort(values, n, sizeof(double), cmp_double);
  if (n % 2 == 1) {
    return values[n / 2];
  }
  return 0.5 * (values[n / 2 - 1] + values[n / 2]);
}

static int write_f32_le(gpu_core_buffer *buf, const char *path) {
  size_t count = gpu_core_buffer_count(buf);
  if (gpu_core_buffer_dtype(buf) != GPU_CORE_DTYPE_FLOAT32 ||
      count != (size_t)CROP_SIZE * CROP_SIZE) {
    fprintf(stderr, "error: expected float32 [%d, %d] buffer for %s\n",
            CROP_SIZE, CROP_SIZE, path);
    return -1;
  }
  const void *mapped = gpu_core_buffer_map(buf);
  if (!mapped) {
    print_core_error("mapping output buffer");
    return -1;
  }
  FILE *fp = fopen(path, "wb");
  if (!fp) {
    fprintf(stderr, "error: cannot open %s: %s\n", path, strerror(errno));
    gpu_core_buffer_unmap(buf);
    return -1;
  }
  const uint32_t *words = (const uint32_t *)mapped;
  int ok = 1;
  for (size_t i = 0; i < count; i++) {
    uint32_t w = words[i];
    unsigned char le[4] = {
      (unsigned char)(w & 0xffu),
      (unsigned char)((w >> 8) & 0xffu),
      (unsigned char)((w >> 16) & 0xffu),
      (unsigned char)((w >> 24) & 0xffu),
    };
    if (fwrite(le, 1, 4, fp) != 4) {
      fprintf(stderr, "error: failed writing %s: %s\n", path, strerror(errno));
      ok = 0;
      break;
    }
  }
  if (fclose(fp) != 0) {
    fprintf(stderr, "error: failed closing %s: %s\n", path, strerror(errno));
    ok = 0;
  }
  gpu_core_buffer_unmap(buf);
  return ok ? 0 : -1;
}

static char *join_path(const char *prefix, const char *suffix) {
  size_t plen = strlen(prefix);
  size_t slen = strlen(suffix);
  char *out = (char *)malloc(plen + slen + 1);
  if (!out) {
    fprintf(stderr, "error: out of memory building path\n");
    return NULL;
  }
  memcpy(out, prefix, plen);
  memcpy(out + plen, suffix, slen + 1);
  return out;
}

static long parse_frame_count(const char *text, long *out) {
  char *end = NULL;
  errno = 0;
  long val = strtol(text, &end, 10);
  if (errno != 0 || end == text || *end != '\0' || val < 1) {
    fprintf(stderr, "error: frame count must be a positive integer, got '%s'\n", text);
    return -1;
  }
  *out = val;
  return 0;
}

int main(int argc, char **argv) {
  const double t_prog_start = now_ms();

  if (argc > 4) {
    fprintf(stderr, "usage: %s [source] [frames] [prefix]\n", argv[0]);
    return 1;
  }
  const char *source = (argc >= 2) ? argv[1] : "frames_640x480.yuyv";
  long count = 1;
  if (argc >= 3 && parse_frame_count(argv[2], &count) != 0) {
    return 1;
  }
  const char *prefix = (argc >= 4) ? argv[3] : NULL;
  const int is_file = strncmp(source, "/dev/", 5) != 0;

  int rc = 1;
  gpu_camera *cam = NULL;
  gpu_core_buffer *f = NULL;
  gpu_kernel *low = NULL;
  gpu_core_buffer *last_frame = NULL;
  gpu_core_buffer *last_out = NULL;
  double *wall_ms = NULL;

  if (gpu_na_check_core() != 0) { print_core_error("gpu_na_check_core"); goto cleanup; }
  if (gpu_kn_check_core() != 0) { print_core_error("gpu_kn_check_core"); goto cleanup; }
  if (gpu_img_check_core() != 0) { print_core_error("gpu_img_check_core"); goto cleanup; }
  if (gpu_cam_check_core() != 0) { print_core_error("gpu_cam_check_core"); goto cleanup; }

  if (gpu_core_start() != 0) {
    print_core_error("gpu_core_start");
    goto cleanup;
  }
  printf("GPU device: %s (%s)\n", gpu_core_device_name(), gpu_core_backend());

  cam = is_file
    ? gpu_cam_open_file(source, FRAME_WIDTH, FRAME_HEIGHT, FRAME_WIDTH * 2, 0, 0.0, 0.0)
    : gpu_cam_open(source, FRAME_WIDTH, FRAME_HEIGHT);
  if (!cam) {
    print_core_error(is_file ? "gpu_cam_open_file" : "gpu_cam_open");
    goto cleanup;
  }
  if (gpu_cam_width(cam) != FRAME_WIDTH || gpu_cam_height(cam) != FRAME_HEIGHT) {
    fprintf(stderr, "error: %s gives %lldx%lld, not %dx%d\n",
            source, (long long)gpu_cam_width(cam), (long long)gpu_cam_height(cam),
            FRAME_WIDTH, FRAME_HEIGHT);
    goto cleanup;
  }

  f = gpu_na_fftfreq(CROP_SIZE, 1.0);
  if (!f) {
    print_core_error("gpu_na_fftfreq");
    goto cleanup;
  }

  /* Same shader and layout as GPU.fuse { |x, y| where(x * x + y * y < 0.01, 1.0, 0.0) }
   * called with [1, 256] and [256, 1] float32 arrays (signature "2:bb": 2 input buffers,
   * 6 push-constant words). Uses the AOT table if linked, else glslangValidator. */
  low = gpu_kn_compile_fused(LOWPASS_MASK_GLSL, sizeof(LOWPASS_MASK_GLSL) - 1,
                             2, 6, GPU_CORE_DTYPE_FLOAT32);
  if (!low) {
    print_core_error("gpu_kn_compile_fused");
    goto cleanup;
  }
  printf("fused kernel: %s\n",
         gpu_kn_precompiled(low) ? "precompiled table" : "compiled by glslangValidator");

  wall_ms = (double *)malloc((size_t)count * sizeof(double));
  if (!wall_ms) {
    fprintf(stderr, "error: out of memory allocating timing array\n");
    goto cleanup;
  }

  const double setup_ms = now_ms() - t_prog_start;
  printf("setup: %.3f ms\n", setup_ms);

  const int64_t slice_kind[2] = {
    GPU_NA_INDEX_RANGE | GPU_NA_RANGE_EXCL,
    GPU_NA_INDEX_RANGE | GPU_NA_RANGE_EXCL,
  };
  const int64_t slice_begin[2] = { CROP_Y0, CROP_X0 };
  const int64_t slice_end[2]   = { CROP_Y1, CROP_X1 };
  const int64_t shape_fx[2]    = { 1, CROP_SIZE };
  const int64_t shape_fy[2]    = { CROP_SIZE, 1 };
  const long cmap_default      = gpu_img_colormap_default();

  for (long i = 0; i < count; i++) {
    const double t0 = now_ms();

    gpu_core_buffer *frame = gpu_cam_read_gray(cam);
    if (!frame && is_file && gpu_cam_at_end(cam)) {
      if (gpu_cam_rewind(cam) != 0) {
        print_core_error("gpu_cam_rewind");
        goto cleanup;
      }
      frame = gpu_cam_read_gray(cam);
    }
    if (!frame) {
      if (is_file && gpu_cam_at_end(cam)) {
        fprintf(stderr, "error: %s has no frames\n", source);
      } else {
        print_core_error("gpu_cam_read_gray");
      }
      goto cleanup;
    }

    gpu_core_buffer *f32 = gpu_na_cast(frame, GPU_CORE_DTYPE_FLOAT32);
    if (!f32) {
      gpu_core_buffer_release(frame);
      print_core_error("gpu_na_cast");
      goto cleanup;
    }

    gpu_core_buffer *img = gpu_na_slice(f32, 2, slice_kind, slice_begin, slice_end);
    gpu_core_buffer_release(f32);
    if (!img) {
      gpu_core_buffer_release(frame);
      print_core_error("gpu_na_slice");
      goto cleanup;
    }

    gpu_core_buffer *spec = gpu_na_fft2(img);
    gpu_core_buffer_release(img);
    if (!spec) {
      gpu_core_buffer_release(frame);
      print_core_error("gpu_na_fft2");
      goto cleanup;
    }

    gpu_core_buffer *fx = gpu_na_reshape(f, 2, shape_fx);
    gpu_core_buffer *fy = fx ? gpu_na_reshape(f, 2, shape_fy) : NULL;
    if (!fx || !fy) {
      gpu_core_buffer_release(fx);
      gpu_core_buffer_release(fy);
      gpu_core_buffer_release(spec);
      gpu_core_buffer_release(frame);
      print_core_error("gpu_na_reshape");
      goto cleanup;
    }

    gpu_kn_args_reset();
    if (gpu_kn_args_add_array(fx) != 0 ||
        gpu_kn_args_add_array(fy) != 0 ||
        gpu_kn_fuse_plan(0) != 0 ||
        gpu_kn_fuse_check_device() != 0) {
      gpu_core_buffer_release(fx);
      gpu_core_buffer_release(fy);
      gpu_core_buffer_release(spec);
      gpu_core_buffer_release(frame);
      print_core_error("gpu_kn_fuse_plan");
      goto cleanup;
    }
    const char *sig = gpu_kn_fuse_signature();
    if (strcmp(sig, "2:bb") != 0) {
      gpu_core_buffer_release(fx);
      gpu_core_buffer_release(fy);
      gpu_core_buffer_release(spec);
      gpu_core_buffer_release(frame);
      fprintf(stderr, "error: unexpected fused signature '%s', expected '2:bb'\n", sig);
      goto cleanup;
    }
    gpu_core_buffer *mask = gpu_kn_fuse_call(low);
    gpu_core_buffer_release(fx);
    gpu_core_buffer_release(fy);
    if (!mask) {
      gpu_core_buffer_release(spec);
      gpu_core_buffer_release(frame);
      print_core_error("gpu_kn_fuse_call");
      goto cleanup;
    }

    gpu_core_buffer *prod = gpu_na_binop(GPU_NA_MUL, spec, mask);
    gpu_core_buffer_release(spec);
    gpu_core_buffer_release(mask);
    if (!prod) {
      gpu_core_buffer_release(frame);
      print_core_error("gpu_na_binop(MUL)");
      goto cleanup;
    }

    gpu_core_buffer *inv = gpu_na_ifft2(prod);
    gpu_core_buffer_release(prod);
    if (!inv) {
      gpu_core_buffer_release(frame);
      print_core_error("gpu_na_ifft2");
      goto cleanup;
    }

    gpu_core_buffer *out = gpu_na_real(inv);
    gpu_core_buffer_release(inv);
    if (!out) {
      gpu_core_buffer_release(frame);
      print_core_error("gpu_na_real");
      goto cleanup;
    }

    double limits[2] = { 0.0, 0.0 };
    long from_data = gpu_img_colormap_limits(out, 0, 0.0, 0, 0.0, limits);
    if (from_data < 0) {
      gpu_core_buffer_release(out);
      gpu_core_buffer_release(frame);
      print_core_error("gpu_img_colormap_limits");
      goto cleanup;
    }

    gpu_core_buffer *colors = gpu_img_colormap(out, cmap_default, from_data, limits[0], limits[1]);
    if (!colors) {
      gpu_core_buffer_release(out);
      gpu_core_buffer_release(frame);
      print_core_error("gpu_img_colormap");
      goto cleanup;
    }

    int64_t written = gpu_img_png_write(colors, "lowpass.png");
    gpu_core_buffer_release(colors);
    if (written < 0) {
      gpu_core_buffer_release(out);
      gpu_core_buffer_release(frame);
      print_core_error("gpu_img_png_write");
      goto cleanup;
    }

    wall_ms[i] = now_ms() - t0;
    printf("frame %3ld: wall %9.3f ms\n", i, wall_ms[i]);

    if (prefix && i == count - 1) {
      last_frame = frame;
      last_out = out;
    } else {
      gpu_core_buffer_release(out);
      gpu_core_buffer_release(frame);
    }
  }

  gpu_cam_close(cam);

  if (count == 1) {
    printf("one frame only: no summary (the first frame also creates the pipelines)\n");
  } else {
    double *later = wall_ms + 1;
    size_t n = (size_t)(count - 1);
    double min_ms = later[0];
    double max_ms = later[0];
    for (size_t i = 1; i < n; i++) {
      if (later[i] < min_ms) min_ms = later[i];
      if (later[i] > max_ms) max_ms = later[i];
    }
    double med_ms = median_value(later, n);
    printf("frames 1..%ld: wall median %.3f ms, min %.3f, max %.3f; %.1f frames/s\n",
           count - 1, med_ms, min_ms, max_ms, med_ms > 0.0 ? 1000.0 / med_ms : 0.0);
  }

  if (prefix) {
    char *frame_path = join_path(prefix, "frame.png");
    char *f32_path = join_path(prefix, "out.f32");
    if (!frame_path || !f32_path) {
      free(frame_path);
      free(f32_path);
      goto cleanup;
    }
    int ok = 1;
    if (gpu_img_png_write(last_frame, frame_path) < 0) {
      print_core_error("gpu_img_png_write(frame)");
      ok = 0;
    } else if (write_f32_le(last_out, f32_path) != 0) {
      ok = 0;
    }
    if (ok) {
      printf("wrote %s (the luma that was read) and %s (the result, float32 [%d, %d])\n",
             frame_path, f32_path, CROP_SIZE, CROP_SIZE);
    }
    free(frame_path);
    free(f32_path);
    if (!ok) goto cleanup;
  }

  rc = 0;

cleanup:
  free(wall_ms);
  gpu_core_buffer_release(last_out);
  gpu_core_buffer_release(last_frame);
  gpu_kn_release(low);
  gpu_core_buffer_release(f);
  gpu_cam_release(cam);
  gpu_img_shutdown();
  gpu_na_shutdown();
  gpu_core_shutdown();
  return rc;
}
