// Independent oracle for valid synthetic batches. No network or dependencies.
// Reconstruct scenarios by receipt-ID products over raw rows, not by adding
// the normalized vectors returned by MoonBit. Node 24, run after the JS build.
import assert from 'node:assert/strict';
import { audit, review, review_with_plan, preview_update } from '../_build/js/release/build/bridge/bridge.js';

const compare = (a, b) => a.length - b.length || (a < b ? -1 : a > b ? 1 : 0);
const sorted = xs => [...xs].sort(compare);
const qty = (rows, name) => rows.find(r => r.line_id === name)?.units ?? 0;
const agrees = (values, targets) => values.every((n, i) => n === targets[i]);

function reference(batch) {
  const lines = sorted(batch.expected.map(x => x.line_id));
  const expected = lines.map(id => qty(batch.expected, id));
  const unique = new Map(batch.receipts.map(r => [r.id, r]));
  const ids = sorted(new Set([...unique.values()].map(x => x.parcel_id)));
  const superseded = [];
  const parcels = ids.map(parcel_id => {
    const all = [...unique.values()].filter(r => r.parcel_id === parcel_id);
    const revision = Math.max(...all.map(r => r.revision));
    const groups = new Map();
    for (const r of all) {
      if (r.revision < revision) {
        superseded.push(r.id);
        continue;
      }
      const rows = r.items.map(x => [x.line_id, x.units]).sort(([a], [b]) => compare(a, b));
      const key = JSON.stringify(rows);
      if (!groups.has(key)) groups.set(key, []);
      groups.get(key).push(r.id);
    }
    const choices = [...groups.values()].map(group => {
      const sources = sorted(group);
      const rows = unique.get(sources[0]).items;
      return { sources, units: lines.map(id => qty(rows, id)) };
    }).sort((a, b) => compare(a.sources[0], b.sources[0]));
    return { parcel_id, revision, choices };
  });

  const count = parcels.reduce((n, p) => n * p.choices.length, 1);
  if (count > 256) return { error: 'TooManyScenarios' };
  const scenarios = [];
  for (let index = 0; index < count; index++) {
    let value = index;
    const witness = [];
    for (const { choices } of parcels.toReversed()) {
      witness.unshift(choices[value % choices.length].sources[0]);
      value = Math.floor(value / choices.length);
    }
    const rows = witness.flatMap(id => unique.get(id).items);
    const totals = lines.map(name => rows.reduce(
      (sum, r) => sum + (r.line_id === name ? r.units : 0), 0));
    scenarios.push({ totals, witness });
  }
  const evidence = lines.map((line_id, i) => {
    const nums = scenarios.map(s => s.totals[i]);
    return {
      line_id, min_units: Math.min(...nums), max_units: Math.max(...nums),
      exact_in: nums.filter(n => n === expected[i]).length
    };
  });
  const hit = scenarios.some(s => agrees(s.totals, expected));
  const verdict = count === 1
    ? (hit ? 'Balanced' : 'Mismatch')
    : (hit ? 'ConflictCanMatch' : 'ConflictCannotMatch');
  return {
    order_id: batch.order_id, lines, expected, parcels, scenarios, evidence,
    joint_gap: !hit && evidence.every(e => e.exact_in > 0),
    superseded: sorted(superseded), replays: batch.receipts.length - unique.size, verdict
  };
}

