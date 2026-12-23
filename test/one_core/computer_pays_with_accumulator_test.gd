extends GdUnitTestSuite
## Spell Accumulator (GF / GFF / AoF / AoFS army books 3.6.1): "Casters from other friendly units within 12\" may spend this
## model's accumulator tokens as if they were their own spell tokens." The computer's cast at the table pays its price as its
## search does: its own tokens first, then the nearest accumulator (`NmlCore.cast_payers`). A whole computer turn on the real
## scene: the plan, the payment, the core's cast and its battle-log line.
## RED before: a computer caster without own tokens held ("no spell tokens left this round"), however many an accumulator had.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const IN2M := 0.0254
const ELVES := ["aof", "high_elves"]
const SISTERS := ["gf", "blessed_sisters"]

var _main: Node
var _root_before: Array
var _epoch_before: int


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	var runner := scene_runner(E2EBoot.MAIN_SCENE)
	_main = runner.scene()
	await runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	GraphicsSettings.combat_stage_hold_s = 0.0
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	GraphicsSettings.combat_stage_hold_s = 2.5
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)


func _unit(pid: int, unit_name: String, x_in: float, book: Array, rules: Array, tokens := 0) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [Vector3(x_in * IN2M, 0, 0)])
	u.unit_properties.merge({"game_system": book[0], "faction_folder": book[1], "special_rules": rules}, true)
	u.initialize_caster_points()
	u.casts_current = tokens
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## One computer turn: a Mage with `own` tokens, a Throne (Spell Accumulator) `gap` inches beside it with `held`, an enemy `foe_in`
## away. The Mage moves before it casts.
func _turn(book: Array, own: int, held: int, gap := 6.0, shaken := false, foe_in := 9.0) -> Dictionary:
	var mage := _unit(2, "Mage", 0.0, book, ["Caster(3)"], own)
	var throne := _unit(2, "Throne", -gap, book, ["Spell Accumulator(3)"], held)
	var foe := _unit(1, "Foe", foe_in, book, [])
	throne.is_shaken = shaken
	throne.is_activated = true
	foe.is_activated = true
	var since: int = _main.battle_log.entries().size()
	_main.seed_tray_rng(1)
	var acted: GameUnit = await SoloHarness.activate_one_ai(_main)
	var log := ""
	for e: Dictionary in _main.battle_log.entries().slice(since):
		log += str(e["text"]) + "\n"
	var casts: Array = (_main.solo_controller.last_report as Dictionary).get("casts", [])
	assert_object(acted).is_same(mage)
	var cast: Dictionary = casts[0] if not casts.is_empty() else {}
	return {"mage": mage.casts_current, "throne": throne.casts_current, "log": log, "spell": str(cast.get("name", "")),
		"price": int(cast.get("threshold", 0)), "boost": int(cast.get("boost", 0))}


func _pays(r: Dictionary, own: int, held: int) -> void:
	assert_str(str(r["spell"])).override_failure_message("the computer held its cast: %s" % r).is_not_empty()
	var price := int(r["price"])
	var spent := price + int(r["boost"])
	assert_int(int(r["mage"]) + int(r["throne"])).override_failure_message(str(r)).is_equal(own + held - spent)
	assert_int(int(r["mage"])).override_failure_message("own tokens first: %s" % r).is_equal(maxi(own - spent, 0))
	assert_int(price).override_failure_message("the setup: a price above the own tokens: %s" % r).is_greater(own)
	assert_int(str(r["log"]).count("Spell Accumulator: Mage pays %s with %d own token(s) and %d from Throne" % [r["spell"], own, price - own])) \
		.override_failure_message(str(r)).is_equal(1)


@warning_ignore("unused_parameter")
func test_a_computer_caster_without_own_tokens_casts_from_the_accumulator(sys: String, folder: String, test_parameters := [
		["gf", "blessed_sisters"], ["gff", "blessed_sisters"], ["aof", "high_elves"], ["aofs", "high_elves"]]) -> void:
	_pays(await _turn([sys, folder], 0, 6), 0, 6)


## One own token and an enemy no spell of price 1 reaches (18" after a move of up to 12"): every cast costs 2 or 3.
func test_the_own_token_goes_first() -> void:
	_pays(await _turn(SISTERS, 1, 5, 6.0, false, 34.0), 1, 5)


## Every cast costs 2 or 3 and the Throne holds 3: what pays the price does not boost the same cast.
func test_a_token_that_pays_does_not_boost() -> void:
	_pays(await _turn(SISTERS, 0, 3, 6.0, false, 34.0), 0, 3)


func test_a_shaken_accumulator_pays_nothing() -> void:
	_holds(await _turn(ELVES, 0, 6, 6.0, true))


func test_an_accumulator_past_twelve_inches_pays_nothing() -> void:
	_holds(await _turn(ELVES, 0, 6, 30.0))


func test_the_epoch_before_pays_alone() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_199_MARK_GRANTS - 1
	_holds(await _turn(ELVES, 0, 6))


func _holds(r: Dictionary) -> void:
	assert_str(str(r["spell"])).override_failure_message(str(r["log"])).is_empty()
	assert_int(int(r["throne"])).is_equal(6)
	assert_str(str(r["log"])).contains("Mage holds its spell tokens")


## The casts resolved on a board of their own (a charging caster, a beat before the attack): the table has paid at the plan, the
## core pays from the counts before it. One payment, one line.
func test_a_planned_cast_on_its_own_board_is_paid_once() -> void:
	var mage := _unit(2, "Mage", 0.0, ELVES, ["Caster(3)"], 0)
	var throne := _unit(2, "Throne", -6.0, ELVES, ["Spell Accumulator(3)"], 1)
	var foe := _unit(1, "Foe", 9.0, ELVES, [])
	var cast := {"caster": mage, "caster_unit": mage, "name": "Magic Arrows", "targets": [foe], "threshold": 3, "base_target": 4,
		"spell": SpellsRegistry.entry_for("aof", "high_elves", "Magic Arrows"), "lent": [{"unit": throne, "tokens": 2}],
		"boost": 0, "boost_sources": [], "interference": 0, "interference_sources": [], "interference_open": false, "pools": [],
		"conduit": null, "conduit_shaken": []}   # planned with 1 own token and 3 in the Throne: 0 and 1 are left
	var since: int = _main.battle_log.entries().size()
	assert_bool(await CoreActivation.run_casts(_main, mage, {"casts": [cast]})).is_true()
	var log := ""
	for e: Dictionary in _main.battle_log.entries().slice(since):
		log += str(e["text"]) + "\n"
	assert_int(log.count("Spell Accumulator: Mage pays Magic Arrows with 1 own token(s) and 2 from Throne")).override_failure_message(log).is_equal(1)
	assert_int(mage.casts_current).override_failure_message(log).is_equal(0)
	assert_int(throne.casts_current).override_failure_message(log).is_equal(1)
