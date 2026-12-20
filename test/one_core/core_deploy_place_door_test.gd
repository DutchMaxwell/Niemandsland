extends GdUnitTestSuite
## one-core-deploy 2.1: the AI's deployment is decided by the rules core. SoloController.deploy_begin takes its
## transport fill, groups, sections and placement order from NmlCore.deploy_fill / deploy_order on the same stream,
## and every AI unit lands where NmlCore.deploy_place puts it (host models and joined heroes). The doors fail closed:
## a malformed query answers {} with last_error, and the unit stays where it stood. A guest never places the AI.

const ZONE := Rect2(Vector2(-0.9144, -0.6096), Vector2(1.8288, 0.3048))
const IN2M := 0.0254


func _unit(pid: int, uid: String, positions: Array, props: Dictionary = {}) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4}
	u.unit_properties.merge(props, true)
	for p in positions:
		var m := ModelInstance.new()
		m.is_alive = true
		m.unit = u
		var n := Node3D.new()
		add_child(n)
		n.global_position = p
		m.node = n
		u.models.append(m)
	return u


func _solo(units: Array) -> SoloController:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var by_id := {}
	for u in units:
		by_id[(u as GameUnit).unit_id] = u
	army.game_units = by_id
	army.current_round = 1
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	return solo


func _xz(u: GameUnit) -> Array:
	var out: Array = []
	for m in u.models:
		var p: Vector3 = (m as ModelInstance).node.global_position
		out.append(Vector2(p.x, p.z))
	return out


func _core() -> Object:
	return ClassDB.instantiate("NmlCore")


## The door's own answer for a lone 3-model unit on an empty board, asked by hand (the door contract).
func _door_models(uid: String, rows: Array, section: int, objective: Vector2) -> PackedVector2Array:
	var q := {"unit": {"key": uid, "models": rows, "scout": false, "ignores_terrain": false, "vanguard": false,
			"place_in_in": 9.0, "regiment": false, "skirmish": false, "facing_rad": 0.0},
		"section": section, "zone": [ZONE.position.x, ZONE.position.y, ZONE.size.x, ZONE.size.y], "zones": [],
		"gates": {}, "occupied": [], "friends": [], "enemy": [], "objectives": [[objective.x, objective.y]],
		"table_ft": [4.0, 4.0], "rules_epoch": AiActRecorder.rules_epoch}
	var res: Dictionary = _core().call("deploy_place", JSON.stringify(q, "", false, true), null)
	return res.get("models", PackedVector2Array())


func test_the_ai_unit_lands_on_the_cores_spot() -> void:
	var ai := _unit(2, "Warriors", [Vector3(2, 0, 2), Vector3(2.1, 0, 2), Vector3(2.2, 0, 2)])
	var solo := _solo([ai])
	solo.deploy_begin(ZONE, [Vector2(0.1, -0.2)], Callable(), Callable(), 4242)
	assert_object(solo.deploy_next_one()).is_equal(ai)
	var section := int((solo._deploy_alt["section_of"] as Dictionary)[0])
	var want := _door_models("Warriors", [[false, 32, 32, 1], [false, 32, 32, 1], [false, 32, 32, 1]], section, Vector2(0.1, -0.2))
	assert_int(want.size()).override_failure_message("NmlCore.deploy_place gave no answer").is_equal(3)
	assert_array(_xz(ai)).override_failure_message("the AI unit must stand on the core's models %s, got %s" % [want, _xz(ai)]) \
		.is_equal(Array(want))


func test_the_draws_come_from_the_core_on_the_same_stream() -> void:
	var units: Array = []
	for i in range(5):
		units.append(_unit(2, "U%d" % i, [Vector3(2, 0, 0.1 * i)]))
	var solo := _solo(units)
	solo.deploy_begin(ZONE, [Vector2.ZERO], Callable(), Callable(), 777)
	var rng := RandomNumberGenerator.new()
	rng.seed = 777
	var drawn: Dictionary = _core().call("deploy_order", rng.state, JSON.stringify([[false, false], [false, false],
		[false, false], [false, false], [false, false]]))
	assert_array(solo._deploy_alt["queue"]).is_equal(Array(drawn["main"]))
	var sections: Array = []
	for i in range(5):
		sections.append(int((solo._deploy_alt["section_of"] as Dictionary)[i]))
	assert_array(sections).is_equal(Array(drawn["section_of"]))


