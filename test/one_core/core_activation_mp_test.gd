extends GdUnitTestSuite
## One-core P3 steps 50-52 (N6 b): the digest check between two tables after an activation - the sender (50), the receiver
## (51) and the correction (52). Real: the main scene, its NetworkManager class with only the transport swapped out (every
## frame - the former @rpc calls and the command types alike - lands in ONE ordered list), the NmlCore extension.

const DropLanding := preload("res://test/support/drop_landing.gd")
const SlicePin := preload("res://test/one_core/slice_pin.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const RulesRoomFacade := preload("res://test/support/rules_room_facade.gd")
const OnlineFacade := preload("res://test/support/coop_online_r1_facade.gd")


## The REAL NetworkManager with its transport swapped out: `send_command` records instead of sending, so a
## `broadcast_*` (through `_remote_call`) and a command type keep their send order in `wire`.
class WireNet extends "res://scripts/network_manager.gd":
	var active := true
	var wire: Array = []
	func is_multiplayer_active() -> bool:
		return active
	func _validate_rpc_ready(_context: String = "") -> bool:
		return active
	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		wire.append({"t": type, "p": payload, "to": target_peer})
		return true
	func slot_has_human_peer(_slot: int) -> bool:
		return false
	func get_my_peer_id() -> int:
		return 1
	func get_my_player_slot() -> int:
		return 1


var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Node
var _net: WireNet


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_main.solo_ai_slots = {}
	SoloHarness.instant(_main)


func after_test() -> void:
	SlicePin.release()
	CoreActivation.reset_all(_main)
	if _main != null:
		_main.network_manager = _real_net
		_main.radial_menu_controller.network_manager = _real_net
	_net = null
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## An agreed Automatic online room, seat 1 on turn (`room` false: the same table, no session - solo or hotseat);
## `seats` = the AI seats.
func _room(room := true, level := RulesAutomation.Level.AUTOMATIC, seats := {}) -> void:
	_main.opr_army_manager.rules_automation = level
	_main.solo_ai_slots = seats
	_net = auto_free(WireNet.new())
	_net.active = room
	_net.army_manager = _main.opr_army_manager
	_main.network_manager = _net
	_main.radial_menu_controller.network_manager = _net   # the activation fact goes out through the radial's own handle
	SoloHarness.controller(_main)
	_main._apply_turn_token(1)


## A unit of `pid` with two models (model_index 0, 1) and a plain rifle; `rules` makes it not plain.
func _plain(pid: int, uname: String, x_in: float, rules: Array = []) -> GameUnit:
	var u := ParityTable._make_unit(_main, {"player": pid, "name": uname, "models": 2, "x_in": x_in, "z_step_in": 1.2,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "gf", "faction_folder": "robot_legions", "rules": rules},
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 2, "rules": []})
	for i in u.models.size():
		(u.models[i] as ModelInstance).model_index = i
		(u.models[i] as ModelInstance).node.set_meta("network_id", 900 + 10 * pid + _main.opr_army_manager.game_units.size() * 2 + i)
	return u


const PRESENCE := ["sync_cursor_position", "sync_camera_direction", "sync_camera_position"]


## The wire without the cursor / camera presence frames: main._broadcast_presence sends them whenever a frame runs long
## (a core build's first frames do), they are no part of an activation exchange.
func _quiet_wire() -> Array:
	return _net.wire.filter(func(f: Dictionary) -> bool: return not (str(f["t"]) == "rpc" and PRESENCE.has(str(f["p"]["m"]))))


## The wire's frame names in send order (a former @rpc call by its handler name).
func _names() -> Array:
	return _net.wire.map(func(f: Dictionary) -> String: return str(f["p"]["m"]) if str(f["t"]) == "rpc" else str(f["t"]))


func _frames(type: String) -> Array:
	return _net.wire.filter(func(f: Dictionary) -> bool: return str(f["t"]) == type)


## Activate (Start) and Activate again (End): the card's door, both presses.
func _start_and_end(u: GameUnit) -> void:
	await _main.radial_menu_controller.card_toggle_activation(u)
	await _main.radial_menu_controller.card_toggle_activation(u)


## ---- Step 29 fix: an agreed online room has no solo controller before its first Activate ----

## The room as the agreement leaves it (`_apply_rules_state`: Automatic, no AI seat) - and nobody builds the
## solo controller (the other cases' `_room` does, as an attack or a round end would). The first Activate must still
## open a live session, and the unit's drag must lift.
func test_the_first_activate_in_an_agreed_room_opens_a_session_and_the_drag_lifts() -> void:
	_net = auto_free(WireNet.new())
	_net.army_manager = _main.opr_army_manager
	_main.network_manager = _net
	_main.radial_menu_controller.network_manager = _net
	RulesRoomFacade.apply_state(_main, RulesAutomation.Level.AUTOMATIC, [1])
	_main._apply_turn_token(1)
	var u := _plain(1, "Rifles", 0.0)
	_plain(2, "Guards", 18.0)
	assert_object(_main.solo_controller).override_failure_message("precondition: no controller yet").is_null()
	await _main.radial_menu_controller.card_start_activation(u)
	assert_bool(CoreActivation.session_open(u.unit_id)).override_failure_message("no session; activated %s" % u.is_activated) \
		.is_true()
	var om: Node3D = _main.object_manager
	om._selected_objects.clear()
	om._selected_objects.append(u.models[0].node)
	om._start_dragging(Vector2.ZERO)
	var lifted: bool = om._is_dragging and not om._drag_start_positions.is_empty()
	om._cancel_drag()
	assert_bool(lifted).override_failure_message("the started unit's drag was refused").is_true()


## ---- Step 50: the sender ----

func test_an_ended_core_activation_in_a_room_sends_one_check_after_the_activation_fact() -> void:
	_room()
	var u := _plain(1, "Rifles", 0.0)
	_plain(2, "Guards", 18.0)
	await _start_and_end(u)
	assert_bool(u.is_activated).override_failure_message("precondition: the End activated the unit").is_true()
	var order := _names().filter(func(n: String) -> bool: return n in ["sync_unit_activation", "activation_check"])
	assert_array(order).override_failure_message("frames: %s" % [_names()]) \
		.contains_exactly(["sync_unit_activation", "activation_check"])
	if _frames("activation_check").is_empty():
		return
	var check: Dictionary = _frames("activation_check")[0]
	var touched := CoreActivation.touched_units(_main, u)
	assert_int(int(check["to"])).is_equal(0)
	assert_dict(check["p"]).is_equal({"unit": u.unit_id, "units": [u.unit_id], "round": 1,
		"digest": CoreActivation.digest(touched), "rows": CoreActivation.rows(touched), "joins": {}, "retry": 0})
	assert_int(int(CoreActivation._announced.get(u.unit_id, -1))).is_equal(1)


## Solo (an AI seat, no session) and hotseat (no seat, no session): the End sends nothing. A second own unit keeps the
## round open, and the frames let the AI's owed reply finish before the table is freed.
func test_no_check_leaves_a_table_without_a_session() -> void:
	for seat in [{2: true}, {}]:
		_room(false, RulesAutomation.Level.AUTOMATIC, seat)
		var u := _plain(1, "Rifles%d" % seat.size(), 0.0)
		_plain(1, "Reserves%d" % seat.size(), 6.0)
		await _start_and_end(u)
		await _runner.simulate_frames(10)
		assert_array(_frames("activation_check")).override_failure_message("seat %s: %s" % [seat, _names()]).is_empty()
		CoreActivation.reset_all(_main)


## A Manual room sends the activation fact without an automatic digest check.
func test_no_check_in_a_manual_room() -> void:
	_room(true, RulesAutomation.Level.MANUAL)
	var u := _plain(1, "Rifles", 0.0)
	_plain(2, "Guards", 18.0)
	await _start_and_end(u)
	assert_bool("sync_unit_activation" in _names()).override_failure_message(str(_names())).is_true()
	assert_array(_frames("activation_check")).override_failure_message(str(_names())).is_empty()


## A lifecycle unit with a state the deny slice refuses (a test rule, H-30) is not a core unit: its End sends no check.
func test_no_check_for_a_unit_with_a_denied_state() -> void:
	_room()
	var u := _plain(1, "Guards", 0.0)
	SlicePin.deny(u)
	_plain(2, "Guards", 18.0)
	await _start_and_end(u)
	assert_bool(u.is_activated).is_true()
	assert_array(_frames("activation_check")).override_failure_message("%s" % [_names()]).is_empty()


## A plain AI unit this table runs announces too (step 42 calls this at the end of the AI body); a non-plain one not.
func test_a_plain_ai_unit_announces_and_a_non_plain_one_does_not() -> void:
	SlicePin.narrow()   # C-19: the case is about a unit the narrow slice refuses
	_room(true, RulesAutomation.Level.AUTOMATIC, {2: true})
	var ai := _plain(2, "Bots", 18.0)
	var odd := _plain(2, "Brutes", 24.0, ["Furious"])
	CoreActivation.announce(_main, odd)
	CoreActivation.announce(_main, ai)
	assert_array(_frames("activation_check").map(func(f: Dictionary) -> String: return str(f["p"]["unit"]))) \
		.contains_exactly([ai.unit_id])


