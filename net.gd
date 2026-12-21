extends Node
## Internet 1v1 relayed by a free public MQTT broker. Random match or room code.
## The lower id hosts (blue) and simulates; the guest (orange) sends input.

signal start
signal lost

const BROKER := "broker.emqx.io"
const PORT := 1883
const ROOT := "turboarena-k7q/v3/"

var online := false
var is_host := false
var size := 1
var my_index := 0
var car_ids: Array = []
var remote := {}
var dropped: Array = []
var _ids: Array = []
var _members := {}
var _quiet := {}
var _mode := 1
var rtt := 0.1
var jumps := {}
var _ping_t := 0.0
var _info: Label
var game
var _label: Label
var _tcp: StreamPeerTCP
var _buf := PackedByteArray()
var _me := ""
var _peer := ""
var _room := ""
var _sent := false
var _subbed := false
var _t := 0.0
var _hi := 0.0
var _ping := 0.0
var _wait := 0.0
var _last_in: Array = []

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var layer := CanvasLayer.new()
	layer.layer = 20
	add_child(layer)
	_info = G.make_label("", 20, Color.WHITE, 4)
	_info.position = Vector2(16, 90)
	layer.add_child(_info)

func team() -> int:
	return my_index % 2 if online else 0

func guest() -> bool:
	return online and not is_host

func _say(t: String) -> void:
	if is_instance_valid(_label):
		_label.text = t

func search(code: String) -> void:
	leave()
	size = _mode
	_room = ROOT + str(size) + ("/lobby" if code == "" else "/room/" + code)
	_me = "%08x%08x" % [randi(), randi()]
	_tcp = StreamPeerTCP.new()
	_say("Connecting...")
	if _tcp.connect_to_host(BROKER, PORT) != OK:
		_drop()

func leave() -> void:
	if _tcp:
		if online:
			if is_host:
				_pub(ROOT + "m/" + _me, "q")
			else:
				_send(_peer, "q")
		_tcp.disconnect_from_host()
	_tcp = null
	_buf.clear()
	_peer = ""
	_sent = false
	_subbed = false
	online = false
	is_host = false
	_t = 0.0
	_hi = 0.0
	my_index = 0
	_members.clear()
	_quiet.clear()
	jumps.clear()
	rtt = 0.1

func _drop() -> void:
	var playing := online
	online = false
	leave()
	_say("Connection lost - try again")
	if playing:
		lost.emit()

func _str(s: String) -> PackedByteArray:
	var b := s.to_utf8_buffer()
	var out := PackedByteArray([b.size() >> 8, b.size() & 255])
	out.append_array(b)
	return out

func _packet(head: int, body: PackedByteArray) -> void:
	var out := PackedByteArray([head])
	var n := body.size()
	while true:
		var d := n % 128
		n = n >> 7
		out.append(d | (128 if n > 0 else 0))
		if n == 0:
			break
	out.append_array(body)
	_tcp.put_data(out)

func _pub(topic: String, type: String, data = null) -> void:
	if _tcp and _subbed:
		var body := _str(topic)
		body.append_array(var_to_bytes([type, _me, data]))
		_packet(0x30, body)

func _send(to: String, type: String, data = null) -> void:
	_pub(ROOT + "i/" + to, type, data)

func send_input(d: Array) -> void:
	if Engine.get_physics_frames() % 4 == 0 or d.slice(3) != _last_in:
		_last_in = d.slice(3)
		_send(_peer, "n", d)

func send_snap(d: Array) -> void:
	_pub(ROOT + "m/" + _me, "s", d)

func _process(dt: float) -> void:
	_info.visible = online
	_info.text = "HOST" if is_host else "PING %d ms" % int(rtt * 1000.0)
	if _tcp == null:
		return
	_tcp.poll()
	_t += dt
	var st := _tcp.get_status()
	if st == StreamPeerTCP.STATUS_CONNECTING and _t < 12.0:
		return
	if st != StreamPeerTCP.STATUS_CONNECTED or (not _subbed and _t > 12.0):
		_drop()
		return
	if not _sent:
		_sent = true
		_tcp.set_no_delay(true)
		var c := _str("MQTT")
		c.append_array(PackedByteArray([4, 2, 0, 60]))
		c.append_array(_str(_me))
		_packet(0x10, c)
	var n := _tcp.get_available_bytes()
	if n > 0:
		_buf.append_array(_tcp.get_data(n)[1])
	while _tcp and _parse():
		pass
	if _tcp == null or not _subbed:
		return
	_ping += dt
	if _ping > 20.0:
		_ping = 0.0
		_packet(0xC0, PackedByteArray())
	if online:
		_ping_t -= dt
		if not is_host and _ping_t <= 0.0:
			_ping_t = 1.0
			_send(_peer, "p", Time.get_ticks_msec())
		for id in _quiet.keys():
			if _quiet.has(id):
				_quiet[id] += dt
				if _quiet[id] > 10.0:
					_gone(id)
		return
	_hi -= dt
	if _peer != "":
		_wait += dt
		if _wait > 4.0:
			_peer = ""
	for id in _members.keys():
		_members[id][1] += dt
		if _members[id][1] > 3.5:
			_members.erase(id)
	if _hi > 0.0:
		return
	_hi = 1.0
	if _peer != "":
		_send(_peer, "j", G.car_id)
		return
	_pub(_room, "h")
	var count := _members.size() + 1
	for id in _members:
		_send(id, "c", count)
	_say("Players %d/%d" % [count, size * 2])
	if count >= size * 2:
		start_now()

func _subscribe(topics: Array) -> void:
	var s := PackedByteArray([0, 1])
	for topic in topics:
		s.append_array(_str(topic))
		s.append(0)
	_packet(0x82, s)

