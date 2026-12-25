extends Control

# The price ledger: every port's known price of every good, each set against buying in
# `from_port`. Drawing only: every number comes from view_model.gd. Set the vars, then call
# queue_redraw() after each change.

signal cell_clicked(city: String, good: String)
signal port_clicked(city: String)

const VM = preload("res://scripts/ui/view_model.gd")
const MapView = preload("res://scripts/ui/map_view.gd")

const PAD: float = 10.0
const HEAD_H: float = 32.0
const FOOT_H: float = 46.0
const PORT_W: float = 200.0
const PAPER: Color = Color("16283a")
const RULE: Color = Color(0.75, 0.82, 0.9, 0.12)
const FROM_ROW: Color = Color(0.95, 0.76, 0.31, 0.16)
const PICKED: Color = Color(0.95, 0.92, 0.85, 0.08)
const OLD_NEWS_WEEKS: float = 8.0   # news this old is drawn at its faintest
const FULL_GREEN_PER_WEEK: float = 100.0   # a best load clearing this much a week is fully green

var world = null
var house: Dictionary = {}
var from_port: String = ""
var good: String = ""
var selected_city: String = ""


func _row_h() -> float:
	return (size.y - HEAD_H - FOOT_H - PAD) / float(maxi(1, world.city_ids.size()))


func _col_w() -> float:
	return (size.x - PORT_W - 2.0 * PAD) / float(maxi(1, world.goods.size()))


func _gui_input(event: InputEvent) -> void:
	if world == null or not (event is InputEventMouseButton):
		return
	if event.button_index != MOUSE_BUTTON_LEFT or not event.pressed:
		return
	var row: int = int(floor((event.position.y - PAD - HEAD_H) / _row_h()))
	if event.position.y < PAD + HEAD_H or row < 0 or row >= world.city_ids.size():
		return
	var city: String = world.city_ids[row]
	var col: int = int(floor((event.position.x - PAD - PORT_W) / _col_w()))
	if event.position.x < PAD + PORT_W:
		port_clicked.emit(city)
	elif col < world.goods.size() and world.markets[city].has(world.goods[col]):
		cell_clicked.emit(city, world.goods[col])


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), PAPER)
	if world == null or from_port == "":
		return
	var font: Font = ThemeDB.fallback_font
	var rh: float = _row_h()
	var cw: float = _col_w()
	var x0: float = PAD + PORT_W
	var y0: float = PAD + HEAD_H
	var from_name: String = VM.city_name(world, from_port)
	draw_string(font, Vector2(PAD, PAD + 20.0), "Buying in %s" % from_name, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, MapView.GOLD)
	for j in world.goods.size():
		var g: String = world.goods[j]
		if g == good:
			draw_rect(Rect2(x0 + j * cw, PAD, cw, size.y - PAD - FOOT_H), PICKED)
		_centred(font, Vector2(x0 + (j + 0.5) * cw, PAD + 20.0), VM.good_name(world, g), 16, MapView.INK)
	var rows: Array = VM.ledger(world, house, from_port)
	for i in rows.size():
		var r: Dictionary = rows[i]
		var y: float = y0 + i * rh
		var is_from: bool = r["city"] == from_port
		if is_from:
			draw_rect(Rect2(PAD, y, size.x - 2.0 * PAD, rh), FROM_ROW)
		draw_line(Vector2(PAD, y), Vector2(size.x - PAD, y), RULE, 1.0)
		if r["city"] == selected_city:
			draw_rect(Rect2(PAD, y, 3.0, rh), MapView.INK)
		draw_string(font, Vector2(PAD + 10.0, y + rh * 0.5 - 2.0), r["name"], HORIZONTAL_ALIGNMENT_LEFT, -1, 16,
			MapView.GOLD if is_from else MapView.INK)
		var sub: String = "you buy here, %s" % VM.age_label(r["age"]) if is_from else "%d wk sail, news %s" % [r["weeks_from"], VM.age_label(r["age"])]
		draw_string(font, Vector2(PAD + 10.0, y + rh * 0.5 + 14.0), sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, MapView.DIM)
		var fade: float = lerpf(1.0, 0.55, clampf(float(r["age"]) / OLD_NEWS_WEEKS, 0.0, 1.0))
		for j in world.goods.size():
			var g: String = world.goods[j]
			if not r["cells"].has(g):
				continue
			_cell(font, Rect2(x0 + j * cw, y, cw, rh), r["cells"][g], r["weeks_from"], is_from, fade)
	draw_string(font, Vector2(PAD, size.y - FOOT_H + 18.0),
		"Top: the price your last letter gave. Below, \"+32 on 15\": the best load from %s is 15, clearing 32 after toll and voyage. Green pays." % from_name,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 13, MapView.DIM)
	draw_string(font, Vector2(PAD, size.y - FOOT_H + 36.0),
		"\"-3.1 each\": no lot pays; it is that much cheaper there. Gold dot: the port makes it. Arrow: rising or falling. Click a port name to buy from there.",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 13, MapView.DIM)


func _cell(font: Font, box: Rect2, cell: Dictionary, weeks: int, is_from: bool, fade: float) -> void:
	var gain: float = cell["gain"]
	var load: Dictionary = cell["load"]
	var pays: bool = not is_from and load["profit"] > 0.0
	if pays:
		var fill: Color = MapView.CHEAP
		fill.a = 0.12 + 0.5 * clampf(load["profit"] / float(maxi(1, weeks)) / FULL_GREEN_PER_WEEK, 0.0, 1.0)
		draw_rect(box.grow(-2.0), fill)
	var mid: Vector2 = box.position + box.size * 0.5
	var ink: Color = MapView.INK
	ink.a = fade
	var price: String = "%.1f" % cell["known"]
	_centred(font, mid + Vector2(0.0, -2.0), price, 16, ink)
	var half: float = font.get_string_size(price, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x * 0.5
	if cell["trend"] != 0:
		var tip: Vector2 = mid + Vector2(half + 10.0, -8.0)
		var d: float = -5.0 if cell["trend"] > 0 else 5.0
		draw_colored_polygon(PackedVector2Array([tip + Vector2(-4.0, -d * 0.5), tip + Vector2(4.0, -d * 0.5), tip + Vector2(0.0, d * 0.5 + d * 0.4)]),
			ink)
	if cell["produces"]:
		draw_circle(mid + Vector2(-half - 9.0, -8.0), 3.0, MapView.GOLD)
	var under: String = "buy"
	if not is_from:
		under = "%+d on %d" % [roundi(load["profit"]), int(load["qty"])] if load["qty"] > 0.0 else ("" if is_nan(gain) else "%+.1f each" % gain)
	var under_ink: Color = MapView.INK if pays else MapView.DIM
	under_ink.a = fade
	_centred(font, mid + Vector2(0.0, 14.0), under, 13, under_ink)


func _centred(font: Font, at: Vector2, text: String, font_size: int, colour: Color) -> void:
	if text == "":
		return
	var w: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	draw_string(font, at - Vector2(w / 2.0, 0.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, colour)
