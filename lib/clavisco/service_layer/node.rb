# frozen_string_literal: true

require "net/http"

module Clavisco
  module ServiceLayer
    # Represents a single authenticated SAP Service Layer session.
    # Mirrors .NET Node class: holds session cookies, reuses HTTP connection,
    # serializes requests per consumer via mutex, and tracks session age.
    #
    # Thread safety: each Node has its own Mutex that serializes ALL
    # requests for the same consumer (one-at-a-time per session).
    #
    class Node
      attr_reader :session_id, :route_id, :company_db, :username,
                  :session_owner_id, :base_url
      attr_accessor :has_been_detached

      def initialize(session_id:, route_id:, company_db:, username:,
                     session_owner_id:, base_url:, session_time:)
        @session_id = session_id
        @route_id = route_id
        @company_db = company_db
        @username = username
        @session_owner_id = session_owner_id
        @base_url = base_url.chomp("/") + "/"
        @session_time = session_time

        @push_time = Time.now
        @has_been_detached = false
        @semaphore = Mutex.new
        @http = nil # Reused HTTP connection (mirrors .NET HttpClient per session)
      end

      # Check if session is still valid (not expired, not detached)
      def valid?
        !@has_been_detached && !expired?
      end

      # Check if session has exceeded the timeout
      def expired?
        (Time.now - @push_time).to_f / 60 >= @session_time
      end

      # Update last activity timestamp (called on successful requests only)
      def touch!
        @push_time = Time.now
      end

      # Build the cookie header for requests
      def cookie_header
        cookies = ["B1SESSION=#{@session_id}"]
        cookies << "ROUTEID=#{@route_id}" if @route_id
        cookies.join("; ")
      end

      # Serialize access — only one request at a time per consumer.
      # Mirrors .NET Node.Semaphore.WaitAsync / Release pattern.
      def synchronize(&block)
        @semaphore.synchronize(&block)
      end

      # Execute an HTTP request using this session's persistent connection.
      # Reuses the same Net::HTTP instance for the session lifetime,
      # mirroring .NET's HttpClient reuse per session.
      def execute(method, uri, body: nil)
        connection = get_or_create_http(uri)
        request = build_request(method, uri, body: body)
        connection.request(request)
      rescue Errno::ECONNRESET, Errno::EPIPE, IOError, Net::OpenTimeout => e
        # Connection dropped — reset and retry once
        close_http
        connection = get_or_create_http(uri)
        request = build_request(method, uri, body: body)
        connection.request(request)
      end

      # Clean up the persistent HTTP connection
      def close
        close_http
      end

      private

      # Reuse HTTP connection for session lifetime (mirrors .NET HttpClient per Node)
      def get_or_create_http(uri)
        if @http.nil? || !@http.started?
          @http = Net::HTTP.new(uri.host, uri.port)
          @http.use_ssl = (uri.scheme == "https")
          @http.verify_mode = OpenSSL::SSL::VERIFY_NONE # SAP self-signed certs
          @http.open_timeout = 15
          @http.read_timeout = 60
          @http.keep_alive_timeout = 30
          @http.start
        end
        @http
      end

      def close_http
        @http&.finish if @http&.started?
      rescue IOError
        # Already closed
      ensure
        @http = nil
      end

      def build_request(method, uri, body: nil)
        klass = case method
                when :get    then Net::HTTP::Get
                when :post   then Net::HTTP::Post
                when :patch  then Net::HTTP::Patch
                when :delete then Net::HTTP::Delete
                else raise ArgumentError, "Unsupported method: #{method}"
                end

        req = klass.new(uri.request_uri)
        req["Content-Type"] = "application/json"
        req["Accept"] = "application/json"
        req["Cookie"] = cookie_header

        if body
          req.body = body.is_a?(String) ? body : body.to_json
        end

        req
      end
    end
  end
end
