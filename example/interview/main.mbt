///|
// The four rows in samples/interview.json. The first answer decides
// which line is relevant next. Neither answer changes the report.
fn main {
  let lines = ["A", "B", "C"]
  let rows = [[1, 1, 1], [1, 2, 1], [2, 1, 1], [2, 1, 2]]
  let items = fn(values : Array[Int32]) -> Array[@tally.Item] {
    Array::makei(3, j => { line_id: lines[j], units: values[j], })
  }
  let receipts : Array[@tally.Receipt] = Array::makei(rows.length(), i => {
    id: "r-\{i+1}",
    order_id: "D-42",
    parcel_id: "P",
    revision: Some(1),
    complete: true,
    cancelled: false,
    items: items(rows[i]),
  })
  let report = @tally.reconcile({
    order_id: "D-42",
    expected: items([2, 1, 2]),
    receipts,
  }).unwrap()
  let tree = report.verification_trees()[0]
  println(
    "Fixed: \{tree.fixed_questions}; adaptive worst case: \{tree.worst_questions}; optimal: \{tree.optimal}",
  )
  let root = tree.step([]).unwrap()
  let first = root.line_id.unwrap()
  for edge in root.branches {
    let second = tree.step([edge.units]).unwrap().line_id.unwrap()
    let sources = tree.identify([edge.units, 2]).unwrap()
    println("\{first}=\{edge.units}, then \{second}=2 -> \{sources[0]}")
  }
}
