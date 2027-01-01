extends GdUnitTestSuite
## NML-1010 D8a (flow half) — Attack & Defend reserves on the REAL main.tscn: after the phases each
## covered side's leftover is set aside, the round's reserve dice are ONE tray roll per side with a held
## unit, only a winning die lets a unit arrive, and a winning AI reserve lands in the zone clear of
## enemy and marker. The phase fixture reuses the D7a e2e's shape.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ReserveFacade := preload("res://test/support/reserve_facade.gd")
const INCH := 0.0254
const TRAY := Vector3(5.0, 0.0, 0.0)

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	MissionCatalog._catalog()["reserve_fixture"] = {"name": "Reserve Fixture", "family": "attack_defend", "rounds": 6,
		"scoring": "end", "deployment": "front_line", "roles": true,
		"deploy_phases": [["defender", "half", "centre_disc_12"], ["attacker", "half", "edge_band_12"]],
		"reserves": {"who": "both", "arrive_on": 4, "from_round": 2, "zone": "edge_band_12",
			"gates": {"min_from_enemy_in": 12, "min_from_marker_in": 12}},
		"markers": {"count": 1, "placement": "table_centre"}}
	SoloHarness.start(_main, [2])
	SoloHarness.instant(_main)


func after_test() -> void:
	SoloController.mission_reset("end", {})
	MissionCatalog.reset_cache()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func _reg(u: GameUnit, cost: int = 0) -> GameUnit:
	var opr := OPRApiClient.OPRUnit.new()
	opr.cost = cost
	u.source_type = "opr"
	u.source_data = opr
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _log_text() -> String:
	var lines: PackedStringArray = []
	for e in _main.battle_log.entries():
		lines.append(str((e as Dictionary).get("text", "")))
	return "\n".join(lines)


func _deploy() -> Array:
	var ai: Array = []
	for i in range(5):
		ai.append(_reg(E2EBoot.make_unit(_main, 2, "Ai%d" % i, [TRAY]), 100 - i * 10))
	var hu: Array = []
	for i in range(3):
		hu.append(_reg(E2EBoot.make_unit(_main, 1, "Hu%d" % i, [TRAY])))
	SoloController.mission_roles = {"attacker": 1, "defender": 2}
	_main._solo_mission_id = "reserve_fixture"
	_main._solo_deploy_fsm = {"phase": "side", "winner_is_ai": true, "human_turn": false, "human_out": false,
		"objectives": [], "blocked_normal": Callable(), "blocked_flying": Callable(), "seed": 5,
		"w": 1.8288, "d": 1.2192, "human_placed": {}, "outcome": []}
	await _main._solo_deploy_begin_side(true)
	for m in (hu[0] as GameUnit).models:   # the human's one phase unit, inside the frame
		(m as ModelInstance).node.global_position = Vector3(0.0, 0.0, -20.0 * INCH)
	preload("res://test/support/coop_online_r3_facade.gd").deploy_done_one(_main)
	return [ai, hu]


func test_after_the_phases_each_covered_side_sets_its_leftover_aside() -> void:
	var both: Array = await _deploy()
	var ai: Array = both[0]
	var hu: Array = both[1]
	var held_ai: Array = ai.filter(func(u: GameUnit) -> bool: return bool(u.unit_properties.get("mission_reserve", false)))
	var held_hu: Array = hu.filter(func(u: GameUnit) -> bool: return bool(u.unit_properties.get("mission_reserve", false)))
	assert_int(held_ai.size()).override_failure_message("5 AI units, half (2) deployed, 3 reserve").is_equal(3)
	assert_int(held_hu.size()).override_failure_message("3 human units, half (1) deployed, 2 reserve").is_equal(2)
	for u in held_ai + held_hu:
		assert_bool(SoloController.unit_in_reserve(u)).is_true()
	assert_str(_log_text()).contains("aside in reserve")


func test_the_reserve_dice_are_one_roll_per_side_and_only_a_winner_may_arrive() -> void:
	var both: Array = await _deploy()
	var ai: Array = both[0]
	await _main._solo_mission_reserve_rolls(1)   # before from_round: nobody rolls
	assert_str(_log_text()).not_contains("Reserve roll")
	await _main._solo_mission_reserve_rolls(2)
	var text := _log_text()
	assert_int(text.count("Reserve roll:")).override_failure_message("a die per held unit: 3 AI + 2 human").is_equal(5)
	for u in ai:   # the log line of every held AI unit agrees with the arrival gate
		var gu := u as GameUnit
		if bool(gu.unit_properties.get("mission_reserve", false)):
			var line := "Reserve roll: %s rolls" % gu.get_name()
			assert_bool(text.contains(line)).is_true()
			var wins: bool = SoloController.may_arrive_this_round(gu, 2)
			var tail := text.substr(text.find(line))
			tail = tail.substr(0, tail.find("\n"))
			assert_bool(tail.contains("arrives this round")).is_equal(wins)


