class_name Symbol
extends Control
## Small flat icons drawn from shapes (no image files): solid colour, dark outline.
## Names: hafen, anlagen, admiralstab, seekarte, konstruktion, werft, flotte, forschung, gefecht,
## year, money, steel, sailors, prestige, sound, mute.

const OUT := Color("050a0f")

var art := ""
var farbe := Color("e8b850")


static func neu(name_: String, groesse: float = 20, c: Color = Color("e8b850")) -> Symbol:
	var s := Symbol.new()
	s.art = name_
	s.farbe = c
	s.custom_minimum_size = Vector2(groesse, groesse)
	s.mouse_filter = Control.MOUSE_FILTER_IGNORE
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return s


func setzen(name_: String, c = null) -> void:
	art = name_
	if c != null:
		farbe = c
	queue_redraw()


## Point in the unit square (0..1) → control coordinates (square, centred)
func _p(x: float, y: float) -> Vector2:
	var s := minf(size.x, size.y)
	return Vector2((size.x - s) / 2 + x * s, (size.y - s) / 2 + y * s)


func _poly(pts: Array, c: Color = farbe) -> void:
	var pp := PackedVector2Array()
	for q in pts:
		pp.append(_p(q[0], q[1]))
	draw_colored_polygon(pp, c)
	pp.append(pp[0])
	draw_polyline(pp, OUT, _w(), true)


func _rect(x: float, y: float, w: float, h: float, c: Color = farbe) -> void:
	_poly([[x, y], [x + w, y], [x + w, y + h], [x, y + h]], c)


func _kreis(x: float, y: float, r: float, c: Color = farbe, rand: bool = true) -> void:
	var s := minf(size.x, size.y)
	if rand:
		draw_circle(_p(x, y), r * s + _w() * 0.5, OUT)
	draw_circle(_p(x, y), r * s, c)


func _linie(pts: Array, breite: float, c: Color = farbe) -> void:
	var pp := PackedVector2Array()
	for q in pts:
		pp.append(_p(q[0], q[1]))
	var s := minf(size.x, size.y)
	draw_polyline(pp, OUT, breite * s + _w() * 1.6, true)
	draw_polyline(pp, c, breite * s, true)


func _w() -> float:
	return maxf(1.0, minf(size.x, size.y) / 12.0)


