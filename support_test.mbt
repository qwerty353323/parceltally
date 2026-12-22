///|
test "a disputed manifest can have multiple whole-order supports" {
  let receipts = [
    snap("a", "P", 3, [item("B", 2)]),
    snap("b", "P", 3, []),
    snap("c", "Q", 1, [item("R", 2)]),
    snap("d", "Q", 1, []),
    snap("e", "S", 1, [item("R", 2)]),
    snap("f", "S", 1, []),
  ]
  let r = @parceltally.reconcile(order(receipts)).unwrap()
  let rows = r.choice_support()
  assert_true(r.verdict == ConflictCanMatch)
  assert_true(rows.map(row => row.exact_in) == [2, 0, 1, 1, 1, 1])
  assert_true(rows[0].matching_witness == Some(["a", "c", "f"]))
  assert_true(rows[1].matching_witness == None)
  assert_true(rows[0].revision == 3 && rows[0].parcel_id == "P")
  assert_true(
    rows ==
    @parceltally.reconcile(order(receipts.rev())).unwrap().choice_support(),
  )
}

///|
test "support follows groups, not replays, superseded IDs or fixed parcels" {
  let choice = both("c", "Q", 3)
  let r = @parceltally.reconcile(
    order([
      both("r", "P", 1),
      both("old", "Q", 1),
      both("d", "Q", 3),
      choice,
      choice,
      snap("x", "Q", 3, []),
    ]),
  ).unwrap()
  let rows = r.choice_support()
  assert_true(rows.length() == 2)
  assert_true(rows[0].sources == ["c", "d"] && rows[0].exact_in == 1)
  assert_true(rows[1].sources == ["x"] && rows[1].exact_in == 0)
  rows[0].matching_witness.unwrap()[0] = "changed"
  rows[0].sources[0] = "changed"
  assert_true(r.scenarios[0].witness == ["r", "c"])
  assert_true(r.parcels[1].choices[0].sources == ["c", "d"])
}

///|
test "no exact combination means zero support; no dispute means no rows" {
  let r = @parceltally.reconcile(
    order([snap("a", "P", 1, []), both("b", "P", 1)]),
  ).unwrap()
  assert_true(r.choice_support().map(row => row.exact_in) == [0, 0])
  assert_true(
    @parceltally.reconcile(order([])).unwrap().choice_support().is_empty(),
  )
}
