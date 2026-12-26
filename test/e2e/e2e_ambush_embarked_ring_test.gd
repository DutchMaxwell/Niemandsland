extends GdUnitTestSuite
## E2E — an embarked unit casts no Ambush ring (ruling 10.12.), driven on the REAL main.tscn.
##
## GF Advanced Rulebook v3.6 p.13, Ambush: "may be deployed anywhere over 9" away from enemy units". A unit inside a
## transport is in its transport, not on the table: the transport's own models ring for it. Its models park on the
## owner's army tray, which is why the old table builder (and the warning) measured a ring around the tray spot.
##
## Each case carries its ROT twin: the SAME unit standing on the table (not embarked) still blocks / warns.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ArrivalFacade := preload("res://test/support/arrival_facade.gd")
const INCH := 0.0254
const TRAY := Vector3(5.0, 0.0, 0.0)   # far outside any table rect — the reserve tray side
const FAR := Vector3(0.5, 0.0, 0.5)    # ~28" from the origin: the transport stands well clear

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch := AiActRecorder.rules_epoch


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _reg(u: GameUnit) -> GameUnit:
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _log_text() -> String:
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


## Player `slot`'s cargo whose model sits at the origin (where an embarked model's parked spot happens to be), inside
## a transport far away when `embarked`.
func _cargo(embarked: bool, slot: int) -> GameUnit:
	var carrier := _reg(E2EBoot.make_unit(_main, slot, "Carrier", [FAR]))
	var cargo := _reg(E2EBoot.make_unit(_main, slot, "Riders", [Vector3.ZERO]))
	if embarked:
		cargo.unit_properties["embarked_in"] = carrier.unit_id
	return cargo


## The AI arrival: a small pocket around the origin with the objective at its centre.
func _ai_arrival() -> GameUnit:
	var solo = _main.solo_controller
	var ambusher := _reg(E2EBoot.make_unit(_main, 2, "Infiltrators", [TRAY]))
	ambusher.unit_properties["special_rules"] = ["Ambush"]
	ambusher.unit_properties["ambush_reserve"] = true
	solo.ambush_reserve = [ambusher]
	solo._deploy_objectives = [Vector2.ZERO]
	var zone := Rect2(Vector2(-0.61, -0.61), Vector2(1.22, 1.22))
	var arrived: GameUnit = solo.arrive_one_ambush_unit(zone, solo.arrival_projection_of(1)["enemies"], [], 2, [])
	assert_object(arrived).is_equal(ambusher)
	return arrived


func _gap_to_origin_in(u: GameUnit) -> float:
	var c: Vector3 = _main.solo_controller.unit_centre(u)
	return Vector2(c.x, c.z).length() / INCH


func test_an_embarked_unit_casts_no_ring_for_the_ai_arrival() -> void:
	var cargo := _cargo(true, 1)
	var field: Dictionary = _main.solo_controller.arrival_projection_of(1)
	assert_bool((field["enemy_units"] as Array).has(cargo)) \
		.override_failure_message("an embarked unit is not on the table: it must not be an enemy unit of the arrival") \
		.is_false()
	assert_float(_gap_to_origin_in(_ai_arrival())) \
		.override_failure_message("nothing stands on the table near the objective: the arrival lands there") \
		.is_less(9.0)


## ROT twin: the same unit standing on the table keeps the arrival over 9" away.
func test_the_same_unit_on_the_table_still_rings_the_ai_arrival() -> void:
	var cargo := _cargo(false, 1)
	assert_bool((_main.solo_controller.arrival_projection_of(1)["enemy_units"] as Array).has(cargo)).is_true()
	assert_float(_gap_to_origin_in(_ai_arrival())).is_greater(9.0)


func test_an_embarked_unit_does_not_warn_a_human_arrival() -> void:
	_cargo(true, 2)   # the AI side's unit; the human arrives
	var arrived := _reg(E2EBoot.make_unit(_main, 1, "Yours", [Vector3(4.0 * INCH, 0, 0)]))
	ArrivalFacade.warn_ambush_proximity(_main, arrived)
	assert_str(_log_text()) \
		.override_failure_message("an embarked unit casts no ring, so the arrival breaks none:\n%s" % _log_text()) \
		.not_contains("Ambush arrivals must be >")


## ROT twin: the same unit standing on the table warns as before (warned and allowed, ruling 29.11.).
func test_the_same_unit_on_the_table_still_warns_a_human_arrival() -> void:
	_cargo(false, 2)
	var arrived := _reg(E2EBoot.make_unit(_main, 1, "Yours", [Vector3(4.0 * INCH, 0, 0)]))
	ArrivalFacade.warn_ambush_proximity(_main, arrived)
	assert_str(_log_text()).contains("Ambush arrivals must be >9")


## Player `slot`'s Hero whose model sits at the origin, joined to a squad that is `where`: waiting in reserve or inside a
## transport far away. Both leave only the Hero's parked model there.
func _joined_hero(where: String, slot: int) -> GameUnit:
	var squad := _cargo(where == "aboard", slot)
	(squad.models[0] as ModelInstance).node.global_position = FAR
	squad.unit_properties["ambush_reserve"] = where == "reserve"
	var hero := _reg(E2EBoot.make_unit(_main, slot, "Captain", [Vector3.ZERO]))
	EquipmentDistributor.attach_hero_to_unit(hero, squad)
	return hero


## GF and AoF Core Rules v3.6.1 p. 2, Hero: a joined Hero is part of its unit, so it is no more on the table than the unit is.
func test_a_hero_off_the_table_with_its_unit_casts_no_ring(where: String, rings: bool,
		test_parameters := [["reserve", false], ["aboard", false], ["on the table", true]]) -> void:
	var hero := _joined_hero(where, 1)
	assert_bool((_main.solo_controller.arrival_projection_of(1)["enemy_units"] as Array).has(hero)).is_equal(rings)
	var gap := _gap_to_origin_in(_ai_arrival())
	assert_bool(gap > 9.0).override_failure_message("the computer's unit arrived %.1f\" from where the Hero's model stands" % gap).is_equal(rings)


## A game recorded before rules epoch 199 keeps its answer.
func test_an_older_epoch_keeps_the_ring_of_a_hero_in_reserve() -> void:
	var hero := _joined_hero("reserve", 1)
	for epoch: int in [198, 199]:
		AiActRecorder.rules_epoch = epoch
		assert_bool((_main.solo_controller.arrival_projection_of(1)["enemy_units"] as Array).has(hero)).is_equal(epoch < 199)


func test_a_hero_off_the_table_with_its_unit_does_not_warn_a_human_arrival(where: String, warns: bool,
		test_parameters := [["reserve", false], ["aboard", false], ["on the table", true]]) -> void:
	_joined_hero(where, 2)
	var arrived := _reg(E2EBoot.make_unit(_main, 1, "Yours", [Vector3(4.0 * INCH, 0, 0)]))
	ArrivalFacade.warn_ambush_proximity(_main, arrived)
	assert_bool(_log_text().contains("Ambush arrivals must be >9")).override_failure_message(_log_text()).is_equal(warns)
