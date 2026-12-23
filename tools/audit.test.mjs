import { test } from 'node:test';
import { audit, review, review_with_plan, preview_update } from '../_build/js/release/build/bridge/bridge.js';
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
const fixture = name => readFileSync(root + 'samples/' + name + '.json', 'utf8');
function run(args, input = '') {
  const sub = spawnSync(process.execPath, ['tools/audit.mjs', ...args], {
    input, cwd: root, encoding: 'utf8', timeout: 15000, maxBuffer: 8 * 1024 * 1024
  });
  assert.ifError(sub.error);
  assert.equal(sub.signal, null);
  return sub;
}
function report(code, args, input) {
  const sub = run(args, input);
  assert.equal(sub.status, code, sub.stderr);
  assert.equal(sub.stderr, '');
  return JSON.parse(sub.stdout);
}

test('review explains the same-total trap; the late old records cannot undo the correction', () => {
  const r = report(1, ['--review', 'samples/conflict.json']);
  assert.equal(r.report.verdict, 'ConflictCannotMatch');
  assert.equal(r.report.joint_gap, true);
  assert.deepEqual(r.report.scenarios.map(s => s.totals), [[2,3,1],[3,1,2],[1,2,3]]);
  assert.equal(r.blockers.length, 2);
  const fixed = report(0, ['--pretty', '-'], fixture('corrected'));
  assert.deepEqual(fixed.scenarios, [{ totals: [2,2,2], witness: ['p1','fix'] }]);
  assert.deepEqual(fixed.superseded, ['q-a','q-b','q-c']);
});

test('one possible exact choice is never an unambiguous pass', () => {
  const r = report(1, ['--review'], fixture('possible'));
  assert.equal(r.report.verdict, 'ConflictCanMatch');
  assert.deepEqual(r.support.map(s => s.exact_in), [1, 0]);
  assert.deepEqual(r.support[0].sources, ['copy','ship']);
  assert.equal(report(1, [], '{"order_id":"D","expected":[{"line_id":"L","units":1}],"receipts":[]}').verdict, 'Mismatch');
});

test('input is not parsed in JS before strict key and number validation', () => {
  const repeated = '{"order_id":"D","order_id":"D","expected":[],"receipts":[]}';
  assert.deepEqual(report(2, [], repeated), { error: 'BadJson' });
  const bad = fixture('conflict').replace('"units": 2', '"units": 2.00000000000000001');
  assert.deepEqual(report(2, ['--review'], bad), { error: 'BadSchema', path: '/expected/0/units' });
  const domain = report(2, [], fixture('possible').replace('"complete": true', '"complete": false'));
  assert('error' in domain && !('verdict' in domain));
});

test('read errors, invalid encoding and size limits yield no partial answer', () => {
  assert.deepEqual(report(2, ['samples/does-not-exist.json']), { error: 'ReadFailed' });
  assert.deepEqual(report(2, [], Buffer.from([0xc3, 0x28])), { error: 'InvalidUtf8' });
  assert.deepEqual(report(2, [], ' '.repeat(524289)), { error: 'InputTooLong' });
  const input = fixture('corrected').replaceAll('D-36', '订单🚲');
  assert.equal(report(0, [], '\uFEFF' + input.padEnd(524288)).order_id, '订单🚲');
});

test('usage is separate from machine-readable results', () => {
  const help = run(['--help']);
  assert.equal(help.status, 0);
  assert.match(help.stdout, /^Usage: /);
  assert.match(help.stdout, /--append implies --plan/);
  for (const args of [['--unknown'], ['a', 'b']]) {
    const sub = run(args);
    assert.equal(sub.status, 2);
    assert.equal(sub.stdout, '');
    assert.match(sub.stderr, /Usage:/);
  }
});

test('checklist mode does not change the original report or count copies as alternatives', () => {
  const basic = report(1, ['--review', 'samples/conflict.json']);
  const { plan, ...same } = report(1, ['--plan', 'samples/conflict.json']);
  assert.deepEqual(same, basic);
  assert.deepEqual(plan[0].questions.map(q => q.line_id), ['A']);
  assert.deepEqual(plan[0].options.map(o => o.answers), [[1],[2],[0]]);
  const copies = report(1, ['--plan', 'samples/possible.json']).plan;
  assert.deepEqual(copies[0].options[0].sources, ['copy', 'ship']);
  assert.deepEqual(report(0, ['--plan', 'samples/corrected.json']).plan, []);
});

