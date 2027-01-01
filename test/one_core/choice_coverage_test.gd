extends GdUnitTestSuite
## Choice coverage: every choice the rules core can ask is asked of a human owner, at every human seat, by default.
## A choice the core can open but the game never probes is decided silently by the core's automatic pick for a human - the class
## of defect behind three late review findings (the cast wound allocation never probed, the Surprise Attack burst's casualties
## picked for a human owner, a choice that was only ON in tests that forced its switch).
## The list of choices is read from the core's own sources (every `format!("<kind>:...")` id and every `const X: &str = "<kind>:"`
## prefix under core/nml-core/src), not copied by hand: a new choice id in the core turns this suite red until it is either probed
## here or pinned in KNOWN_GAPS with its reason.
## Checked, with the switch cache empty and every `NML_ONE_CORE_CHOICE_*` variable unset (the shipped default):
## (1) every id shape the core builds is a row of SHAPES, KNOWN_GAPS or NOT_CHOICE, and every row still exists in the core;
## (2) every kind is ON by default and has its own sentence (`choice_purpose`);
## (3) `CoreActivation.pending_choices` probes the exact id or the core opens it during the step for a human owner
##     in solo (beside an AI seat), hotseat and an online room.
## (4) every pinned gap is still a gap (fixing one without removing the pin is red).
## Real: the main scene, the door's probe code. Constructed: the units (ParityTable), the online peer (a recording NetworkManager).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RollLog := preload("res://test/support/roll_log_facade.gd")
const CORE_SRC := "res://core/nml-core/src"
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.5, "game_system": "gf",
	"faction_folder": "battle_brothers", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 2, "count": 2, "rules": []}

## Every choice id shape the core builds, and the scenario that must probe it for a human owner. `seats`: where the owner is human
## (a push is the human attacker's choice; the pushed unit's placement belongs to a human defender, so it needs two human sides).
const SHAPES := {
	"blast_split:*:*:crossing_strike": {"scenario": "strike_split", "seats": ["solo", "hotseat", "online"]},
	"wound_alloc:*:*:blast:*:crossing_strike": {"scenario": "strike_spill", "seats": ["solo", "hotseat", "online"]},
	"wound_alloc:*:*:crossing_strike": {"scenario": "strike_alloc", "seats": ["solo", "hotseat", "online"]},
	"wound_alloc:*:*:retreating_strike": {"scenario": "retreat_alloc", "seats": ["solo", "hotseat", "online"]},
	"versatile_defense:*:crossing_strike": {"scenario": "strike_defense", "seats": ["solo", "hotseat", "online"]},
	"feat:*:*:*": {"scenario": "feat", "seats": ["solo", "hotseat", "online"]},
	"feat:*:melee:unit:1": {"scenario": "feat_key", "seats": ["solo", "hotseat", "online"]},
	"wound_alloc:*:*:*": {"scenario": "volley_alloc", "seats": ["solo", "hotseat", "online"]},
	"wound_alloc:*:*:surprise": {"scenario": "surprise_alloc", "seats": ["solo", "hotseat", "online"]},
	"wound_alloc:*:*:cast:*": {"scenario": "cast_alloc", "seats": ["solo", "hotseat", "online"]},
	"wound_alloc:effect:*:0": {"scenario": "effect_alloc", "seats": ["solo", "hotseat", "online"]},
	"wound_alloc:dangerous:*:0": {"scenario": "dangerous_alloc", "seats": ["solo", "hotseat", "online"]},
	"wound_alloc:morale:*:0": {"scenario": "morale_alloc", "seats": ["solo", "hotseat", "online"]},
	"hero_morale:*": {"scenario": "hero_morale", "seats": ["solo", "hotseat", "online"]},
	"wound_alloc:*:*:breath": {"scenario": "breath_alloc", "seats": ["solo", "hotseat", "online"]},
	"wound_alloc:*:*:crossing": {"scenario": "crossing_alloc", "seats": ["solo", "hotseat", "online"]},
	"wound_alloc:*:*:storm:*": {"scenario": "storm_alloc", "seats": ["solo", "hotseat", "online"]},
	"wound_alloc:*:*:melee:impact": {"scenario": "melee_alloc_impact", "seats": ["solo", "hotseat", "online"]},
	"wound_alloc:*:*:melee:counter": {"scenario": "melee_alloc_counter", "seats": ["solo", "hotseat", "online"]},
	"wound_alloc:*:*:melee:strike": {"scenario": "melee_alloc_strike", "seats": ["solo", "hotseat", "online"]},
	"wound_alloc:*:*:melee:back": {"scenario": "melee_alloc_back", "seats": ["solo", "hotseat", "online"]},
	"wound_alloc:*:*:melee:retaliate": {"scenario": "melee_alloc_retaliate", "seats": ["solo", "hotseat", "online"]},
	"wound_alloc:*:*:melee:deathstrike": {"scenario": "melee_alloc_deathstrike", "seats": ["solo", "hotseat", "online"]},
	"wound_alloc:*:*:melee:selfdestruct": {"scenario": "melee_alloc_selfdestruct", "seats": ["solo", "hotseat", "online"]},
	"takedown_model:*:*": {"scenario": "takedown", "seats": ["solo", "hotseat", "online"]},
	"takedown_model:*:*:melee": {"scenario": "takedown_melee", "seats": ["solo", "hotseat", "online"]},
	"takedown_model:*:*:cast:*": {"scenario": "cast_model_pick", "seats": ["solo", "hotseat", "online"]},
	"post_melee:*": {"scenario": "post_melee", "seats": ["solo", "hotseat", "online"]},
	"post_melee:*:step": {"scenario": "defender_step", "seats": ["solo", "hotseat", "online"]},
	"post_melee:*:target": {"scenario": "defender_target", "seats": ["solo", "hotseat", "online"]},
	"interference:*:*:*": {"scenario": "interference", "seats": ["solo", "hotseat", "online"]},
	"reckless_piercing:*": {"scenario": "reckless_piercing", "seats": ["solo", "hotseat", "online"]},
	"spot_markers:*:*": {"scenario": "spot_markers", "seats": ["solo", "hotseat", "online"]},
	"spot_markers:*:*:ap": {"scenario": "spot_markers_ap", "seats": ["solo", "hotseat", "online"]},
	"spot_markers:*:*:tag": {"scenario": "tag_marker", "seats": ["solo", "hotseat", "online"]},
	"spot_markers:*:*:tag:ap": {"scenario": "tag_marker_ap", "seats": ["solo", "hotseat", "online"]},
	"tag_target:*": {"scenario": "tag_target", "seats": ["solo", "hotseat", "online"]},
	"tag_target:*:*": {"scenario": "tag_target_rule", "seats": ["solo", "hotseat", "online"]},
	"strike_back:*:*": {"scenario": "strike_back", "seats": ["solo", "hotseat", "online"]},
	"blast_split:*:*": {"scenario": "blast_split", "seats": ["solo", "hotseat", "online"]},
	"blast_split:*:*:melee": {"scenario": "melee_split", "seats": ["solo", "hotseat", "online"]},
	"blast_split:*:*:cast:*": {"scenario": "cast_split", "seats": ["solo", "hotseat", "online"]},
	"wound_alloc:*:*:blast:*": {"scenario": "blast_spill_alloc", "seats": ["solo", "hotseat", "online"]},
	"push:*:*": {"scenario": "push", "seats": ["solo", "hotseat", "online"]},
	"push_to:*:*": {"scenario": "push_to", "seats": ["solo", "hotseat", "online"]},
	"push_replace:*": {"scenario": "push_replace", "seats": ["hotseat", "online"]},
	"mind_control:*:*": {"scenario": "mind_control", "seats": ["solo", "hotseat", "online"]},
	"versatile_defense:*": {"scenario": "versatile_defense", "seats": ["solo", "hotseat", "online"]},
	"versatile_mode:*": {"scenario": "versatile", "seats": ["solo", "hotseat", "online"]},
	"reanimation:*": {"scenario": "reanimation", "seats": ["solo", "hotseat", "online"]},
	"parry_pick:*:*:melee:*#*": {"scenario": "parry_pick", "seats": ["solo", "hotseat", "online"]},
}

