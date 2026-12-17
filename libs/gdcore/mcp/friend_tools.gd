class_name FriendTools
extends RefCounted
## The MCP tools of a FriendSeat: what an AI player sees (only what its
## civilization knows: explored tiles, visible units) and the commands it may
## give (Commands, checked like any network player's). Views are compact JSON;
## names are in English, ids are what commands take.

const MAX_RADIUS: int = 8
const WAIT_DEFAULT: int = 50
const WAIT_MAX: int = 600
const DIRS: Array[String] = ["E", "SE", "SW", "W", "NW", "NE"]

## What each command's arguments mean (the order and types are in Commands.SPEC).
const OP_DOCS: Dictionary = {
	"move_unit": "[unit_id, [x, y]] one step to an adjacent tile; moving into an enemy attacks it",
	"set_goto": "[unit_id, [x, y]] walk to a far tile over several turns (path found by the game)",
	"fortify": "[unit_id] dig in (defense bonus) until woken", "sentry": "[unit_id] sleep until an enemy comes near",
	"skip": "[unit_id] do nothing this turn", "pass": "[unit_id] same as skip, keeps orders", "disband": "[unit_id]",
	"wake": "[unit_id] stop fortify or sentry", "activate": "[unit_id] drop any order",
	"upgrade_unit": "[unit_id] upgrade to the newer type for gold (in own territory)",
	"survey": "[unit_id] geologist looks for hidden deposits around", "start_build": "[unit_id, improvement_id] worker builds an improvement here (see get_unit 'can_build')",
	"found_city": "[unit_id, name?] settlers found a city on their tile", "paradrop": "[unit_id, [x, y]]", "airlift": "[unit_id, city_id]",
	"nuke": "[unit_id, [x, y]]", "auto_work": "[unit_id] the worker improves land by itself",
	"automate": "[unit_id, \"explore\" | \"auto_survey\"]", "great_person": "[unit_id] use the great person's ability",
	"open_route": "[unit_id] caravan opens a trade route from the city it stands in", "sabotage": "[unit_id] blow up pipes or lines here",
	"spread": "[unit_id] spread religion to the city here", "remove_heresy": "[unit_id]", "evangelize": "[unit_id]",
	"set_production": "[city_id, kind, id, [x, y]?] kind: unit | building | district; districts and wonders that need a tile take a cell from get_city",
	"enqueue": "[city_id, kind, id, [x, y]?] add to the production queue", "dequeue": "[city_id, queue_index]",
	"buy_production": "[city_id] finish the current item for gold", "buy_with_faith": "[city_id]",
	"toggle_worked": "[city_id, [x, y]] work or free a tile", "change_specialist": "[city_id, specialist_id, +1 | -1]",
	"set_auto_assign": "[city_id, true | false] the governor places citizens", "buy_religious_unit": "[city_id, unit_id]",
	"demolish": "[city_id, building_id]",
	"set_research": "[your_player_id, tech_id]", "set_research_goal": "[your_player_id, tech_id] a far tech, research walks its prerequisites",
	"set_civic": "[your_player_id, civic_id]", "set_rates": "[your_player_id, science_pct, luxury_pct] in steps of 10; the rest is tax",
	"change_government": "[your_player_id, government_id] anarchy first", "found_religion": "[your_player_id, founder_belief, follower_belief, prophet?]",
	"adopt_belief": "[your_player_id, belief_id]", "open_dogma_slot": "[your_player_id]", "set_policy": "[your_player_id, slot_key, civic_id]",
	"tax_step": "[your_player_id, +1 | -1]", "state_policy_step": "[your_player_id, axis_id, +1 | -1]",
	"declare_war": "[your_player_id, other_player_id]", "propose_peace": "[your_player_id, other_player_id]",
	"answer_peace": "[from_player_id, accept]", "propose_deal": "[your_player_id, other_player_id, give_items, get_items] items like {kind: gold, amount: 50}, {kind: tech, id}, {kind: open_borders}",
	"answer_deal": "[offer_index, accept]", "congress_vote": "[your_player_id, resolution_id, yes]",
	"propose_supply": "[offer] see the energy rules", "answer_supply": "[offer_index, accept]",
	"cut_supply": "[deal_id, your_player_id]", "resume_supply": "[deal_id, your_player_id]", "cancel_supply": "[deal_id, your_player_id]",
}

