class_name Commands
extends RefCounted
## The deterministic command layer of network games.
##
## A player's turn is a list of commands: { "op": String, "args": Array } in
## JSON-safe form (cells are [x, y]). Every command maps to one rule call in
## World or a core module, so applying the same commands to the same saved
## state on another computer gives the same world (the core uses only
## world.rng). The UI issues commands through `world.cmd` (WorldCommands),
## which records them for the network session and applies them.
##
## SPEC lists each op's argument kinds:
##   u  unit id that the acting player owns     c  city id the acting player owns
##   p  the acting player's id                  P  any player id
##   i  int    s  String    b  bool    v  cell (Vector2i)    a  Array    d  Dictionary
## A trailing "?" marks optional arguments (they may be left out).

const SPEC: Dictionary = {
	# Units.
	"move_unit": "uv", "set_goto": "uv", "fortify": "u", "sentry": "u", "skip": "u",
	"disband": "u", "upgrade_unit": "u", "survey": "u", "start_build": "us",
	"found_city": "u?s", "paradrop": "uv", "airlift": "uc", "nuke": "uv",
	"wake": "u", "activate": "u", "pass": "u", "auto_work": "u", "automate": "us",
	"great_person": "u", "open_route": "u", "sabotage": "u",
	"spread": "u", "remove_heresy": "u", "evangelize": "u",
	# Cities.
	"set_production": "css?v", "enqueue": "css?v", "buy_production": "c", "buy_with_faith": "c",
	"toggle_worked": "cv", "change_specialist": "csi", "set_auto_assign": "cb",
	"buy_religious_unit": "cs", "dequeue": "ci", "demolish": "cs",
	# Knowledge and government.
	"set_research": "ps", "set_research_goal": "ps", "set_civic": "ps", "set_rates": "pii",
	"change_government": "ps", "found_religion": "pss?b", "adopt_belief": "ps",
	"open_dogma_slot": "p", "set_policy": "pss", "tax_step": "pi", "state_policy_step": "psi",
	# Diplomacy.
	"declare_war": "pP", "propose_peace": "pP", "answer_peace": "Pb",
	"propose_deal": "pPaa", "answer_deal": "ib?b", "congress_vote": "psb",
	"propose_supply": "d", "answer_supply": "ib", "cut_supply": "ip", "resume_supply": "ip", "cancel_supply": "ip",
}


## JSON-safe form of an argument list (cells become [x, y]).
static func encode_args(args: Array) -> Array:
	var out: Array = []
	for a: Variant in args:
		if a is Vector2i:
			var v: Vector2i = a
			out.append([v.x, v.y])
		else:
			out.append(a)
	return out


static func make(op: String, args: Array) -> Dictionary:
	return {"op": op, "args": encode_args(args)}


## The arguments of a command in their typed form, or null when they do not match SPEC.
static func decode_args(cmd: Dictionary) -> Variant:
	var op: String = str(cmd.get("op", ""))
	if not SPEC.has(op):
		return null
	var spec: String = SPEC[op]
	var raw: Array = cmd.get("args", []) as Array
	var kinds: Array[String] = []
	var required := 0
	var optional := false
	for ch: String in spec:
		if ch == "?":
			optional = true
			continue
		kinds.append(ch)
		if not optional:
			required += 1
	if raw.size() < required or raw.size() > kinds.size():
		return null
	var out: Array = []
	for i: int in raw.size():
		var v: Variant = raw[i]
		match kinds[i]:
			"u", "c", "p", "P", "i":
				if not (v is int or v is float):
					return null
				out.append(int(v))
			"s":
				if not v is String:
					return null
				out.append(v)
			"b":
				if not v is bool:
					return null
				out.append(v)
			"v":
				if v is Vector2i:
					out.append(v)
				elif v is Array and (v as Array).size() == 2:
					out.append(Vector2i(int((v as Array)[0]), int((v as Array)[1])))
				else:
					return null
			"a":
				if not v is Array:
					return null
				out.append(v)
			"d":
				if not v is Dictionary:
					return null
				out.append(v)
	return out


