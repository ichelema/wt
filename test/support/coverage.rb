# frozen_string_literal: true

# Line and branch coverage of lib/ with SimpleCov, only on request:
#   COVERAGE=1 mise exec -- bundle exec rake
# test_helper requires this file before lib/. Under 98% of the lines, or under 90% in one file,
# the tests exit with 2. HTML report in coverage/. Filters, thresholds and report are in
# coverage_profile.rb.
#
# The integration tests run exe/wt in child processes: with COVERAGE set, WtCommand starts them
# with coverage_child.rb, and their coverage joins the one of the tests.
#
# In a process of bin/ptest (PTEST_WORKER) the result goes to coverage/ptest/<n>, without report
# and thresholds: bin/ptest merges the results of all its processes and of exe/wt, then checks the
# thresholds on the merged result.
if ENV["COVERAGE"]
  require "minitest"
  require_relative "coverage_profile"

  worker = ENV["PTEST_WORKER"]
  # SimpleCov would merge the results that the last run stored there. bin/ptest clears it itself,
  # before starting its processes.
  FileUtils.rm_rf(WtCoverage::DIR) unless worker
  SimpleCov.start "wt" do
    if worker
      command_name "ptest #{worker}"
      coverage_dir "coverage/ptest/#{worker}"
      formatter SimpleCov::Formatter::SimpleFormatter
      minimum_coverage 0
      minimum_coverage_by_file 0
    end
  end
  unless worker
    SimpleCov.at_exit do
      children = WtCoverage.child_processes
      SimpleCov::ResultMerger.store_result(children) if children
      SimpleCov.result.format!
    end
  end

  # Minitest::TestTask requires minitest/autorun before the test files: the at_exit of SimpleCov
  # would run before the tests. Like the Minitest plugin of SimpleCov, report after them.
  SimpleCov.external_at_exit = true
  Minitest.after_run { SimpleCov.at_exit_behavior }
end
