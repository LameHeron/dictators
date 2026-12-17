class_name WorldCommands
extends RefCounted
## The UI's way to change the world: `world.cmd.move_unit(uid, cell)`.
## Each call becomes a command (see Commands): the network session, when there
## is one, records it through world.command_sink, then the command is applied.
## In a single-player game this is the same as calling World directly.

var world: World


func _init(w: World) -> void:
	world = w


func run(op: String, args: Array) -> Variant:
	if world.command_lock:
		return null
	var c: Dictionary = Commands.make(op, args)
	if world.command_sink.is_valid():
		world.command_sink.call(c)
	return Commands.apply(world, c)


static func _ok(v: Variant) -> bool:
	return v is bool and bool(v)


# ---------------------------------------------------------------- units

func move_unit(uid: int, to: Vector2i) -> String:
	return str(run("move_unit", [uid, to]))

func set_goto(uid: int, target: Vector2i) -> bool:
	return _ok(run("set_goto", [uid, target]))

func fortify(uid: int) -> void:
	run("fortify", [uid])

func sentry(uid: int) -> void:
	run("sentry", [uid])

func skip(uid: int) -> void:
	run("skip", [uid])

func disband(uid: int) -> void:
	run("disband", [uid])

func upgrade_unit(uid: int) -> bool:
	return _ok(run("upgrade_unit", [uid]))

func survey(uid: int) -> Array[Vector2i]:
	var r: Variant = run("survey", [uid])
	var out: Array[Vector2i] = []
	if r is Array:
		for c: Variant in r as Array:
			out.append(c as Vector2i)
	return out

func start_build(uid: int, imp_id: String) -> bool:
	return _ok(run("start_build", [uid, imp_id]))

func found_city(uid: int, city_name: String = "") -> City:
	return run("found_city", [uid, city_name] if not city_name.is_empty() else [uid]) as City

func paradrop(uid: int, cell: Vector2i) -> bool:
	return _ok(run("paradrop", [uid, cell]))

func airlift(uid: int, cid: int) -> bool:
	return _ok(run("airlift", [uid, cid]))

func nuke(uid: int, target: Vector2i) -> String:
	return str(run("nuke", [uid, target]))

## A unit picked on the map: it stops sleeping or holding and waits for orders.
func wake(uid: int) -> void:
	run("wake", [uid])

## A unit chosen in a city: it leaves any order and waits for new ones.
func activate(uid: int) -> void:
	run("activate", [uid])

## The unit waits this turn (it is skipped when cycling through units).
func pass_turn(uid: int) -> void:
	run("pass", [uid])

## Workers improve land by themselves.
func auto_work(uid: int) -> void:
	run("auto_work", [uid])

func automate(uid: int, activity: String) -> bool:
	return _ok(run("automate", [uid, activity]))

func great_person(uid: int) -> bool:
	return _ok(run("great_person", [uid]))

func open_route(uid: int) -> bool:
	return _ok(run("open_route", [uid]))

func sabotage(uid: int) -> void:
	run("sabotage", [uid])

func spread(uid: int) -> bool:
	return _ok(run("spread", [uid]))

func remove_heresy(uid: int) -> bool:
	return _ok(run("remove_heresy", [uid]))

func evangelize(uid: int) -> bool:
	return _ok(run("evangelize", [uid]))

# ---------------------------------------------------------------- cities

func set_production(cid: int, kind: String, id: String, cell: Vector2i = Vector2i(-1, -1)) -> bool:
	return _ok(run("set_production", [cid, kind, id, cell]))

func enqueue(cid: int, kind: String, id: String, cell: Vector2i = Vector2i(-1, -1)) -> bool:
	return _ok(run("enqueue", [cid, kind, id, cell]))

func buy_production(cid: int) -> bool:
	return _ok(run("buy_production", [cid]))

func buy_with_faith(cid: int) -> bool:
	return _ok(run("buy_with_faith", [cid]))

func toggle_worked(cid: int, cell: Vector2i) -> bool:
	return _ok(run("toggle_worked", [cid, cell]))

func change_specialist(cid: int, sp_id: String, delta: int) -> bool:
	return _ok(run("change_specialist", [cid, sp_id, delta]))

func set_auto_assign(cid: int, enabled: bool) -> void:
	run("set_auto_assign", [cid, enabled])

func dequeue(cid: int, index: int) -> void:
	run("dequeue", [cid, index])

func demolish(cid: int, building_id: String) -> bool:
	return _ok(run("demolish", [cid, building_id]))

func buy_religious_unit(cid: int, unit_id: String) -> Unit:
	return run("buy_religious_unit", [cid, unit_id]) as Unit

# ---------------------------------------------------------------- knowledge and government

func set_research(pid: int, tech_id: String) -> bool:
	return _ok(run("set_research", [pid, tech_id]))

func set_research_goal(pid: int, tech_id: String) -> bool:
	return _ok(run("set_research_goal", [pid, tech_id]))

func set_civic(pid: int, civic_id: String) -> bool:
	return _ok(run("set_civic", [pid, civic_id]))

func set_rates(pid: int, science: int, luxury: int) -> bool:
	return _ok(run("set_rates", [pid, science, luxury]))

func change_government(pid: int, gov_id: String) -> bool:
	return _ok(run("change_government", [pid, gov_id]))

func found_religion(pid: int, founder_belief: String, follower_belief: String, prophet: bool = false) -> bool:
	return _ok(run("found_religion", [pid, founder_belief, follower_belief, prophet]))

func adopt_belief(pid: int, belief_id: String) -> bool:
	return _ok(run("adopt_belief", [pid, belief_id]))

func open_dogma_slot(pid: int) -> bool:
	return _ok(run("open_dogma_slot", [pid]))

func set_policy(pid: int, key: String, civic_id: String) -> bool:
	return _ok(run("set_policy", [pid, key, civic_id]))

func tax_step(pid: int, delta: int) -> bool:
	return _ok(run("tax_step", [pid, delta]))

func state_policy_step(pid: int, axis_id: String, delta: int) -> bool:
	return _ok(run("state_policy_step", [pid, axis_id, delta]))

# ---------------------------------------------------------------- diplomacy

func declare_war(a: int, b: int) -> bool:
	return _ok(run("declare_war", [a, b]))

func propose_peace(a: int, b: int) -> bool:
	return _ok(run("propose_peace", [a, b]))

func answer_peace(from: int, accept: bool) -> void:
	run("answer_peace", [from, accept])

func propose_deal(from: int, to: int, give: Array, get: Array) -> bool:
	return _ok(run("propose_deal", [from, to, give, get]))

func answer_deal(index: int, accept: bool, snooze: bool = false) -> void:
	run("answer_deal", [index, accept, snooze] if snooze else [index, accept])

func congress_vote(pid: int, id: String, yes: bool) -> void:
	run("congress_vote", [pid, id, yes])

func propose_supply(offer: Dictionary) -> String:
	return str(run("propose_supply", [offer]))

func answer_supply(index: int, accept: bool) -> void:
	run("answer_supply", [index, accept])

func cut_supply(deal_id: int, by: int) -> bool:
	return _ok(run("cut_supply", [deal_id, by]))

func resume_supply(deal_id: int, by: int) -> bool:
	return _ok(run("resume_supply", [deal_id, by]))

func cancel_supply(deal_id: int, by: int) -> bool:
	return _ok(run("cancel_supply", [deal_id, by]))
