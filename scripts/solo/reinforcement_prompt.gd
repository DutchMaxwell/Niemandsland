class_name ReinforcementPrompt
extends RefCounted
## Reinforcement at the end of a round (army books v3.6.1). The owner takes a Shaken or destroyed unit off the table on its ring
## and gets a copy at the beginning of the next round. After a round's last activation there is no moment for the ring any more,
## so before a round closes whoever owns a unit that may be replaced is asked about it, as for Second Wind. The computer decides
## for its own units when the next round begins.


## Asks about one unit, at the table that closes the round. `kept`: the units this closing has asked about, so that a no counts
## until somebody acts again. 0: nobody is to be asked. SecondWindPrompt.ASKED: look at the whole table again before it closes.
## -1: the round must not close here (it is asking already, or the table or the round moved on).
static func offer(main, kept: Array) -> int:
	var table: Array = [main.get_instance_id(), main._table_generation]
	if SecondWindPrompt.round_end == table or main._solo_leaving:
		return -1
	var round_no: int = main.opr_army_manager.current_round
	if ClassDB.instantiate("NmlCore").final_round(round_no, main._solo_total_rounds()):
		return 0   # no next round, no copy
	var due: Array = main.opr_army_manager.get_all_game_units().filter(func(u: GameUnit) -> bool:
		return not u in kept and not u.is_attached() and not main._solo_is_ai_unit(u) and SoloController.reinforcement_refusal(u) == "")
	if due.is_empty():
		return 0
	var unit: GameUnit = due[0]
	kept.append(unit)
	SecondWindPrompt.round_end = table
	var answer: String = await CoreActivation.followed_up(main._owner_choice.bind(unit, "reinforcement:" + unit.unit_id,
		["replace", "keep"], "Reinforcement"))
	if not SecondWindPrompt.stands(main, table, round_no):
		pass   # nobody declined: the table goes
	elif answer == "replace" and SoloController.reinforcement_refusal(unit) == "":
		await main._reinforcement_sacrifice(unit)
	else:
		main._log_rule_event(BattleLog.Category.GENERAL, "Reinforcement: %s is not replaced this round" % unit.get_name())
	return SecondWindPrompt.let_go(main, table, round_no)


## The question on its owner's own screen: the option the owner took.
static func ask(main, unit: GameUnit) -> String:
	var text := "%s is %s, and the round is about to end.\nReplace it with a fresh copy at the start of round %d (once per game)?" % [
		unit.get_name(), "destroyed" if SoloController.unit_gone(unit) else "Shaken", main.opr_army_manager.current_round + 1]
	return "replace" if await main._solo_ask("Reinforcement", text, "Replace it", "Not now") else "keep"
