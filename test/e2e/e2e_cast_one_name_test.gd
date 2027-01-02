extends GdUnitTestSuite
## One name for one spell: the actor and target helpers agree with the core's declaration, and the joined
## Hero's stage, outcome toast and announce show that one name. Real table, real cast, real core.

const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const BOOK := "human_inquisition"
const SPELL := "Expel Threat"
const SHOW := preload("res://test/support/cast_show_facade.gd")

var _t: SkirmishTable
var _hold_before := 0.0


func before_test() -> void:
	_hold_before = GraphicsSettings.combat_stage_hold_s


func after_test() -> void:
	GraphicsSettings.combat_stage_hold_s = _hold_before
	if _t != null:
		_t.teardown()
	_t = null


func _log() -> String:
	return "\n".join(_t.lines)


func _spell() -> Dictionary:
	return SpellsRegistry.entry_for("gf", BOOK, SPELL).duplicate(true)


func _declarations() -> Array:
	var out: Array = []
	for l in _t.lines:
		var line := str(l)
		var cp := line.find(" casts ")
		if cp < 0:
			continue
		var ap := line.find(" at ", cp + 7)
		var np := line.find(" — needs ", ap + 4)
		if ap < 0 or np < 0:
			continue
		out.append({"line": line, "actor": line.substr(0, cp), "target": line.substr(ap + 4, np - ap - 4)})
	return out


func _declaration(actor_needle: String, target_needle := "") -> Dictionary:
	for d in _declarations():
		if str(d["actor"]).contains(actor_needle) and (target_needle.is_empty() or str(d["target"]).contains(target_needle)):
			return d
	return {}


func _book(unit: GameUnit) -> void:
	unit.unit_properties["faction_folder"] = BOOK
	unit.initialize_caster_points()


func _cast_surfaces(unit: GameUnit, member: GameUnit, targets: Array) -> Dictionary:
	_t.main.combat_stage.force_for_tests = true
	GraphicsSettings.combat_stage_hold_s = 0.05
	var over := []
	(func() -> void:
		await _t.start(unit)
		_t.main.seed_tray_rng(1)
		await SoloHarness.cast(_t.main, unit, _spell(), targets, member)
		over.append(true)).call()
	var toasts: Array = []
	var headlines: Array = []
	for i in 900:
		var h := str(_t.main.combat_stage._headline)
		if not h.is_empty() and not headlines.has(h):
			headlines.append(h)
		var toast := SHOW.toast_text(_t.main)
		if not toast.is_empty() and not toasts.has(toast):
			toasts.append(toast)
		if not over.is_empty():
			break
		await get_tree().process_frame
	assert_array(over).override_failure_message("fixture: the cast did not finish: %s" % _log()).is_not_empty()
	return {"toasts": toasts, "headlines": headlines}


func _joined_table(seat: String, alone: bool) -> Array:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	var me := 2 if seat == "G" else 1
	if seat == "G":
		_t.main.object_manager._network_manager = _t.net
		_t.seat_guest(5.0)
		_t.net.is_host = false
		_t.net.my_peer = 2
		_t.net.my_slot = 2
		SoloHarness.turn_token(_t.main, 2)
	elif seat == "O":
		_t.main.object_manager._network_manager = _t.net
		_t.seat_guest(5.0)
	var foe := _t.unit("gf", 3 - me, "Foe", 1, 12, 8.0, 0.0, BLADE)
	var guard := _t.unit("gf", me, "Guard", 2, 1, 0.0, 1.5, BLADE)
	var seer := _t.unit("gf", me, "Seer", 1, 3, 0.0, 0.0, BLADE, ["Hero", "Caster(3)"])
	for u: GameUnit in [foe, guard, seer]:
		_book(u)
	seer.casts_current = 1
	EquipmentDistributor.attach_hero_to_unit(seer, guard)
	if alone:
		for m: ModelInstance in guard.models:
			m.is_alive = false
	return [foe, guard, seer]


