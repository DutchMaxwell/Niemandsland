extends GdUnitTestSuite
## GF / AoF Core Rules v3.6.1 p. 2, Hero: once the squad's models are gone the Hero is the unit. What the core asks and what a
## spell record says are then filed under the Hero, so the table must look there too: the hits he lashes back with, his
## once-per-game attack rule when he is charged, the move of a Mind Control spell, Indirect from a record on him and the
## Artillery line of his move.
## From rules version 199.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const HandWounds := preload("res://test/support/hand_wounds_facade.gd")
const GUN := {"name": "Carbine", "range_in": 24, "attacks": 1, "count": 1, "rules": []}   # no melee weapon: he does not strike
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 3, "count": 1, "rules": []}

var _t: SkirmishTable
var _squad: GameUnit
var _leader: GameUnit
var _foe: GameUnit
var _epoch0 := 0
var _asked: Array[String] = []   # the cards opened here, and the choice ids sent to the guest with the unit ids as names
var _answered: Array[int] = []


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	_asked.clear()
	_answered.clear()


func after_test() -> void:
	CoreActivation.skip_push_pick()
	if _t != null:
		_t.teardown()
	_t = null
	AiActRecorder.rules_epoch = _epoch0   # teardown skips it where the scene is already gone


## A squad of `player` with its Hero, the squad's only model taken off the table, and an enemy unit of three models.
func _table(seat: String, epoch: int, player: int, rules: Array, weapon: Dictionary, faction := "human_defense_force") -> void:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(epoch)
	if seat == "O":
		_t.seat_guest(30.0)
	_squad = _t.unit("gf", player, "Squad", 1, 1, 0.0, 0.0, {"name": "Stick", "range_in": 0, "attacks": 1, "count": 1, "rules": []})
	_leader = _t.unit("gf", player, "Leader", 1, 12, 0.0, 1.5, weapon, ["Hero"] + rules)
	for u: GameUnit in [_squad, _leader]:
		u.unit_properties["faction_folder"] = faction
	EquipmentDistributor.attach_hero_to_unit(_leader, _squad)
	_foe = _t.unit("gf", 3 - player, "Foe", 3, 12, 3.0, 0.0, {"name": "Claws", "range_in": 0, "attacks": 3, "count": 3, "rules": []})
	HandWounds.remove(_t.main, _squad.models[0])
	await _t.runner.simulate_frames(5)
	assert_int(_squad.get_alive_count()).is_equal(0)
	seed(7)
	_t.main.seed_tray_rng(3)


## `charger` charges `target`; every card is noted and closed (the strike back is taken, a once-per-game rule is kept).
func _charge(seat: String, charger: GameUnit, target: GameUnit) -> void:
	assert_bool(await _t.start(charger)).override_failure_message("\n".join(_t.lines)).is_true()
	SoloHarness.instant(_t.main, false)   # a wound card opens only off the batch table
	var done := [false]
	var go := func() -> void:
		await SoloHarness.human_charge(_t.main, charger, target, true)
		done[0] = true
	go.call()
	var until := Time.get_ticks_msec() + 60000
	while not done[0] and Time.get_ticks_msec() < until:
		for c: Node in _t.main.find_children("*", "PromptCard", false, false):
			var card := c as PromptCard
			if not card.is_queued_for_deletion():
				_asked.append("card:" + str(card.title))
				card.resolve(str(card.title) == "Strike back?")
		var whose: GameUnit = SoloHarness.wound_prompt_unit(_t.main)
		if whose != null:
			_asked.append("wounds:" + whose.get_name())
			SoloHarness.wound_pick(_t.main, whose, -1)
		if seat == "O":
			_guest()
		await get_tree().process_frame
	assert_bool(done[0]).override_failure_message("the charge waits: %s\n%s" % [_asked, "\n".join(_t.lines)]).is_true()


## The guest's side of the wire: its attack dice all hit, its saves all fail, its choices are noted and answered with the first option.
func _guest() -> void:
	for f in _t.net.wire:
		if str(f["t"]) != "request_roll" or _answered.has(int(f["p"]["req"])):
			continue
		_answered.append(int(f["p"]["req"]))
		if str(f["p"]["kind"]) == "choice":
			var c: Dictionary = f["p"]["ask"]["choice"]
			var id := str(c["id"])
			for u: GameUnit in [_squad, _leader, _foe]:
				id = id.replace(u.unit_id, u.get_name())
			_asked.append(id)
			_t.answer_owner(int(f["p"]["req"]), [str((c["options"] as Array)[0])])
		else:
			var faces: Array = []
			faces.resize(int(f["p"]["count"]))
			faces.fill(6 if str(f["p"]["kind"]) == "attack" else 1)
			_t.answer_owner(int(f["p"]["req"]), faces)


## The charging lone Hero lashes back: the player of the unit he wounds picks who takes it.
@warning_ignore("unused_parameter")
func test_the_struck_player_picks_for_a_lone_heros_retaliate(seat: String, asked: String,
		test_parameters := [["H", "wounds:Foe"], ["O", "wound_alloc:Leader:Foe:melee:retaliate"]]) -> void:
	await _table(seat, 199, 1, ["Retaliate(2)"], GUN, "alien_hives")
	# Seat H throws real dice: with these scores no wound at all reaches the Foe about once in 25 000 runs.
	_foe.unit_properties["quality"] = 2
	_foe.unit_properties["defense"] = 6
	_leader.unit_properties["defense"] = 6
	await _charge(seat, _squad, _foe)
	assert_array(_asked).override_failure_message("asked %s\n%s" % [_asked, "\n".join(_t.lines)]).contains([asked])


