# frozen_string_literal: true

require "date" # the YAML loader of Spinel builds a date only with it
require "digest"
require "fileutils"
require "json"
require "securerandom"
require "yaml"

module Wt
  # `wt merge-helper PATH`: the three-way merge that Unison runs for a file changed on both sides
  # (WT_PLAN.md, section 5). An internal command: `wt help` does not list it.
  #
  # The template of the merge preference holds PATH alone: Unison replaces its keywords also inside
  # the values it already put in, so CURRENT1, NEW and the base would arrive broken for a name such
  # as NEWS.md, and a name such as "a NEW;touch x;.md" would run a command (section 14, E44; decision
  # of the user of 2026-12-15). The helper finds the files of Unison next to the file in the hub, the
  # first root: the two versions, the base when Unison has one, and NEW.
  #
  # It never writes to the replicas: only NEW, after a clean merge, which Unison then publishes.
  # Every other outcome leaves a record in the run of wt (MergeRun) and exits with a status other
  # than 0, so that Unison leaves both replicas as they are. Nothing of the content of a file reaches
  # stdout or stderr: Unison copies them into its output and its log (section 7).
  #
  # Before it answers, the helper looks at the files of the replicas again. Unison publishes a merge
  # in the hub before it finds that the file of the worktree changed (section 14, E66): the hub would
  # hold a version that its writer already replaced. A change after that last look is left to wt sync.
  class MergeHelper
    KINDS = {conflict: "merge conflict", no_base: "no common base", binary: "not a text file",
             json: "invalid JSON after merge", yaml: "invalid YAML after merge"}.freeze

    OUTSIDE = "wt merge-helper runs only inside wt sync"

    # The files of Unison next to the file in the first root (section 14, E42 and E44).
    HUB = ".unison.merge1-"
    WORKTREE = ".unison.merge2-"
    BASE = ".unison.mergearch-"
    NEW = ".unison.mergenew1-"

    # The syntax check after a clean merge (D6), by the extension of the file.
    SYNTAX = {".json" => :json, ".yml" => :yaml, ".yaml" => :yaml}.freeze

    # Whether +content+ passes the syntax check: JSON without a repeated key, YAML whose every
    # document parses (decisions of the user of 2026-12-15). An empty JSON file does not pass.
    # `wt resolve --apply` checks a merged file the same way.
    def self.valid?(kind, content)
      utf8 = content.dup.force_encoding(Encoding::UTF_8)
      if kind == :json
        JSON.parse(utf8, allow_duplicate_key: false)
      else
        MergeHelper.parse_yaml(utf8)
      end
      true
    rescue JSON::ParserError, Psych::SyntaxError
      false
    end

    # The syntax only. Spinel has no Psych.parse_stream: there the loader reads every document, and stops at
    # what it cannot build (a Ruby tag, !!set, !!omap, an unknown alias, a number out of its range). That
    # says nothing about the syntax: the file merges as text (decision of the user of 2026-12-26).
    def self.parse_yaml(text)
      return Psych.parse_stream(text) unless RUBY_ENGINE == "spinel"

      begin
        YAML.load_stream(text)
      rescue Psych::SyntaxError
        raise
      rescue StandardError, NotImplementedError
        nil
      end
    end

    # Text for the merge: valid UTF-8 without NUL bytes (choice 1 of section 16). `wt diff` compares
    # the same files.
    def self.text?(content) = !content.include?("\0") && content.dup.force_encoding(Encoding::UTF_8).valid_encoding?

    def initialize(output:, env: ENV, runner: Runner.new)
      @output = output
      @env = env
      @runner = runner
    end

    # Returns the exit status: 0 for a clean merge with NEW written, 10 for a conflict, or a replica that
    # changed meanwhile, recorded in the run, 20 for an error, 64 for a wrong command line.
    def run(args)
      raise UsageError, "usage: wt merge-helper <path>" unless args.size == 1

      run_dir, *replicas = context
      # The shared flock tells wt that this helper still runs: wt removes the run only after it, and
      # under its exclusive lock. A flock taken after that removal holds a lock that is no longer at
      # its path: the run is over, and the helper must write nothing (MergeRun#locked).
      path = File.join(run_dir, MergeRun::LOCK)
      File.open(path, File::RDONLY) do |lock|
        raise Error, OUTSIDE unless lock.flock(File::LOCK_SH | File::LOCK_NB) && same_file?(lock, path)

        merge(run_dir, replicas, args.first.b)
      end
    rescue Errno::ENOENT, Errno::ENOTDIR
      report(Error.new(OUTSIDE))
    rescue Error => e
      report(e)
    rescue SystemCallError => e
      report(Error.new("cannot merge #{text(args.first)}: #{text(e.message)}"))
    end

    private

    def report(error)
      @output.error(error.message)
      error.exit_code
    end

    # Whether the open +file+ is still the one at +path+. A missing path raises ENOENT: outside a run.
    def same_file?(file, path) = File.stat(path).then { [it.dev, it.ino] } == file.stat.then { [it.dev, it.ino] }

    # The run, the hub and the worktree that wt passes in the environment of Unison.
    def context
      @env.values_at("WT_MERGE_DIR", "WT_HUB", "WT_WORKTREE").tap do |paths|
        raise Error, OUTSIDE unless paths.all? { it.is_a?(String) && it.start_with?("/") }
      end
    end

    # +replicas+ holds the hub and the worktree.
    def merge(run_dir, replicas, path)
      dir = File.join(replicas.first.b, File.dirname(path))
      name = File.basename(path)
      versions = {hub: read(File.join(dir, HUB + name)), worktree: read(File.join(dir, WORKTREE + name))}
      base = read(File.join(dir, BASE + name), optional: true)
      record = lambda do |kind, *copies|
        meanwhile = change(replicas, path, versions)
        meanwhile ? record(run_dir, path, meanwhile, versions) : record(run_dir, path, kind, versions, *copies)
      end

      return record.call(KINDS[:no_base]) unless base

      three = {hub: versions[:hub], base:, worktree: versions[:worktree]}
      return record.call(KINDS[:binary], base) unless three.each_value.all? { MergeHelper.text?(it) }

      result = three_way(run_dir, three)
      status = result.status
      return record.call(KINDS[:conflict], base, result.stdout) if status&.between?(1, 127)
      raise Error, "git merge-file failed on #{text(path)}" unless status == 0

      kind = SYNTAX[File.extname(name)]
      if kind && three.each_value.all? { MergeHelper.valid?(kind, it) } && !MergeHelper.valid?(kind, result.stdout)
        return record.call(KINDS[kind], base, result.stdout)
      end

      publish(File.join(dir, NEW + name), result.stdout)
      # When a replica changed the status is not 0, and Unison does not publish NEW (section 14, E44).
      record.call(MergeRun::MERGED)
    end

    # What happened to the file at +path+ in the replicas since Unison made the copies that the helper
    # read: MergeRun::DELETED, MergeRun::CHANGED, or nil when both still hold +versions+.
    def change(replicas, path, versions)
      now = replicas.map { current(File.join(it.b, path)) }
      if now.include?(:deleted) then MergeRun::DELETED
      elsif now != versions.values then MergeRun::CHANGED
      end
    end

    # The content of the file of a replica, :deleted, or nil for what is no longer a file that the
    # helper can read: Unison will say what it is.
    def current(file)
      read(file, optional: true) || :deleted
    rescue Errno::ENOTDIR
      :deleted
    rescue Error, SystemCallError
      nil
    end

    # The content of a file, without following a link. An +optional+ one that is missing, as a base, is nil.
    def read(file, optional: false)
      File.open(file, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |io|
        raise Error, "#{text(file)} is not a regular file" unless io.stat.file?

        io.read.b
      end
    rescue Errno::ENOENT
      raise Error, "Unison left no copy at #{text(file)}" unless optional
    end

    # git merge-file on copies in a folder of the run, never on the files of Unison in the replica.
    # The labels name the sides in the markers of the candidate, instead of the temporary files.
    # +three+ holds the hub, the base and the worktree, in the order of git merge-file.
    def three_way(run_dir, three)
      work = File.join(run_dir, ".work-#{SecureRandom.hex(8)}")
      Dir.mkdir(work, 0o700)
      files = three.map { |side, content| File.join(work, side.to_s).tap { File.write(it, content, perm: 0o600) } }
      # In the directory of the pair, like Unison; Runner removes the local variables of Git (E15).
      @runner.run("git", "merge-file", "-p", "--diff3", "-L", "hub", "-L", "base", "-L", "worktree", *files,
        chdir: File.dirname(run_dir))
    ensure
      FileUtils.rm_rf(work) if work
    end

    # NEW is a new name: O_EXCL never writes over a file that is there already.
    def publish(file, content)
      File.open(file, File::WRONLY | File::CREAT | File::EXCL | File::NOFOLLOW, 0o600) do |io|
        io.write(content)
        io.fsync
      end
    end

    # A record appears whole: built in .new-<name>, then renamed. Returns the exit status of the helper:
    # 0 for a clean merge only.
    def record(run_dir, path, kind, versions, base = nil, candidate = nil)
      name = SecureRandom.hex(8)
      building = File.join(run_dir, ".new-#{name}")
      Dir.mkdir(building, 0o700)
      {"base" => base, "candidate" => candidate}.each do |file, content|
        File.write(File.join(building, file), content, perm: 0o600) if content
      end
      data = {"version" => 1, "path" => Pairs.encode(path), "kind" => kind,
              "hub" => Digest::SHA256.hexdigest(versions[:hub]), "worktree" => Digest::SHA256.hexdigest(versions[:worktree]),
              "base" => !base.nil?, "candidate" => !candidate.nil?}
      File.write(File.join(building, MergeRun::RECORD), JSON.generate(data), perm: 0o600)
      File.rename(building, File.join(run_dir, name))
      (kind == MergeRun::MERGED) ? EXIT_OK : EXIT_CONFLICT
    end

    def text(value) = value.to_s.dup.force_encoding(Encoding::UTF_8).scrub
  end
end
