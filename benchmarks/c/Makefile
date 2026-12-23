# Standalone plain-C benchmark binary calling the four gems' src/core/ APIs
# directly (no mruby VM, no Spinel runtime).
#
# Usage:
#   make -C benchmarks/c GEMS_DIR=/path/to/gems BUILD_DIR=/path/to/benchmarks/.build/c
#
# Never writes inside GEMS_DIR; all objects and the output binary live in BUILD_DIR.

GEMS_DIR  ?= ../.build/gems
BUILD_DIR ?= ../.build/c
UNAME_S   := $(shell uname -s)

ifeq ($(UNAME_S),Darwin)
  CC       ?= clang
  VK_INC   := -I/opt/homebrew/include
  VK_LIB   := -L/opt/homebrew/lib -lvulkan
else
  CC       ?= gcc
  VK_INC   :=
  VK_LIB   := -lvulkan
endif

RT_DIR  := $(GEMS_DIR)/mruby-gpu-runtime/src/core
NA_DIR  := $(GEMS_DIR)/mruby-gpu-narray/src/core
KN_DIR  := $(GEMS_DIR)/mruby-gpu-kernel/src/core
IMG_DIR := $(GEMS_DIR)/mruby-gpu-image/src/core

CORE_INCS := -I$(RT_DIR) -I$(NA_DIR) -I$(KN_DIR) -I$(IMG_DIR) $(VK_INC)
CFLAGS_CORE ?= -std=gnu99 -O2 $(CORE_INCS)
CFLAGS_APP  ?= -std=gnu99 -O2 -Wall -Wextra -Werror $(CORE_INCS)
LDFLAGS     ?= $(VK_LIB) -lm

RT_SRCS  := $(sort $(wildcard $(RT_DIR)/*.c))
NA_SRCS  := $(sort $(wildcard $(NA_DIR)/*.c))
KN_SRCS  := $(sort $(wildcard $(KN_DIR)/*.c))
IMG_SRCS := $(sort $(wildcard $(IMG_DIR)/*.c))

RT_OBJS  := $(patsubst $(RT_DIR)/%.c,$(BUILD_DIR)/obj/rt/%.o,$(RT_SRCS))
NA_OBJS  := $(patsubst $(NA_DIR)/%.c,$(BUILD_DIR)/obj/na/%.o,$(NA_SRCS))
KN_OBJS  := $(patsubst $(KN_DIR)/%.c,$(BUILD_DIR)/obj/kn/%.o,$(KN_SRCS))
IMG_OBJS := $(patsubst $(IMG_DIR)/%.c,$(BUILD_DIR)/obj/img/%.o,$(IMG_SRCS))
APP_OBJ  := $(BUILD_DIR)/obj/bench_c.o
TARGET   := $(BUILD_DIR)/bench_c

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(APP_OBJ) $(RT_OBJS) $(NA_OBJS) $(KN_OBJS) $(IMG_OBJS)
	@mkdir -p $(dir $@)
	$(CC) -O2 $^ $(LDFLAGS) -o $@

$(APP_OBJ): bench_c.c
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS_APP) -c $< -o $@

$(BUILD_DIR)/obj/rt/%.o: $(RT_DIR)/%.c
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS_CORE) -c $< -o $@

$(BUILD_DIR)/obj/na/%.o: $(NA_DIR)/%.c
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS_CORE) -c $< -o $@

$(BUILD_DIR)/obj/kn/%.o: $(KN_DIR)/%.c
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS_CORE) -c $< -o $@

$(BUILD_DIR)/obj/img/%.o: $(IMG_DIR)/%.c
	@mkdir -p $(dir $@)
	$(CC) $(CFLAGS_CORE) -c $< -o $@

clean:
	rm -rf $(BUILD_DIR)