## The shot's target joins the check, and the note never outlives its activation: the End clears it, so do the next
## Start (a cancelled activation hands nothing on) and `reset_all` (the next game).
func test_the_target_joins_the_check_and_is_cleared_at_end_start_and_reset() -> void:
	_room()
	var u := _plain(1, "Rifles", 0.0)
	var foe := _plain(2, "Guards", 18.0)
	await _main.radial_menu_controller.card_toggle_activation(u)
	CoreActivation.last_target = foe
	await _main.radial_menu_controller.card_toggle_activation(u)
	var checks := _frames("activation_check")
	assert_array(checks.map(func(f: Dictionary) -> Array: return f["p"]["units"])).contains_exactly([[u.unit_id, foe.unit_id]])
	assert_object(CoreActivation.last_target).override_failure_message("the End kept the target").is_null()
	var next := _plain(1, "Reserves", 6.0)
	CoreActivation.reset_all(_main)
	CoreActivation.last_target = foe
	await _main.radial_menu_controller.card_toggle_activation(next)
	assert_bool(CoreActivation.session_open(next.unit_id)).override_failure_message("precondition: Start").is_true()
	assert_object(CoreActivation.last_target).override_failure_message("the Start kept a stale target").is_null()
	CoreActivation.last_target = foe
	CoreActivation.reset_all(_main)
	assert_object(CoreActivation.last_target).override_failure_message("reset_all kept the target").is_null()
	assert_dict(CoreActivation._announced).override_failure_message("reset_all kept the announcements").is_empty()


## Step 51 (the AI call site, lead 13.11.): an AI activation the core resolved (`run_ai`, step 42) announces one check in a
## room with an AI seat - the shooter and its target - and none in solo (no session).
func test_an_ai_volley_through_the_core_announces_one_check_in_a_room_and_none_in_solo() -> void:
	for room in [true, false]:
		_room(room, RulesAutomation.Level.AUTOMATIC, {2: true})
		SoloHarness.auto_saves(_main)
		var ai := _plain(2, "Bots%s" % room, 0.0)
		var foe := _plain(1, "Rifles%s" % room, 10.0)
		_main.seed_tray_rng(7)
		var took: bool = await CoreActivation.run_ai(_main, ai, {"action": AiDecision.Action.HOLD}, foe,
			CoreActivation.capture(_main))
		var checks := _frames("activation_check").map(func(f: Dictionary) -> Array: return [f["p"]["unit"], f["p"]["units"]])
		assert_bool(took).override_failure_message("room %s: the core path was not taken" % room).is_true()
		assert_array(checks).override_failure_message("room %s: %s" % [room, checks]) \
			.is_equal([[ai.unit_id, [ai.unit_id, foe.unit_id]]] if room else [])
		CoreActivation.reset_all(_main)
		ai.models.map(func(m: ModelInstance) -> void: m.node.queue_free())
		foe.models.map(func(m: ModelInstance) -> void: m.node.queue_free())
		_main.opr_army_manager.game_units.erase(ai.unit_id)
		_main.opr_army_manager.game_units.erase(foe.unit_id)


## ---- CC-13c: the cast door's digest check names the casts' targets and token payers ----

const MYSTIC := {"key": "my", "player": 2, "name": "Mystic", "models": 1, "quality": 4, "defense": 4, "tough": 1,
	"x_in": 0.0, "z_step_in": 1.2, "base_radius_in": 0.63, "game_system": "gf", "faction_folder": "alien_hives", "rules": ["Caster"]}
const HELPER := {"key": "hp", "player": 2, "name": "Helper", "models": 1, "quality": 4, "defense": 4, "tough": 1,
	"x_in": -4.0, "z_step_in": 1.2, "base_radius_in": 0.63, "game_system": "gf", "faction_folder": "alien_hives", "rules": ["Caster"]}
const FOE := {"key": "foe", "player": 1, "name": "Foe", "models": 6, "quality": 4, "defense": 4, "tough": 1,
	"x_in": 8.0, "z_step_in": 1.3, "base_radius_in": 0.63, "game_system": "gf", "faction_folder": "alien_hives", "rules": []}
