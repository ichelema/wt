# frozen_string_literal: true

module Wt
  # The work of `wt hook stop` under the lock (WT_PLAN.md, section 9): `wt sync --all`, then the
  # entries of the scope of the session against the registry of what the hook already told it.
  #
  # The scope (decisions of the user of 2026-12-18 and 2026-12-19): from the main worktree every
  # pair, from a linked worktree its own pair. An entry is a conflict with an id in the report of
  # the synchronization, whatever its exit code, or a worktree with its own shared files that wt
  # did not register (D14). A pair without a worktree is not in the report: its open conflicts,
  # [MISSING] in `wt conflicts --all`, are never told.
  class StopHook
    # +key+ names the entry in Notified; +lines+ are what the model reads; +name+ is the short form
    # of the reminder for the user.
    Item = Data.define(:key, :lines, :name) do
      # The command that lists the entry: `wt conflicts` knows only the registry of the conflicts.
      def command = key.start_with?(Notified::ATTACH) ? "wt status" : "wt conflicts --all"
    end

    # +fresh+: the entries that this session was not told yet and that the report shows whole;
    # +known+: the ones it was told, or every entry for a session without an id.
    # +unsent+ is nil when the marks of +fresh+ are written, otherwise the message of the failure.
    # +code+ and +message+ are the ones of the synchronization; +main+ is its main worktree.
    Result = Data.define(:fresh, :known, :unsent, :code, :message, :main)

    # +session+ is the session_id of Claude Code, or nil: a session without an id is never stopped.
    def initialize(dir:, session:)
      @dir = dir
      @session = session
    end

    # Raises the Error of a synchronization that did not run: the lock (11), the configuration (20).
    def run
      Sync.locked(@dir) { |repository, config| locked(repository, config) }
    rescue SystemCallError => e
      raise Error, "cannot synchronize: #{e.message}"
    end

    private

    def locked(repository, config)
      report = Sync.new(all: true, dir: @dir).run_locked(repository, config)
      items = items(report, repository)
      notified = Notified.new(repository)
      before = notified.read
      marks = before.select { alive?(it.key, repository) }
      known, untold = items.partition { |item| marks.any? { it.session == @session && it.key == item.key } }
      fresh = @session ? shown(untold) : []
      known = items unless @session
      marks += fresh.map { Notified::Mark.new(session: @session, key: it.key, time: Pairs.now) }
      unsent = write(notified, marks, before, fresh)
      Result.new(fresh:, known:, unsent:, code: report.code, message: report.message, main: report.main)
    end

    # The entries of the scope of the session, which is the worktree of its directory. The report
    # names the worktrees as Git lists them, and so does the repository: they compare as bytes.
    def items(report, repository)
      session = repository.toplevel.b
      everything = session == repository.main_worktree.b
      pairs = report.pairs.select { everything || it.worktree.b == session }
      conflicts = pairs.flat_map do |pair|
        name = SyncReport.short_name(report, pair.worktree)
        pair.conflicts.filter_map do |path, reason, id|
          next unless id

          lines = ["[CONFLICT] #{name}: #{path} (#{reason})", "  id: #{id}", "  action: #{SyncReport.resolve_action(pair, path)}"]
          Item.new(key: id, lines:, name: "#{path} in #{name}")
        end
      end
      unregistered = report.unregistered.select { everything || it.worktree.b == session }.map do |entry|
        name = SyncReport.short_name(report, entry.worktree)
        Item.new(key: Notified.attach_key(entry.worktree), lines: attach_lines(report, entry), name: "#{name} to attach")
      end
      conflicts + unregistered
    end

    # The new entries that the report of a stop shows whole, at least the first: an entry that the
    # model does not read must not be marked (R12). The others stay new, and the next end of the
    # turn shows them, so every stop shows one more entry and the stops end.
    def shown(untold)
      size = 0
      # Not take_while.with_index: in a binary made by Spinel it returns nil here.
      kept = []
      untold.each do |item|
        size += item.lines.sum { ClaudeHook.cut(it).bytesize + 1 }
        break unless kept.empty? || size <= ClaudeHook::REPORT_LIMIT

        kept << item
      end
      kept
    end

    def attach_lines(report, entry) = SyncReport.unregistered_lines(report.with(unregistered: [entry]))

    # Whether the mark of +key+ still names something open (reading approved with the plan of
    # ICH-779, R7): a conflict whose entry is open and whose pair has its worktree; a worktree that
    # Git lists and that has no pair with a base, the rule by which Sync#resolve leaves it to attach. When wt cannot read what decides it, the mark stays: losing it
    # would stop every session once more.
    def alive?(key, repository)
      worktree = Notified.worktree(key)
      return attachable?(worktree, repository) if worktree

      entry = open_entries(repository).find { it.id == key }
      entry ? current_pairs(repository).key?(entry.pair) : !@open_complete
    rescue Error
      true
    end

    # wt sync looks only at the usable worktrees: one that Git lists without its directory is skipped.
    def attachable?(worktree, repository)
      return false unless repository.linked_worktrees.find { it.path.b == worktree.b }&.usable?

      pair = pairs(repository).find(worktree)
      !(pair && pairs(repository).synchronized?(pair))
    end

    # The open entries of the registry of the conflicts. An entry that wt cannot read may be the one
    # of a mark: then a mark without an open entry stays.
    def open_entries(repository)
      @open_entries ||= begin
        valid, invalid = ConflictRegistry.new(repository).entries
        @open_complete = invalid.empty?
        valid.select { it.status == "open" }
      end
    end

    def current_pairs(repository)
      @current_pairs ||= Status.current_pairs(repository, pairs(repository), pairs(repository).all)
    end

    def pairs(repository) = (@pairs ||= Pairs.new(repository))

    # Writes the marks when they changed, or when the file held what is not valid. Returns the
    # failure of a write that leaves a mark of +fresh+ out: that entry must not stop the turn, or the
    # next turn would find it new again, and stop again (R8).
    def write(notified, marks, before, fresh)
      notified.write(marks) if marks != before || notified.discarded?
      nil
    rescue Error => e
      e.message if fresh.any?
    end
  end
end
