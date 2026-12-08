extends GdUnitTestSuite
## E2E — pacing grill 2026-07-31: the SOLO combat seams feed the combat stage. A forced
## stage (hold 0) rides a real human volley / melee / cast on main.tscn and must come out
## with that path's phase history. Plain e2e suites stay untouched because an unforced
## stage is inert headless — and a batch sweep is inert even when it is not.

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
	SoloHarness.start(_main)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING


func after_test() -> void:
	CoreActivation.reset_all(_main)
	CoreActivation._env = -1
	GraphicsSettings.combat_stage_hold_s = 2.5
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## The player's own volley through the core door: the activation is opened first (the Fire! button's path), then the
## door shoots; false from the door would mean the table is left to resolve it.
func _door_fire(attacker: GameUnit, target: GameUnit) -> bool:
	CoreActivation._env = 1
	assert_bool(CoreActivation.open_session(_main, attacker)).override_failure_message("no activation session for the attacker").is_true()
	var took: bool = await CoreActivation.human_shoot(_main, attacker, target)
	assert_bool(took).override_failure_message("the core door did not take the volley (the table would resolve it)").is_true()
	CoreActivation.close_session(_main, attacker.unit_id)
	return took


func _armed(pid: int, unit_name: String, pos: Vector3, weapon_names: Array) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, [pos])
	var opr := OPRApiClient.OPRUnit.new()
	var ws: Array[OPRApiClient.OPRWeapon] = []
	for wn in weapon_names:
		var w := OPRApiClient.OPRWeapon.new()
		w.name = str(wn)
		w.range_value = 24
		w.attacks = 2
		ws.append(w)
	opr.weapons = ws
	u.source_type = "opr"
	u.source_data = opr
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## A melee fixture: `models` bodies in a tight line at `pos` and ONE melee weapon (range 0 is
## what AiShooting.melee_profiles keys on). An empty `weapon` leaves the unit unable to fight —
## the "no melee weapons in reach" case the strike phase logs.
func _melee_unit(pid: int, unit_name: String, pos: Vector3, models: int,
		weapon: String, attacks: int) -> GameUnit:
	var positions: Array = []
	for i in range(models):
		positions.append(pos + Vector3(0.0, 0.0, 0.02 * i))
	var u := E2EBoot.make_unit(_main, pid, unit_name, positions)
	var opr := OPRApiClient.OPRUnit.new()
	var ws: Array[OPRApiClient.OPRWeapon] = []
	if not weapon.is_empty():
		var w := OPRApiClient.OPRWeapon.new()
		w.name = weapon
		w.range_value = 0
		w.attacks = attacks
		ws.append(w)
	opr.weapons = ws
	u.source_type = "opr"
	u.source_data = opr
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _phase_titles() -> Array:
	var titles: Array = []
	for ph in _main.combat_stage._phases:
		titles.append(str((ph as Dictionary)["title"]))
	return titles


## The rule lines of the first phase card called `title` ("" when no such card was cut).
func _card_text(title: String) -> String:
	for ph in _main.combat_stage._phases:
		var phd := ph as Dictionary
		if str(phd["title"]) != title:
			continue
		var text := ""
		for l in (phd["lines"] as Array):
			text += str(l) + "\n"
		return text
	return ""


## Everything the OTHER cards hold — what a missing phase boundary would bleed into.
func _text_outside(title: String) -> String:
	var text := ""
	for ph in _main.combat_stage._phases:
		var phd := ph as Dictionary
		if str(phd["title"]) == title:
			continue
		for l in (phd["lines"] as Array):
			text += str(l) + "\n"
	return text


func test_human_volley_walks_the_stage_phases(timeout := 240000) -> void:
	var shooter := _armed(1, "Tank", Vector3.ZERO, ["Rifle"])
	var foe := _armed(2, "Foe", Vector3(8.0 * INCH, 0, 0), [])
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 0.0
	if not await _door_fire(shooter, foe):
		return   # the assertion above failed: nothing was shot, nothing to read
	var titles: Array = []
	for ph in _main.combat_stage._phases:
		titles.append(str((ph as Dictionary)["title"]))
	assert_array(titles) \
		.override_failure_message("the volley must feed the stage (got: %s)" % str(titles)) \
		.contains(["Declaration", "Rifle"])
	# The declaration card carries the volley's rule lines from the COMBAT log stream (the door's declaration is "<unit> fires at <target>").
	var decl := _main.combat_stage._phases[0] as Dictionary
	var decl_text := ""
	for l in (decl["lines"] as Array):
		decl_text += str(l) + "\n"
	assert_str(decl_text).contains("Tank fires at Foe")
	await E2EBoot.settle(get_tree())   # the activation's trailing bookkeeping, before gdUnit reads


