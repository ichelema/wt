# frozen_string_literal: true

require "test_helper"
require "tmpdir"

class AtomicFileTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir("wt-atomic")
    @file = File.join(@dir, "exclude")
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  # A file shared by a group (core.sharedRepository) keeps its group: the other users of the group
  # can still write it. A process that is not root cannot give a file away, so the owner is the user.
  def test_the_new_file_keeps_the_group_and_the_mode_of_the_file_it_replaces
    group = (Process.groups - [Process.egid]).first
    skip "the user has no supplementary group" unless group
    File.write(@file, "old\n")
    File.chown(-1, group, @file)
    File.chmod(0o664, @file)

    assert Wt::AtomicFile.replace(@file, @file, "new\n")

    stat = File.stat(@file)
    assert_equal ["new\n", group, 0o664], [File.read(@file), stat.gid, stat.mode & 0o7777]
  end

  def test_a_new_file_gets_the_owner_and_the_group_of_the_process
    assert Wt::AtomicFile.replace(@file, @file, "new\n")

    stat = File.stat(@file)
    assert_equal [Process.euid, Process.egid], [stat.uid, stat.gid]
  end
end
