# The mruby build for Example 3: mruby's default gems, the four gems of the
# example, and the runtime under them.
#
#   git clone --depth 1 --branch 4.0.0 https://github.com/mruby/mruby.git
#   cd mruby && MRUBY_CONFIG=/path/to/mruby-gpu-examples/example3/build_config.rb rake
#
# All five gems track `main`. Two more things come with them:
#
# - picoruby-pono_tsd adds mruby's own mruby-sleep, which the default gems
#   leave out: the driver waits with Kernel#sleep.
# - picoruby-dsp compiles a few files of CMSIS-DSP, and clones it into its own
#   lib/ during the first build. To use a checkout that is already there:
#
#   CMSIS_DSP_PATH=/path/to/CMSIS-DSP MRUBY_CONFIG=... rake
#
# To build with your own checkouts of the gems, put them in one directory
# under their repository names (mruby-gpu-runtime, picoruby-dsp, ...) and name
# that directory. A gem that is not in it still comes from GitHub:
#
#   MRUBY_GPU_GEMS=/path/to/checkouts MRUBY_CONFIG=... rake
#
# Set MRUBY_BUILD_DIR to direct mruby's build output to a separate directory.
#
# mruby writes build_config.rb.lock next to this file, with the commit of each
# gem it fetched, and uses those commits again in later builds. Delete that
# file to build with the newest commits. git ignores it.

MRuby::Build.new do |conf|
  macos = RUBY_PLATFORM.include?('darwin')
  conf.toolchain macos ? :clang : :gcc
  conf.gembox 'default'

  if macos
    # Homebrew's Vulkan loader and MoltenVK.
    conf.cc.include_paths     << '/opt/homebrew/include'
    conf.linker.library_paths << '/opt/homebrew/lib'
  end

  if ENV['MRUBY_BUILD_DIR'] && !ENV['MRUBY_BUILD_DIR'].empty?
    conf.build_dir = File.expand_path(ENV['MRUBY_BUILD_DIR'])
  end

  local = ENV['MRUBY_GPU_GEMS']
  gems = [
    ['mruby-gpu-runtime', 'main'],
    ['mruby-gpu-narray',  'main'],
    ['mruby-gpu-camera',  'main'],
    ['picoruby-dsp',      'main'],
    ['picoruby-pono_tsd', 'main'],
  ]
  gems.each do |gem, branch|
    dir = local && File.join(File.expand_path(local), gem)
    if dir && File.directory?(dir)
      conf.gem dir
    else
      conf.gem github: "yujiteshima/#{gem}", branch: branch
    end
  end
end
