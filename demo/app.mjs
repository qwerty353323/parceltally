import { review } from '__ENGINE__';
const samples = __FIXTURES__;
const $ = id => document.getElementById(id);
const empty = id => { const parent = $(id); parent.replaceChildren(); return parent; };
function add(parent, tag, value, cls) {
  const node = document.createElement(tag);
  if (value !== undefined) node.textContent = value;
  if (cls) node.className = cls;
  parent.append(node);
  return node;
}
const titles = {
  Balanced: ['逐行相符', '当前生效清单与订单一致', '未发现同版分歧。结果只针对收到的清单。'],
  Mismatch: ['数量不符', '清单数量与订单有差异', '没有互相矛盾的候选，但至少一行数量不对。'],
  ConflictCanMatch: ['仍有争议', '有组合能对上，但不能据此确认发货', '同一包裹的最高版本仍有分歧，请向来源方核实。'],
  ConflictCannotMatch: ['清单冲突', '没有一组清单能同时满足订单', '不能从互相冲突的清单中各挑一行凑成新单。']
};
const problems = {
  InputTooLong: '超过 524,288 个 UTF-16 码元的输入上限。',
  BadJson: '请检查 JSON 语法、重复键及嵌套层数。',
  BadSchema: '字段缺失、类型不符或含额外字段。请检查',
  InvalidOrder: '需要有效订单号和至少一条应发明细。',
  InvalidExpectedLine: '应发行的编号或数量无效，或编号重复。',
  InvalidReceipt: '回执或包裹编号无效，或撤销状态与明细不一致。',
  WrongOrder: '回执属于另一笔订单。',
  IncompleteSnapshot: '需要完整清单，不能核对增量数据。',
  MissingRevision: '缺少可比较的版本号。',
  InvalidRevision: '版本号必须是正整数。',
  UnknownLine: '回执引用了订单中不存在的行。',
  RepeatedLine: '回执中出现重复的订单行。',
  InvalidUnits: '数量必须是 1 至 1,000,000 之间的整数。',
  ReusedReceiptId: '同一回执编号不能对应不同内容，请用新的回执记录更正。',
  TooManyLines: '订单不能超过 32 行。',
  TooManyParcels: '不能超过 32 个包裹。',
  TooManyReceipts: '不能超过 512 条回执。',
  TooManyScenarios: '候选组合超过 256 组。请向来源方核实，不会截断核对。'
};
const sum = rows => rows.reduce((n, x) => n + x, 0);
const ids = witness => witness.length ? witness.join(' + ') : '无回执';
let current, rawInput, page = 0, fileRequest = 0;
const pageSize = 8;

function renderTable() {
  const { lines, scenarios, expected } = current.report;
  const table = empty('matrix');
  table.setAttribute('aria-label', '每组完整回执的商品数量与应发值');
  const head = add(add(table, 'thead'), 'tr');
  for (const name of ['回执组合', ...lines, '合计']) add(head, 'th', name).scope = 'col';
  const body = add(table, 'tbody');
  const order = add(body, 'tr', undefined, 'orderrow');
  add(order, 'th', '订单应发').scope = 'row';
  for (const n of [...expected, sum(expected)]) add(order, 'td', n);
  const start = page * pageSize;
  for (const scenario of scenarios.slice(start, start + pageSize)) {
    const row = add(body, 'tr');
    add(row, 'th', ids(scenario.witness)).scope = 'row';
    scenario.totals.forEach((n, i) => {
      const delta = n - expected[i];
      const cell = add(add(row, 'td'), 'span', n, 'cell ' + (delta === 0 ? 'exact' : delta > 0 ? 'high' : 'low'));
      if (delta !== 0) add(cell, 'small', ' (' + (delta > 0 ? '+' : '') + delta + ')');
    });
    add(row, 'td', sum(scenario.totals));
  }
  $('pager').textContent = scenarios.length > pageSize
    ? (start + 1) + '–' + Math.min(start + pageSize, scenarios.length) + ' / ' + scenarios.length + ' 组'
    : scenarios.length + ' 组完整组合';
  $('pages').hidden = scenarios.length <= pageSize;
  $('prev').disabled = page === 0;
  $('next').disabled = start + pageSize >= scenarios.length;
}

