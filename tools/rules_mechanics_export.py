#!/usr/bin/env python3
"""Export DERIVED, text-free special-rule mechanics maps for the solo AI.

Reads the maintainer's LOCAL rules registry (one JSON per (game system, faction)
book plus a per-system core file — see docs/RULES_REGISTRY.md in the registry
package) and emits one committed mechanics map per game system:

    assets/solo/rules_mechanics_<system>.json

The maps carry ONLY our own mechanic encoding — rule NAMES, the primitive that
automates each rule, and our numeric parameter knobs (verified against the
official rulebook PDFs). **No official rule text, description, or citation body
is ever copied into the output** (the registry data is OPR's IP and stays
local); a hygiene guard below refuses to write otherwise.

Lookup contract (mirrored by scripts/solo/rules_registry.gd): a rule is ALWAYS
resolved by (game_system, faction, name) with a fallback to
(game_system, "common", name) — never by name alone across systems, because
154 of 383 cross-system rule names diverge (skirmish/variant rewrites).

Usage:
    python3 tools/rules_mechanics_export.py                 # registry from $RULES_REGISTRY
    python3 tools/rules_mechanics_export.py --registry PATH # explicit registry
    python3 tools/rules_mechanics_export.py --check         # verify outputs are current
"""

from __future__ import annotations

import argparse
import glob
import json
import os
import sys

SYSTEMS = ["gf", "gff", "aof", "aofs", "aofr"]

# Keys that may appear in an emitted rule entry. Anything else is a bug (and a
# potential text leak), so the hygiene guard hard-fails on it.
ALLOWED_ENTRY_KEYS = {"primitive", "params", "rated", "book_version", "since_epoch", "next"}
# A row's later edition (`"next"`: the params a changed army-book text reads from its own `since_epoch`).
ALLOWED_NEXT_KEYS = {"primitive", "params", "book_version", "since_epoch", "next"}

# Registry keys whose VALUES must never reach the output (rule bodies / notes).
FORBIDDEN_SOURCE_KEYS = {"official_text", "text", "description", "reason", "note", "citation", "_license", "_note"}

# Longest legitimate short-slug param value ("shooting_melee" etc.). A hygiene
# ceiling — real rule texts are sentences and blow way past this.
MAX_PARAM_STRING = 24
# Params that hold a rule NAME (never prose): exempt from the length guard only - a rule name may run past 24 characters
# ("Enhanced Angelic Blessing", an aura's "Ignores Cover when Shooting"); the ". " sentence check still applies to them.
RULE_NAME_PARAMS = {"grants_rule", "grants"}

