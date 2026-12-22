# frozen_string_literal: true

require "fileutils"

module Wt
  # Local Git exclusions for the shared paths, in $GIT_COMMON_DIR/info/exclude: one file for every
  # worktree, and no tracked .gitignore is touched. The lines of wt stay in a block between two
  # comment lines, which wt init rewrites; every other line belongs to the user and keeps its bytes
  # (decisions of the user of 2026-12-20).
  module Excludes
    BEGIN_LINE = "# BEGIN wt-sync: lines rewritten by wt init"
    END_LINE = "# END wt-sync"
    # Git skips a byte order mark at the start of the file and a carriage return at the end of a line
    # (WT_PLAN.md, section 14, E55): neither hides a marker or a pattern from wt.
    BOM = "\xEF\xBB\xBF".b
    ATTEMPTS = 3

    # What wt init writes: +text+ is the new content of the file, +added+ the patterns that no line
    # had, +removed+ the lines that leave the block, +changed+ whether the file changes.
    Plan = Data.define(:text, :added, :removed, :changed)

    # The leading slash anchors the pattern to the repository root: a bare "memory" would also hide
    # src/memory. Glob characters are escaped, and so is a trailing space, which Git ignores.
    def self.pattern(path)
      "/#{path.gsub(/[\\*?\[]/) { "\\#{it}" }.gsub(/ (?= *\z)/, "\\ ")}"
    end

    # The path of a +pattern+ written by wt: without the leading slash and the escapes.
    def self.path(pattern) = utf8(pattern.b.delete_prefix("/").gsub(/\\(.)/mn, '\1'))

    # The +lines+, which left the block, whose paths Git no longer ignores: another line of info/exclude,
    # a .gitignore or core.excludesFile may still hide a path (decision of the user of 2026-12-20,
    # WT_PLAN.md section 14, E56).
    def self.shown(repository, lines)
      lines.uniq.reject { |line| path(line).then { it.empty? || ignored?(repository, it) } }
    end

    # One call of Git for each path, after the write, read from its exit code: -z needs --stdin, and
    # without it Git quotes some names. check-ignore refuses --literal-pathspecs and reads a leading
    # ':' as pathspec magic: "./" keeps the name as it is.
    def self.ignored?(repository, path) = repository.git("check-ignore", "-q", "--no-index", "--", "./#{path}").success?

    # Patterns of +paths+ that +file+ does not contain yet.
    def self.missing(file, paths)
      present = File.exist?(file) ? File.readlines(file, chomp: true) : []
      paths.map { pattern(it) } - present
    end

    # Appends the missing patterns after every existing line, so outside the block of wt, and keeps
    # every existing line. Returns the patterns it added.
    def self.add(file, paths)
      added = missing(file, paths)
      return added if added.empty?

      FileUtils.mkdir_p(File.dirname(file))
      current = File.exist?(file) ? File.read(file) : ""
      separator = (current.empty? || current.end_with?("\n")) ? "" : "\n"
      File.write(file, "#{separator}#{added.join("\n")}\n", mode: "a")
      added
    end

    # The plan for +file+ and +paths+, without writing anything. Raises Error when the markers are not
    # one BEGIN line followed by one END line.
    def self.plan(file, paths) = plan_for(file, read(file), paths)

    # Brings the block of +file+ to the patterns of +paths+ and returns the plan. wt hooks install
    # --local appends to the file without the lock: a file that changed while wt wrote is read again.
    def self.update(file, paths)
      ATTEMPTS.times do
        content = read(file)
        plan = plan_for(file, content, paths)
        return plan unless plan.changed

        target = File.exist?(file) ? File.realpath(file).force_encoding(file.encoding) : file
        # A file made read-only on purpose: the rename would replace it all the same.
        raise Error, "#{file} is not writable" if File.exist?(target) && !File.writable?(target)
        return plan if AtomicFile.replace(file, target, plan.text) { read(file) == content }
      end
      raise Error, "#{file} changed while wt wrote it: run 'wt init' again"
    end

    def self.read(file)
      raise Error, "#{file} is a symbolic link to a missing file" if File.symlink?(file) && !File.exist?(file)

      File.exist?(file) ? File.binread(file) : "".b
    rescue SystemCallError => e
      raise Error, "cannot read #{file}: #{e.message}"
    end

    # Lines are compared as bytes: a line that is not UTF-8 is kept as it is, and a pattern that is
    # not ASCII still matches its line.
    def self.plan_for(file, content, paths)
      lines = content.lines
      keys = lines.each_with_index.map { |line, index| key(line, index) }
      wanted = paths.map { pattern(it).b }
      starts = keys.each_index.select { keys[it] == BEGIN_LINE }
      ends = keys.each_index.select { keys[it] == END_LINE }
      text, added, removed =
        if starts.empty? && ends.empty?
          adopt(lines, keys, wanted)
        elsif starts.size == 1 && ends.size == 1 && starts.first < ends.first
          rewrite(lines, keys, starts.first, ends.first, wanted)
        else
          raise Error, "#{file}: the lines of wt are not between one '#{BEGIN_LINE}' line and one " \
                       "'#{END_LINE}' line: fix the file by hand"
        end
      Plan.new(text:, added: added.map { utf8(it) }, removed: removed.map { utf8(it) }, changed: text != content)
    end

    # A file without the block: the lines of the current paths and of the default paths, which an
    # earlier wt wrote without a block, move into a new block at the end of the file. A default path
    # that is not shared any more leaves at once.
    def self.adopt(lines, keys, wanted)
      adoptable = wanted | Config::DEFAULT_PATHS.map { pattern(it).b }
      adopted = keys.each_index.select { adoptable.include?(keys[it]) }
      rest = lines.each_index.reject { adopted.include?(it) }.map { lines[it] }.join
      rest += "\n" unless rest.empty? || rest.end_with?("\n")
      found = adopted.map { keys[it] }
      block = [BEGIN_LINE, *wanted, END_LINE].map { "#{it}\n" }.join
      [rest + block, wanted - found, found.uniq - wanted]
    end

    # A file with the block: a pattern still shared keeps its line and its place, a new one goes at the
    # end of the block unless a line of the user outside the block has it already, any other line of
    # the block leaves.
    def self.rewrite(lines, keys, start, stop, wanted)
      kept = []
      removed = []
      (start + 1...stop).each do |index|
        if wanted.include?(keys[index]) && kept.none? { keys[it] == keys[index] }
          kept << index
        else
          removed << keys[index]
        end
      end
      outside = keys.each_index.reject { it.between?(start, stop) }.map { keys[it] }
      added = wanted - kept.map { keys[it] } - outside
      block = kept.map { lines[it] }.join + added.map { "#{it}\n" }.join
      [lines[0..start].join + block + lines[stop..].join, added, removed]
    end

    def self.key(line, index)
      key = line.chomp("\n").chomp("\r")
      index.zero? ? key.delete_prefix(BOM) : key
    end

    def self.utf8(bytes) = bytes.dup.force_encoding(Encoding::UTF_8)

    private_class_method :read, :plan_for, :adopt, :rewrite, :key, :utf8
  end
end
