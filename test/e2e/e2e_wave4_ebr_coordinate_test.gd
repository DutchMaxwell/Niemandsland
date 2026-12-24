extends GdUnitTestSuite
## E2E — the wave-4 army-book rules, driven on the REAL main.tscn:
##
##   • Extended Buff Range  "If this unit is within 24" of another friendly unit with this rule that
##                           has a Hero in it, then that Hero may use special rules that allow it to
##                           pick friendly units within 12" (except for spells) on this unit as if it
##                           was in range."
##   • Coordinate           "At the end of this unit's activation, another friendly unit within 12"
##                           that hasn't activated yet may be activated immediately. May not be used
##                           if this unit was activated via Coordinate."
##
## MAINTAINER RULINGS under test: one living carrier model is enough to relay; a bearer that died
## during its own activation hands nothing off; reserve units are invisible to the hand-off; the
## relay is exactly ONE hop and Coordinate never chains past two activations.
##
## It also covers the wave's side finding: the whole Utility-Buff GIVER family was AI-only, so a
## human player's buff simply never happened. The human path is asserted here too.
##
## Every core claim carries its ROT case — the same machinery must REFUSE one step away (no Hero in
## the relay, a spell instead of a buff, an already-activated receiver, a dead bearer). No assertion
## sits behind a dice roll: relay reach, hand-off legality and the reply bookkeeping are all
## deterministic state code.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)   # no dialogs, no physics tray in a headless sweep


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## Register a fixture unit with the army manager and stamp the book that actually FIELDS the wave-4
## rules — the registry gate is system-scoped, so an unstamped unit resolves no primitive at all.
func _reg(u: GameUnit, rules: Array) -> GameUnit:
	u.unit_properties["game_system"] = "gf"
	u.unit_properties["faction_folder"] = "human_defense_force"
	u.unit_properties["special_rules"] = rules
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _at(inches_x: float) -> Vector3:
	return Vector3(inches_x * INCH, 0.0, 0.0)


## A three-model line at `inches_x`. The buff's value proxy picks the BIGGEST unit, so the relay
## target has to out-value the one-model Hero that is buffing (a hero may legally buff itself).
func _line(inches_x: float) -> Array:
	return [_at(inches_x), _at(inches_x + 1.2), _at(inches_x + 2.4)]


func _log_text() -> String:
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


func _mods_on(u: GameUnit) -> Array:
	return _main._solo_spell_mods.get(u.get_instance_id(), [])


class CoordinateProbe:
	var real := AiEv.core
	var args: Array = []
	var keep_offer := false

	func rules_primitive_rows(printed, grants, primitive, lookup) -> Array:
		return real.rules_primitive_rows(printed, grants, primitive, lookup)

	func activation_set(ids, rows, epoch) -> Dictionary:
		return real.activation_set(ids, rows, epoch)

	func melee_gap(a, b, reach, epoch) -> PackedFloat64Array:
		return real.melee_gap(a, b, reach, epoch)

	func rules_combined_alive(view) -> int:
		return real.rules_combined_alive(view)

	func coordinate_receivers(alive, bearer, reach, gaps) -> PackedInt64Array:
		if keep_offer:
			return real.coordinate_receivers(alive, bearer, reach, gaps)
		args = [alive, bearer, reach, gaps.size()]
		return PackedInt64Array([2, 1])

	func coordinate_refusal(_alive, _via, _size, _shaken, _epoch) -> String:
		return "chain"

	func coordinate_reservation(_ids, _chosen, _ai) -> Dictionary:
		return {}


func _replies() -> int:
	return _main._solo_pending_replies


func _pick(bearer: GameUnit, receiver: GameUnit) -> void:
	await _main._solo_coordinate_pick(bearer, receiver)


func test_a_refused_coordinate_pick_neither_stamps_nor_books_a_reply() -> void:
	var bearer := _reg(E2EBoot.make_unit(_main, 1, "Officer", [_at(0.0)]), ["Coordinate"])
	var receiver := _reg(E2EBoot.make_unit(_main, 1, "Friend", [_at(5.0)]), [])
	var far := _reg(E2EBoot.make_unit(_main, 1, "Far", [_at(25.0)]), [])
	bearer.activate(1)
	SoloHarness.hold_ai_reply(_main)
	await _pick(bearer, far)
	assert_bool(far.was_activated_via_coordinate()).is_false()
	var probe := CoordinateProbe.new()
	probe.keep_offer = true
	AiEv.core = probe
	await _pick(bearer, receiver)
	AiEv.core = probe.real
	assert_bool(receiver.was_activated_via_coordinate()).is_false()
	assert_int(_replies()).is_zero()
	SoloHarness.hold_ai_reply(_main, false)


