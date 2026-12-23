# mruby build configuration for the cross-runtime benchmark suite.
# Includes mruby's default gems plus all four GPU gems used by the suite:
#   mruby-gpu-runtime, mruby-gpu-narray, mruby-gpu-kernel, mruby-gpu-image
#
#   git clone --depth 1 --branch 4.0.0 https://github.com/mruby/mruby.git
#   cd mruby && MRUBY_CONFIG=/path/to/benchmarks/build_config.rb rake
#
# Set MRUBY_GPU_GEMS to a directory holding local checkouts under their
# repository names to build against those checkouts instead of GitHub main.
#
# Set MRUBY_BUILD_DIR to direct mruby's build output to an isolated directory.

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
    ['mruby-gpu-image',   'main'],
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
