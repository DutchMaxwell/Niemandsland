extends GdUnitTestSuite
## P4.D-24 (below the D-23 cases): the owner's #172 prompt answers the choice - a click PREVIEWS, the slot list is the
## answer, the core lands it.
## P4.D-23: the wound-allocation choice (`wound_alloc:<shooter>:<target>:<group>`) on the table - the switch and the owner
## routing, no prompt yet. The REAL core opens the choice where the volley's landing has one (a Tough(3) target, 3 wounds in
## a pool of 9); every die is supplied up front, so the only thing asked is the choice. Its OWNER is the target's owner:
## an AI owner and a human on this machine are answered automatic (no prompt exists yet), a human on another machine is
## asked over the owner-request path, its first answer applies once and a stale second one never overwrites it. The
## switch `NML_ONE_CORE_CHOICE_WOUND_ALLOC` was OFF by default (ON since P4.D-27, `=0` is the way back): OFF, nothing is probed, nobody is asked, the landing is the automatic one.
## Constructed: the units (ParityTable) and the peer (a recording NetworkManager whose owner this test plays).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const WoundPromptFacade := preload("res://test/support/wound_prompt_facade.gd")
const OwnerResendHarness := preload("res://test/support/owner_resend_harness.gd")
const ArmyImportFlow := preload("res://test/support/army_import_flow.gd")
const GUEST_PEER := 42
const ALLOC := "slot:2,slot:2,slot:2"   # p.15 Tough: the owner finishes the model it started on
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "robot_legions", "rules": []}
const CAST_SEED := 76   # PCG32 faces: cast=4 (passes 4+), next6=[6,6,6,4,4,5] (3 failed 6+ saves / 6 hits at 2+)
const CAST_MYSTIC := {"player": 2, "name": "Mystic", "models": 1, "quality": 2, "defense": 4, "tough": 1,
	"x_in": 0.0, "z_step_in": 1.2, "base_radius_in": 0.63, "game_system": "gf", "faction_folder": "alien_hives",
	"rules": ["Caster"]}
const CAST_RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 6, "count": 1, "rules": []}
const CAST_STAFF := {"name": "Staff", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const PSYCHIC_BLAST := {"name": "Psychic Blast", "threshold": 3, "range_in": 18,
	"target": {"side": "enemy", "count": 1, "kind": "unit"},
	"effect": {"kind": "damage", "hits": 6, "weapon_rules": ["AP(2)"]}}
const TERROR_SEEKER := {"name": "Terror Seeker", "threshold": 1, "range_in": 12,
	"target": {"side": "friendly", "count": 1, "kind": "unit"},
	"effect": {"kind": "buff", "grants_rule": "Hit & Run Fighter", "duration": "once"}}


## A real NetworkManager with only the transport swapped out; every send is recorded.
class FakeNet extends "res://scripts/network_manager.gd":
	var sent: Array = []
	var my_slot := 1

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

	func broadcast_log_event(_category: int, _text: String, _ai: bool = false, _detail: String = "") -> void:
		pass

	func broadcast_model_wounds(_m: Variant) -> void:
		pass


## The step API as the driver sees it (a recording double, for the cases that script the core's answers).
class FakeCore extends RefCounted:
	var answers: Array = []

	func step_activation(_h: int, _unit: String, _t: Array, _enforce: bool) -> Dictionary:
		if not answers.is_empty():
			return answers.pop_front()
		return {"step": "done", "state": 0, "lines": [], "landings": [], "delta": [], "handle": 7}

	## The core names a unit's open picks and writes their card; these fakes have none.
	func pick_ids(_h: int, _unit: String) -> PackedStringArray:
		return PackedStringArray()

	func pick_card(_h: int, _id: String, _options: Array) -> Dictionary:
		return {}

	func release(_h: int) -> void:
		pass

	## No captured board: the driver then lands the delta's token count as the row gives it.
	func plain_of(_h: int) -> Dictionary:
		return {}


class FakeSolo extends "res://scripts/solo/solo_controller.gd":
	var fake_core: Object

	func _core_node_ready() -> Object:
		return fake_core


var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _real_net: Node
var _net: FakeNet


var _router: RefCounted   # keeps the guest's command route alive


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
	SoloHarness.instant(_main, false)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	# Probe only wound allocation. The core also checks Hero and Versatile Defense for human units.
	CoreActivation._choice_on = {"feat": false, "wound_alloc": true, "hero_morale": false, "versatile_defense": false}


func after_test() -> void:
	CoreActivation._choice_on = {}
	if _main != null:
		CoreActivation.reset_all(_main)
		_main.network_manager = _real_net
		_main.solo_ai_slots = {}
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## Seat 1's shooter (3 Rifles, 3 attacks) at 12" from seat `seat`'s three Tough(3) models; the transcript carries every die:
## the attacks hit (6), the saves fail (1), a morale die (if the core asks) fails (1). The choice is not probed here.
func _scenario(seat: int) -> Dictionary:
	var shooter: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Gun", "models": 3, "x_in": 0.0}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 3, "rules": []})
	var target: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": seat, "name": "Wall", "models": 3,
		"x_in": 12.0, "tough": 3}, true), {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 3, "rules": []})
	var core: Object = (_main.solo_controller as SoloController)._core_node_ready()
	var h: int = CoreActivation.capture(_main)
	assert_int(h).override_failure_message("no core capture").is_greater(0)
	var t: Array = [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": target.unit_id}]
	var r: Dictionary = core.step_activation(h, shooter.unit_id, t, false)
	while str(r["step"]) == "need_roll" and t.size() < 16:
		t.append({"t": "faces", "faces": range(int(r["faces"])).map(func(_i: int) -> int: return 6 if str(r["kind"]) == "attack" else 1)})
		r = core.step_activation(h, shooter.unit_id, t, false)
	assert_str(str(r["step"])).override_failure_message("the supplied dice must end the volley: %s" % str(r)).is_equal("done")
	core.release(int(r.get("handle", 0)))
	return {"h": h, "shooter": shooter, "target": target, "t": t, "core": core}


func _session(peers: Dictionary) -> void:
	_net = auto_free(FakeNet.new())
	_net.army_manager = _main.opr_army_manager
	_net.peer_to_slot = peers
	_main.network_manager = _net
	_main.solo_ai_slots = {}


func _requests() -> Array:
	return _net.sent.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "request_roll") if _net != null else []


func _wounds(target: GameUnit) -> Array:
	return target.get_alive_models().map(func(m: ModelInstance) -> int: return m.wounds_current)


func _log_text(since: int) -> String:
	var text := ""
	var entries: Array = _main.battle_log.entries()
	for i in range(since, entries.size()):
		text += str((entries[i] as Dictionary)["text"]) + "\n"
	return text


## Starts the activation without waiting for it: `out["r"]` is set when it ends.
func _start(sc: Dictionary, out: Dictionary) -> void:
	var run := func() -> void:
		out["r"] = await CoreActivation.drive(_main, int(sc["h"]), sc["shooter"], sc["t"], false)
	run.call()


func _until(cond: Callable, seconds := 20.0) -> void:
	var waited := 0.0
	while not cond.call() and waited < seconds:
		await get_tree().create_timer(0.05).timeout
		waited += 0.05


func _finish(sc: Dictionary, out: Dictionary) -> void:
	await _until(func() -> bool: return out.has("r"))
	assert_bool(out.has("r")).override_failure_message("the activation never ended").is_true()
	if not out.has("r"):
		return
	assert_str(str((out["r"] as Dictionary)["step"])).override_failure_message(str(out["r"])).is_equal("done")
	(sc["core"] as Object).release(int((out["r"] as Dictionary).get("handle", 0)))
	await E2EBoot.settle(get_tree())


func _frames_asking_for_the_choice() -> Array:
	return _requests().filter(func(f: Dictionary) -> bool:
		var ask: Dictionary = (f["p"] as Dictionary).get("ask", {})
		return ask.has("choice") and str((ask["choice"] as Dictionary)["id"]).begins_with("wound_alloc:"))


