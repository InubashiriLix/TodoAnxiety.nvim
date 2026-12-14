# todo.nvim

[English](README.md) | [简体中文](README.zh-CN.md)

[![Tests](https://github.com/InubashiriLix/TodoAnxiety.nvim/actions/workflows/test.yml/badge.svg)](https://github.com/InubashiriLix/TodoAnxiety.nvim/actions/workflows/test.yml)
[![Rust core](https://github.com/InubashiriLix/TodoAnxiety.nvim/actions/workflows/core.yml/badge.svg)](https://github.com/InubashiriLix/TodoAnxiety.nvim/actions/workflows/core.yml)
[![Rust sync server](https://github.com/InubashiriLix/TodoAnxiety.nvim/actions/workflows/server.yml/badge.svg)](https://github.com/InubashiriLix/TodoAnxiety.nvim/actions/workflows/server.yml)
[![Release](https://img.shields.io/github/v/release/InubashiriLix/TodoAnxiety.nvim?label=release)](https://github.com/InubashiriLix/TodoAnxiety.nvim/releases)
![Neovim](https://img.shields.io/badge/Neovim-0.10%2B-blue?logo=neovim)
![License](https://img.shields.io/badge/license-WTFPL-blue)

**AI 原生、Rust 驱动、可多设备同步的 Neovim 任务工作台。**

把任务、Notice、循环习惯、AI 规划、图片和多设备同步放进同一个键盘工作流。
AI 负责把模糊想法变成可审批的草稿，Rust core 负责让紧急度、时长和循环算法
保持确定性。

![todo.nvim 主面板](assets/screenshots/active-zh.png)

## 为什么是 todo.nvim

大多数 Neovim TODO 插件解决“记录”；todo.nvim 想解决“决定下一步，并把决定
执行掉”。

- **AI 参与整个流程**：capture、创建、修改、澄清、每日编排都有独立入口；
  AI 可以追问、给选项、读资料，但写入前必须审批。
- **算法可解释**：Rust core 负责紧急度、时长、循环和任务读取；为什么这条任务
  排第一，界面上说得清。
- **任务和提醒不是两套系统**：Notice 会进入普通任务视图、Today 和 AI 计划；
  完成本轮后按周期推进下一次。
- **本地优先，同步可选**：SQLite 在本机；Git 同步只在 `:Todo sync` 时联网；
  需要时再启用单文件 Rust server。
- **为键盘设计**：5 个范围 + 4 种分组、折叠、搜索筛选、上下文提示、三行任务卡、内嵌图片
  和可滚动帮助。

## 功能总览

| 能力 | 说明 |
| --- | --- |
| AI 工作台 | `capture` / `add ai` 捕获，`revise` 修改，`Q` 澄清，`plan` 逐项编排，`today` 执行 |
| 可审批 AI | 问题选项、逐项说明、来源记忆、草稿审批、整批 `U` 撤回、费用估算 |
| 多 Provider | DeepSeek、OpenAI Responses、Anthropic Messages、OpenAI-compatible |
| 权限与沙盒 | 资料读取、命令审批、只读沙盒、脱敏诊断 |
| Rust core | 强制依赖；紧急度、时长、循环和任务读取 |
| 循环任务 | 每天、工作日、指定星期、固定间隔；模板生成普通任务实例 |
| Notice | 声音、强制聚焦、稍后提醒、延期、错过补提醒 |
| 5 个范围 + 4 种分组 | 今日、活动、紧急、提醒、归档；状态、紧急程度、剩余时间、标签 |
| 任务界面 | 三行卡片、左右紧急度条、AI 标记、折叠、搜索筛选、撤销/重做 |
| 同步 | 手动 Git 同步、UUID、冲突合并、附件、可选 Rust server |
| 工程 | SQLite、异步网络、Neovim 0.10.4/stable CI、四平台 core 构建 |

## 目录

- [为什么是 todo.nvim](#为什么是-todonvim)
- [功能总览](#功能总览)
- [环境要求](#环境要求)
- [使用方法](#使用方法)
- [界面巡览](#界面巡览)
- [AI 工作台](#ai-工作台)
- [Dashboard 与任务表单](#dashboard-与任务表单)
- [配置](#配置)
- [多设备同步](#多设备同步)
- [紧急度排序](#紧急度排序)
- [任务数据与生命周期](#任务数据与生命周期)
- [适用与边界](#适用与边界)
- [开发与测试](#开发与测试)

## 环境要求

- Neovim 0.10+
- **Rust core**（`todo-core`）：强制依赖，没有 Lua fallback。安装后执行
  `cargo build --release --manifest-path core/Cargo.toml`，或使用 release
  产物；也可设置 `core.bin` / `$TODO_CORE_BIN`。
- [`kkharji/sqlite.lua`](https://github.com/kkharji/sqlite.lua)
- [`MunifTanjim/nui.nvim`](https://github.com/MunifTanjim/nui.nvim)
- [`folke/which-key.nvim`](https://github.com/folke/which-key.nvim) v3（可选，
  用于独立的快捷键图标列）
- 系统 SQLite 动态库：`libsqlite3.so`、`libsqlite3.dylib` 或 `sqlite3.dll`
- Neovim 内置的 `markdown`/`markdown_inline` treesitter parser，用于详情面板
  和描述编辑器的 markdown 渲染（官方 Neovim 自带；缺失时会静默退回纯文本）

> **已知兼容性问题：** 详情面板和描述编辑器会把 `filetype` 设为 `markdown`，
> 所以任何靠 `FileType markdown` 自动挂载的 markdown 渲染插件也会尝试接管它们。
> 大多数情况没问题，但如果某个插件用定时器延迟初始化、且定时器触发时不重新
> 校验 buffer 是否还有效，就可能在你很快关闭详情窗口时报错（例如
> `mdmath.nvim`，它大约延迟 100ms 才启用）。todo.nvim 让详情面板和详情浮窗
> 共用一个长期存在的 buffer 来缩小这个竞态窗口，但无法保证对所有第三方插件
> 都彻底消除。如果遇到类似报错，建议向那个插件反馈，或者把
> `ui.markdown` 设为 `false`，让详情面板不再使用 `filetype = markdown`。

lazy.nvim 安装示例：

```lua
{
  "InubashiriLix/TodoAnxiety.nvim",
  dependencies = {
    "kkharji/sqlite.lua",
    "MunifTanjim/nui.nvim",
    -- 可选；按下方图片文档单独配置 image.nvim。
    "3rd/image.nvim",
  },
  config = function()
    require("todo").setup({
      language = "zh-CN",
    })
  end,
  build = "cargo build --release --manifest-path core/Cargo.toml",
}
```

安装完成后运行 `:checkhealth todo` 检查运行环境。

[内嵌图片推荐配置与排查](doc/images.zh-CN.md)。

## 使用方法

```vim
:Todo                         " 打开活动任务浮窗
:Todo open sidebar emergency " 在侧栏打开紧急任务视图
:Todo today                   " 打开今日执行清单
:Todo plan                    " 打开 AI 每日逐项编排
:Todo add 编写发布说明        " 预填标题并打开新任务表单
:Todo add ai 要联系银行        " 让 AI 追问并生成新任务草稿
:Todo capture 零散想法         " AI 记录模式：先追问，再生成审批草稿
:Todo revise 42               " 让 AI 修改任务 42，审批后写入
:Todo clarify 42              " 让 AI 澄清任务 42
:Todo notice 五分钟后洗澡    " 打开新 Notice 表单
:Todo routines                " 管理循环任务
:Todo open notices           " 查看所有未归档 Notice
:Todo tags                    " 打开标签管理面板
:Todo ai setup                " 配置 Provider、模型和密钥
:Todo diagnostics             " 查看脱敏诊断日志
:Todo done 42                " 完成 ID 为 42 的任务
:Todo archive 42             " 归档任务，仍可恢复
:Todo restore 42             " 恢复已归档任务
:Todo delete 42              " 永久删除已归档任务
```

所有命令都通过统一的 `:Todo` 入口调用：

```text
open [float|sidebar] [today|active|emergency|by_urgency|by_time|by_tag|notices|archived]
toggle [float|sidebar]
today [YYYY-MM-DD]
plan [YYYY-MM-DD]
add [ai] [title]
capture [text]
revise [id]
clarify [id]
notice [title]
routines
tags
image <path>
sync [status|conflicts]
ai setup|key|settings|usage|balance|memory
diagnostics
edit [id]
start|done|cancel|reopen [id]
archive|restore|delete [id]
close
```

在 todo.nvim 面板内省略 ID 时，命令会操作光标所在的任务。

默认全局快捷键：

| 快捷键       | 操作             |
| ------------ | ---------------- |
| `<leader>Tt` | 切换默认任务面板 |
| `<leader>Ta` | 新增任务         |
| `<leader>Tf` | 打开浮动面板     |
| `<leader>Ts` | 打开侧栏         |
| `<leader>Te` | 打开紧急任务视图 |
| `<leader>Tg` | 管理标签         |
| `<leader>Tn` | 新增 Notice      |

整个插件的按键提示会跟随当前窗口、任务状态、焦点字段和编辑模式变化。底部
提示按宽度换行；Normal 模式按 `?`，或任意模式按 `F1`，可打开分组、对齐且
支持滚动的完整帮助。关闭帮助恢复原窗口和编辑模式；Insert 模式的 `?` 仍正常
输入文本。插件不会覆盖已有的全局快捷键。

待办任务提供开始、完成、取消；进行中的任务提供转待办、完成、取消；已完成或
已取消的任务可用 `s` 恢复进行中、`u` 恢复待办。逾期的活动任务另有 `p` 延期。
已归档任务只提供编辑、`R` 恢复归档和 `D` 确认后删除，先恢复归档再修改状态。
不适用的任务操作键不会修改任务。

在面板、详情和提醒框中按大写 `U` 撤回上次已保存的任务操作，`Ctrl+r` 重做。
本次 Neovim 会话内最多保留50步，支持状态修改、编辑、延期、归档／恢复及提醒
操作；新的修改会清空重做记录。若任务已被其他操作或同步修改，撤回会拒绝覆盖。
本版不支持撤回新建、永久删除和批量标签变更。未保存的文本编辑仍使用 Neovim
原生撤销。

`/` 搜索框失去焦点时会立即收起。只要焦点进入普通编辑窗口，浮动 Dashboard
也会关闭；Dashboard 自己的详情、菜单、搜索和标签管理窗口仍被视作 todo.nvim
的一部分。侧栏在焦点返回编辑器后会继续保留。主面板局部屏蔽鼠标点击、拖动和
`Ctrl-h/j/k/l` 意外跳焦点；其它编辑窗口的用户键位保持不变。AI 工作区的 Normal
模式支持 `Ctrl-h/j/k/l` 在内部区域之间切换。

在“已归档”视图选中任务后按 `D`，确认后即可永久删除；确认菜单默认停在“取消”，
避免误按 Enter。也可以使用 `:Todo delete [id]`。永久删除仅允许作用于已归档任务，
活动任务会被数据库服务层拒绝。此操作不可恢复。

## 界面巡览

### 任务视图

| 紧急任务 | 按剩余时间 |
| --- | --- |
| ![紧急任务](assets/screenshots/emergency-zh.png) | ![按剩余时间](assets/screenshots/by_time-zh.png) |
| 紧急度排序，先处理真正会爆炸的任务 | 相对时间标签，按剩余时间分组 |

| 按标签 | 提醒事项 |
| --- | --- |
| ![按标签](assets/screenshots/by_tag-zh.png) | ![提醒事项](assets/screenshots/notices-zh.png) |
| 标签树，多标签任务会出现在每个标签下 | Notice 独立管理，也会进入普通任务视图 |

### 今日与整理

| 今日执行清单 | 标签管理 |
| --- | --- |
| ![今日](assets/screenshots/today-zh.png) | ![标签](assets/screenshots/tags-zh.png) |
| 今日容量、锁定项、下一步和完成标准 | 新建、重命名、删除、筛选和使用量 |

### 表单

| 编辑任务 | 新建 Notice |
| --- | --- |
| ![编辑任务](assets/screenshots/edit-zh.png) | ![新建 Notice](assets/screenshots/notice-zh.png) |
| 优先级、状态、截止时间、提醒、标签和多行 Markdown | 触发时间、重复间隔、周期和四段式时长选择 |

<details>
<summary><b>展开其余视图截图</b></summary>

| 按紧急程度 | 已归档 |
| --- | --- |
| ![按紧急程度](assets/screenshots/by_urgency-zh.png) | ![已归档](assets/screenshots/archived-zh.png) |
| 已逾期、紧急、较急、需关注、仅优先级 | 已归档任务，可恢复或永久删除 |

</details>

## AI 工作台

todo.nvim 的 AI 不是“生成一段文字”，而是一条可审批的任务流水线。

### 四个入口

| 入口 | 用途 |
| --- | --- |
| `:Todo capture [text]` / `:Todo add ai [text]` | 把零散想法变成任务草稿；AI 先追问，再生成审批稿 |
| `:Todo revise [id]` | 修改已有任务，保留原任务上下文，审批后写入 |
| `Q` / `:Todo clarify [id]` | 针对单个任务澄清目标、交付物和验收标准 |
| `:Todo today` / `:Todo plan` | 今日执行清单 / 每日逐项 AI 编排 |

### 每日逐项编排

`:Todo plan` 打开独立于截止时间的每日规划工作区。默认 plan 模式下，AI 的修改
先进入逐条审批；提交后按一次 `U` 可整批撤回。默认不选中任务，`t` 切换当前任务，
`T` 进入范围标记，`Tj` / `T3j` / `Tgg` / `TG` 批量加入或移出计划。`M` 切换
plan / build / auto，资料和命令申请用 `y/Y/n` 审批。

| 每日编排 | AI 澄清对话 |
| --- | --- |
| ![AI 每日编排](assets/screenshots/plan-zh.png) | ![AI 对话](assets/screenshots/chat-zh.png) |
| 逐项理解、选项、审批和上下文来源 | 全宽时间线、内嵌输入框、流式回复 |

### 配置

在 setup 中开启 `ai.enabled = true`，再执行 `:Todo ai setup` 选择供应商并隐藏
输入密钥；也可以只执行 `:Todo ai key`，或使用 `DEEPSEEK_API_KEY`。支持 DeepSeek、
OpenAI Responses、Anthropic Messages 和 Chat Completions 兼容服务。OpenAI /
Anthropic 需要显式填写模型。本机凭据以 0600 权限保存，不参与同步。
`:Todo ai settings` 设置回复语言和人设。每个会话默认最多 10 轮问题、20 次请求，
并显示费用估算；`:Todo ai usage` / `:Todo ai balance` 查看用量。

### 图片、记忆、权限与诊断

任务描述和 AI 回答支持粘贴图片，文件复制到插件管理目录。AI 可以维护来源记忆，
并受作用域权限、命令审批和只读沙盒约束。网络请求异步执行，有阶段、转动指示、
耗时和错误反馈；`:Todo diagnostics` 查看脱敏日志，`:checkhealth todo` 检查本机
环境。每日规划的权限细节见[AI 权限与沙盒](doc/ai-permissions.md)，完整工作流见
[使用指南](doc/planning.md) 和[服务端部署说明](server/README.md)。

## Dashboard 与任务表单

浮动 dashboard 在可用宽度达到 100 列时使用左侧任务列表、右侧固定详情的布局。
窄浮窗和侧栏使用清晰的两行任务卡，按 Enter 为选中任务打开详情浮窗。

详情面板和详情浮窗都按 markdown 渲染：标题、状态、优先级、截止时间、紧急度
和标签组成字段列表，后面紧跟描述原文。窗口的 `filetype` 会设为 `markdown`，
如果装了 `MeanderingProgrammer/render-markdown.nvim` 之类的渲染插件会自动接管；
没装的话，Neovim 内置的 treesitter 高亮依然生效。将 `ui.markdown` 设为 `false`
可以关闭渲染，直接看未加工的 markdown 源文本。新建/编辑表单里的描述输入框
也是同一个 filetype，边写列表、复选框或代码块边高亮，保存后详情面板里会
呈现同样的渲染效果。

### 视图

顶部只保留 5 个范围标签：`[` 和 `]` 循环切换，当前标签高亮。
分组是独立的二级选择：按 `o` 在“状态 / 紧急程度 / 剩余时间 / 标签”之间切换，
或按 `v` 打开完整视图菜单。这样标签栏不会因为增加分组方式而越来越长。

| 范围 | 内容 |
| --- | --- |
| 今日 | 独立于截止时间的执行清单，按容量和计划分组 |
| 活动任务 | 全部任务 |
| 紧急任务 | 仅紧急候选任务，按紧急度排序 |
| 提醒事项 | 按下次触发时间排序 |
| 已归档 | 已归档任务，最新在前 |

活动、今日、紧急三个范围支持以下分组：

| 分组 | 说明 |
| --- | --- |
| 状态 | 按进行中、待办、完成、取消分组 |
| 紧急程度 | 已逾期、紧急、较急、需关注、仅优先级 |
| 剩余时间 | 已逾期、今日到期、本周到期、更晚到期、无截止时间；卡片显示 `剩余 3d 4h` |
| 标签 | 每个标签一个根节点，另有“未分类”；多标签任务会出现在每个标签下 |

`by_urgency`、`by_time`、`by_tag` 仍可作为 `:Todo open` 的参数，等价于
“活动任务 + 对应分组”。

所有分组标题都可折叠：`<Tab>` 或 `za` 折叠光标所在分组，`zR` 全部展开，
`zM` 全部折叠。折叠状态按视图分别记录，面板保持打开期间一直有效。`j` 和 `k`
会同时经过分组标题和任务，因此标签视图可以像树一样浏览。搜索以及状态、
优先级、标签筛选在任意视图上都继续生效。

在任务列表中，`gg` 和 `G` 选中首行和末行，`Ctrl+U` 和 `Ctrl+D` 按列表可见
高度的半页跳转；落在任务上时会同步更新选中任务及详情。在固定详情面板和详情
浮窗中，`j/k`、`gg/G`、`Ctrl+U/D` 用于浏览详情文本，保持当前选中任务。
宽布局下按 `l` 进入详情，按 `h` 返回列表。Dashboard 原有的 `g` 标签管理
快捷键保持不变。

在逾期任务上按 `p` 打开预填 `1d` 的延期输入框。直接回车可从提交时刻延期
24小时，也可输入 `2h`、`3d`、`1d2h` 等自定义时长。新截止时间向上取整到
分钟，原本只有日期的截止时间也会获得明确时间。已有提醒一起后移，保留原有
提醒间隔和周期设置。按 Escape 或 Ctrl-Q 取消。任务列表、侧栏、详情及逾期提醒框均
支持此操作；仅未归档、状态为待办或进行中的普通逾期任务可延期。

Escape 每次只回退一层：在搜索框中（Normal 或 Insert 模式均可）清除搜索词、
关闭输入框并把光标交还列表；在菜单、帮助浮窗或详情浮窗中关闭该窗口；在列表中
先清除当前筛选，没有筛选时才关闭面板。

### 循环任务

`:Todo routines` 管理循环任务模板：每天、工作日、指定星期或固定间隔。模板生成普通
任务实例，完成一次不会影响后续；适合每日回顾、每周计划和固定维护。

![循环任务](assets/screenshots/routine_form-zh.png)

Notice 用于“5 分钟后洗澡”这类需要持续催促的日常事项。使用 `:Todo notice [标题]`
创建，在触发时间中直接输入 `30s`、`5m`、`2h` 或准确日期；Normal 模式按 `c`
也可使用月历和任意时间编辑器。周期支持一次、每天、工作日、指定星期，以及每隔
N 分钟、小时或天。重复提醒间隔会预填上一次使用的值；在该字段按 `t` 可打开
`[天] [小时] [分钟] [秒]` 四段式时长选择器，同时仍可直接输入 `5m` 等简写。

到点后插件播放声音并强制聚焦提醒窗口：`d` 完成本轮，`s` 稍后提醒，
`p` 延期普通逾期任务（均提供快捷选项，也可自定义时长），`a` 归档，`q` 只关闭本次弹窗。未处理的事项会按照自己的间隔持续提醒；
周期 Notice 完成本轮后计算下一个未来触发时间。Neovim 关闭期间无法播放声音，
但下次启动或系统恢复时会立即补提醒。

同时到期 3 个及以上（比如周末之后打开 Neovim）时，不再逐个弹窗，而是弹出一个
**批量提醒列表**：每行显示优先级、标题和已逾期时长。`d` / `p` / `s` / `a` 作用于
光标所在行，或用 `Space` 选中的多行（Visual 模式下 `Space` 批量切换，`*` 全选）；
`P` / `S` 一次延期／稍后提醒所有未处理项。延期提供快捷选项：`+1 天`（回车默认）、
`+1 小时`、明天／周五／下周一的 `reminders.postpone_time`，或自定义时长。处理多个
任务时还可以**错开延期**，避免它们之后又同时到期：`x` 分散到接下来
`reminders.spread.workdays` 个工作日（跳过周末），`i` 从明早起每隔
`reminders.spread.step_minutes` 分钟一个。稍后提醒提供 15 分钟、1 小时、3 小时、
明早或自定义。单个提醒弹窗的 `p` / `s` 也使用同样的快捷选项。处理过的行保留并划线显示，每次批量
操作只占一步 `U` 撤回。列表打开期间新到期的提醒会追加进列表。`q` 关闭列表，未处理
的事项按各自间隔再次提醒。设置 `reminders.batch_threshold = false` 可恢复逐个弹窗。

新增/编辑表单使用独立控件，不再解析整块纯文本：

- 带行内校验的标题输入框
- 始终可见的 P0–P3 优先级选择器（`0`–`3`、方向键或 Enter 菜单）和四段式
  状态选择器（`1`–`4`、方向键或 Enter 菜单）
- 纯键盘月历和不受预设限制的时间编辑器：可直接输入 `HHMM`，也可以按 1 或 5
  小时/分钟调整，或者保留为仅日期；时间选择器会同时显示日期、小时和分钟，越过
  24:00 或 00:00 时日期会自动前进或后退；不再提供固定时间或隐藏的鼠标日期按钮
- 独立标签面板，支持选择、新建、重命名、删除、筛选和查看使用量；在空标签
  输入框按 Enter 打开，再用 `j`/`k` 和 Enter/空格切换选中；也可以使用
  `:Todo tags` 或 `<leader>Tg` 全局管理。删除
  标签前会确认；删除只会解除所有任务上的该标签，不会删除任务
- 可正常换行的独立多行描述编辑器

使用 Tab 和 Shift-Tab 在字段间移动；描述编辑区的 Insert 模式不占用这两个键，
交由编辑器和补全插件处理，先按 Esc 后再用 Tab／Shift-Tab 切换字段。
Normal 模式 `:w` 保存、`:wq` / `:x` 保存并返回；`+` 展开／还原当前字段。用 `q`、`<C-q>` 或 `:q` 关闭；
按 Normal 模式 `N` 可选择并编辑任务备注，包括 AI 写入的备注；清空内容会删除该备注。
Esc 不再关闭表单：Insert 模式下只退出 Insert，Normal 模式下也不会误关正在编辑的内容。有未保存内容时，
表单会询问保存、放弃或继续编辑。主面板使用局部鼠标拦截保护键盘选择。从 dashboard 打开
表单时，原面板会暂时收起，并在表单关闭后恢复，不会出现两个界面互相重叠。

## 配置

```lua
require("todo").setup({
  db_path = vim.fn.stdpath("data") .. "/todo.nvim/todo.db",
  language = "zh-CN", -- "en" 或 "zh-CN"
  -- 可选的手动同步：先新建专用私有空 Git 仓库，并配置各设备的 Git 认证。
  -- 填好配置后执行 :Todo sync；:Todo sync status 只查看本地状态。
  sync = {
    enabled = false, -- 填好 remote 后改为 true。
    remote = "", -- 例如 "git@github.com:YOUR_NAME/private-todos.git"
    branch = "main", -- 所有设备使用相同的远端和分支。
  },
  ui = {
    default_mode = "float", -- "float" 或 "sidebar"
    -- "active"、"emergency"、"by_urgency"、"by_time"、"by_tag"、"notices"
    -- 或 "archived"
    default_view = "active",
    -- 详情面板和描述编辑器是否按 markdown 渲染
    markdown = true,
    float = { width = 0.80, height = 0.75, border = "rounded" },
    sidebar = { width = 42, side = "right" },
  },
  -- 每个值是一个完整的按键串，设为 false 则禁用
  keymaps = {
    toggle = "<leader>Tt",
    add = "<leader>Ta",
    open_float = "<leader>Tf",
    open_sidebar = "<leader>Ts",
    open_emergency = "<leader>Te",
    manage_tags = "<leader>Tg",
    add_notice = "<leader>Tn",
  },
  -- 可选的 which-key v3 原生图标元数据；
  -- 也可直接填写字符串；使用 false 或 "" 禁用某一个图标
  icons = {
    toggle = { icon = "\u{f204}", color = "yellow" },
    add = { icon = "\u{f067}", color = "green" },
    open_float = { icon = "\u{eb7f}", color = "blue" },
    open_sidebar = { icon = "\u{f03c7}", color = "cyan" },
    open_emergency = { icon = "\u{f071}", color = "orange" },
    manage_tags = { icon = "\u{f02c}", color = "purple" },
    add_notice = { icon = "\u{f0f3}", color = "orange" },
  },
  reminders = {
    enabled = true,
    batch_threshold = 3, -- 同时到期 ≥3 个时合并成一个列表；false 恢复逐个弹窗
    postpone_time = "09:00", -- “明天／周五／下周一”快捷选项使用的时刻
    spread = { workdays = 3, step_minutes = 30 }, -- 批量“错开延期”参数
    sound = {
      path = "/path/to/reminder.ogg",
      command = { "mpv", "--no-video", "--really-quiet" },
    },
  },
})
```

检测到 which-key v3 时，todo.nvim 会通过 `which-key.add()` 把以上配置作为原生
`icon` 元数据注册。which-key 会将它们渲染在独立、对齐且带颜色的图标列中。
没有安装 which-key 时，快捷键仍然正常工作，`desc` 也会保持为不含图标的纯文本。

声音命令按 argv 列表执行，不经过 shell。将 `command` 设为 `false` 时会依次检测
`mpv`、`ffplay`、`paplay` 和 `afplay`；路径为空、文件不可读或播放器不可用时，
回退到终端响铃。普通任务设置 DDL 后，重复提醒间隔是必填项；没有 DDL 时不会
创建提醒。

插件使用单个全局数据库，不会为不同代码项目分别创建数据库。备份数据库时，
可以先关闭 Neovim 再复制配置中的 `.db` 文件；数据库正在使用时则应使用
SQLite 提供的备份工具。

## 多设备同步

可选的 Git 同步支持 macOS 和 Linux，每台设备保留独立的本地 SQLite 数据库。
需要 Git 2.28+，各设备使用相同的新版插件。**只有执行 `:Todo sync` 才联网**，
启动、重新聚焦、编辑和退出都不会自动同步；离线时照常使用。

1. 新建一个专用的**私有空 Git 仓库**，不要初始化 README、许可证或 `.gitignore`，
   也不要使用插件源码仓库。
2. 在每台设备配置 Git 认证。SSH 用户先在终端完成主机密钥验证，并将密钥加载到
   SSH agent；HTTPS 用户使用 Git 凭据管理器。同步过程不会弹出密码输入提示。
3. 在目前已有待办的设备上添加以下配置，执行 `:Todo sync` 首次上传：

   ```lua
   require("todo").setup({
     sync = {
       enabled = true, -- 默认关闭
       remote = "git@github.com:YOUR_NAME/private-todos.git",
       branch = "main",
     },
   })
   ```

4. 在 Mac 等其他设备安装插件与依赖，使用相同的同步配置和空的本地数据库，执行
   `:Todo sync` 下载。无需复制 `.db`，也无需手动克隆同步仓库。
5. 切换设备前在原设备执行 `:Todo sync`，切换后在新设备执行一次。也可以先在
   两端离线编辑，稍后再同步。

`:Todo sync status` 显示上次成功时间、待上传数量、最近错误和本地同步目录，
**不会检查远端**。`:checkhealth todo` 检查 Git 与本地目录，也不联网。
Lua 接口为 `require("todo").sync()` 和 `require("todo").sync_status()`。

同步时会显示不抢焦点的进度小窗，依次展示准备、下载、合并、更新本地和上传阶段，
并显示已用时间及重试状态；网络等待期间持续可见，不依赖其他通知插件。
完成结果保留 8 秒，显示**本次**上传、下载的变更记录数（不是任务数量）；没有新变更时
会明确提示“已经是最新状态”。失败提示保留 15 秒。最终结果也写入 `:messages`，
便于之后回看；同步期间产生、尚未上传的新修改会提示下次手动同步。

同步内容包括任务、Notice、标签、归档、删除、提醒规则、完成当前周期以及稍后提醒。
声音路径、界面配置、上次输入偏好和已响铃进度留在本机；断网期间两台设备可能都会响铃。
截止日期文本沿用原有本地时间语义，提醒触发时刻使用 Unix 时间戳共享；日/周循环的下一次
时刻按执行“完成本轮”操作的设备时区计算。

冲突时采用较新的**整条任务记录**，包括标签和提醒配置，不按字段合并。
毫秒时间、逻辑序号和设备身份保证结果确定；设备时钟不准确仍会影响离线并发修改的排序。
任务通过 UUID 跨设备对应，`:Todo done 42` 中的数字 ID 属于本机，两端可能不同。
如果任务在表单打开后已改变，保存会被拒绝；请先复制未保存的文本，再重新打开任务。

Git 中保存不可变的 JSON 事务记录；SQLite 始终留在本机。插件管理的 Git 目录为
`<db_path>.sync`，不要手动编辑或提交其中的文件，也不要把实时数据库放进云同步目录。
删除标签会屏蔽旧关联，重新创建同名标签不会恢复旧关联。
删除任务会将它从当前列表移除，但**旧内容仍保留在 SQLite 同步日志和 Git 历史中**。
第一版不提供历史清理，也不额外提供超出 Git 传输/托管服务的加密功能。

断网或认证失败时，本地修改和待上传记录都会保留。修复后再次执行 `:Todo sync` 即可。
每条 Git 命令最多等待 30 秒；并发推送被拒绝时最多尝试三轮，不执行强制推送。
同步期间新增的修改可能留到下次手动同步。遇到非法数据或未知格式时，该批导入整体回滚；
保留数据库并检查错误信息，不要用一端数据库直接覆盖另一端。

数据库升级到 schema v3，即使未启用同步也会记录 UUID 和持久变更日志。
旧数据库升级前会生成一致性备份 `<db_path>.pre-sync-<uuid>.db`；如需退回旧版插件，
请保留这份备份。关闭同步后，本地功能仍可继续使用。
需要重建缓存时，先关闭 Neovim，仅将 `<db_path>.sync` 移走，重新启动后执行同步；
数据库中的日志会重建缓存。同一数据库绑定同一个远端与分支；切换到另一同步仓库时
使用独立 `db_path`。其他设备应从空数据库接入，分别升级旧数据库的复制品会生成不同 UUID。

## 紧急度排序

紧急视图只考虑未归档且状态为 `todo` 或 `in_progress` 的任务。所有设置了
截止时间的任务都会进入此视图；没有截止时间的 P0 和 P1 任务也会进入。

截止时间基础分：

| 截止情况   | 分数 |
| ---------- | ---: |
| 已逾期     |  120 |
| 24 小时内  |   80 |
| 3 天内     |   60 |
| 7 天内     |   40 |
| 7 天以后   |   20 |
| 无截止时间 |    0 |

优先级修正：

| 优先级 | 加分 |
| ------ | ---: |
| P0     |  +30 |
| P1     |  +20 |
| P2     |  +10 |
| P3     |   +0 |

界面只显示紧急等级和排序原因，不显示内部数字分数。逾期任务始终排在未逾期
任务之前；相同分数依次按“有截止时间、截止时间更早、优先级更高、创建时间
更早”排序。

截止时间接受本地时区的 `YYYY-MM-DD` 或 `YYYY-MM-DD HH:mm`。只填写日期时，
按当天 `23:59:59` 计算。

## 任务数据与生命周期

每个任务包含标题、多行 markdown 描述、状态、P0–P3 优先级、可选截止时间和任意
数量的标签。状态包括：

- `todo`：待办
- `in_progress`：进行中
- `done`：完成
- `cancelled`：取消

任务可以归档和恢复；任务归档后，也可以经过确认将其永久删除。永久删除不可恢复。
Notice 和带 DDL 的普通任务都可持久化提醒状态。旧数据库会自动升级到 schema v3，
旧任务不会突然启用声音提醒；编辑并保存提醒间隔后才会启用。

默认数据库路径：

```text
stdpath("data")/todo.nvim/todo.db
```

## 适用与边界

todo.nvim 面向愿意把任务和 AI 工作流都放进 Neovim 的人；它不是云端 SaaS，也不
替你做决定。

- Neovim 0.10+；Rust core 是硬依赖，没有 Lua fallback。
- AI 需要自己的 API key；请求会按 Provider 计费，界面显示费用估算。
- 同步是手动的，只有 `:Todo sync` 会联网；没有后台实时同步。
- 永久删除只对已归档任务开放，且不可撤销；新建、永久删除和批量标签变更不在当前
  撤销范围内。
- 任务、Notice 和计划保存在本机 SQLite；Git 同步会保留历史记录，删除不等于从
  Git 历史中抹除。
- AI 写入默认需要审批；不同 Provider 的模型、能力和上下文长度由你配置。

## 开发与测试

运行无额外测试框架依赖的 headless 测试：

```sh
bash scripts/test.sh
```

当 `kkharji/sqlite.lua` 位于 `runtimepath` 中时，会执行真实 SQLite 集成测试；
NUI 集成测试同样要求 `nui.nvim`。测试脚本会自动检测 lazy.nvim 的常见安装路径，
也可以通过 `TODO_SQLITE_PATH` 和 `TODO_NUI_PATH` 指定依赖目录。

有 SQLite 依赖时，还会使用本地裸 Git 仓库执行双设备同步测试，无需 GitHub 凭据或联网。
CI 配置覆盖 Linux、macOS，以及 Neovim 0.10.4 和当前稳定版。

README 里的界面截图由 `scripts/screenshots/render.sh zh`（或 `en`）使用 VHS 和
ffmpeg 无头渲染；演示数据只写入被忽略的 `scripts/screenshots/.demo/`。

[Lua 完整配置示例](doc/configuration.md) · [认证与安全边界](doc/security.md)
