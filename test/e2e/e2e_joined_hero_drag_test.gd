extends GdUnitTestSuite
## A joined Hero moves with his unit (GF / AoF Core Rules v3.6.1 p. 2, Hero): whatever a player draws inside the unit's
## activation, the Hero alone, the whole unit by his model, or the Hero who is the only one left, is checked like the unit's
## own models: the cap while dragging, the drop check on release, the log line.
## Real: the main scene, both armies from an Army Forge list through the game's import and spawn, the card's Activate and
## End, the mouse's grab and release, the rubber band, main._undo(), NmlCore.

const INCH := 0.0254
const LIST := "res://test/fixtures/card_list_gf_custodian_brothers_1000.json"
const ADVANCE := CoreActivation.CAP_ADVANCE
const RUSH := CoreActivation.CAP_RUSH
const HERO_X := -12.0

var _t: SkirmishTable
var _guard: GameUnit
var _seer: GameUnit
var _foe: GameUnit
var _enforced: bool
var _epoch: int


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch
	_enforced = GraphicsSettings.enforce_movement_limit


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _enforced
	if _t != null:
		_t.teardown()
	AiActRecorder.rules_epoch = _epoch
	_t = null


func _import(slot: int) -> Array:
	var am: OPRArmyManager = _t.main.opr_army_manager
	var army: OPRApiClient.OPRArmy = am.api_client.build_army_offline(JSON.parse_string(FileAccess.get_file_as_string(LIST)))   # no network
	army.player_id = slot
	am.armies[slot] = army
	await am.spawn_army(army)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	return am.get_all_game_units().filter(func(u: GameUnit) -> bool: return int(u.unit_properties.get("player_id", 0)) == slot)


func _place(m: ModelInstance, x_in: float, z_in: float) -> void:
	m.node.global_position = Vector3(x_in * INCH, 0.0, z_in * INCH)


## `seat`: "S" against the computer, "H" two players at one table, "G" online as the guest of a room. The first unit of the
## list with a joined Hero stands at x -12" (the Hero at z 0, its models beside him), everybody else far off.
## `o`: alone (the unit's own models are gone), limit (Enforce Movement Limit), foe_x (two enemy models there), epoch,
## forest (Difficult Terrain at x -7"), rules (added to both), own ([the Hero's, the squad's] added rules), faction, start.
func _table(seat: String, o := {}) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "G":
		_t.net.is_host = false
	if o.has("epoch"):
		AiActRecorder.rules_epoch = o["epoch"]
	GraphicsSettings.enforce_movement_limit = o.get("limit", true)
	var mine: Array = await _import(1)
	var theirs: Array = await _import(2)
	_seer = mine.filter(func(u: GameUnit) -> bool: return u.is_attached())[0]
	_guard = _seer.get_attached_to()
	_foe = theirs.filter(func(u: GameUnit) -> bool: return u.models.size() >= 2 and not u.is_attached())[0]
	var n := 0
	for u: GameUnit in mine + theirs:
		for m: ModelInstance in u.models:
			_place(m, (-30.0 if mine.has(u) else 30.0) + (1.6 if mine.has(u) else -1.6) * (n % 12), 18.0 + 1.6 * floorf(n / 12.0))
			n += 1
	_place(_seer.models[0], HERO_X, 0.0)
	for i in _guard.models.size():
		_place(_guard.models[i], HERO_X, 1.8 * (i + 1))
	if o.has("foe_x"):
		_place(_foe.models[0], o["foe_x"], 0.0)
		_place(_foe.models[1], o["foe_x"], 1.8)
	if o.get("alone", false):
		for m: ModelInstance in _guard.models:
			m.is_alive = false
			m.node.visible = false
	for u: GameUnit in [_guard, _seer]:
		u.unit_properties["special_rules"] = (u.unit_properties.get("special_rules", []) as Array) + (o.get("rules", []) as Array)
	var own: Array = o.get("own", [[], []])
	_seer.unit_properties["special_rules"] = (_seer.unit_properties["special_rules"] as Array) + (own[0] as Array)
	_guard.unit_properties["special_rules"] = (_guard.unit_properties["special_rules"] as Array) + (own[1] as Array)
	if o.has("faction"):
		for u: GameUnit in [_guard, _seer]:
			u.unit_properties["faction_folder"] = o["faction"]
	if o.get("forest", false):
		var ov: Node3D = _t.main.terrain_overlay
		for k in range(-1, 5):
			ov.grid_cells[ov.world_to_cell(Vector3(-7.0 * INCH, 0.0, 3.0 * k * INCH))] = ov.TerrainType.FOREST
	if o.get("start", true):
		assert_bool(await _t.start(_guard)).override_failure_message(_said()).is_true()


func _said() -> String:
	return "\n".join(_t.lines)


func _x(gu: GameUnit) -> float:
	return (gu.models[0] as ModelInstance).node.global_position.x / INCH


## Hand-built step (SandboxTerrainProp with a `top_in` upper floor slab): its open western edge lies at
## exact `edge_x_in` spanning x in [edge_x_in, edge_x_in + 5.4"], z in [z_in - 1.25", z_in + 1.25"].
func _spawn_step(edge_x_in: float, z_in := 0.0, top_in := 2.0) -> void:
	var prop := SandboxTerrainProp.new()
	prop.configure("step_%din" % int(top_in), ObjectManager.SandboxPropKind.RUIN, Vector2(9.0, 6.0), [0.0, top_in])
	prop.rotation.y = PI
	var lx := 9.0 * 3.0 / (top_in + 3.0)
	prop.position = Vector3((edge_x_in - 4.5 + lx) * INCH, 0.0, (z_in - 1.75) * INCH)
	_t.main.object_manager.add_child(prop)


func _spawn_2in_step(edge_x_in: float) -> void:
	_spawn_step(edge_x_in)


## Live readout of one drag of `who` by `dx` inches across the table, cancelled before release.
func _live_drag(who: String, dx: float, cap: int) -> Dictionary:
	return await _live_held(_held(who), dx, cap)


