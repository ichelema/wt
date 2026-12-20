# frozen_string_literal: true

require "test_helper"
require "open3"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"

class InitTest < Minitest::Test
  include GitSandbox
  include WtCommand

  DEFAULT_PATHS = "Shared paths: CLAUDE.md, handoff.md, memory\n"
  STATE = %w[config.yml conflicts pairs post-checkout state sync.lock].freeze
  DEFAULT_PATTERNS = %w[/CLAUDE.md /handoff.md /memory].freeze

  def setup
    @main = create_repo
    @state = File.join(@main, ".git", "unison")
    @hook = File.join(@main, ".git", "hooks", "post-checkout")
    @config = File.join(@state, "config.yml")
    @exclude = File.join(@main, ".git", "info", "exclude")
    @holders = []
  end

  def teardown
    @holders.each do |pid|
      Process.kill("KILL", pid)
      Process.wait(pid)
    rescue Errno::ESRCH, Errno::ECHILD
      # already gone
    end
    super
  end

  def test_t01_repeated_init_from_the_main_and_a_linked_worktree_keeps_one_state
    linked = add_worktree(@main, File.join(sandbox, "linked"), "--detach")
    subdirectory = File.join(linked, "sub")
    Dir.mkdir(subdirectory)

    assert_equal [0, "Initialized wt in #{@state}\n#{DEFAULT_PATHS}Installed the post-checkout hook: #{@hook}\n", ""],
      wt("init", dir: @main)
    assert_equal STATE, Dir.children(@state).sort
    assert_equal Wt::Config.default, Wt::Config.load(@config)
    assert_equal [0o700, 0o700, 0o700, 0o700], mode(@state, "pairs", "conflicts", "state")
    assert_equal [0o600, 0o600], mode(@config, File.join(@state, "sync.lock"))

    File.write(@config, "version: 1\npaths:\n  - notes.md\nlock_timeout_seconds: 7\n")
    removed = "Removed from #{@exclude}: /CLAUDE.md, /handoff.md, /memory. Git shows these paths again\n"
    again = "wt is already initialized in #{@state}\nShared paths: notes.md\n"
    hook = "The post-checkout hook runs wt: #{@hook}\n"

    assert_equal [0, again + removed + hook, ""], wt("init", dir: subdirectory)
    inode = File.stat(@exclude).ino
    assert_equal [0, again + hook, ""], wt("init", dir: @main)
    assert_equal inode, File.stat(@exclude).ino
    assert File.read(@exclude).end_with?(block("/notes.md"))
    assert_equal "version: 1\npaths:\n  - notes.md\nlock_timeout_seconds: 7\n", File.read(@config)
    assert_equal STATE, Dir.children(@state).sort
    assert_equal %w[.git sub], Dir.children(linked).sort
    assert_empty Dir.children(subdirectory)
    refute_includes Dir.children(git(linked, "rev-parse", "--absolute-git-dir").chomp), "unison"
  end

  # Someone creates the directory by hand, or an earlier attempt leaves a temporary file behind.
  def test_state_is_private_also_when_the_directory_and_a_temporary_file_exist_already
    [@state, File.join(@state, "pairs")].each do |dir|
      Dir.mkdir(dir)
      File.chmod(0o755, dir)
    end
    File.write("#{@config}.tmp", "junk")
    File.chmod(0o644, "#{@config}.tmp")

    assert_equal 0, wt("init", dir: @main).first
    assert_equal [0o700, 0o700, 0o700, 0o700, 0o600], mode(@state, "pairs", "conflicts", "state", @config)
    assert_equal Wt::Config.default, Wt::Config.load(@config)
    refute_path_exists "#{@config}.tmp"
  end

  def test_init_keeps_only_the_outer_path_of_two_overlapping_paths
    FileUtils.mkdir_p(@state)
    File.write(@config, "version: 1\npaths:\n  - memory/sub\n  - memory\n")

    assert_equal [0, "wt is already initialized in #{@state}\nShared paths: memory\nInstalled the post-checkout hook: #{@hook}\n", ""],
      wt("init", dir: @main)
    assert File.read(@exclude).end_with?(block("/memory"))
    assert_includes wt("doctor", dir: @main)[1], "ok       config: shared paths: memory\n"
  end

  def test_init_rejects_a_traversal_below_another_shared_path
    FileUtils.mkdir_p(@state)
    File.write(@config, "version: 1\npaths:\n  - memory\n  - memory/../src\n")

    assert_equal [20, "", "wt: invalid paths in the allowlist:\n  memory/../src: has a '..' segment\n"],
      wt("init", dir: @main)
  end

  def test_init_adds_the_shared_paths_to_info_exclude_once_and_keeps_the_other_lines
    linked = add_worktree(@main, File.join(sandbox, "linked"), "--detach")
    File.write(@exclude, "# mine\n*.log\n")
    [@main, linked].each do |dir|
      write_file(dir, "CLAUDE.md")
      write_file(dir, "handoff.md")
      write_file(dir, "memory/notes.md")
      write_file(dir, "src/memory/code.rb")
    end

    2.times { assert_equal 0, wt("init", dir: @main).first }

    assert_equal "# mine\n*.log\n#{block(*DEFAULT_PATTERNS)}", File.read(@exclude)
    # Only the root paths are hidden, in every worktree; no .gitignore appears.
    [@main, linked].each do |dir|
      assert_equal "?? src/memory/code.rb\n", git(dir, "status", "--porcelain", "--untracked-files=all")
    end
  end

  # ICH-703: the line of a path taken out of config.yml leaves the block; a line of the user equal to
  # it, outside the block, stays. Git shows the path again, so `wt doctor` names `wt init` until then.
  def test_init_removes_the_line_of_a_path_taken_out_of_the_configuration
    linked = add_worktree(@main, File.join(sandbox, "linked"), "--detach")
    wt("init", dir: @main)
    write_file(linked, "memory/notes.md")
    File.write(@config, "version: 1\npaths:\n  - CLAUDE.md\n  - handoff.md\n")
    File.write(@exclude, "/handoff.md\n", mode: "a")

    code, out, = wt("doctor", dir: @main)

    assert_equal 20, code
    assert_includes out, "failed   exclude: #{@exclude} has lines that wt init removes: /memory: run 'wt init'\n"

    _, out, = wt("init", dir: @main)

    assert_includes out, "Removed from #{@exclude}: /memory. Git shows these paths again\n"
    assert File.read(@exclude).end_with?("#{block("/CLAUDE.md", "/handoff.md")}/handoff.md\n")
    assert_equal "?? memory/notes.md\n", git(linked, "status", "--porcelain", "--untracked-files=all")
    assert_includes wt("doctor", dir: @main)[1], "ok       exclude: #{@exclude}\n"

    # The line of the user keeps handoff.md hidden: wt init does not say that Git shows it again.
    File.write(@config, "version: 1\npaths:\n  - CLAUDE.md\n")
    _, out, = wt("init", dir: @main)

    refute_includes out, "Removed"
    assert File.read(@exclude).end_with?("#{block("/CLAUDE.md")}/handoff.md\n")
  end

  # Another line that Git reads as the same exclusion keeps a path hidden: wt init asks Git, and names
  # only the paths that Git no longer ignores (decision of the user of 2026-12-20, E56).
  def test_init_says_that_git_shows_a_path_again_only_when_git_no_longer_ignores_it
    wt("init", dir: @main)
    File.write(@exclude, "memory\n/handoff.md \n", mode: "a")
    File.write(@config, "version: 1\npaths:\n  - notes.md\n")

    _, out, = wt("init", dir: @main)

    assert_includes out, "Removed from #{@exclude}: /CLAUDE.md. Git shows these paths again\n"

    # A leading ':' is pathspec magic for check-ignore: the name stays a name.
    File.write(@config, "version: 1\npaths:\n  - ':x.md'\n")
    wt("init", dir: @main)
    File.write(@config, "version: 1\npaths:\n  - notes.md\n")

    assert_includes wt("init", dir: @main)[1], "Removed from #{@exclude}: /:x.md. Git shows these paths again\n"
  end

  # An info/exclude written by an earlier wt has the lines without the block: the lines of the current
  # paths and of the default paths move into the block, once (decisions of the user of 2026-12-20).
  def test_init_adopts_the_lines_that_an_earlier_wt_wrote_without_the_block
    FileUtils.mkdir_p(@state)
    File.write(@config, "version: 1\npaths:\n  - CLAUDE.md\n  - notes.md\n")
    File.write(@exclude, "# mine\n/CLAUDE.md\n*.log\n/handoff.md\n/memory\n/notes.md\n!keep.log")

    code, out, = wt("doctor", dir: @main)

    assert_equal 20, code
    assert_includes out, "failed   exclude: #{@exclude} has lines that wt init removes: /handoff.md, /memory: run 'wt init'\n"

    _, out, = wt("init", dir: @main)

    assert_includes out, "Removed from #{@exclude}: /handoff.md, /memory. Git shows these paths again\n"
    assert_equal "# mine\n*.log\n!keep.log\n#{block("/CLAUDE.md", "/notes.md")}", File.read(@exclude)

    # The block is there now: a line that the user adds later stays outside, as the user's.
    File.write(@exclude, "/memory\n", mode: "a")
    File.write(@config, "version: 1\npaths:\n  - CLAUDE.md\n  - notes.md\n  - memory\n")
    wt("init", dir: @main)

    assert_equal "# mine\n*.log\n!keep.log\n#{block("/CLAUDE.md", "/notes.md")}/memory\n", File.read(@exclude)
  end

  def test_init_with_markers_it_cannot_read_stops_before_the_first_write
    File.write(@exclude, "/build\n# BEGIN wt-sync: lines rewritten by wt init\n/memory\n")
    exclude = File.read(@exclude)

    code, out, err = wt("init", dir: @main)

    assert_equal [20, ""], [code, out]
    assert_equal "wt: #{@exclude}: the lines of wt are not between one '# BEGIN wt-sync: lines rewritten by " \
                 "wt init' line and one '# END wt-sync' line: fix the file by hand\n", err
    assert_equal exclude, File.read(@exclude)
    refute_path_exists @state
    refute_path_exists @hook
  end

  def test_init_stops_before_writing_when_git_tracks_a_shared_path
    commit_file(@main, "CLAUDE.md")
    exclude = File.read(@exclude)

    code, out, err = wt("init", dir: @main)

    assert_equal [20, ""], [code, out]
    assert_equal "wt: invalid paths in the allowlist:\n  CLAUDE.md: is tracked by Git\n", err
    refute_path_exists @state
    assert_equal exclude, File.read(@exclude)
  end

  def test_init_rejects_an_invalid_existing_configuration_and_leaves_it_unchanged
    wt("init", dir: @main)
    exclude = File.read(@exclude)
    File.write(@config, "version: 1\npaths:\n  - .git/hooks\n")

    code, out, err = wt("init", dir: @main)

    assert_equal [20, ""], [code, out]
    assert_includes err, ".git/hooks: has a '.git' segment"
    assert_equal "version: 1\npaths:\n  - .git/hooks\n", File.read(@config)
    assert_equal exclude, File.read(@exclude)
  end

  def test_init_outside_a_git_repository_and_in_a_bare_repository_fails_with_20
    bare = File.join(sandbox, "bare.git")
    git(sandbox, "init", "-q", "--bare", bare)

    code, out, err = wt("init", dir: sandbox)

    assert_equal [20, ""], [code, out]
    assert_match(/\Awt: not a Git repository: #{Regexp.escape(sandbox)} \(fatal: .+\)\n\z/, err)
    assert_equal [20, "", "wt: bare Git repositories are not supported: #{bare}\n"], wt("init", dir: bare)
    refute_path_exists File.join(bare, "unison")
  end

  # A hook or a cron job can start wt without a UTF-8 locale, like WtCommand does: file names are
  # still UTF-8 bytes.
  def test_init_and_doctor_work_with_non_ascii_paths_without_a_utf8_locale
    main = create_repo("repo ünï")
    linked = add_worktree(main, File.join(sandbox, "wörk tree"), "--detach")
    FileUtils.rm_rf(add_worktree(main, File.join(main, "trees/göne"), "--detach"))
    state = File.join(main, ".git", "unison")

    hook = File.join(main, ".git", "hooks", "post-checkout")

    assert_equal [0, "Initialized wt in #{state}\n#{DEFAULT_PATHS}Installed the post-checkout hook: #{hook}\n", ""],
      wt("init", dir: linked)

    File.write(File.join(state, "config.yml"), "version: 1\npaths:\n  - nötes.md\n  - trees\n")

    assert_equal [20, "", "wt: invalid paths in the allowlist:\n  trees: contains the worktree trees/göne\n"],
      wt("init", dir: main)

    File.write(File.join(state, "config.yml"), "version: 1\npaths:\n  - nötes.md\n")

    exclude = File.join(main, ".git", "info", "exclude")
    assert_equal [0, "wt is already initialized in #{state}\nShared paths: nötes.md\n" \
                     "Removed from #{exclude}: /CLAUDE.md, /handoff.md, /memory. Git shows these paths again\n" \
                     "The post-checkout hook runs wt: #{hook}\n", ""],
      wt("init", dir: main)
    assert File.read(exclude).end_with?(block("/nötes.md"))

    File.write(File.join(state, "config.yml"), "version: 1\npaths:\n  - ötro.md\n")

    assert_includes wt("init", dir: linked)[1], "Removed from #{exclude}: /nötes.md. Git shows these paths again\n"
    assert File.read(exclude).end_with?(block("/ötro.md"))
    File.write(File.join(state, "config.yml"), "version: 1\npaths:\n  - nötes.md\n")
    wt("init", dir: main)

    code, out, err = wt("doctor", dir: linked)

    assert_equal [0, ""], [code, err]
    assert_includes out, "ok       repository: main worktree #{main}, Git directory #{File.join(main, ".git")}\n"
    assert_includes out, "ok       config: shared paths: nötes.md\n"
  end

  def test_init_fails_with_20_when_unison_or_git_is_not_in_the_path
    only_git = path_with_only(Dir.mktmpdir("bin", sandbox), "git")
    empty = Dir.mktmpdir("empty", sandbox)

    assert_equal [20, "", "wt: unison: command not found\n"], wt("init", dir: @main, env: {"PATH" => only_git})
    assert_equal [20, "", "wt: git: command not found\n"], wt("init", dir: @main, env: {"PATH" => empty})
    refute_path_exists @state
  end

  def test_init_exits_with_11_without_writing_when_another_process_holds_the_lock
    wt("init", dir: @main)
    File.write(@config, "version: 1\npaths:\n  - notes.md\nlock_timeout_seconds: 0.2\n")
    exclude = File.read(@exclude)
    holder = hold_lock(60)

    code, out, err = wt("init", dir: @main)

    assert_equal [11, ""], [code, out]
    assert_match(/\Awt: another wt process holds the lock #{Regexp.escape(@state)}/, err)
    assert_equal exclude, File.read(@exclude)

    Process.kill("TERM", holder)
    Process.wait(holder)

    assert_equal 0, wt("init", dir: @main).first
    assert_equal exclude.sub(block(*DEFAULT_PATTERNS), block("/notes.md")), File.read(@exclude)
  end

  def test_init_waits_for_the_lock_of_another_process
    wt("init", dir: @main)
    hold_lock(1)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    assert_equal 0, wt("init", dir: @main).first
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :>=, 0.5
  end

  # ICH-704: a worktree created inside a shared path while wt init waits for the lock is seen by the
  # check under the lock, which reads the list of worktrees again.
  def test_a_worktree_created_while_init_waits_for_the_lock_is_rejected
    exclude = File.read(@exclude)
    FileUtils.mkdir_p(@state)
    lock = File.join(@state, "sync.lock")

    File.open(lock, File::RDWR | File::CREAT) do |file|
      file.flock(File::LOCK_EX)
      stdin, stdout, stderr, process = Open3.popen3(clean_env, *wt_command("init"), chdir: @main,
        unsetenv_others: true)
      stdin.close
      wait_until { open_by?(process.pid, lock) }
      add_worktree(@main, File.join(@main, "memory", "w1"), "--detach")
      assert process.alive?, "wt init did not wait for the lock"
      file.flock(File::LOCK_UN)

      assert_equal [20, ""], [process.value.exitstatus, stdout.read]
      assert_match(/memory: contains the worktree memory\/w1/, stderr.read)
    end

    assert_equal exclude, File.read(@exclude)
    assert_equal ["sync.lock"], Dir.children(@state)
  end

  private

  def block(*patterns) = ["# BEGIN wt-sync: lines rewritten by wt init", *patterns, "# END wt-sync"].map { "#{it}\n" }.join

  def wait_until(seconds = 20)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
    until yield
      flunk "timed out" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.01
    end
  end

  def mode(*paths)
    paths.map { File.stat(File.expand_path(it, @state)).mode & 0o777 }
  end

  # Another process that takes sync.lock with flock and keeps it for +seconds+.
  def hold_lock(seconds)
    reader, writer = IO.pipe
    script = "file = File.open(ARGV[0]); file.flock(File::LOCK_EX); puts 'locked'; $stdout.flush; sleep ARGV[1].to_f"
    pid = spawn(RbConfig.ruby, "-e", script, File.join(@state, "sync.lock"), seconds.to_s, out: writer)
    writer.close
    @holders << pid

    assert_equal "locked\n", reader.gets
    reader.close
    pid
  end
end
