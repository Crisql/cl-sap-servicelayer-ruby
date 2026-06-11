# frozen_string_literal: true

require_relative "service_layer/node"
require_relative "service_layer/odata_filter"
require_relative "service_layer/object_builder"
require_relative "service_layer/batch_builder"
require_relative "service_layer/attachment_uploader"
require_relative "service_layer/client"

module Clavisco
  module ServiceLayer
    VERSION = "1.0.0"
  end
end
