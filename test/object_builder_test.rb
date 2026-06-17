# frozen_string_literal: true

require_relative "test_helper"

class ObjectBuilderTest < Minitest::Test
  OB = Clavisco::ServiceLayer::ObjectBuilder

  # ── Basic build (passthrough) ──

  def test_build_returns_hash_unchanged_when_no_operations
    input = { CardCode: "C001", DocNum: 1 }
    result = OB.new(input).build
    assert_equal "C001", result[:CardCode]
    assert_equal 1, result[:DocNum]
  end

  def test_build_does_not_mutate_original
    input = { CardCode: "C001", Extra: "x" }
    OB.new(input).remove_fields("Extra").build
    assert_equal "x", input[:Extra], "Original hash should not be mutated"
  end

  # ── remove_fields ──

  def test_remove_fields_removes_symbol_keys
    input = { CardCode: "C001", DocEntry: 1, DocNum: 100 }
    result = OB.new(input).remove_fields("DocEntry", "DocNum").build
    assert_equal({ CardCode: "C001" }, result)
  end

  def test_remove_fields_removes_string_keys
    input = { "CardCode" => "C001", "DocEntry" => 1 }
    result = OB.new(input).remove_fields("DocEntry").build
    assert_equal({ "CardCode" => "C001" }, result)
  end

  def test_remove_fields_chainable
    input = { A: 1, B: 2, C: 3 }
    result = OB.new(input).remove_fields("A").remove_fields("C").build
    assert_equal({ B: 2 }, result)
  end

  def test_remove_fields_with_array_argument
    input = { A: 1, B: 2, C: 3 }
    result = OB.new(input).remove_fields(%w[A C]).build
    assert_equal({ B: 2 }, result)
  end

  def test_remove_fields_ignores_nonexistent_keys
    input = { A: 1 }
    result = OB.new(input).remove_fields("Z").build
    assert_equal({ A: 1 }, result)
  end

  def test_remove_fields_applies_to_line_items
    input = {
      CardCode: "C001",
      DocumentLines: [
        { ItemCode: "I001", DocEntry: 5, Quantity: 10 },
        { ItemCode: "I002", DocEntry: 6, Quantity: 20 }
      ]
    }
    result = OB.new(input).remove_fields("DocEntry").build
    assert_equal 2, result[:DocumentLines].length
    result[:DocumentLines].each do |line|
      refute line.key?(:DocEntry), "DocEntry should be removed from lines"
      refute line.key?("DocEntry"), "DocEntry should be removed from lines"
      assert line.key?(:ItemCode), "ItemCode should remain"
    end
  end

  # ── flatten_udfs ──

  def test_flatten_udfs_default_key
    input = {
      CardCode: "C001",
      Udfs: [
        { Name: "U_Custom1", Value: "abc" },
        { Name: "U_Custom2", Value: 42 }
      ]
    }
    result = OB.new(input).flatten_udfs.build
    assert_equal "abc", result["U_Custom1"]
    assert_equal 42, result["U_Custom2"]
    refute result.key?(:Udfs), "Udfs key should be removed"
  end

  def test_flatten_udfs_custom_key
    input = {
      CardCode: "C001",
      MyUdfs: [
        { Name: "U_Field", Value: "val" }
      ]
    }
    result = OB.new(input).flatten_udfs(:MyUdfs).build
    assert_equal "val", result["U_Field"]
    refute result.key?(:MyUdfs)
  end

  def test_flatten_udfs_with_string_hash_keys
    input = {
      "CardCode" => "C001",
      "Udfs" => [
        { "Name" => "U_Status", "Value" => "Active" }
      ]
    }
    result = OB.new(input).flatten_udfs.build
    assert_equal "Active", result["U_Status"]
    refute result.key?("Udfs")
  end

  def test_flatten_udfs_skips_if_key_missing
    input = { CardCode: "C001" }
    result = OB.new(input).flatten_udfs.build
    assert_equal({ CardCode: "C001" }, result)
  end

  def test_flatten_udfs_skips_if_not_array
    input = { CardCode: "C001", Udfs: "not an array" }
    result = OB.new(input).flatten_udfs.build
    # Udfs is deleted but since it's not an array, no UDFs are flattened
    refute result.key?(:Udfs)
    assert_equal "C001", result[:CardCode]
  end

  def test_flatten_udfs_skips_entries_without_name
    input = {
      Udfs: [
        { Name: "U_Good", Value: "yes" },
        { Value: "orphan" }
      ]
    }
    result = OB.new(input).flatten_udfs.build
    assert_equal "yes", result["U_Good"]
    assert_equal 1, result.keys.count { |k| k.to_s.start_with?("U_") }
  end

  def test_flatten_udfs_in_line_items
    input = {
      CardCode: "C001",
      DocumentLines: [
        {
          ItemCode: "I001",
          Udfs: [
            { Name: "U_LineField", Value: "line_val" }
          ]
        }
      ]
    }
    result = OB.new(input).flatten_udfs.build
    line = result[:DocumentLines].first
    assert_equal "line_val", line["U_LineField"]
    refute line.key?(:Udfs)
  end

  # ── flush_if ──

  def test_flush_if_removes_matching_fields
    input = { A: 1, B: nil, C: "", D: 0 }
    result = OB.new(input).flush_if { |_k, v| v.nil? }.build
    refute result.key?(:B)
    assert_equal 1, result[:A]
    assert_equal "", result[:C]
    assert_equal 0, result[:D]
  end

  def test_flush_if_removes_by_key_name
    input = { keep: 1, remove_me: 2, also_keep: 3 }
    result = OB.new(input).flush_if { |k, _v| k.to_s.include?("remove") }.build
    refute result.key?(:remove_me)
    assert_equal 1, result[:keep]
    assert_equal 3, result[:also_keep]
  end

  def test_flush_if_chainable_with_remove_fields
    input = { A: 1, B: nil, C: 3 }
    result = OB.new(input)
      .remove_fields("C")
      .flush_if { |_k, v| v.nil? }
      .build
    assert_equal({ A: 1 }, result)
  end

  def test_flush_if_multiple_conditions
    input = { A: 1, B: nil, C: "", D: 4 }
    result = OB.new(input)
      .flush_if { |_k, v| v.nil? }
      .flush_if { |_k, v| v == "" }
      .build
    assert_equal({ A: 1, D: 4 }, result)
  end

  # ── Combined operations ──

  def test_remove_fields_and_flatten_udfs_together
    input = {
      CardCode: "C001",
      DocEntry: 99,
      Udfs: [
        { Name: "U_Custom", Value: "x" }
      ]
    }
    result = OB.new(input)
      .remove_fields("DocEntry")
      .flatten_udfs
      .build
    assert_equal "C001", result[:CardCode]
    assert_equal "x", result["U_Custom"]
    refute result.key?(:DocEntry)
    refute result.key?(:Udfs)
  end

  # ── Deep dup ──

  def test_nested_hashes_are_deep_copied
    inner = { ItemCode: "I001" }
    input = { Lines: [inner] }
    result = OB.new(input).build
    # Modifying result should not affect original
    result[:Lines].first[:ItemCode] = "CHANGED"
    assert_equal "I001", inner[:ItemCode]
  end

  # ── Line items without UDFs or removed fields ──

  def test_line_items_pass_through_when_no_operations
    input = {
      DocumentLines: [
        { ItemCode: "A", Quantity: 1 },
        { ItemCode: "B", Quantity: 2 }
      ]
    }
    result = OB.new(input).build
    assert_equal 2, result[:DocumentLines].length
    assert_equal "A", result[:DocumentLines][0][:ItemCode]
  end

  # ── Empty input ──

  def test_empty_hash
    result = OB.new({}).build
    assert_equal({}, result)
  end

  def test_empty_hash_with_operations
    result = OB.new({}).remove_fields("X").flatten_udfs.build
    assert_equal({}, result)
  end
end