// Verify the certificate itself, without reproducing the elimination order.
// All scenarios violate the named set. Dropping any member admits its witness.
function validateReview(details, expected) {
  if ('error' in expected) return assert.deepEqual(details, expected);
  const { report, support, blockers } = details;
  assert.deepEqual(report, expected);
  const { parcels, scenarios, lines } = expected;
  const exact = scenarios.filter(s => agrees(s.totals, expected.expected));
  const indices = blockers.map(b => lines.indexOf(b.line_id));
  assert(indices.every((i, k) => i >= 0 && (k === 0 || indices[k - 1] < i)));
  assert.equal(blockers.length === 0, exact.length > 0);
  const matches = (s, i) => s.totals[i] === expected.expected[i];
  if (indices.length) {
    assert(!scenarios.some(s => indices.every(i => matches(s, i))));
    for (const [k, blocker] of blockers.entries()) {
      const certified = scenarios.some(s =>
        JSON.stringify(s.witness) === JSON.stringify(blocker.witness) &&
        indices.every((i, j) => matches(s, i) === (k !== j)));
      assert(certified, 'witness must satisfy all other retained lines');
    }
  }
  const wanted = parcels.flatMap((parcel, i) => {
    if (parcel.choices.length === 1) return [];
    return parcel.choices.map(({ sources }) => {
      const hits = exact.filter(s => sources.includes(s.witness[i]));
      return {
        parcel_id: parcel.parcel_id, revision: parcel.revision, sources,
        exact_in: hits.length, ...(hits.length ? { matching_witness: hits[0].witness } : {})
      };
    });
  });
  assert.deepEqual(support, wanted);
}

// Check the information content, not the library's column elimination order.
// Rebuild projected quantities from the independent raw-row reference.
// Every pair must be separated and every retained field must be necessary.
function validatePlan(planned, details, expected) {
  if ('error' in expected) return assert.deepEqual(planned, expected);
  const { plan, ...same } = planned;
  assert.deepEqual(same, details);
  const disputed = expected.parcels.filter(p => p.choices.length > 1);
  assert.deepEqual(plan.map(p => p.parcel_id), disputed.map(p => p.parcel_id));
  for (const [i, p] of plan.entries()) {
    const parcel = disputed[i];
    assert.equal(p.revision, parcel.revision);
    const columns = p.questions.map(q => expected.lines.indexOf(q.line_id));
    assert(columns.every((x, j) => x >= 0 && (j === 0 || x > columns[j - 1])));
    const rows = parcel.choices.map(c => ({
      sources: c.sources, answers: columns.map(j => c.units[j])
    }));
    assert.deepEqual(p.options, rows);
    assert.equal(new Set(rows.map(r => JSON.stringify(r.answers))).size, rows.length);
    const answers = id => rows.find(r => r.sources[0] === id).answers;
    for (const [j, q] of p.questions.entries()) {
      const a = answers(q.left_source), b = answers(q.right_source);
      assert(a.every((n, k) => (n !== b[k]) === (k === j)), 'question without a witness pair');
    }
  }
}

// Compare a split delivery with independent full recomputation on each
// side. Use set differences over active evidence, not arrival order.
let updates = 0;
function validateUpdate(batch, wanted, planned, k = Math.floor(batch.receipts.length / 2)) {
  const prior = { ...batch, receipts: batch.receipts.slice(0,k) };
  const incoming = batch.receipts.slice(k);
  const before = reference(prior);
  const after = JSON.parse(preview_update(JSON.stringify(prior), JSON.stringify(incoming)));
  if (before.error || wanted.error) {
    assert.deepEqual(after, before.error ? before : wanted);
  } else {
    const { update, ...newReport } = after;
    assert.deepEqual(newReport, planned);
    const seenBefore = new Set(prior.receipts.map(r => r.id));
    const active = p => sorted(p.choices.flatMap(c => c.sources));
    const changes = [];
    for (const p of wanted.parcels) {
      const priorParcel = before.parcels.find(q => q.parcel_id === p.parcel_id);
      const previous = priorParcel ? active(priorParcel) : [];
      const latest = active(p);
      const activated = latest.filter(id => !previous.includes(id));
      const displaced = previous.filter(id => !latest.includes(id));
      if (!activated.length && !displaced.length) continue;
      const kind = !priorParcel ? 'NewParcel' : displaced.length ? 'HigherRevision'
        : p.choices.some(c => c.sources.every(id => !seenBefore.has(id)))
          ? 'MoreAlternatives' : 'Corroborated';
      changes.push({
        parcel_id:p.parcel_id, kind,
        ...(priorParcel ? {previous_revision: priorParcel.revision} : {}),
        revision:p.revision, activated, displaced
      });
    }
    assert.deepEqual(update, {
      before: before.verdict, changes,
      historical: wanted.superseded.filter(id => !seenBefore.has(id)),
      replays_added: wanted.replays - before.replays
    });
  }
  updates++;
}

