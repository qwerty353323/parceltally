///|
test "batch correction replaces both competing versions without rewriting history" {
  let old = order([
    both("p", "P", 1),
    snap("a", "Q", 3, [item("B", 1)]),
    snap("b", "Q", 3, [item("R", 1)]),
    snap("x", "Q", 1, []),
  ])
  let r = both("fix", "Q", 4)
  let incoming = [
    r,
    snap("late", "Q", 2, []),
    r,
    old.receipts[1],
    old.receipts[3],
  ]
  let change = @parceltally.reconcile_update(old, incoming).unwrap()
  assert_true(
    change.before == ConflictCannotMatch && change.report.verdict == Balanced,
  )
  assert_true(change.changes.length() == 1)
  let q = change.changes[0]
  assert_true(q.parcel_id == "Q" && q.kind == HigherRevision)
  assert_true(q.previous_revision == Some(3) && q.revision == 4)
  assert_true(q.displaced == ["a", "b"] && q.activated == ["fix"])
  assert_true(change.historical == ["late"] && change.replays_added == 3)
  assert_true(
    change == @parceltally.reconcile_update(old, incoming.rev()).unwrap(),
  )
  assert_true(old.receipts.length() == 4 && incoming.length() == 5)
  assert_true(
    @parceltally.reconcile(old).unwrap().verdict == ConflictCannotMatch,
  )
}

///|
test "new parcel, corroboration, and a conflicting cancellation are distinct" {
  let p = both("p", "P", 2)
  let equivalent = both("b", "P", 2)
  let add = @parceltally.reconcile_update(order([p]), [
    both("q", "Q", 2),
    equivalent,
  ]).unwrap()
  assert_true(add.changes.map(c => c.kind) == [Corroborated, NewParcel])
  assert_true(add.changes[1].previous_revision == None)
  assert_true(add.report.verdict == Balanced)
  let clash = @parceltally.reconcile_update(order([p]), [
    equivalent,
    snap("c", "P", 2, []),
  ]).unwrap()
  assert_true(clash.changes[0].kind == MoreAlternatives)
  assert_true(clash.changes[0].activated == ["b", "c"])
  assert_true(clash.changes[0].displaced.is_empty())
}

///|
test "a late original does not reactivate a cancelled parcel" {
  let cancel = snap("x", "P", 3, [])
  let old = order([cancel, cancel])
  let incoming = [both("a", "P", 1), cancel]
  let first = @parceltally.reconcile_update(old, incoming).unwrap()
  assert_true(first.changes.is_empty() && first.historical == ["a"])
  assert_true(first.replays_added == 1 && first.report.replays == 2)
  let empty = @parceltally.reconcile_update(old, []).unwrap()
  assert_true(empty.replays_added == 0 && empty.changes.is_empty())
  assert_true(empty.report == @parceltally.reconcile(old).unwrap())
}

///|
test "an invalid amendment, invalid prior or an excessive batch has no partial result" {
  let old = order([both("r", "P", 1)])
  let incoming = [both("ok", "Q", 2), snap("r", "P", 2, [])]
  assert_true(
    @parceltally.reconcile_update(old, incoming) == Err(ReusedReceiptId("r")),
  )
  let invalid = order([{ ..old.receipts[0], complete: false, }])
  assert_true(
    @parceltally.reconcile_update(invalid, []) == Err(IncompleteSnapshot("r")),
  )
  assert_true(
    @parceltally.reconcile_update(old, Array::make(512, old.receipts[0])) ==
    Err(TooManyReceipts),
  )
  assert_true(old.receipts.length() == 1 && old.receipts[0].revision == Some(1))
}