const STAFF := {"name": "Staff", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const PSYCHIC_BLAST := {"name": "Psychic Blast", "threshold": 3, "range_in": 18,
	"target": {"side": "enemy", "count": 1, "kind": "unit"},
	"effect": {"kind": "damage", "hits": 6, "weapon_rules": ["AP(2)"]}}


## `cast_touched`: every cast's targets and the units that paid its boost / interference, each once, in plan order; a report
## without casts touches nothing. Pure.
func test_cast_touched_is_the_targets_then_the_payers_each_once() -> void:
	var a := _plain(2, "Mystic", 0.0)
	var b := _plain(1, "Foe", 8.0)
	var c := _plain(2, "Helper", 2.0)
	var d := _plain(1, "Warden", 12.0)
	var report := {"casts": [
		{"targets": [b], "boost_sources": [{"unit": c, "tokens": 1}], "interference_sources": [{"unit": d, "tokens": 2}]},
		{"targets": [b, a], "boost_sources": [{"unit": c, "tokens": 1}], "interference_sources": []}]}
	assert_array(CoreActivation.cast_touched(report)).contains_exactly([b, c, d, a])
	assert_array(CoreActivation.cast_touched({})).is_empty()
	assert_array(CoreActivation.touched_units(_main, a, b, [c, b])).contains_exactly([a, b, c])


## A cast-only activation (no volley) the core resolved announces ONE check that names the caster, the cast's target and the
## unit that paid the boost; a wound only the receiver's table differs by on the cast target is then a mismatch (RED without
## the cast units in the check: the foe is not in it and the planted difference is invisible), an equal table stays silent.
func test_a_core_cast_announces_its_target_and_payer_and_a_planted_target_difference_is_seen() -> void:
	_room(true, RulesAutomation.Level.AUTOMATIC, {2: true})
	SoloHarness.auto_saves(_main)
	var caster := ParityTable._make_unit(_main, MYSTIC, STAFF)
	var helper := ParityTable._make_unit(_main, HELPER, STAFF)
	var foe := ParityTable._make_unit(_main, FOE, {})
	var cast := {"caster": caster, "caster_unit": caster, "name": "Psychic Blast", "spell": PSYCHIC_BLAST, "targets": [foe],
		"boost": 1, "interference": 0, "base_target": 4, "threshold": 3, "owner_label": "AI (Mystic)", "interference_open": false,
		"boost_sources": [{"unit": helper, "tokens": 1}], "interference_sources": [], "conduit": null, "conduit_shaken": [], "pools": []}
	var report := {"action": AiDecision.Action.HOLD, "moved": false, "casts": [cast], "cast_door": true}
	_main._solo_spell_tokens_active.clear()
	caster.casts_current = 3
	helper.casts_current = 2
	var h := CoreActivation.capture(_main)   # the tokens BEFORE the plan's spend: the core pays them itself
	caster.spend_caster_points(3)
	helper.spend_caster_points(1)
	_main._solo_act_flags = _main._solo_unit_flags()
	_main.seed_tray_rng(3)
	var took: bool = await CoreActivation.run_ai(_main, caster, report, null, h, [], true)
	_main.solo_controller._core_node_ready().release(h)
	assert_bool(took).override_failure_message("the core did not take the cast activation").is_true()
	var checks := _frames("activation_check")
	assert_int(checks.size()).override_failure_message("frames: %s" % [_names()]).is_equal(1)
	if checks.is_empty():
		return
	var check: Dictionary = checks[0]["p"]
	assert_array(check["units"]).is_equal([caster.unit_id, foe.unit_id, helper.unit_id])
	var touched := [caster, foe, helper]
	assert_str(str(check["digest"])).is_equal(CoreActivation.digest(touched))
	_net.wire.clear()
	var ok_before := CoreActivation.checks_ok
	_receive(check)
	assert_array(_quiet_wire()).override_failure_message("an equal table answered: %s" % [_names()]).is_empty()
	assert_int(CoreActivation.checks_ok).is_equal(ok_before + 1)
	var m: ModelInstance = foe.models[0]
	var kept := m.wounds_current
	m.wounds_current = kept + 1   # the other table's copy of the cast target differs by one wound
	_receive(check)
	m.wounds_current = kept
	assert_array(_names()).override_failure_message("the planted target difference went unseen: %s" % [_names()]).contains_exactly(["activation_mismatch"])
	_main._solo_spell_tokens_active.clear()
	for gu in touched:
		_main._solo_spell_mods.erase((gu as GameUnit).get_instance_id())


## ---- Step 51: the receiver ----

const SENDER_PEER := 7


## This table's units as the other table's check names them, the check built from them as they stand now.
func _check_of(units: Array, round_no := 1, retry := 0) -> Dictionary:
	return {"unit": (units[0] as GameUnit).unit_id, "units": units.map(func(gu: GameUnit) -> String: return gu.unit_id),
		"round": round_no, "digest": CoreActivation.digest(units), "rows": CoreActivation.rows(units), "joins": CoreActivation.joins(_main), "retry": retry}


func _receive(check: Dictionary) -> void:
	_main._on_network_command("activation_check", check, SENDER_PEER)


func test_a_matching_check_is_silent() -> void:
	_room()
	var units := [_plain(2, "Guards", 18.0), _plain(1, "Rifles", 0.0)]
	var ok_before := CoreActivation.checks_ok
	_receive(_check_of(units))
	assert_array(_quiet_wire()).is_empty()
	assert_int(CoreActivation.checks_ok).is_equal(ok_before + 1)


## A wound only this table lost: one notice, to the sender alone, with both digests; nothing here changes.
func test_a_planted_wound_sends_one_mismatch_to_the_sender() -> void:
	_room()
	var units := [_plain(2, "Guards", 18.0)]
	var check := _check_of(units)
	var m: ModelInstance = (units[0] as GameUnit).models[1]
	m.wounds_current = 0
	_receive(check)
	var notes := _frames("activation_mismatch")
	assert_array(_names()).override_failure_message("%s" % [_names()]).contains_exactly(["activation_mismatch"])
	if notes.is_empty():
		return
	assert_int(int(notes[0]["to"])).is_equal(SENDER_PEER)
	assert_dict(notes[0]["p"]).is_equal({"unit": check["unit"], "units": check["units"], "round": 1,
		"theirs": check["digest"], "ours": CoreActivation.digest(units), "rows": CoreActivation.rows(units), "other_joins": false, "retry": 0})
	assert_int(m.wounds_current).override_failure_message("the receiver touched its own state").is_equal(0)


## An AoF:R regiment on `am` at `yaw_deg`. With one model it sits on the tray origin, so a yaw change leaves its
## position where it was and only the row's facing field separates the two tables.
func _one_model_regiment(am: OPRArmyManager, uname: String, yaw_deg: float, models := 1) -> Regiment:
	var gu := ParityTable._make_unit(_main, {"game_system": "aofr", "faction_folder": "vampiric_undead", "defense": 5,
		"tough": 1, "z_step_in": 1.0, "player": 1, "name": uname, "quality": 5, "models": models, "x_in": 0.0, "rules": []}, {})
	gu.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
	for i in gu.models.size():
		(gu.models[i] as ModelInstance).model_index = i
		(gu.models[i] as ModelInstance).node.set_meta("network_id", 9100 + i)
	var reg: Regiment = am.form_regiment(gu)
	reg.tray.rotation.y = deg_to_rad(yaw_deg)
	return reg


## Two tables, same model position, different tray yaw: the host's mismatch resend carries the tray pose and heals it.
func test_a_tray_yaw_mismatch_is_reported_and_the_pose_resend_heals_the_other_table() -> void:
	_room()
	var host := _one_model_regiment(_main.opr_army_manager, "Host Block", 0.0)
	var peer: OPRArmyManager = auto_free(OPRArmyManager.new())
	peer.object_manager = _main.opr_army_manager.object_manager
	var twin := _one_model_regiment(peer, "Guest Block", 30.0)
	_main.opr_army_manager.game_units.erase(twin.game_unit.unit_id)
	peer.regiments.erase(twin.game_unit.unit_id)
	twin.game_unit.unit_id = host.game_unit.unit_id
	peer.regiments[host.game_unit.unit_id] = twin
	var host_digest := CoreActivation.digest([host.game_unit])
	var guest_rows := CoreActivation.rows([twin.game_unit])
	assert_str(host_digest).override_failure_message("a different tray yaw has the same digest") \
		.is_not_equal(CoreActivation.digest([twin.game_unit]))
	CoreActivation._announced[host.game_unit.unit_id] = 1
	CoreActivation.on_mismatch(_main, {"unit": host.game_unit.unit_id, "units": [host.game_unit.unit_id],
		"round": 1, "theirs": host_digest, "ours": CoreActivation.digest([twin.game_unit]), "rows": guest_rows,
		"retry": 0}, SENDER_PEER)
	var poses: Array = _net.wire.filter(func(f: Dictionary) -> bool:
		return str(f["t"]) == "rpc" and str(f["p"]["m"]) == "sync_regiment_pose")
	assert_array(poses).override_failure_message("the resend sent no tray pose: %s" % [_names()]).has_size(1)
	if poses.size() != 1:
		return
	var peer_net: WireNet = auto_free(WireNet.new())
	peer_net.army_manager = peer
	peer_net.callv("sync_regiment_pose", poses[0]["p"]["a"])
	assert_str(CoreActivation.digest([twin.game_unit])).override_failure_message("the pose resend did not heal the table") \
		.is_equal(host_digest)
	assert_array(CoreActivation.rows([twin.game_unit])).is_equal(CoreActivation.rows([host.game_unit]))


## The other table never heard of the losses. At the table of the loss the survivors keep their places; the one that is told closes
## the ranks, so the repair has to bring the places too. Without them the last rank stood half a file apart, and it said so.
## Two of ten thin the last rank, seven take a whole rank away: the front edge and the turn agree as well.
func test_a_block_that_lost_models_stands_the_same_after_the_repair(lost: int, test_parameters := [[2], [7]]) -> void:
	_room()
	var host := _one_model_regiment(_main.opr_army_manager, "Host Block", 20.0, 10)
	var peer: OPRArmyManager = auto_free(OPRArmyManager.new())
	peer.object_manager = _main.opr_army_manager.object_manager
	var twin := _one_model_regiment(peer, "Guest Block", 20.0, 10)
	var id: String = host.game_unit.unit_id
	_main.opr_army_manager.game_units.erase(twin.game_unit.unit_id)
	peer.regiments.erase(twin.game_unit.unit_id)
	twin.game_unit.unit_id = id
	peer.regiments[id] = twin
	peer.game_units[id] = twin.game_unit
	assert_array(CoreActivation.rows([twin.game_unit])).is_equal(CoreActivation.rows([host.game_unit]))
	_main.opr_army_manager.apply_regiment_wounds(host, lost, null, false, true, true)
	assert_int(host.game_unit.get_alive_count()).is_equal(10 - lost)
	CoreActivation._announced[id] = 1
	_net.wire.clear()
	CoreActivation.on_mismatch(_main, {"unit": id, "units": [id], "round": 1, "theirs": "x", "ours": "y",
		"rows": CoreActivation.rows([twin.game_unit]), "retry": 0}, SENDER_PEER)
	var peer_net: WireNet = auto_free(WireNet.new())
	peer_net.army_manager = peer
	for f: Dictionary in _net.wire:
		if str(f["t"]) == "rpc" and str(f["p"]["m"]) in ["sync_model_wounds", "sync_regiment_pose"]:
			peer_net.callv(str(f["p"]["m"]), f["p"]["a"])
	assert_int(twin.game_unit.get_alive_count()).override_failure_message("the losses did not arrive").is_equal(10 - lost)
	assert_array(CoreActivation.rows([twin.game_unit])).override_failure_message("the tables still disagree\nhere  %s\nthere %s" % [
		CoreActivation.rows([host.game_unit]), CoreActivation.rows([twin.game_unit])]).is_equal(CoreActivation.rows([host.game_unit]))
	var here: Dictionary = host.tray.core_pose()
	var there: Dictionary = twin.tray.core_pose()
	assert_vector(there["anchor"]).is_equal_approx(here["anchor"], Vector3.ONE * 0.001)
	assert_float(there["facing"]).is_equal_approx(here["facing"], 0.0001)


## The lead's rounding case: X at 100.4999 mm on one table and 100.5001 mm on the other rounds to 100 and 101, so the
## hashes differ; the rows agree within 1 mm and the check stays silent. A 2 mm difference is a mismatch.
func test_a_rounding_split_is_silent_and_two_millimetres_are_not() -> void:
	_room()
	var units := [_plain(2, "Guards", 18.0)]
	var n: Node3D = (units[0] as GameUnit).models[0].node
	n.global_position.x = 0.1004999
	var check := _check_of(units)
	n.global_position.x = 0.1005001
	assert_str(CoreActivation.digest(units)).override_failure_message("precondition: the hashes differ") \
		.is_not_equal(str(check["digest"]))
	_receive(check)
	assert_array(_quiet_wire()).override_failure_message("rounding split: %s" % [_names()]).is_empty()
	n.global_position.x = 0.1025
	_receive(check)
	assert_array(_names()).override_failure_message("2 mm: %s" % [_names()]).contains_exactly(["activation_mismatch"])


## Ignore a check from another round and report an unknown unit in this round.
func test_another_round_is_ignored_and_an_unknown_unit_is_a_mismatch() -> void:
	_room()
	var units := [_plain(2, "Guards", 18.0)]
	var check := _check_of(units)
	(units[0] as GameUnit).models[0].wounds_current = 0
	var later := check.duplicate(true)
	later["round"] = 2
	_receive(later)
	assert_array(_quiet_wire()).override_failure_message("%s" % [_names()]).is_empty()
	var ghost := check.duplicate(true)
	ghost["units"] = ["no_such_unit"]
	ghost["digest"] = CoreActivation.digest([])
	ghost["rows"] = []
	_receive(ghost)
	assert_array(_names()).contains_exactly(["activation_mismatch"])


## ---- Step 52: the correction ----

## The table that ran `u`'s activation (Start, End: it announced it); the wire is empty afterwards.
func _announced_activation() -> GameUnit:
	_room()
	var u := _plain(1, "Rifles", 0.0)
	_plain(2, "Guards", 18.0)
	await _start_and_end(u)
	_net.wire.clear()
	return u


## The reporter's notice: its rows are `units` as they stand after `change`; `undo` restores this table's own state.
func _notice(units: Array, change: Callable, undo: Callable) -> Dictionary:
	change.call()
	var their_rows := CoreActivation.rows(units)
	undo.call()
	return {"unit": (units[0] as GameUnit).unit_id, "units": units.map(func(gu: GameUnit) -> String: return gu.unit_id),
		"round": 1, "theirs": "x", "ours": "y", "rows": their_rows, "retry": 0}


## A wound the reporter lacks: ONE wound frame (that model, this table's wounds), the O15 (5) line, ONE re-check (retry 1)
## to the reporter alone - and nothing for what agrees (an alive wound frame re-parks a model on the receiver).
func test_the_winner_pushes_only_the_wound_that_differs_and_checks_once_more() -> void:
	var u: GameUnit = await _announced_activation()
	var m: ModelInstance = u.models[1]
	_main._on_network_command("activation_mismatch", _notice([u], func() -> void: m.wounds_current = 0,
		func() -> void: m.wounds_current = 1), SENDER_PEER)
	assert_array(_names()).override_failure_message("%s" % [_names()]) \
		.contains_exactly(["sync_model_wounds", "sync_log_event", "activation_check"])
	if _names().size() != 3:
		return
	assert_array((_net.wire[0]["p"]["a"] as Array).slice(0, 4)).is_equal([u.unit_id, 1, 1, true])
	var line := "Rifles: the tables disagreed after its activation - the state of %s was applied." % _main._solo_player_label(1)
	assert_str(str(_net.wire[1]["p"]["a"][1])).is_equal(line)
	assert_dict(_net.wire[2]).is_equal({"t": "activation_check", "to": SENDER_PEER, "p": {"unit": u.unit_id,
		"units": [u.unit_id], "round": 1, "digest": CoreActivation.digest([u]), "rows": CoreActivation.rows([u]), "joins": {}, "retry": 1}})


## A model 3 mm off, Shaken and the activation flag differ: the Shaken marker, the flag as a CORRECTION (never the
## activation fact), and one move and one rotation batch holding that model alone.
func test_the_winner_pushes_a_moved_model_shaken_and_the_activation_flag_as_a_correction() -> void:
	var u: GameUnit = await _announced_activation()
	var n: Node3D = u.models[0].node
	var x := n.global_position.x
	var off := func() -> void:
		n.global_position.x = x + 0.003
		u.is_shaken = true
		u.is_activated = false
	var back := func() -> void:
		n.global_position.x = x
		u.is_shaken = false
		u.is_activated = true
	_main._on_network_command("activation_mismatch", _notice([u], off, back), SENDER_PEER)
	assert_array(_names()).override_failure_message("%s" % [_names()]).contains_exactly(["sync_unit_marker",
		"correct_unit_activated", "move_objects_batch_networked", "rotate_objects_batch_networked", "sync_log_event",
		"activation_check"])
	if _names().size() != 6:
		return
	assert_dict(_net.wire[1]).is_equal({"t": "correct_unit_activated", "to": SENDER_PEER,
		"p": {"unit": u.unit_id, "activated": true, "activation_round": u.activation_round, "round": 1}})
	var p := n.global_position
	assert_array(_net.wire[2]["p"]["a"][0]).is_equal([n.get_meta("network_id"), p.x, p.y, p.z])


## The marker of a fight got lost on the way, or the one that took it away: the other table says so, the marker alone is sent again,
## and with it the tables agree. Until now no table compared Fatigued, and the unit struck with other numbers at each of them.
func test_a_lost_fatigued_marker_is_seen_and_sent_again(fatigued: bool, test_parameters := [[true], [false]]) -> void:
	var u: GameUnit = await _announced_activation()
	u.is_fatigued = fatigued
	var check := _check_of([u])
	u.is_fatigued = not fatigued   # as the other table has it
	_receive(check)
	var notes := _frames("activation_mismatch")
	assert_int(notes.size()).override_failure_message("the other table did not notice").is_equal(1)
	if notes.is_empty():
		return
	var notice: Dictionary = notes[0]["p"].duplicate(true)
	u.is_fatigued = fatigued
	_net.wire.clear()
	RoundHarness.network_command(_main, "activation_mismatch", notice, SENDER_PEER)
	assert_array(_names()).contains_exactly(["sync_unit_marker", "sync_log_event", "activation_check"])
	if _names().size() != 3:
		return
	var marker: Array = _net.wire[0]["p"]["a"]
	assert_array(marker.slice(0, 3)).is_equal([u.unit_id, "FatiguedMarker", fatigued])
	var again: Dictionary = _net.wire[2]["p"].duplicate(true)
	u.is_fatigued = not fatigued
	_net.army_manager = _main.opr_army_manager
	OnlineFacade.wire_net_signals(_main, _net)
	_net.callv("sync_unit_marker", marker)
	var ok_before := CoreActivation.checks_ok
	_receive(again)
	assert_int(CoreActivation.checks_ok).override_failure_message("the tables still disagree").is_equal(ok_before + 1)
	assert_bool(u.is_fatigued).is_equal(fatigued)


## The lines of a repair in this table's log.
func _repair_lines() -> int:
	return _main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains("the tables disagreed")).size()


