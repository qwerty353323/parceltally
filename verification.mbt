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
/// Distinct full vectors may collide after dropping some columns. Map keys
/// are complete projected vectors and are never mutated after insertion.
fn indistinguishable(
  parcel : Parcel,
  retained : Array[Bool],
) -> (String, String)? {
  let seen : Map[Array[Int32], String] = Map([])
  for choice in parcel.choices {
    let key = project_choice(choice, retained)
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
    let retained = Array::make(self.lines.length(), true)
    let questions : Array[VerificationQuestion] = []
    for offset in 0..<self.lines.length() {
      let i = self.lines.length() - 1 - offset
      retained[i] = false
      if indistinguishable(parcel, retained) is Some((left, right)) {
        retained[i] = true
        questions.push({
          line_id: self.lines[i],
          left_source: left,
          right_source: right,
        })
      }
    }
    let options : Array[VerificationOption] = parcel.choices.map(choice => {
      sources: choice.sources.copy(),
      answers: project_choice(choice, retained),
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
