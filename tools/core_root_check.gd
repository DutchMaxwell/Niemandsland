extends RefCounted
## One rule per core question that reads the rule files, asked on a bare `NmlCore` (as
## most table helpers make it) and on one given `CoreAssets.root()`. A difference means a
## bare instance does not find its files: rules are then lost without an error in an
## exported game, where `res://` globalizes to "". Run by the ship probe in the export.

## [question, game system, faction, rule, own]. own: the faction's book lists the rule, so it has to
## move the answer. The others are names that book does not list, which an instance without files
## grants by name.
const ASKS := [
	["deploy_unit_kind", "gf", "soul_snatcher_cults", "Fanatic", true],
	["arrival_rings", "gf", "alien_hives", "Surprise Attack", true],
	["reserve_claim", "gf", "alien_hives", "Surprise Attack", true],
	["bounding_place", "gf", "wolf_brothers", "Wolfborn", true],
	["bounding_roll", "gf", "wolf_brothers", "Wolfborn", true],
	["dash_roll", "gf", "custodian_brothers", "Dash", true],
	["captured_melee_shroud", "gf", "battle_brothers", "Melee Shrouding", true],
	["captured_morale", "gf", "alien_hives", "Bravery", true],
	["deployment_aura_picks", "gff", "battle_brothers", "Bravery Aura", true],
	["picked_auras", "gff", "battle_brothers", "Bravery Aura", true],
	["ev_aura_grants", "gf", "alien_hives", "Ravage Aura", true],
	["ev_brace_unit_rule", "gf", "alien_hives", "Brace", true],
	["ev_estimate_ctx", "gf", "alien_hives", "Aircraft", true],
	["ev_unit_facts", "gf", "alien_hives", "Aircraft", true],
	["royal_legion_range_in", "gf", "alien_hives", "Extra Reach", true],
	["teleport_rule_name", "aof", "ghostly_undead", "Ethereal", true],
	["shoot_flags", "gf", "alien_hives", "Quick Shot", false],
	["quick_shot_allows", "gf", "alien_hives", "Quick Shot", false],
	["redeploy_carrier", "aof", "beastmen", "Re-Deployment", false],
	["redeploy_unit_facts", "aof", "beastmen", "Re-Deployment", false],
	["reinforcement_zone", "gf", "alien_hives", "Reinforcement", false],
]


## {"asked": number of questions, "red": the ones that answered differently or tested nothing}
static func run() -> Dictionary:
	var bare: Object = ClassDB.instantiate("NmlCore")
	var rooted: Object = ClassDB.instantiate("NmlCore")
	rooted.set_repo_root(CoreAssets.root())
	var epoch := AiActRecorder.rules_epoch
	var red: Array[String] = []
	for ask: Array in ASKS:
		var fn: String = ask[0]
		if not bare.has_method(fn):
			red.append(fn + " (gone from the core)")
			continue
		var args := _args(fn, ask[1], ask[2], ask[3], epoch)
		var want := var_to_str(rooted.callv(fn, args.duplicate(true)))
		if var_to_str(bare.callv(fn, args)) != want:
			red.append(fn)
		elif ask[4] and want == var_to_str(rooted.callv(fn, _args(fn, ask[1], ask[2], "", epoch))):
			red.append(fn + " (the rule no longer moves the answer)")
	# The game header is the one door that refuses loudly without the files.
	var header := {"profiles": {"u1": _view("gf", "alien_hives", "")}, "knobs": {"rules_epoch": epoch}}
	if not bare.set_game_header(header):
		red.append("set_game_header")
	return {"asked": ASKS.size() + 1, "red": red}


static func _view(system: String, faction: String, rule: String) -> Dictionary:
	var own: Array = [] if rule.is_empty() else [rule]
	var gun := {"name": "gun", "range": 24, "attacks": 2, "count": 3, "ap": 0,
		"rules": own.duplicate()}
	return {"unit_id": "u1", "name": "Unit", "quality": 4, "defense": 4, "tough": 1, "cost": 100,
		"wounds_max": [1, 1, 1], "model_count": 3, "alive": 3, "weapons": [gun],
		"special_rules": own, "item_grants": [],
		"attached_hero_rules": [], "heroes": [], "command_picks": [], "aura_picks": {},
		"limited_used": [],
		"fatigued": false, "shaken": false, "game_system": system, "faction_folder": faction}


static func _args(fn: String, system: String, faction: String, rule: String,
		epoch: int) -> Array:
	var view := _view(system, faction, rule)
	match fn:
		"bounding_roll":
			return [view, epoch, 12345]
		"dash_roll":
			return [view, epoch, 12345, false]
		"reinforcement_zone":
			return [view, 2, epoch]
		"quick_shot_allows":
			return [view, {}, {}, epoch]
		"deployment_aura_picks":
			return [system, faction, [["u1", "Unit", 1, 100, PackedStringArray(view["special_rules"])],
				["u2", "Other", 1, 50, PackedStringArray()]], epoch]
		_:
			return [view, epoch]
