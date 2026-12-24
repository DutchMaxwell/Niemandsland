extends GdUnitTestSuite
## Split fire: every question a shot at one target asks is asked for BOTH targets. The attacker's (marker tokens) come before the
## first die, because each weapon group's target is declared before rolling (GFF v3.6.1 p. 8, Multiple Weapon Types); the defender's (casualties, the odd Blast
## hit, the Hero's morale) after the dice of their own target, as for one target.
## Real: the main scene, the split's Fire! button, NmlCore, the marker window, the owner's request online. Constructed: the units.

const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 2, "rules": []}
const POOLS := {"spot_markers": "", "piercing_spot_markers": ":ap", "tag_markers": ":tag", "piercing_tag_markers": ":tag:ap"}

var _t: SkirmishTable
var _att: GameUnit
var _near: GameUnit
var _far: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## `side`'s Gunners fire the Rifle at Near and the `launcher` at Far, both of the other side, 12" away. Quality 2, no die shows a 1.
## `seat`: "H" one table, "S" solo, "O" online as the host, "G" as the guest.
func _ready_shot(sys: String, seat: String, launcher := {}, far_models := 5, far_tough := 1, side := 1, rules := []) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "G":
		_t.net.is_host = false
	_att = _t.unit(sys, side, "Gunners", 2, 1, 0.0, 0.0, RIFLE, rules)
	_att.unit_properties["quality"] = 2
	var gun := OPRApiClient.OPRWeapon.new()
	gun.name = "Launcher"
	gun.range_value = 24
	gun.attacks = int(launcher.get("attacks", 1))
	gun.count = 1
	gun.special_rules.assign(launcher.get("rules", []))
	(_att.source_data as OPRApiClient.OPRUnit).weapons.append(gun)
	_near = _t.unit(sys, 3 - side, "Near", 5, 1, 12.0, -8.0)
	_far = _t.unit(sys, 3 - side, "Far", far_models, far_tough, 12.0, 4.0)
	assert_bool(SkirmishTable.next_dice(_t.main, [0, 0, 0, 0])).is_true()


func _log() -> String:
	return "\n".join(_t.lines)


func _any_shot_fired() -> bool:
	return _t.lines.any(func(l: String) -> bool: return " fires Rifle at " in l or " fires Launcher at " in l)


## The declared shot; each marker window is answered with `take[target name]`. Returns [target name, a weapon had fired before] each,
## and "mode" for the Versatile choice (answered as recommended).
## `swapped`: Far is the target clicked first and Near the second one.
func _fire(take: Dictionary, split := true, swapped := false) -> Array:
	SoloHarness.instant(_t.main, false)   # the headless batch asks nothing
	assert_bool(await _t.start(_att)).is_true()
	var seen := {}
	var done := [false]
	var go := func() -> void:
		if split:
			await SoloHarness.split_fire(_t.main, _att, _far if swapped else _near, _near if swapped else _far, ["Rifle"] if swapped else ["Launcher"])
		else:
			await _t.shoot(_att, _far)
		done[0] = true
	go.call()
	var until := Time.get_ticks_msec() + 60000
	while not done[0] and Time.get_ticks_msec() < until:
		for card in _t.main.find_children("*", "PromptCard", true, false):
			if (card as PromptCard).title == "Versatile Attack" and not seen.has(card.get_instance_id()):
				seen[card.get_instance_id()] = ["mode", _any_shot_fired()]
				(card as PromptCard).resolve(true)
			if (card as PromptCard).title != "Spotted target!" or seen.has(card.get_instance_id()):
				continue
			var said := " ".join(card.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text))
			var who := "Far" if "attacks Far." in said or "attacks Far Hero." in said else "Near" if "attacks Near." in said else "nobody"
			seen[card.get_instance_id()] = [who, _any_shot_fired()]
			(card as PromptCard).resolve(int(take.get(who, 0)))
		await get_tree().process_frame
	assert_bool(done[0]).override_failure_message(_log()).is_true()
	return seen.values()


@warning_ignore("unused_parameter")
func test_markers_on_the_second_target_only_are_asked_before_any_die(pool: String, sys: String, seat: String, test_parameters := [
		["spot_markers", "gf", "H"], ["piercing_spot_markers", "gf", "S"], ["tag_markers", "aof", "H"],
		["piercing_tag_markers", "gff", "O"], ["spot_markers", "aofs", "G"]]) -> void:
	await _ready_shot(sys, seat)
	_far.unit_properties[pool] = 2
	assert_array(await _fire({"Far": 0})).override_failure_message(_log()).is_equal([["Far", false]])
	assert_int(int(_far.unit_properties.get(pool, 0))).override_failure_message(_log()).is_equal(2)


