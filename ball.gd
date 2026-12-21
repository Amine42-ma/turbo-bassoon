class_name Ball
extends RigidBody3D
## The ball: bouncy sphere with an extra "kick" impulse when a car hits it (more punch, less randomness).

const MAX_SPEED := 44.0
const MAX_SPIN := 7.0

var last_touch: Car = null
var _reset_pos := Vector3.ZERO
var _do_reset := false
var _hit_cd := {}
var _glow_mat: StandardMaterial3D


func _ready() -> void:
	mass = 30.0
	collision_layer = 4
	collision_mask = 1 | 2
	can_sleep = false
	continuous_cd = true
	contact_monitor = true
	max_contacts_reported = 6
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.04
	angular_damp = 0.9
	var pm := PhysicsMaterial.new()
	pm.friction = 0.35
	pm.bounce = 0.62
	physics_material_override = pm

	var cs := CollisionShape3D.new()
	var sh := SphereShape3D.new()
	sh.radius = G.BALL_R
	cs.shape = sh
	add_child(cs)

	var model: Node3D = (load("res://ball.glb") as PackedScene).instantiate()
	model.scale = Vector3.ONE * (G.BALL_R / 2.0)
	add_child(model)
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		for i in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(i)
			if m is StandardMaterial3D and String(m.resource_name).begins_with("ball_glow"):
				_glow_mat = (m as StandardMaterial3D).duplicate() as StandardMaterial3D
				mi.set_surface_override_material(i, _glow_mat)

	body_entered.connect(_on_body_entered)


func reset_to(pos: Vector3) -> void:
	_reset_pos = pos
	_do_reset = true
	last_touch = null


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if _do_reset:
		_do_reset = false
		state.transform = Transform3D(Basis.IDENTITY, _reset_pos)
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		return
	var v := state.linear_velocity
	if v.length() > MAX_SPEED:
		state.linear_velocity = v.normalized() * MAX_SPEED
	var w := state.angular_velocity
	if w.length() > MAX_SPIN:
		state.angular_velocity = w.normalized() * MAX_SPIN


func _on_body_entered(body: Node) -> void:
	if body is Car:
		var car := body as Car
		var now := Time.get_ticks_msec()
		if _hit_cd.has(car) and now - int(_hit_cd[car]) < 120:
			return
		_hit_cd[car] = now
		last_touch = car
		# punchy hit: impulse along (car centre -> ball), a bit flattened so shots don't all go up
		var rel := car.linear_velocity - linear_velocity
		var rs := rel.length()
		var dir := global_position - (car.global_position + car.global_transform.basis.y * 0.15)
		dir.y *= 0.55
		if dir.length() < 0.01:
			dir = -car.global_transform.basis.z
		dir = dir.normalized()
		var extra: float = clampf(rs * 0.42, 0.0, 22.0) * float(car.spec.power)
		linear_velocity += dir * extra
		if car.is_player or rs > 12.0:
			G.sfx("hit", clampf(-14.0 + rs * 0.45, -12.0, 0.0), randf_range(0.92, 1.08))
	elif body is StaticBody3D:
		var sp := linear_velocity.length()
		if sp > 9.0:
			G.sfx("bump", clampf(-20.0 + sp * 0.4, -16.0, -2.0), randf_range(0.9, 1.1))
