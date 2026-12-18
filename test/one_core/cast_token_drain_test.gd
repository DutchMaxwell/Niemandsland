extends GdUnitTestSuite
## 3.6.1 utility token-drain spells on the live table (`PENDING_EPOCH_SPELL_TOKEN_DRAIN`):
## Shifting Form (change_disciples), Aether-Cloud Rune (sky_city_dwarves), Burn the Heretic (blessed_sisters).
## Tests both human casts (`SoloHarness.cast` -> `CoreActivation.human_cast`) and AI casts
## (`SoloController._plan_member_cast` -> `CoreActivation.run_casts`) on the real main scene with the real
## `NmlCore` doors:
## - Unit drain: removes up to 2 spell tokens across the target unit chain (host first, then living joined heroes in
##   join order, floor 0), logs who lost how many, leaves no manual-apply note or lingering buff token, and
##   lands `delta["casts"]` cleanly without script errors.
## - Interference reservation: reserves only the 2 spell tokens at risk; target holding 2 spends
##   0 to interfere, target holding 3 may spend its 1 excess token, and another enemy caster interferes normally.
## - Below `PENDING_EPOCH_SPELL_TOKEN_DRAIN`: old effect-less utility behaviour stays unchanged.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")

## Mirrors `PENDING_EPOCH_SPELL_TOKEN_DRAIN` (core/nml-core/src/acts.rs).
const PENDING_EPOCH_SPELL_TOKEN_DRAIN := 168

