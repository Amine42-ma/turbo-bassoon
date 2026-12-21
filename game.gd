class_name GameMatch
extends Node3D
## One match: builds the arena, ball, cars, boost pads, camera and HUD, and runs the rules.

signal quit_to_menu
signal restart_match

var _fx: Node
enum S { COUNTDOWN, PLAYING, GOAL, ENDED }

const COUNT_TIME := 3.0
const KICK := [Vector3(0, 0, 30.0), Vector3(-13, 0, 24.0), Vector3(13, 0, 24.0), Vector3(0, 0, 40.0)]
const BIG_PADS := [Vector2(27, 41), Vector2(-27, 41), Vector2(27, -41), Vector2(-27, -41), Vector2(31, 0), Vector2(-31, 0)]
const SMALL_PADS := [Vector2(0, 44), Vector2(13, 38), Vector2(24, 33), Vector2(30, 22), Vector2(11, 24),
		Vector2(21, 13), Vector2(0, 20), Vector2(14, 3)]

var state := S.COUNTDOWN
var state_t := 0.0
var time_left := 180.0
var overtime := false
var overtime_t := 0.0
var score := [0, 0]
var cars: Array[Car] = []
var brains: Array[BotBrain] = []
var player: Car
var ball: Ball
var pads: Array = []
var hud: HUD
var cam: Camera3D
var ball_cam := true
var paused := false

var _cam_dir := Vector3(0, 0, -1)
var _cam_up := Vector3.UP
var _count_last := -1
var _role_t := 0.0
var _arena_root: Node3D
var _test := false
var _test_t := 0.0
var _test_log_t := 0.0
var _shots: Array = []
var _test_brain: BotBrain
var _goal_cam_t := 0.0


func _ready() -> void:
	ball_cam = G.ball_cam
	time_left = G.minutes * 60.0
	_test = G.test_args.has("test")
	_build_environment()
	_build_arena()
	_build_pads()
	ball = Ball.new()
	ball.position = Vector3(0, 6.0, 0)
	add_child(ball)
	_spawn_cars()
	_build_camera()
	_build_hud()
	_start_kickoff()
	G.play_music(true, "game")
	_fx = preload("res://fx.gd").new()
	add_child.call_deferred(_fx)
	Net.game = self
	if Net.guest():
		for b in cars.filter(func(x): return x != player):
			b.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
			b.freeze = true
			b.contact_monitor = false
	if _test:
		for s in String(G.test_args.get("shot_at", "")).split(",", false):
			_shots.append(float(s))


# ------------------------------------------------------------------ world
func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.02, 0.04, 0.12)
	sm.sky_horizon_color = Color(0.28, 0.34, 0.55)
	sm.ground_horizon_color = Color(0.28, 0.34, 0.55)
	sm.ground_bottom_color = Color(0.02, 0.03, 0.06)
	sm.sky_curve = 0.15
	sky.sky_material = sm
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.9
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.05
	if G.quality > 0:
		env.glow_enabled = true
		env.glow_intensity = 0.5
		env.glow_bloom = 0.04
		env.glow_hdr_threshold = 1.15
		env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-62.0, 28.0, 0.0)
	sun.light_energy = 1.15
	sun.light_color = Color(1.0, 0.97, 0.92)
	sun.shadow_enabled = G.quality > 0
	sun.directional_shadow_max_distance = 70.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	add_child(sun)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-35.0, 200.0, 0.0)
	fill.light_energy = 0.45
	fill.light_color = Color(0.7, 0.8, 1.0)
	add_child(fill)


func _build_arena() -> void:
	_arena_root = (load("res://arena.glb") as PackedScene).instantiate()
	add_child(_arena_root)
	ArenaStyle.apply(_arena_root)

	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var pm := PhysicsMaterial.new()
	pm.friction = 0.5
	pm.bounce = 0.0
	body.physics_material_override = pm
	add_child(body)
	var arena_mi := _arena_root.find_child("Arena", true, false) as MeshInstance3D
	if arena_mi:
		var cs := CollisionShape3D.new()
		var shape := arena_mi.mesh.create_trimesh_shape() as ConcavePolygonShape3D
		shape.backface_collision = true
		cs.shape = shape
		cs.transform = arena_mi.global_transform
		body.add_child(cs)
	# invisible ceiling
	var ceil_cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(G.HW * 2.0 + 30.0, 2.0, G.HL * 2.0 + 40.0)
	ceil_cs.shape = bs
	ceil_cs.position = Vector3(0, G.CEIL + 1.0, 0)
	body.add_child(ceil_cs)


