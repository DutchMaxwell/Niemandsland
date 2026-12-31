extends GdUnitTestSuite
## A move taken back with Ctrl+Z is undone for the rules core too: a cast, a shot and the End after the take-back are
## measured from where the model stands, not from the spot the take-back undid. After two drops one take-back keeps the
## first drop, and the undone unit may move again. GF Core Rules 3.6.1, Caster and shooting range.
## Real: the main scene, the card's Activate, the real drag, main._undo(), the table's cast, shot and End.

const INCH := 0.0254
const SPELL := ["orc_marauders", "Death Bolt"]
const DANGEROUS_TEST := "Seer takes one Dangerous terrain test for the whole unit"   # counted from the beginning of the line

var _t: SkirmishTable
var _seer: GameUnit
var _foe: GameUnit
var _hero: GameUnit
var _enforced: bool


func before_test() -> void:
	_enforced = GraphicsSettings.enforce_movement_limit


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _enforced
	if _t != null:
		_t.teardown()
	_t = null


## `seat`: "S" solo, "H" hot-seat, "G" online as the guest. The lone caster at -10", the foe at `foe_x`.
func _setup(seat: String, foe_x: float, enforce := true, weapon: Dictionary = {}, rules: Array = ["Caster(3)"],
		with_hero := false, caster_models := 1, caster_tough := 3, faction := "orc_marauders",
		start := true) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "G":
		_t.net.is_host = false
	GraphicsSettings.enforce_movement_limit = enforce
	_seer = _t.unit("gf", 1, "Seer", caster_models, caster_tough, -10.0, 0.0, weapon, rules)
	_foe = _t.unit("gf", 2, "Foe", 1, 12, foe_x, 0.0)
	_hero = null
	if with_hero:
		_hero = _t.unit("gf", 1, "Hero", 1, 3, -10.0, 2.0)
		EquipmentDistributor.attach_hero_to_unit(_hero, _seer)
	_seer.unit_properties["faction_folder"] = faction
	_seer.casts_current = int(SpellsRegistry.entry_for("gf", SPELL[0], SPELL[1])["threshold"])   # none left to boost with
	if start:
		assert_bool(await _t.start(_seer)).is_true()


func _x(gu: GameUnit) -> float:
	return (gu.models[0] as ModelInstance).node.global_position.x / INCH


func _gap(gu: GameUnit, other: GameUnit) -> float:
	var a: Vector3 = (gu.models[0] as ModelInstance).node.global_position
	var b: Vector3 = (other.models[0] as ModelInstance).node.global_position
	var ra: float = SoloController.model_base_radius_m(gu.models[0])
	var rb: float = SoloController.model_base_radius_m(other.models[0])
	return (Vector2(a.x - b.x, a.z - b.z).length() - ra - rb) / INCH


## The edge gap the caster would have with the foe if it stood at `x_in` (no terrain, same row).
func _gap_at(x_in: float) -> float:
	var r: float = SoloController.model_base_radius_m(_seer.models[0]) + SoloController.model_base_radius_m(_foe.models[0])
	return (absf(x_in - _x(_foe)) * INCH - r) / INCH


func _said() -> String:
	return "\n".join(_t.lines)


