///|
test "new opt-in tree endpoints leave all older shapes and errors alone" {
  let raw =
    #|{"order_id":"D","expected":[{"line_id":"A","units":1}],"receipts":[]}
  let invalid =
    #|{"order_id":"D","expected":[],"receipts":[]}
  for input in ["{", invalid, "[]"] {
    assert_true(
      @bridge.review_with_trees(input) == @bridge.review_with_plan(input),
    )
    assert_true(
      @bridge.preview_update_with_trees(input, "[]") ==
      @bridge.preview_update(input, "[]"),
    )
  }
  assert_true(
    @bridge.preview_update_with_trees(raw, "{}") ==
    @bridge.preview_update(raw, "{}"),
  )
  for
    pair in [
      (@bridge.review_with_plan(raw), @bridge.review_with_trees(raw)),
      (
        @bridge.preview_update(raw, "[]"),
        @bridge.preview_update_with_trees(raw, "[]"),
      ),
    ] {
    let (old, fresh) = pair
    let result = @json.parse(fresh)
    guard result is Object(obj) else { fail("expected object") }
    assert_true(obj.get("trees") == Some(@json.parse("[]")))
    obj.remove("trees")
    assert_true(result == @json.parse(old))
  }
}
