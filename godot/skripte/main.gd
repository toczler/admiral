extends Control
## Main interface like main.js: header with resources, pages harbour, facilities, admiralty staff, sea chart,
## design, shipyard, fleet, research, battle. The game world runs locally (welt.gd) and is saved in user://.

const KlangSkript = preload("res://skripte/klang.gd")
const TABS := ["hafen", "anlagen", "admiralstab", "seekarte", "konstruktion", "werft", "flotte", "forschung", "gefecht"]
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

var _oben: HFlowContainer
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


## Test helpers: --tab=<page> --dev=<action,…> --gefecht --zoom=<factor> --screenshot=<file.png> (then quit)
func _testargumente() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var teile := a.trim_prefix("--").split("=", true, 1)
		args[teile[0]] = teile[1] if teile.size() > 1 else ""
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
	_app = VBoxContainer.new()
	_app.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_app.add_theme_constant_override("separation", 0)
	add_child(_app)
	var kopf := PanelContainer.new()
	var ks := StyleBoxFlat.new()
	ks.bg_color = Color("142536")
	ks.border_color = UI.BRASS_DIM
	ks.border_width_bottom = 2
	ks.content_margin_left = 14
	ks.content_margin_right = 14
	ks.content_margin_top = 6
	ks.content_margin_bottom = 6
	kopf.add_theme_stylebox_override("panel", ks)
	_app.add_child(kopf)
	var kv := VBoxContainer.new()
	kv.add_theme_constant_override("separation", 4)
	kopf.add_child(kv)
	_oben = HFlowContainer.new()
	_oben.add_theme_constant_override("h_separation", 8)
	_oben.add_theme_constant_override("v_separation", 4)
	kv.add_child(_oben)
	var brand := UI.label(_oben, "⚓ " + UI.t("app.title"), UI.BRASS, 20)
	brand.add_theme_font_override("font", UI.serif)
	var fl := Flagge.neu(cfg.nation.id, 15)
	fl.tooltip_text = "%s – %s" % [cfg.nation.name, cfg.nation.navy]
	fl.mouse_filter = Control.MOUSE_FILTER_PASS
	_oben.add_child(fl)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_oben.add_child(sp)
	for r in [["year", "res.year", ""], ["money", "res.money", ""], ["steel", "res.steel", "t"], ["sailors", "res.sailors", "⚓"], ["prestige", "res.prestige", "★"]]:
		var box := HBoxContainer.new()
		box.add_theme_constant_override("separation", 4)
		box.tooltip_text = UI.t(r[1] + ".tip")
		box.mouse_filter = Control.MOUSE_FILTER_PASS
		UI.label(box, UI.t(r[1]), UI.MUTED, 12)
		var v := UI.label(box, "–", UI.TEXT, 15)
		var einheit := UI.label(box, r[2] if r[0] != "money" else UI.waehrung, UI.MUTED, 12)
		var rate := UI.label(box, "", UI.GOOD, 11)
		_res[r[0]] = {"v": v, "rate": rate, "einheit": einheit}
		_oben.add_child(box)
	var mute := UI.knopf(_oben, "🔊", Callable(), "", UI.t("btn.mute.tip"))
	mute.pressed.connect(func():
		klang.toggle_mute()
		Speicher.einst_setzen("muted", klang.muted)
		if not klang.muted:
			klang.bell()
		mute.text = "🔇" if klang.muted else "🔊")
	mute.text = "🔇" if klang.muted else "🔊"
	var groesse := UI.knopf(_oben, "", Callable(), "", UI.t("ui.size.tip"))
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
	UI.knopf(_oben, UI.t("lang.switch"), func():
		Speicher.einst_setzen("lang", "en" if Sprache.lang == "de" else "de")
		get_tree().reload_current_scene(), "", UI.t("lang.switch.tip"))
	var tabs := HFlowContainer.new()
	tabs.add_theme_constant_override("h_separation", 4)
	kv.add_child(tabs)
	for k in TABS:
		var b := Button.new()
		b.text = UI.t("tab." + k)
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(func(): switch_tab(k))
		tabs.add_child(b)
		_tab_knoepfe[k] = b
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# wide tables scroll sideways instead of making the whole window (and the header) wider
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_app.add_child(_scroll)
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


