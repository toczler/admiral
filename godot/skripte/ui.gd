class_name UI
extends RefCounted
## Building blocks of the interface (cards, texts, buttons, tables) and formatting like util.js.

const T = preload("res://skripte/sprache.gd")

const BG := Color("0b1620")
const PANEL := Color("16283a")
const PANEL2 := Color("21394f")
const LINE := Color("2f4c68")
const OUTLINE := Color("050a0f")
const TEXT := Color("e8eef4")
const MUTED := Color("97aabd")
const BRASS := Color("e8b850")
const BRASS_DIM := Color("9c7a36")
const GOOD := Color("7fd46a")
const BAD := Color("ef6a55")
const WARN := Color("f2c14e")
const ACCENT := Color("5fb0ea")

static var waehrung := "ℳ"
static var _theme: Theme = null
static var serif: Font = null


static func theme() -> Theme:
	if _theme != null:
		return _theme
	var th := Theme.new()
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Segoe UI", "Noto Sans", "DejaVu Sans", "Arial", "sans-serif"])
	th.default_font = font
	th.default_font_size = 15
	serif = SystemFont.new()
	(serif as SystemFont).font_names = PackedStringArray(["Georgia", "Times New Roman", "Noto Serif", "DejaVu Serif", "serif"])
	(serif as SystemFont).font_weight = 700
	# Flat style: solid colour areas, a dark 2 px outline and a hard drop shadow instead of gradients.
	var panel := _box(PANEL, OUTLINE, 2, 4)
	panel.set_content_margin_all(16)
	panel.shadow_color = Color(0, 0, 0, 0.45)
	panel.shadow_offset = Vector2(0, 4)
	panel.shadow_size = 1
	th.set_stylebox("panel", "PanelContainer", panel)
	for zustand in ["normal", "hover", "pressed", "disabled", "focus", "hover_pressed"]:
		var b: StyleBoxFlat
		match zustand:
			"normal":
				b = _knopf_box(PANEL2, Color("0f1c28"))
			"hover":
				b = _knopf_box(Color("2c4a66"), Color("0f1c28"))
			"pressed", "hover_pressed":
				b = _knopf_box(BRASS, Color("7a5a1c"))
			"disabled":
				b = _knopf_box(Color("17232f"), Color("101922"))
			"focus":
				b = StyleBoxFlat.new()
				b.draw_center = false
		th.set_stylebox(zustand, "Button", b)
	th.set_color("font_color", "Button", TEXT)
	th.set_color("font_hover_color", "Button", Color.WHITE)
	th.set_color("font_disabled_color", "Button", Color("5b6d80"))
	th.set_color("font_pressed_color", "Button", Color("1a1206"))
	th.set_color("font_hover_pressed_color", "Button", Color("1a1206"))
	th.set_color("font_color", "Label", TEXT)
	th.set_color("default_color", "RichTextLabel", TEXT)
	var le := _box(Color("0c1824"), OUTLINE, 2, 3)
	le.set_content_margin_all(7)
	th.set_stylebox("normal", "LineEdit", le)
	var le_f := le.duplicate()
	le_f.border_color = BRASS_DIM
	th.set_stylebox("focus", "LineEdit", le_f)
	for zustand in ["normal", "hover", "pressed", "disabled", "focus"]:
		th.set_stylebox(zustand, "OptionButton", th.get_stylebox("normal" if zustand == "pressed" else zustand, "Button"))
	th.set_color("font_pressed_color", "OptionButton", TEXT)
	var pop := _box(PANEL2, OUTLINE, 2, 3)
	pop.set_content_margin_all(6)
	th.set_stylebox("panel", "PopupMenu", pop)
	var hov := _box(BRASS, OUTLINE, 0, 2)
	th.set_stylebox("hover", "PopupMenu", hov)
	th.set_color("font_hover_color", "PopupMenu", Color("1a1206"))
	var tip := _box(Color("0c1824"), BRASS_DIM, 2, 3)
	tip.set_content_margin_all(8)
	th.set_stylebox("panel", "TooltipPanel", tip)
	th.set_color("font_color", "TooltipLabel", TEXT)
	var pb_bg := _box(Color("08111a"), OUTLINE, 2, 3)
	var pb_fg := _box(GOOD, Color(0, 0, 0, 0), 0, 2)
	th.set_stylebox("background", "ProgressBar", pb_bg)
	th.set_stylebox("fill", "ProgressBar", pb_fg)
	# Sliders: thick track with a brass filling and a square handle
	var sl := _box(Color("08111a"), OUTLINE, 2, 3)
	sl.content_margin_top = 4
	sl.content_margin_bottom = 4
	th.set_stylebox("slider", "HSlider", sl)
	var sl_fill := _box(BRASS_DIM, Color(0, 0, 0, 0), 0, 3)
	sl_fill.content_margin_top = 4
	sl_fill.content_margin_bottom = 4
	th.set_stylebox("grabber_area", "HSlider", sl_fill)
	th.set_stylebox("grabber_area_highlight", "HSlider", sl_fill)
	th.set_icon("grabber", "HSlider", _griff(BRASS))
	th.set_icon("grabber_highlight", "HSlider", _griff(Color("ffd57a")))
	var sb_bg := _box(Color("0a141e"), Color(0, 0, 0, 0), 0, 3)
	th.set_stylebox("scroll", "VScrollBar", sb_bg)
	for zustand in ["grabber", "grabber_highlight", "grabber_pressed"]:
		th.set_stylebox(zustand, "VScrollBar", _box(LINE if zustand == "grabber" else BRASS_DIM, Color(0, 0, 0, 0), 0, 3))
	var cb_off := _haken(false)
	var cb_on := _haken(true)
	th.set_icon("unchecked", "CheckBox", cb_off)
	th.set_icon("checked", "CheckBox", cb_on)
	th.set_icon("unchecked", "CheckButton", cb_off)
	th.set_icon("checked", "CheckButton", cb_on)
	th.set_constant("separation", "VBoxContainer", 8)
	th.set_constant("separation", "HBoxContainer", 8)
	th.set_constant("h_separation", "GridContainer", 14)
	th.set_constant("v_separation", "GridContainer", 6)
	_theme = th
	return th


