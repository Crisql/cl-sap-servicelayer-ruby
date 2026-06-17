# frozen_string_literal: true

require_relative "test_helper"

class OdataFilterTest < Minitest::Test
  F = Clavisco::ServiceLayer::OdataFilter

  # ── eq ──

  def test_eq_with_string_value
    assert_equal "CardCode eq 'C001'", F.eq("CardCode", "C001")
  end

  def test_eq_with_integer_value
    assert_equal "DocEntry eq 123", F.eq("DocEntry", 123)
  end

  def test_eq_with_float_value
    assert_equal "Amount eq 99.5", F.eq("Amount", 99.5)
  end

  def test_eq_with_boolean_true
    assert_equal "Active eq true", F.eq("Active", true)
  end

  def test_eq_with_boolean_false
    assert_equal "Active eq false", F.eq("Active", false)
  end

  def test_eq_with_nil
    assert_equal "CardCode eq null", F.eq("CardCode", nil)
  end

  # ── ne ──

  def test_ne_with_string
    assert_equal "Status ne 'Closed'", F.ne("Status", "Closed")
  end

  def test_ne_with_integer
    assert_equal "DocNum ne 0", F.ne("DocNum", 0)
  end

  # ── gt / ge / lt / le ──

  def test_gt_with_integer
    assert_equal "Amount gt 100", F.gt("Amount", 100)
  end

  def test_ge_with_float
    assert_equal "Price ge 9.99", F.ge("Price", 9.99)
  end

  def test_lt_with_integer
    assert_equal "Quantity lt 50", F.lt("Quantity", 50)
  end

  def test_le_with_integer
    assert_equal "Stock le 0", F.le("Stock", 0)
  end

  # ── contains / starts_with / ends_with ──

  def test_contains_with_string
    assert_equal "contains(CardName, 'Clavisco')", F.contains("CardName", "Clavisco")
  end

  def test_starts_with_string
    assert_equal "startswith(CardCode, 'C0')", F.starts_with("CardCode", "C0")
  end

  def test_ends_with_string
    assert_equal "endswith(Email, '@clavisco.com')", F.ends_with("Email", "@clavisco.com")
  end

  # ── String escaping (single quotes) ──

  def test_eq_escapes_single_quotes_in_strings
    assert_equal "Name eq 'O''Brien'", F.eq("Name", "O'Brien")
  end

  def test_contains_escapes_single_quotes
    assert_equal "contains(Name, 'it''s')", F.contains("Name", "it's")
  end

  def test_multiple_single_quotes_escaped
    assert_equal "Name eq 'a''b''c'", F.eq("Name", "a'b'c")
  end

  # ── and / or ──

  def test_and_two_conditions
    result = F.and(
      F.eq("CardType", "C"),
      F.eq("Active", true)
    )
    assert_equal "CardType eq 'C' and Active eq true", result
  end

  def test_and_three_conditions
    result = F.and(
      F.eq("A", 1),
      F.eq("B", 2),
      F.eq("C", 3)
    )
    assert_equal "A eq 1 and B eq 2 and C eq 3", result
  end

  def test_and_skips_nil_conditions
    result = F.and(
      F.eq("A", 1),
      nil,
      F.eq("B", 2)
    )
    assert_equal "A eq 1 and B eq 2", result
  end

  def test_or_two_conditions
    result = F.or(
      F.eq("Status", "Open"),
      F.eq("Status", "Draft")
    )
    assert_equal "Status eq 'Open' or Status eq 'Draft'", result
  end

  def test_or_skips_nil_conditions
    result = F.or(nil, F.eq("X", 1))
    assert_equal "X eq 1", result
  end

  # ── group ──

  def test_group_wraps_in_parens
    inner = F.or(F.eq("A", 1), F.eq("B", 2))
    assert_equal "(A eq 1 or B eq 2)", F.group(inner)
  end

  def test_group_nested_in_and
    grouped = F.group(F.or(F.eq("Status", "Open"), F.eq("Status", "Draft")))
    result = F.and(F.eq("CardType", "C"), grouped)
    assert_equal "CardType eq 'C' and (Status eq 'Open' or Status eq 'Draft')", result
  end

  # ── Date / Time formatting ──

  def test_eq_with_date
    d = Date.new(2025, 6, 15)
    assert_equal "DocDate eq '2025-06-15'", F.eq("DocDate", d)
  end

  def test_eq_with_time
    t = Time.new(2025, 6, 15, 14, 30, 0)
    assert_equal "UpdateTime eq '2025-06-15T14:30:00'", F.eq("UpdateTime", t)
  end

  def test_eq_with_datetime
    dt = DateTime.new(2025, 6, 15, 14, 30, 0)
    assert_equal "CreateDate eq '2025-06-15T14:30:00'", F.eq("CreateDate", dt)
  end

  # ── Fallback: unknown types use to_s with quoting ──

  def test_eq_with_symbol_uses_to_s_with_quotes
    assert_equal "Field eq 'my_symbol'", F.eq("Field", :my_symbol)
  end

  # ── Edge cases ──

  def test_and_with_single_condition
    assert_equal "A eq 1", F.and(F.eq("A", 1))
  end

  def test_or_with_single_condition
    assert_equal "A eq 1", F.or(F.eq("A", 1))
  end

  def test_and_with_no_conditions
    assert_equal "", F.and
  end

  def test_or_with_no_conditions
    assert_equal "", F.or
  end

  def test_eq_with_empty_string
    assert_equal "Field eq ''", F.eq("Field", "")
  end

  def test_eq_with_zero
    assert_equal "Amount eq 0", F.eq("Amount", 0)
  end

  def test_eq_with_negative_number
    assert_equal "Balance eq -100", F.eq("Balance", -100)
  end
end
