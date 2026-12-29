///|
/// A quantity that still matches at least one candidate. Children always
/// have larger indices than their parent. Quantities are in ascending order.
#derive(Eq, @json.ToJson)
pub struct AnswerBranch {
  units : Int32
  child : Int32
}

///|
/// A question has a line ID and branches. A leaf instead has all receipt
/// IDs supporting a single normalized choice. Counts refer to choices.
#derive(Eq, @json.ToJson)
pub struct VerificationStep {
  line_id : String?
  remaining : Int32
  branches : Array[AnswerBranch]
  sources : Array[String]
}

///|
/// Ask one question at a time for one disputed parcel at one revision.
/// Entry 0 is the root. The fixed comparison is short_verification_plan.
/// optimal is a guarantee about worst depth, not average time or cost.
#derive(Eq, @json.ToJson)
pub struct VerificationTree {
  parcel_id : String
  revision : Int32
  fixed_questions : Int32
  lower_bound : Int32
  worst_questions : Int32
  optimal : Bool
  nodes : Array[VerificationStep]
}

///|
/// Follow an answer prefix. An unknown quantity or any extra answer
/// past a leaf rejects the whole path. The returned arrays are detached.
pub fn VerificationTree::step(
  self : VerificationTree,
  answers : Array[Int32],
) -> VerificationStep? {
  if self.nodes.is_empty() {
    return None
  }
  let mut index = 0
  for value in answers {
    let parent = index
    for edge in self.nodes[parent].branches {
      if value == edge.units {
        index = edge.child
        break
      }
    }
    if index <= parent || index >= self.nodes.length() {
      return None
    }
  }
  let node = self.nodes[index]
  Some({ ..node, branches: node.branches.copy(), sources: node.sources.copy(), })
}

///|
/// A prefix is insufficient: only a complete root-to-leaf path identifies
/// the agreeing receipt group. This does not confirm a physical shipment.
pub fn VerificationTree::identify(
  self : VerificationTree,
  answers : Array[Int32],
) -> Array[String]? {
  match self.step(answers) {
    Some(node) if node.line_id is None => Some(node.sources)
    _ => None
  }
}

///|
const EXACT_PANEL : Int32 = 12

///|
/// Each column partitions a small panel into one bit mask per quantity.
/// Identical partitions with renamed quantities need only one representative;
/// build in line order and label each bucket by first encounter.
fn question_partitions(rows : Array[Choice]) -> Array[(Int32, Array[Int32])] {
  let out = []
  let seen : Map[Array[Int32], Bool] = Map([])
  for j in 0..<rows[0].units.length() {
    let ids : Map[Int32, Int32] = Map([])
    let masks : Array[Int32] = []
    for i, row in rows {
      let v = row.units[j]
      let group = ids.get_or_default(v, masks.length())
      if group == masks.length() {
        ids[v] = group
        masks.push(0)
      }
      masks[group] = masks[group] | (1 << i)
    }
    if masks.length() > 1 && !seen.contains(masks) {
      seen[masks] = true
      out.push((j, masks))
    }
  }
  out
}

///|
/// Minimize the largest number of remaining questions. Once a line has
/// been answered, it is constant on this subset, so we need no separate
/// "already asked" bit set. A non-split is never a recursive transition.
fn best_split(
  live : Int32,
  parts : Array[(Int32, Array[Int32])],
  memo : Map[Int32, (Int32, Int32)],
) -> (Int32, Int32) {
  if memo.get(live) is Some(found) {
    return found
  }
  let mut depth = EXACT_PANEL + 1
  let mut chosen = -1
  for entry in parts {
    let (column, groups) = entry
    let mut cost = 1
    for mask in groups {
      let child = mask & live
      if child == live {
        cost = depth
        break
      }
      if child != 0 && (child & (child - 1)) != 0 {
        let (below, _) = best_split(child, parts, memo)
        cost = cost.max(1 + below)
        if cost >= depth {
          break
        }
      }
    }
    // Strict improvement keeps the first line on equal worst depth.
    if cost < depth {
      chosen = column
      depth = cost
      if depth == 1 {
        break
      }
    }
  }
  let answer = (depth, chosen)
  memo[live] = answer
  answer
}

///|
/// With d answers, even an adaptive strategy has at most as many leaves
/// as the product of the d largest global line arities: choose any root
/// and apply the same bound to the remaining lines on each branch.
/// Correlations can lower the capacity, never raise it.
fn depth_floor(rows : Array[Choice]) -> Int32 {
  let arity = []
  for j in 0..<rows[0].units.length() {
    let values : Map[Int32, Bool] = Map([])
    for row in rows {
      values[row.units[j]] = true
    }
    arity.push(values.length())
  }
  arity.sort()
  let mut leaves = 1
  for i in 0..<arity.length() {
    // The product before this step is below 256.
    leaves *= arity[arity.length() - 1 - i]
    if leaves >= rows.length() {
      return i + 1
    }
  }
  // Distinct choices are distinguishable by the full set of lines.
  arity.length()
}