func test_coordinate_offer_uses_the_core_order_and_refusal_without_refiltering() -> void:
	var sc: SoloController = _main.solo_controller
	var bearer := _reg(E2EBoot.make_unit(_main, 2, "Officer", [_at(0.0)]), ["Coordinate"])
	var near := _reg(E2EBoot.make_unit(_main, 2, "Near", [_at(5.0)]), [])
	var far := _reg(E2EBoot.make_unit(_main, 2, "Far", [_at(24.0)]), [])
	var probe := CoordinateProbe.new()
	AiEv.core = probe
	var offered := sc.coordinate_candidates(bearer)
	var why := SoloController.coordinate_refusal(true, false, offered.size())
	AiEv.core = probe.real
	assert_array(probe.args).is_equal([true, 0, 12.0, 3])
	assert_array(offered).is_equal([far, near])
	assert_str(why).is_equal("chain")


## Hand-written offers pin receiver order independently of the AI ranking and the human menu.
func _compare_coordinate(sc: SoloController, bearer: GameUnit, expected: Array, reason: String) -> void:
	var alive := not bearer.is_destroyed()
	var via := bearer.was_activated_via_coordinate()
	var actual := sc.coordinate_candidates(bearer)
	assert_array(actual).is_equal(expected)
	assert_str(SoloController.coordinate_refusal(alive, via, actual.size())).is_equal(reason)


func test_coordinate_accepts_the_exact_edge_and_excludes_the_bearer() -> void:
	var gaps := PackedFloat64Array([12.0, 0.0, 12.000001])
	var indices: PackedInt64Array = CoreActivation.rules_core().coordinate_receivers(true, 1, 12.0, gaps)
	assert_array(Array(indices)).is_equal([0])


func test_coordinate_core_matches_offer_order_tie_and_chain_refusal() -> void:
	var sc: SoloController = _main.solo_controller
	var bearer := _reg(E2EBoot.make_unit(_main, 2, "Officer", [_at(0.0)]), ["Coordinate"])
	var first := _reg(E2EBoot.make_unit(_main, 2, "Zulu", [_at(8.0)]), [])
	var second := _reg(E2EBoot.make_unit(_main, 2, "Alpha", [_at(-8.0)]), [])
	_reg(E2EBoot.make_unit(_main, 2, "Distant", [_at(24.0)]), [])
	_compare_coordinate(sc, bearer, [first, second], "")
	bearer.activate(1)
	assert_float(sc.activation_payoff(first)).is_equal(sc.activation_payoff(second))
	assert_bool(sc.coordinate_candidate(bearer) == first).is_true()
	bearer.mark_activated_via_coordinate()
	_compare_coordinate(sc, bearer, [first, second], "chain")
	first.activate(1)
	second.unit_properties["ambush_reserve"] = true
	_compare_coordinate(sc, bearer, [], "chain")
	bearer.reset_activation()
	_compare_coordinate(sc, bearer, [], "none")
	bearer.mark_activated_via_coordinate()
	bearer.models[0].is_alive = false
	_compare_coordinate(sc, bearer, [], "dead")


# === 1. Extended Buff Range ======================================================================

## NACHTMAHR's hand-off: the bearer ends its activation, names a friend within 12", and that friend
## activates in the SAME beat — stamped, so it cannot hand off again.
func test_coordinate_hands_the_activation_straight_to_a_friend() -> void:
	var bearer := _reg(E2EBoot.make_unit(_main, 2, "Comms Team", [_at(0.0)]), ["Coordinate"])
	var receiver := _reg(E2EBoot.make_unit(_main, 2, "Riflemen", [_at(8.0)]), [])
	_reg(E2EBoot.make_unit(_main, 1, "Raiders", [_at(30.0)]), [])   # something for the AI to look at
	bearer.activate(1)

	await _main._solo_try_coordinate_ai(bearer)

	assert_bool(receiver.is_activated) \
		.override_failure_message("\"may be activated immediately\" — the receiver acts inside the same beat") \
		.is_true()
	assert_bool(receiver.was_activated_via_coordinate()).is_true()
	var text := _log_text()
	assert_str(text) \
		.override_failure_message("rules-must-log: the hand-off needs its own line\n%s" % text) \
		.contains("Coordinate: Comms Team hands off to Riflemen")
	assert_str(text).contains("Riflemen activates immediately")
	await E2EBoot.settle(get_tree())


