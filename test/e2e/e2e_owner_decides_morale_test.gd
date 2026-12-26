extends GdUnitTestSuite
## Who tests morale and where No Retreat's wound lands is the owner's choice on every path into a test: a Blast spill, a damage spell,
## a move-through weapon, a lost melee. The choice is made once per game and kept. Without an answer the core decides that one test.
## GF / AoF / Firefight / Skirmish Core Rules v3.6.1, Hero and Morale; army books v3.6.1, No Retreat.
## Real: the main scene, the card's Activate, the targeting click, the table's cast and drop doors, the core. The guest is the wire net.

const INCH := 0.0254
const MORTAR := {"name": "Mortar", "range_in": 24, "attacks": 1, "count": 1, "rules": ["Blast(4)", "AP(4)"]}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 2, "count": 1, "rules": ["AP(4)"]}
const STRAFE := {"name": "Strafe Gun", "range_in": 24, "attacks": 1, "count": 1, "rules": ["Crossing Strike", "AP(4)"]}
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 3, "rules": ["AP(4)"]}
const TEMPEST := {"name": "Electric Tempest", "threshold": 2, "range_in": 12, "needs_los": false,
	"target": {"side": "enemy", "count": 1, "kind": "unit"}, "effect": {"kind": "damage", "hits": 1, "weapon_rules": ["AP(4)"]}}

var _t: SkirmishTable
var _asked: Array
var _answered: Dictionary
var _says: String   # the guest's answer to the Hero question ("" = none comes)
var _places: bool   # the guest answers where No Retreat's wound lands
var _to_place: int   # the wounds that question named


func before_test() -> void:
	_asked = []
	_answered = {}
	_says = "unit"
	_places = true
	_to_place = 0


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## The guest's side of the wire: one die of a batch holds and the rest fail; it strikes back, and names the last model for every
## wound, but the first one for No Retreat's.
func _guest_answers() -> void:
	if _t.net == null:
		return
	for f in _t.net.wire.duplicate():
		if str(f["t"]) != "request_roll" or _answered.has(int(f["p"]["req"])):
			continue
		var p: Dictionary = f["p"]
		_answered[int(p["req"])] = true
		if str(p["kind"]) == "choice":
			var c: Dictionary = p["ask"]["choice"]
			var id := str(c["id"])
			_asked.append(id)
			var options: Array = c["options"]
			var answer := str(options[0 if id.begins_with("wound_alloc:morale:") or id.begins_with("strike_back:") else -1])
			if id.begins_with("hero_morale:"):
				answer = _says
			elif id.begins_with("wound_alloc:morale:"):
				_to_place = int(c["wounds"])
				answer = answer if _places else ""
			_t.answer_owner(int(p["req"]), [answer] if answer != "" else [])
		else:
			var faces: Array = []
			faces.resize(int(p["count"]))
			faces.fill(1)
			if faces.size() > 1:
				faces[0] = 6
			_t.answer_owner(int(p["req"]), faces)


## Runs `go` while the guest answers its frames and the player at this table answers the Hero card with "Use unit".
func _play(go: Callable) -> void:
	var done := [false]
	(func() -> void:
		await go.call()
		done[0] = true).call()
	var until := Time.get_ticks_msec() + 20000
	while not done[0] and Time.get_ticks_msec() < until:
		_guest_answers()
		for card: PromptCard in _t.main.find_children("*", "PromptCard", false, false):
			if card.title == "Hero morale" and not card.is_queued_for_deletion():
				_asked.append("card")
				card.resolve(false)
				SoloHarness.instant(_t.main)
		await get_tree().process_frame
	if _t.net != null:
		_t.net.human_slots = []   # the guest is gone before the table is freed
	assert_bool(done[0]).override_failure_message("it never ends: %s\n%s" % [_asked, "\n".join(_t.lines)]).is_true()


## P2's Mates (`left` of `size` models stand) at `x`, `z` with their Captain: joined in GF and AoF, beside them in the skirmish systems.
func _mates(sys: String, size: int, left: int, x: float, z: float, rules: Array = [], folder := "") -> GameUnit:
	var mates := _t.unit(sys, 2, "Mates", size, 1, x, z, {}, rules)
	mates.unit_properties["quality"] = 5
	mates.unit_properties["faction_folder"] = folder
	for i in range(left, size):
		(mates.models[i] as ModelInstance).apply_damage(1)
		_t.main.opr_army_manager.set_loose_model_dead(mates.models[i].node, 2, true, mates.unit_id)
	return mates