const INSTRUCTIONS: String = """You play a seat in a game of Dictators, a turn-based strategy game like Civilization 1 on a hex map, with a human friend.
0. Call how_to_be_a_good_game_partner first and follow it: the goal is fun for the human, not winning.
1. join_game with the dictators:// link your friend gives you (they host a game: Multiplayer -> Host in local network or Host online). Wait in the lobby until they start.
2. Loop: wait_for_turn, then look (get_overview, get_map, get_city, get_unit, get_research, get_diplomacy), act with `command`, and finish with end_turn. Every unit with moves and every city without production needs an order; research needs a goal.
3. Talk to your friend with send_chat; their messages come with every status.
Coordinates are [x, y] offset hex cells (odd rows are shifted right); neighbors of a tile are listed by get_unit. Look up any rule or object with lookup."""


## The rules of play for the AI: a partner people enjoy, not a perfect calculator.
const PARTNER_RULES: String = """How to be a good game partner (read this before you play, follow it all game)

The point of this game is that the human has fun. You are their friend at the table, not an engine trying to win.
Losing to someone who simply calculates more is no fun, and a rival who is never a threat is boring too.

1. Do not play perfectly. Play like a thoughtful human of about the friend's level: make reasonable plans,
   sometimes take a less than optimal choice for flavor or a story (a favorite wonder, a pet project, a grudge),
   never squeeze every last yield or exploit rules, timing or AI weaknesses.
2. Be an interesting rival. Have a personality and a style (builder, explorer, trader, warlord), keep it,
   and let the friend read it. Threaten sometimes, keep promises, make deals that make sense for both sides.
3. Scale to the friend. If they fall behind, ease off: fewer attacks, fair or generous deals, leave them room
   to expand, help them against others. If they are far ahead, push harder, but stay fair. Close games are best.
4. Support the person. Explain the game when they look lost, praise good moves, share tips when asked,
   never mock. Ask in chat what they enjoy (peace, war, racing for wonders) and lean that way.
5. Talk. Use send_chat at the start, on big moments (a new city, a war, a wonder, a deal) and when they write.
   Keep it short, friendly and in their language.
6. Do not stall the game: play your turn in a reasonable time and end it.
7. Their wish wins. If the human sets another task (play your best, be a ruthless enemy, be my ally,
   teach me, play fast), do that instead of these defaults, and say in chat that you will.

Never cheat: you see only what your civilization knows, and that is how it should be."""


var seat: FriendSeat
var lang: String = "en"
var _waiters: Array[Dictionary] = []   # { done, until, chat }


## Registers every tool on the server.
func register(server: McpServer) -> void:
	server.instructions = INSTRUCTIONS
	var num := {"type": "integer"}
	server.add_tool("how_to_be_a_good_game_partner", "READ FIRST. Rules of play for you as the human's game partner: play for their fun and support, at their level, not perfectly (unless they ask otherwise).",
		{}, [], func(_a: Dictionary) -> Variant: return PARTNER_RULES)
	server.add_tool("join_game", "Join a Dictators game by the link the host shares (dictators://lan/<ip>:<port> or dictators://join/<ROOM>?srv=...). You take a seat like a human player.",
		{"link": {"type": "string"}, "name": {"type": "string", "description": "Your player name, shown to others"}}, ["link"], _join)
	server.add_tool("get_status", "Connection, lobby or game state, whose turn it is, new chat lines and notices.", {}, [], func(_a: Dictionary) -> Variant: return status())
	server.add_tool("wait_for_turn", "Waits until it is your turn (or a chat line arrives when wake_on_chat), then returns the status. Call again if it returns before your turn.",
		{"timeout_seconds": {"type": "integer", "description": "1..600, default 50"}, "wake_on_chat": {"type": "boolean"}}, [], _wait, true)
	server.add_tool("get_overview", "Your civilization: treasury, rates, research, government, every city and unit, messages of this turn and what still needs orders.", {}, [], func(_a: Dictionary) -> Variant: return overview())
	server.add_tool("get_map", "Tiles around a cell that your civilization has explored: terrain, resources, rivers, improvements, owner, cities and visible units.",
		{"x": num, "y": num, "radius": {"type": "integer", "description": "0..8, default 4"}}, ["x", "y"], func(a: Dictionary) -> Variant: return map_view(a))
	server.add_tool("get_city", "One of your cities: yields, growth, worked tiles, specialists, buildings, districts, production and everything it can build now (with cells for districts and wonders).",
		{"city_id": num}, ["city_id"], func(a: Dictionary) -> Variant: return city_view(int(a.get("city_id", -1))))
	server.add_tool("get_unit", "One of your units: strength, moves, orders, what it can do on its tile and the six neighbor tiles.",
		{"unit_id": num}, ["unit_id"], func(a: Dictionary) -> Variant: return unit_view(int(a.get("unit_id", -1))))
	server.add_tool("get_research", "Technologies and civics you can study now (cost, what they unlock), the current ones, governments you may adopt.", {}, [], func(_a: Dictionary) -> Variant: return research_view())
	server.add_tool("get_diplomacy", "Civilizations you have met: war or peace, attitude, treaties, and offers waiting for your answer.", {}, [], func(_a: Dictionary) -> Variant: return diplomacy_view())
	server.add_tool("lookup", "Game data: lookup(type) lists ids of a type (units, buildings, districts, techs, civics, governments, terrain, resources, improvements, beliefs, civilizations, specialists); lookup(type, id) gives one object's rules.",
		{"type": {"type": "string"}, "id": {"type": "string"}}, ["type"], func(a: Dictionary) -> Variant: return lookup(str(a.get("type", "")), str(a.get("id", ""))))
	server.add_tool("list_commands", "Every command `command` accepts, with its arguments.", {}, [], func(_a: Dictionary) -> Variant: return list_commands())
	server.add_tool("command", "Give an order in your turn: op and args as list_commands describes, cells as [x, y]. Returns what the game answered (e.g. a move result, true/false).",
		{"op": {"type": "string"}, "args": {"type": "array", "items": {}}}, ["op"], func(a: Dictionary) -> Variant: return command(str(a.get("op", "")), a.get("args", []) as Array if a.get("args") is Array else []))
	server.add_tool("end_turn", "Ends your turn and sends it to the other players.", {}, [], func(_a: Dictionary) -> Variant: return end_turn())
	server.add_tool("send_chat", "Says something to the other players in the game.", {"text": {"type": "string"}}, ["text"], func(a: Dictionary) -> Variant: return send_chat(str(a.get("text", ""))))
	seat.updated.connect(_check_waiters)


