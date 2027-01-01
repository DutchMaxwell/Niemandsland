extends GdUnitTestSuite
## Shoot-target DOOR from the player's side: the targeting click (main._solo_targeting_input, the handler the mouse feeds)
## asks the rules core whether the pick is legal (CoreActivation.shoot_verdict on the unit's open activation) on every
## seat that shoots: solo, hot-seat and both seats of an online room (the tutorial walk is e2e_game_school_ch5_test).
## Each seat: Activate on the card, Shoot on the radial, a real click on the target. The refused pick (a unit whose only
## gun is a spent Limited weapon) fires nothing and the battle log says why; the door's counter proves the core answered.
## RED on main: the table's range + sight maths ignores Limited, so the pick is let through (no refusal line).
## Real: the main scene, the radial and card doors, the pick ray, NmlCore. Constructed: the units and the room's wire.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const GUEST_PEER := 7


## The real NetworkManager with its transport recorded instead of sent (e2e_one_core_room_lifecycle_test's WireNet),
## seated on `slot`: the host on 1, the guest on 2.
class SeatNet extends "res://scripts/network_manager.gd":
	var slot := 1
	func is_multiplayer_active() -> bool:
		return true
	func _validate_rpc_ready(_context: String = "") -> bool:
		return true
	func send_command(_type: String, _payload: Variant = {}, _target_peer: int = 0) -> bool:
		return true
	func slot_has_human_peer(_slot: int) -> bool:
		return false
	func get_my_peer_id() -> int:
		return 1 if slot == 1 else GUEST_PEER
	func get_my_player_slot() -> int:
		return slot


var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Node


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.no_autosave(_main)


func after_test() -> void:
	CoreActivation.reset_all(_main)
	if _main != null:
		_main.network_manager = _real_net
		_main.radial_menu_controller.network_manager = _real_net
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## A unit of `pid` with the given OPR guns ({name, range, attacks, limited}) at (`x_in`, `z_in`) inches.
func _armed(pid: int, uname: String, x_in: float, guns: Array, z_in := 0.0) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, uname, [Vector3(x_in * INCH, 0, z_in * INCH), Vector3(x_in * INCH, 0, (z_in + 1.2) * INCH)])
	for i in u.models.size():
		(u.models[i] as ModelInstance).model_index = i
	var ws: Array[OPRApiClient.OPRWeapon] = []
	for g in guns:
		var w := OPRApiClient.OPRWeapon.new()
		w.name = str(g["name"])
		w.range_value = int(g.get("range", 24))
		w.attacks = int(g.get("attacks", 1))
		w.count = 2
		if bool(g.get("limited", false)):
			w.special_rules = ["Limited"] as Array[String]
		ws.append(w)
	var src := OPRApiClient.OPRUnit.new()
	src.weapons = ws
	u.source_type = "opr"
	u.source_data = src
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## The target: one REAL spawned miniature (StaticBody3D + collider) so the real pick ray can hit it (e2e_stale_targeting_test).
func _target(pid: int, x_in: float, rules: Array = []) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, "Foe", [Vector3(x_in * INCH, 0, 0)])
	if not rules.is_empty():
		u.unit_properties.merge({"special_rules": rules, "game_system": "gf",
			"faction_folder": "goblin_reclaimers"}, true)
	var m := u.models[0] as ModelInstance
	m.model_index = 0
	var body: Node3D = (_main.object_manager as Object).call("spawn_miniature", m.node.global_position, false)
	body.set_meta("game_unit", u)
	m.node.queue_free()
	m.node = body
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _log_text() -> String:
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


## The player's turn as the mouse plays it: Activate on the card, Shoot on the radial, a left click on `target`.
## Returns the core door's answers during the click.
func _pick(shooter: GameUnit, target: GameUnit) -> int:
	assert_bool(await E2EBoot.start_activation(_main, shooter)).override_failure_message("Activate opened no core session").is_true()
	_main.radial_menu_controller._on_action_selected("solo_shoot", {"game_unit": shooter})
	await _runner.simulate_frames(2)
	assert_bool(SoloHarness.targeting_unit(_main) == shooter).override_failure_message("Shoot armed no targeting").is_true()
	var runs := CoreActivation.target_door_runs
	assert_bool(await SoloHarness.click_target(_main, target)) \
		.override_failure_message("fixture: no clickable point on %s" % target.get_name()).is_true()
	await _runner.simulate_frames(2)
	return CoreActivation.target_door_runs - runs


