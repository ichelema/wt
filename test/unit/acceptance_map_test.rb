# frozen_string_literal: true

require "test_helper"

# The map from the acceptance tests T01–T38 of WT_PLAN.md section 11 to the integration tests
# (test/integration/ACCEPTANCE.md) is complete and names tests that exist.
class AcceptanceMapTest < Minitest::Test
  INTEGRATION = File.expand_path("../integration", __dir__)
  MAP = File.join(INTEGRATION, "ACCEPTANCE.md")

  def rows
    @rows ||= File.readlines(MAP, chomp: true).filter_map do |line|
      next unless line.match?(/\A\|\s*T\d{2}\s*\|/)

      id, scenario, tests, notes = line.split("|", -1)[1..4].map(&:strip)
      [id, scenario, tests, notes]
    end
  end

  def test_the_table_has_the_rows_t01_to_t38_in_order
    expected = (1..38).map { format("T%02d", it) }

    assert_equal expected, rows.map(&:first)
    rows.each { |id, scenario, _tests, _notes| refute_empty scenario, "#{id} has no scenario" }
  end

  def test_every_row_cites_at_least_one_test
    rows.each do |id, _scenario, tests, _notes|
      refute_empty tests.scan(/`([^`#]+)#([^`]+)`/), "#{id} cites no test"
    end
  end

  def test_every_cited_test_exists
    rows.each do |id, _scenario, tests, _notes|
      tests.scan(/`([^`#]+)#([^`]+)`/) do |file, method|
        path = File.join(INTEGRATION, file)
        assert_path_exists path, "#{id} cites #{file}, which does not exist"
        source = File.read(path)
        assert_match(/^[ \t]*def #{Regexp.escape(method)}\b/, source, "#{id} cites #{file}##{method}, which is not defined")
      end
    end
  end
end
