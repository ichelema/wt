# frozen_string_literal: true

module Wt
  # The output of `wt prune`: one line for each directory that it deleted, or that it would delete
  # ([PENDING]), and for each conflict that stays; or one JSON document.
  module PruneReport
    REASONS = {
      "open" => "the conflict is open",
      "missing" => "the conflict is open, and its pair has no usable worktree (removed, prunable, moved or created again)",
      "journal" => "it holds the journal of an interrupted 'wt resolve'"
    }.freeze

    def self.lines(report, quiet: false)
      label = report.dry_run ? "[PENDING]" : "[DELETED]"
      lines = report.items.map { "#{label} #{SyncReport.short_name(report, it.dir)}: #{what(report, it)}" }
      report.left.each do |left|
        lines << if left.message then "[SKIPPED] #{left.message}"
        else
          "[SKIPPED] #{SyncReport.short_name(report, left.dir)}: #{of(report, left.path, left.worktree)}: #{REASONS.fetch(left.reason)}"
        end
      end
      report.failures.each { lines << "[ERROR] #{it.message}" }
      lines << "Nothing to delete" if report.items.empty? && report.failures.empty?
      lines
    end

    def self.json(report)
      items = report.items.map do |item|
        {location: item.dir, kind: item.kind, id: item.id, worktree: item.worktree, paths: item.paths, closed: item.closed}
      end
      {
        ok: report.code == EXIT_OK, code: report.code, message: report.message, dry_run: report.dry_run,
        deleted: report.dry_run ? [] : items, pending: report.dry_run ? items : [],
        skipped: report.left.map do |left|
          {location: left.dir, id: left.id, worktree: left.worktree, path: left.path, reason: left.reason,
           message: left.message || REASONS.fetch(left.reason)}
        end,
        errors: report.failures.map { {location: it.dir, message: it.message} }
      }
    end

    def self.what(report, item)
      case item.kind
      when "conflict" then "#{of(report, item.paths.first, item.worktree)}, closed #{item.closed}"
      when "hidden" then "what an interrupted command left"
      when "kept" then item.paths.empty? ? "kept copies" : "kept copies of #{item.paths.join(", ")}"
      when "leftover" then item.worktree ? "leftover #{of(report, item.paths.first, item.worktree)}" : "a leftover without its origin"
      else "a symbolic link; its target stays"
      end
    end

    def self.of(report, path, worktree) = "#{path} of #{SyncReport.short_name(report, worktree)}"

    private_class_method :what, :of
  end
end
