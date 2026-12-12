# frozen_string_literal: true

require "test_helper"

class VersionTest < Minitest::Test
  def test_version_is_a_release_number
    assert_match(/\A\d+\.\d+\.\d+\z/, Wt::VERSION)
  end
end
