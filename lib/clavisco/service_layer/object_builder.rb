# frozen_string_literal: true

module Clavisco
  module ServiceLayer
    # Builds SAP Service Layer request payloads from Ruby hashes/objects.
    # Mirrors .NET BuildServiceLayerObject: field removal, UDF flattening,
    # and conditional field filtering.
    #
    # Usage:
    #   payload = ObjectBuilder.new(order_hash)
    #     .remove_fields("DocEntry", "DocNum")
    #     .flatten_udfs(:U_Fields)
    #     .build
    #
    class ObjectBuilder
      def initialize(object)
        @object = deep_dup(object)
        @fields_to_remove = []
        @udf_keys = []
        @flush_conditions = []
      end

      # Remove fields from the payload before sending
      # Mirrors .NET fieldsToRemove parameter
      def remove_fields(*field_names)
        @fields_to_remove += field_names.flatten.map(&:to_s)
        self
      end

      # Flatten UDF arrays into individual U_ properties
      # Mirrors .NET UDF handling in BuildServiceLayerObject
      #
      # Input:  { Name: "Order1", Udfs: [{ Name: "U_Custom1", Value: "abc" }] }
      # Output: { Name: "Order1", U_Custom1: "abc" }
      def flatten_udfs(udf_key = :Udfs)
        @udf_keys << udf_key.to_s
        self
      end

      # Add conditional field removal
      # Mirrors .NET flush conditions (delegate-based filtering)
      def flush_if(&condition)
        @flush_conditions << condition
        self
      end

      # Build the final payload
      def build
        result = @object.dup

        # Remove specified fields
        @fields_to_remove.each do |field|
          result.delete(field)
          result.delete(field.to_sym)
        end

        # Flatten UDFs
        @udf_keys.each do |key|
          udfs = result.delete(key) || result.delete(key.to_sym)
          next unless udfs.is_a?(Array)

          udfs.each do |udf|
            name = udf[:Name] || udf["Name"]
            value = udf[:Value] || udf["Value"]
            next unless name

            result[name] = value
          end
        end

        # Apply flush conditions
        @flush_conditions.each do |condition|
          result.reject! { |key, value| condition.call(key, value) }
        end

        # Process line items recursively
        result.each do |key, value|
          if value.is_a?(Array) && value.first.is_a?(Hash)
            result[key] = value.map { |item| process_line_item(item) }
          end
        end

        result
      end

      private

      def process_line_item(item)
        line = item.dup

        # Remove fields from lines
        @fields_to_remove.each do |field|
          line.delete(field)
          line.delete(field.to_sym)
        end

        # Flatten UDFs in lines
        @udf_keys.each do |key|
          udfs = line.delete(key) || line.delete(key.to_sym)
          next unless udfs.is_a?(Array)

          udfs.each do |udf|
            name = udf[:Name] || udf["Name"]
            value = udf[:Value] || udf["Value"]
            line[name] = value if name
          end
        end

        line
      end

      def deep_dup(obj)
        case obj
        when Hash
          obj.each_with_object({}) { |(k, v), h| h[k] = deep_dup(v) }
        when Array
          obj.map { |v| deep_dup(v) }
        else
          begin
            obj.respond_to?(:dup) ? obj.dup : obj
          rescue TypeError
            obj
          end
        end
      end
    end
  end
end
