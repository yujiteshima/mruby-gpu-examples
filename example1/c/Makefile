# Plain C build of Example 1 against the five mruby-gpu cores.
#
#   make                                # sibling checkouts at ../../..
#   make GEMS=/path/to/checkouts        # or MRUBY_GPU_GEMS=/path/to/checkouts
#   make CC=clang                       # or CC=gcc
#   make AOT=0                          # compile the fused mask at run time
#   make KERNEL_TABLE=/path/to/table.c  # link a table from gpu-kernel-aot

GEMS ?= $(if $(MRUBY_GPU_GEMS),$(MRUBY_GPU_GEMS),$(abspath ../../..))
BUILD ?= build
TARGET ?= $(BUILD)/lowpass
CC ?= cc
CFLAGS ?= -O2 -std=gnu99 -Wall -Werror
APP_CFLAGS ?= $(CFLAGS) -Wextra
GLSLANG ?= glslangValidator
AOT ?= 1
KERNEL_TABLE ?=

UNAME_S := $(shell uname -s)
ifeq ($(UNAME_S),Darwin)
  ifneq ($(wildcard /opt/homebrew/include/vulkan/vulkan.h),)
    CPPFLAGS += -I/opt/homebrew/include
  endif
  ifneq ($(wildcard /opt/homebrew/lib/libvulkan.dylib),)
    LDFLAGS += -L/opt/homebrew/lib
  endif
endif

LDLIBS ?= -lvulkan -lm

RUNTIME_DIR := $(GEMS)/mruby-gpu-runtime/src/core
NARRAY_DIR  := $(GEMS)/mruby-gpu-narray/src/core
KERNEL_DIR  := $(GEMS)/mruby-gpu-kernel/src/core
IMAGE_DIR   := $(GEMS)/mruby-gpu-image/src/core
CAMERA_DIR  := $(GEMS)/mruby-gpu-camera/src/core

