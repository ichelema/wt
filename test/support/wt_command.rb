# frozen_string_literal: true

require "open3"
require "rbconfig"

# Runs the real exe/wt of this checkout as a separate process, like a user or a hook does.
module WtCommand
  ROOT = File.expand_path("../..", __dir__)

  # Returns [exit status, stdout, stderr].
  def wt(*args, dir:, env: {})
    stdout, stderr, status = Open3.capture3(env, RbConfig.ruby, "-I", File.join(ROOT, "lib"),
                                            File.join(ROOT, "exe", "wt"), *args, chdir: dir)
    [status.exitstatus, stdout, stderr]
  end

  # A PATH that contains only the given programs, to simulate a missing dependency.
  def path_with_only(dir, *programs)
    programs.each do |program|
      source = ENV.fetch("PATH").split(File::PATH_SEPARATOR).map { File.join(it, program) }.find { File.executable?(it) }
      File.symlink(source, File.join(dir, program))
    end
    dir
  end
end
