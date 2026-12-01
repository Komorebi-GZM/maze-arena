class_name ChassisBaseline
extends Resource

## 统一车体基线：四队在此基线上调参，不得突破上限。

@export var max_speed := 12.0
@export var accel := 5.5
@export var brake := 9.0
@export var coast_drag := 2.5
@export var reverse_speed := 5.0
@export var turn_rate_static := 55.0
@export var turn_rate_fast := 35.0
@export var mass := 45.0
