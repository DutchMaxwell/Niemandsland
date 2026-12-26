extends GdUnitTestSuite
## GF / AoF army books 3.6.1: "<X> Aura" gives X to its bearer and the bearer's unit. The owner may take any model off; when
## nobody picks, from 199 (`EPOCH_199_MARK_GRANTS`) the last living carrier goes after every other model that can go.
## Real: main.tscn, the player's shot, the core's dice and landing. Constructed: a line of models with 1 inch gaps, the banner
## at one end, a special weapon at the other.

const EPOCH := 199
const LIST := "res://test/fixtures/card_list_gf_custodian_brothers_1000.json"
const GUN := {"name": "Cannon", "range_in": 48, "attacks": 2, "count": 4, "rules": ["AP(4)"]}

var _t: SkirmishTable
var _epoch0 := 0


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests


## Ten models in a line; the first carries a banner with `aura`, the last a Flamer. The import's aura pass has run.
func _squad(seat: String, system: String, faction: String, aura := "Rapid Charge Aura", epoch := 0) -> GameUnit:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(EPOCH)
	if epoch > 0:
		AiActRecorder.rules_epoch = epoch
	var u := _t.unit(system, 2, "Squad", 10, 1, 12.0, 0.0, {}, [aura])
	u.unit_properties["faction_folder"] = faction
	u.unit_properties["item_grants"] = {"Banner": [aura]}
	for m: ModelInstance in u.models:
		m.properties["weapons"] = [{"name": "Rifle"}]
	(u.models[0] as ModelInstance).properties["equipment"] = ["Banner"]
	(u.models[9] as ModelInstance).properties["weapons"] = [{"name": "Flamer"}]
	OPRArmyManager.expand_auras_of([u], {u: u})
	return u


func _living(u: GameUnit) -> Array:
	return range(u.models.size()).filter(func(i: int) -> bool: return (u.models[i] as ModelInstance).is_alive)


## Eight shots at AP(4), so some of the ten fall and never all.
func _volley(u: GameUnit) -> Array:
	var guns := _t.unit(str(u.unit_properties["game_system"]), 1, "Guns", 4, 1, 0.0, 0.0, GUN)
	guns.unit_properties["quality"] = 2
	u.unit_properties["defense"] = 6
	assert_bool(await _t.start(guns)).is_true()
	await _t.shoot(guns, u)
	var left := _living(u)
	assert_int(left.size()).override_failure_message("\n".join(_t.lines)).is_between(2, 9)
	return left


func test_a_volley_leaves_the_banner_standing(seat: String, system: String, faction: String, test_parameters := [
		["S", "gf", "alien_hives"], ["H", "gf", "eternal_dynasty"], ["O", "gf", "alien_hives"], ["H", "aof", "dark_elves"]]) -> void:
	var left := await _volley(await _squad(seat, system, faction))
	assert_array(left).override_failure_message("%s\n%s" % [left, "\n".join(_t.lines)]).contains([0])


## Regiments take the last rank off, a recorded game keeps its order: the state the core gets has no mark in it.
func test_no_mark_below_199_and_in_regiments(system: String, faction: String, epoch: int, test_parameters := [
		["gf", "alien_hives", 198], ["aofr", "dark_elves", 199]]) -> void:
	var u := await _squad("H", system, faction, "Rapid Charge Aura", epoch)
	for m: ModelInstance in u.models:
		assert_bool(BattleSim._model_kit(m).has("auras")).is_false()


## A second banner makes the first one an ordinary model; its own printed rule or a Hero with the same aura makes both so.
func test_who_is_marked() -> void:
	var u := await _squad("H", "gf", "alien_hives")
	assert_array(BattleSim._model_kit(u.models[0]).get("auras", [])).is_equal(["Rapid Charge Aura"])
	assert_bool(BattleSim._model_kit(u.models[1]).has("auras")).is_false()
	assert_int(CoreActivation.casualty_order(u)[-1]).is_equal(0)
	(u.models[1] as ModelInstance).properties["equipment"] = ["Banner"]
	var order := CoreActivation.casualty_order(u)
	assert_int(mini(order.find(0), order.find(1))).is_equal(7)
	assert_int(maxi(order.find(0), order.find(1))).is_equal(9)
	var hero := _t.unit("gf", 2, "Hero", 1, 3, 12.0, 14.0, {}, ["Hero", "Rapid Charge Aura"])
	EquipmentDistributor.attach_hero_to_unit(hero, u)
	assert_bool(BattleSim._model_kit(u.models[0]).has("auras")).is_false()


## A save from before the marks, or a unit that names no item: nobody is marked and nothing fails.
func test_an_older_save_marks_nobody(missing: String, test_parameters := [["aura_granted"], ["item_grants"], ["equipment"]]) -> void:
	var u := await _squad("H", "gf", "alien_hives")
	u.unit_properties.erase(missing)
	(u.models[0] as ModelInstance).properties.erase(missing)
	assert_bool(BattleSim._model_kit(u.models[0]).has("auras")).is_false()
	assert_int(CoreActivation.casualty_order(u).size()).is_equal(10)


## The import's own units (typed rule lists): one of the three Custodian Brothers has the Guardian Banner.
func test_an_imported_unit_marks_its_banner() -> void:
	AiActRecorder.rules_epoch = EPOCH
	var holder: Node = auto_free(Node.new())
	add_child(holder)
	var units: Dictionary = ModelKitsExport.kits_of_list(JSON.parse_string(FileAccess.get_file_as_string(LIST)), holder)["units"]
	var marks := []
	for key: String in units:
		for kit: Dictionary in units[key]:
			marks += kit.get("auras", [])
	assert_array(marks).is_equal(["Steadfast Aura"])