## P-2: the side's stream is the core's. For every seed the seeded fill door draws exactly what the table's own
## generator (`rng.seed = seed`, its `state` handed to `deploy_fill`) drew, leaves the same stream behind, and the queue
## `deploy_order` draws from it is the same. RED before the door existed.
func test_the_seeded_fill_door_draws_the_old_table_stream() -> void:
	var core := _core()
	var caps := PackedInt64Array([2, 0, 0, 3, 0, 0])
	var needs := PackedInt64Array([-1, 1, 1, -1, 1, 2])
	var rows := JSON.stringify([[false, false], [true, false], [false, true], [false, false]])
	var filled_any := 0
	for s in 60:
		var rng := RandomNumberGenerator.new()
		rng.seed = s
		var old: Dictionary = core.call("deploy_fill", caps, needs, rng.state)
		var got: Variant = core.call("deploy_fill_seeded", caps, needs, s)
		var ok := got is Dictionary and not (got as Dictionary).is_empty()
		assert_bool(ok).override_failure_message("seed %d: the seeded door gave no answer" % s).is_true()
		if not ok:
			return
		assert_array(Array(got["fills"])).override_failure_message("seed %d: fills" % s).is_equal(Array(old["fills"]))
		assert_int(int(got["state"])).override_failure_message("seed %d: stream after the fill" % s) \
			.is_equal(int(old["state"]))
		var q_old: Dictionary = core.call("deploy_order", int(old["state"]), rows)
		var q_got: Dictionary = core.call("deploy_order", int(got["state"]), rows)
		assert_array([q_got["main"], q_got["scouts"], q_got["section_of"]]) \
			.is_equal([q_old["main"], q_old["scouts"], q_old["section_of"]])
		filled_any += 1 if not (old["fills"] as PackedInt64Array).is_empty() else 0
	assert_int(filled_any).override_failure_message("no seed filled a transport: the fill draw is untested").is_greater(0)


## P-3: who fills a transport and who deploys as its own drop is the core's. Rows `[alive, attached, riding, capacity]`:
## a joined hero and a destroyed unit are neither; a transport stays a fill candidate even while riding; cargo already
## riding is no candidate and no drop. RED before the door existed.
func test_the_side_units_door_picks_the_fill_and_the_drops() -> void:
	var rows := [[true, false, false, 0, true, false], [true, true, false, 0, true, false], [false, false, false, 0, true, false],
		[true, false, false, 6, false, false], [true, false, true, 0, true, true], [true, false, true, 4, true, false]]
	var got: Dictionary = _core().call("deploy_side_units", JSON.stringify(rows))
	assert_array(Array(got.get("fill", []))).is_equal([0, 3, 5])
	assert_array(Array(got.get("drops", []))).is_equal([0, 3])
	assert_array(Array(got.get("scouts_aside", []))).is_equal([0, 5])
	assert_array(Array(got.get("main", []))).is_equal([3])
	assert_dict(_core().call("deploy_side_units", "[[true]]")).is_empty()   # fail closed on a malformed row


## P-4 Scout set-aside: the player's units the Scout stage holds back are the core's (`deploy_side_units`
## "scouts_aside"), the same units the table's old filter named: alive, Scout (own or granted), not joined to a host,
## not set aside in reserve. RED before the door read the Scout and reserve facts.
func test_the_player_scouts_set_aside_are_the_old_table_filter() -> void:
	var scout := _unit(1, "Rangers", [Vector3(1, 0, -2)], {"special_rules": ["Scout"]})
	var granted := _unit(1, "Pathfinders", [Vector3(1.3, 0, -2)], {"item_grants": {"cloak": ["Scout"]}})
	var plain := _unit(1, "Line", [Vector3(1.6, 0, -2)])
	var dead := _unit(1, "Fallen", [Vector3(1.9, 0, -2)], {"special_rules": ["Scout"]})
	(dead.models[0] as ModelInstance).is_alive = false
	var held := _unit(1, "Hidden", [Vector3(2.2, 0, -2)], {"special_rules": ["Scout", "Ambush"], "ambush_reserve": true})
	var host := _unit(1, "Host", [Vector3(2.5, 0, -2)])
	var hero := _unit(1, "Scout Captain", [Vector3(2.8, 0, -2)], {"special_rules": ["Scout"]})
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	var side := [scout, granted, plain, dead, held, host, hero]
	var old: Array = []
	for gu: GameUnit in side:
		if gu.get_alive_count() > 0 and SoloController.unit_has_scout(gu) and not (gu.has_method("is_attached") \
				and gu.is_attached()) and not SoloController.unit_in_reserve(gu):
			old.append(gu.unit_id)
	var solo := _solo(side)
	assert_bool(solo.has_method("scouts_set_aside")).override_failure_message(
		"SoloController has no scouts_set_aside: the core does not name the Scouts the Scout stage holds back").is_true()
	if not solo.has_method("scouts_set_aside"):
		return
	assert_array(solo.scouts_set_aside(side).map(func(u: GameUnit) -> String: return u.unit_id)).is_equal(old)
	assert_array(old).is_equal(["Rangers", "Pathfinders"])


