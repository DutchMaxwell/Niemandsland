extends GdUnitTestSuite
## Door tests for casualty order and attacker Takedown picks (GF/AoF Core Rules v3.6.1 pp.1-2).
## Verifies `SoloController.casualty_order`, `attacker_pick_model`, `attacker_pick_target` and
## `main._solo_choice_local` (`takedown_model`) all ask `NmlCore` instead of ranking in GDScript.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")


class CasualtyProbe extends NmlCore:
	var order_calls: Array = []
	var pick_calls: Array = []
	var planted_order := PackedInt64Array()
	var planted_pick := -1

	@warning_ignore("native_method_override")
	func casualty_order(models: Array, rules_epoch: int) -> PackedInt64Array:
		order_calls.append({"models": models.duplicate(true), "rules_epoch": rules_epoch})
		return planted_order

	@warning_ignore("native_method_override")
	func attacker_pick_model(models: Array, rules_epoch: int) -> int:
		pick_calls.append({"models": models.duplicate(true), "rules_epoch": rules_epoch})
		return planted_pick


var _real_core: Object
var _stage: Node3D
var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	_real_core = AiEv.core
	_stage = auto_free(Node3D.new())
	add_child(_stage)
	_runner = null
	_main = null


func after_test() -> void:
	AiEv.core = _real_core
	if _main != null:
		CoreActivation.reset_all(_main)
		_main.solo_ai_slots = {}
		E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
		_main = null
		_runner = null


func _model(u: GameUnit, pos: Variant, weps: Array, equip: Array,
		wmax := 1, wcur := -1, alive := true) -> ModelInstance:
	var m := ModelInstance.new()
	m.unit = u
	m.is_alive = alive
	m.wounds_max = wmax
	m.wounds_current = wmax if wcur < 0 else wcur
	m.properties = {"weapons": weps, "equipment": equip}
	if pos is Vector3:
		var n := Node3D.new()
		_stage.add_child(n)
		n.global_position = pos as Vector3
		m.node = n
	return m


func _unit(uid: String, pid: int) -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = uid
	u.unit_properties = {
		"player_id": pid, "name": uid, "quality": 4, "defense": 4, "special_rules": [],
	}
	return u


func test_casualty_order_asks_the_rules_core_and_packs_living_models() -> void:
	var u := _unit("cas_u", 2)
	u.models.append(_model(u, Vector3(-0.2, 0, 0), [{"name": "Rifle"}], [], 3, 1))
	u.models.append(_model(u, Vector3(-0.1, 0, 0), [{"name": "Rifle"}], [], 1, 0, false))
	u.models.append(_model(u, Vector3(0.3, 0, 0), [{"name": "Rifle"}], []))
	u.models.append(_model(u, null, [{"name": "Rifle"}, {"name": "Flamer"}], ["Comms"]))
	var probe := CasualtyProbe.new()
	probe.planted_order = PackedInt64Array([3, 2, 0])
	AiEv.core = probe

	var got := SoloController.casualty_order(u)
	assert_array(got).override_failure_message("must return core order: %s" % [got]).is_equal(
		[3, 2, 0]
	)
	assert_int(probe.order_calls.size()).is_equal(1)
	if probe.order_calls.size() != 1:
		return
	var rec: Dictionary = probe.order_calls[0]
	assert_int(int(rec["rules_epoch"])).is_equal(AiActRecorder.rules_epoch)
	var rows: Array = rec["models"]
	assert_int(rows.size()).is_equal(3)
	assert_array([int(rows[0]["index"]), int(rows[1]["index"]), int(rows[2]["index"])]).is_equal(
		[0, 2, 3]
	)
	assert_int(int(rows[0]["wounds_max"])).is_equal(3)
	assert_int(int(rows[0]["wounds"])).is_equal(1)
	assert_bool(rows[0].has("pos")).is_true()
	assert_array(rows[2]["weapons"]).is_equal(["Rifle", "Flamer"])
	assert_int(int(rows[2]["equipment"])).is_equal(1)
	assert_bool(rows[2].has("pos")).is_false()


func test_attacker_pick_model_and_target_ask_the_rules_core() -> void:
	var squad := _unit("td_squad", 2)
	squad.models.append(_model(squad, Vector3(-0.2, 0, 0), [{"name": "Rifle"}], []))
	squad.models.append(_model(squad, Vector3.ZERO, [{"name": "Rifle"}], [], 1, 0, false))
	squad.models.append(
		_model(squad, Vector3(0.2, 0, 0), [{"name": "Rifle"}, {"name": "Flamer"}], [])
	)
	var hero := _unit("td_hero", 2)
	hero.unit_properties["special_rules"] = ["Hero", "Tough(3)"]
	hero.models.append(_model(hero, Vector3(0.3, 0, 0), [{"name": "Sword"}], [], 3, 3))
	squad.unit_properties["attached_heroes"] = [hero]
	var probe := CasualtyProbe.new()
	probe.planted_pick = 0
	AiEv.core = probe

	assert_bool(SoloController.attacker_pick_target(null).is_empty()).is_true()
	assert_array(probe.pick_calls).is_empty()
	assert_int(SoloController.attacker_pick_model(squad)).is_equal(0)
	var pick := SoloController.attacker_pick_target(squad)
	assert_object(pick.get("unit")).is_same(squad)
	assert_int(int(pick.get("index", -1))).is_equal(0)
	assert_int(probe.pick_calls.size()).is_equal(2)
	probe.planted_pick = -1
	assert_bool(SoloController.attacker_pick_target(squad).is_empty()).is_true()


