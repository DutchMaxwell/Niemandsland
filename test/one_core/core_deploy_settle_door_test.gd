extends GdUnitTestSuite
## one-core-deploy 2.2: the deployment finish is decided by the rules core (NmlCore.deploy_settle). A player's units
## are fixed obstacles (the finish never moves them); an AI unit lands on the core's answer; a unit the core repair
## does not model yet (a unit under a zone shape) is held, counted, logged and left as placed; a regiment is a fixed tray. A host with a
## joined hero is settled by the core as ONE unit (GF 3.6.0 core rules p.2 Hero: a Hero may deploy as part of
## one multi-model unit; p.1: members stay within 1" of at least one other and within 9" of all others).

const ZONE := Rect2(Vector2(-0.6096, -0.6096), Vector2(1.2192, 0.3048))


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


## Units in the given order (the finish walks `get_all_game_units`); slot 1 = the player, slot 2 = the AI.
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
	for u in units:
		solo._deploy_zone_of[u] = ZONE
	return solo


func _xz(u: GameUnit) -> Array:
	var out: Array = []
	for m in u.models:
		var p: Vector3 = (m as ModelInstance).node.global_position
		out.append(Vector2(p.x, p.z))
	return out


func _row2(x: float) -> Array:
	return [Vector2(x, -0.45), Vector2(x + 0.033, -0.45), Vector2(x + 0.066, -0.45)]


func _row(x: float, z: float) -> Array:
	return [Vector3(x, 0, z), Vector3(x + 0.033, 0, z), Vector3(x + 0.066, 0, z)]


## Ruling A: the player's unit stands where the player put it; the AI unit lying on it is the one pushed off.
## Red on main: the table's overlap pass walks the player's unit first and shifts it.
func test_a_players_unit_overlapped_by_an_ai_unit_stays_and_the_ai_unit_moves() -> void:
	var human := _unit(1, "Mine", _row(0.0, -0.45))
	var ai := _unit(2, "Theirs", _row(0.04, -0.45))
	var solo := _solo([human, ai])
	var human_before := _xz(human)
	var ai_before := _xz(ai)
	solo.deploy_finish()
	assert_array(_xz(human)).override_failure_message("the finish moved the player's models: %s -> %s" % [
		human_before, _xz(human)]).is_equal(human_before)
	assert_array(_xz(ai)).override_failure_message("the AI unit must be pushed off").is_not_equal(ai_before)
	for a in _xz(ai):
		for h in human_before:
			assert_float((a as Vector2).distance_to(h)).override_failure_message("AI base still on the player's").is_greater_equal(0.032 - 0.0005)


## The AI unit lands exactly on the core's answer for the same query (a torn unit: the repair works).
func test_an_ai_unit_lands_on_the_cores_answer() -> void:
	var ai := _unit(2, "Torn", [Vector3(0.0, 0, -0.45), Vector3(0.033, 0, -0.45), Vector3(0.25, 0, -0.45)])
	var solo := _solo([ai])
	var q := {"units": [{"models": [[false, 32, 32, 1], [false, 32, 32, 1], [false, 32, 32, 1]],
		"pos": [[0.0, -0.45], [0.033, -0.45], [0.25, -0.45]], "zone": [ZONE.position.x, ZONE.position.y, ZONE.size.x,
		ZONE.size.y], "side": 2, "fixed": false, "regiment": false, "flying": false, "skirmish": false,
		"facing_rad": 0.0}], "tray": [], "table_ft": [4.0, 4.0], "rules_epoch": AiActRecorder.rules_epoch}
	var res: Dictionary = ClassDB.instantiate("NmlCore").call("deploy_settle", JSON.stringify(q, "", false, true), null)
	assert_bool(res.is_empty()).override_failure_message("deploy_settle refused the query").is_false()
	var want: PackedVector2Array = res["units"][0]
	assert_bool(want[2].distance_to(Vector2(0.25, -0.45)) > 0.01).override_failure_message("the core repaired nothing").is_true()
	solo.deploy_finish()
	var got := _xz(ai)
	for k in range(3):
		assert_float((got[k] as Vector2).distance_to(want[k])).override_failure_message(
			"model %d: table %s vs core %s" % [k, got[k], want[k]]).is_less(0.00001)
	assert_int(solo.deploy_settle_held).is_equal(0)


