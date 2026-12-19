extends GdUnitTestSuite
## GF / GFF / AoF / AoFS / AoFR v3.6.1 Caster(X) ("only one try per spell" per activation,
## `EPOCH_179_CASTER_ONCE_PER_SPELL = 179`):
## - After trying a spell (whether its cast roll succeeded OR failed), the core's session state remembers it
##   (`CoreActivation.tried_spells`), the spell picker (`SpellPickerDialog`) disables/greys that spell with
##   no GDScript rule memory, another affordable spell stays enabled and succeeds, and a direct repeat cast is
##   refused by the core with zero tokens spent and the activation left open.
## - Below epoch 179, `tried_spells` stays empty, the picker leaves the spell enabled, and a repeat is accepted.
## - Opening a fresh activation (next round) enables the spell again.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")

const EPOCH_179_CASTER_ONCE_PER_SPELL := 179

const SEER := {
	"key": "seer",
	"player": 1,
	"name": "Change Seer",
	"models": 1,
	"quality": 4,
	"defense": 4,
	"tough": 3,
	"x_in": 0.0,
	"z_step_in": 1.2,
	"base_radius_in": 0.63,
	"game_system": "gf",
	"faction_folder": "change_disciples",
	"rules": ["Caster(3)"]
}
const FOE := {
	"key": "foe",
	"player": 2,
	"name": "Enemy Squad",
	"models": 3,
	"quality": 4,
	"defense": 4,
	"tough": 3,
	"x_in": 8.0,
	"z_step_in": 1.2,
	"base_radius_in": 0.63,
	"game_system": "gf",
	"faction_folder": "change_disciples",
	"rules": []
}
const STAFF := {"name": "Staff", "range_in": 0, "attacks": 1, "count": 1, "rules": []}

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
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	if _main != null:
		CoreActivation.reset_all(_main)
		Harness._free_units(_main, _units)
	_units.clear()
	GraphicsSettings.combat_stage_hold_s = 2.5
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(spec: Dictionary) -> GameUnit:
	var u := ParityTable._make_unit(_main, spec, STAFF)
	for i in u.models.size():
		(u.models[i] as ModelInstance).node.set_meta(
			"network_id", 900 + int(spec["player"]) * 100 + _units.size() * 10 + i
		)
		(u.models[i] as ModelInstance).node.set_meta("model_instance", u.models[i])
	_units.append(u)
	return u


func _seed_for_roll(want_hit: bool, target_num: int = 4) -> int:
	for seed in range(1, 200):
		var rng := RandomNumberGenerator.new()
		rng.seed = seed
		var r := rng.randi_range(1, 6)
		if (want_hit and r >= target_num) or (not want_hit and r < target_num):
			return seed
	return 1


func _auto_decline_boost(stop: Array) -> void:
	while not stop[0]:
		for n in _main.get_children():
			if n is InterferenceDialog:
				for c in n.get_children():
					if c is PromptCard:
						(c as PromptCard).resolve(0)
		await get_tree().process_frame


func _open_picker_and_inspect(unit: GameUnit) -> Dictionary:
	var out := {}
	_main.solo_begin_cast(unit)
	var picker: SpellPickerDialog = null
	for _i in 120:
		for n in _main.get_children():
			if n is SpellPickerDialog and not n.is_queued_for_deletion():
				picker = n
				break
		if picker != null:
			break
		await get_tree().process_frame
	if picker == null:
		return out
	var cancel_btn: Button = null
	for b in picker.find_children("*", "Button", true, false):
		var btn := b as Button
		if btn.text == "Cancel":
			cancel_btn = btn
		elif btn.text.contains("token"):
			out[btn.text] = btn.disabled
	if cancel_btn != null:
		cancel_btn.pressed.emit()
	await _runner.simulate_frames(2)
	return out


func _find_button_disabled(buttons: Dictionary, spell_name: String) -> Variant:
	for label in buttons:
		if str(label).begins_with(spell_name + " "):
			return buttons[label]
	return null


func _has_tried_label(buttons: Dictionary, spell_name: String) -> bool:
	for label in buttons:
		if str(label).begins_with(spell_name + " ") and str(label).contains("tried"):
			return true
	return false


func _log_since(since: int) -> String:
	var text := ""
	var entries: Array = _main.battle_log.entries()
	for i in range(since, entries.size()):
		text += str((entries[i] as Dictionary)["text"]) + "\n"
	return text