func _parse() -> bool:
	var i := 1
	var n := 0
	var shift := 0
	while true:
		if i >= _buf.size() or i > 4:
			return false
		n += (_buf[i] & 127) << shift
		shift += 7
		i += 1
		if _buf[i - 1] < 128:
			break
	if _buf.size() < i + n:
		return false
	var kind := _buf[0] >> 4
	var body := _buf.slice(i, i + n)
	_buf = _buf.slice(i + n)
	if kind == 2:
		_me = "%05d" % mini(int(_t * 1000.0), 99999) + _me  # best connection = lowest id = host
		_subscribe([_room, ROOT + "i/" + _me])
	elif kind == 9:
		_subbed = true
		_say("Waiting for a player...")
	elif kind == 3 and body.size() > 2:
		var m = bytes_to_var(body.slice(2 + ((body[0] << 8) | body[1])))
		if m is Array and m.size() == 3 and m[0] is String and m[1] is String and m[1] != _me:
			_on_msg(m[0], m[1], m[2])
	return true

func _on_msg(type: String, from: String, data) -> void:
	if online:
		if not _quiet.has(from):
			return
		_quiet[from] = 0.0
		if type == "q":
			_gone(from)
		elif type == "n" and is_host and data is Array and data.size() == 6:
			var idx: int = _ids.find(from)
			remote[idx] = data
			if data[3]:
				jumps[idx] = true
		elif type == "p" and is_host:
			_send(from, "o", data)
		elif type == "o" and not is_host and data is int:
			rtt = lerpf(rtt, clampf((Time.get_ticks_msec() - data) * 0.001, 0.0, 1.5), 0.3)
		elif type == "s" and not is_host and data is Array and data.size() == 11 and is_instance_valid(game):
			game.net_apply(data)
		return
	if type == "h" and _me > from and (_peer == "" or from < _peer):
		_peer = from
		_wait = 0.0
		_members.clear()
		_send(from, "j", G.car_id)
	elif type == "j" and _peer == "" and data is int and (_members.has(from) or _members.size() < size * 2 - 1):
		_members[from] = [data, 0.0]
	elif type == "c" and from == _peer and data is int:
		_wait = 0.0
		_say("Joined %d/%d - waiting for host" % [data, size * 2])
	elif type == "b" and from == _peer and data is Array and data.size() == 4:
		var i: int = data[0].find(_me)
		if i > 0:
			_begin(data, i)

func start_now() -> void:
	if online or not _subbed or _peer != "" or _members.is_empty():
		return
	var ids: Array = [_me]
	var cars: Array = [G.car_id]
	for id in _members:
		if ids.size() < size * 2:
			ids.append(id)
			cars.append(_members[id][0])
	while cars.size() < size * 2:
		cars.append(randi() % G.CARS.size())
	var cfg := [ids, cars, size, G.minutes]
	for i in range(1, ids.size()):
		_send(ids[i], "b", cfg)
	_begin(cfg, 0)

func _begin(cfg: Array, index: int) -> void:
	_ids = cfg[0]
	my_index = index
	is_host = index == 0
	online = true
	size = clampi(int(cfg[2]), 1, 4)
	car_ids.clear()
	for c in cfg[1]:
		car_ids.append(clampi(int(c), 0, G.CARS.size() - 1))
	G.minutes = clampi(int(cfg[3]), 1, 10)
	remote.clear()
	dropped.clear()
	_quiet.clear()
	if is_host:
		for i in range(1, _ids.size()):
			_quiet[_ids[i]] = 0.0
	else:
		_peer = _ids[0]
		_quiet[_peer] = 0.0
		_subscribe([ROOT + "m/" + _peer])
	start.emit()

func _gone(id: String) -> void:
	if not is_host:
		_drop()
		return
	_quiet.erase(id)
	remote.erase(_ids.find(id))
	dropped.append(_ids.find(id))

func open_panel(parent: Control) -> void:
	var bg := PanelContainer.new()
	bg.add_theme_stylebox_override("panel", G.style_box(Color(0.03, 0.05, 0.1, 0.97), 0))
	parent.add_child(bg)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	bg.add_child(v)
	var mode := G.make_button("MODE: %dv%d" % [_mode, _mode], Color(0.45, 0.3, 0.7), 30)
	mode.pressed.connect(func():
		leave()
		_mode = _mode % 4 + 1
		mode.text = "MODE: %dv%d" % [_mode, _mode])
	v.add_child(mode)
	var quick := G.make_button("RANDOM MATCH", Color(0.12, 0.62, 0.3), 34)
	quick.pressed.connect(search.bind(""))
	v.add_child(quick)
	var code := LineEdit.new()
	code.placeholder_text = "Room code (same for both)"
	code.max_length = 12
	code.add_theme_font_size_override("font_size", 30)
	v.add_child(code)
	var join := G.make_button("ENTER ROOM", Color(0.15, 0.4, 0.8), 34)
	join.pressed.connect(func():
		var c := code.text.strip_edges().to_upper().replace("/", "").replace("+", "").replace("#", "")
		if c == "":
			_say("Type a room code first")
		else:
			search(c))
	v.add_child(join)
	_label = G.make_label("", 24)
	v.add_child(_label)
	var now := G.make_button("START NOW (bots fill)", Color(0.7, 0.45, 0.1), 28)
	now.pressed.connect(start_now)
	v.add_child(now)
	var back := G.make_button("BACK", Color(0.4, 0.2, 0.2), 28)
	back.pressed.connect(func():
		leave()
		bg.queue_free())
	v.add_child(back)
