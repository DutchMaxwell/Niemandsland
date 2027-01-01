//! Loader for the ACT corpus written by `AiActRecorder` (scripts/solo/
//! act_recorder.gd): line 1 is the header
//! `{"kind":"header","profiles":{...},"terrain":{...}|null,"knobs":{...}}`,
//! every line after it is one ACTIVATION — the full input the search read plus
//! the pick it returned and the search trace (`trace.menus` is the menu oracle
//! this milestone's gate replays).
//!
//! It reuses `io.rs`'s plain-state reader wholesale: the act corpus writes the
//! SAME `BattleSim.state_to_plain` object, only with the M2-0c/M2-0d gate reads
//! stamped into each unit (`bands`, `shroud`, `charge_no_difficult`,
//! `charge_probe_r`). Unit order is document order, which is what `Ordered<T>`
//! preserves — see the note on `roster_of`.

use std::collections::HashMap;
use std::fs::File;
use std::io::{BufRead, BufReader};
use std::rc::Rc;

use serde::Deserialize;

use crate::io::{roster_of, spawn_templates_of, state_of, Ordered, PlainState};
use crate::menu::Candidate;
use crate::state::{Profile, ProfileCache, Profiles, Roster, State};
use crate::terrain::{PlainTerrain, Terrain};

// Pending epochs from 199 on live one-per-file under `src/pending/`, concatenated by `build.rs`
// so parallel pending-epoch PRs do not conflict at the tail of this file (ADR 0002).
include!(concat!(env!("OUT_DIR"), "/pending_epochs.rs"));

/// The header's `"knobs"` object — `AiActRecorder._header_line`
/// act_recorder.gd:126-133. Search settings, recorded so a replay never guesses
/// which A/B arm produced the line.
#[derive(Debug, Clone, Copy, Deserialize)]
pub struct Knobs {
    #[serde(default)]
    pub top_k: i64,
    #[serde(default)]
    pub playout_margin: f64,
    #[serde(default)]
    pub playout_rich: bool,
    /// `BattleSim.cast_phase_enabled()` — NML_SIM_CAST.
    #[serde(default)]
    pub seam_cast: bool,
    /// `BattleSim.spacing_enabled()` — NML_SIM_SPACING.
    #[serde(default)]
    pub seam_spacing: bool,
    /// NML-1073 M4-7 — NML_SIM_PATH, the tier-2 path seam of the imagination.
    #[serde(default)]
    pub seam_path: bool,
    /// NML-1157 — `Seams::hero_last`: a combat intent aimed at a joined hero
    /// resolves to its HOST. Absent from every corpus recorded before it, so the
    /// default is OFF and nothing replays differently.
    #[serde(default)]
    pub hero_last: bool,
    /// NML-1157 — `Seams::cast_fold`: the CASTER is read off the activating
    /// chain, not off the host alone. Absent from every corpus recorded before
    /// it, so the default is OFF and nothing replays differently.
    #[serde(default)]
    pub cast_fold: bool,
    /// NML-1073 M3-5 — whether the CALLER wires `state["charge_illegal"]` at
    /// all. The arena does (solo_controller.gd:3002), `tools/core_selfplay.gd`
    /// never does, and both menu sites skip the gate outright for a caller that
    /// does not (`illegal_cb.is_valid()`, ai_planner.gd:1024/1308). Absent from
    /// every recorded header, so the default is `true` and no corpus moves; the
    /// Godot-free harness writes `false` because its GDScript twin is gateless.
    /// The act line records the same bit per activation as `charge_gate`.
    #[serde(default = "yes")]
    pub charge_gate: bool,
    /// NML-1073 M5 D1-B4b — `Seams::hero_attach`, carried in the header the way
    /// every other seam is. Absent from every corpus recorded before it, so the
    /// default is OFF and nothing replays differently.
    #[serde(default)]
    pub hero_attach: bool,
    /// NML-1073 M5 D5-1 — `Seams::charge_landing`, carried in the header the
    /// way every other seam is. Absent from every corpus recorded before it, so
    /// the default is OFF and nothing replays differently.
    #[serde(default)]
    pub charge_landing: bool,
    /// NML-1073 M5 D6a-B4 — how a volley counts its shooters. `"unit"` is the
    /// default and today's behaviour (every ALIVE model of the unit fires);
    /// `"model"` is the table's own rule, per model and per weapon. Absent from
    /// every corpus recorded before it, so the default replays byte-identical.
    #[serde(default)]
    pub sighting: Sighting,
    /// NML-1073 M5 D5-2 — `Seams::movement`, carried in the header the way every
    /// other seam is. Absent from every corpus recorded before it, so the
    /// default is OFF and nothing replays differently.
    #[serde(default)]
    pub movement: bool,
    /// NML-1160 — WHICH SIGHT the menu and the resolve read. `false` is every
    /// corpus recorded before it: a self-play state carries `los_pairs` from
    /// `SchoolTerrain.los_blocked` (a unit-CENTRE to unit-CENTRE probe,
    /// `tools/core_selfplay.gd:675`) and NO per-unit `los`, so
    /// `AiPlanner._best_shoot`'s only sight test (`BattleSim.sees`) never
    /// refuses a target and the resolve silently drops the volley instead. An
    /// ARENA recording is the other way round: `BattleSim.capture` fills `los`
    /// from `SoloController._has_los` and stamps no matrix at all. `true` gives
    /// the trainer the arena's own answer — `sight::sight_matrix` on both seams
    /// — and `Seams::los_model` then keeps a clone from rewriting it with the
    /// centre probe, exactly as `clone_state` inherits `los` untouched.
    #[serde(default)]
    pub los_model: bool,
    /// NML-1152 S3 — `Seams::move_rigid`, the RED switch that keeps ADVANCE and
    /// RUSH on the rigid translation while `movement` still routes CHARGE.
    /// Absent from every corpus, so the default is OFF.
    #[serde(default)]
    pub move_rigid: bool,
    /// NML-1073 M5 D1-B8 — the p.12 DANGEROUS-terrain test. NOT a feature knob:
    /// the test is part of `dice="table"` and defaults ON, exactly the way
    /// `charge_gate` defaults ON. It exists so a gate can switch it OFF and prove
    /// the numbers come back (`--red-no-dangerous`).
    #[serde(default = "yes")]
    pub dangerous: bool,
    /// NML-1073 M5 D5-4 — the RED switch for the attached-hero fold of the
    /// engage test. Unlike `charge_gate`/`dangerous` (rules that were always
    /// live, so an absent knob must default ON to replay old corpora
    /// unchanged), this fold is a NEW behaviour (NML-1129/1132):
    /// `act_recorder.gd:216` only started stamping it once the fold shipped,
    /// and `BattleSim.engage_fold_vintage`/`vintage_knobs()` (shoot_replay_
    /// gate.py) both read an absent key as OFF — the corpus predates the
    /// fold, so the table it was recorded on had none. Defaulting this to ON
    /// made the twin fold a hero's weapons into a pre-fold corpus's charge
    /// EV that the table never counted (found by `policy_gate.py`: qbg_ref
    /// s27 act 21, a CHARGE candidate's melee_ev included the charger's
    /// attached hero's "Dual Shock Whip" though the fold was never live for
    /// this recording). `--red-no-hero-fold` still forces it OFF regardless.
    #[serde(default)]
    pub engage_fold: bool,
    /// DEFECT_LEDGER #12 — the p.10 General Morale Test after a
    /// non-CHARGE activation's dangerous-terrain wounds. A NEW behaviour
    /// like `engage_fold`, not an always-live rule like `dangerous`: an
    /// absent key means the corpus predates the port, so it defaults OFF.
    #[serde(default)]
    pub dangerous_end_morale: bool,
    /// G4R5 R1 F-DANG-TAIL (`EPOCH_73_V36`) - REPLAY GATES ONLY: the unit's act-start `[alive, wounds]` (morale terms)
    /// of an activation whose Dangerous test the gate cut. In-game play never sets it (`knobs_of` has no key). Default None.
    #[serde(default)]
    pub dangerous_replay: Option<(i64, i64)>,
    /// NML-1134 — which RULE VOCABULARY this corpus's board rows were slotted
    /// with (`data/encoder_rule_vocab_v1.json`, stamped by `act_recorder.gd`).
    /// THE ONE RULE, and every reader gets it from here: the header says, and a
    /// header that does NOT say was recorded before the stamp existed, which
    /// means version 2. `vocab_version_of_header` is this same default reached
    /// from Python.
    #[serde(default = "legacy_vocab_version")]
    pub rule_vocab_version: i64,
    /// One-ply pool wall-clock fallback in ms (0 = off).
    #[serde(default)]
    pub pool_wall_ms: i64,
    /// The decision allowance in microseconds, measured from the planner call
    /// (0 = off). Parsed and carried; no search reads it yet.
    #[serde(default)]
    pub deadline_us: i64,
    /// Lab knob (stage-0 amendment A3): `deadline_us` counts from the END of the
    /// root preselection (prefilter, sort, pool) instead of the planner call, so
    /// the allowance bounds the search alone; the preselection's own time rides
    /// the pick's trace as `preselect_us`. Off (default) = the call-start clock,
    /// byte-identical; absent from every shipped header.
    #[serde(default)]
    pub deadline_after_preselect: bool,
    /// The search's root menu drops a move whose landing the move door would refuse (`Seams::legal_landing`,
    /// `mv::legal::move_new_illegal`). The table's header stamps it (`act_recorder.gd`); absent from every corpus
    /// recorded before it, so those replay their recorded menus row for row.
    #[serde(default)]
    pub legal_roots: bool,
    /// W2 S0 — `Seams::melee_reach`: `"all"` is today's behaviour (every alive
    /// model of the unit strikes); `"table"` is the p.9 rule, scaling by the
    /// models within 2" of an enemy model instead. Absent from every corpus
    /// recorded before it, so the default replays byte-identical.
    #[serde(default)]
    pub melee_reach: MeleeReach,
    /// `Seams::consolidate` — GF Advanced Rules v3.5.1 p.9 "Consolidation
    /// Moves": one side wiped in melee, the survivor may move up to 3".
    /// Mirrors `SoloController.consolidate_after_melee_win`
    /// (solo_controller.gd:4603). Absent from every corpus recorded before
    /// it, so the default is OFF and nothing replays differently.
    #[serde(default)]
    pub consolidate: bool,
    /// Rung I (AUDIT_armybook_flanks_2026-09-02, DEFECT_LEDGER row 31) — the
    /// dice path's own `p.cond_ap` fold (`dice::resolve_volley_with_tray` /
    /// `resolve_melee_with_tray`), separate from the EV path's long-shipped
    /// `LEGACY_NO_COND_AP` (which gates the STAMP itself and must stay ON for
    /// `~/selfplay_out/gen0_teacher`, recorded after that stamp shipped). A
    /// NEW dice-resolution behaviour, so it follows `melee_reach`/`consolidate`
    /// exactly: absent means the corpus predates it, defaulting OFF so a
    /// recorded rollout that never saw this AP stays byte-identical.
    #[serde(default)]
    pub cond_ap_dice: bool,
    /// `Seams::versatile_reach` — PR #582's charge-distance bonus
    /// (`sim::versatile_reach_charge_in`, table: solo_controller.gd:1781-1827
    /// "Versatile Reach"): a carrier CHARGEing with a base-edge gap in the
    /// ring `(band, band + bonus]` gets `+bonus` added to its charge band.
    /// #582 shipped with no legacy gate (2.25 % of the 143,548-game Gen-0
    /// corpus, recorded before this rule existed, no longer replays
    /// byte-identical — INVESTIGATION_gen0_replay_drift_2026-09-03.md), so
    /// this follows `cond_ap_dice`/`consolidate` exactly: absent means the
    /// corpus predates the rule, defaulting OFF so a recorded rollout that
    /// never saw this bonus stays byte-identical.
    #[serde(default)]
    pub versatile_reach: bool,
    /// The CLASS FIX (external review 03.09. item 3 / F9: "a rule port
    /// without a legacy opt-out breaks byte-exact replay of the recorded
    /// corpora"). Absent/`0` means "the rule set of the Gen-0 corpus" — every
    /// header recorded before this field existed reads back `0`, same as
    /// every other knob here. A fresh `play_game()` stamps
    /// `CURRENT_RULES_EPOCH`. See `rule_on` and `CURRENT_RULES_EPOCH`: a
    /// future rule port that has no legacy reading should NOT add another
    /// boolean knob like `cond_ap_dice`/`versatile_reach` above — it should
    /// bump `CURRENT_RULES_EPOCH`, define a NEW frozen `EPOCH_<n>_<NAME>`
    /// constant equal to the new number, and gate on
    /// `rule_on(rules_epoch, EPOCH_<n>_<NAME>)`.
    ///
    /// **Never gate on `CURRENT_RULES_EPOCH` itself.** It is the LIVE symbol:
    /// the next wave bumps it, and every gate written against it silently
    /// re-points at the new number, so records stamped with the epoch the gate
    /// was born in fall back to the pre-port behaviour. That is not a theory —
    /// it happened at epoch 4 (see the WAVE 2 paragraph on
    /// `CURRENT_RULES_EPOCH` below, which had to freeze six call sites onto
    /// `EPOCH_3_TABLE_RULES`) and again on 2026-09-13, when a rules wave landed
    /// six fresh `rule_on(rules_epoch, CURRENT_RULES_EPOCH)` gates because THIS
    /// comment still recommended the pattern its own history section records as
    /// a defect.
    #[serde(default)]
    pub rules_epoch: u32,
    /// The replay-aware half of `EPOCH_19_MOVE_GRANTS_FOLD`: the header
    /// carried `"books"` — a TABLE recording (`act_recorder.gd:266-268`
    /// writes it unconditionally; no writer in `core/nml-core/src` does) — so
    /// the record's `bands` already fold every move grant
    /// (`battle_sim.gd:1707 -> move_bands_for_props`) and the fold's live
    /// delta stays off (`sim::solo_move_grant_delta_in`). Default OFF: every
    /// core-written record and every fixture predates the key. See
    /// `Header::books` and `header_of`.
    #[serde(default)]
    pub bands_prefolded: bool,
}

/// The current rule-set generation (see `Knobs`/`Seams::rules_epoch`, `rule_on`).
/// Bump this — do not add a new boolean knob — when a table rule port has no
/// legacy opt-out of its own: give the new gate `since_epoch: CURRENT_RULES_EPOCH`
/// in the same change that bumps this constant, so `play_game()` starts
/// stamping fresh records at the new epoch and every earlier record (whose
/// `rules_epoch` reads back lower, or `0` if it predates the field) keeps
/// replaying exactly as it did before the port. `1` is the epoch at which
/// `cond_ap_dice` (PR #637) and `versatile_reach` (PR #642) — the two ports
/// that shipped without their own opt-out before this field existed — turn on
/// unconditionally; `2` is the class fix itself landing; `3` (this constant)
/// bundles the table-rule ports that landed in the same wave as the class
/// fix's own follow-ups — the Regeneration family's DATA-ALIAS wave
/// (Plaguebound, Protected, Knightborn, Cursed Undead, Angelic Blessing,
/// their Boosts and the rest — the alias loop in `unit::regen_targets`
/// mirrors the table), the Bane family's scope ladder
/// (`unit::stamp_unit_strikers`, GF and AoF Core Rules v3.6.1 p.2,
/// Bane), the Lacerate+Counter wave — the Counter DATA
/// aliases ("Counter-Attack", "Counter in Melee") stamp the melee array's
/// `counter` flag in `unit::UnitStatic::build_for`, read off the `rules_epoch`
/// the closure is built under — the Surge family's own gates (the volley
/// reads the plain auto-hit form's `surge_within_in` / `surge_low` /
/// `surge_over_in`, main.gd:4465-4482), the Shred-FAMILY port
/// (`unit.rs::stamp`'s alias arm -> `dice.rs::save_batch`'s `shred_alias_dice`
/// gate: unit-level Shred-primitive rules — Destroyer/Infected/Warbound and
/// the two scoped halves — reach the tray from this epoch on), and the
/// Quick/Fast move-band family (`UnitStatic::move_rule_mods`, stamped in
/// `build_for` under the same `rules_epoch`) — every record below it keeps the
/// flat Gen-0 prefix reading and skips the Regeneration/Counter/Surge/Shred/
/// Quick-Fast gating alike.
///
/// WAVE 2 / epoch 4 (external review incident 04.09.): every one of the six
/// call sites above was written as `rule_on(rules_epoch, CURRENT_RULES_EPOCH)`
/// — the LIVE symbol, not a literal. Bumping this constant for a new wave
/// would have silently re-pointed every one of them at the new value too,
/// turning epoch-3 records into a moving target instead of a frozen one. The
/// fix: those six call sites now read `EPOCH_3_TABLE_RULES` (below), a
/// constant that never changes again, so `CURRENT_RULES_EPOCH` is free to
/// keep moving forward with each new wave gating against its OWN frozen
/// epoch number instead of this symbol. Wave 2's five family ports
/// (Lacerate, Utility Buff, Surge's own wave-2 gates, Ambush — Takedown
/// shipped 0 names) landed gating with the literal `4`, per that same
/// convention.
///
/// WAVE 2 STAMPING-GAP INCIDENT (04.09.): PR #671 bumped this constant to
/// `4` to RESERVE the epoch for wave 2 before any wave-2 rule existed. Every
/// `play_game()` in the window between that PR and the five family ports
/// landing (`rules-wave2-*`) stamped `rules_epoch: 4` with NONE of those
/// rules active — the Gen-2b corpus (41,997 records, recorded at main
/// `cf8831d1`) is exactly that window. Once the family ports landed gating
/// on the literal `4`, replaying Gen-2b against the new code silently
/// turned its records into a moving target: verified divergence tonight.
/// Freezing wave 2's gates at `4` (mirroring `EPOCH_3_TABLE_RULES` naively)
/// would PRESERVE the bug — `rule_on(4, 4)` stays `true` forever, so
/// Gen-2b keeps getting rules it was never recorded with. The fix bumps
/// this constant to `5` AND freezes wave 2's gates one past the poisoned
/// value, at `EPOCH_5_TABLE_RULES == 5` (below): a record stamped
/// `rules_epoch: 4` (Gen-2b included) now reads `rule_on(4, 5) == false` —
/// replaying exactly as it did before any wave-2 rule existed — while a
/// fresh header stamping the bumped epoch (`5`) reads `rule_on(5, 5) ==
/// true` and gets every wave-2 family. Every wave from here on must check,
/// before reusing a just-reserved epoch number for its gates, whether any
/// corpus was already stamped with it in the reservation window.
/// EPOCH 46 DISINTEGRATE REGEN (14.09., sweep E row `Disintegrate`): the
/// core's Regeneration split now refuses the heal for wounds of a weapon
/// whose Disintegrate entry carries `bypass_regen: true` (gf
/// blessed_sisters: `{ap_bonus: 2, condition: vs_armor, threshold: 3,
/// bypass_regen: true}`), the same scope the table applies —
/// the registry-driven WEAPON-rule arm of `unit::stamp_conditional_ap`
/// covers the carrying weapon's own profiles, both reaches,
/// facet-checked. The cond-ap stamp routes it (`unit.rs` — the entry's
/// `bypass_regen` rides the `CondAp` spec, the weapon-rules loop stamps the
/// rule NAME onto `ShootProfile::regen_bypass_rule` behind this gate), and
/// the two dice folds read it on the SAME seam the Bane family uses
/// (`dice.rs`'s `ignores_regen` union), logging the refusal the
/// Bane-in-Melee arm's way (main.gd:7175-7176). Below 46 the field stamps
/// empty and every recorded game replays byte-exact. `46` is one past every
/// existing stamp (44 = `EPOCH_44_SURGE_MARK`, #958; 45 reserved in flight
/// by the casterboost leg), and the value `CURRENT_RULES_EPOCH` is bumped to
/// in the same change. Every call site reads THIS constant, not the literal
/// `46` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_46_DISINTEGRATE_REGEN: u32 = 46;

/// The SURGE LOW window gate (14.09., STANDALONE_SWEEP_F_2026-09-14 row
/// `Great Sergeant`, DIVERGES on both layers vs the book): the registry
/// prints the plain auto-hit form with a widened window — `Surge |
/// bonus_hits_per_six=1, surge_low=5` (aof ogres / plague_disciples; aofr
/// too) — but BOTH stamp loops read `surge_low` only off `upgrades`
/// carriers (unit.rs `stamp`'s block 3b, ai_ev.gd's Boost loop), so the
/// printed 5-6 was dead data and the folds paid the natural 6s alone (the
/// table's board picture and the sim agreed on the same wrong read, so no
/// replay diverged — this is a book-fidelity fix, not a divergence one).
/// From 50 the plain Surge aliases stamp the entry's printed `surge_low`
/// (default 6 — an alias without the param stays a 6s rule) plus the
/// sentinel `surge_over_in` -1.0 (the entry prints no distance gate, melee
/// 0.0" included; the Boost's own default stays 9.0 in block 3b), and the
/// dice consumers pay the successful unmodified 5s behind their existing
/// strict `dist > surge_over_in` gate. Below 50 nothing stamps and every
/// recorded game replays byte-exact. `50` is one past every epoch present
/// at the rebase (49 in flight by the casterinterf leg; 48 =
/// `EPOCH_48_CASTER_BOOST`, #966; 47 = `EPOCH_47_RENDING_SHOOTING_AURA`,
/// #968), and the value `CURRENT_RULES_EPOCH` is bumped to in the same
/// change. Every call site reads THIS constant, not the literal `50` or
/// `CURRENT_RULES_EPOCH`.
pub const EPOCH_50_SURGE_LOW: u32 = 50;

/// The Defense(X) rating gate (14.09., STANDALONE_SWEEP_E_2026-09-14 row
/// `Defense`, TABLE-ONLY): the registry's Shielded-family rating entry — gf
/// common `Defense | primitive Shielded, defense_bonus_from_rating` (aofs/
/// aof/aofr/gff too) — drives the table's Shielded coverage read off the
/// rule's own rating (main.gd:5577-5593, `maxi(rating, 0)`), so the printed
/// Defense(X) saves X better against non-spell hits on the table. The core's
/// Shielded-alias walk listed only the five +1 names and no code read
/// `defense_bonus_from_rating`, so the sim gave a Defense(X) carrier nothing.
/// From 54 `unit.rs::shielded_alias_of` reads the entry BY NAME (the #489
/// lesson — never the bare primitive) and stamps the rating kind
/// (`ShieldedAlias::DefenseRating` plus the number on `Ctx::shielded_rating`),
/// folding +X into the SAME floored non-spell-only seam the five aliases use
/// (`combat::shielded_defense` through `Ctx::shielded_bonus`), with the
/// rules-must-log line naming the rating ("Defense(X): +X Defense vs
/// non-spell hits"). Below 54 the walk keeps its five-name answer and every
/// recorded game replays byte-exact. `54` is one past every epoch present at
/// the rebase (51 casterinterf landed #972; 52 groundedprot, 53 fortifiedaura
/// in flight; 50 = `EPOCH_50_SURGE_LOW`, #973), and the value
/// `CURRENT_RULES_EPOCH` is bumped to in the same change. Every call site
/// reads THIS constant, not the literal `54` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_54_DEFENSE_RATING: u32 = 54;


/// The UTILITY-KIND SPELL gate (14.09., CASTER_SEAM_2026-09-14.md row 5 +
/// port 3): the cast sub-phase's pick refused every non-damage/debuff kind
/// ("an effect kind the sim has no arithmetic for"), so all 56 castable
/// utility instances across the five spells_mechanics maps burned their pick
/// and tokens for nothing. From 52 `pick_cast` picks the MAPPED archetypes
/// (`spell::utility_archetype_of` — the terrain-hazard grants, the
/// fatigue-on-failed-morale flag and the attacker-side AP records, 47 of the
/// 56 instances) and `apply_cast_effect` stamps them; the 7 unmapped ones
/// (charging-scoped AP, forced displacement) still skip. Below 51 the kind
/// filter stands and every recorded corpus replays byte-exact.
pub const EPOCH_52_UTILITY_SPELLS: u32 = 52;
/// The GROUNDED PROTECTION gate (14.09., STANDALONE_SWEEP_F_2026-09-14 row
/// `Grounded Protection`, DIVERGES on both layers vs the book): the registry
/// entry `Regeneration | ignore_target=5, all_models=true,
/// terrain_within_in=1` (aof volcanic_dwarves / wood_elves; aofr, aofs) — the
/// "within 1 inch of terrain" condition is the rule's whole point, and BOTH
/// layers read `all_models` + `ignore_target` only (unit.rs `regen_targets`'s
/// alias wave, matching the table's regeneration choice), so the protection
/// applied in the open too. From 55 the alias wave's terrain-gated entries
/// (`terrain_within_in > 0`) hold their target ASIDE on `Ctx::regen_pending`
/// (below 56 the recorded flat fold replays byte-exact), and `sim::ctx_live`
/// resolves it per save moment on the snapshot's own `in_cover` — the
/// Shielded family's terrain-pending resolution, matching the table's
/// majority gate for that choice (`terrain::majority_in_cover`). Both
/// verdicts trace (rules-must-log). `55` is one past every epoch present at
/// the rebase (54 = `EPOCH_54_DEFENSE_RATING`, #976; 53 the fortifiedaura
/// leg in flight; 52 = `EPOCH_52_UTILITY_SPELLS`, #975; the reservation 52
/// lost two renumber races and moved to CURRENT+1 per the epoch rules), and
/// the value `CURRENT_RULES_EPOCH` is bumped to in the same change. Every
/// call site reads THIS constant, not the literal `55` or
/// `CURRENT_RULES_EPOCH`.
pub const EPOCH_56_GROUNDED_PROTECTION: u32 = 56;

/// The FORTIFIED AURA gate (14.09., sweep F — row `Fortified Aura`): the
/// aofs/gff aura entries ("Fortified Aura", "Guardian Boost Aura") are
/// themselves `Fortified`-primitive entries whose `lost_if_bearer_killed`
/// and `max_picks` were read by nobody — a fallen bearer left the squad at
/// AP(-1) for ever and the 3-pick cap never bound, on the table AND in the
/// sim. From 55 the base read (`ctx.fortified`) is demoted while no bearer
/// lives (the unit itself or an alive attached hero carrying the aura
/// name — a dead hero's list leaves `ProfileDyn.attached_hero_rules`, so
/// the statics rebuild sees the loss exactly when the table does), and the
/// core's own `aura_expand` fold grants the chain capped at `max_picks`,
/// refusing the pick past it; both trace under `NML_TRACE_RULES=1`
/// (`Fortified Aura: N picks -> <units>` / `Fortified Aura: bearer killed
/// -> benefit lost`). The aof spelling (`Aura Channel`, `grants`) carries
/// no knobs and is untouched. Below 55 nothing demotes and every recorded
/// game replays byte-exact. `55` is CURRENT+1 at the second rebase (the
/// first rebase took 53 one past every epoch then present, but the rebase
/// window then landed 52 = `EPOCH_52_UTILITY_SPELLS`, #975, and 54 =
/// `EPOCH_54_DEFENSE_RATING`, #976, skipping 53 — the gate refuses any new
/// constant below the live epoch, so the number moves to 55; 51 =
/// `EPOCH_51_CASTER_INTERFERENCE`, #972; 50 = `EPOCH_50_SURGE_LOW`, #973),
/// and the value `CURRENT_RULES_EPOCH` is bumped to in the same change.
/// Every call site reads THIS constant, not the literal `55` or
/// `CURRENT_RULES_EPOCH`.
pub const EPOCH_55_FORTIFIED_AURA: u32 = 55;

/// The PRECISION MARKERS gate (15.09., PRECISION_TEXT_2026-09-15 §3-§5 — the
/// trio's book text IS on disk, lifting the "no book text" blocker the
/// `EPOCH_23_INERT_MARKS` note names): the three placeholder "Utility Buff"
/// entries — Precision Spotter, Precision Tag, Precision Target — carried
/// `hit_mod: "X"`/`"Y"` placeholders nobody could read. From 61 they carry the
/// real shape (`bonus: "per_removed_marker" | "per_placed_marker"` plus
/// `markers`, the carried rule string's rating overriding the default 1) and
/// `unit.rs::utility_buffs_of` stamps it; placement is
/// `sim::tray_precision_markers` (Spotter: once per activation, 4+ on the
/// tray, 30", pool `State::spot_markers`; Tag: once per game, 24", pool
/// `State::tag_markers`; Target: once per game, 18", a PERSISTENT
/// attackers-side record — +markers for EVERY friendly attack, no spending,
/// the book text has no removal clause), consumption the volley's
/// (`sim::precision_markers_spend`, take-all — the table's own headless
/// policy). Below 61 the placeholders parse as hit_mod 0 and every recorded
/// game replays byte-exact. `61` is one past every epoch present at the
/// rebase (57 stealthbuild and 58 precisiondebuff in flight; 56 =
/// `EPOCH_56_GROUNDED_PROTECTION`, #976), and the value `CURRENT_RULES_EPOCH`
/// is bumped to in the same change. Every call site reads THIS constant, not
/// the literal `61` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_61_PRECISION_MARKERS: u32 = 61;

/// The CASTING MOD SNAPSHOT gate (16.09., D-MAGIC step 3): the spell-side
/// `effect.modifier.casting_mod` family (18 catalogue rows across gf/aof/
/// aofr/aofs/gff — "Sky Blaze", "Hex" & kin, kind "debuff", word-identical
/// text, registry numeric everywhere) finally lands in the CORE imagination.
/// Until now `modifier_of` dropped the field: a landed casting debuff priced
/// at EV 0 was still picked (best_spell_target accepts ev 0 > -1) but the
/// "scaled stamp on the target's mods" wrote NOTHING a cast roll could read.
/// From 62 the generic modifier arm writes `scale * casting_mod` into the NEW
/// `Mods.casting` snapshot slot (gated write: io.rs's `mods` record export
/// must stay byte-exact below the gate), and `casting_net_of` folds the
/// ROUNDED snapshot reading into the cast target next to the EPOCH_6
/// unit-rule ledger — the table's own round-at-read shape
/// (ai_spell.gd:105-130: `casting_net = round(mods.casting)`). A landed
/// debuff can never see its own caster (the snapshot walk reads only the
/// caster's own chain), so there is no self-feedback loop. Below 62 the slot
/// is never written and the fold adds nothing — every recorded corpus
/// replays byte-exact. `62` is one past every epoch present at the rebase
/// (61 = `EPOCH_61_PRECISION_MARKERS`), and the value `CURRENT_RULES_EPOCH`
/// is bumped to in the same change. Every call site reads THIS constant, not
/// the literal `62` or `CURRENT_RULES_EPOCH`. MIRROR HOLD: core-only PR —
/// `battle_sim.gd` has no casting snapshot slot yet, so bumping
/// `act_recorder.gd` here would stamp new table recordings 62 while their
/// replay never had the behaviour; the mirror bumps with the table-side port.
pub const EPOCH_62_CASTING_MOD: u32 = 62;