test('append explains a correction, a late receipt and a replay in one atomic result', () => {
  const base = fixture('conflict');
  const dates = JSON.parse(fixture('incoming'));
  const result = report(0, ['--pretty','--append','samples/incoming.json','samples/conflict.json']);
  assert.deepEqual(result.update, {
    before: 'ConflictCannotMatch',
    changes: [{ parcel_id: 'Q', kind: 'HigherRevision', previous_revision: 3,
      revision: 4, activated: ['fix'], displaced: ['q-a','q-b','q-c'] }],
    historical: ['late'], replays_added: 1
  });
  assert.deepEqual(result.report.scenarios, [{totals:[2,2,2],witness:['p1','fix']}]);
  assert.deepEqual(result.plan, []);
  assert.deepEqual(report(0, ['--append','samples/incoming.json','-'],base),result);
  assert.deepEqual(report(0, ['samples/conflict.json','--append','-'],JSON.stringify(dates.reverse())),result);
  assert.equal(fixture('conflict'),base);
  const empty = report(1, ['--append','-','samples/conflict.json'],'[]');
  assert.equal(empty.update.replays_added,0);
  assert.deepEqual(empty.update.changes,[]);
  assert.equal(empty.report.verdict,'ConflictCannotMatch');
});

test('invalid append data never produces a partial report and identifies the input document', () => {
  const args = ['--append','-','samples/conflict.json'];
  for (const raw of ['[{"id":1,"id":1}]','[{"id":1,"\\u0069d":1}]','[']) {
    assert.deepEqual(report(2,args,raw), {error:'BadJson',source:'incoming'});
  }
  assert.deepEqual(report(2,args,Buffer.from([0xff])), {error:'InvalidUtf8',source:'incoming'});
  assert.deepEqual(report(2,args,' '.repeat(524289)), {error:'InputTooLong',source:'incoming'});
  assert.deepEqual(report(2,args,fixture('incoming').replace('"units": 1','"units": 1e0')),
    {error:'BadSchema',path:'/0/items/0/units',source:'incoming'});
  assert.deepEqual(report(2,args,fixture('incoming').replace('"fix"','"q-a"')),
    {error:['ReusedReceiptId','q-a']});
  assert.deepEqual(report(2,['--append','samples/incoming.json','-'],'{}'),
    {error:'BadSchema',path:'/order_id',source:'prior'});
  assert.deepEqual(report(2,['--append','samples/missing.json','samples/conflict.json']),
    {error:'ReadFailed',source:'incoming'});
  for (const flags of [['--append'],['--append','-','-'],['--append','-'],['--append','--pretty'],
    ['--append','a','--append','b','c']]) {
    const sub = run(flags);
    assert.equal(sub.status,2);
    assert.equal(sub.stdout,'');
    assert.match(sub.stderr,/Usage:/);
  }
});

test('receipt and scenario limits apply to the merged evidence, never each half independently', () => {
  const base = JSON.parse(fixture('conflict'));
  const incoming = Array(512 - base.receipts.length).fill(base.receipts[0]);
  const args = ['--append','-','samples/conflict.json'];
  assert.equal(report(1,args,JSON.stringify(incoming)).update.replays_added,incoming.length);
  assert.deepEqual(report(2,args,JSON.stringify([...incoming, incoming[0]])), {error:'TooManyReceipts'});
  const events = Array.from({length:7},(_,i) => [
    {...base.receipts[0], id:'a'+i, parcel_id:'X'+i},
    {...base.receipts[0], id:'b'+i, parcel_id:'X'+i, cancelled:true, items:[]}
  ]).flat();
  assert.deepEqual(report(2,args,JSON.stringify(events)), {error:'TooManyScenarios'});
});

test('a raw unpaired JS surrogate is invalid in either document, never repaired into another ID', () => {
  const prior = fixture('conflict');
  const incoming = fixture('incoming');
  for (const invalid of ['\ud800', '\udfff', '\ud800\ud800', '\udc00\ud800']) {
    // Interpolate directly: JSON.stringify would escape the malformed code units.
    const bad = prior.replaceAll('D-36', invalid);
    for (const entry of [audit, review, review_with_plan]) {
      assert.deepEqual(JSON.parse(entry(bad)), { error: 'BadJson' });
    }
    assert.deepEqual(JSON.parse(preview_update(bad, incoming)), { error: 'BadJson', source: 'prior' });
    assert.deepEqual(JSON.parse(preview_update(prior, incoming.replaceAll('D-36', invalid))),
      { error: 'BadJson', source: 'incoming' });
  }
  assert.deepEqual(JSON.parse(audit(' '.repeat(524288) + '\ud800')), { error: 'InputTooLong' });
  for (const id of ['🚲', '\ufffd', 'A\u00a0B', '\\ud83d\\udeb2']) {
    assert.equal(JSON.parse(audit(prior.replaceAll('D-36', id))).order_id, JSON.parse('"' + id + '"'));
  }
});

test('only the UTF-8 file boundary removes one BOM; append already returns the plan', () => {
  const args = ['--append', '-', 'samples/conflict.json'];
  const incoming = fixture('incoming');
  const expected = report(0, args, incoming);
  assert.deepEqual(report(0, ['--review', ...args], '\ufeff' + incoming), expected);
  assert.deepEqual(report(0, ['--plan', ...args], incoming), expected);
  assert.deepEqual(report(2, args, '\ufeff\ufeff' + incoming), { error: 'BadJson', source: 'incoming' });
  assert.deepEqual(report(2, args, Buffer.from([0xed, 0xa0, 0x80])), { error: 'InvalidUtf8', source: 'incoming' });
});
