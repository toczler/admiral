class_name Gefecht
extends RefCounted
## 2D naval battle without drawing (port of battle.js): movement, visibility, fire control, ballistics,
## armour penetration, torpedoes, night, terrain, AI. Drawing, input and sound are in gefecht_ansicht.gd.
## Ships, shells etc. are dictionaries in the format of the browser snapshots (serialize/restore).

const T = preload("res://skripte/sprache.gd")

const KN := 0.5144
const MAP_W := 64000.0
const MAP_H := 42000.0
const DT := 0.1
const TORP_SPEED := 22.0
const TORP_RANGE := 9000.0
const TORP_RELOAD := 75.0
const TORP_DAMAGE := 380.0
const SPEEDS := [1, 2, 5, 10, 20]
const ORDERS := [[0, "b.stop"], [0.25, "¼"], [0.5, "½"], [0.75, "¾"], [1, "b.full"]]
const SMOKE_DURATION := 60.0
const SMOKE_COOLDOWN := 240.0
const SMOKE_LIFE := 150.0
const SMOKE_MAX := 2
const BATTLE_LIMIT := 120.0 * 60
const CONTACT_LOST := 180.0
const REC_DT := 3.0
const REC_MAX := 2500
const REC_SHOTS_MAX := 12000   # salvos kept for the replay
const LIGHT_RANGE := 6000.0
const FLARE_RADIUS := 3500.0
const FLARE_LIFE := 60.0
const FLARE_COOLDOWN := 90.0
const FLARE_RANGE := 12000.0
const NIGHT_AIM := 0.6
const COAST_DEPTH := 3500.0
const WITHDRAW_MAX := 12.0 * 60
const ZIGZAG_AMP := 0.6
const ZIGZAG_PERIOD := 150.0
const LAND_TIME := 300.0
const LAND_ZONE_X := 0.52
const MINE_PER_M := 1.0 / 4000
const MINE_DAMAGE := 300.0
const DEG := PI / 180
const SEC_ROUNDS := 200
const EFFECTIVE_RANGE := 0.75
const SAVE_RANGE := 0.55
const LOW_AMMO := 0.25
const SHIP_DEFAULTS := {
	"ammo": "auto", "dcMode": "auto", "dc": false, "water": 0, "leaks": 0, "smokeT": 0, "smokeCd": 0, "smokeLeft": SMOKE_MAX,
	"smokeDrop": 0, "lastAttacker": null, "torpAttack": null, "torpsLeft": null, "light": false, "lit": 0, "flareCd": 0,
	"tCross": null, "fireMode": "effective", "mainAmmo": null, "secAmmo": null, "ammoKg": 0,
}

var zufall: Callable
var mission: Dictionary
var battle_id
var weather: Dictionary
var fog := false
var night := false
var admiral = null
var adm_level := -1
var nation = null

var time := 0.0
var speed_idx := 2
var ships: Array = []
var shells: Array = []
var torps: Array = []
var log: Array = []
var last_known := {"player": {}, "enemy": {}}
var smoke: Array = []
var flares: Array = []
var groups := {}
var uid := 0
var visible := {"player": {}, "enemy": {}}
var last_contact := {}
var vis_t := 0.0
var step_no := 0
var selected := {}
var fx: Array = []
var toene: Array = []          # Sound events for the view: [kind, value, x, y]
var wind := {"x": 0.0, "y": 0.0}
var coast = null
var coast_phase := [0.0, 0.0]
var mines: Array = []
var land_zone = null
var landing_hold := false
var convoy_exit = null
var withdraw := false
var withdraw_at = null
var foe_start = null
var own_start = null
var limit_warned := false
var t_crossed := 0
var rec = null
var setup := false
var ended = null
var end_word = null
var ergebnis = null            # Payload for battle/finish after the end


func rnd() -> float:
	return float(zufall.call()) if zufall.is_valid() else randf()


func rand(a: float, b: float) -> float:
	return a + rnd() * (b - a)


func gauss() -> float:
	var u := 0.0
	var v := 0.0
	while u == 0.0:
		u = rnd()
	while v == 0.0:
		v = rnd()
	return sqrt(-2 * log(u)) * cos(2 * PI * v)


static func clampf_(v: float, a: float, b: float) -> float:
	return maxf(a, minf(b, v))


static func ang_diff(a: float, b: float) -> float:
	var d := fmod(a - b, 2 * PI)
	if d > PI:
		d -= 2 * PI
	if d < -PI:
		d += 2 * PI
	return d


## Math.hypot as in V8 (scaled, Kahan sum), so the result stays bit-identical
static func hypot(a: float, b: float) -> float:
	a = absf(a)
	b = absf(b)
	var m := maxf(a, b)
	if m == 0.0:
		return 0.0
	if is_inf(m):
		return INF
	# Kahan sum over two values: the correction term is always 0 after the first value
	var na := a / m
	var nb := b / m
	return sqrt(na * na + nb * nb) * m


static func jr(x: float) -> float:
	return floor(x + 0.5)


static func seeded_next(state: int) -> Array:
	return Rng.mulberry(state)


static func pen_belt(g: Dictionary, r: float) -> float:
	return g.pen0 * (1 - 0.6 * minf(1, r / g.range))


static func pen_deck(g: Dictionary, r: float) -> float:
	return g.pen0 * 0.28 * pow(minf(1, r / g.range), 1.5)


static func rounds_per_barrel(cal: float) -> int:
	return 100 if cal >= 280 else (150 if cal >= 200 else (200 if cal >= 120 else 220))


static func make_mods(tech, rank: float) -> Dictionary:
	var t := func(k): return float(tech.get(k, 0)) if (tech is Dictionary and tech.get(k) != null) else 0.0
	return {
		"acc": (1 + 0.08 * t.call("feuerleitung")) * (1 + 0.05 * rank),
		"pen": 1 + 0.05 * t.call("geschuetze"),
		"reload": (1 - 0.04 * t.call("geschuetze")) * (1 - 0.06 * rank),
		"armor": 1 + 0.06 * t.call("panzerstahl"),
		"torp": 1 + 0.12 * t.call("torpedos"),
		"optics": 1 + 0.08 * t.call("optik"),
	}


static func seg_dist(x: float, y: float, a: Dictionary, b: Dictionary) -> float:
	var dx: float = b.x - a.x
	var dy: float = b.y - a.y
	var den := dx * dx + dy * dy
	if den == 0:
		den = 1
	var t := maxf(0, minf(1, ((x - a.x) * dx + (y - a.y) * dy) / den))
	return hypot(x - a.x - t * dx, y - a.y - t * dy)


static func stable_sort(arr: Array, vor: Callable) -> Array:
	var a := arr.duplicate()
	for i in range(1, a.size()):
		var x = a[i]
		var j := i - 1
		while j >= 0 and vor.call(a[j], x) > 0:
			a[j + 1] = a[j]
			j -= 1
		a[j + 1] = x
	return a


static func fmt_t(t: float) -> String:
	return "%d:%02d" % [int(floor(t / 60)), int(floor(fmod(t, 60)))]


static func cal_name(c: float) -> String:
	return T.fmt_frei(c / 10.0) + " cm"


func tr_(k: String, p = null) -> String:
	return T.t(k, p)


## Effect for drawing; age = time - t0 (not counted up every step)
func _fx(d: Dictionary) -> void:
	d.t0 = time
	fx.append(d)


func ton(art: String, wert: float, x: float, y: float) -> void:
	toene.append([art, wert, x, y])


# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------

## data = payload of battle/start (or battle/resume with snapshot)
func _init(data: Dictionary, zufall_quelle: Callable = Callable()) -> void:
	zufall = zufall_quelle
	battle_id = data.get("battle_id")
	mission = data.mission
	weather = mission.get("weather") if mission.get("weather") is Dictionary else {"name": "Klar", "factor": 1}
	var snap = data.get("snapshot")
	fog = (not not snap.get("fog")) if snap is Dictionary else (not not data.get("fog"))
	night = not not mission.get("night")
	admiral = data.get("admiral")
	adm_level = int(admiral.level) if admiral is Dictionary else -1
	if night:
		fog = true
	build_terrain()
	if snap is Dictionary:
		restore(snap)
	else:
		time = 0.0
		speed_idx = 2
		var ranks := {}
		for s in data.ships:
			ranks[str(s.id)] = s.get("rank", 0)
		spawn(data.ships, "player", data.get("tech", {}), ranks)
		var en := []
		var er := {}
		for i in mission.enemies.size():
			var e: Dictionary = mission.enemies[i].duplicate()
			e.id = i
			e.hp = e.stats.hp
			en.append(e)
			er[str(i)] = mission.enemies[i].get("rank", 0)
		spawn(en, "enemy", mission.get("tech", {}), er)
		if mission.get("merchants") is Array and mission.merchants.size():
			var ml := []
			for i in mission.merchants.size():
				var m: Dictionary = mission.merchants[i].duplicate()
				m.id = "m%d" % i
				m.hp = m.stats.hp
				ml.append(m)
			spawn(ml, "player", {}, {})
		arrange_convoy()
		enemy_battle_line()
		spawn_batteries()
		setup_nation(data.get("nation"))
		setup_admiral()
		add_log(tr_("b.log.begin", {"title": mission.title, "region": mission.region_name if mission.get("region_name") else tr_("b.unknown"), "weather": weather.name}), "warn")
	wind = {"x": rand(-3, 3), "y": rand(-3, 3)}
	for s in ships:
		if s.side == "player" and not s.sunk and not s.merchant:
			selected[int(s.uid)] = true
			break
	update_visibility()
	if not (snap is Dictionary):
		setup = true


func start_half() -> float:
	if night:
		return 6000 + 4000 * weather.factor
	return 7000 + 11000 * weather.factor if fog else 18000.0


func spawn(list: Array, side: String, tech, ranks: Dictionary) -> void:
	var sorted := stable_sort(list, func(a, b): return b.stats.displacement - a.stats.displacement)
	var n := sorted.size()
	var half := start_half()
	for i in n:
		var src: Dictionary = sorted[i]
		var s: Dictionary = src.stats
		var offset := (i - (n - 1) / 2.0) * 1400
		var rank: float = ranks.get(str(src.id), 0) if ranks.get(str(src.id)) else 0.0
		var x := MAP_W / 2 + (-half if side == "player" else half) + rand(-300, 300)
		var y := MAP_H / 2 + offset + rand(-200, 200)
		var turrets := []
		for t in s.turrets:
			turrets.append({"pos": t.pos, "arc": t.arc, "disabled": false, "angle": PI if t.arc == "aft" else 0.0,
				"reload": rand(0, s.main.reload), "canFire": false})
		var sec_reload := rand(0, s.sec.reload) if s.get("sec") else 0.0
		var torp_reload := rand(10, 30)
		var think_t := rand(0, 1)
		var ai_side := 1 if rnd() < 0.5 else -1
		var hp_src = src.get("hp")
		var ship := {
			"uid": uid + 1, "id": src.id, "side": side, "name": src.name, "stats": s, "L": s.length, "B": s.beam,
			"rank": rank, "mods": make_mods(tech, rank), "x": x, "y": y,
			"heading": 0.0 if side == "player" else PI, "desired": 0.0 if side == "player" else PI,
			"v": s.speed * KN * 0.6, "order": 1, "hp": minf(hp_src if hp_src != null else s.hp, s.hp), "maxHp": s.hp,
			"auto": true, "follow": null, "waypoint": null, "target": null, "manualTarget": false, "aimTarget": null,
			"aim": 0.35, "engine": 1, "fire": 0, "firedT": 0, "sunk": false, "sunkAt": 0, "turrets": turrets,
			"secReload": sec_reload, "torpReload": torp_reload, "thinkT": think_t, "wake": [], "hits": 0, "dealt": 0, "kills": 0,
			"seen": false, "aiSide": ai_side,
		}
		uid += 1
		ship.merge(SHIP_DEFAULTS.duplicate(true), true)
		ship.merchant = not not s.get("merchant")
		ships.append(ship)