/// The MELEE HEIGHT gate (27.09., heights B1-b): OPR "Who Can Strike" (GF/AoF
/// Advanced Rules v3.5.1 p.9) reads "within 2” horizontally AND 4” vertically
/// of an enemy model" — `combat::striking_models` dropped the vertical half
/// (`s[1]`/`e[1]`) and let a unit standing on a 6" ruin floor strike (and be
/// struck by) infantry at the wall foot. From 63 `striking_models` also
/// requires `within_melee_height` (`combat::MELEE_VERTICAL_IN`, 4"). Below 63
/// the vertical filter is off. Every recorded corpus has y = 0 for every
/// model (Phase A/B1 do not move the AI), so no replay changes at any epoch
/// (L1, `PLAN_heights_2026-09-27.md`). `63` is one past every epoch present
/// at the rebase (62 = `EPOCH_62_CASTING_MOD`), and the value
/// `CURRENT_RULES_EPOCH` is bumped to in the same change. Every call site
/// reads THIS constant, not the literal `63` or `CURRENT_RULES_EPOCH`.
/// MIRROR HOLD: the table applies the melee-height rule unconditionally (it
/// is table truth, not a corpus-gated behaviour) and every recorded corpus
/// has y = 0, so `act_recorder.gd`'s `rules_epoch` mirror stays at 61 (the
/// casting-mod slot is still unported, see EPOCH_62_CASTING_MOD above); it
/// carries only its own
/// `EPOCH_63_MELEE_HEIGHT` constant for reference.
pub const EPOCH_63_MELEE_HEIGHT: u32 = 63;
/// The DEPLOYLARGE gate (F4, 27.09.): #1048 mirrored the table's whole-zone
/// forward respot for large bases (`deployment::deploy_place_id`) UNGATED,
/// so every corpus recorded before it re-deployed its large bases on replay
/// and the Gen-0 teacher corpus (epoch 0) parted at the first activation.
/// From 64 the respot fires; below it the section spot stands and every
/// earlier corpus replays byte-exact. Corpora recorded at 62/63 between #1048
/// (2026-09-22) and this gate carry the respot and replay without it.
/// MIRROR HOLD: core-only gate — the table runs `large_zone_search`
/// unconditionally and its recordings carry the deployed positions, so no
/// table replay re-runs the core deployment; `act_recorder.gd` stays at 61
/// (`EPOCH_62_CASTING_MOD` is unmirrored too, `EPOCH_63_MELEE_HEIGHT` held).
pub const EPOCH_64_DEPLOY_LARGE_RESPOT: u32 = 64;

/// The MELEE & MORALE TRUTH gate (27.09., wave 3 batch B): one epoch for the
/// batch's core behaviour changes. First item S1-02 (GF/AoF v3.5.1 p.10
/// SHAKEN UNITS: "Shaken units must stay idle, but may strike back counting
/// as fatigued"): from 65 a Shaken unit's melee ctx carries `fatigued`, so
/// its strike-back hits on unmodified 6s (`sim::ctx_of_melee`); the table's
/// strike groups carry the same flag. Below 65 a Shaken strike-back rolls at
/// its full Quality and every recorded corpus replays byte-exact. `65` is one
/// past every epoch present at the rebase (64 = `EPOCH_64_DEPLOY_LARGE_RESPOT`), and
/// the value `CURRENT_RULES_EPOCH` is bumped in the same change. Every call
/// site reads THIS constant, never the literal `65` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_65_MELEE_TRUTH: u32 = 65;

