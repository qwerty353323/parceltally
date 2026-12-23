///|
test "missing fields and unknown keys produce escaped JSON Pointers" {
  let missing =
    #|{"order_id":"D","expected":[{"units":2}],"receipts":[]}
  assert_true(@bridge.decode(missing) == Err(BadSchema("/expected/0/line_id")))
  let unknown =
    #|{"order_id":"D","expected":[],"receipts":[],"a~/b":false}
  assert_true(@bridge.decode(unknown) == Err(BadSchema("/a~0~1b")))
  assert_true(@bridge.decode("[]") == Err(BadSchema("")))
  assert_true(@bridge.audit(unknown) == "{\"error\":\"BadSchema\"}")
}

///|
test "nested numeric token, bounds and decoded type errors identify the row" {
  for token in ["1e0", "1.00000000000000001", "2147483648", "null"] {
    let bad =
      $|{"order_id":"D","expected":[{"line_id":"L","units":1}],"receipts":[{"id":"r","order_id":"D","parcel_id":"P","complete":true,"cancelled":false,"revision":2,"items":[{"line_id":"L","units":1},{"line_id":"X","units":\{token}}]}]}
    assert_true(
      @bridge.decode(bad) == Err(BadSchema("/receipts/0/items/1/units")),
    )
  }
  let wrong =
    #|{"order_id":"D","expected":[],"receipts":[{"id":"r","order_id":"D","parcel_id":"P","complete":0,"cancelled":true,"revision":2,"items":[]}]}
  assert_true(@bridge.decode(wrong) == Err(BadSchema("/receipts/0/complete")))
}

///|
test "schema failures do not become domain failures or expose values" {
  let bad =
    #|{"order_id":"D","expected":[],"receipts":[{"id":"r","order_id":"D","parcel_id":"P","complete":true,"cancelled":true,"revision":null,"items":[]}]}
  assert_true(@bridge.decode(bad) == Err(BadSchema("/receipts/0/revision")))
  let duplicate =
    #|{"order_id":"D","ord\u0065r_id":"E","receipts":[],"expected":[]}
  assert_true(@bridge.decode(duplicate) == Err(BadJson))
  let empty =
    #|{"order_id":"D","expected":[],"receipts":[]}
  assert_true(@bridge.decode(empty) is Ok(_))
  assert_true(@bridge.audit(empty).contains("InvalidOrder"))
}

///|
test "the textual size cap is inclusive" {
  let empty =
    #|{"order_id":"D","expected":[],"receipts":[]}
  let padded = empty + " ".repeat(524288 - empty.length())
  assert_true(@bridge.decode(padded) is Ok(_))
  assert_true(@bridge.decode(padded + " ") == Err(InputTooLong))
}

///|
test "strict documents do not silently trim a BOM or accept unpaired escapes" {
  let raw =
    #|{"order_id":"D","expected":[],"receipts":[]}
  assert_true(@bridge.decode("\uFEFF" + raw) == Err(BadJson))
  assert_true(@bridge.decode_receipts("\uFEFF[]") == Err(BadJson))
  for escape in ["\\ud800", "\\udfff"] {
    let invalid =
      $|{"order_id":"\{escape}","expected":[],"receipts":[]}
    assert_true(@bridge.decode(invalid) == Err(BadJson))
  }
  let pair =
    #|{"order_id":"\uD83D\uDEB2","expected":[],"receipts":[]}
  assert_true(@bridge.decode(pair).unwrap().order_id == "🚲")
}
