class_name Dialogs
extends RefCounted
## Modal dialogs of the game screen: government, religion,
## diplomacy, city list, game menu, peace offers and the end screen.


static func _modal(game: GameScreen, min_size: Vector2, fill: bool = false) -> VBoxContainer:
	game.close_dialogs()
	return UiKit.modal(game.dialogs, min_size, fill)


static func _close_row(game: GameScreen, box: VBoxContainer) -> void:
	var row := UiKit.hbox()
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_child(UiKit.button(Data.t("tree_close"), game.close_dialogs, 120))
	box.add_child(row)


static func _effect_text(e: Dictionary) -> String:
	return UiKit.effect_text(e)


# ---------------------------------------------------------------- government

static func government(game: GameScreen) -> void:
	var world: World = game.world
	var p: Player = world.player(game.human)
	var box: VBoxContainer = _modal(game, Vector2(560, 0))
	box.add_child(UiKit.title(Data.t("hud_government")))
	box.add_child(UiKit.label(Data.t("gov_current", [Data.name_of("governments", p.government)])))
	if p.anarchy_turns > 0:
		box.add_child(UiKit.label(Data.t("gov_anarchy_left", [p.anarchy_turns]), 14, Color.ORANGE))
	var mx: int = world.max_rate(game.human)
	box.add_child(UiKit.label(Data.t("gov_rates", [p.science_rate, p.luxury_rate, p.tax_rate(), mx])))
	var rates := UiKit.hbox(6)
	rates.add_child(UiKit.label(Data.t("yield_science")))
	rates.add_child(UiKit.button("−", func() -> void: _rates(game, -10, 0)))
	rates.add_child(UiKit.button("+", func() -> void: _rates(game, 10, 0)))
	rates.add_child(UiKit.label("   " + Data.t("yield_luxury")))
	rates.add_child(UiKit.button("−", func() -> void: _rates(game, 0, -10)))
	rates.add_child(UiKit.button("+", func() -> void: _rates(game, 0, 10)))
	rates.add_child(UiKit.label("   " + Data.t("word_taxes")))
	# Taxes take what science and luxury leave: raising them lowers science.
	rates.add_child(UiKit.button("−", func() -> void: _rates(game, 10, 0)))
	rates.add_child(UiKit.button("+", func() -> void:
		if p.science_rate >= 10:
			_rates(game, -10, 0)
		else:
			_rates(game, 0, -10)))
	box.add_child(rates)
	_tax_row(game, box)
	var sp_row := UiKit.hbox(8)
	var fr: int = StatePolicy.freedom(world, game.human)
	sp_row.add_child(UiKit.label(Data.t("sp_freedom", [fr]) + " · " + Data.t("sp_regime_" + _regime(fr))))
	sp_row.add_child(UiKit.button(Data.t("sp_open"), func() -> void: state_policy(game)))
	box.add_child(sp_row)
	box.add_child(HSeparator.new())
	_policy_slots(game, box)
	box.add_child(HSeparator.new())
	for g: Dictionary in world.data.all("governments"):
		if not bool(g.get("selectable", true)):
			continue
		var row := UiKit.hbox(8)
		var name := UiKit.label(Data.text(g), 15, UiKit.ACCENT if g["id"] == p.government else UiKit.TEXT)
		name.custom_minimum_size.x = 140
		row.add_child(name)
		var eff: PackedStringArray = [Data.t("eff_max_rate", [GameData.int_of(g, "max_rate")])]
		for e: Dictionary in g.get("effects", []):
			eff.append(_effect_text(e))
		var slots: PackedStringArray = []
		for k: String in (g.get("policy_slots", {}) as Dictionary):
			slots.append("%s %d" % [Data.t("pol_slot_" + k).to_lower(), int(g["policy_slots"][k])])
		if not slots.is_empty():
			eff.append(Data.t("gov_slots", [", ".join(slots)]))
		var desc := UiKit.label(", ".join(eff), 12, UiKit.MUTED)
		desc.custom_minimum_size.x = 260
		desc.autowrap_mode = TextServer.AUTOWRAP_WORD
		row.add_child(desc)
		var gid: String = g["id"]
		var btn := UiKit.button(Data.t("gov_switch"), func() -> void:
			if world.cmd.change_government(game.human, gid):
				government(game))
		btn.disabled = not world.available_governments(game.human).has(gid) or gid == p.government or p.anarchy_turns > 0
		row.add_child(btn)
		box.add_child(row)
	_close_row(game, box)


## Taxation level: from minimal to extortionate, with what it does.
static func _tax_row(game: GameScreen, box: VBoxContainer) -> void:
	var world: World = game.world
	var row := UiKit.hbox(6)
	var lvl: Dictionary = Taxes.level(world, game.human)
	row.add_child(UiKit.label(Data.t("tax_level", [Data.t("tax_level_" + str(lvl.get("id", "")))])))
	row.add_child(UiKit.button("−", func() -> void:
		if not world.cmd.tax_step(game.human, -1):
			Sfx.play("error")
		government(game)))
	row.add_child(UiKit.button("+", func() -> void:
		if not world.cmd.tax_step(game.human, 1):
			Sfx.play("error")
		government(game)))
	var eff: PackedStringArray = []
	for e: Dictionary in Taxes.effects(world, world.player(game.human)):
		eff.append(_effect_text(e))
	box.add_child(row)
	box.add_child(UiKit.label("   " + (", ".join(eff) if not eff.is_empty() else Data.t("tax_no_effect")), 12, UiKit.MUTED))