/// The PRECISION DEBUFF gate (15.09., the precision text sweep — row
/// `Precision Debuff`; gf Infected Colonies / Alien Hives, aof Deep-Sea
/// Elves / Dragon Empire / Kingdom of Angels / High Elves, word-identical
/// text, registry numeric in all five maps: `Utility Buff | hit_mod: -1,
/// range_in: 18, target: "enemy", once, needs_los`). The generic
/// utility-buff seam (`unit.rs::utility_buffs_of` -> `sim.rs
/// tray_utility_buff` -> `record_buff`, the #961 seam) stamps ANY
/// primitive-resolving entry from epoch 5 on, so this row rode UNGATED at
/// every epoch before it: from 58 the name is read explicitly — below 58
/// the entry stamps NOTHING (no utility-buff stamp, no record on any
/// ledger) and every corpus recorded before the bump replays byte-exact;
/// from 58 the seam's own enemy pick (best value inside the printed 18" in
/// line of sight) + record fold carry the once `hit_mod: -1` row, and the
/// fold names itself (`rules-must-log`: "Precision Debuff: -1 to hit on
/// <unit> until end of round"; the table's corresponding Utility Buff
/// battle-log line comes from `sim::tray_utility_buff`). `58` is one past every epoch present at
/// the rebase (57 in flight by the stealthbuild leg; 56 =
/// `EPOCH_56_GROUNDED_PROTECTION`, #974), and the value
/// `CURRENT_RULES_EPOCH` is bumped to in the same change. Every call site
/// reads THIS constant, not the literal `58` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_58_PRECISION_DEBUFF: u32 = 58;
pub const EPOCH_66_DISTANCE_TRUTH: u32 = 66;
/// The MARKERS & BURSTS gate (28.09., wave 3 batch D, D42 a): Piercing
/// Target's +AP(X) stands while the target lives (army-book v3.5.3, no
/// removal clause) instead of spending on the first volley like the rest of
/// the Piercing-Tag family — `piercing_tag_spend` reads
/// `State.piercing_tag_persistent[ti]`, set by the placement
/// (`tray_piercing_tag`) only for the "Piercing Target" name, itself gated
/// on this constant so a record below it keeps the old spend-whole reading.
/// `67` is one past every epoch present at the rebase (66 =
/// `EPOCH_66_DISTANCE_TRUTH`), and `CURRENT_RULES_EPOCH` is bumped to it in
/// the same change. Every call site reads THIS constant, never the literal
/// `67` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_67_MARKERS_BURSTS: u32 = 67;
/// D21 (S1-03), modifier arithmetic (wave 3 batch E): GF p.5 MODIFIERS — every
/// modifier is simply added to the roll and the new value counts as the final
/// result. From this epoch the save target is ONE sum (Defense - Shielded -
/// Guarded - Cover + AP) clamped once at `[2, 6]`; below it each -1 floors at
/// 2+ before the AP is added (Def 2+ in cover vs AP(1) saves on 3+). `68` is
/// one past `EPOCH_67_MARKERS_BURSTS`; every call site reads THIS constant.
pub const EPOCH_68_MODIFIER_SUM: u32 = 68;
/// B8 (stage-0 freeze 02.10.), the trainer's arena hero fold: from this epoch
/// `selfplay._deploy_arena` hands a host ONLY its own models (below it the host
/// also kept the joined hero's slice — a phantom model with no wound slot), and
/// the joined hero of an Ambush host waits dormant with it and drops with it
/// (below it the hero kept its wounds with no model on the table, and a Deadly
/// spill onto it panicked `land_deadly_wounds`). Py-side only, like
/// `EPOCH_7_TABLE_RULES`'s transport gate: the table's `BattleSim.capture`
/// always wrote one wound and one position per living model of THAT unit.
pub const EPOCH_69_HERO_FOLD: u32 = 69;
/// Tray-exact series (maintainer D151=B, 03.10.): from this epoch `Seams::tray_exact` is ON for
/// every fresh game: casualties come off in the table's chain-keeping order (S6), Takedown lands on
/// the attacker's pick as a unit of [1] (S7-S10), Guarded over 9" reaches Impact and the charged
/// side's melee saves, and Counter walks the joined chain. Below it every record replays the
/// core's old slot order and flags, byte-exact.
pub const EPOCH_70_TRAY_EXACT: u32 = 70;
/// #845 core half (Rapid Charge Mark): from this epoch `tray_vs_marks` records the Rapid Charge
/// Mark on the MARKED ENEMY (the entry's own scope and beneficiary), where `rapid_charge_mark_bonus_in`
/// reads it. Records stamped 66-70 were recorded while that writer was missing and replay byte-exact
/// with the legacy bearer-side once-grant. Every call site reads THIS constant, not `71`.
pub const EPOCH_71_RAPID_CHARGE_MARK: u32 = 71;
/// The 29.10.2026 play-test fixes (A1/A2/A4), the table's #1911/#1912/#1914 in the core and its
/// GDScript sim twins: from this epoch (A1) a printed Lacerate keeps the defender's Regeneration
/// roll (only Bane bypasses it), (A2) wounds that leave a unit at half strength or less trigger
/// the shooting morale test without a lost model, and (A4) a Deadly(X) wound against the
/// Regeneration family rolls all X dice before the model's cap (the EV prices the same). Below it
/// every record replays byte-exact. Every call site reads THIS constant, not `72`.
pub const EPOCH_72_PLAYTEST_RULES: u32 = 72;
/// The rules 3.6 wave (release 0.3.15, D-EPOCH): ONE epoch for the whole wave instead of one per
/// step. Every 3.6 behaviour change in the core and its GDScript twins gates on THIS constant, and
/// nobody bumps again inside the wave. Records stamped 72 or below replay with every 3.6 gate off.
/// Corpus recordings from main are frozen from this bump until the release tag, so no corpus mixes
/// half-ported 3.6 rules under one stamp. Every call site reads THIS constant, not `73`.
pub const EPOCH_73_V36: u32 = 73;
/// The AI's multi-model move pays every climb within its band (GF p.11, #2608 and its core port): from this epoch the
/// flow's coherency pull and untangle re-route, the solver leg, the distance-truth trim and the gate slack price the
/// climb (`CallOpts::climb_cost`, `MoveRules::world_ledges`). Records stamped 73 or below were recorded with the flat
/// trims and replay byte-exact. Every call site reads THIS constant, not `74`.
pub const EPOCH_74_CLIMB_COST: u32 = 74;
/// The core ports of three table rules repairs that landed in `scripts/main.gd` behind `EPOCH_73_V36` (#2612 Crossing
/// Strike volley keeps unit-level Shred, #2613 Protection Feat rolls once per game, #2615 Enhanced Shred forms pay on
/// unmodified 1s at any distance on shots and charges, never on a strike-back). The core gates them HERE so every
/// record stamped 74 or below, recorded while the core lacked them, replays byte-exact. Introduced inert: the three
/// ports read this constant in their own PRs. Every call site reads THIS constant, not `75`.
/// MIRROR HOLD: this PR stays out of `scripts/`; the table already applies all three rules from 73, so
/// `act_recorder.gd` must stamp 75 (one line plus its `EPOCH_75_TABLE_FIXES` constant) in the same merge sitting.
pub const EPOCH_75_TABLE_FIXES: u32 = 75;
/// Move fixes (maintainer decision E (a), 12.11.): three AI defects in one epoch. E1 core: the Great Musician +1" is
/// spent by the buffed unit's next move (`resolve_with`). E2 table: the AI spends its once-per-game Speed Feat only on
/// an activation that moves (`solo_controller.gd _act`). E3 table: Grounded Speed asks the majority of the unit, not its
/// first model (`move_bands_for_unit`). Records stamped 75 or below replay byte-exact. Every call site reads THIS
/// constant, not `76`. The recorder mirror (`act_recorder.gd`) stamps 76 in the same change.
pub const EPOCH_76_MOVE_FIXES: u32 = 76;
/// Charge cap (#183): a charging model whose gate-corrected, retraced trail outruns its band (12", or 6" over difficult)
/// stops at the farthest point of its correction that still fits; the declaration then tests that capped landing.
/// Records stamped 76 or below replay the uncapped charge trails byte-exact. Every call site reads THIS constant, not
/// `77`. The recorder mirror (`act_recorder.gd`) stamps 77 in the same change as `CURRENT_RULES_EPOCH`.
pub const EPOCH_77_CHARGE_CAP: u32 = 77;
/// Flier cut (#2827 core twin): a Flying unit's model whose end rests on forbidden ground (a container footprint, a wall
/// line) is cut back along its own route to the first rest-legal spot before the placement gate, instead of the gate
/// shortening the whole move. Records stamped 77 or below replay byte-exact. Every call site reads THIS constant, not
/// `78`. The recorder mirror (`act_recorder.gd`) stamps 78 in the same change.
pub const EPOCH_78_FLIER_CUT: u32 = 78;
/// FAB-A5 (#G3 port): the sim's shoot EV builds the defender with its `moved_round`/`round` stamp, so an Artillery
/// target that moved this round hands the shooter no -1 to hit (`sim::resolve_with`). Records stamped 78
/// or below replay byte-exact. Every call site reads THIS constant, not `79`. The recorder mirror stamps 79 with it.
pub const EPOCH_79_EV_MOVED_ROUND: u32 = 79;
/// Cumbersome in the rollouts (ai_03b): the Rust rollout policy menu (`Policy::policy_candidates`) gives a Cumbersome
/// unit only Hold or a plain Advance (GF 3.6 Cumbersome: Hold or Advance only, no shooting after a move; a unit that holds may shoot),
/// as the hand menu and the table's rollout candidates already do. Records stamped 79 or below replay byte-exact.
/// Every call site reads THIS constant, not `80`. The recorder mirror stamps 80 with it.
pub const EPOCH_80_ROLLOUT_CUMBERSOME: u32 = 80;
/// A Shaken unit's morale test fails without a die and spends no once morale buff: the table spends the
/// once-mods only after the die it throws (#2804), the core spent them at both `sim::tray_morale_step` and `sim::control_morale_passed` even for the
/// auto-failed test of an already Shaken unit (or of a dead Shaken host's unit). Records stamped 80 or below replay byte-exact.
/// Every call site reads THIS constant, not `81`. The recorder mirror stamps 81 with it.
pub const EPOCH_81_SHAKEN_KEEPS_MORALE_BUFF: u32 = 81;
/// Wound-ignore rules by name (#2595, `Ctx::bypass_skips_ignore`): a bypass (Bane, Rending, Unstoppable, ...) skips only the
/// roll of the rule named Regeneration (own, aura / buff granted, Medical Training); a unit whose ignore rule is anything else
/// (Self-Repair, Resistance, Plaguebound, Angelic Blessing, ...) still rolls the bypassed wounds with the rest. Before, the core
/// folded the whole family into one roll that a bypass skipped entirely. Records stamped 81 or below replay byte-exact. Every call
/// site reads THIS constant, not `82`. The recorder mirror stamps 82 with it.
pub const EPOCH_82_IGNORE_BY_NAME: u32 = 82;
/// Lone hero as the shot target (S1 shadow soak): a volley named at a host with no models left while a joined hero
/// lives is resolved against that hero - its Defense, its models for range and sight, its wounds - as the table does
/// ("Hero: X is the unit now — shots ... are measured and saved as the hero", `sim::resolve_with`); the
/// morale test still reads the chain (`morale_root`). Records stamped 82 or below replay byte-exact. Every call site
/// reads THIS constant, not `83`. The recorder mirror (`act_recorder.gd`) stamps 83 in the same change.
pub const EPOCH_83_LONE_HERO_TARGET: u32 = 83;
/// Differently named wound-ignore rules roll one after the other (#2595, `unit::lay_out_groups` and `dice::regen_batch`): the
/// core's `Ctx::regen_groups` hold the ignore rules by NAME (Regeneration first, then the most generous target, then the name), a
/// bypassed wound skips only the Regeneration roll and joins the pool at the first other group; before, the family was one roll at the
/// best target. Records stamped 83 or below replay byte-exact. Every call site reads THIS constant, not `84`. The recorder mirror
/// stamps 84 with it.
pub const EPOCH_84_IGNORE_GROUPS: u32 = 84;
/// The pooled target gate of a step-path volley lets through a target nobody sees when a living chain member's weapon carries an Indirect
/// that waives the sight test and reaches it (table twin `_solo_pick_overlay_target`, whose per-shot sight count ignores LOS for a weapon's
/// own Indirect; rules 3.6 SHO-01a: a Hold not kept loses the waiver where the entry says so). Before, a holding Artillery beast with an
/// Indirect gun fired nothing at a unit hidden behind a blocker, the table fired. Records stamped 84 or below replay byte-exact. Every
/// call site reads THIS constant, not `85`. The recorder mirror stamps 85 with it.
pub const EPOCH_85_INDIRECT_GATE: u32 = 85;
/// The played volley's modifier distance (Valiant gate, over-9" modifiers) counts only the model pairs within the vertical reach (3", `melee_vertical_in`),
/// and a unit with no pair in reach keeps the horizontal unit-centre distance: `sim::volley_distance_in` over `nearest_melee_gap_in`.
/// Before, a unit on a platform measured as close as the ground beside it (the soak's Hive Bond +1, table 4+ vs core 5+). Step path only. Records
/// stamped 85 or below replay byte-exact. Every call site reads THIS constant, not `86`. The recorder mirror stamps 86 with it.
pub const EPOCH_86_VOLLEY_HEIGHT_REACH: u32 = 86;
/// The table's Dangerous count of a move (`Move::execute_from`) reads the route the models WALKED: a gate that holds a model back at a
/// container or wall retraces its trail to the gated end, and a crossing the model never reached no longer costs a test. Before, the count read
/// the planned route, so S1's soak had a Mega-Giant held at its start (a 0.002" trail) roll 15 Dangerous dice the core never asked for. A table-side
/// epoch (the core has nothing to change: its landing already reads the walked trail); records stamped 86 or below replay the planned-route count.
/// The recorder mirror stamps 87 with it.
pub const EPOCH_87_WALKED_DANGEROUS: u32 = 87;
/// Split fire at a lone hero (S1 wide-gate prep): a split-fire group aimed at a host with no models left while a joined hero
/// lives is shot as that hero (`split_plan`), as the one-target volley is from `EPOCH_83_LONE_HERO_TARGET` and as the table
/// does for every group (`sim::split_plan`). Records stamped 87 or below replay byte-exact. Every call site reads THIS
/// constant, not `88`. The recorder mirror (`act_recorder.gd`) stamps 88 in the same change.
pub const EPOCH_88_SPLIT_LONE_HERO: u32 = 88;
/// Two profiles of one weapon share its sighted bearers (T-DUP-WEAPON-BEARERS): a unit that lists one weapon twice
/// (the Jesters' Atom Pistol x8 plain + x2 AP(1)) fires ONE die per sighted living bearer in total, not per entry.
/// `living_bearers` keys the kits by weapon NAME, so both entries read every bearer and the core double-counted
/// (8 sighted pistols rolled 8+8=16 dice where the table rolls 8). From this epoch the entries split the bearers in
/// order, each capped by its own copies, as the table does (`sim::sighted_profiles_of`, bearer key by weapon name).
/// Records stamped 88 or below replay byte-exact. Every call site reads THIS constant, not `89`. The recorder mirror
/// (`act_recorder.gd`) stamps 89 in the same change.
pub const EPOCH_89_SHARED_BEARERS: u32 = 89;
/// A hero joined to a unit rolls ONE Battleborn-family recovery with its host (T-JOINED-ONE-RECOVERY): the playout's
/// round boundary skips an attached hero and copies the host's result to it, as the table does (main.gd
/// `_solo_battleborn_recovery`, `_solo_mirror_shaken`). Before 90 the hero drew its own die and the pair could split.
/// Records stamped 89 or below replay byte-exact. The recorder mirror (`act_recorder.gd`) stamps 90 in the same change.
pub const EPOCH_90_JOINED_ONE_RECOVERY: u32 = 90;
/// A melee fatigues the unit's joined heroes with it (T-JOINED-HERO-FATIGUE, maintainer ruling 19.11.: a joined hero is
/// part of the unit): the core marks the host Fatigued at the charge and at the strike-back, and from 91 it marks every
/// attached hero too, as the table's `_solo_set_fatigued` does. Before 91 only the host index was set, so a joined hero
/// kept striking at full Quality while the table's hero struck on unmodified 6s. Records stamped 90 or below replay
/// byte-exact. The recorder mirror (`act_recorder.gd`) stamps 91 in the same change.
pub const EPOCH_91_JOINED_HERO_FATIGUE: u32 = 91;
/// The melee cause groups of Plan E land together (GMC1, GMC2, GMC3; each is a measured table-vs-core difference of the
/// melee matrix, and the table is the reference). From 92 on, on EVERY path (seeded and step):
///
/// GMC1: Regenerative Strength token wounds land before the strikes, so the Retaliate pool no longer counts them as
/// wounds taken (the table's `pools_before` snapshot); the Self-Destruct survival hits land in the table's casualty
/// order (`land_wounds_with(.., tray_exact)`, a wounded Tough model first).
///
/// GMC2: a moved model's charge endpoint converts through `to_world_f32` and an unmoved one keeps its world position
/// (`Move::execute`, matching the table's position plan); Melee Shrouding shortens the charge band (`melee_shroud_charge_in`).
///
/// GMC3: a unit-level Counter rule folds onto the melee profiles (the unit strikes first); a melee conditional AP reads
/// the target's state (Destructive); the weapon-seat `ranged_over_or_charge` rules (Havocbound, Piercing Warrior, the
/// Piercing Hunter seat) expand into the table's charge + ranged legs.
///
/// Records stamped 91 or below replay byte-exact. Every call site reads THIS constant, not `92` or
/// `CURRENT_RULES_EPOCH`. The recorder mirror (`act_recorder.gd`) stamps 92 in the same change.
pub const EPOCH_92_MELEE_CAUSES: u32 = 92;
/// Three changes of Plan G land together (each a measured table-vs-core difference; the table is the reference). From 93
/// on, on EVERY path:
///
/// DANGER_AVOID (#3090 part 2, plain moves only): the AI steps into Dangerous ground it could skirt. First, the
/// "destination is Dangerous, route straight in" exception reads the unit's own goal (its centre at the end of the rigid
/// move, base edge included), no longer any single model's rigid end point. Second, a plan that still crosses Dangerous
/// re-plans with the goal shifted sideways, perpendicular to the move (+1, -1, +2, -2, +3, -3, +4, -4 inches, + = right
/// of travel), and keeps the FIRST plan that crosses none. See `Move::execute_from`.
///
/// RULES_ALIAS (3.6 faction-folder aliases in the RULES registry; the spell-book twins landed ungated in #3098): an old
/// folder (`wormhole_/rift_daemons_of_*`, `saurian_starhost`) resolves its same-system 3.6 book's rules, so units that
/// gain their rules change outcomes; below 93 the old common-only read stays. Python reads it as
/// `nml_core.EPOCH_93_DANGER_RULES_RIDER`.
///
/// RIDER_OFF (the volley's LEGACY SPELL RIDER, `sim::resolve`, the `!seams.cast` branch): below 93 a seam-off volley by a
/// caster with spare tokens prices (and, on the dice path, pays for) the best affordable in-range damage spell inside the
/// shoot pick, a cast nobody makes: the table has no such rider (its casts are the planned ones, paid at plan time), so a
/// 4-token caster ended a plain volley at 3 tokens in the core against 4 at the table. From 93 the rider is off on EVERY
/// path (dice and expectation alike): the volley is the weapons only and spends no spell token. `seam_cast` ON never had
/// the rider, so its paths are untouched. The GDScript fallback planner (`BattleSim.resolve`) drops its own rider from
/// the same epoch.
///
/// Records stamped 92 or below replay byte-exact. Every call site reads THIS constant, not `93` or
/// `CURRENT_RULES_EPOCH`. The recorder mirror (`act_recorder.gd`) stamps 93 in the same change.
pub const EPOCH_93_DANGER_RULES_RIDER: u32 = 93;
/// The EPOCH 94 BATCH: thirteen table-vs-core differences that sat behind `PENDING_EPOCH_*` placeholders (all 94) are now one frozen
/// constant, and `CURRENT_RULES_EPOCH` is bumped to it in the same change. Records stamped 93 or below replay byte-exact. Every call site
/// reads THIS constant, not the literal `94` or `CURRENT_RULES_EPOCH`. The recorder mirror (`act_recorder.gd`) stamps 94 in the same change.
/// - FLYING_THROUGH: a Flying unit's route ignores the other units' spacing zones (the Traversal read); rest legality stays strict.
/// - VERSATILE_MODIFIED_HIT: the Versatile Attack pick is made inside the dice, on the first eligible shot's modified to-hit number.
/// - DEADLY_INLINE: a volley's Deadly weapons land inline; a target wiped by an earlier weapon lends no rules to the later ones.
/// - EXACT_STRIKER_LABELS: the unit-level Bane / Lacerate / Rending / Unstoppable scans match exact labels, not prefixes.
/// - HEIGHT: the core reads a generated board's tier heights (heightfield plan); a header with no `tiers` plays flat at every epoch.
/// - CASUALTY_TIES: the casualty order measures distance as the table's f32 `Vector2.length()`.
/// - HERO_MOVED_STAMP: a joined hero that walks with its host is stamped moved too.
/// - SHAKEN_MIRROR: a joined chain's Shaken flag follows the table's toggle and mirror; a lone hero reads its own flag.
/// - DEADLY_STOPS: a melee Deadly landing stops rolling ignore dice once the chain is dead.
/// - ZERO_MOVE_STAMP: a placement in which no model left its place keeps the chain's stamps.
/// - OWN_INDIRECT: an Indirect granted to the shooter's own unit is read (sight and the moved-penalty note).
/// - SLAYER_MARK_GRANT: the Slayer Mark's grant reaches the marked unit's attackers.
/// - MELEE_MARK_SCOPE: a melee-scoped Piercing Fighting Mark stays on the marked unit after a volley.
pub const EPOCH_94_PARITY_BATCH: u32 = 94;
/// The EPOCH 95 BATCH: five table-vs-core differences that sat behind `PENDING_EPOCH_*` placeholders (all 95) are now one frozen
/// constant, and `CURRENT_RULES_EPOCH` is bumped to it in the same change. Records stamped 94 or below replay byte-exact. Every call site
/// reads THIS constant, not the literal `95` or `CURRENT_RULES_EPOCH`. The recorder mirror (`act_recorder.gd`) stamps 95 in the same change.
/// - COVER_SCREEN: a unit shot at gets the Cover +1 Defense also when most of its models stand behind a sight blocker (`sight::screen`).
/// - VOLLEY_DEADLY_STOPS: a volley's Deadly wounds stop rolling ignore dice once the target's chain is dead (the volley twin of the melee one).
/// - VOLLEY_DEFENCE_DECLARED: a volley keeps the killed target's declared Defense for the weapons still to fire (Guarded, Shielded).
/// - SPELL_NO_STACK: the same spell does not stack; a second identical record refreshes the first.
/// - UPR_NEEDS_SHOT: no Unpredictable Shooter die for a volley in which no weapon is in reach.
pub const EPOCH_95_PARITY_BATCH: u32 = 95;
/// The EPOCH 96 BATCH: twelve table-vs-core differences that sat behind `PENDING_EPOCH_*`
/// placeholders (all 96) are now one frozen constant, and `CURRENT_RULES_EPOCH` is bumped to it in the same change. Records stamped 95 or
/// below replay byte-exact. Every call site reads THIS constant, not the literal `96` or `CURRENT_RULES_EPOCH`. The recorder mirror
/// (`act_recorder.gd`) stamps 96 in the same change.
/// - UNIT_IMPRECISE: a unit's own Imprecise folds its -1 into the shooting to-hit and names it (`unit::stamp_shot_modifier`).
/// - UNIT_BANE_ALIAS: a unit-level conditional Bane-family rule (Obliterate, Reap, Decimate, Fragment, Smash) reads like the weapon form.
/// - TAKEDOWN_SHOT_PER_MODEL: Takedown Shot's bonus group rolls one attack per living model of the bearer (`sim::takedown_shot_gate`).
/// - SPOTTER_ROLL_RECORD: the Precision / Piercing Spotter placement die pushes its roll record (the step driver no longer refuses it).
/// - ENHANCED_PRIMAL_NEEDS_PRIMAL: an Enhanced Primal grant on a member with no printed extra-attack form rolls no extras group.
/// - ENHANCED_ALWAYS_ALIAS: with a Stealth-family base and its Enhanced form both carried, the wider (any-range) window wins.
/// - ENHANCED_VINCI_ONE_PICK: Enhanced Vinci Tech makes ONE pick at any range instead of both arms past 9" and nothing inside.
/// - BANE_MARK: the Bane Mark rides the Utility Buff path; the next friendly attack on the marked unit gets Bane once.
/// - OUT_OF_REACH_NO_VOLLEY: a target-side range cut that leaves no weapon in reach builds no volley and spends nothing (`sim::cut_out_of_reach`).
/// - REVIVE_SPOT: Reanimation needs the rule on every standing chain model and places a restored model only on a legal spot.
/// - CONSOLIDATE_PLAN: a melee winner's consolidation aims where the table's round planner aims it when the transcript carries the inputs.
/// - HIT_AND_RUN_PLAIN: on a real board the Hit & Run step is the table's own fallback move away from the nearest enemy (`sim::tray_hit_and_run`).
pub const EPOCH_96_PARITY_BATCH: u32 = 96;
/// The EPOCH 97 BATCH: one table-vs-core difference that sat behind the `PENDING_EPOCH_WIPED_TO_HIT_DECLARED` placeholder (97) is now one
/// frozen constant, and `CURRENT_RULES_EPOCH` is bumped to it in the same change. Records stamped 96 or below replay byte-exact. Every call
/// site reads THIS constant, not the literal `97` or `CURRENT_RULES_EPOCH`. The recorder mirror (`act_recorder.gd`) stamps 97 in the same change.
/// - WIPED_TO_HIT_DECLARED: when a Deadly weapon of a volley kills the target's last model, the weapons still to fire keep the target's
///   to-hit penalties as declared (Stealth family, Evasive family, Aircraft, the Artillery target); the per-hit carrier reads
///   (Fortified, the Regeneration family) still drop (`Ctx::wiped` -> `keep_to_hit_of`).
pub const EPOCH_97_WIPED_TO_HIT_DECLARED: u32 = 97;
/// The EPOCH 98 BATCH: three outcome changes that sat behind the `PENDING_EPOCH_FIREFIGHT_CHAIN`, `PENDING_EPOCH_SKIRMISH_HERO` and
/// `PENDING_EPOCH_COMMAND_GAINS` placeholders (all 98) are now three frozen constants, and `CURRENT_RULES_EPOCH` is bumped to 98 in the
/// same change. Records stamped 97 or below replay byte-exact. Every call site reads these constants, not the literal `98` or
/// `CURRENT_RULES_EPOCH`. The recorder mirror (`act_recorder.gd`) stamps 98 in the same change.
/// - FIREFIGHT_CHAIN (the 3.6 Firefight book): a `gff` unit's coherency chain is 9 in, not 6 in; AoF: Skirmish keeps 6 in. Read only
///   through `rules::Book::chain_in_at`.
pub const EPOCH_98_FIREFIGHT_CHAIN: u32 = 98;
/// - SKIRMISH_HERO (the 3.6 Firefight and AoF: Skirmish books): every friendly Hero within 6 in lends its Quality to a morale test,
///   with no Tough minimum, and Heroes never join units, so the Blast cap counts the target unit alone. Read only through
///   `rules::Book::hero_aura_at`.
pub const EPOCH_98_SKIRMISH_HERO: u32 = 98;
/// - COMMAND_GAINS (table realism, every system): a rule-only upgrade (Banner, Musician, Sergeant, Great Banner) reaches its unit
///   from the selected option's `gains`, the way the table's `_apply_selected_upgrade_rules` reads a real Army Forge export. Read
///   only by the Python list loader (`list_to_profile._units_from_list`).
pub const EPOCH_98_COMMAND_GAINS: u32 = 98;
/// The EPOCH 99 BATCH: one outcome change that sat behind the `PENDING_EPOCH_SKIRMISH_BLAST` placeholder (99) is now one frozen
/// constant, and `CURRENT_RULES_EPOCH` is bumped to 99 in the same change. Records stamped 98 or below replay byte-exact. Every call
/// site reads THIS constant, not the literal `99` or `CURRENT_RULES_EPOCH`. The recorder mirror (`act_recorder.gd`) stamps 99 in the same change.
/// - SKIRMISH_BLAST (the 3.6 Firefight and AoF: Skirmish books): a Blast's hits spread over the target's side's units within 3 in,
///   each capped at its models; the neighbours roll their own saves, take wounds and test morale. Read only through
///   `rules::Book::blast_spread_in_at`.
pub const EPOCH_99_SKIRMISH_BLAST: u32 = 99;
/// The EPOCH 100 BATCH: one outcome change that sat behind the `PENDING_EPOCH_SKIRMISH_JUMP` placeholder (100) is now one frozen
/// constant, and `CURRENT_RULES_EPOCH` is bumped to 100 in the same change. Records stamped 99 or below replay byte-exact. Every call
/// site reads THIS constant, not the literal `100` or `CURRENT_RULES_EPOCH`. The recorder mirror (`act_recorder.gd`) stamps 100 in the same change.
/// - SKIRMISH_JUMP (the 3.6 Firefight and AoF: Skirmish books, Jumping): a drop of over 3 in and up to 6 in, or a gap, is a jump - one
///   die per inch at 2+, its height not counted toward the move; deeper drops stay refused. A failed jump falls: the falling model takes
///   the fall's wounds, lands at the foot of the drop and its activation ends. Read only by `activation::check_move` and
///   `activation::jump_dice_of`.
pub const EPOCH_100_SKIRMISH_JUMP: u32 = 100;
/// The EPOCH 101 BATCH: one outcome change that sat behind the `PENDING_EPOCH_SKIRMISH_PUSH` placeholder (101) is now one frozen
/// constant, and `CURRENT_RULES_EPOCH` is bumped to 101 in the same change. Records stamped 100 or below replay byte-exact. Every call
/// site reads THIS constant, not the literal `101` or `CURRENT_RULES_EPOCH`. The recorder mirror (`act_recorder.gd`) stamps 101 in the same change.
/// - SKIRMISH_PUSH (the 3.6 Firefight and AoF: Skirmish books, Pushing): a unit Shaken by an attack may be pushed by the attacker
///   (`activation::Input::Push`): on 4+ one model moves up to 2 in and the rest regroup within 1 in; pushed off 2 in or more it falls.
///   An activation that declares no push says so where one would hold. Read only by `sim.rs` (the push step after an attack).
pub const EPOCH_101_SKIRMISH_PUSH: u32 = 101;
/// The EPOCH 103 BATCH: two outcome changes that sat behind the `PENDING_EPOCH_CASUALTY_CHAIN` (102) and
/// `PENDING_EPOCH_COMMAND_BANNER` (103) placeholders are now two frozen constants, and `CURRENT_RULES_EPOCH` is bumped to 103 in the
/// same change. Records stamped 101 or below replay byte-exact; no record was ever stamped 102. Every call site reads these
/// constants, not the literals or `CURRENT_RULES_EPOCH`. The recorder mirror (`act_recorder.gd`) stamps 103 in the same change.
/// - CASUALTY_CHAIN (the 3.6 Firefight book, step 9c): the casualty order keeps a gff unit's chain at the Firefight 9 in
///   (`Book::chain_in_at`), where it kept the recorded 6 in while the movement chain was already 9 in (`EPOCH_98_FIREFIGHT_CHAIN`).
///   Read only by `casualty::chain_casualty_order`.
pub const EPOCH_102_CASUALTY_CHAIN: u32 = 102;
/// - COMMAND_BANNER (the AoF: Skirmish book, steps S4a/S4b, ruling D17): a command group's Banner (+1 to morale test rolls that
///   shooting or melee caused) reaches the units its profile picked (`Profile::command_picks`) while its bearer
///   (`State::cmd_bearer`) lives, and its own unit and the picks lose it when the bearer is killed; the Musician's +1 in on move
///   actions the same way. Read only by `sim.rs` (`command_banner` in the rolled morale test, `command_musician_in` in the move band).
pub const EPOCH_103_COMMAND_BANNER: u32 = 103;
/// The EPOCH 104 BATCH (plan O-FT-5, D5 satisfied 27.11.): the change that sat behind the `PENDING_EPOCH_TWO_BEARERS` (104)
/// placeholder is now one frozen constant, and `CURRENT_RULES_EPOCH` is bumped to 104 in the same change. Records stamped 103
/// or below replay byte-exact. The recorder mirror (`act_recorder.gd`) stamps 104 in the same change.
/// - TWO_BEARERS (KIT-BEARER-NAME, lead ruling 26.11.): each command upgrade lives with the model that carries it - the Musician
///   is lost only when ITS model dies (`State::cmd_musician`, named by the table from the model's equipment), where it rode
///   with the Banner's bearer. A list that names none keeps one bearer for both (the last model). Read only by `sim.rs`
///   (`musician_dead`).
pub const EPOCH_104_TWO_BEARERS: u32 = 104;
/// The EPOCH 105 BATCH (plan O-FT-5): the change that sat behind the `PENDING_EPOCH_ZONE_BASE_EDGE` (105) placeholder is now
/// one frozen constant, and `CURRENT_RULES_EPOCH` is bumped to 105 in the same change. Records stamped 104 or below replay
/// byte-exact. The recorder mirror (`act_recorder.gd`) stamps 105 in the same change.
/// - ZONE_BASE_EDGE (step 8b, the 3.6 books p.6 "fully within 12 in", every system): a deployment zone admits a model only
///   when its whole base is inside (centre + 8 rim points, `deployment::zone_admits_base`), where it tested the base centre
///   and a base overhung the line by up to one radius. Moves AI deployment spots in every system. Read only by
///   `deployment::zone_admits_base`.
pub const EPOCH_105_ZONE_BASE_EDGE: u32 = 105;
/// The EPOCH 106 BATCH (plan O-FT-5): the change that sat behind the `EPOCH_106_CORE_TIERS` (106) placeholder is now one
/// frozen constant, and `CURRENT_RULES_EPOCH` is bumped to 106 in the same change. Records stamped 105 or below replay
/// byte-exact (their terrain line has no `tiers`). The recorder mirror (`act_recorder.gd`) stamps 106 in the same change.
/// - CORE_TIERS (plan step 27-pre): the table hands the core a generated board's ledges - the `tiers` and `solid_cells` of
///   `boardgen::plain::to_plain` for the board on the table - so a table game's jumps, falls and climbs (and the AI's
///   moves) play on the board the player sees, where the core played a flat board. Read only by the recorder mirror
///   (`act_recorder.gd` `_tiers_for_line`); the core reads whatever terrain it is handed.
pub const EPOCH_106_CORE_TIERS: u32 = 106;
/// The EPOCH 107 BATCH (plan O-FT-5): the change that sat behind the `EPOCH_107_RUIN_LEDGES` (107) placeholder is now one
/// frozen constant, and `CURRENT_RULES_EPOCH` is bumped to 107 in the same change. Records stamped 106 or below replay
/// byte-exact. The recorder mirror (`act_recorder.gd`) stamps 107 in the same change.
/// - RUIN_LEDGES (plan step 27-pre-R, lead 26.11.): a free ruin's floors are ledges to the core - a model on a floor that
///   walks off it drops (`Terrain::slab_drops`), in the SAME walk-ordered edges as a tier board's cliffs, so the same bands
///   decide (a plain drop up to `LEDGE_CLIMB_MAX_IN`, a jump by `mv::jump::drop_kind`, else refused). Sight is unchanged.
///   Read only by `activation::cliff_drop_in`'s two callers (`check_move`, `jump_dice_of`).
pub const EPOCH_107_RUIN_LEDGES: u32 = 107;
/// The EPOCH 108 BATCH (plan O-FT-5): the change that sat behind the `EPOCH_108_BLAST_EVEN` (108) placeholder is now one
/// frozen constant, and `CURRENT_RULES_EPOCH` is bumped to 108 in the same change. Records stamped 107 or below replay
/// byte-exact. The recorder mirror (`act_recorder.gd`) stamps 108 in the same change.
/// - BLAST_EVEN (plan step 29a, ruling D-29-R1): the skirmish Blast spread splits the WHOLE attack's hits evenly over the
///   target and its units within reach (`dice::blast_split_at`), not each original hit on its own with the remainder always
///   on the target: 2 hits of Blast(3) over two units with room are 3 + 3, not 4 + 2; the remainder goes where the target's
///   owner picks (29b). A single hit, or no neighbour, lands as before. Only where a book spreads Blast (the skirmish books).
pub const EPOCH_108_BLAST_EVEN: u32 = 108;
/// The EPOCH 109 BATCH (the skirmish catalogue, first rows): the change that sat behind the `PENDING_EPOCH_SKIRMISH_SHOT_MODS` (109)
/// placeholder is now one frozen constant, and `CURRENT_RULES_EPOCH` is bumped to 109 in the same change. Records stamped 108
/// or below replay byte-exact. The recorder mirror (`act_recorder.gd`) stamps 109 in the same change.
/// - SKIRMISH_SHOT_MODS: the skirmish catalogues (`rules_mechanics_gff/aofs.json`) had no primitive for Precision Charge
///   (+1 to hit on the charge) or the unit-borne Imprecise (-1 to hit), so both never fired in a Firefight / AoF: Skirmish
///   game. Their rows, copied from the gf / aof sibling where the 3.6 army-book text reads the same, carry
///   `"since_epoch": 109` (`rules::Entry::since_epoch`).
pub const EPOCH_109_SKIRMISH_SHOT_MODS: u32 = 109;
/// The EPOCH 110 BATCH (maintainer 28.11.): the army books move from edition 3.6.0 to 3.6.1, and
/// `CURRENT_RULES_EPOCH` is bumped to 110. A catalogue row whose 3.6.1 text changed carries its new params in `"next"` with
/// `"since_epoch": 110` (`rules::Entry::next`), a 3.6.1 name no row had gets a `since_epoch` row, and the core's new conditions
/// read the 3.6.1 state: `Ctx::unmoved_this_round` (defensive rules: while the unit has not moved during its own activation
/// this round) and `Ctx::target_closest` (offensive rules: against the closest VALID target of this attack). Records stamped
/// 109 or below replay byte-exact. The recorder mirror (`act_recorder.gd`) stamps 110 in the same change.
pub const EPOCH_110_EDITION_361: u32 = 110;
/// The EPOCH 111 BATCH (the skirmish catalogue): the changes that sat behind the `PENDING_EPOCH_SKIRMISH_CATALOGUE` (111)
/// placeholder are now one frozen constant, and `CURRENT_RULES_EPOCH` is bumped to 111 in the same change. Records stamped
/// 110 or below replay byte-exact. The recorder mirror (`act_recorder.gd`) stamps 111 in the same change.
/// - The skirmish catalogues (`rules_mechanics_gff/aofs.json`) carried no row for most army-book rules their gf / aof
///   siblings automate, so those rules never fired in a Firefight / AoF: Skirmish game. The rows whose 3.6.1 skirmish text
///   reads word for word like the sibling's are copied from the sibling with `"since_epoch": 111`
///   (`tools/rules_mechanics_skirmish_rows.json`).
/// - A skirmish aura reaches its bearer's unit and up to two friendly units picked before the game (`rules::picked_auras`,
///   `Book::auras_pick_from`); a picked unit loses the rule when the bearer falls.
/// - Battle-Hardened joins the Valiant family (its 3.6.1 text is Valiant's).
/// - Self-play hands a Banner / Musician's picks to its core (zone deployment writes them, the header goes again).
pub const EPOCH_111_SKIRMISH_CATALOGUE: u32 = 111;
/// The EPOCH 112 BATCH (the skirmish texts): the changes that sat behind the `PENDING_EPOCH_SKIRMISH_TEXTS` (112)
/// placeholder are now one frozen constant, and `CURRENT_RULES_EPOCH` is bumped to 112 in the same change. Records stamped
/// 111 or below replay byte-exact. The recorder mirror (`act_recorder.gd`) stamps 112 in the same change. The skirmish
/// army books word some rules differently from their mass-battle siblings, and the rows follow the skirmish text:
/// - A buff or debuff that picks "up to 3" units instead of one (`max_targets` 3).
/// - Disintegrate / Melee Slayer / Obliterate read Tough(9) where the sibling reads Tough(3) (`threshold` 9).
/// - The remaining picking auras reach up to two friendly units picked before the game; Extended Buff Range reads the
///   skirmish hero link.
/// - Battle-Hardened counts only when most models in the unit have it.
pub const EPOCH_112_SKIRMISH_TEXTS: u32 = 112;
/// The EPOCH 113 BATCH (the zone layout and the charge close-in): the changes that sat behind the
/// `PENDING_EPOCH_ZONE_LAYOUT` and `PENDING_EPOCH_CHARGE_CLOSE_IN` (113) placeholders are now two frozen constants, and
/// `CURRENT_RULES_EPOCH` is bumped to 113 in the same change. Records stamped 112 or below replay byte-exact. The recorder
/// mirror (`act_recorder.gd`) stamps 113 in the same change.
/// - The deploy placer lays a loose unit out on the footprint its zone and spot checks tested (`deploy_footprint_offsets`)
///   instead of the fixed 5-per-rank, 4 cm grid, so every base stands in the zone it was checked against
///   (`deployment::place_deployed_models`).
/// - Every charging model closes in on the target by its own route, and the target piles in up to 3" (`mv::close_in`,
///   `mv::step::EPOCH_113_CHARGE_CLOSE_IN`); no charging model ends inside an enemy base.
pub const EPOCH_113_ZONE_LAYOUT: u32 = 113;
/// The EPOCH 114 BATCH (the arrival layout, the skirmish aura grants, the Delayed Action pass and the revive coherency):
/// the changes that sat behind the `PENDING_EPOCH_ARRIVAL_LAYOUT`, `PENDING_EPOCH_SKIRMISH_AURA_GRANTS`,
/// `PENDING_EPOCH_DELAYED_ACTION` and `PENDING_EPOCH_REVIVE_COHERENCY` (114) placeholders are now four frozen constants, and
/// `CURRENT_RULES_EPOCH` is bumped to 114 in the same change. Records stamped 113 or below replay byte-exact. The recorder
/// mirror (`act_recorder.gd`) stamps 114 in the same change.
/// - A unit arriving from reserve (Ambush, a reinforcement copy, a Spawn) stands on the footprint its arrival spot was
///   checked with (`deployment::place_arrived_models`) instead of the fixed 5-per-rank, 4 cm grid.
/// - The skirmish rows whose granted rule had no row in the skirmish books - Ravage Aura (gff Wormhole Daemons of Plague,
///   aofs Rift Daemons of Plague) and Increased Shooting Range with its Aura (gff Elven Jesters) - read their sibling's
///   mechanic and pick like the other skirmish auras (`rules_mechanics_skirmish_rows.json`).
/// - The core's alternation offers the Delayed Action pass (`pass_turn::EPOCH_114_DELAYED_ACTION`).
/// - A restored model's spot needs coherency by plain distance only (`mv::step::EPOCH_114_REVIVE_COHERENCY`).
pub const EPOCH_114_ARRIVAL_LAYOUT: u32 = 114;
/// The skirmish aura grants, frozen in the EPOCH 114 BATCH (`EPOCH_114_ARRIVAL_LAYOUT`).
pub const EPOCH_114_SKIRMISH_AURA_GRANTS: u32 = 114;
/// EPOCH 115 (the placed charge, MELEE DOOR-2): `CURRENT_RULES_EPOCH` is bumped to 115 and the recorder mirror
/// (`act_recorder.gd`) stamps 115 in the same change. Records stamped 114 or below replay byte-exact.
/// - A CHARGE transcript's `placed` entry (the player's drag) is the charge landing: the core makes no charge move of its
///   own and refuses a placement with no model in base contact (`sim::resolve_with`, `activation::step_activation`).
///   Below the epoch the placement is ignored and the core's own charge move stands (ff golden `g7_melee`, epoch 104).
pub const EPOCH_115_PLACED_CHARGE: u32 = 115;
/// EPOCH 116 (a joined hero's own Impact dice, MELEE-B1): `CURRENT_RULES_EPOCH` is bumped to 116 and the recorder mirror
/// (`act_recorder.gd`) stamps 116 in the same change. Records stamped 115 or below replay byte-exact.
/// - Impact(X) is rolled per model carrying it and a joined hero is a model of its unit (rules 3.6, Impact and Hero): on
///   a charge each living hero joined to the charger adds its own Impact / Heavy Impact dice to the host's pools
///   (`sim::impact_phase`). Below the epoch only the host's models roll.
pub const EPOCH_116_HERO_IMPACT: u32 = 116;
/// EPOCH 117 (the charged unit's Hit & Run step, one-core-melee M4a): `CURRENT_RULES_EPOCH` is bumped to 117 and the
/// recorder mirror (`act_recorder.gd`) stamps 117 in the same change. Records stamped 116 or below replay byte-exact.
/// - After a charge's melee (consolidation done, the charger's own step taken) the CHARGED unit takes its once-per-round
///   Hit & Run step when it is alive and every model carries Hit & Run or Hit & Run Fighter, then its Retreating Strike
///   (`sim::defender_step`). A transcript whose intent says `no_defender_step` (the charged unit's player drags it)
///   gets no step and one line. Below the epoch the charged unit never steps.
pub const EPOCH_117_DEFENDER_STEP: u32 = 117;
/// EPOCH 119 (the rule-sight seam; 118 is reserved by the move-door trim): `CURRENT_RULES_EPOCH` is bumped to 119 and the
/// recorder mirror (`act_recorder.gd`) stamps 119 in the same change. Records stamped 117 or below replay byte-exact.
/// - A rule gate that names line of sight (Surprise Attack, the Utility Buff picks, Spell Drain, the vs-target Marks, the
///   Precision Spotter pick, Re-Position Artillery's "has a shoot target", the 3.5.x Breath Attack) asks `sim::rule_sight`: with the live board
///   the core's per-model sight at the current positions (`sight::unit_sees`), else the door's `los` rows. Below the
///   epoch these gates read the `los_pairs` matrix alone, which no door capture sends, so they were open in the game.
pub const EPOCH_119_RULE_SIGHT: u32 = 119;
/// EPOCH 120 (the rest check's coherency span; 118 and 119 are taken by other lanes): `CURRENT_RULES_EPOCH` is bumped to
/// 120 and the recorder mirror (`act_recorder.gd`) stamps 120 in the same change. Records stamped 117 or below replay
/// byte-exact.
/// - REST_BOOK_CHAIN (AoF: Skirmish Advanced Rulebook 3.6.0, Unit Coherency: "within 6\" of all other models"): the rest
///   check `mv::legal::rest_illegal` (move door refusal, landing invariant, the post-melee position) judges a unit's
///   spread at its rules book's chain (`rules::Book::chain_in_at`) instead of a fixed 9", so an AoF: Skirmish unit spread
///   past 6" is out of coherency. Below the epoch every unit is judged at 9".
pub const EPOCH_120_REST_BOOK_CHAIN: u32 = 120;
/// EPOCH 121 (Reinforcement, the whole copy at its one moment; RULING 08.12.b): `CURRENT_RULES_EPOCH` is bumped to 121
/// and the recorder mirror (`act_recorder.gd`) stamps 121 in the same change (118-120 are taken by other lanes). Records
/// stamped 120 or below replay byte-exact. Army books 3.6.1: after a unit whose models all carry this rule is
/// destroyed and Ambushers have deployed, the owner may at the next round's start place one new copy wholly within 9"
/// of a table edge and more than 9" from enemy units.
/// - A copy is due only at the round start its promise names; a whole copy with no legal spot there is LOST (one trace
///   line), never kept for a later round (`rollout::reinforcement_arrivals`). Below the epoch it kept its date.
/// - A copy placed in the same beat blocks the next one with its real model bases, not one disc of its whole footprint.
/// - A carrier whose faction has no rules-map entry lands within 9" (the 3.6 band), not 12" (`unit::reinforcement_of`).
pub const EPOCH_121_REINFORCEMENT_WHOLE_COPY: u32 = 121;
/// EPOCH 122 (Re-Deployment by the book; 118-121 are taken by other lanes): `CURRENT_RULES_EPOCH` is bumped to 122 and
/// the recorder mirror (`act_recorder.gd`) stamps 122 in the same change. Records stamped 117 or below replay byte-exact.
/// - Re-Deployment (3.6.1 army books, the Commander upgrade): once all other units are deployed, apart from units
///   set aside, the owner may take up to two friendly units off the table and deploy them again; the players take turns
///   placing Re-Deployment units, beginning with whoever activates next. `deployment::redeployment_pass_from`
///   lets a side holding the rule re-place ANY of its units on the table (not only the carriers), up to its cap, both
///   sides, alternating from the side that activates next. Below the epoch only the carriers re-place, side 1 first.
pub const EPOCH_122_REDEPLOY_BOOK: u32 = 122;
/// EPOCH 123 (deployment without stacking; 120-122 are taken by other changes): `CURRENT_RULES_EPOCH` is bumped to 123
/// and the recorder mirror (`act_recorder.gd`) stamps 123 in the same change. Records stamped 119 or below replay
/// byte-exact.
/// - The AI's deployment spot search (`deployment::deploy_place_id_placed`) no longer drops every placed unit when the
///   zone has no spot clear of their footprint discs (the old rung 2 put every such unit on the same objective-near
///   spot, stacked): it searches against the placed models' real bases, and with no clear spot at all takes the spot
///   that overlaps the fewest placed bases, with a trace line. Units deploy wholly within the deployment zone
///   (GF/AoF 3.6.0); the book has no rule for an army that does not fit, so the overlap is the least possible and logged.
pub const EPOCH_123_PLACE_NO_STACK: u32 = 123;
/// EPOCH 124 (R-1, differently named extra-wound rules stack): `CURRENT_RULES_EPOCH` is bumped to 124 and the recorder
/// mirror (`act_recorder.gd`) stamps 124 in the same change. Records stamped 123 or below replay byte-exact.
/// - A weapon's Shred and a differently named Shred-family unit rule (Warbound, Violent, Infected,
///   Destroyer; GF/AoF 3.6.0, army books 3.6.1) are two rules, so both extra-wound triggers apply to a
///   blocking 1; only repeated instances of the same rule fail to stack (3.6.0, Rules priority & stacking
///   effects):
///   each such 1 now deals both extra wounds. Below the epoch the two paid as one roll. The unit rule "Shred" beside the
///   weapon's Shred is the same rule and still pays once.
pub const EPOCH_124_SHRED_STACKS: u32 = 124;
/// EPOCH 125 (the 3.6.1 shrouding gate reaches the shooters' reach; 124 is taken by another change): `CURRENT_RULES_EPOCH`
/// is bumped to 125 and the recorder mirror (`act_recorder.gd`) stamps 125 in the same change. Records stamped 123 or below
/// replay byte-exact.
/// - Ranged Shrouding / Shrouded (army books 3.6.1): while this unit has not activated and moved in the current round,
///   an enemy shooting at it has its range cut by 4", to at least 6".
///   `ctx_live` already cleared the rule for a moved target on the volley's save Ctx, but the shooters' reach (the
///   per-weapon sighted count `sighted_profiles_of`, the target-side cut `cut_out_of_reach`, the Indirect waiver gate and
///   the Artillery target test) read the static stamp, so a moved shrouded target still cut every shot. They now read
///   `sim::sight_def`, the same gate.
pub const EPOCH_125_SHROUD_SIGHT_LIVE: u32 = 125;
/// EPOCH 126 (the deployment transport fill as the table runs it): `CURRENT_RULES_EPOCH` is bumped to 126 and the recorder
/// mirror (`act_recorder.gd`) stamps 126 in the same change. Records stamped 125 or below replay byte-exact.
/// - Transport(X) (GF Core Rules v3.6.0): carries up to X friendly models, or Heroes of Tough(6) or less, and non-Heroes
///   of Tough(3) or less take 3 spaces apiece; a transport may deploy with its cargo already aboard. The core's
///   `deployment::deploy_begin` filled each transport counting one space per UNIT and left the filled cargo in the
///   deploying roster, so the cargo drew its own group, section and order slot and deployed as its own drop. It now
///   counts each unit's `UnitSpec::embark_spaces` (`transport_fill_spaces`, the table's `deploy_fill` door) and the cargo
///   leaves the roster before the groups are drawn - it rides its transport, as `SoloController.deploy_begin` does.
pub const EPOCH_126_DEPLOY_CARGO_ABOARD: u32 = 126;
/// EPOCH 127 (a base on a rotated grid finds the painted cells it stands in): `CURRENT_RULES_EPOCH` is bumped to 127 and
/// the recorder mirror (`act_recorder.gd`) stamps 127 in the same change. Records stamped 126 or below replay byte-exact.
/// - A base that reaches into a painted cell stands in that terrain.
///   `sight::Zone::holds` searched the cells a base touches by turning the base's two WORLD corners into the grid's frame
///   one by one, so on a rotated grid (the layout slider) the search box could miss a cell the base reaches into: the
///   model was not "in the wood" and could neither see out of it nor be seen into it. From 127 the base centre is turned
///   into the grid's frame first and the base's square is searched around it. Unrotated grids answer the same on both legs.
pub const EPOCH_127_ROTATED_GRID_CELLS: u32 = 127;
/// EPOCH 128 (the deployment coherency gate stands models at their height): `CURRENT_RULES_EPOCH` is bumped to 128 and
/// the recorder mirror (`act_recorder.gd`) stamps 128 in the same change. Records stamped 127 or below replay byte-exact.
/// - GF v3.6.0 Advanced Rulebook p.12, CLIMBABLE TERRAIN: when not every model in a unit can fit on top, models at
///   different heights may claim 3" coherency. The deployment finish (`settle_verdicts`,
///   `repair_deploy_coherency(_fixed)`, `repair_once_toward_forward`) linked every pair at 1" on the flat plane, so a
///   model on a ruin floor and one on the ground 2" away read as out of coherency and the repair pulled them together.
///   Each model now stands at `sight::surface_y_m`; a pair whose heights differ by more than 1" (short terrain up to 1"
///   is ignored, same page) links at 3" edge to edge. The "cannot fit at the top" condition is not modelled: any pair at
///   a different elevation links at 3", as the table's `CoherencyChecker` reads it.
pub const EPOCH_128_DEPLOY_COHERENCY_HEIGHT: u32 = 128;
/// EPOCH 129 (No Retreat rolls for the whole unit in an activation; 128 is taken by another change): `CURRENT_RULES_EPOCH`
/// is bumped to 129 and the recorder mirror (`act_recorder.gd`) stamps 129 in the same change. Records stamped 128 or below
/// replay byte-exact.
/// - No Retreat (army books 3.6.1): roll one die for every wound the unit has left to lose before destruction, and each
///   1-3 inflicts one wound on it; a joined Hero counts as part of that unit (GF/AoF Advanced Rulebook
///   3.6.0, Hero). A test inside an activation (`sim::tray_morale_for`) rolled only the host's wounds and landed them on the
///   host; from 129 it rolls the host's and its joined heroes' wounds (`morale_wounds_left`, as the morale doors always did)
///   and lands them host first, heroes last (`land_pool_wounds`; Tough assigns wounds to Heroes last).
pub const EPOCH_129_NO_RETREAT_UNIT: u32 = 129;
/// EPOCH 130 (the Speed Feat family): `CURRENT_RULES_EPOCH` is bumped to 130 and the recorder mirror (`act_recorder.gd`)
/// stamps 130 in the same change (129 is assigned to the No Retreat fix). Records stamped 129 or below replay byte-exact.
/// - Speed Feat: once per game when the unit moves, the owner may invoke it so every model in the unit that has the rule
///   gains +2" on Advance actions and +4" on Rush or Charge actions. Speed Feat Aura (GF / AoF): the bearer and its unit
///   gain Speed Feat; (GFF / AoFS): the bearer's unit and up to 2 friendly units chosen before the game gain Speed Feat.
///   The aura hands the unit THE Speed Feat: one spend per unit. GFF / AoFS register the aura entry as a
///   once-per-game Quick of its own, so the table spent it under the aura's name and the core's latch (the feat's own name
///   in `feats_used`) stayed open. From 130 the latch reads the family: a carried aura entry that grants the feat closes it.
/// - "you may use this rule": the spend is the player's choice. The endgame auto-spend (`rounds_left <= 2`) is the AI's
///   choice built into the band; from 130 it skips a human seat (`Seams::human_seats`, set per game by the table), whose
///   feat is spent through `NmlCore.speed_feat_spend`. AI seats and the search keep the auto-spend.
pub const EPOCH_130_SPEED_FEAT_FAMILY: u32 = 130;
/// EPOCH 131 (an AoF:R regiment loses its back row first; 129 and 130 are assigned to other changes): `CURRENT_RULES_EPOCH`
/// is bumped to 131 and the recorder mirror (`act_recorder.gd`) stamps 131 in the same change. Records stamped 130 or below
/// replay byte-exact.
/// - AoF: Regiments Advanced Rules 3.5.1 p.9, Remove Casualties: the defender removes one model from the back row for
///   every wound the unit has suffered. The table forms a regiment for every `aofr` unit and
///   its wound pool kills the rearmost models first (`Regiment.alive_mask_for_wounds`); the core ranked the casualties by
///   value and coherency (`casualty::chain_casualty_order`). From 131 an `aofr` unit's plain wounds land on its highest
///   capture slot first, each model soaking until it dies (`casualty::regiment_back_row`). A Takedown pick is untouched:
///   it "may pick any model in the target unit" (p.16).
pub const EPOCH_131_REGIMENT_BACK_ROW: u32 = 131;
/// EPOCH 132 (a GF Infiltrate Aura carrier arrives at Infiltrate's ring): `CURRENT_RULES_EPOCH` is bumped to 132 and the
/// recorder mirror (`act_recorder.gd`) stamps 132 in the same change. Records stamped 131 or below replay byte-exact.
/// - GF Dwarf Guilds 3.5.3 army book: the aura hands the bearer and its unit Infiltrate, so the drop uses a 3" gap
///   rather than Ambush's 9". The gf map fields the aura as an
///   `Aura Channel` granting Infiltrate; the arrival ring (`deployment::arrival_rings`) read only the unit's own rule names,
///   so a profile carrying the aura entry without the import's granted base kept the plain Ambush 9". From 132 the ring
///   reads the unit's Aura Channel grants too (own, item-granted or a joined hero's: `unit::aura_channel_hits`): 3".
///   The Repel Ambushers and Ambush Beacon rings are untouched.
pub const EPOCH_132_INFILTRATE_AURA_RING: u32 = 132;
/// EPOCH 133 (the Regroup gather is a legal action, as close as possible): `CURRENT_RULES_EPOCH` is bumped to 133 and the
/// recorder mirror (`act_recorder.gd`) stamps 133 in the same change. Records stamped 132 or below replay byte-exact.
/// - GF / AoF 3.6.0 Advanced Rulebook p.7 (coherency): a model out of coherency with its unit at the start
///   of its activation must spend an action to get back into coherency. On the same page, models stay in
///   coherency or as close as possible, no part of a base moves further than the total movement distance,
///   and models may never be within 1" of models from other units unless they are using a Charge action.
/// - The Regroup leg of `mv::step` (a torn unit asked to stay put, G4-C7b) answers the gather for ONE given action band:
///   the straggler pull stays capped by that band (and by the p.12 Difficult 6"), a pull stops short of 1" of every enemy
///   base (`gate::GateFlags::regroup_enemies`), and the gate keeps that best effort instead of the whole-unit shorten
///   back to the torn start, which moved nobody (parity sweep 10.12.: 95 of 510 torn units held where they stood). A
///   model the pull leaves overlapping a base (two band-capped stragglers) backs off along its own pull until clear.
///   Which action (Advance, or Rush when the Advance gather stays torn) is the AI's pick, not the core's.
pub const EPOCH_133_REGROUP_BEST_EFFORT: u32 = 133;
/// EPOCH 134 (a spell's scope-less Rapid Charge grant counts on the charge): `CURRENT_RULES_EPOCH` is bumped to 134 and
/// the recorder mirror (`act_recorder.gd`) stamps 134 in the same change. Records stamped 133 or below replay byte-exact.
/// - Army books 3.6 (no page), AoF Dark Elves "World of Pain" and GFF City Runners "Running Shock": the caster picks up
///   to two enemy units within 18" and in line of sight; friendly units gain Rapid Charge against them for the next
///   time it would apply. Rapid Charge: the model moves +4" on Charge actions. The spell rows record the grant on the
///   target with `beneficiary: "attackers"` and no `scope`; the core's charge read (`sim::rapid_charge_mark_bonus_in`)
///   counted only the Mark's `scope: "melee"` record. From 134 the scope-less spell record counts too.
pub const EPOCH_134_SPELL_RAPID_CHARGE: u32 = 134;
/// EPOCH 135 (a mission reserve arrives wholly inside its zone): `CURRENT_RULES_EPOCH` is bumped to 135 and the recorder
/// mirror (`act_recorder.gd`) stamps 135 in the same change. Records stamped 134 or below replay byte-exact.
/// - GF Advanced Rulebook 3.6.0 p.26 (The Rescue, Last Stand): a reserve "may place it within 12" of any table edge";
///   p.6 Deploying Armies: "places one unit fully within 12" of their table edge", which the Core Rules 3.6.0 write as
///   plain "within 12"" (lead ruling Q3 A1: one test for both seats, every base fully within). The AI's mission reserve
///   search (`deployment::arrive_one_plan`, self-play's `arrive_one(zones=...)`) tested the model centres against the
///   mission shape; from 135 every base stands wholly inside it (`zones_contain_base`), the human judge's test.
pub const EPOCH_135_MISSION_RESERVE_BASE: u32 = 135;
/// EPOCH 136 (the round-start order is the owner's): `CURRENT_RULES_EPOCH` is bumped to 136 and the recorder mirror
/// (`act_recorder.gd`) stamps 136 in the same change. Records stamped 135 or below replay byte-exact.
/// - GF / AoF Advanced Rulebook v3.6.0 p.13: when several special rules trigger together and their order is unclear,
///   if only one player's rules are involved, that player chooses the sequence. Growth places its marker "at the
///   beginning of each round if it's on the table and isn't Shaken" (army book 3.5.3); Battleborn / Steadfast recovery,
///   Ambush and Reinforcement arrivals happen at the same moment. A marker only helps its owner, so the
///   owner's order is recovery and arrivals first, growth last. Below 136 the growth sweep ran first (a unit that recovered
///   or arrived at that round start got no marker); from 136 `round::round_start_beats` names recovery -> Ambush ->
///   Reinforcement -> growth, the round-1 opening sweeps growth after the Rapid Ambush arrivals, and `io.rs` derives a unit
///   that arrived this round as swept.
pub const EPOCH_136_ROUND_START_ORDER: u32 = 136;
/// EPOCH 137 (the owner's wound picks finish the wounded Tough model; 134-136 are assigned to other changes):
/// `CURRENT_RULES_EPOCH` is bumped to 137 and the recorder mirror (`act_recorder.gd`) stamps 137 in the same change. Records
/// stamped 136 or below replay byte-exact.
/// - GF / AoF Advanced Rulebook 3.6.0 p.15, Tough(X): wounds keep going onto the unit's most-wounded Tough model until
///   it dies before any reach another Tough model, and Heroes take wounds last even when already hurt. The automatic
///   order and the Deadly picks already finish it (`casualty::casualty_order`
///   ranks a wounded body first; `sim::land_deadly_picked` forces the wound there). The owner's pool picks
///   (`sim::land_pool_picked`) landed wherever they named. From 137 a pick on another Tough model of the unit while the
///   unit's wounded Tough model stands is refused with the reason (`WoundChoice::bad`, the step API's `Refused`); the
///   wounded model is the same lead the Deadly picks are forced onto (`sim::wounded_tough_lead`). A joined hero's own
///   wounds force nothing (heroes last). The automatic order never picks against it: AI games are unchanged.
pub const EPOCH_137_TOUGH_OWNER_PICKS: u32 = 137;
/// EPOCH 138 (the generic "<X> Aura" grant; 137 is the last wound-assignment change):
/// `CURRENT_RULES_EPOCH` is bumped to 138 and the recorder mirror (`act_recorder.gd`) stamps 138 in the same
/// change. Records stamped 137 or below replay byte-exact.
/// - GF / AoF Advanced Rulebook 3.6.0: the import expands an "*X* Aura" to its base rule on the model and unit. The
///   expansion (`opr_army_manager.gd:_expand_auras` / `list_to_profile.py:_expand_auras`) already stamped the
///   bare base of ANY carried "<X> Aura" onto the unit and its heroes, and the table read it back generically
///   (`AiEv.aura_granted_rule`: strip " Aura"; an "Aura Channel" entry hands its `grants` verbatim). The core
///   expanded only its frozen twenty Aura-Channel names plus the fifteen Boost-Aura names, so an unlisted aura
///   ("Stealth Aura", "Evasive Aura", ...) was lost in the core. From 138 the core grants the base of every
///   carried "<X> Aura" (`unit::expand_generic_aura`); below 138 the old listed-name read is kept byte-exact.
pub const EPOCH_138_GENERIC_AURA: u32 = 138;
/// EPOCH 139 (a lone joined hero activates once its host is wiped out; 138 is the generic aura grant):
/// `CURRENT_RULES_EPOCH` is bumped to 139. Records stamped 138 or below replay byte-exact.
/// - GF Advanced Rules v3.5.1 p.14: a joined hero whose host unit is wiped out "fights on alone" — the hero IS the
///   unit now. `SoloController.is_eligible` (solo_controller.gd:561-571) lets that lone hero activate on its own; the
///   core's `State::can_activate` refused every joined hero (`attached_to[i].is_some()`), which stranded a living hero
///   for the rest of the game (NML-1087). From 139 a joined hero with a dead host is eligible; a hero with a living
///   host is still refused (it acts inside the host), so exactly one of host/hero can activate.
/// - MIRROR: the table's `SoloController.is_eligible` already lets the lone hero activate, so `act_recorder.gd`
///   stamps 139 in the same change.
pub const EPOCH_139_LONE_HERO_ACTIVATES: u32 = 139;
/// EPOCH 140 (mixed-wounds Reanimation reads standing max wounds from the tail of `wounds_max` and aligns automatic
/// restores to their own max-wounds slots, #4293): `CURRENT_RULES_EPOCH` is bumped to 140. Records stamped 139 or
/// below replay byte-exact.
/// - `reanimation_entries` previously read standing slot `m` from `wounds_max[m]` instead of `wounds_max[d + m]`
///   (`d = wounds_max.len() - wounds.len()`), inflating the pool and over-healing Tough(1) survivors behind fallen
///   Tough(3) casualties. From 140, standing slots read the tail `wounds_max[d + m]`.
/// - Automatic restores (Phase B) keep each restored casualty in a slot whose `wounds_max[d' + m]` holds it and keep
///   `restored_of` aligned with each casualty's own wounds and spot, so ascending casualties (`[1, 3, ...]`) never
///   land a Tough(3) top-up on a Tough(1) slot.
/// - MIRROR: `act_recorder.gd` stamps 140 in the same change.
pub const EPOCH_140_REANIMATION_TAIL_WOUNDS: u32 = 140;
/// EPOCH 141 (rules-3.6 Indirect lifts sight-blocker cover on Takedown picks while keeping terrain cover, #1937):
/// `CURRENT_RULES_EPOCH` is bumped to 141. Records stamped 140 or below replay byte-exact.
/// - `takedown_pick_info_after` previously collapsed terrain cover and per-model sight-blocker screening (`hidden`)
///   into a single bool, so `resolve_volley_with_pick_label` could not lift sight-blocker cover on Takedown picks
///   under held rules-3.6 `Indirect` or an `Indirect` mark while keeping terrain cover.
/// - From 141, terrain cover and per-model sight-blocker cover stay separate: held 3.6 `Indirect` (and `Indirect`
///   marks) lifts sight-blocker cover on Takedown picks (and logs the lift line), while terrain cover stays and moved
///   `Indirect` lifts nothing.
/// - MIRROR: `act_recorder.gd` stamps 141 in the same change.
pub const EPOCH_141_TAKEDOWN_INDIRECT_SCREEN_LIFT: u32 = 141;

