# frozen_string_literal: true

require "rbconfig"

module Wt
  # Runs Unison for one pair: the main worktree and one linked worktree (WT_PLAN.md, sections 3 and 4).
  #
  # Every run has UNISON, UNISONBACKUPDIR and the log in the directory of the pair: ~/.unison may hold
  # the archives of other synchronizations of the user, and an archive shared by two generations of
  # a worktree deletes files in the hub (section 14, E6c).
  class Unison
    # status is the exit status of Unison, or nil when a signal killed it. skipped and failed hold
    # [path, reason] pairs; reason is nil when Unison printed none. indeterminate means that the
    # output does not say which paths were skipped or failed. emptied holds the shared paths that
    # confirmbigdel found emptied in one replica.
    # +transferred+ is the number of items that the summary says Unison copied, deleted or merged (E61).
    # +items+ holds the paths of #transfers, and whether each one stands for all that is below it.
    Result = Data.define(:status, :complete, :aborted, :skipped, :failed, :indeterminate, :diagnostic, :emptied, :transferred,
      :items) do
      def initialize(status:, complete:, aborted:, skipped:, failed:, indeterminate:, diagnostic:, emptied: [],
        transferred: 0, items: {})
        super
      end

      def success? = status == 0 && complete && !indeterminate && skipped.empty? && failed.empty?

      # Unison ran to the end: not killed by a signal, not stopped with 3 or a fatal error.
      def finished? = [0, 1, 2].include?(status)

      # Unison published a merge in the hub and not in the worktree, whose file had changed, and stopped
      # (ONE_SIDED). It looked at every path: skipped and failed hold what it said of them.
      def one_sided? = status == 3 && failed.any? { |_, reason| reason == CHANGED }

      # Whether Unison copied, changed or deleted +path+, alone or with a directory above it. Not for a merge,
      # which has the record of the helper.
      def transferred?(path)
        name = path.b
        return true if items.key?(name)

        while name.include?("/")
          name = File.dirname(name)
          return true if items[name]
        end
        false
      end

      # Whether Unison changed +path+ in its place: both replicas had it. A copy may be a new file.
      def in_place?(path) = items[path.b] == false

      # One result for this run and for +other+, over other paths of the same replicas.
      def join(other)
        with(status: [status, other.status].then { it.include?(nil) ? nil : it.max }, complete: complete && other.complete,
          aborted: aborted || other.aborted, skipped: skipped + other.skipped, failed: failed + other.failed,
          indeterminate: indeterminate || other.indeterminate, emptied: emptied + other.emptied,
          diagnostic: [diagnostic, other.diagnostic].reject(&:empty?).join("; "), transferred: transferred + other.transferred,
          items: items.merge(other.items) { |_, one, two| one || two })
      end
    end

    # The preferences of section 4. Never prefer, force, ignorearchives or ignorelocks; confirmbigdel
    # keeps its default. A merge that reaches the hub alone adds a version to the backup, and a command may
    # make two: with the default of 2 versions the base would go (section 14, E66).
    PREFERENCES = ["-ui", "text", "-auto", "-batch", "-dumbtty", "-fastcheck", "false",
      "-backuplocation", "central", "-backupcurrent", "Name *", "-backup", "Name *", "-maxbackups", "3"].freeze

    # The permission bits that Unison compares and copies: the default of its preference perms, which
    # wt does not set. A setuid or setgid bit on one side only is no difference to Unison, the sticky
    # bit is (section 14, E50).
    PERMISSIONS = 0o1777

    # Unison writes .unison.mergenewarch-<name> next to the file, 21 bytes more than its name: with
    # NAME_MAX 255 a longer name fails before the helper runs (section 14, E45). The merge takes the
    # names up to this many bytes; a longer one changed on both sides is a normal conflict (decision
    # of the user of 2026-12-15).
    MERGE_NAME_MAX = 234

    # The merge preference (section 5). Unison runs the command with a shell and replaces its keywords
    # also inside the values it already put in: only PATH, the last one, arrives whole (section 14,
    # E44). So the template holds PATH alone, and the program comes from the environment, which
    # Unison does not rewrite. No name in it contains a keyword of Unison. The pattern is a POSIX
    # regular expression on bytes, without ".", which a line break in a name would not match (E45).
    HELPER = if RUBY_ENGINE == "spinel" then '"$WT_EXE" merge-helper PATH'
    else '"$WT_RUBY" -I "$WT_LIB" "$WT_EXE" merge-helper PATH'
    end
    MERGE = ["-merge", "Regex ([^/]*/)*[^/]{1,#{MERGE_NAME_MAX}} -> #{HELPER}"].freeze

    # The Ruby, lib/ and exe/wt of this copy of wt: the helper runs the same code. A RUBYOPT or a
    # RUBYLIB of the user (bundler/setup of another project) would make it fail at start. A binary made
    # by Spinel runs itself: the link of its process works also when an update replaced the file. When wt was
    # killed the helper does not start, and Unison leaves both replicas; another program would start in its
    # place only if it took the same process id meanwhile (risk accepted by the user on 2026-12-29).
    def self.helper_env
      return {"WT_EXE" => "/proc/#{Process.pid}/exe"} if RUBY_ENGINE == "spinel"

      lib = File.expand_path("..", __dir__)
      {"WT_RUBY" => RbConfig.ruby, "WT_LIB" => lib, "WT_EXE" => File.join(File.dirname(lib), "exe", "wt"),
       "RUBYOPT" => nil, "RUBYLIB" => nil}
    end

    # The sentences that end a run with nothing to propagate, as proved with Unison 2.54.0 (section
    # 14, E22 and E24). Another sentence, from another version, is not taken as a success.
    NOTHING_TO_DO = ["Nothing to do: replicas have not changed since last sync.",
      "Nothing to do: replicas have been changed only in identical ways since last sync."].freeze
    SUMMARY = /^Synchronization (complete|incomplete) at [^\n]*\((\d+) items? transferred, (\d+) skipped, (\d+) failed\)\n/
    RECORD = /\A {2}(skipped|failed): /
    EMPTIED = "The following paths have been completely emptied in one replica:"

    # The start of a transfer (section 14, E71). The name, which may hold a line break, ends where the root of a
    # replica follows it.
    TRANSFER = %r{^\[BGN\] (Updating file|Copying|Deleting) (.*?) from /}m

    # The reason of a failed path whose file changed in a replica after Unison looked for the changes
    # (ICH-808): its writer is still at work, nothing is broken.
    CHANGED = "changed during the synchronization"

    # How Unison 2.54.0 says it, after "Failed [<path>]: " (section 14, E66 and E67). A file that was
    # deleted is left out: Git may be removing the worktree (decision of the user of 2026-12-23).
    CHANGE = /\A(?:Destination\ updated\ during\ synchronization\n.*?\bha(?:s|ve)\ been\ (?:modified|created)$|
      The\ source\ file\ .*?\nhas\ been\ modified\ during\ synchronization\.)/mx
    DELETION = /\ADestination updated during synchronization\n.*?\bhas been deleted$/m

    # Unison published a merge in the hub and could not in the worktree: it keeps the archives of
    # before and stops with 3, without a summary. It named each path that it skipped, with its reason,
    # when it met it, and how many they are before it began (E66).
    ONE_SIDED = "Error: Internal error: New archives are not identical."
    PLANNED = /^\d+ items? will be synced, (\d+) skipped$/
    SKIPPING = /^\[(?:CONFLICT|ERROR)\] Skipping (.*?)\n {2}([^\n]*)$/m
    FAILED = "Failed ["

    # What Unison prints for a merge that the helper refused, without and with NEW (E44): the helper
    # left its record.
    REFUSED = /\A(?:Merge program didn't change either temp file|One output detected but merge command returned nonzero)/

    # Unison 2.54.0 keeps the name of a root only up to its first line break in the header of an
    # archive: the next run finds a mismatch, deletes the archive and starts from scratch, so a
    # deletion comes back (section 14, E35). A carriage return, a tab and the other bytes keep it.
    def self.check_root(root)
      return unless root.b.include?("\n")

      shown = root.b.gsub("\n", "\\n").force_encoding(Encoding::UTF_8)
      raise Error, "#{shown}: wt does not synchronize a directory whose path contains a line break " \
                   "(Unison would lose its archives at every run)"
    end

    def initialize(runner: Runner.new)
      @runner = runner
    end

    # Synchronizes +paths+ (relative to the roots) between the two +roots+. With +simulate+ nothing
    # is created, deleted or updated on either side (section 14, E11): the pending changes come back
    # as skipped paths. Unison still rewrites its archives. confirmbigdel: false lets Unison empty a
    # whole shared path; the caller decides when (WT_PLAN.md, section 4). +merge+ is the folder of
    # the run (MergeRun) where the merge helper leaves its records, or nil for no merge.
    def sync(pair_dir:, roots:, paths:, simulate: false, confirmbigdel: true, merge: nil)
      unless pair_dir.start_with?("/") && File.directory?(pair_dir)
        raise Error, "the state directory of the pair is missing: #{pair_dir}"
      end
      # Without a -path Unison synchronizes the whole roots (WT_PLAN.md, section 4).
      raise Error, "no shared paths to synchronize" if paths.empty?

      roots.each { Unison.check_root(it) }
      hub, worktree = roots

      # Unison drops the white space at the end of a root, and would synchronize another directory
      # (section 14, E23): the final slash keeps the name whole.
      roots = roots.map { "#{it.delete_suffix("/")}/" }
      command = ["unison", *roots, *PREFERENCES, "-logfile", File.join(pair_dir, "unison.log"),
        *paths.flat_map { ["-path", it] }]
      command.concat(roots.flat_map { ["-nocreation", it, "-nodeletion", it, "-noupdate", it] }) if simulate
      # A boolean preference takes "=false": "-confirmbigdel false" would make false a third root (E32).
      command << "-confirmbigdel=false" unless confirmbigdel
      # The archive names depend on the host name too (E26): a fixed one survives a renamed host.
      env = {"UNISON" => pair_dir, "UNISONBACKUPDIR" => File.join(pair_dir, "backup"), "UNISONLOCALHOSTNAME" => "wt"}
      if merge
        command.concat(MERGE)
        # The helper finds the files of Unison next to the file in the first root, the hub (E44).
        env.merge!(Unison.helper_env, "WT_MERGE_DIR" => merge, "WT_HUB" => hub, "WT_WORKTREE" => worktree)
      end
      # Unison reads the current directory at start, and stops with 3 when it is gone.
      parse(@runner.run(*command, chdir: pair_dir, env:), paths)
    end

    private

    # Unison prints file names as raw bytes, so the output is read as bytes. The summary and the
    # skipped and failed lines go to stderr; the reason of a failure goes to stdout.
    def parse(run, paths)
      err = run.stderr.b
      out = run.stdout.b
      summary = SUMMARY.match(err)
      skipped, failed, unread = summary ? records(summary.post_match) : [[], [], false]
      # The sentence ends a run without a summary. Anywhere else it may be part of a file name.
      last = err.lines.reject { it.strip.empty? }.last.to_s.chomp
      nothing = !summary && run.status == 0 && NOTHING_TO_DO.include?(last)
      # A finished run says what it did: nothing to do, or a summary whose counts match the lines
      # that follow it. Otherwise wt cannot tell which paths were synchronized.
      indeterminate = if nothing then false
      elsif summary then unread || [skipped.size, failed.size] != [summary[3].to_i, summary[4].to_i]
      else [0, 1, 2].include?(run.status)
      end
      if run.status == 3 && !summary && err.lines(chomp: true).include?(ONE_SIDED)
        skipped, failed = one_sided(err, out)
      else
        failed = failed.map { [it, failure_reason(out, it)] }
      end
      Result.new(
        status: run.status,
        complete: nothing || summary&.[](1) == "complete",
        # Its own line and exit status 3: the names that Unison prints may contain the word. The line
        # may follow the progress of Unison after a carriage return, not a line break.
        aborted: run.status == 3 && "#{err}\n#{out}".match?(/(?:\A|[\r\n])Aborting\.\.\.(?:[\r\n]|\z)/),
        skipped:,
        failed:,
        indeterminate:,
        diagnostic: diagnostic(err, out),
        # One line per path below the warning of confirmbigdel: "  'handoff.md'" (section 14, E32).
        emptied: paths.select { err.include?("\n  '#{it}'\n".b) && err.include?(EMPTIED) },
        transferred: summary ? summary[2].to_i : 0,
        items: transfers(err, failed)
      )
    end

    # What Unison transferred: every transfer that began and is not one of the +failed+ ones. "Copying properties for x"
    # is about the permissions of x, or is the copy of a path with that name: both are there.
    def transfers(err, failed)
      items = {}
      err.scan(TRANSFER).each do |action, path|
        items[path] = action != "Updating file"
        items[path.delete_prefix("properties for ")] ||= false if action == "Copying"
      end
      failed.each { |path, _| items.delete(path.b) }
      items
    end

    # A line that does not start a record continues the name of the previous one: a file name may
    # contain a line break. Returns the skipped records, the failed paths and whether a line was unreadable.
    def records(text)
      # After a signal Unison ends stderr with this line (section 14, E32): it is not a part of a name.
      text = text.delete_suffix("Terminated!\n")
      entries = []
      unread = false
      # Only the line feed ends a line: chomp would take a carriage return of the name with it.
      text.each_line do |line|
        line = line.delete_suffix("\n")
        if (start = RECORD.match(line))
          entries << [start[1], start.post_match]
        elsif entries.empty?
          unread = true
        else
          entries.last[1] = "#{entries.last[1]}\n#{line}"
        end
      end
      skipped = entries.select { it[0] == "skipped" }.map { skipped_entry(it[1]) }
      failed = entries.select { it[0] == "failed" }.map { utf8(it[1]) }
      unread ||= skipped.any?(&:nil?)
      [skipped.compact, failed, unread]
    end

    # "memory/a (b).md (contents changed on both sides)": the reason is the parenthesis that closes
    # at the end. It can hold parentheses and a line break of its own: "(Error in scanning
    # directory:\nPermission denied [opendir(/x (copy)/memory/d)])". Returns nil when it does not open.
    def skipped_entry(text)
      return unless text.end_with?(")")

      depth = 0
      (text.size - 1).downto(1) do |index|
        depth += {")" => 1, "(" => -1}.fetch(text[index], 0)
        next unless depth.zero?
        return unless text[index - 1] == " "

        return [utf8(text[0...(index - 1)]), utf8(text[(index + 1)...-1].tr("\n", " "))]
      end
      nil
    end

    # "Failed [memory/a.md]: Error in copying locally:\nPermission denied [...]"
    def failure_reason(out, path)
      marker = "#{FAILED}#{path.b}]: "
      start = out.index(marker) or return nil
      text = out[(start + marker.size)..].partition(FAILED).first
      return CHANGED if change?(text)

      lines = text.lines(chomp: true)
      reason = lines.first.to_s
      reason = "#{reason} #{lines[1]}" if reason.end_with?(":") && lines[1]
      utf8(reason.strip)
    end

    def change?(text) = text.match?(CHANGE) && !text.match?(DELETION)

    # The skipped and the failed paths of a run that published a merge on one side only. Both are empty,
    # and the run is an error as a whole, when wt cannot read every one, or when something failed other
    # than a file that changed and a merge that the helper refused, whose record says why.
    def one_sided(err, out)
      skipped = err.scan(SKIPPING).map { |path, reason| [utf8(path), utf8(reason)] }
      failed = out.split(FAILED).drop(1).map { utf8(it.partition("]: ").first) }.map { [it, failure_reason(out, it)] }
      reasons = failed.map { |_, reason| reason.to_s }
      read = err[PLANNED, 1]&.to_i == skipped.size && reasons.all? { it == CHANGED || it.match?(REFUSED) }
      (read && reasons.include?(CHANGED)) ? [skipped, failed] : [[], []]
    end

    # The lines that say why Unison stopped, with the line that follows one ending in ":" (the
    # cause, or the first path that confirmbigdel protects). Never the content of a file: Unison
    # does not print it.
    def diagnostic(err, out)
      all = (err + out).split(/[\r\n]+/)
      lines = all.each_index.select { all[it].match?(/\A(Fatal error|Error|Aborting|The following paths have been completely emptied)/) }
        .map { (all[it].end_with?(":") && all[it + 1]) ? "#{all[it]} #{all[it + 1]}" : all[it] }
      lines = err.lines.last(1) if lines.empty?
      utf8(lines.map(&:strip).join("\n"))
    end

    def utf8(bytes) = bytes.dup.force_encoding(Encoding::UTF_8)
  end
end
