# frozen_string_literal: true

require_relative '../../lib/rock_books/reports/helpers/receipts_hyperlink_converter'

module RockBooks
  RSpec.describe RockBooks::ReceiptsHyperlinkConverter do
    let(:receipt_filename) { '01/2019-01-25-my-receipt.pdf' }

    let(:input_line_with_spaces_after_colon) do
      ->(num_spaces) do
        "Receipt:#{' ' * num_spaces}#{receipt_filename}"
      end
    end

    let(:expected_hyperlinked_receipt_line) do
      ->(filespec) do
        up_spec = filespec.include?('/single-account/') ? '../../../' : '../../'
        %(Receipt: <a href="#{up_spec}receipts/#{receipt_filename}">#{receipt_filename}</a>)
      end
    end

    it 'returns the identical string when there are no receipt specifications' do
      string = '<p class="p1">Totals</p>'
      expect(described_class.convert(string, '')).to eq(string)
    end

    it 'returns an empty string for an empty string' do
      expect(described_class.convert('', '')).to eq('')
    end

    it 'hyperlinks a valid receipt line with 0 spaces after Receipt:' do
      input_line = input_line_with_spaces_after_colon.(0)
      expect(described_class.convert(input_line, '')).to eq(expected_hyperlinked_receipt_line.(''))
    end

    it 'hyperlinks a valid receipt line with 1 spaces after Receipt:' do
      input_line = input_line_with_spaces_after_colon.(1)
      expect(described_class.convert(input_line, '')).to eq(expected_hyperlinked_receipt_line.(''))
    end

    it 'hyperlinks a valid receipt line with 5 spaces after Receipt:' do
      input_line = input_line_with_spaces_after_colon.(5)
      expect(described_class.convert(input_line, '')).to eq(expected_hyperlinked_receipt_line.(''))
    end

    specify "href includes '../../..'' only if filespec includes 'single-account'" do
      input_line = input_line_with_spaces_after_colon.(5)
      expect(described_class.convert(input_line, 'x/single-account/y')).to include('../../../')
      expect(described_class.convert(input_line, 'x/triple-account/y')).not_to include('../../../')
    end

    it 'handles regex metacharacters in receipt filenames without raising' do
      input_line = 'Receipt: 01/a[1].pdf'
      expect(described_class.convert(input_line, '')).to eq(
        'Receipt: <a href="../../receipts/01/a%5B1%5D.pdf">01/a[1].pdf</a>'
      )
    end

    it 'URL-encodes spaces, parentheses, and URL-special characters in href' do
      input_line = 'Receipt: 01/invoice (1) #2?v=100%.pdf'
      expect(described_class.convert(input_line, '')).to eq(
        'Receipt: <a href="../../receipts/01/invoice%20%281%29%20%232%3Fv%3D100%25.pdf">' \
        '01/invoice (1) #2?v=100%.pdf</a>'
      )
    end

    it 'HTML-escapes dangerous characters in href and link text' do
      input_line = 'Receipt: 01/bad"><script>.pdf'
      result = described_class.convert(input_line, '')
      expect(result).to eq(
        'Receipt: <a href="../../receipts/01/bad%22%3E%3Cscript%3E.pdf">' \
        '01/bad&quot;&gt;&lt;script&gt;.pdf</a>'
      )
    end

    it 'does not double-escape already HTML-escaped receipt lines' do
      input_line = 'Receipt: 01/a&amp;b.pdf'
      expect(described_class.convert(input_line, '')).to eq(
        'Receipt: <a href="../../receipts/01/a%26b.pdf">01/a&amp;b.pdf</a>'
      )
    end

    it 'does not create nested anchors or corrupt mid-line prose and HTML comments' do
      nested = 'Receipt: 01/Invoice: foo.pdf'
      expect(described_class.convert(nested, '')).to eq(
        'Receipt: <a href="../../receipts/01/Invoice%3A%20foo.pdf">01/Invoice: foo.pdf</a>'
      )

      prose = 'Note: see Invoice: 123 for details'
      expect(described_class.convert(prose, '')).to eq(prose)

      comment = '<!-- :RBEntity => "Invoice: Corp" -->'
      expect(described_class.convert(comment, '')).to eq(comment)
    end

    it 'does not hyperlink absolute, backslash-escaping, or dot-dot receipt paths' do
      expect(described_class.convert('Receipt: ../secret.txt', '')).to eq('Receipt: ../secret.txt')
      expect(described_class.convert('Receipt: /01/keep.pdf', '')).to eq('Receipt: /01/keep.pdf')
      expect(described_class.convert('Receipt: ..\..\secret.pdf', '')).to eq('Receipt: ..\..\secret.pdf')
      expect(described_class.convert('Receipt: 01/nonexistent/../keep.pdf', ''))
        .to eq('Receipt: 01/nonexistent/../keep.pdf')
      expect(described_class.convert('Receipt: .', '')).to eq('Receipt: .')
      expect(described_class.convert('Receipt: 01/', '')).to eq('Receipt: 01/')
      expect(described_class.convert('Receipt: 01/.', '')).to eq('Receipt: 01/.')
      expect(described_class.convert('Receipt: C:\foo.pdf', '')).to eq('Receipt: C:\foo.pdf')
    end

    it 'hyperlinks standalone Invoice: lines and respects explicit single_account flag' do
      expect(described_class.convert('Invoice: 01/inv.pdf', '')).to eq(
        'Invoice: <a href="../../invoices/01/inv.pdf">01/inv.pdf</a>'
      )
      expect(described_class.convert('Receipt: 01/r.pdf', '/tmp/single-account/html/ck.html',
        single_account: false)).to eq('Receipt: <a href="../../receipts/01/r.pdf">01/r.pdf</a>')
      expect(described_class.convert('Receipt: 01\win.pdf', '')).to eq(
        'Receipt: <a href="../../receipts/01/win.pdf">01\win.pdf</a>'
      )
      expect(described_class.convert('Receipt: ./01//clean.pdf', '')).to eq(
        'Receipt: <a href="../../receipts/01/clean.pdf">./01//clean.pdf</a>'
      )
      expect(described_class.convert('Receipt: a:1.pdf', '')).to eq(
        'Receipt: <a href="../../receipts/a%3A1.pdf">a:1.pdf</a>'
      )
    end

    it 'does not hyperlink Receipt: or Invoice: lines inside report banners' do
      banner = '-' * 80
      report_html = [
        '<pre>',
        banner,
        '                          Receipt: Banner Entity LLC',
        '                          Invoice: Banner Title',
        banner,
        '',
        '2020-01-01    10.00  supplies  Supplies',
        'Receipt: 01/real-receipt.pdf',
        'Invoice: 01/real-invoice.pdf',
        '</pre>',
      ].join("\n")

      converted = described_class.convert(report_html, 'html/ck.html', single_account: false)
      expect(converted).to include('                          Receipt: Banner Entity LLC')
      expect(converted).to include('                          Invoice: Banner Title')
      expect(converted).to include(
        'Receipt: <a href="../../receipts/01/real-receipt.pdf">01/real-receipt.pdf</a>'
      )
      expect(converted).to include(
        'Invoice: <a href="../../invoices/01/real-invoice.pdf">01/real-invoice.pdf</a>'
      )
    end

    it 'still hyperlinks receipts after 40+-hyphen dividers in descriptions and account banners' do
      banner = '-' * 80
      divider = '-' * 45
      report_html = [
        '<pre>',
        banner,
        '                          Receipt: Banner Entity LLC',
        banner,
        '',
        '2020-01-01    10.00  supplies  Supplies',
        divider,
        'Receipt: 01/after-single-divider.pdf',
        banner,
        'Account: supplies -- Supplies  Total: 10.00',
        banner,
        '2020-01-02    20.00  supplies  Supplies',
        divider,
        'Receipt: 01/after-account-banner.pdf',
        divider,
        'Invoice: 01/after-second-divider.pdf',
        '</pre>',
      ].join("\n")

      converted = described_class.convert(report_html, 'html/all_txns_by_acct.html', single_account: false)
      expect(converted).to include('                          Receipt: Banner Entity LLC')
      expect(converted).to include(
        'Receipt: <a href="../../receipts/01/after-single-divider.pdf">01/after-single-divider.pdf</a>'
      )
      expect(converted).to include(
        'Receipt: <a href="../../receipts/01/after-account-banner.pdf">01/after-account-banner.pdf</a>'
      )
      expect(converted).to include(
        'Invoice: <a href="../../invoices/01/after-second-divider.pdf">01/after-second-divider.pdf</a>'
      )
    end

    it 'hyperlinks receipts surrounded by 40+-hyphen dividers when there is no initial banner' do
      divider = '-' * 50
      snippet = [
        'Transaction note',
        divider,
        'Receipt: 01/between-dividers.pdf',
        divider,
      ].join("\n")

      converted = described_class.convert(snippet, 'html/ck.html', single_account: false)
      expect(converted).to include(
        'Receipt: <a href="../../receipts/01/between-dividers.pdf">01/between-dividers.pdf</a>'
      )
    end
  end
end
