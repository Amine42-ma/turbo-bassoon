class_name Car
extends RigidBody3D
## Arcade rocket-car: raycast "wheels", custom ground/air control, boost, jump, dodge-flip.
## Forward is -Z (like every Godot node).  Input is written by the player controller or by a bot.

# ---- tuning (metres / seconds) ----
const ACCEL := 22.0
const BRAKE := 48.0
const COAST := 24.0
const BOOST_ACC := 20.0
const BOOST_MULT := 1.3
const BOOST_USE := 30.0
const GRIP := 16.0
const DRIFT_GRIP := 2.0
const STEER_SLOW := 3.2
const STEER_FAST := 1.55
const JUMP_V := 10.5
const JUMP_HOLD_ACC := 30.0
const DODGE_V := 10.0
const DODGE_SPIN := 11.0
const AIR_PITCH := 5.5
const AIR_YAW := 4.2
const AIR_ROLL := 6.0

var spec: Dictionary
var team := 0
var slot := 0
var is_player := false

# input (set every physics frame)
var in_steer := 0.0
var in_throttle := 0.0
var in_pitch := 0.0
var in_jump := false
var in_boost := false
var in_drift := false

# state
var boost := 33.0
var active := false
var grounded := false
var ground_n := Vector3.UP
var boosting := false
var forward_speed := 0.0
var speed := 0.0
var air_time := 0.0

var _jumps_left := 2
var _air_window := 0.0
var _jump_prev := false
var _jump_hold := 0.0
var _ground_lock := 0.0
var _dodge_t := 0.0
var _dodge_w := Vector3.ZERO
var _stuck_t := 0.0
var _do_reset := false
var _reset_xf := Transform3D.IDENTITY
var _ray: PhysicsRayQueryParameters3D
var _wheel_pts: Array[Vector3] = []

# visuals
var _wheel_spin_nodes: Array[Node3D] = []
var _front_pivots: Array[Node3D] = []
var _spin := 0.0
var _steer_vis := 0.0
var _flame: CPUParticles3D
var _glow: MeshInstance3D
var _engine: Node
var _boost_snd: Node
var _flame2: CPUParticles3D
var _turbo_light: OmniLight3D
var _idle: AudioStreamPlayer
var _jets: Array[MeshInstance3D] = []


var showcase := false
var net_fix := Vector3.ZERO
var net_rot := Quaternion.IDENTITY


func setup(p_spec: Dictionary, p_team: int, p_slot: int, p_player: bool, p_showcase := false) -> void:
	showcase = p_showcase
	spec = p_spec
	team = p_team
	slot = p_slot
	is_player = p_player
	mass = spec.mass
	collision_layer = 2
	collision_mask = 1 | 2 | 4
	can_sleep = false
	continuous_cd = true
	contact_monitor = true
	max_contacts_reported = 12
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	angular_damp = 0.0
	var pm := PhysicsMaterial.new()
	pm.friction = 0.0
	pm.bounce = 0.0
	physics_material_override = pm
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0, -0.15, 0)

	var cs := CollisionShape3D.new()
	cs.shape = _build_shape()
	add_child(cs)

	# ground probes (one per wheel)
	for sx in [-1.0, 1.0]:
		_wheel_pts.append(Vector3(sx * spec.wx, 0.0, -spec.fy))
		_wheel_pts.append(Vector3(sx * spec.wx, 0.0, spec.ry))
	_ray = PhysicsRayQueryParameters3D.new()
	_ray.collision_mask = 1

	_build_visuals()
	if showcase:
		freeze = true
		freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		collision_layer = 0
		collision_mask = 0
		contact_monitor = false
		return
	_build_audio()


func _build_shape() -> ConvexPolygonShape3D:
	var r: float = spec.r
	var hl: float = spec.hl
	var hw: float = spec.hw
	var ht: float = spec.ht
	var ct: float = spec.ct
	var pts := PackedVector3Array()
	var rings := [
		[-r + 0.02, hw - 0.22, hl - 0.45],
		[-0.1, hw, hl],
		[ht - 0.1, hw, hl - 0.25],
		[ht, hw - 0.25, hl - 0.65],
	]
	for rg in rings:
		for sx in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				pts.append(Vector3(sx * rg[1], rg[0], sz * rg[2]))
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			pts.append(Vector3(sx * hw * 0.62, ct, sz * 0.8))
	var s := ConvexPolygonShape3D.new()
	s.points = pts
	return s


