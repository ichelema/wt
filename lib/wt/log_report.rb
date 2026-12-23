# frozen_string_literal: true

module Wt
  # The output of `wt log`: one line per entry, a label first as in the other commands, from the
  # oldest, then its merges, the other files it changed, the conflicts it closed, its open conflicts
  # and its errors, one per line.
  module LogReport
    # `wt log` has no --quiet: +quiet+ is there for CLI#print_report. The lines that wt cannot read
    # come last, next to the message on stderr.
    def self.lines(report, quiet: false)
      return version_lines(report) if report.is_a?(Log::FileReport)

      lines = report.entries.flat_map do |entry|
        ["[#{entry.outcome.upcase}] #{entry.time} #{SyncReport.short_name(report, entry.worktree)}: #{summary(entry)}", *details(entry)]
      end
      lines << "No synchronizations recorded" if report.entries.empty? && report.errors.empty?
      lines + report.errors.map { "[ERROR] #{it}" }
    end

    # One line per saved version, followed by its patch.
    def self.version_lines(report)
      return ["No saved versions of #{report.file}"] if report.versions.empty?

      report.versions.flat_map do |version|
        origin = version.worktree ? SyncReport.short_name(report, version.worktree) : "main worktree"
        ["[SAVED] #{version.time} #{origin}", version.patch]
      end
    end

    def self.summary(entry)
      parts = []
      parts << "new pair" if entry.registered
      parts << count(entry.changes, "change") if entry.changes.positive?
      parts << count(entry.conflicts.size, "conflict") if entry.conflicts.any?
      changed, errors = entry.errors.partition { |_, reason| reason == Unison::CHANGED }
      parts << count(errors.size, "error") if errors.any?
      parts << "#{count(changed.size, "file")} changed meanwhile" if changed.any?
      parts.empty? ? "synchronization complete" : parts.join(", ")
    end

    def self.details(entry)
      # One line for each file: how it changed (one of History::CHANGES), or that its conflict is closed.
      named = [*entry.merged, *entry.resolved].map(&:b)
      entry.merged.map { "  #{entry.confirmed?(it) ? "merged" : "merge not confirmed"}: #{it}" } +
        (entry.files || {}).reject { |path, _| named.include?(path.b) }.map { |path, change| "  #{change}d: #{path}" } +
        entry.resolved.map { "  resolved: #{it}" } +
        entry.conflicts.map { |path, reason, id| "  conflict: #{path} (#{reason})#{" #{id}" if id}" } +
        entry.errors.map { |path, reason| "  #{(reason == Unison::CHANGED) ? "not synchronized" : "error"}: #{"#{path}: " if path}#{reason}" }
    end

    def self.count(number, noun) = "#{number} #{noun}#{"s" unless number == 1}"

    private_class_method :version_lines, :summary, :details, :count
  end
end
