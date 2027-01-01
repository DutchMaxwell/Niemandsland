extends GdUnitTestSuite
## One-core P3 step 19: the table skeleton `CoreActivation` and its three predicates (lifecycle, core, move-path).
## Step 20: the driver loop `CoreActivation.drive` on the batch tray.
## Real: the main scene, its network manager class (transport swapped out, the e2e_mp_auto_verbs_test pattern),
## the NmlCore extension. Constructed: bare units from E2EBoot.make_unit with an OPRUnit profile of one weapon.

const DropLanding := preload("res://test/support/drop_landing.gd")
const SlicePin := preload("res://test/one_core/slice_pin.gd")
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Node
var _net: Node


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_main.solo_ai_slots = {}


func after_test() -> void:
	SlicePin.release()
	CoreActivation.reset_all(_main)   # the session store is static: no case leaks an open activation into the next
	_end_session()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _end_session() -> void:
	if _main != null:
		_main.network_manager = _real_net
	if _net != null:
		_net.free()
		_net = null


## A REAL NetworkManager with only the transport swapped out (pattern: e2e_mp_auto_verbs_test).
func _fake_session(my_slot: int) -> void:
	var src := GDScript.new()
	src.source_code = "extends \"res://scripts/network_manager.gd\"\n" \
		+ "func is_multiplayer_active() -> bool:\n\treturn true\n" \
		+ "func get_my_player_slot() -> int:\n\treturn %d\n" % my_slot
	assert_int(src.reload()).is_equal(OK)
	_net = src.new()
	_net.is_host = true
	_net.army_manager = _main.opr_army_manager
	_main.network_manager = _net


func _unit(pid: int, uname: String, unit_rules: Array = [], weapon_rules: Array = []) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, uname, [Vector3(0.3 * pid, 0.0, 0.0)])
	u.unit_properties["special_rules"] = unit_rules
	var src := OPRApiClient.OPRUnit.new()
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Rifle"
	w.range_value = 24
	w.special_rules.assign(weapon_rules)
	src.weapons.append(w)
	u.source_data = src
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func test_a_human_unit_at_an_ai_table_uses_the_activation_lifecycle() -> void:
	var gu := _unit(1, "Rifles")
	_main.solo_ai_slots = {2: true}
	assert_bool(CoreActivation.is_lifecycle_unit(_main, gu)).is_true()


func test_a_bare_unit_with_one_plain_weapon_is_plain() -> void:
	assert_bool(CoreActivation.is_plain(_unit(1, "Rifles"))).is_true()


func test_a_special_rule_makes_a_unit_not_plain() -> void:
	SlicePin.narrow()   # C-19: the case is about a unit the narrow slice refuses
	assert_bool(CoreActivation.is_plain(_unit(1, "Rifles", ["Furious"]))).is_false()


func test_a_weapon_rule_makes_a_unit_not_plain() -> void:
	SlicePin.narrow()   # C-19: the case is about a unit the narrow slice refuses
	assert_bool(CoreActivation.is_plain(_unit(1, "Rifles", [], ["Blast(3)"]))).is_false()


func test_an_attached_hero_makes_a_unit_not_plain() -> void:
	SlicePin.narrow()   # C-19: the case is about a unit the narrow slice refuses
	var host := _unit(1, "Rifles")
	var hero := _unit(1, "Captain")
	hero.unit_properties["attached_to"] = host
	assert_bool(CoreActivation.is_plain(hero)).override_failure_message("the joined hero").is_false()
	host.unit_properties["attached_heroes"] = [hero]
	assert_bool(CoreActivation.is_plain(host)).override_failure_message("the host with a hero").is_false()


func test_applies_is_true_on_a_hotseat_automatic_table() -> void:
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	assert_bool(CoreActivation.applies(_main)).is_true()


func test_applies_is_true_with_an_ai_seat() -> void:
	_main.solo_ai_slots = {2: true}
	assert_bool(CoreActivation.applies(_main)).is_true()


func test_applies_is_true_in_an_agreed_automatic_room() -> void:
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_fake_session(1)
	var applies := CoreActivation.applies(_main)
	_end_session()
	assert_bool(applies).is_true()


func test_applies_is_false_in_a_manual_room() -> void:
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	_fake_session(1)
	var applies := CoreActivation.applies(_main)
	_end_session()
	assert_bool(applies).is_false()


## H-30 (DS-109): the human door reads the deny slice, so a unit with a rule the slice takes (Furious) is a core unit;
## a unit with a state the slice denies (a test rule) is lifecycle but stays off the core and the move path.
## RED (the human door reads the allow file): the Furious unit is no core unit.
func test_a_human_unit_with_a_rule_the_deny_slice_takes_is_a_core_unit_and_a_denied_one_is_not() -> void:
	_main.solo_ai_slots = {2: true}
	var taken := _unit(1, "Rifles", ["Furious"])
	assert_bool(CoreActivation.is_core_unit(_main, taken)).override_failure_message("a Furious human unit is a core unit").is_true()
	assert_bool(CoreActivation.on_move_path(_main, taken)).override_failure_message("move path").is_true()
	var denied := _unit(1, "Guards")
	SlicePin.deny(denied)
	assert_bool(CoreActivation.is_lifecycle_unit(_main, denied)).override_failure_message("lifecycle").is_true()
	assert_bool(CoreActivation.is_core_unit(_main, denied)).override_failure_message("a denied rule keeps the unit on the table").is_false()
	assert_bool(CoreActivation.on_move_path(_main, denied)).override_failure_message("move path").is_false()


func test_a_plain_human_unit_is_lifecycle_core_and_move_path() -> void:
	_main.solo_ai_slots = {2: true}
	var u := _unit(1, "Rifles")
	assert_bool(CoreActivation.is_lifecycle_unit(_main, u)).is_true()
	assert_bool(CoreActivation.is_core_unit(_main, u)).is_true()
	assert_bool(CoreActivation.on_move_path(_main, u)).is_true()


func test_an_ai_unit_is_none_of_the_three() -> void:
	_main.solo_ai_slots = {2: true}
	var u := _unit(2, "Drones")
	assert_bool(CoreActivation.is_lifecycle_unit(_main, u)).is_false()
	assert_bool(CoreActivation.is_core_unit(_main, u)).is_false()
	assert_bool(CoreActivation.on_move_path(_main, u)).is_false()


func test_a_unit_another_slot_owns_is_none_of_the_three() -> void:
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_fake_session(1)
	var u := _unit(2, "Raiders")
	var got := [CoreActivation.is_lifecycle_unit(_main, u), CoreActivation.is_core_unit(_main, u),
		CoreActivation.on_move_path(_main, u)]
	_end_session()
	assert_array(got).is_equal([false, false, false])


func test_no_unit_is_lifecycle_before_the_game_is_playing() -> void:
	_main.solo_ai_slots = {2: true}
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	assert_bool(CoreActivation.is_lifecycle_unit(_main, _unit(1, "Rifles"))).is_false()


func test_capture_returns_a_live_core_handle_and_zero_without_a_controller() -> void:
	_main.solo_ai_slots = {2: true}
	_unit(1, "Rifles")
	_unit(2, "Drones")
	_main.solo_controller = null
	assert_int(CoreActivation.capture(_main)).override_failure_message("no controller").is_equal(0)
	SoloHarness.start(_main, [2])
	assert_int(CoreActivation.capture(_main)).override_failure_message("with a controller").is_not_equal(0)


## Step 20 fixture: 10 AI riflemen (Rifle 24", A1) vs 5 human models 12" away; batch tray, so no save prompt.
func _volley_units() -> Array:
	SoloHarness.start(_main, [2])
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)   # step 42 (O21): the human's saves roll without the card, so no case waits for a click
	var side := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
		"faction_folder": "robot_legions", "rules": []}
	var att := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Att", "models": 10, "x_in": 0.0}),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 10, "rules": []})
	var foe := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Def", "models": 5, "x_in": 12.0}), {})
	return [att, foe]


func test_drive_runs_a_plain_hold_and_shoot_activation_to_done() -> void:
	var units := _volley_units()
	var foe: GameUnit = units[1]
	_main.seed_tray_rng(7)
	var rng_before: int = _main._tray_rng.state
	var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": foe.unit_id}]
	var r: Dictionary = await CoreActivation.drive(_main, CoreActivation.capture(_main), units[0], t, true)
	assert_str(str(r["step"])).override_failure_message("the core's answer: %s" % r).is_equal("done")
	assert_int(int(r["steps"])).is_greater_equal(2)
	assert_int(_main._tray_rng.state).override_failure_message("the tray threw no die").is_not_equal(rng_before)


## Step 19b: the first capture sends the game header (once per game, shared with the AI's search), so the core reads
## the game's rules epoch. Probe rule (step_activation_binding_test's): Speed Feat (epoch 7) gives its bearer an 8"
## Advance in the last round; at epoch 0 (no header) the core reads the printed 6".
func test_capture_sends_the_game_header_so_the_core_reads_the_game_epoch() -> void:
	SoloHarness.start(_main, [2])
	var sc: SoloController = _main.solo_controller
	sc.game_rounds = 4
	_main.opr_army_manager.current_round = 4
	var u := ParityTable._make_unit(_main, {"player": 2, "name": "Boyz", "models": 3, "x_in": 0.0, "z_step_in": 1.2,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "gf", "faction_folder": "orc_marauders",
		"rules": ["Speed Feat"]}, {})   # the AI's seat: its endgame push (a human seat has none, EPOCH_130_SPEED_FEAT_FAMILY)
	assert_bool(sc._core_header_done).is_false()
	var h := CoreActivation.capture(_main)
	assert_bool(sc._core_header_done).override_failure_message("no game header sent").is_true()
	var a: Dictionary = sc._core_node_ready().move_allowance(h, u.unit_id)
	assert_float(float(a.get("advance", 0.0))).override_failure_message("Speed Feat at the game epoch: %s" % a) \
		.is_equal(8.0)


## Step 21: the fixture's units off the table again (the next seed rebuilds them).
func _clear(units: Array) -> void:
	for u in units:
		_main.opr_army_manager.game_units.erase((u as GameUnit).unit_id)
		for m in (u as GameUnit).models:
			if (m as ModelInstance).node != null and is_instance_valid((m as ModelInstance).node):
				(m as ModelInstance).node.free()


## Step 21 (O4 b): the per-step landings leave the table where the core is - which models died (survivor positions
## in capture order), Shaken - and the dead are gone before the morale die is thrown.
func test_drive_lands_each_step_as_the_core_resolved_it() -> void:
	var bad: Array = []
	var morale_throws := 0
	for s in 50:
		var units := _volley_units()
		var foe: GameUnit = units[1]
		_main.seed_tray_rng(s)
		var throws: Array = []   # [kind, the target's alive count] at each throw
		var on_throw := func(kind: String, _index: int) -> void: throws.append([kind, foe.get_alive_count()])
		var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": foe.unit_id}]
		var r: Dictionary = await CoreActivation.drive(_main, CoreActivation.capture(_main), units[0], t, true, on_throw, true)
		var cu: Dictionary = _main.solo_controller._core_node_ready().plain_of(int(r["handle"]))["units"][foe.unit_id]
		_main.solo_controller._core_node_ready().release(int(r["handle"]))
		var table: Array = foe.get_alive_models().map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
		var core: Array = (cu["positions"] as Array).map(func(p: Array) -> Vector3: return Vector3(p[0], p[1], p[2]))
		if table != core or foe.is_shaken != bool(cu["shaken"]):
			bad.append("seed %d: table %s shaken %s | core %s shaken %s" % [s, table, foe.is_shaken, core, cu["shaken"]])
		var saved := false
		for th in throws:   # every throw after the save throw (the morale test) sees the final survivors
			if saved and int(th[1]) != foe.get_alive_count():
				bad.append("seed %d: %d alive at the morale throw, %d after" % [s, th[1], foe.get_alive_count()])
			morale_throws += 1 if saved else 0
			saved = saved or str(th[0]) == "defense"
		_clear(units)
	assert_int(morale_throws).override_failure_message("no seed threw a morale die").is_greater(0)
	assert_array(bad).override_failure_message("\n".join(bad.slice(0, 10))).is_empty()


## Step 21: a wound that does not kill shows on the existing red wound marker at once.
func test_a_landed_wound_shows_on_the_wound_marker() -> void:
	var foe := ParityTable._make_unit(_main, {"player": 1, "name": "Ogres", "models": 3, "x_in": 12.0, "z_step_in": 1.2,
		"quality": 4, "defense": 4, "tough": 3, "game_system": "gf", "faction_folder": "robot_legions", "rules": []}, {})
	var m: ModelInstance = foe.models[1]
	var landing := [{"unit": foe.unit_id, "models": [{"at": m.node.global_position, "slot": 1, "wounds_left": 1, "dead": false}]}]
	await CoreActivation.land_step(_main, foe, landing, CoreActivation._start_models(_main), {})
	assert_int(m.wounds_current).is_equal(1)
	assert_object(m.node.get_node_or_null("WoundMarker")).override_failure_message("no wound marker").is_not_null()


## H-5a (Plan H): a landing with MORE wounds left than the model holds is the core's heal (Mend, `tray_mend`): it lands with the
## table's own writer, the marker follows, and a repeat of the list heals nothing twice. RED without the heal branch: the model
## stays at 1 wound.
func test_a_landed_heal_restores_the_wounds_once() -> void:
	var friend := ParityTable._make_unit(_main, {"player": 2, "name": "Mended", "models": 3, "x_in": 12.0, "z_step_in": 1.2,
		"quality": 4, "defense": 4, "tough": 3, "game_system": "gf", "faction_folder": "robot_legions", "rules": []}, {})
	var m: ModelInstance = friend.models[2]
	m.wounds_current = 1
	var start := CoreActivation._start_models(_main)
	var landing := [{"unit": friend.unit_id, "models": [{"at": m.node.global_position, "slot": 2, "wounds_left": 3, "dead": false}]}]
	var done := {}
	await CoreActivation.land_step(_main, friend, landing, start, done)
	assert_int(m.wounds_current).override_failure_message("the heal did not land").is_equal(3)
	m.wounds_current = 2
	await CoreActivation.land_step(_main, friend, landing, start, done)
	assert_int(m.wounds_current).override_failure_message("the repeat healed again").is_equal(2)


## P4.0-1: a landed model carries the core's slot, and the position still decides which model it is (the old rule: no
## player-visible change). A landing whose slot and position disagree wounds the model at the position and reports the
## disagreement. RED when the slot decides: model 2 takes the wound, model 0 none.
func test_a_landing_whose_slot_and_position_disagree_lands_by_position_and_reports_it() -> void:
	var foe := ParityTable._make_unit(_main, {"player": 1, "name": "Slots", "models": 3, "x_in": 12.0, "z_step_in": 1.2,
		"quality": 4, "defense": 4, "tough": 3, "game_system": "gf", "faction_folder": "robot_legions", "rules": []}, {})
	var start := CoreActivation._start_models(_main)
	var at: Vector3 = (foe.models[0] as ModelInstance).node.global_position
	var landing := [{"unit": foe.unit_id, "models": [{"at": at, "slot": 2, "wounds_left": 1, "dead": false}]}]
	await assert_error(func() -> void: await CoreActivation.land_step(_main, foe, landing, start, {})) \
		.is_push_error("CoreActivation.land_step: slot 2 of %s is not the model at %s" % [foe.unit_id, at])
	assert_int((foe.models[0] as ModelInstance).wounds_current).override_failure_message("the position's model").is_equal(1)
	assert_int((foe.models[2] as ModelInstance).wounds_current).override_failure_message("the slot's model").is_equal(3)


## P4.0-1, the corner where the slot list shifts: the table lost model 0 AFTER the core captured the board (a manual
## removal), so its start list is [model 1, model 2] while the core still numbers 0, 1, 2. The core's landing on its
## model 1 says slot 1 - the table's list puts model 2 there. The model at the position (model 1) is wounded, as
## before this step; the disagreement is reported. RED when the slot decides: model 2 takes the wound.
func test_a_model_removed_after_the_capture_still_lands_on_the_right_model_and_the_shift_is_reported() -> void:
	var foe := ParityTable._make_unit(_main, {"player": 1, "name": "Shifted", "models": 3, "x_in": 12.0, "z_step_in": 1.2,
		"quality": 4, "defense": 4, "tough": 3, "game_system": "gf", "faction_folder": "robot_legions", "rules": []}, {})
	(foe.models[0] as ModelInstance).is_alive = false   # removed after the capture
	var start := CoreActivation._start_models(_main)
	var at: Vector3 = (foe.models[1] as ModelInstance).node.global_position
	var landing := [{"unit": foe.unit_id, "models": [{"at": at, "slot": 1, "wounds_left": 1, "dead": false}]}]
	await assert_error(func() -> void: await CoreActivation.land_step(_main, foe, landing, start, {})) \
		.is_push_error("CoreActivation.land_step: slot 1 of %s is not the model at %s" % [foe.unit_id, at])
	assert_int((foe.models[1] as ModelInstance).wounds_current).override_failure_message("the model at the position").is_equal(1)
	assert_int((foe.models[2] as ModelInstance).wounds_current).override_failure_message("the model the slot names").is_equal(3)


