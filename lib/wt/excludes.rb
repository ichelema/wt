# frozen_string_literal: true

require "fileutils"

module Wt
  # Local Git exclusions for the shared paths, in $GIT_COMMON_DIR/info/exclude: one file for every
  # worktree, and no tracked .gitignore is touched.
  module Excludes
    # The leading slash anchors the pattern to the repository root: a bare "memory" would also hide
    # src/memory. Glob characters are escaped, and so is a trailing space, which Git ignores.
    def self.pattern(path)
      "/#{path.gsub(/[\\*?\[]/) { "\\#{it}" }.gsub(/ (?= *\z)/, "\\ ")}"
    end

    # Patterns of +paths+ that +file+ does not contain yet.
    def self.missing(file, paths)
      present = File.exist?(file) ? File.readlines(file, chomp: true) : []
      paths.map { pattern(it) } - present
    end

    # Appends the missing patterns and keeps every existing line. Returns the patterns it added.
    def self.add(file, paths)
      added = missing(file, paths)
      return added if added.empty?

      FileUtils.mkdir_p(File.dirname(file))
      current = File.exist?(file) ? File.read(file) : ""
      separator = (current.empty? || current.end_with?("\n")) ? "" : "\n"
      File.write(file, "#{separator}#{added.join("\n")}\n", mode: "a")
      added
    end
  end
end
