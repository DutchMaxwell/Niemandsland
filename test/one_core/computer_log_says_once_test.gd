extends GdUnitTestSuite
## A computer activation says its two notes once: the Indirect note of a volley after an Advance and the close-in
## note of a charge. The table and the rules core both wrote the same sentence, so the battle log showed each twice.
## Real: the main scene, the AI activation body, the rules core. Constructed: a clear board and plain units.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const INCH := 0.0254
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.3, "game_system": "gf",
	"faction_folder": "robot_legions", "rules": []}
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 2, "count": 5, "rules": []}
const MORTAR := {"name": "Mortar", "range_in": 24, "attacks": 1, "count": 1, "rules": ["Indirect"]}

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## The computer takes an Advance and then shoots with an Indirect weapon, as the planner's order reaches the body.
class AdvanceController extends SoloController:
	var foe: GameUnit

	func _act(unit: GameUnit, _start: Dictionary = {}) -> Dictionary:
		var report := {"unit": unit, "target": foe, "action": AiDecision.Action.ADVANCE, "to_objective": false,
			"shoot": true, "can_shoot": true}
		execute_intent({"unit": unit, "action": AiDecision.Action.ADVANCE, "target": foe,
			"goal": unit_centre(unit) + Vector3(4.0 * 0.0254, 0.0, 0.0), "band_in": 6.0,
			"enemy_dist_in": 12.0, "shoot_range_in": 24.0, "shoot": true, "source": "ai"}, report)
		return report


## The computer takes a Charge, as the planner's order reaches the body.
class ChargeController extends SoloController:
	var foe: GameUnit

	func _act(unit: GameUnit, _start: Dictionary = {}) -> Dictionary:
		var report := {"unit": unit, "target": foe, "action": AiDecision.Action.CHARGE}
		execute_intent({"unit": unit, "action": AiDecision.Action.CHARGE, "target": foe, "goal": unit_centre(foe),
			"band_in": 0.0, "charge_band_in": 12.0, "enemy_dist_in": 12.0, "source": "ai"}, report)
		return report


func _replace_controller(controller: SoloController) -> void:
	var old: SoloController = _t.main.solo_controller
	old.queue_free()
	_t.main.add_child(controller)
	controller.setup(_t.main.opr_army_manager, _t.main.network_manager, _t.main.movement_range_controller, 1, 2)
	_t.main.solo_controller = controller
	SoloHarness.start(_t.main, [2], 1)


func _said_from(n: int) -> String:
	return "\n".join(_t.lines.slice(n))


func test_the_indirect_note_after_an_advance_is_written_once() -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.unit("gf", 2, "Mortar", 1, 3, 0.0, 0.0, MORTAR)
	var foe := _t.unit("gf", 1, "Foe", 1, 1, 12.0, 0.0)
	var controller := AdvanceController.new()
	controller.foe = foe
	_replace_controller(controller)
	var n := _t.lines.size()
	await SoloHarness.activate_one_ai(_t.main)
	await E2EBoot.settle(get_tree())
	var said := _said_from(n)
	assert_int(_t.lines.slice(n).filter(func(l: String) -> bool: return l.contains("did not Hold")).size()) \
		.override_failure_message(said).is_equal(1)
	assert_str(said).contains("Mortar fires")


func test_the_close_in_note_of_a_charge_is_written_once() -> void:
	_t = await SkirmishTable.boot(self, "S")
	var chargers := ParityTable._make_unit(_t.main, SIDE.merged({"player": 2, "name": "Chargers", "models": 10,
		"x_in": -2.6}, true), BLADE.merged({"count": 10, "attacks": 2}, true))
	for i in chargers.models.size():
		var node: Node3D = (chargers.models[i] as ModelInstance).node
		node.global_position = Vector3(((i % 5) * 1.3 - 2.6) * INCH, 0.0, -(i / 5) * 1.3 * INCH)
	var foe := _t.unit("gf", 1, "Foe", 1, 1, 3.0, 13.0)
	var controller := ChargeController.new()
	controller.foe = foe
	_replace_controller(controller)
	var n := _t.lines.size()
	await SoloHarness.activate_one_ai(_t.main)
	await E2EBoot.settle(get_tree())
	var said := _said_from(n)
	assert_int(_t.lines.slice(n).filter(func(l: String) -> bool: return l.contains("close in to base contact")).size()) \
		.override_failure_message(said).is_equal(1)
	assert_str(said).contains("Chargers charges Foe")

## A volley the core does not resolve (a target without a statline) still says the table's note once.
func test_the_indirect_note_stays_when_the_core_does_not_resolve_the_volley() -> void:
	_t = await SkirmishTable.boot(self, "S")
	_t.unit("gf", 2, "Mortar", 1, 3, 0.0, 0.0, MORTAR)
	var foe := _t.unit("gf", 1, "Foe", 1, 1, 12.0, 0.0)
	foe.unit_properties["quality"] = 0
	foe.unit_properties["defense"] = 0
	var controller := AdvanceController.new()
	controller.foe = foe
	_replace_controller(controller)
	var n := _t.lines.size()
	await SoloHarness.activate_one_ai(_t.main)
	await E2EBoot.settle(get_tree())
	var said := _said_from(n)
	assert_int(_t.lines.slice(n).filter(func(l: String) -> bool: return l.contains("did not Hold")).size()) \
		.override_failure_message(said).is_equal(1)
	assert_str(said).contains("cannot shoot Foe")