## Government slots and the civic cards in them.
static func _policy_slots(game: GameScreen, box: VBoxContainer) -> void:
	var world: World = game.world
	var p: Player = world.player(game.human)
	var keys: Array[String] = Policies.slot_keys(world, game.human)
	box.add_child(UiKit.label(Data.t("pol_title"), 15, UiKit.ACCENT))
	if keys.is_empty():
		box.add_child(UiKit.label(Data.t("pol_none"), 13, UiKit.MUTED))
		return
	var cost: int = Policies.swap_cost(world, game.human)
	box.add_child(UiKit.label(Data.t("pol_free") if cost == 0 else Data.t("pol_cost", [cost]), 12, UiKit.MUTED))
	var grid := GridContainer.new()
	grid.columns = 3
	box.add_child(grid)
	for key: String in keys:
		var kind: String = Policies.slot_kind(key)
		var lbl := UiKit.label(Data.t("pol_slot_" + kind), 13, UiKit.TEXT)
		lbl.custom_minimum_size.x = 120
		grid.add_child(lbl)
		var opt := OptionButton.new()
		opt.custom_minimum_size.x = 220
		var ids: Array[String] = [""]
		opt.add_item(Data.t("pol_empty"))
		var cur: String = str(p.policies.get(key, ""))
		for cid: String in Policies.cards_for(world, game.human, key):
			ids.append(cid)
			opt.add_item(Policies.card_name(world, cid, Data.language))
			if cid == cur:
				opt.select(ids.size() - 1)
		var k: String = key
		opt.item_selected.connect(func(i: int) -> void:
			if not world.cmd.set_policy(game.human, k, ids[i]):
				Sfx.play("error")
			government(game))
		grid.add_child(opt)
		var eff: PackedStringArray = []
		if not cur.is_empty():
			for e: Dictionary in Policies.card(world, cur).get("effects", []):
				eff.append(_effect_text(e))
		var el := UiKit.label(", ".join(eff), 12, UiKit.MUTED)
		el.custom_minimum_size.x = 220
		el.autowrap_mode = TextServer.AUTOWRAP_WORD
		grid.add_child(el)


# ---------------------------------------------------------------- state policy

## Regime word for a freedom index.
static func _regime(freedom: int) -> String:
	if freedom >= 75:
		return "free"
	if freedom >= 45:
		return "mixed"
	if freedom >= 20:
		return "hard"
	return "total"


## The dictator's dials: one row per axis with its level, bounds and effects,
## then the freedom index and what the whole policy does.
static func state_policy(game: GameScreen) -> void:
	var world: World = game.world
	var pid: int = game.human
	var box: VBoxContainer = _modal(game, Vector2(720, 0))
	box.add_child(UiKit.title(Data.t("sp_title")))
	var fr: int = StatePolicy.freedom(world, pid)
	box.add_child(UiKit.label(Data.t("sp_freedom", [fr]) + " · " + Data.t("sp_regime_" + _regime(fr)), 15, UiKit.ACCENT))
	box.add_child(UiKit.label(Data.t("sp_hint"), 12, UiKit.MUTED))
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 8)
	box.add_child(grid)
	for id: String in StatePolicy.axis_ids(world):
		var lvl: int = StatePolicy.level(world, pid, id)
		var top: int = StatePolicy.top_level(world, id)
		var b: Vector2i = StatePolicy.bounds(world, pid, id)
		var name := UiKit.label(Data.t("sp_axis_" + id), 13, UiKit.TEXT)
		name.custom_minimum_size.x = 190
		grid.add_child(name)
		var ctl := UiKit.hbox(4)
		ctl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var minus := UiKit.button("−", func() -> void: _sp_step(game, id, -1))
		minus.disabled = not StatePolicy.can_step(world, pid, id, -1)
		minus.tooltip_text = Data.t(StatePolicy.step_block(world, pid, id, -1)) if minus.disabled else ""
		ctl.add_child(minus)
		ctl.add_child(UiKit.progress(lvl, maxi(1, top), (Color("#5aa83a") if not bool(StatePolicy.axis(world, id).get("freedom", true)) else Color("#b03a2e").lerp(Color("#3a78c8"), 1.0 - float(lvl) / float(maxi(1, top)))), "%d/%d" % [lvl, top], 70, 18))
		var plus := UiKit.button("+", func() -> void: _sp_step(game, id, 1))
		plus.disabled = not StatePolicy.can_step(world, pid, id, 1)
		plus.tooltip_text = Data.t(StatePolicy.step_block(world, pid, id, 1)) if plus.disabled else ""
		ctl.add_child(plus)
		grid.add_child(ctl)
		var lname := UiKit.label(Data.t("sp_lvl_%s_%d" % [id, lvl]), 13, UiKit.ACCENT)
		lname.custom_minimum_size.x = 150
		lname.tooltip_text = Data.t("sp_bounds", [b.x, b.y])
		grid.add_child(lname)
		var eff: PackedStringArray = []
		for e: Dictionary in StatePolicy.level_info(world, id, lvl).get("effects", []):
			eff.append(_effect_text(e))
		var nxt: Dictionary = StatePolicy.level_info(world, id, lvl + 1)
		if not nxt.is_empty() and not StatePolicy.unlocked(world, pid, id, lvl + 1):
			var need: String = Data.name_of("techs", str(nxt["requires_tech"])) if nxt.has("requires_tech") else Data.name_of("civics", str(nxt.get("requires_civic", "")))
			eff.append(Data.t("sp_needs_tech", [need]))
		var el := UiKit.label(", ".join(eff) if not eff.is_empty() else Data.t("sp_no_effect"), 12, UiKit.MUTED)
		el.custom_minimum_size.x = 300
		el.autowrap_mode = TextServer.AUTOWRAP_WORD
		grid.add_child(el)
	box.add_child(HSeparator.new())
	box.add_child(UiKit.label(Data.t("sp_outcomes"), 15, UiKit.ACCENT))
	var sum: Dictionary = StatePolicy.summary(world, pid)
	var out := GridContainer.new()
	out.columns = 2
	out.add_theme_constant_override("h_separation", 24)
	for k: String in ["science", "creativity", "discipline", "stability", "war_reaction", "support", "gold", "birth"]:
		var v: int = int(sum[k])
		out.add_child(UiKit.label(Data.t("sp_out_" + k, [v]), 13, UiKit.TEXT if v == 0 else (Color("#5aa83a") if v > 0 else Color("#c0503a"))))
	box.add_child(out)
	box.add_child(UiKit.label(Data.t("sp_birth_note"), 12, UiKit.MUTED))
	var row := UiKit.hbox()
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_child(UiKit.button(Data.t("hud_government"), func() -> void: government(game), 160))
	row.add_child(UiKit.button(Data.t("tree_close"), game.close_dialogs, 120))
	box.add_child(row)


static func _sp_step(game: GameScreen, axis_id: String, delta: int) -> void:
	if not game.world.cmd.state_policy_step(game.human, axis_id, delta):
		Sfx.play("error")
	state_policy(game)


static func _rates(game: GameScreen, d_sci: int, d_lux: int) -> void:
	var p: Player = game.world.player(game.human)
	if not game.world.cmd.set_rates(game.human, p.science_rate + d_sci, p.luxury_rate + d_lux):
		Sfx.play("error")
	government(game)


# ---------------------------------------------------------------- religion

