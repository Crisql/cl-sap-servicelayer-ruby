# frozen_string_literal: true

require_relative "test_helper"

class AttachmentUploaderTest < Minitest::Test
  include LoadBalancerReset

  def setup
    reset_load_balancer!
  end

  def teardown
    reset_load_balancer!
  end

  def build_client_and_node
    client = Clavisco::ServiceLayer::Client.new(
      base_url: "https://sap.example.com:50000/b1s/v1/",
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

  # Helper: mock Net::HTTP.new for the duration of a block
  def with_mocked_http(mock_http)
    original_new = Net::HTTP.method(:new)
    Net::HTTP.define_singleton_method(:new) do |host, port|
      mock_http
    end
    yield
  ensure
    Net::HTTP.define_singleton_method(:new, original_new)
  end

  # ── upload ──

  def test_upload_sends_multipart_request_and_returns_parsed_json
    client, _stub_node = build_client_and_node

    mock_http = StubHTTP.new(
      response: make_stub_response(code: "201", body: '{"AbsoluteEntry":42}')
    )

    with_mocked_http(mock_http) do
      uploader = Clavisco::ServiceLayer::AttachmentUploader.new(client)
      result = uploader.upload([
        { file_name: "invoice.pdf", content: "PDF_CONTENT_HERE" }
      ])

      assert_equal 42, result["AbsoluteEntry"]
      assert_equal 1, mock_http.requests.length

      req = mock_http.requests.first
      assert_instance_of Net::HTTP::Post, req
      assert_includes req["Content-Type"], "multipart/form-data"
      assert_includes req["Content-Type"], "boundary="
      assert_equal "application/json", req["Accept"]
      assert_includes req["Cookie"], "B1SESSION="
    end
  end

  def test_upload_multipart_body_contains_file_data
    client, _stub_node = build_client_and_node

    captured_body = nil
    mock_http = StubHTTP.new
    mock_http.define_singleton_method(:request) do |req|
      captured_body = req.body
      make_stub_response(code: "201", body: '{"AbsoluteEntry":1}')
    end

    with_mocked_http(mock_http) do
      uploader = Clavisco::ServiceLayer::AttachmentUploader.new(client)
      uploader.upload([
        { file_name: "test.txt", content: "Hello World" }
      ])

      assert_includes captured_body, "test.txt"
      assert_includes captured_body, "Hello World"
      assert_includes captured_body, "Content-Disposition: form-data"
      assert_includes captured_body, "application/octet-stream"
    end
  end

  def test_upload_multiple_files
    client, _stub_node = build_client_and_node

    captured_body = nil
    mock_http = StubHTTP.new
    mock_http.define_singleton_method(:request) do |req|
      captured_body = req.body
      make_stub_response(code: "201", body: '{"AbsoluteEntry":5}')
    end

    with_mocked_http(mock_http) do
      uploader = Clavisco::ServiceLayer::AttachmentUploader.new(client)
      uploader.upload([
        { file_name: "file1.pdf", content: "PDF1" },
        { file_name: "file2.jpg", content: "JPG2" }
      ])

      assert_includes captured_body, "file1.pdf"
      assert_includes captured_body, "file2.jpg"
      assert_includes captured_body, "PDF1"
      assert_includes captured_body, "JPG2"
    end
  end

  def test_upload_failure_raises_service_layer_error
    client, _stub_node = build_client_and_node

    # Build a response that is NOT HTTPSuccess or HTTPCreated
    error_response = make_stub_response(code: "500", body: "Internal Server Error")
    mock_http = StubHTTP.new
    mock_http.define_singleton_method(:request) do |req|
      error_response
    end

    with_mocked_http(mock_http) do
      uploader = Clavisco::ServiceLayer::AttachmentUploader.new(client)
      error = assert_raises(Clavisco::ServiceLayer::Client::ServiceLayerError) do
        uploader.upload([{ file_name: "bad.pdf", content: "X" }])
      end
      assert_includes error.message, "Attachment upload failed"
      assert_equal 500, error.status_code
    end
  end

  def test_upload_touches_node_on_success
    client, stub_node = build_client_and_node

    mock_http = StubHTTP.new(
      response: make_stub_response(code: "201", body: '{"AbsoluteEntry":1}')
    )

    with_mocked_http(mock_http) do
      uploader = Clavisco::ServiceLayer::AttachmentUploader.new(client)
      uploader.upload([{ file_name: "a.txt", content: "data" }])

      assert_equal 1, stub_node.touch_count
    end
  end

  def test_upload_sends_to_attachments2_endpoint
    client, _stub_node = build_client_and_node

    captured_uri = nil
    mock_http = StubHTTP.new
    mock_http.define_singleton_method(:request) do |req|
      captured_uri = req.path
      make_stub_response(code: "201", body: '{"AbsoluteEntry":1}')
    end

    with_mocked_http(mock_http) do
      uploader = Clavisco::ServiceLayer::AttachmentUploader.new(client)
      uploader.upload([{ file_name: "x.pdf", content: "data" }])

      assert_includes captured_uri, "Attachments2"
    end
  end

  # ── AttachmentFile struct ──

  def test_attachment_file_struct
    af = Clavisco::ServiceLayer::AttachmentUploader::AttachmentFile.new(
      file_name: "report.pdf", content: "binary_data"
    )
    assert_equal "report.pdf", af.file_name
    assert_equal "binary_data", af.content
  end
end
