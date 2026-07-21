# frozen_string_literal: true

require "net/http"
require "json"
require "uri"
require "securerandom"
require "singleton"
require_relative "node"
require_relative "odata_filter"
require_relative "object_builder"
require_relative "batch_builder"
require_relative "attachment_uploader"

module Clavisco
  module ServiceLayer
    # Ruby client for SAP Business One Service Layer.
    # Faithful port of cl-sap-servicelayer-dotnet.
    #
    # Architecture mirrors .NET:
    # - Singleton LoadBalancer with per-consumer session pooling
    # - Sessions keyed by "{session_owner_id}|{company_db}|{username}"
    # - Per-session Mutex serializes requests (one-at-a-time per consumer)
    # - Per-sessionKey Mutex prevents duplicate session creation
    # - Persistent HTTP connection per session (mirrors .NET HttpClient reuse)
    # - Auto-reconnect on session expiration (20 min default)
    # - ROUTEID capture for load-balanced SAP servers
    # - Retry with fresh session on failure
    #
    class Client
      class ServiceLayerError < StandardError
        attr_reader :status_code, :sap_error_code, :sap_message

        def initialize(message, status_code: nil, sap_error_code: nil, sap_message: nil)
          @status_code = status_code
          @sap_error_code = sap_error_code
          @sap_message = sap_message
          super(message)
        end
      end

      class AuthenticationError < ServiceLayerError; end
      class SessionExpiredError < ServiceLayerError; end
      class NotFoundError < ServiceLayerError; end

      # Configuration (mirrors SlConfiguration)
      DEFAULT_SESSION_TIME = 20    # minutes
      DEFAULT_RETRY_COUNT = 1
      DEFAULT_RETRY_DELAY_MS = 500

      attr_reader :base_url, :company_db, :session_owner_id

      # Fix #7: Input validation (mirrors .NET Internals validation)
      def initialize(base_url:, company_db:, username:, password:,
                     session_owner_id:, use_route_id: true,
                     session_time: nil, retry_count: nil, retry_delay_ms: nil)
        raise ArgumentError, "base_url is required" if base_url.to_s.strip.empty?
        raise ArgumentError, "company_db is required" if company_db.to_s.strip.empty?
        raise ArgumentError, "username is required" if username.to_s.strip.empty?
        raise ArgumentError, "password is required" if password.to_s.strip.empty?
        raise ArgumentError, "session_owner_id is required" if session_owner_id.to_s.strip.empty?

        begin
          URI.parse(base_url)
        rescue URI::InvalidURIError
          raise ArgumentError, "base_url is not a valid URI: #{base_url}"
        end

        @base_url = base_url.chomp("/") + "/"
        @company_db = company_db
        @username = username
        @password = password
        @session_owner_id = session_owner_id
        @use_route_id = use_route_id
        @session_time = session_time || DEFAULT_SESSION_TIME
        @retry_count = retry_count || DEFAULT_RETRY_COUNT
        @retry_delay_ms = retry_delay_ms || DEFAULT_RETRY_DELAY_MS
      end

      # ── CRUD operations ──

      def get(resource, params: {})
        query = params.any? ? "?#{URI.encode_www_form(params)}" : ""
        execute_request(:get, "#{resource}#{query}")
      end

      def post(resource, body:)
        execute_request(:post, resource, body: body)
      end

      def patch(resource, body:)
        execute_request(:patch, resource, body: body)
      end

      def delete(resource)
        execute_request(:delete, resource)
      end

      # ── UDT helpers ──

      def udt_exists?(table_name)
        get("UserTablesMD('#{table_name}')")
        true
      rescue NotFoundError
        false
      end

      def create_udt(table_name, description, table_type = "bott_NoObject")
        post("UserTablesMD", body: {
          TableName: table_name,
          TableDescription: description,
          TableType: table_type
        })
      end

      # Create a UDF in SAP via UserFieldsMD.
      # All values are passed through as-is, including table_name — the caller
      # decides the exact SAP TableName to write ("@CL_TEST" for a UDT, "OCRD"
      # for a native table). This mirrors create_udt/udt_exists?, which also
      # never guess or rewrite the table name.
      def create_udf(table_name, field_name:, description:, type:, sub_type:,
                      mandatory:, size: nil, default_value: nil)
        body = {
          TableName: table_name,
          Name: field_name,
          Description: description,
          Type: type,
          SubType: sub_type,
          Mandatory: mandatory
        }
        body[:Size] = size if size
        body[:DefaultValue] = default_value if default_value
        post("UserFieldsMD", body: body)
      end

      # Query UDT data rows.
      # SAP SL exposes UDT data with U_ prefix (e.g. U_CL_EMA_LOG_EVENTS).
      # @ prefix is only for UserFieldsMD references, not data access.
      def query_udt(table_name, filter: nil, top: nil, skip: nil, order_by: nil, select: nil)
        udt_table = udt_data_resource(table_name)
        params = {}
        params["$filter"] = filter if filter
        params["$top"] = top if top
        params["$skip"] = skip if skip
        params["$orderby"] = order_by if order_by
        params["$select"] = select if select
        get(udt_table, params: params)
      end

      # Insert a row into a UDT.
      # Code and Name are SAP system fields (no U_ prefix).
      # All other fields get U_ prefix automatically.
      def insert_udt_row(table_name, data)
        udt_table = udt_data_resource(table_name)
        # Separate system fields from user fields
        system_keys = %w[Code Name DocEntry]
        body = {}
        data.each do |key, value|
          key_str = key.to_s
          if system_keys.include?(key_str)
            body[key_str] = value
          else
            field_name = key_str.start_with?("U_") ? key_str : "U_#{key_str}"
            body[field_name] = value
          end
        end
        body["Code"] ||= SecureRandom.uuid[0..19]
        body["Name"] ||= body["Code"]
        post(udt_table, body: body)
      end

      # Build the SL resource name for UDT data access.
      # SAP SL exposes UDT data with U_ prefix (confirmed from DbResources: U_CASHFLOW).
      # Input can be "CL_EMA_LOG_EVENTS", "@CL_EMA_LOG_EVENTS", or "U_CL_EMA_LOG_EVENTS".
      def udt_data_resource(table_name)
        clean = table_name.to_s.delete_prefix("@")
        clean.start_with?("U_") ? clean : "U_#{clean}"
      end

      # ── Convenience accessors for companion classes ──

      def batch
        BatchBuilder.new(self)
      end

      def attachments
        AttachmentUploader.new(self)
      end

      # ── Session management (explicit) ──

      def logout
        node = LoadBalancer.instance.get_existing_node(session_key)
        return unless node

        LoadBalancer.instance.remove_node(session_key)
        begin
          uri = URI("#{@base_url}Logout")
          node.execute(:post, uri)
        rescue StandardError => e
          log(:warn, "Logout failed: #{e.message}")
        ensure
          node.close
        end
      end

      # Expose session_key for companion classes
      def session_key
        "#{@session_owner_id}|#{@company_db}|#{@username}"
      end

      private

      # ── Request execution with retry (mirrors SlExtensions.ExecuteWithRetryAsync) ──

      def execute_request(method, resource, body: nil)
        attempts = 0

        begin
          attempts += 1
          node = LoadBalancer.instance.get_node(
            session_key: session_key,
            base_url: @base_url,
            company_db: @company_db,
            username: @username,
            password: @password,
            session_owner_id: @session_owner_id,
            use_route_id: @use_route_id,
            session_time: @session_time
          )

          # Serialize requests per consumer (mirrors Node.Semaphore)
          node.synchronize do
            # Validate node is still valid inside lock
            unless node.valid?
              raise SessionExpiredError.new("Session invalidated during wait")
            end

            uri = URI("#{@base_url}#{resource}")
            response = node.execute(method, uri, body: body)

            # Fix #5: Extract .value for GET responses (mirrors .NET SLGet unwrap)
            result = handle_response(response, method)

            # Update PushTime on success only (mirrors .NET behavior)
            node.touch!

            result
          end
        rescue SessionExpiredError
          if attempts <= @retry_count
            log(:warn, "Session expired, re-authenticating (attempt #{attempts}/#{@retry_count})")
            node&.has_been_detached = true
            sleep(@retry_delay_ms / 1000.0) if @retry_delay_ms > 0
            retry
          end
          raise
        rescue ServiceLayerError
          raise
        rescue StandardError => e
          if attempts <= @retry_count
            log(:warn, "Request failed: #{e.message}, retrying (attempt #{attempts}/#{@retry_count})")
            node&.has_been_detached = true
            sleep(@retry_delay_ms / 1000.0) if @retry_delay_ms > 0
            retry
          end
          raise ServiceLayerError.new("SL request failed after #{attempts} attempts: #{e.message}")
        end
      end

      # ── Response handling ──

      # Fix #5: Extract .value wrapper from GET responses
      def handle_response(response, method = :get)
        case response
        when Net::HTTPSuccess, Net::HTTPCreated
          return nil if response.body.nil? || response.body.strip.empty?

          begin
            data = JSON.parse(response.body)
          rescue JSON::ParserError => e
            raise ServiceLayerError.new("Invalid JSON response: #{e.message}", status_code: response.code.to_i)
          end

          # SAP wraps GET collection responses in { "value": [...] }
          if method == :get && data.is_a?(Hash) && data.key?("value")
            return data["value"]
          end

          data
        when Net::HTTPUnauthorized
          raise SessionExpiredError.new("SL session expired", status_code: 401)
        when Net::HTTPNotFound
          error = parse_error(response)
          raise NotFoundError.new(
            error[:message] || "Resource not found",
            status_code: 404, sap_error_code: error[:code]
          )
        else
          error = parse_error(response)
          raise ServiceLayerError.new(
            "SL error: #{error[:message]}",
            status_code: response.code.to_i,
            sap_error_code: error[:code],
            sap_message: error[:message]
          )
        end
      end

      def parse_error(response)
        body = JSON.parse(response.body) rescue {}
        error = body["error"] || {}
        {
          code: error["code"],
          message: error.dig("message", "value") || error["message"] || response.body.to_s[0..200]
        }
      end

      def log(level, message)
        if defined?(Rails) && Rails.respond_to?(:logger) && Rails.logger
          Rails.logger.send(level, "[SL] #{message}")
        else
          $stdout.puts "[SL][#{level.to_s.upcase}] #{message}"
        end
      end
    end

    # ── LoadBalancer (singleton session pool) ──
    # Mirrors .NET LoadBalancer: thread-safe session pooling by consumer key.
    # Fix #2: All reads of @sessions go through @sessions_mutex to prevent race conditions.

    class LoadBalancer
      include Singleton

      def initialize
        @sessions = {}
        @sessions_mutex = Mutex.new
        @creation_locks = {}
        @creation_locks_mutex = Mutex.new
      end

      # Get or create a session Node for the given consumer.
      # Mirrors .NET GetNodeAsync with double-check locking pattern.
      # Fix #2: Fast path reads @sessions under lock to prevent race conditions.
      def get_node(session_key:, base_url:, company_db:, username:, password:,
                   session_owner_id:, use_route_id:, session_time:)
        # FAST PATH: check for valid existing session (under read lock)
        @sessions_mutex.synchronize do
          existing = @sessions[session_key]
          if existing&.valid?
            log(:debug, "Reusing session for #{session_owner_id} (#{existing.session_id[0..8]}...)")
            return existing
          end
        end

        # CREATION PATH: acquire per-sessionKey lock to prevent duplicates
        creation_lock = get_creation_lock(session_key)

        creation_lock.synchronize do
          # Double-check: another thread may have created the session while we waited
          @sessions_mutex.synchronize do
            existing = @sessions[session_key]
            return existing if existing&.valid?
          end

          # Invalidate stale session if present
          stale = @sessions_mutex.synchronize { @sessions[session_key] }
          if stale && !stale.has_been_detached
            stale.has_been_detached = true
            @sessions_mutex.synchronize { @sessions.delete(session_key) }
            logout_node(stale, base_url)
          end

          # Login and create new Node
          node = build_node(
            base_url: base_url,
            company_db: company_db,
            username: username,
            password: password,
            session_owner_id: session_owner_id,
            use_route_id: use_route_id,
            session_time: session_time
          )

          @sessions_mutex.synchronize { @sessions[session_key] = node }

          log(:info, "New session for #{session_owner_id} on #{company_db} (#{node.session_id[0..8]}...)")

          node
        end
      end

      def get_existing_node(session_key)
        @sessions_mutex.synchronize { @sessions[session_key] }
      end

      def remove_node(session_key)
        @sessions_mutex.synchronize { @sessions.delete(session_key) }
      end

      def stats
        @sessions_mutex.synchronize do
          {
            active_sessions: @sessions.count { |_, n| n.valid? },
            total_sessions: @sessions.size,
            sessions: @sessions.map { |k, n|
              {
                key: k,
                valid: n.valid?,
                expired: n.expired?,
                detached: n.has_been_detached,
                session_id: n.session_id[0..8] + "..."
              }
            }
          }
        end
      end

      private

      def get_creation_lock(session_key)
        @creation_locks_mutex.synchronize do
          @creation_locks[session_key] ||= Mutex.new
        end
      end

      # Login to SAP and build a Node
      def build_node(base_url:, company_db:, username:, password:,
                     session_owner_id:, use_route_id:, session_time:)
        uri = URI("#{base_url.chomp('/')}/Login")

        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = (uri.scheme == "https")
        http.verify_mode = OpenSSL::SSL::VERIFY_NONE
        http.open_timeout = 15
        http.read_timeout = 30

        req = Net::HTTP::Post.new(uri.request_uri)
        req["Content-Type"] = "application/json"
        req["Accept"] = "application/json"
        req.body = {
          CompanyDB: company_db,
          UserName: username,
          Password: password
        }.to_json

        response = http.request(req)

        unless response.is_a?(Net::HTTPSuccess)
          error_msg = begin
            body = JSON.parse(response.body)
            err = body["error"] || {}
            err.dig("message", "value") || err["message"] || response.body[0..200]
          rescue StandardError
            response.body.to_s[0..200]
          end
          raise Client::AuthenticationError.new(
            "SL Login failed: #{error_msg}",
            status_code: response.code.to_i
          )
        end

        # Parse login response with error handling
        begin
          data = JSON.parse(response.body)
          session_id = data["SessionId"]
          raise "No SessionId in login response" unless session_id
        rescue JSON::ParserError, RuntimeError => e
          raise Client::AuthenticationError.new(
            "Invalid login response: #{e.message}",
            status_code: 200
          )
        end

        # Extract ROUTEID from Set-Cookie headers (for load-balanced SAP servers)
        route_id = nil
        if use_route_id
          response.get_fields("Set-Cookie")&.each do |cookie|
            if cookie.include?("ROUTEID=")
              route_id = cookie.match(/ROUTEID=([^;]+)/)&.captures&.first
              log(:info, "Captured ROUTEID: #{route_id}") if route_id
            end
          end
        end

        Node.new(
          session_id: session_id,
          route_id: route_id,
          company_db: company_db,
          username: username,
          session_owner_id: session_owner_id,
          base_url: base_url,
          session_time: session_time
        )
      end

      # Logout a stale node (best-effort, don't fail)
      def logout_node(node, base_url)
        uri = URI("#{base_url.chomp('/')}/Logout")
        node.execute(:post, uri)
        node.close
      rescue StandardError => e
        log(:error, "Stale session logout failed for #{node.session_id[0..8]}...: #{e.message}")
      end

      def log(level, message)
        if defined?(Rails) && Rails.respond_to?(:logger) && Rails.logger
          Rails.logger.send(level, "[SL] #{message}")
        else
          $stdout.puts "[SL][#{level.to_s.upcase}] #{message}"
        end
      end
    end
  end
end