## Both wound_alloc and takedown_model default ON; `NML_ONE_CORE_CHOICE_<KIND>=0` or "off" turns a kind off.
func test_the_switch_is_on_by_default_and_the_environment_turns_it_off() -> void:
	var saved := OS.get_environment("NML_ONE_CORE_CHOICE_WOUND_ALLOC")
	OS.unset_environment("NML_ONE_CORE_CHOICE_WOUND_ALLOC")
	CoreActivation._choice_on = {}
	assert_bool(CoreActivation.choice_enabled("wound_alloc:a:b:0")).override_failure_message("the switch is not ON by default").is_true()
	assert_bool(CoreActivation.choice_enabled("takedown_model:a:b")).override_failure_message("takedown_model is ON by default").is_true()
	for raw in ["0", "off", "OFF"]:
		OS.set_environment("NML_ONE_CORE_CHOICE_WOUND_ALLOC", raw)
		CoreActivation._choice_on = {}
		assert_bool(CoreActivation.choice_enabled("wound_alloc:a:b:0")).override_failure_message("'%s' did not turn it off" % raw).is_false()
	OS.set_environment("NML_ONE_CORE_CHOICE_WOUND_ALLOC", "1")
	CoreActivation._choice_on = {}
	assert_bool(CoreActivation.choice_enabled("wound_alloc:a:b:0")).is_true()
	if saved.is_empty():
		OS.unset_environment("NML_ONE_CORE_CHOICE_WOUND_ALLOC")
	else:
		OS.set_environment("NML_ONE_CORE_CHOICE_WOUND_ALLOC", saved)
	CoreActivation._choice_on = {}


## Switch OFF: the transcript is sent as it always was, nobody is asked, and the core lands its automatic order (the lead
## model takes the three wounds and dies).
func test_with_the_switch_off_the_landing_is_the_automatic_one(timeout := 120000) -> void:
	# every switch OFF (strike_back, interference, reanimation, parry_pick and versatile_defense are default ON)
	CoreActivation._choice_on = {"feat": false, "takedown_model": false, "wound_alloc": false, "interference": false, "strike_back": false, "reanimation": false, "parry_pick": false, "hero_morale": false, "versatile_defense": false}
	assert_bool(CoreActivation.any_choice_enabled()).is_false()
	_session({GUEST_PEER: 2})
	var sc := _scenario(2)
	assert_array(CoreActivation.pending_choices(_main, sc["shooter"], sc["t"])).is_empty()
	var out := {}
	_start(sc, out)
	await _finish(sc, out)
	assert_array(_frames_asking_for_the_choice()).override_failure_message("a switch that is off asked the owner").is_empty()
	assert_array(_wounds(sc["target"])).override_failure_message("the automatic landing changed: %s" % str(_wounds(sc["target"]))).is_equal([3, 3])


## ON: the probe names the volley's one group (and the shooter's own Dangerous test, unseen); the remote owner is asked - not the host - and its list is what lands.
func test_the_remote_owner_is_asked_and_its_answer_lands_once(timeout := 120000) -> void:
	_session({GUEST_PEER: 2})
	var sc := _scenario(2)
	var shooter: GameUnit = sc["shooter"]
	var target: GameUnit = sc["target"]
	assert_array(CoreActivation.pending_choices(_main, shooter, sc["t"])) \
		.is_equal(["wound_alloc:dangerous:%s:0" % shooter.unit_id, "wound_alloc:%s:%s:0" % [shooter.unit_id, target.unit_id]])
	var out := {}
	_start(sc, out)
	await _until(func() -> bool: return not _requests().is_empty() or out.has("r"))
	var asked := _frames_asking_for_the_choice()
	assert_int(asked.size()).override_failure_message("the owner was not asked exactly once: %s" % str(_net.sent)).is_equal(1)
	if asked.is_empty():
		return
	assert_int(int(asked[0]["to"])).override_failure_message("the host answered for a remote owner").is_equal(GUEST_PEER)
	assert_str(str((asked[0]["p"] as Dictionary)["unit"])).is_equal(target.unit_id)
	assert_array(((asked[0]["p"] as Dictionary)["ask"]["choice"] as Dictionary)["options"]).is_equal(["slot:0", "slot:1", "slot:2"])
	assert_bool(_main._solo_model_pick.is_empty()).override_failure_message("the host opened a prompt").is_true()
	var req := int((asked[0]["p"] as Dictionary)["req"])
	_main._rpc_roll_result(req, [ALLOC])
	_main._rpc_roll_result(req, ["slot:0,slot:0,slot:0"])   # a stale second answer: refused, the first stands
	await _finish(sc, out)
	assert_array(_alive(target)).override_failure_message("the owner's list did not land: %s" % str(_alive(target))).is_equal([true, true, false])
	assert_array(_wounds(target)).is_equal([3, 3])
	assert_int(_frames_asking_for_the_choice().size()).override_failure_message("the choice was asked twice").is_equal(1)
	assert_bool((sc["t"] as Array).any(func(e: Dictionary) -> bool:
		return str(e["t"]) == "choice" and str(e["option"]) == ALLOC)).override_failure_message("the answer is not in the transcript").is_true()


## An answer that is not a list of the core's slots is no answer: the automatic landing stands. The core would refuse it.
func test_an_answer_outside_the_options_is_dropped_and_the_automatic_landing_stands(timeout := 120000) -> void:
	_session({GUEST_PEER: 2})
	var sc := _scenario(2)
	var out := {}
	_start(sc, out)
	await _until(func() -> bool: return not _requests().is_empty() or out.has("r"))
	assert_int(_requests().size()).override_failure_message("the owner was not asked").is_equal(1)
	if _requests().is_empty():
		return
	_main._rpc_roll_result(int((_requests()[0]["p"] as Dictionary)["req"]), ["slot:2,slot:9"])
	await _finish(sc, out)
	assert_array(_wounds(sc["target"])).is_equal([3, 3])
	assert_bool((sc["t"] as Array).any(func(e: Dictionary) -> bool: return str(e["t"]) == "choice")).is_false()


## Nobody answers in time: the automatic landing, with exactly one battle-log line.
func test_a_silent_owner_leaves_the_automatic_landing_with_one_line(timeout := 120000) -> void:
	_session({GUEST_PEER: 2})
	_main._owner_roll_timeout_s = 0.2
	var sc := _scenario(2)
	var since: int = _main.battle_log.entries().size()
	var out := {}
	_start(sc, out)
	await _finish(sc, out)
	assert_int(_frames_asking_for_the_choice().size()).is_equal(1)
	assert_array(_wounds(sc["target"])).is_equal([3, 3])
	var text := _log_text(since)
	assert_int(text.count("no answer to the wound allocation")).override_failure_message(text).is_equal(1)


## An AI owner is answered automatic without a word on the wire or a prompt (a human on this machine is prompted: below).
func test_an_ai_owner_is_answered_automatic(timeout := 120000) -> void:
	_session({GUEST_PEER: 2})
	_main.solo_ai_slots = {2: true}   # seat 2 is NACHTMAHR's
	var sc := _scenario(2)
	var out := {}
	_start(sc, out)
	await _finish(sc, out)
	assert_array(_requests()).override_failure_message("an AI owner was asked over the wire").is_empty()
	assert_bool(_main._solo_model_pick.is_empty()).override_failure_message("a prompt opened for an AI owner").is_true()
	assert_array(_wounds(sc["target"])).is_equal([3, 3])


## The one test an answer passes: an option of the choice, or - the wound allocation only - a list of them.
func test_answer_fits_is_one_option_or_a_slot_list_for_the_wound_allocation() -> void:
	var options := ["slot:0", "slot:1", "slot:2"]
	assert_bool(CoreActivation.answer_fits("wound_alloc:a:b:0", options, "slot:2,slot:2,slot:1")).is_true()
	assert_bool(CoreActivation.answer_fits("wound_alloc:a:b:0", options, "slot:1")).is_true()
	for bad in ["", "b", "slot:3", "slot:0,slot:3", "slot:0,,slot:1"]:
		assert_bool(CoreActivation.answer_fits("wound_alloc:a:b:0", options, bad)).override_failure_message(bad).is_false()
	assert_bool(CoreActivation.answer_fits("takedown_model:a:b", options, "slot:1")).is_true()
	assert_bool(CoreActivation.answer_fits("takedown_model:a:b", options, "slot:0,slot:1")).override_failure_message("a list is no Takedown pick").is_false()


## ---- P4.D-24: the prompt answers the choice ----

