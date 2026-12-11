# TimePlanner

辅助式时间规划 agent —— 读你的 Obsidian 笔记 / ActivityWatch / 天气，出一天的 plan 草案，
**你确认才写日历**。独立 Python 应用，Obsidian 库只当只读数据源。

架构与分阶段计划见 [docs/](docs/)。当前进度：**Phase 0 / M0–M3（本地版）**——CLI + 四个模块 + agent
出 plan/reflect + **辅助式确认写入本地 timeline**（同 GCal schema），均已在真实数据上跑通。
GCal 后端待 OAuth；届时换存储后端即可，core/agent 一行不动。

## Next todo
1. timeline write back to obsidian daily note
2. ~~add daily note template to current repo~~
3. ~~correctly render time record timeline in `timeplanner summary`~~
4. ~~read, parse, write cubox article to principles~~
5. read local health data(apple or other opensource)
6. ~~sync aw via webdav~~（改用 Syncthing 共享每日快照，见 [docs/aw-sync-setup.md](docs/aw-sync-setup.md)）

## 快速开始

```bash
python3 -m venv .venv && source .venv/bin/activate
pip install -e .              # 只读功能
pip install -e '.[agent]'     # 想跑 plan/reflect（需 Claude Agent SDK）

cp .env.example .env          # 填库路径等（默认已指向本机）
timeplanner doctor            # 环境自检
timeplanner summary           # M1：笔记/AW/天气/日历 只读汇总
```

## 命令

| 命令 | 作用 | 依赖 |
|---|---|---|
| `timeplanner doctor` | 环境自检（库、AW、天气、GCal、SDK） | — |
| `timeplanner summary [--date]` | 四个只读信号汇总 + 订阅日历约束（零 agent、零写入） | — |
| `timeplanner calendars` | 列出账号里所有日历的 ID（填 `TIMEPLANNER_GCAL_REFS` 用） | GCal OAuth |
| `timeplanner aw-export` | 导出本机 AW 当日快照到共享文件夹（跨机合并③观测线） | `TIMEPLANNER_AW_SYNC_DIR` |
| `timeplanner app [--lan] [--browser]` | 打开「下一站」app：一步步带着做 / 今天两条时间线 / 清单 | 窗口要 `.[app]`，拆任务要 `.[agent]` |
| `timeplanner plan [--date]` | 出今日 plan 草案 → stage 到待确认区 | Agent SDK |
| `timeplanner confirm [--date] [--yes]` | 辅助式闸门：预览 diff / `--yes` 写进本地 Plan timeline | — |
| `timeplanner log START END BUCKET SUMMARY...` | 录一条 Actual 事件（②自报层） | — |
| `timeplanner reflect [--date]` | 晚间复盘：①Plan vs ②Actual vs ③Observed | Agent SDK |
| `timeplanner memory [--clear]` | 看/清 planner 记忆（规划思考 + 候选原则） | — |
| `timeplanner softbar` | 屏幕浮动条：一键切 bucket 软记录时间，写进 ②Actual | PySide6（`.[softbar]`） |
| `timeplanner rec <bucket> [描述] \| stop \| status` | 浮动条的命令行版：开始/切换、停止、看状态 | — |

写入流程（辅助式）：`plan`（agent stage 草案）→ `confirm`（看 diff）→ `confirm --yes`（落地）。
本地 timeline 存在 `data/plan.json` / `data/actual.json`（gitignore），schema 与 GCal 事件一致。

### 休息与恢复

`core/recovery.py` 每天判断今天是哪种日子，plan 按它排，`confirm` 和 `stage_plan` 会给软提醒（不拦截）：

| 日子 | 怎么判断 | 怎么排 |
|---|---|---|
| 休息日 | `TIMEPLANNER_REST_WEEKDAY`（默认周六） | 全天不排 main/side |
| 大事件当天 | 当天事件/📅 deadline 命中大事件关键词（终面、onsite、deadline、投稿…） | 事件结束后 off |
| 回来日 | 昨天有大事件 | 上午 off，下午回主场，底线一件小事 |
| 小事件当天 | 命中小事件关键词（面试、phone screen…） | 面完那个晚上 off |