## A charged lone Hero's once-per-game attack rule is asked of his player. Below 199 nothing is asked under his name.
@warning_ignore("unused_parameter")
func test_a_charged_lone_hero_is_asked_for_his_takedown_strike(seat: String, epoch: int, asked: String, is_asked: bool,
		test_parameters := [["H", 199, "card:Leader — Takedown Strike", true],
		["O", 199, "feat:takedown_strike:melee:Leader", true], ["O", 198, "feat:takedown_strike:melee:Leader", false]]) -> void:
	await _table(seat, epoch, 2, ["Takedown Strike"], BLADE, "alien_hives")
	await _charge(seat, _foe, _squad)
	assert_bool(_asked.has(asked)).override_failure_message("asked %s\n%s" % [_asked, "\n".join(_t.lines)]).is_equal(is_asked)


## A Mind Control spell at the lone Hero: the caster's player drags him, the cast names the squad.
func test_the_caster_moves_a_lone_hero_with_a_mind_control_spell() -> void:
	await _table("H", 199, 2, [], BLADE)
	_leader.unit_properties["quality"] = 6   # his Morale test fails on 1-5
	var caster := _t.unit("gf", 1, "Seer", 1, 3, 10.0, 6.0, GUN, ["Caster(3)"])
	caster.unit_properties["faction_folder"] = "soul_snatcher_cults"
	var spells: Array = SpellsRegistry.spells_for_unit(caster).filter(func(s: Dictionary) -> bool: return s["name"] == "Deep Hypnosis")
	caster.casts_current = int(spells[0]["threshold"])
	_t.main.seed_tray_rng(1)
	assert_bool(await _t.start(caster)).override_failure_message("\n".join(_t.lines)).is_true()
	var off_batch := func(e: Dictionary) -> void:   # a move is offered only off the batch table; thrown dice ignore the seed
		if str(e["text"]).contains("forces a morale test"):
			SoloHarness.instant(_t.main, false)
	_t.main.battle_log.entry_added.connect(off_batch)
	var done := [false]
	var go := func() -> void:
		await SoloHarness.cast(_t.main, caster, spells[0], [_squad])
		done[0] = true
	go.call()
	var offered := false
	var until := Time.get_ticks_msec() + 30000
	while not done[0] and Time.get_ticks_msec() < until:
		if not CoreActivation.push_pick.is_empty():
			offered = true
			CoreActivation.skip_push_pick()
		await get_tree().process_frame
	_t.main.battle_log.entry_added.disconnect(off_batch)
	assert_bool(done[0]).override_failure_message("\n".join(_t.lines)).is_true()
	assert_bool(offered).override_failure_message("no move offered:\n" + "\n".join(_t.lines)).is_true()


## Indirect from a record on the lone Hero, on the drag lines' and hover count's waiver: his own grant, and a Mark on him.
@warning_ignore("unused_parameter")
func test_indirect_reads_the_record_on_a_lone_hero(side: String, epoch: int, waived: bool,
		test_parameters := [["own", 199, true], ["mark", 199, true], ["own", 198, false], ["mark", 198, false]]) -> void:
	await _table("H", epoch, 1, [], GUN)
	var shooter := _squad if side == "own" else _foe
	var target := _foe if side == "own" else _squad
	assert_bool(SoloHarness.volley_indirect(_t.main, shooter, target)).is_false()
	SoloHarness.record_spell_mod(_t.main, _leader, "Test", {"grants_rule": "Indirect", "duration": "once", "scope": "shooting",
		"beneficiary": "" if side == "own" else "attackers", "no_live_grant": true})
	assert_bool(SoloHarness.volley_indirect(_t.main, shooter, target)).override_failure_message("%s %d" % [side, epoch]).is_equal(waived)


## The line of the lone Hero's own move names his Artillery. Below 199 the table reads the squad's rules, as before.
@warning_ignore("unused_parameter")
func test_the_move_line_names_a_lone_heros_artillery(epoch: int, named: bool, test_parameters := [[199, true], [198, false]]) -> void:
	await _table("S", epoch, 1, ["Artillery"], BLADE)
	assert_bool(await _t.start(_squad)).override_failure_message("\n".join(_t.lines)).is_true()
	await _t.main.solo_begin_auto(_squad, AiDecision.Action.CHARGE)   # the card's Auto charge: a preview click, then the go
	await _t.prepare_pick(_foe)
	for click in 2:
		assert_bool(await SoloHarness.click_target(_t.main, _foe)).is_true()
		await _t.runner.simulate_frames(10)
	await E2EBoot.settle(get_tree())
	assert_bool(_t.lines.any(func(l: String) -> bool: return l.begins_with("Artillery: moves like any unit"))) \
		.override_failure_message("\n".join(_t.lines)).is_equal(named)
