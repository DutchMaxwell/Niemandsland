extends GdUnitTestSuite
## A rule one model's item gives counts that model, at the real table with units from the real offline import: a charge by
## three riders, one with the Impact item, rolls that item's dice once; the unit it wipes out had one model with the
## Vengeance item and gives one marker. Below 199 both count every model, as recorded.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const LIST := "user://carrier_counts_%s.json"

var _t: SkirmishTable
var _epoch: int


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch   # the older-game case must not leave its version to the next suite
	if _t != null:
		_t.teardown()
	_t = null


## A list of one three-model unit whose first model alone has `item` with `rule`, written to a file for the import.
func _list(unit: String, quality: int, attacks: int, item: String, rule: Dictionary) -> String:
	var data := {"id": unit, "name": unit, "gameSystem": "gf", "units": [{"id": unit, "selectionId": unit, "name": unit,
		"size": 3, "cost": 0, "quality": quality, "defense": 6, "rules": [], "items": [], "loadout": [
		{"name": "Blade", "type": "ArmyBookWeapon", "count": 3, "range": 0, "attacks": attacks, "label": "Blade",
			"specialRules": [{"name": "AP", "rating": 4, "label": "AP(4)"}]},
		{"name": item, "type": "ArmyBookItem", "count": 1, "label": item, "content": [rule]}]}]}
	var path := LIST % unit
	FileAccess.open(path, FileAccess.WRITE).store_string(JSON.stringify(data))
	return path


## The list through the real offline import and spawn, for `player`.
func _import(path: String, player: int, book: String) -> void:
	var am: OPRArmyManager = _t.main.opr_army_manager
	var army: OPRApiClient.OPRArmy = am.api_client.build_army_offline(JSON.parse_string(FileAccess.get_file_as_string(path)))
	army.player_id = player
	army.faction_folder = book   # Vengeance is a rule of one faction's book; without it the core leaves it off
	am.armies[player] = army
	await am.spawn_army(army)


## `player`'s one unit, its models in a column at `x_in`.
func _unit(player: int, x_in: float) -> GameUnit:
	var am: OPRArmyManager = _t.main.opr_army_manager
	am.settle_spawn_drop()
	var u: GameUnit = am.get_game_units_for_player(player)[0]
	for i in u.models.size():
		(u.models[i] as ModelInstance).node.global_position = Vector3(x_in, 0.0, 1.5 * i) * SkirmishTable.INCH
	return u


## The battle log of the riders' charge.
func _charge(epoch: int) -> Array:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(epoch)
	await _import(_list("Riders", 2, 20, "Spiked Ram", {"name": "Impact", "type": "ArmyBookRule", "rating": 3}), 1, "alien_hives")
	await _import(_list("Sworn", 5, 1, "Oath Stone", {"name": "Vengeance", "type": "ArmyBookRule"}), 2, "eternal_dynasty")
	var riders := _unit(1, -5.0)
	var sworn := _unit(2, 5.0)
	await _t.start(riders)
	await _t.walk(riders, 9.0, 0.0, CoreActivation.CAP_CHARGE)
	await _t.aim(riders, sworn, true)
	await E2EBoot.settle(get_tree())
	assert_int(sworn.get_alive_count()).override_failure_message("\n".join(_t.lines)).is_equal(0)
	return _t.lines.filter(func(l: String) -> bool: return "Impact(" in l or "Vengeance" in l)


func test_the_items_impact_and_vengeance_count_their_model() -> void:
	var said: Array = await _charge(AiActRecorder.EPOCH_199_MARK_GRANTS)
	assert_array(said.filter(func(l: String) -> bool: return "Impact(3) rolls 3 dice" in l)).is_not_empty()
	assert_array(said.filter(func(l: String) -> bool: return "falls — 1 Vengeance marker " in l)).override_failure_message(str(said)).is_not_empty()


func test_an_older_game_counts_every_model() -> void:
	var said: Array = await _charge(AiActRecorder.EPOCH_199_MARK_GRANTS - 1)
	assert_array(said.filter(func(l: String) -> bool: return "Impact(3) rolls 9 dice" in l)).override_failure_message(str(said)).is_not_empty()
	assert_array(said.filter(func(l: String) -> bool: return "falls — 3 Vengeance marker" in l)).override_failure_message(str(said)).is_not_empty()
