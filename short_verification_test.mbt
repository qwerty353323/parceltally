///|
fn grid_report(rows : Array[Array[Int32]]) -> @parceltally.Report {
  let expected = Array::makei(rows[0].length(), i => item("L\{100+i}", 1))
  let receipts = Array::makei(rows.length(), i => {
    let items = []
    for j, value in rows[i] {
      if value > 0 {
        items.push(item(expected[j].line_id, value))
      }
    }
    snap("r\{100+i}", "P", 1, items)
  })
  @parceltally.reconcile({ order_id: "D", expected, receipts, }).unwrap()
}

///|
test "short checklist: one question identifies all agreeing sources" {
  let batch : @parceltally.Batch = {
    order_id: "D",
    expected: [item("C", 2), item("B", 1), item("A", 1)],
    receipts: [
      snap("c", "Q", 2, [item("C", 3), item("A", 1)]),
      snap("b", "Q", 2, [item("B", 1), item("C", 2)]),
      snap("copy", "Q", 2, [item("C", 2), item("B", 1)]),
      snap("a", "Q", 2, [item("C", 1)]),
      snap("old", "Q", 1, [item("C", 2)]),
    ],
  }
  let r = @parceltally.reconcile(batch).unwrap()
  let regular = r.verification_plan()
  assert_true(regular[0].questions.map(q => q.line_id) == ["A", "B"])
  let plans = r.short_verification_plan()
  let p = plans[0]
  assert_true(p.parcel_id == "Q" && p.revision == 2)
  assert_true(p.questions.map(q => q.line_id) == ["C"])
  assert_true(
    p.questions[0].left_source == "a" && p.questions[0].right_source == "b",
  )
  assert_true(p.identify([2]) == Some(["b", "copy"]))
  assert_true(p.identify([0]) == None && p.identify([]) == None)
  assert_true(p.identify([0, 1]) == None)
  let rev = @parceltally.reconcile({ ..batch, receipts: batch.receipts.rev(), }).unwrap()
  assert_true(rev.short_verification_plan() == plans)
  p.options[1].answers[0] = 9
  p.options[1].sources[0] = "edit"
  assert_true(r == rev && r.verification_plan() == regular)
  assert_true(
    r.short_verification_plan()[0].identify([2]) == Some(["b", "copy"]),
  )
}

///|
test "the first strictly shorter tuple wins, with a fresh proof per question" {
  let r = grid_report([
    [0, 0, 0, 0, 0],
    [0, 0, 0, 0, 1],
    [0, 1, 1, 1, 0],
    [1, 0, 1, 1, 1],
  ])
  assert_true(r.verification_plan()[0].questions.length() == 3)
  let p = r.short_verification_plan()[0]
  assert_true(p.questions.map(x => x.line_id) == ["L102", "L104"])
  assert_true(p.questions.map(x => x.left_source) == ["r100", "r100"])
  assert_true(p.questions.map(x => x.right_source) == ["r102", "r101"])
  assert_true(p.identify([1, 1]) == Some(["r103"]))
}

///|
test "keep an equally short checklist and its original witnesses" {
  // Columns 0 and 3 also work, but reverse deletion already found 1 and 2.
  let r = grid_report([
    [1, 2, 1, 1],
    [1, 2, 2, 2],
    [0, 0, 1, 2],
    [1, 0, 2, 0],
    [2, 1, 0, 2],
  ])
  let regular = r.verification_plan()
  assert_true(regular[0].questions.map(x => x.line_id) == ["L101", "L102"])
  assert_true(r.short_verification_plan() == regular)
  assert_true(
    grid_report([[0, 0], [0, 0]]).short_verification_plan().is_empty(),
  )
}

///|
test "short checklist is local to a parcel, not a joint order decision" {
  let receipts = [
    snap("z", "A", 2, [item("X", 2)]),
    snap("p1", "P", 2, [item("Z", 1)]),
    snap("p2", "P", 2, [item("Y", 1), item("Z", 2)]),
    snap("p3", "P", 2, [item("X", 1), item("Z", 3)]),
    snap("q1", "Q", 1, []),
    snap("q2", "Q", 1, [item("X", 2)]),
  ]
  let r = @parceltally.reconcile({
    order_id: "D",
    expected: [item("X", 1), item("Y", 1), item("Z", 1)],
    receipts,
  }).unwrap()
  let short = r.short_verification_plan()
  assert_true(short.map(p => p.parcel_id) == ["P", "Q"])
  assert_true(short[0].questions.map(q => q.line_id) == ["Z"])
  assert_true(short[1] == r.verification_plan()[1])
  assert_true(r.verdict == ConflictCannotMatch)
}

