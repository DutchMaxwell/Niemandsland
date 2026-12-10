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

## The base cast roll target (v3.5.1 Caster(X): "Roll one die, on 4+ resolve the effect").
## Data-driven at the call sites via RulesRegistry ("Caster".cast_target); this is the fallback seam.
const CAST_BASE_TARGET: int = 4

## The boost/interference aura range in inches (v3.5.1: "Models within 18\" in line of sight of the
## caster's unit may spend any number of spell tokens ... to give the caster +1/-1 to the roll per
## token"). Fallback for RulesRegistry "Caster".aura_in.
const AURA_RANGE_IN: float = 18.0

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

## Probability of one specific d6 face (the on-6 facet expectation, mirrors AiEv.SIX_P).
const SIX_P := 1.0 / 6.0


## Grant name → the ATTACK-side profile facet AiEv.profile_ev already reads for it. This table adds
## NO valuation of its own: every entry names a facet with an existing consumer in the EV chain, so a
## granted rule is worth exactly what the same facet is worth when a weapon carries it natively.
##   bane       — defender re-rolls unmodified Defense 6s        (ai_ev.gd, block_chance)
##   shred      — +1 wound per unmodified Defense 1              (ai_ev.gd)
##   furious    — +1 hit per unmodified 6, melee AND charging     (ai_ev.gd "furious")
##   relentless — +1 hit per unmodified 6, shooting over 9"       (ai_ev.gd "relentless")
##   rending    — unmodified 6s to hit get AP(+4)                 (ai_ev.gd "rending" → on6_ap)
##   surge      — +1 hit per unmodified 6, unconditional          (ai_ev.gd "surge")
##   indirect   — the target's Cover does not apply to the volley (ai_ev.gd "indirect")
## MIRROR: tools/spells_mechanics_export.py EV_GRANT_BASES gates which spells reach this function at
## all (status "modeled"). The two lists must stay identical — a name here that is missing there is
## dead code, a name there that is missing here exports a mechanic worth a flat 0.
const GRANT_FACETS := {
	"Bane": "bane",
	"Shred": "shred",
	"Furious": "furious",
	"Relentless": "relentless",
	"Rending": "rending",
	"Surge": "surge",
	"Indirect": "indirect",
}


## The facet a granted rule name maps to, or "" when the EV chain cannot price it (honest 0).
## Accepts the data's scope suffixes ("Bane in Melee", "Indirect when Shooting") — the same rule.
## REFUSED on purpose:
##   "<X> Boost" — an UPGRADE rule (Primal Boost, Devout Boost, …). It only fires when the bearer
##                 ALREADY has its base rule, and its facets (surge_attack_low, surge_low) are read
##                 solely by the dice path in main.gd — AiEv.profile_ev has no term for them, so
##                 pricing one would mean inventing an extra-attack valuation, not reusing a facet.
##   "<X> Aura"  — grants the rule to OTHER units, not the target; a different effect entirely.
static func grant_facet(grant: String) -> String:
	var g := grant.strip_edges()
	if g.is_empty() or g.ends_with(" Boost") or g.ends_with(" Aura"):
		return ""
	for base in GRANT_FACETS:
		var b := str(base)
		if g == b or g.begins_with(b + " in ") or g.begins_with(b + " when "):
			return str(GRANT_FACETS[base])
	return ""


# ===== P1 — cast probability =====

## The cast roll target after boost/interference (v3.5.1: +1 per friendly token, -1 per enemy token,
## on a 4+ base). Bounded to [2, 6]: a natural 1 always fails and a natural 6 always succeeds
## (core p.1 "Modifiers"), so no amount of tokens makes a cast certain or hopeless.
static func cast_target(boost_tokens: int, interference_tokens: int, base_target: int = CAST_BASE_TARGET) -> int:
	return clampi(base_target - maxi(boost_tokens, 0) + maxi(interference_tokens, 0),
		AiCombatMath.BEST_HIT_TARGET, AiCombatMath.UNMODIFIED_SIX)


