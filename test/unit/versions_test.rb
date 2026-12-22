# frozen_string_literal: true

require "test_helper"
require "digest"
require "json"
require_relative "../support/git_sandbox"

# The saved versions of the shared files (ICH-809) with the real Git and without Unison: the bytes that
# a save keeps, the saves that fail or stop halfway, the compaction and the deletion.
class VersionsTest < Minitest::Test
  include GitSandbox

  Repository = Data.define(:state_dir, :main_worktree, :runner)
  PATHS = %w[CLAUDE.md memory].freeze

  # Runs a block instead of the Git command whose first argument, after the options, is +name+.
  class Intercepted < Wt::Runner
    def initialize(name, &block)
      super()
      @name = name
      @block = block
    end

    def run(*command, **options)
      command.include?(@name) ? @block.call(-> { super }) : super
    end
  end

  def setup
    @hub = File.join(sandbox, "hub")
    @state = File.join(sandbox, "state")
    FileUtils.mkdir_p([File.join(@hub, "memory"), @state])
    @versions = versions
  end

  def versions(runner = Wt::Runner.new) = Wt::Versions.new(Repository.new(state_dir: @state, main_worktree: @hub, runner:))

  def history = File.join(@state, "history.git")

  def write(relative, content) = File.binwrite(File.join(@hub.b, relative.b).tap { FileUtils.mkdir_p(File.dirname(it)) }, content)

  def save(paths = PATHS, worktree: nil, with: @versions) = assert_nil(with.save(paths, worktree:))

  # The files of the last version, {path as bytes => [mode, content]}, read by the Git of the test.
  def saved
    git(sandbox, "--git-dir", history, "ls-tree", "-r", "-z", "refs/heads/main").b.split("\0").to_h do |line|
      entry, path = line.split("\t", 2)
      mode, _, sha = entry.split
      [path, [mode, git(sandbox, "--git-dir", history, "cat-file", "blob", sha).b]]
    end
  end

  def saved_sizes = git(sandbox, "--git-dir", history, "ls-tree", "-r", "-l", "refs/heads/main").lines.map { it.split[3].to_i }

  def count = git(sandbox, "--git-dir", history, "rev-list", "--count", "refs/heads/main").to_i

  def patches(path) = @versions.log(path).map(&:patch)

  # Every byte that a name or a file may hold, with the .gitattributes and the .gitignore of the project
  # and of a shared directory, which `git add` would apply (section 14, E62).
  def test_the_bytes_and_the_names_are_saved_as_they_are
    attributes = "* text=auto eol=lf ident\n*.md filter=x\n"
    write(".gitattributes", attributes)
    write(".gitignore", "memory\n")
    names = ["CLAUDE.md", "memory/two words.md", "memory/perché.md", "memory/caf\xE9.md", "memory/two\nD memory", "memory/\"quoted\".md",
      "memory/back\\101slash", "memory/tab\t", "memory/git~1", "memory/-dash", "memory/ space ", "memory/.gitmodules", "memory/a/b/c",
      "memory/d\r"].map(&:b)
    content = ->(name) { "$Id$ \r\n".b + name + "\n\xFF\0".b }
    names.each { write(it, content.call(it)) }
    write("memory/.gitattributes", attributes)
    write("memory/empty", "")
    File.symlink("nowhere\xE9".b, File.join(@hub, "memory/link"))
    File.chmod(0o755, File.join(@hub, "memory/-dash"))
    Dir.mkdir(File.join(@hub, "memory/empty directory"))
    save

    expected = names.to_h { [it, ["100644", content.call(it)]] }
    expected["memory/-dash"][0] = "100755"
    expected.merge!("memory/.gitattributes" => ["100644", attributes], "memory/empty" => ["100644", ""], "memory/link" => ["120000", "nowhere\xE9".b])

    assert_equal expected.sort, saved.sort
  end

  def test_nothing_is_saved_without_a_change
    save
    empty = snapshot(history)
    save

    assert_equal [1, empty], [count, snapshot(history)]
    write("CLAUDE.md", "a\n")
    2.times { save }

    assert_equal 2, count
    # The time alone is not a change; the executable bit is one, and the other permissions are not.
    FileUtils.touch(File.join(@hub, "CLAUDE.md"), mtime: Time.at(0))
    File.chmod(0o640, File.join(@hub, "CLAUDE.md"))
    save

    assert_equal 2, count
    File.chmod(0o750, File.join(@hub, "CLAUDE.md"))
    save

    assert_equal 3, count
    assert_equal "diff --git a/CLAUDE.md b/CLAUDE.md\nold mode 100644\nnew mode 100755\n", patches("CLAUDE.md").last
  end

  # In fast-import the last command wins: the deletion of the file would take the new directory with it.
  def test_a_file_that_becomes_a_directory_and_back
    write("memory/x", "file\n")
    save
    FileUtils.rm(File.join(@hub, "memory/x"))
    write("memory/x/y", "inside\n")
    save

    assert_equal({"memory/x/y" => ["100644", "inside\n"]}, saved)
    FileUtils.rm_r(File.join(@hub, "memory/x"))
    write("memory/x", "again\n")
    save

    assert_equal({"memory/x" => ["100644", "again\n"]}, saved)
    FileUtils.rm(File.join(@hub, "memory/x"))
    File.symlink("target", File.join(@hub, "memory/x"))
    save

    assert_equal({"memory/x" => ["120000", "target"]}, saved)
  end

  # A path taken out of config.yml is not a deletion: its files are still in the hub.
  def test_a_path_that_is_no_longer_shared_keeps_its_versions
    write("CLAUDE.md", "a\n")
    write("memory/a.md", "a\n")
    write("memory.md", "a\n")
    save(["CLAUDE.md", "memory", "memory.md"])
    FileUtils.rm_r(File.join(@hub, "memory"))
    save(["CLAUDE.md"])

    assert_equal %w[CLAUDE.md memory.md memory/a.md], saved.keys.sort
    save(["memory"])

    assert_equal %w[CLAUDE.md memory.md], saved.keys.sort
  end

  def test_the_versions_of_a_file_from_the_oldest
    before = Time.now.to_i
    write("memory/a.md", "one\r\ntwo\n")
    save
    write("memory/a.md", "one\ntwo\n")
    write("memory/b.md", "b")
    save(worktree: "/w/w\xE9rk")
    File.unlink(File.join(@hub, "memory/a.md"))
    save(worktree: "/w/two\nlines")

    log = @versions.log("memory/a.md")

    assert_equal [nil, "/w/w\xE9rk", "/w/two\nlines"], log.map(&:worktree)
    log.each { assert_includes before..Time.now.to_i, Time.new(it.time).to_i }
    assert_equal ["new file mode 100644\n--- /dev/null\n+++ b/memory/a.md\n@@ -0,0 +1,2 @@\n+one\r\n+two\n",
      "--- a/memory/a.md\n+++ b/memory/a.md\n@@ -1,2 +1,2 @@\n-one\r\n+one\n two\n",
      "deleted file mode 100644\n--- a/memory/a.md\n+++ /dev/null\n@@ -1,2 +0,0 @@\n-one\n-two\n"], log.map(&:patch)
    # A directory has the versions of its files; a name is not a pattern.
    assert_equal 3, @versions.log("memory").size
    assert_equal ["--- a/memory/a.md\n", "--- /dev/null\n"], @versions.log("memory")[1].patch.lines.grep(/^---/)
    ["memory/*", "memory/a", "MEMORY/A.MD", ":(glob)**", "CLAUDE.md"].each { assert_empty @versions.log(it), it }
  end

  # The carriage return is a byte of the file, also at the end of a patch; a file with a new name is a
  # deletion and a creation, as Unison sees it.
  def test_the_end_of_a_patch_and_a_new_name
    2.times do |n|
      write("memory/a.md", "#{n}\r\n")
      save
    end
    File.rename(File.join(@hub, "memory/a.md"), File.join(@hub, "memory/b.md"))
    save

    assert_equal ["+0\r\n", "+1\r\n", "-1\r\n"], patches("memory/a.md").map { it.lines.last }
    assert_equal ["deleted file mode 100644\n", "new file mode 100644\n"], patches("memory").last.lines.grep(/mode/)
  end

  # Text as the automatic merge takes it: no other byte reaches the terminal.
  def test_a_file_that_is_not_text_gets_a_line
    nul_after = "#{"x\n" * 5000}\0\n"
    {"nul" => "a\0\e[31m", "latin" => "caf\xE9\n", "late" => nul_after}.each do |name, content|
      write("memory/#{name}", content)
      save

      patch = patches("memory/#{name}").first

      assert patch.end_with?("\nnot a text file: its content is not shown\n"), patch
      refute_match(/[\0\e\xE9]/n, patch.b)
      assert_includes patch, "b/memory/#{name}\n"
    end
    # The name is not the content: a text file whose name is not UTF-8 has its lines.
    write("memory/caf\xE9".b, "text\n")
    save

    assert_equal "new file mode 100644\n--- /dev/null\n+++ b/memory/caf\xE9\n@@ -0,0 +1 @@\n+text\n".b, patches("memory/caf\xE9".b).first.b
    # A line that looks like the ones of wt or of Git.
    write("memory/marks", "\x01 {}\ndiff --git a/x b/x\nBinary files \n@@ -1 +1 @@\n")
    save

    assert_equal "+\x01 {}\n+diff --git a/x b/x\n+Binary files \n+@@ -1 +1 @@\n", patches("memory/marks").first.lines.last(4).join
  end

  # Section 14, E60: nothing of the Git of the user counts, in the environment or in its files.
  def test_the_configuration_of_the_user_changes_nothing
    write("memory/a.md", "a\nb\nc\n")
    hostile = hostile_git
    with_env(hostile) { save }
    write("memory/a.md", "a\r\nb\nc\nd\n")
    with_env(hostile) { save(worktree: "/w") }
    plain = @versions.log("memory/a.md")

    assert_equal [["memory/a.md", ["100644", "a\r\nb\nc\nd\n"]]], saved.to_a
    assert_equal "--- a/memory/a.md\n+++ b/memory/a.md\n@@ -1,3 +1,4 @@\n-a\n+a\r\n b\n c\n+d\n", plain.last.patch
    assert_equal plain, with_env(hostile) { @versions.log("memory/a.md") }
    with_env(hostile) { @versions.compact }

    assert_equal plain, @versions.log("memory/a.md")
    refute_path_exists File.join(sandbox, "ran"), "a hook of the user ran"
    assert_equal ["", "sha1", "files"], [git(sandbox, "--git-dir", history, "remote"),
      *%w[--show-object-format --show-ref-format].map { git(sandbox, "--git-dir", history, "rev-parse", it).chomp }]
    refute_path_exists File.join(history, "hooks")
  end

  # A Git whose own default is another format (finding #5 of the review of PR #21): the locks that wt
  # removes are the ones of the format "files".
  def test_the_format_of_the_references_is_not_the_default_of_git
    other = Class.new(Wt::Runner) do
      def run(program, *arguments, **, &) = super(program, "-c", "init.defaultRefFormat=reftable", *arguments, **, &)
    end
    git(sandbox, "-c", "init.defaultRefFormat=reftable", "init", "-q", "probe")

    assert_equal "reftable", git(File.join(sandbox, "probe"), "rev-parse", "--show-ref-format").chomp
    save(with: versions(other.new))

    assert_equal "files", git(sandbox, "--git-dir", history, "rev-parse", "--show-ref-format").chomp
  end

  def test_only_the_user_reads_the_versions
    old = File.umask(0)
    save

    assert_equal 0o700, File.stat(history).mode & 0o7777
    assert_equal ["history.git"], Dir.children(@state)
  ensure
    File.umask(old)
  end

  # Every point where Git stops: the last version stays, and the next save goes on without help.
  def test_a_save_that_stops_leaves_the_last_version
    write("memory/a.md", "one\n")
    save
    write("memory/a.md", "two\n")
    failures = {
      "the disk is full" => ->(_) { raise Errno::ENOSPC },
      "a signal killed Git" => ->(_) { Wt::Runner::Result.new(stdout: "", stderr: "", status: nil) },
      "Git refused" => ->(_) { Wt::Runner::Result.new(stdout: "", stderr: "fatal: no\nmore\n", status: 128) }
    }
    failures.each do |name, block|
      message = versions(Intercepted.new("fast-import", &block)).save(PATHS)

      assert message.start_with?("cannot save the shared files in #{history}: "), message
      assert_equal({"memory/a.md" => ["100644", "one\n"]}, saved, name)
    end
    assert_includes versions(Intercepted.new("fast-import", &failures["Git refused"])).save(PATHS), "git fast-import failed (fatal: no)"
    # The lock of the branch that a killed Git left (section 14, E63).
    File.write(File.join(history, "refs/heads/main.lock"), "")
    save

    assert_equal ["one\n", "two\n"], patches("memory/a.md").map { it.lines.grep(/^\+[^+]/).join.delete("+") }
    assert_equal({"memory/a.md" => ["100644", "two\n"]}, saved)
  end

  # A stream that wt could not finish: without "feature done" Git would save the half that it read.
  def test_a_stream_cut_in_the_middle_saves_nothing
    write("memory/a.md", "one\n")
    save
    write("memory/a.md", "two\n")
    write("memory/b.md", "b\n")
    cut = Class.new(Wt::Runner) do
      def run(*, **, &feed)
        feed ? super { |stdin| stdin.write(StringIO.new("".b).tap(&feed).string.sub(/M 100644 inline "memory\/b.*/mn, "")) } : super
      end
    end

    assert_includes versions(cut.new).save(PATHS), "stream ends early"
    assert_equal({"memory/a.md" => ["100644", "one\n"]}, saved)
    assert_empty Dir.glob("fast_import_crash_*", base: history)
  end

  # The repository is built aside: a stop there leaves nothing in its place, and the next save starts again.
  def test_a_creation_that_stops_leaves_no_repository
    write("CLAUDE.md", "a\n")
    ["init", "fast-import"].each do |name|
      message = versions(Intercepted.new(name) { Wt::Runner::Result.new(stdout: "", stderr: "", status: nil) }).save(PATHS)

      assert_includes message, "cannot save the shared files in #{history}"
      assert_empty Dir.children(@state)
    end
    save

    assert_equal({"CLAUDE.md" => ["100644", "a\n"]}, saved)
  end

  # A branch that is gone, or a file in the place of the repository: wt writes nothing over it.
  def test_a_damaged_repository_is_left_as_it_is
    write("CLAUDE.md", "a\n")
    save
    File.unlink(File.join(history, "refs/heads/main"))
    before = snapshot(history)

    assert_includes @versions.save(PATHS), "cannot read the last version in #{history}"
    assert_raises(Wt::Error) { @versions.log("CLAUDE.md") }
    assert_raises(Wt::Error) { @versions.compact }
    assert_equal before, snapshot(history)
    # The way out.
    assert_operator @versions.clear, :>, 0
    save

    assert_equal 2, count
    @versions.clear
    File.write(history, "not a directory")

    assert_includes @versions.save(PATHS), "cannot save the shared files in #{history}"
    assert_equal "not a directory", File.read(history)
  end

  # The object of the last version is empty, as after a power cut without fsync.
  def test_a_compaction_that_fails_deletes_nothing
    write("CLAUDE.md", "a\n")
    save
    blob = Digest::SHA1.hexdigest("blob 2\0a\n")
    object = File.join(history, "objects", blob[0, 2], blob[2..])
    File.chmod(0o600, object)
    File.write(object, "")
    names = Dir.glob("objects/??/*", base: history)

    assert_includes assert_raises(Wt::Error) { @versions.compact }.message, "cannot compact #{history}"
    assert_equal names, Dir.glob("objects/??/*", base: history)
  end

  # Any message but the one of wt: no JSON, no object, no worktree, a worktree that is not Base64 text
  # (finding #6 of the review of PR #21).
  def test_a_commit_that_wt_did_not_write
    write("CLAUDE.md", "a\n")
    save
    tree = git(sandbox, "--git-dir", history, "rev-parse", "refs/heads/main^{tree}").chomp
    valid = {"version" => 1, "worktree" => ["/w"].pack("m0")}
    foreign = ["hi", "5", "null", "[]", *[{"version" => 2}, {"worktree" => "%%%"}, {"worktree" => 5}, {"worktree" => ["/w"]}].map { JSON.generate(valid.merge(it)) },
      JSON.generate(valid.except("worktree"))]
    [JSON.generate(valid), *foreign].each do |message|
      git(sandbox, "--git-dir", history, "update-ref", "refs/heads/main", git(sandbox, "--git-dir", history, "commit-tree", "-m", message, tree).chomp)
      next assert_equal ["/w"], @versions.log("CLAUDE.md").map(&:worktree) unless foreign.include?(message)

      assert_equal "#{history}: a saved version is not one that wt wrote", assert_raises(Wt::Error, message) { @versions.log("CLAUDE.md") }.message
    end
  end

  def test_the_compaction_keeps_every_version
    40.times do |n|
      write("memory/a.md", (1..200).map { "line #{it} #{"changed #{n}" if it == n}\n" }.join)
      save(worktree: "/w/#{n}")
    end
    before = @versions.log("memory/a.md")
    # The lock that a killed compaction leaves: Git says fatal and exits with 0 (section 14, E63).
    File.write(File.join(history, "packed-refs.lock"), "")
    sizes = @versions.compact

    assert_operator sizes.first, :>, sizes.last * 3
    assert_equal before, @versions.log("memory/a.md")
    assert_empty Dir.glob("objects/??/*", base: history)
    write("memory/a.md", "after\n")
    save

    assert_equal 41, @versions.log("memory/a.md").size
  end

  # Digest::SHA1 gives another digest for one update of 2**29 bytes or more, and Git does not: wt took
  # such a file for a changed one at every synchronization (finding #1 of the review of PR #21). A sparse
  # file has the size and no blocks.
  def test_a_large_file_is_saved_once
    File.open(File.join(@hub, "memory/large"), "w") { it.truncate(2**29) }
    2.times { save }

    assert_equal 2, count
  end

  # Finding #2 of the review of PR #21: a save that kept the whole file in memory stopped wt with a
  # NoMemoryError, which is no StandardError.
  def test_a_large_file_stays_out_of_the_memory
    size = 200_000_000
    File.open(File.join(@hub, "memory/large"), "w") { it.truncate(size) }
    code = <<~RUBY
      repository = Data.define(:state_dir, :main_worktree, :runner).new(#{@state.dump}, #{@hub.dump}, Wt::Runner.new)
      p Wt::Versions.new(repository).save(%w[memory])
      puts File.readlines("/proc/self/status").grep(/VmHWM/).first.split[1].to_i * 1024
    RUBY
    out, status = Open3.capture2e(RbConfig.ruby, "-I", File.expand_path("../../lib", __dir__), "-r", "wt", "-e", code)

    assert_predicate status, :success?, out
    assert_equal "nil", out.lines.first.chomp
    assert_includes 1...size, out.lines.last.to_i
    assert_equal [size], saved_sizes
  end

  # An agent writes the files again before wt sends them: the last one counts, and one that is gone is
  # left out. A file cut while it goes ends the stream: nothing is saved until the next synchronization.
  def test_a_file_that_changes_while_it_is_sent
    write("memory/a.md", "one\n")
    save
    write("memory/a.md", "two\n")
    write("memory/b.md", "b\n")
    late = Intercepted.new("fast-import") do |run|
      write("memory/a.md", "last\n")
      File.unlink(File.join(@hub, "memory/b.md"))
      run.call
    end
    save(with: versions(late))

    assert_equal({"memory/a.md" => ["100644", "last\n"]}, saved)
    write("memory/a.md", "cut\n")
    write("memory/c.md", "c\n")
    cut = versions
    cut.define_singleton_method(:open_file) { |path, &block| super(path) { |file, size, mode| block.call(file, size + 1, mode) } }

    assert_includes cut.save(PATHS), "cannot save the shared files in #{history}: git fast-import failed"
    assert_equal({"memory/a.md" => ["100644", "last\n"]}, saved)
    save

    assert_equal({"memory/a.md" => ["100644", "cut\n"], "memory/c.md" => ["100644", "c\n"]}, saved)
  end

  # A file that wt cannot read any more when it sends it: the warning names the file, and not Git.
  def test_a_file_that_cannot_be_read_while_it_is_sent
    write("memory/a.md", "one\n")
    save
    file = File.join(@hub, "memory/a.md")
    {
      "Too many levels of symbolic links" => -> { File.unlink(file).then { File.symlink("b.md", file) } },
      "Permission denied" => -> { File.chmod(0, file) }
    }.each do |reason, change|
      write("memory/a.md", "two\n")
      late = Intercepted.new("fast-import") { |run| change.call.then { run.call } }

      assert_equal "cannot save the shared files in #{history}: #{reason} @ rb_sysopen - #{file}", versions(late).save(PATHS)
      assert_equal({"memory/a.md" => ["100644", "one\n"]}, saved)
      File.unlink(file)
    end
    write("memory/a.md", "two\n")
    save

    assert_equal({"memory/a.md" => ["100644", "two\n"]}, saved)
  end

  # An agent replaces the file after wt listed it: no link is followed, and no pipe is waited for.
  def test_a_file_that_becomes_something_else
    write("CLAUDE.md", "a\n")
    File.symlink("../CLAUDE.md", File.join(@hub, "memory/link"))
    File.mkfifo(File.join(@hub, "memory/pipe"))
    open = ->(path) { @versions.send(:open_file, path) { flunk path } }

    assert_raises(Errno::ELOOP) { open.call("memory/link") }
    ["memory/pipe", "memory/gone", "memory"].each { assert_nil open.call(it), it }
    # The pipe is not a file to save, and stops nothing: Unison reports it.
    save

    assert_equal ["CLAUDE.md", "memory/link"], saved.keys
  end

  def test_the_line_of_the_compaction
    line = ->(before, after = nil, cleared: false) { Wt::CompactReport.lines(Wt::Compact::Report.new(dir: "/h", cleared:, before:, after:, code: 0, message: nil)) }

    assert_equal ["Compacted /h: 19.0 MB -> 800 KB"], line.call(18_967_000, 799_001)
    assert_equal ["Deleted every saved version in /h: 1.0 MB"], line.call(1_000_000, cleared: true)
    assert_equal ["No saved versions in /h"], line.call(nil)
  end

  def test_without_versions
    assert_equal [[], nil, nil], [@versions.log("CLAUDE.md"), @versions.compact, @versions.clear]
    assert_empty Dir.children(@state)
  end

  def test_the_deletion_of_every_version
    write("CLAUDE.md", "secret\n")
    save
    @versions.compact
    write("CLAUDE.md", "clean\n")
    save

    assert_operator @versions.clear, :>, 0
    assert_empty Dir.children(@state)
    save

    assert_equal ["+clean\n"], patches("CLAUDE.md").map { it.lines.last }
  end

  private

  # A Git whose every file and variable tries to change what wt saves or shows.
  def hostile_git
    xdg = File.join(sandbox, "xdg")
    hook = "#!/bin/sh\ntouch #{File.join(sandbox, "ran")}\nexit 1\n"
    %w[hooks template/hooks].product(%w[reference-transaction pre-auto-gc post-commit]).each do |path|
      File.chmod(0o755, write_file(xdg, path.join("/"), hook))
    end
    write_file(xdg, "git/attributes", "* -diff text eol=crlf\n")
    config = write_file(xdg, "git/config", <<~CONFIG)
      [core]
        autocrlf = true
        hooksPath = #{xdg}/hooks
        attributesFile = #{xdg}/git/attributes
      [commit]
        gpgSign = true
      [diff]
        noprefix = true
        external = false
      [color]
        ui = always
      [log]
        showSignature = true
      [init]
        defaultObjectFormat = sha256
      [gc]
        pruneExpire = now
    CONFIG
    {"XDG_CONFIG_HOME" => xdg, "GIT_CONFIG_GLOBAL" => config, "GIT_TEMPLATE_DIR" => "#{xdg}/template", "GIT_DEFAULT_HASH" => "sha256",
     "GIT_DEFAULT_REF_FORMAT" => "reftable", "GIT_EXTERNAL_DIFF" => "false", "GIT_DIFF_OPTS" => "--unified=0", "GIT_DIR" => xdg,
     "GIT_CONFIG_COUNT" => "1", "GIT_CONFIG_KEY_0" => "core.abbrev", "GIT_CONFIG_VALUE_0" => "5"}
  end

  def with_env(values)
    old = values.keys.to_h { [it, ENV.fetch(it, nil)] }
    ENV.update(values)
    yield
  ensure
    ENV.update(old)
  end
end
