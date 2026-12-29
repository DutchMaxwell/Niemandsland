class_name TableWatch
extends RefCounted
## What players change on the table by hand while an activation is open (`CoreActivation._sessions`). The core's board is older than that.


## The target left the table since the Start: then it is neither shot nor charged, whatever the board still holds. True = the attack stops
## here, said to the player; End stays open. Asked again behind each wait of the attack, before the core throws.
static func gone(main, gu: GameUnit, target: GameUnit) -> bool:
	var host: GameUnit = main._solo_combat_unit(target)
	var left: bool = main.opr_army_manager.game_units.get(host.unit_id) != host or SoloController.combined_alive(host) == 0 \
			or SoloController.is_passenger(host) or SoloController.unit_in_reserve(host)
	return left and _say(main, str(CoreActivation._table_changed(gu, false)["reason"]))


static func _say(main, why: String) -> bool:
	if why.is_empty():
		return false
	main._log_rule_event(BattleLog.Category.MOVEMENT, why)
	main._show_toast(why)
	return true
