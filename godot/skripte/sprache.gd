class_name Sprache
extends RefCounted
## Texts in German and English (like i18n.js in the browser game).
## t("key", {name = value}) fills in the placeholder {name}. If an English text is missing, the German one is used;
## if that is missing too, the key appears. Fixed data texts (sea areas, research …) are German in the code
## and are translated via tx(): lang-en.json contains "x.<German text>".

static var _de: Dictionary = {}
static var _en: Dictionary = {}
static var lang: String = "de"

# Texts that only the Godot version has (not in the browser game's language files)
const NUR_GODOT := {
	"de": {"ui.size.tip": "Größe der Oberfläche (85–130 %)"},
	"en": {"ui.size.tip": "Interface size (85–130 %)"},
}


static func laden(sprache: String = "de") -> void:
	if _de.is_empty():
		_de = _lies("res://daten/lang-de.json")
		_en = _lies("res://daten/lang-en.json")
		_de.merge(NUR_GODOT.de)
		_en.merge(NUR_GODOT.en)
	lang = sprache if sprache in ["de", "en"] else "de"


static func _lies(pfad: String) -> Dictionary:
	var f := FileAccess.open(pfad, FileAccess.READ)
	if f == null:
		push_error("Language file missing: " + pfad)
		return {}
	var d = JSON.parse_string(f.get_as_text())
	return d if d is Dictionary else {}


static func locale() -> String:
	return "en-GB" if lang == "en" else "de-DE"


static func t(key: String, params = null) -> String:
	if _de.is_empty():
		laden(lang)
	var dict := _en if lang == "en" else _de
	var s: String = str(dict.get(key, _de.get(key, key)))
	if params is Dictionary and not params.is_empty():
		s = _einsetzen(s, params)
	return s


# replace {name} with values; unknown placeholders stay as they are
static func _einsetzen(s: String, params: Dictionary) -> String:
	var out := ""
	var i := 0
	var n := s.length()
	while i < n:
		var c := s[i]
		if c == "{":
			var j := s.find("}", i + 1)
			if j > i + 1:
				var name := s.substr(i + 1, j - i - 1)
				if _ist_wort(name):
					if params.has(name) and params[name] != null:
						out += js_str(params[name])
					else:
						out += s.substr(i, j - i + 1)
					i = j + 1
					continue
		out += c
		i += 1
	return out


static func _ist_wort(w: String) -> bool:
	for ch in w:
		if not (ch == "_" or (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9")):
			return false
	return true


## Value like JavaScript's String(): whole numbers without ".0"
static func js_str(v) -> String:
	if v is float:
		if is_nan(v):
			return "NaN"
		if v == floorf(v) and absf(v) < 1e15:
			return str(int(v))
		return _kurz(v)
	if v is bool:
		return "true" if v else "false"
	return str(v)


# shortest form that reproduces the number exactly (like JS)
static func _kurz(v: float) -> String:
	for stellen in range(1, 18):
		var s := String.num(v, stellen)
		if s.to_float() == v:
			return s
	return String.num(v, 17)


static func tx(text) -> String:
	if text == null:
		return ""
	if lang == "de":
		return js_str(text)
	return str(_en.get("x." + js_str(text), js_str(text)))


## stored message from key and values; a value can be {k, p} or {x}
static func render(k: String, p = null) -> String:
	if not (p is Dictionary):
		return t(k)
	var out := {}
	for name in p:
		var v = p[name]
		if v is Dictionary and not v.is_empty():
			out[name] = render(v.k, v.get("p")) if v.get("k") else tx(v.get("x"))
		elif v is Dictionary:
			out[name] = tx(null)
		else:
			out[name] = v
	return t(k, out)


## Number with thousands dots (de) or commas (en), like toLocaleString
static func fmt(n, digits: int = 0) -> String:
	var x := float(n)
	var neg := x < 0
	x = absf(x)
	var ganz: int
	var rest := ""
	if digits > 0:
		var faktor := pow(10.0, digits)
		var gerundet := floorf(x * faktor + 0.5)
		ganz = int(gerundet / faktor)
		var nach := int(gerundet - ganz * faktor)
		rest = str(nach).pad_zeros(digits)
	else:
		ganz = int(floorf(x + 0.5))
	var tsep := "," if lang == "en" else "."
	var dsep := "." if lang == "en" else ","
	var s := str(ganz)
	var gruppen := ""
	while s.length() > 3:
		gruppen = tsep + s.substr(s.length() - 3) + gruppen
		s = s.substr(0, s.length() - 3)
	s += gruppen
	if digits > 0:
		s += dsep + rest
	if neg and (ganz > 0 or (rest != "" and int(rest) > 0)):
		s = "-" + s
	return s


## Number like toLocaleString without fixed decimals (at most 3, e.g. 20.3)
static func fmt_frei(n) -> String:
	var x := float(n)
	for d in range(0, 4):
		var f := pow(10.0, d)
		if absf(roundf(x * f) / f - x) < 1e-9:
			return fmt(x, d)
	return fmt(x, 3)
