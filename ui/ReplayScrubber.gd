extends VBoxContainer
class_name ReplayScrubber
## Records 20 Hz transform/state snapshots plus key events during a point,
## then lets the coach scrub or play the point back after the whistle.

const EVENT_COLORS := {
	"ELIM": Color("#FF4B3A"),
	"SURRENDER": Color("#FFB020"),
	"BOUNCE": Color("#7FD4FF"),
	"RELOAD": Color("#9AA0AA"),
	"SMOKE": Color("#E8E8EA"),
	"FLAG": Color("#6BE38B"),
	"ZONE": Color("#FFC44D"),
	"FOAM": Color("#E8F4FF"),
	"TAPE": Color("#FF5A6A"),
	"CAMO": Color("#9FF6FF"),
}

@export var sample_rate_hz: float = 20.0

var events: Array[Dictionary] = [] # {t, type, text, pos, from, team}
var is_scrubbing: bool = false

var _frames: Array[Dictionary] = [] # {"t": float, "agents": Array[Dictionary]}
var _agents: Array[SquadAgent] = []
var _recording: bool = false
var _elapsed: float = 0.0
var _sample_accum: float = 0.0
var _director: MatchDirector = null
var _playing: bool = false
var _play_t: float = 0.0

var timeline_slider: HSlider
var event_log: RichTextLabel
var _play_btn: Button
var _time_label: Label
var heatmap_toggle: CheckButton

func _init() -> void:
	add_theme_constant_override("separation", 8)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	add_child(row)
	_play_btn = UITheme.button("▶ Play", "Play the point back at normal speed")
	_play_btn.custom_minimum_size.x = 110
	_play_btn.pressed.connect(_toggle_play)
	row.add_child(_play_btn)
	timeline_slider = HSlider.new()
	timeline_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	timeline_slider.custom_minimum_size.y = 34
	timeline_slider.step = 0.05
	timeline_slider.tooltip_text = "Drag to scrub the point. Coloured ticks: red = elimination, orange = surrender, blue = bounce, grey = reload, white = smoke."
	timeline_slider.value_changed.connect(_on_slider)
	timeline_slider.draw.connect(_draw_markers)
	row.add_child(timeline_slider)
	_time_label = UITheme.label("0.0s", "MutedLabel")
	_time_label.custom_minimum_size.x = 70
	row.add_child(_time_label)
	heatmap_toggle = CheckButton.new()
	heatmap_toggle.text = "Heatmap (H)"
	heatmap_toggle.tooltip_text = "Show where eliminations happened and the shooter's sightline."
	heatmap_toggle.toggled.connect(func(on: bool) -> void:
		if _director:
			_director.set_heatmap_visible(on))
	row.add_child(heatmap_toggle)
	event_log = RichTextLabel.new()
	event_log.bbcode_enabled = true
	event_log.custom_minimum_size = Vector2(0, 120)
	event_log.scroll_following = true
	add_child(event_log)

func start_recording(director: MatchDirector) -> void:
	_director = director
	_frames.clear()
	events.clear()
	_agents = director.all_agents()
	_elapsed = 0.0
	_sample_accum = 0.0
	_recording = true
	is_scrubbing = false
	_playing = false
	heatmap_toggle.set_pressed_no_signal(false)
	if not EventBus.paint_bounced.is_connected(_on_bounce):
		EventBus.paint_bounced.connect(_on_bounce)
		EventBus.agent_reloading.connect(_on_reload)
		EventBus.smoke_deployed.connect(_on_smoke)
	_sample()

func stop_recording() -> void:
	_recording = false
	timeline_slider.max_value = maxf(0.1, _elapsed)
	timeline_slider.set_value_no_signal(_elapsed)
	_time_label.text = "%.1fs" % _elapsed
	_refresh_log(_elapsed)
	timeline_slider.queue_redraw()

func record_event(type: String, text: String, pos: Vector3, from: Vector3, team: int) -> void:
	if not _recording:
		return
	var t := type
	if type == "ELIM" and text.contains("surrendered"):
		t = "SURRENDER"
	events.append({"t": _elapsed, "type": "ELIM" if type == "ELIM" else type, "marker": t, "text": text, "pos": pos, "from": from, "team": team})

func _on_bounce(target: Node, _shooter: Node, pos: Vector3) -> void:
	if _recording:
		events.append({"t": _elapsed, "type": "BOUNCE", "marker": "BOUNCE", "text": "Ball bounced off %s" % (target as SquadAgent).agent_name, "pos": pos, "from": pos, "team": -1})

