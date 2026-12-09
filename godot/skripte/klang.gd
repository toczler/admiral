extends Node
## Sound like audio.js in the browser: all sounds are synthesized (sine/triangle with frequency sweep,
## low-pass filtered noise, reverb). The sounds are computed once at start and then played.

const RATE := 22050
const KALIBER := [76, 120, 152, 203, 254, 305, 356, 406, 460]

var volume := 0.6
var muted := false
var _klaenge := {}
var _spieler: Array[AudioStreamPlayer] = []
var _letzte := {}
var _meer: AudioStreamPlayer = null
var _rauschen := PackedFloat32Array()
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.seed = 12345
	_hall_einrichten()
	for i in 24:
		var p := AudioStreamPlayer.new()
		p.bus = "Hall"
		add_child(p)
		_spieler.append(p)
	_rauschen.resize(RATE * 2)
	for i in _rauschen.size():
		_rauschen[i] = _rng.randf() * 2 - 1
	for c in KALIBER:
		_klaenge["gun%d" % c] = _gun(c)
		_klaenge["splash%d" % c] = _splash(c)
		_klaenge["hit%d" % c] = _hit(c, false)
		_klaenge["hitp%d" % c] = _hit(c, true)
	for s in [0.6, 1.0, 1.5]:
		_klaenge["boom%s" % s] = _explosion(s)
	_klaenge.torp = _torpedo()
	_klaenge.bell = _bell()
	_klaenge.click = _fertig(_ton(PackedFloat32Array(), 0.05, 0.04, "triangle", 500, 0, 0.005, 0))
	_meer = AudioStreamPlayer.new()
	_meer.bus = "Master"
	_meer.stream = _meer_klang()
	add_child(_meer)
	_lautstaerke_setzen()


func _hall_einrichten() -> void:
	if AudioServer.get_bus_index("Hall") >= 0:
		return
	AudioServer.add_bus()
	var i := AudioServer.bus_count - 1
	AudioServer.set_bus_name(i, "Hall")
	AudioServer.set_bus_send(i, "Master")
	var hall := AudioEffectReverb.new()
	hall.room_size = 0.85
	hall.damping = 0.8
	hall.wet = 0.35
	hall.dry = 1.0
	hall.hipass = 0.0
	AudioServer.add_bus_effect(i, hall)
	var comp := AudioEffectCompressor.new()
	comp.threshold = -20
	comp.ratio = 4
	AudioServer.add_bus_effect(i, comp)


func set_volume(v: float) -> void:
	volume = v
	_lautstaerke_setzen()


func toggle_mute() -> bool:
	muted = not muted
	_lautstaerke_setzen()
	return muted


func _lautstaerke_setzen() -> void:
	var db := linear_to_db(maxf(0.0001, 0.0 if muted else volume))
	AudioServer.set_bus_volume_db(0, db)


# ---------------------------------------------------------------------------
# Synthesis
# ---------------------------------------------------------------------------

func _env(i: int, n: int, gain: float, attack: float) -> float:
	var t := float(i) / RATE
	var dur := float(n) / RATE
	if t < attack:
		return 0.0001 * pow(gain / 0.0001, t / attack)
	return gain * pow(0.0001 / gain, (t - attack) / maxf(0.001, dur - attack))


# Packed arrays are passed as a copy, so always return the result
func _platz(buf: PackedFloat32Array, bis: int) -> PackedFloat32Array:
	if buf.size() < bis:
		var alt := buf.size()
		buf.resize(bis)
		for i in range(alt, bis):
			buf[i] = 0.0
	return buf


func _ton(buf: PackedFloat32Array, duration: float, gain: float, typ: String, freq: float, freq_end: float, attack: float, delay: float) -> PackedFloat32Array:
	var start := int(delay * RATE)
	var n := int(duration * RATE)
	buf = _platz(buf, start + n)
	var phase := 0.0
	for i in n:
		var k := float(i) / n
		var f := freq * pow(freq_end / freq, k) if freq_end > 0 else freq
		phase += f / RATE
		var x := sin(TAU * phase) if typ == "sine" else (4 * absf(fmod(phase, 1.0) - 0.5) - 1)
		buf[start + i] += x * _env(i, n, gain, attack)
	return buf


func _rauschen_stoss(buf: PackedFloat32Array, duration: float, gain: float, freq: float, freq_end: float, attack: float, delay: float, rate: float) -> PackedFloat32Array:
	var start := int(delay * RATE)
	var n := int(duration * RATE)
	buf = _platz(buf, start + n)
	var y1 := 0.0
	var y2 := 0.0
	var pos := _rng.randf() * _rauschen.size()
	for i in n:
		var k := float(i) / n
		var f := freq * pow(freq_end / freq, k) if freq_end > 0 else freq
		var a := clampf(TAU * f / RATE, 0.0, 1.0)
		pos += rate
		var x := _rauschen[int(pos) % _rauschen.size()]
		y1 += a * (x - y1)
		y2 += a * (y1 - y2)   # two-stage low-pass
		buf[start + i] += y2 * 2.2 * _env(i, n, gain, attack)
	return buf


func _fertig(buf: PackedFloat32Array) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(buf.size() * 2)
	for i in buf.size():
		data.encode_s16(i * 2, int(clampf(buf[i] * 0.6, -1, 1) * 32767))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = data
	return w


