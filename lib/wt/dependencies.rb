# frozen_string_literal: true

require "tmpdir"

module Wt
  # Versions of the external programs wt drives. A missing program raises Wt::Error.
  module Dependencies
    TESTED_UNISON = "2.54.0"

    def self.git_version(runner)
      version("git", runner.run("git", "--version"))
    end

    # `unison -version` opens no archive. UNISON still points to an empty directory, so that no
    # Unison run started by wt can ever reach ~/.unison.
    def self.unison_version(runner)
      Dir.mktmpdir("wt-unison") do |dir|
        version("unison", runner.run("unison", "-version", env: { "UNISON" => dir }))
      end
    end

    def self.version(program, result)
      number = result.stdout[/\d+(\.\d+)+/] if result.success?
      number or raise Error, "cannot read the version of #{program}: #{result.stderr.strip}"
    end
    private_class_method :version
  end
end