func _on_reload(agent: Node) -> void:
	if _recording:
		var a := agent as SquadAgent
		events.append({"t": _elapsed, "type": "RELOAD", "marker": "RELOAD", "text": "%s reloading" % a.agent_name, "pos": a.global_position, "from": a.global_position, "team": a.team_id})

func _on_smoke(agent: Node, pos: Vector3) -> void:
	if _recording:
		events.append({"t": _elapsed, "type": "SMOKE", "marker": "SMOKE", "text": "%s threw smoke" % (agent as SquadAgent).agent_name, "pos": pos, "from": pos, "team": -1})

func _physics_process(delta: float) -> void:
	if not _recording:
		return
	_elapsed += delta
	_sample_accum += delta
	var step := 1.0 / sample_rate_hz
	while _sample_accum >= step:
		_sample_accum -= step
		_sample()

func _sample() -> void:
	var snaps: Array[Dictionary] = []
	for a in _agents:
		snaps.append(a.snapshot() if is_instance_valid(a) else {})
	var frame := {"t": _elapsed, "agents": snaps}
	if _director and is_instance_valid(_director.flag):
		frame["flag"] = _director.flag.snapshot()
	if _director and is_instance_valid(_director.capture):
		frame["zones"] = _director.capture.snapshot()
	if _director and is_instance_valid(_director.storm):
		frame["foam"] = _director.storm.snapshot()
	_frames.append(frame)

func _process(delta: float) -> void:
	if _playing and not _recording:
		_play_t += delta
		if _play_t >= timeline_slider.max_value:
			_play_t = timeline_slider.max_value
			_toggle_play()
		timeline_slider.value = _play_t

func _toggle_play() -> void:
	if _recording:
		return
	_playing = not _playing
	if _playing and timeline_slider.value >= timeline_slider.max_value - 0.1:
		timeline_slider.value = 0.0
	_play_t = timeline_slider.value
	_play_btn.text = "❚❚ Pause" if _playing else "▶ Play"

func _on_slider(v: float) -> void:
	if not _playing:
		_play_t = v
	scrub_to_time(v)

func scrub_to_time(t_sec: float) -> void:
	if _frames.is_empty() or _recording:
		return
	is_scrubbing = true
	var idx := clampi(int(round(t_sec * sample_rate_hz)), 0, _frames.size() - 1)
	var frame: Dictionary = _frames[idx]
	var snaps: Array = frame["agents"]
	for i in mini(snaps.size(), _agents.size()):
		var a := _agents[i]
		var s: Dictionary = snaps[i]
		if is_instance_valid(a) and not s.is_empty():
			a.apply_snapshot(s)
	if frame.has("flag") and _director and is_instance_valid(_director.flag):
		_director.flag.apply_snapshot(frame["flag"])
	if frame.has("zones") and _director and is_instance_valid(_director.capture):
		_director.capture.apply_snapshot(frame["zones"])
	if frame.has("foam") and _director and is_instance_valid(_director.storm):
		_director.storm.apply_snapshot(frame["foam"])
	_time_label.text = "%.1fs" % t_sec
	_refresh_log(t_sec)

func _refresh_log(t_sec: float) -> void:
	var lines: Array[String] = []
	for e in events:
		if float(e["t"]) > t_sec:
			break
		if str(e["type"]) in ["ELIM", "SMOKE", "FLAG", "TAPE", "CAMO", "ZONE", "FOAM"]:
			var col: Color = EVENT_COLORS.get(str(e["marker"]), Color.WHITE)
			lines.append("[color=#%s][%5.1fs][/color] %s" % [col.to_html(false), float(e["t"]), e["text"]])
	event_log.text = "\n".join(lines) if not lines.is_empty() else "[color=#8B8F98]No eliminations yet at this point in the replay.[/color]"

func _draw_markers() -> void:
	var maxv := maxf(0.1, timeline_slider.max_value)
	var w := timeline_slider.size.x
	var h := timeline_slider.size.y
	for e in events:
		var x := float(e["t"]) / maxv * w
		var col: Color = EVENT_COLORS.get(str(e["marker"]), Color.WHITE)
		var tall := str(e["type"]) == "ELIM"
		timeline_slider.draw_line(Vector2(x, 2 if tall else h * 0.3), Vector2(x, h - (2 if tall else h * 0.3)), col, 3.0 if tall else 1.0)
