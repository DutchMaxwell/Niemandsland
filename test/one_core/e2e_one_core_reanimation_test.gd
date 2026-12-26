extends GdUnitTestSuite
## One-core activation start (Reanimation) witness and door suite.
## Compares `CoreActivation.run_start` against the frozen 17-case table golden recorded on origin/main
## (`test/fixtures/one_core/golden_reanimation_table.json`) under D-PAR1, and pins interactive click
## allocation (solo + hotseat + online sync, batch/both-AI gates), Activate lifecycle (refused check_begin,
## Cancel lock, Cancel snapshot clear, re-Activate after damage, Surprise + Reanimation human volley,
## Auto shoot paid-merge), and online restored-position / AoF:R regiment tray sync.
##
## The golden is frozen: the table path that recorded it is deleted (one-core-reanimation 3.1).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const GOLDEN_PATH := "res://test/fixtures/one_core/golden_reanimation_table.json"
const INCH := 0.0254
const GF_SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.3,
	"game_system": "gf", "faction_folder": "robot_legions", "rules": ["Reanimation"]}
const AOF_SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.3,
	"game_system": "aof", "faction_folder": "vampiric_undead", "rules": ["Reanimation"]}
const AOFR_SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.3,
	"game_system": "aofr", "faction_folder": "vampiric_undead", "rules": ["Reanimation"]}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 5, "rules": []}


class FakeOnlineNet extends "res://scripts/network_manager.gd":
	var active: bool = true
	var sent: Array = []
	func is_multiplayer_active() -> bool:
		return active
	func get_my_player_slot() -> int:
		return 1
	func _validate_rpc_ready(_context: String = "") -> bool:
		return true
	func slot_has_human_peer(slot: int) -> bool:
		return slot == 2
	func send_command(_type: String, _payload: Variant = {}, _target_peer: int = 0) -> bool:
		return true
	func broadcast_model_wounds(model: ModelInstance) -> void:
		sent.append({"kind": "wounds", "index": model.model_index, "alive": model.is_alive, "wounds": model.wounds_current})
	func broadcast_move(object_id: int, pos: Vector3) -> void:
		sent.append({"kind": "move", "id": object_id, "pos": [snappedf(pos.x, 0.0001), snappedf(pos.y, 0.0001), snappedf(pos.z, 0.0001)]})
	func broadcast_log_event(_c: int, _t: String, _ai: bool = false, _d: String = "") -> void:
		pass


var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Variant
var _trays: Array = []


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 2
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	var asc: Variant = _main.get("_autosave_controller")
	if asc != null:
		asc.call("set_lesson_paused", true)
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	CoreActivation._choice_on = {}
	_trays = []


func after_test() -> void:
	for tr in _trays:
		if is_instance_valid(tr):
			(tr as Node).free()
	_trays = []
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	CoreActivation._choice_on = {}
	if _main != null:
		CoreActivation.reset_all(_main)
		_main.network_manager = _real_net
		_main.solo_ai_slots = {}
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _clear_board() -> void:
	for tr in _trays:
		if is_instance_valid(tr):
			(tr as Node).free()
	_trays = []
	for u in _main.opr_army_manager.game_units.values():
		for m in (u as GameUnit).models:
			if (m as ModelInstance).node != null and is_instance_valid((m as ModelInstance).node):
				(m as ModelInstance).node.free()
	_main.opr_army_manager.game_units.clear()
	_main.battle_log.clear()
	CoreActivation.reset_all(_main)
	if _main.solo_controller != null:
		_main.solo_controller.terrain_type_at = func(_p: Vector3) -> int: return int(TerrainRules.TerrainType.NONE)
		_main.solo_controller.surface_y_provider = Callable()
		_main.solo_controller._core_header_done = false
		_main.solo_controller._peeked_unit = null


func _seed_faces(want: Array) -> void:
	if want.is_empty():
		_main.seed_tray_rng(1)
		return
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
	fail("no seed for faces %s" % str(want))


