# frozen_string_literal: true

require "test_helper"
require "digest"
require "json"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"

# `wt list`: the worktrees of Git with their registration and the last result of their pair, read
# from the written state only, without the lock and without a write (WT_PLAN.md, section 3; ICH-731).
class ListTest < Minitest::Test
  include GitSandbox
  include WtCommand

  BACKTRACE = /\.rb:\d+:in /
  NOT_REGISTERED = "'wt status' tells whether it needs 'wt attach'"
  NOT_INITIALIZED = "wt: wt is not initialized in this repository: run 'wt init'\n"

  def setup
    @main = create_repo("repo")
    assert_equal 0, wt("init", dir: @main).first
    @state = File.join(@main, ".git", "unison")
  end

  def teardown
    assert_empty Dir.children(home), "a command wrote in HOME"
  ensure
    super
  end

  def list(*args, dir: @main, env: {}) = wt("list", *args, dir:, env:)

  # Linked worktrees below the hub, created with +options+, in the order of `git worktree list`.
  def trees(*names, options: ["--detach"])
    created = names.map { add_worktree(@main, File.join(@main, ".wts", it), *options) }
    linked & created
  end

  def linked = Wt::Repository.discover(@main).linked_worktrees.map(&:path)

  def short(tree) = tree.delete_prefix("#{@main}/")

  def marker(tree) = File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id")

  def pair_id(tree) = File.read(marker(tree)).chomp

  def results_path = File.join(@state, "state", "results.json")

  def results = JSON.parse(File.read(results_path))["pairs"]

  def short_head(tree) = git(tree, "rev-parse", "HEAD")[0, 7]

  def synchronized(code: 0)
    write_file(@main, "memory/a.md", "a\n")
    result, out, err = wt("sync", "--all", dir: @main)

    assert_equal [code, ""], [result, code.zero? ? err : ""], out
  end

  def registered_line(tree, head)
    entry = results.fetch(pair_id(tree))
    "[REGISTERED] #{short(tree)}: #{head}; last result #{entry["time"]} #{entry["outcome"]}"
  end

  def missing_line(worktree, id, orphan:)
    entry = results.fetch(id)
    "[MISSING] #{short(worktree)}: pair #{id} has no usable worktree (removed, prunable, moved or created again); " \
      "last result #{entry["time"]} #{entry["outcome"]}#{"; the next wt sync deletes it" if orphan}"
  end

  # Type, mode, modification and change times and content of every entry of the state: the access
  # time changes on the first read after a rename (relatime), and says nothing about a write.
  def state
    Dir.glob("**/*", File::FNM_DOTMATCH, base: @state).sort.to_h do |entry|
      path = File.join(@state, entry)
      stat = File.lstat(path)
      [entry, [stat.ftype, stat.mode, stat.mtime, stat.ctime, (Digest::SHA256.file(path).hexdigest if stat.file?)]]
    end
  end

  def test_every_worktree_in_the_order_of_git_with_its_registration_and_last_result
    feature, conflicted = trees("feature", "conflicted", options: [])
    synchronized
    write_file(@main, "memory/a.md", "hub\n")
    write_file(conflicted, "memory/a.md", "worktree\n")
    assert_equal 10, wt("sync", "--all", dir: @main).first
    assert_equal "conflict", results.fetch(pair_id(conflicted))["outcome"]
    detached = trees("detached").first
    expected = [
      "[HUB] #{@main}: main",
      *linked.map do |tree|
        if tree == detached then "[NOT REGISTERED] #{short(tree)}: detached #{short_head(tree)}; #{NOT_REGISTERED}"
        else registered_line(tree, File.basename(tree))
        end
      end
    ]

    code, out, err = list

    assert_equal [0, ""], [code, err]
    assert_equal expected, out.lines(chomp: true)
    assert_equal [0, out, ""], list(dir: detached)
    assert_equal [0, out, ""], list(dir: File.join(feature, "memory"))
  end

  def test_an_error_result_exits_with_0
    tree = trees("tree").first
    synchronized
    data = JSON.parse(File.read(results_path))
    data["pairs"][pair_id(tree)].update("outcome" => "error", "errors" => [{"path" => nil, "reason" => "boom"}])
    File.write(results_path, JSON.generate(data))

    code, out, err = list

    assert_equal [0, ""], [code, err]
    assert_includes out.lines(chomp: true), registered_line(tree, "detached #{short_head(tree)}")
    assert_includes out, " error\n"
  end

  def test_a_pair_without_a_result_says_so
    tree = trees("tree").first
    synchronized
    File.write(results_path, JSON.generate("version" => 1, "pairs" => {}))

    code, out, err = list

    assert_equal [0, ""], [code, err]
    assert_equal ["[HUB] #{@main}: main", "[REGISTERED] #{short(tree)}: detached #{short_head(tree)}; no result yet"],
      out.lines(chomp: true)
  end

  def test_list_twice_writes_nothing_and_takes_no_lock
    tree, gone = trees("tree", "gone")
    synchronized
    id = pair_id(gone)
    git(@main, "worktree", "remove", "--force", gone)
    File.delete(File.join(@state, "sync.lock"))
    before = state

    first = list
    second = list

    assert_equal first, second
    assert_equal 0, first.first
    assert_includes first[1].lines(chomp: true), missing_line(gone, id, orphan: true)
    assert_equal before, state
    refute_path_exists File.join(@state, "sync.lock")
    assert_path_exists File.join(@state, "pairs", id)
    assert_includes first[1], short(tree)
  end

  def test_a_held_lock_does_not_wait
    trees("tree")
    synchronized
    File.open(File.join(@state, "sync.lock"), File::RDWR | File::CREAT, 0o600) do |lock|
      assert lock.flock(File::LOCK_EX | File::LOCK_NB)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      code, out, err = list

      assert_equal [0, ""], [code, err]
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 5
      assert_match(/\[REGISTERED\]/, out)
    end
  end

  # A worktree created again on the same path has no marker: its row says it is not registered, and
  # the pair of the old worktree has its [MISSING] line, as in `wt status`. Git lists the path: the
  # pair is not an orphan.
  def test_a_worktree_created_again_is_not_registered_and_its_old_pair_is_missing
    tree = trees("tree").first
    synchronized
    id = pair_id(tree)
    git(@main, "worktree", "remove", "--force", tree)
    add_worktree(@main, tree, "--detach")

    code, out, err = list

    assert_equal [0, ""], [code, err]
    assert_equal ["[HUB] #{@main}: main", "[NOT REGISTERED] #{short(tree)}: detached #{short_head(tree)}; #{NOT_REGISTERED}",
      missing_line(tree, id, orphan: false)], out.lines(chomp: true)
  end

  def test_prunable_and_unusable_worktrees_are_listed
    pruned, locked, plain = trees("pruned", "locked", "plain")
    synchronized
    ids = [pruned, locked, plain].to_h { [it, pair_id(it)] }
    heads = [pruned, locked, plain].to_h { [it, "detached #{short_head(it)}"] }
    git(@main, "worktree", "lock", locked)
    git(@main, "worktree", "lock", plain)
    [pruned, locked, plain].each { FileUtils.rm_rf(it) }
    Dir.mkdir(plain)
    rows = {pruned => "[PRUNABLE] #{short(pruned)}: #{heads[pruned]}; Git can prune it",
            locked => "[UNUSABLE] #{short(locked)}: #{heads[locked]}; locked, directory missing",
            plain => "[UNUSABLE] #{short(plain)}: #{heads[plain]}; locked, no .git file"}

    code, out, err = list

    assert_equal [0, ""], [code, err]
    assert_equal ["[HUB] #{@main}: main", *linked.map { rows.fetch(it) }, *linked.map { missing_line(it, ids[it], orphan: false) }],
      out.lines(chomp: true)
  end

  # The written state only: an unreadable shared file of a worktree without a pair changes nothing.
  def test_an_unreadable_shared_file_of_a_worktree_not_registered_exits_with_0
    tree = trees("tree").first
    file = write_file(tree, "memory/secret.md", "secret\n")
    File.chmod(0o000, file)

    code, out, err = list

    assert_equal [0, ""], [code, err]
    assert_equal ["[HUB] #{@main}: main", "[NOT REGISTERED] #{short(tree)}: detached #{short_head(tree)}; #{NOT_REGISTERED}"],
      out.lines(chomp: true)
  ensure
    File.chmod(0o600, file) if file
  end

  def test_results_that_are_not_valid_are_an_error_and_the_list_goes_on
    tree = trees("tree").first
    synchronized
    File.write(results_path, "not json")
    message = "#{results_path}: invalid results; the next wt sync writes it again"

    code, out, err = list

    assert_equal [20, "wt: #{message}\n"], [code, err]
    # The hub stays the first line (finding #4 of the review of PR #8).
    assert_equal ["[HUB] #{@main}: main", "[REGISTERED] #{short(tree)}: detached #{short_head(tree)}; last result unknown",
      "[ERROR] #{message}"], out.lines(chomp: true)
  end

  # An entry that is not valid is an error of its pair only; for a pair without its worktree it does not count.
  def test_an_entry_that_is_not_valid_is_shown_for_its_pair_only
    broken, fine, gone = trees("broken", "fine", "gone")
    synchronized
    data = JSON.parse(File.read(results_path))
    data["pairs"][pair_id(broken)].delete("time")
    File.write(results_path, JSON.generate(data))
    message = "#{results_path}: the last result of pair #{pair_id(broken)} is not valid; the next wt sync writes it again"

    code, out, err = list

    assert_equal [20, "wt: #{message}\n"], [code, err]
    assert_includes out.lines(chomp: true), "[REGISTERED] #{short(broken)}: detached #{short_head(broken)}; last result not valid"
    assert_includes out.lines(chomp: true), registered_line(fine, "detached #{short_head(fine)}")

    data["pairs"][pair_id(broken)]["time"] = data["pairs"][pair_id(fine)]["time"]
    id = pair_id(gone)
    data["pairs"][id].delete("time")
    File.write(results_path, JSON.generate(data))
    git(@main, "worktree", "remove", "--force", gone)

    code, out, err = list

    assert_equal [0, ""], [code, err]
    assert_includes out, "[MISSING] #{short(gone)}: pair #{id} has no usable worktree (removed, prunable, moved or created again); " \
                         "last result not valid; the next wt sync deletes it\n"
  end

  def test_a_registry_that_is_not_valid_is_an_error_without_a_list
    trees("tree")
    synchronized
    registry = File.join(@state, "state", "pairs.json")
    File.write(registry, JSON.generate("version" => 1, "pairs" => "nothing"))

    code, out, err = list

    assert_equal [20, "", "wt: #{registry}: invalid registry; recovery needed\n"], [code, out, err]
  end

  # A worktree that is not Base64 passes the check of its type: the registry is still not valid
  # (finding #1 of the review of PR #8), for every command that reads it.
  def test_a_registry_entry_that_is_not_base64_is_an_error_without_a_list
    trees("tree")
    synchronized
    registry = File.join(@state, "state", "pairs.json")
    data = JSON.parse(File.read(registry))
    data["pairs"].first["worktree"] = "!!!"
    File.write(registry, JSON.generate(data))
    error = "wt: #{registry}: invalid registry; recovery needed\n"

    assert_equal [20, "", error], list
    code, out, err = wt("status", dir: @main)

    assert_equal [20, error], [code, err], out
    refute_match BACKTRACE, err
  end

  def test_without_wt_init_exits_with_20
    main = create_repo("plain")

    assert_equal [20, "", NOT_INITIALIZED], list(dir: main)
    assert_equal [20, "", NOT_INITIALIZED], list(dir: add_worktree(main, File.join(sandbox, "plain-tree"), "--detach"))
    refute_path_exists File.join(main, ".git", "unison")
  end

  # The pair stays on the row of its worktree, as in `wt status`: no [MISSING] line for it.
  def test_a_marker_that_cannot_be_read_is_an_error_of_its_row
    first, second = trees("first", "second")
    synchronized
    File.chmod(0o000, marker(first))
    error = "cannot read the marker of #{first}: Permission denied @ rb_sysopen - #{marker(first)}"

    code, out, err = list

    assert_equal [20, "wt: #{error}\n"], [code, err]
    assert_includes out.lines(chomp: true), "[ERROR] #{short(first)}: detached #{short_head(first)}; #{error}"
    assert_includes out.lines(chomp: true), registered_line(second, "detached #{short_head(second)}")
    refute_includes out, "[MISSING]"
  ensure
    File.chmod(0o600, marker(first)) if first
  end

  # Git prints neither a branch nor "detached" for a HEAD that it cannot read.
  def test_a_head_that_git_cannot_read
    tree = trees("tree").first
    File.write(File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "HEAD"), "garbage\n")

    code, out, err = list

    assert_equal [0, ""], [code, err]
    assert_includes out.lines(chomp: true), "[NOT REGISTERED] #{short(tree)}: unknown HEAD; #{NOT_REGISTERED}"
  end

  # Linux file names are bytes: a worktree and a branch whose names are not valid UTF-8.
  def test_names_that_are_not_utf8_are_printed_as_they_are
    tree = add_worktree(@main, File.join(@main, ".wts", "w\xE9rk"), "-b", "caf\xE9")
    synchronized

    code, out, err = list(env: {"LC_ALL" => "C"})

    assert_equal [0, ""], [code, err]
    entry = results.fetch(pair_id(tree))
    assert_includes out.b, "[REGISTERED] .wts/w\xE9rk: caf\xE9; last result #{entry["time"]} ok\n".b
  end

  # A hook, an alias or `git rebase --exec` hands GIT_DIR to wt: it must not read another repository.
  def test_inherited_git_variables_of_another_repository_do_not_change_the_list
    tree = trees("tree").first
    synchronized
    other = create_repo("other")

    expected = list

    assert_equal expected, list(dir: tree, env: {"GIT_DIR" => File.join(other, ".git"), "GIT_WORK_TREE" => other})
    assert_equal 0, expected.first
  end

  # Runs exe/wt list with +code+ loaded first: it changes a method of Wt::Pairs to make a race happen
  # in the window that it names, too short to hit from another process.
  def list_with_patch(code)
    needs_ruby "it loads Ruby code into wt"
    patch = write_file(sandbox, "patch.rb", "require \"fileutils\"\nrequire \"wt\"\n#{code}")
    run_clean(RbConfig.ruby, "-I", File.join(WtCommand::ROOT, "lib"), "-r", patch, File.join(WtCommand::ROOT, "exe", "wt"),
      "list", dir: @main)
  end

  # A worktree that disappears between the check of its directory and the read of its marker is
  # gone, not an error (decision of the user of 2026-12-14): before Git names its marker...
  def test_a_worktree_removed_while_list_reads_it_is_unusable
    tree = trees("tree").first
    synchronized
    id = pair_id(tree)
    head = short_head(tree)

    code, out, err = list_with_patch(<<~RUBY)
      Wt::Pairs.prepend(Module.new { def linked_worktree(dir) = FileUtils.rm_rf(dir).then { super } })
    RUBY

    assert_equal [0, ""], [code, err]
    assert_equal ["[HUB] #{@main}: main", "[UNUSABLE] #{short(tree)}: detached #{head}; directory missing",
      missing_line(tree, id, orphan: false)], out.lines(chomp: true)
    refute_path_exists tree
  end

  # ...and after, when the marker is gone before wt opens it (finding #3 of the review of PR #8).
  def test_a_worktree_removed_after_git_named_its_marker_is_unusable
    tree = trees("tree").first
    synchronized
    id = pair_id(tree)
    head = short_head(tree)

    code, out, err = list_with_patch(<<~RUBY)
      Wt::Pairs.prepend(Module.new do
        private def marker_path(worktree) = super.tap { FileUtils.rm_rf([worktree, File.dirname(it)]) }
      end)
    RUBY

    assert_equal [0, ""], [code, err]
    assert_equal ["[HUB] #{@main}: main", "[UNUSABLE] #{short(tree)}: detached #{head}; directory missing",
      missing_line(tree, id, orphan: false)], out.lines(chomp: true)
  end

  # A `wt attach` that registers a new generation while wt list reads: the list is the one of
  # one registry, with no [MISSING] line for the generation it replaced (finding #2 of the review
  # of PR #8). The registration runs right before the first read of the marker.
  def test_a_registration_while_list_reads_gives_one_consistent_list
    tree = trees("tree").first
    synchronized
    old = pair_id(tree)
    head = short_head(tree)

    code, out, err = list_with_patch(<<~RUBY)
      Wt::Pairs.prepend(Module.new do
        private def marker(worktree)
          # Set first: #register reads the marker too.
          unless $renewed
            $renewed = true
            register(worktree)
          end
          super
        end
      end)
    RUBY

    assert_equal [0, ""], [code, err]
    refute_equal old, pair_id(tree)
    assert_equal ["[HUB] #{@main}: main", "[REGISTERED] #{short(tree)}: detached #{head}; no result yet"], out.lines(chomp: true)
  end

  def test_arguments_and_options_are_usage_errors
    %w[x --json --quiet --all].each do |argument|
      code, out, err = list(argument)

      assert_equal [64, ""], [code, out], argument
      assert_includes err, "Usage: wt list\n"
      refute_match BACKTRACE, err
    end
  end

  def test_help_lists_and_shows_list
    _, out, = wt("help", dir: @main)

    assert_match(/^  list +List the worktrees, whether they are registered and their last results$/, out)
    code, out, err = wt("help", "list", dir: @main)

    assert_equal [0, ""], [code, err]
    assert_includes out, "Usage: wt list\n"
    assert_includes out, "never the shared files, and takes no lock"
    assert_equal [0, out, ""], list("--help")
  end
end
