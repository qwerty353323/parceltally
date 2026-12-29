import { review_with_trees, preview_update_with_trees } from '__ENGINE__';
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
let current, original, rawInput, incoming, editingAppend = false;
let page = 0, fileRequest = 0;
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

// Draw only compact trees. Long IDs and large fan-outs keep the textual
// controls; they are never truncated into ambiguous labels.
function overview(parent, tree) {
  const {nodes, worst_questions: depth} = tree;
  if (depth > 3 || nodes[0].remaining > 6 || nodes.some(n =>
    n.sources.length > 1 || !/^[a-zA-Z0-9_.-]{1,5}$/.test(n.line_id ?? n.sources[0]) ||
    n.branches.some(e => e.units > 999))) return () => {};
  function shape(tag, attrs, text) {
    const el = document.createElementNS('http://www.w3.org/2000/svg', tag);
    for (const [key,val] of Object.entries(attrs)) el.setAttribute(key, val);
    if (text !== undefined) el.textContent = text;
    return el;
  }
  const diagram = shape('svg', {viewBox:'0 0 ' + (depth*116+62) + ' ' + (nodes[0].remaining*34),
    class:'diagram', 'aria-hidden':'true'});
  const marks = [];
  let leaf = 0;
  function place(index, level) {
    const n = nodes[index], x = 2+116*level;
    const top = leaf;
    if (!n.branches.length) leaf++;
    const children = n.branches.map(e => ({ ...e, y:place(e.child,level+1) }));
    const y = 17*(top+leaf);
    for (const e of children) {
      const branch = shape('g',{});
      branch.append(shape('path',{d:'M' + (x+58) + ' ' + y + ' H' + (x+70) +
        ' V' + e.y + ' H' + (x+116)}));
      branch.append(shape('text',{x:x+93,y:e.y+4}, e.units));
      marks[e.child].branch = branch;
      diagram.append(branch);
    }
    const label = shape('g',{class:n.branches.length ? 'ask' : 'leaf'});
    label.append(shape('rect',{x,y:y-12,width:58,height:24,rx:7}),
      shape('text',{x:x+29,y:y+4},n.line_id ?? n.sources[0]));
    diagram.append(label);
    marks[index] = {label};
    return y;
  }
  place(0,0);
  parent.append(diagram);
  return path => {
    const live = new Set([0,...path.map(p => p.child)]);
    marks.forEach(({label,branch},i) => {
      label.classList.toggle('chosen',live.has(i));
      branch?.classList.toggle('chosen',live.has(i));
    });
  };
}

// A path is local to one report and one parcel. The bridge decides which
// question comes next; this view never merges quantities or edits evidence.
function renderInterviews() {
  const panel = empty('interviews');
  panel.hidden = !current.trees.length;
  if (panel.hidden) return;
  for (const [i, tree] of current.trees.entries()) {
    const path = [];
    const article = add(panel, 'details', undefined, 'interview');
    article.open = i === 0;
    const heading = add(article, 'summary');
    add(heading, 'b', '按答案追问 · 包裹 ' + tree.parcel_id + ' / 版本 ' + tree.revision);
    add(heading, 'span', '固定短清单 ' + tree.fixed_questions + ' 问　→　逐步核实最多 ' +
      tree.worst_questions + ' 问');
    const body = add(article, 'div', undefined, 'interview-body');
    const session = add(body, 'div', undefined, 'session');
    const note = add(body, 'div', undefined, 'interview-note');
    const showPath = overview(note, tree);
    add(note, 'b', tree.optimal ? '已保证最坏情况下问得最少' :
      '最少需要 ' + tree.lower_bound + ' 至 ' + tree.worst_questions + ' 问（最坏情况）');
    add(body, 'p', '只回答这个包裹的数量。回答不会改变核对结果，也不写入报告。', 'read-only');
    function show(moveFocus) {
      showPath(path);
      session.replaceChildren();
      const node = tree.nodes[path.at(-1)?.child ?? 0];
      const trail = add(session, 'div', undefined, 'trail');
      add(trail, 'span', tree.nodes[0].remaining + ' 份候选');
      for (const step of path) add(trail, 'span', step.line + ' = ' + (step.units ?? '其他'));
      const prompt = add(session, 'h4', undefined, 'prompt');
      prompt.tabIndex = -1;
      const actions = add(session, 'div', undefined, 'options');
      if (!node) {
        prompt.textContent = '没有对应清单，请向来源方索取新的完整回执。';
      } else if (!node.branches.length) {
        prompt.textContent = '对应回执：' + node.sources.join(' / ');
      } else {
        prompt.textContent = '第 ' + (path.length + 1) + ' 问：' + node.line_id + ' 有几件？';
        const answer = edge => {
          path.push({ line: node.line_id, units: edge?.units, child: edge?.child ?? -1 });
          show(true);
        };
        const label = edge => {
          const next = tree.nodes[edge.child];
          return edge.units + ' 件 · ' + (next.branches.length ?
            '剩 ' + next.remaining + ' 份，接着问 ' + next.line_id : '确定一份清单');
        };
        if (node.branches.length <= 6) {
          for (const edge of node.branches) {
            const b = add(actions, 'button', label(edge), 'quantity');
            b.onclick = () => answer(edge);
          }
        } else {
          const list = add(actions, 'select');
          list.setAttribute('aria-label', prompt.textContent);
          for (const edge of node.branches) add(list, 'option', label(edge));
          add(actions, 'button', '确认数量', 'quantity').onclick = () => answer(node.branches[list.selectedIndex]);
        }
        add(actions, 'button', '其他数量').onclick = () => answer();
      }
      if (path.length) {
        const controls = add(session, 'div', undefined, 'retrace');
        add(controls, 'button', '退回上一问').onclick = () => { path.pop(); show(true); };
        if (path.length > 1) {
          add(controls, 'button', '从头核实').onclick = () => { path.length = 0; show(true); };
        }
      }
      if (moveFocus) prompt.focus();
    }
    show(false);
  }
}