function renderProof() {
  const { report, blockers, support } = current;
  const proof = empty('proof');
  if (blockers.length > 1) {
    add(proof, 'h4', blockers.map(b => b.line_id).join('、') + ' 无法同时达标');
    add(proof, 'p', '下面的回执组合分别只差其中一行。');
    for (const blocker of blockers) {
      const line = add(proof, 'div', undefined, 'trace');
      add(line, 'b', ids(blocker.witness));
      add(line, 'div', '对不上：' + blocker.line_id);
    }
  } else if (blockers.length === 1) {
    const name = blockers[0].line_id;
    const i = report.lines.indexOf(name);
    const nums = [...new Set(report.scenarios.map(s => s.totals[i]))].sort((a, b) => a - b);
    add(proof, 'h4', name + ' 在所有组合中都不符');
    add(proof, 'p', '应发 ' + report.expected[i] + ' 件，清单中能得到的数量：' + nums.join('、') + '。');
  } else {
    const s = report.scenarios.find(s => s.totals.every((n, i) => n === report.expected[i]));
    add(proof, 'h4', '一组逐行相符的回执');
    add(add(proof, 'div', undefined, 'trace'), 'b', ids(s.witness));
    add(proof, 'p', support.length ? '还有其他候选。请核实最高版本，不要自动选择这组回执。' : '各包裹按最高版本取整份清单。');
  }
  const sources = empty('sources');
  let parcel;
  for (const row of support) {
    if (parcel !== row.parcel_id) {
      parcel = row.parcel_id;
      add(sources, 'h4', '待核实 · ' + parcel + ' · 版本 ' + row.revision);
    }
    const line = add(sources, 'div', undefined, 'source');
    add(line, 'b', row.sources.join(' / '));
    add(line, 'small', row.exact_in + ' 组整单匹配');
  }
  if (report.superseded.length) {
    add(sources, 'h4', '已排除的旧版回执');
    add(sources, 'p', report.superseded.join('、'));
  }
  if (report.replays) add(sources, 'p', '同一回执重复投递 ' + report.replays + ' 次，未重复计入。');
}

function render(result, input, sample) {
  rawInput = input;
  current = result;
  page = 0;
  const r = result.report;
  const [status, headline, note] = titles[r.verdict];
  for (const b of $('cases').querySelectorAll('button')) {
    b.setAttribute('aria-pressed', String(b.dataset.case === sample));
  }
  $('summary').dataset.kind = r.verdict;
  $('outcome').textContent = status;
  const n = r.scenarios.length;
  const sameTotal = r.scenarios.every(s => sum(s.totals) === sum(r.expected));
  $('headline').textContent = r.verdict === 'ConflictCannotMatch' && sameTotal
    ? '都是 ' + sum(r.expected) + ' 件，没有一组完全相符' : headline;
  $('reason').textContent = r.joint_gap ? '每一行单独都能对上，但不能把同一包裹的不同清单拼在一起。' : note;
  $('hits').textContent = r.scenarios.filter(s => s.totals.every((x, i) => x === r.expected[i])).length + ' / ' + n;
  $('order').textContent = (sample ? '示例订单 ' : '订单 ') + r.order_id + '　·　' + r.parcels.length + ' 个包裹　·　' + r.lines.length + ' 条订单行';
  $('raw').textContent = JSON.stringify(result, null, 2);
  renderTable();
  renderProof();
}

function evaluate(raw, sample) {
  // Never parse and re-encode input in JS. That would lose duplicate keys
  // and could round non-integers before the strict MoonBit decoder sees them.
  const result = JSON.parse(review(raw));
  if ('error' in result) {
    const [code, ...values] = Array.isArray(result.error) ? result.error : [result.error];
    const detail = result.path !== undefined ? ' ' + (result.path || '根节点') : values.join(' / ');
    $('error').textContent = (problems[code] ?? code) + detail;
    return false;
  }
  render(result, raw, sample);
  return true;
}

for (const button of $('cases').querySelectorAll('button')) {
  button.addEventListener('click', () => evaluate(samples[button.dataset.case], button.dataset.case));
}
$('prev').onclick = () => { page--; renderTable(); };
$('next').onclick = () => { page++; renderTable(); };
$('edit').onclick = () => {
  fileRequest++;
  $('run').disabled = false;
  $('input').value = rawInput;
  $('file').value = '';
  $('filename').textContent = '';
  $('error').textContent = '';
  $('editor').showModal();
  $('input').focus();
};
$('close').onclick = $('cancel').onclick = () => $('editor').close();
$('input').oninput = () => {
  fileRequest++;
  $('error').textContent = '';
  $('filename').textContent = '';
  $('file').value = '';
  $('run').disabled = false;
};
$('file').onchange = async () => {
  const file = $('file').files[0];
  if (!file) return;
  const request = ++fileRequest;
  $('filename').textContent = file.name;
  $('input').value = '';
  $('error').textContent = '';
  $('run').disabled = true;
  if (file.size > 3 * 524288 + 3) {
    $('error').textContent = problems.InputTooLong;
    return;
  }
  try {
    const text = new TextDecoder('utf-8', { fatal: true }).decode(await file.arrayBuffer());
    if (request !== fileRequest) return;
    if (text.length > 524288) $('error').textContent = problems.InputTooLong;
    else $('input').value = text;
  } catch {
    if (request !== fileRequest) return;
    $('error').textContent = '文件读取失败。请选择 UTF-8 格式的 JSON 文件。';
  } finally {
    if (request === fileRequest) $('run').disabled = !$('input').value;
  }
};
$('form').onsubmit = e => {
  e.preventDefault();
  if (evaluate($('input').value)) $('editor').close();
};
$('download').onclick = () => {
  const url = URL.createObjectURL(new Blob([$('raw').textContent + '\n'], {type: 'application/json'}));
  const link = document.createElement('a');
  link.href = url;
  link.download = 'parceltally-review.json';
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
};
evaluate(samples.conflict, 'conflict');