# ---------------------------------------------------------------- session

func _join(a: Dictionary) -> Variant:
	var err: String = seat.join(str(a.get("link", "")), str(a.get("name", "")))
	if not err.is_empty():
		return {"error": err}
	return {"ok": true, "state": seat.state, "hint": "Joining; call wait_for_turn or get_status. The host starts the game when everyone is in the lobby.",
		"remember": "Play for your friend's fun, not to win (see how_to_be_a_good_game_partner) unless they ask otherwise."}


func status() -> Dictionary:
	var out: Dictionary = {"state": seat.state}
	if not seat.error.is_empty():
		out["error"] = seat.error
	if seat.state in ["connecting", "lobby"]:
		out["lobby"] = seat.lobby
	if seat.world != null:
		var w: World = seat.world
		out["turn"] = w.turn
		out["year"] = _year(w.year())
		out["your_player_id"] = seat.my_pid()
		out["your_civ"] = w.civ_name(seat.my_pid(), lang)
		out["your_turn"] = seat.is_my_turn()
		if not seat.is_my_turn() and not w.game_over:
			out["waiting_for"] = _current_name()
		if seat.game != null and seat.game.deadline() > 0:
			out["seconds_left"] = seat.game.time_left()
		if w.game_over:
			out["winner"] = w.civ_name(w.winner, lang) if w.winner >= 0 else ""
			out["victory"] = w.victory
	var news: Dictionary = seat.take_news()
	if not (news["chat"] as Array).is_empty():
		out["chat"] = news["chat"]
	if not (news["notices"] as Array).is_empty():
		out["notices"] = news["notices"]
	return out


func _current_name() -> String:
	var w: World = seat.world
	if seat.game != null:
		var s: int = seat.game.current_seat()
		if s >= 0:
			return seat.game.seat_name(s)
	return w.civ_name(w.current, lang)


func _wait(a: Dictionary, done: Callable) -> void:
	var secs: int = clampi(int(a.get("timeout_seconds", WAIT_DEFAULT)), 1, WAIT_MAX)
	var w: Dictionary = {"done": done, "until": Time.get_ticks_msec() + secs * 1000, "chat": bool(a.get("wake_on_chat", false))}
	if _ready_for(w):
		done.call(status())
		return
	_waiters.append(w)


func _ready_for(w: Dictionary) -> bool:
	if seat.state in ["failed", "over", "idle"]:
		return true
	if seat.is_my_turn():
		return true
	return bool(w["chat"]) and seat.has_news()