///|
/// Never build exponential tables for a large group. Use the question
/// on the fixed list that minimizes the largest immediate bucket; ties
/// retain line order. Some fixed question must still separate two rows.
fn next_split(rows : Array[Choice], fixed : Array[Int32]) -> Int32 {
  if rows.length() <= EXACT_PANEL {
    let live = (1 << rows.length()) - 1
    let (_, column) = best_split(live, question_partitions(rows), Map([]))
    return column
  }
  let mut smallest = rows.length()
  let mut selected = None
  for j in fixed {
    let counts : Map[Int32, Int32] = Map([])
    let mut largest = 0
    for row in rows {
      let v = row.units[j]
      let size = counts.get_or_default(v, 0) + 1
      largest = largest.max(size)
      if largest >= smallest {
        break
      }
      counts[v] = size
    }
    if largest < smallest {
      smallest = largest
      selected = Some(j)
    }
  }
  selected.unwrap()
}

///|
fn group_by_answer(
  rows : Array[Choice],
  column : Int32,
) -> (Map[Int32, Array[Choice]], Array[Int32]) {
  let buckets : Map[Int32, Array[Choice]] = Map([])
  let amounts = []
  for row in rows {
    let value = row.units[column]
    match buckets.get(value) {
      Some(group) => group.push(row)
      None => {
        buckets[value] = [row]
        amounts.push(value)
      }
    }
  }
  (buckets, amounts)
}

///|
/// Can this group be resolved in at most budget questions? Try every
/// nonconstant line, not just the fixed plan. A root works iff every
/// unresolved answer group fits the remaining budget. No subset table
/// here: the caller caps the search at three levels, even for 256 rows.
fn shallow_split(rows : Array[Choice], budget : Int32) -> Int32? {
  for j in 0..<rows[0].units.length() {
    if budget == 1 {
      let seen : Map[Int32, Bool] = Map([])
      for row in rows {
        let x = row.units[j]
        if seen.contains(x) {
          break
        }
        seen[x] = true
      }
      if seen.length() == rows.length() {
        return Some(j)
      }
      continue
    }
    let (buckets, amounts) = group_by_answer(rows, j)
    if amounts.length() <= 1 {
      continue
    }
    let mut fits = true
    for value in amounts {
      let child = buckets[value]
      if child.length() > 1 && shallow_split(child, budget - 1) is None {
        fits = false
        break
      }
    }
    if fits {
      return Some(j)
    }
  }
  None
}

///|
fn build_questions(
  rows : Array[Choice],
  lines : Array[String],
  fixed : Array[Int32],
  nodes : Array[VerificationStep],
  budget : Int32,
) -> Int32 {
  if rows.length() == 1 {
    nodes.push({
      line_id: None,
      remaining: 1,
      branches: [],
      sources: rows[0].sources.copy(),
    })
    return 0
  }
  // Zero requests the original strategy. A bounded attempt starts at
  // a large root, before any node is appended. If no root fits, report
  // an over-budget cost and leave the tree empty. Below a feasible
  // root every child fits, so even an exact small subtree is safe.
  let column = if budget > 0 && rows.length() > EXACT_PANEL {
    match shallow_split(rows, budget) {
      None => return budget + 1
      Some(j) => j
    }
  } else {
    next_split(rows, fixed)
  }
  let (buckets, amounts) = group_by_answer(rows, column)
  amounts.sort()
  let branches = []
  nodes.push({
    line_id: Some(lines[column]),
    remaining: rows.length(),
    branches,
    sources: [],
  })
  let mut worst = 0
  for value in amounts {
    branches.push({ units: value, child: nodes.length(), })
    let below = build_questions(
      buckets[value],
      lines,
      fixed,
      nodes,
      (budget - 1).max(0),
    )
    worst = worst.max(1 + below)
  }
  worst
}

///|
/// Construct adaptive interviews in the same parcel order as the fixed
/// plans. Up to 12 distinct choices, the maximum number of questions is
/// minimum over all adaptive line-quantity interviews. For larger
/// groups, start with balanced fixed questions. Prove or rule out every
/// shorter depth up to three. Keep the original tree on equal depth.
/// No path is longer than the corresponding short fixed list.
pub fn Report::verification_trees(self : Report) -> Array[VerificationTree] {
  let plans = self.short_verification_plan()
  let result = []
  let index : Map[String, Int32] = Map([])
  for i, line in self.lines {
    index[line] = i
  }
  for parcel in self.parcels {
    if parcel.choices.length() <= 1 {
      continue
    }
    let plan = plans[result.length()]
    let fixed = plan.questions.map(q => index[q.line_id])
    let mut nodes = []
    let mut worst_questions = build_questions(
      parcel.choices,
      self.lines,
      fixed,
      nodes,
      0,
    )
    let mut lower_bound = if parcel.choices.length() <= EXACT_PANEL {
      worst_questions
    } else {
      depth_floor(parcel.choices)
    }
    // A failed decision rules out this depth for *all* adaptive trees.
    // Stop as soon as the bounds meet. Never replace an equal-depth tree.
    while lower_bound < worst_questions && lower_bound <= 3 {
      let candidate = []
      let depth = build_questions(
        parcel.choices,
        self.lines,
        fixed,
        candidate,
        lower_bound,
      )
      if depth <= lower_bound {
        nodes = candidate
        worst_questions = depth
        break
      }
      lower_bound += 1
    }
    result.push({
      parcel_id: parcel.parcel_id,
      revision: parcel.revision,
      fixed_questions: fixed.length(),
      lower_bound,
      worst_questions,
      optimal: lower_bound == worst_questions,
      nodes,
    })
  }
  result
}
