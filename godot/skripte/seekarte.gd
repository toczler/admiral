class_name Seekarte
extends Control
## Campaign map like campaign.js: sea areas with influence, connections, reported enemy forces.

signal mission_gewaehlt(id)

var cfg: Dictionary
var st: Dictionary
var _treffer := []   # [centre, radius, mission ID]


func setzen(config: Dictionary, state: Dictionary) -> void:
	cfg = config
	st = state
	custom_minimum_size = Vector2(500, 430)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mouse_filter = Control.MOUSE_FILTER_STOP
	queue_redraw()


static func mix(a: Color, b: Color, t: float) -> Color:
	return a.lerp(b, clampf(t, 0, 1))


func _gui_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
		for t in _treffer:
			if e.position.distance_to(t[0]) <= t[1]:
				mission_gewaehlt.emit(t[2])
				return
	if e is InputEventMouseMotion:
		var ueber := false
		for t in _treffer:
			if e.position.distance_to(t[0]) <= t[1]:
				ueber = true
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if ueber else Control.CURSOR_ARROW


func _draw() -> void:
	if cfg.is_empty():
		return
	# Aspect ratio 1000 × 620 as in the browser
	var k := minf(size.x / 1000.0, size.y / 620.0)
	var o := Vector2((size.x - 1000 * k) / 2, 0)
	var P := func(x, y) -> Vector2: return o + Vector2(x, y) * k
	var th: Dictionary = cfg.nation.theatre
	var sea0 := Color("#" + th.sea[0])
	var sea1 := Color("#" + th.sea[1])
	draw_polygon(PackedVector2Array([P.call(0, 0), P.call(1000, 0), P.call(1000, 620), P.call(0, 620)]), PackedColorArray([sea0, sea0, sea1, sea1]))
	var gx := 0
	while gx <= 1000:
		draw_line(P.call(gx, 0), P.call(gx, 620), Color(1, 1, 1, 0.05))
		gx += 50
	var gy := 0
	while gy <= 620:
		draw_line(P.call(0, gy), P.call(1000, gy), Color(1, 1, 1, 0.05))
		gy += 50
	var regions: Dictionary = cfg.regions
	var ctrl: Dictionary = st.regions
	var thr: float = cfg.control_threshold
	var mission_at := {}
	for m in st.missions:
		if m.get("region") and (not mission_at.has(m.region) or m.get("defense")):
			mission_at[m.region] = m
	var edges := {}
	for kk in regions:
		var r: Dictionary = regions[kk]
		for n in r.nb:
			var key := [kk, n]
			key.sort()
			var ks := "-".join(key)
			if edges.has(ks) or not regions.has(n):
				continue
			edges[ks] = true
			draw_line(P.call(r.x, r.y), P.call(regions[n].x, regions[n].y), Color(208 / 255.0, 171 / 255.0, 92 / 255.0, 0.35), 2)
	_treffer.clear()
	var font := get_theme_default_font()
	for kk in regions:
		var r: Dictionary = regions[kk]
		var c: float = ctrl.get(kk, 0)
		var p: Vector2 = P.call(r.x, r.y)
		var fill := mix(Color("a8504a"), Color("4f8fc9"), c / 100.0)
		draw_circle(p, 38 * k, fill)
		draw_arc(p, 38 * k, 0, TAU, 40, UI.BRASS if c >= thr else Color(1, 1, 1, 0.25), 3 if c >= thr else 1.5, true)
		var fs := int(maxf(10, 15 * k))
		if r.get("home") == "player":
			draw_string(font, p + Vector2(-20 * k, 8 * k), "⚓", HORIZONTAL_ALIGNMENT_CENTER, 40 * k, int(maxf(12, 26 * k)))
		elif r.get("home") == "enemy":
			draw_string(font, p + Vector2(-20 * k, 8 * k), "⚑", HORIZONTAL_ALIGNMENT_CENTER, 40 * k, int(maxf(12, 26 * k)))
		else:
			draw_string(font, p + Vector2(-30 * k, 6 * k), "%d %%" % roundi(c), HORIZONTAL_ALIGNMENT_CENTER, 60 * k, fs)
		draw_string(font, p + Vector2(-120 * k, 58 * k), str(r.name), HORIZONTAL_ALIGNMENT_CENTER, 240 * k, int(maxf(10, 13 * k)), UI.TEXT)
		if mission_at.has(kk):
			var m: Dictionary = mission_at[kk]
			var q: Vector2 = p + Vector2(32, -30) * k
			var rr := (17 if m.get("defense") else 14) * k
			draw_circle(q, rr, UI.BAD if m.get("defense") else UI.BRASS)
			draw_string(font, q + Vector2(-rr, 5 * k), "!" if m.get("defense") else "⚔", HORIZONTAL_ALIGNMENT_CENTER, rr * 2, int(maxf(10, 15 * k)), Color("1a1408"))
			_treffer.append([q, rr + 4, m.id])
