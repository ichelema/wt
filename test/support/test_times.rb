# frozen_string_literal: true

# Loaded by bin/ptest --write-times into each of its processes: at the end of the run it writes the
# time of every test file, summed over its tests, to the file in PTEST_TIMES, one
# "seconds<TAB>file" line per file, with the path from the root of the project.
module Minitest
  class PtestTimes < AbstractReporter
    def initialize(path)
      super()
      @path = path
      @root = "#{Dir.pwd}/"
      @times = Hash.new(0.0)
    end

    def record(result)
      file, = result.source_location
      @times[file.delete_prefix(@root)] += result.time
    end

    def report
      File.write(@path, @times.map { |file, secs| "#{secs}\t#{file}\n" }.join)
    end
  end

  # Minitest 6 does not load plugins by itself: register_plugin below names this one.
  def self.plugin_ptest_times_init(_options)
    reporter << PtestTimes.new(ENV.fetch("PTEST_TIMES"))
  end
end

Minitest.register_plugin(:ptest_times)
