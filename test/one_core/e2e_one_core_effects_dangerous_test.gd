extends GdUnitTestSuite
## Dangerous Terrain + Wound Morale + human hero-morale choice through the rules core.
## Frozen table witness recorded on unmodified origin/main (`test/fixtures/one_core/golden_effects_dangerous_table.json`),
## covering plain/zero/unstable/epoch/wreck/human-auto/shaken-idle/deferred-morale/lone-hero cases plus the
## solo/hotseat/AI/online seat matrix, remote peer wound_alloc + peer-drop fallback, and human hero-morale choice.
## Real: scenes/main.tscn, NmlCore, CoreActivation, BattleLog, SoloController, DiceRollerControl.
## Constructed: deterministic units (ParityTable/E2EBoot), painted Dangerous cells, FakeNet transport stub.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const GOLDEN_PATH := "res://test/fixtures/one_core/golden_effects_dangerous_table.json"
const GUEST_PEER := 42
const INCH := 0.0254
const SIDE := {
	"quality": 4, "defense": 4, "tough": 1, "x_in": 0.0, "z_step_in": 1.2,
	"game_system": "gf", "faction_folder": "battle_brothers", "rules": [],
}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 4, "rules": []}


class FakeNet extends "res://scripts/network_manager.gd":
	var sent: Array = []
	var my_slot := 1

	func is_multiplayer_active() -> bool:
		return true

	func get_my_player_slot() -> int:
		return my_slot

	func _validate_rpc_ready(_context: String = "") -> bool:
		return true

	func slot_has_human_peer(slot: int) -> bool:
		return slot != my_slot and peer_to_slot.values().has(slot)

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		sent.append({"t": type, "p": payload, "to": target_peer})
		return true

	func broadcast_log_event(category: int, text: String, ai: bool = false, detail: String = "") -> void:
		sent.append({"t": "log", "p": {"category": category, "text": text, "ai": ai, "detail": detail}})

	func broadcast_model_wounds(_m: Variant) -> void:
		pass


var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Node
var _net: FakeNet
var _epoch0 := 0
var _painted: Dictionary = {}


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	SoloHarness.lesson_paused(_main, true)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	CoreActivation._choice_on = {}
	_painted = {}


func after_test() -> void:
	_unpaint()
	_end_session()
	AiActRecorder.rules_epoch = _epoch0
	if _main != null:
		CoreActivation.reset_all(_main)
		CoreActivation._choice_on = {}
		_main.solo_ai_slots = {}
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unpaint() -> void:
	if _main != null and not _painted.is_empty():
		DangerousHarness.unpaint_cells(_main, _painted)
		_painted = {}


func _end_session() -> void:
	if _main != null and _real_net != null:
		_main.network_manager = _real_net
	if _net != null:
		_net.free()
		_net = null


func _online_host(peers: Dictionary) -> void:
	_end_session()
	_net = FakeNet.new()
	_net.is_host = true
	_net.my_slot = 1
	_net.army_manager = _main.opr_army_manager
	_net.peer_to_slot = peers
	_main.network_manager = _net
	_main.solo_ai_slots = {}
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	SoloHarness.controller(_main)


func _reset_board(ai_slots: Array[int] = [2], epoch := -1) -> void:
	_unpaint()
	_end_session()
	DangerousHarness.clear_units(_main)
	CoreActivation.reset_all(_main)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	AiActRecorder.rules_epoch = _epoch0 if epoch < 0 else epoch
	if ai_slots.is_empty():
		_main.solo_ai_slots = {}
		_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
		SoloHarness.controller(_main)
	else:
		SoloHarness.start(_main, ai_slots, 1)
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	_main.battle_log.clear()


func _seed_faces(want: Array) -> void:
	for cand in range(200000):
		var rng := RandomNumberGenerator.new()
		rng.seed = cand
		var ok := true
		for w in want:
			if rng.randi_range(1, 6) != int(w):
				ok = false
				break
		if ok:
			_main.seed_tray_rng(cand)
			return
	fail("no tray RNG seed found for faces %s" % str(want))


func _make_unit(pid: int, unit_name: String, models: int, x_in := 0.0, extra := {}, weapon := {}) -> GameUnit:
	var spec := SIDE.merged({"player": pid, "name": unit_name, "models": models, "x_in": x_in}, true).merged(extra, true)
	var u: GameUnit = ParityTable._make_unit(_main, spec, weapon)
	# Progressive z spacing breaks every centroid distance tie so casualty order is unique across table & core.
	for i in range(models):
		var m := u.models[i] as ModelInstance
		if m != null and m.node != null:
			m.node.global_position = Vector3(x_in * INCH, 0.0, (float(i) * 1.2 + float(i * i) * 0.12) * INCH)
	return u


func _make_mixed_tough_unit(pid: int, unit_name: String, x_in := 0.0) -> GameUnit:
	var u := _make_unit(pid, unit_name, 2, x_in, {}, {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 2, "rules": []})
	var m0 := u.models[0] as ModelInstance
	var m1 := u.models[1] as ModelInstance
	m0.wounds_max = 1
	m0.wounds_current = 1
	m0.properties["weapons"] = [{"name": "Rifle"}]
	m1.wounds_max = 3
	m1.wounds_current = 3
	m1.properties["weapons"] = [{"name": "Flamer"}]
	return u


func _join_hero(host: GameUnit, hero: GameUnit) -> void:
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host


func _snap(u: GameUnit, hero: GameUnit = null) -> Dictionary:
	var out := {
		"alive": u.get_alive_count(),
		"wounds": u.models.map(func(m: ModelInstance) -> int: return m.wounds_current if m.is_alive else 0),
		"shaken": u.is_shaken,
	}
	if hero != null:
		out["hero_alive"] = hero.get_alive_count()
		out["hero_wounds"] = hero.models.map(func(m: ModelInstance) -> int: return m.wounds_current if m.is_alive else 0)
		out["hero_shaken"] = hero.is_shaken
	return out


func _log_lines() -> Array:
	var out: Array = []
	for e in _main.battle_log.entries():
		out.append("%d|%s" % [int((e as Dictionary)["category"]), str((e as Dictionary)["text"])])
	return out


static func _norm_lines(lines: Array) -> Array:
	return lines.filter(func(l: Variant) -> bool: return not str(l).contains(": the owner allocates "))


static func _json_ints(v: Variant) -> Variant:
	if v is float and is_equal_approx(v, round(v)):
		return int(round(v))
	if v is Array:
		return (v as Array).map(_json_ints)
	if v is Dictionary:
		var out := {}
		for k in v:
			out[k] = _json_ints(v[k])
		return out
	return v


static func _norm_state(cname: String, st: Dictionary) -> Dictionary:
	var out: Dictionary = _json_ints(st)
	if cname == "epoch_pre73" and out.has("wounds"):
		# Below EPOCH_75_TABLE_FIXES the capture seam intentionally drops kits for historic replay, so slot order differs on identical 1W models.
		var w: Array = (out["wounds"] as Array).duplicate()
		w.sort()
		out["wounds"] = w
	return out


func _feed_clicks(target: GameUnit, clicks: Array, seen: Array, rebatch := false) -> Timer:
	var timer := Timer.new()
	timer.wait_time = 0.04
	_main.add_child(timer)
	var queue := clicks.duplicate()
	timer.timeout.connect(func() -> void:
		if DangerousHarness.model_pick_empty(_main) or queue.is_empty():
			return
		var idx := int(queue.front())
		var snap: Array = target.models.map(func(m: ModelInstance) -> int: return m.wounds_current if m.is_alive else 0)
		if SoloHarness.wound_pick(_main, target, idx):
			queue.pop_front()
			if idx >= 0:
				seen.append(snap)
			if rebatch and (queue.is_empty() or int(queue.front()) < 0):
				SoloHarness.instant(_main, true))
	timer.start()
	return timer


func _schedule_hero_prompt(accept: bool, seen: Array, rebatch := false) -> Timer:
	var timer := Timer.new()
	timer.wait_time = 0.04
	_main.add_child(timer)
	timer.timeout.connect(func() -> void:
		if not is_instance_valid(_main):
			return
		for c in _main.get_children():
			if c is PromptCard and (c as PromptCard).visible and (c as PromptCard).title == "Hero morale":
				seen.append(true)
				if rebatch:
					SoloHarness.instant(_main, true)
				if accept:
					(c as PromptCard).ok_button.pressed.emit()
				else:
					(c as PromptCard).cancel_button.pressed.emit()
				timer.stop()
				return)
	timer.start()
	return timer


func _until(cond: Callable, seconds := 20.0) -> void:
	var waited := 0.0
	while not cond.call() and waited < seconds:
		await get_tree().create_timer(0.04).timeout
		waited += 0.04


func _requests() -> Array:
	return _net.sent.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll") if _net != null else []


