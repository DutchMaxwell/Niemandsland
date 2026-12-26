extends GdUnitTestSuite
## Positions along the table in inches. A single upgrade on the second model.

var _solo: SoloController
var _army: OPRArmyManager
var _epoch: int

func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_199_MARK_GRANTS
	_army = auto_free(OPRArmyManager.new())
	_solo = auto_free(SoloController.new())
	add_child(_solo)
	_solo.setup(_army, null, null, 1, 2)

func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch

func _unit(rule: String, inches: Array, side := 2) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = rule
	u.unit_properties = {"player_id": side, "name": rule, "game_system": "gf", "faction_folder": "high_elf_fleets",
		"special_rules": [rule], "item_grants": {"kit": [rule]} if inches.size() > 1 else {}}
	for x: float in inches:
		var m := ModelInstance.new()
		m.unit = u
		m.is_alive = true
		m.properties["equipment"] = ["kit"] if u.models.size() == 1 else []
		m.node = auto_free(Node3D.new())
		add_child(m.node)
		m.node.global_position = Vector3.RIGHT * x * 0.0254
		u.models.append(m)
	_army.game_units[u.unit_id] = u
	return u

func test_beacons_keep_the_other_models_enemy_ring() -> void:
	var pair := _unit("Ambush Beacon", [5.0, 0.0])
	var field := _solo.arrival_projection_of(2)
	assert_int(field.enemies.size()).is_equal(2)
	assert_int(field.beacons.size()).is_equal(1)
	assert_that(field.beacons.back().pos).is_equal(Vector2.ZERO)
	AiActRecorder.rules_epoch -= 1
	assert_int(_solo.beacon_points(2).size()).is_equal(2)
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_199_MARK_GRANTS
	pair.models[1].is_alive = false
	assert_array(_solo.beacon_points(2)).is_empty()

func test_only_a_carrier_close_to_the_caster_can_help() -> void:
	var caster := _unit("Caster(2)", [-16.0])
	var conduit := _unit("Spell Conduit", [-5.0, 0.0])
	var battery := _unit("Spell Accumulator(2)", [-5.0, 0.0])
	battery.casts_current = 2
	for far: bool in [true, false]:
		caster.models[0].node.global_position.x = (-16.0 if far else -10.0) * 0.0254
		assert_bool(_solo.caster_conduit(caster).get("unit") == conduit).is_equal(not far)
		var lenders := _solo._aura_casters(2, caster, caster)
		assert_bool(lenders.any(func(r: Dictionary) -> bool: return r.unit == battery)).is_equal(not far)

func test_spell_range_and_sight_start_on_the_conduit() -> void:
	var caster := _unit("Caster(2)", [-10.0])
	var pair := _unit("Spell Conduit", [5.0, 0.0])
	var foe := _unit("Enemy", [16.0], 1)
	var spell := {"range_in": 12, "needs_los": true}
	assert_bool(_solo.spell_candidates(caster, spell, 2, 1).has(foe)).is_false()
	foe.models[0].node.global_position.x = 10.0 * 0.0254
	assert_bool(_solo.spell_candidates(caster, spell, 2, 1).has(foe)).is_true()
	_solo.unit_los_checker = func(from: GameUnit, _to: GameUnit) -> bool: return from.models.has(pair.models[0])
	assert_bool(_solo.spell_candidates(caster, spell, 2, 1).has(foe)).is_false()
	AiActRecorder.rules_epoch -= 1
	assert_bool(_solo.spell_candidates(caster, spell, 2, 1).has(foe)).is_true()
