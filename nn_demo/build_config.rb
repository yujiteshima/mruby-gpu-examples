# The mruby build for nn_demo: mruby's default gems, mruby-gpu-runtime,
# mruby-gpu-narray, and mruby-gpu-kernel.
#
#   git clone --depth 1 --branch 4.0.0 https://github.com/mruby/mruby.git
#   cd mruby && MRUBY_CONFIG=/path/to/mruby-gpu-examples/nn_demo/build_config.rb rake
#
# To build with local checkouts of the gems, put them in one directory under
# their repository names (mruby-gpu-runtime, mruby-gpu-narray, mruby-gpu-kernel)
# and point MRUBY_GPU_GEMS at that directory:
#
#   MRUBY_GPU_GEMS=/path/to/checkouts MRUBY_CONFIG=... rake
#
# Set MRUBY_BUILD_DIR to direct mruby's build output to a separate directory.
#
# mruby writes build_config.rb.lock next to this file with the commit of each
# gem it fetched. Delete that file to build with newer commits. git ignores it.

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
    ['mruby-gpu-kernel',  'main'],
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
