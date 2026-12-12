# The mruby build for example1/profile_frame.rb: the build of ../../build_config.rb
# with the frame-profile gem of this directory, frame pointers and debug
# information. The optimisation is mruby's usual one, and the program runs as
# fast as the plain build; the README has the numbers.
#
#   cd mruby && MRUBY_CONFIG=/path/to/mruby-gpu-examples/example1/profile/build_config.rb rake
#
# MRUBY_GPU_GEMS works as in ../../build_config.rb. mruby writes this build's
# lock file next to this file.

MRuby::Build.new do |conf|
  macos = RUBY_PLATFORM.include?('darwin')
  conf.toolchain macos ? :clang : :gcc
  conf.gembox 'default'

  if macos
    conf.cc.include_paths     << '/opt/homebrew/include'
    conf.linker.library_paths << '/opt/homebrew/lib'
  end

  # The sampler walks the frame records, and report.py reads the names of the
  # source files from the debug information.
  conf.cc.flags << '-fno-omit-frame-pointer' << '-g'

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

  conf.gem File.expand_path(__dir__)
end