func _make_reanim_unit(spec: Dictionary) -> Dictionary:
	var sys := str(spec.get("system", "gf"))
	var base: Dictionary = AOFR_SIDE if sys == "aofr" else (AOF_SIDE if sys == "aof" else GF_SIDE)
	var count := int(spec.get("models", 4))
	var tough := int(spec.get("tough", 1))
	var rules: Array = spec.get("rules", base["rules"])
	var weapon: Dictionary = RIFLE.merged({"count": count}, true)
	var u: GameUnit = ParityTable._make_unit(_main, base.merged({
		"player": int(spec.get("player", 2)),
		"name": str(spec.get("unit_name", "Bots")),
		"models": count,
		"tough": tough,
		"x_in": float(spec.get("x_in", 0.0)),
		"rules": rules,
	}, true), weapon)
	var wm_ov: Array = spec.get("wounds_max_override", [])
	var weap_ov: Array = spec.get("weapons_per_model", [])
	for i in range(count):
		var m := u.models[i] as ModelInstance
		var mw := int(wm_ov[i]) if i < wm_ov.size() else tough
		m.model_index = i
		m.wounds_max = mw
		m.wounds_current = mw
		m.is_alive = true
		if i < weap_ov.size():
			m.properties["weapons"] = [{"name": str(weap_ov[i]), "range": 24, "attacks": 1, "specialRules": []}]
	var tray: RegimentTray = null
	var dead_n := int(spec.get("dead", 0))
	var dead_indices: Array = spec.get("dead_indices", [])
	if bool(spec.get("regiment", false)):
		# Form the tray while every model is alive so all members enter the tray, then drop casualties like manual rank removal.
		tray = RegimentTray.new()
		_main.add_child(tray)
		_trays.append(tray)
		var members: Dictionary = RegimentTray.collect_members(u)
		tray.form(members["nodes"], members["footprints"], 5)
		for i in range(count - dead_n, count):
			var dm := u.models[i] as ModelInstance
			dm.wounds_current = 0
			dm.is_alive = false
			OPRArmyManager.set_model_alive_state(dm.node, false)
		tray.reform_from_unit(u)
		for i in range(count - dead_n, count):
			var dm := u.models[i] as ModelInstance
			if dm.node != null:
				dm.node.global_position = (u.models[0] as ModelInstance).node.global_position
	else:
		if spec.has("wounds_override"):
			var ov: Array = spec["wounds_override"]
			for i in range(mini(ov.size(), count)):
				var m := u.models[i] as ModelInstance
				m.wounds_current = int(ov[i])
				m.is_alive = m.wounds_current > 0
		if not dead_indices.is_empty():
			for raw_di in dead_indices:
				var dm := u.models[int(raw_di)] as ModelInstance
				dm.wounds_current = 0
				dm.is_alive = false
		else:
			for i in range(count - dead_n, count):
				var m := u.models[i] as ModelInstance
				m.wounds_current = 0
				m.is_alive = false
	u.is_shaken = bool(spec.get("shaken", false))
	if spec.has("reanimated_round"):
		u.unit_properties["reanimated_round"] = int(spec["reanimated_round"])
	var hero: GameUnit = null
	if spec.has("hero_rules"):
		var ht := int(spec.get("hero_tough", 3))
		hero = ParityTable._make_unit(_main, base.merged({
			"player": int(spec.get("player", 2)),
			"name": "Hero",
			"models": 1,
			"tough": ht,
			"x_in": float(spec.get("x_in", 0.0)) - 1.5,
			"rules": spec["hero_rules"],
		}, true), RIFLE.merged({"count": 1}, true))
		var hm := hero.models[0] as ModelInstance
		hm.model_index = 0
		hm.wounds_max = ht
		hm.wounds_current = int(spec.get("hero_wounds", ht))
		hm.is_alive = hm.wounds_current > 0
		u.unit_properties["attached_heroes"] = [hero]
		if (spec["hero_rules"] as Array).has("Reanimation Aura"):
			var sr: Array = (hero.source_data as OPRApiClient.OPRUnit).special_rules
			if not sr.has("Reanimation Aura"):
				sr.append("Reanimation Aura")
			OPRArmyManager.expand_auras_of([u.source_data, hero.source_data], {u.source_data: u, hero.source_data: hero})
	if str(spec.get("terrain", "")) == "container_plus_x":
		# Impassable container block on +X side of anchor 0 (wide enough for 3" terrain grid); other directions stay open.
		_main.solo_controller.terrain_type_at = func(p: Vector3) -> int:
			return int(TerrainRules.TerrainType.CONTAINER) if p.x > 0.025 and p.x < 0.25 and absf(p.z) < 0.16 else int(TerrainRules.TerrainType.NONE)
	elif str(spec.get("terrain", "")) == "container_ring":
		# Every 3" grid cell and every ring candidate around anchor (0, 0) is container; anchor origin stays NONE.
		_main.solo_controller.terrain_type_at = func(p: Vector3) -> int:
			return int(TerrainRules.TerrainType.CONTAINER) if absf(p.x) > 0.02 or absf(p.z) > 0.02 else int(TerrainRules.TerrainType.NONE)
	return {"unit": u, "hero": hero, "tray": tray}


func _golden_specs() -> Array[Dictionary]:
	return [
		{"name": "plain_unit_partial", "models": 5, "dead": 3, "faces": [6, 5, 2]},
		{"name": "plain_unit_full_restore", "models": 4, "dead": 2, "faces": [6, 5]},
		{"name": "aura_bearer_alive", "models": 5, "dead": 2, "rules": [],
			"hero_rules": ["Hero", "Reanimation Aura"], "hero_tough": 3, "hero_wounds": 3, "faces": [5, 2]},
		{"name": "aura_bearer_fallen", "models": 5, "dead": 2, "rules": [], "reanimated_round": 1,
			"hero_rules": ["Hero", "Reanimation Aura"], "hero_tough": 3, "hero_wounds": 0, "faces": [6, 6]},
		{"name": "joined_hero_lacks_rule", "models": 4, "dead": 2,
			"hero_rules": ["Hero"], "hero_tough": 3, "hero_wounds": 3, "faces": [6, 6]},
		{"name": "joined_hero_with_rule_wounded", "models": 4, "dead": 1,
			"hero_rules": ["Hero", "Reanimation"], "hero_tough": 3, "hero_wounds": 1, "faces": [6, 5, 2]},
		{"name": "tough3_casualties_partial", "models": 3, "tough": 3, "dead": 1,
			"wounds_override": [2, 3, 0], "faces": [6, 5, 5, 1]},
		{"name": "shaken_with_damage", "models": 4, "dead": 2, "shaken": true, "faces": [6, 6]},
		{"name": "shaken_at_full_strength", "models": 4, "dead": 0, "shaken": true, "faces": [6]},
		{"name": "shaken_with_joined_hero_lacking_rule", "models": 4, "dead": 2, "shaken": true,
			"hero_rules": ["Hero"], "hero_tough": 3, "hero_wounds": 3, "faces": [6, 6]},
		{"name": "wall_beside_anchors", "models": 2, "dead": 1, "terrain": "container_plus_x", "faces": [6]},
		{"name": "crowded_board_expiring_success", "models": 2, "dead": 1, "terrain": "container_ring", "faces": [6]},
		{"name": "aof_unit", "system": "aof", "models": 4, "dead": 2, "faces": [6, 5]},
		{"name": "aof_regiment_block", "system": "aofr", "models": 10, "dead": 2, "regiment": true, "faces": [6, 5]},
		{"name": "full_strength_not_shaken", "models": 4, "dead": 0, "faces": [6]},
		{"name": "distinct_weapon_lowest_index", "models": 4, "dead_indices": [2, 3],
			"weapons_per_model": ["Rifle", "Rifle", "Gauss Blaster", "Flayer"], "faces": [6, 2]},
		{"name": "mixed_wounds_auto_cheapest_first", "models": 4, "wounds_max_override": [3, 1, 3, 1],
			"dead_indices": [0, 1], "weapons_per_model": ["Sergeant Blade", "Plasma", "Sergeant", "Rifle"], "faces": [6, 2, 2, 2]},
	]


func _model_weapon_name(m: ModelInstance) -> String:
	var ws: Array = m.properties.get("weapons", [])
	return str((ws[0] as Dictionary).get("name", "")) if not ws.is_empty() else ""


