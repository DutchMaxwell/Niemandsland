extends GdUnitTestSuite
## one-core-beats/human-door: a human activation the core resolved (its End, or its shot) does not run the beats the core
## resolves and lands on the table a second time. The core runs Mend / Breath Attack in the activation it resolves
## (sim.rs, the activation's beats, no `paid` on the human transcript); `unit_activated` then reached
## `_on_solo_human_activated`, whose table beats are guarded only by table stamps (`mend_round`, `breath_round`) the core does
## not land - so the bearer healed / breathed twice.
## Real: the main scene, NmlCore, the human session (the card's Activate), the radial End (`_toggle_activation`), the Fire!
## door (`_run_human_attack` -> CoreActivation.human_shoot -> `_solo_complete_human_attack`), the live deny slice.
## Seats: solo (AI seat 2), hotseat Automatic (no AI seat, its core switch on), online owner (a room with an AI seat, the
## transport recorded), and the agreed online room (no AI seat: the table never ran Mend there - a parity witness).
## Constructed: the Mend patient is a Tough(6) model with 5 wounds lost, so after one D3 heal the table still finds a patient
## (with one wound lost the table finds none and main reads once by accident).
## RED (on main): the Mend die (1 die at 1+) and the "Mend:" line twice in the solo, hotseat and online-owner seats, after the
## End and after the shot, also when the healer's End or shot ends the round inside the door (hotseat); the Breath trigger die
## (1 die at 2+) and line twice in the same seats. The agreed room (no AI seat) reads once on main too: its table never ran
## Mend or Breath.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "models": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "battle_brothers", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
const NO_BEAT_GROUP := "user://core_human_beats_no_group.json"


## The REAL NetworkManager with its transport swapped out (core_activation_mp_test's shape): nothing leaves the test.
class WireNet extends "res://scripts/network_manager.gd":
	var wire: Array = []
	func is_multiplayer_active() -> bool:
		return true
	func _validate_rpc_ready(_context: String = "") -> bool:
		return true
	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		wire.append({"t": type, "p": payload, "to": target_peer})
		return true
	func slot_has_human_peer(_slot: int) -> bool:
		return false
	func get_my_peer_id() -> int:
		return 1
	func get_my_player_slot() -> int:
		return 1


class ErrLogger extends Logger:
	var errs: PackedStringArray = PackedStringArray()

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _editor_notify: bool,
			_error_type: int, _script_backtrace: Array) -> void:
		errs.append(rationale if not rationale.is_empty() else code)

	func _log_message(_message: String, _error: bool) -> void:
		pass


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
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)   # a human defender (hotseat) rolls its saves without the card
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()


func after_test() -> void:
	CoreActivation.reset_all(_main)
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	if FileAccess.file_exists(NO_BEAT_GROUP):
		DirAccess.remove_absolute(NO_BEAT_GROUP)
	if _main != null:
		_main.network_manager = _real_net
		_main.radial_menu_controller.network_manager = _real_net
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _seat(seat: String) -> void:
	if seat == "online" or seat == "room":
		var net: WireNet = auto_free(WireNet.new())
		net.army_manager = _main.opr_army_manager
		_main.network_manager = net
		_main.radial_menu_controller.network_manager = net
	if seat == "solo" or seat == "online":
		SoloHarness.start(_main, [2], 1)
	else:
		_main.solo_ai_slots = {}
		SoloHarness.fresh_hotseat_turn(_main)
		SoloHarness.controller(_main)
		SoloHarness.turn_token(_main, 1)


func _unit(pid: int, unit_name: String, x_in: float, rules: Array, faction: String, tough := 1) -> GameUnit:
	var u := ParityTable._make_unit(_main, SIDE.merged({"player": pid, "name": unit_name, "x_in": x_in, "rules": rules,
		"faction_folder": faction, "tough": tough}, true), RIFLE)
	for m in u.models:
		(m as ModelInstance).node.set_meta("model_instance", m)
	return u


