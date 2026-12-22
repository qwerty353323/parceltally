///|
/// This adapter accepts only the documented fields. In particular it cannot
/// silently ignore a foreign flag such as partial=true or an update operation.
/// Numeric tokens must be plain integers before conversion to a Double.
fn plain_integer(value : Json?) -> Bool {
  match value {
    Some(Number(_, repr=Some(raw))) => !raw.contains_any(chars=".eE")
    _ => false
  }
}

///|
fn item_rows(value : Json?) -> Bool {
  guard value is Some(Array(rows)) else { return false }
  for row in rows {
    guard row is Object(fields) else { return false }
    if fields.length() != 2 ||
      !fields.contains("line_id") ||
      !plain_integer(fields.get("units")) {
      return false
    }
  }
  true
}

///|
fn known_shape(value : Json) -> Bool {
  guard value is Object(root) else { return false }
  if root.length() != 3 ||
    !root.contains("order_id") ||
    !item_rows(root.get("expected")) {
    return false
  }
  guard root.get("receipts") is Some(Array(events)) else { return false }
  for event in events {
    guard event is Object(fields) else { return false }
    let has_rev = fields.contains("revision")
    if fields.length() != (if has_rev { 7 } else { 6 }) ||
      !fields.contains("id") ||
      !fields.contains("order_id") ||
      !fields.contains("parcel_id") ||
      !fields.contains("complete") ||
      !fields.contains("cancelled") ||
      !item_rows(fields.get("items")) ||
      (has_rev && !plain_integer(fields.get("revision"))) {
      return false
    }
  }
  true
}

///|
/// A local demo interface. Parse strict JSON, refuse duplicate keys and limit
/// input length. The caller must have mapped only full snapshots into Batch.
#export_name("audit")
pub fn audit(text : String) -> String {
  if text.length() > 524288 {
    return "{\"error\":\"InputTooLong\"}"
  }
  let value = @json.parse(
    text,
    reject_duplicate_keys=true,
    preserve_number_repr=true,
  ) catch {
    _ => return "{\"error\":\"BadJson\"}"
  }
  if !known_shape(value) {
    return "{\"error\":\"BadSchema\"}"
  }
  let batch : @tally.Batch = @json.from_json(value) catch {
    _ => return "{\"error\":\"BadSchema\"}"
  }
  match @tally.reconcile(batch) {
    Ok(report) => @json.to_json(report).stringify()
    Err(problem) => {
      let result : Json = { "error": @json.to_json(problem) }
      result.stringify()
    }
  }
}