## The main stage: which units of a side deploy before the Scouts and count for the turn order is the core's
## (`deploy_side_units` "main"), the same units the table's old filter in `_deployed_count` / `_solo_human_main_units`
## named: alive, not joined to a host, not a Scout, not set aside in reserve. RED before the door answered "main".
func test_the_main_stage_units_are_the_old_table_filter() -> void:
	var line := _unit(1, "Line", [Vector3(1, 0, -2)])
	var scout := _unit(1, "Rangers", [Vector3(1.3, 0, -2)], {"special_rules": ["Scout"]})
	var dead := _unit(1, "Fallen", [Vector3(1.6, 0, -2)])
	(dead.models[0] as ModelInstance).is_alive = false
	var held := _unit(1, "Hidden", [Vector3(1.9, 0, -2)], {"special_rules": ["Ambush"], "ambush_reserve": true})
	var host := _unit(1, "Host", [Vector3(2.2, 0, -2)])
	var hero := _unit(1, "Captain", [Vector3(2.5, 0, -2)])
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	var side := [line, scout, dead, held, host, hero]
	var old: Array = []
	for gu: GameUnit in side:
		if gu.get_alive_count() > 0 and not gu.is_attached() and not SoloController.unit_has_scout(gu) \
				and not SoloController.unit_in_reserve(gu):
			old.append(gu.unit_id)
	var solo := _solo(side)
	assert_bool(solo.has_method("main_stage_units")).override_failure_message(
		"SoloController has no main_stage_units: the core does not name a side's main-stage units").is_true()
	if not solo.has_method("main_stage_units"):
		return
	var got: Array = solo.call("main_stage_units", solo.army_manager, side)
	assert_array(got.map(func(u: GameUnit) -> String: return u.unit_id)).is_equal(old)
	assert_array(old).is_equal(["Line", "Host"])


## P-3 witness: through deploy_begin a joined hero and a destroyed unit never become a drop of their own.
func test_a_joined_hero_and_a_destroyed_unit_never_drop() -> void:
	var ai := _unit(2, "Guard", [Vector3(2, 0, 2)])
	var hero := _unit(2, "Captain", [Vector3(2.3, 0, 2)])
	ai.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = ai
	var dead := _unit(2, "Fallen", [Vector3(2.6, 0, 2)])
	(dead.models[0] as ModelInstance).is_alive = false
	var solo := _solo([ai, hero, dead])
	assert_int(solo.deploy_begin(ZONE, [Vector2.ZERO], Callable(), Callable(), 5)).is_equal(1)
	assert_array((solo._deploy_alt["all_units"] as Array).map(func(u: GameUnit) -> String: return u.unit_id)) \
		.is_equal(["Guard"])


func test_a_joined_hero_rides_in_the_cores_footprint() -> void:
	var ai := _unit(2, "Guard", [Vector3(2, 0, 2), Vector3(2.1, 0, 2)])
	var hero := _unit(2, "Captain", [Vector3(2.3, 0, 2)], {"base_size_round": 60})
	ai.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = ai
	var solo := _solo([ai, hero])
	solo.deploy_begin(ZONE, [Vector2(0.0, -0.2)], Callable(), Callable(), 99)
	var res: Dictionary = solo.deploy_spot(ai, 1, false)   # the query the queue sends, before any settle pass
	var want := _door_models("Guard", [[false, 32, 32, 1], [false, 32, 32, 1], [false, 60, 60, 1]], 1, Vector2(0.0, -0.2))
	assert_int(want.size()).is_equal(3)
	assert_array(Array(res.get("models", PackedVector2Array()))) \
		.override_failure_message("the query must carry the joined hero's 60 mm base: %s vs %s" % [res.get("models"), want]) \
		.is_equal(Array(want))
	solo._land_core_models(ai, res["spot"], res["models"])
	assert_array(_xz(ai) + _xz(hero)).is_equal(Array(want))


