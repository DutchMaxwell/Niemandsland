extends GdUnitTestSuite
## E2E — the RUNTIME UNIT FACTORY and the army-book rule "Reinforcement" (v3.5.3, byte-identical in
## all 12 books that field it): when a unit whose models all carry the rule is Shaken or wiped out,
## you may take it off the table as destroyed and place a fresh copy wholly within 12" of any table
## edge at the start of the next round, after Ambushers deploy. A copy that arrives this way cannot
## seize or contest objectives in its arrival round, and the rule does not pass to the new copy.
##
## WHY THIS SUITE IS E2E AND NOT UNIT LEVEL. Until this wave a unit could only be born during army
## IMPORT. Three things therefore had never been true for a unit created mid-game, and none of them
## can be proved without booting the real scene:
##   (a) the unit dock only ever rebuilt on the army_spawned signal, so a new unit had no card,
##   (b) the save serializes only DIRECT children of object_manager in the group "selectable" and
##       drops any model whose node lacks the "game_unit" meta — a half-built unit vanishes on load,
##   (c) the round-start alternation reads eligibility ONCE, so a unit that appears at the wrong
##       moment in the round-start sequence corrupts the whole round's activation order.
## Each of those is a test below, and each of them was RED before this wave.
##
## The pure halves — the refusal branches, the 12" strip geometry, the spot search, the copy's rule
## list — live in test/solo_controller_test.gd; here we prove the wiring.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
## Army books 3.6.1: "place a new copy of it fully within 9\" of any table edge" (the rules map's `within_in`).
const BAND_IN := 9.0
const ArrivalFacade := preload("res://test/support/arrival_facade.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _tmp_saves: Array = []
var _picked: Array = []


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2])
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)
	_picked.clear()
	_menu().action_selected.connect(func(id: String, _ctx: Dictionary) -> void: _picked.append(id))


func after_test() -> void:
	for p in _tmp_saves:
		if FileAccess.file_exists(str(p)):
			DirAccess.remove_absolute(str(p))
	_tmp_saves.clear()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


# --- helpers -------------------------------------------------------------------------------

func _log_text() -> String:
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


func _reg(u: GameUnit) -> GameUnit:
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## A minimal but REAL OPRUnit profile — the thing a runtime unit is actually built from. Carries a
## bought upgrade and an item grant so the "upgrades survive the copy" claim has something to bite on.
func _profile(unit_name: String, size: int, rules: Array) -> OPRApiClient.OPRUnit:
	var u := OPRApiClient.OPRUnit.new()
	u.name = unit_name
	u.size = size
	u.quality = 4
	u.defense = 4
	u.cost = 130
	u.base_size_round = 25
	u.base_width_mm = 25
	u.base_depth_mm = 25
	u.game_system = "gf"
	u.upgrades.assign(["Clan Backup"])
	u.item_grants = {"Combat Shield": ["Shielded"]}
	for r in rules:
		u.special_rules.append(str(r))
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Rusty Blade"
	w.attacks = 2
	w.special_rules.assign(["AP(1)"])
	u.weapons.append(w)
	return u


func _row(count: int, at: Vector3) -> Array:
	var out: Array = []
	for i in count:
		out.append(at + Vector3(float(i) * 1.2 * INCH, 0.0, 0.0))
	return out


## A carrier standing on the table. Deliberately built through the runtime factory rather than the
## lightweight E2EBoot fixture: only a factory-built unit is a full citizen (models parented under
## object_manager, in the save's groups, with the metas), and half of this suite is exactly about
## what happens to such a unit across a save. Its origin stamp is "spawn" so _copy_of can still tell
## the returning Reinforcement copy apart from it.
func _carrier(unit_name: String, count: int, pid: int = 1, rules: Array = ["Tough(1)", "Reinforcement"]) -> GameUnit:
	var u: GameUnit = _main.opr_army_manager.create_runtime_unit({
		"opr_unit": _profile(unit_name, count, rules), "faction_folder": "ratmen_clans",
	}, pid, _row(count, Vector3(0.0, 0.0, 0.0)), "spawn")
	assert_object(u).is_not_null()
	return u


func _table_rect() -> Rect2:
	return _main._table_rect()


# === 1. THE FACTORY — a runtime unit is a FULL citizen ======================================
# The foundation everything else stands on: create_runtime_unit must set every single thing
# _spawn_unit and spawn_army set between them. Asserted field by field on purpose — a factory that
# gets 90% of this right produces a unit that looks fine and disappears on the next save.

