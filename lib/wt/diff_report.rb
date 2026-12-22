# frozen_string_literal: true

module Wt
  # The output of `wt diff`: the conflict and what a diff cannot show, the differences in the unified
  # format, then the command to run next. That last line begins like no line of a diff.
  module DiffReport
    def self.lines(report, quiet: false)
      entry = report.entry
      lines = ["[CONFLICT] #{SyncReport.short_name(report, entry.worktree)}: #{entry.path} (#{entry.kind})", "  id: #{entry.id}"]
      lines << "  interrupted: a 'wt resolve' stopped before it finished writing the replicas" if report.interrupted
      lines.concat((report.notes.map { "note: #{it}" } + report.details).map { "  #{it}" })
      same, changed = report.parts.partition { it.hunks.nil? }
      lines.concat(same.map { "  #{it.from.name} and #{it.to.name}: same content" })
      changed.each { lines << "--- #{it.from.name}/#{entry.path}" << "+++ #{it.to.name}/#{entry.path}" << it.hunks }
      lines << "action: #{report.interrupted || Output.resolve_command(entry.path, entry.worktree, "--manual")}"
    end
  end
end
