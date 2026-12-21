extends GdUnitTestSuite
## From rules epoch 197 the skirmish auras pick before the first unit deploys on every table the engine resolves
## (`CoreActivation.applies`): a solo table with an AI seat, an Automatic hot-seat table and an Automatic online room; a
## Manual room keeps the battle-start picks. The real core picks (Firefight Dwarf Guilds' Infiltrate Aura: the two dearest
## friendly units), so a picked unit may deploy by Infiltrate. RED: the main hook not calling `AuraPicks.before_deployment`.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "models": 1, "z_step_in": 1.2, "game_system": "gff",
	"faction_folder": "dwarf_guilds", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
const LINE := "Infiltrate: Bearer's Infiltrate Aura also reaches Veteran and Elite (picked before deployment)"


class WireNet extends "res://scripts/network_manager.gd":
	func is_multiplayer_active() -> bool:
		return true
	func _validate_rpc_ready(_context: String = "") -> bool:
		return true
	func send_command(_type: String, _payload: Variant = {}, _target_peer: int = 0) -> bool:
		return true
	func get_my_player_slot() -> int:
		return 1


var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Node
var _epoch_before: int


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	_epoch_before = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	if _main != null:
		_main.network_manager = _real_net
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## Builds the board on the table `seat` ("solo", "hotseat", "online", "manual") at `epoch`, then runs `how`: the hook
## itself, or the roll-off result. Answers who got the grant, the reserve claims and the battle-log lines.
func _picks(seat: String, epoch: int, how := "hook") -> Dictionary:
	AiActRecorder.rules_epoch = epoch
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL if seat == "manual" else RulesAutomation.Level.AUTOMATIC
	if seat == "solo":
		SoloHarness.start(_main, [2], 1)
	else:
		_main.solo_ai_slots = {}
	if seat == "online":
		var net: WireNet = auto_free(WireNet.new())
		net.army_manager = _main.opr_army_manager
		_main.network_manager = net
	var units := {}
	for row in [["Bearer", 1, ["Infiltrate Aura"], 50, 0.0], ["Veteran", 1, [], 60, 4.0], ["Warrior", 1, [], 35, 8.0],
			["Elite", 1, [], 55, 12.0], ["Foe", 2, [], 90, 30.0]]:
		var u: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": row[1], "name": row[0], "x_in": row[4],
			"rules": row[2]}, true), RIFLE)
		u.unit_properties["cost"] = row[3]
		units[row[0]] = u
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	if how == "roll_off":
		SoloHarness.roll_off_decided(_main, 1)
	else:
		SoloHarness.aura_picks_before_deployment(_main)
		SoloHarness.aura_picks_before_deployment(_main)   # a second call (battle start after the roll-off) picks nothing
	_main.battle_log.entry_added.disconnect(tap)
	var granted: Array = []
	var claims: Array = []
	for name in ["Veteran", "Warrior", "Elite"]:
		if (units[name] as GameUnit).unit_properties.get("special_rules", []).has("Infiltrate (aura)"):
			granted.append(name)
		if bool(SoloController.reserve_claim_of(units[name])["reserve"]):
			claims.append(name)
	return {"granted": granted, "claims": claims, "lines": lines.filter(func(l: String) -> bool: return l.begins_with("Infiltrate:"))}


func _assert_picked(r: Dictionary, what: String) -> void:
	assert_array(r["granted"]).override_failure_message("%s: the picks %s" % [what, r]).is_equal(["Veteran", "Elite"])
	assert_array(r["claims"]).override_failure_message("%s: the picks do not deploy by Infiltrate %s" % [what, r]) \
		.is_equal(["Veteran", "Elite"])
	assert_array(r["lines"]).override_failure_message("%s: one line per aura %s" % [what, r]).is_equal([LINE])


func test_a_solo_table_picks_before_deployment_from_197() -> void:
	_assert_picked(_picks("solo", 197), "solo")


