extends GdUnitTestSuite
## An old Caster Group save/join at the Caster Group epoch: a pool above six is cut to six once on adoption,
## smaller values stay, the loss is logged once, rating stays ten and Reset cannot refill above the cap.

func _data(models: int, held: int, per_round: int, system := "gf") -> Dictionary:
	var u := GameUnit.new()
	u.unit_id = "u"
	u.unit_properties = {"player_id": 1, "name": "Group", "quality": 4, "defense": 4,
		"special_rules": ["Caster Group"], "game_system": system, "faction_folder": "battle_brothers"}
	for i in models:
		var m := ModelInstance.new()
		m.is_alive = true
		u.models.append(m)
	var data := u.to_dict()
	data["casts_current"] = held
	data["casts_per_round"] = per_round
	return data


func _unit(models: int, special: Array) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = "u"
	u.unit_properties = {"player_id": 1, "name": "Group", "quality": 4, "defense": 4,
		"special_rules": special, "game_system": "gf", "faction_folder": "battle_brothers"}
	for i in models:
		var m := ModelInstance.new()
		m.is_alive = true
		u.models.append(m)
	return u


func test_an_old_pool_above_six_is_cut_to_six_once_on_load_at_246() -> void:
	var saved: int = AiActRecorder.rules_epoch
	var old_live: BattleLog = BattleLog.live
	var log: BattleLog = auto_free(BattleLog.new())
	AiActRecorder.rules_epoch = 246
	BattleLog.live = log
	var first := GameUnit.from_dict(_data(10, 8, 10))
	var rating := first.get_caster_value()
	var lines: int = log.size()
	var texts: Array = log.entries().map(func(e: Dictionary) -> String: return str(e["text"]))
	var again := GameUnit.from_dict(first.to_dict())
	var lines_again: int = log.size()
	var again_held := again.casts_current
	var again_income := again.casts_per_round
	BattleLog.live = old_live
	AiActRecorder.rules_epoch = saved
	assert_int(first.casts_current).is_equal(6)
	assert_int(first.casts_per_round).is_equal(6)
	assert_int(rating).is_equal(10)
	assert_int(lines).is_equal(1)
	assert_str(str(texts[0])).contains("Caster Group")
	assert_str(str(texts[0])).contains("8 to 6")
	assert_int(lines_again).is_equal(1)
	assert_int(again_held).is_equal(6)
	assert_int(again_income).is_equal(6)


func test_a_smaller_pool_and_income_stay_unchanged_on_load() -> void:
	var saved: int = AiActRecorder.rules_epoch
	var old_live: BattleLog = BattleLog.live
	var log: BattleLog = auto_free(BattleLog.new())
	AiActRecorder.rules_epoch = 246
	BattleLog.live = log
	var unit := GameUnit.from_dict(_data(10, 4, 3))
	var held := unit.casts_current
	var income := unit.casts_per_round
	var lines: int = log.size()
	BattleLog.live = old_live
	AiActRecorder.rules_epoch = saved
	assert_int(held).is_equal(4)
	assert_int(income).is_equal(3)
	assert_int(lines).is_equal(0)


func test_below_246_an_old_pool_is_left_alone() -> void:
	var saved: int = AiActRecorder.rules_epoch
	var old_live: BattleLog = BattleLog.live
	var log: BattleLog = auto_free(BattleLog.new())
	AiActRecorder.rules_epoch = 245
	BattleLog.live = log
	var unit := GameUnit.from_dict(_data(10, 8, 10))
	var held := unit.casts_current
	var income := unit.casts_per_round
	unit.reset_caster_points()
	var reset_held := unit.casts_current
	var lines: int = log.size()
	BattleLog.live = old_live
	AiActRecorder.rules_epoch = saved
	assert_int(held).is_equal(8)
	assert_int(income).is_equal(10)
	assert_int(reset_held).is_equal(10)
	assert_int(lines).is_equal(0)


func test_reset_is_bounded_by_the_core_income_for_a_caster_group_at_246() -> void:
	var saved := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 246
	var group := _unit(10, ["Caster Group"])
	group.casts_per_round = 10
	group.casts_current = 0
	group.reset_caster_points()
	var group_held := group.casts_current
	var caster := _unit(1, ["Caster(2)"])
	caster.casts_per_round = 2
	caster.casts_current = 0
	caster.reset_caster_points()
	var caster_held := caster.casts_current
	AiActRecorder.rules_epoch = saved
	assert_int(group_held).is_equal(6)
	assert_int(caster_held).is_equal(2)