const seed = 0x12222026;
let state = seed;
function random(n) {
  state = (Math.imul(1664525, state) + 1013904223) >>> 0;
  return Math.floor(state / 4294967296 * n);
}
function shuffled(rows) {
  const out = [...rows];
  for (let i = out.length - 1; i > 0; i--) {
    const j = random(i + 1);
    [out[i], out[j]] = [out[j], out[i]];
  }
  return out;
}
const row = (line_id, units) => ({ line_id, units });
const event = (id, parcel_id, revision, items) => ({
  id, parcel_id, order_id: 'D', revision, complete: true, cancelled: !items.length, items
});
const seen = new Map();
let checked = 0;
function check(batch, permute = false) {
  try {
    const wanted = reference(batch);
    const raw = JSON.stringify(batch);
    const details = JSON.parse(review(raw));
    assert.deepEqual(JSON.parse(audit(raw)), wanted);
    validateReview(details, wanted);
    const planned = JSON.parse(review_with_plan(raw));
    validatePlan(planned, details, wanted);
    validateUpdate(batch, wanted, planned);
    checked++;
    const verdict = wanted.verdict ?? wanted.error;
    seen.set(verdict, (seen.get(verdict) ?? 0) + 1);
    if (!permute) return;
    for (const receipts of [batch.receipts.toReversed(), shuffled(batch.receipts)]) {
      const changed = JSON.stringify({
        ...batch, expected: shuffled(batch.expected),
        receipts: receipts.map(r => ({ ...r, items: shuffled(r.items) }))
      });
      assert.deepEqual(JSON.parse(audit(changed)), wanted);
      assert.deepEqual(JSON.parse(review(changed)), details);
      assert.deepEqual(JSON.parse(review_with_plan(changed)), planned);
      checked++;
    }
  } catch (error) {
    console.error('Seed:', seed, 'after', checked, 'checks. Reproduce with:', JSON.stringify(batch));
    throw error;
  }
}

// Exhaust all 4^4 manifests and 2^2 expected quantities for two lines.
const variants = [[], [row('R', 1)], [row('B', 1)], [row('B', 1), row('R', 1)]];
for (let i = 0; i < 256; i++) {
  const receipts = ['a', 'b', 'c', 'd'].map((id, j) =>
    event(id, j < 2 ? 'P' : 'Q', 1, variants[(i >> (2 * j)) & 3]));
  for (const r of [1, 2]) for (const b of [1, 2]) {
    check({ order_id: 'D', expected: [row('R', r), row('B', b)], receipts });
  }
}
assert.equal(checked, 1024);
for (let i = 0; i < 2000; i++) {
  const ids = shuffled(['R', 'blue', '商品', 'L-011', '🚲', '__proto__', 'Å', '9']).slice(0, 1 + random(5));
  const expected = ids.map(id => row(id, 1 + random(5)));
  const receipts = [];
  const count = random(6);
  let serial = 0;
  for (let j = 0; j < count; j++) {
    const pid = '箱' + j;
    const newest = 1 + random(5);
    const tries = 1 + random(3);
    for (let k = 0; k < tries; k++) {
      const rows = random(5) === 0 ? [] : ids.filter(() => random(4)).map(x => row(x, 1 + random(3)));
      const r = event('E' + serial++, pid, newest, rows);
      receipts.push(r);
      if (!random(3)) receipts.push({ ...r, items: shuffled(r.items) });
      if (!random(3)) receipts.push({ ...r, id: 'E' + serial++, items: shuffled(r.items) });
    }
    if (newest > 1) receipts.push(event('E' + serial++, pid, newest - 1, expected));
  }
  if (i % 13 === 0) receipts.splice(0, receipts.length, event('solo', 'P', 2, expected), event('old', 'P', 1, []));
  if (i % 17 === 0) receipts.splice(0, receipts.length, event('yes', 'P', 3, expected), event('no', 'P', 3, []));
  check({ order_id: 'D', expected, receipts: shuffled(receipts) }, true);
}
assert.equal(checked, 7024);

