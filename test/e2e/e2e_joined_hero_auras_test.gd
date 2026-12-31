extends GdUnitTestSuite
## "<X> Aura" gives X to its bearer and to the bearer's unit (Grimdark Future / Age of Fantasy army books 3.6.1). Some books
## know the rule under the aura's name only: there the other members of a joined unit got a name that no reader knew. Every
## member has the rule while a living member of its unit bears the aura, once, whether or not the book also has the bare rule.
## Real: main.tscn, the import's aura pass, the mechanics maps, the player's shot, charge and drag, the rules core's dice.
## Constructed: only the units (Quality 4, Defense 4).
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const EPOCH := 199   # EPOCH_199_MARK_GRANTS (core/nml-core/src/acts.rs)
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 2, "count": 3, "rules": []}

var _t: SkirmishTable
var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests


## Three plain Warriors joined by a Hero of `faction`; `bearer` ("Hero" | "Warriors") carries `aura`. `epoch` 0 = today's.
func _joined(seat: String, system: String, faction: String, aura: String, bearer := "Hero", epoch := 0) -> Array[GameUnit]:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(EPOCH)
	if epoch > 0:
		AiActRecorder.rules_epoch = epoch
	var melee := aura.begins_with("Thrust")
	var host := _t.unit(system, 1, "Warriors", 3, 1, 0.0, 0.0, BLADE if melee else {}, [aura] if bearer == "Warriors" else [])
	var hero := _t.unit(system, 1, "Hero", 1, 3, 0.0, 4.0, BLADE.merged({"count": 1}, true) if melee else {}, ["Hero"] + ([aura] if bearer == "Hero" else []))
	for u: GameUnit in [host, hero]:
		u.unit_properties["faction_folder"] = faction
		var rules: Array[String] = []   # typed, as every imported unit has them (`OPRUnit.special_rules`)
		rules.assign(u.get_special_rules())
		u.unit_properties["special_rules"] = rules
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	OPRArmyManager.expand_auras_of([host], {host: host})
	return [host, hero]


func _foe(system: String, x_in: float) -> GameUnit:
	return _t.unit(system, 2, "Wall", 5, 6, x_in, 0.0, BLADE.merged({"count": 5}, true))


func _fall(u: GameUnit) -> void:
	for m: ModelInstance in u.models:
		m.is_alive = false
		m.wounds_current = 0


func _log() -> String:
	return "\n".join(_t.lines)


## The to-hit number of `who`'s attack: the dice line right before "`who` fires Rifle" or "`who` strikes with Blade".
func _hits_on(who: String) -> String:
	var number := "no dice"
	for line: String in _t.lines:
		if line.contains(" hit") and line.ends_with("+)"):
			number = line.right(3).left(2)
		elif line.begins_with(who + " fires Rifle") or line.begins_with(who + " strikes with Blade"):
			return number
	return "no attack"


## The Wall strikes back until `done`: hotseat asks on a card, the AI and an instant online table answer by themselves.
func _strike_back_until(done: Array) -> void:
	while done.is_empty():
		for c: Node in _t.main.get_children():
			if c is PromptCard and (c as PromptCard).title == "Strike back?":
				(c as PromptCard).resolve(true)
		await get_tree().process_frame


## The player activates the unit and shoots or charges `foe`.
func _attack(host: GameUnit, foe: GameUnit, charge := false) -> void:
	assert_bool(await _t.start(host)).override_failure_message("no activation:\n" + _log()).is_true()
	if charge:
		var done: Array = []
		_strike_back_until(done)
		await preload("res://test/support/table_melee.gd").human_charge(_t.main, host, foe)
		done.append(true)
		await E2EBoot.settle(get_tree())
	else:
		await _t.shoot(host, foe)


## Precision Shooter Aura: the unit's ordinary weapon hits one better.
func test_the_unit_shoots_with_the_precision_of_its_hero(seat: String, system: String, faction: String, test_parameters := [
		["H", "gf", "human_inquisition"], ["S", "gf", "ratmen_clans"], ["O", "gf", "ratmen_clans"], ["H", "aof", "beastmen"]]) -> void:
	var units := await _joined(seat, system, faction, "Precision Shooter Aura")
	await _attack(units[0], _foe(system, 12.0))
	assert_str(_hits_on("Warriors")).override_failure_message(_log()).is_equal("3+")
	assert_str(_hits_on("Hero")).override_failure_message(_log()).is_equal("3+")


## Rapid Charge Aura: 4 inches more for the Charge of every member, 4 once where the book also has Rapid Charge.
func test_every_model_charges_with_the_hero(seat: String, system: String, faction: String, test_parameters := [
		["H", "gf", "eternal_dynasty"], ["S", "gf", "saurian_starhosts"], ["O", "gf", "eternal_dynasty"], ["H", "aof", "goblins"],
		["H", "aof", "saurians"], ["H", "gf", "alien_hives"], ["H", "aof", "dark_elves"], ["H", "aof", "daemons_of_war"]]) -> void:
	var units := await _joined(seat, system, faction, "Rapid Charge Aura")
	for u in units:
		assert_float(_t.cap_inches(u.models[0], CoreActivation.CAP_CHARGE)).override_failure_message("%s charges" % u.get_name()).is_equal(16.0)
		assert_float(_t.cap_inches(u.models[0], CoreActivation.CAP_RUSH)).is_equal(12.0)
	assert_float(float(SoloController.move_bands_for_unit(units[0], _t.main.movement_range_controller)["charge"])).is_equal(16.0)