static func religion(game: GameScreen) -> void:
	var world: World = game.world
	var p: Player = world.player(game.human)
	var box: VBoxContainer = _modal(game, Vector2(560, 0))
	box.add_child(UiKit.title(Data.t("hud_religion")))
	if p.religion.is_empty():
		box.add_child(UiKit.label(Data.t("rel_none", [p.faith, world.data.rule_int("religion.found_cost", 40)])))
		if world._holy_city_candidate(game.human) == null:
			box.add_child(UiKit.label(Data.t("rel_need_holy_site"), 13, UiKit.MUTED))
		var founder := OptionButton.new()
		var follower := OptionButton.new()
		var f_ids: Array[String] = world.free_beliefs("founder")
		var w_ids: Array[String] = world.free_beliefs("follower")
		for b: String in f_ids:
			founder.add_item("%s — %s" % [Data.name_of("beliefs", b), _effects_line(world.data.find("beliefs", b))])
		for b2: String in w_ids:
			follower.add_item("%s — %s" % [Data.name_of("beliefs", b2), _effects_line(world.data.find("beliefs", b2))])
		box.add_child(UiKit.label(Data.t("rel_founder")))
		box.add_child(founder)
		box.add_child(UiKit.label(Data.t("rel_follower")))
		box.add_child(follower)
		var found := UiKit.button(Data.t("rel_found"), func() -> void:
			if founder.selected >= 0 and follower.selected >= 0 and world.cmd.found_religion(game.human, f_ids[founder.selected], w_ids[follower.selected]):
				religion(game)
			else:
				Sfx.play("error"))
		found.disabled = not world.can_found_religion(game.human)
		box.add_child(found)
	else:
		_dogmas(game, box)
	_faith_units(game, box)
	box.add_child(HSeparator.new())
	for rid: String in world.religions:
		var beliefs: PackedStringArray = []
		for b3: String in world.religions[rid]["beliefs"]:
			beliefs.append(Data.name_of("beliefs", b3))
		box.add_child(UiKit.label(Data.t("rel_followers", [world.religion_name(rid, Data.language), world.religion_followers(rid)])))
		box.add_child(UiKit.label("   " + ", ".join(beliefs), 12, UiKit.MUTED))
	_close_row(game, box)


## The dogma slots of the player's religion: filled, pending and locked ones.
static func _dogmas(game: GameScreen, box: VBoxContainer) -> void:
	var world: World = game.world
	var p: Player = world.player(game.human)
	var rid: String = p.religion
	box.add_child(UiKit.label(Data.t("rel_dogmas", [world.religion_name(rid, Data.language), p.faith]), 15, UiKit.ACCENT))
	var kinds: Array = Religion.slot_kinds(world)
	var beliefs: Array = world.religions[rid]["beliefs"]
	var open: int = Religion.open_slots(world, rid)
	for i: int in kinds.size():
		var row := UiKit.hbox(8)
		var kl := UiKit.label(Data.t("belief_kind_" + str(kinds[i])), 13, UiKit.TEXT if i < open else UiKit.MUTED)
		kl.custom_minimum_size.x = 120
		row.add_child(kl)
		if i < beliefs.size():
			var b: String = beliefs[i]
			row.add_child(UiKit.label("%s — %s" % [Data.name_of("beliefs", b), _effects_line(world.data.find("beliefs", b))], 12))
		elif i < open:
			var opt := OptionButton.new()
			var free: Array[String] = world.free_beliefs(str(kinds[i]))
			for fb: String in free:
				opt.add_item("%s — %s" % [Data.name_of("beliefs", fb), _effects_line(world.data.find("beliefs", fb))])
			row.add_child(opt)
			var take := UiKit.primary(Data.t("rel_adopt"), func() -> void:
				if opt.selected >= 0 and world.cmd.adopt_belief(game.human, free[opt.selected]):
					Sfx.play("religion_founded")
					religion(game)
				else:
					Sfx.play("error"))
			take.disabled = free.is_empty()
			row.add_child(take)
			if free.is_empty():
				row.add_child(UiKit.label(Data.t("rel_all_taken"), 12, Color.ORANGE))
		elif i == open:
			var req: Dictionary = Religion.next_unlock(world, rid)
			row.add_child(UiKit.label(Data.t("rel_slot_needs", [int(req.get("followers", 0)), int(req.get("faith", 0))]), 12, UiKit.MUTED))
			var ob := UiKit.button(Data.t("rel_open_slot"), func() -> void:
				if world.cmd.open_dogma_slot(game.human):
					religion(game)
				else:
					Sfx.play("error"))
			ob.disabled = not Religion.can_open_slot(world, game.human)
			row.add_child(ob)
		else:
			row.add_child(UiKit.label(Data.t("rel_slot_locked"), 12, UiKit.MUTED))
		box.add_child(row)


## Missionaries, inquisitors and prophets for faith, in a city that follows the faith.
static func _faith_units(game: GameScreen, box: VBoxContainer) -> void:
	var world: World = game.world
	var cities: Array[City] = []
	for c: City in world.cities_of(game.human):
		if not c.religion.is_empty():
			cities.append(c)
	if cities.is_empty() or world.cities_of(game.human).is_empty():
		return
	var first: Array = Religion.faith_units(world, world.cities_of(game.human)[0].id)
	if first.is_empty():
		return
	box.add_child(UiKit.label(Data.t("rel_buy_title"), 15, UiKit.ACCENT))
	var row := UiKit.hbox(8)
	var opt := OptionButton.new()
	for c2: City in cities:
		opt.add_item("%s (%s)" % [c2.name, world.religion_name(c2.religion, Data.language)])
	row.add_child(opt)
	for fu: Dictionary in first:
		var uid: String = str(fu["id"])
		var b := UiKit.button(Data.t("rel_buy_unit", [Data.name_of("units", uid), int(fu["faith"])]), func() -> void:
			var c3: City = cities[maxi(0, opt.selected)]
			if world.cmd.buy_religious_unit(c3.id, uid) != null:
				Sfx.play("religion_founded")
				religion(game)
			else:
				Sfx.play("error"))
		b.icon = SpriteBank.get_texture("units", uid)
		b.expand_icon = false
		row.add_child(b)
	box.add_child(row)
	box.add_child(UiKit.label(Data.t("rel_buy_hint"), 12, UiKit.MUTED))


# ---------------------------------------------------------------- airlift