# --- Our own primitive parameter encoding (NOT rule text) -------------------
# One block per primitive: the numeric/boolean knobs the game-side helpers
# consume. Values verified against the official GF/AoF Advanced Rules v3.5.1
# rulebook PDFs (and, for army-book rules, the fielded army data); they mirror
# the constants the wave-1..4 primitives shipped with (AiCombatMath).
PRIMITIVE_PARAMS = {
    "AP": {"rating": "X"},
    "Tough": {"rating": "X"},
    "Deadly": {"rating": "X", "tough_capped": True},
    "Blast": {"rating": "X", "ignores_cover": True},
    "Impact": {"rating": "X", "hit_target": 2},
    "Fear": {"rating": "X"},
    "Relentless": {"bonus_hits_per_six": 1, "over_in": 9.0},
    "Surge": {"bonus_hits_per_six": 1},
    "Furious": {"bonus_hits_per_six": 1, "charge_only": True},
    "Rending": {"ap_bonus": 4, "bypass_regen": True},
    "Bane": {"reroll_save_sixes": True, "bypass_regen": True},
    "Lacerate": {"bypass_regen": True},
    "Thrust": {"hit_bonus": 1, "ap_bonus": 1, "charge_only": True},
    "Reliable": {"quality": 2},
    "Fearless": {"recover_target": 4},
    "Stealth": {"hit_penalty": 1, "over_in": 9.0},
    "Evasive": {"hit_penalty": 1},
    "Shielded": {"defense_bonus": 1},
    "Artillery": {"shooter_hit_bonus": 1, "target_hit_penalty": 2, "target_hit_penalty_v36": 1, "target_over_in": 12.0, "over_in": 9.0, "shooter_over_in": 12.0, "shooter_requires_hold": True, "hold_only": True},
    "Immobile": {"hold_only": True},
    "Regeneration": {"ignore_target": 5},
    # Reanimation (army-book): one die per missing model/wound at activation, each 5+ restores one.
    "Reanimation": {"restore_target": 5, "coherency_required": True},
    "Self-Repair": {"ignore_target": 6, "all_models": True},
    # Resistance (AoF/GF army-book rule — official Army Forge text: "When a unit where all
    # models have this rule takes wounds, roll one die for each. On a 6+ it is ignored. If the
    # wounds were from a spell, then they are ignored on a 2+ instead."): the Regeneration family
    # with a second, far more generous threshold against spell wounds.
    "Resistance": {"ignore_target": 6, "ignore_target_spell": 2, "all_models": True},
    "Counter": {"strikes_first": True, "impact_reduction_per_model": 1},
    "Fast": {"advance_mod": 2, "rush_mod": 4},
    "Slow": {"advance_mod": -2, "rush_mod": -4},
    # Rapid Rush (army-book rule): "+6\" when using Rush actions" — Rush only.
    "Rapid Rush": {"rush_mod": 6, "charge_mod": 0},
    "Battleborn": {"recover_target": 4},
    # Steadfast (quick-win batch): official text byte-identical to Battleborn — the round-start
    # Shaken recovery on a 4+ (shared _solo_battleborn_recovery seam, registry-tuned target).
    "Steadfast": {"recover_target": 4},
    # No Retreat (quick-win batch): a failed morale test causing Shaken/Rout counts as passed;
    # then one die per wound-to-fully-destroy, each 1-3 = one self-wound that bypasses regen.
    "No Retreat": {"self_wound_max": 3, "bypass_regen": True},
    # Guarded (quick-win batch): shot or charged from over 9" away -> +1 to defense rolls.
    "Guarded": {"defense_bonus": 1, "over_in": 9.0},
    # Shrouding family (denial primitives): enemies trying to shoot (-6" range) or charge
    # (-3" movement) get their reach reduced, never below the 6" floor. The "X Aura" forms are
    # expanded at import (aura wave), so only the base rules carry the mechanics.
    "Ranged Shrouding": {"range_penalty_in": 6.0, "floor_in": 6.0},
    "Melee Shrouding": {"move_penalty_in": 3.0, "floor_in": 6.0},
    # Data-lag closures (code shipped in earlier waves, the maps only now say so):
    # Versatile Attack: over-9" shoot/charge, pick AP(+1) or +1-to-hit (EV chooser for the AI,
    # the Bug-13 dialog for the human). Infiltrate: counts as Ambush, 3" arrival radius (Bug 26).
    "Versatile Attack": {"ap_bonus": 1, "hit_bonus": 1, "over_in": 9.0, "pick_one": True},
    "Infiltrate": {"counts_as": "Ambush", "min_enemy_dist_in": 3.0},
    # Grill round 2, cut A (2026-07-18): Unpredictable = the generic "when attacking" form of the
    # wave-4 melee-only Unpredictable Fighter (one die: 1-3 -> AP(+1), 4-6 -> +1 to hit).
    "Unpredictable": {"ap_bonus": 1, "hit_bonus": 1, "low_roll_max": 3},
    # Ravage(X): on the bearer's melee turn, X dice per alive model — each 6+ one DIRECT wound
    # (no hit roll, no save; Regeneration applies, no ignore clause).
    "Ravage": {"rating": "X", "wound_target": 6, "no_save": True},
    # Quick Shot: "may shoot after using Rush actions" — the move-and-shoot band becomes Rush.
    "Quick Shot": {"shoot_after_rush": True},
    # Mend: once per activation, before attacking — heal D3 wounds on a friendly Tough model in 3".
    "Mend": {"heal_d3": True, "range_in": 3.0, "requires_tough": True},
    # Breath Attack: once per activation, before attacking — 2+ for 1 hit Blast(3)/AP(1) at 6"/LOS.
    "Breath Attack": {"trigger_target": 2, "range_in": 6.0, "blast": 3, "ap": 1},
    # Repel Ambushers (cut B): enemy Ambushers must arrive over 12" from this unit.
    "Repel Ambushers": {"min_dist_in": 12.0},
    # Movement trio (cut C, EV-scored via the position machinery — grill decision):
    # Bounding: on activation, place all bearers within D3+1" (valued as a move-band bonus).
    "Bounding": {"place_d3_plus": 1},
    # Teleport: before attacking, place within 3" (Advance/Charge) or 6" (Rush).
    "Teleport": {"advance_bonus_in": 3.0, "rush_bonus_in": 6.0},
    # Hit & Run: once per round, up to 3" after shooting or being in melee.
    "Hit & Run": {"move_in": 3.0, "per_round": True},
    # Wahl-effect wave: Versatile Reach picks +4" shooting range OR +2" charge per activation
    # (AI: charge mode exactly when it unlocks the target's charge). Versatile Defense picks
    # +1 defense OR -1 enemy to-hit vs over-9" attacks; the automation consistently plays the
    # defense half (Guarded machinery; the hit half is a future EV switch — default_mode is data).
    "Versatile Reach": {"range_bonus_in": 4.0, "charge_bonus_in": 2.0, "pick_one": True},
    "Versatile Defense": {"defense_bonus": 1, "hit_penalty": 1, "over_in": 9.0, "default_mode": "def"},
    # Vanguard: after deploying, place the model within 9" — pushed toward the enemy side.
    "Vanguard": {"place_in": 9.0},
    # Move-mod band (autonomous wave 2026-07-19): name fallbacks in MovementRangeController,
    # descriptions parse them anyway — data closes the coverage honestly.
    "Quick": {"advance_mod": 2, "rush_mod": 2},
    "Rapid Advance": {"advance_mod": 4},
    "Swift": {"negates": "Slow"},
    # Unpredictable Shooter: the shooting-only half of the Unpredictable attack die.
    "Unpredictable Shooter": {"ap_bonus": 1, "hit_bonus": 1, "low_roll_max": 3},
    # --- Coverage wave 2026-07-23 (100%-Abdeckung): new primitives ---
    # Shot Modifier: flat attacker-side to-hit modifier when shooting (Good/Bad Shot), optional
    # over-9" gate (Targeting Visor) or terrain condition (Grounded Precision, all attacks).
    "Shot Modifier": {"hit_bonus": 1},
    # Second Wind (Inquisitorial Agent / Martial Prowess): once per game a full-carrier unit
    # activates a SECOND time in a round (fatigue cleared); army cap 1/3 of carriers per round.
    "Second Wind": {"uses_per_game": 1, "army_cap_fraction": 3},
    # Utility Buff: once per activation, before attacking — apply a once-mod (hit/casting/morale/
    # rule grant) to a target in range, or re-position a friendly Artillery model.
    "Utility Buff": {"range_in": 12.0, "once": True},
    # Mind Control: forced morale test on an enemy in 18"/LOS; failure -> up to 6" straight move.
    "Mind Control": {"range_in": 18.0, "move_in": 6.0, "needs_los": True},
    # Growth Markers: marker accrual (per_round or on_kill) with per-marker/per-two effects.
    "Growth Markers": {"max_markers": 4},
    # Piercing Tag: once per game, X markers on an enemy 24"/LOS; attackers spend for +AP.
    "Piercing Tag": {"rating": "X", "range_in": 24.0, "needs_los": True, "uses_per_game": 1},
    # Crossing Attack(X): move-through pick, X dice at 6+ -> direct wounds (no save).
    "Crossing Attack": {"rating": "X", "wound_target": 6},
    # Spell Conduit: friendly casters within range get +1 casting (position proxy approximated).
    "Spell Conduit": {"range_in": 12.0, "casting_mod": 1},
    # Transport(X): S1 mechanics shipped (capacity, embark/exit 6", destruction spill).
    "Transport": {"rating": "X"},
    # Storm Attack (chaos "Storm of X" family): once per game, before attacking — 3 dice, each 2+
    # one enemy unit within 12" takes 3 hits carrying the facet (surge/shred/bane/ap1).
    "Storm Attack": {"dice": 3, "trigger_target": 2, "range_in": 12.0, "hits": 3, "uses_per_game": 1},
    # Hit & Run halves: 3" step after shooting only / after melee only.
    "Hit & Run Shooter": {"move_in": 3.0, "per_round": True, "after": "shoot"},
    "Hit & Run Fighter": {"move_in": 3.0, "per_round": True, "after": "melee"},
    # Conditional-AP additions: Piercing Hunter (range-gated, no target property) and Slayer
    # (target Tough>=3 AND [over-9" shot OR charge] — the situational gate on top).
    "Piercing Hunter": {"ap_bonus": 1, "condition": "ranged_over", "over_in": 9.0},
    "Slayer": {"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3,
               "gate": "ranged_over_or_charge", "over_in": 9.0},
    # Heavy Impact(X): a second impact pool whose hits carry AP(1).
    "Heavy Impact": {"rating": "X", "ap": 1, "counts_as": "Impact"},
    "Retaliate": {"rating": "X", "hits_per_wound": "X"},
    "Re-Deployment": {"max_units": 2},
    "Strafing": {"move_through_attack": True, "weapon_only": True},
    "Destructive": {"ap_bonus": 4, "bypass_regen": False},
    "Royal Legion": {"range_bonus_in": 4, "charge_mod": 2},
    # --- Wave 5 ---
    "Shred": {"extra_wound_per_save_one": 1},
    "Indirect": {"moved_hit_penalty": 1, "ignores_cover": True, "ignores_los": True, "hold_and_shoot": True,
                 "los_needs_hold": True, "cover_needs_hold": True},
    "Limited": {"uses_per_game": 1},
    "Banner": {"morale_bonus": 1, "scope": "unit"},
    "Musician": {"move_bonus_in": 1, "scope": "unit"},
    "Sergeant": {"ap_bonus": 1, "model_level": True},
    # Rules 3.6 shared core rows (same encoding in every system's book).
    "Assault": {"melee_copy": True},
    "Brace": {"rating": "X"},
    "Parry": {"rating": "X"},
    "Spell Amplifier": {"casting_mod": 1},
    "Cumbersome": {},
    "Armor": {"rating": "X", "defense_value": "X", "best_of": True},
    # --- Wave-5 conditional-AP family (2026-07-18, grill "primitive families first") ---
    # Target-property AP rules: each its own primitive NAME but ALL read by the one generic
    # core conditional_ap_bonus_vs via {ap_bonus, condition, threshold, charge_only}.
    # condition: "vs_tough_ge" (target mostly Tough>=threshold) / "vs_armor" (target save<=threshold).
    "Shatter": {"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3},
    "Tear": {"ap_bonus": 4, "condition": "vs_tough_ge", "threshold": 9},
    "Melee Slayer": {"ap_bonus": 2, "condition": "vs_tough_ge", "threshold": 3, "charge_only": True},
    "Disintegrate": {"ap_bonus": 2, "condition": "vs_armor", "threshold": 3, "bypass_regen": True},
    # Piercing Assault (GF/AoF): "AP(+1) when charging" — the same conditional-AP reader, condition
    # "on_charge" (charge-gated, no target property). A reuse case, no new game code.
    "Piercing Assault": {"ap_bonus": 1, "condition": "on_charge"},
    # Crack (GF/AoF): "on unmodified 6 to hit, those hits get AP(+2)" — the Rending/Destructive on-6
    # machinery, but a per-weapon bonus (+2) instead of the fixed +4, and NO Regeneration bypass.
    "Crack": {"on6_ap": 2},
    # Melee Evasion: the melee-only Evasive ("-1 to hit rolls in melee when attacking this unit"). Same
    # hit_penalty as Evasive, but the shooting hit modifier ignores it (melee_only).
    "Melee Evasion": {"hit_penalty": 1, "melee_only": True},
    # Precise (army-book weapon rule): "+1 to hit when attacking" — a flat attacker-side to-hit bonus,
    # applied in one EV choke point (profile_ev) and one resolution choke point (_solo_hits).
    "Precise": {"hit_bonus": 1},
    # Fortified (defender): incoming hits count as AP(-1), to a min. of AP(0). Applied per-hit to the
    # final AP (the core's combat::fortified_ap) in profile_ev + _solo_save_batch.
    "Fortified": {"incoming_ap_reduction": 1},
    # --- Wave 6 (spellcasting) --- Caster(X) token economy, verified byte-identical
    # across all five systems in the official v3.5.1 rulebooks; held as per-system
    # DATA regardless, so a future skirmish errata stays a data change.
    "Caster": {"rating": "X", "token_cap": 6, "cast_target": 4, "aura_in": 18.0,
               "boost_per_token": 1},
    # --- AI plausibility wave 1 --- Aircraft (GF Advanced Rules v3.5.1 only — none of
    # AoF/AoFS/AoFR/GFF v3.5.1 field the rule, see SYSTEM_SCOPED_PRIMITIVES): mandatory
    # straight-line Advance-only move (+30" to the total move, at least 30" — the model may
    # not use a table edge to move less), ignores units/terrain while moving and stopping,
    # cannot seize or contest objectives, cannot be charged, and units targeting it get
    # -12" to their range. solo_move_in is the AI-section simplification (always 30").
    "Aircraft": {"advance_only": True, "straight_move": True, "move_add_in": 30.0,
                 "min_move_in": 30.0, "solo_move_in": 30.0, "cannot_seize": True,
                 "cannot_be_charged": True, "target_range_penalty_in": 12.0,
                 "ignores_obstacles": True},
}

# Per-(system, rule) parameter overrides — the SYSTEM-SCOPED divergences.
# GFF and AoFS (the skirmish-scale games) rewrite Banner/Musician to a
# "bearer + up to 2 friendly units picked before the game" scope; the full
# games grant the bearer's own unit. The picked-units facet is data here so
# the loader can surface it; the solo automation applies the bearer scope and
# flags the pick as manual (see docs/archive/SOLO_AI_RULES_COVERAGE.md).
SYSTEM_PARAM_OVERRIDES = {
    ("gff", "Banner"): {"morale_bonus": 1, "scope": "picked", "picked_units": 2},
    ("aofs", "Banner"): {"morale_bonus": 1, "scope": "picked", "picked_units": 2},
    ("gff", "Musician"): {"move_bonus_in": 1, "scope": "picked", "picked_units": 2},
    ("aofs", "Musician"): {"move_bonus_in": 1, "scope": "picked", "picked_units": 2},
}

# Wave-5 rule -> primitive mapping. The registry still marks these rules
# unautomated (its mechanic proposals mirror the PREVIOUS wave's game
# vocabulary); this table is the bridging seam until the registry sync tool
# re-runs with the wave-5 vocabulary. Names must match registry rule names.
WAVE5_PRIMITIVES = {
    "Shred": "Shred",
    "Assault": "Assault",
    "Brace": "Brace",
    "Parry": "Parry",
    "Spell Amplifier": "Spell Amplifier",
    "Cumbersome": "Cumbersome",
    "Unique Hero": "Hero",
    "Indirect": "Indirect",
    "Limited": "Limited",
    "Banner": "Banner",
    "Musician": "Musician",
    "Sergeant": "Sergeant",
    "Armor": "Armor",
    # Wave-5 coverage push (2026-07-17): Resistance -> Regeneration-family primitive with a
    # spell-wound threshold. First of the "primitive families first" batch (grill decision).
    "Resistance": "Resistance",
    # Wave-5 conditional-AP family (2026-07-18): target-property AP rules (see PRIMITIVE_PARAMS).
    "Shatter": "Shatter",
    "Tear": "Tear",
    "Melee Slayer": "Melee Slayer",
    "Disintegrate": "Disintegrate",
    "Piercing Assault": "Piercing Assault",
    "Crack": "Crack",
    "Melee Evasion": "Melee Evasion",
    "Precise": "Precise",
    # Ferocious (unit rule) = Surge on every weapon the unit uses (stamped in AiEv.stamp_sergeant).
    "Ferocious": "Surge",
    "Fortified": "Fortified",
    # Quick-win batch (2026-07-18): Rapid Rush = the Fast-family movement modifier (Rush only;
    # bands via MovementRangeController description parser + name fallback).
    "Rapid Rush": "Rapid Rush",
    "Steadfast": "Steadfast",
    "No Retreat": "No Retreat",
    "Guarded": "Guarded",
    "Ranged Shrouding": "Ranged Shrouding",
    "Melee Shrouding": "Melee Shrouding",
    "Versatile Attack": "Versatile Attack",
    "Infiltrate": "Infiltrate",
    "Unpredictable": "Unpredictable",
    "Ravage": "Ravage",
    "Quick Shot": "Quick Shot",
    "Mend": "Mend",
    "Breath Attack": "Breath Attack",
    "Repel Ambushers": "Repel Ambushers",
    "Bounding": "Bounding",
    "Teleport": "Teleport",
    "Hit & Run": "Hit & Run",
    "Versatile Reach": "Versatile Reach",
    "Versatile Defense": "Versatile Defense",
    "Vanguard": "Vanguard",
    "Quick": "Quick",
    "Rapid Advance": "Rapid Advance",
    "Swift": "Swift",
    "Unpredictable Shooter": "Unpredictable Shooter",
    "Hit & Run Shooter": "Hit & Run Shooter",
    "Hit & Run Fighter": "Hit & Run Fighter",
    "Piercing Hunter": "Piercing Hunter",
    "Slayer": "Slayer",
    "Heavy Impact": "Heavy Impact",
    # Wave 6: Caster(X) — automated by the spellcasting subsystem (AiSpell +
    # the spells_mechanics_<system>.json maps emitted by spells_mechanics_export.py).
    "Caster": "Caster",
    # Wave 7 (2026-07-22): Retaliate(X) — official text "When this model takes wounds in melee,
    # the attacker takes X hits per wound taken." Reactive melee damage, resolved through the
    # shared save batch after each strike phase.
    "Retaliate": "Retaliate",
    # Wave 7: Re-Deployment — official text "After all other units are deployed ... you may
    # remove up to two friendly units from the table and deploy them again." Solo automation:
    # at the game-start transition the AI re-places up to two carriers with CURRENT knowledge.
    "Re-Deployment": "Re-Deployment",
    # Wave 7: Strafing (weapon rule) — move-through attack, weapon excluded from normal volleys;
    # profile flag parsed from the weapon's own specialRules (AiShooting), trigger in main.
    "Strafing": "Strafing",
    # AI plausibility wave 1: Aircraft (system-scoped below — GF only).
    "Aircraft": "Aircraft",
    # 2026-07-31: Reanimation — on activation, roll one die per missing model/wound; each 5+ buys one
    # back (coherency-gated placement). Its carrier upgrade "Reanimation Aura" stays an aura-grant
    # entry: the import expands it onto the unit, which then answers to this primitive.
    "Reanimation": "Reanimation",
}

# Rules the registry still files as "planned" (mechanic documented, no resolver) whose resolver has
# SINCE shipped in the game. Without this bridge entry_for() would keep nulling the primitive and the
# rule would stay listed as manual work in the battle log's inventory. Same seam as WAVE5_PRIMITIVES:
# the registry sync tool clears these when it next re-runs.
SHIPPED_PLANNED = {
    "Reanimation",
    "Caster Group",
    "Spell Accumulator",
    # Ambush variants, wave 1 (2026-07-31). All three already carry mechanic.primitive "Ambush"
    # plus their own params in the registry ({beacon_in}, {arrive_from_round}, {re_reserve,
    # uses_per_game}) — only the "planned" status kept nulling them. The resolvers ship with this
    # wave (SoloController.beacon_reads_of / may_arrive_this_round / ambush_redeploy_withdraw).
    "Ambush Beacon",
    "Rapid Ambush",
    "Ambush Re-Deployment",
    # Wave 4 (2026-08-01). Both carry mechanic.primitive + their own params in the registry
    # ("Extended Buff Range" {relay_range_in, pick_range_in, requires_hero, excludes_spells,
    # hero_link_in} and "Coordinate" {range_in, no_chain}); only the "planned" status kept
    # nulling them. The resolvers ship with this wave (main._solo_utility_targets' relay waiver
    # and SoloController.coordinate_candidates / main._solo_try_coordinate_*).
    "Extended Buff Range",
    "Coordinate",
    # Wave 5 (2026-08-01). 73 occurrences across 21 books and all five systems — the largest single
    # open rule. The registry entry carries primitive "Pass Turn" (the alternation's new pass step;
    # Combat Hesitation, GF Advanced v3.5.1 p.41, is the dice-gated sister of the same primitive)
    # plus {uses_per_round, requires_opponent_surplus}; only the "planned" status kept nulling it.
    # Resolvers: SoloController.delayed_action_* / main._solo_pass_turn.
    "Delayed Action",
    # NML-938 Traversal wave (2026-08-03). Already carries mechanic.primitive "Phase Through" plus
    # {through_friendly, through_enemy, must_end_clear} in the registry; only the "planned" status
    # kept nulling it. Resolver ships with this wave (MovementPlanner phase-through pathing).
    "Traversal",
}

# Primitives that only exist in SOME systems' books: the bridging table above is
# name-keyed across systems, but a rule name in the shared Army Forge common set can
# be absent from a system's printed rulebook. Only the listed systems get the
# primitive; everywhere else the entry stays unautomated (primitive null), so the
# runtime gate (RulesRegistry.unit_rule_active) never fires cross-system.
SYSTEM_SCOPED_PRIMITIVES = {
    # Verified against the v3.5.1 Advanced Rules PDFs: the Aircraft special rule is
    # printed in GF only (no hit in AoF / AoFS / AoFR / GFF v3.5.1).
    "Aircraft": {"gf"},
}

# Skirmish rows the registry has no primitive for, copied from the mass-battle sibling's entry where the 3.6 army-book
# text of the skirmish faction reads the same (checked per faction, quoted in the PR that adds the row). Each row carries
# `since_epoch`: records stamped below it replay without it. (system, faction or "common", rule) -> (sibling, epoch).
SKIRMISH_SIBLING_ROWS = {
    ("gff", "common", "Precision Charge"): ("gf", 109),
    ("aofs", "common", "Precision Charge"): ("aof", 109),
    ("gff", "alien_hives", "Imprecise"): ("gf", 109),
    ("gff", "eternal_dynasty", "Imprecise"): ("gf", 109),
    ("gff", "goblin_reclaimers", "Imprecise"): ("gf", 109),
    ("gff", "robot_legions", "Imprecise"): ("gf", 109),
    ("aofs", "shadow_stalkers", "Imprecise"): ("aof", 109),
}


# The skirmish catalogue batch rows (epoch 111): [system, faction or "common" (the skirmish 3.6 folder), rule, sibling,
# epoch, placement (where the 3.6.1 books carry it: "unit" or "both" unit and weapon - read by the core's family test only),
# the sibling's folder (it may still be the pre-3.6 name the skirmish book renamed)], one per line, each
# a rule whose 3.6.1 skirmish text reads word for word like its sibling's (and like the 3.6.0 skirmish text where cached).
SKIRMISH_ROWS_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "rules_mechanics_skirmish_rows.json")