/// After a human solo arrival, refresh all live bases and enemy rings before the next computer landing.
/// Earlier recordings keep the single centre disc and the enemy rings from the start of the phase.
pub const EPOCH_142_SOLO_ARRIVAL_BLOCKERS: u32 = 142;

/// Hotseat and online alternate successful Ambush placements. A pass still ends the side's offers this round.
pub const EPOCH_143_AMBUSH_ALTERNATION: u32 = 143;

/// GF / AoF Advanced Rulebook v3.6.0 p.14 (Scout), p.25 (mission deployment gates) and the v3.6.1 army books'
/// Vanguard: the live AI deployment door (`NmlCore.deploy_place`) picks the enemy bases a unit measures against as
/// whole-side deployment does (`place_turn`): all of them under mission gates, else non-Scout ones for a Scout and
/// non-Vanguard ones for a Vanguard unit. Earlier recordings keep the Scout-only filter.
pub const EPOCH_144_DEPLOY_PLACE_ENEMY_FILTER: u32 = 144;

/// GF Dark Elf Raiders and Alien Hives army books v3.6.1 (unpaginated): Piercing Frenzy counts up to two enemy units
/// the unit fully destroyed, Regenerative Strength counts the wounds the model ignored without a cap, and each rule
/// reads only its own balance. Earlier recordings keep one shared Growth balance for both rules.
pub const EPOCH_145_GROWTH_BALANCES: u32 = 145;

/// GF and AoF Core Rules v3.6.1, p. 1. Earlier recordings keep the legacy centroid pullback.
/// Post-melee charger separation moves straight back the minimum legal distance reaching >= 1" from all
/// living enemies (extending past 1" when wrapped by defender pile-in), or the largest legal backward gap
/// when blocked ("if possible"). Human `post_melee` validation accepts that minimum separating distance.
pub const EPOCH_146_POST_MELEE_SEPARATION: u32 = 146;

/// GF v3.6.1 army books (Dark Elf Raiders, Human Inquisition), Martial Prowess and Inquisitorial Agent:
/// the once-per-game allowance counts the qualifying units at game start, including reserves, so a
/// casualty does not shrink it. Earlier recordings keep the count of living carriers.
pub const EPOCH_147_MARTIAL_PROWESS_START: u32 = 147;

/// GF v3.6.1 Robot Legions, Unstoppable when Shooting Aura ("This model and its unit get Unstoppable on its weapons when
/// shooting"): the aura covers the bearer and its unit without a range pick, while a bearer in the joined unit lives.
/// Earlier recordings keep the 0" friendly pick that missed the host.
pub const EPOCH_148_JOINED_SHOOTING_AURA: u32 = 148;

/// GF v3.6.1 army books, Quick Shot (and Quick Shot Aura, which grants it): the unit may shoot after a Rush. From 149 a
/// human Rush intent that declares a shot passes when the unit carries the rule, printed or granted, and the shot names
/// the rule in the battle log. Earlier recordings keep the blanket refusal of every shot after a Rush.
pub const EPOCH_149_HUMAN_QUICK_SHOT: u32 = 149;

/// GF v3.6.1 Dark Elf Raiders, Martial Prowess ("if all models in this unit have this rule"; Human Inquisition,
/// Inquisitorial Agent alike): from 150 every living joined hero must carry the rule too, checked at setup and again
/// at use. Earlier recordings ignore the joined heroes' rules.
pub const EPOCH_150_MARTIAL_PROWESS_MEMBERS: u32 = 150;

/// GF/AoF v3.6.1 army books, Hit & Run, Hit & Run Shooter, Hit & Run Fighter and Harassing ("after shooting" or "being in
/// melee"): from 151 the step needs a weapon that fired (an all-miss volley counts) or a melee that took place; without
/// one the unit stays put and the log names why. Earlier recordings step on the declared action alone.
pub const EPOCH_151_HIT_AND_RUN_ATTACK: u32 = 151;

/// GF Core Rules v3.6.1 pp.1-2, Aircraft and Shaken: from 152 an Aircraft unit adds 30" to its Advance, and a Shaken
/// Aircraft flies only those 30". Earlier recordings keep the ordinary Advance allowance.
pub const EPOCH_152_AIRCRAFT_ADVANCE: u32 = 152;

/// GF Dark Brothers / Dark Prime Brothers 3.6.1, Darkborn: from 153 both reach penalties (-4" shooting reach, -2"
/// charge, 6" floor) apply when most living models of the unit have the rule. Earlier recordings keep the all-models gate.
pub const EPOCH_153_DARKBORN_MAJORITY: u32 = 153;

/// GF Core Rules v3.6.1 p.2, Aircraft: from 154 an Aircraft flight ignores units and terrain on its way and where it
/// ends, Aircraft may only Advance, and they cannot charge, be charged or engage in melee. Earlier recordings keep the
/// ground checks.
pub const EPOCH_154_AIRCRAFT_PASSAGE: u32 = 154;

/// GF/AoF Advanced Rulebook v3.6.0 p.26, Smash & Grab: from 155 a revealed trap deals 2D3 hits (two raw D6
/// halved up). Earlier recordings draw one D6+1 die.
pub const EPOCH_155_TRAP_HITS: u32 = 155;

/// GF/AoF Core Rules v3.6.1, Dangerous Terrain + Regeneration: from 156 Regeneration rolls before allocating
/// Dangerous Terrain wounds (and spends a once-only Regeneration grant when terrain causes wounds). Earlier
/// recordings allocate terrain wounds without a Regeneration roll.
pub const EPOCH_156_DANGEROUS_REGENERATION: u32 = 156;

/// GF/AoF Core Rules v3.6.1, Indirect: from 157 Indirect waives line of sight and Sight-Blocker cover only on a
/// declared Hold action (a stationary Advance or Rush is not a Hold). Earlier recordings keep the zero-move waiver.
pub const EPOCH_157_INDIRECT_DECLARED_HOLD: u32 = 157;

/// GF/AoF Advanced Rulebook v3.6.0 p.5, Measuring Distances: from 158 an Aircraft's post-flight volley checks the
/// closest living base-edge gap rather than unit centres. Earlier recordings keep the centre check.
pub const EPOCH_158_AIRCRAFT_VOLLEY_EDGE_GAP: u32 = 158;

/// GF/AoF Advanced Rulebook v3.6.0 p.5, Measuring Distances: from 159 range and proximity (spells, conduits,
/// boosts, interference, batteries, Mend, utility buffs, Spotter, reposition, no-dice reach, Retreating Strike,
/// closest-valid bonus, Instinctive) run between the closest living bases. Earlier recordings keep centre distances.
pub const EPOCH_159_CLOSEST_BASE_MEASURING: u32 = 159;

/// GF/AoF Core Rules v3.6.1, Caster(X): from 160 a cast payment must spend at least the spell's value before rolling.
/// Earlier casts keep their planned spend.
pub const EPOCH_160_CAST_UNDERPAID: u32 = 160;

/// GF/AoF Core Rules v3.6.1, Impact(X): from 161 a Fatigued charger rolls no Impact or Heavy Impact dice in melee EV
/// estimates (`combat::impact_ev`, matching `dice::impact_pools_with`). Earlier recordings keep the legacy estimate.
pub const EPOCH_161_FATIGUED_IMPACT_EV: u32 = 161;

/// GF/AoF Advanced Rulebook v3.6.0 p.12, Climbable Terrain: from 162 the move gate and activation Regroup check allow
/// 3" coherency between models whose standing heights differ by more than 1". Earlier recordings keep the flat 1" link.
pub const EPOCH_162_ELEVATION_COHERENCY: u32 = 162;

/// GF/AoF Core Rules v3.6.1, Hero: from 163 a joined hero and its host count as one unit for base-contact engagement
/// in `mv::legal::rest_illegal`. Earlier recordings keep the per-unit check.
pub const EPOCH_163_JOINED_ENGAGED: u32 = 163;

/// GF/AoF Advanced Rulebook v3.6.0 p.11, Climbable Terrain: from 164 sandbox solid pieces, container boxes/cells
/// without wall segments, and walkable floor slabs up to 3" tall join `world_ledges_of` and zero-remaining climbs stop
/// `LEDGE_STOP_IN` short of the edge. Earlier recordings keep the walls-and-ladders ledge set.
pub const EPOCH_164_CLIMB_LEDGES: u32 = 164;

/// GF v3.6.1 Spell Accumulator & Spell Conduit + Core Rules v3.6.1 Hero & Caster: from 165 batteries lend only through
/// a caster of another friendly unit within 12" (within 18" of the casting model) and same-unit or Shaken conduits are
/// excluded as cast origins. Earlier recordings keep the 12" lend to the casting unit and exact-unit exclusion.
pub const EPOCH_165_SPELL_LENDER_UNITS: u32 = 165;

/// AoF Core Rules v3.6.1 Brace(X) + Advanced Rulebook v3.6.0 p.13 Stacking Effects: from 166 Brace(X) stacks across
/// living carriers of the unit and its joined heroes (`Ctx::brace_cut`). Earlier recordings keep the single best X.
pub const EPOCH_166_BRACE_STACKS: u32 = 166;

/// AoF v3.6.1 Human Empire army book, Good Fighter: from 167 the `human_empire` faction row grants +1 to melee hit
/// rolls (joining goblins, halflings and shadow_stalkers). Earlier recordings keep no row.
pub const EPOCH_167_HUMAN_EMPIRE_GOOD_FIGHTER: u32 = 167;

/// GF / GFF / AoF / AoFS v3.6.1 army books ("Shifting Form", "Aether-Cloud Rune", "Burn the Heretic"): from 168
/// utility token-drain spells remove up to 2 spell tokens from the target enemy unit (host first, then living joined
/// heroes in join order, floor 0) and reserve those 2 spell tokens at risk so the target may not spend them to
/// interfere (excess tokens remain spendable; other enemy casters interfere normally). Earlier epochs keep the
/// pre-drain utility behaviour byte-exact.
pub const EPOCH_168_SPELL_TOKEN_DRAIN: u32 = 168;

/// GF Soul-Snatcher Cults v3.6.1 Deep Hypnosis and AoF Vampiric Undead v3.6.1 Seductive Invocation: from 169 a hit of
/// either spell runs the Mind Control morale test and 6" straight-line push (`spell::UtilityArchetype::PushOnFailedMorale`,
/// once per round per target). Earlier recordings keep the cast without an effect.
pub const EPOCH_169_MORALE_TEST_SPELLS: u32 = 169;

/// GF v3.6.1 DAO Union, Coordinated Aggression, and AoF v3.6.1 Dragon Empire, Ancestral Guidance: from 170 a cast
/// leaves an attackers-side once-record on each picked enemy unit; the next friendly volley against it shoots with
/// AP(+1) or as if its weapons had Indirect. Earlier recordings cast both without an effect. (Epoch 171 is unused.)
pub const EPOCH_170_MARKED_TARGET_SPELLS: u32 = 170;

/// GF / AoF Core Rules v3.6.1 p.11 Difficult Terrain: from 172 the stateless no-session drag check unifies with the solo
/// core's drop check (`unit::drag_difficult_override`: Aircraft ignores Difficult terrain and a Difficult Terrain debuff
/// caps clear ground). Earlier epochs keep the Strider / Flying override only.
pub const EPOCH_172_DRAG_DIFFICULT_UNIFY: u32 = 172;

/// GF / AoF Core Rules v3.6.1 Indirect, granted against a marked enemy unit by Indirect Mark, Triangulation Bots and
/// Nature's Guidance: from 173 the next friendly volley shoots as native Indirect weapons, so both sight and sight-blocker
/// cover waivers need a declared Hold. Earlier recordings waive both for any volley, moved or not.
pub const EPOCH_173_INDIRECT_MARK_HOLD: u32 = 173;

/// Firefight / AoF: Skirmish army books v3.6.1 and Core Rules v3.6.1 Immobile: from 174 the 38 gff and 28 aofs rows
/// (Stealth, Surge, Shred, Versatile, Havocbound, Regeneration/Knightborn/Angelic Blessing aliases, Targeting Visor /
/// Buccaneer, Shrouding family and Immobile) read their sibling's 3.6.1 edition (`next` in
/// `assets/solo/rules_mechanics_{gff,aofs}.json`; the maps are hand-maintained in the repo). Earlier
/// gff / aofs recordings keep the 3.5.3 skirmish reads.
pub const EPOCH_174_SPINOFF_361: u32 = 174;

/// AoF: Skirmish Advanced Rules v3.6.1 p.6 Deployment: the roll-off winner picks any table edge (the Core
/// sheet says the long table edge, but Advanced outranks it). From 175 the side setup may pick any of the four
/// table edges; earlier epochs and every other system keep the long edge.
pub const EPOCH_175_AOFS_DEPLOY_ANY_EDGE: u32 = 175;

/// GFF / AoFS v3.6.1 army books: the rows the skirmish-only factions never got. Each "Enhanced X (Aura)" is the 3.6 name of
/// the faction's 3.5.3 "X Boost (Aura)" row, read as its GF / AoF twin with the same text; the partial rows (Purge, Smash,
/// Fragment, the picking auras, ...) copy the same rule's row from another faction (the
/// `assets/solo/rules_mechanics_{gff,aofs}.json` maps are hand-maintained in the repo). From 176 the rows answer and
/// the name seams below read the new names; earlier recordings
/// keep the rules unmodeled.
pub const EPOCH_176_SPINOFF_ROWS: u32 = 176;

/// AoFS v3.6.1 Saurians, Reliable when Shooting ("Hana, Deadly Sniper"): the model's ranged weapons count as Reliable. From 177 the
/// catalogue row answers and `UnitStatic::build_for` stamps every ranged profile Reliable, the volley log naming the rule; earlier
/// recordings keep the rule unread.
pub const EPOCH_177_RELIABLE_WHEN_SHOOTING: u32 = 177;

/// GF Advanced Rulebook v3.6.0 :615-621 and AoF: Regiments Advanced Rules v3.6.1 :1120-1128 (Dangerous Terrain):
/// if any model in a unit moves into or through Dangerous terrain, the entire unit takes the test, rolling as many
/// dice as the wounds it would take to destroy the unit. Below this epoch a consolidation keeps its per-model
/// count; from it a consolidation uses the same whole-unit test as every other move at `EPOCH_73_V36`.
pub const EPOCH_178_CONSOLIDATE_DANGEROUS_UNIT: u32 = 178;

/// GF / GFF / AoF / AoFS / AoFR v3.6.1 Core Rules, Caster(X): once per activation, before attacking, a caster may
/// try casting one or more spells, with only one try per spell. From 179 the core records each caster's tried spells
/// in per-activation `State::spells_tried`, refuses a repeat in the same activation (within one transcript or across
/// successive `Input::Casts` calls on the session state), and reports tried spells to the table picker. Earlier
/// recordings keep the pre-179 behaviour byte-exact.
pub const EPOCH_179_CASTER_ONCE_PER_SPELL: u32 = 179;

/// GF Advanced Rules v3.6.0 / AoF / AoF: Regiments Advanced Rules v3.6.1, Takedown: "pick any model in the target unit
/// ... resolve as if it was a unit of [1]" (the book's example: a Stealth Hero in a unit without Stealth, -1 to hit).
/// From 180 the Takedown choice also offers the target's joined Heroes (after the host slots), and the pick is resolved
/// with its OWN Stealth and OWN Defense (a unit of [1] overrides the Hero's "unit Defense" clause). Earlier recordings
/// pick host models only, at the unit's Stealth and Defense.
pub const EPOCH_180_TAKEDOWN_HERO: u32 = 180;

/// GF Advanced Rulebook v3.6.0 / AoF Advanced Rulebook v3.6.0 p.14 (Hero: a joined Hero is part of the unit) and p.15
/// (Tough: Heroes are assigned wounds last). From 181 a charge or a volley NAMED at a joined Hero whose host still has
/// living models engages the HOST's unit (`sim::combat_unit`), and the log names the rule. Below 181 only the
/// `hero_last` header knob redirects it, which the table never stamps, so the Hero fought and took the hits alone
/// (acceptance defect, 19.12.). Earlier recordings keep that.
pub const EPOCH_181_JOINED_HERO_TARGET_HOST: u32 = 181;

/// Berserker Frenzy (GF: Firefight v3.6.1, Berserker Clans): up to two enemy units in sight within 18"; the next friendly
/// melee against each gets AP+1, once. From 182 the marked-target grant `spell::MARK_AP_MELEE` lands
/// (`spell::mark_since_epoch`): the record on each picked unit belongs to its next friendly melee attacker and is spent by
/// that melee only. Below 182 the grant never lands, so every earlier recording replays byte-exact.
pub const EPOCH_182_GFF_MELEE_MARK: u32 = 182;

/// The casualty pick keeps the group coherent (GF / AoF Core Rules v3.6.1 p.1 Coherency) for
/// every group of three or more bodies. `casualty::chain_casualty_order` skipped the pick for a unit of two models without
/// counting its joined Heroes, so two models with a joined Hero lost the middle model and split. From 183 the short cut
/// counts the whole group (host models plus joined Heroes); below 183 every recording replays its order.
pub const EPOCH_183_CHAIN_CASUALTY_COUNT: u32 = 183;

/// Cursed Stride and Summoned Vipers (one enemy unit in sight within 18" counts as being in Dangerous Terrain
/// once), Aura of Pestilence and Desert Storm (the same, Difficult Terrain), GF, GF: Firefight, AoF, AoF: Skirmish v3.6.1. From
/// 184 the table's cast (`sim::tray_spell_effect`) leaves the once-mark `spell::terrain_mark_of` names, and a carried terrain
/// once-mark (`mods::terrain_once_mark`) is spent by the move that applies it (`sim::spend_terrain_marks`), never by an attack
/// on either side. Below 184 the cast lands without effect and the sim's mark waits for the unit's next attack, as recorded.
pub const EPOCH_184_TRAY_TERRAIN_MARK: u32 = 184;

/// Terrifying Fury and Searing Heat (GF, GF: Firefight, AoF, AoF: Skirmish v3.6.1: one enemy unit in sight
/// within 18" takes a morale test; failed = Shaken, as every failed morale test, and Fatigued). From 185 the table's cast
/// (`sim::tray_cast`) rolls that test on the target's tray through the Fatigue Debuff's own `fatigue_test_on`; below 185 the
/// cast lands without effect, as every earlier recording did.
pub const EPOCH_185_TRAY_FATIGUE_TEST: u32 = 185;

/// Corrode Weapons (GF, AoF v3.6.1: up to two enemy units in sight within 18" lose AP(1) when shooting, once),
/// Elemental Form (GF: Firefight, AoF: Skirmish v3.6.1: up to three friendly units within 18" get AP(+1) in melee, once) and
/// Psy-Emowerment (GF: Firefight v3.6.1: up to three friendly units within 18" get AP(+1) when attacking, once). From 186 the
/// table's cast (`sim::tray_spell_effect`) leaves the own-weapon AP once-record `spell::utility_ap_once` names, the table's
/// record carries the same `ap_mod`, and the attack that uses it names the spell; below 186 the cast lands without effect.
pub const EPOCH_186_TRAY_AP_ONCE: u32 = 186;

/// The solo opponent places its own objective markers by the Solo & Co-op procedure (GF / AoF Advanced
/// Rulebook v3.6.0 p.59, GF: Firefight / AoF: Skirmish Advanced Rules v3.6.1 p.56, Objectives Set Up): a rolled one of six
/// equal cells of the allowed area, its centre, or a move toward a second rolled cell just far enough to be legal
/// (`objectives::generate_solo`). Below 187, and on a human's turn, the seeded legal draw places the marker as recorded.
pub const EPOCH_187_SOLO_OBJECTIVE_SQUARES: u32 = 187;

/// The solo opponent picks its next activation by three deployment-edge sections (GF / AoF Advanced
/// Rulebook v3.6.0, GF: Firefight / AoF: Skirmish Advanced Rules v3.6.1, Solo & Co-op "Activation Order"): a D3 picks
/// one of three equal sections along the AI's deployment-zone edge, an empty section passes clockwise, a die picks the
/// unit (`ai_sections::pick`). The v3.5.1 overlay that activated Counter units last in their section is in no 3.6 book
/// and ends here. Below 188 the table's two halves split at the table's centre line, its D6 and that overlay stay.
pub const EPOCH_188_AI_ACTIVATION_SECTIONS: u32 = 188;

/// A picking skirmish aura's recipients (GF: Firefight / AoF: Skirmish Advanced Rules v3.6.1, the
/// "<X> Aura" text: the bearer's unit and up to two friendly units picked before the game get X). A picked unit carries
/// "<X> (aura)" (`rules::AURA_GRANT_MARK`); where the faction's map holds no row for the bare X (Bravery, Courage,
/// Increased Shooting Range, Rapid Charge, Precision Fighter, Shred when Shooting) the grant read nothing, and an Aura
/// Channel's rated grant (Ravage Aura -> Ravage(+1)) lost its rating. From 189 `unit::apply_picked_aura_grants` reads the
/// grant through the bearer's own aura row (or its rated `grants`); below 189 every recipient replays as recorded.
pub const EPOCH_189_SKIRMISH_AURA_RECIPIENTS: u32 = 189;

/// The Raid, The Rescue and Last Stand (GF / AoF Advanced Rulebook v3.6.0 p.26, GF: Firefight /
/// AoF: Skirmish Advanced Rules v3.6.1 p.24, Attack & Defend Missions): the defender sets up the one marker within 12" of the table centre, so a solo AI
/// defender places it there by the Solo & Co-op objective procedure (`objectives::solo_disc_spot`). Below 190 the
/// marker stands on the exact centre, as recorded. VIP Escort (same pages): the defender sets up its marker within 6"
/// of any table edge, so a solo AI defender places it by the same procedure over that band (`objectives::solo_band_spot`);
/// below 190 it starts at the middle of its own edge, 3" in, as recorded.
pub const EPOCH_190_MISSION_MARKER_SPOTS: u32 = 190;

/// Smash & Grab (Attack & Defend): the defender sets up all D3+2 objective markers, overriding the
/// general alternating placement, so `placed_by` names only the defender and a solo AI defender
/// places every marker by the Solo & Co-op Objectives Set Up procedure (`objectives::generate_solo_for`).
/// Below 191, Smash & Grab keeps the legacy alternating `placed_by` and seeded legal draw.
pub const EPOCH_191_SMASH_GRAB_DEFENDER_PLACES: u32 = 191;