func landing_route() -> Dictionary:
	var to_coast := -1.0 if coast == "north" else 1.0
	var zx := MAP_W * LAND_ZONE_X
	var zone := {"x": zx, "y": coast_y(zx) - to_coast * 1500}
	var start := {"x": maxf(3000, MAP_W / 2 - start_half() + 2000), "y": MAP_H / 2 + to_coast * 7500}
	return {"start": start, "zone": zone}


func arrange_landing() -> void:
	var r := landing_route()
	var start: Dictionary = r.start
	var zone: Dictionary = r.zone
	var to_coast := -1.0 if coast == "north" else 1.0
	var list := ships.filter(func(s): return s.merchant and s.side == "player")
	var heading := atan2(zone.y - start.y, zone.x - start.x)
	land_zone = {"x": zone.x, "y": zone.y, "r": 900 + list.size() * 600}
	landing_hold = true
	for i in list.size():
		var s: Dictionary = list[i]
		var sx: float = zone.x + (i - (list.size() - 1) / 2.0) * 1200
		s.merge({"x": start.x - i * 900 * cos(heading), "y": start.y - i * 900 * sin(heading) + (i % 2) * 500 * to_coast,
			"heading": heading, "desired": heading, "v": s.stats.speed * KN, "auto": false,
			"landSpot": {"x": sx, "y": coast_y(sx) - to_coast * 1500}, "landT": null, "landed": false, "waiting": true}, true)


func arrange_convoy() -> void:
	var type = mission.get("convoy")
	if not type:
		return
	if type == "landing":
		if coast:
			arrange_landing()
		return
	var side := "player" if type == "escort" else "enemy"
	var cx := MAP_W * 0.3 if type == "escort" else MAP_W * 0.62
	var dir := -1.0 if type == "escort" else 1.0
	var start_y := MAP_H / 2 - dir * 8000
	var exit_y := MAP_H / 2 + dir * 8000
	var heading := -PI / 2 if dir < 0 else PI / 2
	convoy_exit = {"x": cx, "y": exit_y, "side": side}
	var i := 0
	for s in ships:
		if s.merchant:
			s.merge({"x": cx + (i % 2) * 700, "y": start_y - dir * i * 900, "heading": heading, "desired": heading,
				"v": s.stats.speed * KN, "auto": false, "exit": {"x": cx, "y": exit_y}}, true)
			i += 1
	i = 0
	for s in ships:
		if s.side == side and not s.merchant:
			s.merge({"x": cx + (3000 if type == "escort" else -3000) + (i % 2) * 800,
				"y": start_y - dir * (i * 1300 + 500), "heading": heading, "desired": heading}, true)
			i += 1


func gone(s: Dictionary) -> bool:
	return s.sunk or s.get("escaped", false) or s.get("landed", false)


func enemy_battle_line() -> void:
	var line := ships.filter(func(s): return s.side == "enemy" and not s.merchant and s.stats.hull != "dd")
	line = stable_sort(line, func(a, b): return b.stats.displacement - a.stats.displacement)
	if line.size() < 2:
		return
	line[0].follow = null
	for i in range(1, line.size()):
		line[i].merge({"follow": line[i - 1].uid, "slot": null, "auto": false}, true)
	snap_formation(true)


func setup_admiral() -> void:
	var own := ships.filter(func(s): return s.side == "player" and not s.merchant)
	if admiral == null or own.is_empty():
		return
	var best: Dictionary = own[0]
	for s in own:
		if s.stats.displacement > best.stats.displacement:
			best = s
	best.flag = true
	var lvl := maxi(0, adm_level)
	for s in own:
		s.mods.acc *= 1 + 0.04 * lvl
		s.mods.reload *= 1 - 0.03 * lvl


func setup_nation(n) -> void:
	if not (n is Dictionary):
		return
	nation = n
	for s in ships:
		if s.merchant or s.get("fixed"):
			continue
		var t = n if s.side == "player" else n.get("enemy")
		if not (t is Dictionary):
			continue
		for k in ["armor", "acc", "reload", "torp", "optics"]:
			s.mods[k] *= float(t.get(k)) if t.get(k) else 1.0
		s.magazine = float(t.get("magazine")) if t.get("magazine") else 1.0


# ---------------------------------------------------------------------------
# Replay: recording
# ---------------------------------------------------------------------------

func start_recording() -> void:
	var st := serialize()
	st.erase("rec")
	st.log = []
	rec = {"v": 1, "dt": REC_DT, "start": JSON.parse_string(JSON.stringify(st)), "frames": [], "shots": [], "nextT": time}
	record_frame()


func record_frame() -> void:
	if rec == null or rec.frames.size() >= REC_MAX:
		return
	var sl := []
	for s in ships:
		sl.append([jr(s.x), jr(s.y), jr(s.heading * 100), jr(s.hp),
			(1 if s.sunk else 0) | (2 if s.get("escaped") else 0) | (4 if s.firedT > 20 - REC_DT else 0) | (8 if s.fire > 0 else 0) | (16 if s.light else 0)])
	var f := {"t": jr(time * 10) / 10.0, "s": sl}
	if smoke.size():
		f.sm = smoke.map(func(c): return [jr(c.x), jr(c.y), jr(c.t), c.life])
	if flares.size():
		f.fl = flares.map(func(c): return [jr(c.x), jr(c.y), jr(c.t), c.life])
	if torps.size():
		f.tp = torps.map(func(t): return [jr(t.x), jr(t.y), jr(t.h * 100), 1 if t.side == "player" else 0, jr(t.left)])
	rec.frames.append(f)
	rec.nextT = time + rec.dt


## A salvo for the replay: [t, x0, y0, shell speed, flags, calibre, x1, y1, x2, y2, …]
## flags: 1 = big, 2 = HE, 4 = player. Reads only finished shells, so the simulation stays the same.
func _record_salvo(ox: float, oy: float, g: Dictionary, ammo: String, side: String, barrels: int) -> void:
	if rec == null or not rec.has("shots") or rec.shots.size() >= REC_SHOTS_MAX:
		return
	var z := [jr(time * 10) / 10.0, jr(ox), jr(oy), jr(g.velocity * 0.6),
		(1 if g.cal >= 200 else 0) | (2 if ammo == "he" else 0) | (4 if side == "player" else 0), jr(g.cal)]
	for sh in shells.slice(shells.size() - barrels):
		z.append(jr(sh.x1))
		z.append(jr(sh.y1))
	rec.shots.append(z)


func finish_recording():
	if rec == null:
		return null
	rec.nextT = 0
	record_frame()
	var out: Dictionary = rec.duplicate()
	out.erase("nextT")
	var l := []
	var rev := log.duplicate()
	rev.reverse()
	for e in rev.slice(maxi(0, rev.size() - 400)):
		l.append({"t": jr(e.t), "text": e.text, "cls": e.cls if e.get("cls") else ""})
	out.log = l
	return out


# ---------------------------------------------------------------------------
# Night
# ---------------------------------------------------------------------------

func is_lit(s: Dictionary) -> bool:
	if not night:
		return true
	if s.lit > time:
		return true
	for f in flares:
		if f.t > 3 and hypot(f.x - s.x, f.y - s.y) < FLARE_RADIUS:
			return true
	return false


func can_flare(s: Dictionary) -> bool:
	return night and not s.merchant and s.stats.hull != "dd"


func night_step(dt: float) -> void:
	flares = _altern(flares, dt)
	for s in ships:
		if s.flareCd > 0:
			s.flareCd -= dt
		if not s.light or gone(s):
			continue
		var t = by_uid(s.target) if s.target != null else null
		if t != null and hypot(t.x - s.x, t.y - s.y) <= LIGHT_RANGE:
			t.lit = time + 0.5


func fire_flare(s: Dictionary, x: float, y: float) -> bool:
	if not can_flare(s) or s.flareCd > 0 or gone(s):
		return false
	var d := hypot(x - s.x, y - s.y)
	var k := FLARE_RANGE / d if d > FLARE_RANGE else 1.0
	flares.append({"x": s.x + (x - s.x) * k, "y": s.y + (y - s.y) * k, "t": 0, "life": FLARE_LIFE, "side": s.side})
	s.flareCd = FLARE_COOLDOWN
	s.firedT = 20
	_fx({"type": "flash", "x": s.x, "y": s.y, "t": 0, "life": 0.6, "size": 120})
	ton("gun", 120, s.x, s.y)
	if s.side == "player":
		add_log(tr_("b.log.flare", {"name": s.name}), "")
	else:
		var f: Dictionary = flares[flares.size() - 1]
		var over = null
		for o in alive("player"):
			if hypot(o.x - f.x, o.y - f.y) < FLARE_RADIUS:
				over = o
				break
		if over != null or can_see("player", s):
			add_log("✨ " + (tr_("b.log.enemyflare.over", {"name": over.name}) if over != null else tr_("b.log.enemyflare")), "warn")
	return true


func _known_sorted(side: String, filt: Callable):
	var best = null
	for k in last_known[side].values():
		if filt.call(k) and (best == null or k.t > best.t):
			best = k
	return best


func flare_point(s: Dictionary) -> Dictionary:
	var t = by_uid(s.target) if s.target != null else null
	if t != null:
		var k = last_known[s.side].get(str(t.uid))
		if can_see(s.side, t):
			return {"x": t.x, "y": t.y}
		if k != null:
			return k
	var known = _known_sorted(s.side, func(k): return hypot(k.x - s.x, k.y - s.y) < FLARE_RANGE * 1.3)
	return known if known != null else {"x": s.x + cos(s.heading) * 8000, "y": s.y + sin(s.heading) * 8000}


func ai_night(s: Dictionary, target) -> void:
	if s.merchant or s.stats.hull == "dd":
		s.light = false
		return
	var vis: bool = target != null and can_see(s.side, target)
	var dist := hypot(target.x - s.x, target.y - s.y) if vis else INF
	var was_on: bool = s.light
	s.light = dist <= LIGHT_RANGE
	if s.light and not was_on and s.side == "enemy" and can_see("player", s):
		add_log("🔦 " + tr_("b.log.enemylight", {"name": s.name}), "warn")
	if vis and s.flareCd <= 0 and dist > LIGHT_RANGE and dist <= FLARE_RANGE and not is_lit(target):
		fire_flare(s, target.x, target.y)
		return
	if not vis and s.flareCd <= 0:
		var known = _known_sorted(s.side, func(k): return time - k.t < 90 and hypot(k.x - s.x, k.y - s.y) < FLARE_RANGE)
		if known != null:
			fire_flare(s, known.x, known.y)


# ---------------------------------------------------------------------------
# Terrain
# ---------------------------------------------------------------------------

func build_terrain() -> void:
	var ter: Dictionary = mission.get("terrain") if mission.get("terrain") is Dictionary else {}
	var st := [int(ter.get("seed")) if ter.get("seed") else 1]
	var r_ := func() -> float:
		var r := Rng.mulberry(st[0])
		st[0] = r[0]
		return r[1]
	coast = ter.get("coast") if ter.get("coast") else null
	coast_phase = [r_.call() * 10, r_.call() * 10]
	mines = []
	var half := start_half()
	var starts := [MAP_W / 2 - half, MAP_W / 2 + half]
	var cv = mission.get("convoy")
	var convoy_x = MAP_W * 0.3 if cv == "escort" else (MAP_W * 0.62 if cv == "raid" else null)
	var route = landing_route() if (cv == "landing" and coast) else null
	var i := 0
	var tries := 0
	var nm := int(ter.get("mines")) if ter.get("mines") else 0
	while i < nm and tries < 200:
		tries += 1
		var r: float = 1500 + r_.call() * 1300
		var x: float = MAP_W * (0.3 + r_.call() * 0.42)
		var y: float = 5500 + r + r_.call() * (MAP_H - 11000 - 2 * r)
		var bad := false
		for sx in starts:
			if absf(sx - x) < r + 3000:
				bad = true
		if bad:
			continue
		if convoy_x != null and absf(convoy_x - x) < r + 2500:
			continue
		if route != null and seg_dist(x, y, route.start, route.zone) < r + 3000:
			continue
		if on_land(x, y, r + 1500):
			continue
		for m in mines:
			if hypot(m.x - x, m.y - y) < m.r + r + 1500:
				bad = true
		if bad:
			continue
		mines.append({"x": x, "y": y, "r": r})
		i += 1


