extends Node
## Deterministic, command-driven peer used by run_two_instance.py.
## Test control travels through files; game state travels through the real relay.

const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const RulesRoomFacade := preload("res://test/support/rules_room_facade.gd")
const STATE_WRITE_INTERVAL_S := 0.10
const SPELL_UNIT := "mp2_spell"
const FATIGUE_UNIT := "mp2_fatigue"
const GROWTH_UNIT := "mp2_growth"
const HOST_LOS_UNIT := "mp2_los_host"
const GUEST_LOS_UNIT := "mp2_los_guest"
const CARGO_UNIT := "mp2_cargo"
const TRANSPORT_UNIT := "mp2_transport"
const AI_STRIKER_UNIT := "mp2_aistrike"
const SAVE_DEFENDER_UNIT := "mp2_defend"
const SAVE_WEAPON := "Harness Blade"
const OwnerResendHarness := preload("res://test/support/owner_resend_harness.gd")
const SPELL_NAME := "Harness Round Buff"
const GROWTH_KEY := "growth_piercing_growth"
const P1A_UNIT := "mp2_p1a"
const P1B_UNIT := "mp2_p1b"
const P1C_UNIT := "mp2_p1c"
const P2A_UNIT := "mp2_p2a"
## #1882: the guest's own caster for the interference ask (a seat that can lend tokens).
const GUEST_CASTER_UNIT := "mp2_guestcaster"
const INTERFERENCE_SPELL := "Harness Hex"
## 3.5: the guest's Advance & Shoot gun (P2 Alpha, three models).
const AUTO_WEAPON := "Harness Rifle"
## MP1 (--feat-marks): once-per-game Feat bearers, one per side per latch family. Real registry rows.
const FEAT_SPECS := [
	["mp2_pierce_h", 1, "Pierce Host", Vector3(-0.30, 0.0, -0.20), "aof", "ogres", "Piercing Feat"],
	["mp2_pierce_g", 2, "Pierce Guest", Vector3(0.30, 0.0, -0.20), "aof", "ogres", "Piercing Feat"],
	["mp2_prot_h", 1, "Shield Host", Vector3(-0.30, 0.0, 0.20), "gf", "robot_legions", "Protection Feat"],
	["mp2_prot_g", 2, "Shield Guest", Vector3(0.30, 0.0, 0.20), "gf", "robot_legions", "Protection Feat"],
]
const FEAT_FLAG_PREFIXES := ["shot_feat_used_", "ignore_feat_used_", "speed_feat_used_"]
## One-core P3 step 54 (--one-core): plain units (two models, one plain rifle) for the activation digest check.
## One unit a side: the guest's activation is the LAST of round 1, so the host ends the round on its activation fact.
const OC_SPECS := [["mp2_oc_h1", 1, "Core Host", Vector3(-0.30, 0.0, 0.10)], ["mp2_oc_g1", 2, "Core Guest", Vector3(0.30, 0.0, 0.10)]]

## P4.D-25 (--one-core): a host shooter (2 attacks at 2+) and a guest-owned defender (three plain models, two loadouts, a 6+
## save): the volley's wound allocation is the guest's to answer. Spawned on both peers by `setup_wound_alloc`. The defender
## carries no unit rule, so the core door takes it (the slice refuses Tough for now): mixed loadouts are its choice.
const WA_SHOOTER := "mp2_wa_h"
const WA_DEFENDER := "mp2_wa_g"
const PR_ATTACKER := "mp2_pr_a"   # step 29e-2b: the push phase's gunner (the side on turn) and the pushed four-model squad
const PR_DEFENDER := "mp2_pr_d"
const DANG_UNIT := "mp2_dang_g"   # dangerous terrain wound_alloc: guest-owned mixed-Tough unit
const DANG_DROP_UNIT := "mp2_dang_drop"   # dangerous terrain peer-drop mid-prompt fallback unit
## --mission-reserves: a roles mission (The Rescue, GF v3.6.0 p.26) with two guest-owned mission reserves. The host rolls
## them at the round-2 start through the core door; the guest places the one the host's die let in.
const MR_HOST := "mp2_mr_host"
const MR_GUEST := "mp2_mr_guest"
const MR_RESERVES := ["mp2_mr_a", "mp2_mr_b"]
const MR_SPOT := Vector3(0.80, 0.0, 0.0)   # within 12" of the right table edge, far from the host's unit
## --vanguard: the room is still deploying; the guest's Vanguard unit is dragged on after it was deployed (army books v3.6.1).
const VG_HOST := "mp2_vg_h"
const VG_GUEST := "mp2_vg_g"
const ReserveFacade := preload("res://test/support/reserve_facade.gd")
const RedeployFacade := preload("res://test/support/redeploy_facade.gd")
const CoopR2Facade := preload("res://test/support/coop_online_r2_facade.gd")
const CoopRulesFacade := preload("res://test/support/coop_rules_facade.gd")
const CoopRegimentsFacade := preload("res://test/support/coop_regiments_facade.gd")
## M4b (--include-regiment): the host's 10-model AoF:R regiment, spawned alike on both peers (members 9800.., tray 9799),
## formed on its tray at frontage 5; the host moves it through the core move door and the guest must see the same block.
const REG_UNIT := "mp2_reg_h1"
const REG_NET0 := 9800
const REG_TRAY_NET := 9799
const IN2M := 0.0254
var _reg_old_pose: Dictionary = {}   # M4b mismatch: the guest's pre-landing block pose for the forced resend test
## Co-op Regiments sides proof: one block per seat, host and guest humans against a computer seat.
const CR_HOST := "mp2_cr_h1"
const CR_GUEST := "mp2_cr_g1"
const CR_AI := "mp2_cr_a1"
const CR_NET0 := 9700
const CR_TRAY_NET := 9760
var _coop_expected := {}
var _coop_choice := ""
var _coop_handle := 0
var _coop_verdict := ""

var _args: Dictionary = {}
var _main: Node = null
var _role := "host"
var _run_dir := ""
var _command_path := ""
var _state_path := ""
var _ack_path := ""
var _last_state_ms := 0
var _last_seq := 0
var _acked_seq := 0
var _command_busy := false
var _fixture_ready := false
var _failed := false
var _failure := ""
var _room_code := ""
var _los_result: Dictionary = {"visible": false, "label_visible": false, "text": ""}
var _remote_save_wounds := -1   # result of the in-flight remote save batch (-1 = none yet)
var _remote_save_faces := -1   # how many dice that batch ended with (0 = it ended without any)
var _interference_spent := -1   # #1882: result of the in-flight interference ask (-1 = none yet)
var _last_refusal := ""         # 3.6: the last off-turn refusal text, for the alternation gate
var _left: Dictionary = {}      # bugs 9+10: what the scene after End Battle inherits (host)
var _start_q_up := false        # the host's start question was on screen last snapshot
var _start_q_count := 0         # how many times it appeared (asked once per room)
var _host_left_at := 0.0        # bugs 9+10: unix time the guest's "host left" notice appeared
var _net_status_seen: Array = []  # bug 4: every network status text shown, in order (the hiccup notice)
var _expect_link_cut := false     # step 23: a reconnect failure is data, not a test failure
var _link_events: Array = []      # step 23: relay rejoin signals in order ({"t_ms", "e", "arg"})
var _auto_preview: Array = []     # 3.5: the guest's previewed landing, one [x, y, z] per model
var _auto_verb_done := false      # 3.5: the guest's clicked verb ran to its end
var _auto_goal := Vector3.ZERO     # 1.8f: the table point the guest's Advance aims at
var _protect_done: Dictionary = {}  # MP1: unit id -> wounds left after its once-per-game ignore roll
var _tray_rolls: Array = []       # 3.5: every roll this tray showed, "local: <purpose>" / "remote: <purpose>"
var _oc_received: Dictionary = {}   # step 54: digest-check command types this table received, type -> count
var _reg_received: Dictionary = {}   # All regiment RPCs since joining, including any from a restore.
var _wa_armed := false              # P4.D-25: the guest's batch dice are switched off once its defence roll is in
var _wa_prompt := {"opened": 0, "clicks": 0}   # P4.D-25: the guest's wound prompt: opened, scripted clicks fed
var _saved_choice_timeout := 0.0
var _pr := {"opened": 0, "spot": [], "pushed": 0}   # step 29e-2b: the defender's re-place: prompt opened, its dragged spot
var _dang := {"opened": 0, "clicks": 0, "done": 0, "drop_opened": 0}
var _dang_armed := false


func _ready() -> void:
	_args = _parse_args(OS.get_cmdline_user_args())
	_role = str(_args.get("role", "host"))
	_run_dir = str(_args.get("run-dir", ""))
	if _run_dir.is_empty():
		_fail("--run-dir is required")
		get_tree().quit(2)
		return
	_command_path = _run_dir.path_join("%s.command.json" % _role)
	_state_path = _run_dir.path_join("%s.state.json" % _role)
	_ack_path = _run_dir.path_join("%s.ack.json" % _role)
	seed(int(_args.get("seed", "240904")))
	_expect_link_cut = _args.has("expect-link-cut")

	var relay_url := str(_args.get("relay-url", "ws://127.0.0.1:8765"))
	var code := str(_args.get("code", ""))
	ProjectSettings.set_setting("niemandsland/harness_mode", true)
	ProjectSettings.set_setting("niemandsland/player_name", "MP2-%s" % _role)
	ProjectSettings.set_setting("niemandsland/identity_token_override", "mp2-token-%s" % _role)
	ProjectSettings.set_setting("niemandsland/pending_internet_lobby", true)
	ProjectSettings.set_setting("niemandsland/internet_is_host", _role == "host")
	ProjectSettings.set_setting("niemandsland/internet_relay_url", relay_url)
	ProjectSettings.set_setting("niemandsland/internet_public", false)
	if _role != "host":
		ProjectSettings.set_setting("niemandsland/internet_room_code", code)

	_log("start relay=%s seed=%s" % [relay_url, str(_args.get("seed", "240904"))])
	_main = load("res://scenes/main.tscn").instantiate()
	_main.name = "Main"
	_listen_net_status()
	get_tree().root.call_deferred("add_child", _main)
	call_deferred("_wire_signals")


func _watch_regiment_messages(lobby) -> void:
	if (_args.has("regiment-wounds") or _args.has("regiment")) and not lobby.relay_peer.command_received.is_connected(_count_regiment):
		lobby.relay_peer.command_received.connect(_count_regiment)


func _count_regiment(_from: int, data: PackedByteArray) -> void:
	var envelope := MPCommand.decode(data)
	if envelope.get("t") == "rpc":
		var method := str(envelope.p.get("m", ""))
		if method.begins_with("sync_regiment_") or (_args.has("regiment") and method == "sync_model_wounds"):
			_reg_received[method] = int(_reg_received.get(method, 0)) + 1


func _wire_signals() -> void:
	get_tree().current_scene = _main
	var lobby = _main.get("internet_lobby") if _main != null else null
	if lobby == null:
		_fail("main has no internet_lobby")
		return
	lobby.room_code_ready.connect(func(code: String) -> void:
		_room_code = code
		_watch_regiment_messages(lobby)
		_log("CODE %s" % code))
	lobby.internet_connected.connect(func(_peer_id: int) -> void:
		_room_code = str(lobby.room_code)
		_watch_regiment_messages(lobby)
		_log("joined room %s" % _room_code))
	lobby.internet_connection_failed.connect(func(reason: String) -> void:
		_fail("connection failed: %s" % reason))
	# Step 23: the link-cut scenario EXPECTS the host's rejoin to fail at least once; the events are
	# the evidence, so the two production-fatal signals become log lines there.
	lobby.relay_reconnecting.connect(func() -> void: _link_events.append(
		{"t_ms": Time.get_ticks_msec(), "e": "relay_reconnecting", "arg": ""}))
	lobby.relay_reconnected.connect(func() -> void: _link_events.append(
		{"t_ms": Time.get_ticks_msec(), "e": "relay_reconnected", "arg": ""}))
	lobby.relay_reconnect_failed.connect(func(reason: String) -> void:
		_link_events.append({"t_ms": Time.get_ticks_msec(), "e": "relay_reconnect_failed", "arg": reason})
		if _expect_link_cut:
			_log("reconnect failed: %s" % reason)
			return
		_fail("reconnect failed: %s" % reason))
	lobby.host_paused.connect(func() -> void: _link_events.append(
		{"t_ms": Time.get_ticks_msec(), "e": "host_paused", "arg": ""}))
	lobby.host_rejoined.connect(func() -> void: _link_events.append(
		{"t_ms": Time.get_ticks_msec(), "e": "host_rejoined", "arg": ""}))
	var nm = _main.get("network_manager")
	if nm != null and (_args.has("one-core") or _args.has("regiment")):
		nm.command_received.connect(func(type: String, _payload: Variant, _from: int) -> void:
			if type.begins_with("activation_"):
				_oc_received[type] = int(_oc_received.get(type, 0)) + 1)
	if nm != null and _expect_link_cut:
		nm.command_received.connect(func(type: String, _payload: Variant, from_peer: int) -> void:
			_log("command %s from %d" % [type, from_peer]))
	lobby.internet_disconnected.connect(func() -> void:
		_link_events.append({"t_ms": Time.get_ticks_msec(), "e": "internet_disconnected", "arg": ""})
		if _expect_link_cut:
			_log("internet session disconnected")
			return
		if not _failed and not _args.has("leave"):
			_fail("internet session disconnected"))
	_write_state()


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	var net_label = _main.get("network_status_label") if is_instance_valid(_main) else null
	if net_label is Label:   # fallback for the few texts main.gd writes straight to the label ("Hosting …")
		_record_net_status(net_label.text)
	if now - _last_state_ms >= int(STATE_WRITE_INTERVAL_S * 1000.0):
		_last_state_ms = now
		_write_state()
	if not _command_busy:
		_poll_command()