## Why the player may not issue this command now ("" when it is allowed):
## only the player whose turn it is acts, on their own units and cities.
static func check(world: World, cmd: Dictionary, pid: int) -> String:
	var decoded: Variant = decode_args(cmd)
	if decoded == null:
		return "bad_command"
	if world.game_over:
		return "game_over"
	if world.current != pid:
		return "not_your_turn"
	var spec: String = str(SPEC[str(cmd["op"])]).replace("?", "")
	var args: Array = decoded
	for i: int in args.size():
		match spec[i]:
			"u":
				var u: Unit = world.unit(int(args[i]))
				if u == null or u.owner != pid:
					return "not_your_unit"
			"c":
				var c: City = world.city(int(args[i]))
				if c == null or c.owner != pid:
					return "not_your_city"
			"p":
				if int(args[i]) != pid:
					return "not_you"
			"P":
				if int(args[i]) < 0 or int(args[i]) >= world.players.size():
					return "no_player"
	# Offers are answered only by the player they were made to.
	match str(cmd["op"]):
		"answer_deal":
			var di: int = args[0]
			if di < 0 or di >= world.deal_offers.size() or int(world.deal_offers[di]["to"]) != pid:
				return "not_your_offer"
		"answer_supply":
			var si: int = args[0]
			if si < 0 or si >= world.supply_offers.size() or int(world.supply_offers[si].get("to", -1)) != pid:
				return "not_your_offer"
		"answer_peace":
			if int(world.peace_offers.get(int(args[0]), -1)) != pid:
				return "not_your_offer"
		"propose_supply":
			if int((args[0] as Dictionary).get("from", -1)) != pid:
				return "not_you"
	return ""


