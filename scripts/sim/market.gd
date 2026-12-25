extends RefCounted

# One city's market for one good. Price is set by stock relative to a target
# (about TARGET_WEEKS of turnover); production and consumption respond to price.
# With no trade, a market settles at its autarky price where production = consumption.

const EPS: float = 0.7          # price elasticity with respect to stock
const ETA: float = 1.0          # demand elasticity
const SIGMA: float = 0.5        # supply elasticity
const TARGET_WEEKS: float = 8.0
const P_MIN: float = 0.25       # price floor and cap, as multiples of base
const P_MAX: float = 4.0
const LOCAL_USE: float = 0.5    # default home consumption of a produced good, share of output
# Minimum market depth, in units of stock at the base price. Without it, a 5-unit cargo lot
# is 20-30% of a tiny market and houses ping-pong goods between neighbouring small ports.
const MIN_TARGET: float = 40.0


static func make(base: float, q0: float, c0: float) -> Dictionary:
	var m: Dictionary = {"base": base, "q0": q0, "c0": c0,
		"target": maxf(TARGET_WEEKS * maxf(q0, c0), MIN_TARGET), "stock": 0.0}
	m["stock"] = autarky_stock(m)
	return m


static func price_at(m: Dictionary, stock: float) -> float:
	var ratio: float = float(m["target"]) / maxf(stock, 1e-6)
	return float(m["base"]) * clampf(pow(ratio, EPS), P_MIN, P_MAX)


static func price(m: Dictionary) -> float:
	return price_at(m, float(m["stock"]))


# Inverse of price_at inside the clamp band; used by merchants to estimate stock from a quote.
static func stock_for_price(m: Dictionary, p: float) -> float:
	var r: float = clampf(p / float(m["base"]), P_MIN, P_MAX)
	return float(m["target"]) * pow(r, -1.0 / EPS)


static func autarky_price(m: Dictionary) -> float:
	if float(m["q0"]) <= 0.0:
		return float(m["base"]) * P_MAX
	var r: float = pow(float(m["c0"]) / float(m["q0"]), 1.0 / (SIGMA + ETA))
	return float(m["base"]) * clampf(r, P_MIN, P_MAX)


static func autarky_stock(m: Dictionary) -> float:
	return stock_for_price(m, autarky_price(m))


# Advance one week. Returns {"produced", "consumed"} for conservation accounting.
static func step(m: Dictionary, prod_mult: float, cons_mult: float) -> Dictionary:
	var r: float = price(m) / float(m["base"])
	var produced: float = float(m["q0"]) * pow(r, SIGMA) * prod_mult
	var wanted: float = float(m["c0"]) * pow(r, -ETA) * cons_mult
	var available: float = float(m["stock"]) + produced
	var consumed: float = minf(wanted, available)
	m["stock"] = available - consumed
	return {"produced": produced, "consumed": consumed}
