# 三阶段工作流：本地写码 → 推送远端 → 换机训练与测评

一句话：**代码在手边写，权重在 4060 上训，名次在组织方机器上排**；三台机器之间只走 git。

这不是流程洁癖，是被硬件和依赖逼出来的：

| 客观事实 | 直接后果 |
|---|---|
| 写码机没有 numpy / torch / SB3，且 Python 3.15 上 SB3 根本装不上 | 训练**不能**在写码机上做，连试都别试 |
| 训练要 GPU，但这个游戏的仿真是 Godot 单进程 CPU | 4060 Laptop 只是"更稳"，瓶颈在 CPU 不在显存 |
| 名次必须可比 | 只能在**同一台机器、同一份规则、同一批种子**上排 |
| 三台机器之间只共享 git | 任何"私下传 zip"都无法复现，也无法审计 |

---

## 1. 机器分工

| | **A 写码机** | **B 远端** | **C 训练/自评机** | **D 测评机** |
|---|---|---|---|---|
| 是谁的 | 你的 | GitHub | 你的 4060 Laptop | 组织方 |
| 必须装 | Godot 4.7.2 | — | Godot 4.7.2 + Python 3.10–3.12 + SB3/gymnasium | **只要** Godot 4.7.2 |
| 在这里跑 | `check`、单元测试、15 s 冒烟、`policy` 校验 | 收 push | 桥、训练、20 局自评 | `tournament.sh` 排名 |
| 绝对不能 | 装 torch 训几小时 | 存"最新版"覆盖分支 | 改 `teams/<id>/**` 以外任何东西 | 改任何 `teams/**` |
| 产物 | 代码 commit | `team/<id>` 分支 | `policy.json` / `ppo.zip` / `eval.json` | `standings.md` + `provenance.json` |

> 只有 A 和 C 会改文件；B 只做搬运，D **只读**。这条是排名可信的前提。

---

## 2. 阶段 A：本地写码（不需要 GPU）

```bash
git clone -b tournament/v0.2.2 https://github.com/Komorebi-GZM/maze-arena.git
cd maze-arena
bash tools/team_check.sh alpha      # 门禁 A：六项全绿才允许提交
```

门禁 A 的六项（`tools/team_check.sh` 逐项打印）：

| # | 检查 | 通过标志 |
|---|---|---|
| 1 | 文件齐（`tank.gd` / `tank.tscn` / `spec.tres`） | `OK 文件` |
| 2 | 部署自查（本队 `match.json`） | `ok:true` |
| 3 | 四队同场自查（`teams/final.json`，只看本队槽位） | 本队 0 台被拒 |
| 4 | 权重可加载（有 `policy.json` 才查） | `POLICY {"ok":true...}` |
| 5 | diff 范围（只碰 `teams/<id>/**`） | 越界文件为空 |
| 6 | 15 s 冒烟对局 | 能跑完不崩 |

**在写码机上你得到的是"合法性"，不是"强弱"**——别在这里下结论说你赢了。

## 3. 阶段 B：推送远端

```bash
git checkout -b team/alpha
git add teams/alpha && git commit -m "alpha: 参数 + 规则版作战逻辑"
git push -u origin team/alpha
```

- 分支名固定 `team/<id>`，**只放 `teams/<id>/**`**；越界的 commit 会在测评时被拒。
- 一共推两次：**代码一次（这里），权重一次（阶段 C 结束时）**。
- 不要 `git push -f` 覆盖别人的分支；不要往 `tournament/*` 上推。

## 4. 阶段 C：换机训练与自评（RTX 4060 Laptop）

```bash
git fetch && git checkout team/alpha

bash tools/training_setup.sh --check     # 缺什么、装什么，先看清楚
bash tools/training_setup.sh --install   # 建 .venv-train 并装 SB3 + gymnasium
```

第一次装约 2 GB（含 CPU 版 torch）。**别装进系统 Python**，用 `.venv-train/`。

```bash
.venv-train/bin/python examples/rl/godot_env.py 200     # 桥连通 + 吞吐（不需要 ML 库）
.venv-train/bin/python examples/rl/train_ppo.py --steps 200000 \
        --out teams/alpha/ppo.zip --export teams/alpha/policy.json
bash tools/launch.sh policy --policy=teams/alpha/policy.json
```

实测（开发机，Apple silicon）：**461 决策/秒、1842 物理帧/秒**（≈30× 实时）。
按这个吞吐，20 万步 ≈ 7 分钟纯决策时间，加上重置与环境重建约 10–20 分钟；
4060 Laptop 的 CPU 弱一些，按 **15–30 分钟**估。

