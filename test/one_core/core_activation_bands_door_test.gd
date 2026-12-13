extends GdUnitTestSuite
## The AI activation's working bands door (`NmlCore.activation_bands`, `CoreActivation.activation_bands`): the core adds every
## band rule (Musician here), the activation's own choices handed in (the rolled Bounding inches, the spent Speed Feat, the
## Versatile Reach pick) and what the TARGET carries (the attackers-side Rapid Charge Mark, Melee Shrouding). `_act` takes ONE
## board per activation for the bands, the Speed Feat door and the charge gate, and frees it: no core handle outlives `_act`.

const IN2M := 0.0254


func before_test() -> void:
	SoloController.fast_planner = false
	SoloController.fast_planner_guard = SoloController.FAST_PLANNER_GUARD


func _unit(pid: int, unit_name: String, x_in: float, rules: Array, faction := "dark_elves") -> GameUnit:
	var unit := GameUnit.new()
	unit.unit_id = unit_name.to_lower()
	unit.unit_properties = {"player_id": pid, "name": unit_name, "quality": 4, "defense": 4, "special_rules": rules,
		"game_system": "aof", "faction_folder": faction, "base_is_oval": false, "base_width_mm": 32, "base_depth_mm": 32,
		"base_size_round": 32}
	var model := ModelInstance.new()
	model.is_alive = true
	model.unit = unit
	var node := Node3D.new()
	add_child(node)
	node.global_position = Vector3(x_in * IN2M, 0, 0)
	model.node = node
	unit.models.append(model)
	var source := OPRApiClient.OPRUnit.new()
	var weapon := OPRApiClient.OPRWeapon.new()
	weapon.name = "CCW"
	weapon.range_value = 0
	weapon.attacks = 3
	weapon.count = 1
	source.weapons.append(weapon)
	unit.source_type = "opr"
	unit.source_data = source
	return unit


func _controller(units: Array) -> SoloController:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	for unit in units:
		army.game_units[(unit as GameUnit).unit_id] = unit
	army.current_round = 1
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	return solo


func _bands(solo: SoloController, unit: GameUnit, target: GameUnit, bounding_in: float, feat: Dictionary, vr_in := 0.0) -> Dictionary:
	var h := CoreActivation.capture_sc(solo)
	assert_int(h).override_failure_message("no core board").is_not_equal(0)
	var d := CoreActivation.activation_bands(solo, h, unit, target, bounding_in, feat, vr_in)
	solo._core_node_ready().release(h)
	assert_bool(bool(d.get("ok", false))).override_failure_message(str(d)).is_true()
	return d


func test_activation_preview_keeps_choices_without_borrowing_a_targets_modifiers() -> void:
	var mover := _unit(2, "Mover", 0.0, ["Melee Shrouding"])
	var foe := _unit(1, "Foe", 20.0, [])
	var solo := _controller([mover, foe])
	var core: Object = solo._core_node_ready()
	var before := int(core.live_handles())
	var h := CoreActivation.move_board(solo)
	var query := func(id: int, actor: String, target: String) -> Dictionary:
		return core.activation_bands(id, actor, target, 3.0, 2.0, 4.0, 2.0, AiActRecorder.rules_epoch)
	var preview: Dictionary = query.call(h, mover.unit_id, "")
	var named: Dictionary = query.call(h, mover.unit_id, foe.unit_id)
	var self_target: Dictionary = query.call(h, mover.unit_id, mover.unit_id)
	var unknown: Dictionary = query.call(h, mover.unit_id, "missing")
	var absent: Dictionary = query.call(h, "missing", "")
	var blank := CoreActivation.activation_bands(solo, h, mover, GameUnit.new(), 0.0, {})
	core.release(h)
	var stale: Dictionary = query.call(h, mover.unit_id, "")
	assert_int(int(core.live_handles())).is_equal(before)
	assert_bool(unknown.ok).is_false()
	assert_bool(absent.ok).is_false()
	assert_bool(blank.ok).is_false()
	assert_bool(stale.ok).is_false()
	assert_bool(named.ok).is_true()
	assert_array(Array(self_target.shroud)).is_equal([2.0, 6.0])
	assert_bool(preview.ok).override_failure_message(str(preview)).is_true()
	if not preview.ok:
		return
	assert_array([preview.advance, preview.rush, preview.reach, preview.charge, preview.charge_band]).is_equal(
		[11.0, 19.0, 21.0, 21.0, 21.0])
	assert_array(Array(preview.shroud)).is_empty()
	assert_float(preview.rapid_mark_in).is_equal(0.0)
	var via_table := _bands(solo, mover, null, 3.0, {"advance_mod": 2.0, "rush_mod": 4.0}, 2.0)
	assert_dict(via_table).is_equal(preview)


