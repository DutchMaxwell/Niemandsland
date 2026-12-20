extends GdUnitTestSuite
## EPOCH_130_SPEED_FEAT_FAMILY on the table. The table names the seats people play (`CoreActivation.capture` ->
## `NmlCore.set_human_seats`), so a human unit nobody spent the Speed Feat for moves the printed band in the endgame and
## the core spends nothing for it. The wheel and the spend read the core's door (`NmlCore.speed_feat_spend`), so a
## Speed Feat Aura carrier gets ONE feat: one spend closes it on both sides. The new doors are called dynamically, so on
## main each test fails on its own facts instead of the suite failing to parse.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const IN2M := 0.0254
const FLAG := "speed_feat_used_speed_feat"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.solo_ai_slots = {}


func after_test() -> void:
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## The AI holds seat 2, seat 1 is the human's; round `round_no` of 4.
func _game(round_no: int) -> SoloController:
	SoloHarness.start(_main, [2])
	var sc: SoloController = _main.solo_controller
	sc.game_rounds = 4
	_main.opr_army_manager.current_round = round_no
	return sc


func _boyz(pid: int, system: String, rules: Array) -> GameUnit:
	return ParityTable._make_unit(_main, {"player": pid, "name": "Boyz%d" % pid, "models": 3,
		"x_in": 0.0 if pid == 1 else 30.0, "z_step_in": 1.2, "quality": 4, "defense": 4, "tough": 1, "game_system": system,
		"faction_folder": "orc_marauders", "rules": rules}, {})


## The core's move allowance of `u` on the board as it stands (a fresh capture: the seats, the records, the ledger).
func _allowance(u: GameUnit) -> Dictionary:
	var core: Object = _main.solo_controller._core_node_ready()
	var h := CoreActivation.capture(_main)
	var al: Dictionary = core.move_allowance(h, u.unit_id)
	core.release(h)
	return {"advance": float(al.get("advance", 0.0)), "rush": float(al.get("rush", 0.0))}


func _rings(u: GameUnit) -> Dictionary:
	var b: Dictionary = _main.movement_range_controller.bands_for_model(u.models[0].node)
	return {"advance": int(b.get("advance", 0)), "rush": int(b.get("rush", 0))}


func _feat_lines() -> Array:
	var out: Array = []
	for e in _main.battle_log.entries():
		var t := str((e as Dictionary)["text"])
		if t.contains("Speed Feat"):
			out.append(t)
	return out


## Round 4 of 4, nobody spent the human unit's feat: the core's allowance is the printed 6"/12"; the AI's unit keeps its
## endgame push; the feat stays on the human's wheel and never on the AI unit's.
func test_a_human_units_unspent_feat_is_no_endgame_band() -> void:
	_game(4)
	var u := _boyz(1, "gf", ["Speed Feat"])
	var ai := _boyz(2, "gf", ["Speed Feat"])
	assert_dict(_allowance(u)).override_failure_message("human seat 1, round 4/4: %s" % _allowance(u)) \
		.is_equal({"advance": 6.0, "rush": 12.0})
	assert_dict(_allowance(ai)).override_failure_message("AI seat 2, round 4/4: %s" % _allowance(ai)) \
		.is_equal({"advance": 8.0, "rush": 16.0})
	assert_bool(_main.solo_speed_feat_open(u)).override_failure_message("the player may still spend it").is_true()
	assert_bool(_main.solo_speed_feat_open(ai)).override_failure_message("the AI's feat on the human's wheel").is_false()


