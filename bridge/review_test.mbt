///|
test "review wraps the unchanged audit and reports impossible lines" {
  let raw =
    #|{"order_id":"D","expected":[{"line_id":"L","units":1}],"receipts":[]}
  guard @json.parse(@bridge.review(raw)) is Object(obj) else {
    fail("expected review object")
  }
  assert_true(obj.get("report") == Some(@json.parse(@bridge.audit(raw))))
  assert_true(obj.get("support") == Some(@json.parse("[]")))
  assert_true(
    obj.get("blockers") ==
    Some(
      @json.parse(
        (
          #|[{"line_id":"L","witness":[]}]
        ),
      ),
    ),
  )
}

///|
test "review keeps invalid batches separate from mismatch reports" {
  let raw =
    #|{"order_id":"D","expected":[{"line_id":"L","units":2.0}],"receipts":[]}
  assert_true(
    @json.parse(@bridge.review(raw)) ==
    @json.parse(
      (
        #|{"error":"BadSchema","path":"/expected/0/units"}
      ),
    ),
  )
  let empty =
    #|{"order_id":"D","expected":[],"receipts":[]}
  assert_true(@bridge.review(empty) == @bridge.audit(empty))
  assert_true(@bridge.review("{") == @bridge.audit("{"))
}
