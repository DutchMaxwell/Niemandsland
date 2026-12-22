extends GdUnitTestSuite
## A landed spell's battle-log lines: one named effect line per target, and the manual-application note ONLY when nobody
## resolved the effect. Real casts on main.tscn through the core door (`SoloHarness.cast` -> `CoreActivation.human_cast` ->
## `land_cast_effect`): the core's own cast resolves the token drain, the morale-test push (Deep Hypnosis, from epoch 169)
## and the marked-target grant (Coordinated Aggression, from epoch 170), and from epochs 184 to 186 the terrain marks, the
## fatigue test and the AP once-record; below its epoch a spell is not applied, so the note stays for it.
## RED on main: a successful Deep Hypnosis cast wrote the core's morale-test line AND "apply ... manually" - a player
## following the note forced a second test.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")

const STAFF := {"name": "Staff", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const MANUAL := "not auto-applied"
## Mirrors core acts.rs EPOCH_169_MORALE_TEST_SPELLS.
const EPOCH_169_MORALE_TEST_SPELLS := 169
## Mirrors core acts.rs EPOCH_184_TRAY_TERRAIN_MARK.
const EPOCH_184_TRAY_TERRAIN_MARK := 184

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_before: int
var _units: Array = []


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	SoloHarness.instant(_main)
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	GraphicsSettings.combat_stage_hold_s = 0.0
	CoreActivation._choice_on = {"interference": true}
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	if _main != null:
		CoreActivation.reset_all(_main)
		CoreActivation._choice_on = {}
		Harness._free_units(_main, _units)
	_units.clear()
	GraphicsSettings.combat_stage_hold_s = 2.5
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(player: int, unit_name: String, faction: String, rules: Array, x_in: float) -> GameUnit:
	var spec := {"key": unit_name, "player": player, "name": unit_name, "models": 1, "quality": 4, "defense": 4, "tough": 1,
		"x_in": x_in, "z_step_in": 1.2, "base_radius_in": 0.63, "game_system": "gf", "faction_folder": faction, "rules": rules}
	var u := ParityTable._make_unit(_main, spec, STAFF)
	for i in u.models.size():
		(u.models[i] as ModelInstance).node.set_meta("network_id", 900 + player * 100 + _units.size() * 10 + i)
		(u.models[i] as ModelInstance).node.set_meta("model_instance", u.models[i])
	_units.append(u)
	return u


## A tray seed whose first D6 is `lo`..`hi` (the cast roll).
func _seed(lo: int, hi: int) -> int:
	for s in range(1, 400):
		var rng := RandomNumberGenerator.new()
		rng.seed = s
		var face := rng.randi_range(1, 6)
		if face >= lo and face <= hi:
			return s
	return 1


func _count(text: String, needle: String) -> int:
	return text.count(needle)


## One real cast of `spell_name` (gf `faction`) by a Caster(3) holding exactly the spell's cost at a plain enemy unit.
## Returns the battle-log text the cast wrote.
func _cast(faction: String, spell_name: String, seed: int) -> String:
	var entry := SpellsRegistry.entry_for("gf", faction, spell_name)
	assert_bool(entry.is_empty()).override_failure_message("%s entry missing" % spell_name).is_false()
	var caster := _unit(1, "Probe Caster", faction, ["Caster(3)"], 0.0)
	var foe := _unit(2, "Probe Target", faction, [], 10.0)
	caster.casts_current = int(entry.get("threshold", 1))   # no spare token: no boost prompt
	assert_bool(CoreActivation.open_session(_main, caster)).is_true()
	var since: int = _main.battle_log.entries().size()
	_main.seed_tray_rng(seed)
	await SoloHarness.cast(_main, caster, entry, [foe])
	var text := ""
	var entries: Array = _main.battle_log.entries()
	for i in range(since, entries.size()):
		text += str((entries[i] as Dictionary)["text"]) + "\n"
	CoreActivation.reset_all(_main)
	Harness._free_units(_main, _units)
	_units.clear()
	return text


## `land_cast_effect` alone (no dice): the log lines a landed cast of `spell_name` writes, landed `times` times on ONE cast
## context (the repeated callback).
func _land(faction: String, spell_name: String, times: int) -> String:
	var entry := SpellsRegistry.entry_for("gf", faction, spell_name)
	var caster := _unit(1, "Probe Caster", faction, ["Caster(3)"], 0.0)
	var foe := _unit(2, "Probe Target", faction, [], 10.0)
	var cx := {"landed": {}, "casts": [{"caster": caster, "name": spell_name, "spell": entry, "targets": [foe]}]}
	var since: int = _main.battle_log.entries().size()
	for i in times:
		CoreActivation.land_cast_effect(_main, cx, 0)
	var text := ""
	var entries: Array = _main.battle_log.entries()
	for i in range(since, entries.size()):
		text += str((entries[i] as Dictionary)["text"]) + "\n"
	Harness._free_units(_main, _units)
	_units.clear()
	return text


func test_epoch_170_mark_has_no_manual_note(timeout := 240000) -> void:
	var log := await _cast("dao_union", "Coordinated Aggression", _seed(5, 6))
	assert_int(_count(log, "Coordinated Aggression takes effect on Probe Target")) \
		.override_failure_message("one named effect line on the target: %s" % log).is_equal(1)
	assert_int(_count(log, MANUAL)).override_failure_message("the mark is recorded, no manual note: %s" % log).is_equal(0)
	var again := _land("dao_union", "Coordinated Aggression", 2)
	assert_int(_count(again, "takes effect")).override_failure_message("a repeated callback lands once: %s" % again).is_equal(1)
	assert_int(_count(again, MANUAL)).is_equal(0)


func test_landed_utility_warns_only_if_unresolved(timeout := 240000) -> void:
	var hypnosis := await _cast("soul_snatcher_cults", "Deep Hypnosis", _seed(5, 6))
	assert_int(_count(hypnosis, "Deep Hypnosis takes effect on Probe Target")).is_equal(1)
	assert_int(_count(hypnosis, "Deep Hypnosis: Probe Caster forces a morale test on Probe Target")) \
		.override_failure_message("the core runs the test itself: %s" % hypnosis).is_equal(1)
	assert_int(_count(hypnosis, MANUAL)) \
		.override_failure_message("the core resolved Deep Hypnosis, yet the log asks for it by hand: %s" % hypnosis).is_equal(0)
	# Below 184 nobody applies Cursed Stride (from 184 the core lands its terrain mark: terrain_mark_spell_record_test).
	AiActRecorder.rules_epoch = EPOCH_184_TRAY_TERRAIN_MARK - 1
	var stride := await _cast("havoc_brothers", "Cursed Stride", _seed(5, 6))
	assert_int(_count(stride, "Cursed Stride takes effect on Probe Target")).is_equal(1)
	assert_int(_count(stride, MANUAL)) \
		.override_failure_message("nobody applies Cursed Stride: exactly one note: %s" % stride).is_equal(1)
	var repeated := _land("havoc_brothers", "Cursed Stride", 2)
	assert_int(_count(repeated, MANUAL)).override_failure_message("a repeated callback warns once: %s" % repeated).is_equal(1)
	AiActRecorder.rules_epoch = _epoch_before


func test_a_failed_cast_lands_and_warns_nothing(timeout := 240000) -> void:
	var log := await _cast("havoc_brothers", "Cursed Stride", _seed(1, 2))
	assert_bool(log.contains("FAILED")).override_failure_message("the seed must fail the cast: %s" % log).is_true()
	assert_int(_count(log, "takes effect")).is_equal(0)
	assert_int(_count(log, MANUAL)).is_equal(0)


## Old-epoch and token-drain controls: below 169 the core's cast does not run the morale test, so the note stays; a
## token-drain spell keeps its early exit (the core logs the loss, the table writes nothing).
func test_old_epoch_keeps_the_note_and_token_drain_stays_silent() -> void:
	AiActRecorder.rules_epoch = EPOCH_169_MORALE_TEST_SPELLS - 1
	assert_int(_count(_land("soul_snatcher_cults", "Deep Hypnosis", 1), MANUAL)).is_equal(1)
	AiActRecorder.rules_epoch = EPOCH_169_MORALE_TEST_SPELLS
	assert_int(_count(_land("soul_snatcher_cults", "Deep Hypnosis", 1), MANUAL)).is_equal(0)
	AiActRecorder.rules_epoch = _epoch_before
	assert_str(_land("change_disciples", "Shifting Form", 1)).is_empty()


## Terrifying Fury (the core rolls its morale test, EPOCH 185) and Corrode Weapons (the core places its AP once-record, EPOCH
## 186): from their epoch the log asks for nothing by hand; one below, nobody resolves them and the note stays, as recorded.
## RED on main: both casts were resolved AND followed by "apply ... manually".
func test_a_spell_the_core_resolves_from_185_or_186_has_no_manual_note(timeout := 240000) -> void:
	for row in [["war_disciples", "Terrifying Fury", 185], ["machine_cults", "Corrode Weapons", 186]]:
		AiActRecorder.rules_epoch = int(row[2])
		var log := await _cast(str(row[0]), str(row[1]), _seed(5, 6))
		assert_int(_count(log, "%s takes effect on Probe Target" % row[1])).override_failure_message("the cast lands: %s" % log).is_equal(1)
		assert_int(_count(log, MANUAL)).override_failure_message("%s is resolved, yet asked for by hand: %s" % [row[1], log]).is_equal(0)
		if row[1] == "Terrifying Fury":
			assert_int(_count(log, "morale test")).override_failure_message("the core's own test line stays: %s" % log).is_greater(0)
		AiActRecorder.rules_epoch = int(row[2]) - 1
		var old := await _cast(str(row[0]), str(row[1]), _seed(5, 6))
		assert_int(_count(old, MANUAL)).override_failure_message("%s below %d: exactly one note: %s" % [row[1], row[2], old]).is_equal(1)