func coast_y(x: float) -> float:
	var d := COAST_DEPTH + 450 * sin(x / 5200 + coast_phase[0]) + 250 * sin(x / 1700 + coast_phase[1])
	return d if coast == "north" else MAP_H - d


func on_land(x: float, y: float, margin: float = 0) -> bool:
	if not coast:
		return false
	var c := coast_y(x)
	return y < c + margin if coast == "north" else y > c - margin


func coast_dist(x: float, y: float) -> float:
	if not coast:
		return INF
	var c := coast_y(x)
	return y - c if coast == "north" else c - y


func spawn_batteries() -> void:
	var list: Array = mission.terrain.batteries if (mission.get("terrain") is Dictionary and mission.terrain.get("batteries") is Array) else []
	if list.is_empty() or not coast:
		return
	var src := []
	var rk := {}
	for i in list.size():
		var b: Dictionary = list[i].duplicate()
		b.id = "k%d" % i
		b.hp = b.stats.hp
		src.append(b)
		rk[b.id] = b.get("rank", 0)
	var before := ships.size()
	spawn(src, "enemy", mission.get("tech", {}), rk)
	var to_sea := PI / 2 if coast == "north" else -PI / 2
	for i in range(before, ships.size()):
		var s: Dictionary = ships[i]
		var k := i - before
		var x := MAP_W * (0.48 + 0.27 * (k + 0.5) / list.size())
		var y := coast_y(x) + (-150 if coast == "north" else 150)
		s.merge({"x": x, "y": y, "heading": to_sea, "desired": to_sea, "v": 0, "order": 0, "auto": false, "fixed": true}, true)
		for t in s.turrets:
			t.angle = 0


func mine_at(x: float, y: float):
	for m in mines:
		if hypot(m.x - x, m.y - y) < m.r:
			return m
	return null


func avoid_mines(s: Dictionary) -> void:
	if mines.is_empty():
		return
	var look: float = 2000 + s.v * 90
	for m in mines:
		var dx: float = m.x - s.x
		var dy: float = m.y - s.y
		var d := hypot(dx, dy)
		if s.waypoint != null and not s.tCross and hypot(s.waypoint.x - m.x, s.waypoint.y - m.y) < m.r:
			continue
		if d < m.r:
			var out := atan2(-dy, -dx)
			var opts := [out, out + PI / 4, out - PI / 4]
			var best: float = opts[0]
			for b in opts.slice(1):
				if absf(ang_diff(b, s.heading)) < absf(ang_diff(best, s.heading)):
					best = b
			s.desired = best
			return
		if d > m.r + look:
			continue
		var R: float = m.r + 900
		var ux := cos(s.desired)
		var uy := sin(s.desired)
		if dx * ux + dy * uy < 0 or absf(dx * uy - dy * ux) >= R:
			continue
		var to_c := atan2(dy, dx)
		var off := asin(minf(1, R / d))
		var a := to_c + off
		var b := to_c - off
		s.desired = a if absf(ang_diff(a, s.desired)) < absf(ang_diff(b, s.desired)) else b


func mine_strike(s: Dictionary, dist: float) -> void:
	if mines.is_empty() or s.sunk or mine_at(s.x, s.y) == null:
		return
	if rnd() >= dist * MINE_PER_M:
		return
	var dmg: float = MINE_DAMAGE * rand(0.8, 1.2) * (1 - minf(s.stats.belt * s.mods.armor, 400) / 400 * 0.35)
	s.leaks += 2
	s.engine = maxf(0.4, s.engine * 0.9)
	_fx({"type": "boom", "x": s.x, "y": s.y, "t": 0, "life": 2.5, "size": 250})
	ton("explosion", 0.6, s.x, s.y)
	add_log("💥 " + tr_("b.log.mine", {"name": s.name, "dmg": T.fmt(dmg)}), "bad" if s.side == "player" else "good")
	damage(s, dmg, null)


# ---------------------------------------------------------------------------
# Snapshot
# ---------------------------------------------------------------------------

func serialize() -> Dictionary:
	var sl := []
	for s in ships:
		var c: Dictionary = s.duplicate(true)
		c.wake = []
		sl.append(c)
	return {
		"v": 1, "time": time, "uid": uid, "speedIdx": speed_idx, "fog": fog,
		"ships": sl, "shells": shells.duplicate(true), "torps": torps.duplicate(true), "log": log.slice(0, 200), "lastKnown": last_known.duplicate(true),
		"smoke": smoke.duplicate(true), "groups": groups.duplicate(true), "withdraw": withdraw, "withdrawAt": withdraw_at, "flares": flares.duplicate(true),
		"foeStart": foe_start, "ownStart": own_start, "lastContact": last_contact.duplicate(), "limitWarned": limit_warned, "landingHold": landing_hold,
		"rec": rec.duplicate(true) if rec != null else null,
	}


func restore(snap: Dictionary) -> void:
	_nach_uid.clear()
	time = float(snap.time)
	uid = int(snap.uid)
	speed_idx = int(snap.get("speedIdx", 2)) if snap.get("speedIdx") != null else 2
	ships = snap.ships
	shells = snap.get("shells", []) if snap.get("shells") else []
	torps = snap.get("torps", []) if snap.get("torps") else []
	log = snap.get("log", []) if snap.get("log") else []
	last_known = snap.lastKnown if snap.get("lastKnown") else {"player": {}, "enemy": {}}
	smoke = snap.get("smoke", []) if snap.get("smoke") else []
	groups = snap.get("groups", {}) if snap.get("groups") else {}
	withdraw = not not snap.get("withdraw")
	withdraw_at = snap.get("withdrawAt") if snap.get("withdrawAt") != null else (snap.time if withdraw else null)
	flares = snap.get("flares", []) if snap.get("flares") else []
	for s in ships:
		s.uid = int(s.uid)
		if s.get("follow") != null:
			s.follow = int(s.follow)
		if s.get("target") != null:
			s.target = int(s.target)
	if snap.get("foeStart") != null:
		foe_start = snap.foeStart
	else:
		foe_start = 0.0
		for s in ships:
			if s.side == "enemy" and not s.merchant and not s.get("fixed"):
				foe_start += s.stats.displacement
	if snap.get("ownStart") != null:
		own_start = snap.ownStart
	else:
		own_start = 0.0
		for s in ships:
			if s.side == "player" and not s.merchant:
				own_start += s.stats.displacement
	last_contact = snap.get("lastContact", {}) if snap.get("lastContact") else {}
	limit_warned = not not snap.get("limitWarned")
	landing_hold = not not snap.get("landingHold")
	if mission.get("convoy") == "landing" and coast:
		var r := landing_route()
		var n := 0
		for s in ships:
			if s.get("landSpot"):
				n += 1
		land_zone = {"x": r.zone.x, "y": r.zone.y, "r": 900 + n * 600}
	rec = snap.get("rec")
	for s in ships:
		for k in SHIP_DEFAULTS:
			if not s.has(k):
				s[k] = SHIP_DEFAULTS[k]
		if not s.has("wake") or s.wake == null:
			s.wake = []
	add_log(tr_("b.log.resumed"), "warn")


# ---------------------------------------------------------------------------
# Orders
# ---------------------------------------------------------------------------

func start_distance() -> float:
	var best := INF
	for a in alive("player"):
		for b in alive("enemy"):
			if not b.get("fixed"):
				best = minf(best, hypot(a.x - b.x, a.y - b.y))
	return 0.0 if best == INF else best


func start_fight() -> void:
	if not setup:
		return
	foe_start = strength("enemy")
	own_start = strength("player")
	start_recording()
	setup = false
	add_log(tr_("b.log.fire"), "warn")


func own_selected() -> Array:
	return ships.filter(func(s): return selected.has(int(s.uid)) and s.side == "player" and not gone(s) and not s.merchant)


## Course order to world point w or target order (hit = enemy ship)
func order(w: Vector2, hit = null) -> void:
	var own := own_selected()
	if own.is_empty() or ended:
		return
	if hit != null and hit.side == "enemy":
		for s in own:
			s.target = hit.uid
			s.manualTarget = true
		add_log(tr_("b.log.target", {"name": hit.name}), "")
		ton("click", 0, 0, 0)
		return
	var ids := {}
	for s in own:
		ids[int(s.uid)] = true
	var movers := own.filter(func(s): return not (s.follow != null and ids.has(int(s.follow))))
	var cx := 0.0
	var cy := 0.0
	for s in movers:
		cx += s.x
		cy += s.y
	cx /= movers.size()
	cy /= movers.size()
	for s in movers:
		var wx: float = w.x + (s.x - cx) * 0.6 if movers.size() > 1 else w.x
		var wy: float = w.y + (s.y - cy) * 0.6 if movers.size() > 1 else w.y
		var y := clampf_(wy, 500, MAP_H - 500)
		if on_land(wx, y, 600):
			y = coast_y(wx) + (700 if coast == "north" else -700)
		s.waypoint = {"x": clampf_(wx, 500, MAP_W - 500), "y": y}
		s.auto = false
		s.follow = null
		s.torpAttack = null
		s.tCross = null
	if mine_at(w.x, w.y) != null:
		add_log(tr_("b.log.minecourse"), "warn")
	snap_heading(movers)
	_fx({"type": "marker", "x": w.x, "y": w.y, "t": 0, "life": 1.2})
	ton("click", 0, 0, 0)


func order_torpedo_attack(own: Array) -> void:
	var boats := own.filter(func(s): return s.stats.torps > 0 and torps_left(s) > 0)
	if boats.is_empty():
		var any := false
		for s in own:
			if s.stats.torps > 0:
				any = true
		add_log(tr_("b.torp.empty" if any else "b.torp.none"), "warn")
		return
	var ordered := 0
	var first = null
	for s in boats:
		var t = by_uid(s.target) if s.target != null else null
		if t == null or t.side == s.side or t.get("fixed"):
			continue
		s.torpAttack = t.uid
		s.follow = null
		s.waypoint = null
		ordered += 1
		if first == null:
			first = t
	if not ordered:
		add_log(tr_("b.torp.target", {"how": tr_("b.torp.target.mouse")}), "warn")
	else:
		add_log(tr_("b.log.torpattack", {"ships": tr_("b.nships" if ordered > 1 else "b.oneship", {"n": ordered}), "name": first.name if first != null else tr_("b.target")}), "")
		ton("click", 0, 0, 0)


func _groesster(own: Array) -> Dictionary:
	return stable_sort(own, func(a, b): return b.stats.displacement - a.stats.displacement)[0]


func form_line(own: Array) -> void:
	if own.size() < 2:
		return
	var lead := _groesster(own)
	var rest := own.filter(func(s): return s != lead)
	rest = stable_sort(rest, func(a, b): return hypot(a.x - lead.x, a.y - lead.y) - hypot(b.x - lead.x, b.y - lead.y))
	lead.follow = null
	lead.slot = null
	var prev := lead
	for s in rest:
		s.follow = prev.uid
		s.slot = null
		s.auto = false
		s.waypoint = null
		s.torpAttack = null
		prev = s
	add_log(tr_("b.log.line", {"name": lead.name}), "")
	snap_formation()


func formation_of(own: Array):
	if own.size() < 2:
		return null
	var uids := {}
	for s in own:
		uids[int(s.uid)] = true
	var followers := own.filter(func(s): return s.follow != null)
	if followers.size() != own.size() - 1:
		return null
	for s in followers:
		if not uids.has(int(s.follow)):
			return null
	if followers.all(func(s): return not s.get("slot")):
		return "line"
	if followers.all(func(s): return s.get("slot") and s.slot.along == 0):
		return "abreast"
	return null


