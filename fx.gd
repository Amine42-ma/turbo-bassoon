extends Node
## Explosions, crashes, goal replay, end music, extra arena decor.
var g
var buf := []
var clip := []
var on := false
var t := 0.0
var last := -1
var cool := 0.0
var vel := {}
var dead := {}
var hit_q: Array = []
var was_boost := {}
var shake := 0.0
var lines: Control

func _ready() -> void:
	g = get_parent()
	var cl := CanvasLayer.new()
	cl.layer = 0
	add_child(cl)
	lines = Control.new()
	lines.set_anchors_preset(Control.PRESET_FULL_RECT)
	lines.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lines.draw.connect(_draw_lines)
	cl.add_child(lines)
	process_priority = 10
	process_physics_priority = 10
	for c in g.cars:
		c.body_entered.connect(_hit.bind(c))
	var ring := TorusMesh.new()
	ring.inner_radius = 9.0
	ring.outer_radius = 9.35
	_deco(ring, Vector3(0, 0.03, 0), Color(0.3, 0.9, 1.0), 2.5)
	for sz in [-1.0, 1.0]:
		var col: Color = G.TEAM_COLORS[0 if sz > 0 else 1]
		for sx in [-1.0, 1.0]:
			var p := CylinderMesh.new()
			p.top_radius = 0.3
			p.bottom_radius = 0.45
			p.height = G.GOAL_H + 2.0
			_deco(p, Vector3(sx * (G.GOAL_HW + 0.7), p.height * 0.5, sz * G.HL), col, 3.0)
			var mast := BoxMesh.new()
			mast.size = Vector3(0.8, 30, 0.8)
			_deco(mast, Vector3(sx * (G.HW + 7), 15, sz * (G.HL + 7)), Color(0.12, 0.13, 0.17), 0.0)
			var lamp := BoxMesh.new()
			lamp.size = Vector3(6, 3, 1)
			_deco(lamp, Vector3(sx * (G.HW + 7), 31, sz * (G.HL + 7)), Color(1, 0.97, 0.88), 5.0).rotation.y = atan2(sx, sz)

func _deco(mesh: PrimitiveMesh, pos: Vector3, col: Color, glow: float) -> MeshInstance3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.metallic = 0.6
	m.roughness = 0.35
	m.emission_enabled = glow > 0.0
	m.emission = col
	m.emission_energy_multiplier = glow
	mesh.material = m
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	g.add_child(mi)
	return mi

func _bodies() -> Array:
	var a: Array = []
	a.append_array(g.cars)
	a.append(g.ball)
	return a

func _physics_process(dt: float) -> void:
	cool -= dt
	var s: int = g.state
	if s != last:
		_stop()
		for c in dead.keys():
			revive(c, false)
		hit_q.clear()
		if s == g.S.GOAL:
			boom(g.ball.global_position, 1.6)
			clip = buf.duplicate()
			buf.clear()
			if not Net.online and clip.size() > 30:
				on = true
				t = -1.3
		elif s == g.S.ENDED:
			G.play_music(true, "end")
			if not Net.online and clip.size() > 30:
				on = true
				t = -0.5
		last = s
	if s == g.S.PLAYING:
		for c in hit_q:
			demolish(c)
		hit_q.clear()
		for c in dead.keys():
			dead[c] -= dt
			if dead[c] <= 0.0:
				revive(c, true)
		for c in g.cars:
			var old: Vector3 = vel.get(c, Vector3.ZERO)
			var cur: Vector3 = c.linear_velocity
			if not dead.has(c) and cool <= 0.0 and old.length() - cur.length() > 10.0:
				crash(c.global_position, old.length())
			vel[c] = cur
			if c.boosting and not was_boost.get(c, false):
				ignite(c)
			was_boost[c] = c.boosting
		var frame: Array = _bodies().map(func(b): return b.global_transform)
		buf.append(frame)
		if buf.size() > 240:
			buf.pop_front()
	if not on:
		return
	var before := t
	t += dt * 0.7
	if t < 0.0:
		return
	if before < 0.0:
		G.play_music(true, "end") if s == g.S.GOAL else null
		g.hud.show_msg("REPLAY", Color.WHITE, 48, 1.5)
	var i := int(t * 60.0)
	if i >= clip.size():
		if s == g.S.ENDED:
			t = 0.0
			i = 0
		else:
			_stop()
			return
	var all := _bodies()
	for n in all.size():
		all[n].freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		all[n].freeze = true
		all[n].global_transform = clip[i][n]

