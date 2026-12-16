extends TestCase
## Oil and gas pipelines, terminals, supply contracts and sabotage.


func _own(w: World, cell: Vector2i, pid: int, c: City) -> void:
	w.tile_owner[w.map.index_of(cell)] = pid
	w.tile_city[w.map.index_of(cell)] = c.id


func _deposit(w: World, cell: Vector2i, rid: String, c: City) -> void:
	_own(w, cell, c.owner, c)
	w.map.set_resource(cell, rid)
	w.map.deposits[cell] = {"depth": 0, "amount": -1}
	w.player(c.owner).discovered[cell] = true


func _pipe(w: World, cells: Array, kind: String = "oil") -> void:
	for c: Vector2i in cells:
		w.map.set_improvement(c, Pipelines.layer_of(kind), kind + "_pipeline")
	w.pipe_version += 1


## Player 0: city A at (5,6) with oil at (8,6); player 1: city F at (14,6).
func _setup() -> Array:
	var w: World = TestHelpers.flat_world(30, 14)
	var a: City = w.found_city(w.create_unit("settlers", 0, Vector2i(5, 6)).id)
	var f: City = w.found_city(w.create_unit("settlers", 1, Vector2i(14, 6)).id)
	w.meet(0, 1)
	for pid: int in 2:
		for t: String in ["refining", "combustion", "industrialization", "chemistry"]:
			w.player(pid).techs[t] = true
	_deposit(w, Vector2i(8, 6), "oil", a)
	return [w, a, f]


func test_pipeline_feeds_own_city() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var a: City = s[1]
	check_eq(Pipelines.city_units(w, a, "oil"), 0, "no pipe, no oil")
	var before: int = int(Economy.compute(w, a)["totals"]["shields"])
	_pipe(w, [Vector2i(6, 6), Vector2i(7, 6), Vector2i(8, 6)])
	check_eq(Pipelines.output_of(w, 0, "oil"), 1, "one source")
	check_eq(Pipelines.city_units(w, a, "oil"), 1, "the city gets the unit")
	check_eq(int(Economy.compute(w, a)["totals"]["shields"]), before + 2, "+2 production")
	w.map.set_improvement(Vector2i(7, 6), "pipeline_oil", "")
	check_eq(Pipelines.city_units(w, a, "oil"), 0, "a gap breaks the network")


func test_gas_gives_energy() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var a: City = s[1]
	_deposit(w, Vector2i(5, 8), "natural_gas", a)
	var before: int = int(w.city_power(a)[0])
	_pipe(w, [Vector2i(5, 8), Vector2i(5, 7)], "gas")
	check_eq(Pipelines.city_units(w, a, "gas"), 1, "gas arrives")
	check_eq(int(w.city_power(a)[0]), before + 2, "+2 energy")


func test_workers_lay_pipes() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var a: City = s[1]
	var u: Unit = w.create_unit("workers", 0, Vector2i(6, 6), a.id)
	check(w.can_build_improvement(u, "oil_pipeline"), "oil pipe on own land")
	check(w.start_build(u.id, "oil_pipeline"), "started")
	for i: int in 3:
		w._progress_build(u)
	check_eq(w.map.improvement_at(Vector2i(6, 6), "pipeline_oil"), "oil_pipeline", "built")
	check_eq(w.map.improvement_at(Vector2i(6, 6), "road"), "", "roads are another layer")
	check(not w.can_build_improvement(u, "oil_pipeline_subsea"), "workers do not lay subsea pipes")
	var f: City = s[2]
	var u2: Unit = w.create_unit("workers", 0, Vector2i(13, 6), a.id)
	_own(w, Vector2i(13, 6), 1, f)
	check(not w.can_build_improvement(u2, "oil_pipeline"), "not on foreign land without a treaty")
	w.treaties.append({"kind": "open_borders", "a": 0, "b": 1, "until": -1})
	check(w.can_build_improvement(u2, "oil_pipeline"), "open borders let a pipe through")


func test_subsea_pipes_need_tech_iron_gold_and_ship() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var a: City = s[1]
	var sea := Vector2i(4, 8)
	w.map.set_terrain(sea, "shallow_sea")
	_own(w, sea, 0, a)
	var ship: Unit = w.create_unit("pipelayer", 0, sea, a.id)
	w.player(0).gold = 100
	check(not w.can_build_improvement(ship, "oil_pipeline_subsea"), "needs Offshore Engineering")
	w.player(0).techs["offshore_engineering"] = true
	check(not w.can_build_improvement(ship, "oil_pipeline_subsea"), "needs iron")
	TestHelpers.give_resource(w, a, "iron")
	check(w.can_build_improvement(ship, "oil_pipeline_subsea"), "tech, iron and gold")
	check(not w.can_build_improvement(ship, "oil_pipeline"), "a ship lays no land pipes")
	check(w.start_build(ship.id, "oil_pipeline_subsea"), "started")
	check_eq(w.player(0).gold, 75, "25 gold paid")
	w.player(0).gold = 0
	check(w.can_build_improvement(ship, "oil_pipeline_subsea"), "work in progress goes on without more gold")


func _contract(w: World) -> Dictionary:
	# A pipe from the oil field to the foreign city F.
	var cells: Array = []
	for x: int in range(8, 14):
		cells.append(Vector2i(x, 6))
	_pipe(w, cells)
	var r: String = Pipelines.propose(w, {"type": "new", "from": 0, "to": 1, "res": "oil", "seller": 0, "buyer": 1, "units": 1, "price": 6})
	check_eq(r, "accepted", "the AI buys at the market price")
	return w.supply_deals[0] if not w.supply_deals.is_empty() else {}


