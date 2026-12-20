# frozen_string_literal: true

require_relative '../constants'
require_relative '../errors/error'
require_relative '../types/expanded_entry'
require_relative 'chart_of_accounts'
require_relative 'journal'

module RockBooks
  # Pure immutable input data container holding a ChartOfAccounts and its Journals.
  # Runtime CLI options belong to BookSetReporter, not BookSet.
  class BookSet
    attr_reader :chart_of_accounts, :journals

    def initialize(chart_of_accounts:, journals:)
      unless chart_of_accounts.is_a?(ChartOfAccounts)
        raise Error, "BookSet chart_of_accounts must be a ChartOfAccounts, got #{chart_of_accounts.class}."
      end

      unless journals.is_a?(Array) && journals.all?(Journal)
        raise Error, 'BookSet journals must be an Array of Journal.'
      end

      @chart_of_accounts = chart_of_accounts
      @journals = journals.dup.freeze
    end

    def journal_names
      journals.map(&:short_name)
    end
    alias jnames journal_names

    def all_acct_amounts
      @all_acct_amounts ||= ExpandedEntry.entries_acct_amounts(all_entries)
    end

    # All expanded entries, sorted by date and document short name. The reports share this
    # array, so it is sorted only once; it is frozen so that no caller can reorder it.
    def all_entries
      @all_entries ||= Journal.entries_in_documents(journals).freeze
    end

    # All expanded entries, sorted by descending amount; frozen and shared, like all_entries.
    def all_entries_by_amount
      @all_entries_by_amount ||= ExpandedEntry.sorted_by_amount_descending(all_entries).freeze
    end

    def to_h(content: 'documents')
      require_relative '../serialization/serializer'
      Serialization::Serializer.to_h(self, content: content)
    end

    # Serializes this BookSet to canonical pretty-printed JSON when called directly,
    # or forwards Ruby's JSON generator `state` when invoked via JSON.generate,
    # JSON.pretty_generate, or nested inside another structure's #to_json.
    def to_json(*state, content: 'documents')
      require_relative '../serialization/serializer'
      return Serialization::Serializer.to_json(self, content: content) if state.empty?

      Serialization::Serializer.check_json_version!
      Serialization::Serializer.to_h(self, content: content).to_json(*state)
    end

    # Serializes this BookSet to canonical tag-free YAML (line_width: -1) when called
    # with no Psych options (including Psych's default `nil` or `{}`). If caller-supplied
    # Psych options are passed (e.g. `to_yaml(line_width: 80)`), forwards them to Hash#to_yaml.
    def to_yaml(*args, content: 'documents', **options)
      require_relative '../serialization/serializer'
      if options.empty? && (args.empty? || args == [nil] || args == [{}])
        return Serialization::Serializer.to_yaml(self, content: content)
      end

      Serialization::Serializer.to_h(self, content: content).to_yaml(*args, **options)
    end

    def encode_with(coder)
      coder.represent_map(nil, to_h)
    end

    def ==(other)
      other.is_a?(BookSet) &&
        chart_of_accounts == other.chart_of_accounts &&
        journals          == other.journals
    end
    alias eql? ==

    def hash
      [self.class, chart_of_accounts, journals].hash
    end
  end
end
