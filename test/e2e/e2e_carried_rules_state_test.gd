extends GdUnitTestSuite
## A rule one model's item gives: the state entry says which living model carries it and how many models had it when the
## game began, and the core keeps both. A made-up list, read by the real offline import.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const LIST := {"id": "carried", "name": "carried", "gameSystem": "gf", "units": [{"id": "u1", "selectionId": "u1", "name": "Riders",
	"size": 3, "cost": 0, "quality": 4, "defense": 4, "rules": [{"name": "Fast", "label": "Fast"}], "items": [], "loadout": [
	{"name": "Blade", "type": "ArmyBookWeapon", "count": 3, "range": 0, "attacks": 1, "specialRules": [], "label": "Blade (A1)"},
	{"name": "Spiked Ram", "type": "ArmyBookItem", "count": 1, "label": "Spiked Ram (Impact(3))",
		"content": [{"name": "Impact", "type": "ArmyBookRule", "rating": 3}]}]}]}

var _t: SkirmishTable
var _epoch := 0


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch


func after_test() -> void:
	if _t != null:
		_t.teardown()
	AiActRecorder.rules_epoch = _epoch
	_t = null


func _spawn() -> GameUnit:
	_t = await SkirmishTable.boot(self, "H")
	var am: OPRArmyManager = _t.main.opr_army_manager
	var army: OPRApiClient.OPRArmy = am.api_client.build_army_offline(LIST)
	army.player_id = 1
	am.armies[1] = army
	await am.spawn_army(army)
	await get_tree().create_timer(OPRArmyManager.TRAY_DROP_DURATION + 0.3).timeout
	for u: GameUnit in am.get_all_game_units():
		if u.models.size() == 3:
			E2EBoot.place_unit_at(u, Vector3.ZERO)
			return u
	return null


## The unit's state entry as the table hands it to the core.
func _entry(u: GameUnit) -> Dictionary:
	var state: Dictionary = BattleSim.capture(_t.main.opr_army_manager)
	return (BattleSim.state_to_plain(state)["units"] as Dictionary)[u.unit_id]


## The entry after the core has read it and written it back.
func _through_the_core(u: GameUnit) -> Dictionary:
	var core: Object = ClassDB.instantiate("NmlCore")
	var state: Dictionary = BattleSim.capture(_t.main.opr_army_manager)
	var head: Dictionary = AiActRecorder._header_line(state, Callable())   # the rules version travels in it, as at the door
	head["terrain"] = {}
	assert_bool(core.set_game_header(head)).override_failure_message(str(core.last_error())).is_true()
	var h: int = int(core.capture_plain(BattleSim.state_to_plain(state)))
	assert_int(h).override_failure_message(str(core.last_error())).is_not_equal(0)
	var out: Dictionary = core.plain_of(h)
	core.release(h)
	return (out["units"] as Dictionary)[u.unit_id]


func _carries(entry: Dictionary) -> Array:
	return (entry["kits"] as Array).map(func(k: Dictionary) -> Array: return k.get("carries", []))


func test_the_carrier_and_the_number_at_the_start_reach_the_core() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_199_MARK_GRANTS
	var u: GameUnit = await _spawn()
	assert_object(u).is_not_null()
	var carriers := u.models.filter(func(m: ModelInstance) -> bool: return m.properties.get("equipment", []).has("Spiked Ram"))
	assert_int(carriers.size()).is_equal(1)
	for entry: Dictionary in [_entry(u), _through_the_core(u)]:
		assert_array(_carries(entry).filter(func(c: Array) -> bool: return not c.is_empty())).is_equal([["Impact"]])
		assert_dict(entry.get("carried_rules", {})).is_equal({"Impact": 1})
	(carriers[0] as ModelInstance).is_alive = false
	for entry: Dictionary in [_entry(u), _through_the_core(u)]:
		assert_array(_carries(entry)).is_equal([[], []])
		assert_dict(entry.get("carried_rules", {})).is_equal({"Impact": 1})
	# A load brings the fallen model back into the unit with its equipment, so the number at the start stays.
	var loaded := GameUnit.from_dict(JSON.parse_string(JSON.stringify(u.to_dict())))
	assert_int(loaded.get_alive_count()).is_equal(2)
	assert_dict(AuraPicks.carried_entry(loaded)).is_equal({"carried_rules": {"Impact": 1}})


func test_an_older_game_says_nothing() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_199_MARK_GRANTS - 1
	var u: GameUnit = await _spawn()
	for entry: Dictionary in [_entry(u), _through_the_core(u)]:
		assert_bool(entry.has("carried_rules")).is_false()
		assert_array(_carries(entry)).is_equal([[], [], []])