## Choices the core can ask that no game seam asks a human owner today: the core's automatic pick decides them. Each row names why
## and where it belongs; the row is deleted when the choice is wired (test (4) goes red until it is).
const KNOWN_GAPS := {
	"shaken_pivot:*": {"scenario": "", "why": "the Regiments table prompt for a Shaken pivot is pending. "
		+ "Until the owner can answer, the core turns toward the nearest living enemy"},
	"spot_target:*": {"scenario": "", "why": "the Precision Spotter target is answered ahead, by the radial Spot (CoreActivation."
		+ "record_spot; drive sends it with the action), not probed. Without a pick the core spots the nearest enemy, as before"},
}

## Ids the core builds that are not choices (options of a choice, roster keys, row keys).
const NOT_CHOICE := {
	"pivot": "the answer to shaken_pivot in signed degrees",
	"pose": "the answer to post_melee for a regiment block: facing and the middle of the front edge",
	"slot": "an option of wound_alloc / takedown_model",
	"hero": "an option of takedown_model",
	"dead": "an option of the reanimation choice",
	"spawn": "a roster key of a spawned unit",
	"spell": "a rules-row key",
	"rule": "the name of a lent rule a step used up, for the table to spend",
	"pushed": "a free-answer hint of push_replace",
	"max": "a free-answer hint of tag_target",
}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Variant
var _env_before := {}


## A real NetworkManager with only the transport swapped out (the online room's remote peer owns slot 2).
class FakeNet extends "res://scripts/network_manager.gd":
	func is_multiplayer_active() -> bool:
		return true

	func get_my_player_slot() -> int:
		return 1

	func _validate_rpc_ready(_context: String = "") -> bool:
		return true

	func slot_has_human_peer(slot: int) -> bool:
		return slot == 2

	func send_command(_type: String, _payload: Variant = {}, _target_peer: int = 0) -> bool:
		return true

	func broadcast_log_event(_category: int, _text: String, _ai: bool = false, _detail: String = "") -> void:
		pass


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	# The shipped default: no switch variable, an empty switch cache (no test forces a kind on).
	for kind in _core_kinds():
		var name := "NML_ONE_CORE_CHOICE_%s" % str(kind).to_upper()
		if OS.has_environment(name):
			_env_before[name] = OS.get_environment(name)
			OS.unset_environment(name)
	CoreActivation._choice_on = {}


func after_test() -> void:
	for name in _env_before:
		OS.set_environment(str(name), str(_env_before[name]))
	_env_before = {}
	CoreActivation._choice_on = {}
	if _main != null:
		CoreActivation.reset_all(_main)
		_main.network_manager = _real_net
		_main.solo_ai_slots = {}
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


# ---- the core's own list ----

static func _rust_files(dir: String) -> Array:
	var out: Array = []
	for f in DirAccess.get_files_at(dir):
		if str(f).ends_with(".rs"):
			out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		out.append_array(_rust_files(dir.path_join(d)))
	return out


## Every id shape the core's sources build: `format!("kind:{a}:{b}")` -> `kind:*:*`; a `{CONST}` that names a choice prefix is
## expanded (`format!("{VERSATILE_MODE}{unit}")` -> `versatile_mode:*`); a prefix constant no format builds counts as `kind:*`.
## A shape ending in ":" is a stem (a prefix match), not an id. Tests under src/ are read too: an id only a test builds is still an
## id the core accepts.
static func core_shapes() -> Dictionary:
	var consts := {}
	var formats: Array = []
	var const_re := RegEx.create_from_string("const ([A-Z_]+): &str = \"([a-z_]+:)\";")
	var fmt_re := RegEx.create_from_string("format!\\(\\s*\"([^\"]*)\"")
	for path in _rust_files(CORE_SRC):
		var src := FileAccess.get_file_as_string(str(path))
		for m in const_re.search_all(src):
			consts[m.get_string(1)] = m.get_string(2)
		for m in fmt_re.search_all(src):
			formats.append(m.get_string(1))
	var named := RegEx.create_from_string("\\{([A-Z_]+)\\}")
	var hole := RegEx.create_from_string("\\{[^}]*\\}")
	var id_like := RegEx.create_from_string("^[a-z_]+:[^ ]*$")
	var shapes := {}
	for f in formats:
		var s := str(f)
		for m in named.search_all(s):
			if consts.has(m.get_string(1)):
				s = s.replace(m.get_string(0), str(consts[m.get_string(1)]))
		s = hole.sub(s, "*", true)
		if id_like.search(s) != null and not s.ends_with(":"):
			shapes[s] = true
	for c in consts.values():
		var kind := str(c).trim_suffix(":")
		if not shapes.keys().any(func(s: String) -> bool: return s.get_slice(":", 0) == kind):
			shapes[kind + ":*"] = true
	return shapes


static func _core_kinds() -> Array:
	var kinds: Array = []
	for s in core_shapes():
		var kind := str(s).get_slice(":", 0)
		if not NOT_CHOICE.has(kind) and not kinds.has(kind):
			kinds.append(kind)
	return kinds


static func _shape_matches(shape: String, id: String) -> bool:
	return RegEx.create_from_string("^" + shape.replace("*", "[^:]+") + "$").search(id) != null


# ---- seats and scenarios ----

func _seat(seat: String) -> void:
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.network_manager = _real_net
	match seat:
		"solo":
			_main.solo_ai_slots = {2: true}
		"hotseat":
			_main.solo_ai_slots = {}
		"online":
			var net: FakeNet = auto_free(FakeNet.new())
			net.army_manager = _main.opr_army_manager
			_main.network_manager = net
			_main.solo_ai_slots = {}


func _unit(player: int, name: String, x_in: float, extra := {}, weapon := RIFLE) -> GameUnit:
	return ParityTable._make_unit(_main, SIDE.merged({"player": player, "name": name, "models": 3, "x_in": x_in}, true)
		.merged(extra, true), weapon)


