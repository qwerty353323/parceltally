///|
/// A positive quantity on one order line. Two lines can refer to the same product.
#derive(Eq, @json.ToJson, @json.FromJson)
pub(all) struct Item {
  line_id : String
  units : Int32
}

///|
/// A complete snapshot, never a delta. The revision must be comparable within
/// this parcel. A cancellation has no items. A missing revision is not zero.
#derive(Eq, @json.ToJson, @json.FromJson)
pub(all) struct Receipt {
  id : String
  order_id : String
  parcel_id : String
  revision : Int32?
  complete : Bool
  cancelled : Bool
  items : Array[Item]
}

///|
/// Audit one order against a finite set of observations. No network or clock.
#derive(Eq, @json.ToJson, @json.FromJson)
pub(all) struct Batch {
  order_id : String
  expected : Array[Item]
  receipts : Array[Receipt]
}

///|
/// Only Balanced is unambiguous agreement with the supplied evidence.
/// A matching possibility does not resolve contradictory evidence.
#derive(Eq, @json.ToJson)
pub(all) enum Verdict {
  Balanced
  Mismatch
  ConflictCanMatch
  ConflictCannotMatch
}

///|
/// Bad evidence or excessive uncertainty is not an ordinary mismatch.
#derive(Eq, @json.ToJson)
pub(all) enum Problem {
  InvalidOrder
  InvalidExpectedLine(String)
  InvalidReceipt(String)
  WrongOrder(String)
  IncompleteSnapshot(String)
  MissingRevision(String)
  InvalidRevision(String)
  UnknownLine(String, String)
  RepeatedLine(String, String)
  InvalidUnits(String, String)
  ReusedReceiptId(String)
  TooManyLines
  TooManyReceipts
  TooManyParcels
  TooManyScenarios
}

///|
/// Source IDs that agree on one whole manifest are evidence for ONE choice.
#derive(Eq, @json.ToJson)
pub struct Choice {
  units : Array[Int32]
  sources : Array[String]
}

///|
/// Only the highest revision of each parcel contributes choices.
#derive(Eq, @json.ToJson)
pub struct Parcel {
  parcel_id : String
  revision : Int32
  choices : Array[Choice]
}

///|
/// Exactly one representative receipt ID per parcel, in Report.parcels order.
/// Distinct choices with the same totals keep distinct witnesses.
#derive(Eq, @json.ToJson)
pub struct Scenario {
  totals : Array[Int32]
  witness : Array[String]
}

///|
/// Count evidence choices, not probabilities. An interval can have holes:
/// min=1 and max=3 need not imply 2 is ever attained.
#derive(Eq, @json.ToJson)
pub struct LineEvidence {
  line_id : String
  min_units : Int32
  max_units : Int32
  exact_in : Int32
}

///|
/// All vectors follow sorted line IDs. Replays count repeated delivery of the
/// same receipt ID, not different IDs carrying equivalent content.
/// joint_gap: every line can be exact separately but they never agree together.
#derive(Eq, @json.ToJson)
pub struct Report {
  order_id : String
  lines : Array[String]
  expected : Array[Int32]
  parcels : Array[Parcel]
  scenarios : Array[Scenario]
  evidence : Array[LineEvidence]
  joint_gap : Bool
  superseded : Array[String]
  replays : Int32
  verdict : Verdict
}
