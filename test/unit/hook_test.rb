# frozen_string_literal: true

require "test_helper"

class HookTest < Minitest::Test
  SITE = File.expand_path("../../docs/src/content/docs/index.md", __dir__)

  # The hooks in the repositories of the users keep this address: the section must keep its name.
  def test_the_address_in_the_messages_is_a_section_of_the_site
    section = Wt::Hook::INSTALL[/#(\w+)\z/, 1]

    assert_match(/^## #{section}$/i, File.read(SITE))
  end
end
