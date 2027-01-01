extends GdUnitTestSuite
## The opponent deploys an AoF: Regiments unit as one block (spec RG-13): from PENDING_EPOCH_AOFR_BLOCK_DEPLOY every base
## stands inside its zone and the tray faces straight across the table; below it the tray keeps its yaw and the spot is
## searched for a loose unit. From reserve it arrives as one block too, its front to the nearest enemy.
## Real: the main scene, SoloController's deployment queue, NmlCore.deploy_place and arrive_one, the tray.
## Constructed: the unit and its zone.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const ArrivalFacade := preload("res://test/support/arrival_facade.gd")
const BLOCK_DEPLOY_EPOCH := 203
const HALF_BASE_M := 0.0125
const REDEPLOY_FACTION := "eternal_wardens"   # its book carries Re-Deployment
## The far side's 12" zone, its centre toward +z: facing across is PI.
const FAR_ZONE := Rect2(Vector2(-0.9144, 0.3048), Vector2(1.8288, 0.3048))
const STAY_SAVE := "user://block_redeploy_stay_test.nml"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch0: int
var _occupied: Array   # the bases the last arrival was judged against, and its own behind them


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _regiment(models: int, unit_name := "Block", base_mm := Vector2i(25, 25), weapon := {}, hero_mm := 0) -> Regiment:
	var gu := ParityTable._make_unit(_main, {"player": 2, "name": unit_name, "models": models, "x_in": 0.0, "z_step_in": 1.0,
		"quality": 5, "defense": 5, "tough": 1, "game_system": "aofr", "faction_folder": "vampiric_undead", "rules": []}, weapon)
	gu.unit_properties.merge({"regiment_mode": true, "base_size_round": base_mm.x, "base_width_mm": base_mm.x, "base_depth_mm": base_mm.y}, true)
	if hero_mm > 0:
		var hero := ParityTable._make_unit(_main, {"player": 2, "name": "Captain", "models": 1, "x_in": 0.0, "z_step_in": 1.0,
			"quality": 4, "defense": 4, "tough": 3, "game_system": "aofr", "faction_folder": "vampiric_undead", "rules": []}, {})
		hero.unit_properties.merge({"base_size_round": hero_mm, "base_width_mm": hero_mm, "base_depth_mm": hero_mm}, true)
		EquipmentDistributor.attach_hero_to_unit(hero, gu)
	return _main.opr_army_manager.form_regiment(gu)


## The AI deploys one block of `models` at `epoch`, pulled to the zone's inner corner. Returns its tray.
func _deploy(models: int, epoch: int) -> RegimentTray:
	AiActRecorder.rules_epoch = epoch
	var solo: SoloController = SoloHarness.start(_main, [2], 1)
	var reg := _regiment(models)
	solo.deploy_begin(FAR_ZONE, [Vector2(0.9, 0.0)], Callable(), Callable(), 7)
	assert_object(solo.deploy_next_one()).is_same(reg.game_unit)
	return reg.tray


## How far (metres) the farthest corner of a member's square base stands outside the zone.
func _overhang(tray: RegimentTray, unit: GameUnit) -> float:
	var out := 0.0
	for m: ModelInstance in unit.get_alive_models():
		for corner in [Vector3(1, 0, 1), Vector3(1, 0, -1), Vector3(-1, 0, 1), Vector3(-1, 0, -1)]:
			var p: Vector3 = m.node.global_position + tray.global_basis * (corner * HALF_BASE_M)
			out = maxf(out, maxf(maxf(FAR_ZONE.position.x - p.x, p.x - FAR_ZONE.end.x), maxf(FAR_ZONE.position.y - p.z, p.z - FAR_ZONE.end.y)))
	return out