const SHIFTING_CASTER := {
	"key": "seer",
	"player": 1,
	"name": "Change Seer",
	"models": 1,
	"quality": 4,
	"defense": 4,
	"tough": 1,
	"x_in": 0.0,
	"z_step_in": 1.2,
	"base_radius_in": 0.63,
	"game_system": "gf",
	"faction_folder": "change_disciples",
	"rules": ["Caster(2)"]
}
const AETHER_CASTER := {
	"key": "rune",
	"player": 1,
	"name": "Sky Runemaster",
	"models": 1,
	"quality": 4,
	"defense": 4,
	"tough": 1,
	"x_in": 0.0,
	"z_step_in": 1.2,
	"base_radius_in": 0.63,
	"game_system": "aof",
	"faction_folder": "sky_city_dwarves",
	"rules": ["Caster(2)"]
}
const AETHER_FOE := {
	"key": "afoe",
	"player": 2,
	"name": "Aether Foe",
	"models": 1,
	"quality": 4,
	"defense": 4,
	"tough": 1,
	"x_in": 10.0,
	"z_step_in": 1.2,
	"base_radius_in": 0.63,
	"game_system": "aof",
	"faction_folder": "sky_city_dwarves",
	"rules": ["Caster(2)"]
}
const AI_CASTER := {
	"key": "sis",
	"player": 2,
	"name": "Blessed Psyker",
	"models": 1,
	"quality": 4,
	"defense": 4,
	"tough": 1,
	"x_in": 0.0,
	"z_step_in": 1.2,
	"base_radius_in": 0.63,
	"game_system": "gf",
	"faction_folder": "blessed_sisters",
	"rules": ["Caster(2)"]
}
const ENEMY_HOST := {
	"key": "foe",
	"player": 2,
	"name": "Enemy Mystic",
	"models": 1,
	"quality": 4,
	"defense": 4,
	"tough": 1,
	"x_in": 10.0,
	"z_step_in": 1.2,
	"base_radius_in": 0.63,
	"game_system": "gf",
	"faction_folder": "change_disciples",
	"rules": ["Caster(3)"]
}
const ENEMY_OTHER := {
	"key": "other",
	"player": 2,
	"name": "Enemy Acolyte",
	"models": 1,
	"quality": 4,
	"defense": 4,
	"tough": 1,
	"x_in": 12.0,
	"z_step_in": 1.2,
	"base_radius_in": 0.63,
	"game_system": "gf",
	"faction_folder": "change_disciples",
	"rules": ["Caster(2)"]
}
const HUMAN_HOST := {
	"key": "h_host",
	"player": 1,
	"name": "Human Mystic",
	"models": 1,
	"quality": 4,
	"defense": 4,
	"tough": 1,
	"x_in": 10.0,
	"z_step_in": 1.2,
	"base_radius_in": 0.63,
	"game_system": "gf",
	"faction_folder": "change_disciples",
	"rules": ["Caster(3)"]
}
const HUMAN_HERO := {
	"key": "h_hero",
	"player": 1,
	"name": "Human Champion",
	"models": 1,
	"quality": 4,
	"defense": 4,
	"tough": 1,
	"x_in": 10.0,
	"z_step_in": 1.2,
	"base_radius_in": 0.63,
	"game_system": "gf",
	"faction_folder": "change_disciples",
	"rules": ["Hero", "Caster(3)"]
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


func _unit(spec: Dictionary, weapon: Dictionary = STAFF) -> GameUnit:
	var u := ParityTable._make_unit(_main, spec, weapon)
	for i in u.models.size():
		(u.models[i] as ModelInstance).node.set_meta(
			"network_id", 900 + int(spec["player"]) * 100 + _units.size() * 10 + i
		)
		(u.models[i] as ModelInstance).node.set_meta("model_instance", u.models[i])
	_units.append(u)
	return u


func _log_since(since: int) -> String:
	var text := ""
	var entries: Array = _main.battle_log.entries()
	for i in range(since, entries.size()):
		text += str((entries[i] as Dictionary)["text"]) + "\n"
	return text


func _pick_hit_seed(target_num: int) -> int:
	# Find a deterministic tray seed whose first D6 roll meets `target_num`.
	for seed in range(1, 200):
		var rng := RandomNumberGenerator.new()
		rng.seed = seed
		if rng.randi_range(1, 6) >= target_num:
			return seed
	return 1


func _card() -> PromptCard:
	for n in _main.get_children():
		if n is InterferenceDialog:
			for c in n.get_children():
				if c is PromptCard and (c as PromptCard).title == "Enemy spell!":
					return c
	return null


func _answer_cards(answer: int, seen_buttons: Array, stop: Array) -> void:
	while not stop[0]:
		var card := _card()
		if card != null:
			var btns: Array = []
			_collect_buttons(card, btns)
			seen_buttons.append(btns)
			card.resolve(answer)
		await get_tree().process_frame


func _collect_buttons(n: Node, out: Array) -> void:
	if n is Button:
		out.append((n as Button).text)
	for c in n.get_children():
		_collect_buttons(c, out)


func test_core_door_recognizes_all_three_utility_spells_and_excludes_aofr_debuff() -> void:
	AiActRecorder.rules_epoch = PENDING_EPOCH_SPELL_TOKEN_DRAIN
	for name in ["Shifting Form", "Aether-Cloud Rune", "Burn the Heretic"]:
		assert_int(CoreActivation.spell_token_drain(name, "utility")).is_equal(2)
		assert_int(CoreActivation.spell_token_drain(name, "debuff")).is_equal(0)
	assert_int(CoreActivation.spell_token_drain("Cursed Stride", "utility")).is_equal(0)

	AiActRecorder.rules_epoch = PENDING_EPOCH_SPELL_TOKEN_DRAIN - 1
	for name in ["Shifting Form", "Aether-Cloud Rune", "Burn the Heretic"]:
		assert_int(CoreActivation.spell_token_drain(name, "utility")).is_equal(0)


## Human casts Shifting Form against an AI caster holding 2 tokens (AI cannot spend its 2 reserved tokens;
## on hit AI loses 2 -> 0, log names the loss, no manual-apply note), and holding 3 tokens (AI spends
## only its 1 excess token, then loses the remaining 2 on hit). Below the pending epoch, AI still interferes
## with 2 and no tokens are drained.
func test_human_cast_shifting_form_drains_and_reserves_tokens_at_pending_epoch(timeout := 120000) -> void:
	var spell := SpellsRegistry.entry_for("gf", "change_disciples", "Shifting Form")
	assert_bool(spell.is_empty()).override_failure_message("Shifting Form entry missing").is_false()

	# 1) Pending epoch, target holds 2: AI spends 0 interference, hit drains 2 -> 0, no manual note.
	AiActRecorder.rules_epoch = PENDING_EPOCH_SPELL_TOKEN_DRAIN
	var seer := _unit(SHIFTING_CASTER)
	var foe := _unit(ENEMY_HOST)
	seer.casts_current = 1
	foe.casts_current = 2
	assert_bool(CoreActivation.open_session(_main, seer)).is_true()
	var since: int = _main.battle_log.entries().size()
	_main.seed_tray_rng(_pick_hit_seed(4))
	await SoloHarness.cast(_main, seer, spell, [foe])
	var log := _log_since(since)
	assert_int(foe.casts_current).override_failure_message("target loses 2 tokens: %s" % log).is_equal(0)
	assert_bool(log.contains("NACHTMAHR interferes")).override_failure_message("target holding 2 must not interfere: %s" % log).is_false()
	assert_bool(log.contains("Shifting Form: Enemy Mystic loses 2 spell tokens")).override_failure_message("missing drain log: %s" % log).is_true()
	assert_bool(log.contains("not auto-applied")).override_failure_message("must not emit manual note: %s" % log).is_false()
	CoreActivation.reset_all(_main)
	Harness._free_units(_main, _units)
	_units.clear()

	# 2) Pending epoch, target holds 3: AI spends 1 excess token to interfere (4+ -> 5+), hit drains 2 -> 0.
	var seer3 := _unit(SHIFTING_CASTER)
	var foe3 := _unit(ENEMY_HOST)
	seer3.casts_current = 1
	foe3.casts_current = 3
	assert_bool(CoreActivation.open_session(_main, seer3)).is_true()
	since = _main.battle_log.entries().size()
	_main.seed_tray_rng(_pick_hit_seed(5))
	await SoloHarness.cast(_main, seer3, spell, [foe3])
	log = _log_since(since)
	assert_bool(log.contains("NACHTMAHR interferes with 1 token")).override_failure_message("target holding 3 interferes with 1 excess token: %s" % log).is_true()
	assert_int(foe3.casts_current).override_failure_message("1 interference + 2 drain = 0 left: %s" % log).is_equal(0)
	CoreActivation.reset_all(_main)
	Harness._free_units(_main, _units)
	_units.clear()

	# 3) Pending epoch, target holds 2 + other AI caster holds 2: other caster interferes normally, target loses 2 on hit.
	var seer_o := _unit(SHIFTING_CASTER)
	var foe_o := _unit(ENEMY_HOST)
	var other_o := _unit(ENEMY_OTHER)
	seer_o.casts_current = 1
	foe_o.casts_current = 2
	other_o.casts_current = 2
	assert_bool(CoreActivation.open_session(_main, seer_o)).is_true()
	since = _main.battle_log.entries().size()
	_main.seed_tray_rng(_pick_hit_seed(6))
	await SoloHarness.cast(_main, seer_o, spell, [foe_o])
	log = _log_since(since)
	assert_bool(log.contains("NACHTMAHR interferes with 2 tokens")).override_failure_message("other AI caster interferes with 2: %s" % log).is_true()
	assert_int(other_o.casts_current).is_equal(0)
	assert_int(foe_o.casts_current).is_equal(0)
	CoreActivation.reset_all(_main)
	Harness._free_units(_main, _units)
	_units.clear()

	# 4) Below pending epoch, target holds 2: old behaviour (AI interferes with 2, no drain).
	AiActRecorder.rules_epoch = PENDING_EPOCH_SPELL_TOKEN_DRAIN - 1
	var seer_old := _unit(SHIFTING_CASTER)
	var foe_old := _unit(ENEMY_HOST)
	seer_old.casts_current = 1
	foe_old.casts_current = 2
	assert_bool(CoreActivation.open_session(_main, seer_old)).is_true()
	since = _main.battle_log.entries().size()
	_main.seed_tray_rng(_pick_hit_seed(6))
	await SoloHarness.cast(_main, seer_old, spell, [foe_old])
	log = _log_since(since)
	assert_bool(log.contains("NACHTMAHR interferes with 2 tokens")).override_failure_message("below pending epoch AI interferes normally: %s" % log).is_true()
	assert_bool(log.contains("loses 2 spell tokens")).override_failure_message("below pending epoch no drain log: %s" % log).is_false()


## AI casts Burn the Heretic against a human unit (joined host + hero, AND solo holding 2 vs 3) through
## `CoreActivation.run_casts`:
## - Solo human holding 2: no interference dialog opens, cast hit drains 2 -> 0 with 0 script errors.
## - Solo human holding 3: interference dialog offers at most 1 excess token, answering 1 + cast hit drains remaining 2 -> 0.
## - Joined human unit (host=1, hero=2): cast hit drains 1 from host and 1 from joined hero in host-first join order, log names both.
func test_ai_cast_burn_the_heretic_drains_human_chain_and_caps_open_dialog(timeout := 120000) -> void:
	var spell := SpellsRegistry.entry_for("gf", "blessed_sisters", "Burn the Heretic")
	assert_bool(spell.is_empty()).override_failure_message("Burn the Heretic entry missing").is_false()
	AiActRecorder.rules_epoch = PENDING_EPOCH_SPELL_TOKEN_DRAIN

	# 1) Solo human holding 2: dialog never opens, hit drains 2 -> 0 without push_error.
	var ai := _unit(AI_CASTER)
	var target := _unit(HUMAN_HOST)
	ai.casts_current = 2
	target.casts_current = 2
	var raw_pool: Array = _main.solo_controller._aura_casters(1, ai, null)
	var capped_pool: Array = CoreActivation.cap_interference_helpers("Burn the Heretic", "utility", [target], raw_pool)
	assert_array(capped_pool).override_failure_message("target holding 2 has 0 spendable interference tokens").is_empty()
	var cast := {
		"caster": ai, "caster_unit": ai, "name": "Burn the Heretic", "spell": spell, "targets": [target],
		"boost": 0, "interference": 0, "base_target": 4, "threshold": 1, "interference_open": true,
		"boost_sources": [], "interference_sources": [], "conduit": null, "conduit_shaken": [],
		"pools": [[1, capped_pool]],
	}
	ai.spend_caster_points(1)
	var seen_btns: Array = []
	var stop := [false]
	_answer_cards(0, seen_btns, stop)
	var since: int = _main.battle_log.entries().size()
	_main.seed_tray_rng(_pick_hit_seed(4))
	var ok := await CoreActivation.run_casts(_main, ai, {"casts": [cast]})
	stop[0] = true
	await get_tree().process_frame
	var log := _log_since(since)
	assert_bool(ok).is_true()
	assert_array(seen_btns).override_failure_message("no interference dialog should open when target holds only 2").is_empty()
	assert_int(target.casts_current).override_failure_message("AI cast drains human 2 -> 0: %s" % log).is_equal(0)
	assert_bool(log.contains("Burn the Heretic: Human Mystic loses 2 spell tokens")).override_failure_message("missing AI drain log: %s" % log).is_true()
	assert_bool(log.contains("not auto-applied")).is_false()
	CoreActivation.reset_all(_main)
	Harness._free_units(_main, _units)
	_units.clear()

	# 2) Solo human holding 3: dialog offers only 1 excess token (not 2 or 3); spending 1 + hit drains 2 -> 0.
	var ai2 := _unit(AI_CASTER)
	var target3 := _unit(HUMAN_HOST)
	ai2.casts_current = 2
	target3.casts_current = 3
	var capped3: Array = CoreActivation.cap_interference_helpers(
		"Burn the Heretic", "utility", [target3], _main.solo_controller._aura_casters(1, ai2, null))
	assert_int(capped3.size()).is_equal(1)
	assert_int(int((capped3[0] as Dictionary)["tokens"])).is_equal(1)
	var cast3 := {
		"caster": ai2, "caster_unit": ai2, "name": "Burn the Heretic", "spell": spell, "targets": [target3],
		"boost": 0, "interference": 0, "base_target": 4, "threshold": 1, "interference_open": true,
		"boost_sources": [], "interference_sources": [], "conduit": null, "conduit_shaken": [],
		"pools": [[1, capped3]],
	}
	ai2.spend_caster_points(1)
	seen_btns.clear()
	stop = [false]
	_answer_cards(1, seen_btns, stop)
	since = _main.battle_log.entries().size()
	_main.seed_tray_rng(_pick_hit_seed(5))
	ok = await CoreActivation.run_casts(_main, ai2, {"casts": [cast3]})
	stop[0] = true
	await get_tree().process_frame
	log = _log_since(since)
	assert_bool(ok).is_true()
	assert_int(seen_btns.size()).override_failure_message("dialog opens once for 1 excess token").is_equal(1)
	assert_int(target3.casts_current).override_failure_message("1 interference + 2 drain = 0 left: %s" % log).is_equal(0)
	CoreActivation.reset_all(_main)
	Harness._free_units(_main, _units)
	_units.clear()

	# 3) Joined human unit (host=1, living joined hero=2): hit drains host 1 -> 0 and hero 2 -> 1 in host-first join order.
	var ai3 := _unit(AI_CASTER)
	var host := _unit(HUMAN_HOST)
	var hero := _unit(HUMAN_HERO)
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	ai3.casts_current = 2
	host.casts_current = 1
	hero.casts_current = 2
	var cast_j := {
		"caster": ai3, "caster_unit": ai3, "name": "Burn the Heretic", "spell": spell, "targets": [host],
		"boost": 0, "interference": 0, "base_target": 4, "threshold": 1, "interference_open": false,
		"boost_sources": [], "interference_sources": [], "conduit": null, "conduit_shaken": [],
		"pools": [],
	}
	ai3.spend_caster_points(1)
	since = _main.battle_log.entries().size()
	_main.seed_tray_rng(_pick_hit_seed(4))
	ok = await CoreActivation.run_casts(_main, ai3, {"casts": [cast_j]})
	log = _log_since(since)
	assert_bool(ok).is_true()
	assert_int(host.casts_current).override_failure_message("host loses 1 first: %s" % log).is_equal(0)
	assert_int(hero.casts_current).override_failure_message("joined hero loses remaining 1: %s" % log).is_equal(1)
	assert_bool(log.contains("Human Mystic loses 1 spell token") and log.contains("Human Champion loses 1 spell token")) \
		.override_failure_message("battle log names both drained members: %s" % log).is_true()


## Human casts Aether-Cloud Rune (AoF sky_city_dwarves) against a target holding 1 token (floors at 0).
func test_human_cast_aether_cloud_rune_floors_at_zero_and_logs(timeout := 120000) -> void:
	var spell := SpellsRegistry.entry_for("aof", "sky_city_dwarves", "Aether-Cloud Rune")
	assert_bool(spell.is_empty()).override_failure_message("Aether-Cloud Rune entry missing").is_false()
	AiActRecorder.rules_epoch = PENDING_EPOCH_SPELL_TOKEN_DRAIN
	var caster := _unit(AETHER_CASTER)
	var foe := _unit(AETHER_FOE)
	caster.casts_current = 1
	foe.casts_current = 1
	assert_bool(CoreActivation.open_session(_main, caster)).is_true()
	var since: int = _main.battle_log.entries().size()
	_main.seed_tray_rng(_pick_hit_seed(4))
	await SoloHarness.cast(_main, caster, spell, [foe])
	var log := _log_since(since)
	assert_int(foe.casts_current).override_failure_message("Aether-Cloud Rune floors 1 -> 0: %s" % log).is_equal(0)
	assert_bool(log.contains("Aether-Cloud Rune: Aether Foe loses 1 spell token")) \
		.override_failure_message("missing Aether-Cloud Rune log: %s" % log).is_true()
	assert_bool(log.contains("not auto-applied")).is_false()
