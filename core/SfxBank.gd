extends Node
## Procedurally synthesised placeholder foley (marker pops, splats, bounces,
## hopper rattles, break horn). Swap any entry for a real .ogg by placing
## res://audio/<name>.ogg — it is preferred automatically when present.

const MIX_RATE := 22050
const POOL_3D := 32

var streams: Dictionary = {}
var _pool: Array[AudioStreamPlayer3D] = []
var _cursor: int = 0
var _ui_player: AudioStreamPlayer

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_streams()
	for i in POOL_3D:
		var p := AudioStreamPlayer3D.new()
		p.unit_size = 6.0
		p.max_distance = 70.0
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		add_child(p)
		_pool.append(p)
	_ui_player = AudioStreamPlayer.new()
	add_child(_ui_player)

func play_at(sfx: String, pos: Vector3, volume_db: float = 0.0, pitch_var: float = 0.08) -> void:
	var s: AudioStream = streams.get(sfx)
	if s == null:
		return
	var p := _pool[_cursor]
	_cursor = (_cursor + 1) % _pool.size()
	p.stop()
	p.stream = s
	p.global_position = pos
	p.volume_db = volume_db
	p.pitch_scale = maxf(0.05, (1.0 + randf_range(-pitch_var, pitch_var)) * maxf(0.35, Engine.time_scale))
	p.play()

func play_ui(sfx: String, volume_db: float = -4.0) -> void:
	var s: AudioStream = streams.get(sfx)
	if s == null:
		return
	_ui_player.stream = s
	_ui_player.volume_db = volume_db
	_ui_player.play()

# ---------------------------------------------------------------- synthesis

func _build_streams() -> void:
	var gens := {
		"pop": _gen_pop, "splat": _gen_splat, "thwack": _gen_thwack, "horn": _gen_horn,
		"reload": _gen_reload, "whistle": _gen_whistle, "click": _gen_click, "bark": _gen_bark,
		"smoke": _gen_smoke, "slide": _gen_slide,
	}
	for key: String in gens.keys():
		var path := "res://audio/%s.ogg" % key
		if ResourceLoader.exists(path):
			streams[key] = load(path)
		else:
			var samples: PackedFloat32Array = (gens[key] as Callable).call()
			streams[key] = _to_wav(samples)

func _to_wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(samples.size() * 2)
	for i in samples.size():
		bytes.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = MIX_RATE
	w.stereo = false
	w.data = bytes
	return w

func _buf(seconds: float) -> PackedFloat32Array:
	var b := PackedFloat32Array()
	b.resize(int(seconds * MIX_RATE))
	return b

func _gen_pop() -> PackedFloat32Array:
	var b := _buf(0.09)
	var lp := 0.0
	for i in b.size():
		var t := float(i) / MIX_RATE
		lp = lerpf(lp, randf_range(-1.0, 1.0), 0.45)
		b[i] = lp * exp(-t * 70.0) * 0.9 + sin(TAU * 140.0 * t) * exp(-t * 45.0) * 0.6
	return b

func _gen_splat() -> PackedFloat32Array:
	var b := _buf(0.14)
	var lp := 0.0
	for i in b.size():
		var t := float(i) / MIX_RATE
		lp = lerpf(lp, randf_range(-1.0, 1.0), 0.22)
		var sweep := sin(TAU * lerpf(420.0, 140.0, t / 0.14) * t)
		b[i] = (lp * 1.3 + sweep * 0.35) * exp(-t * 32.0)
	return b

func _gen_thwack() -> PackedFloat32Array:
	var b := _buf(0.1)
	for i in b.size():
		var t := float(i) / MIX_RATE
		b[i] = sin(TAU * 210.0 * t) * exp(-t * 55.0) * 0.8 + randf_range(-0.2, 0.2) * exp(-t * 90.0)
	return b

func _gen_horn() -> PackedFloat32Array:
	var b := _buf(1.3)
	for i in b.size():
		var t := float(i) / MIX_RATE
		var env := minf(1.0, t * 20.0) * minf(1.0, (1.3 - t) * 6.0)
		var v := signf(sin(TAU * 233.0 * t)) * 0.25 + signf(sin(TAU * 311.0 * t)) * 0.2 + sin(TAU * 466.0 * t) * 0.15
		b[i] = v * env * 0.7
	return b

