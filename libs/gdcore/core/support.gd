class_name Support
extends RefCounted
## State support (loyalty) of cities, 0..100. Every round each city gets a target
## from the cultural and religious influence of nearby cities (its own country's
## and foreign), its own happiness, unrest in neighboring cities, the capital,
## its garrison and "support" effects; support moves toward the target by a few
## points. Unhappy cities radiate less influence. Low support costs yields and
## growth, and a city in revolt for long enough defects to the strongest
## foreign influence. All numbers come from rules.support.


static func r(world: World, key: String, default: float) -> float:
	return float(world.data.rule("support." + key, default))


## The religion a player's state favors: its own, else the most common in its cities.
static func state_religion(world: World, pid: int) -> String:
	var p: Player = world.player(pid)
	if not p.religion.is_empty():
		return p.religion
	var counts: Dictionary = {}
	for c: City in world.cities_of(pid):
		if not c.religion.is_empty():
			counts[c.religion] = int(counts.get(c.religion, 0)) + 1
	var best: String = ""
	var best_n := 0
	for rel: String in counts:
		if int(counts[rel]) > best_n:
			best_n = int(counts[rel])
			best = rel
	return best


## How much of its influence a city radiates: less when unhappy, little in disorder.
static func emission_factor(world: World, rep: Dictionary, c: City) -> float:
	if bool(rep.get("disorder", false)):
		return r(world, "disorder_emission", 0.25)
	var unhappy: float = float(rep.get("unhappy", 0))
	return clampf(1.0 - unhappy / float(maxi(1, c.size)), 0.25, 1.0)


## Computes targets for every city and moves support toward them. Returns the
## list of [city, new owner] that defect this round.
static func update_all(world: World, reports: Dictionary = {}) -> Array:
	for cid: int in world.cities:
		# Reuse the owner's end-of-turn report when there is one (it is this round's).
		reports[cid] = world.round_reports[cid] if world.round_reports.has(cid) else Economy.compute(world, world.cities[cid])
	world.round_reports.clear()
	var defections: Array = []
	for cid2: int in world.cities:
		var c: City = world.cities[cid2]
		var info: Dictionary = target(world, c, reports)
		c.support_info = info
		var t: int = int(info["target"])
		var step: int = int(r(world, "step", 5))
		var before: int = c.support
		c.support = clampi(c.support + clampi(t - c.support, -step, step), 0, 100)
		if c.has_building(world.palace_id()):
			c.support = maxi(c.support, int(r(world, "capital_min", 30)))
		var unrest: int = int(r(world, "unrest_below", 30))
		if before >= unrest and c.support < unrest:
			world.message(c.owner, "msg_unrest", [c.name])
		if c.support < int(r(world, "revolt_below", 10)):
			c.unrest_turns += 1
		else:
			c.unrest_turns = 0
		if c.unrest_turns >= int(r(world, "revolt_turns", 5)) and not c.has_building(world.palace_id()):
			var held: bool = world.turn - c.captured_turn < int(r(world, "garrison_hold_turns", 10)) and _garrison(world, c) > 0
			var to: int = int(info.get("strongest_foreign", -1))
			if not held and to >= 0 and world.player(to).alive:
				defections.append([c, to])
	return defections


static func _garrison(world: World, c: City) -> int:
	var n := 0
	for u: Unit in world.units_at(c.cell):
		if u.owner == c.owner and world.is_military(u):
			n += 1
	return n