func _build_visuals() -> void:
	var model: Node3D = (load(spec.model) as PackedScene).instantiate()
	add_child(model)
	_tint(model)
	_add_kit()

	var wheel_scene: PackedScene = load("res://wheel.glb")
	var sc: float = spec.r / 0.41
	for sx in [-1.0, 1.0]:
		for front in [true, false]:
			var pivot := Node3D.new()
			pivot.position = Vector3(sx * spec.wx, 0.0, -spec.fy if front else spec.ry)
			add_child(pivot)
			var spin := Node3D.new()
			pivot.add_child(spin)
			var w: Node3D = wheel_scene.instantiate()
			w.scale = Vector3.ONE * sc
			if sx < 0.0:
				w.rotation.y = PI
			spin.add_child(w)
			_wheel_spin_nodes.append(spin)
			if front:
				_front_pivots.append(pivot)

	# under-glow in team colour (additive, follows the car)
	var gm := QuadMesh.new()
	gm.size = Vector2(spec.hw * 2.7, spec.hl * 2.5)
	gm.orientation = PlaneMesh.FACE_Y
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.albedo_texture = G.tex("particle")
	mat.albedo_color = G.TEAM_COLORS[team] * Color(1, 1, 1, 0.4)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.no_depth_test = false
	gm.material = mat
	_glow = MeshInstance3D.new()
	_glow.mesh = gm
	_glow.position = Vector3(0, -spec.r + 0.06, 0)
	_glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_glow)

	# boost flame
	_flame = CPUParticles3D.new()
	_flame.amount = 130
	_flame.lifetime = 0.34
	_flame.emitting = false
	_flame.local_coords = false
	_flame.direction = Vector3(0, 0, 1)
	_flame.spread = 7.0
	_flame.gravity = Vector3.ZERO
	_flame.initial_velocity_min = 7.0
	_flame.initial_velocity_max = 11.0
	_flame.scale_amount_min = 0.8
	_flame.scale_amount_max = 1.3
	var gr := Gradient.new()
	gr.colors = PackedColorArray([Color(0.75, 0.95, 1, 1), Color(0.15, 0.45, 1, 0.9), Color(1, 0.3, 0.0, 0.0)])
	gr.offsets = PackedFloat32Array([0.0, 0.4, 1.0])
	_flame.color_ramp = gr
	var qm := QuadMesh.new()
	qm.size = Vector2(0.65, 0.65)
	var fm := StandardMaterial3D.new()
	fm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	fm.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	fm.billboard_keep_scale = true
	fm.albedo_texture = G.tex("particle")
	fm.vertex_color_use_as_albedo = true
	qm.material = fm
	_flame.mesh = qm
	_flame.position = Vector3(0, 0.05, spec.hl - 0.1)
	_flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_flame)
	_flame.position.x = -0.36
	_flame2 = _flame.duplicate() as CPUParticles3D
	_flame2.position.x = 0.36
	add_child(_flame2)
	for x in [-0.36, 0.36]:
		var cone := CylinderMesh.new()
		cone.top_radius = 0.0
		cone.bottom_radius = 0.17
		cone.height = 1.5
		var jm := StandardMaterial3D.new()
		jm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		jm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		jm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		jm.albedo_color = Color(0.35, 0.75, 1.0, 0.8)
		cone.material = jm
		var jet := MeshInstance3D.new()
		jet.mesh = cone
		jet.rotation.x = PI / 2.0
		jet.position = Vector3(x, 0.05, spec.hl + 0.7)
		jet.visible = false
		add_child(jet)
		_jets.append(jet)
	_turbo_light = OmniLight3D.new()
	_turbo_light.light_color = Color(0.3, 0.6, 1.0)
	_turbo_light.light_energy = 3.0
	_turbo_light.omni_range = 7.0
	_turbo_light.position = Vector3(0, 0.4, spec.hl + 0.6)
	_turbo_light.visible = false
	add_child(_turbo_light)


func _tint(root: Node) -> void:
	var col: Color = G.TEAM_COLORS[team]
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		for i in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(i)
			if m == null or not (m is StandardMaterial3D):
				continue
			var nm := String(m.resource_name)
			if nm.begins_with("paint"):
				var pm := (m as StandardMaterial3D).duplicate() as StandardMaterial3D
				pm.albedo_color = col
				pm.metallic = 0.4
				pm.roughness = 0.24
				pm.clearcoat_enabled = true
				pm.clearcoat = 1.0
				pm.clearcoat_roughness = 0.05
				mi.set_surface_override_material(i, pm)
			elif nm.begins_with("glass"):
				var gm := (m as StandardMaterial3D).duplicate() as StandardMaterial3D
				gm.metallic = 0.9
				gm.roughness = 0.06
				mi.set_surface_override_material(i, gm)


