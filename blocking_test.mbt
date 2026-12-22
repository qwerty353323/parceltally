///|
test "blocking set isolates the line with a hole, not its attainable range" {
  let r = @parceltally.reconcile(
    order([
      both("p", "P", 1),
      snap("a", "Q", 1, [item("B", 1)]),
      snap("b", "Q", 1, [item("B", 1), item("R", 2)]),
    ]),
  ).unwrap()
  assert_true(r.evidence[1].min_units == 1 && r.evidence[1].max_units == 3)
  let blockers = r.blocking_set()
  assert_true(blockers.length() == 1 && blockers[0].line_id == "R")
  assert_true(blockers[0].witness == ["p", "a"])
}

///|
test "all pairs can match but the triple cannot; witnesses prove minimality" {
  let batch : @parceltally.Batch = {
    order_id: "D",
    expected: [item("Z", 1), item("B", 1), item("C", 1), item("A", 1)],
    receipts: [
      snap("c", "Q", 7, [item("A", 1), item("B", 1)]),
      snap("a", "Q", 7, [item("B", 1), item("C", 1)]),
      snap("b", "Q", 7, [item("A", 1), item("C", 1)]),
      snap("z", "Z", 1, [item("Z", 1)]),
    ],
  }
  let r = @parceltally.reconcile(batch).unwrap()
  let blockers = r.blocking_set()
  assert_true(r.joint_gap)
  assert_true(blockers.map(b => b.line_id) == ["A", "B", "C"])
  for i, b in blockers {
    let scenario = r.scenarios[i]
    assert_true(b.witness == scenario.witness)
    for j in 0..<3 {
      assert_true((scenario.totals[j] != r.expected[j]) == (j == i))
    }
  }
  let flipped = @parceltally.reconcile({
    ..batch,
    expected: batch.expected.rev(),
    receipts: batch.receipts.rev(),
  }).unwrap()
  assert_true(blockers == flipped.blocking_set())
  blockers[0].witness[0] = "changed"
  assert_true(r.blocking_set()[0].witness == ["a", "z"])
}

///|
test "an exact choice prevents claiming an impossibility despite other conflicts" {
  let events = [both("a", "P", 1), both("b", "Q", 2)]
  assert_true(
    @parceltally.reconcile(order(events)).unwrap().blocking_set().is_empty(),
  )
  events.push(snap("c", "Q", 2, []))
  let r = @parceltally.reconcile(order(events)).unwrap()
  assert_true(r.verdict == ConflictCanMatch && r.blocking_set().is_empty())
}

///|
test "an empty order history needs just one contradictory line" {
  let r = @parceltally.reconcile(order([])).unwrap()
  let blockers = r.blocking_set()
  assert_true(blockers.length() == 1 && blockers[0].line_id == "B")
  assert_true(blockers[0].witness.is_empty())
}
