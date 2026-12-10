class_name GefechtAnsicht
extends Control
## Battle screen: map, controls, sidebar, briefing, result, replay.
## gefecht.gd does the computing; this file only draws and handles input (like the DOM part of battle.js).

signal beendet(result)

const G = preload("res://skripte/gefecht.gd")
const SZ = preload("res://skripte/schiffzeichnung.gd")
const SNAPSHOT_EVERY := 60.0   # running battle: save for resuming (also on quit); was 10 s
const MINIMAP_W := 220.0
const REPLAY_SPEEDS := [1, 5, 20, 60]
const AMMO_NAMES := {"auto": "b.ammo.auto", "ap": "b.ammo.ap", "he": "b.ammo.he"}
const DC_NAMES := {"auto": "b.dc.auto", "on": "b.dc.on", "off": "b.dc.off"}

var g: Gefecht
var welt: Welt
var klang
var replay_mode := false
var paused := true
var cam := {"x": G.MAP_W / 2, "y": G.MAP_H / 2, "scale": 0.02}
var follow_uid = null
var drag = null
var box = null
var mini_drag := false
var snap_t := 3.0
var panel_t := 0.0
var _flotte_sig := ""
var _flotte_balken := {}   # uid -> health bar in the fleet list
var last_group := {"n": -1, "t": 0}
var _panel_sig := ""
var _kamera_gesetzt := false
var _log_sig := ""
var _klick_t := 0
var _klick_uid = null

# Replay
var replay: Dictionary
var rtime := 0.0
var rspeed := 1
var rplaying := true
var rend := 0.0
var replay_log: Array = []

var karte: Control
var oben: HFlowContainer
var seite: VBoxContainer
var sel_box: VBoxContainer
var flotte_box: VBoxContainer
var gruppen_box: HFlowContainer
var log_box: RichTextLabel
var uhr_label: Label
var follow_label: Label
var briefing: PanelContainer
var ergebnis_box: Control
var speed_knoepfe := []
var pause_knopf: Button
var mute_knopf: Button
var r_slider: HSlider
var r_play: Button


func starten(data: Dictionary, w: Welt, k, zufall: Callable = Callable()) -> void:
	welt = w
	klang = k
	replay_mode = data.has("replay") and data.replay is Dictionary
	if replay_mode:
		replay = data.replay
		var d := {"battle_id": null, "mission": data.mission, "ships": [], "tech": {}, "snapshot": replay.start}
		g = Gefecht.new(d, zufall)
		g.log = []
		g.fog = false
		g.selected.clear()
		rend = float(replay.frames[replay.frames.size() - 1].t) if replay.frames.size() else 0.0
		replay_log = (replay.get("log", []) as Array).duplicate()
		replay_log.sort_custom(func(a, b): return a.t > b.t)
	else:
		g = Gefecht.new(data, zufall)
		snap_t = SNAPSHOT_EVERY if data.get("snapshot") else 3.0
		paused = g.setup
	_bauen()
	karte.resized.connect(func():
		if not _kamera_gesetzt and karte.size.x > 100:
			_kamera_gesetzt = true
			_fit_camera())
	if replay_mode:
		_apply_replay(0)
	elif g.setup:
		_zeige_briefing()
	if klang:
		klang.start_sea()


# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------

func _bauen() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = UI.theme()
	var bg := ColorRect.new()
	bg.color = UI.BG
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 0)
	add_child(root)
	var kopf := PanelContainer.new()
	root.add_child(kopf)
	# the top bar wraps onto a second line when the window (or the interface size) leaves too little room
	oben = HFlowContainer.new()
	oben.add_theme_constant_override("h_separation", 8)
	oben.add_theme_constant_override("v_separation", 6)
	kopf.add_child(oben)
	var mitte := HBoxContainer.new()
	mitte.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mitte.add_theme_constant_override("separation", 0)
	root.add_child(mitte)
	karte = Control.new()
	karte.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	karte.clip_contents = true
	karte.mouse_filter = Control.MOUSE_FILTER_STOP
	karte.focus_mode = Control.FOCUS_CLICK
	karte.draw.connect(_zeichnen)
	karte.gui_input.connect(_karte_eingabe)
	mitte.add_child(karte)
	follow_label = Label.new()
	follow_label.position = Vector2(12, 12)
	follow_label.add_theme_color_override("font_color", UI.BRASS)
	follow_label.visible = false
	karte.add_child(follow_label)
	# mouse and key help: a "?" in the corner of the map instead of a line of text
	var hilfe := UI.hilfe(karte, UI.t("b.help.mouse", {"night": UI.t("b.help.mouse.night") if g.night else ""}).replace(" · ", "\n"))
	hilfe.custom_minimum_size = Vector2(26, 26)
	hilfe.size = Vector2(26, 26)
	hilfe.visible = not replay_mode
	karte.resized.connect(func(): hilfe.position = Vector2(10, karte.size.y - 36))
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size.x = 340
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var sp := PanelContainer.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(sp)
	mitte.add_child(scroll)
	seite = VBoxContainer.new()
	seite.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sp.add_child(seite)
	gruppen_box = HFlowContainer.new()
	seite.add_child(gruppen_box)
	sel_box = VBoxContainer.new()
	seite.add_child(sel_box)
	seite.add_child(HSeparator.new())
	flotte_box = VBoxContainer.new()
	flotte_box.add_theme_constant_override("separation", 2)
	seite.add_child(flotte_box)
	seite.add_child(HSeparator.new())
	UI.ueberschrift(seite, UI.t("b.log"), false)
	log_box = RichTextLabel.new()
	log_box.bbcode_enabled = true
	log_box.fit_content = true
	log_box.scroll_active = false
	log_box.add_theme_font_size_override("normal_font_size", 12)
	seite.add_child(log_box)
	if replay_mode:
		_baue_replay_leiste()
	else:
		_baue_kopf()


func _baue_kopf() -> void:
	var schmal := get_viewport().get_visible_rect().size.x < 1150
	var titel := UI.label(oben, g.mission.get("title", ""), UI.BRASS, 16)
	titel.mouse_filter = Control.MOUSE_FILTER_PASS
	if schmal:
		titel.clip_text = true
		titel.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		titel.custom_minimum_size.x = 150
	if g.admiral is Dictionary:
		var nm: String = g.admiral.name
		titel.tooltip_text = UI.umbruch("⚑ %s %s: %s" % [g.admiral.rank, nm, ", ".join(g.admiral.get("skills", [])) if g.admiral.get("skills") else UI.t("b.adm.noskills")])
	uhr_label = UI.label(oben, "")
	var wt := ("🌙 " if g.night else "") + "☁"
	var wl := UI.label(oben, wt, UI.MUTED)
	wl.mouse_filter = Control.MOUSE_FILTER_PASS
	wl.tooltip_text = UI.umbruch(((UI.t("b.night") + " · ") if g.night else "") + str(g.weather.name) + ((" · " + UI.t("b.limited")) if g.fog and not g.night else "") + "\n" + UI.t("b.weather.fog.tip" if g.fog else "b.weather.tip"))
	var sp0 := Control.new()
	sp0.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	oben.add_child(sp0)
	# time: pause and speeds as one group
	var zeit := _gruppe(oben)
	pause_knopf = _symbol_knopf(zeit, "pause", func(): if not g.setup: paused = not paused; _update_top(), UI.t("b.pause.tip"))
	for i in G.SPEEDS.size():
		var b := UI.knopf(zeit, "%d×" % G.SPEEDS[i], func(): _speed(i), "small")
		speed_knoepfe.append(b)
	# selection by ship type: icons, the words in the tooltips
	var wahl := _gruppe(oben)
	UI.knopf(wahl, UI.t("b.pick.all"), _select_all, "small", UI.t("b.pick.all.tip"))
	for typ in [["capital", "b.pick.capital", "b.pick.capital.tip"], ["cruiser", "b.pick.cruiser", "b.pick.cruiser.tip"], ["dd", "hull.dd", "b.pick.dd.tip"]]:
		var t_: String = typ[0]
		var kb := UI.knopf(wahl, "", func(): _select_type(t_, Input.is_key_pressed(KEY_SHIFT)), "small", UI.t(typ[1]) + " – " + UI.t(typ[2]))
		kb.custom_minimum_size = Vector2(44, 30)
		var sy := Symbol.neu(t_, 30, Color("c9d4de"))
		sy.position = Vector2(7, 0)
		kb.add_child(sy)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	oben.add_child(sp)
	mute_knopf = UI.knopf(oben, "", func(): if klang: klang.toggle_mute(); _update_top(), "small", UI.t("b.mute.tip"))
	mute_knopf.custom_minimum_size = Vector2(38, 30)
	var ms := Symbol.neu("sound", 18, Color("c9d4de"))
	ms.position = Vector2(10, 6)
	mute_knopf.add_child(ms)
	mute_knopf.set_meta("symbol", ms)
	var vol := HSlider.new()
	vol.min_value = 0
	vol.max_value = 1
	vol.step = 0.05
	vol.value = klang.volume if klang else 0.6
	vol.custom_minimum_size.x = 64
	vol.visible = not schmal
	vol.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	vol.tooltip_text = UI.umbruch(UI.t("b.volume"))
	vol.value_changed.connect(func(v): if klang: klang.set_volume(v))
	oben.add_child(vol)
	UI.knopf(oben, UI.t("outcome.retreat"), func():
		if not g.ended:
			_frage(UI.t("b.retreat.confirm"), func(): g.finish("retreat"); _nach_ende()), "danger")
	_update_top()


## Small button with a drawn symbol instead of text (meta "symbol" to switch it later)
func _symbol_knopf(parent: Node, sym: String, cb: Callable, tip: String) -> Button:
	var b := UI.knopf(parent, "", cb, "small", tip)
	b.custom_minimum_size = Vector2(38, 30)
	var sy := Symbol.neu(sym, 16, Color("c9d4de"))
	sy.position = Vector2(11, 7)
	b.add_child(sy)
	b.set_meta("symbol", sy)
	return b


## Buttons that belong together sit next to each other without gaps
func _gruppe(parent: Node) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 2)
	parent.add_child(h)
	return h


func _baue_replay_leiste() -> void:
	# Same layout as the battle header: title (clipped), clock, button groups, the time slider takes the rest.
	var titel_text := "%s: %s" % [UI.t("ge.replay"), g.mission.get("title", "")]
	var titel := UI.label(oben, "▶ " + str(g.mission.get("title", "")), UI.BRASS, 16)
	titel.tooltip_text = UI.umbruch(titel_text)
	titel.mouse_filter = Control.MOUSE_FILTER_PASS
	if get_viewport().get_visible_rect().size.x < 1150:
		titel.clip_text = true
		titel.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		titel.custom_minimum_size.x = 150
	uhr_label = UI.label(oben, "")
	var lauf := _gruppe(oben)
	_symbol_knopf(lauf, "restart", func(): rtime = 0; rplaying = true; _update_top(), UI.t("b.r.restart"))
	r_play = _symbol_knopf(lauf, "pause", func():
		if rtime >= rend:
			rtime = 0
		rplaying = not rplaying
		_update_top(), UI.t("b.r.play"))
	var tempo := _gruppe(oben)
	for i in REPLAY_SPEEDS.size():
		speed_knoepfe.append(UI.knopf(tempo, "%d×" % REPLAY_SPEEDS[i], func(): rspeed = i; _update_top(), "small"))
	r_slider = HSlider.new()
	r_slider.min_value = 0
	r_slider.max_value = maxf(1, rend)
	r_slider.custom_minimum_size.x = 120
	r_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r_slider.size_flags_stretch_ratio = 1.5
	r_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r_slider.value_changed.connect(func(v): rtime = v)   # user input only, the game sets the value without a signal
	oben.add_child(r_slider)
	UI.knopf(oben, UI.t("common.close"), func(): _schliessen(null), "primary")
	_update_top()


