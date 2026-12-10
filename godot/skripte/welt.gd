class_name Welt
extends RefCounted
## Game world: economy, design, shipyard, research, missions, campaign, battle evaluation.
## Port of welt.js. Runs without a scene tree; the interface calls handle(pfad, body) like the HTTP API used to be called.
## The game state S is a JSON-ready dictionary in the same format as in the browser (backup files fit).
## Progress while away is computed afterwards from the clock (tick).

const D = preload("res://skripte/welt_daten.gd")
const T = preload("res://skripte/sprache.gd")

const SAVE_VERSION := 2
const MAX_SORTIE := 12
const UPKEEP_PER_T := 0.0015
const RESERVE_FACTOR := 0.25
const ACTIVATION_MIN := 60
const REFIT_COST := 0.5
const REPAIR_FACTOR := 0.3
const STEEL_PER_LEVEL := 8
const BASE_INCOME := 150
const PRESTIGE_INCOME := 1
const PRIZE_PER_T := 0.8
const VICTORY_PER_T := 0.5
const AMMO_PRICE_PER_KG := 0.02
const MAX_LEVEL := {"steelworks": 10, "shipyard": 5, "docks": 5, "school": 5, "lab": 5}
const SAILORS_PER_LEVEL := 1
const START_SAILORS := 600
const RESCUED := 1.0 / 3.0
const CONTROL_THRESHOLD := 60
const MISSION_VERSION := 6
const WOUND_HOURS := 12
const EASE_FROM := 30
const EASE_TO := 150
const EASE_MIN := 0.69
const EMERGENCY_EVERY := 24 * 3600
const FOG_BONUS := 0.25
const FOG_PRESTIGE := 2
const NIGHT_CHANCE := 0.25
const REARM_MIN := 60
const STUFE_MAX := 5
const STUFE_SIEGE := 3
const LAB_STEP := 0.1
const BATTERY_PRIZE := 2500
const LANDING_PRIZE := 4000
const LANDING_CHANCE := 0.25
const LANDING_CONTROL := 40
const OFFENSIVE_EVERY := 24 * 60
const OFFENSIVE_DEADLINE := 12 * 60
const OFFENSIVE_LOSS := 25
const RETIRE_AGE := 68
const WAR := [1914, 1918]
const TREATY := [1922, 1936]
const TREATY_T := 35000
const TREATY_COST := 1.25
const WAR_INCOME := 1.2
const REPLAY_KEEP := 10
const REPLAY_MAX_BYTES := 8000000   # uncompressed binary size (stored compressed, about a fifth); the browser had 3 M JSON characters
const TIMED := ["bau", "reparatur", "munition", "umbau", "aktivierung"]

var S = null                  # the whole game state
var game_speed := 1.0
var dev_erlaubt := false
var uhr: Callable             # seconds since 1970; empty = system clock
var zufall: Callable          # replacement for Math.random; empty = randf
## Storage for replays and snapshots (key -> value), separate from the game state
var ablage := {}
var ablage_neu := {}            # written since the last save (keys)
var ablage_weg := {}            # removed since the last save
var ablage_quelle: Callable     # loads an entry that is not in memory (file)
var geladen := false
var _fehler = null            # message of the last aborted action (GameError)


# ---------------------------------------------------------------------------
# Helper functions
# ---------------------------------------------------------------------------

func now() -> float:
	return float(uhr.call()) if uhr.is_valid() else Time.get_unix_time_from_system()


func rnd() -> float:
	return float(zufall.call()) if zufall.is_valid() else randf()


func neues_rng(seed = null) -> Rng:
	return Rng.new(seed, rnd)


## Math.round from JavaScript (halves round up)
static func jr(x: float) -> float:
	return floor(x + 0.5)


static func r1(x: float) -> float:
	return jr(x * 10) / 10.0


static func r2(x: float) -> float:
	return jr(x * 100) / 100.0


static func clampf_(v: float, lo: float, hi: float) -> float:
	return maxf(lo, minf(hi, v))


static func num(v, def: float = 0.0) -> float:
	## Number(v) || def
	if v == null:
		return def
	if v is bool:
		return 1.0 if v else 0.0
	if v is int or v is float:
		var f := float(v)
		return def if (is_nan(f) or f == 0.0) else f
	if v is String:
		var s := (v as String).strip_edges()
		if s == "":
			return def
		if s.is_valid_float():
			var f2 := s.to_float()
			return def if f2 == 0.0 else f2
		return def
	return def


static func ist_zahl(v) -> bool:
	return v is int or v is float


static func nn(v, def):
	## v ?? def
	return def if v == null else v


static func stabil_sortieren(arr: Array, vor: Callable) -> Array:
	## stable sort (like Array.sort in JS); vor(a, b) < 0 means a before b
	var a := arr.duplicate()
	for i in range(1, a.size()):
		var x = a[i]
		var j := i - 1
		while j >= 0 and vor.call(a[j], x) > 0:
			a[j + 1] = a[j]
			j -= 1
		a[j + 1] = x
	return a


func gerr(msg: String) -> Dictionary:
	if _fehler == null:
		_fehler = msg
	return {}


func tr_(key: String, params = null) -> String:
	return T.t(key, params)


static func rank_of(xp: float) -> int:
	var idx := 0
	for i in D.RANKS.size():
		if xp >= D.RANKS[i][0]:
			idx = i
	return idx


static func admiral_level(xp: float) -> int:
	var lvl := 0
	for i in D.ADMIRAL_RANKS.size():
		if xp >= D.ADMIRAL_RANKS[i][0]:
			lvl = i
	return lvl


func admiral_skill_ref(l: int) -> Dictionary:
	return {"k": "adm.skill", "p": {"acc": 4 * l, "reload": 3 * l}}


func admiral_skills(level: int) -> Array:
	return [T.render("adm.skill", admiral_skill_ref(level).p)] if level else []


func stufe_of(m) -> int:
	var st = m.get("stufe") if m is Dictionary else null
	return int(clampf_(jr(num(st, 1)), 1, STUFE_MAX))


func lab_factor() -> float:
	return 1.0 - LAB_STEP * (num(S.player.get("lab"), 1) - 1)


func ease_in() -> float:
	return EASE_MIN + (1 - EASE_MIN) * clampf_((S.player.prestige - EASE_FROM) / float(EASE_TO - EASE_FROM), 0, 1)


static func rearm_rounds(cal: float) -> int:
	return 100 if cal >= 280 else (150 if cal >= 200 else (200 if cal >= 120 else 220))


func rearm_seconds(stats: Dictionary, ammo_kg: float) -> float:
	var full: float = rearm_rounds(stats.main.cal) * stats.main_turrets * stats.main_barrels * stats.main.shell_kg
	var frac := clampf_(ammo_kg / full, 0, 1) if full > 0 else 0.0
	return frac * REARM_MIN * 60 * (1 - 0.1 * (S.player.school - 1)) / game_speed


static func crew_for(disp: float) -> float:
	return jr((40 + disp * 0.03) / 10) * 10


func nat() -> Dictionary:
	var n = null
	if S is Dictionary and S.get("player") is Dictionary:
		n = D.NATIONS.get(S.player.get("nation"))
	return n if n != null else D.NATIONS.de


func enemy_nat() -> Dictionary:
	return D.NATIONS[nat().rival]


func theatre() -> Dictionary:
	return D.THEATRES[nat().theatre]


static func combat_mods(n: Dictionary) -> Dictionary:
	return {"armor": num(n.get("armor"), 1), "magazine": num(n.get("magazine"), 1), "acc": num(n.get("acc"), 1),
		"reload": num(n.get("reload"), 1), "torp": num(n.get("torp"), 1), "optics": num(n.get("optics"), 1)}


func region_name(key: String) -> String:
	return nat().regionNames.get(key, D.REGIONS[key].name)


# Era: game years from 1900, one game year = 2 real days
func year_seconds() -> float:
	return D.DAYS_PER_YEAR * 86400 / game_speed


func game_year() -> int:
	var started = now()
	if S is Dictionary and S.get("player") is Dictionary and S.player.get("started") != null:
		started = S.player.started
	return D.YEAR_START + int(floor(maxf(0, now() - started) / year_seconds()))


func next_year_at() -> float:
	var started = nn(S.player.get("started"), now())
	return started + (game_year() - D.YEAR_START + 1) * year_seconds()


func at_war() -> bool:
	return game_year() >= WAR[0] and game_year() <= WAR[1]


func treaty() -> bool:
	return game_year() >= TREATY[0] and game_year() < TREATY[1]


static func allowed_hulls(tech: Dictionary) -> Array:
	var out: Array = D.BASE_HULLS.duplicate()
	var n := int(num(tech.get("schiffstypen"), 0))
	for i in mini(n, D.HULL_UNLOCKS.size()):
		out.append(D.HULL_UNLOCKS[i].hull)
	return out


static func max_caliber(tech: Dictionary) -> int:
	var k := int(num(tech.get("kaliber"), 0))
	if k:
		return D.CALIBER_UNLOCKS[mini(k, D.CALIBER_UNLOCKS.size()) - 1].cal
	return D.BASE_MAX_CAL


# ---------------------------------------------------------------------------
# Design: weights, costs, combat values
# ---------------------------------------------------------------------------

static func gun_stats(cal: float) -> Dictionary:
	var mass := 0.0145 * pow(cal / 10.0, 3)
	return {
		"cal": cal,
		"shell_kg": r1(mass),
		"velocity": 850 if cal <= 152 else (800 if cal <= 305 else 780),
		"range": jr(9000 + cal * 70),
		"reload": r1(6 + 2.2 * pow(cal / 100.0, 2)),
		"pen0": jr(cal * 1.55),
		"damage": r1(0.8 * pow(mass, 0.9)),
		"turn_rate": r1(maxf(4, 25 - cal * 0.045)),
	}


static func pen_belt(g: Dictionary, r: float) -> float:
	return g.pen0 * (1 - 0.6 * minf(1, r / g.range))


static func pen_deck(g: Dictionary, r: float) -> float:
	return g.pen0 * 0.28 * pow(minf(1, r / g.range), 1.5)


static func turret_weight(cal: float, barrels: float) -> float:
	return 0.0042 * (cal * cal) * (1 + 0.65 * (barrels - 1))


static func to_int(d, key: String, def: float = 0) -> float:
	## Number(d?.[key]); finite number -> rounded, otherwise default
	if not (d is Dictionary) or not d.has(key):
		return def
	var v = d[key]
	if v == null:
		return 0.0
	if v is bool:
		return 1.0 if v else 0.0
	if v is int or v is float:
		var f := float(v)
		return def if (is_nan(f) or is_inf(f)) else jr(f)
	if v is String:
		var s := (v as String).strip_edges()
		if s == "":
			return 0.0
		return jr(s.to_float()) if s.is_valid_float() else def
	return def


static func _naechstes(liste: Array, wert: float) -> float:
	var b = liste[0]
	for c in liste:
		if absf(c - wert) < absf(b - wert):
			b = c
	return b


static func normalize_design(d) -> Dictionary:
	if not (d is Dictionary):
		d = {}
	var hull_key: String = d.get("hull") if (d.get("hull") is String and D.HULLS.has(d.get("hull"))) else "dd"
	var h: Dictionary = D.HULLS[hull_key]
	var main_cals := D.CALIBERS.filter(func(c): return c >= h.min_cal and c <= h.max_cal)
	var main_cal := to_int(d, "main_cal", main_cals[0])
	if not main_cals.has(int(main_cal)) or main_cal != floor(main_cal):
		main_cal = _naechstes(main_cals, main_cal)
	var sec_cals := D.CALIBERS.filter(func(c): return c <= h.sec_cal)
	var sec_cal := to_int(d, "sec_cal", sec_cals[sec_cals.size() - 1] if sec_cals.size() else 0)
	if sec_cals.size() and not sec_cals.has(int(sec_cal)):
		sec_cal = _naechstes(sec_cals, sec_cal)
	return {
		"hull": hull_key,
		"displacement": clampf_(to_int(d, "displacement", h.min_t), h.min_t, h.max_t),
		"speed": clampf_(to_int(d, "speed", h.speed[0]), h.speed[0], h.speed[1]),
		"main_cal": main_cal,
		"main_turrets": clampf_(to_int(d, "main_turrets", h.turrets[0]), h.turrets[0], h.turrets[1]),
		"main_barrels": clampf_(to_int(d, "main_barrels", 1), h.barrels[0], h.barrels[1]),
		"sec_cal": sec_cal if sec_cals.size() else 0,
		"sec_count": clampf_(to_int(d, "sec_count", 0), h.sec[0], h.sec[1]) if sec_cals.size() else 0,
		"torps": clampf_(to_int(d, "torps", 0), h.torps[0], h.torps[1]),
		"belt": clampf_(to_int(d, "belt", 0), 0, h.belt_max),
		"deck": clampf_(to_int(d, "deck", 0), 0, h.deck_max),
	}


