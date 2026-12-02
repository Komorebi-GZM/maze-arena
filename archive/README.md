# 存档策略

`archive/submissions/<TEAM>/` 保存的是**该队交付到达时的逐字节快照**，不是仓库里的当前版本。

## 结构

```
archive/submissions/ALPHA/
├── spec.tres  tank.gd  policy.json  REPORT.md  match.json
├── MANIFEST.md            # 每个文件的字节数与 sha256
└── fixes/                 # 交付后的修复快照（如 BRAVO 的 max_speed 14.0→13.9）
    └── 2026-12-02-spec.tres
```

## 规则

1. **只增不改**：存档里的文件一旦写入就不动；后续修复进 `fixes/<日期>-<文件名>`。
2. **优先级**：`fixes/` 里的同名文件视为最新版本，`tools/clean_workspace.sh` 按此比对。
3. **校验**：`shasum -a 256 archive/submissions/<TEAM>/<文件>` 与 MANIFEST 对得上才算完整。
4. **为什么留**：`teams/<id>/` 会被训练权重、重构覆盖；存档保证"它当初交了什么"永远可查。

## 当前四队

| 队 | 首次存档 | 后续修复 |
|---|---|---|
| ALPHA | 5 文件 | — |
| BRAVO | 5 文件 | 1 次（`spec.tres`） |
| CHARLIE | 6 文件（含 `TRAIN_PLAN.md`） | — |
| DELTA | 7 文件（含 `train.py`、`ppo.zip`） | — |
