# 违规修复任务书（模板）

> 只修合规，不碰算法。组织方复核发现你的车触发了 `rule_violation`，修掉之前记录不干净。

## 0. 事实（组织方实测，可直接引用）

| 项 | 值 |
|---|---|
| 违例种类 | `<rule>`（目前只有 `overspeed`） |
| 次数 | `<N>` / 30 回合（逐 seed：`<a / b / c ...>`） |
| 触发单位 | 只有 `<unit 名>` |
| 观测值 | 例：速度 `14.0000009536743` m/s |
| 判定上限 | `rules.max_speed_cap = 14.0` |
| 裁判动作 | 每帧把速度夹回上限（位移不变，但每次记一条违例） |

## 1. 根因（写给参赛者看的那一句）

`max_speed` 被设成**正好等于硬上限**，物理积分在顶速时产生 1e-6 级浮点超出，
`vel.length() > limit` 每帧成立 —— 不是超速，是踩线。

## 2. 允许的改动（只做这一处）

- `teams/<id>/spec.tres` → `max_speed` 从 `14.0` 改为 **`13.9`**（或 `13.85` 留余量）
- **其他参数一律不动**；`tank.gd` 的战术/逻辑**一律不动**（本轮不评比算法）
- 不改 `arena/**`、`tank/**`、`tools/**`、`docs/**`、`teams/final.json`

## 3. 交付

- 完整 `spec.tres`（一个代码块，首行 `# path: teams/<id>/spec.tres`）
- 一句话说明改了什么、为什么

## 4. 自检（贴真实输出，不许编）

```bash
bash tools/launch.sh check --config=teams/<id>/match.json
bash tools/launch.sh match --config=teams/final.json --seed=3 --out=/tmp/fix3.json
python3 -c "import json;print(json.load(open('/tmp/fix3.json'))['events']['violations'])"
```

期望输出 `0`。若仍非 0，继续降到 `13.8` 并说明留了多少余量。

## 5. 判负条件

1. 改了 `teams/<id>/` 之外任何文件
2. 借这次改动顺手调战术/其他参数（本轮只做合规）
3. 只给 diff 或省略号片段
