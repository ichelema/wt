# frozen_string_literal: true

module Wt
  # The output of `wt resolve`: the state of the conflict and the possible actions, the working
  # copies of --manual, or the result of an action followed by the lines of the synchronization of
  # every pair; or one JSON document.
  module ResolveReport
    VERSIONS = %w[hub worktree base candidate].freeze

    def self.lines(report, quiet: false)
      entry = report.entry
      name = SyncReport.short_name(report, entry.worktree)
      return written_lines(report, name) if written?(report)

      if report.interrupted
        return ["[INTERRUPTED] #{name}: #{entry.path} (#{entry.kind})", "  id: #{entry.id}", "  action: #{report.interrupted}"]
      end

      lines = ["[CONFLICT] #{name}: #{entry.path} (#{entry.kind})", "  id: #{entry.id}", "  opened: #{entry.opened}"]
      lines.concat(report.notes.map { "  note: #{it}" })
      lines.concat((report.action == :manual) ? copy_lines(report) : state_lines(entry))
      lines.concat(actions(report).map { "  action: #{it}" })
    end

    def self.json(report)
      entry = report.entry
      {
        ok: report.code == EXIT_OK, code: report.code, message: report.message, action: report.action&.to_s,
        conflict: {id: entry.id, pair: entry.pair, worktree: entry.worktree, path: entry.path, kind: entry.kind,
                   opened: entry.opened, status: entry.status, snapshots: entry.snapshots.size, analyzed: entry.analyzed,
                   snapshot: entry.snapshots.last},
        interrupted: report.interrupted, copies: report.copies, links: report.links, notes: report.notes,
        actions: actions(report), closed: report.closed, sync: report.sync && SyncReport.json(report.sync)
      }
    end

    # An action wrote the replicas: whether the entry is closed, then the synchronization.
    def self.written?(report) = !report.closed.nil?

    def self.written_lines(report, name)
      entry = report.entry
      option = "--#{report.action}"
      line = if report.closed
        "[RESOLVED] #{name}: #{entry.path} (#{entry.id}): written with #{option}; the conflict is closed"
      else
        "[OPEN] #{name}: #{entry.path} (#{entry.id}): written with #{option}; the conflict is still open"
      end
      [line, *(report.sync ? SyncReport.lines(report.sync, quiet: false) : [])]
    end

    def self.state_lines(entry)
      snapshot = entry.snapshots.last
      count = entry.snapshots.size
      analyzed = (entry.analyzed == count - 1) ? "yes" : "no: run --manual before an action"
      ["  hub: #{state(snapshot["hub"])}", "  worktree: #{state(snapshot["worktree"])}",
        "  base: #{snapshot["base"] ? "kept" : "none"}", "  candidate: #{snapshot["candidate"] ? "kept" : "none"}",
        "  snapshot #{count} analyzed: #{analyzed}"]
    end

    def self.state(state)
      case state["type"]
      when "file" then "file, mode #{state["mode"]}, sha256 #{state["sha256"]}"
      when "directory" then "directory, sha256 #{state["sha256"]}"
      when "symlink" then "symbolic link, sha256 #{state["sha256"]}"
      when "missing" then "missing"
      else "special file"
      end
    end

    # The working copies of --manual, and what a version that has none is.
    def self.copy_lines(report)
      snapshot = report.entry.snapshots.last
      VERSIONS.map do |version|
        shown = if report.copies[version] then report.copies[version]
        elsif report.links[version] then "symbolic link to #{report.links[version]}"
        elsif %w[base candidate].include?(version) then "none"
        else state(snapshot[version])
        end
        "  #{version}: #{shown}"
      end
    end

    # The commands that the agent can run next.
    def self.actions(report)
      entry = report.entry
      return [report.interrupted] if report.interrupted
      return [] if written?(report)

      command = ->(*options) { Output.resolve_command(entry.path, entry.worktree, *options) }
      first = (report.action == :manual) ? [] : [command.call("--manual")]
      first + [Output.resolve_command(entry.path, entry.worktree, "--apply", placeholder: "<merged-file>"), command.call("--root"), command.call("--local")]
    end

    private_class_method :written?, :written_lines, :state_lines, :state, :copy_lines, :actions
  end
end
