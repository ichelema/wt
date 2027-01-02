# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# The command line and the reading of the output, with a runner that returns a canned result.
class UnisonUnitTest < Minitest::Test
  FakeRunner = Struct.new(:result, :calls) do
    def run(*command, env: {}, **)
      calls << [command, env]
      result
    end
  end

  def setup
    @pair = Dir.mktmpdir("wt-pair")
  end

  def teardown
    FileUtils.rm_rf(@pair)
  end

  def run_unison(stderr: "", stdout: "", status: 0, simulate: false)
    runner = FakeRunner.new(Wt::Runner::Result.new(stdout:, stderr:, status:), [])
    result = Wt::Unison.new(runner:).sync(pair_dir: @pair, roots: %w[/hub /tree], paths: %w[memory CLAUDE.md], simulate:)
    [result, runner.calls]
  end

  def test_every_run_has_the_state_of_the_pair_and_the_preferences_of_section_4
    _, calls = run_unison(stderr: "Nothing to do: replicas have not changed since last sync.\n")
    command, env = calls.first

    assert_equal({"UNISON" => @pair, "UNISONBACKUPDIR" => File.join(@pair, "backup"), "UNISONLOCALHOSTNAME" => "wt"}, env)
    assert_equal ["unison", "/hub/", "/tree/", "-ui", "text", "-auto", "-batch", "-dumbtty", "-fastcheck", "false",
      "-backuplocation", "central", "-backupcurrent", "Name *", "-backup", "Name *", "-maxbackups", "3",
      "-logfile", File.join(@pair, "unison.log"), "-path", "memory", "-path", "CLAUDE.md"], command
    refute(command.any? { %w[-prefer -force -ignorearchives -ignorelocks -confirmbigdel].include?(it) })
  end

  def test_simulation_adds_nocreation_nodeletion_and_noupdate_on_both_roots
    _, calls = run_unison(simulate: true)

    assert_equal %w[-nocreation /hub/ -nodeletion /hub/ -noupdate /hub/ -nocreation /tree/ -nodeletion /tree/ -noupdate /tree/],
      calls.first.first.last(12)
  end

  # Without -path Unison synchronizes the whole roots: sources and .git included.
  def test_an_empty_list_of_paths_is_refused_before_unison
    runner = FakeRunner.new(nil, [])
    error = assert_raises(Wt::Error) do
      Wt::Unison.new(runner:).sync(pair_dir: @pair, roots: %w[/hub /tree], paths: [])
    end

    assert_includes error.message, "no shared paths"
    assert_empty runner.calls
  end

  def test_a_relative_pair_directory_is_refused
    assert_raises(Wt::Error) do
      Wt::Unison.new(runner: FakeRunner.new(nil, [])).sync(pair_dir: "pair", roots: %w[/hub /tree], paths: ["memory"])
    end
  end

  def test_a_summary_whose_counts_do_not_match_the_lines_is_indeterminate
    result, = run_unison(status: 1, stderr: <<~TEXT)
      Synchronization complete at 10:00:00  (0 items transferred, 2 skipped, 0 failed)
        skipped: memory/a.md (contents changed on both sides)
    TEXT

    assert result.indeterminate
    refute result.success?
  end

  def test_a_line_before_the_first_record_is_indeterminate
    result, = run_unison(status: 1, stderr: <<~TEXT)
      Synchronization complete at 10:00:00  (0 items transferred, 1 skipped, 0 failed)
      something else
        skipped: memory/a.md (contents changed on both sides)
    TEXT

    assert result.indeterminate
  end

  def test_every_nothing_to_do_sentence_is_a_complete_run
    ["Nothing to do: replicas have not changed since last sync.",
      "Nothing to do: replicas have been changed only in identical ways since last sync."].each do |line|
      result, = run_unison(stderr: "Reconciling changes\n#{line}\n")

      assert result.success?, line
      refute result.indeterminate, line
    end
  end

  def test_a_reason_with_nested_parentheses_is_read_whole
    result, = run_unison(status: 1, stderr: <<~TEXT)
      Synchronization complete at 10:00:00  (0 items transferred, 2 skipped, 0 failed)
        skipped: memory/a (b).md (Error in digesting /x (copy)/memory/a (b).md)
        skipped: memory/d (Error in scanning directory:
      Permission denied [opendir(/x (copy)/memory/d)])
    TEXT

    refute result.indeterminate
    assert_equal [["memory/a (b).md", "Error in digesting /x (copy)/memory/a (b).md"],
      ["memory/d", "Error in scanning directory: Permission denied [opendir(/x (copy)/memory/d)]"]],
      result.skipped
  end

  # Only the sentences proved with Unison 2.54.0 (E22, E24): another version may say something else.
  def test_an_unknown_nothing_to_do_sentence_is_indeterminate
    result, = run_unison(stderr: "Reconciling changes\nNothing to do: unexpected output\n")

    assert result.indeterminate
    refute result.success?
  end

  # A file name with a line break can hold the sentence: it never hides an unreadable summary.
  def test_nothing_to_do_inside_a_file_name_does_not_hide_an_indeterminate_run
    result, = run_unison(status: 1, stderr: <<~TEXT)
      [BGN] Copying memory/inject
      Nothing to do: fake.md from a to b
      Synchronization complete at 10:00:00  (1 item transferred, 1 skipped, 0 failed)
        skipped: memory/x (unreadable
    TEXT

    assert result.indeterminate
    refute result.success?
  end

  def test_status_0_without_a_summary_is_indeterminate_and_never_a_success
    result, = run_unison(status: 0, stderr: "Looking for changes\n")

    assert result.indeterminate
    refute result.success?
  end

  def test_a_killed_unison_is_never_a_success
    result, = run_unison(status: nil, stderr: "Propagating updates\n")

    assert_nil result.status
    refute result.success?
    assert_equal "Propagating updates", result.diagnostic
  end

  def test_a_name_with_a_line_break_and_parentheses_is_read_whole
    result, = run_unison(status: 2, stderr: <<~TEXT, stdout: "Failed [memory/x (1).md]: Error in copying locally:\nPermission denied [open]\n")
      Synchronization incomplete at 10:00:00  (0 items transferred, 1 skipped, 1 failed)
        skipped: memory/a
      b (2).md (contents changed on both sides)
        failed: memory/x (1).md
    TEXT

    refute result.indeterminate
    assert_equal [["memory/a\nb (2).md", "contents changed on both sides"]], result.skipped
    assert_equal [["memory/x (1).md", "Error in copying locally: Permission denied [open]"]], result.failed
  end

  # Unison prints names byte for byte (section 14, E22): a carriage return at the end of a name, or
  # before a line break in it, belongs to the name. Only the line feed ends a record.
  def test_a_carriage_return_before_a_line_feed_belongs_to_the_name
    result, = run_unison(status: 2, stderr: <<~TEXT.b, stdout: "Failed [memory/n\r]: Merge program didn't change either temp file\n")
      Synchronization incomplete at 10:00:00  (0 items transferred, 1 skipped, 1 failed)
        skipped: memory/a\r
      b.md (contents changed on both sides)
        failed: memory/n\r
    TEXT

    refute result.indeterminate
    assert_equal [["memory/a\r\nb.md", "contents changed on both sides"]], result.skipped
    assert_equal [["memory/n\r", "Merge program didn't change either temp file"]], result.failed
  end

  # Section 14, E32: confirmbigdel lists every emptied path, one per line.
  def test_the_paths_that_confirmbigdel_found_emptied_are_read
    result, = run_unison(status: 3, stdout: "Aborting...\n", stderr: <<~TEXT)
      The following paths have been completely emptied in one replica:
        'memory'
        'CLAUDE.md'
      Unison may delete everything below these paths in the other replica.
    TEXT

    assert result.aborted
    assert_equal %w[memory CLAUDE.md], result.emptied
    assert_empty run_unison(status: 0, stderr: "Nothing to do: replicas have not changed since last sync.\n").first.emptied
  end

  # A boolean preference takes "=false": with a space, false would be a third root (E32).
  def test_confirmbigdel_is_turned_off_only_on_request
    runner = FakeRunner.new(Wt::Runner::Result.new(stdout: "", stderr: "", status: 0), [])
    Wt::Unison.new(runner:).sync(pair_dir: @pair, roots: %w[/hub /tree], paths: ["memory"], confirmbigdel: false)

    assert_equal "-confirmbigdel=false", runner.calls.first.first.last
    refute_includes run_unison.last.first.first, "-confirmbigdel=false"
  end

  # Unison prints the names it copies: "Aborting..." inside a name is not the line of an abort.
  def test_aborting_inside_a_file_name_is_not_an_abort
    result, = run_unison(status: 0, stdout: "[BGN] Copying memory/Aborting... notes.md from /hub to /tree\n",
      stderr: "Synchronization complete at 10:00:00  (1 item transferred, 0 skipped, 0 failed)\n")

    refute result.aborted
    assert_predicate result, :success?
    assert run_unison(status: 3, stdout: "Aborting...\n").first.aborted
  end

  # In -dumbtty mode the line follows the progress of Unison after a carriage return.
  def test_aborting_after_the_progress_of_unison_is_an_abort
    assert run_unison(status: 3, stdout: "\\ handoff.md\r            \rAborting...\n").first.aborted
  end

  # Section 14, E32: after a signal Unison ends stderr with "Terminated!", below the failed paths.
  def test_terminated_after_a_signal_is_not_a_part_of_the_failed_name
    result, = run_unison(status: 3, stderr: <<~TEXT, stdout: "Failed [memory/big.bin]: Aborted by user request\n")
      Synchronization incomplete at 02:54:39  (0 items transferred, 0 skipped, 1 failed)
        failed: memory/big.bin
      Terminated!
    TEXT

    refute result.indeterminate
    assert_equal [["memory/big.bin", "Aborted by user request"]], result.failed
  end

  # The failures of a run that ended with a summary, by path, with the text that Unison printed.
  def reasons_of(texts)
    result, = run_unison(status: 2, stdout: texts.map { |path, text| "100%  1/2  ETA\r     \rFailed [#{path}]: #{text}\n" }.join,
      stderr: "Synchronization incomplete at 10:00:00  (0 items transferred, 0 skipped, #{texts.size} failed)\n" +
              texts.keys.map { "  failed: #{it}\n" }.join)
    result.failed.to_h
  end

  # Section 14, E67: every sentence of Unison 2.54.0 about a file that changed after it looked.
  def test_a_file_that_changed_meanwhile_has_one_reason
    destination = "Destination updated during synchronization\n"
    reasons = reasons_of(
      "memory/a.md" => "#{destination}The contents of file memory/a.md have been modified",
      "memory/b.md" => "#{destination}The file memory/b.md has been created",
      "memory/c" => "#{destination}The directory memory/c has been created",
      "memory/d" => "#{destination}The symlink memory/d has been modified",
      "memory/e" => "#{destination}The properties of directory memory/e have been modified",
      "memory/line\nbreak.md" => "#{destination}The contents of file memory/line\nbreak.md have been modified",
      "memory/x has been deleted" => "#{destination}The contents of file memory/x has been deleted have been modified",
      "memory/f.md" => "The source file /hub/memory/f.md\nhas been modified during synchronization.  Transfer aborted."
    )

    assert_equal [Wt::Unison::CHANGED], reasons.values.uniq, reasons.inspect
  end

  # A deletion and any other text keep the reason of Unison: no second try for them.
  def test_a_deletion_or_an_unknown_text_is_not_a_change
    destination = "Destination updated during synchronization"
    reasons = reasons_of(
      "memory/a.md" => "#{destination}\nThe file memory/a.md has been deleted",
      "memory/b.md" => "#{destination}\nThe file memory/b.md did something new",
      "memory/c.md" => "Error in copying locally:\n/hub/memory/c.md: No such file or directory",
      "memory/d.md" => "The contents of file memory/d.md have been modified"
    )

    assert_equal [destination, destination, "Error in copying locally: /hub/memory/c.md: No such file or directory",
      "The contents of file memory/d.md have been modified"], reasons.values
  end

  # Section 14, E66: the run published a merge in the hub only, and stopped with 3 without a summary.
  # +skipped+ holds the lines of the paths it skipped, +count+ how many Unison said they are.
  def one_sided(*failed, skipped: [], count: skipped.size, error: "Internal error: New archives are not identical.")
    stderr = "Reconciling changes\n\n1 items will be synced, #{count} skipped\nPropagating updates\n".b +
      skipped.map { "[#{it}\n".b }.join + "Finished dumping archives\nError: #{error}\nRetaining original archives.\n".b
    run_unison(status: 3, stderr:, stdout: "changed  <-M-> changed    memory/a.md\n#{failed.map { "ETA\r  \rFailed [#{it}\n" }.join}").first
  end

  A_CHANGED = "memory/a.md]: Destination updated during synchronization\nThe contents of file memory/a.md have been modified\n"
  REFUSED = ["Merge program didn't change either temp file", "One output detected but merge command returned nonzero exit status"].freeze

  # The merges that the helper refused stay in the list: its records say why.
  def test_a_merge_published_in_the_hub_only_names_every_failed_path
    name = "memory/caf\xE9.md".b
    change = "#{name}]: ".b + "Destination updated during synchronization\nThe contents of file x have been modified\n".b
    result = one_sided(A_CHANGED, *REFUSED.map.with_index { |text, index| "memory/#{index}.md]: #{text}" })

    assert_equal [["memory/a.md", Wt::Unison::CHANGED], ["memory/0.md", REFUSED[0]], ["memory/1.md", REFUSED[1]]], result.failed
    assert_equal [true, false, false], [result.one_sided?, result.finished?, result.indeterminate]
    assert_equal [[name, Wt::Unison::CHANGED]], one_sided(change).failed.map { |path, reason| [path.b, reason] }
  end

  def test_a_merge_published_in_the_hub_only_names_every_skipped_path
    skipped = ["CONFLICT] Skipping memory/line\nbreak (x).md\n  conflicting updates", "CONFLICT] Skipping memory/caf\xE9\n  properties changed on both sides",
      "ERROR] Skipping memory/pipe\n  path /hub/memory/pipe has unknown file type"]

    assert_equal [["memory/line\nbreak (x).md".b, "conflicting updates"], ["memory/caf\xE9".b, "properties changed on both sides"],
      ["memory/pipe", "path /hub/memory/pipe has unknown file type"]], one_sided(A_CHANGED, skipped:).skipped.map { |path, reason| [path.b, reason] }
  end

  # Anything else that failed in that run, or a line that wt cannot read, leaves the run an error as a whole.
  def test_a_merge_published_in_the_hub_only_with_another_failure_names_nothing
    skipped = ["CONFLICT] Skipping memory/k.md\n  conflicting updates"]
    others = ["memory/b.md]: Error in copying locally:\nPermission denied [open(/tree/memory/b.md)]", "memory/b.md: no bracket",
      "memory/b.md]: Destination updated during synchronization\nThe file memory/b.md has been deleted"]
    runs = [*others.map { one_sided(A_CHANGED, it, skipped:) }, one_sided(skipped:), one_sided("memory/b.md]: #{REFUSED[0]}", skipped:),
      one_sided(A_CHANGED, skipped:, count: 2), one_sided(A_CHANGED, skipped:, error: "something else")]

    runs.each_with_index do |result, index|
      assert_equal [[], [], false], [result.skipped, result.failed, result.one_sided?], index
    end
    assert_equal "Error: Internal error: New archives are not identical.", runs.first.diagnostic
  end

  # ICH-740: the template holds PATH alone, and the program comes from the environment (section 14,
  # E44; decision of the user of 2026-12-15).
  def test_the_merge_preference_runs_the_helper_of_this_copy_of_wt
    runner = FakeRunner.new(Wt::Runner::Result.new(stdout: "", stderr: "", status: 0), [])
    run = File.join(@pair, "merge-0123456789abcdef")
    Wt::Unison.new(runner:).sync(pair_dir: @pair, roots: %w[/hub /tree], paths: ["memory"], merge: run)
    command, env = runner.calls.first
    lib = File.expand_path("../../lib", __dir__)

    assert_equal ["-merge", 'Regex ([^/]*/)*[^/]{1,234} -> "$WT_RUBY" -I "$WT_LIB" "$WT_EXE" merge-helper PATH'], command.last(2)
    assert_equal 1, command.count("-merge")
    assert_equal({"UNISON" => @pair, "UNISONBACKUPDIR" => File.join(@pair, "backup"), "UNISONLOCALHOSTNAME" => "wt",
                  "WT_RUBY" => RbConfig.ruby, "WT_LIB" => lib, "WT_EXE" => File.expand_path("../../exe/wt", __dir__),
                  "RUBYOPT" => nil, "RUBYLIB" => nil, "WT_MERGE_DIR" => run, "WT_HUB" => "/hub", "WT_WORKTREE" => "/tree"}, env)
    assert_path_exists env["WT_EXE"]
    # PATH is the only keyword of Unison in the template: Unison replaces them also inside the values (E44).
    assert_equal ["PATH"], command.last.scan(/CURRENT\w*|NEW|PATH/)
  end

  def test_without_a_run_there_is_no_merge_preference
    _, calls = run_unison
    command, env = calls.first

    refute_includes command, "-merge"
    assert_empty env.keys.grep(/\AWT_|\ARUBY/)
  end

  # Section 14, E71: a transfer that failed began like the others, and a directory that Unison copied or deleted stands
  # for what it holds. Two names may be the same up to a line break.
  def test_the_paths_that_unison_transferred
    result, = run_unison(status: 2, stderr: <<~TEXT.b)
      [BGN] Copying memory/new from /hub to /tree
      [END] Copying memory/new
      [BGN] Updating file memory/a.md from /tree to /hub
      [END] Updating file memory/a.md
      [BGN] Copying properties for memory/d from /hub to /tree
      [END] Copying properties for memory/d
      [BGN] Deleting memory/caf\xe9 from /tree
      [END] Deleting memory/caf\xe9
      [BGN] Copying memory/line
      break.md from /hub to /tree
      [END] Copying memory/line
      break.md
      [BGN] Updating file memory/failed.md from /hub to /tree
      Synchronization incomplete at 10:00:00  (5 items transferred, 0 skipped, 1 failed)
        failed: memory/failed.md
    TEXT
    transferred = ["memory/new", "memory/new/x", "memory/new/d/x", "memory/a.md", "memory/d", "memory/caf\xe9".b, "memory/caf\xe9/x".b,
      "memory/line\nbreak.md"]
    others = ["memory", "memory/newer", "memory/a.md/x", "memory/d/x", "memory/line", "break.md", "memory/failed.md", "CLAUDE.md"]

    assert_equal transferred, (transferred + others).select { result.transferred?(it) }
  end

  # Finding #1 of the review of PR #29: the permissions of x, or the copy of a shared path that is called "properties for x".
  def test_a_path_with_the_name_of_an_action
    result, = run_unison(stderr: "[BGN] Copying properties for x from /hub to /tree\n[END] Copying properties for x\n")

    assert(["x", "properties for x", "properties for x/a.md"].all? { result.transferred?(it) })
    refute result.transferred?("x/a.md")
  end

  # What Unison changed in its place was in both replicas; a copy may be a new file.
  def test_the_paths_that_unison_changed_in_their_place
    lines = {"a" => "Updating file a", "d" => "Copying properties for d", "new" => "Copying new", "old" => "Deleting old"}
    result, = run_unison(stderr: lines.values.map { "[BGN] #{it} from /hub to /tree\n" }.join)

    assert_equal(%w[a d], lines.keys.select { result.in_place?(it) })
    refute result.in_place?("a/x")
  end

  # A path that comes back gets two runs (Pairs#synchronize), and the second may find only the permissions to copy.
  def test_a_directory_that_one_of_two_runs_copied
    runs = ["Copying", "Copying properties for"].map { run_unison(stderr: "[BGN] #{it} memory/d from /hub to /tree\n").first }

    assert(runs.permutation.all? { |one, other| one.join(other).transferred?("memory/d/a.md") })
  end
end