## The landing never meets a feat the table cannot close. On main a human unit's 5" Advance in round 4 of 4 had the core
## add and latch the unspent feat, and `land_delta` raised "spent the feat Speed Feat, which no table flag closes yet".
func test_a_human_step_spends_no_feat_the_table_cannot_close() -> void:
	var sc := _game(4)
	var u := _boyz(1, "gf", ["Speed Feat"])
	_boyz(2, "gf", [])
	var h := CoreActivation.capture(_main)
	var placed: Array = []
	for m in u.get_alive_models():
		placed.append((m as ModelInstance).node.global_position + Vector3(5.0 * IN2M, 0, 0))
	var r: Dictionary = sc._core_node_ready().step_activation(h, u.unit_id,
		[{"t": "begin"}, {"t": "placed", "positions": placed}, {"t": "intent", "kind": AiDecision.Action.ADVANCE}], true)
	var row: Dictionary = {}
	for d in r.get("delta", []):
		if str((d as Dictionary)["unit"]) == u.unit_id:
			row = d
	var facts := "human seat 1, round 4/4, 5\" Advance: step %s reason '%s' feats_used %s" % [
		str(r.get("step")), str(r.get("reason", "")), str(row.get("feats_used", []))]
	assert_str(str(r.get("step"))).override_failure_message(facts).is_equal("done")
	assert_bool(row.is_empty()).override_failure_message(facts).is_false()
	assert_array(row.get("feats_used", [])).override_failure_message(facts).not_contains(["Speed Feat"])
	# The feat landing of `land_delta` (its positions and stamps need a real activation; this test owns only the feats).
	await assert_error(func() -> void: CoreActivation._land_feats(_main, u, row)).is_success()
	assert_bool(bool(u.unit_properties.get(FLAG, false))).override_failure_message("the flag closed: " + facts).is_false()


## A Speed Feat delta from the core closes the table's shared latch without an error or a second log line.
func test_a_speed_feat_delta_closes_the_latch_silently() -> void:
	var u := _boyz(1, "gf", ["Speed Feat"])
	var lines := _feat_lines().size()
	await assert_error(func() -> void: CoreActivation._land_feats(_main, u, {"feats_used": ["Speed Feat"]})).is_success()
	assert_bool(bool(u.unit_properties.get(FLAG, false))).override_failure_message("the Speed Feat latch stayed open").is_true()
	await assert_error(func() -> void: CoreActivation._land_feats(_main, u, {"feats_used": ["Speed Feat"]})).is_success()
	assert_int(_feat_lines().size()).override_failure_message("landing added a battle-log line for the planner's spend").is_equal(lines)


## The human lifecycle in round 3 of 4: the open activation moves the printed 6"/12" (rings and the core's allowance);
## one wheel click makes both 8"/16"; a second click spends nothing: the bonus comes once.
func test_the_wheel_spend_is_the_human_seats_one_bonus() -> void:
	_game(3)
	var u := E2EBoot.make_unit(_main, 1, "Boyz", [Vector3.ZERO, Vector3(1.0 * IN2M, 0, 0)])
	u.unit_properties["special_rules"] = ["Speed Feat"]
	u.unit_properties["game_system"] = "aof"
	u.unit_properties["faction_folder"] = "orcs"
	_main.opr_army_manager.game_units[u.unit_id] = u
	var foe := E2EBoot.make_unit(_main, 2, "Raiders", [Vector3(30.0 * IN2M, 0, 0)])
	foe.unit_properties["game_system"] = "aof"
	foe.unit_properties["faction_folder"] = "orcs"
	_main.opr_army_manager.game_units[foe.unit_id] = foe
	_main.unit_dock.present_unit(u)
	await E2EBoot.settle(get_tree())
	await _main.radial_menu_controller.card_start_activation(u)
	_main.movement_range_controller.toggle([u.models[0].node])
	assert_dict(_rings(u)).override_failure_message("rings before the spend").is_equal({"advance": 6, "rush": 12})
	assert_dict(_allowance(u)).override_failure_message("core before the spend: %s" % _allowance(u)) \
		.is_equal({"advance": 6.0, "rush": 12.0})
	_main.radial_menu_controller._on_action_selected("solo_speed_feat", {"game_unit": u})
	await E2EBoot.settle(get_tree())
	assert_dict(_rings(u)).override_failure_message("rings after the spend").is_equal({"advance": 8, "rush": 16})
	assert_dict(_allowance(u)).override_failure_message("core after the spend: %s" % _allowance(u)) \
		.is_equal({"advance": 8.0, "rush": 16.0})
	_main.radial_menu_controller._on_action_selected("solo_speed_feat", {"game_unit": u})
	await E2EBoot.settle(get_tree())
	assert_dict(_rings(u)).override_failure_message("rings after a second click").is_equal({"advance": 8, "rush": 16})
	assert_dict(_allowance(u)).override_failure_message("core after a second click: %s" % _allowance(u)) \
		.is_equal({"advance": 8.0, "rush": 16.0})
	assert_int(_feat_lines().size()).override_failure_message("log: %s" % str(_feat_lines())).is_equal(1)
	assert_bool(_main.solo_speed_feat_open(u)).override_failure_message("still offered after the spend").is_false()


