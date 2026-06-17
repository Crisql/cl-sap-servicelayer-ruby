# frozen_string_literal: true

require_relative "test_helper"

class BatchBuilderTest < Minitest::Test
  include LoadBalancerReset

  def setup
    reset_load_balancer!
  end

  def teardown
    reset_load_balancer!
  end

  def build_client_with_stub
    client = Clavisco::ServiceLayer::Client.new(
      base_url: "https://sap.example.com:50000/b1s/v1",
      company_db: "TEST_DB",
      username: "manager",
      password: "secret",
      session_owner_id: "owner-1"
    )

    stub_node = StubNode.new
    Clavisco::ServiceLayer::LoadBalancer.instance
      .instance_variable_get(:@sessions)[client.session_key] = stub_node

    [client, stub_node]
  end

  # ── add ──

  def test_add_returns_self_for_chaining
    client, _ = build_client_with_stub
    batch = Clavisco::ServiceLayer::BatchBuilder.new(client)
    result = batch.add(:post, "Orders", body: { CardCode: "C001" })
    assert_same batch, result
  end

  def test_size_tracks_requests
    client, _ = build_client_with_stub
    batch = Clavisco::ServiceLayer::BatchBuilder.new(client)
    assert_equal 0, batch.size

    batch.add(:post, "Orders", body: { CardCode: "C001" })
    assert_equal 1, batch.size

    batch.add(:patch, "Orders(1)", body: { Comments: "test" })
    assert_equal 2, batch.size
  end

  # ── execute ──

  def test_execute_empty_batch_returns_empty_array
    client, _ = build_client_with_stub
    batch = Clavisco::ServiceLayer::BatchBuilder.new(client)
    result = batch.execute
    assert_equal [], result
  end

  def test_execute_sends_post_to_batch_endpoint
    client, stub_node = build_client_with_stub

    captured = {}
    response = make_stub_response(code: "201", body: '{"responses":[]}')
    stub_node.define_singleton_method(:execute) do |m, u, body: nil|
      captured[:method] = m
      captured[:uri] = u
      captured[:body] = body
      response
    end

    batch = Clavisco::ServiceLayer::BatchBuilder.new(client)
    batch.add(:post, "Orders", body: { CardCode: "C001" })
    batch.execute

    assert_includes captured[:uri].to_s, "$batch"
  end

  def test_execute_builds_multipart_body_with_methods_and_resources
    client, stub_node = build_client_with_stub

    captured_body = nil
    response = make_stub_response(code: "201", body: '{}')
    stub_node.define_singleton_method(:execute) do |m, u, body: nil|
      captured_body = body
      response
    end

    batch = Clavisco::ServiceLayer::BatchBuilder.new(client)
    batch.add(:post, "Orders", body: { CardCode: "C001" })
    batch.add(:patch, "Orders(1)", body: { Comments: "Updated" })
    batch.execute

    body_str = captured_body.is_a?(String) ? captured_body : captured_body.to_json
    assert_includes body_str, "POST /b1s/v1/Orders"
    assert_includes body_str, "PATCH /b1s/v1/Orders(1)"
    assert_includes body_str, "CardCode"
    assert_includes body_str, "Comments"
  end

  def test_batch_body_has_correct_mime_structure
    client, stub_node = build_client_with_stub

    captured_body = nil
    response = make_stub_response(code: "201", body: '{}')
    stub_node.define_singleton_method(:execute) do |m, u, body: nil|
      captured_body = body
      response
    end

    batch = Clavisco::ServiceLayer::BatchBuilder.new(client)
    batch.add(:post, "Items", body: { ItemCode: "I001" })
    batch.execute

    body_str = captured_body.is_a?(String) ? captured_body : captured_body.to_json
    assert_includes body_str, "Content-Type: multipart/mixed"
    assert_includes body_str, "Content-Type: application/http"
    assert_includes body_str, "Content-Transfer-Encoding: binary"
    assert_includes body_str, "Content-ID: 1"
  end

  def test_batch_request_without_body
    client, stub_node = build_client_with_stub

    captured_body = nil
    response = make_stub_response(code: "201", body: '{}')
    stub_node.define_singleton_method(:execute) do |m, u, body: nil|
      captured_body = body
      response
    end

    batch = Clavisco::ServiceLayer::BatchBuilder.new(client)
    batch.add(:delete, "Orders(1)")
    batch.execute

    body_str = captured_body.is_a?(String) ? captured_body : captured_body.to_json
    assert_includes body_str, "DELETE /b1s/v1/Orders(1)"
  end

  def test_batch_multiple_content_ids
    client, stub_node = build_client_with_stub

    captured_body = nil
    response = make_stub_response(code: "201", body: '{}')
    stub_node.define_singleton_method(:execute) do |m, u, body: nil|
      captured_body = body
      response
    end

    batch = Clavisco::ServiceLayer::BatchBuilder.new(client)
    batch.add(:post, "A", body: {})
    batch.add(:post, "B", body: {})
    batch.add(:post, "C", body: {})
    batch.execute

    body_str = captured_body.is_a?(String) ? captured_body : captured_body.to_json
    assert_includes body_str, "Content-ID: 1"
    assert_includes body_str, "Content-ID: 2"
    assert_includes body_str, "Content-ID: 3"
  end

  # ── BatchRequest struct ──

  def test_batch_request_struct
    br = Clavisco::ServiceLayer::BatchBuilder::BatchRequest.new(
      method: :post, resource: "Orders", body: { CardCode: "C001" }
    )
    assert_equal :post, br.method
    assert_equal "Orders", br.resource
    assert_equal({ CardCode: "C001" }, br.body)
  end
end