func _run_golden_case(case_name: String) -> Dictionary:
	match case_name:
		"plain_wounds":
			_reset_board([2], _epoch0)
			var u := _make_unit(2, "Grunts", 4, 0.0, {}, RIFLE)
			_seed_faces([1, 4, 1, 5])
			await DangerousHarness.pay_dangerous(_main, u, 4)
			return {"case": case_name, "state": _snap(u), "lines": _log_lines()}
		"zero_wounds":
			_reset_board([2], _epoch0)
			var u := _make_unit(2, "Scouts", 4, 0.0, {}, RIFLE)
			_seed_faces([2, 3, 4, 6])
			await DangerousHarness.pay_dangerous(_main, u, 4)
			return {"case": case_name, "state": _snap(u), "lines": _log_lines()}
		"unstable_ruin":
			_reset_board([2], _epoch0)
			var u := _make_unit(2, "Beasts", 4, 0.0, {}, RIFLE)
			DangerousHarness.set_unstable_cause(_main, u)
			_seed_faces([1, 5, 6, 3])
			await DangerousHarness.pay_dangerous(_main, u, 4)
			return {"case": case_name, "state": _snap(u), "lines": _log_lines()}
		"epoch_pre73":
			_reset_board([2], AiActRecorder.EPOCH_73_V36 - 1)
			var u := _make_unit(2, "OldGuard", 4, 0.0, {}, RIFLE)
			_seed_faces([1, 3, 5, 2])
			await DangerousHarness.pay_dangerous(_main, u, 4)
			return {"case": case_name, "state": _snap(u), "lines": _log_lines()}
		"epoch_73_plus":
			_reset_board([2], _epoch0)
			var u := _make_unit(2, "NewGuard", 4, 0.0, {}, RIFLE)
			_seed_faces([1, 3, 5, 2])
			await DangerousHarness.pay_dangerous(_main, u, 4)
			return {"case": case_name, "state": _snap(u), "lines": _log_lines()}
		"transport_wreck":
			_reset_board([2], _epoch0)
			var tr := _make_unit(2, "Carrier", 1, -6.0, {"rules": ["Transport(6)"]})
			var cargo := _make_unit(2, "Cargo", 3, 0.0, {}, RIFLE)
			_seed_faces([1, 6, 1])
			await DangerousHarness.transport_spill(_main, tr, [cargo])
			return {"case": case_name, "state": _snap(cargo), "lines": _log_lines()}
		"human_auto_mixed_tough", "human_auto_point":
			_reset_board([2], _epoch0)
			var walkers := _make_mixed_tough_unit(1, "Walkers", 0.0)
			for i in walkers.models.size():
				walkers.models[i].node.set_meta("network_id", 710 + i)
			_make_unit(1, "Reserve", 1, -10.0, {}, {})
			var foe := _make_unit(2, "Dummy", 1, 20.0, {}, {})
			foe.is_activated = true
			_painted = DangerousHarness.paint_dangerous_cells(_main, [
				Vector3(4.0 * INCH, 0.0, 0.0), Vector3(7.0 * INCH, 0.0, 0.0)])
			_seed_faces([1, 3, 5, 4])
			var rolls := [0]
			var landing := {}
			var on_roll := func(_t: int) -> void:
				rolls[0] += 1
				if rolls[0] == 1:
					for leg in _main.solo_controller.last_move_paths:
						landing[leg["model"]] = leg["end"]
					SoloHarness.instant(_main, false)
			_main.dice_roller_control.roll_finnished.connect(on_roll)
			var seen: Array = []
			# End opens a free-count allocation. Pick one wound, then right-click to finish.
			var timer := _feed_clicks(walkers, [1, -1], seen, true)
			assert_bool(await _main.core_activation_start(walkers)).is_true()
			assert_array(_log_lines()).contains_exactly(["0|Walkers begins its activation."])
			_main.battle_log.clear()
			if case_name == "human_auto_point":
				await _main.solo_begin_auto(walkers, AiDecision.Action.RUSH)
				var goal: Vector3 = _main.solo_controller.unit_centre(walkers) + Vector3(12.0 * INCH, 0, 0)
				await SoloHarness.click_auto_point(_main, goal)
				assert_int(_main.landing_preview.ghost_count()).is_equal(2)
				assert_int(rolls[0]).is_equal(0)
				await get_tree().process_frame
				await get_tree().process_frame
				await SoloHarness.click_auto_point(_main, goal)
			else:
				await SoloHarness.auto_verb(_main, walkers, AiDecision.Action.RUSH, foe)
			assert_bool(walkers.is_activated).is_true()
			assert_bool(CoreActivation.session_open(walkers.unit_id)).is_false()
			assert_bool(CoreActivation.resolved_by_core(_main, walkers)).is_true()
			assert_int(rolls[0]).override_failure_message(str(_log_lines())).is_equal(1)
			assert_int(walkers.unit_properties.get("moved_round", -1)).is_equal(1)
			assert_float(_main.solo_controller.unit_centre(walkers).x / INCH).is_greater(0.0)
			assert_int(landing.size()).is_equal(2)
			for model: ModelInstance in landing:
				assert_float(model.node.global_position.distance_to(landing[model])).is_less(0.001)
			if _main.dice_roller_control.roll_finnished.is_connected(on_roll):
				_main.dice_roller_control.roll_finnished.disconnect(on_roll)
			timer.queue_free()
			SoloHarness.instant(_main, true)
			return {"case": case_name, "state": _snap(walkers), "prompt_clicks": seen.size(), "lines": _log_lines()}
		"shaken_idle_autofail":
			_reset_board([2], _epoch0)
			var u := _make_unit(2, "ShakenSquad", 6, 0.0, {}, RIFLE)
			for idx in [3, 4, 5]:
				(u.models[idx] as ModelInstance).is_alive = false
			u.is_shaken = true
			_make_unit(1, "Spotter", 1, 20.0, {}, {})
			_painted = DangerousHarness.paint_dangerous_cells(_main, [Vector3.ZERO])
			_seed_faces([1, 5, 4])
			await SoloHarness.activate_one_ai(_main)
			return {"case": case_name, "state": _snap(u), "lines": _log_lines()}
		"deferred_morale_single_tough":
			_reset_board([2], _epoch0)
			var titan := _make_unit(2, "Titan", 1, 0.0, {"tough": 3, "quality": 4}, {})
			var alive0 := SoloController.combined_alive(titan)
			var wounds0 := DangerousHarness.unit_wounds_now(_main, titan)
			_seed_faces([1, 1, 5, 2])
			await DangerousHarness.pay_dangerous(_main, titan, 3)
			await DangerousHarness.shooting_morale(_main, titan, alive0, wounds0, "Dangerous terrain")
			return {"case": case_name, "state": _snap(titan), "lines": _log_lines()}
		"deferred_morale_combined_hero":
			_reset_board([2], _epoch0)
			var host := _make_unit(2, "Infantry", 3, 0.0, {"quality": 5}, RIFLE)
			var hero := _make_unit(2, "Captain", 1, 0.6, {"quality": 3, "tough": 3, "rules": ["Hero"]}, {})
			_join_hero(host, hero)
			var alive0 := SoloController.combined_alive(host)
			var wounds0 := DangerousHarness.unit_wounds_now(_main, host)
			_seed_faces([1, 1, 4, 5, 6, 4, 3])
			await DangerousHarness.pay_dangerous(_main, host, 6)
			await DangerousHarness.shooting_morale(_main, host, alive0, wounds0, "Dangerous terrain")
			return {"case": case_name, "state": _snap(host, hero), "lines": _log_lines()}
		"host_dead_lone_hero_73":
			_reset_board([2], _epoch0)
			var host := _make_unit(2, "Bodyguard", 1, 0.0, {"quality": 4}, {})
			var hero := _make_unit(2, "Champion", 1, 0.6, {"quality": 3, "tough": 3, "rules": ["Hero"]}, {})
			_join_hero(host, hero)
			_seed_faces([1, 1, 4, 5])
			await DangerousHarness.pay_dangerous(_main, host, 4)
			return {"case": case_name, "state": _snap(host, hero), "lines": _log_lines()}
	return {"case": case_name, "error": "unknown case"}


const GOLDEN_CASES := [
	"plain_wounds",
	"zero_wounds",
	"unstable_ruin",
	"epoch_pre73",
	"epoch_73_plus",
	"transport_wreck",
	"human_auto_mixed_tough",
	"shaken_idle_autofail",
	"deferred_morale_single_tough",
	"deferred_morale_combined_hero",
	"host_dead_lone_hero_73",
]


func _record_or_load_golden() -> Dictionary:
	if OS.get_environment("NML_RECORD_DANGEROUS_GOLDEN") == "1":
		var recorded := {"schema": "nml-effects-dangerous-golden-v1", "cases": []}
		for cname in GOLDEN_CASES:
			(recorded["cases"] as Array).append(await _run_golden_case(cname))
		var f := FileAccess.open(GOLDEN_PATH, FileAccess.WRITE)
		assert_object(f).is_not_null()
		f.store_string(JSON.stringify(recorded, "  ") + "\n")
		f.close()
		return {"recorded": true, "data": recorded}
	assert_bool(FileAccess.file_exists(GOLDEN_PATH)).override_failure_message(
		"frozen golden missing: %s" % GOLDEN_PATH).is_true()
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(GOLDEN_PATH))
	assert_bool(parsed is Dictionary).is_true()
	return {"recorded": false, "data": parsed}