## P1: probability the cast roll succeeds given the tokens spent on both sides. Base 4+ = 0.5;
## +1 boost → 3+ = 2/3; -1 interference → 5+ = 1/3; clamp-bounded to [1/6, 5/6].
static func cast_success_chance(boost_tokens: int, interference_tokens: int, base_target: int = CAST_BASE_TARGET) -> float:
	return CoreActivation.rules_core().combat_success_chance(cast_target(boost_tokens, interference_tokens, base_target))


## MOR-15 (rules 3.6, EPOCH_73_V36) — a WEAPON-borne "Spell Amplifier" adds +1 to the bearer's
## OWN casting rolls. Weapon-only by the row's text: a unit's special_rules list never grants it.
## `AiShooting._has_rule` is the shared weapon-rule matcher (the Rust twin's `base_rule_name`).
static func spell_amplifier_mod(unit: GameUnit) -> int:
	if unit == null or AiActRecorder.rules_epoch < AiActRecorder.EPOCH_73_V36:
		return 0
	if unit.source_type != "opr" or not (unit.source_data is OPRApiClient.OPRUnit):
		return 0
	for w in (unit.source_data as OPRApiClient.OPRUnit).weapons:
		if AiShooting._has_rule(w, "Spell Amplifier"):
			return int(RulesRegistry.unit_param(unit, "Spell Amplifier", "casting_mod", 1))
	return 0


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
## the 3.5 readings stay in force.
static func spell_facets(weapon_rules: Array, rules_epoch: int) -> Dictionary:
	var f := {"ap": 0, "blast": 0, "deadly": 0, "bane": false, "shred": false, "surge": false,
		"on6_ap": 0, "ignores_regen": false, "ap_vs_tough3": 0, "ap_vs_tough9": 0, "ap_vs_def3": 0,
		"ap_vs_above_half": 0, "ap_vs_shaken": 0, "bane_above_half": false,
		"bane_tough3_low": 0, "bane_shaken_low": 0, "bane_def56_low": 0}
	var v36: bool = rules_epoch >= AiActRecorder.EPOCH_73_V36
	for r in weapon_rules:
		var s := str(r).strip_edges()
		var base := s.get_slice("(", 0).strip_edges()
		match base:
			"AP":
				f["ap"] = maxi(int(f["ap"]), _rating(s))
			"Blast":
				f["blast"] = _rating(s)
			"Deadly":
				f["deadly"] = _rating(s)
			"Bane":
				f["bane"] = true
				f["ignores_regen"] = true
			"Lacerate":
				f["bane"] = true
			"Shred":
				f["shred"] = true
			"Surge":
				f["surge"] = true
			"Crack":
				f["on6_ap"] = maxi(int(f["on6_ap"]), 2)
			"Destructive":
				if v36:
					var ap := _rating(s)
					f["ap_vs_above_half"] = maxi(int(f["ap_vs_above_half"]), ap if ap > 0 else 1)
				else:
					f["on6_ap"] = maxi(int(f["on6_ap"]), AiCombatMath.RENDING_AP_BONUS)
			"Hazardous":
				# "Gets AP(4), but this model's unit takes one wound on unmodified rolls of 1" — the
				# AP facet lands here; the self-wound side is the caller's trigger-roll business.
				f["ap"] = maxi(int(f["ap"]), 4)
			"Fracture":
				if v36:
					f["on6_ap"] = maxi(int(f["on6_ap"]), 2)
			"Puncture":
				if v36:
					f["ignores_regen"] = true
					f["ap_vs_def3"] = 2
			"Disintegrate":
				f["ignores_regen"] = true
				if v36:
					f["ap_vs_tough3"] = maxi(int(f["ap_vs_tough3"]), 2)
				else:
					f["ap_vs_def3"] = 2
			"Shatter":
				if v36:
					f["on6_ap"] = maxi(int(f["on6_ap"]), 3)
				else:
					f["ap_vs_tough3"] = 2
			"Tear":
				f["ap_vs_tough9"] = 4
			# Rules 3.6 (EPOCH_73_V36) — the nine spell tokens of the new weapon family.
			# Five are priced below; the four no-ops stay explicit:
			#   Pierce / Smash — over_half_range needs a cast distance (the EV has none)
			#   Demolish       — near_terrain is unknown here; the EV already ignores Cover
			#   Scourge        — phantom wounds feed the morale trigger / melee tally, never damage
			"Pierce", "Smash":
				pass
			"Demolish":
				pass
			"Scourge":
				pass
			"Purge":
				if v36:
					f["ap_vs_shaken"] = 2
			"Decimate":
				if v36:
					f["bane_above_half"] = true
			"Obliterate":
				if v36:
					f["bane_tough3_low"] = 5
					f["ignores_regen"] = true
			"Reap":
				if v36:
					f["bane_shaken_low"] = 5
			"Fragment":
				if v36:
					f["bane_def56_low"] = 5
			_:
				pass   # unknown facet: conservative no-op (base hits still count)
	return f