#: The army-book edition the batch rows were matched on (maintainer 28.11.: the game moves to 3.6.1).
SKIRMISH_ROWS_BOOK_VERSION = "3.6.1"


def skirmish_sibling_rows() -> dict:
    """(system, faction, rule) -> (sibling, epoch, book_version or None = the sibling entry's own, sibling faction or "common",
    params overlay)."""
    rows = {k: (sib, epoch, None, k[1], {}) for k, (sib, epoch) in SKIRMISH_SIBLING_ROWS.items()}
    if os.path.exists(SKIRMISH_ROWS_FILE):
        for s, faction, name, sib, epoch, _placement, sib_faction, *overlay in load_json(SKIRMISH_ROWS_FILE):
            rows.setdefault((s, faction, name), (sib, epoch, SKIRMISH_ROWS_BOOK_VERSION, sib_faction, overlay[0] if overlay else {}))
    return rows


def add_sibling_rows(system: str, common: dict, factions: dict, sibling_maps: dict) -> None:
    """SKIRMISH_SIBLING_ROWS: the sibling's entry plus `since_epoch`, where the registry left the skirmish row unautomated."""
    for (s, faction, name), (sib, epoch, book_version, sib_faction, overlay) in skirmish_sibling_rows().items():
        if s != system:
            continue
        sib_map = sibling_maps[sib]
        src = sib_map["common"] if "common" in (faction, sib_faction) else sib_map["factions"][sib_faction]
        entry = dict(src[name], since_epoch=epoch)
        if book_version:
            entry["book_version"] = book_version
        if overlay:   # the skirmish wording on top of the sibling's (an aura that picks: aura_expand / max_picks / ...)
            entry["params"] = {**(entry.get("params") or {}), **overlay}
            if isinstance(entry.get("next"), dict):   # a sibling with a later edition: its `next` reads the skirmish wording too
                entry["next"] = dict(entry["next"], params={**(entry["next"].get("params") or {}), **overlay})
        target = common if faction == "common" else factions.setdefault(faction, {})
        if not (target.get(name) or {}).get("primitive"):
            target[name] = entry


