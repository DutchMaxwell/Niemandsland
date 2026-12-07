extends GdUnitTestSuite
## one-core-cast DOOR (C5a/C5b, OD-C1 human half): the player's cast goes through the rules core on the activation's session at
## every human seat. The core throws the cast die and pays every token once (nothing is spent before it asks), the session's handle
## becomes the post-cast board while its transcript stays as it was, the cast's die commits the activation (Cancel goes), and a
## shot after the cast is the core's. A caster that moved before it cast keeps its move on the session board (the later intent
## still sees it). A cast the core refuses before any die spends nothing and leaves the activation open. A human foe is asked
## through the core's `interference:` choice (hotseat: the local dialog; online: the owner's peer; an empty seat: no interference).
## Real: the main scene, NmlCore, the session ("Activate"), `_run_human_cast`, the tray and the dialogs.
## Constructed: alien_hives units with real book spells, their positions and token counts.
## RED (on main): the table resolves the cast (no `human_casts`), the shot after it is refused (`cast_this_activation`), the
## caster's token is spent before the session sees it.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const SEER := {
	"key": "seer",
	"player": 1,
	"name": "Seer",
	"models": 1,
	"quality": 4,
	"defense": 4,
	"tough": 1,
	"x_in": 0.0,
	"z_step_in": 1.2,
	"base_radius_in": 0.63,
	"game_system": "gf",
	"faction_folder": "alien_hives",
	"rules": ["Caster"]
}
const FOE := {
	"key": "foe",
	"player": 2,
	"name": "Foe",
	"models": 6,
	"quality": 4,
	"defense": 4,
	"tough": 1,
	"x_in": 10.0,
	"z_step_in": 1.3,
	"base_radius_in": 0.63,
	"game_system": "gf",
	"faction_folder": "alien_hives",
	"rules": []
}
const WARDEN := {
	"key": "warden",
	"player": 2,
	"name": "Warden",
	"models": 1,
	"quality": 4,
	"defense": 4,
	"tough": 1,
	"x_in": 12.0,
	"z_step_in": 1.2,
	"base_radius_in": 0.63,
	"game_system": "gf",
	"faction_folder": "alien_hives",
	"rules": ["Caster"]
}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
const PSYCHIC_BLAST := {
	"name": "Psychic Blast",
	"threshold": 1,
	"range_in": 18,
	"target": {"side": "enemy", "count": 1, "kind": "unit"},
	"effect": {"kind": "damage", "hits": 6, "weapon_rules": ["AP(2)"]}
}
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
		"beneficiary": "attackers"
	}
}
const UNKNOWN_BOLT := {
	"name": "Unknown Bolt",
	"threshold": 1,
	"range_in": 18,
	"target": {"side": "enemy", "count": 1, "kind": "unit"},
	"effect": {"kind": "damage", "hits": 3, "weapon_rules": []}
}


## A real NetworkManager with only the transport swapped out; this machine sits in slot 1 (the caster's).
class FakeNet:
	extends "res://scripts/network_manager.gd"
	var sent: Array = []

	func is_multiplayer_active() -> bool:
		return true

	func get_my_player_slot() -> int:
		return 1

	func _validate_rpc_ready(_context: String = "") -> bool:
		return true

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
var _units: Array = []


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
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	CoreActivation._env = 1
	CoreActivation._cast_env = -1
	CoreActivation._hotseat_env = 1
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()


func after_test() -> void:
	CoreActivation._cast_env = -1
	CoreActivation._hotseat_env = -1
	if _main != null:
		CoreActivation.reset_all(_main)
		_main.network_manager = _real_net
		Harness._free_units(_main, _units)
	CoreActivation._env = -1
	_units.clear()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(spec: Dictionary, weapon: Dictionary = {}) -> GameUnit:
	var u := ParityTable._make_unit(_main, spec, weapon)
	for i in u.models.size():
		(u.models[i] as ModelInstance).node.set_meta(
			"network_id", 900 + int(spec["player"]) * 100 + _units.size() * 10 + i
		)
		(u.models[i] as ModelInstance).node.set_meta("model_instance", u.models[i])
	_units.append(u)
	return u


## The seer's Start with `cap` declared; `tokens` set before capture (1 = no boost dialog opens).
func _started(
	seer: GameUnit, cap: int = ObjectManager.MovementCap.ADVANCE, tokens := 1
) -> Dictionary:
	CoreActivation.last_target = null
	seer.casts_current = tokens
	(
		assert_bool(CoreActivation.open_session(_main, seer))
		. override_failure_message("no session")
		. is_true()
	)
	_main.object_manager.set_movement_cap(cap)
	return CoreActivation._sessions[seer.unit_id]


func _log_since(since: int) -> String:
	var text := ""
	var entries: Array = _main.battle_log.entries()
	for i in range(since, entries.size()):
		text += str((entries[i] as Dictionary)["text"]) + "\n"
	return text