static func _rating(rule: String) -> int:
	var open := rule.find("(")
	var close := rule.find(")")
	if open < 0 or close <= open:
		return 0
	return maxi(int(rule.substr(open + 1, close - open - 1).replace("+", "")), 0)


## The effective AP of a spell against a CONCRETE defender: the flat AP plus the conditional facets
## (Shatter: +2 vs majority Tough(3)+; Tear: +4 vs Tough(9)+; Disintegrate: +2 vs Defense 2-3+),
## each per its official army-book condition.
static func effective_ap(facets: Dictionary, def_ctx: Dictionary) -> int:
	var ap := int(facets.get("ap", 0))
	var tough := maxi(int(def_ctx.get("tough", 1)), 1)
	if int(facets.get("ap_vs_tough3", 0)) > 0 and tough >= 3:
		ap += int(facets["ap_vs_tough3"])
	if int(facets.get("ap_vs_tough9", 0)) > 0 and tough >= 9:
		ap += int(facets["ap_vs_tough9"])
	if int(facets.get("ap_vs_def3", 0)) > 0 and int(def_ctx.get("defense", 4)) <= 3:
		ap += int(facets["ap_vs_def3"])
	if bool(def_ctx.get("above_half_strength", false)):
		ap += int(facets.get("ap_vs_above_half", 0))
	if bool(def_ctx.get("shaken_or_fatigued", false)):
		ap += int(facets.get("ap_vs_shaken", 0))
	return ap


## The Bane window a spell's token list opens against THIS defender — the core's `bane_window`
## (spell.rs). `{"bane": bool, "from": int}`: `from` 6 is the base sixes-only leg; Decimate opens it
## against a defender above half, Obliterate against Tough(3)+, Reap against Shaken/Fatigued and
## Fragment against Defense 5+ (each at 5+). One implementation for the EV and the dice path.
static func bane_window(facets: Dictionary, def_ctx: Dictionary) -> Dictionary:
	var bane := bool(facets.get("bane", false))
	var from := 6
	if bool(facets.get("bane_above_half", false)) and bool(def_ctx.get("above_half_strength", false)):
		bane = true
	if int(facets.get("bane_tough3_low", 0)) > 1 and maxi(int(def_ctx.get("tough", 1)), 1) >= 3:
		bane = true
		from = mini(from, int(facets["bane_tough3_low"]))
	if int(facets.get("bane_shaken_low", 0)) > 1 and bool(def_ctx.get("shaken_or_fatigued", false)):
		bane = true
		from = mini(from, int(facets["bane_shaken_low"]))
	if int(facets.get("bane_def56_low", 0)) > 1 and int(def_ctx.get("defense", 4)) >= 5:
		bane = true
		from = mini(from, int(facets["bane_def56_low"]))
	return {"bane": bane, "from": from}


# ===== P2 — damage-spell expected wounds =====