func test_factory_builds_a_unit_with_every_field_meta_and_group() -> void:
	var mgr = _main.opr_army_manager
	var profile := _profile("Clan Rats", 3, ["Tough(1)"])
	var positions := _row(3, Vector3(0.3, 0.0, 0.3))

	var gu: GameUnit = mgr.create_runtime_unit({
		"opr_unit": profile, "faction_folder": "ratmen_clans", "display_suffix": " (2)",
	}, 1, positions, "reinforcement")

	assert_object(gu).is_not_null()
	# --- identity + registration
	assert_str(gu.unit_id).is_not_empty()
	assert_bool(mgr.game_units.has(gu.unit_id)).is_true() \
		.override_failure_message("not in game_units -> invisible to the dock, the save AND the activation order")
	assert_object(mgr.unit_to_game_unit.get(profile)).is_same(gu)
	assert_bool(mgr.unit_to_models.has(profile)).is_true()
	# --- unit_properties
	assert_int(int(gu.unit_properties["player_id"])).is_equal(1)
	assert_str(str(gu.unit_properties["faction_folder"])).is_equal("ratmen_clans")
	assert_str(str(gu.unit_properties["display_suffix"])).is_equal(" (2)")
	assert_str(str(gu.unit_properties["game_system"])).is_equal("gf")
	assert_str(str(gu.unit_properties["origin"])).is_equal("reinforcement")
	assert_int(int(gu.unit_properties["origin_round"])).is_equal(int(mgr.current_round))
	assert_int(int(gu.unit_properties["size"])).is_equal(3)
	# --- models: one ModelInstance per position, all wired both ways
	assert_int(gu.models.size()).is_equal(3)
	for i in 3:
		var mi := gu.models[i] as ModelInstance
		assert_object(mi).is_not_null()
		assert_object(mi.unit).is_same(gu)
		assert_int(mi.model_index).is_equal(i)
		var node := mi.node
		assert_object(node).is_not_null()
		# parent MUST be object_manager: the save walks its DIRECT children only
		assert_object(node.get_parent()).is_same(_main.object_manager) \
			.override_failure_message("model %d is not a direct child of object_manager -> the save skips it" % i)
		assert_bool(node is StaticBody3D).is_true()
		# the four groups the rest of the game keys on
		assert_bool(node.is_in_group("selectable")).is_true()
		assert_bool(node.is_in_group("miniature")).is_true()
		assert_bool(node.is_in_group("opr_unit")).is_true()
		assert_bool(node.is_in_group("unit")).is_true()
		# the metas save/load and the radial menu read
		assert_object(node.get_meta("model_instance")).is_same(mi)
		assert_object(node.get_meta("game_unit")).is_same(gu)
		assert_int(int(node.get_meta("model_index"))).is_equal(i)
		assert_object(node.get_meta("opr_unit")).is_same(profile)
		assert_int(int(node.get_meta("opr_player_id"))).is_equal(1)
		assert_int(int(node.get_meta("network_id"))).is_greater(0)
		# a collider, or measuring and selection raycasts pass straight through it
		var has_shape := false
		for c in node.get_children():
			if c is CollisionShape3D:
				has_shape = true
		assert_bool(has_shape).is_true().override_failure_message("model %d has no CollisionShape3D" % i)
		# it stands where it was asked to stand
		assert_float(node.global_position.distance_to(positions[i])).is_less(0.001)
		# Sort Table sends it back HERE, not to the world origin
		assert_float(mi.import_position.distance_to(Vector3(positions[i].x, 0.0, positions[i].z))).is_less(0.001)
	# --- network ids are unique across the unit
	var seen := {}
	for mi2 in gu.models:
		var nid := int((mi2 as ModelInstance).node.get_meta("network_id"))
		assert_bool(seen.has(nid)).is_false().override_failure_message("duplicate network_id %d" % nid)
		seen[nid] = true
	await E2EBoot.settle(get_tree())


func test_factory_refuses_to_build_half_a_unit() -> void:
	var mgr = _main.opr_army_manager
	assert_object(mgr.create_runtime_unit({}, 1, _row(2, Vector3.ZERO), "spawn")).is_null()
	assert_object(mgr.create_runtime_unit({"opr_unit": _profile("X", 2, [])}, 1, [], "spawn")).is_null()
	await E2EBoot.settle(get_tree())


func test_factory_takes_fewer_positions_than_the_unit_size() -> void:
	# The Platznot path: the caller placed what fit and the factory must build exactly that.
	var mgr = _main.opr_army_manager
	var profile := _profile("Clan Rats", 5, [])
	profile.size = 2
	var gu: GameUnit = mgr.create_runtime_unit({"opr_unit": profile}, 1, _row(2, Vector3(0.5, 0.0, 0.5)), "reinforcement")
	assert_int(gu.models.size()).is_equal(2)
	await E2EBoot.settle(get_tree())


# === 2. THE UNIT DOCK — was RED: rebuild() only ever ran on army_spawned ====================

func test_a_runtime_unit_gets_a_card_in_the_unit_dock() -> void:
	if _main.unit_dock == null:
		return
	_main.unit_dock.rebuild()
	var before: int = _main.unit_dock._cards.size()
	var gu: GameUnit = _main.opr_army_manager.create_runtime_unit(
		{"opr_unit": _profile("Clan Rats", 2, [])}, 1, _row(2, Vector3(0.4, 0.0, 0.4)), "reinforcement")
	await _runner.simulate_frames(2)
	assert_bool(_main.unit_dock._cards.has(gu.unit_id)).is_true() \
		.override_failure_message("the dock has no card for the runtime unit — rebuild() never ran for it")
	assert_int(_main.unit_dock._cards.size()).is_equal(before + 1)
	await E2EBoot.settle(get_tree())


## Sort Table brings the imported armies back: the unit goes, its card too, also when it came out of a saved game.
func test_a_runtime_unit_leaves_with_a_sort(loaded: bool, test_parameters := [[false], [true]]) -> void:
	var mgr = _main.opr_army_manager
	var gu: GameUnit = mgr.create_runtime_unit({"opr_unit": _profile("Clan Rats", 2, [])}, 1, _row(2, Vector3(0.4, 0.0, 0.4)), "reinforcement")
	await _runner.simulate_frames(2)
	if loaded:
		var path := "user://e2e_reinforcement_%d.nml" % Time.get_ticks_usec()
		_tmp_saves.append(path)
		assert_int(_main.save_manager.save_game(path)).is_equal(OK)
		await _main.save_manager.load_game(path)
		await _runner.simulate_frames(4)
	assert_array([mgr.game_units.has(gu.unit_id), _main.unit_dock._cards.has(gu.unit_id)]).override_failure_message("fixture").is_equal([true, true])
	_main.object_manager.sort_table()
	await _runner.simulate_frames(2)
	assert_array([mgr.game_units.has(gu.unit_id), _main.unit_dock._cards.has(gu.unit_id)]).is_equal([false, false])
	await E2EBoot.settle(get_tree())