# Army-book edition 3.6.1: rules whose 3.6.1 text changed a param. Every row of that name in that system
# gets `"next"` = the row with these params merged, `book_version` 3.6.1 and `since_epoch` (acts EPOCH_110_EDITION_361);
# records below it keep the 3.6.0 read. Numbers only, read from the 3.6.1 books (the texts stay local).
EDITION_361_EPOCH = 110
EDITION_361_PARAMS = {
    # Fragment / Reap / Obliterate: the save re-roll window widens from 5-6 to 4-6; Fragment also from Defense 5+..6+ to 4+..6+.
    # `over_in` 0 = no distance condition (the texts name none; without the key the window read a 9" default, shots only).
    ("gf", "Fragment"): {"reroll_save_low": 4, "condition": "def_4_6", "over_in": 0},
    ("aof", "Fragment"): {"reroll_save_low": 4, "condition": "def_4_6", "over_in": 0},
    ("gf", "Reap"): {"reroll_save_low": 4},
    ("aof", "Reap"): {"reroll_save_low": 4},
    ("gf", "Obliterate"): {"reroll_save_low": 4, "over_in": 0},
    ("aof", "Obliterate"): {"reroll_save_low": 4, "over_in": 0},
    # The Stealth aliases: -1 to be hit while the unit has not activated and moved this round, at any range (was: shot /
    # charged from over 9"/6"). `unmoved` is read by the core's `Ctx::stealth_alias_unmoved`; `over_in` stays 9 only so the
    # always-on Enhanced form keeps winning the alias tie, as it did.
    ("gf", "Screened"): {"unmoved": True},
    ("aof", "Screened"): {"unmoved": True},
    ("gf", "Changebound"): {"unmoved": True},
    ("aof", "Changebound"): {"unmoved": True},
    ("gf", "Machine-Fog"): {"unmoved": True},
    ("aof", "Empyrean Spirit"): {"unmoved": True},
    # The Surge aliases: extra hits on unmodified 6s when the model shoots / charges the closest valid target (was: enemies
    # over 9"/6" away). `closest` is read by the core's `ShootProfile::surge_closest`.
    ("gf", "Brutal"): {"closest": True},
    ("aof", "Brutal"): {"closest": True},
    ("gf", "Devout"): {"closest": True},
    ("gf", "Ferocious"): {"closest": True},
    ("aof", "Ferocious"): {"closest": True},
    ("aof", "Lucky"): {"closest": True},
    # The Shred aliases: unmodified 1s to block take +1 wound when the model shoots / charges the closest valid target.
    ("gf", "Violent"): {"closest": True},
    ("aof", "Violent"): {"closest": True},
    ("gf", "Warbound"): {"closest": True},
    ("aof", "Warbound"): {"closest": True},
    ("gf", "Infected"): {"closest": True},
    ("aof", "Destroyer"): {"closest": True},
    # AP(+1) on its weapons when the model shoots / charges the closest valid target (was: enemies over 9"/6" away).
    ("gf", "Havocbound"): {"condition": "closest", "over_in": 0},
    ("aof", "Havocbound"): {"condition": "closest", "over_in": 0},
    ("gf", "Piercing Warrior"): {"condition": "closest", "over_in": 0},
    ("aof", "Piercing Warrior"): {"condition": "closest", "over_in": 0},
    # DAO Union / Sky-City Dwarves (hotfix notes): +1 to hit over 9" becomes extra hits on unmodified 6s when SHOOTING the
    # closest valid target - a Surge alias now (`_primitive` / `_replace`: the row's whole encoding changes).
    ("gf", "Targeting Visor"): {"_primitive": "Surge", "_replace": True, "bonus_hits_per_six": 1, "shooting_only": True, "closest": True},
    ("aof", "Buccaneer"): {"_primitive": "Surge", "_replace": True, "bonus_hits_per_six": 1, "shooting_only": True, "closest": True},
    ("gf", "Enhanced Targeting Visor"): {"_primitive": "Surge", "_replace": True, "upgrades": "Targeting Visor", "over_in": 0},
    ("aof", "Enhanced Buccaneer"): {"_primitive": "Surge", "_replace": True, "upgrades": "Buccaneer", "over_in": 0},
    # The Versatile pick (AP(+1) or +1 to hit) pays when shooting / charging the closest valid target (was: over 9"/6").
    ("gf", "Versatile Warrior"): {"closest": True},
    ("aof", "Versatile Warrior"): {"closest": True},
    ("gf", "Watchborn"): {"closest": True},
    ("aof", "Vinci Tech"): {"closest": True},
    # Warding / Knightborn / Angelic Blessing: the non-spell 6+ leg holds while the unit has not activated and moved this
    # round (was: shot / charged from over 9"/6"). `unmoved` is read by the core's `Ctx::regen_gate_unmoved`.
    ("gf", "Warding"): {"unmoved": True},
    ("aof", "Warding"): {"unmoved": True},
    ("gf", "Knightborn"): {"unmoved": True},
    ("aof", "Angelic Blessing"): {"unmoved": True},
    # Core rules 3.6.1 Immobile: "may not move or be moved" - Mind Control and pushes skip it (`UnitStatic::unmovable`).
    ("gf", "Immobile"): {"unmovable": True},
    ("aof", "Immobile"): {"unmovable": True},
    # The Shrouding family holds only while the unit has not activated and moved this round (3.6.0: unconditional); the
    # Enhanced forms read "always -4"/-2"" (3.6.0: -8"/-4"), so their next rows carry the base numbers and no `unmoved`.
    ("gf", "Ranged Shrouding"): {"unmoved": True},
    ("aof", "Ranged Shrouding"): {"unmoved": True},
    ("gf", "Melee Shrouding"): {"unmoved": True},
    ("aof", "Melee Shrouding"): {"unmoved": True},
    ("gf", "Shrouded"): {"unmoved": True},
    ("aof", "Shrouded"): {"unmoved": True},
    ("gf", "Shadowborn"): {"unmoved": True},
    ("aof", "Shadowborn"): {"unmoved": True},
    ("gf", "Darkborn"): {"unmoved": True},
    ("aof", "Wild Veil"): {"unmoved": True},
    ("gf", "Enhanced Darkborn"): {"range_penalty_in": 4, "melee_move_penalty_in": 2},
    ("gf", "Enhanced Shadowborn"): {"range_penalty_in": 4, "melee_move_penalty_in": 2},
    ("aof", "Enhanced Shadowborn"): {"range_penalty_in": 4, "melee_move_penalty_in": 2},
    ("aof", "Enhanced Wild Veil"): {"range_penalty_in": 4, "melee_move_penalty_in": 2},
    # Enhanced Hold the Line / Hive Bond: "always +1 to Morale Test rolls from <base>" - +1 always (the 3.5 Boost's +2 is gone);
    # the core's `Ctx::valiant_always` keeps the share on a moved unit.
    ("gf", "Enhanced Hold the Line"): {"morale_bonus": 1},
    ("aof", "Enhanced Hold the Line"): {"morale_bonus": 1},
    ("gf", "Enhanced Hive Bond"): {"morale_bonus": 1},
}