func _build_pads() -> void:
	var list: Array = []
	for p in BIG_PADS:
		list.append({"pos": p, "big": true})
	var seen := {}
	for p in SMALL_PADS:
		for sx in [1.0, -1.0]:
			for sz in [1.0, -1.0]:
				var q := Vector2(p.x * sx, p.y * sz)
				var key := "%d,%d" % [int(q.x), int(q.y)]
				if not seen.has(key):
					seen[key] = true
					list.append({"pos": q, "big": false})
	for d in list:
		var big: bool = d.big
		var r := 2.2 if big else 1.15
		var root := Node3D.new()
		root.position = Vector3(d.pos.x, 0.03, d.pos.y)
		add_child(root)
		var base := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = r * 1.12
		cm.bottom_radius = r * 1.12
		cm.height = 0.05
		cm.radial_segments = 6 if not big else 8
		var bm := StandardMaterial3D.new()
		bm.albedo_color = Color(0.05, 0.06, 0.09)
		bm.metallic = 0.6
		bm.roughness = 0.4
		cm.material = bm
		base.mesh = cm
		root.add_child(base)
		var glow := MeshInstance3D.new()
		var gm := CylinderMesh.new()
		gm.top_radius = r
		gm.bottom_radius = r
		gm.height = 0.07
		gm.radial_segments = 6 if not big else 8
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(1.0, 0.6, 0.1) if big else Color(1.0, 0.82, 0.25)
		m.emission_enabled = true
		m.emission = Color(1.0, 0.55, 0.08) if big else Color(1.0, 0.75, 0.2)
		m.emission_energy_multiplier = 2.2 if big else 1.6
		gm.material = m
		glow.mesh = gm
		glow.position.y = 0.02
		root.add_child(glow)
		var beam: MeshInstance3D = null
		if big:
			beam = MeshInstance3D.new()
			var bc := CylinderMesh.new()
			bc.top_radius = 1.5
			bc.bottom_radius = 1.9
			bc.height = 3.2
			var bmm := StandardMaterial3D.new()
			bmm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			bmm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
			bmm.albedo_color = Color(1.0, 0.5, 0.1, 0.13)
			bmm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			bmm.cull_mode = BaseMaterial3D.CULL_DISABLED
			bc.material = bmm
			beam.mesh = bc
			beam.position.y = 1.6
			beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(beam)
		pads.append({"pos": Vector3(d.pos.x, 0.0, d.pos.y), "big": big, "r": r + 0.35, "amount": 100.0 if big else 12.0,
				"respawn": 10.0 if big else 4.0, "t": 0.0, "active": true, "glow": glow, "beam": beam})


func _spawn_cars() -> void:
	var n: int = Net.size if Net.online else G.team_size
	for i in n:
		for team in 2:
			var car := Car.new()
			var is_p := i * 2 + team == Net.my_index
			var spec: Dictionary = G.CARS[Net.car_ids[i * 2 + team]] if Net.online else (G.CARS[G.car_id] if is_p else G.CARS[randi() % G.CARS.size()])
			car.setup(spec, team, i, is_p)
			add_child(car)
			cars.append(car)
			if is_p:
				player = car
			elif not Net.online or (Net.is_host and i * 2 + team >= Net._ids.size()):
				brains.append(BotBrain.new(car, self, G.difficulty))
	if _test:
		_test_brain = BotBrain.new(player, self, 2)


func _kick_pos(car: Car) -> Vector3:
	var p: Vector3 = KICK[car.slot]
	if car.team == 1:
		p = Vector3(-p.x, 0.0, -p.z)
	p.y = float(car.spec.r) + 0.1
	return p


func _build_camera() -> void:
	cam = Camera3D.new()
	cam.fov = 80.0
	cam.near = 0.12
	cam.far = 500.0
	cam.current = true
	add_child(cam)
	cam.position = Vector3(0, 6, 38)


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 10
	add_child(layer)
	hud = HUD.new()
	hud.game = self
	layer.add_child(hud)
	hud.pause_pressed.connect(_set_pause.bind(true))
	hud.resume_pressed.connect(_set_pause.bind(false))
	hud.restart_pressed.connect(func():
		get_tree().paused = false
		(quit_to_menu if Net.online else restart_match).emit())
	hud.menu_pressed.connect(func():
		get_tree().paused = false
		quit_to_menu.emit())
	if hud.touch:
		hud.touch.cam_toggled.connect(func(): ball_cam = not ball_cam)


