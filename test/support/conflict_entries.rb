# frozen_string_literal: true

require "json"

# The registry of the conflicts in @state/conflicts, read as a test sees it. Include it in a test
# class that sets @state to the state directory of wt (.git/unison).
module ConflictEntries
  ID = /\Ac-\h{8}\z/

  def conflicts_dir = File.join(@state, "conflicts")

  # The metadata.json of every entry, by id, with the worktree and the path decoded.
  def conflict_entries
    Dir.children(conflicts_dir).grep(ID).sort.to_h do |id|
      data = JSON.parse(File.read(File.join(conflicts_dir, id, "metadata.json")))
      [id, data.merge("worktree" => decoded(data["worktree"]), "path" => decoded(data["path"]))]
    end
  end

  # The id of the only open entry of +path+, of the pair of +worktree+ when it is given.
  def conflict_id(path, worktree = nil)
    ids = conflict_entries.select do |_, data|
      data["path"].b == path.b && data["status"] == "open" && (worktree.nil? || data["worktree"].b == worktree.b)
    end.keys

    assert_equal 1, ids.size, "open entries of #{path.inspect}: #{ids}"
    ids.first
  end

  def decoded(text) = text.unpack1("m0").force_encoding(Encoding::UTF_8)
end
