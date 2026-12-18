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
	assert_array([plain.get("gather_advance"), plain.get("gather_rush")]).is_equal([7.0, 13.0])
	assert_array([plain["advance"], plain["rush"], plain["reach"], plain["charge"], plain["charge_band"]]).is_equal(
		[7.0, 13.0, 13.0, 13.0, 13.0])
	var chose := _bands(solo, charger, target, 3.0, {"open": true, "advance_mod": 2.0, "rush_mod": 4.0}, 2.0)
	assert_array([chose.get("gather_advance"), chose.get("gather_rush")]).is_equal([7.0, 13.0])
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


## Use the real capture and move solver. Only the indicated refusals and equal bands are scripted.
class GatherCore extends RefCounted:
	var real: Object
	var mode: String
	var boards := []
	var requests := []
	var moves := []
	var releases := []
	var reported := []

	func set_game_header(head: Dictionary) -> bool: return real.set_game_header(head)
	func statics_builds() -> int: return real.statics_builds()
	func reach_board_adopt(h: int) -> bool: return real.reach_board_adopt(h)

	func capture_plain(p: Dictionary) -> int:
		var h := 0 if mode == "no board" else int(real.capture_plain(p))
		boards.append(h)
		return h

	func release(h: int) -> void:
		releases.append(h)
		real.release(h)

	func activation_bands(h: int, unit: String, target: String, bounding: float, adv: float, rush: float,
			vr: float, epoch: int) -> Dictionary:
		requests.append([h, bounding, adv, rush, vr])
		if mode == "no bands":
			return {"ok": false, "reason": "bands refused"}
		var b: Dictionary = real.activation_bands(h, unit, target, bounding, adv, rush, vr, epoch)
		reported = [b.get("gather_advance"), b.get("gather_rush")]
		if mode == "equal":
			b["gather_rush"] = b.get("gather_advance")
			reported[1] = reported[0]
		# A gather never takes the attacker's activation-only bonuses.
		b["advance"] = 25.0
		b["rush"] = 33.0
		return b

	func move_difficult(h: int, unit: String, drop: Dictionary) -> Dictionary:
		return real.move_difficult(h, unit, drop)
	func unit_move(h: int, unit: String, kind: int, goal: Vector3, target: String, band: float, fast: bool,
			guard: int, epoch: int, player: bool) -> Dictionary:
		moves.append([h, kind, band])
		if mode == "both refused" or (mode == "refused" and kind == CoreActivation.CAP_ADVANCE):
			return {"ok": false, "reason": "refused %d" % kind}
		return real.unit_move(h, unit, kind, goal, target, band, fast, guard, epoch, player)


func _gather(unit: GameUnit, mode: String, near := false) -> GatherCore:
	var target := _unit(1, "Target", 32.0, [])
	var solo := _controller([unit, target])
	solo.game_rounds = 4
	solo.army_manager.current_round = 4
	var movement: MovementRangeController = auto_free(MovementRangeController.new())
	add_child(movement)
	solo.movement_range = movement
	for m in unit.models:
		(m as ModelInstance).node.set_meta("game_unit", unit)
	if near:
		solo.terrain_type_at = func(p: Vector3) -> int:
			return TerrainRules.TerrainType.RUINS if p.x >= 0.0 else TerrainRules.TerrainType.NONE
		movement._terrain_at = solo.terrain_type_at
	var wire := GatherCore.new()
	wire.mode = mode
	wire.real = solo._core_node_ready()
	solo._core_node = wire
	assert_object(solo.activate_next_ai_unit()).is_equal(unit)
	assert_bool(solo.last_report.get("regroup", false)).is_true()
	assert_int(wire.boards.size()).is_equal(1)
	var h := int(wire.boards[0])
	assert_array(wire.releases).is_equal([] if h == 0 else [h])
	assert_int(int(wire.real.live_handles())).is_equal(0)
	if mode in ["no board", "no bands", "both refused"]:
		assert_int(solo.core_move_holds.size()).is_equal(1)
	else:
		assert_int(solo.core_move_landed).is_equal(1)
	var rush := mode in ["refused", "torn"]
	assert_int(solo.last_report["action"]).is_equal(AiDecision.Action.RUSH if rush else AiDecision.Action.ADVANCE)
	for model in unit.models + target.models:
		(model as ModelInstance).unit = null
	return wire


func _add_model(unit: GameUnit, x_in: float) -> void:
	var model := ModelInstance.new()
	model.is_alive = true
	model.unit = unit
	var node: Node3D = auto_free(Node3D.new())
	add_child(node)
	node.global_position = Vector3(x_in * IN2M, 0, 0)
	model.node = node
	unit.models.append(model)


