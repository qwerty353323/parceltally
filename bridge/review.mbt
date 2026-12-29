///|
/// Backwards-compatible wire response. Use review for field locations.
#export_name("audit")
pub fn audit(text : String) -> String {
  respond(text, false)
}

///|
/// Opt in to decision support while keeping audit()'s original shape.
/// Both endpoints run the same strict decoder and reconciliation engine.
#export_name("review")
pub fn review(text : String) -> String {
  respond(text, true)
}

///|
/// Add a per-parcel checklist without changing either older wire format.
#export_name("review_with_plan")
pub fn review_with_plan(text : String) -> String {
  respond(text, true, plan=true)
}

///|
/// Include an adaptive interview alongside the ordinary fixed plan.
#export_name("review_with_trees")
pub fn review_with_trees(text : String) -> String {
  respond(text, true, plan=true, trees=true)
}

///|
fn respond(
  text : String,
  details : Bool,
  plan~ : Bool = false,
  trees~ : Bool = false,
) -> String {
  let batch = match decode(text) {
    Err(InputTooLong) => return "{\"error\":\"InputTooLong\"}"
    Err(BadJson) => return "{\"error\":\"BadJson\"}"
    Err(BadSchema(_)) if !details => return "{\"error\":\"BadSchema\"}"
    Err(BadSchema(path)) => {
      let error : Json = { "error": "BadSchema", "path": @json.to_json(path) }
      return error.stringify()
    }
    Ok(batch) => batch
  }
  let result : Json = match @tally.reconcile(batch) {
    Err(problem) => { "error": @json.to_json(problem) }
    Ok(report) if !details => @json.to_json(report)
    Ok(report) => review_json(report, plan~, trees~)
  }
  result.stringify()
}

///|
fn review_json(
  report : @tally.Report,
  plan~ : Bool,
  trees~ : Bool = false,
) -> Json {
  let result : Json = {
    "report": @json.to_json(report),
    "blockers": @json.to_json(report.blocking_set()),
    "support": @json.to_json(report.choice_support()),
  }
  if plan && result is Object(fields) {
    fields["plan"] = @json.to_json(report.verification_plan())
  }
  if trees && result is Object(fields) {
    fields["trees"] = @json.to_json(report.verification_trees())
  }
  result
}