func _until(cond: Callable, seconds := 20.0) -> void:
	var waited := 0.0
	while not cond.call() and waited < seconds:
		await get_tree().create_timer(0.05).timeout
		waited += 0.05


## Solo (AI seat 2): the core throws the cast die and the spell's saves, pays the token once, swaps the session board and keeps the
## session transcript; the die commits the activation. PLANT: the session keeps the pre-cast board (no swap) -> red.
func test_the_players_cast_is_resolved_by_the_core(timeout := 120000) -> void:
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	var s := _started(seer)
	var handle := int(s["handle"])
	var transcript: Array = (s["transcript"] as Array).duplicate(true)
	var before := CoreActivation.human_casts
	var since: int = _main.battle_log.entries().size()
	_main.seed_tray_rng(1)
	await SoloHarness.cast(_main, seer, PSYCHIC_BLAST, [foe])
	var log := _log_since(since)
	(
		assert_int(CoreActivation.human_casts)
		. override_failure_message("the core did not resolve the cast: %s" % log)
		. is_equal(before + 1)
	)
	(
		assert_int(seer.casts_current)
		. override_failure_message("the token is not paid exactly once")
		. is_equal(0)
	)
	(
		assert_int(int(s["handle"]))
		. override_failure_message("the session still holds the pre-cast board")
		. is_not_equal(handle)
	)
	(
		assert_array(s["transcript"])
		. override_failure_message("the cast rewrote the session transcript")
		. is_equal(transcript)
	)
	(
		assert_bool(bool(s["dice"]))
		. override_failure_message("the cast die did not commit the activation (Cancel stays)")
		. is_true()
	)
	assert_str(log).contains("Psychic Blast: cast roll")


## The boost: the dialog counts the caster's tokens left after the attempt and only names the payers; the core pays the attempt and
## the boost once (2 tokens -> 0) and the table names the boost. RED on main: the table spends (the core never sees the boost).
func test_the_boost_is_named_by_the_dialog_and_paid_by_the_core(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer, ObjectManager.MovementCap.ADVANCE, 2)
	var before := CoreActivation.human_casts
	var since: int = _main.battle_log.entries().size()
	_main.seed_tray_rng(1)
	var done := [false]
	var run := func() -> void:
		await SoloHarness.cast(_main, seer, BLOODTHIRST, [foe])
		done[0] = true
	run.call()
	await _until(func() -> bool: return _card("Boost your cast?") != null or done[0])
	var card := _card("Boost your cast?")
	(
		assert_object(card)
		. override_failure_message("no boost dialog: %s" % _log_since(since))
		. is_not_null()
	)
	if card != null:
		(
			assert_int(seer.casts_current)
			. override_failure_message(
				"the dialog does not count the tokens left after the attempt"
			)
			. is_equal(1)
		)
		card.resolve(1)
	await _until(func() -> bool: return done[0])
	assert_int(CoreActivation.human_casts).is_equal(before + 1)
	(
		assert_int(seer.casts_current)
		. override_failure_message("attempt + boost not paid exactly once")
		. is_equal(0)
	)
	assert_str(_log_since(since)).contains("Boost: Seer \u00d71 spends 1 token")
	assert_str(_log_since(since)).contains("+1 boost")


## A shot after the cast is the core's (the session board holds the spell's effect now). RED on main: refused, free roll.
func test_a_shot_after_the_cast_is_taken_by_the_core(timeout := 120000) -> void:
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer)
	_main.seed_tray_rng(2)
	await SoloHarness.cast(_main, seer, BLOODTHIRST, [foe])
	var taken: bool = await CoreActivation.human_shoot(_main, seer, foe)
	(
		assert_bool(taken)
		. override_failure_message("the shot after the cast was left to the table")
		. is_true()
	)
	(
		assert_bool(CoreActivation.last_target == foe)
		. override_failure_message("the core did not resolve the shot")
		. is_true()
	)


## A cast the core refuses before any die: one line and a toast with the reason, nothing spent, the board and Cancel untouched.
## PLANT: a table spend left in `_run_human_cast_core` before the core is asked -> the token is gone -> red.
func test_a_refused_cast_spends_nothing_and_keeps_the_activation_open(timeout := 120000) -> void:
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	var s := _started(seer)
	var handle := int(s["handle"])
	var since: int = _main.battle_log.entries().size()
	await SoloHarness.cast(_main, seer, UNKNOWN_BOLT, [foe])
	assert_int(seer.casts_current).is_equal(1)
	assert_int(int(s["handle"])).is_equal(handle)
	(
		assert_bool(bool(s["dice"]))
		. override_failure_message("a refused cast committed the activation")
		. is_false()
	)
	assert_str(_log_since(since)).contains("Seer cannot cast Unknown Bolt")
	assert_int(foe.get_alive_count()).is_equal(6)