## Live readout of one drag of `held` by `dx` inches across the table, cancelled before release.
func _live_held(held: Array, dx: float, cap: int, hero_node: Node3D = null) -> Dictionary:
	var om: ObjectManager = _t.main.object_manager
	var node: Node3D = (held[0] as ModelInstance).node
	var from := node.global_position
	var hero: Node3D = hero_node if hero_node != null else (_seer.models[0] as ModelInstance).node
	var hero_from := hero.global_position
	var cam: Camera3D = _t.main.get_viewport().get_camera_3d()
	om._deselect_all()
	for m in held:
		om._add_to_selection((m as ModelInstance).node)
	om.set_movement_cap(cap)
	om._start_dragging(cam.unproject_position(Vector3(from.x, 0.0, from.z)))
	om._update_drag(cam.unproject_position(Vector3(from.x + dx * INCH, 0.0, from.z)))
	await _t.runner.simulate_frames(1)
	var out := {
		"x": (node.global_position.x - from.x) / INCH,
		"hero_x": hero.global_position.x / INCH - HERO_X,
		"hero_dx": (hero.global_position.x - hero_from.x) / INCH,
		"hud": _t.main.distance_label.text,
		"label": om._drag_label.text if om._drag_label != null else "",
	}
	om._cancel_drag()
	await _t.runner.simulate_frames(2)
	return out


## The figures a player holds: the Hero alone ("hero", "lone"), the whole unit grabbed at him ("by_hero") or at one of its
## own models ("by_unit").
func _held(who: String) -> Array:
	if who == "by_unit":
		return _guard.get_alive_models() + _seer.models
	if who == "squad":
		return _guard.get_alive_models()
	return _seer.models + (_guard.get_alive_models() if who == "by_hero" else [] as Array[ModelInstance])


## Grab the first of them, draw `dx` inches, release. The inches the grabbed model really went.
func _drag(who: String, dx: float, cap := ADVANCE) -> float:
	return await _drag_held(_held(who), dx, cap)


func _drag_held(held: Array, dx: float, cap := ADVANCE) -> float:
	var node: Node3D = (held[0] as ModelInstance).node
	var from := node.global_position
	await _t.walk(_seer, dx, 0.0, cap, held)
	return Vector2(node.global_position.x - from.x, node.global_position.z - from.z).length() / INCH


## The same with the Hero selected by a rubber band drawn round him.
func _band_drag(dx: float) -> float:
	var om: Node3D = _t.main.object_manager
	var cam: Camera3D = _t.main.get_viewport().get_camera_3d()
	var node: Node3D = (_seer.models[0] as ModelInstance).node
	var from := node.global_position
	var at := cam.unproject_position(from)
	om.set_movement_cap(ADVANCE)
	om._deselect_all()
	om._start_box_selection(at - Vector2(6, 6), false)
	om._update_box_selection(at + Vector2(6, 6))
	om._finish_box_selection(false)
	assert_array(om._selected_objects).is_equal([node])
	om._start_dragging(at)
	om._update_drag(cam.unproject_position(Vector3(from.x + dx * INCH, 0.0, from.z)))
	await _t.runner.simulate_frames(1)
	om._stop_dragging()
	await _t.runner.simulate_frames(3)
	await get_tree().create_timer(0.3).timeout
	return Vector2(node.global_position.x - from.x, node.global_position.z - from.z).length() / INCH


func _end_closes() -> void:
	await _t.end(_guard)
	assert_bool(CoreActivation.session_open(_guard.unit_id)).override_failure_message(_said()).is_false()
	assert_str(_said()).not_contains("does not match")


## A drop into an enemy's base lands the figure past him, further than the Advance: the release shortens it and says so.
@warning_ignore("unused_parameter")
func test_a_drop_past_the_allowance_is_shortened(who: String, seat: String, test_parameters := [
		["hero", "H"], ["hero", "S"], ["hero", "G"], ["by_hero", "H"], ["by_hero", "G"], ["lone", "H"], ["by_unit", "H"]]) -> void:
	await _table(seat, {"alone": who == "lone", "foe_x": HERO_X + 6.0})
	if who == "lone":
		assert_str(_ring(_seer)).contains("Advance 6\"")   # the ring says the inches the drag then allows
	var moved := await _drag(who, 6.0)
	assert_float(moved).override_failure_message("%.2f\"\n%s" % [moved, _said()]).is_less(6.05)
	assert_str(_said()).contains("the Advance allowance is 6.0\". Move shortened.")
	await _end_closes()


## With Enforce Movement Limit off the same drop stands, and the log names it.
@warning_ignore("unused_parameter")
func test_with_the_limit_off_the_log_names_it(who: String, test_parameters := [["hero"], ["by_hero"], ["lone"], ["by_unit"]]) -> void:
	await _table("H", {"alone": who == "lone", "limit": false, "foe_x": HERO_X + 6.0})
	var moved := await _drag(who, 6.0)
	assert_float(moved).override_failure_message("%.2f\"\n%s" % [moved, _said()]).is_greater(7.0)
	assert_str(_said()).contains("the Advance allowance is 6.0\".")


## Difficult Terrain cuts the drag to 6" while it runs, whichever figure is held, also with the limit off.
@warning_ignore("unused_parameter")
func test_the_forest_cuts_the_drag(who: String, limit: bool, test_parameters := [
		["hero", false], ["by_hero", false], ["lone", false], ["by_unit", false], ["hero", true]]) -> void:
	await _table("H", {"alone": who == "lone", "limit": limit, "forest": true})
	var moved := await _drag(who, 10.0, RUSH)
	assert_float(moved).override_failure_message("%.2f\"\n%s" % [moved, _said()]).is_between(3.0, 6.05)


