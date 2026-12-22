///|
/// Exact matches containing a given whole-manifest choice. Sources that
/// agree on that choice are grouped, not counted as additional scenarios.
#derive(Eq, @json.ToJson)
pub struct ChoiceSupport {
  parcel_id : String
  revision : Int32
  sources : Array[String]
  exact_in : Int32
  matching_witness : Array[String]?
}

///|
/// Inspect contested parcels only. A candidate with no exact witness is
/// incompatible with the order and the current evidence, not necessarily
/// false. A positive count is not a confidence score or an authorization.
pub fn Report::choice_support(self : Report) -> Array[ChoiceSupport] {
  let counts : Map[String, Int32] = Map([])
  let first : Map[String, Int32] = Map([])
  for i, scenario in self.scenarios {
    if scenario.totals == self.expected {
      // A receipt ID belongs to exactly one parcel and normalized choice.
      for id in scenario.witness {
        if !first.contains(id) {
          first[id] = i
        }
        counts[id] = counts.get_or_default(id, 0) + 1
      }
    }
  }
  let rows : Array[ChoiceSupport] = []
  for parcel in self.parcels {
    if parcel.choices.length() < 2 {
      continue
    }
    for choice in parcel.choices {
      let id = choice.sources[0]
      let matching_witness = match first.get(id) {
        Some(i) => Some(self.scenarios[i].witness.copy())
        None => None
      }
      rows.push({
        parcel_id: parcel.parcel_id,
        revision: parcel.revision,
        sources: choice.sources.copy(),
        exact_in: counts.get_or_default(id, 0),
        matching_witness,
      })
    }
  }
  rows
}
