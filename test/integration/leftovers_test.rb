# frozen_string_literal: true

require "test_helper"
require "json"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/conflict_entries"

# The leftovers of an interrupted merge (ICH-741; WT_PLAN.md, sections 7 and 14, E7 and E44): every
# command that runs Unison moves them out of the replicas first, into
# .git/unison/state/merge-leftovers/, and `wt status` and `wt sync --dry-run` list them. Real Git
# worktrees and the real Unison; every wt runs as WtCommand starts it.
class MergeLeftoversTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include ConflictEntries

  SHARED = %w[CLAUDE.md handoff.md memory].freeze
  CONFLICT_MESSAGE = "wt: unresolved conflict: the conflicting paths were left as they are\n"
  FOLDER = /\A\d{8}T\d{6}Z-\h{8}\z/
  TIME = /\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\z/

  def setup
    @main = create_repo("repo")
    assert_equal 0, wt("init", dir: @main).first
    @tree = add_worktree(@main, File.join(sandbox, "tree"), "--detach")
    @state = File.join(@main, ".git", "unison")
  end

  def teardown
    stop_processes if @wt
    assert_empty Dir.children(home), "a command wrote in HOME"
  ensure
    super
  end

  def sync(*args, dir: @tree) = wt("sync", *args, dir:)

  def tree(name) = add_worktree(@main, File.join(sandbox, name), "--detach")

  def read(dir, relative) = File.binread(File.join(dir, relative))

  def pair_id(tree = @tree) = File.read(File.join(git(tree, "rev-parse", "--absolute-git-dir").chomp, "wt-pair-id")).chomp

  def pair_dir(tree = @tree) = File.join(@state, "pairs", pair_id(tree))

  def log_size(tree = @tree) = File.size?(File.join(pair_dir(tree), "unison.log")).to_i

  def leftovers_dir = File.join(@state, "state", "merge-leftovers")

  def folders = Dir.exist?(leftovers_dir) ? Dir.children(leftovers_dir).sort : []

  # The files of Unison in a replica, as Unison names them next to a file (E44).
  def unison_files(dir) = Dir.glob("**/.unison.*", File::FNM_DOTMATCH, base: dir).sort

  def leftover_lines(out) = out.lines(chomp: true).grep(/\A\[LEFTOVER\] /)

  # The runs of the merge helper left in the state: every command removes them before it ends.
  def merge_runs = Dir.glob(File.join(@state, "pairs", "*", "merge-*"))

  # Nine numbered lines, with the line at every index of +changes+ replaced.
  def lines(changes = {})
    content = (1..9).map { "line #{it}\n" }
    changes.each { |index, text| content[index] = text }
    content.join
  end

  # The hub holds +files+ and a `wt sync --all` registers every linked worktree with them.
  def synchronized(files = {"memory/a.md" => "a\n"})
    files.each { |relative, content| write_file(@main, relative, content) }
    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
  end

  # Type, mode, modification time and content of every shared entry of +dir+, directories included.
  def shared(dir)
    SHARED.each_with_object({}) do |path, entries|
      full = File.join(dir, path)
      next unless File.symlink?(full) || File.exist?(full)

      stat = File.lstat(full)
      entries[path] = [stat.ftype, stat.mode, stat.mtime, (Digest::SHA256.file(full).hexdigest if stat.file?)]
      snapshot(full).each { |entry, value| entries["#{path}/#{entry}"] = value } if stat.directory?
    end
  end

  # The [LEFTOVER] line of +path+ of the replica +root+ (as the report names it) says where it went:
  # a private folder of its own, with the metadata and the leftover as it was. Returns the folder.
  def assert_moved(out, root, path, content, shown: root)
    prefix = "[LEFTOVER] #{shown}: #{path} moved to ".b
    line = out.b.lines(chomp: true).find { it.start_with?(prefix) }

    assert line, "no line for #{path} of #{root} in:\n#{out}"
    folder = line.delete_prefix(prefix).force_encoding(Encoding::UTF_8)

    assert_equal leftovers_dir, File.dirname(folder)
    assert_match FOLDER, File.basename(folder)
    assert_equal [0o700, 0o600, 0o600],
      [folder, File.join(folder, "metadata.json"), File.join(folder, "file")].map { File.lstat(it).mode & 0o777 }
    data = JSON.parse(File.read(File.join(folder, "metadata.json")))

    assert_equal [1, root.b, path.b], [data["version"], data["root"].unpack1("m0"), data["path"].unpack1("m0")]
    assert_match TIME, data["time"]
    assert_equal content.b, File.binread(File.join(folder, "file"))
    refute_path_exists File.join(root, path)
    folder
  end

  # The [LEFTOVER] line of a leftover that a simulation found and left where it is.
  def listed(root, path) = "[LEFTOVER] #{root}: #{path}; wt sync moves it"

  # The children of process +pid+ (Linux).
  def children(pid)
    Dir.glob("/proc/#{pid}/task/*/children").flat_map { File.read(it).split.map(&:to_i) }
  rescue Errno::ENOENT, Errno::ESRCH
    []
  end

  def command_name(pid)
    File.read("/proc/#{pid}/comm").chomp
  rescue Errno::ENOENT, Errno::ESRCH
    nil
  end

  def command_line(pid)
    File.binread("/proc/#{pid}/cmdline").tr("\0", " ")
  rescue Errno::ENOENT, Errno::ESRCH
    nil
  end

  # The pids of the merge helpers alive in this sandbox: Unison starts them in the directory of the pair.
  def helpers
    Dir.glob("/proc/[0-9]*").select do |proc|
      File.binread(File.join(proc, "cmdline")).include?("merge-helper") &&
        File.readlink(File.join(proc, "cwd")).start_with?(sandbox)
    rescue Errno::ENOENT, Errno::ESRCH, Errno::EACCES
      false
    end.map { File.basename(it).to_i }
  end

  def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # Waits up to +seconds+ for the block to be true.
  def wait_until(seconds, message)
    deadline = monotonic + seconds
    until yield
      flunk message if monotonic > deadline
      sleep 0.002
    end
  end

  # The pairs of first and second share two files that the hub and first changed on distinct lines:
  # Unison runs the helper, a Ruby process, for each of them. The wt of first starts with
  # merge_pause.rb: the helper of +path+ stops +at+ "start" or "merge" (merge_pause_helper.rb) until
  # #release, so the test acts at a known point of a real merge. +args+ go to `wt sync`.
  def interrupted_setup(at, path, *args)
    needs_ruby "it loads Ruby code into wt"
    @first = tree("first")
    @second = tree("second")
    @names = %w[memory/f01.md memory/f02.md]
    synchronized(@names.to_h { [it, lines] })
    @first_dir = pair_dir(@first)
    @names.each do |name|
      write_file(@main, name, lines(0 => "hub\n"))
      write_file(@first, name, lines(8 => "worktree\n"))
    end
    @pause = File.join(sandbox, "pause")
    Dir.mkdir(@pause)
    @out_file = File.join(sandbox, "sync.out")
    env = clean_env.merge("WT_TEST_PAUSE_DIR" => @pause, "WT_TEST_PAUSE_AT" => at, "WT_TEST_PAUSE_PATH" => path)
    @wt = Process.spawn(env, *paused_wt_command("sync", *args), chdir: @first, unsetenv_others: true, out: @out_file, err: [:child, :out])
  end

  # The command of WtCommand#wt_command with the patch that pauses a merge helper, after the
  # measurement of the coverage.
  def paused_wt_command(*args)
    [RbConfig.ruby, *WtCommand::COVERAGE_OPTIONS, "-I", File.join(WtCommand::ROOT, "lib"),
      "-r", File.join(WtCommand::ROOT, "test", "support", "merge_pause.rb"), File.join(WtCommand::ROOT, "exe", "wt"), *args]
  end

  # Waits for the helper to stop at its point and returns the pid of the Unison that runs it.
  def paused_unison
    paused = File.join(@pause, "paused")
    wait_until(60, "no helper paused in 60 seconds") do
      flunk "wt ended before the helper paused: #{File.read(@out_file)}" if Process.wait(@wt, Process::WNOHANG)
      File.exist?(paused)
    end
    unison = children(@wt).find { command_name(it) == "unison" }

    assert unison, "no Unison runs the paused helper"
    unison
  end

  def release = File.write(File.join(@pause, "release"), "")

  # Whether a helper recorded a clean merge of +path+ in a run of the pair of first. A record is a
  # folder renamed into place once complete (MergeRun).
  def merged?(path)
    Dir.glob(File.join(@first_dir, "merge-*", "*", "record.json")).any? do
      data = JSON.parse(File.read(it))
      data["kind"] == "merged" && data["path"].unpack1("m0") == path
    end
  end

  # Waits for wt to open the lock of its run of the pair of first: wt read the records of the
  # helpers, and waits for the helpers that still hold the lock (MergeRun#locked).
  def wait_for_the_run_lock
    wait_until(60, "wt did not open the lock of its run") do
      Dir.glob(File.join(@first_dir, "merge-*", "lock")).any? { open_by?(@wt, it) }
    end
  end

  # A test that failed halfway leaves no process behind: wt, its Unison and the helpers, maybe stopped.
  def stop_processes
    [*children(@wt), *helpers, @wt].each do |pid|
      Process.kill("KILL", pid)
    rescue Errno::ESRCH
      nil
    end
    Process.wait(@wt)
  rescue Errno::ECHILD
    nil
  end

  # Waits for wt up to 60 seconds and returns its exit status and output.
  def wt_result
    status = nil
    wait_until(60, "wt still running after 60 seconds") { status = Process.wait2(@wt, Process::WNOHANG)&.last }
    [status.exitstatus, File.read(@out_file)]
  ensure
    if status.nil?
      Process.kill("KILL", @wt)
      Process.wait(@wt)
    end
  end

  # The originals: each file is the version of its side, or the merge that Unison published; the
  # file of the interrupted merge is the version of its side. No file of Unison is in a worktree.
  def assert_originals(caught)
    merged = lines(0 => "hub\n", 8 => "worktree\n")
    @names.each do |name|
      assert_includes [lines(0 => "hub\n"), merged], read(@main, name), name
      assert_includes [lines(8 => "worktree\n"), merged], read(@first, name), name
    end
    assert_equal [lines(0 => "hub\n"), lines(8 => "worktree\n")], [read(@main, caught), read(@first, caught)]
    [@first, @second].each { assert_empty unison_files(it), it }
  end

  # The next command, in second, moves the leftovers of the hub before any run: none reaches second.
  def assert_second_moves(found)
    contents = found.to_h { [it, read(@main, it)] }
    code, out, err = sync(dir: @second)

    assert_equal [0, ""], [code, err], out
    contents.each { |path, content| assert_moved(out, @main, path, content) }
    assert_equal found.size, leftover_lines(out).size, out
    assert_equal found.size, folders.size
    [@main, @first, @second].each { assert_empty unison_files(it), it }
    @names.each { assert_equal read(@main, it), read(@second, it), it }
  end

  # T26: Unison killed with kill -9 while the helper merges, after the helper took the shared flock of
  # its run. The helper of the first file stops there; the test lets it go after the death of Unison,
  # once wt read the records of the run and waits for the helper: it writes NEW after it (E44).
  def test_t26_a_unison_killed_while_the_helper_merges_leaves_the_originals_and_no_leftover_reaches_a_worktree
    caught = "memory/f01.md"
    interrupted_setup("merge", caught)
    Process.kill("KILL", paused_unison)
    first_log = log_size(@first)
    wait_for_the_run_lock

    # wt waits for the helper that Unison left: it ends only after it.
    assert_nil Process.wait(@wt, Process::WNOHANG), "wt ended while the helper was still running"
    release
    code, output = wt_result

    assert_equal 20, code, output
    assert_includes output, "Unison was killed by a signal"
    assert_empty merge_runs
    wait_until(5, "the helper did not end") { helpers.empty? }
    assert_originals(caught)
    # The helper wrote NEW after the death of Unison (E44): it is a leftover too.
    found = unison_files(@main)
    leftovers = %w[merge1 merge2 mergearch mergenew1].map { caught.sub("memory/", "memory/.unison.#{it}-") }

    assert_equal leftovers.sort, found
    assert_equal lines(0 => "hub\n", 8 => "worktree\n"), read(@main, leftovers.last)
    assert_second_moves(found)

    # The pair of first is in recovery: Unison does not run for it.
    code, out, = sync(dir: @first)

    assert_equal 20, code, out
    assert_includes out, "[ERROR] #{@first}: pair #{pair_id(@first)} (#{@first}): the last run of Unison was killed " \
                         "without an exit status; recovery needed, nothing was synchronized"
    code, out, = wt("sync", "--all", dir: @main)

    assert_equal 20, code, out
    assert_includes out, "[ERROR] #{@first}: pair #{pair_id(@first)} (#{@first}): the last run of Unison was killed"
    assert_empty leftover_lines(out)
    assert_equal first_log, log_size(@first)

    # wt attach: a union, where a file that differs is a conflict without a base.
    before = @names.to_h { [it, [read(@main, it), read(@first, it)]] }
    code, out, err = wt("attach", @first, dir: @main)
    differing = before.reject { |_, (hub, worktree)| hub == worktree }.keys

    assert_equal [10, CONFLICT_MESSAGE], [code, err], out
    assert_includes differing, caught
    differing.each { assert_includes out, "[CONFLICT] #{@first}: #{it} (no common base)\n" }
    assert_equal differing.size, out.scan("[CONFLICT] ").size, out
    assert_equal before, @names.to_h { [it, [read(@main, it), read(@first, it)]] }
    [@main, @first, @second].each { assert_empty unison_files(it), it }
    assert_equal found.size, folders.size
    assert_empty merge_runs
  end

  # T26, the other moment: Unison killed after it wrote the files of a merge and started the helper,
  # before the helper takes the shared flock of its run (the start of Ruby). wt cannot wait for a
  # helper that holds no lock yet, so it may still be alive when wt ends: it finds the run gone, or
  # its lock no longer at its path, and writes nothing (MergeRun#locked). The helper of the first file
  # stops before it opens the lock, and the test lets it go after the end of wt.
  def test_t26_a_unison_killed_before_the_helper_takes_its_lock_leaves_a_helper_that_writes_nothing
    caught = "memory/f01.md"
    interrupted_setup("start", caught)
    Process.kill("KILL", paused_unison)
    code, output = wt_result
    found = unison_files(@main)

    assert_equal 20, code, output
    assert_includes output, "Unison was killed by a signal"
    assert_empty merge_runs
    release
    wait_until(5, "the helper did not end") { helpers.empty? }
    assert_equal found, unison_files(@main), "a helper wrote in the hub after the end of wt"
    assert_originals(caught)
    assert_includes found, caught.sub("memory/", "memory/.unison.merge1-")
    assert_includes found, caught.sub("memory/", "memory/.unison.merge2-")
    assert(found.all? { it.start_with?("memory/.unison.merge") }, found.inspect)
    refute_includes found, caught.sub("memory/", "memory/.unison.mergenew1-")
    assert_second_moves(found)
  end

  # T26 after a clean merge: Unison killed while the helper of the second file merges. A clean merge
  # makes wt run Unison again (E44), but not after a Unison that was killed: the run again would move
  # the leftovers while the helper still writes (decision of the user of 2026-12-16). wt waits for the
  # helper, leaves the leftovers where they are, and the next command moves them.
  def test_t26_a_unison_killed_after_a_clean_merge_is_not_run_again
    caught = "memory/f02.md"
    interrupted_setup("merge", caught)
    unison = paused_unison
    # The clean merge that would make wt run Unison again is recorded before the kill.
    wait_until(5, "no clean merge of memory/f01.md recorded before the kill") { merged?("memory/f01.md") }
    Process.kill("KILL", unison)
    wait_for_the_run_lock
    leftovers = %w[merge1 merge2 mergearch].map { caught.sub("memory/", "memory/.unison.#{it}-") }

    assert_empty(leftovers - unison_files(@main), "the leftovers left the hub while the helper still runs")
    assert_empty folders
    release
    code, output = wt_result

    assert_equal 20, code, output
    assert_includes output, "Unison was killed by a signal"
    assert_empty leftover_lines(output)
    assert_empty merge_runs
    wait_until(5, "the helper did not end") { helpers.empty? }
    assert_originals(caught)
    found = unison_files(@main)

    assert_equal [*leftovers, caught.sub("memory/", "memory/.unison.mergenew1-")].sort, found
    assert_second_moves(found)
  end

  # T26 with --all: Unison of the pair of first killed while a helper merges, and lock_timeout_seconds
  # runs out before the helper ends. The helper may still write in the hub (section 7), so no other
  # pair of the command runs: none moves the leftovers of the hub or runs Unison on it, and each one
  # has the error of the helper as its last result. The next command moves the leftovers.
  def test_t26_sync_all_runs_no_other_pair_while_a_helper_of_an_interrupted_run_still_runs
    config = File.join(@state, "config.yml")
    File.write(config, File.read(config).sub(/^lock_timeout_seconds: .*$/, "lock_timeout_seconds: 0"))
    caught = "memory/f02.md"
    interrupted_setup("merge", caught, "--all")
    second = @names.to_h { [it, read(@second, it)] }
    Process.kill("KILL", paused_unison)
    code, output = wt_result
    leftovers = %w[merge1 merge2 mergearch].map { caught.sub("memory/", "memory/.unison.#{it}-") }

    assert_equal 20, code, output
    [@first, @second, @tree].each do |tree|
      assert_match(/^\[ERROR\] #{Regexp.escape(tree)}: a merge helper of an interrupted run is still running in /, output)
    end
    assert_empty leftover_lines(output)
    assert_empty(leftovers - unison_files(@main), "the leftovers left the hub while the helper still runs")
    assert_equal second, @names.to_h { [it, read(@second, it)] }
    [@second, @tree].each do |tree|
      assert_equal "error", JSON.parse(File.read(File.join(@state, "state", "results.json")))["pairs"][pair_id(tree)]["outcome"]
    end
    release
    wait_until(5, "the helper did not end") { helpers.empty? }
    assert_second_moves(unison_files(@main))
  end

  # A pair in recovery comes back with `wt attach`, which moves the leftovers of both replicas
  # before the union.
  def test_wt_attach_of_a_pair_in_recovery_moves_the_leftovers_before_the_union
    synchronized("memory/a.md" => lines)
    Dir.glob(File.join(pair_dir, "ar*")).each { File.delete(it) }
    write_file(@main, "memory/a.md", lines(0 => "hub\n"))
    assert_equal 20, sync.first
    write_file(@main, "memory/.unison.merge1-a.md", "hub leftover\n")
    write_file(@tree, "memory/.unison.merge2-a.md", "tree leftover\n")

    code, out, err = wt("attach", @tree, dir: @main)

    assert_equal [10, CONFLICT_MESSAGE], [code, err], out
    assert_moved(out, @main, "memory/.unison.merge1-a.md", "hub leftover\n")
    assert_moved(out, @tree, "memory/.unison.merge2-a.md", "tree leftover\n")
    assert_includes out, "[CONFLICT] #{@tree}: memory/a.md (no common base)\n"
    [@main, @tree].each { assert_empty unison_files(it), it }
  end

  # A leftover that an older wt propagated is in both replicas: both leave.
  def test_a_leftover_already_in_the_worktree_leaves_both_replicas
    synchronized
    write_file(@main, "memory/.unison.merge1-a.md", "hub\n")
    write_file(@tree, "memory/.unison.merge1-a.md", "hub\n")

    code, out, err = sync

    assert_equal [0, ""], [code, err], out
    hub = assert_moved(out, @main, "memory/.unison.merge1-a.md", "hub\n")
    worktree = assert_moved(out, @tree, "memory/.unison.merge1-a.md", "hub\n")

    refute_equal hub, worktree
    assert_equal 2, leftover_lines(out).size
    [@main, @tree].each { assert_empty unison_files(it), it }
  end

  # A worktree inside the hub is named relative to it, as in the other lines.
  def test_a_worktree_inside_the_hub_is_named_relative_to_it
    inside = add_worktree(@main, File.join(@main, "trees", "inside"), "--detach")
    synchronized
    write_file(inside, "memory/.unison.merge2-a.md", "tree\n")

    code, out, err = sync(dir: inside)

    assert_equal [0, ""], [code, err], out
    assert_moved(out, inside, "memory/.unison.merge2-a.md", "tree\n", shown: "trees/inside")
    assert_includes out, "[OK] trees/inside: synchronization complete\n"
  end

  # The move does not change the exit code; --quiet leaves the line out, and the JSON has it.
  def test_a_leftover_of_the_hub_moves_while_another_worktree_synchronizes
    synchronized("memory/a.md" => "a\n")
    write_file(@main, "memory/.unison.merge1-a.md", "hub\n")
    write_file(@tree, "memory/b.md", "b\n")

    code, out, err = sync

    assert_equal [0, ""], [code, err]
    folder = assert_moved(out, @main, "memory/.unison.merge1-a.md", "hub\n")

    assert_equal ["[LEFTOVER] #{@main}: memory/.unison.merge1-a.md moved to #{folder}",
      "[OK] #{@tree}: synchronization complete"], out.lines(chomp: true)
    assert_equal "b\n", read(@main, "memory/b.md")
    write_file(@main, "memory/.unison.merge2-a.md", "tree\n")

    code, out, err = sync("--quiet")

    assert_equal [0, "", ""], [code, out, err]
    assert_equal 2, folders.size
    refute_path_exists File.join(@tree, "memory/.unison.merge2-a.md")
    write_file(@main, "memory/.unison.mergearch-a.md", "base\n")

    code, out, err = sync("--json")

    assert_equal [0, ""], [code, err]
    document = JSON.parse(out)

    assert_equal [true, 0], document.values_at("ok", "code")
    assert_equal [[@main, "memory/.unison.mergearch-a.md"]], document["leftovers"].map { it.values_at("root", "path") }
    moved = document.dig("leftovers", 0, "moved_to")

    assert_equal [leftovers_dir, "base\n"], [File.dirname(moved), File.read(File.join(moved, "file"))]
    assert_equal 3, folders.size
  end

  def test_two_leftovers_with_the_same_name_in_two_commands_get_two_folders
    synchronized
    write_file(@main, "memory/.unison.merge1-a.md", "first\n")
    code, first, = sync

    assert_equal 0, code, first
    write_file(@main, "memory/.unison.merge1-a.md", "second\n")
    code, second, = sync

    assert_equal 0, code, second
    one = assert_moved(first, @main, "memory/.unison.merge1-a.md", "first\n")
    two = assert_moved(second, @main, "memory/.unison.merge1-a.md", "second\n")

    refute_equal one, two
    assert_equal 2, folders.size
  end

  # A leftover that cannot move stops Unison: it would propagate it. The leftover of the hub stops
  # the command at the check; the one of the worktree stops its pair.
  def test_a_leftover_of_the_hub_that_cannot_move_stops_the_command
    synchronized
    stuck = write_file(@main, "memory/sub/.unison.merge1-a.md", "stuck\n")
    write_file(@main, "memory/b.md", "b\n")
    File.chmod(0o555, File.dirname(stuck))
    log = log_size

    code, out, err = sync

    assert_equal [20, ""], [code, out]
    assert_match(/\Awt: cannot move the leftover of an interrupted merge #{Regexp.escape(stuck)} out of the replica: Permission denied @ .*; Unison did not run, or it would propagate it\n\z/, err)
    assert_equal log, log_size
    assert_equal "stuck\n", File.read(stuck)
    refute_path_exists File.join(@tree, "memory/sub")
    refute_path_exists File.join(@tree, "memory/b.md")
    code, out, = wt("sync", "--all", dir: @main)

    assert_equal 20, code, out
    assert_equal log, log_size

    File.chmod(0o755, File.dirname(stuck))
    code, out, err = sync

    assert_equal [0, ""], [code, err], out
    assert_moved(out, @main, "memory/sub/.unison.merge1-a.md", "stuck\n")
    assert_equal "b\n", read(@tree, "memory/b.md")
    assert_empty unison_files(@tree)
  end

  def test_a_leftover_of_the_worktree_that_cannot_move_stops_its_pair
    synchronized
    stuck = write_file(@tree, "memory/sub/.unison.merge2-a.md", "stuck\n")
    write_file(@main, "memory/b.md", "b\n")
    File.chmod(0o555, File.dirname(stuck))
    log = log_size

    code, out, err = sync

    assert_equal [20, "wt: synchronization failed\n"], [code, err]
    assert_match(/\A\[ERROR\] #{Regexp.escape(@tree)}: cannot move the leftover of an interrupted merge #{Regexp.escape(stuck)} out of the replica: Permission denied @ .*; Unison did not run, or it would propagate it\n\z/, out)
    assert_equal log, log_size
    assert_equal "stuck\n", File.read(stuck)
    refute_path_exists File.join(@main, "memory/sub")
    refute_path_exists File.join(@tree, "memory/b.md")

    File.chmod(0o755, File.dirname(stuck))
    code, out, err = sync

    assert_equal [0, ""], [code, err], out
    assert_moved(out, @tree, "memory/sub/.unison.merge2-a.md", "stuck\n")
    assert_equal "b\n", read(@tree, "memory/b.md")
    assert_empty unison_files(@main)
  end

  # `wt status` and `wt sync --dry-run` list the leftovers of both replicas and move nothing.
  def test_status_and_dry_run_list_the_leftovers_and_move_nothing
    synchronized
    write_file(@main, "memory/.unison.merge1-a.md", "hub\n")
    write_file(@tree, "memory/.unison.merge2-a.md", "tree\n")
    replicas = -> { [shared(@main), shared(@tree), snapshot(@state).except(".")] }
    before = replicas.call
    expected = [listed(@main, "memory/.unison.merge1-a.md"), listed(@tree, "memory/.unison.merge2-a.md")]
    json = [{"root" => @main, "path" => "memory/.unison.merge1-a.md", "moved_to" => nil},
      {"root" => @tree, "path" => "memory/.unison.merge2-a.md", "moved_to" => nil}]

    [wt("status", dir: @main), sync("--dry-run")].each do |code, out, err|
      assert_equal [0, ""], [code, err], out
      assert_equal expected, leftover_lines(out), out
      # wt sync moves them before Unison: they are not changes that it would propagate.
      refute_includes out, "[PENDING]", out
    end
    [wt("status", "--json", dir: @main), sync("--dry-run", "--json")].each do |code, out, err|
      assert_equal [0, ""], [code, err], out
      assert_equal json, JSON.parse(out)["leftovers"]
    end
    [wt("status", "--quiet", dir: @main), sync("--dry-run", "--quiet")].each do |code, out, err|
      assert_equal [0, ""], [code, err], out
      assert_empty leftover_lines(out)
    end
    assert_equal before, replicas.call
    assert_empty folders
  end

  # A simulation lists the leftover of a worktree that D14 leaves unregistered too. wt sync does not
  # touch that worktree: wt attach moves the leftover before Unison (decision of the user of 2026-12-15).
  def test_status_and_dry_run_list_the_leftover_of_an_unregistered_worktree
    synchronized
    third = tree("third")
    write_file(third, "memory/.unison.merge1-x.md", "third\n")
    replicas = -> { [shared(@main), shared(@tree), shared(third), snapshot(@state).except(".")] }
    before = replicas.call
    line = "[LEFTOVER] #{third}: memory/.unison.merge1-x.md; wt attach moves it"

    [wt("status", dir: @main), wt("sync", "--all", "--dry-run", dir: @main), sync("--dry-run", dir: third)].each do |code, out, err|
      assert_equal [10, "wt: a worktree with its own shared files is not registered: run 'wt attach' for it\n"], [code, err], out
      assert_equal [line], leftover_lines(out), out
      assert_includes out, "[UNREGISTERED] #{third}: ", out
    end
    [wt("status", "--json", dir: @main), sync("--dry-run", "--json", dir: third)].each do |_, out, _|
      assert_equal [{"root" => third, "path" => "memory/.unison.merge1-x.md", "moved_to" => nil}], JSON.parse(out)["leftovers"]
    end
    assert_equal before, replicas.call
    assert_empty folders

    code, out, err = wt("attach", dir: third)

    assert_equal [0, ""], [code, err], out
    assert_moved(out, third, "memory/.unison.merge1-x.md", "third\n")
    assert_equal "a\n", read(third, "memory/a.md")
  end

  # An empty leftover directory is no difference for D14: the simulation would register the worktree,
  # and lists the leftover that wt sync moves before the first run of the new pair.
  def test_dry_run_lists_the_leftover_of_a_worktree_it_would_register
    synchronized
    third = tree("third")
    FileUtils.mkdir_p(File.join(third, "memory/.unison.merge1-d"))

    code, out, err = wt("sync", "--all", "--dry-run", dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_includes out, "[PENDING] #{third}: create memory/a.md\n"
    assert_equal [listed(third, "memory/.unison.merge1-d")], leftover_lines(out), out
    assert_empty folders

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_includes out, "[REGISTERED] #{third}: new pair "
    line = leftover_lines(out).first.to_s

    assert line.start_with?("[LEFTOVER] #{third}: memory/.unison.merge1-d moved to #{leftovers_dir}/"), out
    assert_empty unison_files(third)
  end

  # D14: a linked worktree without a pair and without files of its own is registered by itself. The
  # leftover of the hub leaves before the check, and does not reach it.
  def test_an_unregistered_worktree_without_files_is_registered_without_the_leftover
    synchronized
    third = tree("third")
    write_file(@main, "memory/.unison.merge1-a.md", "hub\n")

    # The simulation does not copy the leftover either.
    code, out, = wt("sync", "--all", "--dry-run", dir: @main)

    assert_equal 0, code, out
    assert_includes out, "[PENDING] #{third}: create memory/a.md\n"
    refute_includes out, "create memory/.unison.merge1-a.md", out

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_moved(out, @main, "memory/.unison.merge1-a.md", "hub\n")
    assert_includes out, "[REGISTERED] #{third}: new pair "
    assert_equal "a\n", read(third, "memory/a.md")
    [@main, @tree, third].each { assert_empty unison_files(it), it }
  end

  # A shared file with a name of 248 bytes, legal, has no sibling leftover: with the prefix the name
  # would be too long for the file system. Its change on one side propagates, with the merge off too.
  def test_a_shared_file_with_a_long_name_propagates_a_change_on_one_side
    long = "n" * 248
    File.write(File.join(@state, "config.yml"), "version: 1\npaths: [#{long}]\nauto_merge_text: false\n")
    synchronized(long => "hub\n")
    write_file(@main, long, "hub, changed\n")

    code, out, err = sync

    assert_equal [0, ""], [code, err], out
    assert_equal "hub, changed\n", read(@tree, long)
  end

  # Next to a shared file only the exact names of Unison move, and never a file that Git tracks.
  def test_the_siblings_of_a_shared_file_move_unless_git_tracks_them
    commit_file(@main, ".unison.merge2-CLAUDE.md", "tracked\n")
    synchronized("CLAUDE.md" => "rules\n", "handoff.md" => "next\n")
    write_file(@main, ".unison.merge1-CLAUDE.md", "hub\n")
    write_file(@main, ".unison.mergearch-handoff.md", "base\n")
    write_file(@main, ".unison.mergeX-CLAUDE.md", "not a leftover\n")

    code, out, err = sync

    assert_equal [0, ""], [code, err], out
    assert_moved(out, @main, ".unison.merge1-CLAUDE.md", "hub\n")
    assert_moved(out, @main, ".unison.mergearch-handoff.md", "base\n")
    assert_equal 2, leftover_lines(out).size, out
    assert_equal ["tracked\n", "not a leftover\n"], [read(@main, ".unison.merge2-CLAUDE.md"), read(@main, ".unison.mergeX-CLAUDE.md")]
    assert_equal "rules\n", read(@tree, "CLAUDE.md")
    refute_path_exists File.join(@tree, ".unison.mergeX-CLAUDE.md")
  end

  # The names that wt builds and the ones that Git prints are the same bytes, also when they are not ASCII: a
  # tracked file never looks like a leftover (ICH-843).
  def test_a_tracked_sibling_in_a_directory_that_is_not_ascii_stays
    commit_file(@main, "docs è ñ/.unison.merge2-note.md", "tracked\n")
    File.write(File.join(@state, "config.yml"), "version: 1\npaths:\n- memory\n- docs è ñ/note.md\n")
    write_file(@main, "docs è ñ/note.md", "note\n")
    write_file(@main, "docs è ñ/.unison.merge1-note.md", "hub\n")
    tree = tree("late")

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_moved(out, @main, "docs è ñ/.unison.merge1-note.md", "hub\n")
    assert_equal 1, leftover_lines(out).size, out
    assert_equal ["tracked\n"] * 2, [@main, tree].map { read(it, "docs è ñ/.unison.merge2-note.md") }
    assert_empty git(@main, "status", "--porcelain", "-uno")
  end

  # The refusals come before any write: the leftover stays where it is.
  def test_a_refusal_before_unison_leaves_the_leftover_where_it_is
    synchronized
    leftover = write_file(@main, "memory/.unison.merge1-a.md", "hub\n")
    nested = File.join(@main, "memory/nested")
    git(@main, "init", "-q", nested)

    code, out, err = sync

    assert_equal [20, ""], [code, out]
    assert_equal "wt: #{@main}: memory/nested/.git is a Git repository inside a shared path; wt does not synchronize it\n", err
    assert_equal "hub\n", File.read(leftover)
    assert_empty folders
    FileUtils.rm_rf(nested)
    write_file(@main, "handoff.md", "tracked\n")
    git(@main, "add", "-f", "handoff.md")
    git(@main, "commit", "-q", "-m", "track handoff.md")

    code, out, err = wt("sync", "--all", dir: @main)

    assert_equal [20, ""], [code, out]
    assert_includes err, "invalid paths in the allowlist:"
    assert_equal "hub\n", File.read(leftover)
    assert_empty folders
  end

  def test_wt_remove_moves_the_leftovers_of_the_hub_before_the_removal
    other = tree("other")
    synchronized
    write_file(@main, "memory/.unison.merge1-a.md", "hub\n")

    code, out, err = wt("remove", @tree, dir: @main)

    assert_equal [0, ""], [code, err], out
    assert_moved(out, @main, "memory/.unison.merge1-a.md", "hub\n")
    assert_includes out, "[REMOVED] #{@tree}: worktree removed\n"
    refute_path_exists @tree
    write_file(@main, "memory/.unison.merge2-a.md", "tree\n")

    code, out, err = wt("remove", other, "--json", dir: @main)

    assert_equal [0, ""], [code, err], out
    document = JSON.parse(out)

    assert_equal [true, true], document.values_at("ok", "removed")
    assert_equal [[@main, "memory/.unison.merge2-a.md"]], document["leftovers"].map { it.values_at("root", "path") }
    assert_equal "tree\n", File.read(File.join(document.dig("leftovers", 0, "moved_to"), "file"))
    refute_path_exists other
  end

  # An error after a move: the report still shows the move, which no later command would show. The
  # directory of the pairs is read-only, so the registration of a new worktree fails after the
  # leftover of the hub moved.
  def test_a_report_that_ends_with_an_error_shows_the_moves_before_it
    write_file(@main, "memory/.unison.merge1-a.md", "hub\n")
    File.chmod(0o555, File.join(@state, "pairs"))

    code, out, err = sync

    assert_equal 20, code
    assert_match(/\Awt: cannot register the worktree #{Regexp.escape(@tree)}: Permission denied/, err)
    assert_moved(out, @main, "memory/.unison.merge1-a.md", "hub\n")
    assert_equal 1, out.lines.size, out
    write_file(@main, "memory/.unison.merge2-a.md", "tree\n")

    code, out, = sync("--json")

    assert_equal 20, code
    document = JSON.parse(out)

    assert_equal [false, 20], document.values_at("ok", "code")
    assert_includes document["message"], "cannot register the worktree"
    assert_equal [[@main, "memory/.unison.merge2-a.md"]], document["leftovers"].map { it.values_at("root", "path") }
  end
end