# ---------------------------------------------------------------------------
# Building blocks
# ---------------------------------------------------------------------------

static func _box(bg: Color, rand: Color, breite: int, radius: int) -> StyleBoxFlat:
	var b := StyleBoxFlat.new()
	b.bg_color = bg
	b.border_color = rand
	b.set_border_width_all(breite)
	b.set_corner_radius_all(radius)
	b.anti_aliasing = false
	return b


## Flat button: dark outline and a thicker, darker lower edge
static func _knopf_box(bg: Color, lippe: Color) -> StyleBoxFlat:
	var b := _box(bg, OUTLINE, 2, 3)
	b.border_width_bottom = 4
	b.border_color = OUTLINE
	b.expand_margin_bottom = 0
	b.content_margin_left = 12
	b.content_margin_right = 12
	b.content_margin_top = 5
	b.content_margin_bottom = 5
	b.shadow_color = lippe
	b.shadow_size = 0
	return b


static func _griff(c: Color) -> ImageTexture:
	var img := Image.create(16, 22, false, Image.FORMAT_RGBA8)
	img.fill(OUTLINE)
	img.fill_rect(Rect2i(2, 2, 12, 16), c)
	img.fill_rect(Rect2i(2, 14, 12, 4), c.darkened(0.35))
	return ImageTexture.create_from_image(img)


static func _haken(an: bool) -> ImageTexture:
	var img := Image.create(20, 20, false, Image.FORMAT_RGBA8)
	img.fill(OUTLINE)
	img.fill_rect(Rect2i(2, 2, 16, 16), BRASS if an else Color("5d7f9e"))
	if not an:
		img.fill_rect(Rect2i(4, 4, 12, 12), Color("0c1824"))
	if an:
		for i in 5:
			img.fill_rect(Rect2i(5 + i, 9 + i, 2, 2), OUTLINE)
		for i in 7:
			img.fill_rect(Rect2i(9 + i, 13 - i, 2, 2), OUTLINE)
	return ImageTexture.create_from_image(img)


static func karte(parent: Node, titel: String = "", breite: float = 0) -> VBoxContainer:
	var p := PanelContainer.new()
	if breite > 0:
		p.custom_minimum_size.x = breite
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(p)
	var v := VBoxContainer.new()
	p.add_child(v)
	if titel != "":
		ueberschrift(v, titel)
	return v


static func ueberschrift(parent: Node, text: String, gross: bool = true) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", BRASS)
	if serif:
		l.add_theme_font_override("font", serif)
	l.add_theme_font_size_override("font_size", 22 if gross else 17)
	l.add_theme_color_override("font_outline_color", OUTLINE)
	l.add_theme_constant_override("outline_size", 4)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(l)
	return l


## Rich text with BBCode; <b> from the language texts becomes [b]
static func text(parent: Node, bb: String, klein: bool = false, farbe = null) -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.custom_minimum_size.x = 60
	if klein:
		r.add_theme_font_size_override("normal_font_size", 13)
		r.add_theme_font_size_override("bold_font_size", 13)
	if farbe != null:
		r.add_theme_color_override("default_color", farbe)
	elif klein:
		r.add_theme_color_override("default_color", MUTED)
	r.text = html(bb)
	parent.add_child(r)
	return r