## #1958: GameMenu.set_status reports every network status the game sets, so two statuses set inside one
## frame are both recorded (the per-frame look at the label saw only the last). Set by name, so this file
## still loads against a GameMenu without the observer (the red/green check puts the game side back).
func _listen_net_status() -> void:
	var menu: Script = GameMenu
	menu.set(&"status_observer", _on_net_status_set)


func _on_net_status_set(label: Label, text: String) -> void:
	if is_instance_valid(_main) and label == _main.get("network_status_label"):
		_record_net_status(text)


## Appends `text` unless it repeats the last entry (the frame sample re-reads what the observer recorded).
func _record_net_status(text: String) -> void:
	if _net_status_seen.is_empty() or _net_status_seen[-1] != text:
		_net_status_seen.append(text)


func _session_ready() -> bool:
	if not is_instance_valid(_main):
		return false
	var nm = _main.get("network_manager")
	var lobby = _main.get("internet_lobby")
	if nm == null or lobby == null or not nm.is_multiplayer_active():
		return false
	if str(lobby.room_code).is_empty() or nm.get_my_player_slot() <= 0:
		return false
	var occupied: Dictionary = {}
	for peer_id in nm.peer_to_slot:
		occupied[int(nm.peer_to_slot[peer_id])] = true
	return occupied.has(1) and occupied.has(2)


func _poll_command() -> void:
	if not FileAccess.file_exists(_command_path):
		return
	var data := _read_json(_command_path)
	var seq := int(data.get("seq", 0))
	if seq <= _last_seq:
		return
	_last_seq = seq
	_command_busy = true
	_run_command(seq, str(data.get("action", "")), data.get("args", {}))


## The action that answers a question -> the question's title.
const CARDS := {"answer_start_question": "Play with rules automation?", "answer_rules_card": "Turn on automatic rules?",
	"answer_board_card": "Lay a new board?"}


