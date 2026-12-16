extends GdUnitTestSuite
## Compare the live writers with a real volley from the same pre-award board.
## Older recordings keep the aggregate. Newer results identify the rule that earned each marker.
const Boot := preload("res://test/e2e/e2e_boot.gd")
const Growth := preload("res://test/support/growth_harness.gd")
const Table := preload("res://test/parity/parity_table.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "dwarf_guilds", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 10, "rules": []}
var _runner: GdUnitSceneRunner
var _root_before: Array
var _main: Node
var _core: Object
var _markers: Array
var _handles: Array = []
var _epoch_before: int


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_markers = SoloController.mission_markers
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 2
	SoloHarness.start(_main, [2])
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)
	_core = _main.solo_controller._core_node_ready()


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	for h in _handles:
		_core.release(h)
	_handles.clear()
	SoloController.mission_markers = _markers
	CoreActivation.reset_all(_main)
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_core = null
	_main = null
	_runner = null


func _attacker(rule: String, faction := "dwarf_guilds") -> GameUnit:
	return Table._make_unit(_main, SIDE.merged({"player": 2, "name": "Att", "models": 10, "x_in": 0.0,
		"rules": [rule], "faction_folder": faction}, true), RIFLE)


func _target(n := 5) -> GameUnit:
	return Table._make_unit(_main, SIDE.merged({"player": 1, "name": "Def", "models": n, "x_in": 12.0}), {})


func _volley(att: GameUnit, foe: GameUnit) -> Dictionary:
	var h := CoreActivation.capture(_main)
	assert_int(h).is_not_equal(0)
	_handles.append(h)
	var t := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": foe.unit_id}]
	for i in 64:
		var r: Dictionary = _core.step_activation(h, att.unit_id, t, false)
		if r.step != "need_roll":
			assert_int(int(r.get("handle", 0))).override_failure_message(str(r.get("reason", r.step))).is_not_equal(0)
			_handles.append(r.handle)
			var rows := {"before": h, "after": r.handle}
			for row in r.delta:
				rows[row.unit] = row
			return rows
		var faces := []
		faces.resize(r.faces)
		faces.fill(1 if r.kind in ["defense", "morale"] else 6)
		t.append({"t": "faces", "faces": faces})
	fail("volley did not finish")
	return {}


func _total(unit: GameUnit) -> int:
	return int(AiActRecorder._ledger_of(unit).get("growth", 0))


func _after(rows: Dictionary, owner: GameUnit, before: int) -> int:
	# An unchanged unit has no delta row. A changed row always carries the absolute total.
	return int(rows[owner.unit_id].growth_markers) if rows.has(owner.unit_id) else before


func test_kill_credits_both_joined_owners_up_to_their_own_cap() -> void:
	var att := _attacker("Precision Frenzy")
	var hero := Table._make_unit(_main, SIDE.merged({"player": 2, "name": "Hero", "models": 1,
		"x_in": -1.5, "rules": ["Hero", "Precision Frenzy"]}, true), {})
	att.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = att
	var foe := _target()
	# Reset the target by taking a fresh snapshot each time. Only award counters carry over.
	hero.unit_properties["growth_precision_frenzy"] = 1
	for expected in [[1, 2], [2, 2], [2, 2]]:
		var before := [_total(att), _total(hero)]
		var rows := _volley(att, foe)
		assert_int(rows[foe.unit_id].alive).is_equal(0)
		Growth.credit_kill(_main, att)
		for i in 2:
			var owner: GameUnit = [att, hero][i]
			var count := _after(rows, owner, before[i])
			assert_int(count).is_equal(expected[i])
			assert_int(_total(owner)).is_equal(count)
	att.unit_properties.erase("attached_heroes")
	hero.unit_properties.erase("attached_to")


func test_printed_then_granted_growth_keeps_the_first_rating_and_both_aliases() -> void:
	var att := _attacker("Piercing Growth (+3)", "alien_hives")
	att.unit_properties.special_rules.append_array([{"name": "Piercing Growth(5)"}, "Unmapped", "Scout"])
	att.unit_properties["item_grants"] = {"first": ["Piercing Growth(9)", "Regenerative Strength"],
		"second": ["Regenerative Strength(4)"]}
	att.unit_properties["growth_piercing_growth"] = 3
	var rows := RulesRegistry.unit_rules_of_primitive(att, "Growth Markers")
	assert_array(rows).has_size(2)
	if rows.size() != 2:
		return
	assert_array([rows[0].name, rows[0].rating, rows[1].name, rows[1].rating]).is_equal(
		["Piercing Growth", 3, "Regenerative Strength", 0])
	assert_dict(rows[0].params).is_equal({"per_round": true, "max_markers": 4.0, "ap_per_two": 1.0})
	assert_dict(rows[1].params).is_equal({"on_ignore_wound": true, "attacks_per_marker": 1.0, "scope": "one_melee_weapon"})
	assert_array(RulesRegistry.unit_rules_of_primitive(att, "")).is_empty()
	assert_array(RulesRegistry.unit_rules_of_primitive(null, "Growth Markers")).is_empty()
	# Alien Hives 3.6.1, Piercing Growth gives AP(+1) per two tokens.
	var bonus := Growth.attack_bonus(_main, att)
	assert_array(bonus.ap_names).is_equal(["Piercing Growth"])
	assert_int(bonus.ap).is_equal(1)
	assert_int(Growth.facet_bonus(_main, rows[0].params, "ap", 3)).is_equal(bonus.ap)