func test_the_door_adds_the_rules_and_the_choices() -> void:
	var charger := _unit(2, "Charger", 0.0, ["Musician"])
	var target := _unit(1, "Target", 30.0, [])
	var solo := _controller([charger, target])
	var plain := _bands(solo, charger, target, 0.0, {})
	assert_array([plain["advance"], plain["rush"], plain["reach"], plain["charge"], plain["charge_band"]]).is_equal(
		[7.0, 13.0, 13.0, 13.0, 13.0])
	var chose := _bands(solo, charger, target, 3.0, {"open": true, "advance_mod": 2.0, "rush_mod": 4.0}, 2.0)
	assert_array([chose["advance"], chose["rush"], chose["reach"], chose["charge"]]).override_failure_message(
		"Musician 1 + Bounding 3 + feat 2/4 + Versatile Reach 2 on the charge").is_equal([12.0, 20.0, 22.0, 22.0])


func test_the_door_reads_the_targets_mark_and_shrouding() -> void:
	var charger := _unit(2, "Charger", 0.0, [])
	var target := _unit(1, "Target", 30.0, ["Melee Shrouding"])
	target.unit_properties["spell_records"] = [{"spell": "Rapid Charge Mark", "hit_mod": 0, "def_mod": 0, "casting_mod": 0,
		"morale_mod": 0, "range_in": 0, "advance_in": 0, "rush_in": 0, "grants_rule": "Rapid Charge", "scope": "",
		"beneficiary": "attackers", "duration": "once", "no_live_grant": true}]
	var solo := _controller([charger, target])
	var d := _bands(solo, charger, target, 0.0, {})
	assert_array([d["reach"], d["rapid_mark_in"], d["charge"], d["charge_band"]]).override_failure_message(
		"dark elves: Rapid Charge rush_mod 4, Melee Shrouding -2\" to a min. of 6\"").is_equal([12.0, 4.0, 16.0, 14.0])
	assert_array(Array(d["shroud"])).is_equal([2.0, 6.0])


func test_one_activation_leaves_no_core_board_behind() -> void:
	var charger := _unit(2, "Charger", 0.0, ["Musician"])
	var target := _unit(1, "Target", 10.0, [])
	var solo := _controller([charger, target])
	var core: Object = solo._core_node_ready()
	assert_bool(core != null and core.has_method("activation_bands")).override_failure_message(
		"NmlCore.activation_bands is missing").is_true()
	var before := int(core.live_handles())
	solo._act(charger)
	assert_int(int(core.live_handles())).override_failure_message("_act leaked a core board").is_equal(before)


## Rules-must-log on every path: the band verdict of a Grounded Speed carrier (its terrain read) and of an Ethereal carrier
## (rules 3.6: unplaced, no penalty) is the core's, and `_act` writes it once per activation. RED before the door: the
## table's band pass logged it through the movement-range node only, and a controller without one logged nothing.
func test_an_ai_band_verdict_is_logged_once_per_activation() -> void:
	for c in [["Dwarves", ["Grounded Speed"], "volcanic_dwarves", "Dwarves — Grounded Speed: in the open -> no bonus"],
			["Ghosts", ["Ethereal"], "ghostly_undead", "Ghosts — Ethereal: not placed — no movement penalty this activation"]]:
		var carrier := _unit(2, c[0], 0.0, c[1], c[2])
		var target := _unit(1, "Target", 30.0, [])
		var solo := _controller([carrier, target])
		var report := solo._act(carrier)
		var said: Array = (report.get("rule_notes", []) as Array).map(func(n: Dictionary) -> String: return str(n["text"])) \
			.filter(func(t: String) -> bool: return t.begins_with("%s — " % c[0]))
		assert_array(said).override_failure_message("%s: %s" % [c[0], str(report.get("rule_notes", []))]).is_equal([c[3]])
