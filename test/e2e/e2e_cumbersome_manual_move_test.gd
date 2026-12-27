extends GdUnitTestSuite
## A Cumbersome Artillery piece of a real GF list, dragged under Rush pace (10") or sent into a charge by hand,
## warns in the battle log and on the other table; the move stands.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const LIST := "res://test/fixtures/wolf_brothers_3000.json"
const INCH := 0.0254

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _import(names: Array, player: int, cumbersome_name := "") -> Array[GameUnit]:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(LIST))
	data["units"] = (data["units"] as Array).filter(func(u: Dictionary) -> bool: return u["name"] in names)
	for u: Dictionary in data["units"]:
		u["rules"] = (u["rules"] as Array).filter(func(r: Dictionary) -> bool: return r["name"] != "Wolfborn")
		if not cumbersome_name.is_empty():
			u["name"] = cumbersome_name
			(u["rules"] as Array).append({"name": "Cumbersome", "label": "Cumbersome"})
	var had: Array = _t.main.opr_army_manager.game_units.values()
	await _t.import_data(data, player)
	var out: Array[GameUnit] = []
	for u: GameUnit in _t.main.opr_army_manager.game_units.values():
		if u not in had:
			out.append(u)
	return out


func _scene(foe_x: float, gun_x := -10.0) -> GameUnit:
	_t = await SkirmishTable.boot(self, "O")
	var gun := (await _import(["Wolf Heavy Exo-Suit"], 1, "Field Artillery"))[0]
	var foe := (await _import(["Wolf Master Brother"], 2))[0]
	assert_object(gun).is_not_null()
	assert_object(foe).is_not_null()
	for u: GameUnit in [gun, foe]:
		for m: ModelInstance in u.models:
			m.node.add_to_group("miniature")
	(gun.models[0] as ModelInstance).node.global_position = Vector3(gun_x * INCH, 0.0, 0.0)
	(foe.models[0] as ModelInstance).node.global_position = Vector3(foe_x * INCH, 0.0, 0.0)
	await E2EBoot.settle(get_tree())
	assert_bool(CoreActivation.cumbersome(gun)).override_failure_message("the imported piece is not Cumbersome").is_true()
	return gun


func _warned(needle: String) -> bool:
	return _t.lines.any(func(l: String) -> bool: return l.contains("Cumbersome") and l.contains(needle))


func _wire_warned() -> bool:
	for f: Dictionary in _t.net.wire:
		if str(f.get("t", "")) != "rpc" or not (f.get("p") is Dictionary):
			continue
		var p: Dictionary = f["p"]
		if str(p.get("m", "")) != "sync_log_event":
			continue
		var args: Array = p.get("a", [])
		if args.size() > 1 and str(args[1]).contains("Cumbersome"):
			return true
	return false


func test_a_cumbersome_artillery_dragged_10_inches_at_rush_pace_warns_and_stands() -> void:
	var gun := await _scene(20.0, -15.0)
	assert_bool(await _t.start(gun)).override_failure_message("start: %s" % [_t.lines]).is_true()
	_t.net.wire.clear()
	await _t.walk(gun, 10.0, 0.0, CoreActivation.CAP_RUSH)
	var at: Vector3 = (gun.models[0] as ModelInstance).node.global_position
	assert_float(at.x / INCH).override_failure_message("the move stands: %s" % [_t.lines]).is_between(-5.5, -4.5)
	assert_bool(_warned("move stands")).override_failure_message("no Cumbersome warning: %s" % [_t.lines]).is_true()
	assert_bool(_t.toast_shows("Cumbersome")).override_failure_message("no toast on screen").is_true()
	assert_bool(_wire_warned()).override_failure_message("the other table got no Cumbersome line: %s" % [str(_t.net.wire)]).is_true()


func test_a_cumbersome_artillery_sent_into_a_charge_by_hand_warns_and_stands() -> void:
	var gun := await _scene(-5.3)
	assert_bool(await _t.start(gun)).override_failure_message("start: %s" % [_t.lines]).is_true()
	_t.net.wire.clear()
	await _t.walk(gun, 4.3, 0.0, CoreActivation.CAP_CHARGE)
	var at: Vector3 = (gun.models[0] as ModelInstance).node.global_position
	assert_float(at.x / INCH).override_failure_message("the move stands: %s" % [_t.lines]).is_between(-7.5, -6.5)
	assert_bool(_warned("move stands")).override_failure_message("no Cumbersome warning: %s" % [_t.lines]).is_true()
	assert_bool(_t.toast_shows("Cumbersome")).override_failure_message("no toast on screen").is_true()
	assert_bool(_wire_warned()).override_failure_message("the other table got no Cumbersome line: %s" % [str(_t.net.wire)]).is_true()
