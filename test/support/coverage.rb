# frozen_string_literal: true

# Line and branch coverage of lib/ with SimpleCov, only on request:
#   COVERAGE=1 mise exec -- bundle exec rake
# test_helper requires this file before lib/. Under 98% of the lines, or under 90% in one file,
# the tests exit with 2. HTML report in coverage/.
#
# The integration tests run exe/wt in child processes: with COVERAGE set, WtCommand starts them
# with coverage_child.rb, and their coverage joins the one of the test process.
if ENV["COVERAGE"]
  require "fileutils"
  require "minitest"
  require "simplecov"

  coverage_dir = File.expand_path("../../coverage", __dir__)
  # SimpleCov would merge the results that the last run stored there.
  FileUtils.rm_rf(coverage_dir)

  # The lib/ files under 100% with their uncovered lines, printed after the run.
  missed_lines_report = Class.new do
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

  # Adds the coverage that the exe/wt processes wrote, summed file by file, as one more result.
  add_child_processes = lambda do
    results = Dir[File.join(coverage_dir, "children", "*.bin")].map { Marshal.load(File.binread(it)) }
    next if results.empty?

    total = results.each_with_object({}) do |result, sum|
      result.each do |path, data|
        file = sum[path] ||= {lines: Array.new(data[:lines].size), branches: {}}
        data[:lines].each_with_index { |hits, i| file[:lines][i] = file[:lines][i].to_i + hits if hits }
        data[:branches].each do |condition, targets|
          targets.each { |target, hits| (file[:branches][condition] ||= Hash.new(0))[target] += hits }
        end
      end
    end
    SimpleCov::ResultMerger.store_result(SimpleCov::Result.new(total, command_name: "exe/wt"))
  end

  SimpleCov.root File.expand_path("../..", __dir__)
  SimpleCov.start do
    enable_coverage :branch
    # Only lib/ counts: test/ and exe/ stay out.
    add_filter %r{\A/(?!lib/)}
    # A lib/ file that no test loads counts as 0%.
    track_files "lib/**/*.rb"
    formatter SimpleCov::Formatter::MultiFormatter.new([missed_lines_report,
      SimpleCov::Formatter::HTMLFormatter])
    minimum_coverage 98
    minimum_coverage_by_file 90
  end
  SimpleCov.at_exit do
    add_child_processes.call
    SimpleCov.result.format!
  end

  # Minitest::TestTask requires minitest/autorun before the test files: the at_exit of SimpleCov
  # would run before the tests. Like the Minitest plugin of SimpleCov, report after them.
  SimpleCov.external_at_exit = true
  Minitest.after_run { SimpleCov.at_exit_behavior }
end