## Feed both results through the live wound-morale step. Re-arm the carried fields between
## hits so a second drop cannot hide behind the first one having emptied them.
func test_shaken_is_landed_once_for_the_host_and_joined_hero() -> void:
	_reset_board()
	var host := _make_unit(2, "Escort", 5)
	var hero := _make_unit(2, "Captain", 1, 0.6, {"rules": ["Hero"]})
	_join_hero(host, hero)
	_make_unit(1, "Spotter", 1, 20.0)
	var previous := SoloController.mission_markers
	_main.terrain_overlay.update_objectives([Vector3.ZERO, Vector3.RIGHT])
	var items := [{"carry": true, "carried_by": host.unit_id}, {"carry": true, "carried_by": hero.unit_id}]
	SoloController.mission_markers = items
	for i in [2, 3, 4]:
		(host.models[i] as ModelInstance).is_alive = false
	_seed_faces([1])
	var first := await CoreActivation.run_wound_morale(_main, host, 6, 6)
	assert_str(str(first.get("outcome"))).is_equal("shaken")
	assert_bool(bool(first.get("already_shaken", true))).is_false()
	assert_bool(host.is_shaken and hero.is_shaken).is_true()
	assert_str(items[0]["carried_by"]).is_empty()
	assert_str(items[1]["carried_by"]).is_empty()
	var radial: RadialMenuController = _main.radial_menu_controller
	var marker: Node = radial._get_unit_token_node(host).get_node_or_null("ShakenMarker")
	assert_object(marker).is_not_null()
	assert_object(radial._get_unit_token_node(hero).get_node_or_null("ShakenMarker")).is_null()
	var lines := "\n".join(_log_lines())
	assert_int(lines.count("fails morale — Shaken")).is_equal(1)
	assert_int(lines.count("Relic dropped by")).is_equal(2)

	items[0]["carried_by"] = host.unit_id
	items[1]["carried_by"] = hero.unit_id
	(host.models[1] as ModelInstance).is_alive = false
	var again := await CoreActivation.run_wound_morale(_main, host, 3, 3)
	SoloController.mission_markers = previous
	assert_str(str(again.get("outcome"))).is_equal("shaken")
	assert_bool(bool(again.get("already_shaken", false))).is_true()
	assert_bool(host.is_shaken and hero.is_shaken).is_true()
	assert_object(radial._get_unit_token_node(host).get_node_or_null("ShakenMarker")).is_same(marker)
	assert_str(items[0]["carried_by"]).is_equal(host.unit_id)
	assert_str(items[1]["carried_by"]).is_equal(hero.unit_id)
	lines = "\n".join(_log_lines())
	assert_int(lines.count("is already Shaken")).is_equal(1)
	assert_int(lines.count("fails morale — Shaken")).is_equal(2)
	assert_int(lines.count("Relic dropped by")).is_equal(2)


func test_passed_wound_morale_keeps_the_relic_and_logs_the_core_line_once() -> void:
	_reset_board()
	var unit := _make_unit(2, "Bearer", 2)
	(unit.models[1] as ModelInstance).is_alive = false
	_main.terrain_overlay.update_objectives([Vector3.ZERO])
	var previous := SoloController.mission_markers
	var item := {"carry": true, "carried_by": unit.unit_id}
	SoloController.mission_markers = [item]
	_seed_faces([6])
	var result := await CoreActivation.run_wound_morale(_main, unit, 2, 2)
	SoloController.mission_markers = previous
	assert_str(str(result.get("outcome"))).is_equal("passed")
	assert_bool(unit.is_shaken).is_false()
	assert_str(item["carried_by"]).is_equal(unit.unit_id)
	assert_int("\n".join(_log_lines()).count("passes morale")).is_equal(1)


## Only the earlier bend clips the cell. The start, final point and straight chord all miss it.
func test_manual_rush_keeps_the_earlier_bend_and_tests_morale_at_half(timeout := 60000) -> void:
	_reset_board([2], _epoch0)
	var u := _make_unit(1, "Runners", 6, -1.2, {}, RIFLE)
	for i in u.models.size():
		u.models[i].node.set_meta("network_id", 720 + i)
		u.models[i].is_alive = i < 4
	_make_unit(1, "Reserve", 1, -12.0)
	_make_unit(2, "Dummy", 1, 24.0).is_activated = true
	var overlay: Node = _main.terrain_overlay
	var cell: Vector2i = overlay.world_to_cell(Vector3(1.5, 0, 1.5) * INCH)
	_painted[cell] = overlay.grid_cells.get(cell)
	overlay.grid_cells[cell] = overlay.TerrainType.DANGEROUS
	assert_bool(await _main.core_activation_start(u)).is_true()
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.RUSH)
	var bend := PackedVector2Array([Vector2(-1.2, 0) * INCH, Vector2(-0.2, 0.1) * INCH, Vector2(-INCH, 0)])
	# Finish the same Rush by hand. Only the first drop crosses the dangerous cell.
	var finish := PackedVector2Array([bend[-1], Vector2(-1.6, 0) * INCH])
	const Drop := preload("res://test/support/strafe_facade.gd")
	var drop_id := 0
	for path: PackedVector2Array in [bend, finish]:
		u.models[0].node.global_position.x = path[-1].x
		var drop := CoreActivation.place(_main, u, AiDecision.Action.RUSH, {720: path})
		assert_bool(drop.get("ok", false)).override_failure_message(str(drop)).is_true()
		drop_id += 1
		_main.move_trails.ledger.record(1, u.unit_id, u.get_name(), 720, path, drop_id)
		await Drop.drop(_main, [{"node": u.models[0].node, "path": path, "inches": MoveLedger.length_inches(path)}])
	_seed_faces([1, 5, 4, 3, 6])
	await _main.radial_menu_controller.card_end_activation(u)
	var text := "\n".join(_log_lines())
	assert_int(text.count("takes one Dangerous terrain test")).override_failure_message(text).is_equal(1)
	assert_int(u.get_alive_count()).is_equal(3)
	assert_int(text.count("passes morale")).is_equal(1)
	assert_bool(u.is_activated).is_true()


func test_point_rush_pays_dangerous_once_on_confirm(timeout := 60000) -> void:
	var got := await _run_golden_case("human_auto_point")
	assert_int(got["prompt_clicks"]).is_equal(1)
	assert_array(got["state"]["wounds"]).contains_exactly([1, 2])
	assert_int(DangerousHarness.core_live_handles(_main)).is_equal(0)


func test_frozen_golden_dangerous_cases_match_through_core(timeout := 120000) -> void:
	var loaded := await _record_or_load_golden()
	if bool(loaded["recorded"]):
		return
	var core := DangerousHarness.core_node(_main)
	assert_object(core).is_not_null()
	assert_bool(core.has_method("step_dangerous")).override_failure_message(
		"NmlCore.step_dangerous missing (red-first on origin/main)").is_true()
	assert_bool(core.has_method("step_wound_morale")).override_failure_message(
		"NmlCore.step_wound_morale missing (red-first on origin/main)").is_true()
	assert_bool(DangerousHarness.has_core_method("run_dangerous")).override_failure_message(
		"CoreActivation.run_dangerous missing (red-first on origin/main)").is_true()
	assert_bool(DangerousHarness.has_core_method("run_wound_morale")).override_failure_message(
		"CoreActivation.run_wound_morale missing (red-first on origin/main)").is_true()
	var morale_before := DangerousHarness.core_counter("wound_morale_core_runs")
	var want_cases: Array = (loaded["data"] as Dictionary).get("cases", [])
	assert_int(want_cases.size()).is_equal(GOLDEN_CASES.size())
	for want in want_cases:
		var cname := str((want as Dictionary)["case"])
		var direct := CoreActivation.dangerous_core_runs
		var ai := CoreActivation.ai_runs
		var got := await _run_golden_case(cname)
		var standalone := cname not in ["human_auto_mixed_tough", "shaken_idle_autofail"]
		assert_int(CoreActivation.dangerous_core_runs - direct).is_equal(int(standalone))
		assert_int(CoreActivation.ai_runs - ai).is_equal(int(cname == "shaken_idle_autofail"))
		var got_st := _norm_state(cname, got["state"])
		var want_st := _norm_state(cname, want["state"])
		assert_dict(got_st).override_failure_message(
			"%s state mismatch:\n  got : %s\n  want: %s" % [cname, got_st, want_st]).is_equal(want_st)
		var expected: Array = want["lines"].duplicate()
		if cname == "human_auto_mixed_tough":
			# The core tells the wounds before their owner places them, without the table's subtotal.
			expected.erase("1|Walkers takes 1 wound (2/2)")
			expected.insert(3, expected.pop_at(expected.find("1|Walkers takes 1 wound from dangerous terrain")))
		if cname == "shaken_idle_autofail":
			# Live AI omits the wound subtotal and announces the loss after automatic morale failure.
			expected.erase("1|ShakenSquad takes 1 wound (2/6)")
			var loss: String = expected.pop_at(2)
			expected.insert(expected.size() - 1, loss)
		assert_array(_norm_lines(got["lines"])).override_failure_message(
			"%s lines mismatch:\n  got : %s\n  want: %s" % [cname, got["lines"], expected]) \
			.is_equal(_norm_lines(expected))
		if cname == "human_auto_mixed_tough":
			assert_int(int(got.get("prompt_clicks", 0))).is_equal(1)
			assert_bool((got["lines"] as Array).any(func(l: Variant) -> bool:
				return str(l).contains(": the owner allocates 1 wound"))) \
				.override_failure_message("core wound_alloc line missing: %s" % [got["lines"]]).is_true()
		assert_int(DangerousHarness.core_live_handles(_main)).override_failure_message(
			"%s leaked core handles" % cname).is_equal(0)
	assert_int(DangerousHarness.core_counter("wound_morale_core_runs") - morale_before).override_failure_message(
		"deferred morale cases bypassed CoreActivation.run_wound_morale").is_greater_equal(2)
	await E2EBoot.settle(get_tree())


