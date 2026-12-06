extends GdUnitTestSuite
## Rules 3.6 row BG-03b: Unstable ruins through the rules core move door. A model whose move is longer than
## 6 inches and whose route goes into or through a ruin takes the unit-level Dangerous test; a 6 inch advance
## across the same cell never does. Below EPOCH_73_V36 nothing changes. Every case pins one epoch. The labels
## follow the current rules, no epoch.

const IN2M := 0.0254
const OverlayScript := preload("res://scripts/terrain_overlay.gd")

var _mgr: OPRArmyManager
var _solo: SoloController
var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	_mgr = auto_free(OPRArmyManager.new())
	_solo = auto_free(SoloController.new())
	add_child(_solo)
	_solo.army_manager = _mgr
	_solo.human_slot = 1
	_solo.ai_slot = 2


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests - restore
	_solo._player_move = false


## A ruin band across the table around x = 0, open ground beyond it.
func _set_ruin_band() -> void:
	_solo.terrain_type_at = func(p: Vector3) -> int:
		return TerrainRules.TerrainType.RUINS if absf(p.x) <= 2.0 * IN2M else TerrainRules.TerrainType.NONE


## A dangerous band across the table around x = 0 (the control).
func _set_dangerous_band() -> void:
	_solo.terrain_type_at = func(p: Vector3) -> int:
		return TerrainRules.TerrainType.DANGEROUS if absf(p.x) <= 2.0 * IN2M else TerrainRules.TerrainType.NONE


## Move a 1-model unit straight across x = 0 by `length_in` inches as a player-ordered move (no sidestep)
## and return whether the core move door flagged a Dangerous test.
func _flag(length_in: float, epoch: int) -> bool:
	AiActRecorder.rules_epoch = epoch
	var half := length_in * 0.5 * IN2M
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = "mover_%d_%d" % [epoch, roundi(length_in * 1000.0)]
	u.unit_properties = {"player_id": 2, "name": u.unit_id, "quality": 4, "defense": 4, "special_rules": []}
	var m := ModelInstance.new()
	m.unit = u
	m.is_alive = true
	m.wounds_max = 1
	m.wounds_current = 1
	m.node = auto_free(Node3D.new())
	add_child(m.node)
	m.node.global_position = Vector3(-half, 0.0, 0.0)
	u.models.append(m)
	_mgr.game_units[u.unit_id] = u
	_solo._player_move = true
	var dang := _solo._move_toward(u, Vector3(half, 0.0, 0.0), length_in, false)
	_solo._player_move = false
	_mgr.game_units.erase(u.unit_id)
	return dang > 0


func test_an_eight_inch_rush_through_a_ruin_is_not_dangerous_at_epoch_72() -> void:
	_set_ruin_band()
	assert_bool(_flag(8.0, AiActRecorder.EPOCH_72_PLAYTEST_RULES)).is_false()


func test_an_eight_inch_rush_through_a_ruin_is_dangerous_at_epoch_73() -> void:
	_set_ruin_band()
	assert_bool(_flag(8.0, AiActRecorder.EPOCH_73_V36)) \
		.override_failure_message("a move over 6 inches into or through a ruin takes the Dangerous test") \
		.is_true()


func test_a_six_inch_advance_through_a_ruin_is_not_dangerous_at_epoch_72() -> void:
	_set_ruin_band()
	assert_bool(_flag(6.0, AiActRecorder.EPOCH_72_PLAYTEST_RULES)).is_false()


func test_a_six_inch_advance_through_a_ruin_is_not_dangerous_at_epoch_73() -> void:
	_set_ruin_band()
	assert_bool(_flag(6.0, AiActRecorder.EPOCH_73_V36)).is_false()


func test_a_float_noise_six_inch_advance_through_a_ruin_is_not_dangerous() -> void:
	_set_ruin_band()
	assert_bool(_flag(6.0 + 0.00005, AiActRecorder.EPOCH_73_V36)) \
		.override_failure_message("a 6 inch Advance lengthened by float noise is not over 6 inches") \
		.is_false()


func test_a_move_past_the_slack_through_a_ruin_is_dangerous() -> void:
	_set_ruin_band()
	assert_bool(_flag(6.05, AiActRecorder.EPOCH_73_V36)).is_true()


func test_a_dangerous_cell_flags_a_six_inch_advance_at_epoch_72() -> void:
	_set_dangerous_band()
	assert_bool(_flag(6.0, AiActRecorder.EPOCH_72_PLAYTEST_RULES)).is_true()


func test_a_dangerous_cell_flags_a_six_inch_advance_at_epoch_73() -> void:
	_set_dangerous_band()
	assert_bool(_flag(6.0, AiActRecorder.EPOCH_73_V36)).is_true()


# ===== Labels follow the current rules (3.6), no epoch =====

func _overlay() -> Node3D:
	return auto_free(OverlayScript.new())


func test_ruins_label_says_unstable_not_dense() -> void:
	var label: String = _overlay()._terrain_effect_label(OverlayScript.TerrainType.RUINS)
	assert_str(label).contains("Unstable")
	assert_str(label).not_contains("Dense")


func test_forest_label_still_says_dense() -> void:
	assert_str(_overlay()._terrain_effect_label(OverlayScript.TerrainType.FOREST)).contains("Dense")
