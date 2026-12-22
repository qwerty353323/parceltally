///|
test "the JSON demo recognizes the exact schema" {
  let raw =
    #|{"order_id":"D","expected":[{"line_id":"L","units":1}],"receipts":[{"id":"a","order_id":"D","parcel_id":"P","revision":1,"complete":true,"cancelled":false,"items":[{"line_id":"L","units":1}]}]}
  assert_true(@bridge.audit(raw).contains("\"verdict\":\"Balanced\""))
}

///|
test "an unrecognized partial flag must not be ignored" {
  let raw =
    #|{"order_id":"D","expected":[{"line_id":"L","units":1}],"receipts":[{"id":"a","order_id":"D","parcel_id":"P","revision":1,"complete":true,"partial":true,"cancelled":false,"items":[{"line_id":"L","units":1}]}]}
  assert_true(@bridge.audit(raw) == "{\"error\":\"BadSchema\"}")
}

///|
test "missing revision is routed to review" {
  let raw =
    #|{"order_id":"D","expected":[{"line_id":"L","units":1}],"receipts":[{"id":"a","order_id":"D","parcel_id":"P","complete":true,"cancelled":false,"items":[{"line_id":"L","units":1}]}]}
  assert_true(@bridge.audit(raw).contains("MissingRevision"))
}

///|
test "duplicate keys and malformed input do not reach typed reconciliation" {
  assert_true(@bridge.audit("{\"k\":1,\"k\":2}") == "{\"error\":\"BadJson\"}")
  assert_true(@bridge.audit("{") == "{\"error\":\"BadJson\"}")
  assert_true(
    @bridge.audit(" ".repeat(524289)) == "{\"error\":\"InputTooLong\"}",
  )
}

///|
test "reject rounded decimals and numeric overflow before matching" {
  for token in ["1.0000000000000000001", "1e0", "2147483648", "\"1\""] {
    let raw = "{\"order_id\":\"D\",\"expected\":[{\"line_id\":\"R\",\"units\":\{token}}],\"receipts\":[]}"
    assert_true(@bridge.audit(raw) == "{\"error\":\"BadSchema\"}")
  }
}