func test_wound_alloc_dangerous_seats_solo_hotseat_and_ai_gate(timeout := 120000) -> void:
	if OS.get_environment("NML_RECORD_DANGEROUS_GOLDEN") == "1":
		return
	assert_bool(DangerousHarness.has_core_method("run_dangerous")).override_failure_message(
		"CoreActivation.run_dangerous missing (red-first)").is_true()
	# 1. Solo human (seat 1) mixed-Tough unit: prompts and lands on owner's clicked slot 1 (not auto slot 0).
	_reset_board([2], _epoch0)
	var solo_human := _make_mixed_tough_unit(1, "SoloHuman", 0.0)
	_seed_faces([1, 4, 5, 6])
	var on_solo := func(_t: int) -> void: SoloHarness.instant(_main, false)
	_main.dice_roller_control.roll_finnished.connect(on_solo, CONNECT_ONE_SHOT)
	var seen_solo: Array = []
	var t_solo := _feed_clicks(solo_human, [1], seen_solo, true)
	await DangerousHarness.run_dangerous(_main, solo_human, 4)
	t_solo.queue_free()
	SoloHarness.instant(_main, true)
	assert_int(seen_solo.size()).override_failure_message("solo human was not prompted for wound_alloc:dangerous").is_equal(1)
	assert_array(_snap(solo_human)["wounds"]).override_failure_message("clicked Tough model must take the wound").is_equal([1, 2])
	assert_int(DangerousHarness.core_live_handles(_main)).is_equal(0)

	# 2. Solo AI (seat 2) mixed-Tough unit: never prompts even with batch OFF; automatic order takes 1W slot 0.
	_reset_board([2], _epoch0)
	var solo_ai := _make_mixed_tough_unit(2, "SoloAI", 0.0)
	_seed_faces([1, 4, 5, 6])
	var on_ai := func(_t: int) -> void: SoloHarness.instant(_main, false)
	_main.dice_roller_control.roll_finnished.connect(on_ai, CONNECT_ONE_SHOT)
	var seen_ai: Array = []
	var t_ai := _feed_clicks(solo_ai, [1], seen_ai, true)
	await DangerousHarness.run_dangerous(_main, solo_ai, 4)
	t_ai.queue_free()
	SoloHarness.instant(_main, true)
	assert_int(seen_ai.size()).override_failure_message("AI unit must never open wound_alloc prompt").is_equal(0)
	assert_array(_snap(solo_ai)["wounds"]).override_failure_message("AI must take automatic casualty order").is_equal([0, 3])
	assert_int(DangerousHarness.core_live_handles(_main)).is_equal(0)

	# 3. Hotseat Automatic (both seats human): seat 2 human unit prompts and lands clicked slot 1.
	_reset_board([], _epoch0)
	var hs_p2 := _make_mixed_tough_unit(2, "HotseatP2", 0.0)
	_seed_faces([1, 4, 5, 6])
	var on_hs := func(_t: int) -> void: SoloHarness.instant(_main, false)
	_main.dice_roller_control.roll_finnished.connect(on_hs, CONNECT_ONE_SHOT)
	var seen_hs: Array = []
	var t_hs := _feed_clicks(hs_p2, [1], seen_hs, true)
	await DangerousHarness.run_dangerous(_main, hs_p2, 4)
	t_hs.queue_free()
	SoloHarness.instant(_main, true)
	assert_int(seen_hs.size()).override_failure_message("hotseat P2 human was not prompted for wound_alloc:dangerous").is_equal(1)
	assert_array(_snap(hs_p2)["wounds"]).is_equal([1, 2])
	assert_int(DangerousHarness.core_live_handles(_main)).is_equal(0)
	await E2EBoot.settle(get_tree())


func test_online_host_authority_remote_wound_alloc_and_peer_drop_fallback(timeout := 120000) -> void:
	if OS.get_environment("NML_RECORD_DANGEROUS_GOLDEN") == "1":
		return
	assert_bool(DangerousHarness.has_core_method("run_dangerous")).override_failure_message(
		"CoreActivation.run_dangerous missing (red-first)").is_true()
	# Case A: Host resolves dangerous terrain on guest's (slot 2) mixed-Tough unit; guest rolls [1,4,5,6], then picks slot:1.
	_reset_board([], _epoch0)
	_online_host({GUEST_PEER: 2})
	var guest_u := _make_mixed_tough_unit(2, "RemoteWalkers", 0.0)
	var done_a := [false]
	(func() -> void:
		await DangerousHarness.run_dangerous(_main, guest_u, 4)
		done_a[0] = true).call()
	await _until(func() -> bool: return _requests().size() >= 1 or done_a[0])
	assert_int(_requests().size()).override_failure_message("host must ask guest peer for dangerous roll").is_greater_equal(1)
	if not _requests().is_empty():
		var roll_req := int((_requests()[0]["p"] as Dictionary)["req"])
		SoloHarness.owner_roll_result(_main, roll_req, [1, 4, 5, 6])
	await _until(func() -> bool: return _requests().size() >= 2 or done_a[0])
	var choice_frames := _requests().filter(func(f: Dictionary) -> bool:
		var ask: Dictionary = (f["p"] as Dictionary).get("ask", {})
		return ask.has("choice") and str((ask["choice"] as Dictionary).get("id", "")) == "wound_alloc:dangerous:%s:0" % guest_u.unit_id)
	assert_int(choice_frames.size()).override_failure_message(
		"host did not ask remote peer for wound_alloc:dangerous: %s" % str(_requests())).is_equal(1)
	if not choice_frames.is_empty():
		assert_int(int(choice_frames[0]["to"])).is_equal(GUEST_PEER)
		SoloHarness.owner_roll_result(_main, int((choice_frames[0]["p"] as Dictionary)["req"]), ["slot:1"])
	await _until(func() -> bool: return done_a[0])
	assert_bool(done_a[0]).override_failure_message("remote wound_alloc dangerous call hung").is_true()
	assert_array(_snap(guest_u)["wounds"]).override_failure_message("guest's slot:1 choice must land on host").is_equal([1, 2])
	assert_int(DangerousHarness.core_live_handles(_main)).is_equal(0)

	# Case B: Peer drops mid-prompt -> host falls back to automatic order cleanly, 0 hang, 0 leaked handles.
	_reset_board([], _epoch0)
	_online_host({GUEST_PEER: 2})
	var drop_u := _make_mixed_tough_unit(2, "DropWalkers", 0.0)
	var done_b := [false]
	(func() -> void:
		await DangerousHarness.run_dangerous(_main, drop_u, 4)
		done_b[0] = true).call()
	await _until(func() -> bool: return _requests().size() >= 1 or done_b[0])
	if not _requests().is_empty():
		SoloHarness.owner_roll_result(_main, int((_requests()[0]["p"] as Dictionary)["req"]), [1, 4, 5, 6])
	await _until(func() -> bool: return _requests().size() >= 2 or done_b[0])
	assert_int(_requests().size()).override_failure_message("host must open remote wound_alloc before drop").is_equal(2)
	DangerousHarness.release_owner_waiters(_main, GUEST_PEER)
	await _until(func() -> bool: return done_b[0])
	assert_bool(done_b[0]).override_failure_message("peer drop mid-prompt hung dangerous resolution").is_true()
	assert_array(_snap(drop_u)["wounds"]).override_failure_message("peer drop must fall back to automatic slot 0").is_equal([0, 3])
	assert_bool(_log_lines().any(func(l: Variant) -> bool: return str(l).contains("no answer to the wound allocation"))) \
		.override_failure_message("peer drop fallback line missing: %s" % [_log_lines()]).is_true()
	assert_int(DangerousHarness.core_live_handles(_main)).is_equal(0)
	_end_session()
	await E2EBoot.settle(get_tree())


