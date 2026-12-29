extends GdUnitTestSuite
## Squad and Hero have a step each after a shot (Harassing, AoF army book v3.6.1; Hit & Run, GF army book v3.6.1; GF / AoF Core Rules v3.6.1
## p. 2, Hero): only who fired himself, by his own rule, with his own inches and his own use of the round. In an older game the unit steps as
## one. Real: the main scene, the card's Activate and End, the shot, the drag with the mouse, Ctrl+Z, the Load dialog's file.

const SlicePin := preload("res://test/one_core/slice_pin.gd")
const INCH := 0.0254
const SAVE := "user://own_step.nml"

var _t: SkirmishTable
var _squad: GameUnit
var _hero: GameUnit
var _guard: GameUnit
var _enforced: bool


func before_test() -> void:
	_enforced = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _enforced
	if _t != null:
		_t.teardown()
	_t = null
	if FileAccess.file_exists(SAVE):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SAVE))


## Squad and Hero 12" from the enemy; `guns`: whose gun reaches him (null: he has none at all); `rules` of each; `on_gun`: rules of the squad's gun, with an enemy
## 3" away on its way.
func _table(seat: String, sys: String, guns: Array, rules: Array, epoch := 249, on_gun: Array = []) -> void:
	_t = await SkirmishTable.boot(self, "O" if seat == "G" else seat)
	if seat == "G":
		_t.net.is_host = false
	_t.need_epoch(epoch)
	var gun := func(far: Variant) -> Dictionary:
		return {"name": "Rifle" if far != null else "Sword", "range_in": 0 if far == null else 24 if far else 6, "attacks": 4, "count": 1, "rules": []}
	_squad = _t.unit(sys, 1, "Squad", 1, 9, 0.0, 0.0, gun.call(guns[0]).merged({"rules": on_gun}, true), rules[0])
	_hero = _t.unit(sys, 1, "Captain", 1, 3, 0.0, 1.5, gun.call(guns[1]), rules[1])
	for u: GameUnit in [_squad, _hero]:
		u.unit_properties["faction_folder"] = "custodian_brothers" if sys == "gf" else "dark_elves"
	if not on_gun.is_empty():   # as an import leaves it: the wounds of the weapon's own rule land on the model that carries it
		(_squad.models[0] as ModelInstance).properties["weapons"] = [{"name": "Rifle"}]
		_t.unit(sys, 2, "Low", 1, 18, 3.0, 0.0).is_activated = true
	EquipmentDistributor.attach_hero_to_unit(_hero, _squad)
	_guard = _t.unit(sys, 2, "Guard", 1, 18, 12.0, 0.0)
	_t.unit(sys, 1, "Spare", 1, 3, -16.0, 10.0)
	assert_bool(await _t.start(_squad)).override_failure_message(_said()).is_true()


func _shoot() -> void:
	_t.main.seed_tray_rng(1)
	await _t.shoot(_squad, _guard)
	assert_int(int(_squad.unit_properties.get("shot_round", -1))).override_failure_message("no shot:\n" + _said()).is_equal(1)


func _said() -> String:
	return "\n".join(_t.lines)


func _at(gu: GameUnit) -> Vector2:
	var p: Vector3 = (gu.models[0] as ModelInstance).node.global_position
	return Vector2(p.x, p.z) / INCH


## A drag of one of them with the mouse, `far` inches away from the other one (below 0: towards him); the inches he really went.
func _drag(gu: GameUnit, far: float) -> float:
	var from := _at(gu)
	await _t.walk(gu, 0.0, far if gu == _hero else -far, int(_t.main.object_manager._movement_cap))
	return from.distance_to(_at(gu))


func _end() -> void:
	assert_bool(await _t.press(_squad, "End activation")).override_failure_message("no End button:\n" + _said()).is_true()
	await _t.runner.simulate_frames(5)


## The rounds in which [squad, Hero] used their step.
func _used() -> Array:
	return [_squad, _hero].map(func(u: GameUnit) -> int: return int(u.unit_properties.get("hit_and_run_round", -1)))


func _steps(who: String) -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.contains("%s steps up to" % who)).size()