func test_an_automatic_hot_seat_table_picks_when_the_roll_off_decides() -> void:
	_assert_picked(_picks("hotseat", 197, "roll_off"), "hot-seat roll-off")


func test_an_automatic_hot_seat_table_picks_before_deployment_from_197() -> void:
	_assert_picked(_picks("hotseat", 197), "hot-seat")


func test_an_automatic_online_room_picks_before_deployment_from_197() -> void:
	_assert_picked(_picks("online", 197), "online")


func test_a_manual_room_keeps_the_battle_start_picks() -> void:
	var r := _picks("manual", 197)
	assert_array(r["granted"]).is_empty()
	assert_array(r["lines"]).is_empty()


func test_at_196_no_table_picks_before_deployment() -> void:
	for seat in ["solo", "hotseat", "online"]:
		var r := _picks(seat, 196)
		assert_array(r["granted"] + r["claims"] + r["lines"]).override_failure_message("%s at 196: %s" % [seat, r]).is_empty()


## Online every table computes the picks itself at the roll-off result. Two table states built from the same shared data
## (the synced unit ids and unit_properties, the second built in the opposite order, as a guest rebuilds a transfer) reach
## the same picks, grants and line. Veteran and Elite cost the same: the core breaks the tie by unit key, not by order.
func test_two_online_tables_from_the_same_shared_data_pick_alike() -> void:
	AiActRecorder.rules_epoch = 197
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.solo_ai_slots = {}
	var net: WireNet = auto_free(WireNet.new())
	net.army_manager = _main.opr_army_manager
	_main.network_manager = net
	var rows := [["Bearer", 1, ["Infiltrate Aura"], 50, 0.0], ["Veteran", 1, [], 60, 4.0], ["Warrior", 1, [], 35, 8.0],
		["Elite", 1, [], 60, 12.0], ["Scout", 1, [], 55, 16.0], ["Foe", 2, [], 90, 30.0]]
	var shared := []   # [unit_id, unit_properties] as the wire carries them, before any pick
	for row in rows:
		var u: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": row[1], "name": row[0], "x_in": row[4],
			"rules": row[2]}, true), RIFLE)
		u.unit_properties["cost"] = row[3]
		shared.append([u.unit_id, u.unit_properties.duplicate(true)])
	var tables := []
	for order in [shared, shared.duplicate()]:
		if not tables.is_empty():
			order.reverse()
			for entry in shared:   # the second table: fresh units with the shared identity and properties
				_main.opr_army_manager.game_units.erase(entry[0])
			for entry in order:
				var row: Array = rows.filter(func(r: Array) -> bool: return r[0] == entry[1]["name"])[0]
				var u: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": row[1], "name": row[0], "x_in": row[4],
					"rules": row[2]}, true), RIFLE)
				_main.opr_army_manager.game_units.erase(u.unit_id)
				u.unit_id = entry[0]
				u.unit_properties = (entry[1] as Dictionary).duplicate(true)
				_main.opr_army_manager.game_units[u.unit_id] = u
		var lines: Array = []
		var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
		_main.battle_log.entry_added.connect(tap)
		SoloHarness.roll_off_decided(_main, 1)
		_main.battle_log.entry_added.disconnect(tap)
		var state := {"lines": lines.filter(func(l: String) -> bool: return l.begins_with("Infiltrate:"))}
		for entry in shared:
			var u: GameUnit = _main.opr_army_manager.game_units[entry[0]]
			state[entry[1]["name"]] = [u.unit_properties.get("special_rules", []).has("Infiltrate (aura)"),
				u.unit_properties.get("aura_picks", {})]
		tables.append(state)
	assert_dict(tables[1]).override_failure_message("the two tables picked differently\n%s\n%s" % tables).is_equal(tables[0])
	assert_array(tables[0]["lines"]).has_size(1)
	assert_bool(bool(tables[0]["Veteran"][0]) and bool(tables[0]["Elite"][0]) and not bool(tables[0]["Scout"][0])) \
		.override_failure_message("the two dearest (tied) are not the picks: %s" % tables[0]).is_true()
