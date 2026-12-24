extends GdUnitTestSuite
## E2E: the start card ("Rules you apply by hand") and its line in the log name only rules nobody plays. A rule the core plays
## for a unit is not on it, whichever way the unit got it: picked for a skirmish aura ("<X> (aura)"), or from an aura the unit
## carries itself. A player who follows a wrong line applies the bonus a second time.
##
## Real: main.tscn, the import's aura pass, the mechanics maps, the rules core, start_game() and the card on the screen.
## Constructed: only the units (game, book folder, rule list, weapon).
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const StartCard := preload("res://test/support/start_card_facade.gd")
## Book rows of auras that pick units, per game: the count the sweep has to reach. A change to a map moves it on purpose.
const PICKED_ROWS := {"gff": 193, "aofs": 141}
const EPOCH_PICKED_AURAS := 189   # EPOCH_189_SKIRMISH_AURA_RECIPIENTS (core/nml-core/src/acts.rs)

var _t: SkirmishTable
var _main: Node
var _made := 0   # each unit gets an id of its own, as an import gives it: the core keeps what it read for an id


func before_test() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_main = _t.main


func after_test() -> void:
	_t.teardown()
	_t = null
	_main = null


## A unit of player `pid` as the import leaves it: its own rules, then what its own auras grant.
func _unit(pid: int, system: String, faction: String, rules: Array) -> GameUnit:
	_made += 1
	var u := E2EBoot.make_unit(_main, pid, "Unit %d" % _made, [Vector3.ZERO])
	u.unit_properties.merge({"game_system": system, "faction_folder": faction, "special_rules": rules.duplicate()}, true)
	OPRArmyManager.expand_auras_of([u], {u: u})
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _by_hand(pid: int) -> Array:
	return StartCard.rules_by_hand(_main, pid)


func _clear() -> void:
	_main.opr_army_manager.game_units.clear()


## {faction: [aura row name, ...]} of the auras of `system` that pick units.
func _picked_rows(system: String) -> Dictionary:
	var out := {}
	var factions: Dictionary = RulesRegistry.map_for(system)["factions"]
	for faction: String in factions:
		for row: String in factions[faction]:
			var params: Dictionary = (factions[faction][row] as Dictionary).get("params", {})
			if bool(params.get("aura_expand", false)) and int(params.get("max_picks", 0)) > 1:
				out[faction] = (out.get(faction, []) as Array) + [row]
	return out


## Every aura of the two skirmish games that picks units: the picked unit's rule is not on the card.
func test_no_picked_aura_rule_is_named_by_hand(system: String, test_parameters := [["gff"], ["aofs"]]) -> void:
	var rows := 0
	var named: Array = []
	var picked := _picked_rows(system)
	for faction: String in picked:
		for row: String in picked[faction]:
			rows += 1
			_clear()
			_unit(1, system, faction, [row.trim_suffix(" Aura") + " (aura)"])
			for n in _by_hand(1):
				named.append("%s: %s" % [faction, n])
	assert_int(rows).is_equal(PICKED_ROWS[system])
	assert_array(named).override_failure_message("%d of %d named by hand: %s" % [named.size(), rows, named]).is_empty()


## The same for the unit that carries the aura, in all four games.
func test_no_rule_of_a_carried_aura_is_named_by_hand(system: String, test_parameters := [["gf"], ["gff"], ["aof"], ["aofs"]]) -> void:
	var named: Array = []
	var granted := 0
	var m := RulesRegistry.map_for(system)
	for faction: String in m["factions"]:
		for row: String in (m.get("common", {}) as Dictionary).keys() + (m["factions"][faction] as Dictionary).keys():
			if not row.ends_with(" Aura"):
				continue
			_clear()
			var u := _unit(1, system, faction, [row])
			var by_hand := _by_hand(1)
			for g in u.unit_properties.get("aura_granted", []):
				granted += 1
				if by_hand.has(RulesRegistry.base_rule_name(str(g))):
					named.append("%s: %s from %s" % [faction, g, row])
	assert_int(granted).is_greater(0)
	assert_array(named).override_failure_message("%d of %d named by hand: %s" % [named.size(), granted, named]).is_empty()


## An aura works on the carrier's own unit: the joined Hero has the rule from the unit's aura, the unit has it from the Hero's.
func test_a_rule_from_an_aura_in_the_joined_unit_is_not_named_by_hand(carrier: String, test_parameters := [["unit"], ["hero"], ["both"]]) -> void:
	var aura := ["Courage Aura"]
	var unit := _unit(1, "gf", "battle_brothers", aura if carrier != "hero" else [])
	var hero := _unit(1, "gf", "battle_brothers", ["Hero"] + (aura if carrier != "unit" else []))
	EquipmentDistributor.attach_hero_to_unit(hero, unit)
	OPRArmyManager.expand_auras_of([unit, hero], {unit: unit, hero: hero})
	for u: GameUnit in [unit, hero]:
		assert_array(u.get_special_rules()).override_failure_message("%s has no Courage" % u.get_name()).contains(["Courage"])
	assert_array(_by_hand(1)).is_empty()