## PORT-JOINED: a host with a joined hero is not held. The core settles host + hero as one unit: the hero standing 6"
## off its host (past the 1" link) is re-placed into the chain, and the counter stays 0.
func test_a_host_with_a_joined_hero_is_settled_by_the_core_as_one_unit() -> void:
	var host := _unit(2, "Host", _row(0.0, -0.45))
	var hero := _unit(2, "Hero", [Vector3(0.066 + 6.0 * 0.0254, 0, -0.45)], {"base_size_round": 40})
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	var solo := _solo([host, hero])
	assert_bool(solo.unit_coherent_now(host)).override_failure_message("fixture: the hero must start out of the chain").is_false()
	solo.deploy_finish()
	assert_int(solo.deploy_settle_held).override_failure_message("a joined host must not be held").is_equal(0)
	assert_bool(solo.unit_coherent_now(host)).override_failure_message("host + hero must end coherent: %s %s" % [
		_xz(host), _xz(hero)]).is_true()


## The Hero rule caps a joining Hero at Tough(6), but the table's list import joins whatever the list says
## (`OPRArmyManager.attach_joined_heroes_of` checks no Tough). The door follows the table's join state: a Tough(9) Hero
## joined to a host rides in the host's rows (never its own unit, never held), the same as the table path did.
func test_a_joined_hero_above_tough_6_still_rides_with_its_host() -> void:
	var host := _unit(2, "Host9", _row(0.0, -0.45))
	var hero := _unit(2, "Hero9", [Vector3(0.066 + 6.0 * 0.0254, 0, -0.45)], {"base_size_round": 50})
	(hero.models[0] as ModelInstance).properties = {"tough": 9}
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	var solo := _solo([host, hero])
	solo.deploy_finish()
	assert_int(solo.deploy_settle_held).is_equal(0)
	assert_bool(solo.unit_coherent_now(host)).override_failure_message("the Tough(9) hero is settled as part of its host: %s %s" % [
		_xz(host), _xz(hero)]).is_true()

## PORT-SKIRMISH: an AoF: Skirmish unit (6" chain) is settled by the core at its own chain, not held: a unit spread past
## 6" ends coherent and the counter stays 0.
func test_a_skirmish_unit_is_settled_by_the_core_at_its_6_in_chain() -> void:
	var spread := [Vector3(0.0, 0, -0.45), Vector3(0.033, 0, -0.45), Vector3(0.066, 0, -0.45), Vector3(0.099, 0, -0.45),
		Vector3(0.132, 0, -0.45), Vector3(0.165, 0, -0.45), Vector3(0.198, 0, -0.45), Vector3(0.231, 0, -0.45)]
	var ai := _unit(2, "Skirmishers", spread, {"game_system": "aofs"})
	var solo := _solo([ai])
	assert_bool(solo.unit_coherent_now(ai)).override_failure_message("fixture: 7.6 in breaks the 6 in chain").is_false()
	solo.deploy_finish()
	assert_int(solo.deploy_settle_held).override_failure_message("a skirmish unit is no longer held").is_equal(0)
	assert_bool(solo.unit_coherent_now(ai)).override_failure_message("the core repairs it to 6 in: %s" % [_xz(ai)]).is_true()
	var res: Dictionary = ClassDB.instantiate("NmlCore").call("deploy_settle", "not json", null)
	assert_bool(res.is_empty()).override_failure_message("a malformed query fails closed").is_true()


## Before the block epoch a 25x50 regiment base is judged as the loose 50 mm round base main always used, not as a
## 50x50 square: the neighbour at its corner is no overlap at 199, and the true 25x50 square is clear at 201.
func test_a_regiment_base_is_loose_before_the_block_epoch() -> void:
	var old_epoch := AiActRecorder.rules_epoch
	var reg := _unit(2, "Regiment", [Vector3(0.0, 0, -0.45)], {
		"base_is_square": true, "base_width_mm": 25, "base_depth_mm": 50, "base_size_round": 50})
	var other := _unit(2, "Other", [Vector3(0.030, 0, -0.42)])
	var solo := _solo([reg, other])
	solo.army_manager.regiments[reg.unit_id] = true
	AiActRecorder.rules_epoch = 199
	var at_199 := solo.deploy_finish(true)
	AiActRecorder.rules_epoch = 201
	var at_201 := solo.deploy_finish(true)
	AiActRecorder.rules_epoch = old_epoch
	assert_array(at_199).override_failure_message("a 25x50 base at 199 must stay loose: %s" % [str(at_199)]).is_empty()
	assert_array(at_201).override_failure_message("the true 25x50 square is clear at 201: %s" % [str(at_201)]).is_empty()


