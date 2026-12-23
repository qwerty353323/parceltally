///|
/// BadSchema carries a JSON Pointer, not the offending value.
/// The empty string denotes the document root.
#derive(Eq)
pub(all) enum DecodeFailure {
  InputTooLong
  BadJson
  BadSchema(String)
}

///|
/// Keys in a JSON Pointer escape '~' first, then '/'.
fn field_path(base : String, key : String) -> String {
  base + "/" + key.replace_all(old="~", new="~0").replace_all(old="/", new="~1")
}

///|
/// Reject unknown fields even if decoding to a record would ignore them.
/// A missing revision is allowed through to the domain's MissingRevision.
fn check_keys(
  base : String,
  fields : Map[String, Json],
  required : Array[String],
  optional_revision~ : Bool = false,
) -> String? {
  for name in required {
    if !fields.contains(name) {
      return Some(field_path(base, name))
    }
  }
  for name in fields.keys() {
    if !required.contains(name) && !(optional_revision && name == "revision") {
      return Some(field_path(base, name))
    }
  }
  None
}

///|
/// Reject decimal/exponent tokens before rounding to a Double can hide them.
/// Typed decoding checks the remaining Int32 bounds and value types.
fn plain_integer(value : Json?) -> Bool {
  match value {
    Some(Number(_, repr=Some(raw))) => !raw.contains_any(chars=".eE")
    _ => false
  }
}

///|
fn check_items(value : Json?, base : String) -> String? {
  guard value is Some(Array(rows)) else { return Some(base) }
  for i, row in rows {
    let path = "\{base}/\{i}"
    guard row is Object(fields) else { return Some(path) }
    if check_keys(path, fields, ["line_id", "units"]) is Some(bad) {
      return Some(bad)
    }
    if !plain_integer(fields.get("units")) {
      return Some(path + "/units")
    }
  }
  None
}

///|
fn schema_error(value : Json) -> String? {
  guard value is Object(root) else { return Some("") }
  if check_keys("", root, ["order_id", "expected", "receipts"]) is Some(bad) {
    return Some(bad)
  }
  if check_items(root.get("expected"), "/expected") is Some(bad) {
    return Some(bad)
  }
  check_receipts(root.get("receipts"), "/receipts")
}

///|
fn check_receipts(value : Json?, base : String) -> String? {
  guard value is Some(Array(events)) else { return Some(base) }
  for i, event in events {
    let path = "\{base}/\{i}"
    guard event is Object(fields) else { return Some(path) }
    if check_keys(
        path,
        fields,
        ["id", "order_id", "parcel_id", "complete", "cancelled", "items"],
        optional_revision=true,
      )
      is Some(bad) {
      return Some(bad)
    }
    if fields.contains("revision") && !plain_integer(fields.get("revision")) {
      return Some(path + "/revision")
    }
    if check_items(fields.get("items"), path + "/items") is Some(bad) {
      return Some(bad)
    }
  }
  None
}

///|
fn parse_document(text : String) -> Result[Json, DecodeFailure] {
  if text.length() > 524288 {
    return Err(InputTooLong)
  }
  // A JS caller can pass raw lone surrogates, unlike a strict UTF-8 reader.
  // Reject them before decoding keys or values. JSON escapes are checked by
  // the parser itself. Preserve the input-size error's precedence.
  let mut i = 0
  while i < text.length() {
    if text[i].is_surrogate() {
      if !text[i].is_leading_surrogate() ||
        i + 1 == text.length() ||
        !text[i + 1].is_trailing_surrogate() {
        return Err(BadJson)
      }
      i = i + 2
    } else {
      i = i + 1
    }
  }
  let value = @json.parse(
    text,
    reject_duplicate_keys=true,
    preserve_number_repr=true,
  ) catch {
    _ => return Err(BadJson)
  }
  Ok(value)
}

///|
/// Decode a strict wire batch. Success is NOT a reconciliation result:
/// call @tally.reconcile to validate order, identity and version semantics.
pub fn decode(text : String) -> Result[@tally.Batch, DecodeFailure] {
  let value = match parse_document(text) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  if schema_error(value) is Some(path) {
    return Err(BadSchema(path))
  }
  let batch : @tally.Batch = @json.from_json(value) catch {
    @json.JsonDecodeError((path, _)) => return Err(BadSchema(path.to_string()))
  }
  Ok(batch)
}

///|
/// A separate UTF-8 document can now be validated without concatenating it
/// with the prior batch or losing duplicate keys by parsing it in JavaScript.
/// Quantities and line/parcel identities are still checked by the core.
pub fn decode_receipts(
  text : String,
) -> Result[Array[@tally.Receipt], DecodeFailure] {
  let value = match parse_document(text) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  if check_receipts(Some(value), "") is Some(path) {
    return Err(BadSchema(path))
  }
  let rows : Array[@tally.Receipt] = @json.from_json(value) catch {
    @json.JsonDecodeError((path, _)) => return Err(BadSchema(path.to_string()))
  }
  Ok(rows)
}