## The anti-chain clause: the receiver carries Coordinate too, and is refused a second hand-off.
func test_coordinate_stops_at_the_second_bearer() -> void:
	var bearer := _reg(E2EBoot.make_unit(_main, 2, "Comms Team", [_at(0.0)]), ["Coordinate"])
	var second := _reg(E2EBoot.make_unit(_main, 2, "Relay Team", [_at(8.0)]), ["Coordinate"])
	var third := _reg(E2EBoot.make_unit(_main, 2, "Riflemen", [_at(14.0)]), [])   # in 12" of the SECOND
	_reg(E2EBoot.make_unit(_main, 1, "Raiders", [_at(30.0)]), [])
	bearer.activate(1)

	await _main._solo_try_coordinate_ai(bearer)

	assert_bool(second.is_activated).is_true()
	assert_bool(third.is_activated) \
		.override_failure_message("a chain of three activations is exactly what the rule forbids") \
		.is_false()
	var text := _log_text()
	assert_str(text) \
		.override_failure_message("the stopped chain must be named, not silent\n%s" % text) \
		.contains("Coordinate: Relay Team was itself activated via Coordinate — the chain stops here")
	await E2EBoot.settle(get_tree())


## Maintainer ruling 2: a bearer wiped out during its own activation hands nothing off.
func test_coordinate_dead_bearer_hands_nothing_off() -> void:
	var bearer := _reg(E2EBoot.make_unit(_main, 2, "Comms Team", [_at(0.0)]), ["Coordinate"])
	var receiver := _reg(E2EBoot.make_unit(_main, 2, "Riflemen", [_at(8.0)]), [])
	bearer.activate(1)
	for m in bearer.models:
		(m as ModelInstance).is_alive = false

	await _main._solo_try_coordinate_ai(bearer)

	assert_bool(receiver.is_activated).is_false()
	assert_str(_log_text()).contains("Coordinate: Comms Team did not survive its own activation — no hand-off")


## Maintainer ruling 3: a unit still held in Ambush reserve is off the table and invisible to the
## hand-off — with nobody else in range the "may" lapses, and says so.
func test_coordinate_cannot_see_a_reserve_unit() -> void:
	var bearer := _reg(E2EBoot.make_unit(_main, 2, "Comms Team", [_at(0.0)]), ["Coordinate"])
	var hidden := _reg(E2EBoot.make_unit(_main, 2, "Infiltrators", [_at(8.0)]), ["Ambush"])
	hidden.unit_properties["ambush_reserve"] = true
	bearer.activate(1)

	await _main._solo_try_coordinate_ai(bearer)

	assert_bool(hidden.is_activated).is_false()
	assert_str(_log_text()).contains("Coordinate: Comms Team finds no un-activated friendly unit within 12\"")


