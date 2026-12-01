class_name UnitState
extends RefCounted

var team := 0
var hull := 100.0
var turret := 55.0
var track := 70.0
var alive := true
var can_fire := true
var speed_factor := 1.0
var turn_factor := 1.0
var zone_source := "geometry"
var spawn_protect_until := 0.0
var cooldown_until := 0.0
var last_pos := Vector3.ZERO
var violations := {"speed": 0, "height": 0, "step": 0, "bounds": 0}

func to_dict() -> Dictionary:
	return {
		"team": team, "alive": alive, "hull": hull, "turret": turret, "track": track,
		"can_fire": can_fire, "speed_factor": speed_factor, "turn_factor": turn_factor,
		"zone_source": zone_source, "violations": violations.duplicate(),
	}
