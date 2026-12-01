# 参考来源登记

本项目的规则、参数与工程手段**都有出处**。这张表的作用是让评审能在五分钟内判断：
哪条是我们的取舍、哪条是抄来的数字、哪条还没验证。

**验证状态**分三档：

| 标记 | 含义 |
|---|---|
| ✅ | 读过原文/官方页，或在仓库里断言验证过 |
| ⚠️ | 按公开资料整理，未逐行核对版本差异 |
| ❌ | 明确未采用（列出来是为了说明"为什么不"） |

## 1. 引擎与平台

| 来源 | 链接 | 许可证 | 我们取了什么 | 状态 |
|---|---|---|---|---|
| Godot 4.7 文档 · `CharacterBody3D` | https://docs.godotengine.org/en/4.7/classes/class_characterbody3d.html | MIT / CC BY 3.0（文档） | 运动学车体做坦克运动：无抖动、可复现、易回放 | ✅ |
| Godot 4.7 文档 · 命令行 | https://docs.godotengine.org/en/4.7/tutorials/editor/command_line_tutorial.html | 同上 | `--headless` / `--fixed-fps` / `--import`；"`--fixed-fps` 关闭实时同步" | ✅ |
| Godot 4.7 文档 · `Engine` | https://docs.godotengine.org/en/4.7/classes/class_engine.html | 同上 | `time_scale` **不会**自动调整 `physics_ticks_per_second`；`max_physics_steps_per_frame` 默认 8 | ✅ |
| Godot 4.7 文档 · `MainLoop` | https://docs.godotengine.org/en/4.7/classes/class_mainloop.html | 同上 | 自建循环做"跑满 N tick 就退"的批量滚动（尚未实现） | ⚠️ |

## 2. 强化学习框架契约

| 来源 | 链接 | 许可证 | 我们取了什么 | 状态 |
|---|---|---|---|---|
| stable-baselines3 · 自定义环境 | https://stable-baselines3.readthedocs.io/en/master/guide/custom_env.html | MIT | `reset() -> (obs, info)`、`step() -> (obs, r, terminated, truncated, info)`、Box 必须有限界 | ✅ |
| stable-baselines3 · VecEnv | https://stable-baselines3.readthedocs.io/en/master/guide/vec_envs.html | MIT | 4 元组 + 自动 reset + `terminal_observation`；多智能体推荐"共享 policy + 多 env" | ✅ |
| Unity ml-agents · `Agent` | https://github.com/Unity-Technologies/ml-agents/blob/develop/com.unity.ml-agents/Runtime/Agent.cs | Unity Companion License（包） | `CollectObservations` / `OnActionReceived` / `AddReward` / `EndEpisode` / `OnEpisodeBegin` 的语义 | ⚠️ |
| Unity ml-agents · `BrainParameters` | https://github.com/Unity-Technologies/ml-agents/blob/develop/com.unity.ml-agents/Runtime/Policies/BrainParameters.cs | 同上 | 连续动作数量 + 离散分支 = 我们的 `get_action_spec()` | ⚠️ |
| godot-rl（`AIController3D`） | https://github.com/edbeeching/godot_rl_agents | MIT | `get_obs/get_reward/get_action_space/get_obs_space/set_action` 的方法名与"每步取走奖励"的习惯 | ⚠️ 未在本机验证 4.7 兼容 |

> 我们**没有**把任何上述框架写成依赖：`tank/rl/tank_agent_adapter.gd` 只提供同名方法，
> 插件由训练方自装。理由：四队可能用不同栈，任何一栈升级都不该卡住场地仓库。

## 3. 装甲/穿深（下一层，尚未接线）