## Both have the rule, one of them fired: he alone is offered the step. The other one's drag is refused with the reason, his use stays.
func test_only_who_fired_steps(seat: String, sys: String, rule: String, hero_fires: bool, test_parameters := [
		["H", "aof", "Harassing", true], ["O", "gf", "Hit & Run", false], ["S", "gf", "Hit & Run", true]]) -> void:
	await _table(seat, sys, [not hero_fires, hero_fires], [[rule], [rule]])
	await _shoot()
	var who := _hero if hero_fires else _squad
	var other := _squad if hero_fires else _hero
	assert_int(_t.count("%s: %s may step up to 3\" after its shot — drag, then press End" % [rule, who.get_name()])).override_failure_message(_said()).is_equal(1)
	assert_int(_t.count("%s: %s stays put - it did not fire" % [rule, other.get_name()])).override_failure_message(_said()).is_equal(1)
	for u: GameUnit in [who, other]:
		assert_str(_t.ring(u.models[0])).override_failure_message("the ring of %s" % u.get_name()).contains("Advance %d\"" % (3 if u == who else 0))
		await _t.runner.simulate_frames(2)   # the ring just cleared still has its labels in this frame
	assert_float(await _drag(other, 2.0)).override_failure_message("he goes without a shot:\n" + _said()).is_equal_approx(0.0, 0.05)
	assert_int(_t.count("%s did not fire - it has no step after the volley" % other.get_name())).override_failure_message(_said()).is_equal(1)
	assert_array(_used()).override_failure_message("a refused drop marks a use").is_equal([-1, -1])
	assert_float(await _drag(who, 2.0)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)
	var used := [-1 if hero_fires else 1, 1 if hero_fires else -1]
	assert_array(_used()).override_failure_message(_said()).is_equal(used)
	assert_float(await _drag(who, 2.0)).override_failure_message("past his 3\":\n" + _said()).is_less(1.2)
	if seat == "O":
		assert_array(_t.net.replay_on_host(who, ["hit_and_run_round"])).is_equal(["hit_and_run_round"])
	await _end()
	assert_array(_used()).override_failure_message(_said()).is_equal(used)
	assert_array([_steps(who.get_name()), _steps(other.get_name())]).override_failure_message(_said()).is_equal([1, 0])
	assert_array([_squad.is_activated, _hero.is_activated]).is_equal([true, true])


## Both fired: each has his own three inches, a drag of the one does not take from the other. Who stays keeps his use.
func test_each_has_his_own_inches(seat: String, hero_goes: bool, test_parameters := [["H", true], ["O", false], ["S", true]]) -> void:
	await _table(seat, "aof", [true, true], [["Harassing"], ["Harassing"]])
	await _shoot()
	assert_int(_t.count("Harassing: Squad may step up to 3\"; Harassing: Captain may step up to 3\" after its shot — drag, then press End")).override_failure_message(_said()).is_equal(1)
	assert_float(await _drag(_squad, 2.8)).override_failure_message(_said()).is_equal_approx(2.8, 0.2)
	if hero_goes:
		assert_float(await _drag(_hero, -2.8)).override_failure_message("the squad's step takes the Hero's inches:\n" + _said()).is_equal_approx(2.8, 0.2)
	await _end()
	assert_array(_used()).override_failure_message(_said()).is_equal([1, 1 if hero_goes else -1])
	assert_array([_steps("Squad"), _steps("Captain")]).override_failure_message(_said()).is_equal([1, int(hero_goes)])


## The rounds of his step's use that `gu`'s owner sent to the other table.
func _told(gu: GameUnit) -> Array:
	return _t.net.wire.map(func(f: Dictionary) -> Variant: return f.p).filter(func(p: Variant) -> bool:
		return p is Dictionary and p.get("m") == "sync_unit_property" and p.a[0] == gu.unit_id and p.a[1] == "hit_and_run_round").map(
		func(p: Dictionary) -> int: return int(p.a[2]))


## Ctrl+Z gives a member his step back, at once and at both tables: at End it is not used.
func test_ctrl_z_gives_the_step_back(seat: String, test_parameters := [["H"], ["O"]]) -> void:
	await _table(seat, "aof", [true, true], [["Harassing"], ["Harassing"]])
	await _shoot()
	assert_float(await _drag(_hero, 2.0)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)
	assert_array(_used()).override_failure_message(_said()).is_equal([-1, 1])
	_t.main._undo()
	await _t.runner.simulate_frames(3)
	assert_array(_used()).override_failure_message("the use stays until End:\n" + _said()).is_equal([-1, -1])
	if seat == "O":
		assert_array(_told(_hero)).is_equal([1, -1])
	await _end()
	assert_array(_used()).override_failure_message(_said()).is_equal([-1, -1])
	assert_array([_steps("Squad"), _steps("Captain")]).override_failure_message(_said()).is_equal([0, 0])


## The Hero steps and falls before End: his step was made, by himself or, in an older game, for the whole unit.
func test_a_step_stays_made_when_who_made_it_falls(epoch: int, used: Array, test_parameters := [[249, [-1, 1]], [248, [1, -1]]]) -> void:
	await _table("H", "aof", [true, true], [["Harassing"], ["Harassing"]], epoch)
	await _shoot()
	assert_float(await _drag(_hero, 2.0)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)
	(_hero.models[0] as ModelInstance).is_alive = false
	assert_array(_used()).override_failure_message(_said()).is_equal(used)
	await _end()
	assert_array(_used()).override_failure_message("the step is given back:\n" + _said()).is_equal(used)
	assert_int(_t.count("Harassing: Captain stepped after shooting and fell") + _steps("Squad")).override_failure_message(_said()).is_equal(1)


