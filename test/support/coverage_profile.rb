# frozen_string_literal: true

# The SimpleCov profile "wt" and the coverage of the exe/wt processes. coverage.rb uses them for the
# suite in one process; bin/ptest calls WtCoverage.collate to merge the results of its processes.
require "fileutils"
require "json"
require "simplecov"

module WtCoverage
  ROOT = File.expand_path("../..", __dir__)
  DIR = File.join(ROOT, "coverage")
  # Where the exe/wt processes write their coverage (coverage_child.rb).
  CHILDREN = File.join(DIR, "children")

  # The lib/ files under 100% with their uncovered lines, printed after the run.
  class MissedLines
    def format(result)
      files = result.files.select { |file| file.covered_percent < 100 }
      return if files.empty?

      puts "\nlib/ files under 100% of lines:"
      files.sort_by { |file| [file.covered_percent, file.project_filename] }.each do |file|
        missed = file.missed_lines.map(&:line_number).join(",")
        puts Kernel.format("  %6.2f%%  %-28s missed: %s", file.covered_percent,
          file.project_filename.delete_prefix("/lib/"), missed)
      end
    end
  end

  # The coverage of the exe/wt processes, summed file by file, as one SimpleCov result; nil
  # without any.
  def self.child_processes
    results = Dir[File.join(CHILDREN, "*.bin")].map { Marshal.load(File.binread(it)) }
    return if results.empty?

    total = results.each_with_object({}) do |result, sum|
      result.each do |path, data|
        file = sum[path] ||= {lines: Array.new(data[:lines].size), branches: {}}
        data[:lines].each_with_index { |hits, i| file[:lines][i] = file[:lines][i].to_i + hits if hits }
        data[:branches].each do |condition, targets|
          targets.each { |target, hits| (file[:branches][condition] ||= Hash.new(0))[target] += hits }
        end
      end
    end
    SimpleCov::Result.new(total, command_name: "exe/wt")
  end

  # bin/ptest: merges the results of its processes with the one of exe/wt, prints the report and
  # exits with 2 under a threshold.
  def self.collate(results)
    children = child_processes
    if children
      path = File.join(DIR, "ptest", "exe-wt", ".resultset.json")
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, JSON.pretty_generate(children.to_hash))
      results += [path]
    end
    SimpleCov.collate(results, "wt")
  end
end

SimpleCov.profiles.define "wt" do
  root WtCoverage::ROOT
  enable_coverage :branch
  # Only lib/ counts: test/, exe/ and bin/ stay out.
  add_filter %r{\A/(?!lib/)}
  # A lib/ file that no test loads counts as 0%.
  track_files "lib/**/*.rb"
  formatter SimpleCov::Formatter::MultiFormatter.new([WtCoverage::MissedLines, SimpleCov::Formatter::HTMLFormatter])
  minimum_coverage 98
  minimum_coverage_by_file 90
end