## P4.0-1: a slot and a position that agree say nothing; a position no start model stands at is reported and lands nothing.
func test_an_agreeing_slot_is_silent_and_an_unknown_position_lands_nothing() -> void:
	var foe := ParityTable._make_unit(_main, {"player": 1, "name": "Quiet", "models": 3, "x_in": 12.0, "z_step_in": 1.2,
		"quality": 4, "defense": 4, "tough": 3, "game_system": "gf", "faction_folder": "robot_legions", "rules": []}, {})
	var start := CoreActivation._start_models(_main)
	var at: Vector3 = (foe.models[1] as ModelInstance).node.global_position
	var good := [{"unit": foe.unit_id, "models": [{"at": at, "slot": 1, "wounds_left": 2, "dead": false}]}]
	await assert_error(func() -> void: await CoreActivation.land_step(_main, foe, good, start, {})).is_success()
	assert_int((foe.models[1] as ModelInstance).wounds_current).is_equal(2)
	var far := at + Vector3(5.0, 0.0, 0.0)
	var bad := [{"unit": foe.unit_id, "models": [{"at": far, "slot": 1, "wounds_left": 1, "dead": false}]}]
	await assert_error(func() -> void: await CoreActivation.land_step(_main, foe, bad, start, {})) \
		.is_push_error("CoreActivation.land_step: no model of %s at %s" % [foe.unit_id, far])
	assert_int((foe.models[1] as ModelInstance).wounds_current).is_equal(2)


## P4.0-2 (the hazard lane V proved at function level): two landings on ONE model in one list, and the next need_roll's
## repeat of that list. The table remembers a landing by (event index, unit, slot), so the second landing lands, a repeat
## lands nothing twice, and a third landing at the end lands alone. RED on `done[model]`: the second landing is skipped
## and the model keeps 2 wounds where the core says 1 (a killing landing after a wounding one is skipped the same way).
func test_two_landings_on_one_model_both_land_and_a_repeat_lands_nothing_twice() -> void:
	var foe := ParityTable._make_unit(_main, {"player": 1, "name": "Twice", "models": 3, "x_in": 12.0, "z_step_in": 1.2,
		"quality": 4, "defense": 4, "tough": 3, "game_system": "gf", "faction_folder": "robot_legions", "rules": []}, {})
	var other := ParityTable._make_unit(_main, {"player": 1, "name": "Other", "models": 3, "x_in": 20.0, "z_step_in": 1.2,
		"quality": 4, "defense": 4, "tough": 3, "game_system": "gf", "faction_folder": "robot_legions", "rules": []}, {})
	var start := CoreActivation._start_models(_main)
	var m: ModelInstance = foe.models[1]
	var land := func(u: GameUnit, left: int, dead: bool) -> Dictionary:
		return {"unit": u.unit_id, "models": [{"at": (u.models[1] as ModelInstance).node.global_position, "slot": 1,
			"wounds_left": left, "dead": dead}]}
	var list: Array = [land.call(foe, 2, false), land.call(foe, 1, false), land.call(other, 2, false)]
	var done := {}
	await CoreActivation.land_step(_main, foe, list, start, done)
	assert_int(m.wounds_current).override_failure_message("both landings on the model").is_equal(1)
	assert_int((other.models[1] as ModelInstance).wounds_current).override_failure_message("same slot, other unit").is_equal(2)
	m.wounds_current = 3   # the next need_roll repeats the list: a landing landed again would show
	await CoreActivation.land_step(_main, foe, list, start, done)
	assert_int(m.wounds_current).override_failure_message("the repeat landed again").is_equal(3)
	list.append(land.call(foe, 0, true))
	await CoreActivation.land_step(_main, foe, list, start, done)
	assert_bool(m.is_alive).override_failure_message("the landing after the repeat").is_false()


## P4.0-2: `land_delta` still knows which models the steps landed. A unit that moved AND lost a model is accepted when
## a landing killed it, and refused (reported, `done["unknown"]`) when none did. RED when `land_delta` still asks
## `done.has(model)` of a `done` that is keyed by landing: it never finds the model and refuses the accepted case.
func test_land_delta_knows_the_models_the_landings_landed() -> void:
	var foe := ParityTable._make_unit(_main, {"player": 1, "name": "Moved", "models": 3, "x_in": 12.0, "z_step_in": 1.2,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "gf", "faction_folder": "robot_legions", "rules": []}, {})
	var start := CoreActivation._start_models(_main)
	var landing := [{"unit": foe.unit_id, "models": [{"at": (foe.models[0] as ModelInstance).node.global_position,
		"slot": 0, "wounds_left": 0, "dead": true}]}]
	var done := {}
	await CoreActivation.land_step(_main, foe, landing, start, done)
	var delta := [{"unit": foe.unit_id, "unknown": true, "alive": 2, "shaken": false, "moved": true, "removed": []}]
	await assert_error(func() -> void: CoreActivation.land_delta(_main, delta, start, done)).is_success()
	assert_bool(done.has("unknown")).override_failure_message("a landed loss was refused").is_false()
	var bare := {}
	await assert_error(func() -> void: CoreActivation.land_delta(_main, delta, start, bare)) \
		.is_push_error("CoreActivation.land_delta: %s moved and lost models the steps did not land" % foe.get_name())
	assert_bool(bare.has("unknown")).override_failure_message("an unlanded loss was accepted").is_true()


## P4.0-4d: the delta's ledger (fatigue, spell tokens) lands on the table exactly as the old path's own write does, and
## a split is reported. RED when `land_delta` ignores the two keys: the flag stays false, the tokens 3, no error.
func test_land_delta_lands_the_ledger_and_reports_a_split() -> void:
	var u := _unit(1, "Rifles")
	u.set_caster_points(3)
	var row := {"unit": u.unit_id, "unknown": false, "alive": 1, "shaken": false, "moved": false, "removed": []}
	await assert_error(func() -> void: CoreActivation.land_delta(_main, [row.merged({"fatigued": true, "casts": 3})], [], {})) \
		.is_push_error("CoreActivation.land_delta: %s fatigue differs (table false, core true)" % u.get_name())
	assert_bool(u.is_fatigued).override_failure_message("the fatigue landed").is_true()
	await assert_error(func() -> void: CoreActivation.land_delta(_main, [row.merged({"fatigued": true, "casts": 1})], [], {})) \
		.is_push_error("CoreActivation.land_delta: %s casts differ (table 3, core 1)" % u.get_name())
	assert_int(u.casts_current).override_failure_message("the tokens landed").is_equal(1)


## P4.0-4d: a core-resolved volley carries the ledger of the unit it moved (the row exists as before); RED when the
## binding drops `fatigued`/`casts` from the delta, and the landing leaves the table's own values alone.
## P4.0-4h: the same driven rows carry the two producer keys in between — the stamp the placed move set
## (`moved_round`, -1 -> 1) and the marker pool the volley spent on its target (`tag_markers`, 2 -> 1) — and the
## landing writes both to the table. RED when `delta_array` renames either key: the rows have no "stamps"/"pools"
## entry and the table keeps -1/2.
func test_a_core_volley_delta_carries_the_ledger() -> void:
	var units := _volley_units()
	var att: GameUnit = units[0]
	var foe: GameUnit = units[1]
	att.is_fatigued = true
	att.set_caster_points(2)
	foe.unit_properties["tag_markers"] = 2
	_main.seed_tray_rng(7)
	var at: Array = att.get_alive_models() \
		.map(func(m: ModelInstance) -> Vector3: return m.node.global_position + Vector3(2.0 * 0.0254, 0.0, 0.0))
	var t: Array = [{"t": "begin"}, {"t": "placed", "positions": at},
		{"t": "intent", "kind": AiDecision.Action.ADVANCE, "shoot": units[1].unit_id}]
	var r: Dictionary = await CoreActivation.drive(_main, CoreActivation.capture(_main), att, t, true)
	assert_str(str(r["step"])).is_equal("done")
	var row := {}
	var foe_row := {}
	for e in r.get("delta", []):
		row = e if str(e["unit"]) == att.unit_id else row
		foe_row = e if str(e["unit"]) == foe.unit_id else foe_row
	assert_bool(row.get("fatigued", false)).override_failure_message("the delta row: %s" % [r.get("delta", [])]).is_true()
	assert_int(int(row.get("casts", -1))).is_equal(2)
	assert_bool(att.is_fatigued).override_failure_message("the table's own fatigue survived the landing").is_true()
	assert_int(att.casts_current).override_failure_message("the table's own tokens survived the landing").is_equal(2)
	var stamps: Dictionary = row.get("stamps", {})
	var pools: Dictionary = foe_row.get("pools", {})
	assert_int(int(stamps.get("moved_round", -99))) \
		.override_failure_message("the stamp the move set: %s" % [r.get("delta", [])]).is_equal(1)
	assert_int(int(pools.get("tag_markers", -99))) \
		.override_failure_message("the pool the volley spent: %s" % [r.get("delta", [])]).is_equal(1)
	assert_int(int(att.unit_properties.get("moved_round", -99))).is_equal(1)
	assert_int(int(foe.unit_properties.get("tag_markers", -99))).is_equal(1)


## A human cast pays its spell tokens on the table AFTER the activation's capture (the Start comes first), so the core
## never sees that spend and its row still carries the captured count. The landing must keep the table's spent count:
## the rule spends the tokens to TRY the cast, whatever the roll. RED when the core's untouched count lands: the caster
## gets its 3 tokens back (the live game showed "casts differ (table 0, core 3)" at the End of a cast that failed).
func test_tokens_spent_on_the_table_after_the_capture_stay_spent() -> void:
	var units := _volley_units()
	var att: GameUnit = units[0]
	att.set_caster_points(3)
	_main.seed_tray_rng(7)
	var h: int = CoreActivation.capture(_main)
	att.set_caster_points(0)   # the human cast's spend, as `_run_human_cast` pays it inside the open activation
	var at: Array = att.get_alive_models() \
		.map(func(m: ModelInstance) -> Vector3: return m.node.global_position + Vector3(2.0 * 0.0254, 0.0, 0.0))
	var t: Array = [{"t": "begin"}, {"t": "placed", "positions": at},
		{"t": "intent", "kind": AiDecision.Action.ADVANCE, "shoot": ""}]
	var r: Dictionary = await CoreActivation.drive(_main, h, att, t, true)
	assert_str(str(r["step"])).is_equal("done")
	assert_int(att.casts_current).override_failure_message("the spent tokens came back at the landing").is_equal(0)


## P4.0-4e: the delta's round stamps land under the table's own property names (`spot_round` is the table's
## `spotted_round`, `growth_strike_round` its `regenerative_strength_round`), and a split is reported. The Spotter's stamp
## has the core as its only writer (the radial records a pick): it lands without a report. RED when the landing is dropped or
## an unmapped name is written.
func test_land_delta_lands_the_round_stamps_under_the_tables_names() -> void:
	var u := _unit(1, "Rifles")
	u.unit_properties["moved_round"] = 2
	var row := {"unit": u.unit_id, "unknown": false, "alive": 1, "shaken": false, "moved": true, "removed": [],
		"fatigued": false, "casts": 0, "stamps": {"spot_round": 4, "growth_strike_round": 4, "moved_round": 2}}
	await assert_error(func() -> void: CoreActivation.land_delta(_main, [row], [], {})).is_push_error(
		"CoreActivation.land_delta: %s.regenerative_strength_round differs (table -1, core 4)" % u.get_name())
	assert_int(int(u.unit_properties.get("regenerative_strength_round", -1))).override_failure_message("the mapped name").is_equal(4)
	assert_int(int(u.unit_properties.get("spotted_round", -1))).override_failure_message("the mapped name").is_equal(4)
	assert_int(int(u.unit_properties.get("moved_round", -1))).override_failure_message("the 1:1 name").is_equal(2)
	assert_bool(u.unit_properties.has("spot_round") or u.unit_properties.has("growth_strike_round")) \
		.override_failure_message("no unmapped key").is_false()


## P4.0-4f: the delta's marker pools land on the table under their own property names. Every pool only the core writes
## lands without a split error (Spotter, Tag, Piercing Tag, and Vengeance: `CORE_POOLS`); any other pool still reports
## a split before landing.
## RED when the landing is dropped: the pool stays 0.
func test_land_delta_lands_the_marker_pools() -> void:
	var u := _unit(1, "Rifles")
	var row := {"unit": u.unit_id, "unknown": false, "alive": 1, "shaken": false, "moved": false, "removed": [],
		"fatigued": false, "casts": 0, "stamps": {}, "pools": {"tag_markers": 2, "spot_markers": 0, "piercing_tag_markers": 1, "vengeance_markers": 3}}
	await assert_error(func() -> void: CoreActivation.land_delta(_main, [row], [], {})).is_success()
	assert_int(int(u.unit_properties.get("piercing_tag_markers", 0))).override_failure_message("the Piercing pool landed").is_equal(1)
	assert_int(int(u.unit_properties.get("tag_markers", 0))).override_failure_message("the pool landed").is_equal(2)
	assert_int(int(u.unit_properties.get("vengeance_markers", 0))).override_failure_message("the Vengeance pool landed").is_equal(3)
	assert_bool(u.unit_properties.has("spot_markers")).override_failure_message("an equal pool wrote nothing").is_false()
	var shared := row.merged({"pools": {"shared_pool": 2}}, true)
	await assert_error(func() -> void: CoreActivation.land_delta(_main, [shared], [], {})).is_push_error(
		"CoreActivation.land_delta: %s.shared_pool differs (table 0, core 2)" % u.get_name())
	assert_int(int(u.unit_properties.get("shared_pool", 0))).override_failure_message("the shared pool landed").is_equal(2)


## P4.0-4g: a core-resolved Versatile activation lands the pick on the table exactly as the old path holds it —
## the `versatile_pick` Dictionary `{"hit_mod", "ap"}` the table's own latch writer stores — so the old path's
## reader returns the core's pick and the round stamp gates it. RED when the delta drops `versatile_pick_mode`:
## the core picks, the table never gets the key, the reader returns {}.
func test_a_core_versatile_activation_lands_the_pick_the_old_path_reads() -> void:
	var units := _volley_units()
	var att: GameUnit = units[0]
	att.unit_properties["special_rules"].append("Versatile Attack")
	_main.seed_tray_rng(7)
	var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": units[1].unit_id}]
	var r: Dictionary = await CoreActivation.drive(_main, CoreActivation.capture(_main), att, t, true)
	assert_str(str(r["step"])).is_equal("done")
	var row := {}
	for e in r.get("delta", []):
		row = e if str(e["unit"]) == att.unit_id else row
	var mode := int(row.get("versatile_pick_mode", 0))
	assert_int(mode).override_failure_message("the core picked a mode: %s" % [r.get("delta", [])]).is_greater(0)
	var want := {"hit_mod": 1, "ap": 0} if mode == 1 else {"hit_mod": 0, "ap": 1}
	assert_dict(att.unit_properties.get("versatile_pick", {})).override_failure_message("the table's key/shape").is_equal(want)
	assert_dict(_main._solo_versatile_latch_read(att)).override_failure_message("the old path's reader").is_equal(want)
	assert_int(int(att.unit_properties.get("versatile_pick_round", -1))).is_equal(1)


## Step 42 (O21): the AI's volley at this table's human unit shows the table's "Incoming fire!" card before the save dice
## (the text names the shooter, the target, the hits and the weapon); answering it lets the volley finish. RED without the
## card in the driver: the volley runs through, no card.
func test_a_local_defender_sees_the_incoming_fire_card_before_its_saves(timeout := 60000) -> void:
	var units := _volley_units()
	SoloHarness.auto_saves(_main, false)
	_main.seed_tray_rng(7)
	var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": units[1].unit_id}]
	var out := {}
	var run := func() -> void: out["r"] = await CoreActivation.drive(_main, CoreActivation.capture(_main), units[0], t, true)
	run.call()
	var card: PromptCard = null
	for _i in 300:
		for c in _main.get_children():
			card = c if c is PromptCard else card
		if card != null or out.has("r"):
			break
		await get_tree().process_frame
	assert_object(card).override_failure_message("no save card; the volley ran through: %s" % [out]).is_not_null()
	if card == null:
		return
	var thrown := t.filter(func(e: Dictionary) -> bool: return str(e["t"]) == "faces").size()
	var texts: Array = card.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text)
	assert_str(card.title).is_equal("Incoming fire!")
	assert_int(thrown).override_failure_message("throws before the card (the hit dice only)").is_equal(1)
	assert_bool(texts.any(func(x: String) -> bool: return x.begins_with("Att hits Def ") \
		and x.ends_with(" with Rifle.\nRoll your defense saves (save on 4+)."))) \
		.override_failure_message("card text: %s" % [texts]).is_true()
	card.resolve(true)
	for _i in 300:
		if out.has("r"):
			break
		await get_tree().process_frame
	assert_str(str(out.get("r", {}).get("step", "still waiting"))).is_equal("done")


