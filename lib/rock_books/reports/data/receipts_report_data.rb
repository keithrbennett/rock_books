# frozen_string_literal: true

require 'pathname'
require_relative '../../constants'
require_relative '../../errors/error'

module RockBooks
  class ReceiptsReportData
    attr_reader :all_entries, :receipt_dir

    def initialize(all_entries:, receipt_dir:)
      @all_entries = all_entries
      @receipt_dir = receipt_dir
    end

    def fetch
      missing_receipts = []
      existing_receipts = []

      receipt_root = resolved_receipt_root
      # We will start out putting all filespecs in the unused array, and delete them as they are found in the transactions.
      unused_receipt_filespecs = all_receipt_filespecs(receipt_root)

      all_entries.each do |entry|
        entry.receipts.each do |receipt|
          normalized = receipt.tr('\\', '/')
          resolved_path = existing_receipt_realpath_in_root(receipt, normalized, receipt_root)
          if resolved_path
            unused_receipt_filespecs.delete(Pathname.new(normalized).cleanpath.to_s)
            unused_receipt_filespecs.delete(resolved_path.relative_path_from(receipt_root).to_s)
            existing_receipts << { receipt: receipt, journal: entry.doc_short_name }
          else
            missing_receipts << { receipt: receipt, journal: entry.doc_short_name }
          end
        end
      end

      [missing_receipts, existing_receipts].each do |receipt_list|
        receipt_list.uniq!
        receipt_list.sort_by! { |r| [r[:receipt], r[:journal]] }
      end

      {
        missing:  missing_receipts,
        unused:   unused_receipt_filespecs,
        existing: existing_receipts,
      }
    end


    private def resolved_receipt_root
      if receipt_dir.nil? || receipt_dir.to_s.empty?
        raise Error, 'Receipt directory is not configured.'
      end

      path = Pathname.new(receipt_dir)
      path.exist? ? path.realpath : path.expand_path
    end


    private def resolved_realpath_in_root(full_filespec, receipt_root)
      return nil unless File.file?(full_filespec)

      real_path = Pathname.new(full_filespec).realpath
      root_str = receipt_root.to_s
      prefix = root_str.end_with?(File::SEPARATOR) ? root_str : "#{root_str}#{File::SEPARATOR}"
      real_path.to_s.start_with?(prefix) ? real_path : nil
    rescue SystemCallError
      nil
    end


    private def existing_receipt_realpath_in_root(receipt, normalized_receipt, receipt_root)
      return nil unless RockBooks.safe_relative_path?(receipt)

      resolved_realpath_in_root(receipt_full_filespec(normalized_receipt), receipt_root)
    end


    private def all_receipt_filespecs(receipt_root)
      Dir.glob('**/*', base: receipt_root)
        .select { |rel| resolved_realpath_in_root(File.join(receipt_root, rel), receipt_root) }
        .sort
    end


    private def receipt_full_filespec(receipt_filespec)
      File.join(receipt_dir, receipt_filespec)
    end
  end
end