func _run_command(seq: int, action: String, payload: Dictionary) -> void:
	var ok := true
	var error := ""
	var before_join: bool = action == "setup" and _role == "host" and _args.get("regiment-wounds") == "late"
	if action not in ["quit", "snapshot", "leave_to_menu", "confirm_clear"] and not before_join \
			and not _session_ready():   # confirm_clear: a clear while one is away
		ok = false
		error = "session is not ready"
	elif action not in ["setup", "quit", "snapshot", "leave_to_menu", "close_window", "answer_start_question", "answer_rules_card", "answer_board_card", "set_game_system",
			"lay_board", "new_board", "roll_off"] and not _fixture_ready \
			and not _args.has("redeploy-setup"):   # its rejoined guest never runs setup, the table comes from the host
		ok = false
		error = "fixture is not ready"
	elif action == "setup":
		ok = await _setup_fixture()
		if not ok:
			error = "fixture setup failed"
	elif action == "place_spell":
		ok = _require_role("host", action)
		if ok:
			_main._solo_place_spell_tokens(SPELL_NAME, [_unit(SPELL_UNIT)], {
				"grants_rule": "Poison", "once": false, "duration": "round",
				"modifier": {"def_mod": 1, "advance_in": 4, "rush_in": 4},
			})
	elif action == "set_fatigue":
		ok = _require_role("host", action)
		if ok:
			_main.radial_menu_controller.card_toggle_fatigued(_unit(FATIGUE_UNIT))
	elif action == "enable_growth":
		var growth := _unit(GROWTH_UNIT)
		growth.unit_properties["ambush_reserve"] = false
		growth.unit_properties[GROWTH_KEY] = 0
	elif action == "advance_round":
		ok = _require_role("host", action)
		if ok:
			await _main._do_next_round()
	elif action == "hover_los":
		ok = await _hover_los()
		if not ok:
			error = "could not ray-pick the opposing unit"
	elif action == "embark":
		ok = _require_role("host", action)
		if ok:
			_main.radial_menu_controller._embark_unit({
				"game_unit": _unit(CARGO_UNIT), "embark_target": _unit(TRANSPORT_UNIT)})
	elif action == "disembark":
		ok = _require_role("host", action)
		if ok:
			_main.radial_menu_controller._disembark_unit(_unit(CARGO_UNIT))
	elif action == "designate_ai":
		# #673: the production designation is the AI checkbox on the army import (a real import
		# cannot run in the fixture) — the designation set + the production broadcast are what
		# the checkpoint proves.
		_main.solo_ai_slots = {3: true}
		_main._solo_broadcast_ai_slots()
	elif action == "coop_sabotage_setup":
		ok = _require_role("host", action)
		if ok:
			_main.solo_coop_table = true
			for pid in [1, 2, 3]:
				if not _main.opr_army_manager.armies.has(pid):
					var a := OPRApiClient.OPRArmy.new()
					a.name = "Army %d" % pid
					_main.opr_army_manager.armies[pid] = a
			CoopR2Facade.ensure_solo_controller(_main)
			CoopR2Facade.set_fast_batch(_main)
			CoopR2Facade.select_mission_via_dropdown(_main, "sabotage")
			CoopR2Facade.apply_mission(_main, 7)
			CoopR2Facade.set_roles(_main, 1, "attacker")
			var pts: Array = _main.terrain_overlay.get_objectives()
			if pts.size() >= 2:
				SoloController.mission_markers[0]["owned_by"] = 2
				SoloController.mission_markers[1]["owned_by"] = 1
				var batch: Array = []
				var u := _unit(SPELL_UNIT)
				if u != null:
					for mi in u.models:
						(mi as ModelInstance).node.global_position = pts[0]
						batch.append_array([int((mi as ModelInstance).node.get_meta("network_id")), pts[0].x, pts[0].y, pts[0].z])
				var ai := _unit(AI_STRIKER_UNIT)
				if ai != null:
					var to: Vector3 = pts[1] + Vector3(0.4, 0.0, 0.0)
					for mi in ai.models:
						(mi as ModelInstance).node.global_position = to
						batch.append_array([int((mi as ModelInstance).node.get_meta("network_id")), to.x, to.y, to.z])
				if not batch.is_empty():
					_main.network_manager.broadcast_move_batch(batch)
			var gr := _unit(GROWTH_UNIT)
			if gr != null:
				gr.unit_properties["ambush_reserve"] = false
				CoopR2Facade.set_unit_visible(_main, gr, true)
			CoopR2Facade.broadcast_coop_room_state(_main)
	elif action == "coop_end_round":
		ok = _require_role("host", action)
		if ok:
			CoopR2Facade.set_fast_batch(_main)
			await CoopR2Facade.end_round_on_host(_main)
	elif action == "remote_save_attack":
		# #673: the host (slot 1) resolves an attack whose saves belong to the guest's unit —
		# the exact production save-batch entry the melee/shooting resolver funnels into.
		# Fire-and-forget: the batch stays in-flight (the driver watches the state file) until
		# the owner's faces come back. Step 23: the guest may resolve too (the defender is then
		# a host unit, so the pending owner roll sits on the host).
		_run_remote_save_attack()
	elif action == "remote_interference":
		# #1882: the mirror of remote_save_attack for a CAST - the host asks the guest's caster for
		# interference through the owner-request seam ("spell" ask). Fire-and-forget.
		ok = _require_role("host", action)
		if ok:
			_run_remote_interference()
	elif action == "answer_interference":
		ok = _answer_interference()
	elif action == "auto_verb":
		# 3.5 (OD 9): the guest previews Advance & Shoot with the first click, keeps the landing and clicks.
		# Fire-and-forget: the volley at the host's unit waits for the host's own save roll (3.6).
		ok = _require_role("guest", action) and await _auto_verb_preview()
		if ok:
			_run_auto_verb_click()
	elif action == "confirm_save":
		ok = _confirm_save_prompt()
	elif action == "spend_shot_feat":
		# MP1: the production landing of the core's `feats_used` (CoreActivation._land_feats) for the bearer's shot feats.
		ok = _unit(str(payload.get("unit", ""))) != null
		if ok:
			var shooter: GameUnit = _unit(str(payload.get("unit", "")))
			CoreActivation._land_feats(_main, shooter, {"feats_used": CoreActivation.shot_feats_of(shooter)})
	elif action == "protect_roll":
		# MP1: the production landing of the core's `feats_used` for a Protection Feat bearer's once-per-game
		# ignore roll; the result lands in `protect_done`.
		ok = _unit(str(payload.get("unit", ""))) != null
		if ok:
			_run_protect_roll(_unit(str(payload.get("unit", ""))), int(payload.get("wounds", 3)))
	elif action == "vfx_burst":
		# Combat effects in co-op: the resolving peer emits one cue of every kind through the production
		# path (_vfx_emit); each peer must draw each exactly once (headless draws nothing, but counts).
		ok = _require_role("host", action)
		if ok:
			var sid: int = _main._vfx_emit({"k": "seal", "at": Vector3.ZERO, "r": 0.3, "kind": "buff"})
			_main._vfx_emit({"k": "seal_dim", "sid": sid})
			_main._vfx_emit({"k": "volley", "f": 1, "pairs": [[Vector3.ZERO, Vector3(0, 0, 0.3)]]})
			_main._vfx_emit({"k": "pip", "t": 1, "at": Vector3(0, 0.03, 0.3), "n": 1})
			_main._vfx_emit({"k": "seal_end", "sid": sid, "o": 0})
	elif action == "mark":   # a ruler and a stain of this table alone: no other table sends them back
		_main.pinned_rulers.add_ruler(1, _main.pinned_rulers.ruler_count() + 1, Vector3.ZERO, Vector3(0.3, 0.02, 0.0), 12.0, false)
		_main.battlefield_stains.add_stain(Vector3(0.1, 0.0, 0.1), 0.02, false, 3)
	elif action == "ask_clear":
		ReplacedTable.open_clear_question(_main)
	elif action == "confirm_clear":
		var question := _find_card("Clear Table")
		if _main.network_manager.follows_a_host():
			ok = question == null   # a guest is refused at the press, with no question to confirm
		else:
			ok = question != null
			if ok:
				question.resolve(true)
	elif action in CARDS:
		var card := _find_card(CARDS[action])
		ok = card != null
		if ok:
			card.resolve(bool(payload.get("yes", false)))
		ok = card != null
		if ok:
			card.resolve(bool(payload.get("yes", false)))
	elif action == "set_game_system":
		# PLAN_GAME_SYSTEM_SWITCH steps 5 / 6: the host sets its table's system through the switch; the guest only PUSHES the key
		# over the real door, as a hacked peer would (its own table stays as it is) - the host must ignore that push.
		var system := str(payload.get("system", ""))
		if _role == "host":
			ok = _main.set_table_system(system, "the harness")   # the real switch door: sets it and pushes it
		else:
			_main.network_manager.broadcast_table_settings({"game_system": system})
	elif action == "roll_off":
		# one-core-deploy/roll-off: a player presses for their own die (the guest asks the host; the host draws from the core).
		_main.press_roll_off()
	elif action == "new_board":
		ok = _main.new_board()
		error = "" if ok else str(_main.new_board_refusal())
	elif action == "lay_board":
		# GEN-12: the host lays a generated board (Tiefwerk) on a 4 x 4 ft table through the release door; `plant` gives the
		# record a wrong digest, so a joining guest's GEN-11 check must refuse it (the check can fail).
		_main.table.setup_table(Vector2(4, 4))
		var record := GeneratedBoard.resolve("tiefwerk", int(payload.get("seed", 0)))
		if bool(payload.get("plant", false)):
			record["digest"] = "0000000000000000"
			record["layout"] = ""   # GEN-15: a table that carries no layout - the guest's only answer is the refusal
		# GEN-15, the layout fallback: `fallback` = the guest's generator makes another board of this seed (planted as a
		# wrong digest); the record still carries the drawn layout, so the guest lays it. `fallback_plant` carries the
		# layout of the NEXT seed instead: the guest lays a board that is not the host's, and the runner must see it.
		if str(payload.get("fallback", "")) != "":
			record["digest"] = "0000000000000000"
		if str(payload.get("fallback", "")) == "plant":
			var other: Dictionary = (ClassDB.instantiate("NmlCore") as Object).call("boardgen_layout_themed", int(record["seed"]) + 1, "deepworks")
			record["layout"] = JSON.stringify(other)
		ok = _require_role("host", action) and _main.apply_generated_board(record)
	elif action == "menu_activate":   # the radial menu's Activate, then End, as the player presses them (not awaited: the card waits)
		_menu_activate(_unit(str(payload.get("unit", ""))))
		ok = true
	elif action == "press_start":
		SoloHarness.instant(_main, false)   # the gate and its card run as at a player's table
		RedeployFacade.press_start(_main)
		ok = true
	elif action == "answer_redeploy":
		var rd_card := _find_card("Re-Deployment")
		ok = rd_card != null
		if ok:
			rd_card.resolve(bool(payload.get("yes", false)))
	elif action == "drag_unit":
		var du := _unit(str(payload.get("unit", "")))
		ok = du != null
		if ok:
			var to := Vector3(float(payload.get("x", 0.0)), 0.0, float(payload.get("z", 0.0)))
			for m in du.models:
				(m as ModelInstance).node.global_position = to
				_main.network_manager.broadcast_move(int((m as ModelInstance).node.get_meta("network_id")), to)
	elif action == "answer_ambush_card":
		var ambush_card := _find_card("Ambush Re-Deployment")
		ok = ambush_card != null
		if ok:
			ambush_card.resolve(true)
	elif action == "place_ambush_return":
		ok = _require_role("guest", action) and ReserveFacade.prompt_open(_main)
		if ok:
			var au := _unit("mp2_ar_guest")
			for m in au.models:
				(m as ModelInstance).node.global_position = MR_SPOT
				_main.network_manager.broadcast_move(int((m as ModelInstance).node.get_meta("network_id")), MR_SPOT)
			ReserveFacade.unit_placed(_main)
	elif action == "place_mission_reserve":
		ok = _require_role("guest", action) and ReserveFacade.prompt_open(_main)
		if ok:
			for unit_id in MR_RESERVES:   # the reserve the host's die let in (the stamp came over the wire)
				var mu := _unit(unit_id)
				if int(mu.unit_properties.get("mission_arrival_round", 0)) == opr_round():
					for m in mu.models:   # the drag's own frame: the drop position goes to the host
						(m as ModelInstance).node.global_position = MR_SPOT
						_main.network_manager.broadcast_move(int((m as ModelInstance).node.get_meta("network_id")), MR_SPOT)
			ReserveFacade.unit_placed(_main)
	elif action == "vanguard_drag":
		ok = _require_role("guest", action)
		if ok:   # the drag's own frame: the drop position goes to the host, the drop signal to the table
			var node := (_unit(VG_GUEST).models[0] as ModelInstance).node
			node.global_position = Vector3(node.global_position.x, node.global_position.y, float(payload["z_in"]) * 0.0254)
			_main.network_manager.broadcast_move(int(node.get_meta("network_id")), node.global_position)
			_main.object_manager.selection_dropped.emit([{"node": node}])
	elif action == "press_start":
		ReserveFacade.press_start(_main)
	elif action == "set_automatic":
		_main._hotseat_turn = null
		RulesRoomFacade.send_wish(_main, true)
	elif action == "activate":
		await _activate(str(payload.get("unit", "")), int(payload.get("slot", 0)))
	elif action == "setup_second_wind":
		ok = _setup_second_wind()
	elif action == "second_wind_activate":
		# The round's last activation WITHOUT awaiting it: the host then waits on the Second Wind card.
		var last := _unit(str(payload.get("unit", "")))
		ok = last != null
		if ok:
			last.activate(opr_round())
			_main.call("hotseat_record_activation", int(payload.get("slot", 0)))
			_main.network_manager.broadcast_unit_activation(last)
	elif action == "second_wind_press":
		ok = _press_second_wind(str(payload.get("button", "")))
	elif action == "one_core_activate_move_end":
		ok = await _one_core_activate_move_end(_unit(str(payload.get("unit", ""))))
	elif action == "setup_wound_alloc":
		ok = _setup_wound_alloc()
	elif action == "setup_trap_alloc":
		ok = _setup_trap_alloc(str(payload.get("unit", "mp2_trap_g")), int(payload.get("net_id", 9420)),
			Vector3(float(payload.get("x", 0.25)), 0.0, 0.35), float(payload.get("timeout_s", 0.0)))
	elif action == "one_core_trap":
		ok = _require_role("host", action)
		if ok:
			var tu := _unit(str(payload.get("unit", "mp2_trap_g")))
			ok = tu != null
			if ok:
				_main.call("_solo_secret_trap_hits", tu)
	elif action == "clear_wound_prompt":
		ok = true
		_main.set("_solo_model_pick", {})
		SoloHarness.instant(_main)
		if _saved_choice_timeout > 0.0:
			_main.set("_owner_roll_timeout_s", _saved_choice_timeout)
			_saved_choice_timeout = 0.0
	elif action == "one_core_shoot":
		ok = _require_role("host", action) and await _one_core_shoot(_unit(str(payload.get("unit", ""))), _unit(str(payload.get("target", ""))))
	elif action == "setup_push_replace":
		ok = _setup_push_replace(int(payload.get("attacker", 1)))
	elif action == "one_core_push":
		ok = true   # the attacker's activation, its push prompt and the drag of the spot: fire-and-forget, it waits for the defender
		_one_core_push()
	elif action == "answer_push_replace":
		ok = true   # the defender's player: "I place", one drag, Enter (`plant_shift_in`: the answer leaves shifted - a red run)
		_feed_push_replace(float(payload.get("plant_shift_in", 0.0)))
	elif action == "answer_wound_prompt":
		ok = _require_role("guest", action)   # the guest's real click answers the choice: fire-and-forget, the volley waits for it
		if ok:
			_feed_wound_clicks(payload.get("clicks", []), str(payload.get("unit", WA_DEFENDER)))
	elif action == "setup_dangerous_alloc":
		ok = _setup_dangerous_alloc()
	elif action == "one_core_dangerous":
		ok = _require_role("host", action)
		if ok:
			_run_one_core_dangerous(str(payload.get("unit", DANG_UNIT)), int(payload.get("dice", 4)))
	elif action == "arm_dangerous_prompt":
		ok = _require_role("guest", action)
		if ok:
			_arm_dangerous_prompt(str(payload.get("unit", DANG_UNIT)), payload.get("clicks", []),
				int(payload.get("dice", 4)), int(payload.get("seed", 0)), bool(payload.get("hold_open", false)))
	elif action == "plant_desync":
		# Step 54: the host's copy of the guest unit loses a model's wound and gains a wrong Activated flag, nothing on the
		# wire (round 2: nobody has activated yet).
		ok = _require_role("host", action)
		if ok:
			_unit("mp2_oc_g1").models[1].wounds_current = 0
			_unit("mp2_oc_g1").is_activated = true
	elif action == "resend_check":
		ok = _require_role("guest", action)   # step 54: the guest announces its activation again
		if ok:
			CoreActivation.announce(_main, _unit("mp2_oc_g1"))
	elif action == "move_untold":   # on this table alone, nothing goes out
		(_unit(str(payload["unit"])).models[0] as ModelInstance).node.global_position.z += float(payload["dz_in"]) * IN2M
	elif action == "computer_seat":   # with one, everybody is on the side against it and may act at any time
		_main.solo_ai_slots = {int(payload["slot"]): true} if int(payload["slot"]) > 0 else {}
	elif action == "press_activate":   # not waited for: the state shows what became of it
		_main.radial_menu_controller.card_start_activation(_unit(str(payload["unit"])))
	elif action == "press_end":
		_main.radial_menu_controller.card_end_activation(_unit(str(payload["unit"])))
	elif action == "end_again":   # the check that follows the End of an activation this table ran
		CoreActivation._note_resolved(_main, _unit(str(payload["unit"])))
		CoreActivation.announce(_main, _unit(str(payload["unit"])))
	elif action == "leave_to_menu":
		ok = await _leave_to_menu()
	elif action == "coop_press_cancel":
		var cu := _unit(str(payload.get("unit", "")))
		ok = cu != null
		if ok:
			_main.radial_menu_controller.card_cancel_activation(cu)
	elif action == "coop_move":
		ok = await _coop_move(str(payload.get("unit", "")), float(payload.get("dx_in", 0.0)), float(payload.get("dz_in", 0.0)))
	elif action == "coop_attack":
		ok = await _coop_attack(str(payload.get("attacker", "")), str(payload.get("target", "")))
	elif action == "coop_ask_choice":
		ok = await _coop_ask_choice(str(payload.get("unit", "")))
	elif action == "coop_score":
		_coop_handle = CoopRegimentsFacade.core_round_end(_main)
		ok = _coop_handle > 0
	elif action == "coop_verdict":
		CoopRegimentsFacade.show_game_summary(_main)
		_coop_verdict = _coop_summary_text()
		ok = not _coop_verdict.is_empty()
	elif action == "coop_plant_swap":
		var hs := int(_unit(CR_HOST).unit_properties.get("player_id", 0))
		_unit(CR_HOST).unit_properties["player_id"] = int(_unit(CR_GUEST).unit_properties.get("player_id", 0))
		_unit(CR_GUEST).unit_properties["player_id"] = hs
	elif action == "coop_restore_owners":
		for uid in _coop_expected:
			var ou := _unit(str(uid))
			if ou != null:
				ou.unit_properties["player_id"] = int(_coop_expected[uid])
	elif action == "coop_plant_slot3":
		_main.solo_coop_table = false
	elif action == "coop_restore_table":
		_main.solo_coop_table = true
	elif action == "setup_regiment":
		ok = _setup_regiment()
	elif action == "regiment_core_landing":
		ok = _require_role("host", action) and _regiment_core_landing(str(payload.get("unit", REG_UNIT)),
			float(payload.get("dx_in", 4.0)))
	elif action == "regiment_wound":
		ok = _require_role("host", action) and _main.opr_army_manager.regiments.has(REG_UNIT)
		if ok:   # the pooled-wound seam: re-ranks the host's block and sends sync_regiment_wounds
			SoloHarness.pooled_wounds(_main, _unit(REG_UNIT), 1)
	elif action == "regiment_rewind":
		ok = _require_role("guest", action) and _regiment_rewind()
	elif action == "regiment_corrupt":
		ok = _require_role("guest", action) and _regiment_corrupt(str(payload["case"]))
	elif action == "regiment_mismatch":
		ok = _require_role("host", action) and _regiment_mismatch()
	elif action == "snapshot":
		pass
	elif action == "close_window":
		_args["leave"] = "true"   # a deliberate leave: the disconnect that follows is not a failure
		# What closing the window does (headless has none to click): the close request reaches every node,
		# then the engine quits (auto-accept quit).
		get_tree().root.propagate_notification(NOTIFICATION_WM_CLOSE_REQUEST)
		_write_ack(seq, true, "")
		get_tree().quit()
		return
	elif action == "quit":
		_write_ack(seq, true, "")
		_write_state()
		_log("quit")
		get_tree().quit(0 if not _failed else 1)
		return
	else:
		ok = false
		error = "unknown action: %s" % action
	if not ok and error.is_empty():
		error = "%s command rejected" % action
	_write_ack(seq, ok, error)
	_write_state()
	_command_busy = false


func _menu_activate(unit: GameUnit) -> void:
	SoloHarness.instant(_main, false)   # the owner's prompt is asked off the headless batch
	_main.radial_menu_controller.card_toggle_activation(unit)
	for i in 10:
		await get_tree().process_frame
	if not unit.is_activated:
		_main.radial_menu_controller.card_toggle_activation(unit)


func _find_card(card_title: String) -> PromptCard:
	if not is_instance_valid(_main):
		return null
	for c in _main.get_children():
		if c is PromptCard and (c as PromptCard).title == card_title:
			return c as PromptCard
	return null


