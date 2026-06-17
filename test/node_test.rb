# frozen_string_literal: true

require_relative "test_helper"

class NodeTest < Minitest::Test
  def build_node(overrides = {})
    defaults = {
      session_id: "abc-123-def",
      route_id: nil,
      company_db: "TEST_DB",
      username: "manager",
      session_owner_id: "owner-1",
      base_url: "https://sap.example.com:50000/b1s/v1/",
      session_time: 20
    }
    Clavisco::ServiceLayer::Node.new(**defaults.merge(overrides))
  end

  # ── valid? / expired? ──

  def test_new_node_is_valid
    node = build_node
    assert node.valid?
  end

  def test_new_node_is_not_expired
    node = build_node
    refute node.expired?
  end

  def test_detached_node_is_not_valid
    node = build_node
    node.has_been_detached = true
    refute node.valid?
  end

  def test_expired_node_is_not_valid
    node = build_node(session_time: 0)
    sleep(0.01)
    assert node.expired?
    refute node.valid?
  end

  def test_node_expires_after_session_time
    node = build_node(session_time: 20)
    node.instance_variable_set(:@push_time, Time.now - (21 * 60))
    assert node.expired?
  end

  def test_node_not_expired_within_session_time
    node = build_node(session_time: 60)
    refute node.expired?
  end

  # ── touch! ──

  def test_touch_resets_expiry
    node = build_node(session_time: 20)
    node.instance_variable_set(:@push_time, Time.now - (21 * 60))
    assert node.expired?
    node.touch!
    refute node.expired?
  end

  # ── cookie_header ──

  def test_cookie_header_without_route_id
    node = build_node(session_id: "my-session-123")
    assert_equal "B1SESSION=my-session-123", node.cookie_header
  end

  def test_cookie_header_with_route_id
    node = build_node(session_id: "sess-1", route_id: "route-abc")
    assert_equal "B1SESSION=sess-1; ROUTEID=route-abc", node.cookie_header
  end

  # ── attributes ──

  def test_session_id_readable
    node = build_node(session_id: "xyz-789")
    assert_equal "xyz-789", node.session_id
  end

  def test_route_id_readable
    node = build_node(route_id: "rt-1")
    assert_equal "rt-1", node.route_id
  end

  def test_company_db_readable
    node = build_node(company_db: "MY_DB")
    assert_equal "MY_DB", node.company_db
  end

  def test_username_readable
    node = build_node(username: "admin")
    assert_equal "admin", node.username
  end

  def test_session_owner_id_readable
    node = build_node(session_owner_id: "owner-xyz")
    assert_equal "owner-xyz", node.session_owner_id
  end

  def test_base_url_always_ends_with_slash
    node = build_node(base_url: "https://sap.example.com/b1s/v1")
    assert node.base_url.end_with?("/")
  end

  def test_has_been_detached_defaults_false
    node = build_node
    refute node.has_been_detached
  end

  def test_has_been_detached_settable
    node = build_node
    node.has_been_detached = true
    assert node.has_been_detached
  end

  # ── synchronize ──

  def test_synchronize_yields_block
    node = build_node
    result = node.synchronize { 42 }
    assert_equal 42, result
  end

  # ── execute (with mocked HTTP) ──

  def test_execute_get_sends_request
    stub_response = make_stub_response(code: "200", body: '{"value":[]}')
    stub_http = StubHTTP.new(response: stub_response)

    node = build_node
    node.instance_variable_set(:@http, stub_http)
    stub_http.instance_variable_set(:@started, true)

    uri = URI("https://sap.example.com:50000/b1s/v1/Orders")
    response = node.execute(:get, uri)

    assert_equal "200", response.code
    assert_equal 1, stub_http.requests.length
    req = stub_http.requests.first
    assert_instance_of Net::HTTP::Get, req
    assert_equal "B1SESSION=abc-123-def", req["Cookie"]
    assert_equal "application/json", req["Content-Type"]
  end

  def test_execute_post_includes_body
    stub_response = make_stub_response(code: "201", body: '{"DocEntry":1}')
    stub_http = StubHTTP.new(response: stub_response)

    node = build_node
    node.instance_variable_set(:@http, stub_http)
    stub_http.instance_variable_set(:@started, true)

    uri = URI("https://sap.example.com:50000/b1s/v1/Orders")
    body = { CardCode: "C001" }
    response = node.execute(:post, uri, body: body)

    assert_equal "201", response.code
    req = stub_http.requests.first
    assert_instance_of Net::HTTP::Post, req
    assert_equal body.to_json, req.body
  end

  def test_execute_patch_sends_patch_request
    stub_response = make_stub_response(code: "200", body: "")
    stub_http = StubHTTP.new(response: stub_response)

    node = build_node
    node.instance_variable_set(:@http, stub_http)
    stub_http.instance_variable_set(:@started, true)

    uri = URI("https://sap.example.com:50000/b1s/v1/Orders(1)")
    node.execute(:patch, uri, body: { Comments: "updated" })

    req = stub_http.requests.first
    assert_instance_of Net::HTTP::Patch, req
  end

  def test_execute_delete_sends_delete_request
    stub_response = make_stub_response(code: "204", body: "")
    stub_http = StubHTTP.new(response: stub_response)

    node = build_node
    node.instance_variable_set(:@http, stub_http)
    stub_http.instance_variable_set(:@started, true)

    uri = URI("https://sap.example.com:50000/b1s/v1/Orders(1)")
    node.execute(:delete, uri)

    req = stub_http.requests.first
    assert_instance_of Net::HTTP::Delete, req
  end

  def test_execute_with_string_body
    stub_response = make_stub_response(code: "200", body: "")
    stub_http = StubHTTP.new(response: stub_response)

    node = build_node
    node.instance_variable_set(:@http, stub_http)
    stub_http.instance_variable_set(:@started, true)

    uri = URI("https://sap.example.com:50000/b1s/v1/Orders")
    raw = '{"already":"json"}'
    node.execute(:post, uri, body: raw)

    req = stub_http.requests.first
    assert_equal raw, req.body
  end

  def test_execute_unsupported_method_raises
    stub_http = StubHTTP.new
    stub_http.instance_variable_set(:@started, true)

    node = build_node
    node.instance_variable_set(:@http, stub_http)

    uri = URI("https://sap.example.com:50000/b1s/v1/Orders")

    assert_raises(ArgumentError) do
      node.execute(:put, uri)
    end
  end

  def test_execute_with_route_id_in_cookie
    stub_response = make_stub_response(code: "200", body: "")
    stub_http = StubHTTP.new(response: stub_response)

    node = build_node(session_id: "s1", route_id: "r1")
    node.instance_variable_set(:@http, stub_http)
    stub_http.instance_variable_set(:@started, true)

    uri = URI("https://sap.example.com:50000/b1s/v1/Orders")
    node.execute(:get, uri)

    req = stub_http.requests.first
    assert_equal "B1SESSION=s1; ROUTEID=r1", req["Cookie"]
  end

  # ── close ──

  def test_close_finishes_http_connection
    stub_http = StubHTTP.new
    stub_http.start
    node = build_node
    node.instance_variable_set(:@http, stub_http)

    node.close
    refute stub_http.started?
    assert_nil node.instance_variable_get(:@http)
  end

  def test_close_when_no_connection
    node = build_node
    node.close
    assert_nil node.instance_variable_get(:@http)
  end
end