## The Hero drawn alone, by a click or a rubber band: two drags share one allowance, Undo takes them back, End closes.
@warning_ignore("unused_parameter")
func test_the_hero_drawn_alone_shares_one_allowance(how: String, seat: String, test_parameters := [
		["grab", "H"], ["band", "H"], ["grab", "S"], ["grab", "G"]]) -> void:
	await _table(seat)
	var moved: float = await _drag("hero", 9.0) if how == "grab" else await _band_drag(9.0)
	assert_float(moved).override_failure_message("%.2f\"\n%s" % [moved, _said()]).is_less(6.05)
	_t.main._undo()
	assert_float(_x(_seer)).is_equal_approx(HERO_X, 0.1)
	assert_float(await _drag("hero", 4.0)).override_failure_message(_said()).is_equal_approx(4.0, 0.2)
	await _drag("hero", 4.0)
	assert_float(_x(_seer) - HERO_X).override_failure_message(_said()).is_less(6.05)
	await _end_closes()


@warning_ignore("unused_parameter")
func test_rush_and_charge(who: String, test_parameters := [["by_hero"], ["lone"]]) -> void:
	await _table("H", {"alone": who == "lone"})
	var over := await _drag(who, 15.0, RUSH)
	assert_float(over).override_failure_message("%.2f\"\n%s" % [over, _said()]).is_less(12.05)
	_t.main._undo()
	assert_float(await _drag(who, 11.0, RUSH)).override_failure_message(_said()).is_equal_approx(11.0, 0.3)
	_t.main._undo()
	_place(_foe.models[0], HERO_X + 8.0, 0.0)
	var charged := await _drag(who, 7.0, CoreActivation.CAP_CHARGE)
	assert_float(charged).override_failure_message("%.2f\"\n%s" % [charged, _said()]).is_greater(5.0)
	await _end_closes()


## The step a rule gives after the shot (3") holds a Hero drawn alone to the same inches.
@warning_ignore("unused_parameter")
func test_a_step_after_the_shot(who: String, test_parameters := [["hero"], ["lone"]]) -> void:
	await _table("H", {"alone": who == "lone", "rules": ["Hit & Run Shooter"], "foe_x": HERO_X + 10.0})
	_t.main.seed_tray_rng(1)
	await _t.shoot(_guard, _foe)
	assert_bool(CoreActivation.session_open(_guard.unit_id)).override_failure_message(_said()).is_true()
	var moved := await _drag("hero", 5.0)
	assert_float(moved).override_failure_message("%.2f\"\n%s" % [moved, _said()]).is_between(1.0, 3.05)
	_t.main._undo()
	assert_float(await _drag("hero", 2.0)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)


func test_the_other_sides_hero_goes_back_off_turn() -> void:
	await _table("H")
	var other: GameUnit = _t.main.opr_army_manager.get_all_game_units().filter(
		func(u: GameUnit) -> bool: return u.is_attached() and int(u.unit_properties.get("player_id", 0)) == 2)[0]
	var from := (other.models[0] as ModelInstance).node.global_position
	await _t.walk(other, -3.0, 0.0, ADVANCE)
	assert_float((other.models[0] as ModelInstance).node.global_position.distance_to(from) / INCH).override_failure_message(_said()).is_less(0.1)


## Below rules version 199 nothing changes: the Hero drawn alone is not checked on release.
func test_an_older_version_keeps_its_answer() -> void:
	await _table("H", {"epoch": AiActRecorder.EPOCH_199_MARK_GRANTS - 1, "foe_x": HERO_X + 6.0})
	assert_float(await _drag("hero", 6.0)).override_failure_message(_said()).is_greater(7.0)
	assert_str(_said()).not_contains("allowance")


## Joined movement by member (openspec joined-model-movement, task 1.3): Fast and Slow swapped between the Hero and his
## squad. Each model's ring, its own drag and its second pick-up say its own inches; one grab of all stops at the tightest.
const BY_MEMBER := 248
const FAST_HERO := [["Fast"], ["Slow"]]
const SLOW_HERO := [["Slow"], ["Fast"]]


func _ring(gu: GameUnit) -> String:
	return _t.ring(gu.models[0])


@warning_ignore("unused_parameter")
func test_each_ring_says_its_own_distance(own: Array, hero: int, squad: int, seat: String, test_parameters := [
		[FAST_HERO, 8, 4, "H"], [SLOW_HERO, 4, 8, "H"], [FAST_HERO, 8, 4, "G"]]) -> void:
	await _table(seat, {"epoch": BY_MEMBER, "own": own})
	assert_str(_ring(_seer)).contains("Advance %d\"" % hero)
	assert_str(_ring(_guard)).contains("Advance %d\"" % squad)


@warning_ignore("unused_parameter")
func test_one_model_goes_its_own_distance(own: Array, hero: int, squad: int, seat: String, test_parameters := [
		[FAST_HERO, 8, 4, "H"], [SLOW_HERO, 4, 8, "H"], [FAST_HERO, 8, 4, "G"]]) -> void:
	await _table(seat, {"epoch": BY_MEMBER, "own": own})
	var went := await _drag("hero", 10.0)
	assert_float(went).override_failure_message("%.2f\"\n%s" % [went, _said()]).is_between(hero - 0.3, hero + 0.05)
	assert_str(_ring(_seer)).contains("Advance 0\"")
	assert_str(_ring(_guard)).contains("Advance %d\"" % squad)
	_t.main._undo()
	var model: ModelInstance = _guard.models[0]
	var from := model.node.global_position
	await _t.walk(_guard, -10.0, 0.0, ADVANCE, [model])
	var far := model.node.global_position.distance_to(from) / INCH
	assert_float(far).override_failure_message("%.2f\"\n%s" % [far, _said()]).is_between(squad - 0.3, squad + 0.05)


