class_name Speicher
extends RefCounted
## Save game on disk in Godot's binary format, ZSTD-compressed: user://spielstand.dat,
## replays and battle snapshots one by one under user://ablage/<key>.dat.
## Older versions wrote JSON (spielstand.json, ablage/<key>.json); those are read once and converted.
## Settings (language, volume …) stay in user://einstellungen.json (small, readable).

# --testordner=<name>: separate save game for tests (the real one stays untouched)
static var BASIS := _basis()
static var DATEI := BASIS + "spielstand.dat"
static var DATEI_JSON := BASIS + "spielstand.json"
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


## Write a value compressed (atomically: temporary file, then rename).
static func _schreiben(pfad: String, v) -> bool:
	var tmp := pfad + ".neu"
	var f := FileAccess.open_compressed(tmp, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return false
	f.store_var(v)
	f.close()
	return DirAccess.rename_absolute(tmp, pfad) == OK


static func _lesen(pfad: String):
	var f := FileAccess.open_compressed(pfad, FileAccess.READ, FileAccess.COMPRESSION_ZSTD)
	if f == null:
		return null
	var v = f.get_var()
	f.close()
	return wie_json(v)


## The game logic was ported from JavaScript and always ran on data read back from JSON:
## every number a float, every dictionary key a string. The binary format keeps ints and int keys,
## so loaded data is brought into exactly that shape again.
static func wie_json(v):
	match typeof(v):
		TYPE_INT:
			return float(v)
		TYPE_DICTIONARY:
			var d := {}
			for k in v:
				d[str(k) if typeof(k) != TYPE_STRING else k] = wie_json(v[k])
			return d
		TYPE_ARRAY:
			var a := []
			a.resize(v.size())
			for i in v.size():
				a[i] = wie_json(v[i])
			return a
		TYPE_STRING_NAME:
			return str(v)
	return v


static func laden(welt: Welt) -> void:
	DirAccess.make_dir_recursive_absolute(ABLAGE)
	welt.ablage_quelle = func(k: String):
		var p := "%s/%s.dat" % [ABLAGE, k]
		if FileAccess.file_exists(p):
			return _lesen(p)
		# stored by an older version: read the JSON once, keep it as .dat
		var pj := "%s/%s.json" % [ABLAGE, k]
		if not FileAccess.file_exists(pj):
			return null
		var v = JSON.parse_string(FileAccess.get_file_as_string(pj))
		if v != null and _schreiben(p, v):
			DirAccess.remove_absolute(pj)
		return v
	var saved = null
	if FileAccess.file_exists(DATEI):
		saved = _lesen(DATEI)
	elif FileAccess.file_exists(DATEI_JSON):
		# save game of an older version: convert, keep the old file as a backup
		saved = JSON.parse_string(FileAccess.get_file_as_string(DATEI_JSON))
		if saved != null:
			DirAccess.rename_absolute(DATEI_JSON, DATEI_JSON + ".alt")
	welt.laden(saved)
	sichern(welt)


static func sichern(welt: Welt) -> void:
	if welt.S == null:
		return
	if not _schreiben(DATEI, welt.S):
		push_error("Spielstand kann nicht gespeichert werden")
		return
	for k in welt.ablage_neu:
		if welt.ablage.has(k):
			_schreiben("%s/%s.dat" % [ABLAGE, k], welt.ablage[k])
	for k in welt.ablage_weg:
		for endung in [".dat", ".json"]:
			var p := "%s/%s%s" % [ABLAGE, k, endung]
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