## A Hero who had fallen before the shot comes back while the step is open: he has none, and his drag is refused with the reason.
func test_a_hero_who_comes_back_during_the_step_has_none() -> void:
	await _table("H", "aof", [true, true], [["Harassing"], ["Harassing"]])
	(_hero.models[0] as ModelInstance).is_alive = false
	await _shoot()
	assert_int(_t.count("Harassing: Squad may step up to 3\" after its shot — drag, then press End")).override_failure_message(_said()).is_equal(1)
	_t.main.radial_menu_controller.card_revive(_hero)
	await _t.runner.simulate_frames(3)
	assert_int(_hero.get_alive_count()).is_equal(1)
	assert_float(await _drag(_hero, 2.0)).override_failure_message("he steps:\n" + _said()).is_equal_approx(0.0, 0.05)
	assert_int(_t.count("Captain had fallen when the step began - it has none")).override_failure_message(_said()).is_equal(1)
	assert_float(await _drag(_squad, 2.0)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)
	await _end()
	assert_array(_used()).override_failure_message(_said()).is_equal([1, -1])


## Only the Hero has the rule. He fired: he steps alone. Only the squad fired: nobody steps, and the log says why. In an older game the
## unit stepped as one by the squad's rule: nobody steps.
func test_a_hero_with_the_rule_beside_a_squad_without(seat: String, hero_fires: bool, epoch: int, test_parameters := [
		["H", true, 249], ["S", false, 249], ["H", true, 248]]) -> void:
	await _table(seat, "aof", [true, hero_fires], [[], ["Harassing"]], epoch)
	await _shoot()
	var goes := hero_fires and epoch == 249
	assert_bool(CoreActivation.last_move_open(_squad)).override_failure_message(_said()).is_equal(goes)
	assert_int(_t.count("Harassing: Captain stays put - it did not fire")).override_failure_message(_said()).is_equal(int(not hero_fires))
	if goes:
		assert_float(await _drag(_hero, 2.0)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)
		await _end()
	assert_array(_used()).override_failure_message(_said()).is_equal([-1, 1 if goes else -1])


## Crossing Strike (AoF army books v3.6.1) of the squad on the way, and nobody fires: the squad has its step at End, the Hero who flew with it has none.
func test_a_strike_on_the_way_is_the_shot_of_who_struck(seat: String, test_parameters := [["H"], ["S"], ["O"]]) -> void:
	await _table(seat, "aof", [false, false], [["Harassing", "Flying"], ["Harassing", "Flying"]], 249, ["Crossing Strike"])
	await _t.walk(_squad, 6.0, 0.0, CoreActivation.CAP_ADVANCE, _squad.get_alive_models_with_attached())
	_t.main.seed_tray_rng(1)
	await _end()
	assert_int(_t.count("Crossing Strike: Squad passes over Low")).override_failure_message(_said()).is_equal(1)
	assert_int(_t.count("Harassing: Squad may step up to 3\" after its shot — drag, then press End")).override_failure_message(_said()).is_equal(1)
	assert_int(_t.count("Harassing: Captain stays put - it did not fire")).override_failure_message(_said()).is_equal(1)
	assert_float(await _drag(_squad, 2.0)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)
	await _end()
	assert_array(_used()).override_failure_message(_said()).is_equal([1, -1])


## A shot the core cannot resolve is rolled by hand. The table trusts the hand: who carries a ranged weapon has fired, a Hero with a sword has not.
func test_a_hand_roll_is_a_shot_of_who_carries_a_gun(seat: String, hero_gun: bool, epoch: int, test_parameters := [
		["H", false, 249], ["O", true, 249], ["S", false, 249], ["H", true, 248]]) -> void:
	await _table(seat, "aof", [true, true if hero_gun else null], [["Harassing"], ["Harassing"]], epoch)
	SlicePin.deny(_guard)
	await _shoot()
	assert_int(_t.lines.filter(func(l: String) -> bool: return l.contains("free roll: roll it in the dice tray")).size()).override_failure_message("premise: a hand roll\n" + _said()).is_equal(1)
	var line := "Rolled by hand: the table counts it as a shot of everybody who carries a ranged weapon (%s)" % ("Squad, Captain" if hero_gun else "Squad")
	assert_int(_t.count(line)).override_failure_message(_said()).is_equal(int(epoch == 249))
	assert_int(_t.count("Harassing: Captain stays put - it did not fire")).override_failure_message(_said()).is_equal(int(not hero_gun))
	assert_bool(CoreActivation.last_move_open(_squad)).override_failure_message(_said()).is_true()
	if hero_gun:
		assert_float(await _drag(_hero, 2.0)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)
		await _end()
		assert_array(_used()).override_failure_message(_said()).is_equal([-1, 1] if epoch == 249 else [1, -1])


