# frozen_string_literal: true

require_relative "test_helper"

class ClientUdfTest < Minitest::Test
  def setup
    @client = fake_client
    @posted = nil
    @client.define_singleton_method(:post) do |resource, body:|
      @posted = { resource: resource, body: body }
    end
    @client.define_singleton_method(:posted) { @posted }
  end

  # create_udf is a pure pass-through for table_name — it never guesses or
  # rewrites it, same as create_udt/udt_exists?. The caller (SchemaSyncService)
  # is the one that knows whether the table is a UDT ("@CL_TEST") or a native
  # SAP table ("OCRD") and must pass the exact SAP TableName it wants written.

  def test_create_udf_uses_table_name_as_is_for_udt
    @client.create_udf("@CL_TEST", field_name: "Points", description: "d",
                                    type: "db_Numeric", sub_type: "st_None", mandatory: "tNO")

    assert_equal "@CL_TEST", @client.posted[:body][:TableName]
  end

  def test_create_udf_uses_table_name_as_is_for_native_table
    @client.create_udf("OCRD", field_name: "LoyaltyPoints", description: "d",
                                type: "db_Numeric", sub_type: "st_None", mandatory: "tNO")

    assert_equal "OCRD", @client.posted[:body][:TableName]
  end

  def test_create_udf_does_not_add_or_remove_at_prefix
    @client.create_udf("CL_TEST", field_name: "Points", description: "d",
                                   type: "db_Numeric", sub_type: "st_None", mandatory: "tNO")

    assert_equal "CL_TEST", @client.posted[:body][:TableName],
                 "create_udf must not silently add '@' — the caller is responsible for the exact TableName"
  end
end
