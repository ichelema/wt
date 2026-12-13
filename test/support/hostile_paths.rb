# frozen_string_literal: true

require_relative "git_sandbox"
require_relative "wt_command"

# Repositories in the shapes that hooks, agents and users give them, each with the directory where
# wt runs. Include it with GitSandbox and WtCommand.
module HostilePaths
  # +dir+ is where wt runs and +main+ the main worktree of its repository. +refusal+ is nil when wt
  # works there, otherwise a part of the reason why it exits with 20. +unison_refusal+ is the same
  # for the commands that run Unison only.
  Case = Data.define(:name, :main, :dir, :refusal, :unison_refusal) do
    def initialize(name:, main:, dir:, refusal:, unison_refusal: nil) = super
  end

  NAMES = %i[non_ascii not_utf8 space newline nested_worktree superproject submodule removed_cwd].freeze

  def hostile_case(name) = send(:"hostile_#{name}")

  # Runs wt where the case says, removing the directory first for removed_cwd.
  def wt_in(hostile, *args)
    return wt_in_a_removed_directory(hostile.dir, *args) if hostile.name == :removed_cwd

    wt(*args, dir: hostile.dir)
  end

  private

  def hostile_non_ascii
    main = create_repo("café ñ")
    Case.new(:non_ascii, main, add_worktree(main, File.join(sandbox, "wörk ñ"), "--detach"), nil)
  end

  # Linux file names are bytes: \xE9 is é in Latin-1 and not valid UTF-8.
  def hostile_not_utf8
    main = create_repo("caf\xE9")
    Case.new(:not_utf8, main, add_worktree(main, File.join(sandbox, "w\xE9rk"), "--detach"), nil)
  end

  # Spaces, one of them at the end of a name: Unison drops the white space at the end of a root (E23).
  def hostile_space
    main = create_repo("two words main")
    Case.new(:space, main, add_worktree(main, File.join(sandbox, "linked tree "), "--detach"), nil)
  end

  # Unison loses the archives of a root with a line break (E35): the commands that run it refuse.
  def hostile_newline
    main = create_repo("two words\nmain")
    Case.new(:newline, main, add_worktree(main, File.join(sandbox, "linked\ntree "), "--detach"), nil,
      "whose path contains a line break")
  end

  # A linked worktree created inside the directory of another linked worktree.
  def hostile_nested_worktree
    main = create_repo
    outer = add_worktree(main, File.join(sandbox, "outer"), "--detach")
    Case.new(:nested_worktree, main, add_worktree(main, File.join(outer, "inner"), "--detach"), nil)
  end

  def hostile_superproject
    main = superproject
    Case.new(:superproject, main, main, nil)
  end

  # Git lists the Git directory of a submodule, not the submodule, among its worktrees.
  def hostile_submodule
    main = superproject
    Case.new(:submodule, main, File.join(main, "sub"), "among the worktrees of its repository")
  end

  # The directory is removed after the shell enters it and before wt starts.
  def hostile_removed_cwd
    main = create_repo
    Case.new(:removed_cwd, main, File.join(main, "removed"), "No such file or directory")
  end

  def superproject
    main = create_repo("super")
    git(main, "-c", "protocol.file.allow=always", "submodule", "add", "-q", create_repo("library"), "sub")
    git(main, "commit", "-q", "-m", "add the submodule")
    main
  end
end
