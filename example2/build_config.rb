# The mruby build for Example 2: mruby's default gems, mruby-gpu-runtime, and
# mruby-gpu-narray.
#
#   git clone --depth 1 --branch 4.0.0 https://github.com/mruby/mruby.git
#   cd mruby && MRUBY_CONFIG=/path/to/mruby-gpu-examples/example2/build_config.rb rake
#
# mruby-gpu-narray is pinned to branch `yujiteshima/argmax-axis-mrbgpu-24`
# because Example 2 needs:
#   - mruby-gpu-narray#15 (complex ops, PR #38 `yujiteshima/complex-ops-mrbgpu-23`)
#   - mruby-gpu-narray#16 (argmax/unravel_index, PR #39 `yujiteshima/argmax-axis-mrbgpu-24`,
#     which merges PR #38)
# Switch mruby-gpu-narray back to `branch: 'main'` once PRs #38 and #39 merge.
#
# To build with your own checkouts, put them in one directory under their
# repository names (mruby-gpu-runtime, mruby-gpu-narray) and name that
# directory:
#
#   MRUBY_GPU_GEMS=/path/to/checkouts MRUBY_CONFIG=... rake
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

  local = ENV['MRUBY_GPU_GEMS']
  gems = [
    ['mruby-gpu-runtime', 'main'],
    # TODO: switch back to 'main' after mruby-gpu-narray#38 and #39 merge.
    ['mruby-gpu-narray', 'yujiteshima/argmax-axis-mrbgpu-24'],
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