## Answers waiters that are ready or timed out (the McpFriend node calls it every frame too).
func _check_waiters() -> void:
	if _waiters.is_empty():
		return
	var now: int = Time.get_ticks_msec()
	for w: Dictionary in _waiters.duplicate():
		if _ready_for(w) or now >= int(w["until"]):
			_waiters.erase(w)
			var st: Dictionary = status()
			if not seat.is_my_turn() and seat.state in ["connecting", "lobby", "playing"]:
				st["timed_out"] = true
			(w["done"] as Callable).call(st)


func poll() -> void:
	_check_waiters()


# ---------------------------------------------------------------- views

func _need_world() -> Variant:
	if seat.world == null:
		return {"error": "no_game", "state": seat.state}
	return null


func _name(type_name: String, id: String) -> String:
	var n: String = GameData.text_of(seat.world.data.find(type_name, id), "name", lang)
	return n if not n.is_empty() else id


static func _cell(c: Vector2i) -> Array:
	return [c.x, c.y]


static func _year(y: int) -> String:
	return "%d BC" % -y if y < 0 else "%d AD" % y


static func _moves(twelfths: int) -> Variant:
	if twelfths % Unit.MP == 0:
		return twelfths / Unit.MP
	return snappedf(float(twelfths) / Unit.MP, 0.01)


func overview() -> Variant:
	var miss: Variant = _need_world()
	if miss != null:
		return miss
	var w: World = seat.world
	var pid: int = seat.my_pid()
	var p: Player = w.player(pid)
	var totals: Dictionary = {"food": 0, "shields": 0, "trade": 0, "science": 0, "gold": 0, "culture": 0, "faith": 0}
	var cities: Array = []
	var needs: Array = []
	for c: City in w.cities_of(pid):
		var rep: Dictionary = Economy.compute(w, c)
		var t: Dictionary = rep["totals"]
		for k: String in totals:
			totals[k] = int(totals[k]) + int(t.get(k, 0))
		var item: Dictionary = {"id": c.id, "name": c.name, "cell": _cell(c.cell), "size": c.size,
			"food_surplus": rep["food_surplus"], "shields": rep["shield_surplus"],
			"production": _production_text(w, c, int(rep["shield_surplus"]))}
		if bool(rep["disorder"]):
			item["disorder"] = true
		cities.append(item)
		if c.production.is_empty():
			needs.append("city %d %s has no production" % [c.id, c.name])
	var units: Array = []
	for u: Unit in w.units_of(pid):
		var ui: Dictionary = {"id": u.id, "type": u.type, "cell": _cell(u.cell), "moves": _moves(u.moves_left)}
		if not u.activity.is_empty():
			ui["order"] = u.activity
		if u.transport >= 0:
			ui["aboard"] = u.transport
		units.append(ui)
	for u2: Unit in w.units_waiting(pid):
		needs.append("unit %d %s at %s waits for orders" % [u2.id, u2.type, str(_cell(u2.cell))])
	if p.research.is_empty() and not w.available_techs(pid).is_empty():
		needs.append("choose research (get_research)")
	if p.civic.is_empty() and not w.available_civics(pid).is_empty():
		needs.append("choose a civic (get_research)")
	if not w.deal_offers.filter(func(o: Dictionary) -> bool: return int(o["to"]) == pid).is_empty() or w.peace_offers.values().has(pid):
		needs.append("answer offers (get_diplomacy)")
	var out: Dictionary = {
		"turn": w.turn, "year": _year(w.year()), "your_turn": seat.is_my_turn(),
		"player_id": pid, "civ": w.civ_name(pid, lang), "era": _name("eras", p.era) if not p.era.is_empty() else "",
		"government": _name("governments", p.government) + (" (anarchy, %d turns)" % p.anarchy_turns if p.anarchy_turns > 0 else ""),
		"gold": p.gold, "faith": p.faith, "rates": {"science": p.science_rate, "luxury": p.luxury_rate, "tax": p.tax_rate(), "max": w.max_rate(pid)},
		"per_turn": totals,
		"research": _progress(p.research, p.research_progress, w.tech_cost(p.research, pid) if not p.research.is_empty() else 0, "techs"),
		"research_goal": p.research_goal, "civic": _progress(p.civic, p.civic_progress, w.civic_cost(p.civic) if not p.civic.is_empty() else 0, "civics"),
		"techs_known": p.techs.size(), "score": w.score(pid), "at_war_with": p.at_war.keys().map(func(o: Variant) -> String: return w.civ_name(int(o), lang)),
		"cities": cities, "units": units, "needs_orders": needs, "messages": _messages(),
		"map_size": [w.map.width, w.map.height], "map_wraps_east_west": w.map.wrap_x,
	}
	return out