func test_main_takedown_choice_uses_the_cores_recommended_pick() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main, false)

	var shooter := _unit("td_sniper", 1)
	shooter.models.append(_model(shooter, Vector3.ZERO, [{"name": "Sniper"}], []))
	var target := _unit("td_target", 2)
	target.models.append(_model(target, Vector3(0.4, 0, 0), [{"name": "Rifle"}], []))
	target.models.append(_model(target, Vector3(0.5, 0, 0), [{"name": "Rifle"}], [], 1, 0, false))
	target.models.append(
		_model(target, Vector3(0.6, 0, 0), [{"name": "Rifle"}, {"name": "Flamer"}], [])
	)
	_main.opr_army_manager.game_units[shooter.unit_id] = shooter
	_main.opr_army_manager.game_units[target.unit_id] = target

	var probe := CasualtyProbe.new()
	probe.planted_pick = 0
	AiEv.core = probe
	var out := {}
	var cid := "takedown_model:%s:%s" % [shooter.unit_id, target.unit_id]
	var ask := func() -> void:
		out["opt"] = await SoloHarness.choice_local(_main, shooter, cid, ["slot:0", "slot:1"])
	ask.call()

	var rec_btn: Button = null
	for _i in 120:
		for b in _main.find_children("*", "Button", true, false):
			var btn := b as Button
			if btn != null and btn.visible and btn.text.begins_with("Take the recommended"):
				rec_btn = btn
				break
		if rec_btn != null or out.has("opt"):
			break
		await get_tree().process_frame
	assert_object(rec_btn).is_not_null()
	if rec_btn != null:
		assert_str(rec_btn.text).is_equal("Take the recommended trooper")
		rec_btn.pressed.emit()
	for _i in 120:
		if out.has("opt"):
			break
		await get_tree().process_frame
	assert_str(str(out.get("opt", ""))).is_equal("slot:0")
	assert_int(probe.pick_calls.size()).is_equal(1)


func test_real_core_answers_casualty_order_and_attacker_pick() -> void:
	assert_bool(AiEv.core.has_method("casualty_order")).is_true()
	assert_bool(AiEv.core.has_method("attacker_pick_model")).is_true()
	var u := _unit("real_cas", 2)
	u.models.append(_model(u, Vector3(-0.3, 0, 0), [{"name": "Rifle"}], [], 3, 1))
	u.models.append(_model(u, Vector3(-0.1, 0, 0), [{"name": "Rifle"}], [], 1, 0, false))
	u.models.append(_model(u, Vector3(0.4, 0, 0), [{"name": "Rifle"}], []))
	u.models.append(_model(u, Vector3.ZERO, [{"name": "Rifle"}, {"name": "Flamer"}], []))
	u.models.append(_model(u, Vector3(0.1, 0, 0), [{"name": "Rifle"}], [], 3, 3))

	assert_array(SoloController.casualty_order(u)).is_equal([0, 2, 3, 4])
	assert_int(SoloController.attacker_pick_model(u)).is_equal(4)
	var pick := SoloController.attacker_pick_target(u)
	assert_object(pick.get("unit")).is_same(u)
	assert_int(int(pick.get("index", -1))).is_equal(4)
	for m in u.models:
		(m as ModelInstance).is_alive = false
	assert_array(SoloController.casualty_order(u)).is_empty()
	assert_int(SoloController.attacker_pick_model(u)).is_equal(-1)
	assert_bool(SoloController.attacker_pick_target(u).is_empty()).is_true()
	assert_array(SoloController.casualty_order(null)).is_empty()
	assert_int(SoloController.attacker_pick_model(null)).is_equal(-1)


func test_casualty_chain_turns_each_oval_only_from_epoch_240() -> void:
	# Slot 0 can go if the 60 x 30 mm oval reaches slot 2 along the +x, -z diagonal.
	# At +45 degrees the gap is 22.6 mm. Straight it is 33.6 mm, so slot 1 goes instead.
	var oval := [0, 0, 0, Vector2(0.030, 0.015).length(), 60, 30, PI / 4]
	var query := {"bases": [[0.044, 0, 0, 0.0125], oval, [0.046, -0.046, 0, 0.0125]],
		"order": [0, 1, 2], "max_picks": 1, "rules_epoch": 239}
	assert_array(Array(AiEv.core.casualty_chain_order(JSON.stringify(query)))).is_equal([1, 0, 2])
	query.rules_epoch = 240
	assert_array(Array(AiEv.core.casualty_chain_order(JSON.stringify(query)))).is_equal([0, 1, 2])
	oval[6] = -PI / 4
	assert_array(Array(AiEv.core.casualty_chain_order(JSON.stringify(query)))).is_equal([1, 0, 2])
	oval.pop_back()
	assert_array(Array(AiEv.core.casualty_chain_order(JSON.stringify(query)))).is_equal([1, 0, 2])
