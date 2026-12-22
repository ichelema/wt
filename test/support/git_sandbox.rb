# frozen_string_literal: true

require "digest"
require "fileutils"
require "open3"
require "tmpdir"

# Real Git repositories in a temporary directory. Include it in a test class.
module GitSandbox
  # The code under test inherits the environment of the test process. Without these variables Git
  # would read the configuration of the user and, when the suite runs inside a Git hook or
  # `git rebase --exec`, GIT_DIR would point every command at the repository of the user.
  GIT_ENV = {
    "GIT_CONFIG_GLOBAL" => File::NULL,
    "GIT_CONFIG_NOSYSTEM" => "1",
    "GIT_AUTHOR_NAME" => "wt test",
    "GIT_AUTHOR_EMAIL" => "wt@example.com",
    "GIT_COMMITTER_NAME" => "wt test",
    "GIT_COMMITTER_EMAIL" => "wt@example.com"
  }.freeze
  `git rev-parse --local-env-vars`.split.each { ENV.delete(it) }
  ENV.update(GIT_ENV)

  # The canonical root of the temporary files of one test. Git does not look for a repository
  # above it: a directory without a repository stays without one wherever TMPDIR is.
  # Git reads $HOME/.config/git/ignore even with GIT_CONFIG_GLOBAL, and Unison looks for ~/.unison:
  # while a test runs, the test process and the commands it starts use the HOME of the sandbox.
  def sandbox
    @sandbox ||= File.realpath(Dir.mktmpdir("wt-test")).tap do
      ENV["GIT_CEILING_DIRECTORIES"] = it
      Dir.mkdir(File.join(it, "home"))
      @user_home = ENV.values_at("HOME", "XDG_CONFIG_HOME")
      ENV["HOME"] = File.join(it, "home")
      ENV["XDG_CONFIG_HOME"] = File.join(it, "home", ".config")
    end
  end

  # The HOME of the commands that a test starts. It exists before the first snapshot of the sandbox.
  def home = File.join(sandbox, "home")

  def teardown
    if @sandbox
      ENV["HOME"], ENV["XDG_CONFIG_HOME"] = @user_home
      # A test can leave a directory without permissions, also in a replica that Unison wrote:
      # rm_rf would leave it behind without an error.
      FileUtils.chmod_R("u+rwx", @sandbox, force: true)
      FileUtils.rm_rf(@sandbox)
    end
  ensure
    super
  end

  def git(dir, *args)
    stdout, stderr, status = Open3.capture3("git", *args, chdir: dir)
    raise "git #{args.join(" ")} failed in #{dir}: #{stderr}" unless status.success?

    stdout
  end

  # A repository on the branch main with one empty commit, so that worktrees can be added.
  # After a commit Git starts its maintenance in the background, which creates and removes
  # .git/objects/maintenance.lock while a snapshot reads .git: it stays off.
  def create_repo(name = "main")
    path = File.join(sandbox, name)
    git(sandbox, "init", "-q", "-b", "main", path)
    git(path, "config", "maintenance.auto", "false")
    git(path, "config", "gc.auto", "0")
    git(path, "commit", "-q", "--allow-empty", "-m", "initial commit")
    path
  end

  def write_file(dir, relative, content = "")
    path = File.join(dir, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
    path
  end

  def commit_file(repo, relative, content = "")
    write_file(repo, relative, content)
    git(repo, "add", "--", relative)
    git(repo, "commit", "-q", "-m", "add #{relative}")
  end

  # options go before the path: "--detach", or "-b" and a branch name. The hook post-checkout that
  # wt init installs does not run: the worktree stays without a pair whatever wt the PATH holds, as
  # the tests of the other commands expect. test/integration/post_checkout_test.rb runs the hook.
  def add_worktree(repo, path, *options)
    git(repo, "-c", "core.hooksPath=#{File::NULL}", "worktree", "add", "-q", *options, path)
    path
  end

  # As #snapshot, with the change time too: two equal results mean that nothing was even touched.
  def frozen(dir = sandbox)
    Dir.glob("**/*", File::FNM_DOTMATCH, base: dir).sort.to_h do |entry|
      path = File.join(dir, entry)
      stat = File.lstat(path)
      [entry, [stat.ftype, stat.mode, stat.mtime, stat.ctime, (Digest::SHA256.file(path).hexdigest if stat.file?)]]
    end
  end

  # Type, mode, modification time and content of every entry under +dir+, Git directories included:
  # two equal snapshots mean that nothing was created, removed or rewritten in between.
  def snapshot(dir = sandbox)
    Dir.glob("**/*", File::FNM_DOTMATCH, base: dir).sort.to_h do |entry|
      path = File.join(dir, entry)
      stat = File.lstat(path)
      [entry, [stat.ftype, stat.mode, stat.mtime, (Digest::SHA256.file(path).hexdigest if stat.file?)]]
    end
  end
end
