# frozen_string_literal: true

require "test_helper"
require "json"
require "shellwords"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"

# The hook post-checkout that `wt init` installs (WT_PLAN.md, section 9): Git runs it with the real
# hook, the real adapter and a `wt` in the PATH, in the clean environment of WtCommand.
class PostCheckoutTest < Minitest::Test
  include GitSandbox
  include WtCommand

  LINE = Wt::Hook::LINE

  def setup
    @main = create_repo("repo")
    @state = File.join(@main, ".git", "unison")
    @hook = File.join(@main, ".git", "hooks", "post-checkout")
    @log = File.join(sandbox, "wt.log")
    # Every start of wt leaves a line in the log: the directory and the arguments.
    logged = "printf '%s %s\\n' \"$PWD\" \"$*\" >> #{Shellwords.escape(@log)}\nexec #{Shellwords.join(wt_command)} \"$@\""
    @env = {"PATH" => with_wt("bin", logged)}
  end

  def teardown
    assert_empty Dir.children(home), "a command wrote in HOME"
  ensure
    super
  end

  # A PATH that starts with a folder of the sandbox, +name+, whose `wt` runs +body+.
  def with_wt(name, body)
    bin = FileUtils.mkdir_p(File.join(sandbox, name)).first
    File.write(File.join(bin, "wt"), "#!/bin/sh\n#{body}\n", perm: 0o755)
    [bin, clean_env.fetch("PATH")].join(File::PATH_SEPARATOR)
  end

  # Git with the hooks of the repository, in the clean environment.
  def git_hook(dir, *args, env: {}) = run_clean("git", *args, dir:, env: @env.merge(env))

  # `git worktree add` from +dir+, with the hooks.
  def add(path, *options, dir: @main, env: {}) = git_hook(dir, "worktree", "add", "-q", *options, path, env:)

  def init(dir = @main)
    code, out, err = wt("init", dir:)

    assert_equal [0, ""], [code, err], out
    out
  end

  def log = File.exist?(@log) ? File.binread(@log) : "".b

  def registry
    path = File.join(@state, "state", "pairs.json")
    File.exist?(path) ? JSON.parse(File.read(path))["pairs"] : []
  end

  def marker(tree) = File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id")

  def pair_id(tree) = File.exist?(marker(tree)) ? File.read(marker(tree)).chomp : nil

  def listed?(tree) = git(@main, "worktree", "list", "--porcelain", "-z").b.split("\0".b).include?("worktree #{tree}".b)

  # The pair that the hook registered for +tree+, synchronized: its marker, its entry with saved
  # archives, and the file of the hub.
  def assert_pair(tree)
    id = pair_id(tree)
    entry = registry.find { it["id"] == id }

    assert id, "no marker in #{tree}"
    assert_equal [tree].pack("m0"), entry&.fetch("worktree")
    refute_empty entry["archives"], "no archives for #{tree}"
    assert_equal "a\n", File.read(File.join(tree, "memory/a.md"))
    id
  end

  def refute_pair(tree)
    refute_path_exists marker(tree)
    refute_includes registry.map { it["worktree"] }, [tree].pack("m0")
  end

  # T27
  def test_t27_git_worktree_add_attaches_the_new_worktree
    init
    write_file(@main, "memory/a.md", "a\n")
    write_file(@main, "CLAUDE.md", "rules\n")
    first = File.join(sandbox, "first")
    second = File.join(sandbox, "second")

    code, out, err = add(first, "-b", "feat")

    assert_equal [0, ""], [code, out]
    assert_equal ["[REGISTERED] #{first}: new pair #{pair_id(first)}", "[OK] #{first}: synchronization complete"],
      err.lines(chomp: true)
    assert_equal [0, ""], add(second, "--detach").first(2)
    [first, second].each do |tree|
      assert_pair(tree)
      assert_equal "rules\n", File.read(File.join(tree, "CLAUDE.md"))
    end
    expected = "#{first} attach\n#{second} attach\n"

    assert_equal expected, log
    assert_equal [0, "", ""], git_hook(@main, "switch", "-q", "-c", "other")
    assert_equal expected, log
  end

  # The adapter exits at once without starting wt: a checkout that is not the first one of a new
  # linked worktree, an existing linked worktree (GIT_DIR), the main worktree after an orphan branch
  # (its Git directory is the common one); Git does not run the hook for --no-checkout and --orphan.
  def test_the_hook_does_not_start_wt_outside_a_new_linked_worktree
    commit_file(@main, "src/app.rb", "v1\n")
    init
    write_file(@main, "memory/a.md", "a\n")
    tree = add_worktree(@main, File.join(sandbox, "tree"), "-b", "tree")
    write_file(@main, "src/app.rb", "changed\n")
    steps = [[@main, %w[switch -q -c other]], [@main, %w[switch -q main]], [tree, %w[switch -q -c tree2]],
      [@main, %w[checkout -q -- src/app.rb]], [@main, %w[checkout -q --orphan orphan-main]], [@main, %w[switch -q main]],
      [tree, %w[checkout -q --orphan orphan-tree]], [tree, %w[switch -q --detach main]],
      [@main, ["worktree", "add", "-q", "--no-checkout", "--detach", File.join(sandbox, "no-checkout")]],
      [@main, ["worktree", "add", "-q", "--orphan", "-b", "orphan", File.join(sandbox, "orphan")]]]

    steps.each do |dir, args|
      code, out, err = git_hook(dir, *args)

      assert_equal [0, ""], [code, out], "git #{args.join(" ")}: #{err}"
      refute_includes err, "wt:", "git #{args.join(" ")}"
      assert_empty log, "git #{args.join(" ")}"
    end
    assert_equal "v1\n", File.read(File.join(@main, "src/app.rb"))
    assert_empty registry
  end

  # The hook never takes a pair out of recovery: only `wt attach` does (decision of the user of
  # 2026-12-13), also after an orphan branch, whose next checkout passes the null object id.
  def test_the_hook_leaves_a_pair_in_recovery_as_it_is
    init
    write_file(@main, "memory/a.md", "a\n")
    tree = File.join(sandbox, "tree")
    add(tree, "--detach")
    id = assert_pair(tree)
    dir = File.join(@state, "pairs", id)
    Dir.children(dir).grep(/\Aar\h{32}\z/).each { File.delete(File.join(dir, it)) }

    assert_equal [0, "", ""], git_hook(tree, "checkout", "-q", "--orphan", "o")
    assert_equal [0, "", ""], git_hook(tree, "switch", "-q", "--detach", "main")
    assert_equal [[id], id], [registry.map { it["id"] }, pair_id(tree)]
    assert_equal 20, wt("sync", dir: tree).first
    assert_equal "#{tree} attach\n", log

    # The same signals as git worktree add (null object id, flag 1, no GIT_DIR) in a worktree that
    # has a pair: the marker stops the adapter before wt, so the hook never ends a recovery.
    head = git(tree, "rev-parse", "HEAD").chomp

    assert_equal [0, "", ""], run_clean("sh", @hook, "0" * head.size, head, "1", dir: tree, env: @env)
    assert_equal [[id], id], [registry.map { it["id"] }, pair_id(tree)]
    assert_equal "#{tree} attach\n", log
  end

  # D14: a worktree with a file of its own gets its pair from `wt attach` alone. The hook does not
  # run for `git worktree add --orphan`, nor for the checkout in it that comes later.
  def test_an_orphan_worktree_with_its_own_file_stays_without_a_pair
    init
    write_file(@main, "memory/a.md", "a\n")
    tree = File.join(sandbox, "tree")

    assert_equal [0, "", ""], add(tree, "--orphan", "-b", "orphan")
    write_file(tree, "memory/own.md", "own\n")

    assert_equal [0, "", ""], git_hook(tree, "switch", "-q", "--detach", "main")
    refute_pair(tree)
    refute_path_exists File.join(@main, "memory/own.md")
    assert_empty log
  end

  # A `wt attach` that fails leaves the worktree that Git created, and `git worktree add` exits with
  # 0: the next `wt sync --all` or `wt status` shows the worktree.
  def test_a_failed_attach_keeps_the_worktree_and_git_exits_with_0
    init
    write_file(@main, "memory/a.md", "a\n")
    helper = add_worktree(@main, File.join(sandbox, "helper"), "-b", "tracked")
    write_file(helper, "memory/x.md", "x\n")
    git(helper, "add", "-f", "--", "memory/x.md")
    git(helper, "commit", "-q", "-m", "track a shared path")
    git(@main, "worktree", "remove", "--force", helper)
    tree = File.join(sandbox, "tracked")

    code, out, err = git_hook(@main, "worktree", "add", "-q", tree, "tracked")

    assert_equal [0, ""], [code, out]
    assert_includes err, "wt: post-checkout: 'wt attach' exited with 20: run 'wt status' in the new worktree\n"
    assert listed?(tree)
    refute_pair(tree)
    code, _, err = wt("status", dir: @main)

    assert_equal 20, code
    assert_includes err, "memory: contains files tracked by Git in #{tree}"
  end

  def test_a_held_lock_makes_attach_exit_with_11_and_sync_all_registers_the_worktree_later
    init
    File.write(File.join(@state, "config.yml"), "version: 1\npaths: [CLAUDE.md, handoff.md, memory]\nlock_timeout_seconds: 0\n")
    write_file(@main, "memory/a.md", "a\n")
    tree = File.join(sandbox, "tree")

    File.open(File.join(@state, "sync.lock"), File::RDWR | File::CREAT, 0o600) do |lock|
      assert lock.flock(File::LOCK_EX | File::LOCK_NB)
      code, out, err = add(tree, "--detach")

      assert_equal [0, ""], [code, out]
      assert_includes err, "wt: post-checkout: 'wt attach' exited with 11: run 'wt status' in the new worktree\n"
    end
    assert listed?(tree)
    refute_pair(tree)
    code, out, = wt("sync", "--all", dir: @main)

    assert_equal 0, code, out
    assert_includes out, "[REGISTERED] #{tree}: new pair "
    assert_pair(tree)
  end

  # A PATH with git and sh alone: the folder of Ruby may hold a wt installed by the user.
  def test_without_wt_in_the_path_the_hook_names_the_gem_and_git_exits_with_0
    init
    write_file(@main, "memory/a.md", "a\n")
    tree = File.join(sandbox, "tree")
    path = path_with_only(Dir.mktmpdir("bin", sandbox), "git", "sh")

    code, out, err = add(tree, "--detach", env: {"PATH" => path})

    assert_equal [0, ""], [code, out]
    assert_equal "wt: post-checkout: wt is not in the PATH: install the wt-sync gem from the source folder of wt " \
                 "(see its README.md); the new worktree gets the shared files at the next 'wt sync --all'\n", err
    refute_includes err, "gem install"
    assert listed?(tree)
    refute_pair(tree)
    code, out, = wt("sync", "--all", dir: @main)

    assert_equal 0, code, out
    assert_pair(tree)
  end

  def test_a_wt_stopped_by_a_signal_is_reported_and_git_exits_with_0
    init
    tree = File.join(sandbox, "tree")

    code, out, err = add(tree, "--detach", env: {"PATH" => with_wt("interrupted", "exit 130")})

    assert_equal [0, "", "wt: post-checkout: 'wt attach' exited with 130: run 'wt status' in the new worktree\n"],
      [code, out, err]
    assert listed?(tree)
  end

  # The hook and the adapter copied by hand, where wt init never ran: the adapter stops before wt.
  def test_the_hook_does_nothing_in_a_repository_without_wt_init
    FileUtils.mkdir_p(File.dirname(@hook))
    File.write(@hook, Wt::Hook::HOOK, perm: 0o755)
    Dir.mkdir(@state)
    File.write(File.join(@state, "post-checkout"), Wt::Hook::ADAPTER, perm: 0o600)
    tree = File.join(sandbox, "tree")

    assert_equal [0, "", ""], add(tree, "--detach")
    assert listed?(tree)
    assert_empty log
    assert_equal ["post-checkout"], Dir.children(@state)
  end

  # The line as the last one of a hook of the user under `sh -e`, as husky runs it, without the
  # adapter: it ends with 0, and so does Git.
  def test_the_line_ends_with_0_at_the_end_of_a_hook_under_sh_e
    FileUtils.mkdir_p(File.dirname(@hook))
    File.write(@hook, "#!/bin/sh -e\necho user\n#{LINE}\n", perm: 0o755)

    assert_equal [0, "", "user\n"], add(File.join(sandbox, "tree"), "--detach")
    assert_equal [0, "", "user\n"], git_hook(@main, "switch", "-q", "-c", "other")
    assert_empty log
  end

  def test_init_installs_the_hook_and_the_adapter
    out = init

    assert_includes out, "Installed the post-checkout hook: #{@hook}\n"
    assert_equal [Wt::Hook::HOOK, 0o755], [File.read(@hook), File.stat(@hook).mode & 0o777]
    adapter = File.join(@state, "post-checkout")

    assert_equal [Wt::Hook::ADAPTER, 0o600], [File.read(adapter), File.stat(adapter).mode & 0o777]
  end

  # T01: the hook goes in the common Git directory, also from a linked worktree, and a second init
  # changes nothing. A missing hooks folder is created.
  def test_init_from_a_linked_worktree_installs_in_the_common_directory_once
    tree = add_worktree(@main, File.join(sandbox, "tree"), "--detach")
    hooks = File.dirname(@hook)
    FileUtils.rm_rf(hooks)

    assert_includes init(tree), "Installed the post-checkout hook: #{@hook}\n"
    assert_equal Wt::Hook::HOOK, File.read(@hook)
    refute_path_exists File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "hooks")
    before = [snapshot(hooks), snapshot(@state)]

    [@main, tree].each do |dir|
      assert_includes init(dir), "The post-checkout hook runs wt: #{@hook}\n"
      assert_equal before, [snapshot(hooks), snapshot(@state)], dir
    end
  end

  # A hook that wt does not own stays as it is: the line goes in by hand, and then the hook works.
  # +file+ is the hook that Git runs, +target+ the file that gets the line, +watched+ the folder
  # that wt init must leave as it is.
  def assert_foreign_hook(file, target, watched)
    write_file(@main, "memory/a.md", "a\n")
    before = snapshot(watched)

    assert_includes init, "#{file} is not the hook of wt: wt left it as it is. To attach new worktrees, add " \
                          "this line to #{file}:\n  #{LINE}\n"
    assert_equal before, snapshot(watched)
    code, out, = wt("doctor", dir: @main)

    assert_equal 0, code, out
    assert_includes out, "warning  hook: add this line to #{file}: #{LINE}\n"
    File.write(target, "#{LINE}\n", mode: "a")
    tree = File.join(sandbox, "tree")

    assert_equal 0, add(tree, "--detach").first
    assert_pair(tree)
    assert_includes wt("doctor", dir: @main)[1], "ok       hook: #{file}\n"
  end

  def test_a_hook_of_the_user_is_left_as_it_is
    FileUtils.mkdir_p(File.dirname(@hook))
    File.write(@hook, "#!/bin/sh\necho user\n", perm: 0o755)

    assert_foreign_hook(@hook, @hook, File.dirname(@hook))
  end

  def test_a_hook_that_is_a_symbolic_link_is_left_as_it_is
    target = write_file(sandbox, "user-hooks/post-checkout", "#!/bin/sh\necho user\n")
    File.chmod(0o755, target)
    FileUtils.mkdir_p(File.dirname(@hook))
    File.symlink(target, @hook)

    assert_foreign_hook(@hook, target, File.dirname(target))
    assert File.symlink?(@hook)
  end

  def test_a_hooks_folder_that_is_a_symbolic_link_is_left_as_it_is
    external = FileUtils.mkdir_p(File.join(sandbox, "external-hooks")).first
    target = write_file(external, "post-checkout", "#!/bin/sh\necho user\n")
    File.chmod(0o755, target)
    hooks = File.dirname(@hook)
    FileUtils.rm_rf(hooks)
    File.symlink(external, hooks)

    assert_foreign_hook(@hook, target, external)
  end

  # core.hooksPath: wt writes neither in that folder nor in .git/hooks, which Git does not read.
  def test_a_tracked_hooks_path_gets_the_line_by_hand
    commit_file(@main, ".husky/pre-commit", "echo husky\n")
    git(@main, "config", "core.hooksPath", ".husky")
    write_file(@main, "memory/a.md", "a\n")
    husky = File.join(@main, ".husky")
    file = File.join(husky, "post-checkout")
    before = [snapshot(husky), snapshot(File.dirname(@hook))]

    assert_includes init, "core.hooksPath is set: wt did not write a hook. To attach new worktrees, add this line " \
                          "to #{file} and make it executable:\n  #{LINE}\n"
    assert_equal before, [snapshot(husky), snapshot(File.dirname(@hook))]
    assert_equal "", git(@main, "status", "--porcelain")
    code, out, = wt("doctor", dir: @main)

    assert_equal 0, code, out
    assert_includes out, "warning  hook: add this line to #{file} and make it executable: #{LINE}\n"
    File.write(file, "#!/bin/sh\n#{LINE}\n", perm: 0o755)
    tree = File.join(sandbox, "tree")

    assert_equal 0, add(tree, "--detach").first
    assert_pair(tree)
  end

  # core.hooksPath of one worktree (extensions.worktreeConfig): Git reads it, and resolves a relative
  # value, in the worktree where the command runs; so do wt init and wt doctor (decision of the user
  # of 2026-12-13). From the main worktree the hook of the common directory stays the one Git runs.
  def test_a_hooks_path_of_one_worktree_is_read_where_wt_runs
    write_file(@main, "memory/a.md", "a\n")
    init
    tree = add_worktree(@main, File.join(sandbox, "tree"), "--detach")
    git(@main, "config", "extensions.worktreeConfig", "true")
    git(tree, "config", "--worktree", "core.hooksPath", ".hooks")
    file = File.join(tree, ".hooks", "post-checkout")

    assert_includes init(tree), "core.hooksPath is set: wt did not write a hook. To attach new worktrees, add this line " \
                                "to #{file} and make it executable:\n  #{LINE}\n"
    refute_path_exists File.dirname(file)
    code, out, = wt("doctor", dir: tree)

    assert_equal 0, code, out
    assert_includes out, "warning  hook: add this line to #{file} and make it executable: #{LINE}\n"
    assert_includes wt("doctor", dir: @main)[1], "ok       hook: #{@hook}\n"
    write_file(tree, ".hooks/post-checkout", "#!/bin/sh\n#{LINE}\n")
    File.chmod(0o755, file)
    other = File.join(sandbox, "other")

    assert_equal 0, add(other, "--detach", dir: tree).first
    assert_pair(other)
    assert_includes wt("doctor", dir: tree)[1], "ok       hook: #{file}\n"
  end

  def test_an_absolute_hooks_path_outside_the_repository_is_left_as_it_is
    global = FileUtils.mkdir_p(File.join(sandbox, "global-hooks")).first
    write_file(global, "pre-commit", "echo global\n")
    git(@main, "config", "core.hooksPath", global)
    before = snapshot(global)

    assert_includes init, "core.hooksPath is set: wt did not write a hook. To attach new worktrees, add this line " \
                          "to #{global}/post-checkout and make it executable:\n  #{LINE}\n"
    assert_equal before, snapshot(global)
  end

  # The state is written before the hook: a new wt init finishes the work.
  def test_a_hooks_folder_that_is_not_writable_stops_init_with_20
    hooks = File.dirname(@hook)
    FileUtils.mkdir_p(hooks)
    FileUtils.rm_f(@hook)
    File.chmod(0o555, hooks)
    code, out, err = wt("init", dir: @main)
    File.chmod(0o755, hooks)

    assert_equal [20, ""], [code, out]
    assert_match(/\Awt: cannot initialize wt: .*Permission denied.*\n\z/, err)
    assert_path_exists File.join(@state, "config.yml")
    refute_path_exists @hook
    assert_includes init, "Installed the post-checkout hook: #{@hook}\n"
  ensure
    File.chmod(0o755, hooks) if hooks && File.directory?(hooks)
  end

  def test_doctor_warns_about_a_hook_that_cannot_run
    init
    adapter = File.join(@state, "post-checkout")
    {-> { File.delete(@hook) } => "#{@hook} is missing: run 'wt init'",
     -> { File.write(adapter, "# changed\n", mode: "a") } => "#{adapter} is missing or old: run 'wt init'",
     -> { File.delete(adapter) } => "#{adapter} is missing or old: run 'wt init'"}.each do |change, warning|
      change.call
      code, out, = wt("doctor", dir: @main)

      assert_equal 0, code, out
      assert_includes out, "warning  hook: #{warning}\n"
      init

      assert_includes wt("doctor", dir: @main)[1], "ok       hook: #{@hook}\n"
    end
    # The hook of wt without its mode: wt init sets it again.
    File.chmod(0o644, @hook)

    assert_includes wt("doctor", dir: @main)[1], "warning  hook: #{@hook} is not executable: run 'wt init'\n"
    assert_includes init, "Installed the post-checkout hook: #{@hook}\n"
    assert_equal 0o755, File.stat(@hook).mode & 0o777
    assert_includes wt("doctor", dir: @main)[1], "ok       hook: #{@hook}\n"
  end

  # A hooks folder that is a symbolic link may be tracked or shared: wt writes nothing there, also
  # when it holds no post-checkout, and wt init and wt doctor ask for the same action.
  def test_a_hooks_folder_that_is_a_symbolic_link_without_the_hook_gets_the_line_by_hand
    external = FileUtils.mkdir_p(File.join(sandbox, "external-hooks")).first
    hooks = File.dirname(@hook)
    FileUtils.rm_rf(hooks)
    File.symlink(external, hooks)
    action = "add this line to #{@hook} and make it executable"

    2.times do
      assert_includes init, "#{@hook} is not the hook of wt: wt left it as it is. To attach new worktrees, #{action}:\n  #{LINE}\n"
      assert_empty Dir.children(external)
      assert_includes wt("doctor", dir: @main)[1], "warning  hook: #{action}: #{LINE}\n"
    end
  end

  # A hook of the user that holds the line but cannot run: wt init does not change its mode.
  def test_a_hook_of_the_user_with_the_line_but_not_executable_is_left_as_it_is
    FileUtils.mkdir_p(File.dirname(@hook))
    File.write(@hook, "#!/bin/sh\necho user\n#{LINE}\n", perm: 0o644)
    before = snapshot(File.dirname(@hook))

    assert_includes init, "#{@hook} is not the hook of wt: wt left it as it is. To attach new worktrees, make #{@hook} executable\n"
    assert_equal before, snapshot(File.dirname(@hook))
    assert_includes wt("doctor", dir: @main)[1], "warning  hook: make #{@hook} executable\n"
  end

  # Without a locale (clean_env), with names that are not ASCII or not UTF-8.
  def test_the_hook_attaches_worktrees_with_hostile_names
    init
    write_file(@main, "memory/a.md", "a\n")

    ["wörk ñ", "w\xFFrk"].each do |name|
      tree = File.join(sandbox, name)

      assert_equal [0, ""], add(tree, "--detach").first(2), name
      assert_pair(tree)
    end
  end

  # Git removes GIT_DIR and GIT_WORK_TREE from the environment of the hook of `git worktree add`.
  def test_an_inherited_git_dir_attaches_the_new_worktree
    init
    write_file(@main, "memory/a.md", "a\n")
    tree = File.join(sandbox, "tree")

    code, out, err = add(tree, "--detach", dir: sandbox, env: {"GIT_DIR" => File.join(@main, ".git")})

    assert_equal [0, ""], [code, out]
    assert_includes err, "[REGISTERED] #{tree}: new pair "
    assert_pair(tree)
  end

  def test_a_worktree_inside_another_worktree_gets_its_own_pair
    init
    write_file(@main, "memory/a.md", "a\n")
    outer = File.join(sandbox, "outer")
    inner = File.join(outer, "inner")
    add(outer, "--detach")
    id = assert_pair(outer)

    assert_equal [0, ""], add(inner, "--detach").first(2)
    refute_equal id, assert_pair(inner)
    assert_equal id, pair_id(outer)
  end

  # In a SHA-256 repository the null object id has 64 zeros.
  def test_the_hook_attaches_a_worktree_of_a_sha256_repository
    @main = File.join(sandbox, "sha256")
    @state = File.join(@main, ".git", "unison")
    git(sandbox, "init", "-q", "-b", "main", "--object-format=sha256", @main)
    git(@main, "config", "maintenance.auto", "false")
    git(@main, "commit", "-q", "--allow-empty", "-m", "initial commit")
    init
    write_file(@main, "memory/a.md", "a\n")
    tree = File.join(sandbox, "tree")

    assert_equal [0, ""], add(tree, "--detach").first(2)
    assert_pair(tree)
  end
end
