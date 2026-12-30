# frozen_string_literal: true

module Wt
  # The Git hook post-checkout of wt (WT_PLAN.md, section 9): after `git worktree add` it runs
  # `wt attach` in the new worktree, and in every other case it exits at once without starting wt.
  #
  # Two files. The adapter, <state>/post-checkout, holds the logic and belongs to wt, which writes
  # it again when it changes. The hook runs it through LINE, the one line that also goes by hand into
  # a hook that wt does not own or into the folder of core.hooksPath (decisions of the user of
  # 2026-12-13): wt never writes there.
  module Hook
    NAME = "post-checkout"

    # How to get wt, as a gem or as a binary. The same text for both: a repository used with the two would
    # get another adapter at each `wt init` (decision of the user of 2026-12-30). The address is the last
    # word of a message, because a terminal takes a ";" after it as part of it.
    INSTALL = "to install wt, see https://ichelema.github.io/wt/#install"

    # Runs the adapter when it exists, with the arguments of the hook. An if ends with status 0 when
    # the adapter is missing, also as the last line of a hook and under `sh -e` (husky).
    LINE = 'if wt_adapter="$(git rev-parse --git-common-dir 2>/dev/null)/unison/post-checkout" && ' \
           '[ -f "$wt_adapter" ]; then sh "$wt_adapter" "$@"; fi'

    HOOK = <<~SH
      #!/bin/sh
      # wt: runs the post-checkout adapter of wt, written by 'wt init'.
      #{LINE}
    SH

    # Git 2.56.1 runs post-checkout after `git worktree add` in the new worktree, with the null object
    # id as $1, the flag 1 as $3 and without GIT_DIR. A checkout in an existing linked worktree sets
    # GIT_DIR; one in the main worktree does not, and after an orphan branch it passes the null object
    # id too, so its Git directory, the common one, tells it apart (section 14, E37 and E38).
    ADAPTER = <<~SH
      #!/bin/sh
      # wt: post-checkout adapter, written by 'wt init' (WT_PLAN.md, section 9). wt init writes it
      # again when it changes. It always exits with 0: git worktree add would exit with its status
      # after it created the worktree (section 14, E37).
      [ "$3" = 1 ] || exit 0
      [ -z "${GIT_DIR+set}" ] || exit 0
      case $1 in '' | *[!0]*) exit 0 ;; esac
      git_dir=$(git rev-parse --absolute-git-dir 2>/dev/null) || exit 0
      common_dir=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || exit 0
      [ "$git_dir" != "$common_dir" ] || exit 0
      # A worktree with a pair is not a new one: the hook never takes a pair out of recovery.
      [ ! -e "$git_dir/wt-pair-id" ] || exit 0
      [ -f "$common_dir/unison/config.yml" ] || exit 0
      if ! command -v wt >/dev/null 2>&1; then
        echo "wt: post-checkout: wt is not in the PATH: the new worktree gets the shared files at the next 'wt sync --all'; #{INSTALL}" >&2
        exit 0
      fi
      wt attach </dev/null >&2
      status=$?
      [ "$status" -eq 0 ] || echo "wt: post-checkout: 'wt attach' exited with $status: run 'wt status' in the new worktree" >&2
      exit 0
    SH

    # +state+ is :installed (written now), :present (the hook runs LINE), :hooks_path (core.hooksPath
    # is set) or :foreign (a hook or a hooks folder that wt does not own). +file+ is the hook file
    # that Git runs. For the last two +action+ says what to do by hand, and +line+ is the line to add
    # when there is one.
    Result = Data.define(:state, :file, :action, :line) do
      def initialize(state:, file:, action: nil, line: nil) = super
    end

    # The hook file that Git runs. +hooks_path+ says that core.hooksPath is set; +owned+ that the
    # file is in <git-common-dir>/hooks and the folder is not a symbolic link (a folder that may be
    # tracked or shared): only there wt writes (decisions of the user of 2026-12-13).
    Target = Data.define(:file, :hooks_path, :owned)

    # Writes the adapter, then the hook when Git reads hooks from <git-common-dir>/hooks and there is
    # none, or the one there is the hook of wt without its mode. Called under the lock.
    def self.install(repository)
      write(adapter_path(repository), ADAPTER, 0o600) unless adapter_current?(repository)
      target = target(repository)
      file = target.file
      if own_hook?(target)
        return Result.new(state: :present, file:) if File.executable?(file)

        File.chmod(0o755, file)
        return Result.new(state: :installed, file:)
      end
      return Result.new(state: :present, file:) if runs_line?(file) && File.executable?(file)

      unless writes_hook?(target)
        action, line = action(target)
        return Result.new(state: target.hooks_path ? :hooks_path : :foreign, file:, action:, line:)
      end

      Portable.mkdir_p(File.dirname(file))
      write(file, HOOK, 0o755)
      Result.new(state: :installed, file:)
    end

    # nil when the hook of wt can run, otherwise what to do. Git runs only an executable hook; a LINE
    # after an exec, or commented out, is not seen (a known limit).
    def self.problem(repository)
      return "#{adapter_path(repository)} is missing or old: run 'wt init'" unless adapter_current?(repository)

      target = target(repository)
      return if runs_line?(target.file) && File.executable?(target.file)

      action(target).compact.join(" ")
    end

    # What makes the hook file run the adapter, as [text, line to add or nil]: the same answer for
    # wt init, which does it only where it writes, and for wt doctor.
    def self.action(target)
      file = target.file
      if writes_hook?(target) then ["#{file} is missing: run 'wt init'", nil]
      elsif own_hook?(target) then ["#{file} is not executable: run 'wt init'", nil]
      elsif runs_line?(file) then ["make #{file} executable", nil]
      else ["add this line to #{file}#{" and make it executable" unless File.executable?(file)}:", LINE]
      end
    end

    def self.writes_hook?(target) = target.owned && !exists?(target.file)

    # The hook that wt wrote: wt may set its mode again.
    def self.own_hook?(target)
      return false unless target.owned && !File.symlink?(target.file)

      File.read(target.file) == HOOK
    rescue SystemCallError
      false
    end

    def self.adapter_path(repository) = File.join(repository.state_dir, NAME)

    # Git reads core.hooksPath, and resolves a relative value, in the worktree where the command runs
    # (section 14, E39): so does wt. Another worktree with its own core.hooksPath (git config
    # --worktree) is not seen from here (decision of the user of 2026-12-13).
    def self.target(repository)
      dir = hooks_path(repository)
      file = File.join(dir ? File.expand_path(dir, repository.toplevel) : File.join(repository.git_common_dir, "hooks"), NAME)
      Target.new(file:, hooks_path: !dir.nil?, owned: !dir && !File.symlink?(File.dirname(file)))
    end

    def self.hook_file(repository) = target(repository).file

    # The value of core.hooksPath, with "~" expanded by Git, or nil when it is not set.
    def self.hooks_path(repository)
      result = repository.git("config", "--type=path", "--get", "core.hooksPath", chdir: repository.toplevel)
      return result.stdout.delete_suffix("\n") if result.success?
      # Exit status 1: the key is not set.
      return if result.status == 1

      raise Error, result.failure("cannot read core.hooksPath")
    end

    def self.adapter_current?(repository)
      File.read(adapter_path(repository)) == ADAPTER
    rescue Errno::ENOENT
      false
    end

    def self.runs_line?(file)
      File.read(file).include?(LINE)
    rescue SystemCallError
      false
    end

    def self.exists?(file) = File.exist?(file) || File.symlink?(file)

    # Writes +content+ with +mode+ through <path>.tmp: the rename makes the file appear complete or
    # not at all, and the mode is set again on a temporary file left by an earlier attempt. Init
    # writes config.yml with it too.
    def self.write(path, content, mode)
      temporary = "#{path}.tmp"
      File.write(temporary, content, perm: mode)
      File.chmod(mode, temporary)
      File.rename(temporary, path)
    end

    private_class_method :action, :writes_hook?, :own_hook?, :target, :hooks_path, :adapter_current?, :runs_line?, :exists?
  end
end