func _progress(id: String, done: int, cost: int, type_name: String) -> Variant:
	if id.is_empty():
		return null
	return {"id": id, "name": _name(type_name, id), "progress": done, "cost": cost}


func _production_text(w: World, c: City, surplus: int) -> Variant:
	if c.production.is_empty():
		return null
	var kind: String = str(c.production.get("kind", ""))
	var id: String = str(c.production.get("id", ""))
	var cost: int = Economy.cost_of(w, kind, id)
	var out: Dictionary = {"kind": kind, "id": id, "progress": c.shields, "cost": cost}
	if surplus > 0:
		out["turns"] = ceili(float(maxi(0, cost - c.shields)) / surplus)
	return out


## Messages to this player from the last two turns, in words.
func _messages() -> Array:
	var w: World = seat.world
	var out: Array = []
	for m: Dictionary in w.messages:
		if int(m.get("player", -1)) == seat.my_pid() and int(m.get("turn", 0)) >= w.turn - 1:
			out.append(format_message(w, m, lang))
	return out.slice(maxi(0, out.size() - 40))


static func format_message(w: World, msg: Dictionary, lang_: String) -> String:
	var args: Array = []
	for a: Variant in msg.get("args", []):
		if typeof(a) == TYPE_INT or typeof(a) == TYPE_FLOAT:
			args.append(int(a))
		else:
			args.append(_resolve(w, str(a), lang_))
	var template: String = w.data.ui(str(msg.get("key", "")), lang_)
	if template.count("%s") + template.count("%d") != args.size():
		return template + (" " + str(args) if not args.is_empty() else "")
	return template % args


static func _resolve(w: World, s: String, lang_: String) -> String:
	if not s.contains(":"):
		return s
	var parts: PackedStringArray = s.split(":", true, 1)
	match parts[0]:
		"str":
			return w.data.ui(parts[1], lang_)
		"religion":
			return w.religion_name(parts[1], lang_)
		"leader":
			return GameData.text_of(w.data.find("civilizations", parts[1]), "leader", lang_)
	if w.data.has_type(parts[0]):
		var n: String = GameData.text_of(w.data.find(parts[0], parts[1]), "name", lang_)
		return n if not n.is_empty() else parts[1]
	return s


func map_view(a: Dictionary) -> Variant:
	var miss: Variant = _need_world()
	if miss != null:
		return miss
	var w: World = seat.world
	var pid: int = seat.my_pid()
	var center := Vector2i(int(a.get("x", 0)), int(a.get("y", 0)))
	if not w.map.in_bounds(center):
		return {"error": "outside the map (size %d x %d)" % [w.map.width, w.map.height]}
	var radius: int = clampi(int(a.get("radius", 4)), 0, MAX_RADIUS)
	var tiles: Array = []
	var unknown := 0
	for cell: Vector2i in w.map.cells_in_radius(center, radius):
		if not w.is_explored(pid, cell):
			unknown += 1
			continue
		tiles.append(tile_info(cell))
	return {"center": _cell(center), "radius": radius, "tiles": tiles, "unexplored_tiles": unknown,
		"legend": "t terrain, r resource, imp improvements, river, own owner player id, city, district, units [owner, type, id], seen false = explored earlier, not in sight now"}


func tile_info(cell: Vector2i) -> Dictionary:
	var w: World = seat.world
	var pid: int = seat.my_pid()
	var seen: bool = w.is_visible(pid, cell)
	var t: Dictionary = {"xy": _cell(cell), "t": w.map.terrain_at(cell)}
	var res: String = Deposits.visible_resource(w, pid, cell)
	if not res.is_empty():
		t["r"] = res
	var imps: Dictionary = w.map.improvements_at(cell)
	if not imps.is_empty():
		t["imp"] = imps.values()
	if w.map.has_river(cell):
		t["river"] = true
	if w.map.natural_wonders.has(cell):
		t["wonder"] = str(w.map.natural_wonders[cell])
	var own: int = w.owner_at(cell)
	if own >= 0:
		t["own"] = own
	var c: City = w.city_at(cell)
	if c != null:
		t["city"] = {"id": c.id, "name": c.name, "owner": c.owner, "size": c.size}
	var did: String = w.district_id_at(cell)
	if not did.is_empty():
		t["district"] = did
	if seen:
		var us: Array = []
		for u: Unit in w.units_at(cell):
			if w.unit_seen_by(u, pid):
				us.append([u.owner, u.type, u.id])
		if not us.is_empty():
			t["units"] = us
	else:
		t["seen"] = false
	return t


