# frozen_string_literal: true

require "minitest/autorun"
require "json"
require "ostruct"
require "securerandom"
require "date"
require "time"

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)

# Load the service_layer modules individually so we can stub Net::HTTP etc.
require "clavisco/service_layer/odata_filter"
require "clavisco/service_layer/object_builder"
require "clavisco/service_layer/node"
require "clavisco/service_layer/batch_builder"
require "clavisco/service_layer/attachment_uploader"
require "clavisco/service_layer/client"

# ── Stub: Net::HTTP response objects ──
# We need real subclasses so that `case/when Net::HTTPSuccess` works
# (Ruby's Module#=== checks kind_of?, not is_a?).

module StubResponseMixin
  attr_accessor :body
  attr_writer :code

  def initialize_stub(code:, body:, headers:)
    @code = code.to_s
    @body = body
    @stub_headers = headers
  end

  def code
    @code
  end

  def get_fields(name)
    @stub_headers[name]
  end

  def [](name)
    @stub_headers[name]
  end
end

# Concrete stub classes inheriting from actual Net::HTTP response types
class StubHTTPSuccess < Net::HTTPSuccess
  include StubResponseMixin

  def initialize(body: "{}", headers: {})
    @code = "200"
    @body = body
    @stub_headers = headers
  end

  # Prevent Net::HTTPResponse from reading the socket
  def read_body; @body; end
end

class StubHTTPCreated < Net::HTTPCreated
  include StubResponseMixin

  def initialize(body: "{}", headers: {})
    @code = "201"
    @body = body
    @stub_headers = headers
  end

  def read_body; @body; end
end

class StubHTTPNoContent < Net::HTTPNoContent
  include StubResponseMixin

  def initialize(body: "", headers: {})
    @code = "204"
    @body = body
    @stub_headers = headers
  end

  def read_body; @body; end
end

class StubHTTPUnauthorized < Net::HTTPUnauthorized
  include StubResponseMixin

  def initialize(body: "{}", headers: {})
    @code = "401"
    @body = body
    @stub_headers = headers
  end

  def read_body; @body; end
end

class StubHTTPNotFound < Net::HTTPNotFound
  include StubResponseMixin

  def initialize(body: "{}", headers: {})
    @code = "404"
    @body = body
    @stub_headers = headers
  end

  def read_body; @body; end
end

class StubHTTPServerError < Net::HTTPInternalServerError
  include StubResponseMixin

  def initialize(body: "{}", headers: {})
    @code = "500"
    @body = body
    @stub_headers = headers
  end

  def read_body; @body; end
end

# Factory to build the right stub class by status code
def make_stub_response(code: "200", body: "{}", headers: {})
  case code.to_i
  when 200
    StubHTTPSuccess.new(body: body, headers: headers)
  when 201
    StubHTTPCreated.new(body: body, headers: headers)
  when 204
    StubHTTPNoContent.new(body: body, headers: headers)
  when 401
    StubHTTPUnauthorized.new(body: body, headers: headers)
  when 404
    StubHTTPNotFound.new(body: body, headers: headers)
  when 500
    StubHTTPServerError.new(body: body, headers: headers)
  else
    StubHTTPServerError.new(body: body, headers: headers).tap { |r| r.code = code.to_s }
  end
end

# ── Stub: Net::HTTP connection ──

class StubHTTP
  attr_accessor :use_ssl, :verify_mode, :open_timeout, :read_timeout, :keep_alive_timeout
  attr_reader :requests, :started

  def initialize(response: nil)
    @response = response || make_stub_response
    @requests = []
    @started = false
  end

  def start
    @started = true
    self
  end

  def started?
    @started
  end

  def finish
    @started = false
  end

  def request(req)
    @requests << req
    @response
  end
end

# ── Stub: Node for Client tests ──

class StubNode
  attr_accessor :has_been_detached, :session_id, :route_id
  attr_reader :execute_calls, :touch_count, :closed

  def initialize(session_id: "stub-session-id", valid: true, expired: false)
    @session_id = session_id
    @route_id = nil
    @has_been_detached = false
    @valid = valid
    @expired = expired
    @execute_calls = []
    @touch_count = 0
    @closed = false
    @semaphore = Mutex.new
  end

  def valid?
    !@has_been_detached && !@expired
  end

  def expired?
    @expired
  end

  def touch!
    @touch_count += 1
  end

  def cookie_header
    cookies = ["B1SESSION=#{@session_id}"]
    cookies << "ROUTEID=#{@route_id}" if @route_id
    cookies.join("; ")
  end

  def synchronize(&block)
    @semaphore.synchronize(&block)
  end

  def execute(method, uri, body: nil)
    @execute_calls << { method: method, uri: uri, body: body }
    make_stub_response(code: "200", body: '{"SessionId":"test"}')
  end

  def close
    @closed = true
  end
end

# ── Helper: Reset LoadBalancer singleton between tests ──

module LoadBalancerReset
  def reset_load_balancer!
    lb = Clavisco::ServiceLayer::LoadBalancer.instance
    lb.instance_variable_set(:@sessions, {})
    lb.instance_variable_set(:@creation_locks, {})
  end
end