## The table is cleared while the dice of the first side still lie on the tray. The next table says nothing of them.
func test_the_reserve_dice_of_a_cleared_table_decide_nothing() -> void:
	await _deploy()
	SoloHarness.instant(_main, false)
	var over := [false]
	(func() -> void:
		await ReserveFacade.mission_reserve_rolls(_main, 2)
		over[0] = true).call()
	assert_bool(over[0]).override_failure_message("fixture: the dice do not wait").is_false()
	await preload("res://test/support/replaced_table_facade.gd").clear_table(_main)
	var end := Time.get_ticks_msec() + 20000
	while not over[0] and Time.get_ticks_msec() < end:
		await get_tree().process_frame
	assert_bool(over[0]).is_true()
	assert_str(_log_text()).not_contains("Reserve roll")


## D7-M witness: the table's mission reserve judge as it stood before the door (main.gd _solo_reserve_arrival_violation,
## frozen verbatim but for the facade seams), the twin the door replaced. Q3 (RULING A1, GF v3.6.0 Advanced p.6 "fully
## within"): the zone reads every model base - its centre and eight rim points - instead of the unit's centre.
func _frozen_violation(placed: Array) -> String:
	var solo_controller: SoloController = _main.solo_controller
	var cfg := ReserveFacade.reserve_cfg(_main)
	for g in placed:
		var gu := g as GameUnit
		if cfg.is_empty() or gu == null or not bool(gu.unit_properties.get("mission_reserve", false)):
			continue
		var shapes := DeploymentCatalog.zone_shapes(str(cfg.get("zone", "anywhere")), 1, ReserveFacade.deploy_board_in(_main))
		for m in gu.get_alive_models():
			var mi := m as ModelInstance
			var r := solo_controller.model_base_radius_m(mi)
			var at := Vector2(mi.node.global_position.x, mi.node.global_position.z)
			for k in range(-1, 8):
				var rim := Vector2.ZERO if k < 0 else Vector2.from_angle(float(k) * TAU / 8.0) * r
				if not SoloController.point_in_deploy_zone(shapes, at + rim):
					return "%s must arrive inside the marked zone — move it, then ✓" % gu.get_name()
		var models: Array = []
		for m in gu.get_alive_models():
			var mi := m as ModelInstance
			if mi != null and mi.node != null:
				models.append({"pos": Vector2(mi.node.global_position.x, mi.node.global_position.z),
					"radius": solo_controller.model_base_radius_m(mi)})
		var markers: Array = []
		if _main.terrain_overlay != null:
			for o in _main.terrain_overlay.get_objectives():
				markers.append(Vector2(o.x, o.z))
		var why := SoloController.gate_violation((cfg.get("gates", {}) as Dictionary), models,
			solo_controller.bases_of_slot(solo_controller.ai_slot), [], markers)
		if not why.is_empty():
			return "%s %s — move it, then ✓" % [gu.get_name(), why]
	return ""


func _judge_key(text: String) -> String:
	return "zone" if text.contains("marked zone") else "enemy" if text.contains("enemy") \
		else "marker" if text.contains("objective") else "fine" if text.is_empty() else text


## D7-M door witness: every placement of a held human reserve (alone, and behind a unit that is no mission reserve) on a
## 2" grid over the whole table, with the fixture's gates (12"/12") and with none, gets the frozen table's answer from
## the core door mission_reserve_judge (zone by every whole base, then the gates).
func test_the_mission_reserve_judge_door_matches_the_frozen_table_judge() -> void:
	var both: Array = await _deploy()
	var hu: Array = both[1]
	var held: Array = hu.filter(func(u: GameUnit) -> bool: return bool(u.unit_properties.get("mission_reserve", false)))
	var res := held[0] as GameUnit
	var plain := hu[0] as GameUnit
	var reserves: Dictionary = MissionCatalog._catalog()["reserve_fixture"]["reserves"]
	var counts := {}
	var n := 0
	for gates in [reserves["gates"], {}]:
		reserves["gates"] = gates
		for xi in range(-19, 20):
			for zi in range(-13, 14):
				var p := Vector3(float(xi) * 2.0 * INCH, 0.0, float(zi) * 2.0 * INCH)
				for m in res.models:
					(m as ModelInstance).node.global_position = p
				for placed in [[res], [plain, res]]:
					var want := _frozen_violation(placed)
					var got := ReserveFacade.reserve_arrival_violation(_main, placed)
					n += 1
					var key := _judge_key(want)
					counts[key] = int(counts.get(key, 0)) + 1
					# the wording is a warning since the warn-and-allow fix; the judged unit and the broken rule are the same
					assert_str(_judge_key(got) + " " + got.trim_prefix("⚠ ").get_slice(" ", 0)) \
						.override_failure_message("at %s (%s): door '%s' vs table '%s'" % [p / INCH, gates, got, want]) \
						.is_equal(key + " " + want.get_slice(" ", 0))
	print("MISSION JUDGE SWEEP cases=%d %s" % [n, JSON.stringify(counts)])
	# the centre marker's 12" gate lies inside the band's own boundary on this table (the zone answers first there); the
	# marker gate itself is pinned by the core's own cases (mission_reserve.rs)
	for key in ["zone", "enemy", "fine"]:
		assert_bool(counts.has(key)).override_failure_message("the sweep must reach '%s'" % key).is_true()


