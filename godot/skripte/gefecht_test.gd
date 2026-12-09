extends SceneTree
## Compares gefecht.gd with referenz/battle.js (auto battles from testdaten/gefecht_faelle.json,
## created with node werkzeuge/gefecht_golden.mjs). Reports from which point in time the computation differs.
## Usage: godot --headless --path godot --script res://skripte/gefecht_test.gd

var saat := 0


func _zufall() -> float:
	var r := Rng.mulberry(saat)
	saat = r[0]
	return r[1]


func _initialize() -> void:
	Sprache.laden("de")
	var f := FileAccess.open("res://testdaten/gefecht_faelle.json", FileAccess.READ)
	var faelle: Array = JSON.parse_string(f.get_as_text())
	var gleich_ende := 0
	for fall in faelle:
		saat = int(fall.saat)
		var data: Dictionary = fall.data.duplicate(true)
		var g := Gefecht.new(data, _zufall)
		g.start_fight()
		var frames: Array = fall.frames
		var abw_t = null
		var fi := 1
		var n := 0
		var t0 := Time.get_ticks_msec()
		_pruefe(g, frames[0])
		while not g.ended and n < 40000:
			g.step(0.1)
			n += 1
			if n % 100 == 0 and fi < frames.size() - 1:
				var d := _pruefe(g, frames[fi])
				if d > 1e-6 and abw_t == null:
					abw_t = g.time
				fi += 1
		var ende_ok: bool = str(g.ended) == str(fall.payload.get("outcome")) and n == int(fall.schritte)
		if ende_ok:
			gleich_ende += 1
		print("%-10s %6d/%6d Schritte  Ende %s/%s  %s  (%d ms)" % [fall.art, n, int(fall.schritte), g.ended, fall.payload.get("outcome"),
			"identisch" if abw_t == null else "Abweichung ab %d s" % int(abw_t), Time.get_ticks_msec() - t0])
	print("GESAMT: %d von %d Gefechten mit gleichem Ende" % [gleich_ende, faelle.size()])
	quit(0)


func _pruefe(g: Gefecht, fr: Dictionary) -> float:
	var m := 0.0
	if fr.s.size() != g.ships.size():
		return INF
	for i in g.ships.size():
		var s: Dictionary = g.ships[i]
		var e: Array = fr.s[i]
		m = maxf(m, absf(s.x - e[0]))
		m = maxf(m, absf(s.y - e[1]))
		m = maxf(m, absf(s.hp - e[3]))
	return m
