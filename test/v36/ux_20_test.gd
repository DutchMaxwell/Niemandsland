extends GdUnitTestSuite
## Rules 3.6 row UX-20: Dangerous terrain. One affected model is enough - a model of the unit or of a hero
## joined to it that moves into or through the field, or is activated standing in it - and then the WHOLE
## joined unit takes ONE test. Each model still adds its Tough value in dice here; the wounds-left count is
## the next row (UX-21). The table rolls what these counts say (report["dangerous_dice"] and the transport
## spill both end in main._run_ai_dangerous). Every case pins one epoch: 72 keeps one test per affected
## model, 73 is new.

const IN2M := 0.0254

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
	# The field is everything at or left of x = 0: a base centred on that line stands in it.
	_solo.terrain_type_at = func(p: Vector3) -> int:
		return TerrainRules.TerrainType.DANGEROUS if p.x <= 0.0 else TerrainRules.TerrainType.NONE


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests - restore


## `n` models of Tough `tough` in a coherent formation (within GF p.7's 9" span): model 0 at `(x0_in, 0)` and the
## rest in a 3-wide block starting 1.5" to the right, so only model 0 stands on `x <= 0.0` when `x0_in == 0.0`.
func _unit(id: String, n: int, x0_in: float, tough: int = 1) -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = id
	u.unit_properties = {"player_id": 2, "special_rules": [], "name": id, "quality": 4, "defense": 4}
	for i in range(n):
		var m := ModelInstance.new()
		m.unit = u
		m.is_alive = true
		m.wounds_max = tough
		m.wounds_current = tough
		m.node = auto_free(Node3D.new())
		add_child(m.node)
		var pos_in := Vector2(x0_in, 0.0) if i == 0 else Vector2(x0_in + (1.0 + float((i - 1) % 3)) * 1.5,
			(float((i - 1) / 3) - 1.0) * 1.5)
		m.node.global_position = Vector3(pos_in.x * IN2M, 0, pos_in.y * IN2M)
		u.models.append(m)
	_mgr.game_units[id] = u
	return u


## Ten one-wound models; only the first one stands in the field.
func _ten_one_clipping() -> GameUnit:
	return _unit("Ten", 10, 0.0)


## Ten one-wound models all clear of the field, and a Tough(3) hero joined to them that alone stands in it.
func _host_with_hero_clipping() -> GameUnit:
	var host := _unit("Host", 10, 1.5)
	var hero := _unit("Hero", 1, 0.0, 3)
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	return host


## The dice of the activated-in-it test (a unit that holds or idles where it stands).
func _standing_dice(unit: GameUnit, epoch: int) -> int:
	AiActRecorder.rules_epoch = epoch
	return int(_table_counts(unit)["dice"])


## The dice of a 6" move away from the field, the first model starting in it.
func _move_dice(unit: GameUnit, epoch: int) -> int:
	AiActRecorder.rules_epoch = epoch
	_solo._move_toward(unit, Vector3(6.75 * IN2M, 0, 12.0 * IN2M), 6.0, false)
	return _solo.last_dangerous_dice


func test_one_clipping_model_of_ten_rolls_its_own_die_at_epoch_72() -> void:
	assert_int(_standing_dice(_ten_one_clipping(), AiActRecorder.EPOCH_72_PLAYTEST_RULES)).is_equal(1)


func test_one_clipping_model_of_ten_makes_the_whole_unit_test_at_epoch_73() -> void:
	assert_int(_standing_dice(_ten_one_clipping(), AiActRecorder.EPOCH_73_V36)) \
		.override_failure_message("one model in the field: the whole ten-model unit tests once") \
		.is_equal(10)


func test_one_clipping_model_of_ten_on_the_move_rolls_its_own_die_at_epoch_72() -> void:
	assert_int(_move_dice(_ten_one_clipping(), AiActRecorder.EPOCH_72_PLAYTEST_RULES)).is_equal(1)


func test_one_clipping_model_of_ten_on_the_move_makes_the_whole_unit_test_at_epoch_73() -> void:
	assert_int(_move_dice(_ten_one_clipping(), AiActRecorder.EPOCH_73_V36)) \
		.override_failure_message("one model crossing the field: the whole ten-model unit tests once") \
		.is_equal(10)


func test_a_joined_hero_alone_in_it_tests_on_its_own_at_epoch_72() -> void:
	assert_int(_standing_dice(_host_with_hero_clipping(), AiActRecorder.EPOCH_72_PLAYTEST_RULES)).is_equal(3)


func test_a_joined_hero_alone_in_it_makes_the_joined_unit_test_at_epoch_73() -> void:
	assert_int(_standing_dice(_host_with_hero_clipping(), AiActRecorder.EPOCH_73_V36)) \
		.override_failure_message("the hero is part of the unit: host ten + hero three in one test") \
		.is_equal(13)


func test_a_wrecked_transports_cargo_tests_without_its_joined_hero_at_epoch_72() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	assert_int(OPRArmyManager.dangerous_dice_for(_host_with_hero_clipping())).is_equal(10)


func test_a_wrecked_transports_cargo_tests_as_one_joined_unit_at_epoch_73() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	assert_int(OPRArmyManager.dangerous_dice_for(_host_with_hero_clipping())) \
		.override_failure_message("the spilled unit tests with its joined hero, in one test") \
		.is_equal(13)


func _table_counts(unit: GameUnit) -> Dictionary:
	return _solo._dangerous_standing_counts(unit)


