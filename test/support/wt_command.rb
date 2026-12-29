# frozen_string_literal: true

require "fileutils"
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

  # Runs exe/wt with the Ruby +code+ loaded before it, to stop it at a known point; a run that ends
  # measures its coverage. Returns [exit status, stdout, stderr], with a nil status after a signal.
  def wt_with_patch(code, *args, dir:)
    needs_ruby "it loads Ruby code into wt"
    patch = write_file(sandbox, "patch.rb", "require \"wt\"\n#{code}")
    command = wt_command(*args)
    # Just before exe/wt: the measurement of the coverage must start before the patch loads wt.
    command.insert(command.size - args.size - 1, "-r", patch)
    run_clean(*command, dir:)
  end

  # Runs +command+ with the variables of clean_env and +env+ alone, like a hook or a cron job that
  # starts wt: nothing of the test process (locale, HOME, PATH, Bundler) reaches it. A nil value in
  # +env+ removes the variable. +input+ goes to stdin. Returns [exit status, stdout, stderr].
  def run_clean(*command, dir:, env: {}, input: "")
    stdout, stderr, status = Open3.capture3(clean_env.merge(env), *command, stdin_data: input, chdir: dir,
      unsetenv_others: true)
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

  private

  # The directories of Ruby, Git and Unison: no other program of the user is found. A binary needs no Ruby.
  def clean_path
    dirs = [*(RbConfig.ruby unless Native::BINARY), *%w[git unison].filter_map { find_program(it) }].map { File.dirname(it) }
    dirs.uniq.join(File::PATH_SEPARATOR)
  end

  def wt_command(*args)
    native_started
    return [Native::BINARY, *args] if Native::BINARY

    [RbConfig.ruby, *COVERAGE_OPTIONS, "-I", File.join(ROOT, "lib"), File.join(ROOT, "exe", "wt"), *args]
  end

  # The first executable +program+ in the PATH of the test process, or nil.
  def find_program(program)
    ENV.fetch("PATH").split(File::PATH_SEPARATOR).map { File.join(it, program) }.find { File.executable?(it) }
  end
end
