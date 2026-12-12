# frozen_string_literal: true

require "test_helper"

class ErrorsTest < Minitest::Test
  def test_each_error_maps_to_its_exit_code
    assert_equal 0, Wt::EXIT_OK
    assert_equal 10, Wt::ConflictError.new.exit_code
    assert_equal 11, Wt::NotConvergedError.new.exit_code
    assert_equal 20, Wt::Error.new.exit_code
    assert_equal 64, Wt::UsageError.new.exit_code
    assert_equal 130, Wt::InterruptedError.new.exit_code
  end
end
