# frozen_string_literal: true

require "test_helper"
require "json"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/hostile_paths"

# The registry of the pair generations, with real Git worktrees and the real Unison.
class PairsTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include HostilePaths

  ARCHIVE = /\Aar\h{32}\z/

  def setup
    needs_ruby "it runs the engine in the process of the test"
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

  def pairs(dir = @main) = Wt::Pairs.new(Wt::Repository.discover(dir))

  def marker(tree = @tree) = File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id")

  def registry = JSON.parse(File.read(File.join(@state, "state", "pairs.json")))

  def mode(path) = File.stat(path).mode & 0o777

  def test_registration_creates_a_private_generation_and_the_marker
    pair = pairs.register(@tree)

    assert_match(/\A\h{16}\z/, pair.id)
    assert_equal [@tree, File.join(@state, "pairs", pair.id)], [pair.worktree, pair.dir]
    assert_equal "#{pair.id}\n", File.read(marker)
    assert_equal [0o700, 0o700, 0o600, 0o600],
      [pair.dir, File.join(pair.dir, "backup"), File.join(@state, "state", "pairs.json"), marker].map { mode(it) }
    assert_equal [{"id" => pair.id, "worktree" => [@tree].pack("m0"), "archives" => nil}], registry["pairs"]
    assert_equal pair, pairs.find(@tree)
    assert_equal "", git(@tree, "status", "--porcelain"), "Git does not show the marker"
  end

  def test_a_worktree_without_a_registration_or_with_another_marker_is_not_the_registered_instance
    assert_nil pairs.find(@tree)

    pair = pairs.register(@tree)
    File.write(marker, "0123456789abcdef\n")

    assert_nil pairs.find(@tree)
    File.write(marker, pair.id)

    assert_nil pairs.find(@tree), "the marker holds the id and a line break"
  end

  # Section 14, E6c: the new worktree on the same path never sees the archives of the old one.
  def test_a_worktree_created_again_on_the_same_path_gets_a_new_generation
    write_file(@main, "memory/a.md", "a\n")
    old = pairs.register(@tree)

    assert pairs.synchronize(old, paths: ["memory"]).success?
    git(@main, "worktree", "remove", "--force", @tree)
    add_worktree(@main, @tree, "--detach")
    write_file(@tree, "memory/other.md", "other\n")

    assert_nil pairs.find(@tree)
    store = pairs
    new = store.register(@tree)

    refute_equal old.id, new.id
    # ICH-729: the generation it replaced is deleted at once.
    refute_path_exists old.dir
    assert_equal [Wt::Pairs::Deleted.new(id: old.id, worktree: @tree, reason: "retired", error: nil)], store.deleted
    assert_equal [new.id], registry["pairs"].map { it["id"] }
    assert pairs.synchronize(new, paths: ["memory"]).success?
    assert_equal "a\n", File.read(File.join(@main, "memory/a.md")), "no deletion reached the hub"
    assert_equal "other\n", File.read(File.join(@main, "memory/other.md"))
  end

  # A symbolic link is another spelling of the same directory: the identity is the path that Git lists.
  def test_a_worktree_is_known_by_its_path_in_git_whatever_the_spelling
    link = File.join(sandbox, "link")
    File.symlink(sandbox, link)
    error = assert_raises(Wt::Error) { pairs.register(File.join(link, "repo")) }

    assert_includes error.message, "the main worktree has no pair"
    refute_path_exists File.join(@main, ".git", "wt-pair-id")
    pair = pairs.register(File.join(link, "tree"))

    assert_equal @tree, pair.worktree
    assert_equal pair, pairs.find(@tree)
    assert_equal pair, pairs.find(File.join(link, "tree/"))
    assert_equal [[@tree].pack("m0")], registry["pairs"].map { it["worktree"] }
  end

  def test_a_directory_that_is_not_a_worktree_of_the_repository_is_refused
    other = FileUtils.mkdir_p(File.join(sandbox, "plain")).first
    [other, File.join(sandbox, "missing"), File.join(@main, "memory")].each do |dir|
      error = assert_raises(Wt::Error, dir) { pairs.register(dir) }

      assert_equal 20, error.exit_code
      assert_raises(Wt::Error, dir) { pairs.find(dir) }
    end
    assert_empty Dir.children(File.join(@state, "pairs"))
  end

  # A worktree whose directory was removed and created again is prunable: Git answers for the main
  # worktree inside it, and the marker would land in <main>/.git.
  def test_a_prunable_worktree_with_a_new_plain_directory_is_refused
    broken = add_worktree(@main, File.join(@main, ".claude/worktrees/broken"), "--detach")
    FileUtils.rm_rf(broken)
    FileUtils.mkdir_p(broken)
    error = assert_raises(Wt::Error) { pairs.register(broken) }

    assert_equal 20, error.exit_code
    refute_path_exists File.join(@main, ".git", "wt-pair-id")
    assert_empty Dir.children(File.join(@state, "pairs"))
  end

  # A locked worktree is not prunable even without its directory (E17): created again as a plain
  # directory inside another worktree, Git answers there for the outer one.
  def test_a_locked_nested_worktree_with_a_new_plain_directory_is_refused
    outer = pairs.register(@tree)
    inner = add_worktree(@main, File.join(@tree, "inner"), "--detach")
    git(@main, "worktree", "lock", inner)
    FileUtils.rm_rf(inner)
    FileUtils.mkdir_p(inner)
    error = assert_raises(Wt::Error) { pairs.register(inner) }

    assert_equal 20, error.exit_code
    assert_equal "#{outer.id}\n", File.read(marker)
    assert_equal outer, pairs.find(@tree)
  end

  # A failed registration leaves neither a pair directory nor an entry, also when the marker fails.
  def test_a_marker_that_cannot_be_written_leaves_no_registration
    git_dir = File.dirname(marker)
    File.chmod(0o500, git_dir)
    3.times { assert_raises(Wt::Error) { pairs.register(@tree) } }

    assert_empty Dir.children(File.join(@state, "pairs"))
    assert_empty registry["pairs"]
  ensure
    File.chmod(0o700, git_dir)
  end

  # Ctrl-C between the registry and the marker: the previous generation stays the registered one.
  class InterruptedAtTheMarker < Wt::Pairs
    private

    def write_file(path, content)
      raise Interrupt if path.end_with?("wt-pair-id")

      super
    end
  end

  def test_a_ctrl_c_between_the_registry_and_the_marker_keeps_the_previous_generation
    old = pairs.register(@tree)

    assert_raises(Interrupt) { InterruptedAtTheMarker.new(Wt::Repository.discover(@main)).register(@tree) }
    assert_equal old, pairs.find(@tree)
    assert_equal [old.id], registry["pairs"].map { it["id"] }
    assert_equal [old.id], Dir.children(File.join(@state, "pairs"))
  end

  # An argument of the command line can be bytes that are not UTF-8 while Git paths are UTF-8 text.
  def test_a_binary_path_next_to_a_non_ascii_main_worktree_is_a_wt_error
    main = create_repo("café main")
    assert_equal 0, wt("init", dir: main).first
    registry = Wt::Pairs.new(Wt::Repository.discover(main))

    ["#{sandbox}/plaîn".b, "#{sandbox}/caf\xE9".b].each do |dir|
      assert_raises(Wt::Error, dir) { registry.register(dir) }
      assert_raises(Wt::Error, dir) { registry.find(dir) }
    end
  end

  def test_the_main_worktree_has_no_pair_and_registration_needs_wt_init
    assert_raises(Wt::Error) { pairs.register(@main) }

    FileUtils.rm_rf(@state)
    error = assert_raises(Wt::Error) { pairs.register(@tree) }

    assert_includes error.message, "run 'wt init'"
  end

  def test_synchronization_saves_the_fingerprint_of_the_archives
    write_file(@main, "memory/a.md", "a\n")
    pair = pairs.register(@tree)

    assert pairs.synchronize(pair, paths: ["memory"]).success?
    archives = registry["pairs"].first["archives"]

    assert_equal 2, archives.size
    assert(archives.keys.all? { it.match?(ARCHIVE) })
    assert_equal "a\n", File.read(File.join(@tree, "memory/a.md"))
    # A simulation runs on a copy of the archives (E34): the archives, their dates, their fingerprint
    # and the registry stay as they are, the copy is gone, and the next run passes the check.
    write_file(@main, "memory/a.md", "b\n")
    base = -> { [Dir.children(pair.dir).grep(ARCHIVE).sort.map { [File.binread(File.join(pair.dir, it)), File.mtime(File.join(pair.dir, it))] }, registry] }
    before = base.call
    simulated = pairs.synchronize(pair, paths: ["memory"], simulate: true)

    assert_equal [1, "a\n"], [simulated.status, File.read(File.join(@tree, "memory/a.md"))]
    assert_equal ["memory/a.md (would update a file with noupdate or noupdatepartial set)"],
      simulated.skipped.map { |path, reason| "#{path} (#{reason})" }
    assert_equal before, base.call
    refute_path_exists File.join(@state, "tmp")
    assert pairs.synchronize(pair, paths: ["memory"]).success?
    assert_equal "b\n", File.read(File.join(@tree, "memory/a.md"))
  end

  # T19 and E20: without its archives Unison would start from scratch and bring the deleted file back.
  def test_t19_missing_archives_stop_the_synchronization_before_unison
    pair = synchronized_pair_with_a_pending_deletion
    Dir.children(pair.dir).grep(ARCHIVE).each { File.delete(File.join(pair.dir, it)) }

    assert_recovery_needed(pair)
  end

  # A simulation that cannot copy the archives is an error of wt, before Unison, with no copy left.
  def test_a_simulation_that_cannot_copy_the_archives_stops_before_unison
    pair = synchronized_pair_with_a_pending_deletion
    log = File.read(File.join(pair.dir, "unison.log"))
    File.chmod(0o300, pair.dir)
    error = assert_raises(Wt::Error) { pairs.synchronize(pair, paths: ["memory"], simulate: true) }
    File.chmod(0o700, pair.dir)

    assert_equal 20, error.exit_code
    assert_includes error.message, "pair #{pair.id} (#{@tree}): cannot copy the archives for the simulation: "
    assert_equal log, File.read(File.join(pair.dir, "unison.log")), "Unison ran"
    refute_path_exists File.join(@state, "tmp")
  end

  # E35: Unison keeps the name of a root only up to its line break in the header of an archive, and
  # at the next run deletes the archive and starts from scratch: a deletion would come back.
  def test_a_root_with_a_line_break_is_refused_before_unison
    tree = add_worktree(@main, File.join(sandbox, "linked\ntree"), "--detach")
    write_file(@main, "memory/a.md", "a\n")
    pair = pairs.register(tree)

    [false, true].each do |simulate|
      error = assert_raises(Wt::Error) { pairs.synchronize(pair, paths: ["memory"], simulate:) }

      assert_equal 20, error.exit_code
      assert_equal "#{pair.worktree.gsub("\n", "\\n")}: wt does not synchronize a directory whose path contains a line break " \
                   "(Unison would lose its archives at every run)", error.message
      refute_path_exists File.join(tree, "memory")
      assert_equal %w[backup], Dir.children(pair.dir), "Unison ran"
      assert_nil registry["pairs"].first["archives"]
    end
  end

  # T19 and E21: an archive with other bytes is thrown away by Unison with exit status 0.
  def test_t19_corrupted_archives_stop_the_synchronization_before_unison
    pair = synchronized_pair_with_a_pending_deletion
    archive = File.join(pair.dir, Dir.children(pair.dir).grep(ARCHIVE).first)
    File.binwrite(archive, Random.bytes(40))

    assert_recovery_needed(pair)
  end

  # T19 and E26: Unison names its archives after the roots, so for a moved hub it finds none and
  # starts from scratch with exit status 0, bringing the deleted file back.
  def test_t19_a_moved_main_worktree_stops_the_synchronization_before_unison
    synchronized_pair_with_a_pending_deletion
    moved = File.join(sandbox, "moved")
    File.rename(@main, moved)
    git(moved, "worktree", "repair", @tree)
    @main = moved
    @state = File.join(moved, ".git", "unison")
    pair = pairs.find(@tree)

    assert_recovery_needed(pair)
  end

  def test_t19_archives_without_a_recorded_synchronization_stop_the_synchronization
    pair = synchronized_pair_with_a_pending_deletion
    data = registry
    data["pairs"].first["archives"] = nil
    File.write(File.join(@state, "state", "pairs.json"), JSON.generate(data))

    assert_recovery_needed(pair)
  end

  def test_t19_a_missing_pair_directory_and_an_invalid_registry_are_errors
    pair = pairs.register(@tree)
    FileUtils.rm_rf(pair.dir)
    error = assert_raises(Wt::Error) { pairs.synchronize(pair, paths: ["memory"]) }

    assert_includes error.message, "recovery needed"
    File.write(File.join(@state, "state", "pairs.json"), "{not json")
    error = assert_raises(Wt::Error) { pairs.find(@tree) }

    assert_includes error.message, "invalid registry"
  end

  # A registry with valid JSON and the wrong shape is a state error, never a backtrace.
  def test_t19_a_registry_with_the_wrong_shape_is_an_error
    path = File.join(@state, "state", "pairs.json")
    ['{"version":1,"pairs":null}', '{"version":1,"pairs":{}}', '{"version":1,"pairs":[1]}',
      '{"version":1,"pairs":[{"id":"x"}]}', '{"version":1,"pairs":[{"id":1,"worktree":"eA==","archives":null}]}',
      '{"version":1,"pairs":[{"id":"x","worktree":"eA==","archives":[]}]}',
      '{"version":1,"pairs":[{"id":"x","worktree":"eA==","archives":null,"hub":3}]}',
      '{"version":1,"pairs":[{"id":"x","worktree":"!!!","archives":null}]}'].each do |text|
      File.write(path, text)
      [-> { pairs.find(@tree) }, -> { pairs.register(@tree) }, -> { pairs.all }].each do |call|
        error = assert_raises(Wt::Error, text) { call.call }

        assert_equal 20, error.exit_code, text
        assert_includes error.message, "invalid registry", text
      end
    end
  end

  # T19: an I/O error is a Wt::Error with the reason, never a backtrace and never a half registration.
  def test_t19_an_unwritable_state_directory_is_an_error
    File.chmod(0o500, File.join(@state, "state"))
    error = assert_raises(Wt::Error) { pairs.register(@tree) }

    assert_equal 20, error.exit_code
    assert_includes error.message, "Permission denied"
    refute_path_exists marker
    assert_empty Dir.children(File.join(@state, "pairs")), "a failed registration leaves no pair directory"
  ensure
    File.chmod(0o700, File.join(@state, "state"))
  end

  # The real Unison, which saves its archives, with the exit status of another ending.
  StoppedUnison = Struct.new(:status) do
    def sync(**) = Wt::Unison.new.sync(**).with(status:)
  end

  # E25: Ctrl-C or the timeout of a hook stops Unison with 3 after it saved valid archives.
  def test_an_interrupted_run_does_not_block_the_next_one
    write_file(@main, "memory/a.md", "a\n")
    pair = pairs.register(@tree)
    pairs.synchronize(pair, paths: ["memory"])
    write_file(@main, "memory/b.md", "b\n")
    interrupted = Wt::Pairs.new(Wt::Repository.discover(@main), unison: StoppedUnison.new(3))

    assert_equal 3, interrupted.synchronize(pair, paths: ["memory"]).status
    assert pairs.synchronize(pair, paths: ["memory"]).success?
    assert_equal "b\n", File.read(File.join(@tree, "memory/b.md"))
  end

  # The Ctrl-C of a terminal reaches the whole process group: wt and Unison together; so does the
  # SIGTERM that stops a group. The driver does what wt sync will do: the INT handler of Ruby, then
  # one line and 130 for the Interrupt; a SIGTERM ends the process.
  CTRL_C_DRIVER = <<~RUBY
    trap("INT", "DEFAULT")
    require "wt"
    pairs = Wt::Pairs.new(Wt::Repository.discover(ARGV[0]))
    begin
      pairs.synchronize(pairs.find(ARGV[1]), paths: ["memory"])
    rescue Interrupt
      warn "wt: interrupted"
      exit 130
    end
  RUBY

  %w[INT TERM].each do |signal|
    define_method(:"test_a_sig#{signal.downcase}_to_wt_and_unison_during_the_propagation_leaves_the_pair_ready") do
      write_file(@main, "memory/a.md", "a\n")
      pair = pairs.register(@tree)
      pairs.synchronize(pair, paths: ["memory"])
      6000.times { write_file(@main, "memory/many/f#{it}.md", "#{it}\n") }
      err = File.join(sandbox, "driver.err")
      pid = Process.spawn(clean_env, RbConfig.ruby, "-I", File.join(ROOT, "lib"), "-e", CTRL_C_DRIVER, @main, @tree,
        pgroup: true, unsetenv_others: true, out: File::NULL, err:)
      # Unison fills a temporary directory, then renames it to memory/many at the end.
      memory = File.join(@tree, "memory")
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 20
      sleep 0.01 until propagating?(memory) || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      Process.kill(signal, -pid)
      _, status = Process.wait2(pid)

      if signal == "INT"
        assert_equal [130, "wt: interrupted\n"], [status.exitstatus, File.read(err)]
      else
        assert_equal [Signal.list["TERM"], ""], [status.termsig, File.read(err)]
      end
      assert pairs.synchronize(pair, paths: ["memory"]).success?
      assert_equal 6000, Dir.children(File.join(memory, "many")).size
    end
  end

  def propagating?(memory)
    Dir.children(memory).any? { it.start_with?(".unison.many") && Dir.children(File.join(memory, it)).size > 200 }
  rescue Errno::ENOENT
    false
  end

  # A signal while wt saves the fingerprint, after Unison ended with an exit status.
  class SignalledInSettle < Wt::Pairs
    def initialize(repository, signal)
      super(repository)
      @signal = signal
    end

    private

    def write_file(path, content)
      Process.kill(@signal, Process.pid) if path.end_with?("pairs.json")
      super
    end
  end

  %w[INT TERM].each do |signal|
    define_method(:"test_a_sig#{signal.downcase}_while_wt_saves_the_fingerprint_leaves_the_pair_ready") do
      write_file(@main, "memory/a.md", "a\n")
      pair = pairs.register(@tree)
      pairs.synchronize(pair, paths: ["memory"])
      write_file(@main, "memory/b.md", "b\n")
      signalled = SignalledInSettle.new(Wt::Repository.discover(@main), signal)

      assert_raises(SignalException) { signalled.synchronize(pair, paths: ["memory"]) }
      assert_equal "b\n", File.read(File.join(@tree, "memory/b.md"))
      assert pairs.synchronize(pair, paths: ["memory"]).success?
    end
  end

  # A Unison killed by a signal may have written its archives halfway: recovery.
  def test_a_unison_killed_by_a_signal_leaves_the_pair_to_recovery
    write_file(@main, "memory/a.md", "a\n")
    pair = pairs.register(@tree)
    pairs.synchronize(pair, paths: ["memory"])
    killed = Wt::Pairs.new(Wt::Repository.discover(@main), unison: StoppedUnison.new(nil))

    assert_nil killed.synchronize(pair, paths: ["memory"]).status
    assert_includes assert_raises(Wt::Error) { pairs.synchronize(pair, paths: ["memory"]) }.message, "recovery needed"
  end

  # E28: a Ctrl-C in the first milliseconds kills Unison before the first line of its log, and
  # before it reads the replicas. The pair stays ready (decision of 2026-12-12).
  def test_a_unison_killed_before_its_log_leaves_the_pair_ready
    write_file(@main, "memory/a.md", "a\n")
    pair = pairs.register(@tree)
    pairs.synchronize(pair, paths: ["memory"])
    write_file(@main, "memory/b.md", "b\n")
    killed = Wt::Pairs.new(Wt::Repository.discover(@main), unison: KilledEarly.new)

    assert_nil killed.synchronize(pair, paths: ["memory"]).status
    assert pairs.synchronize(pair, paths: ["memory"]).success?
    assert_equal "b\n", File.read(File.join(@tree, "memory/b.md"))
  end

  # Killed after the first line of its log: Unison may have written the replicas without the
  # archives (E28). The pair stays to recovery, even with the archives unchanged.
  def test_a_unison_killed_after_its_log_leaves_the_pair_to_recovery
    write_file(@main, "memory/a.md", "a\n")
    pair = pairs.register(@tree)
    pairs.synchronize(pair, paths: ["memory"])
    killed = Wt::Pairs.new(Wt::Repository.discover(@main), unison: KilledEarly.new(log: File.join(pair.dir, "unison.log")))

    assert_nil killed.synchronize(pair, paths: ["memory"]).status
    error = assert_raises(Wt::Error) { pairs.synchronize(pair, paths: ["memory"]) }

    assert_equal 20, error.exit_code
    assert_includes error.message, "killed without an exit status"
  end

  # A Unison that a signal killed before it touched the archives; with +log+, after the first line
  # of its log.
  class KilledEarly
    def initialize(log: nil) = @log = log

    def sync(**)
      File.write(@log, "\nUnison 2.54.0 (ocaml 5.4.1) log started\n", mode: "a") if @log
      Wt::Unison::Result.new(status: nil, complete: false, aborted: false, skipped: [], failed: [],
        indeterminate: false, diagnostic: "")
    end
  end

  # A hook may start wt in a directory that is gone: Unison cannot read the current directory there.
  def test_the_engine_in_a_removed_directory
    write_file(@main, "memory/a.md", "a\n")

    code, out, err = in_a_removed_directory(File.join(sandbox, "gone"), RbConfig.ruby, "-I", File.join(ROOT, "lib"),
      "-e", ENGINE_DRIVER, @main, @tree)

    assert_equal [0, ""], [code, err]
    assert_equal out, File.read(marker)
    assert_equal "a\n", File.read(File.join(@tree, "memory/a.md"))
  end

  # E22: confirmbigdel does not change the archives, so the pair is not blocked afterwards.
  def test_an_aborted_run_does_not_block_the_next_one
    write_file(@main, "memory/a.md", "a\n")
    pair = pairs.register(@tree)
    pairs.synchronize(pair, paths: ["memory"])
    File.delete(File.join(@tree, "memory/a.md"))

    assert_equal 3, pairs.synchronize(pair, paths: ["memory"]).status
    write_file(@tree, "memory/a.md", "a\n")

    assert pairs.synchronize(pair, paths: ["memory"]).success?
  end

  # The engine as wt sync will run it: the encoding of exe/wt, no locale, the paths from the command
  # line, and the Git variables of another checkout inherited from a hook (E15).
  ENGINE_DRIVER = <<~RUBY
    Encoding.default_external = Encoding::UTF_8
    require "wt"
    main, tree = ARGV
    pairs = Wt::Pairs.new(Wt::Repository.discover(main))
    pair = pairs.register(tree)
    abort "find" unless pairs.find(tree) == pair
    abort "synchronize" unless pairs.synchronize(pair, paths: ["memory"]).success?
    puts pair.id
  RUBY

  %i[non_ascii not_utf8 space].each do |name|
    define_method(:"test_the_engine_without_locale_and_with_inherited_git_variables_in_the_#{name}_case") do
      hostile = hostile_case(name)
      assert_equal 0, wt("init", dir: hostile.main).first
      write_file(hostile.main, "memory/a.md", "a\n")
      other = create_repo("other")
      before = snapshot(other)
      env = {"GIT_DIR" => File.join(other, ".git"), "GIT_WORK_TREE" => other}

      code, out, err = run_clean(RbConfig.ruby, "-I", File.join(ROOT, "lib"), "-e", ENGINE_DRIVER, hostile.main,
        hostile.dir, dir: hostile.dir, env:)

      assert_equal [0, ""], [code, err]
      assert_equal "a\n", File.read(File.join(hostile.dir, "memory/a.md"))
      assert_equal out, File.read(File.join(git(hostile.dir, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id"))
      assert_equal before, snapshot(other)
    end
  end

  # The paths of the repository and of the worktree in the hostile shapes of HostilePaths.
  HostilePaths::NAMES.reject { %i[submodule removed_cwd].include?(it) }.each do |name|
    define_method(:"test_registration_and_synchronization_in_the_#{name}_case") do
      hostile = hostile_case(name)
      tree = (hostile.dir == hostile.main) ? add_worktree(hostile.main, "#{hostile.main} tree", "--detach") : hostile.dir
      assert_equal 0, wt("init", dir: hostile.main).first
      repository = Wt::Repository.discover(hostile.main)
      write_file(hostile.main, "memory/a.md", "a\n")
      registry = Wt::Pairs.new(repository)

      pair = registry.register(tree)

      assert_equal pair, registry.find(tree)
      if hostile.unison_refusal
        error = assert_raises(Wt::Error) { registry.synchronize(pair, paths: ["memory"]) }

        assert_includes error.message, hostile.unison_refusal
        refute_path_exists File.join(tree, "memory")
        next
      end

      assert registry.synchronize(pair, paths: ["memory"]).success?
      assert_equal "a\n", File.read(File.join(tree, "memory/a.md"))
    end
  end

  private

  def synchronized_pair_with_a_pending_deletion
    write_file(@main, "memory/keep.md", "keep\n")
    write_file(@main, "memory/gone.md", "gone\n")
    pair = pairs.register(@tree)

    assert pairs.synchronize(pair, paths: ["memory"]).success?
    File.delete(File.join(@tree, "memory/gone.md"))
    pair
  end

  # The simulation checks the fingerprint of its copy of the archives (E34): it stops as well, and
  # leaves no copy behind. Making and removing the copy changes only the date of .git/unison.
  def assert_recovery_needed(pair)
    log = File.join(pair.dir, "unison.log")
    state = ->(simulate) { [simulate ? snapshot(@main).except(".git/unison") : snapshot(@main), snapshot(@tree), (File.read(log) if File.exist?(log))] }
    [false, true].each do |simulate|
      before = state.call(simulate)
      error = assert_raises(Wt::Error) { pairs.synchronize(pair, paths: ["memory"], simulate:) }

      assert_equal 20, error.exit_code
      assert_includes error.message, "recovery needed"
      assert_equal before, state.call(simulate), "Unison ran"
      refute_path_exists File.join(@tree, "memory/gone.md")
      refute_path_exists File.join(@state, "tmp")
    end
  end
end
