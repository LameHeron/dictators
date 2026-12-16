class_name EnergyScreen
extends RefCounted
## The energy screen: oil and gas the empire produces and receives, supply
## contracts with other civilizations (cut, resume, cancel, change the price
## with the partner's consent) and new contracts with civilizations linked to
## our pipelines or terminals. Also the dialog for offers made to the human.
## All rules are in core/pipelines.gd.


static func _modal(game: GameScreen, min_size: Vector2) -> VBoxContainer:
	game.close_dialogs()
	return UiKit.modal(game.dialogs, min_size)


static func _close_row(game: GameScreen, box: VBoxContainer) -> void:
	var row := UiKit.hbox()
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_child(UiKit.button(Data.t("tree_close"), game.close_dialogs, 120))
	box.add_child(row)


static func _civ(world: World, pid: int) -> String:
	return Data.name_of("civilizations", world.player(pid).civ)


static func _kind_name(kind: String) -> String:
	return Data.t("energy_kind_" + kind)


static func open(game: GameScreen, note: String = "") -> void:
	var world: World = game.world
	var me: int = game.human
	var box: VBoxContainer = _modal(game, Vector2(760, 0))
	box.add_child(UiKit.title(Data.t("energy_title")))
	if not note.is_empty():
		box.add_child(UiKit.label(note, 14, UiKit.ACCENT))
	var f: Dictionary = Pipelines.flows(world)
	var delivered: Dictionary = f["deal"]
	# Balance per kind.
	for kind: String in Pipelines.KINDS:
		var rid: String = Pipelines.resource_of(world, kind)
		var sold := 0
		var bought := 0
		for d: Dictionary in Pipelines.deals_of(world, me):
			if str(d["res"]) != rid:
				continue
			if int(d["seller"]) == me:
				sold += int(delivered.get(int(d["id"]), 0))
			else:
				bought += int(delivered.get(int(d["id"]), 0))
		var own_cities := 0
		var names: PackedStringArray = []
		for c: City in world.cities_of(me):
			var n: int = Pipelines.city_units(world, c, kind)
			if n > 0:
				names.append("%s %d" % [c.name, n])
				own_cities += n
		var row := UiKit.hbox(8)
		row.add_child(UiKit.icon_rect(SpriteBank.get_texture("resources", rid), 24))
		row.add_child(UiKit.label(Data.t("energy_balance", [_kind_name(kind), Pipelines.output_of(world, me, kind), own_cities - bought, sold, bought]), 14))
		box.add_child(row)
		if not names.is_empty():
			box.add_child(UiKit.label("   " + Data.t("energy_cities", [", ".join(names)]), 12, UiKit.MUTED))
	if f["city"].is_empty() or world.cities_of(me).all(func(c: City) -> bool: return not (f["city"] as Dictionary).has(c.id)):
		var hint := UiKit.label(Data.t("energy_no_cities"), 12, UiKit.MUTED)
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD
		hint.custom_minimum_size.x = 700
		box.add_child(hint)
	box.add_child(HSeparator.new())
	_electricity(game, box)
	box.add_child(HSeparator.new())
	# Contracts.
	box.add_child(UiKit.label(Data.t("energy_contracts"), 15, UiKit.ACCENT))
	var mine: Array[Dictionary] = Pipelines.deals_of(world, me)
	if mine.is_empty():
		box.add_child(UiKit.label(Data.t("energy_no_contracts"), 13, UiKit.MUTED))
	for d2: Dictionary in mine:
		box.add_child(_contract_row(game, d2, int(delivered.get(int(d2["id"]), 0))))
	box.add_child(HSeparator.new())
	# New contracts with civilizations linked to our network.
	box.add_child(UiKit.label(Data.t("energy_new"), 15, UiKit.ACCENT))
	var any := false
	for other: int in world.player(me).met.keys():
		var op: Player = world.player(other)
		if op == null or not op.alive or op.barbarian or world.player(me).is_at_war(other):
			continue
		for kind2: String in Pipelines.KINDS:
			var rid2: String = Pipelines.resource_of(world, kind2)
			var can_sell: int = Pipelines.reachable_spare(world, me, other, kind2)
			if can_sell > 0:
				any = true
				var offer := {"type": "new", "from": me, "to": other, "res": rid2, "seller": me, "buyer": other,
					"units": mini(can_sell, 2), "price": Pipelines.market_price(world, rid2)}
				box.add_child(UiKit.button(Data.t("energy_can_sell", [Data.name_of("resources", rid2), _civ(world, other), can_sell]),
					func() -> void: editor(game, offer, can_sell)))
			var can_buy: int = Pipelines.reachable_spare(world, other, me, kind2)
			if can_buy > 0:
				any = true
				var offer2 := {"type": "new", "from": me, "to": other, "res": rid2, "seller": other, "buyer": me,
					"units": mini(can_buy, 2), "price": Pipelines.market_price(world, rid2)}
				box.add_child(UiKit.button(Data.t("energy_can_buy", [Data.name_of("resources", rid2), _civ(world, other), can_buy]),
					func() -> void: editor(game, offer2, can_buy)))
	if not any:
		box.add_child(UiKit.label(Data.t("energy_nothing_new"), 13, UiKit.MUTED))
	_close_row(game, box)