## Picks the city an airlifted unit flies to.
static func airlift(game: GameScreen, uid: int) -> void:
	var world: World = game.world
	var u: Unit = world.unit(uid)
	if u == null:
		return
	var box: VBoxContainer = _modal(game, Vector2(420, 0))
	box.add_child(UiKit.title(Data.t("act_airlift")))
	box.add_child(UiKit.label(Data.t("airlift_hint", [Data.name_of("units", u.type)]), 13, UiKit.MUTED))
	for c: City in world.airlift_cities(game.human):
		if not world.can_airlift(u, c.id):
			continue
		var cid: int = c.id
		box.add_child(UiKit.button("%s  (%d)" % [c.name, world.map.distance(u.cell, c.cell)], func() -> void:
			if world.cmd.airlift(uid, cid):
				game.close_dialogs()
				game.camera.center_on_cell(c.cell)
			else:
				Sfx.play("error")))
	_close_row(game, box)


static func _effects_line(item: Dictionary) -> String:
	var parts: PackedStringArray = []
	if not str(item.get("produces_resource", "")).is_empty():
		parts.append(Data.t("item_produces", [Data.name_of("resources", str(item["produces_resource"]))]))
	for e: Dictionary in item.get("effects", []):
		parts.append(_effect_text(e))
	return ", ".join(parts)


# ---------------------------------------------------------------- diplomacy

static func diplomacy(game: GameScreen) -> void:
	var world: World = game.world
	var p: Player = world.player(game.human)
	var box: VBoxContainer = _modal(game, Vector2(720, 0))
	box.add_child(UiKit.title(Data.t("hud_diplomacy")))
	if Congress.founded(world):
		box.add_child(UiKit.button(Data.t("congress_title"), func() -> void: congress(game)))
	if p.met.is_empty():
		box.add_child(UiKit.label(Data.t("dip_not_met")))
	for other: int in p.met:
		var op: Player = world.player(other)
		if not op.alive or op.barbarian:
			continue
		var civ: Dictionary = world.data.find("civilizations", op.civ)
		var row := UiKit.hbox(8)
		row.add_child(UiKit.icon_rect(SpriteBank.get_texture("civilizations", op.civ, "leader"), 40))
		var col := UiKit.vbox(2)
		var name := UiKit.label("%s (%s)" % [Data.text(civ), Data.text(civ, "leader")], 15)
		name.add_theme_color_override("font_color", op.color)
		col.add_child(name)
		var att: Array = Diplomacy.attitude(world, other, game.human)
		var reasons: PackedStringArray = []
		for r: Array in att[1]:
			reasons.append("%s %+d" % [Data.t(str(r[0])), int(r[1])])
		var at_war: bool = p.is_at_war(other)
		var status: String = Data.t("dip_war") if at_war else Data.t("dip_peace")
		for t: String in ["alliance", "open_borders"]:
			if Diplomacy.has_treaty(world, game.human, other, t):
				status += " · " + Data.t("dip_item_" + t)
		var al := UiKit.label("%s · %s (%+d)" % [status, Data.t(Diplomacy.attitude_word(int(att[0]))), int(att[0])], 13,
			Color.RED if at_war else (Color("#7cd04a") if int(att[0]) >= 10 else (Color("#e0c040") if int(att[0]) > -10 else Color("#ff8060"))))
		al.tooltip_text = "\n".join(reasons)
		al.mouse_filter = Control.MOUSE_FILTER_PASS
		col.add_child(al)
		col.custom_minimum_size.x = 330
		row.add_child(col)
		row.add_child(UiKit.button(Data.t("dip_deal"), func() -> void: deal(game, other)))
		if at_war:
			row.add_child(UiKit.button(Data.t("dip_propose_peace"), func() -> void:
				world.cmd.propose_peace(game.human, other)
				diplomacy(game)))
		elif not Diplomacy.has_treaty(world, game.human, other, "alliance"):
			row.add_child(UiKit.button(Data.t("dip_declare_war"), func() -> void:
				world.cmd.declare_war(game.human, other)
				diplomacy(game)))
		box.add_child(row)
	_close_row(game, box)


static func _item_text(world: World, it: Dictionary) -> String:
	match str(it["kind"]):
		"gold":
			return Data.t("dip_item_gold_n", [int(it["amount"])])
		"tech":
			return Data.name_of("techs", str(it["id"]))
		"resource":
			return Data.t("dip_item_resource_n", [Data.name_of("resources", str(it["id"])), world.data.rule_int("diplomacy.treaty_turns", 30)])
		"city":
			var c: City = world.city(int(it["id"]))
			return Data.t("dip_item_city_n", [c.name if c != null else "?"])
	return Data.t("dip_item_" + str(it["kind"]))


## The World Congress: resolutions in force, the session to vote on, points.
static func congress(game: GameScreen) -> void:
	var world: World = game.world
	var box: VBoxContainer = _modal(game, Vector2(600, 0))
	box.add_child(UiKit.title(Data.t("congress_title")))
	if not Congress.founded(world):
		box.add_child(UiKit.label(Data.t("congress_not_yet"), 13, UiKit.MUTED))
		_close_row(game, box)
		return
	var act: PackedStringArray = []
	for a: Dictionary in world.congress.get("active", []):
		if int(a["until"]) > world.turn:
			act.append("%s (%d)" % [Data.t("res_" + str(a["id"])), int(a["until"]) - world.turn])
	box.add_child(UiKit.label(Data.t("congress_active", [", ".join(act) if not act.is_empty() else "—"]), 13))
	var pts: PackedStringArray = []
	for p: Player in world.alive_players():
		if not p.barbarian:
			pts.append("%s %d" % [Data.name_of("civilizations", p.civ), Congress.points(world, p.id)])
	box.add_child(UiKit.label(Data.t("congress_points", [", ".join(pts)]), 13, UiKit.MUTED))
	if world.congress.has("session"):
		box.add_child(UiKit.label(Data.t("congress_session", [Congress.votes(world, game.human)]), 15, UiKit.ACCENT))
		var mine: Dictionary = world.congress["session"]["ballots"].get(str(game.human), {})
		for id: String in world.congress["session"]["items"]:
			var row := UiKit.hbox(8)
			var l := UiKit.label(Data.t("res_" + id), 14)
			l.tooltip_text = Data.t("res_" + id + "_desc")
			l.mouse_filter = Control.MOUSE_FILTER_PASS
			l.custom_minimum_size.x = 300
			row.add_child(l)
			var yes := UiKit.button(Data.t("congress_yes"), func() -> void:
				world.cmd.congress_vote(game.human, id, true)
				congress(game))
			yes.toggle_mode = true
			yes.button_pressed = mine.has(id) and bool(mine[id])
			var no := UiKit.button(Data.t("congress_no"), func() -> void:
				world.cmd.congress_vote(game.human, id, false)
				congress(game))
			no.toggle_mode = true
			no.button_pressed = mine.has(id) and not bool(mine[id])
			row.add_child(yes)
			row.add_child(no)
			box.add_child(row)
	_close_row(game, box)


