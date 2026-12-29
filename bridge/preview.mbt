///|
/// Describe a decode error relative to its own input document, including
/// the empty pointer for a malformed root. The source is not a file name.
fn document_error(e : DecodeFailure, source : String) -> String {
  let result : Json = match e {
    InputTooLong => { "error": "InputTooLong", "source": @json.to_json(source) }
    BadJson => { "error": "BadJson", "source": @json.to_json(source) }
    BadSchema(path) =>
      {
        "error": "BadSchema",
        "source": @json.to_json(source),
        "path": @json.to_json(path),
      }
  }
  result.stringify()
}

///|
/// Compare a complete order batch and an array of additional snapshots.
/// This does not rewrite either document. No partial data is returned if
/// either document or the combined evidence fails validation.
#export_name("preview_update")
pub fn preview_update(prior_text : String, incoming_text : String) -> String {
  preview(prior_text, incoming_text, false)
}

///|
/// Compute interviews on the new report only, never the old revision.
#export_name("preview_update_with_trees")
pub fn preview_update_with_trees(
  prior_text : String,
  incoming_text : String,
) -> String {
  preview(prior_text, incoming_text, true)
}

///|
fn preview(prior_text : String, incoming_text : String, trees : Bool) -> String {
  let prior = match decode(prior_text) {
    Err(e) => return document_error(e, "prior")
    Ok(batch) => batch
  }
  let incoming = match decode_receipts(incoming_text) {
    Err(e) => return document_error(e, "incoming")
    Ok(rows) => rows
  }
  let change = match @tally.reconcile_update(prior, incoming) {
    Err(e) => {
      let bad : Json = { "error": @json.to_json(e) }
      return bad.stringify()
    }
    Ok(change) => change
  }
  let result = review_json(change.report, plan=true, trees~)
  if result is Object(fields) {
    fields["update"] = {
      "before": @json.to_json(change.before),
      "changes": @json.to_json(change.changes),
      "historical": @json.to_json(change.historical),
      "replays_added": @json.to_json(change.replays_added),
    }
  }
  result.stringify()
}
