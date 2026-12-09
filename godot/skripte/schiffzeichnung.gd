class_name Schiffzeichnung
extends RefCounted
## Drawing routines like shipdraw.js: side view (design) and top view (battle) for a CanvasItem.

const T = preload("res://skripte/sprache.gd")


static func superstructure_span(s: Dictionary) -> Array:
	var fore := []
	var aft := []
	for t in s.turrets:
		if t.arc == "fore":
			fore.append(t.pos)
		elif t.arc == "aft":
			aft.append(t.pos)
	var a: float = (fore.max() if fore.size() else 0.15) + 0.07
	var b: float = (aft.min() if aft.size() else 0.85) - 0.07
	return [a, maxf(a + 0.1, b)]


static func funnel_count(s: Dictionary) -> int:
	if s.hull == "dd":
		return 2 if s.shp > 40000 else 1
	return 2 if s.shp > 30000 else 1


static func _quad(p0: Vector2, c: Vector2, p1: Vector2, n: int = 8) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in range(1, n + 1):
		var t := float(i) / n
		out.append(p0.lerp(c, t).lerp(c.lerp(p1, t), t))
	return out


static func side_view(ci: CanvasItem, size: Vector2, s, show_armor: bool = false, font: Font = null) -> void:
	var W := size.x
	var H := size.y
	var wl := H * 0.66
	# flat bands instead of gradients: sky, horizon, sea
	ci.draw_rect(Rect2(0, 0, W, wl), Color("2a4a6a"))
	ci.draw_rect(Rect2(0, wl * 0.55, W, wl * 0.45), Color("36597c"))
	ci.draw_rect(Rect2(0, wl * 0.85, W, wl * 0.15), Color("4a7298"))
	ci.draw_rect(Rect2(0, wl, W, H - wl), Color("1c4e74"))
	ci.draw_rect(Rect2(0, wl + (H - wl) * 0.4, W, (H - wl) * 0.6), Color("153c5c"))
	ci.draw_line(Vector2(0, wl), Vector2(W, wl), Color("8fc0e6"), 2.0)
	if not (s is Dictionary):
		return
	var margin := 26.0
	# Scale: full length, but at most so large that bridge and mast fit into the picture
	var m: float = minf((W - margin * 2) / s.length, wl * 0.85 / (0.19 * s.length + 12))
	var lpx: float = m * s.length
	var bow_x: float = W / 2 + lpx / 2
	var X := func(pos: float) -> float: return bow_x - pos * lpx
	var fb: float = (3 + s.length * 0.04) * m
	var dr: float = (2 + s.length * 0.035) * m
	var sheer := fb * 0.4
	var deck_at := func(pos: float) -> float: return wl - fb - sheer * pow(1 - pos, 4) - fb * 0.08 * pow(pos, 6)

	# Hull
	var pts := PackedVector2Array()
	var p := 1.0
	while p >= -0.0001:
		pts.append(Vector2(X.call(p), deck_at.call(p)))
		p -= 0.02
	pts.append(Vector2(X.call(0) + 3, deck_at.call(0) - 1))
	pts.append_array(_quad(pts[pts.size() - 1], Vector2(X.call(0.01), wl + dr * 0.3), Vector2(X.call(0.06), wl + dr)))
	pts.append(Vector2(X.call(0.9), wl + dr))
	pts.append_array(_quad(pts[pts.size() - 1], Vector2(X.call(0.99), wl + dr * 0.6), Vector2(X.call(1), wl - fb * 0.15)))
	# grey above water, red below: two polygons, cut at the waterline
	var ueber := Geometry2D.clip_polygons(pts, PackedVector2Array([Vector2(-10, wl), Vector2(W + 10, wl), Vector2(W + 10, H + 10), Vector2(-10, H + 10)]))
	var unter := Geometry2D.intersect_polygons(pts, PackedVector2Array([Vector2(-10, wl), Vector2(W + 10, wl), Vector2(W + 10, H + 10), Vector2(-10, H + 10)]))
	for poly in ueber:
		ci.draw_colored_polygon(poly, Color("5d6f80"))
	for poly in unter:
		ci.draw_colored_polygon(poly, Color("9a3a30"))
	if show_armor and s.belt > 0:
		var bh: float = (2 + s.length / 45) * m
		var x0: float = X.call(0.8)
		ci.draw_rect(Rect2(x0, wl - bh * 0.6, X.call(0.2) - x0, bh), Color(150 / 255.0, 170 / 255.0, 190 / 255.0, 0.25 + minf(1, s.belt / 400.0) * 0.6))
	p = 0.08
	while p < 0.95:
		ci.draw_rect(Rect2(X.call(p), deck_at.call(p) + fb * 0.3, 1.2, 1.2), Color(220 / 255.0, 230 / 255.0, 240 / 255.0, 0.35))
		p += 0.035
	var umriss := pts.duplicate()
	umriss.append(pts[0])
	ci.draw_polyline(umriss, UMRISS, 2.0, true)

	# Superstructure
	var span := superstructure_span(s)
	var a: float = span[0]
	var b: float = span[1]
	var has_mid := false
	for t in s.turrets:
		if t.arc == "mid":
			has_mid = true
	var blocks := [[a, 0.46], [0.58, b]] if has_mid else [[a, b]]
	var house_h: float = maxf(3, s.length * 0.018) * m
	for bl in blocks:
		if bl[1] <= bl[0]:
			continue
		var x2: float = X.call(bl[1])
		var hr := Rect2(x2, deck_at.call(bl[0]) - house_h, X.call(bl[0]) - x2, house_h + 1)
		ci.draw_rect(hr, Color("b9c5cf"))
		ci.draw_rect(Rect2(hr.position, Vector2(hr.size.x, maxf(1, hr.size.y * 0.25))), Color("d6dee5"))
		ci.draw_rect(hr, UMRISS, false, 2.0)
	var tower_h: float = maxf(6, s.length * 0.06) * m
	var tower_w: float = maxf(4, s.length * 0.03) * m
	var tx: float = X.call(a + 0.02)
	var top: float = deck_at.call(a) - house_h - tower_h
	ci.draw_line(Vector2(tx - tower_w / 2, top), Vector2(tx - tower_w / 2, top - s.length * 0.05 * m), UMRISS, maxf(1, 0.6 * m) + 2)
	ci.draw_line(Vector2(tx - tower_w / 2, top), Vector2(tx - tower_w / 2, top - s.length * 0.05 * m), Color("b9c5cf"), maxf(1, 0.6 * m))
	var turm := Rect2(tx - tower_w, top, tower_w, tower_h)
	ci.draw_rect(turm, Color("c9d3dc"))
	ci.draw_rect(turm, UMRISS, false, 2.0)
	var dach := Rect2(tx - tower_w * 1.3, top - 2 * m, tower_w * 1.6, 2.5 * m)
	ci.draw_rect(dach, Color("dfe6ec"))
	ci.draw_rect(Rect2(dach.position.x + dach.size.x * 0.15, dach.position.y + dach.size.y * 0.35, dach.size.x * 0.7, maxf(1, dach.size.y * 0.3)), Color("1d2a36"))
	ci.draw_rect(dach, UMRISS, false, 2.0)
	# Funnels
	var nf := funnel_count(s)
	var fw: float = maxf(3, s.length * 0.022) * m
	var fh: float = maxf(5, s.length * 0.05) * m
	var f_start: float = 0.38 if has_mid else a + (b - a) * 0.35
	var f_end: float = 0.43 if has_mid else a + (b - a) * 0.7
	for i in nf:
		var pp: float = (f_start + f_end) / 2 if nf == 1 else f_start + (f_end - f_start) * i / (nf - 1)
		var y0: float = deck_at.call(pp) - house_h
		var xp: float = X.call(pp)
		var schlot := PackedVector2Array([Vector2(xp - fw / 2, y0), Vector2(xp - fw / 2 + fw * 0.15, y0 - fh),
			Vector2(xp + fw / 2 + fw * 0.15, y0 - fh), Vector2(xp + fw / 2, y0)])
		ci.draw_colored_polygon(schlot, Color("a3b0bb"))
		ci.draw_rect(Rect2(xp - fw / 2 + fw * 0.12, y0 - fh * 0.62, fw, fh * 0.12), Color("7d8b97"))
		ci.draw_rect(Rect2(xp - fw / 2 + fw * 0.15, y0 - fh, fw, fh * 0.16), Color("1b1f24"))
		var su := schlot.duplicate()
		su.append(schlot[0])
		ci.draw_polyline(su, UMRISS, 2.0, true)
	# Secondary armament
	var sec_per_side := int(ceil(float(s.get("sec_count", 0) if s.get("sec_count") else 0) / 2.0))
	if sec_per_side and s.get("sec"):
		var sw: float = maxf(2.5, s.sec.cal * 0.028) * m
		for i in sec_per_side:
			var pp: float = a + 0.02 + (b - a - 0.04) * (0.5 if sec_per_side == 1 else float(i) / (sec_per_side - 1))
			var y: float = deck_at.call(pp) - house_h * (1.0 if i % 2 else 0.15)
			_gun(ci, X.call(pp), y, sw, sw * 0.5, s.sec.cal * 0.04 * m, 1, pp < 0.5, Color("8c97a1"))
	if s.get("torps"):
		var mounts := int(ceil(s.torps / 4.0))
		for i in mounts:
			var pp: float = b - 0.02 - i * 0.05
			ci.draw_rect(Rect2(X.call(pp) - 3 * m, deck_at.call(pp) - 1.6 * m, 7 * m, 1.6 * m), Color("39424a"))
	for t in s.turrets:
		var tw: float = maxf(4, s.main.cal * 0.03) * m
		var th := tw * 0.42
		var base: float = deck_at.call(t.pos) - (house_h * 1.1 if t.superfiring else 0.0)
		if t.superfiring:
			var bar := Rect2(X.call(t.pos) - tw * 0.35, base, tw * 0.7, deck_at.call(t.pos) - base)
			ci.draw_rect(bar, Color("7d8b97"))
			ci.draw_rect(bar, UMRISS, false, 2.0)
		_gun(ci, X.call(t.pos), base, tw, th, s.main.cal * 0.045 * m, int(s.main_barrels), t.arc != "aft", Color("b9c5cf"))
	# Scale and dimensions
	var scale_m := 50 if s.length > 150 else 20
	var lc := Color(1, 1, 1, 0.6)
	margin = W / 2 - lpx / 2
	ci.draw_line(Vector2(margin, H - 14), Vector2(margin + scale_m * m, H - 14), lc)
	ci.draw_line(Vector2(margin, H - 18), Vector2(margin, H - 10), lc)
	ci.draw_line(Vector2(margin + scale_m * m, H - 18), Vector2(margin + scale_m * m, H - 10), lc)
	if font:
		ci.draw_string(font, Vector2(margin + scale_m * m + 6, H - 10), "%d m" % scale_m, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1, 1, 1, 0.7))
		var dims := "%s · %s m × %s m" % [T.t("hull." + s.hull), T.fmt_frei(s.length), T.fmt_frei(s.beam)]
		ci.draw_string(font, Vector2(0, 18), dims, HORIZONTAL_ALIGNMENT_RIGHT, W - margin, 11, Color(1, 1, 1, 0.7))


