///|
fn item(id : String, units : Int32) -> @parceltally.Item {
  { line_id: id, units, }
}

///|
fn snap(
  id : String,
  pid : String,
  rev : Int32,
  items : Array[@parceltally.Item],
) -> @parceltally.Receipt {
  {
    id,
    parcel_id: pid,
    order_id: "D",
    revision: Some(rev),
    complete: true,
    cancelled: items.is_empty(),
    items,
  }
}

///|
fn order(receipts : Array[@parceltally.Receipt]) -> @parceltally.Batch {
  { order_id: "D", expected: [item("R", 2), item("B", 2)], receipts, }
}

///|
fn both(id : String, pid : String, rev : Int32) -> @parceltally.Receipt {
  snap(id, pid, rev, [item("B", 1), item("R", 1)])
}

///|
test "one parcel cannot contribute two mutually exclusive rows" {
  let q1 = snap("a", "Q", 3, [item("R", 1)])
  let q2 = snap("b", "Q", 3, [item("B", 1)])
  let result = @parceltally.reconcile(order([both("p", "P", 1), q1, q2])).unwrap()
  assert_true(result.verdict == ConflictCannotMatch)
  assert_true(result.order_id == "D")
  assert_true(result.lines == ["B", "R"])
  assert_true(result.scenarios.length() == 2)
  assert_true(result.scenarios[0].totals == [1, 2])
  assert_true(result.scenarios[0].witness == ["p", "a"])
  assert_true(result.scenarios[1].totals == [2, 1])
  assert_true(result.scenarios[1].witness == ["p", "b"])
}

///|
test "both per-line ranges and the total pass; neither whole choice does" {
  let q1 = snap("a", "Q", 3, [item("R", 2)])
  let q2 = snap("b", "Q", 3, [item("B", 2)])
  let result = @parceltally.reconcile(order([both("p", "P", 1), q1, q2])).unwrap()
  assert_true(result.verdict == ConflictCannotMatch)
  assert_true(result.scenarios[0].totals == [1, 3])
  assert_true(result.scenarios[1].totals == [3, 1])
  for s in result.scenarios {
    assert_true(s.totals[0] + s.totals[1] == 4)
    assert_true(s.totals != result.expected)
  }
}

///|
test "there is a balanced witness but another choice is short" {
  let q2 = snap("c", "Q", 7, [item("R", 1)])
  let result = @parceltally.reconcile(
    order([both("a", "P", 1), both("b", "Q", 7), q2]),
  ).unwrap()
  assert_true(result.verdict == ConflictCanMatch)
  assert_true(result.scenarios[0].totals == result.expected)
  assert_true(result.scenarios[1].totals != result.expected)
}

///|
test "two parcels can have equal contents without being duplicates" {
  let result = @parceltally.reconcile(
    order([both("a", "P", 1), both("b", "Q", 1)]),
  ).unwrap()
  assert_true(result.verdict == Balanced)
  assert_true(result.scenarios.length() == 1)
  assert_true(result.scenarios[0].witness == ["a", "b"])
}

///|
test "same ID replay and equivalent new ID preserve evidence without overcount" {
  let first = both("a", "P", 1)
  let equivalent = snap("b", "P", 1, first.items.rev())
  let result = @parceltally.reconcile(
    order([first, equivalent, { ..equivalent, id: "a", }]),
  ).unwrap()
  assert_true(result.replays == 1)
  assert_true(result.verdict == Mismatch)
  assert_true(result.scenarios[0].totals == [1, 1])
  assert_true(result.parcels[0].choices[0].sources == ["a", "b"])
}

///|
test "late original cannot revive a cancelled parcel" {
  let cancel = snap("c", "P", 2, [])
  let original = both("a", "P", 1)
  let r = @parceltally.reconcile(order([cancel, original, original])).unwrap()
  assert_true(r.superseded == ["a"])
  assert_true(r.replays == 1)
  assert_true(r.verdict == Mismatch)
  assert_true(r.scenarios[0].totals == [0, 0])
  assert_true(r.scenarios[0].witness == ["c"])
}

///|
test "same revision cancellation conflicts, later authoritative correction settles it" {
  let cancel = snap("c", "P", 2, [])
  let earlier = [both("b", "P", 2), cancel, both("d", "Q", 1)]
  let r = @parceltally.reconcile(order(earlier)).unwrap()
  assert_true(r.verdict == ConflictCanMatch)
  earlier.push(both("n", "P", 3))
  let after = @parceltally.reconcile(order(earlier)).unwrap()
  assert_true(after.verdict == Balanced)
  assert_true(after.superseded == ["b", "c"])
  assert_true(after.scenarios[0].witness == ["n", "d"])
}