func _setup_fixture() -> bool:
	if _fixture_ready:
		return true
	_main.solo_ai_slots = {}
	# The save scenario is the harness's first TRAY roll — seed the tray's own RNG here (the
	# arena reseeds it only post-deploy, which never happens in the harness), or run 2's dice
	# differ from run 1's and the determinism compare goes red.
	_main.seed_tray_rng(int(_args.get("seed", "240904")))
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	var specs := [
		[SPELL_UNIT, 1, "Spell Guard", Vector3(-0.35, 0.0, -0.25)],
		[FATIGUE_UNIT, 1, "Fatigue Guard", Vector3(-0.15, 0.0, -0.25)],
		[GROWTH_UNIT, 1, "Growth Guard", Vector3(0.05, 0.0, -0.25)],
		[HOST_LOS_UNIT, 1, "Host Scout", Vector3(-0.12, 0.0, 0.20)],
		[GUEST_LOS_UNIT, 2, "Guest Scout", Vector3(0.18, 0.0, 0.20)],
		[CARGO_UNIT, 1, "Cargo", Vector3(-0.25, 0.0, 0.0)],
		[TRANSPORT_UNIT, 1, "Carrier", Vector3(-0.18, 0.0, 0.0)],
		[AI_STRIKER_UNIT, 3, "AI Striker", Vector3(0.30, 0.0, -0.25)],
		[SAVE_DEFENDER_UNIT, 2, "Guest Guard", Vector3(0.42, 0.0, -0.25)],
		[GUEST_CASTER_UNIT, 2, "Guest Witch", Vector3(0.02, 0.0, -0.05)],
	]
	var net_id := 9100
	if _args.has("regiment-wounds"):
		if not _setup_regiment():
			return false
		for model in _unit(REG_UNIT).models:
			(model as ModelInstance).node.add_to_group("opr_unit")   # Included in the host's full state.
	elif _args.has("feat-marks"):
		net_id = 9300
		for spec in FEAT_SPECS:
			var bearer := _spawn_unit(str(spec[0]), int(spec[1]), str(spec[2]), spec[3], net_id, 2)
			if bearer == null:
				return false
			net_id += 2
			bearer.unit_properties["game_system"] = str(spec[4])
			bearer.unit_properties["faction_folder"] = str(spec[5])
			bearer.unit_properties["special_rules"] = [str(spec[6])]
			for m in bearer.models:   # production OPR models are in this group; the rejoin rebuild keys on it
				(m as ModelInstance).node.add_to_group("opr_unit")
			_main.opr_army_manager.game_units[bearer.unit_id] = bearer
	elif _args.has("one-core"):
		for spec in OC_SPECS:
			var plain := _spawn_unit(str(spec[0]), int(spec[1]), str(spec[2]), spec[3], net_id, 2)
			if plain == null:
				return false
			net_id += 2
			var rifle := OPRApiClient.OPRWeapon.new()
			rifle.name = "Core Rifle"
			rifle.range_value = 24
			rifle.attacks = 1
			plain.source_type = "opr"
			plain.source_data = OPRApiClient.OPRUnit.new()
			(plain.source_data as OPRApiClient.OPRUnit).weapons.assign([rifle])
			plain.unit_properties.merge({"game_system": "gf", "faction_folder": "robot_legions"}, true)
			if int(spec[1]) == 2:   # the guest's unit rolls its Bounding inches at its start
				plain.unit_properties.merge({"faction_folder": "wolf_brothers", "special_rules": ["Wolfborn"]}, true)
			_main.opr_army_manager.game_units[plain.unit_id] = plain
	elif _args.has("redeploy-setup"):
		_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
		for spec in [["mp2_rd_hc", 1, "Host Carrier", Vector3(-0.35, 0.0, -0.25)], ["mp2_rd_hf", 1, "Host Friend", Vector3(-0.35, 0.0, 0.0)],
				["mp2_rd_gc", 2, "Guest Carrier", Vector3(0.35, 0.0, -0.25)], ["mp2_rd_gf", 2, "Guest Friend", Vector3(0.35, 0.0, 0.0)],
				["mp2_rd_ga", 2, "Guest Lurker", Vector3(1.30, 0.0, 0.1)]]:   # an Ambush unit still on the tray
			var ru := _spawn_unit(str(spec[0]), int(spec[1]), str(spec[2]), spec[3], net_id)
			if ru == null:
				return false
			net_id += 1
			if str(spec[0]).ends_with("c") and not (str(spec[0]) == "mp2_rd_hc" and _args.has("redeploy-guest-only")):
				ru.unit_properties["special_rules"] = ["Re-Deployment"]
			if str(spec[0]) == "mp2_rd_ga":
				ru.unit_properties["special_rules"] = ["Ambush"]
			ru.unit_properties.merge({"game_system": "gff", "faction_folder": "battle_brothers"}, true)
			for m in ru.models:   # the rejoin rebuild keys on the production group
				(m as ModelInstance).node.add_to_group("opr_unit")
			_main.opr_army_manager.game_units[ru.unit_id] = ru
	elif _args.has("ambush-redeploy"):
		for spec in [["mp2_ar_host", 1, "Host Unit", Vector3(-0.35, 0.0, -0.25)], ["mp2_ar_guest", 2, "Jesters", Vector3(0.30, 0.0, 0.30)]]:
			var au := _spawn_unit(str(spec[0]), int(spec[1]), str(spec[2]), spec[3], net_id)
			if au == null:
				return false
			net_id += 1
			if str(spec[0]) == "mp2_ar_guest":
				au.unit_properties["special_rules"] = ["Ambush Re-Deployment"]
			_main.opr_army_manager.game_units[au.unit_id] = au
	elif _args.has("mission-reserves"):
		for spec in [[MR_HOST, 1, "Rescue Host", Vector3(-0.35, 0.0, -0.25)], [MR_GUEST, 2, "Rescue Guest", Vector3(0.30, 0.0, 0.30)],
				[MR_RESERVES[0], 2, "Reserve A", Vector3(1.30, 0.0, -0.10)], [MR_RESERVES[1], 2, "Reserve B", Vector3(1.30, 0.0, 0.10)]]:
			var mu := _spawn_unit(str(spec[0]), int(spec[1]), str(spec[2]), spec[3], net_id)
			if mu == null:
				return false
			net_id += 1
			_main.opr_army_manager.game_units[mu.unit_id] = mu
			if MR_RESERVES.has(str(spec[0])):   # set aside after the phases (both tables hold the flags, as a join's state does)
				mu.unit_properties.merge({"ambush_reserve": true, "mission_reserve": true}, true)
		SoloController.mission_roles = {"attacker": 1, "defender": 2}
		ReserveFacade.set_mission(_main, "the_rescue")
		if _role == "host":
			_seed_tray_faces([5, 2])   # the host's round-2 reserve dice: Reserve A arrives (4+), Reserve B misses
	elif _args.has("vanguard"):
		SoloHarness.instant(_main, false)   # a watched table: the Start button checks the deployment
		_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
		for spec in [[VG_HOST, 1, "Host Line", Vector3(0.0, 0.0, -0.50)], [VG_GUEST, 2, "Guest Raiders", Vector3(0.0, 0.0, 0.50)]]:
			var vu := _spawn_unit(str(spec[0]), int(spec[1]), str(spec[2]), spec[3], net_id)
			if vu == null:
				return false
			net_id += 1
			_main.opr_army_manager.game_units[vu.unit_id] = vu
			vu.unit_properties.merge({"game_system": "gf", "faction_folder": "battle_brothers"}, true)
		_unit(VG_GUEST).unit_properties["special_rules"] = ["Vanguard"]
	elif _args.has("coop-regiments"):
		_main.set_table_system("aofr", "co-op regiments")
		_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
		_main.opr_army_manager.current_round = 1
		_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
		_main.solo_coop_table = true
		_main.solo_ai_slots = {3: true}
		CoopRegimentsFacade.set_game_finished(_main, false)
		var cnid := CR_NET0
		var ctray := CR_TRAY_NET
		for cspec in [
			[CR_HOST, 1, "Host Block", Vector3(-0.38, 0.0, 0.06)],
			[CR_GUEST, 2, "Guest Block", Vector3(0.38, 0.0, 0.06)],
			[CR_AI, 3, "Computer Block", Vector3(0.0, 0.0, 0.0)],
		]:
			var cunit := _spawn_unit(str(cspec[0]), int(cspec[1]), str(cspec[2]), cspec[3], cnid, 5)
			if cunit == null:
				return false
			cnid += 5
			cunit.unit_properties.merge({"game_system": "aofr", "faction_folder": "vampiric_undead",
				"quality": 5, "defense": 5, "regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
			var crifle := OPRApiClient.OPRWeapon.new()
			crifle.name = "Core Rifle"
			crifle.range_value = 24
			crifle.attacks = 1
			var copr := OPRApiClient.OPRUnit.new()
			copr.weapons = [crifle]
			cunit.source_type = "opr"
			cunit.source_data = copr
			_main.opr_army_manager.game_units[str(cspec[0])] = cunit
			for m in cunit.models:
				(m as ModelInstance).node.add_to_group("opr_unit")
			var creg: Regiment = _main.opr_army_manager.form_regiment(cunit)
			if creg == null:
				_failure = "coop-regiments: no regiment for %s" % str(cspec[0])
				return false
			creg.tray.set_meta("network_id", ctray)
			ctray += 1
			creg.tray.global_position = cspec[3]
			creg.tray.rotation.y = 0.0
			_coop_expected[str(cspec[0])] = int(cspec[1])
		_main.terrain_overlay.update_objectives(
			[Vector3(-0.38, 0.0, 0.06), Vector3(0.38, 0.0, 0.06), Vector3(0.0, 0.0, 0.0)], [0, 0, 0])
		CoopR2Facade.ensure_solo_controller(_main)
		CoopR2Facade.set_fast_batch(_main)
		SoloHarness.lesson_paused(_main)
		CoopRegimentsFacade.clear_pending_replies(_main)
	elif not _args.has("rules-online"):
		for spec in specs:
			var unit := _spawn_unit(str(spec[0]), int(spec[1]), str(spec[2]), spec[3], net_id)
			net_id += 1
			if unit == null:
				return false
			_main.opr_army_manager.game_units[unit.unit_id] = unit
			# The two units of the remote save attack must survive a guest's rebuild (the link cut attacks again after
			# it); the rebuild keys on the production group.
			if str(spec[0]) in [SPELL_UNIT, SAVE_DEFENDER_UNIT]:
				for m in unit.models:
					(m as ModelInstance).node.add_to_group("opr_unit")
		var growth := _unit(GROWTH_UNIT)
		growth.unit_properties["game_system"] = "gf"
		growth.unit_properties["faction_folder"] = "alien_hives"
		growth.unit_properties["special_rules"] = ["Piercing Growth"]
		growth.unit_properties["ambush_reserve"] = true
		_unit(TRANSPORT_UNIT).unit_properties["special_rules"] = ["Transport(2)"]
		var witch := _unit(GUEST_CASTER_UNIT)
		if witch != null:
			witch.unit_properties["special_rules"] = ["Caster(2)"]
			witch.initialize_caster_points()
	# 3.6: three P1 units and one P2 unit so the rules-online gate can drive a full exchange, an
	# out-of-turn refusal, a TAIL (P1 keeps activating once P2 is spent) and one round end.
	if _args.has("rules-online"):
		for spec in [
			[P1A_UNIT, 1, "P1 Alpha", Vector3(-0.30, 0.0, 0.15)],
			[P1B_UNIT, 1, "P1 Bravo", Vector3(-0.20, 0.0, 0.15)],
			[P1C_UNIT, 1, "P1 Charlie", Vector3(-0.10, 0.0, 0.15)],
			[P2A_UNIT, 2, "P2 Alpha", Vector3(0.3064, 0.0, 0.15), 3],   # 3.5: 16" from P1 Charlie
		]:
			var online := _spawn_unit(str(spec[0]), int(spec[1]), str(spec[2]), spec[3], net_id,
				int(spec[4]) if spec.size() > 4 else 1)
			if online == null:
				return false
			net_id += online.models.size()
			_main.opr_army_manager.game_units[online.unit_id] = online
		var rifle := OPRApiClient.OPRWeapon.new()   # 3.5: 12" range, so the Advance must close in to shoot
		rifle.name = AUTO_WEAPON
		rifle.range_value = 12
		rifle.attacks = 3
		var opr := OPRApiClient.OPRUnit.new()
		opr.weapons = [rifle]
		var gun := _unit(P2A_UNIT)
		gun.source_type = "opr"
		gun.source_data = opr
		gun.unit_properties["quality"] = 2
	for unit in _main.opr_army_manager.get_all_game_units():
		_main.radial_menu_controller.initialize_status_markers_for_unit(unit)
	# 3.5: whose tray rolled what (main's own handler runs first and marks the roll local or remote).
	_main.dice_roller_control.roll_finnished.connect(func(_total: int) -> void: _tray_rolls.append(
		"%s: %s" % ["local" if _main._last_roll_local else "remote", _main.roll_purpose_label.text]))
	await get_tree().physics_frame
	await get_tree().process_frame
	# Connection/bootstrap lines race independently of the scripted scenario. Start the captured
	# tail at the deterministic fixture boundary; all later entries come from scenario actions.
	if _main.battle_log != null:
		_main.battle_log.clear()
	_fixture_ready = true
	_log("fixture ready (%d units)" % _main.opr_army_manager.game_units.size())
	return true


func _spawn_unit(unit_id: String, player_id: int, display_name: String, pos: Vector3,
		network_id: int, count := 1) -> GameUnit:
	var unit := GameUnit.new()
	unit.unit_id = unit_id
	unit.unit_properties = {
		"player_id": player_id, "name": display_name, "quality": 4, "defense": 4,
		"network_id": unit_id, "size": count, "special_rules": [],
	}
	for i in count:   # 3.5: more models stand in a coherent file along z
		var node: Node3D = _main.object_manager.spawn_miniature(pos + Vector3(0.0, 0.0, 0.045 * i), false, network_id + i)
		if node == null:
			return null
		var model := ModelInstance.new()
		model.unit = unit
		model.node = node
		model.model_index = i
		model.is_alive = true
		model.wounds_current = 1
		model.wounds_max = 1
		unit.models.append(model)
		node.set_meta("game_unit", unit)
		node.set_meta("model_instance", model)
		node.set_meta("model_index", i)   # as equipment_distributor does; the full-state save reads it
	return unit


func _coop_plain() -> Dictionary:
	var st := BattleSim.capture(_main.opr_army_manager,
		func() -> Array: return _main.terrain_overlay.get_objectives(),
		func(i: int) -> int: return _main.terrain_overlay.get_objective_owner(i),
		_main.opr_army_manager.current_round, CoopRegimentsFacade.total_rounds(_main), Callable(), Callable(), Callable(), 0, null,
		_main.is_coop_table(), _main.solo_ai_slots.keys())
	return BattleSim.state_to_plain(st)


func _coop_audit() -> Array:
	var errors: Array = []
	var plain := _coop_plain()
	var units: Dictionary = plain.get("units", {})
	for u in _main.opr_army_manager.game_units.values():
		var gu := u as GameUnit
		if gu == null or gu.is_attached():
			continue
		var seat := int(gu.unit_properties.get("player_id", 0))
		var want_seat := int(_coop_expected.get(gu.unit_id, seat))
		var side := int(_main.side_for_slot(seat))
		if seat != want_seat:
			errors.append("table: %s seat %d, expected %d" % [gu.get_name(), seat, want_seat])
		if not [1, 2].has(side):
			errors.append("table: %s seat %d is side %d outside [1, 2]" % [gu.get_name(), seat, side])
		var row: Dictionary = units.get(gu.unit_id, {})
		if row.is_empty():
			errors.append("core: %s has no row" % gu.get_name())
			continue
		var row_side := int(row.get("player", -1))
		var row_owner := int(row.get("owner", row_side))
		if not [1, 2].has(row_side):
			errors.append("core: %s side %d outside [1, 2]" % [gu.get_name(), row_side])
		if row_side != int(_main.side_for_slot(want_seat)):
			errors.append("core: %s side %d != expected side %d" % [gu.get_name(), row_side, int(_main.side_for_slot(want_seat))])
		if row_owner != want_seat:
			errors.append("core: %s owner %d, expected seat %d" % [gu.get_name(), row_owner, want_seat])
	for s in CoopRulesFacade.human_sides(_main):
		if not [1, 2].has(int(s)) or int(s) == 2:
			errors.append("human side %d outside the people side" % int(s))
	var owners: Array = _main.terrain_overlay.get_objective_owners()
	for i in owners.size():
		var o := int(owners[i])
		if o != 0 and not [1, 2].has(o):
			errors.append("objective %d owner %d outside [1, 2]" % [i, o])
	return errors


func _coop_move(unit_id: String, dx_in: float, dz_in: float) -> bool:
	var gu := _unit(unit_id)
	if gu == null:
		return false
	var reg: Regiment = _main.opr_army_manager.regiments.get(unit_id)
	if reg == null or not is_instance_valid(reg.tray):
		return false
	var tray: RegimentTray = reg.tray
	var camera := Camera3D.new()
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_main.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 0.85
	camera.global_position = tray.global_position + Vector3.UP * 1.5
	camera.rotation.x = -PI / 2
	camera.make_current()
	await get_tree().process_frame
	await get_tree().process_frame
	var manager: ObjectManager = _main.object_manager
	manager._deselect_all()
	manager._add_to_selection(tray)
	var at := tray.global_position * Vector3(1.0, 0.0, 1.0)
	var from := camera.unproject_position(at)
	var to := camera.unproject_position(at + Vector3(dx_in, 0.0, dz_in) * IN2M)
	manager._start_dragging(from)
	if not manager._is_dragging:
		_failure = "coop_move: drag did not lift %s" % unit_id
		camera.queue_free()
		return false
	for i in 4:
		manager._update_drag(from.lerp(to, float(i + 1) / 4.0))
		await get_tree().process_frame
	manager._stop_dragging()
	camera.queue_free()
	await get_tree().create_timer(0.3).timeout
	return true


func _coop_attack(attacker_id: String, target_id: String) -> bool:
	var attacker := _unit(attacker_id)
	var target := _unit(target_id)
	if attacker == null or target == null:
		return false
	await CoopRegimentsFacade.run_human_attack(_main, attacker, target)
	return true


func _coop_ask_choice(unit_id: String) -> bool:
	var gu := _unit(unit_id)
	if gu == null:
		return false
	_coop_choice = await CoopRegimentsFacade.owner_choice(_main, gu, "post_melee:%s" % gu.unit_id,
		["3", "consolidate", "block"], "choice", 0, {})
	return true


func _coop_summary_text() -> String:
	for c in _main.get_children():
		if c is CanvasLayer and c.name == "GameOverLayer":
			var label := c.find_child("Summary", true, false) as Label
			return label.text if label != null else "<no Summary label>"
	return "<no summary dialog>"


## M4b: the regiment, spawned and formed alike on both peers (as the fixture spawns its units on both).
func _setup_regiment() -> bool:
	if _main.opr_army_manager.regiments.has(REG_UNIT):
		return true
	var unit := _spawn_unit(REG_UNIT, 1, "Host Block", Vector3(-0.60, 0.0, 0.05), REG_NET0, 10)
	if unit == null:
		return false
	unit.unit_properties.merge({"game_system": "aofr", "faction_folder": "vampiric_undead", "quality": 5, "defense": 5,
		"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
	_main.opr_army_manager.game_units[REG_UNIT] = unit
	var reg: Regiment = _main.opr_army_manager.form_regiment(unit)
	if reg == null or reg.frontage != 5:
		_failure = "setup_regiment: no regiment at frontage 5 (%s)" % (str(reg.frontage) if reg != null else "none")
		return false
	reg.tray.set_meta("network_id", REG_TRAY_NET)   # both peers mint their own; the fixture pins one id
	if _args.has("regiment"):
		_unit(HOST_LOS_UNIT).unit_properties.merge({"game_system": "aofr", "faction_folder": "vampiric_undead",
			"special_rules": ["Hero"]}, true)
	_reg_old_pose = _regiment_pose_snapshot(reg)
	return true


## M4b mismatch: snapshot the formed block's tray pose and member-local positions on this peer.
func _regiment_pose_snapshot(reg: Regiment) -> Dictionary:
	var members: Array = []
	for c in reg.tray.get_children():
		if c is Node3D and c.has_meta(RegimentTray.MEMBER_META) and c.has_meta("network_id"):
			members.append([int(c.get_meta("network_id")), (c as Node3D).position])
	return {"pos": reg.tray.global_position, "yaw": reg.tray.rotation.y, "members": members}


## M4b mismatch (test-only): put the guest's copy of the block back where it stood before the host's landing, so the
## guest reports a mismatch and the host's on_mismatch resend has to restore it.
func _regiment_rewind() -> bool:
	var reg: Regiment = _main.opr_army_manager.regiments.get(REG_UNIT)
	if reg == null or _reg_old_pose.is_empty():
		_failure = "regiment_rewind: no regiment or saved pose"
		return false
	reg.tray.global_position = _reg_old_pose["pos"]
	reg.tray.rotation.y = float(_reg_old_pose["yaw"])
	for entry in _reg_old_pose["members"]:
		for c in reg.tray.get_children():
			if c is Node3D and c.has_meta(RegimentTray.MEMBER_META) and int(c.get_meta("network_id")) == int(entry[0]):
				(c as Node3D).position = entry[1]
				break
	return true


## Change just one fact on the guest. Keep the world positions fixed so a
## movement discrepancy cannot accidentally make the facing check pass.
func _regiment_corrupt(which: String) -> bool:
	var reg: Regiment = _main.opr_army_manager.regiments[REG_UNIT]
	var gu: GameUnit = reg.game_unit
	match which:
		"yaw", "wrapped":
			var positions := gu.models.map(func(m: ModelInstance) -> Vector3: return m.node.global_position)
			reg.tray.rotation.y += TAU if which == "wrapped" else deg_to_rad(1.0)
			for i in gu.models.size():
				gu.models[i].node.global_position = positions[i]
		"frontage":
			reg.frontage += 1
			gu.unit_properties["frontage"] = reg.frontage
		"alive":
			gu.models.back().is_alive = false
		"heroes":
			var hero := _unit(HOST_LOS_UNIT)
			gu.unit_properties["attached_heroes"] = [hero]
			hero.unit_properties["attached_to"] = gu
			reg.tray.reform_from_unit(gu)   # on the guest's tray, so that a repair has to take them off it
		_:
			return false
	return true


## M4b mismatch (test-only hook): let the production activation announce accept the regiment the core just moved, so the
## guest's check reports the forced stale block and the host's production on_mismatch resend runs.
func _regiment_mismatch() -> bool:
	var gu := _unit(REG_UNIT)
	if gu == null or not _main.opr_army_manager.regiments.has(REG_UNIT):
		_failure = "regiment_mismatch: no regiment"
		return false
	CoreActivation._note_resolved(_main, gu)
	CoreActivation.announce(_main, gu)
	return true


## M4b: the host moves the block `dx_in` inches along its facing through the production move door (`ask_move` +
## `land_move`, as an AI Advance lands), in an agreed Automatic room (the controller exists for geometry there).
func _regiment_core_landing(unit_id: String, dx_in: float) -> bool:
	var reg: Regiment = _main.opr_army_manager.regiments.get(unit_id)
	if reg == null:
		_failure = "regiment_core_landing: no regiment %s" % unit_id
		return false
	var sc: SoloController = SoloHarness.controller(_main)
	if sc == null:
		_failure = "regiment_core_landing: no solo controller (is the room Automatic?)"
		return false
	var gu: GameUnit = reg.game_unit
	var goal: Vector3 = sc.unit_centre(gu) + reg.tray.facing_dir() * dx_in * IN2M
	var h := CoreActivation.move_board(sc)
	var r := CoreActivation.ask_move(sc, h, gu, CoreActivation.CAP_ADVANCE, goal, null, 6.0)
	sc._core_node_ready().release(h)
	if not (bool(r.get("ok", false)) and bool(r.get("moved", false))):
		_failure = "regiment_core_landing: the core refused or held the Advance: %s" % r
		return false
	CoreActivation.land_move(sc, gu, r, 6.0, goal)
	return true


func _hover_los() -> bool:
	var attacker_id := HOST_LOS_UNIT if _role == "host" else GUEST_LOS_UNIT
	var target_id := GUEST_LOS_UNIT if _role == "host" else HOST_LOS_UNIT
	var attacker := _unit(attacker_id)
	var target := _unit(target_id)
	var camera: Camera3D = _main.get_viewport().get_camera_3d()
	if attacker == null or target == null or camera == null:
		return false
	await get_tree().physics_frame
	var target_node: Node3D = target.models[0].node
	var point := camera.unproject_position(target_node.global_position + Vector3(0.0, 0.016, 0.0))
	if _main._solo_pick_unit_at(point) != target:
		return false
	# No fabricated SoloController here (#675 item 1): a plain human-vs-human room has
	# solo_controller == null, and the production hover path now draws the LOS line from pure
	# geometry anyway. Lending one would fake the exact state this checkpoint must judge.
	_main._solo_target_mode = {"unit": attacker, "melee": false}
	_main._solo_update_los_line(point)
	_los_result = {
		"visible": _main._solo_los_line != null and _main._solo_los_line.visible,
		"label_visible": _main._solo_los_label != null and _main._solo_los_label.visible,
		"text": _main._solo_los_label.text if _main._solo_los_label != null else "",
	}
	return bool(_los_result.visible) and bool(_los_result.label_visible)


## Bugs 9+10: leave through the production End Battle path, then record what the next scene inherits:
## the relay peer, the SceneTree's multiplayer peer and a fresh SaveManager's load gate.
func _leave_to_menu() -> bool:
	var relay: RelayMultiplayerPeer = _main.internet_lobby.relay_peer
	UpdateChecker.set_enabled(false)   # the menu scene must not reach the network from a test
	_main.call("_on_end_battle_confirmed")
	var deadline := Time.get_ticks_msec() + 20000
	while is_instance_valid(_main) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	var nm: Node = load("res://scripts/network_manager.gd").new()
	var sm := SaveManager.new()
	sm.network_manager = nm
	add_child(nm)
	add_child(sm)
	var gate: int = await sm.load_game("user://mp2_no_such_save.nml")
	_left = {"left": not is_instance_valid(_main), "load_gate": gate,
		"relay_connected": relay.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED,
		"mp_peer_relay": get_tree().get_multiplayer().multiplayer_peer is RelayMultiplayerPeer}
	sm.queue_free()   # nm stays: the next scene's NetworkManager, listening to whatever peer survived
	_log("left to the menu: %s" % JSON.stringify(_left))
	return bool(_left.left)


## 3.5 + 1.8f: the guest's Advance & Shoot aims at a table point (P1 Charlie's spot; the 6" reach stops 10" short),
## previews it through the point path (the 1.8b/1.8f ghosts) and keeps the landing.
func _auto_verb_preview() -> bool:
	var unit := _unit(P2A_UNIT)
	# One-core release: with the explicit activation in force the engine verb is a door of an OPEN activation, which the
	# player opens with the card's Activate (the verb itself is hidden from players today; this scenario pins its sync,
	# not its menu). Only then: where the flow does not apply (no NmlCore in CI's MP job, hotseat, Manual) the card's
	# button would SPEND the unit under the old flow and the verb would be refused as already activated.
	if CoreActivation.applies(_main) and not CoreActivation.session_open(unit.unit_id):
		await _main.radial_menu_controller.card_start_activation(unit)
	await _main.solo_begin_auto(unit, AiDecision.Action.ADVANCE)
	if not _main._solo_target_mode.has("auto_point"):
		_failure = "auto_verb: no point Advance (%s)" % str(_main._solo_target_mode)
		return false
	var aim: Vector3 = _main.solo_controller.unit_centre(_unit(P1C_UNIT))
	_auto_goal = Vector3(aim.x, _main.solo_controller.unit_centre(unit).y, aim.z)
	await SoloHarness.click_auto_point(_main, _auto_goal)
	var shown := Engine.get_process_frames()
	while Engine.get_process_frames() == shown:   # a landing can be clicked from the frame after it, and the host's word may come early in one
		await get_tree().process_frame
	var preview: Dictionary = _main._solo_target_mode.get("auto_previews", {}).get(_auto_goal, {})
	_auto_preview = preview.get("landing", []).map(func(spot: Dictionary) -> Array: return _rounded(spot["pos"]))
	return not _auto_preview.is_empty()


## The click on the point moves the unit; the shot pick that follows lights P1 Charlie, and the click on it fires.
func _run_auto_verb_click() -> void:
	await SoloHarness.click_auto_point(_main, _auto_goal)
	await _main._solo_auto_click(_unit(P1C_UNIT))
	_auto_verb_done = true


func _rounded(at: Vector3) -> Array:
	return [snappedf(at.x, 0.0001), snappedf(at.y, 0.0001), snappedf(at.z, 0.0001)]


func _unit(unit_id: String) -> GameUnit:
	if _main == null or _main.get("opr_army_manager") == null:
		return null
	return _main.opr_army_manager.get_game_unit_by_id(unit_id)


## #673: the guest must answer the remote save prompt like a human would — the production
## dialog (`_solo_prompt_saves`) is confirmed exactly as its Roll button would.
## Step 23: the resolver is whoever asked; the defender belongs to the OTHER side, so the
## pending owner roll is the counterpart's to answer (host asks -> guest owes, and vice versa).
func _run_remote_save_attack() -> void:
	var attacker: GameUnit = _unit(AI_STRIKER_UNIT) if _role == "host" else _unit(SAVE_DEFENDER_UNIT)
	var defender: GameUnit = _unit(SAVE_DEFENDER_UNIT) if _role == "host" else _unit(SPELL_UNIT)
	_remote_save_wounds = -1
	_remote_save_faces = -1
	# The owner-roll seam the core doors use for another human's saves (the table save batch is gone).
	var answer: Variant = await OwnerResendHarness.new(_main).owner_roll(defender, 3, 4, "defense", "Defense save vs %s" % SAVE_WEAPON,
		{"what": "defense saves vs %s" % SAVE_WEAPON, "striker": attacker.get_name(), "weapon": SAVE_WEAPON,
		"defense": 4, "ap": 0})
	var faces: Array = [] if answer == null else answer   # null: called off with its table, no dice
	var wounds := 0
	for f in faces:
		if int(f) < 4:
			wounds += 1
	_remote_save_wounds = wounds
	_remote_save_faces = faces.size()


## MP1: the resolver's side spends the Protection Feat of `unit` the way a core volley does (its `feats_used` landed by
## CoreActivation._land_feats); the dice are the core's, so `wounds` is recorded as offered.
func _run_protect_roll(unit: GameUnit, wounds: int) -> void:
	CoreActivation._land_feats(_main, unit, {"feats_used": CoreActivation.ignore_feats_of(unit)})
	_protect_done[unit.unit_id] = wounds


## #1882: host resolves a cast whose interference belongs to the GUEST (the core's interference choice, asked of
## the guest's caster through the owner-request seam).
func _run_remote_interference() -> void:
	SoloHarness.controller(_main)   # geometry for the caster auras (no AI seat is designated)
	var witch: GameUnit = _unit(GUEST_CASTER_UNIT)
	if witch == null:
		_failure = "no guest caster for the interference ask"
		return
	# The cast's facts ride with the ask, as the core's driver sends them: without them the owner is not asked at all.
	_interference_spent = int(await _main._owner_choice(witch, "interference:0:harness:2", ["0", "1", "2"],
		INTERFERENCE_SPELL, 0, {"caster": "Host Caster", "spell": INTERFERENCE_SPELL, "targets": "Guest Witch", "base": 4, "boost": 0}))


func _interference_card() -> PromptCard:
	# The dialog owns the card, so it is a grandchild of main - search deep.
	for node in _main.find_children("*", "PromptCard", true, false):
		if (node as PromptCard).visible and (node as PromptCard).title == "Enemy spell!":
			return node as PromptCard
	return null


## The owner answers the pending interference with ONE token (the guest side of the ask).
func _answer_interference() -> bool:
	var card := _interference_card()
	if card == null:
		_failure = "no visible interference card to answer"
		return false
	card.resolve(1)
	return true


func _confirm_save_prompt() -> bool:
	var dlg := _visible_save_prompt()
	if dlg == null:
		_failure = "no visible save prompt to confirm"
		return false
	dlg.ok_button.pressed.emit()
	return true


func _visible_save_prompt() -> PromptCard:
	if _main == null:
		return null
	for child in _main.get_children():
		# The title is "Incoming fire!" when the owner is "You" and "<name> — incoming fire!" in a
		# human-vs-human room (step 23), so match the suffix, case-insensitively.
		if child is PromptCard and (child as PromptCard).visible \
				and (child as PromptCard).title.to_lower().ends_with("incoming fire!"):
			return child
	return null


func _require_role(required: String, action: String) -> bool:
	if _role == required:
		return true
	_failure = "%s is only valid on %s" % [action, required]
	return false


## 3.6: the production activation door, exactly as the radial Activate does — an off-turn side is
## refused and the refusal is logged (nothing on the wire), else the unit is marked, the activation
## is recorded (which hands the token over / ends the round) and the flag is broadcast.
## One "Inquisitorial Agent" carrier per seat (same ids on both peers); every other unit is spent, the guest's carrier
## too, so the host's carrier takes the round's last activation.
func _setup_second_wind() -> bool:
	for u in _main.opr_army_manager.get_all_game_units():
		u.is_activated = true
	var net_id := 9500
	for spec in [["mp2_sw_host", 1, "Warden", Vector3(-0.35, 0.0, 0.25)], ["mp2_sw_guest", 2, "Retinue", Vector3(0.35, 0.0, 0.25)]]:
		var u := _spawn_unit(str(spec[0]), int(spec[1]), str(spec[2]), spec[3], net_id, 2)
		if u == null:
			return false
		net_id += 2
		u.unit_properties.merge({"game_system": "gf", "faction_folder": "human_inquisition", "special_rules": ["Inquisitorial Agent"]}, true)
		u.is_activated = int(spec[1]) == 2
		_main.opr_army_manager.game_units[u.unit_id] = u
	return true


func _press_second_wind(text: String) -> bool:
	var card := _main.get_node_or_null("SecondWindCard")
	if card == null:
		return false
	for b in card.find_children("*", "Button", true, false):
		if (b as Button).text.contains(text):
			(b as Button).pressed.emit()
			return true
	return false


func _activate(unit_id: String, slot: int) -> void:
	var unit := _unit(unit_id)
	if unit == null:
		_fail("activate: unknown unit %s" % unit_id)
		return
	var refusal := str(_main.call("hotseat_turn_refusal", slot)) if _main.has_method("hotseat_turn_refusal") else ""
	if refusal != "":
		_main.call("hotseat_log_refusal", refusal)
		_last_refusal = refusal
		return
	_last_refusal = ""
	unit.activate(opr_round())
	await _main.call("hotseat_record_activation", slot)
	_main.network_manager.broadcast_unit_activation(unit)


## Step 54: the production doors of one core activation - Activate (the Start), both models dragged 2" along x through
## the ObjectManager (select, pick up, drag, drop), Activate again (the End, which announces the digest check).
func _one_core_activate_move_end(unit: GameUnit) -> bool:
	if unit == null:
		return false
	SoloHarness.controller(_main)._rng.seed = 11   # the start's Bounding roll: the same in every run of the scenario
	await _main.radial_menu_controller.card_start_activation(unit)
	if not CoreActivation.session_open(unit.unit_id):
		_failure = "no open activation after Activate: %s" % _main.battle_log.entries().back()
		return false
	var om = _main.object_manager
	var camera: Camera3D = _main.get_viewport().get_camera_3d()
	var from: Vector3 = unit.models[0].node.global_position
	om._selected_objects.assign(unit.models.map(func(m: ModelInstance) -> Node3D: return m.node))
	await get_tree().physics_frame
	om._start_dragging(camera.unproject_position(from))
	om._update_drag(camera.unproject_position(from + Vector3(0.0508, 0.0, 0.0)))
	await get_tree().physics_frame
	om._stop_dragging()
	await get_tree().physics_frame
	if unit.models[0].node.global_position.distance_to(from) < 0.02:
		_failure = "the drag did not move %s" % unit.unit_id
		return false
	await _main.radial_menu_controller.card_start_activation(unit)
	return unit.is_activated


## P4.D-25: the shooter and the defender, spawned alike on both peers (as the fixture does). The guest's saves roll without the
## card, and its batch dice go off once its defence roll is in: the choice that follows is answered by a click (the prompt is
## never opened under batch), the roll before it stays the seeded batch roll.
func _setup_wound_alloc() -> bool:
	var specs := [[WA_SHOOTER, 1, "Wound Host", Vector3(-0.20, 0.0, 0.35), 9400, 2], [WA_DEFENDER, 2, "Wound Guest", Vector3(0.10, 0.0, 0.35), 9410, 3]]
	for spec in specs:
		var unit := _spawn_unit(str(spec[0]), int(spec[1]), str(spec[2]), spec[3], int(spec[4]), int(spec[5]))
		if unit == null:
			return false
		var rifle := OPRApiClient.OPRWeapon.new()
		rifle.name = "Core Rifle"
		rifle.range_value = 24
		rifle.attacks = 2
		unit.source_type = "opr"
		unit.source_data = OPRApiClient.OPRUnit.new()
		(unit.source_data as OPRApiClient.OPRUnit).weapons.assign([rifle])
		unit.unit_properties.merge({"game_system": "gf", "faction_folder": "robot_legions"}, true)
		if int(spec[1]) == 1:
			unit.unit_properties["quality"] = 2
		else:
			unit.unit_properties["defense"] = 6
			for m in unit.models:
				var mi := m as ModelInstance
				mi.properties["weapons"] = [{"name": "Core Pistol" if mi.model_index == 2 else "Core Rifle"}]
		_main.opr_army_manager.game_units[unit.unit_id] = unit
		_main.radial_menu_controller.initialize_status_markers_for_unit(unit)
	if _role == "guest":
		SoloHarness.auto_saves(_main)
		_wa_armed = true
		_main.dice_roller_control.roll_finnished.connect(func(_total: int) -> void:
			if _wa_armed:
				_wa_armed = false
				SoloHarness.instant(_main, false))
	return true


func _seed_tray_faces(want: Array) -> void:
	for cand in range(50000):
		var rng := RandomNumberGenerator.new()
		rng.seed = cand
		var ok := true
		for w in want:
			if rng.randi_range(1, 6) != int(w):
				ok = false
				break
		if ok:
			_main.seed_tray_rng(cand)
			return


## one-core-effects: spawn a 3-model Tough(4) guest-owned mixed-kit Defense 6+ unit for Trap wound allocation
## over the real relay. With 4 wounds per model (8 wounds across slots 0-1) and D6+1 <= 7 Trap hits,
## automatic allocation NEVER touches slot 2 (wounds[2] == 4) while guest click [2, -1] ALWAYS wounds slot 2.
func _setup_trap_alloc(uid: String, net_id: int, pos: Vector3, timeout_s := 0.0) -> bool:
	var unit := _spawn_unit(uid, 2, "Trap Guest", pos, net_id, 3)
	if unit == null:
		return false
	unit.unit_properties.merge({"game_system": "gf", "faction_folder": "robot_legions", "defense": 6, "tough": 4}, true)
	for m in unit.models:
		var mi := m as ModelInstance
		mi.wounds_max = 4
		mi.wounds_current = 4
		mi.properties["weapons"] = [{"name": "Core Pistol" if mi.model_index == 2 else "Core Rifle"}]
	_main.opr_army_manager.game_units[unit.unit_id] = unit
	_main.radial_menu_controller.initialize_status_markers_for_unit(unit)
	if _role == "host":
		_seed_tray_faces([4])
		if timeout_s > 0.0:
			_saved_choice_timeout = float(_main.get("_owner_roll_timeout_s"))
			_main.set("_owner_roll_timeout_s", timeout_s)
	else:
		SoloHarness.instant(_main)
		SoloHarness.auto_saves(_main)
		_wa_prompt = {"opened": 0, "clicks": 0}
		_wa_armed = true
	return true


## Step 29e-2b: a gff gunner of the side on turn (`attacker` slot) and the other side's four-model Defense 6, Quality 6 squad.
func _setup_push_replace(attacker: int) -> bool:
	for spec in [[PR_ATTACKER, attacker, "Push Gunner", Vector3(-0.15, 0.0, -0.30), 9500, 1], [PR_DEFENDER, 3 - attacker, "Push Squad", Vector3(0.15, 0.0, -0.30), 9510, 4]]:
		var unit := _spawn_unit(str(spec[0]), int(spec[1]), str(spec[2]), spec[3], int(spec[4]), int(spec[5]))
		if unit == null:
			return false
		var rifle := OPRApiClient.OPRWeapon.new()
		rifle.name = "Push Rifle"
		rifle.range_value = 24
		rifle.attacks = 2
		unit.source_type = "opr"
		unit.source_data = OPRApiClient.OPRUnit.new()
		(unit.source_data as OPRApiClient.OPRUnit).weapons.assign([rifle] if spec[0] == PR_ATTACKER else [])
		unit.unit_properties.merge({"game_system": "gff", "faction_folder": "robot_legions"}, true)
		unit.unit_properties["quality"] = 2 if spec[0] == PR_ATTACKER else 6
		unit.unit_properties["defense"] = 6
		_main.opr_army_manager.game_units[unit.unit_id] = unit
		_main.radial_menu_controller.initialize_status_markers_for_unit(unit)
	SoloHarness.auto_saves(_main)
	return true


## Step 29e-2b, the attacker's machine: Activate through the production door, then the step driver with the dice in its
## transcript (two hits kill two of four, the morale test fails, the push die is a 5) - the scenario must not hang on luck.
## Push? is answered yes, the spot is a real drag of the squad's first survivor (an enemy model here) 1.9 in east, held
## for three seconds so the other table has to show it lifted; the re-place is the defender's.
func _one_core_push() -> void:
	var gunner := _unit(PR_ATTACKER)
	var squad := _unit(PR_DEFENDER)
	await _main.radial_menu_controller.card_start_activation(gunner)
	if not CoreActivation.session_open(gunner.unit_id):
		_failure = "no open activation after Activate: %s" % _main.battle_log.entries().back()
		return
	var s: Dictionary = CoreActivation._sessions[gunner.unit_id]
	var t: Array = (s["transcript"] as Array).duplicate()
	t.append_array([{"t": "intent", "kind": 0, "shoot": squad.unit_id}, {"t": "faces", "faces": [6, 6]}, {"t": "faces", "faces": [1, 1]},
		{"t": "faces", "faces": [1]}, {"t": "faces", "faces": [5]}])
	var done := [false]
	SoloHarness.instant(_main, false)   # the attacker's prompts are asked off the headless batch (as the wound phase's dice)
	(func() -> void:
		await CoreActivation.drive(_main, int(s["handle"]), gunner, t, false)
		done[0] = true).call()
	var deadline := Time.get_ticks_msec() + 90000
	var dragged := false
	while not done[0] and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		for c in _main.get_children():
			if c is PromptCard and (c as PromptCard).title == "Push?":
				(c as PromptCard).resolve(true)
		if not CoreActivation.push_pick.is_empty() and not dragged:
			dragged = true
			var n: Node3D = (squad.get_alive_models()[0] as ModelInstance).node
			var om: Node3D = _main.object_manager
			var camera: Camera3D = _main.get_viewport().get_camera_3d()
			var from := n.global_position
			om._deselect_all()
			om._add_to_selection(n)
			om._start_dragging(camera.unproject_position(from))
			if not om._is_dragging:
				_failure = "the picked enemy model does not lift"
				break
			var hold := Time.get_ticks_msec() + 3000
			while Time.get_ticks_msec() < hold:
				om._update_drag(camera.unproject_position(from + Vector3(1.9 * 0.0254, 0.0, 0.0)))
				await get_tree().process_frame
			om._stop_dragging()
	SoloHarness.instant(_main)


## Step 29e-2b, the defender's machine: its player answers "I place", drags the second survivor 0.5 in from the pushed
## model and presses Enter. `plant_shift_in` > 0 (a red run): the answer leaves that far off the drag and the model is put
## back, so the wire carries a spot the defender's table does not show.
func _feed_push_replace(plant_shift_in: float) -> void:
	SoloHarness.instant(_main, false)   # the owner's prompt is asked off the headless batch
	var deadline := Time.get_ticks_msec() + 90000
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		for c in _main.get_children():
			if c is PromptCard and (c as PromptCard).title == "Place the rest":
				_pr["opened"] = int(_pr["opened"]) + 1
				(c as PromptCard).resolve(true)
		if CoreActivation.replace_pick.is_empty():
			continue
		var squad := _unit(PR_DEFENDER)
		var alive := squad.get_alive_models()
		var pushed: Vector3 = (alive[0] as ModelInstance).node.global_position
		var n: Node3D = (alive[1] as ModelInstance).node
		var spot := pushed + Vector3(0.0, 0.0, 2.0 * SoloController.model_base_radius_m(alive[0]) + 0.5 * 0.0254)
		var from := n.global_position
		n.global_position = spot
		await SoloHarness.drop(_main, [{"node": n, "inches": from.distance_to(spot) / 0.0254, "from_raw": from,
			"path": PackedVector2Array([Vector2(from.x, from.z), Vector2(spot.x, spot.z)])}])
		_pr["spot"] = _rounded(spot)
		_pr["pushed"] = _rounded(pushed)
		if plant_shift_in > 0.0:
			n.global_position = spot + Vector3(0.0, 0.0, plant_shift_in * 0.0254)
		CoreActivation.finish_replace_pick(true)
		while not CoreActivation.replace_pick.is_empty():   # the answer is read off the table when the pick closes
			await get_tree().process_frame
		if plant_shift_in > 0.0:
			n.global_position = spot
		break
	SoloHarness.instant(_main)


## P4.D-25: Activate through the production door, then the production shot; the volley waits for the guest's saves and its
## answer to the wound allocation, so it is not awaited here.
func _one_core_shoot(shooter: GameUnit, target: GameUnit) -> bool:
	if shooter == null or target == null:
		return false
	await _main.radial_menu_controller.card_start_activation(shooter)
	if not CoreActivation.session_open(shooter.unit_id):
		_failure = "no open activation after Activate: %s" % _main.battle_log.entries().back()
		return false
	_main._run_human_attack(shooter, target, false)
	return true


## P4.D-25 + dangerous wound_alloc: when the wound prompt opens, click the scripted model indices (-1 = right-click),
## or hold open until disconnect (`hold_open = true`); once closed, restore batch mode.
func _feed_wound_clicks(clicks: Array, target_unit = null, counter: Dictionary = {}, hold_open := false) -> void:
	var wall: GameUnit = target_unit if target_unit is GameUnit else _unit(str(target_unit) if target_unit != null else WA_DEFENDER)
	var rec := counter if not counter.is_empty() else _wa_prompt
	var queue := clicks.duplicate()
	var deadline := Time.get_ticks_msec() + 90000
	var opened_here := false
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		if _main._solo_model_pick.is_empty():
			if opened_here:
				break
			continue
		opened_here = true
		if hold_open:
			rec["drop_opened"] = 1
			return
		rec["opened"] = int(rec["opened"]) + 1 if not counter.is_empty() else 1
		var outcome: Array = _main._solo_model_pick["outcome"]
		if outcome.is_empty() and not queue.is_empty():
			var i := int(queue.pop_front())
			outcome.append({} if i < 0 else {"unit": wall, "index": i})
			rec["clicks"] = int(rec["clicks"]) + 1
	SoloHarness.instant(_main)


func _setup_dangerous_alloc() -> bool:
	var specs := [
		[DANG_UNIT, 2, "Dang Guest", Vector3(0.15, 0.0, -0.10), 9600],
		[DANG_DROP_UNIT, 2, "Dang Drop", Vector3(0.15, 0.0, 0.05), 9610],
	]
	for spec in specs:
		var unit := _spawn_unit(str(spec[0]), int(spec[1]), str(spec[2]), spec[3], int(spec[4]), 2)
		if unit == null:
			return false
		var rifle := OPRApiClient.OPRWeapon.new()
		rifle.name = "Core Rifle"
		rifle.range_value = 24
		rifle.attacks = 1
		unit.source_type = "opr"
		unit.source_data = OPRApiClient.OPRUnit.new()
		(unit.source_data as OPRApiClient.OPRUnit).weapons.assign([rifle])
		unit.unit_properties.merge({"game_system": "gf", "faction_folder": "battle_brothers"}, true)
		var m0 := unit.models[0] as ModelInstance
		var m1 := unit.models[1] as ModelInstance
		m0.wounds_max = 1
		m0.wounds_current = 1
		m0.properties["weapons"] = [{"name": "Core Rifle"}]
		m1.wounds_max = 3
		m1.wounds_current = 3
		m1.properties["weapons"] = [{"name": "Core Flamer"}]
		_main.opr_army_manager.game_units[unit.unit_id] = unit
		_main.radial_menu_controller.initialize_status_markers_for_unit(unit)
	return true


func _run_one_core_dangerous(unit_id: String, dice: int) -> void:
	var u := _unit(unit_id)
	if u == null:
		_fail("one_core_dangerous: unknown unit %s" % unit_id)
		return
	await CoreActivation.run_dangerous(_main, u, dice)
	_dang["done"] = int(_dang["done"]) + 1


func _seed_with_one_fail(dice: int) -> int:
	var rng := RandomNumberGenerator.new()
	for s in range(1, 5000):
		rng.seed = s
		var ones := 0
		for _i in dice:
			if rng.randi_range(1, 6) == 1:
				ones += 1
		if ones == 1:
			return s
	return 1


func _arm_dangerous_prompt(unit_id: String, clicks: Array, dice: int, rng_seed: int, hold_open: bool) -> void:
	var u := _unit(unit_id)
	if u == null:
		return
	_main.seed_tray_rng(rng_seed if rng_seed > 0 else _seed_with_one_fail(dice))
	SoloHarness.instant(_main, true)
	_dang_armed = true
	var on_roll := func(_total: int) -> void:
		if _dang_armed:
			_dang_armed = false
			SoloHarness.instant(_main, false)
	_main.dice_roller_control.roll_finnished.connect(on_roll, CONNECT_ONE_SHOT)
	_feed_wound_clicks(clicks, u, _dang, hold_open)


func opr_round() -> int:
	return int(_main.opr_army_manager.current_round) if _main != null else 1


func _snapshot() -> Dictionary:
	if not is_instance_valid(_main):
		return {"role": _role, "failed": _failed, "failure": _failure, "left_state": _left}
	var roll_off: Variant = _main.get("_roll_off") if _main != null else null
	var roll_off_shown: Array = []
	if roll_off != null:
		var shown: Variant = roll_off.get("shown")
		if shown is Array:
			roll_off_shown = (shown as Array).duplicate(true)
	if _host_left_at == 0.0 and _main.get_children().any(
			func(c: Node) -> bool: return c is PromptCard and (c as PromptCard).title == "Host left"):
		_host_left_at = Time.get_unix_time_from_system()
	var lobby = _main.get("internet_lobby") if _main != null else null
	var nm = _main.get("network_manager") if _main != null else null
	var state := {
		"role": _role,
		"room": str(lobby.room_code) if lobby != null else _room_code,
		"session_ready": _session_ready(),
		"fixture_ready": _fixture_ready,
		"failed": _failed,
		"failure": _failure,
		"slot": int(nm.get_my_player_slot()) if nm != null else 0,
		"occupied_slots": [],
		"round": int(_main.opr_army_manager.current_round) if _main != null else 0,
		"rules": int(_main.opr_army_manager.rules_automation) if _main != null else -1,
		"game_system": str(_main.opr_army_manager.table_system) if _main != null else "",
		"roll_off": _main.roll_off_result() if _main != null else {},
		"roll_off_shown": roll_off_shown,
		"turn": int(_main.call("_hotseat_side_on_turn")) \
			if _main != null and _main.has_method("_hotseat_side_on_turn") else -1,
		"last_refusal": _last_refusal,
		"board": GeneratedBoard.code(_main.generated_board()) if _main != null else "",   # GEN-12
		"board_digest": str(_main.generated_board().get("digest", "")) if _main != null else "",
		"board_line": JSON.stringify(AiActRecorder.tiers_of_board(_main.generated_board())).sha256_text().left(16) \
			if _main != null else "",
		"units": {},
		"open": {},
		"los": _los_result.duplicate(true),
		"ai_slots": [],
		"remote_save_wounds": _remote_save_wounds,
		"remote_save_faces": _remote_save_faces,
		"interference_spent": _interference_spent,
		"interference_open": _interference_card() != null,
		"save_prompt_visible": false,
		"battle_log_tail": [],
		"vfx_cues": (_main._vfx_seen as Dictionary).size() if _main != null else 0,
		"host_left_at": _host_left_at,
		"start_question_visible": false,
		"start_question_count": _start_q_count,
		"rules_card_visible": _find_card("Turn on automatic rules?") != null,
		"board_card_visible": _find_card(CARDS["answer_board_card"]) != null,
		# Bug 4 (silence scenario): our transport id, the relay's takeover capability, the host's peer -> slot
		# map (a phantom seat shows up here), the table objects by network id (a duplicate shows up here) and
		# the status texts shown so far.
		"peer_id": lobby.relay_peer.get_unique_id() if lobby != null and lobby.relay_peer != null else 0,
		"relay_takeover": lobby != null and lobby.relay_peer != null \
			and lobby.relay_peer.get("_relay_takeover") == true,
		"peers": {},
		"objects": [],
		"net_status_seen": _net_status_seen.duplicate(),
		"link_events": _link_events.duplicate(),
		"auto_preview": _auto_preview.duplicate(true),
		"auto_verb_done": _auto_verb_done,
		"tray_rolls": _tray_rolls.duplicate(),
		"protect_done": _protect_done.duplicate(),
		"rolled_lines": [],
		"reserve_prompt": ReserveFacade.prompt_open(_main) if _main != null else false,
		"ambush_card": _find_card("Ambush Re-Deployment") != null,
		"sw_card": (_main.get_node("SecondWindCard") as PromptCard).title if _main != null and _main.has_node("SecondWindCard") else "",
		"redeploy_card": _find_card("Re-Deployment") != null,
		"toast": RedeployFacade.last_toast(_main) if _main != null else "",
		"phase": int(_main.opr_army_manager.game_phase) if _main != null else -1,
		"one_core": {"received": _oc_received.duplicate(), "checks_ok": CoreActivation.checks_ok, "wound_prompt": _wa_prompt.duplicate(), "push_replace": _pr.duplicate(), "dangerous": _dang.duplicate()},
	}
	if _args.has("three-tables") and _main != null:
		state["table_number"] = nm.table_number.wire() if nm != null and nm.get("table_number") != null else []
		var notice := SoloHarness.notice_label(_main)
		state["notice"] = notice.text if notice != null else ""
		state["marks"] = _main.pinned_rulers.ruler_count() + _main.battlefield_stains.get_children().filter(
			func(c: Node) -> bool: return not c is HazardsLibrary and not c.is_queued_for_deletion()).size()
	if _main != null and _main.get("object_manager") != null:
		for child in _main.object_manager.get_children():
			if child is Node3D and child.has_meta("network_id") and not child.is_queued_for_deletion():
				state.objects.append(int(child.get_meta("network_id")))
		state.objects.sort()
	var sq_up := _find_card("Play with rules automation?") != null
	if sq_up and not _start_q_up:
		_start_q_count += 1
	_start_q_up = sq_up
	state.start_question_visible = sq_up
	state.start_question_count = _start_q_count
	if nm != null:
		var slots: Array[int] = []
		for peer_id in nm.peer_to_slot:
			var slot := int(nm.peer_to_slot[peer_id])
			if not slots.has(slot):
				slots.append(slot)
		slots.sort()
		state.occupied_slots = slots
		for peer_id in nm.peer_to_slot:
			state.peers[str(peer_id)] = int(nm.peer_to_slot[peer_id])
	if _args.has("coop-regiments"):
		state["coop_audit"] = _coop_audit()
		state["coop_choice"] = _coop_choice
		state["coop_handle"] = _coop_handle
		state["coop_verdict"] = _coop_verdict
		state["coop_owner_answers"] = CoopRegimentsFacade.owner_answers(_main)
		state["objective_owners"] = _main.terrain_overlay.get_objective_owners() if _main.terrain_overlay != null else []
		state["coop_table"] = _main.is_coop_table()
	if _args.has("regiment-wounds") or _args.has("regiment"):
		state["reg_received"] = _reg_received.duplicate()
		state["watching"] = lobby != null and lobby.relay_peer != null and lobby.relay_peer.command_received.is_connected(_count_regiment)
		state["last_seq"] = _acked_seq
	# A late or rejoined guest gets its units from the host's full state without running setup.
	if _fixture_ready or _args.has("feat-marks") or _args.has("redeploy-setup") or _args.has("regiment-wounds"):
		var ai_slots: Array = []
		for slot in _main.solo_ai_slots:
			ai_slots.append(int(slot))
		ai_slots.sort()
		state.ai_slots = ai_slots
		var mid: String = CoopR2Facade.mission_id(_main)
		if not mid.is_empty():
			state["mission_id"] = mid
			state["mission_state"] = SoloController.mission_state_to_dict(mid)
		state.save_prompt_visible = _visible_save_prompt() != null
		var ids: Array = _main.opr_army_manager.game_units.keys()
		ids.sort()
		for unit_id in ids:
			var unit: GameUnit = _main.opr_army_manager.game_units[unit_id]
			var markers: Array = []
			for model in unit.models:
				var names: Array[String] = []
				for marker_name in (model as ModelInstance).markers:
					# Standard status tokens are derived from the unit flags on the acting peer.
					# The receive path also retains their wire marker name in ModelInstance.markers.
					if marker_name not in ["FatiguedMarker", "ShakenMarker", "ActivatedMarker"]:
						names.append(marker_name)
				names.sort()
				markers.append(names)
			var transport = _main.opr_army_manager.transport_of(unit)
			var records: Array = _main._solo_spell_mods.get(unit.get_instance_id(), [])
			# Beside `units`, which both tables must show alike: an open activation is known only to the table that plays it.
			state.open[str(unit_id)] = CoreActivation.session_open(unit.unit_id)
			state.units[str(unit_id)] = {
				"player_id": int(unit.unit_properties.get("player_id", 0)),
				"activated": unit.is_activated,
				"activation_round": unit.activation_round,
				"started": unit.unit_properties.get("activation_started_round", 0),
				"bounding_roll": unit.unit_properties.get("bounding_roll", null),
				"fatigued": unit.is_fatigued,
				"status_markers": {
					"activated": unit.is_activated,
					"fatigued": unit.is_fatigued,
					"shaken": unit.is_shaken,
				},
				"growth": int(unit.unit_properties.get(GROWTH_KEY, 0)),
				"mission_arrival_round": unit.unit_properties.get("mission_arrival_round", null),
				"in_reserve": SoloController.unit_in_reserve(unit),
				"second_wind_used": bool(unit.unit_properties.get("second_wind_used", false)),
				"markers": markers,
				"spell_records": records.size(),
				"spell_move_mod": unit.unit_properties.get("spell_move_mod", null),
				"feat_marks": _feat_marks(unit.unit_properties),
				"transport": transport.unit_id if transport != null else "",
				"positions": unit.models.map(func(m: ModelInstance) -> Array: return _rounded(m.node.global_position) \
					if m.is_alive and is_instance_valid(m.node) else []),
			}
			var reg: Regiment = _main.opr_army_manager.regiments.get(unit_id)
			if reg != null:   # M4b: the tray [x, z, yaw] and the members [x, z] in member network-id order, 0.1 mm
				state.units[str(unit_id)]["wounds_taken"] = reg.wounds_taken
				state.units[str(unit_id)]["frontage"] = reg.frontage
				var t: Vector3 = reg.tray.global_position
				state.units[str(unit_id)]["tray"] = [snappedf(t.x, 0.0001), snappedf(t.z, 0.0001),
					snappedf(reg.tray.global_rotation.y, 0.0001)]
				var by_id := unit.models.duplicate()
				by_id.sort_custom(func(a: ModelInstance, b: ModelInstance) -> bool:
					return int(a.node.get_meta("network_id")) < int(b.node.get_meta("network_id")))
				if _args.has("regiment"):
					var block: Dictionary = state.units[str(unit_id)]
					block.digest = CoreActivation.digest([unit])
					block.member_ids = by_id.map(func(m: ModelInstance) -> int: return int(m.node.get_meta("network_id")))
					block.alive = by_id.map(func(m: ModelInstance) -> bool: return m.is_alive)
					block.heroes = unit.get_attached_heroes().map(func(h: GameUnit) -> String: return h.unit_id)
				state.units[str(unit_id)]["members"] = by_id.map(func(m: ModelInstance) -> Array:
					return [snappedf(m.node.global_position.x, 0.0001), snappedf(m.node.global_position.z, 0.0001)])
			if _args.has("one-core"):   # step 54: the wounds and the activation digest of every unit, compared per checkpoint
				state.units[str(unit_id)]["wounds"] = unit.models.map(func(m: ModelInstance) -> int: return m.wounds_current)
				state.units[str(unit_id)]["digest"] = CoreActivation.digest([unit])
	if _main != null and _main.get("battle_log") != null:
		var entries: Array = _main.battle_log.entries()
		for e in entries:   # 3.5: "<owner> rolled their ..." lines anywhere in the log, not only the tail
			if str((e as Dictionary).get("text", "")).contains(" rolled their ") or str((e as Dictionary).get("text", "")).begins_with("Wolfborn: "):
				state.rolled_lines.append(str(e["text"]))
		# The tail leaves out the autosave line: autosave also fires on a wall-clock timer, so whether it lands inside the
		# last 8 lines differs between two runs of the same scenario (the determinism check compares the tails).
		var texts: Array = entries.map(func(e: Dictionary) -> String: return str(e.get("text", ""))).filter(
			func(t: String) -> bool: return not t.begins_with("Autosaved ("))
		for i in range(maxi(0, texts.size() - 8), texts.size()):
			state.battle_log_tail.append(texts[i])
	return state


## MP1: the once-per-game latches a unit holds (flag -> value), the keys the feat-marks scenario reads.
static func _feat_marks(props: Dictionary) -> Dictionary:
	var out := {}
	for k in props.keys():
		for prefix in FEAT_FLAG_PREFIXES:
			if str(k).begins_with(prefix):
				out[str(k)] = props[k]
	return out


func _write_state() -> void:
	if _state_path.is_empty():
		return
	write_json_atomic(_state_path, _snapshot())


func _write_ack(seq: int, ok: bool, error: String) -> void:
	write_json_atomic(_ack_path, {"seq": seq, "ok": ok, "error": error})
	_acked_seq = seq


func _read_json(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var parsed = JSON.parse_string(file.get_as_text())
	return parsed if parsed is Dictionary else {}


static func write_json_atomic(path: String, value: Dictionary) -> void:
	var tmp := "%s.tmp.%d" % [path, OS.get_process_id()]
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(value, "  "))
	file.close()
	# MP-BOARD-DIVERGE: rename over the old file (atomic replace) - removing it first left a window in which
	# run_two_instance.py read no file at all ({}), and a one-shot compare saw "board None".
	if DirAccess.rename_absolute(tmp, path) != OK:   # a platform whose rename refuses an existing target
		DirAccess.remove_absolute(path)
		DirAccess.rename_absolute(tmp, path)


func _fail(message: String) -> void:
	if _failed:
		return
	_failed = true
	_failure = message
	push_error("MP2: %s" % message)
	_write_state()


func _log(message: String) -> void:
	print("MP2: %s %s" % [_role, message])


func _parse_args(argv: PackedStringArray) -> Dictionary:
	var out: Dictionary = {}
	var i := 0
	while i < argv.size():
		var arg := argv[i]
		if arg.begins_with("--"):
			var key := arg.substr(2)
			if i + 1 < argv.size() and not argv[i + 1].begins_with("--"):
				out[key] = argv[i + 1]
				i += 2
			else:
				out[key] = "true"
				i += 1
		else:
			i += 1
	return out