@warning_ignore("unused_parameter")
func test_a_second_pick_up_has_the_rest(own: Array, seat: String, test_parameters := [[FAST_HERO, "H"], [FAST_HERO, "G"]]) -> void:
	await _table(seat, {"epoch": BY_MEMBER, "own": own})
	await _drag("hero", 2.0)
	await _drag("hero", 1.0)
	assert_str(_ring(_seer)).override_failure_message("%s at %.2f\"\n%s" % [_ring(_seer), _x(_seer) - HERO_X, _said()]).contains("Advance 5\"")
	assert_str(_ring(_guard)).contains("Advance 4\"")
	_t.main._undo()
	assert_str(_ring(_seer)).contains("Advance 6\"")
	# a move taken back cannot be made again (its proof is gone), so the rest stays
	_t.main._redo()
	await _t.runner.simulate_frames(5)
	assert_str(_ring(_seer)).contains("Advance 6\"")
	await _drag("hero", 9.0)
	assert_float(_x(_seer) - HERO_X).override_failure_message("%.2f\"\n%s" % [_x(_seer) - HERO_X, _said()]).is_between(7.7, 8.05)


@warning_ignore("unused_parameter")
func test_one_grab_of_all_stops_at_the_tightest(own: Array, seat: String, test_parameters := [
		[FAST_HERO, "H"], [SLOW_HERO, "H"], [FAST_HERO, "G"]]) -> void:
	await _table(seat, {"epoch": BY_MEMBER, "own": own})
	var went := await _drag("by_hero", 6.0)
	assert_float(went).override_failure_message("%.2f\"\n%s" % [went, _said()]).is_between(3.7, 4.05)
	_t.main._undo()
	assert_float(await _drag("by_unit", 6.0)).override_failure_message(_said()).is_between(3.7, 4.05)
	await _end_closes()


## Placed after a melee, the Hero's ring says what his unit's says: the move's own inches.
func test_after_a_melee_both_rings_say_the_moves_inches() -> void:
	await _table("H", {"epoch": BY_MEMBER, "own": FAST_HERO})
	CoreActivation.pick_post_melee(_t.main, _guard, [3.0])   # waits for the drag; not awaited
	await _t.runner.simulate_frames(3)
	var heros := _ring(_seer)
	assert_str(heros).contains("Advance 3\"")
	await _t.runner.simulate_frames(2)   # the ring just cleared still has its labels in this frame
	assert_str(_ring(_guard)).is_equal(heros)
	CoreActivation.replace_pick["out"].append("done")
	await _t.runner.simulate_frames(5)


## Before joined movement by member the squad's distance holds for every model, as it did.
func test_the_version_before_keeps_the_squads_distance() -> void:
	await _table("H", {"epoch": BY_MEMBER - 1, "own": FAST_HERO})
	var went := await _drag("hero", 10.0)
	assert_float(went).override_failure_message("%.2f\"\n%s" % [went, _said()]).is_between(3.7, 4.05)


## A roll at the activation start per member (openspec joined-model-movement, task 2.1, the table's half): the rule on the Hero
## alone lengthens his way and nobody else's.
const OWN_ROLLS := 249
const ROLLING_HERO := [["Wolfborn"], []]


func _heros_roll() -> float:
	var kept: Variant = (_guard.unit_properties.get("bounding_roll", {}) as Dictionary).get("in", {})
	return float((kept as Dictionary).get(_seer.unit_id, 0.0)) if kept is Dictionary else 0.0


@warning_ignore("unused_parameter")
func test_the_heros_own_roll_lengthens_his_way_alone(seat: String, test_parameters := [["H"], ["G"]]) -> void:
	await _table(seat, {"epoch": OWN_ROLLS, "faction": "wolf_brothers", "own": ROLLING_HERO})
	var more := _heros_roll()
	assert_float(more).override_failure_message(_said()).is_between(1.0, 3.0)   # D3
	assert_str(_ring(_seer)).contains("Advance %d\"" % (6 + more))
	assert_str(_ring(_guard)).contains("Advance 6\"")
	var went := await _drag("hero", 11.0)
	assert_float(went).override_failure_message("%.2f\"\n%s" % [went, _said()]).is_between(5.7 + more, 6.05 + more)
	_t.main._undo()
	assert_float(await _drag("by_hero", 10.0)).override_failure_message(_said()).is_between(5.7, 6.05)
	await _end_closes()


func test_the_version_before_rolls_nothing_for_the_hero() -> void:
	await _table("H", {"epoch": OWN_ROLLS - 1, "faction": "wolf_brothers", "own": ROLLING_HERO})
	assert_str(_ring(_seer)).contains("Advance 6\"")
	assert_str(_ring(_guard)).contains("Advance 6\"")
	var went := await _drag("hero", 11.0)
	assert_float(went).override_failure_message("%.2f\"\n%s" % [went, _said()]).is_between(5.7, 6.05)


## The automatic move asks what the computer's move asks: advance and rush as far as the one who goes least far, a charge each
## bearer's own band, and the preview ring the furthest of them. Two enemy models stand just past 12" of both.
@warning_ignore("unused_parameter")
func test_an_automatic_move_counts_each_bearers_own_roll(hero: bool, test_parameters := [[true], [false]]) -> void:
	await _table("H", {"epoch": OWN_ROLLS, "faction": "wolf_brothers", "own": ROLLING_HERO if hero else [[], ["Wolfborn"]], "foe_x": 1.7})
	var bearer := _seer if hero else _guard
	var other := _guard if hero else _seer
	var more := float((_guard.unit_properties["bounding_roll"]["in"] as Dictionary).get(bearer.unit_id, 0.0))
	assert_float(more).override_failure_message(_said()).is_between(1.0, 3.0)
	var sc: SoloController = _t.main.solo_controller
	var away: Vector3 = sc.unit_centre(_guard) + Vector3(0.0, 0.0, 30.0 * INCH)
	assert_float(float(sc.player_intent(_guard, AiDecision.Action.ADVANCE, null, away).get("band_in", 0.0))).is_equal(6.0)
	var charge: Dictionary = sc.player_intent(_guard, AiDecision.Action.CHARGE, _foe)
	var own: Dictionary = charge.get("charge_own", {})
	assert_float(float(own.get(bearer.unit_id, 0.0))).override_failure_message(str(charge.get("refused", own))).is_equal(12.0 + more)
	assert_float(float(own.get(other.unit_id, 0.0))).override_failure_message(str(charge.get("refused", own))).is_equal(12.0)
	await _t.main.solo_begin_auto(_guard, AiDecision.Action.CHARGE)
	var model := _guard.models[0] as ModelInstance
	var band := model.node.get_node(RangeRingController.SPELL_PREVIEW_NODE_NAME).find_children("*", "MeshInstance3D", true, false)
	var ring: float = ((band[0] as MeshInstance3D).mesh.get_aabb().size.x * 0.5 - SoloController.model_base_radius_m(model)) / INCH
	assert_float(ring).override_failure_message(_said()).is_equal_approx(12.0 + more, 0.05)
	_t.main._solo_end_targeting()
	await _end_closes()