## The owner's clicks, fed whenever the prompt waits: a model index, or -1 = right-click. `seen` gets the models' wounds at
## every feed - the state the prompt left behind before the NEXT click, i.e. what a preview must not have touched.
func _feed_clicks(target: GameUnit, clicks: Array, seen: Array, rebatch := false) -> void:
	var timer := Timer.new()
	timer.wait_time = 0.05
	_main.add_child(timer)
	var queue := clicks.duplicate()
	timer.timeout.connect(func() -> void:
		if _main._solo_model_pick.is_empty() or queue.is_empty() or not (_main._solo_model_pick["outcome"] as Array).is_empty():
			return
		seen.append(target.models.map(func(m: ModelInstance) -> int: return m.wounds_current))
		var i := int(queue.pop_front())
		(_main._solo_model_pick["outcome"] as Array).append({} if i < 0 else {"unit": target, "index": i})
		if rebatch and seen.size() == 1:
			SoloHarness.instant(_main, true))
	timer.start()


func _alive(target: GameUnit) -> Array:
	return target.models.map(func(m: ModelInstance) -> bool: return m.is_alive)


## A human on THIS machine owns the target: each click only previews (no wound while the prompt waits), the clicked models
## in order are the answer, and the core lands exactly those wounds (slot 2 three times: the automatic order kills slot 0). The core
## names the three wounds, so the prompt closes after the third click, also for saves that were thrown before this call.
func test_a_local_owner_previews_each_click_and_the_core_lands_the_clicked_models(timeout := 120000) -> void:
	_session({GUEST_PEER: 2})
	var sc := _scenario(1)
	var target: GameUnit = sc["target"]
	var seen: Array = []
	_feed_clicks(target, [2, 2, 2, 1], seen)
	var out := {}
	_start(sc, out)
	await _finish(sc, out)
	assert_int(seen.size()).override_failure_message("the prompt did not close after 3 clicks: %s" % str(seen)).is_equal(3)
	for state in seen:
		assert_array(state).override_failure_message("a click wounded a model before the core landed it: %s" % str(seen)).is_equal([3, 3, 3])
	assert_array(_requests()).override_failure_message("a local owner was asked over the wire").is_empty()
	assert_array(_wounds(target)).override_failure_message("the clicked models did not take the wounds: %s" % str(_wounds(target))).is_equal([3, 3])
	assert_array(_alive(target)).is_equal([true, true, false])
	assert_bool((sc["t"] as Array).any(func(e: Dictionary) -> bool:
		return str(e["t"]) == "choice" and str(e["option"]) == "slot:2,slot:2,slot:2")).is_true()


## A right-click ends the list: the clicked wounds land first, the core's order takes the rest (the wounded model dies).
func test_a_right_click_ends_the_list_and_the_core_lands_the_rest(timeout := 120000) -> void:
	_session({GUEST_PEER: 2})
	var sc := _scenario(1)
	var target: GameUnit = sc["target"]
	_feed_clicks(target, [2, 2, -1], [])
	var out := {}
	_start(sc, out)
	await _finish(sc, out)
	assert_array(_alive(target)).override_failure_message("the clicked model must take the wounds first").is_equal([true, true, false])
	assert_bool((sc["t"] as Array).any(func(e: Dictionary) -> bool:
		return str(e["t"]) == "choice" and str(e["option"]) == "slot:2,slot:2")).is_true()


## p.15 Tough (rules epoch 137): while one Tough model stands wounded the prompt does not take another one (the core lists
## it in `tough_blocked`), says so with the unit's name and waits for the next click: the core never gets a list it refuses.
func test_the_prompt_does_not_take_a_second_tough_model_while_one_is_wounded(timeout := 120000) -> void:
	_session({GUEST_PEER: 2})
	var sc := _scenario(1)
	var target: GameUnit = sc["target"]
	var since: int = _main.battle_log.entries().size()
	var seen: Array = []
	_feed_clicks(target, [2, 2, 1, 2, -1], seen)
	var out := {}
	_start(sc, out)
	await _finish(sc, out)
	assert_bool((sc["t"] as Array).any(func(e: Dictionary) -> bool:
		return str(e["t"]) == "choice" and str(e["option"]) == "slot:2,slot:2,slot:2")).override_failure_message(
		str(sc["t"])).is_true()
	var text := _log_text(since)
	assert_str(text).contains("%s: not that model — the wounded one" % target.get_name())
	assert_str(text).contains("%s: the owner allocates 3 wounds" % target.get_name())
	assert_str(text).not_contains("wound_alloc:")
	assert_str(text).not_contains(target.unit_id + ":")
	assert_array(_alive(target)).is_equal([true, true, false])


## A list the core refuses can still arrive from the other machine: it is said by name, without internal ids, and the owner
## is asked again.
func test_a_list_the_core_refuses_is_said_by_name_and_asked_again(timeout := 120000) -> void:
	_session({GUEST_PEER: 2})
	var sc := _scenario(2)
	var target: GameUnit = sc["target"]
	var since: int = _main.battle_log.entries().size()
	var out := {}
	_start(sc, out)
	await _until(func() -> bool: return not _frames_asking_for_the_choice().is_empty() or out.has("r"))
	SoloHarness.roll_result(_main, int((_frames_asking_for_the_choice()[0]["p"] as Dictionary)["req"]), ["slot:2,slot:2,slot:1"])
	await _until(func() -> bool: return _frames_asking_for_the_choice().size() > 1 or out.has("r"))
	assert_int(_frames_asking_for_the_choice().size()).override_failure_message("the owner was not asked again").is_equal(2)
	SoloHarness.roll_result(_main, int((_frames_asking_for_the_choice()[1]["p"] as Dictionary)["req"]), [ALLOC])
	await _finish(sc, out)
	var text := _log_text(since)
	assert_str(text).contains("%s: that allocation is refused" % target.get_name())
	assert_str(text).contains("Tough, ").not_contains("p.15")
	assert_str(text).not_contains("wound_alloc:")
	assert_str(text).not_contains(target.unit_id + ":")
	assert_array(_alive(target)).is_equal([true, true, false])


## No click at all (right-click at once): no answer, the core's automatic order, as before this step.
func test_an_immediate_right_click_leaves_the_automatic_landing(timeout := 120000) -> void:
	_session({GUEST_PEER: 2})
	var sc := _scenario(1)
	_feed_clicks(sc["target"], [-1], [])
	var out := {}
	_start(sc, out)
	await _finish(sc, out)
	assert_array(_alive(sc["target"])).is_equal([false, true, true])
	assert_bool((sc["t"] as Array).any(func(e: Dictionary) -> bool: return str(e["t"]) == "choice")).is_false()


## A known wound count ends the prompt by itself, a click on a model the preview already took down is skipped (as the core
## skips a pick on a dead model), and nothing is wounded.
func test_a_counted_prompt_ends_itself_and_skips_a_previewed_dead_model(timeout := 120000) -> void:
	var wall: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Wall", "models": 3, "x_in": 12.0,
		"tough": 3}, true), {})
	var seen: Array = []
	_feed_clicks(wall, [2, 2, 2, 2, 1], seen)   # the 4th click on slot 2 is skipped; 4 wounds are placed
	var picks: Array = []
	var left: int = await _main._solo_prompt_wound_allocation(wall, 4, picks)
	assert_int(left).is_equal(0)
	assert_array(picks).is_equal([2, 2, 2, 1])
	assert_array(_wounds(wall)).override_failure_message("a preview wounded a model").is_equal([3, 3, 3])
	assert_bool(_main._solo_model_pick.is_empty()).is_true()


## The failed saves can outnumber the wounds the unit has left (5 one-wound models plus a joined Tough(3) Hero: 8
## wounds, 10 failed saves). The card asks for the 8 the unit has left and closes after the 8th click, never for a 9th.
func test_the_prompt_asks_for_what_the_unit_has_left_and_closes_after_it(timeout := 120000) -> void:
	var host: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Host", "models": 5, "x_in": 12.0,
		"tough": 1}, true), {})
	var hero: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Captain", "models": 1, "x_in": 12.5,
		"tough": 3}, true), {})
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	var clicks: Array = [[host, 0], [host, 1], [host, 2], [host, 3], [host, 4], [hero, 0], [hero, 0], [hero, 0], [null, -1]]
	var labels: Array = []
	var timer := Timer.new()
	timer.wait_time = 0.05
	_main.add_child(timer)
	timer.timeout.connect(func() -> void:
		if not SoloHarness.model_pick_open(_main) or clicks.is_empty():
			return
		if labels.is_empty():
			labels.append(WoundPromptFacade.prompt_text(_main))
		var next: Array = clicks[0]
		if SoloHarness.wound_pick(_main, next[0], int(next[1])):
			clicks.pop_front())
	timer.start()
	var picks: Array = []
	var left: int = await SoloHarness.prompt_wound_allocation(_main, host, 10, picks)
	timer.stop()
	timer.queue_free()
	assert_str(str(labels[0]) if not labels.is_empty() else "").override_failure_message(
		"the card must ask for the 8 wounds the unit has left").contains("Allocate 8 wounds")
	assert_int(left).override_failure_message("the card must close after the 8th click, not wait for a 9th").is_equal(0)
	assert_array(picks).override_failure_message("the 8 clicks must be the answer: %s" % str(picks)).is_equal([0, 1, 2, 3, 4, 5, 5, 5])
	assert_int(clicks.size()).override_failure_message("a 9th click was asked for: %s" % str(clicks)).is_equal(1)
	assert_bool(SoloHarness.model_pick_open(_main)).is_false()


