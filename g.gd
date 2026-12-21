extends Node
## Global data, settings and small helpers (autoload "G").

const HW := 40.0          # arena half width (x)
const HL := 55.0          # arena half length (z)
const CEIL := 24.0
const GOAL_HW := 11.0
const GOAL_H := 8.0
const GOAL_D := 7.5
const BALL_R := 1.8
const FLOOR_HW := 33.0    # flat part of the floor
const FLOOR_HL := 48.0

const TEAM_COLORS := [Color(0.12, 0.47, 1.0), Color(1.0, 0.47, 0.08)]
const TEAM_NAMES := ["BLUE", "ORANGE"]

# fy / ry : front / rear axle (distance from centre), wx: half track, r: wheel radius,
# hl / hw / ht / ct : half length, half width, hull top, cabin top (collision hull)
const CARS := [
	{
		"id": "striker", "name": "STRIKER", "model": "res://car_striker.glb",
		"fy": 1.25, "ry": 1.22, "wx": 0.96, "r": 0.41, "hl": 1.9, "hw": 0.98, "ht": 0.55, "ct": 0.86,
		"max_speed": 27.0, "accel": 1.0, "steer": 1.0, "mass": 180.0, "power": 1.0,
		"s_speed": 0.62, "s_power": 0.6, "s_handling": 0.65,
	},
	{
		"id": "volt", "name": "VOLT", "model": "res://car_volt.glb",
		"fy": 1.38, "ry": 1.30, "wx": 0.93, "r": 0.40, "hl": 2.0, "hw": 0.95, "ht": 0.50, "ct": 0.78,
		"max_speed": 29.0, "accel": 0.95, "steer": 0.9, "mass": 165.0, "power": 0.9,
		"s_speed": 0.85, "s_power": 0.45, "s_handling": 0.5,
	},
	{
		"id": "titan", "name": "TITAN", "model": "res://car_titan.glb",
		"fy": 1.18, "ry": 1.12, "wx": 1.06, "r": 0.46, "hl": 1.8, "hw": 1.05, "ht": 0.75, "ct": 1.06,
		"max_speed": 25.5, "accel": 1.05, "steer": 1.05, "mass": 240.0, "power": 1.28,
		"s_speed": 0.45, "s_power": 0.9, "s_handling": 0.8,
	},
]

# --- settings (saved) ---
var car_id := 0
var difficulty := 1       # 0 easy, 1 medium, 2 pro
var minutes := 3
var team_size := 1
var sound := true
var music := true
var auto_throttle := false
var ball_cam := true
var quality := 1          # 0 low, 1 high

# --- runtime ---
var touch := false
var test_mode := false
var test_args := {}
var _tex_cache := {}
var _snd_cache := {}
var _music_player: AudioStreamPlayer

const SAVE_PATH := "user://settings.cfg"


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	touch = OS.has_feature("mobile") or DisplayServer.is_touchscreen_available()
	quality = 0 if OS.has_feature("mobile") else 1
	load_settings()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			test_args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	if test_args.has("touch"):
		touch = true


func load_settings() -> void:
	var cf := ConfigFile.new()
	if cf.load(SAVE_PATH) != OK:
		return
	car_id = clampi(int(cf.get_value("game", "car", car_id)), 0, CARS.size() - 1)
	difficulty = clampi(int(cf.get_value("game", "difficulty", difficulty)), 0, 2)
	minutes = int(cf.get_value("game", "minutes", minutes))
	team_size = clampi(int(cf.get_value("game", "team_size", team_size)), 1, 4)
	sound = bool(cf.get_value("opt", "sound", sound))
	music = bool(cf.get_value("opt", "music", music))
	auto_throttle = bool(cf.get_value("opt", "auto_gas", auto_throttle))
	ball_cam = bool(cf.get_value("opt", "ball_cam", ball_cam))
	quality = clampi(int(cf.get_value("opt", "gfx", quality)), 0, 1)