## The target support of a city and its parts (for tooltips and the city screen).
static func target(world: World, c: City, reports: Dictionary) -> Dictionary:
	var radius: int = int(r(world, "radius", 8))
	var w_cult: float = r(world, "culture_weight", 1.0)
	var w_rel: float = r(world, "religion_weight", 4.0)
	var war_mult: float = r(world, "war_multiplier", 1.5)
	var owner: Player = world.player(c.owner)
	var state_rel: String = state_religion(world, c.owner)
	var own_culture := 0.0
	var own_religion := 0.0
	var foreign: Dictionary = {}   # player id -> influence
	for cid: int in world.cities:
		var s: City = world.cities[cid]
		var d: int = world.map.distance(s.cell, c.cell)
		if d > radius:
			continue
		var falloff: float = 1.0 - float(d) / float(radius + 1)
		var rep: Dictionary = reports.get(cid, {})
		var emit: float = emission_factor(world, rep, s) * falloff
		var culture: float = maxf(0.0, float(int((rep.get("totals", {}) as Dictionary).get("culture", 0)))) * w_cult * emit
		var religion: float = (w_rel * emit) if not s.religion.is_empty() else 0.0
		if s.owner == c.owner:
			own_culture += culture
		else:
			var m: float = war_mult if owner.is_at_war(s.owner) else 1.0
			foreign[s.owner] = float(foreign.get(s.owner, 0.0)) + culture * m
		if religion > 0.0:
			if s.religion == state_rel:
				own_religion += religion
			else:
				var founder: int = int((world.religions.get(s.religion, {}) as Dictionary).get("founder", s.owner))
				if founder != c.owner:
					var m2: float = war_mult if owner.is_at_war(founder) else 1.0
					foreign[founder] = float(foreign.get(founder, 0.0)) + religion * m2
	var own: float = own_culture + own_religion
	var foreign_total := 0.0
	var strongest := -1
	var strongest_v := 0.0
	for pid: int in foreign:
		foreign_total += float(foreign[pid])
		if float(foreign[pid]) > strongest_v:
			strongest_v = float(foreign[pid])
			strongest = pid
	var share: float = 100.0 * own / (own + foreign_total + 1.0)
	var rep_c: Dictionary = reports.get(c.id, {})
	var happiness: float = float(int(rep_c.get("happy", 0)) - int(rep_c.get("unhappy", 0))) * r(world, "happiness_per_citizen", 4.0)
	if bool(rep_c.get("disorder", false)):
		happiness -= r(world, "disorder_penalty", 20.0)
	var neighbors := 0.0
	for c2: City in world.cities_of(c.owner):
		if c2 != c and c2.disorder and world.map.distance(c2.cell, c.cell) <= radius:
			neighbors -= r(world, "neighbor_disorder_penalty", 5.0)
	var religion_align := 0.0
	if not c.religion.is_empty():
		religion_align = r(world, "religion_match", 10.0) if c.religion == state_rel else -r(world, "religion_mismatch", 10.0)
	var capital := 0.0
	var cap: City = world.capital_of(c.owner)
	if cap == c:
		capital = r(world, "capital_bonus", 15.0)
	elif cap != null:
		capital = maxf(0.0, r(world, "capital_bonus", 15.0) - float(world.map.distance(cap.cell, c.cell)))
	var garrison: float = minf(float(_garrison(world, c)) * r(world, "garrison_per_unit", 3.0), r(world, "garrison_max", 10.0))
	var ce: Array[Dictionary] = Modifiers.city_effects(world, c)
	var effects: float = float(Modifiers.total(ce, "support"))
	if world.in_war(c.owner):
		effects += float(Modifiers.total(ce, "war_support"))
	var t: float = share + happiness + neighbors + religion_align + capital + garrison + effects
	return {
		"target": clampi(int(roundf(t)), 0, 100), "share": share,
		"own_culture": own_culture, "own_religion": own_religion, "foreign": foreign,
		"strongest_foreign": strongest, "happiness": happiness, "neighbors": neighbors,
		"religion": religion_align, "capital": capital, "garrison": garrison, "effects": effects,
	}


## The target breakdown for one city now (the city screen uses it before the
## first round has filled support_info).
static func preview(world: World, c: City) -> Dictionary:
	var radius: int = int(r(world, "radius", 8))
	var reports: Dictionary = {}
	for cid: int in world.cities:
		var s: City = world.cities[cid]
		if world.map.distance(s.cell, c.cell) <= radius:
			reports[cid] = Economy.compute(world, s)
	return target(world, c, reports)


## Yield percent change from support (negative when wavering or in unrest).
static func yield_pct(world: World, c: City) -> int:
	if c.support < int(r(world, "unrest_below", 30)):
		return -int(r(world, "unrest_pct", 25))
	if c.support < int(r(world, "wavering_below", 60)):
		return -int(r(world, "wavering_pct", 10))
	return 0