func test_the_actor_helper_matches_the_core_declaration(mode: String,
		test_parameters := [["joined"], ["host_fallen"], ["caster_group"], ["guest"]]) -> void:
	var d: Dictionary
	var helper := ""
	if mode == "caster_group":
		_t = await SkirmishTable.boot(self, "H")
		var foe := _t.unit("gf", 2, "Foe", 1, 12, 8.0, 0.0, BLADE)
		var cult := _t.unit("gf", 1, "Cult", 2, 1, 0.0, 0.0, BLADE, ["Caster Group"])
		_book(foe)
		_book(cult)
		cult.casts_current = 1
		assert_bool(await _t.start(cult)).override_failure_message(_log()).is_true()
		_t.main.seed_tray_rng(1)
		await SoloHarness.cast(_t.main, cult, _spell(), [foe], cult)
		d = _declaration("Cult", "Foe")
		helper = CoreActivation.cast_actor_name(cult, cult)
	elif mode == "host_fallen":
		_t = await SkirmishTable.boot(self, "S")
		var foe := _t.unit("gf", 1, "Foe", 1, 12, 8.0, 0.0, BLADE)
		var guard := _t.unit("gf", 2, "Guard", 2, 1, 0.0, 1.5, BLADE)
		var seer := _t.unit("gf", 2, "Seer", 1, 3, 0.0, 0.0, BLADE, ["Hero", "Caster(3)"])
		for u: GameUnit in [foe, guard, seer]:
			_book(u)
		seer.casts_current = 3
		EquipmentDistributor.attach_hero_to_unit(seer, guard)
		for m: ModelInstance in guard.models:
			m.is_alive = false
		foe.is_activated = true
		_t.main.seed_tray_rng(1)
		SoloHarness.fast(_t.main)
		assert_object(await SoloHarness.activate_one_ai(_t.main)).is_same(seer)
		d = _declaration("Seer", "Foe")
		helper = CoreActivation.cast_actor_name(seer, guard)
	else:
		var parts := await _joined_table("G" if mode == "guest" else "H", false)
		var foe: GameUnit = parts[0]
		var guard: GameUnit = parts[1]
		var seer: GameUnit = parts[2]
		var surfaces := await _cast_surfaces(guard, seer, [foe])
		d = _declaration("Seer", "Foe")
		helper = CoreActivation.cast_actor_name(seer, guard)
		if mode == "joined":
			assert_array(surfaces["headlines"]).override_failure_message(_log()).contains("Seer (with Guard) casts %s" % SPELL)
			assert_array(surfaces["toasts"]).override_failure_message(_log()).contains("Seer (with Guard) resolves %s" % SPELL)
			assert_array(surfaces["toasts"]).override_failure_message(_log()).contains("Seer (with Guard) casts %s at Foe" % SPELL)
	assert_dict(d).override_failure_message(_log()).is_not_empty()
	assert_str(helper).is_equal(str(d["actor"]))


func test_the_target_helper_matches_the_core_declaration(alone: bool, test_parameters := [[false], [true]]) -> void:
	_t = await SkirmishTable.boot(self, "H")
	var foe := _t.unit("gf", 1, "Foe", 1, 12, 0.0, 0.0, BLADE)
	var guard := _t.unit("gf", 2, "Guard", 2, 1, 0.0, 1.5, BLADE)
	var seer := _t.unit("gf", 2, "Seer", 1, 3, 0.0, 0.0, BLADE, ["Hero", "Caster(3)"])
	var witch := _t.unit("gf", 1, "Witch", 1, 3, 4.0, 0.0, BLADE, ["Caster(3)"])
	for u: GameUnit in [foe, guard, seer, witch]:
		_book(u)
	witch.casts_current = 1
	seer.casts_current = 0
	EquipmentDistributor.attach_hero_to_unit(seer, guard)
	if alone:
		for m: ModelInstance in guard.models:
			m.is_alive = false
	assert_bool(await _t.start(witch)).override_failure_message(_log()).is_true()
	_t.main.seed_tray_rng(1)
	await SoloHarness.cast(_t.main, witch, _spell(), [guard], witch)
	var d := _declaration("Witch", "Seer" if alone else "Guard")
	assert_dict(d).override_failure_message(_log()).is_not_empty()
	assert_str(CoreActivation.cast_target_names([guard])).is_equal(str(d["target"]))
