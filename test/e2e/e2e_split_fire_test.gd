extends GdUnitTestSuite
## E2E — #226 SPLIT FIRE (GF v3.5.1 p.8: "Each group may be fired at a different target,
## however you may fire only at up to two different targets"): the declared split resolves
## each weapon group at ITS target and completes the activation exactly once. Drives the
## real volley resolvers on main.tscn (the dialog itself is player-side; headless bypasses).

const SlicePin := preload("res://test/one_core/slice_pin.gd")
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254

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


func _armed(pid: int, unit_name: String, pos: Vector3, weapon_names: Array) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [pos])
	var opr := OPRApiClient.OPRUnit.new()
	var ws: Array[OPRApiClient.OPRWeapon] = []
	for wn in weapon_names:
		var w := OPRApiClient.OPRWeapon.new()
		w.name = str(wn)
		w.range_value = 24
		w.attacks = 2
		ws.append(w)
	opr.weapons = ws
	u.source_type = "opr"
	u.source_data = opr
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## A 3-model heavy-weapon-team fixture with per-model loadout pins (the EquipmentDistributor
## truth alive_bearers_of reads): models 0+1 carry the Rifle, model 2 the Launcher (count 1).
func _team(pid: int, unit_name: String, pos: Vector3) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name,
		[pos, pos + Vector3(0.05, 0, 0), pos + Vector3(0.10, 0, 0)])
	var opr := OPRApiClient.OPRUnit.new()
	var ws: Array[OPRApiClient.OPRWeapon] = []
	var rifle := OPRApiClient.OPRWeapon.new()
	rifle.name = "Rifle"
	rifle.range_value = 24
	rifle.attacks = 2
	rifle.count = 2
	ws.append(rifle)
	var launcher := OPRApiClient.OPRWeapon.new()
	launcher.name = "Launcher"
	launcher.range_value = 24
	launcher.attacks = 1
	launcher.count = 1
	ws.append(launcher)
	opr.weapons = ws
	u.source_type = "opr"
	u.source_data = opr
	(u.models[0] as ModelInstance).properties["weapons"] = [{"name": "Rifle"}]
	(u.models[1] as ModelInstance).properties["weapons"] = [{"name": "Rifle"}]
	(u.models[2] as ModelInstance).properties["weapons"] = [{"name": "Launcher"}]
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## The split-fire ask's weapon names (one seam for every case below).
func _offered(shooter: GameUnit, target: GameUnit) -> Array:
	return _main._solo_split_fire_offer_names(shooter, target)


func test_dead_bearer_weapon_is_not_offered_for_split() -> void:
	# NML-983 (maintainer game, heavy weapon team at 1/3 models): the split ask still listed every
	# gun. A weapon whose every pinned bearer is DEAD must not be offered — its volley would roll
	# zero dice (alive_bearers_of, the X2/B15 truth) — and with only one living weapon left the
	# ask (needs >= 2 names) must not open at all.
	var shooter := _team(1, "Team", Vector3.ZERO)
	var foe := _armed(2, "Foe", Vector3(8.0 * INCH, 0, 0), [])
	var bearer := shooter.models[2] as ModelInstance
	bearer.is_alive = false
	bearer.node.visible = false
	await E2EBoot.start_activation(_main, shooter)   # the offer reads the core's volley of the open activation
	var names: Array = _offered(shooter, foe)
	assert_array(names) \
		.override_failure_message("NML-983: a weapon with every pinned bearer dead was still offered for split fire (offered: %s)" % [names]) \
		.not_contains(["Launcher"])
	assert_array(names).contains(["Rifle"])


func test_alive_bearer_weapons_stay_offered() -> void:
	# Counter-case: with all bearers alive both names are offered — the NML-983 filter must not
	# eat living specialists (nor units without per-model loadout data, which keep ratio scaling).
	var shooter := _team(1, "TeamAlive", Vector3.ZERO)
	var foe := _armed(2, "FoeAlive", Vector3(8.0 * INCH, 0, 0), [])
	await E2EBoot.start_activation(_main, shooter)
	var names: Array = _offered(shooter, foe)
	assert_array(names).contains(["Rifle", "Launcher"])


## volley_shots DOOR: a Limited weapon already fired this game is out of the core's volley, so the split ask must not
## offer it (and the volley's tracers must not show it); the unspent gun stays. A target out of every weapon's reach gets
## no name at all: the offer never names a weapon for a shot the core would not fire.
func test_spent_limited_weapon_is_neither_offered_nor_shown() -> void:
	var shooter := _armed(1, "Gunner", Vector3.ZERO, ["Rifle", "Missile"])
	((shooter.source_data as OPRApiClient.OPRUnit).weapons[1] as OPRApiClient.OPRWeapon).special_rules = ["Limited"] as Array[String]
	var foe := _armed(2, "FoeL", Vector3(8.0 * INCH, 0, 0), [])
	var far := _armed(2, "FoeFar", Vector3(40.0 * INCH, 0, 0), [])
	_main.solo_controller.mark_limited_used(shooter, {"name": "Missile"})
	await E2EBoot.start_activation(_main, shooter)
	var core: Object = _main.solo_controller._core_node_ready()
	var h := int((CoreActivation._sessions[shooter.unit_id] as Dictionary)["handle"])
	var before := JSON.stringify(core.plain_of(h))
	var names: Array = _offered(shooter, foe)
	assert_str(JSON.stringify(core.plain_of(h))).override_failure_message("the query changed the live session's state").is_equal(before)
	assert_array(names) \
		.override_failure_message("a spent Limited weapon was offered for split fire (offered: %s)" % [names]) \
		.contains_exactly(["Rifle"])
	assert_array(_offered(shooter, far)).is_empty()
	var shown: Array = CoreActivation.volley_record(_main, shooter, foe).map(
		func(sh: Dictionary) -> String: return str((sh["profile"] as Dictionary).get("name", "")))
	assert_array(shown).contains_exactly(["Rifle"])


