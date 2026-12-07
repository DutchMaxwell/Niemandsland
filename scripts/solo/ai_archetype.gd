class_name AiArchetype
extends RefCounted
## Solo-AI M2 — classify a unit's fighting style from its weapons, the first input to the OPR Solo/Co-Op
## v3.5.0 per-unit decision trees. A weapon with range_value == 0 is melee, > 0 is ranged (opr_api_client
## OPRWeapon). We compare total ranged vs melee attack VOLUME so a unit's real threat, not just its weapon
## count, drives the choice. Pure + deterministic (headless-testable per the solo test conventions).

enum Type { MELEE, SHOOTING, HYBRID }


## The longest ranged weapon range in inches (0 if the unit is melee-only) — the shooting decision tree's
## "am I in range" threshold.
static func max_range_inches(weapons: Array) -> int:
	var best: int = 0
	for w in weapons:
		best = maxi(best, _range(w))
	return best


# === Weapon field access (OPRWeapon object OR plain dict) ===

static func _range(w: Variant) -> int:
	if w is Object and (w as Object).get("range_value") != null:
		return int((w as Object).range_value)
	if w is Dictionary:
		return int((w as Dictionary).get("range_value", 0))
	return 0