## One question, one owner (`NmlCore.rolled_of`): ring and drag say what the drop check says, also for who is left.
@warning_ignore("unused_parameter")
func test_the_roll_stays_with_its_bearer_when_the_squad_falls(own: Array, test_parameters := [[ROLLING_HERO], [[[], ["Wolfborn"]]]]) -> void:
	await _table("H", {"epoch": OWN_ROLLS, "faction": "wolf_brothers", "own": own})
	var more := _heros_roll()
	await _t.main.core_activation_cancel(_guard)
	for m: ModelInstance in _guard.models:
		m.is_alive = false
		m.node.visible = false
	assert_bool(await _t.start(_guard)).override_failure_message(_said()).is_true()
	assert_str(_ring(_seer)).contains("Advance %d\"" % (6 + more))
	var went := await _drag("hero", 11.0)
	assert_float(went).override_failure_message("%.2f\"\n%s" % [went, _said()]).is_between(5.7 + more, 6.05 + more)


func test_a_hero_alone_before_the_roll_reads_a_low_roll_on_his_ring() -> void:
	await _table("H", {"epoch": OWN_ROLLS, "faction": "wolf_brothers", "own": ROLLING_HERO, "alone": true, "start": false})
	var die := RandomNumberGenerator.new()
	die.seed = 1
	while die.randi_range(1, 3) != 1:
		die.seed = die.seed + 1
	_t.main.solo_controller._rng.seed = die.seed
	assert_bool(await _t.start(_guard)).override_failure_message(_said()).is_true()
	assert_str(_ring(_seer)).contains("Advance 7\"")
	var went := await _drag("hero", 11.0)
	assert_float(went).override_failure_message("%.2f\"\n%s" % [went, _said()]).is_between(6.7, 7.05)


## A save from before the version holds one number: it is the squad's, the Hero gets nothing of it.
func test_a_number_kept_from_before_the_version_is_the_squads() -> void:
	await _table("H", {"epoch": OWN_ROLLS, "faction": "wolf_brothers", "own": [[], ["Wolfborn"]], "start": false})
	_guard.unit_properties["bounding_roll"] = {"round": _t.main.opr_army_manager.current_round, "in": 2.0, "rule": "Wolfborn"}
	assert_bool(await _t.start(_guard)).override_failure_message(_said()).is_true()
	assert_str(_ring(_guard)).contains("Advance 8\"")
	assert_str(_ring(_seer)).contains("Advance 6\"")
	assert_float(await _drag("hero", 11.0)).override_failure_message(_said()).is_between(5.7, 6.05)


func test_the_log_credits_the_bearer_alone() -> void:
	await _table("H", {"epoch": OWN_ROLLS, "faction": "wolf_brothers", "own": ROLLING_HERO})
	await _drag("squad", 3.0)
	assert_str(_said()).not_contains("move bands widened by Wolfborn")
	await _drag("hero", 3.0)
	assert_str(_said()).contains("move bands widened by Wolfborn")


## Below the version of the own rolls the squad's number holds for everybody, the drop allows it: the joined Hero's ring says it too.
func test_the_joined_heros_ring_shows_the_squads_roll(epoch: int, test_parameters := [[OWN_ROLLS - 1], [0]]) -> void:
	var o := {"faction": "wolf_brothers", "own": [[], ["Wolfborn"]]}
	if epoch > 0:
		o["epoch"] = epoch
	await _table("H", o)
	var more := float((_guard.unit_properties.get("bounding_roll", {}) as Dictionary).get("in", 0.0))
	assert_float(more).override_failure_message(_said()).is_greater(0.0)
	assert_str(_ring(_seer)).contains("Advance %d\"" % (6 + more))
	var went := await _drag("hero", 11.0)
	assert_float(went).override_failure_message("%.2f\"\n%s" % [went, _said()]).is_between(5.7 + more, 6.05 + more)


## .450: the ruler of a joined unit counts every dragged member with its own rules. A Flying anchor
## crosses the 2" slab bare while its walking Hero pays the climb.
func test_the_ruler_counts_every_dragged_member_of_a_joined_unit() -> void:
	await _table("H", {"epoch": BY_MEMBER, "own": [[], ["Flying"]], "limit": false})
	_spawn_2in_step(HERO_X + 3.0)
	await _t.runner.simulate_frames(3)
	var live: Dictionary = await _live_drag("by_unit", 5.0, ObjectManager.MovementCap.OFF)
	var anchor_x := float(live["x"])
	var hero_x := float(live["hero_x"])
	assert_float(anchor_x).override_failure_message("flying anchor went %.2f\", expected 5.0\"" % anchor_x).is_equal_approx(5.0, 0.1)
	assert_float(hero_x).override_failure_message("walking Hero went %.2f\", expected 5.0\"" % hero_x).is_equal_approx(5.0, 0.1)
	assert_str(str(live["hud"])).override_failure_message("ruler read '%s', expected the walking Hero's 7.0\" over the 2\" step" % live["hud"]) \
		.starts_with("7.0\"")
	assert_str(str(live["label"])).override_failure_message("ruler label read '%s'" % live["label"]).contains("2.0\" climb")


