extends GdUnitTestSuite
## The inches rolled at the start of an activation are a move of their own (army books v3.6.1, Bounding), so Difficult terrain limits
## what comes after them to 6" for itself (Core Rules v3.6.1). One drag: the ruler stops where the drop check would refuse.
## Real: main.tscn, the terrain overlay, the card's Activate with its roll, the drag, the core's answer.

const INCH := 0.0254
const NEW := 260
const START := -10.0

var _t: SkirmishTable
var _was_enforced: bool
var _said := ""


func before_test() -> void:
	_was_enforced = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _was_enforced
	if _t != null:
		_t.teardown()
	_t = null


## A unit that rolled its inches Rushes 18" along x with `wood` in its way (the 3" squares around these x). Answers what it rolled and
## how far it went. A joined Hero without the rule goes his 6" first ("Hero first"), or the unit goes its rolled inches first and both
## go on together ("together").
func _rush(seat: String, sys: String, faction: String, wood: Array, epoch: int, rules: Array = ["Bounding"], hero := "") -> Array:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(epoch)
	var u := _t.unit(sys, 1, "Runner", 1, 3, START, 0.0, {}, rules)
	u.unit_properties["faction_folder"] = faction
	_t.unit(sys, 2, "Foe", 1, 3, 0.0, 20.0)
	(u.models[0] as ModelInstance).node.add_to_group("miniature")
	var captain: GameUnit = _t.unit(sys, 1, "Captain", 1, 3, START, 2.0, {}, ["Hero"]) if hero != "" else null
	if captain != null:
		(captain.models[0] as ModelInstance).node.add_to_group("miniature")
		EquipmentDistributor.attach_hero_to_unit(captain, u)
	var o: Node3D = _t.main.terrain_overlay
	for x: float in wood:
		for z: float in [-1.5, 1.5]:
			o.grid_cells[o.world_to_cell(Vector3(x * INCH, 0.0, z * INCH))] = TerrainRules.TerrainType.FOREST
	_t.main.object_manager.movement_capped.connect(func(_walked: float, _cap: float, _dry: bool, why: String) -> void: _said = why)
	assert_bool(await _t.start(u)).override_failure_message("fixture: %s" % [_t.lines]).is_true()
	var rolled := CoreActivation.rolled_inches(u)
	assert_bool(rolled > 0.0).override_failure_message("fixture: nothing rolled: %s" % [_t.lines]).is_equal(rules.has("Bounding"))
	if hero == "Hero first":
		await _t.walk(u, 6.0, 0.0, CoreActivation.CAP_RUSH, [captain.models[0]])
	elif hero == "together":
		await _t.walk(u, rolled, 0.0, CoreActivation.CAP_RUSH, [u.models[0]])
	await _t.walk(u, 18.0, 0.0, CoreActivation.CAP_RUSH, [u.models[0]] + ([captain.models[0]] if hero == "together" else []))
	return [rolled, (u.models[0] as ModelInstance).node.global_position.x / INCH - START]


func test_the_rolled_inches_come_on_top_of_the_six(seat: String, sys: String, faction: String, test_parameters := [
	["S", "gff", "human_inquisition"], ["H", "gff", "human_inquisition"], ["O", "gff", "human_inquisition"], ["H", "aof", "goblins"]]) -> void:
	var went := await _rush(seat, sys, faction, [-4.5, -1.5, 1.5], NEW)
	assert_float(went[1]).override_failure_message("rolled %s: %s" % [went[0], _t.lines]).is_equal_approx(6.0 + went[0], 0.06)
	assert_str(_said).is_equal("Difficult terrain: %.0f\" cap" % (6.0 + went[0]))


func test_an_older_game_keeps_the_six() -> void:
	var went := await _rush("H", "gff", "human_inquisition", [-4.5, -1.5, 1.5], NEW - 1)
	assert_float(went[1]).override_failure_message("rolled %s: %s" % [went[0], _t.lines]).is_equal_approx(6.0, 0.06)
	assert_str(_said).is_equal("Difficult terrain: 6\" cap")


## It starts in the wood and has left it when the roll is used up: the Rush after it is free.
func test_a_wood_left_with_the_roll_limits_nothing() -> void:
	var went := await _rush("H", "gff", "human_inquisition", [-10.5], NEW)
	assert_float(went[1]).override_failure_message("rolled %s: %s" % [went[0], _t.lines]).is_equal_approx(12.0 + went[0], 0.06)


func test_a_unit_without_a_roll_keeps_the_six() -> void:
	var went := await _rush("H", "gff", "human_inquisition", [-4.5, -1.5, 1.5], NEW, [])
	assert_float(went[1]).override_failure_message("%s" % [_t.lines]).is_equal_approx(6.0, 0.06)


## The Hero rolled nothing. When he has walked already, the model in the hand still has its own rolled inches; when it has walked them
## and both are picked up, each of the two has 6" left.
func test_a_hero_without_the_roll_does_not_shorten_the_others(hero: String, test_parameters := [["Hero first"], ["together"]]) -> void:
	var went := await _rush("H", "gff", "human_inquisition", [-4.5, -1.5, 1.5], NEW, ["Bounding"], hero)
	assert_float(went[1]).override_failure_message("rolled %s: %s" % [went[0], _t.lines]).is_equal_approx(6.0 + went[0], 0.06)
