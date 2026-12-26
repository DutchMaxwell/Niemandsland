extends GdUnitTestSuite
## GF / AoF Core Rules v3.6.1 p. 2, Hero: once the squad's models are gone the Hero is the unit. The core asks its questions of an
## attacked unit under the Hero's id then, and the table must have offered that id, or the core takes its default and the Hero's
## player is never asked: "Return Strikes" (may), Versatile Defense, Takedown, the move after a melee and the Hit & Run step.
## From rules version 199.

const HandWounds := preload("res://test/support/hand_wounds_facade.gd")

var _t: SkirmishTable
var _squad: GameUnit
var _leader: GameUnit
var _foe: GameUnit
var _epoch0 := 0
var _asked: Array[String] = []   # the choice ids sent to the guest, the unit ids as names
var _answered: Array[int] = []
var _wounds_asked: Array[String] = []   # whose wound prompts opened on this table


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	_asked.clear()
	_answered.clear()
	_wounds_asked.clear()


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	AiActRecorder.rules_epoch = _epoch0   # teardown skips it where the scene is already gone


## This table hosts and attacks with the Foe (player 1); the guest's unit is a squad with its Hero, or the Hero alone once
## `fallen` took the squad's only model off the table.
func _table(seat: String, epoch: int, fallen: bool, spec: Dictionary) -> void:
	_t = await SkirmishTable.boot(self, seat)
	_t.need_epoch(epoch)
	if seat == "O":
		_t.seat_guest(30.0)
	var owner := 1 if seat == "S" else 2
	var by := 3 - owner
	var sys: String = spec.get("system", "gf")
	var shot := bool(spec.get("shot", false))
	_squad = _t.unit(sys, owner, "Squad", 1, 1, 0.0, 0.0, {"name": "Stick", "range_in": 0, "attacks": 1, "count": 1, "rules": []})
	var blade: Dictionary = spec.get("blade", {"name": "Blade", "range_in": 0, "attacks": 3, "count": 1, "rules": []})
	_leader = _t.unit(sys, owner, "Leader", 1, 6, 0.0, 1.5, blade, ["Hero"] + spec.get("rules", []))
	for u: GameUnit in [_squad, _leader]:
		u.unit_properties["faction_folder"] = spec.get("faction", "human_defense_force")
	EquipmentDistributor.attach_hero_to_unit(_leader, _squad)
	_foe = _t.unit(sys, by, "Foe", int(spec.get("foes", 3)), int(spec.get("tough", 3)), 10.0 if shot else 3.0, 0.0,
		{"name": "Gun" if shot else "Claws", "range_in": 24 if shot else 0, "attacks": 3, "count": 3, "rules": []})
	if fallen:
		HandWounds.remove(_t.main, _squad.models[0])
		await _t.runner.simulate_frames(5)
		assert_int(_squad.get_alive_count()).is_equal(0)
	seed(7)
	_t.main.seed_tray_rng(3)


## The attack, the table's own cards and the guest's answers. `back`: what a "Strike back?" question is answered with.
func _attack(seat: String, shot: bool, back := true) -> void:
	if seat != "S":
		assert_bool(await _t.start(_foe)).override_failure_message("\n".join(_t.lines)).is_true()
	var done := [false]
	var go := func() -> void:
		if seat == "S" and shot:
			await SoloHarness.ai_shoot_through_core(_t.main, {"unit": _foe, "target": _squad, "moved": false, "action": AiDecision.Action.HOLD})
		elif seat == "S":
			await SoloHarness.ai_charge(_t.main, _foe, {"target": _squad})
		elif shot:
			await SoloHarness.fire(_t.main, _foe, _squad)
		else:
			await SoloHarness.human_charge(_t.main, _foe, _squad, true)
		done[0] = true
	go.call()
	var until := Time.get_ticks_msec() + 40000
	while not done[0] and Time.get_ticks_msec() < until:
		for c: Node in _t.main.find_children("*", "PromptCard", false, false):
			if str((c as PromptCard).title) == "Strike back?" and not c.is_queued_for_deletion():
				_asked.append("card:Strike back?")
				(c as PromptCard).resolve(back)
		var whose: GameUnit = SoloHarness.wound_prompt_unit(_t.main)
		if whose != null:
			if not _wounds_asked.has(whose.get_name()):
				_wounds_asked.append(whose.get_name())
			SoloHarness.wound_pick(_t.main, whose, -1)
		if seat == "O":
			_guest(back)
		await get_tree().process_frame
	assert_bool(done[0]).override_failure_message("the attack waits for an answer:\n" + "\n".join(_t.lines)).is_true()