## R-RULES F4-1: a caster that RUSHED, then cast, still rushed for the core: its shot is refused with the Rush sentence (the
## session board kept the start, so the intent sees the whole move). PLANT: drop the Rust `back_to_start` -> the shot is taken.
func test_a_moved_caster_keeps_its_move_after_the_cast(timeout := 120000) -> void:
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	var s := _started(seer, ObjectManager.MovementCap.RUSH)
	for m in seer.models:
		(m as ModelInstance).node.global_position += Vector3(4.0 * 0.0254, 0.0, 0.0)
	var placed: Dictionary = CoreActivation.place(
		_main, seer, CoreActivation.declared_mode(_main), {}
	)
	(
		assert_bool(bool(placed.get("ok", false)))
		. override_failure_message("the move was refused: %s" % placed)
		. is_true()
	)
	_main.seed_tray_rng(2)
	await SoloHarness.cast(_main, seer, BLOODTHIRST, [foe])
	(
		assert_bool(
			(s["transcript"] as Array).any(
				func(e: Dictionary) -> bool: return str(e["t"]) == "placed"
			)
		)
		. is_true()
	)
	var since: int = _main.battle_log.entries().size()
	var taken: bool = await CoreActivation.human_shoot(_main, seer, foe)
	assert_bool(taken).is_true()
	(
		assert_bool(CoreActivation.last_target == null)
		. override_failure_message("the core forgot the Rush: it fired")
		. is_true()
	)
	assert_str(_log_since(since)).contains("rushed this activation")


## Hotseat (no AI seat): the opposing player is asked by the core (`interference:0:<caster>:2`) on this screen's dialog; its answer
## is spent once by the core. A damage cast at a human defender probes the defender's wound allocation through the core.
## PLANT: the cast not `open` for a human foe slot -> the foe is never asked -> red.
func test_hotseat_the_foe_answers_the_cores_interference(timeout := 120000) -> void:
	_main.solo_ai_slots = {}
	SoloHarness.fresh_hotseat_turn(_main)
	SoloHarness.controller(_main)
	SoloHarness.turn_token(_main, 1)
	SoloHarness.instant(_main, false)
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	var warden := _unit(WARDEN)
	warden.casts_current = 2
	_started(seer)
	var probes := CoreActivation.cast_wound_probes(
		_main, [{"t": "cast", "seq": 0, "caster": seer.unit_id, "targets": [foe.unit_id]}]
	)
	assert_array(probes).contains(["wound_alloc:%s:%s:cast:0" % [seer.unit_id, foe.unit_id]])
	var since: int = _main.battle_log.entries().size()
	_main.seed_tray_rng(4)
	var done := [false]
	var run := func() -> void:
		await SoloHarness.cast(_main, seer, BLOODTHIRST, [foe])
		done[0] = true
	run.call()
	await _until(func() -> bool: return _card() != null or done[0])
	var card := _card()
	(
		assert_object(card)
		. override_failure_message("the foe was not asked: %s" % _log_since(since))
		. is_not_null()
	)
	if card != null:
		card.resolve(1)
	await _until(func() -> bool: return done[0])
	(
		assert_int(warden.casts_current)
		. override_failure_message("the answer was not spent once")
		. is_equal(1)
	)
	assert_str(_log_since(since)).contains("Interference: Warden ×1 spends 1 token")


## Online (no AI seat, the foe on a peer): the foe's slot is asked over the owner path; a foe whose seat dropped is no interference
## (the table's line), the cast resolves once and the foe's tokens stay.
func test_online_an_empty_foe_seat_is_no_interference(timeout := 120000) -> void:
	var net := FakeNet.new()
	auto_free(net)
	net.army_manager = _main.opr_army_manager
	net.peer_to_slot = {}  # the foe's peer dropped
	_main.network_manager = net
	_main.radial_menu_controller.network_manager = net
	_main.solo_ai_slots = {}
	SoloHarness.controller(_main)
	SoloHarness.turn_token(_main, 1)
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	var warden := _unit(WARDEN)
	warden.casts_current = 2
	_started(seer)
	var before := CoreActivation.human_casts
	var since: int = _main.battle_log.entries().size()
	_main.seed_tray_rng(4)
	await SoloHarness.cast(_main, seer, BLOODTHIRST, [foe])
	(
		assert_int(CoreActivation.human_casts)
		. override_failure_message("not resolved once: %s" % _log_since(since))
		. is_equal(before + 1)
	)
	assert_int(warden.casts_current).is_equal(2)
	assert_str(_log_since(since)).contains("seat is empty — no interference")


func _card(title := "Enemy spell!") -> PromptCard:
	for n in _main.get_children():
		if n is InterferenceDialog:
			for c in n.get_children():
				if c is PromptCard and (c as PromptCard).title == title:
					return c
	return null