## Three tables. All of a repair is addressed to the one that asks. When a second one asks too, it gets the same, and the table
## that ran the activation has its line once - until the unit acts again. (On three real tables: test/mp/three_tables.py.)
func test_a_repair_is_for_the_table_that_asks_and_one_line_says_so() -> void:
	var u: GameUnit = await _announced_activation()
	var n: Node3D = u.models[0].node
	var fallen: ModelInstance = u.models[1]
	var at := n.global_position
	var differs := func() -> void:
		n.global_position = at + Vector3(0.05, 0.0, 0.0)
		fallen.wounds_current = 0
		u.is_shaken = true
	var agrees := func() -> void:
		n.global_position = at
		fallen.wounds_current = 1
		u.is_shaken = false
	var notice := _notice([u], differs, agrees)
	for asker: int in [SENDER_PEER, SENDER_PEER + 1]:
		_net.wire.clear()
		RoundHarness.network_command(_main, "activation_mismatch", notice.duplicate(true), asker)
		var sent := _quiet_wire().duplicate(true)
		assert_array(_names()).contains(["sync_model_wounds", "sync_unit_marker", "move_objects_batch_networked", "sync_log_event", "activation_check"])
		assert_int(_repair_lines()).override_failure_message("the line of the repair, after asker %d" % asker).is_equal(1)
		var elsewhere := sent.filter(func(f: Dictionary) -> bool: return int(f["to"]) != asker)
		assert_array(elsewhere.map(func(f: Dictionary) -> String: return str(f["p"].get("m", f["t"])))) \
			.override_failure_message("sent to a table that did not ask").is_empty()
	CoreActivation.announce(_main, u)   # it acts again in the same round
	RoundHarness.network_command(_main, "activation_mismatch", notice.duplicate(true), SENDER_PEER)
	assert_int(_repair_lines()).override_failure_message("the repair of its next activation").is_equal(2)


## The correction sets the flag off turn too: the token stays, no activation line, nothing goes back on the wire. This
## table is the host and its activation-fact handler is wired as main wires its own network manager, so a correction that
## went through the fact path would be refused off turn and undone here.
func test_the_activation_correction_is_never_a_new_activation() -> void:
	_room()
	_net.is_host = true
	_net.remote_activation_updated.connect(_main._on_remote_activation_updated)
	var u := _plain(1, "Rifles", 0.0)
	_plain(2, "Guards", 18.0)
	_main._apply_turn_token(2)
	_ask_for_a_correction(u)
	var lines: int = _main.battle_log.entries().size()
	_fix(u, SENDER_PEER)
	await _runner.simulate_frames(2)
	assert_bool(u.is_activated).is_true()
	assert_int(_main._hotseat_side_on_turn()).is_equal(2)
	assert_array(_quiet_wire()).override_failure_message("%s" % [_names()]).is_empty()
	assert_int(_main.battle_log.entries().size()).override_failure_message("a line was written").is_equal(lines)


## A table that did not run that activation does nothing on the notice: it waits for the push.
func test_a_table_that_did_not_announce_does_not_push() -> void:
	var u: GameUnit = await _announced_activation()
	var m: ModelInstance = u.models[1]
	CoreActivation._announced.clear()
	_main._on_network_command("activation_mismatch", _notice([u], func() -> void: m.wounds_current = 0,
		func() -> void: m.wounds_current = 1), SENDER_PEER)
	assert_array(_quiet_wire()).override_failure_message("%s" % [_names()]).is_empty()


## The re-check after the push still differs: one line, and no notice - never a loop.
func test_a_failed_re_check_writes_the_still_disagree_line_and_sends_no_notice() -> void:
	_room()
	var units := [_plain(2, "Guards", 18.0)]
	var check := _check_of(units, 1, 1)
	(units[0] as GameUnit).models[0].wounds_current = 0
	_receive(check)
	assert_array(_names()).override_failure_message("%s" % [_names()]).contains_exactly(["sync_log_event"])
	assert_int(_main.battle_log.entries().filter(func(e: Dictionary) -> bool:
		return str(e["text"]) == "Guards: the tables still disagree - nothing more was changed.").size()).is_equal(1)


## This table reports a difference on `u` to SENDER_PEER (round 1): the one Activated correction it will then accept.
func _ask_for_a_correction(u: GameUnit) -> void:
	var check := _check_of([u])
	var m: ModelInstance = u.models[0]
	m.wounds_current = 0
	_receive(check)
	m.wounds_current = 1
	_net.wire.clear()


func _fix(u: GameUnit, peer: int) -> void:
	_main._on_network_command("correct_unit_activated", {"unit": u.unit_id, "activated": true, "activation_round": 1,
		"round": 1}, peer)


## A correction nobody asked for is ignored - none sent at all, from another peer, for a unit outside the mismatch, or a
## second time - so a modified client cannot flip Activated on a unit at will; the one this table asked for applies.
func test_an_unsolicited_activation_correction_is_ignored() -> void:
	_room()
	var u := _plain(1, "Rifles", 0.0)
	var other := _plain(1, "Reserves", 6.0)
	_fix(u, SENDER_PEER)
	assert_bool(u.is_activated).override_failure_message("a correction nobody asked for applied").is_false()
	_ask_for_a_correction(u)
	_fix(u, SENDER_PEER + 1)
	_fix(other, SENDER_PEER)
	assert_bool(u.is_activated or other.is_activated).override_failure_message("a correction outside the mismatch") \
		.is_false()
	_fix(u, SENDER_PEER)
	assert_bool(u.is_activated).override_failure_message("the correction this table asked for").is_true()
	u.is_activated = false
	_fix(u, SENDER_PEER)
	assert_bool(u.is_activated).override_failure_message("one correction applied twice").is_false()


## ---- A Hero who is with a unit at one table only ----

## A block of two, formed on its own tray.
func _block(uname: String, x_in: float) -> GameUnit:
	var u := _plain(1, uname, x_in)
	u.unit_properties.merge({"game_system": "aofr", "faction_folder": "vampiric_undead", "regiment_mode": true,
		"base_width_mm": 25, "base_depth_mm": 25}, true)
	_main.opr_army_manager.form_regiment(u)
	return u


## Every Hero of `where` stands with their unit, on its tray when it has one, or on their own (null) beside the others.
func _heroes_with(where: Dictionary) -> void:
	for u: GameUnit in _main.opr_army_manager.get_all_game_units():
		u.unit_properties["attached_heroes"] = []
		u.unit_properties["attached_to"] = null
	for hero: GameUnit in where:
		if where[hero] != null:
			EquipmentDistributor.attach_hero_to_unit(hero, where[hero])
	for reg: Regiment in _main.opr_army_manager.regiments.values():
		reg.tray.reform_from_unit(reg.game_unit)
	for hero: GameUnit in where:
		for i in hero.models.size() if where[hero] == null else 0:
			var node: Node3D = (hero.models[i] as ModelInstance).node
			node.global_position = Vector3(4.0 * IN2M, node.global_position.y, (6.0 + i * 1.2) * IN2M)