func test_supply_contract_delivers_and_is_paid() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var a: City = s[1]
	var f: City = s[2]
	check(not Trade.has_resource(w, 1, "oil"), "no oil yet")
	var d: Dictionary = _contract(w)
	check(not d.is_empty(), "signed")
	check_eq(Pipelines.city_units(w, f, "oil"), 1, "oil reaches the buyer's city")
	check_eq(Pipelines.city_units(w, a, "oil"), 0, "sold, not used at home")
	check(Trade.has_resource(w, 1, "oil"), "the buyer has access to oil")
	w.player(0).gold = 0
	w.player(1).gold = 50
	Pipelines.update(w)
	check_eq(w.player(1).gold, 44, "the buyer pays")
	check_eq(w.player(0).gold, 6, "the seller earns")
	w.player(1).gold = 0
	Pipelines.update(w)
	check_eq(str(d["state"]), "cut", "no money, no oil")


func test_price_change_needs_consent() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var d: Dictionary = _contract(w)
	var r: String = Pipelines.propose(w, {"type": "price", "from": 0, "to": 1, "deal": int(d["id"]), "price": 40})
	check_eq(r, "refused", "the buyer refuses a huge price")
	check_eq(int(d["price"]), 6, "price unchanged")
	r = Pipelines.propose(w, {"type": "price", "from": 0, "to": 1, "deal": int(d["id"]), "price": 4})
	check_eq(r, "accepted", "a lower price is welcome")
	check_eq(int(d["price"]), 4, "new price")
	# The AI asks the human (player 0) for its consent: an offer waits.
	r = Pipelines.propose(w, {"type": "price", "from": 1, "to": 0, "deal": int(d["id"]), "price": 3})
	check_eq(r, "pending", "humans answer offers")
	check_eq(w.supply_offers.size(), 1, "offer queued")
	Pipelines.answer_offer(w, 0, false)
	check_eq(int(d["price"]), 4, "declined")


func test_cut_resume_and_war() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var f: City = s[2]
	var d: Dictionary = _contract(w)
	var id: int = int(d["id"])
	check(Pipelines.cut(w, id, 0), "the seller cuts the supply")
	check_eq(Pipelines.city_units(w, f, "oil"), 0, "nothing flows")
	check(Diplomacy.attitude(w, 1, 0)[1].any(func(p: Array) -> bool: return p[0] == "dip_r_supply_cut"), "the buyer remembers")
	check(not Pipelines.resume(w, id, 1), "the buyer cannot resume the seller's cut")
	check(Pipelines.resume(w, id, 0), "the seller resumes")
	check_eq(Pipelines.city_units(w, f, "oil"), 1, "flows again")
	w.declare_war(0, 1)
	check_eq(str(d["state"]), "cut", "war cuts the supply")
	check(not Pipelines.resume(w, id, 0), "not during the war")


func test_terminals_link_by_sea() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var a: City = s[1]
	var f: City = s[2]
	_pipe(w, [Vector2i(6, 6), Vector2i(7, 6), Vector2i(8, 6)])
	check_eq(Pipelines.reachable_spare(w, 0, 1, "oil"), 0, "F is not linked")
	a.buildings.append("oil_terminal")
	f.buildings.append("oil_terminal")
	w.pipe_version += 1
	check_eq(Pipelines.reachable_spare(w, 0, 1, "oil"), 1, "tankers link the terminals")
	check_eq(Pipelines.reachable_spare(w, 0, 1, "gas"), 0, "an oil terminal carries no gas")


func test_sabotage_destroys_pipe() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var f: City = s[2]
	_contract(w)
	var u: Unit = w.create_unit("warriors", 1, Vector2i(10, 6), f.id)
	check(Pipelines.can_sabotage(w, u), "a soldier on a pipe")
	var hurt: Array[int] = Pipelines.sabotage(w, u.id)
	check(hurt.has(0), "the seller is hurt")
	check_eq(w.map.improvement_at(Vector2i(10, 6), "pipeline_oil"), "", "pipe gone")
	check_eq(Pipelines.city_units(w, f, "oil"), 0, "the buyer gets nothing now")
	check_eq(u.moves_left, 0, "it takes the turn")


func test_ai_plans_pipe_to_its_city() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var job: Array = Pipelines.ai_pipe_job(w, 0, Vector2i(5, 7))
	check(not job.is_empty(), "a job")
	check_eq(str(job[1]), "oil_pipeline", "an oil pipe")
	check(w.map.distance(job[0] as Vector2i, Vector2i(8, 6)) <= 2, "between the field and the city")


func test_contracts_saved() -> void:
	var s: Array = _setup()
	var w: World = s[0]
	var d: Dictionary = _contract(w)
	Pipelines.cut(w, int(d["id"]), 1)
	var w2: World = World.from_dict(w.data, JSON.parse_string(JSON.stringify(w.to_dict())))
	check_eq(w2.supply_deals.size(), 1, "kept")
	check_eq(int(w2.supply_deals[0]["cut_by"]), 1, "who cut it")
	check_eq(w2.pipe_next_id, w.pipe_next_id, "id counter")
	check_eq(w2.map.improvement_at(Vector2i(9, 6), "pipeline_oil"), "oil_pipeline", "pipes are on the map")
