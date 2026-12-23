///|
test "512 active receipts can attest to exactly 256 distinct manifests" {
  let receipts : Array[@parceltally.Receipt] = []
  for i in 1..<257 {
    receipts.push(snap("a\{i}", "P", 1, [item("R", i), item("B", 2)]))
    receipts.push(snap("b\{i}", "P", 1, [item("B", 2), item("R", i)]))
  }
  let r = @parceltally.reconcile(order(receipts)).unwrap()
  assert_true(r.scenarios.length() == 256)
  assert_true(r.verdict == ConflictCanMatch && r.replays == 0)
  for choice in r.parcels[0].choices {
    assert_true(choice.sources.length() == 2)
  }
  assert_true(r == @parceltally.reconcile(order(receipts.rev())).unwrap())
  receipts[511] = snap("extra", "P", 1, [item("R", 257)])
  assert_true(@parceltally.reconcile(order(receipts)) == Err(TooManyScenarios))
}

///|
test "superseded alternatives are validated but never spend the choice budget" {
  let old = Array::makei(300, i => snap("r\{i}", "P", 3, [item("R", i + 1)]))
  old.push(snap("final", "P", 4, [item("R", 2), item("B", 2)]))
  let report = @parceltally.reconcile(order(old)).unwrap()
  assert_true(report.verdict == Balanced && report.superseded.length() == 300)
  old.push(snap("bad", "P", 1, [item("invalid", 1)]))
  assert_true(
    @parceltally.reconcile(order(old)) == Err(UnknownLine("bad", "invalid")),
  )
}

///|
test "fixed suffix parcels do not share mutable totals or witnesses across branches" {
  let events = [both("active", "P", 1), snap("cancel", "P", 1, [])]
  for i in 1..<32 {
    events.push(both("s\{i}", "suffix\{i}", 1))
  }
  let r = @parceltally.reconcile(order(events)).unwrap()
  assert_true(r.scenarios.length() == 2)
  assert_true(
    r.scenarios[0].totals == [32, 32] && r.scenarios[1].totals == [31, 31],
  )
  assert_true(r.scenarios[0].witness.length() == 32)
  r.scenarios[0].totals[0] = 0
  r.scenarios[0].witness[1] = "edited"
  assert_true(r.scenarios[1].totals == [31, 31])
  assert_true(r.scenarios[1].witness[1] == "s1")
  assert_true(r.parcels[1].choices[0].units == [1, 1])
}

///|
test "three independent choice sets just below the limit have one joint match" {
  let receipts : Array[@parceltally.Receipt] = []
  for count in [3, 5, 17] {
    let parcel = "P\{count}"
    for i in 0..<count {
      receipts.push(snap("\{parcel}:\{i}", parcel, 1, [item("A", i + 1)]))
    }
  }
  let batch = { ..order(receipts), expected: [item("A", 3)], }
  let r = @parceltally.reconcile(batch).unwrap()
  assert_eq(r.scenarios.length(), 255)
  assert_eq(r.evidence[0].exact_in, 1)
  assert_true(r.verdict == ConflictCanMatch)
  // Another attestation does not add a choice; a distinct one must fail
  // atomically instead of truncating the product to the first 256 results.
  let copy = snap("copy", "P17", 1, [item("A", 17)])
  let corroborated = @parceltally.reconcile_update(batch, [copy]).unwrap()
  assert_eq(corroborated.report.scenarios.length(), 255)
  assert_true(corroborated.changes[0].kind == Corroborated)
  let extra = snap("extra", "P17", 1, [item("A", 18)])
  assert_true(
    @parceltally.reconcile_update(batch, [copy, extra]) == Err(TooManyScenarios),
  )
  assert_true(@parceltally.reconcile(batch) == Ok(r))
}