func _snapshot_case(u: GameUnit, hero: GameUnit, tray: RegimentTray, roll_count: int) -> Dictionary:
	var wounds: Array = []
	var alive_indices: Array = []
	var alive_weapons: Array = []
	for m in u.models:
		var mi := m as ModelInstance
		wounds.append(mi.wounds_current if mi.is_alive else 0)
		if mi.is_alive:
			alive_indices.append(mi.model_index)
			alive_weapons.append(_model_weapon_name(mi))
	var lines: Array = []
	for e in _main.battle_log.entries():
		lines.append(str((e as Dictionary)["text"]))
	var in_container := false
	for m in u.models:
		var mi := m as ModelInstance
		if mi.is_alive and mi.node != null and is_instance_valid(mi.node):
			if int(_main.solo_controller.terrain_type_at.call(mi.node.global_position)) == int(TerrainRules.TerrainType.CONTAINER):
				in_container = true
	var tray_ok := true
	if tray != null:
		var before_pos: Array[Vector3] = []
		for m in u.models:
			var mi := m as ModelInstance
			before_pos.append(mi.node.global_position if (mi.is_alive and mi.node != null) else Vector3.ZERO)
			if mi.is_alive and mi.node != null and mi.node.get_parent() != tray:
				tray_ok = false
		tray.reform_from_unit(u)
		for i in range(u.models.size()):
			var mi := u.models[i] as ModelInstance
			if mi.is_alive and mi.node != null and before_pos[i].distance_to(mi.node.global_position) > 0.002:
				tray_ok = false
	var coh := CoherencyChecker.check_unit_coherency(u).valid if u.get_alive_count() > 0 else true
	return {
		"alive": u.get_alive_count(),
		"wounds_sum": wounds.reduce(func(a: int, b: int) -> int: return a + b, 0),
		"wounds_by_index": wounds,
		"alive_indices": alive_indices,
		"alive_weapons": alive_weapons,
		"hero_alive": hero.get_alive_count() if hero != null else -1,
		"hero_wounds": (hero.models[0] as ModelInstance).wounds_current if (hero != null and hero.get_alive_count() > 0) else 0,
		"reanimated_round": int(u.unit_properties.get("reanimated_round", -1)),
		"rolls": roll_count,
		"in_container": in_container,
		"tray_ok": tray_ok,
		"coherency": coh,
		"lines": lines,
	}


func _run_golden_case(spec: Dictionary) -> Dictionary:
	_clear_board()
	_main.opr_army_manager.current_round = 2
	var built := _make_reanim_unit(spec)
	var u: GameUnit = built["unit"]
	var hero: GameUnit = built["hero"]
	var tray: RegimentTray = built["tray"]
	_seed_faces(spec["faces"])
	var rolls := [0]
	var count_rolls := func(entry: Dictionary) -> void:
		if str(entry.get("text", "")).contains("rolls ") and str(entry.get("text", "")).begins_with("Reanimation:"):
			rolls[0] = int(rolls[0]) + 1
	_main.battle_log.entry_added.connect(count_rolls)
	await _main.begin_activation(u)
	_main.battle_log.entry_added.disconnect(count_rolls)
	return _snapshot_case(u, hero, tray, int(rolls[0]))