## The owner's machine (another human's unit asked over `request_roll`) runs the prompt for the host's request and answers with
## the slot list; it wounds nothing itself - the host's core lands the wounds, this table sees them with the sync.
func test_the_owners_machine_answers_the_request_with_the_slot_list(timeout := 120000) -> void:
	_session({GUEST_PEER: 1})
	_net.my_slot = 2
	var wall: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Wall", "models": 3, "x_in": 12.0,
		"tough": 3}, true), {})
	var rq := {"req": 5, "rs": "s", "unit": wall.unit_id, "ask": {"choice": {"id": "wound_alloc:e2e_p1_Gun:%s:0" % wall.unit_id,
		"options": ["slot:0", "slot:1", "slot:2"], "wounds": 3}}}
	var seen: Array = []
	_feed_clicks(wall, [2, 2, 1, 2], seen)   # the third click is barred (p.15), the fourth counts
	await _main._rpc_request_roll(rq, GUEST_PEER)
	var results := _net.sent.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "roll_result")
	assert_int(results.size()).is_equal(1)
	assert_array((results[0]["p"] as Dictionary)["faces"]).is_equal([ALLOC])
	assert_array(_wounds(wall)).override_failure_message("the owner's machine wounded its own model").is_equal([3, 3, 3])


## The host's link drops while this table's card is open: the host sends its table again and asks again with the same id. The
## card goes with the old models and nobody has answered; the repeated question opens it on the rebuilt table. RED: the
## card's closing went out as an empty answer (the automatic pick stood) and the repeated question was dropped as a double.
func test_a_resync_leaves_the_card_unanswered_and_the_repeated_question_opens_it_again(timeout := 180000) -> void:
	_session({GUEST_PEER: 1})
	_wire_guest()
	var wall := _wall_of_table_objects()
	var id := wall.unit_id
	var rq := {"req": 6, "rs": "s", "unit": id, "ask": {"choice": {"id": "wound_alloc:e2e_p1_Gun:%s:0" % id,
		"options": ["slot:0", "slot:1", "slot:2"], "wounds": 3}}}
	var state: Dictionary = _main.save_manager.serialize_game_state()
	state["_host_version"] = _net.get_game_version()
	var answers := func() -> Array:
		return _net.sent.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "roll_result")
	_asks(rq)   # runs on: the card waits for a click
	await _wait_for_card()
	ArmyImportFlow.join(_main, state)   # runs on: this table is being rebuilt
	_asks(rq)   # the repeated question arrives during the rebuild
	var rebuilt: GameUnit = null
	for i in 600:
		rebuilt = _main.opr_army_manager.get_game_unit_by_id(id)
		if rebuilt != null and rebuilt != wall and SoloHarness.model_pick_open(_main):
			break
		await get_tree().create_timer(0.05).timeout
	assert_bool(rebuilt != null and rebuilt != wall and SoloHarness.model_pick_open(_main)).override_failure_message(
		"the question did not open again on the rebuilt table").is_true()
	assert_array(answers.call()).override_failure_message("the closed card went out as an answer").is_empty()
	var clicks: Array = [2, 2, 2]
	for i in 600:
		if not answers.call().is_empty():
			break
		if not clicks.is_empty() and SoloHarness.wound_pick(_main, rebuilt, int(clicks[0])):
			clicks.pop_front()
		await get_tree().create_timer(0.05).timeout
	assert_int(answers.call().size()).is_equal(1)
	assert_array((answers.call()[0]["p"] as Dictionary)["faces"]).is_equal([ALLOC])
	# An answer the player really gave is still replayed after a later rebuild, without a new card.
	await ArmyImportFlow.join(_main, state)
	_asks(rq)
	await _until(func() -> bool: return answers.call().size() == 2)
	assert_int(answers.call().size()).is_equal(2)
	assert_array((answers.call()[1]["p"] as Dictionary)["faces"]).is_equal([ALLOC])
	assert_bool(SoloHarness.model_pick_open(_main)).is_false()


## This table's own link drops: the host answers for the absent player and asks nothing again. The card goes with the old
## models and nothing is sent or stored for it.
func test_a_resync_without_a_repeated_question_closes_the_card_and_sends_nothing(timeout := 180000) -> void:
	var asked := _guest_wound_question(7)
	_asks(asked.rq)
	await _wait_for_card()
	await ArmyImportFlow.join(_main, asked.state)
	for i in 5:
		await get_tree().process_frame
	assert_bool(SoloHarness.model_pick_open(_main)).override_failure_message("the old card stayed").is_false()
	assert_array(_answers()).override_failure_message("the closed card went out as an answer").is_empty()
	_asks(asked.rq)   # nothing was stored: the question is new
	await _wait_for_card()
	assert_bool(SoloHarness.model_pick_open(_main)).override_failure_message("an empty answer was replayed").is_true()
	assert_array(_answers()).is_empty()


## A late joiner is asked while its table is still being built: the question waits for the unit instead of being dropped
## as somebody else's.
func test_a_question_that_arrives_during_the_join_waits_for_the_unit(timeout := 180000) -> void:
	var asked := _guest_wound_question(8)
	_main.opr_army_manager.game_units.clear()   # the joiner has no unit yet
	ArmyImportFlow.join(_main, asked.state)
	_asks(asked.rq)
	await _wait_for_card()
	assert_bool(SoloHarness.model_pick_open(_main)).override_failure_message("the question was dropped").is_true()


## The other table clicks: a pushed model's spot is one too, and the rebuild drops it with the models. Same rule as the wounds.
func test_a_resync_leaves_a_push_pick_unanswered_and_it_is_asked_again(timeout := 180000) -> void:
	var asked := _guest_wound_question(9)
	var rq: Dictionary = asked.rq
	rq["ask"] = {"choice": {"id": "push_to:e2e_p1_Gun:%s" % asked.unit.unit_id, "options": []}}
	_asks(rq)
	await _until(func() -> bool: return not CoreActivation.push_pick.is_empty())
	ArmyImportFlow.join(_main, asked.state)
	_asks(rq)
	await _until(func() -> bool:
		return not CoreActivation.push_pick.is_empty() and CoreActivation.push_pick.get("target") != asked.unit)
	assert_array(_answers()).override_failure_message("the dropped pick went out as an answer").is_empty()
	assert_bool(CoreActivation.skip_push_pick()).override_failure_message("the pick did not open again").is_true()
	await _until(func() -> bool: return not _answers().is_empty())
	assert_array((_answers()[0]["p"] as Dictionary)["faces"]).is_equal(["skip"])


## A dialog holds no model: it stays through the rebuild, the repeated question opens no second one, and it answers once.
func test_a_dialog_stays_through_a_resync_and_answers_once(timeout := 180000) -> void:
	var asked := _guest_wound_question(10)
	var rq: Dictionary = asked.rq
	rq["ask"] = {"choice": {"id": "hero_morale:%s" % asked.unit.unit_id, "options": ["unit", "hero"]}}
	var cards := func() -> Array:
		return _main.get_children().filter(func(c: Node) -> bool: return c is PromptCard and not c.is_queued_for_deletion())
	_asks(rq)
	await _until(func() -> bool: return cards.call().size() == 1)
	ArmyImportFlow.join(_main, asked.state)
	_asks(rq)
	await _until(func() -> bool: return not _main.save_manager.is_restore_in_flight())
	await get_tree().create_timer(0.2).timeout
	assert_array(_answers()).is_empty()
	assert_int(cards.call().size()).override_failure_message("the dialog went, or a second one opened").is_equal(1)
	(cards.call()[0] as PromptCard).resolve(false)
	await _until(func() -> bool: return not _answers().is_empty())
	assert_array((_answers()[0]["p"] as Dictionary)["faces"]).is_equal(["unit"])