func _update_top() -> void:
	if replay_mode:
		if r_play:
			r_play.get_meta("symbol").setzen("pause" if rplaying else "play")
		for i in speed_knoepfe.size():
			speed_knoepfe[i].button_pressed = false
			speed_knoepfe[i].modulate = UI.BRASS if i == rspeed else Color.WHITE
		return
	pause_knopf.modulate = UI.BRASS if (paused and not g.setup) else Color.WHITE
	for i in speed_knoepfe.size():
		speed_knoepfe[i].modulate = UI.BRASS if (not paused and i == g.speed_idx) else Color.WHITE
	if mute_knopf and klang:
		mute_knopf.get_meta("symbol").setzen("mute" if klang.muted else "sound")


func _speed(i: int) -> void:
	g.speed_idx = i
	paused = false
	if g.setup:
		_start_fight()
	_update_top()


func _start_fight() -> void:
	g.start_fight()
	paused = false
	if briefing:
		briefing.queue_free()
		briefing = null
	_update_top()
	panel_t = 0


func _fit_scale() -> float:
	var w := karte.size.x if karte.size.x > 0 else 800.0
	var h := karte.size.y if karte.size.y > 0 else 600.0
	return minf(w / G.MAP_W, h / G.MAP_H) * 0.95


func _fit_camera() -> void:
	cam = {"x": G.MAP_W / 2, "y": G.MAP_H / 2, "scale": _fit_scale()}


func _clamp_camera() -> void:
	cam.scale = clampf(cam.scale, _fit_scale(), 2)
	var half_w: float = karte.size.x / 2 / cam.scale
	var half_h: float = karte.size.y / 2 / cam.scale
	cam.x = G.MAP_W / 2 if half_w * 2 >= G.MAP_W else clampf(cam.x, half_w, G.MAP_W - half_w)
	cam.y = G.MAP_H / 2 if half_h * 2 >= G.MAP_H else clampf(cam.y, half_h, G.MAP_H - half_h)


func to_world(p: Vector2) -> Vector2:
	return Vector2((p.x - karte.size.x / 2) / cam.scale + cam.x, (p.y - karte.size.y / 2) / cam.scale + cam.y)


func to_screen(x: float, y: float) -> Vector2:
	return Vector2((x - cam.x) * cam.scale + karte.size.x / 2, (y - cam.y) * cam.scale + karte.size.y / 2)


func att(x: float, y: float) -> float:
	var d := G.hypot(x - cam.x, y - cam.y)
	var ref := maxf(8000, karte.size.x / cam.scale * 0.5)
	return 1 / (1 + pow(d / ref, 2))


func shown(s: Dictionary) -> bool:
	return s.side == "player" or s.sunk or g.visible.player.has(int(s.uid))


func ship_at(p: Vector2):
	var best = null
	var best_d := 18.0
	for s in g.ships:
		if g.gone(s) or not shown(s):
			continue
		var q := to_screen(s.x, s.y)
		var d: float = q.distance_to(p) - (s.L / 2) * cam.scale
		if d < best_d:
			best_d = d
			best = s
	return best


func minimap_rect() -> Rect2:
	var w := roundf(minf(MINIMAP_W, minf(karte.size.x * 0.3, karte.size.y * 0.3 * G.MAP_W / G.MAP_H)))
	var h := w * G.MAP_H / G.MAP_W
	return Rect2(karte.size.x - w - 12, 12, w, h)


func mini_to_world(p: Vector2) -> Vector2:
	var r := minimap_rect()
	return Vector2(clampf((p.x - r.position.x) / r.size.x, 0, 1) * G.MAP_W, clampf((p.y - r.position.y) / r.size.y, 0, 1) * G.MAP_H)


func _follow_ship(s: Dictionary) -> void:
	follow_uid = s.uid
	cam.scale = maxf(cam.scale, _fit_scale() * 3)
	panel_t = 0


# ---------------------------------------------------------------------------
# Input
# ---------------------------------------------------------------------------

