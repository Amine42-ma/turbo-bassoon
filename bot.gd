class_name BotBrain
extends RefCounted
## Simple but decent AI: attacker / support / defender roles, boost-pad collecting, dodge shots, stuck recovery.

const LEVELS := [
	{"thr": 0.72, "steer": 1.7, "boost": 0.35, "dodge": false, "dodge_cd": 99.0, "lead": 0.3, "noise": 5.0},
	{"thr": 0.9, "steer": 2.3, "boost": 0.7, "dodge": true, "dodge_cd": 3.2, "lead": 0.7, "noise": 1.8},
	{"thr": 1.0, "steer": 3.1, "boost": 1.0, "dodge": true, "dodge_cd": 1.8, "lead": 1.0, "noise": 0.0},
]

var car: Car
var game  # GameMatch
var role := 0                       # 0 attack, 1 support, 2 defend
var level := 1
var _jump_t := 0.0                  # remaining time of the jump button press
var _dodge_wait := -1.0             # time until the second press (dodge)
var _pitch_t := 0.0
var _cd := 0.0
var _stuck_t := 0.0
var _rev_t := 0.0
var _rev_steer := 1.0
var _noise := Vector2.ZERO
var _noise_t := 0.0


func _init(p_car: Car, p_game, p_level: int) -> void:
	car = p_car
	game = p_game
	level = p_level


func think(dt: float) -> void:
	var cfg: Dictionary = LEVELS[level]
	car.in_jump = false
	car.in_boost = false
	car.in_drift = false
	car.in_pitch = 0.0
	car.in_steer = 0.0
	car.in_throttle = 0.0
	if not car.active:
		return

	var ball: Ball = game.ball
	var cp := car.global_position
	var bp := ball.global_position
	var bv := ball.linear_velocity
	var fwd := -car.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length() > 0.01 else Vector3(0, 0, -1)
	var enemy_z := -G.HL if car.team == 0 else G.HL
	var own_z := -enemy_z
	var d_ball := Vector2(bp.x - cp.x, bp.z - cp.z).length()

	_cd -= dt
	_noise_t -= dt
	if _noise_t <= 0.0:
		_noise_t = 1.0
		_noise = Vector2(randf_range(-1, 1), randf_range(-1, 1)) * cfg.noise

	# ---------------- choose a target
	var target := Vector3.ZERO
	var want_ball := false
	var to_goal := Vector3(0.0 - bp.x, 0.0, enemy_z - bp.z).normalized()
	var lead := clampf(d_ball / maxf(car.speed, 12.0), 0.0, 0.9) * float(cfg.lead)
	var pred := bp + bv * lead
	pred.y = 0.0
	match role:
		0:
			var to_ball := Vector3(pred.x - cp.x, 0.0, pred.z - cp.z)
			var aligned := to_ball.normalized().dot(to_goal) > 0.25
			if aligned or d_ball < 7.0:
				target = pred
				want_ball = true
			else:
				target = pred - to_goal * 10.0
		1:
			target = pred.lerp(Vector3(0.0, 0.0, own_z * 0.55), 0.5)
			target.x += 9.0 * (1.0 if car.slot % 2 == 0 else -1.0)
		_:
			target = Vector3(bp.x * 0.35, 0.0, own_z * 0.82)
	# need boost? go grab a pad when not attacking
	if role != 0 and car.boost < 28.0:
		target = game.nearest_pad(cp, true)
	elif role == 0 and car.boost < 12.0 and d_ball > 25.0:
		target = game.nearest_pad(cp, false)
		want_ball = false
	target.x = clampf(target.x + _noise.x, -G.FLOOR_HW + 2.0, G.FLOOR_HW - 2.0)
	target.z = clampf(target.z + _noise.y, -G.FLOOR_HL + 2.0, G.FLOOR_HL - 2.0)

	# ---------------- steering
	var to_t := Vector2(target.x - cp.x, target.z - cp.z)
	var dist_t := to_t.length()
	var f2 := Vector2(fwd.x, fwd.z)
	var ang := atan2(f2.cross(to_t), f2.dot(to_t))
	var steer := clampf(ang * float(cfg.steer), -1.0, 1.0)
	var thr := float(cfg.thr)
	if absf(ang) > 1.1 and dist_t < 30.0:
		car.in_drift = true
	if absf(ang) > 2.0 and dist_t < 9.0:
		thr = 0.5
	if dist_t < 3.0 and not want_ball:
		thr = 0.25

	# ---------------- stuck / reverse
	if _rev_t > 0.0:
		_rev_t -= dt
		car.in_throttle = -1.0
		car.in_steer = _rev_steer
		return
	if car.grounded and car.speed < 2.0 and car.active:
		_stuck_t += dt
		if _stuck_t > 1.0:
			_stuck_t = 0.0
			_rev_t = 0.8
			_rev_steer = 1.0 if randf() < 0.5 else -1.0
	else:
		_stuck_t = 0.0

	car.in_steer = steer
	car.in_throttle = thr
	car.in_pitch = 0.0

	# ---------------- boost
	var facing := absf(ang) < 0.28
	if facing and dist_t > 16.0 and car.boost > 8.0 and (role == 0 or car.boost > 55.0):
		if car.boost > 100.0 * (1.0 - float(cfg.boost)) or float(cfg.boost) >= 1.0:
			car.in_boost = true

	# ---------------- jump / dodge into the ball
	if _jump_t > 0.0:
		_jump_t -= dt
		car.in_jump = true
	if _pitch_t > 0.0:
		_pitch_t -= dt
		car.in_pitch = 1.0
	if _dodge_wait >= 0.0:
		_dodge_wait -= dt
		if _dodge_wait < 0.0:
			_jump_t = 0.06
			_pitch_t = 0.14
	if cfg.dodge and car.grounded and _cd <= 0.0 and role == 0 and want_ball:
		var hb := bp.y
		var to_b := Vector2(bp.x - cp.x, bp.z - cp.z)
		var ab := atan2(f2.cross(to_b), f2.dot(to_b))
		if d_ball < 8.5 and d_ball > 3.0 and absf(ab) < 0.4 and hb < 4.2:
			_jump_t = 0.12
			_dodge_wait = 0.16
			_cd = float(cfg.dodge_cd) + randf() * 0.6
