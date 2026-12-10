extends Control
## Main interface like main.js: header with resources, pages harbour, facilities, admiralty staff, sea chart,
## design, shipyard, fleet, research, battle. The game world runs locally (welt.gd) and is saved in user://.

const KlangSkript = preload("res://skripte/klang.gd")
const SZ = preload("res://skripte/schiffzeichnung.gd")
const TABS := ["hafen", "anlagen", "admiralstab", "seekarte", "konstruktion", "werft", "flotte", "forschung", "gefecht"]
## Pages that fill exactly the window height (their lists scroll inside)
const VOLLE_HOEHE := ["hafen", "flotte", "werft", "konstruktion", "gefecht"]
const TIMED := ["bau", "reparatur", "munition", "umbau", "aktivierung"]
const BELL_EVENTS := ["ev.stufe", "ev.launched", "ev.repaired", "ev.refitted", "ev.reactivated", "ev.research.unlock", "ev.research.done",
	"ev.upgrade.done", "ev.promoted", "ev.era", "ev.year", "ev.appointed", "ev.healed", "ev.control.won", "ev.control.lost",
	"ev.alarm", "ev.offensive.lost", "ev.campaign.won"]
const ANLAGE_DATEI := {"steelworks": "stahlwerk", "shipyard": "werft", "docks": "docks", "school": "marineschule", "lab": "forschung"}
const BUILDINGS := ["steelworks", "shipyard", "docks", "school", "lab"]

var welt: Welt
var klang
var cfg: Dictionary
var st: Dictionary
var fetched_at := 0.0
var last_event = null
var tab := "hafen"
var picked := {}
var pick_init := false
var highlight = null
var admiral_id = null
var archive: Array = []
var fog_wahl := false
var exercise_enemy := ""

var _tab_knoepfe := {}
var _res := {}
var _scroll: ScrollContainer
var _inhalt: VBoxContainer
var _seiten := {}
var _konstruktion: Konstruktion
var _toasts: VBoxContainer
var _countdowns := []
var _fortschritte := []
var _gefecht: GefechtAnsicht = null
var _app: Control
var _takt := 0.0
var _datei_dialog: FileDialog
var _flotte_wahl = null
var _leiste: Control
var _schmal := false   # narrow window (or large interface size): the rail shows icons only
var _werft_wahl = null


func _ready() -> void:
	Sprache.laden(Speicher.einst("lang", _systemsprache()))
	get_tree().auto_accept_quit = false
	theme = UI.theme()
	get_window().content_scale_factor = float(Speicher.einst("ui_scale", 1.0))
	welt = Welt.new()
	welt.dev_erlaubt = OS.is_debug_build() or "--testhilfe" in OS.get_cmdline_user_args() or Speicher.einst("testhilfe", false)
	Speicher.laden(welt)
	klang = KlangSkript.new()
	add_child(klang)
	klang.volume = Speicher.einst("volume", 0.6)
	klang.muted = Speicher.einst("muted", false)
	klang.set_volume(klang.volume)
	fog_wahl = Speicher.einst("fog", false)
	exercise_enemy = Speicher.einst("exerciseEnemy", "")
	tab = Speicher.einst("tab", "hafen")
	cfg = welt.handle("config")
	UI.waehrung = cfg.nation.currency
	_bauen()
	refresh()
	_load_archive()
	switch_tab(tab if tab in TABS else "hafen")
	_testargumente()


## Test helpers: --fenster=<W>x<H> --dialog=umbau|bericht|akte|nation --tab=<page> --dev=<action,…> --gefecht --zoom=<factor> --screenshot=<file.png> (then quit)
func _testargumente() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var teile := a.trim_prefix("--").split("=", true, 1)
		args[teile[0]] = teile[1] if teile.size() > 1 else ""
	if args.has("fenster"):
		var wh: PackedStringArray = args.fenster.split("x")
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(wh[0]), int(wh[1]))
		get_window().position = Vector2i(0, 0)
	if args.has("dev"):
		welt.dev_erlaubt = true
		for a in args.dev.split(","):
			api("dev", {"action": a})
		refresh()
	if args.has("tab"):
		switch_tab(args.tab)
	if args.has("gefecht") and st.missions.size():
		_pick_largest(st.ships.filter(func(x): return x.status == "bereit"))
		pick_init = true
		var d = api("battle/start", {"mission_id": st.missions[int(args.get("mission", "0"))].id, "ship_ids": picked.keys(), "fog": args.has("nebel")})
		if d != null:
			_enter_battle(d)
		if args.gefecht in ["start", "ende"] and _gefecht != null:
			_gefecht._start_fight()
		if args.has("tempo") and _gefecht != null:
			_gefecht.g.speed_idx = int(args.tempo)
		if args.has("zoom") and _gefecht != null:
			await get_tree().create_timer(0.5).timeout
			for sh in _gefecht.g.ships:
				if sh.side == "player":
					_gefecht._follow_ship(sh)
					_gefecht.cam.scale = _gefecht._fit_scale() * float(args.zoom)
					break
		if args.gefecht == "ende" and _gefecht != null:
			# compute to the end without waiting (both sides on auto control)
			while not _gefecht.g.ended and _gefecht.g.time < 8000:
				_gefecht.g.step(0.1)
			_gefecht._nach_ende()
	if args.has("wiederholung"):
		await get_tree().process_frame
		if _gefecht != null:
			_gefecht._schliessen(null)
			await get_tree().process_frame
		_load_archive()
		if archive.size():
			_replay(archive[0].id)
			_gefecht.rtime = float(args.wiederholung) if args.wiederholung != "" else 300.0
	if args.has("dialog"):
		await get_tree().process_frame
		if _gefecht != null and is_instance_valid(_gefecht) and args.dialog == "bericht":
			_gefecht._schliessen(null)
			await get_tree().process_frame
			_load_archive()
		match args.dialog:
			"umbau":
				for x in st.ships:
					if x.status == "bereit" and x.stats.hull == "dd":
						_show_refit(x.id)
						break
			"bericht":
				if archive.size():
					_show_report(archive[0].id)
			"akte":
				_show_admiral(st.admirals[0].id)
			"nation":
				_neues_spiel(true)
	if args.has("screenshot"):
		await get_tree().create_timer(float(args.get("warten", "2.5"))).timeout
		print("FPS %d" % Engine.get_frames_per_second())
		get_viewport().get_texture().get_image().save_png(args.screenshot)
		get_tree().quit()


func _systemsprache() -> String:
	return "de" if OS.get_locale_language() == "de" else "en"


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		if _gefecht != null and is_instance_valid(_gefecht):
			_gefecht.speichern_vor_ende()
		if welt.S != null:
			welt.handle("state")
			Speicher.sichern(welt)
		get_tree().quit()


# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------

func _bauen() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = UI.BG
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	_app = HBoxContainer.new()
	_app.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_app.add_theme_constant_override("separation", 0)
	add_child(_app)
	_schmal = _ist_schmal()
	_leiste_bauen()
	get_viewport().size_changed.connect(func():
		if _ist_schmal() != _schmal:
			_schmal = _ist_schmal()
			_leiste.queue_free()
			_res.clear()
			_tab_knoepfe.clear()
			_leiste_bauen()
			_app.move_child(_leiste, 0)
			switch_tab(tab)
			_render_resources())
	var rechts := VBoxContainer.new()
	rechts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rechts.add_theme_constant_override("separation", 0)
	_app.add_child(rechts)
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# wide tables scroll sideways instead of making the whole window wider
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	rechts.add_child(_scroll)
	_scroll.resized.connect(func(): if tab in VOLLE_HOEHE or tab in ["forschung", "anlagen", "admiralstab"]: _render_tab.call_deferred())
	var rand := MarginContainer.new()
	rand.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for s in ["left", "right", "top", "bottom"]:
		rand.add_theme_constant_override("margin_" + s, 16)
	_scroll.add_child(rand)
	_inhalt = VBoxContainer.new()
	_inhalt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rand.add_child(_inhalt)
	for k in TABS:
		var seite := VBoxContainer.new()
		seite.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		seite.add_theme_constant_override("separation", 12)
		seite.visible = false
		_inhalt.add_child(seite)
		_seiten[k] = seite
	_konstruktion = Konstruktion.new()
	_seiten.konstruktion.add_child(_konstruktion)
	_konstruktion.einrichten(self, cfg)
	_toasts = VBoxContainer.new()
	_toasts.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_toasts.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_toasts.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_toasts.position = Vector2(-20, -20)
	_toasts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_toasts)
	_datei_dialog = FileDialog.new()
	_datei_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_datei_dialog.use_native_dialog = true
	_datei_dialog.filters = PackedStringArray(["*.json ; JSON"])
	add_child(_datei_dialog)


func _ist_schmal() -> bool:
	return get_viewport().get_visible_rect().size.x < 1150


## Command rail on the left: name, resources, pages and settings (leaves the full height for the pages)
func _leiste_bauen() -> void:
	var leiste := PanelContainer.new()
	var ls := StyleBoxFlat.new()
	ls.bg_color = Color("101e2b")
	ls.border_color = UI.OUTLINE
	ls.border_width_right = 2
	ls.content_margin_left = 10
	ls.content_margin_right = 10
	ls.content_margin_top = 10
	ls.content_margin_bottom = 10
	leiste.add_theme_stylebox_override("panel", ls)
	leiste.custom_minimum_size.x = 74 if _schmal else 206
	if _schmal:
		ls.content_margin_left = 6
		ls.content_margin_right = 6
	_leiste = leiste
	_app.add_child(leiste)
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	leiste.add_child(sc)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 3)
	sc.add_child(v)
	# name and flag
	var kopf := HBoxContainer.new()
	kopf.add_theme_constant_override("separation", 7)
	v.add_child(kopf)
	kopf.add_child(Symbol.neu("hafen", 24, UI.BRASS))
	if _schmal:
		kopf.alignment = BoxContainer.ALIGNMENT_CENTER
		kopf.tooltip_text = UI.umbruch("%s · %s" % [UI.t("app.title"), cfg.nation.navy])
		kopf.mouse_filter = Control.MOUSE_FILTER_PASS
	var brand := UI.label(kopf, UI.t("app.title"), UI.BRASS, 22)
	brand.visible = not _schmal
	brand.add_theme_font_override("font", UI.serif)
	brand.add_theme_color_override("font_outline_color", UI.OUTLINE)
	brand.add_theme_constant_override("outline_size", 4)
	brand.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var fl := Flagge.neu(cfg.nation.id, 14)
	fl.tooltip_text = UI.umbruch("%s – %s" % [cfg.nation.name, cfg.nation.navy])
	fl.mouse_filter = Control.MOUSE_FILTER_PASS
	fl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	kopf.add_child(fl)
	fl.visible = not _schmal
	var marine := UI.label(v, cfg.nation.navy, UI.MUTED, 12)
	marine.visible = not _schmal
	marine.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	marine.clip_text = true
	# resources: one tile per value, the rate below in small print
	var res := PanelContainer.new()
	var rs := StyleBoxFlat.new()
	rs.bg_color = Color("0a1520")
	rs.border_color = UI.OUTLINE
	rs.set_border_width_all(2)
	rs.set_corner_radius_all(3)
	rs.set_content_margin_all(4 if _schmal else 8)
	res.add_theme_stylebox_override("panel", rs)
	v.add_child(res)
	var rv := VBoxContainer.new()
	rv.add_theme_constant_override("separation", 2)
	res.add_child(rv)
	for r in [["year", "res.year", ""], ["money", "res.money", UI.waehrung], ["steel", "res.steel", "t"], ["sailors", "res.sailors", ""], ["prestige", "res.prestige", ""]]:
		var zeile := HBoxContainer.new()
		zeile.add_theme_constant_override("separation", 3 if _schmal else 6)
		zeile.tooltip_text = UI.umbruch(UI.t(r[1] + ".tip"))
		zeile.mouse_filter = Control.MOUSE_FILTER_PASS
		rv.add_child(zeile)
		var rsym := Symbol.neu(r[0], 12 if _schmal else 15, {"money": UI.BRASS, "steel": Color("9fb4c8"), "sailors": UI.ACCENT, "prestige": UI.BRASS, "year": Color("c9d4de")}[r[0]])
		rsym.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		zeile.add_child(rsym)
		var name_ := UI.label(zeile, UI.t(r[1]), UI.MUTED, 12)
		name_.visible = not _schmal
		name_.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_.mouse_filter = Control.MOUSE_FILTER_PASS
		var wert := UI.label(zeile, "–", UI.TEXT, 11 if _schmal else 15)
		wert.mouse_filter = Control.MOUSE_FILTER_PASS
		wert.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if _schmal else HORIZONTAL_ALIGNMENT_RIGHT
		var einheit := UI.label(zeile, r[2], UI.MUTED, 12)
		einheit.visible = r[2] != "" and not _schmal
		var rate := UI.label(rv, "", UI.GOOD, 11)
		rate.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		rate.visible = r[0] in ["money", "steel", "sailors"] and not _schmal
		rate.add_theme_constant_override("line_spacing", 0)
		_res[r[0]] = {"v": wert, "rate": rate, "einheit": einheit, "zeile": zeile, "tip": UI.t(r[1] + ".tip")}
	var abstand := Control.new()
	abstand.custom_minimum_size.y = 6
	v.add_child(abstand)
	# pages
	for k in TABS:
		var b := Button.new()
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size.y = 28 if _schmal else 34
		for z in ["normal", "hover", "pressed", "hover_pressed"]:
			b.add_theme_stylebox_override(z, _nav_box(z))
		b.pressed.connect(func(): switch_tab(k))
		var h := HBoxContainer.new()
		h.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		h.offset_left = 0 if _schmal else 12
		h.add_theme_constant_override("separation", 10)
		if _schmal:
			h.alignment = BoxContainer.ALIGNMENT_CENTER
			b.tooltip_text = UI.umbruch(UI.t("tab." + k))
		h.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(h)
		var sym := Symbol.neu(k, 18, Color("b4c4d4"))
		h.add_child(sym)
		var l := UI.label(h, UI.t("tab." + k), UI.TEXT, 15)
		l.visible = not _schmal
		l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.set_meta("symbol", sym)
		b.set_meta("text", l)
		v.add_child(b)
		_tab_knoepfe[k] = b
	var rest := Control.new()
	rest.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rest.custom_minimum_size.y = 8
	v.add_child(rest)
	# settings
	var unten: BoxContainer = VBoxContainer.new() if _schmal else HBoxContainer.new()
	unten.add_theme_constant_override("separation", 6)
	v.add_child(unten)
	var mute := UI.knopf(unten, "", Callable(), "", UI.t("btn.mute.tip"))
	mute.custom_minimum_size = Vector2(42, 32)
	var ms := Symbol.neu("mute" if klang.muted else "sound", 18, Color("c9d4de"))
	ms.set_anchors_preset(Control.PRESET_CENTER)
	ms.offset_left = -9
	ms.offset_top = -9
	ms.offset_right = 9
	ms.offset_bottom = 9
	mute.add_child(ms)
	mute.pressed.connect(func():
		klang.toggle_mute()
		Speicher.einst_setzen("muted", klang.muted)
		if not klang.muted:
			klang.bell()
		ms.setzen("mute" if klang.muted else "sound"))
	var groesse := UI.knopf(unten, "", Callable(), "", UI.t("ui.size.tip"))
	groesse.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	groesse.text = "%d %%" % roundi(get_window().content_scale_factor * 100)
	groesse.pressed.connect(func():
		var stufen := [0.85, 1.0, 1.15, 1.3]
		var i := 0
		for j in stufen.size():
			if absf(stufen[j] - get_window().content_scale_factor) < 0.01:
				i = j
		var f: float = stufen[(i + 1) % stufen.size()]
		get_window().content_scale_factor = f
		Speicher.einst_setzen("ui_scale", f)
		groesse.text = "%d %%" % roundi(f * 100))
	UI.knopf(unten, UI.t("lang.switch"), func():
		Speicher.einst_setzen("lang", "en" if Sprache.lang == "de" else "de")
		get_tree().reload_current_scene(), "", UI.t("lang.switch.tip"))


