class_name Player
extends RefCounted
## A civilization in the game: knowledge, economy settings, diplomacy and vision.

const VIS_UNKNOWN: int = 0
const VIS_EXPLORED: int = 1
const VIS_VISIBLE: int = 2

var id: int = 0
var civ: String = ""
var color: Color = Color.WHITE
var human: bool = false
var barbarian: bool = false        # bandits: never takes a turn, at war with all
var alive: bool = true
var techs: Dictionary = {}        # tech id -> true
var research: String = ""
var research_progress: int = 0
var research_goal: String = ""   # a far tech; research walks its prerequisites
var civics: Dictionary = {}       # civic id -> true
var civic: String = ""
var civic_progress: int = 0
var gold: int = 0
var science_rate: int = 50
var luxury_rate: int = 0
var government: String = ""
var target_government: String = ""
var anarchy_turns: int = 0
var faith: int = 0
var religion: String = ""         # id of the religion this player founded
var policies: Dictionary = {}     # slot key ("economic:0") -> civic id whose card is in it (see Policies)
var policy_free: bool = false     # cards may change for free (a civic was just adopted or the government changed)
var tax_level: String = ""        # taxation level id from rules.taxes ("" = default, see Taxes)
var state_policy: Dictionary = {}       # state policy axis id -> level (see StatePolicy)
var state_policy_turn: Dictionary = {}  # axis id -> turn of its last change
var visibility: PackedByteArray = PackedByteArray()
var visible_cells: PackedInt32Array = PackedInt32Array()  # cache of VIS_VISIBLE indices, not saved
var met: Dictionary = {}          # player id -> true
var discovered: Dictionary = {}   # Vector2i -> true: deposits this player has found
var surveyed: Dictionary = {}     # Vector2i -> deepest depth surveyed
var at_war: Dictionary = {}       # player id -> turn the war started
var peace_since: Dictionary = {}  # player id -> turn peace was made
var city_name_index: int = 0
var units_built: int = 0
var projects: Dictionary = {}      # project id -> turn finished
var great_works: int = 0          # great works created by great artists
var culture_total: int = 0        # culture made over the whole game
var tourism_total: int = 0        # tourism drawn over the whole game
var gp_points: Dictionary = {}     # great person type -> points
var gp_count: Dictionary = {}      # great person type -> how many were born
var seen_wonders: Dictionary = {}  # natural wonder id -> turn first seen
var era: String = ""
var ai_goal: String = ""           # the victory an AI aims for (see AIPlayer)               # id of the latest era entered (see World.update_era)


func knows(tech_id: String) -> bool:
	return techs.has(tech_id)


func is_at_war(other: int) -> bool:
	return at_war.has(other)


func tax_rate() -> int:
	return 100 - science_rate - luxury_rate


func to_dict() -> Dictionary:
	return {
		"id": id, "civ": civ, "color": color.to_html(false), "human": human, "barbarian": barbarian, "alive": alive,
		"techs": techs.keys(), "research": research, "research_progress": research_progress, "research_goal": research_goal,
		"civics": civics.keys(), "civic": civic, "civic_progress": civic_progress,
		"gold": gold, "science_rate": science_rate, "luxury_rate": luxury_rate,
		"government": government, "target_government": target_government, "anarchy_turns": anarchy_turns,
		"faith": faith, "religion": religion,
		"policies": policies.duplicate(), "policy_free": policy_free, "tax_level": tax_level,
		"state_policy": state_policy.duplicate(), "state_policy_turn": state_policy_turn.duplicate(),
		"visibility": Marshalls.raw_to_base64(visibility),
		"met": met.keys(), "at_war": _int_keys(at_war), "peace_since": _int_keys(peace_since),
		"city_name_index": city_name_index, "units_built": units_built, "era": era, "ai_goal": ai_goal, "seen_wonders": seen_wonders.duplicate(), "gp_points": gp_points.duplicate(), "great_works": great_works, "projects": projects.duplicate(), "culture_total": culture_total, "tourism_total": tourism_total, "gp_count": gp_count.duplicate(),
		"discovered": _cells(discovered), "surveyed": _cells_values(surveyed),
	}