func evaluate_design(raw, tech: Dictionary = {}) -> Array:
	var d := normalize_design(raw)
	var h: Dictionary = D.HULLS[d.hull]
	var disp: float = d.displacement
	var length: float = h.length * pow(disp / h.max_t, 1.0 / 3.0)
	var beam: float = length / h.lb
	var belt_height := 2 + length / 45
	var shp: float = 0.0055 * pow(disp, 2.0 / 3.0) * pow(d.speed, 3) * pow(7.5 / h.lb, 0.5)
	var belt_per_mm := 2 * 0.6 * length * belt_height / 1000 * 7.85
	var deck_per_mm := 0.6 * length * beam * 0.85 / 1000 * 7.85
	var engine_mul := 1 - 0.06 * num(tech.get("maschinenbau"), 0)
	var hull_mul := 1 - 0.03 * num(tech.get("rumpfbau"), 0)

	var w := {
		"Rumpf": disp * h.struct * hull_mul,
		"Maschine": shp * 0.024 * pow(disp / 20000, 0.1) * engine_mul,
		"Hauptartillerie": d.main_turrets * turret_weight(d.main_cal, d.main_barrels),
		"Mittelartillerie": d.sec_count * 0.003 * (d.sec_cal * d.sec_cal),
		"Torpedos": d.torps * 6,
		"Gürtelpanzer": belt_per_mm * d.belt,
		"Deckpanzer": deck_per_mm * d.deck,
		"Turmpanzer": d.main_turrets * d.main_cal * maxf(d.belt, 25) / 1000 * 4,
		"Ausrüstung & Brennstoff": disp * 0.12,
	}
	var total := 0.0
	for k in w:
		total += w[k]
	var free := disp - total
	var cost: float = w["Rumpf"] + w["Maschine"] * 3 + w["Hauptartillerie"] * 4 + w["Mittelartillerie"] * 3 \
		+ w["Torpedos"] * 5 + (w["Gürtelpanzer"] + w["Deckpanzer"] + w["Turmpanzer"]) * 2 + w["Ausrüstung & Brennstoff"]
	var main := gun_stats(d.main_cal)
	var sec = gun_stats(d.sec_cal) if d.sec_count else null
	var guns: float = d.main_turrets * d.main_barrels
	var errors := []
	if free < 0:
		errors.append(tr_("err.overweight", {"n": jr(-free)}))
	if not allowed_hulls(tech).has(d.hull):
		errors.append(tr_("err.hull.locked", {"type": tr_("hull." + d.hull)}))
	if d.main_cal > max_caliber(tech):
		errors.append(tr_("err.cal.locked", {"cal": T.fmt_frei(d.main_cal / 10.0)}))
	var turrets := []
	for x in D.TURRET_LAYOUTS[int(d.main_turrets)]:
		turrets.append({"pos": x[0], "arc": x[1], "superfiring": x[2]})
	var weights := {}
	for k in w:
		weights[k] = jr(w[k])
	var stats := {
		"hull": d.hull, "hull_name": h.name, "displacement": disp,
		"length": r1(length), "beam": r1(beam), "speed": d.speed, "shp": jr(shp),
		"hp": jr(disp * 0.1 + 60), "belt": d.belt, "deck": d.deck,
		"main": main, "main_turrets": d.main_turrets, "main_barrels": d.main_barrels, "main_guns": guns,
		"turrets": turrets,
		"sec": sec, "sec_count": d.sec_count, "torps": d.torps,
		"broadside_kg": jr(guns * main.shell_kg),
		"pen_10km": [jr(pen_belt(main, 10000)), jr(pen_deck(main, 10000))],
		"pen_20km": [jr(pen_belt(main, 20000)), jr(pen_deck(main, 20000))],
		"turn_rate": r2(2.6 * sqrt(150 / length)),
		"weights": weights,
		"weight_total": jr(total), "free": jr(free),
		"belt_per_mm": r2(belt_per_mm), "deck_per_mm": r2(deck_per_mm),
		"cost": jr(cost * (TREATY_COST if (disp > TREATY_T and treaty()) else 1.0) / 10) * 10,
		"steel": jr(disp * 0.4), "crew": crew_for(disp),
		"build_min": r1((30 + disp / 25) * nat().build / game_speed),
		"valid": errors.is_empty(),
	}
	return [d, stats, errors]


## sensible design for enemies, the starting fleet and the design suggestion
func auto_design(hull_key: String, rng: Rng, disp = null, tech: Dictionary = {}) -> Array:
	var h: Dictionary = D.HULLS[hull_key]
	if disp == null:
		disp = rng.uniform(h.min_t, h.min_t + (h.max_t - h.min_t) * 0.75)
	disp = jr(clampf_(disp, h.min_t, h.max_t) / 100) * 100
	var smin: float = h.speed[0]
	var smax: float = h.speed[1]
	var speed := jr(smin + (smax - smin) * rng.uniform(0.4, 0.8))
	var turrets: int
	var barrels: int
	if hull_key == "dd":
		turrets = rng.randint(2, 4)
		barrels = 2 if (disp > 1800 and rng.random() < 0.5) else 1
	else:
		turrets = rng.randint(maxi(h.turrets[0], 2), mini(h.turrets[1], 4 if hull_key in ["bb", "bc"] else 5))
		barrels = rng.randint(maxi(1, h.barrels[1] - 1), h.barrels[1])
	var gun_budget: float = disp * (0.16 if hull_key == "dd" else 0.18)
	var all_cals := D.CALIBERS.filter(func(c): return c >= h.min_cal and c <= h.max_cal)
	var mc := max_caliber(tech)
	var ok_cals := all_cals.filter(func(c): return c <= mc)
	var cals: Array = ok_cals if ok_cals.size() else all_cals.slice(0, 1)
	var cal
	while true:
		var tt := turrets
		var bb := barrels
		var fitting := cals.filter(func(c): return tt * turret_weight(c, bb) <= gun_budget)
		if fitting.size() or turrets <= h.turrets[0]:
			cal = fitting[fitting.size() - 1] if fitting.size() else cals[0]
			break
		turrets -= 1
	var torps
	if hull_key in ["dd", "cl"]:
		torps = floor(h.torps[1] / 2.0)
	else:
		torps = rng.choice([0, floor(h.torps[1] / 2.0)])
	var e := evaluate_design({
		"hull": hull_key, "displacement": disp, "speed": speed, "main_cal": cal, "main_turrets": turrets, "main_barrels": barrels,
		"sec_cal": h.sec_cal, "sec_count": floor(floor(h.sec[1] / 2.0) / 2.0) * 2,
		"torps": torps, "belt": 0, "deck": 0,
	}, tech)
	var d: Dictionary = e[0]
	var s: Dictionary = e[1]
	while s.free < 0 and d.speed > smin:
		d.speed -= 1
		e = evaluate_design(d, tech); d = e[0]; s = e[1]
	while s.free < 0 and d.sec_count > 0:
		d.sec_count -= 2
		e = evaluate_design(d, tech); d = e[0]; s = e[1]
	while s.free < 0 and d.main_turrets > h.turrets[0]:
		d.main_turrets -= 1
		e = evaluate_design(d, tech); d = e[0]; s = e[1]
	var budget := maxf(0, s.free * 0.9)
	d.belt = floor(minf(h.belt_max, budget * 0.6 / s.belt_per_mm) / 5) * 5
	d.deck = floor(minf(h.deck_max, budget * 0.4 / s.deck_per_mm) / 5) * 5
	e = evaluate_design(d, tech); d = e[0]; s = e[1]
	while s.free < 0 and (d.belt > 0 or d.deck > 0):
		d.belt = maxf(0, d.belt - 5)
		d.deck = maxf(0, d.deck - (5 if d.deck > d.belt * 0.3 else 0))
		e = evaluate_design(d, tech); d = e[0]; s = e[1]
	while s.free < 0 and d.speed > smin:
		d.speed -= 1
		e = evaluate_design(d, tech); d = e[0]; s = e[1]
	return [d, s]


func merchant(name: String, rng: Rng) -> Dictionary:
	var disp: float = rng.choice([4000, 5000, 6000, 8000])
	var length := r1(70 + disp * 0.012)
	return {
		"name": name, "design": null, "rank": 0, "merchant": true,
		"stats": {
			"hull": "mc", "hull_name": "Frachter", "merchant": true, "displacement": disp, "length": length, "beam": r1(length / 7),
			"speed": rng.choice([12, 13, 14]), "shp": 3000, "hp": jr(disp * 0.08 + 60), "belt": 0, "deck": 0,
			"main": gun_stats(76), "main_turrets": 0, "main_barrels": 0, "main_guns": 0, "turrets": [], "sec": null, "sec_count": 0,
			"torps": 0, "turn_rate": 1.5, "cost": 0, "steel": 0, "build_min": 0,
		},
	}


## Troop transports of a landing operation
func transport(name: String, rng: Rng) -> Dictionary:
	var m := merchant(name, rng)
	var disp: float = rng.choice([6000, 8000, 10000])
	var length := r1(80 + disp * 0.011)
	m.stats.merge({"hull": "tr", "hull_name": "Truppentransporter", "displacement": disp, "length": length, "beam": r1(length / 7.5),
		"speed": rng.choice([13, 14, 15, 16]), "hp": jr(disp * 0.12 + 80)}, true)
	return m


static func battery_stats(cal: float) -> Dictionary:
	var main := gun_stats(cal)
	return {
		"hull": "kb", "hull_name": "Küstenbatterie", "displacement": 5000, "length": 80, "beam": 50, "speed": 0, "shp": 0,
		"hp": 500 + cal, "belt": jr(cal * 0.9), "deck": jr(cal * 0.4),
		"main": main, "main_turrets": 2, "main_barrels": 2, "main_guns": 4,
		"turrets": [{"pos": 0.3, "arc": "fore", "superfiring": false}, {"pos": 0.7, "arc": "fore", "superfiring": false}],
		"sec": null, "sec_count": 0, "torps": 0, "broadside_kg": jr(4 * main.shell_kg), "turn_rate": 0,
		"weights": {}, "cost": 0, "steel": 0, "crew": 0, "build_min": 0, "fixed": true,
	}


static func name_class(hull: String) -> String:
	if hull == "bb" or hull == "bc":
		return "capital"
	if hull == "ca" or hull == "cl":
		return "cruiser"
	return "light"


## pick a free name matching the type (random with rng, otherwise in order)
static func pick_name(names: Dictionary, hull: String, used: Dictionary, rng: Rng = null) -> String:
	var list: Array = names[name_class(hull)]
	var free := list.filter(func(n): return not used.has(n))
	var name = null
	if free.size():
		name = rng.choice(free) if rng != null else free[0]
	var i := 2
	while name == null:
		for x in list:
			var kand := "%s %d" % [x, i]
			if not used.has(kand):
				name = kand
				break
		i += 1
	used[name] = true
	return name


# ---------------------------------------------------------------------------
# Game state
# ---------------------------------------------------------------------------

func empty_state() -> Dictionary:
	return {
		"app": "admiralitaet", "version": SAVE_VERSION,
		"player": null, "designs": [], "ships": [], "missions": [], "battles": [], "events": [], "regions": {},
		"seq": {"design": 0, "ship": 0, "mission": 0, "battle": 0, "event": 0, "admiral": 0}, "admirals": [],
	}


func next_id(kind: String) -> int:
	S.seq[kind] = int(num(S.seq.get(kind), 0)) + 1
	return S.seq[kind]


## Message as a key with values (translated only when shown)
func add_event(k: String, p = null) -> void:
	var e := {"id": next_id("event"), "t": now(), "k": k}
	if p != null:
		e.p = p
	S.events.append(e)
	if S.events.size() > 300:
		S.events = S.events.slice(S.events.size() - 300)


func entry_view(e: Dictionary) -> Dictionary:
	var v := e.duplicate()
	v.text = T.render(e.k, e.get("p")) if e.get("k") else e.get("text")
	return v


func pick_(arr: Array):
	return arr[int(floor(rnd() * arr.size()))]


func new_admiral() -> Dictionary:
	var used := {}
	for a in S.admirals:
		used[a.name] = true
	var name = null
	for n in nat().admirals:
		if not used.has(n):
			name = n
			break
	if name == null:
		name = "Admiral %d" % (S.admirals.size() + 1)
	var a := {"id": next_id("admiral"), "name": name, "xp": 0, "battles": 0, "wins": 0, "wounded_until": null}
	write_biography(a)
	S.admirals.append(a)
	return a


func write_biography(a: Dictionary) -> void:
	var n := nat()
	var year := game_year()
	var born := year - (44 + int(floor(rnd() * 9)))
	var squadron = pick_(["I.", "II.", "III.", "IV."])
	a.born = born
	a.birthplace = pick_(D.BIRTHPLACES.get(n.id, D.BIRTHPLACES.de))
	a.trait = pick_(D.TRAITS)
	var tb = pick_(n.names.light)
	var cr = pick_(n.names.cruiser)
	a.bio = [
		{"year": born, "k": "bio.born", "p": {"place": a.birthplace}},
		{"year": born + 15, "k": "bio.cadet", "p": {"school": D.NAVAL_SCHOOL.get(n.id, D.NAVAL_SCHOOL.de)}},
		{"year": born + 27, "k": "bio.tb", "p": {"name": tb}},
		{"year": born + 35, "k": "bio.cruiser", "p": {"name": cr}},
		{"year": born + 41, "k": "bio.staff", "p": {"sq": squadron}},
		{"year": year, "k": "bio.commodore"},
	]
	if not a.has("log") or a.log == null:
		a.log = []


func admiral_busy(id) -> bool:
	for b in S.battles:
		if not b.get("finished") and b.get("admiral_id") != null and int(b.admiral_id) == int(id):
			return true
	return false