func save_settings() -> void:
	var cf := ConfigFile.new()
	cf.set_value("game", "car", car_id)
	cf.set_value("game", "difficulty", difficulty)
	cf.set_value("game", "minutes", minutes)
	cf.set_value("game", "team_size", team_size)
	cf.set_value("opt", "sound", sound)
	cf.set_value("opt", "music", music)
	cf.set_value("opt", "auto_gas", auto_throttle)
	cf.set_value("opt", "ball_cam", ball_cam)
	cf.set_value("opt", "gfx", quality)
	cf.save(SAVE_PATH)


# ---------------------------------------------------------------- resources
func tex_exists(n: String) -> bool:
	return ResourceLoader.exists("res://%s.png" % n)


func tex(n: String) -> Texture2D:
	if not _tex_cache.has(n):
		_tex_cache[n] = load("res://%s.png" % n)
	return _tex_cache[n]


func snd(n: String, looped := false) -> AudioStream:
	var key := n + ("#loop" if looped else "")
	if not _snd_cache.has(key):
		var s: AudioStreamWAV = load("res://%s.wav" % n)
		if looped:
			s = s.duplicate()
			s.loop_mode = AudioStreamWAV.LOOP_FORWARD
			s.loop_begin = 0
			s.loop_end = int(s.get_length() * s.mix_rate)
		_snd_cache[key] = s
	return _snd_cache[key]


## One-shot UI / world sound (non positional).
func sfx(n: String, vol_db := 0.0, pitch := 1.0) -> void:
	if not sound:
		return
	var p := AudioStreamPlayer.new()
	p.stream = snd(n)
	p.volume_db = vol_db
	p.pitch_scale = pitch
	p.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(p)
	p.finished.connect(p.queue_free)
	p.play()


func play_music(on: bool, track := "menu") -> void:
	if _music_player == null:
		_music_player = AudioStreamPlayer.new()
		_music_player.process_mode = Node.PROCESS_MODE_ALWAYS
		_music_player.volume_db = -9.0
		add_child(_music_player)
	if not (on and music):
		_music_player.stop()
		return
	var st: AudioStreamMP3 = load("res://music_%s.mp3" % track)
	st.loop = track != "end"
	if _music_player.stream != st or not _music_player.playing:
		_music_player.stream = st
		_music_player.play()


func ogg(n: String) -> AudioStream:
	var s: AudioStreamOggVorbis = load("res://%s.ogg" % n)
	s.loop = true
	return s


# ---------------------------------------------------------------- UI helpers
func style_box(col: Color, radius := 12, border := Color(0, 0, 0, 0), bw := 0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = col
	s.set_corner_radius_all(radius)
	s.border_color = border
	s.set_border_width_all(bw)
	s.content_margin_left = 16
	s.content_margin_right = 16
	s.content_margin_top = 8
	s.content_margin_bottom = 8
	return s


func make_button(text: String, col: Color, font := 28, toggle := false) -> Button:
	var b := Button.new()
	b.text = text
	b.toggle_mode = toggle
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", font)
	b.add_theme_color_override("font_color", Color.WHITE)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_pressed_color", Color.WHITE)
	b.add_theme_stylebox_override("normal", style_box(col.darkened(0.15), 14, col.lightened(0.15), 2))
	b.add_theme_stylebox_override("hover", style_box(col.lightened(0.08), 14, col.lightened(0.3), 2))
	b.add_theme_stylebox_override("pressed", style_box(col.lightened(0.18), 14, Color.WHITE, 3))
	b.add_theme_stylebox_override("hover_pressed", style_box(col.lightened(0.18), 14, Color.WHITE, 3))
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	b.pressed.connect(func(): sfx("click", -6.0))
	return b


func make_label(text: String, size := 28, col := Color.WHITE, outline := 0) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	if outline > 0:
		l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
		l.add_theme_constant_override("outline_size", outline)
	return l