func test_frozen_table_golden_matches_core_start(timeout := 180000) -> void:
	assert_bool(FileAccess.file_exists(GOLDEN_PATH)).override_failure_message("missing frozen golden %s" % GOLDEN_PATH).is_true()
	var golden: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(GOLDEN_PATH))
	var has_run_start: bool = (CoreActivation as Script).get_script_method_list().any(
		func(d: Dictionary) -> bool: return str(d.get("name", "")) == "run_start")
	assert_bool(has_run_start).override_failure_message("CoreActivation.run_start missing").is_true()
	for spec in _golden_specs():
		var cname := str(spec["name"])
		var want: Dictionary = golden[cname]
		var got := await _run_golden_case(spec)
		var want_w: Array = (want["wounds_by_index"] as Array).map(func(v: Variant) -> int: return int(v))
		var want_idx: Array = (want["alive_indices"] as Array).map(func(v: Variant) -> int: return int(v))
		var want_wp: Array = (want["alive_weapons"] as Array).map(func(v: Variant) -> String: return str(v))
		assert_int(int(got["alive"])).override_failure_message("%s alive: got %s want %s\nlines=%s" % [cname, got["alive"], want["alive"], got["lines"]]).is_equal(int(want["alive"]))
		assert_int(int(got["wounds_sum"])).override_failure_message("%s wounds_sum: got %s want %s\nlines=%s" % [cname, got["wounds_sum"], want["wounds_sum"], got["lines"]]).is_equal(int(want["wounds_sum"]))
		assert_array(got["wounds_by_index"]).override_failure_message("%s wounds_by_index: got %s want %s" % [cname, got["wounds_by_index"], want_w]).is_equal(want_w)
		assert_array(got["alive_indices"]).override_failure_message("%s alive_indices: got %s want %s" % [cname, got["alive_indices"], want_idx]).is_equal(want_idx)
		assert_array(got["alive_weapons"]).override_failure_message("%s alive_weapons: got %s want %s" % [cname, got["alive_weapons"], want_wp]).is_equal(want_wp)
		assert_int(int(got["hero_alive"])).override_failure_message("%s hero_alive: got %s want %s" % [cname, got["hero_alive"], want["hero_alive"]]).is_equal(int(want["hero_alive"]))
		assert_int(int(got["hero_wounds"])).override_failure_message("%s hero_wounds: got %s want %s" % [cname, got["hero_wounds"], want["hero_wounds"]]).is_equal(int(want["hero_wounds"]))
		assert_int(int(got["reanimated_round"])).override_failure_message("%s reanimated_round: got %s want %s" % [cname, got["reanimated_round"], want["reanimated_round"]]).is_equal(int(want["reanimated_round"]))
		assert_int(int(got["rolls"])).override_failure_message("%s rolls: got %s want %s\nlines=%s" % [cname, got["rolls"], want["rolls"], got["lines"]]).is_equal(int(want["rolls"]))
		assert_bool(bool(got["in_container"])).override_failure_message("%s restored into container" % cname).is_false()
		assert_bool(bool(got["tray_ok"])).override_failure_message("%s regiment model left tray or rank" % cname).is_true()
		assert_bool(bool(got["coherency"])).override_failure_message("%s coherency broken" % cname).is_true()
		var want_lines: Array = want["lines"]
		var got_lines: Array = got["lines"]
		if want_lines.is_empty():
			assert_array(got_lines).override_failure_message("%s expected silent log, got %s" % [cname, got_lines]).is_empty()
		for wl_raw in want_lines:
			var wl := str(wl_raw)
			if wl.begins_with("AI ("):
				assert_bool(got_lines.has(wl)).override_failure_message("%s missing exact roll tray line %s in %s" % [cname, wl, got_lines]).is_true()
			elif wl.begins_with("Reanimation: ") and wl.contains(" rolls "):
				# The table's summary carries pool, target, successes and models back; the core says the same numbers in its own
				# words: the full pool line, then one restore line per model.
				var rx := RegEx.create_from_string("^Reanimation: (.+) rolls (\\d+) dice \\((\\d+)\\+\\) — (\\d+) success(?:es)? → (\\d+) model")
				var mt := rx.search(wl)
				assert_object(mt).override_failure_message("%s unparsed table pool line %s" % [cname, wl]).is_not_null()
				var pool_line := "Reanimation: %s rolls %s dice (%s) — %s success(es)" % [
					mt.get_string(1), mt.get_string(2), mt.get_string(3), mt.get_string(4)]
				assert_int(got_lines.count(pool_line)).override_failure_message("%s want exactly one pool line '%s' in %s" % [
					cname, pool_line, got_lines]).is_equal(1)
				var restores := got_lines.filter(func(s: String) -> bool: return s.begins_with("Reanimation: 1 model restored")).size()
				assert_int(restores).override_failure_message("%s restore lines: got %d want %s in %s" % [
					cname, restores, mt.get_string(5), got_lines]).is_equal(int(mt.get_string(5)))
		var returns := func(ls: Array) -> Array: return ls.filter(func(s: Variant) -> bool: return str(s).ends_with(" returns to the battle"))
		assert_array(returns.call(got_lines)).override_failure_message("%s 'returns to the battle' lines: got %s want %s" % [
			cname, returns.call(got_lines), returns.call(want_lines)]).is_equal(returns.call(want_lines))
		if cname == "shaken_with_damage" or cname == "shaken_at_full_strength":
			assert_bool(got_lines.any(func(s: String) -> bool: return s.contains("does not reanimate — Shaken"))).is_true()
		elif cname == "joined_hero_lacks_rule" or cname == "shaken_with_joined_hero_lacking_rule":
			assert_bool(got_lines.any(func(s: String) -> bool: return s.contains("a joined model lacks the rule"))).is_true()
		elif cname == "aura_bearer_fallen":
			# From epoch 199 the unit has lost the lent rule before its start, and that line gives the reason.
			assert_int(got_lines.filter(func(s: String) -> bool: return s.ends_with(" loses Reanimation - the aura's bearer has fallen")).size()) \
				.override_failure_message("%s: %s" % [cname, got_lines]).is_equal(1)
		var core: Object = _main.solo_controller._core_node_ready()
		assert_int(int(core.live_handles())).override_failure_message("%s leaked core handle" % cname).is_equal(0)
	await E2EBoot.settle(get_tree())


## Runs `begin_activation(u)` (or `core_activation_start(u)` when `via_activate` is true) with batch-seeded dice,
## flipping batch OFF right after the Reanimation roll finishes so the interactive click prompt opens, then feeding `clicks`.
func _run_seeded_interactive_start(u: GameUnit, faces: Array, clicks: Array, seen_prompt: Array, via_activate := false) -> void:
	SoloHarness.instant(_main, true)
	_seed_faces(faces)
	var on_roll := func(_total: int) -> void:
		SoloHarness.instant(_main, false)
	_main.dice_roller_control.roll_finnished.connect(on_roll)
	var pending := clicks.duplicate()
	var feed := func() -> void:
		while not pending.is_empty():
			if _main == null or not is_instance_valid(_main):
				return
			var pick: Variant = _main.get("_solo_model_pick")
			if pick is Dictionary and not (pick as Dictionary).is_empty():
				seen_prompt.append(true)
				((pick as Dictionary)["outcome"] as Array).append(pending.pop_front())
			await get_tree().process_frame
	feed.call()
	if via_activate:
		await _main.core_activation_start(u)
	else:
		await _main.begin_activation(u)
	if _main.dice_roller_control.roll_finnished.is_connected(on_roll):
		_main.dice_roller_control.roll_finnished.disconnect(on_roll)
	SoloHarness.instant(_main, true)


class RefuseStart:
	func reanimation_start_candidate(_lines: Array, _empty: bool, _mapped: bool) -> bool:
		return false


class RoundProbe extends NmlCore:
	var round_open := true
	var asks: Array = []
	@warning_ignore("native_method_override")
	func reanimation_round_open(reanimated_round, current_round):
		asks.append([reanimated_round, current_round])
		return round_open


func test_a_core_refusal_removes_the_human_start_probe() -> void:
	var built := _make_reanim_unit({"player": 1, "dead": 1})
	var unit: GameUnit = built["unit"]
	var start := [{"t": "begin"}, {"t": "start"}]
	var real := AiEv.core
	AiEv.core = RefuseStart.new()
	var offers := CoreActivation.reanimation_probes(_main, unit, start)
	AiEv.core = real
	assert_array(offers).is_empty()
	assert_array(CoreActivation.reanimation_probes(_main, unit, start)).is_equal(["reanimation:" + unit.unit_id])