func switch_tab(k: String) -> void:
	tab = k
	Speicher.einst_setzen("tab", k)
	for t in TABS:
		_seiten[t].visible = t == k
		_tab_knoepfe[t].button_pressed = t == k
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
	p.custom_minimum_size = Vector2(minf(breite, size.x - 40), minf(size.y - 60, 700))
	c.add_child(p)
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
		"konstruktion": pass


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
	var p: Dictionary = st.player
	var fleet: Array = st.ships.filter(func(x): return x.status != "bau")
	var tonnage := 0.0
	for x in fleet:
		tonnage += x.stats.displacement
	UI.bild(s, "res://bilder/hafen.jpg", 190)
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
	var sp := _spalten(s, 3)
	var k := UI.karte(sp[0], UI.t("hafen.status"))
	var stat := UI.fluss(k)
	for e in [[str(fleet.size()), UI.t("hafen.ships")], ["%s t" % UI.fmt(tonnage), UI.t("hafen.tonnage")], ["%d / %d" % [int(p.wins), int(p.losses)], UI.t("hafen.winslosses")],
			["%s / %s t" % [UI.fmt(p.sunk_t), UI.fmt(p.lost_t)], UI.t("hafen.tonnage.bal")], [UI.fmt(p.prestige), UI.t("res.prestige")]]:
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 0)
		UI.label(v, e[0], UI.BRASS, 18)
		UI.label(v, e[1], UI.MUTED, 11)
		stat.add_child(v)
	_orden(k, p)
	_next_unlocks(k)
	var nz := UI.zeile(k)
	nz.add_child(Flagge.neu(cfg.nation.id, 12))
	UI.text(nz, "%s · %s · %s" % [UI.esc(cfg.nation.navy), UI.farbe("＋ " + UI.esc(cfg.nation.bonus), UI.GOOD), UI.farbe("− " + UI.esc(cfg.nation.weakness), UI.BAD)], true)
	var cur := UI.waehrung
	UI.tabelle(k, ["", ""], [
		["%s [color=#8ea0b3]%s[/color]" % [UI.t("hafen.budget.base"), UI.t("hafen.budget.base.note")], "+%s %s/min" % [UI.fmt(p.base_income), cur]],
		[UI.t("hafen.budget.regions"), "+%s %s/min" % [UI.fmt(p.region_income), cur]],
		["%s [color=#8ea0b3]%s[/color]" % [UI.t("hafen.budget.upkeep"), UI.t("hafen.budget.upkeep.note")], "−%s %s/min" % [UI.fmt(p.upkeep), cur]],
		["[b]%s[/b]" % UI.t("hafen.budget.net"), UI.farbe("[b]%s%s %s/min[/b]" % ["+" if p.income >= 0 else "", UI.fmt(p.income), cur], UI.GOOD if p.income >= 0 else UI.BAD)]])
	if p.income < 0:
		UI.text(k, UI.t("hafen.budget.negative"), false, UI.BAD)
	UI.text(k, UI.t("hafen.offline"), true)
	_era(sp[0])
	var ev := UI.karte(sp[1], UI.t("hafen.events"))
	var zeilen := []
	for e in st.events:
		zeilen.append("%s  %s" % [UI.farbe(UI.fmt_clock(e.t), UI.MUTED), UI.esc(e.text)])
	UI.text(ev, "\n".join(zeilen))
	UI.knopf(ev, UI.t("hafen.newgame"), func(): _neues_spiel(false), "danger")
	_sicherung(sp[2])
	var bk := UI.karte(sp[2], UI.t("hafen.buildings"))
	var parts := []
	for b in BUILDINGS:
		parts.append("[b]%s[/b] %d / %d" % [UI.t("bld." + b), int(st.buildings[b].level), int(st.buildings[b].max)])
	UI.text(bk, "   ".join(parts))
	if st.construction:
		var z := UI.zeile(bk)
		UI.text(z, "%s: [b]%s[/b]" % [UI.t("hafen.b.upgrading", {"level": st.construction.level}), UI.t("bld." + st.construction.kind)], true)
		_countdown(z, st.construction.until)
	UI.knopf(bk, UI.t("hafen.b.goto"), func(): switch_tab("anlagen"), "small")
	var ak := UI.karte(sp[2], UI.t("adm.staff"))
	var ready := 0
	for a in st.admirals:
		if not a.wounded_until and not a.busy:
			ready += 1
	UI.text(ak, UI.t("adm.summary", {"n": st.admirals.size(), "ready": ready}))
	UI.text(ak, "   ".join(st.admirals.map(func(a): return "⚑ [b]%s[/b] [color=#8ea0b3]%s[/color]" % [UI.esc(a.name), a.rank])))
	UI.knopf(ak, UI.t("adm.goto"), func(): switch_tab("admiralstab"), "small")
	if cfg.test:
		var dk := UI.karte(sp[2], UI.t("dev.title"))
		UI.text(dk, UI.t("dev.text"), true)
		var f := UI.fluss(dk)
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
	var k := UI.karte(parent, UI.t("era.title", {"year": e.year}))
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
	var k := UI.karte(parent, UI.t("hafen.save"))
	UI.text(k, UI.t("hafen.save.godot") if UI.t("hafen.save.godot") != "hafen.save.godot" else
		("Der Spielstand wird automatisch auf diesem Rechner gespeichert. Als Datei sichern, um ihn auf ein anderes Gerät mitzunehmen (auch aus dem Browserspiel)." if Sprache.lang == "de"
		else "The game is saved automatically on this computer. Export a file to move it to another device (also works with the browser version)."), true)
	var last = Speicher.einst("lastExport", null)
	UI.text(k, "%s [b]%s[/b]" % [UI.t("hafen.save.last"), UI.fmt_clock(last) if last else UI.t("hafen.save.never")], true)
	var z := UI.zeile(k)
	UI.knopf(z, UI.t("hafen.save.export"), _export, "primary")
	UI.knopf(z, UI.t("hafen.save.import"), _import)


