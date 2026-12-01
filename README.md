# Maze Arena — 四方对抗竞技场

3D 俯视斜角（2.5D 观感）的程序生成迷宫竞技场。**本仓库只做场地，不做坦克。**
四支队伍各自实现独立算法与参数的车辆，通过出生槽接入同一个物理场地对抗。

- 引擎：Godot **4.7.2** stable（本项目用 `/Applications/Godot.app` 验证）
- 无外部美术资源：墙体、地板、基地标识全部由代码生成

![竞技场](docs/screenshot.png)

## 运行

```bash
# 用编辑器打开
/Applications/Godot.app/Contents/MacOS/Godot --path .

# 或者直接运行主场景
/Applications/Godot.app/Contents/MacOS/Godot --path . res://arena/scene/main.tscn
```

## 操作

| 输入 | 作用 |
|---|---|
| 中键拖拽 | 旋转视角（俯仰 −20°…−80°） |
| 滚轮 | 缩放（0.4×–2.5×） |
| 右键拖拽 | 平移视点（限制在地图内） |
| `W` `A` `S` `D` | 移动调试角色（胶囊体，用来验证碰撞与尺度） |
| `R` | 换随机种子重新生成 |
| `Tab` | 显示/隐藏网格叠层（**仅人类调试**，不提供任何数据接口） |

## 地图参数

| 参数 | 值 |
|---|---|
| 网格 | 25 × 25 |
| 格子尺寸 | 5 × 5 单位 |
| 墙高 | 4 单位 |
| 结构 | 完美迷宫（轨道 DFS）+ 30% 去死胡同 |
| 对称性 | 严格四重旋转对称（`R(x,y) = (y, 24-x)`） |
| 基地 | 四角各 3 × 3 格（15 × 15 单位），每队 3 个出生位 |
| 中央 | 5 × 5 格（25 × 25 单位）开放广场 |
| 碰撞体 | 约 300–340 个（逐格 BoxShape3D，射线不漏） |

## 截图（不开窗口也能出图）

```bash
/Applications/Godot.app/Contents/MacOS/Godot --path . --resolution 1280x800 res://tools/capture.tscn
# 输出 .shot/arena.png
```

用 Godot 自身渲染并保存视口，不依赖系统录屏权限。

## 自检

```bash
bash tools/run_tests.sh
```

先 `--import` 注册 `class_name`，再 headless 跑 `tools/tests.tscn`，最后校验 `0 failed` 且无 `SCRIPT ERROR`，退出码 0/1。

覆盖内容：配置规范化、网格边界、四重对称、连通性、确定性、死胡同占比、12 个出生点、构造器碰撞体数量、主场景装配、部署校验四类拒绝样例、2000 节点性能、`arena/` 解耦断言。

## 目录

```
arena/maze/     maze_config.gd  maze_grid.gd  maze_generator.gd  maze_builder.gd
arena/scene/    main.tscn  main.gd（装配与热重生成）
arena/camera/   camera_rig.gd（斜俯视相机）
arena/dev/      probe_walker.gd  grid_overlay.gd（仅人类调试）
arena/slots/    spawn_slot.gd  deployment_validator.gd（外部单位接入与校验）
tools/          tests.gd  tests.tscn  run_tests.sh
docs/           arena-entry-spec.md（接入规范）  superpowers/（设计 spec 与实现计划）
```

## 碰撞层

| 层位 | 用途 |
|---|---|
| 1 | 场地（墙、地面），仅场地占用 |
| 2 | 部队单位（外部实现） |
| 3 | 弹药（预留） |
| 4 | 拾取物（预留） |
| 8 | 场地调试角色 |

## 给四支队伍

**先读 [接入规范](docs/arena-entry-spec.md)**。要点：长 2.4–3.6、宽 1.8–2.6、高 1.2–1.8，根节点 `CharacterBody3D`，原点贴地，`+Z` 车头，碰撞层 2 / 掩码 1|2。

场地与单位之间**只**通过碰撞层与真实碰撞几何交互。场地不提供地图数据、寻路或拓扑查询——这正是要求各单位具备独立感知分析能力的原因。

## 已知限制

- 没有任何坦克、武器、回合与计分逻辑（本阶段刻意不做）。
- 出生槽默认为空；接入方需自行注入 `entry_scene`。
- 网格叠层与调试角色仅为人类观察服务。
