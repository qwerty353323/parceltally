///|
#derive(Eq)
priv struct Snapshot {
  parcel_id : String
  revision : Int32
  units : Array[Int32]
}

///|
fn valid_id(id : String) -> Bool {
  // Never normalize an ID: distinct source records must remain distinct.
  let n = id.length()
  if n == 0 || n > 128 {
    return false
  }
  let mut offset = 0
  while offset < n {
    guard id.get_char(offset) is Some(c) else { return false }
    let next = offset + c.utf16_len()
    if (offset == 0 || next == n) && c.is_whitespace() {
      return false
    }
    offset = next
  }
  true
}

///|
fn valid_units(units : Int32) -> Bool {
  units > 0 && units <= 1000000
}

///|
/// Reject partial or malformed evidence before considering version precedence.
/// An active receipt cannot be empty, so only cancellation maps to all zeros.
fn normalize(
  order : String,
  index : Map[String, Int32],
  receipt : Receipt,
) -> Result[Snapshot, Problem] {
  let id = receipt.id
  if !valid_id(id) ||
    !valid_id(receipt.parcel_id) ||
    receipt.cancelled != receipt.items.is_empty() ||
    receipt.items.length() > 32 {
    return Err(InvalidReceipt(id))
  }
  if receipt.order_id != order {
    return Err(WrongOrder(id))
  }
  if !receipt.complete {
    return Err(IncompleteSnapshot(id))
  }
  let revision = match receipt.revision {
    None => return Err(MissingRevision(id))
    Some(v) if v < 1 => return Err(InvalidRevision(id))
    Some(v) => v
  }
  let units = Array::make(index.length(), 0)
  for item in receipt.items {
    let pos = match index.get(item.line_id) {
      None => return Err(UnknownLine(id, item.line_id))
      Some(i) => i
    }
    if units[pos] != 0 {
      return Err(RepeatedLine(id, item.line_id))
    }
    if !valid_units(item.units) {
      return Err(InvalidUnits(id, item.line_id))
    }
    units[pos] = item.units
  }
  Ok({ parcel_id: receipt.parcel_id, revision, units, })
}

///|
/// Traverse the sorted, active IDs of just this parcel. Normalized unit
/// vectors are immutable until the index is discarded. Hashing is only a
/// lookup aid: equality of the complete vector still defines a choice.
fn parcel_choices(
  pid : String,
  revision : Int32,
  ids : Array[String],
  seen : Map[String, Snapshot],
  budget : Int32,
) -> Result[Parcel, Problem] {
  if ids.length() == 1 {
    let choice : Choice = { units: seen[ids[0]].units, sources: ids, }
    return Ok({ parcel_id: pid, revision, choices: [choice], })
  }
  let positions : Map[Array[Int32], Int32] = Map([])
  let choices : Array[Choice] = []
  for id in ids {
    let units = seen[id].units
    match positions.get(units) {
      Some(pos) => choices[pos].sources.push(id)
      None => {
        if choices.length() == budget {
          return Err(TooManyScenarios)
        }
        positions[units] = choices.length()
        choices.push({ units, sources: [id], })
      }
    }
  }
  Ok({ parcel_id: pid, revision, choices, })
}

///|
/// Extend a scenario by exactly ONE complete vector, not one choice per line.
/// 32 parcels times 1,000,000 units stays within an Int on all backends.
fn combine(parcels : Array[Parcel], n : Int32) -> Array[Scenario] {
  let mut current : Array[Scenario] = [
    { totals: Array::make(n, 0), witness: [], },
  ]
  for parcel in parcels {
    // Intermediate scenarios exclusively own their arrays. A fixed parcel
    // cannot branch, so avoid copying every vector and growing witness.
    if parcel.choices.length() == 1 {
      let only = parcel.choices[0]
      for state in current {
        for i in 0..<n {
          state.totals[i] += only.units[i]
        }
        state.witness.push(only.sources[0])
      }
      continue
    }
    let next : Array[Scenario] = []
    for prev in current {
      for choice in parcel.choices {
        let totals = Array::makei(n, i => prev.totals[i] + choice.units[i])
        let witness = prev.witness.copy()
        witness.push(choice.sources[0])
        next.push({ totals, witness, })
      }
    }
    current = next
  }
  current
}