func _karte_eingabe(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		var p: Vector2 = e.position
		if e.button_index == MOUSE_BUTTON_WHEEL_UP and e.pressed:
			_zoom_at(p, 1.2)
		elif e.button_index == MOUSE_BUTTON_WHEEL_DOWN and e.pressed:
			_zoom_at(p, 1 / 1.2)
		elif e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
			if minimap_rect().has_point(p):
				follow_uid = null
				mini_drag = true
				var w := mini_to_world(p)
				cam.x = w.x
				cam.y = w.y
				_clamp_camera()
				return
			if e.double_click:
				var sh = ship_at(p)
				if sh != null:
					_follow_ship(sh)
				return
			if e.shift_pressed:
				box = {"sx": p.x, "sy": p.y, "ex": p.x, "ey": p.y}
				return
			drag = {"sx": p.x, "sy": p.y, "cx": cam.x, "cy": cam.y, "moved": false}
		elif e.button_index == MOUSE_BUTTON_LEFT and not e.pressed:
			mini_drag = false
			if box != null:
				_finish_box()
				return
			if drag == null:
				return
			var d = drag
			drag = null
			if d.moved:
				return
			var sh = ship_at(Vector2(d.sx, d.sy))
			g.selected.clear()
			if sh != null:
				g.selected[int(sh.uid)] = true
			panel_t = 0
		elif e.button_index == MOUSE_BUTTON_RIGHT and e.pressed and not replay_mode:
			if g.own_selected().size():
				var hit = ship_at(p)
				g.order(to_world(p), hit if (hit != null and hit.side == "enemy") else null)
				panel_t = 0
	elif e is InputEventMouseMotion:
		var p: Vector2 = e.position
		if box != null:
			box.ex = p.x
			box.ey = p.y
		elif mini_drag:
			var w := mini_to_world(p)
			cam.x = w.x
			cam.y = w.y
			_clamp_camera()
		elif drag != null:
			var dx: float = p.x - drag.sx
			var dy: float = p.y - drag.sy
			if absf(dx) + absf(dy) > 4:
				if not drag.moved:
					follow_uid = null
				drag.moved = true
			if drag.moved:
				cam.x = drag.cx - dx / cam.scale
				cam.y = drag.cy - dy / cam.scale
				_clamp_camera()


func _finish_box() -> void:
	var b = box
	box = null
	var x0 := minf(b.sx, b.ex)
	var x1 := maxf(b.sx, b.ex)
	var y0 := minf(b.sy, b.ey)
	var y1 := maxf(b.sy, b.ey)
	if x1 - x0 < 6 and y1 - y0 < 6:
		var sh = ship_at(Vector2(b.sx, b.sy))
		if sh != null:
			if g.selected.has(int(sh.uid)):
				g.selected.erase(int(sh.uid))
			else:
				g.selected[int(sh.uid)] = true
	else:
		for s in g.ships:
			if s.side != "player" or s.merchant or g.gone(s):
				continue
			var p := to_screen(s.x, s.y)
			if p.x >= x0 and p.x <= x1 and p.y >= y0 and p.y <= y1:
				g.selected[int(s.uid)] = true
	panel_t = 0


func _zoom_at(p: Vector2, f: float) -> void:
	var before := to_world(p)
	cam.scale = clampf(cam.scale * f, _fit_scale(), 2)
	var after := to_world(p)
	cam.x += before.x - after.x
	cam.y += before.y - after.y
	_clamp_camera()


func _unhandled_key_input(e: InputEvent) -> void:
	if not (e is InputEventKey) or not e.pressed or e.echo or ergebnis_box != null:
		return
	if get_viewport().gui_get_focus_owner() is LineEdit:
		return
	if replay_mode:
		if e.keycode == KEY_SPACE:
			if rtime >= rend:
				rtime = 0
			rplaying = not rplaying
			_update_top()
		return
	match e.keycode:
		KEY_SPACE:
			if g.setup:
				_start_fight()
			else:
				paused = not paused
		KEY_A: _select_all()
		KEY_M:
			if klang:
				klang.toggle_mute()
		KEY_F:
			var sel = null
			for s in g.ships:
				if g.selected.has(int(s.uid)) and not s.sunk and shown(s):
					sel = s
					break
			if follow_uid != null or sel == null:
				follow_uid = null
			else:
				_follow_ship(sel)
		KEY_T: g.order_torpedo_attack(g.own_selected())
		KEY_L:
			if g.night:
				g.toggle_light(g.own_selected())
		KEY_G:
			if g.night:
				g.order_flares(g.own_selected())
		KEY_ESCAPE: follow_uid = null
		KEY_PLUS, KEY_KP_ADD: g.speed_idx = mini(G.SPEEDS.size() - 1, g.speed_idx + 1)
		KEY_MINUS, KEY_KP_SUBTRACT: g.speed_idx = maxi(0, g.speed_idx - 1)
		_:
			if e.keycode >= KEY_1 and e.keycode <= KEY_9:
				var n: int = e.keycode - KEY_0
				if e.shift_pressed:
					g.save_group(n)
				else:
					_select_group(n)
			else:
				return
	panel_t = 0
	_update_top()
	get_viewport().set_input_as_handled()


func _select_all() -> void:
	g.selected.clear()
	for s in g.ships:
		if s.side == "player" and not g.gone(s) and not s.merchant:
			g.selected[int(s.uid)] = true
	panel_t = 0


func _select_type(typ: String, add: bool) -> void:
	var match_: Array = {"capital": ["bb", "bc"], "cruiser": ["ca", "cl"], "dd": ["dd"]}.get(typ, [])
	if not add:
		g.selected.clear()
	for s in g.ships:
		if s.side == "player" and not s.merchant and not g.gone(s) and s.stats.hull in match_:
			g.selected[int(s.uid)] = true
	panel_t = 0


func _select_group(n: int) -> void:
	var ships := g.group_ships(n)
	if ships.is_empty():
		return
	var now := Time.get_ticks_msec()
	if last_group.n == n and now - last_group.t < 450:
		follow_uid = null
		var sx := 0.0
		var sy := 0.0
		for s in ships:
			sx += s.x
			sy += s.y
		cam.x = sx / ships.size()
		cam.y = sy / ships.size()
		_clamp_camera()
	last_group = {"n": n, "t": now}
	g.selected.clear()
	for s in ships:
		g.selected[int(s.uid)] = true
	panel_t = 0


# ---------------------------------------------------------------------------
# Loop
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	if g == null:
		return
	var real := minf(0.1, delta)
	if replay_mode:
		_replay_step(real)
	elif not paused and not g.ended:
		# at most ~15 ms of computing per frame: with large fleets at 20× the battle then runs slower instead of stuttering
		var sim: float = real * G.SPEEDS[g.speed_idx]
		var t0 := Time.get_ticks_usec()
		while sim > 1e-6 and not g.ended and Time.get_ticks_usec() - t0 < 15000:
			var h := minf(G.DT, sim)
			g.step(h)
			sim -= h
		snap_t -= real
		if snap_t <= 0:
			_snapshot()
			snap_t = SNAPSHOT_EVERY
		if g.ended:
			_nach_ende()
	_toene()
	if follow_uid != null:
		var f = g.by_uid(follow_uid)
		if f != null:
			cam.x = f.x
			cam.y = f.y
		else:
			follow_uid = null
	_clamp_camera()
	follow_label.visible = follow_uid != null
	if follow_uid != null:
		var fs = g.by_uid(follow_uid)
		if fs != null:
			follow_label.text = "🎥 " + UI.t("b.follow", {"name": fs.name}) + " – " + UI.t("b.follow.mouse")
	panel_t -= real
	if panel_t <= 0:
		_update_panel()
		panel_t = 0.25
	karte.queue_redraw()


func _toene() -> void:
	for tn in g.toene:
		if klang == null or replay_mode:
			continue
		var a: float = att(tn[2], tn[3])
		match tn[0]:
			"gun": klang.gun(tn[1], a)
			"splash": klang.splash(tn[1], a)
			"hit": klang.hit(tn[1], false, a)
			"hit_pen": klang.hit(tn[1], true, a)
			"explosion": klang.explosion(tn[1], a)
			"torpedo": klang.torpedo(a)
			"click": klang.click()
	g.toene.clear()


func _snapshot() -> void:
	if g.ended or welt == null or g.battle_id == null:
		return
	welt.handle("battle/snapshot", {"battle_id": g.battle_id, "snapshot": g.serialize()})
	welt.ablage_neu[welt.snap_key(g.battle_id)] = true
	Speicher.sichern(welt)


func speichern_vor_ende() -> void:
	## when the window is closed: save a snapshot
	if not replay_mode and not g.setup:
		_snapshot()


func _nach_ende() -> void:
	if ergebnis_box != null:
		return
	var result = null
	var fehler = null
	if welt != null and g.battle_id != null:
		var r := welt.handle("battle/finish", g.ergebnis)
		if r.has("_fehler"):
			fehler = r._fehler
		else:
			result = r
		Speicher.sichern(welt)
	if g.ended == "victory" and klang:
		klang.bell()
	_zeige_ergebnis(result, fehler)


func _schliessen(result) -> void:
	if klang:
		klang.stop_sea()
	beendet.emit(result)
	queue_free()


# ---------------------------------------------------------------------------
# Replay
# ---------------------------------------------------------------------------

## Shells in flight at time t, rebuilt from the recorded salvos.
## Moving forward from prev also adds muzzle flashes, hits and splashes.
func _replay_schuesse(t: float, prev: float) -> void:
	var shots: Array = replay.get("shots", [])
	if shots.is_empty():
		return
	var vorwaerts := t >= prev and t - prev < 3.0
	# first salvo that may still be in the air (flight times stay well below 120 s)
	var lo := 0
	var hi := shots.size()
	var von := t - 120.0
	while lo < hi:
		var mid := (lo + hi) >> 1
		if float(shots[mid][0]) < von:
			lo = mid + 1
		else:
			hi = mid
	var neu := []
	for j in range(lo, shots.size()):
		var z: Array = shots[j]
		var t0: float = z[0]
		if t0 > t:
			break
		var fl := int(z[4])
		var seite := "player" if fl & 4 else "enemy"
		var cal: float = z[5]
		if vorwaerts and t0 > prev:
			g._fx({"type": "flash", "x": z[1], "y": z[2], "t": 0, "life": 0.6, "size": cal})
		var i := 0
		var k := 6
		while k + 1 < z.size():
			var x1: float = z[k]
			var y1: float = z[k + 1]
			var rng := G.hypot(x1 - z[1], y1 - z[2])
			var dauer := rng / maxf(1.0, z[3])
			var flug := t - t0 - i * 0.15
			if flug < dauer:
				if flug >= 0:
					neu.append({"x0": z[1], "y0": z[2], "x1": x1, "y1": y1, "t": flug, "T": dauer, "range": rng,
						"big": (fl & 1) != 0, "ammo": "he" if fl & 2 else "ap", "side": seite})
			elif vorwaerts and t0 + i * 0.15 + dauer > prev:
				# landed during this step: hit if a hull is there, otherwise a splash
				var treffer := false
				for v in g.ships:
					if not v.sunk and not v.get("escaped") and v.side != seite and G.in_hull(v, x1, y1, 1):
						treffer = true
						break
				if treffer:
					g._fx({"type": "hit", "x": x1, "y": y1, "t": 0, "life": 1.4, "size": cal, "pen": false})
				else:
					g._fx({"type": "splash", "x": x1, "y": y1, "t": 0, "life": 2.5, "size": cal})
			i += 1
			k += 2
	g.shells = neu


## Torpedoes from the last recorded frame, moved on to time t.
func _replay_torpedos(a: Dictionary, t: float) -> void:
	var dt := t - float(a.t)
	g.torps = (a.get("tp", []) as Array).map(func(c):
		var h: float = c[2] / 100.0
		return {"x": c[0] + cos(h) * G.TORP_SPEED * dt, "y": c[1] + sin(h) * G.TORP_SPEED * dt, "h": h,
			"side": "player" if c[3] else "enemy", "left": c[4]})

func _replay_step(real: float) -> void:
	if rplaying:
		var t := minf(rend, rtime + real * REPLAY_SPEEDS[rspeed])
		if t >= rend:
			rplaying = false
			_update_top()
		rtime = t
	g.fx = g.fx.filter(func(f): return g.time - f.t0 < f.life and g.time >= f.t0)
	_apply_replay(rtime)
	if r_slider:
		r_slider.set_value_no_signal(rtime)
	if uhr_label:
		uhr_label.text = "%s / %s" % [G.fmt_t(rtime), G.fmt_t(rend)]


func _apply_replay(t: float) -> void:
	var fr: Array = replay.frames
	if fr.is_empty():
		return
	var i := 0
	while i + 1 < fr.size() and fr[i + 1].t <= t:
		i += 1
	var a: Dictionary = fr[i]
	var b: Dictionary = fr[mini(i + 1, fr.size() - 1)]
	var k := clampf((t - a.t) / (b.t - a.t), 0, 1) if b.t > a.t else 0.0
	for n in g.ships.size():
		var s: Dictionary = g.ships[n]
		if n >= a.s.size():
			continue
		var p: Array = a.s[n]
		var q: Array = b.s[n] if n < b.s.size() else p
		var was_sunk: bool = s.sunk
		var ha: float = p[2] / 100.0
		var hb: float = q[2] / 100.0
		var fl := int(p[4])
		s.x = p[0] + (q[0] - p[0]) * k
		s.y = p[1] + (q[1] - p[1]) * k
		s.heading = ha + G.ang_diff(hb, ha) * k
		s.hp = p[3] + (q[3] - p[3]) * k
		s.sunk = (fl & 1) != 0
		s.escaped = (fl & 2) != 0
		s.fire = 1 if fl & 8 else 0
		s.light = (fl & 16) != 0
		s.firedT = 20 if fl & 4 else 0
		s.v = G.hypot(q[0] - p[0], q[1] - p[1]) / maxf(0.1, b.t - a.t)
		if s.sunk and not was_sunk:
			s.sunkAt = a.t
			g._fx({"type": "boom", "x": s.x, "y": s.y, "t": 0, "life": 3, "size": s.L * 2})
		if not s.sunk and fl & 4 and not replay.has("shots") and randf() < 0.08:   # old replays without shots
			g._fx({"type": "flash", "x": s.x, "y": s.y, "t": 0, "life": 0.6, "size": s.stats.main.cal if s.stats.get("main") else 150})
		if not s.sunk and (s.wake.is_empty() or g.time - s.wake[s.wake.size() - 1].t > 3):
			s.wake.append({"x": s.x - cos(s.heading) * s.L / 2, "y": s.y - sin(s.heading) * s.L / 2, "t": t})
			if s.wake.size() > 40:
				s.wake.pop_front()
	g.smoke = (a.get("sm", []) as Array).map(func(c): return {"x": c[0], "y": c[1], "t": c[2] + (t - a.t), "life": c[3]})
	g.flares = (a.get("fl", []) as Array).map(func(c): return {"x": c[0], "y": c[1], "t": c[2] + (t - a.t), "life": c[3], "side": "player"})
	if t < g.time - 1:
		for s in g.ships:
			s.wake = []
		g.fx = []
	_replay_schuesse(t, g.time)
	_replay_torpedos(a, t)
	g.time = t
	var n := replay_log.filter(func(l): return l.t <= t)
	if n.size() != g.log.size():
		g.log = n
	g.update_visibility()


# ---------------------------------------------------------------------------
# Briefing and result
# ---------------------------------------------------------------------------

func _overlay(breite: float) -> PanelContainer:
	var p := PanelContainer.new()
	p.custom_minimum_size.x = breite
	karte.add_child(p)
	var lage := func():
		if not is_instance_valid(p):
			return
		p.size.x = minf(breite, karte.size.x - 40)
		p.position = Vector2((karte.size.x - p.size.x) / 2, 30)
	karte.resized.connect(lage)
	lage.call_deferred()
	return p


func _zeige_briefing() -> void:
	var m: Dictionary = g.mission
	var side_info := func(side: String) -> Dictionary:
		var list := g.ships.filter(func(s): return s.side == side and not s.merchant and not s.get("fixed"))
		var tt := 0.0
		var kinds := {}
		for s in list:
			tt += s.stats.displacement
			var k := UI.hull_type(s.stats.hull)
			kinds[k] = kinds.get(k, 0) + 1
		var parts := []
		for k in kinds:
			parts.append("%d× %s" % [kinds[k], k])
		return {"n": list.size(), "t": tt, "kinds": ", ".join(parts)}
	var own: Dictionary = side_info.call("player")
	var foe: Dictionary = side_info.call("enemy")
	var merchants := g.ships.filter(func(s): return s.merchant)
	var half := {"n": int(ceil(merchants.size() / 2.0)), "of": merchants.size()}
	var goal: String
	if m.get("convoy") == "landing":
		var hp := half.duplicate()
		hp.min = roundi(G.LAND_TIME / 60)
		goal = UI.t("b.goal.landing", hp)
	elif m.get("convoy") == "escort":
		goal = UI.t("b.goal.escort", half)
	elif m.get("convoy") == "raid":
		goal = UI.t("b.goal.raid", half)
	elif m.get("exercise"):
		goal = UI.t("b.goal.exercise")
	else:
		goal = UI.t("b.goal.sink")
	briefing = _overlay(560)
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.custom_minimum_size.y = 200
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var aussen := VBoxContainer.new()
	briefing.add_child(aussen)
	aussen.add_child(sc)
	sc.add_child(v)
	var lage = null if m.get("exercise") else ("nachtgefecht" if g.night else ("landung" if m.get("convoy") == "landing" else ("geleitzug" if m.get("convoy") else "crossing-the-t")))
	if lage:
		UI.bild(v, "res://bilder/ereignisse/%s.jpg" % lage, 140 if get_viewport_rect().size.y > 760 else 80)
	UI.ueberschrift(v, m.get("title", ""))
	var meta: String = str(m.get("region_name", "")) + " · ☁ " + str(g.weather.name) + (" · " + UI.t("b.limited") if g.fog else "")
	if int(m.get("stufe", 1) if m.get("stufe") else 1) > 1:
		meta += " · " + UI.t("stf.badge", {"n": UI.roemisch(int(m.stufe))})
	UI.text(v, meta, true)
	UI.text(v, "[b]%s[/b] %s" % [UI.t("b.task"), UI.esc(goal)])
	# both forces side by side: number, tonnage, ship types in the tooltip
	var kraefte := HBoxContainer.new()
	kraefte.add_theme_constant_override("separation", 24)
	v.add_child(kraefte)
	for e in [[own, "b.own", Color("8fd0ff")], [foe, "b.foe", Color("ff8a7a")]]:
		var kv := VBoxContainer.new()
		kv.add_theme_constant_override("separation", 0)
		kraefte.add_child(kv)
		UI.label(kv, UI.t(e[1]), e[2], 14)
		var wz := UI.zeile(kv)
		UI.wert(wz, "flotte", str(e[0].n), e[0].kinds, UI.TEXT, e[2])
		UI.wert(wz, "disp", "%s t" % UI.fmt(e[0].t), e[0].kinds, UI.TEXT, e[2])
	var ter := _terrain_text()
	if ter != "":
		UI.text(v, ter, false, UI.WARN)
	var h := UI.zeile(aussen)
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	UI.hilfe(h, UI.t("b.brief.help", {"course": UI.t("b.brief.course.mouse"), "target": UI.t("b.brief.target.mouse"), "km": UI.fmt(g.start_distance() / 1000)})).size_flags_vertical = Control.SIZE_SHRINK_CENTER
	UI.knopf(h, "⚓ %s (%s)" % [UI.t("b.start"), UI.t("b.space")], _start_fight, "primary")
	var hide_k := UI.knopf(h, UI.t("b.hide"), Callable(), "", UI.t("b.hide.tip"))
	hide_k.pressed.connect(func():
		sc.visible = not sc.visible
		hide_k.text = UI.t("b.hide" if sc.visible else "b.show"))
	var hoehe := func():
		if is_instance_valid(sc):
			# as tall as the content, at most what the map leaves free
			sc.custom_minimum_size.y = minf(v.get_combined_minimum_size().y, clampf(karte.size.y - 150, 120, 520))
			if briefing != null and is_instance_valid(briefing):
				briefing.size.y = 0   # shrink the panel to its content again
	karte.resized.connect(hoehe)
	v.minimum_size_changed.connect(hoehe)
	hoehe.call_deferred()


func _terrain_text() -> String:
	var parts := []
	if g.admiral is Dictionary:
		var a: Dictionary = g.admiral
		parts.append("⚑ %s: [b]%s %s[/b]%s" % [UI.t("adm.lead"), UI.esc(a.rank), UI.esc(a.name), (" – " + ", ".join(a.skills)) if a.get("skills") else ""])
	else:
		parts.append("⚑ " + UI.t("b.noadmiral"))
	if g.night:
		parts.append("🌙 " + UI.t("b.night.help"))
	if g.coast:
		parts.append("🏝 %s – %s" % [UI.t("ge.coast.north" if g.coast == "north" else "ge.coast.south"), UI.t("b.coast")])
	if g.mines.size():
		parts.append("✳ %s %s" % [UI.t("ge.mines" if g.mines.size() > 1 else "ge.mine", {"n": g.mines.size()}), UI.t("b.mines")])
	var forts := g.ships.filter(func(s): return s.get("fixed"))
	if forts.size():
		parts.append("🏰 " + UI.t("b.forts" if forts.size() > 1 else "b.fort", {"n": forts.size(), "cal": UI.cal_name(forts[0].stats.main.cal), "prize": "%s %s" % [UI.fmt(2500), UI.waehrung]}))
	return "\n".join(parts)


func _zeige_ergebnis(result, fehler) -> void:
	var outcome: String = g.ended
	var own := g.ships.filter(func(s): return s.side == "player" and not s.merchant)
	var foes := g.ships.filter(func(s): return s.side == "enemy" and not s.get("fixed"))
	var forts := g.ships.filter(func(s): return s.get("fixed"))
	var own_m := g.ships.filter(func(s): return s.side == "player" and s.merchant)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	ergebnis_box = dim
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.add_child(center)
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(minf(820, size.x - 40), minf(size.y - 40, 680))
	center.add_child(p)
	# scrolling content, the button row stays at the bottom
	var aussen := VBoxContainer.new()
	p.add_child(aussen)
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	aussen.add_child(sc)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(v)
	var exercise: bool = result is Dictionary and result.get("exercise", false)
	var bild = null
	if not exercise:
		if outcome == "victory":
			bild = "landung" if g.mission.get("convoy") == "landing" else "sieg"
		elif outcome == "defeat":
			bild = "niederlage"
	if bild:
		UI.bild(v, "res://bilder/ereignisse/%s.jpg" % bild, 110)
	var titel := UI.ueberschrift(v, UI.t("b.title." + outcome))
	titel.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var sunk_n := foes.filter(func(s): return s.sunk).size()
	var sunk_t := 0.0
	for s in foes:
		if s.sunk:
			sunk_t += s.stats.displacement
	var lost_t := 0.0
	for s in own:
		if s.sunk:
			lost_t += s.stats.displacement
	# key figures as one row of icons; the sentences are in the tooltips
	var zahlen := HFlowContainer.new()
	zahlen.alignment = FlowContainer.ALIGNMENT_CENTER
	zahlen.add_theme_constant_override("h_separation", 26)
	v.add_child(zahlen)
	var gross := func(sym: String, txt: String, tip: String, c = null, sc_ = null):
		var w := UI.wert(zahlen, sym, txt, UI.html(tip).replace("[b]", "").replace("[/b]", ""), c, sc_)
		w.get_child(0).custom_minimum_size = Vector2(22, 22)
		w.get_child(1).add_theme_font_size_override("font_size", 18)
	gross.call("time", "%d min" % int(g.time / 60), UI.t("b.res.summary", {"min": int(g.time / 60), "n": sunk_n, "of": foes.size()}))
	gross.call("target", "%d / %d" % [sunk_n, foes.size()], UI.t("b.res.summary", {"min": int(g.time / 60), "n": sunk_n, "of": foes.size()}), UI.GOOD if sunk_n else UI.TEXT)
	var bil := UI.t("b.res.tonnage", {"sunk": UI.fmt(sunk_t) + " t", "lost": UI.fmt(lost_t) + " t"})
	gross.call("disp", "%s / %s t" % [UI.fmt(sunk_t), UI.fmt(lost_t)], bil)
	var z := []
	if exercise:
		z.append(UI.t("b.res.exercise"))
	elif result is Dictionary:
		gross.call("money", "%s %s" % [UI.fmt(result.money), UI.waehrung], UI.t("b.res.prize", {"money": UI.fmt(result.money), "steel": UI.fmt(result.steel)}), UI.BRASS)
		gross.call("steel", "%s t" % UI.fmt(result.steel), UI.t("res.steel"))
		gross.call("prestige", "%s%s" % ["+" if result.prestige >= 0 else "", UI.fmt(result.prestige)], UI.t("res.prestige"), UI.BRASS)
		if result.get("fog_bonus"):
			z.append(UI.farbe(UI.t("b.res.fogbonus"), UI.GOOD))
		if int(result.get("stufe", 1)) > 1:
			z.append(UI.t("stf.res", {"n": UI.roemisch(int(result.stufe)), "r": UI.fmt(result.lohn, 1)}))
		if result.get("stufe_neu"):
			z.append(UI.farbe("🔓 " + UI.t("stf.res.neu", {"n": UI.roemisch(int(result.stufe_neu))}), UI.GOOD))
		if result.get("admiral") is Dictionary:
			var ad: Dictionary = result.admiral
			var s := "⚑ %s %s: %s" % [UI.esc(ad.rank), UI.esc(ad.name), UI.t("b.res.admxp", {"n": ad.xp})]
			if ad.promoted:
				s += " – " + UI.farbe("[b]" + UI.t("b.res.promoted") + "[/b]", UI.GOOD)
			if ad.wounded:
				s += " – " + UI.farbe("[b]" + UI.t("b.res.wounded") + "[/b]", UI.BAD)
			z.append(s)
		var cc: float = result.get("control_change", 0)
		if cc:
			z.append("%s %s" % [UI.t("b.res.influence", {"region": UI.esc(g.mission.get("region_name", ""))}), UI.farbe("[b]%s%s %%[/b]" % ["+" if cc > 0 else "", UI.fmt(cc)], UI.GOOD if cc > 0 else UI.BAD)])
		if result.get("ammo_cost"):
			z.append(UI.t("b.res.ammo", {"n": "%s %s" % [UI.fmt(result.ammo_cost), UI.waehrung], "t": UI.fmt(result.ammo_t)}))
		if result.get("damaged") is Array and result.damaged.size():
			z.append(UI.t("b.res.repair", {"list": ", ".join(result.damaged)}))
	if forts.size():
		z.append(UI.t("b.res.forts", {"n": "[b]%d" % forts.filter(func(x): return x.sunk).size(), "of": "%d[/b]" % forts.size()}))
	if own_m.size():
		z.append(UI.t("b.res.landing" if g.mission.get("convoy") == "landing" else "b.res.convoy",
			{"n": "[b]%d" % own_m.filter(func(x): return x.get("escaped") or x.get("landed")).size(), "of": "%d[/b]" % own_m.size()}))
	if z.size():
		UI.text(v, "[center]%s[/center]" % "\n".join(z), true)
	if fehler != null:
		UI.text(v, UI.t("b.res.error", {"error": UI.esc(fehler)}), false, UI.BAD)
	# own and enemy ships side by side, one compact row each
	var spalten := HBoxContainer.new()
	spalten.add_theme_constant_override("separation", 20)
	v.add_child(spalten)
	for teil in [["rep.own", own], ["rep.enemy", foes]]:
		var sv := VBoxContainer.new()
		sv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sv.add_theme_constant_override("separation", 2)
		spalten.add_child(sv)
		UI.ueberschrift(sv, UI.t(teil[0]), false)
		for s in teil[1]:
			var zl := HBoxContainer.new()
			zl.add_theme_constant_override("separation", 6)
			zl.tooltip_text = UI.umbruch("%s · %s %d · %s %s" % [UI.hull_type(s.stats.hull), UI.t("rep.col.hits"), int(s.hits), UI.t("rep.col.damage"), UI.fmt(s.dealt)])
			zl.mouse_filter = Control.MOUSE_FILTER_PASS
			sv.add_child(zl)
			var typ: String = {"bb": "capital", "bc": "capital", "ca": "cruiser", "cl": "cruiser", "dd": "dd"}.get(str(s.stats.hull), "cruiser")
			zl.add_child(Symbol.neu(typ, 22, Color("8fd0ff") if s.side == "player" else Color("e8907e")))
			var nl := UI.label(zl, s.name, UI.MUTED if s.sunk else UI.TEXT, 14)
			nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			nl.clip_text = true
			nl.mouse_filter = Control.MOUSE_FILTER_PASS
			if s.sunk:
				UI.label(zl, UI.t("rep.sunk"), UI.BAD if s.side == "player" else UI.GOOD, 12)
			elif s.get("escaped"):
				UI.label(zl, UI.t("b.escaped"), UI.MUTED, 12)
			else:
				var hb := UI.hp_balken(s.hp, s.maxHp)
				hb.custom_minimum_size.x = 70
				zl.add_child(hb)
			var tr := UI.label(zl, str(int(s.hits)), UI.MUTED, 12)
			tr.custom_minimum_size.x = 26
			tr.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			if teil[0] == "rep.own" and result is Dictionary and result.get("xp") is Dictionary and result.xp.has(s.name):
				var xl := UI.label(zl, "+%d" % int(result.xp[s.name]), UI.BRASS, 12)
				xl.custom_minimum_size.x = 38
				xl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var h := UI.zeile(aussen)
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	UI.knopf(h, UI.t("b.res.back"), func(): _schliessen(result), "primary")


func _frage(text: String, ok: Callable) -> void:
	var d := ConfirmationDialog.new()
	d.dialog_text = text
	d.ok_button_text = "OK"
	d.cancel_button_text = UI.t("common.cancel") if UI.t("common.cancel") != "common.cancel" else "Abbrechen"
	add_child(d)
	d.confirmed.connect(ok)
	d.canceled.connect(d.queue_free)
	d.confirmed.connect(d.queue_free)
	d.popup_centered()


# ---------------------------------------------------------------------------
# Sidebar
# ---------------------------------------------------------------------------

func _knopf(parent: Node, text: String, cb: Callable, aktiv: bool = false, tip: String = "", aus: bool = false) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = UI.umbruch(tip)
	b.focus_mode = Control.FOCUS_NONE
	b.disabled = aus
	b.add_theme_font_size_override("font_size", 12)
	if aktiv:
		b.add_theme_color_override("font_color", UI.BRASS)
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color("2b4a6a")
		sb.border_color = UI.BRASS
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(5)
		sb.content_margin_left = 8
		sb.content_margin_right = 8
		sb.content_margin_top = 3
		sb.content_margin_bottom = 3
		b.add_theme_stylebox_override("normal", sb)
	# button_down instead of pressed: the sidebar is rebuilt all the time
	b.button_down.connect(func():
		if klang:
			klang.click()
		cb.call()
		panel_t = 0)
	parent.add_child(b)
	return b


func _befehl(o: String, v = null) -> Callable:
	return func(): g.befehl(o, v)


var _panel_alter := 0.0


func _update_panel() -> void:
	if not replay_mode and uhr_label:
		uhr_label.text = UI.t("b.clock.setup") if g.setup else UI.t("b.clock", {"t": G.fmt_t(g.time)}) + (" · " + UI.t("b.clock.paused") if paused else "")
	var sel := g.ships.filter(func(x): return g.selected.has(int(x.uid)) and not x.sunk and shown(x))
	# only rebuild when something visible has changed
	var sig := _signatur(sel)
	_panel_alter += 0.25
	# changes of the battle clock alone (reload times, ranges …) rebuild at most every 2 seconds
	if sig != _panel_sig or _panel_alter >= 2.0:
		_panel_sig = sig
		_panel_alter = 0.0
		for c in gruppen_box.get_children():
			c.queue_free()
		for c in sel_box.get_children():
			c.queue_free()
		if not replay_mode:
			for n in range(1, 10):
				var ships := g.group_ships(n)
				if ships.size():
					_knopf(gruppen_box, "%d · %s" % [n, UI.t("b.nships" if ships.size() > 1 else "b.oneship", {"n": ships.size()})],
						func(): _select_group(n), false, ", ".join(ships.map(func(s): return s.name)) + " – " + UI.t("b.group.key", {"n": n}))
			_knopf(gruppen_box, "+ " + UI.t("b.group"), func():
				for n in range(1, 10):
					if g.group_ships(n).is_empty():
						g.save_group(n)
						return
				g.add_log(UI.t("b.group.full"), "warn"), false, UI.t("b.group.save.tip"))
		if sel.is_empty():
			UI.ueberschrift(sel_box, UI.t("b.sel.none"), false)
			UI.text(sel_box, UI.t("b.sel.none.mouse"), true)
		elif sel.size() > 1:
			UI.ueberschrift(sel_box, UI.t("b.sel.n", {"n": sel.size()}), false)
			_orders(sel_box, sel.filter(func(x): return x.side == "player"))
		else:
			_ship_info(sel_box, sel[0])
	_flotte_aktualisieren()
	var lsig := "%d|%s" % [g.log.size(), (str(g.log[0].t) + g.log[0].text) if g.log.size() else ""]
	if lsig != _log_sig:
		_log_sig = lsig
		var zeilen := []
		for i in mini(120, g.log.size()):
			var l: Dictionary = g.log[i]
			var c := UI.TEXT
			match l.get("cls", ""):
				"good": c = UI.GOOD
				"bad": c = UI.BAD
				"warn": c = UI.WARN
			zeilen.append("%s %s" % [UI.farbe(G.fmt_t(l.t), UI.MUTED), UI.farbe(UI.esc(l.text), c)])
		log_box.text = "\n".join(zeilen)


## What the order area shows depends only on the selected ships (other ships are covered by the 2-second refresh);
## before 10.12.2026 every hit on any ship rebuilt the whole sidebar (spikes of 60–100 ms).
func _signatur(sel: Array) -> String:
	var teile := [g.selected.keys(), g.groups.size(), g.setup, g.landing_hold]
	for s in sel:
		teile.append([int(s.hp), s.sunk, s.get("escaped"), s.follow, s.auto, s.order, s.ammo, s.fireMode, s.dcMode, s.target, s.torpAttack, s.get("zigzag"), s.light, shown(s), s.get("tCross") != null])
	return str(teile)


func _orders(parent: Node, own: Array) -> void:
	if own.is_empty() or replay_mode:
		return
	var order_v: float = own[0].order
	var auto := own.all(func(s): return s.auto or s.follow != null)
	var in_line := own.any(func(s): return s.follow != null) or g.ships.any(func(s): return s.follow != null and own.any(func(o): return int(o.uid) == int(s.follow)))
	var smokers := own.filter(func(s): return g.can_smoke(s))
	var smoke_ready := smokers.any(func(s): return s.smokeCd <= 0)
	var form = g.formation_of(own)
	if g.mission.get("convoy") == "landing" and g.ships.any(func(s): return s.get("landSpot") and not g.gone(s) and s.get("landT") == null):
		var f0 := UI.fluss(parent)
		_knopf(f0, ("▶ " + UI.t("b.o.landgo")) if g.landing_hold else ("⚓ " + UI.t("b.o.landhold")), _befehl("landhold"), g.landing_hold, UI.t("b.o.landhold.tip"))
	var f1 := UI.fluss(parent)
	for o in G.ORDERS:
		_knopf(f1, UI.t(o[1]) if o[1].begins_with("b.") else o[1], _befehl("speed", o[0]), absf(order_v - o[0]) < 0.01)
	var f2 := UI.fluss(parent)
	_knopf(f2, "⟲ 45°", _befehl("turn", -45), false, UI.t("b.port", {"n": 45}))
	_knopf(f2, "⟲ 90°", _befehl("turn", -90), false, UI.t("b.port", {"n": 90}))
	_knopf(f2, "90° ⟳", _befehl("turn", 90), false, UI.t("b.starboard", {"n": 90}))
	_knopf(f2, "45° ⟳", _befehl("turn", 45), false, UI.t("b.starboard", {"n": 45}))
	var f3 := UI.fluss(parent)
	_knopf(f3, UI.t("b.o.auto"), _befehl("auto"), auto, UI.t("b.o.auto.tip"))
	_knopf(f3, "⚡ " + UI.t("b.o.zigzag"), _befehl("zigzag"), own.all(func(s): return s.get("zigzag", false)), UI.t("b.o.zigzag.tip"))
	_knopf(f3, UI.t("b.o.free"), _befehl("freetarget"), own.all(func(s): return not s.manualTarget), UI.t("b.o.free.tip"))
	_knopf(f3, UI.t("b.o.center"), func():
		follow_uid = null
		var sx := 0.0
		var sy := 0.0
		for s in own:
			sx += s.x
			sy += s.y
		cam.x = sx / own.size()
		cam.y = sy / own.size()
		_clamp_camera())
	var f4 := UI.fluss(parent)
	if own.size() > 1:
		_knopf(f4, UI.t("b.line"), _befehl("line"), form == "line", UI.t("b.o.line.tip"))
		_knopf(f4, UI.t("b.abreast"), _befehl("abreast"), form == "abreast", UI.t("b.o.abreast.tip"))
	if own.any(func(s): return s.get("tCross") != null):
		_knopf(f4, "⊥ %s ✕" % UI.t("b.o.trunning"), _befehl("tcancel"), true, UI.t("b.o.tcancel.tip"))
	else:
		_knopf(f4, "⊥ " + UI.t("b.o.tcross"), _befehl("tcross"), false, UI.t("b.o.tcross.tip"))
	if in_line:
		_knopf(f4, UI.t("b.o.break"), _befehl("break"))
	if own.any(func(s): return s.stats.torps > 0 and g.torps_left(s) > 0):
		if own.any(func(s): return s.torpAttack != null):
			_knopf(f4, UI.t("b.o.torpcancel") + " ✕", _befehl("torpcancel"), true, UI.t("b.o.torpcancel.tip"))
		else:
			_knopf(f4, UI.t("b.o.torp"), _befehl("torp"), false, UI.t("b.o.torp.tip"))
	_knopf(f4, UI.t("b.o.follow"), func():
		if follow_uid != null:
			follow_uid = null
		else:
			_follow_ship(own[0]), follow_uid != null, UI.t("b.o.follow.tip"))
	if smokers.size():
		var n := 0
		var cd := INF
		for s in smokers:
			n += int(s.smokeLeft)
			cd = minf(cd, s.smokeCd)
		_knopf(f4, "%s ×%d%s" % [UI.t("b.o.smoke"), n, "" if smoke_ready else " (%d s)" % int(ceil(cd))], _befehl("smoke"), false, UI.t("b.o.smoke.tip", {"n": G.SMOKE_DURATION}), not smoke_ready)
	if g.night:
		var f5 := UI.fluss(parent)
		var flarers := own.filter(func(s): return g.can_flare(s))
		var ready := flarers.any(func(s): return s.flareCd <= 0)
		_knopf(f5, "🔦 " + UI.t("b.o.light"), _befehl("light"), own.all(func(s): return s.light), UI.t("b.o.light.tip", {"km": G.LIGHT_RANGE / 1000}))
		if flarers.size():
			var cd := INF
			for s in flarers:
				cd = minf(cd, s.flareCd)
			_knopf(f5, "✨ " + UI.t("b.o.flare") + ("" if ready else " (%d s)" % int(ceil(cd))), _befehl("flare"), false, UI.t("b.o.flare.tip", {"s": G.FLARE_LIFE, "km": G.FLARE_RADIUS / 1000}), not ready)
	for zeile in [["b.o.ammo", "ammo", [["auto", "b.dc.auto"], ["ap", "b.ammo.ap.short"], ["he", "b.ammo.he.short"]], "b.o.ammo.tip"],
			["b.o.fire", "fire", [["free", "b.fire.free"], ["effective", "b.fire.effective"], ["hold", "b.fire.hold"]], "b.o.fire.tip"],
			["b.o.dc", "dc", [["auto", "b.dc.auto"], ["on", "b.dc.on"], ["off", "b.dc.off"]], "b.o.dc.tip"]]:
		var f := UI.fluss(parent)
		var l := UI.label(f, UI.t(zeile[0]), UI.MUTED, 12)
		l.tooltip_text = UI.umbruch(UI.t(zeile[3], {"eff": 75, "save": 55}))
		var feld: String = {"ammo": "ammo", "fire": "fireMode", "dc": "dcMode"}[zeile[1]]
		for opt in zeile[2]:
			_knopf(f, UI.t(opt[1]), _befehl(zeile[1], opt[0]), own.all(func(s): return s[feld] == opt[0]))


func _ship_info(parent: Node, s: Dictionary) -> void:
	var titel: String = ("⚑ " if s.get("flag") else "") + s.name
	UI.ueberschrift(parent, titel, false)
	var sub := UI.hull_type(s.stats.hull)
	if s.get("flag"):
		sub += " · " + UI.t("b.flagship")
	if s.side == "enemy":
		sub += " · " + UI.farbe(UI.t("b.enemy"), UI.BAD)
	UI.text(parent, sub, true)
	var hz := HBoxContainer.new()
	parent.add_child(hz)
	var hb := UI.balken(hz, s.hp / s.maxHp, 200)
	hb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UI.label(hz, "%s / %s" % [UI.fmt(s.hp), UI.fmt(s.maxHp)], UI.MUTED, 12)
	hz.tooltip_text = UI.umbruch(UI.t("b.i.struct"))
	var g_: Dictionary = s.stats.main
	var hdg := fmod(fmod(s.heading / G.DEG, 360) + 450, 360)
	var raster := GridContainer.new()
	raster.columns = 2
	raster.add_theme_constant_override("h_separation", 16)
	raster.add_theme_constant_override("v_separation", 4)
	if replay_mode:
		parent.add_child(raster)
		UI.wert(raster, "speed", "%s kn" % UI.fmt(s.v / G.KN, 1), UI.t("col.speed"))
		UI.wert(raster, "seekarte", "%s°" % UI.fmt(hdg), UI.t("b.i.course"))
		return
	# own ships: orders first (they matter most), the figures below
	if s.side == "player" and not s.merchant:
		_orders(parent, [s])
		parent.add_child(HSeparator.new())
	parent.add_child(raster)
	var target = g.by_uid(s.target) if s.target != null else null
	var t_visible: bool = target != null and g.can_see(s.side, target)
	var dist: float = G.hypot(target.x - s.x, target.y - s.y) if target != null else 0.0
	var lead = g.by_uid(s.follow) if s.follow != null else null
	var klein := func(sym: String, txt: String, tip: String, c = null):
		var w := UI.wert(raster, sym, txt, tip, c)
		w.get_child(1).add_theme_font_size_override("font_size", 13)
		return w
	klein.call("speed", "%s / %s kn" % [UI.fmt(s.v / G.KN, 1), UI.fmt(s.stats.speed)], UI.t("col.speed"))
	klein.call("seekarte", "%s°" % UI.fmt(hdg), UI.t("b.i.course") + ((" · " + UI.t("b.i.follows", {"name": lead.name})) if lead != null else ""))
	klein.call("crew", UI.rank_name(s.rank), UI.t("col.crew"))
	klein.call("armour", "%d / %d mm" % [int(s.stats.belt), int(s.stats.deck)], UI.t("col.armour"))
	klein.call("eye", "%d %%" % roundi(s.aim / 1.6 * 100), UI.t("b.i.fc"))
	if s.side == "player" and g.fog:
		klein.call("eye", "%d %%" % roundi(g.weather.factor * s.mods.optics * 100), UI.t("b.i.view"), UI.ACCENT)
	if s.get("mainAmmoMax"):
		klein.call("munition", "%s / %s" % [UI.fmt(s.mainAmmo), UI.fmt(s.mainAmmoMax)], UI.t("b.i.rounds") + ((" · " + UI.t("b.i.secrounds", {"n": UI.fmt(s.secAmmo)})) if s.get("secAmmoMax") else ""))
	var ammo_now := UI.t("b.ammo.he.short" if s.get("ammoNow") == "he" else "b.ammo.ap.short")
	klein.call("guns", ("%s (%s)" % [UI.t("b.dc.auto"), ammo_now]) if s.ammo == "auto" else UI.t(AMMO_NAMES[s.ammo]), UI.t("b.i.ammo"))
	if s.stats.torps:
		var tl := g.torps_left(s)
		var tt := "%d / %d" % [int(tl), int(s.stats.torps)] + " · " + (UI.t("b.i.spent") if not tl else ("%d s" % int(ceil(s.torpReload)) if s.torpReload > 0 else UI.t("adm.ready")))
		klein.call("torpedo", tt, UI.t("de.torpedoes") + ((" · " + UI.t("b.i.tubesout", {"n": int(s.tubesOut)})) if s.get("tubesOut") else ""), UI.BAD if s.get("tubesOut") else null)
	# target on its own line (names can be long)
	UI.wert(parent, "target", ("%s · %s km%s" % [target.name, UI.fmt(dist / 1000, 1), "" if t_visible else " (%s)" % UI.t("b.outofsight")]) if target != null else "–", UI.t("b.target"))
	# damage and special states as coloured chips
	var lage := UI.fluss(parent)
	if s.fire > 0:
		UI.wert(lage, "fire", UI.t("b.i.fire"), UI.t("b.i.fire"), UI.BAD)
	if s.water > 0.5 or s.leaks:
		UI.wert(lage, "water", "%s %%" % UI.fmt(s.water) + ((" · " + UI.t("b.i.leaks" if s.leaks > 1 else "b.i.leak", {"n": int(s.leaks)})) if s.leaks else ""), UI.t("b.i.flooding"), UI.ACCENT)
	if s.dc:
		UI.wert(lage, "reparatur", UI.t("b.i.dc"), UI.t("b.i.dc"), UI.WARN, UI.WARN)
	if s.smokeT > 0:
		UI.wert(lage, "smoke", UI.t("b.i.smoking"), UI.t("b.o.smoke"))
	if s.engine < 1:
		UI.wert(lage, "engine", "%d %%" % roundi(s.engine * 100), UI.t("b.i.engine"), UI.WARN, UI.WARN)
	# turrets: one chip each, the reason in the tooltip
	var arc_name := {"fore": UI.t("b.arc.fore"), "mid": UI.t("b.arc.mid"), "aft": UI.t("b.arc.aft")}
	var tz := UI.fluss(parent)
	var kopf := UI.label(tz, "%d×%d %s" % [int(s.stats.main_turrets), int(s.stats.main_barrels), UI.cal_name(g_.cal)], UI.MUTED, 12)
	kopf.tooltip_text = UI.umbruch(UI.t("b.i.range", {"km": UI.fmt(g_.range / 1000, 1)}))
	kopf.mouse_filter = Control.MOUSE_FILTER_PASS
	for t in s.turrets:
		var st: String
		var c := UI.MUTED
		if t.disabled:
			st = UI.t("b.tu.out")
			c = UI.BAD
		elif t.reload > 0:
			st = UI.t("b.tu.reload", {"n": int(ceil(t.reload))})
			c = UI.WARN
		elif s.get("smokeBlocked"):
			st = UI.t("b.tu.smoke")
		elif not t_visible:
			st = UI.t("b.tu.notarget")
		elif dist > g_.range:
			st = UI.t("b.tu.range")
		elif s.get("mainAmmo") != null and s.mainAmmo <= 0:
			st = UI.t("b.tu.noammo")
			c = UI.BAD
		elif dist > g.fire_range(s, g_):
			st = UI.t("b.tu.hold") if s.fireMode == "hold" else UI.t("b.tu.waiting", {"km": UI.fmt(g.fire_range(s, g_) / 1000, 1)})
		else:
			st = UI.t("b.tu.ready") if t.canFire else UI.t("b.tu.training")
			c = UI.GOOD if t.canFire else UI.MUTED
		var chip := UI.wert(tz, "guns", arc_name.get(t.arc, t.arc), st, c, c)
		chip.get_child(1).add_theme_font_size_override("font_size", 12)
	if s.merchant:
		UI.text(parent, UI.t("b.i.merchant"), true)


## Fleet list: rebuilt only when its rows change; otherwise only the health bars move.
func _flotte_aktualisieren() -> void:
	var teile := []
	for x in g.ships:
		teile.append([x.sunk, x.get("escaped"), shown(x), x.get("seen"), g.selected.has(int(x.uid)), x.follow != null, x.get("slot") != null])
	var sig := str(teile)
	if sig != _flotte_sig:
		_flotte_sig = sig
		_flotte()
		return
	for x in g.ships:
		var b = _flotte_balken.get(int(x.uid))
		if b != null and is_instance_valid(b):
			var f: float = x.hp / maxf(1, x.maxHp)
			if absf(b.value - f) > 0.0005:
				b.value = f
				b.tooltip_text = UI.umbruch("%s / %s" % [UI.fmt(x.hp), UI.fmt(x.maxHp)])
				(b.get_theme_stylebox("fill") as StyleBoxFlat).bg_color = UI.GOOD if f > 0.6 else (UI.WARN if f > 0.3 else UI.BAD)


func _flotte() -> void:
	for c in flotte_box.get_children():
		c.queue_free()
	_flotte_balken.clear()
	for side in ["player", "enemy"]:
		UI.ueberschrift(flotte_box, UI.t("b.own" if side == "player" else "b.foe"), false)
		for x in g.ships:
			if x.side != side:
				continue
			var hidden: bool = side == "enemy" and not shown(x)
			var h := HBoxContainer.new()
			var b := Button.new()
			b.flat = true
			b.focus_mode = Control.FOCUS_NONE
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b.clip_text = true
			b.add_theme_font_size_override("font_size", 12)
			var form := (" · " + UI.t("b.abreast" if x.get("slot") else "b.line")) if x.follow != null else ""
			b.text = "%s  %s%s" % [x.name, UI.hull_type(x.stats.hull), form]
			b.tooltip_text = UI.umbruch(UI.t("b.row.tip"))
			var col := Color("f3c2ba") if side == "enemy" else UI.TEXT
			if x.sunk:
				col = Color(0.5, 0.5, 0.5)
			elif hidden:
				col = UI.MUTED
			if g.selected.has(int(x.uid)):
				col = UI.BRASS
			b.add_theme_color_override("font_color", col)
			var uid_ = int(x.uid)
			b.button_down.connect(func():
				var s = g.any_uid(uid_)
				if s == null or not shown(s):
					return
				if not Input.is_key_pressed(KEY_SHIFT):
					g.selected.clear()
				g.selected[uid_] = true
				var now := Time.get_ticks_msec()
				if _klick_uid == uid_ and now - _klick_t < 400:
					_follow_ship(s)
				_klick_uid = uid_
				_klick_t = now
				panel_t = 0)
			h.add_child(b)
			if x.get("escaped"):
				UI.label(h, UI.t("b.safe"), UI.GOOD, 11)
			elif hidden:
				UI.label(h, UI.t("b.outofsight" if x.seen else "b.notsighted"), UI.MUTED, 11)
			else:
				var hb := UI.hp_balken(x.hp, x.maxHp)
				_flotte_balken[int(x.uid)] = hb
				h.add_child(hb)
			flotte_box.add_child(h)


# ---------------------------------------------------------------------------
# Drawing
# ---------------------------------------------------------------------------

# Ship colours: own ships steel blue, enemies rust red, merchant ships darker hulls with light superstructure
const FARBEN_EIGEN := {"hull": Color("5d7f9e"), "deck": Color("b89b6b"), "house": Color("c9d4de"), "turret": Color("7a95ad")}
const FARBEN_FEIND := {"hull": Color("a14a3e"), "deck": Color("a8875c"), "house": Color("dcc8c2"), "turret": Color("b86a5c")}
const FARBEN_HANDEL_EIGEN := {"hull": Color("3f5a70"), "deck": Color("8f7a5a"), "house": Color("e8e2d2"), "turret": Color("7a95ad")}
const FARBEN_HANDEL_FEIND := {"hull": Color("5a3530"), "deck": Color("8f7a5a"), "house": Color("e8ddd2"), "turret": Color("b86a5c")}


# Ship names are laid out once and then only drawn (text shaping every frame was expensive)
var _namen_cache := {}


func _namenszeile(t: String, font: Font) -> TextLine:
	var tl: TextLine = _namen_cache.get(t)
	if tl == null:
		tl = TextLine.new()
		tl.add_string(t, font, 13)
		_namen_cache[t] = tl
	return tl


func _zeichnen() -> void:
	var ci := karte
	var w := karte.size.x
	var h := karte.size.y
	var sc: float = cam.scale
	var font := get_theme_default_font()
	var tl := to_screen(0, 0)
	var br := to_screen(G.MAP_W, G.MAP_H)
	ci.draw_polygon(PackedVector2Array([Vector2.ZERO, Vector2(w, 0), Vector2(w, h), Vector2(0, h)]),
		PackedColorArray([Color("123a5a"), Color("123a5a"), Color("0d2c46"), Color("0d2c46")]))
	if g.weather.factor < 1:
		ci.draw_rect(Rect2(0, 0, w, h), Color(185 / 255.0, 198 / 255.0, 210 / 255.0, (1 - g.weather.factor) * 0.28))
	_dash_rect(ci, Rect2(tl, br - tl), Color(208 / 255.0, 171 / 255.0, 92 / 255.0, 0.35))
	var gc := Color(1, 1, 1, 0.06)
	var x := 0.0
	while x <= G.MAP_W:
		var p := to_screen(x, 0)
		ci.draw_line(Vector2(p.x, tl.y), Vector2(p.x, br.y), gc)
		x += 5000
	var y := 0.0
	while y <= G.MAP_H:
		var p := to_screen(0, y)
		ci.draw_line(Vector2(tl.x, p.y), Vector2(br.x, p.y), gc)
		y += 5000
	x = 0.0
	while x <= G.MAP_W:
		var p := to_screen(x, 0)
		ci.draw_string(font, Vector2(p.x + 3, tl.y + 12), "%d km" % int(x / 1000), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1, 1, 1, 0.25))
		x += 10000
	_draw_terrain(ci, sc, font)
	if g.night:
		_draw_night(ci, w, h, sc)
	# Wake
	# one fading line per ship instead of a circle per wake point
	for s in g.ships:
		if not shown(s) or s.wake.size() < 2:
			continue
		var wpts := PackedVector2Array()
		var wcols := PackedColorArray()
		for wk in s.wake:
			var age: float = g.time - wk.t
			if age > 120 or age < 0:
				continue
			wpts.append(to_screen(wk.x, wk.y))
			wcols.append(Color(200 / 255.0, 225 / 255.0, 245 / 255.0, 0.22 * (1 - age / 120)))
		if not s.sunk and wpts.size():
			wpts.append(to_screen(s.x - cos(s.heading) * s.L / 2, s.y - sin(s.heading) * s.L / 2))
			wcols.append(Color(200 / 255.0, 225 / 255.0, 245 / 255.0, 0.22))
		if wpts.size() >= 2:
			ci.draw_polyline_colors(wpts, wcols, maxf(2.0, s.B * 1.2 * sc))
	# last known positions
	for key in g.last_known.player:
		var s = g.by_uid(int(key))
		if s == null or shown(s):
			continue
		var k: Dictionary = g.last_known.player[key]
		var age: float = g.time - k.t
		if age > 120:
			continue
		var p := to_screen(k.x, k.y)
		var a := 0.6 * (1 - age / 120)
		var c := Color(240 / 255.0, 165 / 255.0, 154 / 255.0, a)
		ci.draw_arc(p, 9, 0, TAU, 20, c, 1)
		ci.draw_string(font, p + Vector2(-4, 4), "?", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, c)
		ci.draw_string(font, p + Vector2(-60, -13), "%s (vor %d s)" % [k.name, roundi(age)], HORIZONTAL_ALIGNMENT_CENTER, 120, 10, c)
	# Convoy destination
	var ex = g.convoy_exit
	if ex == null:
		for s in g.ships:
			if s.merchant and s.get("exit"):
				ex = {"x": s.exit.x, "y": s.exit.y, "side": s.side}
				break
	if ex != null:
		var a := to_screen(ex.x - 4000, ex.y)
		var b := to_screen(ex.x + 4000, ex.y)
		var c := Color(111 / 255.0, 191 / 255.0, 115 / 255.0, 0.7) if ex.side == "player" else Color(224 / 255.0, 108 / 255.0, 95 / 255.0, 0.7)
		ci.draw_dashed_line(a, b, c, 2, 12)
		ci.draw_string(font, Vector2(a.x, a.y - 6), UI.t("b.convoy.own" if ex.side == "player" else "b.convoy.enemy"), HORIZONTAL_ALIGNMENT_CENTER, b.x - a.x, 11, c)
	if g.land_zone != null:
		var z: Dictionary = g.land_zone
		var c := to_screen(z.x, z.y)
		var e := to_screen(z.x + z.r, z.y)
		var rx := maxf(8, e.x - c.x)
		var ry := maxf(5, rx * 0.45)
		var col := Color(111 / 255.0, 191 / 255.0, 115 / 255.0, 0.7)
		var pts := PackedVector2Array()
		for i in 41:
			var an := TAU * i / 40
			pts.append(c + Vector2(cos(an) * rx, sin(an) * ry))
		ci.draw_polyline(pts, col, 2)
		ci.draw_string(font, Vector2(c.x - 100, c.y + (ry + 14 if g.coast == "north" else -ry - 6)), UI.t("b.landing.zone"), HORIZONTAL_ALIGNMENT_CENTER, 200, 11, col)
		for s in g.ships:
			if not s.get("landSpot") or s.sunk or (s.get("landT") == null and not s.get("landed")):
				continue
			var p := to_screen(s.x, s.y)
			var pct := 100 if s.get("landed") else mini(99, int((g.time - s.landT) / G.LAND_TIME * 100))
			ci.draw_string(font, Vector2(p.x - 40, p.y - 12), "⚓ %d %%" % pct, HORIZONTAL_ALIGNMENT_CENTER, 80, 11, col)
	# Formation lines
	for s in g.ships:
		if s.sunk or s.follow == null:
			continue
		var lead = g.by_uid(s.follow)
		if lead != null:
			ci.draw_dashed_line(to_screen(s.x, s.y), to_screen(lead.x, lead.y), Color(111 / 255.0, 191 / 255.0, 115 / 255.0, 0.35), 1, 3)
	# Selection: range, course, target
	for s in g.ships:
		if s.sunk or not g.selected.has(int(s.uid)) or not shown(s):
			continue
		var p := to_screen(s.x, s.y)
		var rc := Color(111 / 255.0, 191 / 255.0, 115 / 255.0, 0.35) if s.side == "player" else Color(224 / 255.0, 108 / 255.0, 95 / 255.0, 0.35)
		_dash_circle(ci, p, s.stats.main.range * sc, rc)
		if s.waypoint != null:
			var q := to_screen(s.waypoint.x, s.waypoint.y)
			ci.draw_dashed_line(p, q, Color(1, 1, 1, 0.5), 1, 6)
			ci.draw_arc(q, 5, 0, TAU, 16, Color(1, 1, 1, 0.5), 1)
		var ta = g.by_uid(s.torpAttack) if s.torpAttack != null else null
		if ta != null and shown(ta):
			var q := to_screen(ta.x, ta.y)
			ci.draw_dashed_line(p, q, Color(120 / 255.0, 220 / 255.0, 1, 0.85), 1.5, 8)
			ci.draw_string(font, (p + q) / 2 + Vector2(4, -4), "T", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(120 / 255.0, 220 / 255.0, 1, 0.95))
		var t = g.by_uid(s.target) if s.target != null else null
		if t != null and shown(t):
			ci.draw_dashed_line(p, to_screen(t.x, t.y), Color(1, 120 / 255.0, 100 / 255.0, 0.8 if s.manualTarget else 0.4), 1, 4)
	# Ships
	var namen_flaechen: Array[Rect2] = []
	var sicht := Rect2(Vector2(-120, -120), Vector2(w + 240, h + 240))
	# minimum ship size on screen: small at the full map (ships in formation stay apart), larger when zoomed in
	var min_l := lerpf(56.0, 90.0, clampf((sc / _fit_scale() - 1.0) / 6.0, 0.0, 1.0))
	for s in g.ships:
		var age: float = g.time - s.sunkAt if s.sunk else 0.0
		if (s.sunk and age > 40) or s.get("escaped") or not shown(s):
			continue
		var p := to_screen(s.x, s.y)
		if not sicht.has_point(p):
			continue
		var px: float = maxf(sc, min_l / s.L)
		var alpha := maxf(0, 0.6 - age / 60) if s.sunk else 1.0
		ci.draw_set_transform(p, s.heading)
		var mod := Color(1, 1, 1, alpha)
		if s.get("fixed"):
			SZ.battery(ci, s, px)
		else:
			var cols: Dictionary = (FARBEN_EIGEN if s.side == "player" else FARBEN_FEIND).duplicate()
			if s.merchant:
				cols = (FARBEN_HANDEL_EIGEN if s.side == "player" else FARBEN_HANDEL_FEIND).duplicate()
			cols["alpha"] = mod.a
			SZ.top_ship(ci, s, px, cols, 0.0 if s.sunk else float(s.v))
		ci.draw_set_transform(Vector2.ZERO, 0)
		if s.sunk:
			continue
		if g.selected.has(int(s.uid)):
			ci.draw_arc(p, (s.L / 2) * px + 7, 0, TAU, 40, UI.OUTLINE, 4.5, true)
			ci.draw_arc(p, (s.L / 2) * px + 7, 0, TAU, 40, UI.GOOD if s.side == "player" else UI.BAD, 2.0, true)
		if s.fire > 0:
			for i in 3:
				SZ.kreis(ci, p + Vector2(randf_range(-1, 1) * s.L * px * 0.25, randf_range(-3, 3)), 2 + randf() * 3, Color(1, (120 + randf() * 80) / 255.0, 40 / 255.0, 0.5 + randf() * 0.4))
		var ly: float = p.y - (s.L / 2) * px * 0.5 - 18
		var nm: String = ("⚑ " + s.name) if s.get("flag") else s.name
		# names of ships close together would overlap: then only the first one (and selected ships) get a name
		var nz := _namenszeile(nm, font)
		var nb := nz.get_size().x
		# the area covers name and health bar, so that ships in close line ahead do not stack their labels
		var nr := Rect2(p.x - maxf(nb, 46) / 2 - 2, ly - 13, maxf(nb, 46) + 4, 25)
		var frei := g.selected.has(int(s.uid))
		if not frei:
			frei = true
			for q in namen_flaechen:
				if q.intersects(nr):
					frei = false
					break
		if frei:
			namen_flaechen.append(nr)
			var tp := Vector2(p.x - nb / 2, ly - nz.get_line_ascent())
			nz.draw_outline(ci.get_canvas_item(), tp, 4, UI.OUTLINE)
			nz.draw(ci.get_canvas_item(), tp, Color("e3eef8") if s.side == "player" else Color("ffc9bf"))
		var f: float = s.hp / s.maxHp
		if not frei and f > 0.999 and s.water <= 0.5:
			continue   # undamaged ship without room for a label: the ship alone says enough
		ci.draw_rect(Rect2(p.x - 23, ly + 3, 46, 7), UI.OUTLINE)
		ci.draw_rect(Rect2(p.x - 21, ly + 5, 42 * f, 3), UI.GOOD if f > 0.6 else (UI.WARN if f > 0.3 else UI.BAD))
		if s.water > 0.5:
			ci.draw_rect(Rect2(p.x - 23, ly + 10, 46, 5), UI.OUTLINE)
			ci.draw_rect(Rect2(p.x - 21, ly + 11, 42 * minf(1, s.water / 100), 3), UI.ACCENT)
	# Smoke screens
	for c in g.smoke:
		var p := to_screen(c.x, c.y)
		var r := maxf(4, G.smoke_radius(c) * sc)
		var a: float = 0.55 * minf(1, c.t / 5.0) * ((c.life - c.t) / 30.0 if c.t > c.life - 30 else 1.0)
		SZ.kreis(ci, p, r, Color(195 / 255.0, 200 / 255.0, 206 / 255.0, a * 0.7))
		SZ.kreis(ci, p, r * 0.65, Color(205 / 255.0, 210 / 255.0, 215 / 255.0, a * 0.5))
	# Torpedoes
	var own_alive := g.alive("player")
	for t in g.torps:
		if t.side == "enemy":
			var nah := false
			for o in own_alive:
				if G.hypot(o.x - t.x, o.y - t.y) < 4000:
					nah = true
					break
			if not nah:
				continue
		var p := to_screen(t.x, t.y)
		var l := maxf(6, 60 * sc)
		ci.draw_line(p, p - Vector2(cos(t.h), sin(t.h)) * l, Color(170 / 255.0, 230 / 255.0, 1, 0.8) if t.side == "player" else Color(1, 190 / 255.0, 170 / 255.0, 0.85), 1.5)
	# Shells
	for sh in g.shells:
		if sh.t < 0:
			continue
		var f: float = sh.t / sh.T
		var p := to_screen(sh.x0 + (sh.x1 - sh.x0) * f, sh.y0 + (sh.y1 - sh.y0) * f)
		var hgt := 4 * minf(60, sh.range * sc * 0.18 + 6) * f * (1 - f)
		var size_ := 2.0 if sh.big else 1.2
		SZ.kreis(ci, p, size_, Color(0, 0, 0, 0.35))
		SZ.kreis(ci, p - Vector2(0, hgt), size_, Color("ffab5c") if sh.ammo == "he" else (Color("fff3c4") if sh.side == "player" else Color("ffd0b0")))
	# Funnel smoke
	for fx in g.fx:
		fx.t = g.time - fx.t0
	# funnel smoke: many puffs, so the screen transform is done inline
	var wx: float = g.wind.x
	var wy: float = g.wind.y
	var cx: float = cam.x
	var cy: float = cam.y
	var mx := w / 2
	var my := h / 2
	var rauch_d := Color(45 / 255.0, 45 / 255.0, 50 / 255.0)
	var rauch_h := Color(150 / 255.0, 155 / 255.0, 160 / 255.0)
	for fx in g.fx:
		if fx.type != "puff":
			continue
		var ft: float = fx.t
		var k: float = clampf(ft / fx.life, 0, 1)
		var p := Vector2((fx.x + wx * ft - cx) * sc + mx, (fx.y + wy * ft - cy) * sc + my)
		if not sicht.has_point(p):
			continue
		var r := maxf(1.5, (20 + 110 * k) * fx.size * sc)
		if fx.dark:
			SZ.kreis(ci, p, r, Color(rauch_d, 0.32 * (1 - k)))
		else:
			SZ.kreis(ci, p, r, Color(rauch_h, 0.22 * (1 - k)))
	for fx in g.fx:
		if fx.t >= fx.life or fx.t < 0 or fx.type == "puff":
			continue
		var p := to_screen(fx.x, fx.y)
		if not sicht.has_point(p):
			continue
		var k: float = fx.t / fx.life
		match fx.type:
			"splash":
				var r: float = maxf(3, fx.size * 0.12 * sc * 4) * (0.4 + k)
				ci.draw_arc(p, r, 0, TAU, 16, Color(230 / 255.0, 245 / 255.0, 1, 0.8 * (1 - k)), 1.5)
				SZ.kreis(ci, p, r * 0.5, Color(230 / 255.0, 245 / 255.0, 1, 0.35 * (1 - k)))
				var rise := sin(PI * minf(1, k / 0.7))
				if rise > 0.02:
					var zoom_f := clampf(sc * 40, 0.6, 1.4)
					var hgt: float = (4 + fx.size * 0.04) * zoom_f * rise
					var cw: float = maxf(1.2, (1.5 + fx.size * 0.006) * zoom_f)
					ci.draw_rect(Rect2(p.x - cw, p.y - hgt, cw * 2, hgt), Color(235 / 255.0, 245 / 255.0, 1, 0.6 * (1 - k)))
			"hit":
				var r: float = maxf(4, fx.size * 0.02) * (0.5 + k)
				SZ.kreis(ci, p, r, Color(1, 160 / 255.0, 60 / 255.0, 1 - k) if fx.pen else Color(1, 240 / 255.0, 200 / 255.0, 0.8 * (1 - k)))
			"flash":
				SZ.kreis(ci, p, maxf(2, fx.size * 0.012) * (1 + k), Color(1, 220 / 255.0, 150 / 255.0, 0.9 * (1 - k)))
				SZ.kreis(ci, p + Vector2(4 * k, -4 * k), 3 + 6 * k, Color(160 / 255.0, 160 / 255.0, 160 / 255.0, 0.3 * (1 - k)))
			"boom":
				var r: float = maxf(8, fx.size * sc) * (0.3 + k)
				SZ.kreis(ci, p, r, Color(1, (140 + 80 * (1 - k)) / 255.0, 60 / 255.0, 0.85 * (1 - k)))
				SZ.kreis(ci, p - Vector2(0, r * 0.3), r * 0.7, Color(40 / 255.0, 40 / 255.0, 40 / 255.0, 0.5 * (1 - k)))
			"marker":
				ci.draw_arc(p, 4 + 14 * k, 0, TAU, 20, Color(111 / 255.0, 191 / 255.0, 115 / 255.0, 1 - k), 2)
	if box != null:
		var r := Rect2(Vector2(minf(box.sx, box.ex), minf(box.sy, box.ey)), Vector2(absf(box.ex - box.sx), absf(box.ey - box.sy)))
		ci.draw_rect(r, Color(111 / 255.0, 191 / 255.0, 115 / 255.0, 0.12))
		ci.draw_rect(r, Color(111 / 255.0, 191 / 255.0, 115 / 255.0, 0.9), false, 1)
	_draw_minimap(ci, w, h)
	var km := sc * 1000
	var len := 1 if km > 60 else (5 if km > 12 else 10)
	ci.draw_line(Vector2(w - 20 - len * km, h - 32), Vector2(w - 20, h - 32), Color(1, 1, 1, 0.6))
	ci.draw_string(font, Vector2(w - 120, h - 38), "%d km" % len, HORIZONTAL_ALIGNMENT_RIGHT, 100, 11, Color(1, 1, 1, 0.7))


