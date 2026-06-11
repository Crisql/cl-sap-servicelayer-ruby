# frozen_string_literal: true

module Clavisco
  module ServiceLayer
    # OData filter builder for SAP Service Layer queries.
    # Provides safe string escaping and composable filter expressions.
    #
    # Usage:
    #   filter = OdataFilter.and(
    #     OdataFilter.eq("CardType", "C"),
    #     OdataFilter.contains("CardName", "Clavisco")
    #   )
    #   client.get("BusinessPartners", params: { "$filter" => filter })
    #
    class OdataFilter
      class << self
        def eq(field, value)
          "#{field} eq #{format_value(value)}"
        end

        def ne(field, value)
          "#{field} ne #{format_value(value)}"
        end

        def gt(field, value)
          "#{field} gt #{format_value(value)}"
        end

        def ge(field, value)
          "#{field} ge #{format_value(value)}"
        end

        def lt(field, value)
          "#{field} lt #{format_value(value)}"
        end

        def le(field, value)
          "#{field} le #{format_value(value)}"
        end

        def contains(field, value)
          "contains(#{field}, #{format_value(value)})"
        end

        def starts_with(field, value)
          "startswith(#{field}, #{format_value(value)})"
        end

        def ends_with(field, value)
          "endswith(#{field}, #{format_value(value)})"
        end

        def and(*conditions)
          conditions.compact.join(" and ")
        end

        def or(*conditions)
          conditions.compact.join(" or ")
        end

        def group(expression)
          "(#{expression})"
        end

        private

        def format_value(value)
          case value
          when String
            "'#{escape_string(value)}'"
          when Integer, Float
            value.to_s
          when TrueClass, FalseClass
            value.to_s
          when NilClass
            "null"
          when DateTime, Time
            "'#{value.strftime('%Y-%m-%dT%H:%M:%S')}'"
          when Date
            "'#{value.strftime('%Y-%m-%d')}'"
          else
            "'#{escape_string(value.to_s)}'"
          end
        end

        # Escape single quotes in OData string values
        def escape_string(value)
          value.gsub("'", "''")
        end
      end
    end
  end
end
