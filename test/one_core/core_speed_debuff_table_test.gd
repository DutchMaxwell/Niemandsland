extends GdUnitTestSuite

const PROFILE := {
	"unit_id": "a", "name": "A", "quality": 4, "defense": 4, "tough": 1,
	"wounds_max": [1, 1, 1], "model_count": 3, "caster_value": 0, "base_radius": 0.016,
	"base_shape": "round", "base_w_mm": 25.0, "base_d_mm": 25.0,
	"game_system": "gf", "faction_folder": "battle_brothers", "special_rules": [],
	"item_grants": [], "attached_hero_rules": [],
	"move_bands": {"advance": 6.0, "rush": 12.0}, "weapons": []}


class Relay extends "res://scripts/network_manager.gd":
	var receiver: Node

	func is_multiplayer_active() -> bool:
		return true

	func broadcast_move_trails_undo(owner_slot: int, unit_id: String, drop_id: int) -> void:
		pass

	func _remote_call(method: String, args: Array, target_peer: int = 0) -> void:
		receiver.callv(method, args)
		receiver.callv(method, args)


func _unit(keys: Dictionary) -> Dictionary:
	var u := {
		"player": 1, "alive": 3, "wounds": [1, 1, 1], "radii": [0.016, 0.016, 0.016],
		"positions": [[0.0, 0.0, 0.0], [0.05, 0.0, 0.0], [0.1, 0.0, 0.0]], "profile": PROFILE,
	}
	u.merge(keys, true)
	return u


func test_live_slot_and_number_return_once_and_spend_once() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	assert_bool(core.set_game_header({
		"profiles": {"a": PROFILE}, "terrain": null, "knobs": {"rules_epoch": 247}})).is_true()
	var a := _unit({"model_numbers": [1, 3, 5], "speed_debuff": [[1, 3], [1, 3], [0, 2]]})
	var h := int(core.capture_plain({
		"round": 1, "rounds_total": 4, "scoring": "end", "units": {"a": a}}))
	assert_array(core.plain_of(h).units.a.get("speed_debuff", [])).is_equal([[1, 3]])
	var ring := func(number: int) -> Dictionary:
		if core.has_method("mover_preview"):
			return core.mover_preview(h, "a", number, 0.0)
		return core.move_allowance(h, "a")
	assert_float(ring.call(3).advance).is_equal(4.0)
	assert_float(ring.call(5).advance).is_equal(6.0)
	var tape := [{"t": "begin"}, {"t": "intent", "kind": 1}]
	var r: Dictionary = core.step_activation(h, "a", tape, true)
	core.release(h)
	assert_array(r.get("delta", []).map(func(d): return d.get("speed_debuff"))).is_equal([[]])
	var receipts: Array = r.get("lines", []).filter(func(l): return l.rule == "speed_debuff")
	assert_int(receipts.size()).is_equal(1)
	if receipts.size() == 1:
		assert_str(receipts[0].text).contains("Speed Debuff:").contains("spent")


func test_save_after_a_loss_and_replay_over_the_relay() -> void:
	var unit := GameUnit.new()
	unit.unit_id = "a"
	unit.unit_properties = {
		"player_id": 1, "name": "A", "quality": 4, "defense": 4, "special_rules": [],
		"game_system": "gf", "faction_folder": "battle_brothers", "base_is_oval": false,
		"base_width_mm": 32, "base_depth_mm": 32, "base_size_round": 32, "speed_debuff": [[1, 2]]}
	for k in 3:
		var m := ModelInstance.new()
		m.unit = unit
		m.model_index = k
		m.is_alive = k != 0
		m.wounds_current = 1 if m.is_alive else 0
		unit.models.append(m)
	var loaded := GameUnit.from_dict(JSON.parse_string(JSON.stringify(unit.to_dict())))
	assert_array(loaded.unit_properties.speed_debuff).is_equal([[0.0, 2.0]])   # JSON numbers
	for m in loaded.models:
		m.node = auto_free(Node3D.new())
		add_child(m.node)
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units["a"] = loaded
	var epoch := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 247
	var a: Dictionary = BattleSim.capture(army).units.a
	AiActRecorder.rules_epoch = epoch
	assert_array(a.get("speed_debuff", [])).is_equal([[0, 2]])
	assert_array(a.get("model_numbers", [])).is_equal([2, 3])
	var net = auto_free(preload("res://scripts/network_manager.gd").new())
	net.army_manager = army
	var sender: Relay = auto_free(Relay.new())
	sender.receiver = net
	var original := GameUnit.from_dict(loaded.to_dict())
	var action := UndoManager.MoveTakebackAction.new([], [], [], 1, "a", "A", 1,
		null, sender, null, 0, original)
	original.unit_properties.erase("speed_debuff")
	sender.broadcast_unit_property(original, "speed_debuff", null)
	assert_bool(loaded.unit_properties.has("speed_debuff")).is_false()
	action.undo()
	assert_array(loaded.unit_properties.get("speed_debuff", [])).is_equal([[0, 2]])
	sender.broadcast_unit_property(original, "speed_debuff", null)
	assert_bool(loaded.unit_properties.has("speed_debuff")).is_false()


func test_only_an_array_can_supply_marks() -> void:
	var unit := GameUnit.new()
	unit.unit_properties.speed_debuff = {[0, 1]: true}
	assert_array(unit.live_speed_marks([1])).is_empty()
