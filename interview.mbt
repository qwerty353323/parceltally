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
const EXACT_PARTITIONS : Int32 = 8

///|
/// Depth decisions only: eight levels of a full 256 x 32 matrix.
/// Charge the full submatrix before every visit, including memo hits.
const WIDE_PROOF_CELLS : Int32 = 65_536

///|
/// Try a second exact search only if the depth proof left a gap.
/// A constant line tells us nothing. A renaming of the answers gives the
/// same partition, even after restricting to any subset of the choices.
priv struct PartitionSearch {
  columns : Array[Int32]
  mut remaining : Int32
  rejected : Map[Array[Int32], Int32]
  floor : Array[Int32]
  memo : Map[Array[Int32], (Int32, Int32)]
}

///|
/// Fix one frequent answer per column and follow those answers in a
/// hypothetical interview. A row can leave that path only on a
/// question where it disagrees. Even a missing branch is safe: then
/// every row has already left the path. Bounds for this panel also
/// bound the number removed from ANY subset, with the same defaults.
fn path_removals(partitions : Array[Array[Int32]]) -> Array[Int32] {
  let n = partitions[0].length()
  let width = partitions.length()
  let defaults = []
  let tails = []
  let mut pivot = 0
  for i, column in partitions {
    // Dense labels start at zero. Break ties by scan, not by quantity.
    let counts = Array::make(n, 0)
    let mut best = 0
    for label in column {
      counts[label] += 1
      if counts[label] > counts[best] {
        best = label
      }
    }
    defaults.push(best)
    tails.push(n - counts[best])
    if tails[i] > tails[pivot] {
      pivot = i
    }
  }
  let inside = Array::make(width, 0)
  let single = Array::make(width, 0)
  let mut multiple = 0
  for r in 0..<n {
    let kept = partitions[pivot][r] == defaults[pivot]
    let mut axis = -1
    for i, column in partitions {
      if column[r] != defaults[i] {
        if kept {
          inside[i] += 1
        }
        axis = if axis == -1 { i } else { -2 }
      }
    }
    if axis == -2 {
      multiple += 1
    } else if axis >= 0 {
      single[axis] += 1
    }
  }
  // A prefix of length d either skips the pivot (d other tails)
  // or asks it (its tail plus d-1 other tails inside its bucket).
  // Independently, even giving away all multi-disagreement rows,
  // at most d groups of single disagreements can leave the path.
  let mut asked = tails[pivot]
  let mut skipped = 0
  tails[pivot] = 0
  tails.sort()
  inside.sort()
  single.sort()
  let caps = [0]
  let mut singles_cap = multiple
  for d in 1..<=width {
    let i = width - d
    skipped += tails[i]
    if d > 1 {
      asked += inside[i + 1]
    }
    singles_cap += single[i]
    caps.push(asked.max(skipped).min(singles_cap))
  }
  caps
}

///|
fn PartitionSearch::prepare(rows : Array[Choice]) -> PartitionSearch {
  let columns = []
  let arities = []
  let partitions = []
  let seen : Map[Array[Int32], Bool] = Map([])
  for j in 0..<rows[0].units.length() {
    let labels : Map[Int32, Int32] = Map([])
    let partition = rows.map(row => {
      let units = row.units[j]
      let label = labels.get_or_default(units, labels.length())
      labels[units] = label
      label
    })
    if labels.length() > 1 && !seen.contains(partition) {
      seen[partition] = true
      columns.push(j)
      arities.push(labels.length())
      partitions.push(partition)
    }
  }
  // With a budget of d, try each prefix length. The rows that
  // have not left the path must fit into a suffix tree; its leaves
  // cannot exceed the product of the top "suffix" arities, even
  // if different branches use different questions.
  let removed = path_removals(partitions)
  arities.sort()
  let floor = [0, 0]
  for depth in 1..<=arities.length() {
    let mut capacity = rows.length()
    let mut leaves = 1
    for suffix in 0..<=depth {
      capacity = capacity.min(removed[depth - suffix] + leaves)
      if leaves >= capacity || suffix == depth {
        break
      }
      // Before multiplication leaves < capacity <= 256.
      leaves *= arities[arities.length() - 1 - suffix]
    }
    while floor.length() <= capacity {
      floor.push(depth)
    }
    if capacity == rows.length() {
      break
    }
  }
  {
    columns,
    floor,
    remaining: WIDE_PROOF_CELLS,
    rejected: Map([]),
    memo: Map([]),
  }
}

