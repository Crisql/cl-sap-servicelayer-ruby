# frozen_string_literal: true

$LOAD_PATH.unshift(File.expand_path("../lib", __dir__))

require "minitest/autorun"
require "clavisco/service_layer/client"

# Builds a Client instance without running the real initialize (no network,
# no session pooling) so pure request-building logic (like create_udf's "@"
# prefixing) can be tested by stubbing `post`/`get`/`patch`.
def fake_client
  Clavisco::ServiceLayer::Client.allocate
end