## Page button in the rail: flat; the active page gets a brass bar on the left
func _nav_box(zustand: String) -> StyleBoxFlat:
	var b := StyleBoxFlat.new()
	b.set_corner_radius_all(3)
	b.anti_aliasing = false
	match zustand:
		"normal":
			b.bg_color = Color(0, 0, 0, 0)
		"hover":
			b.bg_color = Color("1b3148")
		"pressed", "hover_pressed":
			b.bg_color = Color("223d58")
			b.border_color = UI.BRASS
			b.border_width_left = 4
	return b


func switch_tab(k: String) -> void:
	tab = k
	Speicher.einst_setzen("tab", k)
	for t in TABS:
		_seiten[t].visible = t == k
		var b: Button = _tab_knoepfe[t]
		b.button_pressed = t == k
		b.get_meta("symbol").setzen(t, UI.BRASS if t == k else Color("b4c4d4"))
		b.get_meta("text").add_theme_color_override("font_color", UI.BRASS if t == k else UI.TEXT)
	_render_tab()
	_scroll.scroll_vertical = 0


# ---------------------------------------------------------------------------
# Interface
# ---------------------------------------------------------------------------

func api(path: String, body = {}):
	var r := welt.handle(path, body)
	if r.has("_fehler"):
		toast(str(r._fehler), "error")
		return null
	if welt.geaendert:
		Speicher.sichern(welt)
	return r


func refresh() -> void:
	var s = api("state")
	if s == null:
		return
	var newest = s.events[0] if s.events.size() else null
	if last_event != null and newest != null and newest.t > last_event:
		var fresh: Array = s.events.filter(func(e): return e.t > last_event)
		if fresh.any(func(e): return e.k in BELL_EVENTS):
			klang.bell()
		for e in fresh:
			if e.k == "ev.alarm":
				toast(e.text, "error")
	last_event = newest.t if newest != null else last_event
	st = s
	fetched_at = welt.now()
	_render_resources()
	_render_tab()
	_konstruktion.set_unlocks(st.unlocks)
	_konstruktion.set_designs(st.designs)


func _load_archive() -> void:
	var r = api("battles")
	if r != null:
		archive = r.battles
		if tab == "gefecht":
			_render_tab()


func toast(msg: String, kind: String = "info") -> void:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = {"error": Color("4a1f1c"), "good": Color("1d3a22")}.get(kind, UI.PANEL2)
	sb.border_color = {"error": UI.BAD, "good": UI.GOOD}.get(kind, UI.BRASS_DIM)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	p.add_theme_stylebox_override("panel", sb)
	p.custom_minimum_size.x = 320
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var l := Label.new()
	l.text = msg
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = 300
	p.add_child(l)
	_toasts.add_child(p)
	get_tree().create_timer(6.0 if kind == "error" else 4.0).timeout.connect(p.queue_free)


func frage(text: String, ok: Callable) -> void:
	var d := ConfirmationDialog.new()
	d.title = UI.t("app.title")
	d.dialog_text = text
	d.dialog_autowrap = true
	d.min_size = Vector2i(420, 0)
	d.cancel_button_text = UI.t("common.cancel") if UI.t("common.cancel") != "common.cancel" else "Abbrechen"
	add_child(d)
	d.confirmed.connect(ok)
	d.confirmed.connect(d.queue_free)
	d.canceled.connect(d.queue_free)
	d.popup_centered()


func eingabe(text: String, vorgabe: String, ok: Callable) -> void:
	var d := ConfirmationDialog.new()
	d.title = text
	var le := LineEdit.new()
	le.text = vorgabe
	le.max_length = 40
	le.custom_minimum_size.x = 320
	d.add_child(le)
	d.register_text_enter(le)
	add_child(d)
	d.confirmed.connect(func(): ok.call(le.text))
	d.confirmed.connect(d.queue_free)
	d.canceled.connect(d.queue_free)
	d.popup_centered()
	le.grab_focus.call_deferred()


## Window above the game (like .modal in the browser); returns the content
func fenster(breite: float = 820) -> VBoxContainer:
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	var c := CenterContainer.new()
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.add_child(c)
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(minf(breite, size.x - 40), 0)
	c.add_child(p)
	var max_h := minf(size.y - 60, 700) - 50   # room for the close row and padding
	var aussen := VBoxContainer.new()
	p.add_child(aussen)
	var z := HBoxContainer.new()
	aussen.add_child(z)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	z.add_child(sp)
	UI.knopf(z, "✕", dim.queue_free, "small", UI.t("common.close"))
	dim.gui_input.connect(func(e): if e is InputEventMouseButton and e.pressed and not p.get_global_rect().has_point(e.global_position): dim.queue_free())
	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	aussen.add_child(sc)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(v)
	v.set_meta("dim", dim)
	# The dialog grows with its content and scrolls only beyond the window height.
	var hoehe := func():
		if is_instance_valid(v) and is_instance_valid(sc):
			sc.custom_minimum_size.y = minf(v.get_combined_minimum_size().y, max_h)
			p.size.y = 0
	v.minimum_size_changed.connect(hoehe)
	hoehe.call_deferred()
	return v


# ---------------------------------------------------------------------------
# Tick: resources, countdowns and progress bars
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	_takt -= delta
	if _takt > 0 or st.is_empty() or (_gefecht != null and is_instance_valid(_gefecht)):
		return
	_takt = 1.0
	_render_resources()
	var due := false
	var now := welt.now()
	for c in _countdowns:
		if not is_instance_valid(c[0]):
			continue
		var left: float = c[1] - now
		c[0].text = UI.fmt_dur(left)
		if left <= 0 and left > -3:
			due = true
	for p in _fortschritte:
		if is_instance_valid(p[0]):
			p[0].value = clampf(1 - (p[1] - now) / maxf(1, p[2]), 0, 1)
	if due or now - fetched_at > 30:
		refresh()


func _live() -> Dictionary:
	var p: Dictionary = st.player
	var minutes := (welt.now() - fetched_at) / 60
	return {"money": p.money + p.income * minutes, "steel": p.steel + p.steel_rate * minutes, "sailors": p.sailors + p.sailor_rate * minutes}


func _render_resources() -> void:
	if st.is_empty():
		return
	var r := _live()
	var p: Dictionary = st.player
	_res.year.v.text = str(st.era.year)
	_res.money.v.text = UI.fmt(r.money)
	_res.money.rate.text = "%s%s/min" % ["+" if p.income >= 0 else "", UI.fmt(p.income)]
	_res.money.rate.add_theme_color_override("font_color", UI.GOOD if p.income >= 0 else UI.BAD)
	_res.steel.v.text = UI.fmt(r.steel)
	_res.steel.rate.text = "+%s/min" % UI.fmt(p.steel_rate)
	_res.sailors.v.text = UI.fmt(floor(r.sailors))
	_res.sailors.rate.text = "+%s/min" % UI.fmt(p.sailor_rate)
	_res.prestige.v.text = UI.fmt(p.prestige)
	var zahl := {"money": r.money, "steel": r.steel, "sailors": floor(r.sailors), "prestige": p.prestige}
	for k in _res:
		var e: Dictionary = _res[k]
		var voll := "%s %s %s" % [e.v.text, e.einheit.text, e.rate.text if e.rate.visible or _schmal else ""]
		e.zeile.tooltip_text = UI.umbruch("%s\n%s" % [voll.strip_edges(), e.tip])
		if _schmal and k != "year":
			e.v.text = _kurz(zahl[k])


## 560037 → 560 k, 1234567 → 1,2 M (narrow rail)
func _kurz(x: float) -> String:
	if absf(x) >= 1e6:
		return UI.fmt(x / 1e6, 1) + " M"
	if absf(x) >= 1e4:
		return UI.fmt(x / 1e3) + " k"
	return UI.fmt(x)


## Sentence with a countdown in place of {time}
func _zeit_satz(parent: Node, key: String, params: Dictionary, until: float, klein: bool = false, farbe = null) -> HFlowContainer:
	var p := params.duplicate()
	p.time = "§"
	var teile := UI.t(key, p).split("§")
	var f := HFlowContainer.new()
	f.add_theme_constant_override("h_separation", 0)
	f.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(f)
	var stueck := func(txt: String):
		for wort in UI.html(txt).split(" ", false):
			var r := RichTextLabel.new()
			r.bbcode_enabled = true
			r.fit_content = true
			r.autowrap_mode = TextServer.AUTOWRAP_OFF
			r.scroll_active = false
			r.text = wort + " "
			if klein:
				r.add_theme_font_size_override("normal_font_size", 12)
				r.add_theme_color_override("default_color", UI.MUTED)
			if farbe != null:
				r.add_theme_color_override("default_color", farbe)
			f.add_child(r)
	stueck.call(teile[0])
	var l := _countdown(f, until, klein)
	l.add_theme_color_override("font_color", UI.BRASS if not klein else UI.TEXT)
	l.text += " "
	if teile.size() > 1:
		stueck.call(teile[1])
	return f


func _countdown(parent: Node, until: float, klein: bool = true) -> Label:
	var l := UI.label(parent, UI.fmt_dur(until - welt.now()), UI.MUTED if klein else UI.TEXT, 12 if klein else 0)
	_countdowns.append([l, until])
	return l


func _fortschritt(parent: Node, ready_at: float, total: float, breite: float = 200) -> ProgressBar:
	var f := clampf(1 - (ready_at - welt.now()) / maxf(1, total), 0, 1)
	var b := UI.balken(parent, f, breite, UI.ACCENT)
	_fortschritte.append([b, ready_at, total])
	return b


func _leeren(k: String) -> VBoxContainer:
	var s: VBoxContainer = _seiten[k]
	for c in s.get_children():
		c.queue_free()
	return s


func _render_tab() -> void:
	if st.is_empty():
		return
	_countdowns = _countdowns.filter(func(c): return is_instance_valid(c[0]) and not _seiten[tab].is_ancestor_of(c[0]))
	_fortschritte = _fortschritte.filter(func(c): return is_instance_valid(c[0]) and not _seiten[tab].is_ancestor_of(c[0]))
	match tab:
		"hafen": _render_hafen()
		"anlagen": _render_anlagen()
		"admiralstab": _render_admiralstab()
		"seekarte": _render_seekarte()
		"werft": _render_werft()
		"flotte": _render_flotte()
		"forschung": _render_forschung()
		"gefecht": _render_gefecht()
		"konstruktion": _konstruktion.hoehe_setzen(_seitenhoehe())