func order_t_cross(own: Array) -> void:
	var sh := own.filter(func(s): return not s.merchant and not s.get("fixed"))
	if sh.is_empty():
		return
	var geo = t_geometry(sh[0].side)
	if geo == null:
		add_log(tr_("b.tcross.nofoe"), "warn")
		return
	if sh.size() > 1:
		form_line(sh)
	var lead := _groesster(sh)
	for s in sh:
		s.tCross = null
	lead.merge({"auto": false, "waypoint": null, "torpAttack": null, "order": 1,
		"tCross": {"phase": "cross" if setup else "approach", "seen": time, "done": false}}, true)
	if setup:
		var sg := signf((lead.x - geo.px) * geo.nx + (lead.y - geo.py) * geo.ny)
		if sg == 0:
			sg = 1
		lead.tCross.side = sg
		lead.heading = atan2(-geo.ny * sg, -geo.nx * sg)
		lead.desired = lead.heading
		lead.wake = []
		snap_formation()
	add_log(tr_("b.log.tstart", {"name": lead.name}), "")
	ton("click", 0, 0, 0)


func t_geometry(side: String, from = null):
	var foes := alive(foe_side(side)).filter(func(f): return not f.get("fixed") and not f.merchant and (setup or can_see(side, f)))
	if foes.is_empty():
		return null
	var ss := 0.0
	var cs := 0.0
	for f in foes:
		ss += sin(f.heading)
		cs += cos(f.heading)
	var h := atan2(ss, cs)
	var ux := cos(h)
	var uy := sin(h)
	var head: Dictionary = foes[0]
	for f in foes.slice(1):
		if f.x * ux + f.y * uy > head.x * ux + head.y * uy:
			head = f
	var ref = from
	if ref == null:
		for s in alive(side):
			if not s.merchant and not s.get("fixed"):
				ref = s
				break
	if ref == null:
		ref = head
	var ahead := clampf_(hypot(head.x - ref.x, head.y - ref.y) * 0.45, 5000, 11000)
	return {"h": h, "ux": ux, "uy": uy, "nx": -uy, "ny": ux, "head": head, "px": head.x + ux * ahead, "py": head.y + uy * ahead}


func t_cross_step(s: Dictionary) -> void:
	var c: Dictionary = s.tCross
	if s.follow != null or setup:
		return
	var geo = t_geometry(s.side, s)
	if geo == null:
		if time - c.seen > 60:
			end_t_cross(s, "b.log.tlost")
		return
	c.seen = time
	var px: float = geo.px
	var py: float = geo.py
	var nx: float = geo.nx
	var ny: float = geo.ny
	var ux: float = geo.ux
	var uy: float = geo.uy
	var head: Dictionary = geo.head
	if c.get("side") == null:
		var sg := signf((s.x - px) * nx + (s.y - py) * ny)
		c.side = sg if sg != 0 else 1.0
	var lateral: float = ((s.x - px) * nx + (s.y - py) * ny) * c.side
	var point := func(k: float) -> Dictionary:
		var x := clampf_(px + nx * c.side * k, 1500, MAP_W - 1500)
		var y := clampf_(py + ny * c.side * k, 1500, MAP_H - 1500)
		if on_land(x, y, 600):
			y = coast_y(x) + (1500 if coast == "north" else -1500)
		for m in mines:
			var d := hypot(x - m.x, y - m.y)
			if d < m.r + 800:
				var f: float = (m.r + 800) / (d if d != 0 else 1.0)
				x = m.x + (x - m.x) * f
				y = m.y + (y - m.y) * f
		return {"x": x, "y": y}
	if c.phase == "approach":
		var entry: Dictionary = point.call(5000)
		if hypot(entry.x - s.x, entry.y - s.y) < 2500 or (lateral < 5000 and (s.x - head.x) * ux + (s.y - head.y) * uy > 4000):
			c.phase = "cross"
		else:
			s.waypoint = entry
	if c.phase == "cross":
		s.waypoint = point.call(-8000)
		var rel := absf(ang_diff(s.heading, geo.h))
		var front: bool = (s.x - head.x) * ux + (s.y - head.y) * uy > 0
		if not c.done and rel > 60 * DEG and rel < 120 * DEG and front and hypot(head.x - s.x, head.y - s.y) < minf(s.stats.main.range, 22000):
			c.done = true
			t_crossed += 1
			add_log("⊥ " + tr_("b.log.tcrossed"), "good")
		if lateral < -6000:
			end_t_cross(s, "b.log.tdone")


func end_t_cross(s: Dictionary, key: String) -> void:
	s.tCross = null
	s.waypoint = null
	s.auto = true
	add_log(tr_(key, {"name": s.name}), "")


func snap_formation(force: bool = false) -> void:
	if not setup and not force:
		return
	for _pass in ships.size():
		for s in ships:
			if s.follow == null or gone(s):
				continue
			var lead = by_uid(s.follow)
			if lead == null:
				continue
			var slot: Dictionary = s.slot if s.get("slot") else {"along": -(lead.L / 2 + s.L / 2 + 500), "across": 0}
			var cx := cos(lead.heading)
			var cy := sin(lead.heading)
			s.x = clampf_(lead.x + cx * slot.along - cy * slot.across, 500, MAP_W - 500)
			s.y = clampf_(lead.y + cy * slot.along + cx * slot.across, 500, MAP_H - 500)
			s.heading = lead.heading
			s.desired = lead.heading
			s.v = lead.v
			s.wake = []


func snap_heading(list: Array) -> void:
	if not setup:
		return
	for s in list:
		if s.waypoint == null:
			continue
		s.heading = atan2(s.waypoint.y - s.y, s.waypoint.x - s.x)
		s.desired = s.heading
		s.wake = []
	snap_formation()


func form_abreast(own: Array) -> void:
	if own.size() < 2:
		return
	var lead := _groesster(own)
	var px := -sin(lead.heading)
	var py := cos(lead.heading)
	var rest := own.filter(func(s): return s != lead)
	rest = stable_sort(rest, func(a, b): return ((a.x - lead.x) * px + (a.y - lead.y) * py) - ((b.x - lead.x) * px + (b.y - lead.y) * py))
	lead.follow = null
	lead.slot = null
	var spacing := 900.0
	var h := rest.size() / 2
	var left := rest.slice(0, h)
	left.reverse()
	var right := rest.slice(h)
	for i in left.size():
		left[i].merge({"follow": lead.uid, "slot": {"along": 0, "across": -(i + 1) * spacing}}, true)
	for i in right.size():
		right[i].merge({"follow": lead.uid, "slot": {"along": 0, "across": (i + 1) * spacing}}, true)
	for s in rest:
		s.merge({"auto": false, "waypoint": null, "torpAttack": null}, true)
	add_log(tr_("b.log.abreast", {"name": lead.name}), "")
	snap_formation()


## Orders from the sidebar (o like data-o in the browser, v = data-v)
func befehl(o: String, v = null) -> void:
	var own := own_selected()
	if o in ["auto", "turn", "line", "abreast", "break", "torp", "tcancel"]:
		for s in own:
			s.tCross = null
		if o == "tcancel":
			add_log(tr_("b.log.tcancel"), "")
	match o:
		"tcross": order_t_cross(own)
		"landhold":
			landing_hold = not landing_hold
			add_log(tr_("b.log.landhold" if landing_hold else "b.log.landgo"), "warn")
		"speed":
			for s in own:
				s.order = float(v)
		"auto":
			var on := not own.all(func(s): return s.auto)
			for s in own:
				if s.follow == null:
					s.auto = on
					if on:
						s.waypoint = null
						s.zigManual = false
		"freetarget":
			for s in own:
				s.manualTarget = false
		"zigzag":
			var on := not own.all(func(s): return s.get("zigzag", false))
			for s in own:
				s.zigzag = on
				s.zigManual = true
			add_log(tr_("b.log.zigzag.on" if on else "b.log.zigzag.off", {"n": own.size()}), "")
		"turn":
			var d := float(v) * DEG
			for s in own:
				if s.follow != null:
					continue
				s.auto = false
				s.waypoint = null
				s.desired = s.heading + d
				if setup:
					s.heading = s.desired
			snap_formation()
		"ammo":
			for s in own:
				s.ammo = v
		"dc":
			for s in own:
				s.dcMode = v
		"fire":
			for s in own:
				s.fireMode = v
		"smoke":
			var laid := own.filter(func(s): return lay_smoke(s))
			if laid.is_empty():
				add_log(tr_("b.smoke.none"), "warn")
		"torp": order_torpedo_attack(own)
		"light": toggle_light(own)
		"flare": order_flares(own)
		"torpcancel":
			for s in own:
				s.torpAttack = null
		"line": form_line(own)
		"abreast": form_abreast(own)
		"break":
			for s in own:
				s.follow = null
			for s in ships:
				if s.follow != null and own.any(func(x): return int(x.uid) == int(s.follow)):
					s.follow = null
			add_log(tr_("b.log.break"), "")


func toggle_light(own: Array) -> void:
	if not night or own.is_empty():
		return
	var on := not own.all(func(s): return s.light)
	for s in own:
		s.light = on
		s.lightManual = true
	var names := []
	for s in own:
		names.append(s.name)
	add_log(tr_("b.log.lighton", {"list": ", ".join(names)}) if on else tr_("b.log.lightoff"), "")


func order_flares(own: Array) -> void:
	var fired := 0
	for s in own:
		if can_flare(s) and s.flareCd <= 0:
			var p := flare_point(s)
			if fire_flare(s, p.x, p.y):
				fired += 1
	if not fired:
		add_log(tr_("b.flare.none"), "warn")


func save_group(n: int) -> void:
	var own := own_selected()
	if own.is_empty():
		add_log(tr_("b.group.select"), "warn")
		return
	groups[str(n)] = own.map(func(s): return s.uid)
	add_log(tr_("b.log.groupsaved", {"n": n, "list": ", ".join(own.map(func(s): return s.name))}), "")


func group_ships(n: int) -> Array:
	var out := []
	for u in groups.get(str(n), []):
		var s = by_uid(u)
		if s != null:
			out.append(s)
	return out


# ---------------------------------------------------------------------------
# Main loop
# ---------------------------------------------------------------------------

func alive(side = null) -> Array:
	var out := []
	for s in ships:
		if not (s.sunk or s.get("escaped", false) or s.get("landed", false)) and (side == null or s.side == side):
			out.append(s)
	return out


var _nach_uid := {}


func _uid_tabelle() -> Dictionary:
	if _nach_uid.size() != ships.size():
		_nach_uid.clear()
		for s in ships:
			if not _nach_uid.has(int(s.uid)):
				_nach_uid[int(s.uid)] = s
	return _nach_uid


func by_uid(u):
	if u == null:
		return null
	var s = _uid_tabelle().get(int(u))
	if s == null or gone(s):
		return null
	return s


func any_uid(u):
	if u == null:
		return null
	return _uid_tabelle().get(int(u))


func foe_side(side: String) -> String:
	return "enemy" if side == "player" else "player"


func can_see(side: String, ship: Dictionary) -> bool:
	return visible[side].has(int(ship.uid))


## Simulate real time real (s) at game speed
func vorlauf(sim: float) -> void:
	while sim > 1e-6:
		var h := minf(DT, sim)
		step(h)
		sim -= h
		if ended:
			break


func step(dt: float) -> void:
	time += dt
	if rec != null and time >= rec.nextT:
		record_frame()
	vis_t -= dt
	if vis_t <= 0:
		update_visibility()
		check_withdrawal()
		vis_t = 1
	step_no += 1
	var order_list: Array = ships
	if step_no % 2 == 0:
		order_list = ships.duplicate()
		order_list.reverse()
	for s in order_list:
		if gone(s):
			continue
		s.thinkT -= dt
		if s.thinkT <= 0:
			think(s)
			s.thinkT = 1
		if s.firedT > 0:
			s.firedT -= dt
		if s.tCross:
			t_cross_step(s)
		if not s.get("fixed"):
			steer(s, dt)
		guns(s, dt)
		if not s.get("fixed"):
			torpedoes(s, dt)
		systems(s, dt)
	smoke = _altern(smoke, dt)
	if night:
		night_step(dt)
	update_shells(dt)
	update_torps(dt)
	if step_no % 10 == 0:
		fx = fx.filter(func(f): return time - f.t0 < f.life)
	check_end()