## The deal table: what we give, what they give, and how they see it.
static func deal(game: GameScreen, other: int, give: Array = [], get: Array = []) -> void:
	var world: World = game.world
	var me: int = game.human
	var box: VBoxContainer = _modal(game, Vector2(760, 0))
	var civ: Dictionary = world.data.find("civilizations", world.player(other).civ)
	box.add_child(UiKit.title(Data.t("dip_deal_with", [Data.text(civ)])))
	var cols := UiKit.hbox(16)
	box.add_child(cols)
	for side: int in 2:
		var giver: int = me if side == 0 else other
		var taker: int = other if side == 0 else me
		var chosen: Array = give if side == 0 else get
		var col := UiKit.vbox(3)
		col.custom_minimum_size.x = 360
		col.add_child(UiKit.label(Data.t("dip_we_give") if side == 0 else Data.t("dip_they_give"), 15, UiKit.ACCENT))
		var scroll := ScrollContainer.new()
		scroll.custom_minimum_size = Vector2(360, 300)
		var list := UiKit.vbox(2)
		scroll.add_child(list)
		col.add_child(scroll)
		for it: Dictionary in Diplomacy.offerable(world, giver, taker):
			var cb := CheckBox.new()
			cb.text = _item_text(world, it)
			var on := false
			for ch: Dictionary in chosen:
				if ch == it:
					on = true
			cb.button_pressed = on
			var item: Dictionary = it
			cb.toggled.connect(func(pressed: bool) -> void:
				if pressed:
					chosen.append(item)
				else:
					chosen.erase(item)
				deal(game, other, give, get))
			list.add_child(cb)
		cols.add_child(col)
	var ok: bool = Diplomacy.accepts(world, other, me, give, get)
	var bal: int = Diplomacy.deal_balance(world, other, me, give, get)
	box.add_child(UiKit.label(Data.t("dip_they_would_accept") if ok else Data.t("dip_they_would_refuse", [maxi(0, -bal)]), 14,
		Color("#7cd04a") if ok else Color("#ff8060")))
	var row := UiKit.hbox(8)
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_child(UiKit.button(Data.t("menu_back"), func() -> void: diplomacy(game)))
	var prop := UiKit.primary(Data.t("dip_propose"), func() -> void:
		if world.cmd.propose_deal(me, other, give, get):
			Sfx.play("city_grows")
			diplomacy(game)
		else:
			Sfx.play("error"))
	prop.disabled = give.is_empty() and get.is_empty()
	row.add_child(prop)
	box.add_child(row)


## An AI's offer to the human.
static func deal_offer(game: GameScreen, index: int) -> void:
	var world: World = game.world
	var o: Dictionary = world.deal_offers[index]
	var from: int = int(o["from"])
	var box: VBoxContainer = _modal(game, Vector2(480, 0))
	var civ: Dictionary = world.data.find("civilizations", world.player(from).civ)
	var head := UiKit.hbox(8)
	head.add_child(UiKit.icon_rect(SpriteBank.get_texture("civilizations", world.player(from).civ, "leader"), 48))
	head.add_child(UiKit.title(Data.t("dip_offer_from", [Data.text(civ, "leader"), Data.text(civ)])))
	box.add_child(head)
	box.add_child(UiKit.label(Data.t("dip_they_give"), 14, UiKit.ACCENT))
	for it: Dictionary in o["give"]:
		box.add_child(UiKit.label("• " + _item_text(world, it), 13))
	box.add_child(UiKit.label(Data.t("dip_they_want"), 14, UiKit.ACCENT))
	for it2: Dictionary in o["get"]:
		box.add_child(UiKit.label("• " + _item_text(world, it2), 13))
	var row := UiKit.hbox(8)
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_child(UiKit.button(Data.t("dip_decline_snooze", [Diplomacy.snooze_turns(world)]), func() -> void:
		world.cmd.answer_deal(index, false, true)
		game.close_dialogs()))
	row.add_child(UiKit.button(Data.t("dip_decline"), func() -> void:
		world.cmd.answer_deal(index, false)
		game.close_dialogs()))
	row.add_child(UiKit.primary(Data.t("dip_accept"), func() -> void:
		world.cmd.answer_deal(index, true)
		game.close_dialogs()))
	box.add_child(row)


## Great people: points of each kind, what they cost and who was born.
static func great_people(game: GameScreen) -> void:
	var world: World = game.world
	var p: Player = world.player(game.human)
	var box: VBoxContainer = _modal(game, Vector2(560, 0))
	box.add_child(UiKit.title(Data.t("gp_title")))
	var inc: Dictionary = GreatPeople.income(world, game.human)
	for t: String in GreatPeople.TYPES:
		var row := UiKit.hbox(8)
		row.add_child(UiKit.icon_rect(SpriteBank.get_texture("units", "great_" + t), 32))
		var cost: int = GreatPeople.cost(world, game.human, t)
		var pts: int = int(p.gp_points.get(t, 0))
		row.add_child(UiKit.progress(pts, cost, Color("#e0b040"), Data.t("gp_progress", [Data.name_of("units", "great_" + t), pts, cost, int(inc.get(t, 0))]), 420, 20))
		box.add_child(row)
		var nxt: String = GreatPeople.next_person(world, game.human, t)
		if not nxt.is_empty():
			box.add_child(UiKit.label("   " + Data.t("gp_next", [Data.name_of("great_people", nxt)]), 12, UiKit.MUTED))
	box.add_child(UiKit.label(Data.t("gp_sources"), 12, UiKit.MUTED))
	_close_row(game, box)


static func peace_offer(game: GameScreen, from: int) -> void:
	var world: World = game.world
	var box: VBoxContainer = _modal(game, Vector2(420, 0))
	var civ: Dictionary = world.data.find("civilizations", world.player(from).civ)
	box.add_child(UiKit.title(Data.text(civ, "leader")))
	box.add_child(UiKit.label("%s: %s?" % [Data.text(civ), Data.t("dip_propose_peace")]))
	var row := UiKit.hbox(8)
	row.add_child(UiKit.button(Data.t("dip_peace"), func() -> void:
		world.cmd.answer_peace(from, true)
		game.close_dialogs()))
	row.add_child(UiKit.button(Data.t("dip_war"), func() -> void:
		world.cmd.answer_peace(from, false)
		game.close_dialogs()))
	box.add_child(row)


# ---------------------------------------------------------------- cities and menu