func retire_admirals() -> void:
	for a in S.admirals:
		if not a.get("born") or game_year() - a.born < RETIRE_AGE or admiral_busy(a.id):
			continue
		var old := {"name": a.name, "rank": D.ADMIRAL_RANKS[admiral_level(a.xp)][1], "battles": a.battles, "wins": a.wins}
		var used := {}
		for x in S.admirals:
			used[x.name] = true
		var name = null
		for n in nat().admirals:
			if not used.has(n):
				name = n
				break
		a.name = name if name != null else "%s d. J." % a.name
		a.xp = jr(a.xp / 2.0)
		a.merge({"battles": 0, "wins": 0, "wounded_until": null, "log": []}, true)
		write_biography(a)
		var new_rank := {"x": D.ADMIRAL_RANKS[admiral_level(a.xp)][1]}
		a.bio[a.bio.size() - 1] = {"year": game_year(), "k": "bio.succeeds", "p": {"rank": {"x": old.rank}, "name": old.name, "newrank": new_rank}}
		admiral_note(a, "log.takeover", {"name": old.name, "battles": old.battles, "wins": old.wins})
		add_event("ev.retire", {"rank": {"x": old.rank}, "name": old.name, "age": RETIRE_AGE, "next": a.name, "newrank": new_rank})


func admiral_note(a: Dictionary, k: String, p = null) -> void:
	if a.get("log") == null:
		a.log = []
	var e := {"year": game_year(), "t": now(), "k": k}
	if p != null:
		e.p = p
	a.log.append(e)
	if a.log.size() > 60:
		a.log = a.log.slice(a.log.size() - 60)


func appoint_admirals() -> void:
	var target := 0
	for p in D.ADMIRAL_AT_PRESTIGE:
		if S.player.prestige >= p:
			target += 1
	while S.admirals.size() < target:
		var a := new_admiral()
		add_event("ev.appointed", {"name": a.name})


func admiral_view(a: Dictionary) -> Dictionary:
	var level := admiral_level(a.xp)
	var bio := []
	for e in a.get("bio", []):
		bio.append(entry_view(e))
	var log := []
	var l: Array = a.get("log", []) if a.get("log") != null else []
	for i in range(l.size() - 1, -1, -1):
		log.append(entry_view(l[i]))
	return {
		"id": a.id, "name": a.name, "xp": jr(a.xp), "level": level, "rank": T.tx(D.ADMIRAL_RANKS[level][1]), "short": T.tx(D.ADMIRAL_RANKS[level][2]),
		"level_xp": D.ADMIRAL_RANKS[level][0], "next_xp": D.ADMIRAL_RANKS[level + 1][0] if level + 1 < D.ADMIRAL_RANKS.size() else null,
		"battles": a.battles, "wins": a.wins, "sunk_t": num(a.get("sunk_t"), 0), "wounded_until": a.get("wounded_until"), "busy": admiral_busy(a.id),
		"available": not a.get("wounded_until") and not admiral_busy(a.id), "skills": admiral_skills(level),
		"born": a.get("born"), "age": (game_year() - a.born) if a.get("born") else null, "birthplace": a.get("birthplace"), "trait": T.tx(a.get("trait")),
		"bio": bio, "log": log,
	}


## requested admiral, otherwise the most experienced available one (or none)
func pick_admiral(id):
	if id != null and num(id, 0) != 0:
		var a = null
		for x in S.admirals:
			if int(x.id) == int(num(id)):
				a = x
				break
		if a == null:
			gerr(tr_("err.admiral"))
			return null
		if a.get("wounded_until"):
			gerr(tr_("err.admiral.wounded", {"name": a.name}))
			return null
		return a
	var frei: Array = S.admirals.filter(func(x): return not x.get("wounded_until"))
	frei = stabil_sortieren(frei, func(x, y): return y.xp - x.xp)
	return frei[0] if frei.size() else null


func free_ship_name(hull: String) -> String:
	var used := {}
	for s in S.ships:
		used[s.name] = true
	return pick_name(nat().names, hull, used)


func new_game(nation = "de") -> void:
	S = empty_state()
	var t := now()
	S.player = {
		"nation": nation if (nation is String and D.NATIONS.has(nation)) else "de", "started": t, "era_seen": D.YEAR_START,
		"money": 60000, "steel": 12000, "sailors": START_SAILORS, "last_tick": t, "steelworks": 1, "shipyard": 1, "docks": 1, "school": 1, "lab": 1,
		"stufe": 1, "stufe_max": 1, "stufe_siege": 0,
		"prestige": 0, "wins": 0, "losses": 0, "tech": {}, "research": null, "construction": null, "next_offensive": null, "yard_v2": true,
	}
	for k in D.REGIONS:
		S.regions[k] = D.REGIONS[k].start
	var rng := neues_rng(7)
	var classes: Array = nat().starters
	var starters := [["dd", 1400, classes[0]], ["cl", 5500, classes[1]]]
	for st in starters:
		var e := auto_design(st[0], rng, st[1])
		S.designs.append({"id": next_id("design"), "name": st[2], "design": e[0], "stats": e[1], "created": t})
	for st in [starters[0], starters[0], starters[1]]:
		var e := auto_design(st[0], rng, st[1])
		add_ship({"name": free_ship_name(st[0]), "design_name": st[2], "design": e[0], "stats": e[1], "status": "bereit", "hp": e[1].hp})
	var adm := new_admiral()
	add_event("ev.start", {"navy": {"x": nat().navy}, "name": adm.name, "enemy": {"x": nat().enemyName}})
	add_event("ev.start.research")
	generate_missions()


func add_ship(fields: Dictionary) -> Dictionary:
	var ship := {"id": next_id("ship"), "ready_at": null, "build_total": null, "created": now(), "xp": 0, "battles": 0, "kills": 0,
		"crew": crew_for(fields.stats.displacement)}
	ship.merge(fields, true)
	S.ships.append(ship)
	return ship


func ship_by_id(id):
	var n := int(num(id, 0))
	for s in S.ships:
		if int(s.id) == n:
			return s
	return null


func remove_ship(id) -> void:
	var n := int(num(id, 0))
	S.ships = S.ships.filter(func(s): return int(s.id) != n)


func get_tech() -> Dictionary:
	var out := {}
	var t = S.player.get("tech")
	for k in D.TECHS:
		out[k] = num(t.get(k) if t is Dictionary else null, 0)
	return out


## adapt older save games to new rules
func migrate() -> void:
	if S.get("seq") == null:
		S.seq = {"design": 0, "ship": 0, "mission": 0, "battle": 0, "event": 0}
	for k in D.REGIONS:
		if not S.regions.has(k) or S.regions[k] == null:
			S.regions[k] = D.REGIONS[k].start
	if S.player.get("offensive_every") != OFFENSIVE_EVERY:
		S.player.next_offensive = null
		S.player.offensive_every = OFFENSIVE_EVERY
	for m in S.missions:
		if num(m.data.get("v"), 1) < MISSION_VERSION:
			generate_missions()
			break
	if S.player.get("nation") == null:
		S.player.nation = "de"
	if not S.player.has("started") or S.player.started == null:
		var tmin := now()
		for e in S.events:
			tmin = minf(tmin, e.t)
		S.player.started = tmin
		S.player.era_seen = game_year()
	for a in S.get("admirals", []) if S.get("admirals") != null else []:
		if not a.get("bio"):
			write_biography(a)
	if S.seq.get("admiral") == null:
		S.seq.admiral = 0
	if S.get("admirals") == null:
		S.admirals = []
		appoint_admirals()
	if not S.player.has("sailors") or S.player.sailors == null:
		S.player.sailors = START_SAILORS
		S.player.school = 1
		for s in S.ships:
			if s.get("crew") == null:
				s.crew = crew_for(s.stats.displacement)
	if S.player.get("lab") == null:
		S.player.lab = 1
	if S.player.get("stufe") == null:
		S.player.stufe = 1
	if S.player.get("stufe_max") == null:
		S.player.stufe_max = 1
	if S.player.get("stufe_siege") == null:
		S.player.stufe_siege = 0
	if not S.player.get("yard_v2"):
		S.player.shipyard = maxf(1, S.player.shipyard - 1)
		if S.player.get("construction") is Dictionary and S.player.construction.kind == "shipyard":
			S.player.construction.level -= 1
		S.player.yard_v2 = true


# ---------------------------------------------------------------------------
# Economy
# ---------------------------------------------------------------------------

func region_income() -> float:
	var s := 0.0
	for k in D.REGIONS:
		if num(S.regions.get(k), 0) >= CONTROL_THRESHOLD:
			s += D.REGIONS[k].income
	return s


func upkeep_per_min() -> float:
	var s := 0.0
	for x in S.ships:
		if x.status != "bau":
			s += x.stats.displacement * UPKEEP_PER_T * (RESERVE_FACTOR if x.status == "reserve" else 1.0)
	return s


func base_income() -> float:
	return (BASE_INCOME + PRESTIGE_INCOME * S.player.prestige) * (WAR_INCOME if at_war() else 1.0) * num(nat().get("income"), 1)


func income_per_min() -> float:
	return (base_income() + region_income() - upkeep_per_min()) * game_speed


func steel_per_min() -> float:
	return STEEL_PER_LEVEL * S.player.steelworks * game_speed


func sailors_per_min() -> float:
	return SAILORS_PER_LEVEL * S.player.school * game_speed


static func round100(x: float) -> float:
	return jr(x / 100) * 100


func upgrade_cost(kind: String, level: float):
	var c: Dictionary
	match kind:
		"steelworks": c = {"money": 15000 * pow(level, 1.5), "steel": 1500 * pow(level, 1.4), "minutes": 60 * pow(level, 1.7)}
		"shipyard": c = {"money": 40000 * pow(level + 1, 1.6), "steel": 6000 * pow(level + 1, 1.5), "minutes": 360 * pow(level + 1, 1.7)}
		"docks": c = {"money": 30000 * pow(level, 1.6), "steel": 4000 * pow(level, 1.5), "minutes": 240 * pow(level, 1.7)}
		"school": c = {"money": 20000 * pow(level, 1.6), "steel": 1000 * pow(level, 1.4), "minutes": 180 * pow(level, 1.7)}
		"lab": c = {"money": 30000 * pow(level, 1.6), "steel": 1500 * pow(level, 1.4), "minutes": 240 * pow(level, 1.7)}
		_:
			gerr(tr_("err.building"))
			return null
	return {"money": round100(c.money), "steel": round100(c.steel), "minutes": r1(c.minutes / game_speed)}


func research_cost(key: String, level: int) -> Dictionary:
	var levels = D.TECHS[key].get("levels")
	var u = levels[level - 1] if (levels != null and level - 1 < levels.size() and level >= 1) else null
	var f := lab_factor()
	if u != null:
		return {"money": u.money, "minutes": r1(u.minutes * f / game_speed), "prestige": u.prestige, "label": T.tx(u.label), "year": u.get("year", D.YEAR_START)}
	return {"money": round100(15000 * pow(level, 1.8)), "minutes": r1(90 * level * level * f / game_speed), "prestige": 0, "label": tr_("fo.level", {"n": level})}


## Advance economy, build orders, research and campaign up to now (also for offline time)
func tick() -> void:
	var t := now()
	var p: Dictionary = S.player
	var dt := maxf(0, t - p.last_tick)
	p.money += income_per_min() * dt / 60
	p.steel += steel_per_min() * dt / 60
	p.sailors += sailors_per_min() * dt / 60
	p.last_tick = t
	for s in S.ships:
		if s.status in TIMED and s.get("ready_at") != null and s.ready_at <= t:
			match s.status:
				"bau": add_event("ev.launched", {"type": {"k": "hull." + s.stats.hull}, "name": s.name})
				"reparatur": add_event("ev.repaired", {"name": s.name})
				"umbau": add_event("ev.refitted", {"name": s.name, "design": s.design_name})
				"aktivierung": add_event("ev.reactivated", {"name": s.name})
			s.merge({"status": "bereit", "ready_at": null, "hp": s.stats.hp}, true)
	if p.get("research") is Dictionary and p.research.until <= t:
		var tech := get_tech()
		tech[p.research.key] = p.research.level
		p.tech = tech
		var levels = D.TECHS[p.research.key].get("levels")
		var lv := int(p.research.level)
		if levels != null and lv - 1 < levels.size():
			add_event("ev.research.unlock", {"label": {"x": levels[lv - 1].label}})
		else:
			add_event("ev.research.done", {"tech": {"x": D.TECHS[p.research.key].name}, "level": p.research.level})
		p.research = null
	var c = p.get("construction")
	if c is Dictionary and c.until <= t:
		p[c.kind] = c.level
		add_event("ev.upgrade.done", {"building": {"k": "bld." + c.kind}, "level": c.level})
		p.construction = null
	emergency_fleet(t)
	var year := game_year()
	var seen := int(nn(p.get("era_seen"), D.YEAR_START))
	if year > seen:
		for y in range(seen + 1, year + 1):
			for e in D.ERA_EVENTS:
				if e.year == y:
					add_event("ev.era", {"year": y, "text": {"x": e.text}})
		add_event("ev.year", {"year": year})
		p.era_seen = year
	retire_admirals()
	for a in S.admirals:
		if a.get("wounded_until") and a.wounded_until <= t:
			a.wounded_until = null
			add_event("ev.healed", {"rank": {"x": D.ADMIRAL_RANKS[admiral_level(a.xp)][1]}, "name": a.name})
			admiral_note(a, "log.healed")
	appoint_admirals()
	for b in S.battles.duplicate():
		if not b.get("finished") and b.started < t - 24 * 3600:
			abort_battle(b.id)
	campaign_tick(t)