/// A Takedown volley NAMED at a joined Hero asks its pick over the host's unit (GF v3.6.1 p.2, Hero and
/// Takedown: pick any model in the target unit; GF / AoF Advanced Rulebook v3.6.0 p.14: shots at a joined Hero hit its
/// host's unit, `EPOCH_181_JOINED_HERO_TARGET_HOST`). `activation::takedown_choice` resolves the named key through
/// `sim::combat_unit`, so the host's slots and its joined Heroes are offered to the shooter's owner. Below 192 the pick
/// reads the named Hero alone and the core's automatic pick stands, as recorded.
pub const EPOCH_192_TAKEDOWN_JOINED_HERO_PICK: u32 = 192;

/// GF/AoF Core Rules v3.6.1, Unstoppable ("ignores all negative modifiers to this weapon which are
/// not from this model's special rules"): an Unstoppable weapon (own rule, or a live shooting grant
/// such as Unstoppable when Shooting Aura or Unstoppable Mark against the target) ignores the target's
/// Aircraft -12" range cut and Ranged Shrouding range cut. Below 193 every ranged weapon keeps both cuts.
pub const EPOCH_193_UNSTOPPABLE_RANGE_CUTS: u32 = 193;

/// A picking skirmish aura ends with its bearer for the deployed picks only (GF: Firefight / AoF:
/// Skirmish 3.6.1 army books, the picking auras: "If this model is killed, picked models that are deployed lose the
/// rule"). From 194 a pick that is not on the table when the bearer's chain falls (in reserve, Ambush, not yet arrived)
/// keeps "<X> (aura)" when it arrives (`rules::drop_fallen_aura_grants_at`, the table's `AuraPicks`); below 194 every
/// pick loses it, as recorded.
pub const EPOCH_194_AURA_RESERVE_PICKS_KEEP: u32 = 194;

/// Two v3.6.1 static unit rules that the rules map modeled but the core did not read.
/// (1) Brute Courage (GF: Firefight Brute Coalitions, AoF: Skirmish Brute Clans, Battleborn primitive): a Shaken unit
/// where most models carry it rolls its 4+ round-start recovery die in `unit::battleborn_recover_target_of` /
/// `rollout::battleborn_recovery_roll`. (2) Thrust in Melee (GF / GF: Firefight Voidspace Stalkers and common, Thrust
/// primitive): every melee weapon profile of the unit stamps `thrust` (and `thrust_alias` for the charge log line) in
/// `UnitStatic::build_for`. Below 195 both rules stay unread so earlier recordings replay unchanged.
pub const EPOCH_195_V361_UNREAD_UNIT_RULES: u32 = 195;

/// The 3.6.1 "<X> Buff" grants the core dropped are read (army books 3.6.1, GF / GFF Voidspace Stalkers
/// Counter in Melee Buff and Enhanced Shadowborn Buff, GF / GFF Human Defense Force Bane in Melee Buff; no page): a live
/// "Counter in Melee" grant makes a charged unit strike first, a live "Bane in Melee" grant gives its melee weapons Bane,
/// and a live "Enhanced Shadowborn" grant keeps a Shadowborn unit's range cut after it moved (`buff_grants`). Below 196
/// the records are stamped and spent as recorded, and nothing reads them.
pub const EPOCH_196_V361_BUFF_GRANTS: u32 = 196;

/// A picking skirmish aura picks its units before the first unit deploys (GF: Firefight / AoF: Skirmish
/// army books v3.6.1, the "<X> Aura" text: the units are picked before the start of the game). Below 197 every pick is
/// the nearest placed friendly unit at deployment end, so a picked unit could never deploy by a deployment rule
/// (Infiltrate, Ambush). From 197 `rules::deployment_aura_picks` takes the AI's picks of every picking aura before
/// deployment: up to the row's picks of the highest-cost friendly units without the grant, ties by unit key; a confirmed
/// human choice leaves unused slots empty; gff Infiltrate Aura (older row form) picks from 197.
pub const EPOCH_197_AURA_PICKS_BEFORE_DEPLOYMENT: u32 = 197;

/// Live rule grants (`Rending`, `Shred`, `Unstoppable`) honour the record's phase scope
/// (`"shooting"` reaches shooting only, `"melee"` reaches melee only, `""` and `"attacking"` stay both-phase) in
/// `sim::ctx_live` and `sim::ctx_live_vs`, and AoF: Skirmish Outskirt Raiders `Surge when Shooting Aura` honours its
/// `shooting_only` flag in `unit.rs` and `estimate.rs`. Below 198 the scope-blind grant reads and unscooped Surge walk
/// replay unchanged.
pub const EPOCH_198_GRANT_SCOPE: u32 = 198;

/// Quick Shot Mark lets a friendly unit that Rushes shoot only a marked enemy once (spending the
/// mark and naming it in the battle log); Increased Shooting Range Buff (GF / GF: Firefight) and Increased Shooting
/// Range Mark (GF: Firefight Mega Corps) grant +6" shooting range once. The range half of Versatile Reach (+4" when
/// shooting) reaches every shot of its carrier. A Fortified in the ten GF: Firefight / AoF: Skirmish books with a picking
/// Fortified Aura counts wherever it stands, printed or picked (`fortified_aura_by_pick`); before, only the carrier's own
/// unit had it. Two different rules of a defender that each give enemies -1 to hit both count (Core Rules v3.6.1: only
/// instances of the SAME rule do not stack; `Ctx::hit_rules`); before, the best one alone. In an activation or a Surprise Attack the
/// core asks a person's seat (`Seams::human_seats`) by itself who tests morale and which model takes No Retreat's wound; before, only
/// where the transcript named the question. One living bearer of Repel Ambushers gives the ring to its whole joined unit
/// (`deployment::arrival_rings_joined`). A move is measured whole against terrain (`Terrain::way_crosses`). Below 199 all of it stays unchanged.
pub const EPOCH_199_MARK_GRANTS: u32 = 199;

pub const CURRENT_RULES_EPOCH: u32 = 199;
/// Reserved block for the AoF: Regiments rules. Numbers 200-239. Every constant is pending: nothing is live until a
/// release moves CURRENT_RULES_EPOCH past it and renames it to EPOCH_<n>_*. A Regiments gate is double-locked: this
/// epoch AND a formed regiment block on the unit. A shared rule fixed for Regiments takes a number
/// in the block with the epoch lock only. A reserved constant whose rule is NOT merged when CURRENT_RULES_EPOCH
/// passes it must be renumbered above CURRENT_RULES_EPOCH in its own PR, or its gate would be live from its first
/// commit. Other pending gates take numbers below the block; the assert below breaks the build if a bump reaches it.
pub const AOFR_EPOCH_BLOCK_START: u32 = 200;
const _: () = assert!(CURRENT_RULES_EPOCH < AOFR_EPOCH_BLOCK_START);
/// Pending (AoF: Regiments): a Hero joined to a regiment stands in its front row when it fits (`deployment::regiment_block_slots`).
pub const PENDING_EPOCH_AOFR_HERO_FRONT_ROW: u32 = 200;
/// Pending (AoF: Regiments): a regiment moves as one block. `plain_move` lands a block on a pose the block check admits,
/// its models in their slots (`mv::block`). Below 201 the loose-model move stays byte-identical.
pub const PENDING_EPOCH_AOFR_BLOCK_MOVE: u32 = 201;
/// Pending (AoF: Regiments): only models with the target in their front arc shoot (`regiment::shooting_arc`).
pub const PENDING_EPOCH_AOFR_FRONT_ARC_SHOOTING: u32 = 202;
/// Pending (AoF: Regiments): a regiment deploys as one block (`deployment::BlockSpec`), and one placed by hand is judged as one
/// (`deployment::block_too_close`).
pub const PENDING_EPOCH_AOFR_BLOCK_DEPLOY: u32 = 203;
/// Pending: a loose unit's Vanguard move asks the finish's judge, as a block's does (`deployment::unit_may_stand`): no base on
/// a wall or on an opposing Vanguard unit.
pub const PENDING_EPOCH_LOOSE_VANGUARD_JUDGE: u32 = 268;
/// Reserved (AoF: Regiments): a regiment arriving from ambush is placed at the table edge. Nothing reads it yet.
pub const PENDING_EPOCH_AOFR_AMBUSH_EDGE: u32 = 204;
/// Pending (AoF: Regiments): a block charges as one block, as `regiment_move::charge_end` answers it: into base contact by a
/// legal way, then flush on the facing that held most of its front row, or on the next one, or the target turns onto it. No
/// model of a block snaps, closes in or piles in. Below 205 the loose-model charge stays byte-identical.
pub const PENDING_EPOCH_AOFR_CHARGE_ALIGN: u32 = 205;
/// Pending (AoF: Regiments): only the models in a regiment's two striking rows strike in melee (`sim::strikers_in_rows`).
pub const PENDING_EPOCH_AOFR_FRONT_ROWS_STRIKE: u32 = 206;
/// Pending (AoF: Regiments): a regiment charged in its flank or rear neither strikes back nor strikes first with Counter
/// (`regiment::strikes_back`). Below 207 it strikes whatever side was hit.
pub const PENDING_EPOCH_AOFR_NO_SIDE_STRIKE_BACK: u32 = 207;
/// Pending (AoF: Regiments): a melee total adds the enemy's full rows (`regiment::melee_rows`). Below 208
/// the plain wound count stays byte-identical.
pub const PENDING_EPOCH_AOFR_FULL_ROWS: u32 = 208;
/// Pending (AoF: Regiments): a regiment charged in its flank tests morale at -1 after that melee, at -2 from the rear
/// (`regiment::flanking_morale`). Below 209 the roll stays byte-identical.
pub const PENDING_EPOCH_AOFR_FLANK_MORALE: u32 = 209;
/// Pending (AoF: Regiments): impact hits come from a regiment's two striking rows (`sim::stamp_impact_models`).
pub const PENDING_EPOCH_AOFR_IMPACT_ROWS: u32 = 210;
/// Pending (AoF: Regiments): only the bearers in a regiment's two striking rows brace, and only against a charge into its
/// front (`sim::brace_in_rows`, `ChargeClosest::hits_front`).
pub const PENDING_EPOCH_AOFR_BRACE_FRONT: u32 = 211;
/// Pending (AoF: Regiments): Parry rolls only against a unit that charges into the front (`Ctx::parry_front_only`, from the
/// `front_only` of the rule's row). Below 212 a Parry weapon rolls against every strike.
pub const PENDING_EPOCH_AOFR_PARRY_FRONT: u32 = 212;
/// Pending (AoF: Regiments): a regiment whose enemy is gone after a melee turns up to 180 degrees or moves up to 3" as one
/// block (`sim::owner_step`). Below 213 its models consolidate one by one. Also from 213 each member of a block answers with
/// its own Flying for the Dangerous Terrain test (`sim::over_dangerous`).
pub const PENDING_EPOCH_AOFR_POST_MELEE_PIVOT: u32 = 213;
/// AoF: Regiments Advanced Rules v3.6.1 p.12. A Shaken regiment may turn during idle recovery.
pub const PENDING_EPOCH_AOFR_SHAKEN_PIVOT: u32 = 214;
/// Pending (AoF: Regiments): a charging block that parts from its enemy steps straight back with its facing kept
/// (`sim::solve_post_melee_separation`), and its owner is not asked.
pub const PENDING_EPOCH_AOFR_RIGID_SEPARATION: u32 = 215;
/// Reserved (AoF: Regiments): the regiment rules follow the 3.6.1 edition. Nothing reads it yet.
pub const PENDING_EPOCH_AOFR_EDITION_361: u32 = 216;
/// Reserved (AoF: Regiments): spells act on regiments. Nothing reads it yet.
pub const PENDING_EPOCH_AOFR_SPELLS: u32 = 217;
/// Pending (AoF: Regiments): the Artillery target penalty's "most models" answer is read from the
/// living joined unit (host plus living attached Heroes) in `sim::ctx_live`; this is a shared 3.6.1 rule, so the gate
/// is the epoch lock only. Below 218 the static profile-build stamp stays byte-identical.
pub const PENDING_EPOCH_AOFR_ARTILLERY_MOST_MODELS: u32 = 218;
/// Pending (AoF: Regiments): the Regiments army books 3.6.1 print `Defense(X)` as the old Armor rule
/// (the Armor alias: Defense X+, Armor's rule id), so from 219 an aofr `Defense` whose map row reads the Armor
/// primitive sets the save to X+ (`unit::armor_rule`) instead of folding +X as the Shielded kind. Other systems keep
/// "+X to Defense rolls". Below 219 the old aofr +X read stays byte-identical.
pub const PENDING_EPOCH_AOFR_DEFENSE_ALIAS: u32 = 219;
/// Pending (AoF: Regiments): the Regiments army books 3.6.1 Infiltrate works like Ambush and permits deployment within
/// 6" of a table edge and more than 9" from enemy units (AoF still allows anywhere more than 3" away). From 220
/// the aofr Infiltrate rows read their `next` (ring 9", `edge_band_in` 6") and the arrival lands in that band
/// (`deployment::edge_band_zone`). Below 220 the old anywhere-over-3" arrival stays byte-identical.
pub const PENDING_EPOCH_AOFR_INFILTRATE_EDGE: u32 = 220;
/// Pending (AoF: Regiments): a block with Quick Shot may Rush sideways or back, up to half its move
/// (`activation::check_move`).
pub const PENDING_EPOCH_AOFR_QUICK_SHOT_RUSH: u32 = 221;
/// Pending (AoF: Regiments): the joined-Aura reader reads a Hero's aura in a regiment from 222
/// (`joined_auras::joined_aura_rules`), and a joined Hero moves with his unit (`activation::with_heroes`).
pub const PENDING_EPOCH_AOFR_JOINED_AURA: u32 = 222;
// 223-239: spare in the Regiments block, for gates not named yet and late finds.
/// The GROUNDED STEALTH gate (15.09., D-STEALTH): the Stealth family's
/// terrain-conditional alias (`Grounded Stealth | primitive Stealth,
/// hit_penalty 1, terrain_within_in 1` — aofs hidden_syndicates, gf/gff
/// machine_cults) reads the book wording: the -1 to be hit applies only
/// while the target actually stands in/at terrain — per model within the
/// entry's own proximity of ANY terrain — not the table's
/// majority-in-cover-CELL approximation, and not the unconditional alias
/// fold the core carried until now (the table keyed the same gate on the
/// cover-cell read). From 57 the def builds AND the per-model within-1"
/// read into the alias gate (sim.rs, both legs); `unit.rs
/// stealth_alias_split_walk` also returns whether the winning entry is the
/// terrain-gated kind (`Ctx::stealth_alias_near_terrain`), and the table's
/// alias walk replaces the cover-cell read with the same predicate over the
/// #969 id-rail. Below 57 the alias folds unconditionally (the core's old
/// read) and every recorded game replays byte-exact. `60` is one past every
/// epoch present at the push (58 = `EPOCH_58_PRECISION_DEBUFF` on main, 59 = Precision Markers in flight),
/// and the value `CURRENT_RULES_EPOCH` is bumped to in the same change.
/// Every call site reads THIS constant, not the literal `60` or
/// `CURRENT_RULES_EPOCH`.
pub const EPOCH_60_GROUNDED_STEALTH: u32 = 60;

/// The frozen `since_epoch` for the six families that landed together at
/// epoch 3 (Regeneration's DATA-ALIAS wave, the Bane scope ladder, the
/// Lacerate+Counter wave, Surge's own gates, the Shred-family port and the
/// Quick/Fast move-band family — see `CURRENT_RULES_EPOCH`'s doc above for
/// where each one lives). Every one of their call sites in `unit.rs`/`sim.rs`
/// reads THIS constant, not `CURRENT_RULES_EPOCH` — so a record stamping
/// `rules_epoch: 3` keeps getting all six forever, no matter how many times
/// `CURRENT_RULES_EPOCH` moves on for later waves.
pub const EPOCH_3_TABLE_RULES: u32 = 3;

/// EPOCH GATES BY RECORDING SHA (05.09., correcting `EPOCH_5_TABLE_RULES`
/// below): the Gen-2b recording fleet launched at `cf8831d1` — the Lacerate
/// family's OWN merge commit (14:54Z), landed before the fleet's 15:17Z
/// launch — so Lacerate WAS live in the recorder for every `rules_epoch: 4`
/// record. Utility Buff (`a27456d8`, 16:31Z), Takedown (`9efca1ed`, 17:14Z,
/// 0 names), Surge (`e941277d`, 17:48Z), Ambush (`9001b7ae`, 20:57Z) and
/// Shred (`99aee491`, 21:55Z) all merged AFTER the fleet launched and were
/// NOT in the recorder — those five (Takedown moot) correctly stay gated at
/// `EPOCH_5_TABLE_RULES` below. Lacerate alone needs its OWN frozen value —
/// the epoch a record needs to reach to get IT is `4`, not `5` — so a record
/// stamping `rules_epoch: 4` (Gen-2b included) keeps getting Lacerate
/// forever, while `rules_epoch: 3` and below still don't. Only
/// `unit.rs::rules_of_primitive`'s Lacerate-family call site reads this
/// constant.
pub const EPOCH_4_TABLE_RULES: u32 = 4;

/// The frozen `since_epoch` for wave 2's remaining family ports (Utility
/// Buff, Surge's own wave-2 gates, Ambush, Shred's widened save-fail window —
/// Takedown ported 0 names, nothing to freeze; Lacerate moved to its OWN
/// `EPOCH_4_TABLE_RULES` above, 05.09. correction: it was live in the Gen-2b
/// recorder, the other four and Shred were not). Named the same way
/// `EPOCH_3_TABLE_RULES` is: the epoch a record needs to reach to get these
/// rules — NOT the epoch their code happened to be written under (every
/// "WAVE 2" comment in `unit.rs`/`sim.rs` still says the literal `4`, since
/// that's what wave 2 was written against before this fix). See the WAVE 2
/// STAMPING-GAP INCIDENT note on `CURRENT_RULES_EPOCH` above for why the
/// NEEDED epoch is `5`, one past the family ports' own literal: Gen-2b was
/// already stamping `rules_epoch: 4` before this wave's rule code existed,
/// so `4` would keep that corpus wrongly getting these rules forever. `5`
/// instead excludes every record stamped `4` or below (Gen-2b included)
/// while still catching every wave-2 call site's original intent (a fresh
/// record from the moment these rules landed onward). Every one of
/// `unit.rs`/`sim.rs`'s remaining wave-2 call sites (and `sim.rs`'s Shred
/// Boost gate, moved here 05.09. — it merged AFTER the recording fleet
/// closed, gated on the literal `4` until now) reads THIS constant, not the
/// literal `4` or `CURRENT_RULES_EPOCH`, so a record stamping `rules_epoch:
/// 5` keeps getting all of them forever, no matter how many times
/// `CURRENT_RULES_EPOCH` moves on for later waves.
pub const EPOCH_5_TABLE_RULES: u32 = 5;

/// WAVE 3 GATE (05.09.): reserved for wave 3's table-rule ports before any of
/// them exist — the same shape as `EPOCH_3_TABLE_RULES`/`EPOCH_4_TABLE_RULES`/
/// `EPOCH_5_TABLE_RULES` above, a frozen epoch number instead of the moving
/// `CURRENT_RULES_EPOCH` symbol, so wave 3's family ports (landing in later
/// changes) read THIS constant from the day their gates are written and never
/// drift when a later wave bumps `CURRENT_RULES_EPOCH` again.
///
/// `6`, not `5`: the Gen-3 recording fleet launched 05.09. 04:27Z at main
/// `bb10c227` and is stamping `rules_epoch: 5` right now — wave 3's ports do
/// not exist in that recorder. Freezing wave 3's gates at `5` (the epoch
/// already live and being stamped) would repeat the exact WAVE 2
/// STAMPING-GAP INCIDENT that `EPOCH_5_TABLE_RULES` above had to correct for
/// (PR #685, refined by PR #688): once a wave-3 family port landed gating on
/// `rule_on(rules_epoch, 5)`, replaying the Gen-3 corpus against that code
/// would silently start applying rules it was never recorded with. `6`
/// instead excludes every record stamped `5` or below (Gen-3 included) while
/// still catching every fresh record from the moment wave 3's rules land —
/// and this constant is reserved in the SAME change that bumps
/// `CURRENT_RULES_EPOCH` to `6`, so no window opens between the reservation
/// and the first wave-3 rule landing (the gap that poisoned Gen-2b at epoch
/// 4). Every wave-3 call site must read THIS constant, not the literal `6`
/// or `CURRENT_RULES_EPOCH`.
pub const EPOCH_6_TABLE_RULES: u32 = 6;

/// WAVE 4 GATE (06.09.): reserved for wave 4's table-rule ports before any of
/// them exist — the same shape as `EPOCH_3_TABLE_RULES`/`EPOCH_4_TABLE_RULES`/
/// `EPOCH_5_TABLE_RULES`/`EPOCH_6_TABLE_RULES` above, a frozen epoch number
/// instead of the moving `CURRENT_RULES_EPOCH` symbol, so wave 4's family
/// ports (landing in later changes) read THIS constant from the day their
/// gates are written and never drift when a later wave bumps
/// `CURRENT_RULES_EPOCH` again.
///
/// `7`, not `6`: wave 3's ports are already merged and gated at
/// `EPOCH_6_TABLE_RULES`, so `6` is the epoch every fresh recorder stamps
/// TODAY — and wave 4's ports exist in none of those records. Freezing wave
/// 4's gates at `6` (the epoch already live and being stamped) would repeat
/// the WAVE 2 STAMPING-GAP INCIDENT that `EPOCH_5_TABLE_RULES` above had to
/// correct for (PR #685, refined by PR #688) and that wave 3 avoided the same
/// way: once a wave-4 family port landed gating on `rule_on(rules_epoch, 6)`,
/// replaying a corpus recorded now against that code would silently start
/// applying rules it was never recorded with. `7` instead excludes every
/// record stamped `6` or below while still catching every fresh record from
/// the moment wave 4's rules land — and this constant is reserved in the SAME
/// change that bumps `CURRENT_RULES_EPOCH` to `7` (wave 4's plan §5 makes the
/// bump W4-0, the first PR of the wave), so no window opens between the
/// reservation and the first wave-4 rule landing. Every wave-4 call site must
/// read THIS constant, not the literal `7` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_7_TABLE_RULES: u32 = 7;

/// The PLANNER MENU gate (#821, frozen at 8 on 08.09.): the rollout policy's
/// rush demotion (playout.rs) — a rush capped to the advance band with a shot
/// in range is demoted to an advance + shoot — is gated
/// `rule_on(rules_epoch, EPOCH_8_PLANNER_MENU)`. #821 landed gating the same
/// behaviour on `EPOCH_7_TABLE_RULES`, which shrank the epoch-7 fixtures'
/// replayed menus (109 -> 97, seed 1) and turned main's python suite red: a
/// menu change is a NEW frozen gate per the epoch contract, never a re-read of
/// an older one. `8` excludes every record stamped 7 or below (the pre-#821
/// corpora replay their 109-wide menus byte-exact) while fresh headers stamp
/// `CURRENT_RULES_EPOCH == 8` and get the demotion. Every call site reads THIS
/// constant, not the literal `8` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_8_PLANNER_MENU: u32 = 8;

/// The MARK-FAMILY gate (#870, frozen at 9 on 11.09.): #870 flipped ten
/// registry entries from `vs_marked` to `vs_target` — Rapid Charge Mark (aof/aofr
/// dark_elves, gff city_runners), Piercing Fighting Mark (aof/aofr goblins, gff
/// berserker_clans), Slayer Mark (aofs hidden_syndicates, gff worker_unions),
/// Piercing Shooting Mark (gf dao_union), Unpredictable Shooter Mark (gf
/// goblin_reclaimers) — so the Godot table finally grants them. The Rust core
/// reads the same registry files, and its grant (`sim::tray_vs_marks`) had no
/// epoch gate — a replay of a game recorded BEFORE the fix would receive grants
/// the table never gave, and pre-fix recordings all stamp `rules_epoch: 8`, so
/// the core could not tell old from new. `9` (one past every pre-fix stamp, and
/// the value `CURRENT_RULES_EPOCH` is bumped to in the same change) excludes
/// those records — they replay as they were recorded — while fresh headers get
/// the five. Every call site reads THIS constant, not the literal `9` or
/// `CURRENT_RULES_EPOCH`.
pub const EPOCH_9_MARK_FAMILY: u32 = 9;

/// The CHARGE-BAND gate (12.09., #879/#880 wave): the core's `Bands` gains a
/// distinct `charge` reach (the table's `bands["charge"]`, the `charge_only`
/// move-band rules — the 12.09. census measured exactly two names, "Rapid
/// Charge" and "Rapid Charge Aura"). Every recorded corpus was played by a
/// table that ALREADY gave those units their distinct charge reach while the
/// core replayed them with the plain rush band, so making the charge seams
/// read the band CHANGES how existing records replay — toward the table, but
/// it changes them. `10` (one past every pre-port stamp, and the value
/// `CURRENT_RULES_EPOCH` is bumped to in the same change) excludes those
/// records — they replay exactly as they were recorded — while fresh headers
/// get the band. Every call site reads THIS constant, not the literal `10` or
/// `CURRENT_RULES_EPOCH`.
pub const EPOCH_10_CHARGE_BAND: u32 = 10;

/// The SOLO move-grant read gate (13.09., census rows 1-5): the evidence-only
/// accessor reads of the Slow/Fast/Swift/Rapid Advance/Rapid Rush grants. The
/// reads are trace-only and fold nothing (the recorded dynamic band already
/// carries each grant — semantics §2(a)/§12), but a record below `11` still
/// sees nothing, exactly like it never saw those reads. `11` is one past every
/// pre-port stamp and the value `CURRENT_RULES_EPOCH` is bumped to in the same
/// change. Every call site reads THIS constant, not the literal `11` or
/// `CURRENT_RULES_EPOCH`.
pub const EPOCH_11_SOLO_GRANT_READS: u32 = 11;

/// #845 option (b), 13.09.: a vs-target Mark's attacker-side grant now LIVES ON THE MARKED
/// ENEMY (the record's `beneficiary` is `"attackers"` on the target, with no live overlay on
/// the bearer) and the table's charge seams read a target's "Rapid Charge" grant for the
/// friendly charger's one charge. TABLE-only port: no core replay path consumes this constant
/// yet, it is the reservation that lets the next port gate on it without re-dating records
/// recorded at epoch 10 or below. Every table-side reader/writer names #845 in its comment.
pub const EPOCH_11_RAPID_CHARGE_MARK: u32 = 11;

/// The MOVE-BUFF gate (the Great Musician port): the "Utility Buff" family's
/// move-only knob (`move_mod`, carried by exactly one registry name) becomes a
/// recorded ledger row AND a live band read. The TABLE has applied it since
/// #846 (main.gd:16980 -> the `spell_move_mod` prop -> move_bands_for_props),
/// so a recorded corpus's `bands` ALREADY carry the table's answer: the core's
/// delta is added only for rows the core itself wrote during its own playout
/// (io.rs keeps `advance_in`/`rush_in` unparsed, which is what keeps the two
/// from meeting). `12` is one past every existing stamp, and the value
/// `CURRENT_RULES_EPOCH` is bumped to in the same change, so every corpus
/// recorded at 11 or below replays byte-exact. Every call site reads THIS
/// constant, not the literal `12` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_12_MOVE_BUFF: u32 = 12;

/// The unit.rs who-wins wave (audit 2026-09-13 §2.2–§2.4) — Counter's both
/// halves (`Ctx::counter_models`, the tray's COUNTER_ONLY pre-phase), the
/// Bane aliases' regen-bypass split (`ShootProfile::bypass_regen`) and the
/// Sturdy-kind Boost's gate replacement all read THIS frozen value, so a
/// later epoch bump cannot re-date what these gates mean. `13` is one past
/// every existing stamp, and the value `CURRENT_RULES_EPOCH` is bumped to in
/// the same change, so every corpus recorded at 12 or below replays
/// byte-exact. Every call site reads THIS constant, not the literal `13` or
/// `CURRENT_RULES_EPOCH`.
pub const EPOCH_13_WHO_WINS: u32 = 13;

/// The DEADLY LANDING gate (audit 2026-09-13 §2.1): the core's dice path stops
/// multiplying Deadly at the POOL level against the unit's printed Tough and
/// lands it PER MODEL with no carry-over — the book's own shape (GF v3.5.1
/// p.14) and the table's (`SoloController.apply_deadly_wounds`,
/// solo_controller.gd:8333). Below 14 the pool multiply is kept VERBATIM
/// (`dice.rs` `save_batch`'s legacy leg, the landing spilling as before), so
/// every corpus recorded at 13 or below replays byte-exact. `14` is one past
/// every existing stamp (13 is `EPOCH_13_WHO_WINS`), and the value
/// `CURRENT_RULES_EPOCH` is bumped to in the same change. Every call site
/// reads THIS constant, not the literal `14` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_14_DEADLY_LANDING: u32 = 14;

/// The MARK BENEFICIARY gate (14.09., the Precision-marks wrong-side fix):
/// the `Precision Fighting Mark` / `Precision Shooting Mark` entries (plus the
/// aofs ap_mod variant, registry-named `Piercing Shooting Mark`, furious_
/// tribes) gain the family's own `beneficiary: "attackers"` key — the +1 (or
/// AP(+1)) feeds the rolls made AGAINST the marked unit (`mods::Role::VsTarget`,
/// read in `sim::ctx_live`) instead of the marked unit's own rolls, the
/// side MARK_FAMILY_SWEEP_2026-09-14 measured in both layers. Below `15` the
/// key reads as absent (`unit.rs utility_buffs_of`), so every corpus recorded
/// at 14 or below replays the wrong side it was recorded with. `15` is one
/// past every existing stamp, and the value `CURRENT_RULES_EPOCH` is bumped to
/// in the same change. Every call site reads THIS constant, not the literal
/// `15` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_15_MARK_BENEFICIARY: u32 = 15;

/// The FREE PLACEMENT gate (14.09., the sweeps A/C defect — one bug under three
/// names, rows `Vanguard`/`Drakesworn`/`Fanatic`): all three books print
/// a post-deploy free placement within 9", and all three carry the registry
/// primitive:
/// `Vanguard {place_in: 9}`, yet both layers ran a directional PUSH toward the
/// table centre (`deployment::vanguard_push` / `solo_controller.gd
/// _vanguard_push`) — the model could never step sideways or backwards. From 16
/// the move is the rule's FREE choice within the radius
/// (`deployment::vanguard_free_place`, matching the table's free
/// placement); below 16 every corpus replays the directional push
/// it was recorded with. `16` is one past every existing stamp, and the value
/// `CURRENT_RULES_EPOCH` is bumped to in the same change. Every call site reads
/// THIS constant, not the literal `16` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_16_FREE_PLACEMENT: u32 = 16;