func test_a_block_of_twenty_stands_whole_in_its_zone_and_faces_across(timeout := 120000) -> void:
	var tray := _deploy(20, BLOCK_DEPLOY_EPOCH)
	var unit: GameUnit = (tray.get_meta("regiment") as Regiment).game_unit
	assert_float(absf(wrapf(tray.global_rotation.y - PI, -PI, PI))).override_failure_message("yaw %f" % tray.global_rotation.y).is_less(0.001)
	assert_float(_overhang(tray, unit)).is_less(0.0005)
	assert_vector(tray.facing_dir()).is_equal_approx(Vector3(0, 0, -1), Vector3.ONE * 0.001)


func test_below_the_epoch_the_tray_keeps_its_yaw(timeout := 120000) -> void:
	var tray := _deploy(20, BLOCK_DEPLOY_EPOCH - 1)
	assert_float(absf(wrapf(tray.global_rotation.y, -PI, PI))).is_less(0.001)


## Re-Deployment moves the opponent's block of ten 50 mm bases from the far end of the zone toward the marker beside
## another block: both stand whole in the zone, an inch apart, and keep the facing they stand in. Below the epoch the block
## is re-placed as a loose unit, 0.12" from the other.
func test_a_block_that_re_deploys_keeps_its_inch(timeout := 120000) -> void:
	for epoch: int in [BLOCK_DEPLOY_EPOCH, BLOCK_DEPLOY_EPOCH - 1]:
		AiActRecorder.rules_epoch = epoch
		var solo: SoloController = SoloHarness.start(_main, [2], 1)
		var mover := _regiment(10, "Mover %d" % epoch, Vector2i(50, 50))
		var other := _regiment(5, "Other %d" % epoch, Vector2i(40, 40))
		mover.game_unit.unit_properties.merge({"faction_folder": REDEPLOY_FACTION, "special_rules": ["Re-Deployment"]}, true)
		for reg: Regiment in [mover, other]:
			reg.tray.global_transform = Transform3D(Basis(Vector3.UP, PI), Vector3(-0.7 if reg == mover else 0.45, reg.tray.global_position.y, 0.4572))
			solo._deploy_zone_of[reg.game_unit] = FAR_ZONE
		solo._deploy_objectives = [Vector2(0.60, 0.40)]
		solo._redeploy_done = false
		var out: Array = solo.redeployment_pass(2)
		assert_bool(out.any(func(r: Dictionary) -> bool: return r["unit"] == mover.game_unit)).override_failure_message("%d: %s" % [epoch, out]).is_true()
		var a := _ground(mover)
		var b := _ground(other)
		var gap_in := Vector2(maxf(maxf(b.position.x - a.end.x, a.position.x - b.end.x), 0.0),
			maxf(maxf(b.position.y - a.end.y, a.position.y - b.end.y), 0.0)).length() / 0.0254
		assert_float(absf(wrapf(mover.tray.global_rotation.y - PI, -PI, PI))).is_less(0.001)
		if epoch == BLOCK_DEPLOY_EPOCH:
			assert_float(gap_in).is_greater_equal(1.0)
			assert_bool(FAR_ZONE.grow(0.0001).encloses(a)).override_failure_message("%s" % a).is_true()
		else:
			assert_float(gap_in).is_equal_approx(0.12, 0.01)
		for reg: Regiment in [mover, other]:
			_main.opr_army_manager.regiments.erase(reg.game_unit.unit_id)
			_main.opr_army_manager.game_units.erase(reg.game_unit.unit_id)