## Advance time and remove expired items (like filter, without a lambda)
static func _altern(liste: Array, dt: float) -> Array:
	var out := []
	for e in liste:
		e.t += dt
		if e.t < e.life:
			out.append(e)
	return out


# ---------------------------------------------------------------------------
# Ship systems
# ---------------------------------------------------------------------------

func systems(s: Dictionary, dt: float) -> void:
	if s.dcMode == "on":
		s.dc = true
	elif s.dcMode == "off":
		s.dc = false
	elif not s.dc and (s.water > 15 or s.leaks >= 2 or (s.fire > 0 and s.hp < s.maxHp * 0.6)):
		s.dc = true
	elif s.dc and s.water < 3 and s.leaks == 0 and s.fire <= 0:
		s.dc = false
	if s.fire > 0:
		s.fire -= dt * (3 if s.dc else 1)
		damage(s, s.maxHp * 0.0007 * dt, null)
	if s.get("fixed"):
		return
	if s.leaks > 0 or s.water > 0:
		var rate := 0.35 * pow(5000 / s.stats.displacement, 0.3)
		s.water = maxf(0, s.water + s.leaks * rate * dt - (0.15 if s.dc else 0.03) * dt)
		if s.leaks > 0 and rnd() < dt / (20 if s.dc else 90):
			s.leaks -= 1
		if s.water >= 100 and not s.sunk:
			add_log(tr_("b.log.capsize", {"name": s.name}), "bad" if s.side == "player" else "good")
			damage(s, s.hp + 1, null)
	if s.get("puffT") == null:
		s.puffT = rand(0, 1.5)
	s.puffT -= dt
	if s.puffT <= 0:
		var off: float = s.L * 0.05
		_fx({"type": "puff", "x": s.x + cos(s.heading) * off, "y": s.y + sin(s.heading) * off, "t": 0, "life": 30,
			"dark": s.fire > 0 or s.v > s.stats.speed * KN * 0.8, "size": minf(1.6, 0.6 + s.stats.displacement / 30000)})
		s.puffT = 1.4 + rnd() * 0.6
	if s.smokeCd > 0:
		s.smokeCd -= dt
	if s.smokeT > 0:
		s.smokeT -= dt
		s.smokeDrop -= dt
		if s.smokeDrop <= 0:
			smoke.append({"x": s.x - cos(s.heading) * s.L / 2, "y": s.y - sin(s.heading) * s.L / 2, "t": 0, "life": SMOKE_LIFE})
			s.smokeDrop = 2.5


func can_smoke(s: Dictionary) -> bool:
	return (s.stats.hull == "dd" or s.stats.hull == "cl") and s.smokeLeft > 0


func lay_smoke(s: Dictionary) -> bool:
	if not can_smoke(s) or s.smokeCd > 0 or s.sunk:
		return false
	s.smokeT = SMOKE_DURATION
	s.smokeCd = SMOKE_COOLDOWN
	s.smokeLeft -= 1
	if s.side == "player" or can_see("player", s):
		add_log(tr_("b.log.smoke", {"name": s.name}) + ((" " + tr_("b.left", {"n": s.smokeLeft})) if s.side == "player" else ""), "" if s.side == "player" else "warn")
	return true


static func smoke_radius(c: Dictionary) -> float:
	var grow := minf(1, c.t / 20.0)
	var fade: float = (c.life - c.t) / 30.0 if c.t > c.life - 30 else 1.0
	return (150 + 350 * grow) * fade


func smoke_blocks(a: Dictionary, b: Dictionary) -> bool:
	var dx: float = b.x - a.x
	var dy: float = b.y - a.y
	var len2 := dx * dx + dy * dy
	if len2 == 0:
		len2 = 1
	var x0: float = minf(a.x, b.x) - 500
	var x1: float = maxf(a.x, b.x) + 500
	var y0: float = minf(a.y, b.y) - 500
	var y1: float = maxf(a.y, b.y) + 500
	for c in smoke:
		# Rough check: a cloud is at most 500 m in size
		if c.x < x0 or c.x > x1 or c.y < y0 or c.y > y1:
			continue
		var t := clampf_(((c.x - a.x) * dx + (c.y - a.y) * dy) / len2, 0, 1)
		var px: float = a.x + dx * t - c.x
		var py: float = a.y + dy * t - c.y
		var r := smoke_radius(c)
		if px * px + py * py < r * r:
			return true
	return false


func ammo_for(s: Dictionary, target: Dictionary, dist: float) -> String:
	if s.ammo != "auto":
		return s.ammo
	var g: Dictionary = s.stats.main
	var pen: float = pen_belt(g, dist) * s.mods.pen
	var belt: float = target.stats.belt * target.mods.armor
	if g.cal >= 203 and target.stats.displacement < 12000 and pen > belt * 4:
		return "he"
	if pen >= belt * 1.1:
		return "ap"
	return "he" if g.pen0 * 0.18 * s.mods.pen >= belt else "ap"


func ammo_init(s: Dictionary) -> void:
	if s.get("mainAmmo") != null:
		return
	s.mainAmmoMax = rounds_per_barrel(s.stats.main.cal) * s.stats.main_turrets * s.stats.main_barrels
	s.secAmmoMax = SEC_ROUNDS * s.stats.sec_count if s.stats.get("sec_count") else 0
	s.mainAmmo = s.mainAmmoMax
	s.secAmmo = s.secAmmoMax


func fire_range(s: Dictionary, g: Dictionary) -> float:
	if s.fireMode == "free":
		return g.range
	if s.fireMode == "hold":
		return 0.0
	# before the first count (JS: undefined * 0.25 = NaN) it counts as "effective"
	if s.get("mainAmmoMax") == null or s.get("mainAmmo") == null:
		return g.range * EFFECTIVE_RANGE
	return g.range * (SAVE_RANGE if s.mainAmmo < s.mainAmmoMax * LOW_AMMO else EFFECTIVE_RANGE)


func dry(s: Dictionary) -> bool:
	if s.get("fixed") or s.merchant:
		return false
	ammo_init(s)
	return s.mainAmmo <= 0 and not (s.secAmmo > 0) and torps_left(s) <= 0


func strength(side: String) -> float:
	var a := 0.0
	for s in ships:
		if s.side == side and not s.merchant and not s.get("fixed") and not (s.sunk or s.get("escaped", false) or s.get("landed", false)):
			a += s.stats.displacement * maxf(0, s.hp) / s.maxHp
	return a


func auto_zig(s: Dictionary, target) -> bool:
	var d := hypot(target.x - s.x, target.y - s.y) if target != null else INF
	var can_shoot: bool = target != null and (s.mainAmmo == null or s.mainAmmo != 0) and d <= fire_range(s, s.stats.main)
	var under := false
	for f in ships:
		if f.side == s.side or f.sunk or f.get("escaped", false) or f.get("landed", false):
			continue
		if not f.merchant and f.target != null and int(f.target) == int(s.uid) and f.stats.get("main") and hypot(f.x - s.x, f.y - s.y) <= f.stats.main.range:
			under = true
			break
	return under and (not can_shoot or s.hp / s.maxHp < 0.35)


func check_withdrawal() -> void:
	if withdraw or time < 300:
		return
	var foe := strength("enemy")
	var own := strength("player")
	if foe_start == null:
		foe_start = foe
	if foe > 0 and foe < foe_start * 0.5 and foe < own * 0.6:
		withdraw = true
		withdraw_at = time
		add_log(tr_("b.log.foeretreat"), "good")
		for s in alive("enemy"):
			if s.merchant or s.get("fixed"):
				continue
			s.merge({"follow": null, "slot": null, "auto": true, "torpAttack": null, "waypoint": null}, true)


# ---------------------------------------------------------------------------
# Visibility
# ---------------------------------------------------------------------------

func signature(ship: Dictionary) -> float:
	var w: float = weather.factor
	if not night:
		return (10000 + ship.L * 60) * w * (1.4 if ship.firedT > 0 else 1.0)
	var sig: float = (1500 + ship.L * 15) * w
	if ship.firedT > 0:
		sig = maxf(sig, 16000 * w)
	if ship.fire > 0:
		sig = maxf(sig, 12000 * w)
	if ship.light:
		sig = maxf(sig, 20000 * w)
	if is_lit(ship):
		sig = maxf(sig, 15000 * w)
	return sig


func update_visibility() -> void:
	if not fog:
		for side in ["player", "enemy"]:
			var set := {}
			for f in alive(foe_side(side)):
				if f.get("waiting"):
					continue
				f.seen = true
				set[int(f.uid)] = true
			visible[side] = set
		return
	for side in ["player", "enemy"]:
		var obs := alive(side)
		var set := {}
		for f in alive(foe_side(side)):
			if f.get("waiting"):
				continue
			var sig := signature(f)
			var seen := false
			for o in obs:
				if hypot(f.x - o.x, f.y - o.y) <= maxf(1500 if night else 3000, sig * o.mods.optics):
					seen = true
					break
			if seen:
				set[int(f.uid)] = true
				last_known[side][str(f.uid)] = {"x": f.x, "y": f.y, "t": time, "name": f.name}
				if side == "player" and not f.seen:
					f.seen = true
					add_log(tr_("b.log.sighted", {"type": tr_("hull." + f.stats.hull), "name": f.name}), "warn")
		visible[side] = set
		if set.size():
			last_contact[side] = time


# ---------------------------------------------------------------------------
# Command & AI
# ---------------------------------------------------------------------------

func pick_target(s: Dictionary):
	var best = null
	var best_score := INF
	var vis: Dictionary = visible[s.side]
	for f in ships:
		if f.side == s.side or f.sunk or f.get("escaped", false) or f.get("landed", false):
			continue
		if not vis.has(int(f.uid)):
			continue
		var score := target_score(s, f)
		if score < best_score:
			best_score = score
			best = f
	return best


func target_score(s: Dictionary, f: Dictionary) -> float:
	var d := hypot(f.x - s.x, f.y - s.y)
	var fixed := 1.0 if (mission.get("convoy") == "landing" and s.side == "player") else 2.5
	return d / (1 + f.stats.displacement / 60000.0) * (0.6 if f.merchant else (fixed if f.get("fixed") else 1.0))


func think_transport(s: Dictionary) -> void:
	if s.get("landT") != null:
		s.order = 0
		if time - s.landT >= LAND_TIME:
			s.landed = true
			s.v = 0
			selected.erase(int(s.uid))
			add_log("⚓ " + tr_("b.log.landed", {"name": s.name}), "good")
		return
	if landing_hold and not alive("enemy").any(func(f): return not f.get("fixed") and not f.merchant):
		landing_hold = false
		add_log(tr_("b.log.landauto"), "good")
	if landing_hold:
		s.order = 0
		return
	s.waiting = false
	var d := hypot(s.landSpot.x - s.x, s.landSpot.y - s.y)
	if d < 500:
		s.landT = time
		s.order = 0
		add_log(tr_("b.log.unloading", {"name": s.name, "min": jr(LAND_TIME / 60)}), "warn")
		return
	s.desired = atan2(s.landSpot.y - s.y, s.landSpot.x - s.x)
	s.order = 0.5 if d < 2500 else 1.0