## P2: expected wounds of a damage spell against `def_ctx` (an AiEv.ctx_for context). Spells deal a
## FIXED hit count — there is no to-hit roll, so the attacks × P(hit) step of profile_ev does not
## exist here. Two hard save-side deviations from shooting (the wave-6 design §3.1):
##   • Shielded does NOT apply ("+1 to defense rolls against hits that are not from spells" —
##     army-book rule text), and
##   • Cover does NOT apply (GF v3.5.1 p.11 grants it "against shooting"; a spell is not shooting).
## So the save rolls against the RAW (Armor-adjusted) Defense of the context. Everything after the
## hit count reuses the shooting math: Blast ×min(X, models), the on-6 trigger-roll facets as an
## expected AP-upgraded sub-batch (the spell text adds "Roll as many dice as hits …"), Bane re-rolls
## via AiEv.block_chance, Deadly's Tough cap, Shred's +hits/6, and the Regeneration family.
static func spell_damage_ev(hits: int, def_ctx: Dictionary, facets: Dictionary = {}) -> float:
	if hits <= 0:
		return 0.0
	var h := float(hits)
	# Trigger-roll facets (one die per base hit): Surge adds a hit per 6; Crack/Destructive upgrade
	# the AP of the 6s' hits. Expectation: hits/6 each.
	if bool(facets.get("surge", false)):
		h += float(hits) * SIX_P
	var six_hits: float = float(hits) * SIX_P if int(facets.get("on6_ap", 0)) > 0 else 0.0
	# Blast (GF v3.5.1: each hit ×min(X, models), "after resolving other special rules").
	var blast := int(facets.get("blast", 0))
	if blast > 1:
		h *= float(clampi(blast, 1, maxi(int(def_ctx.get("models", 1)), 1)))
	six_hits = minf(six_hits, h)
	# Saves at the RAW Defense — no Shielded, no Cover (see above).
	var defense := int(def_ctx.get("defense", 4))
	var window := bane_window(facets, def_ctx)
	var bane := bool(window.get("bane", false))
	var bane_from := int(window.get("from", 6))
	var ap := effective_ap(facets, def_ctx)
	var unsaved := (h - six_hits) * (1.0 - AiEv.block_chance_from(defense, ap, bane, bane_from)) \
		+ six_hits * (1.0 - AiEv.block_chance_from(defense, ap + int(facets.get("on6_ap", 0)), bane, bane_from))
	# Deadly (Tough-capped multiply — one model takes them all, so Tough bounds it).
	var deadly := int(facets.get("deadly", 0))
	var deadly_cap := maxi(int(def_ctx.get("tough", 1)), 1)
	var deadly_unsaved := unsaved   # A4: the raw unsaved count, before ×X
	if deadly > 0:
		unsaved *= float(AiCombatMath.deadly_multiplier(deadly, deadly_cap))
	# Shred: +1 wound per unmodified Defense 1 among the save dice (one per hit) — expected +h/6.
	if bool(facets.get("shred", false)):
		unsaved += h * SIX_P
	# Regeneration family, unless the facets bypass it (Bane / Disintegrate — never Lacerate, A1: its `bane`
	# facet is the Defense-6 re-roll alone). Both fixes read the core's frozen gate (spell.rs): below
	# EPOCH_72_PLAYTEST_RULES Lacerate's `bane` still bypasses and the cap comes before the roll.
	var playtest := AiActRecorder.rules_epoch >= AiActRecorder.EPOCH_72_PLAYTEST_RULES
	if bool(def_ctx.get("regeneration", false)) and not (bool(facets.get("ignores_regen", false)) or (bool(facets.get("bane", false)) and not playtest)):
		var keep: float = 1.0 - CoreActivation.rules_core().combat_success_chance(int(def_ctx.get("regen_target_spell", def_ctx.get("regen_target", AiEv.REGENERATION_TARGET))))
		unsaved *= keep
		# A4 (maintainer ruling 29.10.2026), as AiEv.profile_ev: all X wounds are rolled before the cap.
		if deadly > deadly_cap and playtest:
			unsaved += deadly_unsaved * (AiCombatMath.deadly_regen_dealt(deadly, deadly_cap, keep) - float(deadly_cap) * keep)
	return unsaved


# ===== P3 — buff/debuff EV delta =====

## P3: the expected-wounds DELTA a spell modifier/grant is worth on one side's attack: EV(with the
## effect) − EV(without), over the SAME AiEv chain the targeting/decision layer already uses. The
## parametrised buff/debuff building block of the wave-6 design:
##   effect.modifier.hit_mod  — ±N to hit rolls (folds into the profile_ev to-hit composition via
##                              the att ctx "spell_hit_mod" seam),
##   effect.modifier.def_mod  — ±N to defense rolls (a save target N better/worse, clamped [2,6]),
##   effect.grants_rule       — every name in GRANT_FACETS (the profile facets profile_ev already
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
		def2["defense"] = clampi(int(def_ctx.get("defense", 4)) - int(modifier["def_mod"]),
			AiCombatMath.BEST_HIT_TARGET, AiCombatMath.UNMODIFIED_SIX)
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

