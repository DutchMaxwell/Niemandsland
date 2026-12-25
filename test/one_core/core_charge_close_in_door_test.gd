extends GdUnitTestSuite
## The move door finishes a charge before it judges it (GF / AoF 3.6 Charge Moves: every charging model moves into base
## contact with the target, or as close as possible, keeping coherency). The core's charge move + snap can stop the unit
## short of contact inside the target's 1"; the door then refused it as `enemy_within_1in` and the unit held (13 of 16
## arena games, ledger 'CHARGE REFUSALS'). Now the door runs the core's close-in first and judges that landing, for the
## AI and for a player's charge alike (the same door). A close-in that cannot bring a model into contact is not taken:
## the door answers what it answered before. RED on main: the short charges are refused.
## Real: scenes/main.tscn, SoloController, CoreActivation.unit_move and NmlCore. Constructed: units on a clear board.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Overlay := preload("res://scripts/terrain_overlay.gd")
const IN := 0.0254
const CONTACT_IN := 0.06

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _saved_epoch := AiActRecorder.rules_epoch


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)


func after_test() -> void:
	AiActRecorder.rules_epoch = _saved_epoch
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(pid: int, unit_name: String, at_in: Array) -> GameUnit:
	var pos: Array = []
	for p in at_in:
		pos.append(Vector3(float(p[0]) * IN, 0, float(p[1]) * IN))
	var u := E2EBoot.make_unit(_main.object_manager, pid, unit_name, pos)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## P1's `a_in` models charging P2's one 32 mm model at `at_in` (inches), 12" band; P1 is the human seat of a solo game
## (`player`) or its AI seat.
func _charge(a_in: Array, at_in: Array, player: bool) -> Dictionary:
	var sc: SoloController = SoloHarness.start(_main, [2], 1) if player else SoloHarness.start(_main, [1], 2)   # the charger is P1
	var att := _unit(1, "Chargers", a_in)
	var foe := _unit(2, "Target", [at_in])
	var r := CoreActivation.unit_move(sc, att, CoreActivation.CAP_CHARGE, Vector3.ZERO, foe, 12.0, player)
	var gaps: Array = []
	var t: Vector3 = foe.get_alive_models()[0].node.global_position
	for m in att.get_alive_models():
		var p: Vector3 = (m as ModelInstance).node.global_position
		gaps.append((Vector2(p.x, p.z).distance_to(Vector2(t.x, t.z)) - 2.0 * SoloController.model_base_radius_m(m)) / IN)
	r["gaps_in"] = gaps
	r["ends_in"] = att.get_alive_models().map(func(m: ModelInstance) -> Vector2: return Vector2(m.node.global_position.x, m.node.global_position.z) / IN)
	r["lines"] = sc.board_clamp_notes.duplicate()
	return r


## Ten models in two ranks of five, 1.3" apart.
static func _ranks() -> Array:
	var a: Array = []
	for i in 10:
		a.append([(i % 5) * 1.3 - 2.6, -(i / 5) * 1.3])
	return a


func _assert_in_contact(r: Dictionary, who: String) -> void:
	assert_bool(bool(r.get("ok", false))).override_failure_message("%s: the door refused the charge: %s" % [who, str(r.get("illegal", []))]).is_true()
	assert_int(int(r.get("close_in", 0))).override_failure_message("%s: no model closed in" % who).is_greater(0)
	assert_int((r["lines"] as Array).filter(func(l: String) -> bool: return l.begins_with("Chargers: ") and l.contains("close in to base contact")).size()) \
		.override_failure_message("%s: the close-in is not logged: %s" % [who, str(r["lines"])]).is_equal(1)
	assert_bool((r["gaps_in"] as Array).any(func(g: float) -> bool: return g < CONTACT_IN)) \
		.override_failure_message("%s: no charger in base contact: %s" % [who, str(r["gaps_in"])]).is_true()


## Ten models charge one model 13" ahead and 3" to the side: the charge move + snap stop the unit inside the target's 1"
## without contact (main refuses: `enemy_within_1in`); the close-in moves the chargers into base contact or as close as
## possible and the door lands that, with one log line. A player's charge (the same door, `player` set).
func test_a_players_charge_left_short_closes_in_and_lands_in_contact(timeout := 120000) -> void:
	_assert_in_contact(_charge(_ranks(), [3.0, 13.0], true), "player")


## The same charge by the AI seat.
func test_an_ai_charge_left_short_closes_in_and_lands_in_contact(timeout := 120000) -> void:
	_assert_in_contact(_charge(_ranks(), [3.0, 13.0], false), "AI")