## A real drag of `dx` inches along x under Advance; the drop stands.
func _drag(dx: float) -> void:
	var from := _x(_seer)
	await _t.walk(_seer, dx, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float(_x(_seer) - from).override_failure_message(_said()).is_equal_approx(dx, 0.2)


## Drag 3" away, Ctrl+Z, cast: the model stands 3.74" from the foe (inside half of Death Bolt's 12" range), the undone
## spot 6.74" away (over half: Pierce adds AP+1). The cast is measured from where the model stands.
@warning_ignore("unused_parameter")
func test_a_cast_after_ctrl_z_is_measured_from_where_the_model_stands(seat: String, enforce: bool, test_parameters := [
		["S", true], ["H", true], ["G", true], ["H", false]]) -> void:
	await _setup(seat, -5.0, enforce)
	await _drag(-3.0)   # -10 -> -13: edge gap 3.74" -> 6.74"
	_t.main._undo()
	assert_float(_x(_seer)).override_failure_message("Ctrl+Z puts the model back").is_equal_approx(-10.0, 0.1)
	_t.main.seed_tray_rng(7)
	await SoloHarness.cast(_t.main, _seer, SpellsRegistry.entry_for("gf", SPELL[0], SPELL[1]), [_foe], _seer)
	var msg := "model at x %.1f\" (gap %.2f\"); undone spot x -13.0\" (gap %.2f\"); log:\n%s" % [
		_x(_seer), _gap(_seer, _foe), _gap_at(-13.0), _said()]
	assert_str(_said()).override_failure_message(msg).contains("Death Bolt: cast roll 6 vs 4+")
	assert_str(_said()).override_failure_message("the cast measured from the undone spot: " + msg).not_contains("over half range")


## Drag 3" away, Ctrl+Z, shot: the model stands 10.24" from the foe (inside a 12" Carbine), the undone spot 13.24" away
## (out of range). The shot is checked and fired from where the model stands.
@warning_ignore("unused_parameter")
func test_a_shot_after_ctrl_z_is_measured_from_where_the_model_stands(seat: String, test_parameters := [
		["S"], ["H"], ["G"]]) -> void:
	await _setup(seat, 1.5, true, {"name": "Carbine", "range_in": 12, "attacks": 6, "count": 1, "rules": []}, [])
	await _drag(-3.0)   # -10 -> -13: edge gap 10.24" -> 13.24"
	_t.main._undo()
	assert_float(_x(_seer)).override_failure_message("Ctrl+Z puts the model back").is_equal_approx(-10.0, 0.1)
	_t.main.seed_tray_rng(7)
	var msg := "model at x %.1f\" (gap %.2f\"); undone spot x -13.0\" (gap %.2f\"); log:\n%s" % [
		_x(_seer), _gap(_seer, _foe), _gap_at(-13.0), _said()]
	assert_bool(CoreActivation.shoot_verdict(_t.main, _seer, _foe)["ok"]).override_failure_message(msg).is_true()
	await _t.shoot(_seer, _foe)
	assert_int(_t.count("Seer fires Carbine at Foe")).override_failure_message(msg).is_equal(1)


## Drag 3" away, Ctrl+Z, End: the unit stands where Ctrl+Z put it, is a Hold again (no move stamp, the core's own
## answer) and its activation is spent.
@warning_ignore("unused_parameter")
func test_end_after_ctrl_z_leaves_the_unit_where_it_stands_and_a_hold(seat: String, test_parameters := [
		["S"], ["H"], ["G"]]) -> void:
	await _setup(seat, 20.0, true, {}, [])
	await _drag(-3.0)
	_t.main._undo()
	assert_float(_x(_seer)).override_failure_message("Ctrl+Z puts the model back").is_equal_approx(-10.0, 0.1)
	assert_bool(_seer.unit_properties.has("moved_round")).override_failure_message("Ctrl+Z restores the move stamp").is_false()
	await _t.end(_seer)
	var msg := "model at x %.1f\" (undone spot x -13.0\"); moved_round %s, act_moved_round %s; held %s; log:\n%s" % [
		_x(_seer), str(_seer.unit_properties.get("moved_round", "-")),
		str(_seer.unit_properties.get("act_moved_round", "-")), str(SoloHarness.unit_held(_t.main, _seer)), _said()]
	assert_str(_said()).override_failure_message(msg).contains("Seer activated")
	if seat != "S":
		assert_bool(_seer.is_activated).override_failure_message(msg).is_true()
	assert_float(_x(_seer)).override_failure_message("the End put the model back on the undone spot: " + msg).is_equal_approx(-10.0, 0.1)
	assert_bool(SoloHarness.unit_held(_t.main, _seer)).override_failure_message("the End treats the unit as advanced: " + msg).is_true()
	assert_bool(_seer.unit_properties.has("moved_round")).override_failure_message(msg).is_false()


## After Ctrl+Z the unit may still move: a second drag under the same activation stands.
@warning_ignore("unused_parameter")
func test_after_ctrl_z_the_unit_may_move_again(seat: String, test_parameters := [
		["S"], ["H"], ["G"]]) -> void:
	await _setup(seat, 20.0, true, {}, [])
	await _drag(-3.0)
	_t.main._undo()
	await _drag(2.0)   # -10 -> -8
	assert_float(_x(_seer)).override_failure_message(_said()).is_equal_approx(-8.0, 0.2)


## Two drops, one Ctrl+Z: the model stands at the first drop's spot and the cast is measured from there. Two foe spots
## (Death Bolt half range: 6" edge gap) make the one after the promise red on main (stale second drop) and the one
## after the start red if the placement were simply dropped instead of kept.
@warning_ignore("unused_parameter")
func test_two_drops_one_ctrl_z_keeps_the_first_drop(seat: String, foe_x: float, test_parameters := [
		["S", -14.0], ["H", -14.0], ["G", -14.0], ["S", -2.0], ["H", -2.0], ["G", -2.0]]) -> void:
	await _setup(seat, foe_x, true)
	await _drag(2.0)   # drop 1: -10 -> -8
	await _drag(2.0)   # drop 2: -8 -> -6
	_t.main._undo()    # back to the first drop's spot, -8
	assert_float(_x(_seer)).override_failure_message("Ctrl+Z undoes only the second drop").is_equal_approx(-8.0, 0.1)
	_t.main.seed_tray_rng(7)
	await SoloHarness.cast(_t.main, _seer, SpellsRegistry.entry_for("gf", SPELL[0], SPELL[1]), [_foe], _seer)
	var msg := "model at x %.1f\" (gap %.2f\"); start x -10.0\" (gap %.2f\"); first drop x -8.0\" (gap %.2f\"); second drop x -6.0\" (gap %.2f\"); log:\n%s" % [
		_x(_seer), _gap(_seer, _foe), _gap_at(-10.0), _gap_at(-8.0), _gap_at(-6.0), _said()]
	assert_str(_said()).override_failure_message(msg).contains("Death Bolt: cast roll 6 vs 4+")
	assert_str(_said()).override_failure_message(msg).not_contains("over half range")


## A joined Hero dragged alone and taken back leaves the host's earlier drop standing: the cast is measured from the
## host's spot, not from its start. The hero-only drop writes no host row and its take-back must not erase one.
func test_a_joined_hero_alone_taken_back_keeps_the_host_drop() -> void:
	await _setup("H", -2.0, true, {}, ["Caster(3)"], true)
	await _t.walk(_seer, 2.0, 0.0, CoreActivation.CAP_ADVANCE)   # host -10 -> -8: row drop 1
	await _t.walk(_hero, -3.0, 0.0, CoreActivation.CAP_ADVANCE)  # hero -10 -> -13: no host row
	_t.main._undo()   # only the hero's drop is taken back
	assert_float(_x(_seer)).override_failure_message("the host's drop stands").is_equal_approx(-8.0, 0.1)
	assert_float(_x(_hero)).override_failure_message("Ctrl+Z puts the hero back").is_equal_approx(-10.0, 0.1)
	_t.main.seed_tray_rng(7)
	await SoloHarness.cast(_t.main, _seer, SpellsRegistry.entry_for("gf", SPELL[0], SPELL[1]), [_foe], _seer)
	var msg := "host at x %.1f\", hero at x %.1f\"; log:\n%s" % [_x(_seer), _x(_hero), _said()]
	assert_str(_said()).override_failure_message(msg).contains("Death Bolt: cast roll 6 vs 4+")
	assert_str(_said()).override_failure_message("the cast measured from the host start: " + msg).not_contains("over half range")


## A whole unit (host and joined Hero) dragged together is taken back by one Ctrl+Z, and the stale placement is gone:
## the cast is measured from where the unit stands again.
func test_a_whole_unit_with_a_hero_is_taken_back_by_one_ctrl_z() -> void:
	await _setup("H", -5.0, true, {}, ["Caster(3)"], true)
	await _t.walk(_seer, -3.0, 0.0, CoreActivation.CAP_ADVANCE, _seer.models + _hero.models)
	assert_float(_x(_seer)).override_failure_message("the host moved").is_equal_approx(-13.0, 0.2)
	assert_float(_x(_hero)).override_failure_message("the hero moved").is_equal_approx(-13.0, 0.2)
	_t.main._undo()
	assert_float(_x(_seer)).override_failure_message("Ctrl+Z puts the host back").is_equal_approx(-10.0, 0.1)
	assert_float(_x(_hero)).override_failure_message("the same Ctrl+Z puts the hero back").is_equal_approx(-10.0, 0.1)
	_t.main.seed_tray_rng(7)
	await SoloHarness.cast(_t.main, _seer, SpellsRegistry.entry_for("gf", SPELL[0], SPELL[1]), [_foe], _seer)
	var msg := "host at x %.1f\", hero at x %.1f\"; log:\n%s" % [_x(_seer), _x(_hero), _said()]
	assert_str(_said()).override_failure_message(msg).contains("Death Bolt: cast roll 6 vs 4+")
	assert_str(_said()).override_failure_message("the cast measured from the undone spot: " + msg).not_contains("over half range")


## A charge started after a take-back uses the unit's restored pose, not the spot of the undone drop. The restored
## unit is already within the 1 in engagement distance of the foe, so a stale placement away from it would refuse.
func test_a_charge_started_after_a_take_back_uses_the_restored_pose() -> void:
	var blade := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
	await _setup("S", -8.0, true, blade, [])
	await _drag(-3.0)   # host -10 -> -13: stale row 3.74 in from the foe
	_t.main._undo()
	assert_float(_x(_seer)).override_failure_message("Ctrl+Z puts the model back").is_equal_approx(-10.0, 0.1)
	_t.main.seed_tray_rng(7)
	SoloHarness.human_charge(_t.main, _seer, _foe, false)
	var until := Time.get_ticks_msec() + 20000
	while _said().find("Seer activated") < 0 and _said().find("move at least one model into base contact") < 0 and Time.get_ticks_msec() < until:
		await get_tree().process_frame
	var msg := "model at x %.1f\"; log:\n%s" % [_x(_seer), _said()]
	assert_str(_said()).override_failure_message(msg).contains("Seer charges Foe")
	assert_str(_said()).override_failure_message("the charge used the undone spot: " + msg).not_contains("move at least one model into base contact")

## A model lost to a cast after the first drop is gone from the stored earlier row too: one Ctrl+Z after the
## cast must not restore a placement with a dead model's slot. Power Surge's Hazardous hit removes one of the three
## models, and both the live row and the earlier drop kept for take-back shrink to the survivors.
func test_a_cast_loss_after_a_drop_prunes_the_stored_earlier_row() -> void:
	var spell: Dictionary = SpellsRegistry.entry_for("gf", "ratmen_clans", "Power Surge")
	await _setup("S", 5.0, true, {}, ["Caster(3)"], false, 3, 1, "ratmen_clans")
	_seer.casts_current = int(spell["threshold"])
	await _drag(2.0)   # drop 1: three models -10 -> -8
	await _drag(2.0)   # drop 2: three models -8 -> -6
	var s: Dictionary = CoreActivation._sessions[_seer.unit_id]
	var drops: Array = s.get("drops", [])
	assert_int(drops.size()).override_failure_message("two drops are stored").is_equal(2)
	var row_index := -1
	for entry in drops:
		if (entry as Dictionary).get("row") is Dictionary:
			row_index = drops.find(entry)
	assert_int(row_index).override_failure_message("the earlier drop row is kept").is_greater_equal(0)
	var earlier: Dictionary = drops[row_index]["row"]
	assert_int((earlier["positions"] as Array).size()).override_failure_message("the earlier row has all models before the cast").is_equal(3)
	_t.main.seed_tray_rng(1)   # passes Power Surge 1+ and rolls one Hazardous casualty
	await SoloHarness.cast(_t.main, _seer, spell, [_foe], _seer)
	var msg := "alive %d; transcript %s; drops %s; log:\n%s" % [
		_seer.get_alive_count(), str(s["transcript"]), str(drops), _said()]
	assert_int(_seer.get_alive_count()).override_failure_message(msg).is_equal(2)
	var placed: Array = (s["transcript"] as Array).filter(func(e: Dictionary) -> bool: return str(e["t"]) == "placed")
	assert_int(placed.size()).override_failure_message(msg).is_equal(1)
	assert_int(((placed[0] as Dictionary)["positions"] as Array).size()).override_failure_message("the live row is pruned: " + msg).is_equal(2)
	earlier = drops[row_index]["row"]
	assert_int((earlier["positions"] as Array).size()).override_failure_message("the stored earlier row is pruned: " + msg).is_equal(2)
	assert_int((earlier["trails"] as Array).size()).override_failure_message("the stored earlier trails are pruned: " + msg).is_equal(2)

## GF Core Rules v3.6.1 p. 2, Hero: the joined Hero's card opens the activation of its unit. The Hero alone is dragged through
## Dangerous terrain: the drop that stands rolls the unit's terrain test at End, the one Ctrl+Z took back rolls none.
func test_a_hero_started_from_its_card_takes_back_its_drop_before_end(taken_back: bool, test_parameters := [[true], [false]]) -> void:
	await _setup("S", 20.0, true, {}, [], true, 1, 3, "orc_marauders", false)
	# Before the start, the core takes the board in with the activation. The 3" cell is where the drag ends, not where the Hero
	# starts: a unit that activates in Dangerous terrain rolls in any case.
	var o: Node3D = _t.main.terrain_overlay
	o.grid_cells[o.world_to_cell(Vector3(-13.0 * INCH, 0, 2.0 * INCH))] = TerrainRules.TerrainType.DANGEROUS
	await _t.main.radial_menu_controller.card_start_activation(_hero)
	assert_bool(CoreActivation.session_open(_seer.unit_id)).override_failure_message("the unit's session is open").is_true()
	assert_bool(CoreActivation.session_open(_hero.unit_id)).override_failure_message("the Hero has none of its own").is_false()
	await _t.walk(_hero, -3.0, 0.0, CoreActivation.CAP_ADVANCE)
	assert_float(_x(_hero)).override_failure_message("the hero moved into the Dangerous cell").is_equal_approx(-13.0, 0.2)
	if taken_back:
		_t.main._undo()
		assert_float(_x(_hero)).override_failure_message("Ctrl+Z puts the hero back").is_equal_approx(-10.0, 0.1)
	await _t.end(_hero)
	var msg := "hero at x %.1f\"; log:\n%s" % [_x(_hero), _said()]
	assert_int(_t.count(DANGEROUS_TEST)).override_failure_message(msg).is_equal(0 if taken_back else 1)
	assert_str(_said()).override_failure_message(msg).contains("Seer activated")
	assert_float(_x(_hero)).override_failure_message("the End moved the hero: " + msg).is_equal_approx(-10.0 if taken_back else -13.0, 0.2)


## A Teleport landing chosen after a walk is measured from that walk. Taking the walk back with Ctrl+Z must drop the
## landing with it; otherwise the shot reads the old landing again and moves the unit there. Covers a solo, hot-seat
## and guest table, and the same path when the joined Hero's card opens the activation.
@warning_ignore("unused_parameter")
func test_a_walk_taken_back_while_picking_a_target_drops_its_teleport_landing(seat: String, hero_first: bool,
		test_parameters := [["S", false], ["H", false], ["G", false], ["S", true]]) -> void:
	await _setup_teleport(seat, 6.0, hero_first)
	await _t.walk(_seer, 3.0, 0.0, CoreActivation.CAP_ADVANCE,
		_seer.models + _hero.models if _hero != null else [])
	assert_float(_x(_seer)).override_failure_message(_said()).is_equal_approx(-7.0, 0.2)
	var s: Dictionary = CoreActivation._sessions[_seer.unit_id]
	_pick_landing_at.call_deferred(Vector3((_x(_seer) + 2.7) * INCH, 0.0, 0.0))
	await _t.main.solo_begin_targeting(_seer, false)
	await _t.runner.simulate_frames(2)
	assert_bool(_t.main.has_node("TeleportLanding")).override_failure_message("the landing ghost is gone").is_false()
	assert_bool(s.has("landing")).override_failure_message("the walk-dependent landing was recorded").is_true()
	_t.main._undo()
	assert_float(_x(_seer)).override_failure_message("Ctrl+Z puts the unit back at its start").is_equal_approx(-10.0, 0.1)
	if _hero != null:
		assert_float(_x(_hero)).override_failure_message("Ctrl+Z puts the joined Hero back too").is_equal_approx(-10.0, 0.1)
	assert_bool(s.has("landing")).override_failure_message("the taken-back walk left its dependent landing behind").is_false()
	await _t.prepare_pick(_foe)
	assert_bool(await SoloHarness.click_target(_t.main, _foe)).override_failure_message("the target click reached the picker").is_true()
	await _t.runner.simulate_frames(4)
	var msg := "unit at x %.1f\"; landing %s; log:\n%s" % [_x(_seer), str(s.get("landing", "none")), _said()]
	assert_int(_t.count("Seer fires Carbine at Foe")).override_failure_message("the shot read the stale landing again: " + msg).is_equal(0)
	assert_float(_x(_seer)).override_failure_message("the shot placed the unit on the stale landing: " + msg).is_equal_approx(-10.0, 0.1)


func _setup_teleport(seat: String, foe_x: float, hero_first: bool) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "G":
		_t.net.is_host = false
	GraphicsSettings.enforce_movement_limit = true
	var gun := {"name": "Carbine", "range_in": 12, "attacks": 1, "count": 1, "rules": []}
	_seer = _t.unit("gf", 1, "Seer", 1, 3, -10.0, 0.0, gun, ["Teleport"])
	_seer.unit_properties["faction_folder"] = "wormhole_daemons_of_change"
	_foe = _t.unit("gf", 2, "Foe", 1, 12, foe_x, 0.0)
	_hero = null
	if hero_first:
		_hero = _t.unit("gf", 1, "Hero", 1, 3, -10.0, 2.0, {}, [])
		EquipmentDistributor.attach_hero_to_unit(_hero, _seer)
	_t.main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	assert_bool(await _t.start(_hero if hero_first else _seer)).override_failure_message("the activation opened").is_true()


func _pick_landing_at(at: Vector3) -> void:
	var ghost := _t.main.get_node_or_null("TeleportLanding") as PlacementGhost
	if ghost == null:
		return
	var cam := _t.main.get_viewport().get_camera_3d()
	var motion := InputEventMouseMotion.new()
	motion.position = cam.unproject_position(at)
	_t.main.get_viewport().push_input(motion, true)
	var click := InputEventMouseButton.new()
	click.position = motion.position
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	_t.main.get_viewport().push_input(click, true)
	if not ghost.is_queued_for_deletion():
		assert_bool(ghost.is_valid_now()).override_failure_message("the picked landing at %s is legal" % str(at)).is_true()
		ghost._finish(true)