func test_standing_dangerous_matches_the_table_before_any_roll() -> void:
	var core := CoreActivation.rules_core()
	assert_bool(core.has_method("standing_dangerous")).override_failure_message("standing_dangerous missing").is_true()
	if not core.has_method("standing_dangerous"):
		return
	var host := _host_with_hero_clipping()
	var hero: GameUnit = host.get_attached_heroes()[0]
	var hurt: ModelInstance = hero.models[0]
	hurt.wounds_current = 2
	hurt.node.global_position.x = 0.001  # only the base edge touches
	var rows := PackedFloat64Array()
	for m: ModelInstance in host.get_alive_models_with_attached():
		var p := m.node.global_position
		rows.append_array(PackedFloat64Array([p.x, p.y, p.z, SoloController.model_base_radius_m(m),
			m.wounds_max, m.wounds_current, 1, 0]))
	var check := func(epoch: int, flags: Dictionary, models: int, dice: int) -> void:
		AiActRecorder.rules_epoch = epoch
		var table := _table_counts(host)
		assert_dict(table).is_equal({"models": models, "dice": dice})
		assert_dict(core.standing_dangerous(rows, flags, epoch, _solo.terrain_type_at)).is_equal(table)
	check.call(72, {}, 1, 3)
	check.call(73, {}, 1, 12)
	for rule in ["Flying", "Aircraft"]:
		host.unit_properties["special_rules"] = [rule]
		check.call(73, {rule.to_lower(): true}, 0, 0)
	host.unit_properties["special_rules"] = []
	host.unit_properties["ambush_reserve"] = true
	check.call(73, {"reserve": true}, 0, 0)
	host.unit_properties["ambush_reserve"] = false
	host.unit_properties["embarked_in"] = _unit("Carrier", 1, 4.0).unit_id
	check.call(73, {"embarked": true}, 0, 0)
	host.unit_properties.erase("embarked_in")
	_solo.terrain_type_at = Callable()
	check.call(73, {}, 0, 0)
	hero.unit_properties["special_rules"] = ["Dangerous Terrain (spell)"]
	check.call(26, {"debuff": true}, 0, 0)
	check.call(27, {"debuff": true}, 11, 13)
	check.call(73, {"debuff": true}, 11, 12)
	hurt.node = null
	rows[rows.size() - 2] = 0  # no base to trigger, still two wounds in the joined total
	check.call(72, {"debuff": true}, 10, 10)
	check.call(73, {"debuff": true}, 10, 12)
	assert_dict(core.standing_dangerous(PackedFloat64Array([1]), {}, 73, Callable())).is_empty()


class StandingProbe extends RefCounted:
	var calls := 0

	var real := AiEv.core

	func printed_rule_active(printed: bool, missing: bool, registered: bool) -> bool:
		return real.printed_rule_active(printed, missing, registered)

	func joined_aura_rules(system, faction, own, at, members, epoch) -> Dictionary:
		return real.joined_aura_rules(system, faction, own, at, members, epoch)

	func standing_dangerous(_rows, _flags, _epoch, _type_at) -> Dictionary:
		calls += 1
		return {"models": 0, "dice": 0}


func test_the_standing_caller_takes_both_counts_from_one_core_answer() -> void:
	var host := _host_with_hero_clipping()
	AiActRecorder.rules_epoch = 73
	assert_dict(_table_counts(host)).is_equal({"models": 1, "dice": 13})
	var real := AiEv.core
	var probe := StandingProbe.new()
	AiEv.core = probe
	var clear := _table_counts(host)
	AiEv.core = real
	assert_int(probe.calls).is_equal(1)
	assert_dict(clear).is_equal({"models": 0, "dice": 0})


## The core reads eight values for each model: one model is one row, eight are eight rows, below the epoch and from it. The
## first model stands in the field, the test is for all.
func test_one_and_eight_models_are_read_model_by_model() -> void:
	for epoch in [212, 213]:
		for n in [1, 8]:
			AiActRecorder.rules_epoch = epoch
			assert_dict(_table_counts(_unit("Line%d" % n, n, 0.0))).override_failure_message("%d models at %d" % [n, epoch]) \
				.is_equal({"models": 1, "dice": n})


## AoF: Regiments Advanced Rules v3.6.1 p.14 and p.16: in a block each member answers with its own Flying, and one on foot is
## enough for the test of the whole unit. Below 213, and for a unit without a block, the host answers for its Hero.
func test_in_a_block_each_member_answers_with_its_own_flying() -> void:
	var host := _host_with_hero_clipping()
	var hero: GameUnit = host.get_attached_heroes()[0]
	host.unit_properties["special_rules"] = ["Flying"]
	assert_int(_standing_dice(host, 213)).override_failure_message("no block: the host answers").is_equal(0)
	_mgr.regiments[host.unit_id] = null
	assert_int(_standing_dice(host, 212)).override_failure_message("below the epoch the host answers").is_equal(0)
	assert_int(_standing_dice(host, 213)).override_failure_message("the Hero on foot stands in it").is_equal(13)
	hero.unit_properties["special_rules"] = ["Flying"]
	assert_int(_standing_dice(host, 213)).override_failure_message("both fly").is_equal(0)
	host.unit_properties["special_rules"] = []
	assert_int(_standing_dice(host, 213)).override_failure_message("only the flying Hero stands in it").is_equal(0)
	assert_int(_standing_dice(host, 212)).is_equal(13)
