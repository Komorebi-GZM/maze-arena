# 场地交付入口

一个入口脚本覆盖三种交付方式：**图形启动**、**无头清单**、**自检**。

```bash
bash tools/launch.sh                          # 图形启动（等同于 godot --path .）
bash tools/launch.sh headless --seed=42       # 无头生成 + 打印机器可读清单
bash tools/launch.sh headless --seed=42 --json=/tmp/arena.json --quiet
bash tools/launch.sh test                     # 跑全部 headless 断言
```

引擎不在默认路径时用 `GODOT=/path/to/Godot bash tools/launch.sh …`。

## 0. 首次运行

克隆后第一次跑会先自动 `--import`（注册 `class_name` 并把 2K 贴图导入为引擎格式）。
实测**冷导入约 5 分钟**（32 MB JPEG + HDRI → VRAM 压缩），只需一次；之后所有命令都是秒级：

```
首次运行：导入资源（约 5 分钟，只需一次；之后是秒级）…
导入完成，用时 304 s
arena seed=42 open=313 walls=312
```

确认缓存已存在、想省掉检查时用 `MAZE_ARENA_SKIP_IMPORT=1`。

## 1. 为什么要有清单

四支队伍拿到的必须是**同一张图**。地形由 seed 决定，但"同一个 seed" 需要可验证：清单里的
`grid.hash` 是网格内容 + 12 个出生位的 SHA-256，两边哈希相同即是同一张图，不依赖"我看着一样"。

清单同时是**各队共享的客观事实来源**：

| 字段 | 含义 |
|---|---|
| `schema` | 清单格式版本（当前 `1`）。字段增删改必增版本，工具应拒绝解析旧版本 |
| `seed` | 本次实际使用的种子（未指定时是随机的，以这里为准） |
| `grid.width/height` | 网格边长（格），已规范化成 ≥9 的奇数 |
| `grid.open_cells/wall_cells` | 可通行格数 / 墙格数 |
| `grid.hash` | 地形 + 出生位指纹，用于「是不是同一张图」 |
| `world.cell_size/wall_height` | 单格世界尺寸、墙高 |
| `world.half_extent` | 场地半边长（世界单位）；`|x|` 或 `|z|` 超过它即出界 |
| `world.units_per_team` | 每队实际实例化的槽位数（1–3） |
| `spawns[]` | 12 个出生位：`team`、`slot`、`cell`、`position`（世界坐标）、`forward`（车头方向，单位向量，指向地图中心） |
| `slots[]` | 12 个槽位状态：是否填了场景、是否真的部署成功、单位名 |
| `units.deployed/rejected/registered` | 部署统计与裁判在册数量 |
| `rules.*` | 全局对抗规则数字（HP、部位系数、入射角下限、硬限制、武器表） |
| `chassis_baseline.*` | 车体基线（各队在此之上调参） |

⚠️ **边界**：清单是给工具、CI、回合层、复盘用的。**坦克不得把它当环境输入**——
单位和人类玩家一样，只能靠射线/扫描/碰撞理解地形（见 `docs/arena-entry-spec.md`）。
把地图数据喂给单位等于作弊，而且会让算法在每个 seed 上过拟合。

## 2. 参数

| 参数 | 含义 | 默认 |
|---|---|---|
| `--seed=INT` | 地图种子；同种子必得同图 | 随机 |
| `--size=INT` | 正方形边长（格），规范化为 ≥9 的奇数 | 25 |
| `--cell_size=FLOAT` | 单格世界尺寸 | 5.0 |
| `--wall_height=FLOAT` | 墙高 | 4.0 |
| `--braid=FLOAT` | 打环比例 0–1，用于压制死胡同 | 0.30 |
| `--base_size=INT` | 基地边长（奇数） | 3 |
| `--plaza_size=INT` | 中央广场边长 | 5 |
| `--units_per_team=INT` | 每队实例化槽位数 1–3 | 1 |
| `--frames=INT` | 打印前等待的物理帧数 | 2 |
| `--json=PATH` | 清单写入文件 | 不写 |
| `--strict` | 有单位被拒部署时退出码 1（CI 用） | 关 |
| `--quiet` | 只输出 `ARENA_JSON` 行 | 关 |
| `--help` | 帮助 | — |

越界参数不会报错，而是**被规范化后照常生成**（`--size=4` → 9，`--units_per_team=9` → 3），
这与编辑器里改 `MazeConfig` 的行为完全一致——入口和编辑器不允许产生两套语义。

## 3. 输出

标准输出里以 `ARENA_JSON ` 开头的那一行就是清单（单行 JSON），其余是给人看的摘要：

```
arena seed=42 open=121 walls=104
ARENA_JSON {"schema":1,"seed":42,...}
场地 15x15 seed=42 开放格=121 墙=104 半边长=37.5
出生位 12 个（4 队 × 1），已部署 0 台，被拒 0 台
```

从日志里提取：

```bash
bash tools/launch.sh headless --seed=42 --quiet | grep '^ARENA_JSON ' | sed 's/^ARENA_JSON //' | jq '.grid.hash'
```

## 4. 退出码

| 码 | 含义 |
|---|---|
| 0 | 正常 |
| 1 | `--strict` 且有单位被拒绝部署 |
| 2 | 入口自身失败（清单生成失败、清单写入失败、引擎找不到） |

## 5. 复现性

同 seed 的两个实例必须得到同一张图，这是断言保证的（`tools/tests.gd` 的
「场地交付入口」用例）：两个 `ArenaMain` 用同一 seed，`grid.hash` 必须相等；
`regenerate(其它 seed)` 必须改变哈希。实测：

```
seed=42  → 3903deb3015fdfe6bc5f0619a68119cd   (清单 SHA-256)
seed=42  → 3903deb3015fdfe6bc5f0619a68119cd
seed=999 → ee6d3d33d0a466b1155cd12c363904d3
```

## 6. 给四队的接入流程

1. `bash tools/launch.sh headless --seed=<你们的比赛 seed> --json=arena.json`
2. 读 `spawns[]`：你们的出生点与朝向（这是公开事实，不是偷看地图）
3. 按 `rules.*` / `chassis_baseline.*` 调参，不要超过上限
4. 场景接到 `ArenaMain.slot_scenes`（见 `docs/arena-entry-spec.md` §5）
5. 用 `bash tools/launch.sh headless --seed=… --strict` 自查有没有被拒