## Step 27: a landing whose loss line the core said (a volley's) removes its dead with no second line from the table's
## removal funnel; a landing the core said nothing about (a Dangerous test's) keeps the funnel's line.
func test_the_funnel_says_only_the_losses_the_core_did_not_say() -> void:
	var said := {}
	for core_said in [true, false]:
		var foe := ParityTable._make_unit(_main, {"player": 1, "name": "Foe%s" % core_said, "models": 3, "x_in": 12.0,
			"z_step_in": 1.2, "quality": 4, "defense": 4, "tough": 1, "game_system": "gf",
			"faction_folder": "robot_legions", "rules": []}, {})
		var lines: Array = []
		var on_entry := func(e: Dictionary) -> void: lines.append(str(e["text"]))
		_main.battle_log.entry_added.connect(on_entry)
		var m: ModelInstance = foe.models[0]
		var landing := [{"unit": foe.unit_id, "loss_line": core_said,
			"models": [{"at": m.node.global_position, "slot": 0, "wounds_left": 0, "dead": true}]}]
		await CoreActivation.land_step(_main, foe, landing, CoreActivation._start_models(_main), {})
		_main.battle_log.entry_added.disconnect(on_entry)
		assert_bool(m.is_alive).override_failure_message("the landing did not kill the model").is_false()
		said[core_said] = lines
	assert_array(said[true]).override_failure_message("the core said it: %s" % [said[true]]).is_empty()
	assert_array(said[false]).contains_exactly(["Foefalse loses a model (2/3)"])


## Step 28 fixture: a human unit of two models on an AI-seat table; each node carries its network id and its
## ModelInstance, as spawned models do (the move ledger keys its models by the id, the trail radius reads the model).
func _human(uname: String, rules: Array = [], count := 2) -> GameUnit:
	SoloHarness.start(_main, [2])
	var u := ParityTable._make_unit(_main, {"player": 1, "name": uname, "models": count, "x_in": 0.0, "z_step_in": 1.2,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "gf", "faction_folder": "robot_legions", "rules": rules},
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": count, "rules": []})
	for i in u.models.size():
		(u.models[i] as ModelInstance).node.set_meta("network_id", 901 + i)
		(u.models[i] as ModelInstance).node.set_meta("model_instance", u.models[i])
	return u


func _xz(p: Vector3) -> Vector2:
	return Vector2(p.x, p.z)


## Screen point whose y=0 table-plane ray hit is (wx, wz) (e2e_retrace_hand_band_test's helper).
func _screen(wx: float, wz: float) -> Vector2:
	return _main.get_viewport().get_camera_3d().unproject_position(Vector3(wx, 0.0, wz))


## Step 28: a plain unit's open activation drags on the core's bands, and for a plain unit they are the table's.
func test_an_open_plain_unit_drags_on_the_core_bands() -> void:
	var u := _human("Rifles")
	var node: Node3D = (u.models[0] as ModelInstance).node
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	assert_dict(CoreActivation.bands(_main, u)).override_failure_message("no core bands").is_not_empty()
	var got: Dictionary = _main.object_manager._human_bands(node)
	var table: Dictionary = _main.object_manager.movement_range_controller.bands_for_model(node)
	for k in ["advance", "rush", "charge"]:
		assert_float(float(got.get(k, -1))).override_failure_message("%s: %s" % [k, got]) \
			.is_equal({"advance": 6.0, "rush": 12.0, "charge": 12.0}[k])
		assert_float(float(got[k])).override_failure_message("%s vs the table: %s" % [k, table]).is_equal(float(table[k]))


## Step 28: the start snapshot is where the move ledger puts the activation's start after the first drop (XZ); a second
## open keeps the first snapshot.
func test_the_snapshot_is_the_ledger_start_and_a_second_open_keeps_it() -> void:
	var u := _human("Rifles")
	var a: Node3D = (u.models[0] as ModelInstance).node
	var b: Node3D = (u.models[1] as ModelInstance).node
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	var om: Node3D = _main.object_manager
	om._selected_objects.append_array([a, b])
	om._start_dragging(_screen(a.global_position.x, a.global_position.z))
	om._update_drag(_screen(a.global_position.x + 2.0 * 0.0254, a.global_position.z))
	await _runner.simulate_frames(1)
	om._stop_dragging()
	await _runner.simulate_frames(2)
	var s: Dictionary = CoreActivation._sessions[u.unit_id]
	var starts: Dictionary = _main.move_trails.ledger.round_starts_for_unit(u.unit_id, 1)
	assert_int(starts.size()).override_failure_message("ledger starts: %s" % starts).is_equal(2)
	for i in 2:
		assert_float(_xz(s["start_pos"][i]).distance_to(starts.get(901 + i, Vector2.INF))).is_less(0.0001)
	assert_float(_xz(a.global_position).distance_to(_xz(s["start_pos"][0]))).override_failure_message("no drag") \
		.is_greater(0.02)
	var pos_before: Array = (s["start_pos"] as Array).duplicate()
	var rot_before: Array = (s["start_rot"] as Array).duplicate()
	a.rotation.y += 1.0
	assert_bool(CoreActivation.open_session(_main, u)).override_failure_message("a second open").is_false()
	assert_array(CoreActivation._sessions[u.unit_id]["start_pos"]).is_equal(pos_before)
	assert_array(CoreActivation._sessions[u.unit_id]["start_rot"]).is_equal(rot_before)


## Step 28 (O14 (1b), H-30): a unit the deny slice refuses (a test rule) opens a session too, but keeps the table's
## bands; a Furious unit is on the slice now and gets the core's bands.
func test_a_denied_unit_opens_a_session_without_core_bands() -> void:
	var u := _human("Guards")
	SlicePin.deny(u)
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	assert_bool(CoreActivation.session_open(u.unit_id)).is_true()
	assert_dict(CoreActivation.bands(_main, u)).is_empty()
	var f := _human("Berserkers", ["Furious"])
	assert_bool(CoreActivation.open_session(_main, f)).is_true()
	assert_dict(CoreActivation.bands(_main, f)).is_not_empty()


## R6: a unit that comes back moved but not activated (an MP rejoin) starts where the ledger says its round began, not
## where it stands, so a new Start cannot launder the move.
func test_a_unit_that_moved_this_round_starts_at_its_ledger_start() -> void:
	var u := _human("Rifles")
	var from: Array = []
	for i in 2:
		var n: Node3D = (u.models[i] as ModelInstance).node
		from.append(_xz(n.global_position))
		var to: Vector2 = from[i] + Vector2(5.0 * 0.0254, 0.0)
		_main.move_trails.ledger.record(1, u.unit_id, u.get_name(), 901 + i, PackedVector2Array([from[i], to]), 1)
		n.global_position = Vector3(to.x, n.global_position.y, to.y)
	u.unit_properties["moved_round"] = 1
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	var got: Array = (CoreActivation._sessions[u.unit_id]["start_pos"] as Array).map(_xz)
	assert_array(got).is_equal(from)


## R4 hand-off: reset_all closes every session and releases its core handle (the game lifecycle calls it).
func test_reset_all_closes_every_session() -> void:
	var a := _human("Alpha")
	var b := _human("Bravo")
	CoreActivation.open_session(_main, a)
	CoreActivation.open_session(_main, b)
	assert_str(CoreActivation.open_unit_name(_main, b)).is_equal("Alpha")
	var h := int(CoreActivation._sessions[a.unit_id]["handle"])
	CoreActivation.reset_all(_main)
	assert_bool(CoreActivation.session_open(a.unit_id) or CoreActivation.session_open(b.unit_id)).is_false()
	assert_str(CoreActivation.open_unit_name(_main, null)).is_empty()
	assert_dict(_main.solo_controller._core_node_ready().move_allowance(h, a.unit_id)).is_empty()


func _unspent_lines() -> Array:
	var out: Array = _main.battle_log.entries().map(func(e: Dictionary) -> String: return str(e["text"])) \
		.filter(func(t: String) -> bool: return t.ends_with(" is unspent again."))
	out.sort()
	return out


## Step 37 (O9, O15 (4)): the journal puts back what a Cancel-reachable spend wrote, on the acting unit AND on another
## unit - a wire-listed key through the wire (null = erased), a table-local stamp by a direct write - with one line per
## rule naming the acting unit; a key that did not change sends nothing and says nothing. Step 35's Cancel calls it.
func test_the_journal_unspends_the_one_time_spends_on_every_unit() -> void:
	var u := _human("Rifles", ["Swift Buff"])
	var enemy := _unit(2, "Raiders")
	u.unit_properties["speed_feat_used_speed_feat_aura"] = true   # spent before the Start: it stays spent
	var net := _recording_net()
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	_main._sync_unit_property(u, "speed_feat_used_speed_feat", true)
	_main._sync_unit_property(enemy, "tag_markers", 2)
	u.unit_properties["utility_buff_round"] = 1
	net.sent.clear()
	CoreActivation.undo_journal(_main, u)
	for k in ["speed_feat_used_speed_feat", "utility_buff_round"]:
		assert_bool(u.unit_properties.has(k)).override_failure_message("%s stays" % k).is_false()
	assert_bool(enemy.unit_properties.has("tag_markers")).override_failure_message("the enemy's tags stay").is_false()
	assert_bool(u.unit_properties.get("speed_feat_used_speed_feat_aura", false)).is_true()
	assert_array(_unspent_lines()).is_equal(["Rifles: Precision Tag is unspent again.",
		"Rifles: Speed Feat is unspent again.", "Rifles: Utility Buff is unspent again."])
	var props: Array = net.sent.filter(func(f: Dictionary) -> bool: return f["m"] == "sync_unit_property") \
		.map(func(f: Dictionary) -> Array: return f["a"])
	var got: Array = props.map(func(a: Array) -> Array: return a.slice(0, 3))   # behind them the round it was told in
	got.sort_custom(func(a: Variant, b: Variant) -> bool: return JSON.stringify(a) < JSON.stringify(b))
	var want: Array = [[u.unit_id, "speed_feat_used_speed_feat", null], [enemy.unit_id, "tag_markers", null]]
	want.sort_custom(func(a: Variant, b: Variant) -> bool: return JSON.stringify(a) < JSON.stringify(b))
	assert_array(got).is_equal(want)
	# The receiving table still holds the spends; the recorded frames, handed to its real handler, erase them there.
	u.unit_properties["speed_feat_used_speed_feat"] = true
	enemy.unit_properties["tag_markers"] = 2
	for a in props:
		net.sync_unit_property(a[0], a[1], a[2])
	assert_bool(u.unit_properties.has("speed_feat_used_speed_feat") or enemy.unit_properties.has("tag_markers")) \
		.override_failure_message("the receiver kept a spend").is_false()
	_end_session()   # the recording transport is not in the tree: free it inside the case (no orphan)


## Step 37: every human unit that opens a Shoot pick gets the Utility Buff stamp, rule or not; a unit without the rule
## gets its old stamp back and no line (it spent no rule).
func test_a_stamp_without_a_buff_rule_comes_back_without_a_line() -> void:
	var u := _human("Rifles")
	u.unit_properties["utility_buff_round"] = 0
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	u.unit_properties["utility_buff_round"] = 1
	CoreActivation.undo_journal(_main, u)
	assert_int(int(u.unit_properties.get("utility_buff_round", -1))).is_equal(0)
	assert_array(_unspent_lines()).is_empty()


## Step 37: a journaled container changed IN PLACE after the Start comes back as it was at the Start, and a restored
## value is a fresh copy (a second in-place change and undo go back again). Every JOURNAL_KEYS value is a bool or an int
## on main today; the core capture reads the wire-listed ones as int/bool (act_recorder `_ledger_of`), so only the
## table-local stamp can carry a container at the Start: it guards the first container value.
func test_a_container_changed_in_place_comes_back_as_it_was() -> void:
	var u := _human("Rifles")
	u.unit_properties["utility_buff_round"] = [1]
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	for pass_no in 2:
		(u.unit_properties["utility_buff_round"] as Array).append(2 + pass_no)
		CoreActivation.undo_journal(_main, u)
		assert_array(u.unit_properties["utility_buff_round"]).override_failure_message("undo %d: %s" % [pass_no + 1,
			u.unit_properties["utility_buff_round"]]).is_equal([1])


## Step 67: an AoF orc unit of this table (O14 (1b)) at `x_in`; a friendly buff picks the unit with the most models.
func _orc(uname: String, models: int, x_in: float, rules: Array) -> GameUnit:
	SoloHarness.start(_main, [2])
	return ParityTable._make_unit(_main, {"player": 1, "name": uname, "models": models, "x_in": x_in, "z_step_in": 1.2,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "aof", "faction_folder": "orcs", "rules": rules},
		{"name": "Bow", "range_in": 24, "attacks": 1, "count": models, "rules": []})


## Step 67 (O14 (1b), R8): the journal puts back the spell records two real spends wrote - the orc Speed Feat's record on
## the acting unit and its Piercing Assault Buff's record on the FRIENDLY Boyz - with their stamps, one record frame per
## changed unit, the save mirror and the buff's granted-rule overlay (in place); one line per spend. A
## TRIPWIRE_SKIP key is never reported; a key no door journals is reported once and left as it is.
func test_the_journal_puts_back_every_units_spell_records() -> void:
	var boss := _orc("Boss", 1, 0.0, ["Speed Feat", "Piercing Assault Buff"])
	var boyz := _orc("Boyz", 5, 3.0, [])
	var boyz_rules: Array = boyz.unit_properties["special_rules"]
	var net := _recording_net()
	CoreActivation.tripwire_hits = 0
	assert_bool(CoreActivation.open_session(_main, boss)).is_true()
	_main.solo_spend_speed_feat(boss)
	# The buff's record on the friend, landed the way the core's delta lands it (the table's Utility Buff beat is gone).
	var sp: Dictionary = (RulesRegistry.unit_rules_of_primitive(boss, "Utility Buff")[0] as Dictionary).get("params", {})
	CoreActivation._land_beat_buffs(_main, boyz, {"beat_buffs_left": [sp.merged({"name": "Piercing Assault Buff"})]})
	assert_bool(boss.unit_properties.has("spell_move_mod") and boyz_rules.has("Piercing Assault (spell)")) \
		.override_failure_message("fixture: %s / %s" % [boss.unit_properties, boyz_rules]).is_true()
	boss.unit_properties["display_suffix"] = " (2)"
	net.sent.clear()
	CoreActivation.undo_journal(_main, boss)
	for u: GameUnit in [boss, boyz]:
		assert_array(_main._solo_spell_mods.get(u.get_instance_id(), [])) \
			.override_failure_message("%s keeps its records" % u.get_name()).is_empty()
	assert_bool(boss.unit_properties.has("spell_move_mod")).override_failure_message("the feat's stamp").is_false()
	assert_array(boyz_rules).not_contains(["Piercing Assault (spell)"])
	assert_bool(is_same(boyz.unit_properties["special_rules"], boyz_rules)).override_failure_message("not in place").is_true()
	var frames: Array = net.sent.filter(func(f: Dictionary) -> bool: return f["m"] == "sync_spell_mods") \
		.map(func(f: Dictionary) -> Array: return f["a"])
	var got: Array = frames.duplicate()
	got.sort_custom(func(a: Variant, b: Variant) -> bool: return JSON.stringify(a) < JSON.stringify(b))
	var want: Array = [[boss.unit_id, []], [boyz.unit_id, []]]
	want.sort_custom(func(a: Variant, b: Variant) -> bool: return JSON.stringify(a) < JSON.stringify(b))
	assert_array(got).is_equal(want)
	assert_array(_unspent_lines()).is_equal(["Boss: Piercing Assault Buff is unspent again.",
		"Boss: Speed Feat is unspent again."])   # one line per spend: the buff's record line, not the stamp's
	assert_int(CoreActivation.tripwire_hits).override_failure_message("the skip key or a restored key").is_equal(0)
	boyz.unit_properties["x_test"] = 1
	CoreActivation.undo_journal(_main, boss)
	assert_int(CoreActivation.tripwire_hits).is_equal(1)
	assert_int(int(boyz.unit_properties.get("x_test", 0))).override_failure_message("the tripwire guessed").is_equal(1)
	_end_session()   # the recording transport is not in the tree: free it inside the case (no orphan)


## Step 67b: a re-rank inside an open activation is undone by the journal everywhere - the block's layout, the tray, the
## Regiment companion, the unit's key and the other table (one sync_regiment_frontage frame back to the start width) -
## and the tripwire stays quiet. Fixture: regiment_frontage_cycle_test's formed block, on the real army manager.
func test_the_journal_undoes_a_rerank() -> void:
	var gu := _orc("Spears", 6, 0.0, [])
	var tray := RegimentTray.new()
	_main.add_child(tray)
	var members := RegimentTray.collect_members(gu)
	tray.form(members.nodes, members.footprints, 5)
	var reg := Regiment.new(gu, tray, 5)
	tray.set_meta("regiment", reg)
	gu.unit_properties["frontage"] = 5
	_main.opr_army_manager.regiments[gu.unit_id] = reg
	var layout: Array = gu.models.map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	var net := _recording_net()
	CoreActivation.tripwire_hits = 0
	assert_bool(CoreActivation.open_session(_main, gu)).is_true()
	_main.opr_army_manager.cycle_selected_regiment_frontage([tray])
	assert_int(tray.frontage).override_failure_message("fixture: no re-rank").is_equal(4)
	net.sent.clear()
	CoreActivation.undo_journal(_main, gu)
	assert_array([tray.frontage, reg.frontage, int(gu.unit_properties["frontage"])]).is_equal([5, 5, 5])
	for i in gu.models.size():
		assert_bool((gu.models[i] as ModelInstance).node.global_position.is_equal_approx(layout[i])) \
			.override_failure_message("model %d not back in its rank" % i).is_true()
	var frames: Array = net.sent.filter(func(f: Dictionary) -> bool: return f["m"] == "sync_regiment_frontage") \
		.map(func(f: Dictionary) -> Array: return f["a"])
	assert_array(frames).is_equal([[gu.unit_id, 5]])
	assert_int(CoreActivation.tripwire_hits).is_equal(0)
	_end_session()   # the recording transport is not in the tree: free it inside the case (no orphan)


## Step 29: the REAL NetworkManager with only its transport swapped out; it records every wire frame (pattern:
## e2e_mp_log_channel_test's FakeNet). Seat 1 is this table's.
class FakeNet extends "res://scripts/network_manager.gd":
	var sent: Array = []
	func is_multiplayer_active() -> bool:
		return true
	func _validate_rpc_ready(_context: String = "") -> bool:
		return true
	func _remote_call(method: String, args: Array, _target_peer: int = 0) -> void:
		sent.append({"m": method, "a": args})
	func slot_has_human_peer(_slot: int) -> bool:
		return false
	func get_my_peer_id() -> int:
		return 1
	func get_my_player_slot() -> int:
		return 1


func _recording_net() -> FakeNet:
	var net := FakeNet.new()
	net.army_manager = _main.opr_army_manager
	_net = net
	_main.network_manager = net
	return net


func _log_lines(text: String) -> Array:
	return _main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e["text"]) == text)