func _dash_rect(ci: CanvasItem, r: Rect2, c: Color) -> void:
	ci.draw_dashed_line(r.position, Vector2(r.end.x, r.position.y), c, 1, 10)
	ci.draw_dashed_line(Vector2(r.end.x, r.position.y), r.end, c, 1, 10)
	ci.draw_dashed_line(r.end, Vector2(r.position.x, r.end.y), c, 1, 10)
	ci.draw_dashed_line(Vector2(r.position.x, r.end.y), r.position, c, 1, 10)


func _dash_circle(ci: CanvasItem, p: Vector2, r: float, c: Color) -> void:
	var n := clampi(int(r / 6), 16, 160)
	for i in n:
		if i % 2:
			continue
		ci.draw_arc(p, r, TAU * i / n, TAU * (i + 1) / n, 3, c, 1)


func _draw_terrain(ci: CanvasItem, sc: float, font: Font) -> void:
	if g.coast:
		var edge := -30000.0 if g.coast == "north" else G.MAP_H + 30000
		var line := PackedVector2Array()
		var x := -30000.0
		while x <= G.MAP_W + 30000:
			line.append(to_screen(x, g.coast_y(x)))
			x += 400
		var poly := PackedVector2Array([to_screen(-30000, edge)])
		poly.append_array(line)
		poly.append(to_screen(G.MAP_W + 30000, edge))
		ci.draw_colored_polygon(poly, Color("34402f"))
		ci.draw_polyline(line, Color(214 / 255.0, 196 / 255.0, 140 / 255.0, 0.75), maxf(1.5, 150 * sc))
	for m in g.mines:
		var p := to_screen(m.x, m.y)
		var r: float = m.r * sc
		SZ.kreis(ci, p, r, Color(224 / 255.0, 108 / 255.0, 95 / 255.0, 0.08))
		var d := -r
		while d < r:
			var hh := sqrt(maxf(0, r * r - d * d))
			ci.draw_line(p + Vector2(d, hh), p + Vector2(d, -hh), Color(224 / 255.0, 108 / 255.0, 95 / 255.0, 0.15))
			d += 10
		_dash_circle(ci, p, r, Color(224 / 255.0, 108 / 255.0, 95 / 255.0, 0.7))
		if r > 22:
			ci.draw_string(font, p + Vector2(-60, 4), "✳ " + UI.t("b.minefield"), HORIZONTAL_ALIGNMENT_CENTER, 120, 11, Color(240 / 255.0, 165 / 255.0, 154 / 255.0, 0.9))