///|
/// Every reachable group is the intersection of answers on a path.
/// Recording *all* constant answers describes the exact same group:
/// it includes the path constraints, and no member of the group is
/// excluded. -1 is a wildcard, never a quantity. For each subset of
/// constant columns the distinct cells are disjoint, so a choice occurs
/// in at most 2^m cached cells for m representative columns.
fn PartitionSearch::key(
  self : PartitionSearch,
  rows : Array[Choice],
) -> Array[Int32] {
  self.columns.map(j => {
    let first = rows[0].units[j]
    if rows.all(row => row.units[j] == first) {
      first
    } else {
      -1
    }
  })
}

///|
/// Exact minimax for narrow panels only.
fn PartitionSearch::best(
  self : PartitionSearch,
  rows : Array[Choice],
) -> (Int32, Int32) {
  let key = self.key(rows)
  if self.memo.get(key) is Some(hit) {
    return hit
  }
  let mut depth = self.columns.length() + 1
  let mut chosen = -1
  for i, j in self.columns {
    if key[i] != -1 {
      continue
    }
    let (buckets, amounts) = group_by_answer(rows, j)
    let mut cost = 1
    for value in amounts {
      let child = buckets[value]
      if child.length() > 1 {
        // Even a tie would keep the earlier question.
        if 1 + self.floor[child.length()] >= depth {
          cost = depth
          break
        }
        let (below, _) = self.best(child)
        cost = cost.max(1 + below)
        if cost >= depth {
          break
        }
      }
    }
    if cost < depth {
      depth = cost
      chosen = j
      if depth == self.floor[rows.length()] {
        break
      }
    }
  }
  let answer = (depth, chosen)
  self.memo[key] = answer
  answer
}

///|
fn answer_counts(rows : Array[Choice], j : Int32) -> Map[Int32, Int32] {
  let counts : Map[Int32, Int32] = Map([])
  for row in rows {
    let v = row.units[j]
    counts[v] = counts.get_or_default(v, 0) + 1
  }
  counts
}

///|
/// Try one candidate with maximum total agreement with all rows.
/// This is just a way to find a witness in a linear scan. The proof
/// needs an actual alternative differing on each representative alone:
/// any interview for this candidate must ask every such partition.
/// A missed witness says nothing about the optimum.
fn PartitionSearch::all_forced(
  self : PartitionSearch,
  rows : Array[Choice],
) -> Bool {
  let scores = Array::make(rows.length(), 0)
  for j in self.columns {
    let counts = answer_counts(rows, j)
    for i, row in rows {
      scores[i] += counts[row.units[j]]
    }
  }
  let mut pivot = 0
  for i, score in scores {
    if score > scores[pivot] {
      pivot = i
    }
  }
  let needed = Array::make(self.columns.length(), false)
  for other in rows {
    let mut axis = -1
    for p, j in self.columns {
      if rows[pivot].units[j] != other.units[j] {
        if axis != -1 {
          axis = -1
          break
        }
        axis = p
      }
    }
    if axis >= 0 {
      needed[axis] = true
    }
  }
  needed.all(x => x)
}

///|
/// Fix a default answer per line on a binary subpanel. In a tree
/// of depth d record 1 for a deviation, 0 otherwise, padding leaves
/// with zeroes. At each node these bits determine the next branch;
/// leaf paths are prefix-free. Questions may depend on earlier
/// answers, but a path never needs to ask the same line twice.
/// So at most sum(C(d,i), i=0..r) choices deviate on <= r lines.
fn binary_volume_overflow(masks : Array[UInt32], depth : Int32) -> Bool {
  let n = masks.length()
  if n <= depth + 1 {
    return false
  }
  let hist = Array::make(depth + 1, 0)
  for m in masks {
    let r = m.popcnt().min(depth)
    hist[r] += 1
  }
  let mut paths = 1
  let mut layer = 1
  let mut count = hist[0]
  for i in 1..<=depth {
    // Before multiplication, layer <= paths < n <= 256 and d <= 32.
    layer = layer * (depth + 1 - i) / i
    paths += layer
    if paths >= n {
      return false
    }
    count += hist[i]
    if count > paths {
      return true
    }
  }
  false
}