///|
test "the 32nd line can be essential to a four-question improvement" {
  // The first eight binary digits distinguish all rows. Each final
  // base-four digit replaces two bits; three digits cannot encode 256 rows.
  let rows = Array::makei(256, i => {
    Array::makei(32, j => {
      if j < 28 {
        (i >> (j % 8)) & 1
      } else {
        (i >> (2 * (j - 28))) & 3
      }
    })
  })
  let r = grid_report(rows)
  assert_true(r.verification_plan()[0].questions.length() == 8)
  let p = r.short_verification_plan()[0]
  assert_true(
    p.questions.map(q => q.line_id) == ["L128", "L129", "L130", "L131"],
  )
  for i in 0..<256 {
    let digits = Array::makei(4, j => (i >> (2 * j)) & 3)
    assert_true(p.identify(digits) == Some(["r\{100+i}"]))
  }
}

///|
// Six low bits plus their first two bits folded into a base-four digit.
// At most 4 * 2^3 = 32 rows fit in four answers; five suffice for 33.
fn folded_bit_report(v : Int32) -> @parceltally.Report {
  grid_report(
    Array::makei(33, i => {
      Array::makei(32, j => {
        if j == 31 {
          i & 3
        } else if j < v - 1 {
          (i >> (j % 6)) & 1
        } else {
          1000000
        }
      })
    }),
  )
}

///|
test "count varying lines, not physical width or unique encodings" {
  let small = folded_bit_report(8)
  assert_true(small.verification_plan()[0].questions.length() == 6)
  assert_true(small.short_verification_plan()[0].questions.length() == 5)
  let wide = folded_bit_report(9)
  assert_true(wide.short_verification_plan() == wide.verification_plan())
}

///|
test "even a 32-line report gets exact search with eight candidates" {
  // A baseline of seven binary unit vectors, and a final question
  // which can classify the first two by itself.
  let r = grid_report(
    Array::makei(8, i => {
      Array::makei(32, j => {
        if j == 31 {
          if i <= 2 {
            i
          } else {
            0
          }
        } else if i == 1 + j % 7 {
          1
        } else {
          0
        }
      })
    }),
  )
  assert_true(r.verification_plan()[0].questions.length() == 7)
  let plan = r.short_verification_plan()[0]
  assert_true(plan.questions.length() == 6)
  assert_true(plan.questions[5].line_id == "L131")
}

///|
test "count the minimum independently for all subsets of eight small manifests" {
  let rows = Array::makei(8, i => {
    [i & 1, (i >> 1) & 1, (i >> 2) & 1, i % 3, i / 3]
  })
  for subset in 1..<256 {
    let selected : Array[Array[Int32]] = []
    for i, row in rows {
      if (subset & (1 << i)) != 0 {
        selected.push(row)
      }
    }
    if selected.length() < 2 {
      continue
    }
    let r = grid_report(selected)
    let p = r.short_verification_plan()[0]
    assert_true(
      r.verification_plan_within(max_per_parcel=p.questions.length()) == Ok([p]),
    )
    assert_true(
      r.verification_plan_within(max_per_parcel=p.questions.length() - 1) ==
      Err(OverQuestionLimit("P")),
    )
    for mask in 1..<32 {
      if mask.popcnt() >= p.questions.length() {
        continue
      }
      let seen : Map[Array[Int32], Bool] = Map([])
      for row in selected {
        let values = []
        for j, value in row {
          if (mask & (1 << j)) != 0 {
            values.push(value)
          }
        }
        seen[values] = true
      }
      assert_true(seen.length() < selected.length())
    }
    for o in p.options {
      assert_true(p.identify(o.answers) == Some(o.sources))
    }
  }
}