# ------------------------------------------------------------------ flow
func _start_kickoff() -> void:
	state = S.COUNTDOWN
	state_t = 0.0
	_count_last = 4
	ball.reset_to(Vector3(0, G.BALL_R + 0.1, 0))
	for c in cars:
		c.active = false
		c.reset_to(_kick_pos(c), Vector3(0, 0, 0), 33.0)
	hud.set_score(score[0], score[1])
	hud.set_time(time_left if not overtime else overtime_t, overtime)
	if hud.touch:
		hud.touch.reset()


func _begin_play() -> void:
	state = S.PLAYING
	for c in cars:
		c.active = true
	hud.show_msg("GO!", Color(0.4, 1.0, 0.5), 130, 0.5)
	G.sfx("go", -3.0)


func _goal(team: int) -> void:
	score[team] += 1
	state = S.GOAL
	state_t = 0.0
	_goal_cam_t = 0.0
	hud.set_score(score[0], score[1])
	hud.show_msg("GOAL!", G.TEAM_COLORS[team].lightened(0.25), 150, 2.2, "%s SCORES" % G.TEAM_NAMES[team], G.TEAM_COLORS[team].lightened(0.35))
	G.sfx("goal", -2.0)
	_confetti(team)


func _confetti(team: int) -> void:
	var p := CPUParticles3D.new()
	p.position = Vector3(0, 6.0, (-G.HL - 2.0) if team == 0 else (G.HL + 2.0))
	p.amount = 120
	p.lifetime = 2.6
	p.one_shot = true
	p.explosiveness = 0.95
	p.direction = Vector3(0, 1, (1.0) if team == 0 else -1.0)
	p.spread = 70.0
	p.initial_velocity_min = 9.0
	p.initial_velocity_max = 22.0
	p.gravity = Vector3(0, -9.0, 0)
	p.scale_amount_min = 0.5
	p.scale_amount_max = 1.1
	var gr := Gradient.new()
	gr.colors = PackedColorArray([G.TEAM_COLORS[team].lightened(0.5), Color(1, 1, 1, 1), G.TEAM_COLORS[team], Color(1, 1, 1, 0)])
	gr.offsets = PackedFloat32Array([0.0, 0.3, 0.7, 1.0])
	p.color_ramp = gr
	var qm := QuadMesh.new()
	qm.size = Vector2(0.9, 0.9)
	var mm := StandardMaterial3D.new()
	mm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mm.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mm.albedo_texture = G.tex("particle")
	mm.vertex_color_use_as_albedo = true
	qm.material = mm
	p.mesh = qm
	add_child(p)
	p.emitting = true
	get_tree().create_timer(4.0).timeout.connect(p.queue_free)


func _after_goal() -> void:
	if overtime:
		_end_match()
	elif time_left <= 0.0:
		_time_up()
		if state != S.ENDED:
			_start_kickoff()
	else:
		_start_kickoff()


func _time_up() -> void:
	if score[0] == score[1]:
		overtime = true
		overtime_t = 0.0
		hud.show_msg("OVERTIME", Color(1, 0.85, 0.3), 110, 1.6, "NEXT GOAL WINS", Color.WHITE)
		G.sfx("whistle", -4.0)
	else:
		_end_match()


func _end_match() -> void:
	state = S.ENDED
	G.sfx("whistle")
	for c in cars:
		c.clear_input()
	var title := "DRAW"
	var col := Color(1, 0.85, 0.3)
	if score[Net.team()] > score[1 - Net.team()]:
		title = "VICTORY"
		col = Color(0.35, 1.0, 0.5)
	elif score[Net.team()] < score[1 - Net.team()]:
		title = "DEFEAT"
		col = Color(1.0, 0.35, 0.3)
	hud.show_result(title, col, score[0], score[1])
	if hud.touch:
		hud.touch.reset()