## The exact official selection cycle: the D3+X roll indexes the faction's BOOK-ORDERED spell list
## (1-based, wrapped), and the AI then cycles forward through the list until a valid spell is found.
## Returns the 0-based candidate order to probe; empty for an empty list. Deterministic given the
## rolled D3 (the caller rolls it — seeded RNG in self-play, so a match replays identically).
static func official_pick_order(list_size: int, d3: int, caster_x: int) -> Array:
	if list_size <= 0:
		return []
	var start: int = (clampi(d3, 1, 3) + maxi(caster_x, 0) - 1) % list_size
	var order: Array = []
	for i in range(list_size):
		order.append((start + i) % list_size)
	return order


# ===== Token economy (deterministic heuristics — the officially-open boost/interference choice) =====

## Boost tokens worth spending on a cast worth `effect_value` expected wounds, with `available`
## helper tokens in 18" LoS: spend while the NEXT token's marginal EV — [P(boost+1) − P(boost)] ×
## effect_value — exceeds the opportunity-cost floor (TOKEN_VALUE_EPS per token, the documented
## wave-6 convention). The [2,6] clamp naturally stops the spend once the roll can't improve.
##
## COIN-FLIP CLAUSE: while the cast is still at or below COIN_FLIP_P, the floor drops to zero and
## ANY positive marginal gain buys the token. The floor prices a HELD token against the cast it
## would boost LATER — but a later cast starts on the same unboosted 4+, so a token held to lift a
## future coin flip cannot be worth more than the same token lifting THIS coin flip. Keeping the
## floor there made the AI re-roll 50/50 casts with payable tokens in hand (the D5 audit finding);
## above the coin flip the token is genuinely optional again and the floor applies as before.
static func plan_boost(effect_value: float, available: int, interference_tokens: int = 0,
		base_target: int = CAST_BASE_TARGET, min_gain: float = TOKEN_VALUE_EPS) -> int:
	var boost := 0
	while boost < available:
		var p_now := cast_success_chance(boost, interference_tokens, base_target)
		var gain := (cast_success_chance(boost + 1, interference_tokens, base_target)
			- p_now) * maxf(effect_value, 0.0)
		var floor_now: float = 0.0 if p_now <= COIN_FLIP_P else min_gain
		if gain <= floor_now:
			break
		boost += 1
	return boost


## The value plan_boost should price a chosen cast at: its computed EV, or — when this chain could
## not price the effect at all — the unpriced stand-in above. Pure, so the policy is testable.
static func boost_value_of(effect_value: float) -> float:
	return effect_value if effect_value > 0.0 else UNPRICED_EFFECT_VALUE