# Army-book edition 3.6.1: rows a 3.6.1 book carries that no catalogue row had (a dead name on a 3.6.1 import), added
# with `since_epoch` EDITION_361_EPOCH. Our own primitive encoding, numbers only.
_ENHANCED_BRUTAL = {"primitive": "Surge", "rated": False, "book_version": "3.6.1", "params": {"upgrades": "Brutal", "over_in": 0}}
_BRUTAL = {"primitive": "Surge", "rated": False, "book_version": "3.6.1", "params": {"bonus_hits_per_six": 1, "closest": True}}
EDITION_361_NEW_ROWS = {
    ("gf", "blessed_sisters", "Enhanced Brutal"): _ENHANCED_BRUTAL,
    ("gf", "orc_marauders", "Enhanced Brutal"): _ENHANCED_BRUTAL,
    ("aof", "halflings", "Enhanced Brutal"): _ENHANCED_BRUTAL,
    ("aof", "orcs", "Enhanced Brutal"): _ENHANCED_BRUTAL,
    ("gf", "dao_union", "Brutal"): _BRUTAL,
    ("aof", "sky_city_dwarves", "Brutal"): _BRUTAL,
}
# Enhanced Violent ("always", instead of only vs the closest target): the Enhanced Shred shape (`save_fail_max` only opens the
# upgrade walk; from epoch 75 an Enhanced form reads as "any distance").
_ENHANCED_VIOLENT = {"primitive": "Shred", "rated": False, "book_version": "3.6.1",
                     "params": {"upgrades": "Violent", "extra_wound_per_save_one": 1, "save_fail_max": 2}}
for _s, _f in (("gf", "daemons_of_war"), ("gf", "infected_colonies"), ("gf", "titan_lords_war_disciples"), ("gf", "war_disciples"),
               ("aof", "daemons_of_war"), ("aof", "giant_tribes_war_disciples"), ("aof", "ogres"), ("aof", "war_disciples")):
    EDITION_361_NEW_ROWS[(_s, _f, "Enhanced Violent")] = _ENHANCED_VIOLENT
# Brutal Gunner (3.6.1's new name for Precision Marksman): Surge when SHOOTING the closest valid target; its Enhanced form always.
for _s, _f in (("gf", "dao_union"), ("aof", "sky_city_dwarves")):
    EDITION_361_NEW_ROWS[(_s, _f, "Brutal Gunner")] = {
        "primitive": "Surge", "rated": False, "book_version": "3.6.1",
        "params": {"bonus_hits_per_six": 1, "shooting_only": True, "closest": True}}
    EDITION_361_NEW_ROWS[(_s, _f, "Enhanced Brutal Gunner")] = {
        "primitive": "Surge", "rated": False, "book_version": "3.6.1", "params": {"upgrades": "Brutal Gunner", "over_in": 0}}
# Enhanced Versatile Warrior ("always", instead of only vs the closest target): the Enhanced Watchborn shape.
for _s, _f in (("gf", "watch_brothers"), ("gf", "watch_prime_brothers"), ("aof", "duchies_of_vinci")):
    EDITION_361_NEW_ROWS[(_s, _f, "Enhanced Versatile Warrior")] = {
        "primitive": "Versatile Attack", "rated": False, "book_version": "3.6.1",
        "params": {"ap_bonus": 1, "hit_bonus": 1, "pick_one": True, "no_gate_v36": True, "upgrades": "Versatile Warrior"}}
# Shrouded / Enhanced Shrouded rows a 3.6.1 book carries without one (the Shrouded shape; the Enhanced form always).
_SHROUD = {"range_penalty_in": 4, "floor_in": 6, "melee_move_penalty_in": 2, "melee_floor_in": 6}
EDITION_361_NEW_ROWS[("gf", "voidspace_stalkers", "Shrouded")] = {
    "primitive": "Ranged Shrouding", "rated": False, "book_version": "3.6.1", "params": dict(_SHROUD, unmoved=True)}
for _s, _f in (("gf", "dark_brothers"), ("gf", "dark_prime_brothers"), ("gf", "voidspace_stalkers"), ("aof", "shadow_stalkers"),
               ("aof", "wood_elves")):
    EDITION_361_NEW_ROWS[(_s, _f, "Enhanced Shrouded")] = {
        "primitive": "Ranged Shrouding", "rated": False, "book_version": "3.6.1", "params": dict(_SHROUD)}
# Rows the 3.6.1 books carry that no catalogue row had (dead on import), in their siblings' shapes:
# Enhanced Screened (the Enhanced Changebound shape), Enhanced Warding (the Enhanced Knightborn shape).
for _s, _f in (("gf", "change_disciples"), ("gf", "daemons_of_change"), ("gf", "machine_cults"), ("gf", "titan_lords_change_disciples"),
               ("aof", "change_disciples"), ("aof", "daemons_of_change"), ("aof", "ghostly_undead"), ("aof", "giant_tribes_change_disciples")):
    EDITION_361_NEW_ROWS[(_s, _f, "Enhanced Screened")] = {
        "primitive": "Stealth", "rated": False, "book_version": "3.6.1",
        "params": {"hit_penalty": 1, "applies_charged": True, "upgrades": "Screened"}}
for _s, _f in (("gf", "knight_brothers"), ("gf", "knight_prime_brothers"), ("aof", "kingdom_of_angels")):
    EDITION_361_NEW_ROWS[(_s, _f, "Enhanced Warding")] = {
        "primitive": "Regeneration", "rated": False, "book_version": "3.6.1",
        "params": {"ignore_target": 6, "ignore_target_spell": 4, "ignore_target_spell_v36": 2, "all_models": True,
                   "no_gate_v36": True}}
# Enhanced Valiant ("always +1 from Valiant"): a Banner row with the base's +1 (Ctx::valiant_always keeps it on a move).
for _s, _f in (("gf", "alien_hives"), ("gf", "human_defense_force"), ("aof", "human_empire")):
    EDITION_361_NEW_ROWS[(_s, _f, "Enhanced Valiant")] = {
        "primitive": "Banner", "rated": False, "book_version": "3.6.1", "params": {"morale_bonus": 1, "trigger": "combat"}}
# Enhanced Piercing Warrior ("always AP(+1)"): the Enhanced Havocbound shape.
for _s, _f in (("gf", "havoc_brothers"), ("aof", "havoc_dwarves"), ("aof", "havoc_warriors")):
    EDITION_361_NEW_ROWS[(_s, _f, "Enhanced Piercing Warrior")] = {
        "primitive": "Piercing Hunter", "rated": False, "book_version": "3.6.1",
        "params": {"ap_bonus": 1, "always": True, "upgrades": "Piercing Warrior"}}


# Ruling R3 (the 110 bump): the label records which edition's text a row was written from. A gf / aof row written from the
# 3.6.0 books whose text did not change in 3.6.1 is relabelled 3.6.1; a 3.5.x row keeps its label (it was not re-read), and a
# row with a `next` keeps its old label (it IS the old edition) while its `next` says 3.6.1.
EDITION_361_RELABEL_SYSTEMS = ("gf", "aof")


def relabel_edition_361(system: str, common: dict, factions: dict) -> None:
    if system not in EDITION_361_RELABEL_SYSTEMS:
        return
    for section in [common] + list(factions.values()):
        for entry in section.values():
            if "next" not in entry and entry.get("book_version") == "3.6.0":
                entry["book_version"] = "3.6.1"


def add_edition_new_rows(system: str, common: dict, factions: dict) -> None:
    """EDITION_361_NEW_ROWS: each missing row, with `since_epoch`, where the system's map has none of that name yet."""
    for (s, faction, name), entry in EDITION_361_NEW_ROWS.items():
        target = common if faction == "common" else factions.setdefault(faction, {})
        if s == system and name not in target:
            target[name] = dict(entry, params=dict(entry["params"]), since_epoch=EDITION_361_EPOCH)


