class_name AiSpell
extends RefCounted
## Solo-AI wave 6 — pure Caster(X)/spell math. Deterministic, headless-testable; no dice are rolled
## here and no game state is touched (the AiEv discipline: probabilities in, numbers out).
##
## The rule (GF/AoF/AoFS/AoFR/GFF Advanced Rules v3.5.1, "Caster(X)", byte-identical across all five
## systems): X spell tokens per round (cap 6, accumulating, also off-table); before attacking, spend
## tokens equal to a spell's value to try casting it (one try per spell); roll one die, on 4+ the
## effect resolves on a target in line of sight; models with tokens within 18" line of sight of the
## caster's unit may spend tokens at the same time for +1 (friendly) / -1 (enemy) per token.
##
## The official Solo & Co-Op v3.5.0 AI procedure ("Caster"): cast after moving (before attacking),
## selecting a random spell by rolling D3+X (X = caster level); if the spell has no valid target or
## costs more tokens than held, cycle through the list until a valid spell is found, else don't cast.
## official_pick_order() reproduces exactly that cycle; the EV helpers below fill ONLY what the
## procedure leaves open (which target, how many boost/interference tokens — the AiEv charter).
##
## THREE new primitives (the wave-6 design):
##   P1 cast_success_chance — token/boost/interference → cast probability,
##   P2 spell_damage_ev     — expected wounds of a FIXED-hit-count damage spell (no to-hit roll;
##                            Shielded and Cover do NOT apply against spell hits),
##   P3 spell_modifier_delta — the EV delta a buff/debuff modifier or rule grant is worth.

# ===== Constants (each cites its rule source) =====

## Marginal expected wounds a boost/interference token must buy before the deterministic token
## economy spends it — the opportunity-cost floor of the wave-6 heuristic (a documented convention,
## not a rule value: a token held is a future cast's currency).
const TOKEN_VALUE_EPS: float = 0.05

## At or below this cast chance the boost economy drops its opportunity-cost floor (see plan_boost).
const COIN_FLIP_P: float = 0.5

## The stand-in value of an effect this EV chain cannot price at all — the "castable"-status spells
## and every rule grant outside spell_modifier_delta's visible set (a Steadfast or Primal Boost
## grant computes to 0.0 not because it is worthless but because nothing here models it). A cast
## the AI has already decided to pay tokens for asserts SOME value; pricing it at a token nudge
## keeps that assertion honest in one direction only — strictly positive, and small enough to stay
## under the token floor's break-even (6 × TOKEN_VALUE_EPS = 0.3 wounds), so the coin-flip clause
## in plan_boost buys exactly the one token that lifts the cast out of 50/50 and never a second.
## It is NOT a claim about what the spell is worth: it must never be used to COMPARE spells.
const UNPRICED_EFFECT_VALUE: float = 0.01

## Granted rule -> priced profile facet, or "" (`NmlCore.spell_ev_grant_facet`, `spell_ev::grant_facet`).
static func grant_facet(grant: String) -> String:
	return AiEv.core.spell_ev_grant_facet(grant)


# ===== P1 — cast probability =====

## The cast roll target after boost/interference (v3.5.1: +1 per friendly token, -1 per enemy token,
## on a 4+ base). Bounded to [2, 6]: a natural 1 always fails and a natural 6 always succeeds
## (core p.1 "Modifiers"), so no amount of tokens makes a cast certain or hopeless.
static func cast_target(boost_tokens: int, interference_tokens: int, base_target: Variant = null) -> int:
	return AiEv.core.spell_cast_target(boost_tokens, interference_tokens, base_target)


## P1: probability the cast roll succeeds given the tokens spent on both sides. Base 4+ = 0.5;
## +1 boost → 3+ = 2/3; -1 interference → 5+ = 1/3; clamp-bounded to [1/6, 5/6].
static func cast_success_chance(boost_tokens: int, interference_tokens: int, base_target: Variant = null) -> float:
	return AiEv.core.spell_cast_success_chance(boost_tokens, interference_tokens, base_target)


# ===== Spell damage facets (the weapon-rule tokens of the committed spell maps) =====

