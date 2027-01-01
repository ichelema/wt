# frozen_string_literal: true

require "test_helper"
require "json"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/conflict_entries"
require_relative "../support/hostile_paths"

# The versions of the shared files that every synchronization saves, `wt log <file>` and `wt compact`
# (ICH-809; WT_PLAN.md, sections 2, 3 and 7), with real Git worktrees and the real Unison.
class SavedVersionsTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include ConflictEntries
  include HostilePaths

  BACKTRACE = /\.rb:\d+:in /
  TIME = /\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ/
  HUB = "main worktree"
  LINES = (1..9).map { "l#{it}\n" }.freeze
  READERS = ["log memory/a.md", "compact", "compact --clear"].freeze

  def setup
    @main = create_repo("repo")
    assert_equal 0, wt("init", dir: @main).first
    @tree = add_worktree(@main, File.join(sandbox, "tree"), "--detach")
    @state = File.join(@main, ".git", "unison")
  end

  def teardown
    assert_empty Dir.children(home), "a command wrote in HOME"
  ensure
    super
  end

  def saved_git = File.join(@state, "history.git")

  def sync(*args, dir: @tree, code: 0)
    status, out, err = wt("sync", *args, dir:)

    assert_equal code, status, out + err
    out
  end

  def hub(relative, content) = write_file(@main, relative, content)

  def tree(relative, content) = write_file(@tree, relative, content)

  # The versions of +path+, as [origin, the lines that the patch adds].
  def versions(path, dir: @main)
    code, out, err = wt("log", path, dir:)

    assert_equal [0, ""], [code, err]
    return [] if out.start_with?("No saved versions")

    out.split(/^(?=\[SAVED\])/).map do |text|
      header, *lines = text.lines
      [header[/\A\[SAVED\] #{TIME} (.*)\n\z/o, 1], lines.grep(/\A\+(?!\+\+ )/).map { it[1..] }.join]
    end
  end

  # Everything in .git but the state of wt, and the state of the work tree as Git sees it.
  def project
    files = Dir.glob("**/*", File::FNM_DOTMATCH, base: File.join(@main, ".git")).reject { it.start_with?("unison") }
    contents = files.sort.to_h { |name| File.join(@main, ".git", name).then { [name, (File.binread(it) if File.file?(it))] } }
    [contents, git(@main, "status", "--porcelain", "--ignored"), git(@main, "for-each-ref"), git(@main, "count-objects", "-v")]
  end

  # Decision of the user of 2026-12-22: the hub is saved before the worktrees bring their changes.
  def test_a_version_before_and_after_a_merge
    hub("memory/a.md", LINES.join)
    sync
    hub("memory/a.md", ["hub\n", *LINES.drop(1)].join)
    tree("memory/a.md", [*LINES.take(8), "worktree\n"].join)
    sync

    assert_equal [[HUB, LINES.join], [HUB, "hub\n"], [@tree, "worktree\n"]], versions("memory/a.md")
    assert_equal versions("memory/a.md"), versions("memory/a.md", dir: @tree)
  end

  # The checks read the hub after the worktrees (ICH-894): what an agent writes in it until then has a version of
  # its own, also when a merge follows.
  def test_a_change_that_an_agent_makes_in_the_hub_during_the_checks
    hub("memory/a.md", LINES.join)
    sync
    tree("memory/a.md", [*LINES.take(8), "worktree\n"].join)
    late = {at: "manifest.states", call: 2, write: [File.join(@main, "memory/a.md"), ["hub\n", *LINES.drop(1)].join]}
    code, out, = wt_at(late, "sync", dir: @tree)

    assert_equal 0, code, out
    assert_equal [[HUB, LINES.join], [HUB, "hub\n"], [@tree, "worktree\n"]], versions("memory/a.md")
  end

  def test_the_hub_is_saved_without_linked_worktrees
    main = create_repo("alone")
    assert_equal 0, wt("init", dir: main).first
    2.times do |n|
      write_file(main, "handoff.md", "#{n}\n")
      assert_equal 0, wt("sync", dir: main).first
    end

    assert_equal [[HUB, "0\n"], [HUB, "1\n"]], versions("handoff.md", dir: main)
  end

  def test_every_kind_of_change
    hub("memory/a.md", "a\n")
    hub("memory/gone.md", "gone\n")
    sync
    hub("memory/a.md", "from the hub\n")
    tree("memory/new/deep/b.md", "b\n")
    tree("CLAUDE.md", "c\n")
    File.unlink(File.join(@tree, "memory/gone.md"))
    sync("--all")

    assert_equal [[HUB, "a\n"], [HUB, "from the hub\n"]], versions("memory/a.md")
    assert_equal [[@tree, "b\n"]], versions("memory/new/deep/b.md")
    assert_equal [[@tree, "b\n"]], versions("memory/new")
    assert_equal [[@tree, "c\n"]], versions("./CLAUDE.md/")
    assert_equal [[HUB, "gone\n"], [@tree, ""]], versions("memory/gone.md")
    assert_equal ["No saved versions of memory/none.md\n", ""], wt("log", "memory/none.md", dir: @main).drop(1)
  end

  # The worktree of each change, also with two pairs in one command, and after the worktree is gone.
  def test_the_origin_is_the_worktree_that_brought_the_change
    other = add_worktree(@main, File.join(@main, ".wts", "other"), "--detach")
    sync("--all")
    tree("memory/a.md", "a\n")
    write_file(other, "memory/b.md", "b\n")
    sync("--all")
    write_file(other, "memory/last.md", "last\n")
    assert_equal 0, wt("remove", other, dir: @main).first
    git(@main, "worktree", "remove", "--force", @tree)
    sync("--all", dir: @main)

    assert_equal [[@tree, "a\n"]], versions("memory/a.md")
    assert_equal [[".wts/other", "b\n"]], versions("memory/b.md")
    assert_equal [[".wts/other", "last\n"]], versions("memory/last.md")
  end

  # A run that Unison did not finish has no summary, and a state that wt cannot write raises after it: the
  # hub may hold the changes of the worktree all the same (finding #3 of the review of PR #21).
  def test_the_origin_after_a_run_that_did_not_finish
    sync
    unfinished = {
      "killed" => -> { sync_with_unison("kill -KILL $$\n") },
      "aborted" => -> { sync_with_unison("echo Aborting... >&2\nexit 3\n") },
      "raised" => -> { wt_at({at: "pairs.synchronized", raise: "boom"}, "sync", dir: @tree) }
    }
    unfinished.each do |name, command|
      hub("memory/#{name}-hub.md", "hub\n")
      tree("memory/#{name}.md", "worktree\n")

      assert_equal 20, command.call.first, name
      # The archives may not be the ones that wt knows: the pair needs a new base before the next case.
      assert_equal 0, wt("attach", @tree, dir: @main).first, name

      assert_equal [[@tree, "worktree\n"]], versions("memory/#{name}.md"), name
      assert_equal [[HUB, "hub\n"]], versions("memory/#{name}-hub.md"), name
    end
  end

  # A pair that fails before Unison runs brought nothing: a change that an agent makes in the hub meanwhile
  # is of the main worktree, and the next synchronization saves it.
  def test_the_origin_when_unison_did_not_run
    hub("memory/a.md", "a\n")
    sync
    no_unison = path_with_only(Dir.mktmpdir("bin", sandbox), "git")
    {"missing" => "unison: command not found", "archives" => "recovery needed"}.each do |name, reason|
      Dir.glob(File.join(@state, "pairs", "*", "ar*")).each { File.rename(it, "#{it}.away") } if name == "archives"
      late = {at: "pairs.synchronize", write: [File.join(@main, "memory/#{name}.md"), "late\n"]}
      status, out, err = wt_at(late, "sync", dir: @tree, env: (name == "missing") ? {"PATH" => no_unison} : {})

      assert_equal 20, status, name
      assert_includes out + err, reason
      assert_empty versions("memory/#{name}.md"), name
      wt("sync", dir: @tree)

      assert_equal [[HUB, "late\n"]], versions("memory/#{name}.md"), name
    end
  end

  # The files that a merge killed halfway leaves in the hub are not shared files: the next synchronization
  # moves them away (WT_PLAN.md, section 7).
  def test_the_leftovers_of_a_merge_are_not_saved
    hub("memory/a.md", LINES.join)
    sync
    tree("memory/b.md", "b\n")

    assert_equal 20, sync_with_unison("kill -KILL $$\n", before: "echo left > '#{File.join(@main, "memory/.unison.merge1-a.md")}'\n").first
    assert_path_exists File.join(@main, "memory/.unison.merge1-a.md")
    assert_empty versions("memory/.unison.merge1-a.md")
    assert_equal [[@tree, "b\n"]], versions("memory/b.md")
  end

  # wt resolve writes the hub out of a synchronization: the version before it is saved, and the one it
  # writes comes from the worktree of the conflict.
  def test_wt_resolve
    hub("memory/a.md", "a\n")
    sync
    merged = write_file(sandbox, "merged.md", "both\n")
    {"--local" => "worktree --local\n", "--root" => nil, "--apply" => "both\n"}.each do |action, written|
      hub("memory/a.md", "hub #{action}\n")
      tree("memory/a.md", "worktree #{action}\n")
      sync(code: 10)
      # After the synchronization: only the resolution can save it, before it writes over it.
      hub("memory/a.md", "newer #{action}\n")
      assert_equal 0, wt("resolve", "memory/a.md", "--manual", dir: @tree).first
      code, out, = wt("resolve", "memory/a.md", action, *(merged if action == "--apply"), dir: @tree)

      assert_equal 0, code, out
      expected = [[HUB, "hub #{action}\n"], [HUB, "newer #{action}\n"], *([[@tree, written]] if written)]

      assert_equal expected, versions("memory/a.md").last(expected.size), action
    end
  end

  def test_the_hooks_and_attach_save_too
    hub("memory/a.md", "a\n")
    assert_equal 0, wt("attach", @tree, dir: @main).first
    tree("memory/a.md", "b\n")
    input = JSON.generate("session_id" => "s1", "hook_event_name" => "Stop", "cwd" => @tree, "stop_hook_active" => false)
    2.times { assert_equal 0, wt_hook("stop", input, dir: @tree).first }

    assert_equal [[HUB, "a\n"], [@tree, "b\n"]], versions("memory/a.md")
  end

  def test_nothing_is_saved_without_a_change
    hub("memory/a.md", "a\n")
    sync
    before = frozen(saved_git)
    sync("--all")
    hub("memory/a.md", "b\n")
    sync("--dry-run")
    assert_equal 0, wt("status", dir: @main).first

    assert_equal before, frozen(saved_git)
  end

  # Requirement of section 1: not one file of the repository of the project, with a Git that signs every
  # commit and changes the line ends.
  def test_the_repository_of_the_project_stays_as_it_is
    commit_file(@main, ".gitattributes", "* text eol=lf\n")
    {"commit.gpgSign" => "true", "gpg.program" => "false", "core.autocrlf" => "true"}.each { |key, value| git(@main, "config", key, value) }
    sync("--all")
    before = project
    hub("memory/a.md", "a\r\n")
    tree("memory/b.md", "b\r\n")
    sync("--all")
    assert_equal 0, wt("log", "memory", dir: @main).first
    assert_equal 0, wt("compact", dir: @main).first

    assert_equal before.first, project.first
    assert_equal before.drop(2), project.drop(2)
    assert_equal ["?? .gitattributes"], (before[1].lines(chomp: true) | project[1].lines(chomp: true)).grep_v(/\A!! /) | ["?? .gitattributes"]
    assert_equal ["+a\r\n", "+b\r\n"], wt("log", "memory", dir: @main)[1].lines.grep(/\A\+[ab]/)
  end

  # A rule of the allowlist stops the save as well: the file is in the history of the project.
  def test_a_refused_synchronization_saves_nothing
    hub("CLAUDE.md", "tracked\n")
    git(@main, "add", "-f", "CLAUDE.md")

    assert_equal 20, wt("sync", "--all", dir: @main).first
    refute_path_exists saved_git
  end

  # Criterion 6 and 10: the files are synchronized, with the code of the synchronization and a warning.
  def test_a_save_that_fails_is_a_warning
    hub("memory/a.md", "a\n")
    sync
    File.unlink(File.join(saved_git, "refs/heads/main"))
    hub("memory/a.md", "b\n")
    warning = "[WARNING] cannot save the shared files in #{saved_git}: cannot read the last version in #{saved_git}"
    out = sync

    assert_equal 1, out.scan(/^#{Regexp.escape(warning)}/).size, out
    assert_includes out, "[OK] #{@tree}: synchronization complete\n"
    assert_equal "b\n", File.read(File.join(@tree, "memory/a.md"))
    assert_equal [true, 1], JSON.parse(sync("--json")).then { [it["ok"], it["warnings"].size] }
    # A conflict and an error keep their codes, and the names of the files stay in `wt log`.
    hub("memory/a.md", "hub\n")
    tree("memory/a.md", "worktree\n")
    sync(code: 10)
    assert_includes wt("log", dir: @main)[1], "  updated: memory/a.md\n"
    code, _, err = wt("log", "memory/a.md", dir: @main)

    assert_equal 20, code
    assert err.start_with?("wt: cannot read the saved versions in #{saved_git}"), err
    # Nothing is deleted before the user asks for it.
    before = frozen(saved_git)

    assert_equal 20, wt("compact", dir: @main).first
    assert_equal before, frozen(saved_git)
    code, out, = wt("compact", "--clear", dir: @main)

    assert_equal 0, code
    assert_match(/\ADeleted every saved version in #{Regexp.escape(saved_git)}: \d+ KB\n\z/, out)
    sync(code: 10)

    assert_equal [[HUB, "hub\n"]], versions("memory/a.md")
  end

  # wt killed at each step of a save, then of the creation of the repository: the next synchronization
  # saves the same change without help.
  def test_a_kill_during_a_save
    %w[ls-tree fast-import].product([false, true]).each_with_index do |(name, after), index|
      hub("memory/a.md", "#{index}\n")

      assert_nil kill(name, after, "sync", dir: @main).first
      sync("--all")

      assert_equal (0..index).map { [HUB, "#{it}\n"] }, versions("memory/a.md"), [name, after].inspect
      assert_equal "#{index}\n", File.read(File.join(@tree, "memory/a.md"))
    end
    [false, true].each do |after|
      assert_equal 0, wt("compact", "--clear", dir: @main).first

      assert_nil kill("init", after, "sync", dir: @main).first
      refute_path_exists saved_git
      sync("--all")

      assert_equal [[HUB, "3\n"]], versions("memory/a.md")
      refute_path_exists File.join(@state, "tmp")
    end
  end

  def test_the_compaction_changes_nothing_else
    hub("memory/a.md", "a\n")
    sync
    10.times do |n|
      hub("memory/a.md", (1..100).map { "#{it} #{n if it == n}\n" }.join)
      sync
    end
    hub("memory/c.md", "hub\n")
    tree("memory/c.md", "worktree\n")
    sync(code: 10)
    outside = -> { [frozen(File.join(@main, "memory")), frozen(File.join(@tree, "memory")), *%w[pairs conflicts state].map { frozen(File.join(@state, it)) }] }
    before = [outside.call, wt("log", dir: @main), wt("log", "memory", dir: @main)]
    code, out, err = wt("compact", dir: @tree)

    assert_equal [0, ""], [code, err]
    assert_match(/\ACompacted #{Regexp.escape(saved_git)}: (\d+) KB -> (\d+) KB\n\z/, out)
    assert_operator(*out.scan(/(\d+) KB/).flatten.map(&:to_i).then { |from, to| [from, :>, to] })
    assert_equal before, [outside.call, wt("log", dir: @main), wt("log", "memory", dir: @main)]
    # The list stays, with the names of the files, also without the versions.
    assert_equal 0, wt("compact", "--clear", dir: @tree).first

    assert_equal before.take(2), [outside.call, wt("log", dir: @main)]
    refute_path_exists saved_git
    assert_equal [0, "No saved versions in #{saved_git}\n", ""], wt("compact", dir: @main)
    assert_equal [0, "No saved versions in #{saved_git}\n", ""], wt("compact", "--clear", dir: @main)
  end

  # A killed compaction loses nothing, and the next one goes on.
  def test_a_kill_during_the_compaction
    hub("memory/a.md", "a\n")
    sync
    [["gc", false], ["gc", true]].each { |name, after| assert_nil kill(name, after, "compact", dir: @main).first }
    hub("memory/a.md", "b\n")
    sync

    assert_equal [[HUB, "a\n"], [HUB, "b\n"]], versions("memory/a.md")
    assert_equal 0, wt("compact", dir: @main).first
    # The deletion, stopped when the repository has already left its place.
    assert_nil wt_at({at: "file_utils.rm_r history", kill: "KILL"}, "compact", "--clear", dir: @main).first
    refute_path_exists saved_git
    refute_empty Dir.children(File.join(@state, "tmp"))
    sync

    refute_path_exists File.join(@state, "tmp")
    assert_equal [[HUB, "b\n"]], versions("memory/a.md")
  end

  def test_the_lock
    hub("memory/a.md", "a\n")
    sync
    config = File.join(@state, "config.yml")
    File.write(config, File.read(config).sub("lock_timeout_seconds: 30", "lock_timeout_seconds: 0"))
    before = frozen
    File.open(File.join(@state, "sync.lock"), File::RDWR) do |lock|
      assert lock.flock(File::LOCK_EX | File::LOCK_NB)

      # The versions are read without it.
      assert_equal [[HUB, "a\n"]], versions("memory/a.md")
      [[], ["--clear"]].each do |options|
        code, out, err = wt("compact", *options, dir: @main)

        assert_equal [11, ""], [code, out]
        assert_includes err, "another wt process holds the lock"
      end
    end
    assert_equal before, frozen
  end

  def test_two_synchronizations_at_the_same_time
    trees = [@tree, *Array.new(2) { add_worktree(@main, File.join(sandbox, "t#{it}"), "--detach") }]
    sync("--all")
    3.times do |round|
      trees.each_with_index { |dir, index| write_file(dir, "memory/#{index}.md", "#{round}\n") }
      pids = [@main, *trees].map do |dir|
        Process.spawn(clean_env, *wt_command("sync", "--all"), chdir: dir, unsetenv_others: true, out: File::NULL, err: File::NULL)
      end

      assert_equal [0], pids.map { Process.wait2(it).last.exitstatus }.uniq
    end

    trees.each_with_index { |dir, index| assert_equal [[dir, "0\n"], [dir, "1\n"], [dir, "2\n"]], versions("memory/#{index}.md") }
    assert_equal 0, wt("compact", dir: @main).first
  end

  # The bytes and the names go through Unison, `wt log` and a shell without a locale.
  def test_names_and_contents_that_are_not_text
    sync
    names = ["memory/two words.md", "memory/perché.md", "memory/caf\xE9.md", "memory/-dash"]
    names.each { tree(it, "#{it.b.bytesize}\n") }
    tree("memory/binary", "a\0\e[31m\n")
    tree("memory/latin", "caf\xE9\r\n".b)
    sync

    names.each do |name|
      code, out, err = wt("log", "--", name, dir: @main)

      assert_equal [0, ""], [code, err], name
      # Git ends a name with a space inside with a tab, as every unified diff does.
      assert_includes out.b, "+++ b/#{name}#{"\t" if name.include?(" ")}\n@@ -0,0 +1 @@\n+#{name.b.bytesize}\n".b
    end
    %w[binary latin].each do |name|
      out = wt("log", "memory/#{name}", dir: @main)[1]

      assert out.end_with?("not a text file: its content is not shown\n"), out
      refute_match(/[\0\e\xE9]/n, out.b)
    end
    git = ["git", "--git-dir", saved_git, "cat-file", "blob", "refs/heads/main:memory/latin"]

    assert_equal "caf\xE9\r\n".b, Open3.capture2(*git).first.b
  end

  def test_inherited_git_variables_change_nothing
    hub("memory/a.md", "a\n")
    sync
    other = create_repo("other")
    env = {"GIT_DIR" => File.join(other, ".git"), "GIT_WORK_TREE" => other, "GIT_INDEX_FILE" => File.join(other, "index")}
    before = snapshot(other)
    hub("memory/a.md", "b\n")

    assert_equal 0, wt("sync", dir: @tree, env:).first
    assert_equal wt("log", "memory/a.md", dir: @main), wt("log", "memory/a.md", dir: @main, env:)
    assert_equal 0, wt("compact", dir: @main, env:).first
    assert_equal [[HUB, "a\n"], [HUB, "b\n"]], versions("memory/a.md")
    assert_equal before, snapshot(other)
  end

  # Every hostile case (CLAUDE.md, «Ambiente ostile»; WtCommand starts wt with LC_ALL=C).
  HostilePaths::NAMES.each do |name|
    define_method(:"test_versions_in_the_#{name}_case") do
      hostile = hostile_case(name)
      assert_equal 0, wt("init", dir: hostile.main).first
      write_file(hostile.main, "memory/a.md", "a\n")
      # A root with a line break stops the synchronization before the save.
      saved = !hostile.unison_refusal
      wt("sync", "--all", dir: hostile.main)

      READERS.each do |command|
        code, out, err = wt_in(hostile, *command.split)

        refute_match BACKTRACE, err.b
        if hostile.refusal
          assert_equal [20, ""], [code, out]
          assert_includes err.b, hostile.refusal.b
        else
          assert_equal [0, ""], [code, err]
          assert_equal saved, !out.start_with?("No saved versions"), out
          assert_includes out.b, "+++ b/memory/a.md\n@@ -0,0 +1 @@\n+a\n" if saved && command.start_with?("log")
        end
      end
    end
  end

  def test_usage_errors
    {["log", ""] => "''", %w[log /etc/passwd] => "'/etc/passwd'", %w[log ../a.md] => "'../a.md'", %w[log memory/../../a] => "'memory/../../a'", %w[log .] => "'.'"}
      .each do |args, shown|
        code, out, err = wt(*args, dir: @main)

        assert_equal [64, ""], [code, out], args.inspect
        assert_includes err, "wt: <file> must be a path relative to the root of the worktree: #{shown}\nUsage: wt log [<file>]\n"
      end
    {%w[log a b] => "unexpected argument 'b'", %w[compact x] => "unexpected argument 'x'", %w[compact --json] => "invalid option: --json",
     %w[log --clear] => "invalid option: --clear"}.each do |args, message|
      code, _, err = wt(*args, dir: @main)

      assert_equal 64, code, args.inspect
      assert_includes err, message
    end
  end

  def test_help
    assert_match(/^  compact \[--clear\] +Reduce the space of the saved versions of the shared files$/, wt("help", dir: @main)[1])
    code, out, err = wt("help", "compact", dir: @main)

    assert_equal [0, ""], [code, err]
    ["Usage: wt compact [--clear]\n", "Delete every saved version", "backups of Unison (.git/unison/pairs)", "conflicts (.git/unison/conflicts)"].each { assert_includes out, it }
    assert_includes wt("help", "log", dir: @main)[1], "Usage: wt log [<file>]\n"
  end

  def test_without_wt_init_exits_with_20
    main = create_repo("plain")
    [%w[log memory/a.md], %w[compact], %w[compact --clear]].each do |args|
      assert_equal [20, "", "wt: wt is not initialized in this repository: run 'wt init'\n"], wt(*args, dir: main)
    end
    refute_path_exists File.join(main, ".git", "unison")
  end

  private

  # Runs wt with a SIGKILL when it is about to run the Git command +name+, or right +after+ it.
  def kill(name, after, *, dir:)
    git = path_with_fake("git", <<~SH)
      case " $* " in *" #{name} "*) #{'"$REAL" "$@";' if after} kill -KILL $PPID; exit;; esac
      exec "$REAL" "$@"
    SH
    wt(*, dir:, env: {"PATH" => git})
  end

  # Runs wt sync with a Unison that does its work, says nothing of it, not even the summary, and ends with +script+.
  def sync_with_unison(script, before: "")
    wt("sync", dir: @tree, env: {"PATH" => path_with_fake("unison", "#{before}\"$REAL\" \"$@\" > /dev/null 2>&1\n#{script}")})
  end
end