func test_a_joined_carrier_can_request_a_check_but_cannot_grant_a_roll_alone() -> void:
	const Witness := preload("res://test/one_core/golden_witness_harness.gd")
	var built := _make_reanim_unit({"player": 1, "dead": 1, "rules": [], "hero_rules": ["Hero", "Reanimation"]})
	var host: GameUnit = built["unit"]
	var hero: GameUnit = built["hero"]
	var start := [{"t": "begin"}, {"t": "start"}]
	var id := "reanimation:" + host.unit_id
	var probes := func() -> Array: return CoreActivation.reanimation_probes(_main, host, start)
	_main.seed_tray_rng(7)
	var before := Witness._rng_state(_main)
	assert_array(probes.call()).is_equal([id])
	assert_array(CoreActivation.reanimation_probes(_main, host, start + [{"t": "choice", "id": id}])).is_empty()
	host.unit_properties["faction_folder"] = "battle_brothers"
	assert_array(probes.call()).is_empty()
	host.unit_properties["faction_folder"] = "robot_legions"
	hero.unit_properties["special_rules"] = ["Reanimation Aura Extra"]
	assert_array(probes.call()).is_empty()
	hero.unit_properties["special_rules"] = ["Reanimation Aura (spell)"]
	assert_array(probes.call()).is_equal([id])
	(hero.models[0] as ModelInstance).is_alive = false
	(hero.models[0] as ModelInstance).wounds_current = 0
	# Fallen carriers still reach Start so it can report an expired aura. This host has no grant.
	assert_array(probes.call()).is_equal([id])
	var result := await CoreActivation.run_start(_main, host)
	assert_bool(result["acted"]).is_false()
	assert_bool(host.unit_properties.has("reanimated_round")).is_false()
	assert_str(Witness._rng_state(_main)).is_equal(before)


func test_interactive_click_allocation_solo_hotseat_and_online_sync(timeout := 120000) -> void:
	if OS.get_environment("NML_RECORD_REANIM_GOLDEN") == "1":
		return
	assert_bool(CoreActivation.CHOICE_DEFAULT_ON.has("reanimation")).override_failure_message("reanimation not in CHOICE_DEFAULT_ON").is_true()
	assert_bool(CoreActivation.choice_enabled("reanimation")).override_failure_message("reanimation choice not ON by default").is_true()
	assert_str(CoreActivation.choice_purpose("reanimation:u")).is_not_equal("choice")
	# 1. Solo P1 interactive: 3-model 1W unit (1 dead) + joined Tough(3) Hero at 1/3 (both carry Reanimation); 2 successes.
	# Automatic plan heals Hero 1->3 and leaves fallen trooper dead; owner clicks fallen trooper ring once,
	# then RMB hands remaining 1 success to auto (heals Hero 1->2).
	_clear_board()
	_main.solo_ai_slots = {2: true}
	var built := _make_reanim_unit({"player": 1, "unit_name": "Legion", "models": 3, "tough": 1, "dead": 1,
		"hero_rules": ["Hero", "Reanimation"], "hero_tough": 3, "hero_wounds": 1})
	var u: GameUnit = built["unit"]
	var h1: GameUnit = built["hero"]
	var start_t := [{"t": "begin"}, {"t": "start"}]
	assert_array(CoreActivation.pending_choices(_main, u, start_t)).override_failure_message("solo human start must probe reanimation:<unit>").contains(["reanimation:%s" % u.unit_id])
	var seen1 := []
	await _run_seeded_interactive_start(u, [6, 5, 2], [{"unit": u, "index": 2}, {}], seen1)
	assert_bool(not seen1.is_empty()).override_failure_message("solo P1 prompt never opened").is_true()
	assert_int(u.get_alive_count()).override_failure_message("owner clicked fallen model[2] -> must revive").is_equal(3)
	assert_int((h1.models[0] as ModelInstance).wounds_current).override_failure_message("remaining 1 success heals Hero 1->2").is_equal(2)
	# 2. Hotseat P2 interactive: seat 2 is human, must also open the prompt.
	_clear_board()
	_main.solo_ai_slots = {}
	var built2 := _make_reanim_unit({"player": 2, "unit_name": "LegionP2", "models": 3, "tough": 1, "dead": 1,
		"hero_rules": ["Hero", "Reanimation"], "hero_tough": 3, "hero_wounds": 1})
	var u2: GameUnit = built2["unit"]
	var h2: GameUnit = built2["hero"]
	assert_array(CoreActivation.pending_choices(_main, u2, start_t)).override_failure_message("hotseat P2 start must probe reanimation:<unit>").contains(["reanimation:%s" % u2.unit_id])
	var seen2 := []
	await _run_seeded_interactive_start(u2, [6, 5, 2], [{"unit": u2, "index": 2}, {}], seen2)
	assert_bool(not seen2.is_empty()).override_failure_message("hotseat P2 prompt never opened").is_true()
	assert_int(u2.get_alive_count()).override_failure_message("hotseat P2 owner click must revive").is_equal(3)
	assert_int((h2.models[0] as ModelInstance).wounds_current).override_failure_message("hotseat P2 remaining 1 success heals Hero 1->2").is_equal(2)
	# 3. AI owner must NOT be probed.
	_clear_board()
	_main.solo_ai_slots = {2: true}
	var built_ai := _make_reanim_unit({"player": 2, "unit_name": "AiBots", "models": 4, "dead": 2})
	assert_array(CoreActivation.pending_choices(_main, built_ai["unit"] as GameUnit, start_t)).is_empty()
	# 4. One online candidate in batch needs no prompt. Send wounds before position for loose models,
	# and broadcasts wounds ONLY (no broadcast_move) for AoF:R regiment tray members.
	_clear_board()
	SoloHarness.instant(_main)
	var fake: FakeOnlineNet = auto_free(FakeOnlineNet.new())
	fake.army_manager = _main.opr_army_manager
	_main.network_manager = fake
	_main.solo_ai_slots = {}
	var built3 := _make_reanim_unit({"player": 1, "unit_name": "NetBots", "models": 2, "dead": 1})
	var u3: GameUnit = built3["unit"]
	((u3.models[1] as ModelInstance).node).set_meta("network_id", 4242)
	_seed_faces([6])
	await _main.begin_activation(u3)
	assert_int(u3.get_alive_count()).is_equal(2)
	var w_idx := -1
	var m_idx := -1
	for i in range(fake.sent.size()):
		var ev: Dictionary = fake.sent[i]
		if str(ev["kind"]) == "wounds" and bool(ev["alive"]):
			w_idx = i
		elif str(ev["kind"]) == "move" and int(ev["id"]) == 4242:
			m_idx = i
	assert_bool(w_idx >= 0 and m_idx > w_idx).override_failure_message("online revive must send wounds before move: %s" % [fake.sent]).is_true()
	fake.sent.clear()
	var built_reg := _make_reanim_unit({"system": "aofr", "player": 1, "unit_name": "NetBlock", "models": 10, "dead": 1, "regiment": true})
	var ur: GameUnit = built_reg["unit"]
	((ur.models[9] as ModelInstance).node).set_meta("network_id", 4343)
	_seed_faces([6])
	await _main.begin_activation(ur)
	assert_int(ur.get_alive_count()).is_equal(10)
	assert_bool(fake.sent.any(func(ev: Dictionary) -> bool: return str(ev["kind"]) == "wounds" and bool(ev["alive"]))).is_true()
	assert_bool(fake.sent.any(func(ev: Dictionary) -> bool: return str(ev["kind"]) == "move" and int(ev["id"]) == 4343)) \
		.override_failure_message("AoF:R regiment revive must NOT broadcast_move: %s" % [fake.sent]).is_false()
	await E2EBoot.settle(get_tree())