## Parse a spell's weapon-rule token list (["AP(1)", "Blast(3)", "Bane", …] — the committed
## spells_mechanics_<system>.json encoding) into the facet knobs P2 consumes. Unknown tokens are
## ignored (conservative: the spell still deals its base hits, the exotic facet adds nothing).
##   ap / blast / deadly     — rated facets (AiShooting rating convention);
##   bane                    — defender re-rolls unmodified Defense 6s (Bane, and the army-book Lacerate
##                             with the same re-roll; only Bane also bypasses Regeneration — A1);
##   shred                   — +1 wound per unmodified Defense 1;
##   surge                   — +1 hit per 6 on the spell's trigger roll ("Roll as many dice as hits");
##   on6_ap                  — AP(+X) upgrade on trigger-roll 6s (Crack +2; Destructive below 73);
##   ap_vs_above_half        — Destructive's rules 3.6 AP(+1) against a defender still above half;
##   ignores_regen           — Bane / Disintegrate wounds bypass Regeneration (never Lacerate);
##   ap_vs_tough3/9, ap_vs_def3 — the conditional AP facets (Shatter / Tear / Disintegrate), resolved
##                             against the actual defender by effective_ap().
## Rules 3.6 (EPOCH_73_V36) renames/re-points Fracture, Puncture, Disintegrate and Shatter; below it
## the 3.5 readings stay in force. A rule fact (GF 3.6.1 p.2 AP(X), Bane, Blast(X), Deadly(X)): the
## rules core parses the tokens (`NmlCore.spell_facets`, `spell::spell_facets`).
static func spell_facets(weapon_rules: Array, rules_epoch: int) -> Dictionary:
	return AiEv.core.spell_facets(weapon_rules, rules_epoch)


## The effective AP of a spell against a CONCRETE defender: the flat AP plus the conditional facets
## (Shatter: +2 vs majority Tough(3)+; Tear: +4 vs Tough(9)+; Disintegrate: +2 vs Defense 2-3+),
## each per its official army-book condition. A rule fact (GF 3.6.1 p.2 AP(X)): the rules core
## answers it (`NmlCore.spell_effective_ap`, `spell::effective_ap`).
static func effective_ap(facets: Dictionary, def_ctx: Dictionary) -> int:
	return AiEv.core.spell_effective_ap(facets, def_ctx)


## The Bane window a spell's token list opens against THIS defender — the core's `bane_window`
## (spell.rs). `{"bane": bool, "from": int}`: `from` 6 is the base sixes-only leg; Decimate opens it
## against a defender above half, Obliterate against Tough(3)+, Reap against Shaken/Fatigued and
## Fragment against Defense 5+ (each at 5+). One implementation for the EV and the dice path: the
## rules core answers it (`NmlCore.spell_bane_window`; GF 3.6.1 p.2 Bane).
static func bane_window(facets: Dictionary, def_ctx: Dictionary) -> Dictionary:
	return AiEv.core.spell_bane_window(facets, def_ctx)


# ===== P2 — damage-spell expected wounds =====

## P2: expected wounds of a damage spell against `def_ctx` (`NmlCore.spell_ev_damage`, `spell_ev::spell_damage_ev`).
static func spell_damage_ev(hits: int, def_ctx: Dictionary, facets: Dictionary = {}) -> float:
	return AiEv.core.spell_ev_damage(hits, def_ctx, facets, AiActRecorder.rules_epoch)


# ===== P3 — buff/debuff EV delta =====

## P3: the expected-wounds DELTA a spell modifier/grant is worth on one side's attack: EV(with the
## effect) − EV(without), over the SAME AiEv chain the targeting/decision layer already uses. The
## parametrised buff/debuff building block of the wave-6 design:
##   effect.modifier.hit_mod  — ±N to hit rolls (folds into the profile_ev to-hit composition via
##                              the att ctx "spell_hit_mod" seam),
##   effect.modifier.def_mod  — ±N to defense rolls (a save target N better/worse, clamped [2,6]),
##   effect.grants_rule       — every grant whose flag is in PRICED_GRANT_FACETS (facets profile_ev already
##                              reads: Bane / Shred / Furious / Relentless / Rending / Surge /
##                              Indirect); scope-gated, and each worth exactly what the same facet
##                              is worth on a weapon that carries it natively,
##   anything else            — 0.0 (movement/range/morale/casting modifiers, defensive grants and
##                              the "<X> Boost" upgrade rules carry no EV in this chain — the honest
##                              boundary: none of them has a term in profile_ev to reuse).
## `ranged` picks the shoot_ev (at dist_in) vs melee_ev (charging) side; a scoped effect that does
## not apply to that side ("in melee" vs a shooting evaluation) is worth 0 by definition.
static func spell_modifier_delta(profiles: Array, att: Dictionary, def_ctx: Dictionary,
		effect: Dictionary, ranged: bool, dist_in: float, charging: bool = false) -> float:
	if profiles.is_empty():
		return 0.0
	var scope := str(effect.get("scope", ""))
	if (scope == "melee" and ranged) or (scope == "shooting" and not ranged) \
			or (scope == "charging" and not charging):
		return 0.0
	var att2 := att.duplicate()
	var def2 := def_ctx.duplicate()
	var profiles2: Array = profiles
	var modifier: Dictionary = effect.get("modifier", {})
	var grant := str(effect.get("grants_rule", ""))
	var changed := false
	if modifier.has("hit_mod"):
		att2["spell_hit_mod"] = int(att.get("spell_hit_mod", 0)) + int(modifier["hit_mod"])
		changed = true
	if modifier.has("def_mod"):
		# +1 to defense rolls = a save target one BETTER (lower), the shielded_defense arithmetic;
		# negative = worse. Clamped to [2,6] (natural 1 fails, natural 6 blocks).
		def2["defense"] = AiEv.core.combat_modified_hit_target(int(def_ctx.get("defense", 4)), int(modifier["def_mod"]))
		changed = true
	var flag := grant_facet(grant)
	if not flag.is_empty():
		profiles2 = []
		for p in profiles:
			var copy := (p as Dictionary).duplicate()
			copy[flag] = true
			profiles2.append(copy)
		changed = true
	if not changed:
		return 0.0
	return _side_ev(profiles2, att2, def2, ranged, dist_in, charging) \
		- _side_ev(profiles, att, def_ctx, ranged, dist_in, charging)


