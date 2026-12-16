class_name Advisor
extends RefCounted
## The advisor's first-steps tips: each shows once per game when its moment
## comes, one per turn, only when no other window is open. Turned off from the
## tip itself (settings.advisor).

## [tip key, condition]
static func _tips(game: GameScreen) -> Array:
	var w: World = game.world
	var p: Player = w.player(game.human)
	var cities: Array[City] = w.cities_of(game.human)
	return [
		["adv_found_city", cities.is_empty()],
		["adv_production", not cities.is_empty() and cities[0].production.is_empty()],
		["adv_research", not cities.is_empty() and p.research.is_empty()],
		["adv_explore", w.turn >= 4],
		["adv_terrain", w.turn >= 8],
		["adv_districts", not cities.is_empty() and cities[0].size >= 3],
		["adv_contact", not p.met.is_empty()],
		["adv_wonders", p.knows("masonry")],
		["adv_climate", w.turn >= 25],
		["adv_trade", p.knows("trade")],
		["adv_great_people", not p.gp_count.is_empty()],
		["adv_strategic", p.knows("iron_working") or p.knows("horseback_riding")],
		["adv_aircraft", p.knows("flight")],
		["adv_victory", w.era_index(p.era) >= w.era_index("industrial")],
		["adv_climate_change", w.warming >= 0.5],
	]


static func check(game: GameScreen) -> void:
	var w: World = game.world
	if not Prefs.advisor or not bool(w.settings.get("advisor", true)) or not game.dialogs.get_children().is_empty():
		return
	var seen: Array = w.settings.get("tips_seen", [])
	for tip: Array in _tips(game):
		if bool(tip[1]) and not seen.has(tip[0]):
			seen.append(tip[0])
			w.settings["tips_seen"] = seen
			Dialogs.advice(game, str(tip[0]))
			return