func _export() -> void:
	_datei_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_datei_dialog.current_file = "admiral-spielstand-%s.json" % Time.get_date_string_from_system()
	_trenne_dialog()
	_datei_dialog.file_selected.connect(func(pfad):
		var f := FileAccess.open(pfad, FileAccess.WRITE)
		if f == null:
			toast("Datei kann nicht geschrieben werden: " + pfad, "error")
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
				UI.label(kz, m.name, UI.BRASS, 16)
				UI.text(kk, UI.t("nation.card", {"navy": m.navy, "currency": "%s (%s)" % [m.currencyName, m.currency], "enemy": m.enemyName}), true)
				UI.text(kk, UI.farbe("＋ " + UI.esc(m.bonus), UI.GOOD) + "\n" + UI.farbe("− " + UI.esc(m.weakness), UI.BAD), true)
				var nid = m.id
				UI.knopf(kk, UI.t("nation.choose"), func():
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
	var k := UI.karte(s, UI.t("hafen.buildings"))
	if con:
		_zeit_satz(k, "an.running", {"what": "[b]%s[/b]" % UI.t("bld." + con.kind), "level": con.level}, con.until)
		_fortschritt(k, con.until, con.total, 400)
	else:
		UI.text(k, UI.t("an.idle"), true)
	UI.text(k, UI.t("hafen.b.one"), true)
	var g := GridContainer.new()
	g.columns = 3 if size.x > 1200 else 2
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
		kk.get_parent().custom_minimum_size.x = 360
		UI.bild(kk, "res://bilder/anlagen/%s.jpg" % ANLAGE_DATEI[key], 150)
		var pips := ""
		for i in int(lvl.max):
			pips += UI.farbe("●", UI.BRASS) if i < lvl.level else UI.farbe("○", UI.MUTED)
		UI.text(kk, "[font_size=17][color=#d0ab5c]%s[/color][/font_size]  %s" % [UI.t("bld." + key), pips])
		UI.text(kk, UI.t("an.%s.text" % key), true)
		UI.text(kk, _bld_desc(key, lvl))
		if con and con.kind == key:
			UI.text(kk, UI.t("hafen.b.upgrading", {"level": con.level}), true)
			_fortschritt(kk, con.until, con.total)
			_countdown(kk, con.until)
		elif c:
			UI.text(kk, "%s: %s %s · %s · %s" % [UI.t("an.next", {"level": lvl.level + 1}), UI.fmt(c.money), UI.waehrung, UI.t("unit.steel", {"n": UI.fmt(c.steel)}), UI.fmt_span(c.minutes)], true)
			var z := UI.zeile(kk)
			var b := UI.knopf(z, UI.t("hafen.b.do"), func():
				if api("upgrade", {"building": key}) != null:
					toast(UI.t("hafen.b.started"), "good")
					refresh())
			b.disabled = reason != ""
			b.tooltip_text = reason
			if reason:
				var grund := UI.label(z, reason, UI.BAD, 12)
				# long reasons wrap instead of widening the whole table
				grund.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				grund.custom_minimum_size.x = 170
		else:
			UI.text(kk, UI.t("common.max"), true)


# ---------------------------------------------------------------------------
# Admiralty staff
# ---------------------------------------------------------------------------

func _admiral_bild(parent: Node, a: Dictionary, hoehe: float = 150) -> void:
	var tr := UI.bild(parent, "res://bilder/admirale/%s-%d.jpg" % [cfg.nation.id, (int(a.id) - 1) % 6 + 1], hoehe)
	tr.custom_minimum_size.x = hoehe * 0.85
	tr.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN


func _render_admiralstab() -> void:
	var s := _leeren("admiralstab")
	var k := UI.karte(s, UI.t("adm.staff"))
	UI.text(k, UI.t("adm.help"), true)
	var g := GridContainer.new()
	g.columns = 2 if size.x > 1100 else 1
	g.add_theme_constant_override("h_separation", 12)
	g.add_theme_constant_override("v_separation", 12)
	s.add_child(g)
	for a in st.admirals:
		var kk := UI.karte(g)
		kk.get_parent().custom_minimum_size.x = 480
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
		nk.tooltip_text = UI.t("adm.info.tip")
		var z := UI.zeile(v)
		UI.text(z, "[b]%s[/b] %s" % [a.rank, UI.farbe(UI.t("adm.wounded"), UI.BAD) if a.wounded_until else (UI.farbe(UI.t("adm.busy"), UI.WARN) if a.busy else UI.farbe(UI.t("adm.ready"), UI.GOOD))])
		if a.wounded_until:
			_countdown(z, a.wounded_until)
		var f: float = (a.xp - a.level_xp) / float(a.next_xp - a.level_xp) if a.next_xp else 1.0
		UI.balken(v, f, 260, UI.BRASS).tooltip_text = UI.t("adm.xp", {"xp": UI.fmt(a.xp)}) + ((" / " + UI.fmt(a.next_xp)) if a.next_xp else "")
		if a.age:
			UI.text(v, UI.t("adm.agefrom", {"age": a.age, "place": a.birthplace}), true)
		UI.text(v, "%s: [b]%d / %d[/b] · %s" % [UI.t("adm.col.battles"), int(a.battles), int(a.wins), UI.t("adm.sunk", {"t": "[b]%s t[/b]" % UI.fmt(a.sunk_t)})], true)
		UI.text(v, "%s: %s" % [UI.t("adm.col.skills"), " · ".join(a.skills) if a.skills.size() else "–"], true)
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
	var k := UI.karte(sp, UI.t("map.title", {"theatre": cfg.nation.theatre.name}))
	k.get_parent().size_flags_stretch_ratio = 2.0
	var karte := Seekarte.new()
	k.add_child(karte)
	karte.setzen(cfg, st)
	karte.mission_gewaehlt.connect(_zur_mission)
	UI.text(k, UI.t("map.help", {"thr": thr}), true)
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
		b.tooltip_text = "%d %%" % roundi(c)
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
	var k := UI.karte(s, UI.t("werft.slips"))
	UI.text(k, UI.t("werft.docks", {"used": st.docks_used, "total": st.buildings.docks.value, "max": UI.fmt(yard)}), true)
	if building.size():
		var zeilen := []
		for x in building:
			var b := UI.balken(null, 0, 220, UI.ACCENT)
			_fortschritte.append([b, x.ready_at, x.build_total])
			var cd := Label.new()
			_countdowns.append([cd, x.ready_at])
			cd.text = UI.fmt_dur(x.ready_at - welt.now())
			var akt: Control = Control.new()
			if x.status == "bau":
				var xid = x.id
				var xn = x.name
				akt = Button.new()
				akt.text = UI.t("werft.cancel")
				akt.tooltip_text = UI.t("werft.cancel.tip")
				akt.add_theme_color_override("font_color", Color("f0a99f"))
				akt.pressed.connect(func(): frage(UI.t("werft.cancel.confirm", {"name": xn}), func():
					if api("ship/scrap", {"id": xid}) != null:
						refresh()))
			zeilen.append(["[b]%s[/b]" % UI.esc(x.name), UI.esc(x.design_name) + ((" " + UI.farbe(UI.t("status.umbau"), UI.WARN)) if x.status == "umbau" else ""),
				UI.hull_name(x.stats), "%s t" % UI.fmt(x.stats.displacement), b, cd, akt])
		UI.tabelle(k, [UI.t("col.name"), UI.t("col.class"), UI.t("col.type"), UI.t("col.disp"), UI.t("col.progress"), UI.t("col.remaining"), ""], zeilen)
	else:
		UI.text(k, UI.t("werft.none"), true)
	var o := UI.karte(s, UI.t("werft.order"))
	if st.designs.is_empty():
		UI.text(o, UI.t("werft.nodesigns"), true)
		return
	var zeilen := []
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
		var name_feld := LineEdit.new()
		name_feld.placeholder_text = UI.t("werft.autoname")
		name_feld.max_length = 40
		name_feld.custom_minimum_size.x = 140
		var did = d.id
		var akt := VBoxContainer.new()
		var b := UI.knopf(akt, UI.t("werft.laykeel"), func(): bauen(did, name_feld.text), "primary")
		b.disabled = reason != ""
		b.tooltip_text = reason
		if reason:
			var grund := UI.label(akt, reason, UI.BAD, 11)
			# long reasons wrap instead of widening the whole table
			grund.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			grund.custom_minimum_size.x = 170
		zeilen.append(["[b]%s[/b]" % UI.esc(d.name), UI.hull_name(ds), "%s t" % UI.fmt(ds.displacement), UI.armament(ds),
			UI.farbe("%s %s" % [UI.fmt(ds.cost), UI.waehrung], UI.BAD if res.money < ds.cost else UI.TEXT),
			UI.farbe("%s t" % UI.fmt(ds.steel), UI.BAD if res.steel < ds.steel else UI.TEXT),
			UI.farbe(UI.fmt(ds.crew), UI.BAD if res.sailors < ds.crew else UI.TEXT), UI.fmt_span(ds.build_min), name_feld, akt])
	UI.tabelle(o, [UI.t("col.class"), UI.t("col.type"), UI.t("col.disp"), UI.t("col.armament"), UI.t("col.cost"), UI.t("res.steel"), UI.t("col.crew"),
		UI.t("col.buildtime"), UI.t("col.shipname"), ""], zeilen)


func bauen(design_id, name: String = "") -> void:
	if api("build", {"design_id": design_id, "name": name}) != null:
		toast(UI.t("werft.laid"), "good")
		refresh()
		switch_tab("werft")


# ---------------------------------------------------------------------------
# Fleet
# ---------------------------------------------------------------------------

func _status_zelle(x: Dictionary) -> Control:
	var h := HBoxContainer.new()
	var c: Color = {"bereit": UI.GOOD, "bau": UI.ACCENT, "reparatur": UI.BAD, "gefecht": UI.WARN, "umbau": UI.WARN, "reserve": UI.MUTED, "aktivierung": UI.ACCENT, "munition": UI.ACCENT}.get(x.status, UI.TEXT)
	UI.label(h, UI.t("status." + x.status), c, 12)
	if x.ready_at and x.status in TIMED:
		_countdown(h, x.ready_at)
	return h


func _crew_zelle(x: Dictionary) -> Control:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 1)
	UI.text(v, "%s %s" % [UI.t("flotte.men", {"n": UI.fmt(x.crew)}), UI.farbe(UI.rank_name(x.rank), UI.BRASS)], true)
	var lo: float = cfg.ranks[int(x.rank)][0]
	var f: float = (x.xp - lo) / float(x.next_xp - lo) if x.next_xp else 1.0
	UI.balken(v, f, 90, UI.BRASS).tooltip_text = UI.t("flotte.xp", {"xp": UI.fmt(x.xp)}) + ((" / " + UI.fmt(x.next_xp)) if x.next_xp else "")
	return v


func _render_flotte() -> void:
	var s := _leeren("flotte")
	var k := UI.karte(s, UI.t("flotte.title"))
	if st.ships.is_empty():
		UI.text(k, UI.t("flotte.empty"), true)
		return
	var zeilen := []
	for x in st.ships:
		var akt := HBoxContainer.new()
		var xid = x.id
		var xn = x.name
		UI.knopf(akt, UI.t("flotte.rename"), func(): eingabe(UI.t("flotte.rename.prompt"), xn, func(n):
			if n.strip_edges() != "" and api("ship/rename", {"id": xid, "name": n}) != null:
				refresh()), "small")
		if x.status == "bereit":
			UI.knopf(akt, UI.t("flotte.refit"), func(): _show_refit(xid), "small", UI.t("flotte.refit.tip"))
			UI.knopf(akt, UI.t("status.reserve"), func(): if api("ship/reserve", {"id": xid}) != null: refresh(), "small", UI.t("flotte.reserve.tip"))
		if x.status == "reserve":
			UI.knopf(akt, UI.t("flotte.reactivate"), func(): if api("ship/reserve", {"id": xid}) != null: refresh(), "small", UI.t("flotte.reactivate.tip"))
		if x.status in ["bereit", "reserve", "reparatur", "munition"]:
			UI.knopf(akt, UI.t("flotte.scrap"), func(): frage(UI.t("flotte.scrap.confirm", {"name": xn}), func():
				if api("ship/scrap", {"id": xid}) != null:
					refresh()), "danger")
		zeilen.append(["[b]%s[/b]" % UI.esc(x.name), UI.hull_name(x.stats), UI.esc(x.design_name), "%s t" % UI.fmt(x.stats.displacement), "%d kn" % int(x.stats.speed),
			UI.armament(x.stats), "%d / %d mm" % [int(x.stats.belt), int(x.stats.deck)], _crew_zelle(x),
			"%d / %d%s" % [int(x.battles), int(x.kills), ("\n[color=#8ea0b3]%s t[/color]" % UI.fmt(x.sunk_t)) if x.sunk_t else ""],
			UI.hp_balken(x.hp, x.max_hp), _status_zelle(x), akt])
	UI.tabelle(k, [UI.t("col.name"), UI.t("col.type"), UI.t("col.class"), UI.t("col.disp"), UI.t("col.speed"), UI.t("col.armament"), UI.t("col.armour"),
		UI.t("col.crew"), UI.t("flotte.col.battles"), UI.t("col.condition"), UI.t("adm.col.status"), ""], zeilen)
	UI.text(k, UI.t("flotte.upkeep", {"upkeep": UI.fmt(st.player.upkeep), "per": UI.fmt(st.upkeep_per_kt, 1), "cur": UI.waehrung}) + " " + UI.t("flotte.refit.help"), true)
	UI.text(k, UI.t("flotte.crew.help"), true)


func _show_refit(id) -> void:
	var ship = null
	for x in st.ships:
		if int(x.id) == int(id):
			ship = x
	var r = api("ship/refit_options", {"id": id})
	if ship == null or r == null:
		return
	var res := _live()
	var v := fenster(900)
	UI.ueberschrift(v, UI.t("refit.title", {"name": ship.name}))
	UI.text(v, UI.t("refit.now", {"what": "%s · %s · %s t · %s" % [UI.esc(ship.design_name), UI.hull_name(ship.stats), UI.fmt(ship.stats.displacement), UI.armament(ship.stats)], "rank": UI.rank_name(ship.rank)}), true)
	if r.options.is_empty():
		UI.text(v, UI.t("refit.none"), true)
		return
	var zeilen := []
	for o in r.options:
		var ok: bool = res.money >= o.cost and res.steel >= o.steel and res.sailors >= o.crew
		var oid = o.id
		var b := Button.new()
		b.text = UI.t("flotte.refit")
		b.disabled = not ok
		b.tooltip_text = "" if ok else UI.t("refit.nores")
		b.pressed.connect(func():
			if api("ship/refit", {"id": id, "design_id": oid}) != null:
				v.get_meta("dim").queue_free()
				toast(UI.t("refit.started", {"name": ship.name}), "good")
				refresh())
		zeilen.append(["[b]%s[/b]" % UI.esc(o.name), UI.fmt(o.stats.displacement), str(int(o.stats.speed)), UI.armament(o.stats), "%d / %d" % [int(o.stats.belt), int(o.stats.deck)],
			"%s %s" % [UI.fmt(o.cost), UI.waehrung], "%s t%s" % [UI.fmt(o.steel), ("\n" + UI.t("refit.sailors", {"n": UI.fmt(o.crew)})) if o.crew else ""], UI.fmt_span(o.minutes), b])
	UI.tabelle(v, [UI.t("refit.col.design"), "t", "kn", UI.t("col.armament"), UI.t("col.armour"), UI.t("col.cost"), UI.t("res.steel"), UI.t("refit.col.time"), ""], zeilen)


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
	var t := UI.karte(s)
	var zeilen := []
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
		var pips := ""
		for i in int(tech.max):
			pips += UI.farbe("●", UI.BRASS) if i < lvl else UI.farbe("○", UI.MUTED)
		var effect: String
		if key == "schiffstypen":
			effect = UI.t("fo.available", {"list": ", ".join(st.unlocks.hulls.map(func(h): return UI.hull_type(h)))})
		elif key == "kaliber":
			effect = UI.t("fo.maincal", {"cal": UI.fmt(st.unlocks.max_cal / 10.0, 1)})
		else:
			effect = UI.esc(tech.desc)
		var naechst := "[color=#8ea0b3]%s[/color]" % UI.t("common.max")
		if c != null:
			naechst = UI.esc(c.label)
			if c.prestige:
				naechst += "\n" + UI.farbe("%s %s" % [UI.t("res.prestige"), UI.fmt(c.prestige)], UI.GOOD if p.prestige >= c.prestige else UI.BAD)
			if c.get("year", 1900) > 1900:
				naechst += " " + UI.farbe("· " + UI.t("common.from", {"year": c.year}), UI.GOOD if st.era.year >= c.year else UI.BAD)
		var akt := VBoxContainer.new()
		if c != null:
			var kk = key
			var b := UI.knopf(akt, UI.t("fo.do"), func():
				if api("research", {"key": kk}) != null:
					toast(UI.t("fo.started"), "good")
					refresh(), "primary")
			b.disabled = reason != ""
			b.tooltip_text = reason
			if reason and not running:
				var grund := UI.label(akt, reason, UI.BAD, 11)
				# long reasons wrap instead of widening the whole table
				grund.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				grund.custom_minimum_size.x = 170
		zeilen.append(["[b]%s[/b]" % tech.name, "[color=#8ea0b3]%s[/color]" % tech.kind, pips, effect, naechst,
			("%s %s\n[color=#8ea0b3]%s[/color]" % [UI.fmt(c.money), UI.waehrung, UI.fmt_span(c.minutes)]) if c != null else "–", akt])
	UI.tabelle(t, [UI.t("fo.col.tech"), UI.t("fo.col.area"), UI.t("hafen.b.level"), UI.t("fo.col.effect"), UI.t("fo.col.next"), UI.t("col.cost"), ""], zeilen)
	UI.text(t, UI.t("fo.help"), true)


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
	if ab:
		var h := _hinweis(s, UI.t("ge.open"))
		if ab.resumable:
			UI.knopf(h, UI.t("ge.resume"), func():
				var d = api("battle/resume", {"battle_id": ab.id})
				if d != null:
					_enter_battle(d), "primary")
		UI.knopf(h, UI.t("ge.abort"), func(): frage(UI.t("ge.abort.confirm"), func():
			if api("battle/abort", {"battle_id": ab.id}) != null:
				refresh()))
	var sp := HBoxContainer.new()
	sp.add_theme_constant_override("separation", 12)
	s.add_child(sp)
	var k := UI.karte(sp, UI.t("ge.force"), 360)
	k.get_parent().size_flags_horizontal = Control.SIZE_FILL
	var z := UI.zeile(k)
	UI.knopf(z, UI.t("ge.pick.none"), func(): picked.clear(); _render_gefecht(), "small")
	UI.knopf(z, UI.t("ge.pick.all", {"n": max_sortie}), func(): picked.clear(); _pick_largest(ready); _render_gefecht(), "small", UI.t("ge.pick.all.tip"))
	if ready.is_empty():
		UI.text(k, UI.t("ge.noready"), true)
	for x in ready:
		var cb := CheckBox.new()
		cb.button_pressed = picked.has(int(x.id))
		cb.disabled = full and not picked.has(int(x.id))
		if cb.disabled:
			cb.tooltip_text = UI.t("ge.pick.max", {"n": max_sortie})
		var xid := int(x.id)
		cb.toggled.connect(func(on):
			if on:
				picked[xid] = true
			else:
				picked.erase(xid)
			_render_gefecht.call_deferred())
		var h := HBoxContainer.new()
		h.add_child(cb)
		UI.text(h, "[b]%s[/b] %s\n[font_size=12][color=#8ea0b3]%s · %s t · %s[/color][/font_size]" % [UI.esc(x.name), UI.farbe(UI.rank_name(x.rank), UI.BRASS), UI.hull_name(x.stats), UI.fmt(x.stats.displacement), UI.armament(x.stats)])
		k.add_child(h)
	UI.text(k, UI.t("ge.picked", {"n": UI.farbe("[b]%d / %d[/b]" % [picked.size(), max_sortie], UI.GOOD if full else UI.TEXT), "t": UI.fmt(picked_t)}) + "\n" + UI.t("ge.picked.help", {"n": max_sortie}), true)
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
		UI.text(k, "%s ⚑ [b]%s[/b]" % [UI.t("adm.lead"), ("%s %s" % [lead.rank, lead.name]) if lead != null else UI.t("adm.none")])
		if st.admirals.size() > 1:
			var ob := OptionButton.new()
			ob.add_item(UI.t("adm.auto"))
			ob.set_item_metadata(0, null)
			for a in st.admirals:
				ob.add_item("%s %s%s" % [a.short, a.name, (" – " + UI.t("adm.wounded")) if a.wounded_until else ""])
				ob.set_item_metadata(ob.item_count - 1, a.id)
				ob.set_item_disabled(ob.item_count - 1, not a.available)
				if admiral_id != null and int(a.id) == int(admiral_id):
					ob.select(ob.item_count - 1)
			ob.item_selected.connect(func(i): admiral_id = ob.get_item_metadata(i); _render_gefecht.call_deferred())
			k.add_child(ob)
		if lead != null:
			UI.text(k, " · ".join(lead.skills) if lead.skills.size() else UI.t("adm.noskills"), true)
	var fogb := CheckBox.new()
	fogb.text = UI.t("ge.fog") + " – " + UI.t("ge.fog.bonus")
	fogb.tooltip_text = UI.t("ge.fog.tip")
	fogb.button_pressed = fog_wahl
	fogb.toggled.connect(func(on): fog_wahl = on; Speicher.einst_setzen("fog", on))
	k.add_child(fogb)
	k.add_child(HSeparator.new())
	UI.ueberschrift(k, UI.t("ge.ex"), false)
	UI.text(k, UI.t("ge.ex.text"), true)
	UI.label(k, UI.t("ge.ex.enemy"), UI.MUTED, 12)
	var eo := OptionButton.new()
	eo.add_item(UI.t("ge.ex.same"))
	eo.set_item_metadata(0, "")
	for h in cfg.hull_order:
		eo.add_item(UI.t("ge.ex.only", {"type": UI.hull_type(h)}))
		eo.set_item_metadata(eo.item_count - 1, h)
		if h == exercise_enemy:
			eo.select(eo.item_count - 1)
	eo.item_selected.connect(func(i): exercise_enemy = eo.get_item_metadata(i); Speicher.einst_setzen("exerciseEnemy", exercise_enemy))
	k.add_child(eo)
	var exb := UI.knopf(k, UI.t("ge.ex.start", {"n": picked.size()}), func():
		var d = api("exercise", {"ship_ids": picked.keys(), "enemy": exercise_enemy if exercise_enemy != "" else null, "admiral_id": _chosen_admiral()})
		if d != null:
			d.fog = fog_wahl
			_enter_battle(d), "primary")
	exb.disabled = picked.is_empty() or ab != null
	# Missions
	var rechts := VBoxContainer.new()
	rechts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rechts.add_theme_constant_override("separation", 12)
	sp.add_child(rechts)
	_stufen(rechts, st.player)
	UI.knopf(rechts, UI.t("ge.recon"), func(): if api("missions/refresh", {}) != null: refresh())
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
		var kopf := UI.zeile(mk)
		if m.get("defense"):
			_zeit_satz(kopf, "ge.defense", {}, m.deadline, false, UI.BAD)
		else:
			UI.label(kopf, UI.t("diff." + m.key), {"easy": UI.GOOD, "medium": UI.WARN, "hard": UI.BAD}.get(m.key, UI.TEXT), 12)
		if int(m.get("stufe", 1)) > 1:
			UI.label(kopf, UI.t("stf.badge", {"n": UI.roemisch(int(m.stufe))}), UI.BRASS, 12)
		UI.ueberschrift(mk, m.title, false)
		UI.text(mk, UI.esc(m.desc), true)
		var tv: Array = m.tech.values() if m.get("tech") is Dictionary else []
		var avg := 0.0
		for x in tv:
			avg += x
		avg = avg / tv.size() if tv.size() else 0.0
		var meta := "☁ %s · %s" % [m.weather.name if m.get("weather") else "–", UI.t("ge.enemytech", {"n": UI.fmt(avg, 1)})]
		if m.get("convoy"):
			meta += " · [b]%s[/b]" % ("🚢 " + UI.t("ge.escort") if m.convoy == "escort" else ("⚓ " + UI.t("ge.landing") if m.convoy == "landing" else "🎯 " + UI.t("ge.raid")))
		UI.text(mk, meta, true)
		var ter := _terrain_text(m.get("terrain"), m.get("night"))
		if ter != "":
			UI.text(mk, ter, true, UI.WARN)
		if m.get("convoy") == "escort" or m.get("convoy") == "landing":
			var liste := ", ".join(m.merchants.map(func(x): return "%s (%s t, %d kn)" % [x.name, UI.fmt(x.stats.displacement), int(x.stats.speed)]))
			if m.convoy == "escort":
				UI.text(mk, UI.t("ge.protect", {"list": UI.esc(liste)}) + " " + UI.t("ge.protect.prize", {"n": UI.fmt(2500), "cur": UI.waehrung}), true)
			else:
				UI.text(mk, UI.t("ge.landing.list", {"list": UI.esc(liste), "n": UI.fmt(4000), "cur": UI.waehrung, "c": 40}), true)
		var zeilen := []
		for e in m.enemies:
			zeilen.append([UI.esc(e.name), UI.hull_name(e.stats), UI.fmt(e.stats.displacement), "[font_size=12]%s, %d kn[/font_size]" % [UI.armament(e.stats), int(e.stats.speed)], "[font_size=12]%s[/font_size]" % UI.rank_name(e.get("rank", 0))])
		UI.tabelle(mk, [UI.t("ge.col.enemy"), UI.t("col.type"), "t", UI.t("col.armament"), UI.t("col.crew")], zeilen)
		var txt := UI.t("ge.tonnage", {"t": "[b]%s t[/b]" % UI.fmt(m.tonnage), "prize": "[b]%s %s[/b]" % [UI.fmt(m.reward), UI.waehrung]})
		if picked_t:
			var stg := _strength(picked_t, m)
			txt += "\n%s %s – %s" % [UI.t("str.label"), UI.farbe("[b]%s[/b]" % (("%s : 1" % UI.fmt(stg.ratio, 1)) if stg.ratio >= 1 else ("1 : %s" % UI.fmt(1 / maxf(stg.ratio, 0.01), 1))), stg.color), stg.label]
		if m.get("defense"):
			txt += "\n" + UI.t("ge.defense.stakes")
		UI.text(mk, txt)
		var mid = m.id
		var b := UI.knopf(mk, UI.t("ge.sortie"), func(): _sortie(mid), "primary")
		b.disabled = picked.is_empty() or ab != null
	if ziel_karte != null:
		_scroll.ensure_control_visible.call_deferred(ziel_karte)
		highlight = null
	# Archive
	var ar := UI.karte(s, UI.t("ge.archive"))
	if archive.is_empty():
		UI.text(ar, UI.t("ge.archive.none"), true)
		return
	var zeilen := []
	for b in archive:
		var akt := HBoxContainer.new()
		var bid = b.id
		UI.knopf(akt, UI.t("ge.report"), func(): _show_report(bid), "small")
		if b.replay:
			UI.knopf(akt, "▶ " + UI.t("ge.replay"), func(): _replay(bid), "small", UI.t("ge.replay.tip"))
		zeilen.append(["[font_size=12]%s[/font_size]" % UI.fmt_clock(b.finished), UI.esc(b.title), UI.esc(b.region if b.region else "–"), UI.esc(b.weather if b.weather else "–"),
			UI.farbe(UI.t("outcome." + b.outcome), {"victory": UI.GOOD, "defeat": UI.BAD}.get(b.outcome, UI.WARN)), "%d / %d" % [int(b.sunk), int(b.foes)], str(int(b.lost)),
			"%s %s" % [UI.fmt(b.money), UI.waehrung], akt])
	UI.tabelle(ar, [UI.t("ge.col.date"), UI.t("ge.col.battle"), UI.t("ge.col.region"), UI.t("ge.col.weather"), UI.t("ge.col.result"), UI.t("ge.col.sunk"),
		UI.t("ge.col.lost"), UI.t("ge.col.prize"), ""], zeilen)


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
	UI.text(z, "[b]%s[/b]" % UI.t("stf.title"))
	for i in range(1, 6):
		var b := UI.knopf(z, ("🔒 " if i > mx else "") + UI.roemisch(i), func(): if api("missions/stufe", {"stufe": i}) != null: refresh(), "small")
		b.disabled = i > mx
		if i > mx:
			b.tooltip_text = UI.t("stf.locked", {"need": p.stufe_noetig, "prev": UI.roemisch(i - 1)})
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
	var meta := "%s · %s · %s · %s · %s" % [UI.fmt_clock(r.finished), UI.esc(res.get("region", "")), UI.esc(res.get("weather", "")),
		UI.t("rep.duration", {"t": Gefecht.fmt_t(res.duration)}), UI.t("rep.prize", {"money": "%s %s" % [UI.fmt(res.money), UI.waehrung], "steel": UI.fmt(res.steel)})]
	if res.get("ammo_cost"):
		meta += " · " + UI.t("b.res.ammo", {"n": "%s %s" % [UI.fmt(res.ammo_cost), UI.waehrung], "t": UI.fmt(res.ammo_t)})
	if res.get("control_change"):
		meta += " · " + UI.t("rep.influence", {"n": "%s%s" % ["+" if res.control_change > 0 else "", UI.fmt(res.control_change)]})
	UI.text(v, meta, true)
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
