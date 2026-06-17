# frozen_string_literal: true

require_relative "test_helper"

class ClientTest < Minitest::Test
  include LoadBalancerReset

  SLC = Clavisco::ServiceLayer::Client

  def setup
    reset_load_balancer!
    # Ensure get_node is never overridden from a previous test
    restore_get_node!
  end

  def teardown
    restore_get_node!
    reset_load_balancer!
  end

  # Save the original get_node method once at class load time
  ORIGINAL_GET_NODE = Clavisco::ServiceLayer::LoadBalancer.instance.method(:get_node)

  def restore_get_node!
    lb = Clavisco::ServiceLayer::LoadBalancer.instance
    original = ORIGINAL_GET_NODE
    lb.define_singleton_method(:get_node) do |**kwargs|
      original.call(**kwargs)
    end
  end

  def default_args
    {
      base_url: "https://sap.example.com:50000/b1s/v1",
      company_db: "TEST_DB",
      username: "manager",
      password: "secret123",
      session_owner_id: "owner-1"
    }
  end

  def build_client(overrides = {})
    SLC.new(**default_args.merge(overrides))
  end

  # Install a stub node whose execute always returns the given response.
  def install_node(client, response:)
    stub_node = StubNode.new
    stub_node.define_singleton_method(:execute) { |m, u, body: nil| response }
    Clavisco::ServiceLayer::LoadBalancer.instance
      .instance_variable_get(:@sessions)[client.session_key] = stub_node
    stub_node
  end

  # Install a stub node that captures execute arguments.
  def install_capturing_node(client, response:)
    stub_node = StubNode.new
    captured = { method: nil, uri: nil, body: nil }
    stub_node.define_singleton_method(:execute) do |m, u, body: nil|
      captured[:method] = m
      captured[:uri] = u
      captured[:body] = body
      response
    end
    Clavisco::ServiceLayer::LoadBalancer.instance
      .instance_variable_get(:@sessions)[client.session_key] = stub_node
    [stub_node, captured]
  end

  # ── Constructor validation ──

  def test_requires_base_url
    assert_raises(ArgumentError) { SLC.new(**default_args.merge(base_url: "")) }
  end

  def test_requires_company_db
    assert_raises(ArgumentError) { SLC.new(**default_args.merge(company_db: "")) }
  end

  def test_requires_username
    assert_raises(ArgumentError) { SLC.new(**default_args.merge(username: "")) }
  end

  def test_requires_password
    assert_raises(ArgumentError) { SLC.new(**default_args.merge(password: "")) }
  end

  def test_requires_session_owner_id
    assert_raises(ArgumentError) { SLC.new(**default_args.merge(session_owner_id: "")) }
  end

  def test_requires_valid_uri
    assert_raises(ArgumentError) { SLC.new(**default_args.merge(base_url: "not a valid uri %%")) }
  end

  def test_nil_params_raise
    assert_raises(ArgumentError) { SLC.new(**default_args.merge(base_url: nil)) }
  end

  def test_whitespace_params_raise
    assert_raises(ArgumentError) { SLC.new(**default_args.merge(company_db: "   ")) }
  end

  def test_base_url_gets_trailing_slash
    client = build_client(base_url: "https://sap.example.com/b1s/v1")
    assert_equal "https://sap.example.com/b1s/v1/", client.base_url
  end

  def test_base_url_no_double_slash
    client = build_client(base_url: "https://sap.example.com/b1s/v1/")
    assert_equal "https://sap.example.com/b1s/v1/", client.base_url
  end

  def test_session_key_format
    client = build_client
    assert_equal "owner-1|TEST_DB|manager", client.session_key
  end

  def test_default_session_time
    client = build_client
    assert_equal 20, client.instance_variable_get(:@session_time)
  end

  def test_custom_session_time
    client = build_client(session_time: 30)
    assert_equal 30, client.instance_variable_get(:@session_time)
  end

  def test_default_retry_count
    client = build_client
    assert_equal 1, client.instance_variable_get(:@retry_count)
  end

  def test_custom_retry_count
    client = build_client(retry_count: 3)
    assert_equal 3, client.instance_variable_get(:@retry_count)
  end

  # ── CRUD operations ──

  def test_get_returns_unwrapped_value_array
    client = build_client
    response = make_stub_response(code: "200", body: '{"value":[{"DocEntry":1}]}')
    install_node(client, response: response)

    result = client.get("Orders")
    assert_instance_of Array, result
    assert_equal 1, result.first["DocEntry"]
  end

  def test_get_with_params_appends_query_string
    client = build_client
    response = make_stub_response(code: "200", body: '{"value":[]}')
    _, captured = install_capturing_node(client, response: response)

    client.get("Orders", params: { "$top" => 5, "$skip" => 10 })
    uri_str = captured[:uri].to_s
    # URI.encode_www_form encodes $ as %24
    assert_match(/top=5/, uri_str)
    assert_match(/skip=10/, uri_str)
  end

  def test_get_returns_hash_when_no_value_key
    client = build_client
    response = make_stub_response(code: "200", body: '{"DocEntry":1,"CardCode":"C001"}')
    install_node(client, response: response)

    result = client.get("Orders(1)")
    assert_instance_of Hash, result
    assert_equal 1, result["DocEntry"]
  end

  def test_get_unwraps_value_key_from_collection
    client = build_client
    response = make_stub_response(code: "200", body: '{"value":[{"A":1},{"A":2}]}')
    install_node(client, response: response)

    result = client.get("Items")
    assert_instance_of Array, result
    assert_equal 2, result.length
  end

  def test_post_sends_body_and_returns_parsed_json
    client = build_client
    response = make_stub_response(code: "201", body: '{"DocEntry":99}')
    _, captured = install_capturing_node(client, response: response)

    result = client.post("Orders", body: { CardCode: "C001" })
    assert_equal :post, captured[:method]
    assert_equal({ CardCode: "C001" }, captured[:body])
    assert_equal 99, result["DocEntry"]
  end

  def test_patch_sends_patch_method
    client = build_client
    response = make_stub_response(code: "204", body: "")
    _, captured = install_capturing_node(client, response: response)

    client.patch("Orders(1)", body: { Comments: "updated" })
    assert_equal :patch, captured[:method]
  end

  def test_delete_sends_delete_method
    client = build_client
    response = make_stub_response(code: "204", body: "")
    _, captured = install_capturing_node(client, response: response)

    client.delete("Orders(1)")
    assert_equal :delete, captured[:method]
  end

  # ── Response handling ──

  def test_empty_body_response_returns_nil
    client = build_client
    response = make_stub_response(code: "204", body: "")
    install_node(client, response: response)

    result = client.delete("Orders(1)")
    assert_nil result
  end

  def test_nil_body_response_returns_nil
    client = build_client
    response = make_stub_response(code: "200")
    response.define_singleton_method(:body) { nil }
    install_node(client, response: response)

    result = client.get("Orders")
    assert_nil result
  end

  # ── Error handling ──

  def test_401_raises_session_expired_error
    client = build_client(retry_count: 0)
    response = make_stub_response(code: "401", body: '{"error":{"message":{"value":"Session expired"}}}')
    install_node(client, response: response)

    error = assert_raises(SLC::SessionExpiredError) { client.get("Orders") }
    assert_equal 401, error.status_code
  end

  def test_404_raises_not_found_error
    client = build_client(retry_count: 0)
    response = make_stub_response(
      code: "404",
      body: '{"error":{"code":"-1","message":{"value":"Resource not found"}}}'
    )
    install_node(client, response: response)

    error = assert_raises(SLC::NotFoundError) { client.get("Orders(999)") }
    assert_equal 404, error.status_code
    assert_equal "-1", error.sap_error_code
  end

  def test_500_raises_service_layer_error
    client = build_client(retry_count: 0)
    response = make_stub_response(
      code: "500",
      body: '{"error":{"code":"-5001","message":{"value":"Internal error"}}}'
    )
    install_node(client, response: response)

    error = assert_raises(SLC::ServiceLayerError) { client.get("Orders") }
    assert_equal 500, error.status_code
    assert_equal "-5001", error.sap_error_code
    assert_equal "Internal error", error.sap_message
  end

  def test_invalid_json_response_raises_error
    client = build_client(retry_count: 0)
    response = make_stub_response(code: "200", body: "not json at all")
    install_node(client, response: response)

    assert_raises(SLC::ServiceLayerError) { client.get("Orders") }
  end

  # ── Retry logic ──

  def test_session_expired_triggers_retry_with_fresh_node
    client = build_client(retry_count: 1, retry_delay_ms: 0)

    # First node returns 401
    first_node = StubNode.new(session_id: "first-node")
    first_node.define_singleton_method(:execute) do |m, u, body: nil|
      make_stub_response(code: "401", body: '{}')
    end

    # Second node (fresh) returns success
    second_node = StubNode.new(session_id: "second-node")
    second_node.define_singleton_method(:execute) do |m, u, body: nil|
      make_stub_response(code: "200", body: '{"value":[{"ok":true}]}')
    end

    lb = Clavisco::ServiceLayer::LoadBalancer.instance
    lb.define_singleton_method(:get_node) do |**kwargs|
      if first_node.has_been_detached
        second_node
      else
        first_node
      end
    end

    result = client.get("Orders")
    assert_instance_of Array, result
    assert first_node.has_been_detached, "First node should be marked detached"
  end

  def test_retry_exhaustion_raises_session_expired
    client = build_client(retry_count: 1, retry_delay_ms: 0)
    always_401_node = StubNode.new
    always_401_node.define_singleton_method(:execute) do |m, u, body: nil|
      make_stub_response(code: "401", body: '{}')
    end

    lb = Clavisco::ServiceLayer::LoadBalancer.instance
    lb.define_singleton_method(:get_node) { |**kwargs| always_401_node }

    assert_raises(SLC::SessionExpiredError) { client.get("Orders") }
  end

  def test_standard_error_triggers_retry
    client = build_client(retry_count: 1, retry_delay_ms: 0)
    call_count = 0

    first_node = StubNode.new(session_id: "fail-node")
    first_node.define_singleton_method(:execute) do |m, u, body: nil|
      call_count += 1
      raise Errno::ECONNREFUSED, "Connection refused" if call_count <= 1
      make_stub_response(code: "200", body: '{"value":[]}')
    end

    fresh_node = StubNode.new(session_id: "fresh-node")
    fresh_node.define_singleton_method(:execute) do |m, u, body: nil|
      make_stub_response(code: "200", body: '{"value":[]}')
    end

    lb = Clavisco::ServiceLayer::LoadBalancer.instance
    lb.define_singleton_method(:get_node) do |**kwargs|
      first_node.has_been_detached ? fresh_node : first_node
    end

    result = client.get("Orders")
    assert_instance_of Array, result
  end

  # ── touch! on success ──

  def test_touch_called_on_successful_request
    client = build_client
    response = make_stub_response(code: "200", body: '{"value":[]}')
    stub_node = install_node(client, response: response)

    client.get("Orders")
    assert_equal 1, stub_node.touch_count
  end

  # ── UDT helpers ──

  def test_udt_exists_returns_true_on_success
    client = build_client
    response = make_stub_response(code: "200", body: '{"TableName":"MY_TABLE"}')
    install_node(client, response: response)

    assert client.udt_exists?("MY_TABLE")
  end

  def test_udt_exists_returns_false_on_404
    client = build_client
    response = make_stub_response(
      code: "404",
      body: '{"error":{"code":"-1","message":{"value":"Not found"}}}'
    )
    install_node(client, response: response)

    refute client.udt_exists?("MISSING_TABLE")
  end

  def test_create_udt_sends_post_to_user_tables
    client = build_client
    response = make_stub_response(code: "201", body: '{"TableName":"MY_TABLE"}')
    _, captured = install_capturing_node(client, response: response)

    client.create_udt("MY_TABLE", "My Description")
    assert_equal :post, captured[:method]
    assert_includes captured[:uri].to_s, "UserTablesMD"
  end

  def test_create_udf_adds_at_prefix_when_missing
    client = build_client
    response = make_stub_response(code: "201", body: '{}')
    _, captured = install_capturing_node(client, response: response)

    client.create_udf("MY_TABLE", field_name: "STATUS", description: "Status field",
                       type: "db_Alpha", sub_type: "st_None", mandatory: "tNO")
    assert_equal "@MY_TABLE", captured[:body][:TableName]
  end

  def test_create_udf_keeps_existing_at_prefix
    client = build_client
    response = make_stub_response(code: "201", body: '{}')
    _, captured = install_capturing_node(client, response: response)

    client.create_udf("@MY_TABLE", field_name: "F", description: "D",
                       type: "t", sub_type: "s", mandatory: "m")
    assert_equal "@MY_TABLE", captured[:body][:TableName]
  end

  def test_create_udf_includes_size_when_provided
    client = build_client
    response = make_stub_response(code: "201", body: '{}')
    _, captured = install_capturing_node(client, response: response)

    client.create_udf("T", field_name: "F", description: "D",
                       type: "t", sub_type: "s", mandatory: "m", size: 100)
    assert_equal 100, captured[:body][:Size]
  end

  def test_create_udf_excludes_size_when_nil
    client = build_client
    response = make_stub_response(code: "201", body: '{}')
    _, captured = install_capturing_node(client, response: response)

    client.create_udf("T", field_name: "F", description: "D",
                       type: "t", sub_type: "s", mandatory: "m")
    refute captured[:body].key?(:Size)
  end

  # ── query_udt ──

  def test_query_udt_builds_u_prefixed_resource
    client = build_client
    response = make_stub_response(code: "200", body: '{"value":[]}')
    _, captured = install_capturing_node(client, response: response)

    client.query_udt("CL_EMA_LOG")
    assert_includes captured[:uri].to_s, "U_CL_EMA_LOG"
  end

  def test_query_udt_passes_odata_params
    client = build_client
    response = make_stub_response(code: "200", body: '{"value":[]}')
    _, captured = install_capturing_node(client, response: response)

    client.query_udt("MY_TABLE", filter: "U_Status eq 'Active'", top: 10)
    uri_str = captured[:uri].to_s
    # $filter and $top are URL-encoded by URI.encode_www_form as %24filter, %24top
    assert_match(/filter/, uri_str)
    assert_match(/top=10/, uri_str)
  end

  # ── udt_data_resource ──

  def test_udt_data_resource_plain_name
    client = build_client
    assert_equal "U_CL_EMA_LOG", client.udt_data_resource("CL_EMA_LOG")
  end

  def test_udt_data_resource_with_at_prefix
    client = build_client
    assert_equal "U_CL_EMA_LOG", client.udt_data_resource("@CL_EMA_LOG")
  end

  def test_udt_data_resource_already_u_prefix
    client = build_client
    assert_equal "U_CL_EMA_LOG", client.udt_data_resource("U_CL_EMA_LOG")
  end

  # ── insert_udt_row ──

  def test_insert_udt_row_adds_u_prefix_to_user_fields
    client = build_client
    response = make_stub_response(code: "201", body: '{}')
    _, captured = install_capturing_node(client, response: response)

    client.insert_udt_row("MY_TABLE", { "Code" => "001", "Status" => "Active" })
    assert_equal "001", captured[:body]["Code"]
    assert_equal "Active", captured[:body]["U_Status"]
  end

  def test_insert_udt_row_preserves_system_fields
    client = build_client
    response = make_stub_response(code: "201", body: '{}')
    _, captured = install_capturing_node(client, response: response)

    client.insert_udt_row("MY_TABLE", { "Code" => "X", "Name" => "Y", "DocEntry" => 1 })
    assert_equal "X", captured[:body]["Code"]
    assert_equal "Y", captured[:body]["Name"]
    assert_equal 1, captured[:body]["DocEntry"]
  end

  def test_insert_udt_row_does_not_double_u_prefix
    client = build_client
    response = make_stub_response(code: "201", body: '{}')
    _, captured = install_capturing_node(client, response: response)

    client.insert_udt_row("T", { "U_Already" => "prefixed" })
    assert_equal "prefixed", captured[:body]["U_Already"]
    refute captured[:body].key?("U_U_Already")
  end

  def test_insert_udt_row_generates_code_if_missing
    client = build_client
    response = make_stub_response(code: "201", body: '{}')
    _, captured = install_capturing_node(client, response: response)

    client.insert_udt_row("T", { "Status" => "New" })
    assert captured[:body].key?("Code"), "Should auto-generate Code"
    assert captured[:body].key?("Name"), "Should auto-generate Name"
    assert_equal captured[:body]["Code"], captured[:body]["Name"]
    assert captured[:body]["Code"].length <= 20
  end

  # ── Convenience accessors ──

  def test_batch_returns_batch_builder
    client = build_client
    assert_instance_of Clavisco::ServiceLayer::BatchBuilder, client.batch
  end

  def test_attachments_returns_attachment_uploader
    client = build_client
    assert_instance_of Clavisco::ServiceLayer::AttachmentUploader, client.attachments
  end

  # ── logout ──

  def test_logout_removes_node_from_load_balancer
    client = build_client
    stub_node = StubNode.new

    lb = Clavisco::ServiceLayer::LoadBalancer.instance
    lb.instance_variable_get(:@sessions)[client.session_key] = stub_node

    client.logout

    assert_nil lb.get_existing_node(client.session_key)
  end

  def test_logout_when_no_session_is_noop
    client = build_client
    client.logout
  end

  # ── Error class attributes ──

  def test_service_layer_error_attributes
    error = SLC::ServiceLayerError.new("msg", status_code: 500, sap_error_code: "-1", sap_message: "SAP error")
    assert_equal 500, error.status_code
    assert_equal "-1", error.sap_error_code
    assert_equal "SAP error", error.sap_message
    assert_equal "msg", error.message
  end

  def test_authentication_error_is_service_layer_error
    error = SLC::AuthenticationError.new("auth failed")
    assert_kind_of SLC::ServiceLayerError, error
  end

  def test_not_found_error_is_service_layer_error
    error = SLC::NotFoundError.new("not found")
    assert_kind_of SLC::ServiceLayerError, error
  end

  def test_session_expired_error_is_service_layer_error
    error = SLC::SessionExpiredError.new("expired")
    assert_kind_of SLC::ServiceLayerError, error
  end
end
