class_name HandWounds
extends RefCounted
## When the game hands a shot, a charge or a Dangerous test back to the players, the computer unit it lands on can be
## wounded by hand, also when its models have one wound (otherwise only the rules remove them). The unit stays open until
## the players' next activation; then the rules core resolves the morale test those wounds owe (GF/AoF/GFF/AoFS Core
## Rules v3.6.1, Morale). Online the mark travels, so either table can remove the models, and closing it takes it
## from both tables first: the test is resolved once, on the table that closes.

const KEY := "hand_wounds"   # unit property while open: [models, wounds] when the game asked
const WAIT := "Wounds can be changed by hand once this attack is done."


static func ask(main, unit: GameUnit) -> void:
	var host: GameUnit = main._solo_combat_unit(unit)
	if host != null and main._solo_is_ai_unit(host) and not host.unit_properties.has(KEY):
		main._sync_unit_property(host, KEY, [SoloController.combined_alive(host), main._solo_unit_wounds_now(host)])


static func is_open(main, unit: GameUnit) -> bool:
	var host: GameUnit = main._solo_combat_unit(unit) if main != null and unit != null else null
	return host != null and host.unit_properties.has(KEY)


## While an attack is open here nobody's wounds change by hand: it puts its losses on the wounds its board has, so the change would be lost
## or count twice. Asked at the press, nothing is kept for later. A unit the game has asked the players to wound stays open. Nor does a wound
## change on a table that waits for the host, like everything else there (`copy_refuses`).
static func refused(main, unit: GameUnit) -> bool:
	if main != null and main.copy_refuses():
		return true
	if main == null or not CoreActivation.attack_open(main) or is_open(main, unit):
		return false
	main._show_toast(WAIT)
	return true


## One battle-log line per model the players take off by hand.
static func note_removed(main, unit: GameUnit) -> void:
	if is_open(main, unit):
		main._log_rule_event(BattleLog.Category.COMBAT, "%s: a model removed by hand, as the game asked" % unit.get_name())


static func close(main) -> void:
	var owed: Array = []
	for unit: GameUnit in main.opr_army_manager.game_units.values():
		if unit.unit_properties.has(KEY):
			owed.append([unit, unit.unit_properties[KEY]])
			main._sync_unit_property(unit, KEY, null)   # all taken before the first test: the other table finds none
	for row in owed:
		var unit: GameUnit = row[0]
		var was: Array = row[1]
		if SoloController.combined_alive(unit) > 0 and main._solo_unit_wounds_now(unit) < int(was[1]):
			await CoreActivation.run_wound_morale(main, unit, int(was[0]), int(was[1]), {"cause": "wounds applied by hand"})