## The card on the screen and the line in the log, from the real start of the game.
func test_the_card_at_the_start_of_the_game(system: String, faction: String, rule: String, test_parameters := [
		["gff", "battle_brothers", "Bravery"], ["aofs", "change_disciples", "Shred when Shooting"], ["gf", "battle_brothers", "Courage"]]) -> void:
	_unit(1, system, faction, [rule + (" (aura)" if system in ["gff", "aofs"] else " Aura")])
	_unit(2, system, faction, ["Planted Unplayed Rule"])
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	_main.opr_army_manager.start_game()
	await _t.runner.simulate_frames(4)
	var first := await _read_card(1)
	assert_str(first).contains("Nothing - the engine runs every rule in this army.").contains("The engine runs: %s x1" % rule)
	var second := await _read_card(2)
	assert_str(second).contains("Planted Unplayed Rule").not_contains("Nothing - the engine")
	var lines := _t.lines.filter(func(l: String) -> bool: return l.begins_with("Rules the engine applies (P1)"))
	assert_int(lines.size()).is_equal(1)
	assert_str(str(lines[0])).contains("%s x1" % rule).ends_with("apply by hand: none")
	await E2EBoot.settle(get_tree())


## Reads the card of player `pid` and closes it with OK.
func _read_card(pid: int) -> String:
	for c in _main.get_children():
		var card := c as PromptCard
		if card == null or not card.is_inside_tree() or card.title != "Rules you apply by hand (P%d)" % pid:
			continue
		var text := "\n".join(card.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text))
		card.ok_button.pressed.emit()
		await _t.runner.simulate_frames(4)
		return text
	return "no card for player %d" % pid


## The card can still speak: a rule nobody plays stays on it, also beside a played one, and a game recorded before the core
## played picked auras still tells the player to apply them.
func test_a_rule_nobody_plays_stays_on_the_card() -> void:
	_unit(1, "gff", "battle_brothers", ["Bravery (aura)", "Planted Unplayed Rule"])
	assert_array(_by_hand(1)).is_equal(["Planted Unplayed Rule"])
	AiActRecorder.rules_epoch = EPOCH_PICKED_AURAS - 1
	assert_array(_by_hand(1)).is_equal(["Bravery", "Planted Unplayed Rule"])


## An army of two books: each unit is asked with its own book, whichever unit stands first in the army.
func test_each_unit_is_asked_with_its_own_book() -> void:
	_unit(1, "aofs", "halflings", ["Slow"])
	_unit(1, "aofs", "change_disciples", ["Shred when Shooting (aura)"])
	assert_array(_by_hand(1)).is_empty()


## What the card leaves out is really in the dice. Firefight: a picked Bravery makes the morale test one easier.
func test_a_picked_bravery_is_in_the_morale_test() -> void:
	assert_int(MoraleHarness.morale_target(_main, _unit(1, "gff", "battle_brothers", []))).is_equal(4)
	_clear()
	assert_int(MoraleHarness.morale_target(_main, _unit(1, "gff", "battle_brothers", ["Bravery (aura)"]))).is_equal(3)
	assert_array(_by_hand(1)).is_empty()


## Skirmish: with a picked Shred when Shooting every Defense roll of 1 is one wound more, on the same dice.
func test_a_picked_shred_is_in_the_shot() -> void:
	var plain := await _wounds_of_a_volley([])
	var shred := await _wounds_of_a_volley(["Shred when Shooting (aura)"])
	assert_int(plain["wounds"]).is_greater(0)
	assert_int(shred["ones"]).override_failure_message("no Defense roll of 1, the case shows nothing:\n" + "\n".join(_t.lines)).is_greater(0)
	assert_int(shred["wounds"]).override_failure_message("\n".join(_t.lines)).is_equal(plain["wounds"] + shred["ones"])
	assert_array(_by_hand(1)).is_empty()


## 100 attacks of a unit with `rules` at an enemy of 99 wounds, always with the same dice: its wounds, and the Defense rolls of 1.
func _wounds_of_a_volley(rules: Array) -> Dictionary:
	_t.reset()
	var gun := {"name": "Rifle", "range_in": 24, "attacks": 100, "count": 1, "rules": []}
	_made += 1
	var shooter := _t.unit("aofs", 1, "Shooter %d" % _made, 1, 3, 0.0, 0.0, gun, rules)
	shooter.unit_properties["faction_folder"] = "change_disciples"
	var target := _t.unit("aofs", 2, "Target %d" % _made, 1, 99, 14.0, 0.0)
	assert_bool(await _t.start(shooter)).override_failure_message("\n".join(_t.lines)).is_true()
	_main.seed_tray_rng(7)
	await _t.shoot(shooter, target)
	return {"wounds": 99 - (target.models[0] as ModelInstance).wounds_current, "ones": _shred_wounds()}


## The extra wounds the log gives to Shred in the last volley.
func _shred_wounds() -> int:
	for l: String in _t.lines:
		if l.contains("Shred") and l.contains(" of 1 → +"):
			return int(l.get_slice(" → +", 1))
	return 0