/// The SURGE SCOPE gate (14.09., sweep B — row `Surge when Shooting`,
/// `STANDALONE_SWEEP_B_2026-09-14.md`): the book prints "This model gets Surge
/// when shooting", yet the registry entry (`gf`/`gff` common) carried no scope
/// key, so both layers stamped `surge` onto the bearer's MELEE profiles too —
/// +1 hit per unmodified 6 with every melee weapon, in table play and core
/// sims alike. The entry now carries `shooting_only: true` (the registry's own
/// convention — `Predator Shooter`, the `scope`-carrying Utility Buffs); from
/// 17 the core honours it (unit.rs stamp block 3 and build_for's named walk)
/// and the table's alias loop does the same (ai_ev.gd's Surge loop, the
/// recorder's frozen mirror). Below 17 the entry replays the unscooped walk
/// every corpus was recorded with. `17` is one past every existing stamp, and
/// the value `CURRENT_RULES_EPOCH` is bumped to in the same change. Every call
/// site reads THIS constant, not the literal `17` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_17_SURGE_SCOPE: u32 = 17;

pub const EPOCH_19_MOVE_GRANTS_FOLD: u32 = 19;

/// The SCREENED MELEE gate (14.09., sweep B — row `Screened`): the army-book
/// entries aliased to the Stealth primitive with `applies_charged: true`
/// (Screened, Changebound, Machine-Fog, Empyrean Spirit, Gloom-Mist): when every model in a unit carries this rule and
/// an enemy shoots it or charges from more than 9" away, that enemy suffers -1 to its hit rolls — yet the core folded the
/// Stealth DATA-alias pair (`stealth_alias_penalty`/`stealth_alias_over_in`)
/// on the shooting path only: `melee_hit_modifier`'s signature had nowhere to
/// put it, so a charge launched from over 9" rolled unpenalised hits in every
/// core-simulated game. From 22 the dice melee fold
/// (`dice.rs::melee_hit_target` through `resolve_melee_leg`'s
/// `screened_melee` gate) applies the alias's own `hit_penalty` when the
/// strike is a charge from over the alias's `over_in`, measured the table's
/// own way (`geom::centre_dist_in` on the pre-move snapshot — the
/// `report["charge_from_in"]` measure). Below 22 the fold never sees the
/// alias, so every corpus recorded at 19 or less replays byte-exact. `22` is
/// one past every existing stamp, and the value `CURRENT_RULES_EPOCH` is
/// bumped to in the same change. Every call site reads THIS constant, not the
/// literal `22` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_22_SCREENED_MELEE: u32 = 22;

/// The INERT MARKS gate (14.09., MARK_FAMILY_SWEEP_2026-09-14 finding 1 — the
/// two #870 vs_target marks whose grant lands but never folds): Piercing
/// Fighting Mark (`aof`/`aofr` goblins, `gff` berserker_clans) and Piercing
/// Shooting Mark (`gf` dao_union) carry the entry's own `grants_rule`
/// ("AP(+1) in melee" / "AP(+1) when shooting"), but `tray_vs_marks` pushed
/// the mark's once-grant under the BASE name ("Piercing Fighting") and the
/// only grant readers ask for the `grants_rule` strings — so both layers
/// stamped and spent the mark and nothing folded. From 23 the grant rides the
/// entry's own string and `ctx_live` reads it with the exact-string twin
/// (`mods::granted_exact`); below 23 the base name rides and every corpus
/// replays the recorded inert mark. The two Precision-family Registry entries
/// with undefined/underdetermined effect data (`Precision Tag`'s `hit_mod:
/// "Y"` placeholder, `Precision Target`'s missing `beneficiary` +
/// `uses_per_game` seam) are deliberately NOT wired — no book text on disk.
/// `23` is one past every existing stamp (22 = #932's Screened melee leg,
/// 19 = #935's fold), and the value `CURRENT_RULES_EPOCH` is bumped to in the same
/// change. Every call site reads THIS constant, not the literal `23` or
/// `CURRENT_RULES_EPOCH`.
pub const EPOCH_23_INERT_MARKS: u32 = 23;
/// The TERRAIN DEBUFF gate (14.09., sweep A — rows `Dangerous Terrain Debuff`
/// / `Difficult Terrain Debuff`, `STANDALONE_SWEEP_A_2026-09-14.md`): both
/// layers announce the debuff — the table's log even appends a dead
/// `Dangerous Terrain (spell)` rule to the marked unit — but no reader ever
/// treated a unit-level terrain rule as a hazard. The once-per-move Dangerous
/// test and the movement cost keyed on the CELL a unit crossed, never on a
/// rule the unit carried, so the marked enemy walked open ground unwounded
/// and at full speed. From 26 the core folds the grant the same way it folds
/// a cell, through the ONE `mods::granted_terrain_debuff` reader:
/// `sim::dangerous_dice` ORs a granted "Dangerous Terrain" into the per-model
/// trigger, `mv::step`'s p.11 cap and `mv::cost::terrain_cost_at` (carried on
/// the move call's own debuff knobs) consult a granted "Difficult Terrain"
/// the way they consult the cell. Below 26 the grant is inert — every
/// recorded game replays unchanged. `27` is one past every existing stamp
/// (26 is reserved in flight by the placed3 activation leg, PR #940; 25 =
/// `EPOCH_25_ETHEREAL_BANDS`, 23 = `EPOCH_23_INERT_MARKS`, 19 = #935's
/// fold), and the value `CURRENT_RULES_EPOCH` is bumped to in the same
/// change. Every call site reads THIS constant, not the literal `27` or
/// `CURRENT_RULES_EPOCH`.
pub const EPOCH_27_TERRAIN_DEBUFF: u32 = 27;

/// The STRAFING gate (14.09., sweep row `Strafing`, TABLE-ONLY): the book lets the model once per activation, as it
/// passes through enemy units, select one and attack it with this weapon as a shooting attack; the weapon can be used
/// no other way. The table resolves it at main.gd:1092-1097
/// (`_solo_apply_strafing` main.gd:2964-3007) and the registry carries
/// `Strafing {move_through_attack: true, weapon_only: true}`, but the core
/// only ever stamped the weapon flag (unit.rs:1130) and marked the volley fold
/// (dice.rs:945-946) — no move-through seam existed, so a strafing aircraft
/// flew past in silence and the net never learned to overfly anything. From 32
/// the core resolves ONE shooting exchange through the shared volley resolver
/// (`sim::tray_strafing`) when the executed move's trails cross an enemy unit
/// (the table's `trails_cross_unit_bases` segment-vs-disc test, the NEAREST
/// crossed enemy as the pick, main.gd:3000-3004). Below 32 the slot is inert —
/// every recorded game replays byte-exact. `32` is one past every existing
/// stamp (30 = `EPOCH_30_SCRAPPER_BOOST`, #945; 31 is reserved in flight by
/// the re-deployment leg), and the value `CURRENT_RULES_EPOCH` is bumped to in
/// the same change. Renumbered from the reserved 29 at rebase (#945's 30
/// landed first) per the epoch rules. Every call site reads THIS constant,
/// not the literal `32` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_32_STRAFING: u32 = 32;
/// The RE-DEPLOYMENT gate (14.09., STANDALONE_SWEEP row "Re-Deployment",
/// TABLE-ONLY; GF v3.5.1 p.15: after deployment of all other units except those
/// set aside, the owner may pull up to two friendly units off the table and
/// deploy them again). The table re-places up to two carriers
/// at the game-start transition (`solo_controller.gd:9762-9816
/// redeployment_pass`, invoked from main.gd:1165-1174); the core only stamped
/// `re_deployment_max_units` (`unit.rs:1067`) and never re-placed anyone —
/// every core-simulated game answered the opponent's final setup with the
/// deployment it made blind. From 33 `deployment::redeployment_pass` runs at
/// the same moment (after both sides are deployed) with the table's own scan.
/// Below 33 the carrier stays where it first stood — every recorded game
/// replays unchanged. `33` is one past every existing stamp (32 =
/// `EPOCH_32_STRAFING`, #947; 31 reserved in flight, 28 was this
/// leg's first reservation, renumbered twice at rebase per the epoch
/// rules). Every call site reads THIS constant, not the literal `33` or
/// `CURRENT_RULES_EPOCH`.
pub const EPOCH_33_REDEPLOYMENT: u32 = 33;
/// The WATCHBORN LATCH gate (14.09., sweep row `Watchborn`, BOTH layers; the
/// `Versatile Attack`/`Versatile Reach` `pick_one` pair: when the unit activates, the owner chooses one bonus for the
/// rest of that activation — shooting at or charging enemies more than 9" away gets either AP(+1) or +1 to hit).
/// Both layers re-decided PER VOLLEY before (the AI took the EV-best mode per
/// shot, the human was re-prompted for every volley) and the core's melee dice
/// fold had NO versatile leg at all — a core-simulated Watchborn charge fought
/// without the bonus its own planner (`combat::profile_ev`'s `!melee ||
/// charging` leg) counted on. From 38 the pick is made ONCE per activation:
/// the first eligible attack decides by EV, the stamp lives on the State's
/// per-unit round latch (one act per unit per round) on the core and on
/// `unit_properties["versatile_pick_round"]` on the table, and every later
/// volley/charge of the activation reuses it. Below 38 every recorded game
/// replays byte-exact. `38` is one past every existing stamp at rebase time
/// (36 was this gate's first reservation, renumbered at rebase when #957's
/// 37 landed first, per the epoch rules; 37 =
/// `EPOCH_37_UNSTOPPABLE_AURA`, #957). Every call site reads THIS constant,
/// not the literal `38` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_38_WATCHBORN_LATCH: u32 = 38;

/// EPOCH 41 SELF-DESTRUCT SURVIVORS (14.09., sweep H row `Self-Destruct`,
/// `STANDALONE_SWEEP_H_2026-09-14.md`): the registry primitive
/// `Self-Destruct; hits=X, rating=X, trigger=death_in_melee_or_post_melee`
/// carries a SURVIVAL half the core never ported. The table's post-melee pass
/// (now `sim::self_destruct_post_melee`, called for BOTH
/// combatants once both sides have
/// finished attacking and BEFORE the melee result / morale test) removes
/// every surviving carrier ("it is immediately killed" — the table's
/// 9999-wound application, no saves) and pays the enemy X hits per removed
/// model (X = the rule's own `maxi(rating, 1)`), saved
/// at the enemy's Shielded melee Defense with ap 0. The core had only the
/// death half (sim.rs Block C4): a Self-Destruct model that SURVIVED the
/// melee neither detonated nor died, so a core-driven fight never learned
/// the suicide unit the table plays. From 41 the tray charge epilogue runs
/// the survival half in the table's order (the charger's carriers first,
/// then the defender's). Below 41 every recorded game replays byte-exact.
/// `41` is one past every existing stamp at rebase time (40 =
/// `EPOCH_40_STEADFAST_ROLL`, #960; 39 = `EPOCH_39_MORALE_RATING`, #959;
/// 38 = `EPOCH_38_WATCHBORN_LATCH`, #955). Every call site reads THIS
/// constant, not the literal `41` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_41_SELF_DESTRUCT_SURVIVORS: u32 = 41;

/// EPOCH 34 UNSTOPPABLE MARK (PR #951, sweep C row `Unstoppable Mark`): "Once
/// per activation, before attacking, pick one enemy unit within 18" in line of
/// sight, which friendly units get Unstoppable against once." Unstoppable =
/// ignore all negative to-hit modifiers AND ignore the target's Regeneration.
/// The once-grant's REGENERATION half reached the core's regen split since B2b
/// (`dice.rs`'s `att.unstoppable_grant`), but the two TO-HIT clamps read the
/// weapon's own `p.unstoppable` only — the "ignores all negative modifiers"
/// half never fired for a granted mark, while the table's bridge folds the
/// mark into the profile flag and its clamp works. From 34 `ctx_live` stamps
/// the grant into `Ctx::unstoppable_mark` and the clamps read it like the
/// weapon flag (one record, spent once per attack sequence — the Regeneration
/// half's consumption is shared, never doubled). Below 34 the clamps stay
/// `p.unstoppable`-only and every recorded corpus replays its own rolls.
/// `34` is one past every existing stamp (32 = `EPOCH_32_STRAFING`, #947; 33
/// is reserved in flight by #946). Every call site reads THIS constant, not
/// the literal `34` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_34_UNSTOPPABLE_MARK: u32 = 34;

/// The UNSTOPPABLE-IN-MELEE CLAMP gate (14.09., sweep C — row `Unstoppable in
/// Melee`, `STANDALONE_SWEEP_C_2026-09-14.md`): the book's "This model gets
/// Unstoppable in melee." carries BOTH halves of Unstoppable — ignore all
/// negative to-hit modifiers AND ignore the target's Regeneration — but the
/// registry models the name as `Lacerate {bypass_regen, melee_only}` and the
/// unit-level Unstoppable stamp (`unit.rs::stamp_unit_strikers`) skipped every
/// name containing " in ", exactly as the table's point-sim stamp does
/// (battle_sim.gd). Only the Regeneration cut-through ever fired; the melee
/// strike ate the Evasive -1 and every moved penalty the book told it to
/// ignore. From 35 the stamp accepts the "Unstoppable in Melee" name for the
/// MELEE profiles (the clamp READ at the melee hit fold, dice.rs
/// `melee_hit_target`, reads the profile's own `unstoppable` flag — a melee
/// profile never reaches the volley fold, so the scoping rides the profile
/// split and the clamp sites themselves stay untouched). Below 35 the name
/// keeps firing its Regeneration half alone — every recorded game replays
/// byte-exact. `35` is one past every existing stamp (34 =
/// `EPOCH_34_UNSTOPPABLE_MARK`, #951; 33 = `EPOCH_33_REDEPLOYMENT`), and the value
/// `CURRENT_RULES_EPOCH` is bumped to in the same change. Every call site
/// reads THIS constant, not the literal `35` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_35_UNSTOPPABLE_MELEE: u32 = 35;

/// EPOCH 37 UNSTOPPABLE AURA (14.09., sweep C row `Unstoppable when Shooting
/// Aura`): a shooting-scoped Unstoppable grant. The row
/// is a Utility Buff carrying `{grants_rule: "Unstoppable", scope: "shooting"}`,
/// but the grant overlay read its records scope-blind on both layers — the
/// aura-granted "Unstoppable" cut through Regeneration in MELEE too, and its
/// clamp half reached the core only through #951's scope-blind mark stamp,
/// logging "(once)" for a persistent grant. From 37 `ctx_live` splits the live
/// "Unstoppable" grant by the record's own scope: `Ctx::unstoppable_aura` (the
/// shooting-scoped part) arms the SHOOTING to-hit clamp and names the SHOOTING
/// Regeneration line, `Ctx::unstoppable_regen_melee` answers the melee
/// Regeneration read only for records that are NOT shooting-scoped, and the
/// mark's clamp stamp reads the melee half. Below 37 every read stays
/// scope-blind and every recorded corpus replays its own rolls. `37` is one
/// past every existing stamp (35 = `EPOCH_35_UNSTOPPABLE_MELEE`, #953; 36 is
/// reserved in flight by the watchborn leg). Every call site reads THIS constant, not the
/// literal `37` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_37_UNSTOPPABLE_AURA: u32 = 37;
/// The MORALE RATING gate (14.09., STANDALONE_SWEEP_G row `Morale`,
/// TABLE-ONLY): `Morale` with rating X adds +X to its morale tests — the
/// registry primitive `Morale; rating=X`, the value the raw rule string's
/// own `Morale(2)`. The table folds it into the SAME number as the Banner
/// family's bonus (`morale_bonus_of` = Banner best-of over unit + heroes
/// PLUS `morale_rating_of`'s rating best-of, solo_controller.gd:5638, the
/// walk :5642-5653; consumed at main.gd:8586; stamped as one dict value,
/// battle_sim.gd:1598). The core's capture twin read the Banner half only,
/// so every core-driven Morale carrier tested X too low. From 39 the twin
/// folds the rating into the SAME `morale_bonus` stamp and the rolled test
/// names it (rules-must-log). Below 39 every recorded game replays
/// byte-exact. One past every epoch in flight at stamping (35 on main; 36,
/// 37, 38 reserved); the value `CURRENT_RULES_EPOCH` is bumped to in the
/// same change. Call sites read THIS constant, never the literal or
/// `CURRENT_RULES_EPOCH`.
pub const EPOCH_39_MORALE_RATING: u32 = 39;

/// The STEADFAST ROLL gate (14.09., sweep H — row `Steadfast`): the army-book
/// round-start recovery: if every model in a Shaken unit has this rule, roll a die at the start of the round and on 4+
/// the unit stops being Shaken (the registry `Steadfast; recover_target=4` entry) — was FREE in
/// the core: `round_start_refresh` cleared Shaken the moment `steadfast_active`
/// (or the dynamic grant) read true, no die, and the die-roll alias list
/// omitted Steadfast — while the table's own round-start beat
/// (`_solo_battleborn_recovery`, main.gd:10718-10740) rolls the REAL tray die:
/// `_solo_tray_roll(1, target, ..)`'s seeded `randi_range(1, 6)` per Shaken
/// eligible unit (main.gd:10730), read back by
/// `AiCombatMath.battleborn_recovers(face, target)` (main.gd:10731) — so the
/// unit stays Shaken a third of the time. From 40 the core rolls the SAME die
/// from the SAME stream shape (one `GodotRng` face per Shaken eligible unit at
/// the round boundary, roster order) the playout already answers the
/// Battleborn aliases with (`battleborn_recovery_roll`, arbitration.rs), and
/// the target rides the entry's OWN `recover_target` (the alias stamp's
/// Steadfast arm, unit.rs) — never a literal. Below 40 the free clear stays
/// and every recorded game replays byte-exact. `40` is one past every
/// existing stamp (37 = `EPOCH_37_UNSTOPPABLE_AURA`, #957; 36/38/39 reserved
/// in flight), and the value `CURRENT_RULES_EPOCH` is bumped to in the same
/// change. Every call site reads THIS constant, not the literal `40` or
/// `CURRENT_RULES_EPOCH`.
pub const EPOCH_40_STEADFAST_ROLL: u32 = 40;

/// The BATTLEBORN ROLL gate (14.09., sweep E — row `Battleborn`): the plain
/// "Battleborn" entry (the registry `Battleborn; recover_target=4` entry,
/// gf/battle_brothers — the TUTORIAL faction) rode the wave-3 FREE clear:
/// `round_start_refresh` wiped Shaken the moment `battleborn_active` read
/// true, no die, and the die-roll alias stamp listed only the four
/// "Honor Code"/"Vale Oath"/"Vale Oath Boost"/"Unmovable" aliases (plus
/// "Steadfast" from 40) — never the plain name — while the table's own
/// round-start beat (`_solo_battleborn_recovery`) rolls the REAL tray die
/// for it exactly as for the aliases: `_solo_tray_roll(1, target, ..)`'s
/// seeded `randi_range(1, 6)` per Shaken eligible unit, read back by
/// `AiCombatMath.battleborn_recovers(face, target)` — so the unit stays
/// Shaken half the time. From 43 the plain entry joins the aliases: the
/// alias stamp resolves its OWN `recover_target` (the four-alias arm's
/// shape, lowest-wins), the free clear stands only below 43
/// (`battleborn_recovery_rolls` false), and the die leg
/// (`battleborn_recovery_roll`, arbitration.rs) rolls the seeded face the
/// table's `_solo_tray_roll` draws. Below 43 the free clear stays and every
/// recorded game replays byte-exact. `43` is one past every existing stamp
/// (41 = `EPOCH_41_SELF_DESTRUCT_SURVIVORS`, #963; 42 reserved in flight by
/// the surge-mark leg), and the value `CURRENT_RULES_EPOCH` is bumped to in
/// the same change. Every
/// call site reads THIS constant, not the literal `43` or
/// `CURRENT_RULES_EPOCH`.
pub const EPOCH_43_BATTLEBORN_ROLL: u32 = 43;

/// EPOCH 44 SURGE MARK (sweep C row `Surge Mark`, PR #958): "Once per
/// activation, before attacking, pick one enemy unit within 18" in line of
/// sight, which friendly units get Surge against once." The registry modelled
/// the name as a plain Surge alias, so both layers made the bearer a permanent
/// extra-hits machine against everyone (melee and shooting, every attack, the
/// whole game) and no enemy was ever marked — the printed pick was dead data.
/// From 44 the entry is a vs_target mark like its siblings (the Precision
/// marks #929, the Piercing marks #936): the attack seam (`tray_vs_marks`)
/// places it, `ctx_live` stamps the once-grant ("Surge") into
/// `Ctx::surge_mark_grant`, the two Surge folds read it against the marked
/// target only, and the exchange spends it. Below 44 the entry replays the
/// recorded permanent self-Surge (the stamp's own name-based fallback leg) and
/// the mark reads as absent. `44` is one past every existing stamp (43 =
/// `EPOCH_40_STEADFAST_ROLL`, #960; 39 = `EPOCH_39_MORALE_RATING`, #959; 38 =
/// `EPOCH_38_WATCHBORN_LATCH`, #955). Every call site reads THIS constant,
/// not the literal `41` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_44_SURGE_MARK: u32 = 44;

/// The CASTER BOOST gate (14.09., analysis/CASTER_SEAM_2026-09-14.md row 1,
/// DIVERGES 16:1x by reading): the table's caster spends spell tokens on the
/// cast roll — the caster's OWN leftover tokens are the FIRST boost source
/// (solo_controller.gd:4336-4342), then friendly casters and Spell
/// Accumulator batteries within the `Caster` rule's `aura_in` (18") in line
/// of sight (:4565-4625, the battery on its own 12" reach, a Shaken battery
/// refused per NML-936), +1 per token, clamped [2,6] (ai_spell.gd:105-107),
/// paid BEFORE the roll, one try per spell (:4387-4395), the spend policy
/// `plan_boost`'s marginal-EV calculus (ai_spell.gd:328-339). The core's
/// `cast_phase` rolled a flat 4+ and never spent a token on the boost, so
/// the net learned spells as coin flips. From 48 the cast sub-phase builds
/// the boost pool (`sim::caster_boost_pool`), plans the spend
/// (`sim::plan_caster_boost`), folds the boost into `spell::
/// cast_success_chance`'s second argument and pays it in the same order the
/// threshold rides. Below 48 the pool is empty, the plan is zeros and every
/// recorded game replays byte-exact. `48` is one past every epoch present at
/// the rebase (47 = `EPOCH_47_RENDING_SHOOTING_AURA`, #968; 46 =
/// `EPOCH_46_DISINTEGRATE_REGEN`, #967; the leg's earlier reservation 45 was
/// renumbered to CURRENT+1 per the epoch rules), and the value
/// `CURRENT_RULES_EPOCH` is bumped to in the same change. Every call site
/// reads THIS constant, not the literal `48` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_48_CASTER_BOOST: u32 = 48;

/// The CASTER INTERFERENCE gate (14.09., analysis/CASTER_SEAM_2026-09-14.md
/// row 2, DIVERGES by reading): the OPPOSING side's casters holding spell
/// tokens within the `Caster` rule's `aura_in` (18") in line of sight of the
/// caster's unit may spend them to LOWER the announced cast one step per
/// token (ai_spell.gd:105-107, `cast_target`'s own +`maxi(interference, 0)`
/// fold), paid before the roll alongside the boost (solo_controller.gd:
/// 4377-4397, one try per spell), the spend policy `plan_interference`'s
/// deterministic mirrored marginal-EV calculus (ai_spell.gd:518-527 — the
/// boost calculus without the coin-flip clause, priced at the cast's own EV,
/// so an unpriced cast draws no counter). The table auto-plans it in both-AI
/// (:4379-4386) and prompts the human at resolve time otherwise (main.gd:
/// 3474-3478); the core had no reader anywhere, so the sim never priced
/// cast-vs-counterplay. From 49 the cast sub-phase builds the interference
/// pool (`sim::interference_pool`, the boost pool's opposing-side mirror),
/// plans the spend in the same one-shot plan as the boost and pays it in the
/// same order the threshold rides, one rules-must-log line per interfered
/// cast. Below 51 the pool is empty and every recorded game replays
/// byte-exact. `49` is one past every epoch present at write time (48 =
/// `EPOCH_48_CASTER_BOOST`, #966; 47 = `EPOCH_47_RENDING_SHOOTING_AURA`,
/// #968; 46 = `EPOCH_46_DISINTEGRATE_REGEN`, #967), and the value
/// `CURRENT_RULES_EPOCH` is bumped to in the same change. Every call site
/// reads THIS constant, not the literal `49` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_51_CASTER_INTERFERENCE: u32 = 51;

/// The RENDING SHOOTING AURA gate (14.09., sweep G — row `Rending when
/// Shooting Aura`, TABLE-ONLY): the Utility-Buff aura's own grant
/// (`grants_rule: "Rending"`, `scope: "shooting"`, the bearer itself at
/// `range_in` 0) is stamped but consumed by nobody, so a core sim never gave
/// the bearer's SHOOTING profiles the wound-6 AP(+4) or the Regeneration
/// bypass the table stamps (ai_ev.gd:330-341 granted-or-direct,
/// main.gd:7104's bypass). From 47 `unit.rs::stamp_unit_strikers`'s
/// granted-or-direct Rending read consumes the aura's own entry: the
/// `grants_rule` lands on the profiles its `scope` names, one trace line per
/// profile that received the grant. Below 47 the aura replays
/// stamped-but-unconsumed, exactly as the sweep measured it. `47` is one past
/// every epoch reserved in flight at write time (44 the surge-mark leg, 45
/// the caster-boost leg, 46 the disintegrate leg), and the value
/// `CURRENT_RULES_EPOCH` is bumped to in the same change. Every call site
/// reads THIS constant, not the literal `47` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_47_RENDING_SHOOTING_AURA: u32 = 47;

pub const EPOCH_25_ETHEREAL_BANDS: u32 = 25;

/// The D3" ACTIVATION PLACEMENT gate (14.09., sweep C rows Wave-Step/Wolfborn
/// plus sweep B row Rapid Blink — the `Bounding {place_d3 ..}` primitive): when the unit activates, the owner may
/// reposition every model in it that has the rule anywhere entirely within D3" of where it stood. The table rolls
/// the die at the activation's head on its seeded stream
/// (solo_controller.gd:1688-1710) and values it as a move-band bonus; the
/// core replayed that band only through the RECORDED `bounding_d3` trace
/// (`sim::bounding_bonus_in`), so every fresh core-simulated game never
/// hopped and the carrier's reach ran short by up to the roll. From 26 a
/// FRESH sim (an act with no recorded `bounding_d3` trace) rolls its own
/// dice from the seeded stream and re-places the carrier BEFORE the move
/// with #930's free-placement scan (`deployment::vanguard_free_place`,
/// radius = the rolled inches). Below 26 the trace replay stays the whole
/// effect, byte-exact. Renumbered from the reserved 24 at rebase (#941's
/// 25 landed first) per the epoch rules. Every call site reads THIS
/// constant, not the literal `26` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_26_PLACE_D3: u32 = 26;

/// The SCRAPPER BOOST gate (14.09., DEAD_PARAM_TRIAGE_2026-09-14 dead-knob
/// row 1): `gf` `Scrapper Boost` carries `reroll_save_from: 5` — the Bane
/// family's widened save re-roll window (successful saves of 5-6 re-roll
/// strictly past the entry's `over_in`, exactly "Mischievous Boost"'s
/// epoch-6 shape) — but no reader anywhere opened it: the stamp reads
/// `reroll_save_low` only, so the bearer re-rolled fewer saves than the
/// book gives. From 30 the widening stamps through the same seam under its
/// own param name; below 30 the bearer keeps the base 6s-only window,
/// byte-exact. `30` is one past every existing stamp (29 = the strafing
/// leg's, 28 = the re-deployment leg's, both reserved in flight), and the
/// value `CURRENT_RULES_EPOCH` is bumped to in the same change. Every call
/// site reads THIS constant, not the literal `30` or `CURRENT_RULES_EPOCH`.
pub const EPOCH_30_SCRAPPER_BOOST: u32 = 30;

/// The class-fix gate itself: true once `rules_epoch` has reached `since_epoch`.
/// `cond_ap_dice` and `versatile_reach` are re-expressed through it at
/// `since_epoch: 1` as `knob || rule_on(rules_epoch, 1)` at their call sites,
/// so a pre-epoch record with the boolean at its legacy `false` (or the key
/// altogether absent) still replays exactly as before this fix, while a fresh
/// record stamping `rules_epoch: CURRENT_RULES_EPOCH` gets both rules
/// regardless of what the two booleans read. A future port with no legacy
/// reading should call this directly instead of adding a third boolean knob.
pub fn rule_on(rules_epoch: u32, since_epoch: u32) -> bool {
    rules_epoch >= since_epoch
}

/// Heights B2: the AI climbs from `EPOCH_70_TRAY_EXACT` (the one bump of the tray-exact series, which also turns
/// `Seams::tray_exact` on). Below it every move plays the recorded rules: container edges are walls, y preserved.
pub fn climb_on(rules_epoch: u32) -> bool {
    rule_on(rules_epoch, EPOCH_70_TRAY_EXACT)
}

/// Resolve the epoch a record actually played at. The explicit knob wins;
/// Gen-2 recorded it beside prescreen.knobs, and later unstamped arena records
/// identify their playing build under prescreen.core_build. Older records are 0.
pub fn record_rules_epoch(knobs: &serde_json::Value, prescreen: &serde_json::Value) -> u32 {
    [knobs.get("rules_epoch"), prescreen.get("rules_epoch"),
        prescreen.get("core_build").and_then(|b| b.get("rules_epoch"))]
        .into_iter()
        .flatten()
        .find_map(|v| v.as_u64().and_then(|n| u32::try_from(n).ok()))
        .unwrap_or(0)
}

/// The `melee_reach` knob's two settings — written the way `sighting` is.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum MeleeReach {
    /// `combat::effective_attacks` scaled by the whole unit's `alive` count.
    #[default]
    All,
    /// GF v3.5.1 p.9 "Who Can Strike": only models within 2" of an enemy model.
    Table,
}

/// The `sighting` knob's two settings — the header writes them as strings, the
/// way `dice` writes `"expected"` / `"table"`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Sighting {
    /// `sim::profiles_of`: the whole unit fires.
    #[default]
    Unit,
    /// `main._run_ai_shooting` :3131-3134: per (member, weapon), the models with
    /// both range and line of sight (GF Advanced Rules v3.5.1 p.8).
    Model,
}

/// `#[serde(default)]` on a `bool` is `false`; `charge_gate` defaults the other
/// way, because a header that predates the field came from a gated caller.
fn yes() -> bool {
    true
}

/// NML-1134 — `#[serde(default)]` on the vocabulary version: absent means a
/// corpus recorded before the stamp, and every one of those is version 2.
fn legacy_vocab_version() -> i64 {
    crate::rows::LEGACY_VOCAB_VERSION
}

/// NML-1134 — the vocabulary version one act header asks to be replayed under,
/// read through the SAME serde default every corpus reader uses. Python calls
/// it as `nml_core.vocab_version_of_header(header)`; the Rust tests call it
/// directly; neither owns a second copy of the "absent means 2" rule.
pub fn vocab_version_of_header(text: &str) -> i64 {
    #[derive(Deserialize)]
    struct KnobsOnly {
        #[serde(default)]
        knobs: Knobs,
    }
    serde_json::from_str::<KnobsOnly>(text)
        .map(|k| k.knobs.rule_vocab_version)
        .unwrap_or(crate::rows::LEGACY_VOCAB_VERSION)
}