## PORT-REGIMENT: a regiment (a rank-and-file tray) is one rigid block the finish never reforms - not held, a fixed
## obstacle: the AI unit lying on it is pushed off, the tray stays where it stands.
func test_a_regiment_is_a_fixed_tray_and_not_held() -> void:
	var reg := _unit(2, "Regiment", _row(0.0, -0.45))
	var other := _unit(2, "Other", _row(0.04, -0.45))
	var solo := _solo([reg, other])
	solo.army_manager.regiments[reg.unit_id] = true
	var reg_before := _xz(reg)
	solo.deploy_finish()
	assert_int(solo.deploy_settle_held).override_failure_message("a regiment is no longer held").is_equal(0)
	assert_array(_xz(reg)).override_failure_message("the tray never moves").is_equal(reg_before)
	assert_array(_xz(other)).override_failure_message("the other AI unit is pushed off the tray").is_not_equal(_row2(0.04))


## A joined Hero in a regiment's front row is part of its block's rectangle and carries its block number: a neighbour
## block that only touches the Hero's 40 mm square is legal, even for a Tough(6) Hero whose round disc would be 60 mm
## and overlap it; the Hero and the neighbour are not moved.
func test_a_regiments_joined_hero_in_the_front_row_is_part_of_its_block() -> void:
	var square40 := {"base_size_round": 40}
	var host := _unit(2, "Host", [Vector3(-0.02, 0, -0.45), Vector3(0.02, 0, -0.45)], square40)
	var hero := _unit(2, "Hero", [Vector3(0.06, 0, -0.45)], {"base_size_round": 40})
	(hero.models[0] as ModelInstance).properties = {"tough": 6}
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	var other := _unit(2, "Other", [Vector3(0.10, 0, -0.45), Vector3(0.14, 0, -0.45)], square40)
	var solo := _solo([host, hero, other])
	solo.army_manager.regiments[host.unit_id] = true
	solo.army_manager.regiments[other.unit_id] = true
	var before := _xz(hero) + _xz(other)
	var old_epoch := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 201
	var offenders := solo.deploy_finish()
	AiActRecorder.rules_epoch = old_epoch
	assert_int(solo.deploy_settle_held).override_failure_message("the blocks are not held").is_equal(0)
	assert_array(offenders).override_failure_message("touching blocks were judged illegal: %s" % [str(offenders)]).is_empty()
	assert_array(_xz(hero) + _xz(other)).override_failure_message("the fixed blocks moved").is_equal(before)


## PORT-ZONE-SHAPE: a phased Attack & Defend mission sets the AI phase's catalog zone shape (here `centre_disc_12`, The
## Raid / Last Stand); the core finish settles the units under it - nothing is held - and every base ends inside the
## disc, not only inside its bounding square.
func test_units_under_a_phase_zone_shape_are_settled_inside_it_by_the_core() -> void:
	var a := _unit(2, "Raiders", _row(0.20, 0.20))
	var b := _unit(2, "Guards", _row(0.21, 0.20))
	var solo := _solo([a, b])
	var disc: Array = DeploymentCatalog.zone_shapes("centre_disc_12", 1)
	assert_int(disc.size()).override_failure_message("the catalog lost centre_disc_12").is_equal(1)
	solo.deploy_set_zone(Rect2(Vector2(-0.3048, -0.3048), Vector2(0.6096, 0.6096)), disc)
	for u in [a, b]:
		solo._deploy_zone_of[u] = Rect2(Vector2(-0.3048, -0.3048), Vector2(0.6096, 0.6096))
		solo._deploy_zone_shapes_of[u] = disc
	solo.deploy_finish()
	assert_int(solo.deploy_settle_held).override_failure_message("a unit under a zone shape is no longer held").is_equal(0)
	for u in [a, b]:
		for m in (u as GameUnit).models:
			var p: Vector3 = (m as ModelInstance).node.global_position
			assert_bool(SoloController.base_in_deploy_zone(disc, Vector2(p.x, p.z), SoloController.model_base_radius_m(m))) \
				.override_failure_message("%s ends outside the disc at %s" % [(u as GameUnit).get_name(), str(p)]).is_true()