func test_unforced_stage_stays_inert_for_plain_e2e() -> void:
	var shooter := _armed(1, "Tank", Vector3.ZERO, ["Rifle"])
	var foe := _armed(2, "Foe", Vector3(8.0 * INCH, 0, 0), [])
	GraphicsSettings.combat_stage_hold_s = 2.5   # would stall for seconds per phase if active
	var t0 := Time.get_ticks_msec()
	if not await _door_fire(shooter, foe):
		return   # the assertion above failed: nothing was shot, nothing to read
	assert_array(_main.combat_stage._phases) \
		.override_failure_message("an unforced headless stage must not capture or hold") \
		.is_empty()
	assert_bool(Time.get_ticks_msec() - t0 < 60000).is_true()
	await E2EBoot.settle(get_tree())   # the activation's trailing bookkeeping, before gdUnit reads


func test_a_full_miss_weapon_still_closes_its_phase_card() -> void:
	# CI find: the 0-hit `continue` skipped the phase boundary — the miss line bled into
	# the Result card and the weapon phase vanished. A guaranteed all-miss cannot exist
	# (a natural 6 always hits), so: 1 attack at the worst quality exercises the 0-hit
	# path in 5/6 of runs, and the DETERMINISTIC claim is two-fold — the weapon card
	# always closes, and the fires-line never lands in the Result card.
	var shooter := _armed(1, "Tank", Vector3.ZERO, ["Rifle"])
	shooter.unit_properties["quality"] = 7   # clamps to 6+ — only a natural 6 hits
	(shooter.source_data.weapons[0] as OPRApiClient.OPRWeapon).attacks = 1
	var foe := _armed(2, "Foe", Vector3(8.0 * INCH, 0, 0), [])
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 0.0
	if not await _door_fire(shooter, foe):
		return   # the assertion above failed: nothing was shot, nothing to read
	var titles: Array = []
	for ph in _main.combat_stage._phases:
		titles.append(str((ph as Dictionary)["title"]))
	assert_array(titles) \
		.override_failure_message("the weapon card must close on hit AND on full miss (got: %s)" % str(titles)) \
		.contains(["Rifle"])
	for ph in _main.combat_stage._phases:
		var phd := ph as Dictionary
		if str(phd["title"]) != "Rifle":
			var text := ""
			for l in (phd["lines"] as Array):
				text += str(l) + "\n"
			assert_str(text) \
				.override_failure_message("the fires-line bled out of its weapon card into '%s'" % str(phd["title"])) \
				.not_contains("fires Rifle")
	await E2EBoot.settle(get_tree())   # the activation's trailing bookkeeping, before gdUnit reads


# === Stage 2 — the melee exchange and the cast procedure ride the same stage ===

func test_a_cast_walks_the_stage_phases(timeout := 240000) -> void:
	SoloHarness.instant(_main)
	var caster := _armed(1, "Mystic", Vector3.ZERO, [])
	var ally := _armed(1, "Ward", Vector3(2.0 * INCH, 0, 0), [])
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 0.0
	var cast := {"caster": caster, "caster_unit": caster,
		"spell": {"effect": {"kind": "buff", "grants_rule": "Fearless"}},
		"name": "Warding Chant", "targets": [ally], "boost": 0, "interference": 0,
		"base_target": 2, "threshold": 1, "owner_label": "You", "human_cast": true}
	# A natural 1 always fails (DiceRules), so no cast is certain — repeat until one succeeds.
	# Each cast is its own activation, so the assertions read the SUCCESSFUL one's history;
	# 8 tries at 2+ leaves a 6e-7 chance of never getting there.
	var tries := 0
	while tries < 8:
		await _main._solo_resolve_one_cast(cast)
		tries += 1
		if _card_text("Cast roll").contains("SUCCESS"):
			break
	var titles := _phase_titles()
	assert_array(titles) \
		.override_failure_message("the cast must walk the stage (got: %s)" % str(titles)) \
		.contains(["Cast", "Cast roll", "Effect"])
	assert_str(_card_text("Cast")).contains("Mystic casts Warding Chant at Ward")
	assert_str(_card_text("Cast roll")).contains("cast roll")
	assert_str(_card_text("Effect")).contains("Warding Chant takes effect on Ward")
	# The effect must live in the Effect card — a missing boundary would drop it into the roll card.
	assert_str(_text_outside("Effect")) \
		.override_failure_message("the effect line bled out of the Effect card") \
		.not_contains("takes effect on")
	await E2EBoot.settle(get_tree())   # the activation's trailing bookkeeping, before gdUnit reads


