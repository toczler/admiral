class_name Rng
extends RefCounted
## Random generator as in welt.js: with a seed mulberry32, without a seed the world's random source
## (Math.random in the browser; in tests also mulberry32 with a fixed seed).

var s = null           # State (int) or null
var quelle: Callable   # Replacement for Math.random when there is no seed


func _init(seed = null, zufall: Callable = Callable()) -> void:
	if seed != null:
		s = int(seed) & 0xFFFFFFFF
	quelle = zufall


static func imul(a: int, b: int) -> int:
	a &= 0xFFFFFFFF
	b &= 0xFFFFFFFF
	var lo := (a & 0xFFFF) * b
	var hi := (((a >> 16) * b) & 0xFFFF) << 16
	return (lo + hi) & 0xFFFFFFFF


## one mulberry32 step: returns [new state, number in 0..1)
static func mulberry(state: int) -> Array:
	state = (state + 0x6D2B79F5) & 0xFFFFFFFF
	var t := state
	t = imul(t ^ (t >> 15), t | 1)
	t = (t ^ ((t + imul(t ^ (t >> 7), t | 61)) & 0xFFFFFFFF)) & 0xFFFFFFFF
	return [state, float((t ^ (t >> 14)) & 0xFFFFFFFF) / 4294967296.0]


func random() -> float:
	if s == null:
		return quelle.call() if quelle.is_valid() else randf()
	var r := mulberry(s)
	s = r[0]
	return r[1]


func uniform(a: float, b: float) -> float:
	return a + (b - a) * random()


func randint(a: int, b: int) -> int:
	return a + int(floor(random() * (b - a + 1)))


func choice(arr: Array):
	return arr[int(floor(random() * arr.size()))]


func sample(arr: Array, k: int) -> Array:
	var a := arr.duplicate()
	for i in range(a.size() - 1, 0, -1):
		var j := int(floor(random() * (i + 1)))
		var tmp = a[i]
		a[i] = a[j]
		a[j] = tmp
	return a.slice(0, k)


func choices(arr: Array, weights: Array):
	var total := 0.0
	for w in weights:
		total += w
	var x := random() * total
	for i in arr.size():
		x -= weights[i]
		if x < 0:
			return arr[i]
	return arr[arr.size() - 1]