static func html(s: String) -> String:
	return s.replace("<b>", "[b]").replace("</b>", "[/b]").replace("<br>", "\n").replace("<small>", "").replace("</small>", "")


## Protect a text (e.g. a ship name) against BBCode
static func esc(s) -> String:
	return str(s if s != null else "").replace("[", "[lb]")


static func farbe(s: String, c: Color) -> String:
	return "[color=#%s]%s[/color]" % [c.to_html(false), s]


static func label(parent: Node, t: String, farbe_ = null, groesse: int = 0) -> Label:
	var l := Label.new()
	l.text = t
	if farbe_ != null:
		l.add_theme_color_override("font_color", farbe_)
	if groesse:
		l.add_theme_font_size_override("font_size", maxi(groesse, 11))
	if parent != null:
		parent.add_child(l)
	return l


static func knopf(parent: Node, t: String, cb: Callable, art: String = "", tip: String = "") -> Button:
	var b := Button.new()
	b.text = t
	b.tooltip_text = umbruch(tip)
	b.focus_mode = Control.FOCUS_NONE
	if art == "primary":
		b.add_theme_color_override("font_color", Color("1a1408"))
		b.add_theme_color_override("font_hover_color", Color("1a1408"))
		b.add_theme_stylebox_override("normal", _knopf_box(BRASS, BRASS_DIM))
		b.add_theme_stylebox_override("hover", _knopf_box(Color("ffd57a"), BRASS_DIM))
	elif art == "danger":
		b.add_theme_stylebox_override("normal", _knopf_box(Color("6a2a24"), OUTLINE))
		b.add_theme_stylebox_override("hover", _knopf_box(Color("8a362d"), OUTLINE))
		b.add_theme_color_override("font_color", Color("ffd9d2"))
	elif art == "small":
		b.add_theme_font_size_override("font_size", 13)
	if cb.is_valid():
		b.pressed.connect(cb)
	if parent is VBoxContainer:
		b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	parent.add_child(b)
	return b


static func zeile(parent: Node) -> HBoxContainer:
	var h := HBoxContainer.new()
	parent.add_child(h)
	return h


static func fluss(parent: Node) -> HFlowContainer:
	var h := HFlowContainer.new()
	h.add_theme_constant_override("h_separation", 8)
	h.add_theme_constant_override("v_separation", 6)
	parent.add_child(h)
	return h


## Table: kopf = column headers, zeilen = arrays of texts (BBCode) or controls
static func tabelle(parent: Node, kopf: Array, zeilen: Array) -> GridContainer:
	var g := GridContainer.new()
	g.columns = kopf.size()
	parent.add_child(g)
	for k in kopf:
		var l := Label.new()
		l.text = str(k)
		l.add_theme_color_override("font_color", MUTED)
		l.add_theme_font_size_override("font_size", 12)
		g.add_child(l)
	for z in zeilen:
		for zelle in z:
			if zelle is Control:
				g.add_child(zelle)
			else:
				var r := RichTextLabel.new()
				r.bbcode_enabled = true
				r.fit_content = true
				r.scroll_active = false
				r.autowrap_mode = TextServer.AUTOWRAP_OFF
				r.text = html(str(zelle))
				g.add_child(r)
	return g


static func balken(parent: Node, f: float, breite: float = 120, farbe_ = null) -> ProgressBar:
	var p := ProgressBar.new()
	p.show_percentage = false
	p.min_value = 0
	p.max_value = 1
	p.step = 0.001
	p.value = clampf(f, 0, 1)
	p.custom_minimum_size = Vector2(breite, 8)
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var c: Color = farbe_ if farbe_ != null else (GOOD if f > 0.6 else (WARN if f > 0.3 else BAD))
	var fg := StyleBoxFlat.new()
	fg.bg_color = c
	fg.set_corner_radius_all(3)
	p.add_theme_stylebox_override("fill", fg)
	if parent != null:
		parent.add_child(p)
	return p


static func hp_balken(hp: float, mx: float) -> ProgressBar:
	var b := balken(null, hp / maxf(1, mx), 90)
	b.tooltip_text = "%s / %s" % [fmt(hp), fmt(mx)]
	return b


static func bild(parent: Node, pfad: String, hoehe: float = 0) -> TextureRect:
	var tr := TextureRect.new()
	if ResourceLoader.exists(pfad):
		tr.texture = load(pfad)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	if hoehe > 0:
		tr.custom_minimum_size.y = hoehe
	tr.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(tr)
	return tr


