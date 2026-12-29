# frozen_string_literal: true

module Wt
  # What YAML.safe_load does not tell about config.yml: its top-level keys, repeated ones included,
  # how many documents it has and the line of each item of the list of paths. It knows one form, "key: value"
  # with each key on a line of its own. Every other form is not +known+: the caller compares the
  # outline with the loaded data and refuses the file when they differ, so a text that wt misreads is an
  # error and never a wrong list.
  class ConfigOutline
    Item = Data.define(:value, :start_line, :start_column)

    # The line breaks of YAML 1.1, as libyaml reads them: after one of them a key may begin.
    BREAK = /\r\n|[\n\r\u0085\u2028\u2029]/
    KEY = /\A("(?:[^"\\]|\\.)*"|'(?:[^']|'')*'|[^\s\uFEFF"'#\[\]{},&*!|>%@`-].*?)[ \t]*:(?=[ \t]|\z)/
    MARKER = /\A(---|\.\.\.)(?=[ \t]|\z)/

    attr_reader :keys, :documents, :items, :lines

    # +text+ is valid UTF-8.
    def initialize(text)
      @keys = []
      @items = []
      @documents = 1
      @known = true
      @indent = nil
      @started = false
      @ended = false
      list = text.split(BREAK, -1)
      @lines = list.size
      list.each_with_index { |line, index| read(line, index) }
    end

    def known? = @known

    private

    def read(line, index)
      return if line.match?(/\A[ \t]*(#|\z)/)
      return marker(line) if line.match?(MARKER)
      return if line.start_with?("%") && !@started

      @documents += 1 if @ended
      @started = true
      @ended = false
      content(line, index) if @documents == 1
    end

    # "--- value" puts content on the line of the marker.
    def marker(line)
      if line.start_with?("...")
        @ended = @started
      else
        @documents += 1 if @started
        @started = true
        @ended = false
      end
      @known = false unless line.match?(/\A...[ \t]*(#.*)?\z/)
    end

    def content(line, index)
      column = line[/\A */].size
      @indent ||= column
      rest = line[column..]
      if column < @indent then @known = false
      elsif rest.match?(/\A-( |\z)/) then item(line, index) if @keys.last == "paths"
      # The end of a list in brackets that began on a line above: no key can follow it on its line.
      elsif column == @indent && !rest.start_with?("]") then key(rest)
      end
    end

    def key(rest)
      text = rest[KEY, 1]
      return @known = false unless text

      @keys << YAML.safe_load(text)
    rescue StandardError, NotImplementedError
      @known = false
    end

    # The line of an item is YAML by itself. One that goes on below, or that is text of a longer value,
    # reads as another value, or as nil when the loader cannot build it.
    def item(line, index)
      value = begin
        YAML.safe_load(line).first
      rescue StandardError, NotImplementedError
        nil
      end
      @items << Item.new(value:, start_line: index, start_column: line[/\A *- */].size)
    end
  end
end
