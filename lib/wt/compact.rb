# frozen_string_literal: true

module Wt
  # `wt compact` (WT_PLAN.md, section 3; ICH-809): packs the saved versions of the shared files, or
  # deletes them all with --clear. It runs only when the user asks for it (decision of the user of
  # 2026-12-22), under the lock of the repository.
  class Compact
    # +before+ and +after+ are sizes in bytes, nil when there is nothing saved; +after+ is nil also
    # after a deletion.
    Report = Data.define(:dir, :cleared, :before, :after, :code, :message)

    def initialize(clear: false)
      @clear = clear
    end

    def run
      Sync.locked do |repository, _config|
        versions = Versions.new(repository)
        before, after = @clear ? versions.clear : versions.compact
        Report.new(dir: versions.dir, cleared: @clear, before:, after:, code: EXIT_OK, message: nil)
      end
    rescue SystemCallError => e
      raise Error, "cannot compact the saved versions: #{e.message}"
    end
  end
end
