# frozen_string_literal: true

require "securerandom"
require "base64"

module Clavisco
  module ServiceLayer
    # Uploads file attachments to SAP Service Layer via the Attachments2 endpoint.
    # Mirrors .NET AttachmentOperationsBuilder: multipart/form-data upload.
    #
    # Usage:
    #   uploader = AttachmentUploader.new(client)
    #   result = uploader.upload([
    #     { file_name: "invoice.pdf", content: File.read("invoice.pdf") },
    #     { file_name: "photo.jpg",   content: base64_decoded_content }
    #   ])
    #   attachment_entry = result["AbsoluteEntry"]
    #
    class AttachmentUploader
      AttachmentFile = Struct.new(:file_name, :content, keyword_init: true)

      def initialize(client)
        @client = client
      end

      # Upload one or more files as attachments
      # Returns the SAP Attachments2 response with AbsoluteEntry
      def upload(files)
        boundary = "----FormBoundary#{SecureRandom.hex(16)}"
        body = build_multipart_body(files, boundary)

        # Need raw request with custom content type
        node = Clavisco::ServiceLayer::LoadBalancer.instance.get_node(
          session_key: @client.send(:session_key),
          base_url: @client.base_url,
          company_db: @client.company_db,
          username: @client.instance_variable_get(:@username),
          password: @client.instance_variable_get(:@password),
          session_owner_id: @client.session_owner_id,
          use_route_id: @client.instance_variable_get(:@use_route_id),
          session_time: @client.instance_variable_get(:@session_time)
        )

        node.synchronize do
          uri = URI("#{@client.base_url}Attachments2")
          http = Net::HTTP.new(uri.host, uri.port)
          http.use_ssl = (uri.scheme == "https")
          http.verify_mode = OpenSSL::SSL::VERIFY_NONE

          req = Net::HTTP::Post.new(uri.request_uri)
          req["Content-Type"] = "multipart/form-data; boundary=#{boundary}"
          req["Accept"] = "application/json"
          req["Cookie"] = node.cookie_header
          req.body = body

          response = http.request(req)
          node.touch!

          unless response.is_a?(Net::HTTPSuccess) || response.is_a?(Net::HTTPCreated)
            raise Client::ServiceLayerError.new(
              "Attachment upload failed: #{response.code}",
              status_code: response.code.to_i
            )
          end

          JSON.parse(response.body)
        end
      end

      private

      def build_multipart_body(files, boundary)
        parts = []

        files.each do |file|
          file = file.is_a?(Hash) ? AttachmentFile.new(**file) : file

          parts << "--#{boundary}"
          parts << "Content-Disposition: form-data; name=\"files\"; filename=\"#{file.file_name}\""
          parts << "Content-Type: application/octet-stream"
          parts << ""
          parts << file.content
        end

        parts << "--#{boundary}--"
        parts.join("\r\n")
      end
    end
  end
end