func test_hero_morale_choice_local_and_online_with_peer_drop(timeout := 120000) -> void:
	if OS.get_environment("NML_RECORD_DANGEROUS_GOLDEN") == "1":
		return
	assert_bool(DangerousHarness.has_core_method("run_wound_morale")).override_failure_message(
		"CoreActivation.run_wound_morale missing (red-first)").is_true()
	assert_bool(CoreActivation.choice_enabled("hero_morale")).override_failure_message(
		"hero_morale choice must be ON by default").is_true()

	# 1. Local human interactive: decline ("Use unit") -> uses host Q5+ (face 3 fails -> Shaken), remembered on 2nd test.
	_reset_board([2], _epoch0)
	var host_no := _make_unit(1, "SquadDecline", 4, 0.0, {"quality": 5}, RIFLE)
	var hero_no := _make_unit(1, "HeroDecline", 1, 0.6, {"quality": 3, "tough": 3, "rules": ["Hero"]}, {})
	_join_hero(host_no, hero_no)
	(host_no.models[1] as ModelInstance).is_alive = false
	(host_no.models[2] as ModelInstance).is_alive = false
	(host_no.models[3] as ModelInstance).is_alive = false
	SoloHarness.instant(_main, false)
	_seed_faces([3])
	var seen_no: Array = []
	var t_no := _schedule_hero_prompt(false, seen_no, true)
	await DangerousHarness.shooting_morale(_main, host_no, 5, 7, "Dangerous terrain")
	t_no.queue_free()
	SoloHarness.instant(_main, true)
	assert_int(seen_no.size()).override_failure_message("Hero morale prompt did not open on wound morale").is_equal(1)
	assert_bool(bool(host_no.unit_properties.get("hero_tests_morale", true))).is_false()
	assert_bool(host_no.is_shaken).override_failure_message("declined hero morale must use host Q5+ (3 fails)").is_true()
	assert_int(DangerousHarness.core_live_handles(_main)).is_equal(0)

	# 2. Local human interactive: accept ("Use Hero") -> uses hero Q3+ (face 3 passes!).
	_reset_board([2], _epoch0)
	var host_yes := _make_unit(1, "SquadAccept", 4, 0.0, {"quality": 5}, RIFLE)
	var hero_yes := _make_unit(1, "HeroAccept", 1, 0.6, {"quality": 3, "tough": 3, "rules": ["Hero"]}, {})
	_join_hero(host_yes, hero_yes)
	(host_yes.models[1] as ModelInstance).is_alive = false
	(host_yes.models[2] as ModelInstance).is_alive = false
	(host_yes.models[3] as ModelInstance).is_alive = false
	SoloHarness.instant(_main, false)
	_seed_faces([3])
	var seen_yes: Array = []
	var t_yes := _schedule_hero_prompt(true, seen_yes, true)
	await DangerousHarness.shooting_morale(_main, host_yes, 5, 7, "Dangerous terrain")
	t_yes.queue_free()
	SoloHarness.instant(_main, true)
	assert_int(seen_yes.size()).is_equal(1)
	assert_bool(bool(host_yes.unit_properties.get("hero_tests_morale", false))).is_true()
	assert_bool(host_yes.is_shaken).override_failure_message("accepted hero morale must use hero Q3+ (3 passes)").is_false()
	assert_int(DangerousHarness.core_live_handles(_main)).is_equal(0)

	# 3. Online host-authority remote peer hero_morale choice + peer-drop mid-prompt fallback.
	_reset_board([], _epoch0)
	_online_host({GUEST_PEER: 2})
	var rem_host := _make_unit(2, "RemoteSquad", 4, 0.0, {"quality": 5}, RIFLE)
	var rem_hero := _make_unit(2, "RemoteHero", 1, 0.6, {"quality": 3, "tough": 3, "rules": ["Hero"]}, {})
	_join_hero(rem_host, rem_hero)
	(rem_host.models[1] as ModelInstance).is_alive = false
	(rem_host.models[2] as ModelInstance).is_alive = false
	(rem_host.models[3] as ModelInstance).is_alive = false
	var done_rem := [false]
	(func() -> void:
		await DangerousHarness.shooting_morale(_main, rem_host, 5, 7, "Dangerous terrain")
		done_rem[0] = true).call()
	await _until(func() -> bool: return _requests().size() >= 1 or done_rem[0])
	var hm_frames := _requests().filter(func(f: Dictionary) -> bool:
		var ask: Dictionary = (f["p"] as Dictionary).get("ask", {})
		return ask.has("choice") and str((ask["choice"] as Dictionary).get("id", "")) == "hero_morale:%s" % rem_host.unit_id)
	assert_int(hm_frames.size()).override_failure_message("host must ask guest peer for hero_morale choice: %s" % str(_requests())).is_equal(1)
	if not hm_frames.is_empty():
		SoloHarness.owner_roll_result(_main, int((hm_frames[0]["p"] as Dictionary)["req"]), ["unit"])
	await _until(func() -> bool: return _requests().size() >= 2 or done_rem[0])
	if _requests().size() >= 2:
		SoloHarness.owner_roll_result(_main, int((_requests()[1]["p"] as Dictionary)["req"]), [3])
	await _until(func() -> bool: return done_rem[0])
	assert_bool(done_rem[0]).is_true()
	assert_bool(bool(rem_host.unit_properties.get("hero_tests_morale", true))).is_false()
	assert_bool(rem_host.is_shaken).override_failure_message("remote decline must use host Q5+ (3 fails)").is_true()
	assert_int(DangerousHarness.core_live_handles(_main)).is_equal(0)

	# 4. Online peer drop mid-hero_morale prompt -> defaults cleanly to Hero Q3+ (3 passes), 0 hang.
	_reset_board([], AiActRecorder.EPOCH_73_V36)
	_online_host({GUEST_PEER: 2})
	var drop_host := _make_unit(2, "DropHeroSquad", 4, 0.0, {"quality": 5}, RIFLE)
	var drop_hero := _make_unit(2, "DropHero", 1, 0.6, {"quality": 3, "tough": 3, "rules": ["Hero"]}, {})
	_join_hero(drop_host, drop_hero)
	(drop_host.models[1] as ModelInstance).is_alive = false
	(drop_host.models[2] as ModelInstance).is_alive = false
	(drop_host.models[3] as ModelInstance).is_alive = false
	_seed_faces([3])
	var done_drop := [false]
	(func() -> void:
		await DangerousHarness.shooting_morale(_main, drop_host, 5, 7, "Dangerous terrain")
		done_drop[0] = true).call()
	await _until(func() -> bool: return _requests().size() >= 1 or done_drop[0])
	DangerousHarness.release_owner_waiters(_main, GUEST_PEER)
	# Also release the subsequent remote morale roll so auto-roll fallback draws our seeded [3].
	await _until(func() -> bool: return _requests().size() >= 2 or done_drop[0])
	if not done_drop[0]:
		DangerousHarness.release_owner_waiters(_main, GUEST_PEER)
	await _until(func() -> bool: return done_drop[0])
	assert_bool(done_drop[0]).override_failure_message("peer drop mid-hero_morale hung").is_true()
	assert_bool(drop_host.is_shaken).override_failure_message("fallback use_hero=true must use Q3+ (3 passes)").is_false()
	assert_int(DangerousHarness.core_live_handles(_main)).is_equal(0)
	_end_session()
	await E2EBoot.settle(get_tree())