## A drawn zone with a notch in its front edge round the marker (table inches): the block asks it as the finish does.
func test_a_block_that_re_deploys_stays_out_of_a_notch(timeout := 120000) -> void:
	AiActRecorder.rules_epoch = BLOCK_DEPLOY_EPOCH
	var solo: SoloController = SoloHarness.start(_main, [2], 1)
	var reg := _regiment(10, "Mover", Vector2i(50, 50))
	reg.game_unit.unit_properties.merge({"faction_folder": REDEPLOY_FACTION, "special_rules": ["Re-Deployment"]}, true)
	reg.tray.global_transform = Transform3D(Basis(Vector3.UP, PI), Vector3(-0.7, reg.tray.global_position.y, 0.4572))
	solo._deploy_zone_of[reg.game_unit] = FAR_ZONE
	var notched := [[-36, 24], [36, 24], [36, 12], [29, 12], [29, 20], [19, 20], [19, 12], [-36, 12]]
	solo._deploy_zone_shapes_of[reg.game_unit] = [notched]
	solo._deploy_objectives = [Vector2(0.60, 0.40)]
	solo._redeploy_done = false
	assert_int(solo.redeployment_pass(2).size()).is_equal(1)
	var polygon := PackedVector2Array(notched.map(func(p: Array) -> Vector2: return Vector2(p[0], p[1]) * 0.0254))
	for m: ModelInstance in reg.game_unit.get_alive_models():
		var at := m.node.global_position
		for corner in [Vector2(1, 1), Vector2(1, -1), Vector2(-1, 1), Vector2(-1, -1)]:
			var p: Vector2 = Vector2(at.x, at.z) + corner * 0.0249
			assert_bool(Geometry2D.is_point_in_polygon(p, polygon)).override_failure_message("outside the drawn zone: %s" % p).is_true()


## A block that holds Re-Deployment, facing across on the far zone's left, that zone recorded as its own.
func _redeploying_block(rules: Array) -> Regiment:
	var solo: SoloController = _main.solo_controller
	var reg := _regiment(10, "Mover", Vector2i(25, 25))
	reg.game_unit.unit_properties.merge({"faction_folder": REDEPLOY_FACTION, "special_rules": rules}, true)
	reg.tray.global_transform = Transform3D(Basis(Vector3.UP, PI), Vector3(-0.7, reg.tray.global_position.y, 0.4572))
	solo._deploy_zone_of[reg.game_unit] = FAR_ZONE
	solo._deploy_objectives = [Vector2(0.0, 0.0)]
	solo._redeploy_done = false
	return reg


## With no other unit there is no side zone but the whole table: a Scout block is held to the zone recorded as its own.
func test_a_scout_block_re_deploys_inside_its_own_zone(timeout := 120000) -> void:
	AiActRecorder.rules_epoch = BLOCK_DEPLOY_EPOCH
	var solo: SoloController = SoloHarness.start(_main, [2], 1)
	var reg := _redeploying_block(["Re-Deployment", "Scout"])
	assert_int(solo.redeployment_pass(2).size()).is_equal(1)
	assert_bool(FAR_ZONE.grow(0.0001).encloses(_ground(reg))).override_failure_message("%s" % _ground(reg)).is_true()


## The computer's two turns through the gate that asks them (the player holds no Re-Deployment): "Mover" may only stand in
## `shapes`, and "Other" stands in the middle with a zone that reaches nearer the marker. Returns what was logged of "Mover".
func _two_turns(shapes: Array) -> Array:
	AiActRecorder.rules_epoch = BLOCK_DEPLOY_EPOCH
	var solo: SoloController = SoloHarness.start(_main, [2], 1)
	var reg := _redeploying_block(["Re-Deployment"])
	solo._deploy_zone_shapes_of[reg.game_unit] = shapes
	var other := _regiment(5, "Other", Vector2i(25, 25))
	other.tray.global_transform = Transform3D(Basis(Vector3.UP, PI), Vector3(0.0, other.tray.global_position.y, 0.345))
	solo._deploy_zone_of[other.game_unit] = Rect2(Vector2(-0.9144, 0.10), Vector2(1.8288, 0.5096))
	assert_bool(_main._redeploy_setup.refuses_start(_main, -1)).is_false()
	return solo.decision_log.filter(func(r: Dictionary) -> bool: return str(r.get("unit", "")) == "Mover") \
		.map(func(r: Dictionary) -> String: return str(r.get("chosen", "")).get_slice(" ", 0))