## Q2 fix (maintainer ruling 29.11., RULING 09.12. CORRECTION: a human rule break at the table is warned, never refused):
## a human mission reserve that rolled its arrival and is placed outside the marked arrival zone STANDS, with one warning
## line in the battle log; the same unit placed inside the zone, clear of enemies and the marker, is not warned.
func _land_held_reserve(at: Vector3) -> GameUnit:
	var both: Array = await _deploy()
	var res: GameUnit = (both[1] as Array).filter(func(u: GameUnit) -> bool:
		return bool(u.unit_properties.get("mission_reserve", false)))[0]
	res.unit_properties["mission_arrival_round"] = 2
	_main.opr_army_manager.current_round = 2
	ReserveFacade.open_human_ambush_prompt(_main, 2, [res])
	await _runner.simulate_frames(4)
	for m in res.models:
		(m as ModelInstance).node.global_position = at
	ReserveFacade.confirm_placed(_main)
	await _runner.simulate_frames(8)
	return res


func test_a_mission_reserve_placed_outside_its_zone_stands_with_a_warning() -> void:
	var res := await _land_held_reserve(Vector3(0.0, 0.0, 0.0))   # the table centre: outside the 12" edge band
	var stands := not SoloController.unit_in_reserve(res)
	if not stands:
		ReserveFacade.keep_waiting(_main)   # the old refusal re-opened the prompt: close it
		await _runner.simulate_frames(4)
	assert_bool(stands).override_failure_message("the placement stands: %s" % _log_text()).is_true()
	assert_int(_log_text().count("⚠ %s arrives outside the marked zone" % res.get_name())) \
		.override_failure_message("one warning line: %s" % _log_text()).is_equal(1)


## Q3 (RULING A1): the unit's centre 0.2" inside the band, its bases hanging over the 12" line - outside the zone.
func test_a_mission_reserve_whose_base_hangs_over_the_zone_line_is_warned() -> void:
	var res := await _land_held_reserve(Vector3(0.0, 0.0, -12.2 * INCH))
	if SoloController.unit_in_reserve(res):
		ReserveFacade.keep_waiting(_main)
		await _runner.simulate_frames(4)
	assert_int(_log_text().count("⚠ %s arrives outside the marked zone" % res.get_name())) \
		.override_failure_message("the whole base must stand in the zone: %s" % _log_text()).is_equal(1)


func test_a_mission_reserve_placed_inside_its_zone_clear_of_enemies_is_not_warned() -> void:
	var res := await _land_held_reserve(Vector3(-33.0 * INCH, 0.0, -21.0 * INCH))   # a corner of the edge band
	var stands := not SoloController.unit_in_reserve(res)
	if not stands:
		ReserveFacade.keep_waiting(_main)
		await _runner.simulate_frames(4)
	assert_bool(stands).override_failure_message("the placement stands: %s" % _log_text()).is_true()
	assert_bool(_log_text().contains("⚠ %s" % res.get_name())).override_failure_message(_log_text()).is_false()


## A human mission reserve that has landed is an ordinary unit again, as the AI's is (_finish_reserve_arrival): the
## mission flag goes with the reserve flag. With the flag kept, Last Stand's "fully destroyed for the first time, it is
## placed in reserves" (GF v3.6.0 Advanced Missions p.26) never fired for it: the core read it as still held.
func test_a_landed_human_mission_reserve_is_an_ordinary_unit_again() -> void:
	var res := await _land_held_reserve(Vector3(-33.0 * INCH, 0.0, -21.0 * INCH))   # a corner of the edge band
	if SoloController.unit_in_reserve(res):
		ReserveFacade.keep_waiting(_main)
		await _runner.simulate_frames(4)
	assert_bool(SoloController.unit_in_reserve(res)).override_failure_message("it landed: %s" % _log_text()).is_false()
	assert_bool(res.unit_properties.has("mission_reserve")) \
		.override_failure_message("a landed unit is no mission reserve any more").is_false()