## One human activation of a `beat` bearer in `seat`, ended by `leg`: "end" = Activate then the radial End (the core's End
## resolves it), "shot" = Activate then Fire! at the foe (the core's shot resolves it, the attack completes the activation).
## Returns the dice the tray threw ("count@target"), the battle-log lines, and whether the core took the bearer.
func _activation(seat: String, leg: String, beat: String, seed_n: int) -> Dictionary:
	_seat(seat)
	var bearer: GameUnit
	var foe: GameUnit
	var patient: ModelInstance = null
	if beat == "Mend":
		bearer = _unit(1, "Healer", 0.0, ["Mend"], "battle_brothers")
		patient = _unit(1, "Ally", 1.0, [], "battle_brothers", 6).models[0]
		patient.wounds_current = 1   # 5 lost: one D3 heal leaves a patient
		foe = _unit(2, "Foe", 12.0, [], "battle_brothers")
	else:
		bearer = _unit(1, "Breather", 0.0, [beat], "alien_hives")
		_unit(1, "Second", -3.0, [], "alien_hives")   # P1 keeps an unspent unit: no round end inside the door
		foe = _unit(2, "Foe", 4.0, [], "battle_brothers", 3)   # Tough(3): the core's breath (3 hits at most) leaves a target
	if seat == "solo" or seat == "online":
		foe.is_activated = true   # no AI reply
	_main.seed_tray_rng(seed_n)
	var dice: Array = []
	var lines: Array = []
	var roll := func(_total: int) -> void: dice.append(SoloHarness.tray_roll(_main))
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.dice_roller_control.roll_finnished.connect(roll)
	_main.battle_log.entry_added.connect(tap)
	var taken: bool = CoreActivation.is_core_unit(_main, bearer)
	var opened: bool = await E2EBoot.start_activation(_main, bearer)
	if leg == "end":
		await _main.radial_menu_controller._toggle_activation({"game_unit": bearer})
	else:
		await SoloHarness.fire(_main, bearer, foe)
	await E2EBoot.settle(get_tree(), 8)
	_main.dice_roller_control.roll_finnished.disconnect(roll)
	_main.battle_log.entry_added.disconnect(tap)
	return {"taken": taken and opened, "activated": bearer.is_activated, "dice": dice, "lines": lines,
		"healed": patient.wounds_current - 1 if patient != null else 0}


func _count(xs: Array, pred: Callable) -> int:
	return xs.filter(pred).size()


func _assert_once(r: Dictionary, what: String, die: String, line_head: String) -> void:
	var text := "\n".join(r["lines"])
	assert_bool(bool(r["taken"]) and bool(r["activated"])).override_failure_message(
		"%s: the core did not take the bearer or the activation did not end (%s)\n%s" % [what, r, text]).is_true()
	assert_int(_count(r["dice"], func(d: String) -> bool: return d == die)).override_failure_message(
		"%s: the beat die %s rolled more or less than once (dice %s)\n%s" % [what, die, r["dice"], text]).is_equal(1)
	assert_int(_count(r["lines"], func(l: String) -> bool: return l.begins_with(line_head))).override_failure_message(
		"%s: the '%s' line is not said once\n%s" % [what, line_head, text]).is_equal(1)


func _mend_once(seat: String, leg: String) -> void:
	var r := await _activation(seat, leg, "Mend", 5)
	_assert_once(r, "%s %s" % [seat, leg], "1@1", "Mend: Healer heals")
	assert_int(int(r["healed"])).override_failure_message("%s %s: the patient healed %d (one D3 = 1..3)" % [seat, leg, r["healed"]]) \
		.is_between(1, 3)


func _breath_once(seat: String, leg: String) -> void:
	_assert_once(await _activation(seat, leg, "Breath Attack", 5), "%s %s" % [seat, leg], "1@2", "Breath Attack: Breather ")


# ---- Mend: Activate -> End (the core's End resolves the activation) ----

func test_solo_end_mends_once(timeout := 240000) -> void:
	await _mend_once("solo", "end")


func test_hotseat_end_mends_once(timeout := 240000) -> void:
	await _mend_once("hotseat", "end")


func test_online_owner_end_mends_once(timeout := 240000) -> void:
	await _mend_once("online", "end")


func test_agreed_room_end_mends_once(timeout := 240000) -> void:
	await _mend_once("room", "end")


# ---- Mend: Activate -> Fire! (the core's shot resolves it; the attack's toggle completes the activation) ----

func test_solo_shot_mends_once(timeout := 240000) -> void:
	await _mend_once("solo", "shot")


func test_hotseat_shot_mends_once(timeout := 240000) -> void:
	await _mend_once("hotseat", "shot")