///|
/// On each line keep the two most frequent answers among the choices
/// still present. Discarded choices never vote again. Keep the
/// current leaders on ties. A different scan can give a different
/// subset. Only a proved overflow can reject a depth.
fn PartitionSearch::binary_overflow(
  self : PartitionSearch,
  rows : Array[Choice],
  key : Array[Int32],
  depth : Int32,
  from_end : Bool,
) -> Bool {
  let n = rows.length()
  let ids = Array::makei(n, i => i)
  let masks = Array::make(n, 0U)
  let mut size = n
  for slot in 0..<self.columns.length() {
    let i = if from_end { self.columns.length() - slot - 1 } else { slot }
    if key[i] != -1 {
      continue
    }
    let j = self.columns[i]
    let counts : Map[Int32, Int32] = Map([])
    let mut base = -1
    let mut alt = -1
    let mut first = 0
    let mut second = 0
    for p in 0..<size {
      let v = rows[ids[p]].units[j]
      let freq = counts.get_or_default(v, 0) + 1
      counts[v] = freq
      if v == base {
        first = freq
      } else if freq > first {
        alt = base
        second = first
        base = v
        first = freq
      } else if freq > second {
        alt = v
        second = freq
      }
    }
    if second == 0 {
      continue
    }
    // Compact the index list, not the input. Only survivors count
    // toward the final binary certificate, including on earlier lines.
    let mut keep = 0
    for p in 0..<size {
      let r = ids[p]
      let v = rows[r].units[j]
      if v == alt {
        masks[r] = masks[r] | (1U << i)
      } else if v != base {
        continue
      }
      ids[keep] = r
      keep += 1
    }
    size = keep
    if size <= depth + 1 {
      return false
    }
  }
  let core = if n == size {
    masks
  } else {
    Array::makei(size, t => masks[ids[t]])
  }
  binary_volume_overflow(core, depth) ||
  (size <= 32 && packed_masks_overflow(core, 0U, depth))
}

///|
/// Along the reference path a question removes exactly the rows
/// that disagree on that column. Rows and columns both fit in 32 bits.
/// Keep one specific alternative per column: two different non-reference
/// quantities must not count as a collision.
priv struct PrefixCover {
  misses : Array[UInt32]
  secondary : Array[UInt32]
  cuts : Array[UInt32]
  active : UInt32
  mut remaining : Int32
}

///|
/// Return a superset of possible first questions. Follow reference
/// answers for at most d - 1 questions. A missing branch leaves no
/// survivors; otherwise a single last question must separate those left.
/// Any prefix of length d - 1 can only start with one of its members.
fn PrefixCover::possible_first(
  self : PrefixCover,
  rows : UInt32,
  available : UInt32,
  depth : Int32,
  picked : UInt32,
) -> UInt32 {
  // A short prefix could leave room for an arbitrary first question.
  if rows.popcnt() <= depth + 2 {
    return if depth == 0 { picked } else { self.active }
  }
  // Find a subset with a repeated answer for every possible last
  // question. No witness means no exclusion, not a proof of feasibility.
  let mut pending = rows
  let mut covered = 0U
  let mut seen_base = 0U
  let mut seen_alt = 0U
  let mut last = self.active
  while pending != 0U {
    let i = pending.ctz()
    pending = pending & (pending - 1U)
    let hits = self.misses[i]
    let base = self.active ^ hits
    let alt = self.secondary[i]
    let collision = (seen_base & base) | (seen_alt & alt)
    last = last ^ (last & collision)
    covered = covered | hits
    if last == 0U {
      break
    }
    seen_base = seen_base | base
    seen_alt = seen_alt | alt
  }
  if last != 0U {
    return if depth == 0 { picked } else { self.active }
  }
  if depth == 0 {
    return 0U
  }
  // At least one member of the witness must leave the path. The
  // order of prefix cuts does not affect survivors. Branch on the
  // first selected cut in this list, not on the order of questions.
  let mut choices = covered & available
  let mut free = available
  let mut possible = 0U
  while choices != 0U {
    guard self.remaining > 0 else { return self.active }
    self.remaining -= 1
    let j = choices.ctz()
    let bit = 1U << j
    choices = choices ^ bit
    free = free ^ bit
    let next_rows = rows ^ (rows & self.cuts[j])
    possible = possible |
      self.possible_first(next_rows, free, depth - 1, picked | bit)
    if possible == self.active {
      break
    }
  }
  possible
}

///|
/// Both arrays are local scratch. Put sparse rows first so the
/// witness tends to have fewer covering columns.
fn prefix_exclusions(
  misses : Array[UInt32],
  secondary : Array[UInt32],
  width : Int32,
  depth : Int32,
) -> (Bool, UInt32) {
  let n = misses.length()
  for i in 1..<n {
    let mask = misses[i]
    let alt = secondary[i]
    let mut j = i
    while j > 0 && misses[j - 1].popcnt() > mask.popcnt() {
      misses[j] = misses[j - 1]
      secondary[j] = secondary[j - 1]
      j -= 1
    }
    misses[j] = mask
    secondary[j] = alt
  }
  let cuts = Array::make(width, 0U)
  let mut alive = 0U
  let mut active = 0U
  for r, mask in misses {
    alive = alive | (1U << r)
    active = active | mask
    let mut bits = mask
    while bits != 0U {
      let j = bits.ctz()
      cuts[j] = cuts[j] | (1U << r)
      bits = bits & (bits - 1U)
    }
  }
  // At most one extra cut per cell charged to this proof node.
  let cover : PrefixCover = {
    misses,
    secondary,
    cuts,
    active,
    remaining: n * width,
  }
  let possible = cover.possible_first(alive, active, depth - 1, 0U)
  (possible == 0U, active ^ possible)
}