///|
/// The empty product produces one zero vector, so scenarios is never empty.
fn describe_lines(
  lines : Array[String],
  expected : Array[Int32],
  scenarios : Array[Scenario],
) -> Array[LineEvidence] {
  Array::makei(lines.length(), i => {
    let mut low = scenarios[0].totals[i]
    let mut high = low
    let mut exact = 0
    for scenario in scenarios {
      let amount = scenario.totals[i]
      if amount < low {
        low = amount
      }
      if amount > high {
        high = amount
      }
      if amount == expected[i] {
        exact += 1
      }
    }
    { line_id: lines[i], min_units: low, max_units: high, exact_in: exact, }
  })
}

///|
/// Reconcile whole parcel snapshots. Order, item and receipt arrays are not
/// modified. Valid inputs produce identical reports for any arrival order.
/// An error reports the first invalid observation encountered, not all errors.
pub fn reconcile(batch : Batch) -> Result[Report, Problem] {
  if !valid_id(batch.order_id) || batch.expected.is_empty() {
    return Err(InvalidOrder)
  }
  if batch.expected.length() > 32 {
    return Err(TooManyLines)
  }
  if batch.receipts.length() > 512 {
    return Err(TooManyReceipts)
  }
  let ordered = batch.expected.copy()
  ordered.sort_by_key(item => item.line_id)
  let index : Map[String, Int32] = Map([])
  let lines : Array[String] = []
  let expected : Array[Int32] = []
  for item in ordered {
    if !valid_id(item.line_id) ||
      !valid_units(item.units) ||
      index.contains(item.line_id) {
      return Err(InvalidExpectedLine(item.line_id))
    }
    index[item.line_id] = lines.length()
    lines.push(item.line_id)
    expected.push(item.units)
  }
  let seen : Map[String, Snapshot] = Map([])
  let latest : Map[String, Int32] = Map([])
  let mut replays = 0
  for receipt in batch.receipts {
    let entry = match normalize(batch.order_id, index, receipt) {
      Err(e) => return Err(e)
      Ok(v) => v
    }
    match seen.get(receipt.id) {
      Some(original) => {
        if original != entry {
          return Err(ReusedReceiptId(receipt.id))
        }
        replays += 1
      }
      None => {
        seen[receipt.id] = entry
        let pid = entry.parcel_id
        if entry.revision > latest.get_or_default(pid, 0) {
          latest[pid] = entry.revision
        }
        if latest.length() > 32 {
          return Err(TooManyParcels)
        }
      }
    }
  }
  let ids = seen.keys().to_array()
  ids.sort()
  let superseded : Array[String] = []
  let active : Map[String, Array[String]] = Map([])
  for id in ids {
    let entry = seen[id]
    if entry.revision < latest[entry.parcel_id] {
      superseded.push(id)
    } else {
      match active.get(entry.parcel_id) {
        None => active[entry.parcel_id] = [id]
        Some(group) => group.push(id)
      }
    }
  }
  let pids = latest.keys().to_array()
  pids.sort()
  let parcels : Array[Parcel] = []
  let mut count = 1
  for pid in pids {
    let parcel = match
      parcel_choices(pid, latest[pid], active[pid], seen, 256 / count) {
      Err(e) => return Err(e)
      Ok(value) => value
    }
    count *= parcel.choices.length()
    parcels.push(parcel)
  }
  let scenarios = combine(parcels, lines.length())
  let mut hit = false
  for scenario in scenarios {
    if scenario.totals == expected {
      hit = true
      break
    }
  }
  let evidence = describe_lines(lines, expected, scenarios)
  let mut joint_gap = !hit
  for line in evidence {
    if line.exact_in == 0 {
      joint_gap = false
      break
    }
  }
  let verdict : Verdict = match (count > 1, hit) {
    (false, true) => Balanced
    (false, false) => Mismatch
    (true, true) => ConflictCanMatch
    (true, false) => ConflictCannotMatch
  }
  Ok({
    order_id: batch.order_id,
    lines,
    expected,
    parcels,
    scenarios,
    evidence,
    joint_gap,
    superseded,
    replays,
    verdict,
  })
}