// Eight binary choices give 256 scenarios and 70 exact joint witnesses.
// One extra binary parcel must refuse the entire report, not return a prefix.
for (const boxes of [8, 9]) {
  const receipts = Array.from({ length: boxes }, (_, i) => [
    event('live' + i, 'p' + i, 2, [row('A', 1)]),
    event('void' + i, 'p' + i, 2, [])
  ]).flat();
  const b = { order_id: 'D', expected: [row('A', 4)], receipts };
  check(b, true);
  if (boxes === 8) assert.equal(reference(b).evidence[0].exact_in, 70);
}
// Each pair can match separately: a pair-only checker would miss this core.
const trio = ['A', 'B', 'C'].map(id => row(id, 1));
const pairs = trio.map((_, i) => event('pair' + i, 'P', 1, trio.filter((_, j) => j !== i)));
const clash = { order_id: 'D', expected: trio, receipts: pairs };
assert.equal(reference(clash).joint_gap, true);
check(clash, true);
check({ ...clash, receipts: [...pairs, event('fix', 'P', 2, trio)] }, true);

for (const key of ['Balanced', 'Mismatch', 'ConflictCanMatch', 'ConflictCannotMatch', 'TooManyScenarios']) {
  assert(seen.get(key) > 0, 'missing outcome: ' + key);
}
assert.equal(checked, 7036);
console.log('Model: ' + checked + ' reports with review certificates and parcel questions; 0 differences. Seed: 0x' + seed.toString(16));
assert.equal(updates, 3028);
console.log('Update previews:', updates, 'independently checked splits; 0 differences.');
console.log('Base cases:', JSON.stringify(Object.fromEntries(seen)));

// One successful final report can mask incorrect changes in earlier updates.
// Check every prefix, including a final replay, against the raw-row oracle.
function* orders(rows) {
  if (!rows.length) { yield []; return; }
  for (const [i, r] of rows.entries()) {
    for (const tail of orders(rows.toSpliced(i, 1))) yield [r, ...tail];
  }
}
const stream = [
  event('old', 'P', 1, [row('A', 4)]),
  event('pack', 'P', 2, [row('A', 1)]),
  event('cancel', 'P', 2, []),
  event('fix', 'P', 3, [row('A', 2)]),
  event('other', 'Q', 1, [row('A', 1)])
];
const initialUpdates = updates;
let streams = 0;
for (const sequence of orders(stream)) {
  const batch = { order_id: 'D', expected: [row('A', 3)], receipts: [] };
  for (const receipt of [...sequence, sequence[0]]) {
    batch.receipts.push(receipt);
    const raw = JSON.stringify(batch);
    try {
      const wanted = reference(batch);
      const details = JSON.parse(review(raw));
      validateReview(details, wanted);
      const planned = JSON.parse(review_with_plan(raw));
      validatePlan(planned, details, wanted);
      validateUpdate(batch, wanted, planned, batch.receipts.length - 1);
    } catch (err) {
      console.error('Failing receipt prefix:', raw);
      throw err;
    }
  }
  assert.equal(reference(batch).verdict, 'Balanced');
  streams++;
}
assert.equal(streams, 120);
assert.equal(updates - initialUpdates, 720);
console.log('Sequential updates:', updates - initialUpdates, 'prefixes across', streams, 'arrival orders; 0 differences.');