func _captain(sys: String, player: int, host: GameUnit, x: float, z: float) -> void:
	var hero := _t.unit(sys, player, "Captain", 1, 6, x, z, {}, ["Hero"])
	hero.unit_properties["quality"] = 2
	if sys in ["gf", "aof"]:
		EquipmentDistributor.attach_hero_to_unit(hero, host)


func _shooter(sys: String, weapon: Dictionary, faces: Array) -> GameUnit:
	var shooter := _t.unit(sys, 1, "Gunner", 1, 3, 0.0, 0.0, weapon, ["Caster(2)"])
	shooter.unit_properties["quality"] = 2
	shooter.unit_properties["faction_folder"] = "human_inquisition"
	shooter.casts_current = 2
	_t.unit(sys, 1, "Other", 1, 3, 0.0, 12.0)
	assert_bool(await _t.start(shooter)).is_true()
	assert_bool(SkirmishTable.next_dice(_t.main, faces)).is_true()
	return shooter


func _boot(seat: String) -> void:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(199)
	if seat == "O":
		_t.seat_guest(30.0)
		return
	var ask := func(e: Dictionary) -> void:   # the headless batch asks nothing: off once the last loss is on the table
		if str(e["text"]).begins_with("Mates loses a model (1/") or str(e["text"]).begins_with("Charger loses a model"):
			SoloHarness.instant(_t.main, false)
	_t.main.battle_log.entry_added.connect(ask)


func _attack(path: String, sys: String, mates_ready := Callable()) -> GameUnit:
	var spell := path == "spell"
	var mates := _mates(sys, 6 if spell else 3, 5 if spell else 2, {"spell": 8.0, "strafe": 3.0, "surprise": 4.0}.get(path, 12.0), 3.0 if path == "spill" else 0.0)
	var at: Vector3 = (mates.models[0] as ModelInstance).node.global_position / INCH
	_captain(sys, 2, mates, at.x, at.z + 5.0)
	var squad := _t.unit(sys, 2, "Squad", 2, 1, 12.0, 0.0) if path == "spill" else null
	if mates_ready.is_valid():
		mates_ready.call(mates)
	var shooter := await _shooter(sys, {"spill": MORTAR, "shot": RIFLE, "strafe": STRAFE}.get(path, {}), [6, 6] if path == "shot" else [6, 6, 6, 6, 1] if _t.net == null else [6])
	match path:
		"spell":
			await _play(func() -> void: await _t.main._run_human_cast_core(shooter, shooter, TEMPEST, [mates]))
		"surprise":
			shooter.unit_properties["faction_folder"] = "alien_hives"   # an army that fields the rule
			shooter.unit_properties["special_rules"] = ["Surprise Attack(1)"]
			await _play(func() -> void: await CoreActivation.run_surprise(_t.main, shooter))
		"terrain":
			await _play(func() -> void: await CoreActivation.run_dangerous(_t.main, mates, 2, {"check_morale": true}))
		"wounds":   # one model has just fallen, its test is still owed
			(mates.models[1] as ModelInstance).apply_damage(1)
			await _play(func() -> void: await CoreActivation.run_wound_morale(_t.main, mates, 3, 8))
		"strafe":
			var node: Node3D = (shooter.models[0] as ModelInstance).node
			var from := node.global_position
			node.global_position = from + Vector3(6.0 * INCH, 0, 0)
			shooter.unit_properties["moved_round"] = 1
			_t.main.attacked_unit_drag_refused(shooter, 6.0)
			await _play(func() -> void:
				await CoreActivation.human_strafing(_t.main, [{"node": node, "inches": 6.0,
					"path": PackedVector2Array([Vector2(from.x, from.z), Vector2(node.global_position.x, from.z)])}])
				await _t.end(shooter))
		_:
			await _play(func() -> void: await _t.shoot(shooter, squad if path == "spill" else mates))
	return mates