func test_regroup_asks_for_bands_then_gathers_on_one_board() -> void:
	for mode in ["short", "torn", "refused", "equal", "both refused", "no bands", "no board"]:
		var unit := _unit(2, "Escort", 0.0, ["Musician", "Speed Feat"], "orc_marauders")
		_add_model(unit, 3.9 if mode == "short" else 10.5)
		var wire := _gather(unit, mode)
		var h := int(wire.boards[0])
		assert_array(wire.requests).override_failure_message(mode).is_equal([] if h == 0 else [[h, 0.0, 0.0, 0.0, 0.0]])
		var expected := []
		if mode not in ["no board", "no bands"]:
			assert_array(wire.reported).is_equal([7.0, 7.0 if mode == "equal" else 13.0])
			expected.append([h, CoreActivation.CAP_ADVANCE, 7.0])
		if mode in ["torn", "refused", "both refused"]:
			expected.append([h, CoreActivation.CAP_RUSH, 13.0])
		assert_array(wire.moves).override_failure_message(mode).is_equal(expected)


func test_regroup_preserves_the_first_model_then_majority_terrain_read() -> void:
	var saved := AiActRecorder.rules_epoch
	for epoch in [AiActRecorder.EPOCH_76_MOVE_FIXES - 1, AiActRecorder.EPOCH_76_MOVE_FIXES]:
		AiActRecorder.rules_epoch = epoch
		for sign_in in [1.0, -1.0]:
			var unit := _unit(2, "Dwarves", 5.0 * sign_in, ["Grounded Speed"], "volcanic_dwarves")
			_add_model(unit, -5.0 * sign_in)
			_add_model(unit, -7.0 * sign_in)
			var wire := _gather(unit, "both refused", true)
			var h := int(wire.boards[0])
			var bonus: bool = sign_in > 0.0 if epoch < AiActRecorder.EPOCH_76_MOVE_FIXES else sign_in < 0.0
			assert_array(wire.reported).is_equal([8.0, 16.0] if bonus else [6.0, 12.0])
			assert_array(wire.moves).is_equal([[h, CoreActivation.CAP_ADVANCE, 8.0 if bonus else 6.0],
				[h, CoreActivation.CAP_RUSH, 16.0 if bonus else 12.0]])
	AiActRecorder.rules_epoch = saved


func test_regroup_samples_terrain_before_the_spell_floor_and_adds_musician_once() -> void:
	var unit := _unit(2, "Escort", 5.0, ["Grounded Speed", "Musician", "Speed Feat"], "volcanic_dwarves")
	unit.unit_properties["spell_move_mod"] = {"advance": -7, "rush": -13}
	_add_model(unit, 10.5)
	var wire := _gather(unit, "both refused", true)
	var h := int(wire.boards[0])
	assert_array(wire.reported).is_equal([2.0, 4.0])
	assert_array(wire.moves).is_equal([[h, CoreActivation.CAP_ADVANCE, 2.0], [h, CoreActivation.CAP_RUSH, 4.0]])


func test_regroup_uses_only_this_activations_ethereal_placement() -> void:
	var saved := AiActRecorder.activation_serial
	for stamp in [0, 1]:
		var unit := _unit(2, "Ghosts", 0.0, ["Ethereal"], "ghostly_undead")
		unit.unit_properties["teleport_activation"] = stamp
		_add_model(unit, 10.5)
		var wire := _gather(unit, "both refused", true)
		var h := int(wire.boards[0])
		var expected := [0.0, 6.0] if stamp == 1 else [6.0, 12.0]
		assert_array(wire.reported).is_equal(expected)
		assert_array(wire.moves).is_equal([[h, CoreActivation.CAP_ADVANCE, expected[0]],
			[h, CoreActivation.CAP_RUSH, expected[1]]])
	AiActRecorder.activation_serial = saved


