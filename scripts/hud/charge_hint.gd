class_name ChargeHint
extends RefCounted
## The one-line "how do I charge?" hint (acceptance run 0.3.16). A drag that runs dry at the Advance distance gave no clue
## that a charge or a rush is a separate move mode, picked under Movement in the dice roller. When an enemy is within
## the dragged unit's charge band, the table says so once per drag. Display only: it changes nothing the drag allows.


## The enemy to name after a drag of `selected` ran dry at its Advance having walked `consumed_in` inches, or null.
## Only a drag of exactly one unit qualifies. Measured from where the unit stands now, with the walked inches taken
## off its charge band, so the hint never promises a charge that the start position could not reach. A Regiments block's
## band is the core's, read at each enemy. `sc` is the table's controller; without it every other seat is an enemy.
static func foe_for_capped_drag(selected: Array, all_units: Array, mrc: MovementRangeController, consumed_in: float,
		sc: SoloController = null) -> GameUnit:
	var picked := UnitUtils.get_unique_units(selected)
	if picked.size() != 1:
		return null
	var unit := picked[0] as GameUnit
	var band := float(SoloController.move_bands_for_unit(unit, mrc, false).get("charge", 0))
	if sc == null:
		return enemy_in_reach(unit, all_units, band - consumed_in)
	var main := sc.get_parent()
	var side := func(of: GameUnit) -> int: return main.side_for_slot(main.unit_owner_slot(of.unit_properties))
	var foe := func(other: GameUnit) -> bool: return side.call(other) != side.call(unit)
	var at := Callable()
	if sc.army_manager.regiments.has(unit.unit_id):
		at = func(enemy: GameUnit) -> float: return CoreActivation.block_charge_reach(sc, unit, enemy) - consumed_in
	return enemy_in_reach(unit, all_units, band - consumed_in, at, foe)


## The nearest living, on-table enemy of `unit` whose base-to-base gap (inches) is at most `reach_in`, or null.
## `reach_in` is what is left of the unit's charge band, `at` (optional) what is left of it at one enemy, `foe` (optional)
## the table's side test. A unit without an owner has no enemies.
static func enemy_in_reach(unit: GameUnit, all_units: Array, reach_in: float, at := Callable(), foe := Callable()) -> GameUnit:
	if unit == null or (reach_in <= 0.0 and not at.is_valid()):
		return null
	var own := int(unit.unit_properties.get("player_id", 0))
	if own <= 0:
		return null
	var best: GameUnit = null
	var best_gap := INF
	for g in all_units:
		var gu := g as GameUnit
		if gu == null or gu == unit or CoreActivation.rules_holder(gu).is_destroyed() or SoloController.off_field(gu):
			continue
		var pid := int(gu.unit_properties.get("player_id", 0))
		if pid <= 0 or pid == own or gu.is_attached() or (foe.is_valid() and not bool(foe.call(gu))):
			continue
		var gap := float(CoreActivation.nearest_pair(unit, gu).get("gap", INF))
		if gap < best_gap and gap <= (float(at.call(gu)) if at.is_valid() else reach_in):
			best = gu
			best_gap = gap
	return best


## The hint line for `enemy_name`, in the words of the dice roller's Movement row.
static func text(enemy_name: String) -> String:
	return "Advance ends here. To charge %s, pick Charge under Movement in the dice roller, then drag again." \
			% enemy_name
