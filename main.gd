extends Node
## Scene manager: menu <-> match.

var _current: Node


func _ready() -> void:
	randomize()
	Net.start.connect(_start_match)
	Net.lost.connect(_show_menu)
	if G.test_args.has("test"):
		_start_match()
	else:
		_show_menu()


func _clear() -> void:
	if _current:
		_current.queue_free()
		_current = null


func _show_menu() -> void:
	get_tree().paused = false
	Net.leave()
	_clear()
	var m := Menu.new()
	m.play_pressed.connect(_start_match)
	add_child(m)
	_current = m


func _start_match() -> void:
	_clear()
	if G.test_args.has("car"):
		G.car_id = clampi(int(G.test_args.car), 0, G.CARS.size() - 1)
	if G.test_args.has("team"):
		G.team_size = clampi(int(G.test_args.team), 1, 3)
	if G.test_args.has("minutes"):
		G.minutes = int(G.test_args.minutes)
	var gm := GameMatch.new()
	gm.quit_to_menu.connect(_show_menu)
	gm.restart_match.connect(_start_match)
	add_child(gm)
	_current = gm