## F4/NML-006 — pure once-mod filtering for the DICE path (mirrors the exporter's encoding, tested):
## records = [{spell, hit_mod, def_mod, casting_mod, morale_mod, range_in, advance_in, rush_in,
## grants_rule, scope, beneficiary, duration}]. role selects the reading:
##   "attacker_own" : the token BEARER attacks — its own hit_mod (beneficiary != "attackers")
##   "vs_target"    : units attacking the BEARER — hit_mod with beneficiary == "attackers"
##   "defense"      : the bearer defends — def_mod (no attackers-def encoding exists in the data)
##   "casting"      : the bearer casts — casting_mod ("-3 to casting rolls" shifts the roll target)
##   "morale"       : the bearer takes a morale test — morale_mod
##   "range"        : the bearer shoots — range_in (shooting-scoped in the data; call with melee=false)
##   "speed"        : the bearer moves — advance_in/rush_in (feeds the props stamp, NML-006)
##   "grant"        : records granting the BEARER a special rule (grants_rule non-empty, beneficiary != "attackers"; the overlay reader)
##   "grant_vs"     : records granting a rule to units attacking the BEARER (beneficiary == "attackers"; the Marks' readers)
## melee filters scope ("melee"/"shooting"/"attacking"/""); "charging" is never applied here (v1).
## `source` (NML-104) names the hit source the read serves. A token's modifier carries no clause of
## its own ("+1 to defense rolls"), so it counts against spell damage too — but a token whose text
## DOES scope itself to an attack ("in melee", "against shooting") stays out of a spell's save step,
## because a spell hit is neither. The attack paths pass "" and keep the melee/shooting filtering.
static func mods_for(records: Array, role: String, melee: bool, source: String = "") -> Array:
	var out: Array = []
	for r in records:
		var rd := r as Dictionary
		var scope := str(rd.get("scope", ""))
		if scope == "charging":
			continue
		if source == AiCombatMath.HIT_SOURCE_SPELL:
			if scope == AiCombatMath.HIT_SOURCE_MELEE or scope == AiCombatMath.HIT_SOURCE_SHOOTING:
				continue
		elif (scope == "melee" and not melee) or (scope == "shooting" and melee):
			continue
		var attackers := str(rd.get("beneficiary", "")) == "attackers"
		match role:
			"attacker_own":
				if not attackers and int(rd.get("hit_mod", 0)) != 0:
					out.append(rd)
			"vs_target":
				if attackers and int(rd.get("hit_mod", 0)) != 0:
					out.append(rd)
			"defense":
				if not attackers and int(rd.get("def_mod", 0)) != 0:
					out.append(rd)
			"casting":
				if int(rd.get("casting_mod", 0)) != 0:
					out.append(rd)
			"morale":
				if int(rd.get("morale_mod", 0)) != 0:
					out.append(rd)
			"range":
				if int(rd.get("range_in", 0)) != 0:
					out.append(rd)
			"speed":
				if int(rd.get("advance_in", 0)) != 0 or int(rd.get("rush_in", 0)) != 0:
					out.append(rd)
			"grant":
				if not attackers and not str(rd.get("grants_rule", "")).is_empty():
					out.append(rd)
			"grant_vs":
				if attackers and not str(rd.get("grants_rule", "")).is_empty():
					out.append(rd)
	return out


## NML-987 — grant name → the attack-path PROFILE FLAG the shooter-seam bridge may set for it.
## Only rules whose flag is actually read after target commitment belong here (relentless/furious/
## rending/surge in the extra-hits pass, bane/shred in the save-wound path, unstoppable in the
## negative-modifier clamp — all read from the per-volley profile in main.gd). REFUSED on purpose:
##   Quick Shot / Slayer / Rapid Charge / Unwieldy / Piercing Fighter / Unpredictable * — unit-level
##     rules with their own read paths; a flag would silently do nothing.
##   Indirect — BRIDGED since the Indirect-Mark consumer (wave 6): the mark's once-record persists
##     on the marked enemy after the pick, so the volley's target-committed bridge is no chicken-egg;
##     the targeting-time gates read it target-aware instead (main.gd _solo_target_grants_indirect /
##     SoloController.grants_indirect_to_attackers).
## Scope suffixes ("Bane in Melee", "X when Shooting") name the same rule and map identically —
## the flag's own reader gates melee/shooting anyway.
const BRIDGE_FLAGS := {
	"Relentless": "relentless", "Furious": "furious", "Rending": "rending",
	"Surge": "surge", "Bane": "bane", "Shred": "shred", "Unstoppable": "unstoppable",
	"Indirect": "indirect",
}


## The profile flag the shooter-seam bridge may set for a granted rule ("" = not bridgeable).
static func bridge_flag_for(grant: String) -> String:
	var g := grant.strip_edges()
	if g.is_empty():
		return ""
	for base in BRIDGE_FLAGS:
		var b := str(base)
		if g == b or g.begins_with(b + " in ") or g.begins_with(b + " when "):
			return str(BRIDGE_FLAGS[base])
	return ""