func _set_pause(on: bool) -> void:
	if state == S.ENDED and on:
		return
	paused = on
	get_tree().paused = on and not Net.online
	hud.show_pause(on)
	if hud.touch:
		hud.touch.reset()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		if is_inside_tree() and state != S.ENDED and not paused and hud != null and not _test:
			_set_pause(true)


func _input(ev: InputEvent) -> void:
	if ev is InputEventKey and ev.pressed and not ev.echo:
		match ev.keycode:
			KEY_ESCAPE, KEY_P:
				_set_pause(not paused)
			KEY_C:
				ball_cam = not ball_cam
	elif ev is InputEventJoypadButton and ev.pressed:
		if ev.button_index == JOY_BUTTON_Y:
			ball_cam = not ball_cam
		elif ev.button_index == JOY_BUTTON_START:
			_set_pause(not paused)


# ------------------------------------------------------------------ per-frame logic
func _physics_process(dt: float) -> void:
	if Net.guest():
		_guest_step(dt)
		return
	if Net.online:
		for idx in Net.remote:
			var r: Array = Net.remote[idx]
			var c := cars[idx]
			c.in_steer = clampf(r[0], -1.0, 1.0)
			c.in_pitch = clampf(r[1], -1.0, 1.0)
			c.in_throttle = clampf(r[2], -1.0, 1.0)
			c.in_jump = Net.jumps.erase(idx) or r[3]  # never lose a quick tap
			c.in_boost = r[4]
			c.in_drift = r[5]
		while not Net.dropped.is_empty():
			brains.append(BotBrain.new(cars[Net.dropped.pop_back()], self, G.difficulty))
		if Engine.get_physics_frames() % 6 == 0:
			_send_snap()
	match state:
		S.COUNTDOWN:
			state_t += dt
			var remain := COUNT_TIME - state_t
			var n := int(ceil(remain))
			if n != _count_last and n > 0:
				_count_last = n
				hud.show_msg(str(n), Color(1, 1, 1), 150, 0.55)
				G.sfx("beep", -4.0)
			if remain <= 0.0:
				_begin_play()
		S.PLAYING:
			_play_step(dt)
		S.GOAL:
			state_t += dt
			if state_t > 3.4 and not _fx.on:
				_after_goal()
	_update_pads(dt)
	_read_player()
	for b in brains:
		if state == S.PLAYING:
			b.think(dt)
		else:
			b.car.clear_input()
	_check_bounds()
	if _test:
		_test_tick(dt)


func _play_step(dt: float) -> void:
	if overtime:
		overtime_t += dt
	else:
		time_left -= dt
		if time_left <= 0.0:
			time_left = 0.0
			_time_up()
	hud.set_time(time_left if not overtime else overtime_t, overtime)
	var bp := ball.global_position
	if absf(bp.x) < G.GOAL_HW and bp.y < G.GOAL_H + 1.0:
		if bp.z < -(G.HL + 0.9):
			_goal(0)
		elif bp.z > G.HL + 0.9:
			_goal(1)
	_role_t -= dt
	if _role_t <= 0.0:
		_role_t = 0.4
		_assign_roles()


func _assign_roles() -> void:
	var bp := ball.global_position
	for team in 2:
		var list: Array = []
		for c in cars:
			if c.team == team:
				var p := c.global_position
				list.append([Vector2(p.x - bp.x, p.z - bp.z).length(), c])
		list.sort_custom(func(a, b): return a[0] < b[0])
		for i in list.size():
			var c: Car = list[i][1]
			for b in brains:
				if b.car == c:
					b.role = mini(i, 2)


func _check_bounds() -> void:
	var bp := ball.global_position
	if absf(bp.x) > G.HW + 3.0 or absf(bp.z) > G.HL + G.GOAL_D + 4.0 or bp.y > G.CEIL + 4.0 or bp.y < -4.0:
		ball.reset_to(Vector3(0, 8.0, 0))
	for c in cars:
		var p := c.global_position
		if absf(p.x) > G.HW + 3.0 or absf(p.z) > G.HL + G.GOAL_D + 4.0 or p.y > G.CEIL + 4.0 or p.y < -4.0:
			var k := _kick_pos(c)
			k.y += 1.0
			c.reset_to(k, Vector3(0, 0, 0), c.boost)


