extends GdUnitTestSuite
## One-core P3 step 48 (N3 b, the round gate): a plain mission's round end through the core (step 47, flag on) equals the
## table's own (_solo_auto_seize + _solo_book_mission_vp, flag off) on 50 seeded layouts - two objectives, two to four
## plain units per side at seeded spots, some Shaken, some just arrived from Ambush or placed by Spawn, three VP
## flavours: objective owners, VP, the VP memo and every battle-log line byte for byte. The core's round begin names the
## opener the round_opener door names, for both last activations and either side wiped. Step 47's fallbacks: a mission
## with markers (O7) and an empty table are booked by the table without an error; a unit in reserve sends the round
## begin back to the table. Real: the main scene, NmlCore, the table's round code. Constructed: the layouts.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const INCH := 0.0254
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "robot_legions", "rules": [], "models": 3}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 3, "rules": []}
const FLAVOURS := [{}, {"majority": "round"}, {"first_seize": true}]

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.solo_controller.game_rounds = 4
	SoloController.mission_scoring = "round_vp"
	SoloController.mission_markers = []


func after_test() -> void:
	SoloController.mission_scoring = "end"
	SoloController.mission_markers = []
	SoloController.mission_vp = [0, 0]
	SoloController.mission_vp_memo = {}
	SoloController.mission_vp_flavour = {}
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _clear_units() -> void:
	for u in _main.opr_army_manager.game_units.values():
		for m in (u as GameUnit).models:
			(m as ModelInstance).node.queue_free()
	_main.opr_army_manager.game_units.clear()


## Layout `s` on fresh units (the same draws in both runs); `wiped` = the side whose models all died (0 = none).
func _layout(s: int, wiped := 0) -> void:
	var army: OPRArmyManager = _main.opr_army_manager
	_clear_units()
	SoloController.mission_markers = []
	var rng := RandomNumberGenerator.new()
	rng.seed = s
	army.current_round = rng.randi_range(1, 4)
	for side in [1, 2]:
		for k in rng.randi_range(2, 4):
			var u: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": side, "name": "U%d%d" % [side, k],
				"x_in": rng.randf_range(-10.0, 10.0)}), RIFLE)
			var dz := rng.randf_range(-8.0, 6.0) * INCH
			for m in u.models:
				(m as ModelInstance).node.global_position.z += dz
				(m as ModelInstance).is_alive = side != wiped
			u.is_shaken = rng.randf() < 0.25
			var arrival := rng.randi_range(0, 6)
			if arrival <= 1:
				u.unit_properties["ambush_arrived_round"] = army.current_round
			if arrival == 1:
				u.unit_properties["origin"] = "spawn"
	_main.terrain_overlay.update_objectives([Vector3(-4.0 * INCH, 0, 0), Vector3(4.0 * INCH, 0, 2.0 * INCH)],
		[rng.randi_range(0, 2), rng.randi_range(0, 2)])
	SoloController.mission_vp = [rng.randi_range(0, 5), rng.randi_range(0, 5)]
	SoloController.mission_vp_memo = {}
	SoloController.mission_vp_flavour = (FLAVOURS[rng.randi_range(0, 2)] as Dictionary).duplicate()


