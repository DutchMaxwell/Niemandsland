extends GdUnitTestSuite
## A charge whose way into contact crosses Dangerous ground or a ruin (GF / AoF 3.6.1 core rules, terrain and charge moves):
## the unit may charge, takes ONE Dangerous test for it, as many dice as it has wounds left, and then fights. On the board OWED
## the way of the landing crosses the ground already, for a player's automatic charge and for the computer's. On the board BELT
## no way leads round it; below EPOCH_199_MARK_GRANTS nobody charges there. On the board RUIN
## the landing owes nothing and just the last way into contact crosses it; below EPOCH_199_MARK_GRANTS that charge falls
## short. Real: the main scene, NmlCore, the tray, the whole activation. Constructed: the units and the painted cells.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const TEST_LINE := "Dangerous terrain test for the whole unit"
## Inches: the chargers and the target (32 mm bases), and the 3" cells by their centre.
const OWED := {"chargers": [Vector2(-1.3, 0), Vector2(-2.6, 0), Vector2(-3.9, 0)], "target": Vector2(-2.4, 11.4),
	"dangerous": [Vector2(-1.5, 4.5)], "containers": []}
const BELT := {"chargers": [Vector2(-1.3, 0), Vector2(-2.6, 0), Vector2(-3.9, 0)], "target": Vector2(-2.4, 11.4),
	"dangerous": [], "belt_z": 4.5, "containers": []}   # a whole row of the table
## A ruin counts as Dangerous ground for a model whose whole way is over 6".
const RUIN := {"chargers": [Vector2(0.2, 0), Vector2(-1.1, 0), Vector2(-2.4, 0)], "target": Vector2(-0.1, 13.0),
	"dangerous": [], "ruins": [Vector2(-4.5, 7.5)], "containers": [Vector2(1.5, 4.5), Vector2(4.5, 4.5)]}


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


func after_test() -> void:
	AiActRecorder.rules_epoch = _saved_epoch
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## A unit of 32 mm models at these table inches, `tough` wounds each, with these melee attacks (0 = it carries no weapon).
func _unit(pid: int, unit_name: String, at_in: Array, tough: int, attacks: int) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, at_in.map(func(p: Vector2) -> Vector3: return Vector3(p.x, 0, p.y) * INCH))
	u.unit_properties["tough"] = tough
	for m: ModelInstance in u.models:
		m.wounds_max = tough
		m.wounds_current = tough
	var opr := OPRApiClient.OPRUnit.new()
	if attacks > 0:
		var w := OPRApiClient.OPRWeapon.new()
		w.name = "Blade"
		w.range_value = 0
		w.attacks = attacks
		opr.weapons = [w]
	u.source_type = "opr"
	u.source_data = opr
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func test_a_charge_across_dangerous_ground_rolls_one_test_and_fights(epoch: int, player: bool, board: Dictionary, tests: int, melees: int,
		test_parameters := [
			[AiActRecorder.EPOCH_199_MARK_GRANTS, true, OWED, 1, 1], [AiActRecorder.EPOCH_199_MARK_GRANTS, false, OWED, 1, 1],
			[AiActRecorder.EPOCH_199_MARK_GRANTS, true, BELT, 1, 1], [AiActRecorder.EPOCH_199_MARK_GRANTS, false, BELT, 1, 1],
			[AiActRecorder.EPOCH_199_MARK_GRANTS - 1, true, BELT, 0, 0], [AiActRecorder.EPOCH_199_MARK_GRANTS - 1, false, BELT, 0, 0],
			[AiActRecorder.EPOCH_199_MARK_GRANTS, true, RUIN, 1, 1], [AiActRecorder.EPOCH_199_MARK_GRANTS - 1, true, RUIN, 0, 0]]) -> void:
	AiActRecorder.rules_epoch = epoch
	if player:   # the charger is player 1
		SoloHarness.start(_main, [2], 1)
	else:
		SoloHarness.start(_main, [1], 2)
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.lesson_paused(_main)
	if player:
		RoundHarness.hold_ai_reply_from(_main, _main.radial_menu_controller.activation_committed)
	else:
		SoloHarness.hold_ai_reply(_main)
	var o: Node3D = _main.terrain_overlay
	var row: Array = range(24).map(func(i: int) -> Vector2: return Vector2(3.0 * i - 34.5, board["belt_z"])) if board.has("belt_z") else []
	for c: Vector2 in board["dangerous"] + row:
		o.grid_cells[o.world_to_cell(Vector3(c.x, 0, c.y) * INCH)] = o.TerrainType.DANGEROUS
	for c: Vector2 in board.get("ruins", []):
		o.grid_cells[o.world_to_cell(Vector3(c.x, 0, c.y) * INCH)] = o.TerrainType.RUINS
	for c: Vector2 in board["containers"]:
		o.grid_cells[o.world_to_cell(Vector3(c.x, 0, c.y) * INCH)] = o.TerrainType.CONTAINER
	var att := _unit(1, "Chargers", board["chargers"], 3, 4)
	var foe := _unit(2, "Target", [board["target"]], 12, 0)
	foe.is_activated = true
	_unit(2 if player else 1, "Watchers", [Vector2(30, -20)], 1, 0).is_activated = not player   # the round stays open
	_main.seed_tray_rng(3)
	var from: int = _main.battle_log.entries().size()
	if player:
		await _main.core_activation_start(att)
		await SoloHarness.auto_verb(_main, att, AiDecision.Action.CHARGE, foe)
	else:
		await SoloHarness.activate_one_ai(_main)
	await E2EBoot.settle(get_tree())
	var lines: Array = _main.battle_log.entries().slice(from).map(func(e: Dictionary) -> String: return str(e["text"]))
	var log_text := "\n".join(lines)
	var count := func(needle: String) -> int: return lines.filter(func(l: String) -> bool: return l.contains(needle)).size()
	assert_int(count.call("Melee result: ")).override_failure_message(log_text).is_equal(melees)
	# only the charge itself: the step back after the melee is a move of its own with a test of its own
	var charge := log_text.get_slice("Melee result: ", 0)
	assert_int(charge.count(TEST_LINE)).override_failure_message(log_text).is_equal(tests)
	assert_int(charge.count("(each 1)")).override_failure_message(log_text).is_equal(tests)
	assert_int(count.call("the rules core refused the move")).override_failure_message(log_text).is_equal(0)
