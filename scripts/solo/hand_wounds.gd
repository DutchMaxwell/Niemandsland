class_name HandWounds
extends RefCounted
## When the game hands a shot, a charge or a Dangerous test back to the players, the computer unit it lands on can be
## wounded by hand, also when its models have one wound (otherwise only the rules remove them). The unit stays open until
## the players' next activation; then the rules core resolves the morale test those wounds owe (GF/AoF/GFF/AoFS Core
## Rules v3.6.1, Morale).

const KEY := "hand_wounds"   # unit property while open: [models, wounds] when the game asked


static func ask(main, unit: GameUnit) -> void:
	var host: GameUnit = main._solo_combat_unit(unit)
	if host != null and main._solo_is_ai_unit(host) and not host.unit_properties.has(KEY):
		host.unit_properties[KEY] = [SoloController.combined_alive(host), main._solo_unit_wounds_now(host)]


static func is_open(main, unit: GameUnit) -> bool:
	var host: GameUnit = main._solo_combat_unit(unit) if main != null and unit != null else null
	return host != null and host.unit_properties.has(KEY)


## One battle-log line per model the players take off by hand.
static func note_removed(main, unit: GameUnit) -> void:
	if is_open(main, unit):
		main._log_rule_event(BattleLog.Category.COMBAT, "%s: a model removed by hand, as the game asked" % unit.get_name())


static func close(main) -> void:
	for unit: GameUnit in main.opr_army_manager.game_units.values():
		if not unit.unit_properties.has(KEY):
			continue
		var was: Array = unit.unit_properties[KEY]
		unit.unit_properties.erase(KEY)
		if SoloController.combined_alive(unit) > 0 and main._solo_unit_wounds_now(unit) < int(was[1]):
			await CoreActivation.run_wound_morale(main, unit, int(was[0]), int(was[1]), {"cause": "wounds applied by hand"})