func test_the_door_fails_closed_on_a_malformed_query() -> void:
	var core := _core()
	assert_dict(core.call("deploy_place", "{not json", null)).is_empty()
	assert_str(str(core.call("last_error"))).contains("malformed")
	var no_models := {"unit": {"key": "X", "models": [], "scout": false, "ignores_terrain": false, "vanguard": false,
			"place_in_in": 9.0, "regiment": false, "skirmish": false, "facing_rad": 0.0},
		"section": 1, "zone": [0, 0, 1, 1], "zones": [], "gates": {}, "occupied": [], "friends": [], "enemy": [],
		"objectives": [], "table_ft": [4.0, 4.0], "rules_epoch": AiActRecorder.rules_epoch}
	assert_dict(core.call("deploy_place", JSON.stringify(no_models), null)).is_empty()
	assert_str(str(core.call("last_error"))).contains("no deployment models")
	var extra := no_models.duplicate(true)   # a complete query that places, plus one key the door does not know
	extra["unit"]["models"] = [[false, 32, 32, 1]]
	extra["zone"] = [ZONE.position.x, ZONE.position.y, ZONE.size.x, ZONE.size.y]
	assert_dict(core.call("deploy_place", JSON.stringify(extra), null)).is_not_empty()
	extra["surprise"] = 1
	assert_dict(core.call("deploy_place", JSON.stringify(extra), null)).is_empty()
	assert_str(str(core.call("last_error"))).contains("unknown field")
	assert_dict(core.call("deploy_order", 1, "[[true]]")).is_empty()
	assert_str(str(core.call("last_error"))).contains("malformed")


func test_a_guest_never_places_the_ai() -> void:
	var ai := _unit(2, "Warriors", [Vector3(2, 0, 2)])
	var solo := _solo([ai])
	solo.deploy_begin(ZONE, [Vector2.ZERO], Callable(), Callable(), 5)
	var client := ENetMultiplayerPeer.new()
	assert_int(client.create_client("127.0.0.1", 47911)).is_equal(OK)
	solo.multiplayer.multiplayer_peer = client
	var placed: GameUnit = solo.deploy_next_one()
	solo.multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	client.close()
	assert_object(placed).override_failure_message("a guest must not place the AI's unit").is_null()
	assert_array(_xz(ai)).is_equal([Vector2(2, 2)])


func test_a_host_keeps_placing_after_its_guest_dropped() -> void:
	var ai := _unit(2, "Warriors", [Vector3(2, 0, 2)])
	var solo := _solo([ai])
	solo.deploy_begin(ZONE, [Vector2.ZERO], Callable(), Callable(), 5)
	var server := ENetMultiplayerPeer.new()
	assert_int(server.create_server(47912)).is_equal(OK)
	solo.multiplayer.multiplayer_peer = server   # a host whose guest is gone: no peers, still the server
	var placed: GameUnit = solo.deploy_next_one()
	solo.multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	server.close()
	assert_object(placed).is_equal(ai)
	assert_bool(ZONE.grow(0.001).has_point(_xz(ai)[0])).is_true()


## P-4: one side's setup is the core's (`NmlCore.deploy_side_setup`). Over every catalog mission, both edges, both AI
## slots and three tables the door answers what the table computed before: the strip `zmin = -d/2 if ai_neg_z else
## d/2 - depth`, `Rect2(-w/2, zmin, w, depth)` (main.gd and arena_match.gd), and on Sabotage/Demolition the -Z marker
## for whoever deploys at -Z. The adapter writes those owners into the markers. RED before the door existed.
func test_the_side_setup_door_answers_the_old_table_strip_and_owners() -> void:
	var core := _core()
	var missions: Array = MissionCatalog.mission_ids() + [""]
	var owned := 0
	for size in [Vector2(6, 4), Vector2(4, 4), Vector2(44.0 / 12.0, 30.0 / 12.0)]:
		var w: float = size.x * 0.3048
		var d: float = size.y * 0.3048
		var depth: float = 12.0 * IN2M
		for mission in missions:
			for ai_neg_z in [true, false]:
				for ai_slot in [1, 2]:
					var human_slot: int = 3 - ai_slot
					var got: Variant = core.call("deploy_side_setup", JSON.stringify({"mission": mission, "ai_neg_z": ai_neg_z,
						"ai_slot": ai_slot, "human_slot": human_slot, "w_m": w, "d_m": d, "depth_m": depth}, "", false, true))
					var ok := got is Dictionary and not (got as Dictionary).is_empty()
					assert_bool(ok).override_failure_message("%s: the side setup door gave no answer" % mission).is_true()
					if not ok:
						return
					var zmin: float = (-d / 2.0) if ai_neg_z else (d / 2.0 - depth)
					var z: PackedFloat64Array = got["zone"]
					var case := "%s %s neg_z=%s ai=%d" % [mission, size, ai_neg_z, ai_slot]
					assert_array(Array(z)).override_failure_message(case).is_equal([-w / 2.0, zmin, w, depth])
					assert_bool(Rect2(Vector2(z[0], z[1]), Vector2(z[2], z[3])) == Rect2(Vector2(-w / 2.0, zmin), Vector2(w, depth))) \
						.override_failure_message(case).is_true()
					var want: Array = []
					if mission == "sabotage" or mission == "demolition":
						want = [ai_slot if ai_neg_z else human_slot, human_slot if ai_neg_z else ai_slot]
						owned += 1
					assert_array(Array(got["marker_owners"])).override_failure_message(case).is_equal(want)
	assert_int(owned).override_failure_message("no owned-marker mission in the catalog: the owners are untested").is_greater(0)
	SoloController.mission_reset("sabotage", {}, SoloController.marker_metadata({"owned": true, "destructible": true}))
	var setup := SoloController.deploy_side_setup("sabotage", false, 1, 2, 1.8288, 1.2192)   # the core's 12" strip
	assert_array(SoloController.mission_markers.map(func(m: Dictionary) -> int: return int(m["owned_by"]))).is_equal([2, 1])
	assert_array(Array(setup["zone"])).is_equal([-0.9144, 1.2192 / 2.0 - 12.0 * IN2M, 1.8288, 12.0 * IN2M])
	SoloController.mission_reset("end", {})
	assert_dict(core.call("deploy_side_setup", "{\"mission\": \"sabotage\"}")).is_empty()
	assert_str(str(core.call("last_error"))).contains("malformed")