# Rows that belong to a system/faction but wait on a pending epoch (mirrors `core/nml-core/src/acts.rs`):
# (system, faction or "common", rule) -> (entry, epoch).
PENDING_NEW_ROWS = {
    ("aof", "human_empire", "Good Fighter"): (
        {"primitive": "Shot Modifier", "rated": False, "book_version": "3.6.1",
         "params": {"hit_bonus": 1, "melee_only": True}},
        167,
    ),
    # AoFS v3.6.1 Saurians (Hana, Deadly Sniper): the model's weapons count as Reliable when shooting (acts
    # EPOCH_177_RELIABLE_WHEN_SHOOTING); the core reads it by name off the Reliable primitive.
    ("aofs", "saurians", "Reliable when Shooting"): (
        {"primitive": "Reliable", "rated": False, "book_version": "3.6.1", "params": {}},
        177,
    ),
}


def add_pending_new_rows(system: str, common: dict, factions: dict) -> None:
    """PENDING_NEW_ROWS: each missing row, gated on its pending epoch."""
    for (s, faction, name), (entry, epoch) in PENDING_NEW_ROWS.items():
        target = common if faction == "common" else factions.setdefault(faction, {})
        if s == system and name not in target:
            target[name] = dict(entry, params=dict(entry["params"]), since_epoch=epoch)


# The 3.6.1 skirmish rows the skirmish-only factions never got (acts EPOCH_176_SPINOFF_ROWS). A row copies the latest
# edition of a source row whose 3.6.1 text reads word for word the same: (system, faction, rule) -> (source system, source
# faction, source rule). SPINOFF_ENHANCED maps (system, faction, base X) to the source of "Enhanced X" (the 3.6 name of the
# faction's 3.5.3 "X Boost"); its `upgrades` names X, and "Enhanced X Aura" picks like every skirmish aura. Numbers only.
PENDING_SPINOFF_EPOCH = 176
SKIRMISH_PICK = {"aura_expand": True, "max_picks": 3, "lost_if_bearer_killed": True}
PENDING_SPINOFF_ROWS = {
    ("gff", "shadow_leagues", "Purge"): ("gff", "blessed_sisters", "Purge"),
    ("gff", "mega_corps", "Decimate"): ("gff", "infected_colonies", "Decimate"),
    ("gff", "worker_unions", "Demolish"): ("gff", "machine_cults", "Demolish"),
    ("gff", "security_forces", "Smash"): ("gff", "battle_brothers", "Smash"),
    ("gff", "mercenaries", "Piercing Charge Aura"): ("gff", "ratmen_clans", "Piercing Charge Aura"),
    ("gff", "worker_unions", "Grounded Defense Aura"): ("gff", "soul_snatcher_cults", "Grounded Defense Aura"),
    ("gff", "worker_unions", "Grounded Defense"): ("gff", "soul_snatcher_cults", "Grounded Defense"),
    ("aofs", "trade_federations", "Fragment"): ("aof", "ogres", "Fragment"),
    ("aofs", "hidden_syndicates", "Demolish"): ("aofs", "dragon_empire", "Demolish"),
    ("aofs", "merchant_unions", "Smash"): ("aofs", "eternal_wardens", "Smash"),
    ("aofs", "shortling_alliances", "Obliterate"): ("aofs", "chivalrous_kingdoms", "Obliterate"),
    ("aofs", "treasure_hunters", "Bravery Aura"): ("aofs", "ogres", "Bravery Aura"),
    ("aofs", "trade_federations", "Counter in Melee Aura"): ("aofs", "ratmen", "Counter in Melee Aura"),
    ("aofs", "merchant_unions", "Grounded Defense Aura"): ("aofs", "volcanic_dwarves", "Grounded Defense Aura"),
    ("aofs", "merchant_unions", "Grounded Defense"): ("aofs", "volcanic_dwarves", "Grounded Defense"),
    ("aofs", "mercenaries", "Piercing Charge Aura"): ("aofs", "beastmen", "Piercing Charge Aura"),
    ("aofs", "human_empire", "Versatile Warrior Aura"): ("aofs", "saurians", "Versatile Warrior Aura"),
    ("aofs", "hidden_syndicates", "Grounded Evasion"): ("gff", "machine_cults", "Grounded Evasion"),
}
for _s, _src, _factions in (("gff", "blessed_sisters", ("mercenaries", "worker_unions")),
                            ("aofs", "kingdom_of_angels", ("hired_guards", "mercenaries", "trade_federations"))):
    for _f in _factions:
        for _n in ("Piercing Marksman Aura", "Piercing Marksman"):
            PENDING_SPINOFF_ROWS[(_s, _f, _n)] = (_s, _src, _n)
# Enhanced Runner ("+2\" on Advance and +4\" on Rush/Charge from Runner, instead of +1\" and +2\""): the move-band fold adds
# an upgrade's mods on top of the base's, so the row carries the difference (the twin Enhanced Scurry still reads 3.5's 4/4).
# Enhanced Raider re-rolls 5-6 at any distance (`over_in` 0; the twin row leaves it unset, which reads as over 9").
SPINOFF_RUNNER = {"advance_mod": 1, "rush_mod": 2}
# (system, faction, base X) -> (twin system, twin faction, twin base T): X and T, and "Enhanced X" and "Enhanced T", read
# word for word alike in the 3.6.1 books (the rule name swapped). X gets T's latest edition as `next` (the skirmish-only
# rows are still the 3.5.3 export); "Enhanced X" is "Enhanced T"'s latest edition with `upgrades` naming X, then the
# overlay where the twin row does not encode the shared wording.
SPINOFF_ENHANCED = {
    ("gff", "badland_nomads", "Badlands Hunter"): ("gf", "infected_colonies", "Infected", {}),
    ("gff", "security_forces", "Ballistic Vest"): ("gf", "custodian_brothers", "Guardian", {}),
    ("gff", "berserker_clans", "Berserker"): ("gf", "blessed_sisters", "Devout", {}),
    ("gff", "mega_corps", "Cyber-Eyes"): ("gf", "dao_union", "Targeting Visor", {}),
    ("gff", "psycho_cults", "Psychotic"): ("gf", "blood_brothers", "Bloodborn", {}),
    ("gff", "city_runners", "Runner"): ("gf", "ratmen_clans", "Scurry", SPINOFF_RUNNER),
    ("gff", "shortling_federations", "Safety Gear"): ("gf", "dwarf_guilds", "Sturdy", {}),
    ("gff", "shadow_leagues", "Shadow Operative"): ("gf", "dark_brothers", "Shrouded", {}),
    ("aofs", "crazed_zealots", "Crazed"): ("aof", "dragon_empire", "Royal Warrior", {}),
    ("aofs", "trade_federations", "Exotic Gear"): ("aof", "duchies_of_vinci", "Versatile Warrior", {}),
    ("aofs", "hidden_syndicates", "Gloom-Mist"): ("aof", "change_disciples", "Changebound", {}),
    ("aofs", "hired_guards", "Guardian"): ("aof", "eternal_wardens", "Warden", {}),
    ("aofs", "outskirt_raiders", "Raider"): ("aof", "beastmen", "Bestial", {"over_in": 0}),
    ("aofs", "treasure_hunters", "Runner"): ("aof", "ratmen", "Scurry", SPINOFF_RUNNER),
    ("aofs", "furious_tribes", "Savage"): ("aof", "orcs", "Ferocious", {}),
    ("aofs", "shortling_alliances", "Tenacious"): ("aof", "dwarves", "Sturdy", {}),
}


def _latest_edition(entry: dict) -> dict:
    cur = entry
    while isinstance(cur.get("next"), dict):
        cur = cur["next"]
    return {"primitive": cur["primitive"], "rated": entry.get("rated", False), "book_version": "3.6.1",
            "params": dict(cur.get("params") or {})}


def add_pending_spinoff_rows(system: str, common: dict, factions: dict, built: dict | None) -> None:
    """PENDING_SPINOFF_ROWS + SPINOFF_ENHANCED: each missing row (and each base's 3.6.1 edition), from the pending epoch."""
    def source(s: str, faction: str, name: str) -> dict:
        m = {"common": common, "factions": factions} if s == system else (built or {})[s]
        return m["factions"].get(faction, {}).get(name) or m["common"][name]
    def put(faction: str, name: str, entry: dict) -> None:
        target = factions.setdefault(faction, {})
        if not (target.get(name) or {}).get("primitive"):
            target[name] = dict(entry, since_epoch=PENDING_SPINOFF_EPOCH)
    for (s, faction, name), src in PENDING_SPINOFF_ROWS.items():
        if s == system:
            put(faction, name, _latest_edition(source(*src)))
    for (s, faction, base), (ts, tf, twin, overlay) in SPINOFF_ENHANCED.items():
        if s != system:
            continue
        own = factions[faction][base]
        if "next" not in own:
            edition = _latest_edition(source(ts, tf, twin))
            own["next"] = {"since_epoch": PENDING_SPINOFF_EPOCH, "primitive": edition["primitive"],
                           "book_version": "3.6.1", "params": edition["params"]}
        enhanced = _latest_edition(source(ts, tf, "Enhanced " + twin))
        if "upgrades" in enhanced["params"]:
            enhanced["params"]["upgrades"] = base
        enhanced["params"].update(overlay)
        put(faction, "Enhanced " + base, enhanced)
        put(faction, "Enhanced %s Aura" % base, {"primitive": "Aura Channel", "rated": False, "book_version": "3.6.1",
                                                 "params": dict(SKIRMISH_PICK, grants="Enhanced " + base)})


