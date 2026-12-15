extends GdUnitTestSuite
## CODE RED shoot-truth step 1: the shoot deny file no longer refuses a unit for a log-wording gap measured against the deleted
## table resolver. D-PAR1 (docs/one_core/PARITY_RULING.md) says a wording or label gap is never a refusal reason.
##  - `Grounded Protection` left `deny_names`: the core stamps the terrain-gated fold and says its line (unit.rs, epoch 56).
##  - the Takedown pair group left: the picked model's label ("the Banner" against the core's "trooper") is a wording gap.
## One real AI activation through the body: on main the volley is HELD (the unit does not shoot); now the core resolves it.
## Real: the main scene, NmlCore, the AI body, the live deny file. Constructed: the two OPR units.
## RED on main: `held` is 1 and no volley line is written.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [1, 2], 2)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## One AI activation of `att` at `tgt` through the body. Returns the census's `held` delta and the battle-log text.
func _activation(att: GameUnit, tgt: GameUnit, seed_n: int) -> Dictionary:
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	var held0 := int((CoreActivation.legacy.get("held", {}) as Dictionary).get("_all", 0))
	_main.seed_tray_rng(seed_n)
	await SoloHarness.ai_shoot_through_core(_main, {"unit": att, "moved": false, "action": AiDecision.Action.HOLD})
	_main.battle_log.entry_added.disconnect(tap)
	return {"held": int((CoreActivation.legacy.get("held", {}) as Dictionary).get("_all", 0)) - held0,
		"text": "\n".join(lines)}


func _side() -> Dictionary:
	return {"quality": 3, "defense": 4, "tough": 1, "z_step_in": 1.5, "game_system": "gf",
		"faction_folder": "soul_snatcher_cults", "rules": []}


## `Grounded Protection` was refused by NAME (the old `deny_names` row: a line gap). The shooter is now taken and the core
## resolves its volley. RED on main: the volley is held with `unit_rule:Grounded Protection` and no `fires` line is written.
@warning_ignore('unused_parameter')
func test_a_grounded_protection_shooter_now_resolves_through_the_core(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var att := ParityTable._make_unit(_main, _side().merged({"player": 1, "name": "Gunners", "models": 3, "x_in": 0.0,
		"rules": ["Grounded Protection"]}, true), {"name": "Rifle", "range_in": 24, "attacks": 3, "count": 3, "rules": []})
	var foe := ParityTable._make_unit(_main, _side().merged({"player": 2, "name": "Shrine", "models": 5, "x_in": 10.0}, true), {})
	var r := await _activation(att, foe, 1)
	assert_int(int(r["held"])).override_failure_message("the volley is still held:\n%s" % r["text"]).is_equal(0)
	assert_str(str(r["text"])).override_failure_message("the core did not resolve the volley:\n%s" % r["text"]).contains("Gunners fires at Shrine")
	RosterSweep.free_units(_main, [att, foe])


## The Takedown pair was refused when the target had a living item carrier (the picked model's label: "the Banner" against the
## core's "trooper"). The pair is taken now and the core says the Takedown lines. RED on main: the volley is held with
## `(refused)` and no Takedown line is written.
@warning_ignore('unused_parameter')
func test_a_takedown_shooter_at_an_item_carrier_now_resolves_through_the_core(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var att := ParityTable._make_unit(_main, _side().merged({"player": 1, "name": "Snipers", "models": 5, "x_in": 0.0}, true),
		{"name": "Gun", "range_in": 24, "attacks": 2, "count": 5, "rules": ["Takedown"]})
	var foe := ParityTable._make_unit(_main, _side().merged({"player": 2, "name": "Squad", "models": 5, "x_in": 10.0}, true), {})
	(foe.models[0] as ModelInstance).properties["equipment"] = ["Banner"]
	var r := await _activation(att, foe, 1)
	assert_int(int(r["held"])).override_failure_message("the pair is still held:\n%s" % r["text"]).is_equal(0)
	assert_str(str(r["text"])).override_failure_message("the core did not say the Takedown lines:\n%s" % r["text"]).contains("Takedown (Gun)")
	RosterSweep.free_units(_main, [att, foe])


func _joined_sniper() -> Array[GameUnit]:
	var host := ParityTable._make_unit(_main, _side().merged({"player": 1, "name": "Guard", "models": 3, "x_in": 0.0}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 3, "rules": []})
	var hero := ParityTable._make_unit(_main, _side().merged({"player": 1, "name": "Scout", "models": 1, "x_in": 2.0,
		"rules": ["Hero"]}, true), {"name": "Sniper", "range_in": 36, "attacks": 1, "count": 1, "rules": ["Takedown"]})
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	var foe := ParityTable._make_unit(_main, _side().merged({"player": 2, "name": "Squad", "models": 5, "x_in": 12.0}, true), {})
	return [host, hero, foe]


func test_the_ai_fires_when_only_its_joined_hero_has_takedown() -> void:
	var pair := _joined_sniper()
	var result := await _activation(pair[0], pair[2], 1)
	assert_int(result.held).is_equal(0)
	assert_str(result.text).contains("Guard fires at Squad").contains("Takedown (Sniper)")
	RosterSweep.free_units(_main, pair)


func test_the_player_gets_the_host_pick_only_with_a_living_ranged_bearer() -> void:
	_main.solo_ai_slots = {2: true}
	var pair := _joined_sniper()
	var intent := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": pair[2].unit_id}]
	var key := "takedown_model:%s:%s" % [pair[0].unit_id, pair[2].unit_id]
	assert_array(CoreActivation.pending_choices(_main, pair[0], intent)).contains([key])
	var core := DangerousHarness.core_node(_main)
	var h := CoreActivation.capture(_main)
	var ask: Dictionary = core.step_activation(h, pair[0].unit_id, intent + [{"t": "choice", "id": key, "option": ""}], false)
	core.release(h)
	assert_str(ask.step).is_equal("need_choice")
	assert_str(ask.get("owner", "")).is_equal(pair[0].unit_id)
	var rifle: OPRApiClient.OPRWeapon = pair[1].source_data.weapons[0]
	rifle.range_value = 0
	assert_array(CoreActivation.pending_choices(_main, pair[0], intent)).not_contains([key])
	rifle.range_value = 36
	pair[1].models[0].is_alive = false
	assert_array(CoreActivation.pending_choices(_main, pair[0], intent)).not_contains([key])
	RosterSweep.free_units(_main, pair)
