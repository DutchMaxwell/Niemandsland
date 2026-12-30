class_name TableWatch
extends RefCounted
## What players change on the table by hand while an activation is open (`CoreActivation._sessions`). The core's board is older than that.


## `unit` has left the table since the Start, whatever the board still holds.
static func _left(main, unit: GameUnit) -> bool:
	var host: GameUnit = main._solo_combat_unit(unit) if unit != null else null
	return host == null or main.opr_army_manager.game_units.get(host.unit_id) != host or SoloController.combined_alive(host) == 0 \
			or SoloController.is_passenger(host) or SoloController.unit_in_reserve(host)


## A unit that has left the table attacks nobody, and a target that has left it is neither shot nor charged. True = the attack stops here,
## said to the player; End stays open.
static func gone(main, gu: GameUnit, target: GameUnit) -> bool:
	if _left(main, gu):
		return _say(main, "%s has left the table and attacks nobody." % gu.get_name())
	return _left(main, target) and _say(main, str(CoreActivation._table_changed(gu, false)["reason"]))


## The same for every unit that the attack in `tape` is made at: then its stage closes too.
static func stops(main, gu: GameUnit, tape: Array) -> bool:
	for e: Dictionary in tape.filter(func(x: Dictionary) -> bool: return str(x["t"]) == "intent"):
		var ids: Array = [e.get("shoot"), e.get("charge")] + (e.get("split", []) as Array).map(func(p: Dictionary) -> String: return p["target"])
		if ids.any(func(id: Variant) -> bool: return id != null and gone(main, gu, main.opr_army_manager.game_units.get(id))):
			main._solo_stage_end()
			return true
	return false


static func _say(main, why: String) -> bool:
	main._log_rule_event(BattleLog.Category.MOVEMENT, why)
	main._show_toast(why)
	return true