def add_edition_rows(system: str, common: dict, factions: dict) -> None:
    """EDITION_361_PARAMS: each named row of the system gets its 3.6.1 edition as `next` (old rows stay as they are)."""
    for section in [common] + list(factions.values()):
        for name, entry in section.items():
            change = EDITION_361_PARAMS.get((system, name))
            if change and entry.get("primitive") and "next" not in entry:
                change = dict(change)
                primitive = change.pop("_primitive", entry["primitive"])
                base = {} if change.pop("_replace", False) else dict(entry.get("params") or {})
                entry["next"] = {"since_epoch": EDITION_361_EPOCH, "primitive": primitive, "book_version": "3.6.1",
                                 "params": dict(base, **change)}


# Firefight / AoF: Skirmish 3.6.1: the skirmish rows of the EDITION_361_PARAMS names. Their 3.6.1 army-book text reads word for
# word like the sibling's 3.6.1 text (checked per row against the 3.6.1 books; Immobile against the four 3.6.1 core rulebooks), so
# a row's `next` is the sibling's whole 3.6.1 encoding, never the skirmish row's old params plus the change: those rows still
# carried the 3.5.3 skirmish numbers (Shrouding -6"/-3", Knightborn 4+ against spells) that the 3.6.1 books dropped.
# `since_epoch` SPINOFF_361_EPOCH (acts EPOCH_174_SPINOFF_361); records below it keep the old read. Numbers only.
SPINOFF_361_EPOCH = 174
SPINOFF_361_SIBLINGS = {"gff": "gf", "aofs": "aof"}


def spinoff_361_next(sibling_map: dict, faction: str, name: str) -> dict:
    """The sibling's `next` for `name`: its own faction's row, else the one encoding every sibling row of that name shares."""
    own = (sibling_map["common"] if faction == "common" else sibling_map["factions"].get(faction, {})).get(name) or {}
    if isinstance(own.get("next"), dict):
        src = own["next"]
    else:
        rows = [sibling_map["common"].get(name)] + [f.get(name) for f in sibling_map["factions"].values()]
        found = {json.dumps(r["next"], sort_keys=True): r["next"] for r in rows if r and isinstance(r.get("next"), dict)}
        if len(found) != 1:
            raise ValueError("%s/%s: %d sibling encodings of the 3.6.1 edition, expected one" % (faction, name, len(found)))
        src = next(iter(found.values()))
    if "next" in src:
        raise ValueError("%s/%s: the sibling's 3.6.1 edition has a later edition of its own" % (faction, name))
    return dict(json.loads(json.dumps(src)), since_epoch=SPINOFF_361_EPOCH)


def add_spinoff_edition_rows(system: str, common: dict, factions: dict, sibling_maps: dict) -> None:
    """Each skirmish row of an EDITION_361_PARAMS name with no edition yet gets the sibling's 3.6.1 edition as `next`."""
    sib = SPINOFF_361_SIBLINGS.get(system)
    if sib is None or sib not in sibling_maps:
        return
    for faction, section in [("common", common)] + list(factions.items()):
        for name, entry in section.items():
            if (sib, name) in EDITION_361_PARAMS and entry.get("primitive") and "next" not in entry:
                entry["next"] = spinoff_361_next(sibling_maps[sib], faction, name)


# Skirmish rows whose 3.6.1 skirmish text changes a live row (the skirmish books word a buff "pick up to 3" where the row
# still reads an older 4): (system, faction, rule) -> the params that change, as `next` from SKIRMISH_TEXT_EPOCH
# (acts EPOCH_112_SKIRMISH_TEXTS). Numbers only.
SKIRMISH_TEXT_EPOCH = 112
SKIRMISH_TEXT_NEXT = {
    ("gff", "wormhole_daemons_of_plague", "Precision Attacks Buff"): {"max_targets": 3},
    ("aofs", "rift_daemons_of_lust", "Morale Debuff"): {"max_targets": 3},
    ("aofs", "rift_daemons_of_plague", "Precision Attacks Buff"): {"max_targets": 3},
}


def add_skirmish_text_next(system: str, common: dict, factions: dict) -> None:
    """SKIRMISH_TEXT_NEXT: the named live row gets its skirmish text as `next` (the row stays as it is below the epoch)."""
    for (s, faction, name), change in SKIRMISH_TEXT_NEXT.items():
        entry = (common if faction == "common" else factions.get(faction, {})).get(name)
        if s == system and entry and entry.get("primitive") and "next" not in entry:
            entry["next"] = {"since_epoch": SKIRMISH_TEXT_EPOCH, "primitive": entry["primitive"], "book_version": "3.6.1",
                             "params": dict(entry.get("params") or {}, **change)}


# Rules the solo layer models although NO army-book lists them as a book rule:
# game-state tokens ("Fatigue" is a condition, not a book entry) and rules only
# granted by items ("Medical Training"). Kept so the derived modeled set stays
# a superset of the runtime vocabulary.
ENGINE_MODELED_TOKENS = ["Fatigue", "Medical Training",
                         # Coverage wave: item-granted WEAPONS that surface as rule tokens in
                         # bundled lists (they import as weapons; no separate rule mechanic).
                         "Drone Laser Gun", "Bash"]
ENGINE_DECISION_TOKENS = []

# Wave-5 primitives that steer decisions/EV (all of them do: hold overlay,
# movement bonus, morale-risk EV, targeting EV, profile choice).
WAVE5_DECISION_TOKENS = sorted(set(WAVE5_PRIMITIVES.values()))


def default_registry_path() -> str:
    # The registry is a private local checkout (it holds OPR text), so there is no public default path.
    return os.environ.get("RULES_REGISTRY", "")


def load_json(path: str):
    with open(path, "r", encoding="utf-8") as f:
        return json.load(f)


def params_for(system: str, name: str, primitive: str, mech_params: dict | None = None) -> dict:
    override = SYSTEM_PARAM_OVERRIDES.get((system, name))
    if override is not None:
        params = dict(override)
    # Coverage wave (2026-07-23): a registry entry's OWN mechanic params take precedence — the
    # alias families (Plaguebound -> Regeneration at 6+, Lustbound -> Royal Legion 4\"/2\", ...)
    # carry per-rule numbers the primitive defaults must not overwrite.
    elif mech_params:
        params = dict(mech_params)
    else:
        params = dict(PRIMITIVE_PARAMS.get(primitive, {}))
    if name in ("Rapid Rush", "Rapid Rush Aura"):
        params["charge_mod"] = 0
    # A1 (play test 29.10.2026): the army-book Lacerate only makes the target re-roll Defense 6s; it
    # never ignores Regeneration. The primitive's other names ("Ignores Regeneration", the Unstoppable
    # scopes) keep the bypass default above.
    if name == "Lacerate" and primitive == "Lacerate":
        params["bypass_regen"] = False
    return params


def entry_for(system: str, rule: dict, book_version: str) -> dict:
    """One text-free mechanics entry for a registry rule."""
    name = rule["name"]
    mech = rule.get("mechanic") or {}
    primitive = mech.get("primitive") or WAVE5_PRIMITIVES.get(name)
    # Coverage wave: a "planned" entry documents the intended mechanic but has NO resolver yet —
    # it must NOT emit as automated (the manual notice stays visible until the resolver ships).
    if rule.get("status") == "planned" and name not in SHIPPED_PLANNED:
        primitive = None
    allowed_systems = SYSTEM_SCOPED_PRIMITIVES.get(name)
    if allowed_systems is not None and system not in allowed_systems:
        primitive = None
    out = {
        "primitive": primitive,
        "rated": bool(rule.get("rated", False)),
        "book_version": book_version,
    }
    if primitive:
        params = params_for(system, name, primitive, mech.get("params"))
        if params:
            out["params"] = params
    return out