RUNTIME_SRCS := $(sort $(wildcard $(RUNTIME_DIR)/*.c))
NARRAY_SRCS  := $(sort $(wildcard $(NARRAY_DIR)/*.c))
KERNEL_SRCS  := $(sort $(filter-out $(KERNEL_DIR)/gpu_kernel_aot_default.c,$(wildcard $(KERNEL_DIR)/*.c)))
IMAGE_SRCS   := $(sort $(wildcard $(IMAGE_DIR)/*.c))
CAMERA_SRCS  := $(sort $(wildcard $(CAMERA_DIR)/*.c))

RUNTIME_OBJS := $(patsubst $(RUNTIME_DIR)/%.c,$(BUILD)/runtime/%.o,$(RUNTIME_SRCS))
NARRAY_OBJS  := $(patsubst $(NARRAY_DIR)/%.c,$(BUILD)/narray/%.o,$(NARRAY_SRCS))
KERNEL_OBJS  := $(patsubst $(KERNEL_DIR)/%.c,$(BUILD)/kernel/%.o,$(KERNEL_SRCS))
IMAGE_OBJS   := $(patsubst $(IMAGE_DIR)/%.c,$(BUILD)/image/%.o,$(IMAGE_SRCS))
CAMERA_OBJS  := $(patsubst $(CAMERA_DIR)/%.c,$(BUILD)/camera/%.o,$(CAMERA_SRCS))

GLSL_HDR := $(BUILD)/lowpass_mask_glsl.h
SPV_HDR  := $(BUILD)/lowpass_mask_spv.h
APP_OBJ  := $(BUILD)/lowpass.o

ifeq ($(AOT),0)
  TABLE_OBJ := $(BUILD)/kernel_aot_default.o
else ifneq ($(KERNEL_TABLE),)
  TABLE_OBJ := $(BUILD)/kernel_aot_table.o
else
  TABLE_OBJ := $(BUILD)/lowpass_aot.o
endif

ALL_OBJS := $(APP_OBJ) $(TABLE_OBJ) $(RUNTIME_OBJS) $(NARRAY_OBJS) $(KERNEL_OBJS) $(IMAGE_OBJS) $(CAMERA_OBJS)

APP_INCS := -I$(BUILD) -I$(RUNTIME_DIR) -I$(NARRAY_DIR) -I$(KERNEL_DIR) -I$(IMAGE_DIR) -I$(CAMERA_DIR)

.PHONY: all clean check-gems

all: check-gems $(TARGET)

check-gems:
	@for d in "$(RUNTIME_DIR)" "$(NARRAY_DIR)" "$(KERNEL_DIR)" "$(IMAGE_DIR)" "$(CAMERA_DIR)"; do \
		if [ ! -d "$$d" ]; then \
			echo "error: missing gem core directory: $$d" >&2; \
			echo "set GEMS=/path/to/checkouts (or MRUBY_GPU_GEMS) containing all five mruby-gpu-* repos" >&2; \
			exit 1; \
		fi; \
	done

$(TARGET): $(ALL_OBJS)
	$(CC) $(LDFLAGS) -o $@ $(ALL_OBJS) $(LDLIBS)

$(GLSL_HDR): lowpass_mask.comp
	@mkdir -p $(@D)
	{ \
		echo '#ifndef LOWPASS_MASK_GLSL_H'; \
		echo '#define LOWPASS_MASK_GLSL_H'; \
		echo '#define LOWPASS_MASK_GLSL \'; \
		sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/^/"/' -e 's/$$/\\n" \\/' $<; \
		echo ''; \
		echo '#endif'; \
	} > $@

$(SPV_HDR): lowpass_mask.comp
	@mkdir -p $(@D)
	$(GLSLANG) -V --vn lowpass_mask_spv $< -o $@

$(APP_OBJ): lowpass.c $(GLSL_HDR)
	@mkdir -p $(@D)
	$(CC) $(CPPFLAGS) $(APP_CFLAGS) $(APP_INCS) -c $< -o $@

$(BUILD)/lowpass_aot.o: lowpass_aot.c $(GLSL_HDR) $(SPV_HDR)
	@mkdir -p $(@D)
	$(CC) $(CPPFLAGS) $(APP_CFLAGS) -I$(BUILD) -I$(KERNEL_DIR) -c $< -o $@

$(BUILD)/kernel_aot_table.o: $(KERNEL_TABLE)
	@mkdir -p $(@D)
	$(CC) $(CPPFLAGS) $(CFLAGS) -I$(KERNEL_DIR) -c $< -o $@

$(BUILD)/kernel_aot_default.o: $(KERNEL_DIR)/gpu_kernel_aot_default.c
	@mkdir -p $(@D)
	$(CC) $(CPPFLAGS) $(CFLAGS) -I$(KERNEL_DIR) -c $< -o $@

# Each gem's core compiles with only its own src/core/ include directory,
# matching the isolation required by Spinel and the gems' core CI jobs.
$(BUILD)/runtime/%.o: $(RUNTIME_DIR)/%.c
	@mkdir -p $(@D)
	$(CC) $(CPPFLAGS) $(CFLAGS) -I$(RUNTIME_DIR) -c $< -o $@

$(BUILD)/narray/%.o: $(NARRAY_DIR)/%.c
	@mkdir -p $(@D)
	$(CC) $(CPPFLAGS) $(CFLAGS) -I$(NARRAY_DIR) -c $< -o $@

$(BUILD)/kernel/%.o: $(KERNEL_DIR)/%.c
	@mkdir -p $(@D)
	$(CC) $(CPPFLAGS) $(CFLAGS) -I$(KERNEL_DIR) -c $< -o $@

$(BUILD)/image/%.o: $(IMAGE_DIR)/%.c
	@mkdir -p $(@D)
	$(CC) $(CPPFLAGS) $(CFLAGS) -I$(IMAGE_DIR) -c $< -o $@

$(BUILD)/camera/%.o: $(CAMERA_DIR)/%.c
	@mkdir -p $(@D)
	$(CC) $(CPPFLAGS) $(CFLAGS) -I$(CAMERA_DIR) -c $< -o $@

clean:
	rm -rf $(BUILD)