func test_core_dangerous_and_wound_morale_bindings_and_handle_hygiene(timeout := 120000) -> void:
	if OS.get_environment("NML_RECORD_DANGEROUS_GOLDEN") == "1":
		return
	_reset_board([2], AiActRecorder.EPOCH_73_V36)
	var u := _make_unit(2, "BindUnit", 3, 0.0, {}, RIFLE)
	var cap := DangerousHarness.core_capture(_main, u)
	var core: Object = cap["core"]
	var h := int(cap["h"])
	assert_object(core).is_not_null()
	assert_int(h).is_greater(0)
	assert_bool(core.has_method("step_dangerous")).override_failure_message("step_dangerous missing").is_true()
	assert_bool(core.has_method("step_wound_morale")).override_failure_message("step_wound_morale missing").is_true()
	if not core.has_method("step_dangerous") or not core.has_method("step_wound_morale"):
		core.release(h)
		return
	assert_str(str((core.call("step_dangerous", 999999, u.unit_id, {}, [], "") as Dictionary)["step"])).is_equal("refused")
	assert_str(str((core.call("step_dangerous", h, "missing", {}, [], "") as Dictionary)["step"])).is_equal("refused")
	assert_str(str((core.call("step_dangerous", h, u.unit_id, {"dice": 3, "human_owner": true}, [[1, 4, 5]], "bad_slot") as Dictionary)["step"])).is_equal("refused")
	assert_str(str((core.call("step_wound_morale", 999999, u.unit_id, {}, []) as Dictionary)["step"])).is_equal("refused")
	assert_str(str((core.call("step_wound_morale", h, "missing", {}, []) as Dictionary)["step"])).is_equal("refused")
	var r0: Dictionary = core.call("step_dangerous", h, u.unit_id, {"dice": 3, "wreck": true, "cite": "GF 3.6"}, [], "")
	assert_str(str(r0["step"])).is_equal("need_roll")
	assert_str(str(r0["kind"])).is_equal("dangerous")
	assert_int(int(r0["count"])).is_equal(3)
	assert_int(int(r0["target"])).is_equal(6)
	assert_int((r0["lines"] as Array).size()).is_equal(2)
	assert_array(r0.get("spend_roles", [])).is_empty()
	assert_str(str(r0.get("keep_spell", ""))).is_equal("")
	var r1: Dictionary = core.call("step_dangerous", h, u.unit_id, {"dice": 3, "wreck": true, "cite": "GF 3.6"}, [[1, 4, 5]], "")
	assert_str(str(r1["step"])).is_equal("done")
	assert_int(int(r1["wounds_landed"])).is_equal(1)
	var r2: Dictionary = core.call("step_dangerous", h, u.unit_id, {"dice": 3, "check_morale": true}, [[1, 1, 5]], "")
	assert_str(str(r2["step"])).is_equal("need_roll")
	assert_str(str(r2["kind"])).is_equal("morale")
	assert_array(r2.get("spend_roles", [])).is_equal(["morale"])
	assert_str(str(r2.get("keep_spell", ""))).is_equal("Great Banner")
	core.release(int(r1.get("handle", 0)))
	core.release(h)
	assert_int(int(core.live_handles())).is_equal(0)
	await E2EBoot.settle(get_tree())


## U61 witness at the real dangerous caller: the morale face's spend decision comes from the core; the
## dangerous face spends nothing, the empty owner roll still spends after the roll as today, a named
## cause keeps Great Banner, the prompt order is dangerous then morale, and the hold names empty_roll.
func test_morale_spend_decision_comes_from_the_core_at_the_roll_request(timeout := 120000) -> void:
	if OS.get_environment("NML_RECORD_DANGEROUS_GOLDEN") == "1":
		return
	_reset_board([], _epoch0)
	_online_host({GUEST_PEER: 2})
	CoreActivation._choice_on["wound_alloc"] = false
	var u := _make_unit(2, "BannerSquad", 4, 0.0, {}, RIFLE)
	MoraleHarness.set_spell_mods(_main, u, [
		{"spell": "Great Banner", "duration": "once", "scope": "", "morale_mod": 1},
		{"spell": "Hex", "duration": "once", "scope": "", "morale_mod": -1},
	])
	var names := func() -> Array:
		return SoloHarness.spell_mods_of(_main, u).map(func(r: Variant) -> String: return str((r as Dictionary).get("spell", "")))
	var done := [false]
	(func() -> void:
		await DangerousHarness.run_dangerous(_main, u, 4, {"check_morale": true})
		done[0] = true).call()
	await _until(func() -> bool: return _requests().size() >= 1 or done[0])
	assert_int(_requests().size()).override_failure_message("the dangerous face must ask for its roll: %s" % str(_requests())).is_equal(1)
	var first: Dictionary = _requests()[0]["p"]
	assert_str(str(first.get("kind", ""))).is_equal("dangerous")
	assert_int(int(first.get("count", 0))).is_equal(4)
	assert_int(int(first.get("target", 0))).is_equal(6)
	assert_array(names.call()).override_failure_message("the dangerous face must not spend a morale grant").is_equal(["Great Banner", "Hex"])
	SoloHarness.owner_roll_result(_main, int(first["req"]), [1, 1, 5, 6])
	await _until(func() -> bool: return _requests().size() >= 2 or done[0])
	assert_int(_requests().size()).override_failure_message("the morale face after the dangerous wounds must ask for its roll: %s" % str(_requests())).is_equal(2)
	var second: Dictionary = _requests()[1]["p"]
	assert_str(str(second.get("kind", ""))).is_equal("morale")
	assert_int(int(second.get("count", 0))).is_equal(1)
	assert_int(int(second.get("target", 0))).is_equal(5)
	assert_array(names.call()).override_failure_message("the morale face must not spend before its owner answers").is_equal(["Great Banner", "Hex"])
	var held_before := _held("held_dangerous", "empty_roll")
	SoloHarness.owner_roll_result(_main, int(second["req"]), [])
	await _until(func() -> bool: return done[0])
	assert_bool(done[0]).override_failure_message("the empty morale roll must still settle and hold").is_true()
	assert_array(names.call()).override_failure_message("an empty owner roll keeps the current consumption timing and Great Banner").is_equal(["Great Banner"])
	var lines := _log_lines()
	assert_int(lines.filter(func(l: Variant) -> bool: return str(l).contains("\"Hex\" on BannerSquad is consumed (applies once)")).size()) \
		.override_failure_message("the spent Hex line is missing: %s" % [lines]).is_equal(1)
	assert_bool(lines.any(func(l: Variant) -> bool: return str(l).contains("\"Great Banner\" on BannerSquad is consumed"))).is_false()
	assert_int(_held("held_dangerous", "empty_roll") - held_before).is_equal(1)
	assert_int(DangerousHarness.core_live_handles(_main)).is_equal(0)
	_end_session()
	await E2EBoot.settle(get_tree())


## One standalone test on a human unit: the tray rolls `faces`; the owner's prompt, if one opens, gets `clicks`
## ([unit, model index] each). Returns the clicks the prompt took. `batch` keeps the instant mode on (nothing can be clicked).
func _run_human_dangerous(unit: GameUnit, faces: Array, clicks: Array, batch := false) -> int:
	_seed_faces(faces)
	if not batch:
		var off := func(_t: int) -> void: SoloHarness.instant(_main, false)
		_main.dice_roller_control.roll_finnished.connect(off, CONNECT_ONE_SHOT)
	var queue := clicks.duplicate()
	var taken := [0]
	var timer := Timer.new()
	timer.wait_time = 0.04
	_main.add_child(timer)
	timer.timeout.connect(func() -> void:
		if DangerousHarness.model_pick_empty(_main) or queue.is_empty():
			return
		if SoloHarness.wound_pick(_main, queue.front()[0], int(queue.front()[1])):
			queue.pop_front()
			taken[0] += 1
			if queue.is_empty():
				SoloHarness.instant(_main, true))
	timer.start()
	var done := [false]
	(func() -> void:
		await DangerousHarness.run_dangerous(_main, unit, faces.size())
		done[0] = true).call()
	await _until(func() -> bool: return done[0])
	timer.queue_free()
	SoloHarness.instant(_main, true)
	assert_bool(done[0]).override_failure_message("the Dangerous test of %s never ended" % unit.get_name()).is_true()
	assert_int(DangerousHarness.core_live_handles(_main)).is_equal(0)
	return int(taken[0])


func _alive_flags(u: GameUnit) -> Array:
	return u.models.map(func(m: ModelInstance) -> bool: return m.is_alive)


## Round 2 F1: the choice is decided over host + living joined heroes, by the core. A uniform one-wound host with a
## Tough hero and a one-model host with a hero are asked (the Hero rule holds: host models first, then the hero can be
## picked); a unit with no choice is never asked.
func test_wound_alloc_dangerous_covers_the_joined_hero(timeout := 120000) -> void:
	if OS.get_environment("NML_RECORD_DANGEROUS_GOLDEN") == "1":
		return
	var hero_spec := {"quality": 3, "tough": 3, "rules": ["Hero"]}
	# Uniform one-wound host + Tough hero, one wound: asked, and the clicked host model (not the automatic one) falls.
	_reset_board([2], _epoch0)
	var host := _make_unit(1, "Squad", 3, 0.0, {}, RIFLE)
	var hero := _make_unit(1, "Captain", 1, 0.6, hero_spec, {})
	_join_hero(host, hero)
	assert_int(await _run_human_dangerous(host, [1, 4, 5, 6], [[host, 1]])).override_failure_message(
		"uniform host + Tough hero: the owner was not asked where the wound goes").is_equal(1)
	assert_array(_alive_flags(host)).override_failure_message("the clicked model must fall").is_equal([true, false, true])
	assert_array(_snap(host, hero)["hero_wounds"]).is_equal([3])
	# One-model host + hero, two wounds: asked; the host first, then the pick on the hero lands on the hero.
	_reset_board([2], _epoch0)
	var lone := _make_unit(1, "Lone", 1, 0.0, {}, RIFLE)
	var lone_hero := _make_unit(1, "Champion", 1, 0.6, hero_spec, {})
	_join_hero(lone, lone_hero)
	assert_int(await _run_human_dangerous(lone, [1, 1, 5, 6], [[lone, 0], [lone_hero, 0]])).override_failure_message(
		"one-model host + hero: the owner was not asked where the wounds go").is_equal(2)
	assert_int(lone.get_alive_count()).is_equal(0)
	assert_array(_snap(lone, lone_hero)["hero_wounds"]).override_failure_message("the hero takes the second wound").is_equal([2])
	assert_bool(_log_lines().any(func(l: Variant) -> bool: return str(l).contains("the owner allocates 2 wounds"))) \
		.override_failure_message("the allocation line is missing: %s" % [_log_lines()]).is_true()
	# Batch (no prompt can open): the same unit resolves on the automatic order and does not stall.
	_reset_board([2], _epoch0)
	var b_host := _make_unit(1, "BatchSquad", 3, 0.0, {}, RIFLE)
	var b_hero := _make_unit(1, "BatchCaptain", 1, 0.6, hero_spec, {})
	_join_hero(b_host, b_hero)
	assert_int(await _run_human_dangerous(b_host, [1, 4, 5, 6], [[b_host, 1]], true)).is_equal(0)
	assert_int(b_host.get_alive_count()).override_failure_message("batch: one wound lands on the automatic order").is_equal(2)
	# The reverse: no choice exists (uniform one-wound unit, a lone model) = nothing is asked, with the prompt possible.
	for models in [3, 1]:
		_reset_board([2], _epoch0)
		var plain := _make_unit(1, "Plain%d" % models, models, 0.0, {}, RIFLE)
		assert_int(await _run_human_dangerous(plain, [1, 4, 5, 6], [[plain, 0]])).override_failure_message(
			"a %d-model uniform unit has no choice and must not be asked" % models).is_equal(0)
		assert_int(plain.get_alive_count()).is_equal(models - 1)
		assert_bool(_log_lines().any(func(l: Variant) -> bool: return str(l).contains("wound allocation"))) \
			.override_failure_message("an unasked unit must not log an allocation: %s" % [_log_lines()]).is_false()
	await E2EBoot.settle(get_tree())