# === 3. SAVE + LOAD — was RED: a half-built unit is silently dropped ========================

func test_a_runtime_unit_survives_save_and_load_with_its_model_positions() -> void:
	var mgr = _main.opr_army_manager
	var positions := _row(3, Vector3(0.25, 0.0, -0.35))
	var gu: GameUnit = mgr.create_runtime_unit({
		"opr_unit": _profile("Clan Rats", 3, ["Tough(1)"]), "faction_folder": "ratmen_clans",
	}, 1, positions, "reinforcement")
	var uid: String = gu.unit_id
	await _runner.simulate_frames(2)

	var path := "user://e2e_reinforcement_%d.nml" % Time.get_ticks_usec()
	_tmp_saves.append(path)
	assert_int(_main.save_manager.save_game(path)).is_equal(OK)

	# The save file itself must carry the unit — proving it was not dropped at serialize time.
	var raw: String = FileAccess.get_file_as_string(path)
	assert_str(raw).contains(uid).override_failure_message("the runtime unit is not in the save file at all")

	await _main.save_manager.load_game(path)
	await _runner.simulate_frames(4)

	var loaded: GameUnit = mgr.game_units.get(uid)
	assert_object(loaded).is_not_null().override_failure_message("the runtime unit did not come back from the save")
	assert_int(loaded.models.size()).is_equal(3)
	assert_str(str(loaded.unit_properties.get("origin", ""))).is_equal("reinforcement") \
		.override_failure_message("the provenance stamp did not survive the round trip")
	for i in 3:
		var node: Node3D = (loaded.models[i] as ModelInstance).node
		assert_object(node).is_not_null().override_failure_message("model %d has no node after load" % i)
		assert_float(Vector2(node.global_position.x, node.global_position.z)
			.distance_to(Vector2(positions[i].x, positions[i].z))).is_less(0.01) \
			.override_failure_message("model %d came back at the wrong spot" % i)
	await E2EBoot.settle(get_tree())


# === 4. THE OFFER — "IS Shaken", the joined hero, and the copy losing the rule ==============

func test_the_offer_stands_for_as_long_as_the_unit_is_shaken() -> void:
	var u := _carrier("Clan Rats", 3)
	u.is_shaken = false
	_main.solo_begin_reinforcement(u)
	assert_int(SoloController.reinforcement_due_round(u)).is_equal(-1)
	assert_str(_log_text()).contains("neither Shaken nor destroyed")

	# Still Shaken two log lines later: the offer is not a one-frame window on "becomes Shaken".
	u.is_shaken = true
	_main.solo_begin_reinforcement(u)
	assert_int(SoloController.reinforcement_due_round(u)) \
		.is_equal(_main.opr_army_manager.current_round + 1)   # "at the beginning of the next round"
	assert_str(_log_text()).contains("is removed from the table as destroyed while Shaken")
	# The promise names the rule's own landing zone (3.6: fully within 9" of an edge, over 9" from every enemy), the
	# same words the arrival logs, never a number of its own.
	var zone_text: String = SoloController.reinforcement_zone_text(SoloController.reinforcement_zone_of(u))
	assert_str(_log_text()).contains("a fresh copy arrives %s at the start of round" % zone_text)
	# 3.6.0 army book: "place a new copy of it FULLY within 9\" of any table edge" - the word is the rule (no base may stick out).
	assert_str(zone_text).override_failure_message("the zone text drops the book's 'fully'").starts_with("fully within 9\" of a table edge")
	assert_str(_log_text()).override_failure_message("the promise still names the 3.5 strip (12\")").not_contains("within 12\"")
	assert_str((RadialMenu.reinforcement_items(u)[0] as RadialMenu.RadialMenuItem).tooltip).contains("returns %s at the start" % zone_text)
	assert_int(u.get_alive_count()).is_equal(0) \
		.override_failure_message("the unit is still standing — 'remove it from the table as destroyed' did not happen")
	await E2EBoot.settle(get_tree())


## The Reinforcement sacrifice removes the whole unit as destroyed at once; the core's withdraw empties every
## slot (`withdraw_as_destroyed`). Nobody picks casualties, so the table ranks none: it parks the models in their own
## slot order. A row of three ranks its middle body last (outermost first), so a ranked removal parks slots 0, 2, 1.
func test_the_sacrifice_ranks_no_casualties_it_parks_the_models_in_slot_order() -> void:
	var u := _carrier("Clan Rats", 3)
	u.is_shaken = true
	var parked: Array = []
	var spy := func(node: Node3D, dead: bool) -> void:
		for i in u.models.size():
			if dead and (u.models[i] as ModelInstance).node == node:
				parked.append(i)
	_main.opr_army_manager.loose_model_dead_changed.connect(spy)
	await _main.solo_begin_reinforcement(u)
	_main.opr_army_manager.loose_model_dead_changed.disconnect(spy)
	assert_array(parked).override_failure_message("parked %s: the sacrifice still ranks casualties" % str(parked)) \
		.is_equal([0, 1, 2])
	for m in u.models:
		assert_bool((m as ModelInstance).is_alive).is_false()
		assert_int((m as ModelInstance).wounds_current).is_equal(0)
	await E2EBoot.settle(get_tree())


