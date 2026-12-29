// Generate one offline HTML file; no server, packages or external scripts.
import { readFile, writeFile, mkdir } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import assert from 'node:assert/strict';
import { review_with_plan, preview_update, review_with_trees, preview_update_with_trees } from '../_build/js/release/build/bridge/bridge.js';

const root = new URL('../', import.meta.url);
const read = path => readFile(new URL(path, root), 'utf8');
const expected = { conflict: 'ConflictCannotMatch', possible: 'ConflictCanMatch', corrected: 'Balanced', interview: 'ConflictCanMatch' };
const samples = {};
for (const [name, verdict] of Object.entries(expected)) {
  samples[name] = await read('samples/' + name + '.json');
  assert.equal(JSON.parse(review_with_plan(samples[name])).report?.verdict, verdict);
}
samples.incoming = await read('samples/incoming.json');
const plan = JSON.parse(review_with_plan(samples.conflict)).plan;
assert.deepEqual(plan[0].questions.map(x => x.line_id), ['A']);
const preview = JSON.parse(preview_update(samples.conflict, samples.incoming));
assert.equal(preview.report.verdict, expected.corrected);
assert.deepEqual(preview.report.scenarios[0].totals, [2,2,2]);
assert.deepEqual(preview.update.changes[0].displaced, ['q-a','q-b','q-c']);
assert.deepEqual(preview.update.historical, ['late']);
assert.equal(preview.update.replays_added, 1);
const {trees, ...unchanged} = JSON.parse(review_with_trees(samples.interview));
assert.deepEqual(unchanged, JSON.parse(review_with_plan(samples.interview)));
const [tree] = trees;
assert.deepEqual([tree.fixed_questions, tree.worst_questions, tree.optimal], [3,2,true]);
const rootQuestion = tree.nodes[0];
assert.equal(rootQuestion.line_id, 'A');
assert.deepEqual(rootQuestion.branches.map(edge => tree.nodes[edge.child].line_id), ['B','C']);
const after = JSON.parse(preview_update_with_trees(samples.conflict, samples.incoming));
assert.deepEqual(after, {...preview, trees: []});
const binary = await readFile(new URL('_build/js/release/build/bridge/bridge.js', root));
const engine = 'data:text/javascript;base64,' + binary.toString('base64');
const app = (await read('demo/app.mjs'))
  .replace('__ENGINE__', () => engine)
  .replace('__FIXTURES__', () => JSON.stringify(samples).replaceAll('<', '\\u003c'));
assert(!/<\/script/i.test(app));
const readStyle = await read('demo/style.css');
const html = (await read('demo/index.html'))
  .replace('/*__STYLE__*/', () => readStyle)
  .replace('/*__APP__*/', () => app);
assert(!/__ENGINE__|__FIXTURES__|\/\*__(STYLE|APP)__\*\//.test(html));
const output = new URL('_build/demo/index.html', root);
await mkdir(new URL('.', output), { recursive: true });
await writeFile(output, html, 'utf8');
console.log('Offline demo:', fileURLToPath(output));