## Energy of every city: supply and demand, and what power plants on tiles give.
static func _electricity(game: GameScreen, box: VBoxContainer) -> void:
	var world: World = game.world
	box.add_child(UiKit.label(Data.t("energy_power_title"), 15, UiKit.ACCENT))
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 16)
	for c: City in world.cities_of(game.human):
		var pw: Array = world.city_power(c)
		if int(pw[0]) == 0 and int(pw[1]) == 0:
			continue
		var ok: bool = int(pw[0]) >= int(pw[1])
		flow.add_child(UiKit.label(Data.t("energy_power_city", [c.name, int(pw[0]), int(pw[1]), PowerGrid.city_power(world, c)]), 13,
			Color("#7cd04a") if ok else Color("#ff8060")))
	if flow.get_child_count() == 0:
		box.add_child(UiKit.label(Data.t("energy_power_none"), 13, UiKit.MUTED))
	else:
		box.add_child(flow)
	var grids := 0
	var plants := 0
	for g: Dictionary in PowerGrid.flows(world)["grids"]:
		for cid: int in g["cities"]:
			var gc: City = world.city(cid)
			if gc != null and gc.owner == game.human:
				grids += 1
				plants += int(g["plants"])
				break
	box.add_child(UiKit.label(Data.t("energy_grids", [grids, plants]), 12, UiKit.MUTED))


static func _contract_row(game: GameScreen, d: Dictionary, delivered: int) -> Control:
	var world: World = game.world
	var me: int = game.human
	var id: int = int(d["id"])
	var col := UiKit.vbox(2)
	var line := UiKit.hbox(6)
	line.add_child(UiKit.icon_rect(SpriteBank.get_texture("resources", str(d["res"])), 20))
	var seller: String = _civ(world, int(d["seller"]))
	var buyer: String = _civ(world, int(d["buyer"]))
	var state: String = Data.t("energy_state_active")
	if str(d["state"]) == "cut":
		state = Data.t("energy_state_war") if int(d["cut_by"]) < 0 else Data.t("energy_state_cut", [_civ(world, int(d["cut_by"]))])
	var text: String = Data.t("energy_sell_line", [seller, buyer, int(d["units"]), int(d["price"]), delivered]) + " · " + state
	line.add_child(UiKit.label("%s: %s" % [Data.name_of("resources", str(d["res"])), text], 13,
		UiKit.TEXT if str(d["state"]) == "active" else Color("#ff8060")))
	col.add_child(line)
	var buttons := UiKit.hbox(4)
	if str(d["state"]) == "active":
		buttons.add_child(UiKit.button(Data.t("energy_cut"), func() -> void:
			world.cmd.cut_supply(id, me)
			open(game)))
	elif int(d["cut_by"]) == me or int(d["cut_by"]) < 0:
		var rb := UiKit.button(Data.t("energy_resume"), func() -> void:
			if not world.cmd.resume_supply(id, me):
				Sfx.play("error")
			open(game))
		buttons.add_child(rb)
	var other: int = int(d["buyer"]) if int(d["seller"]) == me else int(d["seller"])
	var po := {"type": "price", "from": me, "to": other, "deal": id, "price": int(d["price"])}
	var cp := UiKit.button(Data.t("energy_change_price"), func() -> void: editor(game, po, 0))
	cp.disabled = world.player(me).is_at_war(other)
	buttons.add_child(cp)
	buttons.add_child(UiKit.button(Data.t("energy_cancel"), func() -> void:
		world.cmd.cancel_supply(id, me)
		open(game)))
	col.add_child(buttons)
	return col