func test_activate_lifecycle_cancel_lock_and_slice_widening(timeout := 120000) -> void:
	if OS.get_environment("NML_RECORD_REANIM_GOLDEN") == "1":
		return
	# 1. activation_start_twice is gone from assets/solo/core_slice_deny.json.
	var deny: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CoreSlice.DENY_PATH))
	assert_bool((deny.get("groups", {}) as Dictionary).has("activation_start_twice")) \
		.override_failure_message("activation_start_twice still in core_slice_deny.json").is_false()
	# 2. Full-strength Activate -> no roll, Cancel stays open -> Cancel clears activation-wounds snapshot ->
	# take enemy damage -> re-Activate rolls once, restores, & locks Cancel; self-wounds tally starts fresh (0).
	_clear_board()
	_main.solo_ai_slots = {2: true}
	var built := _make_reanim_unit({"player": 1, "unit_name": "ReanHuman", "models": 4, "dead": 0, "x_in": -8.0})
	var u: GameUnit = built["unit"]
	var foe := ParityTable._make_unit(_main, GF_SIDE.merged({"player": 2, "name": "Foe", "models": 4, "x_in": 8.0, "rules": []}, true), RIFLE.merged({"count": 4}, true))
	var ok1: bool = await _main.core_activation_start(u)
	assert_bool(ok1).is_true()
	assert_bool(CoreActivation.can_cancel(u.unit_id)).override_failure_message("full-strength Reanimation must leave Cancel open").is_true()
	assert_int(int(u.unit_properties.get("reanimated_round", -1))).is_equal(-1)
	CoreActivation.cancel(_main, u)
	assert_bool(CoreActivation.session_open(u.unit_id)).is_false()
	# Enemy inflicts 1 casualty AFTER Cancel; re-Activate must clear the old snapshot, restore, and lock Cancel.
	(u.models[3] as ModelInstance).wounds_current = 0
	(u.models[3] as ModelInstance).is_alive = false
	_seed_faces([6])
	var ok2: bool = await _main.core_activation_start(u)
	assert_bool(ok2).is_true()
	assert_int(u.get_alive_count()).override_failure_message("re-Activate after damage must restore").is_equal(4)
	assert_bool(CoreActivation.can_cancel(u.unit_id)).override_failure_message("Reanimation roll must lock Cancel").is_false()
	var wounds_now := 0
	for m in u.models:
		wounds_now += (m as ModelInstance).wounds_current if (m as ModelInstance).is_alive else 0
	var start: Dictionary = CoreActivation.wounds_start(_main, u)
	assert_int(int(start.get("wounds_start", wounds_now)) - wounds_now).override_failure_message("Cancel must clear prior activation-wounds snapshot").is_less_equal(0)
	# 3. Refused check_begin (another unit's session is already open) must NOT fire Reanimation on second unit.
	var built_b := _make_reanim_unit({"player": 1, "unit_name": "SecondRean", "models": 4, "dead": 2, "x_in": -12.0})
	var ub: GameUnit = built_b["unit"]
	_seed_faces([6, 6])
	await _main.core_activation_start(ub)
	assert_int(ub.get_alive_count()).override_failure_message("refused check_begin must NOT run Reanimation").is_equal(2)
	assert_int(int(ub.unit_properties.get("reanimated_round", -1))).is_equal(-1)
	# 4a. Reanimation human volley with remaining casualty: 1 Reanimation roll at Activate, 0 second pool rolls at Fire.
	CoreActivation.reset_all(_main)
	_main.battle_log.clear()
	(u.models[2] as ModelInstance).wounds_current = 0
	(u.models[2] as ModelInstance).is_alive = false
	(u.models[3] as ModelInstance).wounds_current = 0
	(u.models[3] as ModelInstance).is_alive = false
	u.unit_properties.erase("reanimated_round")
	u.unit_properties.erase("activation_started_round")
	_seed_faces([6, 2])
	assert_bool(await _main.core_activation_start(u)).is_true()
	assert_int(u.get_alive_count()).is_equal(3)
	var fired_r: bool = await CoreActivation.human_shoot(_main, u, foe)
	assert_bool(fired_r).override_failure_message("human shoot door must take Reanimation unit").is_true()
	var pool_lines := 0
	for e in _main.battle_log.entries():
		if str((e as Dictionary)["text"]).begins_with("Reanimation: ReanHuman rolls"):
			pool_lines += 1
	assert_int(pool_lines).override_failure_message("expected exactly 1 Reanimation roll across Activate+Fire, got %d" % pool_lines).is_equal(1)
	# 4b. Surprise Attack human volley: paid{start:true,surprise:false} must still fire Surprise Attack burst before volley.
	CoreActivation.reset_all(_main)
	_main.battle_log.clear()
	var amb := ParityTable._make_unit(_main, GF_SIDE.merged({
		"player": 1, "name": "Ambushers", "models": 4, "x_in": -2.0,
		"faction_folder": "alien_hives", "rules": ["Surprise Attack(2)"]}, true), RIFLE.merged({"count": 4}, true))
	var close_foe := ParityTable._make_unit(_main, GF_SIDE.merged({"player": 2, "name": "CloseFoe", "models": 4, "x_in": 4.0, "rules": []}, true), RIFLE.merged({"count": 4}, true))
	assert_bool(await _main.core_activation_start(amb)).is_true()
	_main.seed_tray_rng(42)
	var fired_s: bool = await CoreActivation.human_shoot(_main, amb, close_foe)
	assert_bool(fired_s).override_failure_message("human shoot door must take Surprise Attack unit").is_true()
	var burst_lines := 0
	for e in _main.battle_log.entries():
		if str((e as Dictionary)["text"]).contains("Surprise Attack"):
			burst_lines += 1
	assert_int(burst_lines).override_failure_message("paid{start:true,surprise:false} must still fire Surprise Attack burst").is_greater_equal(1)
	# 5. Auto shoot merges dangerous:true into session's single paid input without order_check refusal.
	CoreActivation.reset_all(_main)
	_main.battle_log.clear()
	(u.models[3] as ModelInstance).wounds_current = 0
	(u.models[3] as ModelInstance).is_alive = false
	u.unit_properties.erase("reanimated_round")
	u.unit_properties.erase("activation_started_round")
	_seed_faces([6])
	assert_bool(await _main.core_activation_start(u)).is_true()
	var auto_ok: bool = await CoreActivation.human_shoot(_main, u, foe, Callable(), true)
	assert_bool(auto_ok).override_failure_message("Auto shoot with paid.start must merge paid.dangerous without refusal (auto_refused=%s)" % CoreActivation.auto_refused).is_true()
	await E2EBoot.settle(get_tree())


