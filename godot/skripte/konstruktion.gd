class_name Konstruktion
extends VBoxContainer
## Design office like designer.js: design with sliders, side view, weight bars, key figures,
## list of designs.

const SZ = preload("res://skripte/schiffzeichnung.gd")
const WEIGHT_COLORS := {
	"Rumpf": Color("6b7b8c"), "Maschine": Color("c9844b"), "Hauptartillerie": Color("d0ab5c"), "Mittelartillerie": Color("a98d4c"),
	"Torpedos": Color("8fbf6a"), "Gürtelpanzer": Color("5b9bd5"), "Deckpanzer": Color("3f74a8"), "Turmpanzer": Color("86b6e3"),
	"Ausrüstung & Brennstoff": Color("8a7aa6"),
}

var haupt   # main.gd (api, refresh, build)
var cfg: Dictionary
var design: Dictionary = {}
var stats = null
var errors: Array = []
var edit_id = null
var design_name := ""
var designs: Array = []
var unlocks = null
var show_armor := false

var _steuer: VBoxContainer
var _bild: Control
var _gewicht: Control
var _legende: HFlowContainer
var _werte: VBoxContainer
var _fehler: VBoxContainer
var _name: LineEdit
var _neu: Button
var _ueber: Button
var _liste: VBoxContainer
var _ausgaben := {}


func einrichten(h, config: Dictionary) -> void:
	haupt = h
	cfg = config
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var oben := HBoxContainer.new()
	oben.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	oben.add_theme_constant_override("separation", 12)
	add_child(oben)
	_steuer = UI.karte(oben, "", 320)
	_steuer.get_parent().size_flags_horizontal = Control.SIZE_FILL
	var mitte := VBoxContainer.new()
	mitte.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mitte.size_flags_stretch_ratio = 1.6
	oben.add_child(mitte)
	var k := UI.karte(mitte)
	_bild = Control.new()
	_bild.custom_minimum_size = Vector2(300, 240)
	_bild.draw.connect(func(): SZ.side_view(_bild, _bild.size, stats, show_armor, get_theme_default_font()))
	_bild.resized.connect(_bild.queue_redraw)
	k.add_child(_bild)
	var cb := CheckBox.new()
	cb.text = UI.t("de.showbelt")
	cb.toggled.connect(func(on): show_armor = on; _bild.queue_redraw())
	k.add_child(cb)
	_gewicht = Control.new()
	_gewicht.custom_minimum_size.y = 16
	_gewicht.draw.connect(_zeichne_gewicht)
	k.add_child(_gewicht)
	_legende = UI.fluss(k)
	var sv := UI.karte(mitte)
	UI.label(sv, UI.t("de.classname"), UI.MUTED, 12)
	_name = LineEdit.new()
	_name.max_length = 40
	_name.placeholder_text = UI.t("de.classname.ph")
	_name.text_changed.connect(func(t): design_name = t)
	sv.add_child(_name)
	_fehler = VBoxContainer.new()
	sv.add_child(_fehler)
	var akt := UI.zeile(sv)
	_neu = UI.knopf(akt, UI.t("de.savenew"), func(): _speichern(false), "primary")
	_ueber = UI.knopf(akt, UI.t("de.saveover"), func(): _speichern(true))
	_ueber.visible = false
	UI.knopf(akt, UI.t("de.suggest"), func(): suggest(design.hull, design.displacement))
	_werte = UI.karte(oben, "", 300)
	_werte.get_parent().size_flags_horizontal = Control.SIZE_FILL
	_liste = UI.karte(self, UI.t("de.designs"))
	suggest("cl", 5500)


func set_unlocks(u: Dictionary) -> void:
	var changed := JSON.stringify(u) != JSON.stringify(unlocks)
	unlocks = u
	if changed and not design.is_empty():
		_render_controls()


func hull_locked(k: String) -> bool:
	return unlocks != null and not unlocks.hulls.has(k)


func cal_locked(c) -> bool:
	return unlocks != null and c > unlocks.max_cal


