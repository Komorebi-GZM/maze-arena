# BRAVO 参赛提交存档

- 投放目录：`participant/BRAVO/teams/bravo`
- 入库 commit：`d8457cc`（teams/bravo/）
- 说明：最长缝贪心导航；占位权重(随机小权重)；source=placeholder

| 文件 | 字节 | sha256 |
|---|---|---|
| `spec.tres` | 760 | `4009753fdf8b2a4c712c2eb33854b11a3f75d39e61d18ce8b9d9123af5445ee4` |
| `tank.gd` | 7647 | `18bd8eb1b2a49606432629ee69538ca1a58756f6019b141c50c62499c60fa135` |
| `policy.json` | 6712 | `4f83b9a106f39c7576041b4267c4555bf446b0666e5e813ce1b3472a4e40cd72` |
| `REPORT.md` | 704 | `2b2e5d632a8737d735481c31cd6bd79e3c65ac917091dc243227fe527a0f5c48` |
| `match.json` | 950 | `dbb2e4feb7838f319b61d36d388c76e17dddb0ca1607f64909d9fa1f074d5df3` |

## 后续修复（1 次）

| 日期 | 文件 | sha256 | 变更 |
|---|---|---|---|
| 2026-12-02 | `fixes/2026-12-02-spec.tres` | `c2573429d12b3ac72e08d68a66b6e7c350bcb2edad324f86ba6a8148bf3d5ec2` | `max_speed` 14.0 → 13.9 |

原因：组织方复核发现 2217 次 `overspeed`（速度 14.0000009536743，上限 14.0），
根因是顶速踩线浮点误差。修复后 seed 3/4/5 违例归零（112/348/263 → 0）。
