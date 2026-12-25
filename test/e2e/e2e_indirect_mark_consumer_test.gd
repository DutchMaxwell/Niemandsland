extends GdUnitTestSuite
## Indirect Mark (STANDALONE_SWEEP row "Indirect Mark", CORE-ONLY) — the table consumes the
## mark's "Indirect" grant the way the core does (volley sight seam + AI targeting gate:
## mods::granted_vs(state, ti, "Indirect"), gated EPOCH_6_TABLE_RULES).
##
## Book (gf 1 book): once per activation, before attacking, the pick marks one enemy unit within 18" in
## sight, and friendly units get Indirect against it once (the next time the effect would apply). The
## pick already lands its once-record on the MARKED ENEMY (#845 option (b),
## beneficiary "attackers", main.gd _solo_apply_vs_marks) — but nothing read it: "Indirect" was
## not in the core's granted rules and the targeting-time gates only read the shooter's own token
## (SoloController.granted_indirect_of). The marked enemy stayed untargetable without line of
## sight and the mark was spent for nothing.
##
## Fixture: the REAL mark path (_solo_apply_vs_marks over a synthetic gf/testfac registry map,
## the e2e_vs_mark_los_test.gd pattern) places the record in the open; the wall (same
## _wall_between shape) then blocks the lane for the marking side's friendly shooter — the
## grant's own scenario ("next time the effect would apply").

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2])   # plan 2.2: no implicit NACHTMAHR — this table designates player 2 explicitly


func after_test() -> void:
	RulesRegistry.reset_cache()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## A solid container block painted across the bearer-target lane — the same synthetic-terrain
## idiom as e2e_vs_mark_los_test.gd's proven wall/patch helpers (the volume cache is dropped by
## hand because painting straight into grid_cells skips every registration seam).
func _wall_between(o: Node3D) -> void:
	for i in range(31):
		var t := float(i) / 30.0
		var p := Vector3(-0.12, 0.0, 0.0).lerp(Vector3(0.12, 0.0, 0.0), t)
		for side: float in [-0.01, 0.01]:   # the models stand on a grid line: the cells on both sides of it
			o.grid_cells[o.world_to_cell(p + Vector3(0, 0, side))] = o.TerrainType.CONTAINER
	o._sight_dirty = true


## Synthetic map: the registry entry's own shape (gf/robot_legions "Indirect Mark": the Utility
## Buff primitive, vs_target, grants_rule "Indirect", scope shooting, once, 18", needs_los).
func _inject_mark_map() -> void:
	RulesRegistry.reset_cache()
	RulesRegistry._cache["gf"] = {"factions": {"testfac": {
		"Indirect Mark": {"primitive": "Utility Buff", "params": {"vs_target": true,
			"grants_rule": "Indirect", "scope": "shooting", "range_in": 18.0}},
	}}, "common": {}}


## Bearer (player 1, carries "Indirect Mark", armed with a plain long gun) and its would-be
## target (player 2), 0.6 m ≈ 23.6" apart — inside the mark's 18"... no: inside the GUN's reach
## but a hair over the mark's band, so the mark is placed with dist_in passed explicitly (6.0),
## the way e2e_vs_mark_los_test.gd keeps the range gate out of the LOS question.
func _bearer_and_target() -> Array:
	var bearer := E2EBoot.make_unit(_main, 1, "Bearer", [Vector3(-0.3, 0, 0)])
	bearer.unit_properties["game_system"] = "gf"
	bearer.unit_properties["faction_folder"] = "testfac"
	bearer.unit_properties["special_rules"] = ["Indirect Mark"]
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Long Gun"
	w.range_value = 36
	w.attacks = 2
	w.count = 1
	var src := OPRApiClient.OPRUnit.new()
	var ws: Array[OPRApiClient.OPRWeapon] = [w]
	src.weapons = ws
	bearer.source_type = "opr"
	bearer.source_data = src
	var target := E2EBoot.make_unit(_main, 2, "Marked", [Vector3(0.3, 0, 0)])
	target.unit_properties["game_system"] = "gf"
	target.unit_properties["faction_folder"] = "testfac"
	_main.opr_army_manager.game_units[bearer.unit_id] = bearer
	_main.opr_army_manager.game_units[target.unit_id] = target   # the NML-949 mirror walks the manager
	_main.opr_army_manager.current_round = 1
	return [bearer, target]


## The grants of the mark path exactly where #845 option (b) puts them: attacker-side records
## on the TARGET (read back through SoloHarness.chain_spell_records).
func _attacker_records(member: GameUnit) -> Array:
	var out: Array = []
	for m in SoloHarness.chain_spell_records(_main, member):
		if str((m as Dictionary).get("beneficiary", "")) == "attackers":
			out.append(str((m as Dictionary).get("grants_rule", "")))
	return out


func _log_text() -> String:
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


# --- CONTROLS (green before and after the fix; declared first, see the discovery-order note
# --- in e2e_vs_mark_los_test.gd). ---------------------------------------------------------------

