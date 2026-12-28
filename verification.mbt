///|
/// The two representative receipts have equal answers on every other
/// retained line. Dropping this question would make them indistinguishable.
#derive(Eq, @json.ToJson)
pub struct VerificationQuestion {
  line_id : String
  left_source : String
  right_source : String
}

///|
/// One candidate's quantities in question order, not Report.lines order.
/// The IDs are all the sources of the same normalized whole snapshot.
#derive(Eq, @json.ToJson)
pub struct VerificationOption {
  sources : Array[String]
  answers : Array[Int32]
}

///|
/// A checklist for ONE parcel at ONE revision. It only discriminates among
/// known candidates. It cannot prove which items were actually shipped.
#derive(Eq, @json.ToJson)
pub struct VerificationPlan {
  parcel_id : String
  revision : Int32
  questions : Array[VerificationQuestion]
  options : Array[VerificationOption]
}

///|
/// Return the whole group of agreeing IDs or no match, never a nearest fit.
/// The caller must still obtain an authoritative complete snapshot.
pub fn VerificationPlan::identify(
  self : VerificationPlan,
  answers : Array[Int32],
) -> Array[String]? {
  for option in self.options {
    if option.answers == answers {
      return Some(option.sources.copy())
    }
  }
  None
}

///|
fn project_choice(choice : Choice, retained : Array[Bool]) -> Array[Int32] {
  let key : Array[Int32] = []
  for i, keep in retained {
    if keep {
      key.push(choice.units[i])
    }
  }
  key
}

///|
/// Return the first pair in scan order: earliest second row, then first.
/// For larger sets, the map keys are immutable full projections.
fn indistinguishable(
  parcel : Parcel,
  retained : Array[Bool],
) -> (String, String)? {
  let rows = parcel.choices
  // Compare small groups directly without allocating keys.
  if rows.length() <= 16 {
    for b in 1..<rows.length() {
      for a in 0..<b {
        let mut same = true
        for j, keep in retained {
          if keep && rows[a].units[j] != rows[b].units[j] {
            same = false
            break
          }
        }
        if same {
          return Some((rows[a].sources[0], rows[b].sources[0]))
        }
      }
    }
    return None
  }
  let columns = []
  for i, keep in retained {
    if keep {
      columns.push(i)
    }
  }
  let seen : Map[Array[Int32], String] = Map([])
  for choice in parcel.choices {
    let key = columns.map(j => choice.units[j])
    match seen.get(key) {
      Some(id) => return Some((id, choice.sources[0]))
      None => seen[key] = choice.sources[0]
    }
  }
  None
}

///|
/// Find a deterministic, inclusion-minimal set of line quantities to ask
/// about for each disputed parcel. This is not minimum-cardinality search.
/// Try dropping later line IDs first. A colliding pair that forces a line
/// to stay will still agree on all other retained lines after further drops.
/// With C candidates and L lines: O(C * L^2) expected work and O(C * L)
/// auxiliary space per parcel. No new cross-parcel products are built.
pub fn Report::verification_plan(self : Report) -> Array[VerificationPlan] {
  let plans : Array[VerificationPlan] = []
  for parcel in self.parcels {
    if parcel.choices.length() < 2 {
      continue
    }
    let retained = Array::make(self.lines.length(), false)
    let questions : Array[VerificationQuestion] = []
    // A constant line can never distinguish two choices or alter a witness.
    let active : Array[Int32] = []
    for j in 0..<self.lines.length() {
      let value = parcel.choices[0].units[j]
      for i in 1..<parcel.choices.length() {
        if parcel.choices[i].units[j] != value {
          active.push(j)
          retained[j] = true
          break
        }
      }
    }
    let mut end = active.length()
    let mut stride = 1
    while end > 0 {
      // At least one line must survive when there is more than one choice.
      let floor = if questions.is_empty() && end > 1 { 1 } else { 0 }
      let start = (end - stride).max(floor)
      for j in start..<end {
        retained[active[j]] = false
      }
      let collision = if start == 0 && questions.is_empty() {
        Some((parcel.choices[0].sources[0], parcel.choices[1].sources[0]))
      } else {
        indistinguishable(parcel, retained)
      }
      if collision is Some((left, right)) {
        for j in start..<end {
          retained[active[j]] = true
        }
        if end - start == 1 {
          // Only a single-line attempt can certify a necessary question.
          questions.push({
            line_id: self.lines[active[start]],
            left_source: left,
            right_source: right,
          })
          end = start
        }
        stride = 1
      } else {
        // The whole block can go: every intermediate superset is
        // distinguishing, so the original one-at-a-time scan agrees.
        end = start
        stride *= 2
      }
    }
    let full = questions.length() == self.lines.length()
    let options : Array[VerificationOption] = parcel.choices.map(choice => {
      sources: choice.sources.copy(),
      answers: if full {
        choice.units.copy()
      } else {
        project_choice(choice, retained)
      },
    })
    plans.push({
      parcel_id: parcel.parcel_id,
      revision: parcel.revision,
      questions: questions.rev(),
      options,
    })
  }
  plans
}
