# frozen_string_literal: true

require "securerandom"

module Clavisco
  module ServiceLayer
    # Builds and executes batch requests (ChangeSets) against SAP Service Layer.
    # Mirrors .NET ServiceLayerBatchWriter: multiple operations in a single HTTP call.
    #
    # SAP Service Layer uses OData $batch endpoint with multipart MIME format.
    #
    # Usage:
    #   batch = BatchBuilder.new(client)
    #   batch.add(:post, "Orders", body: { CardCode: "C001", ... })
    #   batch.add(:patch, "Orders(123)", body: { Comments: "Updated" })
    #   results = batch.execute
    #
    class BatchBuilder
      BatchRequest = Struct.new(:method, :resource, :body, keyword_init: true)

      def initialize(client)
        @client = client
        @requests = []
      end

      # Add a request to the batch
      def add(method, resource, body: nil)
        @requests << BatchRequest.new(method: method, resource: resource, body: body)
        self
      end

      # Execute all batch requests in a single HTTP call
      def execute
        return [] if @requests.empty?

        batch_boundary = "batch_#{SecureRandom.hex(16)}"
        changeset_boundary = "changeset_#{SecureRandom.hex(16)}"

        body = build_batch_body(batch_boundary, changeset_boundary)

        # Use raw POST to $batch endpoint
        response = @client.post("$batch", body: body)

        # Parse batch response
        parse_batch_response(response)
      end

      # Number of requests in this batch
      def size
        @requests.size
      end

      private

      def build_batch_body(batch_boundary, changeset_boundary)
        parts = []

        parts << "--#{batch_boundary}"
        parts << "Content-Type: multipart/mixed; boundary=#{changeset_boundary}"
        parts << ""

        @requests.each_with_index do |req, idx|
          parts << "--#{changeset_boundary}"
          parts << "Content-Type: application/http"
          parts << "Content-Transfer-Encoding: binary"
          parts << "Content-ID: #{idx + 1}"
          parts << ""

          method = req.method.to_s.upcase
          parts << "#{method} /b1s/v1/#{req.resource} HTTP/1.1"
          parts << "Content-Type: application/json"
          parts << ""

          if req.body
            parts << (req.body.is_a?(String) ? req.body : req.body.to_json)
          end

          parts << ""
        end

        parts << "--#{changeset_boundary}--"
        parts << "--#{batch_boundary}--"

        parts.join("\r\n")
      end

      def parse_batch_response(response)
        # Batch responses are multipart MIME — for now return raw
        # TODO: Parse individual response bodies from multipart
        response
      end
    end
  end
end