func test_a_joined_hero_without_the_rule_blocks_it_out_loud() -> void:
	var u := _carrier("Clan Rats", 3)
	u.is_shaken = true
	var hero := _reg(E2EBoot.make_unit(_main, 1, "Warlord", [Vector3(0.1, 0.0, 0.0)]))
	hero.unit_properties["special_rules"] = ["Hero"]
	EquipmentDistributor.attach_hero_to_unit(hero, u)

	_main.solo_begin_reinforcement(u)

	assert_int(SoloController.reinforcement_due_round(u)).is_equal(-1) \
		.override_failure_message("the rule fired although a joined hero does not carry it")
	assert_str(_log_text()).contains("all models have this rule") \
		.override_failure_message("blocked SILENTLY — a rule that refuses without a line reads as broken")
	assert_str(_log_text()).contains("Warlord")
	await E2EBoot.settle(get_tree())


## Army books 3.6.1: "a unit where all models have this rule". No printed Hero has it, so a living one blocks the unit; once he has
## fallen every model left has it. When the whole unit is destroyed it is not noted who fell last, so the answer stays no.
func test_a_fallen_hero_blocks_no_shaken_unit(whole_unit: bool, test_parameters := [[false], [true]]) -> void:
	var u := _carrier("Clan Rats", 3)
	u.is_shaken = true
	var hero := _reg(E2EBoot.make_unit(_main, 1, "Warlord", [Vector3(0.1, 0.0, 0.0)]))
	hero.unit_properties["special_rules"] = ["Hero"]
	EquipmentDistributor.attach_hero_to_unit(hero, u)
	assert_str(SoloController.reinforcement_refusal(u)).contains("Warlord")
	for m: ModelInstance in hero.models + (u.models if whole_unit else []):
		m.apply_damage(m.wounds_current)

	await _main.solo_begin_reinforcement(u)

	if whole_unit:
		assert_str(_log_text()).contains("joined to Warlord, who does not have Reinforcement")
		assert_int(SoloController.reinforcement_due_round(u)).is_equal(-1)
	else:
		var due: int = _main.opr_army_manager.current_round + 1
		assert_int(SoloController.reinforcement_due_round(u)).override_failure_message(_log_text()).is_equal(due)
		assert_int(u.get_alive_count()).is_equal(0)
		await ArrivalFacade.reinforcement_round_start(_main, due)
		var copy: GameUnit = _copy_of(u)
		assert_object(copy).override_failure_message(_log_text()).is_not_null()
		if copy != null:
			assert_int(copy.get_alive_count()).is_equal(3)
			assert_array(copy.get_attached_heroes()).is_empty()
		assert_int(hero.get_alive_count()).is_equal(0)
	await E2EBoot.settle(get_tree())


## GF Ratmen Clans 3.6.1: Clan Backup belongs to the Stalkers. The fallen Clan Handler has no vote.
func test_stalkers_get_the_same_reinforcement_for_either_owner(pid: int, test_parameters := [[1], [2]]) -> void:
	var epoch := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 275
	_main.opr_army_manager.current_round = 2
	var squad := _carrier("Stalkers", 10, pid, ["Furious", "Scurry", "Reinforcement"])
	var hero := _reg(E2EBoot.make_unit(_main, pid, "Clan Handler", [Vector3(0.25, 0.0, 0.0)]))
	hero.unit_properties["special_rules"] = ["Hero", "Tough(3)", "Scurry"]
	EquipmentDistributor.attach_hero_to_unit(hero, squad)
	squad.is_shaken = true
	hero.models[0].apply_damage(hero.models[0].wounds_current)
	if pid == 1:
		await _main.solo_begin_reinforcement(squad)
	else:
		await ArrivalFacade.reinforcement_round_start(_main, 2)
	AiActRecorder.rules_epoch = epoch
	assert_int(SoloController.reinforcement_due_round(squad)).override_failure_message(_log_text()).is_equal(3)
	assert_int(hero.get_alive_count()).is_zero()
	await E2EBoot.settle(get_tree())


func test_the_returning_copy_really_loses_the_rule() -> void:
	var u := _carrier("Clan Rats", 3)
	u.is_shaken = true
	_main.solo_begin_reinforcement(u)
	var round_no: int = _main.opr_army_manager.current_round
	await ArrivalFacade.reinforcement_round_start(_main, round_no + 1)

	var copy: GameUnit = _copy_of(u)
	assert_object(copy).is_not_null()
	# Gone from the live rule list AND from the profile the unit card reads — not a hidden flag.
	assert_bool(CoreActivation.rules_core().rules_has_exact(AiEv.rules_view(copy, false), "Reinforcement")).is_false() \
		.override_failure_message("the copy still has Reinforcement — it could reinforce for ever")
	assert_array(copy.unit_properties["special_rules"]).not_contains(["Reinforcement"])
	var src := copy.source_data as OPRApiClient.OPRUnit
	assert_array(src.special_rules).not_contains(["Reinforcement"])
	# The bought upgrade DID come back.
	assert_array(src.upgrades).contains(["Clan Backup"])
	assert_str(_log_text()).contains("does not have Reinforcement")
	# ...and the original's own profile is untouched: the copy was independent.
	assert_array((u.source_data as OPRApiClient.OPRUnit).special_rules).contains(["Reinforcement"])
	await E2EBoot.settle(get_tree())


## The unit created by the last arrival (origin stamp), or null.
func _copy_of(original: GameUnit) -> GameUnit:
	for g in _main.opr_army_manager.get_all_game_units():
		var gu := g as GameUnit
		if gu != null and gu != original and str(gu.unit_properties.get("origin", "")) == "reinforcement":
			return gu
	return null


