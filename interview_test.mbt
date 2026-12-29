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
test "the blank choice proves every question necessary beyond the small-panel cutoff" {
  for k in [12, 13] {
    // Blank or one-hot: the all-zero path must ask all k-1 questions.
    let r = grid_report(
      Array::makei(k, i => Array::makei(k - 1, j => if i == j { 1 } else { 0 })),
    )
    let t = r.verification_trees()[0]
    assert_true(t.worst_questions == k - 1 && t.fixed_questions == k - 1)
    assert_true(t.optimal && t.lower_bound == k - 1)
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

///|
/// Replay all receipt groups, not just the new root choice.
fn verify_shallow(
  rows : Array[Array[Int32]],
  height : Int32,
) -> @parceltally.VerificationTree raise {
  verify_tree(rows, height, rows[0].length())
}

///|
fn verify_tree(
  rows : Array[Array[Int32]],
  height : Int32,
  fixed : Int32,
) -> @parceltally.VerificationTree raise {
  let report = grid_report(rows)
  let tree = report.verification_trees()[0]
  assert_true(tree.optimal && tree.lower_bound == height)
  assert_true(tree.worst_questions == height && tree.fixed_questions == fixed)
  for i, row in rows {
    let answers = []
    for _ in 0..<height {
      guard tree.step(answers).unwrap().line_id is Some(id) else { break }
      answers.push(row[report.lines.search(id).unwrap()])
    }
    assert_true(tree.identify(answers) == Some(["r\{100+i}"]))
  }
  tree
}

///|
test "thirteen choices: a less balanced first question saves a whole level" {
  // Worst depths by first question: 4, 4, 3, 3. The first column
  // minimizes the immediate bucket size (5 vs 8, 7, 7), not the depth.
  let tree = verify_shallow(
    [
      [0, 1, 1, 0],
      [0, 2, 0, 1],
      [0, 2, 1, 1],
      [1, 0, 1, 1],
      [1, 1, 0, 0],
      [1, 1, 1, 1],
      [1, 2, 0, 1],
      [1, 2, 1, 0],
      [2, 0, 0, 0],
      [2, 2, 0, 0],
      [2, 2, 0, 1],
      [2, 2, 1, 0],
      [2, 2, 1, 1],
    ],
    3,
  )
  assert_true(tree.step([]).unwrap().line_id == Some("L102"))
}

///|
test "thirteen choices: different second questions after a shared root" {
  // No single line has more than four values. Asking L101 makes each
  // branch distinguishable by a single further (branch-specific) line.
  let tree = verify_shallow(
    [
      [0, 1, 1],
      [0, 1, 3],
      [0, 2, 3],
      [0, 3, 1],
      [1, 2, 0],
      [1, 3, 3],
      [2, 0, 3],
      [2, 2, 1],
      [2, 3, 1],
      [3, 0, 0],
      [3, 1, 0],
      [3, 2, 2],
      [3, 3, 1],
    ],
    2,
  )
  assert_true(tree.step([]).unwrap().line_id == Some("L101"))
}

///|
test "an infeasible third level tightens the bound, preserving the old root" {
  // The three largest arities allow 3 * 3 * 2 leaves. Still, each
  // candidate first question has a child that needs three more questions.
  let tree = verify_shallow(
    [
      [0, 0, 1, 0],
      [0, 1, 0, 0],
      [0, 1, 1, 0],
      [0, 2, 0, 1],
      [1, 0, 0, 1],
      [1, 0, 1, 0],
      [1, 1, 0, 0],
      [1, 1, 0, 1],
      [1, 1, 1, 1],
      [1, 2, 1, 0],
      [2, 0, 0, 0],
      [2, 0, 1, 1],
      [2, 1, 0, 1],
    ],
    4,
  )
  assert_true(tree.step([]).unwrap().line_id == Some("L100"))
}

///|
test "a routing line outside the fixed list resolves 256 choices in two questions" {
  // The last line names the group. Only that group's own line varies
  // within it; every fixed solution needs those 17 lines. An adaptive
  // solution asks for the group first, then just its own quantity.
  let rows = Array::makei(256, i => {
    Array::makei(18, j => {
      if j == 17 {
        i % 17
      } else if j == i % 17 {
        1 + i / 17
      } else {
        0
      }
    })
  })
  let report = grid_report(rows)
  let fixed = report.short_verification_plan()[0]
  assert_true(fixed.questions.length() == 17)
  assert_false(fixed.questions.any(q => q.line_id == "L117"))
  let tree = report.verification_trees()[0]
  assert_true(
    tree.optimal && tree.lower_bound == 2 && tree.worst_questions == 2,
  )
  assert_true(tree.fixed_questions == 17)
  assert_true(tree.step([]).unwrap().line_id == Some("L117"))
  for i in 0..<256 {
    let group = i % 17
    let line = "L\{100+group}"
    assert_true(tree.step([group]).unwrap().line_id == Some(line))
    assert_true(tree.identify([group, 1 + i / 17]) == Some(["r\{100+i}"]))
  }
}

///|
test "less balanced first split wins even when four questions are necessary" {
  // The 6/7 split on L102 leaves seven choices needing four more
  // questions. L100 splits 8/5; both sides need only three more.
  let t = verify_shallow(
    [
      [0, 0, 0, 0, 1],
      [0, 0, 1, 0, 1],
      [0, 0, 1, 1, 0],
      [0, 0, 1, 1, 1],
      [0, 1, 0, 0, 0],
      [0, 1, 0, 0, 1],
      [0, 1, 1, 1, 0],
      [0, 1, 1, 1, 1],
      [1, 0, 0, 0, 0],
      [1, 0, 0, 0, 1],
      [1, 0, 1, 0, 1],
      [1, 0, 1, 1, 1],
      [1, 1, 0, 0, 0],
    ],
    4,
  )
  assert_true(t.step([]).unwrap().line_id == Some("L100"))
}

///|
test "renaming quantities preserves a forced path across the eight-partition cutoff" {
  // Three tag bits and a blank-or-singleton suffix. On a blank row
  // the three bits and every suffix question are necessary. Renaming
  // or complementing a bit does not create an extra partition.
  for width in [8, 9] {
    let rows = Array::makei(8 * (width - 2), i => {
      Array::makei(32, j => {
        if j == 31 {
          if i / 8 == width - 3 {
            1
          } else {
            0
          }
        } else if j < 3 {
          (i >> j) & 1
        } else if j < width - 1 {
          if i / 8 == j - 2 {
            1
          } else {
            0
          }
        } else if j % 2 == 0 {
          9
        } else if i % 2 == 1 {
          3
        } else {
          1000000
        }
      })
    })
    let report = grid_report(rows)
    let tree = report.verification_trees()[0]
    assert_true(tree.worst_questions == width && tree.fixed_questions == width)
    assert_true(tree.optimal && tree.lower_bound == width)
    for i, row in rows {
      let answers = []
      for _ in 0..<width {
        guard tree.step(answers).unwrap().line_id is Some(id) else { break }
        answers.push(row[report.lines.search(id).unwrap()])
      }
      assert_true(tree.identify(answers) == Some(["r\{100+i}"]))
    }
  }
}

///|
test "256 choices: certify six without replacing the equally deep original tree" {
  // Three base-four digits and a blank or one of three extra items.
  // Every blank needs all six answers. The arity bound alone gives five.
  let rows = Array::makei(256, i => {
    Array::makei(6, j => {
      if j < 3 {
        if i / 64 == j + 1 {
          1
        } else {
          0
        }
      } else {
        (i >> ((j - 3) * 2)) & 3
      }
    })
  })
  let t = verify_shallow(rows, 6)
  assert_true(t.step([]).unwrap().line_id == Some("L103"))
}

///|
test "one missing choice can change whether four questions suffice" {
  // Every panel has 13 rows: three binary questions cannot suffice;
  // all five columns always suffice. Decide height four independently.
  let codes = [1, 3, 5, 6, 7, 8, 9, 14, 15, 16, 17, 21, 23, 24]
  let mut four = 0
  for missing in codes {
    let rows = codes
      .filter(x => x != missing)
      .map(x => Array::makei(5, j => (x >> j) & 1))
    let possible = can_interview(rows, 4)
    if possible {
      four += 1
    }
    let expected = if possible { 4 } else { 5 }
    let t = grid_report(rows).verification_trees()[0]
    assert_true(
      t.optimal && t.lower_bound == expected && t.worst_questions == expected,
    )
  }
  assert_true(four == 6)
}

///|
test "nine partitions: a complete proof cuts the worst path from six to five" {
  // Each code describes the nine quantities from least to most
  // significant bit. Four binary answers can distinguish only 16 rows.
  let codes = [
    31, 38, 500, 187, 85, 349, 283, 502, 446, 415, 25, 55, 92, 80, 330, 314, 111,
    79, 318, 182, 367, 74, 273, 172, 230, 334, 94, 34, 44, 30, 374,
  ]
  let rows = codes.map(x => Array::makei(9, j => (x >> j) & 1))
  let t = verify_tree(rows, 5, 7)
  assert_true(t.step([]).unwrap().line_id == Some("L105"))
  // Seven rare answers on one line leave the original 31 binary
  // choices intact. The same first question still works.
  // The shared verifier must identify all 38 sources.
  for value in 2..<=8 {
    let extra = rows[0].copy()
    extra[0] = value
    rows.push(extra)
  }
  let extended = verify_tree(rows, 5, 7)
  assert_true(extended.step([]).unwrap().line_id == Some("L105"))
}

///|
test "an impossible four-question interview keeps the five-question witness" {
  // For 16 candidates a binary root would have to split 8:8. None does.
  let codes = [
    488, 27, 720, 373, 728, 529, 673, 917, 664, 553, 872, 586, 213, 716, 254, 576,
  ]
  let rows = codes.map(x => Array::makei(10, j => (x >> j) & 1))
  for j in 0..<10 {
    assert_true(rows.filter(r => r[j] == 1).length() != 8)
  }
  let t = verify_tree(rows, 5, 6)
  assert_true(t.step([]).unwrap().line_id == Some("L103"))
}

///|
test "all 256 paths fit exactly in the wide search allowance" {
  // Four low bits, seven group indicators and two conditional bits
  // suffice as a fixed checklist. Three later group bits allow a
  // balanced interview. The last 16 singleton columns are distinct.
  // Eight levels x 256 rows x 32 partitions use the final credit.
  let rows = Array::makei(256, i => {
    Array::makei(32, j => {
      if j < 4 {
        (i >> j) & 1
      } else if j < 11 {
        if i >> 5 == j - 3 {
          1
        } else {
          0
        }
      } else if j < 13 {
        if i >> 7 == j - 11 {
          (i >> 4) & 1
        } else {
          0
        }
      } else if j < 16 {
        (i >> (j - 8)) & 1
      } else if i == j - 16 {
        1
      } else {
        0
      }
    })
  })
  let t = verify_tree(rows, 8, 13)
  assert_true(t.nodes.length() == 511)
}

///|
test "even without a blank choice the last singleton cannot be guessed early" {
  // No pair differs on just one line, but each zero answer removes
  // only one choice. The original 15-question witness is now tight.
  let rows = Array::makei(16, i => {
    Array::makei(16, j => if i == j { 1 } else { 0 })
  })
  let t = verify_tree(rows, 15, 15)
  assert_true(t.step([]).unwrap().line_id == Some("L100"))
  assert_true(t.identify(Array::make(15, 0)) == Some(["r115"]))
}

///|
test "a route and a single marked line both have to be resolved" {
  // For every route there are the same 15 marks. Without the route
  // two receipts for any mark agree. Even knowing it costs 14 more.
  let rows = Array::makei(90, i => {
    Array::makei(16, j => {
      if j == 0 {
        i / 15
      } else if j == i % 15 + 1 {
        1
      } else {
        0
      }
    })
  })
  ignore(verify_tree(rows, 15, 15))
}

///|
test "multiple quantities on any one of 32 lines force the last question" {
  // No questions outside those 32. Even if the marked line can
  // be inferred, eight possible quantities still need an answer.
  let rows = Array::makei(256, i => {
    Array::makei(32, j => if i / 8 == j { 1 + i % 8 } else { 0 })
  })
  ignore(verify_tree(rows, 32, 32))
}

///|
test "extra receipts cannot erase a hard singleton subpanel" {
  let rows = Array::makei(13, i => {
    Array::makei(13, j => if i == j { 1 } else { 0 })
  })
  for first in [9, 4, 0] {
    rows.push(
      Array::makei(13, j => if j == first || j == first + 1 { 1 } else { 0 }),
    )
  }
  ignore(verify_tree(rows, 12, 12))
}

///|
test "adjacent pairs and a cancellation: leave room for the last binary answer" {
  // After 15 zero answers at least 33 - 2*15 = 3 choices remain,
  // too many for one binary question. The 17-level tree attains it.
  let rows = Array::makei(33, i => {
    Array::makei(32, j => {
      if i < 32 && (j == i || j == (i + 1) % 32) {
        1
      } else {
        0
      }
    })
  })
  ignore(verify_tree(rows, 17, 22))
}

///|
test "two marked lines: 14 questions have too few paths for 120 choices" {
  // At most two positive answers per path. Even adaptive questions
  // give only 1 + 14 + 91 = 106 paths, fewer than C(16,2) = 120.
  let rows = []
  for i in 0..<16 {
    for j in 0..<i {
      rows.push(Array::makei(16, k => if k == i || k == j { 1 } else { 0 }))
    }
  }
  let t = verify_tree(rows, 15, 15)
  assert_true(t.fixed_questions == 15 && t.nodes.length() == 239)
  assert_true(t.step([]).unwrap().line_id == Some("L100"))
}

///|
test "two extra quantities do not cost an eighth question on a fourteen-line ring" {
  // The original 14 adjacent pairs already require seven questions.
  // Two more choices have a distinct answer on line 6.
  let rows = Array::makei(14, i => {
    Array::makei(14, j => if j == i || j == (i + 1) % 14 { 1 } else { 0 })
  })
  for k in 1..<=2 {
    let extra = Array::make(14, 0)
    extra[k] = 1
    extra[6] = k + 1
    rows.push(extra)
  }
  ignore(verify_tree(rows, 7, 10))
  // Assign fresh receipt IDs in stride-three order. This changes who
  // enters each greedy packing without changing the optimum.
  let mixed = Array::makei(16, i => rows[(3 * i + 2) % 16])
  ignore(verify_tree(mixed, 7, 10))
}

///|
test "a third answer cannot count toward a binary packing" {
  // Along the blank path, six different singletons force six questions.
  // Line 4 also permits quantity 2. Keeping that row in a binary
  // certificate can falsely rule out the feasible six-level tree.
  let rows = [
    [0, 0, 0, 0, 0, 1, 0, 0, 1],
    [0, 0, 0, 1, 0, 0, 0, 0, 0],
    [0, 0, 0, 1, 0, 0, 0, 1, 0],
    [0, 0, 0, 0, 1, 0, 0, 0, 0],
    [0, 0, 0, 0, 0, 0, 1, 0, 0],
    [0, 1, 0, 0, 0, 0, 0, 0, 0],
    [0, 0, 0, 0, 0, 0, 1, 0, 1],
    [1, 0, 0, 0, 0, 0, 0, 0, 0],
    [1, 0, 0, 0, 0, 0, 0, 1, 0],
    [0, 0, 0, 0, 2, 0, 0, 0, 1],
    [0, 0, 0, 0, 0, 0, 0, 0, 0],
    [0, 1, 1, 0, 0, 0, 0, 0, 0],
    [0, 0, 0, 0, 0, 1, 0, 0, 0],
  ]
  ignore(verify_tree(rows, 6, 9))
}

///|
test "complementary packings close a proof without changing its height" {
  // Each bit is one line. Neither scan order alone certifies this panel
  // within the same work allowance.
  let codes = [33, 68, 288, 2048, 4096, 2, 16, 1280, 513, 72, 1152, 1344, 4]
  let rows = codes.map(x => Array::makei(13, j => (x >> j) & 1))
  ignore(verify_tree(rows, 8, 9))
}

///|
test "a subgroup with just one extra candidate can still exclude a depth" {
  let rows = []
  for j in 1..<=8 {
    for tag in 0..<=1 {
      let row = Array::make(9, 0)
      if j == 4 && tag == 1 {
        row[3] = 2
      } else {
        row[0] = tag
        row[j] = 1
      }
      rows.push(row)
    }
  }
  ignore(verify_tree(rows, 8, 8))
}

///|
test "an unfinished proof leaves the original interval and witness intact" {
  // One even and one odd line. The two sets of six possibilities
  // require five questions each in the worst case. The bounded
  // search may only report what it actually proved.
  let rows = []
  for i in 0..<6 {
    for j in 0..<6 {
      rows.push(
        Array::makei(12, k => if k == 2 * i || k == 2 * j + 1 { 1 } else { 0 }),
      )
    }
  }
  let t = grid_report(rows).verification_trees()[0]
  assert_true(!t.optimal && t.lower_bound == 6 && t.worst_questions == 10)
  assert_true(t.fixed_questions == 10 && t.nodes.length() == 71)
  assert_true(t.step([]).unwrap().line_id == Some("L100"))
}

///|
test "three exceptional lines: the reference can be a nonzero quantity" {
  // 220 choices. A depth-10 tree can only have 1+10+45+120 paths
  // with at most three deviations. Asking eleven lines suffices.
  let rows = []
  for i in 0..<12 {
    for j in 0..<i {
      for k in 0..<j {
        rows.push(
          Array::makei(12, p => {
            if p == i || p == j || p == k {
              0
            } else {
              1000000
            }
          }),
        )
      }
    }
  }
  ignore(verify_tree(rows, 11, 11))
}

///|
test "two unusual quantities: six questions suffice instead of eight" {
  // Quantity 2 is possible on lines 101 and 110. A binary witness
  // is only a lower bound; the tree must still identify every row.
  let rows = [
    [0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0],
    [0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 2, 0, 0],
    [0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    [0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 1, 0],
    [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1],
    [0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 1, 0],
    [0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    [0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 1, 0, 0],
    [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0],
    [0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    [0, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    [0, 0, 0, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0],
    [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0],
    [0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 1, 0],
    [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 0, 0],
    [0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1],
  ]
  ignore(verify_tree(rows, 6, 10))
}

///|
test "ruling out the first three lines saves a seventh question" {
  // If the first question is L100, L101, L102 or L108, the best
  // remaining tree needs six more levels. L103 needs only five.
  let rows = [
    [0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0],
    [0, 0, 0, 0, 0, 0, 0, 1, 0, 1, 0, 0, 0],
    [0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    [0, 0, 0, 2, 0, 1, 0, 0, 1, 0, 0, 0, 0],
    [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0],
    [0, 1, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0],
    [0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 0],
    [0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0],
    [0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1],
    [0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0],
    [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 0],
    [0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 1, 0],
    [0, 0, 0, 0, 0, 0, 1, 0, 0, 1, 0, 0, 0],
  ]
  let t = verify_tree(rows, 6, 10)
  assert_true(t.step([]).unwrap().line_id == Some("L103"))
  // A one-to-one relabeling preserves the answer partitions.
  let relabeled = rows.map(row => row.map(v => 1000000 - v))
  ignore(verify_tree(relabeled, 6, 10))
}

///|
test "changing the first line avoids an eighth question" {
  // The old root L110 and the first line L100 both require eight
  // levels. Every other first line admits a seven-level tree.
  let rows = [
    [0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 1],
    [0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0],
    [0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 1],
    [0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 1, 0],
    [0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0],
    [0, 1, 2, 0, 0, 0, 0, 0, 1, 0, 0, 0],
    [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1],
    [0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0],
    [0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0],
    [0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0],
    [0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0],
    [0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0],
    [0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 1],
  ]
  let t = verify_tree(rows, 7, 8)
  assert_true(t.step([]).unwrap().line_id == Some("L101"))
}

///|
test "a partial prefix exclusion can close a seven-level proof" {
  // One bit per line. The entry on line L104 is the only third quantity.
  let codes = [
    4128, 144, 4096, 132, 2056, 288, 3074, 2120, 1538, 768, 12, 208, 4129, 257, 1536,
    4, 4116, 18,
  ]
  let rows = codes.map(x => Array::makei(13, j => (x >> j) & 1))
  rows[16][4] = 2
  ignore(verify_tree(rows, 7, 10))
}

///|
test "reusing a failed group closes the bound on sparse binary receipts" {
  // One bit per line. The initial tree is already shortest. Only its certificate changes.
  let codes = [
    8448, 12, 3, 34, 1536, 80, 514, 72, 8208, 20480, 33, 2080, 2056, 4104, 768, 2048,
    1152, 10, 8704,
  ]
  let rows = codes.map(x => Array::makei(15, j => (x >> j) & 1))
  ignore(verify_tree(rows, 8, 10))
}

///|
test "only the thirty-second line can start the five-question tree" {
  // One bit per receipt. Asking any of the 31 pair questions first
  // needs at least six levels. The last column uses the top mask bit.
  let cols = [
    10, 272, 640, 16386, 12288, 80, 1032, 24, 576, 40, 32896, 2056, 16896, 8704,
    34816, 36, 2052, 514, 18432, 2050, 20, 2112, 4128, 32784, 18, 520, 20480, 1028,
    4104, 16400, 1056, 29262,
  ]
  let rows = Array::makei(16, i => cols.map(c => (c >> i) & 1))
  let t = verify_tree(rows, 5, 12)
  assert_true(t.step([]).unwrap().line_id == Some("L131"))
}