///|
/// Try to disprove a depth on just a few of the remaining choices.
/// A column's reference answer only needs to be fixed, not correct
/// or even a majority. Pairwise cancellation favors frequent answers.
/// Return a depth rejection and a mask of impossible first questions.
/// One bit per column in a row mask; one bit per row in excluded.
fn PartitionSearch::prune_questions(
  self : PartitionSearch,
  rows : Array[Choice],
  key : Array[Int32],
  depth : Int32,
) -> (Bool, UInt32) {
  let n = rows.length()
  if depth < 2 || n <= depth + 1 {
    return (false, 0U)
  }
  // A row mask still has at most 32 bits; a mask of rows would not.
  if n > 32 {
    return (self.binary_overflow(rows, key, depth, true), 0U)
  }
  let misses = Array::make(n, 0U)
  let secondary = Array::make(n, 0U)
  let mut excluded = 0U
  for i, j in self.columns {
    if key[i] != -1 {
      continue
    }
    let mut base = 0
    let mut lead = 0
    for row in rows {
      if lead == 0 {
        base = row.units[j]
      }
      lead += if row.units[j] == base { 1 } else { -1 }
    }
    let mut alt = -1
    let mut weight = 0
    for r, row in rows {
      let amount = row.units[j]
      if amount != base {
        misses[r] = misses[r] | (1U << i)
        if weight == 0 {
          alt = amount
        }
        weight += if amount == alt { 1 } else { -1 }
      }
    }
    for r, row in rows {
      let amount = row.units[j]
      if amount == alt {
        secondary[r] = secondary[r] | (1U << i)
      } else if amount != base {
        excluded = excluded | (1U << r)
      }
    }
  }
  if packed_masks_overflow(misses, excluded, depth) {
    return (true, 0U)
  }
  // Count a binary panel directly. Only try both scan directions
  // for small panels with conflicting alternative answers.
  let binary = if n <= 2 * depth {
    false
  } else if excluded == 0U {
    binary_volume_overflow(misses, depth)
  } else {
    self.binary_overflow(rows, key, depth, true) ||
    self.binary_overflow(rows, key, depth, false)
  }
  if binary {
    return (true, 0U)
  }
  prefix_exclusions(misses, secondary, self.columns.length(), depth)
}

///|
fn packed_masks_overflow(
  misses : Array[UInt32],
  excluded : UInt32,
  depth : Int32,
) -> Bool {
  let n = misses.length()
  // Prefer rows with few disagreements. Both scans are independent;
  // neither may carry rows into the other's count.
  for rev in 0..<2 {
    let mut used = 0U
    let mut once = 0U
    let mut twice = 0U
    let mut one = 0
    let mut two = 0
    for pass in 0..<2 {
      for slot in 0..<n {
        let r = if rev == 0 { slot } else { n - slot - 1 }
        let mask = misses[r]
        if (mask.popcnt() <= 1) != (pass == 0) {
          continue
        }
        if (used & mask) == 0U {
          used = used | mask
          one += 1
        }
        if (twice & mask) == 0U && (excluded & (1U << r)) == 0U {
          twice = twice | (once & mask)
          once = once | mask
          two += 1
        }
      }
    }
    // Along the reference path each question removes at most one
    // packed row, or two in the binary packing. The final question
    // on that binary subpanel can distinguish at most two survivors.
    if one > depth + 1 || two > 2 * depth {
      return true
    }
  }
  false
}

///|
priv enum DepthProof {
  Fits
  TooDeep(Array[Int32])
  Exhausted
}