优先级：大事件当天 > 休息日 > 回来日 > 小事件当天。大事件在休息日前一天时，恢复并进休息日，不额外再休。
另外每天都检查：fun 紧跟 main/side 时提醒中间加 10–15min 收尾（写 next action → 收拾房间 → 玩）。
事件来源：订阅日历、Plan 里手建的外部事件、Actual 记录、项目笔记里当天的 📅 deadline；planner 自己排的块和「准备/mock/复盘」这类不算。
规则原文见 `principles.md`「休息与恢复」。设计与改动总览见 [docs/休息与恢复-softbar-提案.md](docs/休息与恢复-softbar-提案.md)。

### 浮动条 softbar 与多端

```bash
pip install -e '.[softbar]'
timeplanner softbar
```

屏幕顶部一条置顶细条：今天是哪种日子 · 当前计划块和剩余时间 · 正在记录的活动。点一个 bucket 就结束上一段、
写进 ②Actual、开始下一段；描述可选（输入框里打字回车，按关键词猜 bucket）。工作直接切到「玩」时会问要不要先收尾 12 分钟；
休息日 / 回来日上午 / 事件后点 main、side，会提示一次，再点一次照样开始。关掉浮动条不会停止记录
（进行中那段存在 `data/running.json`），拖动可移位置；双击条或右键可收起成小条；右键还能取消置顶、刷新、回到顶部、退出（收起和置顶状态会记住）。浮动条最右边的「今天 ▾」，或者菜单栏（Windows 是托盘）里那个颜色就是正在记的 bucket 的小圆点，**点它弹出今天的时间线**（菜单栏图标多时圆点会被刘海挡住，用按钮就行）：「打算的 / 真过的」两条，和下一站「今天」页一样（没记的空档用电脑活动补，斜纹），上面一排按钮直接开始工作 / 杂务 / 健康 / 玩或停止，底下一键打开下一站去改。右键圆点是原来的菜单：切 bucket、停止、「显示浮动条」。右键浮动条「收进菜单栏」可以把条藏进去。电脑睡眠/待机、20 分钟没操作、或者关机，正在记的 main/side/fun 会自动结束，时间算到你离开那一刻（生活/健康不会，那时你本来就不在电脑前）。找不到条了，就再开一次（Spotlight 打开 app，或 `timeplanner softbar`），它会把正在跑的那个调回屏幕上。

想让它像个 app 一样常驻：`timeplanner softbar --install`。macOS 会建 `~/Applications/TimePlanner Softbar.app`
（Spotlight 能搜到、Dock 不显示图标）并登录自启、崩了自动重启；Windows 放一个开机启动项。同时只会有一个浮动条。
`timeplanner softbar --uninstall` 全部移除。

多端靠 GCal 后端同步：Mac 和 Windows 各开一个浮动条、`TIMEPLANNER_BACKEND=gcal`，写的是同一个「Actual」日历。
Apple Watch 用快捷指令往这个日历写，见 [docs/apple-watch-shortcuts.md](docs/apple-watch-shortcuts.md)。

### Planner 记忆（自进化雏形）

plan/reflect 时 agent 可用 `remember_thought` / `remember_principle` 把**规划思考**和\
**提炼的原则**落到 `.cache/memory.json`（gitignore）。下次开工先读回，planner 于是有连续性、\
会长经验。定位：`principles.md`（git 追踪）是你 curate 的源头真相，`memory.json` 是 agent 积累的\
候选，你觉得好的再手动并入 `principles.md`。

## 下一站 app

```bash
pip install -e '.[app,agent]'
timeplanner app          # Mac 独立窗口
timeplanner app --lan    # 同时打印一个手机链接（同一 Wi-Fi）
```

- **现在**：按时间自动选流程，一次一步，到点提示。
- **今天**：「打算的」来自周模板，会议盖在上面；「真过的」= Time record + app 里的记录，没记的空档用 ActivityWatch 补（斜纹）。\
  合并只发生在显示时，③ 从不写进 ②。点「存进 Time record」才写日历。
- **清单**：随口说几件事，Claude 分开并拆成小步。