func _hinweis(parent: Node, bb: String, farbe: Color = UI.BRASS_DIM) -> HBoxContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(farbe.r, farbe.g, farbe.b, 0.12)
	sb.border_color = farbe
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	p.add_theme_stylebox_override("panel", sb)
	parent.add_child(p)
	var h := HBoxContainer.new()
	p.add_child(h)
	UI.text(h, bb)
	return h


func _spalten(parent: Node, n: int) -> Array:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 12)
	h.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(h)
	var out := []
	for i in n:
		var v := VBoxContainer.new()
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		v.add_theme_constant_override("separation", 12)
		h.add_child(v)
		out.append(v)
	return out


# ---------------------------------------------------------------------------
# Harbour
# ---------------------------------------------------------------------------

func _offensive():
	for m in st.missions:
		if m.get("defense"):
			return m
	return null


func _render_hafen() -> void:
	var s := _leeren("hafen")
	s.custom_minimum_size.y = _seitenhoehe()
	var p: Dictionary = st.player
	var fleet: Array = st.ships.filter(func(x): return x.status != "bau")
	var tonnage := 0.0
	for x in fleet:
		tonnage += x.stats.displacement
	# banner with the key figures on it
	var banner := UI.bild(s, "res://bilder/hafen.jpg", 132)
	banner.clip_contents = true
	var leiste := PanelContainer.new()
	var ls := StyleBoxFlat.new()
	ls.bg_color = Color(0.03, 0.06, 0.09, 0.78)
	ls.content_margin_left = 14
	ls.content_margin_right = 14
	ls.content_margin_top = 6
	ls.content_margin_bottom = 6
	leiste.add_theme_stylebox_override("panel", ls)
	leiste.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	leiste.grow_vertical = Control.GROW_DIRECTION_BEGIN
	banner.add_child(leiste)
	var zahlen := HBoxContainer.new()
	zahlen.add_theme_constant_override("separation", 28)
	leiste.add_child(zahlen)
	for e in [["flotte", str(fleet.size()), "hafen.ships"], ["disp", "%s t" % UI.fmt(tonnage), "hafen.tonnage"],
			["kampf", "%d / %d" % [int(p.wins), int(p.losses)], "hafen.winslosses"],
			["target", "%s / %s t" % [UI.fmt(p.sunk_t), UI.fmt(p.lost_t)], "hafen.tonnage.bal"], ["prestige", UI.fmt(p.prestige), "res.prestige"]]:
		var w := UI.wert(zahlen, e[0], e[1], UI.t(e[2]), UI.BRASS, Color("c9d4de") if e[0] != "prestige" else UI.BRASS)
		w.get_child(0).custom_minimum_size = Vector2(22, 22)
		w.get_child(1).add_theme_font_size_override("font_size", 18)
	var off = _offensive()
	if off != null:
		var h := _hinweis(s, "⚠ [b]%s[/b]" % UI.t("hafen.offensive", {"region": UI.esc(off.region_name)}), UI.BAD)
		_zeit_satz(h, "hafen.offensive.left", {}, off.deadline)
		var mid = off.id
		UI.knopf(h, UI.t("hafen.offensive.go"), func(): _zur_mission(mid), "primary")
	if st.campaign_won:
		_hinweis(s, "🏆 [b]%s[/b] %s" % [UI.t("hafen.won"), UI.t("hafen.won.text")], UI.GOOD)
	if not (p.wins + p.losses > 0 or st.ships.size() > 3 or st.research or st.construction):
		var n: Dictionary = cfg.nation
		var h := _hinweis(s, "%s" % [UI.t("nation.hint", {"navy": "[b]%s[/b]" % UI.esc(n.navy), "short": n.short, "theatre": n.theatre.name, "enemy": n.enemyName})])
		var fl := Flagge.neu(n.id, 14)
		h.add_child(fl)
		h.move_child(fl, 0)
		UI.knopf(h, UI.t("nation.switch"), func(): _neues_spiel(true), "small")
	# three columns that fill the rest of the window; each scrolls on its own
	var sp := HBoxContainer.new()
	sp.add_theme_constant_override("separation", 12)
	sp.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sp.custom_minimum_size.y = 260
	s.add_child(sp)
	var spalte := func() -> VBoxContainer:
		var kk := UI.karte(sp)
		kk.get_parent().size_flags_vertical = Control.SIZE_FILL
		return _rollbereich(kk)
	# 1: budget, nation, orders, era
	var k: VBoxContainer = spalte.call()
	k.add_theme_constant_override("separation", 6)
	UI.ueberschrift_hilfe(k, UI.t("hafen.status"), UI.t("hafen.offline"))
	var cur := UI.waehrung
	var budget := GridContainer.new()
	budget.columns = 2
	k.add_child(budget)
	for e in [["hafen", UI.t("hafen.budget.base"), UI.t("hafen.budget.base.note"), "+%s" % UI.fmt(p.base_income), UI.TEXT],
			["seekarte", UI.t("hafen.budget.regions"), "", "+%s" % UI.fmt(p.region_income), UI.TEXT],
			["flotte", UI.t("hafen.budget.upkeep"), UI.t("hafen.budget.upkeep.note"), "−%s" % UI.fmt(p.upkeep), UI.TEXT],
			["money", UI.t("hafen.budget.net"), UI.t("hafen.budget.negative") if p.income < 0 else "", "%s%s" % ["+" if p.income >= 0 else "", UI.fmt(p.income)], UI.GOOD if p.income >= 0 else UI.BAD]]:
		var w := UI.wert(budget, e[0], e[1], e[2])
		w.get_child(1).add_theme_color_override("font_color", UI.MUTED if e[0] != "money" else UI.TEXT)
		w.get_child(1).add_theme_font_size_override("font_size", 13)
		w.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var v := UI.label(budget, "%s %s/min" % [e[3], cur], e[4], 15)
		v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	if p.income < 0:
		UI.text(k, UI.t("hafen.budget.negative"), true, UI.BAD)
	var nz := UI.fluss(k)
	var fl2 := Flagge.neu(cfg.nation.id, 12)
	fl2.tooltip_text = UI.umbruch(cfg.nation.navy)
	nz.add_child(fl2)
	UI.wert(nz, "ok", cfg.nation.bonus.split(":")[0], cfg.nation.bonus, UI.GOOD, UI.GOOD)
	UI.wert(nz, "fire", cfg.nation.weakness.split(":")[0], cfg.nation.weakness, UI.BAD, UI.BAD)
	_orden(k, p)
	_next_unlocks(k)
	_era(k)
	# 2: messages
	var ev: VBoxContainer = spalte.call()
	ev.add_theme_constant_override("separation", 3)
	UI.ueberschrift(ev, UI.t("hafen.events"))
	for e in st.events:
		var z := HBoxContainer.new()
		z.add_theme_constant_override("separation", 8)
		ev.add_child(z)
		var zeit := UI.label(z, UI.fmt_clock(e.t).split(" ")[-1], UI.MUTED, 12)
		zeit.tooltip_text = UI.umbruch(UI.fmt_clock(e.t))
		zeit.mouse_filter = Control.MOUSE_FILTER_PASS
		zeit.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		var r := UI.text(z, UI.esc(e.text))
		r.add_theme_font_size_override("normal_font_size", 13)
		r.add_theme_font_size_override("bold_font_size", 13)
	# 3: save game, facilities, staff, test helpers
	var r3: VBoxContainer = spalte.call()
	r3.add_theme_constant_override("separation", 8)
	_sicherung(r3)
	r3.add_child(HSeparator.new())
	var bz := UI.zeile(r3)
	var bu := UI.ueberschrift(bz, UI.t("hafen.buildings"), false)
	bu.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UI.knopf(bz, "→", func(): switch_tab("anlagen"), "small", UI.t("hafen.b.goto"))
	for b in BUILDINGS:
		var z := HBoxContainer.new()
		r3.add_child(z)
		var nl := UI.label(z, UI.t("bld." + b), UI.TEXT, 13)
		nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var lv := int(st.buildings[b].level)
		var mx := int(st.buildings[b].max)
		UI.label(z, "●".repeat(lv) + "○".repeat(maxi(0, mx - lv)), UI.BRASS, 11).tooltip_text = UI.umbruch("%d / %d" % [lv, mx])
	if st.construction:
		var z := UI.zeile(r3)
		z.add_child(Symbol.neu("werft", 16, UI.ACCENT))
		UI.label(z, UI.t("bld." + st.construction.kind), UI.ACCENT, 13)
		_countdown(z, st.construction.until)
	r3.add_child(HSeparator.new())
	var az := UI.zeile(r3)
	var au := UI.ueberschrift(az, UI.t("adm.staff"), false)
	au.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UI.knopf(az, "→", func(): switch_tab("admiralstab"), "small", UI.t("adm.goto"))
	for a in st.admirals:
		var bereit: bool = not a.wounded_until and not a.busy
		var w := UI.wert(r3, "admiralstab", a.name, a.rank, UI.TEXT, UI.GOOD if bereit else UI.BAD)
		UI.label(w, a.rank, UI.MUTED, 12)
	if cfg.test:
		r3.add_child(HSeparator.new())
		UI.ueberschrift_hilfe(r3, UI.t("dev.title"), UI.t("dev.text"))
		var f := UI.fluss(r3)
		for a in ["resources", "finish", "unlock", "stufen", "fleet", "offensive", "convoy", "landing", "coast", "night", "admiral", "year", "year10"]:
			var aa = a
			UI.knopf(f, UI.t("dev." + a, {"cur": UI.waehrung}), func():
				if api("dev", {"action": aa}) != null:
					toast(UI.t("dev.done"), "good")
					refresh(), "small")


func _orden(parent: Node, p: Dictionary) -> void:
	var s := "[color=#8ea0b3]%s[/color] " % UI.t("or.title")
	if p.orden.size():
		s += "  ".join(p.orden.map(func(o): return UI.farbe("🎖 " + o.name, UI.BRASS)))
	else:
		s += "[color=#8ea0b3]%s[/color]" % UI.t("or.none")
	if p.orden_next:
		s += "\n[color=#8ea0b3]%s[/color]" % UI.t("or.next", {"name": p.orden_next.name, "t": UI.fmt(p.orden_next.t), "rest": UI.fmt(p.orden_next.t - p.sunk_t)})
	UI.text(parent, s, true)


func _next_unlocks(parent: Node) -> void:
	var items := []
	for k in ["schiffstypen", "kaliber"]:
		var c = st.research_costs[k]
		if c == null:
			continue
		var ok: bool = st.player.prestige >= c.prestige
		var s := "• %s: [b]%s[/b] – %s %s" % [cfg.techs[k].name, UI.esc(c.label), UI.t("res.prestige"), UI.farbe("%s / %s" % [UI.fmt(st.player.prestige), UI.fmt(c.prestige)], UI.GOOD if ok else UI.TEXT)]
		if c.get("year", 0) > st.era.year:
			s += " · " + UI.farbe(UI.t("common.from", {"year": c.year}), UI.BAD)
		items.append(s)
	if items.size():
		UI.text(parent, "[color=#8ea0b3]%s[/color]\n%s" % [UI.t("hafen.nextunlocks"), "\n".join(items)])


func _era(parent: Node) -> void:
	var e: Dictionary = st.era
	parent.add_child(HSeparator.new())
	UI.ueberschrift(parent, UI.t("era.title", {"year": e.year}), false)
	var k: Node = parent
	_zeit_satz(k, "era.length", {"days": UI.fmt(e.days_per_year, 1), "year": e.year + 1}, e.next_year_at, true)
	var status := []
	if e.war:
		status.append("⚔ " + UI.t("era.war"))
	if e.treaty:
		status.append("📜 " + UI.t("era.treaty"))
	if status.size():
		UI.text(k, "\n".join(status))
	if e.next:
		UI.text(k, "[color=#8ea0b3]%s[/color]\n%s" % [UI.t("era.next", {"year": e.next.year}), UI.esc(e.next.text)])
	if e.past.size():
		UI.text(k, "\n".join(e.past.slice(0, 5).map(func(x): return "%s  %s" % [UI.farbe(str(x.year), UI.MUTED), UI.esc(x.text)])), true)


func _sicherung(parent: Node) -> void:
	var last = Speicher.einst("lastExport", null)
	UI.ueberschrift_hilfe(parent, UI.t("hafen.save"), UI.t("hafen.save.godot") + "\n" + "%s %s" % [UI.t("hafen.save.last"), UI.fmt_clock(last) if last else UI.t("hafen.save.never")])
	var z := UI.fluss(parent)
	UI.knopf(z, UI.t("hafen.save.now"), func():
		Speicher.sichern(welt)
		toast(UI.t("save.saved"), "good"), "primary", UI.t("hafen.save.now.tip"))
	UI.knopf(z, UI.t("hafen.save.export"), _export)
	UI.knopf(z, UI.t("hafen.save.import"), _import)
	UI.knopf(z, UI.t("hafen.newgame"), func(): _neues_spiel(false), "danger")