func test_two_growth_keys_cannot_receive_an_unattributed_kill() -> void:
	AiActRecorder.rules_epoch = 144
	var att := _attacker("Piercing Frenzy", "dark_elf_raiders")
	att.unit_properties["item_grants"] = {"item": ["Regenerative Strength"]}
	att.unit_properties["growth_regenerative_strength"] = 1
	var foe := _target()
	var rows := _volley(att, foe)
	var award: Dictionary = rows[att.unit_id]
	assert_int(rows[foe.unit_id].alive).is_equal(0)
	assert_int(award.growth_markers).is_equal(2)
	await assert_error(func(): CoreActivation._land_growth(_main, att, award)).is_push_error(
		"CoreActivation.land_delta: Att holds 2 Growth markers in the core (table 1) but carries 2 Growth Markers rules")
	assert_int(_total(att)).is_equal(1)
	Growth.credit_kill(_main, att)
	assert_int(_total(att)).is_equal(2)
	# Prior recordings counted a wound marker against the kill cap on the second wipe.
	var before := _total(att)
	var next := _volley(att, foe)
	assert_int(next[foe.unit_id].alive).is_equal(0)
	Growth.credit_kill(_main, att)
	assert_int(_after(next, att, before)).is_equal(2)
	assert_array([att.unit_properties.growth_piercing_frenzy, att.unit_properties.growth_regenerative_strength]).is_equal([2, 1])


func test_two_kills_and_one_ignored_wound_round_trip_from_epoch_145() -> void:
	# No epoch override: the shipped stamp plays the separate balances.
	var att := _attacker("Piercing Frenzy", "dark_elf_raiders")
	att.unit_properties["item_grants"] = {"item": ["Regenerative Strength"]}
	att.unit_properties["growth_regenerative_strength"] = 1
	var foe := _target()
	for kills in [1, 2, 2]:
		var before := _total(att)
		var rows := _volley(att, foe)
		assert_int(rows[foe.unit_id].alive).is_equal(0)
		assert_int(_after(rows, att, before)).is_equal(kills + 1)
		if rows.has(att.unit_id):
			var award: Dictionary = rows[att.unit_id]
			assert_dict(award.get("growth_by_rule", {})).is_equal({"Piercing Frenzy": kills, "Regenerative Strength": 1})
			CoreActivation._land_growth(_main, att, award)
			CoreActivation._land_growth(_main, att, award)
		assert_int(int(att.unit_properties.get("growth_piercing_frenzy", 0))).is_equal(kills)
		assert_int(att.unit_properties.growth_regenerative_strength).is_equal(1)


func test_an_arrival_swept_at_round_start_does_not_tick_again_in_the_volley() -> void:
	var att := _attacker("Piercing Growth", "alien_hives")
	att.unit_properties["ambush_arrived_round"] = _main.opr_army_manager.current_round
	att.unit_properties["growth_piercing_growth"] = 2
	var foe := _target()
	for expected in [3, 4, 4]:
		Growth.sweep_round(_main)
		assert_int(_total(att)).is_equal(expected)
		var rows := _volley(att, foe)
		assert_int(rows[foe.unit_id].alive).is_equal(0)
		assert_int(_after(rows, att, _total(att))).is_equal(expected)
		_main.opr_army_manager.current_round += 1


func _holder(h: int) -> String:
	var report: Dictionary = _core.round_end(h, {})
	_handles.append(report.handle)
	return str(report.markers[0].carried_by)


func test_shaken_after_arrival_drops_the_marker_once() -> void:
	var att := _attacker("Precision Frenzy")
	var foe := _target(16)
	foe.unit_properties["ambush_arrived_round"] = _main.opr_army_manager.current_round
	_main.terrain_overlay.update_objectives([foe.models[0].node.global_position])
	SoloController.mission_markers = [{"carry": true, "carried_by": foe.unit_id}]
	var rows := _volley(att, foe)
	assert_bool(rows[foe.unit_id].shaken).is_true()
	assert_str(_holder(rows.before)).is_equal(foe.unit_id)
	assert_str(_holder(rows.after)).is_empty()
	for already in [false, true]:
		Growth.apply_shaken(_main, foe, already)
		assert_str(SoloController.mission_markers[0].carried_by).is_empty()
		var drops := 0
		for entry in _main.battle_log.entries():
			if "Relic dropped by Def (shaken)" in str(entry.text):
				drops += 1
		assert_int(drops).is_equal(1)