## Emergency programme: without an available ship, two destroyers at most once a day
func emergency_fleet(t: float) -> void:
	var p: Dictionary = S.player
	for s in S.ships:
		if s.status in ["bereit", "bau", "reparatur", "munition", "umbau", "aktivierung", "gefecht", "reserve"]:
			return
	if p.get("emergency_at") and t - p.emergency_at < EMERGENCY_EVERY / game_speed:
		return
	p.emergency_at = t
	var rng := neues_rng()
	for i in 2:
		var e := auto_design("dd", rng, 1400, get_tech())
		add_ship({"name": free_ship_name("dd"), "design_name": tr_("ev.emergency.class"), "design": e[0], "stats": e[1], "status": "bereit", "hp": e[1].hp})
	add_event("ev.emergency")


# ---------------------------------------------------------------------------
# Missions & campaign
# ---------------------------------------------------------------------------

func fleet_tonnage() -> float:
	var tons := []
	for s in S.ships:
		if not (s.status in ["bau", "reserve"]):
			tons.append(float(s.stats.displacement))
	tons.sort()
	tons.reverse()
	var sum_ := 0.0
	for i in mini(MAX_SORTIE, tons.size()):
		sum_ += tons[i]
	return sum_


func ctrl(k) -> float:
	return num(S.regions.get(k), 0)


func frontier_regions() -> Array:
	var out := []
	for k in D.REGIONS:
		var r: Dictionary = D.REGIONS[k]
		if r.get("home") == "player" or ctrl(k) >= 100:
			continue
		var ok := ctrl(k) >= 50
		if not ok:
			for n in r.nb:
				if ctrl(n) >= 50:
					ok = true
					break
		if ok:
			out.append(k)
	if out.size():
		return out
	return D.REGIONS.keys().filter(func(k): return D.REGIONS[k].get("home") != "player")


func make_mission(key: String, rng: Rng, defense: bool = false, convoy = null) -> Dictionary:
	var strength := maxf(3000, fleet_tonnage())
	var tech := get_tech()
	var xps := []
	for s in S.ships:
		if s.status != "bau":
			xps.append(num(s.get("xp"), 0))
	var own_rank := 0.0
	if xps.size():
		var sr := 0.0
		for x in xps:
			sr += rank_of(x)
		own_rank = jr(sr / xps.size())
	var region: Dictionary = D.REGIONS[key]
	var enemy_home: bool = region.get("home") == "enemy"
	var danger := 100 - ctrl(key)
	var kind: String
	var factor: float
	if defense:
		kind = "medium"
		factor = 0.8
	elif convoy != null:
		kind = "easy" if danger < 45 else "medium"
		factor = (0.35 + danger / 100 * 0.6) * (0.8 if convoy == "landing" else 1.0)
	else:
		kind = "easy" if danger < 45 else ("medium" if danger < 70 else "hard")
		factor = 0.4 + danger / 100 * 0.9 + (0.25 if enemy_home else 0.0)
	var stufe := int(clampf_(num(S.player.get("stufe"), 1), 1, num(S.player.get("stufe_max"), 1)))
	var budget: float = strength * factor * D.STUFEN[stufe].feind * ease_in() * rng.uniform(0.85, 1.15)
	var tpl: Dictionary = D.MISSION_TYPES[kind]
	var enemies := []
	var total := 0.0
	var offset: int = {"easy": -1, "medium": 0, "hard": 0}[kind] + (1 if enemy_home else 0)
	var enemy_tech := {}
	for k in D.TECHS:
		enemy_tech[k] = clampf_(tech[k] + offset, 0, D.TECHS[k].max)
	enemy_tech.schiffstypen = clampf_(tech.schiffstypen + (1 if ((kind == "hard" and S.player.prestige >= EASE_FROM) or stufe >= 4) else 0), 0, D.TECHS.schiffstypen.max)
	var mc := max_caliber(enemy_tech)
	var enemy_hulls := allowed_hulls(enemy_tech).filter(func(k): return D.HULLS[k].min_cal <= mc)
	var crew_lo: float = own_rank + {"easy": -1, "medium": 0, "hard": 0}[kind] + (1 if enemy_home else 0) + floor((stufe - 1) / 2.0)
	var used_names := {}
	var pool_wanted: Array
	if defense or convoy == "landing":
		pool_wanted = ["bc", "ca", "cl", "dd"]
	elif convoy != null:
		pool_wanted = ["ca", "cl", "dd"]
	else:
		pool_wanted = tpl.pool
	var pool_all := pool_wanted.filter(func(k): return enemy_hulls.has(k))
	if pool_all.is_empty():
		pool_all = ["dd", "cl"]
	var max_enemies := mini(MAX_SORTIE, int({"easy": 6, "medium": 8}.get(kind, MAX_SORTIE)) + stufe - 1)
	while total < budget * 0.9 and enemies.size() < max_enemies:
		var remaining := budget - total
		var pool := pool_all.filter(func(k): return D.HULLS[k].min_t <= remaining)
		if pool.is_empty():
			break
		var hull: String = rng.choice(pool)
		var h: Dictionary = D.HULLS[hull]
		var e := auto_design(hull, rng, rng.uniform(h.min_t, minf(h.max_t, remaining)), enemy_tech)
		var bonus := 1 if (kind == "hard" and rng.random() < 0.3) else 0
		enemies.append({"name": pick_name(enemy_nat().names, hull, used_names, rng), "design": e[0], "stats": e[1], "rank": clampf_(crew_lo + bonus, 0, D.RANKS.size() - 1)})
		total += e[1].displacement
	if enemies.is_empty():
		var e := auto_design("dd", rng, 900, enemy_tech)
		enemies.append({"name": pick_name(enemy_nat().names, "dd", used_names, rng), "design": e[0], "stats": e[1], "rank": clampf_(crew_lo, 0, D.RANKS.size() - 1)})
		total = e[1].displacement
	var weather = rng.choices(D.WEATHER, theatre().weather)
	var merchants := []
	if convoy == "escort":
		for n in rng.sample(nat().merchants, rng.randint(4, 6)):
			merchants.append(merchant(n, rng))
	elif convoy == "landing":
		for n in rng.sample(nat().merchants, rng.randint(4, 5)):
			merchants.append(transport(n, rng))
	elif convoy == "raid":
		var ships := []
		for n in rng.sample(nat().enemyMerchants, rng.randint(4, 6)):
			ships.append(merchant(n, rng))
		enemies.append_array(ships)
		for m in ships:
			total += m.stats.displacement
	var ter: Dictionary = D.TERRAIN.get(key, {"coast": null, "mines": 0})
	var mines := clampf_(ter.mines + (1 if danger > 70 else 0) + rng.randint(-1, 0), 0, 4) if ter.mines else 0.0
	var batteries := []
	if ter.coast and (danger >= 50 or convoy == "landing"):
		var n := 3 if enemy_home else (3 if danger >= 85 else (2 if (danger >= 65 or convoy == "landing") else 1))
		var cal := clampf_(max_caliber(enemy_tech), 152, 381)
		for name in rng.sample(nat().batteries, n):
			batteries.append({"name": name, "stats": battery_stats(cal), "rank": clampf_(crew_lo, 0, D.RANKS.size() - 1)})
	var terrain := {"coast": ter.coast, "mines": mines, "batteries": batteries, "seed": rng.randint(1, 1 << 30)}
	var night := rng.random() < NIGHT_CHANCE
	var title: String
	var desc_k: String
	var desc_p: Dictionary
	var region_p := {"x": region_name(key)}
	if defense:
		title = rng.choice(["Gegenoffensive abwehren", "Feindvorstoß stoppen", "Feindlicher Gegenangriff"])
		desc_k = "m.defense"; desc_p = {"region": region_p, "loss": OFFENSIVE_LOSS}
	elif convoy == "escort":
		title = "Geleitzug schützen"
		desc_k = "m.escort"; desc_p = {"region": region_p, "n": merchants.size()}
	elif convoy == "landing":
		title = "Landung decken"
		desc_k = "m.landing"; desc_p = {"region": region_p, "n": merchants.size(), "model": {"x": nat().landing}}
	elif convoy == "raid":
		title = "Feindlichen Geleitzug abfangen"
		desc_k = "m.raid"; desc_p = {"region": region_p}
	else:
		title = rng.choice(tpl.titles)
		desc_k = "m.normal"; desc_p = {"region": region_p, "n": jr(danger)}
	var mtech := {}
	for k in D.BATTLE_TECHS:
		mtech[k] = enemy_tech[k]
	return {
		"v": MISSION_VERSION, "key": kind, "title": title, "region": key, "region_name": region_name(key), "desc_k": desc_k, "desc_p": desc_p,
		"defense": defense, "convoy": convoy, "merchants": merchants, "terrain": terrain, "night": night,
		"weather": {"name": weather[0], "factor": weather[1]},
		"tech": mtech,
		"enemies": enemies, "tonnage": jr(total), "reward": round100(total * (PRIZE_PER_T + VICTORY_PER_T) * D.STUFEN[stufe].lohn), "stufe": stufe,
	}


func add_mission(data: Dictionary) -> void:
	S.missions.append({"id": next_id("mission"), "data": data})


## create new normal missions; running counter-offensives remain
func generate_missions() -> void:
	S.missions = S.missions.filter(func(m): return m.data.get("defense"))
	var rng := neues_rng()
	var front := frontier_regions()
	var picked := rng.sample(front, mini(3, front.size()))
	picked = stabil_sortieren(picked, func(a, b): return ctrl(b) - ctrl(a))
	for key in picked:
		var convoy = null
		if can_land(key) and rng.random() < LANDING_CHANCE:
			convoy = "landing"
		elif rng.random() < 0.35 and not D.REGIONS[key].get("home"):
			convoy = "escort" if ctrl(key) >= 50 else "raid"
		add_mission(make_mission(key, rng, false, convoy))


func can_land(key: String) -> bool:
	return D.TERRAIN.has(key) and D.TERRAIN[key].coast != null and D.REGIONS[key].get("home") != "player" and ctrl(key) < CONTROL_THRESHOLD


func active_battle_mission_ids() -> Dictionary:
	var out := {}
	for b in S.battles:
		if not b.get("finished"):
			out[int(num(b.mission.get("id"), -1))] = true
	return out


func launch_offensive(t: float):
	var owned := D.REGIONS.keys().filter(func(k): return not D.REGIONS[k].get("home") and ctrl(k) >= CONTROL_THRESHOLD)
	var front := owned.filter(func(k):
		for n in D.REGIONS[k].nb:
			if ctrl(n) < CONTROL_THRESHOLD:
				return true
		return false)
	var targets: Array = front if front.size() else owned
	if targets.is_empty():
		return null
	var key = targets[0]
	for i in range(1, targets.size()):
		if ctrl(targets[i]) < ctrl(key):
			key = targets[i]
	var mission := make_mission(key, neues_rng(), true)
	mission.deadline = t + OFFENSIVE_DEADLINE * 60 / game_speed
	add_mission(mission)
	var minutes := jr(OFFENSIVE_DEADLINE / game_speed)
	var frist := {"k": "ev.hours", "p": {"n": jr(minutes / 60)}} if minutes >= 120 else {"k": "ev.minutes", "p": {"n": minutes}}
	add_event("ev.alarm", {"region": {"x": region_name(key)}, "time": frist})
	return key


func campaign_tick(t: float) -> void:
	var busy := active_battle_mission_ids()
	for m in S.missions.duplicate():
		if m.data.get("defense") and nn(m.data.get("deadline"), t + 1) <= t and not busy.has(int(m.id)):
			S.missions = S.missions.filter(func(x): return x != m)
			add_event("ev.offensive.lost", {"region": {"x": m.data.region_name}, "loss": OFFENSIVE_LOSS})
			change_control(m.data.region, -OFFENSIVE_LOSS)
	var p: Dictionary = S.player
	if p.get("next_offensive") == null:
		p.next_offensive = t + OFFENSIVE_EVERY * 60 / game_speed
		return
	if t >= p.next_offensive:
		var hat := false
		for m in S.missions:
			if m.data.get("defense"):
				hat = true
		if not hat:
			launch_offensive(t)
		p.next_offensive = t + OFFENSIVE_EVERY * 60 / game_speed * (0.8 + rnd() * 0.4)


func change_control(key, delta: float) -> float:
	if key == null or not D.REGIONS.has(key) or D.REGIONS[key].get("home") == "player":
		return 0.0
	var old := ctrl(key)
	var val := clampf_(old + delta, 0, 100)
	S.regions[key] = val
	var name := {"x": region_name(key)}
	if old < CONTROL_THRESHOLD and val >= CONTROL_THRESHOLD:
		add_event("ev.control.won", {"region": name, "income": D.REGIONS[key].income, "cur": nat().currency})
		if D.REGIONS[key].get("home") == "enemy":
			add_event("ev.campaign.won")
		var alle := true
		for k in S.regions:
			if num(S.regions[k], 0) < CONTROL_THRESHOLD:
				alle = false
		if alle:
			add_event("ev.allcontrol")
	elif val < CONTROL_THRESHOLD and old >= CONTROL_THRESHOLD:
		add_event("ev.control.lost", {"region": name})
	return val - old


# ---------------------------------------------------------------------------
# Views
# ---------------------------------------------------------------------------

