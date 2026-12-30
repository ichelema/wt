# frozen_string_literal: true

require "test_helper"

class HookTest < Minitest::Test
  SITE = File.expand_path("../../docs/src/content/docs/index.md", __dir__)

  # The hooks in the repositories of the users keep this address: the section must keep its name.
  def test_the_address_in_the_messages_is_a_section_of_the_site
    section = Wt::Hook::INSTALL[%r{ https://ichelema\.github\.io/wt/#(\S+)\z}, 1]

    assert_includes File.readlines(SITE, chomp: true).grep(/\A## /).map { it.delete_prefix("## ").downcase }, section
  end
end