static func cities(game: GameScreen) -> void:
	var world: World = game.world
	var box: VBoxContainer = _modal(game, Vector2(620, 0))
	box.add_child(UiKit.title(Data.t("hud_cities")))
	for c: City in world.cities_of(game.human):
		var prod: String = Data.t("city_nothing")
		if not c.production.is_empty():
			prod = Data.name_of({"unit": "units", "building": "buildings", "district": "districts"}[c.production["kind"]], str(c.production["id"]))
		var cid: int = c.id
		var b := UiKit.button("%s · %s · %s" % [c.name, Data.t("city_size", [c.size]), prod], func() -> void:
			game.camera.center_on_cell(world.city(cid).cell)
			game.open_city(cid))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		if c.production.is_empty() or c.disorder:
			b.add_theme_color_override("font_color", Color("#ff9090"))
		box.add_child(b)
	_close_row(game, box)


static func game_menu(game: GameScreen) -> void:
	var box: VBoxContainer = _modal(game, Vector2(320, 0))
	box.add_child(UiKit.title(Data.t("hud_menu")))
	box.add_child(UiKit.menu_button(Data.t("menu_resume"), game.close_dialogs))
	box.add_child(UiKit.divider())
	box.add_child(UiKit.menu_button(Data.t("menu_save"), func() -> void:
		var name: String = "%s_%d" % [game.world.player(game.human).civ, game.world.turn]
		var path: String = "user://saves/%s.json" % name
		game.app.call("save_game", path)
		game.close_dialogs()
		game.world.message(game.human, "menu_saved", [name])
		game.world.changed.emit()))
	box.add_child(UiKit.menu_button(Data.t("pedia_title") + "  [F1]", func() -> void: civilopedia(game)))
	box.add_child(UiKit.menu_button(Data.t("menu_settings"), func() -> void:
		game.close_dialogs()
		SettingsScreen.open(game.dialogs, game)))
	box.add_child(UiKit.divider())
	box.add_child(UiKit.menu_button(Data.t("menu_main_menu"), func() -> void: game.app.call("show_main_menu")))
	box.add_child(UiKit.menu_button(Data.t("menu_quit"), func() -> void: game.get_tree().quit()))


## A gilded popup for a new technology or civic: big icon, name, what it unlocks.
static func discovery(game: GameScreen, kind: String, id: String) -> void:
	var world: World = game.world
	game.close_dialogs()
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.5)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(center)
	var p := PanelContainer.new()
	p.theme_type_variation = "GoldPanel"
	center.add_child(p)
	var box := UiKit.vbox(10)
	box.custom_minimum_size.x = 420
	p.add_child(box)
	box.add_child(UiKit.title(Data.t("disc_title")))
	var icon_center := CenterContainer.new()
	icon_center.add_child(UiKit.icon_rect(UiKit.object_icon(kind, id), 96))
	box.add_child(icon_center)
	var name := UiKit.label(Data.name_of(kind, id), 22, UiKit.ACCENT)
	name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(name)
	var desc := UiKit.label(UiKit.description(world.data.find(kind, id)), 13, UiKit.MUTED)
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD
	desc.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(desc)
	if kind == "techs":
		var unlocked := HFlowContainer.new()
		unlocked.alignment = FlowContainer.ALIGNMENT_CENTER
		for type_name: String in ["units", "buildings", "districts", "governments", "improvements", "resources"]:
			for item: Dictionary in world.data.all(type_name):
				if str(item.get("requires_tech", "")) == id:
					var cell := UiKit.vbox(2)
					cell.add_child(UiKit.icon_rect(UiKit.object_icon(type_name, item["id"]), 36))
					cell.add_child(UiKit.label(Data.text(item), 11))
					unlocked.add_child(cell)
		if unlocked.get_child_count() > 0:
			box.add_child(UiKit.label(Data.t("disc_unlocks"), 14))
			box.add_child(unlocked)
	var row := UiKit.hbox(8)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_child(UiKit.primary("OK", game.close_dialogs, 120))
	row.add_child(UiKit.button(Data.t("disc_choose"), func() -> void: game.open_tree(kind)))
	box.add_child(row)
	game.dialogs.add_child(root)


