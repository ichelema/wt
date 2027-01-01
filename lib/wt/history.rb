# frozen_string_literal: true

require "json"

module Wt
  # The history of the synchronizations, in <state>/state/history.jsonl (ICH-801; WT_PLAN.md, sections
  # 2 and 3): one line of JSON per entry, in the order of the runs, with the paths in Base64 like the
  # rest of the state. It is out of pairs/, so the entries of a pair stay after the pair is deleted.
  #
  # #add writes under the lock of the repository; #read takes none. The file only reports: whatever
  # its state is, it never stops a synchronization (decision of the user of 2026-12-22).
  class History
    # +changes+ is the number of items that Unison copied, deleted or merged, where a new directory is
    # one item with all it holds (section 14, E61); +merged+ the paths of the clean merges; +conflicts+
    # holds [path, reason, id] and +errors+ [path, reason], with a nil path for an error of the whole
    # pair, as in Sync::PairReport. +files+ holds the change of every other file that the run changed, one
    # of CHANGES by path, or is nil when wt could not tell them; +resolved+ the paths of the
    # conflicts that the run closed.
    Entry = Data.define(:time, :pair, :worktree, :outcome, :code, :registered, :changes, :merged, :conflicts, :errors, :files,
      :resolved) do
      def initialize(time:, pair:, worktree:, outcome:, code:, registered:, changes:, merged:, conflicts:, errors:,
        files: nil, resolved: [])
        super
      end

      # Whether the run says that +path+ reached both replicas: after an error of the path, or of the
      # whole pair, the merge may be in one replica only (ICH-808).
      def confirmed?(path) = errors.none? { |failed, _| failed.nil? || failed.b == path.b }
    end

    CHANGES = %w[create update delete].freeze

    # The entries that `wt log` shows and that a rewrite keeps. The file is written again only when
    # it holds SLACK more: a run adds one line, whatever the size of the file is.
    LIMIT = 1000
    SLACK = 100

    # How long a reader waits for the end of a line that another wt is writing.
    PARTIAL_SECONDS = 0.05

    def initialize(repository)
      @repository = repository
    end

    def path = File.join(@repository.state_dir, "state", "history.jsonl")

    # Adds +entry+ and returns nil, or why wt could not write it. The lines that are not valid go
    # with this write, as in results.json: the end of an interrupted write would spoil the new entry.
    def add(entry)
      # Bytes, as the stored lines: Ruby does not join UTF-8 text with bytes when neither is ASCII.
      line = "#{JSON.generate(dump(entry))}\n".b
      lines = stored_lines
      valid = lines.select { parse(it) }
      if valid.size == lines.size && lines.size < LIMIT + SLACK
        append(line)
      else
        AtomicFile.replace(path, path, [*valid.last(LIMIT - 1), line].join)
      end
      nil
    rescue => e
      # Any error: the files are already synchronized, and no fault of the history may say otherwise.
      "cannot write the history in #{path}: #{text(e.message)}"
    end

    # The last entries, from the oldest, and a message for every line that is not valid.
    def read
      lines = stored_lines
      if lines.any? && !lines.last.end_with?("\n")
        # Perhaps another wt is writing it now, and this command takes no lock.
        sleep PARTIAL_SECONDS
        lines = stored_lines
      end
      entries = lines.map { parse(it) }
      invalid = entries.each_index.reject { entries[it] }
      [entries.compact.last(LIMIT), invalid.map { "#{path}:#{it + 1}: not a valid entry; the next entry that wt writes removes it" }]
    rescue SystemCallError => e
      raise Error, "cannot read #{path}: #{e.message}"
    end

    private

    def stored_lines
      File.binread(path).lines
    rescue Errno::ENOENT
      []
    end

    # One line in one write. A write that fails halfway, for example on a full disk, is taken back.
    def append(line)
      File.open(path, File::WRONLY | File::APPEND | File::CREAT, 0o600) do |file|
        file.sync = true
        size = file.size
        begin
          file.write(line)
        rescue SystemCallError
          file.truncate(size)
          raise
        end
      end
    end

    def dump(entry)
      {"version" => 1, "time" => entry.time, "pair" => entry.pair, "worktree" => Pairs.encode(entry.worktree),
       "outcome" => entry.outcome, "code" => entry.code, "registered" => entry.registered, "changes" => entry.changes,
       "merged" => entry.merged.map { Pairs.encode(it) },
       "conflicts" => entry.conflicts.map { |path, reason, id| {"path" => Pairs.encode(path), "reason" => text(reason), "id" => id} },
       "errors" => entry.errors.map { |path, reason| {"path" => path && Pairs.encode(path), "reason" => text(reason)} },
       "files" => entry.files&.map { |path, change| {"path" => Pairs.encode(path), "change" => change} },
       "resolved" => entry.resolved.map { Pairs.encode(it) }}
    end

    # A message may quote a file name that is not valid UTF-8, and JSON text is UTF-8.
    def text(message) = message.dup.force_encoding(Encoding::UTF_8).scrub

    # The Entry of +line+, or nil when it is not what #dump writes. A line without its end was cut.
    def parse(line)
      data = JSON.parse(line) if line.end_with?("\n")
      return unless data.is_a?(Hash) && valid?(data)

      Entry.new(time: data["time"], pair: data["pair"], worktree: Pairs.decode(data["worktree"]), outcome: data["outcome"],
        code: data["code"], registered: data["registered"], changes: data["changes"], merged: data["merged"].map { Pairs.decode(it) },
        conflicts: data["conflicts"].map { [Pairs.decode(it["path"]), it["reason"], it["id"]] },
        errors: data["errors"].map { [it["path"] && Pairs.decode(it["path"]), it["reason"]] },
        files: data["files"]&.to_h { [Pairs.decode(it["path"]), it["change"]] }, resolved: data.fetch("resolved", []).map { Pairs.decode(it) })
    rescue JSON::ParserError, ArgumentError
      # ArgumentError: a time that is not valid UTF-8, which JSON.parse lets through.
      nil
    end

    def valid?(data)
      data["version"] == 1 && data["time"].is_a?(String) && data["time"].match?(Pairs::TIME) && data["pair"].is_a?(String) &&
        path?(data["worktree"]) && Pairs::OUTCOMES.include?(data["outcome"]) && data["code"].is_a?(Integer) &&
        [true, false].include?(data["registered"]) && data["changes"].is_a?(Integer) &&
        paths?(data["merged"]) && paths?(data.fetch("resolved", [])) && (data["files"].nil? || files?(data["files"])) &&
        reasons?(data["conflicts"]) { path?(it["path"]) && (it["id"].nil? || it["id"].is_a?(String)) } &&
        reasons?(data["errors"]) { it["path"].nil? || path?(it["path"]) }
    end

    def paths?(list) = list.is_a?(Array) && list.all? { path?(it) }

    def files?(list) = list.is_a?(Array) && list.all? { it.is_a?(Hash) && path?(it["path"]) && CHANGES.include?(it["change"]) }

    def reasons?(list) = list.is_a?(Array) && list.all? { it.is_a?(Hash) && it["reason"].is_a?(String) && yield(it) }

    def path?(text) = text.is_a?(String) && Pairs.base64?(text)
  end
end