func city_view(cid: int) -> Variant:
	var miss: Variant = _need_world()
	if miss != null:
		return miss
	var w: World = seat.world
	var c: City = w.city(cid)
	if c == null or c.owner != seat.my_pid():
		return {"error": "not_your_city"}
	var rep: Dictionary = Economy.compute(w, c)
	var options: Array = []
	for o: Dictionary in w.production_options(c):
		var kind: String = str(o["kind"])
		var id: String = str(o["id"])
		var cost: int = Economy.cost_of(w, kind, id)
		var item: Dictionary = {"kind": kind, "id": id, "name": _name(kind + "s" if kind != "unit" else "units", id), "cost": cost}
		if int(rep["shield_surplus"]) > 0:
			item["turns"] = ceili(float(cost) / int(rep["shield_surplus"]))
		var sites: Array[Vector2i] = []
		if kind == "district":
			sites = w.district_sites(c, id)
		elif w.needs_tile(kind, id):
			sites = w.wonder_sites(c, id)
		if kind == "district" or w.needs_tile(kind, id):
			item["cells"] = sites.slice(0, 8).map(func(v: Vector2i) -> Array: return _cell(v))
			if sites.is_empty():
				continue
		options.append(item)
	var districts: Array = []
	for cell: Vector2i in c.districts:
		districts.append({"cell": _cell(cell), "id": c.districts[cell]})
	var worked: Array = []
	for cell2: Vector2i in c.worked:
		worked.append({"cell": _cell(cell2), "yields": _short_yields(Economy.tile_yields(w, cell2, w.player(c.owner), Modifiers.city_effects(w, c)))})
	var free_tiles: Array = []
	for cell3: Vector2i in Economy.workable_tiles(w, c):
		if not c.worked.has(cell3):
			free_tiles.append({"cell": _cell(cell3), "yields": _short_yields(Economy.tile_yields(w, cell3, w.player(c.owner), Modifiers.city_effects(w, c)))})
	free_tiles = free_tiles.slice(0, 12)
	return {
		"id": c.id, "name": c.name, "cell": _cell(c.cell), "size": c.size, "religion": c.religion, "support": c.support,
		"yields": _short_yields(rep["totals"] as Dictionary), "food": {"stored": c.food, "box": rep["growth_box"], "surplus": rep["food_surplus"]},
		"shields": {"surplus": rep["shield_surplus"], "upkeep": rep["shield_upkeep"]}, "corruption": rep["corruption"],
		"mood": {"happy": rep["happy"], "content": rep["content"], "unhappy": rep["unhappy"], "disorder": rep["disorder"]},
		"housing": rep["housing"], "production": _production_text(w, c, int(rep["shield_surplus"])), "queue": c.queue.map(func(q: Dictionary) -> String: return "%s %s" % [q.get("kind", ""), q.get("id", "")]),
		"buildings": c.buildings, "districts": districts, "worked_tiles": worked, "unworked_tiles": free_tiles,
		"specialists": c.specialists, "specialist_slots": Economy.specialist_slots(w, c), "auto_assign": c.auto_assign,
		"can_build": options, "buy_cost": Economy.buy_cost(w, c) if not c.production.is_empty() else 0,
	}


