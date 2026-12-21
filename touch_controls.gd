class_name TouchControls
extends Control
## Multi-touch on-screen controls: floating stick on the left, JUMP / BOOST / DRIFT / CAM buttons on the right.

signal cam_toggled

var hud   # HUD (for boost value)
var stick := Vector2.ZERO           # -1..1  (x: steer, y: +1 = forward)
var jump := false
var boost := false
var drift := false

var _stick_id := -1
var _stick_origin := Vector2.ZERO
var _stick_pos := Vector2.ZERO
var _btn_id := {"jump": -1, "boost": -1, "drift": -1, "cam": -1}
var _cam_on := true

const STICK_R := 95.0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cam_on = G.ball_cam


func _buttons() -> Dictionary:
	var w := size.x
	var h := size.y
	return {
		"boost": [Vector2(w - 125.0, h - 130.0), 80.0],
		"jump": [Vector2(w - 305.0, h - 95.0), 64.0],
		"drift": [Vector2(w - 95.0, h - 300.0), 50.0],
		"cam": [Vector2(w - 280.0, h - 235.0), 36.0],
	}


func _input(ev: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if ev is InputEventScreenTouch:
		var p: Vector2 = ev.position
		if ev.pressed:
			if p.x < size.x * 0.45 and p.y > 90.0 and _stick_id == -1:
				_stick_id = ev.index
				_stick_origin = p
				_stick_pos = p
				stick = Vector2.ZERO
				return
			var bt := _buttons()
			for k in bt:
				var c: Vector2 = bt[k][0]
				var r: float = bt[k][1]
				if p.distance_to(c) <= r * 1.25 and _btn_id[k] == -1:
					_btn_id[k] = ev.index
					_set_btn(k, true)
					return
		else:
			if ev.index == _stick_id:
				_stick_id = -1
				stick = Vector2.ZERO
			for k in _btn_id:
				if _btn_id[k] == ev.index:
					_btn_id[k] = -1
					_set_btn(k, false)
		queue_redraw()
	elif ev is InputEventScreenDrag:
		if ev.index == _stick_id:
			_stick_pos = ev.position
			var d := _stick_pos - _stick_origin
			if d.length() > STICK_R:
				_stick_origin = _stick_pos - d.normalized() * STICK_R
				d = d.normalized() * STICK_R
			stick = Vector2(d.x / STICK_R, -d.y / STICK_R)
			if stick.length() < 0.12:
				stick = Vector2.ZERO
			queue_redraw()


func _set_btn(k: String, down: bool) -> void:
	match k:
		"jump":
			jump = down
		"boost":
			boost = down
		"drift":
			drift = down
		"cam":
			if down:
				_cam_on = not _cam_on
				cam_toggled.emit()
	queue_redraw()


func reset() -> void:
	_stick_id = -1
	stick = Vector2.ZERO
	jump = false
	boost = false
	drift = false
	for k in _btn_id:
		_btn_id[k] = -1
	queue_redraw()


func _process(_d: float) -> void:
	queue_redraw()


func _draw() -> void:
	var font := ThemeDB.fallback_font
	# stick
	if _stick_id != -1:
		draw_circle(_stick_origin, STICK_R, Color(1, 1, 1, 0.10))
		draw_arc(_stick_origin, STICK_R, 0.0, TAU, 48, Color(1, 1, 1, 0.45), 3.0, true)
		draw_circle(_stick_pos, 38.0, Color(1, 1, 1, 0.35))
		draw_arc(_stick_pos, 38.0, 0.0, TAU, 32, Color(1, 1, 1, 0.8), 3.0, true)
	else:
		var hint := Vector2(150.0, size.y - 150.0)
		draw_arc(hint, STICK_R * 0.7, 0.0, TAU, 40, Color(1, 1, 1, 0.16), 3.0, true)
		draw_circle(hint, 30.0, Color(1, 1, 1, 0.09))
	var bt := _buttons()
	var bval := 0.0
	if hud and hud.game and hud.game.player:
		bval = hud.game.player.boost
	for k in bt:
		var c: Vector2 = bt[k][0]
		var r: float = bt[k][1]
		var down: bool = _btn_id[k] != -1
		var col := Color(1, 1, 1)
		var label := ""
		match k:
			"boost":
				col = Color(1.0, 0.55, 0.1)
				label = "BOOST"
			"jump":
				col = Color(0.3, 0.75, 1.0)
				label = "JUMP"
			"drift":
				col = Color(0.9, 0.9, 0.9)
				label = "SLIDE"
			"cam":
				col = Color(0.6, 1.0, 0.6) if _cam_on else Color(0.7, 0.7, 0.7)
				label = "BALL" if _cam_on else "FREE"
		draw_circle(c, r, Color(col.r * 0.25, col.g * 0.25, col.b * 0.25, 0.62 if down else 0.38))
		draw_arc(c, r, 0.0, TAU, 48, Color(col.r, col.g, col.b, 0.95 if down else 0.6), 4.0, true)
		if k == "boost":
			var a := clampf(bval / 100.0, 0.0, 1.0)
			draw_arc(c, r + 8.0, -PI / 2.0, -PI / 2.0 + TAU * a, 48, Color(1.0, 0.75, 0.2, 0.95), 6.0, true)
		var fs := 22 if r > 45.0 else 15
		var ts := font.get_string_size(label, HORIZONTAL_ALIGNMENT_CENTER, -1, fs)
		draw_string(font, c + Vector2(-ts.x / 2.0, fs * 0.35), label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
				Color(1, 1, 1, 0.95))