## .450 with Enforce Movement Limit on: the same walking Hero's climb lifts the whole formation's
## measured cost, so the strict cap stops the Flying anchor at 4" flat (6" priced).
func test_the_strict_cap_counts_every_dragged_member_of_a_joined_unit() -> void:
	await _table("H", {"epoch": BY_MEMBER, "own": [[], ["Flying"]]})
	_spawn_2in_step(HERO_X + 3.0)
	await _t.runner.simulate_frames(3)
	var live: Dictionary = await _live_drag("by_unit", 5.0, ADVANCE)
	var anchor_x := float(live["x"])
	assert_float(anchor_x).override_failure_message("flying anchor reached %.2f\"; the walking Hero's climb must stop the formation near 4.0\"" % anchor_x) \
		.is_between(3.7, 4.1)
	assert_str(str(live["hud"])).override_failure_message("HUD read '%s', expected '6.0/6.0\"'" % live["hud"]).starts_with("6.0/6.0\"")


## .452: outside an open activation the fallback Difficult check reads each dragged member's
## rules_unit: the squad's Flying for both below 248, each member's own rules from 248 on.
@warning_ignore("unused_parameter")
func test_outside_an_activation_the_fallback_reads_each_members_rules(epoch: int, hero_first: bool, test_parameters := [
		[247, false], [247, true], [248, false], [248, true]]) -> void:
	await _table("S", {"epoch": epoch, "forest": true})
	for m: ModelInstance in _seer.models + _guard.get_alive_models():
		_place(m, -30.0, 6.0)
	var ai_seer: GameUnit = _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool:
		return int(u.unit_properties.get("player_id", 0)) == 2 and u.is_attached())[0]
	var ai_guard: GameUnit = ai_seer.get_attached_to()
	_place(ai_seer.models[0], HERO_X, 0.0)
	for i in ai_guard.models.size():
		_place(ai_guard.models[i], HERO_X, 1.8 * (i + 1))
	ai_guard.unit_properties["special_rules"] = (ai_guard.unit_properties.get("special_rules", []) as Array) + ["Flying"]
	var held: Array = ([ai_seer.models[0]] + ai_guard.get_alive_models()) if hero_first \
		else (ai_guard.get_alive_models() + ai_seer.models)
	var anchor: Node3D = (held[0] as ModelInstance).node
	var from := anchor.global_position
	await _t.walk(ai_seer, 10.0, 0.0, RUSH, held)
	var went := Vector2(anchor.global_position.x - from.x, anchor.global_position.z - from.z).length() / INCH
	if epoch < BY_MEMBER:
		assert_float(went).override_failure_message("%s: the squad's Flying must waive the forest for everybody, went %.2f\"" % [
			"Hero first" if hero_first else "squad first", went]).is_between(9.7, 10.05)
	else:
		assert_float(went).override_failure_message("%s: the walking Hero must stop at the 6\" Difficult cap, went %.2f\"" % [
			"Hero first" if hero_first else "squad first", went]).is_between(5.7, 6.05)


## .450 finding 1: the Slow squad's own 4" allowance and the Fast Hero's own 6" priced way
## both fit a 4" Advance over the step: neither is priced against the other's allowance.
@warning_ignore("unused_parameter")
func test_each_joined_member_is_priced_against_its_own_allowance(anchor: String, test_parameters := [
		["by_unit"], ["by_hero"]]) -> void:
	await _table("H", {"epoch": BY_MEMBER, "own": FAST_HERO})
	_spawn_2in_step(HERO_X + 3.0)
	await _t.runner.simulate_frames(3)
	var live: Dictionary = await _live_drag(anchor, 4.0, ADVANCE)
	assert_float(float(live["x"])).override_failure_message("%s anchor went %.2f\", expected 4.0\"" % [anchor, live["x"]]) \
		.is_equal_approx(4.0, 0.1)
	assert_float(float(live["hero_dx"])).override_failure_message("%s Hero went %.2f\", expected 4.0\"" % [anchor, live["hero_dx"]]) \
		.is_equal_approx(4.0, 0.1)
	assert_str(str(live["hud"])).override_failure_message("%s live HUD read '%s', expected the Fast Hero's 6.0/8.0\"" % [anchor, live["hud"]]) \
		.starts_with('6.0/8.0"')
	var distances: Array = []
	var om: ObjectManager = _t.main.object_manager
	var cb := func(d: float, _f: Vector3, _to: Vector3) -> void: distances.append(d)
	om.distance_changed.connect(cb)
	var moved := await _drag(anchor, 4.0, ADVANCE)
	om.distance_changed.disconnect(cb)
	assert_float(moved).override_failure_message("%s release anchor went %.2f\"" % [anchor, moved]).is_equal_approx(4.0, 0.1)
	assert_float(_x(_seer) - HERO_X).override_failure_message("%s release Hero went %.2f\"" % [anchor, _x(_seer) - HERO_X]) \
		.is_equal_approx(4.0, 0.1)
	assert_float(float(distances.back())).override_failure_message("%s release readout read %.2f\", expected the Fast Hero's 6.0\"" % [
		anchor, distances.back()]).is_equal_approx(6.0, 0.15)


