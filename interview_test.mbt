///|
test "the first answer selects the second question" {
  let report = grid_report([
    [1, 1, 1],
    [1, 2, 1],
    [2, 1, 1],
    [2, 1, 2],
    [2, 1, 2],
  ])
  let trees = report.verification_trees()
  assert_true(trees.length() == 1)
  let t = trees[0]
  assert_true(t.fixed_questions == 3 && t.worst_questions == 2)
  assert_true(t.optimal && t.lower_bound == 2)
  let start = t.step([]).unwrap()
  assert_true(start.remaining == 4 && start.line_id == Some("L100"))
  assert_true(start.branches.map(e => e.units) == [1, 2])
  assert_true(t.step([1]).unwrap().line_id == Some("L101"))
  assert_true(t.step([2]).unwrap().line_id == Some("L102"))
  assert_true(t.identify([]) == None && t.identify([1]) == None)
  assert_true(t.step([0]) == None && t.step([1, 3]) == None)
  assert_true(t.step([1, 1, 1]) == None && t.identify([2, 2, 0]) == None)
  assert_true(t.identify([1, 2]) == Some(["r101"]))
  start.branches.clear()
  t.identify([2, 2]).unwrap()[0] = "changed"
  assert_true(t.identify([2, 2]) == Some(["r103", "r104"]))
  t.nodes[6].sources.clear()
  assert_true(
    report.verification_trees()[0].identify([2, 2]) == Some(["r103", "r104"]),
  )
  assert_true(grid_report([[1], [1]]).verification_trees().is_empty())
}

///|
test "adaptive questions stay within one parcel and ignore outdated evidence" {
  let batch : @parceltally.Batch = {
    order_id: "D",
    expected: [item("B", 1), item("A", 1)],
    receipts: [
      snap("b1", "B", 3, [item("B", 1)]),
      snap("b2", "B", 3, [item("B", 2)]),
      snap("a1", "A", 2, []),
      snap("a2", "A", 2, [item("A", 1000000)]),
      snap("a0", "A", 1, [item("A", 1)]),
    ],
  }
  let trees = @parceltally.reconcile(batch).unwrap().verification_trees()
  assert_true(trees.map(p => p.parcel_id) == ["A", "B"])
  assert_true(trees.map(p => p.revision) == [2, 3])
  assert_true(trees[0].identify([0]) == Some(["a1"]))
  assert_true(trees[0].identify([1000000]) == Some(["a2"]))
  assert_true(trees[0].identify([1]) == None)
  assert_true(trees[1].identify([1]) == Some(["b1"]))
  assert_true(
    @parceltally.reconcile({ ..batch, receipts: batch.receipts.rev(), })
    .unwrap()
    .verification_trees() ==
    trees,
  )
}

///|
// A plain decision procedure: can all buckets be solved within the
// remaining height? No column deduplication, bit masks or memoization.
fn can_interview(rows : Array[Array[Int32]], height : Int32) -> Bool {
  if rows.length() <= 1 {
    return true
  }
  if height == 0 {
    return false
  }
  for j in 0..<rows[0].length() {
    let zeros = rows.filter(row => row[j] == 0)
    let ones = rows.filter(row => row[j] == 1)
    if !zeros.is_empty() &&
      !ones.is_empty() &&
      can_interview(zeros, height - 1) &&
      can_interview(ones, height - 1) {
      return true
    }
  }
  false
}

///|
test "all 247 disputed panels of three binary lines: exact height, valid leaves" {
  let mut panels = 0
  for mask in 1..<256 {
    let rows = []
    for value in 0..<8 {
      if (mask & (1 << value)) != 0 {
        rows.push(Array::makei(3, j => (value >> j) & 1))
      }
    }
    if rows.length() < 2 {
      continue
    }
    panels += 1
    let r = grid_report(rows)
    let t = r.verification_trees()[0]
    assert_true(t.optimal && t.worst_questions <= t.fixed_questions)
    assert_true(can_interview(rows, t.worst_questions))
    assert_false(can_interview(rows, t.worst_questions - 1))
    for i, row in rows {
      let answers = []
      for _ in 0..<t.worst_questions {
        let step = t.step(answers).unwrap()
        guard step.line_id is Some(id) else { break }
        let j = r.lines.search(id).unwrap()
        answers.push(row[j])
      }
      assert_true(t.identify(answers) == Some(["r\{100+i}"]))
    }
  }
  assert_true(panels == 247)
}

///|
test "the 12/13 boundary separates a proven optimum from an upper bound" {
  for k in [12, 13] {
    // Blank or one-hot: the all-zero path must ask all k-1 questions.
    let r = grid_report(
      Array::makei(k, i => Array::makei(k - 1, j => if i == j { 1 } else { 0 })),
    )
    let t = r.verification_trees()[0]
    assert_true(t.worst_questions == k - 1 && t.fixed_questions == k - 1)
    assert_true(t.optimal == (k == 12))
    assert_true(t.lower_bound == (if k == 12 { 11 } else { 4 }))
    assert_true(t.identify(Array::make(k - 1, 0)) == Some(["r\{99+k}"]))
  }
}

///|
test "a branching bound can certify a 256-choice tree including line 32" {
  let r = grid_report(
    Array::makei(256, i => {
      Array::makei(32, j => {
        if j == 0 {
          i / 16
        } else if j == 31 {
          i % 16
        } else {
          4
        }
      })
    }),
  )
  let t = r.verification_trees()[0]
  assert_true(t.lower_bound == 2 && t.worst_questions == 2 && t.optimal)
  assert_true(t.step([0]).unwrap().line_id == Some("L131"))
  assert_true(t.nodes.length() == 273)
  for i in 0..<256 {
    assert_true(t.identify([i / 16, i % 16]) == Some(["r\{100+i}"]))
  }
}

///|
test "depth ties prefer the earliest line even when another label renames the partition" {
  // All first questions leave a two-way split. L102 has exactly the
  // partition of L100 after exchanging the value labels.
  let report = grid_report([[0, 0, 7], [0, 1, 7], [1, 0, 4], [1, 1, 4]])
  let tree = report.verification_trees()[0]
  assert_true(tree.worst_questions == 2 && tree.optimal)
  assert_true(tree.step([]).unwrap().line_id == Some("L100"))
  assert_true(tree.step([0]).unwrap().line_id == Some("L101"))
  assert_true(tree.step([1]).unwrap().line_id == Some("L101"))
  assert_true(tree.identify([1, 0]) == Some(["r102"]))
}
