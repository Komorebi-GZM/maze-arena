class_name ProbeWalker
extends CharacterBody3D

@export var speed := 12.0
@export var gravity := 30.0

func _ready() -> void:
	collision_layer = 8
	collision_mask = 1
	var cs := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.5
	capsule.height = 1.8
	cs.shape = capsule
	cs.position = Vector3(0.0, 0.9, 0.0)
	add_child(cs)

func _physics_process(delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	var forward := Vector3.FORWARD
	var right := Vector3.RIGHT
	if cam != null:
		forward = -cam.global_transform.basis.z
		forward.y = 0.0
		forward = forward.normalized()
		right = cam.global_transform.basis.x
		right.y = 0.0
		right = right.normalized()
	var move := Vector3.ZERO
	if Input.is_key_pressed(KEY_W):
		move += forward
	if Input.is_key_pressed(KEY_S):
		move -= forward
	if Input.is_key_pressed(KEY_D):
		move += right
	if Input.is_key_pressed(KEY_A):
		move -= right
	move = move.normalized() * speed
	velocity.x = move.x
	velocity.z = move.z
	if not is_on_floor():
		velocity.y -= gravity * delta
	else:
		velocity.y = 0.0
	move_and_slide()
