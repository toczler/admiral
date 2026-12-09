extends SceneTree
## Speed of the battle computation: computes the first steps of a reference battle and compares
## with the reference along the way. Usage: godot --headless --path godot --script res://skripte/gefecht_bench.gd -- fleet 3000

var saat := 0


func _zufall() -> float:
	var r := Rng.mulberry(saat)
	saat = r[0]
	return r[1]


func _initialize() -> void:
	Sprache.laden("de")
	var args := OS.get_cmdline_user_args()
	var art: String = args[0] if args.size() else "fleet"
	var n: int = int(args[1]) if args.size() > 1 else 3000
	var faelle: Array = JSON.parse_string(FileAccess.get_file_as_string("res://testdaten/gefecht_faelle.json"))
	for fall in faelle:
		if fall.art != art:
			continue
		saat = int(fall.saat)
		var g := Gefecht.new(fall.data.duplicate(true), _zufall)
		g.start_fight()
		var t0 := Time.get_ticks_usec()
		var abw := 0.0
		for i in n:
			g.step(0.1)
			if (i + 1) % 100 == 0 and (i + 1) / 100 < fall.frames.size():
				var fr: Dictionary = fall.frames[(i + 1) / 100]
				for k in g.ships.size():
					abw = maxf(abw, absf(g.ships[k].x - fr.s[k][0]) + absf(g.ships[k].hp - fr.s[k][3]))
			if g.ended:
				break
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		print("%s: %d Schiffe, %d Schritte in %d ms = %d Schritte/s, Abweichung %s" % [art, g.ships.size(), n, ms, n / ms * 1000, abw])
		break
	quit(0)