## Test-local rulebook oracle for plain round-end seizing and VP scoring (rules 3.6):
## one side within 3" base-edge seizes, both sides contest to neutral, neither keeps owner.
func _ref_round_end(st: Dictionary, owners: Array, vp: Array, memo: Dictionary) -> void:
	var objs: Array = st.get("objectives", [])
	var round_no := int(st.get("round", 1))
	for i in objs.size():
		var op: Vector3 = (objs[i] as Dictionary)["pos"]
		var sides := {}
		for k in st["units"]:
			var su: Dictionary = st["units"][k]
			if int(su.get("alive", 0)) <= 0 or bool(su.get("shaken", false)) or bool(su.get("aircraft", false)) \
					or int(su.get("ambush_arrived_round", -1)) == round_no:
				continue
			var pid := int(su["player"])
			if sides.has(pid):
				continue
			var ps: Array = su.get("positions", [])
			var radii: Array = su.get("radii", [])
			var best := INF
			for pi in ps.size():
				var dp: Vector3 = (ps[pi] as Vector3) - op
				var r_in: float = (float(radii[pi]) / INCH) if pi < radii.size() else 0.0
				best = minf(best, Vector3(dp.x, 0.0, dp.z).length() / INCH - r_in)
			if best <= SoloController.OBJECTIVE_CONTROL_IN + 0.001:
				sides[pid] = true
		if sides.size() == 1:
			owners[i] = int(sides.keys()[0])
		elif sides.size() > 1:
			owners[i] = 0
	for o in owners:
		if int(o) == 1 or int(o) == 2:
			vp[int(o) - 1] += 1
	var majority := str(SoloController.mission_vp_flavour.get("majority", "end"))
	var bonus := func() -> void:
		var m1: int = owners.count(1)
		var m2: int = owners.count(2)
		if m1 > m2:
			vp[0] += 1
		elif m2 > m1:
			vp[1] += 1
	if majority == "round":
		bonus.call()
	if bool(SoloController.mission_vp_flavour.get("first_seize", false)) and int(memo.get("first_seizer", 0)) == 0:
		for o in owners:
			if int(o) == 1 or int(o) == 2:
				memo["first_seizer"] = int(o)
				vp[int(o) - 1] += 1
				break
	if round_no >= _main._solo_total_rounds() and majority == "end":
		bonus.call()


## The round end of layout `s`, booked by the core ("core" / "end_round") or verified against
## the rulebook oracle above ("ref").
func _round_end(s: int, how: String, fallback := "") -> Dictionary:
	_layout(s)
	if fallback != "":
		_main.opr_army_manager.current_round = 4
		_main._solo_game_finished = true
	if fallback == "markers":
		SoloController.mission_markers = [{}, {}]
	elif fallback == "empty":
		_clear_units()
	var lines: Array = []
	var on_entry := func(e: Dictionary) -> void: lines.append("%d|%s" % [int(e["category"]), str(e["text"])])
	_main.battle_log.entry_added.connect(on_entry)
	var h := 0
	if how == "ref":
		var st := BattleSim.capture(_main.opr_army_manager, _main.solo_controller.objectives_provider,
			_main.solo_controller.objective_owner_of, _main.opr_army_manager.current_round, 4)
		var owners: Array = _main.terrain_overlay.get_objective_owners()
		var vp: Array = SoloController.mission_vp.duplicate()
		var memo: Dictionary = SoloController.mission_vp_memo.duplicate()
		_ref_round_end(st, owners, vp, memo)
		_main.battle_log.entry_added.disconnect(on_entry)
		return {"owners": owners, "vp": vp, "memo": memo}
	elif how == "end_round":
		_main._solo_end_round()
	else:
		h = _main._solo_core_round_end()
		(_main.solo_controller as SoloController)._core_node_ready().release(h)
	_main.battle_log.entry_added.disconnect(on_entry)
	return {"owners": _main.terrain_overlay.get_objective_owners(), "vp": SoloController.mission_vp.duplicate(),
		"memo": SoloController.mission_vp_memo.duplicate(), "lines": lines, "path": h != 0}


func test_the_core_round_end_equals_the_tables(timeout := 600000) -> void:
	var bad: Array = []
	var seen := {"seize": 0, "reason": 0}
	for s in 50:
		var ref := _round_end(s, "ref")
		var core := _round_end(s, "core")
		if not bool(core["path"]) or core["owners"] != ref["owners"] or core["vp"] != ref["vp"] or core["memo"] != ref["memo"]:
			bad.append("layout %d:\n  ref  %s\n  core %s" % [s, ref, core])
		var text := "\n".join(core["lines"])
		seen["seize"] += 1 if text.contains("seized by") or text.contains("goes neutral") else 0
		seen["reason"] += 1 if text.contains("cannot seize or contest") else 0
	print("round gate: %d of 50 layouts differ; %s" % [bad.size(), seen])
	assert_array(bad).is_empty()
	assert_bool(seen["seize"] >= 10 and seen["reason"] >= 5).override_failure_message("layouts too tame: %s" % seen).is_true()
	await E2EBoot.settle(get_tree())


## The table's opener read after the arrivals (main._solo_end_round): the core's `round_opener` door.
func _want_ai_opens(took_last: bool, human_has: bool, ai_has: bool) -> bool:
	var sc: SoloController = _main.solo_controller
	var first: int = sc.human_slot if took_last else sc.ai_slot
	var opener := int((ClassDB.instantiate("NmlCore") as Object).call("round_opener", first,
		human_has if first == sc.human_slot else ai_has, ai_has if first == sc.human_slot else human_has))
	return ai_has and opener == sc.ai_slot