static func _side_ev(profiles: Array, att: Dictionary, def_ctx: Dictionary, ranged: bool,
		dist_in: float, charging: bool) -> float:
	if ranged:
		return AiEv.shoot_ev(profiles, att, def_ctx, dist_in)
	return AiEv.melee_ev(profiles, att, def_ctx, charging)


# ===== The official Solo v3.5.0 spell pick =====

## The official D3+X spell pick cycle (`NmlCore.spell_ev_official_pick_order`, `spell::official_pick_order`).
static func official_pick_order(list_size: int, d3: int, caster_x: int) -> Array:
	return AiEv.core.spell_ev_official_pick_order(list_size, d3, caster_x)


# ===== Token economy (deterministic heuristics — the officially-open boost/interference choice) =====

## Boost tokens worth spending on a cast (`NmlCore.spell_ev_plan_boost`, `spell_ev::plan_boost`).
static func plan_boost(effect_value: float, available: int, interference_tokens: int = 0,
		base_target: Variant = null, min_gain: float = TOKEN_VALUE_EPS) -> int:
	return AiEv.core.spell_ev_plan_boost(effect_value, available, interference_tokens, base_target, min_gain)


## The value plan_boost prices a chosen cast at (`NmlCore.spell_ev_boost_value_of`, `spell::boost_value_of`).
static func boost_value_of(effect_value: float) -> float:
	return AiEv.core.spell_ev_boost_value_of(effect_value)


## F4/NML-006 — the spell records (`main._solo_spell_rec` dictionaries) one role reads, asked of the rules core
## (`NmlCore.spell_mods_for`, `mods::table_matches`): attacker_own / vs_target (hit_mod), defense (def_mod), casting,
## morale, range, speed (advance_in/rush_in), grant / grant_vs (grants_rule), split by beneficiary and scope.
## `source` "spell": the read serves a spell hit, so melee- and shooting-scoped records stay out.
static func mods_for(records: Array, role: String, melee: bool, source: String = "") -> Array:
	return AiEv.core.spell_mods_for(records, role, melee, source)


## NML-987 — the attack-path profile flag the shooter-seam bridge may set for a granted rule ("" = not bridgeable;
## a scope suffix names the same rule), asked of the rules core (`NmlCore.spell_bridge_flag`, `mods::BRIDGE_FLAGS`).
static func bridge_flag_for(grant: String) -> String:
	return AiEv.core.spell_bridge_flag(grant)


## NML-987 (rules-must-log follow-up) — the SPELL name behind an attackers-side grant of `rule_name` on these records
## (first in placement order, case-insensitive), "" when none (`NmlCore.spell_grant_source`).
static func attacker_grant_source(records: Array, rule_name: String) -> String:
	return AiEv.core.spell_grant_source(records, rule_name)


## NML-987 — the rules a target's records hand whoever shoots at or charges it (beneficiary "attackers", a non-empty
## grants_rule), in placement order (`NmlCore.spell_grants_vs`).
static func attacker_grants_from_target(records: Array) -> PackedStringArray:
	return AiEv.core.spell_grants_vs(records)


## GH #325 — the spell-granted rules THIS attacker carries for its next attack: grants placed on the attacker and the
## target's `beneficiary: "attackers"` grants, scoped by `shooting`, as base names, deduped, in placement order
## (`NmlCore.spell_granted_rules`). The unit-level rules read it at their own sites (the bridge flags refuse these names).
static func granted_rules_of(attacker: GameUnit, target: GameUnit = null, shooting: bool = true) -> PackedStringArray:
	var own: Variant = attacker.unit_properties.get("spell_records", []) if attacker != null else []
	var vs: Variant = target.unit_properties.get("spell_records", []) if target != null and target != attacker else []
	return AiEv.core.spell_granted_rules(own, vs, shooting)


## Interference tokens the OTHER side should spend against an announced cast worth `effect_value`
## to it (the same marginal calculus, mirrored: spend while the P-reduction per token times the
## effect's value exceeds TOKEN_VALUE_EPS). `boost` is the caster side's already-committed boost (`NmlCore.spell_plan_interference`).
static func plan_interference(effect_value: float, available: int, boost: int = 0,
		base_target: Variant = null) -> int:
	return AiEv.core.spell_plan_interference(effect_value, available, boost, base_target)