func _held(door: String, reason: String) -> int:
	return int((CoreActivation.legacy.get(door, {}) as Dictionary).get(reason, 0))


func _by_hand(unit: GameUnit, what := "Dangerous test") -> Array:
	var stem := "%s: resolve this %s by hand (" % [unit.get_name(), what]
	return _log_lines().filter(func(l: Variant) -> bool: return str(l).contains(stem))


## The exit under test left ONE by-hand line with `text`, one hold under `reason`, no roll and no wound.
func _assert_held(unit: GameUnit, reason: String, text: String, held_before: int, what := "Dangerous test") -> void:
	var lines := _by_hand(unit, what)
	assert_int(lines.size()).override_failure_message(
		"%s: want ONE by-hand line, log: %s" % [reason, _log_lines()]).is_equal(1)
	if not lines.is_empty():
		assert_str(str(lines[0])).contains("(%s" % text)
	var door := "held_dangerous" if what == "Dangerous test" else "held_wound_morale"
	assert_int(_held(door, reason) - held_before).override_failure_message(
		"%s: the hold was not counted: %s" % [reason, CoreActivation.legacy]).is_equal(1)
	assert_int(unit.get_alive_count()).override_failure_message("%s: a held test may not wound" % reason).is_equal(4)
	assert_bool(unit.is_shaken).is_false()
	assert_int(DangerousHarness.core_live_handles(_main)).is_equal(0)


## Round 2 F2: every exit of the door that skips the test says so once and is counted; none is silent, none rolls on
## the table. One case per reason: no dice tray, no board from the core, a roll the core refuses, an empty roll.
func test_dangerous_door_exits_are_held_by_hand(timeout := 120000) -> void:
	if OS.get_environment("NML_RECORD_DANGEROUS_GOLDEN") == "1":
		return
	# 1. No dice tray.
	_reset_board([2], _epoch0)
	var u1 := _make_unit(2, "NoTray", 4, 0.0, {}, RIFLE)
	var before := _held("held_dangerous", "no_tray")
	var tray: Node = _main.dice_roller_control
	_main.dice_roller_control = null
	await DangerousHarness.run_dangerous(_main, u1, 4)
	_main.dice_roller_control = tray
	_assert_held(u1, "no_tray", "no dice tray", before)

	# 2. The core gives no board (the capture fails).
	_reset_board([2], _epoch0)
	var u2 := _make_unit(2, "NoBoard", 4, 0.0, {}, RIFLE)
	before = _held("held_dangerous", "no_board")
	var army: Node = _main.solo_controller.army_manager
	_main.solo_controller.army_manager = null
	await DangerousHarness.run_dangerous(_main, u2, 4)
	_main.solo_controller.army_manager = army
	_assert_held(u2, "no_board", "the rules core gave no board", before)

	# 2b. The same exit of the deferred morale test names the morale test.
	_reset_board([2], _epoch0)
	var u2b := _make_unit(2, "NoBoardMorale", 4, 0.0, {}, RIFLE)
	before = _held("held_wound_morale", "no_board")
	_main.solo_controller.army_manager = null
	await DangerousHarness.shooting_morale(_main, u2b, 8, 8, "Dangerous terrain")
	_main.solo_controller.army_manager = army
	_assert_held(u2b, "no_board", "the rules core gave no board", before, "morale test")

	# 3 + 4. Online: the owner's reply is short (the core refuses the roll) or empty.
	for reply in [[1, 4], []]:
		var reason := "refused" if not reply.is_empty() else "empty_roll"
		_reset_board([], _epoch0)
		_online_host({GUEST_PEER: 2})
		var u := _make_unit(2, "Remote%d" % reply.size(), 4, 0.0, {}, RIFLE)
		before = _held("held_dangerous", reason)
		var done := [false]
		(func() -> void:
			await DangerousHarness.run_dangerous(_main, u, 4)
			done[0] = true).call()
		await _until(func() -> bool: return _requests().size() >= 1 or done[0])
		assert_int(_requests().size()).is_equal(1)
		if not _requests().is_empty():
			SoloHarness.owner_roll_result(_main, int((_requests()[0]["p"] as Dictionary)["req"]), reply)
		await _until(func() -> bool: return done[0])
		assert_bool(done[0]).override_failure_message("%s: the door hung" % reason).is_true()
		_assert_held(u, reason, "the rules core refused" if reason == "refused" else "the roll came back empty", before)
	_end_session()
	await E2EBoot.settle(get_tree())


const REGEN_GRANT := {"spell": "Regeneration Buff", "grants_rule": "Regeneration", "beneficiary": "",
	"duration": "once", "scope": "", "used": false}


## U62 — the core's standalone Dangerous answer reports the Regeneration grant receipt at every
## epoch (the old caller gate was `w > 0`), and the caller acts on it on the pre-156 protocol
## (73..155: grant marked `used` in place on a landed wound, never on zero or below 73; from
## EPOCH_156_DANGEROUS_REGENERATION the grant rolls Regeneration and is spent via `regen_spent`,
## covered directly below).
func test_dangerous_core_reports_regen_grant_receipt() -> void:
	const PRE_156 := 155
	# zero wounds: receipt false, grant untouched.
	_reset_board([2], PRE_156)
	var zero := _make_unit(2, "RegenZero", 4, 0.0, {}, RIFLE)
	SoloHarness.set_spell_mods(_main, zero, [REGEN_GRANT.duplicate(true)])
	_seed_faces([2, 3, 4, 6])
	var rz := await DangerousHarness.run_dangerous(_main, zero, 4)
	assert_bool(rz.has("spent_regen_grant")).override_failure_message(
		"the Dangerous answer must carry the Regeneration grant receipt: %s" % [rz]).is_true()
	assert_bool(bool(rz.get("spent_regen_grant", true))).is_false()
	assert_bool(bool(SoloHarness.spell_mods_of(_main, zero)[0].get("used", true))).is_false()
	assert_int(zero.get_alive_count()).is_equal(4)

	# one landed wound: receipt true, grant marked used, one casualty.
	_reset_board([2], PRE_156)
	var one := _make_unit(2, "RegenOne", 4, 0.0, {}, RIFLE)
	SoloHarness.set_spell_mods(_main, one, [REGEN_GRANT.duplicate(true)])
	_seed_faces([1, 4, 5, 6])
	var r1 := await DangerousHarness.run_dangerous(_main, one, 4)
	assert_bool(r1.has("spent_regen_grant")).is_true()
	assert_bool(bool(r1.get("spent_regen_grant", false))).is_true()
	assert_bool(bool(SoloHarness.spell_mods_of(_main, one)[0].get("used", false))).is_true()
	assert_int(one.get_alive_count()).is_equal(3)

	# lethal: the last model dies, receipt true, grant marked used.
	_reset_board([2], PRE_156)
	var dead := _make_unit(2, "RegenLast", 1, 0.0, {}, RIFLE)
	SoloHarness.set_spell_mods(_main, dead, [REGEN_GRANT.duplicate(true)])
	_seed_faces([1])
	var rd := await DangerousHarness.run_dangerous(_main, dead, 1)
	assert_bool(rd.has("spent_regen_grant")).is_true()
	assert_bool(bool(rd.get("spent_regen_grant", false))).is_true()
	assert_bool(bool(SoloHarness.spell_mods_of(_main, dead)[0].get("used", false))).is_true()
	assert_int(dead.get_alive_count()).is_equal(0)

	# below 73: the receipt still reports a landed wound, while the grant helper leaves the
	# record untouched below epoch 73 as live behaves today.
	_reset_board([2], AiActRecorder.EPOCH_73_V36 - 1)
	var old := _make_unit(2, "RegenOld", 4, 0.0, {}, RIFLE)
	SoloHarness.set_spell_mods(_main, old, [REGEN_GRANT.duplicate(true)])
	_seed_faces([1, 4, 5, 6])
	var ro := await DangerousHarness.run_dangerous(_main, old, 4)
	assert_bool(ro.has("spent_regen_grant")).is_true()
	assert_bool(bool(ro.get("spent_regen_grant", false))).is_true()
	assert_bool(bool(SoloHarness.spell_mods_of(_main, old)[0].get("used", true))).is_false()
	assert_int(old.get_alive_count()).is_equal(3)