///|
test "a full product of answer counts can hide a collision" {
  // Neither of the last two questions sees bit 3. Their four values
  // each give a capacity of 16 tuples, but only 8 tuples actually occur.
  // Reconsider the two-valued questions when the budget grows to three.
  let r = grid_report(
    Array::makei(16, i => {
      [i & 1, (i >> 1) & 1, (i >> 2) & 1, (i >> 3) & 1, i & 3, (i >> 1) & 3]
    }),
  )
  assert_true(r.verification_plan()[0].questions.length() == 4)
  let p = r.short_verification_plan()[0]
  assert_true(p.questions.map(q => q.line_id) == ["L100", "L103", "L105"])
  for i in 0..<16 {
    let answers = [i & 1, (i >> 3) & 1, (i >> 1) & 3]
    assert_true(p.identify(answers) == Some(["r\{i+100}"]))
  }
}

///|
test "the sole four-question tuple fails if two different receipts project alike" {
  // Four base-four digits with one overlapping bit and one missing bit.
  // The 4-question search must fall back to the exact original witnesses.
  let r = grid_report(
    Array::makei(256, i => {
      Array::makei(32, j => {
        if j < 28 {
          (i >> (j % 8)) & 1
        } else if j == 31 {
          (i >> 5) & 3
        } else {
          (i >> (2 * (j - 28))) & 3
        }
      })
    }),
  )
  let p = r.verification_plan()
  assert_true(p[0].questions.length() == 8)
  assert_true(r.short_verification_plan() == p)
}

///|
test "question limits: zero and invalid budgets are different" {
  let clear = grid_report([[1], [1]])
  assert_true(clear.verification_plan_within(max_per_parcel=0) == Ok([]))
  for limit in [-1, 6, 2147483647] {
    assert_true(
      clear.verification_plan_within(max_per_parcel=limit) ==
      Err(InvalidQuestionLimit(limit)),
    )
  }
  let conflict = grid_report([[1], [2]])
  assert_true(
    conflict.verification_plan_within(max_per_parcel=0) ==
    Err(OverQuestionLimit("P")),
  )
}

///|
test "question limits apply per parcel and never return a partial checklist" {
  let receipts = [
    snap("z", "Q", 2, [item("R", 1), item("B", 1)]),
    snap("x", "P", 1, [item("R", 1)]),
    snap("b", "Q", 2, [item("B", 1)]),
    snap("y", "P", 1, [item("R", 2)]),
    snap("r", "Q", 2, [item("R", 1)]),
    snap("copy", "P", 1, [item("R", 2)]),
  ]
  let r = @parceltally.reconcile(order(receipts)).unwrap()
  assert_true(
    r.verification_plan_within(max_per_parcel=0) == Err(OverQuestionLimit("P")),
  )
  assert_true(
    r.verification_plan_within(max_per_parcel=1) == Err(OverQuestionLimit("Q")),
  )
  let plans = r.verification_plan_within(max_per_parcel=2).unwrap()
  assert_true(plans.map(p => p.questions.length()) == [1, 2])
  assert_true(plans[0].identify([2]) == Some(["y", "copy"]))
  let rev = @parceltally.reconcile(order(receipts.rev())).unwrap()
  assert_true(rev.verification_plan_within(max_per_parcel=2) == Ok(plans))
  plans[0].options[0].answers[0] = 77
  assert_true(
    r.verification_plan_within(max_per_parcel=2).unwrap() ==
    r.verification_plan(),
  )
}

///|
test "question limit: five questions fit without changing the default six" {
  let r = folded_bit_report(9)
  assert_true(
    r.verification_plan_within(max_per_parcel=4) == Err(OverQuestionLimit("P")),
  )
  let p = r.verification_plan_within(max_per_parcel=5).unwrap()[0]
  assert_true(
    p.questions.map(q => q.line_id) == ["L102", "L103", "L104", "L105", "L131"],
  )
  assert_true(p.identify([0, 0, 0, 1, 0]) == Some(["r132"]))
  assert_true(r.short_verification_plan()[0].questions.length() == 6)
}

///|
test "question limit: five binary questions cannot distinguish 33 candidates" {
  let r = grid_report(
    Array::makei(33, i => Array::makei(9, j => (i >> (j % 6)) & 1)),
  )
  assert_true(
    r.verification_plan_within(max_per_parcel=5) == Err(OverQuestionLimit("P")),
  )
}