func think(s: Dictionary) -> void:
	if s.merchant and s.get("landSpot"):
		think_transport(s)
		return
	if s.merchant:
		if not s.get("exit"):
			s.exit = {"x": s.x, "y": 1200.0 if s.side == "player" else MAP_H - 1200}
		if hypot(s.exit.x - s.x, s.exit.y - s.y) < 900:
			s.escaped = true
			selected.erase(int(s.uid))
			add_log(tr_("b.log.merchantout", {"name": s.name}), "good" if s.side == "player" else "bad")
		else:
			s.desired = atan2(s.exit.y - s.y, s.exit.x - s.x)
			s.order = 1
		return
	var target = by_uid(s.target) if s.target != null else null
	if target == null:
		s.manualTarget = false
	if not s.manualTarget:
		if target != null and not can_see(s.side, target):
			target = null
		var t = pick_target(s)
		if t != null and (target == null or int(t.uid) != int(target.uid)):
			var d_new := hypot(t.x - s.x, t.y - s.y)
			var d_old := hypot(target.x - s.x, target.y - s.y) if target != null else INF
			if d_new < d_old * 0.75:
				target = t
		s.target = target.uid if target != null else null
	if night and (s.side == "enemy" or (s.auto and not s.get("lightManual"))):
		ai_night(s, target)
	if s.get("fixed"):
		return
	if (s.side == "enemy" or s.auto) and not s.get("zigManual"):
		s.zigzag = auto_zig(s, target)
	if withdraw and s.side == "enemy":
		var exits := [{"d": s.y, "h": -PI / 2, "edge": "north"}, {"d": MAP_W - s.x, "h": 0.0, "edge": null}, {"d": MAP_H - s.y, "h": PI / 2, "edge": "south"}]
		exits = exits.filter(func(e): return e.edge != coast)
		exits = stable_sort(exits, func(a, b): return a.d - b.d)
		var ex: Dictionary = exits[0]
		if ex.d < 1500:
			s.escaped = true
			selected.erase(int(s.uid))
			add_log(tr_("b.log.escaped", {"type": tr_("hull." + s.stats.hull), "name": s.name}), "warn")
			return
		s.desired = ex.h
		s.order = 1
		return
	if s.torpAttack != null:
		var t = by_uid(s.torpAttack)
		if t == null or not can_see(s.side, t):
			if s.side == "player":
				var was = any_uid(s.torpAttack)
				add_log(tr_("b.log.torpend", {"name": s.name, "why": tr_("b.log.torpend.sunk", {"name": was.name}) if (was != null and was.sunk) else tr_("b.log.torpend.lost")}), "")
			s.torpAttack = null
		else:
			var lp := lead_point(s, t, TORP_SPEED)
			var brg := atan2(lp.y - s.y, lp.x - s.x)
			if hypot(t.x - s.x, t.y - s.y) > TORP_RANGE * s.mods.torp * 0.6:
				s.desired = brg + sin(time / 14 + s.uid) * 0.45
			else:
				var a := ang_diff(brg + PI / 2, s.heading)
				var b := ang_diff(brg - PI / 2, s.heading)
				s.desired = brg + PI / 2 if absf(a) < absf(b) else brg - PI / 2
			s.order = 1
			s.waypoint = null
			return
	if s.auto and s.follow == null and s.hp < s.maxHp * 0.6 and target != null and hypot(target.x - s.x, target.y - s.y) < 14000:
		lay_smoke(s)
	if not s.auto or s.follow != null:
		return
	var hdg: float
	if target == null or not can_see(s.side, target):
		var known = null
		for key in last_known[s.side]:
			if by_uid(int(key)) == null:
				continue
			var k: Dictionary = last_known[s.side][key]
			if known == null or k.t > known.t:
				known = k
		var goal: Dictionary = known if known != null else {"x": MAP_W * 0.75 if s.side == "player" else MAP_W * 0.25, "y": MAP_H / 2}
		if time - float(last_contact.get(s.side, 0)) > CONTACT_LOST:
			var foes := alive(foe_side(s.side)).filter(func(f): return not f.get("fixed") and not f.merchant)
			if foes.size():
				var sx := 0.0
				var sy := 0.0
				for f in foes:
					sx += f.x
					sy += f.y
				goal = {"x": sx / foes.size(), "y": sy / foes.size()}
		hdg = atan2(goal.y - s.y, goal.x - s.x)
		if hypot(goal.x - s.x, goal.y - s.y) < 2000:
			hdg = s.heading + 0.5
	else:
		var dx: float = target.x - s.x
		var dy: float = target.y - s.y
		var dist := hypot(dx, dy)
		var bearing := atan2(dy, dx)
		var torp_boat: bool = s.stats.torps > 0 and torps_left(s) > 0 and (s.stats.hull == "dd" or s.stats.hull == "cl")
		var want: float = 5500.0 if (torp_boat and s.torpReload <= 0) else clampf_(s.stats.main.range * 0.6, 6000, 19000)
		if torp_boat and s.torpReload > 0:
			want = maxf(want, 11000)
		if not torp_boat:
			var g: Dictionary = s.stats.main
			var p0: float = g.pen0 * s.mods.pen
			var belt: float = target.stats.belt * target.mods.armor
			if p0 > belt:
				want = minf(want, maxf(4000, g.range * (1 - belt / p0) / 0.6 * 0.75))
		var side_a := ang_diff(bearing + PI / 2, s.heading)
		var side_b := ang_diff(bearing - PI / 2, s.heading)
		if absf(side_a) + 0.6 < absf(side_b):
			s.aiSide = 1
		elif absf(side_b) + 0.6 < absf(side_a):
			s.aiSide = -1
		if dry(s):
			hdg = bearing + PI
		elif s.smokeT > 0 and s.hp < s.maxHp * 0.6:
			hdg = bearing + PI
		elif dist > want * 1.15:
			hdg = bearing + s.aiSide * 0.35
			if torp_boat:
				hdg = bearing + sin(time / 14 + s.uid) * 0.5
		elif dist < want * 0.75 and (torp_boat or s.hp < s.maxHp * 0.5):
			hdg = bearing + PI - s.aiSide * 0.7
		else:
			hdg = bearing + s.aiSide * PI / 2
	var m := 3500.0
	if s.x < m or s.x > MAP_W - m or s.y < m or s.y > MAP_H - m or coast_dist(s.x, s.y) < 2500:
		var to_center := atan2(MAP_H / 2 - s.y, MAP_W / 2 - s.x)
		if absf(ang_diff(hdg, to_center)) > PI / 2:
			hdg = to_center + s.aiSide * 0.6
	s.desired = hdg
	s.order = 1


func leader_of(s: Dictionary):
	var lead = any_uid(s.follow) if s.follow != null else null
	while lead != null and lead.sunk:
		lead = any_uid(lead.follow) if lead.follow != null else null
	if lead == null:
		s.follow = null
	else:
		s.follow = lead.uid
	return lead


func steer(s: Dictionary, dt: float) -> void:
	var max_v: float = s.stats.speed * KN * s.engine * (0.55 + 0.45 * s.hp / s.maxHp) * (1 - s.water / 160)
	var target_v: float = max_v * s.order
	var lead = leader_of(s) if s.follow != null else null
	if lead != null:
		var slot: Dictionary = s.slot if s.get("slot") else {"along": -(lead.L / 2 + s.L / 2 + 500), "across": 0}
		var cx := cos(lead.heading)
		var cy := sin(lead.heading)
		var stx: float = lead.x + cx * slot.along - cy * slot.across
		var sty: float = lead.y + cy * slot.along + cx * slot.across
		var ahead: float = (s.x - stx) * cx + (s.y - sty) * cy
		s.desired = atan2(sty + cy * 600 - s.y, stx + cx * 600 - s.x)
		target_v = clampf_(lead.v - ahead * 0.02 + (max_v if hypot(s.x - stx, s.y - sty) > 1500 else 0.0), 0, max_v)
	elif s.waypoint != null:
		var dx: float = s.waypoint.x - s.x
		var dy: float = s.waypoint.y - s.y
		if hypot(dx, dy) < maxf(250, s.L):
			s.waypoint = null
		else:
			s.desired = atan2(dy, dx)
	avoid_mines(s)
	var acc: float = s.stats.speed * KN / (60 if s.v < target_v else 35)
	s.v += clampf_(target_v - s.v, -acc * dt, acc * dt)
	var zig := 0.0
	if s.get("zigzag") and lead == null and mine_at(s.x, s.y) == null:
		zig = ZIGZAG_AMP * signf(sin(2 * PI * time / ZIGZAG_PERIOD + s.uid))
	s.zigTo = s.desired + zig
	var diff := ang_diff(s.zigTo, s.heading)
	var rate: float = s.stats.turn_rate * DEG * (0.25 + 0.75 * minf(1, s.v / (s.stats.speed * KN * 0.5)))
	s.heading += clampf_(diff, -rate * dt, rate * dt)
	if absf(diff) > 0.05:
		s.aim = maxf(0.35, s.aim - 0.025 * dt)
	s.x += cos(s.heading) * s.v * dt
	s.y += sin(s.heading) * s.v * dt
	mine_strike(s, s.v * dt)
	if s.x < 200 or s.x > MAP_W - 200 or s.y < 200 or s.y > MAP_H - 200:
		s.x = clampf_(s.x, 200, MAP_W - 200)
		s.y = clampf_(s.y, 200, MAP_H - 200)
		s.desired = atan2(MAP_H / 2 - s.y, MAP_W / 2 - s.x)
		s.waypoint = null
	if coast and coast_dist(s.x, s.y) < 300:
		var c := coast_y(s.x)
		s.y = c + 300 if coast == "north" else c - 300
		s.desired = PI / 2 if coast == "north" else -PI / 2
		s.waypoint = null
	s.wakeT = float(s.get("wakeT", 0)) - dt
	if s.wakeT <= 0 and s.v > 1:
		s.wake.append({"x": s.x - cos(s.heading) * s.L / 2, "y": s.y - sin(s.heading) * s.L / 2, "t": time})
		if s.wake.size() > 40:
			s.wake.pop_front()
		s.wakeT = 3


# ---------------------------------------------------------------------------
# Artillery
# ---------------------------------------------------------------------------

func lead_point(s: Dictionary, target: Dictionary, speed: float) -> Dictionary:
	var px: float = target.x
	var py: float = target.y
	var tt := 0.0
	for i in 3:
		tt = hypot(px - s.x, py - s.y) / speed
		px = target.x + cos(target.heading) * target.v * tt
		py = target.y + sin(target.heading) * target.v * tt
	return {"x": px, "y": py, "T": tt}


static func arc_ok(arc: String, rb: float) -> bool:
	var a := absf(rb)
	if arc == "fore":
		return a <= 150 * DEG
	if arc == "aft":
		return a >= 30 * DEG
	return a >= 25 * DEG and a <= 155 * DEG


func guns(s: Dictionary, dt: float) -> void:
	var g: Dictionary = s.stats.main
	var target = by_uid(s.target) if s.target != null else null
	if target != null and not can_see(s.side, target):
		target = null
	s.smokeBlocked = target != null and smoke_blocks(s, target)
	if s.smokeBlocked:
		target = null
	if target != null and (s.aimTarget == null or int(s.aimTarget) != int(target.uid)):
		s.aimTarget = target.uid
		s.aim = 0.35
	var aim = null
	var dist := 0.0
	if target != null:
		dist = hypot(target.x - s.x, target.y - s.y)
		aim = lead_point(s, target, g.velocity * 0.6)
		if target.get("zigzag") and absf(ang_diff(target.get("zigTo") if target.get("zigTo") != null else target.desired, target.heading)) > 0.05:
			s.aim = maxf(0.35, s.aim - 0.008 * dt)
	var turn_rate: float = g.turn_rate * DEG * dt
	var reload_mul: float = (1 + (1 - s.hp / s.maxHp) * 0.4) * s.mods.reload * (1.5 if s.dc else 1.0)
	var dc_aim: float = (0.85 if s.dc else 1.0) * (NIGHT_AIM if (target != null and not is_lit(target)) else 1.0)
	var ammo := ammo_for(s, target, dist) if target != null else "ap"
	s.ammoNow = ammo
	ammo_init(s)
	var max_d := fire_range(s, g)
	for t in s.turrets:
		t.reload -= dt
		t.canFire = false
		if t.disabled:
			continue
		var want: float = PI if t.arc == "aft" else 0.0
		var rb := 0.0
		if aim != null:
			rb = ang_diff(atan2(aim.y - s.y, aim.x - s.x), s.heading)
			if arc_ok(t.arc, rb):
				want = rb
		t.angle += clampf_(ang_diff(want, t.angle), -turn_rate, turn_rate)
		if aim == null or dist > g.range or not arc_ok(t.arc, rb):
			continue
		t.canFire = absf(ang_diff(rb, t.angle)) < 2 * DEG
		if dist > max_d or s.mainAmmo <= 0:
			continue
		if t.canFire and t.reload <= 0:
			var n: int = mini(int(s.stats.main_barrels), int(s.mainAmmo))
			fire_salvo(s, t, aim, dist, g, n, s.aim * s.mods.acc * dc_aim, ammo)
			use_ammo(s, n, g)
			t.reload = g.reload * reload_mul * rand(0.95, 1.05)
			s.aim = minf(1.6, s.aim + 0.05)
	if s.stats.get("sec") and s.stats.sec_count:
		s.secReload -= dt
		if s.secReload <= 0:
			var sg: Dictionary = s.stats.sec
			var foe = pick_target(s)
			if foe != null and not smoke_blocks(s, foe):
				var d := hypot(foe.x - s.x, foe.y - s.y)
				var sec_max: float = 0.0 if s.fireMode == "hold" else (sg.range if s.fireMode == "free" else sg.range * EFFECTIVE_RANGE)
				var n: int = mini(int(jr(ceil(s.stats.sec_count / 2.0) * s.hp / s.maxHp)), int(s.secAmmo))
				if d <= sec_max and n > 0:
					var lp := lead_point(s, foe, sg.velocity * 0.6)
					var sec_night := 1.0 if is_lit(foe) else NIGHT_AIM
					fire_salvo(s, null, lp, d, sg, n, 0.7 * s.mods.acc * (0.85 if s.dc else 1.0) * sec_night, "he")
					s.secAmmo -= n
					s.ammoKg += n * sg.shell_kg
			s.secReload = sg.reload * reload_mul


