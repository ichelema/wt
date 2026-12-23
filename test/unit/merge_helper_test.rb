# frozen_string_literal: true

require "test_helper"
require "digest"
require "stringio"
require "tmpdir"

# `wt merge-helper PATH` in the test process (ICH-740; WT_PLAN.md, section 5), with the files that
# Unison leaves next to the file in the hub, a run of wt with its lock, and the real git merge-file.
# The helpers that Unison starts in the integration tests are not measured by the coverage.
class MergeHelperTest < Minitest::Test
  # The run of wt ends right after the helper opened its lock: Thread.current[:wt_test_run_ends]
  # names the lock, and the removal of the run takes it away as soon as the helper holds the open
  # file, while the folder of the run is still there.
  module RunEnds
    def open(path, *rest, **options, &block)
      lock = Thread.current[:wt_test_run_ends]
      return super unless lock && path.to_s == lock

      Thread.current[:wt_test_run_ends] = nil
      file = super(path, *rest, **options, &nil)
      File.unlink(lock)
      return file unless block

      begin
        yield file
      ensure
        file.close
      end
    end
  end
  File.singleton_class.prepend(RunEnds)

  OUTSIDE = "wt: wt merge-helper runs only inside wt sync\n"
  PATH = "memory/a.md"

  # A runner that returns a canned result for git merge-file.
  FakeRunner = Struct.new(:result) do
    def run(*, **) = result
  end

  def setup
    @dir = File.realpath(Dir.mktmpdir("wt-merge-helper"))
    @hub = File.join(@dir, "hub")
    @tree = File.join(@dir, "tree")
    @pair = File.join(@dir, "pair")
    FileUtils.mkdir_p([File.join(@hub, "memory", "sub"), File.join(@tree, "memory", "sub"), @pair])
    @run = Wt::MergeRun.open(@pair)
    @stderr = StringIO.new
    @stdout = StringIO.new
  end

  def teardown
    FileUtils.chmod_R("u+rwx", @dir)
    FileUtils.remove_entry(@dir)
  end

  def env = {"WT_MERGE_DIR" => @run.dir, "WT_HUB" => @hub, "WT_WORKTREE" => @tree}

  def helper(*args, env: self.env, runner: Wt::Runner.new)
    output = Wt::Output.new(stdout: @stdout, stderr: @stderr)
    Wt::MergeHelper.new(output:, env:, runner:).run(args)
  end

  def unison_file(prefix, path) = File.join(@hub, File.dirname(path), "#{prefix}#{File.basename(path)}")

  # The file at +path+ in the two replicas, and the copies that Unison leaves in the hub: the base only
  # when it is given.
  def unison_copies(path = PATH, hub:, worktree:, base: nil)
    File.binwrite(File.join(@hub, path), hub)
    File.binwrite(File.join(@tree, path), worktree)
    File.binwrite(unison_file(Wt::MergeHelper::HUB, path), hub)
    File.binwrite(unison_file(Wt::MergeHelper::WORKTREE, path), worktree)
    File.binwrite(unison_file(Wt::MergeHelper::BASE, path), base) if base
  end

  def new_file(path = PATH) = unison_file(Wt::MergeHelper::NEW, path)

  def lines(*changes)
    content = (1..9).map { "line #{it}\n" }
    changes.each_slice(2) { |index, text| content[index] = text }
    content.join
  end

  # Every entry of the run but its lock: a helper that refuses leaves nothing behind.
  def run_entries = Dir.children(@run.dir) - [Wt::MergeRun::LOCK]

  # Nothing of the content of a file reaches stdout or stderr: Unison copies them in its log.
  def assert_no_content(*contents)
    contents.each do |content|
      refute_includes @stderr.string.b, content.b
      refute_includes @stdout.string.b, content.b
    end
  end

  def record(path = PATH)
    records = @run.records

    assert_equal [path.b], records.keys
    records.fetch(path.b)
  end

  def test_a_clean_merge_writes_new_and_leaves_a_merged_record
    hub = lines(0, "hub\n")
    worktree = lines(8, "worktree\n")
    unison_copies(hub:, worktree:, base: lines)

    assert_equal 0, helper(PATH)
    assert_equal lines(0, "hub\n", 8, "worktree\n"), File.binread(new_file)
    assert_equal 0o600, File.stat(new_file).mode & 0o777
    merged = record

    assert_equal [Wt::MergeRun::MERGED, Digest::SHA256.hexdigest(hub), Digest::SHA256.hexdigest(worktree), nil, nil],
      merged.to_h.values_at(:kind, :hub, :worktree, :base, :candidate)
    refute_predicate merged, :conflict?
    assert_equal ["", ""], [@stdout.string, @stderr.string]
    # The copies of git merge-file are gone: only the record and the lock are left.
    assert_equal 1, run_entries.size
    # Unison removes its own files: the helper never touches them.
    assert_equal [hub, worktree, lines], [Wt::MergeHelper::HUB, Wt::MergeHelper::WORKTREE, Wt::MergeHelper::BASE].map { File.binread(unison_file(it, PATH)) }
  end

  # The file of the shared path at the root of the hub, as CLAUDE.md.
  def test_a_file_at_the_root_of_the_hub_is_merged
    unison_copies("CLAUDE.md", hub: lines(0, "hub\n"), worktree: lines(8, "worktree\n"), base: lines)

    assert_equal 0, helper("CLAUDE.md")
    assert_equal lines(0, "hub\n", 8, "worktree\n"), File.binread(new_file("CLAUDE.md"))
  end

  def test_the_same_line_changed_on_both_sides_is_a_conflict_with_a_labelled_candidate
    unison_copies(hub: lines(4, "hub secret\n"), worktree: lines(4, "worktree secret\n"), base: lines(4, "base secret\n"))

    assert_equal 10, helper(PATH)
    refute_path_exists new_file
    conflict = record

    assert_equal "merge conflict", conflict.kind
    assert_predicate conflict, :conflict?
    assert_equal lines(4, "base secret\n"), File.binread(conflict.base)
    candidate = File.binread(conflict.candidate)

    assert_includes candidate, "<<<<<<< hub\nhub secret\n||||||| base\nbase secret\n=======\nworktree secret\n>>>>>>> worktree\n"
    assert_equal ["", ""], [@stdout.string, @stderr.string]
    assert_no_content("secret")
  end

  def test_without_a_base_the_conflict_is_recorded_and_nothing_is_merged
    unison_copies(hub: lines(0, "hub\n"), worktree: lines(8, "worktree\n"))

    assert_equal 10, helper(PATH)
    refute_path_exists new_file
    conflict = record

    assert_equal ["no common base", nil, nil], [conflict.kind, conflict.base, conflict.candidate]
    assert_equal [Digest::SHA256.hexdigest(lines(0, "hub\n")), Digest::SHA256.hexdigest(lines(8, "worktree\n"))],
      [conflict.hub, conflict.worktree]
    assert_equal "", @stderr.string
  end

  # Choice 1 of section 16: valid UTF-8 without NUL bytes in all three versions.
  {"a NUL byte in the hub" => {hub: "hub\0secret\n", worktree: "worktree secret\n", base: "base secret\n"},
   "invalid UTF-8 in the base" => {hub: "hub secret\n", worktree: "worktree secret\n", base: "caf\xE9 secret\n".b},
   "invalid UTF-8 in the worktree" => {hub: "hub secret\n", worktree: "caf\xE9 secret\n".b, base: "base secret\n"}}.each do |name, versions|
    define_method(:"test_#{name.tr(" ", "_")}_is_not_a_text_file") do
      unison_copies(**versions)

      assert_equal 10, helper(PATH)
      refute_path_exists new_file
      conflict = record

      assert_equal "not a text file", conflict.kind
      assert_equal versions[:base].b, File.binread(conflict.base)
      assert_nil conflict.candidate
      assert_no_content("secret")
    end
  end

  def test_a_missing_version_is_an_error_without_a_record
    File.binwrite(unison_file(Wt::MergeHelper::HUB, PATH), "hub\n")

    assert_equal 20, helper(PATH)
    assert_match(/\Awt: Unison left no copy at .*\.unison\.merge2-a\.md\n\z/, @stderr.string)
    assert_empty run_entries
  end

  def test_a_version_that_is_a_link_is_an_error_and_is_not_followed
    File.write(File.join(@dir, "outside"), "outside secret\n")
    File.symlink(File.join(@dir, "outside"), unison_file(Wt::MergeHelper::HUB, PATH))
    File.binwrite(unison_file(Wt::MergeHelper::WORKTREE, PATH), "worktree\n")
    File.binwrite(unison_file(Wt::MergeHelper::BASE, PATH), "base\n")

    assert_equal 20, helper(PATH)
    assert_match(/\Awt: cannot merge memory\/a\.md: /, @stderr.string)
    refute_path_exists new_file
    assert_empty run_entries
    assert_no_content("secret")
  end

  def test_a_version_that_is_a_directory_is_an_error
    unison_copies(hub: "hub\n", worktree: "worktree\n")
    Dir.mkdir(unison_file(Wt::MergeHelper::BASE, PATH))

    assert_equal 20, helper(PATH)
    assert_match(/\Awt: .*\.unison\.mergearch-a\.md is not a regular file\n\z/, @stderr.string)
    assert_empty run_entries
  end

  def test_an_error_of_git_merge_file_is_never_a_merge
    [255, nil].each do |status|
      unison_copies(hub: lines(0, "hub\n"), worktree: lines(8, "worktree\n"), base: lines)
      @stderr.truncate(0)
      @stderr.rewind
      runner = FakeRunner.new(Wt::Runner::Result.new(stdout: "merged secret\n", stderr: "", status:))

      assert_equal 20, helper(PATH, runner:), status.inspect
      assert_equal "wt: git merge-file failed on memory/a.md\n", @stderr.string
      refute_path_exists new_file
      assert_empty run_entries
    end
    assert_no_content("secret")
  end

  # JSON with a repeated key: each side adds "x" at a place of its own (D6, decision of the user of
  # 2026-12-15: allow_duplicate_key: false).
  def test_a_clean_merge_into_json_with_a_repeated_key_is_a_conflict_with_the_candidate
    base = %({\n"a": 1,\n"m": 2,\n"b": 3\n}\n)
    hub = %({\n"x": 1,\n"a": 1,\n"m": 2,\n"b": 3\n}\n)
    worktree = %({\n"a": 1,\n"m": 2,\n"b": 3,\n"x": 2\n}\n)
    unison_copies("memory/sub/c.json", hub:, worktree:, base:)

    assert_equal 10, helper("memory/sub/c.json")
    refute_path_exists new_file("memory/sub/c.json")
    conflict = record("memory/sub/c.json")

    assert_equal "invalid JSON after merge", conflict.kind
    assert_equal %({\n"x": 1,\n"a": 1,\n"m": 2,\n"b": 3,\n"x": 2\n}\n), File.binread(conflict.candidate)
    assert_equal base, File.binread(conflict.base)
    assert_equal "", @stderr.string
  end

  # A trailing comma: the hub drops the last element, the worktree adds one between blank lines.
  def json_breaking_the_syntax = {base: "[\n1,\n\n\n2\n]\n", hub: "[\n1\n\n\n]\n", worktree: "[\n1,\n\n9,\n\n2\n]\n"}

  def test_a_clean_merge_into_invalid_json_is_a_conflict
    unison_copies("memory/c.json", **json_breaking_the_syntax)

    assert_equal 10, helper("memory/c.json")
    refute_path_exists new_file("memory/c.json")
    assert_equal ["invalid JSON after merge", "[\n1\n\n9,\n\n]\n"],
      record("memory/c.json").then { [it.kind, File.binread(it.candidate)] }
  end

  # Decision of the user of 2026-12-14: the check runs only when all three versions load.
  def test_a_json_file_that_does_not_load_already_is_merged_as_text
    versions = json_breaking_the_syntax
    versions[:hub] = "// a comment\n#{versions[:hub]}"
    unison_copies("memory/c.json", **versions)

    assert_equal 0, helper("memory/c.json")
    assert_equal "// a comment\n[\n1\n\n9,\n\n]\n", File.binread(new_file("memory/c.json"))
    assert_equal Wt::MergeRun::MERGED, record("memory/c.json").kind
  end

  # Only the exact lower-case extensions get the check.
  def test_an_upper_case_extension_gets_no_check
    unison_copies("memory/C.JSON", **json_breaking_the_syntax)

    assert_equal 0, helper("memory/C.JSON")
    assert_equal "[\n1\n\n9,\n\n]\n", File.binread(new_file("memory/C.JSON"))
  end

  # The hub gives a value to "a", the worktree a nested mapping below it: the result does not parse.
  def yaml_breaking_the_syntax(head = "")
    {base: "#{head}a:\n\n\nb: 2\n", hub: "#{head}a: 1\n\n\nb: 2\n", worktree: "#{head}a:\n\n  x: 1\n\nb: 2\n"}
  end

  def test_a_clean_merge_into_invalid_yaml_is_a_conflict
    %w[memory/c.yml memory/c.yaml].each do |path|
      unison_copies(path, **yaml_breaking_the_syntax)

      assert_equal 10, helper(path), path
      refute_path_exists new_file(path)
    end
    records = @run.records

    assert_equal ["invalid YAML after merge"] * 2, records.values.map(&:kind)
    assert_equal ["a: 1\n\n  x: 1\n\nb: 2\n"] * 2, records.values.map { File.binread(it.candidate) }
  end

  # A date is valid YAML that a safe load refuses: Psych.parse_stream keeps the check on (decision of
  # the user of 2026-12-15). Every document of the stream is checked.
  def test_yaml_with_a_date_and_more_documents_keeps_the_check
    unison_copies("memory/c.yml", **yaml_breaking_the_syntax("day: 2026-12-15\n---\n"))

    assert_equal 10, helper("memory/c.yml")
    assert_equal "invalid YAML after merge", record("memory/c.yml").kind
  end

  def test_a_yaml_file_that_does_not_load_already_is_merged_as_text
    versions = yaml_breaking_the_syntax
    versions[:worktree] = "#{versions[:worktree]}\tbroken: [\n"
    unison_copies("memory/c.yaml", **versions)

    assert_equal 0, helper("memory/c.yaml")
    assert_equal "a: 1\n\n  x: 1\n\nb: 2\n\tbroken: [\n", File.binread(new_file("memory/c.yaml"))
  end

  # NEW is a new name: the helper never writes over a file that is there already.
  def test_an_existing_new_file_is_an_error_and_stays_as_it_is
    unison_copies(hub: lines(0, "hub\n"), worktree: lines(8, "worktree\n"), base: lines)
    File.write(new_file, "already there\n")

    assert_equal 20, helper(PATH)
    assert_match(/\Awt: cannot merge memory\/a\.md: File exists/, @stderr.string)
    assert_equal "already there\n", File.read(new_file)
    assert_empty run_entries
  end

  # The names of Unison are built from the path: a name with spaces, a keyword of Unison or bytes
  # that are not UTF-8 reaches the right files.
  ["memory/a NEW;touch INJECTED;.md", "memory/NEWS.md", "memory/caf\xE9.md".b, "memory/café ñ.md"].each_with_index do |path, index|
    define_method(:"test_a_hostile_name_is_merged_#{index}") do
      unison_copies(path, hub: lines(0, "hub\n"), worktree: lines(8, "worktree\n"), base: lines)

      assert_equal 0, helper(path)
      assert_equal lines(0, "hub\n", 8, "worktree\n"), File.binread(new_file(path))
      assert_equal [path.b], @run.records.keys
    end
  end

  # The last look at the replicas (ICH-808), for a clean merge, for a conflict and without a base: a file
  # that is no longer the one that Unison copied gets a record of its own, without copies, and a status
  # that keeps Unison from publishing NEW.
  def test_a_replica_that_changed_meanwhile_is_not_merged
    link = ->(file) { File.unlink(file) && File.symlink(".", file) }
    directory = ->(file) { File.unlink(file) && Dir.mkdir(file) }
    changes = {"content" => ->(file) { File.binwrite(file, "agent\n") }, "link" => link, "directory" => directory,
               "unreadable" => ->(file) { File.chmod(0o000, file) }}
    versions = {"clean" => {hub: lines(0, "hub\n"), worktree: lines(8, "worktree\n"), base: lines},
                "conflict" => {hub: lines(0, "hub\n"), worktree: lines(0, "worktree\n"), base: lines},
                "no base" => {hub: "hub\n", worktree: "worktree\n"}}
    [@hub, @tree].product(changes.to_a, versions.to_a).each_with_index do |(root, (change, make), (outcome, copies)), index|
      path = "memory/#{index}.md"
      unison_copies(path, **copies)
      make.call(File.join(root, path))

      assert_equal 10, helper(path), [root, change, outcome].inspect
      found = @run.records.fetch(path)

      assert_equal [Wt::MergeRun::CHANGED, nil, nil], found.to_h.values_at(:kind, :base, :candidate)
      assert_equal [false, false], [found.merged?, found.conflict?]
    end
    assert_empty @stderr.string
  end

  def test_a_file_deleted_meanwhile_is_not_merged
    {"file" => ->(root) { File.unlink(File.join(root, "memory/sub/a.md")) },
     "directory" => ->(root) { FileUtils.rm_r(File.join(root, "memory/sub")) && File.write(File.join(root, "memory/sub"), "") }}
      .each_with_index do |(what, delete), index|
      unison_copies("memory/sub/a.md", hub: lines(0, "hub\n"), worktree: lines(8, "worktree\n"), base: lines)
      delete.call(@tree)

      assert_equal 10, helper("memory/sub/a.md"), what
      File.unlink(new_file("memory/sub/a.md"))
      records = Dir.glob(File.join(@run.dir, "*", "record.json")).map { JSON.parse(File.read(it))["kind"] }

      assert_equal [Wt::MergeRun::DELETED] * (index + 1), records, what
    end
  end

  # The same content written again is no change: Unison takes it as the same file too.
  def test_the_same_content_written_again_is_merged
    unison_copies(hub: lines(0, "hub\n"), worktree: lines(8, "worktree\n"), base: lines)
    File.binwrite(File.join(@tree, PATH), lines(8, "worktree\n"))

    assert_equal [0, true], [helper(PATH), record.merged?]
  end

  def test_a_wrong_number_of_arguments_is_a_usage_error
    [[], [PATH, "extra"]].each do |args|
      @stderr.truncate(0)
      @stderr.rewind

      assert_equal 64, helper(*args), args.inspect
      assert_equal "wt: usage: wt merge-helper <path>\n", @stderr.string
    end
    assert_empty run_entries
  end

  def test_outside_a_run_of_wt_sync_the_helper_refuses
    unison_copies(hub: lines(0, "hub\n"), worktree: lines(8, "worktree\n"), base: lines)
    gone = File.join(@pair, "merge-0000000000000000")
    without_lock = File.join(@pair, "merge-1111111111111111")
    Dir.mkdir(without_lock)

    [{}, *env.keys.map { env.except(it) }, *env.keys.map { env.merge(it => "relative") }, env.merge("WT_MERGE_DIR" => gone),
      env.merge("WT_MERGE_DIR" => without_lock), env.merge("WT_MERGE_DIR" => File.join(@run.dir, "lock"))].each do |context|
      @stderr.truncate(0)
      @stderr.rewind

      assert_equal 20, helper(PATH, env: context), context.inspect
      assert_equal OUTSIDE, @stderr.string, context.inspect
    end
    refute_path_exists new_file
    assert_empty run_entries
    assert_empty Dir.children(without_lock)
  end

  # wt holds the exclusive flock while it removes a run: a helper started then must not write.
  def test_the_helper_refuses_while_wt_holds_the_lock_of_the_run
    unison_copies(hub: lines(0, "hub\n"), worktree: lines(8, "worktree\n"), base: lines)
    File.open(File.join(@run.dir, Wt::MergeRun::LOCK), File::RDONLY) do |lock|
      assert lock.flock(File::LOCK_EX | File::LOCK_NB)

      assert_equal 20, helper(PATH)
    end

    assert_equal OUTSIDE, @stderr.string
    refute_path_exists new_file
    assert_empty run_entries
  end

  # The shared flock of a running helper keeps wt from removing the run.
  def test_the_helper_holds_a_shared_lock_while_it_merges
    unison_copies(hub: lines(0, "hub\n"), worktree: lines(8, "worktree\n"), base: lines)
    held = nil
    runner = Object.new
    runner.define_singleton_method(:run) do |*command, **options|
      # The last argument is the copy of the worktree in run/.work-<hex>/.
      File.open(File.join(File.dirname(command.last, 2), Wt::MergeRun::LOCK)) do |lock|
        held = !lock.flock(File::LOCK_EX | File::LOCK_NB)
      end
      Wt::Runner.new.run(*command, **options)
    end

    assert_equal 0, helper(PATH, runner:)
    assert held, "the exclusive flock was free while the helper ran"
  end

  # A helper that opened the lock before wt removed the run gets its shared flock on a lock that is
  # no longer at its path: the run is over, and it writes nothing, not even NEW in the hub.
  def test_a_helper_whose_run_ended_before_its_flock_writes_nothing
    unison_copies(hub: lines(0, "hub\n"), worktree: lines(8, "worktree\n"), base: lines)
    Thread.current[:wt_test_run_ends] = File.join(@run.dir, Wt::MergeRun::LOCK)

    assert_equal [20, OUTSIDE], [helper(PATH), @stderr.string]
    refute_path_exists new_file
    assert_empty Dir.children(@run.dir)
  ensure
    Thread.current[:wt_test_run_ends] = nil
  end
end