///|
/// Wide panels: decide a single depth rather than optimizing every child.
/// A branch that exceeds its leaf capacity rules out the whole question.
/// Reuse a successful witness at larger depths; reuse an exhaustive
/// rejection at smaller depths. An interruption is neither.
/// Never overwrite a witness with a failed or looser one.
fn PartitionSearch::prove(
  self : PartitionSearch,
  rows : Array[Choice],
  depth : Int32,
) -> DepthProof {
  let charge = rows.length() * self.columns.length()
  guard charge <= self.remaining else { return Exhausted }
  self.remaining -= charge
  let key = self.key(rows)
  if self.memo.get(key) is Some((limit, _)) && limit <= depth {
    return Fits
  }
  if self.rejected.get(key) is Some(limit) && depth <= limit {
    return TooDeep(key)
  }
  let (impossible, skip) = self.prune_questions(rows, key, depth)
  if impossible {
    self.rejected[key] = depth
    return TooDeep(key)
  }
  let mut blocked = skip
  for i, j in self.columns {
    if key[i] != -1 || (blocked & (1U << i)) != 0U {
      continue
    }
    let (buckets, amounts) = group_by_answer(rows, j)
    if amounts.any(v => self.floor[buckets[v].length()] >= depth) {
      continue
    }
    // Try the largest answer first; ties follow source order.
    let mut largest = 0
    for p, v in amounts {
      if buckets[v].length() > buckets[amounts[largest]].length() {
        largest = p
      }
    }
    let head = amounts[largest]
    amounts[largest] = amounts[0]
    amounts[0] = head
    let mut fits = true
    for value in amounts {
      let child = buckets[value]
      if child.length() > 1 {
        match self.prove(child, depth - 1) {
          Exhausted => return Exhausted
          TooDeep(child_key) => {
            // A failed group would stay together in one branch of
            // any question it answers identically. The same depth
            // cannot work for a superset of that group either.
            for col, value in child_key {
              if value != -1 {
                blocked = blocked | (1U << col)
              }
            }
            fits = false
            break
          }
          Fits => ()
        }
      }
    }
    if fits {
      self.memo[key] = (depth, j)
      return Fits
    }
  }
  self.rejected[key] = depth
  TooDeep(key)
}

///|
/// Search only the gap between the proven floor and the existing tree.
/// An interrupted proof rules out nothing, even at the last depth.
fn PartitionSearch::minimum(
  self : PartitionSearch,
  rows : Array[Choice],
  lower : Int32,
  upper : Int32,
) -> Int32? {
  if self.columns.length() <= EXACT_PARTITIONS {
    let (cost, _) = self.best(rows)
    return Some(cost)
  }
  if upper == self.columns.length() && self.all_forced(rows) {
    return Some(upper)
  }
  let start = lower.max(self.floor[rows.length()])
  for depth in start..<upper {
    match self.prove(rows, depth) {
      Exhausted => return None
      Fits => return Some(depth)
      TooDeep(_) => continue
    }
  }
  Some(upper)
}

///|
priv enum InterviewMode {
  Balanced
  Limited(Int32)
  Partitioned(PartitionSearch)
}

///|
fn build_questions(
  rows : Array[Choice],
  lines : Array[String],
  fixed : Array[Int32],
  nodes : Array[VerificationStep],
  mode : InterviewMode,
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
  // No node is appended before the bounded root is known to fit.
  // Below it every child fits, including exact small subtrees.
  let (column, next) = match mode {
    Limited(budget) if rows.length() > EXACT_PANEL =>
      match shallow_split(rows, budget) {
        None => return budget + 1
        Some(j) => (j, Limited(budget - 1))
      }
    Partitioned(panel) => {
      // The successful proof cached every selected branch. Reconstruct
      // from that witness only, even when the last credit was used.
      let (_, j) = panel.memo[panel.key(rows)]
      (j, mode)
    }
    _ => (next_split(rows, fixed), Balanced)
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
    let below = build_questions(buckets[value], lines, fixed, nodes, next)
    worst = worst.max(1 + below)
  }
  worst
}

///|
/// Construct adaptive interviews in the same parcel order as the fixed
/// plans. Up to 12 distinct choices, the maximum number of questions is
/// minimum over all adaptive line-quantity interviews. For larger
/// groups, start with balanced fixed questions. Prove or rule out every
/// shorter depth up to three. Also solve any depth when there are at
/// most eight distinct nonconstant answer partitions. On wider groups
/// accept only complete proofs within a deterministic budget. Retain ties.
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
      Balanced,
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
        Limited(lower_bound),
      )
      if depth <= lower_bound {
        nodes = candidate
        worst_questions = depth
        break
      }
      lower_bound += 1
    }
    // Do not touch the original bounds or nodes on an incomplete search.
    if lower_bound < worst_questions {
      let panel = PartitionSearch::prepare(parcel.choices)
      if panel.minimum(parcel.choices, lower_bound, worst_questions)
        is Some(minimum) {
        if minimum < worst_questions {
          let candidate = []
          worst_questions = build_questions(
            parcel.choices,
            self.lines,
            fixed,
            candidate,
            Partitioned(panel),
          )
          nodes = candidate
        }
        lower_bound = minimum
      }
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