## A new era, full screen: the animated era picture, its name in the era color, its
## highlights (features in eras/<id>/info.yaml), what it brings (units, wonders,
## buildings, governments, districts) and who is already there.
static func era_screen(game: GameScreen, era_id: String) -> void:
	var world: World = game.world
	var era: Dictionary = world.data.find("eras", era_id)
	var col: Color = Color.html(str(era.get("color", "#d0b070")))
	game.close_dialogs()
	var root := Control.new()
	root.name = "EraScreen"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := ColorRect.new()
	bg.color = col.darkened(0.85)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(bg)
	var page := UiKit.vbox(0)
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(page)

	# The picture across the top, with the title over its lower edge.
	var pic_box := Control.new()
	# As tall as the picture at full width, up to 58% of the screen.
	root.resized.connect(func() -> void:
		pic_box.custom_minimum_size.y = floorf(minf(root.size.x * 96.0 / 240.0, root.size.y * 0.58)))
	pic_box.clip_contents = true
	page.add_child(pic_box)
	var pic := EraScene.new()
	pic.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pic.setup(era)
	pic_box.add_child(pic)
	var shade_rect := ColorRect.new()
	shade_rect.color = Color(0, 0, 0, 0.55)
	shade_rect.anchor_left = 0.0
	shade_rect.anchor_right = 1.0
	shade_rect.anchor_top = 1.0
	shade_rect.anchor_bottom = 1.0
	shade_rect.offset_top = -86
	shade_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pic_box.add_child(shade_rect)
	var head_box := UiKit.vbox(0)
	head_box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	head_box.alignment = BoxContainer.ALIGNMENT_END
	head_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pic_box.add_child(head_box)
	var head := UiKit.label(Data.t("era_new").to_upper(), 15, UiKit.ACCENT)
	head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	head.add_theme_color_override("font_outline_color", Color.BLACK)
	head.add_theme_constant_override("outline_size", 4)
	head_box.add_child(head)
	var name := UiKit.label(Data.text(era), 44, col.lightened(0.45))
	name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name.add_theme_color_override("font_outline_color", Color.BLACK)
	name.add_theme_constant_override("outline_size", 8)
	head_box.add_child(name)
	var years := UiKit.label(Data.t("era_years", [UiKit.year_text(int(era.get("start_year", 0)))]) + " · " + UiKit.year_text(world.year()), 13, UiKit.MUTED)
	years.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	years.add_theme_color_override("font_outline_color", Color.BLACK)
	years.add_theme_constant_override("outline_size", 3)
	head_box.add_child(years)
	var spacer := Control.new()
	spacer.custom_minimum_size.y = 8
	head_box.add_child(spacer)
	var line := ColorRect.new()
	line.color = col
	line.custom_minimum_size.y = 3
	page.add_child(line)

	# Below: highlights on the left, what the era brings on the right.
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	page.add_child(scroll)
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 40)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 10)
	scroll.add_child(margin)
	var cols := UiKit.hbox(36)
	margin.add_child(cols)

	var left := UiKit.vbox(8)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(left)
	var desc_text: String = UiKit.description(era)
	if not desc_text.is_empty():
		var desc := UiKit.label(desc_text, 16, UiKit.TEXT)
		desc.autowrap_mode = TextServer.AUTOWRAP_WORD
		left.add_child(desc)
	var feats: Array = era.get("features", [])
	if not feats.is_empty():
		left.add_child(UiKit.label(Data.t("era_features"), 15, col.lightened(0.35)))
		for f: Variant in feats:
			var row := UiKit.hbox(8)
			var mark := UiKit.label("◆", 12, col.lightened(0.2))
			mark.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
			row.add_child(mark)
			var fl := UiKit.label(GameData.text_of({"f": f}, "f", Data.language), 14)
			fl.autowrap_mode = TextServer.AUTOWRAP_WORD
			fl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(fl)
			left.add_child(row)
	var rivals: PackedStringArray = []
	for other: Player in world.players:
		if other.id != game.human and other.alive and not other.barbarian and world.player(game.human).met.has(other.id) \
				and world.era_index(other.era) >= world.era_index(era_id):
			rivals.append(Data.name_of("civilizations", other.civ))
	var who := UiKit.label(Data.t("era_rivals", [", ".join(rivals)]) if not rivals.is_empty() else Data.t("era_first"), 14,
		UiKit.MUTED if not rivals.is_empty() else UiKit.ACCENT)
	who.autowrap_mode = TextServer.AUTOWRAP_WORD
	left.add_child(who)

	var right := UiKit.vbox(6)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(right)
	var groups: Dictionary = era_unlocks(world, era_id, world.player(game.human).civ)
	right.add_child(UiKit.label(Data.t("era_brings"), 15, col.lightened(0.35)))
	right.add_child(UiKit.label(Data.t("era_unlocks", [int(groups["techs"]), int(groups["civics"])]), 13, UiKit.MUTED))
	for g: String in ["governments", "wonders", "units", "buildings", "districts"]:
		var items: Array = groups[g]
		if items.is_empty():
			continue
		var group_row := UiKit.hbox(8)
		var group_label := UiKit.label(Data.t("era_group_" + g, [items.size()]), 13)
		group_label.custom_minimum_size.x = 150
		group_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		group_row.add_child(group_label)
		var flow := HFlowContainer.new()
		flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		flow.add_theme_constant_override("h_separation", 4)
		flow.add_theme_constant_override("v_separation", 4)
		for it: Array in items:
			var type_name: String = "buildings" if g == "wonders" else g
			var icon := UiKit.icon_rect(UiKit.object_icon(type_name, str(it[0])), 34)
			icon.tooltip_text = str(it[1])
			icon.mouse_filter = Control.MOUSE_FILTER_PASS
			flow.add_child(icon)
		group_row.add_child(flow)
		right.add_child(group_row)

	var buttons := UiKit.hbox(12)
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_child(UiKit.button(Data.t("era_more"), func() -> void: game.open_pedia("eras", era_id), 160))
	buttons.add_child(UiKit.primary(Data.t("era_onward"), game.close_dialogs, 200))
	var bmargin := MarginContainer.new()
	bmargin.add_theme_constant_override("margin_bottom", 16)
	bmargin.add_theme_constant_override("margin_top", 6)
	bmargin.add_child(buttons)
	page.add_child(bmargin)
	game.dialogs.add_child(root)
	root.modulate.a = 0.0
	root.create_tween().tween_property(root, "modulate:a", 1.0, 0.5)


## What an era brings: objects that need one of its technologies or civics, as
## [id, name] lists per group, plus the number of its techs and civics. Unique
## units and buildings count only for their own civilization.
static func era_unlocks(world: World, era_id: String, civ: String) -> Dictionary:
	var in_era: Dictionary = {}
	var out: Dictionary = {"techs": 0, "civics": 0, "governments": [], "wonders": [], "units": [], "buildings": [], "districts": []}
	for kind: String in ["techs", "civics"]:
		for t: Dictionary in world.data.all(kind):
			if str(t.get("era", "")) == era_id:
				in_era[kind + "/" + str(t["id"])] = true
				out[kind] = int(out[kind]) + 1
	for type_name: String in ["governments", "units", "buildings", "districts"]:
		for item: Dictionary in world.data.all(type_name):
			var key := ""
			if not str(item.get("requires_tech", "")).is_empty():
				key = "techs/" + str(item["requires_tech"])
			elif not str(item.get("requires_civic", "")).is_empty():
				key = "civics/" + str(item["requires_civic"])
			if key.is_empty() or not in_era.has(key):
				continue
			var only: String = str(item.get("unique_to", ""))
			if not only.is_empty() and only != civ:
				continue
			var g: String = "wonders" if type_name == "buildings" and bool(item.get("wonder", false)) else type_name
			(out[g] as Array).append([str(item["id"]), Data.text(item)])
	return out