## The "Place the rest" dialog stays through a rebuild, but the unit behind it is a new one: its figures are read again.
## RED: a script error on the freed figure, and the player could not place.
func test_place_the_rest_after_a_resync_places_on_the_rebuilt_table(timeout := 180000) -> void:
	var asked := _guest_wound_question(13)
	var rq: Dictionary = asked.rq
	rq["ask"] = {"choice": {"id": "push_replace:%s" % asked.unit.unit_id, "options": ["pushed:0"]}}
	var cards := func() -> Array:
		return _main.get_children().filter(func(c: Node) -> bool: return c is PromptCard and not c.is_queued_for_deletion())
	_asks(rq)
	await _until(func() -> bool: return cards.call().size() == 1)
	await ArmyImportFlow.join(_main, asked.state)
	(cards.call()[0] as PromptCard).resolve(true)   # "I place"
	await _until(func() -> bool: return not CoreActivation.replace_pick.is_empty() or not _answers().is_empty())
	assert_bool(not CoreActivation.replace_pick.is_empty() and CoreActivation.replace_pick.get("unit") != asked.unit) \
		.override_failure_message("the player cannot place on the rebuilt table").is_true()
	CoreActivation.finish_replace_pick(false)
	await _until(func() -> bool: return not _answers().is_empty())


## The host's Second Wind question and its withdrawal during a rebuild are handed on in order: no card is left for a round
## that is over. The question alone does open its card afterwards.
func test_a_withdrawn_second_wind_question_leaves_no_card_after_a_rebuild(timeout := 180000) -> void:
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	var asked := _guest_wound_question(14)
	var cards := func() -> int:
		return _main.get_children().filter(func(c: Node) -> bool: return c is PromptCard and not c.is_queued_for_deletion() \
				and (c as PromptCard).title.begins_with("Second Wind")).size()
	var question := {"slot": 2, "round": 1, "units": [asked.unit.unit_id]}
	for withdrawn: bool in [false, true]:
		ArmyImportFlow.join(_main, asked.state)
		_frame("rules_state", {"level": RulesAutomation.Level.AUTOMATIC, "wants": [1, 2], "line": ""})   # the rebuild applies the room level the question needs
		_frame("second_wind_request", question)
		if withdrawn:
			_frame("second_wind_close", {})
		await _until(func() -> bool: return not _main.save_manager.is_restore_in_flight())
		await get_tree().create_timer(0.4).timeout
		assert_int(cards.call()).override_failure_message("withdrawn=%s" % withdrawn).is_equal(0 if withdrawn else 1)
		SecondWindPrompt.close(_main)
		await get_tree().create_timer(0.4).timeout


## A tray roll is no card: the dice fall once, whatever the table does meanwhile.
func test_a_tray_roll_during_a_resync_is_thrown_and_sent_once(timeout := 180000) -> void:
	var asked := _guest_wound_question(11)
	var rq: Dictionary = {"req": 11, "rs": "s", "unit": asked.unit.unit_id, "count": 3, "target": 4, "kind": "morale",
		"purpose": "probe"}
	_asks(rq)
	ArmyImportFlow.join(_main, asked.state)
	_asks(rq)
	await _until(func() -> bool: return not _main.save_manager.is_restore_in_flight() and not _answers().is_empty())
	await get_tree().create_timer(1.0).timeout
	var faces := _answers().map(func(f: Dictionary) -> Array: return (f["p"] as Dictionary)["faces"])
	assert_bool(not faces.is_empty() and faces[0].size() == 3 and faces.all(func(f: Array) -> bool: return f == faces[0])) \
		.override_failure_message("thrown again or not at all: %s" % str(faces)).is_true()


## A guest table with a Tough unit of its own, the host's wound question for it, and the state the host would send.
func _guest_wound_question(req: int) -> Dictionary:
	_session({GUEST_PEER: 1})
	_wire_guest()
	var wall := _wall_of_table_objects()
	var state: Dictionary = _main.save_manager.serialize_game_state()
	state["_host_version"] = _net.get_game_version()
	return {"unit": wall, "state": state, "rq": {"req": req, "rs": "s", "unit": wall.unit_id, "ask": {"choice": {
		"id": "wound_alloc:e2e_p1_Gun:%s:0" % wall.unit_id, "options": ["slot:0", "slot:1", "slot:2"], "wounds": 3}}}}


## A second drop in the middle of a rebuild frees the restore lock on a half-built table: what was held is not run there.
func test_a_link_drop_throws_away_what_was_held(timeout := 120000) -> void:
	var asked := _guest_wound_question(12)
	var rebuilding := [true]
	_net.table_rebuilding = func() -> bool: return rebuilding[0]
	_net._on_raw_command(1, MPCommand.encode("rpc", 1, {"m": "sync_model_wounds", "a": [asked.unit.unit_id, 0, 1, true]}))
	ArmyImportFlow.link_lost(_main)
	rebuilding[0] = false
	await get_tree().create_timer(0.2).timeout
	assert_array(_wounds(asked.unit)).is_equal([3, 3, 3])


## A cancelled wound question is the core's fallback: close the prompt and its strip, send no answer, and let
## the very next left click select again instead of being swallowed by a question nobody waits for.
func test_request_cancelled_closes_the_wound_prompt_and_frees_the_next_click(timeout := 120000) -> void:
	var asked := _guest_wound_question(21)
	var rq: Dictionary = asked["rq"]
	_asks(rq)
	await _wait_for_card()
	assert_bool(SoloHarness.model_pick_open(_main)).is_true()
	assert_bool(WoundPromptFacade.strip_visible(_main)).override_failure_message(
		"the wound allocation strip did not open").is_true()
	await _runner.simulate_frames(2)   # the freshly spawned bodies enter the physics space first
	var pt := WoundPromptFacade.pick_point(_main, asked.unit)
	assert_vector(pt).is_not_equal(Vector2.INF)
	if pt == Vector2.INF:
		return
	_router.cancel_on_wire(int(rq["req"]), str(rq["rs"]), 1)
	await get_tree().create_timer(0.2).timeout
	assert_bool(SoloHarness.model_pick_open(_main)).override_failure_message(
		"the cancelled wound question stayed open").is_false()
	assert_bool(WoundPromptFacade.strip_visible(_main)).override_failure_message(
		"the allocation strip stayed on screen after its question was cancelled").is_false()
	assert_array(_answers()).override_failure_message(
		"a cancelled wound question sent an answer").is_empty()
	E2EBoot.motion_canvas(_main.get_viewport(), pt)
	E2EBoot.click_canvas(_main.get_viewport(), pt, true)
	await _runner.simulate_frames(2)
	E2EBoot.click_canvas(_main.get_viewport(), pt, false)
	await _runner.simulate_frames(8)
	var clicked_model := false
	for m in asked.unit.models:
		if _main.object_manager.get_selected_objects().has((m as ModelInstance).node):
			clicked_model = true
	assert_bool(clicked_model).override_failure_message(
		"the first left click after the cancelled question did not select its model: %s" % str(
			_main.object_manager.get_selected_objects().map(func(n: Node) -> String: return str(n.name)))).is_true()
	if SoloHarness.model_pick_open(_main):
		SoloHarness.press_deploy_ui_button(_main, "Auto-allocate the rest")
		await get_tree().create_timer(0.2).timeout


## This table as the guest's: seat 2, in the tree so it hands on what it held, its commands reaching main's router.
func _wire_guest() -> void:
	_net.my_slot = 2
	_main.add_child(_net)
	_net.table_rebuilding = _main.save_manager.is_restore_in_flight
	_router = OwnerResendHarness.new(_main)
	_net.command_received.connect(_router.route)


## The host's question, as it comes over the command channel.
func _asks(rq: Dictionary) -> void:
	_frame("request_roll", rq)


func _frame(type: String, payload: Dictionary) -> void:
	_net._on_raw_command(1, MPCommand.encode(type, 1, payload))


