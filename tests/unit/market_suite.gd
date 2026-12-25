extends RefCounted

const Market = preload("res://scripts/sim/market.gd")


func run(t) -> Dictionary:
	t.begin("market")
	var m: Dictionary = Market.make(10.0, 20.0, 10.0)
	t.assert_close("price is base at target stock", 10.0, Market.price_at(m, m["target"]))
	t.assert_true("price falls as stock rises", Market.price_at(m, 100.0) > Market.price_at(m, 200.0))
	t.assert_close("price capped at P_MAX x base", 40.0, Market.price_at(m, 0.0))
	t.assert_close("price floored at P_MIN x base", 2.5, Market.price_at(m, 1e9))
	t.assert_close("stock_for_price inverts price_at", 123.0, Market.stock_for_price(m, Market.price_at(m, 123.0)), 1e-6)

	# Autarky is a steady state: production equals consumption at the starting stock.
	var flow: Dictionary = Market.step(m, 1.0, 1.0)
	t.assert_close("autarky: produced == consumed", flow["produced"], flow["consumed"], 1e-9)
	t.assert_true("exporter's autarky price is below base", Market.price(m) < 10.0)

	var importer: Dictionary = Market.make(10.0, 0.0, 15.0)
	t.assert_close("pure importer starts at the price cap", 40.0, Market.price(importer), 1e-6)
	for i in 20:
		Market.step(importer, 1.0, 1.0)
	t.assert_true("pure importer never goes negative", float(importer["stock"]) >= 0.0)

	var thin: Dictionary = Market.make(40.0, 0.0, 2.0)
	t.assert_close("thin market is held to the minimum depth", Market.MIN_TARGET, float(thin["target"]))

	var shocked: Dictionary = Market.make(10.0, 20.0, 10.0)
	var before: float = Market.price(shocked)
	for i in 10:
		Market.step(shocked, 0.3, 1.0)
	t.assert_true("supply shock raises price", Market.price(shocked) > before)
	return t.end()