func test_picker_greys_tried_spell_after_success_or_fail_and_core_refuses_repeat_at_179(timeout := 120000) -> void:
	assert_int(AiActRecorder.rules_epoch).is_greater_equal(EPOCH_179_CASTER_ONCE_PER_SPELL)
	var sky_blaze := SpellsRegistry.entry_for("gf", "change_disciples", "Sky Blaze")
	var power_bolt := SpellsRegistry.entry_for("gf", "change_disciples", "Power Bolt")
	assert_bool(sky_blaze.is_empty() or power_bolt.is_empty()).is_false()

	for want_hit in [true, false]:
		var seer := _unit(SEER)
		var foe := _unit(FOE)
		seer.casts_current = 5
		assert_bool(CoreActivation.open_session(_main, seer)).is_true()

		# Before casting: Sky Blaze is enabled.
		var before_btns := await _open_picker_and_inspect(seer)
		assert_bool(bool(_find_button_disabled(before_btns, "Sky Blaze"))).override_failure_message(
			"Sky Blaze must start enabled: %s" % str(before_btns)
		).is_false()

		# Cast Sky Blaze once (either hitting or failing its 4+ roll).
		var stop := [false]
		_auto_decline_boost(stop)
		_main.seed_tray_rng(_seed_for_roll(want_hit, 4))
		await SoloHarness.cast(_main, seer, sky_blaze, [foe])
		stop[0] = true
		await _runner.simulate_frames(2)
		assert_int(seer.casts_current).is_equal(4)

		# Core reports Sky Blaze as tried; picker disables Sky Blaze (with tried label) and keeps Power Bolt enabled.
		var tried: PackedStringArray = CoreActivation.tried_spells(_main, seer, seer)
		assert_bool(tried.has("Sky Blaze")).override_failure_message(
			"core must report Sky Blaze tried (hit=%s): %s" % [str(want_hit), str(tried)]
		).is_true()
		var after_btns := await _open_picker_and_inspect(seer)
		assert_bool(bool(_find_button_disabled(after_btns, "Sky Blaze"))).override_failure_message(
			"Sky Blaze must be disabled after try (hit=%s): %s" % [str(want_hit), str(after_btns)]
		).is_true()
		assert_bool(_has_tried_label(after_btns, "Sky Blaze")).override_failure_message(
			"Sky Blaze button should indicate tried: %s" % str(after_btns)
		).is_true()
		assert_bool(bool(_find_button_disabled(after_btns, "Power Bolt"))).override_failure_message(
			"Power Bolt must stay enabled: %s" % str(after_btns)
		).is_false()

		# Direct repeat cast of Sky Blaze is refused by the core; tokens stay 4 and session stays open.
		var since: int = _main.battle_log.entries().size()
		stop = [false]
		_auto_decline_boost(stop)
		await SoloHarness.cast(_main, seer, sky_blaze, [foe])
		stop[0] = true
		await _runner.simulate_frames(2)
		var log := _log_since(since)
		assert_int(seer.casts_current).override_failure_message("refused repeat must spend 0 tokens: %s" % log).is_equal(4)
		assert_bool(log.contains("only one try per spell")).override_failure_message("expected refusal log: %s" % log).is_true()
		assert_bool(CoreActivation.session_open(seer.unit_id)).is_true()

		# A DIFFERENT spell (Power Bolt, cost 2) in the same activation still succeeds.
		stop = [false]
		_auto_decline_boost(stop)
		_main.seed_tray_rng(_seed_for_roll(true, 4))
		await SoloHarness.cast(_main, seer, power_bolt, [foe])
		stop[0] = true
		await _runner.simulate_frames(2)
		assert_int(seer.casts_current).override_failure_message("Power Bolt spends 2 tokens (4 -> 2)").is_equal(2)
		assert_bool(CoreActivation.tried_spells(_main, seer, seer).has("Power Bolt")).is_true()

		CoreActivation.reset_all(_main)
		Harness._free_units(_main, _units)
		_units.clear()


func test_pre_179_allows_repeat_and_new_activation_resets_at_179(timeout := 120000) -> void:
	var sky_blaze := SpellsRegistry.entry_for("gf", "change_disciples", "Sky Blaze")

	# 1) Pre-179: tried_spells empty, picker keeps Sky Blaze enabled, repeat succeeds.
	AiActRecorder.rules_epoch = EPOCH_179_CASTER_ONCE_PER_SPELL - 1
	var seer := _unit(SEER)
	var foe := _unit(FOE)
	seer.casts_current = 4
	assert_bool(CoreActivation.open_session(_main, seer)).is_true()
	var stop := [false]
	_auto_decline_boost(stop)
	_main.seed_tray_rng(_seed_for_roll(false, 4))
	await SoloHarness.cast(_main, seer, sky_blaze, [foe])
	stop[0] = true
	await _runner.simulate_frames(2)
	assert_bool(CoreActivation.tried_spells(_main, seer, seer).is_empty()).is_true()
	var old_btns := await _open_picker_and_inspect(seer)
	assert_bool(bool(_find_button_disabled(old_btns, "Sky Blaze"))).is_false()
	stop = [false]
	_auto_decline_boost(stop)
	_main.seed_tray_rng(_seed_for_roll(true, 4))
	await SoloHarness.cast(_main, seer, sky_blaze, [foe])
	stop[0] = true
	await _runner.simulate_frames(2)
	assert_int(seer.casts_current).override_failure_message("pre-179 accepts repeat cast (3 -> 2)").is_equal(2)
	CoreActivation.reset_all(_main)
	Harness._free_units(_main, _units)
	_units.clear()

	# 2) At live epoch (>= 179), closing and opening a fresh activation (next round) enables Sky Blaze again.
	AiActRecorder.rules_epoch = _epoch_before
	var seer2 := _unit(SEER)
	var foe2 := _unit(FOE)
	seer2.casts_current = 4
	assert_bool(CoreActivation.open_session(_main, seer2)).is_true()
	stop = [false]
	_auto_decline_boost(stop)
	_main.seed_tray_rng(_seed_for_roll(true, 4))
	await SoloHarness.cast(_main, seer2, sky_blaze, [foe2])
	stop[0] = true
	await _runner.simulate_frames(2)
	assert_bool(CoreActivation.tried_spells(_main, seer2, seer2).has("Sky Blaze")).is_true()
	CoreActivation.close_session(_main, seer2.unit_id)
	_main.opr_army_manager.current_round = 2
	seer2.is_activated = false
	assert_bool(CoreActivation.open_session(_main, seer2)).is_true()
	assert_bool(CoreActivation.tried_spells(_main, seer2, seer2).is_empty()).is_true()
	var fresh_btns := await _open_picker_and_inspect(seer2)
	assert_bool(bool(_find_button_disabled(fresh_btns, "Sky Blaze"))).is_false()