## Seat 2's three Tough(3) models as real table objects: only those are rebuilt from the state on the wire.
func _wall_of_table_objects() -> GameUnit:
	var wall: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Wall", "models": 3, "x_in": 12.0,
		"tough": 3}, true), {})
	for i in wall.models.size():
		var m: ModelInstance = wall.models[i]
		var node: Node3D = _main.opr_army_manager.create_model_from_properties(wall.unit_properties)
		_main.object_manager.add_child(node)
		node.global_position = m.node.global_position
		node.add_to_group("selectable")
		node.add_to_group("miniature")
		node.set_meta("game_unit", wall)
		node.set_meta("model_instance", m)
		node.set_meta("model_index", i)
		node.set_meta("network_id", 9100 + i)
		m.node.queue_free()
		m.node = node
		m.model_index = i
	return wall


func _answers() -> Array:
	return _net.sent.filter(func(f: Dictionary) -> bool: return str(f["t"]) == "roll_result")


## A rebuild lays the battle map first.
func _wait_for_card() -> void:
	await _until(func() -> bool: return SoloHarness.model_pick_open(_main))


## The core counts the wounds to place (after every ignore roll) and the driver hands its number to the remote owner's prompt: three saves
## fail here, one wound is ignored.
func test_the_remote_owner_is_told_how_many_wounds_to_place(timeout := 120000) -> void:
	_session({GUEST_PEER: 2})
	var shooter: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Gun", "models": 3, "x_in": 0.0}, true), {})
	var wall: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Wall", "models": 3, "x_in": 12.0,
		"tough": 3}, true), {})
	var core := FakeCore.new()
	core.answers = [
		{"step": "need_roll", "index": 0, "faces": 3, "kind": "defense", "count": 3, "target": 4, "owner": "Wall",
			"owner_key": wall.unit_id, "lines": [], "landings": []},
		{"step": "need_choice", "id": "wound_alloc:%s:%s:0" % [shooter.unit_id, wall.unit_id],
			"options": ["slot:0", "slot:1", "slot:2"], "owner": wall.unit_id, "wounds": 2}]
	var sc := auto_free(FakeSolo.new()) as SoloController
	sc.fake_core = core
	_main.solo_controller = sc
	var out := {}
	var run := func() -> void:
		out["r"] = await CoreActivation.drive(_main, 1, shooter, [{"t": "begin"}], false)
	run.call()
	await _until(func() -> bool: return _requests().size() >= 1)
	_main._rpc_roll_result(int((_requests()[0]["p"] as Dictionary)["req"]), [1, 2, 3])
	await _until(func() -> bool: return _requests().size() >= 2)
	var ask: Dictionary = ((_requests()[1]["p"] as Dictionary)["ask"] as Dictionary).get("choice", {})
	assert_int(int(ask.get("wounds", -1))).override_failure_message("the choice ask: %s" % str(_requests())).is_equal(2)
	_main._rpc_roll_result(int((_requests()[1]["p"] as Dictionary)["req"]), ["slot:0"])
	await _until(func() -> bool: return out.has("r"))
	assert_bool(out.has("r")).is_true()


## ---- D-PAR1 cast wound allocation (run_casts, run_ai cast + volley, off switch) ----

func _cast_report(caster: GameUnit, spell: Dictionary, targets: Array, door := false) -> Dictionary:
	var cast := {"caster": caster, "caster_unit": caster, "name": str(spell["name"]), "spell": spell,
		"targets": targets, "boost": 0, "interference": 0, "base_target": 2, "threshold": int(spell.get("threshold", 1)),
		"owner_label": "AI (Mystic)", "interference_open": false, "boost_sources": [], "interference_sources": [],
		"conduit": null, "conduit_shaken": [], "pools": []}
	var report := {"action": AiDecision.Action.HOLD, "moved": false, "casts": [cast]}
	if door:
		report["cast_door"] = true
	return report


func _make_mixed_human_squad(seat: int, unit_name: String, x_in: float) -> GameUnit:
	var gu: GameUnit = ParityTable._make_unit(_main, SIDE.merged({
		"player": seat, "name": unit_name, "models": 8, "x_in": x_in}, true),
		{"name": "Rifle", "range_in": 24, "attacks": 1, "count": 8, "rules": []})
	var src: OPRApiClient.OPRUnit = gu.source_data
	src.size = 8
	var mg := OPRApiClient.OPRWeapon.new()
	mg.name = "Machinegun"
	mg.range_value = 30
	mg.attacks = 3
	mg.count = 2
	var ccw := OPRApiClient.OPRWeapon.new()
	ccw.name = "CCW"
	ccw.range_value = 0
	ccw.attacks = 1
	ccw.count = 8
	src.weapons.append(mg)
	src.weapons.append(ccw)
	src.weapons[0].count = 6
	EquipmentDistributor.distribute(gu, EquipmentDistributor.build_loadout(src), [])
	return gu


## Runs `CoreActivation.run_casts` deterministically: batch-seeded dice (`CAST_SEED` -> cast passes, 3 failed 6+ saves)
## roll on `_tray_rng`, then `roll_finnished` after the 2nd roll (cast + saves) flips batch OFF so `_solo_choice_local`
## opens the owner's `#172` prompt; the first fed click restores batch mode for any follow-up roll.
func _run_casts_seeded_prompt(caster: GameUnit, report: Dictionary, target: GameUnit, clicks: Array, seen: Array) -> bool:
	SoloHarness.instant(_main, true)
	_main.seed_tray_rng(CAST_SEED)
	var rolls := [0]
	var on_roll := func(_total: int) -> void:
		rolls[0] += 1
		if rolls[0] == 2:
			SoloHarness.instant(_main, false)
	_main.dice_roller_control.roll_finnished.connect(on_roll)
	_feed_clicks(target, clicks, seen, true)
	var took: bool = await CoreActivation.run_casts(_main, caster, report)
	if _main.dice_roller_control.roll_finnished.is_connected(on_roll):
		_main.dice_roller_control.roll_finnished.disconnect(on_roll)
	SoloHarness.instant(_main, false)
	return took


## D-PAR1: `CoreActivation.run_casts` opens `wound_alloc:<caster>:<target>:cast:0` for a local human Tough(3) defender,
## previews clicks without wounding, and lands the owner's chosen slots instead of the automatic slot-0 order.
func test_cast_wound_alloc_opens_in_run_casts_for_local_human_defender(timeout := 120000) -> void:
	var caster: GameUnit = ParityTable._make_unit(_main, CAST_MYSTIC, CAST_STAFF)
	var wall: GameUnit = ParityTable._make_unit(_main, SIDE.merged({
		"player": 1, "name": "Wall", "models": 3, "x_in": 8.0, "tough": 3}, true), {})
	var report := _cast_report(caster, PSYCHIC_BLAST, [wall])
	var cast_t: Array = [{"t": "begin"}, {"t": "casts"}] + CoreActivation.cast_inputs(report)
	assert_array(CoreActivation.pending_choices(_main, caster, cast_t)).override_failure_message(
		"run_casts transcript must probe cast wound_alloc").contains(
			["wound_alloc:%s:%s:cast:0" % [caster.unit_id, wall.unit_id]])
	caster.casts_current = 3
	caster.spend_caster_points(3)
	var seen: Array = []
	var took: bool = await _run_casts_seeded_prompt(caster, report, wall, [2, 2, 2, -1], seen)
	assert_bool(took).override_failure_message("run_casts did not take the cast").is_true()
	assert_int(seen.size()).override_failure_message(
		"local human defender was not prompted for 3 cast wounds: %s" % str(seen)).is_equal(3)
	for st in seen:
		assert_array(st).override_failure_message("preview wounded a model early: %s" % str(seen)).is_equal([3, 3, 3])
	assert_bool((wall.models[2] as ModelInstance).is_alive).override_failure_message(
		"owner-chosen slot 2 should die first; alive=%s wounds=%s" % [str(_alive(wall)), str(_wounds(wall))]).is_false()
	assert_bool((wall.models[0] as ModelInstance).is_alive).override_failure_message(
		"slot 0 should survive when owner puts wounds on slot 2").is_true()
	assert_array(_wounds(wall)).override_failure_message(
		"only slot 2 should take the 3 failed saves: %s" % str(_wounds(wall))).is_equal([3, 3])