static func _verlauf(ci: CanvasItem, r: Rect2, oben: Color, unten: Color) -> void:
	ci.draw_polygon(PackedVector2Array([r.position, r.position + Vector2(r.size.x, 0), r.end, r.position + Vector2(0, r.size.y)]),
		PackedColorArray([oben, oben, unten, unten]))


static func _gun(ci: CanvasItem, x: float, y_base: float, w: float, h: float, barrel_len: float, barrels: int, forward: bool, color: Color) -> void:
	var dir := 1.0 if forward else -1.0
	var dicke := maxf(1, h * 0.18)
	for i in barrels:
		var y := y_base - h * 0.55 + (i - (barrels - 1) / 2.0) * maxf(0.6, h * 0.08)
		ci.draw_line(Vector2(x + dir * w * 0.3, y), Vector2(x + dir * (w * 0.3 + barrel_len + 1), y - barrel_len * 0.04), UMRISS, dicke + 2)
		ci.draw_line(Vector2(x + dir * w * 0.3, y), Vector2(x + dir * (w * 0.3 + barrel_len), y - barrel_len * 0.04), Color("6d7a86"), dicke)
	var x0 := x - w / 2
	var y0 := y_base - h
	var haube := PackedVector2Array([Vector2(x0, y_base), Vector2(x0 + (0.0 if forward else w * 0.15), y0),
		Vector2(x0 + w - (w * 0.15 if forward else 0.0), y0), Vector2(x0 + w, y_base)])
	ci.draw_colored_polygon(haube, color)
	var hu := haube.duplicate()
	hu.append(haube[0])
	ci.draw_polyline(hu, UMRISS, 1.5, true)


