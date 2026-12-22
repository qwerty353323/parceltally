///|
fn prior_batch() -> String {
  (
    #|{"order_id":"D","expected":[{"line_id":"L","units":2}],"receipts":[{"id":"r","order_id":"D","parcel_id":"P","revision":3,"complete":true,"cancelled":false,"items":[{"line_id":"L","units":1}]}]}
  )
}

///|
fn incoming_document(token : String) -> String {
  (
    $|[{"id":"new","order_id":"D","parcel_id":"P","revision":4,"complete":true,"cancelled":false,"items":[{"line_id":"L","units":\{token}}]}]
  )
}

///|
test "update adds an audit trail to the detailed report without changing the prior batch" {
  let prior = prior_batch()
  let before = @bridge.review_with_plan(prior)
  let result = @bridge.preview_update(prior, incoming_document("2"))
  guard @json.parse(result) is Object(fields) else {
    fail("expected an object")
  }
  assert_true(fields.get("plan") == Some(@json.parse("[]")))
  assert_true(fields.get("blockers") == Some(@json.parse("[]")))
  assert_true(fields.get("support") == Some(@json.parse("[]")))
  assert_true(
    fields.get("update") ==
    Some(
      @json.parse(
        (
          #|{"before":"Mismatch","changes":[{"parcel_id":"P","kind":"HigherRevision","previous_revision":3,"revision":4,"activated":["new"],"displaced":["r"]}],"historical":[],"replays_added":0}
        ),
      ),
    ),
  )
  guard fields.get("report") is Some(Object(report)) else {
    fail("missing report")
  }
  assert_true(report.get("verdict") == Some(@json.to_json("Balanced")))
  assert_true(@bridge.review_with_plan(prior) == before)
}

///|
test "bad input identifies the document and preserves strict number syntax" {
  let b = prior_batch()
  for token in ["2e0", "2.0", "2.00000000000000001", "null", "2147483648"] {
    assert_true(
      @json.parse(@bridge.preview_update(b, incoming_document(token))) ==
      @json.parse(
        (
          #|{"error":"BadSchema","source":"incoming","path":"/0/items/0/units"}
        ),
      ),
    )
  }
  assert_true(
    @json.parse(@bridge.preview_update("[]", "[]")) ==
    @json.parse(
      (
        #|{"error":"BadSchema","source":"prior","path":""}
      ),
    ),
  )
  assert_true(
    @json.parse(@bridge.preview_update(b, "{}")) ==
    @json.parse(
      (
        #|{"error":"BadSchema","source":"incoming","path":""}
      ),
    ),
  )
  assert_true(@bridge.decode_receipts("[1]") == Err(BadSchema("/0")))
  let duplicate =
    #|[{"a":1,"\u0061":2}]
  assert_true(@bridge.decode_receipts(duplicate) == Err(BadJson))
  assert_true(@bridge.decode_receipts("[]" + " ".repeat(524286)) == Ok([]))
  assert_true(
    @bridge.decode_receipts("[]" + " ".repeat(524287)) == Err(InputTooLong),
  )
}

///|
test "invalid incoming IDs cannot be applied even when the revision would win" {
  let reused = incoming_document("2").replace_all(old="new", new="r")
  assert_true(
    @json.parse(@bridge.preview_update(prior_batch(), reused)) ==
    @json.parse(
      (
        #|{"error":["ReusedReceiptId","r"]}
      ),
    ),
  )
}

///|
test "appending nothing preserves the previous report and adds no changes" {
  let prior = prior_batch()
  guard @json.parse(@bridge.preview_update(prior, "[]")) is Object(next) else {
    fail("missing result")
  }
  guard @json.parse(@bridge.review_with_plan(prior)) is Object(old) else {
    fail("missing original")
  }
  for k in ["report", "blockers", "support", "plan"] {
    assert_true(old.get(k) == next.get(k))
  }
  assert_true(
    next.get("update") ==
    Some(
      @json.parse(
        (
          #|{"before":"Mismatch","changes":[],"historical":[],"replays_added":0}
        ),
      ),
    ),
  )
}

///|
test "wrong collection types point at the container, not a nonexistent index" {
  let expected =
    #|{"order_id":"D","expected":{},"receipts":[]}
  let receipts =
    #|{"order_id":"D","expected":[],"receipts":null}
  let items =
    #|[{"id":"r","order_id":"D","parcel_id":"Q","revision":1,"complete":true,"cancelled":false,"items":{}}]
  assert_true(@bridge.decode(expected) == Err(BadSchema("/expected")))
  assert_true(@bridge.decode(receipts) == Err(BadSchema("/receipts")))
  assert_true(@bridge.decode_receipts(items) == Err(BadSchema("/0/items")))
}

///|
test "a non-object row points to the row rather than the whole batch" {
  let raw =
    #|{"order_id":"D","expected":[{"line_id":"L","units":1},null],"receipts":[]}
  assert_true(@bridge.decode(raw) == Err(BadSchema("/expected/1")))
  let items = incoming_document("1").replace_all(
    old=(
      #|{"line_id":"L","units":1}
    ),
    new="false",
  )
  assert_true(@bridge.decode_receipts(items) == Err(BadSchema("/0/items/0")))
}

///|
test "failed updates do not leak a valid-looking partial result from either document" {
  let too_long = " ".repeat(524289)
  let cases = [
    ("{", "[]", "prior", "BadJson"),
    (prior_batch(), "[", "incoming", "BadJson"),
    (too_long, "[]", "prior", "InputTooLong"),
    (prior_batch(), too_long, "incoming", "InputTooLong"),
  ]
  for row in cases {
    let (prior, incoming, source, code) = row
    let expected : Json = {
      "source": @json.to_json(source),
      "error": @json.to_json(code),
    }
    assert_true(
      @json.parse(@bridge.preview_update(prior, incoming)) == expected,
    )
  }
}