# === 5. THE ARRIVAL — the 12" strip, enemies allowed, the objective lock, the activation ====

func test_the_copy_lands_fully_within_twelve_inches_of_a_table_edge() -> void:
	var u := _carrier("Clan Rats", 3)
	u.is_shaken = true
	_main.solo_begin_reinforcement(u)
	await ArrivalFacade.reinforcement_round_start(_main, _main.opr_army_manager.current_round + 1)

	var copy: GameUnit = _copy_of(u)
	assert_object(copy).is_not_null()
	var trect := _table_rect()
	var margin: float = BAND_IN * INCH
	for m in copy.get_alive_models():
		var mi := m as ModelInstance
		var r: float = SoloController.model_base_radius_m(mi)
		assert_bool(ArrivalFacade.spot_in_edge_strip(mi.node.global_position, r, trect, margin)).is_true() \
			.override_failure_message("a model landed outside the 12\" edge strip at %s" % str(mi.node.global_position))
	await E2EBoot.settle(get_tree())


func test_every_table_edge_is_legal_including_the_enemys() -> void:
	# The book names a minimum distance from enemies for Ambush and deliberately does not here. So a
	# copy may land right under the enemy's nose, and the strip search must not invent a no-go ring.
	var trect := _table_rect()
	var margin: float = BAND_IN * INCH
	var r := 0.016
	var far_edge_spot := Vector3(0.0, 0.0, trect.end.y - r - 0.001)
	assert_bool(ArrivalFacade.spot_in_edge_strip(far_edge_spot, r, trect, margin)).is_true() \
		.override_failure_message("the enemy's own table edge was refused")
	# An enemy standing 2" away changes nothing: he is not a blocker unless the bases would overlap.
	var enemy_near := Vector3(2.0 * INCH, 0.0, trect.end.y - r - 0.001)
	var edge := {"zone": trect, "zone_kind": "edge_strip", "band_m": margin, "objectives": [Vector2(far_edge_spot.x, far_edge_spot.z)],
		"flying": false, "system": "gf"}
	var spots: Array = ArrivalFacade.core_arrival_spots(_main, edge, 1, r, [{"p": enemy_near, "r": r}])
	assert_int(spots.size()).is_equal(1)
	assert_float(Vector2(spots[0].x, spots[0].z).distance_to(Vector2(enemy_near.x, enemy_near.z))) \
		.is_greater(2.0 * r - 0.0001)


func test_the_arriving_copy_cannot_seize_but_does_activate() -> void:
	var u := _carrier("Clan Rats", 3)
	u.is_shaken = true
	_main.solo_begin_reinforcement(u)
	var arrival_round: int = _main.opr_army_manager.current_round + 1
	_main.opr_army_manager.current_round = arrival_round
	await ArrivalFacade.reinforcement_round_start(_main, arrival_round)

	var copy: GameUnit = _copy_of(u)
	assert_object(copy).is_not_null()
	# The objective lock reuses the Ambush stamp, so _solo_auto_seize's existing gate covers it.
	assert_int(int(copy.unit_properties.get("ambush_arrived_round", -1))).is_equal(arrival_round)
	var infos: Array = [{"player": 1, "shaken": false, "ambush_locked": true, "aircraft": false,
		"positions": [Vector3.ZERO], "radii": [0.016]}]
	var res: Dictionary = RoundHarness.seize(infos, [Vector3.ZERO], [0])
	assert_int(int((res.get("owners", [0]) as Array)[0])).is_equal(0) \
		.override_failure_message("the arriving copy seized an objective in its arrival round")
	# ...but it counts for this round's alternation exactly like an Ambush arrival.
	assert_bool(_main.solo_controller.is_eligible(copy)).is_true() \
		.override_failure_message("the copy arrived and cannot act — it must activate normally")
	assert_str(_log_text()).contains("cannot seize or contest objectives this round")
	await E2EBoot.settle(get_tree())


# === 6. PLATZNOT — the whole copy or none (RULING 08.12.b): a crowded strip never takes a short copy =====

func test_a_crowded_edge_takes_the_whole_copy_or_loses_the_return() -> void:
	var u := _carrier("Clan Rats", 4)
	u.is_shaken = true
	_main.solo_begin_reinforcement(u)
	# Blanket the whole strip with standing enemies so only a couple of gaps are left.
	var trect := _table_rect()
	var margin: float = BAND_IN * INCH
	var wall: Array = []
	var x: float = trect.position.x
	while x <= trect.end.x:
		var z: float = trect.position.y
		while z <= trect.end.y:
			if ArrivalFacade.spot_in_edge_strip(Vector3(x, 0.0, z), 0.016, trect, margin):
				wall.append(Vector3(x, 0.0, z))
			z += 0.9 * INCH
		x += 0.9 * INCH
	var blockers := _reg(E2EBoot.make_unit(_main, 2, "Wall", wall))
	for m in blockers.models:
		(m as ModelInstance).wounds_max = 1
		(m as ModelInstance).wounds_current = 1

	await ArrivalFacade.reinforcement_round_start(_main, _main.opr_army_manager.current_round + 1)

	var copy: GameUnit = _copy_of(u)
	var text := _log_text()
	if copy == null:
		# No room for the whole copy at its one moment: the return is lost, out loud, and not kept for later.
		assert_str(text).contains("so the return is lost")
		assert_int(SoloController.reinforcement_due_round(u)).is_equal(-1) \
			.override_failure_message("the promise kept its date")
	else:
		assert_int(copy.models.size()).override_failure_message("a short copy was placed").is_equal(4)
		assert_str(text).not_contains("forfeited")
	await E2EBoot.settle(get_tree())