func _update_pads(dt: float) -> void:
	for p in pads:
		if not p.active:
			p.t -= dt
			if p.t <= 0.0:
				p.active = true
				(p.glow as Node3D).visible = true
				if p.beam:
					(p.beam as Node3D).visible = true
			continue
		for c in cars:
			if not c.active and state != S.GOAL:
				continue
			var cp := c.global_position
			var dx: float = cp.x - p.pos.x
			var dz: float = cp.z - p.pos.z
			if dx * dx + dz * dz < p.r * p.r and cp.y < 1.9 and c.boost < 100.0:
				c.boost = minf(100.0, c.boost + p.amount)
				p.active = false
				p.t = p.respawn
				(p.glow as Node3D).visible = false
				if p.beam:
					(p.beam as Node3D).visible = false
				if c.is_player:
					G.sfx("pad", -6.0, 1.0 if not p.big else 0.8)
				break


func nearest_pad(from: Vector3, prefer_big: bool) -> Vector3:
	var best := Vector3(0, 0, 0)
	var best_d := 1e9
	for p in pads:
		if not p.active:
			continue
		var d := Vector2(p.pos.x - from.x, p.pos.z - from.z).length()
		if prefer_big and p.big:
			d *= 0.45
		if d < best_d:
			best_d = d
			best = p.pos
	return best


# ------------------------------------------------------------------ player input
func _read_player() -> void:
	var c := player
	if c == null:
		return
	if _test:
		_test_brain.think(get_physics_process_delta_time())
		return
	if state == S.ENDED or paused:
		c.clear_input()
		return
	var sx := 0.0
	var sy := 0.0
	var jump := false
	var boost := false
	var drift := false
	if hud.touch:
		var t := hud.touch
		sx = t.stick.x
		sy = t.stick.y
		jump = t.jump
		boost = t.boost
		drift = t.drift
	var P := Input.is_physical_key_pressed
	sx += float(P.call(KEY_D) or P.call(KEY_RIGHT)) - float(P.call(KEY_A) or P.call(KEY_LEFT))
	sy += float(P.call(KEY_W) or P.call(KEY_UP)) - float(P.call(KEY_S) or P.call(KEY_DOWN))
	jump = jump or P.call(KEY_SPACE)
	boost = boost or P.call(KEY_SHIFT) or P.call(KEY_E)
	drift = drift or P.call(KEY_CTRL) or P.call(KEY_Q) or P.call(KEY_ALT)
	var jx := Input.get_joy_axis(0, JOY_AXIS_LEFT_X)
	var jy := -Input.get_joy_axis(0, JOY_AXIS_LEFT_Y)
	if absf(jx) > 0.18:
		sx += jx
	if absf(jy) > 0.18:
		sy += jy
	var rt := Input.get_joy_axis(0, JOY_AXIS_TRIGGER_RIGHT)
	var lt := Input.get_joy_axis(0, JOY_AXIS_TRIGGER_LEFT)
	if rt > 0.1 or lt > 0.1:
		sy += rt - lt
	jump = jump or Input.is_joy_button_pressed(0, JOY_BUTTON_A)
	boost = boost or Input.is_joy_button_pressed(0, JOY_BUTTON_B) or Input.is_joy_button_pressed(0, JOY_BUTTON_X)
	drift = drift or Input.is_joy_button_pressed(0, JOY_BUTTON_LEFT_SHOULDER) or Input.is_joy_button_pressed(0, JOY_BUTTON_RIGHT_SHOULDER)
	sx = clampf(sx, -1.0, 1.0)
	sy = clampf(sy, -1.0, 1.0)
	c.in_steer = sx
	c.in_pitch = sy
	if G.touch and G.auto_throttle and hud.touch:
		c.in_throttle = -1.0 if sy < -0.45 else 1.0
	else:
		c.in_throttle = sy
	c.in_jump = jump
	c.in_boost = boost
	c.in_drift = drift


# ------------------------------------------------------------------ camera
func _process(delta: float) -> void:
	if player == null or cam == null:
		return
	_update_camera(delta)


## slerp that survives (nearly) equal / opposite vectors
func _sl(a: Vector3, b: Vector3, t: float) -> Vector3:
	if a.distance_squared_to(b) < 0.00004 or a.dot(b) < -0.9995:
		return b.normalized()
	return a.slerp(b, t).normalized()