func ship_view(r: Dictionary) -> Dictionary:
	var stats: Dictionary = r.stats.duplicate(true)
	stats.main = gun_stats(stats.main.cal)
	if stats.get("sec"):
		stats.sec = gun_stats(stats.sec.cal)
	var xp := num(r.get("xp"), 0)
	var rank := rank_of(xp)
	return {
		"id": r.id, "name": r.name, "design_name": r.get("design_name"), "status": r.status, "hp": jr(r.hp), "max_hp": stats.hp,
		"ready_at": r.get("ready_at"), "build_total": r.get("build_total"), "stats": stats, "xp": jr(xp), "rank": rank, "rank_name": tr_("rank.%d" % rank),
		"next_xp": D.RANKS[rank + 1][0] if rank + 1 < D.RANKS.size() else null, "battles": num(r.get("battles"), 0), "kills": num(r.get("kills"), 0),
		"sunk_t": num(r.get("sunk_t"), 0), "crew": nn(r.get("crew"), crew_for(stats.displacement)),
	}


func api_state(_body = null) -> Dictionary:
	tick()
	var p: Dictionary = S.player
	var tech := get_tech()
	var buildings := {}
	for kind in ["steelworks", "shipyard", "docks", "school", "lab"]:
		var lvl = p[kind]
		buildings[kind] = {"level": lvl, "max": MAX_LEVEL[kind], "cost": upgrade_cost(kind, lvl) if lvl < MAX_LEVEL[kind] else null}
	buildings.steelworks.value = steel_per_min()
	buildings.shipyard.value = D.SHIPYARD_MAX_T[int(p.shipyard)]
	buildings.shipyard.next = D.SHIPYARD_MAX_T[int(p.shipyard) + 1] if p.shipyard < MAX_LEVEL.shipyard else null
	buildings.docks.value = p.docks
	buildings.school.value = sailors_per_min()
	buildings.lab.value = jr((1 - lab_factor()) * 100)
	var ships := []
	for s in S.ships:
		ships.append(ship_view(s))
	var battle = null
	for b in S.battles:
		if not b.get("finished"):
			battle = b
			break
	var orden := []
	var orden_next = null
	for o in D.ORDEN:
		if num(p.get("sunk_t"), 0) >= o[0]:
			orden.append({"t": o[0], "name": T.tx(o[1])})
		elif orden_next == null:
			orden_next = {"t": o[0], "name": T.tx(o[1])}
	var gy := game_year()
	var past := []
	var next = null
	for i in range(D.ERA_EVENTS.size() - 1, -1, -1):
		var e: Dictionary = D.ERA_EVENTS[i]
		if e.year <= gy:
			past.append({"year": e.year, "text": T.tx(e.text)})
	for e in D.ERA_EVENTS:
		if e.year > gy:
			next = {"year": e.year, "text": T.tx(e.text)}
			break
	var designs := []
	for r in S.designs:
		var ev := evaluate_design(r.design, tech)
		designs.append({"id": r.id, "name": r.name, "design": ev[0], "stats": ev[1], "errors": ev[2]})
	var missions := []
	for m in S.missions:
		var mv := mission_view(m.data)
		mv.id = m.id
		missions.append(mv)
	var events := []
	for i in range(S.events.size() - 1, maxi(-1, S.events.size() - 26), -1):
		var e: Dictionary = S.events[i]
		events.append({"t": e.t, "k": e.get("k"), "text": entry_view(e).text})
	var rcost := {}
	for k in D.TECHS:
		rcost[k] = research_cost(k, int(tech[k]) + 1) if tech[k] < D.TECHS[k].max else null
	var regions := {}
	for k in S.regions:
		regions[k] = r1(num(S.regions[k], 0))
	var won := false
	for k in D.REGIONS:
		if D.REGIONS[k].get("home") == "enemy" and ctrl(k) >= CONTROL_THRESHOLD:
			won = true
	var admirals := []
	for a in S.admirals:
		admirals.append(admiral_view(a))
	var docks_used := 0
	for s in ships:
		if s.status in ["bau", "umbau"]:
			docks_used += 1
	var stufen := []
	for i in range(1, D.STUFEN.size()):
		stufen.append(D.STUFEN[i])
	return {
		"now": now(), "game_speed": game_speed,
		"player": {
			"money": p.money, "steel": p.steel, "income": income_per_min(),
			"base_income": base_income() * game_speed,
			"region_income": region_income() * game_speed, "upkeep": upkeep_per_min() * game_speed,
			"steel_rate": steel_per_min(), "sailors": p.sailors, "sailor_rate": sailors_per_min(),
			"prestige": p.prestige, "wins": p.wins, "losses": p.losses, "sunk_t": num(p.get("sunk_t"), 0), "lost_t": num(p.get("lost_t"), 0),
			"orden": orden,
			"stufe": num(p.get("stufe"), 1), "stufe_max": num(p.get("stufe_max"), 1), "stufe_siege": num(p.get("stufe_siege"), 0), "stufe_noetig": STUFE_SIEGE, "stufen": stufen,
			"orden_next": orden_next,
		},
		"buildings": buildings,
		"construction": p.get("construction"),
		"unlocks": {"hulls": allowed_hulls(tech), "max_cal": max_caliber(tech)},
		"admirals": admirals,
		"era": {
			"year": gy, "next_year_at": next_year_at(), "days_per_year": D.DAYS_PER_YEAR / game_speed,
			"war": at_war(), "treaty": treaty(),
			"past": past, "next": next,
		},
		"upkeep_per_kt": UPKEEP_PER_T * 1000 * game_speed,
		"docks_used": docks_used,
		"designs": designs,
		"ships": ships,
		"missions": missions,
		"active_battle": {"id": battle.id, "resumable": not not battle.get("snapshot")} if battle != null else null,
		"events": events,
		"tech": tech,
		"research": p.get("research"),
		"research_costs": rcost,
		"regions": regions,
		"campaign_won": won,
		"next_offensive": p.get("next_offensive"),
	}


func mission_view(d: Dictionary) -> Dictionary:
	var v := d.duplicate(true)
	v.title = T.tx(d.get("title"))
	v.region_name = T.tx(d.get("region_name"))
	v.desc = T.render(d.desc_k, d.get("desc_p")) if d.get("desc_k") else T.tx(d.get("desc"))
	if d.get("weather") is Dictionary:
		v.weather = d.weather.duplicate()
		v.weather.name = T.tx(d.weather.name)
	return v


func nation_view(n: Dictionary) -> Dictionary:
	var th: Dictionary = D.THEATRES[n.theatre].duplicate(true)
	th.name = T.tx(th.name)
	th.desc = T.tx(th.desc)
	return {"id": n.id, "name": T.tx(n.name), "short": T.tx(n.short), "navy": T.tx(n.navy), "flag": n.flag, "currency": n.currency,
		"currencyName": T.tx(n.currencyName), "enemyName": T.tx(n.enemyName), "rival": n.rival, "bonus": T.tx(n.bonus), "weakness": T.tx(n.weakness),
		"theatre": th}


func techs_view() -> Dictionary:
	var out := {}
	for k in D.TECHS:
		var x: Dictionary = D.TECHS[k].duplicate(true)
		x.name = T.tx(x.name)
		x.desc = T.tx(x.desc)
		x.kind = T.tx(x.kind)
		if x.has("levels"):
			for l in x.levels:
				l.label = T.tx(l.label)
		out[k] = x
	return out


func api_config(_body = null) -> Dictionary:
	var n := nat()
	var regions := {}
	for k in D.REGIONS:
		var r: Dictionary = D.REGIONS[k].duplicate(true)
		r.name = T.tx(region_name(k))
		r.x = 1000 - r.x if n.mirror else r.x
		regions[k] = r
	var nations := []
	for k in D.NATIONS:
		nations.append(nation_view(D.NATIONS[k]))
	return {
		"hulls": D.HULLS.duplicate(true), "hull_order": D.HULL_ORDER, "calibers": D.CALIBERS, "game_speed": game_speed, "techs": techs_view(), "tech_max": D.TECH_MAX,
		"ranks": D.RANKS, "regions": regions, "max_sortie": MAX_SORTIE, "control_threshold": CONTROL_THRESHOLD, "test": dev_erlaubt, "test_save": null,
		"nation": nation_view(n), "nations": nations,
	}


# ---------------------------------------------------------------------------
# Design & shipyard
# ---------------------------------------------------------------------------

func api_evaluate(body: Dictionary) -> Dictionary:
	var e := evaluate_design(body.get("design", {}) if body.get("design") else {}, get_tech())
	return {"design": e[0], "stats": e[1], "errors": e[2]}


func api_suggest(body: Dictionary) -> Dictionary:
	var hull: String = body.hull if (body.get("hull") is String and D.HULLS.has(body.hull)) else "dd"
	var disp = float(body.displacement) if num(body.get("displacement"), 0) != 0 else null
	var d = auto_design(hull, neues_rng(), disp, get_tech())[0]
	var e := evaluate_design(d, get_tech())
	return {"design": e[0], "stats": e[1], "errors": e[2]}


func _name_aus(body: Dictionary) -> String:
	var n = body.get("name")
	if n == null:
		return ""
	return T.js_str(n).strip_edges().substr(0, 40)


func api_design_save(body: Dictionary) -> Dictionary:
	tick()
	var e := evaluate_design(body.get("design", {}) if body.get("design") else {}, get_tech())
	if e[2].size():
		return gerr(tr_("err.design.invalid", {"list": "; ".join(e[2])}))
	var name := _name_aus(body)
	if name == "":
		name = "%s %d" % [tr_("hull." + e[1].hull), int(floor(now())) % 10000]
	var existing = null
	if num(body.get("id"), 0):
		for x in S.designs:
			if int(x.id) == int(num(body.id)):
				existing = x
				break
	if existing != null:
		existing.merge({"name": name, "design": e[0], "stats": e[1]}, true)
	else:
		S.designs.append({"id": next_id("design"), "name": name, "design": e[0], "stats": e[1], "created": now()})
	return {"ok": true, "id": existing.id if existing != null else S.seq.design}


func api_design_delete(body: Dictionary) -> Dictionary:
	var n := int(num(body.get("id"), 0))
	S.designs = S.designs.filter(func(d): return int(d.id) != n)
	return {"ok": true}


func busy_docks() -> int:
	var n := 0
	for s in S.ships:
		if s.status in ["bau", "umbau"]:
			n += 1
	return n


func api_build(body: Dictionary) -> Dictionary:
	tick()
	var p: Dictionary = S.player
	var row = null
	for d in S.designs:
		if int(d.id) == int(num(body.get("design_id"), -1)):
			row = d
			break
	if row == null:
		return gerr(tr_("err.design.missing"))
	var e := evaluate_design(row.design, get_tech())
	var d: Dictionary = e[0]
	var s: Dictionary = e[1]
	if e[2].size():
		return gerr(tr_("err.design.invalid", {"list": "; ".join(e[2])}))
	if s.displacement > D.SHIPYARD_MAX_T[int(p.shipyard)]:
		return gerr(tr_("err.yard.small", {"n": D.SHIPYARD_MAX_T[int(p.shipyard)]}))
	if busy_docks() >= p.docks:
		return gerr(tr_("err.docks"))
	if p.money < s.cost:
		return gerr(tr_("err.money"))
	if p.steel < s.steel:
		return gerr(tr_("err.steel"))
	if p.sailors < s.crew:
		return gerr(tr_("err.sailors", {"need": s.crew, "have": floor(p.sailors)}))
	var name := _name_aus(body)
	if name == "":
		name = free_ship_name(s.hull)
	var total: float = s.build_min * 60
	p.money -= s.cost
	p.steel -= s.steel
	p.sailors -= s.crew
	add_ship({"name": name, "design_name": row.name, "design": d, "stats": s, "status": "bau", "hp": s.hp, "ready_at": now() + total, "build_total": total, "crew": s.crew})
	add_event("ev.keel", {"type": {"k": "hull." + s.hull}, "name": name, "design": row.name})
	return {"ok": true}


func api_upgrade(body: Dictionary) -> Dictionary:
	tick()
	var kind = body.get("building")
	if not (kind is String) or not MAX_LEVEL.has(kind):
		return gerr(tr_("err.building"))
	var p: Dictionary = S.player
	if p[kind] >= MAX_LEVEL[kind]:
		return gerr(tr_("err.maxlevel"))
	if p.get("construction"):
		return gerr(tr_("err.upgrading", {"building": tr_("bld." + p.construction.kind)}))
	var cost = upgrade_cost(kind, p[kind])
	if p.money < cost.money or p.steel < cost.steel:
		return gerr(tr_("err.resources"))
	p.money -= cost.money
	p.steel -= cost.steel
	var total: float = cost.minutes * 60
	p.construction = {"kind": kind, "level": p[kind] + 1, "until": now() + total, "total": total}
	add_event("ev.upgrade.start", {"building": {"k": "bld." + kind}, "level": p[kind] + 1})
	return {"ok": true}


func api_research(body: Dictionary) -> Dictionary:
	tick()
	var key = body.get("key")
	if not (key is String) or not D.TECHS.has(key):
		return gerr(tr_("err.tech"))
	var p: Dictionary = S.player
	if p.get("research"):
		return gerr(tr_("err.researching"))
	var tech := get_tech()
	if tech[key] >= D.TECHS[key].max:
		return gerr(tr_("err.maxlevel"))
	var level := int(tech[key]) + 1
	var cost := research_cost(key, level)
	if cost.get("year") and game_year() < cost.year:
		return gerr(tr_("err.year", {"label": cost.label, "year": cost.year, "now": game_year()}))
	if p.prestige < cost.prestige:
		return gerr(tr_("err.prestige", {"need": cost.prestige, "have": p.prestige}))
	if p.money < cost.money:
		return gerr(tr_("err.money"))
	p.money -= cost.money
	p.research = {"key": key, "level": level, "until": now() + cost.minutes * 60, "total": cost.minutes * 60}
	var levels = D.TECHS[key].get("levels")
	var label = {"x": levels[level - 1].label} if (levels != null and level - 1 < levels.size()) else {"k": "fo.level", "p": {"n": level}}
	add_event("ev.research.start", {"tech": {"x": D.TECHS[key].name}, "label": label})
	return {"ok": true}


