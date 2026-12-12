# The mruby build for the examples: mruby's default gems and the five GPU gems.
#
#   git clone --depth 1 --branch 4.0.0 https://github.com/mruby/mruby.git
#   cd mruby && MRUBY_CONFIG=/path/to/mruby-gpu-examples/build_config.rb rake
#
# The gems come from the main branches on GitHub. To build with your own
# checkouts, put them in one directory under their repository names
# (mruby-gpu-runtime, mruby-gpu-narray, ...) and name that directory:
#
#   MRUBY_GPU_GEMS=/path/to/checkouts MRUBY_CONFIG=... rake
#
# A gem that is not in that directory still comes from GitHub.

MRuby::Build.new do |conf|
  macos = RUBY_PLATFORM.include?('darwin')
  conf.toolchain macos ? :clang : :gcc
  conf.gembox 'default'

  if macos
    # Homebrew's Vulkan loader and MoltenVK.
    conf.cc.include_paths     << '/opt/homebrew/include'
    conf.linker.library_paths << '/opt/homebrew/lib'
  end

  # In the order of their dependencies: a gem that is already listed is not
  # fetched again when a later one depends on it.
  local = ENV['MRUBY_GPU_GEMS']
  %w[runtime narray kernel camera image].each do |name|
    gem = "mruby-gpu-#{name}"
    dir = local && File.join(File.expand_path(local), gem)
    if dir && File.directory?(dir)
      conf.gem dir
    else
      conf.gem github: "yujiteshima/#{gem}", branch: 'main'
    end
  end
end
