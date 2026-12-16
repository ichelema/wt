# frozen_string_literal: true

# Loaded with `ruby -r` into a wt of the T26 tests (test/integration/leftovers_test.rb): every merge
# helper that this wt starts loads merge_pause_helper.rb too. wt removes RUBYOPT from the
# environment of the helper (Unison.helper_env): the patch puts it back. The path has no space,
# which would split RUBYOPT.
require "wt"

Wt::Unison.singleton_class.prepend(Module.new do
  def helper_env = super.merge("RUBYOPT" => "-r#{File.expand_path("merge_pause_helper.rb", __dir__)}")
end)