func _stop() -> void:
	if not on:
		return
	on = false
	for b in _bodies():
		b.freeze = false
	if g.state == g.S.GOAL:
		G.play_music(true, "game")

func _process(dt: float) -> void:
	shake = move_toward(shake, 0.0, dt * 1.6)
	var k: float = shake + (0.04 if g.player.boosting else 0.0)
	g.cam.h_offset = randf_range(-k, k)
	g.cam.v_offset = randf_range(-k, k)
	lines.queue_redraw()
	if on and t >= 0.0:
		var b: Vector3 = g.ball.global_position
		var side := -1.0 if b.x > 0.0 else 1.0
		g.cam.global_position = b + Vector3(side * 13.0, 5.0, sin(t) * 8.0)
		g.cam.look_at(b)

func _hit(other: Node, car) -> void:
	if not (other is Car) or on or g.state != g.S.PLAYING or dead.has(car) or dead.has(other):
		return
	var d: Vector3 = (other.global_position - car.global_position).normalized()
	var mine: float = vel.get(car, Vector3.ZERO).dot(d)
	var theirs: float = vel.get(other, Vector3.ZERO).dot(-d)
	var v: float = mine + theirs
	if mine < theirs or v < 5.0:
		return
	var fast: bool = mine > 22.0 or (car.boosting and mine > 14.0)
	if not Net.online and car.team != other.team and v > 10.0 and fast:
		hit_q.append(other)
	elif cool <= 0.0:
		crash((car.global_position + other.global_position) * 0.5, v)

func crash(pos: Vector3, v: float) -> void:
	cool = 0.25
	G.sfx("crash", clampf(v * 0.4 - 12.0, -8.0, 0.0), randf_range(0.85, 1.15))
	_burst(pos, 45, v * 0.6, 0.35, [Color.WHITE, Color(1, 0.55, 0.05, 0)])
	if g.cam.global_position.distance_to(pos) < 25.0:
		shake = minf(0.45, v * 0.014)

func demolish(c) -> void:
	if dead.has(c):
		return
	var p: Vector3 = c.global_position
	boom(p, 1.6)
	_debris(p, G.TEAM_COLORS[c.team])
	_shock(p, Color(1, 0.5, 0.15), 14.0)
	shake = 0.7
	dead[c] = 3.0
	c.visible = false
	c.active = false
	c.boosting = false
	c.speed = 0.0
	c.collision_layer = 0
	c.collision_mask = 0
	c.freeze = true
	g.hud.show_msg("BOOM!", Color(1, 0.6, 0.2), 80, 0.8)

func revive(c, respawn: bool) -> void:
	dead.erase(c)
	vel.erase(c)
	c.visible = true
	c.collision_layer = 2
	c.collision_mask = 1 | 2 | 4
	c.freeze = false
	c.active = g.state == g.S.PLAYING or g.state == g.S.GOAL
	if respawn:
		var pos: Vector3 = g._kick_pos(c)
		c.reset_to(pos, Vector3(0, pos.y, 0), 33.0)
		_shock(pos, G.TEAM_COLORS[c.team], 7.0)

