extends GdUnitTestSuite
## Task 171 part 2: what the computer sees of a unit whose joined Hero stands alone.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const INCH := 0.0254

var _t: SkirmishTable
var _epoch0: int
var _root_before: Array

func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	_root_before = E2EBoot.root_children(get_tree())

func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	AiActRecorder.rules_epoch = _epoch0
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)

func _lone(sys: String, player: int, name: String, x_in: float, z_in: float, opts: Dictionary = {}) -> GameUnit:
	var host := _t.unit(sys, player, name, 1, int(opts.get("host_tough", 1)), x_in, z_in,
		opts.get("host_weapon", {}), opts.get("host_rules", []))
	var hero := _t.unit(sys, player, name + " Hero", 1, int(opts.get("hero_tough", 1)), x_in,
		z_in + float(opts.get("hero_dz", 2.0)), opts.get("hero_weapon", opts.get("host_weapon", {})),
		["Hero"] + (opts.get("hero_rules", []) as Array))
	var faction := str(opts.get("faction_folder", ""))
	if not faction.is_empty():
		host.unit_properties["faction_folder"] = faction
		hero.unit_properties["faction_folder"] = faction
	if opts.has("quality"):
		host.unit_properties["quality"] = int(opts["quality"])
		hero.unit_properties["quality"] = int(opts["quality"])
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	for m in host.models:
		(m as ModelInstance).is_alive = false
	return host

func test_the_computer_shoots_a_lone_hero_enemy() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var ai := _t.unit("gf", 2, "Shooter", 1, 1, 0.0, 0.0, {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})
	var foe := _lone("gf", 1, "Foe", 8.0, 0.0)
	SoloHarness.fast(_t.main)
	_t.main.seed_tray_rng(1)
	var acted := await SoloHarness.activate_one_ai(_t.main)
	var why := "\n".join(_t.lines) + "\nreport=" + str(_t.main.solo_controller.last_report)
	assert_object(acted).override_failure_message(why).is_same(ai)
	assert_str(why).contains("fires at")

func test_the_computer_charges_a_lone_hero_enemy() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var ai := _t.unit("gf", 2, "Charger", 2, 1, 0.0, 0.0, {"name": "Blade", "range_in": 0, "attacks": 2, "count": 1, "rules": []})
	var foe := _lone("gf", 1, "Foe", 6.0, 0.0)
	SoloHarness.fast(_t.main)
	SoloHarness.pin_grade(_t.main, 2, "veteran")
	_t.main.seed_tray_rng(1)
	var acted := await SoloHarness.activate_one_ai(_t.main)
	var why := "\n".join(_t.lines) + "\nreport=" + str(_t.main.solo_controller.last_report) \
		+ "\nlog=" + str(_t.main.solo_controller.decision_log)
	assert_object(acted).override_failure_message(why).is_same(ai)
	assert_str(why).contains("charges")


func test_after_shot_steps_run_when_the_host_dies_in_dangerous_terrain() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var rifle := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
	var host := _t.unit("gf", 2, "Runner", 1, 1, 0.0, 0.0, rifle, ["Hit & Run Shooter", "Dash"])
	var hero := _t.unit("gf", 2, "Runner Hero", 1, 2, 0.0, 0.1, rifle, ["Hero", "Hit & Run Shooter", "Dash"])
	for u in [host, hero]:
		u.unit_properties["faction_folder"] = "custodian_brothers"
		u.unit_properties["quality"] = 2
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	_t.unit("gf", 1, "Guard", 3, 2, 8.0, 0.0)
	var painted: Dictionary = Harness._paint_cover(_t.main, host, _t.main.terrain_overlay.TerrainType.DANGEROUS)
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 0, 0, 0, 0, 0])).is_true()
	SoloHarness.pin_grade(_t.main, 2, "veteran")
	var acted := await SoloHarness.activate_one_ai(_t.main)
	Harness._unpaint_cover(_t.main, painted)
	var why := "\n".join(_t.lines) + "\nreport=" + str(_t.main.solo_controller.last_report) \
		+ "\nlog=" + str(_t.main.solo_controller.decision_log)
	assert_object(acted).override_failure_message(why).is_same(host)
	assert_bool(host.is_destroyed()).override_failure_message("the host model must die in the test:\n" + why).is_true()
	assert_int(SoloController.combined_alive(host)).override_failure_message(why).is_greater(0)
	assert_str(why).override_failure_message(why).contains("Hit & Run: Runner Hero steps up")
	assert_str(why).override_failure_message(why).contains("Dash: Runner Hero rolled")


func test_transport_spill_dangerous_rolls_for_lone_hero_cargo() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var truck := _t.unit("gf", 2, "Truck", 1, 1, 0.0, 0.0, {}, ["Transport(6)"])
	var cargo := _lone("gf", 2, "Riders", 0.2, 0.0, {"hero_tough": 2})
	assert_bool(_t.main.opr_army_manager.set_unit_embarked(cargo, truck, true)).is_true()
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 0])).is_true()
	var m := truck.models[0] as ModelInstance
	m.node.set_meta("model_instance", m)
	m.is_alive = false
	_t.main.opr_army_manager.set_loose_model_dead(m.node, 2, true, truck.unit_id)
	await _t.runner.simulate_frames(20)
	var why := "\n".join(_t.lines)
	assert_str(why).override_failure_message(why).contains("takes its Dangerous Terrain test")