func _update_camera(dt: float) -> void:
	var cp := player.global_position
	var bp := ball.global_position
	var fwd := -player.global_transform.basis.z
	var tgt_up: Vector3 = player.ground_n if player.grounded else Vector3.UP
	_cam_up = _sl(_cam_up, tgt_up, 1.0 - exp(-4.0 * dt))
	var want: Vector3
	var use_ball := ball_cam and state != S.ENDED
	if state == S.GOAL:
		use_ball = true
	if use_ball:
		want = bp - cp
	else:
		var vflat := player.linear_velocity
		vflat.y = 0.0
		want = fwd
		if vflat.length() > 7.0 and vflat.dot(fwd) > 0.0:
			want = vflat
	want = want - _cam_up * want.dot(_cam_up)
	if want.length() < 0.5:
		want = fwd - _cam_up * fwd.dot(_cam_up)
	want = want.normalized()
	_cam_dir = _sl(_cam_dir, want, 1.0 - exp(-7.0 * dt))
	var dist := 9.8
	var height := 3.5
	var pos := cp - _cam_dir * dist + _cam_up * height
	pos.x = clampf(pos.x, -G.HW + 1.2, G.HW - 1.2)
	pos.z = clampf(pos.z, -G.HL + 1.2, G.HL - 1.2)
	pos.y = clampf(pos.y, 1.4, G.CEIL - 2.0)
	cam.global_position = cam.global_position.lerp(pos, 1.0 - exp(-13.0 * dt))
	var focus: Vector3
	if use_ball:
		focus = cp.lerp(bp, 0.78) + Vector3(0, 0.6, 0)
		if (bp - cp).length() < 7.0:
			focus = bp
	else:
		focus = cp + _cam_dir * 9.0 + _cam_up * 1.6
	var up_v := Vector3.UP.lerp(_cam_up, 0.5).normalized()
	var dirv := focus - cam.global_position
	if dirv.length() > 0.1 and absf(dirv.normalized().dot(up_v)) < 0.98:
		cam.look_at(focus, up_v)
	var target_fov := 78.0 + 14.0 * clampf(player.speed / (player.spec.max_speed * 1.36), 0.0, 1.0)
	cam.fov = lerpf(cam.fov, target_fov, 1.0 - exp(-3.0 * dt))


# ------------------------------------------------------------------ automated test (--test)
func _test_tick(dt: float) -> void:
	_test_t += dt
	_test_log_t += dt
	if _test_log_t >= 1.0:
		_test_log_t = 0.0
		var bp := ball.global_position
		print("t=%5.1f st=%d score=%d-%d ball=(%.1f,%.1f,%.1f) bv=%.1f | p=(%.1f,%.1f,%.1f) v=%.1f boost=%d gr=%s fps=%d" % [
			_test_t, state, score[0], score[1], bp.x, bp.y, bp.z, ball.linear_velocity.length(),
			player.global_position.x, player.global_position.y, player.global_position.z, player.speed,
			int(player.boost), str(player.grounded), int(Engine.get_frames_per_second())])
	while _shots.size() > 0 and _test_t >= _shots[0]:
		var t: float = _shots.pop_front()
		var img := get_viewport().get_texture().get_image()
		var path := "%s_%d.png" % [String(G.test_args.get("shot", "/tmp/shot")), int(t)]
		img.save_png(path)
		print("saved ", path)
	if _test_t >= float(G.test_args.get("secs", "20")):
		get_tree().quit()


# ------------------------------------------------------------------ online
var _snap: Array = []

func _send_snap() -> void:
	var mask := 0
	for i in pads.size():
		if pads[i].active:
			mask |= 1 << i
	var list := []
	for c in cars:
		list.append([c.global_transform, c.linear_velocity, c.boost, c.boosting, c.grounded, c.forward_speed, c.in_steer])
	Net.send_snap([state, state_t, score[0], score[1], time_left, overtime, overtime_t, mask, ball.global_transform, ball.linear_velocity, list])