func _toasts(text: String) -> Array:
	return _main.find_children("*", "Label", true, false).filter(func(l: Label) -> bool: return l.text == text)


## Step 29 (O9, O14 (1b), O15 (2)): every door that starts-and-ends in one press today - the card's Activate, the
## Activated chip, the radial toggle - STARTS the activation of a lifecycle unit, a "Furious" one too: a session, the unit
## not activated, no unit_activated, one log line, and that line is the start's only wire frame.
func test_activate_starts_the_activation_through_every_door() -> void:
	var rmc: Node = _main.radial_menu_controller
	var doors := {
		"card": func(u: GameUnit) -> void: await rmc.card_start_activation(u),
		"chip": func(u: GameUnit) -> void: await rmc.card_toggle_activation(u),
		"radial": func(u: GameUnit) -> void: await rmc._on_action_selected("toggle_activate", {"game_unit": u}),
	}
	var activated: Array = []
	rmc.unit_activated.connect(func(gu: GameUnit) -> void: activated.append(gu.get_name()))
	var bad: Array = []
	for door in doors:
		var u := _human("Berserkers_%s" % door, ["Furious"])
		var net := _recording_net()
		await (doors[door] as Callable).call(u)
		var sentence := "%s begins its activation." % u.get_name()
		if not CoreActivation.session_open(u.unit_id) or u.is_activated:
			bad.append("%s: session %s, activated %s" % [door, CoreActivation.session_open(u.unit_id), u.is_activated])
		if _log_lines(sentence).size() != 1:
			bad.append("%s: %d log lines" % [door, _log_lines(sentence).size()])
		var frames: Array = net.sent.map(func(f: Dictionary) -> String: return "%s %s" % [f["m"], f["a"][1]])
		if frames != ["sync_unit_property activation_started_round", "sync_log_event %s" % sentence]:
			bad.append("%s: frames %s" % [door, frames])
		CoreActivation.reset_all(_main)   # the next door's unit is not locked by this one
		_end_session()
	assert_array(activated).override_failure_message("unit_activated: %s" % [activated]).is_empty()
	assert_array(bad).override_failure_message("\n".join(bad)).is_empty()


## Step 29 (O5): while A's activation is open, Activate on B says the O5 sentence (toast and log line), opens nothing.
func test_activate_while_another_activation_is_open_names_it() -> void:
	var a := _human("Alpha")
	var b := _human("Bravo")
	await _main.radial_menu_controller.card_start_activation(a)
	await _main.radial_menu_controller.card_start_activation(b)
	assert_bool(CoreActivation.session_open(b.unit_id) or b.is_activated).is_false()
	assert_int(_log_lines("Finish Alpha's activation first.").size()).is_equal(1)
	assert_int(_toasts("Finish Alpha's activation first.").size()).is_equal(1)


## Step 29: the room's turn gate stays in front of the Start door - an agreed room with the token on the other side.
func test_activate_off_turn_in_an_agreed_room_starts_nothing() -> void:
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_recording_net()
	SoloHarness.controller(_main)
	var u := _unit(1, "Rifles", ["Furious"])
	assert_bool(CoreActivation.is_lifecycle_unit(_main, u)).override_failure_message("precondition").is_true()
	_main._apply_turn_token(2)
	await _main.radial_menu_controller.card_start_activation(u)
	assert_int(_log_lines("It is P2's turn").size()).is_equal(1)
	assert_bool(CoreActivation.session_open(u.unit_id) or u.is_activated).is_false()
	_end_session()


## Step 30: a real drag start of `objs` (the object_manager_test pattern); the objects it lifted. A started drag is
## cancelled again, so the models stand where they stood.
func _lifted(objs: Array) -> Array:
	var om: Node3D = _main.object_manager
	om._selected_objects.clear()
	for o in objs:
		om._selected_objects.append(o)
	om._start_dragging(Vector2.ZERO)
	var lifted: Array = om._drag_start_positions.keys() if om._is_dragging else []
	om._cancel_drag()
	return lifted


func _drag_starts(objs: Array) -> bool:
	return not _lifted(objs).is_empty()


func _node(u: GameUnit, i: int = 0) -> Node3D:
	return (u.models[i] as ModelInstance).node


## Step 30 (O9, O15 (1)): a press lifts nothing of a lifecycle unit that was not started. Carried past half an inch it
## starts the activation and only then lifts it; a unit that lacks more than its Start is held and says so.
func test_a_unit_that_was_not_started_cannot_be_dragged() -> void:
	var u := _human("Rifles")
	for m: ModelInstance in u.models:
		m.node.global_position.x -= 6.0 * 0.0254   # the exact table centre reads as "no table point"
	var at := _node(u).global_position
	assert_bool(_drag_starts([_node(u)])).override_failure_message("lifted without a Start").is_false()
	assert_vector(_node(u).global_position).is_equal(at)
	assert_bool(CoreActivation.session_open(u.unit_id)).is_false()
	var om: Node3D = _main.object_manager
	var cam: Camera3D = _main.get_viewport().get_camera_3d()
	om._selected_objects.assign([_node(u)])
	om._start_dragging(cam.unproject_position(Vector3(at.x, 0.0, at.z)))
	E2EBoot.motion_canvas(_main.get_viewport(), cam.unproject_position(Vector3(at.x + 3.0 * 0.0254, 0.0, at.z)),
			Vector2.ZERO, MOUSE_BUTTON_MASK_LEFT)
	assert_int(_log_lines("Rifles begins its activation.").size()).is_equal(1)
	assert_bool(om._is_dragging).override_failure_message("no lift after the start").is_true()
	om._cancel_drag()
	assert_int(_log_lines("Activate Rifles first.").size()).is_equal(0)
	var other := _human("Bravo")
	assert_bool(_drag_starts([_node(other)])).is_false()
	assert_int(_log_lines("Finish Rifles's activation first.").size()).is_equal(1)
	assert_int(_toasts("Finish Rifles's activation first.").size()).is_equal(1)


## Step 30 (O5): with A's activation open, a model of B says the O5 sentence.
func test_a_drag_while_another_activation_is_open_names_it() -> void:
	var a := _human("Alpha")
	var b := _human("Bravo")
	CoreActivation.open_session(_main, a)
	assert_bool(_drag_starts([_node(b)])).is_false()
	assert_int(_log_lines("Finish Alpha's activation first.").size()).is_equal(1)


## Step 30 (O14 (1b)): a "Furious" unit is blocked the same way; terrain is never blocked; a joined hero moves with its
## started host.
func test_the_drag_gate_covers_every_lifecycle_unit_and_nothing_else() -> void:
	var furious := _human("Berserkers", ["Furious"])
	assert_bool(_drag_starts([_node(furious)])).override_failure_message("Furious dragged").is_false()
	var terrain: Node3D = _main.object_manager.spawn_terrain(Vector3(1.0, 0.0, 1.0), false)
	assert_bool(_drag_starts([terrain])).override_failure_message("terrain refused").is_true()
	var host := _human("Rifles")
	var hero := _human("Captain")
	hero.unit_properties["attached_to"] = host
	host.unit_properties["attached_heroes"] = [hero]
	CoreActivation.open_session(_main, host)
	assert_array(_lifted([_node(host), _node(hero)])).override_failure_message("hero left behind") \
		.contains_exactly_in_any_order([_node(host), _node(hero)])
	CoreActivation.reset_all(_main)


## ---- R2: a roll goes to the unit the core names by roster key, never by display name ----

const GUEST_PEER := 42


## A recording transport: this table is slot 1, the guest peer holds slot 2; every command is kept, none is sent.
func _recording_session() -> void:
	var src := GDScript.new()
	src.source_code = "extends \"res://scripts/network_manager.gd\"\nvar sent: Array = []\n" \
		+ "func is_multiplayer_active() -> bool:\n\treturn true\n" \
		+ "func get_my_player_slot() -> int:\n\treturn 1\n" \
		+ "func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:\n" \
		+ "\tsent.append([type, payload, target_peer])\n\treturn true\n" \
		+ "func broadcast_log_event(_category: int, _text: String, _ai: bool = false, _detail: String = \"\") -> void:\n" \
		+ "\tpass\n"
	assert_int(src.reload()).is_equal(OK)
	_net = src.new()
	_net.army_manager = _main.opr_army_manager
	_net.peer_to_slot = {1: 1, GUEST_PEER: 2}
	_net.player_names = {GUEST_PEER: "Guest"}
	_main.network_manager = _net


## Slot 1's `att_name` (10 rifles) holds and shoots slot 2's `def_name` (5 models, the guest's) 12" away through the
## driver; `rename` (when not "") renames the target after the capture. Returns the roll requests sent, [payload, peer].
func _roll_requests(att_name: String, def_name: String, rename: String) -> Array:
	_recording_session()
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC   # an agreed Automatic online room (O10)
	SoloHarness.controller(_main)
	SoloHarness.instant(_main)
	_main._owner_roll_timeout_s = 0.2   # the guest never answers: each request is auto-rolled after this
	var side := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
		"faction_folder": "robot_legions", "rules": []}
	var att := ParityTable._make_unit(_main, side.merged({"player": 1, "name": att_name, "models": 10, "x_in": 0.0}),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 10, "rules": []})
	var foe := ParityTable._make_unit(_main, side.merged({"player": 2, "name": def_name, "models": 5, "x_in": 12.0}), {})
	var h := CoreActivation.capture(_main)
	if rename != "":
		foe.unit_properties["custom_name"] = rename
	_main.seed_tray_rng(3)
	var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": foe.unit_id}]
	var r: Dictionary = await CoreActivation.drive(_main, h, att, t, false)
	assert_str(str(r["step"])).override_failure_message("the core's answer: %s" % r).is_equal("done")
	var out: Array = []
	for s in _net.sent:
		if str(s[0]) == "request_roll":
			out.append([s[1], s[2]])
	_end_session()
	return out


## Every request went to the guest for its unit `uid`, the first for the saves.
func _assert_the_guest_rolls(asks: Array, uid: String) -> void:
	assert_int(asks.size()).override_failure_message("the target's owner rolls its saves: %s" % [asks]).is_greater(0)
	assert_str(str(asks[0][0]["kind"]) if not asks.is_empty() else "").is_equal("defense")
	for a in asks:
		assert_int(int(a[1])).is_equal(GUEST_PEER)
		assert_str(str(a[0]["unit"])).is_equal(uid)


## Mirror match: both units are "Riflemen"; the name matched the shooter first, so slot 1 rolled slot 2's saves.
func test_a_mirror_match_sends_the_targets_saves_to_the_targets_owner(timeout := 120000) -> void:
	_assert_the_guest_rolls(await _roll_requests("Riflemen", "Riflemen", ""), "e2e_p2_Riflemen")


## A target renamed after the game header: its live name no longer equals the core's, so the name matched nobody.
func test_a_target_renamed_mid_game_still_rolls_its_own_saves(timeout := 120000) -> void:
	_assert_the_guest_rolls(await _roll_requests("Riflemen", "Rangers", "Scouts"), "e2e_p2_Rangers")


## ---- R4: the done handle and the session store follow the game ----