## .450 finding 2: in free play the Flying squad's earlier 2" and the fresh walking Hero's
## new 5" each add up to 5" of their own 6": the readout is 5.0/6.0", not 7/6, and release agrees.
@warning_ignore("unused_parameter")
func test_free_play_pairs_each_previous_walk_with_its_own_stroke(anchor: String, test_parameters := [
		["by_unit"], ["by_hero"]]) -> void:
	await _table("S", {"limit": false, "start": false})
	for m: ModelInstance in _seer.models + _guard.get_alive_models():
		_place(m, -30.0, 6.0)
	var ai_seer: GameUnit = _t.main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool:
		return int(u.unit_properties.get("player_id", 0)) == 2 and u.is_attached())[0]
	var ai_guard: GameUnit = ai_seer.get_attached_to()
	_place(ai_seer.models[0], HERO_X, 0.0)
	for i in ai_guard.models.size():
		_place(ai_guard.models[i], HERO_X, 1.8 * (i + 1))
	ai_guard.unit_properties["special_rules"] = (ai_guard.unit_properties.get("special_rules", []) as Array) + ["Flying"]
	_spawn_2in_step(HERO_X + 1.0)
	await _t.runner.simulate_frames(3)
	await _drag_held(ai_guard.get_alive_models(), 2.0, ADVANCE)
	var hero_node: Node3D = (ai_seer.models[0] as ModelInstance).node
	var held: Array = (ai_seer.models + ai_guard.get_alive_models()) if anchor == "by_hero" \
		else (ai_guard.get_alive_models() + ai_seer.models)
	var live: Dictionary = await _live_held(held, 3.0, ADVANCE, hero_node)
	assert_float(float(live["x"])).override_failure_message("%s anchor went %.2f\", expected 3.0\"" % [anchor, live["x"]]) \
		.is_equal_approx(3.0, 0.1)
	assert_float(float(live["hero_dx"])).override_failure_message("%s Hero went %.2f\", expected 3.0\"" % [anchor, live["hero_dx"]]) \
		.is_equal_approx(3.0, 0.1)
	assert_str(str(live["hud"])).override_failure_message("%s HUD read '%s', expected 5.0/6.0\"" % [anchor, live["hud"]]) \
		.starts_with('5.0/6.0"')
	var distances: Array = []
	var om: ObjectManager = _t.main.object_manager
	var cb := func(d: float, _f: Vector3, _to: Vector3) -> void: distances.append(d)
	om.distance_changed.connect(cb)
	var anchor_from: Vector3 = (held[0] as ModelInstance).node.global_position
	var hero_from := hero_node.global_position
	await _drag_held(held, 3.0, ADVANCE)
	om.distance_changed.disconnect(cb)
	assert_float(Vector2((held[0] as ModelInstance).node.global_position.x - anchor_from.x,
		(held[0] as ModelInstance).node.global_position.z - anchor_from.z).length() / INCH) \
		.override_failure_message("%s released anchor did not go 3.0\"" % anchor).is_equal_approx(3.0, 0.1)
	assert_float(Vector2(hero_node.global_position.x - hero_from.x, hero_node.global_position.z - hero_from.z).length() / INCH) \
		.override_failure_message("%s released Hero did not go 3.0\"" % anchor).is_equal_approx(3.0, 0.1)
	assert_float(float(distances.back())).override_failure_message("%s release readout read %.2f\", expected 5.0\"" % [
		anchor, distances.back()]).is_equal_approx(5.0, 0.15)


## .450 finding 3: below 248 the squad's Flying rules hold for both members, so the walking Hero
## crosses the 2" step uncharged; from 248 his own rules charge him the 6" strict cap.
@warning_ignore("unused_parameter")
func test_joined_rules_unit_follows_the_epoch(epoch: int, anchor: String, test_parameters := [
		[247, "by_unit"], [247, "by_hero"], [248, "by_unit"], [248, "by_hero"]]) -> void:
	await _table("H", {"epoch": epoch, "own": [[], ["Flying"]]})
	_spawn_2in_step(HERO_X + 3.0)
	await _t.runner.simulate_frames(3)
	var live: Dictionary = await _live_drag(anchor, 5.0, ADVANCE)
	if epoch < BY_MEMBER:
		assert_float(float(live["x"])).override_failure_message("%s epoch 247 anchor went %.2f\", expected 5.0\"" % [anchor, live["x"]]) \
			.is_equal_approx(5.0, 0.1)
		assert_float(float(live["hero_dx"])).override_failure_message("%s epoch 247 Hero went %.2f\", expected 5.0\"" % [anchor, live["hero_dx"]]) \
			.is_equal_approx(5.0, 0.1)
		assert_str(str(live["hud"])).starts_with('5.0/6.0"')
	else:
		assert_float(float(live["x"])).override_failure_message("%s epoch 248 anchor went %.2f\", expected the 6\" cap at 4.0\"" % [anchor, live["x"]]) \
			.is_between(3.7, 4.1)
		assert_float(float(live["hero_dx"])).override_failure_message("%s epoch 248 Hero went %.2f\", expected the 6\" cap at 4.0\"" % [anchor, live["hero_dx"]]) \
			.is_between(3.7, 4.1)
		assert_str(str(live["hud"])).starts_with('6.0/6.0"')
	var held := _held(anchor)
	var hero_node: Node3D = (_seer.models[0] as ModelInstance).node
	var hero_from := hero_node.global_position
	var moved := await _drag(anchor, 5.0, ADVANCE)
	if epoch < BY_MEMBER:
		assert_float(moved).override_failure_message("%s epoch 247 release anchor went %.2f\"" % [anchor, moved]).is_equal_approx(5.0, 0.1)
		assert_float(Vector2(hero_node.global_position.x - hero_from.x, hero_node.global_position.z - hero_from.z).length() / INCH) \
			.override_failure_message("%s epoch 247 release Hero did not go 5.0\"" % anchor).is_equal_approx(5.0, 0.1)
	else:
		assert_float(moved).override_failure_message("%s epoch 248 release anchor went %.2f\"" % [anchor, moved]).is_between(3.7, 4.1)
		assert_float(Vector2(hero_node.global_position.x - hero_from.x, hero_node.global_position.z - hero_from.z).length() / INCH) \
			.override_failure_message("%s epoch 248 release Hero was not held at 4.0\"" % anchor).is_between(3.7, 4.1)


