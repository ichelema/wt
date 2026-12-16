# frozen_string_literal: true

# Loaded with `ruby -r` into a wt of the T26 tests (test/integration/leftovers_test.rb): every merge
# helper that this wt starts runs merge_pause_helper.rb in place of exe/wt. Unison passes WT_EXE
# to the shell between double quotes, so a path with a space stays one word (RUBYOPT would split it).
require "wt"

Wt::Unison.singleton_class.prepend(Module.new do
  def helper_env = super.merge("WT_EXE" => File.expand_path("merge_pause_helper.rb", __dir__))
end)