func _build_audio() -> void:
	if is_player:
		var p := AudioStreamPlayer.new()
		p.stream = G.ogg("drive")
		p.volume_db = -9.0
		add_child(p)
		_engine = p
		var b := AudioStreamPlayer.new()
		b.stream = G.ogg("turbo")
		b.volume_db = -10.0
		add_child(b)
		_boost_snd = b
		_idle = AudioStreamPlayer.new()
		_idle.stream = G.ogg("idle")
		add_child(_idle)
	else:
		var p3 := AudioStreamPlayer3D.new()
		p3.stream = G.ogg("drive")
		p3.volume_db = -12.0
		p3.max_distance = 70.0
		p3.unit_size = 12.0
		add_child(p3)
		_engine = p3


func _ready() -> void:
	if _engine and G.sound:
		_engine.play()


# ------------------------------------------------------------------------ control
func reset_to(pos: Vector3, look_at_pos: Vector3, p_boost := 33.0) -> void:
	var dir := look_at_pos - pos
	dir.y = 0.0
	if dir.length() < 0.01:
		dir = Vector3(0, 0, -1)
	_reset_xf = Transform3D(Basis.looking_at(dir.normalized(), Vector3.UP), pos)
	_do_reset = true
	boost = p_boost
	in_steer = 0.0
	in_throttle = 0.0
	in_pitch = 0.0
	in_jump = false
	in_boost = false
	in_drift = false