## The phase zone shape is LIVE: every phased Attack & Defend mission (Ambush, The Raid, The Rescue, Last Stand, VIP
## Escort) sets the AI phase's catalog zone shapes through `deploy_set_zone` (main.gd `_solo_phase_start`). Since
## PORT-ZONE-SHAPE the core settles the units under them: none is held (#4368 pinned "held" before the port).
func test_a_phased_mission_zone_shape_is_live_and_the_core_settles_its_units() -> void:
	var main_src := FileAccess.get_file_as_string("res://scripts/main.gd")
	var at := main_src.find("solo_controller.deploy_set_zone(", main_src.find("func _solo_phase_start("))
	assert_int(at).override_failure_message("main.gd no longer sets a phase zone: re-check the hold").is_greater_equal(0)
	var args := _call_args(main_src, at + "solo_controller.deploy_set_zone(".length())
	assert_int(args.size()).override_failure_message("the phase zone call passes no shapes: %s" % str(args)).is_equal(2)
	var a := _unit(2, "Raiders", _row(0.0, 0.0))
	var b := _unit(2, "Guards", _row(0.02, 0.0))
	var solo := _solo([a, b])
	var disc: Array = DeploymentCatalog.zone_shapes("centre_disc_12", 1)
	assert_int(disc.size()).override_failure_message("the catalog lost centre_disc_12").is_equal(1)
	solo.deploy_set_zone(Rect2(Vector2(-0.3048, -0.3048), Vector2(0.6096, 0.6096)), disc)
	for u in [a, b]:
		solo._deploy_zone_of[u] = Rect2(Vector2(-0.3048, -0.3048), Vector2(0.6096, 0.6096))
	solo.deploy_finish()
	assert_int(solo.deploy_settle_held).override_failure_message("units under a zone shape are settled by the core, not held").is_equal(0)


## No deploy_begin / deploy_army caller passes zone shapes (the 7th argument; the zone probe argument is gone since
## #4353): the shapes reach the controller only through `deploy_set_zone`, a phase's (pinned above) or a player-drawn
## Custom Zone's (`_solo_deploy_begin_side`), as data the core places and judges under.
func test_no_live_deploy_call_passes_a_zone_probe_or_shapes() -> void:
	var calls := 0
	for path in ["res://scripts/main.gd", "res://tools/arena_match.gd", "res://scripts/solo/solo_controller.gd"]:
		var src := FileAccess.get_file_as_string(path)
		for name in ["deploy_begin(", "deploy_army("]:
			var at := src.find(name)
			while at >= 0:
				var args := _call_args(src, at + name.length())
				at = src.find(name, at + 1)
				if args.is_empty() or args[0].begins_with("zone: Rect2"):
					continue   # a definition
				if args.size() >= 7 and args[5] == "gates" and args[6] == "zone_shapes":
					continue   # deploy_army forwards its own parameters to deploy_begin; its callers are scanned
				calls += 1
				assert_int(args.size()).override_failure_message("%s passes zone shapes to %s" % [path, name]).is_less(7)
	assert_int(calls).override_failure_message("no deploy call found: the scan is blind").is_greater_equal(3)   # main x1, arena x2


## The top-level arguments of a call whose "(" ends just before `from` (nesting and strings aware enough for GDScript).
func _call_args(src: String, from: int) -> Array:
	var out: Array = []
	var depth := 0
	var cur := ""
	var quoted := false
	for k in range(from, src.length()):
		var ch := src[k]
		if ch == "\"":
			quoted = not quoted
		elif not quoted and ch in "([{":
			depth += 1
		elif not quoted and ch in ")]}":
			if depth == 0:
				if not cur.strip_edges().is_empty():
					out.append(cur.strip_edges())
				return out
			depth -= 1
		elif not quoted and ch == "," and depth == 0:
			out.append(cur.strip_edges())
			cur = ""
			continue
		cur += ch
	return out