## GF Core 3.6.1 p.1 Movement, Advanced 3.6.0 p.7 Unit Coherency. Edge gaps on 40 mm bases.
func test_regroup_start_matches_one_real_activation() -> void:
	var link := 0.040 + IN2M
	var span := 0.040 + 9.0 * IN2M
	var line := [0.0, 0.054, 0.108, 0.162, 0.216]
	for row in [
		["single", [0.0], false],
		["joined", [0.0], true],
		["casualty", [0.0, 0.12], false],
		["groups", [0.0, 0.05, 0.15, 0.20], true],
		["link", [0.0, link], false],
		["link outside", [0.0, link + 0.00001], true],
		["span", line + [span], false],
		["span outside", line + [span + 0.00001], true],
		["oval", [0.0, 0.080], false],
		["rotated", [0.0, 0.080], true],
		["regiment", [0.0, 0.12], false],
		["height 1in", [0.0, 0.085], true],
		["height >3in", [0.0, 0.125], true],
	]:
		var label: String = row[0]
		var expected: bool = row[2]
		var u := _unit(2, "Escort", 0.0, [])
		u.unit_properties.merge({"game_system": "gf", "base_size_round": 40}, true)
		for x in row[1].slice(1):
			_add_model(u, x / IN2M)
		if label in ["oval", "rotated"]:
			u.unit_properties.merge({"base_is_oval": true, "base_width_mm": 60, "base_depth_mm": 30}, true)
			for m in u.models:
				m.node.rotation.y = PI / 2 if label == "rotated" else 0.0
		if label == "casualty":
			u.models[1].is_alive = false
		if label == "height 1in":
			u.models[1].node.position.y = IN2M
			assert_bool(CoherencyChecker.check_unit_coherency(u).valid).is_false()
		if label == "height >3in":
			u.models[1].node.position.y = 2.0 * IN2M
			assert_bool(CoherencyChecker.check_unit_coherency(u).valid).is_false()
		var units := [u, _unit(1, "Target", 32.0, [])]
		if label == "joined":
			var hero := _unit(2, "Hero", 5.0, ["Hero"])
			u.unit_properties["attached_heroes"] = [hero]
			hero.unit_properties["attached_to"] = u
			units.append(hero)
		var sc := _controller(units)
		sc.set_difficulty(2, SoloDifficulty.new())  # use the normal decision tree without a rollout
		if label == "regiment":
			sc.army_manager.regiments[u.unit_id] = null
		var verdict: Variant = SoloHarness.regroup_start(sc, u)
		assert_bool(CoreActivation.regroup_required(sc, u)).override_failure_message(label + " door").is_equal(expected)
		assert_object(sc.activate_next_ai_unit()).override_failure_message(label).is_same(u)
		var regroup: bool = sc.last_report.get("regroup", false)
		assert_bool(regroup).override_failure_message(label + " live action").is_equal(expected)
		var actions := sc.decision_log.filter(func(d: Dictionary) -> bool: return d.kind == "action")
		assert_int(actions.size()).override_failure_message(label + " action count").is_equal(1)
		if actions.size() == 1:
			assert_bool(str(actions[0].chosen).begins_with("regroup")).override_failure_message(label).is_equal(expected)
		assert_int(sc.core_move_landed).override_failure_message(label + " landed moves").is_equal(1)
		assert_bool(verdict == regroup).override_failure_message(label + " core decision").is_true()
	# GF/AoF Advanced 3.6.0 p.12 (EPOCH_162_ELEVATION_COHERENCY): 1.77" gap across a 2" step links at 3" from 162,
	# matching CoherencyChecker, while pre-162 recordings keep the flat 1" link and require Regroup.
	var elev := _unit(2, "Escort", 0.0, [])
	elev.unit_properties.merge({"game_system": "gf", "base_size_round": 40}, true)
	_add_model(elev, 0.085 / IN2M)
	elev.models[1].node.position.y = 2.0 * IN2M
	assert_bool(CoherencyChecker.check_unit_coherency(elev).valid).is_true()
	var elev_sc := _controller([elev, _unit(1, "Target", 32.0, [])])
	assert_bool(CoreActivation.regroup_required(elev_sc, elev)).override_failure_message("height 2in at live epoch").is_false()
	var saved_epoch := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 161
	assert_bool(CoreActivation.regroup_required(elev_sc, elev)).override_failure_message("height 2in below 162").is_true()
	AiActRecorder.rules_epoch = saved_epoch


## The activation takes its Regroup verdict from the door alone: no GDScript coherency walk decides the start.
func test_act_takes_regroup_start_only_from_the_core() -> void:
	var body := FileAccess.get_file_as_string("res://scripts/solo/solo_controller.gd").get_slice("\nfunc _act(", 1).get_slice("\nfunc ", 0)
	assert_bool(body.contains("if CoreActivation.regroup_required(self, unit):\n\t\treturn _act_regroup(unit, report)")).is_true()
	assert_bool(body.contains("unit_coherent_now") or body.contains("_config_coherent_world")).is_false()