## Only one of the two names the other: the Hero the squad, or the squad the Hero.
func _one_sided(hero: GameUnit, squad: GameUnit, by_the_hero: bool) -> void:
	_heroes_with({hero: null})
	if by_the_hero:
		hero.unit_properties["attached_to"] = squad
	else:
		squad.unit_properties["attached_heroes"] = [hero]


## Hero and unit name each other, and nobody else names the Hero; the figures of a Hero stand on the tray of that unit.
func _assert_with(hero: GameUnit, host: GameUnit) -> void:
	assert_object(hero.get_attached_to()).is_same(host)
	for u: GameUnit in _main.opr_army_manager.get_all_game_units():
		assert_bool(u.get_attached_heroes().has(hero)).override_failure_message("%s and the list of %s" % [hero.get_name(), u.get_name()]).is_equal(u == host)
	var reg: Regiment = _main.opr_army_manager.regiments.get(host.unit_id if host != null else "")
	for m: ModelInstance in hero.models:
		var tray := m.node.get_parent() as RegimentTray
		assert_object(tray).override_failure_message("%s moves with the wrong block" % hero.get_name()).is_same(reg.tray if reg != null else null)


## `actor` has acted at the table that stands as `right`, and its check comes to the table that stands as `wrong`: that one
## reports it, the first sends what differs, and this one takes it over. Returns the frames of the repair.
func _repaired(actor: GameUnit, right: Callable, wrong: Callable) -> Array:
	right.call()
	var check := _check_of(CoreActivation.touched_units(_main, actor))
	wrong.call()
	_receive(check)
	var notes := _frames("activation_mismatch")
	assert_int(notes.size()).override_failure_message("nobody saw it: %s" % [_names()]).is_equal(1)
	if notes.is_empty():
		return []
	right.call()
	CoreActivation._announced[actor.unit_id] = 1
	_net.wire.clear()
	RoundHarness.network_command(_main, "activation_mismatch", notes[0]["p"], SENDER_PEER)
	var sent := _quiet_wire().duplicate(true)
	wrong.call()
	_net.wire.clear()
	var ok := CoreActivation.checks_ok
	for f: Dictionary in sent:
		if str(f["t"]) != "rpc":
			RoundHarness.network_command(_main, f["t"], f["p"], SENDER_PEER)
		elif str(f["p"]["m"]) != "sync_log_event":
			_net.callv(f["p"]["m"], f["p"]["a"])
	assert_int(CoreActivation.checks_ok).override_failure_message("the check after the repair: %s" % [_names()]).is_equal(ok + 1)
	return sent


## With the unit at one table and on their own at the other, or with another unit there: the table that ran the activation
## wins, whoever acted there, once, with the line of every repair. A block takes the Hero on its tray, or lets them go from it.
func test_a_hero_with_a_unit_at_one_table_only_is_put_right(blocks: bool, right: String, wrong: String, acts: String, test_parameters := [
		[false, "Rifles", "", "Rifles"], [false, "", "Rifles", "Rifles"], [false, "", "Rifles", "Captain"],
		[false, "Rifles", "Pikes", "Rifles"], [false, "Pikes", "Rifles", "Rifles"], [true, "Rifles", "", "Rifles"],
		[true, "", "Rifles", "Rifles"], [true, "", "Rifles", "Captain"], [true, "Rifles", "Pikes", "Rifles"],
		[true, "Pikes", "Rifles", "Rifles"]]) -> void:
	_room()
	add_child(_net)
	var by_name := {"": null, "Captain": _plain(1, "Captain", 4.0)}
	for called: String in ["Rifles", "Pikes"]:
		var x_in := 0.0 if called == "Rifles" else 9.0
		by_name[called] = _block(called, x_in) if blocks else _plain(1, called, x_in)
	var hero: GameUnit = by_name["Captain"]
	var sent := _repaired(by_name[acts], _heroes_with.bind({hero: by_name[right]}), _heroes_with.bind({hero: by_name[wrong]}))
	_assert_with(hero, by_name[right])
	assert_int(sent.filter(func(f: Dictionary) -> bool: return str(f["p"].get("m", "")) == "sync_log_event").size()).is_equal(1)
	assert_int(sent.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "correct_joins").size()).is_equal(1)


## Two Heroes in other places: swapped, or one with the unit that the other has left. A unit that has nothing to do with them acts.
func test_two_heroes_in_other_places_are_put_right(blocks: bool, swapped: bool, acts: String, test_parameters := [
		[true, true, "Guards"], [true, false, "Rifles"], [false, true, "Guards"], [true, false, "Guards"]]) -> void:
	_room()
	add_child(_net)
	var by_name := {"Guards": _plain(1, "Guards", 16.0)}
	for called: String in ["Rifles", "Pikes"]:
		var x_in := 0.0 if called == "Rifles" else 9.0
		by_name[called] = _block(called, x_in) if blocks else _plain(1, called, x_in)
	var captain := _plain(1, "Captain", 4.0)
	var major := _plain(1, "Major", 6.0)
	var with_major: GameUnit = by_name["Rifles"] if swapped else null
	_repaired(by_name[acts], _heroes_with.bind({captain: by_name["Pikes"], major: with_major}),
		_heroes_with.bind({captain: by_name["Rifles"], major: by_name["Pikes"]}))
	_assert_with(captain, by_name["Pikes"])
	_assert_with(major, with_major)


## The Hero names the squad and the squad does not name them, or the other way round: both say afterwards what the winner says.
func test_a_join_that_only_one_of_the_two_names_is_put_right(joined: bool, by_the_hero: bool, acts: String, test_parameters := [
		[true, true, "Rifles"], [true, false, "Rifles"], [false, true, "Rifles"], [false, false, "Rifles"], [false, true, "Captain"],
		[false, true, "Guards"], [true, false, "Guards"]]) -> void:
	_room()
	add_child(_net)
	var by_name := {"Rifles": _plain(1, "Rifles", 0.0), "Captain": _plain(1, "Captain", 4.0), "Guards": _plain(1, "Guards", 16.0)}
	var hero: GameUnit = by_name["Captain"]
	var host: GameUnit = by_name["Rifles"] if joined else null
	_repaired(by_name[acts], _heroes_with.bind({hero: host}), _one_sided.bind(hero, by_name["Rifles"], by_the_hero))
	_assert_with(hero, host)


## This table hears a check of `squad` in whose picture the Hero is with it, and reports that it sees them elsewhere.
func _asked_about(hero: GameUnit, squad: GameUnit) -> Dictionary:
	var check := _check_of([squad])
	check["joins"] = {hero.unit_id: [squad.unit_id, squad.unit_id], "nobody": [squad.unit_id, squad.unit_id]}
	_receive(check)
	_net.wire.clear()
	return {"joins": check["joins"], "round": 1}


## What a repair may change ends with it: with the second check, whether it agrees or not, or with the round.
func test_a_late_correction_after_the_repair_changes_nothing(ended_by: String, test_parameters := [["match"], ["difference"], ["round"]]) -> void:
	_room()
	var squad := _plain(1, "Rifles", 0.0)
	var hero := _plain(1, "Captain", 4.0)
	var told := _asked_about(hero, squad)
	if ended_by == "round":
		_main.opr_army_manager.advance_round()
	else:
		var second := _check_of([squad], 1, 1)
		squad.is_shaken = ended_by == "difference"
		_receive(second)
	RoundHarness.network_command(_main, "correct_joins", told, SENDER_PEER)
	_fix(squad, SENDER_PEER)
	assert_array(squad.get_attached_heroes()).override_failure_message("joined after the repair was over").is_empty()
	assert_bool(squad.is_activated).override_failure_message("activated after the repair was over").is_false()


## The check of a round's last activation comes when this table has gone on: what it asks for then is still put right.
func test_a_check_of_the_round_before_asks_for_its_own_repair() -> void:
	_room()
	var squad := _plain(1, "Rifles", 0.0)
	var hero := _plain(1, "Captain", 4.0)
	_main.opr_army_manager.advance_round()
	RoundHarness.network_command(_main, "correct_joins", _asked_about(hero, squad), SENDER_PEER)
	_assert_with(hero, squad)


## A Hero who has fallen, or whom both tables see in the same place, is no difference.
func test_a_hero_both_tables_agree_on_is_silent(fallen: bool, test_parameters := [[false], [true]]) -> void:
	_room()
	var squad := _plain(1, "Rifles", 0.0)
	var hero := _plain(1, "Captain", 4.0)
	_heroes_with({hero: squad})
	for m: ModelInstance in hero.models if fallen else []:
		m.wounds_current = 0
		m.is_alive = false
	var ok := CoreActivation.checks_ok
	_receive(_check_of(CoreActivation.touched_units(_main, squad)))
	assert_array(_quiet_wire()).is_empty()
	assert_int(CoreActivation.checks_ok).is_equal(ok + 1)


## A Hero this table does not know is not made up, and a correction nobody asked for joins nobody.
func test_an_unknown_hero_is_not_made_up_and_nobody_joins_unasked() -> void:
	_room()
	var squad := _plain(1, "Rifles", 0.0)
	var hero := _plain(1, "Captain", 4.0)
	RoundHarness.network_command(_main, "correct_joins", {"joins": {hero.unit_id: [squad.unit_id, squad.unit_id]}, "round": 1}, SENDER_PEER)
	assert_array(squad.get_attached_heroes()).override_failure_message("nobody asked for it").is_empty()
	RoundHarness.network_command(_main, "correct_joins", _asked_about(hero, squad), SENDER_PEER)
	assert_array(squad.get_attached_heroes()).is_equal([hero])