func _export() -> void:
	_datei_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_datei_dialog.current_file = "admiral-spielstand-%s.json" % Time.get_date_string_from_system()
	_trenne_dialog()
	_datei_dialog.file_selected.connect(func(pfad):
		var f := FileAccess.open(pfad, FileAccess.WRITE)
		if f == null:
			toast(UI.t("save.write.error", {"path": pfad}), "error")
			return
		f.store_string(JSON.stringify(welt.export_save()))
		f.close()
		Speicher.einst_setzen("lastExport", welt.now())
		toast(UI.t("save.exported"), "good")
		refresh(), CONNECT_ONE_SHOT)
	_datei_dialog.popup_centered(Vector2i(800, 500))


func _import() -> void:
	_datei_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_trenne_dialog()
	_datei_dialog.file_selected.connect(func(pfad):
		frage(UI.t("save.import.confirm"), func():
			var r := welt.import_save(FileAccess.get_file_as_string(pfad))
			if r.has("_fehler"):
				toast(r._fehler, "error")
				return
			Speicher.sichern(welt)
			toast(UI.t("save.imported", {"n": r.ships}), "good")
			pick_init = false
			picked.clear()
			get_tree().reload_current_scene()), CONNECT_ONE_SHOT)
	_datei_dialog.popup_centered(Vector2i(800, 500))


func _trenne_dialog() -> void:
	for c in _datei_dialog.file_selected.get_connections():
		_datei_dialog.file_selected.disconnect(c.callable)


func _neues_spiel(fresh: bool) -> void:
	var weiter := func():
		var v := fenster(860)
		UI.ueberschrift(v, UI.t("nation.choose"))
		UI.text(v, UI.t("nation.choose.text"), true)
		var gesehen := {}
		for n in cfg.nations:
			if gesehen.has(n.theatre.id):
				continue
			gesehen[n.theatre.id] = true
			UI.text(v, "[b]%s[/b] [color=#8ea0b3]– %s[/color]" % [n.theatre.name, n.theatre.desc])
			var h := _spalten(v, 2)
			var i := 0
			for m in cfg.nations:
				if m.theatre.id != n.theatre.id:
					continue
				var kk := UI.karte(h[i % 2])
				var kz := UI.zeile(kk)
				kz.add_child(Flagge.neu(m.id, 24))
				var nl := UI.label(kz, m.name, UI.BRASS, 16)
				nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				nl.tooltip_text = UI.umbruch(UI.t("nation.card", {"navy": m.navy, "currency": "%s (%s)" % [m.currencyName, m.currency], "enemy": m.enemyName}))
				nl.mouse_filter = Control.MOUSE_FILTER_PASS
				UI.text(kk, UI.farbe("＋ " + UI.esc(m.bonus), UI.GOOD) + "\n" + UI.farbe("− " + UI.esc(m.weakness), UI.BAD), true)
				var nid = m.id
				UI.knopf(kz, UI.t("nation.pick"), func():
					v.get_meta("dim").queue_free()
					if api("newgame", {"nation": nid}) != null:
						Speicher.ablage_leeren()
						Speicher.sichern(welt)
						get_tree().reload_current_scene(), "primary")
				i += 1
	if fresh:
		weiter.call()
	else:
		frage(UI.t("hafen.newgame.confirm"), weiter)


# ---------------------------------------------------------------------------
# Facilities
# ---------------------------------------------------------------------------

func _bld_desc(key: String, lvl: Dictionary) -> String:
	match key:
		"steelworks": return UI.t("bld.steelworks.desc", {"n": UI.fmt(lvl.value)})
		"shipyard":
			return UI.t("bld.shipyard.desc", {"n": UI.fmt(lvl.value)}) + ((" [color=#8ea0b3]%s[/color]" % UI.t("bld.shipyard.next", {"n": UI.fmt(lvl.next)})) if lvl.get("next") else "")
		"docks": return UI.t("bld.docks.desc", {"n": lvl.value})
		"school":
			return UI.t("bld.school.desc", {"n": UI.fmt(lvl.value)}) + ((" · " + UI.t("bld.school.rearm", {"p": 10 * (int(lvl.level) - 1)})) if lvl.level > 1 else "")
		"lab": return UI.t("bld.lab.desc", {"p": lvl.value}) if lvl.value else UI.t("bld.lab.none")
	return ""


func _render_anlagen() -> void:
	var s := _leeren("anlagen")
	var res := _live()
	var con = st.construction
	var k := UI.karte(s)
	UI.ueberschrift_hilfe(k, UI.t("hafen.buildings"), UI.t("hafen.b.one"))
	if con:
		_zeit_satz(k, "an.running", {"what": "[b]%s[/b]" % UI.t("bld." + con.kind), "level": con.level}, con.until)
		_fortschritt(k, con.until, con.total, 400)
	else:
		UI.text(k, UI.t("an.idle"), true)
	var g := GridContainer.new()
	g.columns = clampi(int((_scroll.size.x - 32) / 320), 1, 5)
	g.add_theme_constant_override("h_separation", 12)
	g.add_theme_constant_override("v_separation", 12)
	s.add_child(g)
	for key in BUILDINGS:
		var lvl: Dictionary = st.buildings[key]
		var c = lvl.cost
		var reason := ""
		if con:
			reason = UI.t("hafen.b.busy")
		elif c and res.money < c.money:
			reason = UI.t("reason.money")
		elif c and res.steel < c.steel:
			reason = UI.t("reason.steel")
		var kk := UI.karte(g)
		UI.bild(kk, "res://bilder/anlagen/%s.jpg" % ANLAGE_DATEI[key], 110)
		var kz := HBoxContainer.new()
		kk.add_child(kz)
		var nl := UI.label(kz, UI.t("bld." + key), UI.BRASS, 17)
		nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		UI.label(kz, "●".repeat(int(lvl.level)) + "○".repeat(maxi(0, int(lvl.max) - int(lvl.level))), UI.BRASS, 11)
		UI.hilfe(kz, UI.t("an.%s.text" % key)).size_flags_vertical = Control.SIZE_SHRINK_CENTER
		UI.text(kk, _bld_desc(key, lvl))
		if con and con.kind == key:
			UI.text(kk, UI.t("hafen.b.upgrading", {"level": con.level}), true)
			_fortschritt(kk, con.until, con.total)
			_countdown(kk, con.until)
		elif c:
			var kf := UI.fluss(kk)
			UI.label(kf, "→ %d" % (int(lvl.level) + 1), UI.BRASS_DIM, 13).tooltip_text = UI.umbruch(UI.t("an.next", {"level": lvl.level + 1}))
			UI.wert(kf, "money", UI.fmt(c.money), UI.t("col.cost"), UI.TEXT if res.money >= c.money else UI.BAD)
			UI.wert(kf, "steel", "%s t" % UI.fmt(c.steel), UI.t("res.steel"), UI.TEXT if res.steel >= c.steel else UI.BAD)
			UI.wert(kf, "time", UI.fmt_span(c.minutes), UI.t("col.buildtime"))
			var z := UI.zeile(kk)
			var b := UI.knopf(z, UI.t("hafen.b.do"), func():
				if api("upgrade", {"building": key}) != null:
					toast(UI.t("hafen.b.started"), "good")
					refresh())
			b.disabled = reason != ""
			b.tooltip_text = UI.umbruch(reason)
			if reason:
				var grund := UI.label(z, reason, UI.BAD, 12)
				# long reasons wrap instead of widening the whole table
				grund.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				grund.custom_minimum_size.x = 170
		else:
			UI.wert(kk, "ok", UI.t("common.max"), "", UI.MUTED, UI.GOOD)


# ---------------------------------------------------------------------------
# Admiralty staff
# ---------------------------------------------------------------------------

func _admiral_bild(parent: Node, a: Dictionary, hoehe: float = 150) -> void:
	var tr := UI.bild(parent, "res://bilder/admirale/%s-%d.jpg" % [cfg.nation.id, (int(a.id) - 1) % 6 + 1], hoehe)
	tr.custom_minimum_size.x = hoehe * 0.85
	tr.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN


func _render_admiralstab() -> void:
	var s := _leeren("admiralstab")
	var k := UI.karte(s)
	UI.ueberschrift_hilfe(k, UI.t("adm.staff"), UI.t("adm.help"))
	var g := GridContainer.new()
	g.columns = clampi(int((_scroll.size.x - 32) / 470), 1, 3)
	g.add_theme_constant_override("h_separation", 12)
	g.add_theme_constant_override("v_separation", 12)
	s.add_child(g)
	for a in st.admirals:
		var kk := UI.karte(g)
		var h := UI.zeile(kk)
		_admiral_bild(h, a)
		var v := VBoxContainer.new()
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(v)
		var aid = a.id
		var nk := UI.knopf(v, "⚑ " + a.name, func(): _show_admiral(aid))
		nk.flat = true
		nk.add_theme_color_override("font_color", UI.BRASS)
		nk.add_theme_font_size_override("font_size", 17)
		nk.alignment = HORIZONTAL_ALIGNMENT_LEFT
		nk.tooltip_text = UI.umbruch(UI.t("adm.info.tip"))
		var z := UI.zeile(v)
		UI.text(z, "[b]%s[/b] %s" % [a.rank, UI.farbe(UI.t("adm.wounded"), UI.BAD) if a.wounded_until else (UI.farbe(UI.t("adm.busy"), UI.WARN) if a.busy else UI.farbe(UI.t("adm.ready"), UI.GOOD))])
		if a.wounded_until:
			_countdown(z, a.wounded_until)
		var f: float = (a.xp - a.level_xp) / float(a.next_xp - a.level_xp) if a.next_xp else 1.0
		UI.balken(v, f, 260, UI.BRASS).tooltip_text = UI.umbruch(UI.t("adm.xp", {"xp": UI.fmt(a.xp)}) + ((" / " + UI.fmt(a.next_xp)) if a.next_xp else ""))
		if a.age:
			UI.text(v, UI.t("adm.agefrom", {"age": a.age, "place": a.birthplace}), true)
		var wz := UI.fluss(v)
		UI.wert(wz, "kampf", "%d / %d" % [int(a.battles), int(a.wins)], UI.t("adm.col.battles"))
		UI.wert(wz, "target", "%s t" % UI.fmt(a.sunk_t), UI.t("adm.sunk", {"t": ""}).strip_edges())
		UI.wert(v, "prestige", " · ".join(a.skills) if a.skills.size() else "–", UI.t("adm.col.skills"), UI.TEXT if a.skills.size() else UI.MUTED)
		UI.knopf(v, UI.t("adm.file"), func(): _show_admiral(aid), "small")


func _show_admiral(id) -> void:
	var a = null
	for x in st.admirals:
		if int(x.id) == int(id):
			a = x
	if a == null:
		return
	var v := fenster(860)
	var h := UI.zeile(v)
	_admiral_bild(h, a, 200)
	var r := VBoxContainer.new()
	r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(r)
	UI.ueberschrift(r, "⚑ %s %s" % [a.rank, a.name])
	UI.text(r, ((UI.t("adm.born", {"year": a.born, "age": a.age, "place": a.birthplace}) + " · ") if a.born else "") + str(a.trait), true)
	var s := UI.t("adm.record", {"battles": a.battles, "wins": a.wins, "xp": UI.fmt(a.xp)}) + " · " + UI.t("adm.sunk", {"t": UI.fmt(a.sunk_t) + " t"})
	if a.next_xp:
		s += " " + UI.t("adm.nextrank", {"xp": UI.fmt(a.next_xp)})
	if a.skills.size():
		s += "\n" + UI.farbe(" · ".join(a.skills), UI.GOOD)
	UI.text(r, s)
	var sp := _spalten(v, 2)
	UI.ueberschrift(sp[0], UI.t("adm.bio"), false)
	UI.text(sp[0], "\n".join(a.bio.map(func(x): return "%s  %s" % [UI.farbe(str(x.year), UI.MUTED), UI.esc(x.text)])))
	UI.ueberschrift(sp[1], UI.t("adm.log"), false)
	if a.log.size():
		UI.text(sp[1], "\n".join(a.log.map(func(x): return "%s  %s" % [UI.farbe(str(x.year), UI.MUTED), UI.esc(x.text)])))
	else:
		UI.text(sp[1], UI.t("adm.log.none"), true)


# ---------------------------------------------------------------------------
# Sea chart
# ---------------------------------------------------------------------------