// Only compare answers against the already projected, whole options from
// MoonBit. Never feed an interview answer back as a new receipt.
function renderQuestions() {
  const box = empty('questions');
  box.hidden = !current.plan.length;
  if (box.hidden) return;
  add(box, 'h4', '也可以按固定清单一次核实');
  add(box, 'p', '只填这个包裹的数量，不填整单合计。回答只区分已有记录，不更改核对结果。');
  for (const [i, plan] of current.plan.entries()) {
    const part = add(box, 'details');
    part.open = i === 0;
    add(part, 'summary', '包裹 ' + plan.parcel_id + ' · 版本 ' + plan.revision +
      '  ·  ' + plan.options.length + ' 份候选');
    const form = add(part, 'div', undefined, 'question-body');
    const feedback = add(form, 'p', undefined, 'answer');
    feedback.setAttribute('role', 'status');
    const fields = add(form, 'div', undefined, 'ask-row');
    const selectors = plan.questions.map((question, col) => {
      const label = add(fields, 'label');
      add(label, 'span', question.line_id + ' 有几件？');
      const select = add(label, 'select');
      add(select, 'option', '请选择').value = '';
      const numbers = [...new Set(plan.options.map(o => o.answers[col]))];
      for (const n of numbers.sort((a,b) => a - b)) add(select, 'option', n + ' 件').value = String(n);
      add(select, 'option', '其他数量').value = 'other';
      return select;
    });
    feedback.before(fields);
    function identify() {
      const matches = plan.options.filter(option => selectors.every((s, j) =>
        !s.value || s.value === String(option.answers[j])));
      const complete = selectors.every(s => s.value !== '');
      if (!matches.length) {
        feedback.textContent = '没有对应清单。请向来源方索取新的完整回执。';
      } else if (!complete) {
        feedback.textContent = '还有 ' + matches.length + ' 份候选。请核实上面列出的数量。';
      } else {
        feedback.textContent = '对应回执：' + matches[0].sources.join(' / ') + '。请继续核实完整清单。';
      }
    }
    for (const field of selectors) field.onchange = identify;
    identify();
    const why = add(form, 'details', undefined, 'why');
    add(why, 'summary', '为什么问这 ' + plan.questions.length + ' 项？');
    for (const q of plan.questions) {
      add(why, 'p', '不问 ' + q.line_id + '，其余问题无法区分 ' +
        q.left_source + ' 和 ' + q.right_source + '。');
    }
  }
}

const changeNames = {
  NewParcel: '新增包裹', HigherRevision: '版本更新',
  MoreAlternatives: '新增同版分歧', Corroborated: '同内容新增佐证'
};