func clear_input() -> void:
	in_steer = 0.0
	in_throttle = 0.0
	in_pitch = 0.0
	in_jump = false
	in_boost = false
	in_drift = false


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	var dt: float = state.step
	if _do_reset:
		_do_reset = false
		state.transform = _reset_xf
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		_dodge_t = 0.0
		_jump_hold = 0.0
		_ground_lock = 0.0
		_jumps_left = 2
		return

	if net_fix != Vector3.ZERO or net_rot != Quaternion.IDENTITY:
		state.transform = Transform3D((Basis(net_rot) * state.transform.basis).orthonormalized(), state.transform.origin + net_fix)
		net_fix = Vector3.ZERO
		net_rot = Quaternion.IDENTITY
	var xf: Transform3D = state.transform
	var up: Vector3 = xf.basis.y
	var fwd: Vector3 = -xf.basis.z
	var right: Vector3 = xf.basis.x
	var v: Vector3 = state.linear_velocity
	var w: Vector3 = state.angular_velocity
	speed = v.length()

	if not active:
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		boosting = false
		return

	_probe_ground(state, xf, up)
	if _ground_lock > 0.0:
		_ground_lock -= dt
	var on_ground := grounded and _ground_lock <= 0.0

	# ---- boost bookkeeping
	boosting = in_boost and boost > 0.0
	if boosting:
		boost = maxf(0.0, boost - BOOST_USE * dt)

	# ---- jump bookkeeping
	if on_ground:
		_jumps_left = 2
		_air_window = 1.5
		air_time = 0.0
	else:
		air_time += dt
		_air_window -= dt
		if _air_window <= 0.0:
			_jumps_left = 0
	var jump_edge := in_jump and not _jump_prev
	_jump_prev = in_jump

	if jump_edge and _jumps_left > 0 and _dodge_t <= 0.0:
		if _jumps_left == 2:
			v += up * JUMP_V
			_jump_hold = 0.2
			_ground_lock = 0.1
			_air_window = 1.5
			on_ground = false
			G.sfx("jump", -9.0) if is_player else null
		else:
			var df := in_pitch
			var ds := in_steer
			if absf(df) < 0.25 and absf(ds) < 0.25:
				v += up * JUMP_V
				G.sfx("jump", -9.0) if is_player else null
			else:
				var hf := fwd - Vector3.UP * fwd.dot(Vector3.UP)
				var hr := right - Vector3.UP * right.dot(Vector3.UP)
				hf = hf.normalized() if hf.length() > 0.05 else fwd
				hr = hr.normalized() if hr.length() > 0.05 else right
				var dd := (hf * df + hr * ds)
				dd = dd.normalized() if dd.length() > 0.01 else hf
				v += dd * DODGE_V
				v.y *= 0.55
				_dodge_w = (-right * df + fwd * ds).normalized() * DODGE_SPIN
				_dodge_t = 0.5
				G.sfx("dodge", -4.0) if is_player else null
		_jumps_left -= 1

	if in_jump and _jump_hold > 0.0:
		v += up * JUMP_HOLD_ACC * dt
		_jump_hold -= dt
	else:
		_jump_hold = 0.0

	var max_v: float = spec.max_speed * (BOOST_MULT if boosting else 1.0)

	if on_ground:
		# ---------------- ground driving
		var n := ground_n
		var axis := up.cross(n)
		var fg := fwd - n * fwd.dot(n)
		if fg.length() < 0.05:
			fg = (-xf.basis.z).slide(n)
		fg = fg.normalized()
		var rg := fg.cross(n).normalized()
		var vn := v.dot(n)
		var vt := v - n * vn
		var vf := vt.dot(fg)
		var vs := vt.dot(rg)

		var acc := 0.0
		var thr := in_throttle
		if absf(thr) > 0.02:
			if signf(thr) == signf(vf) or absf(vf) < 0.6:
				acc = thr * ACCEL * spec.accel * (1.0 - clampf(absf(vf) / max_v, 0.0, 1.0))
			else:
				acc = thr * BRAKE
		else:
			acc = -signf(vf) * minf(COAST, absf(vf) / dt)
		vf += acc * dt
		if boosting:
			vf += BOOST_ACC * dt
		if vf > max_v:
			vf = maxf(max_v, vf - 40.0 * dt)
		vf = maxf(vf, -spec.max_speed * 0.6)

		var grip := DRIFT_GRIP if in_drift else GRIP
		vs *= exp(-grip * dt)
		forward_speed = vf

		var sgn := 1.0 if vf >= -0.4 else -1.0
		var k := clampf(absf(vf) / spec.max_speed, 0.0, 1.0)
		var rate: float = lerpf(STEER_SLOW, STEER_FAST, k) * float(spec.steer) * (1.45 if in_drift else 1.0)
		var yaw: float = -in_steer * rate * sgn
		w = axis * 14.0 + n * yaw
		v = fg * vf + rg * vs - n * 0.6
	else:
		# ---------------- air
		forward_speed = lerpf(forward_speed, 0.0, 1.0 - exp(-1.0 * dt))
		if boosting:
			v += fwd * BOOST_ACC * dt
			if v.length() > max_v:
				v = v.normalized() * maxf(max_v, v.length() - 40.0 * dt)
		if _dodge_t > 0.0:
			_dodge_t -= dt
			w = _dodge_w
		else:
			var has_input := absf(in_pitch) > 0.05 or absf(in_steer) > 0.05
			if has_input:
				var target := Vector3.ZERO
				if in_drift:
					target = fwd * (in_steer * AIR_ROLL) - right * (in_pitch * AIR_PITCH)
				else:
					target = -up * (in_steer * AIR_YAW) - right * (in_pitch * AIR_PITCH)
				w = w.move_toward(target, 34.0 * dt)
			else:
				w *= exp(-3.0 * dt)
				if air_time > 0.35:
					var lvl := up.cross(Vector3.UP)
					if lvl.length() < 0.15 and up.dot(Vector3.UP) < 0.0:
						lvl = fwd
					w = w.lerp(lvl * 4.0, 1.0 - exp(-5.0 * dt))
		if w.length() > 12.0:
			w = w.normalized() * 12.0

	# ---- stuck recovery (on the roof / on its side)
	if not grounded and state.get_contact_count() > 0 and v.length() < 5.0:
		_stuck_t += dt
		if _stuck_t > 1.6:
			_stuck_t = 0.0
			var hf2 := Vector3(fwd.x, 0.0, fwd.z)
			if hf2.length() < 0.1:
				hf2 = Vector3(right.x, 0.0, right.z)
			var nb := Basis.looking_at(hf2.normalized(), Vector3.UP)
			state.transform = Transform3D(nb, xf.origin + Vector3.UP * 1.2)
			v = Vector3.ZERO
			w = Vector3.ZERO
	else:
		_stuck_t = 0.0

	state.linear_velocity = v
	state.angular_velocity = w


func _probe_ground(state: PhysicsDirectBodyState3D, xf: Transform3D, up: Vector3) -> void:
	var space := state.get_space_state()
	var hits := 0
	var nsum := Vector3.ZERO
	var r: float = spec.r
	_ray.exclude = [get_rid()]
	for p in _wheel_pts:
		_ray.from = xf * p + up * 0.2
		_ray.to = xf * p - up * (r + 0.32)
		var res := space.intersect_ray(_ray)
		if not res.is_empty():
			hits += 1
			nsum += res.normal
	grounded = hits >= 2
	if grounded:
		ground_n = nsum.normalized()


