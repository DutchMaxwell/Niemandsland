extends GdUnitTestSuite
## GF 3.6.1 p.2 Hero and Battle Brothers, Battleborn. A joined unit rolls one die on its owner's tray.


class Wire extends Node:
	var is_host := true
	var sent := []

	func broadcast_unit_marker(unit: GameUnit, marker: String, on: bool) -> void:
		sent.append([unit.get_name(), marker, on])


class Tray extends "res://scripts/main.gd":
	var seat := ""
	var faces: Array
	var prompts := []

	func _solo_round_start_recovery_rule(_unit: GameUnit) -> Dictionary:
		return {"rule": "Battleborn", "target": 4}

	func _solo_is_ai_unit(_unit: GameUnit) -> bool:
		return seat == "ai"

	func _solo_i_own_unit(_unit: GameUnit) -> bool:
		return seat == "local"

	func _solo_peer_for_slot(_slot: int) -> int:
		return 17

	func _owner_request(peer: int, rq: Dictionary, _seat := 0) -> Dictionary:
		prompts.append([peer, rq.kind, rq.count, rq.target])
		return {"done": true, "faces": faces}

	func _solo_tray_roll(count: int, target: int, owner: String, kind: String = "attack",
			_purpose: String = "", _trap_roll: bool = false, _asked := "") -> Array:
		prompts.append(["ai" if owner.begins_with("AI (") else "local", kind, count, target])
		return faces


func test_the_core_reads_only_the_supplied_recovery_die() -> void:
	var core := CoreActivation.rules_core()
	assert_bool(core.has_method("battleborn_recovered")).is_true()
	if core.has_method("battleborn_recovered"):
		assert_bool(core.battleborn_recovered(PackedInt64Array([3, 6]), 4)).is_false()
		assert_bool(core.battleborn_recovered(PackedInt64Array([4, 6]), 4)).is_true()


func test_one_prompt_one_result_and_one_joined_state_on_each_tray() -> void:
	var table: Tray = auto_free(Tray.new())
	table.opr_army_manager = auto_free(OPRArmyManager.new())
	table.radial_menu_controller = auto_free(RadialMenuController.new())
	var wire: Wire = auto_free(Wire.new())
	table.radial_menu_controller.network_manager = wire
	var host := GameUnit.new()
	var hero := GameUnit.new()
	host.unit_properties = {"name": "Brothers", "player_id": 1}
	hero.unit_properties = {"name": "Captain", "player_id": 1}
	host.unit_id = "host"   # registered under its id, as an imported army is
	hero.unit_id = "hero"
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	table.opr_army_manager.game_units = {"host": host, "hero": hero}
	for seat in ["local", "ai", "remote"]:
		table.seat = seat
		for faces in [[3], [4], []]:
			table.battle_log = auto_free(BattleLog.new())
			table.prompts.clear()
			wire.sent.clear()
			table.faces = faces
			host.is_shaken = true
			hero.is_shaken = true
			await table._solo_battleborn_recovery()
			var expected := "recovers from Shaken (4+)" if faces == [4] else "stays Shaken"
			assert_array(table.prompts).is_equal([[17 if seat == "remote" else seat, "battleborn", 1, 4]])
			assert_bool(host.is_shaken).is_equal(faces != [4])
			assert_bool(hero.is_shaken).is_equal(host.is_shaken)
			for unit: GameUnit in [host, hero]:
				assert_bool(GameUnit.from_dict(unit.to_dict()).is_shaken).is_equal(faces != [4])
			var clears := [["Brothers", "ShakenMarker", false], ["Captain", "ShakenMarker", false]]
			assert_array(wire.sent).is_equal(clears if faces == [4] else [])
			var results := table.battle_log.entries().filter(func(e): return e.text.begins_with("Battleborn:"))
			assert_int(results.size()).is_equal(1)
			assert_str(results[0].text).is_equal("Battleborn: Brothers " + expected)
	hero.unit_properties.erase("attached_to")