## NML-987 (rules-must-log follow-up) — the SPELL name that granted a given rule to attackers on
## this target (first match in placement order, case-insensitive on the rule side to survive
## "Relentless"/"relentless" callers). Empty string if the target does not grant the rule that
## way — the caller then omits the origin tag and logs the plain Relentless line as before.
static func attacker_grant_source(records: Array, rule_name: String) -> String:
	if rule_name.is_empty():
		return ""
	var needle := rule_name.to_lower()
	for rd in records:
		if typeof(rd) != TYPE_DICTIONARY:
			continue
		if str(rd.get("beneficiary", "")) != "attackers":
			continue
		if str(rd.get("grants_rule", "")).to_lower() == needle:
			return str(rd.get("spell", ""))
	return ""


## NML-987 — the granted rule names a target's spell-mod records hand to whoever shoots at (or
## charges into) that target, i.e. only records with `beneficiary == "attackers"` and a non-empty
## `grants_rule`. Order-preserving so the caller can log them in the sequence they were placed.
static func attacker_grants_from_target(records: Array) -> PackedStringArray:
	var out := PackedStringArray()
	for rd in records:
		if typeof(rd) != TYPE_DICTIONARY:
			continue
		if str(rd.get("beneficiary", "")) != "attackers":
			continue
		var rule := str(rd.get("grants_rule", ""))
		if rule.is_empty():
			continue
		out.append(rule)
	return out


## GH #325 — the spell-granted rules THIS attacker carries for its next attack, from the two
## stores the #313 record shape lives in (unit_properties["spell_records"], the NML-949 mirror):
##   own store    — grants placed ON the attacker (friendly utility buffs, beneficiary "")
##   target store — the bearer's `beneficiary: "attackers"` grants: everyone attacking THAT unit
##                  gains the rule (Combat Ecstasy → Quick Shot, Veil of Madness → Slayer, …).
## `shooting` scopes the read the way mods_for does ("melee"-scoped grants stay out of shooting
## reads and vice versa). Base names (rating and " in "/" when " scope suffixes stripped),
## deduped, placement order. This is the query the unit-level rules read at their OWN sites —
## the flag bridge stays refusing these names (BRIDGE_FLAGS / spell_foresight_relentless_test),
## because a profile flag would silently do nothing where a unit-level read is the truth.
static func granted_rules_of(attacker: GameUnit, target: GameUnit = null, shooting: bool = true) -> PackedStringArray:
	var out := PackedStringArray()
	if attacker != null:
		_granted_rules_into(out, attacker.unit_properties.get("spell_records", []), shooting, false)
	if target != null and target != attacker:
		_granted_rules_into(out, target.unit_properties.get("spell_records", []), shooting, true)
	return out


static func _granted_rules_into(out: PackedStringArray, records: Variant, shooting: bool, attackers_side: bool) -> void:
	if records == null or typeof(records) != TYPE_ARRAY:
		return
	for rd in records:
		if typeof(rd) != TYPE_DICTIONARY:
			continue
		var rec := rd as Dictionary
		# attackers_side selects the reading, mirroring attacker_grants_from_target: an
		# attackers-side record on the BEARER's own read must not self-benefit the bearer.
		if (str(rec.get("beneficiary", "")) == "attackers") != attackers_side:
			continue
		var scope := str(rec.get("scope", ""))
		if (scope == "shooting" and not shooting) or (scope == "melee" and shooting):
			continue
		var base := RulesRegistry.base_rule_name(str(rec.get("grants_rule", "")))
		# "Bane in Melee" / "Indirect when Shooting" name the SAME rule — strip like bridge_flag_for.
		var cut := base.find(" when ")
		if cut < 0:
			cut = base.find(" in ")
		if cut >= 0:
			base = base.substr(0, cut)
		if not base.is_empty() and not out.has(base):
			out.append(base)


## Interference tokens the OTHER side should spend against an announced cast worth `effect_value`
## to it (the same marginal calculus, mirrored: spend while the P-reduction per token times the
## effect's value exceeds the floor). `boost` is the caster side's already-committed boost.
static func plan_interference(effect_value: float, available: int, boost: int = 0,
		base_target: int = CAST_BASE_TARGET, min_gain: float = TOKEN_VALUE_EPS) -> int:
	var inter := 0
	while inter < available:
		var gain := (cast_success_chance(boost, inter, base_target)
			- cast_success_chance(boost, inter + 1, base_target)) * maxf(effect_value, 0.0)
		if gain <= min_gain:
			break
		inter += 1
	return inter
