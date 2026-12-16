# frozen_string_literal: true

module RockBooks
  class ReportDocument
    attr_reader :short_name, :data, :single_account, :metadata

    def initialize(short_name:, data:, metadata:, single_account: false, &text_renderer)
      @short_name = short_name
      @data = data
      @metadata = metadata
      @single_account = single_account
      @text_renderer = text_renderer
    end

    def text
      @text ||= @text_renderer.call
    end
  end
end