## An imported Hero whom the repair lets go stays on their own in the rules too: the army list still names the unit.
func test_a_hero_let_go_by_a_repair_is_on_their_own_in_the_rules() -> void:
	_room()
	add_child(_net)
	var squad := _plain(1, "Rifles", 0.0)
	var hero := _plain(1, "Captain", 4.0)
	for u: GameUnit in [squad, hero]:
		if not u.source_data is OPRApiClient.OPRUnit:
			u.source_data = OPRApiClient.OPRUnit.new()
	squad.source_data.selection_id = "squad"
	hero.source_data.join_to_unit = "squad"
	_heroes_with({hero: squad})
	assert_str(str(BattleSim.capture(_main.opr_army_manager)["units"][hero.unit_id]["attached_to"])).is_equal(squad.unit_id)
	_repaired(squad, _heroes_with.bind({hero: null}), _heroes_with.bind({hero: squad}))
	_assert_with(hero, null)
	var seen: Dictionary = BattleSim.capture(_main.opr_army_manager)["units"]
	assert_str(str(seen[hero.unit_id]["attached_to"])).override_failure_message("the rules join them again").is_empty()
	assert_array(seen[squad.unit_id]["attached"]).is_empty()


## A block that was deleted after the round is no difference of that round: a late check is held against the joins of then.
func test_a_late_check_is_compared_with_the_joins_of_its_round() -> void:
	_room()
	var block := _block("Rifles", 0.0)
	var hero := _plain(1, "Captain", 4.0)
	var guards := _plain(1, "Guards", 16.0)
	_heroes_with({hero: block})
	var check := _check_of([guards])
	_main.opr_army_manager.advance_round()
	_main.opr_army_manager.retire_regiment(block)
	assert_object(hero.get_attached_to()).is_null()
	var ok := CoreActivation.checks_ok
	_receive(check)
	assert_array(_frames("activation_mismatch")).override_failure_message("a false difference").is_empty()
	assert_int(CoreActivation.checks_ok).is_equal(ok + 1)


## A third table that sees the Heroes as the winner does gets nothing of the repair: no place for a block that has moved on, no line.
func test_a_repair_goes_to_the_table_that_asked(blocks: bool, right: String, wrong: String, test_parameters := [
		[true, "Rifles", ""], [true, "", "Rifles"], [true, "Rifles", "Pikes"], [false, "Rifles", ""]]) -> void:
	_room()
	add_child(_net)
	var by_name := {"": null}
	for called: String in ["Rifles", "Pikes"]:
		var x_in := 0.0 if called == "Rifles" else 9.0
		by_name[called] = _block(called, x_in) if blocks else _plain(1, called, x_in)
	var hero := _plain(1, "Captain", 4.0)
	var sent := _repaired(by_name["Rifles"], _heroes_with.bind({hero: by_name[right]}), _heroes_with.bind({hero: by_name[wrong]}))
	var to_all := sent.filter(func(f: Dictionary) -> bool: return int(f["to"]) == 0).map(func(f: Dictionary) -> String: return str(f["p"].get("m", f["t"])))
	assert_array(to_all).override_failure_message("sent to everybody: %s" % [to_all]).is_empty()


## The token of a Hero shows while they are on their own, and that of the unit stands for both while they are with it.
func test_the_tokens_of_a_hero_follow_a_repair(state: String, joined: bool, test_parameters := [
		["shaken", true], ["shaken", false], ["fatigued", true], ["fatigued", false]]) -> void:
	_room()
	add_child(_net)
	var squad := _plain(1, "Rifles", 0.0)
	var hero := _plain(1, "Captain", 4.0)
	var tokens: RadialMenuController = _main.radial_menu_controller
	for u: GameUnit in [squad, hero]:
		u.set("is_" + state, true)
	var shows := func() -> bool: return tokens._get_unit_token_node(hero).has_node(state.capitalize() + "Marker")
	var stands := func(host: GameUnit) -> void:
		_heroes_with({hero: host})
		tokens.call("_update_%s_markers" % state, hero)
	stands.call(null if joined else squad)
	assert_bool(shows.call()).override_failure_message("fixture").is_equal(joined)
	_repaired(squad, _heroes_with.bind({hero: squad if joined else null}), stands.bind(null if joined else squad))
	assert_bool(shows.call()).override_failure_message("the token of the Hero").is_equal(not joined)


## What this table holds in the hand goes back before the repair: letting it go later moves nothing any more.
func test_a_repair_during_a_drag_leaves_nothing_in_the_hand(held: String, joined: bool, test_parameters := [
		["hero", true], ["block", true], ["block", false]]) -> void:
	_room()
	add_child(_net)
	var block := _block("Rifles", 0.0)
	var hero := _plain(1, "Captain", 4.0)
	var tray: RegimentTray = _main.opr_army_manager.regiments[block.unit_id].tray
	var om: Node3D = _main.object_manager
	var piece: Node3D = tray if held == "block" else (hero.models[0] as ModelInstance).node
	var place := func(host: GameUnit) -> void:
		om._reset_drag_state()
		_heroes_with({hero: host})
	var holds := func(host: GameUnit) -> void:
		place.call(host)
		om._deselect_all()
		om._add_to_selection(piece)
		om._drag_start_positions = {piece: piece.global_position}
		om._drag_start_rotations = {piece: piece.rotation.y}
		om._is_dragging = true
		piece.global_position += Vector3(3.0 * IN2M, 0.05, 0.0)
	_repaired(block, place.bind(block if joined else null), holds.bind(null if joined else block))
	_assert_with(hero, block if joined else null)
	var stood := tray.global_transform
	var hero_at: Vector3 = (hero.models[0] as ModelInstance).node.global_position
	assert_bool(om._is_dragging).override_failure_message("still held").is_false()
	om._cancel_drag()
	assert_vector(tray.global_position).is_equal_approx(stood.origin, Vector3.ONE * 0.001)
	assert_vector((hero.models[0] as ModelInstance).node.global_position).override_failure_message("the Hero").is_equal_approx(hero_at, Vector3.ONE * 0.001)
	om._reset_drag_state()


## ---- Step 52c: the last activation of a round ----

## The round's last activation: its fact ended the round here (advance_round) before its check came. The check is still
## compared - against the result of the round it names - and silent when that result agrees.
func test_the_rounds_last_check_is_compared_after_this_table_advanced() -> void:
	_room()
	var u := _plain(2, "Guards", 18.0)
	u.is_activated = true
	var check := _check_of([u])
	var ok_before := CoreActivation.checks_ok
	_main.opr_army_manager.advance_round()
	_receive(check)
	assert_array(_quiet_wire()).override_failure_message("%s" % [_names()]).is_empty()
	assert_int(CoreActivation.checks_ok).override_failure_message("the round's last check was not compared") \
		.is_equal(ok_before + 1)


## The same with a wound this table lost before the round ended: one notice, carrying the ended round's rows.
func test_a_late_check_that_differs_reports_the_ended_rounds_rows() -> void:
	_room()
	var u := _plain(2, "Guards", 18.0)
	u.is_activated = true
	var check := _check_of([u])
	u.models[1].wounds_current = 0
	var ended := CoreActivation.rows([u])
	_main.opr_army_manager.advance_round()
	_receive(check)
	var notes := _frames("activation_mismatch")
	assert_array(_names()).override_failure_message("%s" % [_names()]).contains_exactly(["activation_mismatch"])
	if notes.size() == 1:
		assert_array(notes[0]["p"]["rows"]).is_equal(ended)


## A check two rounds old cannot be compared: no frame, and it is counted (and warned), never dropped silently.
func test_a_check_of_an_older_round_is_counted_as_dropped() -> void:
	_room()
	var u := _plain(2, "Guards", 18.0)
	var check := _check_of([u])
	_main.opr_army_manager.advance_round()
	_main.opr_army_manager.advance_round()
	var dropped := CoreActivation.checks_dropped
	_receive(check)
	assert_array(_quiet_wire()).override_failure_message("%s" % [_names()]).is_empty()
	assert_int(CoreActivation.checks_dropped).is_equal(dropped + 1)


## The HOST makes the round's last activation: its End ends the round inside the activation door (hotseat_record_activation
## awaits the round end), so the round advance goes out first, then the activation fact, then the check - of the NEW round
## and of the refreshed state, which the guest compares after applying that advance (same ordered stream).
func test_the_hosts_last_activation_of_a_round_is_announced_after_the_round_advance() -> void:
	_room()
	_net.is_host = true
	var u := _plain(1, "Rifles", 0.0)
	var g := _plain(2, "Guards", 18.0)
	g.is_activated = true
	g.activation_round = 1
	await _start_and_end(u)
	await _runner.simulate_frames(5)
	assert_int(_main.opr_army_manager.current_round).override_failure_message("precondition: the End ended round 1") \
		.is_equal(2)
	var order := _names().filter(func(n: String) -> bool:
		return n in ["sync_round_advance", "sync_unit_activation", "activation_check"])
	assert_array(order).override_failure_message("%s" % [_names()]) \
		.contains_exactly(["sync_round_advance", "sync_unit_activation", "activation_check"])
	var checks := _frames("activation_check")
	if checks.size() == 1:
		assert_int(int(checks[0]["p"]["round"])).is_equal(2)
		assert_str(str(checks[0]["p"]["digest"])).is_equal(CoreActivation.digest([u]))


## The guest's side of that: it applied the host's round advance (it came first on the stream), so the check of the new
## round is compared as a current check - counted as matched, never as dropped.
func test_a_check_of_the_new_round_after_the_advance_is_compared_not_dropped() -> void:
	_room()
	var h := _plain(1, "Rifles", 0.0)
	_main.opr_army_manager.advance_round()
	var ok_before := CoreActivation.checks_ok
	var dropped := CoreActivation.checks_dropped
	_receive(_check_of([h], 2))
	assert_int(CoreActivation.checks_ok).is_equal(ok_before + 1)
	assert_int(CoreActivation.checks_dropped).is_equal(dropped)