## Trade: routes with their gold, free slots, resources held and imported.
static func trade(game: GameScreen) -> void:
	var world: World = game.world
	var pid: int = game.human
	var box: VBoxContainer = _modal(game, Vector2(620, 0))
	box.add_child(UiKit.title(Data.t("trade_title")))
	var routes: Array[Dictionary] = Trade.routes_of(world, pid)
	box.add_child(UiKit.label(Data.t("trade_routes", [routes.size(), Trade.capacity(world, pid)]), 15, UiKit.ACCENT))
	if routes.is_empty():
		box.add_child(UiKit.label(Data.t("trade_none"), 13, UiKit.MUTED))
	for r: Dictionary in routes:
		var a: City = world.city(int(r["from"]))
		var b: City = world.city(int(r["to"]))
		if a == null or b == null:
			continue
		var g: Dictionary = Trade.route_gold(world, r)
		var foreign: String = "" if b.owner == pid else " (%s)" % Data.name_of("civilizations", world.player(b.owner).civ)
		box.add_child(UiKit.label(Data.t("trade_route_line", [a.name, b.name + foreign, int(g["from"]), int(g["to"])]), 13))
	box.add_child(HSeparator.new())
	box.add_child(UiKit.label(Data.t("trade_resources"), 15, UiKit.ACCENT))
	var own: Dictionary = Trade.own_resources(world, pid)
	var imp: Dictionary = Trade.imported(world, pid)
	for kind: String in ["strategic", "manufactured", "luxury", "bonus"]:
		var flow := HFlowContainer.new()
		var any := false
		for r2: Dictionary in world.data.all("resources"):
			var rid: String = r2["id"]
			if str(r2.get("kind", "bonus")) != kind or not (own.has(rid) or imp.has(rid)):
				continue
			any = true
			var cell := UiKit.hbox(2)
			cell.add_child(UiKit.icon_rect(SpriteBank.get_texture("resources", rid), 20))
			var txt: String = Data.text(r2) + (" ×%d" % int(own[rid]) if own.has(rid) else " (" + Data.t("trade_imported") + ")")
			if kind == "manufactured" and own.has(rid):
				var made: int = Industry.output_of(world, pid, rid)
				txt = Data.text(r2) + " " + Data.t("trade_made", [made])
				if imp.has(rid):
					txt += " + " + Data.t("trade_imported")
				cell.tooltip_text = Data.t("trade_made_tip", [Industry.cities_making(world, pid, rid), made])
				cell.mouse_filter = Control.MOUSE_FILTER_STOP
			cell.add_child(UiKit.label(txt, 12))
			flow.add_child(cell)
		if any:
			box.add_child(UiKit.label(Data.t("res_kind_" + kind), 13, UiKit.MUTED))
			box.add_child(flow)
	box.add_child(UiKit.label(Data.t("trade_luxury_content", [Trade.luxury_content(world, pid)]), 13))
	_close_row(game, box)


static func end_screen(game: GameScreen) -> void:
	var world: World = game.world
	var box: VBoxContainer = _modal(game, Vector2(860, 0))
	var won: bool = world.winner == game.human
	box.add_child(UiKit.label(Data.t("end_victory") if won else Data.t("end_defeat"), 30, UiKit.ACCENT if won else Color("#ff7070")))
	var winner_name: String = Data.name_of("civilizations", world.player(world.winner).civ) if world.winner >= 0 else "—"
	box.add_child(UiKit.label(Data.t("end_how", [winner_name, Data.t("victory_" + world.victory), UiKit.year_text(world.year())])))
	var cols := UiKit.hbox(16)
	box.add_child(cols)
	var left := UiKit.vbox(4)
	left.custom_minimum_size.x = 400
	cols.add_child(left)
	left.add_child(UiKit.label(Data.t("end_scores"), 16, UiKit.ACCENT))
	var ranking: Array = []
	for p: Player in world.players:
		if not p.barbarian:
			ranking.append([world.score(p.id), p])
	ranking.sort_custom(func(x: Array, y: Array) -> bool: return int(x[0]) > int(y[0]))
	for r: Array in ranking:
		var p2: Player = r[1]
		var l := UiKit.label("%s — %d" % [Data.name_of("civilizations", p2.civ), int(r[0])])
		l.add_theme_color_override("font_color", p2.color)
		left.add_child(l)
	left.add_child(UiKit.label(Data.t("end_chart"), 14, UiKit.MUTED))
	left.add_child(_score_chart(world, Vector2(400, 180)))
	var right := UiKit.vbox(2)
	cols.add_child(right)
	right.add_child(UiKit.label(Data.t("end_history"), 16, UiKit.ACCENT))
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(420, 330)
	var list := UiKit.vbox(2)
	scroll.add_child(list)
	right.add_child(scroll)
	for h: Dictionary in world.history:
		var col: Color = UiKit.TEXT
		var pid: int = int(h.get("player", -1))
		if pid >= 0 and world.player(pid) != null:
			col = world.player(pid).color.lightened(0.25)
		var line := UiKit.label("%s  %s" % [UiKit.year_text(int(h.get("year", 0))), UiKit.format_message(world, h)], 12, col)
		line.autowrap_mode = TextServer.AUTOWRAP_WORD
		line.custom_minimum_size.x = 400
		list.add_child(line)
	box.add_child(UiKit.button(Data.t("menu_main_menu"), func() -> void: game.app.call("show_main_menu")))


## Score of every civilization over time: a line per player.
static func _score_chart(world: World, size: Vector2) -> Control:
	var chart := Control.new()
	chart.custom_minimum_size = size
	chart.draw.connect(func() -> void:
		chart.draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.3))
		var top := 1
		var n := 1
		for k: String in world.score_history:
			var arr: Array = world.score_history[k]
			n = maxi(n, arr.size())
			for v: Variant in arr:
				top = maxi(top, int(v))
		for k2: String in world.score_history:
			var arr2: Array = world.score_history[k2]
			var p: Player = world.player(int(k2))
			if p == null or arr2.size() < 2:
				continue
			var pts := PackedVector2Array()
			for i: int in arr2.size():
				pts.append(Vector2(float(i) / float(maxi(1, n - 1)) * (size.x - 8.0) + 4.0, size.y - 4.0 - float(arr2[i]) / float(top) * (size.y - 8.0)))
			chart.draw_polyline(pts, p.color, 2.0))
	return chart


# ---------------------------------------------------------------- infopedia

## Opens the Infopedia (InfopediaScreen) on an entry, over whatever is open.
static func civilopedia(game: GameScreen, type_name: String = "", id: String = "") -> void:
	game.open_pedia(type_name, id)


## A short word from an advisor (first steps of the game).
static func advice(game: GameScreen, key: String) -> void:
	var box: VBoxContainer = _modal(game, Vector2(440, 0))
	var head := UiKit.hbox(8)
	head.add_child(UiKit.icon_rect(SpriteBank.get_texture("civilizations", game.world.player(game.human).civ, "leader"), 48))
	head.add_child(UiKit.title(Data.t("adv_title")))
	box.add_child(head)
	var l := UiKit.label(Data.t(key), 14)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD
	l.custom_minimum_size.x = 420
	box.add_child(l)
	var row := UiKit.hbox(8)
	row.alignment = BoxContainer.ALIGNMENT_END
	row.add_child(UiKit.button(Data.t("adv_off"), func() -> void:
		game.world.settings["advisor"] = false
		Prefs.advisor = false
		Prefs.save()
		game.close_dialogs()))
	row.add_child(UiKit.primary("OK", game.close_dialogs, 100))
	box.add_child(row)