# === 7. THE ALTERNATION — the round-start ordering race =====================================

func test_the_arrival_beat_runs_inside_round_start_before_eligibility_is_read() -> void:
	# The race the Ambush beat already solved by construction (main.gd:1846-1854): the round-start
	# sequence is AWAITED so every arrival is on the table before the one-shot human/AI eligibility
	# read. A copy that arrived after that read would be missing from the whole round's alternation.
	var u := _carrier("Clan Rats", 3, 2)          # NACHTMAHR's own unit
	u.is_shaken = true
	await ArrivalFacade.computer_withdrawal(_main, u)       # the computer's own withdrawal
	var next_round: int = _main.opr_army_manager.current_round + 1
	_main.opr_army_manager.current_round = next_round

	var before: int = _main.solo_controller.eligible_ai_units().size()
	await _main._solo_round_start(next_round)
	var after: int = _main.solo_controller.eligible_ai_units().size()

	var copy: GameUnit = _copy_of(u)
	assert_object(copy).is_not_null().override_failure_message("the round-start beat never ran the arrival")
	assert_int(after).is_equal(before + 1) \
		.override_failure_message("the copy is on the table but not eligible — the alternation would skip it all round")
	assert_bool(_main.solo_controller.eligible_ai_units().has(copy)).is_true()
	await E2EBoot.settle(get_tree())


func test_a_promise_survives_a_save_taken_before_the_copy_arrives() -> void:
	# The pending state rides in unit_properties on purpose, so it needs no schema of its own.
	var u := _carrier("Clan Rats", 3)
	u.is_shaken = true
	_main.solo_begin_reinforcement(u)
	var due: int = SoloController.reinforcement_due_round(u)
	assert_int(due).is_greater(0)

	var path := "user://e2e_reinforcement_promise_%d.nml" % Time.get_ticks_usec()
	_tmp_saves.append(path)
	assert_int(_main.save_manager.save_game(path)).is_equal(OK)
	await _main.save_manager.load_game(path)
	await _runner.simulate_frames(4)

	var loaded: GameUnit = _main.opr_army_manager.game_units.get(u.unit_id)
	assert_object(loaded).is_not_null()
	assert_int(SoloController.reinforcement_due_round(loaded)).is_equal(due) \
		.override_failure_message("the promised copy was forgotten across the save")
	await E2EBoot.settle(get_tree())


func test_a_pocket_too_small_for_the_whole_copy_takes_nothing() -> void:
	# The strip is blanketed by the carrier's own side (no enemy ring) except one 3x3 pocket: the whole 4-model copy
	# cannot land, a single model could. "A new copy of it" is the whole unit (RULING 08.12.b): nothing is placed.
	var u := _carrier("Clan Rats", 4)
	var trect := _table_rect()
	var margin: float = BAND_IN * INCH
	var hole := Vector2(trect.position.x + 0.9 * 20.0 * INCH, trect.position.y + 0.9 * 6.0 * INCH)
	var wall: Array = []
	var x: float = trect.position.x
	while x <= trect.end.x:
		var z: float = trect.position.y
		while z <= trect.end.y:
			var p := Vector3(x, 0.0, z)
			if ArrivalFacade.spot_in_edge_strip(p, 0.016, trect, margin) \
					and not (absf(x - hole.x) < 1.0 * INCH and absf(z - hole.y) < 1.0 * INCH):
				wall.append(p)
			z += 0.9 * INCH
		x += 0.9 * INCH
	_reg(E2EBoot.make_unit(_main, 1, "OwnWall", wall))
	var radii: Array = []
	for i in 4:
		radii.append(ArrivalFacade.reinforcement_model_radius(_main, u, i))
	var spots: Array = await ArrivalFacade.reinforcement_pick_spots(_main, u, radii, true)
	assert_array(spots).override_failure_message("a short copy was offered: %s" % str(spots)).is_empty()


## RULING 08.12.b through the round-start beat: the strip is full (an own unit blankets every edge-band point), so at
## the start of the due round there is no room for the whole copy and the return is LOST - the promise is cleared, the
## original counts as spent, one rule line says so, and nothing returns a round later. RED on main: the table kept
## the date and tried again every round.
func test_a_full_strip_loses_the_return_at_the_round_start() -> void:
	var u := _carrier("Clan Rats", 4)
	u.is_shaken = true
	_main.solo_begin_reinforcement(u)
	var due := SoloController.reinforcement_due_round(u)
	assert_int(due).is_greater(0)
	var trect := _table_rect()
	var margin: float = float(SoloController.reinforcement_zone_of(u)["edge_m"])
	var wall: Array = []
	var x: float = trect.position.x
	while x <= trect.end.x:
		var z: float = trect.position.y
		while z <= trect.end.y:
			var p := Vector3(x, 0.0, z)
			if ArrivalFacade.spot_in_edge_strip(p, 0.016, trect, margin):
				wall.append(p)
			z += 0.9 * INCH
		x += 0.9 * INCH
	_reg(E2EBoot.make_unit(_main, 1, "OwnWall", wall))
	_main.opr_army_manager.current_round = due
	await ArrivalFacade.round_start(_main, due)
	assert_object(_copy_of(u)).override_failure_message("a copy was placed in a full strip").is_null()
	assert_int(SoloController.reinforcement_due_round(u)).override_failure_message("the promise kept its date").is_equal(-1)
	assert_bool(bool(u.unit_properties.get("reinforcement_spent", false))).is_true()
	assert_str(_log_text()).contains("so the return is lost")
	_main.opr_army_manager.current_round = due + 1
	await ArrivalFacade.round_start(_main, due + 1)
	assert_object(_copy_of(u)).override_failure_message("the lost return came back a round later").is_null()