## The round-end snapshot is taken only where checks run: a room. Solo (an AI seat, no session) and hotseat take none.
func test_the_round_end_snapshot_is_taken_in_a_room_only() -> void:
	for room in [false, true]:
		_room(room, RulesAutomation.Level.AUTOMATIC, {2: true} if not room else {})
		_plain(1, "Rifles%s" % room, 0.0)
		CoreActivation.reset_all(_main)
		_main.opr_army_manager.advance_round()
		assert_int(CoreActivation._ended_round).override_failure_message("room %s" % room) \
			.is_equal(_main.opr_army_manager.current_round - 1 if room else -1)


## ---- Quit with an open activation: the network manager has left the tree before main's `_exit_tree` ----

## Measured on a real quit (two-instance run): main is still in the tree and not queued, its network manager child is
## already out of it, so `multiplayer` is null. No tree is no session - not a script error.
func test_the_real_network_manager_outside_the_tree_reports_no_session() -> void:
	var nm = auto_free(preload("res://scripts/network_manager.gd").new())
	var active = nm.is_multiplayer_active()
	assert_bool(active is bool and not active).override_failure_message("outside the tree it said: %s" % [active]).is_true()


## The quit order itself: a session open, the real network manager out of the tree, then main's `_exit_tree` work. The
## refresh inside `close_session` asks `applies`, which asks the network manager; without the guard that dies on the null
## `multiplayer` and `reset_all` stops before it forgets the rest.
func test_closing_an_open_activation_after_the_network_manager_left_the_tree_forgets_everything() -> void:
	_room()
	var u := _plain(1, "Rifles", 0.0)
	_plain(2, "Guards", 18.0)
	await _main.radial_menu_controller.card_start_activation(u)
	assert_bool(CoreActivation.session_open(u.unit_id)).override_failure_message("precondition: a session").is_true()
	var om: Node3D = _main.object_manager
	om._selected_objects.clear()
	om._selected_objects.append(u.models[0].node)   # one selected unit that is not activated: the refresh reaches `applies`
	var parent := _real_net.get_parent()
	assert_object(parent).override_failure_message("precondition: the real network manager is a child").is_not_null()
	_main.network_manager = _real_net
	parent.remove_child(_real_net)
	CoreActivation._announced["probe"] = 1   # one of the things `reset_all` forgets after it closed the sessions
	CoreActivation.reset_all(_main)
	parent.add_child(_real_net)
	assert_bool(CoreActivation.session_open(u.unit_id)).override_failure_message("the session stayed open").is_false()
	assert_bool(CoreActivation._announced.is_empty()).override_failure_message("reset_all stopped early").is_true()


## ---- Step 36: the unit card's "End activation" and "Cancel" follow the session (O9, O14 (1b)) ----

## The activation buttons the presented card shows, sorted.
func _card_buttons() -> Array:
	var out: Array = []
	for n: Node in _main.unit_dock.find_children("*", "Button", true, false):
		var b := n as Button
		if b.is_visible_in_tree() and b.text in ["Activate", "End activation", "Cancel"]:
			out.append(b.text)
	out.sort()
	return out


func _press(label: String) -> void:
	for n: Node in _main.unit_dock.find_children("*", "Button", true, false):
		if (n as Button).text == label and (n as Button).is_visible_in_tree():
			(n as Button).pressed.emit()
			return
	assert_bool(false).override_failure_message("no %s button on the card: %s" % [label, _card_buttons()]).is_true()


func _present(u: GameUnit) -> void:
	_main.unit_dock.present_unit(u)
	await E2EBoot.settle(get_tree())


func _off_shown() -> bool:
	return (_main._movement_cap_buttons[ObjectManager.MovementCap.OFF] as Button).visible


## Step 36: no session -> "Activate" only; the Start -> "End activation" and "Cancel"; the first die -> "End activation"
## only; pressing it marks the unit Activated through the one door, closes the session and the selector row shows Off again.
func test_the_card_follows_the_session_and_end_activation_ends_it() -> void:
	_room()
	var u := _plain(1, "Rifles", 0.0)
	_plain(2, "Guards", 18.0)
	await _present(u)
	assert_array(_card_buttons()).is_equal(["Activate"])
	await _main.radial_menu_controller.card_start_activation(u)
	_main.object_manager._deselect_all()
	_main.object_manager._add_to_selection((u.models[0] as ModelInstance).node)
	await _runner.simulate_frames(2)
	assert_array(_card_buttons()).is_equal(["Cancel", "End activation"])
	assert_bool(_off_shown()).override_failure_message("Off shown during the activation").is_false()
	CoreActivation.note_die(_main)
	await _runner.simulate_frames(2)
	assert_array(_card_buttons()).override_failure_message("a Cancel after the first die").is_equal(["End activation"])
	_press("End activation")
	await _runner.simulate_frames(6)
	assert_bool(u.is_activated).override_failure_message("End did not activate").is_true()
	assert_bool(CoreActivation.session_open(u.unit_id)).override_failure_message("the session stays open").is_false()
	assert_bool(_off_shown()).override_failure_message("Off still hidden after the End").is_true()
	assert_array(_card_buttons()).is_empty()


## Step 36: "Cancel" takes the unit back (step 35) - not activated, session closed, the card offers "Activate" again; a round
## advance (a remote one here) and the radial/chip door's End close an open session too.
func test_cancel_and_the_other_ways_to_end_an_activation_close_the_session() -> void:
	_room()
	var u := _plain(1, "Rifles", 0.0)
	var v := _plain(1, "Scouts", 6.0)
	_plain(2, "Guards", 18.0)
	await _present(u)
	await _main.radial_menu_controller.card_start_activation(u)
	await _runner.simulate_frames(2)
	_press("Cancel")
	await _runner.simulate_frames(3)
	assert_bool(u.is_activated).override_failure_message("a cancel activated the unit").is_false()
	assert_bool(CoreActivation.session_open(u.unit_id)).override_failure_message("a cancel left the session").is_false()
	assert_array(_card_buttons()).is_equal(["Activate"])
	await _main.radial_menu_controller.card_start_activation(v)
	_main._on_remote_round_advanced()
	assert_bool(CoreActivation.session_open(v.unit_id)).override_failure_message("a round advance left the session").is_false()
	await _start_and_end(u)   # the door a resolved shot or charge ends through (card_toggle_activation)
	assert_bool(CoreActivation.session_open(u.unit_id)).override_failure_message("the toggle door left the session").is_false()


## Step 36: a dock outside the tree (the quit order) is not redrawn: closing a session there is quiet.
func test_closing_a_session_with_the_dock_outside_the_tree_is_quiet() -> void:
	_room()
	var u := _plain(1, "Rifles", 0.0)
	_plain(2, "Guards", 18.0)
	await _present(u)
	await _main.radial_menu_controller.card_start_activation(u)
	var dock: Node = _main.unit_dock
	var holder: Node = dock.get_parent()
	holder.remove_child(dock)
	CoreActivation.close_session(_main, u.unit_id)
	holder.add_child(dock)
	assert_bool(CoreActivation.session_open(u.unit_id)).is_false()


## ---- Step 69 (D3 yes): the card's End goes through the core, so a move without a shot tests Dangerous terrain ----

const IN2M := 0.0254


## A four-model squad of `pid` at `x_in`, one rifle each: one casualty of four ends no morale test.
func _squad(pid: int, uname: String, x_in: float, id_base := 0) -> GameUnit:
	var u := ParityTable._make_unit(_main, {"player": pid, "name": uname, "models": 4, "x_in": x_in, "z_step_in": 1.2,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "gf", "faction_folder": "robot_legions", "rules": []},
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 4, "rules": []})
	for i in u.models.size():
		(u.models[i] as ModelInstance).model_index = i
		(u.models[i] as ModelInstance).node.set_meta("network_id", 900 + 10 * pid + i + id_base)
		(u.models[i] as ModelInstance).node.set_meta("model_instance", u.models[i])   # the move ledger and its chalk read it
	return u


## Dangerous terrain from x 3" to 6" (one painted column of the table's own overlay, rows covering the squad's width): the
## overlay is what the core's board is read from.
func _hazard() -> void:
	var o = _main.terrain_overlay
	for z in [-4.5, -1.5, 1.5, 4.5, 7.5]:
		o.grid_cells[o.world_to_cell(Vector3(4.5, 0.0, z) * IN2M)] = o.TerrainType.DANGEROUS


## One real drag of every model of `u` `dx_in` inches east, landed (one drop: the Start's activation checks it and records its path).
func _drag_east(u: GameUnit, dx_in: float) -> void:
	var om: Node3D = _main.object_manager
	var a: Node3D = (u.models[0] as ModelInstance).node
	om._selected_objects.clear()
	for m in u.models:
		om._selected_objects.append((m as ModelInstance).node)
	var cam: Camera3D = _main.get_viewport().get_camera_3d()
	var at := Vector3(a.global_position.x, 0.0, a.global_position.z)   # the table-plane point the pick ray hits
	om._start_dragging(cam.unproject_position(at))
	om._update_drag(cam.unproject_position(at + Vector3(dx_in * IN2M, 0.0, 0.0)))
	await _runner.simulate_frames(1)
	om._stop_dragging()
	await _runner.simulate_frames(3)
	await DropLanding.landed(get_tree(), u.models.map(func(m: ModelInstance) -> Node3D: return m.node))
	await get_tree().create_timer(0.3).timeout


## A seed whose first four dice hold exactly one 1: the squad's Dangerous test costs it one model.
func _one_casualty_seed() -> int:
	for s in 200:
		var r := RandomNumberGenerator.new()
		r.seed = s
		var ones := 0
		for _i in 4:
			ones += 1 if r.randi_range(1, 6) == 1 else 0
		if ones == 1:
			return s
	return -1


