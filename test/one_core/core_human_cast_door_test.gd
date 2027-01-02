extends GdUnitTestSuite
## one-core-cast DOOR (C5a/C5b, OD-C1 human half): the player's cast goes through the rules core on the activation's session at
## every human seat. The core throws the cast die and pays every token once (nothing is spent before it asks), the session's handle
## becomes the post-cast board while its transcript stays as it was, the cast's die commits the activation (Cancel goes), and a
## shot after the cast is the core's. A caster that moved before it cast keeps its move on the session board (the later intent
## still sees it). A cast the core refuses before any die spends nothing and leaves the activation open. A human foe is asked
## through the core's `interference:` choice (hotseat: the local dialog; online: the owner's peer; an empty seat: no interference).
## Real: the main scene, NmlCore, the session ("Activate"), `_run_human_cast`, the tray and the dialogs.
## Constructed: alien_hives units with real book spells, their positions and token counts.
## RED (on main, before one-core-cast D5): the table resolved the cast (no `human_casts`), the shot after it was refused, the
## caster's token is spent before the session sees it.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const ShowFacade := preload("res://test/support/cast_show_facade.gd")
const ShotFacade := preload("res://test/support/shot_facade.gd")
const ReplacedTableFacade := preload("res://test/support/replaced_table_facade.gd")
const RollLog := preload("res://test/support/roll_log_facade.gd")
const OwnerResendHarness := preload("res://test/support/owner_resend_harness.gd")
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
	"threshold": 3,
	"range_in": 18,
	"target": {"side": "enemy", "count": 1, "kind": "unit"},
	"effect": {"kind": "damage", "hits": 6, "weapon_rules": ["AP(2)"]}
}
const BLOODTHIRST := {
	"name": "Infuse Bloodthirst",
	"threshold": 3,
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
const POWER_SURGE := {
	"name": "Power Surge",
	"threshold": 1,
	"range_in": 18,
	"needs_los": true,
	"target": {"side": "enemy", "count": 1, "kind": "model"},
	"effect": {"kind": "damage", "hits": 2, "weapon_rules": ["Hazardous"]}
}
const DEATH_BOLT := {
	"name": "Death Bolt",
	"threshold": 2,
	"range_in": 12,
	"needs_los": true,
	"target": {"side": "enemy", "count": 1, "kind": "unit"},
	"effect": {"kind": "damage", "hits": 4, "weapon_rules": ["AP(1)", "Pierce"]}
}
const RUNE_OF_SPITE := {
	"name": "Rune of Spite",
	"threshold": 1,
	"range_in": 18,
	"needs_los": true,
	"target": {"side": "enemy", "count": 1, "kind": "unit"},
	"effect": {"kind": "debuff", "modifier": {"advance_in": -2, "rush_in": -4}, "duration": "once"}
}
const GUEST_PEER := 42
const CAST_SEED_3_FAILS := 76  # cast=4 (passes 4+), saves=[6,6,6,4,4,5] -> 3 failed 6+ saves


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
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()


func after_test() -> void:
	if _main != null:
		CoreActivation.reset_all(_main)
		_main.network_manager = _real_net
		_main.radial_menu_controller.network_manager = _real_net
		Harness._free_units(_main, _units)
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


## The seer's Start with `cap` declared; `tokens` set before capture (3 = exact cost of 3-token alien_hives spells, no boost dialog).
func _started(
	seer: GameUnit, cap: int = ObjectManager.MovementCap.ADVANCE, tokens := 3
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
	assert_str(log).contains(" → casting attempt (4+)")


## Round 3 (R3-2): a lifecycle unit that only lacks its Start is NOT a hold: the door answers with the one sentence every
## door gives ("Activate <unit> first."), nothing is counted as held, no activation begins, no token is paid.
## RED before the fix: the cast also wrote "resolve the cast by hand" and counted a `held_cast`.
func test_a_cast_before_the_start_is_refused_with_one_line_and_is_no_hold(timeout := 120000) -> void:
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	seer.casts_current = 3
	var held_before := int((CoreActivation.legacy.get("held_cast", {}) as Dictionary).get("_all", 0))
	var casts_before := CoreActivation.human_casts
	var since: int = _main.battle_log.entries().size()
	await SoloHarness.cast(_main, seer, PSYCHIC_BLAST, [foe])
	var log := _log_since(since)
	assert_str(log).override_failure_message("no 'Activate first' line: %s" % log).contains("Activate Seer first.")
	assert_str(log).override_failure_message("a unit that only needs its Start was told to resolve by hand: %s" % log) \
		.not_contains("resolve the cast by hand")
	assert_int(log.split("\n", false).size()).override_failure_message("more than the one refusal line: %s" % log).is_equal(1)
	assert_int(int((CoreActivation.legacy.get("held_cast", {}) as Dictionary).get("_all", 0))) \
		.override_failure_message("a missing Start was counted as a held cast: %s" % log).is_equal(held_before)
	assert_int(CoreActivation.human_casts).override_failure_message("a cast was resolved without a session").is_equal(casts_before)
	assert_int(seer.casts_current).override_failure_message("the door spent a token without a session").is_equal(3)
	assert_bool(SoloHarness.activation_snapshot_taken(_main, seer)).override_failure_message("the refused cast began the activation").is_false()


## A spare token must not open the boost dialog before the caster starts.
func test_a_cast_before_start_with_a_spare_token_never_offers_a_boost(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	seer.casts_current = 4
	var held_before := int((CoreActivation.legacy.get("held_cast", {}) as Dictionary).get("_all", 0))
	var no_session_before := int((CoreActivation.legacy.get("held_cast", {}) as Dictionary).get("no_session", 0))
	var casts_before := CoreActivation.human_casts
	var since: int = _main.battle_log.entries().size()
	var done := [false]
	var run := func() -> void:
		await SoloHarness.cast(_main, seer, PSYCHIC_BLAST, [foe])
		done[0] = true
	run.call()
	await _until(func() -> bool: return _card("Boost your cast?") != null or done[0], 5.0)
	var card := _card("Boost your cast?")
	assert_object(card).override_failure_message("the boost dialog opened before Start").is_null()
	if card != null:
		card.resolve(0)
	await _until(func() -> bool: return done[0])
	var log := _log_since(since)
	assert_str(log).contains("Activate Seer first.")
	assert_int(log.split("\n", false).size()).override_failure_message("more than the one refusal line: %s" % log).is_equal(1)
	for word in ["Boost", "boost", "interferes"]:
		assert_str(log).override_failure_message("a spend line before the refusal: %s" % log).not_contains(word)
	assert_int(int((CoreActivation.legacy.get("held_cast", {}) as Dictionary).get("_all", 0))) \
		.override_failure_message("a missing Start was counted as a hold: %s" % log).is_equal(held_before)
	assert_int(int((CoreActivation.legacy.get("held_cast", {}) as Dictionary).get("no_session", 0))).is_equal(no_session_before)
	assert_bool(SoloHarness.activation_snapshot_taken(_main, seer)).override_failure_message("the refused cast began the activation").is_false()
	assert_int(CoreActivation.human_casts).override_failure_message("a cast was resolved before Start").is_equal(casts_before)
	assert_int(seer.casts_current).override_failure_message("a token was spent on a refused cast").is_equal(4)


## The boost: the dialog counts the caster's tokens left after the attempt and only names the payers; the core pays the attempt and
## the boost once (4 tokens -> 0) and the table names the boost. RED on main: the table spends (the core never sees the boost).
func test_the_boost_is_named_by_the_dialog_and_paid_by_the_core(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer, ObjectManager.MovementCap.ADVANCE, 4)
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
				"caster tokens must stay unmutated across the boost dialog await"
			)
			. is_equal(4)
		)
		(
			assert_int((card.get_parent() as InterferenceDialog)._pool)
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


## GF v3.6.1 p.2 Caster: a declined boost pays the attempt alone (4 -> 1); the core's price
## leaves the caster its spare token. PLANT: the caller drops the core's price -> the pool is 4.
func test_a_declined_boost_pays_only_the_attempt(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer, ObjectManager.MovementCap.ADVANCE, 4)
	var since: int = _main.battle_log.entries().size()
	_main.seed_tray_rng(1)
	var done := [false]
	var run := func() -> void:
		await SoloHarness.cast(_main, seer, BLOODTHIRST, [foe])
		done[0] = true
	run.call()
	await _until(func() -> bool: return _card("Boost your cast?") != null or done[0])
	var card := _card("Boost your cast?")
	assert_object(card).override_failure_message("no boost dialog").is_not_null()
	if card != null:
		assert_int((card.get_parent() as InterferenceDialog)._pool).is_equal(1)
		card.resolve(0)
	await _until(func() -> bool: return done[0])
	assert_int(seer.casts_current).override_failure_message("not the attempt alone").is_equal(1)
	assert_str(_log_since(since)).not_contains("Boost:")


## GF v3.6.1 p.2 Caster: one token short of the spell's value is refused by the core's price
## before any activation, die or spend. PLANT: the price accepts one short -> a die is thrown.
func test_one_token_short_is_refused_before_any_die(timeout := 120000) -> void:
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	var s := _started(seer, ObjectManager.MovementCap.ADVANCE, 2)
	var handle := int(s["handle"])
	var before := CoreActivation.human_casts
	var since: int = _main.battle_log.entries().size()
	await SoloHarness.cast(_main, seer, PSYCHIC_BLAST, [foe])
	assert_str(_log_since(since)).contains("Seer: not enough tokens for Psychic Blast")
	assert_int(CoreActivation.human_casts).is_equal(before)
	assert_int(seer.casts_current).is_equal(2)
	assert_int(int(s["handle"])).is_equal(handle)
	assert_bool(bool(s["dice"])).override_failure_message("a refused cast rolled").is_false()


## GF v3.6.1 p.2, Caster: a target picked during Cast roll must not start a Declaration
## on the board the cast is about to replace. Fire again on the resolved board.
func test_a_target_click_during_the_cast_roll_cannot_start_a_volley(timeout := 120000) -> void:
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer)
	_main.seed_tray_rng(2)
	var since: int = _main.battle_log.entries().size()
	var events := []
	_main.human_cast_resolved.connect(func(_u): events.append("cast"))
	_main.human_attack_resolved.connect(func(_u, _m): events.append("shot"))
	var stage: CombatStage = _main.combat_stage
	stage.force_for_tests = true
	SoloHarness.cast(_main, seer, BLOODTHIRST, [foe])
	var on_roll := func() -> bool: return int(stage._holding) != 0 and stage._phases.back().title == "Cast roll"
	await _until(func() -> bool: return on_roll.call() or not events.is_empty())
	assert_bool(int(stage._holding) != 0).is_true()
	if int(stage._holding) == 0:
		return
	assert_str(stage._phases.back().title).is_equal("Cast roll")
	SoloHarness.fire(_main, seer, foe)
	assert_str(stage._phases.back().title).is_equal("Cast roll")
	stage.skip()
	await _until(func() -> bool: return events.has("cast"))
	assert_array(events).contains_exactly(["cast"])
	assert_str(_log_since(since)).not_contains("unknown handle")
	assert_bool(CoreActivation.session_open(seer.unit_id)).is_true()
	stage.force_for_tests = false
	await SoloHarness.fire(_main, seer, foe)
	assert_array(events).contains_exactly(["cast", "shot"])
	assert_str(_log_since(since)).not_contains("unknown handle")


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
	var s := _started(seer, ObjectManager.MovementCap.ADVANCE, 1)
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
	assert_str(_log_since(since)).contains(" → casting attempt (5+)")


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


## Moved caster + Hazardous casualty: `human_cast` prunes removed indices from `s["transcript"]`'s `placed` entry so the later
## shot / End succeeds with no model-count mismatch; a wiped caster closes its session cleanly so End never soft-locks.
## PLANT: skip `_prune_cast_losses` in `human_cast` -> the later shot is refused ("placement does not match the unit's models").
func test_moved_hazardous_casualty_prunes_placed_and_keeps_activation_playable(
	timeout := 120000
) -> void:
	var haz_spec := SEER.merged(
		{"name": "Warlock", "models": 3, "faction_folder": "ratmen_clans"}, true
	)
	var seer := _unit(haz_spec, RIFLE.merged({"count": 3}, true))
	var foe := _unit(FOE)
	var s := _started(seer, ObjectManager.MovementCap.ADVANCE, 1)
	for m in seer.models:
		(m as ModelInstance).node.global_position += Vector3(3.0 * 0.0254, 0.0, 0.0)
	var placed: Dictionary = CoreActivation.place(
		_main, seer, CoreActivation.declared_mode(_main), {}
	)
	assert_bool(bool(placed.get("ok", false))).is_true()
	_main.seed_tray_rng(1)  # seed 1 passes Power Surge 4+ and rolls a Hazardous 1
	await SoloHarness.cast(_main, seer, POWER_SURGE, [foe])
	(
		assert_int(seer.get_alive_count())
		. override_failure_message(
			"expected 1 Hazardous casualty (alive=%d)" % seer.get_alive_count()
		)
		. is_equal(2)
	)
	var after_placed: Array = (s["transcript"] as Array).filter(
		func(e: Dictionary) -> bool: return str(e["t"]) == "placed"
	)
	assert_int(after_placed.size()).is_equal(1)
	(
		assert_int(((after_placed[0] as Dictionary)["positions"] as Array).size())
		. override_failure_message("placed entry was not pruned to match surviving models")
		. is_equal(seer.get_alive_count())
	)
	(
		assert_int(((after_placed[0] as Dictionary)["trails"] as Array).size())
		. override_failure_message("placed trails were not pruned to match surviving models")
		. is_equal(seer.get_alive_count())
	)
	var since: int = _main.battle_log.entries().size()
	var taken: bool = await CoreActivation.human_shoot(_main, seer, foe)
	assert_bool(taken).is_true()
	(
		assert_bool(CoreActivation.last_target == foe)
		. override_failure_message(
			"later shot after Hazardous loss was refused: %s" % _log_since(since)
		)
		. is_true()
	)
	# Wiped 1-model moved caster: session closes cleanly instead of trapping End open.
	var lone := _unit(
		SEER.merged({"name": "LoneWarlock", "models": 1, "faction_folder": "ratmen_clans"}, true),
		RIFLE
	)
	_started(lone, ObjectManager.MovementCap.ADVANCE, 1)
	for m in lone.models:
		(m as ModelInstance).node.global_position += Vector3(2.0 * 0.0254, 0.0, 0.0)
	(
		assert_bool(
			bool(
				CoreActivation.place(_main, lone, CoreActivation.declared_mode(_main), {}).get(
					"ok", false
				)
			)
		)
		. is_true()
	)
	_main.seed_tray_rng(1)
	await SoloHarness.cast(_main, lone, POWER_SURGE, [foe])
	(
		assert_int(lone.get_alive_count())
		. override_failure_message("lone caster did not die to Hazardous")
		. is_equal(0)
	)
	(
		assert_bool(CoreActivation._sessions.has(lone.unit_id))
		. override_failure_message("wiped caster left its session open")
		. is_false()
	)
	(
		assert_bool(await CoreActivation.end(_main, lone))
		. override_failure_message("End soft-locked on a wiped caster")
		. is_false()
	)


## Moved host + joined Caster Hero: `human_cast` appends living attached heroes' resting spots to its local `placed` input
## (`placed_chain_len`) without mutating `s["transcript"]`, so Pierce over half range measures from where the hero moved.
## PLANT: drop attached hero spots in `_cast_placed` -> hero casts from start 5" (under half range) -> no Pierce +1 AP line.
func test_moved_host_with_joined_caster_hero_measures_pierce_from_moved_spot(
	timeout := 120000
) -> void:
	var host := _unit(
		SEER.merged(
			{
				"name": "Boyz",
				"models": 3,
				"x_in": 5.0,
				"faction_folder": "orc_marauders",
				"rules": []
			},
			true
		),
		RIFLE.merged({"count": 3}, true)
	)
	var hero := _unit(
		SEER.merged(
			{
				"name": "Shaman",
				"models": 1,
				"x_in": 5.0,
				"faction_folder": "orc_marauders",
				"rules": ["Hero", "Caster(2)"]
			},
			true
		)
	)
	hero.unit_properties["attached_to"] = host
	host.unit_properties["attached_heroes"] = [hero]
	hero.casts_current = 2
	var foe := _unit(FOE)
	var s := _started(host, ObjectManager.MovementCap.ADVANCE, 0)
	# Move host + joined hero from 5" back to 0" (edge gap ~8.74" > 6" = over half of Death Bolt's 12" range).
	for u in [host, hero]:
		for m in (u as GameUnit).models:
			(m as ModelInstance).node.global_position += Vector3(-5.0 * 0.0254, 0.0, 0.0)
	var placed: Dictionary = CoreActivation.place(
		_main, host, CoreActivation.declared_mode(_main), {}
	)
	assert_bool(bool(placed.get("ok", false))).override_failure_message(str(placed)).is_true()
	var drops := func() -> Array:
		return (s["transcript"] as Array).filter(func(e: Dictionary) -> bool: return str(e["t"]) == "placed")
	var dropped := str(drops.call())
	var since: int = _main.battle_log.entries().size()
	_main.seed_tray_rng(1)
	await SoloHarness.cast(_main, host, DEATH_BOLT, [foe], hero)
	var log := _log_since(since)
	(
		assert_str(log)
		. override_failure_message(
			"Pierce over half range did not measure from the joined hero's moved spot: %s" % log
		)
		. contains("Pierce +1 AP (over half range)")
	)
	(
		assert_str(str(drops.call()))
		. override_failure_message("human_cast mutated the drop in s['transcript']")
		. is_equal(dropped)
	)
	# the drop carries the joined Hero's model after the unit's
	assert_int(len(drops.call()[0]["positions"])).is_equal(host.get_alive_count() + hero.get_alive_count())
	var shot_taken: bool = await CoreActivation.human_shoot(_main, host, foe)
	assert_bool(shot_taken).is_true()
	assert_bool(CoreActivation.last_target == foe).is_true()


## Rules-must-log: a Spell Accumulator battery boosting a core-resolved player cast emits its lend line.
## The core writes it (`say_lends`). PLANT: remove its call for the boost payers in `tray_cast` -> red.
func test_spell_accumulator_boost_logs_lend_line(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	var seer := _unit(
		SEER.merged(
			{"game_system": "aof", "faction_folder": "dwarves", "rules": ["Caster(1)"]}, true
		),
		RIFLE
	)
	var battery := _unit(
		SEER.merged(
			{
				"name": "Battery",
				"x_in": 6.0,
				"game_system": "aof",
				"faction_folder": "dwarves",
				"rules": ["Spell Accumulator(2)"]
			},
			true
		)
	)
	battery.casts_current = 2
	var foe := _unit(FOE.merged({"game_system": "aof", "faction_folder": "dwarves"}, true))
	_started(seer, ObjectManager.MovementCap.ADVANCE, 1)
	var since: int = _main.battle_log.entries().size()
	_main.seed_tray_rng(1)
	var done := [false]
	var run := func() -> void:
		await SoloHarness.cast(_main, seer, RUNE_OF_SPITE, [foe])
		done[0] = true
	run.call()
	await _until(func() -> bool: return _card("Boost your cast?") != null or done[0])
	var card := _card("Boost your cast?")
	assert_object(card).override_failure_message("no boost dialog").is_not_null()
	if card != null:
		card.resolve(1)
	await _until(func() -> bool: return done[0])
	var log := _log_since(since)
	assert_int(battery.casts_current).is_equal(1)
	assert_int(seer.casts_current).is_equal(0)
	(
		assert_str(log)
		. override_failure_message("missing Spell Accumulator lend line: %s" % log)
		. contains("Spell Accumulator: Battery lends 1 token(s) to Seer")
	)
	assert_int(log.count("Spell Accumulator: ")).override_failure_message("said twice: %s" % log).is_equal(1)


## Rules-must-log: a hotseat human foe with tokens out of 18" reach keeps `open = true` so the core emits the no-interference line.
## PLANT: set `interference_open` only when a pool is non-empty -> no "no interference" line -> red.
func test_hotseat_out_of_reach_foe_logs_no_interference(timeout := 120000) -> void:
	_main.solo_ai_slots = {}
	SoloHarness.fresh_hotseat_turn(_main)
	SoloHarness.controller(_main)
	SoloHarness.turn_token(_main, 1)
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	var warden := _unit(WARDEN.merged({"x_in": 30.0}, true))
	warden.casts_current = 2
	_started(seer)
	var since: int = _main.battle_log.entries().size()
	_main.seed_tray_rng(4)
	await SoloHarness.cast(_main, seer, BLOODTHIRST, [foe])
	var log := _log_since(since)
	assert_int(warden.casts_current).is_equal(2)
	assert_str(log).override_failure_message("missing out-of-reach foe line: %s" % log).contains(
		"Infuse Bloodthirst: no caster of P2 "
	)
	assert_str(log).contains("— no interference")


func _wounds(u: GameUnit) -> Array:
	return u.get_alive_models().map(func(m: ModelInstance) -> int: return m.wounds_current)


func _requests(net: FakeNet) -> Array:
	return net.sent.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll")


func _seed_rolling(min_face: int) -> int:
	var rng := RandomNumberGenerator.new()
	for s in range(1, 200):
		rng.seed = s
		if rng.randi_range(1, 6) >= min_face:
			return s
	return 1


func _seed_rolling_below(max_excl: int) -> int:
	var rng := RandomNumberGenerator.new()
	for s in range(1, 200):
		rng.seed = s
		if rng.randi_range(1, 6) < max_excl:
			return s
	return 1


func _move_and_drop(u: GameUnit, dx_in: float) -> void:
	var delta := Vector3(dx_in * 0.0254, 0.0, 0.0)
	var moves: Array = []
	var chain: Array = [u] + (u.get_attached_heroes() if u.has_method("get_attached_heroes") else [])
	for member in chain:
		for m in (member as GameUnit).get_alive_models():
			(m as ModelInstance).node.global_position += delta
			moves.append({"node": (m as ModelInstance).node, "inches": absf(dx_in)})
	var placed: Dictionary = CoreActivation.place(
		_main, u, CoreActivation.declared_mode(_main), {}
	)
	(
		assert_bool(bool(placed.get("ok", false)))
		. override_failure_message("place refused for %s: %s" % [u.get_name(), str(placed)])
		. is_true()
	)
	await SoloHarness.drop(_main, moves)


func _session_pos0(s: Dictionary, uid: String) -> Vector3:
	var core: Object = (_main.solo_controller as SoloController)._core_node_ready()
	var plain: Dictionary = core.plain_of(int(s["handle"]))
	var unit_plain: Dictionary = (plain.get("units", {}) as Dictionary).get(uid, {})
	var positions: Array = unit_plain.get("positions", [])
	assert_int(positions.size()).is_greater(0)
	if positions.is_empty():
		return Vector3.ZERO
	var p: Variant = positions[0]
	if p is Array and (p as Array).size() >= 3:
		return Vector3(float(p[0]), float(p[1]), float(p[2]))
	return p as Vector3


## Hotseat damage cast at a Tough(3) human defender: the core opens `wound_alloc:<caster>:<target>:cast:0`, the local defender
## clicks slot 2 twice and slot 1 once, and those exact wounds land (not the core's automatic slot-0 kill).
func test_hotseat_damage_cast_opens_local_wound_alloc_and_lands_pick(timeout := 120000) -> void:
	_main.solo_ai_slots = {}
	SoloHarness.fresh_hotseat_turn(_main)
	SoloHarness.controller(_main)
	SoloHarness.turn_token(_main, 1)
	SoloHarness.instant(_main, true)
	var seer := _unit(SEER, RIFLE)
	var wall := _unit(FOE.merged({"name": "Wall", "models": 3, "tough": 3}, true))
	_started(seer)
	_main.seed_tray_rng(CAST_SEED_3_FAILS)
	var rolls := [0]
	var on_roll := func(_total: int) -> void:
		rolls[0] += 1
		if rolls[0] == 2:
			SoloHarness.instant(_main, false)
	_main.dice_roller_control.roll_finnished.connect(on_roll)
	var clicks := [2, 2, 2, -1]   # p.15 Tough: finish slot 2 before the next Tough model
	var timer := Timer.new()
	timer.wait_time = 0.05
	_main.add_child(timer)
	timer.timeout.connect(
		func() -> void:
			if clicks.is_empty():
				return
			if SoloHarness.wound_pick(_main, wall, int(clicks[0])):
				clicks.pop_front()
				if clicks.is_empty():
					SoloHarness.instant(_main, true)
	)
	timer.start()
	var before := CoreActivation.human_casts
	await SoloHarness.cast(_main, seer, PSYCHIC_BLAST, [wall])
	if _main.dice_roller_control.roll_finnished.is_connected(on_roll):
		_main.dice_roller_control.roll_finnished.disconnect(on_roll)
	timer.stop()
	timer.queue_free()
	assert_int(CoreActivation.human_casts).is_equal(before + 1)
	(
		assert_array(_wounds(wall))
		. override_failure_message(
			"local wound_alloc pick did not land on Tough(3) defender: %s" % str(_wounds(wall))
		)
		. is_equal([3, 3])
	)
	assert_bool((wall.models[2] as ModelInstance).is_alive).override_failure_message("the picked slot 2 must die, not the automatic slot 0").is_false()


## Online connected peer: remote peer 42 answers BOTH `interference:0:<caster>:2` and `wound_alloc:<caster>:<target>:cast:0`
## over `request_roll` / `_rpc_roll_result`; a stale second reply is ignored and the chosen wounds land once.
func test_online_connected_peer_answers_interference_and_cast_wound_alloc(
	timeout := 120000
) -> void:
	var net := FakeNet.new()
	auto_free(net)
	net.army_manager = _main.opr_army_manager
	net.peer_to_slot = {1: 1, GUEST_PEER: 2}
	_main.network_manager = net
	_main.radial_menu_controller.network_manager = net
	_main.solo_ai_slots = {}
	SoloHarness.controller(_main)
	SoloHarness.turn_token(_main, 1)
	var seer := _unit(SEER, RIFLE)
	var wall := _unit(FOE.merged({"name": "Wall", "models": 3, "tough": 3}, true))
	var warden := _unit(WARDEN)
	warden.casts_current = 2
	_started(seer)
	_main.seed_tray_rng(_seed_rolling(5))  # passes 5+ even after 1 remote interference token
	var done := [false]
	var run := func() -> void:
		await SoloHarness.cast(_main, seer, PSYCHIC_BLAST, [wall])
		done[0] = true
	run.call()
	var answered := {}
	var seen_choices: Array = []
	await _until(
		func() -> bool:
			for f in _requests(net):
				var p: Dictionary = f["p"]
				var req := int(p["req"])
				if answered.has(req):
					continue
				answered[req] = true
				var ask: Dictionary = p.get("ask", {})
				if ask.has("choice"):
					var cid := str((ask["choice"] as Dictionary)["id"])
					seen_choices.append(cid)
					if cid.begins_with("interference:"):
						SoloHarness.owner_roll_result(_main, req, ["1"])
					elif cid.begins_with("wound_alloc:"):
						SoloHarness.owner_roll_result(_main, req, ["slot:2,slot:2,slot:2"])   # p.15 Tough: finish slot 2
						SoloHarness.owner_roll_result(_main, req, ["slot:0,slot:0,slot:0"])
				else:
					SoloHarness.owner_roll_result(_main, req, [1, 1, 1, 6, 6, 6])
			return done[0]
	)
	assert_bool(done[0]).override_failure_message("online cast did not finish").is_true()
	(
		assert_int(warden.casts_current)
		. override_failure_message("remote interference not spent once")
		. is_equal(1)
	)
	assert_array(seen_choices).contains(
		[
			"interference:0:%s:2" % seer.unit_id,
			"wound_alloc:%s:%s:cast:0" % [seer.unit_id, wall.unit_id]
		]
	)
	(
		assert_int(
			(
				seen_choices
				. filter(func(id: String) -> bool: return id.begins_with("wound_alloc:"))
				. size()
			)
		)
		. is_equal(1)
	)
	(
		assert_array(_wounds(wall))
		. override_failure_message("remote wound_alloc pick did not land: %s" % str(_wounds(wall)))
		. is_equal([3, 3])
	)
	assert_bool((wall.models[2] as ModelInstance).is_alive).override_failure_message("the picked slot 2 must die, not the automatic slot 0").is_false()


## Online peer drop mid-choice: while awaiting remote `wound_alloc:<caster>:<target>:cast:0`, peer 42 drops
## (`release_owner_waiters`); the choice is asked once, the core's automatic pick stands, and no double landing occurs.
func test_online_peer_drop_mid_cast_wound_alloc_falls_back_to_auto_once(timeout := 120000) -> void:
	var net := FakeNet.new()
	auto_free(net)
	net.army_manager = _main.opr_army_manager
	net.peer_to_slot = {1: 1, GUEST_PEER: 2}
	_main.network_manager = net
	_main.radial_menu_controller.network_manager = net
	_main.solo_ai_slots = {}
	SoloHarness.controller(_main)
	SoloHarness.turn_token(_main, 1)
	var seer := _unit(SEER, RIFLE)
	var wall := _unit(FOE.merged({"name": "Wall", "models": 3, "tough": 3}, true))
	_started(seer)
	var before := CoreActivation.human_casts
	_main.seed_tray_rng(CAST_SEED_3_FAILS)
	var done := [false]
	var run := func() -> void:
		await SoloHarness.cast(_main, seer, PSYCHIC_BLAST, [wall])
		done[0] = true
	run.call()
	var answered := {}
	var alloc_asks := [0]
	await _until(
		func() -> bool:
			for f in _requests(net):
				var p: Dictionary = f["p"]
				var req := int(p["req"])
				if answered.has(req):
					continue
				answered[req] = true
				var ask: Dictionary = p.get("ask", {})
				if ask.has("choice"):
					var cid := str((ask["choice"] as Dictionary)["id"])
					if cid.begins_with("wound_alloc:"):
						alloc_asks[0] += 1
						net.peer_to_slot = {1: 1}
						SoloHarness.release_owner_waiters(_main, GUEST_PEER)
				else:
					SoloHarness.owner_roll_result(_main, req, [1, 1, 1, 6, 6, 6])
			return done[0]
	)
	assert_bool(done[0]).override_failure_message("cast hung after peer drop").is_true()
	assert_int(CoreActivation.human_casts).is_equal(before + 1)
	(
		assert_int(alloc_asks[0])
		. override_failure_message("wound_alloc must be asked exactly once")
		. is_equal(1)
	)
	(
		assert_array(_wounds(wall))
		. override_failure_message(
			"automatic fallback pick did not stand cleanly after peer drop: %s" % str(_wounds(wall))
		)
		. is_equal([3, 3])
	)


## Moving, casting and ending across two rounds preserves the live table's `moved_round` and `act_moved_round`
## throughout both a succeeding cast and a failed cast roll, without losing the pre-move start position on the
## session handle for final path accounting. Also covers a moved host + joined Caster Hero chain.
func test_moved_cast_and_end_across_two_rounds_preserves_live_move_round(
	timeout := 120000
) -> void:
	var seer := _unit(SEER, RIFLE)
	var seer_fail := _unit(SEER.merged({"key": "seer_fail", "name": "SeerFail"}, true), RIFLE)
	for m in seer_fail.models:
		(m as ModelInstance).node.global_position += Vector3(0.0, 0.0, 4.0 * 0.0254)
	var host := _unit(
		SEER.merged({"key": "host", "name": "Host", "models": 2, "rules": []}, true),
		RIFLE.merged({"count": 2}, true)
	)
	var hero := _unit(
		SEER.merged({"key": "hero", "name": "JoinedSeer", "rules": ["Hero", "Caster"]}, true),
		RIFLE
	)
	for m in host.models:
		(m as ModelInstance).node.global_position += Vector3(0.0, 0.0, -4.0 * 0.0254)
	for m in hero.models:
		(m as ModelInstance).node.global_position += Vector3(0.0, 0.0, -5.5 * 0.0254)
	hero.unit_properties["attached_to"] = host
	host.unit_properties["attached_heroes"] = [hero]
	var foe := _unit(FOE.merged({"models": 10}, true))

	var splits_before := CoreActivation.stamp_splits

	# Round 1: move and End for each caster (0 tokens so no neighbor opens a boost prompt later).
	for u in [seer, seer_fail, host]:
		_started(u, ObjectManager.MovementCap.ADVANCE, 0)
		await _move_and_drop(u, 3.0)
		assert_bool(await CoreActivation.end(_main, u)).is_false()
		CoreActivation.close_session(_main, u.unit_id)
	hero.casts_current = 0
	for u in [seer, seer_fail, host, hero]:
		assert_int(int((u as GameUnit).unit_properties.get("moved_round", -1))).is_equal(1)
		assert_int(int((u as GameUnit).unit_properties.get("act_moved_round", -1))).is_equal(1)
	(
		assert_int(CoreActivation.stamp_splits)
		. override_failure_message("round 1 move + End produced stamp splits")
		. is_equal(splits_before)
	)

	# Round 2: advance round and reset activations.
	_main.opr_army_manager.current_round = 2
	for u in [seer, seer_fail, host, hero]:
		(u as GameUnit).is_activated = false

	# Case A: Round 2 move -> succeeding cast -> End.
	var start_a := (seer.models[0] as ModelInstance).node.global_position
	var s_a := _started(seer, ObjectManager.MovementCap.ADVANCE, 3)
	await _move_and_drop(seer, 3.0)
	assert_int(int(seer.unit_properties.get("moved_round", -1))).is_equal(2)
	assert_int(int(seer.unit_properties.get("act_moved_round", -1))).is_equal(2)
	_main.seed_tray_rng(_seed_rolling(4))
	await SoloHarness.cast(_main, seer, PSYCHIC_BLAST, [foe])
	assert_int(seer.casts_current).override_failure_message("cast did not spend 3 tokens").is_equal(0)
	(
		assert_int(CoreActivation.stamp_splits)
		. override_failure_message("succeeding cast after move reported a stamp split")
		. is_equal(splits_before)
	)
	(
		assert_int(int(seer.unit_properties.get("moved_round", -1)))
		. override_failure_message("moved_round was overwritten after succeeding cast")
		. is_equal(2)
	)
	(
		assert_int(int(seer.unit_properties.get("act_moved_round", -1)))
		. override_failure_message("act_moved_round was overwritten after succeeding cast")
		. is_equal(2)
	)
	var core_pos_a := _session_pos0(s_a, seer.unit_id)
	(
		assert_float(
			Vector2(core_pos_a.x, core_pos_a.z).distance_to(Vector2(start_a.x, start_a.z))
		)
		. override_failure_message("post-cast session handle lost the original start position")
		. is_less(0.001)
	)
	# Final path accounting still measures from original start: +4" more (+7" total > 6" Advance) is refused.
	(seer.models[0] as ModelInstance).node.global_position += Vector3(4.0 * 0.0254, 0.0, 0.0)
	var over_band: Dictionary = CoreActivation.place(
		_main, seer, ObjectManager.MovementCap.ADVANCE, {}
	)
	(
		assert_bool(bool(over_band.get("ok", false)))
		. override_failure_message(
			"post-cast over-band move was not refused against original start: %s" % str(over_band)
		)
		. is_false()
	)
	(seer.models[0] as ModelInstance).node.global_position -= Vector3(4.0 * 0.0254, 0.0, 0.0)
	assert_bool(await CoreActivation.end(_main, seer)).is_false()
	CoreActivation.close_session(_main, seer.unit_id)
	(
		assert_int(CoreActivation.stamp_splits)
		. override_failure_message("End after succeeding cast reported a stamp split")
		. is_equal(splits_before)
	)
	assert_int(int(seer.unit_properties.get("moved_round", -1))).is_equal(2)
	assert_int(int(seer.unit_properties.get("act_moved_round", -1))).is_equal(2)
	assert_int(seer.casts_current).is_equal(0)

	# Case B: Round 2 move -> FAILED cast roll -> End.
	var start_b := (seer_fail.models[0] as ModelInstance).node.global_position
	var s_b := _started(seer_fail, ObjectManager.MovementCap.ADVANCE, 3)
	await _move_and_drop(seer_fail, 3.0)
	assert_int(int(seer_fail.unit_properties.get("moved_round", -1))).is_equal(2)
	assert_int(int(seer_fail.unit_properties.get("act_moved_round", -1))).is_equal(2)
	var since_b: int = _main.battle_log.entries().size()
	_main.seed_tray_rng(_seed_rolling_below(4))
	await SoloHarness.cast(_main, seer_fail, PSYCHIC_BLAST, [foe])
	var log_b := _log_since(since_b)
	assert_str(log_b).override_failure_message("expected failed cast roll: %s" % log_b).contains(
		"— FAILED"
	)
	assert_int(seer_fail.casts_current).override_failure_message("failed cast did not spend 3 tokens").is_equal(0)
	(
		assert_int(CoreActivation.stamp_splits)
		. override_failure_message("failed cast after move reported a stamp split")
		. is_equal(splits_before)
	)
	(
		assert_int(int(seer_fail.unit_properties.get("moved_round", -1)))
		. override_failure_message("moved_round was overwritten after failed cast")
		. is_equal(2)
	)
	(
		assert_int(int(seer_fail.unit_properties.get("act_moved_round", -1)))
		. override_failure_message("act_moved_round was overwritten after failed cast")
		. is_equal(2)
	)
	var core_pos_b := _session_pos0(s_b, seer_fail.unit_id)
	(
		assert_float(
			Vector2(core_pos_b.x, core_pos_b.z).distance_to(Vector2(start_b.x, start_b.z))
		)
		. override_failure_message("post-failed-cast session handle lost original start position")
		. is_less(0.001)
	)
	assert_bool(await CoreActivation.end(_main, seer_fail)).is_false()
	CoreActivation.close_session(_main, seer_fail.unit_id)
	(
		assert_int(CoreActivation.stamp_splits)
		. override_failure_message("End after failed cast reported a stamp split")
		. is_equal(splits_before)
	)
	assert_int(int(seer_fail.unit_properties.get("moved_round", -1))).is_equal(2)
	assert_int(int(seer_fail.unit_properties.get("act_moved_round", -1))).is_equal(2)
	assert_int(seer_fail.casts_current).is_equal(0)

	# Case C: Round 2 moved host + joined Caster Hero -> hero casts -> End.
	hero.casts_current = 3
	var s_c := _started(host, ObjectManager.MovementCap.ADVANCE, 0)
	var start_c := (host.models[0] as ModelInstance).node.global_position
	await _move_and_drop(host, 3.0)
	_main.seed_tray_rng(_seed_rolling(4))
	await SoloHarness.cast(_main, host, BLOODTHIRST, [foe], hero)
	assert_int(hero.casts_current).is_equal(0)
	(
		assert_int(CoreActivation.stamp_splits)
		. override_failure_message("joined hero cast after move reported a stamp split")
		. is_equal(splits_before)
	)
	for u in [host, hero]:
		assert_int(int((u as GameUnit).unit_properties.get("moved_round", -1))).is_equal(2)
		assert_int(int((u as GameUnit).unit_properties.get("act_moved_round", -1))).is_equal(2)
	var core_pos_c := _session_pos0(s_c, host.unit_id)
	assert_float(
		Vector2(core_pos_c.x, core_pos_c.z).distance_to(Vector2(start_c.x, start_c.z))
	).is_less(0.001)
	assert_bool(await CoreActivation.end(_main, host)).is_false()
	CoreActivation.close_session(_main, host.unit_id)
	(
		assert_int(CoreActivation.stamp_splits)
		. override_failure_message("End after joined hero cast reported a stamp split")
		. is_equal(splits_before)
	)
	for u in [host, hero]:
		assert_int(int((u as GameUnit).unit_properties.get("moved_round", -1))).is_equal(2)
		assert_int(int((u as GameUnit).unit_properties.get("act_moved_round", -1))).is_equal(2)


## The `moved_round` split check is NOT silenced: a genuine mismatch on a stationary cast (no placement)
## or at End (when the table holds a stale stamp after a moved activation) still increments `stamp_splits`.
func test_moved_round_mismatch_still_reports_on_stationary_cast_and_at_end(
	timeout := 120000
) -> void:
	var seer := _unit(SEER, RIFLE)
	var seer_end := _unit(SEER.merged({"key": "seer_end", "name": "SeerEnd"}, true), RIFLE)
	for m in seer_end.models:
		(m as ModelInstance).node.global_position += Vector3(0.0, 0.0, 4.0 * 0.0254)
	var foe := _unit(FOE.merged({"models": 10}, true))
	for u in [seer, seer_end]:
		(u as GameUnit).unit_properties["moved_round"] = 1
		(u as GameUnit).unit_properties["act_moved_round"] = 1
	_main.opr_army_manager.current_round = 2

	# Stationary cast (no placement): tampering table moved_round to 2 must still trigger a split.
	var splits := CoreActivation.stamp_splits
	_started(seer, ObjectManager.MovementCap.ADVANCE, 3)
	seer.unit_properties["moved_round"] = 2
	_main.seed_tray_rng(_seed_rolling(4))
	await SoloHarness.cast(_main, seer, BLOODTHIRST, [foe])
	(
		assert_int(CoreActivation.stamp_splits - splits)
		. override_failure_message("stationary cast silently ignored a genuine moved_round mismatch")
		. is_equal(1)
	)
	CoreActivation.close_session(_main, seer.unit_id)

	# Moved cast without table drop stamp: End still catches table=1 vs core=2.
	splits = CoreActivation.stamp_splits
	_started(seer_end, ObjectManager.MovementCap.ADVANCE, 3)
	(seer_end.models[0] as ModelInstance).node.global_position += Vector3(3.0 * 0.0254, 0.0, 0.0)
	var placed: Dictionary = CoreActivation.place(
		_main, seer_end, CoreActivation.declared_mode(_main), {}
	)
	assert_bool(bool(placed.get("ok", false))).is_true()
	_main.seed_tray_rng(_seed_rolling(4))
	await SoloHarness.cast(_main, seer_end, BLOODTHIRST, [foe])
	assert_int(CoreActivation.stamp_splits - splits).is_equal(0)
	assert_bool(await CoreActivation.end(_main, seer_end)).is_false()
	(
		assert_int(CoreActivation.stamp_splits - splits)
		. override_failure_message("End silently ignored a stale table moved_round after move")
		. is_equal(1)
	)
	CoreActivation.close_session(_main, seer_end.unit_id)


func _card(title := "Enemy spell!") -> PromptCard:
	for n in _main.get_children():
		if n is InterferenceDialog:
			for c in n.get_children():
				if c is PromptCard and (c as PromptCard).title == title:
					return c
	return null


func _prompt_card(title: String) -> PromptCard:
	for n in _main.get_children():
		if n is PromptCard and not n.is_queued_for_deletion() and (n as PromptCard).title == title:
			return n
	return null

const POW := {"name": "Pow!", "threshold": 3, "range_in": 18, "needs_los": true,
	"target": {"side": "enemy", "count": 1, "kind": "unit"},
	"effect": {"kind": "damage", "hits": 6, "weapon_rules": ["Hazardous"]}}


## The guest's transport that records the sends in order: a unit property and a model's wounds.
class OrderNet:
	extends FakeNet
	var calls: Array = []

	func broadcast_unit_property(_gu: GameUnit, key: String, value: Variant) -> void:
		calls.append({"kind": "property", "key": key, "value": value})

	func broadcast_model_wounds(model: ModelInstance) -> void:
		calls.append({"kind": "wounds", "wounds": model.wounds_current})


## The first seed whose tray dice open with a passed cast (4+), six Hazardous dice with exactly one 1, and six saves on 6+ all
## passed (Pow! has AP 4, so only a natural 6 saves): the target loses nobody, no Morale die splits the closing reply.
func _seed_pow_hazard() -> int:
	var rng := RandomNumberGenerator.new()
	for s in range(1, 500000):
		rng.seed = s
		if rng.randi_range(1, 6) < 4:
			continue
		var ones := 0
		for i in 6:
			if rng.randi_range(1, 6) == 1:
				ones += 1
		if ones != 1:
			continue
		var ok := true
		for i in 6:
			if rng.randi_range(1, 6) < 6:
				ok = false
				break
		if ok:
			return s
	return 0


## A guest's lone caster takes its first wound (Hazardous) in the reply that closes the cast: the host's lost-link morale debt
## names the strength BEFORE the wound and is sent before the wound itself.
func test_a_guests_wound_in_the_closing_reply_owes_the_morale_before_the_wound(timeout := 120000) -> void:
	var net := OrderNet.new()
	auto_free(net)
	net.army_manager = _main.opr_army_manager
	_main.network_manager = net
	_main.radial_menu_controller.network_manager = net
	var caster := _unit(SEER.merged({"name": "Warlock", "tough": 3, "faction_folder": "goblin_reclaimers"}, true), RIFLE)
	(caster.models[0] as ModelInstance).wounds_current = 2
	var foe := _unit(FOE)
	_started(caster, ObjectManager.MovementCap.OFF, 3)
	var seed := _seed_pow_hazard()
	assert_int(seed).override_failure_message("no seed rolls the fixture's dice").is_greater(0)
	_main.seed_tray_rng(seed)
	await SoloHarness.cast(_main, caster, POW, [foe])
	var why := "seed %d: wounds %d, calls %s" % [seed, (caster.models[0] as ModelInstance).wounds_current, str(net.calls)]
	assert_int((caster.models[0] as ModelInstance).wounds_current).override_failure_message("fixture, one Hazardous wound lands:\n" + why).is_equal(1)
	var owe_i := -1
	var wound_i := -1
	for i in net.calls.size():
		var c: Dictionary = net.calls[i]
		if str(c.get("kind", "")) == "property" and str(c.get("key", "")) == "morale_owed" and c.get("value") is Array:
			owe_i = i
		elif str(c.get("kind", "")) == "wounds" and int(c.get("wounds", -1)) == 1 and wound_i < 0:
			wound_i = i
	assert_int(owe_i).override_failure_message("no morale_owed send:\n" + why).is_greater_equal(0)
	assert_int(wound_i).override_failure_message("no wound send:\n" + why).is_greater_equal(0)
	if owe_i >= 0:
		assert_array(net.calls[owe_i]["value"]).override_failure_message("the debt names the pre-wound strength:\n" + why).is_equal([1, 1, 2, 1])
	if owe_i >= 0 and wound_i >= 0:
		assert_bool(owe_i < wound_i).override_failure_message("the debt is sent before the wound:\n" + why).is_true()


## Starts the human cast without awaiting it here; `done[0]` turns true when the cast has ended.
func _cast_in_background(seer: GameUnit, foe: GameUnit, done: Array) -> void:
	await SoloHarness.cast(_main, seer, PSYCHIC_BLAST, [foe])
	done[0] = true


## Polls until the action toast shows a text containing `text`.
func _until_toast(text: String, seconds := 15.0) -> bool:
	var waited := 0.0
	while waited < seconds:
		if ShowFacade.toast_showing(_main) and ShowFacade.toast_text(_main).contains(text):
			return true
		await get_tree().create_timer(0.01).timeout
		waited += 0.01
	return false


## Polls until the background cast has ended and collects every toast text shown on the way.
func _toasts_until_done(done: Array, seconds := 20.0) -> Array:
	var seen: Array = []
	var waited := 0.0
	while not done[0] and waited < seconds:
		if ShowFacade.toast_showing(_main):
			var t := ShowFacade.toast_text(_main)
			if not seen.has(t):
				seen.append(t)
		await get_tree().create_timer(0.01).timeout
		waited += 0.01
	if ShowFacade.toast_showing(_main):
		var last := ShowFacade.toast_text(_main)
		if not seen.has(last):
			seen.append(last)
	return seen


## Lays the faces of the next throws down (throw 1 = the cast die, throw 2 = the spell's saves): off the batch the tray's
## physics roll would otherwise be random. `throws_faces` = one face list per throw.
func _lay_throws(throws_faces: Array) -> void:
	var tray: DiceTray = _main.dice_roller_control
	var laying := [false]
	var throws := [0]
	tray.roll_started.connect(func() -> void:
		if laying[0]:
			return
		throws[0] += 1
		await get_tree().process_frame
		if is_instance_valid(tray):
			var faces: Array = throws_faces[mini(throws[0], throws_faces.size()) - 1]
			laying[0] = true
			RollLog.lay(_main, faces)
			laying[0] = false)


## Another table is loaded mid-show, as the Split test does: the core's sessions close, `_tables` goes up, the old units leave.
func _load_replacement_table(units: Array) -> void:
	CoreActivation.reset_all(_main)
	for u in units:
		_main.opr_army_manager.game_units.erase((u as GameUnit).unit_id)


## A table loaded while the human spell's announcement is being shown (stage off, fast pace). Nothing of that
## spell may reach the new table: no cast die asked, no spell toast, and its rings and line leave with the load.
## Without the cure the hold ends on the new table, the cast die is rolled there, the announce toast stays up to 6 s and the
## rings + line stay in `_solo_live_announce_human` until the next human announce.
func test_a_table_loaded_during_the_cast_announce_hold_leaves_no_die_no_toast_and_no_rings(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)   # the pace holds run (fast scale): the stage is off, as on the table
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer)
	_lay_throws([[4], [6, 6, 6, 3, 3, 3]])
	var done := [false]
	var run := func() -> void:
		await _cast_in_background(seer, foe, done)
	run.call()
	var announced: bool = await _until_toast("Seer casts Psychic Blast at Foe")
	(
		assert_bool(announced)
		. override_failure_message("the cast never showed its announcement")
		. is_true()
	)
	var nodes: Array = ShowFacade.human_announce(_main).duplicate()
	(
		assert_int(nodes.size())
		. override_failure_message("the announcement left no rings and line on the table")
		. is_equal(3)
	)
	var at_load: String = ShowFacade.toast_text(_main) if ShowFacade.toast_showing(_main) else ""
	_load_replacement_table([seer, foe])
	var seen: Array = await _toasts_until_done(done)
	await get_tree().process_frame
	await get_tree().process_frame   # the sweep's queue_free is flushed at the end of its frame
	(
		assert_bool(done[0])
		. override_failure_message("the cast did not end after the load")
		. is_true()
	)
	for n in nodes:
		(
			assert_bool(is_instance_valid(n))
			. override_failure_message("a ring or the line of the old spell's announcement is still on the new table")
			. is_false()
		)
	(
		assert_array(ShowFacade.human_announce(_main))
		. override_failure_message("the announce sweep list still holds the old spell's nodes")
		. is_empty()
	)
	seen.erase(at_load)
	(
		assert_array(seen)
		. override_failure_message("a spell toast showed on the new table after the load: %s" % str(seen))
		. is_empty()
	)
	(
		assert_bool(ShowFacade.toast_showing(_main))
		. override_failure_message("the old spell's toast is still on the new table: %s" % ShowFacade.toast_text(_main))
		. is_false()
	)
	(
		assert_int(ShowFacade.dice_shown(_main))
		. override_failure_message("the cast die was rolled on the new table")
		. is_equal(0)
	)


## A table loaded while the human damage spell's loss toast is being held (stage off, fast pace). The old spell
## must not show its next toast ("resolves") on the new table and its rings + line leave with the load.
## Without the cure, after the hold `_cast_finish` still shows "Seer resolves Psychic Blast" on the replacement table.
func test_a_table_loaded_during_the_loss_toast_hold_leaves_no_resolves_toast_on_the_new_table(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer)
	_lay_throws([[4], [6, 6, 6, 3, 3, 3]])
	var done := [false]
	var run := func() -> void:
		await _cast_in_background(seer, foe, done)
	run.call()
	var loss: bool = await _until_toast("loses")
	(
		assert_bool(loss)
		. override_failure_message("the cast never showed its loss toast")
		. is_true()
	)
	var at_load: String = ShowFacade.toast_text(_main) if ShowFacade.toast_showing(_main) else ""
	_load_replacement_table([seer, foe])
	var seen: Array = await _toasts_until_done(done)
	(
		assert_bool(done[0])
		. override_failure_message("the cast did not end after the load")
		. is_true()
	)
	seen.erase(at_load)
	(
		assert_array(seen)
		. override_failure_message("the old spell showed a toast on the new table after the load: %s" % str(seen))
		. is_empty()
	)
	(
		assert_bool(ShowFacade.toast_showing(_main))
		. override_failure_message("the old spell's toast is still on the new table: %s" % ShowFacade.toast_text(_main))
		. is_false()
	)


## The human cast's Cast card is paused, the table is cleared through the HUD's own Clear Table, the
## same unit id casts again on the new table and a new notice is shown; then the old card is advanced. Nothing of the old
## cast stays at the clear (rings, line, toast, card) and its late return hides neither the new notice nor the new cast's
## casting flag.
## Without the cure the clear leaves the rings, line, toast and paused card; advancing the old card force-hides the new
## notice and the old cast's return clears the new cast's casting flag.
func test_a_paused_cast_card_cleared_then_advanced_leaves_a_new_notice_and_the_new_casts_flag(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 60.0
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer)
	_lay_throws([[4], [6, 6, 6, 6, 6, 6], [4], [6, 6, 6, 6, 6, 6]])
	var done := [false]
	var run := func() -> void:
		await _cast_in_background(seer, foe, done)
	run.call()
	(
		assert_bool(await _until_toast("Seer casts Psychic Blast at Foe"))
		. override_failure_message("the cast never showed its announcement")
		. is_true()
	)
	await _until(func() -> bool: return ShowFacade.stage_holding(_main))
	(
		assert_bool(ShowFacade.stage_holding(_main))
		. override_failure_message("the cast's Cast card never held")
		. is_true()
	)
	ShowFacade.stage_pause(_main)
	var nodes: Array = ShowFacade.human_announce(_main).duplicate()
	await ReplacedTableFacade.clear_table(_main)
	await get_tree().process_frame
	await get_tree().process_frame
	for n in nodes:
		(
			assert_bool(is_instance_valid(n))
			. override_failure_message("a ring or the line of the old spell's announcement is still on the cleared table")
			. is_false()
		)
	(
		assert_bool(ShowFacade.toast_showing(_main))
		. override_failure_message("the old spell's toast is still on the cleared table: %s" % ShowFacade.toast_text(_main))
		. is_false()
	)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	GraphicsSettings.combat_stage_hold_s = 60.0
	var seer2 := _unit(SEER, RIFLE)
	var foe2 := _unit(FOE)
	_started(seer2)
	var done2 := [false]
	var seen: Array = []
	var watch := func() -> void:
		if seen.is_empty():
			seen.append([ShowFacade.toast_showing(_main) and ShowFacade.toast_text(_main) == "New table notice",
				not (CoreActivation._sessions.get(seer2.unit_id, {}).get("casting", {}) as Dictionary).is_empty()])
	_main.dice_roller_control.roll_started.connect(watch)
	var run2 := func() -> void:
		await _cast_in_background(seer2, foe2, done2)
	run2.call()
	(
		assert_bool(await _until_toast("Seer casts Psychic Blast at Foe"))
		. override_failure_message("the new cast never showed its announcement")
		. is_true()
	)
	await _until(func() -> bool: return ShowFacade.stage_holding(_main))
	ShowFacade.notice(_main, "New table notice")
	ShowFacade.stage_skip(_main)   # the old card goes on
	GraphicsSettings.combat_stage_hold_s = 0.0
	if ShowFacade.stage_paused(_main):
		ShowFacade.stage_pause(_main)   # an old pause must not hold the new cast's cards
	await _toasts_until_done(done2)
	await get_tree().process_frame
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false
	(
		assert_bool(done2[0])
		. override_failure_message("the new cast did not end")
		. is_true()
	)
	(
		assert_array(seen)
		. override_failure_message("the old cast's return hid the new notice or cleared the new cast's flag: %s" % str(seen))
		. is_equal([[true, true]])
	)


## A paused Cast card, Combat Stage switched off, Clear Table: the old card goes and its wait
## ends, whatever the setting says now.
## Without the cure `_solo_stage_abort` only aborts while the stage is active, so the paused card stays and its wait survives.
func test_a_paused_cast_card_goes_at_the_clear_even_with_the_stage_switched_off(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 60.0
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer)
	_lay_throws([[4], [6, 6, 6, 6, 6, 6]])
	var done := [false]
	var run := func() -> void:
		await _cast_in_background(seer, foe, done)
	run.call()
	(
		assert_bool(await _until_toast("Seer casts Psychic Blast at Foe"))
		. override_failure_message("the cast never showed its announcement")
		.is_true()
	)
	await _until(func() -> bool: return ShowFacade.stage_holding(_main))
	ShowFacade.stage_pause(_main)
	var was_on := GraphicsSettings.show_combat_stage
	GraphicsSettings.show_combat_stage = false
	await ReplacedTableFacade.clear_table(_main)
	await get_tree().process_frame
	await get_tree().process_frame
	GraphicsSettings.show_combat_stage = was_on
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false
	(
		assert_bool(ShowFacade.stage_showing(_main))
		. override_failure_message("the paused Cast card of the old table is still on screen after Clear Table")
		.is_false()
	)
	await _until(func() -> bool: return done[0], 1.0)
	(
		assert_bool(done[0])
		. override_failure_message("the old cast's wait behind the paused card survived Clear Table")
		.is_true()
	)
	ShowFacade.stage_skip(_main)   # a red run: release the surviving paused wait
	await get_tree().process_frame
	await get_tree().process_frame


## The old cast's wait is ended by the clear, a new cast starts in the same frame and its Cast
## card is held; the old return comes late: the new card stays, still collects its lines and is not faded.
## Without the cure the new phase overwrites the abort's advance bit, so the old wait survives the clear and its late return
## ends the new card.
func test_a_late_return_of_the_cleared_cast_leaves_the_new_card_and_its_lines(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 60.0
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer)
	_lay_throws([[4], [6, 6, 6, 6, 6, 6]])
	var done := [false]
	var run := func() -> void:
		await _cast_in_background(seer, foe, done)
	run.call()
	(
		assert_bool(await _until_toast("Seer casts Psychic Blast at Foe"))
		. override_failure_message("the cast never showed its announcement")
		.is_true()
	)
	await _until(func() -> bool: return ShowFacade.stage_holding(_main))
	await ReplacedTableFacade.clear_table(_main)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	var seer2 := _unit(SEER, RIFLE)
	var foe2 := _unit(FOE)
	_started(seer2)
	var done2 := [false]
	var run2 := func() -> void:
		await _cast_in_background(seer2, foe2, done2)
	run2.call()
	(
		assert_bool(await _until_toast("Seer casts Psychic Blast at Foe"))
		. override_failure_message("the new cast never showed its announcement")
		.is_true()
	)
	await _until(func() -> bool: return ShowFacade.stage_holding(_main) and ShowFacade.stage_collecting(_main))
	await _until(func() -> bool: return done[0], 1.0)
	(
		assert_bool(done[0])
		. override_failure_message("the old cast's wait survived the clear")
		.is_true()
	)
	(
		assert_bool(ShowFacade.stage_holding(_main))
		. override_failure_message("the old cast's late return ended the new cast's Cast card")
		.is_true()
	)
	(
		assert_bool(ShowFacade.stage_fading(_main))
		. override_failure_message("the old cast's late return faded the new cast's card")
		.is_false()
	)
	ShowFacade.line(_main, "Probe line for the new card")
	(
		assert_bool(ShowFacade.stage_pending(_main).has("Probe line for the new card"))
		. override_failure_message("the old cast's late return stopped the stage collecting the new cast's lines: %s"
			% str(ShowFacade.stage_pending(_main)))
		.is_true()
	)
	ShowFacade.stage_skip(_main)
	GraphicsSettings.combat_stage_hold_s = 0.0
	await _toasts_until_done(done2)
	await get_tree().process_frame
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false
	(
		assert_bool(done2[0])
		. override_failure_message("the new cast did not end")
		.is_true()
	)


## Through a real file load: a paused Cast card, Combat Stage switched off, the table loaded
## from a save: the old card goes and its wait ends; the loaded table's cast holds its own card and collects its lines.
## Without the cure the abort is skipped while the stage is off, so the paused card stays through the load and its wait
## survives.
func test_a_real_file_load_with_the_stage_switched_off_ends_the_paused_cast_card(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 60.0
	var path := "user://cast_show_572_round3.nml"
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	for u in [seer, foe]:   # only models that stand as spawned ones do are saved
		for m in (u as GameUnit).models:
			(m as ModelInstance).node.reparent(_main.object_manager)
			(m as ModelInstance).node.add_to_group("selectable")
			(m as ModelInstance).node.add_to_group("opr_unit")
	_started(seer)
	assert_int(_main.save_manager.save_game(path)).is_equal(OK)
	_lay_throws([[4], [6, 6, 6, 6, 6, 6]])
	var done := [false]
	var run := func() -> void:
		await _cast_in_background(seer, foe, done)
	run.call()
	(
		assert_bool(await _until_toast("Seer casts Psychic Blast at Foe"))
		. override_failure_message("the cast never showed its announcement")
		.is_true()
	)
	await _until(func() -> bool: return ShowFacade.stage_holding(_main))
	ShowFacade.stage_pause(_main)
	var was_on := GraphicsSettings.show_combat_stage
	GraphicsSettings.show_combat_stage = false
	await SoloHarness.load_file(_main, path)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	await get_tree().process_frame
	await get_tree().process_frame
	(
		assert_bool(ShowFacade.stage_showing(_main))
		. override_failure_message("the paused Cast card of the old table is still on screen after the load")
		.is_false()
	)
	await _until(func() -> bool: return done[0], 1.0)
	(
		assert_bool(done[0])
		. override_failure_message("the old cast's wait behind the paused card survived the load")
		.is_true()
	)
	GraphicsSettings.show_combat_stage = was_on
	var loaded: Array = _main.opr_army_manager.get_all_game_units()
	var seer2: GameUnit = loaded.filter(func(u: GameUnit) -> bool: return u.get_name() == "Seer")[0]
	var foe2: GameUnit = loaded.filter(func(u: GameUnit) -> bool: return u.get_name() == "Foe")[0]
	_units.append(seer2)
	_units.append(foe2)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_started(seer2)
	var done2 := [false]
	var run2 := func() -> void:
		await _cast_in_background(seer2, foe2, done2)
	run2.call()
	(
		assert_bool(await _until_toast("Seer casts Psychic Blast at Foe"))
		. override_failure_message("the loaded table's cast never showed its announcement")
		.is_true()
	)
	await _until(func() -> bool: return ShowFacade.stage_holding(_main) and ShowFacade.stage_collecting(_main))
	ShowFacade.line(_main, "Probe line on the loaded table")
	(
		assert_bool(ShowFacade.stage_pending(_main).has("Probe line on the loaded table"))
		. override_failure_message("the loaded table's card collects no lines: %s" % str(ShowFacade.stage_pending(_main)))
		.is_true()
	)
	ShowFacade.stage_skip(_main)
	GraphicsSettings.combat_stage_hold_s = 0.0
	await _toasts_until_done(done2)
	await get_tree().process_frame
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false
	(
		assert_bool(done2[0])
		. override_failure_message("the loaded table's cast did not end")
		.is_true()
	)


## An ordinary cast: a Cast card up, Combat Stage switched off, the card advanced and
## the cast die failed; the stage switched back on during the failure message: the old card goes and collecting stops.
## Without the cure the inert Cast roll phase returns 0 and overwrites the cast's stage number, so its own end is refused
## and the card stays on screen.
func test_a_failed_cast_with_the_stage_switched_off_and_on_again_goes_and_stops_collecting(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 60.0
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer)
	_lay_throws([[1]])   # the cast die fails (Psychic Blast needs 3+)
	var done := [false]
	var run := func() -> void:
		await _cast_in_background(seer, foe, done)
	run.call()
	(
		assert_bool(await _until_toast("Seer casts Psychic Blast at Foe"))
		. override_failure_message("the cast never showed its announcement")
		.is_true()
	)
	await _until(func() -> bool: return ShowFacade.stage_holding(_main))
	var was_on := GraphicsSettings.show_combat_stage
	GraphicsSettings.show_combat_stage = false
	ShowFacade.stage_skip(_main)
	(
		assert_bool(await _until_toast("fails to cast"))
		. override_failure_message("the failed cast never showed its failure message")
		.is_true()
	)
	GraphicsSettings.show_combat_stage = true
	GraphicsSettings.combat_stage_hold_s = 0.0
	await _until(func() -> bool: return done[0], 5.0)
	(
		assert_bool(done[0])
		. override_failure_message("the failed cast did not end")
		.is_true()
	)
	(
		assert_bool(ShowFacade.stage_collecting(_main))
		. override_failure_message("the failed cast left the stage collecting lines")
		.is_false()
	)
	await _until(func() -> bool: return not ShowFacade.stage_showing(_main), 3.0)
	(
		assert_bool(ShowFacade.stage_showing(_main))
		. override_failure_message("the Cast card of the failed cast is still on screen")
		.is_false()
	)
	GraphicsSettings.show_combat_stage = was_on
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false


## The old cast's card is held, the table is cleared and a new cast starts in the same frame; the
## new card is held, then paused and advanced in the SAME frame: the old wait is over too, and the new cast finishes once
## the pause is lifted.
## Without the cure the skip writes the new card's number into the one release number, so the old wait (an older number,
## behind the pause) stays held.
func test_a_paused_and_advanced_new_card_also_ends_the_cleared_cast(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 60.0
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer)
	_lay_throws([[4], [6, 6, 6, 6, 6, 6]])
	var done := [false]
	var run := func() -> void:
		await _cast_in_background(seer, foe, done)
	run.call()
	(
		assert_bool(await _until_toast("Seer casts Psychic Blast at Foe"))
		. override_failure_message("the cast never showed its announcement")
		.is_true()
	)
	await _until(func() -> bool: return ShowFacade.stage_holding(_main))
	await ReplacedTableFacade.clear_table(_main)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	var seer2 := _unit(SEER, RIFLE)
	var foe2 := _unit(FOE)
	_started(seer2)
	var done2 := [false]
	var run2 := func() -> void:
		await _cast_in_background(seer2, foe2, done2)
	run2.call()
	(
		assert_bool(await _until_toast("Seer casts Psychic Blast at Foe"))
		. override_failure_message("the new cast never showed its announcement")
		.is_true()
	)
	await _until(func() -> bool: return ShowFacade.stage_holding(_main) and ShowFacade.stage_collecting(_main))
	ShowFacade.stage_pause(_main)
	ShowFacade.stage_skip(_main)
	await _until(func() -> bool: return done[0], 1.0)
	(
		assert_bool(done[0])
		. override_failure_message("the cleared cast's wait survived the paused and advanced new card")
		.is_true()
	)
	ShowFacade.stage_pause(_main)
	GraphicsSettings.combat_stage_hold_s = 0.0
	await _toasts_until_done(done2)
	await get_tree().process_frame
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false
	(
		assert_bool(done2[0])
		. override_failure_message("the new cast did not end")
		.is_true()
	)


## A cast that never had a phase card (no lines collected) still closes the stage's collection when
## its own end comes, whatever the setting says by then.
## Without the cure the end is skipped while the stage is switched off, so collecting stays on.
func test_a_cast_with_no_lines_stops_collecting_at_its_end_with_the_stage_off(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 0.0
	var was_on := GraphicsSettings.show_combat_stage
	GraphicsSettings.show_combat_stage = true
	var run: int = ShowFacade.stage_begin(_main, "Seer casts Psychic Blast at Foe")
	(
		assert_bool(ShowFacade.stage_collecting(_main))
		. override_failure_message("the stage did not open its collection window at the begin")
		.is_true()
	)
	await ShowFacade.stage_phase(_main, "Cast")   # no lines were collected: no card, no wait
	(
		assert_bool(ShowFacade.stage_holding(_main))
		. override_failure_message("an empty phase held the stage")
		.is_false()
	)
	GraphicsSettings.show_combat_stage = false
	ShowFacade.stage_end(_main, run)
	(
		assert_bool(ShowFacade.stage_collecting(_main))
		. override_failure_message("the cast's own end did not stop collecting while the stage is switched off")
		.is_false()
	)
	GraphicsSettings.show_combat_stage = was_on
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false


## A guest at its own cast whose host link breaks while the Cast card is held: the cast stops there. No cast die is
## thrown, nothing of the cast is applied to the read-only copy, its show and card are gone, and the copy only looks at the table.
## Without the cure the held card lets the cast go on: the cast die and the saves are thrown on the guest's tray and the
## spell lands on the copy.
func test_a_guests_cast_ends_when_the_host_link_breaks(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 60.0
	var net := FakeNet.new()
	auto_free(net)
	net.army_manager = _main.opr_army_manager
	net.is_host = false
	net.table_number.take_over(["guest room", 0])
	_main.network_manager = net
	_main.radial_menu_controller.network_manager = net
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer)
	_lay_throws([[4], [1, 1, 1, 1, 1, 1]])
	var rolls := [0]
	_main.dice_roller_control.roll_started.connect(func() -> void: rolls[0] += 1)
	var done := [false]
	var run := func() -> void:
		await _cast_in_background(seer, foe, done)
	run.call()
	(
		assert_bool(await _until_toast("Seer casts Psychic Blast at Foe"))
		. override_failure_message("the cast never showed its announcement")
		.is_true()
	)
	await _until(func() -> bool: return ShowFacade.stage_holding(_main))
	assert_int(rolls[0]).override_failure_message("fixture: a die fell before the link broke").is_equal(0)
	ReplacedTableFacade.host_pauses(_main)
	(
		assert_bool(not _main.only_to_look_at().is_empty())
		. override_failure_message("fixture: the copy does not wait for its host")
		.is_true()
	)
	await get_tree().process_frame
	await get_tree().process_frame
	if ShowFacade.stage_holding(_main):
		ShowFacade.stage_skip(_main)   # the old code lets the held card go on into the cast die
	await _until(func() -> bool: return done[0], 8.0)
	await get_tree().process_frame
	var where := "rolls %d, foe alive %d, toast %s" % [rolls[0], foe.get_alive_count(),
		ShowFacade.toast_text(_main) if ShowFacade.toast_showing(_main) else "(none)"]
	(
		assert_bool(done[0])
		. override_failure_message("the guest's cast did not end after the link broke: " + where)
		.is_true()
	)
	assert_int(rolls[0]).override_failure_message("a die was thrown for the cast on the copy: " + where).is_equal(0)
	assert_int(foe.get_alive_count()).override_failure_message("the cast landed on the copy: " + where).is_equal(6)
	(
		assert_bool(ShowFacade.toast_showing(_main))
		. override_failure_message("the cast's toast is still shown on the copy: " + where)
		.is_false()
	)
	(
		assert_bool(ShowFacade.stage_showing(_main))
		. override_failure_message("the cast's stage card is still shown on the copy: " + where)
		.is_false()
	)
	assert_bool(ShowFacade.stage_collecting(_main)).override_failure_message("the stage still collects lines: " + where).is_false()
	assert_array(ShowFacade.human_announce(_main)).override_failure_message("the cast's announce stayed on the copy: " + where).is_empty()
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false


## A guest whose server link is gone while its cast die is still in the air: the cast ends with nothing of it applied.
## No save die is thrown, the foe stays unwounded, no toast and no stage card stay, and one battle-log line says the cast
## ended because the host is gone (not that the table was replaced).
## Without the cure the coroutine goes on: the spell's saves roll on the copy and the cast lands on it.
func test_a_guests_cast_ends_when_the_server_is_gone_with_a_die_in_the_air(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 60.0
	_real_net.is_host = false
	_real_net.table_number.take_over(["guest room", 1])
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer)
	var since: int = _main.battle_log.entries().size()
	var rolls := [0]
	_main.dice_roller_control.roll_started.connect(func() -> void:
		rolls[0] += 1
		if rolls[0] == 1:
			ReplacedTableFacade.server_gone(_main))   # the cast die is in the air when the link is over
	var done := [false]
	var run := func() -> void:
		await _cast_in_background(seer, foe, done)
	run.call()
	(
		assert_bool(await _until_toast("Seer casts Psychic Blast at Foe"))
		. override_failure_message("the cast never showed its announcement")
		.is_true()
	)
	await _until(func() -> bool: return ShowFacade.stage_holding(_main))
	assert_int(rolls[0]).override_failure_message("fixture: a die fell before the Cast card was passed").is_equal(0)
	ShowFacade.stage_skip(_main)   # the Cast card goes on: the cast die is thrown
	await _until(func() -> bool: return rolls[0] == 1, 5.0)
	assert_int(rolls[0]).override_failure_message("fixture: the cast die was never thrown").is_equal(1)
	await _until(func() -> bool: return done[0], 8.0)
	await get_tree().process_frame
	await get_tree().process_frame
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false
	var log := _log_since(since)
	var where := "rolls %d, foe alive %d, toast %s, log %s" % [rolls[0], foe.get_alive_count(),
		ShowFacade.toast_text(_main) if ShowFacade.toast_showing(_main) else "(none)", log]
	(
		assert_bool(done[0])
		. override_failure_message("the guest's cast did not end after the server was gone: " + where)
		.is_true()
	)
	assert_int(rolls[0]).override_failure_message("a die was thrown for the cast on the copy: " + where).is_equal(1)
	assert_int(foe.get_alive_count()).override_failure_message("the cast landed on the copy: " + where).is_equal(6)
	(
		assert_bool(ShowFacade.toast_showing(_main))
		. override_failure_message("the cast's toast is still shown on the copy: " + where)
		.is_false()
	)
	(
		assert_bool(ShowFacade.stage_showing(_main))
		. override_failure_message("the cast's stage card is still shown on the copy: " + where)
		.is_false()
	)
	assert_array(ShowFacade.human_announce(_main)).override_failure_message("the cast's announce stayed on the copy: " + where).is_empty()
	assert_str(log).override_failure_message("no line says the cast ended because the host is gone: " + where).contains("host is gone")
	(
		assert_str(log)
		. override_failure_message("the cut was reported as a replaced table: " + where)
		.not_contains("table was replaced")
	)


## Control: at the host's own table a guest dropping while the host's cast shows leaves the cast alone. It goes on to its
## end, pays its token once and lands on the foe, and nothing says the host is gone.
func test_a_hosts_cast_goes_on_when_a_guest_drops(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 60.0
	_main.solo_ai_slots = {}
	SoloHarness.controller(_main)
	SoloHarness.turn_token(_main, 1)
	_real_net.is_host = true
	_real_net.table_number.open_room()
	_real_net.peer_to_slot = {1: 1, 2: 2}
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer)
	_lay_throws([[4], [1, 1, 1, 1, 1, 1]])
	var since: int = _main.battle_log.entries().size()
	var before := CoreActivation.human_casts
	var done := [false]
	var run := func() -> void:
		await _cast_in_background(seer, foe, done)
	run.call()
	(
		assert_bool(await _until_toast("Seer casts Psychic Blast at Foe"))
		. override_failure_message("the cast never showed its announcement")
		.is_true()
	)
	await _until(func() -> bool: return ShowFacade.stage_holding(_main))
	RoundHarness.peer_session_ended(_main, 2)   # the guest drops at the host's table
	(
		assert_bool(_main.only_to_look_at().is_empty())
		. override_failure_message("the host's own table became only to look at")
		.is_true()
	)
	GraphicsSettings.combat_stage_hold_s = 0.0
	ShowFacade.stage_skip(_main)
	await _toasts_until_done(done)
	await get_tree().process_frame
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false
	(
		assert_bool(done[0])
		. override_failure_message("the host's cast did not end after the guest dropped")
		.is_true()
	)
	assert_int(CoreActivation.human_casts).override_failure_message("the host's cast was not resolved by the core").is_equal(before + 1)
	assert_int(seer.casts_current).override_failure_message("the host's cast did not pay its token once").is_equal(0)
	assert_int(foe.get_alive_count()).override_failure_message("the host's cast did not land on the foe: %d alive" % foe.get_alive_count()).is_equal(0)
	(
		assert_str(_log_since(since))
		. override_failure_message("the host's cast was said to end because the host is gone")
		.not_contains("host is gone")
	)


## A saved copy (its cast ended because the host is gone) opens as host at the start of the activation: the caster has paid
## nothing and lost no try, and its cast goes through on the opened table. The narrow end keeps the save contract: a copy
## still saves from the start of its activation.
func test_a_saved_copy_opens_as_host_with_the_casters_try_unspent(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 60.0
	_real_net.is_host = false
	_real_net.table_number.take_over(["guest room", 0])
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	for u in [seer, foe]:   # only models that stand as spawned ones do are saved
		for i in (u as GameUnit).models.size():
			var m: ModelInstance = (u as GameUnit).models[i]
			m.node.reparent(_main.object_manager)
			m.node.add_to_group("selectable")
			m.node.add_to_group("opr_unit")
			m.node.set_meta("model_index", i)   # the save keys a model node to its unit's model by this meta
	_started(seer)
	var done := [false]
	var run := func() -> void:
		await _cast_in_background(seer, foe, done)
	run.call()
	(
		assert_bool(await _until_toast("Seer casts Psychic Blast at Foe"))
		. override_failure_message("the cast never showed its announcement")
		.is_true()
	)
	await _until(func() -> bool: return ShowFacade.stage_holding(_main))
	ReplacedTableFacade.host_pauses(_main)
	(
		assert_bool(not _main.only_to_look_at().is_empty())
		. override_failure_message("fixture: the copy is not only to look at")
		.is_true()
	)
	var path := "user://cast_host_gone_copy.nml"
	assert_int(_main.save_manager.save_game(path)).is_equal(OK)
	_real_net.is_host = true
	_real_net.table_number.open_room()
	await SoloHarness.load_file(_main, path)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false
	(
		assert_bool(_main.only_to_look_at().is_empty())
		. override_failure_message("the opened copy is not the host's playable table")
		.is_true()
	)
	var loaded: Array = _main.opr_army_manager.get_all_game_units()
	var seer2: GameUnit = loaded.filter(func(u: GameUnit) -> bool: return u.get_name() == "Seer")[0]
	var foe2: GameUnit = loaded.filter(func(u: GameUnit) -> bool: return u.get_name() == "Foe")[0]
	_units.append(seer2)
	_units.append(foe2)
	(
		assert_int(seer2.casts_current)
		. override_failure_message("the opened copy's caster has already paid a token: %d" % seer2.casts_current)
		.is_equal(3)
	)
	assert_bool(seer2.is_activated).override_failure_message("the opened copy's caster has lost its activation").is_false()
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_started(seer2)
	_lay_throws([[4], [1, 1, 1, 1, 1, 1]])
	var before := CoreActivation.human_casts
	var log_from: int = _main.battle_log.entries().size()
	await SoloHarness.cast(_main, seer2, PSYCHIC_BLAST, [foe2])
	assert_int(CoreActivation.human_casts).override_failure_message("the opened copy's cast did not resolve").is_equal(before + 1)
	assert_int(seer2.casts_current).override_failure_message("the opened copy's cast did not pay its token once").is_equal(0)
	(
		assert_int(foe2.get_alive_count())
		. override_failure_message("the opened copy's cast did not land on the foe: %d alive of %d; %s" % [
			foe2.get_alive_count(), foe2.models.size(), _log_since(log_from)])
		.is_equal(0)
	)


## Called twice at one break (the host pauses first, then the server is gone): the open cast ends once with one line, and
## the second call finds no cast open and is harmless: no second line, no die, no toast on the copy.
func test_a_host_pause_then_the_server_gone_ends_the_cast_once_and_a_second_call_is_harmless(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 60.0
	_real_net.is_host = false
	_real_net.table_number.take_over(["guest room", 0])
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer)
	var since: int = _main.battle_log.entries().size()
	var rolls := [0]
	_main.dice_roller_control.roll_started.connect(func() -> void: rolls[0] += 1)
	var done := [false]
	var run := func() -> void:
		await _cast_in_background(seer, foe, done)
	run.call()
	(
		assert_bool(await _until_toast("Seer casts Psychic Blast at Foe"))
		. override_failure_message("the cast never showed its announcement")
		.is_true()
	)
	await _until(func() -> bool: return ShowFacade.stage_holding(_main))
	ReplacedTableFacade.host_pauses(_main)   # the host link breaks: the cast ends here
	await get_tree().process_frame
	await get_tree().process_frame
	ReplacedTableFacade.server_gone(_main)   # the same break ends the room: no cast is open any more
	await get_tree().process_frame
	await get_tree().process_frame
	await _until(func() -> bool: return done[0], 8.0)
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false
	var log := _log_since(since)
	var where := "rolls %d, foe alive %d, log %s" % [rolls[0], foe.get_alive_count(), log]
	(
		assert_bool(done[0])
		. override_failure_message("the guest's cast did not end after the host link broke: " + where)
		.is_true()
	)
	assert_int(rolls[0]).override_failure_message("a die was thrown for the cast on the copy: " + where).is_equal(0)
	assert_int(foe.get_alive_count()).override_failure_message("the cast landed on the copy: " + where).is_equal(6)
	assert_int(log.count("host is gone")).override_failure_message("the cast's end was not logged exactly once: " + where).is_equal(1)
	(
		assert_str(log)
		. override_failure_message("the cut was reported as a replaced table: " + where)
		.not_contains("table was replaced")
	)
	(
		assert_bool(ShowFacade.toast_showing(_main))
		. override_failure_message("a toast stayed on the copy: " + where)
		.is_false()
	)
	assert_array(ShowFacade.human_announce(_main)).override_failure_message("the cast's announce stayed on the copy: " + where).is_empty()
	(
		assert_bool(not _main.only_to_look_at().is_empty())
		. override_failure_message("the copy is not only to look at")
		.is_true()
	)


## A guest's own boost card that is open when the host link breaks: the card closes at the break (declined), the cast
## ends with nothing paid and no die rolled, and one line says the host is gone. RED: the card stays open and the
## answered decline goes on into the payment and the cast die on the copy.
func test_a_guest_losing_the_host_at_its_boost_card_declines_and_pays_nothing(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 0.0
	var net := FakeNet.new()
	auto_free(net)
	net.army_manager = _main.opr_army_manager
	net.is_host = false
	net.table_number.take_over(["guest room", 0])
	_main.network_manager = net
	_main.radial_menu_controller.network_manager = net
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer, ObjectManager.MovementCap.ADVANCE, 4)
	var rolls := [0]
	_main.dice_roller_control.roll_started.connect(func() -> void: rolls[0] += 1)
	var resolved := [0]
	_main.human_cast_resolved.connect(func(_u: GameUnit) -> void: resolved[0] += 1)
	var since: int = _main.battle_log.entries().size()
	var done := [false]
	var run := func() -> void:
		await SoloHarness.cast(_main, seer, BLOODTHIRST, [foe])
		done[0] = true
	run.call()
	await _until(func() -> bool: return _card("Boost your cast?") != null, 20.0)
	(
		assert_object(_card("Boost your cast?"))
		. override_failure_message("the guest's boost card never opened: " + _log_since(since))
		.is_not_null()
	)
	await get_tree().process_frame
	ReplacedTableFacade.host_pauses(_main)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	var card := _card("Boost your cast?")
	if card != null:
		card.resolve(0)
	await _until(func() -> bool: return done[0], 8.0)
	await get_tree().process_frame
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false
	var log := _log_since(since)
	var where := "card open %s, tokens %d, rolls %d, resolved %d, log %s" % [
		str(card != null), seer.casts_current, rolls[0], resolved[0], log]
	(
		assert_object(card)
		. override_failure_message("the boost card stayed open at the host's break: " + where)
		.is_null()
	)
	(
		assert_bool(done[0])
		. override_failure_message("the guest's cast did not end after the link broke: " + where)
		.is_true()
	)
	assert_int(seer.casts_current).override_failure_message("a token was paid on the copy: " + where).is_equal(4)
	assert_int(rolls[0]).override_failure_message("a die was rolled on the copy: " + where).is_equal(0)
	assert_int(foe.get_alive_count()).override_failure_message("the cast landed on the copy: " + where).is_equal(6)
	assert_str(log).override_failure_message("no line says the host is gone: " + where).contains("host is gone")
	assert_str(log).override_failure_message("the boost was named on the copy: " + where).not_contains("Boost:")
	(
		assert_str(log)
		. override_failure_message("the cut was reported as a replaced table: " + where)
		.not_contains("table was replaced")
	)
	assert_int(resolved[0]).override_failure_message("human_cast_resolved not emitted once: " + where).is_equal(1)


## Own "Strike back?" card AND a running cast when the host link breaks: the cast's boost card goes, the Strike back?
## card (nothing to do with the cast) stays open as on main and still answers when resolved.
func test_a_strike_back_card_stays_when_the_broken_casts_boost_card_goes(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 0.0
	var net := FakeNet.new()
	auto_free(net)
	net.army_manager = _main.opr_army_manager
	net.is_host = false
	net.table_number.take_over(["guest room", 0])
	_main.network_manager = net
	_main.radial_menu_controller.network_manager = net
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	var mine := _unit(SEER.merged({"key": "mine", "name": "Mine", "x_in": -6.0}, true), RIFLE)
	_started(seer, ObjectManager.MovementCap.ADVANCE, 4)
	var owner := OwnerResendHarness.new(_main)
	var answer := [""]
	var strike_done := [false]
	var run_strike := func() -> void:
		answer[0] = await owner.owner_choice(mine, "strike_back:%s:%s" % [foe.unit_id, mine.unit_id], ["strike", "hold"], "Strike back?")
		strike_done[0] = true
	run_strike.call()
	await _until(func() -> bool: return _prompt_card("Strike back?") != null, 10.0)
	(
		assert_object(_prompt_card("Strike back?"))
		. override_failure_message("fixture: the own Strike back? card never opened")
		.is_not_null()
	)
	var since: int = _main.battle_log.entries().size()
	var done := [false]
	var run := func() -> void:
		await SoloHarness.cast(_main, seer, BLOODTHIRST, [foe])
		done[0] = true
	run.call()
	await _until(func() -> bool: return _card("Boost your cast?") != null, 20.0)
	(
		assert_object(_card("Boost your cast?"))
		. override_failure_message("fixture: the cast's boost card never opened: " + _log_since(since))
		.is_not_null()
	)
	await get_tree().process_frame
	ReplacedTableFacade.host_pauses(_main)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	await _until(func() -> bool: return done[0], 8.0)
	await get_tree().process_frame
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false
	var cast_card := _card("Boost your cast?")
	var strike_card := _prompt_card("Strike back?")
	var where := "cast card open %s, strike back open %s, done %s, log %s" % [
		str(cast_card != null), str(strike_card != null), str(done[0]), _log_since(since)]
	(
		assert_object(cast_card)
		. override_failure_message("the cast's boost card stayed open at the host's break: " + where)
		.is_null()
	)
	(
		assert_object(strike_card)
		. override_failure_message("the Strike back? card closed at the break though it is not the cast's: " + where)
		.is_not_null()
	)
	(
		assert_bool(done[0])
		. override_failure_message("the guest's cast did not end after the link broke: " + where)
		.is_true()
	)
	if strike_card != null:
		strike_card.resolve(false)
	await _until(func() -> bool: return strike_done[0], 5.0)
	assert_bool(strike_done[0]).override_failure_message("fixture: the kept Strike back? card did not answer: " + where).is_true()
	assert_str(answer[0]).override_failure_message("the kept Strike back? card answered wrongly: " + where).is_equal("hold")



## The partner's request_roll index of a co-op boost choice in `net.sent`, -1 when none is out yet.
func _boost_request(net: FakeNet) -> int:
	for f in net.sent:
		if not (f is Dictionary) or str(f.get("t", "")) != "request_roll":
			continue
		var p: Dictionary = f.get("p", {})
		var choice: Dictionary = (p.get("ask", {}) as Dictionary).get("choice", {}) as Dictionary
		if str(choice.get("id", "")).begins_with("boost:"):
			return int(p.get("req", 0))
	return -1


## The partner's boost reply index of a remote save roll for `unit_id` in `net.sent`, -1 when none is out yet.
func _save_request(net: FakeNet, unit_id: String) -> int:
	for f in net.sent:
		if not (f is Dictionary) or str(f.get("t", "")) != "request_roll":
			continue
		var p: Dictionary = f.get("p", {})
		if str(p.get("unit", "")) == unit_id and not (p.get("ask", {}) as Dictionary).has("choice"):
			return int(p.get("req", 0))
	return -1


## A guest at a co-op cast whose partner boost reply arrives after the host link broke: the late answer is no cast.
## Nothing is paid, no die is rolled and one line says the host is gone. RED: the late "" reply is taken as 0 and
## the cast goes on to pay and roll on the copy.
func test_a_guest_losing_the_host_while_the_partners_boost_is_asked_ends_its_cast(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 0.0
	SoloHarness.start(_main, [3], 1)
	_main.solo_coop_table = true
	var net := FakeNet.new()
	auto_free(net)
	net.army_manager = _main.opr_army_manager
	net.is_host = false
	net.table_number.take_over(["guest room", 0])
	net.peer_to_slot = {1: 2}
	_main.network_manager = net
	_main.radial_menu_controller.network_manager = net
	var seer := _unit(SEER, RIFLE)
	var partner := _unit(SEER.merged({"key": "partner", "name": "Partner", "player": 2,
		"x_in": -4.0}, true), RIFLE)
	var foe := _unit(FOE.merged({"key": "foe3", "player": 3}, true))
	partner.casts_current = 1
	_started(seer, ObjectManager.MovementCap.ADVANCE, 4)
	var rolls := [0]
	_main.dice_roller_control.roll_started.connect(func() -> void: rolls[0] += 1)
	var since: int = _main.battle_log.entries().size()
	var done := [false]
	var run := func() -> void:
		await SoloHarness.cast(_main, seer, BLOODTHIRST, [foe])
		done[0] = true
	run.call()
	await _until(func() -> bool: return _card("Boost your cast?") != null, 20.0)
	(
		assert_object(_card("Boost your cast?"))
		. override_failure_message("the guest's own boost card never opened: " + _log_since(since))
		.is_not_null()
	)
	var own := _card("Boost your cast?")
	if own != null:
		own.resolve(0)
	await _until(func() -> bool: return _boost_request(net) >= 0, 10.0)
	(
		assert_bool(_boost_request(net) >= 0)
		. override_failure_message("fixture: the partner boost was never asked")
		.is_true()
	)
	var req := _boost_request(net)
	ReplacedTableFacade.host_pauses(_main)
	await get_tree().process_frame
	await get_tree().process_frame
	SoloHarness.owner_roll_result(_main, req, ["1"])   # the partner's late answer: one token
	await _until(func() -> bool: return done[0], 8.0)
	await get_tree().process_frame
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false
	var log := _log_since(since)
	var where := "tokens %d/%d, rolls %d, alive %d, log %s" % [seer.casts_current, partner.casts_current,
		rolls[0], foe.get_alive_count(), log]
	(
		assert_bool(done[0])
		. override_failure_message("the guest's cast did not end after the link broke: " + where)
		.is_true()
	)
	assert_int(seer.casts_current).override_failure_message("a token was paid on the copy: " + where).is_equal(4)
	assert_int(partner.casts_current).override_failure_message("the partner's token moved: " + where).is_equal(1)
	assert_int(rolls[0]).override_failure_message("a die was rolled on the copy: " + where).is_equal(0)
	assert_int(foe.get_alive_count()).override_failure_message("the cast landed on the copy: " + where).is_equal(6)
	assert_int(log.count("host is gone")).override_failure_message("not one host-gone line: " + where).is_equal(1)
	(
		assert_str(log)
		. override_failure_message("the cut was reported as a replaced table: " + where)
		.not_contains("table was replaced")
	)
	assert_str(log).override_failure_message("a boost was named on the copy: " + where).not_contains("Boost:")


## A guest whose host pauses and then the same table syncs again while the cast die is in the air: exactly one end
## line (the host is gone), never also "table was replaced". RED: the sync clears the said-mark and the cut reports
## a replaced table after the host-gone line.
func test_a_sync_of_the_same_table_while_the_cast_die_rolls_says_one_line(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 60.0
	_real_net.is_host = false
	_real_net.table_number.take_over(["guest room", 0])
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer)
	_lay_throws([[4], [1, 1, 1, 1, 1, 1]])
	var rolls := [0]
	_main.dice_roller_control.roll_started.connect(func() -> void: rolls[0] += 1)
	var resolved := [0]
	_main.human_cast_resolved.connect(func(_u: GameUnit) -> void: resolved[0] += 1)
	var since: int = _main.battle_log.entries().size()
	var done := [false]
	var run := func() -> void:
		await _cast_in_background(seer, foe, done)
	run.call()
	(
		assert_bool(await _until_toast("Seer casts Psychic Blast at Foe"))
		. override_failure_message("the cast never showed its announcement")
		.is_true()
	)
	await _until(func() -> bool: return ShowFacade.stage_holding(_main))
	ShowFacade.stage_skip(_main)
	await _until(func() -> bool: return rolls[0] == 1, 5.0)
	assert_int(rolls[0]).override_failure_message("fixture: the cast die was not thrown").is_equal(1)
	ReplacedTableFacade.host_pauses(_main)   # the host pauses while the cast die is in the air
	await get_tree().process_frame
	await ReplacedTableFacade.receive_table(_main, false, 0)   # and the same table syncs before the die lands
	await _until(func() -> bool: return done[0], 8.0)
	await get_tree().process_frame
	await get_tree().process_frame
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false
	var log := _log_since(since)
	var where := "rolls %d, resolved %d, done %s, log %s" % [rolls[0], resolved[0], str(done[0]), log]
	assert_bool(done[0]).override_failure_message("the guest's cast did not end: " + where).is_true()
	assert_int(log.count("host is gone")).override_failure_message("not one host-gone line: " + where).is_equal(1)
	(
		assert_str(log)
		. override_failure_message("the cut was reported as a replaced table: " + where)
		.not_contains("table was replaced")
	)
	assert_int(resolved[0]).override_failure_message("human_cast_resolved not emitted once: " + where).is_equal(1)


## A guest whose host pauses and then the same table syncs again while the foe's save reply is out: one line only.
func test_a_sync_of_the_same_table_while_a_save_reply_is_out_says_one_line(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 60.0
	var net := FakeNet.new()
	auto_free(net)
	net.army_manager = _main.opr_army_manager
	net.is_host = false
	net.table_number.take_over(["guest room", 0])
	net.peer_to_slot = {7: 2}
	_main.network_manager = net
	_main.radial_menu_controller.network_manager = net
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer)
	_lay_throws([[4], [1, 1, 1, 1, 1, 1]])
	var rolls := [0]
	_main.dice_roller_control.roll_started.connect(func() -> void: rolls[0] += 1)
	var since: int = _main.battle_log.entries().size()
	var done := [false]
	var run := func() -> void:
		await _cast_in_background(seer, foe, done)
	run.call()
	(
		assert_bool(await _until_toast("Seer casts Psychic Blast at Foe"))
		. override_failure_message("the cast never showed its announcement")
		.is_true()
	)
	await _until(func() -> bool: return ShowFacade.stage_holding(_main))
	ShowFacade.stage_skip(_main)
	var waited := 0.0
	var answered := {}
	while _save_request(net, foe.unit_id) < 0 and waited < 15.0:
		if ShowFacade.stage_holding(_main):
			ShowFacade.stage_skip(_main)
		for f in net.sent:
			if not (f is Dictionary) or str(f.get("t", "")) != "request_roll":
				continue
			var p: Dictionary = f.get("p", {})
			var req := int(p.get("req", 0))
			var choice: Dictionary = (p.get("ask", {}) as Dictionary).get("choice", {}) as Dictionary
			if answered.has(req) or not str(choice.get("id", "")).begins_with("interference:"):
				continue
			answered[req] = true
			SoloHarness.owner_roll_result(_main, req, ["0"])
		await get_tree().process_frame
		waited += get_process_delta_time()
	(
		assert_bool(_save_request(net, foe.unit_id) >= 0)
		. override_failure_message(
			"fixture: the foe's save reply was never asked for (rolls %d): %s" % [rolls[0], _log_since(since)]
		)
		.is_true()
	)
	ReplacedTableFacade.host_pauses(_main)
	await get_tree().process_frame
	await get_tree().process_frame
	await ReplacedTableFacade.receive_table(_main, false, 0)
	await _until(func() -> bool: return done[0], 8.0)
	await get_tree().process_frame
	await get_tree().process_frame
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false
	var log := _log_since(since)
	var where := "rolls %d, done %s, log %s" % [rolls[0], str(done[0]), log]
	assert_bool(done[0]).override_failure_message("the guest's cast did not end: " + where).is_true()
	assert_int(log.count("host is gone")).override_failure_message("not one host-gone line: " + where).is_equal(1)
	(
		assert_str(log)
		. override_failure_message("the cut was reported as a replaced table: " + where)
		.not_contains("table was replaced")
	)


## A guest's held Cast card carries the spell's seal; when the host link breaks the seal leaves the copy too.
func test_a_guests_cast_losing_the_host_leaves_no_spell_seal_on_the_copy(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 60.0
	var net := FakeNet.new()
	auto_free(net)
	net.army_manager = _main.opr_army_manager
	net.is_host = false
	net.table_number.take_over(["guest room", 0])
	_main.network_manager = net
	_main.radial_menu_controller.network_manager = net
	_main.spell_seal.force_for_tests = true
	_main.spell_seal.enabled = true
	var rings: Array = []
	_main.spell_seal.child_entered_tree.connect(func(ring: Node) -> void: rings.append(ring))
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer)
	var since: int = _main.battle_log.entries().size()
	var done := [false]
	var run := func() -> void:
		await _cast_in_background(seer, foe, done)
	run.call()
	(
		assert_bool(await _until_toast("Seer casts Psychic Blast at Foe"))
		. override_failure_message("the cast never showed its announcement")
		.is_true()
	)
	await _until(func() -> bool: return ShowFacade.stage_holding(_main))
	assert_array(rings).override_failure_message("fixture: the cast shows no seal").has_size(1)
	ReplacedTableFacade.host_pauses(_main)
	await _until(func() -> bool: return done[0], 8.0)
	await _until(func() -> bool: return _main.spell_seal.get_child_count() == 0, 3.0)
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false
	var where := "seal children %d, done %s, log %s" % [
		_main.spell_seal.get_child_count(), str(done[0]), _log_since(since)]
	(
		assert_int(_main.spell_seal.get_child_count())
		.override_failure_message("the cast's seal stayed on the copy: " + where)
		.is_equal(0)
	)


## The "Who casts?" card open when the host link breaks closes at the break; no spell list and no targeting open after.
func test_who_casts_open_at_the_host_break_closes_and_begins_no_cast(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 0.0
	var net := FakeNet.new()
	auto_free(net)
	net.army_manager = _main.opr_army_manager
	net.is_host = false
	net.table_number.take_over(["guest room", 0])
	_main.network_manager = net
	_main.radial_menu_controller.network_manager = net
	var guard := _unit(SEER.merged({"key": "guard", "name": "Guard",
		"rules": ["Caster Group"]}, true), RIFLE)
	var seer := _unit(SEER.merged({"key": "seer", "name": "Seer", "x_in": -1.5,
		"rules": ["Hero", "Caster(3)"]}, true), RIFLE)
	var foe := _unit(FOE)
	seer.casts_current = 3
	EquipmentDistributor.attach_hero_to_unit(seer, guard)
	_started(guard, ObjectManager.MovementCap.ADVANCE, 1)
	var since: int = _main.battle_log.entries().size()
	var casts_before := CoreActivation.human_casts
	var run := func() -> void:
		_main.solo_begin_cast(guard)
	run.call()
	await _until(func() -> bool: return _who_casts() != null, 10.0)
	(
		assert_object(_who_casts())
		. override_failure_message("fixture: the Who casts? card never opened")
		.is_not_null()
	)
	ReplacedTableFacade.host_pauses(_main)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	var after := _who_casts()
	if after != null:
		after.resolve(null)
	await _until(func() -> bool: return _picker() == null, 1.0)
	var pick := _picker()
	if pick != null:
		pick.dismiss()
	await get_tree().process_frame
	await get_tree().process_frame
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false
	var where := "card open %s, picker %s, log %s" % [
		str(after != null), str(_picker() != null), _log_since(since)]
	(
		assert_object(after)
		. override_failure_message("the Who casts? card stayed open at the host's break: " + where)
		.is_null()
	)
	(
		assert_object(_picker())
		. override_failure_message("a spell list opened after the host's break: " + where)
		.is_null()
	)
	(
		assert_bool(not ShotFacade.picking(_main))
		.override_failure_message("a targeting mode opened on the copy: " + where)
		.is_true()
	)
	(
		assert_int(CoreActivation.human_casts)
		.override_failure_message("a cast was resolved on the copy: " + where)
		.is_equal(casts_before)
	)


## The spell list open when the host link breaks closes at the break and draws no targeting rings on the copy.
func test_the_spell_list_open_at_the_host_break_closes_and_draws_no_ring(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 0.0
	var net := FakeNet.new()
	auto_free(net)
	net.army_manager = _main.opr_army_manager
	net.is_host = false
	net.table_number.take_over(["guest room", 0])
	_main.network_manager = net
	_main.radial_menu_controller.network_manager = net
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer)
	var since: int = _main.battle_log.entries().size()
	var casts_before := CoreActivation.human_casts
	var run := func() -> void:
		_main.solo_begin_cast(seer)
	run.call()
	await _until(func() -> bool: return _picker() != null, 10.0)
	(
		assert_object(_picker())
		. override_failure_message("fixture: the spell list never opened")
		.is_not_null()
	)
	ReplacedTableFacade.host_pauses(_main)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	var after := _picker()
	if after != null:
		after.dismiss()
	await get_tree().process_frame
	await get_tree().process_frame
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false
	var where := "picker open %s, target mode %s, log %s" % [
		str(after != null), str(ShotFacade.picking(_main)), _log_since(since)]
	(
		assert_object(after)
		. override_failure_message("the spell list stayed open at the host's break: " + where)
		.is_null()
	)
	(
		assert_bool(not ShotFacade.picking(_main))
		.override_failure_message("a targeting mode opened on the copy: " + where)
		.is_true()
	)
	(
		assert_int(CoreActivation.human_casts)
		.override_failure_message("a cast was resolved on the copy: " + where)
		.is_equal(casts_before)
	)


## Control: on the host, its computer's cast goes on when a guest leaves the table.
func test_a_hosts_computer_cast_goes_on_when_a_guest_leaves(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 0.0
	_real_net.is_host = true
	_real_net.table_number.open_room()
	_real_net.peer_to_slot = {1: 1, 2: 42}
	SoloHarness.start(_main, [2], 1)
	var warden := _unit(WARDEN, RIFLE)
	var seer := _unit(SEER, RIFLE)
	warden.casts_current = 3
	warden.spend_caster_points(3)
	var cast := {"caster": warden, "caster_unit": warden, "name": "Psychic Blast",
		"spell": PSYCHIC_BLAST, "targets": [seer], "boost": 0, "interference": 0, "base_target": 4,
		"threshold": 3, "owner_label": "AI (Warden)", "interference_open": false, "boost_sources": [],
		"interference_sources": [], "conduit": null, "conduit_shaken": [], "pools": []}
	_main.seed_tray_rng(1)
	var since: int = _main.battle_log.entries().size()
	var ok := [false]
	var run := func() -> void:
		ok[0] = await CoreActivation.run_casts(_main, warden, {"casts": [cast]})
	run.call()
	await get_tree().process_frame
	RoundHarness.peer_session_ended(_main, 42)
	await _until(func() -> bool: return ok[0], 20.0)
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false
	var log := _log_since(since)
	var where := "ok %s, log %s" % [str(ok[0]), log]
	(
		assert_bool(ok[0])
		.override_failure_message("the host's computer cast did not finish: " + where)
		.is_true()
	)
	(
		assert_str(log).override_failure_message("the computer's cast was not resolved: " + where)
		.contains("Psychic Blast")
	)
	(
		assert_str(log).override_failure_message("the guest leaving ended the host's cast: " + where)
		.not_contains("host is gone")
	)


func _who_casts() -> PromptCard:
	for n in _main.get_children():
		if n is PromptCard and not n.is_queued_for_deletion() and str(n.title) == "Who casts?":
			return n as PromptCard
	return null


func _picker() -> SpellPickerDialog:
	for n in _main.get_children():
		if n is SpellPickerDialog and not n.is_queued_for_deletion():
			return n as SpellPickerDialog
	return null


## A guest's movement spell (Deep Hypnosis) with its rings up and the host gone: the rings go, the wait ends, one line,
## one resolved, without Esc. RED: pick_push_spot's wait is on a static note and answers no owner cancellation.
func test_a_guests_movement_spell_rings_go_when_the_host_is_gone(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	var net := FakeNet.new()
	auto_free(net)
	net.army_manager = _main.opr_army_manager
	net.is_host = false
	net.table_number.take_over(["guest room", 0])
	net.peer_to_slot = {7: 2}
	_main.network_manager = net
	_main.radial_menu_controller.network_manager = net
	var seer := _unit(SEER.merged({"faction_folder": "soul_snatcher_cults"}, true))
	var foe := _unit(FOE.merged({"quality": 6}, true))
	var spell: Dictionary = SpellsRegistry.spells_for_unit(seer).filter(
		func(s: Dictionary) -> bool: return s["name"] == "Deep Hypnosis")[0]
	_started(seer)
	seer.casts_current = int(spell["threshold"])
	_lay_throws([[6]])
	var resolved := [0]
	_main.human_cast_resolved.connect(func(_u: GameUnit) -> void: resolved[0] += 1)
	var since: int = _main.battle_log.entries().size()
	var done := [false]
	var run := func() -> void:
		await SoloHarness.cast(_main, seer, spell, [foe])
		done[0] = true
	run.call()
	var answered := {}
	var waited := 0.0
	while CoreActivation.push_pick.is_empty() and waited < 20.0:
		for f in net.sent:
			if not (f is Dictionary) or str(f.get("t", "")) != "request_roll":
				continue
			var p: Dictionary = f.get("p", {})
			var req := int(p.get("req", 0))
			if answered.has(req):
				continue
			var ask: Dictionary = p.get("ask", {})
			if ask.has("choice"):
				var cid := str((ask["choice"] as Dictionary)["id"])
				if cid.begins_with("interference:"):
					answered[req] = true
					SoloHarness.owner_roll_result(_main, req, ["0"])
			else:
				answered[req] = true
				SoloHarness.owner_roll_result(_main, req, range(int(p.get("count", 1))).map(func(_i: int) -> int: return 1))
		await get_tree().process_frame
		waited += get_process_delta_time()
	(
		assert_bool(not CoreActivation.push_pick.is_empty())
		. override_failure_message("fixture: no rings up: %s" % _log_since(since))
		.is_true()
	)
	var rings: Array = (CoreActivation.push_pick.get("rings", []) as Array).duplicate()
	ReplacedTableFacade.host_pauses(_main)
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	var live := func() -> int:
		return rings.filter(func(r: Variant) -> bool: return is_instance_valid(r) and not (r as Node).is_queued_for_deletion()).size()
	var where := "rings %d, pick %s, done %s, resolved %d, log %s" % [live.call(), str(CoreActivation.push_pick.is_empty()),
		str(done[0]), resolved[0], _log_since(since)]
	(
		assert_bool(CoreActivation.push_pick.is_empty())
		. override_failure_message("the push pick stayed open at the host's break: " + where)
		.is_true()
	)
	assert_bool(done[0]).override_failure_message("the cast did not end: " + where).is_true()
	(
		assert_int(live.call())
		. override_failure_message("rings stayed on the copy: " + where)
		.is_equal(0)
	)
	var log := _log_since(since)
	assert_int(log.count("host is gone")).override_failure_message("not one host-gone line: " + where).is_equal(1)
	assert_str(log).override_failure_message("the cut was reported as a replaced table: " + where).not_contains("table was replaced")
	assert_int(resolved[0]).override_failure_message("human_cast_resolved not emitted once: " + where).is_equal(1)
	if not CoreActivation.push_pick.is_empty():
		CoreActivation.skip_push_pick()   # red: the wait survived the break, let it go for the teardown
		await get_tree().process_frame
		await get_tree().process_frame


## A guest casts from Dangerous ground; the host pauses while the terrain die rolls and the same table syncs before the
## tray answers: exactly one end line (host is gone) and one human_cast_resolved. RED: the reset clears _cut_said and
## _say_cut reports a replaced table after the host-gone line.
func test_a_sync_of_the_same_table_while_the_terrain_die_rolls_says_one_line(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_real_net.is_host = false
	_real_net.table_number.take_over(["guest room", 0])
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	Harness._paint_cover(_main, seer, _main.terrain_overlay.TerrainType.DANGEROUS)
	_started(seer)
	_lay_throws([[6], [4], [1, 1, 1, 1, 1, 1]])
	var rolls := [0]
	_main.dice_roller_control.roll_started.connect(func() -> void: rolls[0] += 1)
	var resolved := [0]
	_main.human_cast_resolved.connect(func(_u: GameUnit) -> void: resolved[0] += 1)
	var since: int = _main.battle_log.entries().size()
	var done := [false]
	var run := func() -> void:
		await _cast_in_background(seer, foe, done)
	run.call()
	await _until(func() -> bool: return rolls[0] == 1, 10.0)
	assert_int(rolls[0]).override_failure_message("fixture: the terrain die was not thrown").is_equal(1)
	ReplacedTableFacade.host_pauses(_main)
	await get_tree().process_frame
	await ReplacedTableFacade.receive_table(_main, false, 0)
	await _until(func() -> bool: return done[0], 8.0)
	await get_tree().process_frame
	await get_tree().process_frame
	var log := _log_since(since)
	var where := "rolls %d, resolved %d, done %s, log %s" % [rolls[0], resolved[0], str(done[0]), log]
	assert_bool(done[0]).override_failure_message("the guest's cast did not end: " + where).is_true()
	assert_int(log.count("host is gone")).override_failure_message("not one host-gone line: " + where).is_equal(1)
	assert_str(log).override_failure_message("the cut was reported as a replaced table: " + where).not_contains("table was replaced")
	assert_int(resolved[0]).override_failure_message("human_cast_resolved not emitted once: " + where).is_equal(1)


func _session_marker(unit: GameUnit) -> WeakRef:
	var mark := RefCounted.new()
	CoreActivation._sessions[unit.unit_id]["marker"] = mark
	return weakref(mark)


## An interrupted cast's old session is gone after a reset: a weak reference to an object only the old session owns must
## be free. RED: reset erases the session from the index but cast.began and session.casting keep the pair alive.
func test_an_interrupted_cast_leaves_no_old_session_behind(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 60.0
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer)
	var done := [false]
	var run := func() -> void:
		await _cast_in_background(seer, foe, done)
	run.call()
	(
		assert_bool(await _until_toast("Seer casts Psychic Blast at Foe"))
		. override_failure_message("the cast never showed its announcement")
		. is_true()
	)
	await _until(func() -> bool: return ShowFacade.stage_holding(_main))
	(
		assert_bool(
			not (CoreActivation._sessions.get(seer.unit_id, {}).get("casting", {}) as Dictionary).is_empty()
		)
		. override_failure_message("fixture: the cast record is not up")
		. is_true()
	)
	var marker: WeakRef = _session_marker(seer)
	_load_replacement_table([seer, foe])
	await _until(func() -> bool: return done[0], 8.0)
	await get_tree().process_frame
	await get_tree().process_frame
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false
	assert_bool(done[0]).override_failure_message("the interrupted cast did not end").is_true()
	(
		assert_object(marker.get_ref())
		. override_failure_message("the old session still holds the board and its journal")
		. is_null()
	)


## A guest's Sort Table wish at the host while the host chooses a boost: refused with its one line, no script error.
## RED: attack_open calls bool() on the cast record dictionary.
func test_sort_table_while_the_host_chooses_a_boost_is_refused(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_real_net.is_host = true
	var seer := _unit(SEER, RIFLE)
	var foe := _unit(FOE)
	_started(seer, ObjectManager.MovementCap.ADVANCE, 4)
	var done := [false]
	var run := func() -> void:
		await SoloHarness.cast(_main, seer, BLOODTHIRST, [foe])
		done[0] = true
	run.call()
	await _until(func() -> bool: return _card("Boost your cast?") != null or done[0], 20.0)
	var card := _card("Boost your cast?")
	assert_object(card).override_failure_message("the boost card never opened").is_not_null()
	var since: int = _main.battle_log.entries().size()
	_main.network_manager.remote_sort_table_received.emit(2, true, 7)
	await get_tree().process_frame
	var log := _log_since(since)
	assert_str(log).override_failure_message("the guest's Sort Table was not refused: " + log).contains("Sort Table: not now.")
	if card != null:
		card.resolve(0)
	await _until(func() -> bool: return done[0], 10.0)


## An unstarted unit is dragged while a spell waits: the drag is refused, no script error.
## RED: result_open calls bool() on the cast record dictionary.
func test_an_unstarted_unit_drag_while_a_spell_waits_is_refused(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	var seer := _unit(SEER, RIFLE)
	var idle := _unit(SEER.merged({"key": "idle", "name": "Idle", "x_in": -6.0, "rules": []}, true), RIFLE)
	var foe := _unit(FOE)
	_started(seer, ObjectManager.MovementCap.ADVANCE, 4)
	var done := [false]
	var run := func() -> void:
		await SoloHarness.cast(_main, seer, BLOODTHIRST, [foe])
		done[0] = true
	run.call()
	await _until(func() -> bool: return _card("Boost your cast?") != null or done[0], 20.0)
	var card := _card("Boost your cast?")
	assert_object(card).override_failure_message("the boost card never opened").is_not_null()
	var om: Node3D = _main.object_manager
	om._deselect_all()
	for m in idle.get_alive_models():
		om._add_to_selection((m as ModelInstance).node)
	var cam: Camera3D = _main.get_viewport().get_camera_3d()
	var at: Vector3 = (idle.models[0] as ModelInstance).node.global_position
	om._start_dragging(cam.unproject_position(Vector3(at.x, 0.0, at.z)))
	E2EBoot.motion_canvas(_main.get_viewport(), cam.unproject_position(Vector3(at.x + 3.0 * 0.0254, 0.0, at.z)), Vector2.ZERO, MOUSE_BUTTON_MASK_LEFT)
	await get_tree().process_frame
	assert_bool(om._is_dragging).override_failure_message("an unstarted unit was lifted while a spell waited").is_false()
	assert_bool(CoreActivation.session_open(idle.unit_id)).override_failure_message("the drag started the unit while a spell waited").is_false()
	if card != null:
		card.resolve(0)
	await _until(func() -> bool: return done[0], 10.0)


## A melee card on the stage stands when the table is replaced: every stage card goes, not only a cast's show.
func test_a_melee_card_on_the_stage_goes_when_the_table_is_replaced(timeout := 120000) -> void:
	SoloHarness.instant(_main, false)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 60.0
	ShowFacade.stage_begin(_main, "Foe strikes back")
	ShowFacade.line(_main, "Foe strikes back: no melee weapons")
	ShowFacade.stage_phase(_main, "Melee result")
	await get_tree().process_frame
	await get_tree().process_frame
	(
		assert_bool(ShowFacade.stage_holding(_main))
		. override_failure_message("fixture: the melee card is not held")
		.is_true()
	)
	await ReplacedTableFacade.clear_table(_main)
	(
		assert_bool(ShowFacade.stage_holding(_main))
		. override_failure_message("the melee card still holds after the table was replaced")
		.is_false()
	)
	(
		assert_bool(ShowFacade.stage_showing(_main))
		. override_failure_message("the melee card still shows after the table was replaced")
		.is_false()
	)
	(
		assert_bool(ShowFacade.stage_collecting(_main))
		. override_failure_message("the stage still collects lines after the table was replaced")
		.is_false()
	)
	GraphicsSettings.combat_stage_hold_s = 2.5
	_main.combat_stage.force_for_tests = false