func _gun(cal: float) -> AudioStreamWAV:
	var k := minf(1, cal / 460.0)
	var b := PackedFloat32Array()
	b = _ton(b, 0.5 + 1.3 * k, 0.5 + 0.6 * k, "sine", 75 - 40 * k, 24, 0.004, 0)
	b = _ton(b, 0.35 + 0.6 * k, 0.22 + 0.15 * k, "triangle", 180 - 70 * k, 60, 0.004, 0)
	b = _rauschen_stoss(b, 0.3 + 0.5 * k, 0.6 + 0.5 * k, 1300 - 700 * k, 70, 0.003, 0, 0.7)
	b = _rauschen_stoss(b, 1.5 + 2.5 * k, 0.12 + 0.3 * k, 220, 35, 0.08, 0.05, 0.5)
	return _fertig(b)


func _splash(cal: float) -> AudioStreamWAV:
	var k := minf(1, cal / 460.0)
	var b := PackedFloat32Array()
	b = _rauschen_stoss(b, 0.9 + 0.9 * k, 0.04 + 0.14 * k, 650 - 250 * k, 150, 0.15, 0, 0.8)
	if k > 0.5:
		b = _ton(b, 0.6, 0.15 * k, "sine", 50, 28, 0.02, 0)
	return _fertig(b)


func _hit(cal: float, pen: bool) -> AudioStreamWAV:
	var k := minf(1, cal / 460.0)
	var b := PackedFloat32Array()
	b = _ton(b, 0.35, 0.18 + 0.2 * k, "triangle", 140 - 50 * k, 60, 0.005, 0)
	b = _rauschen_stoss(b, 0.25, 0.2, 700, 120, 0.005, 0, 1)
	if pen:
		b = _rauschen_stoss(b, 0.9 + k, 0.35 + 0.45 * k, 380, 40, 0.01, 0.06, 0.6)
		b = _ton(b, 0.8 + k, 0.3 + 0.4 * k, "sine", 55, 22, 0.005, 0.06)
	return _fertig(b)


func _explosion(size: float) -> AudioStreamWAV:
	var s := minf(1.5, size)
	var b := PackedFloat32Array()
	b = _ton(b, 1.5 + s, 0.8, "sine", 60, 18, 0.01, 0)
	b = _rauschen_stoss(b, 2 + 1.5 * s, 0.6 + 0.3 * s, 320, 30, 0.02, 0, 0.5)
	b = _rauschen_stoss(b, 3, 0.18, 160, 0, 0.5, 0.3, 0.4)
	return _fertig(b)


func _torpedo() -> AudioStreamWAV:
	var b := PackedFloat32Array()
	b = _ton(b, 0.4, 0.25, "sine", 90, 40, 0.005, 0)
	b = _rauschen_stoss(b, 0.7, 0.12, 1200, 300, 0.04, 0, 1)
	return _fertig(b)


func _bell() -> AudioStreamWAV:
	var b := PackedFloat32Array()
	for i in 2:
		b = _ton(b, 1.6, 0.1, "sine", 587, 0, 0.005, i * 0.35)
		b = _ton(b, 1.0, 0.04, "sine", 1468, 0, 0.005, i * 0.35)
	return _fertig(b)


func _meer_klang() -> AudioStreamWAV:
	var n := int(RATE * 9.09)
	var b := PackedFloat32Array()
	b.resize(n)
	var y1 := 0.0
	var y2 := 0.0
	var a := TAU * 320.0 / RATE
	for i in n:
		var x := _rauschen[int(i * 0.6) % _rauschen.size()]
		y1 += a * (x - y1)
		y2 += a * (y1 - y2)
		var lfo := 0.07 + 0.035 * sin(TAU * 0.11 * i / RATE)
		b[i] = y2 * 2.2 * lfo * 2
	var w := _fertig(b)
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_begin = 0
	w.loop_end = n
	return w


# ---------------------------------------------------------------------------
# Playback
# ---------------------------------------------------------------------------

func _allow(kind: String, gap_ms: int) -> bool:
	var now := Time.get_ticks_msec()
	if muted or (_letzte.has(kind) and now - _letzte[kind] < gap_ms):
		return false
	_letzte[kind] = now
	return true


func _spiel(name: String, att: float) -> void:
	if not _klaenge.has(name):
		return
	for p in _spieler:
		if not p.playing:
			p.stream = _klaenge[name]
			p.volume_db = linear_to_db(maxf(0.0001, att))
			p.pitch_scale = 0.94 + _rng.randf() * 0.12
			p.play()
			return


func _kal(cal: float) -> int:
	var best: int = KALIBER[0]
	for c in KALIBER:
		if absf(c - cal) < absf(best - cal):
			best = c
	return best


func gun(cal: float, att: float = 1.0) -> void:
	if att >= 0.03 and _allow("gun", 70):
		_spiel("gun%d" % _kal(cal), att)


func splash(cal: float, att: float = 1.0) -> void:
	if att >= 0.06 and _allow("splash", 140):
		_spiel("splash%d" % _kal(cal), att)


func hit(cal: float, pen: bool, att: float = 1.0) -> void:
	if att >= 0.04 and _allow("hit", 90):
		_spiel(("hitp%d" if pen else "hit%d") % _kal(cal), att)


func explosion(size: float, att: float = 1.0) -> void:
	if att >= 0.03 and _allow("boom", 150):
		_spiel("boom%s" % (0.6 if size < 0.8 else (1.0 if size < 1.25 else 1.5)), att)


func torpedo(att: float = 1.0) -> void:
	if att >= 0.05 and _allow("torp", 200):
		_spiel("torp", att)


func bell() -> void:
	if _allow("bell", 400):
		_spiel("bell", 1.0)


func click() -> void:
	if _allow("click", 30):
		_spiel("click", 1.0)


func start_sea() -> void:
	if _meer and not _meer.playing:
		_meer.play()


func stop_sea() -> void:
	if _meer:
		_meer.stop()