def hygiene_check(system_map: dict) -> None:
    """Refuse to emit anything that smells like copied rule text."""
    def check_entry(name: str, entry: dict, allowed: set = ALLOWED_ENTRY_KEYS) -> None:
        extra = set(entry.keys()) - allowed
        if "next" in entry:
            if not isinstance(entry["next"], dict) or not isinstance(entry["next"].get("since_epoch"), int):
                raise SystemExit("HYGIENE: entry %r has a next without an integer since_epoch" % name)
            check_entry(name + "/next", entry["next"], ALLOWED_NEXT_KEYS)
        if extra:
            raise SystemExit("HYGIENE: entry %r has forbidden keys %s" % (name, sorted(extra)))
        for key, value in (entry.get("params") or {}).items():
            if isinstance(value, str) and ((len(value) > MAX_PARAM_STRING and key not in RULE_NAME_PARAMS) or ". " in value):
                raise SystemExit("HYGIENE: param %s of %r looks like text: %r" % (key, name, value))

    for name, entry in system_map["common"].items():
        check_entry(name, entry)
    for faction, rules in system_map["factions"].items():
        for name, entry in rules.items():
            check_entry("%s/%s" % (faction, name), entry)
    blob = json.dumps(system_map, ensure_ascii=False)
    for needle in FORBIDDEN_SOURCE_KEYS:
        if '"%s"' % needle in blob:
            raise SystemExit("HYGIENE: forbidden key %r leaked into the output" % needle)


def build_system_map(registry: str, system: str, sibling_maps: dict | None = None) -> dict:
    sys_dir = os.path.join(registry, system)
    core_files = sorted(glob.glob(os.path.join(sys_dir, "core_*.json")))
    faction_files = sorted(
        f for f in glob.glob(os.path.join(sys_dir, "*.json")) if f not in core_files
    )
    if not core_files or not faction_files:
        raise SystemExit("registry incomplete for system %r under %s" % (system, sys_dir))

    common: dict = {}
    core_version = ""
    core_keyword_names: set = set()
    for cf in core_files:
        core = load_json(cf)
        core_version = str(core.get("version", ""))
        for rule in core.get("rules", []):
            common[rule["name"]] = entry_for(system, rule, core_version)
            # Coverage wave: keyword/grant statuses in the CORE file emit as covered too.
            if rule.get("status") in ("keyword", "aura-grant"):
                core_keyword_names.add(rule["name"])

    factions: dict = {}
    modeled: set = set(core_keyword_names)
    decision: set = set()
    for ff in faction_files:
        book = load_json(ff)
        slug = book.get("faction", os.path.splitext(os.path.basename(ff))[0])
        book_version = str(book.get("book_version", ""))
        fmap: dict = {}
        for rule in book.get("rules", []):
            entry = entry_for(system, rule, book_version)
            # Coverage wave: KEYWORD rules (army-building only, no table mechanic) and pure
            # AURA-GRANT carriers (the import's grant expansion handles them) are COVERED — the
            # runtime's not-automated notice must not flag them as manual work.
            if rule.get("status") in ("keyword", "aura-grant"):
                modeled.add(rule["name"])
            if entry["primitive"]:
                # BOTH the primitive and the rule NAME: the runtime's not-automated notice matches
                # unit rule names against this set, so an aliased rule (Ferocious -> Surge) must
                # appear under its own name too (sim-wave finding: the notice still printed).
                modeled.add(entry["primitive"])
                modeled.add(rule["name"])
                if rule.get("decision_relevant") or entry["primitive"] in WAVE5_DECISION_TOKENS:
                    decision.add(entry["primitive"])
            if rule.get("is_core"):
                # Core rules resolve via the common fallback — no duplicate.
                # But a core rule missing from the core file still needs a slot.
                if rule["name"] not in common:
                    common[rule["name"]] = entry_for(system, rule, core_version or book_version)
                # Coverage wave: keyword/grant status of a core-listed rule must still emit as
                # covered (the faction-loop clause above never reaches core-only entries).
                if rule.get("status") in ("keyword", "aura-grant"):
                    modeled.add(rule["name"])
                continue
            fmap[rule["name"]] = entry
        if fmap:
            factions[slug] = fmap
    if sibling_maps is not None:
        add_sibling_rows(system, common, factions, sibling_maps)
    add_edition_rows(system, common, factions)
    if sibling_maps is not None:
        add_spinoff_edition_rows(system, common, factions, sibling_maps)
    add_skirmish_text_next(system, common, factions)
    add_edition_new_rows(system, common, factions)
    add_pending_new_rows(system, common, factions)
    add_pending_spinoff_rows(system, common, factions, sibling_maps)
    relabel_edition_361(system, common, factions)

    for name, entry in common.items():
        if entry["primitive"]:
            modeled.add(entry["primitive"])
            modeled.add(name)
    for name, entry in common.items():
        if entry["primitive"] in WAVE5_DECISION_TOKENS:
            decision.add(entry["primitive"])

    system_map = {
        "_meta": {
            "system": system,
            "core_version": core_version,
            "faction_books": len(faction_files),
            "generator": "tools/rules_mechanics_export.py",
            "contract": "lookup (system, faction, name) -> fallback (system, common, name); never name-only across systems",
            "content": "derived mechanics only - rule names + our own primitive/param encoding; no rule texts",
        },
        "modeled": sorted(modeled | set(ENGINE_MODELED_TOKENS)),
        "decision": sorted(decision | set(ENGINE_DECISION_TOKENS)),
        "common": dict(sorted(common.items())),
        "factions": dict(sorted((k, dict(sorted(v.items()))) for k, v in factions.items())),
    }
    hygiene_check(system_map)
    return system_map


def _version_parts(system: str, value) -> tuple[int, ...]:
    """Parse a numeric dotted core edition (3.6.10 is newer than 3.6.9)."""
    if not isinstance(value, str) or len(value.split(".")) < 2 or any(not p.isdigit() for p in value.split(".")):
        raise ValueError("VERSION MALFORMED: %s core_version %r is not numeric dotted" % (system, value))
    return tuple(int(p) for p in value.split("."))


def _existing_core_version(system: str, path: str):
    if not os.path.exists(path):
        return None
    try:
        with open(path, "r", encoding="utf-8") as f:
            return json.load(f)["_meta"]["core_version"]
    except (OSError, ValueError, KeyError, TypeError) as exc:
        raise ValueError("VERSION MALFORMED: %s existing map %s has no readable _meta.core_version (%s)" % (system, path, exc))


def _validate_core_versions(rendered: list) -> list[str]:
    errors = []
    for system, system_map, out_path, _payload in rendered:
        new_raw = (system_map.get("_meta") or {}).get("core_version")
        old_raw = None
        try:
            old_raw = _existing_core_version(system, out_path)
        except ValueError as exc:
            errors.append("%s (new %r)" % (exc, new_raw))
            continue
        try:
            new = _version_parts(system, new_raw)
        except ValueError as exc:
            errors.append("%s (old %r)" % (exc, old_raw))
            continue
        if old_raw is None:
            continue
        try:
            old = _version_parts(system, old_raw)
        except ValueError as exc:
            errors.append("%s (new %r)" % (exc, new_raw))
            continue
        if new < old:
            errors.append("VERSION DOWNGRADE: %s core_version old %s -> new %s; refusing to roll back %s" % (
                system, old_raw, new_raw, out_path))
    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--registry", default=default_registry_path(),
                        help="path to the local rules registry (default: $RULES_REGISTRY)")
    parser.add_argument("--out", default=os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "solo"),
                        help="output directory (default: <repo>/assets/solo)")
    parser.add_argument("--check", action="store_true",
                        help="verify the committed maps match the registry (no writes)")
    args = parser.parse_args()

    if not os.path.isdir(args.registry):
        print("registry not found: %r (pass --registry PATH or set RULES_REGISTRY;"
              " this generator needs the maintainer's local registry)" % args.registry)
        return 2

    rendered = []
    built: dict = {}   # SYSTEMS lists each mass-battle sibling before its skirmish book
    for system in SYSTEMS:
        system_map = build_system_map(args.registry, system, built)
        built[system] = system_map
        out_path = os.path.join(args.out, "rules_mechanics_%s.json" % system)
        payload = json.dumps(system_map, indent=1, ensure_ascii=False, sort_keys=False) + "\n"
        rendered.append((system, system_map, out_path, payload))

    errors = _validate_core_versions(rendered)
    if errors:
        for error in errors:
            print(error)
        return 1

    if args.check:
        stale = []
        for system, system_map, out_path, payload in rendered:
            current = ""
            if os.path.exists(out_path):
                with open(out_path, "r", encoding="utf-8") as f:
                    current = f.read()
            if current != payload:
                stale.append(out_path)
        if stale:
            print("STALE mechanics maps (re-run tools/rules_mechanics_export.py):")
            for p in stale:
                print("  " + p)
            return 1
        print("mechanics maps are current")
        return 0

    os.makedirs(args.out, exist_ok=True)
    for system, system_map, out_path, payload in rendered:
        with open(out_path, "w", encoding="utf-8") as f:
            f.write(payload)
        n_faction_rules = sum(len(v) for v in system_map["factions"].values())
        print("%s: common=%d faction_rules=%d (books=%d) modeled_tokens=%d decision_tokens=%d -> %s" % (
            system, len(system_map["common"]), n_faction_rules,
            system_map["_meta"]["faction_books"], len(system_map["modeled"]),
            len(system_map["decision"]), os.path.relpath(out_path)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
