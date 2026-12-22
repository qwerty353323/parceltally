///|
/// One member of a certificate of impossibility. This scenario disagrees
/// on line_id but satisfies every OTHER line in the returned set.
/// Its witness lists one representative receipt per parcel, not a shipment.
#derive(Eq, @json.ToJson)
pub struct Blocker {
  line_id : String
  witness : Array[String]
}

///|
/// Compute a deterministic inclusion-minimal set of jointly impossible
/// order lines, or [] when the whole order can match. Not a minimum-size
/// guarantee: keep earlier line IDs when several explanations are possible.
///
/// misses[s] counts the currently retained constraints violated by scenario s.
/// Dropping a line is safe exactly when it cannot make any count zero.
/// A witness that forces retention stays valid as later constraints are
/// dropped. Two linear passes over the scenario table; no new enumeration.
pub fn Report::blocking_set(self : Report) -> Array[Blocker] {
  let misses = Array::make(self.scenarios.length(), 0)
  for s, scenario in self.scenarios {
    for i, wanted in self.expected {
      if scenario.totals[i] != wanted {
        misses[s] += 1
      }
    }
    if misses[s] == 0 {
      return []
    }
  }
  let required : Array[Blocker] = []
  for offset in 0..<self.lines.length() {
    let i = self.lines.length() - 1 - offset
    let mut certificate = None
    for s, scenario in self.scenarios {
      if misses[s] == 1 && scenario.totals[i] != self.expected[i] {
        certificate = Some(scenario.witness.copy())
        break
      }
    }
    match certificate {
      Some(witness) => required.push({ line_id: self.lines[i], witness, })
      None =>
        for s, scenario in self.scenarios {
          if scenario.totals[i] != self.expected[i] {
            misses[s] -= 1
          }
        }
    }
  }
  required.rev()
}