func suggest(hull: String, disp) -> void:
	var r = haupt.api("design/suggest", {"hull": hull, "displacement": disp})
	if r == null:
		return
	edit_id = null
	_apply(r)


func _apply(r: Dictionary) -> void:
	design = r.design
	stats = r.stats
	errors = r.errors
	_render_controls()
	_render_stats()


func _evaluate() -> void:
	var r = haupt.api("design/evaluate", {"design": design})
	if r == null:
		return
	stats = r.stats
	errors = r.errors
	_render_stats()


func _field_text(key: String) -> String:
	var d := design
	match key:
		"displacement": return "%s t" % UI.fmt(d.displacement)
		"speed": return "%d kn" % int(d.speed)
		"belt", "deck": return "%d mm" % int(d[key])
	return str(int(d[key]))


func _render_controls() -> void:
	for c in _steuer.get_children():
		c.queue_free()
	_ausgaben.clear()
	var d := design
	var h: Dictionary = cfg.hulls[d.hull]
	UI.ueberschrift(_steuer, UI.t("tab.konstruktion"))
	UI.label(_steuer, UI.t("de.hull"), UI.MUTED, 12)
	var ob := OptionButton.new()
	for k in cfg.hull_order:
		ob.add_item(("🔒 " if hull_locked(k) else "") + UI.hull_type(k))
		ob.set_item_metadata(ob.item_count - 1, k)
		if hull_locked(k) and k != d.hull:
			ob.set_item_disabled(ob.item_count - 1, true)
		if k == d.hull:
			ob.select(ob.item_count - 1)
	ob.item_selected.connect(func(i):
		var k: String = ob.get_item_metadata(i)
		var hh: Dictionary = cfg.hulls[k]
		suggest.call_deferred(k, roundf((hh.min_t + hh.max_t) / 2.0 / 100) * 100))
	_steuer.add_child(ob)
	_regler(_steuer, "displacement", UI.t("de.disp"), h.min_t, h.max_t, 100)
	_regler(_steuer, "speed", UI.t("de.maxspeed"), h.speed[0], h.speed[1], 1)
	UI.ueberschrift(_steuer, UI.t("de.main"), false)
	var main_cals: Array = cfg.calibers.filter(func(c): return c >= h.min_cal and c <= h.max_cal)
	_auswahl(_steuer, "main_cal", main_cals, true)
	_regler(_steuer, "main_turrets", UI.t("de.turrets"), h.turrets[0], h.turrets[1], 1)
	_regler(_steuer, "main_barrels", UI.t("de.barrels"), h.barrels[0], h.barrels[1], 1)
	if h.sec[1] > 0:
		UI.ueberschrift(_steuer, UI.t("de.sec"), false)
		_auswahl(_steuer, "sec_cal", cfg.calibers.filter(func(c): return c <= h.sec_cal), false)
		_regler(_steuer, "sec_count", UI.t("de.guns"), h.sec[0], h.sec[1], 2)
	if h.torps[1] > 0:
		UI.ueberschrift(_steuer, UI.t("de.torpedoes"), false)
		_regler(_steuer, "torps", UI.t("de.tubes"), h.torps[0], h.torps[1], 2)
	UI.ueberschrift(_steuer, UI.t("de.armour"), false)
	_regler(_steuer, "belt", UI.t("de.belt"), 0, h.belt_max, 5)
	_regler(_steuer, "deck", UI.t("de.deck"), 0, h.deck_max, 5)
	_name.text = design_name
	_ueber.visible = edit_id != null


func _regler(parent: Node, key: String, label: String, mn: float, mx: float, step: float) -> void:
	var z := UI.zeile(parent)
	UI.label(z, label, UI.MUTED, 12)
	var out := UI.label(z, _field_text(key), UI.TEXT, 13)
	out.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	out.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_ausgaben[key] = out
	var s := HSlider.new()
	s.min_value = mn
	s.max_value = mx
	s.step = step
	s.value = design[key]
	s.value_changed.connect(func(v):
		design[key] = v
		out.text = _field_text(key)
		_evaluate())
	parent.add_child(s)


