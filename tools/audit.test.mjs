import { test } from 'node:test';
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
  assert.equal(run(['--help']).status, 0);
  for (const args of [['--unknown'], ['a', 'b']]) {
    const sub = run(args);
    assert.equal(sub.status, 2);
    assert.equal(sub.stdout, '');
    assert.match(sub.stderr, /Usage:/);
  }
});
