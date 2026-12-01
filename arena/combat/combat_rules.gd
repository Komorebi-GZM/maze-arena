class_name CombatRules
extends Resource

## 全局对抗规则常量。四队共用同一份，不允许坦克自行修改。

@export var hull_hp := 100.0
@export var turret_hp := 55.0
@export var track_hp := 70.0

@export var hull_mult := 1.0
@export var turret_mult := 0.6
@export var track_mult := 0.85

@export var angle_min_factor := 0.55
@export var spawn_protection_sec := 3.0

@export var max_speed_cap := 14.0
@export var max_height := 1.2
@export var max_step_per_tick := 1.5
@export var max_fire_range := 100.0

@export var track_speed_factor := 0.35
@export var track_turn_factor := 0.6

@export var friendly_fire := true
@export var out_of_bounds_kill := true
