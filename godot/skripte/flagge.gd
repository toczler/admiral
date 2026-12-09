class_name Flagge
extends Control
## Historical national flags around 1900–1940 (like flags.js), drawn by hand – emoji flags
## show today's flags and appear only as letters on Windows.

var nation := "de"
const SEITEN := {"de": 1.5, "gb": 2.0, "us": 1.9, "jp": 1.5, "fr": 1.5, "it": 1.5}


static func neu(id: String, hoehe: float = 16) -> Flagge:
	var f := Flagge.new()
	f.nation = id
	f.custom_minimum_size = Vector2(roundf(hoehe * SEITEN.get(id, 1.5)), hoehe)
	f.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	f.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return f


func _draw() -> void:
	var w := size.x
	var h := size.y
	match nation:
		"de":
			draw_rect(Rect2(0, 0, w, h / 3), Color.BLACK)
			draw_rect(Rect2(0, h / 3, w, h / 3), Color.WHITE)
			draw_rect(Rect2(0, h * 2 / 3, w, h / 3), Color("d0101a"))
		"fr", "it":
			var c1 := Color("002395") if nation == "fr" else Color("009246")
			var c3 := Color("ed2939") if nation == "fr" else Color("ce2b37")
			draw_rect(Rect2(0, 0, w / 3, h), c1)
			draw_rect(Rect2(w / 3, 0, w / 3, h), Color.WHITE)
			draw_rect(Rect2(w * 2 / 3, 0, w / 3, h), c3)
			if nation == "it":
				# Savoy coat of arms: red with a white cross, blue border
				var r := Rect2(w * 0.4, h * 0.25, w * 0.2, h * 0.45)
				draw_rect(r.grow(1), Color("1f4e9c"))
				draw_rect(r, Color("d0101a"))
				draw_rect(Rect2(r.position.x + r.size.x * 0.4, r.position.y, r.size.x * 0.2, r.size.y), Color.WHITE)
				draw_rect(Rect2(r.position.x, r.position.y + r.size.y * 0.35, r.size.x, r.size.y * 0.2), Color.WHITE)
		"jp":
			draw_rect(Rect2(0, 0, w, h), Color.WHITE)
			draw_circle(Vector2(w / 2, h / 2), h * 0.3, Color("bc002d"))
		"us":
			var sh := h / 13
			for i in 13:
				draw_rect(Rect2(0, i * sh, w, sh + 0.2), Color("b22234") if i % 2 == 0 else Color.WHITE)
			var cw := w * 0.4
			var ch := sh * 7
			draw_rect(Rect2(0, 0, cw, ch), Color("3c3b6e"))
			for r in 6:
				for c in 8:
					draw_circle(Vector2(cw / 8 * (c + 0.5), ch / 6 * (r + 0.5)), maxf(0.4, h * 0.022), Color.WHITE)
		"gb":
			draw_rect(Rect2(0, 0, w, h), Color("012169"))
			var dl := h * 0.2
			draw_line(Vector2.ZERO, Vector2(w, h), Color.WHITE, dl)
			draw_line(Vector2(w, 0), Vector2(0, h), Color.WHITE, dl)
			draw_line(Vector2.ZERO, Vector2(w, h), Color("c8102e"), dl * 0.4)
			draw_line(Vector2(w, 0), Vector2(0, h), Color("c8102e"), dl * 0.4)
			draw_rect(Rect2(w / 2 - h / 6, 0, h / 3, h), Color.WHITE)
			draw_rect(Rect2(0, h / 2 - h / 6, w, h / 3), Color.WHITE)
			draw_rect(Rect2(w / 2 - h / 10, 0, h / 5, h), Color("c8102e"))
			draw_rect(Rect2(0, h / 2 - h / 10, w, h / 5), Color("c8102e"))
	draw_rect(Rect2(0, 0, w, h), Color(0, 0, 0, 0.35), false, 1)