func test_only_a_bypassed_live_receiver_loses_the_stamp(ending: String,
		test_parameters := [["receiver"], ["other"], ["dead"], ["reserve"]]) -> void:
	_main.seed_tray_rng(7)
	var bearer := _reg(E2EBoot.make_unit(_main, 1, "Officer", [_at(0.0)]), ["Coordinate"])
	var receiver := _reg(E2EBoot.make_unit(_main, 1, "Riflemen", [_at(8.0)]), [])
	var other := _reg(E2EBoot.make_unit(_main, 1, "Scouts", [_at(16.0)]), [])
	_reg(E2EBoot.make_unit(_main, 2, "Raiders", [_at(30.0)]), [])
	SoloHarness.hold_ai_reply(_main)
	bearer.activate(1)
	await _pick(bearer, receiver)
	assert_int(SoloHarness.coordinate_hold(_main)).is_equal(receiver.get_instance_id())
	assert_bool(receiver.was_activated_via_coordinate()).is_true()
	assert_int(_replies()).is_equal(1)

	match ending:
		"dead": receiver.models[0].is_alive = false
		"reserve": receiver.unit_properties["ambush_reserve"] = true
		"receiver": await SoloHarness.human_activation(_main, receiver)
		"other": await SoloHarness.human_activation(_main, other)
	assert_int(SoloHarness.coordinate_hold(_main)).is_zero()
	var bypass := ending == "other"
	assert_bool(receiver.unit_properties.has("activated_via_coordinate")).is_equal(not bypass)
	assert_bool(receiver.was_activated_via_coordinate()).is_equal(not bypass)
	var line := "Coordinate: the hand-off to Riflemen lapses — Scouts activated instead"
	assert_int(_log_text().count("lapses")).is_equal(int(bypass))
	assert_int(_log_text().count(line)).is_equal(int(bypass))
	assert_int(_replies()).is_equal(2 if bypass else 1)
	SoloHarness.hold_ai_reply(_main, false)


## THE BOOKKEEPING CLAIM: a human hand-off is TWO activations riding ONE owed AI reply. Counting it
## twice would push _solo_pending_replies past the human's real activation count and
## SoloController.alternation_next would hand the AI two answers in a row.
func test_human_coordinate_books_exactly_one_reply_for_two_activations() -> void:
	var bearer := _reg(E2EBoot.make_unit(_main, 1, "Comms Team", [_at(0.0)]), ["Coordinate"])
	var receiver := _reg(E2EBoot.make_unit(_main, 1, "Riflemen", [_at(8.0)]), [])
	_reg(E2EBoot.make_unit(_main, 2, "Raiders", [_at(30.0)]), [])
	_main._solo_pending_replies = 0
	_main._solo_ai_busy = true   # freeze the pump: this test measures the LEDGER, not the AI's turn

	# The player takes the hand-off at the end of the bearer's activation.
	bearer.activate(1)
	await _pick(bearer, receiver)
	assert_int(_replies()) \
		.override_failure_message("the bearer's own activation owes the AI exactly one reply") \
		.is_equal(1)
	assert_bool(receiver.was_activated_via_coordinate()).is_true()

	# …and the coordinated unit's own activation adds NOTHING.
	receiver.activate(1)
	await _main._solo_finish_human_activation(receiver)
	assert_int(_replies()) \
		.override_failure_message("a coordinated activation must not book a SECOND reply — the alternation would flip") \
		.is_equal(1)

	# ROT: the same call for a unit that was NOT coordinated does book its reply.
	var plain := _reg(E2EBoot.make_unit(_main, 1, "Scouts", [_at(20.0)]), [])
	plain.activate(1)
	await _main._solo_finish_human_activation(plain)
	assert_int(_replies()).is_equal(2)

	# The alternation state machine reads that ledger: with 1 reply owed the AI answers, with 0 it
	# waits for the human. Two bookings for one hand-off would have produced a double answer.
	assert_int(SoloController.alternation_next(1, 1, 1)).is_equal(SoloController.AltStep.REPLY)
	assert_int(SoloController.alternation_next(0, 1, 1)).is_equal(SoloController.AltStep.WAIT)
	_main._solo_ai_busy = false


## The hold: while a hand-off is open the AI's owed reply waits ("activated immediately" — nothing
## slips in between), and it releases itself the moment the receiver has acted.
func test_the_open_hand_off_holds_the_ai_reply_until_the_receiver_acts() -> void:
	var bearer := _reg(E2EBoot.make_unit(_main, 1, "Comms Team", [_at(0.0)]), ["Coordinate"])
	var receiver := _reg(E2EBoot.make_unit(_main, 1, "Riflemen", [_at(8.0)]), [])
	_main._solo_ai_busy = true
	bearer.activate(1)
	await _pick(bearer, receiver)
	_main._solo_ai_busy = false

	assert_bool(_main._solo_coordinate_hold_active()) \
		.override_failure_message("the AI must not answer between the two coordinated activations") \
		.is_true()
	# ROT: the hold is not a latch — the receiver acting releases it.
	receiver.activate(1)
	assert_bool(_main._solo_coordinate_hold_active()).is_false()


# === 3. The wave's side finding: the human never got the buff-GIVER family ========================