function renderChanges(sample) {
  const u = current.update;
  $('changes').hidden = !u;
  $('tryFix').hidden = !!u || sample !== 'conflict';
  $('append').textContent = u ? '改预览回执…' : '追加回执…';
  $('editText').textContent = u ? '编辑原订单' : '导入或编辑 JSON';
  const list = empty('changeList');
  if (!u) return;
  $('transition').textContent = titles[u.before][0] + ' → ' + titles[current.report.verdict][0];
  if (!u.changes.length) add(list, 'p', '生效的清单没有变化。');
  for (const c of u.changes) {
    const row = add(list, 'div', undefined, 'change-row');
    const version = c.previous_revision && c.previous_revision !== c.revision
      ? c.previous_revision + ' → ' + c.revision : String(c.revision);
    add(row, 'b', '包裹 ' + c.parcel_id + ' · ' + changeNames[c.kind] + ' · 版本 ' + version);
    add(row, 'span', '新生效：' + c.activated.join('、'));
    if (c.displaced.length) add(row, 'span', '被取代：' + c.displaced.join('、'));
  }
  $('late').textContent = u.historical.length ? '本次收到的旧版（不计入）：' + u.historical.join('、') : '';
  $('replays').textContent = '新增重复投递 ' + u.replays_added + ' 次，不重复计数。每次预览都从原单开始。';
}

function render(result, sample) {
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
  renderInterviews();
  renderTable();
  renderProof();
  renderQuestions();
  renderChanges(sample);
}

function evaluate(raw, sample, append = false) {
  // Preserve duplicate keys and unrounded numbers in both documents.
  const result = JSON.parse(append ? preview_update_with_trees(rawInput, raw) : review_with_trees(raw));
  if ('error' in result) {
    const [code, ...values] = Array.isArray(result.error) ? result.error : [result.error];
    const detail = result.path !== undefined ? ' ' + (result.path || '根节点') : values.join(' / ');
    const source = result.source === 'incoming' ? '追加回执：' : result.source === 'prior' ? '原订单：' : '';
    $('error').textContent = source + (problems[code] ?? code) + detail;
    return false;
  }
  if (append) {
    incoming = raw;
    render(result, original.sample);
  } else {
    rawInput = raw;
    incoming = '';
    original = { result, sample };
    render(result, sample);
  }
  return true;
}

for (const button of $('cases').querySelectorAll('button')) {
  button.addEventListener('click', () => evaluate(samples[button.dataset.case], button.dataset.case));
}
$('prev').onclick = () => { page--; renderTable(); };
$('next').onclick = () => { page++; renderTable(); };
$('undo').onclick = () => {
  incoming = '';
  render(original.result, original.sample);
  $('append').focus({ preventScroll: true });
};
$('tryFix').onclick = () => {
  if (evaluate(samples.incoming, undefined, true)) $('undo').focus({ preventScroll: true });
};
function openEditor(append) {
  fileRequest++;
  editingAppend = append;
  $('edit-heading').textContent = append ? '追加完整回执 · 仅预览' : '核对自己的订单';
  $('instructions').textContent = append
    ? '粘贴或选择一个回执数组，不是整张订单。始终与原单比较，不覆盖、不累加。'
    : '粘贴一个完整批次，或选择 UTF-8 格式的 JSON 文件。不会上传或保存输入。';
  $('input').setAttribute('aria-label', append ? '追加回执 JSON 数组' : '订单批次 JSON');
  $('run').textContent = append ? '预览变化' : '开始核对';
  $('run').disabled = false;
  $('input').value = append ? incoming || (original.sample === 'conflict' ? samples.incoming : '[]') : rawInput;
  $('file').value = '';
  $('filename').textContent = '';
  $('error').textContent = '';
  $('editor').showModal();
  $('input').focus();
}
$('edit').onclick = () => openEditor(false);
$('append').onclick = () => openEditor(true);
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
  if (evaluate($('input').value, undefined, editingAppend)) $('editor').close();
};
$('download').onclick = () => {
  const url = URL.createObjectURL(new Blob([$('raw').textContent + '\n'], {type: 'application/json'}));
  const link = document.createElement('a');
  link.href = url;
  link.download = current.update ? 'parceltally-preview.json' : 'parceltally-review.json';
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
};
evaluate(samples.conflict, 'conflict');
