extends GdUnitTestSuite
## GF / AoF Core Rules v3.6.1, Hero: with every model of a squad gone, its joined Hero is the unit, and the rules the squad
## printed for its own models answer no more. The table's doors, with units from the real list import, the squad removed as
## "Remove" removes it, and the activation started through the Hero's card.

const INCH := 0.0254
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ReplacedTable := preload("res://test/support/replaced_table_facade.gd")
const EPOCH := 199

var _t: SkirmishTable
var _epoch0 := 0
var _was_enforced := false


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	_was_enforced = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _was_enforced
	if _t != null:
		_t.teardown()
	_t = null
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests


func _rule(text: String) -> Dictionary:
	var name := text.get_slice("(", 0)
	if not text.contains("("):
		return {"name": name, "label": text}
	return {"name": name, "rating": int(text.get_slice("(", 1)), "label": text}


func _entry(id: String, size: int, rules: Array) -> Dictionary:
	var weapon := {"name": "Rifle", "type": "ArmyBookWeapon", "range": 24, "attacks": 1, "count": size, "specialRules": [],
		"label": "Rifle"}
	return {"id": id, "selectionId": id + "-0", "name": id, "customName": "", "size": size, "cost": 50, "quality": 4,
		"defense": 4, "bases": {"round": "32", "square": "25"}, "rules": rules.map(_rule), "items": [], "weapons": [weapon],
		"loadout": [weapon], "upgrades": [], "combined": false, "armyId": "synthetic", "selectedUpgrades": []}


## A list of three "Squad" models and the "Chief" joined to them, imported for `player`; the squad is then removed unless
## `alive`. Returns [squad, hero].
func _table(system: String, squad_rules: Array, hero_rules: Array, alive := false, seat := "H", player := 1,
		faction := "orc_marauders") -> Array[GameUnit]:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(EPOCH)
	var hero_entry := _entry("Chief", 1, ["Hero"] + hero_rules)
	hero_entry["joinToUnit"] = "Squad-0"
	var path := "user://lone_hero_list.json"
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify({"id": "lone-hero", "name": "Lone Hero", "gameSystem": system, "forceOrg": false,
		"pointsLimit": 500, "listPoints": 500, "modelCount": 4, "activationCount": 1, "specialRules": [], "forceOrgErrors": [],
		"units": [_entry("Squad", 3, squad_rules), hero_entry]}))
	file.close()
	await _t.import_list(path, player)
	if seat == "S":
		SoloHarness.start(_t.main, [2], 1)   # an import seats a player: hand the side back to the computer
	var squad: GameUnit = null
	var hero: GameUnit = null
	for u: GameUnit in _t.main.opr_army_manager.game_units.values():
		u.unit_properties["faction_folder"] = faction
		if u.get_name().begins_with("Squad"):
			squad = u
		else:
			hero = u
	assert_bool(hero != null and hero.get_attached_to() == squad).override_failure_message("the import joined no Hero").is_true()
	for i in squad.models.size():
		(squad.models[i] as ModelInstance).node.global_position = Vector3(-11.0 * INCH, 0.0, (8.0 + 2.0 * i) * INCH)
	(hero.models[0] as ModelInstance).node.global_position = Vector3(-11.0 * INCH, 0.0, 0.0)
	if not alive:
		for m: ModelInstance in squad.get_alive_models():
			_t.main.radial_menu_controller._kill_loose_to_tray(m, squad)
		await E2EBoot.settle(get_tree())
		assert_int(squad.get_alive_count()).is_equal(0)
	return [squad, hero]


## The Hero's unit holds and ends through his card, then `foe` activates: the hot seat lets him shoot only then.
func _foe_turn(hero: GameUnit, foe: GameUnit) -> void:
	assert_bool(await _t.start(hero)).is_true()
	assert_bool(await _t.press(hero, "End activation")).override_failure_message("no End on the Hero's card").is_true()
	assert_bool(await _t.start(foe)).override_failure_message("\n".join(_t.lines)).is_true()


func _forest() -> void:
	var o: Node3D = _t.main.terrain_overlay
	for x in [-6.0, -3.0, 0.0]:
		o.grid_cells[o.world_to_cell(Vector3(x * INCH, 0, 0))] = TerrainRules.TerrainType.FOREST