## .450 finding 4: only the non-anchor model is nudged by separation on release; the readout
## must come from the model paths already built for the drop, not the anchor's endpoint alone.
@warning_ignore("unused_parameter")
func test_the_release_distance_comes_from_each_members_settled_path(anchor: String, test_parameters := [
		["by_unit"], ["by_hero"]]) -> void:
	await _table("H")
	var held := _held(anchor)
	var hero_node: Node3D = (_seer.models[0] as ModelInstance).node
	var obstacle: ModelInstance = _foe.models[0]
	_place(obstacle, HERO_X + 1.6, 0.0 if anchor == "by_unit" else 1.8)
	await _t.runner.simulate_frames(2)
	var distances: Array = []
	var dropped: Array = []
	var om: ObjectManager = _t.main.object_manager
	var cb_d := func(d: float, _f: Vector3, _to: Vector3) -> void: distances.append(d)
	var cb_s := func(moves: Array) -> void: dropped.append(moves)
	om.distance_changed.connect(cb_d)
	om.selection_dropped.connect(cb_s)
	var anchor_from: Vector3 = (held[0] as ModelInstance).node.global_position
	await _t.walk(_seer, 2.0, 0.0, ADVANCE, held)
	om.distance_changed.disconnect(cb_d)
	om.selection_dropped.disconnect(cb_s)
	var anchor_went := Vector2((held[0] as ModelInstance).node.global_position.x - anchor_from.x,
		(held[0] as ModelInstance).node.global_position.z - anchor_from.z).length() / INCH
	assert_float(anchor_went).override_failure_message("%s anchor went %.2f\", expected 2.0\"" % [anchor, anchor_went]) \
		.is_equal_approx(2.0, 0.05)
	var max_arc := 0.0
	for mv: Dictionary in dropped.back():
		max_arc = maxf(max_arc, float(mv.get("arc_in", 0.0)))
	var final_distance := float(distances.back())
	assert_float(max_arc).override_failure_message("%s settled paths held no leg beyond the anchor's 2.0\" (max %.2f\")" % [
		anchor, max_arc]).is_greater(2.05)
	assert_float(final_distance).override_failure_message("%s release readout read %.2f\", recorded max arc was %.2f\"" % [
		anchor, final_distance, max_arc]).is_equal_approx(max_arc, 0.05)


## .450 finding 5: two obstacles on two lanes; the nearer (5" step at 2") limits the common way.
## The reason must come from that cut, whichever selected member is first.
@warning_ignore("unused_parameter")
func test_the_reason_belongs_to_the_limiting_obstacle(hero_first: bool, test_parameters := [[true], [false]]) -> void:
	await _table("H")
	_spawn_step(HERO_X + 5.0, 0.0, 4.0)
	_spawn_step(HERO_X + 2.0, 2.4, 5.0)
	await _t.runner.simulate_frames(3)
	var hero_model: ModelInstance = _seer.models[0]
	var guard_model: ModelInstance = _guard.models[0]
	var held: Array = [hero_model, guard_model] if hero_first else [guard_model, hero_model]
	var live: Dictionary = await _live_held(held, 8.0, ADVANCE)
	assert_float(float(live["x"])).override_failure_message("%s anchor went %.2f\", expected the nearer obstacle at 2.0\"" % [
		"Hero first" if hero_first else "squad first", live["x"]]).is_between(1.7, 2.1)
	assert_str(str(live["hud"])).override_failure_message("%s HUD read '%s', expected the nearer 5\" step's reason" % [
		"Hero first" if hero_first else "squad first", live["hud"]]).contains('5.0" step')
	assert_str(str(live["hud"])).override_failure_message("%s HUD read '%s', expected the 4\" step's reason to lose" % [
		"Hero first" if hero_first else "squad first", live["hud"]]).not_contains('4.0" step')
## A cast hands the core the Hero who stood still as well. A flying squad with a plain Hero under an enemy's lent Difficult
## Terrain: the squad walks 4" out and 4" back while he stands. The whole placement is held to 6", and the cast's is too.
func test_the_casts_placement_is_held_like_the_whole_one_when_the_hero_stood() -> void:
	await _table("S", {"own": [[], ["Flying"]], "epoch": 248, "start": false})
	var effect := CoreActivation.cast_effect_of("Aura of Pestilence", {"kind": "utility"}, 248)
	_guard.unit_properties["spell_records"] = [CoreActivation.rules_core().spell_record(
		SpellsRegistry.effect_fields("Aura of Pestilence", effect), false, false, 248)]
	assert_bool(await _t.start(_guard)).override_failure_message(_said()).is_true()
	var h := CoreActivation.capture(_t.main)
	var at: Array = _guard.get_alive_models().map(func(m: ModelInstance) -> Vector3: return _t.main.object_manager.resting_position(m.node))
	var trails: Array = at.map(func(p: Vector3) -> PackedVector2Array:
		return PackedVector2Array([Vector2(p.x, p.z), Vector2(p.x + 4.0 * INCH, p.z), Vector2(p.x, p.z)]))
	var walked := {"t": "placed", "positions": at, "trails": trails}
	var whole := walked.duplicate(true)
	for m: ModelInstance in _seer.get_alive_models():
		whole.positions.append(_t.main.object_manager.resting_position(m.node))
		whole.trails.append(PackedVector2Array())
	var core: Object = _t.main.solo_controller._core_node_ready()
	var cast: Array = CoreActivation._cast_placed(_t.main, _guard, {"transcript": [walked]})
	for row: Dictionary in [whole] + cast:
		var r: Dictionary = core.check_move(h, _guard.unit_id, {"mode": AiDecision.Action.RUSH,
			"positions": PackedVector3Array(row.positions), "trails": row.trails}, true)
		assert_bool(bool(r.get("ok", false))).override_failure_message("%d models: %s\n%s" % [row.positions.size(), r, _said()]).is_false()
		assert_str(str(r.get("reason", ""))).contains("Difficult")
	core.release(h)
	# who walked nothing sends no placement: the unit keeps its Hold
	assert_array(CoreActivation._cast_placed(_t.main, _guard, {"transcript": []})).is_empty()