func _draw_night(ci: CanvasItem, w: float, h: float, sc: float) -> void:
	ci.draw_rect(Rect2(0, 0, w, h), Color(2 / 255.0, 6 / 255.0, 16 / 255.0, 0.62))
	for f in g.flares:
		var rise := minf(1, f.t / 3.0)
		var fade: float = (f.life - f.t) / 15.0 if f.t > f.life - 15 else 1.0
		var a := 0.22 * rise * fade
		var p := to_screen(f.x, f.y)
		var r := maxf(8, G.FLARE_RADIUS * sc)
		for i in 5:
			SZ.kreis(ci, p, r * (1 - i * 0.18), Color(1, 235 / 255.0, 190 / 255.0, a * 0.3))
		SZ.kreis(ci, p, 2.5, Color(1, 250 / 255.0, 230 / 255.0, 0.9 * fade))
	for s in g.ships:
		if not s.light or g.gone(s) or not shown(s):
			continue
		var t = g.by_uid(s.target) if s.target != null else null
		var nah: bool = t != null and G.hypot(t.x - s.x, t.y - s.y) <= G.LIGHT_RANGE
		var dir: float = atan2(t.y - s.y, t.x - s.x) if nah else s.heading
		var len: float = (G.hypot(t.x - s.x, t.y - s.y) + 300 if nah else G.LIGHT_RANGE) * sc
		var p := to_screen(s.x, s.y)
		var spread := 2.5 * G.DEG
		ci.draw_polygon(PackedVector2Array([p, p + Vector2(cos(dir - spread), sin(dir - spread)) * len, p + Vector2(cos(dir + spread), sin(dir + spread)) * len]),
			PackedColorArray([Color(1, 250 / 255.0, 215 / 255.0, 0.45), Color(1, 250 / 255.0, 215 / 255.0, 0.05), Color(1, 250 / 255.0, 215 / 255.0, 0.05)]))