## (review A4) The driver releases the state handle of its `done` answer once the table landed it; a caller that keeps it
## (to read the state) gets it and releases it itself.
func test_drive_releases_the_done_handle_unless_the_caller_keeps_it() -> void:
	var units := _volley_units()
	var foe: GameUnit = units[1]
	var core: Object = _main.solo_controller._core_node_ready()
	var shoot := func() -> Array: return [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": foe.unit_id}]
	var h := CoreActivation.capture(_main)
	var live: int = core.live_handles()
	var r: Dictionary = await CoreActivation.drive(_main, h, units[0], shoot.call(), true)
	assert_str(str(r["step"])).is_equal("done")
	assert_int(core.live_handles()).override_failure_message("the done handle leaked: %s" % r).is_equal(live)
	assert_bool(r.has("handle")).is_false()
	var h2 := CoreActivation.capture(_main)
	var kept: Dictionary = await CoreActivation.drive(_main, h2, units[0], shoot.call(), true, Callable(), true)
	assert_int(core.live_handles()).override_failure_message("the kept handle is the caller's").is_equal(live + 2)
	assert_dict(core.plain_of(int(kept["handle"]))).is_not_empty()
	core.release(int(kept["handle"]))


## Step 42c: the AI body's board capture dies with the game - `reset_all` releases it and zeroes the slot, so a load or a
## new game mid-activation can neither leak it nor later release a handle the core has handed out again.
func test_reset_all_releases_the_ai_bodys_capture() -> void:
	_volley_units()
	var core: Object = _main.solo_controller._core_node_ready()
	_main._solo_core_ai_h = CoreActivation.capture(_main)
	var live: int = core.live_handles()
	CoreActivation.reset_all(_main)
	assert_int(_main._solo_core_ai_h).is_equal(0)
	assert_int(core.live_handles()).override_failure_message("the capture outlived the game").is_equal(live - 1)


## (review B1 part 1) The session store is static: the table leaving the tree (quit to menu, before a new game) closes
## every open activation, so the next game never says "Finish Rifles's activation first.".
func test_a_table_that_leaves_the_tree_closes_every_open_activation() -> void:
	var u := _human("Rifles")
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	var parent := _main.get_parent()
	parent.remove_child(_main)
	var left_open := CoreActivation.session_open(u.unit_id)
	parent.add_child(_main)
	assert_bool(left_open).override_failure_message("the session outlived its table").is_false()


## A save load closes every open activation too, and the next capture sends the loaded game's header.
func test_a_save_load_closes_every_open_activation_and_resends_the_header() -> void:
	var u := _human("Rifles")
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	assert_bool(_main.solo_controller._core_header_done).is_true()
	_main.save_manager.load_completed.emit(0)
	assert_bool(CoreActivation.session_open(u.unit_id)).override_failure_message("a session survived the load").is_false()
	assert_bool(_main.solo_controller._core_header_done).override_failure_message("the old game's header stays").is_false()


## ---- Step 49: the activation digest (N6 b, part 1) ----

## Two units (3 + 2 models, whole-millimetre spots) under their own holder node, so each build has its own node names.
## `swapped`: the unit list reversed and each unit's models in reverse array order under table-local node names that
## sort against `model_index` - the shape a second table may hold the same units in.
func _digest_units(swapped := false) -> Array:
	var holder := Node3D.new()
	_main.add_child(holder)
	var out: Array = []
	for spec in [["Rifles", 1, 3], ["Guards", 2, 2]]:
		var n: int = spec[2]
		var idx: Array = range(n)
		if swapped:
			idx.reverse()
		var at: Array = idx.map(func(k: int) -> Vector3: return Vector3(0.1 * k, 0.0, 0.05 * int(spec[1])))
		var u := E2EBoot.make_unit(holder, int(spec[1]), str(spec[0]), at)
		for i in n:
			u.models[i].model_index = idx[i]
		out.append(u)
	if swapped:
		out.reverse()
	return out


func _model(units: Array, unit_i: int, model_index: int) -> ModelInstance:
	for m: ModelInstance in (units[unit_i] as GameUnit).models:
		if m.model_index == model_index:
			return m
	return null


func test_the_same_board_built_twice_has_one_digest() -> void:
	assert_str(CoreActivation.digest(_digest_units())).is_equal(CoreActivation.digest(_digest_units()))


func test_a_wound_changes_the_digest() -> void:
	var a := _digest_units()
	var b := _digest_units()
	_model(b, 0, 1).wounds_current = 0
	assert_str(CoreActivation.digest(b)).override_failure_message("a lost wound is not in the digest") \
		.is_not_equal(CoreActivation.digest(a))


func test_a_two_millimetre_move_changes_the_digest_and_a_sub_millimetre_one_does_not() -> void:
	var a := _digest_units()
	var b := _digest_units()
	_model(b, 1, 0).node.global_position.x += 0.0004
	assert_str(CoreActivation.digest(b)).override_failure_message("0.4 mm is float noise").is_equal(CoreActivation.digest(a))
	_model(b, 1, 0).node.global_position.x += 0.0016
	assert_str(CoreActivation.digest(b)).override_failure_message("a 2 mm move is not in the digest") \
		.is_not_equal(CoreActivation.digest(a))


func test_a_dead_models_parking_spot_is_not_in_the_digest() -> void:
	var a := _digest_units()
	var b := _digest_units()
	for units in [a, b]:
		_model(units, 0, 2).is_alive = false
		_model(units, 0, 2).wounds_current = 0
	_model(b, 0, 2).node.global_position += Vector3(3.0, 0.0, 3.0)
	assert_str(CoreActivation.digest(b)).is_equal(CoreActivation.digest(a))


func test_the_unit_and_model_order_of_a_table_is_not_in_the_digest() -> void:
	assert_str(CoreActivation.digest(_digest_units(true))).override_failure_message("the order leaked into the digest") \
		.is_equal(CoreActivation.digest(_digest_units()))


## A one-model AoF:R regiment whose model sits at the tray origin: turning the tray leaves the model's position
## where it was, so only the row's facing field can tell two differently turned tables apart.
func _regiment_at_yaw(unit_name: String, yaw_deg: float) -> Regiment:
	SoloHarness.start(_main, [2])
	var gu := ParityTable._make_unit(_main, {"player": 1, "name": unit_name, "models": 1, "x_in": 0.0,
		"z_step_in": 1.0, "quality": 4, "defense": 4, "tough": 1, "game_system": "aofr",
		"faction_folder": "vampiric_undead", "rules": []}, {})
	gu.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
	var reg: Regiment = _main.opr_army_manager.form_regiment(gu)
	reg.tray.rotation.y = deg_to_rad(yaw_deg)
	return reg


func test_a_regiment_rows_carry_its_facing_and_frontage_and_loose_rows_stay_unchanged() -> void:
	var straight := _regiment_at_yaw("Block A", 0.0)
	var turned := _regiment_at_yaw("Block B", 30.0)
	assert_str(CoreActivation.digest([turned.game_unit])).override_failure_message("a different tray yaw has the same digest") \
		.is_not_equal(CoreActivation.digest([straight.game_unit]))
	var a: Array = CoreActivation.rows([straight.game_unit])[0]
	var b: Array = CoreActivation.rows([turned.game_unit])[0]
	assert_int(a.size()).override_failure_message("a regiment row carries yaw and frontage: %s" % [a]).is_equal(6)
	assert_int(int(a[4])).override_failure_message("yaw in whole milli-degrees: %s" % [a]).is_equal(0)
	assert_int(int(a[5])).is_equal(1)
	assert_int(int(b[4])).override_failure_message("yaw in whole milli-degrees: %s" % [b]).is_equal(30000)
	assert_array(a[3]).override_failure_message("the two tables' model rows agree: %s / %s" % [a, b]).is_equal(b[3])
	var wider := _regiment_at_yaw("Block C", 0.0)
	wider.frontage = 3
	assert_int(int(CoreActivation.rows([wider.game_unit])[0][5])).is_equal(3)
	assert_str(CoreActivation.digest([wider.game_unit])).override_failure_message("a different frontage has the same digest") \
		.is_not_equal(CoreActivation.digest([straight.game_unit]))
	var loose := _unit(1, "Loose")
	var m: ModelInstance = loose.models[0]
	var want: Array = [[loose.unit_id, false, false, [[m.model_index, m.wounds_current, true,
		[roundi(m.node.global_position.x * 1000.0), roundi(m.node.global_position.z * 1000.0)]]]]]
	assert_array(CoreActivation.rows([loose])).override_failure_message("a loose unit's row changed shape") \
		.is_equal(want)


func test_a_regiment_facing_at_the_wrap_has_one_value() -> void:
	var reg := _regiment_at_yaw("Block Wrap", 180.0)
	var at_pi: Array = CoreActivation.rows([reg.game_unit])
	reg.tray.rotation.y = -PI
	var at_minus_pi: Array = CoreActivation.rows([reg.game_unit])
	reg.tray.rotation.y = PI
	reg.tray.follow_members(RegimentTray.collect_members(reg.game_unit).nodes)
	var after_write: Array = CoreActivation.rows([reg.game_unit])
	assert_array(at_minus_pi).override_failure_message("PI and -PI rows differ: %s / %s" % [at_pi, at_minus_pi]) \
		.is_equal(at_pi)
	assert_array(after_write).override_failure_message("a global_position write wrapped the yaw: %s / %s" % [at_pi, after_write]) \
		.is_equal(at_pi)


func test_touched_units_are_both_joined_chains_and_a_null_target_is_the_actor_side() -> void:
	var actor := _unit(1, "Rifles")
	var hero := _unit(1, "Captain")
	hero.unit_properties["attached_to"] = actor
	actor.unit_properties["attached_heroes"] = [hero]
	var foe := _unit(2, "Guards")
	assert_array(CoreActivation.touched_units(_main, actor, foe)).contains_exactly([actor, hero, foe])
	assert_array(CoreActivation.touched_units(_main, hero)).contains_exactly([hero, actor])


## ---- step 65a: a re-form or a group turn inside an open activation leaves the drop a drag leaves ----

func _select(objs: Array) -> void:
	_main.object_manager._selected_objects.clear()
	for o in objs:
		_main.object_manager._selected_objects.append(o)


## Step 65a (O1/O2): a re-form in one row inside an open activation writes one ledger drop per moved model - a straight
## trail from where the tool found the model to where it put it - and stamps the unit as moved this round.
func test_a_formation_inside_an_activation_writes_a_ledger_drop_per_model() -> void:
	var u := _human("Rifles")
	CoreActivation.open_session(_main, u)
	var before: Array = [_xz(_node(u, 0).global_position), _xz(_node(u, 1).global_position)]
	_select([_node(u, 0), _node(u, 1)])
	_main.object_manager.arrange_selected_in_rows(1)
	var got: Array[Dictionary] = _main.move_trails.ledger.entries_for_unit(u.unit_id)
	var models: Array = got.map(func(e: Dictionary) -> int: return int(e["model"]))
	models.sort()
	assert_array(models).override_failure_message("ledger: %s" % [got]).is_equal([901, 902])
	for e in got:
		var i: int = int(e["model"]) - 901
		var pts: PackedVector2Array = e["points"]
		assert_int(pts.size()).is_equal(2)
		assert_float(pts[0].distance_to(before[i])).override_failure_message("trail start %d" % i).is_less(0.0001)
		assert_float(pts[1].distance_to(_xz(_node(u, i).global_position))).override_failure_message("trail end %d" % i) \
			.is_less(0.0001)
	assert_int(int(u.unit_properties.get("moved_round", -1))).override_failure_message("not stamped moved").is_equal(1)


## Step 65a: a group turn (Shift+R: begin, turn, commit) inside an open activation writes a drop for the model it moved
## (the pivot only turns in place) and sends that trail to the other table.
func test_a_group_turn_inside_an_activation_writes_a_ledger_drop_and_sends_it() -> void:
	var u := _human("Rifles")
	CoreActivation.open_session(_main, u)
	var net := _recording_net()
	_select([_node(u, 0), _node(u, 1)])
	var om: Node3D = _main.object_manager
	om.begin_rotation_capture()
	om.rotate_selected_group(90.0)
	om.commit_rotation_capture()
	var got: Array[Dictionary] = _main.move_trails.ledger.entries_for_unit(u.unit_id)
	assert_array(got.map(func(e: Dictionary) -> int: return int(e["model"]))).override_failure_message("ledger: %s" % [got]) \
		.is_equal([902])
	assert_int(net.sent.filter(func(f: Dictionary) -> bool: return f["m"] == "sync_move_trails").size()) \
		.override_failure_message("trail not sent: %s" % [net.sent]).is_equal(1)
	_end_session()   # the recording transport is not in the tree: free it inside the case (no orphan)


## Formation and rotation leave no drop before Start or outside the activation lifecycle.
func test_a_formation_without_an_open_activation_leaves_no_drop() -> void:
	var u := _human("Rifles")
	var drops: Array = [0]
	_main.object_manager.selection_dropped.connect(func(_m: Array) -> void: drops[0] += 1)
	_select([_node(u, 0), _node(u, 1)])
	_main.object_manager.arrange_selected_in_rows(1)
	assert_int(drops[0]).override_failure_message("a drop without a session").is_equal(0)
	_main.solo_ai_slots = {}
	_main.object_manager.arrange_selected_in_rows(2)
	assert_int(drops[0]).override_failure_message("a drop for a unit that is not a lifecycle unit").is_equal(0)
	_main.solo_ai_slots = {2: true}
	_main.object_manager.arrange_selected_arrow()
	_main.object_manager.begin_rotation_capture()
	_main.object_manager.rotate_selected_group(90.0)
	_main.object_manager.commit_rotation_capture()
	assert_int(drops[0]).override_failure_message("a drop without an open activation").is_equal(0)
	assert_array(_main.move_trails.ledger.entries_for_unit(u.unit_id)).is_empty()


## ---- step 31: the selector without Off, Advance at every activation (O1/O2, O18 (a)) ----

## A real selection change (selection_changed fires) of exactly `objs`.
func _pick(objs: Array) -> void:
	_main.object_manager._deselect_all()
	for o in objs:
		_main.object_manager._add_to_selection(o)


func _cap() -> int:
	return int(_main.object_manager._movement_cap)


func _off_shown() -> bool:
	return (_main._movement_cap_buttons[ObjectManager.MovementCap.OFF] as Button).visible


## Step 31 (H-30): selecting a plain human unit hides Off and turns an Off selector into Advance, a Rush stays Rush; a
## unit the deny slice refuses (a test rule: a lifecycle unit off the move path, O18 (a)) shows Off and keeps an Off
## selector; an activated plain unit shows Off.
func test_a_move_path_unit_hides_off_and_an_off_selector_becomes_advance() -> void:
	var u := _human("Rifles")
	var f := _human("Guards")
	SlicePin.deny(f)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.OFF)
	_pick([_node(u, 0), _node(u, 1)])
	assert_bool(_off_shown()).override_failure_message("Off shown for a move-path unit").is_false()
	assert_int(_cap()).override_failure_message("the selector stayed Off").is_equal(ObjectManager.MovementCap.ADVANCE)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.OFF)
	_pick([_node(f, 0), _node(f, 1)])
	assert_bool(_off_shown()).override_failure_message("Off hidden for a denied unit").is_true()
	assert_int(_cap()).override_failure_message("a denied unit's Off was changed").is_equal(ObjectManager.MovementCap.OFF)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.RUSH)
	_pick([_node(u, 0)])
	assert_int(_cap()).override_failure_message("Rush did not stay").is_equal(ObjectManager.MovementCap.RUSH)
	u.is_activated = true
	_pick([_node(u, 0)])
	assert_bool(_off_shown()).override_failure_message("Off hidden for an activated unit").is_true()


## Step 31 (H-30): the Start of a move-path unit sets Advance (a denied unit's Start keeps the selector); its End shows Off again.
func test_the_start_sets_advance_and_the_end_shows_off_again() -> void:
	var u := _human("Rifles")
	var f := _human("Guards")
	SlicePin.deny(f)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.RUSH)
	CoreActivation.open_session(_main, f)
	assert_int(_cap()).override_failure_message("a denied unit's Start changed the selector").is_equal(ObjectManager.MovementCap.RUSH)
	CoreActivation.close_session(_main, f.unit_id)
	_pick([_node(u, 0)])
	CoreActivation.open_session(_main, u)
	assert_int(_cap()).override_failure_message("the Start kept Rush").is_equal(ObjectManager.MovementCap.ADVANCE)
	assert_bool(_off_shown()).is_false()
	u.is_activated = true
	CoreActivation.close_session(_main, u.unit_id)
	assert_bool(_off_shown()).override_failure_message("Off hidden after the End").is_true()


## Step 31: the core reads the declaration from the selector: Advance 1, Rush 2, Charge 3 (sim.rs).
func test_declared_mode_is_the_cores_kind() -> void:
	var got: Array = []
	for mode in [ObjectManager.MovementCap.ADVANCE, ObjectManager.MovementCap.RUSH, ObjectManager.MovementCap.CHARGE]:
		_main.object_manager.set_movement_cap(mode)
		got.append(CoreActivation.declared_mode(_main))
	assert_array(got).is_equal([1, 2, 3])


## ---- step 65: the formation tools and the group rotation pass the drag gate ----

## Every model's position and facing: a re-form moves them, a group turn moves and turns them.
func _poses(u: GameUnit) -> Array:
	return u.models.map(func(m: ModelInstance) -> Array: return [m.node.global_position, m.node.rotation.y])


## The real Shift+R gesture: begin, `frames` turns of 45 degrees, commit.
func _group_turn(frames: int) -> void:
	_main.object_manager.begin_rotation_capture()
	for _i in frames:
		_main.object_manager.rotate_selected_group(45.0)
	_main.object_manager.commit_rotation_capture()


## Step 65 (O14 (1b)): a unit that was not started is neither re-formed (rows, arrow) nor turned as a group: nothing
## moves, one "Activate <Unit> first." line per tool. After the Start each tool works as today.
func test_the_formation_tools_need_the_start() -> void:
	var u := _human("Rifles")
	var at := _poses(u)
	_select([_node(u, 0), _node(u, 1)])
	_main.object_manager.arrange_selected_in_rows(2)
	assert_array(_poses(u)).override_failure_message("re-formed in rows without a Start").is_equal(at)
	_main.object_manager.arrange_selected_arrow()
	assert_array(_poses(u)).override_failure_message("re-formed as an arrow without a Start").is_equal(at)
	_group_turn(2)   # a held Shift+R turns every frame: one refusal line per gesture, not per frame
	assert_array(_poses(u)).override_failure_message("turned as a group without a Start").is_equal(at)
	assert_int(_log_lines("Activate Rifles first.").size()).is_equal(3)
	CoreActivation.open_session(_main, u)
	_group_turn(1)
	assert_array(_poses(u)).override_failure_message("no group turn after the Start").is_not_equal(at)


## Step 65 with 65a: after the Start a re-form passes the gate and leaves its ledger drop (step 32's reset reads it).
func test_a_formation_inside_an_activation_writes_a_ledger_drop() -> void:
	var u := _human("Rifles")
	CoreActivation.open_session(_main, u)
	var at := _poses(u)
	_select([_node(u, 0), _node(u, 1)])
	_main.object_manager.arrange_selected_in_rows(2)
	assert_array(_poses(u)).override_failure_message("not re-formed after the Start").is_not_equal(at)
	assert_array(_main.move_trails.ledger.entries_for_unit(u.unit_id)).override_failure_message("no ledger drop").is_not_empty()


