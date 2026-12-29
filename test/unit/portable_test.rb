# frozen_string_literal: true

require "test_helper"
require "tmpdir"

class PortableTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir("wt-portable")
    @umask = File.umask
  end

  def teardown
    File.umask(@umask)
    FileUtils.rm_rf(@dir)
  end

  def modes(*names) = names.map { File.stat(File.join(@dir, it)).mode & 0o7777 }

  # The copies of wt are private at every level, as with FileUtils.mkdir_p: not only the last one.
  def test_every_new_directory_gets_the_mode_whatever_the_umask_is
    [0o000, 0o022, 0o777].each_with_index do |umask, index|
      File.umask(umask)
      Wt::Portable.mkdir_p(File.join(@dir, "a#{index}/b/c"), mode: 0o700)

      assert_equal [0o700], modes("a#{index}", "a#{index}/b", "a#{index}/b/c").uniq, umask.to_s(8)
    end
  end

  def test_without_a_mode_the_umask_decides_and_a_directory_that_exists_keeps_its_own
    File.umask(0o027)
    Wt::Portable.mkdir_p(File.join(@dir, "a/b/"))
    Wt::Portable.mkdir_p(File.join(@dir, "a"), mode: 0o700)

    assert_equal [0o750, 0o750], modes("a", "a/b")
  end

  def test_a_name_that_is_not_utf8
    path = File.join(@dir.b, "caf\xE9".b, "x".b)
    Wt::Portable.mkdir_p(path)

    assert_equal ["caf\xE9".b], Dir.children(@dir).map(&:b)
    assert File.directory?(path)
  end

  def test_a_file_in_the_way_is_an_error
    File.write(File.join(@dir, "file"), "")

    assert_raises(Errno::EEXIST) { Wt::Portable.mkdir_p(File.join(@dir, "file")) }
    assert_raises(Errno::ENOTDIR, Errno::EEXIST) { Wt::Portable.mkdir_p(File.join(@dir, "file/x")) }
  end
end
