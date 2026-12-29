# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "rbconfig"
require_relative "git_sandbox"
require_relative "native"

# Runs the real exe/wt of this checkout as a separate process, like a user or a hook does; with WT_NATIVE,
# the binary (native.rb).
# Include it with GitSandbox, which provides the sandbox and its HOME.
module WtCommand
  ROOT = File.expand_path("../..", __dir__)
  # With COVERAGE set, exe/wt measures its own coverage (test/support/coverage_child.rb). An option
  # of ruby and not RUBYOPT, which would reach the environment of wt.
  COVERAGE_OPTIONS = (ENV["COVERAGE"] ? ["-r", File.join(ROOT, "test", "support", "coverage_child.rb")] : []).freeze

  # Returns [exit status, stdout, stderr].
  def wt(*args, dir:, env: {})
    run_clean(*wt_command(*args), dir:, env:)
  end

  # Runs wt with +points+, one item or more of the list of wt_points.rb: what stops wt, or changes a file under
  # it, at a known point. Fails when wt did not reach one of them. A run that ends measures its
  # coverage. Returns [exit status, stdout, stderr], with a nil status after a signal.
  def wt_at(points, *args, dir:, env: {})
    points = [points].flatten
    File.write(fired_file, "")
    env = env.merge("WT_TEST_POINTS" => JSON.generate(points), "WT_TEST_FIRED" => fired_file)
    result = run_clean(*points_command(*args), dir:, env:)

    assert_empty points.each_index.to_a - fired, "wt did not reach every point of #{points.inspect}: #{result.inspect}"
    result
  end

  # The points that the last wt_at reached, by their index in its list, once for each time.
  def fired = File.readlines(fired_file, chomp: true).map(&:to_i)

  # The command of a wt that has the points of wt_points.rb.
  def points_command(*args)
    if Native::BINARY
      skip "not for the binary that is distributed: set WT_NATIVE_POINTS" unless Native::POINTS_BINARY
      native_started
      return [Native::POINTS_BINARY, *args]
    end

    wt_command(*args, options: ["-r", File.join(ROOT, Native::POINTS)])
  end

  # Runs +command+ with the variables of clean_env and +env+ alone, like a hook or a cron job that
  # starts wt: nothing of the test process (locale, HOME, PATH, Bundler) reaches it. A nil value in
  # +env+ removes the variable. +input+ goes to stdin, +options+ to Process.spawn. Returns [exit status, stdout, stderr].
  def run_clean(*command, dir:, env: {}, input: "", **options)
    stdout, stderr, status = Open3.capture3(clean_env.merge(env), *command, stdin_data: input, chdir: dir,
      unsetenv_others: true, **options)
    [status.exitstatus, stdout, stderr]
  end

  # Runs `wt hook <event>` with +input+ on stdin, like Claude Code runs a hook. Returns [exit status, stdout, stderr].
  def wt_hook(event, input, dir:, env: {}) = run_clean(*wt_command("hook", event), dir:, env:, input:)

  def clean_env
    GitSandbox::GIT_ENV.merge(
      "LC_ALL" => "C",
      "HOME" => home,
      "PATH" => clean_path,
      "GIT_CEILING_DIRECTORIES" => sandbox,
      # Dir.mktmpdir reads it.
      "TMPDIR" => ENV.fetch("TMPDIR", nil)
    )
  end

  # The shell enters +dir+, removes it, then becomes wt.
  def wt_in_a_removed_directory(dir, *args, env: {}) = in_a_removed_directory(dir, *wt_command(*args), env:)

  # The shell enters +dir+, removes it, then becomes +command+, with +input+ on stdin.
  def in_a_removed_directory(dir, *command, env: {}, input: "")
    FileUtils.mkdir_p(dir)
    run_clean("/bin/sh", "-c", 'cd "$1" && rmdir "$1" && shift && exec "$@"', "sh", dir, *command, dir: sandbox, env:,
      input:)
  end

  # Whether the process +pid+ has the file +path+ open: wt opens the lock file, then waits for it.
  def open_by?(pid, path)
    Dir.children("/proc/#{pid}/fd").any? do
      File.readlink("/proc/#{pid}/fd/#{it}") == path
    rescue Errno::ENOENT
      false
    end
  rescue Errno::ENOENT, Errno::EACCES
    # A process in the middle of its execve does not let its fd directory be read (memory/ambiente.md).
    false
  end

  # A PATH that contains only the given programs, to simulate a missing dependency.
  def path_with_only(dir, *programs)
    programs.each { File.symlink(find_program(it), File.join(dir, it)) }
    dir
  end

  # The PATH of clean_env with the shell code +script+ in the place of +program+, which it can run as "$REAL": it
  # ends wt ($PPID) or the program at a known moment, for a binary too.
  def path_with_fake(program, script)
    dir = Dir.mktmpdir(program, sandbox)
    File.write(File.join(dir, program), "#!/bin/sh\nREAL='#{find_program(program)}'\n#{script}", perm: 0o755)
    [dir, clean_path].join(File::PATH_SEPARATOR)
  end

  private

  def fired_file = File.join(sandbox, "fired")

  # The directories of Ruby, Git and Unison: no other program of the user is found. A binary needs no Ruby.
  def clean_path
    dirs = [*(RbConfig.ruby unless Native::BINARY), *%w[git unison].filter_map { find_program(it) }].map { File.dirname(it) }
    dirs.uniq.join(File::PATH_SEPARATOR)
  end

  # +options+ are the ones of Ruby, after the measurement of the coverage, which must start before they load wt.
  def wt_command(*args, options: [])
    native_started
    return [Native::BINARY, *args] if Native::BINARY

    [RbConfig.ruby, *COVERAGE_OPTIONS, *options, "-I", File.join(ROOT, "lib"), File.join(ROOT, "exe", "wt"), *args]
  end

  # The first executable +program+ in the PATH of the test process, or nil.
  def find_program(program)
    ENV.fetch("PATH").split(File::PATH_SEPARATOR).map { File.join(it, program) }.find { File.executable?(it) }
  end
end