func net_apply(d: Array) -> void:
	var old: int = state
	_snap = d
	state = d[0]
	time_left = d[4]
	overtime = d[5]
	overtime_t = d[6]
	for t in 2:
		if d[2 + t] > score[t]:
			score[t] = d[2 + t]
			_goal_cam_t = 0.0
			hud.show_msg("GOAL!", G.TEAM_COLORS[t], 150, 2.2)
			G.sfx("goal", -2.0)
			_confetti(t)
	hud.set_score(score[0], score[1])
	hud.set_time(overtime_t if overtime else time_left, overtime)
	if state == S.COUNTDOWN:
		var n := int(ceil(COUNT_TIME - float(d[1])))
		if old != S.COUNTDOWN:
			_count_last = 4
		if n != _count_last and n > 0:
			_count_last = n
			hud.show_msg(str(n), Color.WHITE, 150, 0.55)
			G.sfx("beep", -4.0)
	elif state == S.PLAYING and old == S.COUNTDOWN:
		hud.show_msg("GO!", Color(0.4, 1.0, 0.5), 130, 0.5)
		G.sfx("go", -3.0)
	elif state == S.ENDED and old != S.ENDED:
		_end_match()
	for i in pads.size():
		var on := (int(d[7]) & (1 << i)) != 0
		pads[i].active = on
		pads[i].glow.visible = on
		if pads[i].beam:
			pads[i].beam.visible = on
	_age = 0.0
	_fresh = true
	for i in cars.size():
		var c := cars[i]
		var a: Array = d[10][i]
		if c == player and a[2] > c.boost + 5.0 and state == S.PLAYING:
			G.sfx("pad", -6.0)
		c.boost = a[2]
		c.active = state == S.PLAYING or state == S.GOAL
		if c != player:  # my own car is predicted locally
			c.boosting = a[3]
			c.grounded = a[4]
			c.forward_speed = a[5]
			c.speed = a[1].length()
			c.ground_n = a[0].basis.y
			c.in_steer = a[6]


var _age := 0.0
var _fresh := false
var _hist: Array = []

func _guest_step(dt: float) -> void:
	_read_player()
	var p := player
	Net.send_input([p.in_steer, p.in_pitch, p.in_throttle, p.in_jump, p.in_boost, p.in_drift])
	if _snap.is_empty():
		return
	_age += dt
	var now := Time.get_ticks_msec() * 0.001
	var k := 1.0 - exp(-18.0 * dt)
	var lead := minf(Net.rtt * 0.5 + _age, 0.25)
	var live := state == S.PLAYING or state == S.GOAL
	for i in cars.size():
		var c := cars[i]
		if c == p:
			continue
		var a: Array = _snap[10][i]
		var t: Transform3D = a[0]
		if live:
			t.origin += a[1] * lead
		c.global_transform = t if c.global_position.distance_to(t.origin) > 12.0 else c.global_transform.interpolate_with(t, k)
	var mine: Array = _snap[10][Net.my_index]
	var bt: Transform3D = _snap[8]
	var bv: Vector3 = _snap[9]
	if not live:
		p._reset_xf = mine[0]
		p._do_reset = true
		ball.global_position = ball.global_position.lerp(bt.origin, k)
		ball.linear_velocity = Vector3.ZERO
		_hist.clear()
		return
	_hist.append([now, p.global_position, p.global_basis.get_rotation_quaternion()])
	while _hist.size() > 2 and now - float(_hist[0][0]) > 1.6:
		_hist.pop_front()
	if not _fresh:
		return
	_fresh = false
	# compare the host's answer with where I was one round trip ago
	var past: float = now - Net.rtt
	var h: Array = _hist[0]
	for e in _hist:
		if e[0] > past:
			break
		h = e
	var err: Vector3 = mine[0].origin - h[1]
	var fix := err * (1.0 if err.length() > 9.0 else 0.12)
	var q: Quaternion = mine[0].basis.get_rotation_quaternion() * h[2].inverse()
	p.net_fix = fix
	p.net_rot = Quaternion.IDENTITY.slerp(q.normalized(), 0.1)
	if err.length() > 2.5:
		p.linear_velocity = p.linear_velocity.lerp(mine[1], 0.2)
	for e in _hist:
		e[1] += fix
		e[2] = p.net_rot * e[2]
	# ball: simulated locally, gently pulled to the host
	var ahead := minf(Net.rtt, 0.25)
	var want := bt.origin + bv * ahead
	if bt.origin.y > G.BALL_R + 0.3:
		want.y = maxf(G.BALL_R, want.y - 12.0 * ahead * ahead)
	var off := want - ball.global_position
	if off.length() > 8.0:
		ball.global_position = want
		ball.linear_velocity = bv
	else:
		ball.global_position += off * 0.15
		ball.linear_velocity = ball.linear_velocity.lerp(bv, 0.3)