func test_online_owner_shot_mends_once(timeout := 240000) -> void:
	await _mend_once("online", "shot")


func test_agreed_room_shot_mends_once(timeout := 240000) -> void:
	await _mend_once("room", "shot")


# ---- Mend: the healer is the round's last unspent unit (hotseat), so its End or shot ends the round inside the door ----

## The round end inside the activation door advances the round before `unit_activated` reaches the table beats, so the
## round-keyed mark reads another round: only the session's own mark (`_note_resolved` -> the session's `resolved`) tells
## `_on_solo_human_activated` that the core already mended. The round must be 2 afterwards, so a run where the round did not
## end cannot pass by accident.
func _last_of_round_mends_once(leg: String) -> void:
	_seat("hotseat")
	var healer := _unit(1, "Healer", 0.0, ["Mend"], "battle_brothers")
	var ally := _unit(1, "Ally", 1.0, [], "battle_brothers", 6)
	(ally.models[0] as ModelInstance).wounds_current = 1
	ally.is_activated = true   # the healer is the last unspent unit of the round
	var foe := _unit(2, "Foe", 12.0, [], "battle_brothers")
	foe.is_activated = true
	_main.seed_tray_rng(5)
	assert_bool(CoreActivation.is_core_unit(_main, healer)).override_failure_message("the core did not take the healer").is_true()
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	assert_bool(await E2EBoot.start_activation(_main, healer)).override_failure_message("no session opened").is_true()
	if leg == "end":
		await _main.radial_menu_controller._toggle_activation({"game_unit": healer})
	else:
		await SoloHarness.fire(_main, healer, foe)
	await E2EBoot.settle(get_tree(), 8)
	_main.battle_log.entry_added.disconnect(tap)
	var text := "\n".join(lines)
	assert_int(_main.opr_army_manager.current_round).override_failure_message(
		"%s: the round did not end inside the door\n%s" % [leg, text]).is_equal(2)
	assert_int(_count(lines, func(l: String) -> bool: return l.begins_with("Mend: Healer heals"))).override_failure_message(
		"%s: the 'Mend:' line is not said once\n%s" % [leg, text]).is_equal(1)


func test_hotseat_round_end_inside_the_door_end_mends_once(timeout := 240000) -> void:
	await _last_of_round_mends_once("end")


func test_hotseat_round_end_inside_the_door_shot_mends_once(timeout := 240000) -> void:
	await _last_of_round_mends_once("shot")


# ---- Breath Attack: the trigger die (1 die at 2+) ----

func test_solo_end_breathes_once(timeout := 240000) -> void:
	await _breath_once("solo", "end")


func test_hotseat_end_breathes_once(timeout := 240000) -> void:
	await _breath_once("hotseat", "end")


func test_online_owner_end_breathes_once(timeout := 240000) -> void:
	await _breath_once("online", "end")


func test_solo_shot_breathes_once(timeout := 240000) -> void:
	await _breath_once("solo", "shot")


func test_hotseat_shot_breathes_once(timeout := 240000) -> void:
	await _breath_once("hotseat", "shot")


## The beat of a core call that was NOT taken: a Charge selector at the End (the core's End refuses it, the old door ends the
## activation). One-core-beats DOOR-2b (OD-B1): no table Mend - one "resolve by hand" line names Mend for the players.
## RED: a table Mend call back at the human activation door -> "Mend: Healer heals".
func test_an_end_the_core_did_not_take_names_mend_for_the_players(timeout := 240000) -> void:
	_seat("hotseat")
	var healer := _unit(1, "Healer", 0.0, ["Mend"], "battle_brothers")
	var patient: ModelInstance = _unit(1, "Ally", 1.0, [], "battle_brothers", 6).models[0]
	patient.wounds_current = 1
	_unit(2, "Foe", 12.0, [], "battle_brothers")
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	assert_bool(await E2EBoot.start_activation(_main, healer)).is_true()
	_main.object_manager.set_movement_cap(CoreActivation.CAP_CHARGE)
	await _main.radial_menu_controller._toggle_activation({"game_unit": healer})
	await E2EBoot.settle(get_tree(), 8)
	_main.battle_log.entry_added.disconnect(tap)
	assert_bool(CoreActivation.resolved_by_core(_main, healer)).override_failure_message("no core call answered done").is_false()
	assert_bool(healer.is_activated).is_true()
	assert_int(_count(lines, func(l: String) -> bool: return l.begins_with("Mend: Healer heals"))).override_failure_message(
		"the table's Mend ran\n%s" % "\n".join(lines)).is_equal(0)
	assert_int(_count(lines, func(l: String) -> bool: return l.begins_with("Healer: resolve Mend by hand"))).override_failure_message(
		"no resolve-by-hand line\n%s" % "\n".join(lines)).is_equal(1)


