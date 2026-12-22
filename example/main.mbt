///|
fn main {
  let batch : @tally.Batch = {
    order_id: "D-17",
    expected: [{ line_id: "red", units: 2, }, { line_id: "blue", units: 2, }],
    receipts: [
      {
        id: "p1",
        order_id: "D-17",
        parcel_id: "P",
        revision: Some(1),
        complete: true,
        cancelled: false,
        items: [{ line_id: "red", units: 1, }, { line_id: "blue", units: 1, }],
      },
      {
        id: "q-a",
        order_id: "D-17",
        parcel_id: "Q",
        revision: Some(3),
        complete: true,
        cancelled: false,
        items: [{ line_id: "red", units: 1, }],
      },
      {
        id: "q-b",
        order_id: "D-17",
        parcel_id: "Q",
        revision: Some(3),
        complete: true,
        cancelled: false,
        items: [{ line_id: "blue", units: 1, }],
      },
    ],
  }
  match @tally.reconcile(batch) {
    Ok(report) => println(@json.to_json(report).stringify(indent=2))
    Err(error) => println(@json.to_json(error).stringify())
  }
}
