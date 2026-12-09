extends SceneTree
## Compares welt.gd with referenz/welt.js: replays the calls from testdaten/welt_faelle.json
## (created with node werkzeuge/welt_golden.mjs) with the same clock and the same randomness.
## Usage: godot --headless --path godot --script res://skripte/welt_test.gd

var uhr_t := 0.0
var saat := 0
var fehler := 0
var meldungen := 0
const MAX_MELDUNGEN := 40


func _zufall() -> float:
	var r := Rng.mulberry(saat)
	saat = r[0]
	return r[1]


func _initialize() -> void:
	Sprache.laden("de")
	var f := FileAccess.open("res://testdaten/welt_faelle.json", FileAccess.READ)
	var laeufe: Array = JSON.parse_string(f.get_as_text())
	var vorher = null
	var schritte_gesamt := 0
	for lauf in laeufe:
		var w := Welt.new()
		w.dev_erlaubt = true
		w.uhr = func(): return uhr_t
		w.zufall = _zufall
		uhr_t = lauf.start.t
		saat = int(lauf.start.saat)
		if vorher != null:
			w.S = vorher.duplicate(true)
			w._zahlen_glaetten(w.S)
			w.geladen = true
		var fehler_lauf := 0
		for i in lauf.schritte.size():
			var s: Dictionary = lauf.schritte[i]
			uhr_t += s.vor
			var erg := w.handle(s.pfad, s.body.duplicate(true))
			var ort := "%s #%d %s" % [lauf.nation, i, s.pfad]
			var n1 := _vergleich(erg, s.erg, ort + " erg")
			var n2 := _vergleich(w.S, s.stand, ort + " stand")
			if n1 + n2 > 0:
				fehler_lauf += 1
				# reset to the reference state so later steps can still be checked
				w.S = s.stand.duplicate(true)
				w._zahlen_glaetten(w.S)
			if int(s.zufall) != saat:
				if meldungen < MAX_MELDUNGEN:
					print("ZUFALL ", ort, ": erwartet ", s.zufall, ", ist ", saat)
					meldungen += 1
				fehler_lauf += 1
				saat = int(s.zufall)
			schritte_gesamt += 1
		print("%s: %d Schritte, %d mit Abweichung" % [lauf.nation, lauf.schritte.size(), fehler_lauf])
		fehler += fehler_lauf
		vorher = lauf.schritte[-1].stand
	print("GESAMT: %d Schritte, %d mit Abweichung" % [schritte_gesamt, fehler])
	quit(1 if fehler else 0)


func _ist_zahl(v) -> bool:
	return v is int or v is float


func _melde(ort: String, a, b) -> void:
	if meldungen < MAX_MELDUNGEN:
		print("ABWEICHUNG ", ort, ": Godot=", str(a).substr(0, 160), "  JS=", str(b).substr(0, 160))
	meldungen += 1


func _vergleich(a, b, ort: String) -> int:
	if _ist_zahl(a) and _ist_zahl(b):
		var fa := float(a)
		var fb := float(b)
		if absf(fa - fb) <= 1e-9 * maxf(1.0, maxf(absf(fa), absf(fb))):
			return 0
		_melde(ort, a, b)
		return 1
	if a == null and b == null:
		return 0
	if a is Dictionary and b is Dictionary:
		var n := 0
		var keys := {}
		for k in a:
			keys[k] = true
		for k in b:
			keys[k] = true
		for k in keys:
			if k == "snapshot" and a.get(k) == true and b.get(k) is Dictionary:
				continue   # Node has no IndexedDB, there the snapshot is stored in the game state
			n += _vergleich(a.get(k), b.get(k), ort + "." + str(k))
			if n > 3:
				return n
		return n
	if a is Array and b is Array:
		if a.size() != b.size():
			_melde(ort + " (Länge)", a.size(), b.size())
			return 1
		var n := 0
		for i in a.size():
			n += _vergleich(a[i], b[i], ort + "[%d]" % i)
			if n > 3:
				return n
		return n
	if typeof(a) == typeof(b) and a == b:
		return 0
	_melde(ort, a, b)
	return 1
