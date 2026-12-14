extends GdUnitTestSuite
## Spell effect text before interference (#4648).
## Verifies that both the interference dialog and the cast battle-log line show the spell's exact
## army-book text BEFORE any token is spent or declined (local and remote prompt), and that missing
## army-book text falls back to the spell name only with no hand-written short forms.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")

const GUEST_PEER := 42
const BOOK_EFFECT_DAMAGE := 'Pick one enemy unit within 18", which takes 2 hits with AP(4).'
const BOOK_EFFECT_DEBUFF := 'Pick up to 3 enemy units within 12", which get -1 to defense rolls next time they take wounds.'

const MYSTIC := {
	"key": "my",
	"player": 2,
	"name": "Mystic",
	"models": 1,
	"quality": 4,
	"defense": 4,
	"tough": 1,
	"x_in": 0.0,
	"z_step_in": 1.2,
	"base_radius_in": 0.63,
	"game_system": "gf",
	"faction_folder": "alien_hives",
	"rules": ["Caster"],
}
const HELPER := {
	"key": "hp",
	"player": 1,
	"name": "Helper",
	"models": 1,
	"quality": 4,
	"defense": 4,
	"tough": 1,
	"x_in": -4.0,
	"z_step_in": 1.2,
	"base_radius_in": 0.63,
	"game_system": "gf",
	"faction_folder": "alien_hives",
	"rules": ["Caster"],
}
const FOE := {
	"key": "foe",
	"player": 1,
	"name": "Foe",
	"models": 6,
	"quality": 4,
	"defense": 4,
	"tough": 1,
	"x_in": 8.0,
	"z_step_in": 1.3,
	"base_radius_in": 0.63,
	"game_system": "gf",
	"faction_folder": "alien_hives",
	"rules": [],
}
const STAFF := {"name": "Staff", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const BLOODTHIRST := {
	"name": "Infuse Bloodthirst",
	"threshold": 1,
	"range_in": 12,
	"target": {"side": "enemy", "count": 3, "kind": "unit"},
	"effect":
	{
		"kind": "debuff",
		"grants_rule": "Unpredictable Fighter",
		"duration": "once",
		"beneficiary": "attackers",
	},
}


class FakeNet:
	extends "res://scripts/network_manager.gd"
	var sent: Array = []
	var my_slot := 2

	func is_multiplayer_active() -> bool:
		return true

	func get_my_player_slot() -> int:
		return my_slot

	func _validate_rpc_ready(_context: String = "") -> bool:
		return true

	func slot_has_human_peer(_slot: int) -> bool:
		return false

	func send_command(type: String, payload: Variant = {}, target_peer: int = 0) -> bool:
		sent.append({"t": type, "p": payload, "to": target_peer})
		return true

	func broadcast_log_event(
		_category: int, _text: String, _ai: bool = false, _detail: String = ""
	) -> void:
		pass


var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Node
var _net: FakeNet


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_real_net = _main.network_manager
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	CoreActivation._env = 1
	CoreActivation._choice_on = {"interference": true}


func after_test() -> void:
	CoreActivation._choice_on = {}
	CoreActivation._env = -1
	if _main != null:
		CoreActivation.reset_all(_main)
		_main.network_manager = _real_net
		_main.solo_ai_slots = {}
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _session(peers: Dictionary) -> void:
	_net = auto_free(FakeNet.new())
	_net.army_manager = _main.opr_army_manager
	_net.peer_to_slot = peers
	_main.network_manager = _net
	_main.solo_ai_slots = {2: true}


func _card() -> PromptCard:
	for n in _main.get_children():
		if n is InterferenceDialog:
			for c in n.get_children():
				if c is PromptCard:
					return c
	return null


func _card_text(card: Node) -> String:
	var out: PackedStringArray = []
	if card is Label:
		out.append((card as Label).text)
	for c in card.get_children():
		var sub := _card_text(c)
		if not sub.is_empty():
			out.append(sub)
	return "\n".join(out)


func _log_lines(since: int) -> Array[String]:
	var out: Array[String] = []
	var entries: Array = _main.battle_log.entries()
	for i in range(since, entries.size()):
		out.append(str((entries[i] as Dictionary)["text"]))
	return out


func _until(cond: Callable, seconds := 20.0) -> void:
	var waited := 0.0
	while not cond.call() and waited < seconds:
		await get_tree().create_timer(0.05).timeout
		waited += 0.05


func _scenario(book_text: String) -> Dictionary:
	var caster := ParityTable._make_unit(_main, MYSTIC, STAFF)
	var helper := ParityTable._make_unit(_main, HELPER, STAFF)
	var foe := ParityTable._make_unit(_main, FOE, {})
	if not book_text.is_empty():
		_main.opr_army_manager.merge_player_spells(
			{2: [{"name": "Infuse Bloodthirst", "threshold": 1, "effect": book_text}]}
		)
	var pool_units: Array = [{"unit": helper, "tokens": 2}]
	var cast := {
		"caster": caster,
		"caster_unit": caster,
		"name": "Infuse Bloodthirst",
		"spell": BLOODTHIRST,
		"targets": [foe],
		"boost": 0,
		"interference": 0,
		"base_target": 4,
		"threshold": 1,
		"owner_label": "AI (Mystic)",
		"interference_open": true,
		"boost_sources": [],
		"interference_sources": [],
		"conduit": null,
		"conduit_shaken": [],
		"pools": [[1, pool_units]],
	}
	var report := {
		"action": AiDecision.Action.HOLD, "moved": false, "casts": [cast], "cast_door": true
	}
	caster.casts_current = 3
	helper.casts_current = 2
	var h := CoreActivation.capture(_main)
	caster.spend_caster_points(1)
	_main.seed_tray_rng(3)
	return {"caster": caster, "helper": helper, "foe": foe, "report": report, "h": h}


func _start(sc: Dictionary, out: Dictionary) -> void:
	var run := func() -> void:
		out["r"] = await CoreActivation.run_ai(
			_main, sc["caster"], sc["report"], null, int(sc["h"]), [], true
		)
	run.call()


func _finish(sc: Dictionary, out: Dictionary) -> void:
	await _until(func() -> bool: return out.has("r"))
	assert_bool(out.has("r")).override_failure_message("the activation never ended").is_true()
	_main.solo_controller._core_node_ready().release(int(sc["h"]))
	Harness._free_units(_main, [sc["caster"], sc["helper"], sc["foe"]])
	await E2EBoot.settle(get_tree())


func test_interference_dialog_shows_army_book_text_and_falls_back_to_name_only(
	timeout := 120000
) -> void:
	# With exact army-book text: shown verbatim before answering.
	var dlg: Node = InterferenceDialog.new()
	_main.add_child(dlg)
	var res := {}
	(
		(func() -> void:
			res["v"] = await dlg.ask(
				"Mystic", "Mind Vortex", "Foe", 4, 0, 2, "interfere", BOOK_EFFECT_DAMAGE
			))
		. call()
	)
	await _until(func() -> bool: return _card() != null)
	var card := _card()
	assert_object(card).is_not_null()
	var shown := _card_text(card)
	assert_str(shown).contains("Mystic is casting Mind Vortex at Foe.")
	assert_str(shown).contains(BOOK_EFFECT_DAMAGE)
	card.resolve(0)
	await _until(func() -> bool: return res.has("v"))
	await _runner.simulate_frames(2)

	# Missing text: falls back to spell name only (no empty line or hand-written short form).
	var dlg2: Node = InterferenceDialog.new()
	_main.add_child(dlg2)
	var res2 := {}
	(
		(func() -> void:
			res2["v"] = await dlg2.ask("Mystic", "Mind Vortex", "Foe", 4, 0, 2, "interfere", ""))
		. call()
	)
	await _until(func() -> bool: return _card() != null)
	var card2 := _card()
	assert_object(card2).is_not_null()
	var fallback := _card_text(card2)
	assert_str(fallback).contains("Mystic is casting Mind Vortex at Foe.\nSpell tokens")
	assert_str(fallback).not_contains("see the faction")
	card2.resolve(0)
	await _until(func() -> bool: return res2.has("v"))


func test_local_prompt_and_cast_log_show_book_text_before_spend_or_decline(
	timeout := 120000
) -> void:
	for spend in [1, 0]:
		_session({})
		_net.my_slot = 1  # local human owns slot 1
		SoloHarness.instant(_main, false)
		var sc := _scenario(BOOK_EFFECT_DEBUFF)
		var since: int = _main.battle_log.entries().size()
		var out := {}
		_start(sc, out)
		await _until(func() -> bool: return _card() != null or out.has("r"))

		var card := _card()
		(
			assert_object(card)
			. override_failure_message("interference dialog did not open (spend=%d)" % spend)
			. is_not_null()
		)

		# BEFORE spending or declining: both dialog AND cast battle-log line carry the exact book text.
		var dialog_text := _card_text(card)
		assert_str(dialog_text).contains(BOOK_EFFECT_DEBUFF)

		var log_before := "\n".join(_log_lines(since))
		assert_str(log_before).contains("Infuse Bloodthirst")
		assert_str(log_before).contains(BOOK_EFFECT_DEBUFF)
		assert_str(log_before).not_contains("Interference:")
		assert_str(log_before).not_contains(": cast roll")

		card.resolve(spend)
		await _until(func() -> bool: return out.has("r"))
		assert_bool(bool(out.get("r", false))).is_true()
		assert_int((sc["helper"] as GameUnit).casts_current).is_equal(2 - spend)
		await _finish(sc, out)


func test_remote_prompt_carries_book_text_over_rpc_and_displays_it(timeout := 120000) -> void:
	_session({GUEST_PEER: 1})
	SoloHarness.instant(_main, false)
	var sc := _scenario(BOOK_EFFECT_DEBUFF)
	var since: int = _main.battle_log.entries().size()
	var out := {}
	_start(sc, out)
	await _until(
		func() -> bool:
			return (
				not (
					_net
					. sent
					. filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll")
					. is_empty()
				)
				or out.has("r")
			)
	)
	var reqs := _net.sent.filter(
		func(f: Dictionary) -> bool:
			return (
				str(f["t"]) == "request_roll"
				and ((f["p"] as Dictionary).get("ask", {}) as Dictionary).has("choice")
			)
	)
	assert_int(reqs.size()).is_equal(1)

	# Host log already contains the army-book text BEFORE remote peer answers.
	var host_log := "\n".join(_log_lines(since))
	assert_str(host_log).contains(BOOK_EFFECT_DEBUFF)

	# Outgoing RPC carries the exact army-book text in ask.choice.ctx["effect_text"].
	var rq: Dictionary = reqs[0]["p"]
	var ctx: Dictionary = (rq["ask"]["choice"] as Dictionary)["ctx"]
	assert_str(str(ctx.get("effect_text", ""))).is_equal(BOOK_EFFECT_DEBUFF)

	# Simulate the remote owner's machine receiving the RPC even with NO local army-book text for slot 2.
	_net.sent.clear()
	_net.my_slot = 1
	(func() -> void: await _main.call("_rpc_request_roll", rq, 7)).call()
	await _until(func() -> bool: return _card() != null)
	var remote_card := _card()
	assert_object(remote_card).is_not_null()
	assert_str(_card_text(remote_card)).contains(BOOK_EFFECT_DEBUFF)
	remote_card.resolve(1)

	await _until(
		func() -> bool:
			return not (
				_net
				. sent
				. filter(func(f: Dictionary) -> bool: return str(f["t"]) == "roll_result")
				. is_empty()
			)
	)
	var replies := _net.sent.filter(
		func(f: Dictionary) -> bool: return str(f["t"]) == "roll_result"
	)
	_net.my_slot = 2
	_main.call(
		"_rpc_roll_result",
		int((replies[0]["p"] as Dictionary)["req"]),
		(replies[0]["p"] as Dictionary)["faces"]
	)
	await _until(func() -> bool: return out.has("r"))
	assert_bool(bool(out.get("r", false))).is_true()
	assert_int((sc["helper"] as GameUnit).casts_current).is_equal(1)
	await _finish(sc, out)


func test_missing_book_text_falls_back_to_name_only_in_dialog_and_log(timeout := 120000) -> void:
	_session({})
	_net.my_slot = 1
	SoloHarness.instant(_main, false)
	var sc := _scenario("")  # No army-book text loaded for player 2.
	var since: int = _main.battle_log.entries().size()
	var out := {}
	_start(sc, out)
	await _until(func() -> bool: return _card() != null or out.has("r"))

	var card := _card()
	assert_object(card).is_not_null()
	var dialog_text := _card_text(card)
	assert_str(dialog_text).contains("Mystic is casting Infuse Bloodthirst at Foe.\nSpell tokens")
	assert_str(dialog_text).not_contains("Unpredictable Fighter")
	assert_str(dialog_text).not_contains("grants ")

	var log_lines := _log_lines(since)
	var needs_line := ""
	for l in log_lines:
		if l.contains("Infuse Bloodthirst") and l.contains(" — needs "):
			needs_line = l
			break
	assert_str(needs_line).is_equal("Mystic casts Infuse Bloodthirst at Foe — needs 4+ (1 token)")

	card.resolve(0)
	await _finish(sc, out)
	assert_bool(bool(out.get("r", false))).is_true()