## volley_shots DOOR, RED on the table's list: a weapon that reaches the target on its printed range but not through the
## target's Ranged Shrouding (-4"/-6") is kept by the core's volley with 0 attacks: no tracer, but the split ask still offers
## it (NML-983: a living weapon that cannot fire at THIS target is exactly what the ask sends at the other one). The table's
## own list cut it before the offer, so the player could never split it away.
func test_a_weapon_shrouding_puts_out_of_reach_is_still_offered_for_split() -> void:
	var shooter := _armed(1, "Rifles", Vector3.ZERO, ["Rifle"])
	var cannon := OPRApiClient.OPRWeapon.new()
	cannon.name = "Cannon"
	cannon.range_value = 36
	cannon.attacks = 1
	(shooter.source_data as OPRApiClient.OPRUnit).weapons.append(cannon)
	var foe := _armed(2, "Veiled", Vector3(21.0 * INCH, 0, 0), [])
	foe.unit_properties["special_rules"] = ["Ranged Shrouding"]
	await E2EBoot.start_activation(_main, shooter)
	var names: Array = _offered(shooter, foe)
	assert_array(names) \
		.override_failure_message("the shrouded target: the Rifle that cannot reach it must stay offered for split (offered: %s)" % [names]) \
		.contains_exactly(["Rifle", "Cannon"])
	var fires := {}
	for sh in CoreActivation.volley_record(_main, shooter, foe):
		fires[str((sh["profile"] as Dictionary).get("name", ""))] = int(sh["attacks"])
	assert_dict(fires).override_failure_message("the core's record: the Rifle fires nothing at the shrouded target").is_equal({"Rifle": 0, "Cannon": 1})


## volley_shots DOOR cost: the offer and the tracers ask the core once per call; a 20-model unit against a 10-model
## target must stay far below a frame hitch. Prints the worst of 10 calls (the PR body quotes it).
func test_volley_record_cost_on_a_big_unit() -> void:
	var at: Array = []
	for i in 20:
		at.append(Vector3(float(i % 5) * 1.2 * INCH, 0, float(i / 5) * 1.2 * INCH))
	var shooter := E2EBoot.make_unit(_main, 1, "Horde", at)
	var opr := OPRApiClient.OPRUnit.new()
	var ws: Array[OPRApiClient.OPRWeapon] = []
	for wn in ["Rifle", "Pistol", "Launcher"]:
		var w := OPRApiClient.OPRWeapon.new()
		w.name = wn
		w.range_value = 24
		w.attacks = 2
		w.count = 20 if wn != "Launcher" else 2
		ws.append(w)
	opr.weapons = ws
	shooter.source_type = "opr"
	shooter.source_data = opr
	_main.opr_army_manager.game_units[shooter.unit_id] = shooter
	var tat: Array = []
	for i in 10:
		tat.append(Vector3(14.0 * INCH + float(i % 5) * 1.2 * INCH, 0, float(i / 5) * 1.2 * INCH))
	var foe := E2EBoot.make_unit(_main, 2, "Wall", tat)
	_main.opr_army_manager.game_units[foe.unit_id] = foe
	await E2EBoot.start_activation(_main, shooter)
	var worst := 0
	var names: Array = []
	for k in 10:
		var t0 := Time.get_ticks_usec()
		names = _offered(shooter, foe)
		worst = maxi(worst, Time.get_ticks_usec() - t0)
	print("volley_shots cost: worst of 10 offer calls %.2f ms (20 models x 3 weapons vs 10 models)" % (worst / 1000.0))
	assert_array(names).contains_exactly(["Rifle", "Pistol", "Launcher"])
	assert_int(worst).is_less(250000)


func test_declared_split_fires_each_group_at_its_target(timeout := 240000) -> void:
	var shooter := _armed(1, "Tank", Vector3.ZERO, ["Rifle", "Cannon"])
	var foe_a := _armed(2, "FoeA", Vector3(8.0 * INCH, 0, 0), [])
	var foe_b := _armed(2, "FoeB", Vector3(0, 0, 8.0 * INCH), [])
	await E2EBoot.start_activation(_main, shooter)   # the explicit activation a player opens first
	await SoloHarness.split_fire(_main, shooter, foe_a, foe_b, ["Cannon"])
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	assert_str(text).contains("Split fire: Tank fires at FoeA and FoeB")
	assert_str(text) \
		.override_failure_message("#226 — the A-volley did not fire the unchecked weapon at FoeA (log: %s)" % text.strip_edges()) \
		.contains("fires Rifle at FoeA")
	assert_str(text).contains("fires Cannon at FoeB")
	assert_str(text).not_contains("fires Cannon at FoeA")
	assert_str(text).not_contains("fires Rifle at FoeB")
	assert_bool(shooter.is_activated).is_true()   # completed exactly once, after volley B
	await E2EBoot.settle(get_tree())   # the activation's trailing bookkeeping, before gdUnit reads