func api_ship_rename(body: Dictionary) -> Dictionary:
	var name := _name_aus(body)
	if name == "":
		return gerr(tr_("err.name"))
	var s = ship_by_id(body.get("id"))
	if s != null:
		s.name = name
	return {"ok": true}


func refit_options(ship: Dictionary, tech: Dictionary) -> Array:
	var out := []
	for r in S.designs:
		var e := evaluate_design(r.design, tech)
		var s: Dictionary = e[1]
		if e[2].size() or s.hull != ship.stats.hull or s.displacement > ship.stats.displacement * 1.1:
			continue
		out.append({
			"id": r.id, "name": r.name, "stats": s, "cost": jr(s.cost * REFIT_COST / 10) * 10,
			"steel": jr(s.steel * REFIT_COST), "minutes": r1(s.build_min * REFIT_COST),
			"crew": maxf(0, s.crew - nn(ship.get("crew"), crew_for(ship.stats.displacement))),
		})
	return out


func api_ship_refit_options(body: Dictionary) -> Dictionary:
	var ship = ship_by_id(body.get("id"))
	if ship == null:
		return gerr(tr_("err.ship"))
	return {"options": refit_options(ship, get_tech())}


func api_ship_refit(body: Dictionary) -> Dictionary:
	tick()
	var p: Dictionary = S.player
	var ship = ship_by_id(body.get("id"))
	if ship == null or ship.status != "bereit":
		return gerr(tr_("err.refit.ready"))
	var opt = null
	for o in refit_options(ship, get_tech()):
		if int(o.id) == int(num(body.get("design_id"), -1)):
			opt = o
			break
	if opt == null:
		return gerr(tr_("err.refit.fit"))
	if opt.stats.displacement > D.SHIPYARD_MAX_T[int(p.shipyard)]:
		return gerr(tr_("err.refit.yard"))
	if busy_docks() >= p.docks:
		return gerr(tr_("err.docks"))
	if p.money < opt.cost or p.steel < opt.steel:
		return gerr(tr_("err.resources"))
	if p.sailors < opt.crew:
		return gerr(tr_("err.refit.sailors", {"n": opt.crew}))
	var design = null
	for d in S.designs:
		if int(d.id) == int(opt.id):
			design = d
	var e := evaluate_design(design.design, get_tech())
	var s: Dictionary = e[1]
	var total: float = opt.minutes * 60
	p.money -= opt.cost
	p.steel -= opt.steel
	p.sailors += nn(ship.get("crew"), crew_for(ship.stats.displacement)) - s.crew
	add_event("ev.refit", {"name": ship.name, "from": ship.design_name, "to": design.name})
	ship.merge({"design_name": design.name, "design": e[0], "stats": s, "hp": s.hp, "crew": s.crew, "status": "umbau", "ready_at": now() + total, "build_total": total}, true)
	return {"ok": true}


func api_ship_reserve(body: Dictionary) -> Dictionary:
	tick()
	var ship = ship_by_id(body.get("id"))
	if ship == null:
		return gerr(tr_("err.ship"))
	if ship.status == "bereit":
		ship.status = "reserve"
		add_event("ev.reserve", {"name": ship.name})
	elif ship.status == "reserve":
		var total := ACTIVATION_MIN * 60 / game_speed
		ship.merge({"status": "aktivierung", "ready_at": now() + total, "build_total": total}, true)
		add_event("ev.reactivate", {"name": ship.name})
	else:
		return gerr(tr_("err.reserve"))
	return {"ok": true}


func api_ship_scrap(body: Dictionary) -> Dictionary:
	tick()
	var ship = ship_by_id(body.get("id"))
	if ship == null:
		return gerr(tr_("err.ship"))
	if ship.status == "gefecht":
		return gerr(tr_("err.inbattle"))
	var steel := jr(ship.stats.steel * (0.3 if ship.status != "bau" else 0.8))
	var crew = nn(ship.get("crew"), crew_for(ship.stats.displacement))
	S.player.steel += steel
	S.player.sailors += crew
	remove_ship(ship.id)
	add_event("ev.scrap", {"name": ship.name, "steel": steel, "crew": crew})
	return {"ok": true}


func api_missions_refresh(_body = null) -> Dictionary:
	tick()
	generate_missions()
	return {"ok": true}


func api_missions_stufe(body: Dictionary) -> Dictionary:
	tick()
	var p: Dictionary = S.player
	var stufe := jr(num(body.get("stufe"), NAN)) if body.get("stufe") != null else NAN
	if not (stufe >= 1 and stufe <= num(p.get("stufe_max"), 1)):
		return gerr(tr_("err.stufe"))
	p.stufe = stufe
	generate_missions()
	return {"ok": true}


# ---------------------------------------------------------------------------
# Battles
# ---------------------------------------------------------------------------

func battle_payload(b: Dictionary) -> Dictionary:
	var ships := []
	for id in b.ship_ids:
		var s = ship_by_id(id)
		if s != null:
			ships.append(ship_view(s))
	var tech := get_tech()
	var a = null
	if b.get("admiral_id") != null:
		for x in S.admirals:
			if int(x.id) == int(b.admiral_id):
				a = x
	var admiral = null
	if a != null:
		var lv := admiral_level(a.xp)
		admiral = {"id": a.id, "name": a.name, "level": lv, "rank": T.tx(D.ADMIRAL_RANKS[lv][1]),
			"short": T.tx(D.ADMIRAL_RANKS[lv][2]), "skills": admiral_skills(lv)}
	var n := nat()
	var nation := {"id": n.id, "currency": n.currency}
	nation.merge(combat_mods(n))
	nation.enemy = combat_mods(enemy_nat())
	var bt := {}
	for k in D.BATTLE_TECHS:
		bt[k] = tech[k]
	return {"battle_id": b.id, "mission": mission_view(b.mission), "ships": ships, "admiral": admiral, "tech": bt, "nation": nation}


func check_sortie(body: Dictionary):
	for b in S.battles:
		if not b.get("finished"):
			gerr(tr_("err.battle.running"))
			return null
	var ids := []
	for x in body.get("ship_ids", []) if body.get("ship_ids") != null else []:
		ids.append(int(num(x, 0)))
	if ids.is_empty():
		gerr(tr_("err.noships"))
		return null
	if ids.size() > MAX_SORTIE:
		gerr(tr_("ge.pick.max", {"n": MAX_SORTIE}))
		return null
	for id in ids:
		var s = ship_by_id(id)
		if s == null or s.status != "bereit":
			gerr(tr_("err.notready"))
			return null
	return ids


func start_battle_record(mission: Dictionary, ids: Array, fog, admiral_id) -> Dictionary:
	var adm = pick_admiral(admiral_id)
	if _fehler != null:
		return {}
	var b := {"id": next_id("battle"), "mission": mission, "ship_ids": ids, "started": now(), "finished": null, "outcome": null, "result": null, "log": null, "snapshot": null,
		"fog": (not not fog) or (not not mission.get("night")), "admiral_id": adm.id if adm != null else null}
	S.battles.append(b)
	for id in ids:
		ship_by_id(id).status = "gefecht"
	return battle_payload(b)


func api_battle_start(body: Dictionary) -> Dictionary:
	tick()
	var row = null
	for m in S.missions:
		if int(m.id) == int(num(body.get("mission_id"), -1)):
			row = m
	if row == null:
		return gerr(tr_("err.mission"))
	var ids = check_sortie(body)
	if ids == null:
		return {}
	var mission: Dictionary = row.data.duplicate(true)
	mission.id = row.id
	return start_battle_record(mission, ids, body.get("fog"), body.get("admiral_id"))


func api_exercise(body: Dictionary) -> Dictionary:
	tick()
	var ids = check_sortie(body)
	if ids == null:
		return {}
	var enemy_hull = body.enemy if (body.get("enemy") is String and D.HULLS.has(body.enemy)) else null
	var rng := neues_rng()
	var tech := get_tech()
	var used_names := {}
	var enemies := []
	for id in ids:
		var own: Dictionary = ship_by_id(id)
		var hull: String = enemy_hull if enemy_hull != null else own.stats.hull
		var h: Dictionary = D.HULLS[hull]
		var disp = own.stats.displacement if hull == own.stats.hull else h.min_t + (h.max_t - h.min_t) * rng.uniform(0.3, 0.6)
		var e := auto_design(hull, rng, disp, tech)
		enemies.append({"name": pick_name(enemy_nat().names, hull, used_names, rng), "design": e[0], "stats": e[1], "rank": rank_of(num(own.get("xp"), 0))})
	var w3: Array = D.WEATHER.slice(0, 3)
	var weather = rng.choices(w3, w3.map(func(w): return w[2]))
	var bt := {}
	for k in D.BATTLE_TECHS:
		bt[k] = tech[k]
	var ton := 0.0
	for e in enemies:
		ton += e.stats.displacement
	return start_battle_record({
		"v": MISSION_VERSION, "exercise": true, "key": "easy", "title": tr_("m.ex.title", {"n": ids.size()}),
		"region": null, "region_name": "Übungsgebiet", "desc_k": "m.ex",
		"defense": false, "convoy": null, "merchants": [], "weather": {"name": weather[0], "factor": weather[1]},
		"tech": bt, "enemies": enemies,
		"tonnage": ton, "reward": 0,
	}, ids, false, body.get("admiral_id"))


func open_battle(id):
	for b in S.battles:
		if int(b.id) == int(num(id, -1)) and not b.get("finished"):
			return b
	return null


func clean_log(log) -> Array:
	var out := []
	if not (log is Array):
		return out
	for i in mini(400, log.size()):
		var e = log[i]
		if not (e is Dictionary):
			e = {}
		out.append({"t": num(e.get("t"), 0), "text": T.js_str(nn(e.get("text"), "")).substr(0, 240), "cls": T.js_str(nn(e.get("cls"), "")).substr(0, 10)})
	return out


func prune_battles() -> void:
	var done: Array = S.battles.filter(func(b): return b.get("finished"))
	var with_result: Array = done.filter(func(b): return b.get("result"))
	var keep := {}
	for b in with_result.slice(maxi(0, with_result.size() - 40)):
		keep[int(b.id)] = true
	for b in S.battles:
		if b.get("finished") and not keep.has(int(b.id)) and b.get("replay"):
			drop_replay(b.id)
	S.battles = S.battles.filter(func(b): return not b.get("finished") or keep.has(int(b.id)))
	var with_replay: Array = S.battles.filter(func(b): return b.get("finished") and b.get("replay"))
	for b in with_replay.slice(0, maxi(0, with_replay.size() - REPLAY_KEEP)):
		b.erase("replay")
		drop_replay(b.id)


func replay_key(id) -> String:
	return "replay-%d" % int(id)


func snap_key(id) -> String:
	return "snap-%d" % int(id)


func store_replay(b: Dictionary, replay) -> void:
	if not (replay is Dictionary) or not (replay.get("frames") is Array) or replay.frames.is_empty():
		return
	if not (replay.get("start") is Dictionary) or not replay.start.get("ships"):
		return
	# size check in the binary form: JSON.stringify of a large replay took about 0.2 s
	if var_to_bytes(replay).size() > REPLAY_MAX_BYTES:
		# too big: keep the movements, drop the shots and torpedo tracks first
		replay.erase("shots")
		for f in replay.frames:
			f.erase("tp")
		if var_to_bytes(replay).size() > REPLAY_MAX_BYTES:
			return
	b.replay = true
	_ablegen(replay_key(b.id), replay)


func drop_replay(id) -> void:
	_entfernen(replay_key(id))


func drop_snapshot(id) -> void:
	_entfernen(snap_key(id))


func _ablegen(k: String, v) -> void:
	ablage[k] = v
	ablage_neu[k] = true
	ablage_weg.erase(k)


func _entfernen(k: String) -> void:
	ablage.erase(k)
	ablage_neu.erase(k)
	ablage_weg[k] = true


func _aus_ablage(k: String):
	if ablage.has(k):
		return ablage[k]
	if ablage_weg.has(k) or not ablage_quelle.is_valid():
		return null
	var v = ablage_quelle.call(k)
	if v != null:
		ablage[k] = v
	return v


func api_battle_replay(body: Dictionary) -> Dictionary:
	var b = null
	for x in S.battles:
		if int(x.id) == int(num(body.get("id"), -1)) and x.get("replay"):
			b = x
	if b == null:
		return gerr(tr_("err.replay.none"))
	var replay = _aus_ablage(replay_key(b.id))
	if replay == null:
		return gerr(tr_("err.replay.gone"))
	var title = b.result.title if (b.get("result") is Dictionary and b.result.get("title")) else b.mission.title
	return {"id": b.id, "mission": mission_view(b.mission), "replay": replay, "title": T.tx(title)}


func api_battle_snapshot(body: Dictionary) -> Dictionary:
	var b = open_battle(body.get("battle_id"))
	if b == null or not body.get("snapshot"):
		return {"ok": true, "persist": false}
	var first: bool = b.get("snapshot") != true
	b.snapshot = true
	_ablegen(snap_key(b.id), body.snapshot)
	return {"ok": true, "persist": first}