## The same in the solo seat (the alternation branch of the human activation door).
func test_a_solo_end_the_core_did_not_take_names_mend_for_the_players(timeout := 240000) -> void:
	_seat("solo")
	var healer := _unit(1, "Healer", 0.0, ["Mend"], "battle_brothers")
	var patient: ModelInstance = _unit(1, "Ally", 1.0, [], "battle_brothers", 6).models[0]
	patient.wounds_current = 1
	_unit(2, "Foe", 12.0, [], "battle_brothers")
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	assert_bool(await E2EBoot.start_activation(_main, healer)).is_true()
	_main.object_manager.set_movement_cap(CoreActivation.CAP_CHARGE)
	await _main.radial_menu_controller._toggle_activation({"game_unit": healer})
	await E2EBoot.settle(get_tree(), 8)
	_main.battle_log.entry_added.disconnect(tap)
	assert_bool(CoreActivation.resolved_by_core(_main, healer)).override_failure_message("no core call answered done").is_false()
	assert_bool(healer.is_activated).is_true()
	assert_int(_count(lines, func(l: String) -> bool: return l.begins_with("Mend: Healer heals"))).override_failure_message(
		"the table's Mend ran\n%s" % "\n".join(lines)).is_equal(0)
	assert_int(_count(lines, func(l: String) -> bool: return l.begins_with("Healer: resolve Mend by hand"))).override_failure_message(
		"no resolve-by-hand line\n%s" % "\n".join(lines)).is_equal(1)


## The mark: the round of the combat unit, kept through an un-mark and a re-mark of the same round and through the Cancel of
## the re-opened activation (one-core-beats 2.3), gone with the round advance (`close_all`), `reset_all` (a load) and in
## another round.
func test_the_mark_keeps_through_a_re_mark_and_clears_with_cancel_round_and_reset(timeout := 240000) -> void:
	_seat("solo")
	var healer := _unit(1, "Healer", 0.0, ["Mend"], "battle_brothers")
	var patient: ModelInstance = _unit(1, "Ally", 1.0, [], "battle_brothers", 6).models[0]
	patient.wounds_current = 1
	_unit(2, "Foe", 12.0, [], "battle_brothers").is_activated = true
	assert_bool(CoreActivation.resolved_by_core(_main, healer)).is_false()
	await E2EBoot.start_activation(_main, healer)
	await _main.radial_menu_controller._toggle_activation({"game_unit": healer})   # End
	await E2EBoot.settle(get_tree(), 8)
	assert_bool(healer.is_activated and CoreActivation.resolved_by_core(_main, healer)) \
		.override_failure_message("no mark after the core's End").is_true()
	await _main.radial_menu_controller._toggle_activation({"game_unit": healer})   # un-mark
	await E2EBoot.settle(get_tree(), 4)
	assert_bool(not healer.is_activated and CoreActivation.resolved_by_core(_main, healer)) \
		.override_failure_message("the un-mark dropped the mark").is_true()
	assert_bool(await E2EBoot.start_activation(_main, healer)).override_failure_message("the re-mark opened no session").is_true()
	assert_bool(CoreActivation.resolved_by_core(_main, healer)).override_failure_message("the re-mark dropped the mark").is_true()
	_main.core_activation_cancel(healer)
	assert_bool(CoreActivation.resolved_by_core(_main, healer)).override_failure_message(
		"the Cancel of the re-opened activation dropped the earlier activation's mark").is_true()
	CoreActivation._note_resolved(_main, healer)
	CoreActivation.close_all(_main)
	assert_bool(CoreActivation.resolved_by_core(_main, healer)).override_failure_message("close_all kept the mark").is_false()
	CoreActivation._note_resolved(_main, healer)
	CoreActivation.reset_all(_main)
	assert_bool(CoreActivation.resolved_by_core(_main, healer)).override_failure_message("reset_all kept the mark").is_false()
	CoreActivation._note_resolved(_main, healer)
	_main.opr_army_manager.current_round = 2
	assert_bool(CoreActivation.resolved_by_core(_main, healer)).override_failure_message("a mark of round 1 reads in round 2").is_false()