## Three models abreast, the target 13.9" ahead: no model reaches contact within 12"; closing in would leave them inside the
## target's 1" without contact, so the door does not take it and lands what it landed before (accepted, outside the 1").
func test_a_charge_that_cannot_reach_contact_keeps_todays_answer(timeout := 120000) -> void:
	var r := _charge([[-2.6, 0.0], [-1.3, 0.0], [0.0, 0.0]], [0.0, 13.9], true)
	assert_bool(bool(r.get("ok", false))).override_failure_message("refused: %s" % str(r.get("illegal", []))).is_true()
	assert_int(int(r.get("close_in", 0))).is_equal(0)
	for g in r["gaps_in"]:
		assert_float(float(g)).override_failure_message("a charger stands %.3f in from the target" % float(g)).is_greater(1.0)


## A Dangerous cell (x 0..3", z 3..6") beside the way of the third of three models: closing in, its base cut the corner of the
## cell below EPOCH_199_MARK_GRANTS and no test followed. From there it goes round; all three still close in. For both seats.
func test_a_closing_model_keeps_its_base_out_of_dangerous_ground(epoch: int, player: bool, test_parameters := [
		[AiActRecorder.EPOCH_199_MARK_GRANTS - 1, true], [AiActRecorder.EPOCH_199_MARK_GRANTS - 1, false],
		[AiActRecorder.EPOCH_199_MARK_GRANTS, true], [AiActRecorder.EPOCH_199_MARK_GRANTS, false]]) -> void:
	AiActRecorder.rules_epoch = epoch
	var o: Node3D = _main.terrain_overlay
	o.grid_cells[o.world_to_cell(Vector3(1.5, 0, 4.5) * IN)] = o.TerrainType.DANGEROUS
	var starts := [Vector2(-3.2, 0), Vector2(-1.9, 0), Vector2(-0.6, 0)]
	var r := _charge(starts.map(func(v: Vector2) -> Array: return [v.x, v.y]), [-0.6, 12.6], player)
	assert_bool(bool(r.get("ok", false))).override_failure_message("refused: %s" % str(r.get("illegal", []))).is_true()
	assert_int(int(r.get("close_in", 0))).is_equal(3)
	var grazing := 0
	for i in 3:
		var nearest := INF
		for k in 201:   # the straight way, start to end
			var p: Vector2 = (starts[i] as Vector2).lerp(r["ends_in"][i], k / 200.0)
			nearest = minf(nearest, p.distance_to(p.clamp(Vector2(0, 3), Vector2(3, 6))))
		grazing += int(nearest < 0.62)   # a 32 mm base is 0.63" in radius
	assert_int(grazing).override_failure_message("%d bases over the Dangerous cell, ends %s" % [grazing, r["ends_in"]]) \
		.is_equal(1 if epoch < AiActRecorder.EPOCH_199_MARK_GRANTS else 0)


## The last step of three models abreast into contact ends in an overlap, and one cell (x -3..0", z 3..6") lies in the other
## ways there. A unit may charge across Dangerous ground and takes one test for it (GF / AoF 3.6.1), so that charge is
## declared, lands and brings the unit's three wounds as dice; a container leaves no way, so it is not declared. For both seats.
func test_a_declared_charge_lands_and_brings_one_dangerous_test(kind: int, player: bool, test_parameters := [
		[Overlay.TerrainType.DANGEROUS, true], [Overlay.TerrainType.DANGEROUS, false],
		[Overlay.TerrainType.CONTAINER, true], [Overlay.TerrainType.CONTAINER, false]]) -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_199_MARK_GRANTS
	var o: Node3D = _main.terrain_overlay
	o.grid_cells[o.world_to_cell(Vector3(-1.5, 0, 4.5) * IN)] = kind
	var sc: SoloController = SoloHarness.start(_main, [2], 1) if player else SoloHarness.start(_main, [1], 2)
	var open := kind == Overlay.TerrainType.DANGEROUS
	var att := _unit(1, "Chargers", [[-1.3, 0.0], [-2.6, 0.0], [-3.9, 0.0]])
	var foe := _unit(2, "Target", [[-2.4, 11.4]])
	assert_bool(bool(CoreActivation.charge_reach(sc, att, foe, 12.0).get("reachable", not open))).is_equal(open)
	if not open:
		return
	var r := CoreActivation.unit_move(sc, att, CoreActivation.CAP_CHARGE, Vector3.ZERO, foe, 12.0, player)
	assert_bool(bool(r.get("ok", false))).override_failure_message("refused: %s" % str(r.get("illegal", []))).is_true()
	assert_int(sc.last_dangerous_dice).is_equal(3)