会议读 `TIMEPLANNER_GCAL_REFS` 里的日历和 Plan 日历里的外部事件。想看到主日历的会，把主日历 ID 加进 refs。\
数据在 `data/app.json`，手机和 Mac 按字段合并。手机用的时候 Mac 要开着 app。\
`--lan` 走的是没加密的 http，链接里带钥匙：只在信得过的网络用。公共 Wi-Fi 用 Tailscale，并把链接里的 IP 换成 Tailscale 的。\
钥匙泄露了就删掉 `data/app_token` 重开。\
其他电脑要更新 `scripts/aw_export.py`，它们的工作 / 玩时段才会出现。

测试：`python -m unittest discover tests`

## 三层时间线

| 层 | 载体（当前 / 目标） | 含义 |
|---|---|---|
| ① Plan | 本地 `data/plan.json` → GCal「Plan」 | 你打算怎么过（planner 生成、你确认） |
| ② Actual | 本地 `data/actual.json` → GCal「Actual」 | 你说你实际怎么过（`log`） |
| ③ Observed | ActivityWatch | 机器观测（只读，交叉验证②） |

planner 写的事件都带标记 `extendedProperties.private={timeplanner:"1", bucket:...}`；
**没这个标的一律当外部固定约束**，planner 只在空隙里排块，永不覆盖。

## 目录

```
timeplanner/
├─ timeplanner/
│  ├─ config.py          # .env 配置
│  ├─ cli.py             # Phase 0 入口
│  ├─ agent.py           # Agent SDK loop + 系统 prompt + 工具注册
│  └─ core/              # 界面无关的大脑
│     ├─ notes.py        # 解析日记/project → workload
│     ├─ activitywatch.py# 本地 AW REST
│     ├─ weather.py      # Open-Meteo
│     └─ gcal.py         # Google Calendar 读写（标记 + dry-run）
├─ principles.md         # 原则库（agent 的价值观，从日记模板抽取）
└─ docs/                 # 需求 + 架构实施计划
```

## 存储后端：local / gcal

一个 env 切换写到哪，core/agent 一行不动（`timeline.py` 与 `gcal.py` 同 `Event` schema）：

```
TIMEPLANNER_BACKEND=local   # 默认，写本地 data/*.json
TIMEPLANNER_BACKEND=gcal    # 写真 Google 日历
```

staging（`plan` 的草案）永远本地；`confirm`/`log`/读取按后端路由。

### 配置 Google Calendar

1. Google Cloud Console → 建 OAuth 客户端（**Desktop app**）→ 下载 json → 路径填 `.env` 的 `GCAL_CREDENTIALS`
   - OAuth consent screen 里把自己加进 **Test users**（个人自用无需 Google 验证）
2. 建两个日历「Plan」「Actual」，各自 ID 填 `GCAL_PLAN_ID` / `GCAL_ACTUAL_ID`
3. 首次写操作弹浏览器授权，token 存 `token.json`（都已 gitignore）
4. 标记机制：planner 写的事件带 `timeplanner` 标；**没标的一律当外部固定约束**，
   planner 只在空隙排块、`confirm` 时只删自己写的块，**永不覆盖你手建的会议**

### 订阅日历（只读参考）

想让 planner 也避开你**订阅的其它日历**（同账号：NYU 课表、会议 deadline ICS、别人共享给你的日历…）：

1. `timeplanner calendars` 列出账号里所有日历，拷你要的日历 ID
2. 填进 `.env` 的 `TIMEPLANNER_GCAL_REFS`（逗号分隔多个 ID）
3. 这些日历**全程只读**，事件当外部固定约束（🔒）出现在 `summary` 里、也喂给 plan/reflect 的 agent，
   planner 只在其空隙排块，**永不写入**。全天事件（节假日/生日）显示为「全天」，仅供参考不占时段。

## 下一步（见 docs 里程碑）

- **M2** plan 草案：agent 出一天 timeline（不写日历）
- **M3** 确认写入：辅助式写 GCal + 读回外部事件
- **M4** reflect 闭环：takeaway 回写日记
- **Phase 1** Telegram bot + Docker 自启
