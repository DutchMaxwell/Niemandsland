extends GdUnitTestSuite
## The odd hits of a Blast in Firefight and Skirmish (GF / AoF 3.6.1, Blast): the owner of the unit that was hit says which of
## its units take them, also for a spell, a charge and a strike back, and for the second Blast weapon of a shot. The question
## comes to the owner's own table; without an answer the core's split stands (the target first). A computer's unit is not asked.
## Real: the main scene, the card's Activate, the table's cast, drag and attack doors, the owner's card or the request to the guest.

const INCH := 0.0254
const BASE_IN := 32.0 / 25.4
const HAMMER := {"name": "Hammer", "range_in": 0, "attacks": 1, "count": 1, "rules": ["Blast(3)"]}
const CLUB := {"name": "Club", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const MORTAR := {"name": "Mortar", "range_in": 24, "attacks": 1, "count": 1, "rules": ["Blast(3)"]}
const ON_MATES := "Blast(3): 1 hit -> 1 on Squad, 2 on units within reach, 0 lost"
const ON_SQUAD := "Blast(3): 1 hit -> 2 on Squad, 1 on units within reach, 0 lost"

var _t: SkirmishTable
var _asked: Array = []   # the Blast questions: "local:<title>" or the id the guest was sent


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	_asked = []


## Thrown dice ignore the seed and an instant table asks nobody. Let the seeded hit open the table
## for the question. A guest's attack comes back over the wire without a local die line.
func _boot(seat: String) -> void:
	_t = await SkirmishTable.boot(self, seat)
	SoloHarness.instant(_t.main)
	_t.main.battle_log.entry_added.connect(func(e: Dictionary) -> void:
		if str(e["text"]).contains(": 6 →"):
			SoloHarness.instant(_t.main, false))


## Two models at `x_in`, 1.5" apart from `z_in` on.
func _pair(sys: String, player: int, unit_name: String, x_in: float, z_in: float, weapon: Dictionary, rules: Array = []) -> GameUnit:
	var u := _t.unit(sys, player, unit_name, 2, 3, 0.0, 0.0, weapon, rules)
	for k in u.models.size():
		(u.models[k] as ModelInstance).node.global_position = Vector3(x_in * INCH, 0, (z_in + k * 1.5) * INCH)
	return u


## Online the click can return while the guest is still deciding. A cast (null actor) awaits its own outcome.
func _play(attack: Callable, actor: GameUnit, mates: GameUnit, pick: String) -> void:
	var done := [false]
	(func() -> void:
		await attack.call()
		done[0] = true).call()
	var seen: Array = []
	var until := Time.get_ticks_msec() + 25000
	var finished := func() -> bool:
		return done[0] and (actor == null or CoreActivation.resolved_by_core(_t.main, actor))
	while not finished.call() and Time.get_ticks_msec() < until:
		var wounded := SoloHarness.wound_prompt_unit(_t.main)
		if wounded != null:
			SoloHarness.wound_pick(_t.main, wounded, -1)   # Auto-allocate any unsaved wounds.
		if CoreActivation.replace_pick.has("band"):
			CoreActivation.finish_replace_pick(false)   # Esc takes the automatic Consolidation move.
		CoreActivation.skip_push_pick()
		for f in _t.net.wire if _t.net != null else []:
			if str(f["t"]) != "request_roll" or seen.has(int(f["p"]["req"])):
				continue
			seen.append(int(f["p"]["req"]))
			if str(f["p"]["kind"]) != "choice":
				if f["p"]["kind"] == "attack":
					SoloHarness.instant(_t.main, false)
				_t.answer_owner(int(f["p"]["req"]), range(int(f["p"]["count"])).map(func(_i: int) -> int: return 6))
				continue
			var id := str(f["p"]["ask"]["choice"]["id"])
			if id.begins_with("blast_split:"):
				_asked.append(id)
			_t.answer_owner(int(f["p"]["req"]), [mates.unit_id if id.begins_with("blast_split:") and pick == "mates" else "strike" if id.begins_with("strike_back:") else ""])
		for card: PromptCard in _t.main.find_children("*", "PromptCard", false, false):
			if card.is_queued_for_deletion() or not card._outcome.is_empty():
				continue
			if card.title == "Blast split":
				_asked.append("local")
				card.resolve(mates.unit_id if pick == "mates" else "")
				SoloHarness.instant(_t.main)
			else:
				card.resolve(true)
		await get_tree().process_frame
	assert_bool(finished.call()).override_failure_message("the attack did not end: %s" % [_t.lines]).is_true()
	if _t.net != null:
		assert_bool(_t.main._owner_requests_instance().waiters.is_empty()).is_true()


func _said() -> String:
	return "asked %s\n%s" % [_asked, "\n".join(_t.lines)]


## `kind` "cast": player 1 casts `spell` at Squad. "charge": player 1's Raider hits Squad with a Blast weapon. "back": Squad is
## player 1's and charges, the Raider strikes back with it.
func _attack(seat: String, sys: String, kind: String, book: String, spell: String, pick: String) -> void:
	await _boot(seat)
	if seat == "O":
		_t.seat_guest(10.0)
	var mine := 1 if kind == "back" else 2
	var x := -BASE_IN if kind == "back" else 0.0
	var squad := _pair(sys, mine, "Squad", x - 8.0 if kind == "back" else x, 0.0, CLUB)
	var mates := _pair(sys, mine, "Mates", x, 4.0, {})
	var raider := _t.unit(sys, 3 - mine, "Raider", 1, 9, 0.0 if kind == "back" else -8.0 - BASE_IN, 0.0, HAMMER, ["Caster(3)"] if kind == "cast" else [])
	raider.unit_properties["quality"] = 2
	if kind == "cast":
		raider.unit_properties["faction_folder"] = book
		var entry := SpellsRegistry.entry_for(sys, book, spell)
		raider.casts_current = int(entry["threshold"])   # none left to boost with
		assert_bool(await _t.start(raider)).override_failure_message(_said()).is_true()
		assert_bool(SkirmishTable.next_dice(_t.main, [6])).is_true()
		await _play(func() -> void: await SoloHarness.cast(_t.main, raider, entry, [squad]), null, mates, pick)
		return
	var charger := squad if kind == "back" else raider
	assert_bool(await _t.start(charger)).override_failure_message(_said()).is_true()
	await _t.walk(charger, 8.0, 0.0, CoreActivation.CAP_CHARGE)
	if seat == "S":
		RoundHarness.hold_ai_reply_from(_t.main, _t.main.radial_menu_controller.activation_committed)   # The next activation can end the round and clear the resolution.
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 6] if kind == "back" else [6])).is_true()
	await _play(func() -> void: await _t.aim(charger, raider if kind == "back" else squad, true), charger, mates, pick)


