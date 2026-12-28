///|
/// Each mask is a pair of candidates: set bits are lines that separate them.
/// Search by increasing line index. At entry, only the first count masks
/// still need a hit. Swaps within that prefix leave its multiset intact, so
/// a failed branch needs neither an undo log nor a fresh array.
fn question_cover(
  pairs : Array[UInt32],
  count : Int32,
  free : UInt32,
  left : Int32,
) -> UInt32 {
  if left == 1 {
    let mut common = free
    for j in 0..<count {
      common = common & pairs[j]
      if common == 0U {
        return 0U
      }
    }
    return 1U << common.ctz()
  }
  let mut available = free
  while available.popcnt() >= left {
    let pick = 1U << available.ctz()
    available = available & (available - 1U)
    let mut pending = 0
    let mut possible = true
    for j in 0..<count {
      let pair = pairs[j]
      if (pair & pick) != 0U {
        continue
      }
      if (pair & available) == 0U {
        possible = false
        break
      }
      pairs[j] = pairs[pending]
      pairs[pending] = pair
      pending += 1
    }
    if !possible || pending == count {
      continue
    }
    if pending == 0 {
      return pick
    }
    let tail = question_cover(pairs, pending, available, left - 1)
    if tail != 0U {
      return pick | tail
    }
  }
  0U
}

///|
/// Zero means keep the old plan, including its exact witnesses on ties.
fn shorter_lines(parcel : Parcel, bound : Int32, budget : Int32?) -> UInt32 {
  if bound <= 1 || budget == Some(0) {
    return 0U
  }
  let rows = parcel.choices
  let patterns : Map[Array[Int32], Bool] = Map([])
  let width = rows[0].units.length()
  let counts = Array::make(width, 0)
  let mut varying = 0
  for j in 0..<width {
    // Renaming quantities preserves which pairs they distinguish. Only
    // the earliest line of an identical partition can win a new tie.
    let labels : Map[Int32, Int32] = Map([])
    let pattern = rows.map(row => {
      let value = row.units[j]
      let id = labels.get_or_default(value, labels.length())
      labels[value] = id
      id
    })
    let n = labels.length()
    if n == rows.length() {
      return 1U << j
    }
    if n > 1 {
      varying += 1
      if !patterns.contains(pattern) {
        patterns[pattern] = true
        counts[j] = n
      }
    }
  }
  if patterns.length() <= bound {
    // Reverse deletion already kept every distinct useful partition.
    return 0U
  }
  let limit = match budget {
    Some(cap) => (bound - 1).min(cap)
    None =>
      if rows.length() <= 8 || varying <= 8 {
        bound - 1
      } else {
        (bound - 1).min(4)
      }
  }
  if limit < 2 {
    return 0U
  }
  // At size d, the remaining d-1 questions cannot encode more
  // tuples than the product of the d-1 largest partition sizes.
  // This upper bound may count the chosen line again. That makes
  // it conservative; actual uniqueness is still checked below.
  let ranked = counts.copy()
  ranked.sort()
  let pairs : Array[UInt32] = []
  let mut rest = 1
  for size in 2..<=limit {
    rest = (rest * ranked[width + 1 - size]).min(rows.length())
    let mut usable = 0U
    for j, count in counts {
      if count * rest >= rows.length() {
        usable = usable | (1U << j)
      }
    }
    let available = usable.popcnt()
    if available < size {
      continue
    }
    if available == size {
      // Only one possible tuple. The bound alone cannot prove that it
      // works: the quantities on different lines can be correlated.
      let keep = Array::makei(width, i => (usable & (1U << i)) != 0U)
      if indistinguishable(parcel, keep) is None {
        return usable
      }
      continue
    }
    // Only materialize pair masks if there is a choice to search.
    if pairs.is_empty() {
      for b in 1..<rows.length() {
        for a in 0..<b {
          let mut mask = 0U
          for j, value in rows[a].units {
            if value != rows[b].units[j] {
              mask = mask | (1U << j)
            }
          }
          pairs.push(mask)
        }
      }
    }
    let hit = question_cover(pairs, pairs.length(), usable, size)
    if hit != 0U {
      return hit
    }
  }
  0U
}

///|
/// Ask fewer questions per disputed parcel when possible. With at most
/// eight distinct choices OR eight varying lines the result is shortest.
/// Otherwise search through four questions, falling back to the original
/// plan. Equal lengths always keep the original questions and witnesses.
/// This opt-in search can use one 32-bit mask per pair (at most 32,640).
pub fn Report::short_verification_plan(
  self : Report,
) -> Array[VerificationPlan] {
  self.search_verification_plans(None)
}

///|
/// A fixed checklist budget per disputed parcel, not the whole order.
/// An over-budget result names the first parcel that cannot fit.
#derive(Eq, @json.ToJson)
pub(all) enum VerificationLimit {
  InvalidQuestionLimit(Int32)
  OverQuestionLimit(String)
}

///|
/// Return shortest fixed checklists if every disputed parcel can be
/// distinguished within max_per_parcel (0..=5). No partial plans.
/// A tied default checklist retains its original witnesses.
pub fn Report::verification_plan_within(
  self : Report,
  max_per_parcel~ : Int32,
) -> Result[Array[VerificationPlan], VerificationLimit] {
  if max_per_parcel < 0 || max_per_parcel > 5 {
    return Err(InvalidQuestionLimit(max_per_parcel))
  }
  let plans = self.search_verification_plans(Some(max_per_parcel))
  for plan in plans {
    if plan.questions.length() > max_per_parcel {
      return Err(OverQuestionLimit(plan.parcel_id))
    }
  }
  Ok(plans)
}

///|
fn Report::search_verification_plans(
  self : Report,
  budget : Int32?,
) -> Array[VerificationPlan] {
  let plans = self.verification_plan()
  let mut index = 0
  for parcel in self.parcels {
    if parcel.choices.length() < 2 {
      continue
    }
    let slot = index
    index += 1
    let chosen = shorter_lines(parcel, plans[slot].questions.length(), budget)
    if chosen == 0U {
      continue
    }
    let retained = Array::makei(self.lines.length(), i => {
      (chosen & (1U << i)) != 0U
    })
    let questions : Array[VerificationQuestion] = []
    for i, line_id in self.lines {
      if !retained[i] {
        continue
      }
      // Any shorter set would already have been found. Removing this
      // question must expose a pair with identical remaining answers.
      retained[i] = false
      let (left, right) = indistinguishable(parcel, retained).unwrap()
      retained[i] = true
      questions.push({ line_id, left_source: left, right_source: right, })
    }
    let options : Array[VerificationOption] = parcel.choices.map(choice => {
      sources: choice.sources.copy(),
      answers: project_choice(choice, retained),
    })
    plans[slot] = {
      parcel_id: parcel.parcel_id,
      revision: parcel.revision,
      questions,
      options,
    }
  }
  plans
}