## The early-exit lesson from the 0-hit weapon, on the cast path: a spell whose targets are all
## gone returns before any die — and must still close its card, or the fizzle line bleeds into
## whatever activation comes next. No dice involved, so this one is exact.
func test_a_fizzled_cast_still_closes_its_card(timeout := 240000) -> void:
	SoloHarness.instant(_main)
	var caster := _armed(1, "Mystic", Vector3.ZERO, [])
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 0.0
	await _main._solo_resolve_one_cast({"caster": caster, "caster_unit": caster,
		"spell": {"effect": {"kind": "buff"}}, "name": "Warding Chant", "targets": [],
		"base_target": 2, "threshold": 1, "owner_label": "You"})
	assert_array(_phase_titles()) \
		.override_failure_message("the fizzle must close its own card") \
		.contains(["Cast"])
	assert_str(_card_text("Cast")).contains("fizzles")
	await E2EBoot.settle(get_tree())   # the activation's trailing bookkeeping, before gdUnit reads


## Batch mode is the harness lever for the two things a headless melee cannot do: the physics dice tray (batch draws fair
## faces instantly) and the consolidation prompt. The stage is forced ON TOP (force_for_tests wins over batch by design).
## Deterministic, not likely: the defender has no melee weapon (it can never deal a wound) and the charger has Fear(1)
## (+1 on the who-won tally), so the defender always loses; 2 attacks cannot kill 3 models, so it survives to test morale.
func test_human_charge_walks_the_melee_stage_phases(timeout := 240000) -> void:
	SoloHarness.instant(_main)
	var charger := _melee_unit(1, "Tank", Vector3.ZERO, 1, "Chainblade", 2)
	charger.unit_properties["special_rules"] = ["Fear(1)"]
	var foe := _melee_unit(2, "Foe", Vector3(1.0 * INCH, 0, 0), 3, "", 0)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 0.0
	CoreActivation._env = 1
	CoreActivation.open_session(_main, charger)   # the Charge button opens the activation
	await SoloHarness.human_charge(_main, charger, foe, true)
	var titles := _phase_titles()
	assert_array(titles).override_failure_message("the melee must walk the stage (got: %s)" % str(titles)) \
		.contains_exactly(["Charge", "Tank strikes", "Foe strikes back", "Melee result", "Morale", "Consolidation"])
	assert_str(_card_text("Charge")).contains("Tank charges Foe")
	assert_str(_card_text("Tank strikes")).contains("Tank strikes with Chainblade")
	assert_str(_card_text("Foe strikes back")).contains("no melee weapons")
	assert_str(_card_text("Melee result")).contains("Foe loses the melee")
	assert_str(_text_outside("Melee result")).override_failure_message("the melee verdict bled out of its own card") \
		.not_contains("Melee result:")
	assert_str(_card_text("Morale")).contains("morale")
	assert_str(_text_outside("Morale")).not_contains(" morale")
	assert_str(_card_text("Consolidation")).contains("Consolidation:")
	await E2EBoot.settle(get_tree())   # the activation's trailing bookkeeping, before gdUnit reads