impl Default for Knobs {
    fn default() -> Self {
        Knobs {
            top_k: 6,
            playout_margin: 0.02,
            playout_rich: true,
            seam_cast: false,
            seam_spacing: false,
            seam_path: false,
            hero_last: false,
            cast_fold: false,
            charge_gate: true,
            hero_attach: false,
            charge_landing: false,
            sighting: Sighting::Unit,
            movement: false,
            los_model: false,
            move_rigid: false,
            dangerous: true,
            engage_fold: false,
            dangerous_end_morale: false,
            dangerous_replay: None,
            // NML-1134: the CORPUS reading — a header with no `knobs` block at
            // all predates the stamp just as surely as one with an unstamped
            // block does. A caller that plays a FRESH game stamps
            // `rows::RULE_VOCAB_VERSION` itself.
            rule_vocab_version: crate::rows::LEGACY_VOCAB_VERSION,
            pool_wall_ms: 0,
            deadline_us: 0,
            deadline_after_preselect: false,
            legal_roots: false,
            melee_reach: MeleeReach::All,
            consolidate: false,
            cond_ap_dice: false,
            versatile_reach: false,
            rules_epoch: 0,
            bands_prefolded: false,
        }
    }
}

#[derive(Deserialize)]
struct Header {
    profiles: Ordered<Profile>,
    /// S5 (SPAWN_DESIGN_2026-09-08 §3.1) — the recorder's resolved NAMED-unit
    /// profiles, keyed `spawn:<carrier_key>:<rule_string>`, same unit shape.
    /// Optional; absent below the `EPOCH_8_PLANNER_MENU` gate and in every
    /// record with no Spawn carrier.
    #[serde(default)]
    spawn_profiles: Option<Ordered<Profile>>,
    #[serde(default)]
    terrain: Option<PlainTerrain>,
    #[serde(default)]
    knobs: Knobs,
    /// The TABLE recorder's books block (`act_recorder.gd:266-268` — written
    /// unconditionally inside the always-written header dict; no writer in
    /// `core/nml-core/src` emits it, the core's own header shape is
    /// `rows.rs:679`). The PRESENCE is the signal, the value opaque on
    /// purpose: `books` present ⇒ recorded by the table ⇒ the record's
    /// `bands` already carry every grant (`battle_sim.gd:1707 ->
    /// move_bands_for_props`), so the replay-aware
    /// `sim::solo_move_grant_delta_in` adds nothing. Read once in
    /// `header_of` into `Knobs::bands_prefolded`.
    #[serde(default)]
    books: Option<serde_json::Value>,
    /// Wave 6 — the table's mission stamp (`act_recorder.gd`: id + catalog
    /// family + scoring, from the arena selector's `NML_MISSION`). Optional:
    /// every header recorded before the stamp existed and the core's own
    /// header shape parse as `None`.
    #[serde(default)]
    mission: Option<Mission>,
}

/// One entry of `trace.scored` — `AiPlanner.plan_with_rollout` ai_planner.gd:
/// 150-155, written AFTER the sort, so the array is in ranked order and `idx`
/// is the candidate's position in the unsorted build order.
#[derive(Debug, Clone, Deserialize)]
pub struct Scored {
    pub idx: i64,
    pub unit: String,
    pub kind: i64,
    pub score: f64,
}

/// One entry of `trace.rs` — ai_planner.gd:203-204: the ROLLOUT value of one
/// pool candidate, in the order the pool was played out. This is the number
/// milestone M2-2 reproduces.
#[derive(Debug, Clone, Copy, Deserialize)]
pub struct RolloutValue {
    pub idx: i64,
    pub rs: f64,
}

/// `AiPlanner.plan_with_rollout`'s `expectation` — ai_planner.gd:273.
#[derive(Debug, Clone, Copy, Default, Deserialize)]
pub struct Expectation {
    #[serde(default)]
    pub before: f64,
    #[serde(default)]
    pub after: f64,
}

/// The pick's `runner_up` — the SECOND best rolled candidate (:274). The
/// GDScript writes an EMPTY dictionary when the pool held a single candidate,
/// which is why `action` is optional rather than the whole record.
#[derive(Debug, Clone, Default, Deserialize)]
pub struct RunnerRec {
    #[serde(default)]
    pub unit_key: String,
    #[serde(default)]
    pub action: Option<Candidate>,
    #[serde(default)]
    pub score: f64,
}

/// The RECORDED pick — the dictionary `plan_with_rollout` returned
/// (ai_planner.gd:272-275), minus `intent` (a battle-log label, not a decision).
/// This is the M2-3 oracle.
#[derive(Debug, Clone, Default, Deserialize)]
pub struct PickRec {
    #[serde(default)]
    pub used: bool,
    #[serde(default)]
    pub unit_key: String,
    #[serde(default)]
    pub action: Option<Candidate>,
    #[serde(default)]
    pub expectation: Expectation,
    #[serde(default)]
    pub waits: i64,
    #[serde(default)]
    pub rolled_units: Vec<String>,
    #[serde(default)]
    pub runner_up: RunnerRec,
}

/// `AiPlanner.trace` — the search bookkeeping `AiActRecorder.finish` attaches
/// (act_recorder.gd:80-82). `arbitration` carries the stochastic arbitration's
/// own verdict (:263-264); M2-4 reproduces it from the recorded `sig`, and a
/// corpus that never triggered it must still be able to PROVE that, so the field
/// is read either way.
#[derive(Debug, Default, Deserialize)]
struct PlainTrace {
    #[serde(default)]
    menus: HashMap<String, Vec<Candidate>>,
    #[serde(default)]
    scored: Vec<Scored>,
    /// The `idx` of every candidate that survived the prefilter, in pool order.
    #[serde(default)]
    pool_idx: Vec<i64>,
    #[serde(default)]
    rs: Vec<RolloutValue>,
    /// Positions in the SORTED `scored` array, not `idx` values (:210, :217).
    #[serde(default = "neg_one")]
    best_idx: i64,
    #[serde(default = "neg_one")]
    runner_idx: i64,
    /// `null` unless the stochastic arbitration decided that pick.
    #[serde(default)]
    arbitration: serde_json::Value,
}

/// `trace.arbitration` (ai_planner.gd:263-264) as a typed record — the M2-4
/// oracle. `sig` is the playout signature AT RECORD TIME and is an INPUT to the
/// port, not something it recomputes (see `arbitration.rs`'s module header).
#[derive(Debug, Clone, Copy, Deserialize)]
pub struct ArbitrationRec {
    pub sig: i64,
    /// Playouts run PER BRANCH: 3, 5 or 7.
    pub n: i64,
    pub sum_b: f64,
    pub sum_r: f64,
    pub swapped: bool,
}

fn neg_one() -> i64 {
    -1
}

/// The per-act `"statics"` object — `AiActRecorder.begin` act_recorder.gd:62-63.
/// These are settings the search read off class statics rather than off the
/// state, so a replay that does not restore them replays a different search.
#[derive(Debug, Clone, Default, Deserialize)]
pub struct ActStatics {
    /// `AiPlanner.opener_seat` — true when OUR side opened the current round.
    /// `blend_score` in rollout.rs branches on it under seat modes 1 and 2.
    #[serde(default)]
    pub opener_seat: bool,
    #[serde(default)]
    pub playout_search: bool,
    /// `AiMissionEval.fit_mode` — `score.rs` ports the HAND half only.
    #[serde(default)]
    pub fit_mode: bool,
    /// `AiPlanner.playout_net` — a NON-empty dict routes every imagined
    /// activation through a trained network (the planner's network policy step),
    /// which this port declines rather than approximates.
    #[serde(default)]
    pub playout_net: serde_json::Value,
    /// NML-1158b step 5 — `AiPlanner.policy_mode` (design §4/§7 step 5):
    /// "order" re-ranks WITHIN each unit's own PHASE-2 slots by the trained
    /// policy net (`policy.rs`); absent/`"off"` is the recorded default and
    /// byte-identical to before this field existed.
    #[serde(default)]
    pub policy_mode: PolicyMode,
}

/// The `policy_mode` knob's two settings — same string-enum pattern as
/// `Sighting`. "pick" (the net AS the scorer, design §4) is out of scope
/// until ORDER mode clears its own 600-gate, so this build reads only these.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum PolicyMode {
    #[default]
    Off,
    Order,
}

impl ActStatics {
    /// True when the recording used the heuristic playout this port implements.
    pub fn heuristic_playout(&self) -> bool {
        match &self.playout_net {
            serde_json::Value::Null => true,
            serde_json::Value::Object(m) => m.is_empty(),
            _ => false,
        }
    }
}

#[derive(Deserialize)]
struct PlainAct {
    round: i64,
    player: i64,
    state: PlainState,
    #[serde(default)]
    pool: Vec<String>,
    /// `AiActRecorder._charge_illegal_matrix` — "attacker|victim" -> the live
    /// gate's answer at the pair's ROOT gap.
    #[serde(default)]
    charge_illegal: HashMap<String, bool>,
    /// `AiActRecorder._charge_illegal_grid` — "attacker|victim" -> 29 answers at
    /// gaps 0", 0.5", ... 14".
    #[serde(default)]
    charge_illegal_grid: HashMap<String, Vec<bool>>,
    #[serde(default)]
    trace: PlainTrace,
    #[serde(default)]
    statics: ActStatics,
    #[serde(default)]
    pick: Option<PickRec>,
}

/// `AiActRecorder.GATE_GRID_STEPS` / `GATE_GRID_STEP_IN` — act_recorder.gd:239-240.
pub const GATE_GRID_STEPS: usize = 29;
pub const GATE_GRID_STEP_IN: f64 = 0.5;

#[derive(Debug)]
pub struct Act {
    pub round: i64,
    pub player: i64,
    pub state: State,
    /// The un-activated units the search chose between, in the state's own order.
    pub pool: Vec<String>,
    pub charge_illegal: HashMap<String, bool>,
    pub charge_illegal_grid: HashMap<String, Vec<bool>>,
    /// The RECORDED menu per pool unit — the oracle `menu::candidates` replays.
    pub menus: HashMap<String, Vec<Candidate>>,
    /// Every (unit, candidate) pair the 1-ply prefilter scored, RANKED.
    pub scored: Vec<Scored>,
    /// The `idx` of every candidate that reached a full rollout, in pool order.
    pub pool_idx: Vec<i64>,
    /// The RECORDED rollout value per pool candidate — the M2-2 oracle.
    pub rs: Vec<RolloutValue>,
    pub best_idx: i64,
    pub runner_idx: i64,
    pub statics: ActStatics,
    /// `trace.arbitration` — `Value::Null` unless the playout arbitration fired.
    pub arbitration: serde_json::Value,
    pub pick: Option<PickRec>,
}

impl Act {
    /// The typed `trace.arbitration`, or `None` when it did not fire on this act.
    /// A present-but-malformed record panics rather than reading as "absent":
    /// a gate that quietly skipped it would report green on nothing.
    pub fn arbitration_rec(&self) -> Option<ArbitrationRec> {
        if self.arbitration.is_null() {
            return None;
        }
        Some(
            serde_json::from_value(self.arbitration.clone())
                .unwrap_or_else(|e| panic!("trace.arbitration: {e}")),
        )
    }
}

#[derive(Debug)]
pub struct ActCorpus {
    /// The HEADER table — the deployment reading. The table an act is actually
    /// replayed on is `act.state.profiles`, which carries that activation's own
    /// dynamic reading (NML-1073 M2-5b); ask `nml_core::act_statics` for the
    /// matching per-act `UnitStatic` closures rather than deriving them here.
    pub profiles: Rc<Profiles>,
    pub terrain: Terrain,
    pub knobs: Knobs,
    pub acts: Vec<Act>,
}

/// The header's mission stamp — `act_recorder.gd` writes id + the catalog's
/// family and scoring from the arena selector's `NML_MISSION`. Only `id` is
/// required when the block is present: a stamp without one is a malformed
/// record and refuses the whole header, loudly.
#[derive(Debug, Clone, Deserialize)]
pub struct Mission {
    pub id: String,
    #[serde(default)]
    pub family: String,
    #[serde(default)]
    pub scoring: String,
    /// Attack & Defend only: P1's role ("attacker"/"defender") and the match length; absent otherwise.
    #[serde(default)]
    pub role_p1: String,
    #[serde(default)]
    pub rounds: i64,
}

/// The header line's three products — the profile table, the board and the
/// search knobs. Factored out of `read_acts` so a caller that never sees the
/// file (the Python seam, NML-1073 M3-1) builds them from the SAME code path
/// instead of a second reading of the header.
#[derive(Debug)]
pub struct ActHeader {
    pub profiles: Rc<Profiles>,
    pub terrain: Terrain,
    pub knobs: Knobs,
    /// The stamped mission, or `None` for every header written before the
    /// stamp existed (and the core's own header shape). Read `mission_id()`,
    /// not this field, when you need an id to grade by.
    pub mission: Option<Mission>,
}

impl ActHeader {
    /// The stamped mission id, or "duel" — the fallback the table stamps for
    /// a game that chose no mission, and what every header recorded before
    /// the stamp existed reads as.
    pub fn mission_id(&self) -> &str {
        self.mission.as_ref().map(|m| m.id.as_str()).unwrap_or("duel")
    }
}

/// Parses one act-corpus header line (`{"kind":"header", ...}`).
/// Search knobs the core no longer has, each with the JSON value of the one behaviour it kept. A header
/// that still stamps one parses as before: the key is ignored with a log line (`retired_knob_lines`), and
/// a value other than the kept one names the record UNSUPPORTED, since the arm that searched it is gone.
pub const RETIRED_KNOBS: &[(&str, &str)] = &[
    // The imagination's table-fidelity seams, all on in the shipped game: records searched with any of them
    // off are unsupported (they replay with the shipped imagination).
    ("morale_by_probability", "true"),
    ("reply_v2", "true"),
    ("reply_skip_activated", "true"),
    ("reply_hold_gate", "true"),
    ("reply_threat_by_speed", "true"),
    ("range_by_base_edge", "true"),
    ("fire_in_range_only", "true"),
    ("casualties_bearers_last", "true"),
    ("hero_counts_in_size", "true"),
    ("fearless_roll_when_shaken", "true"),
    // The shipped menu and root routing: the ADVANCE+shoot leg (with the resolve's permission for it),
    // three extra shot targets, the advance to the marker with a shot, path-checked charges, routed roots.
    ("menu_wide", "true"),
    ("moved_shoot", "true"),
    ("menu_all_targets", "3"),
    ("menu_advance_obj_shoot", "true"),
    ("charge_needs_path", "true"),
    ("route_root", "true"),
    // The leaf's eval: the held-marker arm with points weighting and no threat after the last round.
    ("eval_variant", "4"),
    ("strength_by_points", "true"),
    ("no_end_threat", "true"),
    // The scripted tail after the opener: every root rollout stops right after the opener (the shipped
    // leaf), so the tail's horizon, caps, round-end bookkeeping, next-round opener and blend weights go.
    ("leaf_opener_only", "true"),
    ("horizon", "3"),
    ("tail_cap_p1", "0"),
    ("tail_cap_p2", "0"),
    ("imagined_round_end", "true"),
    ("depth_discount", "0.5"),
    ("seat_mode", "0"),
    ("opener_by_finish", "true"),
    // Menu legs and leaf arms never shipped, the menu widths folded to one, and the resolve's sight
    // question folded ON in the menu (in a game `los_clear` is true for every pair, so ON == OFF there).
    ("menu_targets", "false"),
    ("menu_holders", "false"),
    ("leaf_frac_strength", "false"),
    ("menu_advance_k", "1"),
    ("playout_rush_k", "1"),
    ("menu_los", "true"),
    // The nested opponent reply search inside every root rollout: a closed arm, off in every shipped header.
    ("reply_by_net", "false"),
    ("reply_top_k", "0"),
    ("reply_horizon", "0"),
    ("reply_pool_cap", "0"),
    ("reply_menu_restricted", "false"),
    // The recursive tree search: a closed experiment arm; every shipped header searches one-ply.
    ("search_mode", "\"oneply\""),
    ("tree_leaf", "\"blend\""),
    ("tree_dice", "\"ev\""),
    ("tree_budget", "128"),
    ("tree_samples", "4"),
    ("tree_batch", "8"),
    ("tree_opp_batch", "0"),
    ("tree_opp_shuffle", "0"),
    ("tree_wall_ms", "0"),
    ("tree_widen", "0"),
    ("tree_puct", "0"),
    ("tree_opponent_own_leaf", "false"),
    // The grid widening (cells proposed per widened unit): a closed experiment arm, off in every shipped header.
    ("grid_k", "0"),
    ("grid_units", "0"),
    ("grid_proposer", "0"),
    ("grid_margin", "0"),
    ("grid_shuffle", "0"),
    ("grid_batch", "0"),
    ("grid_budget", "0"),
];

/// One log line per retired knob a header's `knobs` object carries (see `RETIRED_KNOBS`).
pub fn retired_knob_lines(knobs: &serde_json::Value) -> Vec<String> {
    let mut out = Vec::new();
    for &(name, kept) in RETIRED_KNOBS {
        let Some(v) = knobs.get(name) else { continue };
        let kept: serde_json::Value = serde_json::from_str(kept).unwrap_or(serde_json::Value::Null);
        let same = match (v.as_f64(), kept.as_f64()) {
            (Some(a), Some(b)) => a == b,
            _ => *v == kept,
        };
        out.push(if same {
            format!("retired knob {name}={v} ignored (the kept behaviour)")
        } else {
            format!("retired knob {name}={v} ignored: UNSUPPORTED record, searched by an arm the core no longer has")
        });
    }
    out
}

pub fn read_act_header(text: &str) -> Result<ActHeader, String> {
    let raw: serde_json::Value = serde_json::from_str(text).map_err(|e| format!("act header: {e}"))?;
    for line in retired_knob_lines(&raw["knobs"]) {
        eprintln!("act header: {line}");
    }
    // Parse the typed header from the original text: Ordered<Profile> must
    // retain JSON insertion order, which serde_json::Value would sort.
    let mut header: Header = serde_json::from_str(text).map_err(|e| format!("act header: {e}"))?;
    header.knobs.rules_epoch = record_rules_epoch(&raw["knobs"], &raw["prescreen"]);
    if header.knobs.deadline_us < 0 {
        return Err(format!("deadline_us {}: must be >= 0 (0 = off)", header.knobs.deadline_us));
    }
    header_of(header).map_err(|e| format!("act header: {e}"))
}

fn header_of(header: Header) -> Result<ActHeader, String> {
    // `books` present ⇒ a table recording ⇒ the recorded bands carry every
    // grant (see `Header::books`). Core-written records and every fixture
    // have no `books`, so the flag reads back `false` there.
    let bands_prefolded = header.books.is_some();
    let terrain = match &header.terrain {
        Some(t) => Terrain::build(t),
        None => Terrain::absent(),
    };
    let mut profiles = Profiles::default();
    for (k, p) in header.profiles.0 {
        profiles.index.insert(k, profiles.list.len());
        profiles.list.push(p);
    }
    crate::io::index_spawn_profiles(
        &mut profiles,
        header.spawn_profiles,
        "",
        header.knobs.rules_epoch,
    )?;
    Ok(ActHeader {
        profiles: Rc::new(profiles),
        terrain,
        knobs: Knobs { bands_prefolded, ..header.knobs },
        mission: header.mission,
    })
}

/// Reads `acts.jsonl` into the profile table, the board and the activations.
pub fn load_acts(path: &str) -> Result<ActCorpus, String> {
    let file = File::open(path).map_err(|e| format!("{path}: {e}"))?;
    read_acts(BufReader::new(file), path)
}

/// Same, from any reader — `origin` only labels the error messages.
pub fn read_acts<R: BufRead>(reader: R, origin: &str) -> Result<ActCorpus, String> {
    let path = origin;
    let mut lines = reader.lines();
    let head = lines
        .next()
        .ok_or_else(|| format!("{path}: empty file"))?
        .map_err(|e| e.to_string())?;
    let ActHeader { profiles, terrain, knobs, .. } =
        read_act_header(&head).map_err(|e| format!("{path}:1 {e}"))?;
    // NML-1073 M2-5b: the header table is the DEPLOYMENT reading. Every act
    // carries its own reading of the fields a live game rewrites, and the state
    // that act is replayed on gets the table THAT says — interned, so acts that
    // read alike share one table (and one derived `UnitStatic` closure).
    let mut profile_cache = ProfileCache::new(Rc::clone(&profiles));
    let mut cache: Option<Rc<Roster>> = None;
    let mut acts = Vec::new();
    for (i, line) in lines.enumerate() {
        let line = line.map_err(|e| e.to_string())?;
        if line.trim().is_empty() {
            continue;
        }
        let pa: PlainAct =
            serde_json::from_str(&line).map_err(|e| format!("{path}:{}: {e}", i + 2))?;
        let roster = roster_of(&pa.state, &profiles, &mut cache)?;
        spawn_templates_of(&pa.state, &profiles, knobs.rules_epoch)?;
        let eff = profile_cache.effective(&roster, &pa.state.dyn_profiles());
        acts.push(Act {
            round: pa.round,
            player: pa.player,
            state: state_of(pa.state, &eff, roster, knobs.rules_epoch),
            pool: pa.pool,
            charge_illegal: pa.charge_illegal,
            charge_illegal_grid: pa.charge_illegal_grid,
            menus: pa.trace.menus,
            scored: pa.trace.scored,
            pool_idx: pa.trace.pool_idx,
            rs: pa.trace.rs,
            best_idx: pa.trace.best_idx,
            runner_idx: pa.trace.runner_idx,
            statics: pa.statics,
            arbitration: pa.trace.arbitration,
            pick: pa.pick,
        });
    }
    Ok(ActCorpus { profiles, terrain, knobs, acts })
}

#[cfg(test)]
mod tests {
    /// A game recorded at epoch 97 builds its units without the gains pass (the Python list loader reads this gate; the
    /// by-value Banner check at 97 is `test_command_gains.py::test_a_record_at_epoch_97_builds_no_banner`).
    #[test]
    fn a_record_at_epoch_97_builds_without_the_command_gains() {
        assert!(!rule_on(97, super::EPOCH_98_COMMAND_GAINS), "97: no gains pass");
        assert!(rule_on(98, super::EPOCH_98_COMMAND_GAINS), "98: the gains pass");
    }

    /// The command-upgrade gains pass starts at 98: a record at 97 builds its units without it, a fresh one with it.
    #[test]
    fn command_gains_start_at_98() {
        assert_eq!(super::EPOCH_98_COMMAND_GAINS, 98);
        assert!(!rule_on(97, super::EPOCH_98_COMMAND_GAINS), "a record at 97 replays as recorded");
        assert!(rule_on(CURRENT_RULES_EPOCH, super::EPOCH_98_COMMAND_GAINS), "a fresh play_game() stamps it on");
    }

    use super::{
        read_act_header, record_rules_epoch, rule_on, MeleeReach, CURRENT_RULES_EPOCH, EPOCH_3_TABLE_RULES,
        EPOCH_4_TABLE_RULES, EPOCH_5_TABLE_RULES, EPOCH_6_TABLE_RULES, EPOCH_7_TABLE_RULES, EPOCH_73_V36,
        EPOCH_74_CLIMB_COST, EPOCH_75_TABLE_FIXES, EPOCH_76_MOVE_FIXES, EPOCH_77_CHARGE_CAP, EPOCH_78_FLIER_CUT, EPOCH_79_EV_MOVED_ROUND, EPOCH_80_ROLLOUT_CUMBERSOME,
        EPOCH_81_SHAKEN_KEEPS_MORALE_BUFF, EPOCH_82_IGNORE_BY_NAME, EPOCH_83_LONE_HERO_TARGET, EPOCH_84_IGNORE_GROUPS, EPOCH_85_INDIRECT_GATE,
        EPOCH_86_VOLLEY_HEIGHT_REACH, EPOCH_87_WALKED_DANGEROUS, EPOCH_88_SPLIT_LONE_HERO, EPOCH_89_SHARED_BEARERS,
        EPOCH_90_JOINED_ONE_RECOVERY, EPOCH_91_JOINED_HERO_FATIGUE, EPOCH_92_MELEE_CAUSES, EPOCH_93_DANGER_RULES_RIDER,
        EPOCH_94_PARITY_BATCH, EPOCH_95_PARITY_BATCH, EPOCH_96_PARITY_BATCH, EPOCH_199_MARK_GRANTS,
    };

    #[test]
    fn unit_imprecise_gate_starts_at_96() {
        assert_eq!(super::EPOCH_96_PARITY_BATCH, 96);
        assert!(!rule_on(95, super::EPOCH_96_PARITY_BATCH), "a record at 95 keeps the unit-borne Imprecise unread");
        assert!(rule_on(96, super::EPOCH_96_PARITY_BATCH));
    }

    #[test]
    fn unit_bane_alias_gate_starts_at_96() {
        assert_eq!(super::EPOCH_96_PARITY_BATCH, 96);
        assert!(!rule_on(95, super::EPOCH_96_PARITY_BATCH), "a record at 95 keeps the flat unit alias read");
        assert!(rule_on(96, super::EPOCH_96_PARITY_BATCH));
    }

    #[test]
    fn takedown_shot_per_model_gate_starts_at_96() {
        assert_eq!(super::EPOCH_96_PARITY_BATCH, 96);
        assert!(!rule_on(95, super::EPOCH_96_PARITY_BATCH), "a record at 95 keeps the single bonus die");
        assert!(rule_on(96, super::EPOCH_96_PARITY_BATCH));
    }

    #[test]
    fn spotter_roll_record_gate_starts_at_96() {
        assert_eq!(super::EPOCH_96_PARITY_BATCH, 96);
        assert!(!rule_on(95, super::EPOCH_96_PARITY_BATCH), "a record at 95 keeps the silent spotter draw");
        assert!(rule_on(96, super::EPOCH_96_PARITY_BATCH));
    }

    #[test]
    fn enhanced_primal_needs_primal_gate_starts_at_96() {
        assert_eq!(super::EPOCH_96_PARITY_BATCH, 96);
        assert!(!rule_on(95, super::EPOCH_96_PARITY_BATCH), "a record at 95 keeps the grant's own extras group");
        assert!(rule_on(96, super::EPOCH_96_PARITY_BATCH));
    }

    #[test]
    fn upr_needs_shot_gate_starts_at_95() {
        assert_eq!(super::EPOCH_95_PARITY_BATCH, 95);
        assert!(!rule_on(94, super::EPOCH_95_PARITY_BATCH), "a record at 94 keeps the die of a volley with nothing in reach");
    }

    /// meleefix: the consolidation plan is read from 96 on; a record at 95 keeps the old greedy goal.
    #[test]
    fn consolidate_plan_gate_starts_at_96() {
        assert_eq!(super::EPOCH_96_PARITY_BATCH, 96);
        assert!(!rule_on(95, super::EPOCH_96_PARITY_BATCH), "a record at 95 keeps the old greedy consolidation goal");
        assert!(rule_on(96, super::EPOCH_96_PARITY_BATCH));
    }

    /// Heightfield plan step 7 (the placeholder became the frozen batch epoch at the 94 bump): the gate is 94, on in a fresh game, off one
    /// epoch below.
    #[test]
    fn the_height_gate_is_on_from_the_epoch_94_batch() {
        use super::EPOCH_94_PARITY_BATCH as gate;
        assert_eq!(gate, 94);
        assert!(rule_on(CURRENT_RULES_EPOCH, gate), "a fresh play_game() reads the heightfield gate");
        assert!(!rule_on(gate - 1, gate) && rule_on(gate, gate));
    }

    /// The CLASS FIX's one gate (external review 03.09. item 3 / F9):
    /// `rule_on` is a plain `>=`, tested at its own boundary — `since_epoch`
    /// itself turns a rule on, one below it does not, and above it stays on.
    /// Cover from sight blockers is off for every record stamped 94 or below.
    #[test]
    fn cover_screen_gate_starts_at_95() {
        assert_eq!(super::EPOCH_95_PARITY_BATCH, 95);
        assert!(!rule_on(94, super::EPOCH_95_PARITY_BATCH), "a record at 94 replays terrain-only cover");
        assert!(rule_on(95, super::EPOCH_95_PARITY_BATCH), "a record at 95 reads cover from sight blockers");
    }

    #[test]
    fn volley_deadly_stops_gate_starts_at_95() {
        assert_eq!(super::EPOCH_95_PARITY_BATCH, 95);
        assert!(!rule_on(94, super::EPOCH_95_PARITY_BATCH), "a record at 94 rolls every Deadly wound's ignore dice");
    }

    #[test]
    fn volley_defence_declared_gate_starts_at_95() {
        assert_eq!(super::EPOCH_95_PARITY_BATCH, 95);
        assert!(!rule_on(94, super::EPOCH_95_PARITY_BATCH), "a record at 94 drops the defence reads of a wiped target");
        let at = |e: u32| crate::unit::Ctx { rules_epoch: e, guarded: true, shielded: true, stealth: true, ..Default::default() }.wiped();
        let (old, new) = (at(94), at(super::EPOCH_95_PARITY_BATCH));
        assert!(!old.guarded && !old.shielded && !old.stealth, "94: a wiped target lends nothing");
        assert!(new.guarded && new.shielded, "95: Guarded and Shielded stay as declared");
        assert!(!new.stealth, "95: the to-hit penalty still drops");
    }

    #[test]
    fn wiped_to_hit_declared_gate_starts_at_97() {
        assert_eq!(super::EPOCH_97_WIPED_TO_HIT_DECLARED, 97);
        assert!(!rule_on(96, super::EPOCH_97_WIPED_TO_HIT_DECLARED), "a record at 96 replays as recorded");
        assert!(rule_on(CURRENT_RULES_EPOCH, super::EPOCH_97_WIPED_TO_HIT_DECLARED), "a fresh play_game() stamps it on");
        let at = |e: u32| crate::unit::Ctx { rules_epoch: e, stealth: true, evasive: true, aircraft_hit_penalty: 1, ..Default::default() }.wiped();
        let (old, new) = (at(96), at(super::EPOCH_97_WIPED_TO_HIT_DECLARED));
        assert!(!old.stealth && !old.evasive && old.aircraft_hit_penalty == 0, "96: a wiped target drops its to-hit penalties");
        assert!(new.stealth && new.evasive && new.aircraft_hit_penalty == 1, "97: they hold for the weapons still to fire");
        assert!(!new.fortified && !new.regeneration, "97: the per-hit carrier reads still drop");
    }

    #[test]
    fn rule_on_is_true_from_its_since_epoch_onward() {
        assert!(!rule_on(0, 1), "epoch 0 is before since_epoch 1: off");
        assert!(rule_on(1, 1), "epoch reaches its own since_epoch: on");
        assert!(rule_on(2, 1), "epoch past its since_epoch: on");
        assert!(!rule_on(0, CURRENT_RULES_EPOCH), "epoch 0 is before every future port");
    }