## Hotseat: the core's End resolved the Healer's activation (its Mend ran once); un-mark, re-mark and End it again, or
## Cancel the re-opened activation and End it by a path the core does not take (a Charge). One-core-beats 2.3: the core
## does not run the activation a second time, and the Cancel keeps the earlier activation's mark, so neither End heals
## again or names Mend for the players. RED: `cancel` erasing the round mark; `end` taking a re-opened activation.
func _re_opened(leg: String) -> Dictionary:
	_seat("hotseat")
	var healer := _unit(1, "Healer", 0.0, ["Mend"], "battle_brothers")
	if leg == "split":   # a second weapon: the declared split fires the Rifle at Foe and the Pistol at Near
		var pistol := OPRApiClient.OPRWeapon.new()
		pistol.name = "Pistol"
		pistol.range_value = 12
		pistol.attacks = 1
		pistol.count = 1
		(healer.source_data as OPRApiClient.OPRUnit).weapons.append(pistol)
	var patient: ModelInstance = _unit(1, "Ally", 1.0, [], "battle_brothers", 6).models[0]
	patient.wounds_current = 1
	_unit(1, "Second", -3.0, [], "battle_brothers")   # P1 keeps an unspent unit: no round end, the mark stays this round's
	var foe := _unit(2, "Foe", 12.0, [], "battle_brothers")
	var near := _unit(2, "Near", 4.0, [], "battle_brothers")
	for u in [foe, near]:
		u.is_activated = true   # P2 is spent: the turn stays with P1 for the un-mark
	_main.seed_tray_rng(5)
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	await E2EBoot.start_activation(_main, healer)
	await _main.radial_menu_controller._toggle_activation({"game_unit": healer})   # End: the core resolves it
	await E2EBoot.settle(get_tree(), 8)
	var first: bool = healer.is_activated and CoreActivation.resolved_by_core(_main, healer)
	var healed_first: int = patient.wounds_current
	await _main.radial_menu_controller._toggle_activation({"game_unit": healer})   # un-mark
	await E2EBoot.settle(get_tree(), 4)
	var reopened: bool = await E2EBoot.start_activation(_main, healer)   # re-mark
	var kept := true
	var charges := CoreActivation.human_charges
	if leg == "cancel":
		_main.core_activation_cancel(healer)
		kept = CoreActivation.resolved_by_core(_main, healer)
		await E2EBoot.start_activation(_main, healer)
		_main.object_manager.set_movement_cap(CoreActivation.CAP_CHARGE)
	elif leg == "shot":
		await SoloHarness.fire(_main, healer, near)
	elif leg == "split":
		await SoloHarness.split_fire(_main, healer, foe, near, ["Pistol"])
	elif leg == "charge":
		await SoloHarness.human_charge(_main, healer, near)
	await E2EBoot.settle(get_tree(), 8)
	var refused := _count(lines, func(l: String) -> bool: return l.begins_with("Healer already activated this round"))
	if not healer.is_activated:
		await _main.radial_menu_controller._toggle_activation({"game_unit": healer})   # the second End
	await E2EBoot.settle(get_tree(), 8)
	_main.battle_log.entry_added.disconnect(tap)
	return {"first": first, "reopened": reopened, "kept": kept, "activated": healer.is_activated, "lines": lines,
		"healed_again": patient.wounds_current - healed_first, "refused": refused,
		"charged_again": CoreActivation.human_charges - charges}


func _assert_mends_once(r: Dictionary, what: String) -> void:
	var text := "\n".join(r["lines"])
	assert_bool(bool(r["first"]) and bool(r["reopened"]) and bool(r["activated"])).override_failure_message(
		"%s: the core's End, the re-mark or the second End did not happen (%s)\n%s" % [what, r, text]).is_true()
	assert_int(_count(r["lines"], func(l: String) -> bool: return l.begins_with("Mend: Healer heals"))).override_failure_message(
		"%s: Mend did not heal exactly once\n%s" % [what, text]).is_equal(1)
	assert_int(int(r["healed_again"])).override_failure_message("%s: the patient healed again" % what).is_equal(0)
	assert_int(_count(r["lines"], func(l: String) -> bool: return l.begins_with("Healer: resolve Mend by hand"))) \
		.override_failure_message("%s: the second End names the spent Mend for the players\n%s" % [what, text]).is_equal(0)


