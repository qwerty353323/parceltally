///|
test "orders and receipt identities must be explicit" {
  let packet = both("z", "P", 1)
  let b = order([packet])
  assert_true(
    @parceltally.reconcile({ ..b, order_id: "", }) == Err(InvalidOrder),
  )
  assert_true(
    @parceltally.reconcile({ ..b, expected: [], }) == Err(InvalidOrder),
  )
  assert_true(
    @parceltally.reconcile({ ..b, expected: [item("R", 1), item("R", 2)], }) ==
    Err(InvalidExpectedLine("R")),
  )
  assert_true(
    @parceltally.reconcile(order([{ ..packet, order_id: "D2", }])) ==
    Err(WrongOrder("z")),
  )
  assert_true(
    @parceltally.reconcile(order([{ ..packet, parcel_id: "P ", }])) ==
    Err(InvalidReceipt("z")),
  )
  assert_true(
    @parceltally.reconcile(order([{ ..packet, id: "", }])) ==
    Err(InvalidReceipt("")),
  )
}

///|
test "missing revision or partial update never guessed" {
  let a = both("a", "P", 3)
  assert_true(
    @parceltally.reconcile(order([{ ..a, complete: false, }])) ==
    Err(IncompleteSnapshot("a")),
  )
  assert_true(
    @parceltally.reconcile(order([{ ..a, revision: None, }])) ==
    Err(MissingRevision("a")),
  )
  assert_true(
    @parceltally.reconcile(order([{ ..a, revision: Some(0), }])) ==
    Err(InvalidRevision("a")),
  )
  assert_true(
    @parceltally.reconcile(order([{ ..a, cancelled: true, }])) ==
    Err(InvalidReceipt("a")),
  )
  assert_true(
    @parceltally.reconcile(order([{ ..a, items: [], }])) ==
    Err(InvalidReceipt("a")),
  )
}

///|
test "same event ID with different data is invalid even after supersession" {
  let events = [both("next", "P", 2), both("x", "P", 1), snap("x", "P", 1, [])]
  assert_true(
    @parceltally.reconcile(order(events)) == Err(ReusedReceiptId("x")),
  )
  assert_true(
    @parceltally.reconcile(order([both("x", "P", 1), both("x", "Q", 1)])) ==
    Err(ReusedReceiptId("x")),
  )
}

///|
test "unknown, repeated or invalid order lines do not disappear" {
  let unknown = snap("x", "P", 1, [item("Z", 1)])
  let repeated = snap("x", "P", 1, [item("R", 1), item("R", 2)])
  assert_true(
    @parceltally.reconcile(order([unknown])) == Err(UnknownLine("x", "Z")),
  )
  assert_true(
    @parceltally.reconcile(order([repeated])) == Err(RepeatedLine("x", "R")),
  )
  for n in [-1, 0, 1000001] {
    let bad = snap("x", "P", 1, [item("R", n)])
    assert_true(
      @parceltally.reconcile(order([bad])) == Err(InvalidUnits("x", "R")),
    )
  }
}

///|
test "exact choice cap succeeds; beyond it return no partial report" {
  let events : Array[@parceltally.Receipt] = []
  for i in 0..<8 {
    let pid = "box\{i}"
    events.push(both("a\{i}", pid, 1))
    events.push(snap("b\{i}", pid, 1, []))
  }
  let r = @parceltally.reconcile(order(events)).unwrap()
  assert_true(r.scenarios.length() == 256)
  assert_true(r.verdict == ConflictCanMatch)
  events.push(both("x", "Q", 1))
  events.push(snap("y", "Q", 1, []))
  assert_true(@parceltally.reconcile(order(events)) == Err(TooManyScenarios))
}

///|
test "resource limits and safe upper bound on summed quantities" {
  let large = Array::makei(33, i => item("L\{i}", 1))
  let o = order([])
  assert_true(
    @parceltally.reconcile({ ..o, expected: large, }) == Err(TooManyLines),
  )
  let repeated = Array::make(512, both("x", "P", 1))
  assert_true(@parceltally.reconcile(order(repeated)).unwrap().replays == 511)
  repeated.push(both("z", "P", 2))
  assert_true(@parceltally.reconcile(order(repeated)) == Err(TooManyReceipts))
  let events = Array::makei(32, i => {
    snap("a\{i}", "p\{i}", 1, [item("B", 1000000)])
  })
  let r = @parceltally.reconcile(order(events)).unwrap()
  assert_true(r.scenarios[0].totals == [32000000, 0])
  events.push(both("other", "other", 1))
  assert_true(@parceltally.reconcile(order(events)) == Err(TooManyParcels))
}

///|
test "reject Unicode whitespace at either edge of each identity, not inside" {
  let r = both("ok", "P", 1)
  let b = order([r])
  for
    ws in [
      " ", "\t", "\u000b", "\u000c", "\u0085", "\u00a0", "\u1680", "\u2007", "\u2028",
      "\u2029", "\u202f", "\u205f", "\u3000",
    ] {
    for bad in [ws + "D", "D" + ws] {
      let same = { ..r, order_id: bad, }
      assert_true(
        @parceltally.reconcile({ ..b, order_id: bad, receipts: [same], }) ==
        Err(InvalidOrder),
      )
      assert_true(
        @parceltally.reconcile({ ..b, expected: [item(bad, 1)], }) ==
        Err(InvalidExpectedLine(bad)),
      )
      assert_true(
        @parceltally.reconcile(order([{ ..r, id: bad, }])) ==
        Err(InvalidReceipt(bad)),
      )
      assert_true(
        @parceltally.reconcile(order([{ ..r, parcel_id: bad, }])) ==
        Err(InvalidReceipt("ok")),
      )
    }
    let inside = "A" + ws + "B"
    let result = @parceltally.reconcile(
      order([both(inside, "P", 1), both("AB", "Q", 1)]),
    ).unwrap()
    assert_true(result.verdict == Balanced)
  }
}

///|
test "identifiers count UTF-16 code units, not code points or bytes" {
  let pair = "🚲"
  let limit = pair.repeat(64)
  let b = order([both(limit, pair, 1), both("X", "Q", 1)])
  let result = @parceltally.reconcile(b).unwrap()
  assert_true(result.verdict == Balanced)
  assert_true(result.parcels.any(p => p.choices[0].sources == [limit]))
  let too_long = limit + "0"
  assert_true(
    @parceltally.reconcile(order([both(too_long, "P", 1)])) ==
    Err(InvalidReceipt(too_long)),
  )
  assert_true(
    @parceltally.reconcile(order([both("0" + pair.repeat(63), "P", 1)]))
    is Ok(_),
  )
}