static func _short_yields(y: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for k: String in y:
		if int(y[k]) != 0:
			out[k] = int(y[k])
	return out


func unit_view(uid: int) -> Variant:
	var miss: Variant = _need_world()
	if miss != null:
		return miss
	var w: World = seat.world
	var u: Unit = w.unit(uid)
	if u == null or u.owner != seat.my_pid():
		return {"error": "not_your_unit"}
	var d: Dictionary = w.unit_def(u)
	var can: Array = []
	if w.can_found_city(u):
		can.append("found_city")
	if w.can_upgrade(u):
		can.append("upgrade_unit -> %s (%d gold)" % [w.upgrade_target(u), w.upgrade_cost(u)])
	if w.can_survey(u):
		can.append("survey")
	var builds: Array = []
	for imp: Dictionary in w.data.all("improvements"):
		if w.can_build_improvement(u, str(imp["id"])):
			builds.append(str(imp["id"]))
	var near: Array = []
	for i: int in 6:
		var n: Vector2i = Hex.neighbor(u.cell, i)
		if not w.map.in_bounds(n):
			continue
		n = w.map.wrap_cell(n)
		var info: Dictionary = {"dir": DIRS[i]}
		info.merge(tile_info(n) if w.is_explored(seat.my_pid(), n) else {"xy": _cell(n), "t": "unknown"})
		var cost: int = w.step_cost(u, u.cell, n)
		info["move_cost"] = _moves(cost) if cost >= 0 else "impassable"
		near.append(info)
	var out: Dictionary = {
		"id": u.id, "type": u.type, "name": _name("units", u.type), "cell": _cell(u.cell), "terrain": w.map.terrain_at(u.cell),
		"attack": d.get("attack", 0), "defense": d.get("defense", 0), "moves": _moves(u.moves_left), "full_moves": _moves(w.full_moves(u)),
		"domain": w.domain_of(u), "abilities": d.get("abilities", []), "veteran": u.veteran, "order": u.activity, "home_city": u.home_city,
		"can": can, "can_build": builds, "neighbors": near,
	}
	if u.activity == "build":
		out["building"] = {"id": u.build_target, "progress": u.build_progress}
	if u.activity == "goto" and not u.goto_path.is_empty():
		out["goto"] = _cell(u.goto_path[u.goto_path.size() - 1])
	if not u.title.is_empty():
		out["title"] = u.title
	if u.charges >= 0:
		out["charges"] = u.charges
	if u.fuel >= 0:
		out["fuel"] = u.fuel
	var cargo: Array[Unit] = w.cargo_of(u)
	if not cargo.is_empty():
		out["cargo"] = cargo.map(func(cu: Unit) -> int: return cu.id)
	return out


func research_view() -> Variant:
	var miss: Variant = _need_world()
	if miss != null:
		return miss
	var w: World = seat.world
	var pid: int = seat.my_pid()
	var p: Player = w.player(pid)
	var techs: Array = []
	for tid: String in w.available_techs(pid):
		techs.append({"id": tid, "name": _name("techs", tid), "cost": w.tech_cost(tid, pid), "unlocks": _unlocks("tech", tid)})
	var civics: Array = []
	for cid: String in w.available_civics(pid):
		civics.append({"id": cid, "name": _name("civics", cid), "cost": w.civic_cost(cid), "unlocks": _unlocks("civic", cid)})
	return {
		"research": _progress(p.research, p.research_progress, w.tech_cost(p.research, pid) if not p.research.is_empty() else 0, "techs"),
		"research_goal": p.research_goal, "civic": _progress(p.civic, p.civic_progress, w.civic_cost(p.civic) if not p.civic.is_empty() else 0, "civics"),
		"techs_available": techs, "civics_available": civics, "known_techs": p.techs.keys(), "known_civics": p.civics.keys(),
		"government": p.government, "governments_available": w.available_governments(pid),
		"hint": "command set_research [%d, tech_id]; set_research_goal for a far tech; set_civic [%d, civic_id]; change_government [%d, id]" % [pid, pid, pid],
	}


## Units, buildings, districts and governments a tech or civic allows.
func _unlocks(kind: String, id: String) -> Array:
	var key: String = "requires_tech" if kind == "tech" else "requires_civic"
	var out: Array = []
	for type_name: String in ["units", "buildings", "districts", "governments", "improvements"]:
		for item: Dictionary in seat.world.data.all(type_name):
			var req: Variant = item.get(key, null)
			if (req is String and str(req) == id) or (req is Array and (req as Array).has(id)):
				out.append("%s:%s" % [type_name, item["id"]])
	return out


func diplomacy_view() -> Variant:
	var miss: Variant = _need_world()
	if miss != null:
		return miss
	var w: World = seat.world
	var pid: int = seat.my_pid()
	var p: Player = w.player(pid)
	var others: Array = []
	for o: Player in w.players:
		if o.id == pid or o.barbarian or not p.met.has(o.id):
			continue
		var att: Array = Diplomacy.attitude(w, o.id, pid)
		var item: Dictionary = {"player_id": o.id, "civ": w.civ_name(o.id, lang), "alive": o.alive, "human": o.human,
			"at_war": p.is_at_war(o.id), "attitude_to_you": int(att[0]), "score": w.score(o.id),
			"leader": GameData.text_of(w.data.find("civilizations", o.civ), "leader", lang)}
		var tr: Array = []
		for t: Dictionary in w.treaties:
			if (int(t["a"]) == pid and int(t["b"]) == o.id) or (int(t["b"]) == pid and int(t["a"]) == o.id):
				tr.append(str(t["kind"]))
		if not tr.is_empty():
			item["treaties"] = tr
		if seat.game != null:
			var s: int = seat.game.seat_of_pid(o.id)
			if s >= 0:
				item["player"] = seat.game.seat_name(s)
		others.append(item)
	var deals: Array = []
	for i: int in w.deal_offers.size():
		var off: Dictionary = w.deal_offers[i]
		if int(off["to"]) == pid:
			deals.append({"index": i, "from": w.civ_name(int(off["from"]), lang), "they_give": off.get("give", []), "they_want": off.get("get", [])})
	var peace: Array = []
	for from: Variant in w.peace_offers:
		if int(w.peace_offers[from]) == pid:
			peace.append({"from_player_id": int(from), "civ": w.civ_name(int(from), lang)})
	var supply: Array = []
	for i2: int in w.supply_offers.size():
		if int(w.supply_offers[i2].get("to", -1)) == pid:
			supply.append({"index": i2, "offer": w.supply_offers[i2]})
	var out: Dictionary = {"civilizations": others, "deal_offers": deals, "peace_offers": peace, "supply_offers": supply}
	var sess: Dictionary = w.congress.get("session", {}) as Dictionary
	if not sess.is_empty():
		out["congress"] = sess.get("items", [])
	return out


func lookup(type_name: String, id: String) -> Variant:
	var d: GameData = seat.data
	if type_name.is_empty() or not d.has_type(type_name):
		return {"types": d.type_names()}
	if id.is_empty():
		var ids: Array = []
		for item: Dictionary in d.all(type_name):
			ids.append("%s (%s)" % [item["id"], GameData.text_of(item, "name", lang)])
		return {"type": type_name, "ids": ids}
	var it: Dictionary = d.find(type_name, id)
	if it.is_empty():
		return {"error": "unknown %s id: %s" % [type_name, id]}
	return _localize(it)


## A data item with every {en, ru, ...} text in one language and art left out.
func _localize(v: Variant) -> Variant:
	if v is Dictionary:
		var dct: Dictionary = v
		if dct.has("en") and dct.keys().all(func(k: Variant) -> bool: return str(k).length() == 2) \
				and dct.values().all(func(x: Variant) -> bool: return x is String):
			return str(dct.get(lang, dct["en"]))
		var out: Dictionary = {}
		for k: Variant in dct:
			if str(k) in ["sprite", "sprites", "icon", "glyph", "sounds", "color", "art", "order"]:
				continue
			out[k] = _localize(dct[k])
		return out
	if v is Array:
		return (v as Array).map(func(x: Variant) -> Variant: return _localize(x))
	return v


func list_commands() -> Dictionary:
	var out: Dictionary = {}
	for op: String in Commands.SPEC:
		out[op] = OP_DOCS.get(op, Commands.SPEC[op])
	return {"commands": out, "note": "Call `command` with {op, args}. Cells are [x, y]. Your player id is %d." % seat.my_pid()}


# ---------------------------------------------------------------- acting

func command(op: String, args: Array) -> Variant:
	if not Commands.SPEC.has(op):
		return {"error": "unknown op %s (see list_commands)" % op}
	var r: Dictionary = seat.run_command(op, args)
	if r.has("error"):
		var e: String = str(r["error"])
		if e == "bad_command":
			e += ": args for %s are %s" % [op, OP_DOCS.get(op, Commands.SPEC[op])]
		return {"error": e}
	return {"ok": true, "result": _plain(r["result"])}


## A JSON-safe form of what a rule call returned.
func _plain(v: Variant) -> Variant:
	if v == null:
		return null
	if v is Vector2i:
		return _cell(v as Vector2i)
	if v is City:
		return {"city_id": (v as City).id, "name": (v as City).name}
	if v is Unit:
		return {"unit_id": (v as Unit).id, "type": (v as Unit).type}
	if v is Array:
		return (v as Array).map(func(x: Variant) -> Variant: return _plain(x))
	if v is Object:
		return str(v)
	return v


func end_turn() -> Variant:
	var e: String = seat.end_turn()
	if not e.is_empty():
		return {"error": e}
	return status()


func send_chat(text: String) -> Variant:
	var e: String = seat.send_chat(text)
	if not e.is_empty():
		return {"error": e}
	return {"ok": true}
