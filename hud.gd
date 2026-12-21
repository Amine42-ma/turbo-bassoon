class_name HUD
extends Control
## In-game overlay: score, clock, boost gauge, big messages, pause + result panels, touch controls.

signal resume_pressed
signal restart_pressed
signal menu_pressed
signal pause_pressed

var game                      # GameMatch
var touch: TouchControls
var _score: Array[Label] = []
var _time: Label
var _msg: Label
var _sub: Label
var _speed: Label
var _gauge: Control
var _pause_panel: Control
var _end_panel: Control
var _end_title: Label
var _end_score: Label
var _msg_tween: Tween


class BoostGauge:
	extends Control
	var hud

	func _draw() -> void:
		var c := size / 2.0
		var r := minf(size.x, size.y) / 2.0 - 8.0
		var v := 0.0
		if hud and hud.game and hud.game.player:
			v = clampf(hud.game.player.boost / 100.0, 0.0, 1.0)
		draw_circle(c, r + 6.0, Color(0, 0, 0, 0.45))
		draw_arc(c, r, 0.0, TAU, 64, Color(1, 1, 1, 0.18), 10.0, true)
		if v > 0.0:
			var col := Color(1.0, 0.6, 0.12).lerp(Color(1.0, 0.25, 0.1), 1.0 - v)
			draw_arc(c, r, -PI / 2.0, -PI / 2.0 + TAU * v, 64, col, 10.0, true)
		var f := ThemeDB.fallback_font
		var t := str(int(v * 100.0))
		var fs := 46
		var ts := f.get_string_size(t, HORIZONTAL_ALIGNMENT_CENTER, -1, fs)
		draw_string(f, c + Vector2(-ts.x / 2.0, fs * 0.34), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
		var s2 := "BOOST"
		var t2 := f.get_string_size(s2, HORIZONTAL_ALIGNMENT_CENTER, -1, 16)
		draw_string(f, c + Vector2(-t2.x / 2.0, 36.0), s2, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(1, 1, 1, 0.7))


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_top()
	_build_messages()
	if G.touch:
		touch = TouchControls.new()
		touch.hud = self
		add_child(touch)
	else:
		_gauge = BoostGauge.new()
		(_gauge as BoostGauge).hud = self
		_gauge.custom_minimum_size = Vector2(150, 150)
		_gauge.anchor_left = 1.0
		_gauge.anchor_right = 1.0
		_gauge.anchor_top = 1.0
		_gauge.anchor_bottom = 1.0
		_gauge.offset_left = -180.0
		_gauge.offset_right = -30.0
		_gauge.offset_top = -190.0
		_gauge.offset_bottom = -40.0
		_gauge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_gauge)
	_speed = G.make_label("0", 34, Color.WHITE, 8)
	_speed.anchor_left = 1.0
	_speed.anchor_right = 1.0
	_speed.anchor_top = 1.0
	_speed.anchor_bottom = 1.0
	_speed.offset_left = -190.0
	_speed.offset_right = -30.0
	_speed.offset_top = -(280.0 if G.touch else 235.0)
	_speed.offset_bottom = -(240.0 if G.touch else 195.0)
	_speed.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_speed.visible = not G.touch
	add_child(_speed)

	var pb := G.make_button("II", Color(0.2, 0.25, 0.35), 26)
	pb.anchor_left = 1.0
	pb.anchor_right = 1.0
	pb.offset_left = -84.0
	pb.offset_right = -20.0
	pb.offset_top = 16.0
	pb.offset_bottom = 74.0
	pb.pressed.connect(func(): pause_pressed.emit())
	add_child(pb)
	_build_pause()
	_build_end()


func _pill(col: Color, w: float) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := G.style_box(col.darkened(0.5) * Color(1, 1, 1, 0.88), 14, col, 3)
	sb.content_margin_left = 20
	sb.content_margin_right = 20
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	p.add_theme_stylebox_override("panel", sb)
	p.custom_minimum_size = Vector2(w, 0)
	return p


func _build_top() -> void:
	var hb := HBoxContainer.new()
	hb.anchor_left = 0.5
	hb.anchor_right = 0.5
	hb.offset_top = 14.0
	hb.grow_horizontal = Control.GROW_DIRECTION_BOTH
	hb.add_theme_constant_override("separation", 10)
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(hb)
	var teams := [0, 1]
	for i in teams:
		if i == 1:
			_time = G.make_label("3:00", 44, Color.WHITE, 8)
			_time.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			var tp := _pill(Color(0.6, 0.65, 0.8), 150.0)
			tp.add_child(_time)
			hb.add_child(tp)
		var p := _pill(G.TEAM_COLORS[i], 96.0)
		var l := G.make_label("0", 52, Color.WHITE, 8)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		p.add_child(l)
		hb.add_child(p)
		_score.append(l)