## The guest's side of the wire: its attack dice all hit, its saves all fail, its choices are noted and answered with the first
## option (`back` false: the strike back with its last one, "hold"), a move after the melee with none.
func _guest(back: bool) -> void:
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
			var options: Array = c["options"]
			var answer: Array = [str(options[-1] if id.begins_with("strike_back:") and not back else options[0])]
			_t.answer_owner(int(f["p"]["req"]), [] if id.begins_with("post_melee:") else answer)   # no spot: the core moves
		else:
			var faces: Array = []
			faces.resize(int(f["p"]["count"]))
			faces.fill(6 if str(f["p"]["kind"]) == "attack" else 1)
			_t.answer_owner(int(f["p"]["req"]), faces)


const SWORD := {"name": "Blade", "range_in": 0, "attacks": 30, "count": 1, "rules": []}
const CASES := {
	"versatile defense": {"rules": ["Versatile Defense"], "faction": "change_disciples"},
	"takedown": {"blade": {"name": "Blade", "range_in": 0, "attacks": 3, "count": 1, "rules": ["Takedown"]}},
	"the win": {"blade": SWORD, "foes": 1, "tough": 1},
	"hit and run": {"rules": ["Hit & Run Fighter"], "faction": "orc_marauders", "blade": SWORD, "foes": 1, "tough": 1},
	"shot at": {"rules": ["Versatile Defense"], "faction": "change_disciples", "shot": true},
}


@warning_ignore("unused_parameter")
func test_the_lone_heros_player_is_asked(how: String, epoch: int, asked: Array, test_parameters := [
		["versatile defense", 199, ["versatile_defense:Leader", "strike_back:Foe:Leader"]],
		["takedown", 199, ["strike_back:Foe:Leader", "takedown_model:Leader:Foe:melee"]],
		["the win", 199, ["strike_back:Foe:Leader", "post_melee:Leader"]],
		["hit and run", 199, ["strike_back:Foe:Leader", "post_melee:Leader", "post_melee:Leader:step"]],
		["shot at", 199, ["versatile_defense:Leader"]],
		["the win", 198, []], ["shot at", 198, []]]) -> void:
	await _table("O", epoch, true, CASES[how])
	await _attack("O", bool(CASES[how].get("shot", false)))
	assert_array(_asked).override_failure_message("%s %d: asked %s\n%s" % [how, epoch, _asked, "\n".join(_t.lines)]).is_equal(asked)


## With the squad still standing nothing changes: the questions go under the unit's own id.
func test_a_standing_squad_is_asked_as_before() -> void:
	await _table("O", 199, false, CASES["takedown"])
	await _attack("O", false)
	assert_array(_asked).override_failure_message("asked %s\n%s" % [_asked, "\n".join(_t.lines)]).contains(["strike_back:Foe:Squad"])


## "Return Strikes": the lone Hero's player may hold, and then he does not strike. At one table and against the computer.
@warning_ignore("unused_parameter")
func test_a_lone_hero_may_hold_his_strike_back(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	await _table(seat, 199, true, {})
	await _attack(seat, false, false)
	var said := "\n".join(_t.lines)
	assert_bool(_asked.has("strike_back:Foe:Leader") if seat == "O" else _asked.has("card:Strike back?")) \
		.override_failure_message("asked %s\n%s" % [_asked, said]).is_true()
	assert_str(said).not_contains("Leader strikes with")


## The wounds of the Hero's strike back are the attacker's to allocate, as they are against a Hero of his own.
func test_the_attacker_allocates_the_lone_heros_strike_back() -> void:
	# 40 thrown attacks leave the wound card out about once in 100 000 runs; three Tough(14) models outlast 40 wounds.
	await _table("H", 199, true, {"blade": {"name": "Blade", "range_in": 0, "attacks": 40, "count": 1, "rules": []}, "tough": 14})
	var off_batch := func(e: Dictionary) -> void:   # a wound card opens only off the batch table; thrown dice ignore the seed
		if str(e["text"]).begins_with("Leader strikes back"):
			SoloHarness.instant(_t.main, false)
	_t.main.battle_log.entry_added.connect(off_batch)
	await _attack("H", false)
	_t.main.battle_log.entry_added.disconnect(off_batch)
	assert_array(_wounds_asked).override_failure_message("\n".join(_t.lines)).contains(["Foe"])