| 来源 | 链接 | 性质 | 我们取了什么 | 状态 |
|---|---|---|---|---|
| *The Chieftain's Guide: Armor Angles* | https://worldoftanks.com/en/news/history/The_Chieftains_Guide_Armor_Angles/ | 厂商博客（可引用） | 等效厚度 `t / cos θ` 的几何概念与算例 | ⚠️ |
| WoT 机制社区整理（归一化、跳弹线、±25% 穿深随机） | 社区 wiki / 汇总站，无统一出处 | 社区资料 | 归一化角、AP/APCR 70° / HEAT 85° 跳弹线、`×1.4` 超口径强化 | ⚠️ 版本间有冲突，故全部做成 `@export` 字段 |
| War Thunder 模块化伤害（部件列表） | https://wiki.warthunder.com/mechanics/4775-ground-vehicle-modules | 社区 wiki | "部件各带后果"的思路（发动机/弹药架/炮闩…）→ 我们只做三部位 | ⚠️ |

**明确没有采用**：把上述社区数值当作比赛规则。当前裁判只做
「武器表 × 入射角因子 × 部位系数」，装甲厚度是**下一层**的事，写进
[坦克参数骨架 §5](tank-skeleton.md) 的待接线清单。做法是"公式照着业界常见结构写、
数值留给参数表"，这样换版本也不用改代码。

## 3.5 反杀/落后方补偿机制

| 来源 | 链接 | 我们取了什么 | 状态 |
|---|---|---|---|
| Riot 开发者文《Comeback Mechanics》 | https://www.leagueoflegends.com/en-gb/news/dev/quick-gameplay-thoughts-2-25-comeback-mechanics | 翻盘必须"earned"；悬赏应逼领先方用掉优势；过强/过弱的两端都会毁掉对局 | ✅ 读原文 |
| LoL Wiki《Champion gold bounties》 | https://wiki.leagueoflegends.com/en-us/Champion_gold_bounties | 悬赏按表现累积、有上限、可被兑现（而不是按名次直接发钱） | ✅ 读原文 |
| daniel.games《Catch-Up Mechanics》 | https://daniel.games/catch-up-mechanics | 反对"明着补贴落后方"（反竞技/让人不爽）；改用斜坡与大动作（末轮翻倍） | ✅ 读原文 |

落地取舍：**没做**"给落后方送分"；只做"击杀值钱 + 领先方悬赏（按分差、有上限）+ 末段击杀加权"。
理由与算例见 [比赛入口 §3.0.1](match-entry.md)。

## 4. 开源载具/坦克项目（只取结构，不取代码）

| 方向 | 我们看了什么 | 结论 | 状态 |
|---|---|---|---|
| 履带车运动 | 开源 Godot 履带车普遍走"每条履带 N 条射线做悬挂 + 左右独立扭矩（差速）" | 观感与越障好，但参数难调、回放不稳定 | ⚠️ |
| 坦克参数表 | 常见 schema 是「火力/机动/防护」三段 + 弹药子资源 + 装甲板数组 | 我们照三段分组，但**不做板级模型**（骨架阶段过度设计） | ⚠️ |
| 公平性 | 成熟项目多用"同组中位数比值带"做平衡审计，而不是简单总点数 | 我们两种都做：绝对预算 R1–R3 保证没有免费强度，`audit()` 给组织者做体检 | ⚠️ |

> 这些项目多为个人仓库、许可证不统一（部分未声明），因此**没有复制任何代码**，
> 也没有把它们的数值搬进 `TankLimits`。我们只借用了"结构"这一层。

## 5. 美术素材

| 来源 | 链接 | 许可证 | 用了什么 |
|---|---|---|---|
| Poly Haven · 混凝土/沥青/金属板 | https://polyhaven.com/ | CC0 | 2K albedo / normal / ORM，墙、地面、压条 |
| Poly Haven · 废土天空 HDRI | 同上 | CC0 | 仅作环境光/反射来源（相机俯视，不做可见背景） |

逐文件清单见 [assets/CREDITS.md](../assets/CREDITS.md)。贴图缺失时 `ArenaMaterials` 自动回退纯色，项目仍可运行。

## 6. 维护约定

1. 新增任何"外部数字"（伤害、厚度、跳弹角、奖励系数）必须同时写进本表并标注状态。
2. 新增依赖（插件/库）必须先讨论，默认答案是"写适配器，不加依赖"。
3. 本表与代码不一致时，以代码为准，并当场修表。