## The seat's two picks: the spent-Limited gunner is refused with the reason and fires nothing; the rifle's pick is the
## core's yes: the window closes for the attack.
func _seat_case(spent: GameUnit, rifles: GameUnit, target: GameUnit) -> void:
	_main.solo_controller.mark_limited_used(spent, {"name": "Missile"})
	var alive := target.get_alive_count()
	assert_int(await _pick(spent, target)).override_failure_message("the refused pick never asked the core").is_greater(0)
	assert_str(_log_text()).override_failure_message("no refusal line:\n%s" % _log_text()) \
		.contains("%s: no ready ranged weapon: Missile used up" % target.get_name())
	assert_bool(spent.is_activated).override_failure_message("a refused pick spent the activation").is_false()
	assert_int(target.get_alive_count()).is_equal(alive)
	SoloHarness.end_targeting(_main)
	CoreActivation.reset_all(_main)   # the player cancels the refused activation
	var lines: int = _main.battle_log.entries().size()
	assert_int(await _pick(rifles, target)).override_failure_message("the legal pick never asked the core").is_greater(0)
	# Accepted: the targeting window closed for the attack (a refusal keeps it open and logs a line).
	assert_object(SoloHarness.targeting_unit(_main)).override_failure_message("the legal pick was refused:\n%s" % _log_text()).is_null()
	assert_bool(_main.battle_log.entries().slice(lines).any(func(e: Dictionary) -> bool:
		var t := str(e["text"])
		return t.begins_with("%s: " % target.get_name()) and ["out of range", "line of sight", "used up", "rules core"].any(
			func(w: String) -> bool: return t.contains(w)))).override_failure_message("a refusal line for the legal pick").is_false()


func test_solo_the_pick_is_the_cores(timeout := 120000) -> void:
	SoloHarness.start(_main)
	var spent := _armed(1, "Spent", 0.0, [{"name": "Missile", "range": 24, "attacks": 2, "limited": true}])
	var rifles := _armed(1, "Rifles", 0.0, [{"name": "Rifle", "range": 24}], -6.0)
	var foe := _target(2, 10.0)
	await _seat_case(spent, rifles, foe)


func test_hot_seat_the_pick_is_the_cores(timeout := 120000) -> void:
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.solo_ai_slots = {}
	SoloHarness.controller(_main)
	SoloHarness.turn_to(_main, 1)
	assert_bool(SoloHarness.hotseat_automatic(_main)).override_failure_message("fixture: not a hot-seat table").is_true()
	var spent := _armed(1, "Spent", 0.0, [{"name": "Missile", "range": 24, "attacks": 2, "limited": true}])
	var rifles := _armed(1, "Rifles", 0.0, [{"name": "Rifle", "range": 24}], -6.0)
	var foe := _target(2, 10.0)
	await _seat_case(spent, rifles, foe)


## An agreed Automatic online room, seated on `slot`: the shooter is that seat's unit, the target the other seat's.
func _online(slot: int) -> void:
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.solo_ai_slots = {}
	var net: SeatNet = auto_free(SeatNet.new())
	net.slot = slot
	net.army_manager = _main.opr_army_manager
	net.peer_to_slot = {1: 1, GUEST_PEER: 2}
	net.player_names = {GUEST_PEER: "Guest"}
	_main.network_manager = net
	_main.radial_menu_controller.network_manager = net
	SoloHarness.controller(_main)
	SoloHarness.turn_to(_main, slot)
	var other := 3 - slot
	var sign := 1.0 if slot == 1 else -1.0
	var spent := _armed(slot, "Spent", 0.0, [{"name": "Missile", "range": 24, "attacks": 2, "limited": true}])
	var rifles := _armed(slot, "Rifles", 0.0, [{"name": "Rifle", "range": 24}], -6.0)
	var foe := _target(other, 10.0 * sign)
	await _seat_case(spent, rifles, foe)


func test_online_host_seat_the_pick_is_the_cores(timeout := 120000) -> void:
	await _online(1)


func test_online_guest_seat_the_pick_is_the_cores(timeout := 120000) -> void:
	await _online(2)


## The seat's refused sentence: the same row wording on host and guest.
func _online_refusal_sentence(slot: int) -> String:
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.solo_ai_slots = {}
	var net: SeatNet = auto_free(SeatNet.new())
	net.slot = slot
	net.army_manager = _main.opr_army_manager
	net.peer_to_slot = {1: 1, GUEST_PEER: 2}
	net.player_names = {GUEST_PEER: "Guest"}
	_main.network_manager = net
	_main.radial_menu_controller.network_manager = net
	SoloHarness.controller(_main)
	SoloHarness.turn_to(_main, slot)
	var other := 3 - slot
	var sign := 1.0 if slot == 1 else -1.0
	var att := _armed(slot, "Gunners", 0.0, [{"name": "Rifle", "range": 20},
		{"name": "Missile", "range": 24, "limited": true}])
	var foe := _target(other, 12.0 * sign, ["Aircraft"])
	_main.solo_controller.mark_limited_used(att, {"name": "Missile"})
	var lines: int = _main.battle_log.entries().size()
	assert_int(await _pick(att, foe)).override_failure_message("the refused pick never asked the core").is_greater(0)
	var prefix := "%s: " % foe.get_name()
	for e in _main.battle_log.entries().slice(lines):
		var t := str((e as Dictionary)["text"])
		if t.begins_with(prefix): return t.substr(prefix.length())
	return ""