func test_ai_plan_sees_a_lone_hero_on_a_marker() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var solo: SoloController = _t.main.solo_controller
	solo.objectives_provider = func() -> Array: return [Vector3.ZERO]
	_t.unit("gf", 2, "Seizer", 1, 1, 8.0, 0.0)
	_lone("gf", 1, "Holder", 0.0, 0.0)
	SoloHarness.pin_grade(_t.main, 2, "veteran")
	await SoloHarness.activate_one_ai(_t.main)
	var plan: Dictionary = {}
	for rec in solo.decision_log:
		if str((rec as Dictionary).get("kind", "")) == "plan":
			plan = rec
	var why := "\n".join(_t.lines) + "\nlog=" + str(solo.decision_log)
	assert_str(str(plan.get("chosen", ""))).override_failure_message(why).contains("DENY marker 0")


func test_ai_plan_uses_the_lone_hero_row_as_actor() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var solo: SoloController = _t.main.solo_controller
	solo.objectives_provider = func() -> Array: return [Vector3.ZERO]
	_lone("gf", 2, "Lone", 8.0, 0.0)
	_t.unit("gf", 1, "Foe", 1, 1, -20.0, 0.0)
	SoloHarness.pin_grade(_t.main, 2, "veteran")
	await SoloHarness.activate_one_ai(_t.main)
	var plan: Dictionary = {}
	for rec in solo.decision_log:
		if str((rec as Dictionary).get("kind", "")) == "plan":
			plan = rec
	var why := "\n".join(_t.lines) + "\nlog=" + str(solo.decision_log)
	assert_str(str(plan.get("chosen", ""))).override_failure_message(why).contains("Lone Hero → marker 0")


func test_no_shot_reason_names_the_lone_hero_out_of_reach() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var shooter := _t.unit("gf", 2, "Shooter", 1, 1, 0.0, 0.0, {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})
	_lone("gf", 1, "Foe", 40.0, 0.0)
	var acted := await SoloHarness.activate_one_ai(_t.main)
	var why := "\n".join(_t.lines) + "\nreport=" + str(_t.main.solo_controller.last_report)
	assert_object(acted).override_failure_message(why).is_same(shooter)
	assert_str(why).override_failure_message(why).contains("no shot — nearest enemy")


func test_computer_helpers_see_and_use_a_lone_hero() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var solo: SoloController = _t.main.solo_controller
	var weapon := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
	var ai := _t.unit("gf", 2, "Seeker", 1, 1, 0.0, 0.0, weapon)
	var foe := _lone("gf", 1, "Foe", 8.0, 0.0)
	var other := _t.unit("gf", 1, "Other", 1, 1, 20.0, 0.0)
	var why := "foe=" + str(foe) + " other=" + str(other)
	assert_object(solo._nearest_enemy_of(ai)).override_failure_message(why).is_same(foe)
	assert_object(solo._nearest_enemy_where(ai, func(_g: GameUnit) -> bool: return true)).override_failure_message(why).is_same(foe)
	assert_object(solo.nearest_hurtable_enemy(ai)).override_failure_message(why).is_same(foe)
	var fc: Vector3 = solo.unit_centre(foe)
	assert_object(solo._enemy_by_centre(ai, Vector2(fc.x, fc.z))).override_failure_message(why).is_same(foe)
	assert_bool(solo._enemy_in_way(Vector3.ZERO, Vector3(12.0 * INCH, 0.0, 0.0))).override_failure_message(why).is_true()
	var order: Dictionary = solo._commander_close_order(ai, null, {"kind": "close", "target_id": foe.unit_id})
	assert_object(order.get("target")).override_failure_message(str(order)).is_same(foe)
	assert_str(str(order.get("continuity", ""))).override_failure_message(str(order)).is_equal("continue")
	solo._move_commitments[ai.unit_id] = foe.unit_id
	var sticky: GameUnit = solo._sticky_move_target(ai, other, {"rule_notes": []})
	assert_object(sticky).override_failure_message(why).is_same(foe)
	var reason: String = solo._no_shot_reason(ai, 4)
	assert_str(reason).override_failure_message(reason).contains("nearest enemy")
	assert_bool(reason.contains("no enemies on the table")).is_false()


func test_move_bands_read_the_lone_hero_rules() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var host := _lone("gf", 2, "Slowpoke", 0.0, 0.0, {"hero_rules": ["Slow"]})
	var bands := SoloController.move_bands_for_unit(host, _t.main.solo_controller.movement_range)
	assert_int(int(bands.get("advance", -1))).override_failure_message(str(bands)).is_equal(4)
	assert_int(int(bands.get("rush", -1))).override_failure_message(str(bands)).is_equal(8)


func test_epoch_198_keeps_the_host_only_view() -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.need_epoch(198)
	var solo: SoloController = _t.main.solo_controller
	var ai := _t.unit("gf", 2, "Seeker", 1, 1, 0.0, 0.0, {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []})
	var foe := _lone("gf", 1, "Foe", 8.0, 0.0)
	assert_bool(SoloController.unit_gone(foe)).is_true()
	assert_str(solo._no_shot_reason(ai, 4)).contains("no enemies on the table")
	var fc: Vector3 = solo.unit_centre(foe)
	assert_int(solo._units_controlling(fc, 1, null)).is_equal(0)