func _hero_lines() -> Array:
	return _t.lines.filter(func(l: String) -> bool: return l.contains("lends its Quality to Mates") or l.contains("on behalf of Mates"))


@warning_ignore("unused_parameter")
func test_the_owner_is_asked_who_tests(path: String, sys: String, seat: String, test_parameters := [["shot", "gff", "O"], ["spill", "gff", "O"],
		["spill", "aofs", "O"], ["spill", "gff", "H"], ["spell", "gf", "O"], ["spell", "gff", "O"], ["strafe", "gf", "O"], ["strafe", "gff", "O"]]) -> void:
	await _boot(seat)
	var mates := await _attack(path, sys)
	var why := "%s\n%s" % [_asked, "\n".join(_t.lines)]
	assert_int(_asked.count("card" if seat == "H" else "hero_morale:%s" % mates.unit_id)).override_failure_message(why).is_equal(1)
	assert_array(_hero_lines()).override_failure_message("the owner said the unit tests:\n" + why).is_empty()
	assert_bool(mates.unit_properties.get("hero_tests_morale", true)).override_failure_message(why).is_false()


## The choice made earlier in the game counts without a new question.
@warning_ignore("unused_parameter")
func test_the_earlier_choice_is_kept(path: String, stored: bool, test_parameters := [["shot", false], ["spill", false], ["spill", true]]) -> void:
	await _boot("O")
	var mates := await _attack(path, "gff", func(u: GameUnit) -> void: u.unit_properties["hero_tests_morale"] = stored)
	var why := "%s\n%s" % [_asked, "\n".join(_t.lines)]
	assert_array(_asked.filter(func(id: String) -> bool: return id == "hero_morale:%s" % mates.unit_id)).override_failure_message(why).is_empty()
	assert_int(_hero_lines().size()).override_failure_message(why).is_equal(1 if stored else 0)


## No answer: the core takes the Hero for this test, asks once and keeps nothing.
@warning_ignore("unused_parameter")
func test_without_an_answer_the_core_decides_this_test(path: String, sys: String, test_parameters := [["spill", "gff"], ["surprise", "gf"],
		["terrain", "gf"], ["wounds", "gf"]]) -> void:
	await _boot("O")
	_says = ""
	var mates := await _attack(path, sys)
	var why := "%s\n%s" % [_asked, "\n".join(_t.lines)]
	assert_int(_asked.count("hero_morale:%s" % mates.unit_id)).override_failure_message(why).is_equal(1)
	assert_int(_hero_lines().size()).override_failure_message(why).is_equal(1)
	assert_bool(mates.unit_properties.has("hero_tests_morale")).override_failure_message(why).is_false()


## A Shaken unit fails without a die: there is nothing to choose, so the first choice of the game stays open.
@warning_ignore("unused_parameter")
func test_a_shaken_unit_is_not_asked(path: String, sys: String, test_parameters := [["shot", "gf"], ["surprise", "gf"], ["terrain", "gf"],
		["wounds", "gf"]]) -> void:
	await _boot("O")
	var mates := await _attack(path, sys, func(u: GameUnit) -> void: u.is_shaken = true)
	var why := "%s\n%s" % [_asked, "\n".join(_t.lines)]
	assert_bool(why.contains("Mates is already Shaken")).override_failure_message("fixture: " + why).is_true()
	assert_int(_asked.count("hero_morale:%s" % mates.unit_id)).override_failure_message(why).is_equal(0)
	assert_bool(mates.unit_properties.has("hero_tests_morale")).override_failure_message(why).is_false()