func test_online_host_reads_the_refusal_rows(timeout := 120000) -> void:
	assert_str(await _online_refusal_sentence(1)).is_equal(
		"no weapon can fire: Rifle is out of range (10.7\" > 8\" — Aircraft -12\"); Missile is used up")


func test_online_guest_reads_the_same_refusal_rows(timeout := 120000) -> void:
	assert_str(await _online_refusal_sentence(2)).is_equal(
		"no weapon can fire: Rifle is out of range (10.7\" > 8\" — Aircraft -12\"); Missile is used up")


## Piercing Spotter (army book, GF High Elf Fleets 3.5.3, no page): once per activation the core rolls
## one die against a target within 30" in sight, a 4+ places its marker; friendly attacks may spend
## markers for +AP(X). It rolls before the
## bearer's own attacks; the check's dice-less replay has no face for it, yet the marker only moves AP, never which weapon
## fires, so the check must still answer. RED on main: the click is refused ("the rules core could not check this target").
func test_a_piercing_spotter_bearer_may_shoot_its_pick(timeout := 120000) -> void:
	SoloHarness.start(_main)
	var spotter := _armed(1, "Spotters", 0.0, [{"name": "Rifle", "range": 24}])
	spotter.unit_properties.merge({"special_rules": ["Piercing Spotter"], "game_system": "gf",
		"faction_folder": "high_elf_fleets"}, true)
	var foe := _target(2, 10.0)
	var lines: int = _main.battle_log.entries().size()
	assert_int(await _pick(spotter, foe)).override_failure_message("the pick never asked the core").is_greater(0)
	var said := ""
	for e in _main.battle_log.entries().slice(lines):
		said += str((e as Dictionary)["text"]) + "\n"
	assert_str(said).override_failure_message("the check refused the Spotter's shot:\n%s" % said) \
		.not_contains("could not check this target")
	assert_object(SoloHarness.targeting_unit(_main)).override_failure_message("the pick was refused:\n%s" % said).is_null()
	assert_str(said).override_failure_message("the Spotter's 4+ never rolled with the shot:\n%s" % said) \
		.contains("Piercing Spotter: Spotters ")


## Record the declaration's own lines. The early local targeting check runs before this card opens.
class Declaration extends CombatStage:
	var lines: Array[String] = []

	func collect(line: String) -> void:
		lines.append(line)


func test_ai_volley_explains_each_spent_weapon_once() -> void:
	var stage := Declaration.new()
	stage.force_for_tests = true
	_main.add_child(stage)
	_main.combat_stage = stage
	SoloHarness.start(_main, [1, 2], 1)
	var tank := _armed(2, "Tank", 0.0, [{"name": "Missile", "limited": true},
		{"name": "Rocket", "limited": true}, {"name": "Rifle"}])
	_armed(1, "Foe", 10.0, [{"name": "Rifle"}])
	for weapon in ["Missile", "Rocket"]:
		_main.solo_controller.mark_limited_used(tank, {"name": weapon})
	await SoloHarness.ai_shoot_through_core(_main, {"unit": tank, "moved": false, "action": AiDecision.Action.HOLD})
	var log := _log_text()
	assert_str(log).contains("Tank fires at Foe")
	for weapon in ["Missile", "Rocket"]:
		var notice := "Limited: Tank's %s is used up — once per game" % weapon
		assert_int(log.count(notice)).override_failure_message(log).is_equal(1)
		assert_int(stage.lines.count(notice)).override_failure_message("Keep %s on the combat card" % weapon).is_equal(1)


func test_ai_with_no_ready_gun_still_explains_the_spent_weapon() -> void:
	SoloHarness.start(_main, [1, 2], 1)
	var tank := _armed(2, "Tank", 0.0, [{"name": "Missile", "limited": true}])
	_armed(1, "Foe", 10.0, [{"name": "Rifle"}])
	_main.solo_controller.mark_limited_used(tank, {"name": "Missile"})
	await SoloHarness.ai_shoot_through_core(_main, {"unit": tank, "moved": false, "action": AiDecision.Action.HOLD})
	var log := _log_text()
	assert_int(log.count("Limited: Tank's Missile is used up — once per game")).is_equal(1)
	assert_str(log).not_contains("Tank fires at")