func _auswahl(parent: Node, key: String, cals: Array, sperren: bool) -> void:
	UI.label(parent, UI.t("de.calibre"), UI.MUTED, 12)
	var ob := OptionButton.new()
	for c in cals:
		var locked := sperren and cal_locked(c)
		ob.add_item(("🔒 " if locked else "") + UI.cal_name(c))
		ob.set_item_metadata(ob.item_count - 1, c)
		if locked and c != design[key]:
			ob.set_item_disabled(ob.item_count - 1, true)
		if int(c) == int(design[key]):
			ob.select(ob.item_count - 1)
	ob.item_selected.connect(func(i): design[key] = ob.get_item_metadata(i); _evaluate())
	parent.add_child(ob)


func _zeichne_gewicht() -> void:
	if not (stats is Dictionary):
		return
	var total: float = maxf(stats.displacement, stats.weight_total)
	var x := 0.0
	var w := _gewicht.size.x
	for k in stats.weights:
		var bw: float = stats.weights[k] / total * w
		_gewicht.draw_rect(Rect2(x, 0, bw, _gewicht.size.y), WEIGHT_COLORS.get(k, Color.GRAY))
		x += bw
	_gewicht.draw_rect(Rect2(0, 0, w, _gewicht.size.y), UI.LINE, false, 1)


func _render_stats() -> void:
	if not (stats is Dictionary):
		return
	var s: Dictionary = stats
	_bild.queue_redraw()
	_gewicht.queue_redraw()
	for c in _legende.get_children():
		c.queue_free()
	for k in s.weights:
		var l := UI.label(_legende, "■ %s %s t" % [UI.t("weight." + k), UI.fmt(s.weights[k])], WEIGHT_COLORS.get(k, Color.GRAY), 11)
		l.add_theme_color_override("font_color", WEIGHT_COLORS.get(k, Color.GRAY).lightened(0.25))
	for c in _werte.get_children():
		c.queue_free()
	var g: Dictionary = s.main
	UI.ueberschrift(_werte, UI.hull_name(s))
	var kv := func(rows: Array): UI.tabelle(_werte, ["", ""], rows)
	kv.call([[UI.t("de.disp"), "%s t" % UI.fmt(s.displacement)], [UI.t("de.used"), "%s t" % UI.fmt(s.weight_total)],
		[UI.t("de.free"), UI.farbe("%s t" % UI.fmt(s.free), UI.GOOD if s.free >= 0 else UI.BAD)],
		[UI.t("de.size"), "%s × %s m" % [UI.fmt(s.length, 1), UI.fmt(s.beam, 1)]], [UI.t("de.power"), UI.t("de.hp", {"n": UI.fmt(s.shp)})],
		[UI.t("de.speed"), "%d kn" % int(s.speed)], [UI.t("de.turn"), "%s °/s" % UI.fmt(s.turn_rate, 1)], [UI.t("de.struct"), UI.fmt(s.hp)]])
	UI.ueberschrift(_werte, UI.t("col.armament"), false)
	var arm := [[UI.t("de.main"), "%d×%d %s" % [int(s.main_turrets), int(s.main_barrels), UI.cal_name(g.cal)]], [UI.t("de.shell"), "%s kg" % UI.fmt(g.shell_kg, 1)],
		[UI.t("de.broadside"), "%s kg" % UI.fmt(s.broadside_kg)], [UI.t("de.range"), "%s km" % UI.fmt(g.range / 1000.0, 1)],
		[UI.t("de.rof"), UI.t("de.rof.unit", {"n": UI.fmt(60 / g.reload, 1)})], [UI.t("de.velocity"), "%d m/s" % int(g.velocity)],
		[UI.t("de.pen", {"km": 10}), UI.t("de.pen.value", {"side": s.pen_10km[0], "deck": s.pen_10km[1]})],
		[UI.t("de.pen", {"km": 20}), ("%d mm / %d mm" % [s.pen_20km[0], s.pen_20km[1]]) if g.range >= 20000 else UI.t("de.outofrange")]]
	if s.sec_count:
		arm.append([UI.t("de.sec"), "%d× %s" % [int(s.sec_count), UI.cal_name(s.sec.cal)]])
	if s.torps:
		arm.append([UI.t("de.tubes"), str(int(s.torps))])
	kv.call(arm)
	UI.ueberschrift(_werte, UI.t("de.protection"), false)
	kv.call([[UI.t("de.belt.short"), "%d mm" % int(s.belt)], [UI.t("de.deck.short"), "%d mm" % int(s.deck)]])
	UI.ueberschrift(_werte, UI.t("de.build"), false)
	kv.call([[UI.t("col.cost"), "%s %s" % [UI.fmt(s.cost), UI.waehrung]], [UI.t("res.steel"), "%s t" % UI.fmt(s.steel)],
		[UI.t("col.crew"), UI.t("de.sailors", {"n": UI.fmt(s.crew)})], [UI.t("col.buildtime"), UI.fmt_span(s.build_min)]])
	for c in _fehler.get_children():
		c.queue_free()
	if errors.size():
		UI.text(_fehler, "\n".join(errors.map(func(e): return UI.esc(e))) + "\n" + UI.t("de.errors.help"), false, UI.WARN)
	_neu.disabled = errors.size() > 0
	_ueber.disabled = errors.size() > 0


