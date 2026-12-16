class_name Pathfinder
extends RefCounted
## A* over hex cells for one unit. Costs come from World.step_cost (twelfths of a
## move point). Unknown tiles are assumed passable at the cost of one move.


static func find(world: World, unit: Unit, target: Vector2i, max_nodes: int = 8000) -> Array[Vector2i]:
	var map: HexMap = world.map
	target = map.wrap_cell(target)
	var start: Vector2i = unit.cell
	var empty: Array[Vector2i] = []
	if start == target or not map.in_bounds(target):
		return empty
	var open := _Heap.new()
	var came: Dictionary = {start: start}
	var cost: Dictionary = {start: 0}
	open.push(start, 0)
	var expanded := 0
	var player: Player = world.player(unit.owner)
	while not open.is_empty():
		var cur: Vector2i = open.pop()
		if cur == target:
			break
		expanded += 1
		if expanded > max_nodes:
			return empty
		for n: Vector2i in map.neighbors(cur):
			var step: int
			if player.visibility.size() > 0 and player.visibility[map.index_of(n)] == Player.VIS_UNKNOWN:
				step = Unit.MP
			else:
				step = world.step_cost(unit, cur, n)
			if step < 0:
				continue
			# Enemy units and foreign units block everything except the target itself.
			if n != target and world.blocked_for(unit, n):
				continue
			var nc: int = int(cost[cur]) + step
			if not cost.has(n) or nc < int(cost[n]):
				cost[n] = nc
				came[n] = cur
				open.push(n, nc + map.distance(n, target) * Unit.MP)
	if not came.has(target):
		return empty
	var path: Array[Vector2i] = []
	var c: Vector2i = target
	while c != start:
		path.push_front(c)
		c = came[c]
	return path


## Cells a unit can reach within max_turns: { cell: turn } where turn 1 is this
## turn (with the moves it has left) and turn 2 the next one. Uses the same step
## costs as movement; a unit may always make one step with full moves.
static func reachable(world: World, unit: Unit, max_turns: int = 2, max_nodes: int = 4000) -> Dictionary:
	var map: HexMap = world.map
	var full: int = world.full_moves(unit)
	var best: Dictionary = {unit.cell: [1, unit.moves_left]}  # cell -> [turn, moves left]
	var open := _Heap.new()
	open.push(unit.cell, _key(1, unit.moves_left))
	var out: Dictionary = {}
	var expanded := 0
	while not open.is_empty() and expanded < max_nodes:
		var cur: Vector2i = open.pop()
		expanded += 1
		var state: Array = best[cur]
		var turn: int = state[0]
		var left: int = state[1]
		for n: Vector2i in map.neighbors(cur):
			var cost: int = world.step_cost(unit, cur, n)
			if cost < 0 or world.blocked_for(unit, n):
				continue
			var nturn: int = turn
			var nleft: int
			if left >= cost or (left == full and left > 0):
				nleft = maxi(0, left - cost)
			else:
				nturn = turn + 1
				nleft = maxi(0, full - cost)
			if left == 0:
				nturn = turn + 1
				nleft = maxi(0, full - cost)
			if nturn > max_turns:
				continue
			var key: int = _key(nturn, nleft)
			if not best.has(n) or key < _key(int(best[n][0]), int(best[n][1])):
				best[n] = [nturn, nleft]
				out[n] = nturn
				open.push(n, key)
	out.erase(unit.cell)
	return out


static func _key(turn: int, left: int) -> int:
	return turn * 1000 - left


## Turns needed to walk a path (1 = this turn).
static func path_turns(world: World, unit: Unit, path: Array[Vector2i]) -> int:
	var full: int = world.full_moves(unit)
	var left: int = unit.moves_left
	var turn := 1
	var cur: Vector2i = unit.cell
	for n: Vector2i in path:
		var cost: int = maxi(1, world.step_cost(unit, cur, n))
		if left <= 0 or (left < cost and left != full):
			turn += 1
			left = full
		left = maxi(0, left - cost)
		cur = n
	return turn


## Minimal binary heap keyed by priority.
class _Heap:
	var _items: Array = []  # [priority, cell]

	func is_empty() -> bool:
		return _items.is_empty()

	func push(cell: Vector2i, priority: int) -> void:
		_items.append([priority, cell])
		var i: int = _items.size() - 1
		while i > 0:
			var parent: int = (i - 1) >> 1
			if int(_items[parent][0]) <= int(_items[i][0]):
				break
			var tmp: Array = _items[parent]
			_items[parent] = _items[i]
			_items[i] = tmp
			i = parent

	func pop() -> Vector2i:
		var top: Vector2i = _items[0][1]
		var last: Array = _items.pop_back()
		if not _items.is_empty():
			_items[0] = last
			var i := 0
			var n: int = _items.size()
			while true:
				var l: int = i * 2 + 1
				var r: int = l + 1
				var m: int = i
				if l < n and int(_items[l][0]) < int(_items[m][0]):
					m = l
				if r < n and int(_items[r][0]) < int(_items[m][0]):
					m = r
				if m == i:
					break
				var tmp: Array = _items[m]
				_items[m] = _items[i]
				_items[i] = tmp
				i = m
		return top