## gff carries "Speed Feat Aura" as a once-per-game Quick of its own and the import adds "Speed Feat": on main the wheel
## offered both and the human's one spend (under the aura's name) left "Speed Feat" open on both sides. The door names the
## unit's one feat: one spend writes its flag, and nothing is left to offer.
func test_one_spend_closes_a_speed_feat_aura_carriers_one_feat() -> void:
	_game(1)
	var u := _boyz(1, "gff", ["Speed Feat Aura"])
	OPRArmyManager.expand_auras_of([u], {u: u})
	_boyz(2, "gff", [])
	assert_bool(_main.solo_speed_feat_open(u)).override_failure_message("rules %s" % str(u.get_special_rules())).is_true()
	_main.unit_dock.present_unit(u)
	await E2EBoot.settle(get_tree())
	await _main.radial_menu_controller.card_start_activation(u)
	_main.solo_spend_speed_feat(u)
	var flags := {"speed_feat": bool(u.unit_properties.get(FLAG, false)),
		"aura": bool(u.unit_properties.get(SoloController.speed_feat_flag("Speed Feat Aura"), false))}
	assert_dict(flags).override_failure_message("one spend, one flag: %s" % flags).is_equal({"speed_feat": true, "aura": false})
	assert_bool(_main.solo_speed_feat_open(u)).override_failure_message("still offered after the one spend").is_false()


## A game saved before 130 may hold the aura's own flag (the human spent the feat under the aura's name): it still closes
## the unit's one feat, at the door and in the core's endgame band (the AI's seat, whose band would add an open feat).
func test_the_old_aura_flag_still_closes_the_feat() -> void:
	var sc := _game(4)
	var u := _boyz(2, "gff", ["Speed Feat Aura"])
	OPRArmyManager.expand_auras_of([u], {u: u})
	_boyz(1, "gff", [])
	u.unit_properties[SoloController.speed_feat_flag("Speed Feat Aura")] = true
	var core: Object = sc._core_node_ready()
	var h := CoreActivation.capture(_main)
	var door: Dictionary = core.speed_feat_spend(h, u.unit_id)
	core.release(h)
	assert_dict(door).override_failure_message("the door").is_equal({"ok": true, "open": false})
	assert_dict(_allowance(u)).override_failure_message("round 4/4, aura flag set: %s" % _allowance(u)) \
		.is_equal({"advance": 6.0, "rush": 12.0})


func test_activation_closes_the_speed_feat_window_without_spending_it() -> void:
	var sc := _game(1)
	var u := _boyz(1, "gf", ["Speed Feat"])
	_boyz(2, "gf", [])
	assert_bool(_main.solo_speed_feat_open(u)).is_true()
	u.activate(1)
	var door := CoreActivation.speed_feat_spend(sc, u)
	_main.solo_spend_speed_feat(u)
	assert_array(_feat_lines()).contains_exactly(["Speed Feat: %s has already activated this round — the feat stays unspent" % u.get_name()])
	assert_bool(bool(u.unit_properties.get(FLAG, false))).is_false()
	assert_dict(_allowance(u)).is_equal({"advance": 6.0, "rush": 12.0})
	assert_dict(door).is_equal({"ok": true, "open": false, "name": "Speed Feat", "reason": "has already activated this round"})
	assert_bool(_main.solo_speed_feat_open(u)).is_false()
	u.deactivate()
	assert_bool(_main.solo_speed_feat_open(u)).is_true()