func load_snapshot(b: Dictionary):
	var sn = b.get("snapshot")
	if sn is Dictionary:
		return sn
	if not sn:
		return null
	return _aus_ablage(snap_key(b.id))


func api_battle_resume(body: Dictionary) -> Dictionary:
	var b = open_battle(body.get("battle_id"))
	if b == null:
		return gerr(tr_("err.battle"))
	var snapshot = load_snapshot(b)
	if snapshot == null:
		return gerr(tr_("err.snapshot"))
	var out := battle_payload(b)
	out.snapshot = snapshot
	return out


func abort_battle(id) -> void:
	var b = open_battle(id)
	if b == null:
		return
	for sid in b.ship_ids:
		var s = ship_by_id(sid)
		if s != null and s.status == "gefecht":
			s.status = "bereit"
	if b.get("snapshot"):
		drop_snapshot(b.id)
	b.merge({"finished": now(), "outcome": "abort", "snapshot": null}, true)
	add_event("ev.abort")
	prune_battles()


func api_battle_abort(body: Dictionary) -> Dictionary:
	abort_battle(body.get("battle_id"))
	return {"ok": true}


func _berichte(body: Dictionary, ids = null) -> Dictionary:
	var out := {}
	var liste = body.get("ships")
	if not (liste is Array):
		return out
	for s in liste:
		if not (s is Dictionary):
			continue
		var id := int(num(s.get("id"), 0))
		if ids != null and not ids.has(id):
			continue
		out[id] = s
	return out


func _versenkt(body: Dictionary, n: int) -> Array:
	var out := []
	var seen := {}
	var liste = body.get("enemies_sunk")
	if liste is Array:
		for x in liste:
			var i := num(x, 0)
			if i >= 0 and i < n and i == floor(i) and not seen.has(int(i)):
				seen[int(i)] = true
				out.append(int(i))
	return out


func finish_exercise(b: Dictionary, body: Dictionary, outcome: String) -> Dictionary:
	for id in b.ship_ids:
		var s = ship_by_id(id)
		if s != null:
			s.status = "bereit"
	var reports := _berichte(body)
	var own := []
	for id in b.ship_ids:
		var s = ship_by_id(id)
		if s == null:
			continue
		var rep: Dictionary = reports.get(int(s.id), {})
		var hp := clampf_(_zahl_oder(rep.get("hp"), s.stats.hp), 0, s.stats.hp)
		own.append({"name": s.name, "hull": s.stats.hull_name, "h": s.stats.hull, "hp": jr(hp), "max": s.stats.hp, "hits": num(rep.get("hits"), 0),
			"dealt": jr(num(rep.get("dealt"), 0)), "kills": num(rep.get("kills"), 0), "sunk": hp <= 0, "xp": 0})
	var sunk := _versenkt(body, b.mission.enemies.size())
	var foes := []
	for i in b.mission.enemies.size():
		var e: Dictionary = b.mission.enemies[i]
		foes.append({"name": e.name, "hull": e.stats.hull_name, "h": e.stats.hull, "sunk": sunk.has(i)})
	if b.get("snapshot"):
		drop_snapshot(b.id)
	b.merge({
		"finished": now(), "outcome": outcome, "snapshot": null, "log": clean_log(body.get("log")),
		"result": {"outcome": outcome, "title": b.mission.title, "region": "Übungsgebiet", "weather": b.mission.weather.name, "duration": num(body.get("duration"), 0),
			"exercise": true, "own": own, "foes": foes, "money": 0, "steel": 0, "prestige": 0, "control_change": 0},
	}, true)
	store_replay(b, body.get("replay"))
	add_event("ev.exercise", {"title": b.mission.title, "word": {"k": "outcome." + outcome}, "n": sunk.size(), "of": foes.size()})
	prune_battles()
	return {"ok": true, "exercise": true, "money": 0, "steel": 0, "prestige": 0, "lost": [], "damaged": [], "control_change": 0, "xp": {}}


func api_battle_finish(body: Dictionary) -> Dictionary:
	tick()
	var b = open_battle(body.get("battle_id"))
	if b == null:
		return gerr(tr_("err.battle"))
	var mission: Dictionary = b.mission
	var outcome = body.get("outcome")
	if not (outcome in ["victory", "defeat", "retreat"]):
		return gerr(tr_("err.outcome"))
	if mission.get("exercise"):
		return finish_exercise(b, body, outcome)
	var lohn: float = D.STUFEN[stufe_of(mission)].lohn
	var xp_f := 1 + (lohn - 1) / 2
	var t := now()
	var ids := {}
	for id in b.ship_ids:
		ids[int(id)] = true
	var reports := _berichte(body, ids)
	var enemy_hp_total := 0.0
	var enemy_t_total := 0.0
	for e in mission.enemies:
		enemy_hp_total += e.stats.hp
		enemy_t_total += e.stats.displacement
	var lost := []
	var damaged := []
	var own_rows := []
	var lost_t := 0.0
	var rescued_total := 0.0
	for sid in b.ship_ids:
		var r = ship_by_id(sid)
		if r == null:
			continue
		var stats: Dictionary = r.stats
		var rep: Dictionary = reports.get(int(sid), {})
		var hp := clampf_(_zahl_oder(rep.get("hp"), stats.hp), 0, stats.hp)
		var dealt := clampf_(num(rep.get("dealt"), 0), 0, enemy_hp_total)
		var kills := clampf_(num(rep.get("kills"), 0), 0, mission.enemies.size())
		var hits := maxf(0, num(rep.get("hits"), 0))
		var xp_gain := (30 + dealt * 0.1 + kills * 40) * (1.25 if outcome == "victory" else 1.0) * xp_f if hp > 0 else 0.0
		var old_rank := rank_of(num(r.get("xp"), 0))
		own_rows.append({"name": r.name, "hull": stats.hull_name, "h": stats.hull, "hp": jr(hp), "max": stats.hp, "hits": hits, "dealt": jr(dealt), "kills": kills, "sunk": hp <= 0, "xp": jr(xp_gain)})
		if hp <= 0:
			var rescued := jr(nn(r.get("crew"), crew_for(stats.displacement)) * RESCUED)
			S.player.sailors += rescued
			rescued_total += rescued
			remove_ship(sid)
			lost.append(r.name)
			lost_t += stats.displacement
			continue
		r.xp = num(r.get("xp"), 0) + xp_gain
		r.battles = num(r.get("battles"), 0) + 1
		r.kills = num(r.get("kills"), 0) + kills
		r.sunk_t = num(r.get("sunk_t"), 0) + clampf_(jr(num(rep.get("sunk_t"), 0)), 0, enemy_t_total)
		if rank_of(r.xp) > old_rank:
			add_event("ev.crewrank", {"name": r.name, "rank": {"k": "rank.%d" % rank_of(r.xp)}})
		if hp < stats.hp:
			var repair: float = (1 - hp / stats.hp) * stats.build_min * 60 * REPAIR_FACTOR
			r.merge({"status": "reparatur", "hp": hp, "ready_at": t + repair, "build_total": repair}, true)
			damaged.append(r.name)
		else:
			var rearm := rearm_seconds(stats, num(rep.get("ammo_kg"), 0))
			if rearm * game_speed >= 60:
				r.merge({"status": "munition", "ready_at": t + rearm, "build_total": rearm}, true)
			else:
				r.status = "bereit"
	var sunk_idx := _versenkt(body, mission.enemies.size())
	var sunk_t := 0.0
	for i in sunk_idx:
		sunk_t += mission.enemies[i].stats.displacement
	var money := jr(sunk_t * PRIZE_PER_T)
	if outcome == "victory":
		money += jr(mission.tonnage * VICTORY_PER_T)
	var escaped := 0.0
	var n_merch: int = mission.get("merchants", []).size() if mission.get("merchants") is Array else 0
	if mission.get("convoy") == "escort":
		escaped = clampf_(num(body.get("merchants_escaped"), 0), 0, n_merch)
		money += escaped * 2500
	elif mission.get("convoy") == "landing":
		escaped = clampf_(num(body.get("merchants_escaped"), 0), 0, n_merch)
		money += escaped * LANDING_PRIZE
	var steel := jr(sunk_t * 0.15 * lohn)
	var ammo_kg := 0.0
	if body.get("ships") is Array:
		for s in body.ships:
			if s is Dictionary and ids.has(int(num(s.get("id"), 0))):
				ammo_kg += clampf_(num(s.get("ammo_kg"), 0), 0, 5e6)
	var ammo_cost := jr(ammo_kg * AMMO_PRICE_PER_KG / 10) * 10
	var n_batt: int = mission.terrain.batteries.size() if (mission.get("terrain") is Dictionary and mission.terrain.get("batteries") is Array) else 0
	var batteries := clampf_(jr(num(body.get("batteries_destroyed"), 0)), 0, n_batt)
	money += batteries * BATTERY_PRIZE
	var fog_bonus: bool = outcome == "victory" and not not b.get("fog")
	if fog_bonus:
		money = jr(money * (1 + FOG_BONUS))
	money = jr(money * lohn)
	var admiral_result = null
	var adm = null
	if b.get("admiral_id") != null:
		for x in S.admirals:
			if int(x.id) == int(b.admiral_id):
				adm = x
	if adm != null:
		var before := admiral_level(adm.xp)
		var g := 10.0
		if outcome == "victory":
			g = 60 + 10 * sunk_idx.size()
		elif outcome == "defeat":
			g = 20 + 5 * sunk_idx.size()
		var gain := jr(g * xp_f)
		adm.xp += gain
		adm.battles += 1
		adm.sunk_t = num(adm.get("sunk_t"), 0) + sunk_t
		if outcome == "victory":
			adm.wins += 1
		var after := admiral_level(adm.xp)
		admiral_note(adm, "log.battle.1" if sunk_idx.size() == 1 else "log.battle", {"word": {"k": "outcome." + outcome}, "title": {"x": mission.title},
			"region": {"x": mission.get("region_name") if mission.get("region_name") else "?"}, "n": sunk_idx.size(),
			"lost": {"k": "log.battle.lost", "p": {"n": lost.size()}} if lost.size() else "",
			"night": {"k": "log.battle.night"} if mission.get("night") else ""})
		var rank := {"x": D.ADMIRAL_RANKS[after][1]}
		if after > before:
			add_event("ev.promoted", {"name": adm.name, "rank": rank, "skill": admiral_skill_ref(after)})
			admiral_note(adm, "log.promoted", {"rank": rank})
		var wounded: bool = (not not body.get("flagship_sunk")) and rnd() < 0.5
		if wounded:
			adm.wounded_until = t + WOUND_HOURS * 3600 / game_speed
			add_event("ev.wounded", {"rank": rank, "name": adm.name, "h": WOUND_HOURS})
			admiral_note(adm, "log.wounded")
		elif body.get("flagship_sunk"):
			admiral_note(adm, "log.rescued")
		admiral_result = {"name": adm.name, "rank": T.tx(D.ADMIRAL_RANKS[after][1]), "xp": gain, "promoted": after > before, "wounded": wounded}
	var prestige_base: float = {"victory": 5, "defeat": -3, "retreat": -1}[outcome] + sunk_idx.size() + batteries + (FOG_PRESTIGE if fog_bonus else 0)
	var prestige := jr(prestige_base * lohn) if prestige_base > 0 else prestige_base
	var p: Dictionary = S.player
	p.money += money - ammo_cost
	p.steel += steel
	p.prestige = maxf(0, p.prestige + prestige)
	if outcome == "victory":
		p.wins += 1
	if outcome == "defeat":
		p.losses += 1
	var stufe_neu = null
	if outcome == "victory" and stufe_of(mission) >= num(p.get("stufe_max"), 1) and num(p.get("stufe_max"), 1) < STUFE_MAX:
		p.stufe_siege = num(p.get("stufe_siege"), 0) + 1
		if p.stufe_siege >= STUFE_SIEGE:
			p.stufe_max = num(p.get("stufe_max"), 1) + 1
			p.stufe_siege = 0
			stufe_neu = p.stufe_max
			add_event("ev.stufe", {"n": ["", "I", "II", "III", "IV", "V"][int(stufe_neu)]})
	var sunk_before := num(p.get("sunk_t"), 0)
	p.sunk_t = sunk_before + sunk_t
	for o in D.ORDEN:
		if sunk_before < o[0] and p.sunk_t >= o[0]:
			p.prestige += o[2]
			add_event("ev.orden", {"name": {"x": o[1]}, "t": o[0], "n": o[2]})
	p.lost_t = num(p.get("lost_t"), 0) + lost_t
	var delta: float
	if mission.get("defense"):
		delta = {"victory": 10, "defeat": -30, "retreat": -15}[outcome]
		S.missions = S.missions.filter(func(m): return int(m.id) != int(mission.id))
	else:
		delta = {"victory": LANDING_CONTROL if mission.get("convoy") == "landing" else 25, "defeat": -20, "retreat": -8}[outcome]
	if outcome != "victory":
		delta += 3 * sunk_idx.size()
	var control_change := change_control(mission.region, delta) if mission.get("region") else 0.0
	var foes := []
	for i in mission.enemies.size():
		var e: Dictionary = mission.enemies[i]
		foes.append({"name": e.name, "hull": e.stats.hull_name, "h": e.stats.hull, "sunk": sunk_idx.has(i)})
	if body.get("foes") is Array:
		for f in body.foes:
			if not (f is Dictionary):
				continue
			var i := num(f.get("id"), 0)
			if i >= 0 and i < foes.size() and i == floor(i):
				foes[int(i)].merge({"hp": jr(num(f.get("hp"), 0)), "max": mission.enemies[int(i)].stats.hp, "hits": num(f.get("hits"), 0), "dealt": jr(num(f.get("dealt"), 0))}, true)
	var result := {
		"outcome": outcome, "title": mission.title, "region": mission.get("region_name"), "weather": mission.weather.name if mission.get("weather") is Dictionary else null,
		"duration": num(body.get("duration"), 0),
		"own": own_rows, "foes": foes, "money": money, "steel": steel, "prestige": prestige, "control_change": r1(control_change), "batteries": batteries, "fog_bonus": fog_bonus,
		"admiral": admiral_result, "ammo_cost": ammo_cost, "ammo_t": jr(ammo_kg / 1000), "sunk_t": sunk_t, "lost_t": lost_t,
		"stufe": stufe_of(mission), "lohn": lohn, "stufe_neu": stufe_neu,
	}
	if mission.get("convoy") == "escort" or mission.get("convoy") == "landing":
		result.merchants = {"escaped": escaped, "total": n_merch, "landing": mission.convoy == "landing"}
	if b.get("snapshot"):
		drop_snapshot(b.id)
	b.merge({"finished": t, "outcome": outcome, "result": result, "log": clean_log(body.get("log")), "snapshot": null}, true)
	store_replay(b, body.get("replay"))
	var rname = mission.get("region_name") if mission.get("region_name") else "?"
	add_event("ev.battle", {"word": {"k": "outcome." + outcome}, "title": {"x": mission.title}, "region": {"x": rname},
		"n": sunk_idx.size(), "t": sunk_t, "forts": {"k": "ev.battle.forts" if batteries > 1 else "ev.battle.fort", "p": {"n": batteries}} if batteries else "",
		"lost": {"k": "ev.battle.lost", "p": {"list": ", ".join(lost), "n": rescued_total}} if lost.size() else "",
		"money": money, "cur": {"x": nat().currencyName}, "steel": steel})
	if mission.get("convoy") == "landing" and outcome == "victory":
		add_event("ev.landing", {"region": {"x": rname}, "n": escaped, "of": n_merch})
	if ammo_cost:
		add_event("ev.ammo", {"title": {"x": mission.title}, "n": ammo_cost, "cur": {"x": nat().currencyName}, "t": jr(ammo_kg / 1000)})
	generate_missions()
	prune_battles()
	var xp := {}
	for r in own_rows:
		xp[r.name] = r.xp
	return {"ok": true, "money": money, "steel": steel, "prestige": prestige, "lost": lost, "rescued": rescued_total, "batteries": batteries, "fog_bonus": fog_bonus,
		"admiral": admiral_result, "damaged": damaged, "control_change": r1(control_change),
		"ammo_cost": ammo_cost, "ammo_t": jr(ammo_kg / 1000), "stufe": stufe_of(mission), "lohn": lohn, "stufe_neu": stufe_neu, "xp": xp}