## Step 65 (the drag gate's step-30 rule): a mixed selection under a held Shift+R - one started unit, one not - turns the
## started unit and leaves the other where it stands, with NO refusal line on any frame - neither "Activate <Unit> first."
## nor the O5 sentence (the gate says why only when it refuses the whole selection, as a mixed drag does).
func test_a_mixed_group_turn_turns_the_started_unit_and_says_nothing() -> void:
	var a := _human("Alpha")
	var b := _human("Bravo")
	_node(b, 0).global_position.x += 0.3
	_node(b, 1).global_position.x += 0.3
	CoreActivation.open_session(_main, a)
	var at_a: Array = _poses(a)
	var at_b: Array = _poses(b)
	_select([_node(a, 0), _node(a, 1), _node(b, 0), _node(b, 1)])
	_group_turn(2)
	assert_array(_poses(a)).override_failure_message("the started unit did not turn").is_not_equal(at_a)
	assert_array(_poses(b)).override_failure_message("the unit that was not started turned").is_equal(at_b)
	var refusals: Array = _main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).ends_with(" first."))
	assert_array(refusals).override_failure_message("a refusal line for a mixed turn: %s" % [refusals]).is_empty()


## ---- step 33: selector switch -> confirmation -> reset (the snap-back answer; O11 (a), O12) ----

const SWITCH_TEXT := "Changing the movement mode puts Rifles back where it started this activation. Continue?"


## The open in-viewport question (`_solo_ask`'s card), or null.
func _card() -> PromptCard:
	for c in _main.get_children():
		if c is PromptCard and not (c as Node).is_queued_for_deletion():
			return c
	return null


## A real drag of the whole unit `dx_in` inches along +x, landed (the 0.2 s drop tween done).
func _drag_unit(u: GameUnit, dx_in: float) -> void:
	var om: Node3D = _main.object_manager
	var a: Node3D = _node(u, 0)
	_pick([_node(u, 0), _node(u, 1)])
	om._start_dragging(_screen(a.global_position.x, a.global_position.z))
	om._update_drag(_screen(a.global_position.x + dx_in * 0.0254, a.global_position.z))
	await _runner.simulate_frames(1)
	om._stop_dragging()
	await _runner.simulate_frames(3)
	await DropLanding.landed(get_tree(), [_node(u, 0), _node(u, 1)])
	await get_tree().create_timer(0.3).timeout


## Presses `mode` on the selector; when the card asks, checks its strings and answers it ("Reset and switch" or "Keep").
## True when a card asked.
func _switch(mode: int, answer: String) -> bool:
	_main._on_movement_cap_pressed(mode)   # not awaited: it waits on the card
	await _runner.simulate_frames(2)
	var card := _card()
	if card == null:
		return false
	var labels := card.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text)
	assert_str(card.title).is_equal("Change movement mode?")
	assert_array(labels).contains([SWITCH_TEXT])
	assert_str(card.ok_button.text).is_equal("Reset and switch")
	assert_str(card.cancel_button.text).is_equal("Keep")
	(card.ok_button if answer == "Reset and switch" else card.cancel_button).pressed.emit()
	await _runner.simulate_frames(3)
	return true


## Step 33: after a 4" Advance move, Rush asks first; Keep leaves the models and the selector; "Reset and switch" puts the
## unit back with the O3 line and selects Rush; after a Rush move, Advance asks the same (the other direction).
func test_a_switch_after_a_move_asks_and_resets_in_both_directions() -> void:
	var u := _human("Rifles")
	var at := _poses(u)
	CoreActivation.open_session(_main, u)
	await _drag_unit(u, 4.0)
	var moved := _poses(u)
	assert_array(moved).override_failure_message("the drag did not move").is_not_equal(at)
	assert_bool(await _switch(ObjectManager.MovementCap.RUSH, "Keep")).override_failure_message("no card").is_true()
	assert_array(_poses(u)).override_failure_message("Keep moved the unit").is_equal(moved)
	assert_int(_cap()).override_failure_message("Keep switched").is_equal(ObjectManager.MovementCap.ADVANCE)
	assert_bool(await _switch(ObjectManager.MovementCap.RUSH, "Reset and switch")).is_true()
	assert_array(_poses(u)).override_failure_message("not back at the start").is_equal(at)
	assert_int(_cap()).is_equal(ObjectManager.MovementCap.RUSH)
	assert_int(_log_lines("Rifles is back at its start - movement mode is now Rush.").size()).is_equal(1)
	await _drag_unit(u, 4.0)
	assert_bool(await _switch(ObjectManager.MovementCap.ADVANCE, "Reset and switch")) \
		.override_failure_message("no card from Rush back to Advance").is_true()
	assert_array(_poses(u)).override_failure_message("not back at the start (Rush -> Advance)").is_equal(at)
	assert_int(_cap()).is_equal(ObjectManager.MovementCap.ADVANCE)
	assert_int(_log_lines("Rifles is back at its start - movement mode is now Advance.").size()).is_equal(1)


## Step 33: nothing moved -> a plain switch, no card and no line; a press during a drag is ignored (O11 (a)).
func test_a_switch_before_any_move_is_plain_and_a_press_during_a_drag_is_ignored() -> void:
	var u := _human("Rifles")
	CoreActivation.open_session(_main, u)
	_pick([_node(u, 0), _node(u, 1)])
	assert_bool(await _switch(ObjectManager.MovementCap.RUSH, "")).override_failure_message("a card before any move").is_false()
	assert_int(_cap()).is_equal(ObjectManager.MovementCap.RUSH)
	await _drag_unit(u, 4.0)
	_main.object_manager._is_dragging = true   # no frame runs while it is set: the press alone is under test
	_main._on_movement_cap_pressed(ObjectManager.MovementCap.ADVANCE)
	var asked := _card() != null   # a card is added before its answer is awaited
	_main.object_manager._is_dragging = false
	assert_bool(asked).override_failure_message("a card during a drag").is_false()
	assert_int(_cap()).override_failure_message("a press during a drag switched").is_equal(ObjectManager.MovementCap.RUSH)
	assert_array(_main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains("back at its start"))).is_empty()


## ---- Step 34 (N2 b): the core re-checks the drop, and the escape hatch ----

## `u`'s alive models `x_in` inches east of where they stand: a drop as the table hands it over (Enforce is read there).
func _shift(u: GameUnit, x_in: float) -> void:
	for m in u.get_alive_models():
		(m as ModelInstance).node.global_position.x += x_in * 0.0254


func _placed(u: GameUnit) -> Array:
	return (CoreActivation._sessions[u.unit_id]["transcript"] as Array).filter(func(e: Dictionary) -> bool:
		return str(e["t"]) == "placed")


## Enforce on: a 13" Advance drop is refused in the core's words (one log line, one toast); a 5" one passes and is the
## session's one placement. Enforce off, the escape hatch: the 13" drop passes with exactly one overrun line in the O3
## words, Advance and Rush alike.
func test_the_core_rechecks_a_drop_at_the_declared_mode() -> void:
	var was: bool = GraphicsSettings.enforce_movement_limit
	var u := _human("Rifles")
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	var home: Array = u.get_alive_models().map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	var back := func() -> void:
		for i in home.size():
			(u.get_alive_models()[i] as ModelInstance).node.global_position = home[i]
	GraphicsSettings.enforce_movement_limit = true
	var over := "Rifles: a model moved 13.0\" - the Advance allowance is 6.0\"."
	_shift(u, 13.0)
	assert_bool(_main.attacked_unit_drag_refused(u, 13.0)).override_failure_message("13\" Advance accepted").is_true()
	assert_int(_log_lines(over + " Drop refused.").size()).is_equal(1)
	assert_int(_toasts(over).size()).is_equal(1)
	back.call()
	_shift(u, 5.0)
	assert_bool(_main.attacked_unit_drag_refused(u, 5.0)).override_failure_message("5\" Advance refused").is_false()
	assert_int(_placed(u).size()).override_failure_message("the session's placement").is_equal(1)
	GraphicsSettings.enforce_movement_limit = false
	for mode in [[ObjectManager.MovementCap.ADVANCE, over],
			[ObjectManager.MovementCap.RUSH, "Rifles: a model moved 13.0\" - the Rush allowance is 12.0\"."]]:
		_main.object_manager.set_movement_cap(mode[0])
		back.call()
		_shift(u, 13.0)
		var lines_before := _log_lines(mode[1]).size()
		assert_bool(_main.attacked_unit_drag_refused(u, 13.0)).override_failure_message("the hatch refused").is_false()
		assert_int(_log_lines(mode[1]).size() - lines_before).override_failure_message(mode[1]).is_equal(1)
	GraphicsSettings.enforce_movement_limit = was


## Release pin (rules epoch 152; GF Core Rules v3.6.1 pp.1-2, Aircraft): at the live recorder epoch an Aircraft unit
## Advances its own 6" plus 30", so the core's recheck passes a 20" Advance drop it refuses for an ordinary unit.
func test_an_aircraft_advance_drop_gets_thirty_more_inches_at_the_live_epoch() -> void:
	var was: bool = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	var u := _human("Jets", ["Aircraft"])
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	_shift(u, 20.0)
	var refused: bool = _main.attacked_unit_drag_refused(u, 20.0)
	GraphicsSettings.enforce_movement_limit = was
	assert_bool(refused).override_failure_message("a 20\" Aircraft Advance was refused: %s" % str(_main.battle_log.entries().slice(-3))) \
		.is_false()
	assert_int(_placed(u).size()).override_failure_message("the session's placement").is_equal(1)


## Release pin (rules epoch 154; GF Core Rules v3.6.1 p.2, Aircraft: "cannot be charged and cannot engage in melee"): the
## table's melee gate (`CoreActivation.melee_verdict`, read by `_solo_validate_target`) asks the core with the recorder
## epoch. A unit in base contact with an Aircraft unit may engage it at 153; at the live epoch the core answers "aircraft".
func test_an_aircraft_cannot_be_engaged_in_melee_at_the_live_epoch() -> void:
	var jets := _human("Jets", ["Aircraft"])
	var foe := ParityTable._make_unit(_main, {"player": 2, "name": "Foe", "models": 2, "x_in": 1.0, "z_step_in": 1.2,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "gf", "faction_folder": "robot_legions", "rules": []},
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 2, "rules": []})
	var was := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 153
	var old := CoreActivation.melee_verdict(foe, jets)
	AiActRecorder.rules_epoch = was
	var live := CoreActivation.melee_verdict(foe, jets)
	assert_bool(bool(old["ok"])).override_failure_message("153 lets the foe engage: %s" % [old]).is_true()
	assert_str(str(live["reason"])).override_failure_message("the live epoch at %d: %s" % [was, live]).is_equal("aircraft")
	assert_bool(bool(live["ok"])).is_false()


## A refused drop snaps back through the drag's own restore: the other table gets one move batch with the drag's start
## positions (#2665's broadcast; this step adds none) and the refusal's log event.
func test_a_refused_drop_snaps_back_and_tells_the_other_table() -> void:
	var was: bool = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	var u := _human("Rifles")
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	var net := _recording_net()
	var om: Node3D = _main.object_manager
	var om_net: Node = om._network_manager
	om._network_manager = net   # the restore broadcast is the object manager's own
	var start: Array = []
	om._selected_objects.clear()
	for m in u.get_alive_models():
		var n: Node3D = (m as ModelInstance).node
		om._selected_objects.append(n)
		om._drag_start_positions[n] = n.global_position
		om._drag_start_rotations[n] = n.rotation.y
		start.append_array([int(n.get_meta("network_id")), n.global_position.x, n.global_position.y, n.global_position.z])
	om._drag_anchor_object = om._selected_objects[0]
	_shift(u, 13.0)
	assert_bool(om._snapback_off_turn_drag()).override_failure_message("the refused drop stayed").is_true()
	var batches: Array = net.sent.filter(func(f: Dictionary) -> bool: return f["m"] == "move_objects_batch_networked")
	var logs: Array = net.sent.filter(func(f: Dictionary) -> bool: return f["m"] == "sync_log_event")
	assert_array(batches.map(func(f: Dictionary) -> Array: return f["a"][0])).is_equal([start])
	assert_array(logs.map(func(f: Dictionary) -> String: return str(f["a"][1]))) \
		.is_equal(["Rifles: a model moved 13.0\" - the Advance allowance is 6.0\". Drop refused."])
	om._network_manager = om_net
	_end_session()   # the recording transport is not in the tree: free it inside the case (no orphan)
	om._drag_start_positions.clear()
	om._drag_start_rotations.clear()
	om._selected_objects.clear()
	GraphicsSettings.enforce_movement_limit = was


## Before Start a drop leaves no line, toast or session.
func test_a_drop_without_an_open_activation_is_as_today() -> void:
	var was: bool = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	var u := _human("Rifles")
	var over := "Rifles: a model moved 13.0\" - the Advance allowance is 6.0\"."
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)   # a declared mode: only the Start is missing
	_shift(u, 13.0)
	assert_bool(_main.attacked_unit_drag_refused(u, 13.0)).override_failure_message("not started").is_false()
	assert_bool(CoreActivation.session_open(u.unit_id)).is_false()
	assert_int(_log_lines(over).size()).is_equal(0)
	assert_int(_toasts(over).size()).is_equal(0)
	GraphicsSettings.enforce_movement_limit = was


## An open activation without its core is a defect, never a silent pass: reported (push_error) and the drop stands
## unchecked - no refusal line, no toast.
func test_an_open_activation_without_a_core_is_reported_and_the_drop_stands() -> void:
	var was: bool = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	var u := _human("Rifles")
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	var sc: SoloController = _main.solo_controller
	_main.solo_controller = null   # the core lives on the controller
	_shift(u, 13.0)
	var got := [null]
	await assert_error(func() -> void: got[0] = _main.attacked_unit_drag_refused(u, 13.0)) \
		.is_push_error("drop_refused: no core for Rifles's open activation - the drop is not checked")
	_main.solo_controller = sc
	assert_bool(got[0] == false).override_failure_message("the drop was %s" % [got[0]]).is_true()
	assert_int(_log_lines("Rifles: a model moved 13.0\" - the Advance allowance is 6.0\".").size()).is_equal(0)
	GraphicsSettings.enforce_movement_limit = was


## ---- step 35: Cancel and the first-die latch (O9, O14 (1b), O15 (3)) ----

const CANCEL_LINE := "Rifles cancelled its activation - back at its start."


func _frames(net: FakeNet, method: String) -> Array:
	return net.sent.filter(func(f: Dictionary) -> bool: return f["m"] == method).map(func(f: Dictionary) -> Array: return f["a"])


func _sorted_col(frames: Array, col: int) -> Array:
	var out: Array = frames.map(func(a: Array) -> int: return int(a[col]))
	out.sort()
	return out


## Step 35: after two drags (two drop ids) a Cancel puts every model back, erases the chalk and the ledger, gives
## moved_round back, does NOT activate the unit and closes the session; the core's sentence is the only log line; the other
## table gets one move and one rotation per model, one trails-undo per drop id, that one log event, and no activation frame.
func test_a_cancel_puts_the_unit_back_and_says_only_the_cores_sentence() -> void:
	var u := _human("Rifles")
	u.unit_properties["moved_round"] = 0   # moved last round: the cancel must give back 0, not erase it
	var at := _poses(u)
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	await _drag_unit(u, 2.0)
	await _drag_unit(u, 2.0)
	var drops: Array = []
	for e in _main.move_trails.ledger.entries_for_unit(u.unit_id):
		if not drops.has(int(e["drop_id"])):
			drops.append(int(e["drop_id"]))
	drops.sort()
	assert_int(drops.size()).override_failure_message("drops: %s" % [drops]).is_equal(2)
	assert_array(_poses(u)).override_failure_message("the drags did not move").is_not_equal(at)
	var lines_before: int = _main.battle_log.entries().size()
	var net := _recording_net()
	CoreActivation.cancel(_main, u)
	assert_array(_poses(u)).override_failure_message("not back at the start").is_equal(at)
	assert_array(_main.move_trails.ledger.entries_for_unit(u.unit_id)).override_failure_message("ledger left").is_empty()
	assert_array(_main.move_trails._trails.filter(func(r: Dictionary) -> bool: return str(r["unit"]) == u.unit_id)) \
		.override_failure_message("chalk left").is_empty()
	assert_int(int(u.unit_properties.get("moved_round", -1))).override_failure_message("moved_round").is_equal(0)
	assert_bool(u.is_activated).override_failure_message("a cancel activated the unit").is_false()
	assert_bool(CoreActivation.session_open(u.unit_id)).override_failure_message("the session stays open").is_false()
	assert_int(_main.battle_log.entries().size() - lines_before).override_failure_message("lines: %s" % [_main.battle_log.entries()]).is_equal(1)
	assert_array(_log_lines(CANCEL_LINE)).has_size(1)
	assert_array(_sorted_col(_frames(net, "move_object_networked"), 0)).override_failure_message("moves: %s" % [net.sent]).is_equal([901, 902])
	assert_array(_sorted_col(_frames(net, "rotate_object_networked"), 0)).override_failure_message("rotations: %s" % [net.sent]).is_equal([901, 902])
	assert_array(_sorted_col(_frames(net, "sync_move_trails_undo"), 2)).override_failure_message("trails undo: %s" % [net.sent]).is_equal(drops)
	assert_array(_frames(net, "sync_log_event").filter(func(a: Array) -> bool: return a[1] == CANCEL_LINE)).has_size(1)
	assert_array(_frames(net, "sync_unit_activation")).override_failure_message("an activation frame: %s" % [net.sent]).is_empty()
	_end_session()