func _render_seekarte() -> void:
	var s := _leeren("seekarte")
	var thr: float = cfg.control_threshold
	if st.campaign_won:
		_hinweis(s, "🏆 [b]%s[/b] %s" % [UI.t("hafen.won"), UI.t("map.won.text")], UI.GOOD)
	var off = _offensive()
	if off != null:
		var h := _hinweis(s, "⚠ [b]%s[/b]" % UI.t("hafen.offensive", {"region": UI.esc(off.region_name)}), UI.BAD)
		_zeit_satz(h, "map.offensive", {}, off.deadline)
		var mid = off.id
		UI.knopf(h, UI.t("hafen.offensive.go"), func(): _zur_mission(mid), "primary")
	var sp := HBoxContainer.new()
	sp.add_theme_constant_override("separation", 12)
	s.add_child(sp)
	var k := UI.karte(sp)
	k.get_parent().size_flags_stretch_ratio = 2.0
	UI.ueberschrift_hilfe(k, UI.t("map.title", {"theatre": cfg.nation.theatre.name}), _tip(UI.t("map.help", {"thr": thr})))
	var karte := Seekarte.new()
	k.add_child(karte)
	karte.setzen(cfg, st)
	karte.mission_gewaehlt.connect(_zur_mission)
	var r := UI.karte(sp, UI.t("map.regions"))
	var total := 0
	for key in cfg.regions:
		if st.regions.get(key, 0) >= thr:
			total += 1
	UI.text(r, UI.t("map.control", {"n": total, "of": cfg.regions.size(), "income": "[b]%s %s/min[/b]" % [UI.fmt(st.player.region_income), UI.waehrung]}), true)
	var mission_at := {}
	for m in st.missions:
		if m.get("region"):
			mission_at[m.region] = true
	var zeilen := []
	for key in cfg.regions:
		var reg: Dictionary = cfg.regions[key]
		var c: float = st.regions.get(key, 0)
		var b := UI.balken(null, c / 100.0, 110, Seekarte.mix(Color("a8504a"), Color("4f8fc9"), c / 100.0))
		b.tooltip_text = UI.umbruch("%d %%" % roundi(c))
		zeilen.append([UI.esc(reg.name) + (" ⚔" if mission_at.has(key) else ""), b,
			UI.farbe(UI.fmt(reg.income) if reg.income else "–", UI.GOOD if c >= thr else UI.MUTED)])
	UI.tabelle(r, [UI.t("map.col.area"), UI.t("map.col.influence"), "%s/min" % UI.waehrung], zeilen)


func _zur_mission(id) -> void:
	highlight = int(id)
	switch_tab("gefecht")


# ---------------------------------------------------------------------------
# Shipyard
# ---------------------------------------------------------------------------

func _render_werft() -> void:
	var s := _leeren("werft")
	var building: Array = st.ships.filter(func(x): return x.status == "bau" or x.status == "umbau")
	var yard: float = st.buildings.shipyard.value
	var docks_free: int = int(st.buildings.docks.value) - int(st.docks_used)
	var res := _live()
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 12)
	h.custom_minimum_size.y = _seitenhoehe()
	s.add_child(h)
	# left: designs to build (list), right: the chosen design and the slips
	var lk := UI.karte(h, UI.t("werft.order"))
	lk.get_parent().size_flags_stretch_ratio = 1.4
	var rechts := VBoxContainer.new()
	rechts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rechts.custom_minimum_size.x = 300
	rechts.add_theme_constant_override("separation", 12)
	h.add_child(rechts)
	var wahl = null
	var gruende := {}
	for d in st.designs:
		var ds: Dictionary = d.stats
		var reason := ""
		if d.errors.size():
			reason = d.errors[0]
		elif ds.displacement > yard:
			reason = UI.t("werft.toosmall", {"max": UI.fmt(yard)})
		elif docks_free <= 0:
			reason = UI.t("werft.docksfull")
		elif res.money < ds.cost:
			reason = UI.t("reason.money")
		elif res.steel < ds.steel:
			reason = UI.t("reason.steel")
		elif res.sailors < ds.crew:
			reason = UI.t("reason.sailors")
		gruende[d.id] = reason
		if _werft_wahl != null and str(d.id) == str(_werft_wahl):
			wahl = d
	if st.designs.is_empty():
		UI.text(lk, UI.t("werft.nodesigns"), true)
	else:
		if wahl == null:
			wahl = st.designs[0]
			_werft_wahl = wahl.id
		lk.add_child(_liste_spalten(null, [UI.t("col.class"), _kopf_symbol("disp", "col.disp"), _kopf_symbol("money", "col.cost"), _kopf_symbol("time", "col.buildtime"), Control.new()], [0, 78, 92, 90, 26]))
		var k := _rollbereich(lk)
		for d in st.designs:
			var ds: Dictionary = d.stats
			var did = d.id
			var b := _listen_knopf(k, func():
				_werft_wahl = did
				_render_werft(), str(d.id) == str(wahl.id))
			var name_ := VBoxContainer.new()
			name_.add_theme_constant_override("separation", -2)
			UI.label(name_, d.name, UI.TEXT, 15).clip_text = true
			var unter := UI.label(name_, "%s · %s" % [UI.hull_name(ds), UI.armament(ds)], UI.MUTED, 12)
			unter.clip_text = true
			unter.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			var kosten := UI.label(null, "%s %s" % [UI.fmt(ds.cost), UI.waehrung], UI.BAD if res.money < ds.cost else UI.TEXT)
			var ok: Control = Symbol.neu("ok" if gruende[d.id] == "" else "lock", 18, UI.GOOD if gruende[d.id] == "" else UI.BAD)
			_liste_spalten(b.get_meta("h"), [name_, "%s t" % UI.fmt(ds.displacement), kosten, UI.fmt_span(ds.build_min), ok], [0, 78, 92, 90, 26])
			b.tooltip_text = UI.umbruch(gruende[d.id])
	if wahl != null:
		var dk := UI.karte(rechts)
		dk.get_parent().size_flags_vertical = Control.SIZE_EXPAND_FILL
		_werft_detail(_rollbereich(dk), wahl, gruende[wahl.id], res)
	# slips: ships being built or refitted
	var kh := UI.karte(rechts, UI.t("werft.slips"))
	kh.get_parent().size_flags_vertical = Control.SIZE_SHRINK_END
	UI.text(kh, UI.t("werft.docks", {"used": st.docks_used, "total": st.buildings.docks.value, "max": UI.fmt(yard)}), true)
	if building.is_empty():
		UI.text(kh, UI.t("werft.none"), true)
	for x in building:
		var z := HBoxContainer.new()
		kh.add_child(z)
		var nv := VBoxContainer.new()
		nv.add_theme_constant_override("separation", 0)
		nv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		z.add_child(nv)
		UI.text(nv, "[b]%s[/b] %s" % [UI.esc(x.name), UI.farbe(UI.esc(x.design_name) + ((" · " + UI.t("status.umbau")) if x.status == "umbau" else ""), UI.MUTED)])
		var fz := HBoxContainer.new()
		nv.add_child(fz)
		var b := _fortschritt(fz, x.ready_at, x.build_total, 120)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_countdown(fz, x.ready_at)
		if x.status == "bau":
			var xid = x.id
			var xn = x.name
			var ab := UI.knopf(z, "✕", func(): frage(UI.t("werft.cancel.confirm", {"name": xn}), func():
				if api("ship/scrap", {"id": xid}) != null:
					refresh()), "danger", UI.t("werft.cancel.tip"))
			ab.size_flags_vertical = Control.SIZE_SHRINK_CENTER


func _werft_detail(d: VBoxContainer, entwurf: Dictionary, reason: String, res: Dictionary) -> void:
	var ds: Dictionary = entwurf.stats
	UI.ueberschrift(d, entwurf.name)
	UI.text(d, UI.hull_name(ds), true)
	var bild := Control.new()
	bild.custom_minimum_size.y = 100
	bild.clip_contents = true
	bild.draw.connect(func(): SZ.side_view(bild, bild.size, ds))
	d.add_child(bild)
	UI.wert(d, "guns", UI.armament(ds), UI.t("col.armament"))
	var g := GridContainer.new()
	g.columns = 3
	g.add_theme_constant_override("h_separation", 20)
	d.add_child(g)
	for e in [["disp", "col.disp", "%s t" % UI.fmt(ds.displacement), true], ["speed", "col.speed", "%d kn" % int(ds.speed), true],
			["time", "col.buildtime", UI.fmt_span(ds.build_min), true],
			["money", "col.cost", "%s %s" % [UI.fmt(ds.cost), UI.waehrung], res.money >= ds.cost], ["steel", "res.steel", "%s t" % UI.fmt(ds.steel), res.steel >= ds.steel],
			["crew", "col.crew", UI.fmt(ds.crew), res.sailors >= ds.crew]]:
		UI.wert(g, e[0], e[2], UI.t(e[1]), UI.TEXT if e[3] else UI.BAD)
	var z := HBoxContainer.new()
	d.add_child(z)
	var name_feld := LineEdit.new()
	name_feld.placeholder_text = UI.t("werft.autoname")
	name_feld.tooltip_text = UI.umbruch(UI.t("col.shipname"))
	name_feld.max_length = 40
	name_feld.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	z.add_child(name_feld)
	var did = entwurf.id
	var b := UI.knopf(z, UI.t("werft.laykeel"), func(): bauen(did, name_feld.text), "primary")
	b.disabled = reason != ""
	if reason:
		UI.text(d, reason, true, UI.BAD)


func bauen(design_id, name: String = "") -> void:
	if api("build", {"design_id": design_id, "name": name}) != null:
		toast(UI.t("werft.laid"), "good")
		refresh()
		switch_tab("werft")


# ---------------------------------------------------------------------------
# Fleet
# ---------------------------------------------------------------------------

## Status as an icon (word in the tooltip, or next to it with mit_text), plus the countdown if it runs
func _status_zelle(x: Dictionary, mit_text: bool = false) -> Control:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	h.mouse_filter = Control.MOUSE_FILTER_PASS
	h.tooltip_text = UI.umbruch(UI.t("status." + x.status))
	var c: Color = {"bereit": UI.GOOD, "bau": UI.ACCENT, "reparatur": UI.BAD, "gefecht": UI.WARN, "umbau": UI.WARN, "reserve": UI.MUTED, "aktivierung": UI.ACCENT, "munition": UI.ACCENT}.get(x.status, UI.TEXT)
	h.add_child(Symbol.neu(x.status, 18, c))
	if mit_text:
		UI.label(h, UI.t("status." + x.status), c, 13)
	if x.ready_at and x.status in TIMED:
		_countdown(h, x.ready_at)
	return h


func _crew_zelle(x: Dictionary) -> Control:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 1)
	UI.text(v, "%s %s" % [UI.t("flotte.men", {"n": UI.fmt(x.crew)}), UI.farbe(UI.rank_name(x.rank), UI.BRASS)], true)
	var lo: float = cfg.ranks[int(x.rank)][0]
	var f: float = (x.xp - lo) / float(x.next_xp - lo) if x.next_xp else 1.0
	UI.balken(v, f, 90, UI.BRASS).tooltip_text = UI.umbruch(UI.t("flotte.xp", {"xp": UI.fmt(x.xp)}) + ((" / " + UI.fmt(x.next_xp)) if x.next_xp else ""))
	return v


func _render_flotte() -> void:
	var s := _leeren("flotte")
	if st.ships.is_empty():
		UI.text(UI.karte(s, UI.t("flotte.title")), UI.t("flotte.empty"), true)
		return
	var wahl = null
	for x in st.ships:
		if _flotte_wahl != null and int(x.id) == int(_flotte_wahl):
			wahl = x
	if wahl == null:
		wahl = st.ships[0]
		_flotte_wahl = wahl.id
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 12)
	h.custom_minimum_size.y = _seitenhoehe()
	s.add_child(h)
	# list: one compact row per ship (scrolls on its own), details on the right
	var lk := UI.karte(h, UI.t("flotte.title"))
	lk.get_parent().size_flags_stretch_ratio = 1.5
	var kopf := _liste_spalten(null, [UI.t("col.name"), _kopf_symbol("disp", "col.disp"), _kopf_symbol("speed", "col.speed"), _kopf_symbol("hp", "col.condition"), _kopf_symbol("bereit", "adm.col.status")])
	lk.add_child(kopf)
	var k := _rollbereich(lk)
	for x in st.ships:
		var xid = x.id
		var b := _listen_knopf(k, func():
			_flotte_wahl = xid
			_render_flotte(), int(x.id) == int(wahl.id))
		var name_ := VBoxContainer.new()
		name_.add_theme_constant_override("separation", -2)
		UI.label(name_, x.name, UI.TEXT, 15).clip_text = true
		var unter := UI.label(name_, "%s · %s" % [UI.hull_name(x.stats), x.design_name], UI.MUTED, 12)
		unter.clip_text = true
		unter.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		var zustand := UI.hp_balken(x.hp, x.max_hp)
		zustand.custom_minimum_size.x = 70
		_liste_spalten(b.get_meta("h"), [name_, "%s t" % UI.fmt(x.stats.displacement), "%d kn" % int(x.stats.speed), zustand, _status_zelle(x)])
	var d := _rollbereich(UI.karte(h))
	d.get_parent().get_parent().get_parent().custom_minimum_size.x = 300
	_flotte_detail(d, wahl)


## Column heading as an icon; the word is in the tooltip
func _kopf_symbol(sym: String, key: String) -> Control:
	var s := Symbol.neu(sym, 16, UI.MUTED)
	s.tooltip_text = UI.umbruch(UI.t(key))
	return s


## Height a page may use without scrolling the whole window (lists inside scroll on their own)
func _seitenhoehe() -> float:
	return maxf(360, _scroll.size.y - 32)