## AoFS Advanced 3.6.1 p.6: from EPOCH_175_AOFS_DEPLOY_ANY_EDGE the table's side setup may take a short edge, and an owned-marker
## mission follows the chosen edge pair. Before epoch 175 the same request stays on the long edge.
func test_the_side_setup_door_opens_aofs_short_edges_from_epoch_175() -> void:
	var core := _core()
	var w := 1.8288
	var d := 1.2192
	var depth := 12.0 * IN2M
	var q := {"mission": "sabotage", "ai_neg_z": true, "ai_slot": 1, "human_slot": 2,
		"w_m": w, "d_m": d, "depth_m": depth, "edge": "neg_x", "system": "aofs",
		"rules_epoch": AiActRecorder.EPOCH_175_AOFS_DEPLOY_ANY_EDGE}
	var got: Variant = core.call("deploy_side_setup", JSON.stringify(q, "", false, true))
	assert_array(Array(got["zone"])).is_equal([-w / 2.0, -d / 2.0, depth, d])
	assert_array(Array(got["marker_owners"])).is_equal([1, 2])
	q["rules_epoch"] = AiActRecorder.EPOCH_175_AOFS_DEPLOY_ANY_EDGE - 1
	var before: Variant = core.call("deploy_side_setup", JSON.stringify(q, "", false, true))
	assert_array(Array(before["zone"])).is_equal([-w / 2.0, -d / 2.0, w, depth])
	SoloController.mission_reset("sabotage", {}, SoloController.marker_metadata({"owned": true, "destructible": true}))
	var setup := SoloController.deploy_side_setup("sabotage", true, 1, 2, w, d, "neg_x", "aofs",
		AiActRecorder.EPOCH_175_AOFS_DEPLOY_ANY_EDGE)
	assert_array(Array(setup["zone"])).is_equal([-w / 2.0, -d / 2.0, depth, d])
	assert_array(SoloController.mission_markers.map(func(m: Dictionary) -> int: return int(m["owned_by"]))).is_equal([1, 2])
	SoloController.mission_reset("end", {})


## The Scout band and gap are the core's (NmlCore.scout_band); the table keeps no epoch copy of them.
func test_the_scout_band_and_gap_are_the_cores() -> void:
	var core := _core()
	assert_bool(core.has_method("scout_band")).override_failure_message("NmlCore has no scout_band: the table keeps its own band").is_true()
	if not core.has_method("scout_band"):
		return
	var v36: Dictionary = core.call("scout_band", AiActRecorder.EPOCH_73_V36)
	var v35: Dictionary = core.call("scout_band", AiActRecorder.EPOCH_72_PLAYTEST_RULES)
	assert_array([float(v36["band_in"]), float(v36["gap_in"]), float(v35["band_in"]), float(v35["gap_in"])]).is_equal([9.0, 9.0, 12.0, 0.0])