## Sets units and price for a new contract or a new price, and proposes it.
static func editor(game: GameScreen, offer: Dictionary, max_units: int) -> void:
	var world: World = game.world
	var box: VBoxContainer = _modal(game, Vector2(460, 0))
	var o: Dictionary = offer.duplicate()
	var rid: String = str(o.get("res", ""))
	if str(o["type"]) == "price":
		rid = str(Pipelines.deal(world, int(o["deal"]))["res"])
	var other: int = int(o["to"])
	box.add_child(UiKit.title("%s · %s" % [Data.name_of("resources", rid), _civ(world, other)]))
	box.add_child(UiKit.label(Data.t("energy_market", [Pipelines.market_price(world, rid)]), 13, UiKit.MUTED))
	if str(o["type"]) == "new":
		var ur := UiKit.hbox(8)
		ur.add_child(UiKit.label(Data.t("energy_units"), 14))
		var us := SpinBox.new()
		us.min_value = 1
		us.max_value = maxi(1, max_units)
		us.value = int(o["units"])
		us.value_changed.connect(func(v: float) -> void: o["units"] = int(v))
		ur.add_child(us)
		box.add_child(ur)
	var pr := UiKit.hbox(8)
	pr.add_child(UiKit.label(Data.t("energy_price"), 14))
	var ps := SpinBox.new()
	ps.min_value = 0
	ps.max_value = 99
	ps.value = int(o["price"])
	ps.value_changed.connect(func(v: float) -> void: o["price"] = int(v))
	pr.add_child(ps)
	box.add_child(pr)
	var row := UiKit.hbox(8)
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_child(UiKit.button(Data.t("menu_back"), func() -> void: open(game)))
	row.add_child(UiKit.primary(Data.t("energy_propose"), func() -> void: _send(game, o)))
	box.add_child(row)


static func _send(game: GameScreen, o: Dictionary) -> void:
	var res: String = game.world.cmd.propose_supply(o)
	if res == "accepted":
		Sfx.play("city_grows")
		open(game, Data.t("energy_accepted"))
	elif res == "pending":
		open(game, Data.t("energy_pending"))
	else:
		Sfx.play("error")
		open(game, Data.t("energy_refused"))


## An offer from another civilization to the human.
static func offer(game: GameScreen, index: int) -> void:
	var world: World = game.world
	var o: Dictionary = world.supply_offers[index]
	var from: int = int(o["from"])
	var box: VBoxContainer = _modal(game, Vector2(480, 0))
	var civ: Dictionary = world.data.find("civilizations", world.player(from).civ)
	var head := UiKit.hbox(8)
	head.add_child(UiKit.icon_rect(SpriteBank.get_texture("civilizations", world.player(from).civ, "leader"), 48))
	head.add_child(UiKit.title(Data.t("energy_offer_title", [Data.text(civ, "leader")])))
	box.add_child(head)
	var text: String
	if str(o["type"]) == "new":
		var key: String = "energy_offer_new_sell" if int(o["seller"]) == from else "energy_offer_new_buy"
		text = Data.t(key, [Data.name_of("resources", str(o["res"])), int(o["units"]), int(o["price"])])
	else:
		var d: Dictionary = Pipelines.deal(world, int(o["deal"]))
		text = Data.t("energy_offer_price", [Data.name_of("resources", str(d.get("res", ""))), int(o["price"]), int(d.get("price", 0))])
	var l := UiKit.label(text, 14)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD
	l.custom_minimum_size.x = 440
	box.add_child(l)
	var rid: String = str(o.get("res", Pipelines.deal(world, int(o.get("deal", -1))).get("res", "")))
	if not rid.is_empty():
		box.add_child(UiKit.label(Data.t("energy_market", [Pipelines.market_price(world, rid)]), 12, UiKit.MUTED))
	var row := UiKit.hbox(8)
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_child(UiKit.button(Data.t("dip_decline"), func() -> void:
		world.cmd.answer_supply(index, false)
		game.close_dialogs()))
	row.add_child(UiKit.primary(Data.t("dip_accept"), func() -> void:
		world.cmd.answer_supply(index, true)
		game.close_dialogs()))
	box.add_child(row)