## Vertical scroll area that fills the rest of a card; returns the box for the content
func _rollbereich(parent: Node) -> VBoxContainer:
	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	parent.add_child(sc)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 4)
	sc.add_child(v)
	return v


## Columns of the fleet list: name stretches, the rest have fixed widths so that the rows line up
func _liste_spalten(h, zellen: Array, breiten: Array = [0, 78, 52, 78, 104]) -> HBoxContainer:
	var kopfzeile: bool = h == null
	if kopfzeile:
		h = HBoxContainer.new()
		h.add_theme_constant_override("separation", 10)
		h.add_child(Control.new())   # with the separation: same left inset as the rows
	for i in zellen.size():
		var z = zellen[i]
		var c: Control
		if z is Control:
			c = z
		else:
			c = Label.new()
			c.text = str(z)
			if kopfzeile:
				c.add_theme_color_override("font_color", UI.MUTED)
				c.add_theme_font_size_override("font_size", 12)
		c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		if i == 0:
			c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			c.custom_minimum_size.x = 120
		else:
			c.custom_minimum_size.x = breiten[i]
		c.mouse_filter = Control.MOUSE_FILTER_PASS if kopfzeile else Control.MOUSE_FILTER_IGNORE
		h.add_child(c)
	return h


## Selectable list row (a flat toggle button); the cells go into get_meta("h")
func _listen_knopf(parent: Node, cb: Callable, gewaehlt: bool) -> Button:
	var b := Button.new()
	b.toggle_mode = true
	b.button_pressed = gewaehlt
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size.y = 44
	for z in ["normal", "hover", "pressed", "hover_pressed"]:
		var sb := _nav_box(z)
		if z == "normal":
			sb.bg_color = Color(1, 1, 1, 0.025)
		b.add_theme_stylebox_override(z, sb)
	b.pressed.connect(cb)
	var h := HBoxContainer.new()
	h.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	h.offset_left = 10
	h.offset_right = -8
	h.add_theme_constant_override("separation", 10)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(h)
	b.set_meta("h", h)
	parent.add_child(b)
	return b


func _flotte_detail(d: VBoxContainer, x: Dictionary) -> void:
	var tip := "\n\n".join([UI.t("flotte.upkeep", {"upkeep": UI.fmt(st.player.upkeep), "per": UI.fmt(st.upkeep_per_kt, 1), "cur": UI.waehrung}),
		UI.t("flotte.refit.help"), UI.t("flotte.crew.help")])
	UI.ueberschrift_hilfe(d, x.name, tip)
	UI.text(d, "%s · %s" % [UI.hull_name(x.stats), UI.esc(x.design_name)], true)
	var bild := Control.new()
	bild.custom_minimum_size.y = 110
	bild.clip_contents = true
	var stats: Dictionary = x.stats
	bild.draw.connect(func(): SZ.side_view(bild, bild.size, stats))
	d.add_child(bild)
	var oben := HBoxContainer.new()
	oben.add_theme_constant_override("separation", 14)
	d.add_child(oben)
	oben.add_child(_status_zelle(x, true))
	var zustand := UI.wert(oben, "hp", "", UI.t("col.condition"))
	zustand.get_child(1).queue_free()
	var hb := UI.hp_balken(x.hp, x.max_hp)
	hb.custom_minimum_size.x = 110
	zustand.add_child(hb)
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 24)
	d.add_child(g)
	UI.wert(g, "disp", "%s t" % UI.fmt(x.stats.displacement), UI.t("col.disp"))
	UI.wert(g, "speed", "%d kn" % int(x.stats.speed), UI.t("col.speed"))
	UI.wert(g, "armour", "%d / %d mm" % [int(x.stats.belt), int(x.stats.deck)], UI.t("col.armour"))
	UI.wert(g, "kampf", "%d / %d" % [int(x.battles), int(x.kills)] + ((" · %s t" % UI.fmt(x.sunk_t)) if x.sunk_t else ""), UI.t("flotte.col.battles"))
	UI.wert(d, "guns", UI.armament(x.stats), UI.t("col.armament"))
	var crew := UI.wert(d, "crew", UI.fmt(x.crew), UI.t("col.crew"))
	UI.label(crew, UI.rank_name(x.rank), UI.BRASS, 15)
	var lo: float = cfg.ranks[int(x.rank)][0]
	var f: float = (x.xp - lo) / float(x.next_xp - lo) if x.next_xp else 1.0
	var xp := UI.balken(crew, f, 90, UI.BRASS)
	xp.tooltip_text = UI.umbruch(UI.t("flotte.xp", {"xp": UI.fmt(x.xp)}) + ((" / " + UI.fmt(x.next_xp)) if x.next_xp else ""))
	var akt := UI.fluss(d)
	var xid = x.id
	var xn = x.name
	UI.knopf(akt, UI.t("flotte.rename"), func(): eingabe(UI.t("flotte.rename.prompt"), xn, func(n):
		if n.strip_edges() != "" and api("ship/rename", {"id": xid, "name": n}) != null:
			refresh()))
	if x.status == "bereit":
		UI.knopf(akt, UI.t("flotte.refit"), func(): _show_refit(xid), "", UI.t("flotte.refit.tip"))
		UI.knopf(akt, UI.t("status.reserve"), func(): if api("ship/reserve", {"id": xid}) != null: refresh(), "", UI.t("flotte.reserve.tip"))
	if x.status == "reserve":
		UI.knopf(akt, UI.t("flotte.reactivate"), func(): if api("ship/reserve", {"id": xid}) != null: refresh(), "", UI.t("flotte.reactivate.tip"))
	if x.status in ["bereit", "reserve", "reparatur", "munition"]:
		UI.knopf(akt, UI.t("flotte.scrap"), func(): frage(UI.t("flotte.scrap.confirm", {"name": xn}), func():
			if api("ship/scrap", {"id": xid}) != null:
				refresh()), "danger")


func _show_refit(id) -> void:
	var ship = null
	for x in st.ships:
		if int(x.id) == int(id):
			ship = x
	var r = api("ship/refit_options", {"id": id})
	if ship == null or r == null:
		return
	var res := _live()
	var v := fenster(760)
	UI.ueberschrift_hilfe(v, UI.t("refit.title", {"name": ship.name}),
		_tip(UI.t("refit.now", {"what": "%s · %s · %s t · %s" % [ship.design_name, UI.hull_name(ship.stats), UI.fmt(ship.stats.displacement), UI.armament(ship.stats)], "rank": UI.rank_name(ship.rank)})))
	# Current ship as a reference line
	var heute := UI.zeile(v)
	UI.wert(heute, _typ_symbol(ship.stats.hull), ship.design_name, UI.hull_name(ship.stats), UI.MUTED, UI.MUTED)
	UI.wert(heute, "disp", "%s t" % UI.fmt(ship.stats.displacement), UI.t("col.disp"), UI.MUTED, UI.MUTED)
	UI.wert(heute, "speed", "%d kn" % int(ship.stats.speed), UI.t("col.speed"), UI.MUTED, UI.MUTED)
	UI.wert(heute, "armour", "%d / %d mm" % [int(ship.stats.belt), int(ship.stats.deck)], UI.t("col.armour"), UI.MUTED, UI.MUTED)
	UI.wert(heute, "guns", UI.armament(ship.stats), UI.t("col.armament"), UI.MUTED, UI.MUTED)
	if r.options.is_empty():
		UI.text(v, UI.t("refit.none"), true)
		return
	for o in r.options:
		var ok: bool = res.money >= o.cost and res.steel >= o.steel and res.sailors >= o.crew
		var oid = o.id
		var kk := UI.karte(v)
		var kz := UI.zeile(kk)
		var nl := UI.label(kz, o.name, UI.BRASS, 16)
		nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var b := UI.knopf(kz, UI.t("flotte.refit"), func():
			if api("ship/refit", {"id": id, "design_id": oid}) != null:
				v.get_meta("dim").queue_free()
				toast(UI.t("refit.started", {"name": ship.name}), "good")
				refresh(), "primary", "" if ok else UI.t("refit.nores"))
		b.disabled = not ok
		var werte := UI.zeile(kk)
		UI.wert(werte, "disp", "%s t" % UI.fmt(o.stats.displacement), UI.t("col.disp"))
		UI.wert(werte, "speed", "%d kn" % int(o.stats.speed), UI.t("col.speed"))
		UI.wert(werte, "armour", "%d / %d mm" % [int(o.stats.belt), int(o.stats.deck)], UI.t("col.armour"))
		UI.wert(werte, "guns", UI.armament(o.stats), UI.t("col.armament"))
		var kosten := UI.zeile(kk)
		UI.wert(kosten, "money", UI.fmt(o.cost), UI.t("col.cost"), UI.TEXT if res.money >= o.cost else UI.BAD)
		UI.wert(kosten, "steel", "%s t" % UI.fmt(o.steel), UI.t("res.steel"), UI.TEXT if res.steel >= o.steel else UI.BAD)
		if o.crew:
			UI.wert(kosten, "crew", "+%s" % UI.fmt(o.crew), UI.t("refit.sailors", {"n": UI.fmt(o.crew)}), UI.TEXT if res.sailors >= o.crew else UI.BAD)
		UI.wert(kosten, "time", UI.fmt_span(o.minutes), UI.t("refit.col.time"))


# ---------------------------------------------------------------------------
# Research
# ---------------------------------------------------------------------------

func _render_forschung() -> void:
	var s := _leeren("forschung")
	var job = st.research
	var res := _live()
	var p: Dictionary = st.player
	var level_label := func(k: String, lvl: int) -> String:
		var lv = cfg.techs[k].get("levels")
		return lv[lvl - 1].label if (lv != null and lvl - 1 < lv.size()) else UI.t("fo.level", {"n": lvl})
	var k := UI.karte(s, UI.t("fo.title"))
	if job:
		_zeit_satz(k, "fo.running", {"what": "[b]%s – %s[/b]" % [cfg.techs[job.key].name, level_label.call(job.key, int(job.level))]}, job.until)
		_fortschritt(k, job.until, job.total, 400)
	else:
		UI.text(k, UI.t("fo.idle"), true)
	UI.text(k, UI.t("fo.prestige", {"prestige": UI.fmt(p.prestige)}) + ((" · " + UI.t("fo.lab", {"p": st.buildings.lab.value})) if st.buildings.lab.value else ""), true)
	var kopf: Control = k.get_child(0)
	var hz := HBoxContainer.new()
	k.add_child(hz)
	k.move_child(hz, 0)
	kopf.reparent(hz)
	kopf.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UI.hilfe(hz, UI.t("fo.help")).size_flags_vertical = Control.SIZE_SHRINK_CENTER
	# one tile per technology, as many columns as fit
	var raster := GridContainer.new()
	raster.columns = clampi(int((_scroll.size.x - 32) / 330), 1, 4)
	raster.add_theme_constant_override("h_separation", 12)
	raster.add_theme_constant_override("v_separation", 12)
	s.add_child(raster)
	for key in cfg.techs:
		var tech: Dictionary = cfg.techs[key]
		var lvl := int(st.tech.get(key, 0))
		var c = st.research_costs[key]
		var reason := ""
		var running := false
		if c == null:
			reason = UI.t("fo.maxed")
		elif job:
			reason = UI.t("fo.busy")
			running = true
		elif c.get("year") and st.era.year < c.year:
			reason = UI.t("fo.notbefore", {"year": c.year})
		elif p.prestige < c.prestige:
			reason = UI.t("fo.needprestige", {"n": c.prestige})
		elif res.money < c.money:
			reason = UI.t("reason.money")
		var kachel := UI.karte(raster)
		var kz := HBoxContainer.new()
		kachel.add_child(kz)
		var art_sym: String = {"Freischaltung": "lock", "Unlock": "lock", "Gefecht": "kampf", "Battle": "kampf", "Combat": "kampf"}.get(str(tech.kind), "konstruktion")
		var ks := Symbol.neu(art_sym, 20, Color("b4c4d4"))
		ks.tooltip_text = UI.umbruch(str(tech.kind))
		ks.mouse_filter = Control.MOUSE_FILTER_PASS
		kz.add_child(ks)
		var nl := UI.label(kz, tech.name, UI.TEXT, 16)
		nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nl.clip_text = true
		nl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		var pips := ""
		for i in int(tech.max):
			pips += "●" if i < lvl else "○"
		var pl := UI.label(kz, pips, UI.BRASS, 13)
		pl.tooltip_text = UI.umbruch("%d / %d" % [lvl, int(tech.max)])
		pl.mouse_filter = Control.MOUSE_FILTER_PASS
		var effect: String
		if key == "schiffstypen":
			effect = UI.t("fo.available", {"list": ", ".join(st.unlocks.hulls.map(func(h): return UI.hull_type(h)))})
		elif key == "kaliber":
			effect = UI.t("fo.maincal", {"cal": UI.fmt(st.unlocks.max_cal / 10.0, 1)})
		else:
			effect = UI.esc(tech.desc)
		UI.text(kachel, effect, true)
		if c == null:
			UI.wert(kachel, "ok", UI.t("common.max"), "", UI.MUTED, UI.GOOD)
			continue
		UI.label(kachel, "→ " + str(c.label), UI.BRASS_DIM, 13)
		var kosten := UI.fluss(kachel)
		UI.wert(kosten, "money", UI.fmt(c.money), UI.t("col.cost"), UI.TEXT if res.money >= c.money else UI.BAD)
		UI.wert(kosten, "time", UI.fmt_span(c.minutes), UI.t("col.buildtime"))
		if c.prestige:
			UI.wert(kosten, "prestige", UI.fmt(c.prestige), UI.t("res.prestige"), UI.TEXT if p.prestige >= c.prestige else UI.BAD, UI.BRASS)
		if c.get("year", 1900) > 1900:
			UI.wert(kosten, "year", str(c.year), UI.t("common.from", {"year": c.year}), UI.TEXT if st.era.year >= c.year else UI.BAD)
		var kk = key
		var b := UI.knopf(kachel, UI.t("fo.do"), func():
			if api("research", {"key": kk}) != null:
				toast(UI.t("fo.started"), "good")
				refresh(), "primary")
		b.disabled = reason != ""
		b.tooltip_text = UI.umbruch(reason)
		if reason and not running:
			UI.label(kachel, reason, UI.BAD, 12).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART


