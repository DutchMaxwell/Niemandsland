extends GdUnitTestSuite
## Code Red d2 (planner family): the rule facts of `AiEv.ctx_for` (defence and Guarded families, melee evasion and
## Dodge, the Fortified alias gate, Brace, Parry, the wound-ignore targets, the Aircraft penalty) come from the rules
## core (`NmlCore.ev_unit_facts`, `unit::table_unit_facts`). Every expectation is the answer the deleted GDScript
## helpers gave on the base (the suite passes there unchanged), value and type.

var _saved_epoch: int


func before_test() -> void:
	_saved_epoch = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _saved_epoch


func _unit(rules: Array, models: int, alive: int, weapons: Array = []) -> GameUnit:
	var ou := OPRApiClient.OPRUnit.new()
	ou.size = models
	ou.game_system = "gf"
	var ws: Array[OPRApiClient.OPRWeapon] = []
	for spec in weapons:   # [range, count, rules]
		var w := OPRApiClient.OPRWeapon.new()
		w.name = "W"
		w.range_value = int(spec[0])
		w.count = int(spec[1])
		w.special_rules.assign(spec[2])
		ws.append(w)
	ou.weapons = ws
	var nodes: Array[Node3D] = []
	for i in models:
		var nd: Node3D = auto_free(Node3D.new())
		add_child(nd)
		nodes.append(nd)
	var u := EquipmentDistributor.create_from_opr_unit(ou, nodes, 1)
	u.unit_properties["special_rules"] = rules
	var i := 0
	for m in u.models:
		(m as ModelInstance).is_alive = i < alive
		i += 1
	return u


func _join(host: GameUnit, heroes: Array) -> GameUnit:
	host.unit_properties["attached_heroes"] = heroes
	return host


func test_the_quantifiers_count_the_living_members() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	assert_bool(AiEv.ctx_for(_join(_unit(["Shielded"], 3, 0), [_unit(["Shielded"], 1, 1)]))["shielded"]).is_true()
	assert_bool(AiEv.ctx_for(_join(_unit(["Shielded"], 3, 0), [_unit(["Hero"], 1, 1)]))["shielded"]).is_false()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	assert_bool(AiEv.ctx_for(_join(_unit(["Shielded"], 3, 2), [_unit(["Hero"], 1, 1)]))["shielded"]).is_true()
	assert_bool(AiEv.ctx_for(_join(_unit(["Shielded"], 3, 1), [_unit(["Hero"], 1, 1)]))["shielded"]).is_false()
	assert_bool(AiEv.ctx_for(_join(_unit(["Guarded"], 3, 2), [_unit(["Hero"], 1, 1)]))["guarded"]).is_true()


func test_dodge_holds_while_the_unit_is_not_fatigued() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	var u := _unit(["Dodge"], 5, 5)
	assert_bool(AiEv.ctx_for(u)["melee_evasion"]).is_true()
	u.is_fatigued = true
	assert_bool(AiEv.ctx_for(u)["melee_evasion"]).is_false()


func test_parry_brace_regeneration_and_aircraft() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_75_TABLE_FIXES
	var ctx := AiEv.ctx_for(_unit([], 3, 3, [[0, 2, ["Parry(1)"]], [0, 1, ["Parry(3)", "Brace(2)"]], [24, 5, ["Parry(4)"]]]))
	assert_int(ctx["parry_dice"]).is_equal(3)
	assert_int(ctx["parry_carrier_dice"]).is_equal(5)
	assert_int(ctx["brace_models"]).is_equal(2)
	ctx = AiEv.ctx_for(_unit(["Parry(2)", "Regeneration"], 3, 3, [[0, 3, ["Parry(1)"]]]))
	assert_int(ctx["parry_dice"]).is_equal(2)
	assert_int(ctx["parry_carrier_dice"]).is_equal(0)
	assert_int(ctx["regen_target"]).is_equal(5)
	assert_bool(ctx["regeneration"]).is_true()
	assert_float(ctx["fortified_over_in"]).is_equal(-1.0)
	assert_int(typeof(ctx["regen_target_spell"])).is_equal(TYPE_INT)
	assert_int(typeof(ctx["fortified_over_in"])).is_equal(TYPE_FLOAT)
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_72_PLAYTEST_RULES
	ctx = AiEv.ctx_for(_unit(["Aircraft"], 1, 1, [[0, 1, ["Brace(2)", "Parry(2)"]]]))
	assert_int(ctx["aircraft_hit_penalty"]).is_equal(0)
	assert_int(ctx["brace_models"]).is_equal(0)
	assert_int(ctx["parry_dice"]).is_equal(0)