# === 8. A DESTROYED CARRIER ASKS FROM ITS PARKED MODEL OR THE ARMY TRAY =====================

func _destroyed_carrier(pid: int = 1) -> GameUnit:
	if not _main.opr_army_manager.army_trays.has(pid) or not is_instance_valid(_main.opr_army_manager.army_trays[pid]):
		_main.opr_army_manager._create_army_tray(pid, "Test Army P%d" % pid, Color(0.75, 0.35, 0.2))
	var u := _carrier("Clan Rats", 2, pid)
	for m in u.models:
		var mi := m as ModelInstance
		mi.is_alive = false
		mi.wounds_current = 0
		_main.opr_army_manager.set_loose_model_dead(mi.node, pid, true, u.unit_id)
	await E2EBoot.settle(get_tree())
	return u


func _menu() -> RadialMenu:
	return _main.radial_menu_controller.radial_menu


func _open_menu_on(objects: Array) -> void:
	_main.object_manager.context_menu_requested.emit(Vector2(960, 520), objects)
	await get_tree().create_timer(0.2).timeout
	await _runner.simulate_frames(2)


func _menu_item(id: String) -> RadialMenu.RadialMenuItem:
	for it in _menu()._items:
		if (it as RadialMenu.RadialMenuItem).id == id:
			return it
	return null


func _menu_ids() -> Array:
	var out: Array = []
	for it in _menu()._items:
		out.append(str((it as RadialMenu.RadialMenuItem).id))
	for it in (_menu().get("_tier") if _menu().get("_tier") != null else []):
		out.append(str((it as RadialMenu.RadialMenuItem).id))
	return out


func _reach_point(id: String) -> Vector2:
	var m := _menu()
	var tier: Variant = m.get("_tier")
	if tier != null:
		var k := 0
		for it in tier:
			if str((it as RadialMenu.RadialMenuItem).id) == id:
				return m.get_global_transform_with_canvas() * (m.get("_pills")[k] as Rect2).get_center()
			k += 1
	var n := m._items.size()
	for i in n:
		if (m._items[i] as RadialMenu.RadialMenuItem).id == id:
			var a := -PI / 2.0 + i * TAU / n
			var local := m._center_pos + Vector2(cos(a), sin(a)) * (m.menu_radius + m.center_radius) / 2.0
			return m.get_global_transform_with_canvas() * local
	return Vector2.INF


func _pick(id: String) -> bool:
	var vp := _menu().get_viewport()
	if _menu_ids().has(id) and _menu().get("_tier") != null:
		E2EBoot.motion_canvas(vp, _reach_point("more"))
		await _runner.simulate_frames(1)
	var at := _reach_point(id)
	if at == Vector2.INF:
		return false
	_picked.clear()
	E2EBoot.motion_canvas(vp, at)
	await _runner.simulate_frames(1)
	E2EBoot.click_canvas(vp, at, true)
	E2EBoot.click_canvas(vp, at, false)
	await _runner.simulate_frames(5)
	return _picked == [id]


## The player never withdraws the computer's unit by hand: the ring keeps the entry but refuses it, offline and while the
## computer plays. The computer's own withdrawal at the round start calls the sacrifice directly, as before.
func test_a_computer_carrier_cannot_be_withdrawn_by_the_player(playing: bool, test_parameters := [[false], [true]]) -> void:
	var u := _carrier("Clan Rats", 3, 2)          # NACHTMAHR's own unit
	u.is_shaken = true
	SoloHarness.hold_ai_reply(_main, playing)
	await _open_menu_on([(u.models[0] as ModelInstance).node])
	var item := _menu_item("reinforce")
	assert_object(item).override_failure_message(
		"a Shaken computer carrier offered no Reinforce entry at all: %s" % [_menu_ids()]).is_not_null()
	if item == null:
		return
	assert_bool(item.enabled).override_failure_message("the player may withdraw the computer's unit (playing=%s)" % playing).is_false()
	assert_str(item.tooltip).contains("NACHTMAHR")
	_main.radial_menu_controller.radial_menu.action_selected.emit("reinforce", {"game_unit": u})
	await _runner.simulate_frames(10)
	assert_int(u.get_alive_count()).override_failure_message("the computer's unit left the table").is_equal(3)
	assert_int(SoloController.reinforcement_due_round(u)).is_equal(-1)
	assert_str(_log_text()).contains("NACHTMAHR plays this unit")
	SoloHarness.hold_ai_reply(_main, false)
	await E2EBoot.settle(get_tree())


func test_the_computers_own_withdrawal_still_makes_its_promise() -> void:
	var u := _carrier("Clan Rats", 3, 2)
	u.is_shaken = true
	await ArrivalFacade.computer_withdrawal(_main, u)
	assert_int(u.get_alive_count()).is_zero()
	assert_int(SoloController.reinforcement_due_round(u)).is_equal(_main.opr_army_manager.current_round + 1)
	await E2EBoot.settle(get_tree())