## Activate on the Hero's card, then drag him `inches` along x under the movement selector `cap`: how far he got.
func _drag(hero: GameUnit, cap: int, inches: float) -> float:
	assert_bool(await _t.start(hero)).override_failure_message("\n".join(_t.lines)).is_true()
	var node: Node3D = (hero.models[0] as ModelInstance).node
	var from := Vector2(node.global_position.x, node.global_position.z)
	await _t.walk(hero, inches, 0.0, cap)
	return Vector2(node.global_position.x, node.global_position.z).distance_to(from) / INCH


func _move(system: String, rule: String, forest: bool, cap: int, inches: float, squads: bool) -> float:
	var units := await _table(system, [rule] if squads else [], [] if squads else [rule])
	if forest:
		_forest()
	var got := await _drag(units[1], cap, inches)
	prints("LONEHERO", system, rule, "printed by", "squad" if squads else "hero", "got", snappedf(got, 0.01), "|",
		" / ".join(_t.lines.slice(-3)))
	return got


func test_move_fast_of_the_fallen_squad(system: String, squads: bool, want: float, test_parameters := [
		["gf", true, 6.0], ["aof", true, 6.0], ["gf", false, 8.0]]) -> void:
	assert_float(await _move(system, "Fast", false, CoreActivation.CAP_ADVANCE, 10.0, squads)).is_equal_approx(want, 0.05)


func test_move_slow_of_the_fallen_squad(system: String, squads: bool, want: float, test_parameters := [
		["gf", true, 6.0], ["aof", true, 6.0], ["gf", false, 4.0]]) -> void:
	assert_float(await _move(system, "Slow", false, CoreActivation.CAP_ADVANCE, 6.0, squads)).is_equal_approx(want, 0.05)


func test_move_flying_of_the_fallen_squad(system: String, squads: bool, want: float, test_parameters := [
		["gf", true, 6.0], ["aof", true, 6.0], ["gf", false, 10.0]]) -> void:
	assert_float(await _move(system, "Flying", true, CoreActivation.CAP_RUSH, 10.0, squads)).is_equal_approx(want, 0.05)


func test_move_strider_of_the_fallen_squad(system: String, squads: bool, want: float, test_parameters := [
		["gf", true, 6.0], ["aof", true, 6.0], ["gf", false, 10.0]]) -> void:
	assert_float(await _move(system, "Strider", true, CoreActivation.CAP_RUSH, 10.0, squads)).is_equal_approx(want, 0.05)


## A click on the Hero's model, then the card's "Wounds": the dialog shows his own six.
func test_wound_dialog_of_the_lone_hero_shows_his_tough(system: String, test_parameters := [["gf"], ["aof"]]) -> void:
	var units := await _table(system, ["Tough(3)"], ["Tough(6)"])
	var hero := units[1]
	var picked: Array[Node3D] = [(hero.models[0] as ModelInstance).node]
	_t.main._on_selection_changed_update_card(picked)
	var shown: GameUnit = _t.main.unit_dock._presented_unit
	assert_bool(shown == hero).override_failure_message("the card shows %s" % (shown.get_name() if shown != null else "nothing")).is_true()
	_t.main.radial_menu_controller.card_open_wounds(shown)
	assert_str(_t.main.radial_menu_controller.wounds_dialog.wounds_label.text).is_equal("6 / 6")
	_t.main.radial_menu_controller.wounds_dialog.hide()


## The wound dialog, the automatic casualty order and the board capture's wounds read the Hero's own models.
func test_tough_dialog_order_and_wounds_are_the_heros(system: String, test_parameters := [["gf"], ["aof"]]) -> void:
	var units := await _table(system, ["Tough(3)"], ["Tough(6)"])
	var squad := units[0]
	var hero := units[1]
	assert_int((hero.models[0] as ModelInstance).wounds_max).is_equal(6)
	assert_array(CoreActivation.casualty_order(hero)).is_equal([0])
	assert_array(CoreActivation.casualty_order(squad)).is_empty()
	var sent: Array = BattleSim._unit_profile(hero)["wounds_max"]
	assert_array(sent).is_equal([6])
	var target := _t.unit(system, 2, "Wall", 4, 1, 1.0, 0.0, {"name": "Cannon", "range_in": 24, "attacks": 1, "count": 4, "rules": ["AP(4)"]})
	await _foe_turn(hero, target)
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 6, 6, 6])).is_true()
	await _t.shoot(target, hero)
	prints("LONEHERO", system, "shot at the Tough(6) Hero: wounds left", (hero.models[0] as ModelInstance).wounds_current,
		"alive", (hero.models[0] as ModelInstance).is_alive, "|", " / ".join(_t.lines.slice(-6)))
	assert_bool((hero.models[0] as ModelInstance).is_alive).override_failure_message("\n".join(_t.lines)).is_true()