## D-PAR1: `CoreActivation.run_ai` with `cast_door` opens BOTH `wound_alloc:<caster>:<target>:cast:0` (spell) AND
## `wound_alloc:<unit>:<target>:0` (volley) for the same human Tough(3) defender. Each prompt gets
## its own landing's wounds: the volley's one, never cast + volley (3).
func test_cast_and_volley_in_run_ai_open_both_wound_allocs_with_separate_counts(timeout := 120000) -> void:
	_session({GUEST_PEER: 1})
	_net.my_slot = 2
	_main.solo_ai_slots = {2: true}
	var caster: GameUnit = ParityTable._make_unit(_main, CAST_MYSTIC, CAST_RIFLE)
	var wall: GameUnit = ParityTable._make_unit(_main, SIDE.merged({
		"player": 1, "name": "Wall", "models": 3, "x_in": 8.0, "tough": 3}, true), {})
	var report := _cast_report(caster, PSYCHIC_BLAST, [wall], true)
	var shots: Array = []
	for pr in AiShooting.profiles_in_range([(caster.source_data as OPRApiClient.OPRUnit).weapons[0]], 8.0):
		shots.append({"member": caster, "quality": caster.get_quality(), "alive": caster.get_alive_count(),
			"max": caster.models.size(), "reach": float(CAST_RIFLE["range_in"]), "profile": pr})
	caster.casts_current = 3
	var h: int = CoreActivation.capture(_main)
	assert_int(h).is_greater(0)
	caster.spend_caster_points(3)
	SoloHarness.instant(_main, true)   # defender is remote (GUEST_PEER: 1), so batch mode keeps AI rolls 100% deterministic
	_main.seed_tray_rng(CAST_SEED)
	var out := {}
	var run := func() -> void:
		out["r"] = await CoreActivation.run_ai(_main, caster, report, wall, h, shots, true)
	run.call()
	var handled := {}
	var defense_rolls := 0
	var choices: Array = []
	var waited := 0.0
	while not out.has("r") and waited < 30.0:
		for f in _requests():
			var p: Dictionary = f["p"]
			var req := int(p["req"])
			if handled.has(req):
				continue
			handled[req] = true
			var ask: Dictionary = p.get("ask", {})
			if ask.has("choice"):
				var ch: Dictionary = ask["choice"]
				choices.append({"id": str(ch["id"]), "wounds": int(ch.get("wounds", -1))})
				var ans := "slot:2,slot:2" if choices.size() == 1 else "slot:2"   # p.15: the wounded slot 2 first
				SoloHarness.owner_roll_result(_main, req, [ans])
			else:
				defense_rolls += 1
				var n := int(p.get("count", 1))
				var faces: Array = []
				var fails := 2 if defense_rolls == 1 else 1
				for i in n:
					faces.append(1 if i < fails else 6)
				SoloHarness.owner_roll_result(_main, req, faces)
		await get_tree().create_timer(0.05).timeout
		waited += 0.05
	_main.solo_controller._core_node_ready().release(h)
	assert_bool(bool(out.get("r", false))).override_failure_message("run_ai failed: %s" % str(out)).is_true()
	assert_int(choices.size()).override_failure_message("expected 2 wound_alloc choices, got %s" % str(choices)).is_equal(2)
	if choices.size() == 2:
		assert_str(str((choices[0] as Dictionary)["id"])).is_equal(
			"wound_alloc:%s:%s:cast:0" % [caster.unit_id, wall.unit_id])
		assert_int(int((choices[0] as Dictionary)["wounds"])).override_failure_message(
			"cast wound_alloc count: %s" % str(choices)).is_equal(2)
		assert_str(str((choices[1] as Dictionary)["id"])).is_equal(
			"wound_alloc:%s:%s:0" % [caster.unit_id, wall.unit_id])
		assert_int(int((choices[1] as Dictionary)["wounds"])).override_failure_message(
			"volley wound_alloc must not double-count cast saves: %s" % str(choices)).is_equal(1)
	assert_array(_alive(wall)).override_failure_message(
		"chosen slots did not land across cast + volley: %s" % str(_wounds(wall))).is_equal([true, true, false])
	assert_array(_wounds(wall)).is_equal([3, 3])


## D-PAR1: mixed-loadout human defender opens `wound_alloc` in `run_casts`; multi-cast / multi-target probes skip AI
## targets; with `NML_ONE_CORE_CHOICE_WOUND_ALLOC=0` (switch OFF) nothing is probed and the core takes a damage spell at a
## human defender whose allocation matters (P4.D-27: the interim guard that held it is retired) - it lands its automatic order.
func test_cast_wound_alloc_mixed_loadout_probes_and_off_switch_takes_the_cast(timeout := 120000) -> void:
	var caster: GameUnit = ParityTable._make_unit(_main, CAST_MYSTIC, CAST_STAFF)
	var squad: GameUnit = _make_mixed_human_squad(1, "Squad", 8.0)
	var mate: GameUnit = ParityTable._make_unit(_main, SIDE.merged({
		"player": 1, "name": "Mate", "models": 3, "x_in": 10.0, "tough": 3}, true), {})
	var bot: GameUnit = ParityTable._make_unit(_main, SIDE.merged({
		"player": 2, "name": "Bot", "models": 3, "x_in": 4.0, "tough": 3}, true), {})
	var multi_t: Array = [{"t": "begin"}, {"t": "casts"},
		{"t": "cast", "seq": 0, "caster": caster.unit_id, "targets": [squad.unit_id, bot.unit_id]},
		{"t": "cast", "seq": 1, "caster": "hero_1", "targets": [squad.unit_id, mate.unit_id]}]
	assert_array(CoreActivation.pending_choices(_main, caster, multi_t)).is_equal([
		"wound_alloc:%s:%s:cast:0" % [caster.unit_id, squad.unit_id],
		"wound_alloc:hero_1:%s:cast:1" % squad.unit_id,
		"wound_alloc:hero_1:%s:cast:1" % mate.unit_id])
	# Switch ON: mixed-loadout 1W human defender opens wound_alloc prompt in run_casts and honours chosen model 7 (Machinegun).
	var report := _cast_report(caster, PSYCHIC_BLAST, [squad])
	caster.casts_current = 3
	caster.spend_caster_points(3)
	var seen: Array = []
	assert_bool(await _run_casts_seeded_prompt(caster, report, squad, [7, -1], seen)).is_true()
	assert_int(seen.size()).override_failure_message("mixed-loadout defender was not prompted: %s" % str(seen)).is_equal(2)
	assert_bool((squad.models[7] as ModelInstance).is_alive).override_failure_message(
		"owner-chosen mixed model 7 should die first").is_false()
	assert_int(squad.get_alive_count()).override_failure_message(
		"3 failed saves should remove 3 of 8 models").is_equal(5)
	# Switch OFF: no probe, and the dry probe takes the damage cast at the human defender as it takes a buff (no guard).
	CoreActivation._choice_on = {"feat": false, "takedown_model": false, "wound_alloc": false, "interference": true, "strike_back": true}
	assert_array(CoreActivation.pending_choices(_main, caster, multi_t)).is_empty()
	var dmg_report := _cast_report(caster, PSYCHIC_BLAST, [mate])
	var buff_report := _cast_report(caster, TERROR_SEEKER, [caster])
	caster.casts_current = 3
	var h: int = CoreActivation.capture(_main)
	caster.spend_caster_points(3)
	assert_bool(SoloHarness.probe_casts(_main, caster, dmg_report, h)).override_failure_message(
		"probe_casts must take a damage cast at a human defender when the wound_alloc switch is OFF").is_true()
	assert_bool(SoloHarness.probe_casts(_main, caster, buff_report, h)).override_failure_message(
		"probe_casts should still take non-damage buff when wound_alloc switch is OFF").is_true()
	_main.solo_controller._core_node_ready().release(h)


