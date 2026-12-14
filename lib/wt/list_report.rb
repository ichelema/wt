# frozen_string_literal: true

module Wt
  # The output of `wt list`: one line per worktree, a label first as in the other commands
  # (decision of the user of 2026-12-14), then the [MISSING] lines of `wt status`.
  module ListReport
    LABELS = {hub: "HUB", registered: "REGISTERED", not_registered: "NOT REGISTERED", prunable: "PRUNABLE",
              unusable: "UNUSABLE", error: "ERROR"}.freeze

    # `wt list` has no --quiet: +quiet+ is there for CLI#print_report. The hub is always the first
    # line: the errors of the whole list come last.
    def self.lines(report, quiet: false)
      lines = report.rows.map do |row|
        "[#{LABELS.fetch(row.kind)}] #{SyncReport.short_name(report, row.worktree)}: #{row.head}#{state(report, row)}"
      end
      report.missing.each { lines.concat(StatusReport.missing_lines(report, it)) }
      lines + report.errors.map { "[ERROR] #{it}" }
    end

    def self.state(report, row)
      case row.kind
      when :hub then ""
      when :registered then "; #{last(report, row.last)}"
      when :not_registered then "; 'wt status' tells whether it needs 'wt attach'"
      when :prunable then "; Git can prune it"
      else "; #{row.detail}"
      end
    end

    def self.last(report, last)
      if !report.results then "last result unknown"
      elsif last.is_a?(Pairs::InvalidResult) then "last result not valid"
      elsif last then "last result #{last.time} #{last.outcome}"
      else "no result yet"
      end
    end

    private_class_method :state, :last
  end
end