func _build_messages() -> void:
	_msg = G.make_label("", 120, Color.WHITE, 16)
	_msg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_msg.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_msg.custom_minimum_size = Vector2(1000, 170)
	_msg.anchor_left = 0.5
	_msg.anchor_right = 0.5
	_msg.anchor_top = 0.38
	_msg.anchor_bottom = 0.38
	_msg.offset_left = -500.0
	_msg.offset_right = 500.0
	_msg.offset_top = -85.0
	_msg.offset_bottom = 85.0
	_msg.pivot_offset = Vector2(500, 85)
	_msg.modulate.a = 0.0
	_msg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_msg)
	_sub = G.make_label("", 38, Color.WHITE, 8)
	_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sub.anchor_left = 0.5
	_sub.anchor_right = 0.5
	_sub.anchor_top = 0.38
	_sub.anchor_bottom = 0.38
	_sub.offset_left = -400.0
	_sub.offset_right = 400.0
	_sub.offset_top = 80.0
	_sub.offset_bottom = 130.0
	_sub.modulate.a = 0.0
	_sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_sub)


func _panel(title: String, color: Color) -> Control:
	var root := ColorRect.new()
	root.color = Color(0, 0, 0, 0.62)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.process_mode = Node.PROCESS_MODE_ALWAYS
	root.visible = false
	var box := VBoxContainer.new()
	box.anchor_left = 0.5
	box.anchor_right = 0.5
	box.anchor_top = 0.5
	box.anchor_bottom = 0.5
	box.offset_left = -230.0
	box.offset_right = 230.0
	box.offset_top = -190.0
	box.offset_bottom = 190.0
	box.add_theme_constant_override("separation", 18)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	root.add_child(box)
	var t := G.make_label(title, 64, color, 10)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	t.name = "Title"
	box.add_child(t)
	root.set_meta("box", box)
	return root


func _build_pause() -> void:
	_pause_panel = _panel("PAUSED", Color.WHITE)
	var box: VBoxContainer = _pause_panel.get_meta("box")
	var b1 := G.make_button("RESUME", Color(0.15, 0.6, 0.3), 34)
	var b2 := G.make_button("RESTART", Color(0.2, 0.4, 0.8), 34)
	var b3 := G.make_button("MAIN MENU", Color(0.7, 0.25, 0.2), 34)
	for b in [b1, b2, b3]:
		b.custom_minimum_size = Vector2(0, 70)
		box.add_child(b)
	b1.pressed.connect(func(): resume_pressed.emit())
	b2.pressed.connect(func(): restart_pressed.emit())
	b3.pressed.connect(func(): menu_pressed.emit())
	add_child(_pause_panel)


func _build_end() -> void:
	_end_panel = _panel("VICTORY", Color.WHITE)
	var box: VBoxContainer = _end_panel.get_meta("box")
	_end_title = box.get_node("Title")
	_end_score = G.make_label("0 - 0", 80, Color.WHITE, 10)
	_end_score.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_end_score)
	var b2 := G.make_button("REMATCH", Color(0.2, 0.55, 0.9), 34)
	var b3 := G.make_button("MAIN MENU", Color(0.7, 0.25, 0.2), 34)
	for b in [b2, b3]:
		b.custom_minimum_size = Vector2(0, 70)
		box.add_child(b)
	b2.pressed.connect(func(): restart_pressed.emit())
	b3.pressed.connect(func(): menu_pressed.emit())
	add_child(_end_panel)


# ------------------------------------------------------------------ API
func set_score(b: int, o: int) -> void:
	_score[0].text = str(b)
	_score[1].text = str(o)


func set_time(sec: float, overtime: bool) -> void:
	var s := int(ceil(sec)) if not overtime else int(sec)
	_time.text = ("+" if overtime else "") + "%d:%02d" % [s / 60, s % 60]
	_time.add_theme_color_override("font_color", Color(1, 0.4, 0.3) if (not overtime and sec <= 10.0) else Color.WHITE)


func show_msg(text: String, col := Color.WHITE, size := 120, hold := 1.0, sub := "", sub_col := Color.WHITE) -> void:
	if _msg_tween:
		_msg_tween.kill()
	_msg.text = text
	_msg.add_theme_font_size_override("font_size", size)
	_msg.add_theme_color_override("font_color", col)
	_msg.scale = Vector2.ONE * 1.6
	_msg.modulate.a = 0.0
	_sub.text = sub
	_sub.add_theme_color_override("font_color", sub_col)
	_sub.modulate.a = 0.0
	_msg_tween = create_tween().set_parallel(true)
	_msg_tween.tween_property(_msg, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_msg_tween.tween_property(_msg, "modulate:a", 1.0, 0.12)
	_msg_tween.tween_property(_sub, "modulate:a", 1.0 if sub != "" else 0.0, 0.2)
	_msg_tween.chain().tween_interval(hold)
	_msg_tween.chain().tween_property(_msg, "modulate:a", 0.0, 0.25)
	_msg_tween.parallel().tween_property(_sub, "modulate:a", 0.0, 0.25)


func hide_msg() -> void:
	if _msg_tween:
		_msg_tween.kill()
	_msg.modulate.a = 0.0
	_sub.modulate.a = 0.0


func show_pause(on: bool) -> void:
	_pause_panel.visible = on


func show_result(title: String, col: Color, b: int, o: int) -> void:
	_end_title.text = title
	_end_title.add_theme_color_override("font_color", col)
	_end_score.text = "%d  -  %d" % [b, o]
	_end_panel.visible = true


func _process(_d: float) -> void:
	if _gauge:
		_gauge.queue_redraw()
	if _speed and game and game.player:
		_speed.text = "%d KPH" % int(game.player.speed * 3.6)
