class_name StatePolicy
extends RefCounted
## State policy: the dictator's dials. Each axis (rules.state_policy.axes) runs
## from 0 (free, liberal) to the top level (total control): propaganda, imposed
## state religion, persecution of the opposition, state monopolies and the
## militarization of society, plus state education (not a measure of control).
## Every level carries effects (the usual Modifiers
## kinds plus growth_pct, war_support, revolt_pct, great_people_pct) that hit
## science, creativity, discipline, stability, the reaction to wars, state
## support and the birth rate.
##
## A government bounds each axis (governments state_policy: { min, max }); a
## level may need a tech or civic (level requires_tech / requires_civic). An
## axis moves at most one step per turn. The freedom index (0..100) is the
## mirror image of all axes; together with education, medicine and wealth it
## lowers the birth rate (see birth_pct): free, educated, healthy, rich
## societies have fewer children.
##
## Player.state_policy: axis id -> level; Player.state_policy_turn: axis id ->
## turn of its last change.


static func _rule(world: World, key: String, default: Variant) -> Variant:
	return world.data.rule("state_policy." + key, default)


static func axes(world: World) -> Array:
	return _rule(world, "axes", [])


static func axis_ids(world: World) -> Array[String]:
	var out: Array[String] = []
	for a: Dictionary in axes(world):
		out.append(str(a["id"]))
	return out


static func axis(world: World, axis_id: String) -> Dictionary:
	for a: Dictionary in axes(world):
		if str(a["id"]) == axis_id:
			return a
	return {}


static func top_level(world: World, axis_id: String) -> int:
	return maxi(0, (axis(world, axis_id).get("levels", []) as Array).size() - 1)


static func level_info(world: World, axis_id: String, lvl: int) -> Dictionary:
	var levels: Array = axis(world, axis_id).get("levels", [])
	if lvl < 0 or lvl >= levels.size():
		return {}
	return levels[lvl]


## The level the player holds on an axis (the axis default when unset).
static func level(world: World, pid: int, axis_id: String) -> int:
	var p: Player = world.player(pid)
	var a: Dictionary = axis(world, axis_id)
	var lvl: int = int(p.state_policy.get(axis_id, int(a.get("default", 1))))
	return clampi(lvl, 0, top_level(world, axis_id))


## Lowest and highest level the current government allows on an axis.
static func bounds(world: World, pid: int, axis_id: String) -> Vector2i:
	var gov: Dictionary = world.data.find("governments", world.player(pid).government)
	var sp: Dictionary = gov.get("state_policy", {})
	var top: int = top_level(world, axis_id)
	var lo: int = clampi(int((sp.get("min", {}) as Dictionary).get(axis_id, 0)), 0, top)
	var hi: int = clampi(int((sp.get("max", {}) as Dictionary).get(axis_id, top)), lo, top)
	return Vector2i(lo, hi)


## Whether the player has what a level needs (a tech or a civic).
static func unlocked(world: World, pid: int, axis_id: String, lvl: int) -> bool:
	var info: Dictionary = level_info(world, axis_id, lvl)
	if info.is_empty():
		return false
	var p: Player = world.player(pid)
	if info.has("requires_tech") and not p.knows(str(info["requires_tech"])):
		return false
	if info.has("requires_civic") and not p.civics.has(str(info["requires_civic"])):
		return false
	return true


## Why a step is refused ("" when it is allowed).
static func step_block(world: World, pid: int, axis_id: String, delta: int) -> String:
	if not axis_ids(world).has(axis_id) or absi(delta) != 1:
		return "sp_block_invalid"
	var p: Player = world.player(pid)
	if p.anarchy_turns > 0:
		return "sp_block_anarchy"
	if int(p.state_policy_turn.get(axis_id, -1)) == world.turn:
		return "sp_block_turn"
	var to: int = level(world, pid, axis_id) + delta
	var b: Vector2i = bounds(world, pid, axis_id)
	if to < b.x or to > b.y:
		return "sp_block_government"
	if not unlocked(world, pid, axis_id, to):
		return "sp_block_locked"
	return ""


static func can_step(world: World, pid: int, axis_id: String, delta: int) -> bool:
	return step_block(world, pid, axis_id, delta).is_empty()


## Moves an axis one level up (+1) or down (-1).
static func step(world: World, pid: int, axis_id: String, delta: int) -> bool:
	if not can_step(world, pid, axis_id, delta):
		return false
	var p: Player = world.player(pid)
	var to: int = level(world, pid, axis_id) + delta
	p.state_policy[axis_id] = to
	p.state_policy_turn[axis_id] = world.turn
	world.event.emit("state_policy", {"player": pid, "axis": axis_id, "level": to})
	world.changed.emit()
	return true


## Brings every axis inside the bounds of the government (after a revolution).
static func clamp_all(world: World, pid: int) -> void:
	var p: Player = world.player(pid)
	for id: String in axis_ids(world):
		var b: Vector2i = bounds(world, pid, id)
		var lvl: int = level(world, pid, id)
		var to: int = clampi(lvl, b.x, b.y)
		if to != lvl or p.state_policy.has(id):
			p.state_policy[id] = to