func ignite(c) -> void:
	var back: Vector3 = c.global_transform * Vector3(0, 0.1, c.spec.hl + 0.3)
	_burst(back, 35, 11.0, 0.8, [Color(0.85, 0.95, 1), Color(0.1, 0.4, 1, 0)])
	_shock(back, Color(0.3, 0.7, 1), 4.5)
	if c == g.player:
		G.sfx("ignite", -3.0)
		shake = 0.25

func _shock(pos: Vector3, col: Color, size: float) -> void:
	var mesh := SphereMesh.new()
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.albedo_color = Color(col, 0.55)
	mesh.material = m
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.scale = Vector3.ONE * 0.3
	g.add_child(mi)
	var tw := mi.create_tween().set_parallel(true)
	tw.tween_property(mi, "scale", Vector3.ONE * size, 0.4)
	tw.tween_property(m, "albedo_color:a", 0.0, 0.4)
	tw.chain().tween_callback(mi.queue_free)

func _debris(pos: Vector3, col: Color) -> void:
	var box := BoxMesh.new()
	box.size = Vector3(0.45, 0.18, 0.6)
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.metallic = 0.6
	box.material = m
	var p := CPUParticles3D.new()
	p.mesh = box
	p.position = pos
	p.amount = 28
	p.lifetime = 1.8
	p.one_shot = true
	p.explosiveness = 1.0
	p.direction = Vector3.UP
	p.spread = 75.0
	p.initial_velocity_min = 8.0
	p.initial_velocity_max = 20.0
	p.gravity = Vector3(0, -22, 0)
	p.particle_flag_rotate_y = true
	p.angular_velocity_min = -600.0
	p.angular_velocity_max = 600.0
	g.add_child(p)
	p.emitting = true
	get_tree().create_timer(2.5).timeout.connect(p.queue_free)

func _draw_lines() -> void:
	if on or not g.player.boosting:
		return
	var size := lines.size
	for n in 38:
		var d := Vector2.from_angle(randf() * TAU)
		var a := size * 0.5 + d * size.x * randf_range(0.34, 0.5)
		lines.draw_line(a, a + d * randf_range(80, 220), Color(0.7, 0.9, 1.0, randf_range(0.15, 0.45)), randf_range(1.5, 3.5))

func boom(pos: Vector3, k: float) -> void:
	G.sfx("explosion", -2.0)
	_burst(pos, int(90 * k), 20.0 * k, 2.2 * k, [Color(1, 1, 0.8), Color(1, 0.35, 0.0, 0)])
	_burst(pos, int(40 * k), 10.0 * k, 3.5 * k, [Color(1, 0.4, 0.1, 0.5), Color(0.15, 0.1, 0.1, 0)])
	var l := OmniLight3D.new()
	l.light_color = Color(1, 0.6, 0.2)
	l.light_energy = 12.0 * k
	l.omni_range = 25.0 * k
	l.position = pos
	g.add_child(l)
	var tw := l.create_tween()
	tw.tween_property(l, "light_energy", 0.0, 0.7)
	tw.tween_callback(l.queue_free)

func _burst(pos: Vector3, n: int, v: float, size: float, cols: Array) -> void:
	var p := CPUParticles3D.new()
	p.position = pos
	p.amount = n
	p.lifetime = 1.0
	p.one_shot = true
	p.explosiveness = 0.95
	p.spread = 180.0
	p.initial_velocity_min = v * 0.3
	p.initial_velocity_max = v
	p.damping_min = 8.0
	p.damping_max = 14.0
	p.gravity = Vector3(0, -2, 0)
	var gr := Gradient.new()
	gr.colors = PackedColorArray(cols)
	gr.offsets = PackedFloat32Array([0.0, 1.0])
	p.color_ramp = gr
	var q := QuadMesh.new()
	q.size = Vector2(size, size)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.albedo_texture = G.tex("particle")
	m.vertex_color_use_as_albedo = true
	q.material = m
	p.mesh = q
	g.add_child(p)
	p.emitting = true
	get_tree().create_timer(2.0).timeout.connect(p.queue_free)