## Icon with a value next to it; the meaning goes into the tooltip
static func wert(parent: Node, sym: String, txt: String, tip: String = "", farbe_ = null, sym_farbe = null) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	h.tooltip_text = umbruch(tip)
	h.mouse_filter = Control.MOUSE_FILTER_PASS
	var std: Color = {"money": BRASS, "prestige": BRASS, "time": Color("e8eef4"), "sailors": ACCENT, "crew": Color("c9d4de")}.get(sym, Color("9fb4c8"))
	h.add_child(Symbol.neu(sym, 16, sym_farbe if sym_farbe != null else std))
	var l := label(h, txt, farbe_ if farbe_ != null else TEXT, 15)
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	if parent != null:
		parent.add_child(h)
	return h


## Godot does not wrap tooltips: break long lines at spaces so a tooltip never gets wider than the window.
static func umbruch(s: String, breite: int = 70) -> String:
	if s.length() <= breite:
		return s
	var out := []
	for zeile in s.split("\n"):
		var akt := ""
		for wort in zeile.split(" "):
			if akt != "" and akt.length() + 1 + wort.length() > breite:
				out.append(akt)
				akt = wort
			else:
				akt = wort if akt == "" else akt + " " + wort
		out.append(akt)
	return "\n".join(out)


## Small "?" that shows a longer explanation as tooltip (instead of paragraphs on the page)
static func hilfe(parent: Node, tip: String) -> Control:
	var c := Symbol.neu("help", 18, Color("9fb4c8"))
	c.mouse_filter = Control.MOUSE_FILTER_STOP
	c.tooltip_text = umbruch(html(tip).replace("[b]", "").replace("[/b]", ""))
	c.mouse_default_cursor_shape = Control.CURSOR_HELP
	if parent != null:
		parent.add_child(c)
	return c


## Heading with a "?" at the end of the line
static func ueberschrift_hilfe(parent: Node, text_: String, tip: String) -> HBoxContainer:
	var h := HBoxContainer.new()
	parent.add_child(h)
	var u := ueberschrift(h, text_)
	u.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if tip != "":
		hilfe(h, tip).size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return h


# ---------------------------------------------------------------------------
# Formats
# ---------------------------------------------------------------------------

static func fmt(n, digits: int = 0) -> String:
	return T.fmt(n, digits)


static func t(k: String, p = null) -> String:
	return T.t(k, p)


static func fmt_dur(sec: float) -> String:
	var s := int(maxf(0, ceil(sec)))
	var d := s / 86400
	var h := (s % 86400) / 3600
	var m := (s % 3600) / 60
	var ss := s % 60
	if d:
		return "%d %s %d:%02d:%02d" % [d, t("fmt.day"), h, m, ss]
	return "%d:%02d:%02d" % [h, m, ss] if h else "%d:%02d" % [m, ss]


static func fmt_span(minutes: float) -> String:
	var m := int(maxf(0, roundf(minutes)))
	if m < 60:
		return "%d min" % m
	var d := m / 1440
	var h := (m % 1440) / 60
	var mm := m % 60
	if d:
		return "%d %s %d h" % [d, t("fmt.day"), h] if h else "%d %s" % [d, t("fmt.day")]
	return "%d h %d min" % [h, mm] if mm else "%d h" % h


static func fmt_clock(ts: float) -> String:
	var d := Time.get_datetime_dict_from_unix_time(int(ts) + _utc_versatz())
	return t("fmt.clock", {"d": "%02d" % d.day, "m": "%02d" % d.month, "h": "%02d" % d.hour, "min": "%02d" % d.minute})


static func _utc_versatz() -> int:
	return int(Time.get_time_zone_from_system().bias) * 60


static func cal_name(c: float) -> String:
	return T.fmt_frei(c / 10.0) + " cm"


static func hull_type(k: String) -> String:
	return t("hull." + k)


static func hull_name(stats: Dictionary) -> String:
	return hull_type(stats.hull) if stats.get("hull") else str(stats.get("hull_name", ""))


static func rank_name(r) -> String:
	return t("rank.%d" % int(r if r != null else 0))


static func armament(s: Dictionary) -> String:
	if s.get("merchant"):
		return t("arm.none")
	var txt := "%d×%d %s" % [int(s.main_turrets), int(s.main_barrels), cal_name(s.main.cal)]
	if s.get("sec_count"):
		txt += ", %d× %s" % [int(s.sec_count), cal_name(s.sec.cal)]
	if s.get("torps"):
		txt += ", %d %s" % [int(s.torps), t("arm.tt")]
	return txt


static func roemisch(n: int) -> String:
	return ["", "I", "II", "III", "IV", "V"][clampi(n, 0, 5)]
