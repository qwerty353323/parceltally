# ParcelTally · 同一包裹的冲突清单核对

ParcelTally 是一个 MoonBit 核对库。输入一张订单和一批**完整包裹快照**，核查是否存在一组不自相矛盾的发货明细，并返回可以追查的回执编号。仅检查已给出的证据，不判断仓库实际装了什么，也不操作发货系统。

[![ParcelTally CI](https://github.com/qwerty353323/parceltally/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/qwerty353323/parceltally/actions/workflows/ci.yml)

## 不装开发环境，先试一次核对

登录 GitHub，打开 [Actions 运行列表](https://github.com/qwerty353323/parceltally/actions/workflows/ci.yml)，选最近一次成功的 `main` 构建，在页面底部 **Artifacts** 下载 `ParcelTally-offline`，解压后双击 `index.html`。构建产物保留 30 天，超过期限可按下文从源码生成。

1. 打开第一份样例，三种装箱方案都满 6 件，却没有一种符合所有订单行。
2. 选择包裹 Q 的 A 有 1 件。页面能定位回执 q-a，但订单并不会因此通过。
3. 点「试一笔更正」。看 Q 的新版本如何消除冲突、旧版和重传为何没多算；点「返回原单」即可比较。
4. 选「04 按回答追问」。先试 A 有 1 件，再退回改成 2 件。下一问会从 B 变成 C，四份候选不必每次都问完三行。

## 为什么不能把每行分别挑到对为止

订单要 A、B、C 各 2 件。P 的清单是 (1, 1, 1)。Q 的版本 3 有三个互斥的完整快照：

| 选取的 Q 回执 | Q 的明细 A/B/C | 加上 P 后 | 总件数 | 正好达标的行 |
|---|---:|---:|---:|---|
| q-a | 1 / 2 / 0 | 2 / 3 / 1 | 6 | A |
| q-b | 2 / 0 / 1 | 3 / 1 / 2 | 6 | C |
| q-c | 0 / 1 / 2 | 1 / 2 / 3 | 6 | B |

总数始终是 6，每一行都能单独找到正好 2 件的证据，但没有一次完整选择能得到 (2, 2, 2)。结果为 `ConflictCannotMatch`，`joint_gap=true`。不能把三张单据各挑一行拼成一张从未出现过的清单。若同一来源给出 Q 的新权威版本 4 = (1, 1, 1)，旧分歧才被覆盖。

## 在自己的 MoonBit 项目里调用

有两种试用方式：直接克隆本仓库按下一节运行；或在独立模块中引入本库。仓库的 CI 会真正在新模块中编译运行下面这段代码，使用本次 `moon package` 生成的归档，不从当前源码目录导入。

- 本地验证：在仓库根目录执行 `python3 .github/scripts/check_package.py`（Python 3.10+、MoonBit、Node.js 24），不需要登录。
- 从 [Mooncakes](https://mooncakes.io/docs/qwerty353323/parceltally) 安装：在自己的模块下执行 `moon add qwerty353323/parceltally@0.1.0`。

新建目录 `trial`，写入以下两个文件，在模块根目录执行 `moon run trial --target js`。

**trial/moon.pkg**

```moonbit
import {
  "moonbitlang/core/json",
  "qwerty353323/parceltally" @tally,
}

pkgtype(kind: "executable")
```

**trial/main.mbt**

```moonbit
///|
fn receipt(id : String, version : Int, n : Int) -> @tally.Receipt {
  {
    id,
    order_id: "D",
    parcel_id: "Q",
    revision: Some(version),
    complete: true,
    cancelled: false,
    items: [{ line_id: "A", units: n }],
  }
}

///|
fn main {
  let prior : @tally.Batch = {
    order_id: "D",
    expected: [{ line_id: "A", units: 2 }],
    receipts: [receipt("a", 3, 1), receipt("b", 3, 2)],
  }
  let original = @tally.reconcile(prior).unwrap()
  println(@json.to_json(original.verdict).stringify())
  let plan = original.verification_plan()[0]
  println(plan.questions[0].line_id)
  let fix = receipt("c", 4, 2)
  let updated = @tally.reconcile_update(prior, [fix, fix]).unwrap()
  println(@json.to_json(updated.report.verdict).stringify())
  println(updated.replays_added)
}
```

**预期输出**

```text
"ConflictCanMatch"
A
"Balanced"
1
```

一份旧回执单独看刚好符合订单，但同版还有另一份，所以第一步仍有争议。新版本替代旧版后才明确相符，重复的 `c` 只计一次。以上数据固定且有效，故使用 `unwrap()`；实际处理用户输入时请像 [example/main.mbt](example/main.mbt) 一样处理 `Err` 分支。

## 运行

本仓库的 CI 使用 `moonc v1.0.0-rc3+59b6157b9` 和 Node.js 24。请安装对应版本的 MoonBit 工具链和 core，用 `moonc -v` 核对编译器版本。

```sh
moon fmt --check
moon check --target js --deny-warn
moon test --target js --deny-warn
moon build --target js --release --deny-warn
moon run example --target js
```

`example/main.mbt` 是更小的两色例子：结果只有红 2 蓝 1 或红 1 蓝 2，不可能红蓝各 2。三色反例在 `reconcile_test.mbt` 的 “every line is independently attainable” 用例中。

### 从 JSON 文件核对一单

在仓库根目录先执行上面的 JS 发布构建，再任选一条命令（不需要 npm 安装依赖）：

```sh
node tools/audit.mjs --review --pretty samples/corrected.json
node tools/audit.mjs --review --pretty samples/conflict.json
node tools/audit.mjs --review --pretty samples/possible.json
node --test tools/audit.test.mjs
```

| 样例 | 结果 | 进程退出码 |
|---|---|---:|
| [更正先到](samples/corrected.json) | 高版本的 2/2/2 生效，旧版不再计入 | 0 |
| [总数相等](samples/conflict.json) | 每个候选都共 6 件，但没有 2/2/2 | 1 |
| [一组能对上](samples/possible.json) | 发货与撤销存在同版争议，须复核 | 1 |

输入为单个 UTF-8 JSON 对象，文件名 `-` 表示标准输入。不加选项时只输出原始报告；`--plan` 已包含复核结果，`--append` 已包含 `--plan` 及更正差异，与这些选项合用不会重复计算。退出码 1 表示核对有效但有数量差异或未解决的冲突；2 表示无法得出结论，例如文件读取失败、非法编码、格式错误或超出计算边界。命令不改写文件，也不联网。

### 不写代码也能看清冲突

完成 JS 构建后，运行 `node tools/build-demo.mjs`，双击 `_build/demo/index.html`。它把同一份 MoonBit 引擎和三份样例打包在一个 HTML 文件里，打开时不需要 Node、服务器或联网。

1. 选「明细冲突」：看三组总数均为 6，观察 A 和 B 为什么不能同时达标。
2. 选「发货与撤销」：检查两张同内容回执为何算一组，以及同版撤销为何仍需复核。
3. 选「新版更正」：检查 Q 的版本 4 如何替代版本 3，即使旧版后到也不改变结论。

在第一份样例下，试着选“包裹 Q 内 A 有几件”。选择 1 件能定位到 q-a，但整单仍然不符；选“其他数量”则不会猜测。点「试一笔更正」预览版本 4、旧版撤销和重复投递，点「返回原单」还原。两步都不会覆盖输入。

点「导入或编辑 JSON」可在本机试验其他脱敏清单。点「追加回执」单独导入回执数组；每次均与原单比较，不会叠加上一次预览。页面按完整组合分页，不抽样；下载的 JSON 报告包含全部组合和回执 ID。

## 接口与约定

- 包路径为 `qwerty353323/parceltally`。入口 `reconcile(Batch) -> Result[Report, Problem]`；公开类型见 [pkg.generated.mbti](pkg.generated.mbti)。不会就地排序或改动输入。
- 每批一个 `order_id`。用订单行 ID，不用可重复出现的 SKU。订单行与快照行都不能重复，数量必须是正整数。标识符不转小写、不去零、不自动修剪空白，长 1–128 个 UTF-16 码元。当前主分支拒绝首尾的 Unicode 空白（如不换行空格、全角空格），保留内部空白。
- `Receipt.id` 是回执身份，`parcel_id` 是稳定的包裹身份。相同回执 ID 必须在规范化后完全一致；内容变化直接报错。同包裹的同版同内容即使 ID 不同也只计一次，所有来源保留在 `Choice.sources`。
- `complete=true` 由调用方确认。非撤销清单至少有一行，未列出的订单行视为 0；撤销必须明确标为 `cancelled=true` 且清单为空。不能把补发增量、局部更新或缺列记录当成完整快照。
- `revision` 是单个包裹内可比的正整数，较高版本完整覆盖旧版，包括对撤销后的更正。不能用回执到达时间代替。不同系统的编号没有共同语义时必须先在上游核实。
- 先校验所有回执（包括旧版），再按包裹取最高版，每个包裹只选一张完整清单。假设不同包裹的选择独立；若一次修订必须跨箱同时生效，或换单号后无法关联原包裹，本模型不适用。
- 合法输入按 MoonBit 字符串顺序输出各编号（当前工具链先比长度再比码元）。输入先后不影响结果。非法输入返回先遇到的错误，不承诺所有错误的顺序。

| 结果 | 如何解读 |
|---|---|
| `Balanced` | 已提供的非冲突证据与订单逐行相符，不是签收或实际装箱证明。 |
| `Mismatch` | 没有同版歧义，但有数量差异。空回执表示已观察到 0 件，不代表实物未发。 |
| `ConflictCanMatch` | 存在数量完全相符的候选，仍有冲突，必须核实。 |
| `ConflictCannotMatch` | 所有整包组合都无法匹配，不能靠挑选清单消除差异。 |
| `Err(problem)` | 输入无效或超过计算边界，没有可用的核对结论。 |

`Report.lines` 给出全部数值向量的顺序。`scenarios` 保留每一种组合，`witness` 按包裹顺序给出代表性回执 ID；同总量但来源不同的组合不合并。`evidence` 给出每一行最少、最多和恰好达标的组合数 `exact_in`。它不是概率。最少和最多之间可能有空档。`joint_gap` 只在每行都能分别达标、但无法同时达标时为真。`superseded` 是低版本回执 ID，`replays` 是重复收到同一 ID 的次数。

### 哪几行不能同时对上？

当核对结果没有一组完整匹配时，调用 `report.blocking_set()`。返回一组不能同时满足的订单行，去掉其中任意一行，其余**组内**的行就能同时满足。每项的 `witness` 给出这次反证所用的回执 ID。若已有完整匹配，返回空数组，即使仍有冲突也一样。

例如，同一包裹有三份清单，分别只含 AB、AC、BC，而订单要求 ABC 各 1 件。任意两行都能同时对上，三行却不行。结果会列出 A、B、C，并分别用 BC、AC、AB 作证。这是一组不可再删的解释，不保证行数全局最少，也不指认实际装错了哪一行。

### 更正到达后，哪些证据变了？

`reconcile_update(prior, incoming)` 在不改写原批次的前提下，比较追加一批完整回执前后的核对结果。返回 `before`（原结论）、`report`（新报告）及下列差异：

- `changes`：按包裹列出新增包裹、更高版本、同版本候选增加或仅增加佐证。每项有新生效和被取代的回执 ID。一次既有新候选又有佐证时，按候选增加处理。
- `historical`：本次首次收到、但在最终版本下已过时的 ID。旧回执晚到不会覆盖已经生效的更正。
- `replays_added`：新增的重复投递次数，不含原批次已有的重复。

两次核对都必须有效，合计仍限 512 条回执。这里比较的是整批前后，并非逐条重放，也不保存或修改业务数据。若先前已超过组合上限，合入权威更正后可直接对合并批次调用 `reconcile`，不从无效的旧报告推导差异。

### 从两个文件复现一次更正

```sh
node tools/audit.mjs --plan --pretty samples/conflict.json
node tools/audit.mjs --append samples/incoming.json --pretty samples/conflict.json
```

第一条命令退出码为 1：三份清单都对不上整单。第二条以原批次为基准，追加 [一组新回执](samples/incoming.json)，退出码为 0。检查输出中的三个独立事实，而不只是最终数量：

- `update.changes`：Q 从版本 3 升到 4，`fix` 取代 `q-a / q-b / q-c`，整单成为 2/2/2。
- `update.historical`：晚到的版本 2 撤销单 `late` 没有覆盖更正。
- `update.replays_added`：`fix` 重传了一次，不会多算一箱。

`--append` 后面跟**回执数组**，最后一个参数是**原订单批次**。任一文件可用 `-` 从标准输入读取，但不可两者同时使用。两份输入各自受 524,288 个 UTF-16 码元上限约束，回执条数按合并后计算。

JS 用 `JSON.parse(preview_update(priorText, incomingText))`。成功返回 `review_with_plan` 的新结果和 `update` 差异；只比较，不写入，不把多个订单拼接。格式错误的 `source` 是 `prior` 或 `incoming`；例如新回执第一行数量写成 `1e0`，路径是 `/0/items/0/units`。错单、回执编号被改用或超限等业务错误只返回 `error`，不返回部分报告。

### 计算边界

每批最多 32 行、32 个包裹、512 条回执，一行最多 1,000,000 件，单行累计不超过 32,000,000。按各包裹去重后的候选数相乘，最多 256 个组合。超限返回 `TooManyScenarios`，不截断、不抽样。计算不需要联网、当前时钟或数据库。

### 可选的本地 JSON 演示接口

编译 JS 后，`_build/js/release/build/bridge/bridge.js` 导出 ES 函数 `audit(text)`。传入 JSON 字符串，得到报告或含 `error` 的 JSON 字符串。示例：

```json
{
  "order_id":"T",
  "expected":[{"line_id":"L","units":2}],
  "receipts":[
    {"id":"r1","order_id":"T","parcel_id":"Q","revision":1,
     "complete":true,"cancelled":false,"items":[{"line_id":"L","units":2}]}
  ]
}
```

CLI 按 UTF-8 解码每份文件或标准输入，允许开头有一个 BOM。直接调用桥接层时请传不带 BOM 的 JSON 字符串。当前主分支对原始或转义的孤立 UTF-16 代理项均返回 `BadJson`，不替换字符。

适配器只接受指定字段，拒绝重复键、未知字段、非整数写法、超过 524,288 个 UTF-16 码元的输入。外部接口需要明确映射，不要把原始物流通知直接送入。实际接入前请用脱敏样本核实版本与完备性语义。

在 MoonBit 中可以单独使用 `@bridge.decode(text)` 做格式检查。比如第二行数量写成 `1e0` 时会返回 `Err(BadSchema("/expected/1/units"))`。位置按 JSON Pointer 表示，数组从 0 开始，空字符串表示根节点。原来的 `audit(text)` 仍只返回错误码。能解码不代表订单合法，还需要调用 `reconcile`。

### 有多个候选时，先核实哪张清单？

`report.choice_support()` 只列出最高版仍有争议的包裹。每组 `sources` 是内容相同的回执，`exact_in` 是选用这组清单后能使**整单**吻合的组合数；不等于上面逐行统计的 `LineEvidence.exact_in`。如果有解，`matching_witness` 给出一组完整回执。0 表示这组清单和当前证据无法共同满足订单，不证明它就是错的。不要据此自动删单或发货。

JS 端调用 `JSON.parse(review(text))` 可一次取得 `{report, blockers, support}`；`report` 与原 `audit` 的成功结果相同。格式错误返回 `{error:"BadSchema",path:"/…"}`，其他错误仍为 `{error:…}`，不返回部分报告。

### 仓库要核实哪几种商品？

`report.verification_plan()` 逐个检查同版有争议的包裹。它解决的是“怎样区分已有清单”，不是“哪份清单一定正确”。在上面的三色订单中，只问**包裹 Q 里的 A 有几件**，就能区分现有三份记录：

| Q 内的 A | 对应的整份回执 | 加上 P 后 |
|---:|---|---|
| 0 | q-c | 1/2/3 |
| 1 | q-a | 2/3/1 |
| 2 | q-b | 3/1/2 |
| 其他 | 没有对应回执 | 索取新的完整清单 |

`questions` 指明要问的订单行，以及若省略该行会混淆的两个回执 ID。每个 `option.answers` 按问题顺序列出包裹内的数量；`option.sources` 保留所有同内容的来源。MoonBit 的 `plan.identify(answers)` 返回对应的回执 ID 或 `None`。即使找到候选，这里仍是整单冲突，不能推断实物或把回答当成新回执。

从全部订单行开始，按行号逆序尝试去掉问题。如果投影后两份不同的清单无法区分，则留下该问题和这对证据。结果中的任意一问都不能再删，但不承诺问题总数是所有方案中最少的。每个包裹独立处理，不再展开跨包裹组合。JS 入口为 `JSON.parse(review_with_plan(text))`，它比 `review` 的成功响应多一个 `plan` 数组；没有争议时为空。

### 能不能少问一次？

从 GitHub 源码调用 `report.short_verification_plan()` 可以试着换一组更短的问题。它不改变 `verification_plan()`、JS 核对接口或离线页的默认结果；Mooncakes 0.1.0 尚无这个新方法。

例如同一包裹在同一版本有三种清单，第二种有两份来源：

| 回执 | A | B | C |
|---|---:|---:|---:|
| a | 0 | 0 | 1 |
| b、copy | 0 | 1 | 2 |
| c | 1 | 0 | 3 |

默认方法先删 C，剩下的 A、B 都不能再删。换个问法，只问“C 有几件？”就够了。若答 2，`report.short_verification_plan()[0].identify([2])` 返回 `Some(["b", "copy"])`，而不是只取其中一份。可在仓库根目录运行 `moon test short_verification_test.mbt --target js --frozen` 复现这个例子和边界用例。

- 每个争议包裹单独计算。去重后候选清单不超过 8 份，**或**数量会随候选变化的行不超过 8 行时，保证问题数最少。两项都超过 8 时，只搜索最多 4 问的方案，找不到更短的就保留原方案，不承诺全局最少。
- 只有严格少问才换方案。新方案并列时，按 `report.lines` 中的下标序列取字典序最小者，重新生成每一问的证据。若问数相同，原问题和证据都不变。
- 搜索要求每对候选至少被一个问题区分。每对最多用一个 32 位掩码，单包裹至多 32,640 对；搜索组合会增加计算量。对延迟敏感时可继续用默认方法。

### 每个包裹最多能问几项？

如果客服每个包裹最多只能核对 5 个数量，不能把一张 6 问清单直接截短：少问一项可能就分不清两份回执。GitHub 源码提供 `report.verification_plan_within(max_per_parcel=5)`，上限可取 0 到 5，不影响前两个方法。

- 成功时返回 `Ok(plans)`，每个争议包裹都有一份问题数最少的固定清单，沿用上面的并列和证据规则。上限按包裹分别计算，不是整单总数。没有争议时，0 问也能返回空清单。
- `Err(OverQuestionLimit(id))` 指出按报告顺序第一个无法在上限内区分的包裹，不返回部分结果。这里要求问题一次选定，不考虑根据上一次回答动态追问。上限越界返回 `Err(InvalidQuestionLimit(n))`。
- 例如 33 份候选中，只有一行有 4 个可能值，其余行最多有 2 个。4 问最多区分 32 份。测试里的这组候选可以用 5 问区分，而原有方法保留 6 问。可运行上面的测试命令复现。第 5 层组合搜索有额外开销，仅在有明确问数限制时使用。

### 上一问的答案能改变下一问吗？

可以。此前的固定清单适合一次向仓库发出所有问题。若能一问一答，试试源码版的 [四选一示例](example/interview/main.mbt)：

```sh
moon run example/interview --target js
```

```text
Fixed: 3; adaptive worst case: 2; optimal: true
A=1, then B=2 -> r-2
A=2, then C=2 -> r-4
```

在[这四份清单](samples/interview.json)中，A/B/C 分别为 `111`、`121`、`211`、`212`。一次定好要问的行，缺任一行都会有两份清单无法区分。现在先问 A：答 1 就只需再问 B，答 2 就改问 C。一问最多分成两组，所以最坏情况下两问已经最少。

- `report.verification_trees()` 只为有争议的包裹生成树。每棵树从 `nodes[0]` 出发；`tree.step([1])` 给出回答 1 后的下一步，`tree.identify([1, 2])` 在本例得到 `Some(["r-2"])`。未知值、答多了或没到叶子都不能确认来源。叶子列出支持同一候选的**全部**有效回执，不等同于确认发货。
- 节点按实际答案分支。同一包裹剩余候选不超过 12 份时，枚举能区分它们的行，以「1 加最难子组的最少问数」为代价，按候选子集记忆化，等深优先行号较小者。已问过的行在子组中恒定，不用额外记录。更大子组先从固定短清单中选取使最大子组最小的行，直到能精确求解；每步消耗一项，后续仍可沿用剩余问题，故 `worst_questions` 不超过 `fixed_questions`。
- **固定 17 问，追问只需 2 问。** 测试里有一组 256 份候选，分属 17 组。第 18 行给出组号，前 17 行各自只区分本组内的候选。固定清单少问任何一组的行都会漏掉组内差异，所以需要 17 行。先问第 18 行，再问对应组的那一行，两次就能确定来源。这个构造说明为什么值得检查固定清单之外的行，并不意味着所有订单都能缩短。
- **三问内能否解决？** 对超过 12 份候选的包裹，如果仍有缩短空间，从当前下界逐层检查到 3 问。枚举所有可区分的首问（不限固定清单），要求每个未决答案子组都能在剩余问数内解决；只剩一问时，须有一行的数量两两不同。失败就提高下界，只在严格缩短时换树。只要存在最坏不超过 3 问的策略，返回的一定是最短的；超过 3 问时还要看有效分组数和上下界。这部分搜索深度固定，最坏检查 O(候选数 × 行数³) 个单元格，不建立大组的子集表。
- **候选很多，但有效问题很少。** 把候选按每行的回答分组。所有候选回答相同的行不用问；若两行只是把组名从 `0/1` 改为 `9/3`，只保留在前的一行。这样得到的不同分组方式不超过 **8** 种时，即使有 256 份候选，也保证最坏问数最少。如果原树已经一样短，只更新证明，不改提问顺序。超过 8 种仍有前述小组和三问保证，其他情形看 `optimal`。
- 例如，测试里的 13 份五行清单只含 0/1。先问第三行看似最均衡（6 份和 7 份），但 7 份那支还要问 4 次。改问第一行（8 份和 5 份），两支都只需再问 3 次，最坏从 5 问降到 4 问。3 个二选一问题最多区分 8 份，因此 4 问确实最少。
- 证明方法：一条回答路径对应满足这些数量约束的候选集合。把这个集合中所有已固定的答案作为缓存键，既不会遗漏路径约束，也不会排除任何成员。对每种还未固定的分组，递归取最难分支加一，再在问题中取最小。若有效分组数为 m，同一批固定行下的不同集合互斥，每个候选最多属于 2^m 个缓存状态；m ≤ 8 时这个上限是 256，不按候选总数指数展开。每个包裹单独计算。多做搜索是为了减少现场提问，不保证程序运行更快。
- `lower_bound` 是最坏问数的下界。大组先按各行不同数量的个数降序累乘：前 d 个因子的乘积是 d 层树可区分份数的上界。任取根后，每个分支都只能再用其余行，逐层归纳即可。只有精确求解或上下界相遇才置 `optimal=true`；否则只承诺给出的区间，不声称最优。目标不是平均耗时、总件数或全订单的联合决策。
- JS 可选 `review_with_trees(text)` 或 `preview_update_with_trees(prior, incoming)`，分别在 `review_with_plan` 或 `preview_update` 的成功响应中增加 `trees`。分支以 `units` 指向 `child` 下标；叶节点不含 `line_id`。原入口不增加计算或字段。离线页面使用新入口；更正后按生效版本重新开始问答，用户的回答不写入下载报告。**这些方法在 GitHub 主分支，未包含在 Mooncakes 0.1.0。**

## 独立验证

[问答树测试](interview_test.mbt)穷举三行二值的全部 247 个争议候选集合，用独立的「给定层数可否区分」递归核验最坏深度，逐条答案路径回查来源；另测 12/13 份的切换、32 行和 256 份候选。另有 14 组五行清单，各删去不同的一份，独立核对最少究竟要问 4 次还是 5 次。13 份的四行反例中，首问最均衡的行会留下最坏 4 问的路径；换行后 3 问足够。另一个反例能证明 3 问确实不够。

从仓库根目录执行 `moon build --target js --release --deny-warn`，再执行 `node tools/check-model.mjs`（Node 24，无 npm 依赖）。程序用原始行重算完整组合，与 `audit` 和 `review` 比对。它还检查阻塞集合是否无法同时满足、逐项删减后是否有真实回执作证，以及每份候选在完整匹配中的出现次数。另以原始明细独立重建每个核实问题的答案，检查所有候选能否互相区分、每一问是否都有不可省略的证据。没有匹配时，JSON 中省略 `matching_witness`。

另对 3,028 个原始样本分别在中间切分回执，独立重算追加前、追加后的有效来源和更正差异。

此外，针对一份含旧版本、同版发货与撤销、更正及第二包裹的订单，枚举 5 张回执的 120 种到达顺序，最后重发首张回执。按每一步独立重算，检查 720 次追加的报告和变更明细，避免只验证最终结果。

原始模型共 7,036 个输入：1,024 个小规模穷举、2,000 份固定种子样本及 4,000 次重排，加上 12 个边界和三行冲突变体。失败时打印可复现输入。全程只使用合成数据。

## 持续集成

[GitHub Actions](.github/workflows/ci.yml) 在主分支推送和向主分支发起 PR 时检查格式、公开接口、JS 与 Wasm-GC 构建和测试，再运行示例、差分验证和命令行测试，最后运行归档安装示例并提供离线演示下载。工作流对源码仓库只有读取权限，不向 Mooncakes 发包，也不读取业务数据。

本地变更接口后先执行 `moon info --target js`，核对差异，再把相应的 `pkg.generated.mbti` 一起提交。构建产物位于 `_build/`，不要上传。Linux 工作流固定了配套的编译器和 core 归档，升级时要同时调整版本与两份校验值。

## 工程取舍与版本记录

- **主分支（0.1.0 发布后）**：收紧标识符边界空白及 JS 字符串校验，补充跨入口回归测试。Mooncakes 上的 0.1.0 尚不包含这些变更。

- **核对粒度**：若以总件数或单行上下界判定，上述样例会被误放行。0.1.0 以一份完整快照为最小选择单位，报告保留组合及来源，超出组合上限直接报错。
- **版本与更正**：以版本号而非到达顺序确定有效回执。同版本分歧保留，重复投递不累加。追加预览不写回原单，调用方可在采纳前检查差异。
- **现场复核**：从争议包裹的候选明细生成区分问题；排除某份清单不等于确认已正确发货。核对库、命令行与离线页共享同一套 MoonBit 规则。

## 状态与限制

本项目使用 AI 辅助开发和测试，演示使用合成数据，尚未接入真实仓储系统。本项目为非移植实现，源码采用 [MIT](LICENSE) 许可证；仅依赖 MoonBit core。报告依赖调用者提供的完整快照、稳定的行号和可比较的版本号，不能替代现场核实。
