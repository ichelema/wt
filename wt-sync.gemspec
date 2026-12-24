# frozen_string_literal: true

require_relative "lib/wt/version"

Gem::Specification.new do |spec|
  spec.name = "wt-sync"
  spec.version = Wt::VERSION
  spec.authors = ["ichelema"]
  spec.summary = "Sync untracked AI agent context files across Git worktrees"
  spec.description = "wt extends git worktree: it keeps files that Git does not track, " \
                     "such as CLAUDE.md, handoff.md and memory/, in sync between the main " \
                     "checkout and its worktrees, using Unison."
  spec.homepage = "https://ichelema.github.io/wt/"
  spec.license = "MIT"
  spec.metadata = {
    "source_code_uri" => "https://github.com/ichelema/wt",
    "changelog_uri" => "https://github.com/ichelema/wt/blob/master/CHANGELOG.md",
    "rubygems_mfa_required" => "true"
  }

  spec.required_ruby_version = ">= 4.0"

  spec.files = Dir.glob(["lib/**/*.rb", "exe/*"], base: __dir__) + ["CHANGELOG.md", "LICENSE", "README.md"]
  spec.bindir = "exe"
  spec.executables = ["wt"]
  spec.require_paths = ["lib"]
end
