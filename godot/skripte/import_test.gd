extends SceneTree
## Imports a backup file from the browser game. Usage: godot --headless --path godot --script res://skripte/import_test.gd -- <file>

func _initialize() -> void:
	Sprache.laden("de")
	var w := Welt.new()
	var r := w.import_save(FileAccess.get_file_as_string(OS.get_cmdline_user_args()[0]))
	print("Import: ", r)
	var fehler := 0
	for p in ["state", "config", "battles", "missions/refresh"]:
		var e := w.handle(p)
		if e.has("_fehler"):
			print(p, ": ", e._fehler)
			fehler += 1
	var st := w.handle("state")
	print("Nation %s, %d Schiffe, %d Missionen, Jahr %d, Geld %d" % [w.S.player.nation, st.ships.size(), st.missions.size(), st.era.year, st.player.money])
	var b := w.handle("battles")
	if b.battles.size():
		var rep := w.handle("battle/report", {"id": b.battles[0].id})
		print("Bericht: ", rep.get("_fehler", rep.result.title))
	quit(fehler)