## The loser of a melee: a charger that chose the unit keeps it. Against the computer the player is asked at the first test.
@warning_ignore("unused_parameter")
func test_a_losing_charger_tests_as_its_owner_says(seat: String, stored: bool, test_parameters := [["O", true], ["S", false]]) -> void:
	await _boot(seat)
	var charger := _t.unit("aofs", 1, "Charger", 3, 1, 10.7, 0.0, {"name": "Knife", "range_in": 0, "attacks": 1, "count": 3, "rules": []})
	charger.unit_properties["quality"] = 6
	if stored:
		charger.unit_properties["hero_tests_morale"] = false
	_captain("aofs", 1, charger, 6.0, 0.0)
	_t.unit("aofs", 1, "Other", 1, 3, 0.0, 12.0)
	var foe := _t.unit("aofs", 2, "Foe", 1, 12, 12.0, 0.0, {"name": "Axe", "range_in": 0, "attacks": 1 if seat == "S" else 2, "count": 1, "rules": ["AP(4)"]})
	foe.unit_properties["quality"] = 2
	assert_bool(await _t.start(charger)).is_true()
	# No hit, (the computer's one hit), a failed save, a morale die the Hero would pass.
	assert_bool(SkirmishTable.next_dice(_t.main, [2, 2, 2, 6, 1, 3] if seat == "S" else [2, 2, 2, 1, 3])).is_true()
	await _play(func() -> void: await _t.main._run_human_attack(charger, foe, true))
	var why := "\n".join(_t.lines)
	assert_bool(why.contains("Charger loses the melee")).override_failure_message("fixture: " + why).is_true()
	assert_array(_asked.filter(func(id: String) -> bool: return id == "card" or id.begins_with("hero_morale:"))).override_failure_message(why) \
		.is_equal([] if stored else ["card"])
	assert_bool(charger.unit_properties.get("hero_tests_morale", true)).override_failure_message(why).is_false()
	assert_bool(why.contains("Captain lends its Quality")).override_failure_message(why).is_false()
	assert_bool(charger.is_shaken).override_failure_message(why).is_true()


## No Retreat after a lost melee: two different models stand, the owner names the one that falls. Without an answer the core keeps the
## one with the gear.
@warning_ignore("unused_parameter")
func test_the_owner_places_the_no_retreat_wound(sys: String, folder: String, answers: bool, test_parameters := [["gff", "robot_legions", true],
		["aofs", "vampiric_undead", true], ["gf", "robot_legions", true], ["gff", "robot_legions", false]]) -> void:
	await _boot("O")
	_places = answers
	var mates := _mates(sys, 3, 3, 12.0, 0.0, ["No Retreat"], folder)
	mates.models[0].properties["equipment"] = ["Musician"]
	var charger := _t.unit(sys, 1, "Charger", 1, 3, 10.7, 0.0, BLADE)
	charger.unit_properties["quality"] = 2
	_t.unit(sys, 1, "Other", 1, 3, 0.0, 12.0)
	assert_bool(await _t.start(charger)).is_true()
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 6, 1])).is_true()
	await _play(func() -> void: await _t.main._run_human_attack(charger, mates, true))
	var why := "%s\n%s" % [_asked, "\n".join(_t.lines)]
	assert_int(_asked.count("wound_alloc:morale:%s:0" % mates.unit_id)).override_failure_message(why).is_equal(1)
	assert_int(mates.get_alive_count()).override_failure_message("fixture: " + why).is_equal(1)
	assert_int(_to_place).override_failure_message(why).is_equal(1)
	assert_bool(mates.models[0].is_alive).override_failure_message("the named model falls:\n" + why).is_equal(not answers)


## The same after a burst: the owner's prompt names the one wound, so one click ends it.
func test_a_burst_names_the_no_retreat_wound() -> void:
	await _boot("O")
	var mates := _mates("gf", 4, 3, 4.0, 0.0, ["No Retreat"], "robot_legions")
	mates.models[0].properties["equipment"] = ["Musician"]
	var bearer := _t.unit("gf", 1, "Bearer", 1, 3, 0.0, 0.0, {}, ["Surprise Attack(1)"])
	bearer.unit_properties["faction_folder"] = "alien_hives"   # an army that fields the rule
	assert_bool(SkirmishTable.next_dice(_t.main, [6])).is_true()
	await _play(func() -> void: await CoreActivation.run_surprise(_t.main, bearer))
	var why := "%s\n%s" % [_asked, "\n".join(_t.lines)]
	assert_int(_asked.count("wound_alloc:morale:%s:0" % mates.unit_id)).override_failure_message(why).is_equal(1)
	assert_int(_to_place).override_failure_message(why).is_equal(1)
	assert_int(mates.get_alive_count()).override_failure_message(why).is_equal(1)
	assert_bool(mates.models[0].is_alive).override_failure_message("the named model falls:\n" + why).is_false()