## Core door `NmlCore.wound_alloc_options` over a captured board handle: verifies legal next slots after partial picks,
## Hero-last blocking & unlock (GF/AoF v3.6.0 p. 14), Tough continuation lead/blocked via `sim::wounded_tough_lead`
## (including tied wounded Tough models with differing kits matching `chain_casualty_order`), epoch 137 vs 136 gate,
## kill-pip boundary, fail-closed refusal on bad handle/unit/negative pick, and zero handle leaks.
func test_core_wound_alloc_options_door_answers_hero_tough_and_fails_closed() -> void:
	var host: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Host", "models": 2, "x_in": 12.0,
		"tough": 1}, true), {})
	var hero: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Captain", "models": 1, "x_in": 12.5,
		"tough": 3}, true), {})
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	var wall: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Wall", "models": 3, "x_in": 16.0,
		"tough": 3}, true), {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 3, "rules": []})
	# Tied wounded Tough(3) models where slot 0 carries an extra rare weapon and slot 1 is plain:
	# single-source `wounded_tough_lead` (`chain_casualty_order`) MUST choose slot 1, not lowest index 0.
	var tied: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Tied", "models": 3, "x_in": 20.0,
		"tough": 3}, true), {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 3, "rules": []})
	var m0 := tied.models[0] as ModelInstance
	var m1 := tied.models[1] as ModelInstance
	m0.properties["weapons"] = [{"name": "Rifle"}, {"name": "Fusion Rifle"}]
	m0.properties["equipment"] = ["Banner"]
	m1.properties["weapons"] = [{"name": "Rifle"}]
	(tied.models[2] as ModelInstance).properties["weapons"] = [{"name": "Rifle"}]
	m0.wounds_current = 2
	m1.wounds_current = 2

	var core: Object = _main.solo_controller._core_node_ready()
	var live_before: int = int(core.live_handles())
	var h: int = CoreActivation.capture(_main)
	assert_int(h).is_greater(0)

	# Hero-last + unlock after partial picks depleting host models
	var o0: Dictionary = core.wound_alloc_options(h, host.unit_id, PackedInt64Array([]), AiActRecorder.rules_epoch, PackedInt64Array())
	assert_bool(bool(o0.get("ok", false))).is_true()
	assert_array(Array(o0["legal"])).is_equal([0, 1])
	assert_array(Array(o0["hero_blocked"])).is_equal([2])
	assert_array(Array(o0["kills"])).is_equal([0, 1])
	assert_int(int(o0["total_remaining"])).is_equal(5)
	assert_int(int(o0["tough_lead"])).is_equal(-1)

	var o_unlock: Dictionary = core.wound_alloc_options(h, host.unit_id, PackedInt64Array([0, 1]), AiActRecorder.rules_epoch, PackedInt64Array())
	assert_array(Array(o_unlock["legal"])).is_equal([2])
	assert_array(Array(o_unlock["hero_blocked"])).is_empty()
	assert_array(Array(o_unlock["kills"])).is_empty()
	assert_int(int(o_unlock["total_remaining"])).is_equal(3)

	# Tough priority (epoch 137 vs pre-137) + dead skip
	var ot1: Dictionary = core.wound_alloc_options(h, wall.unit_id, PackedInt64Array([2]), AiActRecorder.rules_epoch, PackedInt64Array())
	assert_int(int(ot1["tough_lead"])).is_equal(2)
	assert_array(Array(ot1["tough_blocked"])).is_equal([0, 1])
	var ot_old: Dictionary = core.wound_alloc_options(h, wall.unit_id, PackedInt64Array([2]), 136, PackedInt64Array())
	assert_int(int(ot_old["tough_lead"])).is_equal(-1)
	assert_array(Array(ot_old["tough_blocked"])).is_empty()
	var ot_dead: Dictionary = core.wound_alloc_options(h, wall.unit_id, PackedInt64Array([2, 2, 2, 2]), AiActRecorder.rules_epoch, PackedInt64Array())
	assert_array(Array(ot_dead["legal"])).is_equal([0, 1])
	assert_int(int(ot_dead["tough_lead"])).is_equal(-1)

	# From 199 the first pick places the question's Deadly wound whole; before, a pick was one wound.
	var deadly := PackedInt64Array([3, 2])
	var od: Dictionary = core.wound_alloc_options(h, wall.unit_id, PackedInt64Array([2]), 199, deadly)
	assert_array(Array(od["remaining"])).is_equal([3, 3, 0])
	assert_array(Array(od["tough_blocked"])).is_empty()
	assert_int(int(od["deals"])).is_equal(2)
	var od_old: Dictionary = core.wound_alloc_options(h, wall.unit_id, PackedInt64Array([2]), 198, deadly)
	assert_array(Array(od_old["remaining"])).is_equal([3, 3, 2])
	assert_int(int(od_old["deals"])).is_equal(1)

	# Tied pre-wounded Tough models: cheaper kit (slot 1) leads, NOT lowest index (slot 0)
	var o_tied: Dictionary = core.wound_alloc_options(h, tied.unit_id, PackedInt64Array([]), AiActRecorder.rules_epoch, PackedInt64Array())
	assert_int(int(o_tied["tough_lead"])).override_failure_message("must follow chain_casualty_order, not lowest index").is_equal(1)
	assert_array(Array(o_tied["tough_blocked"])).is_equal([0, 2])

	# Fail-closed on unknown handle, unknown unit, or negative pick
	var bad_h: Dictionary = core.wound_alloc_options(999999, host.unit_id, PackedInt64Array([]), AiActRecorder.rules_epoch, PackedInt64Array())
	assert_bool(bad_h.is_empty()).is_true()
	assert_str(str(core.last_error())).contains("not live")
	var bad_u: Dictionary = core.wound_alloc_options(h, "no_such_unit", PackedInt64Array([]), AiActRecorder.rules_epoch, PackedInt64Array())
	assert_bool(bad_u.is_empty()).is_true()
	assert_str(str(core.last_error())).contains("unknown unit")
	var bad_p: Dictionary = core.wound_alloc_options(h, host.unit_id, PackedInt64Array([-1]), AiActRecorder.rules_epoch, PackedInt64Array())
	assert_bool(bad_p.is_empty()).is_true()
	assert_str(str(core.last_error())).contains("negative")

	core.release(h)
	assert_int(int(core.live_handles())).is_equal(live_before)


## Live prompt via `NmlCore.wound_alloc_options`: refuses clicks on a joined hero while any host model stands (logging
## the exact rule-cite line each time), then immediately unlocks the hero once prior clicks deplete all host models.
func test_prompt_refuses_joined_hero_while_host_stands_then_unlocks_hero(timeout := 120000) -> void:
	var host: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Host", "models": 2, "x_in": 12.0,
		"tough": 1}, true), {})
	var hero: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Captain", "models": 1, "x_in": 12.5,
		"tough": 3}, true), {})
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	var since: int = _main.battle_log.entries().size()
	var clicks: Array = [[hero, 0], [host, 0], [hero, 0], [host, 1], [hero, 0], [null, -1]]
	var timer := Timer.new()
	timer.wait_time = 0.05
	_main.add_child(timer)
	timer.timeout.connect(func() -> void:
		if clicks.is_empty() or not SoloHarness.model_pick_open(_main):
			return
		var next: Array = clicks[0]
		if SoloHarness.wound_pick(_main, next[0], int(next[1])):
			clicks.pop_front())
	timer.start()
	var picks: Array = []
	var left: int = await SoloHarness.prompt_wound_allocation(_main, host, 4, picks)
	timer.stop()
	timer.queue_free()
	assert_int(left).is_equal(1)
	assert_array(picks).override_failure_message("hero clicks must be blocked until both host models fall").is_equal([0, 1, 2])
	var text := _log_text(since)
	assert_int(text.count("Captain is part of Host — its own models take wounds first")).override_failure_message(text).is_equal(2)
	assert_array(_wounds(host)).is_equal([1, 1])
	assert_array(_wounds(hero)).is_equal([3])


## Live prompt cancellation via the "Auto-allocate the rest" banner button on an open prompt (`wounds = 0`):
## initial budget comes from `NmlCore.wound_alloc_options.total_remaining` (9 across three Tough(3) models),
## one click reduces it to 8, and pressing the button closes the prompt cleanly without wounding any model.
func test_prompt_cancellation_by_button_and_open_budget(timeout := 120000) -> void:
	var wall: GameUnit = ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Wall", "models": 3, "x_in": 12.0,
		"tough": 3}, true), {})
	var step := [0]
	var timer := Timer.new()
	timer.wait_time = 0.05
	_main.add_child(timer)
	timer.timeout.connect(func() -> void:
		if not SoloHarness.model_pick_open(_main):
			return
		if step[0] == 0 and SoloHarness.wound_pick(_main, wall, 2):
			step[0] = 1
		elif step[0] == 1 and SoloHarness.press_deploy_ui_button(_main, "Auto-allocate the rest"):
			step[0] = 2)
	timer.start()
	var picks: Array = []
	var left: int = await SoloHarness.prompt_wound_allocation(_main, wall, 0, picks)
	timer.stop()
	timer.queue_free()
	assert_int(step[0]).override_failure_message("cancel button was not pressed").is_equal(2)
	assert_array(picks).is_equal([2])
	assert_int(left).override_failure_message("open budget 9 minus 1 click must leave 8").is_equal(8)
	assert_bool(SoloHarness.model_pick_open(_main)).is_false()
	assert_array(_wounds(wall)).is_equal([3, 3, 3])
