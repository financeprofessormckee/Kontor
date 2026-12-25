extends Control

# Draws the ports, sea routes and the house's ships. Drawing only: every number comes from
# view_model.gd. Set `world` and `house`, then call queue_redraw() after each change.

signal city_clicked(city: String)

const VM = preload("res://scripts/ui/view_model.gd")
const House = preload("res://scripts/sim/house.gd")

const PAD: Vector2 = Vector2(70, 60)
const PORT_RADIUS: float = 13.0
const CLICK_RADIUS: float = 30.0
const SEA: Color = Color("16283a")
const ROUTE: Color = Color(0.75, 0.82, 0.9, 0.22)
const NO_MARKET: Color = Color("5b6670")
const CHEAP: Color = Color("3fa66b")
const PAR: Color = Color("d9c58f")
const DEAR: Color = Color("c8463c")
const MUTED: Color = Color("6f7f8c")
const INK: Color = Color("f1ead8")
const DIM: Color = Color("9fb0c0")
const GOLD: Color = Color("f2c14e")

var world = null
var house: Dictionary = {}
var good: String = ""
var from_port: String = ""   # prices are compared with buying here
var selected_city: String = ""
var selected_ship: int = -1


func to_screen(p: Vector2) -> Vector2:
	return PAD + p * (size - 2.0 * PAD)


func _gui_input(event: InputEvent) -> void:
	if world == null or not (event is InputEventMouseButton):
		return
	if event.button_index != MOUSE_BUTTON_LEFT or not event.pressed:
		return
	var best: String = ""
	var best_d: float = CLICK_RADIUS
	for c in world.city_ids:
		var d: float = to_screen(VM.city_pos(world, c)).distance_to(event.position)
		if d < best_d:
			best = c
			best_d = d
	if best != "":
		city_clicked.emit(best)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), SEA)
	if world == null:
		return
	var font: Font = ThemeDB.fallback_font
	for a in world.city_ids:
		for b in world.city_ids:
			if a < b and world.next_hop[a].get(b, "") == b:
				draw_line(to_screen(VM.city_pos(world, a)), to_screen(VM.city_pos(world, b)), ROUTE, 2.0, true)
	var tint: Dictionary = VM.price_tint(world, house, good, from_port) if good != "" else {}
	var buy: float = tint[from_port]["known"] if tint.has(from_port) else NAN
	var marks: Dictionary = VM.city_marks(world, house)
	for c in world.city_ids:
		var at: Vector2 = to_screen(VM.city_pos(world, c))
		var fill: Color = NO_MARKET
		if tint.has(c):
			fill = PAR if c == from_port or is_nan(buy) else gain_colour(tint[c]["gain"], buy)
		if c == selected_city:
			draw_circle(at, PORT_RADIUS + 5.0, INK)
		draw_circle(at, PORT_RADIUS, fill)
		if c == house["home"]:
			draw_arc(at, PORT_RADIUS + 2.0, 0.0, TAU, 32, GOLD, 3.0, true)
		elif house["factors"].has(c):
			draw_arc(at, PORT_RADIUS + 2.0, 0.0, TAU, 32, GOLD, 1.5, true)
		var mark: Dictionary = marks.get(c, {})
		if mark.get("closed", false):
			var r: Vector2 = Vector2(PORT_RADIUS, PORT_RADIUS) * 0.8
			draw_line(at - r, at + r, Color.BLACK, 4.0, true)
			draw_line(at + Vector2(r.x, -r.y), at + Vector2(-r.x, r.y), Color.BLACK, 4.0, true)
		_centred(font, at + Vector2(0, -PORT_RADIUS - 8.0), VM.city_name(world, c), 16, INK)
		var sub: String = ""
		if tint.has(c):
			if c == from_port:
				sub = "buy at %.1f" % tint[c]["known"]
			elif is_nan(buy):
				sub = "%.1f" % tint[c]["known"]
			else:
				sub = "%.1f (%+.1f)" % [tint[c]["known"], tint[c]["gain"]]
			_centred(font, at + Vector2(0, PORT_RADIUS + 31.0), VM.age_label(tint[c]["age"]), 11, DIM)
		if mark.get("closed", false):
			sub += "  CLOSED"
		if mark.get("pirates", false):
			sub += "  pirates"
		_centred(font, at + Vector2(0, PORT_RADIUS + 17.0), sub.strip_edges(), 13,
			INK if tint.has(c) and c != from_port and not is_nan(buy) and tint[c]["gain"] > 0.0 else DIM)
	var docked_at: Dictionary = {}
	for i in house["ships"].size():
		var s: Dictionary = house["ships"][i]
		if House.on_levy(s):   # with the league, and on no chart of the house's
			continue
		var p: Vector2 = to_screen(VM.ship_pos(world, s))
		if s["dest"] == "":
			var n: int = docked_at.get(s["loc"], 0)
			docked_at[s["loc"]] = n + 1
			p += Vector2(PORT_RADIUS + 12.0 + 20.0 * n, 0.0)
		_ship(font, p, i, i == selected_ship, s["cargo_good"] != "")
	if good != "":
		draw_string(font, Vector2(12, size.y - 12), _legend(not is_nan(buy)), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, DIM)


func _legend(sold_at_from: bool) -> String:
	var from_name: String = VM.city_name(world, from_port) if from_port != "" else ""
	if not sold_at_from:
		return "%s is not traded in %s, so ports show its price only. Gold ring: your house or factor." % [VM.good_name(world, good), from_name]
	return "%s bought in %s: in brackets, the gain per unit sold there, after the toll. Greener pays more; grey is cheaper than %s." % [
		VM.good_name(world, good), from_name, from_name]


func _ship(font: Font, p: Vector2, index: int, selected: bool, laden: bool) -> void:
	var hull: PackedVector2Array = PackedVector2Array([p + Vector2(-9, -4), p + Vector2(9, -4), p + Vector2(6, 6), p + Vector2(-6, 6)])
	draw_colored_polygon(hull, GOLD if laden else INK)
	draw_line(p + Vector2(0, -4), p + Vector2(0, -15), INK, 2.0)
	draw_rect(Rect2(p + Vector2(1, -15), Vector2(7, 8)), INK)
	if selected:
		draw_arc(p + Vector2(0, -4), 15.0, 0.0, TAU, 24, INK, 1.5, true)
	draw_string(font, p + Vector2(-4, 5), str(index + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color.BLACK)


func _centred(font: Font, at: Vector2, text: String, font_size: int, colour: Color) -> void:
	if text == "":
		return
	var w: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	draw_string(font, at - Vector2(w / 2.0, 0.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, colour)


# A gain of half the buying price or more is fully green, none is parchment, a loss greys out
# (a port where the good is cheaper is a place to buy, not a mistake).
static func gain_colour(gain: float, buy: float) -> Color:
	if is_nan(gain) or is_nan(buy) or buy <= 0.0:
		return NO_MARKET
	var t: float = clampf(gain / buy / 0.5, -1.0, 1.0)
	return PAR.lerp(CHEAP, t) if t >= 0.0 else PAR.lerp(MUTED, -t)