static func _shoot(target: GameUnit) -> Array:
	return [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": target.unit_id}]


## Only the step knows which enemy the move reaches. Exercise its choice with no table probes.
func _strike_probe(scenario: String) -> Dictionary:
	var retreat := scenario == "retreat_alloc"
	var side := {"game_system": "aofs", "faction_folder": "dark_elves"}
	var weapon := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
	if not retreat:
		weapon.rules = ["Crossing Strike", "Blast(3)"]
	var striker := _unit(2, "Striker", 0.0, side.merged({"models": 1,
		"rules": ["Harassing", "Retreating Strike(1)"] if retreat else ["Flying"]}), weapon)
	var target := _unit(1, "Guard", 5.0, side.merged({"tough": 3, "rules": [] if retreat else ["Versatile Defense"]}))
	var owner := target.unit_id
	var t := [{"t": "begin"}]
	if retreat:
		t.append({"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": target.unit_id})
	else:
		var neighbour := _unit(1, "Neighbour", 7.5, side.merged({"tough": 3}))
		if scenario == "strike_spill":
			owner = neighbour.unit_id
		for model in neighbour.models:
			(model as ModelInstance).node.global_position.z += 2.0 * 0.0254
		t.append({"t": "placed", "positions": [Vector3(10.0 * 0.0254, 0.0, 0.0)]})
		t.append({"t": "intent", "kind": AiDecision.Action.RUSH})
	var ids := _core_asks(striker, owner, t, retreat)
	_main.opr_army_manager.game_units.clear()
	var pair := "%s:%s" % [striker.unit_id, owner]
	var want := {"strike_defense": "versatile_defense:%s:crossing_strike" % target.unit_id,
		"strike_split": "blast_split:%s:crossing_strike" % pair, "strike_alloc": "wound_alloc:%s:crossing_strike" % pair,
		"strike_spill": "wound_alloc:%s:blast:0:crossing_strike" % pair,
		"retreat_alloc": "wound_alloc:%s:retreating_strike" % pair}
	return {"ids": ids, "want": want[scenario]}


## A Rending six and a plain hit: two Parry groups, so the defender is asked which hit to block.
func _parry_probe() -> Dictionary:
	var striker := _unit(2, "ParryStriker", 0.0, {"game_system": "gff", "faction_folder": "robot_legions", "models": 1},
		{"name": "Blade", "range_in": 0, "attacks": 2, "count": 1, "rules": ["Rending"]})
	var target := _unit(1, "Parrier", 2.0, {"game_system": "gff", "faction_folder": "robot_legions", "models": 1, "rules": ["Parry(1)"]})
	var epoch := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 245
	_main.solo_controller._core_header_done = false
	var t := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": target.unit_id}]
	var ids := _core_asks(striker, target.unit_id, t, false, true)
	AiActRecorder.rules_epoch = epoch
	_main.opr_army_manager.game_units.clear()
	return {"ids": ids, "want": "parry_pick:%s:%s:melee:strike#1" % [striker.unit_id, target.unit_id]}


## A melee and a spell whose Blast leaves one hit over. Only their dice tell, so the step asks without a probe.
func _split_probe(scenario: String) -> Dictionary:
	var side := {"game_system": "aofs", "faction_folder": "furious_tribes"}
	var foe := _unit(2, "Foe", 0.0, side.merged({"models": 1, "rules": ["Caster(3)"]}),
		{"name": "Hammer", "range_in": 0, "attacks": 1, "count": 1, "rules": ["Blast(3)"]})
	var target := _unit(1, "Guard", 5.0, side)
	_unit(1, "Neighbour", 7.0, side)
	var t := [{"t": "begin"}]
	if scenario == "melee_split":
		t.append({"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": target.unit_id})
	else:
		foe.casts_current = 1
		t.append({"t": "intent", "kind": AiDecision.Action.HOLD})
		t.append({"t": "cast", "seq": 0, "caster": foe.unit_id, "spell": "Tear!", "targets": [target.unit_id], "threshold": 1, "base": 4})
	var ids := _core_asks(foe, target.unit_id, t, false)
	_main.opr_army_manager.game_units.clear()
	return {"ids": ids, "want": "blast_split:%s:%s:%s" % [foe.unit_id, target.unit_id, "melee" if scenario == "melee_split" else "cast:0"]}


## What the core asks `owner` by itself while `actor` plays `t` to its end. Attacks hit, saves fail unless `all_six`.
func _core_asks(actor: GameUnit, owner: String, t: Array, all_six: bool, parry_six := false) -> Array:
	var core := DangerousHarness.core_node(_main)
	var h := CoreActivation.capture(_main)
	var ids := []
	var step := ""
	for i in 32:
		var r: Dictionary = core.step_activation(h, actor.unit_id, t, false)
		step = r.step
		match step:
			"need_roll":
				var face := 6 if all_six or r.kind in ["attack", "cast"] or (parry_six and r.kind == "parry") else 1
				var faces := range(int(r.faces)).map(func(_j: int) -> int: return face)
				if parry_six and r.kind == "attack":
					faces = range(int(r.faces)).map(func(j: int) -> int: return 6 if j == 0 else 4)
				t.append({"t": "faces", "faces": faces})
			"need_choice":
				if r.owner == owner:
					ids.append(r.id)
				t.append({"t": "choice", "id": r.id, "option": "auto"})
			_:
				break
	core.release(h)
	assert_str(step).override_failure_message("The attack did not finish, last step %s, choices %s" % [step, ids]).is_equal("done")
	return ids


## {"ids": what the seam probes, "want": the exact id the core would ask}. Seat 1 is always the human owner of the choice.
func _probe(scenario: String) -> Dictionary:
	var gff := {"game_system": "gff", "faction_folder": "robot_legions"}
	match scenario:
		"strike_split", "strike_alloc", "strike_spill", "retreat_alloc", "strike_defense":
			return _strike_probe(scenario)
		"melee_split", "cast_split":
			return _split_probe(scenario)
		"parry_pick":
			return _parry_probe()
		"feat":
			var guard := _unit(1, "Guard", 0.0)
			var foe := _unit(2, "Foe", 12.0)
			return {"ids": CoreActivation.pending_choices(_main, guard, _shoot(foe)),
				"want": "feat:precision:shoot:%s" % guard.unit_id}
		"feat_key":
			var guard := _unit(1, "Guard", 0.0)
			var foe := _unit(2, "Foe", 6.0)
			var units: Dictionary = _main.opr_army_manager.game_units
			units["unit:1"] = guard
			var t := [{"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": "unit:1"}]
			var ids := CoreActivation.pending_choices(_main, foe, t)
			units.erase("unit:1")
			return {"ids": ids, "want": "feat:protection:melee:unit:1"}
		"volley_alloc":
			var gun := _unit(2, "Gun", 0.0)
			var wall := _unit(1, "Wall", 12.0)
			return {"ids": CoreActivation.pending_choices(_main, gun, _shoot(wall)),
				"want": "wound_alloc:%s:%s:0" % [gun.unit_id, wall.unit_id]}
		"blast_spill_alloc":
			var gun := _unit(2, "Mortar", 0.0, {"game_system": "gff"}, RIFLE.merged({"rules": ["Blast(3)"]}, true))
			var wall := _unit(1, "Wall", 12.0, {"game_system": "gff"})
			var near := _unit(1, "Near", 13.5, {"game_system": "gff"})
			return {"ids": CoreActivation.pending_choices(_main, gun, _shoot(wall)),
				"want": "wound_alloc:%s:%s:blast:0" % [gun.unit_id, near.unit_id]}
		"surprise_alloc":
			var lurker := _unit(2, "Lurker", 0.0, {"rules": ["Surprise Attack"]})
			var camp := _unit(1, "Camp", 6.0)
			return {"ids": CoreActivation.pending_choices(_main, lurker, [{"t": "begin"}]),
				"want": "wound_alloc:%s:%s:surprise" % [lurker.unit_id, camp.unit_id]}
		"breath_alloc", "crossing_alloc", "storm_alloc":
			var beat: Array = {"breath_alloc": ["Breath Attack", "alien_hives", "breath"],
				"crossing_alloc": ["Crossing Attack(2)", "high_elf_fleets", "crossing"],
				"storm_alloc": ["Storm of War", "daemons_of_war", "storm:0"]}[scenario]
			var bearer := _unit(2, "Bearer", 0.0, {"rules": [beat[0]], "faction_folder": beat[1]})
			var camp := _unit(1, "Camp", 6.0)
			return {"ids": CoreActivation.pending_choices(_main, bearer, [{"t": "begin"}]),
				"want": "wound_alloc:%s:%s:%s" % [bearer.unit_id, camp.unit_id, beat[2]]}
		"cast_alloc":
			var mystic := _unit(2, "Mystic", 0.0, {"rules": ["Caster(2)"]})
			var mark := _unit(1, "Mark", 12.0)
			var t := [{"t": "begin"}, {"t": "cast", "seq": 0, "caster": mystic.unit_id, "open": false, "pools": [],
				"targets": [mark.unit_id]}]
			return {"ids": CoreActivation.pending_choices(_main, mystic, t),
				"want": "wound_alloc:%s:%s:cast:0" % [mystic.unit_id, mark.unit_id]}
		"cast_model_pick":
			var mystic := _unit(1, "Mystic", 0.0, {"rules": ["Caster(2)"]})
			var mark := _unit(2, "Mark", 12.0)
			var t := [{"t": "begin"}, {"t": "cast", "seq": 0, "caster": mystic.unit_id, "open": false, "pools": [],
				"targets": [mark.unit_id]}]
			return {"ids": CoreActivation.pending_choices(_main, mystic, t),
				"want": "takedown_model:%s:%s:cast:0" % [mystic.unit_id, mark.unit_id]}
		"effect_alloc":
			var victim := _unit(1, "Victim", 6.0)
			return {"ids": CoreActivation.pending_choices(_main, victim, [{"t": "begin"}, {"t": "effect"}]),
				"want": "wound_alloc:effect:%s:0" % victim.unit_id}
		"dangerous_alloc":
			var walker := _unit(1, "Walker", 0.0, {"tough": 3})
			return {"ids": CoreActivation.pending_choices(_main, walker, [{"t": "begin"}]),
				"want": "wound_alloc:dangerous:%s:0" % walker.unit_id}
		"morale_alloc":   # the morale doors ask it (No Retreat's self-wounds), not the activation
			var squad := _unit(1, "Squad", 0.0, {"rules": ["No Retreat"]})
			return {"ids": CoreActivation.morale_wound_probes(_main, squad), "want": "wound_alloc:morale:%s:0" % squad.unit_id}
		"hero_morale":
			var squad := _unit(1, "Squad", 0.0, {"quality": 5})
			var hero := _unit(1, "Hero", 1.0, {"models": 1, "quality": 3, "rules": ["Hero"]})
			squad.unit_properties["attached_heroes"] = [hero]
			hero.unit_properties["attached_to"] = squad
			# The standalone morale doors ask it; inside an activation the core asks by itself (e2e_owner_decides_morale_test).
			return {"ids": CoreActivation.hero_morale_probes(_main, squad), "want": "hero_morale:%s" % squad.unit_id}
		"interference":
			var seer := _unit(2, "Seer", 0.0, {"rules": ["Caster(2)"]})
			var warden := _unit(1, "Warden", 12.0, {"rules": ["Caster(2)"]})
			var t := [{"t": "begin"}, {"t": "cast", "seq": 0, "caster": seer.unit_id, "open": true,
				"pools": [[1, [[warden.unit_id, 2]]]], "targets": []}]
			return {"ids": CoreActivation.pending_choices(_main, seer, t), "want": "interference:0:%s:1" % seer.unit_id}
		"reckless_piercing":
			var rash := _unit(1, "Rash", 0.0, {"game_system": "aof", "faction_folder": "daemons_of_war", "rules": ["Reckless Piercing"]})
			assert_bool(CoreActivation.open_session(_main, rash)).is_true()
			SoloHarness.instant(_main)   # the answer is the automatic one: no card, so the ask ends at once
			CoreActivation.ask_reckless(_main, rash)   # asked at "Activate", not at a declared action
			var asked: Array = (CoreActivation._sessions[rash.unit_id]["transcript"] as Array).map(
				func(e: Dictionary) -> String: return str(e.get("id", "")))
			CoreActivation.close_session(_main, rash.unit_id)
			return {"ids": asked, "want": "reckless_piercing:%s" % rash.unit_id}
		"spot_markers":
			var spotter := _unit(1, "Spotter", 0.0)
			var prey := _unit(2, "Prey", 12.0)
			prey.unit_properties["spot_markers"] = 2
			return {"ids": CoreActivation.pending_choices(_main, spotter, _shoot(prey)),
				"want": "spot_markers:%s:%s" % [spotter.unit_id, prey.unit_id]}
		"spot_markers_ap":
			var spotter := _unit(1, "Spotter", 0.0)
			var prey := _unit(2, "Prey", 12.0)
			prey.unit_properties["piercing_spot_markers"] = 2
			return {"ids": CoreActivation.pending_choices(_main, spotter, _shoot(prey)),
				"want": "spot_markers:%s:%s:ap" % [spotter.unit_id, prey.unit_id]}
		"tag_marker", "tag_marker_ap":
			var spotter := _unit(1, "Spotter", 0.0)
			var prey := _unit(2, "Prey", 12.0)
			var ap := ":ap" if scenario.ends_with("_ap") else ""
			prey.unit_properties["piercing_tag_markers" if ap else "tag_markers"] = 2
			return {"ids": CoreActivation.pending_choices(_main, spotter, _shoot(prey)),
				"want": "spot_markers:%s:%s:tag%s" % [spotter.unit_id, prey.unit_id, ap]}
		"tag_target":
			var tagger := _unit(1, "Tagger", 0.0, {"faction_folder": "jackals", "rules": ["Precision Tag"]})
			var prey := _unit(2, "Prey", 12.0)
			var h := CoreActivation.capture(_main, true)
			var ids := CoreActivation.pending_choices(_main, tagger, _shoot(prey), h)
			(_main.solo_controller as SoloController)._core_node_ready().release(h)
			return {"ids": ids, "want": "tag_target:%s" % tagger.unit_id}
		"tag_target_rule":
			var picker := _unit(1, "Picker", 0.0, {"game_system": "gf", "faction_folder": "dwarf_guilds", "rules": ["Speed Debuff"]})
			var quarry := _unit(2, "Quarry", 12.0)
			var handle := CoreActivation.capture(_main, true)
			var found := CoreActivation.pending_choices(_main, picker, _shoot(quarry), handle)
			(_main.solo_controller as SoloController)._core_node_ready().release(handle)
			return {"ids": found, "want": "tag_target:%s:Speed Debuff" % picker.unit_id}
		"strike_back":
			var charger := _unit(2, "Charger", 0.0)
			var holder := _unit(1, "Holder", 6.0)
			var t := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": holder.unit_id}]
			return {"ids": CoreActivation.pending_choices(_main, charger, t),
				"want": "strike_back:%s:%s" % [charger.unit_id, holder.unit_id]}
		"blast_split":
			var mortar := _unit(2, "Mortar", 0.0, gff, {"name": "Mortar", "range_in": 24, "attacks": 1, "count": 1, "rules": ["Blast(3)"]})
			var squad := _unit(1, "Squad", 12.0, gff)
			return {"ids": CoreActivation.pending_choices(_main, mortar, _shoot(squad)),
				"want": "blast_split:%s:%s" % [mortar.unit_id, squad.unit_id]}
		"push", "push_to":
			var raider := _unit(1, "Raider", 0.0, gff)
			var foe := _unit(2, "Foe", 12.0, gff)
			return {"ids": CoreActivation.pending_choices(_main, raider, _shoot(foe)),
				"want": "%s:%s:%s" % [scenario, raider.unit_id, foe.unit_id]}
		"push_replace":
			var raider := _unit(2, "Raider", 0.0, gff)
			var foe := _unit(1, "Foe", 12.0, gff)
			return {"ids": CoreActivation.pending_choices(_main, raider, _shoot(foe)), "want": "push_replace:%s" % foe.unit_id}
		"mind_control":
			var psion := _unit(1, "Psion", 0.0, {"faction_folder": "jackals", "rules": ["Mind Control"]})
			var foe := _unit(2, "Foe", 12.0)
			return {"ids": CoreActivation.pending_choices(_main, psion, _shoot(foe)),
				"want": "mind_control:%s:%s" % [psion.unit_id, foe.unit_id]}
		"versatile_defense":
			var vets := _unit(1, "Guard", 0.0, {"rules": ["Versatile Defense"]})
			var foe := _unit(2, "Foe", 12.0)
			return {"ids": CoreActivation.pending_choices(_main, foe, _shoot(vets)), "want": "versatile_defense:%s" % vets.unit_id}
		"versatile":
			var vets := _unit(1, "Vets", 0.0, {"rules": ["Versatile Attack"]})
			var foe := _unit(2, "Foe", 12.0)
			return {"ids": CoreActivation.pending_choices(_main, vets, _shoot(foe)), "want": "versatile_mode:%s" % vets.unit_id}
		"takedown":
			var sniper := _unit(1, "Sniper", 0.0, {}, {"name": "Sniper Rifle", "range_in": 30, "attacks": 1, "count": 1,
				"rules": ["Takedown"]})
			var foe := _unit(2, "Foe", 12.0)
			return {"ids": CoreActivation.pending_choices(_main, sniper, _shoot(foe)),
				"want": "takedown_model:%s:%s" % [sniper.unit_id, foe.unit_id]}
		"takedown_melee":
			var duelist := _unit(1, "Duelist", 0.0, {}, {"name": "Duel Blade", "range_in": 0, "attacks": 1, "count": 1,
				"rules": ["Takedown"]})
			var foe := _unit(2, "Foe", 6.0)
			var t := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": foe.unit_id}]
			return {"ids": CoreActivation.pending_choices(_main, duelist, t),
				"want": "takedown_model:%s:%s:melee" % [duelist.unit_id, foe.unit_id]}
		"melee_alloc_impact", "melee_alloc_strike", "melee_alloc_selfdestruct":
			var charger := _unit(2, "Charger", 0.0)
			var holder := _unit(1, "Holder", 6.0)
			var phase := scenario.trim_prefix("melee_alloc_")
			var t := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": holder.unit_id}]
			return {"ids": CoreActivation.pending_choices(_main, charger, t),
				"want": "wound_alloc:%s:%s:melee:%s" % [charger.unit_id, holder.unit_id, phase]}
		"melee_alloc_counter", "melee_alloc_back", "melee_alloc_retaliate", "melee_alloc_deathstrike":
			var charger := _unit(1, "Charger", 0.0)
			var holder := _unit(2, "Holder", 6.0)
			var phase := scenario.trim_prefix("melee_alloc_")
			var t := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": holder.unit_id}]
			return {"ids": CoreActivation.pending_choices(_main, charger, t),
				"want": "wound_alloc:%s:%s:melee:%s" % [holder.unit_id, charger.unit_id, phase]}
		"post_melee", "defender_step", "defender_target":
			var defender := scenario.begins_with("defender_")
			var charger := _unit(2 if defender else 1, "Charger", 0.0)
			var holder := _unit(1 if defender else 2, "Holder", 6.0)
			var t := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": holder.unit_id}]
			return {"ids": CoreActivation.pending_choices(_main, charger, t),
				"want": ("post_melee:%s:%s" % [holder.unit_id, scenario.trim_prefix("defender_")]) if defender else "post_melee:%s" % charger.unit_id}
		"reanimation":
			var bots := _unit(1, "Bots", 0.0, {"faction_folder": "robot_legions", "rules": ["Reanimation"]})
			return {"ids": CoreActivation.pending_choices(_main, bots, [{"t": "begin"}, {"t": "start"}]),
				"want": "reanimation:%s" % bots.unit_id}
	return {"ids": [], "want": "<no scenario %s>" % scenario}


# ---- the checks ----

func test_every_choice_shape_the_core_builds_is_classified() -> void:
	var shapes := core_shapes()
	assert_bool(shapes.has("wound_alloc:*:*:cast:*") and shapes.has("versatile_mode:*")) \
		.override_failure_message("the source scan found no choice ids (read %s?): %s" % [CORE_SRC, shapes.keys()]).is_true()
	var unclassified: Array = shapes.keys().filter(func(s: String) -> bool:
		return not SHAPES.has(s) and not KNOWN_GAPS.has(s) and not NOT_CHOICE.has(s.get_slice(":", 0)))
	assert_array(unclassified).override_failure_message(("the core builds choice ids nobody probes: %s - probe each for its human "
		+ "owner (CoreActivation.pending_choices) and add a SHAPES row, or pin it in KNOWN_GAPS with the reason") % [unclassified]) \
		.is_empty()
	var gone: Array = SHAPES.keys().filter(func(s: String) -> bool: return not shapes.has(s)) \
		+ KNOWN_GAPS.keys().filter(func(s: String) -> bool: return not shapes.has(s))
	assert_array(gone).override_failure_message("rows for ids the core no longer builds: %s" % [gone]).is_empty()


func test_every_choice_kind_is_on_by_default_and_named() -> void:
	var shape_kinds: Array = SHAPES.keys().map(func(s: String) -> String: return s.get_slice(":", 0))
	var gap_kinds: Array = KNOWN_GAPS.keys().map(func(s: String) -> String: return s.get_slice(":", 0)) \
		.filter(func(k: String) -> bool: return not shape_kinds.has(k))
	var off: Array = []
	var unnamed: Array = []
	for kind in _core_kinds():
		if gap_kinds.has(kind):
			continue
		if not CoreActivation.CHOICE_DEFAULT_ON.has(kind) or not CoreActivation.choice_enabled(str(kind)):
			off.append(kind)
		if CoreActivation.choice_purpose("%s:a:b:0" % kind) == "choice":
			unnamed.append(kind)
	assert_array(off).override_failure_message("choice kinds OFF by default (the core decides them for a human): %s" % [off]).is_empty()
	assert_array(unnamed).override_failure_message("choice kinds without an owner sentence (choice_purpose): %s" % [unnamed]).is_empty()


func test_every_choice_is_probed_for_a_human_owner_at_every_seat() -> void:
	var missed: Array = []
	for shape in SHAPES:
		var row: Dictionary = SHAPES[shape]
		for seat in row["seats"]:
			_seat(str(seat))
			var p := _probe(str(row["scenario"]))
			if not _shape_matches(str(shape), str(p["want"])):
				missed.append("%s: scenario id %s does not have this shape" % [shape, p["want"]])
			elif not (p["ids"] as Array).has(p["want"]):
				missed.append("%s @ %s: %s not probed (probed %s)" % [shape, seat, p["want"], p["ids"]])
	assert_array(missed).override_failure_message("choices a human owner is never asked:\n%s" % "\n".join(missed)).is_empty()


## Versatile Attack on a charge from over 9 in: at every human seat (solo, hotseat, online), the door probes
## `versatile_mode:<unit>`, shows the Versatile Attack prompt card, latches the player's `"hit"` pick (where the
## computer would pick AP(+1) for Q3+ vs Def 2+), and emits one Versatile pick log line. RED on main: the melee
## latch never asks `versatile_mode`, so no prompt card opens and AP(+1) is latched automatically.
func test_versatile_mode_charge_asks_and_latches_hit_at_every_seat() -> void:
	var ccw := {"name": "CCW", "range_in": 0, "attacks": 2, "count": 3, "rules": []}
	for seat in ["solo", "hotseat", "online"]:
		_seat(str(seat))
		var vets := _unit(1, "Vets", 0.0, {"quality": 3, "rules": ["Versatile Attack"]}, ccw)
		var foe := _unit(2, "Foe", 10.5, {"defense": 2}, {})
		var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": foe.unit_id}]
		assert_array(CoreActivation.pending_choices(_main, vets, t)) \
			.override_failure_message("versatile_mode charge not probed @ %s" % seat) \
			.contains(["versatile_mode:%s" % vets.unit_id])
		_main.seed_tray_rng(5)
		SoloHarness.fast(_main, true)
		SoloHarness.auto_saves(_main, true)
		SoloHarness.instant(_main, false)
		CoreActivation._charging = vets
		var done := {}
		var run := func() -> void:
			done["r"] = await CoreActivation.drive(_main, CoreActivation.capture(_main), vets, t, false)
		run.call()
		var card: PromptCard = null
		for _i in 120:
			for c in _main.get_children():
				if c is PromptCard and not c.is_queued_for_deletion() and (c as PromptCard).title == "Versatile Attack":
					card = c as PromptCard
					break
			if card != null or done.has("r"):
				break
			await get_tree().process_frame
		assert_object(card).override_failure_message("no Versatile Attack prompt on charge @ %s (%s)" % [seat, done]).is_not_null()
		SoloHarness.instant(_main, true)
		if card != null:
			card.animate = false
			# Q3+ vs Def 2+ recommends AP(+1); rejecting the recommendation picks +1 to hit ("hit").
			card.resolve(false)
		var deadline := Time.get_ticks_msec() + 5000
		while not done.has("r") and Time.get_ticks_msec() < deadline:
			await get_tree().process_frame
		var r: Dictionary = done.get("r", {})
		assert_str(str(r.get("step", "still waiting"))).override_failure_message("charge did not finish @ %s: %s" % [seat, r]).is_equal("done")
		assert_dict(vets.unit_properties.get("versatile_pick", {})) \
			.override_failure_message("charge did not latch 'hit' @ %s" % seat) \
			.is_equal({"hit_mod": 1, "ap": 0})
		var pick_lines: Array = (r.get("lines", []) as Array).filter(func(ln: Dictionary) -> bool:
			var txt := str(ln.get("text", ""))
			return txt.contains("picks ") and txt.contains("for this activation"))
		assert_int(pick_lines.size()).override_failure_message("expected 1 Versatile pick line @ %s, got %s" % [seat, pick_lines]).is_equal(1)
		if not pick_lines.is_empty():
			assert_str(str((pick_lines[0] as Dictionary).get("text", ""))).contains("+1 to hit")
		for u in [vets, foe]:
			_main.opr_army_manager.game_units.erase((u as GameUnit).unit_id)
			for m in (u as GameUnit).models:
				if (m as ModelInstance).node != null and is_instance_valid((m as ModelInstance).node):
					(m as ModelInstance).node.free()
		CoreActivation.reset_all(_main)
		await get_tree().process_frame


func test_tag_target_probes_every_tag_name_at_every_seat() -> void:
	var missed: Array = []
	for pair in [["Precision Tag", "jackals"], ["Precision Target", "blessed_sisters"], ["Piercing Tag", "alien_hives"]]:
		for seat in ["solo", "hotseat", "online"]:
			_seat(str(seat))
			var bearer := _unit(1, "Bearer %s %s" % [str(pair[0]).replace(" ", ""), seat], 0.0,
				{"faction_folder": pair[1], "rules": [pair[0]]})
			var prey := _unit(2, "Prey %s %s" % [str(pair[0]).replace(" ", ""), seat], 12.0)
			var want := "tag_target:%s" % bearer.unit_id
			var h := CoreActivation.capture(_main, true)
			var ids := CoreActivation.pending_choices(_main, bearer, _shoot(prey), h)
			(_main.solo_controller as SoloController)._core_node_ready().release(h)
			if not ids.has(want):
				missed.append("%s @ %s: %s not probed (probed %s)" % [pair[0], seat, want, ids])
	assert_array(missed).override_failure_message("tag names a human owner is never asked:\n%s" % "\n".join(missed)).is_empty()


func test_every_pinned_gap_is_still_a_gap() -> void:
	var fixed: Array = []
	var shape_kinds: Array = SHAPES.keys().map(func(s: String) -> String: return s.get_slice(":", 0))
	for shape in KNOWN_GAPS:
		var row: Dictionary = KNOWN_GAPS[shape]
		var kind := str(shape).get_slice(":", 0)
		if not shape_kinds.has(kind) and (CoreActivation.CHOICE_DEFAULT_ON.has(kind) or CoreActivation.choice_enabled(kind)):
			fixed.append("%s is ON by default now" % shape)
		if not str(row["scenario"]).is_empty():
			for seat in ["solo", "hotseat", "online"]:
				_seat(seat)
				var p := _probe(str(row["scenario"]))
				if (p["ids"] as Array).has(p["want"]):
					fixed.append("%s @ %s is probed now" % [shape, seat])
	assert_array(fixed).override_failure_message("a pinned gap is closed - move its row from KNOWN_GAPS to SHAPES: %s" % [fixed]) \
		.is_empty()


func test_second_melee_after_takedown_strike_no_longer_probes_a_model_pick() -> void:
	_seat("solo")
	var side := {"game_system": "aof", "faction_folder": "ogres"}
	var fighter := _unit(1, "Duelist", 0.0, side.merged({"rules": ["Takedown Strike"]}))
	var foe := _unit(2, "Foe", 6.0, side)
	var charge := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": foe.unit_id}]
	var pick := "takedown_model:%s:%s:melee" % [fighter.unit_id, foe.unit_id]
	assert_array(CoreActivation.pending_choices(_main, fighter, charge)).contains([pick])
	CoreActivation._land_once_latches(_main, fighter, {"limited_used": ["Takedown Strike"]})
	assert_array(fighter.unit_properties.get("limited_used", [])).contains(["Takedown Strike"])
	assert_array(CoreActivation.pending_choices(_main, fighter, charge)).not_contains([pick])


func test_shot_asks_once_and_only_spends_piercing_on_use(use_now: bool, test_parameters := [[true], [false]]) -> void:
	_seat("solo")
	var ogres := {"game_system": "aof", "faction_folder": "ogres"}
	var vets := _unit(1, "Vets", 0.0, ogres.merged({"rules": ["Piercing Feat"]}))
	var foe := _unit(2, "Foe", 12.0, ogres)
	_main.seed_tray_rng(5)
	SoloHarness.fast(_main, true)
	SoloHarness.auto_saves(_main, true)
	SoloHarness.instant(_main, false)
	var done := {}
	var run := func() -> void:
		done["r"] = await CoreActivation.drive(_main, CoreActivation.capture(_main), vets, _shoot(foe), false)
	run.call()
	var asked := 0
	var deadline := Time.get_ticks_msec() + 5000
	while not done.has("r") and Time.get_ticks_msec() < deadline:
		for card in _main.get_children():
			if card is PromptCard and not card.is_queued_for_deletion() and card.title.ends_with("Piercing Feat"):
				asked += 1
				card.animate = false
				SoloHarness.instant(_main, true)
				card.resolve(use_now)
		await get_tree().process_frame
	var r: Dictionary = done.get("r", {})
	assert_str(str(r.get("step", ""))).override_failure_message(str(r)).is_equal("done")
	assert_int(asked).is_equal(1)
	var flag := SoloController.shot_feat_flag("Piercing Feat")
	assert_bool(bool(vets.unit_properties.get(flag, false))).is_equal(use_now)
	var decision := "uses Piercing Feat" if use_now else "keeps Piercing Feat"
	var lines: Array = r.get("lines", [])
	assert_int(lines.filter(func(line): return str(line.get("text", "")).contains(decision)).size()).is_equal(1)
	var log_lines: Array = _main.battle_log.entries()
	var mentions := log_lines.filter(func(line): return str(line["text"]).contains("Piercing Feat"))
	assert_int(mentions.size()).is_equal(2 if use_now else 1)
	assert_int(mentions.filter(func(line): return str(line["text"]).contains("AP(+1)")).size()).is_equal(1 if use_now else 0)


func test_feat_probes_follow_the_human_for_each_attack_and_cast() -> void:
	for seat in ["solo", "hotseat", "online"]:
		_seat(seat)
		var a := _unit(1, "Guard", 0.0, {"rules": ["Precision Feat", "Piercing Feat", "Protection Feat"]})
		var b := _unit(2, "Foe", 12.0, {"rules": ["Protection Feat"]})
		var ids := CoreActivation.pending_choices(_main, a, _shoot(b))
		assert_array(ids).contains(["feat:protection:hazardous:" + a.unit_id])
		for kind in ["precision", "piercing", "takedown_shot"]:
			assert_array(ids).contains(["feat:%s:shoot:%s" % [kind, a.unit_id]])
		assert_bool(ids.has("feat:protection:shoot:%s" % b.unit_id)).is_equal(seat != "solo")
		var t := [{"t": "intent", "charge": a.unit_id, "kind": AiDecision.Action.CHARGE}]
		var melee := CoreActivation.pending_choices(_main, b, t)
		assert_array(melee).contains(["feat:protection:hazardous:" + a.unit_id])
		for kind in ["precision", "piercing", "takedown_strike", "protection"]:
			var id := "feat:%s:melee:%s" % [kind, a.unit_id]
			assert_array(melee).contains([id])
			assert_bool(melee.has("feat:%s:melee:%s" % [kind, b.unit_id])).is_equal(seat != "solo")
			t.append({"t": "choice", "id": id, "option": "keep"})
		assert_array(CoreActivation.pending_choices(_main, b, t)).not_contains(["feat:precision:melee:%s" % a.unit_id])
		var casts := [{"t": "cast", "seq": 0, "caster": b.unit_id, "targets": [a.unit_id]},
			{"t": "choice", "id": "feat:protection:cast0:%s" % a.unit_id, "option": "keep"},
			{"t": "cast", "seq": 1, "caster": b.unit_id, "targets": [a.unit_id]}]
		var asks := CoreActivation.pending_choices(_main, b, casts)
		assert_bool(asks.has("feat:protection:backlash1:" + b.unit_id)).is_equal(seat != "solo")
		assert_array(asks).contains(["feat:protection:cast1:%s" % a.unit_id])
		assert_array(asks).not_contains(["feat:protection:cast0:%s" % a.unit_id])


func test_named_hero_offers_the_host_choice_without_losing_the_named_target() -> void:
	_seat("hotseat")
	var host := _unit(1, "Guard", 0.0)
	var hero := _unit(1, "Hero", 2.0, {"models": 1, "rules": ["Hero"]})
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	var foe := _unit(2, "Foe", 12.0)
	var charge := [{"t": "intent", "charge": hero.unit_id, "kind": AiDecision.Action.CHARGE}]
	var cast := [{"t": "cast", "seq": 0, "caster": foe.unit_id, "targets": [hero.unit_id]}]
	var shot := CoreActivation.pending_choices(_main, foe, _shoot(hero))
	var melee := CoreActivation.pending_choices(_main, foe, charge)
	for id in [hero.unit_id, host.unit_id]:
		assert_array(shot).contains(["feat:protection:shoot:" + id])
		assert_array(melee).contains(["feat:takedown_strike:melee:" + id])
		assert_array(CoreActivation.pending_choices(_main, hero, _shoot(foe))).contains(["feat:takedown_shot:shoot:" + id])
		assert_array(melee).contains(["feat:protection:melee:" + id, "feat:precision:melee:" + id])
		assert_array(CoreActivation.pending_choices(_main, hero, _shoot(foe))).contains(["feat:precision:shoot:" + id])
		assert_array(CoreActivation.pending_choices(_main, foe, cast)).contains(["feat:protection:cast0:" + id])


func test_answering_precision_does_not_hide_an_automatic_protection_use() -> void:
	_seat("hotseat")
	var unit := _unit(1, "Guard", 0.0, {"game_system": "gf", "faction_folder": "robot_legions", "rules": ["Protection Feat"]})
	var row := {"unit": unit.unit_id, "unknown": false, "alive": 3, "shaken": false, "moved": false, "removed": [],
		"fatigued": false, "casts": 0, "feats_used": ["Protection Feat"]}
	var done := {"feat:" + unit.unit_id: {"Precision Feat": true}}
	await CoreActivation.land_delta(_main, [row], [], done)
	var lines: Array = _main.battle_log.entries()
	assert_int(lines.filter(func(line): return str(line.text).contains("Protection Feat: Guard spends")).size()).is_equal(1)


func test_feat_probes_skip_manual_tables_and_old_replays() -> void:
	_seat("hotseat")
	var gun := _unit(1, "Guard", 0.0)
	var foe := _unit(2, "Foe", 12.0)
	var id := "feat:precision:shoot:%s" % gun.unit_id
	var epoch := AiActRecorder.rules_epoch
	var am = _main.opr_army_manager
	am.rules_automation = RulesAutomation.Level.MANUAL
	assert_array(CoreActivation.pending_choices(_main, gun, _shoot(foe))).not_contains([id])
	am.rules_automation = RulesAutomation.Level.AUTOMATIC
	AiActRecorder.rules_epoch = 198
	assert_array(CoreActivation.pending_choices(_main, gun, _shoot(foe))).not_contains([id])
	AiActRecorder.rules_epoch = epoch
	assert_array(CoreActivation.pending_choices(_main, gun, _shoot(foe))).contains([id])


## Only the joined Hero carries the feat. The host owns the question, not the use.
func test_hero_alone_uses_precision_once_and_the_next_shot_stays_quiet() -> void:
	_seat("solo")
	var undead := {"game_system": "aof", "faction_folder": "ghostly_undead"}
	var host := _unit(1, "Guard", 0.0, undead, {})
	var hero := _unit(1, "Hero", 2.0, undead.merged({"models": 1, "rules": ["Hero", "Precision Feat"]}),
		RIFLE.merged({"count": 1}, true))
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	var foe := _unit(2, "Foe", 12.0, undead.merged({"models": 10}))
	_main.seed_tray_rng(5)
	SoloHarness.fast(_main, true)
	SoloHarness.auto_saves(_main, true)
	SoloHarness.instant(_main, true)
	var core := DangerousHarness.core_node(_main)
	var key := "feat:precision:shoot:%s" % host.unit_id
	var probe := _shoot(foe) + [{"t": "choice", "id": key, "option": ""}]
	var h := CoreActivation.capture(_main)
	var ask: Dictionary = core.step_activation(h, host.unit_id, probe, false)
	core.release(h)
	assert_str(ask.step).is_equal("need_choice")
	assert_str(ask.get("owner", "")).is_equal(host.unit_id)
	var chosen := _shoot(foe) + [{"t": "choice", "id": key, "option": "use"}]
	var r := await CoreActivation.drive(_main, CoreActivation.capture(_main), host, chosen, false)
	assert_str(str(r.get("step", ""))).override_failure_message(str(r)).is_equal("done")
	for d in r.get("delta", []):
		if str(d.unit) == host.unit_id:
			assert_bool(d.feats_used.has("Precision Feat")).is_false()
	var flag := SoloController.shot_feat_flag("Precision Feat")
	assert_bool(bool(hero.unit_properties.get(flag, false))).is_true()
	assert_bool(bool(host.unit_properties.get(flag, false))).is_false()
	host.is_activated = false
	hero.is_activated = false
	h = CoreActivation.capture(_main)
	var second: Dictionary = core.step_activation(h, host.unit_id, probe, false)
	core.release(h)
	assert_str(str(second.get("step"))).override_failure_message(str(second)).is_equal("need_roll")


func test_effect_hits_log_one_use_across_two_attacks(seat: String, test_parameters := [["computer"], ["player"], ["batch"]]) -> void:
	_seat("solo")
	var guard := _unit(2 if seat == "computer" else 1, "Guard", 12.0, {"game_system": "aof", "faction_folder": "saurians",
		"models": 12, "rules": ["Protection Feat"]})
	_main.seed_tray_rng(5)
	SoloHarness.fast(_main, true)
	SoloHarness.auto_saves(_main, true)
	SoloHarness.instant(_main, seat != "player")
	var hit := {"name": "Breath", "hits_dice": "", "hits": 4, "ap": 6}
	var done := {}
	var run := func() -> void:
		done["r"] = await CoreActivation.run_effect_hits(_main, guard, hit)
	run.call()
	# Answers every card until the attack is through; both attacks go through it, so a card nobody expects fails instead of waiting.
	var answer := func() -> int:
		var cards := 0
		var deadline := Time.get_ticks_msec() + 5000
		while not done.has("r") and Time.get_ticks_msec() < deadline:
			for card in _main.get_children():
				if card is PromptCard and not card.is_queued_for_deletion() and card.title.ends_with("Protection Feat"):
					cards += 1
					card.animate = false
					SoloHarness.instant(_main, true)
					card.resolve(true)
			await get_tree().process_frame
		return cards
	var asked: int = await answer.call()
	assert_bool(done.has("r")).is_true()
	assert_int(asked).is_equal(1 if seat == "player" else 0)
	assert_bool(bool(guard.unit_properties.get("ignore_feat_used_protection_feat", false))).is_true()
	done.clear()
	run.call()
	var asked_again: int = await answer.call()
	assert_bool(done.has("r")).is_true()
	assert_int(asked_again).is_zero()   # the feat is spent: no second card
	await _runner.simulate_frames(2)  # Let the dice log finish scrolling before the table closes.
	var lines: Array = _main.battle_log.entries()
	assert_int(lines.filter(func(line): return str(line.text).contains("uses Protection Feat")).size()).is_equal(1)
	assert_int(lines.filter(func(line): return str(line.text).contains("spends its once-per-game ignore roll")).size()).is_zero()


func test_effect_asks_the_owner_even_without_a_wound_allocation_choice() -> void:
	_seat("hotseat")
	var guard := _unit(1, "Guard", 12.0, {"game_system": "aof", "faction_folder": "saurians",
		"models": 3, "rules": ["Protection Feat"]})
	var core := DangerousHarness.core_node(_main)
	var h := CoreActivation.capture(_main)
	var hit := {"name": "Breath", "hits_dice": "", "hits": 1, "protection": "", "rules_epoch": 199}
	var ask: Dictionary = core.step_effect_hits(h, guard.unit_id, hit, [[1]], "")
	assert_str(ask.step).is_equal("need_choice")
	assert_str(ask.get("owner", "")).is_equal(guard.unit_id)
	assert_str(ask.get("id", "")).is_equal("feat:protection:effect:" + guard.unit_id)
	hit.protection = "keep"
	var kept: Dictionary = core.step_effect_hits(h, guard.unit_id, hit, [[1]], "")
	assert_str(kept.step).is_equal("done")
	assert_int(kept.get("wounds_landed", 0)).is_equal(1)
	if kept.has("handle"):
		core.release(kept.handle)
	core.release(h)


func test_feat_probes_cover_effect_hit_attacks_for_human_owners() -> void:
	for seat in ["solo", "hotseat", "online"]:
		_seat(seat)
		var a := _unit(1, "Guard", 0.0, {"rules": ["Protection Feat"]})
		var b := _unit(2, "Foe", 12.0, {"rules": ["Protection Feat"]})
		var ids := CoreActivation.pending_choices(_main, a, [{"t": "intent", "kind": AiDecision.Action.HOLD}])
		for atk in ["breath", "storm", "surprise", "self_destruct"]:
			assert_array(ids).contains(["feat:protection:%s:%s" % [atk, a.unit_id]])
			assert_bool(ids.has("feat:protection:%s:%s" % [atk, b.unit_id])).is_equal(seat != "solo")
		var answered := [{"t": "intent", "kind": AiDecision.Action.HOLD},
			{"t": "choice", "id": "feat:protection:breath:%s" % a.unit_id, "option": "keep"}]
		assert_array(CoreActivation.pending_choices(_main, a, answered)).not_contains(["feat:protection:breath:%s" % a.unit_id])
		assert_array(CoreActivation.pending_choices(_main, a, answered)).contains(["feat:protection:storm:%s" % a.unit_id])


func test_protection_reaches_the_neighbour_and_the_walker() -> void:
	for seat in ["solo", "hotseat", "online"]:
		_seat(seat)
		var guard := _unit(1, "Neighbour", 0.0, {"game_system": "gff"})
		var target := _unit(1, "Target", 1.0, {"game_system": "gff"})
		var gun := _unit(2, "Gunner", 12.0, {"game_system": "gff"})
		var actions := {
			"shoot": {"t": "intent", "shoot": target.unit_id},
			"melee": {"t": "intent", "charge": target.unit_id},
			"cast0": {"t": "cast", "seq": 0, "targets": [target.unit_id]},
			"dangerous": {"t": "intent"},
			"retaliate": {"t": "intent"},
			"deathstrike": {"t": "intent"},
			"crossing_attack": {"t": "intent"},
			"crossing_strike": {"t": "intent"},
			"retreating_strike": {"t": "intent"},
		}
		for attack in actions:
			var e: Dictionary = actions[attack]
			var id := "feat:protection:%s:%s" % [attack, guard.unit_id]
			assert_array(CoreActivation.feat_probes(_main, gun, [e])).contains([id])
			assert_array(CoreActivation.feat_probes(_main, gun, [e, {"t": "choice", "id": id, "option": "keep"}])).not_contains([id])


func test_dangerous_protection_asks_once_and_lands_the_spend(accept: bool, test_parameters := [[true], [false]]) -> void:
	_seat("hotseat")
	var guard := _unit(1, "Guard", 12.0, {"game_system": "aof", "faction_folder": "saurians",
		"models": 3, "rules": ["Protection Feat"]})
	SoloHarness.fast(_main, true)
	SoloHarness.auto_saves(_main, true)
	SoloHarness.instant(_main, false)
	# The human terrain die is physical. Only the save after answering uses the seeded tray.
	var tray = _main.dice_roller_control
	tray.roll_started.connect(func(): RollLog.lay.call_deferred(_main, [1]), CONNECT_ONE_SHOT)
	assert_bool(SkirmishTable.next_dice(_main, [5])).is_true()
	var done := {}
	var run := func() -> void:
		done["r"] = await CoreActivation.run_dangerous(_main, guard, 1)
	run.call()
	var asked := 0
	var deadline := Time.get_ticks_msec() + 5000
	while not done.has("r") and Time.get_ticks_msec() < deadline:
		for card in _main.get_children():
			if card is PromptCard and not card.is_queued_for_deletion() and card.title.ends_with("Protection Feat"):
				asked += 1
				card.animate = false
				SoloHarness.instant(_main, true)
				card.resolve(accept)
		await get_tree().process_frame
	assert_int(asked).is_equal(1)
	assert_int(done.get("r", {}).get("wounds_landed", -1)).is_equal(0 if accept else 1)
	assert_bool(bool(guard.unit_properties.get("ignore_feat_used_protection_feat", false))).is_equal(accept)
	await _runner.simulate_frames(2)