func test_control_an_unmarked_enemy_stays_illegal_behind_the_wall() -> void:
	_inject_mark_map()
	_wall_between(_main.terrain_overlay)
	var pair := _bearer_and_target()
	var bearer: GameUnit = pair[0]
	var target: GameUnit = pair[1]
	assert_int(_main._solo_sighted_count(bearer, target, 36)) \
		.override_failure_message("control fixture: the wall must block the lane — without a real " +
			"sight blocker the marked case below proves nothing") \
		.is_equal(0)
	var why: String = SoloHarness.target_check(_main, bearer, target)
	assert_str(why) \
		.override_failure_message("control fixture: WITHOUT the mark the enemy behind the sight " +
			"blocker must stay an illegal target (refusal: '%s')" % why) \
		.is_not_empty()


# --- THE DEFECT (RED until the consumer lands). --------------------------------------------------

func test_a_marked_enemy_behind_a_sight_blocker_becomes_a_legal_shooting_target() -> void:
	# The book's own sequence: the bearer picks the enemy IN LINE OF SIGHT (the mark lands),
	# then the next friendly volley against the marked enemy waives the LOS test — ONCE.
	_inject_mark_map()
	var pair := _bearer_and_target()
	var bearer: GameUnit = pair[0]
	var target: GameUnit = pair[1]
	SoloHarness.land_vs_mark(_main, bearer, target)
	_wall_between(_main.terrain_overlay)
	assert_int(_main._solo_sighted_count(bearer, target, 36)) \
		.override_failure_message("fixture: the sight blocker must be real even for the marked case") \
		.is_equal(0)
	var why: String = SoloHarness.target_check(_main, bearer, target)
	assert_str(why) \
		.override_failure_message("STANDALONE_SWEEP Indirect Mark — the marked enemy behind a sight " +
			"blocker must be a LEGAL shooting target for the marking side (the mark's attackers-side " +
			"once-record names \"Indirect\"), but the per-target validity gate refused: '%s'" % why) \
		.is_empty()


func test_the_marks_record_arms_the_volleys_indirect_facet() -> void:
	# The volley half: with the mark on the target the shooter's granted rules carry "Indirect"
	# (AiSpell.granted_rules_of -> the core's table_granted_rules), the rule weapon-level Indirect
	# rides (sight waiver, cover ignored, moved -1), once.
	_inject_mark_map()
	var pair := _bearer_and_target()
	var bearer: GameUnit = pair[0]
	var target: GameUnit = pair[1]
	SoloHarness.land_vs_mark(_main, bearer, target)
	var granted: PackedStringArray = AiSpell.granted_rules_of(bearer, target, true)
	assert_array(Array(granted)).override_failure_message(
		"STANDALONE_SWEEP Indirect Mark — the mark's attackers-side record must grant Indirect to " +
		"the shooter (grants: %s) — LOS waiver, cover ignored and moved -1 all read that rule" % str(granted)) \
		.contains(["Indirect"])


func test_the_ai_can_pick_the_marked_enemy_without_line_of_sight() -> void:
	# The AI targeting half (the core's own second consumer, sim.rs AI targeting gate): the
	# marked enemy is a LEGAL target for the AI's target pick without sight.
	_inject_mark_map()
	var pair := _bearer_and_target()
	var bearer: GameUnit = pair[0]
	var target: GameUnit = pair[1]
	SoloHarness.land_vs_mark(_main, bearer, target)
	_wall_between(_main.terrain_overlay)
	var picked: GameUnit = _main.solo_controller.best_shoot_target_now(bearer)
	assert_object(picked) \
		.override_failure_message("STANDALONE_SWEEP Indirect Mark — the AI target pick must accept the " +
			"marked enemy behind the sight blocker (the mark's once-record names \"Indirect\"); got: %s"
			% (str(picked.get_name()) if picked != null else "null")) \
		.is_equal(target)


func test_human_hold_selector_stays_available_for_indirect_marks_and_advance_still_refuses() -> void:
	_inject_mark_map()
	var pair := _bearer_and_target()
	var bearer: GameUnit = pair[0]
	var target: GameUnit = pair[1]
	assert_bool(CoreActivation.can_select_hold(bearer, _main)).is_false()
	SoloHarness.land_vs_mark(_main, bearer, target)
	assert_bool(CoreActivation.can_select_hold(bearer, _main)).is_true()
	_wall_between(_main.terrain_overlay)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	var why_adv: String = SoloHarness.target_check(_main, bearer, target)
	assert_str(why_adv).contains("Indirect needs a declared Hold")
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.OFF)
	assert_str(SoloHarness.target_check(_main, bearer, target)).is_empty()
	# Ancestral Guidance ("Indirect weapons", EPOCH_170_MARKED_TARGET_SPELLS) opens the same Hold selector.
	var ag_target := E2EBoot.make_unit(_main, 2, "Guided", [Vector3(0.3, 0, 0.2)])
	ag_target.unit_properties["game_system"] = "aof"
	_main.opr_army_manager.game_units[ag_target.unit_id] = ag_target
	target.unit_properties.erase("spell_records")
	_main._solo_spell_mods.erase(target.get_instance_id())
	assert_bool(CoreActivation.can_select_hold(bearer, _main)).is_false()
	ag_target.unit_properties["spell_records"] = [{"spell": "Ancestral Guidance", "grants_rule": "Indirect weapons",
		"beneficiary": "attackers", "scope": "shooting", "duration": "once"}]
	assert_bool(CoreActivation.can_select_hold(bearer, _main)).is_true()
