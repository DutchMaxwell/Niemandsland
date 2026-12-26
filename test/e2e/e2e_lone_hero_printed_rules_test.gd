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
var _guns := {}   # entry id -> the rules of its rifle


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	_guns = {}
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
	var weapon := {"name": "Rifle", "type": "ArmyBookWeapon", "range": 24, "attacks": 1, "count": size, "specialRules": _guns.get(id, []).map(_rule),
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
	var near := _t.unit(system, 1, "Near", 3, 1, -6.0, 3.0)   # beside the line to the Hero: in it, it hides him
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


## Runs a player's step that may open the landing picker. The ring's {rule offered, reach in inches}, {} without one; it is
## answered at `to` inches along x from the Hero (0 = left out).
func _landing(step: Callable, hero: GameUnit, to := 0.0) -> Dictionary:
	var done := [false]
	var run := func() -> void:
		await step.call()
		done[0] = true
	run.call()
	var out := {}
	for i in 60:
		var ghost := _t.main.get_node_or_null("TeleportLanding") as PlacementGhost
		if ghost != null and not ghost.is_queued_for_deletion():
			out = {"reach": snappedf(ghost._zone.m / INCH, 0.01)}
			if to > 0.0:
				ghost._cursor = (hero.models[0] as ModelInstance).node.global_position + Vector3(to * INCH, 0.0, 0.0)
				assert_bool(ghost.is_valid_now()).override_failure_message("the spot is not legal").is_true()
			ghost._finish(to > 0.0)
		if done[0]:
			break
		await get_tree().process_frame
	assert_bool(done[0]).override_failure_message("the step did not come back").is_true()
	return out


## Ethereal is offered at the start of the activation, Teleport at its end after an Advance: to the lone Hero who prints it, not
## for the squad that fell.
@warning_ignore("unused_parameter")
func test_a_landing_is_offered_to_who_prints_it(system: String, faction: String, rule: String, squads: bool, heros: bool, alive: bool,
		offered: bool, test_parameters := [
		["aof", "ghostly_undead", "Ethereal", true, false, false, false], ["aof", "ghostly_undead", "Ethereal", false, true, false, true],
		["aof", "ghostly_undead", "Ethereal", true, true, true, true], ["gf", "human_inquisition", "Teleport", true, false, false, false],
		["gf", "human_inquisition", "Teleport", false, true, false, true], ["gf", "human_inquisition", "Teleport", true, true, true, true]]) -> void:
	var units := await _table(system, [rule] if squads else [], [rule] if heros else [], alive, "H", 1, faction)
	_t.unit(system, 2, "Foe", 3, 1, 20.0, 0.0)
	var at_start := await _landing(_t.start.bind(units[1]), units[1])
	assert_bool(CoreActivation.session_open(units[0].unit_id)).override_failure_message("\n".join(_t.lines)).is_true()
	_t.main.object_manager.set_movement_cap(CoreActivation.CAP_ADVANCE)
	var at_end := await _landing(_t.end.bind(units[1]), units[1]) if rule == "Teleport" else {}
	prints("LONEHERO3 landing", system, rule, "squad", squads, "hero", heros, "alive", alive, "start", at_start, "end", at_end)
	assert_bool(not at_start.is_empty()).override_failure_message("\n".join(_t.lines)).is_equal(offered and rule == "Ethereal")
	assert_bool(not at_end.is_empty()).override_failure_message("\n".join(_t.lines)).is_equal(offered and rule == "Teleport")


## The landing takes the lone Hero along and Ethereal costs him the 6 inches of that activation; Teleport at the end stands.
@warning_ignore("unused_parameter")
func test_a_lone_heros_landing_moves_him_and_is_paid(system: String, faction: String, rule: String, reach: float, test_parameters := [
		["aof", "ghostly_undead", "Ethereal", 6.0], ["gf", "human_inquisition", "Teleport", 3.0]]) -> void:
	var units := await _table(system, [], [rule], false, "H", 1, faction)
	_t.unit(system, 2, "Foe", 3, 1, 20.0, 0.0)
	var model := units[1].models[0] as ModelInstance
	var from := model.node.global_position.x
	var early := rule == "Ethereal"
	var first := await _landing(_t.start.bind(units[1]), units[1], reach - 0.5 if early else 0.0)
	if early:
		assert_dict(first).is_equal({"reach": reach})
		assert_float(_t.cap_inches(model, CoreActivation.CAP_ADVANCE)).is_equal_approx(0.0, 0.05)
		assert_float(_t.cap_inches(model, CoreActivation.CAP_RUSH)).is_equal_approx(6.0, 0.05)
		await _t.walk(units[1], 5.0, 0.0, CoreActivation.CAP_RUSH)
		await _t.end(units[1])
		assert_float((model.node.global_position.x - from) / INCH).is_equal_approx(reach - 0.5 + 5.0, 0.1)
		assert_float(_t.cap_inches(model, CoreActivation.CAP_ADVANCE)).override_failure_message("paid once").is_equal_approx(6.0, 0.05)
	else:
		_t.main.object_manager.set_movement_cap(CoreActivation.CAP_ADVANCE)
		assert_dict(await _landing(_t.end.bind(units[1]), units[1], reach - 0.5)).is_equal({"reach": reach})
		assert_float((model.node.global_position.x - from) / INCH).is_equal_approx(reach - 0.5, 0.1)
	assert_bool(units[0].is_activated).override_failure_message("\n".join(_t.lines)).is_true()
	assert_bool("\n".join(_t.lines).contains(rule)).override_failure_message("\n".join(_t.lines)).is_true()


## The note of a landing left over from an activation that never ended (a table saved in the middle of it) costs him nothing.
func test_an_old_landing_costs_a_lone_hero_nothing() -> void:
	var units := await _table("aof", [], ["Ethereal"], false, "H", 1, "ghostly_undead")
	_t.unit("aof", 2, "Foe", 3, 1, 20.0, 0.0)
	units[1].unit_properties["teleport_activation"] = AiActRecorder.activation_serial
	assert_dict(await _landing(_t.start.bind(units[1]), units[1])).is_equal({"reach": 6.0})
	assert_float(_t.cap_inches(units[1].models[0], CoreActivation.CAP_ADVANCE)).is_equal_approx(6.0, 0.05)


## A lone Hero who has walked his whole Advance has no inches left to pay Ethereal with at the End; after a Rush's half he has.
@warning_ignore("unused_parameter")
func test_a_lone_hero_pays_for_a_late_ethereal_landing(cap: int, inches: float, offered: bool, test_parameters := [
		[CoreActivation.CAP_ADVANCE, 6.0, false], [CoreActivation.CAP_RUSH, 5.0, true]]) -> void:
	var units := await _table("aof", [], ["Ethereal"], false, "H", 1, "ghostly_undead")
	_t.unit("aof", 2, "Foe", 3, 1, 20.0, 0.0)
	await _landing(_t.start.bind(units[1]), units[1])
	await _t.walk(units[1], inches, 0.0, cap)
	var at_end := await _landing(_t.end.bind(units[1]), units[1])
	assert_bool(not at_end.is_empty()).override_failure_message("\n".join(_t.lines)).is_equal(offered)


## The recovery roll of a Shaken unit at the start of the round, also under a book's own name for it.
@warning_ignore("unused_parameter")
func test_the_recovery_roll_follows_who_prints_it(system: String, faction: String, rule: String, squads: bool, heros: bool, alive: bool,
		rolls: bool, test_parameters := [
		["gf", "titan_lords", "Honor Code", true, false, false, false], ["gf", "titan_lords", "Honor Code", false, true, false, true],
		["gf", "titan_lords", "Honor Code", true, false, true, true], ["aof", "chivalrous_kingdoms", "Vale Oath", true, false, false, false],
		["aof", "chivalrous_kingdoms", "Vale Oath", false, true, false, true], ["gf", "change_disciples", "Steadfast", true, false, false, false],
		["gf", "change_disciples", "Steadfast", false, true, false, true], ["gf", "battle_brothers", "Battleborn", false, true, false, true]]) -> void:
	var units := await _table(system, [rule] if squads else [], [rule] if heros else [], alive, "H", 1, faction)
	for u in units:
		u.is_shaken = true
	assert_bool(SkirmishTable.next_dice(_t.main, [6])).is_true()
	await ReplacedTable.battleborn_recovery(_t.main)
	var said := "\n".join(_t.lines)
	prints("LONEHERO3 recovery", system, rule, "squad", squads, "hero", heros, "alive", alive, "|", " / ".join(_t.lines.slice(-2)))
	assert_bool(said.contains("%s: " % rule)).override_failure_message(said).is_equal(rolls)
	for u in units:
		assert_bool(u.is_shaken).override_failure_message(said).is_equal(not rolls)


## The player's Auto Advance to a far point goes as far as the unit may: the Musician's inch is his who prints it.
@warning_ignore("unused_parameter")
func test_the_auto_advance_counts_the_musician_who_prints_it(system: String, squads: bool, heros: bool, alive: bool, want: float,
		test_parameters := [["gf", true, false, false, 6.0], ["gf", false, true, false, 7.0], ["aof", true, false, false, 6.0],
		["aof", false, true, false, 7.0], ["gf", true, true, true, 7.0]]) -> void:
	var units := await _table(system, ["Musician"] if squads else [], ["Musician"] if heros else [], alive)
	_t.unit(system, 2, "Foe", 3, 1, 28.0, 0.0)
	if alive:   # he walks with his squad: side by side
		for i in 3:
			(units[0].models[i] as ModelInstance).node.global_position = Vector3(-11.0 * INCH, 0.0, 1.5 * (i + 1) * INCH)
	var node: Node3D = (units[1].models[0] as ModelInstance).node
	var from := Vector2(node.global_position.x, node.global_position.z)
	assert_bool(await _t.start(units[1])).override_failure_message("\n".join(_t.lines)).is_true()
	await _t.main.solo_begin_auto(units[0], AiDecision.Action.ADVANCE)
	for click in 2:   # the first click shows where the models end, the second goes there
		await SoloHarness.click_auto_point(_t.main, Vector3(9.0 * INCH, 0.0, node.global_position.z))
		await E2EBoot.settle(get_tree())
	var got := Vector2(node.global_position.x, node.global_position.z).distance_to(from) / INCH
	prints("LONEHERO3 auto advance", system, "squad", squads, "hero", heros, "alive", alive, "got", snappedf(got, 0.01), "|", " / ".join(_t.lines.slice(-2)))
	assert_float(got).override_failure_message("\n".join(_t.lines)).is_equal_approx(want, 0.15)


## Instinctive binds the shot of the lone Hero who prints it to the closest enemy; the fallen squad's binds him no more.
@warning_ignore("unused_parameter")
func test_instinctive_binds_who_prints_it(system: String, faction: String, squads: bool, heros: bool, alive: bool, refused: bool,
		test_parameters := [["gf", "goblin_reclaimers", true, false, false, false], ["gf", "goblin_reclaimers", false, true, false, true],
		["aof", "goblins", false, true, false, true], ["gf", "goblin_reclaimers", true, true, true, true]]) -> void:
	var units := await _table(system, ["Instinctive"] if squads else [], ["Instinctive"] if heros else [], alive, "H", 1, faction)
	_t.unit(system, 2, "Near", 1, 1, -3.0, 0.0)
	var far := _t.unit(system, 2, "Far", 1, 1, 3.0, 6.0)
	assert_bool(await _t.start(units[1])).override_failure_message("\n".join(_t.lines)).is_true()
	await _t.shoot(units[0], far)
	var said := "\n".join(_t.lines)
	prints("LONEHERO3 instinctive", system, "squad", squads, "hero", heros, "alive", alive, "|", " / ".join(_t.lines.slice(-3)))
	assert_bool(said.contains("must shoot the closest")).override_failure_message(said).is_equal(refused)


## With no enemy in reach at the start, the lone Hero's shot is judged from where his Advance took him.
@warning_ignore("unused_parameter")
func test_instinctive_judges_a_lone_hero_from_where_he_moved_to(aim_far: bool, test_parameters := [[true], [false]]) -> void:
	var units := await _table("gf", [], ["Instinctive"], false, "H", 1, "goblin_reclaimers")
	var foes: Array[GameUnit] = [_t.unit("gf", 2, "Near", 1, 1, 17.0, 0.0), _t.unit("gf", 2, "Far", 1, 1, 19.0, 0.0)]
	assert_bool(await _t.start(units[1])).override_failure_message("\n".join(_t.lines)).is_true()
	await _t.walk(units[1], 6.0, 0.0, CoreActivation.CAP_ADVANCE)
	await _t.shoot(units[0], foes[1 if aim_far else 0])
	var said := "\n".join(_t.lines)
	assert_bool(said.contains("must shoot the closest")).override_failure_message(said).is_equal(aim_far)
	assert_bool(said.contains("Instinctive +1")).override_failure_message(said).is_equal(not aim_far)


## An End the core does not take over (a move under Charge, farther than a Rush goes): a lone Hero who prints Instinctive and
## attacks nobody says so in one line; the fallen squad's Instinctive writes none.
@warning_ignore("unused_parameter")
func test_a_lone_hero_says_that_he_ends_without_his_instinctive_attack(squads: bool, heros: bool, alive: bool, said_it: bool,
		test_parameters := [[false, true, false, true], [true, false, false, false], [true, false, true, true]]) -> void:
	var units := await _table("aof", ["Instinctive"] if squads else [], ["Rapid Charge Aura"] + (["Instinctive"] if heros else []), alive,
		"H", 1, "goblins")
	_t.unit("aof", 2, "Foe", 1, 1, 6.0, -8.0)
	assert_bool(await _t.start(units[1])).override_failure_message("\n".join(_t.lines)).is_true()
	var all: Array = units[0].get_alive_models_with_attached()
	await _t.walk(units[0], 15.0, 0.0, CoreActivation.CAP_CHARGE, all)
	assert_float((units[1].models[0] as ModelInstance).node.global_position.x / INCH).is_equal_approx(4.0, 0.1)
	await _t.end(units[0])
	var said := _t.lines.filter(func(l: String) -> bool: return l.contains("ended its activation without attacking"))
	prints("LONEHERO4 declined squad", squads, "hero", heros, "alive", alive, "|", " / ".join(_t.lines.slice(-4)))
	assert_int(said.size()).override_failure_message("\n".join(_t.lines)).is_equal(1 if said_it else 0)


## Ambush Re-Deployment is offered at the player's End to the lone Hero who prints it: he leaves the table with his unit.
@warning_ignore("unused_parameter")
func test_ambush_redeployment_is_offered_to_who_prints_it(squads: bool, heros: bool, offered: bool, test_parameters := [
		[true, false, false], [false, true, true]]) -> void:
	var units := await _table("gf", ["Ambush Re-Deployment"] if squads else [], ["Ambush Re-Deployment"] if heros else [], false, "H", 1, "elven_jesters")
	_t.unit("gf", 2, "Foe", 3, 1, 20.0, 0.0)
	assert_bool(await _t.start(units[1])).override_failure_message("\n".join(_t.lines)).is_true()
	SoloHarness.instant(_t.main, false)   # an instant table answers no question
	var state := {"asked": false, "done": false}
	var run := func() -> void:
		await _t.end(units[1])
		state.done = true
	run.call()
	for i in 90:
		state.asked = state.asked or _t.press_button("Withdraw")
		if state.done:
			break
		await get_tree().process_frame
	var said := "\n".join(_t.lines)
	assert_bool(state.done).override_failure_message("the End did not come back").is_true()
	assert_bool(state.asked).override_failure_message(said).is_equal(offered)
	assert_bool(SoloController.waits_in_reserve(units[1])).override_failure_message(said).is_equal(offered)
	assert_bool(said.contains("Ambush Re-Deployment: Squad leaves the table")).override_failure_message(said).is_equal(offered)


## A drag that runs dry at the Advance distance names a lone Hero as an enemy in charge reach, as it names a squad.
@warning_ignore("unused_parameter")
func test_the_charge_hint_names_a_lone_hero(alive: bool, test_parameters := [[false], [true]]) -> void:
	await _table("gf", [], [], alive, "H", 2)
	var runner := _t.unit("gf", 1, "Runner", 1, 1, -1.0, 0.0)
	(runner.models[0] as ModelInstance).node.add_to_group("miniature")   # as a spawned model is: the drag's cap reads the group
	assert_bool(await _t.start(runner)).override_failure_message("\n".join(_t.lines)).is_true()
	await _t.walk(runner, -8.0, 0.0, CoreActivation.CAP_ADVANCE)
	assert_bool(_t.toast_shows("To charge Squad")).is_true()


## The Hold for an Indirect gun is offered while a model that carries one lives: not for the gun of a squad that fell.
@warning_ignore("unused_parameter")
func test_the_hold_for_an_indirect_gun_follows_who_carries_it(squads: bool, heros: bool, alive: bool, offered: bool, test_parameters := [
		[true, false, false, false], [false, true, false, true], [true, false, true, true]]) -> void:
	_guns = {"Squad": ["Indirect"] if squads else [], "Chief": ["Indirect"] if heros else []}
	var units := await _table("gf", [], [], alive)
	assert_bool(await _t.start(units[1])).override_failure_message("\n".join(_t.lines)).is_true()
	assert_bool(CoreActivation.indirect_waives(units[0], true, true)).is_equal(offered)
	assert_bool(CoreActivation.can_select_hold(units[0], _t.main)).is_equal(offered)


## Below 199 and in AoF: Regiments the squad's list still answers.
@warning_ignore("unused_parameter")
func test_older_versions_and_regiments_keep_the_squads_answer(system: String, epoch: int, faction: String, rule: String, test_parameters := [
		["gf", 198, "human_inquisition", "Teleport"], ["aofr", 199, "ghostly_undead", "Ethereal"], ["gf", 199, "human_inquisition", ""]]) -> void:
	var units := await _table(system, ["Teleport", "Ethereal", "Musician"], [], false, "H", 1, faction)
	_t.need_epoch(epoch)
	var hint := ChargeHint.enemy_in_reach(_t.unit(system, 2, "Runner", 1, 1, -5.0, 0.0), units, 12.0)
	assert_str(CoreActivation.teleport_rule_name(units[0])).is_equal(rule)
	assert_float(SoloController.musician_move_bonus_in(units[0])).is_equal(1.0 if not rule.is_empty() else 0.0)
	assert_object(hint).is_equal(null if not rule.is_empty() else units[0])