const UMRISS := Color("071018")
static var _einheit := PackedVector2Array()
static var _scheibe: ImageTexture = null


## Filled circle as one textured quad: much cheaper than draw_circle when there are hundreds per frame
static func kreis(ci: CanvasItem, c: Vector2, r: float, farbe: Color) -> void:
	if _scheibe == null:
		var n := 64
		var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
		for y in n:
			for x in n:
				var d := Vector2(x + 0.5 - n / 2.0, y + 0.5 - n / 2.0).length()
				img.set_pixel(x, y, Color(1, 1, 1, clampf(n / 2.0 - d, 0.0, 1.0)))
		_scheibe = ImageTexture.create_from_image(img)
	ci.draw_texture_rect(_scheibe, Rect2(c.x - r, c.y - r, r * 2, r * 2), false, farbe)


## Top view: the transform already sits at the ship's centre, rotated to the course (bow = +x).
## Flat style: solid colours, dark outlines, a wooden deck inset, outlined turrets and funnels.
## colors: hull, deck, house, turret, alpha; v = speed in m/s for the bow wave.
static func top_ship(ci: CanvasItem, sh: Dictionary, px: float, colors: Dictionary, v: float = 0.0) -> void:
	var L: float = sh.L * px
	var B: float = maxf(sh.B * px, L * 0.19)
	var al: float = colors.get("alpha", 1.0)
	var um := Color(UMRISS, al)
	var rand := clampf(L * 0.03, 1.2, 2.5)
	# small on screen: leave out details that cannot be seen anyway (shadow, seams, barrel outlines, highlights)
	var fein := L >= 75.0
	if v > 0.5:
		# bow wave: two short curved lines along the bow, longer at high speed
		var wl := clampf(v * 0.04, 0.3, 1.0) * L * 0.3
		var gisch := Color(0.9, 0.96, 1, 0.55 * al)
		var spitze := Vector2(L / 2 + 1, 0)
		ci.draw_polyline(PackedVector2Array([spitze, Vector2(L / 2 - wl * 0.45, -B * 0.52), Vector2(L / 2 - wl, -B * 0.62 - wl * 0.2)]), gisch, rand)
		ci.draw_polyline(PackedVector2Array([spitze, Vector2(L / 2 - wl * 0.45, B * 0.52), Vector2(L / 2 - wl, B * 0.62 + wl * 0.2)]), gisch, rand)
	# the hull shape is computed once for 1 × 1 and only scaled here
	if _einheit.is_empty():
		_einheit = _rumpf(1, 1)
	var pts: PackedVector2Array = Transform2D(0, Vector2(L, B), 0, Vector2.ZERO) * _einheit
	if fein:
		ci.draw_colored_polygon(Transform2D(0, Vector2(L, B), 0, Vector2(0, B * 0.18)) * _einheit, Color(0, 0, 0, 0.28 * al))
	ci.draw_colored_polygon(pts, Color(colors.hull, al))
	ci.draw_colored_polygon(Transform2D(0, Vector2(L * 0.9, B * 0.72), 0, Vector2.ZERO) * _einheit, Color(colors.deck, al))
	if fein:
		var fuge := Color(colors.deck.darkened(0.22), al)
		for i in [-1, 1]:
			ci.draw_line(Vector2(-L * 0.42, i * B * 0.17), Vector2(L * 0.3, i * B * 0.17), fuge, 1.0)
	var umriss := pts.duplicate()
	umriss.append(pts[0])
	ci.draw_polyline(umriss, um, rand, true)
	var st: Dictionary = sh.stats
	var span := superstructure_span(st)
	var a: float = span[0]
	var b: float = span[1]
	var haus := Rect2((0.5 - b) * L, -B * 0.24, (b - a) * L, B * 0.48)
	ci.draw_rect(haus, Color(colors.house, al))
	ci.draw_rect(haus, um, false, rand * 0.8)
	var bruecke := Rect2((0.5 - a) * L - B * 0.5, -B * 0.3, B * 0.5, B * 0.6)
	ci.draw_rect(bruecke, Color(colors.house.lightened(0.18), al))
	ci.draw_rect(bruecke, um, false, rand * 0.8)
	var nf := funnel_count(st)
	var fr := maxf(1.2, B * 0.15)
	for i in nf:
		var pp: float = a + (b - a) * (0.5 if nf == 1 else 0.35 + 0.35 * i / (nf - 1))
		var fp := Vector2((0.5 - pp) * L, 0)
		kreis(ci, fp, fr + rand * 0.6, um)
		kreis(ci, fp, fr, Color(colors.house.darkened(0.25), al))
		if fein:
			kreis(ci, fp, fr * 0.55, Color(0.08, 0.08, 0.09, al))
	var r := minf(B * 0.4, maxf(B * 0.22, st.main.cal * 0.016 * px))
	var barrel_len: float = maxf(st.main.cal * 0.045 * px, r * 1.9)
	var dicke := maxf(1.2, r * 0.3)
	for t in sh.turrets:
		var x: float = (0.5 - t.pos) * L
		var rot := Transform2D(t.angle, Vector2(x, 0))
		var n := int(st.main_barrels)
		var farbe: Color = Color("8a3a30") if t.disabled else colors.turret
		if fein:
			for i in n:
				var off := (i - (n - 1) / 2.0) * r * 0.45
				ci.draw_line(rot * Vector2(r * 0.4, off), rot * Vector2(r * 0.5 + barrel_len, off), um, dicke + 1.6)
		for i in n:
			var off := (i - (n - 1) / 2.0) * r * 0.45
			ci.draw_line(rot * Vector2(r * 0.4, off), rot * Vector2(r * 0.5 + barrel_len - 0.8, off), Color(farbe.darkened(0.2), al), dicke)
		kreis(ci, Vector2(x, 0), r + rand * 0.7, um)
		kreis(ci, Vector2(x, 0), r, Color(farbe, al))
		if fein:
			kreis(ci, Vector2(x, 0) + Vector2(-r * 0.25, -r * 0.25), r * 0.4, Color(farbe.lightened(0.2), al))


