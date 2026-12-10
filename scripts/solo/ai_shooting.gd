class_name AiShooting
extends RefCounted
## Solo-AI M2 (goal 001 P3) — a unit's weapon profiles, built by the rules core (`NmlCore.weapon_profiles`,
## `unit::table_profiles`): one entry per weapon profile with its total attack count (attacks × count), its AP and
## the special-rule facets the combat/targeting layers read. The resolution rolls each profile as one batch — the
## OPR-legal grouping of identical weapons. Melee weapons (range 0) never shoot. Accepts OPRWeapon objects or plain
## {name, range_value, attacks, count, special_rules} dicts.


## Ranged weapon profiles able to reach `dist_in` (identical weapons merged, Strafing / Crossing Strike weapons out):
##   {name, attacks, count, ap, deadly, blast, the rule flags, range (inches), rules (the weapon's special_rules)}
static func profiles_in_range(weapons: Array, dist_in: float) -> Array:
	return AiEv.core.weapon_profiles(weapons, 0, dist_in, AiActRecorder.rules_epoch)


## The name a move-through attack logs under: the 3.6 name when one of the firing profiles carries it.
static func strafing_rule_name(profiles: Array) -> String:
	for p in profiles:
		for r in (p as Dictionary).get("rules", []):
			if GameUnit.rule_name_matches(str(r), "Crossing Strike"):
				return "Crossing Strike"
	return "Strafing"


## NML-002: the unit's Strafing weapon profiles (fired ONLY by the move-through trigger), one per weapon, not merged.
static func strafing_profiles(weapons: Array) -> Array:
	return AiEv.core.weapon_profiles(weapons, 2, 0.0, AiActRecorder.rules_epoch)


## MELEE weapon profiles (range 0), same shape as profiles_in_range; from the rules 3.6 epoch an Assault weapon also
## strikes (its printed range in "printed_range") and a Crossing Strike / Strafing weapon does not.
static func melee_profiles(weapons: Array) -> Array:
	return AiEv.core.weapon_profiles(weapons, 1, 0.0, AiActRecorder.rules_epoch)


# === Weapon readers (OPRWeapon object OR dict) ===

static func _ap_of(w: Variant) -> int:
	return _rating_of(w, "AP")


## Rating X of a "Name(X)" weapon rule, 0 when absent (the core's reader).
static func _rating_of(w: Variant, rule_name: String) -> int:
	return AiEv.core.weapon_rating(w, rule_name)


## Whether a weapon carries a rule, exact name or parametrised form (the core's reader).
static func _has_rule(w: Variant, rule_name: String) -> bool:
	return AiEv.core.weapon_has_rule(w, rule_name)


static func _field_i(w: Variant, field: String, fallback: int) -> int:
	if w is Object and (w as Object).get(field) != null:
		return int((w as Object).get(field))
	if w is Dictionary:
		return int((w as Dictionary).get(field, fallback))
	return fallback