## Number(v ?? def) for hit points (0 stays 0)
static func _zahl_oder(v, def) -> float:
	if v == null:
		return float(def)
	if v is int or v is float:
		return float(v)
	if v is String and (v as String).is_valid_float():
		return (v as String).to_float()
	if v is bool:
		return 1.0 if v else 0.0
	return NAN


func api_battles(_body = null) -> Dictionary:
	var done: Array = S.battles.filter(func(b): return b.get("result"))
	done.reverse()
	var out := []
	for b in done.slice(0, 40):
		var r: Dictionary = b.result
		out.append({
			"id": b.id, "finished": b.finished, "outcome": b.outcome, "title": T.tx(r.title), "region": T.tx(r.get("region")), "weather": T.tx(r.get("weather")),
			"sunk": r.foes.filter(func(f): return f.sunk).size(), "foes": r.foes.size(), "lost": r.own.filter(func(o): return o.sunk).size(), "money": r.money,
			"replay": not not b.get("replay"),
		})
	return {"battles": out}


func api_battle_report(body: Dictionary) -> Dictionary:
	var b = null
	for x in S.battles:
		if int(x.id) == int(num(body.get("id"), -1)) and x.get("result"):
			b = x
	if b == null:
		return gerr(tr_("err.report"))
	var row := func(x: Dictionary) -> Dictionary:
		var y := x.duplicate(true)
		y.hull = tr_("hull." + x.h) if x.get("h") else T.tx(x.get("hull"))
		return y
	var r: Dictionary = b.result.duplicate(true)
	r.title = T.tx(r.title)
	r.region = T.tx(r.get("region"))
	r.weather = T.tx(r.get("weather"))
	r.own = r.own.map(row)
	r.foes = r.foes.map(row)
	return {"id": b.id, "finished": b.finished, "log": b.log if b.get("log") != null else [], "result": r}


# ---------------------------------------------------------------------------
# Test helpers & new game
# ---------------------------------------------------------------------------

func api_dev(body: Dictionary) -> Dictionary:
	if not dev_erlaubt:
		return gerr(tr_("err.dev"))
	tick()
	var t := now()
	match body.get("action"):
		"resources":
			S.player.money += 500000
			S.player.steel += 200000
			S.player.sailors += 5000
			add_event("ev.dev.resources", {"cur": nat().currency})
		"finish":
			for s in S.ships:
				if s.status in TIMED:
					s.ready_at = t - 1
			if S.player.get("research"):
				S.player.research.until = t - 1
			if S.player.get("construction"):
				S.player.construction.until = t - 1
			tick()
			add_event("ev.dev.finish")
		"unlock":
			var tech := {}
			for k in D.TECHS:
				tech[k] = D.TECHS[k].max
			S.player.tech = tech
			S.player.research = null
			S.player.construction = null
			for k in MAX_LEVEL:
				S.player[k] = MAX_LEVEL[k]
			S.player.prestige = maxf(S.player.prestige, 400)
			add_event("ev.dev.unlock")
		"stufen":
			S.player.stufe_max = STUFE_MAX
			S.player.stufe_siege = 0
			var st = body.get("stufe")
			if (st is int) or (st is float and st == floor(st)):
				S.player.stufe = clampf_(st, 1, STUFE_MAX)
				generate_missions()
			add_event("ev.dev.stufen")
		"fleet":
			var rng := neues_rng()
			var tech := get_tech()
			for row in D.TEST_FLEET:
				var e := auto_design(row[0], rng, row[1], tech)
				var hat := false
				for x in S.designs:
					if x.name == row[2]:
						hat = true
				if not hat:
					S.designs.append({"id": next_id("design"), "name": row[2], "design": e[0], "stats": e[1], "created": t})
				for i in row[3]:
					add_ship({"name": free_ship_name(row[0]), "design_name": row[2], "design": e[0].duplicate(true), "stats": e[1].duplicate(true), "status": "bereit", "hp": e[1].hp})
			generate_missions()
			add_event("ev.dev.fleet")
		"convoy":
			var rng := neues_rng()
			var others := D.REGIONS.keys().filter(func(k): return not D.REGIONS[k].get("home"))
			var own := others.filter(func(k): return ctrl(k) >= 50)
			var foe := others.filter(func(k): return ctrl(k) < 50)
			add_mission(make_mission(rng.choice(own if own.size() else others), rng, false, "escort"))
			add_mission(make_mission(rng.choice(foe if foe.size() else others), rng, false, "raid"))
			add_event("ev.dev.convoy")
		"landing":
			var rng := neues_rng()
			var coast := D.REGIONS.keys().filter(func(k): return D.TERRAIN.has(k) and D.TERRAIN[k].coast != null and D.REGIONS[k].get("home") != "player")
			var foe := coast.filter(func(k): return can_land(k))
			add_mission(make_mission(rng.choice(foe if foe.size() else coast), rng, false, "landing"))
			add_event("ev.dev.landing")
		"year":
			S.player.started -= year_seconds()
			tick()
		"year10":
			S.player.started -= 10 * year_seconds()
			tick()
		"admiral":
			for a in S.admirals:
				a.xp += 500
				a.wounded_until = null
			add_event("ev.dev.admiral")
		"night":
			var m := make_mission(frontier_regions()[0], neues_rng())
			m.night = true
			add_mission(m)
			add_event("ev.dev.night")
		"coast":
			add_mission(make_mission("kanal", neues_rng()))
			add_event("ev.dev.coast")
		"offensive":
			for m in S.missions:
				if m.data.get("defense"):
					return gerr(tr_("err.dev.offensive"))
			if launch_offensive(t) == null:
				return gerr(tr_("err.dev.noregion"))
		_:
			return gerr(tr_("err.dev.action"))
	return {"ok": true}


func api_new_game(body: Dictionary) -> Dictionary:
	for b in S.battles:
		if b.get("replay"):
			drop_replay(b.id)
	new_game(body.get("nation"))
	return {"ok": true, "nation": S.player.nation}


# ---------------------------------------------------------------------------
# Loading and saving
# ---------------------------------------------------------------------------

## Take over a game state (from file or backup); empty/too old = new game
func laden(saved) -> void:
	if saved is Dictionary and saved.get("app") == "admiralitaet" and saved.get("player") is Dictionary and num(saved.get("version"), 1) >= SAVE_VERSION:
		S = saved
		_zahlen_glaetten(S)
		migrate()
	else:
		new_game()
		if saved is Dictionary and saved.get("player"):
			add_event("ev.newrules")
	geladen = true


## Godot reads JSON numbers as float; keep counters and levels as integers (for %d and comparisons)
func _zahlen_glaetten(x) -> void:
	if x is Dictionary:
		for k in x:
			var v = x[k]
			if v is float and v == floor(v) and absf(v) < 1e15 and k in GANZZAHL_FELDER:
				x[k] = int(v)
			else:
				_zahlen_glaetten(v)
	elif x is Array:
		for v in x:
			_zahlen_glaetten(v)


const GANZZAHL_FELDER := ["id", "admiral_id", "level", "stufe", "stufe_max", "stufe_siege", "steelworks", "shipyard", "docks",
	"school", "lab", "design", "ship", "mission", "battle", "event", "admiral", "era_seen", "born", "year"]


## Backup file as in the browser (with snapshots of running battles)
func export_save() -> Dictionary:
	_sicher_laden()
	tick()
	var data: Dictionary = S.duplicate(true)
	data.exported = Time.get_datetime_string_from_system(true) + "Z"
	for b in data.battles:
		b.snapshot = null if b.get("finished") else load_snapshot(b)
	return data


func import_save(text: String) -> Dictionary:
	var data = JSON.parse_string(text)
	if data == null:
		return {"_fehler": tr_("err.import.json")}
	if not (data is Dictionary) or data.get("app") != "admiralitaet" or not (data.get("player") is Dictionary) or not (data.get("ships") is Array):
		return {"_fehler": tr_("err.import.app")}
	if num(data.get("version"), 1) < SAVE_VERSION:
		return {"_fehler": tr_("err.import.old")}
	data.erase("exported")
	# Snapshots of running battles into storage
	for b in data.get("battles", []):
		if b is Dictionary and b.get("snapshot") is Dictionary:
			_ablegen(snap_key(b.id), b.snapshot)
			b.snapshot = true
	S = data
	_zahlen_glaetten(S)
	migrate()
	tick()
	geladen = true
	return {"ok": true, "ships": S.ships.size()}


func _sicher_laden() -> void:
	if not geladen:
		laden(null)


# ---------------------------------------------------------------------------
# Interface for the UI
# ---------------------------------------------------------------------------

const READ_ONLY := ["config", "battles", "design/evaluate", "design/suggest", "ship/refit_options", "battle/report", "battle/replay"]


## Run an action. Result dictionary; on errors {"_fehler": message} and the game state stays unchanged.
## geaendert = true if the game state must be saved.
var geaendert := false


func handle(path: String, body = {}) -> Dictionary:
	_sicher_laden()
	if not (body is Dictionary):
		body = {}
	var routes := {
		"state": api_state, "config": api_config, "battles": api_battles,
		"design/evaluate": api_evaluate, "design/suggest": api_suggest, "design/save": api_design_save, "design/delete": api_design_delete,
		"build": api_build, "upgrade": api_upgrade, "research": api_research,
		"ship/rename": api_ship_rename, "ship/scrap": api_ship_scrap, "ship/refit_options": api_ship_refit_options,
		"ship/refit": api_ship_refit, "ship/reserve": api_ship_reserve,
		"missions/refresh": api_missions_refresh, "missions/stufe": api_missions_stufe,
		"battle/start": api_battle_start, "exercise": api_exercise, "battle/snapshot": api_battle_snapshot,
		"battle/resume": api_battle_resume, "battle/finish": api_battle_finish, "battle/abort": api_battle_abort,
		"battle/report": api_battle_report, "battle/replay": api_battle_replay,
		"dev": api_dev, "newgame": api_new_game,
	}
	if not routes.has(path):
		return {"_fehler": "Unbekannte Aktion: " + path}
	var light := path == "battle/snapshot"
	var vorher = null
	var ablage_vorher = null
	if not (path in READ_ONLY) and not light:
		vorher = S.duplicate(true)
		ablage_vorher = ablage.duplicate()
	_fehler = null
	var result: Dictionary = routes[path].call(body)
	if _fehler != null:
		var msg = _fehler
		_fehler = null
		if vorher != null:
			S = vorher
			ablage = ablage_vorher
		return {"_fehler": msg}
	if light:
		if result.get("persist"):
			geaendert = true
		return {"ok": true}
	if not (path in READ_ONLY):
		geaendert = true
	return result.duplicate(true)