## Step 35 (step 37's journal): a Cancel also gives back a one-time effect the activation spent, with its line.
func test_a_cancel_gives_back_a_spent_one_time_effect() -> void:
	var u := _human("Rifles")
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	_main._sync_unit_property(u, "speed_feat_used_speed_feat", true)
	CoreActivation.cancel(_main, u)
	assert_bool(u.unit_properties.has("speed_feat_used_speed_feat")).override_failure_message("the latch stays").is_false()
	assert_array(_unspent_lines()).is_equal(["Rifles: Speed Feat is unspent again."])
	assert_array(_log_lines(CANCEL_LINE)).has_size(1)


## Step 35 (O9): the first die of a roll this table throws takes the Cancel away - a real roll_started, and a scripted tray
## roll even while the other table's dice are still showing (roll_started then reads as remote) - but a roll the OTHER table
## threw (_is_showing_remote_roll) does not; a Cancel after the latch changes nothing.
func test_the_first_die_takes_the_cancel_away_but_a_remote_roll_does_not() -> void:
	var u := _human("Rifles")
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	assert_bool(CoreActivation.can_cancel(u.unit_id)).is_true()
	_main._is_showing_remote_roll = true   # show_faces sets it before roll_started fires
	_main.dice_roller_control.roll_started.emit()
	_main._is_showing_remote_roll = false
	assert_bool(CoreActivation.can_cancel(u.unit_id)).override_failure_message("a remote roll took the Cancel away").is_true()
	SoloHarness.instant(_main)
	_main._is_showing_remote_roll = true   # the other table's dice are still on the tray: the hook in roll_started skips
	await _main._solo_tray_roll(1, 4, "You")
	assert_bool(CoreActivation.can_cancel(u.unit_id)).override_failure_message("a tray roll left the Cancel").is_false()
	await _drag_unit(u, 2.0)
	var moved := _poses(u)
	var lines: int = _main.battle_log.entries().size()
	CoreActivation.cancel(_main, u)
	assert_array(_poses(u)).override_failure_message("a late cancel moved the unit").is_equal(moved)
	assert_bool(CoreActivation.session_open(u.unit_id)).override_failure_message("a late cancel closed the session").is_true()
	assert_int(_main.battle_log.entries().size()).override_failure_message("a late cancel wrote a line").is_equal(lines)
	var v := _human("Bravo")
	assert_bool(CoreActivation.open_session(_main, v)).is_true()
	_main.dice_roller_control.roll_started.emit()
	assert_bool(CoreActivation.can_cancel(v.unit_id)).override_failure_message("roll_started left the Cancel").is_false()


## ---- Step 66 (MOVE_GAPS 5): the drop re-check sends the activation's walked paths ----

## One real drag of every model of `u` by (dx, dz) inches: ObjectManager's own pickup, cursor move and drop.
func _drag_by(u: GameUnit, dx_in: float, dz_in: float) -> void:
	var om: Node3D = _main.object_manager
	om._selected_objects.assign(u.get_alive_models().map(func(m: ModelInstance) -> Node3D: return m.node))
	var from: Vector3 = _node(u, 0).global_position
	om._start_dragging(_screen(from.x, from.z))
	om._update_drag(_screen(from.x + dx_in * 0.0254, from.z + dz_in * 0.0254))
	await _runner.simulate_frames(1)
	om._stop_dragging()
	await _runner.simulate_frames(2)


func _lines_of(text_part: String) -> Array:
	return _main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains(text_part))


## Two drops of 4" (east, then north), each inside the 6" Advance allowance: the walk adds up to 8.0". The second drop is
## refused in the core's words (one line), the models snap back to where the FIRST drop ended, and nothing of the refused
## drag is recorded. Its chord from the activation's start (5.66") would have passed.
func test_the_second_drop_is_checked_on_the_whole_walk_not_its_chord() -> void:
	var was: bool = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	var u := _human("Rifles")
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	var home := _xz(_node(u, 0).global_position)
	await _drag_by(u, 4.0, 0.0)
	var first := _xz(_node(u, 0).global_position)
	assert_float(first.distance_to(home + Vector2(4.0 * 0.0254, 0.0))).override_failure_message("drop 1: %s" % [_lines_of("")]) \
		.is_less(0.01)   # a real cursor: the screen's pixels round the 4" to a few millimetres
	assert_int(_main.move_trails.ledger.entries_for_unit(u.unit_id).size()).is_equal(2)
	await _drag_by(u, 0.0, 4.0)
	var refusals: Array = _lines_of("Rifles: a model moved ").filter(func(e: Dictionary) -> bool:
		return str(e["text"]).ends_with(" - the Advance allowance is 6.0\". Drop refused."))   # 8" +- the cursor's pixels
	assert_int(refusals.size()).override_failure_message("the 8\" walk was not refused: %s" % [_lines_of("Rifles")]).is_equal(1)
	assert_float(_xz(_node(u, 0).global_position).distance_to(first)).override_failure_message("not back at the first drop") \
		.is_less(0.001)
	assert_int(_main.move_trails.ledger.entries_for_unit(u.unit_id).size()).override_failure_message("a refused drag recorded") \
		.is_equal(2)
	GraphicsSettings.enforce_movement_limit = was


## One straight drop of 5.9" inside the allowance passes; the session's one placement carries every model's path.
func test_one_straight_drop_inside_the_allowance_is_accepted_with_its_paths() -> void:
	var was: bool = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	var u := _human("Rifles")
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	var home := _xz(_node(u, 0).global_position)
	await _drag_by(u, 5.9, 0.0)
	assert_float(_xz(_node(u, 0).global_position).distance_to(home)).override_failure_message("the 5.9\" drop was refused") \
		.is_greater(0.14)
	var placed: Array = (CoreActivation._sessions[u.unit_id]["transcript"] as Array).filter(func(e: Dictionary) -> bool:
		return str(e["t"]) == "placed")
	assert_int(placed.size()).is_equal(1)
	var trails: Array = placed[0]["trails"]
	assert_int(trails.size()).is_equal(2)
	for t: PackedVector2Array in trails:
		assert_int(t.size()).override_failure_message("a model without its path: %s" % [trails]).is_greater_equal(2)
	var path: PackedVector2Array = trails[0]
	assert_bool(not path.is_empty() and path[0].distance_to(home) < 0.0001).override_failure_message("path start: %s" % [path]).is_true()
	GraphicsSettings.enforce_movement_limit = was


## A walk that predates the Start is not this activation's: 10" out and back to the start, written to the ledger BEFORE the
## Start, adds nothing to the first drop of 1".
func test_a_walk_before_the_start_is_not_counted() -> void:
	var was: bool = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	var u := _human("Rifles")
	for i in 2:
		var at := _xz(_node(u, i).global_position)
		_main.move_trails.ledger.record(1, u.unit_id, u.get_name(), 901 + i,
			PackedVector2Array([at, at + Vector2(5.0 * 0.0254, 0.0), at]), 1)
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	var home := _xz(_node(u, 0).global_position)
	await _drag_by(u, 1.0, 0.0)
	assert_float(_xz(_node(u, 0).global_position).distance_to(home)).override_failure_message("a walk before the Start was counted: %s" \
		% [_lines_of("Rifles")]).is_greater(0.02)
	GraphicsSettings.enforce_movement_limit = was


## A path the ledger cannot vouch for is not sent: the models were moved 1" by something the ledger never saw (the path of
## the next drag starts 1" from where the core captured them), so the drop is checked by its chord and passes - not
## refused for a trail that does not match.
func test_a_path_that_breaks_from_the_capture_is_checked_by_its_chord() -> void:
	var was: bool = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	var u := _human("Rifles")
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	var home := _xz(_node(u, 0).global_position)
	_shift(u, 1.0)
	await _drag_by(u, 2.0, 0.0)
	assert_float(_xz(_node(u, 0).global_position).distance_to(home)).override_failure_message("refused: %s" % [_lines_of("Rifles")]) \
		.is_greater(0.07)
	assert_int(_lines_of("trail does not match").size()).is_equal(0)
	GraphicsSettings.enforce_movement_limit = was


## ---- Step 38 (O15 (1)): the human attack door ----

## Slot 1's "Rifles" (10 models, Rifle 24" A1, a human's) and slot 2's "Def" (5 models, the AI's) 12" away; batch tray.
func _shot_units() -> Array:
	SoloHarness.start(_main, [2])
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)
	var side := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
		"faction_folder": "robot_legions", "rules": []}
	var att := ParityTable._make_unit(_main, side.merged({"player": 1, "name": "Rifles", "models": 10, "x_in": 0.0}),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 10, "rules": []})
	var foe := ParityTable._make_unit(_main, side.merged({"player": 2, "name": "Def", "models": 5, "x_in": 12.0}),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []})   # a plain target needs a profile
	for i in att.models.size():
		(att.models[i] as ModelInstance).node.set_meta("network_id", 901 + i)
		(att.models[i] as ModelInstance).node.set_meta("model_instance", att.models[i])
	return [att, foe]


## The shooter's Start with `mode` declared, and `moved_in` inches of move (0 = none) through the drop door.
func _started(att: GameUnit, mode: int, moved_in: float) -> void:
	assert_bool(CoreActivation.open_session(_main, att)).is_true()
	_main.object_manager.set_movement_cap(mode)
	if moved_in > 0.0:
		_shift(att, moved_in)
		assert_bool(_main.attacked_unit_drag_refused(att, moved_in)).override_failure_message("the move was refused").is_false()


## One shot through `human_shoot` on a fresh fixture: the door's answer, the target's survivors, the dice thrown, whether
## the tray's rng moved, the session, `last_target`.
func _volley(seed_value: int, mode: int, moved_in: float, started := true) -> Dictionary:
	var units := _shot_units()
	var att: GameUnit = units[0]
	var foe: GameUnit = units[1]
	CoreActivation.last_target = null
	if started:
		_started(att, mode, moved_in)
	_main.seed_tray_rng(seed_value)
	var rng_before: int = _main._tray_rng.state
	var throws := [0]
	var taken: bool = await CoreActivation.human_shoot(_main, att, foe, func(_k: String, _i: int) -> void: throws[0] += 1)
	var out := {"taken": taken, "alive": foe.get_alive_count(), "throws": throws[0],
		"rolled": _main._tray_rng.state != rng_before, "session": CoreActivation.session_open(att.unit_id),
		"target": CoreActivation.last_target == foe}
	CoreActivation.close_session(_main, att.unit_id)
	_clear(units)
	return out


## Advance declared and 4" moved, shoot: the volley is the core's - taken, dice thrown, the target loses models over a
## few seeds, `last_target` noted (step 50). The session stays open: the door's toggle ends the activation (see below).
func test_a_human_shot_goes_through_the_core_and_notes_its_target(timeout := 240000) -> void:
	var lost := 0
	for s in 6:
		var v: Dictionary = await _volley(s, ObjectManager.MovementCap.ADVANCE, 4.0)
		assert_bool(bool(v["taken"])).override_failure_message("seed %d: %s" % [s, v]).is_true()
		assert_int(int(v["throws"])).override_failure_message("seed %d: %s" % [s, v]).is_greater(0)
		assert_bool(bool(v["session"])).override_failure_message("seed %d: the session closed before the toggle" % s).is_true()
		assert_bool(bool(v["target"])).override_failure_message("seed %d: last_target" % s).is_true()
		lost += 5 - int(v["alive"])
	assert_int(lost).override_failure_message("no seed hurt the target").is_greater(0)


## Nothing moved: the declared Advance is a Hold for the core, so the volley is step 11's Hold volley for the same seed.
func test_a_shot_without_a_move_equals_the_hold_volley_of_the_same_seed(timeout := 240000) -> void:
	for s in 6:
		var v: Dictionary = await _volley(s, ObjectManager.MovementCap.ADVANCE, 0.0)
		var units := _shot_units()
		var h := CoreActivation.capture(_main)
		_main.seed_tray_rng(s)
		var throws := [0]
		var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": (units[1] as GameUnit).unit_id}]
		await CoreActivation.drive(_main, h, units[0], t, false, func(_k: String, _i: int) -> void: throws[0] += 1)
		assert_int(int(v["alive"])).override_failure_message("seed %d: alive" % s).is_equal((units[1] as GameUnit).get_alive_count())
		assert_int(int(v["throws"])).override_failure_message("seed %d: throws" % s).is_equal(throws[0])
		_clear(units)


## Rush declared and 9" moved: the core refuses the shot in the O3 words (one line, one toast), nothing is thrown, the
## target is untouched and the session stays open.
func test_a_rushed_shot_is_refused_with_the_o3_sentence_and_nothing_rolls(timeout := 120000) -> void:
	var v: Dictionary = await _volley(3, ObjectManager.MovementCap.RUSH, 9.0)
	var sentence := "Rifles rushed this activation - it cannot shoot."
	assert_bool(bool(v["taken"])).is_true()
	assert_int(int(v["throws"])).override_failure_message("dice were thrown: %s" % v).is_equal(0)
	assert_bool(bool(v["rolled"])).override_failure_message("the tray's rng moved").is_false()
	assert_int(int(v["alive"])).is_equal(5)
	assert_bool(bool(v["session"])).override_failure_message("the session closed").is_true()
	assert_bool(bool(v["target"])).override_failure_message("last_target set by a refused shot").is_false()
	assert_int(_log_lines(sentence).size()).is_equal(1)
	assert_int(_toasts(sentence).size()).is_equal(1)


## A shot without a Start: "Activate <Unit> first." (O15 (1)), nothing rolls.
func test_a_shot_without_an_open_activation_is_refused(timeout := 120000) -> void:
	var v: Dictionary = await _volley(3, ObjectManager.MovementCap.ADVANCE, 0.0, false)
	assert_bool(bool(v["taken"])).is_true()
	assert_int(int(v["throws"])).is_equal(0)
	assert_bool(bool(v["rolled"])).override_failure_message("the tray's rng moved").is_false()
	assert_int(int(v["alive"])).is_equal(5)
	assert_int(_log_lines("Activate Rifles first.").size()).is_equal(1)
	assert_int(_toasts("Activate Rifles first.").size()).is_equal(1)


## A target with a denied test rule stays outside the human shooting slice (H-30).
func test_a_special_target_leaves_the_shot_unresolved() -> void:
	var units := _shot_units()
	var att: GameUnit = units[0]
	var foe: GameUnit = units[1]
	_started(att, ObjectManager.MovementCap.ADVANCE, 0.0)
	SlicePin.deny(foe)
	assert_bool(await CoreActivation.human_shoot(_main, att, foe)).override_failure_message("a special target").is_false()
	assert_int(_log_lines("Activate Rifles first.").size()).is_equal(0)
	assert_bool(CoreActivation.session_open(att.unit_id)).is_true()


## The window door: a core volley ends the activation as every attack does (the table's `shot_round`, the unit activated),
## and only then is the session gone - closed before, the toggle would start a new activation instead of ending this one.
func test_the_attack_door_completes_a_core_volley_and_not_a_refused_one(timeout := 240000) -> void:
	var units := _shot_units()
	var att: GameUnit = units[0]
	RoundHarness.hold_ai_reply_from(_main, _main.radial_menu_controller.activation_committed)   # the next shot is the player's too
	var ended := {}   # count the activations' ends
	_main.radial_menu_controller.unit_activated.connect(func(u: GameUnit) -> void: ended[u.unit_id] = int(ended.get(u.unit_id, 0)) + 1)
	_started(att, ObjectManager.MovementCap.ADVANCE, 4.0)
	_main.seed_tray_rng(3)
	await _main._run_human_attack(att, units[1], false)
	assert_int(int(att.unit_properties.get("shot_round", -1))).override_failure_message("the volley did not complete").is_equal(1)
	assert_int(int(ended.get(att.unit_id, 0))).override_failure_message("the volley did not end the activation once").is_equal(1)
	assert_bool(CoreActivation.session_open(att.unit_id)).override_failure_message("the session outlived the activation").is_false()
	_clear(units)
	SoloHarness.hold_ai_reply(_main, false)
	# A refused shot is no shot: the activation stays open and uncompleted (no shot_round, not activated).
	units = _shot_units()
	att = units[0]
	_started(att, ObjectManager.MovementCap.RUSH, 9.0)
	await _main._run_human_attack(att, units[1], false)
	assert_bool(att.unit_properties.has("shot_round")).override_failure_message("a refused shot was stamped as a shot").is_false()
	assert_int(int(ended.get(att.unit_id, 0))).override_failure_message("a refused shot ended the activation").is_equal(1)
	assert_bool(CoreActivation.session_open(att.unit_id)).is_true()
	assert_int(_log_lines("Rifles rushed this activation - it cannot shoot.").size()).is_equal(1)