## Dice rolls (tray `roll_started`) from now on, counted in `[0]`.
func _count_rolls() -> Array:
	var n := [0]
	_main.dice_roller_control.roll_started.connect(func() -> void: n[0] += 1)
	return n


## Two drops (5" into the strip, then 4" out into the open) under Rush, then End on the card: exactly one roll (the Dangerous
## test of the walked path, not of where the unit stands), its casualty landed, the unit Activated, the session closed.
func test_the_card_end_tests_dangerous_terrain_on_the_walked_path() -> void:
	_room()
	_hazard()
	var u := _squad(1, "Rifles", 0.0)
	_plain(2, "Guards", 18.0)
	await _main.radial_menu_controller.card_start_activation(u)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.RUSH)
	await _drag_east(u, 5.0)
	await _drag_east(u, 4.0)
	assert_float((u.models[0] as ModelInstance).node.global_position.x / IN2M).override_failure_message("the drags did not run").is_equal_approx(9.0, 0.1)
	var seed_found := _one_casualty_seed()
	assert_int(seed_found).is_greater(-1)
	_main.seed_tray_rng(seed_found)
	var rolls := _count_rolls()
	await _main.radial_menu_controller.card_end_activation(u)
	assert_int(rolls[0]).override_failure_message("rolls at the End").is_equal(1)
	assert_int(u.get_alive_count()).override_failure_message("the casualty did not land").is_equal(3)
	assert_bool(u.is_activated).is_true()
	assert_bool(CoreActivation.session_open(u.unit_id)).is_false()


## No move: nothing is tested, nothing rolls.
func test_the_card_end_rolls_nothing_without_a_move() -> void:
	_room()
	_hazard()
	var u := _squad(1, "Rifles", 0.0)
	_plain(2, "Guards", 40.0)
	await _main.radial_menu_controller.card_start_activation(u)
	var rolls := _count_rolls()
	await _main.radial_menu_controller.card_end_activation(u)
	assert_int(rolls[0]).override_failure_message("rolls at a still End").is_equal(0)
	assert_bool(u.is_activated).is_true()


## A shot that already went through the core (`last_target`) held the walked path's Dangerous test in its own run: the End
## after it - over the same hazard - does not test it twice.
func test_the_card_end_after_a_shot_does_not_test_the_path_twice() -> void:
	_room()
	_hazard()
	var u := _squad(1, "Rifles", 0.0)
	var foe := _plain(2, "Guards", 40.0)
	await _main.radial_menu_controller.card_start_activation(u)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.RUSH)
	await _drag_east(u, 5.0)
	await _drag_east(u, 4.0)
	CoreActivation.last_target = foe
	var rolls := _count_rolls()
	await _main.radial_menu_controller.card_end_activation(u)
	assert_int(rolls[0]).override_failure_message("rolls at the End after a shot").is_equal(0)
	assert_bool(u.is_activated).is_true()
	assert_int(u.get_alive_count()).is_equal(4)


## A second press while the End's dice are still rolling is swallowed: the core is asked once.
func test_a_second_end_press_during_the_dice_is_swallowed() -> void:
	_room()
	_hazard()
	var u := _squad(1, "Rifles", 0.0)
	_plain(2, "Guards", 18.0)
	await _main.radial_menu_controller.card_start_activation(u)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.RUSH)
	await _drag_east(u, 5.0)
	await _drag_east(u, 4.0)
	var second := [null]
	var again := Callable(CoreActivation, &"end")   # a coroutine: called by hand, it answers at once when it is swallowed
	var on_throw := func(_kind: String, _index: int) -> void: second[0] = again.call(_main, u)
	assert_bool(await CoreActivation.end(_main, u, on_throw)).override_failure_message("the first End did not finish").is_false()
	assert_bool(second[0] == true).override_failure_message("the second press was not swallowed: %s" % [second]).is_true()



## A move under Charge that ends without a charge is a Rush: the core takes the End and the activation ends.
func test_the_card_end_of_a_charge_declaration_is_taken_as_a_rush() -> void:
	_room()
	var u := _squad(1, "Rifles", 0.0)
	_plain(2, "Guards", 18.0)
	await _main.radial_menu_controller.card_start_activation(u)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.CHARGE)
	await _drag_east(u, 5.0)
	await _main.radial_menu_controller.card_end_activation(u)
	assert_bool(u.is_activated).override_failure_message("the Charge End was refused").is_true()
	assert_bool(CoreActivation.resolved_by_core(_main, u)).override_failure_message("the core did not take the End").is_true()
	assert_bool(CoreActivation.session_open(u.unit_id)).is_false()
	assert_array(_main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e["text"]).contains("step path"))).is_empty()


## The core can refuse an End (here a placed move over the Advance allowance, which the drop door never lets through: the
## transcript is edited by hand): its reason is logged once, the activation stays open and the unit is not activated.
func test_a_refusal_of_the_core_leaves_the_activation_open_and_says_why() -> void:
	var was: bool = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true
	_room()
	var u := _squad(1, "Rifles", 0.0)
	_plain(2, "Guards", 18.0)
	# Inject exactly nine inches from the start, independent of how the bases settle on the drag.
	var starts := u.models.map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
	await _main.radial_menu_controller.card_start_activation(u)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	await _drag_east(u, 4.0)
	var placed: Dictionary = (CoreActivation._sessions[u.unit_id]["transcript"] as Array) \
		.filter(func(e: Dictionary) -> bool: return str(e.get("t", "")) == "placed")[0]
	placed["positions"] = starts.map(func(p: Vector3) -> Vector3: return p + Vector3(9.0 * IN2M, 0.0, 0.0))
	placed["trails"] = [[], [], [], []]
	await _main.radial_menu_controller.card_end_activation(u)
	GraphicsSettings.enforce_movement_limit = was
	var refusal := "Rifles: a model moved 9.0\" - the Advance allowance is 6.0\"."
	assert_int(_main.battle_log.entries().filter(func(e: Dictionary) -> bool: return str(e["text"]) == refusal).size()) \
		.override_failure_message("the refusal line: %s" % [_main.battle_log.entries().slice(-3)]).is_equal(1)
	assert_bool(u.is_activated).override_failure_message("a refused End activated the unit").is_false()
	assert_bool(CoreActivation.session_open(u.unit_id)).override_failure_message("a refused End closed the session").is_true()


## ---- Step 69b: every End door asks the core; the drag lift never reaches the core ----

## The radial menu's End and the "Activated" chip's End end a moved squad through the core like the card's: one roll (the
## Dangerous test of the walked path), the casualty gone from the table, the unit Activated.
func test_the_radial_and_the_chip_end_test_dangerous_terrain_too() -> void:
	_room()
	_hazard()
	_plain(2, "Guards", 18.0)
	var doors := {
		"radial": func(u: GameUnit) -> void: await _main.radial_menu_controller._on_action_selected("toggle_activate", {"game_unit": u}),
		"chip": func(u: GameUnit) -> void: await _main.radial_menu_controller.card_toggle_activation(u),
	}
	var bad: Array = []
	var base := 0
	for door in doors:
		base += 100
		var u := _squad(1, "Rifles-%s" % door, 0.0, base)
		await _main.radial_menu_controller.card_start_activation(u)
		_main.object_manager.set_movement_cap(ObjectManager.MovementCap.RUSH)
		await _drag_east(u, 5.0)
		await _drag_east(u, 4.0)
		_main.seed_tray_rng(_one_casualty_seed())
		var rolls := _count_rolls()
		await (doors[door] as Callable).call(u)
		if rolls[0] != 1 or u.get_alive_count() != 3 or not u.is_activated:
			bad.append("%s: %d rolls, %d alive, activated %s" % [door, rolls[0], u.get_alive_count(), u.is_activated])
	assert_array(bad).is_empty()


## A 6" x 1" container box 2.5" east of the squad's start (its z span covers both models), a target 12" east.
func _container_board() -> Array:
	_room()
	_main.terrain_overlay._blocker_obbs.append({"c": Vector2(3.0, 0.6) * IN2M, "he": Vector2(0.5, 3.0) * IN2M, "yaw": 0.0})
	return [_plain(1, "Rifles", 0.0), _plain(2, "Guards", 12.0)]


## The placement the drop door hands the core stands on the ground (the node's own height after the drop, not the drag's 2"
## lift), so a unit that stepped 1" east behind a container the table's sight blocks cannot shoot over it. Control (own
## case, no container): the same step and shot fire.
func test_the_drag_lift_never_reaches_the_core_and_sight_is_unchanged() -> void:
	var b := _container_board()
	var u: GameUnit = b[0]
	await _main.radial_menu_controller.card_start_activation(u)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	await _drag_east(u, 1.0)
	var placed: Array = ((CoreActivation._sessions[u.unit_id]["transcript"] as Array) \
		.filter(func(e: Dictionary) -> bool: return str(e.get("t", "")) == "placed")[0] as Dictionary)["positions"]
	for i in placed.size():
		assert_float((placed[i] as Vector3).y).override_failure_message("placed y of model %d: %s" % [i, placed[i]]) \
			.is_equal_approx((u.models[i] as ModelInstance).node.global_position.y, 0.0001)
	var rolls := _count_rolls()
	assert_bool(await CoreActivation.human_shoot(_main, u, b[1])).is_true()
	assert_int(rolls[0]).override_failure_message("a unit shot over a container the table's sight blocks").is_equal(0)


func test_the_same_step_without_the_container_fires() -> void:
	_room()
	var u := _plain(1, "Rifles", 0.0)
	var foe := _plain(2, "Guards", 12.0)
	await _main.radial_menu_controller.card_start_activation(u)
	_main.object_manager.set_movement_cap(ObjectManager.MovementCap.ADVANCE)
	await _drag_east(u, 1.0)
	var rolls := _count_rolls()
	assert_bool(await CoreActivation.human_shoot(_main, u, foe)).is_true()
	assert_int(rolls[0]).override_failure_message("no shot without the container").is_greater(0)