func use_ammo(s: Dictionary, n: int, g: Dictionary) -> void:
	var before: float = s.mainAmmo
	s.mainAmmo = maxf(0, s.mainAmmo - n)
	s.ammoKg += n * g.shell_kg
	if s.side != "player":
		return
	var low: float = s.mainAmmoMax * LOW_AMMO
	if before >= low and s.mainAmmo < low and s.mainAmmo > 0:
		add_log(tr_("b.log.ammolow", {"name": s.name, "n": s.mainAmmo}), "warn")
	if before > 0 and s.mainAmmo <= 0:
		add_log(tr_("b.log.ammoout", {"name": s.name}), "bad")


func fire_salvo(s: Dictionary, turret, aim: Dictionary, dist: float, g: Dictionary, barrels: int, quality: float, ammo: String) -> void:
	var ox: float = s.x
	var oy: float = s.y
	if turret != null:
		var off: float = (0.5 - turret.pos) * s.L
		ox += cos(s.heading) * off
		oy += sin(s.heading) * off
	var l := hypot(aim.x - ox, aim.y - oy)
	if l == 0:
		l = 1
	var ux: float = (aim.x - ox) / l
	var uy: float = (aim.y - oy) / l
	quality *= 0.55 + 0.45 * weather.factor
	quality *= 0.85 + 0.35 * minf(1, s.stats.displacement / 40000.0)
	var sigma_r := (22 + dist * 0.013) / quality
	var sigma_l := sigma_r * 0.4
	var salvo_err := gauss() * sigma_r * 0.5
	for i in barrels:
		var er := salvo_err + gauss() * sigma_r * 0.6
		var el := gauss() * sigma_l
		var x1: float = aim.x + ux * er - uy * el
		var y1: float = aim.y + uy * er + ux * el
		var rng := hypot(x1 - ox, y1 - oy)
		shells.append({"x0": ox, "y0": oy, "x1": x1, "y1": y1, "t": -i * 0.15, "T": rng / (g.velocity * 0.6),
			"g": g, "range": rng, "side": s.side, "owner": s.uid, "big": g.cal >= 200, "penMul": s.mods.pen, "ammo": ammo})
	_record_salvo(ox, oy, g, ammo, s.side, barrels)
	s.firedT = 20
	_fx({"type": "flash", "x": ox, "y": oy, "t": 0, "life": 0.6, "size": g.cal})
	ton("gun", g.cal, ox, oy)


func update_shells(dt: float) -> void:
	var keep := []
	for sh in shells:
		sh.t += dt
		if sh.t < sh.T:
			keep.append(sh)
			continue
		var victim = null
		for v in ships:
			if not gone(v) and v.side != sh.side and in_hull(v, sh.x1, sh.y1, 1):
				victim = v
				break
		if victim != null:
			shell_hit(sh, victim)
		else:
			_fx({"type": "splash", "x": sh.x1, "y": sh.y1, "t": 0, "life": 2.5, "size": sh.g.cal})
			ton("splash", sh.g.cal, sh.x1, sh.y1)
	shells = keep


static func in_hull(v: Dictionary, x: float, y: float, grow: float) -> bool:
	var dx: float = x - v.x
	var dy: float = y - v.y
	var c := cos(v.heading)
	var s := sin(v.heading)
	var along := dx * c + dy * s
	var across := -dx * s + dy * c
	var a: float = (v.L / 2) * grow
	var b: float = (v.B / 2) * grow
	return (along * along) / (a * a) + (across * across) / (b * b) <= 1


func shell_hit(sh: Dictionary, v: Dictionary) -> void:
	var g: Dictionary = sh.g
	var r: float = sh.range
	var shooter = any_uid(sh.owner)
	var dx: float = sh.x1 - v.x
	var dy: float = sh.y1 - v.y
	var along := dx * cos(v.heading) + dy * sin(v.heading)
	var ends: bool = absf(along) > v.L * 0.3
	var pen_mul: float = sh.penMul if sh.get("penMul") else 1.0
	var deck_chance := clampf_(pow(r / g.range, 2) * 0.8, 0.04, 0.75)
	var deck := rnd() < deck_chance
	var armor: float
	var pen: float
	var zone: String
	if deck:
		armor = v.stats.deck * v.mods.armor
		pen = pen_deck(g, r) * pen_mul
		zone = "deck"
	else:
		var dir := atan2(sh.y1 - sh.y0, sh.x1 - sh.x0)
		var cos_i := absf(sin(ang_diff(dir, v.heading)))
		armor = v.stats.belt * v.mods.armor / maxf(0.25, cos_i)
		pen = pen_belt(g, r) * pen_mul
		zone = "belt"
	if ends and not deck:
		armor *= 0.35
		zone = "ends"
	var he: bool = sh.ammo == "he"
	if he:
		pen = g.pen0 * 0.18 * pen_mul
	var dmg: float = g.damage * rand(0.8, 1.2)
	var result: String
	var fire_chance := 0.0
	if he:
		if pen >= armor:
			dmg *= 0.9
			result = "Durchschlag"
			fire_chance = 0.3
		else:
			dmg *= 0.35 * clampf_(pen / maxf(1, armor), 0.15, 1)
			result = "Splitterwirkung"
			fire_chance = 0.12
		if ends:
			dmg *= 0.6
	elif pen >= armor:
		if pen > armor * 4 and v.stats.displacement < 12000 and g.cal >= 203:
			dmg *= 0.35
			result = "Durchschuss ohne Detonation"
		else:
			result = "Durchschlag"
		if ends:
			dmg *= 0.5
		if not deck and rnd() < (0.15 if ends else 0.25):
			v.leaks += 1
			if v.side == "player" or (shooter != null and shooter.side == "player"):
				add_log(tr_("b.log.leak", {"name": v.name}), "bad" if v.side == "player" else "good")
	else:
		dmg *= 0.08
		result = "abgeprallt"
	if shooter != null:
		shooter.hits += 1
		shooter.dealt += minf(dmg, v.hp)
		v.lastAttacker = shooter.uid
	if fire_chance and rnd() < fire_chance * minf(1, g.cal / 300.0):
		if v.fire <= 0 and (v.side == "player" or (shooter != null and shooter.side == "player")):
			add_log(tr_("b.log.fireonboard", {"name": v.name}), "bad" if v.side == "player" else "good")
		v.fire = maxf(v.fire, 0) + 30
	var penetrated := result == "Durchschlag" or result == "Durchschuss ohne Detonation"
	_fx({"type": "hit", "x": sh.x1, "y": sh.y1, "t": 0, "life": 1.4, "size": g.cal, "pen": penetrated})
	ton("hit_pen" if penetrated else "hit", g.cal, sh.x1, sh.y1)
	var involved: bool = v.side == "player" or (shooter != null and shooter.side == "player")
	if result == "Durchschlag" and g.cal >= 150 and involved and dmg > v.maxHp * 0.03:
		var what := tr_("b.log.he" if he else "b.log.pen", {"cal": cal_name(g.cal), "zone": tr_("b.zone." + zone)})
		add_log("%s → %s: %s (−%s)" % [shooter.name if shooter != null else "?", v.name, what, T.fmt(dmg)], "bad" if v.side == "player" else "good")
	if result == "Durchschlag" and (not he or rnd() < 0.5):
		critical(v, g, deck, shooter)
	damage(v, dmg, shooter)


func critical(v: Dictionary, g: Dictionary, deck: bool, shooter) -> void:
	var roll := rnd()
	var cls := "bad" if v.side == "player" else "good"
	# unsafe magazines (magazine > 1, Britain): explode more often and already from 20.3 cm shells (10.12.2026: with
	# x1.5 from 28 cm only, the weakness had no effect in any test battle; a fleet battle has only ~8 eligible hits)
	var mag: float = float(v.get("magazine", 1) if v.get("magazine") else 1)
	if g.cal >= (203 if mag > 1 else 280) and roll < (0.008 if deck else 0.003) * mag:
		add_log("💥 " + tr_("b.log.magazine", {"name": v.name}), cls)
		_fx({"type": "boom", "x": v.x, "y": v.y, "t": 0, "life": 4, "size": 900})
		ton("explosion", 1.5, v.x, v.y)
		damage(v, v.hp + 1, shooter)
		return
	if roll > 0.14:
		return
	var kinds := 4 if (v.stats.torps and float(v.get("tubesOut", 0)) < v.stats.torps) else 3
	var kind := int(floor(rnd() * kinds))
	if kind == 3:
		tubes_hit(v, maxi(1, int(jr(v.stats.torps / 4.0))))
		return
	if kind == 0:
		var t: Array = v.turrets.filter(func(x): return not x.disabled)
		if t.size():
			t[int(floor(rnd() * t.size()))].disabled = true
			add_log(tr_("b.log.turret", {"name": v.name}), cls)
	elif kind == 1:
		v.engine = maxf(0.4, v.engine * 0.8)
		add_log(tr_("b.log.engine", {"name": v.name}), cls)
	else:
		if v.fire <= 0:
			add_log(tr_("b.log.fireonboard", {"name": v.name}), cls)
		v.fire = maxf(v.fire, 0) + 45


func damage(v: Dictionary, dmg: float, shooter) -> void:
	if v.sunk:
		return
	if shooter == null and v.lastAttacker != null:
		shooter = any_uid(v.lastAttacker)
	v.hp -= dmg
	if v.hp <= 0:
		v.hp = 0
		v.sunk = true
		v.sunkAt = time
		if shooter != null:
			shooter.kills += 1
		if shooter != null and not v.get("fixed"):
			shooter.sunkT = float(shooter.get("sunkT", 0)) + v.stats.displacement
		_fx({"type": "boom", "x": v.x, "y": v.y, "t": 0, "life": 3, "size": v.L * 2})
		ton("explosion", minf(1.5, v.stats.displacement / 30000.0 + 0.4), v.x, v.y)
		var by := (" " + tr_("b.log.by", {"name": shooter.name})) if shooter != null else ""
		add_log(tr_("b.log.destroyed" if v.get("fixed") else "b.log.sunk", {"type": tr_("hull." + v.stats.hull), "name": v.name}) + by, "bad" if v.side == "player" else "good")
		if v.get("flag") and admiral != null:
			add_log("⚑ " + tr_("b.log.flagship", {"admiral": "%s %s" % [admiral.rank, admiral.name]}), "bad")
		selected.erase(int(v.uid))
	else:
		wear(v)