@warning_ignore("unused_parameter")
func test_the_owner_places_the_odd_hit(seat: String, sys: String, kind: String, book: String, spell: String, pick: String, asked: String,
		test_parameters := [
		["H", "gff", "cast", "goblin_reclaimers", "Boom!", "mates", "local"], ["H", "aofs", "cast", "furious_tribes", "Tear!", "auto", "local"],
		["O", "gff", "cast", "goblin_reclaimers", "Boom!", "mates", "guest"], ["S", "gff", "cast", "goblin_reclaimers", "Boom!", "auto", ""],
		["H", "gff", "back", "", "", "mates", "local"], ["S", "aofs", "back", "", "", "mates", "local"], ["O", "gff", "back", "", "", "auto", "local"],
		["H", "aofs", "charge", "", "", "mates", "local"], ["O", "gff", "charge", "", "", "mates", "guest"], ["S", "gff", "charge", "", "", "auto", ""]]) -> void:
	await _attack(seat, sys, kind, book, spell, pick)
	assert_int(_asked.size()).override_failure_message(_said()).is_equal(0 if asked.is_empty() else 1)
	if asked == "local":
		assert_array(_asked).is_equal(["local"])
	elif asked == "guest":
		assert_str("".join(_asked)).override_failure_message(_said()).starts_with("blast_split:")
	assert_int(_t.count(ON_MATES if pick == "mates" else ON_SQUAD)).override_failure_message(_said()).is_equal(1)


## Two Blast weapons in one shot are two questions; "Automatic" for the first one does not take the second one away.
@warning_ignore("unused_parameter")
func test_the_second_blast_weapon_asks_too(pick: String, test_parameters := [["mates"], ["auto"]]) -> void:
	await _boot("H")
	var gun := _t.unit("gff", 1, "Gunner", 1, 9, -12.0, 0.0, MORTAR)
	gun.unit_properties["quality"] = 2
	var second := OPRApiClient.OPRWeapon.new()
	second.name = "Howitzer"
	second.range_value = 24
	second.attacks = 1
	second.count = 1
	second.special_rules.assign(["Blast(3)"])
	(gun.source_data as OPRApiClient.OPRUnit).weapons.append(second)
	var squad := _pair("gff", 2, "Squad", 0.0, 0.0, CLUB)
	var mates := _pair("gff", 2, "Mates", 0.0, 4.0, {})
	assert_bool(await _t.start(gun)).override_failure_message(_said()).is_true()
	# The hit, the Squad's one or two saves, the other weapon's hit.
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 5, 6] if pick == "mates" else [6, 5, 5, 6])).is_true()
	await _play(func() -> void: await _t.aim(gun, squad), gun, mates, pick)
	assert_array(_asked).override_failure_message(_said()).is_equal(["local", "local"])
	assert_int(_t.count(ON_MATES if pick == "mates" else ON_SQUAD)).override_failure_message(_said()).is_equal(2)