func test_identity_clicks_and_mixed_wounds_refused_fallback(timeout := 120000) -> void:
	if OS.get_environment("NML_RECORD_REANIM_GOLDEN") == "1":
		return
	# 1. Distinct weapons, middle casualty click (neither lowest nor last): click models[2] (Flamer) when models[1..3] are dead;
	# auto lowest-index would pick Plasma (models[1]), last-dead would pick Rifle (models[3]) — only the core's named casualty returns Flamer.
	_clear_board()
	_main.solo_ai_slots = {2: true}
	var b1 := _make_reanim_unit({"player": 1, "unit_name": "Specialists", "models": 4, "dead_indices": [1, 2, 3],
		"weapons_per_model": ["Rifle", "Plasma", "Flamer", "Rifle"]})
	var u1: GameUnit = b1["unit"]
	var s1 := []
	await _run_seeded_interactive_start(u1, [6, 2, 2], [{"unit": u1, "index": 2}], s1)
	assert_bool(not s1.is_empty()).is_true()
	assert_bool((u1.models[2] as ModelInstance).is_alive).override_failure_message("clicked middle Flamer (models[2]) must stand up").is_true()
	assert_bool((u1.models[1] as ModelInstance).is_alive).override_failure_message("unclicked lowest Plasma (models[1]) must stay dead").is_false()
	assert_bool((u1.models[3] as ModelInstance).is_alive).override_failure_message("unclicked last Rifle (models[3]) must stay dead").is_false()
	# 2. Click middle model (models[2] Flamer), then RMB auto for 2nd success -> Flamer + lowest remaining (models[1] Plasma); models[3] stays dead.
	_clear_board()
	_main.solo_ai_slots = {2: true}
	var b2 := _make_reanim_unit({"player": 1, "unit_name": "Specialists2", "models": 4, "dead_indices": [1, 2, 3],
		"weapons_per_model": ["Rifle", "Plasma", "Flamer", "Rifle"]})
	var u2: GameUnit = b2["unit"]
	var s2 := []
	await _run_seeded_interactive_start(u2, [6, 5, 2], [{"unit": u2, "index": 2}, {}], s2)
	assert_bool(not s2.is_empty()).is_true()
	assert_bool((u2.models[2] as ModelInstance).is_alive).override_failure_message("clicked Flamer (models[2]) must stand up").is_true()
	assert_bool((u2.models[1] as ModelInstance).is_alive).override_failure_message("auto remainder must pick lowest index Plasma (models[1])").is_true()
	assert_bool((u2.models[3] as ModelInstance).is_alive).override_failure_message("last dead Rifle (models[3]) must stay dead").is_false()
	# 3. Mixed-wounds [3, 1, 1] last-first click: owner clicks 3W Sergeant (models[0]) first, then 1W Plasma (models[1]) ->
	# prompt emits last casualty first (dead:u:1,dead:u:0), core accepts without refusal, both stand up with 1W each.
	_clear_board()
	_main.solo_ai_slots = {2: true}
	var b3 := _make_reanim_unit({"player": 1, "unit_name": "MixedSquad", "models": 4, "wounds_max_override": [3, 1, 3, 1],
		"dead_indices": [0, 1], "weapons_per_model": ["Sergeant Blade", "Plasma", "Sergeant", "Rifle"]})
	var u3: GameUnit = b3["unit"]
	var s3 := []
	await _run_seeded_interactive_start(u3, [6, 5, 2, 2], [{"unit": u3, "index": 0}, {"unit": u3, "index": 1}], s3)
	assert_bool(not s3.is_empty()).is_true()
	assert_bool((u3.models[0] as ModelInstance).is_alive).override_failure_message("mixed-wounds Sergeant (models[0]) must stand up").is_true()
	assert_bool((u3.models[1] as ModelInstance).is_alive).override_failure_message("mixed-wounds Plasma (models[1]) must stand up").is_true()
	assert_int((u3.models[0] as ModelInstance).wounds_current).is_equal(1)
	assert_int((u3.models[1] as ModelInstance).wounds_current).is_equal(1)
	# 4. Mixed-wounds out-of-order single click via Activate: owner clicks 3W models[0] with 1 success ->
	# core refuses out-of-order named casualty -> door falls back to "auto" (0 SCRIPT ERROR), revives 1W models[1], AND locks Cancel.
	_clear_board()
	_main.solo_ai_slots = {2: true}
	var b4 := _make_reanim_unit({"player": 1, "unit_name": "MixedRefuse", "models": 4, "wounds_max_override": [3, 1, 3, 1],
		"dead_indices": [0, 1], "weapons_per_model": ["Sergeant Blade", "Plasma", "Sergeant", "Rifle"]})
	var u4: GameUnit = b4["unit"]
	var s4 := []
	await _run_seeded_interactive_start(u4, [6, 2, 2, 2], [{"unit": u4, "index": 0}], s4, true)
	assert_bool(not s4.is_empty()).is_true()
	assert_bool((u4.models[1] as ModelInstance).is_alive).override_failure_message("refused mixed click must fall back to auto and revive 1W models[1]").is_true()
	assert_bool((u4.models[0] as ModelInstance).is_alive).override_failure_message("3W models[0] must stay dead on 1-success auto fallback").is_false()
	assert_bool(CoreActivation.can_cancel(u4.unit_id)).override_failure_message("Cancel must stay locked after Reanimation roll even on refused click").is_false()
	var saw_fallback := false
	for e in _main.battle_log.entries():
		if str((e as Dictionary)["text"]).contains("falling back to automatic allocation"):
			saw_fallback = true
	assert_bool(saw_fallback).override_failure_message("refused click fallback must log notice").is_true()
	await E2EBoot.settle(get_tree())