## A refusal leaves the session's transcript as it was: after the Rush refusal the player picks Advance, and the core
## answers THIS intent (the 9" move is over the Advance allowance), not a second intent in one transcript.
func test_a_refused_shot_leaves_the_sessions_transcript_as_it_was(timeout := 120000) -> void:
	var was: bool = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	var units := _shot_units()
	var att: GameUnit = units[0]
	_started(att, ObjectManager.MovementCap.RUSH, 9.0)
	var rushed := "Rifles rushed this activation - it cannot shoot."
	var over := "Rifles: a model moved 9.0\" - the Advance allowance is 6.0\"."
	assert_bool(await CoreActivation.human_shoot(_main, att, units[1])).is_true()
	assert_int(_log_lines(rushed).size()).override_failure_message("the Rush shot was not refused").is_equal(1)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	assert_bool(await CoreActivation.human_shoot(_main, att, units[1])).is_true()
	assert_int(_log_lines(over).size()).override_failure_message("the second try was not answered as its own intent: %s" \
		% [_main.battle_log.entries().slice(-3)]).is_equal(1)
	assert_int(_log_lines(rushed).size()).is_equal(1)
	assert_bool(CoreActivation.last_target == null).is_true()
	CoreActivation.close_session(_main, att.unit_id)
	_clear(units)
	GraphicsSettings.enforce_movement_limit = was


## ---- the move after a melee is a movement of its own (Consolidation Moves, GF / AoF Advanced Rules v3.5.1) ----

## A plain enemy unit `x_in` east (the melee's other side; the consolidation reads only whether it still stands).
func _enemy(x_in: float) -> GameUnit:
	return ParityTable._make_unit(_main, {"player": 2, "name": "Foes", "models": 2, "x_in": x_in, "z_step_in": 1.2,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "gf", "faction_folder": "robot_legions", "rules": []}, {})


func _allowance_lines() -> Array:
	return _main.battle_log.entries().map(func(e: Dictionary) -> String: return str(e["text"])) \
		.filter(func(t: String) -> bool: return t.contains("allowance is"))


## A Rush pressed on the selector BEFORE the unit's Start is the player's declaration: the Start keeps it and a 10" drag
## is accepted. RED before the fix: the Start reset the selector to Advance and the core refused the drag in the
## Advance allowance's words ("a model moved 10.0\" - the Advance allowance is 6.0\".").
func test_a_rush_picked_before_the_start_stays_and_a_10_inch_drag_is_accepted() -> void:
	var was: bool = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	var u := _human("Rifles")
	var at := _poses(u)
	_pick([_node(u, 0), _node(u, 1)])
	assert_int(_cap()).override_failure_message("the selector does not start on Advance").is_equal(ObjectManager.MovementCap.ADVANCE)
	assert_bool(await _switch(ObjectManager.MovementCap.RUSH, "")).override_failure_message("a card before the Start").is_false()
	assert_bool(await _main.core_activation_start(u)).override_failure_message("no Start").is_true()
	assert_int(_cap()).override_failure_message("the Start reset the player's Rush").is_equal(ObjectManager.MovementCap.RUSH)
	await _drag_unit(u, 10.0)
	var refused: Array = _main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains("allowance is"))
	assert_array(refused).override_failure_message("the 10\" Rush drag was refused: %s" % [refused]).is_empty()
	assert_array(_poses(u)).override_failure_message("the 10\" Rush drag did not move").is_not_equal(at)
	GraphicsSettings.enforce_movement_limit = was


## A Rush pressed for ANOTHER unit is not this unit's declaration: its Start still sets Advance (step 31), and so does the
## next activation of the unit the Rush was pressed for.
func test_a_rush_picked_for_another_unit_or_an_ended_activation_does_not_carry() -> void:
	var u := _human("Rifles")
	var v := _human("Guards")
	_pick([_node(v, 0), _node(v, 1)])
	await _switch(ObjectManager.MovementCap.RUSH, "")
	_pick([_node(u, 0), _node(u, 1)])
	assert_bool(await _main.core_activation_start(u)).is_true()
	assert_int(_cap()).override_failure_message("another unit's Rush carried over").is_equal(ObjectManager.MovementCap.ADVANCE)
	await _switch(ObjectManager.MovementCap.RUSH, "")
	CoreActivation.close_session(_main, u.unit_id)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.RUSH)   # the selector as the ended activation left it
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	assert_int(_cap()).override_failure_message("the ended activation's Rush carried over").is_equal(ObjectManager.MovementCap.ADVANCE)


## ---- ticket 12 (DRAG-BAND-DIFFICULT): the drag band asks the core's Difficult test ----

## Paints FOREST (Difficult) on the cells x 3..6", z -6..6"; returns what it overwrote.
func _paint_forest_strip() -> Dictionary:
	var o: Node3D = _main.terrain_overlay
	var saved := {}
	for xi in range(7):
		for zi in range(25):
			var key: Vector2i = o.world_to_cell(Vector3((3.25 + 0.4 * xi) * 0.0254, 0.0, (-6.0 + 0.5 * zi) * 0.0254))
			if not saved.has(key):
				saved[key] = {"had": o.grid_cells.has(key), "value": int(o.grid_cells.get(key, 0))}
			o.grid_cells[key] = o.TerrainType.FOREST
	return saved


func _unpaint(saved: Dictionary) -> void:
	var o: Node3D = _main.terrain_overlay
	for key in saved:
		if bool(saved[key]["had"]):
			o.grid_cells[key] = int(saved[key]["value"])
		else:
			o.grid_cells.erase(key)


## A real drag of the one model `n`, `inches` along `dir` in half-inch cursor steps, then dropped and landed. Returns
## [the strict band (inches) the drag ended on, how far the model got before the drop].
func _drag_model(n: Node3D, dir: Vector2, inches: float) -> Array:
	var om: Node3D = _main.object_manager
	n.add_to_group("miniature")   # as a spawned model is: the strict band reads its anchor from the group
	_pick([n])
	var from := _xz(n.global_position)
	om._start_dragging(_screen(from.x, from.y))
	for i in range(1, int(inches * 2.0) + 1):
		var p := from + dir * (0.5 * float(i) * 0.0254)
		om._update_drag(_screen(p.x, p.y))
	await _runner.simulate_frames(1)
	var cap: float = om._strict_cap_meters if GraphicsSettings.enforce_movement_limit else om._movement_cap_meters
	var got := [cap / 0.0254, _xz(n.global_position).distance_to(from) / 0.0254]
	om._stop_dragging()
	await _runner.simulate_frames(3)
	await get_tree().create_timer(0.3).timeout
	return got


func _check_second_pickup(strict: bool) -> void:
	var was: bool = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = strict
	var u := _human("Rifles")
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	var n := _node(u, 0)
	var first := await _drag_model(n, Vector2.RIGHT, 4.0)
	var second := await _drag_model(n, Vector2.DOWN, 4.0)
	var third := await _drag_model(n, Vector2.RIGHT, 1.0)
	GraphicsSettings.enforce_movement_limit = was
	assert_float(float(first[1])).is_equal_approx(4.0, 0.05)
	assert_float(float(second[0])).is_equal_approx(2.0, 0.05)
	assert_float(float(second[1])).is_equal_approx(2.0, 0.05)
	assert_float(float(third[1])).is_equal_approx(0.0, 0.01)
	assert_array(_lines_of("Rifles: a model moved ")).is_empty()


func test_strict_second_pickup_spends_only_the_remaining_advance() -> void:
	await _check_second_pickup(true)


func test_soft_second_pickup_spends_only_the_remaining_advance() -> void:
	await _check_second_pickup(false)


## GF 3.6.1 p.1, Difficult Terrain. Without a drop verdict the strict drag samples
## the forest itself. The same strip must leave a free-play drag alone.
func _rush_without_session(strict: bool, forest: bool) -> void:
	var was: bool = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = strict
	var saved := _paint_forest_strip()
	var u := _human("Rifles")
	_main.solo_ai_slots = {}
	assert_float(_main.core_drag_difficult(u, {})).is_equal(-1.0)
	var n := _node(u)
	var start := _xz(n.global_position)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.RUSH)
	var dir := Vector2.RIGHT if forest else Vector2.LEFT
	var got := await _drag_model(n, dir, 10.0)
	_unpaint(saved)
	GraphicsSettings.enforce_movement_limit = was
	var limited := strict and forest
	assert_float(float(got[0])).is_equal_approx(6.0 if limited else 12.0, 0.05)
	assert_float(float(got[1])).is_equal_approx(6.0 if limited else 10.0, 0.05)
	var end := start + dir * (6.0 if limited else 10.0) * 0.0254
	assert_float(_xz(n.global_position).distance_to(end)).is_less(0.002)


func test_strict_rush_without_session_crosses_forest() -> void:
	await _rush_without_session(true, true)


func test_strict_rush_without_session_over_clear_ground() -> void:
	await _rush_without_session(true, false)


func test_free_play_rush_without_session_crosses_forest() -> void:
	await _rush_without_session(false, true)


func test_free_play_spends_the_selected_allowance_across_pickups() -> void:
	var was: bool = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = false
	var u := _human("Rifles")
	_main.solo_ai_slots = {}
	assert_bool(CoreActivation.applies(_main)).is_false()
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	await _drag_model(_node(u), Vector2.RIGHT, 4.0)
	var second := await _drag_model(_node(u), Vector2.UP, 4.0)
	GraphicsSettings.enforce_movement_limit = was
	assert_float(float(second[0])).is_equal_approx(2.0, 0.05)
	assert_float(float(second[1])).is_equal_approx(2.0, 0.05)


func test_a_bent_drop_within_the_soft_radius_stops_at_the_path_limit() -> void:
	var was: bool = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = false
	var u := _human("Rifles")
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	var n := _node(u)
	n.add_to_group("miniature")
	_pick([n])
	var om: Node3D = _main.object_manager
	om.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	var from := _xz(n.global_position)
	var to := from + Vector2(4, 4) * 0.0254
	om._start_dragging(_screen(from.x, from.y))
	om._update_drag(_screen(to.x, from.y))
	om._update_drag(_screen(to.x, to.y))
	await _runner.simulate_frames(1)
	om._stop_dragging()
	await _runner.simulate_frames(2)
	GraphicsSettings.enforce_movement_limit = was
	assert_float(_xz(n.global_position).distance_to(from + Vector2(4, 2) * 0.0254)).is_less(0.001)
	assert_array(_lines_of("Rifles: a model moved ")).is_empty()


## The 3" + 2" turn ends inside the remaining 4" radius, but its last inch is over budget.
func test_bent_pickup_spends_the_remaining_path(strict: bool, count: int, whole: bool, mode: int,
		test_parameters := [
			[true, 1, false, ObjectManager.MovementCap.ADVANCE], [false, 1, false, ObjectManager.MovementCap.ADVANCE],
			[true, 2, false, ObjectManager.MovementCap.ADVANCE], [false, 2, false, ObjectManager.MovementCap.ADVANCE],
			[true, 2, true, ObjectManager.MovementCap.ADVANCE], [false, 2, true, ObjectManager.MovementCap.ADVANCE],
			[true, 2, true, ObjectManager.MovementCap.RUSH], [false, 2, true, ObjectManager.MovementCap.RUSH],
			[true, 2, false, ObjectManager.MovementCap.CHARGE], [false, 2, false, ObjectManager.MovementCap.CHARGE]]) -> void:
	var was: bool = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = strict
	var u := _human("Rifles", [], count)
	var n := _node(u)
	var selection := [n]
	for i in u.models.size():
		_node(u, i).add_to_group("miniature")
		if whole and i > 0:
			selection.append(_node(u, i))
	_pick(selection)
	assert_bool(await _main.core_activation_start(u)).is_true()
	var om: Node3D = _main.object_manager
	om.set_movement_cap(mode)
	var limit := 6.0 if mode == ObjectManager.MovementCap.ADVANCE else 12.0
	var first := await _drag_model(n, Vector2.RIGHT, limit - 4.0)
	_pick(selection)
	var from := _xz(n.global_position)
	var to := from + Vector2(3, -2) * 0.0254
	om._start_dragging(_screen(from.x, from.y))
	om._update_drag(_screen(to.x, from.y))
	om._update_drag(_screen(to.x, to.y))
	await _runner.simulate_frames(1)
	var end := _xz(n.global_position)
	om._stop_dragging()
	await _runner.simulate_frames(3)
	await get_tree().create_timer(0.3).timeout
	var third := await _drag_model(n, Vector2.RIGHT, 1.0)
	GraphicsSettings.enforce_movement_limit = was
	assert_float(float(first[1])).is_equal_approx(limit - 4.0, 0.05)
	assert_float(end.distance_to(from + Vector2(3, -1) * 0.0254)).is_less(0.001)
	var paths := CoreActivation.pickup_paths(_main, u)
	assert_float(MoveLedger.length_inches(paths[n])).is_equal_approx(limit, 0.05)
	if whole:
		assert_float(MoveLedger.length_inches(paths[selection[1]])).is_equal_approx(4.0, 0.05)
	assert_float(float(third[1])).is_equal_approx(0.0, 0.01)


## GF v3.5.1 p.11 (any model in or through Difficult terrain holds the whole unit's move to 6"): Rush declared, Enforce on.
## Model 1 walks 4" into the forest (accepted); model 2 then drags 10" across open ground - its band is 6", where the
## core's drop check caps it, not 12" (it used to show 12" and the drop was refused).
func test_a_unit_mate_in_difficult_terrain_shrinks_the_drag_band_to_six_inches() -> void:
	var was: bool = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	var saved := _paint_forest_strip()
	var u := _human("Rifles")
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.RUSH)
	var first: Array = await _drag_model(_node(u, 0), Vector2(1, 0), 4.0)
	assert_float(float(first[1])).override_failure_message("into the forest: %s" % [first]).is_equal_approx(4.0, 0.05)
	assert_int(_placed(u).size()).override_failure_message("the 4\" drop into the forest was refused").is_equal(1)
	var second: Array = await _drag_model(_node(u, 1), Vector2(-1, 0), 10.0)
	assert_float(float(second[0])).override_failure_message("band after a unit-mate entered Difficult: %s" % [second]) \
		.is_equal_approx(6.0, 0.01)
	assert_float(float(second[1])).override_failure_message("open-ground drag: %s" % [second]).is_equal_approx(6.0, 0.05)
	assert_float(_xz(_node(u, 1).global_position).x / 0.0254).override_failure_message("the 6\" drop was refused") \
		.is_equal_approx(-6.0, 0.05)
	var again := await _drag_model(_node(u, 0), Vector2.DOWN, 4.0)
	assert_float(float(again[0])).is_equal_approx(2.0, 0.05)
	assert_float(float(again[1])).is_equal_approx(2.0, 0.05)
	_unpaint(saved)
	GraphicsSettings.enforce_movement_limit = was


func test_soft_rush_entering_difficult_after_a_pickup_uses_the_reduced_radius() -> void:
	var was: bool = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = false
	var saved := _paint_forest_strip()
	var u := _human("Rifles")
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.RUSH)
	var first := await _drag_model(_node(u), Vector2.UP, 1.0)   # away from the second model
	var second := await _drag_model(_node(u), Vector2.RIGHT, 8.0)
	_unpaint(saved)
	GraphicsSettings.enforce_movement_limit = was
	assert_float(float(first[1])).is_equal_approx(1.0, 0.05)
	assert_float(float(second[0])).is_equal_approx(5.0, 0.05)
	assert_float(float(second[1])).is_equal_approx(5.0, 0.05)
	assert_array(_lines_of("Rifles: a model moved ")).is_empty()


## The same Rush in open ground (the forest strip far behind): the band stays 12" and a 10" drag lands.
func test_a_rush_in_open_ground_keeps_the_twelve_inch_band() -> void:
	var was: bool = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	var saved := _paint_forest_strip()
	var u := _human("Rifles")
	assert_bool(CoreActivation.open_session(_main, u)).is_true()
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.RUSH)
	var got: Array = await _drag_model(_node(u, 1), Vector2(-1, 0), 10.0)
	assert_float(float(got[0])).override_failure_message("open-ground band: %s" % [got]).is_equal_approx(12.0, 0.01)
	assert_float(float(got[1])).override_failure_message("open-ground drag: %s" % [got]).is_equal_approx(10.0, 0.05)
	assert_float(_xz(_node(u, 1).global_position).x / 0.0254).override_failure_message("the 10\" drop was refused") \
		.is_equal_approx(-10.0, 0.05)
	_unpaint(saved)
	GraphicsSettings.enforce_movement_limit = was