///|
test "independent conflicts retain distinct witnesses for equal totals" {
  let a = snap("1", "P", 1, [item("B", 2)])
  let b = snap("2", "P", 1, [item("R", 2)])
  let c = snap("3", "Q", 1, [item("R", 2)])
  let d = snap("4", "Q", 1, [item("B", 2)])
  let r = @parceltally.reconcile(order([d, b, c, a])).unwrap()
  assert_true(r.scenarios.length() == 4)
  assert_true(r.scenarios[0].totals == r.scenarios[3].totals)
  assert_true(r.scenarios[0].witness != r.scenarios[3].witness)
  assert_true(r.verdict == ConflictCanMatch)
}

///|
fn visit(
  events : Array[@parceltally.Receipt],
  start : Int32,
  reference : @parceltally.Report,
) -> Int32 raise {
  if start == events.length() {
    let r = @parceltally.reconcile(order(events)).unwrap()
    assert_true(r == reference)
    return 1
  }
  let mut visits = 0
  for i in start..<events.length() {
    events.swap(i, start)
    visits += visit(events, start + 1, reference)
    events.swap(i, start)
  }
  visits
}

///|
test "all 120 delivery orders yield the same report including witnesses" {
  let events = [
    both("p", "P", 1),
    both("o", "Q", 1),
    both("a", "Q", 3),
    snap("b", "Q", 3, [item("B", 2)]),
    snap("c", "S", 2, []),
  ]
  let reference = @parceltally.reconcile(order(events)).unwrap()
  assert_true(reference.verdict == ConflictCanMatch)
  assert_true(reference.superseded == ["o"])
  assert_true(visit(events, 0, reference) == 120)
}

///|
test "zero evidence produces zero observed items and cannot close" {
  let r = @parceltally.reconcile(order([])).unwrap()
  assert_true(r.verdict == Mismatch)
  assert_true(r.scenarios.length() == 1)
  assert_true(r.scenarios[0].witness.is_empty())
  assert_true(r.scenarios[0].totals == [0, 0])
}

///|
test "do not mutate inputs or share outputs with the caller" {
  let a = both("a", "P", 1)
  let batch = order([a])
  let reference = order([both("a", "P", 1)])
  let r = @parceltally.reconcile(batch).unwrap()
  r.scenarios[0].totals[0] = 100
  r.expected[0] = 50
  assert_true(batch == reference)
  assert_true(r.parcels[0].choices[0].units[0] == 1)
  let again = @parceltally.reconcile(batch).unwrap()
  assert_true(again.expected == [2, 2] && again.scenarios[0].totals == [1, 1])
}

///|
test "every line is independently attainable, every total is six, no joint witness" {
  let expected = [item("A", 2), item("B", 2), item("C", 2)]
  let events = [
    snap("p", "P", 1, [item("A", 1), item("B", 1), item("C", 1)]),
    snap("a", "Q", 3, [item("A", 1), item("B", 2)]),
    snap("b", "Q", 3, [item("A", 2), item("C", 1)]),
    snap("c", "Q", 3, [item("B", 1), item("C", 2)]),
  ]
  let r = @parceltally.reconcile({ order_id: "D", expected, receipts: events, }).unwrap()
  assert_true(r.verdict == ConflictCannotMatch && r.joint_gap)
  assert_true(r.evidence.length() == 3)
  for l in r.evidence {
    assert_true(l.min_units == 1 && l.max_units == 3 && l.exact_in == 1)
  }
  for s in r.scenarios {
    assert_true(s.totals[0] + s.totals[1] + s.totals[2] == 6)
    assert_true(s.totals != r.expected)
  }
  events.push(snap("fix", "Q", 4, [item("A", 1), item("B", 1), item("C", 1)]))
  let fresh = @parceltally.reconcile({
    order_id: "D",
    expected,
    receipts: events,
  }).unwrap()
  assert_true(fresh.verdict == Balanced && !fresh.joint_gap)
  assert_true(fresh.superseded == ["a", "b", "c"])
  assert_true(fresh.scenarios[0].witness == ["p", "fix"])
}

///|
test "a hole in a line range is not a joint-only contradiction" {
  let events = [
    both("p", "P", 1),
    snap("a", "Q", 3, [item("R", 2)]),
    snap("b", "Q", 3, [item("B", 2)]),
  ]
  let r = @parceltally.reconcile(order(events)).unwrap()
  assert_true(r.verdict == ConflictCannotMatch && !r.joint_gap)
  for l in r.evidence {
    assert_true(l.min_units == 1 && l.max_units == 3 && l.exact_in == 0)
  }
}

///|
test "an unconditional shortage is distinct from a conflict" {
  let r = @parceltally.reconcile(order([snap("r", "P", 1, [item("R", 2)])])).unwrap()
  assert_true(!r.joint_gap && r.verdict == Mismatch)
  assert_true(r.evidence[0].line_id == "B" && r.evidence[0].max_units == 0)
  assert_true(r.evidence[1].line_id == "R" && r.evidence[1].exact_in == 1)
}