func _draw() -> void:
	var dunkel := farbe.darkened(0.35)
	match art:
		"hafen", "sailors":
			# anchor
			_linie([[0.5, 0.2], [0.5, 0.86]], 0.11)
			_linie([[0.3, 0.36], [0.7, 0.36]], 0.1)
			_linie([[0.16, 0.6], [0.22, 0.76], [0.36, 0.86], [0.5, 0.88], [0.64, 0.86], [0.78, 0.76], [0.84, 0.6]], 0.1)
			_kreis(0.5, 0.14, 0.09, Color(0, 0, 0, 0))
			_kreis(0.5, 0.14, 0.05, farbe, false)
		"anlagen":
			# factory with saw roof and chimney
			_rect(0.66, 0.12, 0.13, 0.5, dunkel)
			_poly([[0.08, 0.9], [0.08, 0.5], [0.3, 0.36], [0.3, 0.5], [0.52, 0.36], [0.52, 0.5], [0.92, 0.5], [0.92, 0.9]])
			_rect(0.18, 0.64, 0.12, 0.12, OUT)
			_rect(0.44, 0.64, 0.12, 0.12, OUT)
			_rect(0.7, 0.64, 0.12, 0.12, OUT)
		"admiralstab":
			# peaked cap with a star
			_poly([[0.12, 0.56], [0.22, 0.3], [0.5, 0.2], [0.78, 0.3], [0.88, 0.56]], dunkel)
			_poly([[0.1, 0.56], [0.9, 0.56], [0.9, 0.68], [0.1, 0.68]])
			_poly([[0.2, 0.68], [0.6, 0.68], [0.5, 0.84], [0.14, 0.8]], OUT.lightened(0.15))
			_stern(0.5, 0.4, 0.13, farbe)
		"seekarte":
			# compass rose
			_poly([[0.5, 0.06], [0.6, 0.4], [0.94, 0.5], [0.6, 0.6], [0.5, 0.94], [0.4, 0.6], [0.06, 0.5], [0.4, 0.4]], dunkel)
			_poly([[0.5, 0.06], [0.6, 0.4], [0.5, 0.5], [0.4, 0.4]])
			_poly([[0.5, 0.94], [0.4, 0.6], [0.5, 0.5], [0.6, 0.6]])
			_kreis(0.5, 0.5, 0.06, Color("e8eef4"))
		"konstruktion":
			# set square and pencil
			_poly([[0.1, 0.9], [0.1, 0.12], [0.86, 0.9]], dunkel)
			_poly([[0.24, 0.76], [0.24, 0.48], [0.52, 0.76]], OUT.lightened(0.15))
			_linie([[0.42, 0.62], [0.86, 0.18]], 0.12)
			_poly([[0.36, 0.68], [0.42, 0.52], [0.52, 0.62]], Color("e8eef4"))
		"werft":
			# crane with hook
			_linie([[0.3, 0.9], [0.3, 0.14]], 0.11, dunkel)
			_linie([[0.14, 0.18], [0.9, 0.18]], 0.1)
			_linie([[0.3, 0.42], [0.56, 0.18]], 0.06, dunkel)
			_linie([[0.76, 0.18], [0.76, 0.56]], 0.04, Color("e8eef4"))
			_linie([[0.68, 0.56], [0.76, 0.66], [0.84, 0.58]], 0.06)
			_rect(0.12, 0.84, 0.4, 0.08, dunkel)
		"flotte", "capital":
			# warship side view
			_poly([[0.04, 0.6], [0.96, 0.6], [0.86, 0.8], [0.14, 0.8]], dunkel)
			_rect(0.3, 0.44, 0.38, 0.16)
			_rect(0.44, 0.26, 0.1, 0.18)
			_rect(0.56, 0.32, 0.08, 0.12)
			_linie([[0.16, 0.52], [0.3, 0.52]], 0.06)
			_linie([[0.68, 0.52], [0.84, 0.52]], 0.06)
		"cruiser":
			_poly([[0.14, 0.62], [0.86, 0.62], [0.78, 0.78], [0.22, 0.78]], dunkel)
			_rect(0.38, 0.48, 0.24, 0.14)
			_rect(0.46, 0.34, 0.08, 0.14)
			_linie([[0.24, 0.56], [0.36, 0.56]], 0.05)
		"dd":
			_poly([[0.24, 0.64], [0.8, 0.64], [0.72, 0.76], [0.3, 0.76]], dunkel)
			_rect(0.44, 0.54, 0.14, 0.1)
			_rect(0.5, 0.44, 0.05, 0.1)
		"forschung":
			# flask
			_poly([[0.4, 0.1], [0.6, 0.1], [0.6, 0.38], [0.88, 0.86], [0.12, 0.86], [0.4, 0.38]], dunkel)
			_poly([[0.28, 0.6], [0.72, 0.6], [0.88, 0.86], [0.12, 0.86]])
			_kreis(0.46, 0.72, 0.05, Color("e8eef4"), false)
			_kreis(0.6, 0.66, 0.035, Color("e8eef4"), false)
		"gefecht", "kampf":
			# crossed guns with a muzzle flash
			_stern(0.5, 0.34, 0.2, Color("ef6a55"))
			_linie([[0.14, 0.86], [0.72, 0.28]], 0.13, dunkel)
			_linie([[0.86, 0.86], [0.28, 0.28]], 0.13)
		"year":
			_rect(0.12, 0.2, 0.76, 0.68, dunkel)
			_rect(0.12, 0.2, 0.76, 0.2)
			_linie([[0.32, 0.1], [0.32, 0.28]], 0.08, Color("e8eef4"))
			_linie([[0.68, 0.1], [0.68, 0.28]], 0.08, Color("e8eef4"))
		"money":
			_kreis(0.5, 0.5, 0.38, dunkel)
			_kreis(0.5, 0.5, 0.27, farbe, false)
		"steel":
			# I-beam
			_poly([[0.1, 0.22], [0.9, 0.22], [0.9, 0.36], [0.6, 0.36], [0.6, 0.64], [0.9, 0.64], [0.9, 0.78], [0.1, 0.78],
				[0.1, 0.64], [0.4, 0.64], [0.4, 0.36], [0.1, 0.36]])
		"prestige":
			_stern(0.5, 0.52, 0.42, farbe)
		"time":
			_kreis(0.5, 0.5, 0.4, Color("e8eef4"))
			_linie([[0.5, 0.5], [0.5, 0.24]], 0.08, OUT)
			_linie([[0.5, 0.5], [0.7, 0.6]], 0.08, OUT)
		"speed":
			_poly([[0.08, 0.2], [0.4, 0.5], [0.08, 0.8], [0.22, 0.8], [0.54, 0.5], [0.22, 0.2]])
			_poly([[0.42, 0.2], [0.74, 0.5], [0.42, 0.8], [0.56, 0.8], [0.88, 0.5], [0.56, 0.2]])
		"disp":
			# weight
			_poly([[0.22, 0.34], [0.78, 0.34], [0.92, 0.9], [0.08, 0.9]])
			_kreis(0.5, 0.2, 0.1, Color(0, 0, 0, 0))
			_rect(0.4, 0.5, 0.2, 0.08, OUT)
		"armour":
			_poly([[0.5, 0.08], [0.88, 0.22], [0.82, 0.6], [0.5, 0.92], [0.18, 0.6], [0.12, 0.22]])
			_poly([[0.5, 0.08], [0.5, 0.92], [0.18, 0.6], [0.12, 0.22]], dunkel)
		"guns":
			# turret with two barrels
			_linie([[0.5, 0.42], [0.94, 0.26]], 0.07)
			_linie([[0.5, 0.56], [0.94, 0.4]], 0.07)
			_poly([[0.08, 0.86], [0.14, 0.4], [0.6, 0.4], [0.7, 0.86]], dunkel)
		"crew":
			_kreis(0.5, 0.3, 0.17)
			_poly([[0.16, 0.92], [0.22, 0.6], [0.5, 0.52], [0.78, 0.6], [0.84, 0.92]], dunkel)
		"hp", "reparatur":
			# wrench
			_linie([[0.2, 0.82], [0.62, 0.4]], 0.13)
			_kreis(0.68, 0.32, 0.2)
			_kreis(0.78, 0.22, 0.09, Color("16283a"), false)
		"ok", "bereit":
			_kreis(0.5, 0.5, 0.42)
			_linie([[0.28, 0.5], [0.44, 0.66], [0.72, 0.34]], 0.1, OUT)
		"lock":
			_linie([[0.32, 0.46], [0.32, 0.28], [0.4, 0.16], [0.6, 0.16], [0.68, 0.28], [0.68, 0.46]], 0.08, dunkel)
			_rect(0.18, 0.44, 0.64, 0.48)
			_rect(0.45, 0.6, 0.1, 0.16, OUT)
		"help":
			_kreis(0.5, 0.5, 0.42, Color(0, 0, 0, 0))
			_kreis(0.5, 0.5, 0.36, farbe, false)
			var f := ThemeDB.fallback_font
			var gr := int(minf(size.x, size.y) * 0.62)
			var w := f.get_string_size("?", HORIZONTAL_ALIGNMENT_LEFT, -1, gr).x
			draw_string(f, _p(0.5, 0.5) + Vector2(-w / 2, gr * 0.36), "?", HORIZONTAL_ALIGNMENT_LEFT, -1, gr, OUT)
		"reserve":
			# moon: mothballed
			_kreis(0.46, 0.5, 0.38)
			_kreis(0.64, 0.38, 0.3, Color("16283a"), false)
		"munition":
			_poly([[0.36, 0.9], [0.36, 0.4], [0.5, 0.1], [0.64, 0.4], [0.64, 0.9]])
			_rect(0.34, 0.74, 0.32, 0.08, dunkel)
		"aktivierung", "umbau", "bau":
			_poly([[0.5, 0.08], [0.88, 0.5], [0.64, 0.5], [0.64, 0.9], [0.36, 0.9], [0.36, 0.5], [0.12, 0.5]])
		"target":
			_kreis(0.5, 0.5, 0.36, Color(0, 0, 0, 0))
			_kreis(0.5, 0.5, 0.3, Color("16283a"), false)
			_kreis(0.5, 0.5, 0.12, farbe)
			_linie([[0.5, 0.04], [0.5, 0.26]], 0.07)
			_linie([[0.5, 0.74], [0.5, 0.96]], 0.07)
			_linie([[0.04, 0.5], [0.26, 0.5]], 0.07)
			_linie([[0.74, 0.5], [0.96, 0.5]], 0.07)
		"eye":
			_poly([[0.06, 0.5], [0.3, 0.26], [0.7, 0.26], [0.94, 0.5], [0.7, 0.74], [0.3, 0.74]], Color("e8eef4"))
			_kreis(0.5, 0.5, 0.16)
			_kreis(0.5, 0.5, 0.06, OUT, false)
		"torpedo":
			_poly([[0.06, 0.42], [0.74, 0.42], [0.92, 0.5], [0.74, 0.58], [0.06, 0.58]])
			_poly([[0.06, 0.3], [0.16, 0.42], [0.16, 0.58], [0.06, 0.7]], dunkel)
		"fire":
			_poly([[0.5, 0.06], [0.74, 0.4], [0.82, 0.66], [0.66, 0.9], [0.34, 0.9], [0.18, 0.66], [0.3, 0.42], [0.4, 0.56]], Color("ef6a55"))
			_poly([[0.5, 0.46], [0.64, 0.68], [0.56, 0.86], [0.44, 0.86], [0.36, 0.7]], Color("f2c14e"))
		"water":
			_poly([[0.5, 0.08], [0.78, 0.5], [0.8, 0.66], [0.66, 0.88], [0.34, 0.88], [0.2, 0.66], [0.22, 0.5]], Color("5fb0ea"))
		"engine":
			# gear
			for i in 8:
				var a := i * PI / 4
				_linie([[0.5 + cos(a) * 0.26, 0.5 + sin(a) * 0.26], [0.5 + cos(a) * 0.42, 0.5 + sin(a) * 0.42]], 0.12)
			_kreis(0.5, 0.5, 0.3)
			_kreis(0.5, 0.5, 0.11, Color("16283a"), false)
		"smoke":
			_kreis(0.34, 0.6, 0.2, Color("9fb4c8"))
			_kreis(0.6, 0.42, 0.24, Color("c9d4de"))
			_kreis(0.7, 0.68, 0.16, Color("9fb4c8"))
		"play":
			_poly([[0.26, 0.16], [0.84, 0.5], [0.26, 0.84]])
		"pause":
			_rect(0.24, 0.18, 0.18, 0.64)
			_rect(0.58, 0.18, 0.18, 0.64)
		"restart":
			_rect(0.16, 0.18, 0.12, 0.64)
			_poly([[0.84, 0.18], [0.84, 0.82], [0.32, 0.5]])
		"sound", "mute":
			_poly([[0.1, 0.38], [0.3, 0.38], [0.54, 0.16], [0.54, 0.84], [0.3, 0.62], [0.1, 0.62]])
			if art == "sound":
				_linie([[0.68, 0.36], [0.74, 0.5], [0.68, 0.64]], 0.06)
				_linie([[0.8, 0.24], [0.9, 0.5], [0.8, 0.76]], 0.06)
			else:
				_linie([[0.66, 0.34], [0.9, 0.66]], 0.07, Color("ef6a55"))
				_linie([[0.9, 0.34], [0.66, 0.66]], 0.07, Color("ef6a55"))


func _stern(x: float, y: float, r: float, c: Color) -> void:
	var pts := []
	for i in 10:
		var a := -PI / 2 + i * PI / 5
		var rr := r if i % 2 == 0 else r * 0.45
		pts.append([x + cos(a) * rr, y + sin(a) * rr])
	_poly(pts, c)