func _gen_reload() -> PackedFloat32Array:
	var b := _buf(0.55)
	var clicks := [0.0, 0.05, 0.09, 0.16, 0.21, 0.27, 0.36, 0.41, 0.5]
	for i in b.size():
		var t := float(i) / MIX_RATE
		var v := 0.0
		for c: float in clicks:
			var dt := t - c
			if dt >= 0.0 and dt < 0.03:
				v += randf_range(-1.0, 1.0) * exp(-dt * 160.0) * 0.6
		b[i] = v
	return b

func _gen_whistle() -> PackedFloat32Array:
	var b := _buf(0.8)
	for i in b.size():
		var t := float(i) / MIX_RATE
		var env := minf(1.0, t * 30.0) * minf(1.0, (0.8 - t) * 8.0)
		b[i] = sin(TAU * (2150.0 + sin(TAU * 28.0 * t) * 90.0) * t) * env * 0.35
	return b

func _gen_click() -> PackedFloat32Array:
	var b := _buf(0.035)
	for i in b.size():
		var t := float(i) / MIX_RATE
		b[i] = sin(TAU * 1800.0 * t) * exp(-t * 180.0) * 0.5
	return b

func _gen_bark() -> PackedFloat32Array:
	var b := _buf(0.12)
	for i in b.size():
		var t := float(i) / MIX_RATE
		b[i] = (sin(TAU * 620.0 * t) * 0.4 + sin(TAU * 930.0 * t) * 0.2) * minf(1.0, t * 60.0) * exp(-t * 18.0)
	return b

func _gen_smoke() -> PackedFloat32Array:
	var b := _buf(0.9)
	var lp := 0.0
	for i in b.size():
		var t := float(i) / MIX_RATE
		lp = lerpf(lp, randf_range(-1.0, 1.0), 0.08)
		b[i] = lp * 2.2 * minf(1.0, t * 8.0) * exp(-t * 3.0)
	return b

## Slide into cover: a short scrape of turf/gravel, bright then dull.
func _gen_slide() -> PackedFloat32Array:
	var b := _buf(0.5)
	var lp := 0.0
	for i in b.size():
		var t := float(i) / MIX_RATE
		var k := lerpf(0.55, 0.12, t / 0.5)
		lp = lerpf(lp, randf_range(-1.0, 1.0), k)
		var grit := 1.0 + 0.6 * float(randf() < 0.02)
		b[i] = lp * 0.9 * grit * minf(1.0, t * 40.0) * exp(-t * 4.5)
	return b

## Chroma-Camo engaging: a soft rising hum with a slow shimmer.
func _gen_camo_hum() -> PackedFloat32Array:
	var b := _buf(0.85)
	for i in b.size():
		var t := float(i) / MIX_RATE
		var env := minf(1.0, t * 5.0) * minf(1.0, (0.85 - t) * 4.0)
		var f := lerpf(110.0, 165.0, minf(1.0, t * 2.5))
		var trem := 0.75 + 0.25 * sin(TAU * 9.0 * t)
		b[i] = (sin(TAU * f * t) * 0.35 + sin(TAU * f * 2.01 * t) * 0.12 + sin(TAU * f * 3.0 * t) * 0.05) * env * trem
	return b

## Enemy paint breaking your cover: a sharp electric crackle.
func _gen_camo_crack() -> PackedFloat32Array:
	var b := _buf(0.32)
	var hold := 0.0
	for i in b.size():
		var t := float(i) / MIX_RATE
		if randf() < 0.08:
			hold = randf_range(-1.0, 1.0)
		var burst := 1.0 if fmod(t, 0.045) < 0.018 else 0.25
		b[i] = (hold * 0.8 * burst + sin(TAU * lerpf(900.0, 300.0, t / 0.32) * t) * 0.25) * exp(-t * 9.0)
	return b

## Own movement/shot flickering the suit: a tiny glassy tick.
func _gen_camo_flicker() -> PackedFloat32Array:
	var b := _buf(0.07)
	for i in b.size():
		var t := float(i) / MIX_RATE
		b[i] = (sin(TAU * 2400.0 * t) * 0.3 + sin(TAU * 3100.0 * t) * 0.2) * exp(-t * 70.0)
	return b