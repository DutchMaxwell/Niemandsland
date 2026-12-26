extends GdUnitTestSuite
## E2E — D22 (NML-984): a human bearer spends its once-per-game Speed Feat from the radial wheel.
## Before this the ONLY spender was NACHTMAHR (solo_controller.gd, flag `speed_feat_used_<rule>`):
## the permanent bands skip every `uses_per_game` entry, so a human's +2"/+4" had no path at all.
##
## Real: scenes/main.tscn, the radial controller's dispatch (`_on_action_selected`), the move-band
## reader (move_bands_for_props via the rings), the battle log, the NetworkManager receive path.
## Constructed: the bearer (orcs, AoF — the registry's "Speed Feat": Quick, +2"/+4", once per game).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const NetworkManagerScript := preload("res://scripts/network_manager.gd")
const INCH := 0.0254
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
	SoloHarness.start(_main, [2])
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _bearer(rules: Array = ["Speed Feat"]) -> GameUnit:
	var u := E2EBoot.make_unit(_main, 1, "Boyz", [Vector3.ZERO, Vector3(1.0 * INCH, 0, 0)])
	u.unit_properties["special_rules"] = rules
	u.unit_properties["game_system"] = "aof"
	u.unit_properties["faction_folder"] = "orcs"
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _feat_lines() -> Array:
	var out: Array = []
	for e in _main.battle_log.entries():
		var t := str((e as Dictionary)["text"])
		if t.contains("Speed Feat"):
			out.append(t)
	return out


## The wheel's entry as the controller builds it: offered when the core's spend door holds the feat open.
func _offered(u: GameUnit) -> RadialMenu.RadialMenuItem:
	for it in RadialMenu.solo_combat_items(u, false, false, _main.radial_menu_controller._speed_feat_offered(u)):
		if (it as RadialMenu.RadialMenuItem).id == "solo_speed_feat":
			return it
	return null


## One-core release: the explicit activation is the default, and the Speed Feat spend is a door of an OPEN activation -
## the player presses Activate on the card first.
func _start(u: GameUnit) -> void:
	_main.unit_dock.present_unit(u)
	await E2EBoot.settle(get_tree())
	await _main.radial_menu_controller.card_start_activation(u)
	assert_bool(CoreActivation.session_open(u.unit_id)).override_failure_message("no session for %s" % u.get_name()).is_true()


func _bands(u: GameUnit) -> Dictionary:
	return _main.movement_range_controller.bands_for_model(u.models[0].node)


func _advance_label(u: GameUnit) -> String:
	var root: Node = _main.movement_range_controller._active.get(u.models[0].node)
	var label := root.get_node_or_null("AdvanceLabel") as Label3D if root != null else null
	return label.text if label != null else "<no rings>"


func test_the_wheel_offers_the_feat_only_to_an_unspent_bearer() -> void:
	var u := _bearer()
	var it := _offered(u)
	assert_object(it).override_failure_message("no Speed Feat entry on the bearer's wheel").is_not_null()
	if it != null:
		assert_str(it.label).is_equal("Speed Feat (once per game)")
	assert_object(_offered(_bearer(["Fearless"]))).override_failure_message("offered to a unit without the feat").is_null()
	u.unit_properties[FLAG] = true
	assert_object(_offered(u)).override_failure_message("still offered after the feat was spent").is_null()


func test_one_click_spends_it_grows_the_rings_and_logs_the_ai_words() -> void:
	var u := _bearer()
	await _start(u)
	_main.movement_range_controller.toggle([u.models[0].node])   # the rings are up before the click
	assert_dict(_bands(u)).contains_key_value("advance", 6).contains_key_value("rush", 12)
	assert_str(_advance_label(u)).is_equal("Advance 6\"")
	_main.radial_menu_controller._on_action_selected("solo_speed_feat", {"game_unit": u})
	await E2EBoot.settle(get_tree())
	assert_bool(bool(u.unit_properties.get(FLAG, false))).override_failure_message("the once-per-game flag was not stamped").is_true()
	assert_dict(_bands(u)).contains_key_value("advance", 8).contains_key_value("rush", 16).contains_key_value("charge", 16)
	assert_str(_advance_label(u)).override_failure_message("the shown rings did not grow at once").is_equal("Advance 8\"")
	assert_array(_feat_lines()).contains_exactly(["Speed Feat: Boyz spends its once-per-game move bonus (+2\"/+4\")"])
	# A second click spends nothing more: once per game.
	_main.radial_menu_controller._on_action_selected("solo_speed_feat", {"game_unit": u})
	await E2EBoot.settle(get_tree())
	assert_dict(_bands(u)).contains_key_value("advance", 8).contains_key_value("rush", 16)
	assert_int(_feat_lines().size()).is_equal(1)