## The AI's charge is watched just as much: the same cards, in the same order, from the AI charge door.
func test_an_ai_charge_walks_the_melee_stage_phases(timeout := 240000) -> void:
	SoloHarness.instant(_main)
	var charger := _melee_unit(2, "Raider", Vector3.ZERO, 1, "Chainblade", 2)
	charger.unit_properties["special_rules"] = ["Fear(1)"]
	var foe := _melee_unit(1, "Guard", Vector3(1.0 * INCH, 0, 0), 3, "", 0)
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 0.0
	SoloHarness.auto_saves(_main)   # the charged player's saves roll without the dialog
	SoloHarness.fast(_main)
	CoreActivation._env = 1
	assert_bool(await SoloHarness.ai_charge(_main, charger, {"target": foe})).is_true()
	var titles := _phase_titles()
	assert_array(titles).override_failure_message("the AI's melee must walk the stage (got: %s)" % str(titles)) \
		.contains_exactly(["Charge", "Raider strikes", "Guard strikes back", "Melee result", "Morale", "Consolidation"])
	assert_str(_card_text("Charge")).contains("Raider charges Guard")
	assert_str(_card_text("Raider strikes")).contains("Raider strikes with Chainblade")
	assert_str(_card_text("Guard strikes back")).contains("no melee weapons")
	assert_str(_card_text("Melee result")).contains("Guard loses the melee")
	assert_str(_text_outside("Melee result")).not_contains("Melee result:")
	assert_str(_card_text("Morale")).contains("morale")
	assert_str(_card_text("Consolidation")).contains("Consolidation:")
	await E2EBoot.settle(get_tree())


## Rulebook order of a charge with Impact into a Counter unit: Charge, Impact, Counter, the charger's strikes, the result.
func test_impact_and_counter_get_their_own_cards_in_rulebook_order(timeout := 240000) -> void:
	SoloHarness.instant(_main)
	var charger := _melee_unit(1, "Tank", Vector3.ZERO, 2, "Chainblade", 2)
	charger.unit_properties["special_rules"] = ["Impact(2)", "Tough(9)"]
	var foe := _melee_unit(2, "Foe", Vector3(1.0 * INCH, 0, 0), 2, "Spikes", 2)
	foe.unit_properties["special_rules"] = ["Tough(9)"]
	((foe.source_data as OPRApiClient.OPRUnit).weapons[0] as OPRApiClient.OPRWeapon).special_rules.assign(["Counter"])
	for u: GameUnit in [charger, foe]:
		for m in u.models:
			(m as ModelInstance).wounds_max = 9
			(m as ModelInstance).wounds_current = 9
	_main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 0.0
	_main.seed_tray_rng(7)
	CoreActivation._env = 1
	CoreActivation.open_session(_main, charger)
	await SoloHarness.human_charge(_main, charger, foe, true)
	var titles := _phase_titles()
	var want := ["Charge", "Impact", "Counter", "Tank strikes", "Melee result"]
	var at: Array = want.map(func(t: String) -> int: return titles.find(t))
	var sorted := at.duplicate()
	sorted.sort()
	assert_bool(not at.has(-1) and at == sorted).override_failure_message(
		"cards missing or out of rulebook order (got: %s)" % str(titles)).is_true()
	assert_str(_card_text("Impact")).contains("Impact(2) rolls 4 dice")
	assert_str(_text_outside("Impact")).not_contains("Impact(2) rolls")
	assert_str(_card_text("Counter")).contains("Foe strikes with Spikes")
	assert_str(_card_text("Tank strikes")).contains("Tank strikes with Chainblade")
	assert_bool(titles.has("Foe strikes back")).override_failure_message(
		"a Counter weapon that struck first does not strike back again (got: %s)" % str(titles)).is_false()
	await E2EBoot.settle(get_tree())


## Inertness counter-check for the melee seam (the two cases above show the same door cuts cards when the stage is live):
## a selfplay sweep sets batch and never forces the stage, so nothing is captured and nothing holds.
func test_a_batch_melee_never_pays_for_the_stage(timeout := 240000) -> void:
	SoloHarness.instant(_main)
	var charger := _melee_unit(1, "Tank", Vector3.ZERO, 1, "Chainblade", 2)
	var foe := _melee_unit(2, "Foe", Vector3(1.0 * INCH, 0, 0), 3, "", 0)
	GraphicsSettings.combat_stage_hold_s = 2.5   # would stall per phase if the stage were live
	CoreActivation.open_session(_main, charger)   # the Charge button opens the activation
	await SoloHarness.human_charge(_main, charger, foe, true)
	assert_array(_main.combat_stage._phases) \
		.override_failure_message("a batch sweep must never capture or hold") \
		.is_empty()
	await E2EBoot.settle(get_tree())   # the activation's trailing bookkeeping, before gdUnit reads
