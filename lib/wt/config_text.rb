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

    # The items of the list. Each one must be on a line of its own, after its dash, and up to the last one
    # YAML must count the lines as Ruby does: it ends one also at a carriage return alone.
    def items(lines)
      text = lines.join.force_encoding(Encoding::UTF_8)
      items = ConfigOutline.new(text).items
      raise unknown unless items.map(&:value) == YAML.safe_load(text)["paths"]

      above = lines.first(items.last.start_line + 1).join.force_encoding(Encoding::UTF_8)
      raise unknown unless above.scan(ConfigOutline::BREAK).size == above.count("\n")

      items
    end

    # +path+ as YAML writes it, with quotes when it needs them, on one line.
    def scalar(path) = YAML.dump([path], line_width: -1).delete_prefix("---\n- ").chomp

    def unknown
      Error.new("wt can change the list of paths of #{@file} only when each path is on a line of its own: run 'wt config edit'")
    end
  end
end