# ------------------------------------------------------------------------ visuals
func _process(delta: float) -> void:
	var r: float = spec.r
	_spin += forward_speed * delta / r
	var steer_target := in_steer * 0.45 if grounded else 0.0
	_steer_vis = lerpf(_steer_vis, steer_target, 1.0 - exp(-12.0 * delta))
	for s in _wheel_spin_nodes:
		s.rotation.x = -_spin
	for p in _front_pivots:
		p.rotation.y = -_steer_vis
	if _flame:
		_flame.emitting = boosting
		_flame2.emitting = boosting
		_turbo_light.visible = boosting
	for jet in _jets:
		jet.visible = boosting
		jet.scale.y = randf_range(0.8, 1.35)
	if _glow:
		var a := 0.4 + (0.3 if boosting else 0.0)
		(_glow.mesh.material as StandardMaterial3D).albedo_color = G.TEAM_COLORS[team] * Color(1, 1, 1, a)
	if _engine:
		var k := clampf(speed / (spec.max_speed * BOOST_MULT), 0.0, 1.0)
		_engine.pitch_scale = 0.65 + k * 1.15 + (0.1 if boosting else 0.0)
		_engine.volume_db = (-9.0 if is_player else -12.0) + (0.0 if active else -12.0)
		if G.sound and not _engine.playing:
			_engine.play()
		elif not G.sound and _engine.playing:
			_engine.stop()
	if _idle:
		var mv := clampf(speed / 8.0, 0.0, 1.0) if active else 0.0
		_idle.volume_db = linear_to_db(maxf(0.001, 1.0 - mv)) - 6.0
		_engine.volume_db = linear_to_db(maxf(0.001, mv)) - 8.0
		if G.sound != _idle.playing:
			_idle.playing = G.sound
	if _boost_snd:
		if boosting and G.sound:
			if not _boost_snd.playing:
				_boost_snd.play()
		elif _boost_snd.playing:
			_boost_snd.stop()


func _part(size: Vector3, pos: Vector3, col: Color, glow := 0.0) -> void:
	var b := BoxMesh.new()
	b.size = size
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.metallic = 0.5
	m.roughness = 0.3
	if glow > 0.0:
		m.emission_enabled = true
		m.emission = col
		m.emission_energy_multiplier = glow
	b.material = m
	var mi := MeshInstance3D.new()
	mi.mesh = b
	mi.position = pos
	add_child(mi)


func _add_kit() -> void:
	var dark := Color(0.03, 0.035, 0.045)
	var tc: Color = G.TEAM_COLORS[team]
	var hl: float = spec.hl
	var hw: float = spec.hw
	var gap: float = spec.fy + spec.ry - spec.r * 2.0 - 0.2
	var mid: float = (spec.ry - spec.fy) * 0.5
	_part(Vector3(hw * 1.5, 0.05, 0.4), Vector3(0, -0.18, -hl + 0.2), dark)
	for sx in [-1.0, 1.0]:
		_part(Vector3(0.14, 0.13, gap), Vector3(sx * hw * 0.95, -0.14, mid), dark)
		_part(Vector3(0.03, 0.035, gap), Vector3(sx * (hw * 0.95 + 0.08), -0.11, mid), tc, 2.5)
	for sx in [-1.0, 1.0]:
		_part(Vector3(0.34, 0.09, 0.06), Vector3(sx * hw * 0.6, 0.12, -hl + 0.04), Color(0.85, 0.95, 1.0), 4.0)
		_part(Vector3(0.42, 0.07, 0.06), Vector3(sx * hw * 0.55, 0.18, hl - 0.04), Color(1.0, 0.05, 0.03), 3.0)
		_part(Vector3(0.2, 0.16, 0.3), Vector3(sx * 0.36, 0.02, hl - 0.08), Color(0.55, 0.57, 0.62))
		_part(Vector3(0.07, 0.32, 0.12), Vector3(sx * hw * 0.55, spec.ht + 0.08, hl - 0.3), dark)
	_part(Vector3(hw * 1.8, 0.06, 0.42), Vector3(0, spec.ht + 0.26, hl - 0.28), dark)
	_part(Vector3(hw * 1.8, 0.025, 0.06), Vector3(0, spec.ht + 0.30, hl - 0.08), tc, 2.5)
	for x in [-0.45, -0.15, 0.15, 0.45]:
		_part(Vector3(0.05, 0.16, 0.4), Vector3(x, -0.13, hl - 0.2), dark)