## While the computer plays, a Shaken target stays on the table: taking it off would pull it out of the computer's attack.
## Once the computer's activation has finished, its owner may still withdraw it.
func test_a_target_cannot_leave_during_the_computers_activation() -> void:
	var u := _carrier("Clan Rats", 3)
	u.is_shaken = true
	SoloHarness.hold_ai_reply(_main, true)
	await _open_menu_on([(u.models[0] as ModelInstance).node])
	var item := _menu_item("reinforce")
	assert_object(item).override_failure_message(
		"a human Shaken carrier offered no Reinforce entry: %s" % [_menu_ids()]).is_not_null()
	if item == null:
		return
	assert_bool(item.enabled).override_failure_message("a target may vanish while the computer plays").is_false()
	assert_str(item.tooltip).is_equal(ActionReservation.COMPUTER_PLAYS)
	_main.radial_menu_controller.radial_menu.action_selected.emit("reinforce", {"game_unit": u})
	await _runner.simulate_frames(10)
	assert_int(u.get_alive_count()).override_failure_message("the target vanished in the computer's activation").is_equal(3)
	assert_int(SoloController.reinforcement_due_round(u)).is_equal(-1)
	assert_str(_log_text()).contains(ActionReservation.COMPUTER_PLAYS)
	SoloHarness.hold_ai_reply(_main, false)
	await E2EBoot.settle(get_tree())
	_main.radial_menu_controller.radial_menu.action_selected.emit("reinforce", {"game_unit": u})
	await _runner.simulate_frames(10)
	assert_int(u.get_alive_count()).override_failure_message("the unit could not be withdrawn after the computer finished").is_zero()
	assert_int(SoloController.reinforcement_due_round(u)).is_equal(_main.opr_army_manager.current_round + 1)
	await E2EBoot.settle(get_tree())


func test_a_destroyed_carrier_can_reinforce_from_its_parked_model() -> void:
	var u := await _destroyed_carrier()
	await _open_menu_on([(u.models[0] as ModelInstance).node])
	var item := _menu_item("reinforce")
	assert_object(item).override_failure_message(
		"a destroyed carrier's parked model offered no Reinforce: %s" % [_menu_ids()]).is_not_null()
	if item == null:
		return
	assert_bool(item.enabled).is_true()
	assert_bool(await _pick("reinforce")).override_failure_message("real Reinforce pick on the parked model failed").is_true()
	assert_int(SoloController.reinforcement_due_round(u)) \
		.is_equal(_main.opr_army_manager.current_round + 1)
	assert_str(_log_text()).contains("is removed from the table as destroyed (it was already destroyed)")
	await E2EBoot.settle(get_tree())


func test_a_destroyed_carrier_can_reinforce_from_the_army_tray() -> void:
	var u := await _destroyed_carrier()
	var tray: Node3D = _main.opr_army_manager.army_trays[1]
	await _open_menu_on([tray])
	var id := "reinforce_unit_%s" % u.unit_id
	var item := _menu_item(id)
	assert_object(item).override_failure_message(
		"a destroyed carrier's army tray offered no Reinforce: %s" % [_menu_ids()]).is_not_null()
	if item == null:
		return
	assert_bool(item.enabled).is_true()
	assert_object(_menu_item("return_unit_%s" % u.unit_id)).override_failure_message(
		"the army tray's Return entry disappeared").is_not_null()
	assert_bool(await _pick(id)).override_failure_message("real Reinforce pick on the army tray failed").is_true()
	assert_int(SoloController.reinforcement_due_round(u)) \
		.is_equal(_main.opr_army_manager.current_round + 1)
	assert_str(_log_text()).contains("is removed from the table as destroyed (it was already destroyed)")
	await E2EBoot.settle(get_tree())


func test_a_destroyed_computer_carrier_cannot_be_withdrawn_from_the_army_tray(playing: bool, test_parameters := [[false], [true]]) -> void:
	var u := await _destroyed_carrier(2)
	SoloHarness.hold_ai_reply(_main, playing)
	var tray: Node3D = _main.opr_army_manager.army_trays[2]
	await _open_menu_on([tray])
	var id := "reinforce_unit_%s" % u.unit_id
	var item := _menu_item(id)
	assert_object(item).override_failure_message(
		"a destroyed computer carrier's army tray offered no Reinforce: %s" % [_menu_ids()]).is_not_null()
	if item == null:
		return
	assert_bool(item.enabled).override_failure_message("the player may withdraw the computer's unit from the army tray (playing=%s)" % playing).is_false()
	assert_str(item.tooltip).contains("NACHTMAHR")
	_main.radial_menu_controller.radial_menu.action_selected.emit(id, {})
	await _runner.simulate_frames(10)
	assert_int(SoloController.reinforcement_due_round(u)).is_equal(-1)
	assert_str(_log_text()).contains("NACHTMAHR plays this unit")
	SoloHarness.hold_ai_reply(_main, false)
	await E2EBoot.settle(get_tree())


func test_a_human_carrier_cannot_be_withdrawn_from_the_army_tray_while_the_computer_plays() -> void:
	var u := await _destroyed_carrier()
	SoloHarness.hold_ai_reply(_main, true)
	var tray: Node3D = _main.opr_army_manager.army_trays[1]
	await _open_menu_on([tray])
	var id := "reinforce_unit_%s" % u.unit_id
	var item := _menu_item(id)
	assert_object(item).override_failure_message(
		"a human carrier's army tray offered no Reinforce: %s" % [_menu_ids()]).is_not_null()
	if item == null:
		return
	assert_bool(item.enabled).override_failure_message("a target may vanish from the army tray while the computer plays").is_false()
	assert_str(item.tooltip).is_equal(ActionReservation.COMPUTER_PLAYS)
	_main.radial_menu_controller.radial_menu.action_selected.emit(id, {})
	await _runner.simulate_frames(10)
	assert_int(SoloController.reinforcement_due_round(u)).is_equal(-1)
	assert_str(_log_text()).contains(ActionReservation.COMPUTER_PLAYS)
	SoloHarness.hold_ai_reply(_main, false)
	await E2EBoot.settle(get_tree())