## deploy_place names the zone the finish holds the placed unit to: the side's zone (under its catalog shape) for a
## main-stage unit, the Scout band toward the table centre (no shape) for a Scout. The table lands it as it comes.
func test_the_core_names_the_zone_a_placed_unit_is_held_to() -> void:
	var epoch0: int = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var answers: Array = []
	for scout in [false, true]:
		var q := {"unit": {"key": "U", "models": [[false, 32, 32, 1]], "scout": scout, "ignores_terrain": false,
				"vanguard": false, "place_in_in": 9.0, "regiment": false, "skirmish": false, "facing_rad": 0.0},
			"section": 1, "zone": [ZONE.position.x, ZONE.position.y, ZONE.size.x, ZONE.size.y], "zones": [], "gates": {},
			"occupied": [], "friends": [], "enemy": [], "objectives": [[0.0, -0.3]], "table_ft": [6.0, 4.0],
			"rules_epoch": AiActRecorder.rules_epoch}
		answers.append(_core().call("deploy_place", JSON.stringify(q, "", false, true), null))
	AiActRecorder.rules_epoch = epoch0
	for a in answers:
		assert_bool((a as Dictionary).has("contain")).override_failure_message("deploy_place names no containment zone").is_true()
	if not (answers[0] as Dictionary).has("contain"):
		return
	var main: PackedFloat64Array = answers[0]["contain"]
	var band: PackedFloat64Array = answers[1]["contain"]
	assert_array(Array(main)).is_equal([ZONE.position.x, ZONE.position.y, ZONE.size.x, ZONE.size.y])
	assert_bool(bool(answers[0]["contain_shaped"])).is_true()
	# -Z zone: the band grows from the far edge toward the centre, as the table's Rect2 did (f32).
	var want := Rect2(ZONE.position, ZONE.size + Vector2(0.0, 9.0 * IN2M))
	assert_array(Array(band)).is_equal([want.position.x, want.position.y, want.size.x, want.size.y])
	assert_bool(bool(answers[1]["contain_shaped"])).is_false()


## deploy_break measures the Scout gap to placed enemy units that are not Scouts: the table hands every enemy base
## with its unit's [scout, reserved, off_table] facts and the core leaves the others out (index into the full list).
func test_the_core_leaves_scout_enemies_out_of_the_scout_gap() -> void:
	var b := func(x_in: float, z_in: float) -> Array: return [x_in * IN2M, z_in * IN2M, 0.016, false, 0.0, 0.0, 0.0]
	var q := {"unit": [b.call(0.0, -10.0)], "scout": true, "enemies": [b.call(0.0, -6.0), b.call(0.0, -4.0)],
		"enemy_facts": [[true, false, false], [false, false, false]], "epoch": AiActRecorder.EPOCH_73_V36,
		"area": "edge", "board_d_in": 48.0, "neg_z": true, "zones": []}
	var why: Dictionary = _core().call("deploy_break", JSON.stringify(q))
	assert_str(str(why.get("kind", ""))).is_equal("scout_gap")
	assert_int(int(why.get("enemy", -1))).override_failure_message("the Scout enemy 4in away was measured: %s" % why).is_equal(1)
	q["enemy_facts"] = [[true, false, false], [false, true, false]]
	assert_str(str((_core().call("deploy_break", JSON.stringify(q)) as Dictionary).get("kind", ""))) \
		.override_failure_message("a Scout and a reserve unit do not count for the gap").is_equal("")