func test_the_core_opener_equals_ai_opens_next_round(timeout := 240000) -> void:
	var sc: SoloController = _main.solo_controller
	for took_last in [true, false]:
		for wiped in [0, 1, 2]:
			_layout(7, wiped)
			_main._solo_ai_took_last_activation = took_last
			var round_no: int = _main.opr_army_manager.current_round
			var want := _want_ai_opens(took_last, not sc.eligible_units_for(sc.human_slot).is_empty(),
				not sc.eligible_ai_units().is_empty())
			var lines: Array = []
			var on_entry := func(e: Dictionary) -> void: lines.append(str(e["text"]))
			_main.battle_log.entry_added.connect(on_entry)
			var opener: int = _main._solo_core_round_begin(_main._solo_core_round_end())
			_main.battle_log.entry_added.disconnect(on_entry)
			var why := "took_last %s, wiped %d" % [took_last, wiped]
			assert_int(opener).override_failure_message(why).is_equal(sc.ai_slot if want else sc.human_slot)
			assert_str(lines.back()).override_failure_message(why).is_equal("Round %d begins" % (round_no + 1))
	await E2EBoot.settle(get_tree())


## Step 48b: a side whose only unit left to activate is a passenger. The core counts it (a passenger leaves its
## transport with a move action of its own, GF Core Rules v3.6.0 p.2), and so does the table's alternation
## (SoloController.units_left_for). The round start puts the transport back in the table's pool, so the opener the
## table names (the real order of _solo_end_round: advance the round, then read the pools) is the core's for both last
## activations. Layout 7 with the human side replaced by a truck that has acted and its squad aboard.
func test_the_core_opener_equals_the_tables_when_a_sides_only_unit_is_embarked(timeout := 240000) -> void:
	var sc: SoloController = _main.solo_controller
	var army: OPRArmyManager = _main.opr_army_manager
	for took_last in [true, false]:
		_layout(7)
		for id in army.game_units.keys():   # the human side is the truck and its squad only
			var plain: GameUnit = army.game_units[id]
			if int(plain.unit_properties.get("player_id", 0)) == sc.human_slot:
				for m in plain.models:
					(m as ModelInstance).node.queue_free()
				army.game_units.erase(id)
		var truck: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Truck", "x_in": -14.0,
			"models": 1, "rules": ["Transport(6)"]}, true), RIFLE)
		var riders: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Riders", "x_in": -12.0}), RIFLE)
		var why := "took_last %s" % took_last
		assert_bool(army.set_unit_embarked(riders, truck, true)).override_failure_message("fixture: %s - %s" % [why, army.can_embark(riders, truck)]).is_true()
		truck.activate(army.current_round)
		assert_int(sc.eligible_units_for(sc.human_slot).size()).override_failure_message("fixture: the pool must be empty, " + why).is_equal(0)
		assert_int(sc.units_left_for(sc.human_slot)).override_failure_message("fixture: the squad aboard is the side's last unit, " + why).is_equal(1)
		_main._solo_ai_took_last_activation = took_last
		var h: int = _main._solo_core_round_end()
		assert_int(h).override_failure_message("the core refused the round end: " + why).is_not_equal(0)
		army.advance_round()
		var want := _want_ai_opens(took_last, not sc.eligible_units_for(sc.human_slot).is_empty(),
			not sc.eligible_ai_units().is_empty())
		var opener: int = _main._solo_core_round_begin(h)
		assert_int(opener).override_failure_message("the core did not name an opener: " + why).is_not_equal(0)
		assert_int(opener).override_failure_message(why).is_equal(sc.ai_slot if want else sc.human_slot)
	await E2EBoot.settle(get_tree())


func test_markers_and_an_empty_table_are_booked_by_the_core(timeout := 240000) -> void:
	(_main.solo_controller as SoloController)._core_node_ready()   # its one-time warnings stay outside the asserts
	for mode in ["markers", "empty"]:
		var ref := _round_end(3, "ref", mode)
		var core := _round_end(3, "core", mode)
		assert_bool(bool(core["path"])).override_failure_message("%s declined by core" % mode).is_true()
		assert_array(core["owners"]).is_equal(ref["owners"])
		assert_array(core["vp"]).is_equal(ref["vp"])
		assert_dict(core["memo"]).is_equal(ref["memo"])
	await E2EBoot.settle(get_tree())


