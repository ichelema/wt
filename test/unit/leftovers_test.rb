# frozen_string_literal: true

require "test_helper"
require "json"
require_relative "../support/git_sandbox"

# The leftovers of an interrupted merge (ICH-741; WT_PLAN.md, section 7), without Unison: what wt
# finds in a replica, and how it moves it into <state>/state/merge-leftovers/, in a real repository.
class LeftoversTest < Minitest::Test
  include GitSandbox

  PATHS = %w[CLAUDE.md handoff.md memory .claude/settings.json].freeze
  HASH = "0cfa31876d3b5cf8492bdcd0cad5da9c"
  FOLDER = /\A\d{8}T\d{6}Z-\h{8}\z/
  TIME = /\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\z/

  # File.rename across file systems for the sources below the path that a test sets: the copy of
  # wt renames its temporary file inside the state, which stays a real rename.
  module CrossDevice
    def rename(from, to)
      below = Thread.current[:wt_test_cross_device]
      raise Errno::EXDEV, from.to_s if below && from.to_s.b.start_with?(below.b)

      super
    end
  end
  File.singleton_class.prepend(CrossDevice)

  def setup
    @main = create_repo("repo")
    @repository = Wt::Repository.discover(@main)
    @parent = File.join(@main, ".git", "unison", "state", "merge-leftovers")
  end

  def find(paths = PATHS) = Wt::Leftovers.find(@repository, @main, paths)

  # The leftovers that Leftovers.move yields, in order.
  def move(paths = PATHS)
    moved = []
    Wt::Leftovers.move(@repository, @main, paths) { moved << it }
    moved
  end

  def folders = Dir.exist?(@parent) ? Dir.children(@parent).sort.map { File.join(@parent, it) } : []

  def metadata(folder) = JSON.parse(File.read(File.join(folder, "metadata.json")))

  def mode(path) = File.lstat(path).mode & 0o777

  def cross_device
    Thread.current[:wt_test_cross_device] = File.join(@main, "memory", "")
    yield
  ensure
    Thread.current[:wt_test_cross_device] = nil
  end

  def test_find_looks_inside_a_shared_directory_without_following_links_or_entering_a_leftover
    outside = File.join(sandbox, "outside")
    write_file(outside, ".unison.merge1-out.md", "out\n")
    write_file(@main, "memory/a.md", "a\n")
    write_file(@main, "memory/.unison.merge1-a.md", "hub\n")
    write_file(@main, "memory/.unison.other", "other\n")
    write_file(@main, "memory/sub/deep/.unison.mergenew1-b.md", "new\n")
    write_file(@main, "memory/.unison.mergedir/.unison.merge1-inner.md", "inner\n")
    File.symlink(outside, File.join(@main, "memory/link"))
    File.symlink("a.md", File.join(@main, "memory/.unison.merge2-link"))

    assert_equal %w[memory/.unison.merge1-a.md memory/.unison.merge2-link memory/.unison.mergedir
      memory/sub/deep/.unison.mergenew1-b.md], find
    assert(find.all? { it.encoding == Encoding::BINARY })
  end

  def test_find_takes_only_the_exact_siblings_of_a_shared_file
    siblings = Wt::Leftovers::SIBLINGS.map { ".unison.merge#{it}-CLAUDE.md" }
    siblings.each { write_file(@main, it, "#{it}\n") }
    write_file(@main, ".unison.mergeX-CLAUDE.md", "not a leftover\n")
    write_file(@main, ".unison.merge1-CLAUDE.md.bak", "not a leftover\n")
    write_file(@main, ".unison.merge1-other.md", "not a shared path\n")
    write_file(@main, "handoff.md", "handoff\n")
    write_file(@main, ".unison.mergearch-handoff.md", "base\n")
    write_file(@main, ".claude/.unison.merge2-settings.json", "{}\n")
    write_file(@main, ".claude/.unison.merge1-other.json", "{}\n")

    assert_equal [*siblings, ".unison.mergearch-handoff.md", ".claude/.unison.merge2-settings.json"], find
  end

  def test_find_leaves_out_a_sibling_that_git_tracks
    commit_file(@main, ".unison.merge2-CLAUDE.md", "tracked\n")
    commit_file(@main, ".claude/.unison.merge1-settings.json", "tracked\n")
    write_file(@main, ".unison.merge1-CLAUDE.md", "hub\n")

    assert_equal [".unison.merge1-CLAUDE.md"], find
  end

  # A sibling that is a directory holding a file that Git tracks is code of the project too: moving
  # it would take the tracked file out of the checkout.
  def test_find_leaves_out_a_sibling_directory_with_a_tracked_file
    commit_file(@main, ".unison.merge1-CLAUDE.md/tracked", "tracked\n")
    commit_file(@main, ".claude/.unison.mergearch-settings.json/deep/tracked", "tracked\n")
    write_file(@main, ".unison.merge2-CLAUDE.md/untracked", "hub\n")

    assert_equal [".unison.merge2-CLAUDE.md"], find
  end

  # A shared file whose name is legal but too long for the prefix of a leftover: no leftover can
  # have that name, so there is none, and the search does not fail.
  def test_find_next_to_a_shared_file_with_a_long_name_finds_nothing
    long = "#{"n" * 248}.md"[0, 248]
    write_file(@main, long, "hub\n")

    assert_empty find([long])
  end

  # A directory below +top+ whose absolute path takes +size+ bytes, in components of at most 200
  # bytes. Returns its path relative to the repository.
  def deep_dir(top, size)
    parts = [top]
    until (remaining = size - File.join(@main, *parts).bytesize) <= 0
      parts << ("d" * ((remaining - 1 <= 200) ? remaining - 1 : 150))
    end
    FileUtils.mkdir_p(File.join(@main, *parts))
    File.join(*parts)
  end

  # Writes +name+ inside the directory +relative+ by a relative path, from a child process that
  # starts there: its absolute path may be longer than PATH_MAX. Yields, then removes what it
  # wrote, which rm_rf could not.
  def written_below(relative, name, content)
    dir = File.join(@main, relative)
    system("sh", "-c", 'mkdir -p "$(dirname "$1")" && printf %s "$2" > "$1"', "sh", name, content, chdir: dir, exception: true)
    yield
  ensure
    system("rm", "-rf", "--", name.split("/").first, chdir: dir, exception: true)
  end

  def read_below(relative, name) = IO.popen(["cat", "--", name], chdir: File.join(@main, relative), &:read)

  # PATH_MAX is 4096 bytes: the sibling of a shared file in a deep directory has an absolute path too
  # long for the file system, while its name is short. It is a leftover all the same: found, and
  # never taken for missing. wt cannot move it, so the run of Unison does not start.
  def test_a_sibling_beyond_path_max_is_found_and_stops_the_move
    deep = deep_dir("notes", 4080)
    write_file(@main, File.join(deep, "note"), "shared\n")

    written_below(deep, ".unison.merge1-note", "hub\n") do
      assert_equal [File.join(deep, ".unison.merge1-note")], find([File.join(deep, "note")])
      error = assert_raises(Wt::Error) { move([File.join(deep, "note")]) }

      assert_includes error.message, "cannot move the leftover of an interrupted merge"
      assert_equal "hub\n", read_below(deep, ".unison.merge1-note")
      assert_empty folders
    end
  end

  # Inside a shared directory an entry whose absolute path is too long cannot be read: the search
  # stops with an error, never skips what may be below it.
  def test_a_directory_beyond_path_max_stops_the_search
    deep = deep_dir("memory", 4080)

    written_below(deep, "child-of-a-deep-dir/.unison.merge1-x.md", "hub\n") do
      error = assert_raises(Wt::Error) { find(["memory"]) }

      assert_includes error.message, "cannot look for the leftovers of an interrupted merge"
    end
  end

  # The archive of a pair, whose hash is in the names of the temporary files of its transfers.
  def archive(hash = HASH)
    write_file(@main, ".git/unison/pairs/0123456789abcdef/ar#{hash}")
    hash
  end

  # The temporary files of Unison (E67): inside a shared directory, next to a shared file and next to a
  # shared directory, a file or a directory, with a long name cut by Unison. The ones of another
  # program, of a path that is not shared, or that Git tracks are not leftovers.
  def test_find_takes_the_temporary_files_of_the_pairs
    archive
    long = "#{"n" * 200}.md"
    cut = ".unison.#{"n" * 59}#{"f" * 32}.#{HASH}.unison.tmp"
    names = [".unison.CLAUDE.md.#{HASH}.unison.tmp", ".unison.memory.#{HASH}.unison.tmp/a.md", cut, "memory/.unison.a\nb.md.#{HASH}.unison.tmp",
      "memory/sub/.unison.d.#{HASH}.unison.tmp/.unison.e.#{HASH}.unison.tmp"]
    others = [".unison.CLAUDE.md.#{"0" * 32}.unison.tmp", ".unison.notes.md.#{HASH}.unison.tmp", "memory/.unison.wt-0123456789abcdef.unison.tmp",
      "memory/.unison.a.md.#{HASH}.unison.tmp.bak", "memory/.unison.tmp"]
    [*names, *others].each { write_file(@main, it, "half\n") }
    commit_file(@main, ".unison.handoff.md.#{HASH}.unison.tmp", "tracked\n")

    assert_equal ["memory/.unison.a\nb.md.#{HASH}.unison.tmp", "memory/sub/.unison.d.#{HASH}.unison.tmp", ".unison.CLAUDE.md.#{HASH}.unison.tmp",
      ".unison.memory.#{HASH}.unison.tmp", cut], find([*PATHS, long])
  end

  def test_find_without_archives_takes_no_temporary_file
    write_file(@main, "memory/.unison.a.md.#{HASH}.unison.tmp", "half\n")

    assert_empty find
    archive
    File.chmod(0o000, File.join(@main, ".git/unison/pairs/0123456789abcdef"))

    assert_empty find
  end

  def test_find_in_missing_shared_paths_finds_nothing
    assert_empty find
    assert_empty find(["memory/missing", "notes/todo.md"])
  end

  def test_list_moves_nothing
    write_file(@main, "memory/.unison.merge1-a.md", "hub\n")
    write_file(@main, ".unison.merge1-CLAUDE.md", "hub\n")

    listed = Wt::Leftovers.list(@repository, @main, PATHS)

    assert_equal [[@main, "memory/.unison.merge1-a.md", nil], [@main, ".unison.merge1-CLAUDE.md", nil]], listed.map { [it.root, it.path, it.moved_to] }
    assert(listed.all? { it.path.encoding == Encoding::UTF_8 })
    refute_path_exists File.join(@main, ".git", "unison")
    assert_path_exists File.join(@main, "memory/.unison.merge1-a.md")
  end

  def test_move_gives_every_leftover_a_private_folder_with_its_metadata
    file = write_file(@main, "memory/.unison.merge1-a.md", "hub\n")
    File.chmod(0o644, file)
    write_file(@main, "memory/.unison.mergedir/inner.md", "inner\n")
    File.symlink("a.md", File.join(@main, "memory/.unison.merge2-a.md"))
    write_file(@main, ".unison.mergearch-CLAUDE.md", "base\n")
    paths = %w[memory/.unison.merge1-a.md memory/.unison.merge2-a.md memory/.unison.mergedir .unison.mergearch-CLAUDE.md]

    moved = move

    assert_equal paths, moved.map(&:path)
    assert_equal [@main], moved.map(&:root).uniq
    assert_equal folders, moved.map(&:moved_to).sort
    assert_equal 0o700, mode(@parent)
    moved.each do |leftover|
      folder = leftover.moved_to

      assert_match FOLDER, File.basename(folder)
      assert_equal [0o700, 0o600], [mode(folder), mode(File.join(folder, "metadata.json"))]
      data = metadata(folder)

      assert_equal [1, @main, leftover.path], [data["version"], Wt::Pairs.decode(data["root"]), Wt::Pairs.decode(data["path"])]
      assert_match TIME, data["time"]
      assert_equal %w[file metadata.json], Dir.children(folder).sort
      refute_path_exists File.join(@main, leftover.path)
    end
    copy = ->(index) { File.join(moved[index].moved_to, "file") }

    assert_equal ["hub\n", 0o600], [File.read(copy.call(0)), mode(copy.call(0))]
    assert_equal "a.md", File.readlink(copy.call(1))
    assert_equal "inner\n", File.read(File.join(copy.call(2), "inner.md"))
    assert_equal "base\n", File.read(copy.call(3))
    assert_empty find
  end

  def test_two_leftovers_with_the_same_name_get_two_folders
    write_file(@main, "memory/.unison.merge1-a.md", "first\n")
    first = move
    write_file(@main, "memory/.unison.merge1-a.md", "second\n")
    second = move

    assert_equal 2, folders.size
    assert_equal folders, (first + second).map(&:moved_to).sort
    assert_equal ["first\n", "second\n"], (first + second).map { File.read(File.join(it.moved_to, "file")) }
  end

  def test_a_name_that_is_not_utf8_keeps_its_bytes
    name = "memory/.unison.merge1-caf\xE9.md".b
    write_file(@main, name, "hub\n")

    moved = move

    assert_equal [name], moved.map { it.path.b }
    assert_equal Encoding::UTF_8, moved.first.path.encoding
    assert_equal name, metadata(moved.first.moved_to)["path"].unpack1("m0")
  end

  # The ones before the failure stay moved and reported; the failure names the path.
  def test_a_leftover_that_cannot_move_raises_with_its_path
    write_file(@main, "memory/.unison.merge1-a.md", "hub\n")
    stuck = write_file(@main, "memory/sub/.unison.merge1-b.md", "stuck\n")
    File.chmod(0o555, File.dirname(stuck))
    moved = []

    error = assert_raises(Wt::Error) { Wt::Leftovers.move(@repository, @main, PATHS) { moved << it } }

    assert_match(/\Acannot move the leftover of an interrupted merge #{Regexp.escape(stuck)} out of the replica: Permission denied @ .*; Unison did not run, or it would propagate it\z/,
      error.message)
    assert_equal ["memory/.unison.merge1-a.md"], moved.map(&:path)
    assert_equal "stuck\n", File.read(stuck)
    # The failed move takes back its folder: only the one of the moved leftover is left.
    assert_equal moved.map(&:moved_to), folders
  end

  def test_a_directory_that_cannot_be_read_raises
    locked = File.join(@main, "memory/locked")
    FileUtils.mkdir_p(locked)
    File.chmod(0o000, locked)

    error = assert_raises(Wt::Error) { find }

    assert_match(/\Acannot look for the leftovers of an interrupted merge in #{Regexp.escape(locked)}: Permission denied @ /,
      error.message)
  end

  # Across file systems a rename fails with EXDEV: a regular file is copied, then removed.
  def test_across_file_systems_a_regular_file_is_copied
    source = write_file(@main, "memory/.unison.merge1-a.md", "hub\n" * 1000)

    moved = cross_device { move }

    target = File.join(moved.first.moved_to, "file")

    assert_equal ["hub\n" * 1000, 0o600], [File.read(target), mode(target)]
    assert_equal %w[file metadata.json], Dir.children(moved.first.moved_to).sort
    refute_path_exists source
  end

  def test_across_file_systems_a_link_is_created_again
    source = File.join(@main, "memory/.unison.merge2-a.md")
    FileUtils.mkdir_p(File.dirname(source))
    File.symlink("../elsewhere/a.md", source)

    moved = cross_device { move }

    assert_equal "../elsewhere/a.md", File.readlink(File.join(moved.first.moved_to, "file"))
    refute File.symlink?(source)
  end

  # The temporary copy of a new directory, with the permissions and the links of the original.
  def test_across_file_systems_a_directory_is_copied_with_what_it_holds
    archive
    source = File.join(@main, "memory/.unison.d.#{HASH}.unison.tmp")
    write_file(source, "sub/a.md", "a\n")
    File.symlink("/nowhere", File.join(source, "sub/link"))
    File.chmod(0o555, File.join(source, "sub"))
    File.chmod(0o555, source)

    moved = cross_device { move }
    target = File.join(moved.first.moved_to, "file")

    assert_equal ["a\n", "/nowhere"], [File.read(File.join(target, "sub/a.md")), File.readlink(File.join(target, "sub/link"))]
    assert_equal %w[file metadata.json], Dir.children(moved.first.moved_to).sort
    refute_path_exists source
  end

  # A FIFO cannot be copied safely: it stays, and Unison does not run.
  def test_across_file_systems_anything_else_stays_where_it_is
    fifo = File.join(@main, "memory/.unison.merge1-fifo")
    FileUtils.mkdir_p(File.dirname(fifo))
    File.mkfifo(fifo)

    error = assert_raises(Wt::Error) { cross_device { move } }

    assert_includes error.message, "cannot move the leftover of an interrupted merge #{fifo} out of the replica: "
    assert_includes error.message, "#{fifo} is not a regular file, a link or a directory; Unison did not run, or it would propagate it"
    assert File.pipe?(fifo)
  end
end