func set_designs(list: Array) -> void:
	designs = list
	for c in _liste.get_children():
		if c is GridContainer or c is Label or c is RichTextLabel:
			if c.get_index() > 0:
				c.queue_free()
	if list.is_empty():
		UI.text(_liste, UI.t("de.nodesigns"), true)
		return
	var zeilen := []
	for d in list:
		var s: Dictionary = d.stats
		var akt := HBoxContainer.new()
		var id = d.id
		UI.knopf(akt, UI.t("de.edit"), func(): _laden(id), "small")
		UI.knopf(akt, UI.t("de.buildit"), func(): haupt.bauen(id), "small")
		UI.knopf(akt, UI.t("de.delete"), func(): _loeschen(id), "danger")
		zeilen.append(["[b]%s[/b]" % UI.esc(d.name), UI.hull_name(s), "%s t" % UI.fmt(s.displacement), "%d kn" % int(s.speed), UI.armament(s),
			"%d / %d mm" % [int(s.belt), int(s.deck)], "%s %s" % [UI.fmt(s.cost), UI.waehrung], "%s t" % UI.fmt(s.steel), UI.fmt_span(s.build_min), akt])
	UI.tabelle(_liste, [UI.t("col.class"), UI.t("col.type"), UI.t("col.disp"), UI.t("col.speed"), UI.t("col.armament"), UI.t("col.armour"),
		UI.t("col.cost"), UI.t("res.steel"), UI.t("col.buildtime"), ""], zeilen)


func _speichern(ueber: bool) -> void:
	var r = haupt.api("design/save", {"design": design, "name": _name.text, "id": edit_id if ueber else null})
	if r == null:
		return
	edit_id = r.id
	design_name = _name.text
	_ueber.visible = true
	haupt.toast(UI.t("de.saved"), "good")
	haupt.refresh()


func _laden(id) -> void:
	for d in designs:
		if int(d.id) == int(id):
			edit_id = d.id
			design_name = d.name
			var r = haupt.api("design/evaluate", {"design": d.design})
			if r != null:
				_apply(r)
			return


func _loeschen(id) -> void:
	for d in designs:
		if int(d.id) == int(id):
			haupt.frage(UI.t("de.delete.confirm", {"name": d.name}), func():
				haupt.api("design/delete", {"id": id})
				if edit_id != null and int(edit_id) == int(id):
					edit_id = null
					_render_controls()
				haupt.refresh())
			return