## GF Orc Marauders / AoF Orcs v3.6.1, Speed Feat Aura: the aura hands the rule to its unit, the joined Hero with it. It is one
## unit, so it is one spend per game, whichever wheel it is taken from, and both move farther.
func test_a_unit_and_its_hero_spend_the_feat_once(from_hero: bool, test_parameters := [[true], [false]]) -> void:
	var squad := _bearer(["Speed Feat Aura", "Speed Feat"])
	var hero := E2EBoot.make_unit(_main, 1, "Boss", [Vector3(2.0 * INCH, 0, 0)])
	for key: String in ["game_system", "faction_folder"]:
		hero.unit_properties[key] = squad.unit_properties[key]
	hero.unit_properties["special_rules"] = ["Hero", "Speed Feat"]
	_main.opr_army_manager.game_units[hero.unit_id] = hero
	EquipmentDistributor.attach_hero_to_unit(hero, squad)
	await _start(squad)
	for u: GameUnit in [squad, hero]:
		assert_object(_offered(u)).override_failure_message("%s's wheel offers no feat" % u.get_name()).is_not_null()
	var order: Array = [hero, squad] if from_hero else [squad, hero]
	for u: GameUnit in order:   # the second click spends nothing more
		_main.radial_menu_controller._on_action_selected("solo_speed_feat", {"game_unit": u})
		await E2EBoot.settle(get_tree())
	assert_array(_feat_lines()).contains_exactly(["Speed Feat: Boyz spends its once-per-game move bonus (+2\"/+4\")"])
	for u: GameUnit in [squad, hero]:
		assert_object(_offered(u)).override_failure_message("%s's wheel offers the spent feat again" % u.get_name()).is_null()
		assert_dict(_bands(u)).override_failure_message(u.get_name()).contains_key_value("advance", 8).contains_key_value("rush", 16)


func test_an_activated_bearer_keeps_its_feat_and_is_told_why() -> void:
	var u := _bearer()
	u.activate(1)
	_main.radial_menu_controller._on_action_selected("solo_speed_feat", {"game_unit": u})
	await E2EBoot.settle(get_tree())
	assert_bool(bool(u.unit_properties.get(FLAG, false))).override_failure_message("an activated unit burned its feat").is_false()
	assert_dict(_bands(u)).contains_key_value("advance", 6)
	assert_array(_feat_lines()).contains_exactly(["Speed Feat: Boyz has already activated this round — the feat stays unspent"])


func test_the_spent_flag_travels_to_the_other_table() -> void:
	var u := _bearer()
	assert_bool(NetworkManagerScript.SYNCABLE_UNIT_PROPERTIES.has(FLAG)).override_failure_message("the flag may not cross the wire").is_true()
	assert_bool(NetworkManagerScript.SYNCABLE_UNIT_PROPERTIES.has("speed_feat_used_speed_feat_aura")).is_true()
	_main.network_manager.sync_unit_property(u.unit_id, FLAG, true)   # the peer's spend arrives
	assert_bool(bool(u.unit_properties.get(FLAG, false))).is_true()
	assert_object(_offered(u)).override_failure_message("the peer's spent feat is offered again here").is_null()


# === the wheel's tooltip: the spend can be undone only where Cancel exists (one-core release) ================

const CAN_UNDO := "Can be undone until the first die is rolled."
const CANNOT_UNDO := "Cannot be undone."


## The Speed Feat entry's tooltip on the REAL wheel (right-click path) for `u`, with an AI unit on the table so the
## engine verbs are offered; "<no entry>" when the wheel carries none.
func _wheel_tooltip(u: GameUnit) -> String:
	var foe := E2EBoot.make_unit(_main, 2, "Raiders", [Vector3(1.2, 0, 0.8)])
	_main.opr_army_manager.game_units[foe.unit_id] = foe
	var nodes: Array = []
	for m in u.models:
		(m as ModelInstance).node.set_meta("model_instance", m)   # the single-model (model menu) path reads it
		nodes.append((m as ModelInstance).node)
	_main.object_manager.context_menu_requested.emit(Vector2(960, 520), nodes)
	await get_tree().create_timer(0.2).timeout
	var tip := "<no entry>"
	for it in _main.radial_menu_controller.radial_menu._items:
		if (it as RadialMenu.RadialMenuItem).id == "solo_speed_feat":
			tip = (it as RadialMenu.RadialMenuItem).tooltip
	return tip


func test_the_menu_builder_words_the_tooltip_by_its_undo_flag() -> void:
	var u := _bearer()
	var plain := _offered(u)
	assert_str(plain.tooltip).override_failure_message("default words").ends_with(CANNOT_UNDO)
	var told: RadialMenu.RadialMenuItem = null
	for it in RadialMenu.solo_combat_items(u, false, true, true):
		if (it as RadialMenu.RadialMenuItem).id == "solo_speed_feat":
			told = it
	assert_str(told.tooltip).override_failure_message("undo words").ends_with(CAN_UNDO)
	assert_str(told.tooltip).override_failure_message("the old sentence leaked").not_contains(CANNOT_UNDO)


func test_the_wheel_says_it_can_be_undone_for_a_unit_with_the_explicit_activation() -> void:
	assert_str(await _wheel_tooltip(_bearer())).override_failure_message("full-unit wheel").ends_with(CAN_UNDO)


func test_the_single_model_wheel_says_it_can_be_undone_too() -> void:
	var u := E2EBoot.make_unit(_main, 1, "Warboss", [Vector3.ZERO])
	u.unit_properties["special_rules"] = ["Speed Feat"]
	u.unit_properties["game_system"] = "aof"
	u.unit_properties["faction_folder"] = "orcs"
	_main.opr_army_manager.game_units[u.unit_id] = u
	assert_str(await _wheel_tooltip(u)).override_failure_message("model wheel").ends_with(CAN_UNDO)


func test_a_hotseat_automatic_table_has_the_explicit_activation() -> void:
	_main.solo_ai_slots = {}   # hotseat on Automatic: the default door is on, so the unit has a Cancel
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	assert_str(await _wheel_tooltip(_bearer())).override_failure_message("hotseat has a Cancel").ends_with(CAN_UNDO)
