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

    # The rows of Git, as Git prints the paths: byte for byte, also with a line break (ICH-731).
    define_method(:"test_list_in_the_#{name}_case") do
      hostile = hostile_case(name)
      assert_equal 0, wt("init", dir: hostile.main).first

      code, out, err = wt_in(hostile, "list")

      refute_match BACKTRACE, err
      if hostile.refusal
        assert_equal [20, ""], [code, out]
        assert_match(/\Awt: .*#{Regexp.escape(hostile.refusal)}.*\n\z/, err)
        next
      end

      assert_equal [0, ""], [code, err]
      assert out.b.start_with?("[HUB] #{hostile.main}: main\n".b), out
      listed = git(hostile.main, "worktree", "list", "--porcelain", "-z").b.split("\0".b).grep(/\Aworktree /)
      listed.drop(1).each { assert_includes out.b, "[NOT REGISTERED] #{it.delete_prefix("worktree ")}: detached ".b }
    end

    # A linked worktree where Unison runs gets a conflict first: its entry comes back with the path
    # as Git prints it, byte for byte in the text and with U+FFFD in the JSON.
    define_method(:"test_conflicts_in_the_#{name}_case") do
      hostile = hostile_case(name)
      assert_equal 0, wt("init", dir: hostile.main).first
      linked = hostile.dir != hostile.main && !hostile.refusal && !hostile.unison_refusal
      if linked
        write_file(hostile.main, "memory/a.md", "a\n")
        assert_equal 0, wt("sync", dir: hostile.dir).first
        write_file(hostile.main, "memory/a.md", "hub\n")
        write_file(hostile.dir, "memory/a.md", "worktree\n")
        assert_equal 10, wt("sync", dir: hostile.dir).first
      end

      code, out, err = wt_in(hostile, "conflicts")

      refute_match BACKTRACE, err
      if hostile.refusal
        assert_equal [20, ""], [code, out]
        assert_match(/\Awt: .*#{Regexp.escape(hostile.refusal)}.*\n\z/, err)
        next
      end

      assert_equal [0, ""], [code, err]
      expected = linked ? "[CONFLICT] #{hostile.dir}: memory/a.md (contents changed on both sides)\n" : "No open conflicts\n"

      assert out.b.start_with?(expected.b), out
      code, out, err = wt_in(hostile, "conflicts", "--json")
      report = JSON.parse(out.dup.force_encoding(Encoding::UTF_8))

      assert_equal [0, ""], [code, err]
      assert_equal(linked ? [hostile.dir.scrub] : [], report["conflicts"].map { it["worktree"] })
    end

    define_method(:"test_sync_in_the_#{name}_case") do
      hostile = hostile_case(name)

      code, out, err = wt_in(hostile, "init")

      refute_match BACKTRACE, err
      if hostile.refusal
        assert_equal [20, ""], [code, out]
        assert_equal 0, wt("init", dir: hostile.main).first
      else
        assert_equal [0, ""], [code, err]
      end
      write_file(hostile.main, "memory/a.md", "a\n")

      code, out, err = wt_in(hostile, "sync")

      refute_match BACKTRACE, err
      refusal = hostile.refusal || hostile.unison_refusal
      if refusal
        assert_equal [20, ""], [code, out]
        assert_match(/\Awt: .*#{Regexp.escape(refusal)}.*\n\z/, err)
      else
        assert_equal [0, ""], [code, err]
        assert_equal "a\n", File.read(File.join(hostile.dir, "memory/a.md"))
      end

      code, out, err = wt("sync", "--all", "--json", dir: hostile.main)
      report = JSON.parse(out.dup.force_encoding(Encoding::UTF_8))

      refute_match BACKTRACE, err
      if hostile.unison_refusal
        # The hub itself has a line break: no pair runs, and no worktree receives the file.
        assert_equal [20, ""], [code, err]
        assert_equal [false, 20], report.values_at("ok", "code")
        assert_includes report["message"], hostile.unison_refusal
        refute_path_exists File.join(hostile.dir, "memory")
        return
      end

      assert_equal [0, ""], [code, err]
      assert_equal [true, true, true], report.values_at("ok", "all", "converged")
      listed = git(hostile.main, "worktree", "list", "--porcelain", "-z").b.split("\0".b).grep(/\Aworktree /)
      listed.drop(1).each { assert_equal "a\n", File.read(File.join(it.delete_prefix("worktree "), "memory/a.md")), it }
    end
  end
end
