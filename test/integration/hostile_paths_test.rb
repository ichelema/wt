# frozen_string_literal: true

require "test_helper"
require "json"
require_relative "../support/git_sandbox"
require_relative "../support/wt_command"
require_relative "../support/hostile_paths"

# Every command that reads paths runs in each hostile case, in the clean environment of WtCommand:
# it either works or refuses with one line and 20, never with a Ruby backtrace.
class HostilePathsTest < Minitest::Test
  include GitSandbox
  include WtCommand
  include HostilePaths

  BACKTRACE = /\.rb:\d+:in /

  HostilePaths::NAMES.each do |name|
    define_method(:"test_init_and_doctor_in_the_#{name}_case") do
      hostile = hostile_case(name)
      state = File.join(hostile.main, ".git", "unison")

      code, out, err = wt_in(hostile, "init")

      refute_match BACKTRACE, err
      if hostile.refusal
        assert_equal [20, ""], [code, out]
        assert_match(/\Awt: .*#{Regexp.escape(hostile.refusal)}.*\n\z/, err)
      else
        assert_equal [0, ""], [code, err]
        assert_includes out.b, "Initialized wt in #{state}\n".b
      end

      code, out, err = wt_in(hostile, "doctor")

      refute_match BACKTRACE, err
      assert_equal [hostile.refusal ? 20 : 0, ""], [code, err]
      if hostile.refusal
        assert_includes out.b, "failed   repository: ".b
        assert_includes out.b, hostile.refusal.b
      else
        assert_includes out.b, "ok       state: #{state}\n".b
      end

      code, out, err = wt_in(hostile, "doctor", "--json")
      report = JSON.parse(out.dup.force_encoding(Encoding::UTF_8))

      refute_match BACKTRACE, err
      assert_equal [hostile.refusal ? 20 : 0, ""], [code, err]
      assert_equal !hostile.refusal, report["ok"]
      assert_equal(hostile.refusal ? "failed" : "ok", report["checks"].find { it["name"] == "repository" }["status"])
    end
  end
end