func test_a_landed_human_reserve_destroyed_for_the_first_time_returns_once_in_last_stand() -> void:
	var res := await _land_held_reserve(Vector3(-33.0 * INCH, 0.0, -21.0 * INCH))
	if SoloController.unit_in_reserve(res):
		ReserveFacade.keep_waiting(_main)
		await _runner.simulate_frames(4)
	(MissionCatalog.get_mission("reserve_fixture")["reserves"] as Dictionary)["recycle"] = true   # Last Stand's return
	var src := res.source_data as OPRApiClient.OPRUnit   # a real profile, so the full-strength copy can be built
	src.name = res.get_name()
	src.size = res.models.size()
	src.base_size_round = 25
	src.game_system = "gf"
	res.unit_properties["faction_folder"] = "ratmen_clans"
	ReserveFacade.destroy_unit(_main, res)
	var copies: Array = _main.opr_army_manager.get_game_units_for_player(1).filter(func(g: GameUnit) -> bool:
		return bool(g.unit_properties.get("recycled", false)))
	assert_int(copies.size()).override_failure_message("one full-strength copy in reserve: %s" % _log_text()).is_equal(1)


func test_reserve_rolls_draw_from_core_stream_preserve_order_and_display_in_tray() -> void:
	var both: Array = await _deploy()
	var ai: Array = both[0]
	var hu: Array = both[1]
	var held_hu: Array = hu.filter(func(u: GameUnit) -> bool: return bool(u.unit_properties.get("mission_reserve", false)))
	var held_ai: Array = ai.filter(func(u: GameUnit) -> bool: return bool(u.unit_properties.get("mission_reserve", false)))
	_main.battle_log.clear()
	_main.solo_controller.drain_decisions()
	_main.seed_tray_rng(123)

	var ref := RandomNumberGenerator.new()
	ref.seed = 123

	# Round guard: round 1 draws nothing, logs nothing, records no dice.
	await ReserveFacade.mission_reserve_rolls(_main, 1)
	assert_str(_log_text()).not_contains("Reserve roll:")
	var r1_dice: Array = _main.solo_controller.drain_decisions().filter(func(d: Dictionary) -> bool:
		return str(d.get("kind", "")) == "dice")
	assert_array(r1_dice).is_empty()

	# Round 2: attacker (human, 2 held) then defender (AI, 3 held) match exact core stream order.
	var want_hu: Array = [ref.randi_range(1, 6), ref.randi_range(1, 6)]
	var want_ai: Array = [ref.randi_range(1, 6), ref.randi_range(1, 6), ref.randi_range(1, 6)]
	await ReserveFacade.mission_reserve_rolls(_main, 2)
	var text := _log_text()
	for i in held_hu.size():
		var gu := held_hu[i] as GameUnit
		var face := int(want_hu[i])
		var expected := "Reserve roll: %s rolls %d (needs 4+) — %s" % [
			gu.get_name(), face, "arrives this round" if face >= 4 else "stays off the table"]
		assert_str(text).contains(expected)
		assert_bool(SoloController.may_arrive_this_round(gu, 2)).is_equal(face >= 4)
	for i in held_ai.size():
		var gu := held_ai[i] as GameUnit
		var face := int(want_ai[i])
		var expected := "Reserve roll: %s rolls %d (needs 4+) — %s" % [
			gu.get_name(), face, "arrives this round" if face >= 4 else "stays off the table"]
		assert_str(text).contains(expected)
		assert_bool(SoloController.may_arrive_this_round(gu, 2)).is_equal(face >= 4)

	# Tray display shows the last rolled side's exact faces, and dice trace records both sides in order.
	var tray_per: Dictionary = _main.dice_roller_control.per_dice_result()
	var shown: Array = []
	for i in tray_per.size():
		shown.append(int(tray_per.get("die_%d" % i, 0)))
	assert_array(shown).is_equal(want_ai)
	var r2_dice: Array = _main.solo_controller.drain_decisions().filter(func(d: Dictionary) -> bool:
		return str(d.get("kind", "")) == "dice")
	assert_int(r2_dice.size()).is_equal(2)
	if r2_dice.size() >= 2:
		assert_array(r2_dice[0]["faces"]).is_equal(want_hu)
		assert_array(r2_dice[1]["faces"]).is_equal(want_ai)

	# Stream continuity: round 3 continues directly from the advanced core stream.
	var next_hu: Array = [ref.randi_range(1, 6), ref.randi_range(1, 6)]
	var next_ai: Array = [ref.randi_range(1, 6), ref.randi_range(1, 6), ref.randi_range(1, 6)]
	await ReserveFacade.mission_reserve_rolls(_main, 3)
	var r3_dice: Array = _main.solo_controller.drain_decisions().filter(func(d: Dictionary) -> bool:
		return str(d.get("kind", "")) == "dice")
	assert_int(r3_dice.size()).is_equal(2)
	if r3_dice.size() >= 2:
		assert_array(r3_dice[0]["faces"]).is_equal(next_hu)
		assert_array(r3_dice[1]["faces"]).is_equal(next_ai)