## The computer weighs a lone Hero by his own numbers: a Deadly weapon looks for Tough first, a Takedown weapon for a Hero, and
## where neither is there the nearer unit is shot. The board keeps the squad's Tough for a squad that may stand up again.
func test_the_computer_weighs_a_lone_hero_by_his_own_numbers(system: String, squads: Array, heros: Array, gun: String,
		alive: bool, hero_is_shot: bool, test_parameters := [
		["gf", [], ["Tough(6)"], "Deadly(3)", false, true], ["aof", ["Tough(3)"], [], "Deadly(3)", false, false],
		["gf", [], [], "Takedown", false, true], ["aof", [], ["Tough(6)"], "Deadly(3)", true, false]]) -> void:
	var units := await _table(system, squads, heros, alive, "S")
	var near := _t.unit(system, 1, "Near", 3, 1, -6.0, 0.0)
	near.unit_properties["defense"] = 5 if gun == "Takedown" else 4   # softer than the Hero: only his rank puts him first
	var shooter := _t.unit(system, 2, "Gun", 1, 1, 6.0, 0.0)
	var profile := {"name": "Cannon", "range_in": 30.0, "range": 30.0, "attacks": 1, "rules": [gun]}
	var shot := SoloHarness.volley_target(_t.main, shooter, profile, false)
	assert_object(shot).override_failure_message("shot at %s" % (shot.get_name() if shot != null else "nobody")).is_same(
		units[0] if hero_is_shot else near)
	assert_int(int(BattleSim._unit_profile(units[0])["tough"])).is_equal(3 if squads.has("Tough(3)") else 1)


## Regeneration and Protected of the fallen squad: no roll for wounds on the Hero.
func test_no_protection_roll_from_the_fallen_squad(rule: String, squads: bool, rolls: bool, test_parameters := [
		["Regeneration", true, false], ["Protected", true, false], ["Regeneration", false, true], ["Protected", false, true]]) -> void:
	var units := await _table("gf", [rule] if squads else [], ["Tough(6)"] + ([] if squads else [rule]))
	var foe := _t.unit("gf", 2, "Wall", 4, 1, 1.0, 0.0, {"name": "Cannon", "range_in": 24, "attacks": 2, "count": 4, "rules": ["AP(4)"]})
	await _foe_turn(units[1], foe)
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 6, 6, 6])).is_true()
	await _t.shoot(foe, units[1])
	var said := "\n".join(_t.lines)
	var hero_model: ModelInstance = units[1].models[0]
	prints("LONEHERO", rule, "printed by", "squad" if squads else "hero", "wounds left", hero_model.wounds_current, "|",
		" / ".join(_t.lines.filter(func(l: String) -> bool: return l.to_lower().contains("regeneration") or l.contains("Protected") \
			or l.contains("Cannon") or l.contains("wound"))))
	if squads:   # no roll only counts when a wound arrived
		assert_int(hero_model.wounds_current).is_less(6)
	assert_bool(said.to_lower().contains("regeneration") or said.contains("Protected")).override_failure_message(said).is_equal(rolls)