func test_a_unit_in_reserve_sends_the_round_begin_to_the_table(timeout := 240000) -> void:
	_layout(7)
	var held: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Held", "x_in": 200.0}), RIFLE)
	held.unit_properties["ambush_reserve"] = true
	var h: int = _main._solo_core_round_end()
	assert_int(h).is_not_equal(0)
	var lines: Array = []
	var on_entry := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(on_entry)
	assert_int(_main._solo_core_round_begin(h)).is_equal(0)
	_main.battle_log.entry_added.disconnect(on_entry)
	assert_array(lines).is_empty()
	await E2EBoot.settle(get_tree())


func test_round_begin_expires_round_spell_records_through_the_core(timeout := 240000) -> void:
	_layout(7)
	var u: GameUnit = _main.opr_army_manager.game_units.values()[0]
	RoundSpellHelper.place_mixed_records(_main, u)
	assert_array(RoundSpellHelper.spell_names_of(_main, u)).is_equal(["Once Buff", "Round Buff", "Precision Target"])
	assert_bool(u.unit_properties.has("spell_range_mod")).is_true()
	assert_bool(u.unit_properties.has("spell_move_mod")).is_true()
	var opener: int = RoundSpellHelper.run_core_round_begin(_main)
	assert_int(opener).is_not_equal(0)
	assert_array(RoundSpellHelper.spell_names_of(_main, u)) \
		.override_failure_message("round_begin must expire round-scoped records while keeping once and game records") \
		.is_equal(["Once Buff", "Precision Target"])
	assert_array(RoundSpellHelper.token_names_of(_main, u)).is_equal(["Once Buff"])
	assert_bool((u.unit_properties.get("special_rules", []) as Array).has("Poison (spell)")).is_false()
	assert_bool((u.unit_properties.get("special_rules", []) as Array).has("Shred (spell)")).is_true()
	assert_bool(u.unit_properties.has("spell_range_mod")).is_false()
	assert_bool(u.unit_properties.has("spell_move_mod")).is_true()
	# With a unit in reserve, round_begin still expires round records through the core while deferring opener to the table.
	_layout(7)
	var u2: GameUnit = _main.opr_army_manager.game_units.values()[0]
	var held: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Held", "x_in": 200.0}), RIFLE)
	held.unit_properties["ambush_reserve"] = true
	RoundSpellHelper.place_mixed_records(_main, u2)
	assert_int(RoundSpellHelper.run_core_round_begin(_main)).is_equal(0)
	assert_array(RoundSpellHelper.spell_names_of(_main, u2)).is_equal(["Once Buff", "Precision Target"])
	await E2EBoot.settle(get_tree())


func test_reserves_defer_the_opener_but_not_expiry_for_all_seats(
		mode: String, held: bool, test_parameters := [
			["solo", true], ["solo", false], ["hotseat", true], ["hotseat", false],
			["arena", true], ["arena", false]]) -> void:
	if mode == "arena":
		_main.set_both_ai(true)
	elif mode == "hotseat":
		_main.solo_ai_slots = {}
		_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_layout(7)
	_main.opr_army_manager.current_round = 1
	var unit: GameUnit = _main.opr_army_manager.game_units.values()[0]
	var reserve: GameUnit = _main.opr_army_manager.game_units.values().back()
	reserve.unit_properties["ambush_reserve"] = held
	RoundSpellHelper.place_mixed_records(_main, unit)
	var lines: Array = []
	var watch := func(e: Dictionary) -> void:
		if e.text == "Round 2 begins":
			lines.append(e.text)
	_main.battle_log.entry_added.connect(watch)
	var opener := RoundSpellHelper.run_core_round_begin(_main, 2)
	_main.battle_log.entry_added.disconnect(watch)
	assert_int(opener).is_equal(0 if held else 2)
	assert_int(lines.size()).is_equal(0 if held else 1)
	assert_array(RoundSpellHelper.spell_names_of(_main, unit)).is_equal(["Once Buff", "Precision Target"])
	assert_array(RoundSpellHelper.token_names_of(_main, unit)).is_equal(["Once Buff"])
	await E2EBoot.settle(get_tree())
