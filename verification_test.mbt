///|
test "ask for a single discriminating quantity, not the matching line of the whole order" {
  let abc = [item("C", 2), item("B", 2), item("A", 2)]
  let receipts = [
    snap("p1", "P", 1, [item("A", 1), item("B", 1), item("C", 1)]),
    snap("q-a", "Q", 3, [item("B", 2), item("A", 1)]),
    snap("q-b", "Q", 3, [item("C", 1), item("A", 2)]),
    snap("q-c", "Q", 3, [item("B", 1), item("C", 2)]),
  ]
  let batch : @parceltally.Batch = { order_id: "D", expected: abc, receipts, }
  let report = @parceltally.reconcile(batch).unwrap()
  let plans = report.verification_plan()
  assert_true(plans.length() == 1 && plans[0].parcel_id == "Q")
  let plan = plans[0]
  assert_true(plan.revision == 3)
  assert_true(plan.questions.map(q => q.line_id) == ["A"])
  assert_true(plan.options.map(o => o.answers) == [[1], [2], [0]])
  assert_true(plan.identify([2]) == Some(["q-b"]))
  assert_true(plan.identify([3]) == None && plan.identify([]) == None)
  assert_true(plan.identify([1, 2]) == None)
  assert_true(report.verdict == ConflictCannotMatch)
  let reverse = { ..batch, receipts: receipts.rev(), expected: abc.rev(), }
  assert_true(
    @parceltally.reconcile(reverse).unwrap().verification_plan() == plans,
  )
}

///|
test "two indispensable questions each have a distinct collision witness" {
  let same = snap("b", "P", 2, [item("B", 1)])
  let receipts = [
    snap("a", "P", 2, []),
    same,
    same,
    { ..same, id: "copy", },
    snap("c", "P", 2, [item("R", 1)]),
    snap("old", "P", 1, [item("R", 7)]),
  ]
  let report = @parceltally.reconcile(order(receipts)).unwrap()
  let plan = report.verification_plan()[0]
  assert_true(plan.questions.map(q => q.line_id) == ["B", "R"])
  assert_true(plan.questions.map(q => q.left_source) == ["a", "a"])
  assert_true(plan.questions.map(q => q.right_source) == ["b", "c"])
  assert_true(plan.identify([0, 0]) == Some(["a"]))
  assert_true(plan.identify([0, 1]) == Some(["c"]))
  assert_true(plan.identify([1, 1]) == None)
  let ids = plan.identify([1, 0]).unwrap()
  assert_true(ids == ["b", "copy"])
  ids[0] = "changed"
  assert_true(plan.identify([1, 0]) == Some(["b", "copy"]))
  plan.options[0].sources[0] = "changed"
  plan.options[0].answers[0] = 99
  assert_true(report == @parceltally.reconcile(order(receipts)).unwrap())
}

///|
test "no questions for replays, superseded choices or an uncontested mismatch" {
  let now = both("x", "P", 3)
  let b = order([now, now, both("y", "P", 3), snap("old", "P", 2, [])])
  let r = @parceltally.reconcile(b).unwrap()
  assert_true(r.verdict == Mismatch && r.verification_plan().is_empty())
  let empty = @parceltally.reconcile(order([])).unwrap()
  assert_true(empty.verification_plan().is_empty())
}

///|
test "questions are scoped to individual parcels and use only the latest revision" {
  let r = @parceltally.reconcile(
    order([
      snap("p0", "P", 1, []),
      snap("p1", "P", 1, [item("R", 2)]),
      snap("q0", "Q", 2, []),
      snap("q1", "Q", 2, [item("B", 2)]),
    ]),
  ).unwrap()
  assert_true(r.verdict == ConflictCanMatch)
  let plans = r.verification_plan()
  assert_true(plans.map(x => x.parcel_id) == ["P", "Q"])
  assert_true(plans.map(x => x.questions[0].line_id) == ["R", "B"])
  assert_true(plans[0].identify([2]) == Some(["p1"]))
  assert_true(plans[1].identify([2]) == Some(["q1"]))
}

///|
test "256 candidates remain identifiable with a distinction at line 32" {
  let lines = Array::makei(32, i => item("id-\{i}", 1))
  let receipts = Array::makei(256, i => {
    snap("r\{i}", "P", 1, [item("id-31", i + 1)])
  })
  let b : @parceltally.Batch = { order_id: "D", expected: lines, receipts, }
  let r = @parceltally.reconcile(b).unwrap()
  let plan = r.verification_plan()[0]
  assert_true(plan.options.length() == 256)
  assert_true(plan.questions.map(q => q.line_id) == ["id-31"])
  for i in 0..<256 {
    assert_true(plan.identify([i + 1]) == Some(["r\{i}"]))
  }
}

///|
test "witness is chosen at deletion time, before earlier lines disappear" {
  let plan = grid_report([[0, 1], [1, 2], [0, 3]]).verification_plan()[0]
  assert_true(plan.questions.map(q => q.line_id) == ["L101"])
  // Without L101, L100 still separates r100 and r101 at this point.
  assert_true(plan.questions[0].left_source == "r100")
  assert_true(plan.questions[0].right_source == "r102")
}

///|
test "a failed block drop cannot supply the witness for a single line" {
  let rows = Array::makei(8, i => [i >> 2, i >> 2, i & 1, (i >> 1) & 1, i & 1])
  let plan = grid_report(rows).verification_plan()[0]
  // L104 drops. Dropping both L102 and L103 would collide at r101,
  // but the first collision without L103 alone must be at r102.
  assert_true(plan.questions.map(q => q.line_id) == ["L100", "L102", "L103"])
  assert_true(
    plan.questions.map(q => q.left_source) == ["r100", "r100", "r100"],
  )
  assert_true(
    plan.questions.map(q => q.right_source) == ["r104", "r101", "r102"],
  )
  assert_true(plan.identify([1, 0, 1]) == Some(["r106"]))
}

///|
test "interleaved constants and repeated columns preserve the first representatives" {
  for count in [16, 17, 256] {
    let rows = Array::makei(count, i => {
      Array::makei(32, j => {
        if j % 2 == 0 {
          1000000
        } else {
          (i >> (j / 2 % 8)) & 1
        }
      })
    })
    let plan = grid_report(rows).verification_plan()[0]
    let width = if count == 16 { 4 } else if count == 17 { 5 } else { 8 }
    assert_true(plan.questions.length() == width)
    for bit, q in plan.questions {
      assert_true(q.line_id == "L\{101+bit*2}")
      assert_true(q.left_source == "r100")
      assert_true(q.right_source == "r\{100+(1<<bit)}")
    }
    for i in 0..<count {
      let answers = Array::makei(width, b => (i >> b) & 1)
      assert_true(plan.identify(answers) == Some(["r\{100+i}"]))
    }
  }
}

///|
test "keeping every line still returns caller-owned answers" {
  let report = grid_report([[1, 1], [2, 1], [1, 2]])
  let plan = report.verification_plan()[0]
  assert_true(plan.questions.length() == 2)
  plan.options[0].answers[0] = 999
  plan.options[0].sources[0] = "edited"
  let again = report.verification_plan()[0]
  assert_true(again.identify([1, 1]) == Some(["r100"]))
  assert_true(again.identify([999, 1]) == None)
}
