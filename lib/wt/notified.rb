# frozen_string_literal: true

require "fileutils"
require "json"

module Wt
  # The registry of what the Stop hook of Claude Code already told the model, in
  # state/notified.json (WT_PLAN.md, section 9): one mark for each session and each entry that
  # stopped one of its turns, so that a session stops once for the same open conflict (decisions
  # of the user of 2026-12-18). The key of a mark is the id of a conflict, or ATTACH and the
  # worktree in Base64 for a worktree with its own shared files and no pair (decision of the user
  # of 2026-12-19). Read and written under the lock of wt.
  class Notified
    Mark = Data.define(:session, :key, :time)

    VERSION = 1
    ATTACH = "attach:"

    def initialize(repository)
      @path = File.join(repository.state_dir, "state", "notified.json")
    end

    attr_reader :path

    # The key of a worktree to attach.
    def self.attach_key(worktree) = "#{ATTACH}#{Pairs.encode(worktree)}"

    # The worktree of an attach key, or nil for the key of a conflict.
    def self.worktree(key) = (Pairs.decode(key.delete_prefix(ATTACH)) if key.start_with?(ATTACH))

    # The valid marks. A file that is missing or not valid, and a mark that is not valid, count as
    # none: the registry only saves stops, and what it loses costs one more stop for each session
    # (reading approved with the plan of ICH-779, R15). #discarded? then says that the file needs
    # to be written again.
    def read
      @discarded = false
      data = JSON.parse(File.read(path))
      marks = data["notified"] if data.is_a?(Hash) && data["version"] == VERSION
      valid = marks.is_a?(Array) ? marks.filter_map { mark(it) } : []
      @discarded = !marks.is_a?(Array) || valid.size != marks.size
      valid
    rescue Errno::ENOENT
      []
    rescue SystemCallError, JSON::ParserError, EncodingError
      @discarded = true
      []
    end

    def discarded? = @discarded

    # Replaces the registry with +marks+. The rename makes the file appear whole or not at all.
    def write(marks)
      data = {"version" => VERSION, "notified" => marks.map { {"session" => it.session, "key" => it.key, "time" => it.time} }}
      FileUtils.mkdir_p(File.dirname(path))
      temporary = "#{path}.tmp"
      File.open(temporary, File::WRONLY | File::CREAT | File::TRUNC, 0o600) do |file|
        file.write("#{JSON.pretty_generate(data)}\n")
        file.fsync
      end
      File.rename(temporary, path)
    rescue SystemCallError => e
      raise Error, "cannot write #{path}: #{e.message}"
    end

    private

    def mark(data)
      return unless data.is_a?(Hash)

      session, key, time = data.values_at("session", "key", "time")
      return unless session.is_a?(String) && !session.empty? && time.is_a?(String) && key?(key)

      Mark.new(session:, key:, time:)
    end

    def key?(key)
      return false unless key.is_a?(String)

      worktree = key.delete_prefix(ATTACH)
      key.match?(ConflictRegistry::ID) || (key.start_with?(ATTACH) && !worktree.empty? && Pairs.base64?(worktree))
    end
  end
end