## The door lands the casualty the core names (`done.revived[].dead`, the ordinal among the unit's casualties at the start) and
## derives no pick: named 1 of [Plasma, Flamer, Rifle] stands the Flamer up, never the cheapest lowest-index Plasma.
## RED before: the door ignored `dead` and picked Plasma itself.
func test_land_reanimation_lands_the_named_casualty(timeout := 60000) -> void:
	if OS.get_environment("NML_RECORD_REANIM_GOLDEN") == "1":
		return
	_clear_board()
	var u: GameUnit = _make_reanim_unit({"models": 4, "dead_indices": [1, 2, 3],
		"weapons_per_model": ["Rifle", "Plasma", "Flamer", "Rifle"]})["unit"]
	var m0 := u.models[0] as ModelInstance
	var at: Vector3 = m0.node.global_position + Vector3(0.04, 0.0, 0.0)
	var dead := [u.models[1], u.models[2], u.models[3]]
	var entry := {"unit": u.unit_id, "dead": 1, "wounds": 1, "at": at}
	var landed: Dictionary = CoreActivation._land_reanimation(_main, u, [entry], [], {u.unit_id: [m0]}, {u.unit_id: dead})
	assert_int(int(landed["models"])).override_failure_message("one named casualty, one model back: %s" % landed).is_equal(1)
	assert_bool((u.models[2] as ModelInstance).is_alive).override_failure_message("the named Flamer (dead 1) must stand up").is_true()
	assert_bool((u.models[1] as ModelInstance).is_alive).override_failure_message("the unnamed Plasma must stay down").is_false()
	assert_bool((u.models[3] as ModelInstance).is_alive).override_failure_message("the unnamed Rifle must stay down").is_false()
	await E2EBoot.settle(get_tree())


func _start_answer(u: GameUnit) -> Dictionary:
	var h := CoreActivation.capture(_main)
	var core := DangerousHarness.core_node(_main)
	var r: Dictionary = core.step_activation(h, u.unit_id, [{"t": "begin"}, {"t": "start"}], false)
	core.release(h)
	if int(r.get("handle", 0)) != 0:
		core.release(int(r.handle))
	assert_str(r.step).is_equal("done")
	return r


func test_the_reanimation_start_veto_asks_the_core_round_gate() -> void:
	var unit: GameUnit = _make_reanim_unit({"player": 1, "dead": 1}).unit
	_main.opr_army_manager.current_round = 2
	_seed_faces([6])
	var real := AiEv.core
	var probe := RoundProbe.new()
	AiEv.core = probe
	unit.unit_properties["reanimated_round"] = 2
	probe.round_open = true
	var allowed: Dictionary = await CoreActivation.run_start(_main, unit)
	AiEv.core = real
	assert_array(probe.asks).is_equal([[2, 2]])
	assert_bool(bool(allowed.get("acted", false))).override_failure_message(
		"the local reanimated_round veto ignored the core's open answer").is_true()
	unit.unit_properties.erase("reanimated_round")
	probe.asks.clear()
	probe.round_open = false
	AiEv.core = probe
	var refused: Dictionary = await CoreActivation.run_start(_main, unit)
	AiEv.core = real
	assert_array(probe.asks).is_equal([[-1, 2]])
	assert_bool(bool(refused.get("acted", true))).override_failure_message(
		"the local stamp let a refused Reanimation start run").is_false()
	assert_bool(unit.unit_properties.has("reanimated_round")).override_failure_message(
		"a refused start stamped the unit").is_false()


func test_a_shaken_start_blocks_only_this_round_even_after_recovery() -> void:
	var u: GameUnit = _make_reanim_unit({"dead": 1, "shaken": true}).unit
	var answer := _start_answer(u)
	assert_bool(answer.get("shaken_skip", false)).is_true()
	assert_bool(answer.get("aura_ended", true)).is_false()
	_seed_faces([6])
	await CoreActivation.run_start(_main, u)
	assert_int(u.unit_properties.get("reanimated_round", -1)).is_equal(2)
	u.is_shaken = false
	assert_bool((await CoreActivation.run_start(_main, u)).acted).is_false()
	assert_int(u.get_alive_models().size()).is_equal(3)
	_main.opr_army_manager.current_round = 3
	assert_bool((await CoreActivation.run_start(_main, u)).acted).is_true()
	assert_int(u.get_alive_models().size()).is_equal(4)
	assert_int(u.unit_properties.get("reanimated_round", -1)).is_equal(3)


func test_the_fallen_aura_notice_is_once_only_and_precedes_shaken() -> void:
	var u: GameUnit = _make_reanim_unit({"dead": 1, "hero_rules": ["Hero", "Reanimation Aura"], "hero_wounds": 0}).unit
	for shaken in [false, true]:
		u.is_shaken = shaken
		var answer := _start_answer(u)
		assert_bool(answer.get("aura_ended", false)).is_true()
		assert_bool(answer.get("shaken_skip", true)).is_false()
		await CoreActivation.run_start(_main, u)
		assert_bool(u.unit_properties.get("reanimation_aura_ended", false)).is_true()
		assert_bool(u.unit_properties.has("reanimated_round")).is_false()
	var notices: Array = _main.battle_log.entries().filter(func(e: Dictionary) -> bool: return "Aura bearer has fallen" in e.text)
	assert_int(notices.size()).is_equal(1)