## Increased Shooting Range Aura: 6 inches more for every member. A unit can bear it itself (DAO Union): then its Hero has it.
func test_every_member_shoots_farther(seat: String, system: String, faction: String, bearer: String, test_parameters := [
		["H", "gf", "dwarf_guilds", "Hero"], ["S", "gf", "dwarf_guilds", "Hero"], ["O", "gf", "dwarf_guilds", "Hero"],
		["H", "gf", "dao_union", "Warriors"], ["H", "aof", "havoc_dwarves", "Hero"], ["H", "aof", "shadow_stalkers", "Hero"],
		["H", "gf", "alien_hives", "Hero"], ["H", "gf", "blessed_sisters", "Warriors"], ["H", "aof", "ratmen", "Warriors"]]) -> void:
	var units := await _joined(seat, system, faction, "Increased Shooting Range Aura", bearer)
	for u in units:
		assert_int(CoreActivation.boardless_range_bonus_in(u)).override_failure_message("%s without a board" % u.get_name()).is_equal(6)
	await _attack(units[0], _foe(system, 29.0))
	for u in units:
		assert_str(_hits_on(u.get_name())).override_failure_message("%s has no shot:\n%s" % [u.get_name(), _log()]).is_equal("4+")


## Thrust in Melee Aura: +1 to hit and AP(+1) for the unit's ordinary weapons on the charge; the strike back stays plain.
func test_the_unit_charges_with_thrust(seat: String, system: String, faction: String, test_parameters := [
		["H", "aof", "goblins"], ["S", "aof", "shadow_stalkers"], ["O", "aof", "goblins"], ["H", "gf", "infected_colonies"]]) -> void:
	var units := await _joined(seat, system, faction, "Thrust in Melee Aura")
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 6, 6, 6])).is_true()   # a hit, so the Wall has a save to name
	await _attack(units[0], _foe(system, 1.3), true)
	for u in units:
		assert_int(_t.count("Thrust in Melee: %s gets +1 to hit and AP(+1) with Blade on the charge" % u.get_name())).override_failure_message(_log()).is_equal(1)
	assert_str(_hits_on("Warriors")).override_failure_message(_log()).is_equal("3+")
	assert_str(_log()).contains("Wall saves on 5+ (Def 4+, AP 1)")
	assert_str(_log()).not_contains("AP 2")
	assert_str(_hits_on("Wall")).override_failure_message(_log()).is_equal("4+")


## The rule ends with its last bearer: the unit has none of the four once its Hero has fallen.
func test_the_rule_ends_with_the_hero() -> void:
	var units := await _joined("H", "gf", "ratmen_clans", "Precision Shooter Aura")
	_fall(units[1])
	await _attack(units[0], _foe("gf", 12.0))
	assert_str(_hits_on("Warriors")).override_failure_message(_log()).is_equal("4+")
	for row: Array in [["eternal_dynasty", "Rapid Charge"], ["dwarf_guilds", "Increased Shooting Range"]]:
		units[0].unit_properties.merge({"faction_folder": row[0], "special_rules": [row[1]]}, true)
		units[1].unit_properties.merge({"faction_folder": row[0], "special_rules": ["Hero", row[1] + " Aura", row[1]]}, true)
		assert_float(_t.cap_inches(units[0].models[0], CoreActivation.CAP_CHARGE)).override_failure_message(row[1]).is_equal(12.0)
		assert_int(CoreActivation.boardless_range_bonus_in(units[0])).override_failure_message(row[1]).is_equal(0)


func test_thrust_ends_with_the_hero() -> void:
	var units := await _joined("H", "aof", "goblins", "Thrust in Melee Aura")
	_fall(units[1])
	await _attack(units[0], _foe("aof", 1.3), true)
	assert_str(_hits_on("Warriors")).override_failure_message(_log()).is_equal("4+")


## A game recorded before 199 keeps its reading: the unit has nothing of the four auras.
func test_an_older_game_keeps_its_reading() -> void:
	var units := await _joined("H", "gf", "eternal_dynasty", "Rapid Charge Aura", "Hero", EPOCH - 1)
	assert_float(_t.cap_inches(units[0].models[0], CoreActivation.CAP_CHARGE)).is_equal(12.0)
	for row: Array in [[units[0], []], [units[1], ["Hero", "Increased Shooting Range Aura"]]]:
		row[0].unit_properties.merge({"faction_folder": "dwarf_guilds", "special_rules": row[1] + ["Increased Shooting Range"]}, true)
	assert_int(CoreActivation.boardless_range_bonus_in(units[0])).is_equal(0)


## Units made by the import itself, whose rule lists are typed: the unit keeps its own rules and reads the aura.
func test_an_imported_unit_keeps_its_rules() -> void:
	AiActRecorder.rules_epoch = EPOCH
	var units: Array[GameUnit] = []
	for rules: Array in [["Fearless"], ["Hero", "Rapid Charge Aura"]]:
		var listed := OPRApiClient.OPRUnit.new()
		listed.id = "u%d" % units.size()
		listed.size = 1
		listed.game_system = "gf"
		listed.special_rules.append_array(rules)
		var node: Node3D = auto_free(Node3D.new())
		add_child(node)
		var nodes: Array[Node3D] = [node]
		units.append(EquipmentDistributor.create_from_opr_unit(listed, nodes, 1))
		units[-1].unit_properties["faction_folder"] = "eternal_dynasty"
	EquipmentDistributor.attach_hero_to_unit(units[1], units[0])
	OPRArmyManager.expand_auras_of([units[0]], {units[0]: units[0]})
	assert_bool(units[0].get_special_rules().is_typed()).is_true()
	assert_array(AuraPicks.live_rules(units[0], units[0].get_special_rules())).is_equal(["Fearless", "Rapid Charge Aura"])