## 0 (total control) .. 100 (full liberty): the mirror image of the axes of
## control (axes with freedom: false, such as education, do not count).
static func freedom(world: World, pid: int) -> int:
	var sum := 0
	var top := 0
	for a: Dictionary in axes(world):
		if not bool(a.get("freedom", true)):
			continue
		var id: String = str(a["id"])
		sum += level(world, pid, id)
		top += top_level(world, id)
	if top == 0:
		return 50
	return 100 - sum * 100 / top


## Player-level effects of all axes, for Modifiers.
static func effects(world: World, p: Player) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if p.barbarian:
		return out
	for id: String in axis_ids(world):
		var lvl: int = level(world, p.id, id)
		for e: Dictionary in level_info(world, id, lvl).get("effects", []):
			var d: Dictionary = e.duplicate()
			d["source_type"] = "state_policy"
			d["source"] = "%s:%d" % [id, lvl]
			out.append(d)
	return out


## Sum of one effect kind over the axes alone (cheap: no buildings walked).
static func total(world: World, pid: int, kind: String) -> int:
	return Modifiers.total(effects(world, world.player(pid)), kind)


# ---------------------------------------------------------------- birth rate

## The birth rate of a city in percent of the normal one (100), with its parts:
## { pct, policy, freedom, education, medicine, wealth }. Food a city needs to
## grow scales by 100 / pct. trade: the city's trade this turn (its wealth).
static func birth(world: World, city: City, effects: Array[Dictionary], trade: int) -> Dictionary:
	var demo: Dictionary = _rule(world, "demography", {})
	var policy: int = Modifiers.total(effects, "growth_pct")
	var free_pts: int = freedom(world, city.owner) - int(demo.get("freedom_from", 50))
	var free_part: int = -maxi(0, free_pts) * int(demo.get("freedom_pct_per_10", 3)) / 10
	var education := 0
	var edu: Dictionary = demo.get("education", {})
	var medicine := 0
	var med: Dictionary = demo.get("medicine", {})
	for b: String in city.buildings:
		education -= int(edu.get(b, 0))
		medicine -= int(med.get(b, 0))
	education = maxi(education, -int(demo.get("education_max", 20)))
	medicine = maxi(medicine, -int(demo.get("medicine_max", 20)))
	var per_citizen: int = trade / maxi(1, city.size)
	var wealth: int = -clampi((per_citizen - int(demo.get("wealth_from", 2))) * int(demo.get("wealth_pct", 3)), 0, int(demo.get("wealth_max", 20)))
	var pct: int = 100 + policy + free_part + education + medicine + wealth
	pct = clampi(pct, int(demo.get("min_pct", 40)), int(demo.get("max_pct", 160)))
	return {"pct": pct, "policy": policy, "freedom": free_part, "education": education, "medicine": medicine, "wealth": wealth}


# ---------------------------------------------------------------- summary

## What the axes do in total, by outcome, for the policy screen:
## science, creativity, discipline, stability, war_reaction, support, birth, gold.
static func summary(world: World, pid: int) -> Dictionary:
	var e: Array[Dictionary] = effects(world, world.player(pid))
	return {
		"science": Modifiers.total(e, "yield_pct", {"yield": "science"}),
		"creativity": Modifiers.total(e, "yield_pct", {"yield": "culture"}) + Modifiers.total(e, "great_people_pct"),
		"discipline": Modifiers.total(e, "unit_strength_pct") / 2 + Modifiers.total(e, "production_pct", {"target": "unit"}) / 5,
		"stability": Modifiers.total(e, "content") * 5 - Modifiers.total(e, "revolt_pct") / 5,
		"war_reaction": Modifiers.total(e, "war_support") - Modifiers.total(e, "war_unhappiness") * 5,
		"support": Modifiers.total(e, "support"),
		"birth": Modifiers.total(e, "growth_pct"),
		"gold": Modifiers.total(e, "yield_pct", {"yield": "gold"}),
	}


# ---------------------------------------------------------------- AI

## The level an AI wants on an axis: the middle of what its government allows,
## pushed by war, unrest and its victory goal.
static func ai_target(world: World, pid: int, axis_id: String) -> int:
	var p: Player = world.player(pid)
	var b: Vector2i = bounds(world, pid, axis_id)
	var t: int = (b.x + b.y) / 2
	var war: bool = world.in_war(pid)
	var unrest := false
	for c: City in world.cities_of(pid):
		if c.support < int(world.data.rule("support.wavering_below", 60)):
			unrest = true
			break
	match axis_id:
		"propaganda":
			t += (1 if war else 0) + (1 if unrest else 0)
		"religion":
			t += 1 if p.ai_goal == "religion" else (-1 if p.ai_goal == "science" else 0)
		"repression":
			t += (1 if unrest else 0) - (1 if p.ai_goal in ["science", "culture"] else 0)
		"monopolies":
			t += 0
		"education":
			t += (1 if p.ai_goal in ["science", "culture"] else 0) - (1 if p.gold < 0 else 0)
		"militarization":
			t += (1 if war else 0) + (1 if p.ai_goal == "conquest" else 0) - (1 if p.ai_goal == "science" else 0)
	return clampi(t, b.x, b.y)


## Moves each axis one step toward the AI's target.
static func ai_update(world: World, pid: int) -> void:
	clamp_all(world, pid)
	for id: String in axis_ids(world):
		var cur: int = level(world, pid, id)
		var t: int = ai_target(world, pid, id)
		if t != cur:
			step(world, pid, id, signi(t - cur))
