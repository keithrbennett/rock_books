# frozen_string_literal: true

require 'spec_helper'
require_relative '../../../../lib/rock_books/errors/transaction_not_balanced_error'

RSpec.describe RockBooks::TransactionNotBalancedError do
  it 'normalizes the discrepancy to BigDecimal and formats whole-cent values with 2 decimal places' do
    error = described_class.new(-90, 'ctx')
    expect(error.discrepancy).to eq(BigDecimal('-90'))
    expect(error.discrepancy).to be_a(BigDecimal)
    expect(error.message).to eq('Transaction not balanced; discrepancy is -90.00. Context: ctx')
  end

  it 'reports a sub-cent discrepancy exactly rather than rounding it to 0.00' do
    error = described_class.new(BigDecimal('0.00001'), 'ctx')
    expect(error.discrepancy).to eq(BigDecimal('0.00001'))
    expect(error.message).to include('discrepancy is 0.00001.')
  end
end