func wear(v: Dictionary) -> void:
	if v.get("fixed") or v.merchant or not v.maxHp:
		return
	var frac: float = v.hp / v.maxHp
	if v.get("wearR") == null:
		v.wearR = rnd()
	var tu: Array = v.turrets.filter(func(x): return not x.disabled)
	var t_out: int = v.turrets.size() - tu.size()
	var t_want: float = v.turrets.size() * clampf_((0.6 - frac) / 0.6, 0, 1) * 0.8
	if tu.size() and t_out < floor(t_want + v.wearR):
		tu[int(floor(rnd() * tu.size()))].disabled = true
		add_log(tr_("b.log.turret", {"name": v.name}), "bad" if v.side == "player" else "good")
	if v.stats.torps:
		var out := float(v.get("tubesOut", 0)) if v.get("tubesOut") else 0.0
		var want: float = v.stats.torps * clampf_((0.5 - frac) / 0.5, 0, 1) * 0.8
		if out < v.stats.torps and out < floor(want + v.wearR):
			tubes_hit(v, maxi(1, int(jr(v.stats.torps / 4.0))))


func tubes_hit(v: Dictionary, n: int) -> void:
	v.tubesOut = minf(v.stats.torps, (float(v.get("tubesOut")) if v.get("tubesOut") else 0.0) + n)
	v.torpsLeft = minf(torps_left(v), v.stats.torps - v.tubesOut)
	add_log(tr_("b.log.tubes", {"name": v.name}), "bad" if v.side == "player" else "good")


# ---------------------------------------------------------------------------
# Torpedoes
# ---------------------------------------------------------------------------

func torps_left(s: Dictionary) -> float:
	return float(s.torpsLeft) if s.get("torpsLeft") != null else float(s.stats.torps)


func torpedoes(s: Dictionary, dt: float) -> void:
	if not s.stats.torps or torps_left(s) <= 0:
		return
	s.torpReload -= dt
	if s.torpReload > 0:
		return
	var rng: float = TORP_RANGE * s.mods.torp
	var target = null
	var best := rng * 0.65
	var ordered = by_uid(s.torpAttack) if s.torpAttack != null else null
	if ordered != null:
		var d := hypot(ordered.x - s.x, ordered.y - s.y)
		if d >= best or not can_see(s.side, ordered) or smoke_blocks(s, ordered):
			return
		target = ordered
	else:
		var vis: Dictionary = visible[s.side]
		for f in ships:
			if f.side == s.side or f.sunk or f.get("escaped", false) or f.get("landed", false):
				continue
			if f.get("fixed") or not vis.has(int(f.uid)):
				continue
			# Distance first: a farther target would not be chosen anyway (the smoke check is expensive and has no side effects)
			var d := hypot(f.x - s.x, f.y - s.y)
			if d >= best or smoke_blocks(s, f):
				continue
			best = d
			target = f
	if target == null:
		return
	var lp := lead_point(s, target, TORP_SPEED)
	var dir := atan2(lp.y - s.y, lp.x - s.x)
	var rb := absf(ang_diff(dir, s.heading))
	if rb < 35 * DEG or rb > 145 * DEG:
		return
	var tubes_out := float(s.get("tubesOut")) if s.get("tubesOut") else 0.0
	var n := int(minf(torps_left(s), maxf(1, jr((s.stats.torps - tubes_out) / 2.0))))
	s.torpsLeft = torps_left(s) - n
	for i in n:
		var spread := (i - (n - 1) / 2.0) * 2.2 * DEG
		torps.append({"x": s.x, "y": s.y, "h": dir + spread, "left": rng, "side": s.side, "owner": s.uid, "mul": s.mods.torp})
	s.torpReload = TORP_RELOAD
	ton("torpedo", 0, s.x, s.y)
	if ordered != null:
		s.torpAttack = null
		var away := atan2(s.y - target.y, s.x - target.x)
		s.waypoint = {"x": clampf_(s.x + cos(away) * 6000, 500, MAP_W - 500), "y": clampf_(s.y + sin(away) * 6000, 500, MAP_H - 500)}
		s.auto = false
		if s.side == "player":
			add_log(tr_("b.log.turnaway", {"name": s.name}), "")
	if s.side == "player" or target.side == "player":
		var rest := ""
		if s.side == "player":
			rest = " " + (tr_("b.left", {"n": s.torpsLeft}) if s.torpsLeft else tr_("b.allspent"))
		add_log(tr_("b.log.torps", {"name": s.name, "n": n, "target": target.name}) + rest, "" if s.side == "player" else "warn")


func update_torps(dt: float) -> void:
	var keep := []
	for t in torps:
		t.x += cos(t.h) * TORP_SPEED * dt
		t.y += sin(t.h) * TORP_SPEED * dt
		t.left -= TORP_SPEED * dt
		if t.left <= 0 or on_land(t.x, t.y):
			continue
		var v = null
		for x in ships:
			if not gone(x) and x.side != t.side and in_hull(x, t.x, t.y, 1.05):
				v = x
				break
		if v == null:
			keep.append(t)
			continue
		var shooter = any_uid(t.owner)
		var dmg: float = TORP_DAMAGE * (t.mul if t.get("mul") else 1.0) * rand(0.8, 1.2) * (1 - minf(v.stats.belt * v.mods.armor, 400) / 400 * 0.35)
		v.engine = maxf(0.4, v.engine * 0.9)
		v.leaks += 2
		if shooter != null:
			shooter.hits += 1
			shooter.dealt += minf(dmg, v.hp)
			v.lastAttacker = shooter.uid
		_fx({"type": "boom", "x": t.x, "y": t.y, "t": 0, "life": 2.5, "size": 250})
		ton("explosion", 0.6, t.x, t.y)
		add_log(tr_("b.log.torphit", {"name": v.name, "dmg": T.fmt(dmg)}), "bad" if v.side == "player" else "good")
		damage(v, dmg, shooter)
	torps = keep


# ---------------------------------------------------------------------------
# End of battle
# ---------------------------------------------------------------------------

func warships(side: String) -> Array:
	var out := []
	for s in ships:
		if s.side == side and not s.merchant and not s.get("fixed") and not (s.sunk or s.get("escaped", false) or s.get("landed", false)):
			out.append(s)
	return out


func check_end() -> void:
	if ended:
		return
	var type = mission.get("convoy")
	if warships("player").is_empty():
		finish("defeat")
		return
	if check_time_limit(type):
		return
	if not mission.get("exercise") and time > 600 and warships("player").all(func(s): return s.auto):
		var own := strength("player")
		var foe := strength("enemy")
		if own < (own_start if own_start else own) * 0.35 and own < foe * 0.5:
			add_log(tr_("b.log.autoretreat"), "bad")
			finish("retreat", tr_("b.end.autoretreat"))
			return
	if withdraw and warships("enemy").size() and time - (withdraw_at if withdraw_at != null else time) > WITHDRAW_MAX:
		for s in warships("enemy"):
			s.escaped = true
			selected.erase(int(s.uid))
		add_log(tr_("b.log.foegone"), "warn")
	var fighting := func(side): return warships(side).any(func(s): return not dry(s))
	if warships("enemy").size() and not fighting.call("player") and not fighting.call("enemy"):
		add_log(tr_("b.log.alldry"), "warn")
		end_by_points(type)
		return
	if type == "escort":
		var m := ships.filter(func(s): return s.merchant and s.side == "player")
		if warships("enemy").is_empty():
			for s in m:
				if not gone(s):
					s.escaped = true
		if m.any(func(s): return not gone(s)):
			return
		finish("victory" if m.filter(func(s): return s.get("escaped")).size() >= m.size() / 2.0 else "defeat")
	elif type == "landing":
		var m := ships.filter(func(s): return s.merchant and s.side == "player")
		if alive("enemy").is_empty():
			for s in m:
				if not gone(s):
					s.landed = true
					s.v = 0
					add_log("⚓ " + tr_("b.log.landed", {"name": s.name}), "good")
		if m.any(func(s): return not gone(s)):
			return
		finish("victory" if m.filter(func(s): return s.get("landed")).size() >= m.size() / 2.0 else "defeat")
	elif type == "raid":
		var m := ships.filter(func(s): return s.merchant and s.side == "enemy")
		if m.any(func(s): return not gone(s)):
			return
		finish("victory" if m.filter(func(s): return s.sunk).size() >= m.size() / 2.0 else "defeat")
	elif not alive("enemy").any(func(s): return not s.get("fixed")):
		finish("victory")


func check_time_limit(type) -> bool:
	var limit := BATTLE_LIMIT + (30 * 60 if mission.get("convoy") == "landing" else 0)
	if not limit_warned and time >= limit - 15 * 60:
		limit_warned = true
		add_log(tr_("b.log.15min"), "warn")
	if time < limit:
		return false
	add_log(tr_("b.log.limit.night" if night else "b.log.limit"), "warn")
	return end_by_points(type)


func end_by_points(type) -> bool:
	if type == "landing":
		var all := ships.filter(func(s): return s.merchant and s.side == "player")
		finish("victory" if all.filter(func(s): return s.get("landed")).size() >= all.size() / 2.0 else "defeat")
		return true
	if type:
		for s in ships:
			if s.merchant and not gone(s):
				s.escaped = true
		var side := "player" if type == "escort" else "enemy"
		var all := ships.filter(func(s): return s.merchant and s.side == side)
		var ok: bool
		if type == "escort":
			ok = all.filter(func(s): return s.get("escaped")).size() >= all.size() / 2.0
		else:
			ok = all.filter(func(s): return s.sunk).size() >= all.size() / 2.0
		finish("victory" if ok else "defeat")
		return true
	var own_loss: float = 1 - strength("player") / (own_start if own_start else 1.0)
	var foe_loss: float = 1 - strength("enemy") / (foe_start if foe_start else 1.0)
	finish("victory" if foe_loss > own_loss else "retreat", tr_("b.end.points" if foe_loss > own_loss else "b.end.draw"))
	return true


## End the battle; afterwards ergebnis holds the payload for battle/finish
func finish(outcome: String, word = null) -> void:
	if ended:
		return
	ended = outcome
	if word == null:
		word = tr_("b.end." + outcome)
	end_word = word
	add_log(tr_("b.log.end", {"word": word}), "good" if outcome == "victory" else "bad")
	var report := func(s): return {"id": s.id, "hp": s.hp, "hits": s.hits, "dealt": s.dealt, "kills": s.kills,
		"ammo_kg": jr(float(s.get("ammoKg", 0))), "sunk_t": jr(float(s.get("sunkT", 0)) if s.get("sunkT") else 0.0)}
	var own := ships.filter(func(s): return s.side == "player" and not s.merchant)
	var foes := ships.filter(func(s): return s.side == "enemy" and not s.get("fixed"))
	var fm = null
	for s in ships:
		if s.side == "player" and not s.merchant and not s.sunk:
			fm = s.fireMode
			break
	if fm == null:
		for s in ships:
			if s.side == "player":
				fm = s.fireMode
				break
	var rev := log.duplicate()
	rev.reverse()
	ergebnis = {
		"battle_id": battle_id, "outcome": outcome, "duration": time,
		"ships": own.map(report), "foes": foes.map(report),
		"enemies_sunk": foes.filter(func(s): return s.sunk).map(func(s): return s.id),
		"batteries_destroyed": ships.filter(func(s): return s.get("fixed") and s.sunk).size(),
		"flagship_sunk": ships.any(func(s): return s.get("flag") and s.sunk),
		"replay": finish_recording(),
		"merchants_escaped": ships.filter(func(s): return s.merchant and s.side == "player" and (s.get("escaped") or s.get("landed"))).size(),
		"log": rev, "fire_mode": fm, "tcross": t_crossed,
	}


func add_log(text: String, cls: String) -> void:
	log.push_front({"t": time, "text": text, "cls": cls})
	if log.size() > 400:
		log.pop_back()