## Hull outline, bow = +x: pointed bow, rounded stern
static func _rumpf(L: float, B: float) -> PackedVector2Array:
	var pts := PackedVector2Array([Vector2(L / 2, 0)])
	pts.append_array(_quad(Vector2(L / 2, 0), Vector2(L * 0.28, B / 2), Vector2(L * 0.1, B / 2), 6))
	pts.append(Vector2(-L * 0.36, B / 2))
	pts.append_array(_quad(Vector2(-L * 0.36, B / 2), Vector2(-L / 2, B * 0.48), Vector2(-L / 2, 0), 5))
	pts.append_array(_quad(Vector2(-L / 2, 0), Vector2(-L / 2, -B * 0.48), Vector2(-L * 0.36, -B / 2), 5))
	pts.append(Vector2(L * 0.1, -B / 2))
	pts.append_array(_quad(Vector2(L * 0.1, -B / 2), Vector2(L * 0.28, -B / 2), Vector2(L / 2, 0), 6))
	return pts


static func battery(ci: CanvasItem, s: Dictionary, px: float) -> void:
	var L: float = s.L * px
	var B: float = s.B * px
	ci.draw_rect(Rect2(-L / 2 + 2, -B / 2 + 3, L, B), Color(0, 0, 0, 0.3))
	ci.draw_rect(Rect2(-L / 2, -B / 2, L, B), Color("8a8778"))
	ci.draw_rect(Rect2(-L / 2 + B * 0.12, -B / 2 + B * 0.12, L - B * 0.24, B * 0.76), Color("9d9a89"))
	ci.draw_rect(Rect2(-L / 2, -B / 2, L, B), UMRISS, false, 2.0)
	for t in s.turrets:
		var ty: float = (t.pos - 0.5) * B * 1.2
		kreis(ci, Vector2(0, ty), maxf(2.5, B * 0.22) + 1.5, UMRISS)
		kreis(ci, Vector2(0, ty), maxf(2.5, B * 0.22), Color("3a3a38") if t.disabled else Color("6b655c"))
		if t.disabled:
			continue
		for off in [-0.07, 0.07]:
			var an: float = t.angle
			ci.draw_line(Vector2(-sin(an) * off * B, ty + cos(an) * off * B),
				Vector2(cos(an) * L * 0.45 - sin(an) * off * B, ty + sin(an) * L * 0.45 + cos(an) * off * B), Color("2b2a28"), maxf(1, B * 0.06))