    /// Wave 4 (epoch 6 -> 7): bumping the live epoch must NOT shift the six
    /// families frozen at epoch 3. A record stamped `rules_epoch: 3` keeps
    /// all six ON (`EPOCH_3_TABLE_RULES`) while getting none of wave 4's
    /// rules yet (`EPOCH_7_TABLE_RULES`) — and a fresh header stamps the
    /// new, bumped epoch.
    #[test]
    fn epoch_7_bump_keeps_the_six_epoch_3_families_frozen() {
        assert_eq!(CURRENT_RULES_EPOCH, EPOCH_199_MARK_GRANTS, "the live epoch is EPOCH_199_MARK_GRANTS");
        assert_eq!(EPOCH_3_TABLE_RULES, 3, "the six epoch-3 families stay frozen at 3, forever");
        assert!(
            rule_on(3, EPOCH_3_TABLE_RULES),
            "a record at epoch 3 still replays with the six families ON"
        );
        assert!(
            !rule_on(3, EPOCH_7_TABLE_RULES),
            "a record at epoch 3 gets none of wave 4's rules"
        );
        let head = r#"{"kind":"header","profiles":{},"knobs":{"rules_epoch":199}}"#;
        let header = read_act_header(head).expect("a fresh-epoch header parses");
        assert_eq!(
            header.knobs.rules_epoch, CURRENT_RULES_EPOCH,
            "a fresh play_game() now stamps the bumped epoch"
        );
    }

    /// Epoch 75 (core ports of #2612/#2613/#2615): a record stamped 74 keeps every gate of the
    /// three ports closed, a fresh record at 75 opens them, and the 3.6 wave and the climb cost stay on.
    #[test]
    fn epoch_75_gate_is_closed_at_epoch_74_and_open_from_75() {
        assert!(!rule_on(EPOCH_74_CLIMB_COST, EPOCH_75_TABLE_FIXES), "a record at 74 replays without the 75 ports");
        assert!(rule_on(EPOCH_75_TABLE_FIXES, EPOCH_75_TABLE_FIXES), "a record at 75 gets the 75 ports");
        assert!(rule_on(EPOCH_75_TABLE_FIXES, EPOCH_74_CLIMB_COST), "75 keeps the climb cost on");
        assert!(rule_on(EPOCH_75_TABLE_FIXES, EPOCH_73_V36), "75 keeps every 3.6 rule on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_75_TABLE_FIXES), "a fresh play_game() stamps the 75 ports on");
    }

    /// Epoch 76 (move fixes E1-E3): a record stamped 75 keeps every move-fix gate closed, a fresh record at 76 opens
    /// them, and 76 keeps the 75 ports, the climb cost and the 3.6 wave on.
    #[test]
    fn epoch_76_gate_is_closed_at_epoch_75_and_open_from_76() {
        assert!(!rule_on(EPOCH_75_TABLE_FIXES, EPOCH_76_MOVE_FIXES), "a record at 75 replays without the move fixes");
        assert!(rule_on(EPOCH_76_MOVE_FIXES, EPOCH_76_MOVE_FIXES), "a record at 76 gets the move fixes");
        assert!(rule_on(EPOCH_76_MOVE_FIXES, EPOCH_75_TABLE_FIXES), "76 keeps the 75 ports on");
        assert!(rule_on(EPOCH_76_MOVE_FIXES, EPOCH_74_CLIMB_COST), "76 keeps the climb cost on");
        assert!(rule_on(EPOCH_76_MOVE_FIXES, EPOCH_73_V36), "76 keeps every 3.6 rule on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_76_MOVE_FIXES), "a fresh play_game() stamps the move fixes on");
    }

    /// Epoch 77 (#183 charge cap): a record stamped 76 replays the uncapped charge trails, a fresh record caps them.
    #[test]
    fn epoch_77_gate_is_closed_at_epoch_76_and_open_from_77() {
        assert!(!rule_on(EPOCH_76_MOVE_FIXES, EPOCH_77_CHARGE_CAP), "a record at 76 replays without the charge cap");
        assert!(rule_on(EPOCH_77_CHARGE_CAP, EPOCH_77_CHARGE_CAP), "a record at 77 gets the charge cap");
        assert!(rule_on(EPOCH_77_CHARGE_CAP, EPOCH_76_MOVE_FIXES), "77 keeps the move fixes on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_77_CHARGE_CAP), "a fresh play_game() stamps the charge cap on");
    }

    /// Epoch 78 (#2827 flier cut): a record stamped 77 replays without the cut, a fresh record cuts.
    #[test]
    fn epoch_78_gate_is_closed_at_epoch_77_and_open_from_78() {
        assert!(!rule_on(EPOCH_77_CHARGE_CAP, EPOCH_78_FLIER_CUT), "a record at 77 replays without the flier cut");
        assert!(rule_on(EPOCH_78_FLIER_CUT, EPOCH_78_FLIER_CUT), "a record at 78 gets the flier cut");
        assert!(rule_on(EPOCH_78_FLIER_CUT, EPOCH_77_CHARGE_CAP), "78 keeps the charge cap on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_78_FLIER_CUT), "a fresh play_game() stamps the flier cut on");
    }

    /// Epoch 79 (FAB-A5): a record stamped 78 replays the stamp-blind EV defender, a fresh record reads the stamp.
    #[test]
    fn epoch_79_gate_is_closed_at_epoch_78_and_open_from_79() {
        assert!(!rule_on(EPOCH_78_FLIER_CUT, EPOCH_79_EV_MOVED_ROUND), "a record at 78 replays without the EV stamp");
        assert!(rule_on(EPOCH_79_EV_MOVED_ROUND, EPOCH_79_EV_MOVED_ROUND), "a record at 79 gets the EV stamp");
        assert!(rule_on(EPOCH_79_EV_MOVED_ROUND, EPOCH_78_FLIER_CUT), "79 keeps the flier cut on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_79_EV_MOVED_ROUND), "a fresh play_game() stamps the EV stamp on");
    }

    /// Epoch 80 (ai_03b): a record stamped 79 replays the old rollout menu, a fresh record restricts Cumbersome.
    #[test]
    fn epoch_80_gate_is_closed_at_epoch_79_and_open_from_80() {
        assert!(!rule_on(EPOCH_79_EV_MOVED_ROUND, EPOCH_80_ROLLOUT_CUMBERSOME), "a record at 79 replays the old menu");
        assert!(rule_on(EPOCH_80_ROLLOUT_CUMBERSOME, EPOCH_80_ROLLOUT_CUMBERSOME), "a record at 80 gets the restriction");
        assert!(rule_on(EPOCH_80_ROLLOUT_CUMBERSOME, EPOCH_79_EV_MOVED_ROUND), "80 keeps the EV stamp on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_80_ROLLOUT_CUMBERSOME), "a fresh play_game() stamps it on");
    }

    /// Epoch 81: a record stamped 80 replays the old morale-buff spend, a fresh record keeps the buff of a Shaken unit's auto-failed test.
    #[test]
    fn epoch_81_gate_is_closed_at_epoch_80_and_open_from_81() {
        assert!(!rule_on(EPOCH_80_ROLLOUT_CUMBERSOME, EPOCH_81_SHAKEN_KEEPS_MORALE_BUFF), "a record at 80 replays the old spend");
        assert!(rule_on(EPOCH_81_SHAKEN_KEEPS_MORALE_BUFF, EPOCH_81_SHAKEN_KEEPS_MORALE_BUFF), "a record at 81 keeps the buff");
        assert!(rule_on(EPOCH_81_SHAKEN_KEEPS_MORALE_BUFF, EPOCH_80_ROLLOUT_CUMBERSOME), "81 keeps the Cumbersome menu on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_81_SHAKEN_KEEPS_MORALE_BUFF), "a fresh play_game() stamps it on");
    }

    /// Epoch 82: a record stamped 81 replays the folded family roll, a fresh record rolls a bypass by name.
    #[test]
    fn epoch_82_gate_is_closed_at_epoch_81_and_open_from_82() {
        assert!(!rule_on(EPOCH_81_SHAKEN_KEEPS_MORALE_BUFF, EPOCH_82_IGNORE_BY_NAME), "a record at 81 replays the folded roll");
        assert!(rule_on(EPOCH_82_IGNORE_BY_NAME, EPOCH_82_IGNORE_BY_NAME), "a record at 82 rolls by name");
        assert!(rule_on(EPOCH_82_IGNORE_BY_NAME, EPOCH_81_SHAKEN_KEEPS_MORALE_BUFF), "82 keeps the Shaken buff rule on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_82_IGNORE_BY_NAME), "a fresh play_game() stamps it on");
    }

    /// Epoch 83 (S1 shadow soak): a record stamped 82 replays the host-as-target volley, a fresh record shoots the lone hero.
    #[test]
    fn epoch_83_gate_is_closed_at_epoch_82_and_open_from_83() {
        assert!(!rule_on(EPOCH_82_IGNORE_BY_NAME, EPOCH_83_LONE_HERO_TARGET), "a record at 82 replays the host target");
        assert!(rule_on(EPOCH_83_LONE_HERO_TARGET, EPOCH_83_LONE_HERO_TARGET), "a record at 83 shoots the lone hero");
        assert!(rule_on(EPOCH_83_LONE_HERO_TARGET, EPOCH_82_IGNORE_BY_NAME), "83 keeps the by-name roll on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_83_LONE_HERO_TARGET), "a fresh play_game() stamps it on");
    }

    /// Epoch 84: a record stamped 83 replays the one folded ignore roll, a fresh record rolls differently named rules in sequence.
    #[test]
    fn epoch_84_gate_is_closed_at_epoch_83_and_open_from_84() {
        assert!(!rule_on(EPOCH_83_LONE_HERO_TARGET, EPOCH_84_IGNORE_GROUPS), "a record at 83 replays the folded roll");
        assert!(rule_on(EPOCH_84_IGNORE_GROUPS, EPOCH_84_IGNORE_GROUPS), "a record at 84 rolls the groups in sequence");
        assert!(rule_on(EPOCH_84_IGNORE_GROUPS, EPOCH_82_IGNORE_BY_NAME), "84 keeps the by-name bypass on");
        assert!(rule_on(EPOCH_84_IGNORE_GROUPS, EPOCH_83_LONE_HERO_TARGET), "84 keeps the lone hero target on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_84_IGNORE_GROUPS), "a fresh play_game() stamps it on");
    }

    /// Epoch 85: a record stamped 84 replays the pooled gate that ignored a weapon's own Indirect, a fresh record opens it.
    #[test]
    fn epoch_85_gate_is_closed_at_epoch_84_and_open_from_85() {
        assert!(!rule_on(EPOCH_84_IGNORE_GROUPS, EPOCH_85_INDIRECT_GATE), "a record at 84 replays the sighted-only gate");
        assert!(rule_on(EPOCH_85_INDIRECT_GATE, EPOCH_85_INDIRECT_GATE), "a record at 85 lets an Indirect weapon open the gate");
        assert!(rule_on(EPOCH_85_INDIRECT_GATE, EPOCH_84_IGNORE_GROUPS), "85 keeps the ignore groups on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_85_INDIRECT_GATE), "a fresh play_game() stamps it on");
    }

    /// Epoch 86: a record stamped 85 replays the plain base gap, a fresh record honours the vertical reach.
    #[test]
    fn epoch_86_gate_is_closed_at_epoch_85_and_open_from_86() {
        assert!(!rule_on(EPOCH_85_INDIRECT_GATE, EPOCH_86_VOLLEY_HEIGHT_REACH), "a record at 85 replays the height-blind distance");
        assert!(rule_on(EPOCH_86_VOLLEY_HEIGHT_REACH, EPOCH_86_VOLLEY_HEIGHT_REACH), "a record at 86 honours the vertical reach");
        assert!(rule_on(EPOCH_86_VOLLEY_HEIGHT_REACH, EPOCH_85_INDIRECT_GATE), "86 keeps the Indirect gate on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_86_VOLLEY_HEIGHT_REACH), "a fresh play_game() stamps it on");
    }

    /// Epoch 87 (table side): a record stamped 86 replays the planned-route Dangerous count, a fresh record counts the walked route.
    #[test]
    fn epoch_87_gate_is_closed_at_epoch_86_and_open_from_87() {
        assert!(!rule_on(EPOCH_86_VOLLEY_HEIGHT_REACH, EPOCH_87_WALKED_DANGEROUS), "a record at 86 replays the planned-route count");
        assert!(rule_on(EPOCH_87_WALKED_DANGEROUS, EPOCH_87_WALKED_DANGEROUS), "a record at 87 counts the walked route");
        assert!(rule_on(EPOCH_87_WALKED_DANGEROUS, EPOCH_86_VOLLEY_HEIGHT_REACH), "87 keeps the volley height reach on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_87_WALKED_DANGEROUS), "a fresh play_game() stamps it on");
    }

    /// Epoch 88 (S1): a record stamped 87 replays the split group at the empty host, a fresh record shoots its lone hero.
    #[test]
    fn epoch_88_gate_is_closed_at_epoch_87_and_open_from_88() {
        assert!(!rule_on(EPOCH_87_WALKED_DANGEROUS, EPOCH_88_SPLIT_LONE_HERO), "a record at 87 replays the host group");
        assert!(rule_on(EPOCH_88_SPLIT_LONE_HERO, EPOCH_88_SPLIT_LONE_HERO), "a record at 88 shoots the lone hero");
        assert!(rule_on(EPOCH_88_SPLIT_LONE_HERO, EPOCH_87_WALKED_DANGEROUS), "88 keeps the walked-route count on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_88_SPLIT_LONE_HERO), "a fresh play_game() stamps it on");
    }

    #[test]
    fn epoch_90_gate_is_closed_at_epoch_89_and_open_from_90() {
        assert!(!rule_on(EPOCH_89_SHARED_BEARERS, EPOCH_90_JOINED_ONE_RECOVERY), "a record at 89 replays the hero's own die");
        assert!(rule_on(EPOCH_90_JOINED_ONE_RECOVERY, EPOCH_90_JOINED_ONE_RECOVERY), "a record at 90 rolls once per pair");
        assert!(rule_on(EPOCH_90_JOINED_ONE_RECOVERY, EPOCH_89_SHARED_BEARERS), "90 keeps the shared bearers on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_90_JOINED_ONE_RECOVERY), "a fresh play_game() stamps it on");
    }

    #[test]
    fn epoch_96_gate_is_closed_at_epoch_95_and_open_from_96() {
        assert!(!rule_on(EPOCH_95_PARITY_BATCH, EPOCH_96_PARITY_BATCH), "a record at 95 replays every 96 placeholder read the old way");
        assert!(rule_on(EPOCH_96_PARITY_BATCH, EPOCH_96_PARITY_BATCH), "a record at 96 plays the batch");
        assert!(rule_on(EPOCH_96_PARITY_BATCH, EPOCH_95_PARITY_BATCH), "96 keeps the 95 batch on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_96_PARITY_BATCH), "a fresh play_game() stamps it on");
    }

    #[test]
    fn epoch_95_gate_is_closed_at_epoch_94_and_open_from_95() {
        assert!(!rule_on(EPOCH_94_PARITY_BATCH, EPOCH_95_PARITY_BATCH), "a record at 94 replays every 95 placeholder read the old way");
        assert!(rule_on(EPOCH_95_PARITY_BATCH, EPOCH_95_PARITY_BATCH), "a record at 95 plays the batch");
        assert!(rule_on(EPOCH_95_PARITY_BATCH, EPOCH_94_PARITY_BATCH), "95 keeps the 94 batch on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_95_PARITY_BATCH), "a fresh play_game() stamps it on");
    }

    #[test]
    fn epoch_94_gate_is_closed_at_epoch_93_and_open_from_94() {
        assert!(!rule_on(EPOCH_93_DANGER_RULES_RIDER, EPOCH_94_PARITY_BATCH), "a record at 93 replays every placeholder read the old way");
        assert!(rule_on(EPOCH_94_PARITY_BATCH, EPOCH_94_PARITY_BATCH), "a record at 94 plays the batch");
        assert!(rule_on(EPOCH_94_PARITY_BATCH, EPOCH_93_DANGER_RULES_RIDER), "94 keeps the danger, alias and rider reads on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_94_PARITY_BATCH), "a fresh play_game() stamps it on");
    }

    #[test]
    fn epoch_93_gate_is_closed_at_epoch_92_and_open_from_93() {
        assert!(!rule_on(EPOCH_92_MELEE_CAUSES, EPOCH_93_DANGER_RULES_RIDER), "a record at 92 replays the old danger, alias and rider reads");
        assert!(rule_on(EPOCH_93_DANGER_RULES_RIDER, EPOCH_93_DANGER_RULES_RIDER), "a record at 93 plays the new ones");
        assert!(rule_on(EPOCH_93_DANGER_RULES_RIDER, EPOCH_92_MELEE_CAUSES), "93 keeps the melee causes on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_93_DANGER_RULES_RIDER), "a fresh play_game() stamps it on");
    }

    #[test]
    fn epoch_92_gate_is_closed_at_epoch_91_and_open_from_92() {
        assert!(!rule_on(EPOCH_91_JOINED_HERO_FATIGUE, EPOCH_92_MELEE_CAUSES), "a record at 91 replays the old melee causes");
        assert!(rule_on(EPOCH_92_MELEE_CAUSES, EPOCH_92_MELEE_CAUSES), "a record at 92 plays the table's melee causes");
        assert!(rule_on(EPOCH_92_MELEE_CAUSES, EPOCH_91_JOINED_HERO_FATIGUE), "92 keeps the joined hero fatigue on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_92_MELEE_CAUSES), "a fresh play_game() stamps it on");
    }

    #[test]
    fn epoch_91_gate_is_closed_at_epoch_90_and_open_from_91() {
        assert!(!rule_on(EPOCH_90_JOINED_ONE_RECOVERY, EPOCH_91_JOINED_HERO_FATIGUE), "a record at 90 tires the host only");
        assert!(rule_on(EPOCH_91_JOINED_HERO_FATIGUE, EPOCH_91_JOINED_HERO_FATIGUE), "a record at 91 tires the joined heroes too");
        assert!(rule_on(EPOCH_91_JOINED_HERO_FATIGUE, EPOCH_90_JOINED_ONE_RECOVERY), "91 keeps the one-recovery joined pair on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_91_JOINED_HERO_FATIGUE), "a fresh play_game() stamps it on");
    }

    #[test]
    fn epoch_89_gate_is_closed_at_epoch_88_and_open_from_89() {
        assert!(!rule_on(EPOCH_88_SPLIT_LONE_HERO, EPOCH_89_SHARED_BEARERS), "a record at 88 replays the by-name count");
        assert!(rule_on(EPOCH_89_SHARED_BEARERS, EPOCH_89_SHARED_BEARERS), "a record at 89 shares the sighted bearers");
        assert!(rule_on(EPOCH_89_SHARED_BEARERS, EPOCH_88_SPLIT_LONE_HERO), "89 keeps the split lone hero on");
        assert!(rule_on(CURRENT_RULES_EPOCH, EPOCH_89_SHARED_BEARERS), "a fresh play_game() stamps it on");
    }

    /// The WAVE 3 GATE's own reservation (05.09.): `EPOCH_6_TABLE_RULES` must
    /// exclude the Gen-3 recording fleet's stamping-gap window at epoch 5 —
    /// the fleet launched 05.09. 04:27Z at main `bb10c227` and is stamping
    /// `rules_epoch: 5` before any wave-3 rule exists, exactly the shape of
    /// window that poisoned Gen-2b at epoch 4 (`EPOCH_5_TABLE_RULES`'s own
    /// stamping-gap fix, PR #685/#688). Literal integers, never
    /// `CURRENT_RULES_EPOCH`, so this stays true no matter how many later
    /// waves bump the live epoch further.
    #[test]
    fn epoch_6_table_rules_excludes_the_gen3_recording_fleet_at_epoch_5() {
        assert_eq!(
            EPOCH_6_TABLE_RULES, 6,
            "wave 3's gates freeze one PAST the Gen-3 fleet's stamping epoch, not at it"
        );
        assert!(
            !rule_on(5, EPOCH_6_TABLE_RULES),
            "a record stamped rules_epoch:5 (the Gen-3 fleet's own stamping window) gets none of wave 3"
        );
        assert!(
            rule_on(6, EPOCH_6_TABLE_RULES),
            "a record stamped rules_epoch:6 (recorded after this gate) gets wave 3"
        );
    }

    /// The WAVE 4 GATE's own reservation (06.09.): `EPOCH_7_TABLE_RULES` must
    /// exclude every record stamped at the live epoch `6` — wave 3's ports are
    /// already merged and gated at `EPOCH_6_TABLE_RULES`, so `6` is the epoch
    /// fresh recorders stamp TODAY and wave 4's ports do not exist in any of
    /// them. Freezing wave 4's gates at `6` would repeat the WAVE 2
    /// STAMPING-GAP INCIDENT (`EPOCH_5_TABLE_RULES`, PR #685/#688) that wave 3
    /// already had to avoid: a corpus recorded now would silently start
    /// getting wave-4 rules the moment they land. Literal integers, never
    /// `CURRENT_RULES_EPOCH`, so this stays true no matter how many later
    /// waves bump the live epoch further.
    #[test]
    fn epoch_7_table_rules_excludes_records_stamped_at_the_live_epoch_6() {
        assert_eq!(
            EPOCH_7_TABLE_RULES, 7,
            "wave 4's gates freeze one PAST today's live stamping epoch, not at it"
        );
        assert!(
            !rule_on(6, EPOCH_7_TABLE_RULES),
            "a record stamped rules_epoch:6 (today's stamping window) gets none of wave 4"
        );
        assert!(
            rule_on(7, EPOCH_7_TABLE_RULES),
            "a record stamped rules_epoch:7 (recorded after this gate) gets wave 4"
        );
        assert!(
            rule_on(6, EPOCH_6_TABLE_RULES),
            "the same record keeps every wave-3 rule it WAS recorded with"
        );
    }

    /// REGRESSION GUARD (05.09., wave 3's gate PR; extended 06.09. by wave 4):
    /// bumping `CURRENT_RULES_EPOCH` must not silently re-date any of the
    /// constants frozen by earlier waves. Each one keeps its own historical
    /// value forever, no matter how many later waves move the live epoch on.
    #[test]
    fn earlier_waves_frozen_epochs_never_move() {
        assert_eq!(EPOCH_3_TABLE_RULES, 3, "wave 1's six families stay frozen at 3");
        assert_eq!(EPOCH_4_TABLE_RULES, 4, "Lacerate's own recording epoch stays frozen at 4");
        assert_eq!(EPOCH_5_TABLE_RULES, 5, "wave 2's remaining families stay frozen at 5");
        assert_eq!(EPOCH_6_TABLE_RULES, 6, "wave 3's family ports stay frozen at 6");
    }

    /// The WAVE 2 STAMPING-GAP INCIDENT fix itself (04.09.): `EPOCH_5_TABLE_RULES`
    /// must freeze wave 2's five family ports at `5`, NOT `4` — Gen-2b (41,997
    /// records, recorded at main `cf8831d1`) already stamped `rules_epoch: 4`
    /// in the window between `CURRENT_RULES_EPOCH` reaching `4` (PR #671) and
    /// the family ports landing, so freezing at `4` would keep it wrongly
    /// getting wave 2's rules forever. This is the RED/GREEN proof: on the
    /// unbumped code (`CURRENT_RULES_EPOCH == 4`, wave-2 call sites gated on
    /// the literal `4`), a Gen-2b-shaped header (`rules_epoch: 4`) WOULD get
    /// wave 2's rules (`rule_on(4, 4) == true`) — exactly the divergence
    /// found tonight; after this fix it must not.
    #[test]
    fn epoch_5_table_rules_excludes_the_gen2b_stamping_gap_at_epoch_4() {
        assert_eq!(
            EPOCH_5_TABLE_RULES, 5,
            "wave 2's gates freeze one PAST the poisoned epoch-4 stamp, not at it"
        );
        assert!(
            !rule_on(4, EPOCH_5_TABLE_RULES),
            "a record stamped rules_epoch:4 (Gen-2b's stamping-gap window) gets none of wave 2"
        );
        assert!(
            rule_on(5, EPOCH_5_TABLE_RULES),
            "a record stamped rules_epoch:5 (recorded after this fix) gets all of wave 2"
        );
    }

    /// EPOCH GATES BY RECORDING SHA (05.09.): `EPOCH_4_TABLE_RULES` is
    /// Lacerate's OWN frozen value — it merged (`cf8831d1`) BEFORE the
    /// Gen-2b recording fleet launched, so a record stamped `rules_epoch: 4`
    /// (Gen-2b included) gets Lacerate, unlike Utility Buff/Takedown/Surge/
    /// Ambush/Shred (all merged after the fleet launched, all frozen at
    /// `EPOCH_5_TABLE_RULES`).
    #[test]
    fn epoch_4_table_rules_is_lacerates_own_frozen_value() {
        assert_eq!(EPOCH_4_TABLE_RULES, 4, "Lacerate's gate freezes at its own recording epoch, 4");
        assert!(
            rule_on(4, EPOCH_4_TABLE_RULES),
            "a record stamped rules_epoch:4 (Gen-2b's own recording epoch) gets Lacerate"
        );
        assert!(
            !rule_on(3, EPOCH_4_TABLE_RULES),
            "a record stamped rules_epoch:3 (before Lacerate merged) does not get Lacerate"
        );
        assert!(
            rule_on(4, EPOCH_4_TABLE_RULES) && !rule_on(4, EPOCH_5_TABLE_RULES),
            "at rules_epoch:4, Lacerate is ON while the four later families and Shred are OFF"
        );
    }

    /// An absent `rules_epoch` (every corpus recorded before this field
    /// existed) defaults to 0 — "the Gen-0/Gen-1 rule set" — exactly like
    /// `eval_variant` above.
    #[test]
    fn an_absent_rules_epoch_defaults_to_0_and_parses() {
        let head = r#"{"kind":"header","profiles":{},"knobs":{}}"#;
        let header = read_act_header(head).expect("no knobs at all still parses");
        assert_eq!(header.knobs.rules_epoch, 0);
    }

    #[test]
    fn record_epoch_uses_the_playing_build_only_when_the_record_has_no_stamp() {
        let ps = serde_json::json!({"rules_epoch": 3, "core_build": {"rules_epoch": 64}});
        assert_eq!(record_rules_epoch(&serde_json::json!({"rules_epoch": 7}), &ps), 7);
        assert_eq!(record_rules_epoch(&serde_json::json!({}), &ps), 3);
        assert_eq!(record_rules_epoch(&serde_json::json!({}), &serde_json::json!({"core_build": {"rules_epoch": 64}})), 64);
        assert_eq!(record_rules_epoch(&serde_json::json!({}), &serde_json::Value::Null), 0);
        let header = read_act_header(r#"{"kind":"header","profiles":{},"knobs":{},"prescreen":{"core_build":{"rules_epoch":64}}}"#).unwrap();
        assert_eq!(header.knobs.rules_epoch, 64);
    }

    /// A header that stamps `rules_epoch` carries it through unchanged — the
    /// reading a fresh `play_game()` recording and a replay tool that passes
    /// a record's own key both rely on.
    #[test]
    fn a_stamped_rules_epoch_parses_through() {
        let head = r#"{"kind":"header","profiles":{},"knobs":{"rules_epoch":2}}"#;
        let header = read_act_header(head).expect("a stamped rules_epoch parses");
        assert_eq!(header.knobs.rules_epoch, 2);
    }

    /// The evolved-eval seam's other RED proof — a header asking for a variant
    /// with no registered arm is refused HERE, before it can ever reach
    /// `score::score_hand_variant`'s `unreachable!` fallback.
    #[test]
    fn a_negative_deadline_is_refused_naming_the_key() {
        let head = r#"{"kind":"header","profiles":{},"knobs":{"deadline_us":-1}}"#;
        let err = read_act_header(head).expect_err("a negative allowance is no allowance");
        assert!(err.contains("deadline_us"), "error should name the key: {err}");
    }

    /// W2 S0 (issue #635) — an absent `melee_reach` (every corpus recorded
    /// before this knob existed, and every corpus recorded so far: neither
    /// `TRAINER_KNOBS` nor `act_recorder.gd` stamp it yet) defaults to
    /// `MeleeReach::All`, the enum's own `#[default]` — untouched by the
    /// #635 fix, which moves only `play_game()`'s own default — so a
    /// Gen-0/Gen-1/Gen-2 replay stays byte-identical.
    #[test]
    fn an_absent_melee_reach_defaults_to_all_and_parses() {
        let head = r#"{"kind":"header","profiles":{},"knobs":{}}"#;
        let header = read_act_header(head).expect("no knobs at all still parses");
        assert_eq!(header.knobs.melee_reach, MeleeReach::All);
    }

    /// A header that stamps `melee_reach:"table"` (what a fresh
    /// `play_game()` writes from now on) carries it through unchanged.
    #[test]
    fn a_stamped_melee_reach_table_parses_through() {
        let head = r#"{"kind":"header","profiles":{},"knobs":{"melee_reach":"table"}}"#;
        let header = read_act_header(head).expect("a stamped melee_reach parses");
        assert_eq!(header.knobs.melee_reach, MeleeReach::Table);
    }

    /// The replay-aware half of `EPOCH_19_MOVE_GRANTS_FOLD`: a header WITH
    /// `"books"` is a TABLE recording (`act_recorder.gd:266-268`), so its
    /// recorded `bands` already fold every grant — the header stamps
    /// `bands_prefolded` and the fold's live delta stays off.
    #[test]
    fn a_books_header_stamps_bands_prefolded() {
        let head = r#"{"kind":"header","profiles":{},"knobs":{"rules_epoch":19},"books":{"source":"table","sha256":"x","generated":"y"}}"#;
        let header = read_act_header(head).expect("a header with books parses");
        assert!(
            header.knobs.bands_prefolded,
            "books present ⇒ a table recording ⇒ the recorded bands are pre-folded"
        );
    }

    /// The same header WITHOUT `"books"` — the core's own header shape
    /// (`rows.rs:679`, no writer in `core/nml-core/src` emits the key) —
    /// stays `bands_prefolded: false`: bands fresh, the fold applies.
    #[test]
    fn a_core_written_header_stays_unprefolded() {
        let head = r#"{"kind":"header","profiles":{},"knobs":{"rules_epoch":19}}"#;
        let header = read_act_header(head).expect("the core's own header shape parses");
        assert!(
            !header.knobs.bands_prefolded,
            "no books ⇒ core-written ⇒ bands fresh, the live delta folds"
        );
    }

    /// Wave 6 mission stamp — a header WITH `"mission"` carries the id
    /// through to `ActHeader::mission_id()`. The table stamps id + catalog
    /// family + scoring (`act_recorder.gd`, from `NML_MISSION` and the same
    /// catalog the arena selector validated); the core only needs the id.
    #[test]
    fn a_stamped_mission_id_parses_through() {
        let head = r#"{"kind":"header","profiles":{},"knobs":{},"mission":{"id":"domination","family":"progressive","scoring":"round_vp"}}"#;
        let header = read_act_header(head).expect("a header with mission parses");
        assert_eq!(header.mission_id(), "domination");
    }

    /// Every header recorded before this key existed — and the core's own
    /// header shape — reads as the table's fallback: "duel", the mission
    /// `core_selfplay.gd`/`solo_selfplay.gd` hard-code. Absent stays absent
    /// on the struct (`Option::None`); only the helper answers the fallback.
    #[test]
    fn an_absent_mission_reads_as_duel() {
        let head = r#"{"kind":"header","profiles":{},"knobs":{}}"#;
        let header = read_act_header(head).expect("no mission key still parses");
        assert!(header.mission.is_none());
        assert_eq!(header.mission_id(), "duel");
    }
}