训练完做 20 局自评（这一步**不需要** torch，纯标准库）：

```bash
python3 examples/rl/evaluate.py --config teams/alpha/match.json --seeds 1-20 \
        --out teams/alpha/eval.json
```

然后第二次推送：

```bash
git add teams/alpha/policy.json teams/alpha/ppo.zip teams/alpha/eval.json teams/alpha/REPORT.md
git commit -m "alpha: 训练权重 20 万步 + 20 局自评"
git push
```

> 自评对手是"原地不动的木头车"。它能告诉你训练有没有生效，**不能**告诉你名次。

## 5. 阶段 D：组织方测评机

```bash
git clone https://github.com/Komorebi-GZM/maze-arena.git
cd maze-arena && git fetch origin 'refs/heads/team/*:refs/remotes/origin/team/*'

bash tools/tournament.sh --seeds=1-20
```

它做的事（每步都有输出，任何一步失败就停）：

1. 读 `teams/final.json`，从 `units` 里解析出四个队目录；发现 `_template` / `example` 直接拒（说明有队没交）
2. 每个 `origin/team/<id>` 做 **diff 范围审计**（四条分支已预建在远端，起点都是冻结基线：`base...branch` 里除 `teams/<id>/**` 之外必须为空
3. 在 `/tmp` 建一个**隔离工作树**（detached 到基准 tag），只把四队的 `teams/<id>/` 拷进去
4. 跑 `seeds 1-20`，每场结果落 `results/<时间戳>/seed-<n>.json`
5. `standings.gd` 汇总 → `standings.md` / `standings.csv` / `provenance.json`

测评机**只读**：不 clone 到你的工作目录、不改任何 `teams/**`，跑完只留 `results/`。

跨机校验（推荐）：把测评机的 `results/<戳>/seed-1.json` 拿到另一台机器上，
`bash tools/launch.sh standings --compare=A.json,B.json` 逐字段比分数/伤害/击杀/回合胜场/胜者。
一致才认这批排名——否则说明引擎或代码版本没对齐。

### 一条不变式：下发分支的 tip = 基准 tag

队伍从哪个提交拉分支，测评就从哪个 tag 做三点 diff。两者不一致时，
"基准之后的提交"会被算进队伍范围（merge-base 退到 tag），四队集体判越界。
`tournament.sh` 在 HEAD ≠ tag 时会警告——看到警告先对齐，再开打。

## 6. 门禁速查

| 阶段 | 命令 | 通过标志 | 失败怎么办 |
|---|---|---|---|
| A | `bash tools/team_check.sh <id>` | `TEAM_CHECK <id>: OK` | 按打印的那一项改，不要跳过 |
| B | `git push -u origin team/<id>` | 远端出现 `team/<id>` | 先 `git fetch` 再推 |
| C | `bash tools/training_setup.sh --check` | 全 `OK` / 只有可选项缺失 | `--install` |
| C | `bash tools/launch.sh policy --policy=...` | `"ok":true` | 看 `error` 指到哪一层 |
| D | `bash tools/tournament.sh --seeds=1-20` | 末行 `TOURNAMENT OK` | 按提示修，别手改 `results/` |

## 7. 常见错位（把不该在这台机器做的事做了）

| 错位 | 代价 | 正确做法 |
|---|---|---|
| 在写码机上 `pip install torch` 然后训 2 小时 | 白等，且多半装不上 | 阶段 A 只验证合法性，训练留到 C |
| 在测评机上"顺手改一下 spec.tres" | 排名不可比，整轮作废 | 测评机只读 |
| 用微信/网盘传 `policy.json` | 没有 commit，无法复现、无法审计 | 走 git 分支 |
| 在 A 机上用 20 局自评下"我该第一"的结论 | 对手是木头车，结论无效 | 自评只用于调参方向 |
| 每轮都把 `teams/final.json` 的规则改了 | 历史成绩不可比 | 改规则必须进 CHANGELOG 并重排全部 |

## 8. 为什么 A 机上仍然值得跑那 15 s 冒烟

因为最常见的失败不是"战术不好"，而是**场景加载不了 / 参数超预算 / `_decide` 抛异常**。
这三类错误在 15 s 内必现，在 4060 上训 4 小时之后才发现就太贵了。
`team_check.sh` 就是把这三类错误挡在训练之前。