func test_dangerous_regeneration_is_live_at_the_live_epoch(timeout := 120000) -> void:
	var live := AiActRecorder.rules_epoch
	_reset_board([2], live)
	var u := _make_unit(2, "Survivors", 3, 0.0, {"rules": ["Regeneration"]})
	_seed_faces([1, 1, 1, 4, 5, 6])
	await CoreActivation.run_dangerous(_main, u, 3, {"check_morale": true})
	assert_int(u.get_alive_count()).override_failure_message("live epoch (%d) must roll Dangerous Regeneration" % live).is_equal(2)
	assert_int(_ignored_terrain_lines()).is_equal(2)


func _regenerating_rex(epoch: int) -> GameUnit:
	_reset_board([2], epoch)
	var rex := _make_unit(2, "Rex", 1, -3.0, {
		"faction_folder": "alien_hives", "rules": ["Regenerative Strength", "Regeneration"],
		"ledger": {"growth_regenerative_strength": 2},
	})
	_seed_faces([1, 6])  # Failed defense or terrain test, then a successful Regeneration roll.
	return rex


func test_regenerative_strength_standalone_hit() -> void:
	for epoch in [198, 199]:
		var rex := _regenerating_rex(epoch)
		var hit := {"name": "Breath", "hits_dice": "", "hits": 1, "ap": 6}
		assert_int(await CoreActivation.run_effect_hits(_main, rex, hit)).is_zero()
		var lines := "\n".join(_log_lines())
		assert_int(lines.count("Regenerative Strength: Rex banks 1")).override_failure_message(lines).is_equal(1 if epoch == 199 else 0)
		assert_int(rex.unit_properties.growth_regenerative_strength).is_equal(3 if epoch == 199 else 2)


func test_regenerative_strength_terrain_walk() -> void:
	for epoch in [198, 199]:
		var rex := _regenerating_rex(epoch)
		_painted = DangerousHarness.paint_dangerous_cells(_main, [Vector3.ZERO])
		var walked := {"t": "placed", "positions": [Vector3(3, 0, 0) * INCH],
			"trails": [[Vector2(-3, 0) * INCH, Vector2.ZERO, Vector2(3, 0) * INCH]]}
		var r := await CoreActivation.run_dangerous(_main, rex, 0, {"from_terrain": true, "walked": walked})
		assert_str(r.get("step", "")).is_equal("done")
		assert_int(_ignored_terrain_lines()).override_failure_message("\n".join(_log_lines())).is_equal(1)
		var delta: Array = r.get("delta", [])
		assert_int(delta.size()).is_equal(1 if epoch == 199 else 0)
		if not delta.is_empty():
			assert_dict(delta[0].growth_by_rule).is_equal({"Regenerative Strength": 3})
		assert_int(rex.unit_properties.growth_regenerative_strength).is_equal(3 if epoch == 199 else 2)


func test_dangerous_regeneration_mixed(timeout := 120000) -> void:
	_reset_board([2], 156)
	var u := _make_unit(2, "Survivors", 3, 0.0, {"rules": ["Regeneration"]})
	_seed_faces([1, 1, 1, 4, 5, 6])
	await CoreActivation.run_dangerous(_main, u, 3, {"check_morale": true})
	assert_int(u.get_alive_count()).is_equal(2)
	assert_int(_ignored_terrain_lines()).is_equal(2)


func test_dangerous_regeneration_replay(timeout := 120000) -> void:
	_reset_board([2], 155)
	var u := _make_unit(2, "Survivors", 2, 0.0, {"rules": ["Regeneration"]})
	var grant := {"grants_rule": "Regeneration", "duration": "once", "spell": "Blessing"}
	MoraleHarness.set_spell_mods(_main, u, [grant])
	_seed_faces([1, 4, 6])
	var r := await CoreActivation.run_dangerous(_main, u, 2, {"check_morale": true})
	# Frozen on main before the terrain regeneration change.
	var expected := [
		"1|Survivors takes one Dangerous terrain test for the whole unit (2 dice)",
		"1|AI (Survivors): 4 1 → 1 wound (each 1)",
		"1|Survivors takes 1 wound (1/2)",
		"1|Survivors loses a model (1/2)",
		"1|Survivors takes 1 wound from dangerous terrain",
		"1|AI (Survivors): 6 → passed (4+)",
		"1|Survivors passes morale",
	]
	assert_array(_log_lines()).is_equal(expected)
	assert_bool(grant.get("used", false)).is_true()
	assert_str(r["outcome"]).is_equal("passed")
	assert_int(u.get_alive_count()).is_equal(1)


func test_dangerous_regeneration_spends_only_on_caused_wounds(timeout := 120000) -> void:
	_reset_board([2], 156)
	var u := _make_unit(2, "Protected", 2)
	var regen := {"grants_rule": "Regeneration", "duration": "once", "spell": "Blessing"}
	var other := {"grants_rule": "Evasive", "duration": "once", "spell": "Dodge"}
	MoraleHarness.set_spell_mods(_main, u, [regen, other])
	_seed_faces([2, 6, 1, 4, 5])
	await CoreActivation.run_dangerous(_main, u, 2)
	assert_array(SoloHarness.spell_mods_of(_main, u)).is_equal([regen, other])
	var r := await CoreActivation.run_dangerous(_main, u, 2, {"check_morale": true})
	assert_array(SoloHarness.spell_mods_of(_main, u)).is_equal([other])
	assert_int(u.get_alive_count()).is_equal(2)
	assert_bool(r["morale_checked"]).is_false()
	assert_int(_ignored_terrain_lines()).is_equal(1)


func test_dangerous_regeneration_joined_host_spends_one_of_two_equal_grants(timeout := 120000) -> void:
	_reset_board([2], 156)
	var host := _make_unit(2, "Protected", 2)
	var hero := _make_unit(2, "Captain", 1, 0.6, {"rules": ["Hero"]})
	_join_hero(host, hero)
	var grant := {"grants_rule": "Regeneration", "duration": "once", "spell": "Blessing"}
	MoraleHarness.set_spell_mods(_main, host, [grant, grant.duplicate()])
	_seed_faces([1, 6, 6, 5])
	await CoreActivation.run_dangerous(_main, host, 3)
	assert_int(_ignored_terrain_lines()).is_equal(1)
	assert_array(SoloHarness.spell_mods_of(_main, host)).is_equal([grant])


func _ignored_terrain_lines() -> int:
	return _log_lines().filter(func(line: String) -> bool: return line.contains("ignores 1 wound from dangerous terrain")).size()

func test_a_standalone_dangerous_caster_group_loss_is_forwarded_once(timeout := 120000) -> void:
	_reset_board([], 246)
	_online_host({GUEST_PEER: 2})
	var u := _make_unit(2, "Cultists", 1, 0.0, {"rules": ["Caster Group"]}, RIFLE)
	u.casts_current = 2
	var done := [false]
	(func() -> void:
		await DangerousHarness.run_dangerous(_main, u, 1)
		done[0] = true).call()
	await _until(func() -> bool: return _requests().size() >= 1 or done[0])
	if not _requests().is_empty():
		var roll_req := int((_requests()[0]["p"] as Dictionary)["req"])
		SoloHarness.owner_roll_result(_main, roll_req, [1])
	await _until(func() -> bool: return done[0])
	assert_bool(done[0]).override_failure_message("dangerous loss hung").is_true()
	var local := _log_lines().filter(func(l: Variant) -> bool: return str(l).contains("Caster Group"))
	var sent_logs := _net.sent.filter(func(f: Dictionary) -> bool:
		return str(f.get("t", "")) == "log" and str((f["p"] as Dictionary).get("text", "")).contains("Caster Group"))
	assert_int(local.size()).override_failure_message("local Caster Group loss lines: %s" % str(local)).is_equal(1)
	assert_int(sent_logs.size()).override_failure_message("forwarded Caster Group loss lines: %s" % str(_net.sent)).is_equal(1)
	_end_session()
	await E2EBoot.settle(get_tree())