@warning_ignore("unused_parameter")
func test_both_targets_get_their_own_answer(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	await _ready_shot("gf", seat)
	_near.unit_properties["spot_markers"] = 2
	_far.unit_properties["spot_markers"] = 2
	assert_array(await _fire({"Near": 0, "Far": 1})).override_failure_message(_log()).is_equal([["Near", false], ["Far", false]])
	assert_int(int(_near.unit_properties.get("spot_markers", 0))).override_failure_message(_log()).is_equal(2)
	assert_int(int(_far.unit_properties.get("spot_markers", 0))).override_failure_message(_log()).is_equal(1)


## Of the second target only its joined Hero is left: one question before any die, for the tokens on the unit and on the Hero.
@warning_ignore("unused_parameter")
func test_a_hero_left_alone_is_asked_for_with_its_units_tokens(sys: String, seat: String, test_parameters := [["gf", "H"], ["aof", "S"], ["gf", "O"], ["aof", "G"]]) -> void:
	await _ready_shot(sys, seat)
	var hero := _t.unit(sys, 2, "Far Hero", 1, 3, 12.0, 4.0, {}, ["Hero"])
	EquipmentDistributor.attach_hero_to_unit(hero, _far)
	for model: ModelInstance in _far.models:
		model.is_alive = false
	_far.unit_properties["spot_markers"] = 2
	hero.unit_properties["spot_markers"] = 1
	assert_array(await _fire({"Far": 2})).override_failure_message(_log()).is_equal([["Far", false]])
	assert_array([_far, hero].map(func(u: GameUnit) -> int: return int(u.unit_properties.get("spot_markers", 0)))).override_failure_message(_log()).is_equal([0, 1])


## The same shot with the two targets swapped: the same two answers, whichever target is named first.
@warning_ignore("unused_parameter")
func test_swapped_targets_keep_their_own_answers(seat: String, test_parameters := [["H"], ["O"]]) -> void:
	await _ready_shot("gf", seat)
	_near.unit_properties["spot_markers"] = 2
	_far.unit_properties["spot_markers"] = 2
	var asked := await _fire({"Near": 0, "Far": 1}, true, true)
	asked.sort()
	assert_array(asked).override_failure_message(_log()).is_equal([["Far", false], ["Near", false]])
	assert_int(int(_near.unit_properties.get("spot_markers", 0))).override_failure_message(_log()).is_equal(2)
	assert_int(int(_far.unit_properties.get("spot_markers", 0))).override_failure_message(_log()).is_equal(1)


## Army books 3.6.1: Versatile Warrior pays against the closest enemy only. Far, the second target, is the closest one, so the choice
## is asked before the dice at Near. With a third enemy closer than both (`closer`) there is nothing to choose.
@warning_ignore("unused_parameter")
func test_a_mode_against_the_closest_enemy_is_asked_before_any_die(sys: String, seat: String, closer: bool, test_parameters := [
		["gf", "H", false], ["aof", "S", false], ["gff", "O", false], ["gf", "H", true]]) -> void:
	await _ready_shot(sys, seat, {}, 5, 1, 1, ["Versatile Warrior"])
	for model: ModelInstance in _near.models:   # well behind Far: within half an inch both would count as the closest
		model.node.global_position.x += 4.0 * 0.0254
	if closer:
		_t.unit(sys, 2, "Closer", 1, 1, 6.0, 0.0)
	assert_array(await _fire({})).override_failure_message(_log()).is_equal([] if closer else [["mode", false]])


## Guard: one target asks once, as before.
func test_one_target_asks_once() -> void:
	await _ready_shot("gf", "H")
	_far.unit_properties["spot_markers"] = 2
	assert_array(await _fire({"Far": 1}, false)).override_failure_message(_log()).is_equal([["Far", false]])
	assert_int(int(_far.unit_properties.get("spot_markers", 0))).is_equal(1)


## Online the second target's owner (the guest) is asked, once, after the dice of its own target. `answer` maps a kind of question
## to the option; saves at Far fail, saves at Near hold. Returns the ids asked, in order.
## With `picks` (unit -> model) the shooter's owner clicks that model in each Takedown pick ("pick <unit> <a weapon had fired before>")
## and every save fails.
func _fire_online(answer: Dictionary, swapped := false, picks := {}) -> Array:
	_t.seat_guest(20.0)
	if not picks.is_empty():
		SoloHarness.instant(_t.main, false)   # a batch picks by itself; it is on again after the last click
	assert_bool(await _t.start(_att)).is_true()
	var done := [false]
	var go := func() -> void:
		await SoloHarness.split_fire(_t.main, _att, _far if swapped else _near, _near if swapped else _far, ["Rifle"] if swapped else ["Launcher"])
		done[0] = true
	go.call()
	var seen := {}
	var asked: Array = []
	var until := Time.get_ticks_msec() + 60000
	while not done[0] and Time.get_ticks_msec() < until:
		var open: GameUnit = _t.main._solo_model_pick.get("unit") if SoloHarness.model_pick_open(_t.main) else null
		if picks.has(open) and not seen.has(open) and SoloHarness.click_model_pick(_t.main, open, picks[open]):
			seen[open] = true
			asked.append("pick %s %s" % [open.get_name(), _any_shot_fired()])
			SoloHarness.instant(_t.main, picks.keys().all(func(u: GameUnit) -> bool: return seen.has(u)))
		for f in _t.net.wire:
			if str(f["t"]) != "request_roll" or seen.has(int(f["p"]["req"])):
				continue
			seen[int(f["p"]["req"])] = true
			var faces: Array = []
			if str(f["p"]["kind"]) == "choice":
				var id := str(f["p"]["ask"]["choice"]["id"])
				asked.append(id)
				if answer.has(id.get_slice(":", 0)):
					faces = [answer[id.get_slice(":", 0)]]
			else:
				faces.resize(int(f["p"]["count"]))
				faces.fill(1 if str(f["p"]["kind"]) == "defense" and (str(f["p"]["unit"]) == _far.unit_id or not picks.is_empty()) else 6)
			_t.answer_owner(int(f["p"]["req"]), faces)
		await get_tree().process_frame
	assert_bool(done[0]).override_failure_message(_log()).is_true()
	return asked


## Takedown on both weapons: one pick at each target, both before the first die, and each wound lands on the model clicked there.
@warning_ignore("unused_parameter")
func test_each_target_gets_its_own_takedown_pick(swapped: bool, order: Array, test_parameters := [[false, ["Near", "Far"]], [true, ["Far", "Near"]]]) -> void:
	await _ready_shot("gf", "O", {"rules": ["Takedown"]}, 3, 3)
	(_att.source_data as OPRApiClient.OPRUnit).weapons[0].special_rules.assign(["Takedown"])
	var asked := await _fire_online({}, swapped, {_near: 3, _far: 1})
	assert_array(asked).override_failure_message("%s\n%s" % [asked, _log()]).is_equal(order.map(func(who: String) -> String: return "pick %s false" % who))
	var left := func(u: GameUnit) -> Array: return u.models.map(func(m: ModelInstance) -> int: return m.wounds_current)
	assert_array(left.call(_near)).override_failure_message(_log()).is_equal([1, 1, 1, 0, 1])
	assert_array(left.call(_far)).override_failure_message(_log()).is_equal([3, 2, 3])


## `group`: Far's number in the core, 1 as the second target and 0 with the targets swapped.
@warning_ignore("unused_parameter")
func test_the_second_targets_owner_places_its_casualties(swapped: bool, group: int, test_parameters := [[false, 1], [true, 0]]) -> void:
	await _ready_shot("gf", "O", {}, 3, 3)
	assert_array(await _fire_online({"wound_alloc": "slot:2"}, swapped)).override_failure_message(_log()) \
		.is_equal(["wound_alloc:%s:%s:%d" % [_att.unit_id, _far.unit_id, group]])
	assert_array(_far.models.map(func(m: ModelInstance) -> int: return m.wounds_current)).override_failure_message(_log()).is_equal([3, 3, 2])


func test_the_second_targets_owner_places_the_odd_blast_hit() -> void:
	await _ready_shot("gff", "O", {"rules": ["Blast(3)"]}, 2)
	var mates := _t.unit("gff", 2, "Mates", 2, 1, 12.0, 8.0)
	assert_array(await _fire_online({"blast_split": mates.unit_id})).override_failure_message(_log()) \
		.is_equal(["blast_split:%s:%s" % [_att.unit_id, _far.unit_id]])
	assert_int(_t.count("Blast(3): 1 hit -> 1 on Far, 2 on units within reach, 0 lost")).override_failure_message(_log()).is_equal(1)


func test_the_second_targets_owner_decides_who_tests_morale() -> void:
	await _ready_shot("gf", "O", {"attacks": 2}, 3)
	var captain := _t.unit("gf", 2, "Captain", 1, 1, 13.5, 4.0, {}, ["Hero"])
	EquipmentDistributor.attach_hero_to_unit(captain, _far)
	var asked := await _fire_online({"hero_morale": "unit"})
	assert_int(asked.count("hero_morale:%s" % _far.unit_id)).override_failure_message("%s\n%s" % [asked, _log()]).is_equal(1)
	assert_bool(bool(_far.unit_properties.get("hero_tests_morale", true))).override_failure_message(_log()).is_false()


## Solo: the computer splits its fire, the player owns both targets and places the odd Blast hit on the second one.
func test_the_player_answers_for_the_second_target_of_a_computer_unit() -> void:
	await _ready_shot("gff", "S", {"rules": ["Blast(3)"]}, 2, 1, 2)
	var mates := _t.unit("gff", 1, "Mates", 2, 1, 12.0, 8.0)
	# Two shots hit Near, two saves, and the launcher hits. The dice roll at once and seeded; after the launcher's line the table
	# leaves the headless batch, which asks nobody.
	assert_bool(SkirmishTable.next_dice(_t.main, [0, 0, 0, 0, 0])).is_true()
	var off_batch := func(_entry: Dictionary) -> void:
		if _t.count("AI (Gunners): ") == 2:
			SoloHarness.instant(_t.main, false)
	_t.main.battle_log.entry_added.connect(off_batch)
	var aim := [{"member": _att.get_name(), "weapon": "Rifle", "target": _near.unit_id},
		{"member": _att.get_name(), "weapon": "Launcher", "target": _far.unit_id}]
	var done := [false]
	var go := func() -> void:
		await CoreActivation.drive(_t.main, CoreActivation.capture(_t.main, true), _att, [{"t": "begin"},
			{"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": _near.unit_id, "split": aim}], true)
		done[0] = true
	go.call()
	var asked := {}
	var until := Time.get_ticks_msec() + 60000
	while not done[0] and Time.get_ticks_msec() < until:
		for card in _t.main.find_children("*", "PromptCard", true, false):
			if (card as PromptCard).title == "Blast split" and not asked.has(card.get_instance_id()):
				asked[card.get_instance_id()] = true
				(card as PromptCard).resolve(mates.unit_id)
		await get_tree().process_frame
	_t.main.battle_log.entry_added.disconnect(off_batch)
	assert_int(asked.size()).override_failure_message(_log()).is_equal(1)
	assert_int(_t.count("Blast(3): 1 hit -> 1 on Far, 2 on units within reach, 0 lost")).override_failure_message(_log()).is_equal(1)


## Split fire offers what two single shots offer, each under its own target, the second as the core's group 1. The number is the
## target's place in the split, whichever target the intent names. No id twice.
func test_a_split_offers_what_two_single_shots_offer() -> void:
	await _ready_shot("gff", "H", {"rules": ["Takedown"]})
	for u: GameUnit in [_near, _far]:
		for pool: String in POOLS:
			u.unit_properties[pool] = 1
	var h := CoreActivation.capture(_t.main, true)   # the live board: every target of a split is asked about it
	var ids := func(shoot: GameUnit, order: Array) -> Array:
		var aim := order.map(func(u: GameUnit) -> Dictionary: return {"member": "Gunners", "weapon": "Rifle", "target": u.unit_id})
		var found := CoreActivation.pending_choices(_t.main, _att, [{"t": "begin"}, {"t": "intent", "kind": 0, "shoot": shoot.unit_id, "split": aim}], h)
		found.sort()
		return found
	var pick := "takedown_model:%s:" % _att.unit_id
	var want: Array = ids.call(_near, [])
	for id: String in ids.call(_far, []):
		var own := id.replace("%s:0" % _far.unit_id, "%s:1" % _far.unit_id) if id.begins_with("wound_alloc:%s:%s" % [_att.unit_id, _far.unit_id]) else id
		if not want.has(own):
			want.append(own)
	want.sort()
	assert_array(want).contains([pick + _near.unit_id, pick + _far.unit_id])
	assert_array(ids.call(_near, [_near, _far, _far])).is_equal(want)
	for pool: String in POOLS:
		assert_array(want).contains(["spot_markers:%s:%s%s" % [_att.unit_id, _far.unit_id, POOLS[pool]]])
	assert_array(ids.call(_far, [_near, _far])).is_equal(want)
	var core: Object = (_t.main.solo_controller as SoloController)._core_node_ready()
	assert_str(str(core.last_error())).override_failure_message("a probe asked about a board that is not there").not_contains("is not live")
	core.release(h)