## deploy_place filters enemy Scout bases inside the core (deployment::deploy_turn_enemy_bases): SoloController.deploy_spot
## and bases_of_slot send unfiltered enemy bases plus core-derived enemy_scouts flags; mismatched lengths fail closed.
func test_deploy_place_filters_enemy_scouts_in_the_core() -> void:
	var core := _core()
	var blocker := [0.0, -5.0 * IN2M, 0.016]
	var q := {"unit": {"key": "AI Scouts", "models": [[false, 32, 32, 1]], "scout": true, "ignores_terrain": false,
			"vanguard": false, "place_in_in": 9.0, "regiment": false, "skirmish": false, "facing_rad": 0.0},
		"section": 1, "zone": [ZONE.position.x, ZONE.position.y, ZONE.size.x, ZONE.size.y], "zones": [], "gates": {},
		"occupied": [], "friends": [], "enemy": [blocker], "enemy_scouts": [true],
		"objectives": [[0.0, -6.0 * IN2M]], "table_ft": [6.0, 4.0], "rules_epoch": AiActRecorder.rules_epoch}
	var near_scout: Dictionary = core.call("deploy_place", JSON.stringify(q, "", false, true), null)
	assert_dict(near_scout).is_not_empty()
	var spot_s: Vector2 = near_scout["spot"]
	var gap_s := (spot_s.distance_to(Vector2(blocker[0], blocker[1])) - 0.032) / IN2M
	assert_float(gap_s).override_failure_message("AI Scout must ignore enemy Scout (gap %.2f in)" % gap_s).is_less(9.0)

	q["enemy_scouts"] = [false]
	var near_line: Dictionary = core.call("deploy_place", JSON.stringify(q, "", false, true), null)
	assert_dict(near_line).is_not_empty()
	var spot_n: Vector2 = near_line["spot"]
	var gap_n := (spot_n.distance_to(Vector2(blocker[0], blocker[1])) - 0.032) / IN2M
	assert_float(gap_n).override_failure_message("AI Scout must respect non-Scout enemy (gap %.2f in)" % gap_n).is_greater_equal(8.95)

	# Mismatched enemy_scouts length fails closed.
	q["enemy_scouts"] = [true, false]
	assert_dict(core.call("deploy_place", JSON.stringify(q, "", false, true), null)).is_empty()
	assert_str(str(core.call("last_error"))).contains("enemy_scouts")

	# Live SoloController.deploy_spot hands unfiltered bases (incl. enemy Scout) to deploy_place and matches the core.
	var enemy_scout := _unit(1, "HumanScouts", [Vector3(0.0, 0.0, -5.0 * IN2M)], {"special_rules": ["Scout"]})
	var ai_scout := _unit(2, "AIScouts", [Vector3(2.0, 0.0, 2.0)], {"special_rules": ["Scout"]})
	var solo := _solo([enemy_scout, ai_scout])
	solo.deploy_begin(ZONE, [Vector2(0.0, -6.0 * IN2M)], Callable(), Callable(), 17)
	var raw_bases := solo.bases_of_slot(1)
	assert_int(raw_bases.size()).override_failure_message("bases_of_slot must stay unfiltered").is_equal(1)
	assert_bool(bool((raw_bases[0] as Dictionary).get("scout", false))).is_true()
	var live: Dictionary = solo.deploy_spot(ai_scout, 1, true)
	assert_dict(live).is_not_empty()
	var live_gap := ((live["spot"] as Vector2).distance_to(Vector2(0.0, -5.0 * IN2M)) - 0.032) / IN2M
	assert_float(live_gap).override_failure_message("live deploy_spot AI Scout ignores enemy Scout via core (gap %.2f in)" % live_gap).is_less(9.0)


func _vanguard_query(enemy: Array, epoch: int) -> Dictionary:
	return {"unit": {"key": "AI Vanguard", "models": [[false, 32, 32, 1]], "scout": false, "ignores_terrain": false,
			"vanguard": true, "place_in_in": 9.0, "regiment": false, "skirmish": false, "facing_rad": 0.0},
		"section": 1, "zone": [ZONE.position.x, ZONE.position.y, ZONE.size.x, ZONE.size.y], "zones": [], "gates": {},
		"occupied": [], "friends": [], "enemy": enemy, "enemy_scouts": [false], "enemy_vanguards": [true],
		"objectives": [[0.0, -6.0 * IN2M]], "table_ft": [6.0, 4.0], "rules_epoch": epoch}


func _gap_in(res: Dictionary, at: Array) -> float:
	return ((res["spot"] as Vector2).distance_to(Vector2(at[0], at[1])) - 0.032) / IN2M


## Rules epoch 144 (GF / AoF Advanced v3.6.0 p.14, p.25; v3.6.1 Vanguard): deploy_place picks the enemy bases as
## whole-side deployment does. At 143 an enemy Vanguard blocks an AI Vanguard's free placement and a gated Scout
## strips enemy Scouts; from 144 the Vanguard passes an enemy Vanguard and the gated Scout measures every enemy.
func test_deploy_place_enemy_filter_143_vs_144() -> void:
	var core := _core()
	var blocker := [0.0, -2.0 * IN2M, 0.016]
	var q := _vanguard_query([blocker], 143)
	var old: Dictionary = core.call("deploy_place", JSON.stringify(q, "", false, true), null)
	assert_dict(old).is_not_empty()
	assert_float(_gap_in(old, blocker)).override_failure_message(
		"epoch 143: the enemy Vanguard blocks (gap %.2f in)" % _gap_in(old, blocker)).is_greater_equal(8.95)
	q["rules_epoch"] = 144
	var new: Dictionary = core.call("deploy_place", JSON.stringify(q, "", false, true), null)
	assert_dict(new).is_not_empty()
	assert_float(_gap_in(new, blocker)).override_failure_message(
		"epoch 144: an enemy Vanguard does not block (gap %.2f in)" % _gap_in(new, blocker)).is_less(9.0)
	q["enemy_vanguards"] = [false]
	var line: Dictionary = core.call("deploy_place", JSON.stringify(q, "", false, true), null)
	assert_float(_gap_in(line, blocker)).override_failure_message(
		"epoch 144: a non-Vanguard enemy keeps 9in (gap %.2f in)" % _gap_in(line, blocker)).is_greater_equal(8.95)
	# Mismatched enemy_vanguards length fails closed.
	q["enemy_vanguards"] = [true, false]
	assert_dict(core.call("deploy_place", JSON.stringify(q, "", false, true), null)).is_empty()
	assert_str(str(core.call("last_error"))).contains("enemy_vanguards")

	# A Scout under a 12in mission gate with an enemy Scout beside its objective.
	var scout_blocker := [0.0, -5.0 * IN2M, 0.016]
	var g := _vanguard_query([scout_blocker], 143)
	g["unit"]["key"] = "AI Scouts"
	g["unit"]["scout"] = true
	g["unit"]["vanguard"] = false
	g["enemy_scouts"] = [true]
	g["enemy_vanguards"] = [false]
	g["gates"] = {"min_from_enemy_in": 12.0}
	var gated_old: Dictionary = core.call("deploy_place", JSON.stringify(g, "", false, true), null)
	assert_float(_gap_in(gated_old, scout_blocker)).override_failure_message(
		"epoch 143: the gated Scout strips the enemy Scout (gap %.2f in)" % _gap_in(gated_old, scout_blocker)).is_less(9.0)
	g["rules_epoch"] = 144
	var gated_new: Dictionary = core.call("deploy_place", JSON.stringify(g, "", false, true), null)
	assert_float(_gap_in(gated_new, scout_blocker)).override_failure_message(
		"epoch 144: the gated Scout measures the enemy Scout (gap %.2f in)" % _gap_in(gated_new, scout_blocker)) \
		.is_greater_equal(8.95)