## Bounding rolls for the models that print it: not the fallen squad's, but the lone Hero's own.
func test_bounding_follows_who_prints_it(system: String, squads: bool, heros: bool, alive: bool, rolls: bool,
		test_parameters := [["gf", true, false, false, false], ["gf", false, true, false, true], ["gf", true, true, true, true]]) -> void:
	var units := await _table(system, ["Bounding"] if squads else [], ["Bounding"] if heros else [], alive)
	assert_bool(await _t.start(units[1])).is_true()
	await E2EBoot.settle(get_tree())
	var said := "\n".join(_t.lines)
	prints("LONEHERO Bounding squad", squads, "hero", heros, "squad alive", alive, "rolled inches",
		CoreActivation.rolled_inches(units[0]), "|", " / ".join(_t.lines.slice(-3)))
	assert_bool(said.contains("Bounding:")).override_failure_message(said).is_equal(rolls)


## Dash rolls at the end of the player's activation, on the same terms, and the line names the member that rolls.
func test_dash_follows_who_prints_it(squads: bool, heros: bool, alive: bool, who: String,
		test_parameters := [[true, false, false, ""], [false, true, false, "Chief"], [true, true, true, "Squad"]]) -> void:
	var units := await _table("gf", ["Dash"] if squads else [], ["Dash"] if heros else [], alive, "H", 1, "custodian_brothers")
	_t.unit("gf", 2, "Foe", 3, 1, 20.0, 0.0)
	assert_bool(await _t.start(units[1])).is_true()
	await E2EBoot.settle(get_tree())
	assert_bool("\n".join(_t.lines).contains("Dash:")).override_failure_message("a roll before the end").is_false()
	units[0].unit_properties["shot_round"] = _t.main.opr_army_manager.current_round
	await CoreActivation.end(_t.main, units[0])
	var said := "\n".join(_t.lines)
	assert_bool(CoreActivation.last_move_open(units[0])).override_failure_message(said).is_equal(not who.is_empty())
	assert_bool(said.contains("Dash: %s rolled" % who) if not who.is_empty() else not said.contains("Dash:")).override_failure_message(said).is_true()


## The computer's own activation: the start roll and Dangerous ground follow the Hero that is left, not the squad that fell.
func test_the_computers_lone_hero_acts_by_his_own_rules(squads: Array, heros: Array, line: String, said: bool,
		test_parameters := [[["Bounding"], [], "Bounding:", false], [[], ["Bounding"], "Bounding:", true],
		[["Flying"], [], "Dangerous", true], [[], ["Flying"], "Dangerous", false], [["Flying"], [], "Flying:", false]]) -> void:
	var units := await _table("gf", squads, heros + ["Tough(6)"], false, "S", 2)
	_t.unit("gf", 1, "Foe", 3, 1, 14.0, 0.0)
	var o: Node3D = _t.main.terrain_overlay
	o.grid_cells[o.world_to_cell((units[1].models[0] as ModelInstance).node.global_position)] = TerrainRules.TerrainType.DANGEROUS
	await ReplacedTable.computer_activation(_t.main)
	await E2EBoot.settle(get_tree())
	assert_bool(units[0].is_activated or units[1].is_activated).override_failure_message("\n".join(_t.lines)).is_true()
	assert_bool("\n".join(_t.lines).contains(line)).override_failure_message("\n".join(_t.lines)).is_equal(said)


## A squad that Reanimation stands up at the start of the activation is itself again: its Strider carries it through the forest.
func test_a_squad_that_stands_up_again_strides(squads: Array, want: float, test_parameters := [[["Strider"], 10.0], [[], 6.0]]) -> void:
	var units := await _table("gf", squads, ["Reanimation Aura", "Reanimation"], false, "H", 1, "robot_legions")
	units[0].unit_properties["special_rules"] = units[0].get_special_rules() + ["Reanimation"]
	units[0].unit_properties["aura_granted"] = ["Reanimation"]
	_forest()
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 6, 6])).is_true()
	assert_bool(await _t.start(units[1])).override_failure_message("\n".join(_t.lines)).is_true()
	await E2EBoot.settle(get_tree())
	var up: Array = units[0].get_alive_models()
	assert_array(up).override_failure_message("\n".join(_t.lines)).is_not_empty()
	var node: Node3D = (up[0] as ModelInstance).node
	var from := node.global_position
	await _t.walk(units[0], 10.0, 0.0, CoreActivation.CAP_RUSH, [up[0]])
	assert_float(Vector2(node.global_position.x - from.x, node.global_position.z - from.z).length() / INCH).is_equal_approx(want, 0.05)