static func _cells(d: Dictionary) -> Array:
	var out: Array = []
	for c: Vector2i in d:
		out.append([c.x, c.y])
	return out


static func _cells_values(d: Dictionary) -> Array:
	var out: Array = []
	for c: Vector2i in d:
		out.append([c.x, c.y, int(d[c])])
	return out


static func _int_keys(d: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for k: int in d:
		out[str(k)] = d[k]
	return out


static func from_dict(d: Dictionary) -> Player:
	var p := Player.new()
	p.id = int(d["id"])
	p.civ = str(d["civ"])
	p.color = Color.html(str(d.get("color", "#ffffff")))
	p.human = bool(d.get("human", false))
	p.alive = bool(d.get("alive", true))
	for t: String in d.get("techs", []):
		p.techs[t] = true
	p.research = str(d.get("research", ""))
	p.research_progress = int(d.get("research_progress", 0))
	p.research_goal = str(d.get("research_goal", ""))
	for t: String in d.get("civics", []):
		p.civics[t] = true
	p.civic = str(d.get("civic", ""))
	p.civic_progress = int(d.get("civic_progress", 0))
	p.gold = int(d.get("gold", 0))
	p.science_rate = int(d.get("science_rate", 50))
	p.luxury_rate = int(d.get("luxury_rate", 0))
	p.government = str(d.get("government", ""))
	p.target_government = str(d.get("target_government", ""))
	p.anarchy_turns = int(d.get("anarchy_turns", 0))
	p.faith = int(d.get("faith", 0))
	p.barbarian = bool(d.get("barbarian", false))
	p.religion = str(d.get("religion", ""))
	for k4: String in (d.get("policies", {}) as Dictionary):
		p.policies[k4] = str(d["policies"][k4])
	p.policy_free = bool(d.get("policy_free", false))
	p.tax_level = str(d.get("tax_level", ""))
	for k5: String in (d.get("state_policy", {}) as Dictionary):
		p.state_policy[k5] = int(d["state_policy"][k5])
	for k6: String in (d.get("state_policy_turn", {}) as Dictionary):
		p.state_policy_turn[k6] = int(d["state_policy_turn"][k6])
	p.visibility = Marshalls.base64_to_raw(str(d.get("visibility", "")))
	for m: Variant in d.get("met", []):
		p.met[int(m)] = true
	for k: String in (d.get("at_war", {}) as Dictionary):
		p.at_war[int(k)] = int(d["at_war"][k])
	for k: String in (d.get("peace_since", {}) as Dictionary):
		p.peace_since[int(k)] = int(d["peace_since"][k])
	p.city_name_index = int(d.get("city_name_index", 0))
	p.units_built = int(d.get("units_built", 0))
	p.era = str(d.get("era", ""))
	p.ai_goal = str(d.get("ai_goal", ""))
	p.great_works = int(d.get("great_works", 0))
	for k3: String in (d.get("projects", {}) as Dictionary):
		p.projects[k3] = int(d["projects"][k3])
	p.culture_total = int(d.get("culture_total", 0))
	p.tourism_total = int(d.get("tourism_total", 0))
	for k1: String in (d.get("gp_points", {}) as Dictionary):
		p.gp_points[k1] = int(d["gp_points"][k1])
	for k2: String in (d.get("gp_count", {}) as Dictionary):
		p.gp_count[k2] = int(d["gp_count"][k2])
	for k: String in (d.get("seen_wonders", {}) as Dictionary):
		p.seen_wonders[k] = int(d["seen_wonders"][k])
	for c: Array in d.get("discovered", []):
		p.discovered[Vector2i(int(c[0]), int(c[1]))] = true
	for c2: Array in d.get("surveyed", []):
		p.surveyed[Vector2i(int(c2[0]), int(c2[1]))] = int(c2[2])
	return p
