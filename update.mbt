///|
/// One delta per parcel whose *active* set of receipts changed. The order
/// of incoming receipts does not define a sequence of intermediate events.
#derive(Eq, @json.ToJson)
pub(all) enum ChangeKind {
  NewParcel
  HigherRevision
  MoreAlternatives
  Corroborated
}

///|
/// A higher revision can be a cancellation or a correction. Inspect the
/// corresponding active parcel in the report for the full set of choices.
#derive(Eq, @json.ToJson)
pub struct ParcelChange {
  parcel_id : String
  kind : ChangeKind
  previous_revision : Int32?
  revision : Int32
  activated : Array[String]
  displaced : Array[String]
}

///|
/// Changes to the evidence, not instructions to ship or reverse an order.
/// historical holds new IDs already below their parcel's final highest
/// revision. Duplicate deliveries are counted separately in replays_added.
#derive(Eq, @json.ToJson)
pub struct Update {
  before : Verdict
  report : Report
  changes : Array[ParcelChange]
  historical : Array[String]
  replays_added : Int32
}

///|
fn active_ids(parcel : Parcel) -> Array[String] {
  let ids : Array[String] = []
  for choice in parcel.choices {
    for id in choice.sources {
      ids.push(id)
    }
  }
  ids.sort()
  ids
}

///|
/// Preview an entire batch of additional complete snapshots atomically.
/// Both the prior batch and its extension must be reconcilable. No prior
/// evidence is removed, and invalid input never yields a partial update.
pub fn reconcile_update(
  prior : Batch,
  incoming : Array[Receipt],
) -> Result[Update, Problem] {
  if prior.receipts.length() > 512 ||
    incoming.length() > 512 - prior.receipts.length() {
    return Err(TooManyReceipts)
  }
  let old = match reconcile(prior) {
    Err(e) => return Err(e)
    Ok(report) => report
  }
  let extended = prior.receipts.copy()
  for receipt in incoming {
    extended.push(receipt)
  }
  let report = match reconcile({ ..prior, receipts: extended, }) {
    Err(e) => return Err(e)
    Ok(result) => result
  }
  let original : Map[String, Bool] = Map([])
  for r in prior.receipts {
    original[r.id] = true
  }
  let by_parcel : Map[String, Parcel] = Map([])
  for p in old.parcels {
    by_parcel[p.parcel_id] = p
  }
  let changes : Array[ParcelChange] = []
  for parcel in report.parcels {
    let activated = active_ids(parcel).filter(id => !original.contains(id))
    if activated.is_empty() {
      continue
    }
    let (kind, previous_revision, displaced) : (
      ChangeKind,
      Int32?,
      Array[String],
    ) = match by_parcel.get(parcel.parcel_id) {
      None => (NewParcel, None, [])
      Some(p) if p.revision < parcel.revision =>
        (HigherRevision, Some(p.revision), active_ids(p))
      Some(p) if p.choices.length() < parcel.choices.length() =>
        (MoreAlternatives, Some(p.revision), [])
      Some(p) => (Corroborated, Some(p.revision), [])
    }
    changes.push({
      parcel_id: parcel.parcel_id,
      kind,
      previous_revision,
      revision: parcel.revision,
      activated,
      displaced,
    })
  }
  Ok({
    before: old.verdict,
    report,
    changes,
    historical: report.superseded.filter(id => !original.contains(id)),
    replays_added: report.replays - old.replays,
  })
}