# ---------------------------------------------------------------------------
# Battle
# ---------------------------------------------------------------------------

func _chosen_admiral():
	for a in st.admirals:
		if admiral_id != null and int(a.id) == int(admiral_id) and a.available:
			return a.id
	return null


func _pick_largest(ready: Array) -> void:
	var r := ready.duplicate()
	r.sort_custom(func(a, b): return a.stats.displacement > b.stats.displacement)
	for x in r.slice(0, int(cfg.max_sortie)):
		picked[int(x.id)] = true


func _strength(own_t: float, m: Dictionary) -> Dictionary:
	var foe_t := 0.0
	for e in m.enemies:
		foe_t += e.stats.displacement
	foe_t = maxf(1, foe_t)
	var ratio := own_t / foe_t
	var key := "much" if ratio >= 1.5 else ("superior" if ratio >= 1.1 else ("even" if ratio >= 0.8 else ("inferior" if ratio >= 0.5 else "weak")))
	var c := UI.GOOD if ratio >= 1.1 else (UI.TEXT if ratio >= 0.8 else (UI.WARN if ratio >= 0.5 else UI.BAD))
	return {"ratio": ratio, "label": UI.t("str." + key), "color": c, "foe": foe_t}


func _render_gefecht() -> void:
	var s := _leeren("gefecht")
	var ready: Array = st.ships.filter(func(x): return x.status == "bereit")
	for id in picked.keys():
		if not ready.any(func(x): return int(x.id) == id):
			picked.erase(id)
	if not pick_init and ready.size():
		_pick_largest(ready)
		pick_init = true
	var max_sortie := int(cfg.max_sortie)
	var full := picked.size() >= max_sortie
	var picked_t := 0.0
	for x in ready:
		if picked.has(int(x.id)):
			picked_t += x.stats.displacement
	var ab = st.active_battle
	var sp := HBoxContainer.new()
	sp.add_theme_constant_override("separation", 12)
	sp.custom_minimum_size.y = _seitenhoehe()
	s.add_child(sp)
	# left: the task force (list scrolls), admiral, fog and exercise below
	var k := UI.karte(sp, "", 330)
	k.get_parent().size_flags_horizontal = Control.SIZE_EXPAND_FILL
	k.get_parent().size_flags_stretch_ratio = 0.75
	UI.ueberschrift_hilfe(k, UI.t("ge.force"), UI.t("ge.picked.help", {"n": max_sortie}))
	var z := UI.zeile(k)
	UI.knopf(z, UI.t("ge.pick.none"), func(): picked.clear(); _render_gefecht(), "small")
	UI.knopf(z, UI.t("ge.pick.all", {"n": max_sortie}), func(): picked.clear(); _pick_largest(ready); _render_gefecht(), "small", UI.t("ge.pick.all.tip"))
	var zaehler := UI.label(z, "%d / %d" % [picked.size(), max_sortie], UI.GOOD if full else UI.TEXT, 15)
	zaehler.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	zaehler.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	zaehler.tooltip_text = UI.umbruch(UI.t("ge.picked", {"n": picked.size(), "t": UI.fmt(picked_t)}))
	zaehler.mouse_filter = Control.MOUSE_FILTER_PASS
	var liste := _rollbereich(k)
	if ready.is_empty():
		UI.text(liste, UI.t("ge.noready"), true)
	for x in ready:
		var xid := int(x.id)
		var drin := picked.has(xid)
		var b := _listen_knopf(liste, func():
			if picked.has(xid):
				picked.erase(xid)
			elif picked.size() < max_sortie:
				picked[xid] = true
			_render_gefecht.call_deferred(), drin)
		b.custom_minimum_size.y = 40
		if full and not drin:
			b.modulate = Color(1, 1, 1, 0.45)
			b.tooltip_text = UI.umbruch(UI.t("ge.pick.max", {"n": max_sortie}))
		var h: HBoxContainer = b.get_meta("h")
		h.add_child(Symbol.neu(_typ_symbol(x.stats.hull), 26, UI.BRASS if drin else Color("b4c4d4")))
		var nv := VBoxContainer.new()
		nv.add_theme_constant_override("separation", -2)
		nv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nv.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		h.add_child(nv)
		UI.label(nv, x.name, UI.BRASS if drin else UI.TEXT, 15)
		var unter := UI.label(nv, "%s · %s t" % [UI.hull_name(x.stats), UI.fmt(x.stats.displacement)], UI.MUTED, 12)
		unter.clip_text = true
		var rang := UI.label(h, UI.rank_name(x.rank), UI.BRASS_DIM, 12)
		rang.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		b.tooltip_text = UI.umbruch(b.tooltip_text if b.tooltip_text else UI.armament(x.stats))
	UI.wert(k, "disp", "%s t" % UI.fmt(picked_t), UI.t("ge.picked", {"n": picked.size(), "t": UI.fmt(picked_t)}))
	# Admiral
	if st.admirals.size():
		var avail: Array = st.admirals.filter(func(a): return a.available)
		var lead = null
		for a in st.admirals:
			if _chosen_admiral() != null and int(a.id) == int(_chosen_admiral()):
				lead = a
		if lead == null and avail.size():
			avail.sort_custom(func(a, b): return a.xp > b.xp)
			lead = avail[0]
		var az := HBoxContainer.new()
		k.add_child(az)
		var asy := Symbol.neu("admiralstab", 20, UI.BRASS)
		asy.mouse_filter = Control.MOUSE_FILTER_PASS
		asy.tooltip_text = UI.umbruch(UI.t("adm.lead") + " " + ((" · ".join(lead.skills) if lead.skills.size() else UI.t("adm.noskills")) if lead != null else ""))
		az.add_child(asy)
		if st.admirals.size() > 1:
			var ob := OptionButton.new()
			ob.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			ob.clip_text = true
			ob.add_item(UI.t("adm.auto") + ((" (%s)" % lead.name) if lead != null and admiral_id == null else ""))
			ob.set_item_metadata(0, null)
			for a in st.admirals:
				ob.add_item("%s %s%s" % [a.short, a.name, (" – " + UI.t("adm.wounded")) if a.wounded_until else ""])
				ob.set_item_metadata(ob.item_count - 1, a.id)
				ob.set_item_disabled(ob.item_count - 1, not a.available)
				if admiral_id != null and int(a.id) == int(admiral_id):
					ob.select(ob.item_count - 1)
			ob.item_selected.connect(func(i): admiral_id = ob.get_item_metadata(i); _render_gefecht.call_deferred())
			az.add_child(ob)
		else:
			UI.label(az, ("%s %s" % [lead.rank, lead.name]) if lead != null else UI.t("adm.none"))
	var fogb := CheckBox.new()
	fogb.text = UI.t("ge.fog")
	fogb.tooltip_text = UI.umbruch(UI.t("ge.fog.bonus") + "\n" + UI.t("ge.fog.tip"))
	fogb.button_pressed = fog_wahl
	fogb.toggled.connect(func(on): fog_wahl = on; Speicher.einst_setzen("fog", on))
	k.add_child(fogb)
	# exercise: one line (enemy choice + button), the explanation behind the "?"
	var ez := HBoxContainer.new()
	k.add_child(ez)
	var eo := OptionButton.new()
	eo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	eo.clip_text = true
	eo.tooltip_text = UI.umbruch(UI.t("ge.ex.enemy"))
	eo.add_item(UI.t("ge.ex.same"))
	eo.set_item_metadata(0, "")
	for hk in cfg.hull_order:
		eo.add_item(UI.t("ge.ex.only", {"type": UI.hull_type(hk)}))
		eo.set_item_metadata(eo.item_count - 1, hk)
		if hk == exercise_enemy:
			eo.select(eo.item_count - 1)
	eo.item_selected.connect(func(i): exercise_enemy = eo.get_item_metadata(i); Speicher.einst_setzen("exerciseEnemy", exercise_enemy))
	ez.add_child(eo)
	var exb := UI.knopf(ez, UI.t("ge.ex"), func():
		var d = api("exercise", {"ship_ids": picked.keys(), "enemy": exercise_enemy if exercise_enemy != "" else null, "admiral_id": _chosen_admiral()})
		if d != null:
			d.fog = fog_wahl
			_enter_battle(d), "", UI.t("ge.ex.start", {"n": picked.size()}))
	exb.disabled = picked.is_empty() or ab != null
	UI.hilfe(ez, UI.t("ge.ex.text")).size_flags_vertical = Control.SIZE_SHRINK_CENTER
	# right: open battle, level, missions and archive (scrolls)
	var rechts := _rollbereich(sp)
	rechts.add_theme_constant_override("separation", 12)
	var rechts_roll: ScrollContainer = rechts.get_parent()
	rechts_roll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if ab:
		var h := _hinweis(rechts, UI.t("ge.open"))
		if ab.resumable:
			UI.knopf(h, UI.t("ge.resume"), func():
				var d = api("battle/resume", {"battle_id": ab.id})
				if d != null:
					_enter_battle(d), "primary")
		UI.knopf(h, UI.t("ge.abort"), func(): frage(UI.t("ge.abort.confirm"), func():
			if api("battle/abort", {"battle_id": ab.id}) != null:
				refresh()))
	_stufen(rechts, st.player)
	var ms: Array = st.missions.duplicate()
	ms.sort_custom(func(a, b): return (1 if a.get("defense") else 0) > (1 if b.get("defense") else 0))
	var ziel_karte = null
	for m in ms:
		var mk := UI.karte(rechts)
		if highlight != null and int(m.id) == int(highlight):
			var sb: StyleBoxFlat = mk.get_parent().get_theme_stylebox("panel").duplicate()
			sb.border_color = UI.BRASS
			sb.set_border_width_all(2)
			mk.get_parent().add_theme_stylebox_override("panel", sb)
			ziel_karte = mk.get_parent()
		# head: difficulty, title (description as tooltip), sortie button
		var kopf := HBoxContainer.new()
		mk.add_child(kopf)
		var tv := VBoxContainer.new()
		tv.add_theme_constant_override("separation", 0)
		tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		kopf.add_child(tv)
		var zk := UI.zeile(tv)
		if m.get("defense"):
			_zeit_satz(zk, "ge.defense", {}, m.deadline, false, UI.BAD)
		else:
			UI.label(zk, UI.t("diff." + m.key), {"easy": UI.GOOD, "medium": UI.WARN, "hard": UI.BAD}.get(m.key, UI.TEXT), 12)
		if int(m.get("stufe", 1)) > 1:
			UI.label(zk, UI.t("stf.badge", {"n": UI.roemisch(int(m.stufe))}), UI.BRASS, 12)
		var tz := UI.zeile(tv)
		var ti := UI.ueberschrift(tz, m.title, false)
		ti.autowrap_mode = TextServer.AUTOWRAP_OFF
		UI.hilfe(tz, m.desc).size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var mid = m.id
		var sb_ := UI.knopf(kopf, UI.t("ge.sortie"), func(): _sortie(mid), "primary")
		sb_.disabled = picked.is_empty() or ab != null
		sb_.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		# conditions as one line
		var tvals: Array = m.tech.values() if m.get("tech") is Dictionary else []
		var avg := 0.0
		for x in tvals:
			avg += x
		avg = avg / tvals.size() if tvals.size() else 0.0
		var lage := UI.fluss(mk)
		UI.wert(lage, "eye", m.weather.name if m.get("weather") else "–", UI.t("ge.col.weather"))
		UI.wert(lage, "forschung", UI.fmt(avg, 1), UI.t("ge.enemytech", {"n": UI.fmt(avg, 1)}))
		if m.get("convoy"):
			var cv: Array = {"escort": ["flotte", "ge.escort"], "landing": ["hafen", "ge.landing"]}.get(m.convoy, ["target", "ge.raid"])
			var tip := UI.t(cv[1])
			if m.convoy == "escort" or m.convoy == "landing":
				var ml := ", ".join(m.merchants.map(func(x): return "%s (%s t, %d kn)" % [x.name, UI.fmt(x.stats.displacement), int(x.stats.speed)]))
				tip = UI.t("ge.protect", {"list": ml}) + " " + UI.t("ge.protect.prize", {"n": UI.fmt(2500), "cur": UI.waehrung}) if m.convoy == "escort" else UI.t("ge.landing.list", {"list": ml, "n": UI.fmt(4000), "cur": UI.waehrung, "c": 40})
			UI.wert(lage, cv[0], UI.t(cv[1]), UI.html(tip).replace("[b]", "").replace("[/b]", ""), UI.BRASS, UI.BRASS)
		var ter := _terrain_text(m.get("terrain"), m.get("night"))
		if ter != "":
			var tl := UI.label(lage, UI.html(ter).replace("[b]", "").replace("[/b]", ""), UI.WARN, 13)
			tl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			tl.custom_minimum_size.x = 220
		# enemy ships as chips: type icon, name, tonnage; details in the tooltip
		var feinde := UI.fluss(mk)
		for e in m.enemies:
			var chip := UI.wert(feinde, _typ_symbol(e.stats.hull), "%s %s t" % [e.name, UI.fmt(e.stats.displacement)],
				"%s · %s, %d kn · %s" % [UI.hull_name(e.stats), UI.armament(e.stats), int(e.stats.speed), UI.rank_name(e.get("rank", 0))], Color("ffc9bf"), Color("e8907e"))
			chip.get_child(0).custom_minimum_size = Vector2(24, 24)
		# stakes
		var fuss := UI.fluss(mk)
		UI.wert(fuss, "disp", "%s t" % UI.fmt(m.tonnage), UI.html(UI.t("ge.tonnage", {"t": UI.fmt(m.tonnage), "prize": UI.fmt(m.reward)})))
		UI.wert(fuss, "money", "%s %s" % [UI.fmt(m.reward), UI.waehrung], UI.html(UI.t("ge.tonnage", {"t": UI.fmt(m.tonnage), "prize": UI.fmt(m.reward)})), UI.BRASS, UI.BRASS)
		if picked_t:
			var stg := _strength(picked_t, m)
			var rt := ("%s : 1" % UI.fmt(stg.ratio, 1)) if stg.ratio >= 1 else ("1 : %s" % UI.fmt(1 / maxf(stg.ratio, 0.01), 1))
			UI.wert(fuss, "kampf", "%s – %s" % [rt, stg.label], UI.t("str.label"), stg.color, stg.color)
		if m.get("defense"):
			UI.text(mk, UI.t("ge.defense.stakes"), true)
	UI.knopf(rechts, UI.t("ge.recon"), func(): if api("missions/refresh", {}) != null: refresh())
	if ziel_karte != null:
		rechts_roll.ensure_control_visible.call_deferred(ziel_karte)
		highlight = null
	# Archive
	var ar := UI.karte(rechts, UI.t("ge.archive"))
	if archive.is_empty():
		UI.text(ar, UI.t("ge.archive.none"), true)
		return
	for b in archive:
		var zl := HBoxContainer.new()
		ar.add_child(zl)
		var ergebnis := Symbol.neu({"victory": "ok", "defeat": "fire"}.get(b.outcome, "speed"), 18, {"victory": UI.GOOD, "defeat": UI.BAD}.get(b.outcome, UI.WARN))
		ergebnis.mouse_filter = Control.MOUSE_FILTER_PASS
		ergebnis.tooltip_text = UI.umbruch(UI.t("outcome." + b.outcome))
		zl.add_child(ergebnis)
		var nv := VBoxContainer.new()
		nv.add_theme_constant_override("separation", -2)
		nv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		zl.add_child(nv)
		UI.label(nv, b.title, UI.TEXT, 14)
		UI.label(nv, "%s · %s · %s" % [UI.fmt_clock(b.finished), b.region if b.region else "–", b.weather if b.weather else "–"], UI.MUTED, 12)
		UI.wert(zl, "target", "%d / %d" % [int(b.sunk), int(b.foes)], UI.t("ge.col.sunk"))
		UI.wert(zl, "fire", str(int(b.lost)), UI.t("ge.col.lost"))
		UI.wert(zl, "money", UI.fmt(b.money), UI.t("ge.col.prize"))
		var bid = b.id
		UI.knopf(zl, UI.t("ge.report"), func(): _show_report(bid), "small")
		if b.replay:
			UI.knopf(zl, "▶", func(): _replay(bid), "small", UI.t("ge.replay.tip"))