## "Stays" is a word about the end: the only pocket the block may use is free after the other unit's turn, and it moves in.
func test_a_block_that_moves_on_the_second_turn_is_not_logged_as_staying(timeout := 120000) -> void:
	assert_array(_two_turns([[[-4, 12], [4, 12], [4, 17], [-4, 17]]])).is_equal(["re-placed"])


## A block with nowhere to go over both turns is logged once.
func test_a_block_that_cannot_re_deploy_is_logged_once(timeout := 120000) -> void:
	assert_array(_two_turns([[[30, 20], [31, 20], [31, 21]]])).is_equal(["stays"])


## The computer opens the alternation with a block that may stand nowhere and passes; the player, who holds Re-Deployment
## too, is asked. AI reasoning is on, so the export carries the computer's line.
func _asked_after_the_computer_passed() -> void:
	AiActRecorder.rules_epoch = BLOCK_DEPLOY_EPOCH
	_main._solo_dev = true
	var solo: SoloController = SoloHarness.start(_main, [2], 1)
	var reg := _redeploying_block(["Re-Deployment"])
	solo._deploy_zone_shapes_of[reg.game_unit] = [[[30, 20], [31, 20], [31, 21]]]
	var mine := ParityTable._make_unit(_main, {"player": 1, "name": "Guards", "models": 1, "x_in": 0.0, "z_step_in": 1.0,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "aofr", "faction_folder": REDEPLOY_FACTION, "rules": ["Re-Deployment"]}, {})
	mine.models[0].node.global_position = Vector3(0.0, 0.0, -0.45)
	assert_bool(_main._redeploy_setup.refuses_start(_main, -1)).is_true()


## Save, open the file and press Start again.
func _reload_and_start() -> bool:
	assert_int(_main.save_manager.save_game(STAY_SAVE)).is_equal(OK)
	await SoloHarness.load_file(_main, STAY_SAVE)
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	return _main._redeploy_setup.refuses_start(_main, -1)


## How often the exported battle log says that a block stays.
func _stay_lines() -> int:
	var lines: Array = SoloController.player_decision_lines(_main.solo_controller.decision_log)
	return _main.battle_log.export_as_text(lines).count("stays where it is")


## The computer's Pass is its last word: its line is written with it, not at a later Start that a reload would not reach.
func test_a_reload_after_both_passed_keeps_the_line(timeout := 120000) -> void:
	_asked_after_the_computer_passed()
	for card in _main.get_children():
		if card is PromptCard and (card as PromptCard).title == "Re-Deployment":
			(card as PromptCard).resolve(false)
	await _runner.simulate_frames(2)
	assert_bool(await _reload_and_start()).is_false()
	assert_int(_stay_lines()).is_equal(1)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(STAY_SAVE))


func test_a_reload_before_the_player_answered_keeps_the_line(timeout := 120000) -> void:
	_asked_after_the_computer_passed()
	await _reload_and_start()
	assert_int(_stay_lines()).is_equal(1)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(STAY_SAVE))


## The ground (world x, z) a block's bases cover; its tray faces straight across.
func _ground(reg: Regiment) -> Rect2:
	var p: Dictionary = reg.game_unit.unit_properties
	var base := Vector2(float(p["base_width_mm"]), float(p["base_depth_mm"])) * 0.001
	var out := Rect2()
	for m: ModelInstance in reg.game_unit.get_alive_models():
		var r := Rect2(Vector2(m.node.global_position.x, m.node.global_position.z) - base * 0.5, base)
		out = r if out.size == Vector2.ZERO else out.merge(r)
	return out


