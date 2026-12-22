# frozen_string_literal: true

module Wt
  # The output of `wt compact`: one line, with the space before and after.
  module CompactReport
    def self.lines(report, quiet: false)
      return ["No saved versions in #{report.dir}"] unless report.before
      return ["Deleted every saved version in #{report.dir}: #{size(report.before)}"] if report.cleared

      ["Compacted #{report.dir}: #{size(report.before)} -> #{size(report.after)}"]
    end

    def self.size(bytes) = (bytes < 1_000_000) ? "#{(bytes / 1000.0).ceil} KB" : format("%.1f MB", bytes / 1_000_000.0)

    private_class_method :size
  end
end