func _draw_minimap(ci: CanvasItem, w: float, h: float) -> void:
	var r := minimap_rect()
	var k := r.size.x / G.MAP_W
	var P := func(x: float, y: float) -> Vector2: return r.position + Vector2(x * k, y * k)
	ci.draw_rect(r, Color(8 / 255.0, 24 / 255.0, 40 / 255.0, 0.88))
	if g.coast:
		var edge := 0.0 if g.coast == "north" else G.MAP_H
		var poly := PackedVector2Array([P.call(0, edge)])
		var x := 0.0
		while x <= G.MAP_W:
			poly.append(P.call(x, g.coast_y(x)))
			x += 2000
		poly.append(P.call(G.MAP_W, edge))
		ci.draw_colored_polygon(poly, Color("3d4a35"))
	for m in g.mines:
		ci.draw_arc(P.call(m.x, m.y), maxf(2, m.r * k), 0, TAU, 16, Color(224 / 255.0, 108 / 255.0, 95 / 255.0, 0.8), 1)
	for c in g.smoke:
		SZ.kreis(ci, P.call(c.x, c.y), maxf(1.5, G.smoke_radius(c) * k), Color(200 / 255.0, 205 / 255.0, 212 / 255.0, 0.35))
	for s in g.ships:
		if g.gone(s) or not shown(s):
			continue
		var p: Vector2 = P.call(s.x, s.y)
		var size_ := 3.0 if s.stats.displacement > 15000 else (2.4 if s.stats.displacement > 5000 else 1.8)
		SZ.kreis(ci, p, size_, Color("8fd0ff") if s.side == "player" else Color("ff8a7a"))
		if g.selected.has(int(s.uid)):
			ci.draw_arc(p, size_ + 2, 0, TAU, 12, Color.WHITE, 1)
	var a := to_world(Vector2.ZERO)
	var b := to_world(Vector2(w, h))
	var pa: Vector2 = P.call(clampf(a.x, 0, G.MAP_W), clampf(a.y, 0, G.MAP_H))
	var pb: Vector2 = P.call(clampf(b.x, 0, G.MAP_W), clampf(b.y, 0, G.MAP_H))
	ci.draw_rect(Rect2(pa, pb - pa), Color(1, 1, 1, 0.75), false, 1)
	ci.draw_rect(r, Color(208 / 255.0, 171 / 255.0, 92 / 255.0, 0.6), false, 1)