## The computer's Ambushers wait on their army tray, which looks along +z, and come in at `epoch` near the marker by the far edge.
## The player's Watchers stand 12" behind the middle of the table. Returns the block, null when it stays in reserve. `net` hears it.
func _from_reserve(epoch: int, models: int, base_mm: Vector2i, marker: Vector2, net: Node = null, hero_mm := 0) -> Regiment:
	AiActRecorder.rules_epoch = epoch
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	var solo: SoloController = SoloHarness.start(_main, [2], 1)
	var foe := ParityTable._make_unit(_main, {"player": 1, "name": "Watchers", "models": 1, "x_in": 0.0, "z_step_in": 1.0, "quality": 4,
		"defense": 6, "tough": 6, "game_system": "aofr", "faction_folder": "vampiric_undead", "rules": []}, {})
	foe.models[0].node.global_position.z = -12.0 * 0.0254
	var reg := _regiment(models, "Ambushers", base_mm, {"name": "Bow", "range_in": 48, "attacks": 1, "count": models, "rules": []}, hero_mm)
	reg.game_unit.unit_properties.merge({"special_rules": ["Ambush"], "ambush_reserve": true}, true)
	reg.tray.global_position = Vector3(5.0, 0.0, 0.0)
	solo.ambush_reserve = [reg.game_unit]
	solo._deploy_objectives = [marker]
	solo.network_manager = net
	var enemies: Array = solo.arrival_projection_of(1)["enemies"]
	_occupied = solo.occupied_from_live_bases()
	var came := solo.arrive_one_ambush_unit(ArrivalFacade.table_rect(_main), enemies, _occupied, 2, [])
	return reg if came == reg.game_unit else null


## It lands behind the enemy's back or at the table edge as it likes, but it looks at the battle and may shoot in that round.
func test_a_block_from_reserve_looks_at_the_nearest_enemy_and_shoots(epoch: int, test_parameters := [[204], [202]]) -> void:
	var reg := _from_reserve(epoch, 10, Vector2i(25, 25), Vector2(0.3, 0.5))
	assert_object(reg).is_not_null()
	var to: Vector3 = Vector3(0.0, 0.0, -12.0 * 0.0254) - reg.tray.global_position
	var looks: float = reg.tray.facing_dir().dot((to * Vector3(1, 0, 1)).normalized())
	if epoch < BLOCK_DEPLOY_EPOCH:   # it keeps the front its army tray had
		assert_vector(reg.tray.facing_dir()).is_equal_approx(Vector3(0, 0, 1), Vector3.ONE * 0.001)
		return
	assert_float(looks).override_failure_message("tray at %s faces %s" % [reg.tray.global_position, reg.tray.facing_dir()]).is_greater(0.999)
	for i in reg.game_unit.models.size():   # in two ranks of five on their tray
		var seat: Vector3 = reg.tray.to_local(reg.game_unit.models[i].node.global_position) / 0.025
		assert_vector(Vector2(seat.x, seat.z)).is_equal_approx(Vector2(i % 5 - 2, 0.5 - i / 5), Vector2.ONE * 0.01)
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)   # nobody here presses the Watchers' save rolls
	await SoloHarness.ai_shoot_through_core(_main, {"unit": reg.game_unit, "moved": false, "action": AiDecision.Action.HOLD})
	var said := "\n".join(_main.battle_log.entries().map(func(e: Dictionary) -> String: return str(e["text"])))
	assert_str(said).contains("Ambushers fires at Watchers")   # the announcement; the core names each model that may not shoot
	assert_str(said).override_failure_message(said).not_contains("Front arc:")


## The other tables get place, front and models of the arrival in one pose.
func test_the_other_table_gets_the_arrival_in_one_pose() -> void:
	var net: SkirmishTable.WireNet = auto_free(SkirmishTable.WireNet.new())
	net.is_host = true
	net.army_manager = _main.opr_army_manager
	var reg := _from_reserve(204, 7, Vector2i(25, 25), Vector2(0.3, 0.5), net)
	var stands := func() -> Array: return [reg.tray.global_transform] + reg.game_unit.models.map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	var here: Array = stands.call()
	var poses := net.wire.filter(func(f: Dictionary) -> bool: return f["p"] is Dictionary and f["p"].get("m") == "sync_regiment_pose")
	assert_int(poses.size()).is_equal(1)
	reg.tray.global_transform = Transform3D(Basis.IDENTITY, Vector3(5.0, 0.0, 0.0))
	_main.network_manager.callv("sync_regiment_pose", poses[0]["p"]["a"])
	var there: Array = stands.call()
	assert_bool((there[0] as Transform3D).is_equal_approx(here[0])).override_failure_message("%s\n%s" % [here[0], there[0]]).is_true()
	for i in range(1, here.size()):
		assert_vector(there[i]).is_equal_approx(here[i], Vector3.ONE * 0.0005)
	assert_float(reg.tray.facing_dir().z).override_failure_message("it looks away from the battle").is_less(-0.8)