## Applies a command and returns what the rule call returned (null for void calls
## and invalid commands). Commands are checked with check() before they reach
## other players; apply() itself trusts its input.
static func apply(world: World, cmd: Dictionary) -> Variant:
	var decoded: Variant = decode_args(cmd)
	if decoded == null:
		return null
	var a: Array = decoded
	match str(cmd["op"]):
		"move_unit":
			return world.move_unit(a[0], a[1])
		"set_goto":
			return world.set_goto(a[0], a[1])
		"fortify":
			world.fortify(a[0])
		"sentry":
			world.sentry(a[0])
		"skip":
			world.skip(a[0])
		"disband":
			world.disband(a[0])
		"upgrade_unit":
			return world.upgrade_unit(a[0])
		"survey":
			return world.survey(a[0])
		"start_build":
			return world.start_build(a[0], a[1])
		"found_city":
			return world.found_city(a[0], str(a[1]) if a.size() > 1 else "")
		"paradrop":
			return world.paradrop(a[0], a[1])
		"airlift":
			return world.airlift(a[0], a[1])
		"nuke":
			return world.nuke(a[0], a[1])
		"wake":
			# A unit picked on the map stops sleeping or holding.
			var u: Unit = world.unit(a[0])
			if u != null:
				u.done = false
				if u.activity in ["fortify", "sentry"]:
					u.activity = ""
					u.fortified = false
		"activate":
			var u3: Unit = world.unit(a[0])
			if u3 != null:
				u3.activity = ""
				u3.fortified = false
				u3.done = false
		"pass":
			var u4: Unit = world.unit(a[0])
			if u4 != null:
				u4.done = true
		"auto_work":
			# Workers improve land by themselves (the computer player's worker logic).
			var w5: Unit = world.unit(a[0])
			if w5 == null:
				return null
			var brain: Object = world.ai if world.ai != null else AIPlayer.new()
			w5.activity = "auto"
			brain.call("_move_worker", world, world.player(w5.owner), w5)
			var u5: Unit = world.unit(a[0])
			if u5 != null:
				if u5.activity in ["", "fortify"]:
					u5.activity = "auto"
				u5.done = true
		"automate":
			return Automation.start(world, a[0], a[1])
		"great_person":
			return GreatPeople.act(world, a[0])
		"open_route":
			return Trade.open_route(world, a[0])
		"sabotage":
			return Pipelines.sabotage(world, a[0])
		"spread":
			return Religion.spread(world, a[0])
		"remove_heresy":
			return Religion.remove_heresy(world, a[0])
		"evangelize":
			return Religion.evangelize(world, a[0])
		"set_production":
			return world.set_production(a[0], a[1], a[2], a[3] if a.size() > 3 else Vector2i(-1, -1))
		"enqueue":
			return world.enqueue(a[0], a[1], a[2], a[3] if a.size() > 3 else Vector2i(-1, -1))
		"buy_production":
			return world.buy_production(a[0])
		"buy_with_faith":
			return world.buy_with_faith(a[0])
		"toggle_worked":
			return world.toggle_worked(a[0], a[1])
		"change_specialist":
			return world.change_specialist(a[0], a[1], a[2])
		"set_auto_assign":
			world.set_auto_assign(a[0], a[1])
		"buy_religious_unit":
			return Religion.buy(world, a[0], a[1])
		"demolish":
			return world.demolish_building(a[0], a[1])
		"dequeue":
			var c6: City = world.city(a[0])
			var qi: int = a[1]
			if c6 != null and qi >= 0 and qi < c6.queue.size():
				c6.queue.remove_at(qi)
		"set_research":
			return world.set_research(a[0], a[1])
		"set_research_goal":
			return world.set_research_goal(a[0], a[1])
		"set_civic":
			return world.set_civic(a[0], a[1])
		"set_rates":
			return world.set_rates(a[0], a[1], a[2])
		"change_government":
			return world.change_government(a[0], a[1])
		"found_religion":
			return world.found_religion(a[0], a[1], a[2], bool(a[3]) if a.size() > 3 else false)
		"adopt_belief":
			return Religion.adopt(world, a[0], a[1])
		"open_dogma_slot":
			return Religion.open_slot(world, a[0])
		"set_policy":
			return Policies.set_card(world, a[0], a[1], a[2])
		"tax_step":
			return Taxes.step(world, a[0], a[1])
		"state_policy_step":
			return StatePolicy.step(world, a[0], a[1], a[2])
		"declare_war":
			return world.declare_war(a[0], a[1])
		"propose_peace":
			return world.propose_peace(a[0], a[1])
		"answer_peace":
			world.answer_peace_offer(a[0], a[1])
		"propose_deal":
			return Diplomacy.propose(world, a[0], a[1], a[2], a[3])
		"answer_deal":
			Diplomacy.answer_offer(world, a[0], a[1], a.size() > 2 and bool(a[2]))
		"congress_vote":
			Congress.vote(world, a[0], a[1], a[2])
		"propose_supply":
			return Pipelines.propose(world, a[0])
		"answer_supply":
			Pipelines.answer_offer(world, a[0], a[1])
		"cut_supply":
			return Pipelines.cut(world, a[0], a[1])
		"resume_supply":
			return Pipelines.resume(world, a[0], a[1])
		"cancel_supply":
			return Pipelines.cancel(world, a[0], a[1])
	return null


## Replays a turn: the commands of the player whose turn it is, then the end of
## that turn (computer players move until the next human).
static func replay_turn(world: World, cmds: Array, end_turn: bool = true) -> int:
	var applied := 0
	for c: Variant in cmds:
		if c is Dictionary and check(world, c as Dictionary, world.current).is_empty():
			apply(world, c as Dictionary)
			applied += 1
	if end_turn:
		world.end_turn()
	return applied


## A stable fingerprint of the rules state (SHA-256 of its canonical JSON).
## Notices for the players (messages) and their advisor switch are left out:
## the UI writes them outside commands.
static func state_hash(world: World) -> String:
	return hash_dict(world.to_dict())


static func hash_dict(d: Dictionary) -> String:
	var h: Dictionary = d.duplicate()
	h.erase("messages")
	if h.has("settings"):
		var st: Dictionary = (h["settings"] as Dictionary).duplicate()
		st.erase("advisor")
		h["settings"] = st
	return canonical_json(h).sha256_text()


## JSON with sorted keys, so equal states give equal text on every computer.
static func canonical_json(v: Variant) -> String:
	return JSON.stringify(v, "", true, true)