## Icon for a hull type: capital ship, cruiser or destroyer
## Game text (HTML/BBCode) as a plain tooltip
func _tip(s: String) -> String:
	return UI.umbruch(UI.html(s).replace("[b]", "").replace("[/b]", ""))


func _typ_symbol(hull) -> String:
	return {"bb": "capital", "bc": "capital", "ca": "cruiser", "cl": "cruiser", "dd": "dd"}.get(str(hull), "cruiser")


func _terrain_text(ter, night) -> String:
	var parts := []
	if night:
		parts.append("🌙 " + UI.t("ge.night"))
	if ter is Dictionary:
		if ter.get("coast"):
			parts.append("🏝 " + UI.t("ge.coast.north" if ter.coast == "north" else "ge.coast.south"))
		if ter.get("mines"):
			parts.append("✳ " + UI.t("ge.mines" if ter.mines > 1 else "ge.mine", {"n": ter.mines}))
		if ter.get("batteries") is Array and ter.batteries.size():
			var n: int = ter.batteries.size()
			parts.append("🏰 " + UI.t("ge.batteries" if n > 1 else "ge.battery", {"n": n, "cal": UI.fmt(ter.batteries[0].stats.main.cal / 10.0, 1)}))
	return " · ".join(parts)


func _faktor(x: float) -> String:
	if fmod(x, 1.0) == 0:
		return UI.fmt(x)
	return UI.fmt(x, 2 if int(roundf(x * 100)) % 10 else 1)


func _stufen(parent: Node, p: Dictionary) -> void:
	var cur := int(p.stufe)
	var mx := int(p.stufe_max)
	var sf: Dictionary = p.stufen[cur - 1]
	var k := UI.karte(parent)
	var z := UI.zeile(k)
	UI.label(z, UI.t("stf.title"), UI.TEXT, 15).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in range(1, 6):
		var b := UI.knopf(z, ("🔒 " if i > mx else "") + UI.roemisch(i), func(): if api("missions/stufe", {"stufe": i}) != null: refresh(), "small")
		b.disabled = i > mx
		if i > mx:
			b.tooltip_text = UI.umbruch(UI.t("stf.locked", {"need": p.stufe_noetig, "prev": UI.roemisch(i - 1)}))
		if i == cur:
			b.add_theme_color_override("font_color", UI.BRASS)
	UI.text(k, UI.t("stf.effect", {"f": _faktor(sf.feind), "r": _faktor(sf.lohn), "x": _faktor(1 + (sf.lohn - 1) / 2.0)}), true)
	UI.text(k, (UI.t("stf.maxed") if mx >= 5 else UI.t("stf.next", {"n": p.stufe_siege, "need": p.stufe_noetig, "cur": UI.roemisch(mx), "next": UI.roemisch(mx + 1)})) + " · " + UI.t("stf.help"), true)


func _sortie(mission_id) -> void:
	var m = null
	for x in st.missions:
		if int(x.id) == int(mission_id):
			m = x
	var own_t := 0.0
	for x in st.ships:
		if picked.has(int(x.id)):
			own_t += x.stats.displacement
	var los := func():
		var d = api("battle/start", {"mission_id": mission_id, "ship_ids": picked.keys(), "fog": fog_wahl, "admiral_id": _chosen_admiral()})
		if d != null:
			d.fog = fog_wahl
			_enter_battle(d)
	if m != null and _strength(own_t, m).ratio < 0.5:
		frage(UI.t("str.confirm", {"own": UI.fmt(own_t), "foe": UI.fmt(_strength(own_t, m).foe)}), los)
	else:
		los.call()


func _enter_battle(data: Dictionary) -> void:
	_app.visible = false
	_gefecht = GefechtAnsicht.new()
	add_child(_gefecht)
	_gefecht.starten(data, welt, klang)
	_gefecht.beendet.connect(func(result):
		_gefecht = null
		_app.visible = true
		if welt.geaendert:
			Speicher.sichern(welt)
		if result is Dictionary and result.get("exercise"):
			toast(UI.t("ge.ex.done"), "good")
		elif result is Dictionary:
			var lost := (" " + UI.t("ge.done.lost", {"list": ", ".join(result.lost), "n": UI.fmt(result.get("rescued", 0))})) if result.lost.size() else ""
			var ammo := (" " + UI.t("b.res.ammo", {"n": "%s %s" % [UI.fmt(result.ammo_cost), UI.waehrung], "t": UI.fmt(result.ammo_t)}) + ".") if result.get("ammo_cost") else ""
			toast(UI.t("ge.done", {"money": "%s %s" % [UI.fmt(result.money), UI.waehrung], "steel": UI.fmt(result.steel)}) + ammo + lost, "info" if result.lost.size() else "good")
		refresh()
		_load_archive())


func _replay(id) -> void:
	var d = api("battle/replay", {"id": id})
	if d == null:
		return
	_app.visible = false
	_gefecht = GefechtAnsicht.new()
	add_child(_gefecht)
	_gefecht.starten(d, null, klang)
	_gefecht.beendet.connect(func(_r):
		_gefecht = null
		_app.visible = true)


func _show_report(id) -> void:
	var r = api("battle/report", {"id": id})
	if r == null:
		return
	var res: Dictionary = r.result
	var v := fenster(900)
	UI.ueberschrift(v, "%s – %s" % [res.title, UI.t("outcome." + res.outcome)])
	# Key facts as one icon row; the full wording sits in the tooltips.
	var meta := HFlowContainer.new()
	meta.add_theme_constant_override("h_separation", 16)
	v.add_child(meta)
	var preis := UI.t("rep.prize", {"money": "%s %s" % [UI.fmt(res.money), UI.waehrung], "steel": UI.fmt(res.steel)})
	UI.wert(meta, "year", UI.fmt_clock(r.finished), "")
	UI.wert(meta, "seekarte", res.get("region", ""), "")
	UI.wert(meta, "eye", res.get("weather", ""), UI.t("ge.col.weather"))
	UI.wert(meta, "time", Gefecht.fmt_t(res.duration), UI.t("rep.duration", {"t": Gefecht.fmt_t(res.duration)}))
	UI.wert(meta, "money", "+%s" % UI.fmt(res.money), preis, UI.GOOD)
	UI.wert(meta, "steel", "+%s t" % UI.fmt(res.steel), preis, UI.GOOD)
	if res.get("ammo_cost"):
		UI.wert(meta, "munition", "−%s" % UI.fmt(res.ammo_cost),
			_tip(UI.t("b.res.ammo", {"n": "%s %s" % [UI.fmt(res.ammo_cost), UI.waehrung], "t": UI.fmt(res.ammo_t)})), UI.BAD)
	if res.get("control_change"):
		var cc := "%s%s" % ["+" if res.control_change > 0 else "", UI.fmt(res.control_change)]
		UI.wert(meta, "target", cc + " %", _tip(UI.t("rep.influence", {"n": cc})), UI.GOOD if res.control_change > 0 else UI.BAD)
	UI.ueberschrift(v, UI.t("rep.own"), false)
	var zeilen := []
	for o in res.own:
		zeilen.append([UI.esc(o.name), UI.esc(o.hull), UI.farbe("[b]%s[/b]" % UI.t("rep.sunk"), UI.BAD) if o.sunk else UI.hp_balken(o.hp, o.max), str(int(o.hits)), UI.fmt(o.dealt), str(int(o.kills)), "+%d" % int(o.xp)])
	UI.tabelle(v, [UI.t("col.name"), UI.t("col.type"), UI.t("col.condition"), UI.t("rep.col.hits"), UI.t("rep.col.damage"), UI.t("ge.col.sunk"), UI.t("rep.col.xp")], zeilen)
	UI.ueberschrift(v, UI.t("rep.enemy"), false)
	zeilen = []
	for f in res.foes:
		var zust = UI.farbe("[b]%s[/b]" % UI.t("rep.sunk"), UI.GOOD) if f.sunk else (UI.hp_balken(f.hp, f.max) if f.get("max") else "–")
		zeilen.append([UI.esc(f.name), UI.esc(f.hull), zust, str(int(f.hits)) if f.get("hits") != null else "–", UI.fmt(f.dealt) if f.get("dealt") != null else "–"])
	UI.tabelle(v, [UI.t("col.name"), UI.t("col.type"), UI.t("col.condition"), UI.t("rep.col.hits"), UI.t("rep.col.damage")], zeilen)
	UI.ueberschrift(v, UI.t("rep.log"), false)
	var lz := []
	for l in r.log:
		var c: Color = {"good": UI.GOOD, "bad": UI.BAD, "warn": UI.WARN}.get(l.get("cls", ""), UI.TEXT)
		lz.append("%s %s" % [UI.farbe(Gefecht.fmt_t(l.t), UI.MUTED), UI.farbe(UI.esc(l.text), c)])
	UI.text(v, "\n".join(lz), true)
