class_name Speicher
extends RefCounted
## Save game on disk (instead of IndexedDB): user://spielstand.json in the browser's format,
## replays and battle snapshots one by one under user://ablage/<key>.json.
## Settings (language, volume …) in user://einstellungen.json.

# --testordner=<name>: separate save game for tests (the real one stays untouched)
static var BASIS := _basis()
static var DATEI := BASIS + "spielstand.json"
static var ABLAGE := BASIS + "ablage"
static var EINSTELLUNGEN := BASIS + "einstellungen.json"


static func _basis() -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--testordner="):
			var b := "user://test-%s/" % a.split("=")[1].validate_filename()
			DirAccess.make_dir_recursive_absolute(b)
			return b
	return "user://"

static var _einst := {}


static func laden(welt: Welt) -> void:
	DirAccess.make_dir_recursive_absolute(ABLAGE)
	welt.ablage_quelle = func(k: String):
		var p := "%s/%s.json" % [ABLAGE, k]
		if not FileAccess.file_exists(p):
			return null
		return JSON.parse_string(FileAccess.get_file_as_string(p))
	var saved = null
	if FileAccess.file_exists(DATEI):
		saved = JSON.parse_string(FileAccess.get_file_as_string(DATEI))
	welt.laden(saved)
	sichern(welt)


static func sichern(welt: Welt) -> void:
	if welt.S == null:
		return
	var tmp := DATEI + ".neu"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_error("Spielstand kann nicht gespeichert werden")
		return
	f.store_string(JSON.stringify(welt.S))
	f.close()
	DirAccess.rename_absolute(tmp, DATEI)
	for k in welt.ablage_neu:
		if welt.ablage.has(k):
			var a := FileAccess.open("%s/%s.json" % [ABLAGE, k], FileAccess.WRITE)
			if a:
				a.store_string(JSON.stringify(welt.ablage[k]))
				a.close()
	for k in welt.ablage_weg:
		var p := "%s/%s.json" % [ABLAGE, k]
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)
	welt.ablage_neu.clear()
	welt.ablage_weg.clear()
	# do not keep snapshots in memory forever
	for k in welt.ablage.keys():
		if str(k).begins_with("replay-"):
			welt.ablage.erase(k)
	welt.geaendert = false


## new game: remove old storage files
static func ablage_leeren() -> void:
	var d := DirAccess.open(ABLAGE)
	if d == null:
		return
	for n in d.get_files():
		d.remove(n)


static func einst(k: String, def = null):
	if _einst.is_empty() and FileAccess.file_exists(EINSTELLUNGEN):
		var v = JSON.parse_string(FileAccess.get_file_as_string(EINSTELLUNGEN))
		_einst = v if v is Dictionary else {}
		if _einst.is_empty():
			_einst = {"_": 1}
	return _einst.get(k, def)


static func einst_setzen(k: String, v) -> void:
	einst("_")
	_einst[k] = v
	var f := FileAccess.open(EINSTELLUNGEN, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(_einst))