## Five 50 mm bases are ten inches wide: beside two units on the far edge every base keeps its inch, as it does in deployment.
func test_a_wide_block_from_reserve_keeps_its_inch() -> void:
	var others: Array[Regiment] = []
	for x: float in [-0.35, 0.35]:
		var other := _regiment(5, "Beside %s" % x, Vector2i(40, 40))
		other.tray.global_transform = Transform3D(Basis(Vector3.UP, PI), Vector3(x, other.tray.global_position.y, 0.55))
		others.append(other)
	var reg := _from_reserve(204, 5, Vector2i(50, 50), Vector2(-0.12, 0.6))
	assert_object(reg).is_not_null()
	var table := ArrivalFacade.table_rect(_main)
	for m: ModelInstance in reg.game_unit.get_alive_models():
		var base := _corners(reg, m)
		for corner in base:
			assert_bool(table.grow(0.0005).has_point(corner)).override_failure_message("a corner at %s is off the table" % corner).is_true()
		for other in others:
			for o: ModelInstance in other.game_unit.get_alive_models():
				assert_float(_gap(base, _corners(other, o)) / 0.0254).override_failure_message("%s beside %s" % [base, _corners(other, o)]).is_greater_equal(0.999)


## The next arrival of the same round is judged against the bases as they stand: a wide Hero takes his own room, no model beside him
## more than its own.
func test_the_next_arrival_finds_each_base_at_its_own_size() -> void:
	assert_object(_from_reserve(204, 10, Vector2i(25, 25), Vector2(0.3, 0.5), null, 50)).is_not_null()
	var anew: Array = (_main.solo_controller as SoloController).occupied_from_live_bases()
	assert_int(anew.size()).is_equal(12)   # the block, its Hero and the Watchers
	assert_int(_occupied.size()).is_equal(anew.size())
	for base: Dictionary in anew:
		var same := _occupied.filter(func(o: Dictionary) -> bool: return base.pos.distance_to(o.pos) < 0.001 and is_equal_approx(base.radius, o.radius))
		assert_int(same.size()).override_failure_message("%s is not among %s" % [base, _occupied]).is_equal(1)


## The corners (world x, z) of `m`'s square base as its tray turns it.
func _corners(reg: Regiment, m: ModelInstance) -> PackedVector2Array:
	var half := Vector3(reg.game_unit.unit_properties["base_width_mm"], 0, reg.game_unit.unit_properties["base_depth_mm"]) * 0.0005
	var out := PackedVector2Array()
	for k in [Vector3(1, 0, 1), Vector3(1, 0, -1), Vector3(-1, 0, -1), Vector3(-1, 0, 1)]:
		var p: Vector3 = m.node.global_position + reg.tray.global_basis * (half * k)
		out.append(Vector2(p.x, p.z))
	return out


## Metres between two bases that do not overlap; an overlap is 0.
func _gap(a: PackedVector2Array, b: PackedVector2Array) -> float:
	if not Geometry2D.intersect_polygons(a, b).is_empty():
		return 0.0
	var out := INF
	for i in 4:
		for k in 4:
			var pair := Geometry2D.get_closest_points_between_segments(a[i], a[(i + 1) % 4], b[k], b[(k + 1) % 4])
			out = minf(out, pair[0].distance_to(pair[1]))
	return out