func test_shaken_before_split_confirmation_cannot_fire_either_group() -> void:
	var shooter := _armed(1, "Tank", Vector3.ZERO, ["Rifle", "Cannon"])
	var a := _armed(2, "FoeA", Vector3(8 * INCH, 0, 0), [])
	var b := _armed(2, "FoeB", Vector3(0, 0, 8 * INCH), [])
	await E2EBoot.start_activation(_main, shooter)
	shooter.is_shaken = true
	await SoloHarness.split_fire(_main, shooter, a, b, ["Cannon"])
	assert_bool(shooter.unit_properties.has("shot_round")).is_false()
	assert_bool(shooter.is_activated).is_false()
	assert_bool(CoreActivation.session_open(shooter.unit_id)).is_true()


func _split_attempt(manual: bool, second_only: bool) -> void:
	_main.seed_tray_rng(7)
	_main.opr_army_manager.current_round = 1
	SoloHarness.fast(_main)
	SoloHarness.instant(_main)
	var tank := _armed(1, "Tank", Vector3.ZERO, ["Rifle", "Cannon"])
	var a := _armed(2, "FoeA", Vector3(8 * INCH, 0, 0), [])
	var b := _armed(2, "FoeB", Vector3(0, 0, 8 * INCH), [])
	for foe in [a, b]:
		foe.is_activated = true
		var m := foe.models[0] as ModelInstance
		var body: Node3D = _main.object_manager.spawn_miniature(m.node.global_position, false)
		body.set_meta("game_unit", foe)
		m.node.queue_free()
		m.node = body
	_armed(1, "Reserves", Vector3(50 * INCH, 0, 0), [])
	_armed(2, "Watchers", Vector3(-50 * INCH, 0, 0), ["Rifle"])
	await _runner.simulate_frames(1)
	await E2EBoot.start_activation(_main, tank)
	var stamps := []
	var commits := []
	_main.human_attack_resolved.connect(func(u: GameUnit, _melee: bool):
		stamps.append([u.unit_properties.get("shot_round"), u.is_activated]))
	_main.radial_menu_controller.activation_committed.connect(func(u: GameUnit):
		if u == tank:
			commits.append(CoreActivation.last_target))
	if second_only:
		await SoloHarness.split_fire(_main, tank, a, b, ["Rifle", "Cannon"])
	else:
		await SoloHarness.choose_split(_main, tank, a, ["Cannon"], ["Rifle"])
		assert_bool(await SoloHarness.click_target(_main, a)).is_true()
		var esc := InputEventKey.new()
		esc.keycode = KEY_ESCAPE
		esc.pressed = true
		await SoloHarness.targeting_input(_main, esc)
		assert_object(SoloHarness.targeting_unit(_main)).is_null()
		assert_bool(CoreActivation.session_open(tank.unit_id)).is_true()
		assert_array(stamps).is_empty()
		assert_bool(tank.unit_properties.has("shot_round")).is_false()
		await SoloHarness.choose_split(_main, tank, a, ["Cannon"], ["Rifle"])
		assert_bool(await SoloHarness.click_target(_main, b)).is_true()
		assert_bool(await SoloHarness.click_target(_main, a)).is_true()
		assert_array(stamps).is_empty()
		assert_array(commits).is_empty()
		if manual:
			SlicePin.deny(b)
		await SoloHarness.confirm_split(_main)
	await E2EBoot.settle(get_tree())
	var text := ""
	for e in _main.battle_log.entries():
		text += str(e.text) + "\n"
	if not second_only:
		assert_int(text.count("pick a DIFFERENT unit")).is_equal(1)
		assert_int(text.count("Split fire is declared")).is_equal(1)
	if not manual:
		var rifle := text.find("fires Rifle at FoeB" if second_only else "fires Rifle at FoeA")
		assert_int(rifle).is_greater(-1)
		assert_int(text.find("fires Cannon at FoeB")).is_greater(rifle)
	assert_int(text.count("free roll:")).is_equal(1 if manual else 0)
	assert_array(stamps).contains_exactly([[1, false]])
	assert_array(commits).contains_exactly([null if manual else (b if second_only else a)])
	assert_bool(tank.is_activated).is_true()
	assert_bool(CoreActivation.session_open(tank.unit_id)).is_false()


func test_split_pick_cancel_and_confirm() -> void:
	await _split_attempt(false, false)


func test_unsupported_split_gives_one_free_roll() -> void:
	await _split_attempt(true, false)


func test_only_second_group_fires_and_completes() -> void:
	await _split_attempt(false, true)
