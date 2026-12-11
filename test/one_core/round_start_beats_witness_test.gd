extends GdUnitTestSuite
## Round-start beat order witness: the order the table ran the round-start beats in before the rules core named it
## (frozen below from scripts/main.gd at 155912967, `_solo_round_start` and `_solo_both_ai_round_start`, each beat call
## replaced by the name of its beat) against the order the table runs now (`SoloController.round_start_beats`, the core
## door `round_start_beats`). 0 differences = the door changed no order. The both-AI round start never walked the mobile
## marker; since one-core-beats 11.2 it runs the solo order, so its one difference to the frozen copy is that beat.


## main.gd _solo_round_start at 155912967 (the guard and reset_round_claims are not beats).
static func _frozen_solo(seq: Array) -> void:
	seq.append("growth")   # _solo_growth_round_start()
	seq.append("mobile_marker")   # _solo_mobile_marker_round_start()
	seq.append("recovery")   # await _solo_battleborn_recovery()
	seq.append("ambush")   # await _solo_alternate_ambush_arrivals(round_number)
	seq.append("reinforcement")   # await _reinforcement_round_start(round_number)


## main.gd _solo_both_ai_round_start at 155912967 (called for round >= 2 only; the ambush beat asks each AI side).
static func _frozen_both_ai(seq: Array, round_number: int) -> void:
	seq.append("growth")   # _solo_growth_round_start()
	seq.append("recovery")   # await _solo_battleborn_recovery()
	if round_number >= 2:
		seq.append("ambush")   # for slot in [1, 2]: await _solo_alternate_ambush_arrivals(round_number)
	seq.append("reinforcement")   # await _reinforcement_round_start(round_number)


## Run `body` with the game's rules epoch set to `epoch` (restored after).
static func _at_epoch(epoch: int, body: Callable) -> Variant:
	var keep := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = epoch
	var out: Variant = body.call()
	AiActRecorder.rules_epoch = keep
	return out


func test_the_solo_round_start_runs_the_frozen_order_below_epoch_136() -> void:
	var frozen: Array = []
	_frozen_solo(frozen)
	var now: Array = _at_epoch(AiActRecorder.EPOCH_136_ROUND_START_ORDER - 1, func() -> Array: return SoloController.round_start_beats())
	assert_array(now).is_equal(frozen)


## The both-AI table runs the same order; against its frozen copy the only difference is the mobile marker (11.2).
func test_the_both_ai_round_start_differs_from_its_frozen_copy_only_by_the_marker_below_epoch_136() -> void:
	var now: Array = _at_epoch(AiActRecorder.EPOCH_136_ROUND_START_ORDER - 1, func() -> Array: return SoloController.round_start_beats())
	for round_number in [2, 3, 4, 5, 6]:
		var frozen: Array = []
		_frozen_both_ai(frozen, round_number)
		assert_array(now.filter(func(b: String) -> bool: return b != "mobile_marker")).override_failure_message(
			"round %d: %s, frozen %s" % [round_number, now, frozen]).is_equal(frozen)
		assert_array(now).contains(["mobile_marker"])


## EPOCH_136_ROUND_START_ORDER (GF / AoF v3.6.0 p.13, the owner's order): recovery and the arrivals before the growth
## sweep, every later round and the round-1 opening alike.
func test_the_round_start_runs_recovery_and_arrivals_before_growth_at_epoch_136() -> void:
	var now: Array = _at_epoch(AiActRecorder.EPOCH_136_ROUND_START_ORDER, func() -> Array: return SoloController.round_start_beats())
	assert_array(now).is_equal(["mobile_marker", "recovery", "ambush", "reinforcement", "growth"])
	assert_bool(_at_epoch(AiActRecorder.EPOCH_136_ROUND_START_ORDER, func() -> bool: return SoloController.opening_growth_after_arrivals())).is_true()
	assert_bool(_at_epoch(AiActRecorder.EPOCH_136_ROUND_START_ORDER - 1, func() -> bool: return SoloController.opening_growth_after_arrivals())).is_false()


## The core's own answer at both legs: Reinforcement after the Ambush arrivals (army book, Reinforcement: "at the beginning
## of the next round after Ambushers have been deployed").
func test_the_core_names_the_order_and_reinforcement_follows_ambush() -> void:
	var core := ClassDB.instantiate("NmlCore") as Object
	for epoch in [AiActRecorder.EPOCH_136_ROUND_START_ORDER - 1, AiActRecorder.EPOCH_136_ROUND_START_ORDER]:
		var beats: Array = Array(core.call("round_start_beats", epoch))
		assert_int(beats.find("ambush")).is_less(beats.find("reinforcement"))
	assert_array(Array(core.call("round_start_beats", AiActRecorder.EPOCH_136_ROUND_START_ORDER - 1))) \
		.is_equal(["growth", "mobile_marker", "recovery", "ambush", "reinforcement"])