## The live adapter: bases_of_slot carries the core's Vanguard fact and deploy_spot hands it to deploy_place, so a
## live AI Vanguard unit passes an enemy Vanguard unit at the shipped epoch (144 on).
func test_live_deploy_spot_vanguard_passes_enemy_vanguard_from_epoch_144() -> void:
	# dark_elf_raiders fields Vanguard (the registry gate of NmlCore.deploy_unit_kind).
	var vg := {"special_rules": ["Vanguard"], "game_system": "gf", "faction_folder": "dark_elf_raiders"}
	var enemy_vg := _unit(1, "HumanVanguard", [Vector3(0.0, 0.0, -2.0 * IN2M)], vg)
	var ai_vg := _unit(2, "AIVanguard", [Vector3(2.0, 0.0, 2.0)], vg)
	var solo := _solo([enemy_vg, ai_vg])
	solo.deploy_begin(ZONE, [Vector2(0.0, -6.0 * IN2M)], Callable(), Callable(), 17)
	var raw_bases := solo.bases_of_slot(1)
	assert_int(raw_bases.size()).is_equal(1)
	assert_bool(bool((raw_bases[0] as Dictionary).get("vanguard", false))).override_failure_message(
		"bases_of_slot must carry the core's Vanguard fact").is_true()
	assert_int(AiActRecorder.rules_epoch).is_greater_equal(144)
	var live: Dictionary = solo.deploy_spot(ai_vg, 1, false)
	assert_dict(live).is_not_empty()
	var gap := _gap_in(live, [0.0, -2.0 * IN2M])
	assert_float(gap).override_failure_message(
		"live deploy_spot AI Vanguard passes the enemy Vanguard via core (gap %.2f in)" % gap).is_less(9.0)


## A zone far too small for the army: the core has no "no spot" answer, so every queued AI unit still lands on its
## own turn (the fewest-overlap spot once the zone is full) and the queue empties. Guard: green on main, measured
## before the no-room line was added (a re-queue would have fixed nothing: the same query gives the same answer).
func test_a_crowded_zone_never_costs_the_opponent_its_deployment_turn() -> void:
	var units: Array = []
	for k in 6:
		var at: Array = []
		for i in 10:
			at.append(Vector3(3.0 + 0.04 * i, 0, 3.0 + 0.1 * k))
		units.append(_unit(2, "Block%d" % k, at))
	var solo := _solo(units)
	solo.deploy_begin(Rect2(Vector2(-0.1, -0.6), Vector2(0.2, 0.08)), [Vector2(0.0, -0.56)], Callable(), Callable(), 7)
	var turns := 0
	var empty_turns := 0
	while solo.deploy_pending() > 0 and turns < 12:
		turns += 1
		if solo.deploy_next_one() == null:
			empty_turns += 1
	assert_int(empty_turns).override_failure_message("an AI deployment turn placed no unit in a crowded zone").is_equal(0)
	assert_int(turns).is_equal(6)
	assert_int(solo.deploy_pending()).is_equal(0)
	var off_tray := 0
	for u in units:
		for p: Vector2 in _xz(u as GameUnit):
			if absf(p.x) < 0.5 and absf(p.y) < 0.7:
				off_tray += 1
	assert_int(off_tray).override_failure_message("a unit was left on its tray").is_equal(60)