func test_hotseat_a_re_marked_activation_is_not_run_again_by_the_core(timeout := 240000) -> void:
	_assert_mends_once(await _re_opened("end"), "re-mark, End")


## Each core door that would run the activation (its Start beats, then the attack) refuses the re-opened one with
## one line, so Mend does not heal again and no second charge runs. RED: a door without the shared guard (`refuses_re_run`).
func _assert_door_refuses(leg: String) -> void:
	var r := await _re_opened(leg)
	_assert_mends_once(r, "re-mark, %s" % leg)
	assert_int(int(r["refused"])).override_failure_message("re-mark, %s: the door did not refuse with one line\n%s" % [
		leg, "\n".join(r["lines"])]).is_equal(1)
	assert_int(int(r["charged_again"])).override_failure_message("re-mark, %s: the core charged again" % leg).is_equal(0)


func test_hotseat_a_re_marked_activation_cannot_shoot_again(timeout := 240000) -> void:
	await _assert_door_refuses("shot")


func test_hotseat_a_re_marked_activation_cannot_split_its_shot_again(timeout := 240000) -> void:
	await _assert_door_refuses("split")


func test_hotseat_a_re_marked_activation_cannot_charge_again(timeout := 240000) -> void:
	await _assert_door_refuses("charge")


func test_hotseat_a_cancel_of_a_re_opened_activation_keeps_the_earlier_mark(timeout := 240000) -> void:
	var r := await _re_opened("cancel")
	assert_bool(bool(r["kept"])).override_failure_message("the Cancel dropped the earlier activation's mark").is_true()
	_assert_mends_once(r, "re-mark, Cancel, Charge End")


## REPORT ONLY (feeds the Precision Tag owner-choice step): a human Precision Tag bearer through the core (the beat deny group
## cut from a copy of the slice, as the deny-lift step will), Start then End in the solo seat. Prints the markers each enemy
## carries afterwards (the core's automatic pick, then the table's own Precision Tag beat, which this step leaves running) and
## the land_delta defects reported meanwhile. Asserts only that the probe ran.
func test_report_a_human_precision_tag_bearer_through_the_core(timeout := 240000) -> void:
	var cfg: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CoreSlice.DENY_PATH))
	(cfg["groups"] as Dictionary).erase("pre_attack_beat_twice")
	var f := FileAccess.open(NO_BEAT_GROUP, FileAccess.WRITE)
	f.store_string(JSON.stringify(cfg))
	f.close()
	CoreSlice.path_override = NO_BEAT_GROUP
	CoreSlice.reset_cache()
	_seat("solo")
	var tagger := _unit(1, "Tagger", 0.0, ["Precision Tag"], "jackals")
	_unit(1, "Second", -3.0, [], "jackals")
	var near := _unit(2, "Near", 10.0, [], "battle_brothers")
	var far := _unit(2, "Far", 14.0, [], "battle_brothers")
	near.is_activated = true
	far.is_activated = true
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	var log := ErrLogger.new()
	OS.add_logger(log)
	var taken: bool = CoreActivation.is_core_unit(_main, tagger)
	await E2EBoot.start_activation(_main, tagger)
	await _main.radial_menu_controller._toggle_activation({"game_unit": tagger})
	await E2EBoot.settle(get_tree(), 8)
	OS.remove_logger(log)
	_main.battle_log.entry_added.disconnect(tap)
	var errs := Array(log.errs).filter(func(e: String) -> bool: return e.contains("land_delta"))
	print("PRECISION TAG PROBE: core takes the bearer %s, activated %s, tag_markers Near %d Far %d, land_delta errors %d %s, lines %s" % [
		taken, tagger.is_activated, int(near.unit_properties.get("tag_markers", 0)), int(far.unit_properties.get("tag_markers", 0)),
		errs.size(), errs, lines.filter(func(l: String) -> bool: return l.begins_with("Precision Tag"))])
	assert_bool(tagger.is_activated).override_failure_message("the probe's activation did not end").is_true()
