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
fn respond(text : String, details : Bool) -> String {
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
    Ok(report) =>
      {
        "report": @json.to_json(report),
        "blockers": @json.to_json(report.blocking_set()),
        "support": @json.to_json(report.choice_support()),
      }
  }
  result.stringify()
}
