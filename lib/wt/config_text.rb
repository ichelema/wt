# frozen_string_literal: true

module Wt
  # The text of config.yml with one path more or less in its list, and every other line as it is: the
  # comments belong to the user (decision of the user of 2026-12-22, ICH-803). It knows one form of the
  # list, the one that wt init writes: an item on each line. The result is parsed again, so a text
  # that wt did not understand is an error, and never a wrong list.
  class ConfigText
    BOM = "\xEF\xBB\xBF".b

    def initialize(bytes, file)
      @bytes = bytes.b
      @file = file
      @config = Config.parse(bytes, file)
    end

    def paths = @config.paths

    # With +path+ after the last item, and without the items inside it.
    def add(path)
      rewrite(path, paths.reject { Config.covered?(it, [path]) } + [path]) do |line, column|
        "#{line.byteslice(0, column)}#{scalar(path)}#{line[/\r?\n\z/] || "\n"}".b
      end
    end

    # Without +path+ and the items inside it.
    def remove(path) = rewrite(path, paths - [path])

    private

    # Takes out the items at +path+ or inside it. The block, when given, makes a new line from the last
    # item and its column. +expected+ is the list that wt must read in the result.
    def rewrite(path, expected)
      raise unknown unless Config.text(@bytes).encoding == Encoding::UTF_8

      lines = @bytes.delete_prefix(BOM).lines
      items = items(lines)
      gone = items.select { Config.covered?(Config.normalize(it.value), [path]) }.map(&:start_line)
      last = items.last
      text = lines.each_with_index.flat_map do |line, index|
        kept = gone.include?(index) ? [] : [line]
        next kept unless block_given? && index == last.start_line

        # The last line of the file may have no end.
        [*kept.map { it.end_with?("\n") ? it : "#{it}\n".b }, yield(line, last.start_column)]
      end
      result = (@bytes.start_with?(BOM) ? BOM : "".b) + text.join
      return result if Config.parse(result, @file) == @config.with(paths: expected)

      raise unknown
    end

    # The nodes of the list. Each one must be on a line of its own, after its dash: Psych and Ruby may
    # also count the lines in two ways (a carriage return alone), and then the dash is not there.
    def items(lines)
      root = Psych.parse_stream(lines.join.force_encoding(Encoding::UTF_8)).children.first.root
      list = root.children.each_slice(2).find { |key, _| key.value == "paths" }.last
      raise unknown unless list.style == Psych::Nodes::Sequence::BLOCK
      return list.children if list.children.all? { |item|
        item.start_line == item.end_line && lines[item.start_line]&.byteslice(0, item.start_column)&.match?(/\A *- +\z/n)
      }

      raise unknown
    end

    # +path+ as YAML writes it, with quotes when it needs them, on one line.
    def scalar(path) = YAML.dump([path], line_width: -1).delete_prefix("---\n- ").chomp

    def unknown
      Error.new("wt can change the list of paths of #{@file} only when each path is on a line of its own: run 'wt config edit'")
    end
  end
end