## A table that was left between the first wound and the End knows of the shot, not of who fired it: nobody loses his step by that.
func test_a_shot_that_was_cut_off_is_counted_like_a_hand_roll() -> void:
	await _table("H", "aof", [true, null], [["Harassing"], ["Harassing"]])
	_t.main._sync_unit_property(_squad, "shot_round", 1)
	await _end()
	assert_int(_t.count("The shot was cut off: the table counts it as a shot of everybody who carries a ranged weapon (Squad)")).override_failure_message(_said()).is_equal(1)
	assert_int(_t.count("Harassing: Squad may step up to 3\" after its shot — drag, then press End")).override_failure_message(_said()).is_equal(1)
	assert_int(_t.count("Harassing: Captain stays put - it did not fire")).override_failure_message(_said()).is_equal(1)


## The link of a joined player breaks between the shot and the End. The host's table has the shot and who fired it, not the open step: the player
## comes back to that, and End offers only the step that is left, to nobody who did not fire.
func test_a_broken_link_gives_back_only_the_step_that_is_left(hero_fires: bool, hero_went: bool, test_parameters := [[false, false], [true, false], [true, true]]) -> void:
	await _table("G", "aof", [true, hero_fires], [["Harassing"], ["Harassing"]])
	await _shoot()
	if hero_went:
		assert_float(await _drag(_hero, 2.0)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)
	CoreActivation.reset_all(_t.main)
	assert_bool(await _t.start(_squad)).override_failure_message(_said()).is_true()
	await _end()
	var offers := ["Harassing: Squad may step up to 3\"", "Harassing: Squad may step up to 3\"; Harassing: Captain may step up to 3\""].map(
		func(who: String) -> int: return _t.count(who + " after its shot — drag, then press End"))
	assert_array(offers).override_failure_message(_said()).is_equal([1, 1] if hero_went else [0, 2] if hero_fires else [2, 0])
	assert_bool(_said().contains("The shot was cut off")).override_failure_message(_said()).is_false()
	var goes := 2.0 if hero_fires and not hero_went else 0.0
	assert_float(await _drag(_hero, 2.0)).override_failure_message(_said()).is_equal_approx(goes, 0.2)
	assert_float(await _drag(_squad, 2.0)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)
	await _end()
	assert_array(_used()).override_failure_message(_said()).is_equal([1, 1 if hero_fires else -1])


## With the movement limit off a drop of somebody who has no step stands. The log names it, and no use is booked for him.
func test_without_the_limit_a_drop_of_who_has_no_step_books_no_use() -> void:
	await _table("H", "aof", [true, false], [["Harassing"], ["Harassing"]])
	GraphicsSettings.enforce_movement_limit = false
	await _shoot()
	assert_float(await _drag(_hero, 2.0)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)
	assert_int(_t.count("Captain did not fire - it has no step after the volley")).override_failure_message(_said()).is_equal(1)
	assert_array(_used()).override_failure_message(_said()).is_equal([-1, -1])
	await _end()
	assert_array(_used()).override_failure_message(_said()).is_equal([-1, -1])


## A file of the open step holds the start of the activation: after the load nobody has fired and nobody has gone.
func test_a_load_begins_the_activation_again() -> void:
	await _table("H", "aof", [true, true], [["Harassing"], ["Harassing"]])
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():   # only models that stand as spawned ones do are saved
		for model: ModelInstance in unit.models:
			model.node.reparent(_t.main.object_manager)
			model.node.add_to_group("selectable")
			model.node.add_to_group("opr_unit")
	await _shoot()
	assert_float(await _drag(_hero, 2.0)).override_failure_message(_said()).is_equal_approx(2.0, 0.2)
	assert_int(_t.main.save_manager.save_game(SAVE)).is_equal(OK)
	await SoloHarness.load_file(_t.main, SAVE)
	await _t.runner.simulate_frames(10)
	for unit: GameUnit in _t.main.opr_army_manager.get_all_game_units():
		if unit.get_name() == "Squad":
			_squad = unit
		elif unit.get_name() == "Captain":
			_hero = unit
	assert_array(_used()).override_failure_message(_said()).is_equal([-1, -1])
	assert_bool(await _t.start(_squad)).override_failure_message(_said()).is_true()
	await _end()
	assert_int(_t.lines.filter(func(l: String) -> bool: return l.contains("may step up to")).size()).override_failure_message("a step without a shot:\n" + _said()).is_equal(1)
	assert_array(_used()).override_failure_message(_said()).is_equal([-1, -1])
