//! The per-unit STATIC layer: everything `resolve`/`reply_threat` read off a
//! live `GameUnit`, resolved once per game.
//!
//! Four profile-building steps are folded in here, in their original order:
//!   * `profiles_in_range` + `merge_identical`
//!     + `base_profile` — the ranged weapon profiles;
//!   * `melee_profiles_at` — the same shape at range 0, minus the
//!     Strafing filter, which lives in `profiles_in_range` alone;
//!   * `stamp` — the registry-driven facets;
//!   * `ctx_for` + `regen_targets` — the context.
//!
//! Merge-then-stamp is load-bearing, not convenience: `Devout` stamps `surge`
//! onto EVERY profile, so stamping first would let a Surge weapon and a plain
//! one collapse into one merged line that GDScript keeps apart (the merge
//! signature ai_shooting.gd:81-89 is taken before any stamping).
//!
//! Range filtering commutes with the merge — every member of a merge group has
//! the same `range` (it is part of the signature) — so the whole ranged set is
//! merged once here and filtered per call.

use std::borrow::Cow;
use std::rc::Rc;
use std::sync::atomic::{AtomicBool, Ordering};

use crate::acts::{
    rule_on, EPOCH_3_TABLE_RULES, EPOCH_4_TABLE_RULES,
    EPOCH_5_TABLE_RULES, EPOCH_6_TABLE_RULES, EPOCH_7_TABLE_RULES,
    EPOCH_8_PLANNER_MENU, EPOCH_12_MOVE_BUFF, EPOCH_13_WHO_WINS,
    EPOCH_15_MARK_BENEFICIARY, EPOCH_17_SURGE_SCOPE, EPOCH_19_MOVE_GRANTS_FOLD,
    EPOCH_25_ETHEREAL_BANDS, EPOCH_30_SCRAPPER_BOOST, EPOCH_35_UNSTOPPABLE_MELEE,
    EPOCH_39_MORALE_RATING, EPOCH_40_STEADFAST_ROLL, EPOCH_43_BATTLEBORN_ROLL,
    EPOCH_44_SURGE_MARK, EPOCH_46_DISINTEGRATE_REGEN, EPOCH_47_RENDING_SHOOTING_AURA,
    EPOCH_50_SURGE_LOW, EPOCH_54_DEFENSE_RATING, EPOCH_55_FORTIFIED_AURA,
    EPOCH_56_GROUNDED_PROTECTION, EPOCH_58_PRECISION_DEBUFF, EPOCH_60_GROUNDED_STEALTH,
    EPOCH_61_PRECISION_MARKERS, EPOCH_65_MELEE_TRUTH, EPOCH_66_DISTANCE_TRUTH,
    EPOCH_72_PLAYTEST_RULES, EPOCH_73_V36, EPOCH_75_TABLE_FIXES, EPOCH_166_BRACE_STACKS,
    EPOCH_199_MARK_GRANTS,
};
use crate::combat::{
    armored_defense, BANNER_MORALE_BONUS, LONG_RANGE_IN, REGENERATION_TARGET, RESISTANCE_TARGET,
    RESISTANCE_TARGET_SPELL, SELF_REPAIR_TARGET, SHIELDED_DEFENSE_BONUS,
    SHROUD_CHARGE_PENALTY_IN, SHROUD_FLOOR_IN, SHROUD_RANGE_PENALTY_IN,
};
use crate::rules::{
    base_rule_name, has_special_rule, is_unlisted_striker_label, rule_name_matches, rule_rating, spawn_target_rule,
    unit_rating, Registries, Spell,
};
use crate::state::{Bands, Profile, Profiles, Weapon};

/// The Shielded-family DATA-alias stamp (wave 3, `acts::EPOCH_6_TABLE_RULES`):
/// the Shielded coverage read (`shielded_alias_of`, GF Daemons of War v3.6.1,
/// Shielded) takes the literal name first, then the family's own entries — each on
/// all models (most for `MOST_MODELS_DEFENCE` from `EPOCH_73_V36`), its +1 riding the SAME floored rung (`combat::shielded_defense`)
/// and the same "not from spells" clause the spell path's own ladder keeps.
/// `None` = the literal name or no member of the family; the literal keeps its
/// pre-port silent read.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub enum ShieldedAlias {
    #[default]
    None,
    PlusOneToDefense,
    SturdyBoost,
    /// Audit 2026-09-13 §2.4's skirmish half: the Guarded family's other two
    /// base names (gf "Safety Gear", aofs "Tenacious") and their Boosts ride
    /// the same machinery — the Boost replaces the base's over-9" condition.
    SafetyGearBoost,
    TenaciousBoost,
    /// The 3.6.1 names of the two skirmish Boosts (`acts::EPOCH_176_SPINOFF_ROWS`): "Enhanced Safety Gear" (gff)
    /// and "Enhanced Tenacious" (aofs), "they always get +1 to Defense rolls" like Enhanced Sturdy.
    EnhancedSafetyGear,
    EnhancedTenacious,
    /// The terrain-conditional kind: its `terrain_within_in` gates the +1 on
    /// the majority-in-cover answer (`in_cover`, GF Soul-Snatcher Cults v3.6.1, Grounded Defense), which is
    /// live state — the static stamp leaves `shielded` off and
    /// `sim::ctx_live` folds it beside the granted names.
    GroundedReinforcement,
    /// Sweep E row `Defense` (`acts::EPOCH_54_DEFENSE_RATING`) — the family's
    /// RATING kind: the gf-common entry `Defense | primitive Shielded,
    /// defense_bonus_from_rating` takes the bonus off the rule's own rating
    /// (main.gd:5577-5593's `maxi(rating, 0)`), so the printed Defense(X)
    /// folds +X at the same non-spell-only seam the +1 kinds ride. The number
    /// itself stamps beside the alias on `Ctx::shielded_rating`; this variant
    /// only answers WHICH kind, never the magnitude.
    DefenseRating,
}

impl ShieldedAlias {
    /// The rules-must-log name, verbatim the rule's own text.
    pub fn name(self) -> &'static str {
        match self {
            Self::None => "",
            Self::PlusOneToDefense => "+1 to Defense",
            Self::SturdyBoost => "Enhanced Sturdy",
            Self::SafetyGearBoost => "Safety Gear Boost",
            Self::TenaciousBoost => "Tenacious Boost",
            Self::EnhancedSafetyGear => "Enhanced Safety Gear",
            Self::EnhancedTenacious => "Enhanced Tenacious",
            Self::GroundedReinforcement => "Grounded Defense",
            Self::DefenseRating => "Defense",
        }
    }

    /// The Sturdy-kind Boosts — the alias whose +1 REPLACES the Guarded
    /// family's over-9" gate instead of stacking with it (audit §2.4). The
    /// dice folds suppress `guarded` while one of these supplied the shielded
    /// half; the terrain-conditional Grounded Reinforcement never suppresses.
    pub fn is_sturdy_kind(self) -> bool {
        matches!(self, Self::SturdyBoost | Self::SafetyGearBoost | Self::TenaciousBoost | Self::EnhancedSafetyGear | Self::EnhancedTenacious)
    }

    /// The Guarded-family rule a Sturdy-kind Boost replaces ("" for every other alias): what the table's replace line names.
    pub fn replaced_rule(self) -> &'static str {
        match self {
            Self::SturdyBoost => "Sturdy",
            Self::SafetyGearBoost | Self::EnhancedSafetyGear => "Safety Gear",
            Self::TenaciousBoost | Self::EnhancedTenacious => "Tenacious",
            _ => "",
        }
    }
}

/// One active shooting `Shot Modifier` rule stamped onto `Ctx` in profile order (`""` = empty).
/// `kind`: 0 = static (flat or over `over_in`), 1 = stationary (`Mobile Artillery`),
/// 2 = terrain (`Grounded Precision`), 3 = once-per-game feat (`Precision Feat`).
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct ShotModNote {
    pub name: &'static str,
    pub bonus: i64,
    pub over_in: f64,
    pub kind: u8,
}

/// `Ctx` unit context — `ctx_for`'s dictionary as a struct. `models`,
/// `in_cover` and `fatigued` are the DYNAMIC three that `sim::ctx_of`
/// and `sim::ctx_of_melee` write over the template per call.
/// One Stealth-family rule of a defender (Machine-Fog, Entrenched, Grounded Evasion ..): what it takes and when it holds.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct HitRule {
    pub name: &'static str,
    /// To-hit penalty for the enemy; 0 = an empty slot of `Ctx::hit_rules`.
    pub penalty: i64,
    /// Inches the shot must exceed (0.0 = any); a charge reads `CHARGE_LONG_RANGE_IN` instead. Below 0 = always, a strike-back too.
    pub over_in: f64,
    /// Holds against a charge too.
    pub charged: bool,
    /// Holds within 1 in of terrain, against every attack (Grounded Evasion); `near_ok` is the def build's verdict.
    pub near: bool,
    pub near_ok: bool,
    /// Holds while the unit has not activated and moved this round.
    pub unmoved: bool,
    /// Holds while the unit has not moved this round (Entrenched).
    pub still: bool,
}

#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct Ctx {
    /// `EPOCH_199_MARK_GRANTS`: `hit_rules` is stamped and every rule in it counts; the single `stealth_alias_*` /
    /// `stationary_alias_*` winner below stays empty.
    pub hit_rules_add: bool,
    pub hit_rules: [HitRule; 4],
    /// G4R3 F-HERO-RANGE (`EPOCH_73_V36`): a joined hero's own nearest gap to the volley target, set at the
    /// volley seam; the resolver's range test reads it in place of the volley distance. `None` = the volley's own.
    pub member_gap_in: Option<f64>,
    /// One-core P3 steps 24-25: this unit's seat (`State.player`), stamped at the volley seams for the lines it says.
    pub side: i64,
    /// One-core P4 step 4.0-9: the roster index `ctx_of` built this context for; `None` on a bare template. A supplied
    /// tray keeps it beside the roll it stamps, so `step_activation` names a roll's owner key without replaying.
    pub unit: Option<usize>,
    /// AIG-G2 R3 (`EPOCH_73_V36`): a Crossing Strike move-through volley; the resolver's printed-range gate is off.
    pub strafe_volley: bool,
    /// G4R4 C-GRANTED-RANGE (`EPOCH_73_V36`): the best reach a live spell grant adds to this member's ranged weapons,
    /// stamped at the volley seam (`UnitStatic::reach_grants`); 0 = none.
    pub granted_reach_in: f64,
    pub quality: i64,
    pub defense: i64,
    pub morale_bonus: i64,
    /// The Morale(X) primitive's own rating, STAMP-ONLY
    /// (`EPOCH_39_MORALE_RATING`): the split the rules-must-log line names
    /// (`sim::tray_morale`). Every math read rides `morale_bonus` — the ONE
    /// number the table writes (battle_sim.gd:1598) — this field never
    /// joins it.
    pub morale_rating: i64,
    /// MOR-09 Valiant: the Valiant-family share of `morale_bonus`, stamp-only;
    /// the band gate removes exactly this part (0 for a plain Banner unit).
    pub valiant_bonus: i64,
    /// Army books 3.6.1 (from `EPOCH_110_EDITION_361`): the unit carries an Enhanced form of the Valiant family (Enhanced
    /// Valiant / Hold the Line / Hive Bond: "always +1 ... instead of only while not moved"), so a move never takes the share out.
    pub valiant_always: bool,
    pub banner_and_hold: bool,
    /// `EPOCH_75_TABLE_FIXES`: the "Bravery Aura" share of `morale_bonus`, stamp-only; it has no
    /// shooting/melee qualifier, so a test any other rule forced keeps it (main.gd's cause branch).
    pub bravery_bonus: i64,
    pub tough: i64,
    /// `EPOCH_199_MARK_GRANTS`: living-model majority Tough; 0 falls back to `tough`.
    pub majority_tough: i64,
    pub models: i64,
    /// AoF: Regiments `PENDING_EPOCH_AOFR_IMPACT_ROWS`: the charger's living host models in its two striking rows,
    /// stamped by `sim::ctx_of` / `ctx_of_melee` from `regiment::striking_rows_count`. `None` = all living models.
    pub impact_models: Option<i64>,
    /// Rules 3.6 (SHO-09s): the target still has MORE THAN half its models left (a single-model
    /// unit: more than half its Tough). Stamped at the volley/melee seams from the morale lane's
    /// `below_half`; a ctx no seam stamped carries `false`, so every old answer stays put.
    pub above_half_strength: bool,
    /// Rules 3.6 (SHO-09s): the target is Shaken OR Fatigued — also while it is being shot at.
    /// Read only by the conditional-AP arm, never by the fatigue math.
    pub shaken_or_fatigued: bool,
    /// Rules 3.6 (SHO-09b): MOST of the target's models stand within 1" of terrain. Stamped at
    /// the volley/melee seams from the same majority sampler the Stealth alias gate uses; a ctx
    /// no seam stamped carries `false`, so every old answer stays put.
    pub near_terrain: bool,
    pub artillery: bool,
    /// The Artillery hit modifiers' own registry params (`shooter_hit_bonus`
    /// / `target_hit_penalty`, dead-parameter recount 2026-09-15): the
    /// shipped entry answers exactly the `ARTILLERY_SHOOTER_HIT_BONUS` /
    /// `ARTILLERY_TARGET_HIT_PENALTY` constants the folds hard-coded before
    /// this read. `None` = no entry (or below `EPOCH_7_TABLE_RULES`) — the
    /// folds keep the constants, the recorded values.
    pub artillery_shooter_hit_bonus: Option<i64>,
    pub artillery_target_hit_penalty: Option<i64>,
    /// Rules 3.6 (SHO-05): the shooter's +1 to hit needs a Hold and a target past this many inches
    /// (the entry's `shooter_over_in` / `shooter_requires_hold`, stamped from `EPOCH_73_V36`).
    /// 0 = every older epoch: the shared over-9" gate alone.
    pub artillery_shooter_over_in: f64,
    pub artillery_shooter_needs_hold: bool,
    /// Rules 3.6 (SHO-06): a shot at an Artillery unit takes `target_hit_penalty_v36` only past
    /// `target_over_in`, only while most models carry the rule and the unit has not moved this
    /// round. None/0.0/false below `EPOCH_73_V36`: the old over-9" -2 leg.
    pub artillery_target_hit_penalty_v36: Option<i64>,
    pub artillery_target_over_in: f64,
    pub artillery_target_most_models: bool,
    pub furious: bool,
    pub fearless: bool,
    /// `Fear(X)` — the melee WINNER comparison and nothing else
    /// (`AiCombatMath.fear_adjusted_wounds` :338, main.gd:8110-8112). It never
    /// changes a wound applied, only which side ends up testing morale, so
    /// both the D1 dice path (`tray_charge`) and the EV path
    /// (`expected_melee_morale`) ask who won and both need it.
    pub fear: i64,
    /// `main._solo_unpredictable_rule(striker, true)` :5414-5418 — the melee
    /// form of the Unpredictable die, EITHER variant: the melee-only
    /// "Unpredictable Fighter" on the bearer, or the generic army-book
    /// "Unpredictable" (exact rule AND registry-active). One die per melee
    /// phase, before any strike.
    pub unpredictable: bool,
    /// In joined units, only profiles carrying the rule receive the shared die's effect.
    pub fighter_scope: bool,
    /// `main._solo_unpredictable_rule(striker, false)` :5403-5412 — the
    /// SHOOTING leg of the same die: the generic army-book "Unpredictable"
    /// (exact rule AND registry-active) OR the shooting-only alias
    /// "Unpredictable Shooter" (same gates). The melee-only "Unpredictable
    /// Fighter" NEVER reaches this flag. One die per volley, before any
    /// weapon fires (main.gd:3096-3110).
    pub unpredictable_shooting: bool,
    /// Plan H (H-15a): the book rule the volley die belongs to ("Unpredictable", "Unpredictable Shooter"; "" without), for the step path's line
    /// `<rule>: <unit>'s volley rolls N -> AP(+1) | +1 to hit` (the table's `_solo_unpredictable_rule`). No die, no outcome moves.
    pub unpredictable_name: &'static str,
    /// Armor(X) sets Defense to X+ (GF Daemons of Change v3.6.1, Armor).
    /// If it improves the printed save, keep X for the step log
    /// `<unit> has Armor(X): counts as Defense X+`. Otherwise store 0.
    /// `defense` already includes the effect.
    /// H-17b records the rating only for `armor >= BEST_HIT_TARGET && armor < p.defense`, when `armored_defense` improves the printed value.
    pub armor_line: i64,
    /// The set Defense comes from an AoF: Regiments `Defense(X)` read as Armor (`armor_rule`), so the step log names the
    /// rule `Defense`; false for `Armor(X)` and for no armor.
    pub armor_by_defense: bool,
    /// The volley die's own registry params (`assets/solo/rules_mechanics_*
    /// .json`, both "Unpredictable" and "Unpredictable Shooter"): a face at
    /// or under `low_roll_max` is AP(+ap_bonus) on every profile of the
    /// volley, above it +hit_bonus to hit (GF Alien Hives v3.6.1, Unpredictable,
    /// GF Goblin Reclaimers v3.6.1, Unpredictable Shooter). Read off
    /// the carried rule's entry in `unpredictable_shooting_params`, defaults 1/1/3.
    pub unpredictable_ap_bonus: i64,
    pub unpredictable_hit_bonus: i64,
    pub unpredictable_low_roll_max: i64,
    /// `RulesRegistry.unit_rule_active(unit, "No Retreat")` main.gd:8360 — a
    /// failed morale test counts as PASSED instead, and is paid for in
    /// self-wounds that cannot be ignored.
    pub no_retreat: bool,
    /// `main._solo_unit_has_unwieldy` :16675 — "strikes last when charging":
    /// the CHARGER's strikes swap BEHIND the defender's strike-back
    /// (main.gd:8073-8078). Counter and Impact keep their slots.
    pub unwieldy: bool,
    /// AIG-G2 (`EPOCH_73_V36`): Unwieldy on SOME melee weapons only — normal order, the charge logs it.
    pub unwieldy_mixed: bool,
    /// `Impact(X)` / `Heavy Impact(X)` / `Ravage(X)` ratings — read only by the
    /// melee side (`impact_ev` / `ravage_ev`, ai_ev.gd:497-529).
    pub impact: i64,
    pub heavy_impact: i64,
    pub ravage: i64,
    pub stealth: bool,
    /// Rules 3.6 (D-MOST): `stealth` holds through the most-models read while
    /// not every model carries it — only the volley's log line reads it.
    pub stealth_most_models: bool,
    /// FAB-C15 — the literal Stealth name arrived as a one-time GRANT (the
    /// "Stealth Buff" Utility Buff), not from the profile's own rules. The
    /// volley's rules-must-log line names this leg separately.
    pub stealth_grant: bool,
    /// The DEFENDER's best Stealth-primitive DATA ALIAS (Changebound et al.)
    /// OTHER than the literal "Stealth" name, which `stealth` above (and the
    /// fixed `STEALTH_HIT_PENALTY`/`LONG_RANGE_IN` constants) already cover
    /// byte-identically — the registry's own "Stealth" entry is
    /// `{hit_penalty:1, over_in:9}`, exactly those constants.
    /// `unit.rs::stealth_alias_of`. 0 = no alias carried.
    pub stealth_alias_penalty: i64,
    /// The alias's own `over_in` gate (0.0 = unconditional for shooting, the
    /// same `gate <= 0.0` reading `combat::shooting_hit_modifier` uses).
    pub stealth_alias_over_in: f64,
    /// Rule name of the non-stationary Stealth alias (for the to-hit note); "" = none.
    pub stealth_alias_name: &'static str,
    /// Wave 4 (port-entrenched) — the alias walk's SPLIT, stationary half:
    /// the best `hit_penalty` among the defender's Stealth-primitive names
    /// with `requires_stationary: true` (main.gd:5699-5702); 0 = none.
    pub stationary_alias_penalty: i64,
    /// The stationary alias's own `over_in` gate (0.0 = unconditional).
    pub stationary_alias_over_in: f64,
    /// WHICH stationary name drove the pair (rules-must-log); Entrenched is
    /// the split's only member in any registry. "" = none.
    pub stationary_alias_name: &'static str,
    /// The best non-stationary Stealth alias's own `applies_charged` (Screened
    /// et al.'s charge leg switch — the army-book text: "shot or charged from
    /// over 9\" away"). Only the melee to-hit fold consults it, and only
    /// through `resolve_melee_leg`'s `screened_melee` gate
    /// (`EPOCH_22_SCREENED_MELEE`); the shooting leg never reads it.
    pub stealth_alias_applies_charged: bool,
    /// Army books 3.6.1 (`"unmoved": true` on the winning alias's `next` row, EPOCH_110_EDITION_361): the alias holds
    /// while the unit has not activated and moved this round, at any range (Screened, Changebound, Machine-Fog, Empyrean
    /// Spirit, Gloom-Mist). `ctx_live` folds it: unmoved opens the gap (`over_in` 0), moved drops the penalty.
    pub stealth_alias_unmoved: bool,
    /// D-STEALTH (15.09., `EPOCH_60_GROUNDED_STEALTH`) — the winning alias is
    /// the terrain-conditional kind (`terrain_within_in > 0`, Grounded
    /// Stealth): the def builds AND the per-model within-1" read on the
    /// target into the alias gate (`sim::stealth_alias_terrain_gate`),
    /// book wording instead of the table's cover-cell approximation.
    /// Default false, stamped in `ctx_for` behind the FROZEN gate — a record
    /// below 57 replays the old unconditional fold byte-exact.
    pub stealth_alias_near_terrain: bool,
    pub evasive: bool,
    /// Wave 4 (`rules-wave4-boostbases`) — "Machine-Fog Boost" is the reason
    /// `evasive` is on: the printed unconditional form of Machine-Fog's own
    /// -1 (the base entry's conditional alias leg stands down so the two
    /// never stack). The dice seams name the RULE in their rules-must-log
    /// lines off this marker; a plain "Evasive" carrier keeps it false and
    /// stays silent, the `indirect_alias` marker precedent. Stamped behind
    /// the FROZEN `EPOCH_6_TABLE_RULES` — pre-epoch corpora replay
    /// byte-exact.
    pub evasive_alias: bool,
    /// Wave 4 (`rules-wave4-boostbases2`) — WHICH Boost is the reason
    /// `evasive_alias` is on, so the dice seams name the RULE that fired
    /// ("Machine-Fog Boost" at epoch 6, "Empyrean Spirit Boost" at epoch 7);
    /// "" = no Boost. A `&'static str`, not a `String`: `Ctx` is `Copy` and
    /// every name here is a literal in `ctx_for`'s own arms.
    pub evasive_alias_name: &'static str,
    /// Evasive Boost that stands down its base rule in the table's to-hit note ("Enhanced Empyrean Spirit"); "" = plain "Evasive -1".
    pub evasive_stand_down_name: &'static str,
    /// `Melee Evasion` — the melee twin of Evasive (ai_ev.gd:150).
    pub melee_evasion: bool,
    /// `Dodge` (rules 3.6) — MOST models carry it. The melee -1 itself is a resolution-time read
    /// (`sim::strike_phase`: only while the unit is not Fatigued), so the stamp stays static.
    pub dodge: bool,
    pub fortified: bool,
    /// WAVE 3 — the Fortified family's DATA-ALIAS stamp (`fortified_alias_of`
    /// below, gated `EPOCH_6_TABLE_RULES`; the stamp IS the dice hook's gate).
    /// `fortified_boost_ap` — the carried Boost entry's reduction (`over_in`
    /// absent, the table's `gate_in <= 0.0` shape): EVERY save batch, every
    /// leg — the table passes `over9=false` to all of them (main.gd:3508,
    /// :6119). `fortified_alias_ap`/`fortified_alias_over_in` — the gated
    /// shape ("Guardian"/"Primeborn"/"Warden"/"Ossified"). 0 = not carried.
    pub fortified_boost_ap: i64,
    pub fortified_alias_ap: i64,
    pub fortified_alias_over_in: f64,
    /// The names of the Boost / gated alias that stamped the two reads above, for the table's `<rule>: <U> takes the hits at AP(a) instead of
    /// AP(b)` line ("" = none).
    pub fortified_boost_name: &'static str,
    pub fortified_alias_name: &'static str,
    /// The volley's over-9" GATE (main.gd:3090/6415): only
    /// `resolve_volley_with_tray` sets it, on its local Ctx copy; every other
    /// save path leaves it false.
    pub fortified_alias_over9: bool,
    /// Coverage ledger (21.11.): the caller already said the over-9" Defense line (`dice::say_guarded`) where the table says it, ahead of the
    /// volley's announce, so the volley fold must not say it again. Runtime only: false on every `ctx_of`, set on the volley's own Ctx copy.
    pub guarded_said: bool,
    pub guarded: bool,
    /// SHO-17 (`EPOCH_73_V36`) — WHICH Guarded-family name drove `guarded` (rules-must-log),
    /// "" below the gate and when none. Stamped in `ctx_for` from the same family walk.
    pub guarded_name: &'static str,
    /// SHO-17 (`EPOCH_73_V36`) — the charge-leg gate of the Guarded family. 6.0 at the epoch,
    /// 0.0 below it (the old over-9" read stays byte-identical). The dice read it, the sim
    /// seams (`ctx_live` / `ctx_of_melee`) stamp it on the melee defender's context.
    pub guarded_charge_over_in: f64,
    pub ranged_shrouding: bool,
    /// Army books 3.6.1 (`shroud_unmoved`): the shrouding holds only while the unit has not activated and moved this round;
    /// `ctx_live` drops `ranged_shrouding` for a moved unit.
    pub ranged_shroud_unmoved: bool,
    /// The clamp pair the three ranged reads share (dice.rs's volley,
    /// combat.rs's shoot_ev, sim.rs's sight_reach_in): the carried entry's
    /// own `range_penalty_in`/`floor_in` — the literal "Ranged Shrouding"
    /// resolves to exactly the `SHROUD_RANGE_PENALTY_IN`/`SHROUD_FLOOR_IN`
    /// constants its entry prints. Read only while `ranged_shrouding`;
    /// `ctx_for` always sets them beside the flag.
    pub ranged_shroud_penalty_in: f64,
    pub ranged_shroud_floor_in: f64,
    /// The rule that supplies the clamp ("Wild Veil", "Ranged Shrouding"), for the table's per-volley line; "" without the rule.
    pub ranged_shroud_name: &'static str,
    pub shielded: bool,
    /// The literal Shielded is carried by most, not all, models: the table's line adds " (most of its models carry it)".
    pub shielded_note: bool,
    /// The same note for the Fortified line, per source: [the literal Fortified, the Boost, the gated alias].
    pub fortified_notes: [bool; 3],
    /// Wave 3 — the Shielded-family DATA-alias fold (`acts::EPOCH_6_TABLE_
    /// RULES`): WHICH member of the family is driving the working `shielded`
    /// +1, `None` for the literal "Shielded" (its pre-port silent read) or no
    /// member. The three names are the wave's assignment; the fold itself is
    /// `ctx_for` (static carriers) plus `sim::ctx_live` (granted names and
    /// the terrain clause on the live in_cover answer).
    pub shielded_alias: ShieldedAlias,
    pub grounded_defense: bool,
    /// Sweep E row `Defense` (`acts::EPOCH_54_DEFENSE_RATING`) — the rating
    /// kind's own number, STAMP-ONLY like `morale_rating`: the +1 kinds and
    /// the literal keep 0 and the fold reads `Ctx::shielded_bonus`'s
    /// `SHIELDED_DEFENSE_BONUS`. The table's `maxi(rating, 0)`
    /// (main.gd:5592) rides here; the walk only stamps it for a
    /// `DefenseRating` carrier whose rating parsed > 0.
    pub shielded_rating: i64,
    /// Audit 2026-09-13 §2.4 — the Sturdy-kind Boost REPLACES the Guarded
    /// family's over-9" gate. The answer is stamped HERE (true only when a
    /// Sturdy-kind alias supplied the shielded half AND the record is at
    /// `EPOCH_13_WHO_WINS`), not inferred from `shielded_alias` at resolve
    /// time — an epoch-12 corpus carries `shielded_alias: SturdyBoost` too,
    /// and its dice must keep the old stacked reading byte-exact.
    pub sturdy_boost_gates_guarded: bool,
    pub in_cover: bool,
    /// `State::near_terrain` of the unit, `None` where it is not measured. Read through `Ctx::beside_terrain`.
    pub near_measured: Option<bool>,
    /// The unit's models moved or fell after that measurement (`state::Near`).
    #[cfg(any(test, debug_assertions))]
    pub near_stale: bool,
    /// (`EPOCH_95_PARITY_BATCH`): the unit is mostly behind a sight blocker from this volley's shooters
    /// (`sight::screen_of`), stamped by the played volley from 95 only. Cover against shooting, NOT "standing in terrain":
    /// the Grounded family and the Shielded terrain alias keep reading `in_cover`.
    pub screened: bool,
    /// Legacy third context argument, omitted in the original simulation
    /// — always 0 there, modelled for `impact_ev`. `ctx_for` sets 0 from `EPOCH_73_V36`.
    pub counter_models: i64,
    /// Dead-parameter recount 2026-09-15 (family 1) — the Counter entry's
    /// `impact_reduction_per_model` (registry default 1, stamped behind the
    /// FROZEN `EPOCH_13_WHO_WINS` with `counter_models`).
    pub counter_impact_per_model: Option<i64>,
    /// `EPOCH_199_MARK_GRANTS`: the living models that have Impact / Heavy Impact from their items, where only items give it:
    /// X dice roll per such model. None = the unit's own rule, every living model rolls.
    pub impact_bearers: Option<i64>,
    pub heavy_impact_bearers: Option<i64>,
    /// Rules 3.6 (`EPOCH_73_V36`) — a living member whose weapon carries
    /// Brace(X) blunts a charge by X dice ONCE per unit. 1 = carrier flag,
    /// 0 below 73 or without a carrier; never a model count.
    pub brace_models: i64,
    /// The Brace carrier's own X, read off the weapon's rating (default 1).
    pub brace_impact_per_model: Option<i64>,
    /// Rules 3.6 (`EPOCH_73_V36`) — `Parry(X)`: the dice each LIVING carrier
    /// model adds to a hits event (0 = no Parry). `sim::impact_phase` sums it
    /// over the host and its joined heroes and caps the total at the hits
    /// taken before rolling them.
    pub parry_dice: i64,
    /// Rules 3.6 (`EPOCH_73_V36`) — the SAME host-plus-joined-heroes sum the
    /// Impact event reads (`sim::parry_dice_total`), stamped on the melee
    /// defender's context by `sim::strike_phase` so the strike Parry counts
    /// the joined heroes too. `None` = not stamped (the hand-built dice
    /// fixtures), which keeps the old `parry_dice * models` read.
    pub parry_dice_total: Option<i64>,
    /// `EPOCH_75_TABLE_FIXES` (`parry_weapons_of`, AoF Core Rules v3.6.1, p. 2, Parry) — the dice the unit's Parry WEAPONS bring at full
    /// strength, X per model that carries each (`UnitStatic::parry_weapons`). `combat::parry_cancels` caps the
    /// estimate's `parry_dice * models` with it. 0 below 75 and for the unit-rule form (every model has Parry).
    pub parry_carrier_dice: i64,
    /// AoF: Regiments Advanced Rules v3.6.1 p. 16, Parry: only hits of an enemy charging this unit in its front are parried
    /// (`front_only` of the rule's row, there from `PENDING_EPOCH_AOFR_PARRY_FRONT`). Stamped on every unit: a joined Hero may bear the rule.
    pub parry_front_only: bool,
    /// Rules 3.6 (`EPOCH_73_V36`) — the models a Blast(X) multiplies onto: the host's living models PLUS
    /// its living joined heroes (the table's `_solo_combined_alive`), stamped by `sim::stamp_blast_models`
    /// on the shot's defender context. `models` stays the host's own count for every other reader.
    /// `None` = not stamped (below 73, hand-built dice fixtures): Blast reads `models` as before.
    pub blast_models: Option<i64>,
    pub regeneration: bool,
    pub regen_target: i64,
    /// Block B10 — the SPELL-wound twin (`regen_targets`, the legacy
    /// `from_spell` key, GF Alien Hives v3.6.1, Spell Resistance): a whole-unit Resistance carrier folds
    /// the registry's `ignore_target_spell` (2+) into the MIN; every other
    /// unit repeats `regen_target`, so spell.rs's leg is byte-identical for
    /// non-carriers.
    pub regen_target_spell: i64,
    /// EPOCH 56 GROUNDED PROTECTION — the Regeneration family's
    /// terrain-conditional kind (`terrain_within_in > 0`, e.g. Grounded
    /// Protection, aof volcanic_dwarves): the target the alias fold HELD
    /// ASIDE instead of folding flat. 0 = none. Resolved per save moment in
    /// `sim::ctx_live` on the snapshot's own `in_cover` — the Shielded
    /// family's terrain-pending resolution (the `c.in_cover` read, sim.rs's
    /// wave-3 block). Below 52 the value folds flat (recorded behaviour) and
    /// stays 0 here.
    pub regen_pending: i64,
    /// The pending kind's SPELL-wound twin (the entry's `ignore_target_spell`,
    /// defaulting to its `ignore_target` like every alias fold).
    pub regen_pending_spell: i64,
    /// The held-aside entries as `regen_targets` words them: `[within N" of terrain, in the open]` verdict lines, the terrain rule's name, the once-per-game feat's name.
    pub regen_pending_notes: [&'static str; 4],
    /// The verdict this save moment says before its ignore roll (`sim::ctx_live`): the held-aside rule when it binds the roll or refuses it.
    pub regen_note: &'static str,
    /// `EPOCH_75_TABLE_FIXES` (#2613) — a once-per-game Regeneration entry (`uses_per_game > 0`, Protection Feat)
    /// held ASIDE: `sim::ctx_live` folds it only while the bearer's `feats_used` latch is open. 0 = none.
    pub regen_feat: i64,
    /// Supplied choice index for this defense only, never persisted.
    pub protection_choice: Option<usize>,
    /// 29a: the once-per-game ignore rule whose latch is already closed (`sim::ctx_live`): the save says "already used it this game"
    /// where it would have rolled ("" = none, or still open).
    pub regen_feat_spent: &'static str,
    /// MOR-17a (rules 3.6, `EPOCH_73_V36`) — Warding / Knightborn / Angelic
    /// Blessing ignore a non-spell wound on a 6+ ONLY when the unit was shot
    /// from over this many inches. 0.0 = ungated (the old entry, every unit
    /// without one of the three names, and every record below 73).
    pub regen_gate_over_in: f64,
    /// The same pair's CHARGE gate: no 6+ ignore unless the unit was charged
    /// from over this many inches (a strike-back rides 0.0, which never
    /// clears it — it did the charging). 0.0 = ungated.
    pub regen_gate_charge_in: f64,
    /// Army books 3.6.1 (`"unmoved": true` on the Warding / Knightborn / Angelic Blessing `next` row): the 6+ leg holds while the
    /// unit has not activated and moved this round, on any non-spell wound - the distance gates above no longer decide.
    pub regen_gate_unmoved: bool,
    /// `EPOCH_82_IGNORE_BY_NAME` (`ignore_group_key`): the folded ignore roll includes a rule of the group named
    /// Regeneration (the rule itself, Medical Training, a Regeneration Buff / Aura form). A bypass skips only THAT group's roll,
    /// so a unit whose ignore rules are all other names (Self-Repair, Resistance, Plaguebound, ...) still rolls bypassed wounds.
    pub regen_named: bool,
    /// `EPOCH_84_IGNORE_GROUPS` — the wound-ignore rules told apart by NAME, as `lay_out_groups` groups them: slot 0 is
    /// the group named Regeneration (0 = none), slots 1..3 the other names in the table's roll order (most generous target first, then
    /// name; any further name folds into the last slot). Only the flat static rules are here: `Ctx::groups_valid` says when the live
    /// legs (grants, terrain, once-per-game, distance gates) left them alone. All 0 below epoch 84.
    pub regen_groups: [i64; 4],
    /// The rule that supplies each group above, as the table's roll line spells it ("regeneration", "self-repair", "resistance" in lower
    /// case, any other group by its rule's own name: "Plaguebound", ...); "" where the slot is empty. The winning name of a group is the one of its lowest target, the first one on a tie.
    pub regen_names: [&'static str; 4],
    /// `EPOCH_84_IGNORE_GROUPS` + MOR-17a: slot i of `regen_groups` is a distance-GATED group (Warding, Knightborn, Angelic Blessing). Set only when the gate
    /// is stamped beside at least one other group: the gate then shuts that group's own roll and leaves the others rolling (see
    /// `Ctx::gate_shut`: a refused rule is simply not in the group list). All false = the gated rule alone (or none): the old reading, where
    /// a shut gate zeroes the one folded target.
    pub regen_gated: [bool; 4],
    /// Set on the local copy `gate_shut` returns, never on a stamp: this resolution came from within the gate, so the line says the refusal.
    pub regen_gate_shut: bool,
    /// The best ignore rule (the lowest target, the first on a tie) is carried by most, not all, models (a joined hero without it): the table says
    /// so before the roll ("<U> — Regeneration: most models carry it, so a joined hero without it does not switch it off"). "" = not the case.
    pub regen_most_name: &'static str,
    /// Lines only: Enhanced Knightborn beside a plain gated name it pins open. (shot gate, charge gate, the gated name that names the
    /// group, the form named from within the gate, where the table refuses the plain name). Same target, same dice; ("", "") = none.
    pub regen_open_name: OpenName,
    /// The DYNAMIC melee flag `sim::ctx_of_melee` writes over the
    /// template (GF Core Rules v3.6.1, p. 1, Fatigue): a fatigued striker hits only on 6s.
    pub fatigued: bool,
    /// Block B13 — `Retaliate(X)`'s hits one carrier throws back FOR EACH wound
    /// it takes in melee (`retaliate_hits_per_wound`, GF Alien Hives v3.6.1, Retaliate):
    /// the rule's own rating ("Retaliate(3)" -> 3, a bare "Retaliate" -> the
    /// wave-7 fallback 1), overridden by the registry's `hits_per_wound` param
    /// ONLY when it is numeric — the shipped registry carries the string "X",
    /// which reads as "the rating" and keeps the rating answer. 0 = the rule is
    /// not on this unit under the registry gate (`unit_rule_active`), so a
    /// carrier whose system map fields no Retaliate primitive stays silent
    /// exactly like the `sim::strike_phase_closest` gate.
    /// Read only by the tray path (`sim::strike_phase`); the EV imagination
    /// never asks who lashes back.
    pub retaliate_hits_per_wound: i64,
    /// Block C4 — `Deathstrike` / `Self-Destruct`'s death-half
    /// (GF Goblin Reclaimers v3.6.1, Deathstrike, and GF Alien Hives v3.6.1, Self-Destruct, called right
    /// after the Retaliate block): the hits the STRIKER takes for each of this
    /// unit's models KILLED by the phase's strikes. Stamped in `ctx_for` as the
    /// SUM of both literals, each registry-gated (`unit_rule_active`) at its
    /// own `maxi(rating, 1)` off the rule's own rating — a unit carrying both
    /// pays both, like the table's two primitive loops per chain member
    /// (`sim::strike_phase_closest` counts the defender's losses). 0 = the unit carries neither. The attached-hero
    /// facet of the table's chain loop is not ported: this twin's
    /// `land_wounds` never kills a hero's models in the defender's strike
    /// phase. Read only by `sim::strike_phase`, which takes NO tally credit
    /// from it (the death-half never touches `_solo_retaliate_credit`).
    pub death_hits_per_kill: i64,
    /// Block C4 — the SURVIVAL half of `Self-Destruct` (`sim::self_destruct_post_melee`
    /// called for BOTH combatants by `sim::tray_charge_closest`,
    /// after both sides have finished attacking and BEFORE the melee
    /// result / morale test): the rule's own `maxi(rating, 1)` — the hits the ENEMY
    /// takes per surviving model once the melee ends, the carrier itself removed
    /// first ("it is immediately killed", the table's 9999-wound application,
    /// no saves). Registry-gated (`unit_rule_active`), 0 when the unit carries no
    /// Self-Destruct. Deathstrike has NO survival half — the table's loop names
    /// only "Self-Destruct" — so unlike `death_hits_per_kill` this
    /// is a single-literal read, not a sum. The attached-hero facet of the table's
    /// chain loop is not ported, the same host-level fidelity the death half's
    /// stamp carries. Read only by `sim::tray_charge`'s epilogue, gated by the
    /// frozen `EPOCH_41_SELF_DESTRUCT_SURVIVORS`.
    pub self_destruct_rating: i64,
    /// Block C5 — `Instinctive`'s carried +1 (GF Goblin Reclaimers v3.6.1,
    /// Instinctive): `param_i("hit_bonus", 1)` off the unit's
    /// registry-gated "Instinctive" entry, 0 when it carries none. NOT folded
    /// here — the bonus is positional, so only `sim::strike_phase` and the
    /// volley builder add it into the member's `hit_mod`, and only when
    /// `sim::instinctive_applies` says the attacked unit IS the closest enemy.
    pub instinctive_hit_bonus: i64,
    /// Army books 3.6.1 (EPOCH_110_EDITION_361): the attacked unit IS the closest enemy (`sim::instinctive_applies`, the
    /// one closest-target reading), stamped at the volley and strike seams; read by the `closest` Surge aliases.
    pub target_closest: bool,
    /// The resolved charge has a pre-move measurement for this member (GF and AoF 3.6.1).
    pub measured_charge: bool,
    /// Set only by `sim::resolve_with`'s real expected resolution (behind the tray's `cond_ap_dice` gate): lets
    /// `combat::profile_ev` apply charge-gated conditional AP. AI estimate contexts keep it false.
    pub resolution_cond_ap: bool,
    /// Rule name of the Instinctive entry ("" = none) and the live bonus applied at the volley seam (0 = not closest target).
    pub instinctive_name: &'static str,
    pub instinctive_applied: i64,
    /// Per-volley spent Precision Spotter / Tag hit bonuses for the to-hit note (0 = none).
    pub spot_hit_note: i64,
    pub tag_hit_note: i64,
    // --- NML block B2b, the live-buff fold (`sim::ctx_live`). ZERO on every
    // `ctx_of`, which is what keeps the EV imagination buff-blind exactly like
    // the `ctx_for` template (the estimate gets no live `spell_hit_mod`
    // key in `AiEv.profile_ev`). Only the TRAY path folds them in. ---
    /// `sim::ctx_live` sums `AttackerOwn` for the BEARER's own net, scoped by `melee`.
    pub hit_mod: i64,
    /// `sim::ctx_live` sums `VsTarget` for the target and `melee` — the net every unit
    /// attacking THIS one gets (`beneficiary: "attackers"`).
    pub vs_hit_mod: i64,
    /// The penalties alone inside `hit_mod` and `vs_hit_mod` (0 or less), for Unstoppable (`dice::friendly_hit_plus`).
    pub hit_minus: i64,
    pub vs_hit_minus: i64,
    /// Shooting log labels for the two live hit sums, including the target's Vengeance tokens.
    pub hit_note: &'static str,
    pub vs_hit_note: &'static str,
    /// SEAM 4 step 2 (epoch 7) — the ledger's attacker-side AP net: what THIS
    /// unit's own attacks lose or gain, `ap + ap_mod` at the three pierce
    /// sites (dice.rs shooting / melee / the charging melee leg), floored by
    /// the same `max(0)` every AP sum already rides. Piercing Debuff ("loses
    /// AP(+1) when attacking") lands here as -1. ZERO on every `ctx_of`.
    pub ap_mod: i64,
    /// The penalties alone inside `ap_mod` (0 or less), for Unstoppable (`dice::live_ap_mod`).
    pub ap_minus: i64,
    /// SEAM 4 step 2 (epoch 7) — the ledger's DEFENDER-side rung delta: the
    /// net of the record knobs `def_mod` (Defense Buff) and `defense_mod`
    /// (Defense Debuff), both of whose texts say "+/-X to defense rolls" — a
    /// ROLL bonus, so the rung folds `defense + defense_mod` with the stamp
    /// carrying the NEGATED roll sum (the covered/Shielded shape: cover's
    /// own "+1 to Defense rolls" is `defense - 1`). Floored at
    /// `BEST_HIT_TARGET`, the clamp the Shielded fold uses. ZERO on every
    /// `ctx_of`.
    pub defense_mod: i64,
    /// A live `grants_rule: "Unstoppable"` on this unit's joined chain — the
    /// dynamic half of the Regeneration bypass (`mods::granted`, exact rule name,
    /// GF/AoF Core Rules v3.6.1 p.2, Unstoppable). It reaches the Regeneration bypass and — from
    /// `EPOCH_34_UNSTOPPABLE_MARK`, via `unstoppable_mark` below — the
    /// to-hit clamps, because the table's dice path bridges
    /// `profile["unstoppable"]` from the TARGET's attackers-side records too
    /// (`_solo_bridge_granted_flags`, NML-987), so the two layers must agree.
    pub unstoppable_grant: bool,
    /// EPOCH 34 UNSTOPPABLE MARK — the mark's CLAMP half: the SAME live
    /// `"Unstoppable"` grant `unstoppable_grant` carries, stamped ONLY from
    /// `EPOCH_34_UNSTOPPABLE_MARK` (`sim::ctx_live`) so every pre-34 corpus
    /// replays the recorded clamp-blind rolls. Read by the two to-hit clamps
    /// exactly where the weapon's own `p.unstoppable` is (dice.rs's volley
    /// fold and `melee_hit_target`), by the two Regeneration log lines, and
    /// by nothing else. False on every `ctx_of` and on every hand-built test
    /// context.
    pub unstoppable_mark: bool,
    /// EPOCH 37 UNSTOPPABLE AURA — the SHOOTING-SCOPED part of the live
    /// "Unstoppable" grant (the "Unstoppable when Shooting" aura's records
    /// carry `scope: "shooting"`): stamped ONLY from
    /// `EPOCH_37_UNSTOPPABLE_AURA` (`sim::ctx_live`, via
    /// `mods::granted_shooting_scoped`) so every pre-37 corpus replays its
    /// rolls. Arms the SHOOTING to-hit clamp exactly where the weapon's own
    /// `p.unstoppable` and #951's `unstoppable_mark` are, names the SHOOTING
    /// Regeneration log line, and is read by NOTHING on the melee side — the
    /// melee clamp and the melee Regeneration read stay out of a
    /// shooting-scoped grant. False on every `ctx_of` and on every hand-built
    /// test context.
    pub unstoppable_aura: bool,
    /// EPOCH 37 UNSTOPPABLE AURA — the MELEE Regeneration read's answer:
    /// below 37 the scope-blind `unstoppable_grant` union (the recorded leak
    /// replays byte-exact), from 37 only a grant whose record is NOT
    /// shooting-scoped (`""` / `"melee"` — `mods::granted_in_scope(..,
    /// false)`), so the shooting-scoped aura stops cutting through melee
    /// Regeneration. Read by the melee fold's `ignores_regen` and by nothing
    /// else. False on every `ctx_of`.
    pub unstoppable_regen_melee: bool,
    /// A live `grants_rule: "Rending"` on this unit's joined chain — the
    /// rending leg of `_solo_bridge_granted_flags` (main.gd:16576-16589),
    /// which folds granted rending into the striker's roll flags. Read by the
    /// TRAY's on-6 AP and Regeneration-bypass tests (dice.rs) and by nothing
    /// else — the EV imagination never calls `ctx_live`.
    pub rending_grant: bool,
    /// A live `grants_rule: "Thrust"` — the same bridge's thrust leg, read by
    /// the tray's charging to-hit and AP bonuses (dice.rs) only.
    pub thrust_grant: bool,
    /// A live `grants_rule: "Relentless"` — the relentless leg of the same
    /// bridge (AiSpell.BRIDGE_FLAGS ai_spell.gd:415), folded into the
    /// striker's roll flags where the WEAPON's own `p.relentless` is read
    /// (dice.rs, over-9" volleys). Zero on every `ctx_of`.
    pub relentless_grant: bool,
    /// The record that handed the target's attackers Relentless (a Mark), for the table's "— from <source> on <target>" tail; "" when none.
    pub relentless_from: &'static str,
    /// A live `grants_rule: "Shred"` — the same bridge's shred leg, folded
    /// into the save batch the way the weapon's own `p.shred` is (dice.rs).
    /// Zero on every `ctx_of`.
    pub shred_grant: bool,
    /// G4R4 C-GRANTED-BANE (`EPOCH_73_V36`): a live `grants_rule: "Bane when Shooting"` — every ranged weapon of the
    /// member is a Bane weapon for the volley (dice.rs). Zero on every `ctx_of`.
    pub bane_grant: bool,
    /// `EPOCH_96_PARITY_BATCH`: a live Bane Mark on the TARGET's chain (`mods::marked_vs`) — this attack's weapons get Bane, once.
    pub bane_mark_grant: bool,
    /// `EPOCH_199_MARK_GRANTS`: a spell's Bane lying on the TARGET's chain - this attack's weapons get Bane, once.
    pub bane_spell_grant: bool,
    /// `EPOCH_196_V361_BUFF_GRANTS`: a live "Bane in Melee" grant (Bane in Melee Buff) - this melee attack's weapons
    /// get Bane (dice.rs). Zero on every `ctx_of`.
    pub bane_melee_grant: bool,
    // --- Wave 2 "Utility Buff" family (gated `acts::rule_on(.., EPOCH_5_TABLE_RULES)`). ---
    /// A live `grants_rule: "Slayer"` — AP(+2) vs Tough 3+, charge or over 9".
    pub slayer_grant: bool,
    /// A live `grants_rule: "Primal Boost"` — the Surge primitive's low form.
    pub surge_grant: bool,
    /// A live `grants_rule: "Versatile Attack"` — the shoot-arm flag fold.
    pub versatile_grant: bool,
    /// EPOCH_38_WATCHBORN_LATCH — the activation's LATCHED Versatile pick,
    /// stamped by `sim::versatile_latch` at the FIRST eligible attack of the
    /// activation and read by both dice folds (the volley pick's melee twin)
    /// and the EV planner (`combat::profile_ev`). ZERO/false on every
    /// `ctx_of` — only a 36+ sim stamp sets it, so every earlier epoch's
    /// replay is byte-identical.
    pub versatile_pick_hit: i64,
    pub versatile_pick_ap: i64,
    pub versatile_latched: bool,
    /// EPOCH_94_PARITY_BATCH — the activation has no pick yet and the sim leaves it to the dice: the first eligible shot
    /// picks on the number it rolls at and reports it (`ShootResult::versatile_picks`). The key is the member in old games and
    /// the activating unit for a shared pick. Only the volley sets it.
    pub versatile_defer: Option<usize>,
    /// SHO-19 / SHO-19b — the Versatile pick ignores the 9"/6" distance gate at
    /// `EPOCH_73_V36` (Versatile Expert, Enhanced Watchborn).
    pub versatile_no_gate: bool,
    /// `EPOCH_199_MARK_GRANTS`: an Enhanced "it always gets either AP(+1) or +1 to hit" form, so the pick also holds
    /// on a strike-back (`strike_back_pick::pick`). Versatile Expert picks "when this unit is activated": not this.
    pub versatile_always: bool,
    /// Army books 3.6.1 (`"closest": true` on a carried Versatile Attack row's `next`: Versatile Warrior, Watchborn, Vinci
    /// Tech): the pick pays only against the closest enemy (`target_closest`) instead of over 9"/6" (`versatile_gate_open`).
    pub versatile_closest: bool,
    /// A live `grants_rule: "AP(+1) when shooting"` (Piercing Shooting Mark).
    pub pierce_shooting_grant: bool,
    /// The marked-target spell behind `pierce_shooting_grant` (Coordinated Aggression), named by the AP line; "" for the
    /// Piercing Shooting Mark (`EPOCH_170_MARKED_TARGET_SPELLS`).
    pub pierce_shooting_from: &'static str,
    /// Ancestral Guidance's mark on the target: this volley's weapons shoot as Indirect weapons
    /// (`EPOCH_170_MARKED_TARGET_SPELLS`); "" when no such mark waits on the target.
    pub indirect_weapons_from: &'static str,
    /// A live `grants_rule: "AP(+1) in melee"` (Piercing Fighting Mark).
    pub pierce_melee_grant: bool,
    /// The marked-target spell behind `pierce_melee_grant` (Berserker Frenzy, `EPOCH_182_GFF_MELEE_MARK`), named by the
    /// melee's AP line; "" for the Piercing Fighting Mark.
    pub pierce_melee_from: &'static str,
    /// A live `grants_rule: "Piercing Assault"` — AP(+1) while charging.
    pub pierce_assault_grant: bool,
    /// Rule name behind `pierce_assault_grant` (`EPOCH_199_MARK_GRANTS`, tray only).
    pub pierce_assault_from: &'static str,
    // --- EPOCH 44 SURGE MARK (sweep C row `Surge Mark`). ---
    /// A live `grants_rule: "Surge"` from the Surge Mark itself (`tray_vs_marks`
    /// places it at the attack seam, the exchange spends it): the two Surge
    /// folds add one hit per unmodified 6 against the marked target ONLY.
    /// Zero on every `ctx_of`; only `sim::ctx_live` folds the ledger's
    /// once-record, and only from the FROZEN `EPOCH_44_SURGE_MARK` (below 44
    /// the entry replays the recorded permanent self-Surge instead).
    pub surge_mark_grant: bool,
    // --- Wave 3 "Utility Buff" marks (epoch-gated `acts::rule_on(.., 6)`). ---
    /// A live attackers-side `grants_rule: "Indirect"` on this unit (Indirect
    /// Mark) — whoever SHOOTS at it may waive the sight test. Zero on every
    /// `ctx_of`; only `sim::ctx_live` folds the ledger's once-record.
    pub indirect_mark: bool,
    /// An Indirect granted to THIS unit's own store (`mods::granted_own_indirect`, from `EPOCH_94_PARITY_BATCH`): its shots after a move
    /// are Indirect ones, so the to-hit note names the waived moved penalty. Zero on every `ctx_of`; only `sim::ctx_live` folds it.
    pub indirect_own: bool,
    /// A live attackers-side `grants_rule: "+6\" shooting range"` (Increased
    /// Shooting Range Mark) — the shooter's volley reach gains this many
    /// inches. `0.0` on every `ctx_of`.
    pub range_mark_in: f64,
    /// `EPOCH_199_MARK_GRANTS`: the inches a spell on this unit hands whoever shoots it, beside the mark's; each names itself.
    pub range_spell_in: f64,
    // --- Block B7, the Growth-Marker family. ZERO on every `ctx_of` (baked
    // into `ctx_for` below), like `hit_mod` — only `sim::ctx_live` reads the
    // live marker count and folds it in, so the EV imagination stays
    // growth-blind in `sim::ctx_of` (neither the estimate nor the snapshot
    // context folds in growth). Set for every
    // `ctx_live` call regardless of attacker/defender role — only the
    // ATTACKER side is ever read downstream, the same shape as
    // `unstoppable_grant`. ---
    /// `_solo_growth_attack_bonus(member).get("ap")` main.gd:17069/:4287 — the
    /// bearer's own marker-driven AP delta, added to `ShootProfile.ap` on both
    /// the shooting and the melee tray (Piercing Growth/Frenzy).
    pub growth_ap_mod: i64,
    /// The same bonus's `"hit"` half, stamped in `sim::ctx_live` — folded into
    /// the SHOOTING to-hit target only (the historical melee branch returned
    /// before this bonus, and `dice::melee_hit_target` still omits it).
    pub growth_hit_mod: i64,
    /// rules-wave3-growthmark (epoch 6) — the DEFENDER-side sister facets.
    /// ZERO on every `ctx_of` like the attacker half above; only `sim::ctx_live`
    /// folds them, and only behind `rule_on(rules_epoch, EPOCH_6_TABLE_RULES)`,
    /// so a rules_epoch 5 record replays byte-exact. Read by the tray's
    /// `save_batch` when THIS ctx is the DEFENDER.
    /// Defensive Frenzy/Growth: +X to every Defense roll the bearer makes
    /// (`defense_per_marker`/`defense_per_two` summed per `sim::growth_defense_of`).
    pub growth_def_mod: i64,
    /// Fortified Growth: the AP delta every unit attacking the bearer rides
    /// with (negative — the `enemy_ap_per_two` ladder), floored at the hard 0
    /// in `dice::save_batch`.
    pub growth_fortify_ap: i64,
    /// Door lines (growth lines train): the rule names the table prints for the three facets above, stamped by `sim::ctx_live` beside
    /// them ("" = no such facet). Piercing Growth / Frenzy join their names with ", " like the table's `ap_names`; Fortified Growth is the
    /// first `enemy_ap_per_two` rule. Interned (`Ctx` is `Copy`).
    pub growth_ap_name: &'static str,
    /// The same for the to-hit facet: Precision Growth / Frenzy.
    pub growth_hit_name: &'static str,
    /// `EPOCH_186_TRAY_AP_ONCE`: the own-weapon AP spell whose once-record this attack reads (`dice::say_spell_ap`), "" = none.
    pub spell_ap_name: &'static str,
    /// Non-spell live `Role::Ap` record name (e.g. `Piercing Debuff`), stamped from 199 when a tray writes.
    pub ap_mod_name: &'static str,
    /// Signed AP delta of `ap_mod_name`, stamped beside it from 199 when a tray writes.
    pub ap_mod_val: i64,
    pub growth_fortify_name: &'static str,
    /// Door lines: the growth ladder's Defense parts as the table's Pierce line lists them (`<rule> +<bonus>`, joined with ", ";
    /// `dice::say_pierce`), stamped by `sim::ctx_live` beside `growth_def_mod` ("" = none). Interned.
    pub growth_def_parts: &'static str,
    /// For the save log, `sim::ctx_live` interns one `<name>\t<signed X>` line per
    /// nonzero contribution to `defense_mod`, or an empty string if none apply.
    /// The sign describes the roll bonus, e.g. +1 for Shroud Field (GF Goblin
    /// Reclaimers v3.6.1) and -1 for Tech-Sickness (GF Ratmen Clans v3.6.1).
    pub defense_mod_parts: &'static str,
    /// Issue #854 (wave 4) — the DICE-side DIRECTION of `growth_def_mod`.
    /// The table folds every defence part as `base = clampi(base - bonus, 2, 6)`
    /// (main.gd:5510), so from `EPOCH_7_TABLE_RULES` the save rung SUBTRACTS
    /// the ladder and clamps it to the table's 2..6 window BEFORE the AP add;
    /// below 7 the wave-3 (inverted) reading replays byte-exact. FALSE on
    /// every `ctx_of` — only `sim::ctx_live` stamps it, next to the fold
    /// above, so the EV imagination stays blind like every other live facet.
    /// The mod's own sign stays POSITIVE: the "Defense rolls +N" log lines
    /// name the ladder, not the fold.
    pub growth_def_lowers: bool,
    /// `EPOCH_73_V36`, stamped in `ctx_for` off the record's own epoch like `playtest_rules`.
    /// A live "Regenerative Strength" bearer: at epoch 73 its Growth Markers add no attacks
    /// and instead roll `growth_wound_dice` token dice before the strikes (MEL-12).
    pub growth_wounds_not_attacks: bool,
    /// MEL-12 — the token dice this member rolls at its strike (one per banked marker),
    /// stamped per live melee ctx; 0 everywhere else. Rolled in `dice::resolve_melee_leg`
    /// after Ravage, never priced by the EV.
    pub growth_wound_dice: i64,
    /// `EPOCH_73_V36`, stamped in `ctx_for` off the record's own epoch like `playtest_rules`.
    pub v36_rules: bool,
    /// D21 (`EPOCH_68_MODIFIER_SUM`): the save target is ONE sum clamped once at
    /// `[2, 6]`, not a ladder of per-modifier 2+ floors. Stamped in `ctx_for` off
    /// the record's own epoch (the statics are built per record), so every
    /// `ctx_of` ctx — EV pricing and dice alike — follows the table from 68 and
    /// an older record replays the old floors. `neutral_defender()` stays false.
    pub modifier_sum: bool,
    /// `EPOCH_72_PLAYTEST_RULES`, stamped in `ctx_for` off the record's own epoch like
    /// `modifier_sum`: the DEFENDER's ctx carries it, so the EV (`profile_ev`,
    /// `spell_damage_ev`) and the dice's Deadly leg roll all X wounds against the
    /// Regeneration family before the cap (A4), and a spell's Lacerate keeps Regeneration (A1).
    pub playtest_rules: bool,
    /// The record's own rules epoch, stamped in `ctx_for`. The dice seams read
    /// it for rules that are removed from `EPOCH_73_V36` on (SHO-02's Indirect
    /// moved penalty); 0 on every hand-built context, i.e. the old reading.
    pub rules_epoch: u32,
    /// `EPOCH_73_V36`: the to-hit penalty every shot AT this unit takes because it is an
    /// Aircraft (the map's `Aircraft.target_hit_penalty`, beside the range penalty). Stamped
    /// in `ctx_for` off the record's own epoch; 0 for every other unit and below 73.
    pub aircraft_hit_penalty: i64,
    /// Rule name for the Aircraft to-hit penalty ("Aircraft" when active, "" otherwise).
    pub aircraft_hit_name: &'static str,
    // --- Ambush family (rules-wave2-ambush). ZERO on every `ctx_of` (baked
    // into `ctx_for`), like `growth_ap_mod` — only `sim::ctx_live` reads the
    // arrival stamp and folds it in, so the EV imagination stays blind to it
    // exactly like the growth markers above. ---
    /// "Ambushing Piercing Shot": the AP(+N) its weapons shoot with on the
    /// very round the unit ARRIVES via Ambush (GF v3.5.3, "AP(+1) when
    /// shooting on the round in which it deploys via this rule"). SHOOTING
    /// only — the melee fold never reads it. Stamped in `ctx_live` off
    /// `State.ambush_arrived_round` (the stamp `arrive_unit` writes).
    pub ambush_arrival_ap: i64,
    // --- Wave 3, the Piercing-Tag family's spend. ZERO on every `ctx_of` /
    // `ctx_live` — stamped ONLY by the volley seam's spend (sim.rs) after the
    // target's marker pool zeroes, so the EV imagination stays blind to it
    // exactly like `growth_ap_mod` (the table spends at resolve time only,
    // main.gd:3123/:9857) and melee never spends at all (the two spend call
    // sites are shooting paths; :6012's melee seam has no tag spend).
    /// +AP(markers) on THIS volley — folded into every shot profile's ap the
    /// same merge dice.rs's volley fold gives Piercing Growth's marker delta
    /// (main.gd:3124-3131 adds `tag_ap` to each `prof["ap"]`).
    pub tag_ap_mod: i64,
    /// Wave 4 follow-up — Reckless Piercing's round AP stamp in
    /// `Ctx::reckless_ap`: +1 while THIS unit attacks when its chain
    /// carries the buff stamp, +1 more when the TARGET's chain carries the
    /// backfire stamp. Set at the two attack seams (sim.rs), folded in both
    /// AP merges (dice.rs volley + melee), gated epoch 7.
    pub reckless_ap: i64,
    /// Attacker chain carries the `Reckless Piercing` round AP(+1) buff.
    pub reckless_ap_self: bool,
    /// Defender chain carries the `Reckless Piercing` round backfire AP(+1) stamp.
    pub reckless_ap_target: bool,
    /// FEAT PR 3 — the once-per-game latch feats' ONE-ACTIVATION windows,
    /// set by the resolve seams (volley / strike) while the bearer's #827
    /// `feats_used` latch is still open, folded by the dice seams exactly
    /// like `reckless_ap`. HARD 0 on `ctx_of`/`ctx_for`: the EV imagination
    /// stays latch-blind (the Limited precedent, EV drops nothing).
    pub feat_hit_bonus: i64,
    pub feat_ap_bonus: i64,
    // --- Block C2 — the melee / charge leg of the Shot Modifier family,
    // the `ctx_for` melee stamps for `dice::melee_hit_target`: an entry is
    // kept when `all_attacks` OR `melee_only` OR (`when: "charge"` on a
    // charge), and a kept entry adds `hit_bonus` to the melee modifier.
    // Stamped in `ctx_for` from an explicit name allowlist — the three family
    // names that pass with NO runtime gate. Grounded Precision
    // (`terrain_within_in`) and Precision Feat (`uses_per_game`) carry
    // `all_attacks` but need runtime state, so they stay unported. SEPARATE
    // from `hit_mod` on purpose: the table's shooting branch skips
    // `melee_only`/`when: charge` entries (`stamp_shot_modifier`), and a
    // melee-only bonus leaking into a shot is bug #489's exact shape. ---
    /// The `melee_only` names (Good Fighter, Precision Fighter Aura): every
    /// melee strike, charge or not.
    pub melee_hit_bonus: i64,
    /// The `when: "charge"` names (Precision Charge Aura): only while the
    /// strike is a charge.
    pub melee_hit_bonus_charge: i64,
    /// Rules 3.6 (`EPOCH_73_V36`): which BASE fed the two fields above; the melee fold names it in the log.
    pub precision_charge_base: bool,
    pub precision_fighter_base: bool,
    /// Active melee Shot Modifier entries `(name, bonus, charge_only)` for the to-hit note (`EPOCH_199_MARK_GRANTS`).
    pub melee_hit_notes: [(&'static str, i64, bool); 4],
    /// Live rule name granting Thrust in melee (`EPOCH_199_MARK_GRANTS`, stamped only when a tray writes).
    pub thrust_grant_name: &'static str,
    /// Live rule/spell name lending Unstoppable (`EPOCH_199_MARK_GRANTS`, stamped only when a tray writes).
    pub unstoppable_mark_from: &'static str,
    // --- Wave 3 — the Shot Modifier family's two RUNTIME-GATED shooting
    // members (main.gd:5761-5779's data-driven loop), stamped BY NAME in
    // `ctx_for` behind the EPOCH_6_TABLE_RULES gate (`shot_modifier_runtime_
    // of`). Consumed in dice.rs's volley and melee folds. ---
    /// Mobile Artillery's +N to hit strictly past its own `over_in`, only
    /// while the shooter has NOT moved this round — the dynamic half is
    /// `moved_this_round` below, the table's `moved_round ==
    /// current_round` stamp gate (main.gd:5773-5775).
    pub mobile_artillery_hit: i64,
    pub mobile_artillery_over_in: f64,
    /// Grounded Precision's +N on every attack (its `all_attacks`), only
    /// while the attacker stands in terrain — the core's own cover read
    /// (`in_cover`) standing in for the table's majority-of-models gate
    /// (`terrain::majority_in_cover`). The snapshot's cover in `sim::ctx_of`
    /// is the unit-centre probe.
    pub grounded_precision_hit: i64,
    /// Active shooting Shot Modifier entries in profile order (for the to-hit note).
    pub shot_mod_notes: [ShotModNote; 4],
    /// The act-scope `moved` flag, stamped at sim.rs's volley call site over
    /// the template. Default TRUE — a context nobody stamped counts as
    /// moved, so the Mobile Artillery bonus stays OFF (#489's direction:
    /// under-credit, never over-credit).
    pub moved_this_round: bool,
    /// Rules 3.6 (SHO-01a): the activation's action was Hold, stamped at the volley (default false).
    pub held: bool,
    /// Wave 4 (port-quick-readjustment): the bearer ignores the Indirect
    /// moved to-hit penalty — `no_moved_penalty: true` read off the NAME's
    /// own registry entry (the table's `best_primitive_param(member,
    /// "Indirect", "no_moved_penalty", false)` gate, main.gd:3221-3222),
    /// stamped BY NAME in `ctx_for` behind the FROZEN `EPOCH_7_TABLE_RULES`.
    pub quick_readjustment: bool,
    /// Wave 4 (port-entrenched) — `State::moved_round` (-1 = never) and
    /// `State::round`, stamped by `ctx_live`; the stationary alias reads
    /// only while they differ (main.gd:5700-5701). Template default -1.
    pub moved_round: i64,
    /// Lead ruling R2: `State::act_moved_round` (the unit's own-activation move), stamped by `ctx_live` beside `moved_round`.
    pub act_moved_round: i64,
    pub round: i64,
}

/// `Ctx::def_floor` from `EPOCH_68_MODIFIER_SUM` (D21): no floor, the save target clamps the summed modifiers once.
pub const DEF_FLOOR_SUMMED: i64 = i64::MIN / 4;

impl Ctx {
    /// Adds `n` to `hit_mod`. A penalty is also kept as one, so Unstoppable can tell it from a lost bonus.
    pub(crate) fn add_hit_mod(&mut self, n: i64) {
        self.hit_mod += n;
        self.hit_minus += n.min(0);
    }

    /// The bonuses inside `hit_mod`, which an Unstoppable weapon keeps from `EPOCH_199_MARK_GRANTS` (0 before). A context
    /// that knows only the net value has no bonus when the net is a penalty.
    pub(crate) fn hit_plus(&self) -> i64 {
        if rule_on(self.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) { (self.hit_mod - self.hit_minus).max(0) } else { 0 }
    }

    /// Army-book edition 3.6.1 (`acts::EPOCH_110_EDITION_361`): the defensive army rules hold "as long as they haven't
    /// activated and moved during their activation this round" instead of "when shot/charged from over 9"/6" away" - ONE
    /// source for that test: the unit's last move made during its OWN activation (`act_moved_round`, lead ruling R2: a
    /// consolidation in another unit's activation, a push or a fall does not count) is not this round.
    pub fn unmoved_this_round(&self) -> bool {
        self.act_moved_round != self.round
    }

    /// Take `r` into `hit_rules`; a name already there counts once.
    pub fn add_hit_rule(&mut self, r: HitRule) {
        if self.hit_rules.iter().all(|h| h.name != r.name) {
            let free = self.hit_rules.iter_mut().find(|h| h.penalty == 0);
            debug_assert!(free.is_some(), "{} finds no free slot", r.name);
            if let Some(h) = free { *h = r; }
        }
    }

    /// The `hit_rules` that hold against this attack. `gap_in`: the shot's distance, or where the charge began (0.0 = no charge).
    pub fn open_hit_rules(&self, melee: bool, gap_in: f64) -> impl Iterator<Item = &HitRule> + '_ {
        self.hit_rules.iter().filter(move |h| {
            let over = if melee && h.over_in > 0.0 { crate::combat::CHARGE_LONG_RANGE_IN } else { h.over_in };
            let reach = h.unmoved || over <= 0.0 || gap_in > over;
            h.penalty > 0 && (!h.near || h.near_ok) && (!h.unmoved || self.unmoved_this_round())
                && (!h.still || self.moved_round != self.round)
                && if melee { h.near || (h.charged && (gap_in > 0.0 || h.over_in < 0.0) && reach) } else { reach }
                && !(h.name.starts_with("Stealth ") && (self.stealth || self.stealth_grant))   // Stealth Aura / Buff: the same rule
        })
    }

    /// From `EPOCH_199_MARK_GRANTS`: what all of the defender's rules take from a strike.
    pub fn melee_hit_penalty(&self, charge_from_in: f64) -> i64 {
        i64::from(self.evasive) + i64::from(self.melee_evasion) + i64::from(self.dodge && !self.fatigued)
            + self.open_hit_rules(true, charge_from_in).map(|h| h.penalty).sum::<i64>()
    }

    /// Army books 3.6.1 (`stealth_alias_unmoved`, stamped `moved_round` / `round`): the alias's gap test becomes the
    /// unit's not-moved state - unmoved opens it at any range (`over_in` 0), moved drops the penalty. No-op otherwise.
    pub fn fold_stealth_alias_unmoved(&mut self) {
        if self.stealth_alias_unmoved {
            if self.unmoved_this_round() {
                self.stealth_alias_over_in = 0.0;
            } else {
                self.stealth_alias_penalty = 0;
            }
        }
    }

    /// Does the Versatile pick pay on an attack from `gap_in` (`gate_in` = the 9"/6" gate)? No gate (Expert, the Enhanced
    /// forms), else 3.6.1's closest enemy for a `versatile_closest` bearer, else the old gap test.
    pub fn versatile_gate_open(&self, gap_in: f64, gate_in: f64) -> bool {
        self.versatile_no_gate || if self.versatile_closest { self.target_closest } else { gap_in > gate_in }
    }

    /// The Impact dice this defender's Brace takes off a charge (the caller skips it while the unit is Fatigued). From
    /// `EPOCH_166_BRACE_STACKS` (at `rules_epoch`) Brace(X) stacks: `brace_models` carriers times their X; below it
    /// the flag adds X once.
    pub fn brace_cut(&self, rules_epoch: u32) -> i64 {
        if self.brace_models <= 0 {
            0
        } else if rule_on(rules_epoch, EPOCH_166_BRACE_STACKS) {
            self.brace_models.saturating_mul(self.brace_impact_per_model.unwrap_or(1))
        } else {
            self.brace_impact_per_model.unwrap_or(1)
        }
    }

    /// Does the Guarded family's +1 Defense open for an attack from `gap_in` (`gate_in` = its over-X gate)? Below 3.6.1
    /// the gap must clear the gate; from it, the unit must not have activated and moved this round (any gap).
    pub fn guarded_gap_open(&self, gap_in: f64, gate_in: f64) -> bool {
        if rule_on(self.rules_epoch, crate::acts::EPOCH_110_EDITION_361) {
            self.unmoved_this_round()
        } else {
            gap_in > gate_in
        }
    }

    /// The Guarded line's reason: the old over-X gap, or (3.6.1) the unit's not-moved state.
    pub fn guarded_why(&self, verb: &str, gate_in: f64) -> String {
        if rule_on(self.rules_epoch, crate::acts::EPOCH_110_EDITION_361) {
            "has not activated and moved this round".to_string()
        } else {
            format!("{verb} from over {}\"", gate_in as i64)
        }
    }

    /// Does a bypass (Bane, Rending, Unstoppable, ...) skip this unit's ignore roll? From `EPOCH_82_IGNORE_BY_NAME` only a roll of the
    /// group named Regeneration is skipped, so a unit whose ignore rules carry other names still rolls the bypassed wounds. Below it
    /// (and for a unit with no roll at all, where the answer changes nothing) the bypass skips the whole folded roll, as it always did.
    /// Do the ignore groups answer this save moment? Two or more named groups, and nothing live folded in beside them: the folded
    /// target is still the best of the groups, no terrain / once-per-game / distance-gated entry is pending.
    pub fn groups_valid(&self) -> bool {
        let live: Vec<i64> = self.regen_groups.iter().copied().filter(|&t| t > 0).collect();
        rule_on(self.rules_epoch, crate::acts::EPOCH_84_IGNORE_GROUPS)
            && live.len() >= 2
            && self.regeneration
            && live.iter().copied().min() == Some(self.regen_target)
            && self.regen_pending == 0
            && self.regen_feat == 0
            && ((self.regen_gate_over_in == 0.0 && self.regen_gate_charge_in == 0.0) || self.regen_gated.iter().any(|&g| g))
    }

    /// Is the Warding 6+ leg shut for a wound from `gap_in` (`gate_in` = the stamped gate)? Below 3.6.1 from within the gate;
    /// from it (`regen_gate_unmoved`) whenever the unit has activated and moved this round, at any distance.
    pub fn regen_gap_shut(&self, gap_in: f64, gate_in: f64) -> bool {
        if self.regen_gate_unmoved { !self.unmoved_this_round() } else { gate_in > 0.0 && gap_in <= gate_in }
    }

    /// MOR-17a: is the stamped distance gate in force at this save moment? The gated rule alone (no `regen_gated` flag) always is, as it always was;
    /// beside other groups it is in force while the groups answer (`groups_valid`): a live leg that moved the folded target keeps the ungated fold.
    pub fn gate_in_force(&self) -> bool {
        !self.regen_gated.iter().any(|&g| g) || self.groups_valid()
    }

    /// MOR-17a: this Ctx for a resolution from WITHIN the gate. The gated rule alone: nothing rolls (`regen_target` 0). Beside other groups only the
    /// gated groups drop out (target and name cleared, the flag stays so `groups_valid` still answers) and the folded target is the best of the rest.
    pub fn gate_shut(&self) -> Ctx {
        let mut c = *self;
        c.regen_gate_shut = true;
        if c.regen_gated.iter().any(|&g| g) {
            for i in 0..4 {
                if c.regen_gated[i] {
                    (c.regen_groups[i], c.regen_names[i]) = (0, "");
                }
            }
            c.regen_target = c.regen_groups.iter().copied().filter(|&t| t > 0).min().unwrap_or(0);
        } else {
            c.regen_target = 0;
        }
        c
    }

    /// Lines only (`regen_open_name`): from within the gate (`gap_in`, the shot or with `charge` the charge distance) the group the plain
    /// gated name won is said under the form left in it. `open_named` refuses the plain name. Target and dice unchanged.
    pub fn open_named(&self, gap_in: f64, charge: bool) -> Ctx {
        let (over, over_charge, plain, open) = self.regen_open_name;
        let gate = if charge { over_charge } else { over };
        let mut c = *self;
        if !open.is_empty() && gate > 0.0 && (0.0..=gate).contains(&gap_in) {
            c.regen_names.iter_mut().filter(|n| **n == plain).for_each(|n| *n = open);
        }
        c
    }

    /// "Most of them within 1\" of terrain" (Grounded Defense, Protection and Precision, GF / AoF 3.6.1). Without a measured
    /// answer (below `EPOCH_199_MARK_GRANTS`, or no board) the unit's cover stands in for it.
    pub fn beside_terrain(&self) -> bool {
        #[cfg(any(test, debug_assertions))]
        assert!(!self.near_stale, "STALE TERRAIN COUNT: unit {:?} moved, fell or got the rule after it, call sim::mark_near_terrain before this read", self.unit);
        self.near_measured.unwrap_or(self.in_cover)
    }

    /// Plan H (`EPOCH_94_PARITY_BATCH`): the target as the table reads it once every model of its chain is dead: the rules that
    /// need a living carrier (the unit-trigger "all / most models" forms: the Stealth, Evasive, Artillery and Aircraft to-hit penalties,
    /// Fortified, Guarded, Shielded, the Regeneration family) answer false, and the state reads of a dead unit (above half strength,
    /// terrain) are off. Stats, cover, the blast cap and the range gates are NOT touched: they stay as declared.
    pub fn wiped(&self) -> Ctx {
        let d = Ctx::default();
        // EPOCH_95_PARITY_BATCH: the volley is simultaneous, so the Defense value as declared (Guarded, Shielded) holds; below
        // it they drop too. Fortified (an AP rule) and the ignore rolls still need a living carrier, as the table reads them per hit.
        let base = if rule_on(self.rules_epoch, crate::acts::EPOCH_95_PARITY_BATCH) { *self } else { Ctx {
            guarded: d.guarded, guarded_name: d.guarded_name,
            grounded_defense: d.grounded_defense,
            shielded: d.shielded, shielded_note: d.shielded_note, shielded_alias: d.shielded_alias, shielded_rating: d.shielded_rating,
            ..*self
        } };
        let mut w = Ctx {
            // The 3.6 Artillery target keeps its rule and gate, so the note says "most models lack it" as the table does; no penalty applies.
            artillery: self.artillery && self.artillery_target_over_in > 0.0, artillery_target_hit_penalty: d.artillery_target_hit_penalty,
            artillery_target_most_models: d.artillery_target_most_models,
            stealth: d.stealth, stealth_most_models: d.stealth_most_models, stealth_grant: d.stealth_grant, hit_rules: d.hit_rules,
            stealth_alias_penalty: d.stealth_alias_penalty, stealth_alias_over_in: d.stealth_alias_over_in, stealth_alias_name: d.stealth_alias_name,
            stealth_alias_applies_charged: d.stealth_alias_applies_charged, stealth_alias_near_terrain: d.stealth_alias_near_terrain,
            stealth_alias_unmoved: d.stealth_alias_unmoved,
            stationary_alias_penalty: d.stationary_alias_penalty, stationary_alias_over_in: d.stationary_alias_over_in,
            stationary_alias_name: d.stationary_alias_name,
            evasive: d.evasive, evasive_alias: d.evasive_alias, evasive_alias_name: d.evasive_alias_name,
            evasive_stand_down_name: d.evasive_stand_down_name, dodge: d.dodge,
            aircraft_hit_penalty: d.aircraft_hit_penalty, aircraft_hit_name: d.aircraft_hit_name,
            fortified: d.fortified, fortified_boost_ap: d.fortified_boost_ap, fortified_alias_ap: d.fortified_alias_ap,
            fortified_alias_over_in: d.fortified_alias_over_in, fortified_boost_name: d.fortified_boost_name,
            fortified_alias_name: d.fortified_alias_name, fortified_alias_over9: d.fortified_alias_over9, fortified_notes: d.fortified_notes,
            regeneration: d.regeneration, regen_target: d.regen_target, regen_target_spell: d.regen_target_spell, regen_pending: d.regen_pending,
            regen_pending_spell: d.regen_pending_spell, regen_pending_notes: d.regen_pending_notes, regen_note: d.regen_note, regen_feat: d.regen_feat, protection_choice: d.protection_choice, regen_named: d.regen_named, regen_groups: d.regen_groups,
            regen_names: d.regen_names, regen_gated: d.regen_gated, regen_gate_shut: d.regen_gate_shut, regen_most_name: d.regen_most_name,
            regen_open_name: d.regen_open_name,
            // EPOCH_96_PARITY_BATCH: the strength gate (Decimate) is read as declared, like the Defense above.
            above_half_strength: self.above_half_strength && rule_on(self.rules_epoch, crate::acts::EPOCH_96_PARITY_BATCH),
            near_terrain: false,
            ..base
        };
        // EPOCH_97_WIPED_TO_HIT_DECLARED: the volley is simultaneous, so the target's to-hit penalties (Stealth family, Evasive
        // family, Aircraft, the Artillery target) hold for every weapon still to fire, as declared before the first roll.
        if rule_on(self.rules_epoch, crate::acts::EPOCH_97_WIPED_TO_HIT_DECLARED) {
            w.keep_to_hit_of(self);
        }
        w
    }

    /// The target-side to-hit fields of `declared`, copied onto a wiped read (`wiped`).
    fn keep_to_hit_of(&mut self, declared: &Ctx) {
        let d = declared;
        self.artillery = d.artillery;
        self.artillery_target_hit_penalty = d.artillery_target_hit_penalty;
        self.artillery_target_most_models = d.artillery_target_most_models;
        (self.stealth, self.stealth_most_models, self.stealth_grant) = (d.stealth, d.stealth_most_models, d.stealth_grant);
        self.hit_rules = d.hit_rules;
        (self.stealth_alias_penalty, self.stealth_alias_over_in, self.stealth_alias_name) =
            (d.stealth_alias_penalty, d.stealth_alias_over_in, d.stealth_alias_name);
        (self.stealth_alias_applies_charged, self.stealth_alias_near_terrain, self.stealth_alias_unmoved) =
            (d.stealth_alias_applies_charged, d.stealth_alias_near_terrain, d.stealth_alias_unmoved);
        (self.stationary_alias_penalty, self.stationary_alias_over_in, self.stationary_alias_name) =
            (d.stationary_alias_penalty, d.stationary_alias_over_in, d.stationary_alias_name);
        (self.evasive, self.evasive_alias, self.evasive_alias_name) = (d.evasive, d.evasive_alias, d.evasive_alias_name);
        self.evasive_stand_down_name = d.evasive_stand_down_name;
        (self.aircraft_hit_penalty, self.aircraft_hit_name) = (d.aircraft_hit_penalty, d.aircraft_hit_name);
    }

    pub fn bypass_skips_ignore(&self) -> bool {
        !rule_on(self.rules_epoch, crate::acts::EPOCH_82_IGNORE_BY_NAME) || !self.regeneration || self.regen_named
    }

    /// The floor every per-modifier defence step clamps at: the hard 2+ below
    /// `EPOCH_68_MODIFIER_SUM`, none from it (`save_batch` clamps the SUM once).
    pub fn def_floor(&self) -> i64 {
        if self.modifier_sum { DEF_FLOOR_SUMMED } else { 2 }
    }

    /// The Shielded group's working bonus — the defense-parts seam's own
    /// magnitude (main.gd:5552-5559 folds the group's parts as ONE sum, and
    /// every +1 kind contributes exactly `SHIELDED_DEFENSE_BONUS`). 0 = no
    /// shielded half (`shielded` off); the literal and the five aliases pass
    /// the +1; the rating kind (`EPOCH_54_DEFENSE_RATING`) passes its own
    /// stamped rating, so the printed Defense(X) lowers the rung by X, never
    /// by 1. The fold itself is `combat::shielded_defense` — every call site
    /// reads THIS, never the bare `shielded` bool.
    pub fn shielded_bonus(&self) -> i64 {
        if !self.shielded {
            return 0;
        }
        match self.shielded_alias {
            ShieldedAlias::DefenseRating => self.shielded_rating,
            ShieldedAlias::None if self.grounded_defense && self.beside_terrain() => SHIELDED_DEFENSE_BONUS + 1,
            _ => SHIELDED_DEFENSE_BONUS,
        }
    }
}

/// One conditional-AP spec — the registry `params` block of a Shatter / Tear /
/// Disintegrate / Melee Slayer / Piercing Assault / Piercing Hunter / Slayer
/// entry, as `AiEv.stamp_conditional_ap` ai_ev.gd:283-315 hands it to
/// `AiCombatMath.conditional_ap_bonus`. Carried verbatim rather than resolved
/// here: the bonus depends on the DEFENDER, which the static layer never sees.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct CondAp {
    pub ap_bonus: i64,
    pub charge_only: bool,
    /// The extra situational gate (`"ranged_over_or_charge"`), "" for none.
    pub gate: String,
    pub over_in: f64,
    /// SHO-19: the CHARGE leg's own 6" band at `EPOCH_73_V36` (Havocbound /
    /// Piercing Warrior). 0.0 = the old unconditional charge leg.
    pub charge_over_in: f64,
    /// Wave 4 (rules-wave4-condap): the `ranged_within` cap — "Point-Blank
    /// Piercing"'s "when shooting enemies within 12\"". 0.0 on every spec the
    /// generic pass stamps (`cond_ap_of` never reads it), so the registry's own
    /// `ranged_within` spelling stays inert there; only `build_for`'s epoch-7
    /// named arm sets it, and combat.rs's arm fires on nothing else.
    pub within_in: f64,
    pub condition: String,
    pub threshold: i64,
    /// The rule NAME, for the rules-must-log line at the dice folds
    /// (`ShootResult.log`). Empty on every spec the generic pass stamps —
    /// pre-wave behaviour logs nothing and old replays stay byte-identical —
    /// only the wave-3 named forms carry it (Piercing Hunter family).
    pub name: String,
    /// Plan H (H-17a): the rule name the STEP path's battle-log line carries (`dice.rs` `say_rule`, "<rule>: AP(+N) against <U>"), stamped by
    /// the generic pass for every conditional-AP rule the table words (Disintegrate, Puncture, Tear, ...). The rules-must-log line above
    /// (`name`, `ShootResult.log`, the Python twin) stays empty for them, so no recorded entry or replay moves; only the tray's line is new.
    pub say_name: String,
    /// EPOCH 46 DISINTEGRATE REGEN — the entry's Regeneration bypass and its
    /// melee/shooting facet (`bypass_regen` / `melee_only` /
    /// `shooting_only`, the table's weapon-rule arm reads the same three
    /// params, main.gd:7133-7137). Data only: `profile_ev` never reads them,
    /// and the only behavioural reader is the cond-ap stamp's gated
    /// `regen_bypass_rule` leg below.
    pub bypass_regen: bool,
    pub melee_only: bool,
    pub shooting_only: bool,
}

/// One merged, stamped weapon profile — `base_profile`
/// plus the `stamp_sergeant` facets `profile_ev` actually reads.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct ShootProfile {
    pub name: String,
    /// The MERGED raw attack count; the survivor scaling happens per call.
    pub attacks: i64,
    pub count: i64,
    pub range: i64,
    /// MEL-01 (D-ASSAULT): an Assault weapon's melee copy sits at `range` 0, so
    /// every melee reader keeps its meaning; its PRINTED range rides here for
    /// the range-relative gates. 0 on every other profile.
    pub printed_range: i64,
    /// Rules 3.6 (`EPOCH_73_V36`): the shooter's own "+N\" range" book grant (Increased
    /// Shooting Range, its Aura), added to this weapon's REACH at every range gate while
    /// `range` keeps the printed value. 0 / "" below 73 and on a rule-less carrier.
    pub reach_bonus_in: f64,
    pub reach_bonus_rule: String,
    pub ap: i64,
    pub deadly: i64,
    pub blast: i64,
    pub hazardous: bool,
    pub relentless: bool,
    pub reliable: bool,
    /// The unit-level "Reliable when Shooting" stamp (`acts::EPOCH_177_RELIABLE_WHEN_SHOOTING`), set ALONGSIDE `reliable`
    /// so the volley log names the rule, not the weapon tag; every effect read keeps the plain flag.
    pub reliable_alias: bool,
    pub strafing: bool,
    pub ignores_cover: bool,
    pub precise: bool,
    /// AIG-G2 (rules 3.6, read from `EPOCH_73_V36`): the weapon carries Imprecise — -1 to hit.
    pub imprecise: bool,
    pub surge: bool,
    /// The weapon's own printed Surge, kept apart from an alias that stamps `surge` on the same profile.
    pub surge_own: bool,
    /// SHO-18: the alias name that stamped `surge` ("" = the weapon's own Surge).
    pub surge_alias_rule: String,
    /// Army books 3.6.1 (`"closest": true` on the alias's `next` row): the alias pays only when the attack goes at the
    /// closest enemy (`Ctx::target_closest`) - a shot, or a charge in melee. False everywhere below the gate.
    pub surge_closest: bool,
    /// Army books 3.6.1: the Shred alias (Violent, Warbound, Infected, Destroyer) fires only against the closest enemy
    /// (`Ctx::target_closest`); its Enhanced form (`shred_any_distance`) still fires always.
    pub shred_closest: bool,
    /// SHO-18: the alias families fire only from the right distance (73+; false below).
    pub alias_gate: bool,
    pub rending: bool,
    pub bane: bool,
    /// The REGEN-BYPASS half of the Bane family, kept APART from `bane`:
    /// `bane` drives only the defender's unmodified-6 re-roll, while the
    /// Regeneration bypass (`dice.rs`'s regen split, `combat.rs`'s EV twin)
    /// reads this flag — the printed Bane ("Ignores Regeneration") and the
    /// Lacerate family's own `bypass_regen` entries set it, the Bane-primitive
    /// DATA-ALIAS wave (Bestial/Mischievous/Scrapper/Vicious, whose book text
    /// carries no Regeneration clause) does not. Pre-epoch records stamp both
    /// flags identically, so every old corpus replays byte-exact.
    pub bypass_regen: bool,
    /// EPOCH 46 DISINTEGRATE REGEN — the registry-driven Regeneration bypass
    /// of a WEAPON-rule cond-ap entry ("Disintegrate", gf blessed_sisters:
    /// `bypass_regen: true`): the rule NAME whose entry carries the bypass,
    /// stamped onto the carrying weapon's profiles ONLY (the table's arm
    /// reads the weapon's own rules, main.gd:7121-7137; a unit-level spec
    /// rides no weapon), the entry's facet checked against the array's own
    /// reach. The dice folds' regen split reads it on the Bane family's seam
    /// (`dice.rs`'s `ignores_regen` union) and logs the refusal the
    /// Bane-in-Melee arm's way. Gated at the STAMP behind the FROZEN
    /// `EPOCH_46_DISINTEGRATE_REGEN`, so below 46 the field stamps empty and
    /// every earlier replay is byte-exact. `profile_ev` reads neither this
    /// nor `CondAp::bypass_regen` — the imagination stays blind.
    pub regen_bypass_rule: String,
    /// Coverage ledger (21.11.): which UNIT-level rule `stamp_regen_unit_arm` names when a ranged volley skips Regeneration, for the
    /// TRAY's line only (`dice::say_regen_bypass`): the Lacerate-primitive unit rules with a `bypass_regen` (Anti-Regen, Unstoppable when
    /// Shooting), then "Rending in Melee" (answers without a line), then the Bane-primitive unit rules (Bane when Shooting). `None` = no unit
    /// arm applies; `Some("")` = one answers silently; `Some(name)` = the line `<name>: Regeneration ignored`. Data only (`stamp_regen_unit_arm`).
    pub regen_unit_arm: Option<String>,
    pub thrust: bool,
    /// Unit-level "Thrust in Melee" stamp (`acts::EPOCH_195_V361_UNREAD_UNIT_RULES`), set alongside `thrust`
    /// when the weapon itself lacks `Thrust` so melee logs name the unit rule; every effect read keeps `thrust`.
    pub thrust_alias: bool,
    /// The WEAPON's own "Unstoppable" rule, exact name — `_has_rule(w,
    /// "Unstoppable")` ai_shooting.gd:132, the table's DICE path (to-hit clamp
    /// main.gd:3149/6012/9857; Regeneration bypass main.gd:6941 via
    /// `AiEv.has_exact_rule`, which an "Unstoppable Mark" carrier never
    /// matches — see `unstoppable_ev` below). `dice.rs` reads this field
    /// alone; `combat.rs` (the EV port) reads `unstoppable_ev`.
    pub unstoppable: bool,
    pub counter: bool,
    /// The Counter mark's own switch — the registry `strikes_first`
    /// (dead-parameter recount 2026-09-15), the table's
    /// `unit_param(member, "Counter", "strikes_first", true)`
    /// (main.gd:4457). `None` = no entry (or below `EPOCH_7_TABLE_RULES`):
    /// the folds keep the mark, the recorded constant.
    pub counter_strikes_first: Option<bool>,
    pub destructive: bool,
    pub shred: bool,
    /// A unit-level Shred-FAMILY rule — the plain name or any carried
    /// Shred-primitive entry ("Shred in Melee"/"when Shooting" facet-scoped,
    /// Destroyer/Infected/Warbound ungated — main.gd:3001/:4355's
    /// `unit_rule_active(member, "Shred") or _solo_shred_facet_applies`).
    /// Kept APART from `shred` (the weapon's own flag) so the epoch gate
    /// (`dice.rs` `save_batch`, `rule_on(rules_epoch, CURRENT_RULES_EPOCH)`)
    /// can keep every pre-port corpus byte-exact. `profile_ev` reads neither
    /// leg — ai_ev.gd:429's EV imagination sees the weapon flag only.
    pub shred_alias: bool,
    /// EPOCH_124_SHRED_STACKS (R-1): the weapon's own Shred AND a differently named unit Shred-family rule (`shred_name`,
    /// e.g. Warbound) both pay on each unmodified 1 - two rules, so they stack. False below the epoch, for a weapon
    /// without its own Shred, and for the unit rule "Shred" itself (the same rule).
    pub shred_stacks: bool,
    pub shred_aura: bool,
    /// `sp.shred` comes from the plain aura grant, not from the weapon: the Shred lines name the grant.
    pub shred_granted: bool,
    /// The Shred Boost's widened save-fail window top face (unit.rs::stamp's
    /// arm 6b: `save_fail_max` / `extra_wound_save_low` off the carried Boost
    /// entry, stamped only when the model also carries its `upgrades` base
    /// rule): failed defense rolls up to this face each take the shred extra
    /// wound. 1 = no boost — the base shred window, the same "no boost"
    /// default shape as `surge_low`. Read by the volley's epoch-4 shred
    /// window (`shred_boost_dice`, `rule_on(rules_epoch, 4)`); the melee
    /// resolve never widens (no pre-charge gap measured, dice.rs NOT-PORTED).
    pub shred_low: i64,
    /// The Shred Boost's distance gate (the entry's own `over_in`): the
    /// widened window counts only past this centre distance, exactly 9" not
    /// "over" — same strict gate as every other over-9" read in this port.
    pub shred_over_in: f64,
    /// Epoch 75 (`EPOCH_75_TABLE_FIXES`): an "Enhanced X" Shred entry carried with its base
    /// pays the alias on unmodified 1s at any distance on a shot and on a charge (never a
    /// strike-back) and never widens the window. Set by arm 6b; read by dice.rs.
    pub shred_any_distance: bool,
    /// `EPOCH_199_MARK_GRANTS`: the Enhanced form pays on a strike-back too ("always", army books 3.6.1).
    pub shred_strike_back: bool,
    /// The rule the table's Shred line names (`<rule>: N Defense rolls of 1 -> +N wounds`): the Enhanced form carried with its base, else
    /// the first unit-level Shred entry whose facet fits this profile (Warbound, Destroyer, ...); "" = the plain name "Shred".
    pub shred_name: String,
    /// The Boost whose widened window `shred_low` holds ("Warbound Boost"), for the table's `<rule>: Shred on failed saves of 1-L` line.
    pub shred_boost_name: String,
    /// The table's once-per-volley announcement of the widening, from the FIRST carried Boost / Enhanced entry: (rule, window top face,
    /// whether it widens (the 3.5 Boost) or only lifts the distance condition (the Enhanced form)). None = nothing to announce.
    pub shred_announce: Option<(String, i64, bool)>,
    /// Wave 4 (`rules-wave4-boostbases`) — the Bane Boost's widened save
    /// re-roll window ("Mischievous Boost"'s own `reroll_save_low`, stamped
    /// by `build_for`'s epoch-6 arm only when the model also carries the
    /// entry's `upgrades` base rule): successful unmodified defense rolls
    /// from this face up re-roll, not just 6s. 0 = the base 6s-only window.
    /// Read by the volley strictly past `bane_over_in`; the melee resolve
    /// never widens — no pre-charge gap (the Shred Boost's own measured
    /// shape).
    pub bane_low: i64,
    /// The Bane Boost's distance gate (the entry's own `over_in`): the
    /// widened window counts only past this centre distance, exactly 9" not
    /// "over" — same strict gate as every other over-9" read in this port.
    pub bane_over_in: f64,
    /// Wave 4 (`rules-wave4-boostbases2`) — WHICH Bane Boost widened this
    /// window, so the volley's rules-must-log line names the RULE that fired
    /// ("Mischievous Boost" at epoch 6, "Bestial Boost" at epoch 7); "" = the
    /// base 6s-only window.
    pub bane_rule: &'static str,
    /// Rules 3.6 (SHO-10): the target condition the re-roll entry names — the
    /// same test the conditional-AP leg runs (`combat::cond_met`). "" on every
    /// shipped entry; only the epoch-73 stamp reads `condition`/`threshold`.
    pub bane_condition: String,
    pub bane_threshold: i64,
    /// AI-G2 (`EPOCH_73_V36`): the book name of the WEAPON rule the map resolves to the Bane primitive
    /// (Smash, Reap, Decimate); the save batch's rules-must-log line names it. "" = none.
    pub bane_alias: String,
    /// The UNIT-level rule whose name the table's re-roll line carries (Mischievous, Vicious, Unstoppable when Shooting): the first carried
    /// Bane-primitive alias or Lacerate-primitive entry whose facet fits this profile. "" = none (the weapon alias, Lacerate or Bane name it).
    pub bane_name: String,
    /// Wave 3 (`rules-wave3-shred3`): the family's per-face wound amount,
    /// read off the carried Shred-primitive entry's own
    /// `extra_wound_per_save_one` (`build_for`'s epoch-6 arm, gated
    /// `rule_on(rules_epoch, EPOCH_6_TABLE_RULES)`). 0 = unread — the dice
    /// path falls back to the base +1 the wave-1 alias arm hard-codes, so
    /// every epoch-5 record replays byte-exact.
    pub shred_ones_wound_bonus: i64,
    /// The entry whose `extra_wound_per_save_one` this profile carries (the
    /// plain names: Destroyer/Infected/Warbound) — the rules-must-log
    /// line's rule name (dice.rs `save_batch`'s ShootResult.log push).
    /// "" = none.
    pub shred_ones_rule: String,
    /// The unit carrying that entry (`Profile::name`) — the log line's
    /// unit. "" = none.
    pub shred_ones_owner: String,
    pub indirect: bool,
    /// Wave 4 (port-quick-readjustment): this weapon's Indirect moved-penalty
    /// magnitude — the registry `moved_hit_penalty` (the book's -1 to hit
    /// after a move; main.gd:3223-3224's `unit_param(member, "Indirect",
    /// "moved_hit_penalty", 1)`), stamped behind the FROZEN
    /// `EPOCH_7_TABLE_RULES` in `build_for`; 0 = none (below the gate).
    pub indirect_moved_hit_penalty: i64,
    /// The Indirect sight waiver's own switch — the registry `ignores_los`
    /// (dead-parameter recount 2026-09-15). `None` = no entry (or below
    /// `EPOCH_7_TABLE_RULES`): the folds keep the waiver, the recorded
    /// constant.
    pub indirect_ignores_los: Option<bool>,
    /// Rules 3.6 (SHO-01a): the sight waiver needs Hold (`los_needs_hold`, from `EPOCH_73_V36`).
    pub indirect_los_needs_hold: bool,
    /// Rules 3.6 (SHO-01b): the cover waiver needs Hold (`cover_needs_hold`, from `EPOCH_73_V36`).
    pub indirect_cover_needs_hold: bool,
    /// The unit-level "Indirect when Shooting" stamp (`build_for`'s epoch-6
    /// named walk below) — set ALONGSIDE `indirect` so the volley log
    /// (dice.rs) can name the RULE, not the weapon tag, when its cover skip
    /// lands. The log leg reads this field only; every effect read keeps the
    /// plain flag.
    pub indirect_alias: bool,
    /// The unit-level "Ignores Cover when Shooting" stamp — the same
    /// log-only marker shape as `indirect_alias` for the cover-only name
    /// (whose plain flag block 5 already stamps, ungated).
    pub ignores_cover_alias: bool,
    /// AI-08a (`EPOCH_73_V36`): the name of the map-read rule that skips cover
    /// here (Anti-Cover et al.), for the volley log only. Empty below 73.
    pub cover_rule: String,
    pub limited: bool,
    pub takedown: bool,
    /// Wave 4 (rules-wave4-renames): the UNIT-level Takedown-primitive NAME
    /// whose facet stamped `takedown` onto this profile ("Takedown when
    /// Shooting", the ranged facet — `stamp_takedown_named`), the
    /// rules-must-log subject at the volley fold. Empty on a weapon's own
    /// Takedown tag and on every record below `EPOCH_7_TABLE_RULES`, so
    /// pre-wave replays log nothing and stay byte-identical.
    pub takedown_rule: String,
    /// Wave 4 follow-up (port-bloodthirsty-fighter): the UNIT-level NAME of
    /// the melee extra-attack rule stamped onto this profile ("Bloodthirsty
    /// Fighter", melee_only — `stamp_bloodthirsty_named`), the rules-must-log
    /// subject at the melee fold. Empty on every record below
    /// `EPOCH_7_TABLE_RULES`, so pre-wave replays log nothing and stay
    /// byte-identical.
    pub bloodthirsty_rule: String,
    /// The blocked-1s leg's per-one extra-attack count (the entry's own
    /// `extra_attack_per_enemy_save_one` — dead-parameter recount 2026-09-15,
    /// family 2). 1 = the constant the leg hard-coded before this read.
    pub extra_attack_per_enemy_save_one: i64,
    /// Wave 4 follow-up (port-takedown-strike): the ONCE-PER-GAME bonus
    /// melee attack's own Quality ("Takedown Strike": one attack at Quality
    /// 2+ with AP(2), Deadly(3), and Takedown — the table's synthetic bonus
    /// group, main.gd:16756). 0 = the member's own Ctx quality (every
    /// ordinary profile), so pre-wave behaviour is untouched.
    pub extra_attack_q: i64,
    pub rules: Vec<String>,
    // --- stamped facets (ai_ev.gd:203-274) ---
    pub versatile_attack: bool,
    /// The wave-3 Versatile-Attack-family NAME the epoch-6 named arm stated
    /// this profile's buff under ("Watchborn", "Vinci Tech", "Vinci Tech
    /// Boost") — the rules-must-log subject at the volley fold. Empty on
    /// every generic stamp (the primitive walk), so pre-wave behaviour logs
    /// nothing and every earlier epoch's replay stays byte-identical.
    pub versatile_name: String,
    /// Coverage ledger (21.11.): the BOOK rule the table's pick line names (`primitive_book_name`: the first rule of the unit, own then
    /// item-granted, whose registry entry is the Versatile Attack primitive and whose name is not the primitive's), for the TRAY's line
    /// only. `versatile_name` above stays the recorded log's own, so no replay moves. Empty = no such rule: the line says "Versatile Attack".
    pub versatile_say_name: String,
    /// The "Vinci Tech Boost" form (`pick_one: false` in the registry): the
    /// bearer gets BOTH arms (AP(+1) AND +1 to hit) instead of
    /// `versatile_best_mode`'s pick. Stamped only when the model also
    /// carries Vinci Tech — the rule's own printed condition.
    pub versatile_both: bool,
    pub on6_ap: i64,
    /// The rule that stamped `on6_ap` (Crack, Fracture, ...), for the table's "<rule>: N hits on a 6" line.
    pub on6_rule: String,
    /// `AiEv.stamp_sergeant` :267-274 writes the bearer's own attack share here.
    /// ALWAYS 0 in this port — see `UnitStatic::unimplemented`.
    pub sergeant_attacks: i64,
    /// Rules 3.6 (`EPOCH_73_V36`, row MOR-12c): the entry's `ap_bonus`
    /// (Sergeant 1, Great Sergeant 2) on the bearer's weapons. The live
    /// model count determines the bearer's share at the strike.
    pub sergeant_ap: i64,
    /// The rules 3.6 rule name the bearer share logs under ("Sergeant" /
    /// "Great Sergeant"). Empty below the gate.
    pub sergeant_rule: String,
    /// NML-1103 — `AiEv.stamp_conditional_ap` ai_ev.gd:296-313, read by
    /// `combat::profile_ev`. Stamped AFTER the merge, like every other facet.
    pub cond_ap: Vec<CondAp>,
    /// Good Shot (+1) / Bad Shot (-1) — `stamp_shot_modifier`,
    /// a flat shooting-only hit-roll bonus with no range gate.
    pub hit_bonus: i64,
    /// Targeting Visor (+1) — same site, gated behind `over_in`: applies only
    /// past `combat::LONG_RANGE_IN` (exactly 9" is not "over", same as every
    /// other over-9" gate in this port).
    pub hit_bonus_over9: i64,
    /// EV-only sibling of `unstoppable` — the UNIT-level `stamp_unit_strikers`
    /// prefix scan (ranged and melee arrays during `UnitStatic` construction)
    /// below) ORs in ANY unit-level rule whose name starts with "Unstoppable",
    /// so an "Unstoppable Mark" carrier reads `unstoppable` in the table's EV
    /// imagination (`combat::profile_ev`) but never on its dice. Stamped
    /// AFTER the merge, like every other facet in this block.
    pub unstoppable_ev: bool,
    /// The extra-ATTACK form of the "unmodified 6 to hit" family — Bloodborn /
    /// Clan Warrior / Primal / Predator (Fighter/Shooter) / Royal Warrior /
    /// Crazed / Psychotic and every other `Surge` primitive carrier with
    /// `extra_attack: true` (main.gd:4417-4432): each unmodified 6 among the
    /// original hit roll draws one MORE attack die at the same to-hit target,
    /// as its own tray slot — dice, not auto-hits, and the extras never
    /// re-trigger. Stamped per `unit.rs::stamp`, gated by `facet_applies`
    /// exactly like `surge` above (Predator Fighter is melee-only).
    pub surge_attack: bool,
    /// The book rule that stamped `surge_attack` (Bloodborn, Clan Warrior, ...), for the volley's extra-attack line.
    pub surge_attack_rule: String,
    /// The Boost upgrade's `surge_low` (Primal Boost, Clan Warrior Boost, ...):
    /// a successful unmodified 5 ALSO draws an extra die when this is < 6.
    /// 6 = no boost — `main.gd`'s own `int(profile.get("surge_attack_low",
    /// 6))` default, mirrored so an unboosted carrier reads as unboosted
    /// without a separate bool field.
    pub surge_attack_low: i64,
    /// The plain auto-hit form's `surge_within_in` (Point-Blank Surge, stamped
    /// by `ai_ev.gd:228-231`): main.gd:4465-4467 — the WHOLE surge bonus
    /// (sixes and Boost 5s alike) fires only at or under this centre
    /// distance; 0.0 = no gate. Read by the volley's epoch-gated surge block.
    pub surge_within_in: f64,
    /// The Boost upgrade's `surge_low` (Devout/Ferocious/Lucky Boost et al.,
    /// stamped by `stamp`'s upgrades arm, ai_ev.gd:243): a successful
    /// unmodified 5 ALSO adds a hit when this is < 6. 6 = no boost —
    /// main.gd:4469's `profile.get("surge_low", 6)` default, so an unboosted
    /// carrier reads as unboosted without a separate bool field.
    pub surge_low: i64,
    /// The Boost's distance gate (main.gd:4469): the 5s count only past this
    /// centre distance — melee resolves at 0.0, so a Boost NEVER fires its 5s
    /// in melee, exactly the table's own reading.
    pub surge_over_in: f64,
    /// The plain auto-hit Surge fold's per-six bonus (the registry's
    /// `bonus_hits_per_six`, stamped from the Surge-primitive entries' own
    /// param — dead-parameter recount 2026-09-15, family 2). 1 = the constant
    /// the fold hard-coded before this read; every shipped row prints 1, so
    /// every recorded replay is unchanged.
    pub bonus_hits_per_six: i64,
    /// The skirmish Blast spread's neighbour leg: these hits are already scored, so the volley rolls no attack die (and no
    /// face-read extra - Surge, Relentless, Rending, Sergeant, Hazardous - fires on them) and sends exactly this many
    /// hits down the save, wound, Deadly and Regeneration path. `None` = a normal weapon.
    pub fixed_hits: Option<i64>,
}

impl ShootProfile {
    /// `EPOCH_199_MARK_GRANTS` — the weapon's own Surge beside a differently named extra-hit rule: two rules, each pays its 6s
    /// (GF Advanced Rules v3.6.1: only the same rule does not stack). A "Surge when ..." grant IS Surge and adds nothing.
    pub fn own_surge_beside(&self, rules_epoch: u32) -> bool {
        self.surge_own && !self.surge_alias_rule.is_empty() && !self.surge_alias_rule.starts_with("Surge")
            && rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)
    }

    /// The battle-log line of that second rule: `n` extra hits from the weapon's own Surge.
    pub(crate) fn own_surge_line(n: i64) -> String {
        format!("Surge: +{n} hit{} (unmodified 6s, the weapon's own Surge)", if n == 1 { "" } else { "s" })
    }

    /// `AiShooting._merge_signature` ai_shooting.gd:81-89 — every key except the
    /// two summable ones. Compared field by field instead of stringified; the
    /// stamped facets are still at their defaults when this runs.
    fn merges_with(&self, o: &ShootProfile) -> bool {
        self.name == o.name
            && self.range == o.range
            && self.printed_range == o.printed_range
            && self.ap == o.ap
            && self.deadly == o.deadly
            && self.blast == o.blast
            && self.hazardous == o.hazardous
            && self.relentless == o.relentless
            && self.reliable == o.reliable
            && self.strafing == o.strafing
            && self.ignores_cover == o.ignores_cover
            && self.precise == o.precise
            && self.imprecise == o.imprecise
            && self.surge == o.surge
            && self.surge_own == o.surge_own
            && self.rending == o.rending
            && self.bane == o.bane
            && self.thrust == o.thrust
            && self.thrust_alias == o.thrust_alias
            && self.unstoppable == o.unstoppable
            && self.counter == o.counter
            && self.destructive == o.destructive
            && self.shred == o.shred
            && self.shred_alias == o.shred_alias
            && self.shred_aura == o.shred_aura
            && self.shred_granted == o.shred_granted
            && self.shred_strike_back == o.shred_strike_back
            && self.indirect == o.indirect
            && self.indirect_alias == o.indirect_alias
            && self.ignores_cover_alias == o.ignores_cover_alias
            && self.limited == o.limited
            && self.takedown == o.takedown
            && self.takedown_rule == o.takedown_rule
            && self.bloodthirsty_rule == o.bloodthirsty_rule
            && self.extra_attack_q == o.extra_attack_q
            && self.rules == o.rules
    }
}

/// A rule the port knows it does not implement, with the reason.
#[derive(Debug, Clone, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct Unimplemented {
    pub rule: String,
    pub why: String,
}

/// `SoloController.INFILTRATE_MIN_ENEMY_DIST_M` (solo_controller.gd:9607) read
/// back into INCHES the way the table's own fallback expression reads it
/// (`:9620`, `INFILTRATE_MIN_ENEMY_DIST_M / INCHES_TO_METERS`) — deliberately
/// NOT the literal `3.0`. `0.0762 / 0.0254` is `3.0000000000000004`, and only
/// that value multiplies back to exactly `0.0762` m; a hard-coded `3.0` lands
/// on `0.07619999999999999` m, one ULP short of the ring the table measures.
/// The registry (`min_enemy_dist_in: 3.0` in every shipped entry) hands back
/// the exact `3.0` instead, so the two readings are one ULP apart BY DESIGN
/// and the tests below tell them apart.
pub const INFILTRATE_MIN_ENEMY_DIST_IN: f64 = 0.0762 / 0.0254;
/// `SoloController.REPEL_AMBUSHERS_DIST_IN` (solo_controller.gd:9723) — the
/// book's Repel Ambushers gap: enemy Ambush units keep 12" from this model's unit.
/// An inch literal on the table too, so no such seam here.
pub const REPEL_AMBUSHERS_DIST_IN: f64 = 12.0;
/// `SoloController.COORDINATE_RANGE_IN` (solo_controller.gd:784) — the reach
/// the hand-off falls back to when the registry entry carries no `range_in`.
/// Both shipped entries do carry it (12.0), so this is the fallback only, the
/// table's own `coordinate_range_of` shape.
pub const COORDINATE_RANGE_IN: f64 = 12.0;

/// What the "Indirect" stamp of `UnitStatic::build_for` gives a weapon: the entry's `ignores_los` switched off, and the
/// rules-3.6 `los_needs_hold` / `cover_needs_hold`. The default is the shipped entry's answer.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct IndirectStamp {
    pub los_waiver_off: bool,
    pub los_needs_hold: bool,
    pub cover_needs_hold: bool,
}

impl IndirectStamp {
    /// `shoot` as native Indirect weapons of the unit: a weapon already Indirect keeps its own stamp.
    pub fn indirect_copies(self, shoot: &[ShootProfile]) -> Vec<ShootProfile> {
        shoot.iter().cloned().map(|mut p| {
            if !p.indirect {
                p.indirect = true;
                p.indirect_ignores_los = Some(!self.los_waiver_off);
                p.indirect_los_needs_hold = self.los_needs_hold;
                p.indirect_cover_needs_hold = self.cover_needs_hold;
            }
            p
        }).collect()
    }
}

/// The immutable per-unit closure of `resolve`/`reply_threat`.
#[derive(Debug, Clone, Default)]
pub struct UnitStatic {
    pub ctx: Ctx,
    /// `Profile.name` — `GameUnit.get_name()`, which is what `_solo_tray_roll`
    /// signs every die with (main.gd:3199-3200, :6448).
    pub name: String,
    /// Parsed canonical game-system tag from `rules::book(&p.game_system).system` (`""` on default literals).
    pub system: &'static str,
    /// What uses up a rule this unit is lent once (`lent`); None below `EPOCH_199_MARK_GRANTS`, where any attack does.
    pub lent_uses: Option<Rc<std::collections::BTreeMap<String, crate::lent::LentUse>>>,
    /// Rules 3.6 (`EPOCH_73_V36`) — the book name of the Brace this unit carries ("Brace", "Brace in Melee");
    /// the charge's rules-must-log line names it. "" = no Brace.
    pub brace_rule: String,
    /// `EPOCH_75_TABLE_FIXES` (table #2642) — `(X, carriers)` per melee weapon carrying `Parry(X)`:
    /// a Parry WEAPON brings X dice per model that carries it (`count`, capped at the living models),
    /// not per model of the unit. Empty below 75 and when the unit rule supplies Parry (every model).
    pub parry_weapons: Vec<(i64, i64)>,
    /// The names of the unit's Brace weapons; empty when the Brace is a rule of the whole unit (`sim::brace_in_rows`).
    pub brace_weapons: Vec<String>,
    /// Merged + stamped RANGED profiles, unfiltered (range > 0, any distance).
    pub shoot: Vec<ShootProfile>,
    /// Merged + stamped MELEE profiles (range 0) — `AiShooting.melee_profiles`
    /// and `sim::melee_profiles_of` both use the range-0 set.
    pub melee: Vec<ShootProfile>,
    /// NML-002 Strafing — `AiShooting.strafing_profiles` ai_shooting.gd:30-39:
    /// the unit's Strafing weapon profiles, UNMERGED, fired ONLY through the
    /// move-through trigger (`sim::tray_strafing`). The normal volley never
    /// sees them: `profiles_in_range`'s Strafing filter (ai_shooting.gd:20-21)
    /// IS `weapon_only` (Strafing: this weapon fires only this way).
    pub strafe_shoot: Vec<ShootProfile>,
    /// The stamp a weapon of this unit would carry if it had Indirect (the system's "Indirect" entry), for Ancestral
    /// Guidance's granted Indirect (`EPOCH_170_MARKED_TARGET_SPELLS`).
    pub indirect_stamp: IndirectStamp,
    /// WAVE 3 — the Fortified family's own registry names as carried (unit.rs
    /// ::fortified_alias_of, gated `EPOCH_6_TABLE_RULES`), for the
    /// rules-must-log line the volley/melee orchestrators push. "" = none.
    pub fortified_alias_name: String,
    pub fortified_boost_name: String,
    /// The Banner-family source the table's morale line names (`SoloController.morale_bonus_named_of`'s `name`:
    /// "Banner", an alias such as "Hold the Line", or "<rest> + Bravery Aura"). "" (an unbuilt static) reads as "Banner".
    pub morale_family: String,
    pub model_count: i64,
    pub wounds_max: Vec<i64>,
    pub quality: i64,
    /// The unit's Army Forge points cost (`Profile.cost`, state.rs) — the army
    /// list's own number, upgrades included. Read by the `strength_by_points`
    /// eval arm (score.rs) to weight a unit's presence by its price instead of
    /// its raw wounds. `0` on every pre-knob corpus, so the default eval is
    /// byte-identical.
    pub cost: i64,
    pub fearless: bool,
    /// The host/hero's own rule, before the joined-unit all-models gate.
    pub fearless_own: bool,
    /// `Profile.base_radius` — the S5 arrival machinery reads it off the
    /// STATICS (`arrive_unit`'s explicit template parameter), so a copy mints
    /// with the template's footprint, not the carrier's.
    pub base_radius: f64,
    pub is_caster: bool,
    pub spells: Vec<Spell>,
    /// `GameUnit.has_special_rule("Caster Group")` — the round-start refill
    /// resets such a unit to its BEARER COUNT instead of accumulating
    /// (ai_planner.gd:487-492 via game_unit.gd:426-434).
    pub caster_group: bool,
    /// `GameUnit.casts_per_round`, which `GameUnit._ready` sets from
    /// `get_caster_value()` (game_unit.gd:420) — the profile's `caster_value`
    /// IS that number.
    pub casts_per_round: i64,
    /// `caster_tokens::lends_value`, from `EPOCH_199_MARK_GRANTS`.
    pub lends_per_round: i64,
    /// Wave 4 follow-up (port-spell-accumulator) — the unit carries the
    /// battery rule (another friendly caster within 12" may spend this model's accumulator
    /// tokens), read BY
    /// NAME behind the frozen `EPOCH_7_TABLE_RULES`. The static half of the
    /// read only: the banking itself is `casts_per_round` (the loader maps
    /// `Spell Accumulator(X)` onto `caster_value` exactly like the table's
    /// `get_caster_value`, game_unit.gd:415-425) and the lending leg is
    /// sim.rs's cast sub-phase. A battery is NEVER `is_caster` (the table's
    /// own comment: "is_caster() stays false", game_unit.gd:417).
    pub spell_accumulator: bool,
    /// Spell Conduit (design #824 §4 PR 2) — a friendly cast ORIGIN, read
    /// BY NAME behind the frozen `EPOCH_7_TABLE_RULES`; the walk is sim.rs's
    /// cast sub-phase. Params off the rule entry — the keys PR 1's twin
    /// reads (`sim::cast_origins`). A conduit is never a caster.
    pub spell_conduit: bool,
    pub spell_conduit_reach_in: f64,
    pub spell_conduit_casting_mod: i64,
    pub spell_conduit_needs_steady: bool,
    /// Rules 3.6 (`EPOCH_73_V36`) — a WEAPON-borne "Spell Amplifier": +1 to
    /// the bearer's OWN casting rolls (4+ -> 3+). Read off the profile's
    /// weapon rule lists, never `special_rules`; 0 below the gate.
    pub spell_amplifier_casting_mod: i64,
    /// `RulesRegistry.unit_rule_active(gu, "Battleborn" | "Steadfast")`
    /// (rules_registry.gd:136-142) — the two rules that clear Shaken for free at
    /// a round start (ai_planner.gd:493-495). Static per unit, so the registry
    /// is read here once instead of per imagined round.
    pub battleborn_active: bool,
    pub steadfast_active: bool,
    /// Battleborn family wave 3 (rules-wave3-battleborn) — the LOWEST
    /// `recover_target` off the unit's die-roll recover aliases ("Honor Code",
    /// "Vale Oath", "Vale Oath Boost", "Unmovable" — main.gd
    /// `:_solo_round_start_recovery_rule`'s generic Battleborn-primitive alias
    /// layer, rolled by `:_solo_battleborn_recovery`), the plain "Steadfast"
    /// entry from the FROZEN `EPOCH_40_STEADFAST_ROLL` (sweep H row
    /// Steadfast) and the plain "Battleborn" entry itself from the FROZEN
    /// `EPOCH_43_BATTLEBORN_ROLL` (sweep E row Battleborn). 0 = the unit
    /// rolls no recovery die at a round start. Static per unit, so the
    /// registry answers once here and the round-start leg reads the number
    /// only.
    pub battleborn_recover_target: u32,
    /// Rule name behind `battleborn_recover_target` when a named alias (Brute Courage,
    /// `acts::EPOCH_195_V361_UNREAD_UNIT_RULES`) owns the roll; empty keeps `"Battleborn recovery"`.
    pub battleborn_recover_rule: &'static str,
    /// Sweep H row Steadfast — the round-start Shaken clear for a Steadfast
    /// unit stays FREE only below the FROZEN `EPOCH_40_STEADFAST_ROLL`; from
    /// 40 the unit rolls the recovery die instead (`battleborn_recovery_roll`
    /// off `battleborn_recover_target`'s Steadfast alias arm, the same seeded
    /// stream the table's `_solo_tray_roll` draws). Below 40 the flag reads
    /// false and every recorded corpus replays its free clear byte-exact.
    pub steadfast_recovery_rolls: bool,
    /// Sweep E row Battleborn — the round-start Shaken clear for a plain
    /// "Battleborn" unit stays FREE only below the FROZEN
    /// `EPOCH_43_BATTLEBORN_ROLL`; from 43 the unit rolls the recovery die
    /// instead (`battleborn_recovery_roll` off `battleborn_recover_target`'s
    /// plain-name arm, the same seeded stream the table's `_solo_tray_roll`
    /// draws). Below 43 the flag reads false and every recorded corpus
    /// replays its free clear byte-exact.
    pub battleborn_recovery_rolls: bool,
    /// `RulesRegistry.unit_rule_active(gu, "Mend")` main.gd:5236 — the heal
    /// primitive's registry gate; the import folds item-granted rules into
    /// `special_rules` (opr_api_client.gd:261-263), so a Paternal Bond item
    /// counts here exactly as it does on the table.
    pub mend_active: bool,
    /// `RulesRegistry.unit_rule_active(gu, "Breath Attack")` main.gd:5279 — the
    /// breath-weapon primitive's registry gate, block B3's `mend_active`
    /// precedent.
    pub breath_attack_active: bool,
    /// The Storm Attack family's carried bursts (wave 3, `storm_of`): one
    /// entry per "Storm of X" the unit bears, params off its own registry
    /// entry, empty below `EPOCH_6_TABLE_RULES`.
    pub storm: Vec<StormSpec>,
    /// The Reanimation read (epoch 7) — the activation-trigger roll; `None`
    /// below `rules_epoch` 7. See `reanimation_of`.
    pub reanimation: Option<ReanimationSpec>,
    /// The Crossing Attack read (epoch 7) — the table's post-move
    /// pre-attack roll (`sim::tray_crossing_attack`), `None` below
    /// `rules_epoch` 7. See `crossing_attack_of`.
    pub crossing_attack: Option<CrossingAttackSpec>,
    /// The Surprise Attack read (wave-5, epoch 7) — the first-activation
    /// burst (`surprise_attack_of`); the alias arm rides `infiltrate_min_…`.
    pub surprise_attack: Option<SurpriseAttackSpec>,
    /// The Speed Feat read (epoch 7) — the once-per-game move bonus for the
    /// move seam (sim.rs), the latch living in `State.feats_used`, never
    /// in statics. `None` below `rules_epoch` 7. See `speed_feat_of`.
    pub speed_feat: Option<SpeedFeatSpec>,
    /// The forces_hold menu gate's own switch — the carried Immobile/
    /// Artillery entry's `hold_only` (dead-parameter recount 2026-09-15).
    /// `None` = no carried name with an entry (or below
    /// `EPOCH_6_TABLE_RULES`): the menu keeps the gate, the recorded
    /// constant. Read only by `menu::candidates_tuned` — never recorded.
    pub hold_only: Option<bool>,
    /// Army books 3.6.1 (`shroud_unmoved`): the melee shrouding (the charge-band cut) holds only while the unit has not
    /// activated and moved this round (`gate::melee_shroud_charge_in`).
    pub melee_shroud_unmoved: bool,
    /// Ordered book answers without and with a Darkborn majority. Only carriers need these.
    pub darkborn: Option<Box<[DarkbornShroud; 2]>>,
    /// Core rules 3.6.1 Immobile ("may not move or be moved"; `"unmovable": true` on its `next` row): Mind Control and a
    /// push never move this unit.
    pub unmovable: bool,
    /// The `rules_epoch` this static was built under — carried for the
    /// readers that get no epoch of their own (`menu::holds_only`). 0 (the
    /// `Default`) is a hand-built static: every gate keeps its oldest leg.
    pub rules_epoch: u32,
    /// FEAT PR 3 — the two aof latch feats' windows, read BY NAME off the
    /// registry (the design's `hit_bonus: 1, all_attacks: true` /
    /// `ap_bonus: 1, condition: any_attack`, both `uses_per_game: 1` —
    /// the param the table's own resolver never reads). Zeros below
    /// `rules_epoch` 7. See `feat_latch_stamps`.
    pub precision_feat_hit: i64,
    pub piercing_feat_ap: i64,
    /// The Reckless Piercing read (epoch 7) — the round AP stamp family
    /// (`reckless_piercing_of`); empty below `rules_epoch` 7.
    pub reckless_piercing: Vec<RecklessPiercingSpec>,
    /// The Fatigue Debuff read (epoch 7) — the one "Mind Control" entry this
    /// core carries (`fatigue_debuff_of`); empty below `rules_epoch` 7.
    pub fatigue_debuff: Vec<FatigueDebuffSpec>,
    /// The Grounded Speed read (epoch 7) — the per-activation conditional
    /// band (`grounded_speed_of`); None below `rules_epoch` 7.
    pub grounded_speed: Option<GroundedSpeedSpec>,
    /// The Mind Control read (epoch 7) — the displacement arm of the same
    /// pre-attack slot (`mind_control_of`); empty below `rules_epoch` 7.
    pub mind_control: Vec<MindControlSpec>,
    /// The Retreating Strike read (epoch 7) — the Ravage-alias post-melee
    /// strike (`retreating_strikes_of`); empty below `rules_epoch` 7.
    pub retreating_strikes: Vec<RetreatingStrikeSpec>,
    /// The Extended Buff Range carrier stamp (epoch 7) — `ebr_of`; None below
    /// `rules_epoch` 7. Both relay ends answer through this flag.
    pub ebr: Option<EbrStamp>,
    /// The Teleport/Ethereal read (epoch 8) — `teleport_of`; None below 8.
    pub teleport: Option<TeleportSpec>,
    /// `GameUnit.is_hero()` game_unit.gd:274-275 — "Hero" or "Unique Hero" in the rule list.
    /// Mend's patient tiebreak prefers heroes (main.gd:5361).
    pub is_hero: bool,
    /// NML-1152 B14 step 1 (Bounding): `unit_rule_active(gu, "Bounding")`'s own
    /// named-rule gate, `Some(place_d3_plus)` when active — census evidence
    /// that this core reads the registry's `place_d3_plus` param (see
    /// `rule_universe_census.py` CONSUMED_PARAM_KEYS). The DATA-alias family
    /// (Wolfborn, Rapid Blink, …) stays table-only: only the RECORDED
    /// `Action::traced` draw (`sim::bounding_bonus_in`) ports its value; this
    /// stamp is the named rule's own evidence, not a simulation input.
    pub bounding: Option<f64>,
    /// Wave 4 (`rules-wave4-boostbases2`) — "Wave-Step Boost"'s own placement
    /// DICE COUNT (`place_die: "2d3"` -> 2), stamped behind the FROZEN
    /// `EPOCH_7_TABLE_RULES`; 0 = no Boost (the base entry's single die).
    /// Same evidence-only standing as `bounding` above and as the move-band
    /// family's `move_rule_mods`: the placement reaches this core precomputed
    /// through the RECORDED `bounding_d3` faces, so this is the core's own
    /// per-entry read, not a simulation input — see `bounding_boost_dice_of`.
    pub bounding_dice: i64,
    /// EPOCH_26_PLACE_D3 — the activation placement's own read: the family
    /// member the table's band pass picks (solo_controller.gd:1660-1687 — the
    /// named `Bounding` rule first, else the primitive's DATA-alias family
    /// scanned in rule order, longest reach `dice*2 + plus` wins). None below
    /// the gate. UNLIKE `bounding` / `bounding_dice` above this IS a
    /// simulation input: in a FRESH core sim (no recorded `bounding_d3`
    /// trace) the core rolls the dice itself and performs the placement
    /// before the move; a RECORDED act replays the table's band model
    /// byte-exact and never hops. From EPOCH_73_V36 every carrier of this
    /// primitive spends the roll as a move instead (`sim::bounding_move_in`).
    pub bounding_place: Option<PlaceSpec>,
    /// `EPOCH_198_GRANT_SCOPE` (198): end-of-activation Bounding move (`Dash`, `timing: "end_of_activation"`).
    pub dash_place: Option<PlaceSpec>,
    /// The Quick/Fast move-band family — the named carriers' own registry
    /// params, summed the way BOTH band passes stack them (per rule NAME:
    /// `movement_range_controller.gd:164-188`'s `counted` dict,
    /// `list_to_profile.py::_move_bands`'s twin). `Some` only when a carrier
    /// is active AND the registry's epoch has reached `CURRENT_RULES_EPOCH`
    /// (`rule_on(rules_epoch, CURRENT_RULES_EPOCH)`); a pre-port header
    /// reads `None`.
    ///
    /// Census/evidence-only on this core (the accepted `bounding` shape, PR
    /// #653): the effect reaches it precomputed — the two band passes fold
    /// these same params into the profile `move_bands` this core consumes as
    /// `state.bands` — so a live re-fold at the move seam would double-count
    /// a recorded band; this stamp is the core's own per-entry read, never a
    /// simulation input. The wave-3 arm (`EPOCH_6_TABLE_RULES`,
    /// rules-wave3-fastband) stamps Highborn Boost/Scurry Boost BY NAME and
    /// reads their `upgrades` base rule — a statics-time condition ("If this
    /// model has Highborn/Scurry"); on every real book carrier the base
    /// rides along, so the stamp and the band passes' flat fold agree.
    /// Speed Feat (`uses_per_game`) and Grounded Speed (`terrain_within_in`,
    /// a per-activation majority-of-models read) stay OUT: no statics-time
    /// answer, and stamping them flat would claim coverage the core does
    /// not have (#489's over-credit shape).
    pub move_rule_mods: Option<Bands>,
    /// The SOLO move-grant family's own registry params — see
    /// `SoloMoveGrantMods`. `None` below `EPOCH_19_MOVE_GRANTS_FOLD`.
    pub solo_move_grant_mods: Option<SoloMoveGrantMods>,
    /// Versatile Reach (solo_controller.gd:1787-1789) — `Some(charge_bonus_in)`
    /// when the unit carries the rule, i.e. the CHARGE half of the per-activation
    /// "pick one". The `range_bonus_in` half rides `royal_legion_range_in` and every
    /// ranged weapon's `reach_bonus_in` from `EPOCH_199_MARK_GRANTS`.
    /// "Versatile Reach Aura" is an UNMAPPED-registered name (primitive null, so
    /// `unit_rule_active` is false for it by construction, rules.rs:213-218); the
    /// import expands it to the base rule on the bearer AND its attached heroes
    /// (opr_army_manager.gd:2106-2140, "This model and its unit get Versatile
    /// Reach", tutorial_board.nml:5423), so the raw-name arm is what makes this
    /// core independent of that expander rather than a second effect.
    pub versatile_reach_charge_in: Option<f64>,
    /// The charger's own book value for an enemy's attackers-side Rapid
    /// Charge Mark. The table looks up `Rapid Charge.rush_mod` in the
    /// CHARGER's faction; this stamp avoids registry I/O in each playout.
    pub rapid_charge_grant_in: f64,
    /// The Royal Legion family (wave 3, epoch 6) — the class's two live halves
    /// as the twins ship them: `range_bonus_in` (the
    /// `solo_controller.gd:shooting_range_bonus` /
    /// `list_to_profile.py::_shooting_range_bonus` alias-max) and `charge_mod`
    /// (the move-band pass's flat per-name rush fold — MOVE_PRIMITIVES carries
    /// "Royal Legion"). Census/evidence-only on this core (the accepted
    /// `bounding` shape, PR #653): the charge half reaches the sim precomputed —
    /// the band pass folds these same params into the profile `move_bands`
    /// this core consumes as `state.bands` — so a live re-fold at the move seam
    /// would double-count a recorded band. The Boost entries' `upgrades`
    /// condition is read by nobody on this core — neither twin's band or range
    /// pass reads it either, so the flat fold IS the shipped behaviour (the
    /// `move_rule_mods` precedent). Epoch-gated: `EPOCH_6_TABLE_RULES` — a
    /// record stamped `rules_epoch: 5` (the Gen-3 fleet's own window) predates
    /// wave 3 and reads zeros.
    pub royal_legion_range_in: f64,
    /// G4R4 C-GRANTED-RANGE (`EPOCH_73_V36`): the Royal Legion-family rules a friendly spell of this faction can
    /// hand the unit (`grants_rule`), with their `range_bonus_in` — read live off the grant ledger at the volley.
    pub reach_grants: Vec<(String, f64)>,
    pub royal_legion_charge_in: f64,
    /// `RulesRegistry.unit_rule_active(gu, "Re-Position Artillery")` — the
    /// "Utility Buff" movement primitive's registry gate (block B2).
    pub reposition_artillery_active: bool,
    /// Block B5 — `hit_and_run_move` solo_controller.gd:9657-9713's rule pick,
    /// scoped to this ticket's three named carriers of the "Hit & Run"
    /// primitive: the literal name plus its data aliases "Guerrilla" and
    /// "Harassing" (identical `move_in: 3.0` on every occurrence). The two
    /// half-primitives follow in block C1, below.
    pub hit_and_run_active: bool,
    /// Block C1 — `hit_and_run_move`'s half pick solo_controller.gd:9667: the
    /// Shooter half fires ONLY on its own trigger (`after_shoot`, the caller's
    /// shoot leg) and only on an EXACT name match (`AiEv.has_exact_rule`),
    /// never through the "Hit & Run" alias loop (:9669-9681). Every registry
    /// occurrence carries `move_in: 3.0`, so `HIT_AND_RUN_MOVE_IN` stays exact.
    pub hit_and_run_shooter_active: bool,
    /// Block C1 — the mirror half of solo_controller.gd:9667: the Fighter half
    /// fires only on the melee leg (`after_shoot == false`), exact name only.
    pub hit_and_run_fighter_active: bool,
    /// Wave 4 (`rules-wave4-boostbases`) — the two "Hit & Run" Boost
    /// spellings ("Guerrilla Boost", "Harassing Boost", the entry's own
    /// `move_in: 6`) stamp the carrier's own post-attack band here, behind
    /// the FROZEN `EPOCH_6_TABLE_RULES`; 0.0 = the shared base 3" const.
    /// The fire gate itself still runs on `hit_and_run_active` (the base
    /// family flag), which is what enforces the printed "If most models …
    /// have Guerrilla/Harassing" coupling.
    pub hit_and_run_move_in: f32,
    /// The Boost spelling whose band this is — the rules-must-log line's
    /// rule name (sim.rs's "Hit & Run: …" battle-log twin). "" = the base
    /// const (the `fortified_alias_name` precedent).
    pub hit_and_run_rule: String,
    /// Block B11 — `RulesRegistry.unit_rule_active(gu, "Quick Shot")`
    /// solo_controller.gd:1846/:4033 — a carrier's move-and-shoot band becomes
    /// its RUSH distance, so RUSH may also shoot (normally HOLD/ADVANCE only).
    pub quick_shot_active: bool,
    /// Rules 3.6 (SHO-16) — `unit_rule_active(.., "Cumbersome")`: from
    /// `EPOCH_73_V36` on a unit that moved this activation fires no volley.
    pub cumbersome: bool,
    /// Block B8 — `RulesRegistry.unit_rules_of_primitive(gu, "Second Wind")`
    /// (solo_controller.gd:10448/:10477). Only two literal names resolve to
    /// this primitive anywhere in the registry (`assets/solo/rules_mechanics_
    /// {gf,gff}.json`, no `aof` occurrence): "Inquisitorial Agent" (human_
    /// inquisition, the training pool's own carrier) and "Martial Prowess"
    /// (dark_elf_raiders) — both set `uses_per_game: 1, army_cap_fraction: 3`
    /// on every occurrence (verified), so sim.rs stands in a const for both,
    /// the `HIT_AND_RUN_MOVE_IN` precedent.
    pub second_wind_active: bool,
    /// Wave 4 — the "Pass Turn" primitive's only user in the book snapshot:
    /// `SoloController.delayed_action_member_of` (solo_controller.gd:7978).
    /// Name-keyed here, where the table is primitive-keyed: `Delayed Action` is
    /// measurably the sole Pass Turn entry in gf and aof, and the rulebook's
    /// second user (Combat Hesitation, GF Advanced p.41) is not shipped — it
    /// costs one `||` on the day it is, the `second_wind_active` precedent.
    /// By NAME on the unit's rules or item grants, as `unit_carries_rule` reads it: the registry lists the rule for a
    /// few factions only, and the table's carrier test never asks it (read by `pass_turn` alone).
    pub delayed_action_active: bool,
    /// Wave 4 — the reach of `Coordinate`'s hand-off in inches, off the
    /// registry entry (`SoloController.coordinate_range_of`,
    /// solo_controller.gd:803-806, `params.range_in`, 12" in both shipped
    /// books). `0.0` means "not a carrier" — one field instead of a bool
    /// beside a range, because a carrier without a reach cannot hand off
    /// anything.
    pub coordinate_range_in: f64,
    /// Wave 4 follow-up — `RulesRegistry.unit_rule_active(gu, "Vengeance")`
    /// (main.gd:5891): the carrier flag `sim::vengeance_on_kill` counts the
    /// dead unit's START size from. Read at build time like every
    /// `unit_rule_active` stamp, so the kill seam needs no registry of its own.
    pub vengeance_active: bool,
    /// Rules 3.6 (`EPOCH_73_V36`, row MEL-IPS) — carries "Infiltrating Precision Strike": its melee strikes
    /// hit one better in the round it arrived (`sim::strike_phase` reads `ambush_arrived_round`). The name
    /// also rides the Infiltrate ring above. False below epoch 73 and for every non-carrier.
    pub infiltrating_precision_strike: bool,
    /// Ambush family (rules-wave2-ambush) — three registry names that ride
    /// the "Ambush" primitive, each read at its OWN literal with the entry's
    /// own params (`ambush_family_of`). Every field is its zero-value when the
    /// unit carries no such name or the record predates `rules_epoch` 4.
    pub ambush_family: AmbushFamily,
    /// Wave 4 — the S5 withdraw-and-recreate rule's two read params. Default
    /// (`within_in == 0.0`) below `EPOCH_7_TABLE_RULES` and for every
    /// non-carrier.
    pub reinforcement: Reinforcement,
    /// Wave 4 — the S5 summon's two read params (`spawn_of`). Default
    /// (`place_in == 0.0`) below `EPOCH_7_TABLE_RULES` and for every
    /// non-carrier.
    pub spawn: Spawn,
    /// "Re-Deployment" (the deployment-phase redeploy: gf 13 + aof 2 carrier
    /// factions): the entry's own `max_units` param, stamped per carrier.
    /// The table reads it at `solo_controller.gd:9642` with fallback 2
    /// (`RulesRegistry.unit_param(gu, "Re-Deployment", "max_units", 2)`).
    /// 0 = unread. The re-place CHOICE itself stays table-side — an optional
    /// player choice needs a core seam AND a policy this stamp deliberately
    /// does not invent, the sibling "Ambush Re-Deployment" withdraw beat's
    /// recorded decision (this struct's `re_reserve` doc, below `unit.rs`
    /// `AmbushFamily`). The census's old core_note for the name cited
    /// `deployment.rs:2382`, which is the Ambush VARIANT's doc — the plain
    /// name had no core presence at all before this read.
    pub re_deployment_max_units: i64,
    /// Block B2b — every "Utility Buff" entry this unit carries, params and
    /// all, in the table's own loop order (`utility_buffs_of`).
    pub utility_buffs: Vec<UtilityBuff>,
    /// Block B7 — every "Growth Markers" entry this unit carries whose params
    /// this port consumes (`growth_of`); the live marker count itself lives on
    /// `State.growth_markers`, not here.
    pub growth: Vec<GrowthRule>,
    /// Wave 3 — every "Piercing Tag" family entry this unit carries, each at
    /// its OWN literal (`piercing_tags_of`), empty below `rules_epoch` 6. The
    /// live pool and used-flag live on `State.piercing_tag_markers` /
    /// `State.piercing_tag_used`, not here.
    pub piercing_tags: Vec<PiercingTagEntry>,
    /// Rules this unit carries that the port does NOT model — reported by name
    /// with a node count instead of being silently skipped.
    pub unimplemented: Vec<Unimplemented>,
}

pub struct AuraSource {
    pub aura: String,
    pub picks: Vec<String>,
    pub members: Vec<(bool, Vec<String>)>,
}

/// AoFS 3.6.1 Beastmen, Piercing Charge Aura. Project the live table without
/// mutating imported rules. Keep indices so unmarked table values stay intact.
pub fn live_aura_rules(
    target: &str, granted: &[String], rules: &[String], sources: impl IntoIterator<Item = AuraSource>,
) -> (Vec<String>, Vec<usize>) {
    let mut lost = Vec::new();
    for source in sources {
        if !source.picks.iter().any(|id| id == target)
            || source.members.iter().any(|(alive, names)| *alive && names.contains(&source.aura))
        {
            continue;
        }
        let base = source.aura.strip_suffix(" Aura").unwrap_or(&source.aura);
        let mark = format!("{base}{}", crate::rules::AURA_GRANT_MARK);
        if granted.contains(&mark) && !lost.contains(&mark) {
            lost.push(mark);
        }
    }
    let keep = (0..rules.len()).filter(|&i| !lost.contains(&rules[i])).collect();
    (lost, keep)
}

/// GF: Firefight / AoF: Skirmish 3.6.1 picking auras ("If this model is killed, picked models that are deployed lose the
/// rule"), the table's twin of `rules::drop_fallen_aura_grants_at`: once no living member of the chain carries the aura,
/// the picks (key, printed name, off the table) that keep the grant (`rules::aura_pick_keeps`), with one battle-log line
/// each. `None` while a living member carries it, and always below 194, so the table records nothing there.
pub fn fallen_aura_keeps(rules_epoch: u32, source: &AuraSource, rows: &[(String, String, bool)]) -> Option<(Vec<String>, Vec<String>)> {
    if !crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_194_AURA_RESERVE_PICKS_KEEP)
        || source.members.iter().any(|(alive, names)| *alive && names.contains(&source.aura))
    {
        return None;
    }
    let base = source.aura.strip_suffix(" Aura").unwrap_or(&source.aura);
    let keep: Vec<_> = rows.iter().filter(|(_, _, off)| crate::rules::aura_pick_keeps(rules_epoch, !*off)).collect();
    Some((keep.iter().map(|r| r.0.clone()).collect(), keep.iter().map(|r| crate::rules::aura_kept_line(&r.1, base)).collect()))
}

/// Ordered recipients, the writes still needed, and any drop-cap log lines for one skirmish aura.
pub struct BattleAuraPicks {
    pub picks: Vec<String>,
    pub grant: String,
    pub add: Vec<String>,
    pub log: Vec<String>,
}

/// AoFS 3.6.1, Beastmen, Piercing Charge Aura and siblings: up to two friends
/// before battle. Keep the first two owner picks (logging any dropped extras),
/// filling vacancies by the same nearest/key convention as command picks.
/// Reloading never stacks a grant.
pub fn battle_aura_picks(
    bearer: &str, aura: &str, mut picks: Vec<String>, player: i64, at: [f64; 2],
    rows: &[(String, i64, bool, [f64; 2])], has: impl Fn(&str, &str) -> bool,
) -> BattleAuraPicks {
    let base = aura.strip_suffix(" Aura").unwrap_or(aura);
    let mut log = Vec::new();
    if picks.len() > 2 {
        for dropped in picks.drain(2..) {
            log.push(format!("{base}: {aura} dropped extra pick {dropped} (max 2)"));
        }
    }
    let slots = 2usize.saturating_sub(picks.len());
    if slots > 0 {
        let rest: Vec<_> = rows.iter().filter(|o| o.0 != bearer && !picks.contains(&o.0)).cloned().collect();
        picks.extend(crate::rules::default_command_picks_of(player, at, &rest).into_iter().take(slots));
    }
    let grant = format!("{base}{}", crate::rules::AURA_GRANT_MARK);
    let mut add = Vec::new();
    for key in &picks {
        if !add.contains(key) && !has(key, &grant) {
            add.push(key.clone());
        }
    }
    BattleAuraPicks { picks, grant, add, log }
}

/// `AiShooting._has_rule` ai_shooting.gd:222-226 — exact rule name or its
/// parametrised form (`GameUnit.rule_name_matches`), never a bare prefix
/// ("Shred in Melee", "Surge Mark", "Rending in Melee Aura" are not plain
/// Shred / Surge / Rending).
fn weapon_has(w: &Weapon, rule: &str) -> bool {
    rules_have(&w.rules, rule)
}

/// NML-002 Strafing: the weapon attacks only through the move-through trigger.
/// "Crossing Strike" is its 3.6 name; both names stay until the old one is dropped.
fn weapon_strafes(w: &Weapon) -> bool {
    weapon_has(w, "Strafing") || weapon_has(w, "Crossing Strike")
}

/// The name a move-through attack logs under: the 3.6 name when one of the firing
/// weapons carries it, else the 3.5 name (`AiShooting.strafing_rule_name`).
pub(crate) fn strafing_rule_name<'a>(profiles: impl IntoIterator<Item = &'a ShootProfile>) -> &'static str {
    let crossing = profiles.into_iter().any(|p| p.rules.iter().any(|r| rule_name_matches(r, "Crossing Strike")));
    if crossing { "Crossing Strike" } else { "Strafing" }
}

/// `AiShooting._rating_of` ai_shooting.gd:176-182 — no max(0) here, unlike the
/// unit-level `AiEv.unit_rating`.
fn weapon_rating(w: &Weapon, rule_name: &str) -> i64 {
    rules_rating(&w.rules, rule_name)
}

/// `AiShooting._rating_of` for the Godot door: X of a "Name(X)" rule in a weapon rule list, 0 when absent.
pub fn rules_rating(rules: &[String], rule_name: &str) -> i64 {
    let prefix = format!("{rule_name}(");
    for r in rules {
        let s = r.trim();
        if s.starts_with(&prefix) && s.ends_with(')') {
            let inner: String = s[prefix.len()..s.len() - 1].chars().filter(|c| *c != '+').collect();
            return inner.parse::<i64>().unwrap_or(0);
        }
    }
    0
}

/// Build the base weapon fields of `ShootProfile` before stamping the merged profile.
fn base_profile(w: &Weapon, attacks: i64, range_in: i64) -> ShootProfile {
    let ap = weapon_rating(w, "AP");
    ShootProfile {
        name: w.name.clone(),
        attacks,
        count: w.count.max(1),
        range: range_in,
        // Hazardous grants AP(4) — ai_shooting.gd:104-107.
        ap: if weapon_has(w, "Hazardous") { ap.max(4) } else { ap },
        hazardous: weapon_has(w, "Hazardous"),
        deadly: weapon_rating(w, "Deadly"),
        relentless: weapon_has(w, "Relentless"),
        blast: weapon_rating(w, "Blast"),
        reliable: weapon_has(w, "Reliable"),
        strafing: weapon_strafes(w),
        ignores_cover: weapon_has(w, "Ignores Cover"),
        precise: weapon_has(w, "Precise"),
        imprecise: weapon_has(w, "Imprecise"),
        surge: weapon_has(w, "Surge"),
        surge_own: weapon_has(w, "Surge"),
        rending: weapon_has(w, "Rending"),
        // Lacerate is a straight data-alias of Bane — ai_shooting.gd:126-129.
        bane: weapon_has(w, "Bane") || weapon_has(w, "Lacerate"),
        // The weapon's printed Bane/Lacerate is the rule itself, never a §2.3
        // data alias: it keeps the Regeneration bypass at every epoch, which
        // is what the flat `bane` read gave it before #921 split the flags.
        bypass_regen: weapon_has(w, "Bane") || weapon_has(w, "Lacerate"),
        thrust: weapon_has(w, "Thrust"),
        unstoppable: weapon_has(w, "Unstoppable"),
        counter: weapon_has(w, "Counter"),
        destructive: weapon_has(w, "Destructive"),
        shred: weapon_has(w, "Shred"),
        indirect: weapon_has(w, "Indirect"),
        limited: weapon_has(w, "Limited"),
        takedown: weapon_has(w, "Takedown"),
        rules: w.rules.clone(),
        // main.gd's own default ("no boost yet") — see both fields' docs.
        surge_attack_low: 6,
        surge_low: 6,
        // The plain Surge fold's per-six bonus and Bloodthirsty Fighter's
        // per-blocked-1 extra — 1 = the constants both folds hard-coded
        // before the param reads (the folds' `.max(1)` keeps every
        // Default-built profile on the recorded value too).
        bonus_hits_per_six: 1,
        extra_attack_per_enemy_save_one: 1,
        // The base shred window ("no boost") — see `shred_low`'s doc.
        shred_low: 1,
        ..Default::default()
    }
}

/// `AiShooting.merge_identical` ai_shooting.gd:63-77 — Limited and Takedown keep
/// their own line (per-identity bookkeeping); first-appearance order is kept.
fn merge_identical(profiles: Vec<ShootProfile>) -> Vec<ShootProfile> {
    let mut out: Vec<ShootProfile> = Vec::with_capacity(profiles.len());
    for p in profiles {
        if p.limited || p.takedown {
            out.push(p);
            continue;
        }
        match out.iter_mut().position(|t| t.merges_with(&p)) {
            Some(i) => {
                out[i].attacks += p.attacks;
                out[i].count += p.count;
            }
            None => out.push(p),
        }
    }
    out
}

/// The "Unregistered Rules" wave (epoch 6): names that are word-for-word
/// twins of an existing ported primitive under another faction's name. Their
/// registry entries ship with THIS wave, so a record below
/// `EPOCH_6_TABLE_RULES` was recorded against a table that had none of them —
/// every by-primitive walk below must skip them until the record's own epoch
/// reaches 6, exactly the stamping-gap rule `EPOCH_5_TABLE_RULES` fixed for
/// wave 2. Reach Hunt is the only one whose port rides a name-literal list
/// (the move bands); the other three ride by-primitive walks and need this
/// name check to stay invisible below the wave.
fn wave3_alias(name: &str) -> bool {
    matches!(
        name,
        "Violent" | "Vicious" | "Warding" | "Reach Hunt"
    )
}

/// Rules-must-log: each wave-3 arm names its rule on stderr when
/// NML_TRACE_RULES=1. Off by default — the fast core stays silent in gates
/// and rollouts. Same shape as `sim.rs`'s own helper (the S10 arms).
fn trace_rule(arm: &str, rule: &str, detail: &str) {
    if std::env::var("NML_TRACE_RULES").as_deref() == Ok("1") {
        eprintln!("[{arm}] {rule} — {detail}");
    }
}

fn trace_stamp(on: bool, arm: &str, rule: &str, detail: &str) {
    if on {
        crate::sim::trace_rule(arm, rule, detail);
    }
}

/// The melee/shooting gate of a unit-level facet (the entry's `melee_only` / `shooting_only`); `profile_range` 0 means
/// a melee profile. The table asks it through `NmlCore.rules_facet_applies`.
pub fn facet_applies(melee_only: bool, shooting_only: bool, profile_range: i64) -> bool {
    if melee_only && profile_range > 0 {
        return false;
    }
    if shooting_only && profile_range <= 0 {
        return false;
    }
    true
}

/// G4-T2 (`EPOCH_73_V36`, the Hero rule): which member of a joined chain holds its models now - `Some(0)` the host while
/// it has living models, `Some(k)` the k-th joined hero (1-based, `heroes_alive` in attach order) when the host has none
/// left and that hero is the first one alive, `None` when nobody is left. Below the epoch the host, always. The table
/// asks it through `NmlCore.rules_chain_holder`; the core's own lone-hero read (`sim::lone_hero_of`) is this answer.
pub fn chain_holder(host_alive: i64, heroes_alive: impl IntoIterator<Item = i64>, rules_epoch: u32) -> Option<usize> {
    if !crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_73_V36) || host_alive > 0 {
        return Some(0);
    }
    heroes_alive.into_iter().position(|a| a > 0).map(|k| k + 1)
}

/// The member of a joined unit whose printed rules answer for it (GF / AoF Core Rules v3.6.1 p. 2, Hero): from
/// `EPOCH_199_MARK_GRANTS` the one that holds its models (`chain_holder`), 0 = the host before that, in AoF: Regiments and when nobody is left.
pub fn rules_holder(system: &str, host_alive: i64, heroes_alive: impl IntoIterator<Item = i64>, rules_epoch: u32) -> usize {
    if !crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) || system == crate::regiment::REGIMENTS { return 0; }
    chain_holder(host_alive, heroes_alive, rules_epoch).unwrap_or(0)
}

/// The living models of a joined unit: the host's own models plus each attached hero's, the `SoloController.combined_alive`
/// sum (NML-966 "the hero is part of the unit"). The table asks it through `NmlCore.rules_combined_alive`; the resolver's
/// `sim::combined_alive` is this answer over the state's `alive` counts - one rule, one sum.
pub fn combined_alive(host_alive: i64, heroes_alive: impl IntoIterator<Item = i64>) -> i64 {
    host_alive + heroes_alive.into_iter().sum::<i64>()
}

/// The starting size of a joined unit: the host's models plus every joined hero's (`sim::combined_total` reads it over
/// the statics, the table's `SoloController.combined_total` through `NmlCore.rules_combined_total`).
pub fn combined_total(host_models: i64, heroes_models: impl IntoIterator<Item = i64>) -> i64 {
    host_models + heroes_models.into_iter().sum::<i64>()
}

/// The EXACT rule name, rating stripped, no prefix match ("Unpredictable" is not "Unpredictable Fighter"). The table
/// asks it through `NmlCore.rules_has_exact`.
pub fn has_exact_rule(rules: &[String], rule: &str) -> bool {
    rules.iter().any(|r| base_rule_name(r) == rule)
}

/// Whether `rule` is on the host or any hero joined to it (`SoloController._chain_has_special_rule`): the host first,
/// then each attached hero, living or dead - a plain printed-rule read, no item grants and no quantifier.
pub fn table_chain_has_special_rule(host: &TableMember, heroes: &[TableMember], rule: &str) -> bool {
    std::iter::once(host).chain(heroes).any(|m| has_special_rule(&m.p.special_rules, rule))
}

/// GF / AoF Core Rules 3.6.1 p.2 Flying: the route may cross units and terrain - whether a Flying unit's route
/// ignores the other units' spacing zones at `rules_epoch`. The table has read it from `EPOCH_75_TABLE_FIXES`; the
/// core's own route (`mv::step::through_units`) keeps its `EPOCH_94_PARITY_BATCH` gate so older routes replay byte-identical.
pub fn table_flies_through_units(rules: &[String], rules_epoch: u32) -> bool {
    has_special_rule(rules, "Flying") && rule_on(rules_epoch, EPOCH_75_TABLE_FIXES)
}

/// Whether a once-per-game Shot Modifier / Piercing Assault entry is spent at `rules_epoch`: from `EPOCH_73_V36`,
/// an entry with `uses_per_game > 0` whose latch stands (GF / AoF 3.6.1 p.2 Limited: one use per game).
pub fn shot_feat_spent(rules_epoch: u32, uses_per_game: i64, latched: bool) -> bool {
    rule_on(rules_epoch, EPOCH_73_V36) && uses_per_game > 0 && latched
}

/// `AiEv.rule_on_all_models` ai_ev.gd:74-85 — the unit carries the rule AND
/// every ALIVE attached hero carries it too.
fn rule_on_all_models(p: &Profile, rule: &str) -> bool {
    if !has_special_rule(&p.special_rules, rule) {
        return false;
    }
    p.attached_hero_rules
        .iter()
        .all(|hr| has_special_rule(hr, rule))
}

/// `AiEv.most_models_of` — the ONE strict-majority test every "most models"
/// read shares (ruling D-MOST): more than half, so an exact half and an empty
/// unit are both false.
pub(crate) fn most_models_of(with: i64, total: i64) -> bool {
    with * 2 > total
}

/// Row W1.4b-defence (rules 3.6, `EPOCH_73_V36`) — the defence family's "most
/// models" answer read from the LIVING joined unit at use time, not the
/// profile-build count: `Some(true)` when at least one of `rules` holds a
/// strict majority of the living models, `Some(false)` when none does, and
/// `None` below the gate (the static stamp then stays untouched). Every living
/// host model shares the host's rules; each living joined hero is one model
/// however Tough. Pure (no `State`), so the callers can unit-test it directly.
pub(crate) fn defence_family_live(
    host: &Profile,
    host_alive: i64,
    heroes: &[(&Profile, i64)],
    rules: &[&str],
    rules_epoch: u32,
) -> Option<bool> {
    if !rule_on(rules_epoch, EPOCH_73_V36) {
        return None;
    }
    let host_alive = host_alive.max(0);
    let living: Vec<&Profile> = heroes.iter().filter(|h| h.1 > 0).map(|h| h.0).collect();
    let total = host_alive + living.len() as i64;
    let holds = rules.iter().any(|rule| {
        let host_with = if has_special_rule(&host.special_rules, rule) { host_alive } else { 0 };
        let heroes_with =
            living.iter().filter(|p| has_special_rule(&p.special_rules, rule)).count() as i64;
        most_models_of(host_with + heroes_with, total)
    });
    Some(holds)
}

/// `AiEv.rule_on_most_models` — whether MOST living models of the unit carry
/// `rule` (ruling D-MOST): a strict majority, models not wounds, every living
/// joined hero one model however Tough. Rules live per unit, so all
/// `host_alive` host models (`State::alive`) carry `p.special_rules` and each
/// hero in `attached_hero_rules` (the living ones only) its own. `solo` is the
/// unit-of-[1] collapse `AiEv.rule_on_all_models` makes: the picked model's
/// own unit answers alone.
pub(crate) fn rule_on_most_models(p: &Profile, host_alive: i64, rule: &str, solo: bool) -> bool {
    let host_alive = host_alive.max(0);
    let host_with = if has_special_rule(&p.special_rules, rule) { host_alive } else { 0 };
    if solo {
        return host_with > 0;
    }
    let heroes = &p.attached_hero_rules;
    let heroes_with = heroes.iter().filter(|hr| has_special_rule(hr, rule)).count() as i64;
    most_models_of(host_with + heroes_with, host_alive + heroes.len() as i64)
}

/// Rules 3.6 (row W1.4b) — the LIVE quantifier of the Evasive and Dodge
/// stamps. `Some(on)` from `EPOCH_73_V36`; `None` below, so the caller keeps
/// the static stamp byte-identical. The host's living models share the host's
/// rules and every living joined hero is one model, however Tough; a strict
/// majority of the living models carries the rule.
pub(crate) fn evasion_rule_live(
    host: &Profile, host_alive: i64, heroes: &[(&Profile, i64)], rule: &str, rules_epoch: u32,
) -> Option<bool> {
    if !rule_on(rules_epoch, crate::acts::EPOCH_73_V36) {
        return None;
    }
    let host_alive = host_alive.max(0);
    let mut with = if has_special_rule(&host.special_rules, rule) { host_alive } else { 0 };
    let mut total = host_alive;
    for (hero, alive) in heroes {
        if *alive <= 0 {
            continue;
        }
        total += 1;
        if has_special_rule(&hero.special_rules, rule) {
            with += 1;
        }
    }
    Some(most_models_of(with, total))
}

/// Row MOR-02 (D-MOST): the Regeneration family names whose 3.6 text counts most models (their
/// Boosts keep the every-model read). Twin: `AiEv.REGEN_MOST_MODELS`. Read it through `regen_most_models`.
const REGEN_MOST_MODELS: &[&str] = &[
    "Regeneration", "Self-Repair", "Angelic Blessing", "Cursed Undead", "Grounded Protection",
    "Knightborn", "Plaguebound", "Protected", "Protection Feat", "Warding",
    "Resistance", "Spell Resistance", "Enhanced Angelic Blessing",
];

/// The names of `REGEN_MOST_MODELS` in force: the last one, Enhanced Angelic Blessing, joined them at
/// `EPOCH_199_MARK_GRANTS`; a game recorded before keeps the every-model read of it.
pub(crate) fn regen_most_models(rules_epoch: u32) -> &'static [&'static str] {
    let later = usize::from(!rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS));
    &REGEN_MOST_MODELS[..REGEN_MOST_MODELS.len() - later]
}

/// `AiEv.regen_family_on`: most models for the names above from `EPOCH_73_V36`, else every model.
/// Read once at profile build, so the host's living models are its `model_count` (at least one).
pub(crate) fn regen_family_on(p: &Profile, rule: &str, rules_epoch: u32) -> bool {
    if !rule_on(rules_epoch, crate::acts::EPOCH_73_V36) || !regen_most_models(rules_epoch).contains(&rule) {
        return rule_on_all_models(p, rule);
    }
    let on = rule_on_most_models(p, p.model_count.max(1), rule, false);
    if on && !rule_on_all_models(p, rule) {
        trace_rule("regen", rule, &format!(
            "most models of {} carry {rule}: a joined hero without it does not switch it off", p.name));
    }
    on
}

/// Row W1.4b — the LIVE twin of `regen_family_on`: a family name holds while a strict
/// majority of the joined unit's living models carry it (model_count read at USE time, a
/// living hero one model). `Some` folds the members' printed `(target, spell)` MIN and says whether the name Regeneration
/// itself holds the majority (`EPOCH_82_IGNORE_BY_NAME`); `None`
/// below `EPOCH_73_V36` and when no family name has the majority.
pub(crate) fn regen_family_live(
    host: &Profile,
    host_alive: i64,
    host_targets: (i64, i64),
    heroes: &[(&Profile, i64, (i64, i64))],
    rules_epoch: u32,
) -> Option<(i64, i64, bool)> {
    if !rule_on(rules_epoch, crate::acts::EPOCH_73_V36) {
        return None;
    }
    let host_alive = host_alive.max(0);
    let total = host_alive + heroes.iter().map(|(_, alive, _)| (*alive).max(0)).sum::<i64>();
    let fold = |have: i64, cand: i64| if cand > 0 && (have == 0 || cand < have) { cand } else { have };
    let mut best = (0i64, 0i64);
    let mut on = false;
    let mut regen_named = false;
    for name in regen_most_models(rules_epoch) {
        let host_with = if has_special_rule(&host.special_rules, name) { host_alive } else { 0 };
        let hero_with = heroes
            .iter()
            .filter(|(p, alive, _)| *alive > 0 && has_special_rule(&p.special_rules, name))
            .map(|(_, alive, _)| (*alive).max(0))
            .sum::<i64>();
        if !most_models_of(host_with + hero_with, total) {
            continue;
        }
        on = true;
        regen_named = regen_named || *name == "Regeneration";
        if host_with > 0 {
            best = (fold(best.0, host_targets.0), fold(best.1, host_targets.1));
        }
        for (p, alive, targets) in heroes {
            if *alive > 0 && has_special_rule(&p.special_rules, name) {
                best = (fold(best.0, targets.0), fold(best.1, targets.1));
            }
        }
    }
    on.then_some((best.0, best.1, regen_named))
}

/// MOR-05 — the Fortified and Shielded family names whose 3.6 wording says "most models" (the
/// verified P1 list). The Guarded family is MOR-05b.
const MOST_MODELS_DEFENCE: [&str; 6] =
    ["Fortified", "Guardian", "Ossified", "Primeborn", "Warden", "Shielded"];

/// The all-models read of `rule`, except that from `EPOCH_73_V36` the names above need only a
/// strict majority (D-MOST); the host's count is `p.model_count`, taken at profile-build time.
/// Rules-must-log: a rule kept on by the majority names itself on the trace.
fn rule_on_defence_family(p: &Profile, rule: &str, rules_epoch: u32) -> bool {
    if !rule_on(rules_epoch, crate::acts::EPOCH_73_V36) || !MOST_MODELS_DEFENCE.contains(&rule) {
        return rule_on_all_models(p, rule);
    }
    let on = rule_on_most_models(p, p.model_count, rule, false);
    if on && !rule_on_all_models(p, rule) {
        trace_rule("v36-morale", rule, "most models carry it, so a joined hero without it does not switch it off");
    }
    on
}

/// MOR-05b — the Guarded family names whose 3.6 wording says "most models" (the verified list). The
/// core's twin is `AiEv.MOST_MODELS_GUARDED`.
const MOST_MODELS_GUARDED: [&str; 5] =
    ["Guarded", "Versatile Defense", "Sturdy", "Safety Gear", "Tenacious"];

/// The all-models read of `rule`, except that from `EPOCH_73_V36` the names above need only a strict
/// majority (D-MOST); the host's count is `p.model_count`, taken at profile-build time.
/// Rules-must-log: a rule kept on by the majority names itself on the trace.
fn guarded_family_on(p: &Profile, rule: &str, rules_epoch: u32) -> bool {
    if !rule_on(rules_epoch, crate::acts::EPOCH_73_V36) || !MOST_MODELS_GUARDED.contains(&rule) {
        return rule_on_all_models(p, rule);
    }
    let on = rule_on_most_models(p, p.model_count, rule, false);
    if on && !rule_on_all_models(p, rule) {
        trace_rule("v36-morale", rule, "most models carry it, so a joined hero without it does not switch it off");
    }
    on
}

/// The two "Hit & Run" Boost spellings (gf/rebel_guerrillas "Guerrilla Boost",
/// aof|gf dark-elf "Harassing Boost"): the entry's own `move_in` replaces the
/// shared 3" const when the FROZEN `EPOCH_6_TABLE_RULES` gate is on — wave 4
/// (`rules-wave4-boostbases`), read BY NAME, never by iterating the shared
/// primitive (the census's trusted-whole trap, #489). The fire gate itself
/// (`tray_hit_and_run`) still runs on `hit_and_run_active`, which is what
/// enforces the printed base-rule coupling. (0.0, "") = no Boost — the base
/// band.
pub(crate) fn hit_and_run_boost_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> (f32, String) {
    if !rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
        return (0.0, String::new());
    }
    for name in ["Enhanced Guerrilla", "Enhanced Harassing"] {
        if unit_rule_active(reg, p, name) {
            let mv = unit_param_f(reg, p, name, "move_in", 0.0);
            if mv > 0.0 {
                return (mv as f32, name.to_string());
            }
        }
    }
    (0.0, String::new())
}

/// The Stealth-primitive DATA-ALIAS loop in `stealth_alias_of` takes
/// the best (`maxi`) `hit_penalty` among the DEFENDER's Stealth-
/// primitive rules other than the literal "Stealth" name (`n == "Stealth"`
/// skips there too), each still gated by `_solo_rule_on_all_models`. Scans
/// `p.special_rules` only — item-granted rules already reach it through the
/// import's fold (the `mend_active` precedent). `terrain_within_in`
/// (Grounded Stealth / Machine-Fog's cover gate) and `requires_stationary`
/// (Entrenched) were NOT modelled: no per-call "moved this round" state
/// reaches this static layer, and there is no majority-in-cover read at
/// build time either — both stay unimplemented, like the rest of this
/// crate's documented gaps (dice.rs:317-330). D-STEALTH (epoch 60) closed
/// the terrain half: the split walk now also reports the terrain-gated kind
/// (`Ctx::stealth_alias_near_terrain`) and the def builds resolve the
/// per-model read live; `requires_stationary` still is.
/// `EPOCH_96_PARITY_BATCH`: on an equal penalty an Enhanced entry's wider window ("always") beats the base it `upgrades`
/// (Enhanced Changebound over Changebound's "over 9""). Only that pair: an unrelated alias (a terrain-gated Grounded Stealth) never wins the tie.
fn alias_wider_on_tie(pen: i64, best: i64, over_in: f64, best_over_in: f64, upgrades_best: bool, rules_epoch: u32) -> bool {
    upgrades_best && pen == best && pen > 0 && over_in < best_over_in
        && rule_on(rules_epoch, crate::acts::EPOCH_96_PARITY_BATCH)
}

fn stealth_alias_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> (i64, f64, bool, &'static str) {
    stealth_alias_of_excluding(reg, p, "", rules_epoch)
}

/// The same walk with one name stood down — the thin-wrapper shape the
/// signature rule prescribes: "Machine-Fog Boost" (wave 4) REPLACES its base
/// entry's conditional alias leg with an unconditional evasive fold, and the
/// two must never stack. `skip` "" = the plain walk, byte-exact.
fn stealth_alias_of_excluding(
    reg: &mut Registries, p: &Profile, skip: &str, rules_epoch: u32,
) -> (i64, f64, bool, &'static str) {
    let mut best_penalty = 0;
    let mut best_over_in = 0.0;
    let mut best_applies_charged = false;
    let mut best_name: &'static str = "";
    let map = reg.rules_for(&p.game_system);
    for r in &p.special_rules {
        let name = base_rule_name(r);
        if name.is_empty() || name == "Stealth" || name == skip || !rule_on_all_models(p, &name) {
            continue;
        }
        let Some(e) = map.lookup(&p.faction_folder, &name) else {
            continue;
        };
        // FAB-C15: the flipped common "Stealth Buff" entry is a Utility Buff
        // from 73; below the gate the old-data replay leg still folds its
        // alias numbers onto the carrier, so every recorded corpus stays
        // byte-exact. The 3.5.3 faction entries keep their own params.
        let legacy_stealth_buff = name == "Stealth Buff" && !rule_on(rules_epoch, EPOCH_73_V36);
        if e.primitive.as_deref() != Some("Stealth") && !legacy_stealth_buff {
            continue;
        }
        let pen = if legacy_stealth_buff { 1 } else { e.param_i("hit_penalty", 0) };
        let over_in = if legacy_stealth_buff { 9.0 } else { e.param_f("over_in", 0.0) };
        if pen > best_penalty || alias_wider_on_tie(pen, best_penalty, over_in, best_over_in, e.param_s("upgrades") == best_name, rules_epoch) {
            best_penalty = pen;
            best_over_in = over_in;
            best_applies_charged = e.param_b_or("applies_charged", false);
            best_name = crate::rules::intern(&name);
        }
    }
    (best_penalty, best_over_in, best_applies_charged, best_name)
}

/// Rules 3.6 (ruling D-MOST) — the Stealth-family names whose 3.6 text reads "most models";
/// every other alias keeps the all-models read. Empyrean Spirit and Grounded Evasion ride MOR-06;
/// Entrenched joined in row MOR-04 (its 3.6 carrier is MOST models).
const STEALTH_MOST_MODELS: [&str; 7] = [
    "Stealth", "Changebound", "Machine-Fog", "Screened", "Empyrean Spirit", "Grounded Evasion",
    "Entrenched",
];

/// The Stealth-family quantifier: from `EPOCH_73_V36` a listed name holds when
/// most models carry it (`p.model_count` = the host's models when the profile
/// is built), else, and below the gate, only when every model does.
fn stealth_family_on(p: &Profile, rule: &str, rules_epoch: u32) -> bool {
    if rule_on(rules_epoch, crate::acts::EPOCH_73_V36) && STEALTH_MOST_MODELS.contains(&rule) {
        return rule_on_most_models(p, p.model_count, rule, false);
    }
    rule_on_all_models(p, rule)
}

/// Rules 3.6 (row W1.4b) — the LIVE quantifier of the Stealth family.
/// `Some(on)` from `EPOCH_73_V36`; `None` below, so the caller keeps the static
/// stamp byte-identical. A listed name needs a strict majority of the LIVING
/// models (`host_alive` plus every living joined hero, one model however Tough);
/// any other name keeps the all-models read. A dead model carries nothing.
pub(crate) fn stealth_family_live(
    host: &Profile, host_alive: i64, heroes: &[(&Profile, i64)], rule: &str, rules_epoch: u32,
) -> Option<bool> {
    if !rule_on(rules_epoch, crate::acts::EPOCH_73_V36) {
        return None;
    }
    let (with, total) = stealth_live_counts(host, host_alive, heroes, rule);
    if STEALTH_MOST_MODELS.contains(&rule) {
        Some(most_models_of(with, total))
    } else {
        Some(with == total)
    }
}

/// The live carrier tally of `rule` over the joined unit: the host's living
/// models share the host's rules, and every living joined hero is one model.
pub(crate) fn stealth_live_counts(
    host: &Profile, host_alive: i64, heroes: &[(&Profile, i64)], rule: &str,
) -> (i64, i64) {
    let host_alive = host_alive.max(0);
    let mut with = if has_special_rule(&host.special_rules, rule) { host_alive } else { 0 };
    let mut total = host_alive;
    for (hero, alive) in heroes {
        let alive = (*alive).max(0);
        if alive <= 0 {
            continue;
        }
        total += 1;
        if has_special_rule(&hero.special_rules, rule) {
            with += 1;
        }
    }
    (with, total)
}

/// Row MOR-06 (D-MOST) — the names whose 3.6 text counts most models; their
/// Boosts and data aliases keep the all-models read. GD twin: `AiEv.MOST_MODELS_MOR06`.
const MOST_MODELS_MOR06: [&str; 18] = [
    "Steadfast", "Battleborn", "Honor Code", "Vale Oath", "Enhanced Vale Oath", "Unmovable",
    "Evasive", "Melee Evasion", "Melee Shrouding", "Ranged Shrouding",
    "Precision Growth", "Piercing Frenzy", "Regenerative Strength", "Precision Frenzy",
    "Fortified Growth", "Defensive Frenzy", "Piercing Growth", "Defensive Growth",
];

/// Most models for the names above from `EPOCH_73_V36`, else every model; a majority
/// past a plain joined hero names itself on the trace. GD twin: `AiEv.most_models_family_on`.
fn most_models_family_on(p: &Profile, rule: &str, rules_epoch: u32) -> bool {
    if !rule_on(rules_epoch, crate::acts::EPOCH_73_V36) || !MOST_MODELS_MOR06.contains(&rule) {
        return rule_on_all_models(p, rule);
    }
    let on = rule_on_most_models(p, p.model_count.max(1), rule, false);
    if on && !rule_on_all_models(p, rule) {
        trace_rule("v36-most", rule,
            "most models carry it, so a joined hero without it does not switch it off");
    }
    on
}

/// Row W1.4b — the live count for MOR-06 and, from 153, Darkborn.
/// `Some(on)` from the applicable epoch for each family name, `None`
/// for every other name and below the gate, so the caller keeps the static
/// stamp. Same strict-majority read as `evasion_rule_live`.
pub(crate) fn most_models_family_live(
    host: &Profile, host_alive: i64, heroes: &[(&Profile, i64)], rule: &str, rules_epoch: u32,
) -> Option<bool> {
    if !MOST_MODELS_MOR06.contains(&rule) && !darkborn_majority(rule, rules_epoch) {
        return None;
    }
    evasion_rule_live(host, host_alive, heroes, rule, rules_epoch)
}

/// Wave 4 (port-entrenched) — `stealth_alias_of_excluding` SPLIT by
/// `requires_stationary`: true keeps the flagged entries (Entrenched),
/// false only the unconditional ones, below the FROZEN gate never called.
fn stealth_alias_split_walk(
    reg: &mut Registries, p: &Profile, skip: &str, want_stationary: bool, rules_epoch: u32,
) -> (i64, f64, bool, bool, &'static str) {
    let mut best_penalty = 0;
    let mut best_over_in = 0.0;
    let mut best_applies_charged = false;
    let mut best_terrain_gated = false;
    let mut best_name: &'static str = "";
    let map = reg.rules_for(&p.game_system);
    for r in &p.special_rules {
        let name = base_rule_name(r);
        if name.is_empty() || name == "Stealth" || name == skip || !stealth_family_on(p, &name, rules_epoch) {
            continue;
        }
        let Some(e) = map.lookup(&p.faction_folder, &name) else {
            continue;
        };
        let legacy_stealth_buff = name == "Stealth Buff" && !rule_on(rules_epoch, EPOCH_73_V36);
        if e.primitive.as_deref() != Some("Stealth") && !legacy_stealth_buff {
            continue;
        }
        if e.param_b_or("requires_stationary", false) != want_stationary {
            continue;
        }
        let pen = if legacy_stealth_buff { 1 } else { e.param_i("hit_penalty", 0) };
        let over_in = if legacy_stealth_buff { 9.0 } else { e.param_f("over_in", 0.0) };
        if pen > best_penalty || alias_wider_on_tie(pen, best_penalty, over_in, best_over_in, e.param_s("upgrades") == best_name, rules_epoch) {
            best_penalty = pen;
            best_over_in = over_in;
            best_applies_charged = e.param_b_or("applies_charged", false);
            best_terrain_gated = e.param_f("terrain_within_in", 0.0) > 0.0;
            best_name = crate::rules::intern(&name);
        }
    }
    (best_penalty, best_over_in, best_applies_charged, best_terrain_gated, best_name)
}

/// The terrain-conditional Stealth alias's own proximity, in inches —
/// `terrain_within_in` on every Grounded Stealth entry the registries field
/// today (aofs hidden_syndicates, gf/gff machine_cults all carry 1). The
/// split walk returns only the GATE (`terrain_within_in > 0`), so the def
/// builds' per-model read widens the base radius by THIS frozen number; a
/// future entry with a different proximity would need the inches carried
/// past the walk — named follow-up, not a silent guess.
pub(crate) const STEALTH_ALIAS_TERRAIN_WITHIN_IN: f64 = 1.0;

/// `EPOCH_199_MARK_GRANTS`: every Stealth-family rule of the profile, each name once. `skip` and the base an Enhanced form
/// `upgrades` are out: the Enhanced form pays in their place.
fn stamp_hit_rules(c: &mut Ctx, reg: &mut Registries, p: &Profile, skip: &str, rules_epoch: u32) {
    let map = reg.rules_for(&p.game_system);
    let own: Vec<_> = p.special_rules.iter().map(|r| base_rule_name(r))
        .filter(|n| !n.is_empty() && n != "Stealth" && n != skip && stealth_family_on(p, n, rules_epoch))
        .filter_map(|n| map.lookup(&p.faction_folder, &n).filter(|e| e.primitive.as_deref() == Some("Stealth")).map(|e| (n, e)))
        // The majority gate (most models must have <base>): an Enhanced form without it gives nothing.
        .filter(|(n, e)| !n.starts_with("Enhanced ") || rule_on_most_models(p, p.model_count, e.param_s("upgrades"), false))
        .collect();
    for (name, e) in own.iter().filter(|(n, _)| own.iter().all(|(_, o)| o.param_s("upgrades") != n.as_str())) {
        // An Enhanced form is "always" (army books 3.6.1): -1" marks it, so that it holds on a strike-back too.
        let always = if name.starts_with("Enhanced ") { -1.0 } else { 0.0 };
        c.add_hit_rule(HitRule {
            name: crate::rules::intern(name), penalty: e.param_i("hit_penalty", 0), over_in: e.param_f("over_in", always),
            charged: e.param_b_or("applies_charged", false), near: e.param_f("terrain_within_in", 0.0) > 0.0, near_ok: false,
            unmoved: e.param_b("unmoved"), still: e.param_b_or("requires_stationary", false),
        });
    }
}

/// The split's SIBLING fn — the `requires_stationary` members only.
fn stationary_alias_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> (i64, f64, bool, &'static str) {
    let (pen, over, charged, _, name) = stealth_alias_split_walk(reg, p, "", true, rules_epoch);
    (pen, over, charged, name)
}
/// Battleborn family wave 3 (rules-wave3-battleborn) — main.gd
/// `:_solo_round_start_recovery_rule`'s generic Battleborn-primitive alias
/// layer, stamped BY NAME: each die-roll recover alias the unit carries
/// resolves its OWN registry entry and the LOWEST `recover_target` wins
/// ("Vale Oath Boost"'s text recovers on 3+ INSTEAD of only on 4+).
/// 0 = the unit rolls no recovery die at a round start. Gated on
/// `rule_on(rules_epoch, EPOCH_6_TABLE_RULES)` (frozen at 6, never the
/// literal 5 or `CURRENT_RULES_EPOCH`) — an epoch-5 corpus replays the
/// Battleborn/Steadfast free-clear reading byte-exact.
///
/// Sweep H row Steadfast: from the FROZEN `EPOCH_40_STEADFAST_ROLL` the
/// plain "Steadfast" entry joins the die-roll recover aliases — the table's
/// own picker (`_solo_round_start_recovery_rule`'s second arm, main.gd) is
/// what this arm ports — its OWN `recover_target` riding the same
/// lowest-wins merge. Below 40 the list stays the wave-3 four, a Steadfast
/// unit keeps target 0 and the free clear it was recorded with.
///
/// Sweep E row Battleborn: from the FROZEN `EPOCH_43_BATTLEBORN_ROLL` the
/// plain "Battleborn" entry joins them the same way — the table's picker
/// resolves the plain name FIRST (main.gd `_solo_round_start_recovery_rule`'s
/// first arm), so its OWN `recover_target` rides the same lowest-wins merge.
/// Below 43 a Battleborn carrier keeps target 0 and the free clear it was
/// recorded with.
#[cfg(test)]
fn battleborn_recover_target_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> u32 {
    battleborn_recover_of(reg, p, rules_epoch).0
}

fn battleborn_recover_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> (u32, &'static str) {
    if !rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
        return (0, "");
    }
    let carried = |name: &str| {
        if rule_on(rules_epoch, crate::acts::EPOCH_73_V36) && MOST_MODELS_MOR06.contains(&name) {
            return rule_on_most_models(p, p.model_count.max(1), name, false);
        }
        (has_special_rule(&p.special_rules, name) || has_special_rule(&p.item_grants, name))
            && (!rule_on(rules_epoch, crate::acts::EPOCH_73_V36)
                || p.attached_hero_rules.iter().all(|hr| has_special_rule(hr, name)))
    };
    let mut best = 0u32;
    let mut rule: &'static str = "";
    for name in ["Honor Code", "Vale Oath", "Enhanced Vale Oath", "Unmovable"] {
        if !carried(name) {
            continue;
        }
        let target = match reg.rules_for(&p.game_system).lookup(&p.faction_folder, name) {
            Some(e) => e.param_i("recover_target", 0),
            None => 0,
        };
        if target > 0 && (best == 0 || (target as u32) < best) {
            best = target as u32;
        }
    }
    if rule_on(rules_epoch, EPOCH_40_STEADFAST_ROLL) && carried("Steadfast") {
        let target = match reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Steadfast") {
            Some(e) => e.param_i("recover_target", 0),
            None => 0,
        };
        if target > 0 && (best == 0 || (target as u32) < best) {
            best = target as u32;
        }
    }
    // Sweep E row Battleborn: from the FROZEN `EPOCH_43_BATTLEBORN_ROLL` the
    // plain "Battleborn" entry rides the same stamp — the table's picker
    // resolves the plain name FIRST (main.gd
    // `_solo_round_start_recovery_rule`'s first arm), its OWN `recover_target`
    // in the same lowest-wins merge. Below 43 the arm stays closed and a
    // Battleborn carrier keeps target 0.
    if rule_on(rules_epoch, EPOCH_43_BATTLEBORN_ROLL) && carried("Battleborn") {
        let target = match reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Battleborn") {
            Some(e) => e.param_i("recover_target", 0),
            None => 0,
        };
        if target > 0 && (best == 0 || (target as u32) < best) {
            best = target as u32;
        }
    }
    // From epoch 195 (`EPOCH_195_V361_UNREAD_UNIT_RULES`): GF: Firefight Brute Coalitions and AoF: Skirmish
    // Brute Clans carry Brute Courage ("most models", Battleborn primitive, recover_target 4).
    if rule_on(rules_epoch, crate::acts::EPOCH_195_V361_UNREAD_UNIT_RULES)
        && rule_on_most_models(p, p.model_count.max(1), "Brute Courage", false)
    {
        let target = match reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Brute Courage") {
            Some(e) => e.param_i("recover_target", 0),
            None => 0,
        };
        if target > 0 && (best == 0 || (target as u32) < best) {
            best = target as u32;
            rule = "Brute Courage";
        }
    }
    (best, rule)
}

/// The Fortified family's DATA-ALIAS stamp — main.gd:6447-6462's coverage wave
/// (`unit_rules_of_primitive(defender, "Fortified")`, literal name skipped):
/// a Boost entry (`incoming_ap_reduction`, NO `over_in`) is the table's
/// `gate_in <= 0.0` branch — EVERY save batch, every leg; a gated entry
/// ("Guardian"/"Primeborn"/"Warden"/"Ossified") fires only past its own
/// `over_in`, which only the volley can measure. The table applies the FIRST
/// entry whose gate passes and breaks (:6461); below `EPOCH_73_V36` every entry
/// reads 1, so the max here IS that first read — the primal-Boost "uniform
/// printed shape" precedent. From 73 an enhanced form (Enhanced Warden: 2)
/// REPLACES its base's cut through the max, never stacks. Scans own rules AND
/// `item_grants`, each gated by `rule_on_all_models` (TC-023's all-models read).
#[derive(Default)]
struct FortifiedAlias {
    boost_ap: i64,
    boost_name: String,
    alias_ap: i64,
    alias_over_in: f64,
    alias_name: String,
    /// Sweep F row `Fortified Aura` (epoch 55) — the aofs/gff aura entries
    /// ("Fortified Aura", "Guardian Boost Aura") ride the boost arm (their
    /// `over_in` is absent, so 0.0); their OWN knobs, read off the entry.
    aura_expand: bool,
    max_picks: i64,
    lost_if_bearer_killed: bool,
}

/// The aofs/gff aura entry's name — the `Fortified`-primitive entry with the
/// `aura_expand` knobs (aof's same-named entry is an `Aura Channel` and
/// carries none, so both reads below pass through unchanged there).
const FORTIFIED_AURA_RULE: &str = "Fortified Aura";
const FORTIFIED_AURA_BASE: &str = "Fortified";

fn fortified_alias_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> FortifiedAlias {
    let mut out = FortifiedAlias::default();
    let map = reg.rules_for(&p.game_system);
    let mut raws: Vec<&String> = p.special_rules.iter().collect();
    raws.extend(p.item_grants.iter());
    for raw in raws {
        let name = base_rule_name(raw);
        if name.is_empty() || name == "Fortified" || !rule_on_defence_family(p, &name, rules_epoch) {
            continue;
        }
        let Some(e) = map.lookup(&p.faction_folder, &name) else {
            continue;
        };
        if e.primitive.as_deref() != Some("Fortified") {
            continue;
        }
        let ap = if rule_on(rules_epoch, EPOCH_73_V36) { e.param_i("incoming_ap_reduction", 1) } else { 1 };
        let over_in = e.param_f("over_in", 0.0);
        // Sweep F row `Fortified Aura` (epoch 55) — the aura entry's own
        // knobs, read wherever the entry resolves (the boost arm is where
        // the aofs/gff auras land: no `over_in`).
        if e.param_b("aura_expand") {
            out.aura_expand = true;
            out.max_picks = out.max_picks.max(e.param_i("max_picks", 0));
            out.lost_if_bearer_killed =
                out.lost_if_bearer_killed || e.param_b("lost_if_bearer_killed");
        }
        if over_in <= 0.0 {
            if ap > out.boost_ap {
                out.boost_ap = ap;
                out.boost_name = name;
            }
        } else if ap > out.alias_ap {
            out.alias_ap = ap;
            out.alias_over_in = over_in;
            out.alias_name = name;
        }
    }
    out
}

/// Sweep F row `Fortified Aura` (epoch 55) — the bearer-liveness half of
/// `lost_if_bearer_killed`, read behind the FROZEN gate: when the unit's
/// (system, faction) fields the `aura_expand` + `lost_if_bearer_killed`
/// `Fortified` entry, the bare base on this profile is aura-sourced, and a
/// benefit without a living bearer is lost. The bearer is the unit itself
/// (a carrier's own list) or an alive attached hero (`ProfileDyn` keeps
/// ALIVE heroes only, so a fallen bearer's list is gone exactly when the
/// table's chain read loses him). Every other shape answers true.
///
/// From `EPOCH_199_MARK_GRANTS` the systems whose Heroes never join have no such chain (`fortified_aura_by_pick`), and
/// every Fortified on the profile is live: a printed one, the carrier's own, or a picked unit's, whose mark leaves the
/// profile when the carrier falls (`rules::drop_fallen_aura_grants_at`).
fn fortified_aura_bearer_live(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> bool {
    if !rule_on(rules_epoch, EPOCH_55_FORTIFIED_AURA) || fortified_aura_by_pick(p, rules_epoch) {
        return true;
    }
    let e = match reg.rules_for(&p.game_system).lookup(&p.faction_folder, FORTIFIED_AURA_RULE) {
        Some(e) => e,
        None => return true,
    };
    if e.primitive.as_deref() != Some("Fortified")
        || !e.param_b("aura_expand")
        || !e.param_b("lost_if_bearer_killed")
    {
        return true;
    }
    if carries_fortified_aura(p) {
        return true;
    }
    let live = p
        .attached_hero_rules
        .iter()
        .any(|hr| hr.iter().any(|r| base_rule_name(r) == FORTIFIED_AURA_RULE));
    if !live {
        crate::sim::trace_rule(
            "fortified-aura",
            &p.name,
            "Fortified Aura: bearer killed -> benefit lost",
        );
    }
    live
}

/// The unit itself carries the Fortified Aura, printed or by an item.
fn carries_fortified_aura(p: &Profile) -> bool {
    has_exact_rule(&p.special_rules, FORTIFIED_AURA_RULE) || p.item_grants.iter().any(|r| base_rule_name(r) == FORTIFIED_AURA_RULE)
}

/// GF: Firefight / AoF: Skirmish army books v3.6.1, Fortified Aura: the carrier's unit has Fortified, and so have the units
/// picked for it before the game. Heroes never join there (`HeroAura::joins`), so no unit holds it through a joined carrier.
fn fortified_aura_by_pick(p: &Profile, rules_epoch: u32) -> bool {
    rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) && !crate::rules::book(&p.game_system).hero_aura_at(rules_epoch).joins
}

/// `EPOCH_189_SKIRMISH_AURA_RECIPIENTS` — a picked unit's "<X> (aura)" grant read through the bearer's own row, in
/// the books whose auras pick (`Book::auras_pick_from`). The faction's picked "<X> Aura" row (`aura_expand`, more than one
/// pick) decides: an Aura Channel whose `grants` is rated ("Ravage(+1)") hands that rated name; any other primitive, when
/// the map holds no row for the bare X, is read under the aura's own name, which every reader already reads for the
/// bearer's unit. Only this build's copy changes: the stored profile keeps its grant, so a fallen bearer still takes it
/// (`rules::drop_fallen_aura_grants`), and a recipient never becomes a picker. Each read writes one trace line.
fn apply_picked_aura_grants(reg: &mut Registries, p: &mut Profile, rules_epoch: u32) {
    let (system, faction, name) = (p.game_system.clone(), p.faction_folder.clone(), p.name.clone());
    for list in std::iter::once(&mut p.special_rules).chain(p.attached_hero_rules.iter_mut()) {
        for r in list.iter_mut() {
            if let Some(read) = picked_aura_read(reg, &system, &faction, r, rules_epoch) {
                crate::sim::trace_rule("aura-recipient", &read, &format!("{name}: picked grant '{r}' reads '{read}'"));
                *r = read;
            }
        }
    }
}

/// `apply_picked_aura_grants` for the reads outside the static build (morale bonus, range without a board): they took the
/// rule list as written, so a picked unit had no Bravery, Courage or Increased Shooting Range there. From
/// `EPOCH_199_MARK_GRANTS`; below it every recorded game keeps its reading.
fn read_picked_grants(reg: &mut Registries, p: &mut Profile, rules_epoch: u32) {
    if rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
        apply_picked_aura_grants(reg, p, rules_epoch);
    }
}

/// The name the table's move bands look the rule `raw` up under: a picked grant's (`picked_aura_read`) from
/// `EPOCH_199_MARK_GRANTS`, every other rule as it is written.
pub fn move_rule_read(reg: &mut Registries, system: &str, faction: &str, raw: &str, rules_epoch: u32) -> String {
    let read = if rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) { picked_aura_read(reg, system, faction, raw, rules_epoch) } else { None };
    read.unwrap_or_else(|| raw.to_string())
}

/// The name a picked "<X> (aura)" grant is read under at `rules_epoch` (`apply_picked_aura_grants`), `None` when the
/// grant is read as it stands. The table asks it too (`NmlCore.picked_aura_grant_read`): its solo "not automated" note
/// stays silent for a grant the core plays this way, so the core is the one list.
pub fn picked_aura_read(reg: &mut Registries, system: &str, faction: &str, raw: &str, rules_epoch: u32) -> Option<String> {
    if !rule_on(rules_epoch, crate::acts::EPOCH_189_SKIRMISH_AURA_RECIPIENTS)
        || !crate::rules::book(system).auras_pick_from.is_some_and(|e| rule_on(rules_epoch, e)) {
        return None;
    }
    reg.set_rules_epoch(rules_epoch);
    let map = reg.rules_for(system);
    let base = raw.trim().strip_suffix(crate::rules::AURA_GRANT_MARK)?.trim();
    let aura = format!("{base} Aura");
    let e = map.lookup(faction, &aura).filter(|e| e.param_b("aura_expand") && e.param_i("max_picks", 0) > 1)?;
    if e.primitive.as_deref() == Some("Aura Channel") {
        let g = e.param_s("grants").trim();
        return (base_rule_name(g) == base && g != base).then(|| g.to_string());
    }
    (e.has_primitive() && map.lookup(faction, base).is_none()).then_some(aura)
}

/// Sweep F row `Fortified Aura` (epoch 55) — the core's own `aura_expand`
/// leg for the aofs/gff spelling, chained after the Aura-Channel fold (a
/// raw header carrying the aura entries resolves like an import-expanded
/// one, the `expand_aura_channel` precedent). The chain's members (the
/// unit, then each attached hero's list — the loader's own grant order)
/// receive the granted base up to the entry's `max_picks`; the pick past
/// the cap is REFUSED (the book's "up to 3 picked units"). Idempotent with
/// the import expansion: an already-granted member is not a pick.
fn apply_fortified_aura_picks(reg: &mut Registries, p: &mut Profile, rules_epoch: u32) {
    if !rule_on(rules_epoch, EPOCH_55_FORTIFIED_AURA) {
        return;
    }
    let e = match reg.rules_for(&p.game_system).lookup(&p.faction_folder, FORTIFIED_AURA_RULE) {
        Some(e) => e,
        None => return,
    };
    if e.primitive.as_deref() != Some("Fortified") || !e.param_b("aura_expand") {
        return;
    }
    let max_picks = e.param_i("max_picks", 0).max(0);
    if max_picks <= 0 || (fortified_aura_by_pick(p, rules_epoch) && !carries_fortified_aura(p)) {
        return;
    }
    let mut picks: Vec<String> = Vec::new();
    if !p.special_rules.iter().any(|r| r == FORTIFIED_AURA_BASE)
        && (picks.len() as i64) < max_picks
    {
        p.special_rules.push(FORTIFIED_AURA_BASE.to_string());
        picks.push(p.name.clone());
    }
    for hero in p.attached_hero_rules.iter_mut() {
        if hero.iter().any(|r| r == FORTIFIED_AURA_BASE) || (picks.len() as i64) >= max_picks {
            continue;
        }
        hero.push(FORTIFIED_AURA_BASE.to_string());
        picks.push(format!("hero #{}", picks.len()));
    }
    if !picks.is_empty() {
        crate::sim::trace_rule(
            "fortified-aura",
            &p.name,
            &format!("Fortified Aura: {} picks -> {}", picks.len(), picks.join(", ")),
        );
    }
}

/// GF 3.6.1 Daemons of Change, Split. The host and joined Heroes are one
/// destroyed unit. Keep the first active member and its reach for each
/// distinct printed entry, in discovery order, even after a declined offer.
pub fn split_entries(
    members: impl IntoIterator<Item = (Vec<String>, crate::rules::Entry)>,
) -> Vec<(usize, String, f64)> {
    let mut entries = Vec::new();
    for (index, (rules, entry)) in members.into_iter().enumerate() {
        for raw in rules {
            if crate::rules::movement_rule_base_name(&raw) == "Split"
                && !entries.iter().any(|(_, key, _)| key == &raw)
            {
                entries.push((index, raw, entry.param_f("place_in", 0.0)));
            }
        }
    }
    entries
}

/// A printed rule needs an automating primitive in its own system and faction.
/// Only a missing map permits the printed name alone (wave 1–4 fallback).
/// Read (missing map, live primitive) lazily to keep absent rules out of registry provenance.
pub fn printed_rule_active(printed: bool, book: impl FnOnce() -> (bool, bool)) -> bool {
    printed && {
        let (missing, registered) = book();
        missing || registered
    }
}

/// The rating of the rule that sets a unit's Defense to X+, and whether it is the AoF: Regiments `Defense(X)`: `Armor(X)`
/// (GF Daemons of Change v3.6.1, Armor: Defense X+), or from `PENDING_EPOCH_AOFR_DEFENSE_ALIAS` a
/// `Defense(X)` whose map row reads the Armor primitive (AoF: Regiments army books 3.6.1; only the aofr
/// map's `next` does). Every other `Defense(X)` stays the Shielded kind (`shielded_alias_of`).
fn armor_rule(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> (i64, bool) {
    if unit_rule_active(reg, p, "Armor") {
        return (unit_rating(&p.special_rules, "Armor"), false);
    }
    let by_defense = rule_on(rules_epoch, crate::acts::PENDING_EPOCH_AOFR_DEFENSE_ALIAS)
        && has_special_rule(&p.special_rules, "Defense")
        && reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Defense").is_some_and(|e| e.primitive.as_deref() == Some("Armor"));
    if by_defense { (unit_rating(&p.special_rules, "Defense"), true) } else { (0, false) }
}

pub(crate) fn unit_rule_active(reg: &mut Registries, p: &Profile, rule: &str) -> bool {
    printed_rule_active(has_special_rule(&p.special_rules, rule), || {
        let map = reg.rules_for(&p.game_system);
        (map.empty, !map.empty && map.has_primitive(&p.faction_folder, rule))
    })
}

/// The live Musician bearer gets the printed inches once. Skirmish picks are separate.
/// A missing book retains the named rule fallback. A loaded book must enable the rule.
pub fn musician_move_bonus_in(rules: &[String], book_empty: bool, entry: &crate::rules::Entry) -> f64 {
    if !has_special_rule(rules, "Musician") || (!book_empty && !entry.has_primitive()) {
        return 0.0;
    }
    entry.param_f("move_bonus_in", crate::sim::MUSICIAN_MOVE_IN)
}

/// `RulesRegistry.unit_param` rules_registry.gd:83-93 — one numeric param off
/// the (system, faction) entry for `rule`, `fallback` when either the map or
/// the entry is missing. No rule-carried gate: the caller owns that, exactly as
/// the two call sites at solo_controller.gd:9620 and :9727 do.
pub(crate) fn unit_param_f(reg: &mut Registries, p: &Profile, rule: &str, key: &str, fallback: f64) -> f64 {
    let map = reg.rules_for(&p.game_system);
    match map.lookup(&p.faction_folder, rule) {
        Some(e) => e.param_f(key, fallback),
        None => fallback,
    }
}

/// `unit_param_f`'s contract, one integer (resp. printed-bool) param.
fn unit_param_i(reg: &mut Registries, p: &Profile, rule: &str, key: &str, fallback: i64) -> i64 {
    let map = reg.rules_for(&p.game_system);
    match map.lookup(&p.faction_folder, rule) {
        Some(e) => e.param_i(key, fallback),
        None => fallback,
    }
}

fn unit_param_b_or(reg: &mut Registries, p: &Profile, rule: &str, key: &str, fallback: bool) -> bool {
    let map = reg.rules_for(&p.game_system);
    match map.lookup(&p.faction_folder, rule) {
        Some(e) => e.param_b_or(key, fallback),
        None => fallback,
    }
}

/// One `unit_rules_of_primitive` hit — rules_registry.gd:155-176.
struct PrimitiveHit {
    name: String,
    melee_only: bool,
    shooting_only: bool,
    extra_attack: bool,
    upgrades: String,
    cover_only: bool,
    ignores_cover: bool,
    /// Primal Boost et al.'s own `surge_low` param — read only when
    /// `extra_attack` is also set (`unit.rs::stamp`'s block 3b).
    surge_low: i64,
    /// The plain auto-hit Surge fold's per-six bonus (`bonus_hits_per_six` —
    /// every shipped Surge-family row prints 1, the constant the fold
    /// hard-coded before this read; dead-parameter recount 2026-09-15,
    /// family 2). 1 = the recorded constant.
    bonus_hits_per_six: i64,
    /// The Bane family's coverage-wave gate (main.gd:6553-6560) — an alias
    /// with `reroll_save_sixes` re-rolls the defender's sixes.
    reroll_save_sixes: bool,
    /// The Lacerate family's bypass gate (main.gd:6996-6997) — an entry with
    /// `bypass_regen` cuts through Regeneration, facet-scoped per profile.
    bypass_regen: bool,
    /// Point-Blank Surge's own `within_in` (0.0 = no gate) and the Boost
    /// variants' `over_in` (ai_ev.gd's stamp default 9.0), read off the
    /// SAME `Surge` primitive entry. The Shred Boosts carry the same
    /// `over_in` pair (`stamp`'s arm 6b).
    within_in: f64,
    over_in: f64,
    /// The Shred Boost's widened save-fail window (`save_fail_max` on
    /// Infected/Destroyer Boost, `extra_wound_save_low` on Warbound Boost —
    /// one meaning, two key spellings across the systems), read off the
    /// carried `Shred` primitive entry. 0 = not a Boost.
    save_fail_max: i64,
    /// The family's own per-face wound amount (`extra_wound_per_save_one` —
    /// the fixed +1 every Shred entry prints; the shred3 wave makes the core
    /// READ it instead of hard-coding it, `build_for`'s epoch-6 arm). 0 =
    /// the entry carries no such param.
    extra_wound_per_save_one: i64,
    /// Army books 3.6.1 (`"closest": true` on a `next` row): the rule fires only against the closest enemy.
    closest: bool,
}

/// Rules 3.6 (DAT-12b-fix): an EXPLICIT `over_in: 0` on an entry means "no
/// distance condition" (the Enhanced forms' shape). Honoured only from
/// `EPOCH_73_V36`; below it the same key reads the old 9" default, so an
/// epoch-72 record replays byte-identical.
pub(crate) fn v36_over_in(raw: f64, rules_epoch: u32) -> f64 {
    if raw != 0.0 {
        return raw;
    }
    if rule_on(rules_epoch, crate::acts::EPOCH_73_V36) { -1.0 } else { 9.0 }
}

/// `RulesRegistry.unit_rules_of_primitive` rules_registry.gd:155-176 — every
/// effective rule (own + item-granted, each name once, in that order) whose
/// registry entry resolves to `primitive`.
fn rules_of_primitive(reg: &mut Registries, p: &Profile, primitive: &str) -> Vec<PrimitiveHit> {
    let mut out = Vec::new();
    let mut raws: Vec<&String> = p.special_rules.iter().collect();
    raws.extend(p.item_grants.iter());
    let map = reg.rules_for(&p.game_system);
    let mut seen: Vec<String> = Vec::new();
    for raw in raws {
        let n = base_rule_name(raw);
        if n.is_empty() || seen.contains(&n) {
            continue;
        }
        seen.push(n.clone());
        if let Some(e) = map.lookup(&p.faction_folder, &n) {
            if e.primitive.as_deref() == Some(primitive) {
                out.push(PrimitiveHit {
                    name: n,
                    melee_only: e.param_b("melee_only"),
                    shooting_only: e.param_b("shooting_only"),
                    extra_attack: e.param_b("extra_attack"),
                    upgrades: e.param_s("upgrades").to_string(),
                    cover_only: e.param_b("cover_only"),
                    ignores_cover: e.param_b("ignores_cover"),
                    surge_low: e.param_i("surge_low", 5),
                    bonus_hits_per_six: e.param_i("bonus_hits_per_six", 1),
                    reroll_save_sixes: e.param_b("reroll_save_sixes"),
                    bypass_regen: e.param_b("bypass_regen"),
                    within_in: e.param_f("within_in", 0.0),
                    over_in: e.param_f("over_in", 9.0),
                    save_fail_max: e.param_i("save_fail_max", 0).max(e.param_i("extra_wound_save_low", 0)),
                    extra_wound_per_save_one: e.param_i("extra_wound_per_save_one", 0),
                    closest: e.param_b("closest"),
                });
            }
        }
    }
    let _ = rule_rating("", 0); // keep the import honest: ratings are unread here
    out
}

/// `not RulesRegistry.unit_rules_of_primitive(unit, primitive).is_empty()`: some effective rule of the unit (own or
/// item-granted) resolves to `primitive` in its book's registry.
pub(crate) fn carries_primitive(reg: &mut Registries, p: &Profile, primitive: &str) -> bool {
    !rules_of_primitive(reg, p, primitive).is_empty()
}
/// Rules-must-log: the aura fold names its unit and what it granted on stderr
/// when NML_TRACE_RULES=1 — the same gate `sim::trace_rule` uses. Off by
/// default: the fast core stays silent in gates and rollouts.
fn aura_channel_trace_rule(unit: &str, rule: &str, detail: &str) {
    if std::env::var("NML_TRACE_RULES").as_deref() == Ok("1") {
        eprintln!("[aura-channel] {unit} — {rule} — {detail}");
    }
}

/// The Aura-Channel family's read (rules-wave3-aura1, epoch 6): every carried
/// rule (own + item-granted + attached heroes') whose registry entry resolves
/// to the "Aura Channel" primitive, with its `grants` base. The family's
/// "<X> Aura" entries (the import grants X to the model and its unit) are expanded at IMPORT
/// (opr_army_manager.gd:_expand_auras / list_to_profile.py:_expand_auras), so a
/// header recorded through either path already carries the granted base on
/// every member and the entry itself rides UNMAPPED-registered — no primitive,
/// no params anyone reads, the census's capped-at-STAMPED shape. This fold
/// makes the entry FIRST-CLASS: the core reads the entry's own `grants` param
/// instead of depending on an import-time rewrite it cannot see, so a header
/// carrying the RAW entries resolves identically. Idempotent with the import
/// expansion BY CONSTRUCTION (the base is appended only when absent), so a
/// corpus recorded with the expansion on replays byte-exact — and the fold's
/// own effect is observable exactly where that rewrite did not run.
pub(crate) fn aura_channel_hits(reg: &mut Registries, p: &Profile) -> Vec<(String, String)> {
    let map = reg.rules_for(&p.game_system);
    let mut out: Vec<(String, String)> = Vec::new();
    let mut raws: Vec<&String> = p.special_rules.iter().collect();
    raws.extend(p.item_grants.iter());
    for hr in &p.attached_hero_rules {
        raws.extend(hr.iter());
    }
    let mut seen: Vec<String> = Vec::new();
    for raw in raws {
        let aura = base_rule_name(raw);
        if aura.is_empty() || seen.contains(&aura) {
            continue;
        }
        seen.push(aura.clone());
        let Some(e) = map.lookup(&p.faction_folder, &aura) else {
            continue;
        };
        if e.primitive.as_deref() != Some("Aura Channel") {
            continue;
        }
        let base = e.param_s("grants").trim().to_string();
        if !base.is_empty() && !out.iter().any(|(_, b)| *b == base) {
            out.push((aura, base));
        }
    }
    out
}

/// The fold's application: each hit's `grants` base joins the unit's own list
/// AND every attached hero's — the import twin's `expand_auras_of` shape (the
/// "all models" quantifier reads the heroes' own lists), each name once.
/// Gated `rule_on(rules_epoch, EPOCH_6_TABLE_RULES)` (the FROZEN constant,
/// never the literal or `CURRENT_RULES_EPOCH`): the recording fleet stamps
/// `rules_epoch: 5` and wave 3's registry rows do not exist in that recorder,
/// so a record stamped 5 must keep the import-fold-only reading it played
/// with. Logs one line per aura entry that actually changed a member — the
/// logging rule: a rule that fires silently is not shipped.
fn apply_aura_channel(reg: &mut Registries, p: &mut Profile, rules_epoch: u32) {
    if !rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
        return;
    }
    for (aura, base) in aura_channel_hits(reg, p) {
        let mut added = 0;
        if !has_special_rule(&p.special_rules, &base) {
            p.special_rules.push(base.clone());
            added += 1;
        }
        for hr in p.attached_hero_rules.iter_mut() {
            if !has_special_rule(hr, &base) {
                hr.push(base.clone());
                added += 1;
            }
        }
        if added > 0 {
            aura_channel_trace_rule(&p.name, &aura, &format!("granted {base} to {added} member(s)"));
        }
    }
}

/// The capture-time registry reads that do NOT live on the profile — the ones
/// `BattleSim.capture` (battle_sim.gd:1329/1332) and
/// `AiActRecorder._stamp_gate_reads` (act_recorder.gd:251-256) take off the LIVE
/// `GameUnit` and write into the plain unit dict. A Godot-free capture has to
/// answer them from the same mechanics maps the search already loaded, or it
/// would need a second registry reader of its own.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct CaptureReads {
    /// `SoloController.morale_bonus_of` solo_controller.gd:5407-5423.
    pub morale_bonus: i64,
    /// `SoloController.is_aircraft` :5501.
    pub aircraft: bool,
    /// `u.has_special_rule("Strider") or u.has_special_rule("Flying")` — the p.13
    /// difficult-terrain exemption, a PLAIN rule-name read (no registry).
    pub charge_no_difficult: bool,
    /// `AiActRecorder._melee_shroud_params` :276-295 — `[penalty_in, floor_in]`.
    pub shroud: Option<[f64; 2]>,
}

/// Rules 3.6 Valiant (MOR-09): the Banner family's +1 counts only when the
/// wound that forced the test came from a shot over 9" or a charge from over
/// 6". The "Valiant" common map entry carries the same two params; the 3.5.3
/// "Hold the Line" / "Hive Bond" entries stay untouched and are gated by the
/// family name at `EPOCH_73_V36` (no per-epoch map variants exist for them).
pub const VALIANT_SHOT_GATE_IN: f64 = 9.0;
pub const VALIANT_CHARGE_GATE_IN: f64 = 6.0;

/// True when the forcing distance sits INSIDE the Valiant band, so the Banner
/// share must not count. `None` means the call site could not supply the
/// geometry without inventing it — keep the 3.5 reading and do not guess (a
/// rule-forced test carries no distance).
pub fn valiant_inside_band(melee: bool, over_in: Option<f64>, charge_from_in: Option<f64>) -> bool {
    if melee {
        matches!(charge_from_in, Some(d) if d <= VALIANT_CHARGE_GATE_IN)
    } else {
        matches!(over_in, Some(d) if d <= VALIANT_SHOT_GATE_IN)
    }
}

/// `SoloController.morale_bonus_of`, evaluated over one member's rule list:
/// the named "Banner" (when the map fields it) and every DATA ALIAS whose entry
/// resolves to the Banner primitive. From `EPOCH_73_V36` "Valiant" needs a
/// strict model majority; below 73 it reads like any Banner alias.
/// Returns `(best of the rest, Bravery family best)`; the second is 0 below
/// `EPOCH_75_TABLE_FIXES`, where Bravery folds into the one best-of.
fn banner_bonus_of(reg: &mut Registries, p: &Profile, rules: &[String], rules_epoch: u32) -> (i64, i64) {
    let mut best = 0;
    let mut bravery = 0;
    let split = rule_on(rules_epoch, EPOCH_75_TABLE_FIXES);
    let map = reg.rules_for(&p.game_system);
    if has_special_rule(rules, "Banner") && (map.empty || map.has_primitive(&p.faction_folder, "Banner")) {
        best = best.max(match map.lookup(&p.faction_folder, "Banner") {
            Some(e) => e.param_i("morale_bonus", BANNER_MORALE_BONUS),
            None => BANNER_MORALE_BONUS,
        });
    }
    let mut seen: Vec<String> = Vec::new();
    for raw in rules {
        let n = base_rule_name(raw);
        if n.is_empty() || n == "Banner" || seen.contains(&n) {
            continue;
        }
        if valiant_minority(p, &n, rules_epoch) {
            continue;
        }
        if n == "Battle-Hardened" && battle_hardened_minority(p, rules_epoch) {
            continue;
        }
        seen.push(n.clone());
        if let Some(e) = map.lookup(&p.faction_folder, &n) {
            if e.primitive.as_deref() == Some("Banner") {
                if split && BRAVERY_FAMILY.contains(&n.as_str()) {
                    bravery = bravery.max(e.param_i("morale_bonus", 0));
                } else {
                    best = best.max(e.param_i("morale_bonus", 0));
                }
            }
        }
    }
    (best, bravery)
}

/// `SoloController.morale_bonus_named_of`'s `name`: which Banner-family entry the table's morale line shows as the
/// source of the bonus. The walk of `banner_bonus_of` (host, then each joined hero; the plain "Banner" first, then
/// every other Banner-primitive entry once each, in rule order), keeping the FIRST entry that beats the best so far;
/// the Bravery family is its own best-of that joins with " + ". "Banner" when nothing names a source (the table's fallback).
fn banner_family_name(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> String {
    let split = rule_on(rules_epoch, EPOCH_75_TABLE_FIXES);
    let map = reg.rules_for(&p.game_system);
    let (mut best, mut best_name, mut bravery, mut bravery_name) = (0, String::new(), 0, String::new());
    for rules in std::iter::once(&p.special_rules).chain(p.attached_hero_rules.iter()) {
        if has_special_rule(rules, "Banner") && (map.empty || map.has_primitive(&p.faction_folder, "Banner")) {
            let plain = match map.lookup(&p.faction_folder, "Banner") {
                Some(e) => e.param_i("morale_bonus", BANNER_MORALE_BONUS),
                None => BANNER_MORALE_BONUS,
            };
            if plain > best {
                (best, best_name) = (plain, "Banner".to_string());
            }
        }
        let mut seen: Vec<String> = Vec::new();
        for raw in rules {
            let n = base_rule_name(raw);
            if n.is_empty() || n == "Banner" || seen.contains(&n) {
                continue;
            }
            if valiant_minority(p, &n, rules_epoch) {
                continue;
            }
            seen.push(n.clone());
            let Some(e) = map.lookup(&p.faction_folder, &n) else { continue };
            if e.primitive.as_deref() != Some("Banner") {
                continue;
            }
            let bonus = e.param_i("morale_bonus", 0);
            if split && BRAVERY_FAMILY.contains(&n.as_str()) {
                if bonus > bravery {
                    (bravery, bravery_name) = (bonus, n);
                }
            } else if bonus > best {
                (best, best_name) = (bonus, n);
            }
        }
    }
    let shown = if best_name.is_empty() { "Banner".to_string() } else { best_name };
    if bravery == 0 { shown } else if best == 0 { bravery_name } else { format!("{shown} + {bravery_name}") }
}

/// Maintainer ruling (`EPOCH_75_TABLE_FIXES`, the table's `SoloController.BRAVERY_FAMILY`): the
/// Bravery rule's two spellings are ONE own source that ADDS to the best of the other Banner-family
/// entries (Banner + Bravery Aura = +2); the aura and the bare base the expansion stamps share a best-of.
const BRAVERY_FAMILY: [&str; 2] = ["Bravery Aura", "Bravery"];

/// The two Banner-family best-ofs `(rest, Bravery)` across host AND joined heroes (the table walks
/// every member into one rest best-of and one Bravery best-of); the capture stamp ADDS them.
fn banner_family_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> (i64, i64) {
    let (mut rest, mut bravery) = banner_bonus_of(reg, p, &p.special_rules, rules_epoch);
    for hero in &p.attached_hero_rules {
        let (r, b) = banner_bonus_of(reg, p, hero, rules_epoch);
        (rest, bravery) = (rest.max(r), bravery.max(b));
    }
    if banner_and_hold(reg, p, rules_epoch) {
        rest += BANNER_MORALE_BONUS;
    }
    (rest, bravery)
}

fn banner_and_hold(reg: &mut Registries, p: &Profile, epoch: u32) -> bool {
    rule_on(epoch, crate::acts::EPOCH_199_MARK_GRANTS)
        && rule_on_most_models(p, p.model_count.max(1), "Hold the Line", false)
        && ["Banner", "Hold the Line"].iter().all(|n| {
            reg.rules_for(&p.game_system).has_primitive(&p.faction_folder, n)
                && std::iter::once(&p.special_rules).chain(&p.attached_hero_rules).any(|r| has_special_rule(r, n))
        })
}

/// `EPOCH_75_TABLE_FIXES` — main.gd's cause branch: the best "Bravery Aura" entry (Banner
/// primitive) over host and joined heroes, read by its exact name only (the bare base is not read).
fn bravery_aura_share(reg: &mut Registries, p: &Profile) -> i64 {
    let map = reg.rules_for(&p.game_system);
    let entry = match map.lookup(&p.faction_folder, "Bravery Aura") {
        Some(e) if e.primitive.as_deref() == Some("Banner") => e.param_i("morale_bonus", 0),
        _ => return 0,
    };
    let carried = has_special_rule(&p.special_rules, "Bravery Aura")
        || p.attached_hero_rules.iter().any(|h| has_special_rule(h, "Bravery Aura"));
    if carried { entry } else { 0 }
}

/// MOR-09 Valiant — Banner-primitive family names behind the distance gate.
const VALIANT_FAMILY: [&str; 3] = ["Valiant", "Hold the Line", "Hive Bond"];

/// Each 3.6.1 rule needs a majority of its own carriers, even alongside a Banner.
fn valiant_needs_most(name: &str, epoch: u32) -> bool {
    match name {
        "Valiant" => rule_on(epoch, EPOCH_73_V36),
        "Hive Bond" | "Hold the Line" | "Battle-Hardened" => rule_on(epoch, crate::acts::EPOCH_199_MARK_GRANTS),
        _ => false,
    }
}

fn valiant_minority(p: &Profile, name: &str, epoch: u32) -> bool {
    valiant_needs_most(name, epoch) && !rule_on_most_models(p, p.model_count.max(1), name, false)
}

/// The skirmish books' Battle-Hardened matches 3.6.1 Valiant: until it has activated and moved this round it gets +1 to
/// Morale Test rolls; from the skirmish catalogue epoch it joins the Valiant family (and so its not-moved gate); below
/// it, the plain Banner bonus it always played.
/// Battle-Hardened's own "if most models in this unit have this rule" (3.6.1 skirmish text): from the skirmish texts epoch a
/// minority of carriers lends nothing, as Valiant's majority clause already reads.
fn battle_hardened_minority(p: &Profile, rules_epoch: u32) -> bool {
    battle_hardened_minority_with(rules_epoch, rule_on_most_models(p, p.model_count.max(1), "Battle-Hardened", false))
}

/// `battle_hardened_minority` with the caller's own count of "most models carry Battle-Hardened".
fn battle_hardened_minority_with(rules_epoch: u32, bh_most: bool) -> bool {
    rule_on(rules_epoch, crate::acts::EPOCH_112_SKIRMISH_TEXTS) && !bh_most
}

fn battle_hardened_name(rules_epoch: u32) -> Option<&'static str> {
    rule_on(rules_epoch, crate::acts::EPOCH_111_SKIRMISH_CATALOGUE).then_some("Battle-Hardened")
}

/// The largest eligible Valiant-family bonus carried by this member.
fn valiant_bonus_of(reg: &mut Registries, p: &Profile, rules: &[String], rules_epoch: u32) -> i64 {
    valiant_bonus_with(reg, p, rules, rules_epoch, |name| rule_on_most_models(p, p.model_count.max(1), name, false))
}

/// The table counts only living members. A joined hero counts as one model.
fn valiant_bonus_with(
    reg: &mut Registries, p: &Profile, rules: &[String], rules_epoch: u32, most: impl Fn(&str) -> bool,
) -> i64 {
    let map = reg.rules_for(&p.game_system);
    let mut best = 0;
    for name in VALIANT_FAMILY.iter().copied().chain(battle_hardened_name(rules_epoch)) {
        if !has_special_rule(rules, name) { continue; }
        if valiant_needs_most(name, rules_epoch) && !most(name) { continue; }
        if name == "Battle-Hardened" && battle_hardened_minority_with(rules_epoch, most(name)) { continue; }
        if let Some(e) = map.lookup(&p.faction_folder, name) {
            if e.primitive.as_deref() == Some("Banner") {
                best = best.max(e.param_i("morale_bonus", 0));
            }
        }
    }
    best
}

/// `SoloController.morale_rating_of` solo_controller.gd:5642-5653, over one
/// member's rule list: every rule whose entry resolves to the "Morale"
/// primitive with `params.rating == "X"` folds its own parsed rating
/// (`Morale(2)` -> 2, rules_registry.gd:215) into the MAX, each base name
/// once. One member, like `banner_bonus_of`.
fn morale_rating_of(reg: &mut Registries, p: &Profile, rules: &[String]) -> i64 {
    let map = reg.rules_for(&p.game_system);
    let mut best = 0;
    let mut seen: Vec<String> = Vec::new();
    for raw in rules {
        let n = base_rule_name(raw);
        if !n.is_empty() && !seen.contains(&n) {
            seen.push(n.clone());
            if let Some(e) = map.lookup(&p.faction_folder, &n) {
                if e.primitive.as_deref() == Some("Morale") && e.param_s("rating") == "X" {
                    best = best.max(rule_rating(raw, 0));
                }
            }
        }
    }
    best
}

/// The rating best-of over the profile and its attached heroes, gated on
/// `EPOCH_39_MORALE_RATING` — the fold `capture_reads_for_epoch` adds to the
/// stamp and `ctx_for` splits out for the log line.
fn morale_rating_stamp(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> i64 {
    if !rule_on(rules_epoch, EPOCH_39_MORALE_RATING) {
        return 0;
    }
    let mut best = morale_rating_of(reg, p, &p.special_rules);
    for hero in &p.attached_hero_rules {
        best = best.max(morale_rating_of(reg, p, hero));
    }
    best
}

/// Army books 3.6.1: does the unit's shrouding hold only while it has not activated and moved this round? True when a carried
/// Shrouding-primitive row says `unmoved` and no carried row of the family says "always" (an Enhanced form's `next` row
/// carries no `unmoved`).
fn shroud_unmoved(reg: &mut Registries, p: &Profile) -> bool {
    let map = reg.rules_for(&p.game_system);
    let rows: Vec<bool> = p.special_rules.iter().chain(p.item_grants.iter()).filter_map(|raw| {
        map.lookup(&p.faction_folder, &base_rule_name(raw))
            .filter(|e| matches!(e.primitive.as_deref(), Some("Ranged Shrouding") | Some("Melee Shrouding")))
            .map(|e| e.param_b("unmoved"))
    }).collect();
    rows.iter().any(|&u| u) && rows.iter().all(|&u| u)
}

#[derive(Debug, Clone, Copy)]
pub struct DarkbornShroud {
    pub melee: Option<[f64; 2]>,
    pub ranged: Option<(&'static str, [f64; 2])>,
}

// Either side can lose a model after capture. Resolve both possibilities in the
// usual book order so a change of majority never displaces a higher priority rule.
fn darkborn_choices(reg: &mut Registries, p: &Profile, epoch: u32) -> Option<Box<[DarkbornShroud; 2]>> {
    if !rule_on(epoch, crate::acts::EPOCH_153_DARKBORN_MAJORITY) || !unit_rule_active(reg, p, "Darkborn") {
        return None;
    }
    Some(Box::new([false, true].map(|on| DarkbornShroud {
        melee: melee_shroud_params(reg, p, epoch, Some(on)),
        ranged: ranged_shroud_params(reg, p, epoch, Some(on)),
    })))
}

fn darkborn_majority(name: &str, epoch: u32) -> bool {
    name == "Darkborn" && rule_on(epoch, crate::acts::EPOCH_153_DARKBORN_MAJORITY)
}

fn shroud_alias_on(p: &Profile, name: &str, epoch: u32, live: Option<bool>) -> bool {
    if darkborn_majority(name, epoch) {
        live.unwrap_or_else(|| rule_on_most_models(p, p.model_count.max(1), name, false))
    } else {
        rule_on_all_models(p, name)
    }
}

/// `AiActRecorder._melee_shroud_params` act_recorder.gd:276-295 — the named rule
/// first, then the DATA aliases of the two Shrouding primitives, in that order.
fn melee_shroud_params(reg: &mut Registries, p: &Profile, rules_epoch: u32, darkborn: Option<bool>) -> Option<[f64; 2]> {
    let named = most_models_family_on(p, "Melee Shrouding", rules_epoch);
    ordered_melee_shroud(reg, p, named, |name| shroud_alias_on(p, name, rules_epoch, darkborn))
}

/// Only Darkborn changes quantifier at 153. Enhanced Darkborn retains its own gate.
pub fn captured_melee_shroud(
    reg: &mut Registries, host: &TableMember, heroes: &[TableMember], epoch: u32,
) -> Option<[f64; 2]> {
    reg.set_rules_epoch(epoch);
    let named = table_rule_on(host, heroes, "Melee Shrouding", TableQuantifier::Family, epoch);
    ordered_melee_shroud(reg, &host.p, named, |name| {
        if darkborn_majority(name, epoch) {
            table_on_most(host, heroes, name)
        } else {
            table_on_all(host, heroes, name)
        }
    })
}

fn ordered_melee_shroud(
    reg: &mut Registries, p: &Profile, named: bool, eligible: impl Fn(&str) -> bool,
) -> Option<[f64; 2]> {
    if named {
        let map = reg.rules_for(&p.game_system);
        let e = map.lookup(&p.faction_folder, "Melee Shrouding");
        return Some(match e {
            Some(e) => [
                e.param_f("move_penalty_in", SHROUD_CHARGE_PENALTY_IN),
                e.param_f("floor_in", SHROUD_FLOOR_IN),
            ],
            None => [SHROUD_CHARGE_PENALTY_IN, SHROUD_FLOOR_IN],
        });
    }
    for prim in ["Melee Shrouding", "Ranged Shrouding"] {
        for hit in rules_of_primitive(reg, p, prim) {
            if hit.name == "Melee Shrouding"
                || hit.name == "Ranged Shrouding"
                || !eligible(&hit.name)
            {
                continue;
            }
            let map = reg.rules_for(&p.game_system);
            let Some(e) = map.lookup(&p.faction_folder, &hit.name) else { continue };
            let pen = e.param_f("move_penalty_in", e.param_f("melee_move_penalty_in", 0.0));
            if pen <= 0.0 {
                continue;
            }
            return Some([pen, e.param_f("melee_floor_in", e.param_f("floor_in", SHROUD_FLOOR_IN))]);
        }
    }
    None
}

/// `SoloController.ranged_shroud_reach_in` solo_controller.gd:5642-5661 — the
/// literal name first (its own entry's `range_penalty_in`/`floor_in`, the
/// SHROUD_* constants as defaults), then the DATA aliases of the primitive
/// (Darkborn, Shadowborn, Wild Veil and their Boosts — "-4\"/-8\" range to a
/// min. of 6\""), each with its own quantifier. `None` = the unit
/// carries no rule of the family. The composite aliases' melee half already
/// rides `melee_shroud_params` above. EPOCH-GATED (`acts::rule_on`): the
/// alias walk is wave-3 behaviour, so a record below `EPOCH_6_TABLE_RULES`
/// keeps the pre-port reading — the bare literal with the fixed constants.
fn ranged_shroud_params(reg: &mut Registries, p: &Profile, rules_epoch: u32, darkborn: Option<bool>) -> Option<(&'static str, [f64; 2])> {
    if !rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
        return rule_on_all_models(p, "Ranged Shrouding")
            .then_some(("Ranged Shrouding", [SHROUD_RANGE_PENALTY_IN, SHROUD_FLOOR_IN]));
    }
    if most_models_family_on(p, "Ranged Shrouding", rules_epoch) {
        let map = reg.rules_for(&p.game_system);
        let e = map.lookup(&p.faction_folder, "Ranged Shrouding");
        return Some(("Ranged Shrouding", match e {
            Some(e) => [
                e.param_f("range_penalty_in", SHROUD_RANGE_PENALTY_IN),
                e.param_f("floor_in", SHROUD_FLOOR_IN),
            ],
            None => [SHROUD_RANGE_PENALTY_IN, SHROUD_FLOOR_IN],
        }));
    }
    for hit in rules_of_primitive(reg, p, "Ranged Shrouding") {
        if hit.name == "Ranged Shrouding" || !shroud_alias_on(p, &hit.name, rules_epoch, darkborn) {
            continue;
        }
        let map = reg.rules_for(&p.game_system);
        let Some(e) = map.lookup(&p.faction_folder, &hit.name) else { continue };
        return Some((crate::rules::intern(&hit.name), [
            e.param_f("range_penalty_in", SHROUD_RANGE_PENALTY_IN),
            e.param_f("floor_in", SHROUD_FLOOR_IN),
        ]));
    }
    None
}

/// main.gd:5506-5525's Shielded coverage wave, the STATIC half — the literal
/// name first (the ungated pre-port read), then the wave's three names, each
/// on all models like the base form, its own entry deciding both reads: the
/// +1 is the entry's own `defense_bonus` (0 = no fold) and
/// `terrain_within_in > 0` makes it the majority-in-cover kind, which only
/// the live fold (`sim::ctx_live`, on the recorded/computed `state.in_cover`)
/// can resolve — so a terrain-gated alias returns pending here. Item-granted
/// rules already reach it through the import's fold (`rules_of_primitive`'s
/// own+item walk). EPOCH-GATED (`acts::rule_on`): the walk is wave-3
/// behaviour, so a record below `EPOCH_6_TABLE_RULES` keeps the pre-port
/// reading — the bare literal with nothing beside it.
fn shielded_alias_of(
    reg: &mut Registries,
    p: &Profile,
    rules_epoch: u32,
) -> Option<(ShieldedAlias, bool)> {
    if !rule_on(rules_epoch, EPOCH_6_TABLE_RULES) || rule_on_defence_family(p, "Shielded", rules_epoch) {
        return None;
    }
    const ALIASES: [(&str, ShieldedAlias); 3] = [
        ("+1 to Defense", ShieldedAlias::PlusOneToDefense),
        ("Enhanced Sturdy", ShieldedAlias::SturdyBoost),
        ("Grounded Defense", ShieldedAlias::GroundedReinforcement),
    ];
    // Audit 2026-09-13 §2.4's skirmish half — "Safety Gear Boost" (gff) and
    // "Tenacious Boost" (aofs) join the wave at the CURRENT epoch only, so
    // every record below it replays byte-exact. `check` is the wave-3 entry
    // read each name shares (the alias list's own body, lifted).
    const ALIASES_13: [(&str, ShieldedAlias); 2] = [
        ("Safety Gear Boost", ShieldedAlias::SafetyGearBoost),
        ("Tenacious Boost", ShieldedAlias::TenaciousBoost),
    ];
    // Sweep E row `Defense` (`acts::EPOCH_54_DEFENSE_RATING`) — the RATING
    // kind: the gf-common entry `Defense | primitive Shielded,
    // defense_bonus_from_rating` (aofs/aof/aofr/gff too) rides main.gd:5577-
    // 5593's coverage read, `maxi(rating, 0)` off the rule's own rating, so
    // the printed Defense(X) folds +X at the same non-spell-only seam as the
    // five +1 aliases. Read BY NAME, never by iterating the shared primitive
    // (the #489 lesson); the walk runs LAST so a carrier of any older alias
    // keeps today's answer at every epoch, and a rating that parses to 0 (the
    // bare name — the table's `sh_bonus > 0` gate) stamps nothing. The
    // magnitude itself stamps beside the alias in `ctx_for`
    // (`Ctx::shielded_rating`).
    const ALIASES_54: [(&str, ShieldedAlias); 1] = [("Defense", ShieldedAlias::DefenseRating)];
    const ALIASES_SPINOFF: [(&str, ShieldedAlias); 2] = [
        ("Enhanced Safety Gear", ShieldedAlias::EnhancedSafetyGear),
        ("Enhanced Tenacious", ShieldedAlias::EnhancedTenacious),
    ];
    let map = reg.rules_for(&p.game_system);
    let check = |name: &str, alias: ShieldedAlias| -> Option<(ShieldedAlias, bool)> {
        if !rule_on_all_models(p, name) {
            return None;
        }
        let e = map.lookup(&p.faction_folder, name)?;
        if e.primitive.as_deref() != Some("Shielded") || e.param_i("defense_bonus", 0) <= 0 {
            return None;
        }
        Some((alias, e.param_f("terrain_within_in", 0.0) > 0.0))
    };
    let check_rating = |name: &str, alias: ShieldedAlias| -> Option<(ShieldedAlias, bool)> {
        if !rule_on_all_models(p, name) {
            return None;
        }
        let e = map.lookup(&p.faction_folder, name)?;
        if e.primitive.as_deref() != Some("Shielded")
            || !e.param_b_or("defense_bonus_from_rating", false)
        {
            return None;
        }
        (unit_rating(&p.special_rules, name) > 0).then_some((alias, false))
    };
    for (name, alias) in ALIASES {
        if let Some(found) = check(name, alias) {
            return Some(found);
        }
    }
    if rule_on(rules_epoch, EPOCH_13_WHO_WINS) {
        for (name, alias) in ALIASES_13 {
            if let Some(found) = check(name, alias) {
                return Some(found);
            }
        }
    }
    if rule_on(rules_epoch, crate::acts::EPOCH_176_SPINOFF_ROWS) {
        for (name, alias) in ALIASES_SPINOFF {
            if let Some(found) = check(name, alias) {
                return Some(found);
            }
        }
    }
    if rule_on(rules_epoch, EPOCH_54_DEFENSE_RATING) {
        for (name, alias) in ALIASES_54 {
            if let Some(found) = check_rating(name, alias) {
                return Some(found);
            }
        }
    }
    None
}

/// GF v3.6.1 pp.1-2, Difficult Terrain, Strider and Flying. The charge
/// gate reads the unit's own rule lines after any grants have been applied.
pub fn charge_ignores_difficult(rules: &[String]) -> bool {
    has_special_rule(rules, "Strider") || has_special_rule(rules, "Flying")
}

/// Rule-only override for the stateless no-session drag Difficult-terrain check:
/// `Some(false)` when Strider/Flying (or Aircraft from `EPOCH_172_DRAG_DIFFICULT_UNIFY`) ignores
/// Difficult terrain; `Some(true)` when a Difficult Terrain debuff caps clear ground from
/// `EPOCH_172_DRAG_DIFFICULT_UNIFY`; `None` when terrain sampling decides.
pub fn drag_difficult_override(rules: &[String], rules_epoch: u32) -> Option<bool> {
    if charge_ignores_difficult(rules) {
        return Some(false);
    }
    let unified = crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_172_DRAG_DIFFICULT_UNIFY);
    if unified && has_special_rule(rules, "Aircraft") {
        return Some(false);
    }
    if unified && has_special_rule(rules, "Difficult Terrain") {
        return Some(true);
    }
    None
}

/// The four reads above for one unit profile.
pub fn capture_reads(reg: &mut Registries, p: &Profile) -> CaptureReads {
    capture_reads_for_epoch(reg, p, 0)
}

/// The epoch-aware capture twin (rules-wave3-aura1): `capture_reads` keeps its
/// signature for its existing callers (never widen a shared function) and
/// stays epoch-blind — the pre-6 reading every recorded capture mirrors. The
/// epoch-aware caller adopts this wrapper, which applies the aura fold before
/// the reads, so the capture-time reads answer a RAW header the way the
/// table's own expansion would have.
pub fn capture_reads_for_epoch(
    reg: &mut Registries,
    p: &Profile,
    rules_epoch: u32,
) -> CaptureReads {
    let mut p = p.clone();
    apply_aura_channel(reg, &mut p, rules_epoch);
    read_picked_grants(reg, &mut p, rules_epoch);
    let p = &p;
    let trace73 = rule_on(rules_epoch, EPOCH_73_V36) && crate::mv::plain_memo::trace_rules_on();
    // `EPOCH_75_TABLE_FIXES`: the Bravery family is its own best-of across host AND heroes (the
    // table walks every member's entries into one rest best-of and one Bravery best-of), then ADDS.
    let (mut morale_bonus, bravery) = banner_family_of(reg, p, rules_epoch);
    let named = if morale_bonus > 0 && bravery > 0 { "Banner + Bravery Aura" } else { "Banner" };
    morale_bonus += bravery;
    trace_stamp(trace73 && morale_bonus != 0, "banner-stamp", "Banner",
        &format!("{}: {named} stamped +{} morale", p.name, morale_bonus));
    // EPOCH_39_MORALE_RATING — the rating joins the SAME stamp, the table's
    // own shape: `morale_bonus_of` ADDS the two best-ofs (solo_controller.gd:5638).
    morale_bonus += morale_rating_stamp(reg, p, rules_epoch);
    CaptureReads {
        morale_bonus,
        aircraft: unit_rule_active(reg, p, "Aircraft"),
        charge_no_difficult: charge_ignores_difficult(&p.special_rules),
        shroud: melee_shroud_params(reg, p, rules_epoch, None),
    }
}

/// Enhanced forms share the spell target even when their movement restriction is lifted.
pub(crate) fn warding_rule(name: &str) -> bool {
    matches!(name, "Warding" | "Knightborn" | "Angelic Blessing" | "Enhanced Knightborn"
        | "Enhanced Warding" | "Enhanced Angelic Blessing")
}

/// `regen_targets` folds the wound-ignore thresholds, including block B10's
/// Resistance leg (also read by `table_regen_target`): the Regeneration family's
/// whole-unit rule ignores normal wounds on 6+, SPELL wounds on 2+. The
/// whole-unit gate is the Self-Repair shape; `unit_rule_active` says the
/// registry fields the rule for this (system, faction). The candidate joins
/// the MIN fold — the most generous (lowest) threshold binds (main.gd:6581).
/// Against SPELL wounds the key choice is `from_spell`'s (main.gd:6595), so
/// the spell twin folds in the same pass. Returns (target, target_spell).
///
/// The Regeneration family's DATA-ALIAS wave (main.gd:6637-6652, the table's
/// coverage wave over `RulesRegistry.unit_rules_of_primitive(unit,
/// "Regeneration")`): every carried rule whose registry entry resolves to the
/// "Regeneration" primitive folds its own `ignore_target` /
/// `ignore_target_spell` into the same MIN — Plaguebound (6+), Protected
/// (6+), Cursed Undead (6+), Knightborn (6+, spells 4+), Angelic Blessing
/// (6+, spells 4+), their Boosts (the 5-6/2-5 upgrades), Protection Feat,
/// Grounded Protection, Regeneration Buff, Self-Repair Boost. Whole-unit
/// entries (`all_models`) gate on every model like Self-Repair; the three
/// named forms above stay the one truth (main.gd:6639-6641) and are skipped.
/// `uses_per_game` and `upgrades` are unread — the table's own alias layer
/// reads neither either (main.gd:6643-6650). EPOCH-GATED (`acts::rule_on`):
/// new behaviour, so epoch 0/2 corpora replay byte-exact and epoch
/// CURRENT_RULES_EPOCH (= 3) folds the aliases in.
///
/// EPOCH 56 GROUNDED PROTECTION: from 52 an entry carrying
/// `terrain_within_in > 0` (the condition IS the rule — Grounded Protection)
/// holds its target ASIDE instead of folding flat — `(pending,
/// pending_spell)` as the tuple's tail, resolved per save moment in
/// `sim::ctx_live` on the snapshot's own `in_cover` (the Shielded family's
/// terrain-pending shape, `shielded_alias_of`'s own bool). Below 52 the
/// recorded flat fold replays and the tail stays zeros.
fn regen_targets(
    reg: &mut Registries, p: &Profile, rules_epoch: u32, trace73: bool,
) -> RegenStamp {
    let regen = if rule_on(rules_epoch, crate::acts::EPOCH_73_V36) {
        regen_family_on(p, "Regeneration", rules_epoch)
    } else {
        has_special_rule(&p.special_rules, "Regeneration")
    };
    let base = if regen || has_special_rule(&p.special_rules, "Medical Training") {
        let map = reg.rules_for(&p.game_system);
        match map.lookup(&p.faction_folder, "Regeneration") {
            Some(e) => e.param_i("ignore_target", REGENERATION_TARGET),
            None => REGENERATION_TARGET,
        }
    } else if regen_family_on(p, "Self-Repair", rules_epoch) {
        let map = reg.rules_for(&p.game_system);
        match map.lookup(&p.faction_folder, "Self-Repair") {
            Some(e) => e.param_i("ignore_target", SELF_REPAIR_TARGET),
            None => SELF_REPAIR_TARGET,
        }
    } else {
        0
    };
    let mut picked = (base, base, 0i64, 0i64);
    let mut feat = 0i64;
    let mut pending_notes = ["", "", "", ""];
    // EPOCH_82_IGNORE_BY_NAME: the flat rules by NAME (the table's groups); the Self-Repair group is kept even beside Regeneration.
    let mut groups: Vec<(String, String, i64, bool)> = Vec::new(); // (group key, the rule that names the group, target, a distance-gated rule holds it)
    let put = |groups: &mut Vec<(String, String, i64, bool)>, key: String, name: &str, target: i64, gated: bool| {
        if target > 0 {
            match groups.iter_mut().find(|g| g.0 == key) {
                Some(g) if target < g.2 => (g.1, g.2, g.3) = (name.to_string(), target, gated),
                Some(_) => {}
                None => groups.push((key, name.to_string(), target, gated)),
            }
        }
    };
    if regen || has_special_rule(&p.special_rules, "Medical Training") {
        put(&mut groups, "Regeneration".into(), "regeneration", base, false);
    }
    if regen_family_on(p, "Self-Repair", rules_epoch) {
        let t = reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Self-Repair").map_or(SELF_REPAIR_TARGET, |e| e.param_i("ignore_target", SELF_REPAIR_TARGET));
        put(&mut groups, "Self-Repair".into(), "self-repair", t, false);
    }
    // EPOCH_82_IGNORE_BY_NAME: does a rule of the group named Regeneration contribute to the fold (the table's `regen` group)?
    let mut named = base > 0 && (regen || has_special_rule(&p.special_rules, "Medical Training"));
    // MOR-17a (rules 3.6): the names that share Warding's distance gate.
    // `other_min` is the best target NO gated name supplies; `warding` the
    // gated name's own reading. The gate is stamped only when the gated
    // target is the one that binds, i.e. nothing else ignores on an equal or
    // better face (a plain family rule keeps rolling either way). A gated
    // entry carrying `no_gate_v36` (Enhanced Knightborn) pins the gate open
    // even when a plain Knightborn is carried beside it.
    let mut other_min = base;
    let mut warding: Option<(i64, f64, f64)> = None;
    let mut no_gate = false;
    let (mut open, mut refused) = (Vec::new(), Vec::new()); // the groups the table forms from within the gate, the plain gated names
    // MOR-07 (rules 3.6): "Spell Resistance" reaches the same primitive; from
    // `EPOCH_73_V36` both names need only a strict majority (D-MOST). Below 73
    // only the 3.5 name exists and keeps the every-model read.
    for name in ["Resistance", "Spell Resistance"] {
        if name == "Spell Resistance" && !rule_on(rules_epoch, EPOCH_73_V36) {
            continue;
        }
        let active = if rule_on(rules_epoch, EPOCH_73_V36) {
            rule_on_most_models(p, p.model_count.max(1), name, false)
        } else {
            rule_on_all_models(p, name)
        };
        if !active || !unit_rule_active(reg, p, name) {
            continue;
        }
        let map = reg.rules_for(&p.game_system);
        let e = map.lookup(&p.faction_folder, name);
        let rs = match e {
            Some(e) => e.param_i("ignore_target", RESISTANCE_TARGET),
            None => RESISTANCE_TARGET,
        };
        let rs_spell = match e {
            Some(e) => e.param_i("ignore_target_spell", RESISTANCE_TARGET_SPELL),
            None => RESISTANCE_TARGET_SPELL,
        };
        put(&mut groups, ignore_group_key(name, ""), if name == "Resistance" { "resistance" } else { name }, rs, false);
        if rs > 0 && (picked.0 == 0 || rs < picked.0) {
            picked.0 = rs;
        }
        if rs_spell > 0 && (picked.1 == 0 || rs_spell < picked.1) {
            picked.1 = rs_spell;
        }
        trace_rule("regen", name, &format!("{}: {name} stamped {rs}+ (spells {rs_spell}+)",
            p.name));
    }
    // The DATA-ALIAS wave itself (main.gd:6642-6652): the carrier walk is
    // `rules_of_primitive`'s (own + item-granted, each name once), the gate
    // and the two thresholds are the table's per-entry reads, the fold is the
    // running MIN. Gated whole by `rule_on` — see the doc above.
    if rule_on(rules_epoch, EPOCH_3_TABLE_RULES) {
        let map = reg.rules_for(&p.game_system);
        let mut raws: Vec<&String> = p.special_rules.iter().collect();
        raws.extend(p.item_grants.iter());
        let mut seen: Vec<String> = Vec::new();
        for raw in raws {
            let n = base_rule_name(raw);
            if n.is_empty()
                || seen.contains(&n)
                || n == "Regeneration"
                || n == "Medical Training"
                || n == "Self-Repair"
                || n == "Resistance"
            {
                continue;
            }
            seen.push(n.clone());
            let Some(e) = map.lookup(&p.faction_folder, &n) else {
                continue;
            };
            // DAT-17b: the flipped "Regeneration Buff" entry is a Utility Buff
            // now; below `EPOCH_73_V36` the old-data replay leg still folds its
            // 5+ onto the carrier, so every recorded corpus stays byte-exact.
            let legacy_regen_buff =
                n == "Regeneration Buff" && !rule_on(rules_epoch, EPOCH_73_V36);
            if e.primitive.as_deref() != Some("Regeneration") && !legacy_regen_buff {
                continue;
            }
            // Wave 3 (epoch 6): "Warding" is Angelic Blessing/Knightborn's
            // word-for-word twin — its registry entry ships with this wave,
            // so a record below `EPOCH_6_TABLE_RULES` keeps NOT seeing it.
            if wave3_alias(&n) {
                if !rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
                    continue;
                }
                trace_rule(
                    "regen",
                    &n,
                    &format!("regen alias on {} — wounds ignored on {}+ (spells {}+)", p.name,
                        e.param_i("ignore_target", 0), e.param_i("ignore_target_spell", 0)),
                );
                trace_stamp(trace73, "regen-alias", &n,
                    &format!("{}: {} stamped {}+ (spells {}+)", p.name, n,
                        e.param_i("ignore_target", 0), e.param_i("ignore_target_spell", 0)));
            }
            if e.param_b("all_models") && !regen_family_on(p, &n, rules_epoch) {
                continue;
            }
            let normal = if legacy_regen_buff {
                REGENERATION_TARGET
            } else {
                e.param_i("ignore_target", 0)
            };
            // MOR-17a: the shared names read their 3.6 spell target (2+) from
            // their own key; below 73 the entry's recorded 4+ stands.
            let gated = warding_rule(&n);
            let spell = if gated && rule_on(rules_epoch, EPOCH_73_V36) {
                e.param_i("ignore_target_spell_v36", e.param_i("ignore_target_spell", normal))
            } else {
                e.param_i("ignore_target_spell", normal)
            };
            // EPOCH 56 GROUNDED PROTECTION — `terrain_within_in > 0` makes the
            // condition the rule's whole point: hold the target ASIDE (the
            // tuple's pending tail) for `sim::ctx_live`'s per-save-moment
            // resolution on the snapshot's `in_cover` — the Shielded family's
            // terrain-pending shape. Below 52 the flat fold replays unchanged.
            // #2613 (EPOCH_75_TABLE_FIXES): a once-per-game entry is held aside for the live latch.
            if rule_on(rules_epoch, crate::acts::EPOCH_75_TABLE_FIXES) && e.param_i("uses_per_game", 0) > 0 {
                if normal > 0 && (feat == 0 || normal < feat) {
                    feat = normal;
                    pending_notes[3] = crate::rules::intern(&n);
                }
                continue;
            }
            if rule_on(rules_epoch, EPOCH_56_GROUNDED_PROTECTION)
                && e.param_f("terrain_within_in", 0.0) > 0.0
            {
                if normal > 0 && (picked.2 == 0 || normal < picked.2) {
                    picked.2 = normal;
                    pending_notes[..3].copy_from_slice(&[
                        crate::rules::intern(&format!("{n}: within {}\" of terrain -> Regeneration {normal}+", e.param_f("terrain_within_in", 0.0) as i64)),
                        crate::rules::intern(&format!("{n}: in the open -> no Regeneration")),
                        crate::rules::intern(&n),
                    ]);
                }
                if spell > 0 && (picked.3 == 0 || spell < picked.3) {
                    picked.3 = spell;
                }
                continue;
            }
            if normal > 0 && (picked.0 == 0 || normal < picked.0) {
                picked.0 = normal;
            }
            if spell > 0 && (picked.1 == 0 || spell < picked.1) {
                picked.1 = spell;
            }
            named = named || (normal > 0 && regeneration_group(&n, e.param_s("upgrades")));
            // the table names the Regeneration group "regeneration" for every form of it (the rule, its Aura / Buff forms)
            let key = ignore_group_key(&n, e.param_s("upgrades"));
            put(&mut groups, key.clone(), if key == "Regeneration" { "regeneration" } else { &n }, normal, gated);
            if gated && !(rule_on(rules_epoch, EPOCH_73_V36) && e.param_b("no_gate_v36")) {
                refused.push((key.clone(), n.clone(), e.param_f("ignore_over_in", 9.0), e.param_f("ignore_over_in_charge", 6.0)));
            } else {
                put(&mut open, key.clone(), &n, normal, false);
            }
            if gated {
                if normal > 0 {
                    warding = Some((
                        normal,
                        e.param_f("ignore_over_in", 0.0),
                        e.param_f("ignore_over_in_charge", 0.0),
                    ));
                    if rule_on(rules_epoch, EPOCH_73_V36) && e.param_b("no_gate_v36") {
                        no_gate = true;
                    }
                }
            } else if normal > 0 && (other_min == 0 || normal < other_min) {
                other_min = normal;
            }
        }
    }
    // MOR-17a: the distance gates are a 3.6 reading — below 73 the stamp stays 0.0.
    // From `EPOCH_84_IGNORE_GROUPS` the gate also rides a gated rule that is NOT the best ignore: it shuts that rule's own group (`Ctx::regen_gated`)
    // and leaves the others rolling (`dice::regen_batch`). Below 84 (and for the gated rule alone) the old stamp stays.
    let groups_on = rule_on(rules_epoch, crate::acts::EPOCH_84_IGNORE_GROUPS);
    let mut gates = (0.0, 0.0);
    if rule_on(rules_epoch, EPOCH_73_V36) && !no_gate {
        if let Some((normal, over, charge)) = warding {
            if other_min == 0 || normal < other_min || groups_on {
                gates = (over, charge);
            }
        }
    }
    // lines only: a pinned-open group a plain gated name won keeps its target; from within the gate the table names the form left in it
    let mut open_name = (0.0, 0.0, "", "");
    for (key, name, over, charge) in refused.iter().filter(|_| no_gate) {
        let won = groups.iter().find(|g| g.0 == *key && g.1 == *name);
        if let (Some(g), Some(o)) = (won, open.iter().find(|o: &&(String, String, i64, bool)| o.0 == *key)) {
            if o.2 == g.2 && o.1 != g.1 {
                open_name = (*over, *charge, crate::rules::intern(name), crate::rules::intern(&o.1));
            }
        }
    }
    let mut grouped = if groups_on { lay_out_groups(groups) } else { ([0; 4], [""; 4], [false; 4]) };
    // the flags only where they mean something: a gate is stamped and another group rolls beside the gated one
    if gates == (0.0, 0.0) || grouped.0.iter().filter(|&&t| t > 0).count() < 2 {
        grouped.2 = [false; 4];
    }
    (picked.0, picked.1, picked.2, picked.3, gates.0, gates.1, feat, named, grouped, pending_notes, open_name)
}

/// `ignore_group_key`: forms of ONE wound-ignore rule (an Enhanced / Boost / Aura / Buff form, an entry that upgrades
/// another) share a key and make one roll; differently named rules keep their own key. Regeneration, its Aura / Buff forms and Medical
/// Training are one group.
pub(crate) fn ignore_group_key(name: &str, upgrades: &str) -> String {
    if !upgrades.is_empty() {
        return upgrades.to_string();
    }
    let lower = name.to_lowercase();
    if lower.starts_with("regeneration") || lower == "medical training" {
        return "Regeneration".into();
    }
    match lower.as_str() {
        "self-repair" => return "Self-Repair".into(),
        "resistance" => return "Resistance".into(),
        _ => {}
    }
    let mut key = name.strip_prefix("Enhanced ").unwrap_or(name);
    while let Some(k) = [" Aura", " Buff", " Boost"].iter().find_map(|suf| key.strip_suffix(suf)) {
        key = k;
    }
    key.to_string()
}

/// The most-models trace (`regen_most_name`, GF/AoF Core Rules v3.6.1 p.2, Regeneration) names the best group's rule when it is a "most models" name and
/// not every model carries it.
fn regen_most_name(p: &Profile, groups: &RegenGroups, rules_epoch: u32) -> &'static str {
    let best = (0..4).filter(|&i| groups.0[i] > 0).min_by_key(|&i| (groups.0[i], i));
    let Some(i) = best else { return "" };
    let raw = groups.1[i];
    let shown = match raw { "regeneration" => "Regeneration", "self-repair" => "Self-Repair", "resistance" => "Resistance", o => o };
    if regen_most_models(rules_epoch).contains(&shown) && regen_family_on(p, shown, rules_epoch) && !rule_on_all_models(p, shown) {
        crate::rules::intern(shown)
    } else {
        ""
    }
}

/// The ignore groups' targets and the rule names that supply them, as `Ctx::regen_groups` / `Ctx::regen_names` carry them.
type RegenGroups = ([i64; 4], [&'static str; 4], [bool; 4]);
/// `Ctx::regen_open_name`: (shot gate, charge gate, the plain gated name, the form named from within the gate).
pub type OpenName = (f64, f64, &'static str, &'static str);
/// `regen_targets`' answer, in `ctx_for`'s field order (targets, pending, gates, feat, named, groups, notes, open name).
type RegenStamp = (i64, i64, i64, i64, f64, f64, i64, bool, RegenGroups, [&'static str; 4], OpenName);

/// Does this rule belong to the group named Regeneration?
pub(crate) fn regeneration_group(name: &str, upgrades: &str) -> bool {
    ignore_group_key(name, upgrades) == "Regeneration"
}

/// The roll order of the ignore groups (`lay_out_groups`) is Regeneration first, then the most generous target, then the name,
/// laid out as `Ctx::regen_groups` (slot 0 Regeneration, slots 1..3 the others, extras folded into the last).
fn lay_out_groups(mut groups: Vec<(String, String, i64, bool)>) -> RegenGroups {
    let mut out = [0i64; 4];
    let mut names = [""; 4];
    let mut gated = [false; 4];
    if let Some(i) = groups.iter().position(|g| g.0 == "Regeneration") {
        let g = groups.remove(i);
        (out[0], names[0], gated[0]) = (g.2, crate::rules::intern(&g.1), g.3);
    }
    groups.sort_by(|a, b| a.2.cmp(&b.2).then_with(|| a.0.cmp(&b.0)));
    for (n, g) in groups.iter().enumerate() {
        let slot = 1 + n.min(2);
        if out[slot] == 0 || g.2 < out[slot] {
            (out[slot], names[slot], gated[slot]) = (g.2, crate::rules::intern(&g.1), g.3);
        }
    }
    (out, names, gated)
}

/// The SHOOTING leg's three die params (`ap_bonus`/`hit_bonus`/`low_roll_max`)
/// off the carried rule's own registry entry — "Unpredictable" first, then the
/// alias "Unpredictable Shooter" (the flag order in `unpredictable_shooting_params`),
/// defaults 1/1/3 for `ap_bonus`, `hit_bonus` and `low_roll_max` respectively.
fn unpredictable_shooting_params(reg: &mut Registries, p: &Profile) -> (i64, i64, i64) {
    for name in ["Unpredictable", "Unpredictable Shooter"] {
        if has_exact_rule(&p.special_rules, name) && unit_rule_active(reg, p, name) {
            let map = reg.rules_for(&p.game_system);
            if let Some(e) = map.lookup(&p.faction_folder, name) {
                return (
                    e.param_i("ap_bonus", 1),
                    e.param_i("hit_bonus", 1),
                    e.param_i("low_roll_max", 3),
                );
            }
        }
    }
    (1, 1, 3)
}

/// Block B13 — `retaliate_hits_per_wound`, gated by
/// `unit_rule_active`: 0 when the unit
/// does not carry the rule for its (system, faction). The scale is the rating
/// (`maxi(1, rating)` — a bare "Retaliate" lashes back ONE hit per wound); the
/// registry's `hits_per_wound` knob overrides only when NUMERIC. The shipped
/// entries carry the string "X" = "the rule's own rating", and a non-numeric
/// string falls back to the rating, so a missing map keeps
/// the shipped wave-7 hardcoding byte-identical.
fn retaliate_hits_per_wound(reg: &mut Registries, p: &Profile) -> i64 {
    if !unit_rule_active(reg, p, "Retaliate") {
        return 0;
    }
    let rating = unit_rating(&p.special_rules, "Retaliate").max(1);
    let map = reg.rules_for(&p.game_system);
    let Some(e) = map.lookup(&p.faction_folder, "Retaliate") else { return rating };
    match e.params.get("hits_per_wound") {
        Some(serde_json::Value::Number(n)) => n.as_f64().map(|f| f as i64).unwrap_or(rating).max(1),
        Some(serde_json::Value::String(s)) => s.trim().parse::<i64>().map(|v| v.max(1)).unwrap_or(rating),
        _ => rating,
    }
}

/// Block C4 — the death-half of `Deathstrike` / `Self-Destruct`
/// (`death_hits_per_kill`): each rule pays
/// `maxi(rating, 1)` hits PER MODEL KILLED this strike phase, so one unit
/// stamps the SUM of both literals, each gated by `unit_rule_active` — a
/// faction whose map fields neither stays silent (the shipped maps field
/// Deathstrike only in gf goblin_reclaimers/infected_colonies and aof
/// kingdom_of_angels, Self-Destruct only in gf alien_hives/ratmen_clans).
/// The rating is the rule's own ("Deathstrike(2)" -> 2, a bare name -> 1),
/// the `retaliate_hits_per_wound` read; the registry's `rating` param is the
/// string "X" = the rule's own rating, so no knob override exists here.
fn death_hits_per_kill(reg: &mut Registries, p: &Profile) -> i64 {
    let mut hits = 0;
    for name in ["Deathstrike", "Self-Destruct"] {
        if unit_rule_active(reg, p, name) {
            hits += unit_rating(&p.special_rules, name).max(1);
        }
    }
    hits
}

/// Block C4 — the survival half's stamp, `self_destruct_rating` for
/// `sim::self_destruct_post_melee`: the rule's own `maxi(rating, 1)` off a registry-gated
/// "Self-Destruct" entry — 0 when the unit carries none. The table's per-member
/// loop names ONLY "Self-Destruct": Deathstrike dies in melee
/// and pays there, it never detonates after surviving, so this is the single
/// literal read and not `death_hits_per_kill`'s two-literal sum.
fn self_destruct_rating(reg: &mut Registries, p: &Profile) -> i64 {
    if !unit_rule_active(reg, p, "Self-Destruct") {
        return 0;
    }
    unit_rating(&p.special_rules, "Self-Destruct").max(1)
}

/// Rules 3.6 (`EPOCH_73_V36`) — the Brace a profile carries: a Brace(X) WEAPON, else a UNIT rule the map
/// resolves to the Brace primitive ("Brace in Melee": its `rating`, or the printed X). `(book name, X)`.
/// Twin: `AiEv.brace_unit_rule`.
fn brace_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Option<(String, i64)> {
    if !rule_on(rules_epoch, EPOCH_73_V36) {
        return None;
    }
    if let Some(w) = p.weapons.iter().find(|w| weapon_has(w, "Brace")) {
        return Some(("Brace".to_string(), weapon_rating(w, "Brace").max(1)));
    }
    let hit = rules_of_primitive(reg, p, "Brace").into_iter().next()?;
    let x = unit_param_i(reg, p, &hit.name, "rating", 0).max(unit_rating(&p.special_rules, &hit.name));
    Some((hit.name, x.max(1)))
}

/// The models of `p` that carry its Brace (`EPOCH_166_BRACE_STACKS`): the counts of its Brace weapons (each at
/// least 1), capped at the model count; every model when the Brace is a unit rule (Brace in Melee); 0 without one.
fn brace_carriers_of(reg: &mut Registries, p: &Profile) -> i64 {
    match brace_weapon_carriers(p) {
        0 if rules_of_primitive(reg, p, "Brace").is_empty() => 0,
        0 => p.model_count.max(1),
        weapons => weapons.min(p.model_count.max(1)),
    }
}

/// The models of `p` whose weapons carry Brace: the counts of its Brace weapons (each at least 1), uncapped (the caller
/// caps it at the model count or the living models); 0 without a Brace weapon.
fn brace_weapon_carriers(p: &Profile) -> i64 {
    p.weapons.iter().filter(|w| weapon_has(w, "Brace")).map(|w| w.count.max(1)).sum()
}

/// `UnitStatic::parry_weapons` (`EPOCH_75_TABLE_FIXES`, `parry_weapons_of`): one entry
/// per melee weapon with a `Parry(X)` rating, its `count` floored at 1; none when the unit rule rates.
fn parry_weapons_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Vec<(i64, i64)> {
    if !rule_on(rules_epoch, EPOCH_75_TABLE_FIXES)
        || (unit_rule_active(reg, p, "Parry") && unit_rating(&p.special_rules, "Parry") > 0) {
        return Vec::new();
    }
    p.weapons.iter().filter(|w| w.range <= 0.0)
        .map(|w| (weapon_rating(w, "Parry"), w.count.max(1)))
        .filter(|&(x, _)| x > 0)
        .collect()
}

/// `AiEv.ctx_for` ai_ev.gd:135-165. `models` stays at the live-unit reading;
/// `sim::ctx_of` overwrites it with the snapshot's `alive` on every call.
fn ctx_for(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Ctx {
    // The record's own epoch answers every registry read below (the 3.6 folder
    // aliases stay off below `EPOCH_93_DANGER_RULES_RIDER`, byte-exact).
    reg.set_rules_epoch(rules_epoch);
    let trace73 = rule_on(rules_epoch, EPOCH_73_V36) && crate::mv::plain_memo::trace_rules_on();
    let (armor, armor_by_defense) = armor_rule(reg, p, rules_epoch);
    let morale_bonus = if unit_rule_active(reg, p, "Banner") {
        let map = reg.rules_for(&p.game_system);
        match map.lookup(&p.faction_folder, "Banner") {
            Some(e) => e.param_i("morale_bonus", BANNER_MORALE_BONUS),
            None => BANNER_MORALE_BONUS,
        }
    } else {
        0
    };
    // `EPOCH_75_TABLE_FIXES`: the estimate reads the whole Banner-family share (rating excluded),
    // `AiEv.ctx_for`'s own read from 73 (`morale_bonus_of - morale_rating_of`); 74 and below keep Banner-only.
    let fixes75 = rule_on(rules_epoch, EPOCH_75_TABLE_FIXES);
    let morale_bonus = if fixes75 {
        let (rest, bravery) = banner_family_of(reg, p, rules_epoch);
        rest + bravery
    } else {
        morale_bonus
    };
    let bravery_bonus = if fixes75 { bravery_aura_share(reg, p) } else { 0 };
    // EPOCH_39_MORALE_RATING — the split the rules-must-log line reads. The
    // EV `morale_bonus` above keeps the table's own Banner-only reading
    // (ai_ev.gd:142-143); the ROLLED test adds the rating through the
    // capture stamp, and this field only names it.
    let morale_rating = morale_rating_stamp(reg, p, rules_epoch);
    // MOR-09 Valiant — the family share the band gate may remove; trace the
    // majority keep-on (rules-must-log, the `regen_family_on` shape).
    let mut valiant_bonus = valiant_bonus_of(reg, p, &p.special_rules, rules_epoch);
    for hero in &p.attached_hero_rules {
        valiant_bonus = valiant_bonus.max(valiant_bonus_of(reg, p, hero, rules_epoch));
    }
    if has_special_rule(&p.special_rules, "Valiant") && rule_on(rules_epoch, EPOCH_73_V36)
        && rule_on_most_models(p, p.model_count.max(1), "Valiant", false)
        && !rule_on_all_models(p, "Valiant") {
        trace_rule("valiant", "Valiant", &format!("most models of {} carry Valiant: a joined hero without it does not switch it off", p.name));
    }
    // Wave 4 — "Machine-Fog Boost": the printed unconditional form of
    // Machine-Fog's own -1 (folds into `evasive`, below; the base entry's
    // conditional alias leg stands down so the two never stack).
    // The majority gate (army books 3.6.1) from `EPOCH_199_MARK_GRANTS`; every model below it.
    let evasive_form = |base: &str, form: &str| [base, form].iter().all(|r| {
        if rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
            rule_on_most_models(p, p.model_count.max(1), r, false)
        } else {
            rule_on_all_models(p, r)
        }
    });
    let machine_fog_boost = rule_on(rules_epoch, EPOCH_6_TABLE_RULES) && evasive_form("Machine-Fog", "Enhanced Machine-Fog");
    // Wave 4 (rules-wave4-boostbases2) — "Empyrean Spirit Boost" is the
    // aof/ghostly_undead twin of the same shape: the printed unconditional
    // form of Empyrean Spirit's own -1 ("enemies attacking them always get -1
    // to hit"), its OWN Evasive-primitive entry, behind the FROZEN
    // `EPOCH_7_TABLE_RULES`. The base entry's conditional Stealth alias leg
    // stands down so the two never stack.
    let empyrean_spirit_boost =
        rule_on(rules_epoch, EPOCH_7_TABLE_RULES) && evasive_form("Empyrean Spirit", "Enhanced Empyrean Spirit");
    // The Boost that is the reason `evasive` is on, if any — the dice seams'
    // rules-must-log name ("" = none). Epoch 6 before epoch 7: a carrier can
    // only ever hold one of these two (different systems and factions).
    let evasive_boost = if machine_fog_boost {
        "Enhanced Machine-Fog"
    } else if empyrean_spirit_boost {
        "Enhanced Empyrean Spirit"
    } else {
        ""
    };
    // Wave 4 (port-entrenched) — below the FROZEN gate the OLD unconditional
    // fold stays byte-identical; AT 7 the walk splits (main.gd:5694-5702).
    let mut hit = Ctx { hit_rules_add: rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS), ..Default::default() };
    let (stealth_alias_penalty, stealth_alias_over_in, stealth_alias_applies_charged, stealth_alias_near_terrain, stealth_alias_name, stationary_alias_penalty, stationary_alias_over_in, stationary_alias_name) =
        if hit.hit_rules_add {
            stamp_hit_rules(&mut hit, reg, p, if machine_fog_boost { "Machine-Fog" } else if empyrean_spirit_boost { "Empyrean Spirit" } else { "" }, rules_epoch);
            Default::default()
        } else if rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
            let skip = if machine_fog_boost { "Machine-Fog" }
                else if empyrean_spirit_boost { "Empyrean Spirit" } else { "" };
            let (ap, ao, ac, near, an) = stealth_alias_split_walk(reg, p, skip, false, rules_epoch);
            let (sp, so, _, sn) = stationary_alias_of(reg, p, rules_epoch);
            (ap, ao, ac, near, an, sp, so, sn)
        } else {
            let (ap, ao, ac, an) = if machine_fog_boost { stealth_alias_of_excluding(reg, p, "Machine-Fog", rules_epoch) }
                else if empyrean_spirit_boost { stealth_alias_of_excluding(reg, p, "Empyrean Spirit", rules_epoch) }
                else { stealth_alias_of(reg, p, rules_epoch) };
            (ap, ao, ac, false, an, 0, 0.0, "")
        };
    trace_stamp(trace73 && stealth_alias_penalty != 0, "stealth-alias-stamp", "Stealth",
        &format!("{}: Stealth alias stamped -{} to hit", p.name, stealth_alias_penalty));
    let stealth_alias_unmoved = stealth_alias_penalty > 0
        && reg.rules_for(&p.game_system).lookup(&p.faction_folder, stealth_alias_name).is_some_and(|e| e.param_b("unmoved"));
    // WAVE 3 — the family's DATA-ALIAS amounts, gated on the FROZEN
    // `EPOCH_6_TABLE_RULES`: an `rules_epoch: 5` record (the Gen-3 fleet's
    // window) reads zeros and replays byte-exact; the stamp IS the gate.
    let (fortified_boost_ap, fortified_alias_ap, fortified_alias_over_in, fortified_boost_name, fortified_alias_name) =
        if rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
            let fa = fortified_alias_of(reg, p, rules_epoch);
            (fa.boost_ap, fa.alias_ap, fa.alias_over_in, crate::rules::intern(&fa.boost_name), crate::rules::intern(&fa.alias_name))
        } else {
            (0, 0, 0.0, "", "")
        };
    trace_stamp(trace73 && fortified_alias_ap != 0, "fortified-alias", "Fortified",
        &format!("{}: Fortified alias stamped -{} AP over {}", p.name, fortified_alias_ap, fortified_alias_over_in));
    let fighter_scope = rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)
        && matches!(crate::rules::book(&p.game_system).system, "gf" | "aof");
    let upr_shooting = (has_exact_rule(&p.special_rules, "Unpredictable")
        && unit_rule_active(reg, p, "Unpredictable"))
        || (has_exact_rule(&p.special_rules, "Unpredictable Shooter")
            && unit_rule_active(reg, p, "Unpredictable Shooter"));
    // The rule's name for the table's line, in `_solo_unpredictable_rule`'s order (the generic spelling first).
    let upr_name: &'static str = if has_exact_rule(&p.special_rules, "Unpredictable") && unit_rule_active(reg, p, "Unpredictable") {
        "Unpredictable"
    } else if upr_shooting {
        "Unpredictable Shooter"
    } else {
        ""
    };
    let (upr_ap_bonus, upr_hit_bonus, upr_low_roll_max) = if upr_shooting {
        unpredictable_shooting_params(reg, p)
    } else {
        (1, 1, 3)
    };
    let regen_targets = regen_targets(reg, p, rules_epoch, trace73);
    // Block C2 — the melee/charge leg of the Shot Modifier family (see the
    // `Ctx` fields). The name list IS the port: these three are exactly the
    // family's entries with no runtime gate, and naming them one by one keeps
    // the rest of the primitive (Precision Feat, ...) uncredited — #489's
    // lesson. The two runtime-gated shooters ride `shot_modifier_runtime_of`
    // below; Grounded Precision's `all_attacks` melee half is consumed at the
    // melee seam itself (dice.rs::melee_hit_target).
    let (mut melee_hit_bonus, mut melee_hit_bonus_charge) = (0, 0);
    let (mut precision_charge_base, mut precision_fighter_base) = (false, false);
    let (mut melee_hit_notes, mut melee_hit_notes_n) = ([("", 0i64, false); 4], 0usize);
    for (name, charge_only) in [
        ("Good Fighter", false),
        ("Precision Fighter Aura", false),
        ("Precision Charge Aura", true),
        ("Precision Fighter", false),
        ("Precision Charge", true),
    ] {
        if !unit_rule_active(reg, p, name) || precision_base_stands_down(p, name, rules_epoch) {
            continue;
        }
        let map = reg.rules_for(&p.game_system);
        let Some(e) = map.lookup(&p.faction_folder, name) else {
            continue;
        };
        let hb = e.param_i("hit_bonus", 0);
        trace_stamp(trace73 && hb != 0, "shot-modifier", name,
            &format!("{}: {} stamped +{} melee", p.name, name, hb));
        if hb != 0 && melee_hit_notes_n < melee_hit_notes.len() {
            melee_hit_notes[melee_hit_notes_n] = (name, hb, charge_only);
            melee_hit_notes_n += 1;
        }
        match name {
            "Precision Charge" => precision_charge_base = true,
            "Precision Fighter" => precision_fighter_base = true,
            _ => {}
        }
        if charge_only {
            melee_hit_bonus_charge += hb;
        } else {
            melee_hit_bonus += hb;
        }
    }
    // Block C5 — Instinctive's carried amount, off the rule's own literal and
    // its registry params (`unit_rules_of_primitive(shooter, "Instinctive")`'s
    // `hit_bonus`, default 1 — main.gd:5780-5782). The closest-target GATE is
    // positional and lives in `sim::instinctive_applies`.
    let instinctive_hit_bonus = if unit_rule_active(reg, p, "Instinctive") {
        match reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Instinctive") {
            Some(e) => e.param_i("hit_bonus", 1),
            None => 1,
        }
    } else {
        0
    };
    let ranged_shroud = ranged_shroud_params(reg, p, rules_epoch, None);
    if trace73 {
        if let Some((_, [pen, floor])) = ranged_shroud {
            trace_stamp(true, "ranged-shrouding", "Ranged Shrouding",
                &format!("{}: Ranged Shrouding stamped -{}\" range, floor {}in", p.name, pen, floor));
        }
    }
    // Wave 3 — the family's two runtime-gated shooting members (see
    // `shot_modifier_runtime_of`); `moved_this_round` keeps its default true
    // until sim.rs's volley site stamps the act-scope flag over it.
    let (mobile_artillery_hit, mobile_artillery_over_in, grounded_precision_hit) =
        shot_modifier_runtime_of(reg, p, rules_epoch);
    let shot_mod_notes = shot_mod_notes_of(reg, p, rules_epoch);
    let shielded_alias = shielded_alias_of(reg, p, rules_epoch);
    if trace73 {
        if let Some((kind, terrain)) = shielded_alias {
            trace_stamp(true, "shielded-alias", "Shielded",
                &format!("{}: Shielded alias stamped {:?} (terrain {})", p.name, kind, terrain));
        }
    }
    // EPOCH_54_DEFENSE_RATING — the rating kind's magnitude rides the SAME
    // stamp (`Ctx::shielded_rating`): the table's `maxi(rating, 0)` off the
    // rule's own rating (main.gd:5592). The walk already proved the rating
    // parses > 0, so the re-read answers the same number here.
    let shielded_rating =
        if shielded_alias.as_ref().is_some_and(|(a, _)| *a == ShieldedAlias::DefenseRating) {
            unit_rating(&p.special_rules, "Defense")
        } else {
            0
        };
    // EPOCH_73_V36 — rules 3.6: a shot at an Aircraft is also -N to hit (the map's new key).
    let aircraft_hit_penalty = if rule_on(rules_epoch, EPOCH_73_V36) && unit_rule_active(reg, p, "Aircraft") {
        reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Aircraft")
            .map_or(0, |e| e.param_i("target_hit_penalty", 0))
    } else {
        0
    };
    // MEL-12 (`EPOCH_73_V36`) — Regenerative Strength pays in token dice, not attacks;
    // keyed on the rule NAME so every other Growth Markers rule keeps its payout.
    let growth_wounds_not_attacks = rule_on(rules_epoch, crate::acts::EPOCH_73_V36)
        && unit_rule_active(reg, p, "Regenerative Strength");
    // The Artillery hit modifiers' own params (dead-parameter recount
    // 2026-09-15), behind the FROZEN `EPOCH_7_TABLE_RULES` like the
    // neighbouring Indirect param read: below 7 the Options stay None and
    // every earlier replay keeps the constants byte-exact.
    let artillery_entry = if rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
        reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Artillery")
    } else {
        None
    };
    let artillery_shooter_hit_bonus =
        artillery_entry.as_ref().map(|e| e.param_i("shooter_hit_bonus", 1));
    let artillery_target_hit_penalty =
        artillery_entry.as_ref().map(|e| e.param_i("target_hit_penalty", 2));
    let v36_artillery = artillery_entry.as_ref().filter(|_| rule_on(rules_epoch, crate::acts::EPOCH_73_V36));
    let artillery_shooter_over_in = v36_artillery.map_or(0.0, |e| e.param_f("shooter_over_in", 0.0));
    let artillery_shooter_needs_hold = v36_artillery.is_some_and(|e| e.param_b_or("shooter_requires_hold", false));
    // SHO-06 (rules 3.6): the target-side leg reads its own keys only at the gate; below 73 the
    // three fields stay None/0.0/false and the old over-9" -2 leg is untouched.
    let artillery_target_hit_penalty_v36 =
        v36_artillery.map(|e| e.param_i("target_hit_penalty_v36", 1));
    let artillery_target_over_in = v36_artillery.map_or(0.0, |e| e.param_f("target_over_in", 0.0));
    let artillery_target_most_models = v36_artillery.is_some()
        && rule_on_most_models(p, p.model_count.max(1), "Artillery", false);
    // Unit-wide Counter aliases strip one Impact roll per living model. Keep
    // the older weapon-only stamp unchanged for recordings before epoch 65.
    let counter_unit_reduction = if rule_on(rules_epoch, EPOCH_65_MELEE_TRUTH) {
        let map = reg.rules_for(&p.game_system);
        p.special_rules.iter().chain(p.item_grants.iter()).find_map(|raw| {
            map.lookup(&p.faction_folder, &base_rule_name(raw))
                .filter(|e| e.primitive.as_deref() == Some("Counter"))
                .map(|e| e.param_i("impact_reduction_per_model", 1))
        })
    } else {
        None
    };
    // Rules 3.6 (`EPOCH_73_V36`) — a Brace(X) weapon bearer blunts a charge: the unit takes X Impact dice off ONCE,
    // however many models carry it; from `EPOCH_166_BRACE_STACKS` every carrier's X counts (`Ctx::brace_cut`).
    let brace = brace_of(reg, p, rules_epoch);
    let brace_carriers = if rule_on(rules_epoch, EPOCH_166_BRACE_STACKS) { brace_carriers_of(reg, p) } else { 1 };
    // AIG-G2 (`EPOCH_73_V36`): Unwieldy is a WEAPON rule, but the strike order is per unit, so the unit
    // strikes last only when EVERY melee weapon it carries has it; a mix keeps the normal order (logged).
    let melee = || p.weapons.iter().filter(|w| w.range <= 0.0 && w.count > 0);
    let (melee_weapons, unwieldy_weapons) = (melee().count(), melee().filter(|w| weapon_has(w, "Unwieldy")).count());
    // Rules 3.6 (`EPOCH_73_V36`) — `Parry(X)`'s dice per living carrier model.
    let parry_dice = if rule_on(rules_epoch, EPOCH_73_V36) {
        let by_name = if unit_rule_active(reg, p, "Parry") { unit_rating(&p.special_rules, "Parry") } else { 0 };
        if by_name > 0 {
            by_name
        } else {
            p.weapons.iter().filter(|w| w.range <= 0.0).map(|w| weapon_rating(w, "Parry")).max().unwrap_or(0)
        }
    } else {
        0
    };
    // SHO-17 — the family walk's rules-must-log answer; `guarded` below shares it.
    let guarded_name = if guarded_family_on(p, "Guarded", rules_epoch) { "Guarded" }
        else if guarded_family_on(p, "Versatile Defense", rules_epoch) { "Versatile Defense" }
        else if rule_on(rules_epoch, EPOCH_7_TABLE_RULES) && guarded_family_on(p, "Sturdy", rules_epoch) { "Sturdy" }
        else if rule_on(rules_epoch, EPOCH_13_WHO_WINS) && guarded_family_on(p, "Safety Gear", rules_epoch) { "Safety Gear" }
        else if rule_on(rules_epoch, EPOCH_13_WHO_WINS) && guarded_family_on(p, "Tenacious", rules_epoch) { "Tenacious" }
        else { "" };
    // SHO-19 / SHO-19b — the Versatile Expert and Enhanced Watchborn spellings pin the pick's
    // distance gate open from `EPOCH_73_V36`; the map entry owns the `no_gate_v36` switch,
    // so the old data stays old.
    let versatile_no_gate = rule_on(rules_epoch, EPOCH_73_V36) && {
        let map = reg.rules_for(&p.game_system);
        p.special_rules.iter().chain(p.item_grants.iter()).any(|raw| {
            let n = base_rule_name(raw);
            (n == "Versatile Expert" || n == "Enhanced Watchborn" || n == "Enhanced Versatile Warrior"
                || (n == "Enhanced Exotic Gear" && rule_on(rules_epoch, crate::acts::EPOCH_176_SPINOFF_ROWS)))
                && map.lookup(&p.faction_folder, &n).is_some_and(|e| e.param_b("no_gate_v36"))
        })
    };
    // EPOCH_96_PARITY_BATCH: Enhanced Vinci Tech on a Vinci Tech bearer makes the one pick "always".
    let versatile_no_gate = versatile_no_gate || (rule_on(rules_epoch, crate::acts::EPOCH_96_PARITY_BATCH)
        && unit_rule_active(reg, p, "Enhanced Vinci Tech") && unit_rule_active(reg, p, "Vinci Tech"));
    let versatile_always = versatile_no_gate && rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)
        && ["Enhanced Watchborn", "Enhanced Versatile Warrior", "Enhanced Exotic Gear", "Enhanced Vinci Tech"]
            .iter().any(|n| unit_rule_active(reg, p, n));
    let versatile_closest = {
        let map = reg.rules_for(&p.game_system);
        p.special_rules.iter().chain(p.item_grants.iter()).any(|raw| {
            map.lookup(&p.faction_folder, &base_rule_name(raw))
                .is_some_and(|e| e.primitive.as_deref() == Some("Versatile Attack") && e.param_b("closest"))
        })
    };
    let evasive_on = most_models_family_on(p, "Evasive", rules_epoch) || !evasive_boost.is_empty();
    trace_stamp(trace73 && evasive_on, "evasive-stamp",
        if evasive_boost.is_empty() { "Evasive" } else { evasive_boost },
        &format!("{}: Evasive stamped, -1 to hit", p.name));
    Ctx {
        member_gap_in: None,
        side: 0,
        unit: None,
        granted_reach_in: 0.0,
        quality: p.quality,
        defense: armored_defense(p.defense, armor),
        morale_bonus,
        morale_rating,
        valiant_bonus,
        banner_and_hold: banner_and_hold(reg, p, rules_epoch),
        valiant_always: rule_on(rules_epoch, crate::acts::EPOCH_110_EDITION_361)
            && ["Enhanced Valiant", "Enhanced Hold the Line", "Enhanced Hive Bond"].iter().any(|n| {
                has_special_rule(&p.special_rules, n) && reg.rules_for(&p.game_system).lookup(&p.faction_folder, n).is_some()
            }),
        bravery_bonus,
        tough: unit_rating(&p.special_rules, "Tough").max(1),
        majority_tough: 0,
        models: 1, // placeholder; `_ctx_of` always writes the snapshot's alive
        impact_models: None,
        above_half_strength: false,
        shaken_or_fatigued: false,
        near_terrain: false,
        artillery: has_special_rule(&p.special_rules, "Artillery"),
        artillery_shooter_hit_bonus,
        artillery_target_hit_penalty,
        artillery_shooter_over_in,
        artillery_shooter_needs_hold,
        artillery_target_hit_penalty_v36,
        artillery_target_over_in,
        artillery_target_most_models,
        furious: has_special_rule(&p.special_rules, "Furious"),
        fearless: if rule_on(rules_epoch, EPOCH_65_MELEE_TRUTH) {
            rule_on_all_models(p, "Fearless")
        } else {
            has_special_rule(&p.special_rules, "Fearless")
        },
        fear: unit_rating(&p.special_rules, "Fear"),
        no_retreat: unit_rule_active(reg, p, "No Retreat"),
        // AoF Eternal Wardens v3.6.1, Unpredictable Fighter. Older recordings tested the whole chain.
        fighter_scope,
        unpredictable: (if fighter_scope {
            has_special_rule(&p.special_rules, "Unpredictable Fighter")
        } else {
            rule_on_all_models(p, "Unpredictable Fighter")
        })
            || (has_exact_rule(&p.special_rules, "Unpredictable")
                && unit_rule_active(reg, p, "Unpredictable")),
        // The SHOOTING leg, `_solo_unpredictable_rule(striker, false)`'s own
        // two branches (:5406/:5409-5410) — see `upr_shooting` above. The
        // melee-only "Unpredictable Fighter" is never consulted here.
        unpredictable_shooting: upr_shooting,
        unpredictable_name: upr_name,
        armor_line: if armor >= crate::combat::BEST_HIT_TARGET && armor < p.defense { armor } else { 0 },
        armor_by_defense,
        // The die's three params come off the carried rule's own registry
        // entry (defaults 1/1/3, the table's `unpredictable_fighter_effect`).
        unpredictable_ap_bonus: upr_ap_bonus,
        unpredictable_hit_bonus: upr_hit_bonus,
        unpredictable_low_roll_max: upr_low_roll_max,
        // The table asks the whole joined chain (`_solo_joined_chain`
        // main.gd:16677). The port sees an attached hero only as a list of rule
        // NAMES, so the primitive layer answers for the unit itself and an exact
        // name answers for the heroes — an alias carried ONLY by a hero is the
        // one case this misses, and it is named in `resolve_melee_with_tray`.
        unwieldy: !rules_of_primitive(reg, p, "Unwieldy").is_empty()
            || p.attached_hero_rules.iter().any(|hr| has_exact_rule(hr, "Unwieldy"))
            || (rule_on(rules_epoch, EPOCH_73_V36) && unwieldy_weapons > 0 && unwieldy_weapons == melee_weapons),
        unwieldy_mixed: rule_on(rules_epoch, EPOCH_73_V36) && unwieldy_weapons > 0 && unwieldy_weapons < melee_weapons,
        impact: unit_rating(&p.special_rules, "Impact"),
        heavy_impact: unit_rating(&p.special_rules, "Heavy Impact"),
        impact_bearers: None,
        heavy_impact_bearers: None,
        ravage: unit_rating(&p.special_rules, "Ravage"),
        stealth: stealth_family_on(p, "Stealth", rules_epoch),
        stealth_most_models: stealth_family_on(p, "Stealth", rules_epoch)
            && !rule_on_all_models(p, "Stealth"),
        stealth_grant: false,
        hit_rules_add: hit.hit_rules_add,
        hit_rules: hit.hit_rules,
        stealth_alias_penalty,
        stealth_alias_over_in,
        stealth_alias_name,
        stealth_alias_applies_charged,
        stealth_alias_unmoved,
        // D-STEALTH — the terrain gate rides the FROZEN `EPOCH_60_GROUNDED_STEALTH`:
        // below 57 the stamp stays false and the def builds never consult a
        // terrain read (the old unconditional fold replays byte-exact).
        stealth_alias_near_terrain: rule_on(rules_epoch, EPOCH_60_GROUNDED_STEALTH)
            && stealth_alias_near_terrain,
        stationary_alias_penalty,
        stationary_alias_over_in,
        stationary_alias_name,
        evasive: evasive_on,
        evasive_alias: !evasive_boost.is_empty(),
        evasive_alias_name: evasive_boost,
        evasive_stand_down_name: if empyrean_spirit_boost { "Enhanced Empyrean Spirit" } else { "" },
        melee_evasion: most_models_family_on(p, "Melee Evasion", rules_epoch),
        dodge: unit_rule_active(reg, p, "Dodge") && rule_on_most_models(p, p.model_count, "Dodge", false),
        fortified: rule_on_defence_family(p, "Fortified", rules_epoch)
            && fortified_aura_bearer_live(reg, p, rules_epoch),
        // WAVE 3 — stamped above, behind `EPOCH_6_TABLE_RULES`.
        fortified_boost_ap,
        fortified_alias_ap,
        fortified_alias_over_in,
        fortified_boost_name,
        fortified_alias_name,
        fortified_alias_over9: false,
        guarded_said: false,
        // Guarded OR Versatile Defense — ai_ev.gd:157-158.
        // "Sturdy" (hygiene-wave follow-up): the Guarded family's DATA alias
        // (gf dwarf_guilds + aof dwarves, primitive Guarded, params
        // defense_bonus 1 / over_in 9 — word-for-word Guarded's effect). The
        // table resolves it through the same Guarded machinery
        // (main.gd `_solo_over9_defense_rule`'s data-alias branch), so the
        // twin reads it BY NAME here, behind the frozen
        // `EPOCH_7_TABLE_RULES` — the wave-4 accounting's "no remap" call
        // stands: the registry primitive is untouched, only the name read
        // joins this flag.
        guarded: !guarded_name.is_empty(),
        guarded_name,
        guarded_charge_over_in: 0.0,
        ranged_shrouding: ranged_shroud.is_some(),
        ranged_shroud_unmoved: ranged_shroud.is_some() && shroud_unmoved(reg, p),
        ranged_shroud_penalty_in: ranged_shroud.map_or(SHROUD_RANGE_PENALTY_IN, |s| s.1[0]),
        ranged_shroud_floor_in: ranged_shroud.map_or(SHROUD_FLOOR_IN, |s| s.1[1]),
        ranged_shroud_name: ranged_shroud.map_or("", |s| s.0),
        mobile_artillery_hit,
        mobile_artillery_over_in,
        grounded_precision_hit,
        shot_mod_notes,
        moved_this_round: true,
        strafe_volley: false,
        held: false,
        // Wave 4 (port-entrenched) — the table's own default (never moved).
        moved_round: -1,
        act_moved_round: -1,
        round: 0,
        // Wave 4 (port-quick-readjustment) — the opt-out stamped off the
        // NAME's own registry param (see Ctx::quick_readjustment), only
        // where the name resolves through the Indirect primitive at all.
        quick_readjustment: rule_on(rules_epoch, EPOCH_7_TABLE_RULES)
            && rules_of_primitive(reg, p, "Indirect")
                .iter()
                .any(|h| h.name == "Quick Readjustment")
            && reg
                .rules_for(&p.game_system)
                .lookup(&p.faction_folder, "Quick Readjustment")
                .is_some_and(|e| e.param_b_or("no_moved_penalty", false)),
        shielded: rule_on_defence_family(p, "Shielded", rules_epoch)
            || shielded_alias.as_ref().is_some_and(|(_, pending)| !*pending),
        shielded_note: rule_on_defence_family(p, "Shielded", rules_epoch) && !rule_on_all_models(p, "Shielded"),
        fortified_notes: [
            rule_on_defence_family(p, "Fortified", rules_epoch) && !rule_on_all_models(p, "Fortified"),
            !fortified_boost_name.is_empty() && !rule_on_all_models(p, fortified_boost_name),
            !fortified_alias_name.is_empty() && !rule_on_all_models(p, fortified_alias_name),
        ],
        grounded_defense: rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)
            && rule_on_most_models(p, p.model_count.max(1), "Grounded Defense", false)
            && unit_rule_active(reg, p, "Grounded Defense"),
        shielded_alias: shielded_alias.map_or(ShieldedAlias::None, |(a, _)| a),
        shielded_rating,
        // §2.4 — see the Ctx field's doc: the suppression rides a STAMPED
        // flag, gated at the FROZEN `EPOCH_13_WHO_WINS`, never inferred at
        // resolve time (an epoch-12 record carries the same alias).
        sturdy_boost_gates_guarded: rule_on(rules_epoch, EPOCH_13_WHO_WINS)
            && shielded_alias.as_ref().is_some_and(|(a, _)| a.is_sturdy_kind()),
        in_cover: false,
        near_measured: None,
        #[cfg(any(test, debug_assertions))]
        near_stale: false,
        screened: false,
        // Epoch 13 records count Counter melee-weapon bearers, capped at model
        // count; epoch 65 also recognizes a unit-wide Counter primitive alias.
        // `sim::ctx_of` scales the stamped count to living models. Earlier
        // recordings retain their original weapon-only or hard-zero count.
        counter_models: if rule_on(rules_epoch, EPOCH_73_V36) {
            0
        } else if counter_unit_reduction.is_some() {
            p.model_count.max(0)
        } else if rule_on(rules_epoch, EPOCH_13_WHO_WINS) {
            p.weapons.iter().filter(|w| w.range <= 0.0 && weapon_has(w, "Counter")).map(|w| w.count.max(1)).sum::<i64>().min(p.model_count.max(0))
        } else {
            0
        },
        // The unit alias supplies its own per-model magnitude at epoch 65;
        // weapon-only records retain the epoch-13 Counter entry's value.
        counter_impact_per_model: if rule_on(rules_epoch, EPOCH_73_V36) {
            None
        } else if counter_unit_reduction.is_some() {
            counter_unit_reduction
        } else if rule_on(rules_epoch, EPOCH_13_WHO_WINS) {
            reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Counter").map(|e| e.param_i("impact_reduction_per_model", 1))
        } else {
            None
        },
        // Rules 3.6 — `sim::ctx_of` trims the carrier flag (the carrier count from `EPOCH_166_BRACE_STACKS`) to the
        // living models.
        brace_models: if brace.is_some() { brace_carriers } else { 0 },
        brace_impact_per_model: brace.map(|b| b.1),
        parry_dice,
        parry_dice_total: None,
        parry_carrier_dice: parry_weapons_of(reg, p, rules_epoch).iter().map(|&(x, carriers)| x * carriers).sum(),
        parry_front_only: reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Parry").is_some_and(|e| e.param_b("front_only")),
        blast_models: None,
        regeneration: regen_targets.0 > 0,
        regen_target: regen_targets.0,
        regen_target_spell: regen_targets.1,
        regen_pending: regen_targets.2,
        regen_pending_spell: regen_targets.3,
        regen_pending_notes: regen_targets.9,
        regen_note: "",
        regen_feat: regen_targets.6,
        protection_choice: None,
        regen_feat_spent: "",
        regen_gate_over_in: regen_targets.4,
        regen_gate_unmoved: (regen_targets.4 > 0.0 || !rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)) && {
            let map = reg.rules_for(&p.game_system);
            ["Warding", "Knightborn", "Angelic Blessing"].iter().any(|n| {
                has_special_rule(&p.special_rules, n) && map.lookup(&p.faction_folder, n).is_some_and(|e| e.param_b("unmoved"))
            })
        },
        regen_gate_charge_in: regen_targets.5,
        regen_named: regen_targets.7,
        regen_groups: regen_targets.8 .0,
        regen_names: regen_targets.8 .1,
        regen_gated: regen_targets.8 .2,
        regen_gate_shut: false,
        regen_most_name: regen_most_name(p, &regen_targets.8, rules_epoch),
        regen_open_name: regen_targets.10,
        fatigued: false,
        retaliate_hits_per_wound: retaliate_hits_per_wound(reg, p),
        death_hits_per_kill: death_hits_per_kill(reg, p),
        self_destruct_rating: self_destruct_rating(reg, p),
        instinctive_hit_bonus,
        target_closest: false,
        measured_charge: false,
        resolution_cond_ap: false,
        instinctive_name: if instinctive_hit_bonus > 0 { "Instinctive" } else { "" },
        instinctive_applied: 0,
        spot_hit_note: 0,
        tag_hit_note: 0,
        hit_mod: 0,
        vs_hit_mod: 0,
        hit_minus: 0,
        vs_hit_minus: 0,
        hit_note: "",
        vs_hit_note: "",
        ap_mod: 0,
        ap_minus: 0,
        defense_mod: 0,
        melee_hit_bonus,
        melee_hit_bonus_charge,
        precision_charge_base,
        precision_fighter_base,
        melee_hit_notes,
        thrust_grant_name: "",
        unstoppable_mark_from: "",
        unstoppable_grant: false,
        unstoppable_mark: false,
        unstoppable_aura: false,
        unstoppable_regen_melee: false,
        rending_grant: false,
        thrust_grant: false,
        relentless_grant: false,
        relentless_from: "",
        shred_grant: false,
        bane_grant: false,
        bane_mark_grant: false,
        bane_spell_grant: false,
        bane_melee_grant: false,
        slayer_grant: false,
        surge_grant: false,
        versatile_grant: false,
        versatile_pick_hit: 0,
        versatile_pick_ap: 0,
        versatile_latched: false,
        versatile_defer: None,
        versatile_no_gate,
        versatile_always,
        versatile_closest,
        pierce_shooting_grant: false,
        pierce_shooting_from: "",
        indirect_weapons_from: "",
        pierce_melee_grant: false,
        pierce_melee_from: "",
        pierce_assault_grant: false,
        pierce_assault_from: "",
        surge_mark_grant: false,
        indirect_mark: false,
        indirect_own: false,
        range_mark_in: 0.0,
        range_spell_in: 0.0,
        growth_ap_mod: 0,
        growth_hit_mod: 0,
        growth_def_mod: 0,
        growth_fortify_ap: 0,
        growth_ap_name: "",
        growth_hit_name: "",
        spell_ap_name: "",
        ap_mod_name: "",
        ap_mod_val: 0,
        growth_fortify_name: "",
        growth_def_parts: "",
        defense_mod_parts: "",
        growth_def_lowers: false,
        growth_wounds_not_attacks,
        growth_wound_dice: 0,
        v36_rules: rule_on(rules_epoch, crate::acts::EPOCH_73_V36),
        modifier_sum: rule_on(rules_epoch, crate::acts::EPOCH_68_MODIFIER_SUM),
        playtest_rules: rule_on(rules_epoch, EPOCH_72_PLAYTEST_RULES),
        rules_epoch,
        aircraft_hit_penalty,
        aircraft_hit_name: if aircraft_hit_penalty > 0 { "Aircraft" } else { "" },
        ambush_arrival_ap: 0,
        tag_ap_mod: 0,
        reckless_ap: 0,
        reckless_ap_self: false,
        reckless_ap_target: false,
        feat_hit_bonus: 0,
        feat_ap_bonus: 0,
    }
}

// Weapon counts do not identify individual models. Keep the first attacking weapon
// in each set and, from 199, include weapons shared by all starting models. A lone
// replacement elsewhere in the unit does not belong to the Sergeant by default.
pub(crate) fn sergeant_weapon(index: usize, count: i64, models: i64, epoch: u32) -> bool {
    index == 0 || (rule_on(epoch, crate::acts::EPOCH_199_MARK_GRANTS) && count >= models.max(1))
}

/// The stamping pass `AiEv.stamp_sergeant` ai_ev.gd:203-291 runs over ONE
/// profile array. The melee and the ranged set each get their own call in
/// `UnitStatic` construction, so `stamp` runs twice here too,
/// the `facet_applies` gates read each profile's own range.
fn stamp(
    reg: &mut Registries,
    p: &Profile,
    shoot: &mut [ShootProfile],
    unimplemented: &mut Vec<Unimplemented>,
    rules_epoch: u32,
    trace73: bool,
) {
    // Rules 3.6 (SHO-11): "Destructive" is the above-half-strength AP(+1) rule now,
    // not the 3.5 unmodified-six AP(+4). The 3.6 registry entry drives that bonus
    // through the conditional-AP pass, so the old fixed on-6 flag must stay off.
    if rule_on(rules_epoch, crate::acts::EPOCH_73_V36) {
        for sp in shoot.iter_mut() {
            sp.destructive = false;
        }
    }
    // 1. Versatile Attack, unit-wide (ai_ev.gd:209-217).
    if has_special_rule(&p.special_rules, "Versatile Attack")
        || !rules_of_primitive(reg, p, "Versatile Attack").is_empty()
    {
        for sp in shoot.iter_mut() {
            sp.versatile_attack = true;
        }
    }
    // 2. Ferocious = Surge on every weapon, EXACT match (ai_ev.gd:218-224).
    if p.special_rules.iter().any(|r| r.trim() == "Ferocious") {
        // Army books 3.6.1: the row's `closest` (its `next` edition) reaches the hard-coded name too.
        let closest = reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Ferocious").is_some_and(|e| e.param_b("closest"));
        for sp in shoot.iter_mut() {
            sp.surge = true;
            sp.surge_alias_rule = "Ferocious".into();
            sp.surge_closest = closest;
        }
    }
    // 3. Surge-family data aliases (ai_ev.gd:225-249). `extra_attack`
    //    (surge_attack — block B6, the extra-ATTACK-DIE form: Bloodborn/Clan
    //    Warrior/Primal/Predator/Royal Warrior/Crazed/Psychotic) is now PORTED,
    //    read by `dice.rs`'s `surge_attack_hits`; the plain auto-hit form now
    //    stamps its `within_in` gate too (ai_ev.gd:228-231), read by `dice.rs`'s
    //    epoch-gated surge block.
    for hit in rules_of_primitive(reg, p, "Surge") {
        if hit.name == "Surge" || hit.name == "Ferocious" || !hit.upgrades.is_empty() {
            continue;
        }
        // Row MOR-12 (rules 3.6): the 5-6 window became the bearer's AP(+2) share
        // (stamp step 7), so the alias leaves the Surge walk from 73.
        if hit.name == "Great Sergeant" && rule_on(rules_epoch, crate::acts::EPOCH_73_V36) {
            continue;
        }
        // EPOCH_17_SURGE_SCOPE (sweep B, row "Surge when Shooting"): the entry
        // carries `shooting_only` now — "when shooting" is the book's own
        // printed scope, so the melee twin must stay silent from 17. Only THIS
        // name's scope is epoch-gated: every other `shooting_only` entry
        // (Predator Shooter et al.) was honoured at every epoch and keeps its
        // reading; below 17 "Surge when Shooting" replays the unscooped walk
        // every corpus was recorded with.
        let scope_live = hit.shooting_only
            && (hit.name != "Surge when Shooting" || rule_on(rules_epoch, EPOCH_17_SURGE_SCOPE))
            && (hit.name != "Surge when Shooting Aura"
                || rule_on(rules_epoch, crate::acts::EPOCH_198_GRANT_SCOPE));
        // EPOCH_50_SURGE_LOW (sweep F, row "Great Sergeant"): the entry's own
        // printed low window — `surge_low: 5` on the plain auto-hit form was
        // dead data in BOTH stamp loops (this walk and the table's alias loop
        // read `surge_low` only off `upgrades` carriers, block 3b), so only
        // the natural 6s ever paid. From 50 the alias reads its printed
        // window off the entry — `surge_low` default 6 (an alias without the
        // param stays a 6s rule; the PrimitiveHit field's 5 default is the
        // Boost reader's) — and stamps the sentinel `over_in` -1.0 ("no
        // printed distance gate", the Piercing Shooter -1 bound): the
        // consumers' strict `dist > surge_over_in` gate opens at every
        // distance, melee 0.0" included. Below 50 the stamp is silent and
        // every recorded corpus replays byte-exact.
        let printed_low = if rule_on(rules_epoch, EPOCH_50_SURGE_LOW) {
            let map = reg.rules_for(&p.game_system);
            map.lookup(&p.faction_folder, &hit.name)
                .map(|e| (e.param_i("surge_low", 6), e.param_f("over_in", -1.0), e.param_b("closest")))
        } else {
            None
        };
        for sp in shoot.iter_mut() {
            if facet_applies(hit.melee_only, scope_live, sp.range) {
                if hit.extra_attack {
                    sp.surge_attack = true;
                    sp.surge_attack_rule = hit.name.clone();
                } else {
                    sp.surge = true;
                    sp.surge_alias_rule = hit.name.clone();
                    sp.bonus_hits_per_six = hit.bonus_hits_per_six;
                    if hit.within_in > 0.0 {
                        sp.surge_within_in = hit.within_in;
                        trace_stamp(trace73, "surge-window", &hit.name,
                            &format!("{}: {} stamped within {}in", p.name, hit.name, hit.within_in));
                    }
                    // Rules 3.6 (row G4-C3, EPOCH_73_V36): the table stamps
                    // every Surge data alias with its own `over_in` (default
                    // -1.0, "no distance condition"), so a PLAIN alias —
                    // `surge_low` 6, no wider window — pays at any range from
                    // 73. Below 73 only the widened 5s window carries the
                    // sentinel, and every recorded corpus replays.
                    if let Some((low, over, closest)) = printed_low {
                        sp.surge_closest = closest;
                        if low < 6 {
                            sp.surge_low = low;
                        }
                        if low < 6 || rule_on(rules_epoch, crate::acts::EPOCH_73_V36) {
                            sp.surge_over_in = over;
                        }
                    }
                }
            }
        }
        if let Some((low, _, _)) = printed_low {
            if low < 6 {
                // Rules-must-log: the widened window names its threshold
                // ("Great Sergeant: Surge on 5+"), the move-band folds' shape.
                trace_rule("surge", &hit.name, &format!("Surge on {low}+"));
            }
        }
    }
    // 3b. Surge UPGRADE entries (ai_ev.gd:250-260): the extra-attack-die
    //  family's own Boost variants (Primal Boost et al.) move `surge_attack_low`,
    //  and the plain auto-hit Boosts (Devout/Ferocious/Lucky Boost) stamp
    //  `surge_low`/`surge_over_in` onto every profile the base rule already
    //  gave `surge` — both read by `dice.rs`'s epoch-gated surge block.
    //  `profile_ev` (combat.rs) stays blind to all of them, exactly like
    //  ai_ev.gd:373-385's EV metric.
    for hit in rules_of_primitive(reg, p, "Surge") {
        if hit.upgrades.is_empty() || !has_exact_rule(&p.special_rules, &hit.upgrades) {
            continue;
        }
        if hit.extra_attack {
            for sp in shoot.iter_mut() {
                if sp.surge_attack {
                    sp.surge_attack_low = hit.surge_low;
                }
            }
            continue;
        }
        // DAT-12b-fix: an Enhanced entry drops the distance condition and keeps
        // the BASE rule's window — not the 3.5 Boost's 5. From 73 only; below
        // the gate the old Boost defaults (5 and 9") stay byte-identical.
        let low = if rule_on(rules_epoch, crate::acts::EPOCH_73_V36) && hit.over_in == 0.0 {
            reg.rules_for(&p.game_system)
                .lookup(&p.faction_folder, &hit.upgrades)
                .map(|e| e.param_i("surge_low", 6))
                .unwrap_or(6)
        } else {
            hit.surge_low
        };
        let over = v36_over_in(hit.over_in, rules_epoch);
        for sp in shoot.iter_mut() {
            if sp.surge {
                sp.surge_low = low;
                sp.surge_over_in = over;
                // 3.6.1: the Enhanced form ("always") drops the base alias's closest-target condition.
                if rule_on(rules_epoch, crate::acts::EPOCH_73_V36) && hit.over_in == 0.0 {
                    sp.surge_closest = false;
                }
            }
        }
    }
    // 4. Rending data aliases (ai_ev.gd:261-272).
    for hit in rules_of_primitive(reg, p, "Rending") {
        if hit.name == "Rending" {
            continue;
        }
        for sp in shoot.iter_mut() {
            if facet_applies(hit.melee_only, hit.shooting_only, sp.range) {
                sp.rending = true;
            }
        }
    }
    // 5. Cover-ignore facet from the Indirect primitive's alias form (ai_ev.gd:273-281).
    for hit in rules_of_primitive(reg, p, "Indirect") {
        if hit.name != "Indirect" && hit.cover_only && hit.ignores_cover {
            for sp in shoot.iter_mut() {
                if sp.range > 0 {
                    sp.ignores_cover = true;
                }
            }
        }
    }
    // 6. The Shred data-alias FAMILY (main.gd:3001/:4355 — the dead-aura
    //    wave's `unit_rule_active(member, "Shred") or
    //    _solo_shred_facet_applies`): the plain unit-level name (whose
    //    empty-map fallback the primitive walk cannot see) plus EVERY carried
    //    Shred-primitive entry — "Shred in Melee"/"when Shooting" facet-scoped,
    //    Destroyer/Infected/Warbound ungated. On `shred_alias`, never `shred`:
    //    the weapon's own flag keeps its meaning and the dice-path epoch gate
    //    (dice.rs `save_batch`, `rule_on(rules_epoch, CURRENT_RULES_EPOCH)`)
    //    keeps every pre-port corpus byte-exact. `profile_ev` reads neither
    //    leg — ai_ev.gd's EV imagination sees the weapon flag only.
    let plain_shred = unit_rule_active(reg, p, "Shred");
    let mut shred_hits = rules_of_primitive(reg, p, "Shred");
    // Wave 3 (epoch 6): "Violent" is Warbound/Destroyer/Infected's
    // word-for-word twin — its registry entry ships with this wave, so a
    // record below `EPOCH_6_TABLE_RULES` keeps NOT seeing it (the walk below
    // is epoch-blind; the dice-side gate at sim.rs is epoch 3, older than the
    // wave).
    shred_hits.retain(|h| !wave3_alias(&h.name) || rule_on(rules_epoch, EPOCH_6_TABLE_RULES));
    for h in shred_hits.iter().filter(|h| wave3_alias(&h.name)) {
        trace_rule(
            "stamp",
            &h.name,
            &format!("shred alias on {} — blocking rolls of unmodified 1 take +1 wound", p.name),
        );
    }
    // The names the Shred lines carry (`shred_enhanced`, the facet name and the `warbound_logged` announcement).
    let shred_enhanced = if rule_on(rules_epoch, EPOCH_73_V36) {
        shred_hits.iter().find(|h| h.name.starts_with("Enhanced ") && !h.upgrades.is_empty() && has_exact_rule(&p.special_rules, &h.upgrades)).map(|h| h.name.clone())
    } else {
        None
    };
    let shred_announce = shred_hits.iter()
        .find(|h| h.save_fail_max > 1 && !h.upgrades.is_empty() && has_exact_rule(&p.special_rules, &h.upgrades))
        .map(|h| (h.name.clone(), h.save_fail_max, !rule_on(rules_epoch, EPOCH_73_V36) || !h.name.starts_with("Enhanced ")));
    for sp in shoot.iter_mut() {
        if plain_shred
            || shred_hits
                .iter()
                .any(|h| facet_applies(h.melee_only, h.shooting_only, sp.range))
        {
            sp.shred_alias = true;
            sp.shred_closest = shred_hits.iter().any(|h| h.closest && facet_applies(h.melee_only, h.shooting_only, sp.range));
            sp.shred_name = shred_enhanced.clone()
                .or_else(|| shred_hits.iter().find(|h| facet_applies(h.melee_only, h.shooting_only, sp.range)).map(|h| h.name.clone()))
                .unwrap_or_default();
            sp.shred_announce = shred_announce.clone();
            // The aura grants Shred even against a distant target. Warbound keeps its own closest-target gate.
            sp.shred_aura = rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) && sp.range > 0
                && shred_hits.iter().any(|h| h.name == "Warbound")
                && shred_hits.iter().any(|h| matches!(h.name.as_str(), "Shred when Shooting" | "Shred when Shooting Aura"));
            if sp.shred_aura {
                sp.shred = true;
                sp.shred_name = shred_enhanced.clone().unwrap_or_else(|| "Warbound".into());
            }
            // `EPOCH_199_MARK_GRANTS`, army books 3.6.1: "Shred when Shooting" / "Shred in Melee" (the auras' grant) is plain
            // Shred on that kind of weapon - no distance, no charge. Alone it is the weapon's Shred; beside another Shred
            // rule both pay (EPOCH_124_SHRED_STACKS).
            let kind = if sp.range > 0 { "Shred when Shooting" } else { "Shred in Melee" };
            let fits = |h: &&PrimitiveHit| facet_applies(h.melee_only, h.shooting_only, sp.range);
            let plain = |h: &PrimitiveHit| h.name.strip_suffix(" Aura").unwrap_or(&h.name) == kind;
            if rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) && !sp.shred_aura
                && shred_hits.iter().filter(fits).any(plain)
            {
                sp.shred_granted = !sp.shred;
                sp.shred = true;
                if !plain_shred && shred_hits.iter().filter(fits).all(plain) {
                    sp.shred_alias = false;
                    sp.shred_name = kind.into();
                }
            }
            sp.shred_stacks = rule_on(rules_epoch, crate::acts::EPOCH_124_SHRED_STACKS) && sp.shred
                && !sp.shred_name.is_empty() && !sp.shred_name.contains("Shred");
            trace_stamp(trace73, "shred", "Shred",
                &format!("{}: Shred stamped +1 wound per unmodified 1", p.name));
        }
    }
    // 6b. Shred UPGRADE entries (the Boost family): fires only when the model
    //     ALSO carries the entry's `upgrades` base rule, stamps the widened
    //     save-fail window + `over_in` gate onto every shredding profile.
    //     Read by the volley's epoch-4 shred window (`rule_on(rules_epoch, 4)`,
    //     dice.rs `save_batch`); melee never widens (no pre-charge gap
    //     measured — dice.rs NOT-PORTED, the Surge Boosts' 5s shape).
    for hit in &shred_hits {
        if hit.save_fail_max <= 0
            || hit.upgrades.is_empty()
            || !has_exact_rule(&p.special_rules, &hit.upgrades)
        {
            continue;
        }
        // Epoch 75: the Enhanced form is "always", not the 3.5 Boost window.
        if rule_on(rules_epoch, crate::acts::EPOCH_75_TABLE_FIXES) && hit.name.starts_with("Enhanced ") {
            for sp in shoot.iter_mut().filter(|sp| sp.shred_alias) {
                sp.shred_any_distance = true;
                sp.shred_strike_back = rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS);
            }
            continue;
        }
        for sp in shoot.iter_mut() {
            if sp.shred_alias {
                sp.shred_low = hit.save_fail_max;
                sp.shred_boost_name = hit.name.clone();
                sp.shred_over_in = v36_over_in(hit.over_in, rules_epoch);
            }
        }
    }
    // 7. Sergeant / Great Sergeant. The strike divides the hits using the live model count.
    if rule_on(rules_epoch, crate::acts::EPOCH_73_V36) {
        let sgt_rule = if unit_rule_active(reg, p, "Great Sergeant") {
            "Great Sergeant"
        } else {
            "Sergeant"
        };
        if unit_rule_active(reg, p, sgt_rule) {
            let ap = unit_param_i(reg, p, sgt_rule, "ap_bonus", 1);
            for (i, sp) in shoot.iter_mut().filter(|sp| sp.attacks > 0).enumerate() {
                if !sergeant_weapon(i, sp.count, p.model_count, rules_epoch) {
                    continue;
                }
                sp.sergeant_ap = ap;
                sp.sergeant_rule = sgt_rule.into();
            }
        }
    } else if unit_rule_active(reg, p, "Sergeant") {
        unimplemented.push(Unimplemented {
            rule: "Sergeant".into(),
            why: "sergeant_attacks needs GameUnit.get_alive_count() at the moment of the call (ai_ev.gd:284) — not in the static profile".into(),
        });
    }
    // SHO-18: stamp the alias gate on whichever array the caller passed.
    if rule_on(rules_epoch, crate::acts::EPOCH_73_V36) {
        for sp in shoot.iter_mut() {
            sp.alias_gate = true;
        }
    }
}

/// The UNIT-level striker scan in `stamp_unit_strikers` (for the
/// EV imagination only): Bane / Rending / Unstoppable carried by the UNIT are
/// OR-ed onto every profile — prefix scan, no registry gate. Bane/Rending have
/// a real weapon-OR-unit fallback on the DICE path too (`stamp_unit_strikers`)
/// and keep applying to both `shoot`/`melee` fields here.
/// Unstoppable does NOT: the dice path (`base_profile`) reads
/// only the weapon's own exact rule, so `u_unstop` lands on `unstoppable_ev`
/// alone — an "Unstoppable Mark" carrier must stay non-Unstoppable on the
/// tray. Found by #489, caveat 4; this is that ticket.
///
/// CLASS FIX (`acts::rule_on`): at `rules_epoch >= CURRENT_RULES_EPOCH` the
/// Bane uses the scope ladder in `stamp_unit_strikers` (GF/AoF Core Rules
/// v3.6.1 p.2 for Bane itself) — "Bane in Melee"/"Bane in Melee Buff" melee-only,
/// "Bane when Shooting" shooting-only, a striker's own "… Aura" never fires,
/// and the Bane-primitive DATA-ALIAS wave (Bestial, Mischievous, Scrapper —
/// non-"Bane", non-"Aura", `reroll_save_sixes`) joins it.
/// Every record below that epoch keeps the flat prefix reading.
/// A1: the weapon prints Lacerate and no Bane — `lacerate_only`.
pub(crate) fn lacerate_only(rules: &[String]) -> bool {
    let mut lacerate = false;
    for r in rules {
        let s = r.trim();
        if s.starts_with("Bane") {
            return false;
        }
        lacerate |= s.starts_with("Lacerate");
    }
    lacerate
}

/// Coverage ledger (21.11.): `stamp_regen_unit_arm` checks unit-level bypasses after the weapon's own rules, once per
/// ranged profile for the tray's line: the Lacerate-primitive unit rules that carry `bypass_regen` (not "Lacerate" itself), then the
/// Rending-in-Melee rule (silent), then the Bane-primitive unit rules ("Bane in Melee" never shoots, an Aura label never fires). The first
/// that applies answers. Ranged profiles only (the melee door's unit arms are not measured); from `EPOCH_73_V36`, the table's gate for the
/// line. Data only: the dice read the flags stamped above, nothing here moves them.
fn stamp_regen_unit_arm(reg: &mut Registries, p: &Profile, shoot: &mut [ShootProfile], rules_epoch: u32) {
    if !rule_on(rules_epoch, EPOCH_73_V36) {
        return;
    }
    let mut lacerate = rules_of_primitive(reg, p, "Lacerate");
    // 189: "Unstoppable when Shooting" reads as the full Unstoppable, shooting only; it keeps naming the Regeneration line.
    if rule_on(rules_epoch, crate::acts::EPOCH_189_SKIRMISH_AURA_RECIPIENTS) {
        lacerate.extend(rules_of_primitive(reg, p, "Unstoppable").into_iter().filter(|h| h.shooting_only));
    }
    let rending = rules_of_primitive(reg, p, "Rending");
    let bane = rules_of_primitive(reg, p, "Bane");
    for sp in shoot.iter_mut().filter(|sp| sp.range > 0) {
        let on = |h: &PrimitiveHit| facet_applies(h.melee_only, h.shooting_only, sp.range);
        sp.regen_unit_arm = if let Some(h) = lacerate.iter().find(|h| !h.name.starts_with("Lacerate") && h.bypass_regen && on(h)) {
            Some(h.name.clone())
        } else if rending.iter().any(|h| h.name == "Rending in Melee" && h.bypass_regen && on(h)) {
            Some(String::new())
        } else {
            bane.iter()
                .find(|h| h.name.starts_with("Bane") && !h.name.ends_with("Aura") && !h.name.starts_with("Bane in Melee") && h.bypass_regen)
                .map(|h| h.name.clone())
        };
    }
}

fn stamp_unit_strikers(reg: &mut Registries, p: &Profile, shoot: &mut [ShootProfile], rules_epoch: u32) {
    let table_ladder = rule_on(rules_epoch, EPOCH_3_TABLE_RULES);
    // A1 (`EPOCH_72_PLAYTEST_RULES`, the table's #1911): Lacerate re-rolls the sixes only; it
    // never ignores Regeneration (only Bane does). Below 72 both names bypass, replay-exact.
    let playtest = rule_on(rules_epoch, EPOCH_72_PLAYTEST_RULES);
    let mut u_bane = false;
    let mut melee_bane = false;
    let mut shooting_bane = false;
    // Audit 2026-09-13 §2.3 — the regen-bypass half, its OWN flag: only the
    // printed Bane prefix, Rending, Unstoppable and the Lacerate entries'
    // own `bypass_regen` set it. The Bane-primitive ALIASES (Bestial,
    // Mischievous, Scrapper, Vicious — book text with no Regeneration clause)
    // keep stamping `bane` for the sixes re-roll alone. Pre-port records
    // stamp both flags identically (the alias leg folds into `u_bypass`
    // there), so every old corpus replays byte-exact.
    let mut u_bypass = false;
    let mut melee_bypass = false;
    let mut shooting_bypass = false;
    let mut u_rending = false;
    let mut u_unstop = false;
    let mut u_unstop_melee = false;
    let mut facets: Vec<(String, bool, bool)> = Vec::new(); // the unit-level names the re-roll line carries, with their facet
    let exact_labels = rule_on(rules_epoch, crate::acts::EPOCH_94_PARITY_BATCH);
    let unit_alias = rule_on(rules_epoch, crate::acts::EPOCH_96_PARITY_BATCH);
    // 189: "Rending when Shooting" (own, picked "(aura)" or an aura's granted base) rends the shooting profiles only, and a
    // shooting-only Unstoppable row (the 189 edition of "Unstoppable when Shooting") is the full Unstoppable on them.
    let aura_scope = rule_on(rules_epoch, crate::acts::EPOCH_189_SKIRMISH_AURA_RECIPIENTS);
    let mut shooting_rend_own = false;
    let shooting_unstop = aura_scope && rules_of_primitive(reg, p, "Unstoppable").iter().any(|h| h.shooting_only);
    shooting_bypass |= shooting_unstop;
    for r in &p.special_rules {
        let rs = r.trim();
        if exact_labels && is_unlisted_striker_label(rs) {
            continue; // a Mark / Buff / Aura label is no bearer of the rule it hands out (ds/h_prefix_labels.md)
        }
        if rs.starts_with("Bane") || rs.starts_with("Lacerate") {
            if table_ladder && rs.ends_with("Aura") {
                continue; // a striker's own aura rule never fires — main.gd:6540
            }
            if table_ladder && !rs.starts_with("Lacerate") {
                if rs.starts_with("Bane in Melee") {
                    melee_bane = true;
                    melee_bypass = true;
                } else if rs.starts_with("Bane when Shooting") {
                    shooting_bane = true;
                    shooting_bypass = true;
                } else {
                    u_bane = true; // plain "Bane", "Bane Mark", "… Buff"
                    u_bypass = true;
                }
            } else {
                u_bane = true;
                u_bypass |= !(playtest && rs.starts_with("Lacerate"));
            }
        } else if rs.starts_with("Rending") {
            // Wave 4 (rules-wave4-condap), gated on the FROZEN
            // `EPOCH_7_TABLE_RULES`: "Rending in Melee" leaves the flat
            // prefix read for the facet read below (its own entry's
            // `melee_only`), and a striker's own "… Aura" spelling never
            // fires by itself (main.gd:6540's rule, the Bane branch above) —
            // the Aura-Channel fold has already granted its base. Below
            // epoch 7 the prefix read stays: both arrays rend, byte-exact.
            if rule_on(rules_epoch, EPOCH_7_TABLE_RULES)
                && (rs.ends_with("Aura") || base_rule_name(rs) == "Rending in Melee")
            {
                continue;
            }
            if aura_scope && base_rule_name(rs) == "Rending when Shooting" {
                (shooting_rend_own, shooting_bypass) = (true, true);
                continue;
            }
            u_rending = true;
            u_bypass = true;
        } else if rs.starts_with("Unstoppable") {
            if !rs.contains(" in ") && !rs.contains(" when ") {
                u_unstop = true;
                u_bypass = true;
            } else if rule_on(rules_epoch, EPOCH_35_UNSTOPPABLE_MELEE)
                && rs == "Unstoppable in Melee"
            {
                // Sweep C (14.09., row `Unstoppable in Melee`) — the clamp
                // half: the book's "ignore all negative to-hit modifiers"
                // rides the MELEE profiles' own `unstoppable` flag below, so
                // `melee_hit_target`'s clamp reads it and the volley fold
                // never sees a melee profile. The Regeneration half stays the
                // Lacerate alias's own `bypass_regen` (melee_only) above.
                u_unstop_melee = true;
                trace_rule(
                    "strikers",
                    rs,
                    &format!("{}: melee to-hit modifiers clamp (Unstoppable in Melee)", p.name),
                );
            }
        }
    }
    if table_ladder {
        // The coverage wave (main.gd:6553-6560): Bane-primitive data aliases
        // whose own entry carries `reroll_save_sixes` — no scope qualifier.
        // Wave 3 (epoch 6): "Vicious" is Bestial/Mischievous/Scrapper's
        // word-for-word twin — its registry entry ships with this wave, so a
        // record below `EPOCH_6_TABLE_RULES` keeps NOT seeing it.
        for hit in rules_of_primitive(reg, p, "Bane") {
            if hit.name.starts_with("Bane") || hit.name.ends_with("Aura") {
                continue;
            }
            if unit_alias && conditional_bane_alias(reg, p, &hit.name) {
                continue; // read like the weapon-borne alias, `stamp_weapon_bane_alias`
            }
            if wave3_alias(&hit.name) {
                if !rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
                    continue;
                }
                trace_rule(
                    "strikers",
                    &hit.name,
                    &format!("bane alias on {} — defender re-rolls unmodified 6s", p.name),
                );
            }
            u_bane |= hit.reroll_save_sixes;
            if hit.reroll_save_sixes {
                facets.push((hit.name.clone(), hit.melee_only, hit.shooting_only));
            }
            // §2.3 — below the CURRENT epoch only: the old flat read made the
            // alias's `bane` the regen-bypass test too, so the pre-port
            // corpora fold it into the bypass half identically. At the
            // CURRENT epoch the alias stops bypassing (the book and the
            // entry's own `bypass_regen: false` both say so).
            if !rule_on(rules_epoch, EPOCH_13_WHO_WINS) {
                u_bypass |= hit.reroll_save_sixes;
            }
        }
    }
    // Lacerate family (rules-wave2-lacerate2): main.gd:6990-7001's unit-level
    // coverage wave — every carried Lacerate-primitive entry whose params
    // carry `bypass_regen` bypasses Regeneration, facet-scoped per profile
    // ("Ignores Regeneration" ungated, "… in Melee" melee-only); the plain
    // "Lacerate" name keeps its own prefix reading above (main.gd:6995-6997).
    // EPOCH GATES BY RECORDING SHA (05.09.): Lacerate merged (`cf8831d1`)
    // BEFORE the Gen-2b recording fleet launched, so it needs its OWN frozen
    // value, `acts::EPOCH_4_TABLE_RULES` — NOT `EPOCH_5_TABLE_RULES`, which is
    // for the four wave-2 families that merged after the fleet launched.
    if rule_on(rules_epoch, EPOCH_4_TABLE_RULES) {
        for hit in rules_of_primitive(reg, p, "Lacerate") {
            if !hit.bypass_regen || hit.name.starts_with("Lacerate") {
                continue;
            }
            facets.push((hit.name.clone(), hit.melee_only, hit.shooting_only));
            melee_bane |= hit.melee_only;
            shooting_bane |= hit.shooting_only;
            u_bane |= !hit.melee_only && !hit.shooting_only;
            melee_bypass |= hit.melee_only;
            shooting_bypass |= hit.shooting_only;
            u_bypass |= !hit.melee_only && !hit.shooting_only;
        }
    }
    // Wave 4 (rules-wave4-condap): "Rending in Melee" ("This model gets
    // Rending in melee") read BY NAME off its own Rending-primitive entry —
    // the facet pair (`melee_only`/`shooting_only`) is the live read, the
    // table's ai_ev.gd:292-303 stamp re-stated; never the primitive whole
    // (#489). Gated on the FROZEN `EPOCH_7_TABLE_RULES`, never the literal.
    let mut melee_rending = false;
    let mut shooting_rending = shooting_rend_own;
    let mut rending_aura = false;
    if rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
        for hit in rules_of_primitive(reg, p, "Rending") {
            if hit.name != "Rending in Melee" {
                continue;
            }
            melee_rending |= hit.melee_only;
            shooting_rending |= hit.shooting_only;
            u_rending |= !hit.melee_only && !hit.shooting_only;
        }
    }
    // STANDALONE_SWEEP_G row `Rending when Shooting Aura` — the Utility-Buff
    // aura's OWN grant, read at the FROZEN `EPOCH_47_RENDING_SHOOTING_AURA`
    // (below 47 the aura replays stamped-but-unconsumed, byte-exact): the
    // carried entry names its `grants_rule` and the profiles its `scope`
    // gives it, the table's ai_ev.gd:330-341 granted-or-direct stamp. Read
    // BY NAME, never the Utility-Buff primitive whole (#489's trap).
    if rule_on(rules_epoch, EPOCH_47_RENDING_SHOOTING_AURA) {
        let map = reg.rules_for(&p.game_system);
        let mut seen: Vec<String> = Vec::new();
        for raw in &p.special_rules {
            let n = base_rule_name(raw);
            if n != "Rending when Shooting Aura" || seen.contains(&n) { continue; }
            seen.push(n.clone());
            let Some(e) = map.lookup(&p.faction_folder, &n) else { continue };
            if e.primitive.as_deref() != Some("Utility Buff")
                || base_rule_name(e.param_s("grants_rule")) != "Rending" { continue; }
            match e.param_s("scope") {
                "shooting" => shooting_rending = true,
                "melee" => melee_rending = true,
                "" => u_rending = true,
                _ => continue,
            }
            rending_aura = true;
        }
    }
    for sp in shoot.iter_mut() {
        sp.bane |= u_bane
            || (melee_bane && sp.range <= 0)
            || (shooting_bane && sp.range > 0);
        if sp.bane {
            if let Some((name, ..)) = facets.iter().find(|(_, m, s)| (!m && !s) || (*m && sp.range <= 0) || (*s && sp.range > 0)) {
                sp.bane_name = name.clone();
            }
        }
        // A1: `base_profile` stamps the legacy bypass for a printed Lacerate too.
        if playtest && lacerate_only(&sp.rules) {
            sp.bypass_regen = false;
        }
        sp.bypass_regen |= u_bypass
            || (melee_bypass && sp.range <= 0)
            || (shooting_bypass && sp.range > 0);
        let rending_before = sp.rending;
        sp.rending |= u_rending
            || (melee_rending && sp.range <= 0)
            || (shooting_rending && sp.range > 0);
        // Rules-must-log: one line per profile that received the grant.
        if rending_aura && shooting_rending && sp.range > 0 && !rending_before {
            trace_rule("rending-aura", "Rending when Shooting Aura", "shooting gains Rending");
        }
        // Sweep C — EPOCH_35_UNSTOPPABLE_MELEE: the "Unstoppable in Melee"
        // clamp stamps the MELEE profiles' own flag (dice.rs's melee fold
        // reads `unstoppable`; a melee profile never reaches the volley fold,
        // so the shooting clamp cannot see it). `unstoppable_ev` follows the
        // same split for the EV imagination's melee fold.
        if rule_on(rules_epoch, EPOCH_35_UNSTOPPABLE_MELEE) && u_unstop_melee && sp.range <= 0 {
            sp.unstoppable = true;
        }
        if shooting_unstop && sp.range > 0 && !sp.unstoppable {
            sp.unstoppable = true;
            trace_rule("unstoppable", "Unstoppable when Shooting", "shooting gains Unstoppable");
        }
        sp.unstoppable_ev = sp.unstoppable || u_unstop;
    }
    stamp_map_cover_regen(reg, p, shoot, rules_epoch);
    stamp_weapon_bane_alias(reg, p, shoot, rules_epoch);
}

/// AI-G2 (`EPOCH_73_V36`): a WEAPON rule the faction map resolves to the Bane primitive (Smash, Reap, Decimate)
/// re-rolls Defense 6s like the printed Bane, under its entry's own `condition`, and cuts Regeneration only when
/// the entry prints `bypass_regen`. A profile that already banes keeps its own ungated window. Twin:
/// `AiEv._stamp_weapon_bane_alias`.
fn stamp_weapon_bane_alias(reg: &mut Registries, p: &Profile, shoot: &mut [ShootProfile], rules_epoch: u32) {
    if !rule_on(rules_epoch, crate::acts::EPOCH_73_V36) {
        return;
    }
    // EPOCH_96_PARITY_BATCH: the unit's own conditional aliases join each profile's printed rules, after them.
    let unit_aliases: Vec<String> = if rule_on(rules_epoch, crate::acts::EPOCH_96_PARITY_BATCH) {
        let names: Vec<String> = p.special_rules.iter().map(|r| base_rule_name(r)).collect();
        names.into_iter().filter(|n| conditional_bane_alias(reg, p, n)).collect()
    } else {
        Vec::new()
    };
    let map = reg.rules_for(&p.game_system);
    for sp in shoot.iter_mut().filter(|sp| !sp.bane) {
        let mut names: Vec<String> = sp.rules.iter().map(|r| base_rule_name(r)).collect();
        names.extend(unit_aliases.iter().cloned());
        for n in names {
            let Some(e) = map.lookup(&p.faction_folder, &n) else { continue };
            let on = facet_applies(e.param_b("melee_only"), e.param_b("shooting_only"), sp.range);
            if !on || e.primitive.as_deref() != Some("Bane") || !e.param_b("reroll_save_sixes") || n.starts_with("Bane") || n.ends_with("Aura") {
                continue;
            }
            sp.bane = true;
            sp.bypass_regen |= e.param_b("bypass_regen");
            (sp.bane_condition, sp.bane_threshold, sp.bane_alias) = (e.param_s("condition").to_string(), e.param_i("threshold", 0), n);
            // Reap's widened window: successful saves from the entry's own `reroll_save_low` re-roll too.
            let low = e.param_i("reroll_save_low", 0).max(e.param_i("reroll_save_from", 0));
            if low > 1 {
                (sp.bane_low, sp.bane_over_in) = (low, v36_over_in(e.param_f("over_in", 9.0), rules_epoch));
            }
            break;
        }
    }
}

/// `EPOCH_96_PARITY_BATCH`: a Bane-family alias whose entry carries a condition or ignores Regeneration (Obliterate, Reap,
/// Decimate, Fragment, Smash) and upgrades no other rule. A unit that carries one as its own rule reads it like the weapon-borne alias.
fn conditional_bane_alias(reg: &mut Registries, p: &Profile, name: &str) -> bool {
    if name.starts_with("Bane") || name.ends_with("Aura") {
        return false;
    }
    let Some(e) = reg.rules_for(&p.game_system).lookup(&p.faction_folder, name) else { return false };
    let upgrades = e.param_s("upgrades");
    e.primitive.as_deref() == Some("Bane")
        && e.param_b("reroll_save_sixes")
        && (upgrades.is_empty() || upgrades == name)
        && (!e.param_s("condition").is_empty() || e.param_b("bypass_regen"))
}

/// AI-08a (`EPOCH_73_V36`): a weapon rule read through its map entry, not its 3.5 name (Anti-Cover:
/// Indirect cover-only form; Anti-Regen: Lacerate + `bypass_regen`); each skip keeps the rule's name for
/// its log line, a unit's cover-only rule names its block-5 skip. Twin: `AiEv._stamp_map_cover_regen`.
fn stamp_map_cover_regen(reg: &mut Registries, p: &Profile, shoot: &mut [ShootProfile], rules_epoch: u32) {
    if !rule_on(rules_epoch, crate::acts::EPOCH_73_V36) {
        return;
    }
    let unit_cover = rules_of_primitive(reg, p, "Indirect").into_iter()
        .find(|h| h.name != "Indirect" && h.cover_only && h.ignores_cover).map(|h| h.name);
    let map = reg.rules_for(&p.game_system);
    for sp in shoot.iter_mut() {
        for n in sp.rules.iter().map(|r| base_rule_name(r)).collect::<Vec<_>>() {
            let Some(e) = map.lookup(&p.faction_folder, &n) else { continue };
            let (prim, on) = (e.primitive.as_deref(), facet_applies(e.param_b("melee_only"), e.param_b("shooting_only"), sp.range));
            if on && prim == Some("Indirect") && n != "Indirect" && sp.range > 0 && e.param_b("cover_only") && e.param_b("ignores_cover") {
                (sp.ignores_cover, sp.cover_rule) = (true, n);
            } else if on && prim == Some("Lacerate") && !n.starts_with("Lacerate") && e.param_b("bypass_regen") {
                (sp.bypass_regen, sp.regen_bypass_rule) = (true, n);
            }
        }
        if sp.cover_rule.is_empty() && sp.ignores_cover && sp.range > 0 {
            sp.cover_rule = unit_cover.clone().unwrap_or_default();
        }
    }
}

// --- Wave 3 "Aura Channel" family (gated `acts::rule_on(.., EPOCH_6_TABLE_RULES)`). ---
//
// The import expansion (opr_army_manager.gd:_expand_auras :2112-2147 and its
// loader twin list_to_profile.py:_expand_auras :350) is additive and deduped:
// every "<X> Aura" carried by a unit or its attached heroes hands the base
// rule "<X>" to the unit AND to each of those heroes ("this model and its
// unit get X", book text). The AURA ENTRY ITSELF stays in special_rules and
// carries no params any resolver reads — the census caps all twenty of this
// family's names at STAMPED (PR #489's "recognised, read by nobody" shape).
//
// This wave makes the aura entry a FIRST-CLASS core read for the twenty
// names: the same additive, deduped grant, computed by the core off the
// carried "* Aura" entries, gated `rule_on(rules_epoch, EPOCH_6_TABLE_RULES)`
// (the frozen wave-3 constant — a recorder stamping `rules_epoch: 5` never
// played wave 3's rules, see acts.rs). Dedup is the loader's own exact-match
// test (`g not in m["special_rules"]`), so a post-import profile — where the
// import already granted the base — expands byte-identical: the known
// corpora (epochs <= 5, gate off) and the epoch-6 replay of an expanded
// profile are both untouched. The import expansion STAYS: it is the
// cross-unit leg (a HERO carried by a host stamps its base onto the host,
// which build_for cannot see) and the fallback for every earlier epoch. What
// the core gains is the leg the loader twin skips — `LEGACY_CORE_SELFPLAY`
// returns from `_expand_auras` before it runs.
pub(crate) const AURA_CHANNEL_NAMES: &[&str] = &[
    "Melee Evasion Aura",
    "Fearless Aura",
    "Bounding Aura",
    "Strider Aura",
    "Rending in Melee Aura",
    "Quick Shot Aura",
    "Piercing Marksman Aura",
    "Teleport Aura",
    "Hit & Run Fighter Aura",
    "Indirect when Shooting Aura",
    "Piercing Fighter Aura",
    "Rapid Advance Aura",
    "Ranged Slayer Aura",
    "Melee Slayer Aura",
    "Speed Feat Aura",
    "Reanimation Aura",
    "Piercing Shooter Aura",
    "Grounded Defense Aura",
    "Grounded Protection Aura",
    "Protected Aura",
    "Spell Resistance Aura",
];

/// The loader's own base-name cut (`rule[:-len(" Aura")].strip()`), kept only
/// for the twenty entries this wave fields: the carried aura entry's base
/// rule name, `Some("Melee Evasion")` for "Melee Evasion Aura". `None` = not
/// an aura entry of this family — a striker's scoped "* Aura" facet
/// (unit.rs:1405) and every other carried name pass through untouched.
pub(crate) fn aura_channel_base_of(aura: &str) -> Option<&str> {
    let entry = aura.trim();
    if !AURA_CHANNEL_NAMES.contains(&entry) {
        return None;
    }
    entry.strip_suffix(" Aura")
}

/// The wave-3 aura expansion read — the loader's `_aura_granted_rules` +
/// `_expand_auras` member loop over what one profile can see: every carried
/// aura entry of the twenty hands its base to the unit (`special_rules`) and
/// to each attached hero (`attached_hero_rules`, the `rule_on_all_models`
/// members ai_ev.gd:79-83 reads). Additive and deduped, the loader's own
/// exact-match test; the aura entry itself is never removed.
pub(crate) fn expand_aura_channel(p: &Profile, rules_epoch: u32) -> Cow<'_, Profile> {
    if !rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
        // The gate is OFF on every recorded corpus (epochs <= 5): the profile
        // passes through UNCLONED — the expansion read costs nothing there.
        return Cow::Borrowed(p);
    }
    let mut expanded = p.clone();
    // The loader's member loop: the bases of the auras across the unit AND
    // its heroes, collected first, then granted to EVERY member — each
    // target list deduped by its own exact-match test.
    let mut bases: Vec<String> = Vec::new();
    for aura in p.special_rules.iter().chain(p.attached_hero_rules.iter().flatten()) {
        if let Some(base) = aura_channel_base_of(aura) {
            if !bases.iter().any(|b| b == base) {
                bases.push(base.to_string());
            }
        }
    }
    for base in bases.iter() {
        if !expanded.special_rules.iter().any(|r| r == base) {
            expanded.special_rules.push(base.clone());
            // Rules-must-log: the unit, the aura entry that fired, the grant.
            crate::sim::trace_rule(
                "aura",
                &format!("{} (unit {})", aura_name_of(p, base), p.name),
                &format!("grants '{base}'"),
            );
        }
    }
    for hero in expanded.attached_hero_rules.iter_mut() {
        for base in bases.iter() {
            if !hero.iter().any(|r| r == base) {
                hero.push(base.clone());
            }
        }
    }
    Cow::Owned(expanded)
}

/// The carried aura entry a fired base came from — "X Aura", for the log.
fn aura_name_of(p: &Profile, base: &str) -> String {
    p.special_rules
        .iter()
        .chain(p.attached_hero_rules.iter().flatten())
        .find(|r| aura_channel_base_of(r) == Some(base))
        .cloned()
        .unwrap_or_else(|| format!("{base} Aura"))
}

// --- Wave 3 "Boost Aura (tail)" family (gated `acts::rule_on(.., EPOCH_6_TABLE_RULES)`). ---
//
// The import expansion (opr_army_manager.gd:_expand_auras :2112-2147 and its
// loader twin list_to_profile.py:_expand_auras :350) is additive and deduped:
// every "<X> Aura" carried by a unit or its attached heroes hands the base
// rule "<X>" to the unit AND to each of those heroes ("this model and its
// unit get X", book text). The AURA ENTRY ITSELF stays in special_rules and
// carries no params any resolver reads — the census caps this family's names
// at STAMPED / MISSING (PR #489's "recognised, read by nobody" shape).
//
// This wave makes the aura entry a FIRST-CLASS core read for the fifteen
// names: the same additive, deduped grant, computed by the core off the
// carried "* Boost Aura" entries, gated `rule_on(rules_epoch,
// EPOCH_6_TABLE_RULES)` (the frozen wave-3 constant — a recorder stamping
// `rules_epoch: 5` never played wave 3's rules, see acts.rs). Dedup is the
// loader's own exact-match test (`g not in m["special_rules"]`), so a
// post-import profile — where the import already granted the base — expands
// byte-identical: the known corpora (epochs <= 5, gate off) and the epoch-6
// replay of an expanded profile are both untouched. The import expansion
// STAYS: it is the cross-unit leg (a HERO carried by a host stamps its base
// onto the host, which build_for cannot see) and the fallback for every
// earlier epoch. What the core gains is the leg the loader twin skips —
// `LEGACY_CORE_SELFPLAY` returns from `_expand_auras` before it runs.
pub(crate) const BOOST_AURA_CHANNEL_NAMES: &[&str] = &[
    "Enhanced Hold the Line Aura",
    "Enhanced Targeting Visor Aura",
    "Enhanced Warden Aura",
    "Enhanced Lucky Aura",
    "Enhanced Buccaneer Aura",
    "Enhanced Vale Oath Aura",
    "Enhanced Wave-Step Aura",
    "Enhanced Royal Warrior Aura",
    "Enhanced Bestial Aura",
    "Enhanced Vinci Tech Aura",
    "Enhanced Ossified Aura",
    "Enhanced Shadowborn Aura",
    "Enhanced Destroyer Aura",
    "Enhanced Empyrean Spirit Aura",
    "Enhanced Wild Veil Aura",
];

/// The loader's own base-name cut (`rule[:-len(" Aura")].strip()`), kept only
/// for the fifteen entries this wave fields: the carried aura entry's base
/// rule name, `Some("Lucky Boost")` for "Lucky Boost Aura". `None` = not an
/// aura entry of this family — a striker's scoped "* Aura" facet (unit.rs
/// ::stamp_unit_strikers) and every other carried name pass through untouched.
fn boost_aura_base_of(aura: &str) -> Option<&str> {
    let entry = aura.trim();
    if !BOOST_AURA_CHANNEL_NAMES.contains(&entry) {
        return None;
    }
    entry.strip_suffix(" Aura")
}

/// The wave-3 Boost-aura expansion read — the loader's `_aura_granted_rules`
/// + `_expand_auras` member loop over what one profile can see: every carried
///   aura entry of the fifteen hands its base to the unit (`special_rules`) and
///   to each attached hero (`attached_hero_rules`, the `rule_on_all_models`
///   members ai_ev.gd:79-83 reads). Additive and deduped, the loader's own
///   exact-match test; the aura entry itself is never removed.
pub(crate) fn expand_boost_aura(p: &Profile, rules_epoch: u32) -> Cow<'_, Profile> {
    if !rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
        // The gate is OFF on every recorded corpus (epochs <= 5): the profile
        // passes through UNCLONED — the expansion read costs nothing there.
        return Cow::Borrowed(p);
    }
    let mut expanded = p.clone();
    // The loader's member loop: the bases of the auras across the unit AND
    // its heroes, collected first, then granted to EVERY member — each
    // target list deduped by its own exact-match test.
    let mut bases: Vec<String> = Vec::new();
    for aura in p
        .special_rules
        .iter()
        .chain(p.attached_hero_rules.iter().flatten())
    {
        if let Some(base) = boost_aura_base_of(aura) {
            if !bases.iter().any(|b| b == base) {
                bases.push(base.to_string());
            }
        }
    }
    for base in bases.iter() {
        if !expanded.special_rules.iter().any(|r| r == base) {
            expanded.special_rules.push(base.clone());
            // Rules-must-log: the unit, the aura entry that fired, the grant.
            crate::sim::trace_rule(
                "boost-aura",
                &format!("{} (unit {})", boost_aura_name_of(p, base), p.name),
                &format!("grants '{base}'"),
            );
        }
    }
    for hero in expanded.attached_hero_rules.iter_mut() {
        for base in bases.iter() {
            if !hero.iter().any(|r| r == base) {
                hero.push(base.clone());
            }
        }
    }
    Cow::Owned(expanded)
}

/// The carried aura entry a fired base came from — "X Boost Aura", for the log.
fn boost_aura_name_of(p: &Profile, base: &str) -> String {
    p.special_rules
        .iter()
        .chain(p.attached_hero_rules.iter().flatten())
        .find(|r| boost_aura_base_of(r) == Some(base))
        .cloned()
        .unwrap_or_else(|| format!("{base} Aura"))
}

/// The move-band carrier names `move_rule_mods_of` reads under their OWN literal
/// (`unit.rs`: the per-name band loop): a carried "<X> Aura" here already pays its
/// band, so the generic grant must not add the stripped base beside it.
const AURA_ALREADY_READ_BY_NAME: &[&str] = &["Rapid Charge Aura"];

/// Whether the core already applies this carried "<X> Aura" ENTRY's effect under
/// its own name, so the generic 138 grant would double-count the same rule:
/// - a Utility Buff entry hands its `grants_rule` itself (its own arm reads it),
/// - a Royal Legion primitive is folded by `royal_legion_family_of`,
/// - a move-band carrier is read by `move_rule_mods_of`'s literal list.
fn aura_entry_reads_itself(aura: &str, e: &crate::rules::Entry) -> bool {
    !e.param_s("grants_rule").trim().is_empty()
        || e.primitive.as_deref() == Some("Royal Legion")
        || AURA_ALREADY_READ_BY_NAME.contains(&aura)
}

/// The carried-order (aura entry, granted base) pairs behind the two generic-aura readers: the base of
/// "<X> Aura" ("X", any qualifier kept: "Bane in Melee"), an `Aura Channel` entry handing its `grants`
/// verbatim ("Ravage Aura" -> "Ravage(+1)"); below `EPOCH_73_V36` the read is the bare strip the table
/// always applied. Additive and deduped in carried order; the aura entry itself is never removed.
/// `skip_self_reading` drops an entry the core already reads under its own name
/// (`aura_entry_reads_itself`) — the epoch-138 expansion leg only; the door answers as the table always
/// did (main's `AiEv.aura_granted_rules`: every strip base, no skip).
fn table_aura_granted_pairs(reg: &mut Registries, p: &Profile, rules_epoch: u32, skip_self_reading: bool) -> Vec<(String, String)> {
    let map = reg.rules_for(&p.game_system);
    let mut out: Vec<(String, String)> = Vec::new();
    for raw in p.special_rules.iter().chain(p.attached_hero_rules.iter().flatten()) {
        let s = raw.trim();
        let Some(stripped) = s.strip_suffix(" Aura") else { continue };
        let mut base = stripped.trim().to_string();
        if rule_on(rules_epoch, crate::acts::EPOCH_73_V36) {
            base = aura_gives(map, &p.faction_folder, s).unwrap_or(base);
            if let Some(e) = map.lookup(&p.faction_folder, s) {
                if e.primitive.as_deref() != Some("Aura Channel") && skip_self_reading && aura_entry_reads_itself(s, e) {
                    // The entry already carries its effect and is read directly, so
                    // stripping " Aura" on top would grant a SECOND reading (Rapid
                    // Charge +4 -> +8, Royal Legion charge 2 -> 4, a Utility Buff's
                    // scoped grant).
                    continue;
                }
            }
        }
        if !base.is_empty() && !out.iter().any(|(_, b)| b == &base) {
            out.push((s.to_string(), base));
        }
    }
    out
}

/// The rule a carried "<X> Aura" gives: what an `Aura Channel` entry `grants`, else X. `None` for any other name.
pub(crate) fn aura_gives(map: &crate::rules::RulesMap, faction: &str, aura: &str) -> Option<String> {
    let bare = aura.strip_suffix(" Aura")?.trim();
    let channel = map.lookup(faction, aura).filter(|e| e.primitive.as_deref() == Some("Aura Channel"));
    let carried = channel.map_or("", |e| e.param_s("grants").trim());
    Some(if carried.is_empty() { bare } else { carried }.to_string())
}

/// The generic "<X> Aura" read (the table's `AiEv.aura_granted_rule` / `aura_granted_rules`): every carried
/// aura across the unit and its attached heroes — the base of "<X> Aura" ("X", any qualifier kept: "Bane in
/// Melee"), an `Aura Channel` entry handing its `grants` verbatim ("Ravage Aura" -> "Ravage(+1)"). Below
/// `EPOCH_73_V36` the read is the bare strip the table always applied. This is the DOOR's answer and it is
/// main's answer at EVERY epoch: every strip base, no skip — the skip of an entry the core already reads
/// under its own name (`aura_entry_reads_itself`) lives ONLY inside `expand_generic_aura`, the epoch-138
/// build_for leg. Additive and deduped in carried order; the aura entry itself is never removed. Reads the
/// registry; decides nothing beyond the grant channel.
pub fn table_aura_granted_bases(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Vec<String> {
    table_aura_granted_pairs(reg, p, rules_epoch, false)
        .into_iter()
        .map(|(_, base)| base)
        .collect()
}

/// The auras in `carried` (what one model's items give) that lend the living rest of the unit a rule, from
/// `EPOCH_199_MARK_GRANTS` on (GF / AoF army books 3.6.1): the unit has the rule from an aura (`granted`) and does not print it,
/// no living Hero of the unit bears the same aura (`heroes`, their rules), and it does more than place the unit.
pub fn lent_auras(
    reg: &mut Registries, system: &str, faction: &str, carried: &[String], granted: &[String], heroes: &[String], rules_epoch: u32,
) -> Vec<String> {
    let joins = crate::rules::book(system).hero_aura_at(rules_epoch).joins && system != crate::regiment::REGIMENTS;
    if !joins || !rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
        return Vec::new();
    }
    reg.set_rules_epoch(rules_epoch);
    let map = reg.rules_for(system);
    let places = |rule: &str| {
        map.lookup(faction, rule).is_some_and(|e| matches!(e.primitive.as_deref(), Some("Scout" | "Ambush" | "Infiltrate")))
    };
    let lends = |aura: &&String| aura_gives(map, faction, aura).is_some_and(|rule| granted.contains(&rule) && !places(&rule));
    carried.iter().filter(|aura| !heroes.contains(aura)).filter(lends).cloned().collect()
}

/// The generic aura expansion (`EPOCH_138_GENERIC_AURA`): every base the generic read hands joins
/// the unit's own list AND every attached hero's — the import twin's `_expand_auras` member loop, additive and
/// deduped (the loader's own exact-match test). This is the leg the core was missing: it expanded only its
/// frozen listed names, so an unlisted "<X> Aura" (not an Aura-Channel entry the fold already reads) was lost.
/// An entry the core already reads under its own name (`aura_entry_reads_itself`) is skipped HERE and ONLY
/// here — the new leg must not stack the same rule twice; the door (`table_aura_granted_bases`) keeps
/// answering as the table always did. Below 138 the profile passes through UNCLONED, so every
/// earlier-epoch replay is byte-exact.
pub(crate) fn expand_generic_aura<'a>(reg: &mut Registries, p: &'a Profile, rules_epoch: u32) -> Cow<'a, Profile> {
    if !rule_on(rules_epoch, crate::acts::EPOCH_138_GENERIC_AURA) {
        return Cow::Borrowed(p);
    }
    let bases: Vec<String> = table_aura_granted_pairs(reg, p, rules_epoch, true)
        .into_iter()
        .map(|(_, base)| base)
        .collect();
    if bases.is_empty() {
        // Nothing the listed-name waves missed (the common case: a profile with no unhandled
        // "<X> Aura"): pass the profile through UNCLONED.
        return Cow::Borrowed(p);
    }
    let mut expanded = p.clone();
    for base in bases.iter() {
        if !expanded.special_rules.iter().any(|r| r == base) {
            expanded.special_rules.push(base.clone());
            // Rules-must-log: the unit, the aura entry that fired, the grant.
            crate::sim::trace_rule("aura", &format!("{base} Aura (unit {})", p.name), &format!("grants '{base}'"));
        }
    }
    for hero in expanded.attached_hero_rules.iter_mut() {
        for base in bases.iter() {
            if !hero.iter().any(|r| r == base) {
                hero.push(base.clone());
            }
        }
    }
    Cow::Owned(expanded)
}

/// Rules 3.6 (`EPOCH_73_V36`): the Precision Charge / Fighter BASES pay the carrier model itself (its own rules). Below
/// the gate they read nothing; from it a model that also carries the Aura keeps the Aura's single +1 (the import copies
/// the base onto every Aura carrier). GD twin: `AiEv.precision_base_stands_down`.
fn precision_base_stands_down(p: &Profile, name: &str, rules_epoch: u32) -> bool {
    matches!(name, "Precision Charge" | "Precision Fighter")
        && (!rule_on(rules_epoch, EPOCH_73_V36) || has_special_rule(&p.special_rules, &format!("{name} Aura")))
}

/// The eight shooting `Shot Modifier` names `stamp_shot_modifier` folds flat or over 9" (also read by `shot_mod_notes_of`).
const SHOOT_SHOT_MODS: [&str; 8] = [
    "Good Shot",
    "Bad Shot",
    "Targeting Visor",
    "Enhanced Targeting Visor",
    "Precision Shooter Aura",
    "Buccaneer",
    "Enhanced Buccaneer",
    // Rung C data port (AUDIT_armybook_flanks_2026-09-02.md): Precision
    // Hunter is Targeting Visor's word-for-word twin ("+1 to hit rolls
    // when shooting at enemies over 9\" away") — same primitive, same
    // params shape, added here rather than a new name-literal branch.
    "Precision Hunter",
];

/// `RulesRegistry.unit_rules_of_primitive(shooter, "Shot Modifier")`,
/// main.gd:5681-5701 — scoped to this port's eight named carriers: B4's
/// (Good Shot, Bad Shot, Targeting Visor) plus block C3's four flat/over-9"
/// shooting siblings (Targeting Visor Boost, Precision Shooter Aura,
/// Buccaneer, Buccaneer Boost; `assets/solo/rules_mechanics_gf/aof.json`) plus
/// the rung-C data alias Precision Hunter (Targeting Visor's word-for-word
/// twin — AUDIT_armybook_flanks_2026-09-02.md).
/// Buccaneer's `over_in: 9` alone routes it into `hit_bonus_over9` (strictly
/// past 9"); everything else is flat — `phase: "shoot"` is read by nobody in
/// the table loop, so Precision Shooter Aura is simply a flat shooting bonus.
/// None of the eight sets `melee_only` / `all_attacks` / `when: charge`, so —
/// unlike the unit-level strikers above — the bonus never reaches `melee`,
/// only `shoot` (main.gd:5627-5636 excludes it from the melee branch on that
/// same gate). The melee-/charge-scoped members (Good Fighter, Precision
/// Fighter Aura, Precision Charge Aura) are stamped onto `Ctx` by `ctx_for`
/// (block C2); the runtime-gated ones — Mobile Artillery
/// (`requires_stationary`) and Grounded Precision (`terrain_within_in`) —
/// ride `shot_modifier_runtime_of` below (wave 3: their gates ARE the
/// runtime state), while Precision Feat (`uses_per_game`) stays out: a
/// once-per-game PLAYER CHOICE the table never automates, so stamping it
/// flat would be bug #489's over-credit.
fn stamp_shot_modifier(
    reg: &mut Registries, p: &Profile, shoot: &mut [ShootProfile], trace73: bool, rules_epoch: u32,
) {
    let mut flat = 0;
    let mut over9 = 0;
    // A weapon that prints Imprecise itself already pays its -1 in the dice fold (`ShootProfile::imprecise`); the unit's own
    // Imprecise must not charge it twice.
    let mut unit_imprecise = 0;
    for name in SHOOT_SHOT_MODS.iter().copied().chain(unit_imprecise_name(rules_epoch)) {
        if !unit_rule_active(reg, p, name) {
            continue;
        }
        let map = reg.rules_for(&p.game_system);
        let Some(e) = map.lookup(&p.faction_folder, name) else {
            continue;
        };
        let hb = e.param_i("hit_bonus", 0);
        let band = if e.param_f("over_in", 0.0) > 0.0 { "over 9in" } else { "flat" };
        trace_stamp(trace73 && hb != 0, "shot-modifier", name,
            &format!("{}: {} stamped {:+} to hit ({})", p.name, name, hb, band));
        if name == "Imprecise" {
            unit_imprecise += hb;
        } else if e.param_f("over_in", 0.0) > 0.0 {
            over9 += hb;
        } else {
            flat += hb;
        }
    }
    for sp in shoot.iter_mut() {
        sp.hit_bonus += flat + if sp.imprecise { 0 } else { unit_imprecise };
        sp.hit_bonus_over9 += over9;
    }
}

/// `EPOCH_96_PARITY_BATCH`: the unit-borne Imprecise joins the flat shooting Shot Modifier names (3.6 army books: the bearer gets
/// -1 to hit when attacking). Below the gate it stays unread, byte-exact.
fn unit_imprecise_name(rules_epoch: u32) -> Option<&'static str> {
    rule_on(rules_epoch, crate::acts::EPOCH_96_PARITY_BATCH).then_some("Imprecise")
}

/// `EPOCH_96_PARITY_BATCH`, melee leg: the unit carries Imprecise and its faction map names it a to-hit Shot Modifier.
fn unit_imprecise_carried(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> bool {
    unit_imprecise_name(rules_epoch).is_some()
        && unit_rule_active(reg, p, "Imprecise")
        && reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Imprecise")
            .is_some_and(|e| e.primitive.as_deref() == Some("Shot Modifier") && e.param_i("hit_bonus", 0) < 0)
}

/// Wave 3 — the Shot Modifier family's two RUNTIME-GATED shooting members,
/// stamped BY NAME (#489's lesson: naming them one by one keeps the rest of
/// the primitive uncredited). `stamp_shot_modifier` above covers the eight
/// flat/over-9" names whose bonuses are unconditional per weapon; these two
/// carry a runtime gate the table's own loop reads per shot
/// (main.gd:5761-5779): Mobile Artillery's `requires_stationary` (the
/// `moved_round == current_round` stamp, main.gd:5773-5775) and Grounded
/// Precision's `terrain_within_in` (the majority gate in
/// `terrain::majority_in_cover`). The core answers the first with the act-scope `moved`
/// flag (Ctx::moved_this_round, stamped at sim.rs's volley site) and the
/// second with its own cover read (Ctx::in_cover — the centre-probe
/// stand-in for the table's majority-of-models gate in the snapshot).
/// Returns `(mobile_artillery_hit, mobile_artillery_over_in,
/// grounded_precision_hit)`, zeros = nothing carried. Gated on
/// `rule_on(rules_epoch, EPOCH_6_TABLE_RULES)` (frozen at 6, never the
/// literal or `CURRENT_RULES_EPOCH`): the Gen-3 recorder stamps
/// `rules_epoch: 5` and keeps today's reading byte-exact.
fn shot_modifier_runtime_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> (i64, f64, i64) {
    if !rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
        return (0, 0.0, 0);
    }
    let (mut mobile_hit, mut mobile_over, mut grounded_hit) = (0, 0.0, 0);
    if unit_rule_active(reg, p, "Mobile Artillery") {
        if let Some(e) = reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Mobile Artillery") {
            mobile_hit = e.param_i("hit_bonus", 0);
            mobile_over = e.param_f("over_in", 0.0);
        }
    }
    if unit_rule_active(reg, p, "Grounded Precision") {
        if let Some(e) = reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Grounded Precision") {
            if e.param_f("terrain_within_in", 0.0) > 0.0 {
                grounded_hit = e.param_i("hit_bonus", 0);
            }
        }
    }
    (mobile_hit, mobile_over, grounded_hit)
}

/// Active shooting `Shot Modifier` entries in profile order (`shot_mod_notes_of`),
/// for the door's to-hit note composer. Covers the 8 static names plus the runtime-gated and feat entries.
fn shot_mod_notes_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> [ShotModNote; 4] {
    let mut out = [ShotModNote::default(); 4];
    let mut n = 0usize;
    let map = reg.rules_for(&p.game_system);
    for r in &p.special_rules {
        if n >= out.len() { break; }
        let name = base_rule_name(r);
        if name.is_empty() || out[..n].iter().any(|x| x.name == name) { continue; }
        let kind = if SHOOT_SHOT_MODS.contains(&name.as_str()) || unit_imprecise_name(rules_epoch) == Some(name.as_str()) { 0u8 }
            else if name == "Mobile Artillery" && rule_on(rules_epoch, EPOCH_6_TABLE_RULES) { 1 }
            else if name == "Grounded Precision" && rule_on(rules_epoch, EPOCH_6_TABLE_RULES) { 2 }
            else if name == "Precision Feat" && rule_on(rules_epoch, EPOCH_7_TABLE_RULES) { 3 }
            else { continue };
        let Some(e) = map.lookup(&p.faction_folder, &name) else { continue };
        if e.primitive.as_deref() != Some("Shot Modifier") { continue; }
        let bonus = e.param_i("hit_bonus", 0);
        if bonus == 0 || (kind == 2 && e.param_f("terrain_within_in", 0.0) <= 0.0) { continue; }
        out[n] = ShotModNote { name: crate::rules::intern(&name), bonus, over_in: e.param_f("over_in", 0.0), kind };
        n += 1;
    }
    out
}

/// One "Utility Buff" registry entry's params — `utility_buffs_of`
/// reads these keys for `sim::tray_utility_buff`. Baked per unit at build time
/// because the resolver walks `RulesRegistry.unit_rules_of_primitive(member,
/// "Utility Buff")` per bearer, once per activation.
#[derive(Debug, Clone, Default)]
pub struct UtilityBuff {
    pub name: String,
    /// `vs_target` — an ENEMY-side Mark, consumed at the attack seam
    /// (`sim::tray_vs_marks`), never at the pre-attack slot.
    pub vs_target: bool,
    /// `reposition_in` — the block-B2a movement arm (Re-Position Artillery).
    pub reposition_in: f64,
    pub range_in: f64,
    /// `target` — "friendly" / "friendly_caster" / "friendly_artillery" / "enemy".
    pub target: String,
    pub needs_los: bool,
    pub max_targets: i64,
    pub hit_mod: i64,
    pub casting_mod: i64,
    pub morale_mod: i64,
    /// `spell_token_drain` — MOR-16a: on a FAILED Morale test the picked
    /// enemy unit loses this many spell tokens (floor 0). Parsed only from
    /// `EPOCH_73_V36` on; below it the row is inert and no `Spell Drain`
    /// record is stamped.
    pub spell_token_drain: i64,
    /// `ap_mod` / `def_mod` / `defense_mod` — the seam 4 record shape (design
    /// §4 step 1), parsed ONLY from `EPOCH_7_TABLE_RULES` on (below 7 the
    /// fields stay 0 and the all-zero row keeps being dropped). NOT
    /// `range_bonus_in` (documented NO, design §4(d) step 3). The READS are
    /// PR 2 — nothing folds these yet.
    pub ap_mod: i64,
    pub def_mod: i64,
    pub defense_mod: i64,
    /// `move_mod` — the family's move-only knob (Great Musician, aof). Parsed
    /// ONLY from `EPOCH_12_MOVE_BUFF` on; below 12 it stays 0 and the all-zero
    /// row keeps being dropped.
    pub move_mod: i64,
    pub grants_rule: String,
    pub scope: String,
    /// `beneficiary` — "attackers" on the Mark family: the record belongs to
    /// whoever ATTACKS the bearer, never to the bearer's own net
    /// (main.gd:3652).
    pub beneficiary: String,
    pub once: bool,
    /// The PRECISION MARKERS trio's own shape (`EPOCH_61_PRECISION_MARKERS`):
    /// `bonus` — "per_removed_marker" (Spotter/Tag: each marker an attacking
    /// friendly unit removes is +1 to hit) or "per_placed_marker" (Target:
    /// EVERY friendly attack on the marked unit gets +markers, no removal —
    /// the book text has no removal clause). "" = not a marker entry.
    /// `markers` — the count one placement adds: the carried rule string's
    /// rating ("Precision Tag(2)"), else the entry's own `markers` param,
    /// else 1 (the PiercingTagEntry precedent, main.gd:17022's
    /// `maxi(rule_rating(raw), 1)`). `place_roll` — Spotter's 4+ die, 0 = no
    /// roll (Tag/Target auto-place). `uses_per_game` — 1 on Tag/Target, 0 =
    /// once per activation (Spotter). Parsed ONLY from 59 on; below it the
    /// fields stay default and the placeholder rows keep reporting
    /// Unimplemented, byte-exact.
    pub bonus: String,
    pub markers: i64,
    pub place_roll: i64,
    pub uses_per_game: i64,
}

/// The twelve "Utility Buff" names the wave-2 port reads at runtime, stamped
/// only from `rules_epoch` 4 on. Of the other 18 family names wave 3 ported
/// the two marks whose records this core now consumes (`sim::ctx_live` +
/// the volley sight/range seams); the remaining 16 stay stamped-but-unconsumed
/// (audited 2026-09-05: the grant-only names' nine granted names are read at
/// no `mods::granted`/`granted_vs` call site, `casting_mod` is recorded but
/// `Role::Casting` is never summed, and `range_bonus_in` is not
/// modeled on `UtilityBuff` (`move_mod` joined the record shape AND its
/// move-seam read at `EPOCH_12_MOVE_BUFF`, the Great Musician port) —
/// `record_buff` drops the all-zero row (`ap_mod`/
/// `def_mod`/`defense_mod` joined the record shape at `EPOCH_7_TABLE_RULES`,
/// seam 4 step 1; their reads are PR 2) — their seams still do not exist on
/// this core).
const WAVE2_UTILITY_BUFF_RULES: [&str; 12] = [
    "Unwieldy Debuff",
    "Unpredictable Shooter Mark",
    "Versatile Attack Buff",
    "Slayer Mark",
    "Piercing Assault Buff",
    "Piercing Shooting Mark",
    "Piercing Fighting Mark",
    "Enhanced Self-Repair Buff",
    "Enhanced Cursed Undead Buff",
    "Enhanced Angelic Blessing Buff",
    "Enhanced Hold the Line Buff",
    "Enhanced Primal Buff",
];


#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StormFacet { Shred, Surge, Bane, Ap1 }

/// One carried "Storm of X" burst (main.gd:17231, the table's automation):
/// once per game, when ACTIVATED, before attacking — roll `dice`, per
/// `trigger`+ one enemy unit within `range_in` takes `hits` hits w/ `facet`.
#[derive(Debug, Clone, PartialEq)]
pub struct StormSpec {
    pub name: String,
    pub dice: i64, pub trigger: i64, pub range_in: f64,
    pub hits: i64, pub facet: StormFacet,
}

/// The Storm Attack family's stamp (wave 3): every carried "Storm Attack"
/// entry, read off its OWN params, gated on the FROZEN `EPOCH_6_TABLE_RULES`
/// — the fleet stamps `rules_epoch: 5` and wave 3's rules do not exist in
/// that recorder, so a record below 6 must never carry them.
fn storm_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Vec<StormSpec> {
    if !rule_on(rules_epoch, EPOCH_6_TABLE_RULES) { return Vec::new(); }
    let map = reg.rules_for(&p.game_system);
    let mut seen = std::collections::HashSet::new();
    p.special_rules.iter().chain(p.item_grants.iter())
        .filter_map(|raw| {
            let n = base_rule_name(raw);
            (!n.is_empty() && seen.insert(n.clone())).then_some(n)
        })
        .filter_map(|n| map.lookup(&p.faction_folder, &n)
            .filter(|e| e.primitive.as_deref() == Some("Storm Attack")).map(|e| (n, e)))
        .map(|(n, e)| StormSpec {
            name: n, dice: e.param_i("dice", 3), trigger: e.param_i("trigger_target", 2),
            range_in: e.param_f("range_in", 12.0), hits: e.param_i("hits", 3),
            facet: match e.param_s("facet") { "shred" => StormFacet::Shred, "surge" => StormFacet::Surge,
                "bane" => StormFacet::Bane, _ => StormFacet::Ap1 }, // the table's own `sp.get("facet", "ap1")` fallback
        })
        .collect()
}

/// One carried "Crossing Attack(X)" — the automatic roll in
/// `sim::tray_crossing_attack` runs once per activation,
/// when the executed move trails pass through enemy units, pick the NEAREST
/// crossed one and roll X dice; each `wound_target`+ is one DIRECT wound (no
/// save; Regeneration applies — the text has no ignore clause).
#[derive(Debug, Clone, PartialEq)]
pub struct CrossingAttackSpec {
    /// The rule's own rating ("Crossing Attack(2)" -> 2, bare -> 1): the
    /// table's `maxi(int(ed["rating"]), 1)`.
    pub dice: i64,
    pub wound_target: i64,
}
/// The Crossing Attack stamp (wave-4 follow-up, rules-crossing-attack): read
/// BY NAME off the unit's own rule list (never the primitive whole, #489),
/// gated on the FROZEN `EPOCH_7_TABLE_RULES` — a record below 7 keeps `None`
/// and replays byte-exact. No aura couples to the name; the rule arrives via
/// upgrade-package gains the import folds into the unit's rule list.
fn crossing_attack_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Option<CrossingAttackSpec> {
    if !rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
        return None;
    }
    let map = reg.rules_for(&p.game_system);
    for raw in p.special_rules.iter().chain(p.item_grants.iter()) {
        let n = base_rule_name(raw);
        if n != "Crossing Attack" {
            continue;
        }
        let Some(e) = map.lookup(&p.faction_folder, &n) else {
            continue;
        };
        return Some(CrossingAttackSpec {
            dice: rule_rating(raw, 0).max(1),
            wound_target: e.param_i("wound_target", 6),
        });
    }
    None
}

/// The Teleport/Ethereal read (#816 PR 2): by NAME, `EPOCH_8_PLANNER_MENU`
/// -gated (#831's epoch-8 move — the epoch-7 corpus was recorded without the
/// Reposition candidate, so nothing of the port is live below 8). Cap by
/// NAME: Teleport 3"/6", others (Ethereal) flat 6".
#[derive(Debug, Clone, PartialEq)]
pub struct TeleportSpec {
    pub name: String, // the cap key and the log subject
    pub standalone_reposition: bool,
}

pub fn teleport_cap_in(rule: &str, rush: bool) -> f64 {
    if rule != "Teleport" || rush { 6.0 } else { 3.0 }
}

/// The bearer's teleport rule name (`SoloController.teleport_rule_name`, #782): "Teleport" when the printed Teleport
/// rule is active in the unit's book, else the first other Teleport-primitive name it carries (printed or granted, e.g.
/// Ethereal). "" = no teleport family name and the unit never repositions.
pub fn teleport_rule_name(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> String {
    reg.set_rules_epoch(rules_epoch);
    if unit_rule_active(reg, p, "Teleport") {
        return "Teleport".to_string();
    }
    let map = reg.rules_for(&p.game_system);
    let rows = crate::rules::primitive_rows(&p.special_rules, &p.item_grants, "Teleport", |name| {
        map.lookup(&p.faction_folder, name).map(|e| (e.primitive.clone().unwrap_or_default(), ()))
    });
    rows.into_iter().find(|(name, _, _)| name != "Teleport").map_or_else(String::new, |(name, _, _)| name)
}

/// The stamp (`crossing_attack_of` pattern): the FIRST Teleport-primitive name.
fn teleport_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Option<TeleportSpec> {
    if !rule_on(rules_epoch, EPOCH_8_PLANNER_MENU) { return None; }
    let map = reg.rules_for(&p.game_system);
    p.special_rules.iter().chain(p.item_grants.iter()).map(|raw| base_rule_name(raw))
        .find(|n| (*n == "Teleport" && map.lookup(&p.faction_folder, n).is_some())
            || *n == "Ethereal"
            || map.lookup(&p.faction_folder, n).filter(|e| e.primitive.as_deref() == Some("Teleport")).is_some())
        .map(|n| TeleportSpec {
            standalone_reposition: n != "Teleport" || !rule_on(rules_epoch, EPOCH_66_DISTANCE_TRUTH),
            name: n,
        })
}

/// One carried "Surprise Attack" — counts as having Infiltrate; the first
/// time the unit activates, its owner selects one enemy unit within 6" and in
/// sight and rolls X dice, each 2+ inflicting one hit with AP(1). The
/// gf/aof registry entry carries the burst's own params and the rating is
/// the X; the pick is the Storm Attack port's descending pick (the table's
/// own burst arm is the audit-B open question — this read is the book text).
#[derive(Debug, Clone, PartialEq)]
pub struct SurpriseAttackSpec {
    /// The rule's own rating ("Surprise Attack(2)" -> 2, bare -> 1): the X.
    pub dice: i64,
    pub range_in: f64,
    pub trigger: i64,
    pub ap: i64,
    pub needs_los: bool,
}

/// The Surprise Attack stamp (wave-5, rules-surprise-attack): read BY NAME off
/// the unit's own rule list, gated on the FROZEN `EPOCH_7_TABLE_RULES`; the
/// alias's arrival ring is `deployment::arrival_rings`.
fn surprise_attack_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Option<SurpriseAttackSpec> {
    if !rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
        return None;
    }
    let map = reg.rules_for(&p.game_system);
    for raw in p.special_rules.iter().chain(p.item_grants.iter()) {
        let n = base_rule_name(raw);
        if n != "Surprise Attack" {
            continue;
        }
        let Some(e) = map.lookup(&p.faction_folder, &n) else {
            continue;
        };
        return Some(SurpriseAttackSpec { dice: rule_rating(raw, 0).max(1), range_in: e.param_f("range_in", 6.0),
            trigger: e.param_i("trigger_target", 2), ap: e.param_i("ap", 1),
            needs_los: e.param_b_or("needs_los", true) });
    }
    None
}

/// One carried "Grounded Speed" — aof Volcanic Dwarves 3.5.3, the registry's
/// own params (`rules_mechanics_aof.json:8470`): "+2\" on Advance, +4\" on
/// Rush/Charge during this activation" while "most of them [the models] are
/// within 1\" of terrain when activated" — a PER-ACTIVATION conditional band,
/// so the condition is evaluated live at the move seam (sim.rs), never
/// pre-folded into the recorded bands.
#[derive(Debug, Clone, PartialEq)]
pub struct GroundedSpeedSpec {
    pub advance_mod: i64,
    pub rush_mod: i64,
    /// The entry's own proximity ("within 1\" of terrain"), inches.
    pub terrain_within_in: f64,
}

/// The Grounded Speed stamp (wave 5 (d), rules-grounded-speed): read BY NAME
/// off the unit's own rule list, gated on the FROZEN `EPOCH_7_TABLE_RULES` —
/// a record below 7 keeps `None` and replays byte-exact. The per-activation
/// "most models within 1\" of terrain" condition is answered by the move seam
/// from this core's own terrain picture (`terrain::base_in_terrain` with the
/// base radius widened by `terrain_within_in`), the Fatigue Debuff tray (#764)
/// being the nearest per-activation-read precedent.
fn grounded_speed_of(
    reg: &mut Registries,
    p: &Profile,
    rules_epoch: u32,
) -> Option<GroundedSpeedSpec> {
    if !rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
        return None;
    }
    let map = reg.rules_for(&p.game_system);
    for raw in p.special_rules.iter().chain(p.item_grants.iter()) {
        let n = base_rule_name(raw);
        if n != "Grounded Speed" {
            continue;
        }
        let Some(e) = map.lookup(&p.faction_folder, &n) else {
            continue;
        };
        return Some(GroundedSpeedSpec {
            advance_mod: e.param_i("advance_mod", 0),
            rush_mod: e.param_i("rush_mod", 0),
            terrain_within_in: e.param_f("terrain_within_in", 1.0),
        });
    }
    None
}

/// One carried "Reanimation" — the activation trigger
/// in `sim::tray_reanimation` runs once per activation, BEFORE the
/// action, roll as many dice as the unit could restore wounds; each 5+
/// restores one model/wound. The base rule reaches profiles only through the
/// aura ("Reanimation Aura" -> AURA_CHANNEL_NAMES; the epoch-6 fold grants
/// "Reanimation" onto the unit and every attached hero).
#[derive(Debug, Clone, PartialEq)]
pub struct ReanimationSpec {
    /// The entry's own `restore_target` — the table's `unit_param` read with
    /// REANIMATION_TARGET as fallback (5, every book entry's value; the
    /// mechanics maps are hand-maintained in the repo under `assets/solo/`).
    pub target: i64,
}

/// The Reanimation stamp (wave-4 follow-up, rules-reanimation): read BY NAME
/// off the unit's own rule list — EXACT base name ("Reanimation" is a prefix
/// of "Reanimation Aura", the confusion the gate must not make) — gated on
/// the FROZEN `EPOCH_7_TABLE_RULES`; a record below 7 keeps `None`.
fn reanimation_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Option<ReanimationSpec> {
    if !rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
        return None;
    }
    let carried = p
        .special_rules
        .iter()
        .chain(p.item_grants.iter())
        .any(|r| base_rule_name(r) == "Reanimation");
    if !carried {
        return None;
    }
    reg.rules_for(&p.game_system)
        .lookup(&p.faction_folder, "Reanimation")
        .map(|e| ReanimationSpec { target: e.param_i("restore_target", 5) })
}

/// One carried "Speed Feat" — the once-per-game move bonus, the latch's
/// first reader (FEAT PR 1, docs/archive/plans/FEAT_DESIGN_2026-09-08.md §4): the
/// table's move pass spends it at `rounds_left <= 2`
/// (solo_controller.gd:1704-1726) and rides `+advance_mod`/+`rush_mod` on
/// that one activation's bands. The READ is a runtime state read — the
/// latch lives in `State.feats_used`, never in statics (unit.rs:794's
/// dead-data rule) — so this stamp carries only the entry's own params for
/// the move seam, and NEVER touches `move_rule_mods`.
#[derive(Debug, Clone, PartialEq)]
pub struct SpeedFeatSpec {
    pub name: String,
    pub advance_mod: f64,
    pub rush_mod: f64,
}

/// The Speed Feat stamp (wave-5 group (b)): read BY NAME off the unit's own
/// rule list (`crossing_attack_of`'s shape), gated on the FROZEN
/// `EPOCH_7_TABLE_RULES` — a record below 7 keeps `None`, the statics are
/// byte-identical, and the recorder's `feats_used` key cannot exist yet.
fn speed_feat_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Option<SpeedFeatSpec> {
    if !rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
        return None;
    }
    let map = reg.rules_for(&p.game_system);
    for raw in p.special_rules.iter().chain(p.item_grants.iter()) {
        let n = base_rule_name(raw);
        if n != "Speed Feat" {
            continue;
        }
        let Some(e) = map.lookup(&p.faction_folder, &n) else {
            continue;
        };
        return Some(SpeedFeatSpec {
            name: n,
            // The table's own fallbacks (solo_controller.gd:1716-1717).
            advance_mod: e.param_f("advance_mod", 2.0),
            rush_mod: e.param_f("rush_mod", 2.0),
        });
    }
    None
}

/// FEAT PR 3 (docs/archive/plans/FEAT_DESIGN_2026-09-08.md §3-4, PRs 3+4 folded by
/// coordinator ruling) — the two aof once-per-game latch feats, stamped BY
/// NAME (the #489 lesson): "Precision Feat" (ghostly_undead +
/// ossified_undead, primitive `Shot Modifier`, params hit_bonus 1 /
/// all_attacks true) and "Piercing Feat" (ogres, primitive
/// `Piercing Assault`, params ap_bonus 1 / condition any_attack). Both
/// carry `uses_per_game: 1` — dead data on the table's own resolver
/// (`AiCombatMath.conditional_ap_bonus` ai_combat_math.gd:410-437 answers
/// the four conditional-AP spellings and never reads it; `stamp_shot_modifier`
/// above keeps Precision Feat OUT for exactly this reason) — so the stamp
/// demands it: the params land only on a once-per-game entry, and the
/// once-per-game ledger is the #827 FEAT latch, spent by the resolve seams
/// (sim.rs), never by statics (unit.rs:794's dead-data rule). Gated on the
/// FROZEN `EPOCH_7_TABLE_RULES`: a record below 7 keeps the zeros and
/// replays byte-exact.
fn feat_latch_stamps(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> (i64, i64) {
    if !rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
        return (0, 0);
    }
    let map = reg.rules_for(&p.game_system);
    let read = |name: &str, param: &str, primitive: &str| -> i64 {
        if !has_exact_rule(&p.special_rules, name) && !has_exact_rule(&p.item_grants, name) {
            return 0;
        }
        let Some(e) = map.lookup(&p.faction_folder, name) else {
            return 0;
        };
        if e.primitive.as_deref() != Some(primitive) || e.param_i("uses_per_game", 0) <= 0 {
            return 0;
        }
        e.param_i(param, 0).max(0)
    };
    (
        read("Precision Feat", "hit_bonus", "Shot Modifier"),
        read("Piercing Feat", "ap_bonus", "Piercing Assault"),
    )
}
/// One carried "Mind Control" entry with the fatigue payload — the table's
/// pre-attack slot in `sim::tray_fatigue_debuff`.
/// Only the "Fatigue Debuff" literal is stamped BY NAME (the #489
/// trusted-whole rule: no `rules_of_primitive` loop over an untracked
/// primitive — the family's OTHER carriers ride the separate
/// `mind_control_of` stamp), so the name is the entry's own and the params come off the
/// SAME entry: `range_in` (printed default 18"), `needs_los` and `effect`.
#[derive(Debug, Clone, PartialEq)]
pub struct FatigueDebuffSpec {
    pub name: String,
    pub range_in: f64,
    pub needs_los: bool,
    /// `effect` — only "fatigue" is read; the displacement arm stays unported.
    pub effect: String,
}

impl FatigueDebuffSpec {
    /// The pick uses the EXACT `sim::utility_targets` scoring for the
    /// bearer's enemy choice with `range_in` and `needs_los`.
    /// Pick the best alive+Tough enemy, centre-to-centre range, sight
    /// when the entry asks for it.
    pub fn as_pick(&self) -> UtilityBuff {
        UtilityBuff {
            name: self.name.clone(),
            range_in: self.range_in,
            target: "enemy".into(),
            needs_los: self.needs_los,
            max_targets: 1,
            ..Default::default()
        }
    }
}

/// One carried "Reckless Piercing" entry — main.gd:16937-16971, the
/// round-scoped AP stamp: at activation one die at `roll_target` gives the
/// bearer's chain `ap_bonus` when attacking until round end, a 1 gives its
/// enemies `backfire_ap` against it instead.
#[derive(Debug, Clone, PartialEq)]
pub struct RecklessPiercingSpec {
    pub name: String,
    pub roll_target: i64,
    pub ap_bonus: i64,
    pub backfire_ap: i64,
}

/// The Reckless Piercing stamp (wave-4 follow-up, epoch 7): the self-named
/// primitive read BY NAME (the only carrier path is the "Reckless Piercing
/// Aura" grant, which `apply_aura_channel` expands before this read), gated
/// on the FROZEN `EPOCH_7_TABLE_RULES`.
fn reckless_piercing_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Vec<RecklessPiercingSpec> {
    if !rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
        return Vec::new();
    }
    let map = reg.rules_for(&p.game_system);
    let mut seen = std::collections::HashSet::new();
    p.special_rules.iter().chain(p.item_grants.iter())
        .filter_map(|raw| {
            let n = base_rule_name(raw);
            (n == "Reckless Piercing" && seen.insert(n.clone())).then_some(n)
        })
        .filter_map(|n| map.lookup(&p.faction_folder, &n)
            .filter(|e| e.primitive.as_deref() == Some("Reckless Piercing")).map(|e| (n, e)))
        .map(|(n, e)| RecklessPiercingSpec {
            name: n,
            roll_target: e.param_i("roll_target", 2),
            ap_bonus: e.param_i("ap_bonus", 1),
            backfire_ap: e.param_i("backfire_ap", 1),
        })
        .collect()
}

/// The Fatigue Debuff stamp (wave-4 follow-up, epoch 7): the one "Mind
/// Control" entry this core reads, gated on the FROZEN
/// `EPOCH_7_TABLE_RULES` — a record below 7 must never carry it.
fn fatigue_debuff_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Vec<FatigueDebuffSpec> {
    if !rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
        return Vec::new();
    }
    let map = reg.rules_for(&p.game_system);
    let mut seen = std::collections::HashSet::new();
    p.special_rules.iter().chain(p.item_grants.iter())
        .filter_map(|raw| {
            let n = base_rule_name(raw);
            (n == "Fatigue Debuff" && seen.insert(n.clone())).then_some(n)
        })
        .filter_map(|n| map.lookup(&p.faction_folder, &n)
            .filter(|e| e.primitive.as_deref() == Some("Mind Control")).map(|e| (n, e)))
        .map(|(n, e)| FatigueDebuffSpec {
            name: n,
            range_in: e.param_f("range_in", 18.0),
            needs_los: e.param_b_or("needs_los", true),
            effect: e.param_s("effect").to_string(),
        })
        .collect()
}

/// One carried "Mind Control" entry with the displacement payload — the
/// SAME pre-attack slot's other arm (`sim::tray_mind_control`
/// via `MindControlSpec`): a Mind Control entry with no `effect` param whose failed
/// morale test moves the target up to `move_in` in a straight line.
#[derive(Debug, Clone, PartialEq)]
pub struct MindControlSpec {
    pub name: String,
    pub range_in: f64,
    pub needs_los: bool,
    /// `move_in` — the printed 6" straight-line shift (main.gd:17037).
    pub move_in: f64,
    /// `max_targets` — up to 3 in skirmish books from `EPOCH_198_GRANT_SCOPE` (198), 1 below it and in mass battle.
    pub max_targets: i64,
}

impl MindControlSpec {
    /// The pick rides the EXACT `utility_targets` scoring the table's
    /// enemy pick uses for the member (`target: "enemy"`, `range_in`, `needs_los`)
    /// in `sim::utility_targets` — the Fatigue Debuff twin's pick, displacement payload.
    pub fn as_pick(&self) -> UtilityBuff {
        UtilityBuff {
            name: self.name.clone(),
            range_in: self.range_in,
            target: "enemy".into(),
            needs_los: self.needs_los,
            max_targets: self.max_targets.max(1),
            ..Default::default()
        }
    }
}

/// The Mind Control stamp (wave-4 follow-up, epoch 7): the displacement arm
/// read BY NAME — the literal `Mind Control` entry the Fatigue Debuff stamp
/// deliberately leaves open — gated on the FROZEN `EPOCH_7_TABLE_RULES`.
fn mind_control_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Vec<MindControlSpec> {
    if !rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
        return Vec::new();
    }
    let multi = rule_on(rules_epoch, crate::acts::EPOCH_198_GRANT_SCOPE);
    let map = reg.rules_for(&p.game_system);
    let mut seen = std::collections::HashSet::new();
    p.special_rules.iter().chain(p.item_grants.iter())
        .filter_map(|raw| {
            let n = base_rule_name(raw);
            (n == "Mind Control" && seen.insert(n.clone())).then_some(n)
        })
        .filter_map(|n| map.lookup(&p.faction_folder, &n)
            .filter(|e| e.primitive.as_deref() == Some("Mind Control")).map(|e| (n, e)))
        .map(|(n, e)| MindControlSpec {
            name: n,
            range_in: e.param_f("range_in", 18.0),
            needs_los: e.param_b_or("needs_los", true),
            move_in: e.param_f("move_in", 6.0),
            max_targets: if multi { e.param_i("max_targets", 1).max(1) } else { 1 },
        })
        .collect()
}

/// One carried "Retreating Strike" entry — main.gd:5849-5877, the post-melee
/// Hit & Run strike: `maxi(rating,1) x alive` direct-wound dice at the shared
/// Ravage 6+, nearest enemy within the 3" melee gap, once per round.
#[derive(Debug, Clone, PartialEq)]
pub struct RetreatingStrikeSpec {
    pub name: String,
    /// The RAW rule string's parsed rating — `Retreating Strike(3)` carries 3,
    /// a bare name 0 (the handler's `maxi(.., 1)` floor applies).
    pub rating: i64,
    /// `trigger` — only "post_melee_move" is stamped; the plain Ravage dice
    /// profile at the melee seam is the base rule's own read.
    pub trigger: String,
}

/// The Retreating Strike stamp (wave-4 follow-up, epoch 7): the "Ravage"
/// primitive entry whose `trigger` param is "post_melee_move", read BY NAME
/// (the #489 rule — plain Ravage stays the melee seam's own read), gated on
/// the FROZEN `EPOCH_7_TABLE_RULES`. The rating comes off the RAW rule
/// string (`Retreating Strike(3)`), not the registry entry.
fn retreating_strikes_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Vec<RetreatingStrikeSpec> {
    if !rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
        return Vec::new();
    }
    let map = reg.rules_for(&p.game_system);
    let mut seen = std::collections::HashSet::new();
    p.special_rules.iter().chain(p.item_grants.iter())
        .filter_map(|raw| {
            let n = base_rule_name(raw);
            (n == "Retreating Strike" && seen.insert(n.clone()))
                .then_some((raw.clone(), n))
        })
        .filter_map(|(raw, n)| map.lookup(&p.faction_folder, &n)
            .filter(|e| e.primitive.as_deref() == Some("Ravage")).map(|e| (raw, e)))
        .filter(|(_, e)| e.param_s("trigger") == "post_melee_move")
        .map(|(raw, _e)| RetreatingStrikeSpec {
            name: base_rule_name(&raw),
            rating: rule_rating(&raw, 0),
            trigger: "post_melee_move".to_string(),
        })
        .collect()
}

/// One "Extended Buff Range" carrier's own registry params — wave-4
/// follow-up, epoch 7 (`SoloController.ebr_params_of` :959-966). The carrier
/// flag rides the SAME struct: `ebr.is_some()` answers "this profile carries
/// the rule", for the relay end and the target end alike.
#[derive(Debug, Clone, PartialEq)]
pub struct EbrStamp {
    /// `relay_range_in` — the 24" link between the two carriers.
    pub relay_range_in: f64,
    /// `hero_link_in` — 0.0 (GF/AoF/AoFR): the Hero must be IN the relay
    /// unit; > 0 (skirmish wording): any friendly Hero within that gap.
    pub hero_link_in: f64,
}

/// The Extended Buff Range stamp (wave-4 follow-up, epoch 7): the
/// self-named primitive read BY NAME, gated on the FROZEN
/// `EPOCH_7_TABLE_RULES` — a record below 7 must never carry it.
fn ebr_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Option<EbrStamp> {
    if !rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
        return None;
    }
    let map = reg.rules_for(&p.game_system);
    let mut seen = std::collections::HashSet::new();
    p.special_rules.iter().chain(p.item_grants.iter())
        .filter_map(|raw| {
            let n = base_rule_name(raw);
            (n == "Extended Buff Range" && seen.insert(n.clone())).then_some(n)
        })
        .find_map(|n| map.lookup(&p.faction_folder, &n)
            .filter(|e| e.primitive.as_deref() == Some("Extended Buff Range"))
            .map(|e| EbrStamp {
                relay_range_in: e.param_f("relay_range_in", 24.0),
                hero_link_in: e.param_f("hero_link_in", 0.0),
            }))
}

/// The rules `p`'s printed Buffs lend a friendly unit without a scope (`mods::lent_by_spells`).
pub(crate) fn buff_lends(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Vec<String> {
    utility_buffs_of(reg, p, rules_epoch, &mut Vec::new()).into_iter()
        .filter(|b| !b.vs_target && b.target != "enemy" && b.beneficiary != "attackers" && b.scope.is_empty() && !b.grants_rule.is_empty())
        .map(|b| b.grants_rule)
        .collect()
}

const THRUST_AURA: &str = "Thrust in Melee Aura";

/// Army books 3.6.1, Thrust in Melee Aura: the melee weapons of the bearer and its unit have Thrust. From
/// `EPOCH_199_MARK_GRANTS` it is stamped on them as Thrust in Melee is, no longer a buff the bearer gives itself. AoF: Regiments
/// keeps the buff.
fn thrust_aura_borne(p: &Profile, rules_epoch: u32) -> bool {
    rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)
        && p.game_system != crate::regiment::REGIMENTS
        && p.special_rules.iter().chain(&p.item_grants).any(|r| base_rule_name(r) == THRUST_AURA)
}

/// Every "Utility Buff" entry the unit carries, in `unit_rules_of_primitive`'s
/// own order (own rules then item grants, each base name once — rules_registry
/// .gd:155-176). The two printed defaults that differ between the arms are
/// resolved HERE, where `vs_target` is known: the friendly pick is 12" and
/// sight-free (main.gd:16493/16552), the Mark is 18" and needs sight (:16752/
/// :16758).
fn utility_buffs_of(reg: &mut Registries, p: &Profile, rules_epoch: u32, un: &mut Vec<Unimplemented>) -> Vec<UtilityBuff> {
    let mut out = Vec::new();
    let mut raws: Vec<&String> = p.special_rules.iter().collect();
    raws.extend(p.item_grants.iter());
    let map = reg.rules_for(&p.game_system);
    let mut seen: Vec<String> = Vec::new();
    for raw in raws {
        let n = base_rule_name(raw);
        if n.is_empty() || seen.contains(&n) {
            continue;
        }
        seen.push(n.clone());
        if n == THRUST_AURA && thrust_aura_borne(p, rules_epoch) {
            continue;
        }
        let Some(e) = map.lookup(&p.faction_folder, &n) else { continue };
        // EPOCH_96_PARITY_BATCH: the 3.6 text is a Mark (once per activation, before attacking, one enemy within 18" in line of sight;
        // friendly attacks against it get Bane once), so the Bane-primitive entry rides this path with the Shred Mark's knobs.
        let bane_mark = n == "Bane Mark" && rule_on(rules_epoch, crate::acts::EPOCH_96_PARITY_BATCH);
        if e.primitive.as_deref() != Some("Utility Buff") && !bane_mark {
            continue;
        }
        // WAVE 2 GATE (`acts::rule_on`, `EPOCH_5_TABLE_RULES`): these twelve names
        // are NEW behaviour — a record below rules_epoch 5 (Gen-2b's
        // stamping-gap window at 4 included) must never carry them.
        if !rule_on(rules_epoch, EPOCH_5_TABLE_RULES) && WAVE2_UTILITY_BUFF_RULES.contains(&n.as_str()) {
            continue;
        }
        // EPOCH_44_SURGE_MARK: the flipped Surge Mark entry is NEW mark data —
        // below the gate it reads as ABSENT (no utility-buff record, the mark
        // seam never fires), so every recorded corpus replays its own
        // stamp-only self-Surge (the stamp's name-based fallback leg).
        if n == "Surge Mark" && !rule_on(rules_epoch, EPOCH_44_SURGE_MARK) {
            continue;
        }
        // EPOCH_58_PRECISION_DEBUFF (the precision text sweep, 15.09.): the
        // enemy-target -1-to-hit debuff is NEW behaviour — below the gate the
        // entry reads as ABSENT (no utility-buff stamp, no record on any
        // ledger), so every corpus recorded before the bump replays
        // byte-exact; from 58 the seam's own enemy pick + record fold carry
        // the once row and the fold names itself (the tray_utility_buff
        // trace). The seam otherwise rode this row ungated at every epoch —
        // the gate is what pins "unchanged below 58".
        if n == "Precision Debuff" && !rule_on(rules_epoch, EPOCH_58_PRECISION_DEBUFF) {
            continue;
        }
        // DAT-17b: the flipped "Regeneration Buff" entry is a Utility Buff that
        // GRANTS Regeneration from `EPOCH_73_V36` on. Below the gate it read as
        // the carrier's own Regeneration fold, so it stamps no utility-buff row.
        if n == "Regeneration Buff" && !rule_on(rules_epoch, EPOCH_73_V36) {
            continue;
        }
        // FAB-C15: the flipped common "Stealth Buff" entry is a Utility Buff
        // that GRANTS Stealth from `EPOCH_73_V36` on. Below the gate it read as
        // the carrier's own Stealth alias, so it stamps no utility-buff row.
        if n == "Stealth Buff" && !rule_on(rules_epoch, EPOCH_73_V36) {
            continue;
        }
        // MOR-16a: "Spell Drain" is the 3.6 replacement for the carriers'
        // "Casting Debuff" — below `EPOCH_73_V36` the entry reads as ABSENT,
        // so the old Casting Debuff record keeps its reading and every
        // recorded corpus replays byte-exact.
        if n == "Spell Drain" && !rule_on(rules_epoch, EPOCH_73_V36) {
            continue;
        }
        let vs_target = e.param_b("vs_target");
        let target = match e.param_s("target") {
            _ if bane_mark => "enemy",
            "" => "friendly",
            s => s,
        };
        // EPOCH 15 MARK BENEFICIARY (the Precision-marks wrong-side fix): the
        // two Precision marks' `beneficiary: "attackers"` is NEW registry data
        // (the aofs ap_mod variant rides the same gate under its own name).
        // Below the gate the key reads as ABSENT, so the record lands in the
        // marked unit's own net — the wrong side every corpus recorded at 14 or
        // below was stamped with. gf dao_union's `Piercing Shooting Mark`
        // already carried the key since #870 and stays ungated. Computed BEFORE
        // the push — `name: n` below moves the name into the stamp.
        let mark_beneficiary_new = n == "Precision Fighting Mark"
            || n == "Precision Shooting Mark"
            || (n == "Piercing Shooting Mark" && p.game_system == "aofs");
        // EPOCH 59 PRECISION MARKERS — the trio's real shape (the placeholders
        // were dead data before). Below the gate the fields stay default, so
        // every pre-59 corpus replays its recorded Unimplemented row.
        let precision = rule_on(rules_epoch, EPOCH_61_PRECISION_MARKERS)
            && matches!(
                n.as_str(),
                "Precision Spotter" | "Precision Tag" | "Precision Target"
            );
        let (bonus, markers, place_roll, uses_per_game) = if precision {
            let rating = rule_rating(raw, 0);
            (
                e.param_s("bonus").to_string(),
                if rating > 0 { rating } else { e.param_i("markers", 1) }.max(1),
                e.param_i("place_roll", 0),
                e.param_i("uses_per_game", 0),
            )
        } else {
            (String::new(), 0, 0, 0)
        };
        // EPOCH_199_MARK_GRANTS (199): Utility Buff rows that carry `range_bonus_in` without `grants_rule`
        // (Increased Shooting Range Buff in gf/gff and gff/mega_corps Increased Shooting Range Mark) map to the
        // existing `RANGE_MARK_GRANT` shooting grant from epoch 199, keeping the JSON rows and <= 198 untouched.
        let range_bonus_grant = rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS)
            && e.param_s("grants_rule").is_empty()
            && e.param_f("range_bonus_in", 0.0) > 0.0;
        out.push(UtilityBuff {
            name: n,
            vs_target,
            reposition_in: e.param_f("reposition_in", 0.0),
            range_in: e.param_f("range_in", if vs_target || bane_mark { 18.0 } else { 12.0 }),
            target: target.to_string(),
            needs_los: e.param_b_or("needs_los", vs_target || bane_mark),
            max_targets: e.param_i("max_targets", 1).max(1),
            hit_mod: e.param_i("hit_mod", 0),
            casting_mod: e.param_i("casting_mod", 0),
            morale_mod: e.param_i("morale_mod", 0),
            spell_token_drain: if rule_on(rules_epoch, EPOCH_73_V36) {
                e.param_i("spell_token_drain", 0)
            } else {
                0
            },
            // SEAM 4 step 1 (design §4(d), the FROZEN `EPOCH_7_TABLE_RULES`):
            // the three ap/def knobs join the record shape — a row whose ONLY
            // knob is one of these lands on `record_buff`'s ledger from epoch
            // 7, below 7 they stay 0 so the row keeps being dropped and an old
            // corpus's stamps are unchanged.
            ap_mod: if rule_on(rules_epoch, EPOCH_7_TABLE_RULES) { e.param_i("ap_mod", 0) } else { 0 },
            def_mod: if rule_on(rules_epoch, EPOCH_7_TABLE_RULES) { e.param_i("def_mod", 0) } else { 0 },
            defense_mod: if rule_on(rules_epoch, EPOCH_7_TABLE_RULES) { e.param_i("defense_mod", 0) } else { 0 },
            // The MOVE-BUFF knob (the Great Musician port, the FROZEN
            // `EPOCH_12_MOVE_BUFF`): from epoch 12 a row whose ONLY knob is
            // `move_mod` lands on `record_buff`'s ledger AND rides the move
            // seam's band read — below 12 it stays 0 so the row keeps being
            // dropped and an old corpus's stamps are unchanged.
            move_mod: if rule_on(rules_epoch, EPOCH_12_MOVE_BUFF) { e.param_i("move_mod", 0) } else { 0 },
            grants_rule: if range_bonus_grant {
                crate::mods::RANGE_MARK_GRANT.to_string()
            } else if bane_mark {
                "Bane".to_string()
            } else {
                e.param_s("grants_rule").to_string()
            },
            scope: if range_bonus_grant && e.param_s("scope").is_empty() {
                "shooting".to_string()
            } else {
                e.param_s("scope").to_string()
            },
            // EPOCH 15 MARK BENEFICIARY — see `mark_beneficiary_new` above.
            beneficiary: if range_bonus_grant && target == "enemy" && e.param_s("beneficiary").is_empty() {
                "attackers".to_string()
            } else if mark_beneficiary_new && !rule_on(rules_epoch, EPOCH_15_MARK_BENEFICIARY) {
                String::new()
            } else if bane_mark {
                "attackers".to_string()
            } else {
                e.param_s("beneficiary").to_string()
            },
            once: e.param_b_or("once", true),
            bonus,
            markers,
            place_roll,
            uses_per_game,
        });
        // The ledger models eight knobs (hit / casting / morale / the three
        // ap-def knobs from `EPOCH_7_TABLE_RULES` / the move knob from
        // `EPOCH_12_MOVE_BUFF` / grant) and the movement arm. An entry whose
        // whole effect is a knob it does NOT carry — `range_bonus_in` — would
        // record an all-zero row that `record_buff` drops on the floor. Named
        // here rather than skipped in silence. The PRECISION MARKERS trio is
        // not one of them: its effect rides the marker pools and the
        // attackers-side record, stamped from `EPOCH_61_PRECISION_MARKERS`.
        let b = out.last().expect("just pushed");
        if !b.vs_target && b.reposition_in <= 0.0 && b.grants_rule.is_empty() && b.bonus.is_empty()
            && b.spell_token_drain == 0
            && (b.hit_mod, b.casting_mod, b.morale_mod, b.ap_mod, b.def_mod, b.defense_mod, b.move_mod)
                == (0, 0, 0, 0, 0, 0, 0) {
            un.push(Unimplemented { rule: b.name.clone(), why:
                "Utility Buff params carry no hit/casting/morale/ap/def/move mod and no grants_rule, so this resolver records nothing — main.gd:16534 builds the same three keys and _solo_record_spell_mod:3663 drops the all-zero row. If the rule works on the table it does so at a seam this port does not claim".into() });
        }
    }
    out
}

/// The Ambush family's own stamp (rules-wave2-ambush, 2026-09-04): three
/// registry names that ride the "Ambush" primitive, each read at its OWN
/// literal — never a `rules_of_primitive` loop, the #489 trusted-whole trap
/// (an untracked primitive's token alone over-credits every name under it).
/// Gated `rule_on(rules_epoch, EPOCH_5_TABLE_RULES)`, frozen at `5` (the
/// stamping-gap fix, NOT the naive `4` — see `acts::EPOCH_5_TABLE_RULES`): a
/// wave-3 bump of `CURRENT_RULES_EPOCH` must not re-date these reads.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct AmbushFamily {
    /// "Ambushing Piercing Shot": `counts_as: "Ambush"` — the unit deploys AS
    /// an ambusher. Read here; the deploy-flag seam itself (list-side
    /// `_deploy_flags` has no live-registry reading) is a future port.
    pub counts_as_ambush: bool,
    /// The same name's shooting half: AP(+1) on the round the unit ARRIVES
    /// via Ambush (GF v3.5.3 rule text; the registry fields no AP param, the
    /// fixed +1 is the table's own hardcode shape — the Shred precedent).
    pub deploy_round_ap: i64,
    /// "Rapid Ambush": the round the carrier may first arrive from
    /// (`arrive_from_round`), the table's `ambush_earliest_round` :9832-9835
    /// hardcode as fallback. 0 = no Rapid Ambush (plain Ambush "round 2", the
    /// caller owns that answer).
    pub arrive_from_round: i64,
    /// "Ambush Re-Deployment": `re_reserve` + `uses_per_game` — the entry's
    /// params, read and stamped. The once-per-game withdraw beat itself is a
    /// future port: an OPTIONAL end-of-activation choice needs a core seam
    /// (and a policy) this wave does not invent.
    pub re_reserve: bool,
    pub re_reserve_uses: i64,
}

/// The landing band's depth when the registry entry carries no `within_in`, for records below
/// `EPOCH_121_REINFORCEMENT_WHOLE_COPY` (the 3.5.3 books' 12"); `reinforcement_edge_in_at` reads the epoch.
pub const REINFORCEMENT_EDGE_IN: f64 = 12.0;

/// The band's depth when the rules map names none: 12" below `EPOCH_121_REINFORCEMENT_WHOLE_COPY`, the 3.6 books' 9"
/// from it (army books 3.6.1: "fully within 9" of any table edge"; the table's own fallback is 9").
pub fn reinforcement_edge_in_at(rules_epoch: u32) -> f64 {
    if rule_on(rules_epoch, crate::acts::EPOCH_121_REINFORCEMENT_WHOLE_COPY) { 9.0 } else { REINFORCEMENT_EDGE_IN }
}

/// `SoloController`'s Reinforcement block (solo_controller.gd:5963-6150): the
/// two params of the mechanics entry the core reads. The other four
/// (`trigger`, `redeploy`, `timing`, `no_objective_on_arrival`) are the shape
/// of the seam itself and are answered by where the beat sits, not by a field.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct Reinforcement {
    /// `params.within_in` — the band's depth in inches. `0.0` means "not a
    /// carrier", the `coordinate_range_in` shape: a carrier without a landing
    /// zone cannot come back at all.
    pub within_in: f64,
    /// `params.once` — the promise is kept ONCE. The table keeps it twice
    /// over: a spent stamp on the original (`reinforcement_spent`,
    /// main.gd:10344) and a copy that no longer carries the rule
    /// (`reinforcement_copy_rules` :6055). The core has one unit index for
    /// both, so the flag is all it has.
    pub once: bool,
}

/// `UnitStatic.reinforcement` — read BY NAME behind the FROZEN
/// `EPOCH_7_TABLE_RULES`; a record below 7 keeps the default and never
/// withdraws. `Grounded Reinforcement` and `Grounded Reinforcement Aura` are
/// DIFFERENT rules under other primitives (`sim.rs:1837`, `unit.rs:2281`) —
/// `unit_rule_active`'s exact-name match is what keeps them apart.
fn reinforcement_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Reinforcement {
    if !rule_on(rules_epoch, EPOCH_7_TABLE_RULES) || !unit_rule_active(reg, p, "Reinforcement") {
        return Reinforcement::default();
    }
    let map = reg.rules_for(&p.game_system);
    match map.lookup(&p.faction_folder, "Reinforcement") {
        Some(e) => Reinforcement {
            within_in: e.param_f("within_in", reinforcement_edge_in_at(rules_epoch)),
            once: e.param_b_or("once", true),
        },
        None => Reinforcement { within_in: reinforcement_edge_in_at(rules_epoch), once: true },
    }
}

/// `Spawn`'s reach when the registry entry carries no `place_in`. 6" in all
/// nine shipped entries (gf 4 factions, aof 5).
pub const SPAWN_PLACE_IN: f64 = 6.0;

/// `Spawn`'s reach when the registry entry carries no `place_in`. 6" in all
/// nine shipped entries (gf 4 factions, aof 5).
/// `UnitStatic.spawn` — the S5 summon's read params, the same pair the
/// table takes off the entry (`_solo_try_spawn`, main.gd:17399 `place_in`,
/// `:17394` `once_per_game`). Default (`place_in == 0.0`) below
/// `EPOCH_7_TABLE_RULES` and for every non-carrier.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Spawn {
    /// `params.place_in` — the fresh copy lands fully within this many inches
    /// of where the carrier stood. `0.0` means "not a carrier".
    pub place_in: f64,
    /// `params.once_per_game` — the summon is offered ONCE. Read as the
    /// reason a spent carrier never summons again; a hypothetical
    /// `once_per_game: false` entry (none ships) is declined outright rather
    /// than half-modelled, the same call Reinforcement's `once` makes.
    pub once_per_game: bool,
    /// EPOCH 8 — the raw `Spawn(<name> [<n>])` string the carrier carries.
    /// The header map's KEY half (`spawn:<carrier_key>:<raw>`); empty = the
    /// bare name, which names no template and never mints one.
    pub raw: String,
    /// EPOCH 8 — the NAMED unit off the raw string: the template the record
    /// header's `spawn_profiles` map ships and the beat mints. Never the
    /// carrier's own profile — that fallback is the #823 fidelity break.
    pub name: String,
    /// EPOCH 8 — the bracketed model count off the raw string.
    pub count: i64,
}

/// `UnitStatic.spawn` — read BY NAME behind the FROZEN
/// `EPOCH_7_TABLE_RULES`, mirroring `reinforcement_of`. The table matches the
/// name per member and model (`RulesRegistry.has_primitive`, main.gd:17380);
/// the core's statics are per profile, so one read per profile is the same
/// granularity `reinforcement_of` already uses. The NAMED target rides on top
/// behind `EPOCH_8_PLANNER_MENU` (SPAWN_DESIGN_2026-09-08 §3.2(b)): below the
/// gate a record reads no target at all, so nothing new is looked up.
fn spawn_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Spawn {
    if !rule_on(rules_epoch, EPOCH_7_TABLE_RULES) || !unit_rule_active(reg, p, "Spawn") {
        return Spawn::default();
    }
    let map = reg.rules_for(&p.game_system);
    let (place_in, once_per_game) = match map.lookup(&p.faction_folder, "Spawn") {
        Some(e) => (e.param_f("place_in", SPAWN_PLACE_IN), e.param_b_or("once_per_game", true)),
        None => (SPAWN_PLACE_IN, true),
    };
    let mut spawn = Spawn { place_in, once_per_game, ..Spawn::default() };
    if rule_on(rules_epoch, EPOCH_8_PLANNER_MENU) {
        if let Some((raw, name, count)) = spawn_target_rule(&p.special_rules) {
            spawn.raw = raw;
            spawn.name = name;
            spawn.count = count;
        }
    }
    spawn
}

/// The Ambush family's per-profile read (`UnitStatic.ambush_family`): each
/// name gated by `unit_rule_active` — the unit carries it AND the map fields
/// it for this (system, faction) — with the entry's own params on top.
fn ambush_family_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> AmbushFamily {
    let mut f = AmbushFamily::default();
    if !rule_on(rules_epoch, EPOCH_5_TABLE_RULES) {
        return f;
    }
    for n in [
        "Ambushing Piercing Shot",
        "Rapid Ambush",
        "Ambush Re-Deployment",
    ] {
        if !unit_rule_active(reg, p, n) {
            continue;
        }
        let Some(e) = reg.rules_for(&p.game_system).lookup(&p.faction_folder, n) else {
            continue;
        };
        match n {
            "Ambushing Piercing Shot" => {
                f.counts_as_ambush = e.param_s("counts_as") == "Ambush";
                f.deploy_round_ap = 1;
            }
            "Rapid Ambush" => {
                f.arrive_from_round = e.param_i("arrive_from_round", 1).max(0);
            }
            _ => {
                f.re_reserve = e.param_b("re_reserve");
                f.re_reserve_uses = e.param_i("uses_per_game", 1).max(0);
            }
        }
    }
    f
}

/// The deployment-phase "Re-Deployment" per-carrier read
/// (`UnitStatic.re_deployment_max_units`): the entry's own `max_units`
/// (`RulesRegistry.unit_param(gu, "Re-Deployment", "max_units", 2)`,
/// solo_controller.gd:9642). Gated `rule_on(rules_epoch,
/// EPOCH_7_TABLE_RULES)` — the epoch-7 frozen constants gate every new read.
/// `pub(crate)` for `deployment::redeploy_carrier`, the table's door read.
pub(crate) fn re_deployment_max_units_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> i64 {
    if !rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
        return 0;
    }
    if !unit_rule_active(reg, p, "Re-Deployment") {
        return 0;
    }
    match reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Re-Deployment") {
        Some(e) => e.param_i("max_units", 2).max(0),
        None => 2, // the table's own fallback (solo_controller.gd:9642)
    }
}

/// One "Piercing Tag" registry entry the unit carries — wave 3's marker
/// family (`sim::tray_piercing_tag`, the three registry
/// names that ride the "Piercing Tag" primitive). The table's resolver reads
/// exactly these per entry, in `unit_rules_of_primitive`'s own order:
/// `range_in` (its GDScript default 24.0), `needs_los` (default true) and the
/// RAW rule string's parsed rating — `maxi(rule_rating(str(raw)), 1)`
/// (main.gd:17022; the params' `"rating": "X"` placeholder parses as 0, so a
/// bare name places ONE marker). `uses_per_game` stays dead data — the shared
/// `piercing_tag_used` flag IS the once-per-game beat for every non-Spotter
/// name. `place_roll` (Piercing Spotter's printed 4+) was dead data too until
/// `EPOCH_67_MARKERS_BURSTS` (batch D, W3-4 a): from that gate an entry with
/// `place_roll > 0` rolls the die and uses the per-activation-round latch
/// (`State.piercing_spot_round`) instead of `piercing_tag_used`.
///
/// GATED `rule_on(rules_epoch, EPOCH_6_TABLE_RULES)` (frozen at 6, never the
/// literal and never `CURRENT_RULES_EPOCH`): a recording fleet is stamping
/// `rules_epoch: 5` today and wave 3's rules do not exist in that recorder —
/// see `acts::EPOCH_6_TABLE_RULES`.
#[derive(Debug, Clone, PartialEq)]
pub struct PiercingTagEntry {
    pub name: String,
    /// The marker count one placement adds: `maxi(rule_rating(raw), 1)`.
    pub markers: i64,
    /// The pick's range gate, centre to centre (`sim::utility_targets`).
    pub range_in: f64,
    /// The pick's sight gate (`bool(sp.get("needs_los", true))`).
    pub needs_los: bool,
    /// Piercing Spotter's printed 4+ die (0 = no roll, every other family
    /// name). From `EPOCH_67_MARKERS_BURSTS` this arms the roll + the
    /// per-activation-round latch; below the gate it stays dead data, the
    /// same reading as before batch D.
    pub place_roll: i64,
}

/// Every "Piercing Tag" family entry the unit carries, in
/// `unit_rules_of_primitive`'s own order (own rules then item grants, each
/// base name once — rules_registry.gd:155-176) — but each at its OWN literal,
/// never a bare primitive loop, the #489 trusted-whole trap (a name this arm
/// does not list stays unwired and the census keeps it MISSING/STAMPED).
/// Empty below `rules_epoch` 6 — see the struct's gate note.
fn piercing_tags_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Vec<PiercingTagEntry> {
    let mut out = Vec::new();
    if !rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
        return out;
    }
    let mut raws: Vec<&String> = p.special_rules.iter().collect();
    raws.extend(p.item_grants.iter());
    let map = reg.rules_for(&p.game_system);
    let mut seen: Vec<String> = Vec::new();
    for raw in raws {
        let n = base_rule_name(raw);
        if n.is_empty() || seen.contains(&n) {
            continue;
        }
        seen.push(n.clone());
        if !matches!(n.as_str(), "Piercing Tag" | "Piercing Spotter" | "Piercing Target") {
            continue;
        }
        let Some(e) =
            map.lookup(&p.faction_folder, &n).filter(|e| e.primitive.as_deref() == Some("Piercing Tag"))
        else {
            continue;
        };
        out.push(PiercingTagEntry {
            name: n,
            markers: rule_rating(raw, 0).max(1),
            range_in: e.param_f("range_in", 24.0),
            needs_los: e.param_b_or("needs_los", true),
            place_roll: e.param_i("place_roll", 0),
        });
    }
    out
}

/// One "Growth Markers" registry entry — `_solo_growth_markers`/`_growth_
/// facet_bonus` main.gd:16978/17060. Block B7 consumes only the two facets a
/// LIVE training-pool carrier actually uses, the ones `_solo_growth_attack_
/// bonus` folds into the tray (main.gd:4287 AP, :5675-5680 shooting-only hit):
/// Piercing Growth (`per_round`, `ap_per_two`) and Precision Frenzy
/// (`on_kill`, `hit_per_marker`). Defensive Frenzy/Growth (`defense_*`),
/// Fortified Growth (`enemy_ap_per_two`, the defender-side sister at
/// main.gd:17084) and Regenerative Strength (`on_ignore_wound`, extra
/// attacks) are registry-gated and would be STAMPED by the loop below, but
/// carry none of the four fields this struct reads — `growth_of` reports
/// them instead of silently modelling them as inert.
#[derive(Debug, Clone, Default)]
pub struct GrowthRule {
    pub name: String,
    pub per_round: bool,
    pub on_kill: bool,
    /// rules-wave3-growthmark (epoch 6) — Regenerative Strength's own trigger:
    /// +1 marker each time this unit IGNORES a wound.
    pub on_ignore_wound: bool,
    pub max_markers: i64,
    pub ap_per_marker: i64,
    pub ap_per_two: i64,
    pub hit_per_marker: i64,
    pub hit_per_two: i64,
    /// Defensive Frenzy/Growth: +X to this unit's Defense rolls per marker /
    /// per two markers (`sim::growth_defense_of`, epoch 6).
    pub defense_per_marker: i64,
    pub defense_per_two: i64,
    /// Fortified Growth: every unit attacking THIS one gets AP(X) per two
    /// markers (defender-side, negative), epoch 6.
    pub enemy_ap_per_two: i64,
    /// Regenerative Strength: +X attacks with one melee weapon, X = markers,
    /// epoch 6 (`sim::melee_parts`).
    pub attacks_per_marker: i64,
}

/// Every "Growth Markers" entry the unit carries (own rules + item grants,
/// `unit_rules_of_primitive`'s own order/de-dup — rules_registry.gd:155-176).
/// From epoch 145 Regenerative Strength uses its bearer's ignored wounds separately.
#[cfg(test)]
fn growth_of(reg: &mut Registries, p: &Profile, un: &mut Vec<Unimplemented>) -> Vec<GrowthRule> {
    growth_of_epoch(reg, p, 0, un)
}

/// MOR-06 — epoch-aware twin: from `EPOCH_73_V36` most models suffice, else every model must.
fn growth_of_epoch(
    reg: &mut Registries, p: &Profile, rules_epoch: u32, un: &mut Vec<Unimplemented>,
) -> Vec<GrowthRule> {
    let mut out = Vec::new();
    let mut raws: Vec<&String> = p.special_rules.iter().collect();
    raws.extend(p.item_grants.iter());
    let map = reg.rules_for(&p.game_system);
    let mut seen: Vec<String> = Vec::new();
    for raw in raws {
        let n = base_rule_name(raw);
        if n.is_empty() || seen.contains(&n) {
            continue;
        }
        seen.push(n.clone());
        let Some(e) = map.lookup(&p.faction_folder, &n) else { continue };
        if e.primitive.as_deref() != Some("Growth Markers") {
            continue;
        }
        // A model can carry Regenerative Strength solely through a live item grant.
        let granted_strength = rule_on(rules_epoch, crate::acts::EPOCH_145_GROWTH_BALANCES)
            && n == "Regenerative Strength" && has_special_rule(&p.item_grants, &n);
        if rule_on(rules_epoch, EPOCH_73_V36)
            && !granted_strength && !most_models_family_on(p, &n, rules_epoch) {
            continue;
        }
        let g = GrowthRule {
            name: n,
            per_round: e.param_b("per_round"),
            on_kill: e.param_b("on_kill"),
            on_ignore_wound: e.param_b("on_ignore_wound"),
            max_markers: e.param_i("max_markers", 4),
            ap_per_marker: e.param_i("ap_per_marker", 0),
            ap_per_two: e.param_i("ap_per_two", 0),
            hit_per_marker: e.param_i("hit_per_marker", 0),
            hit_per_two: e.param_i("hit_per_two", 0),
            defense_per_marker: e.param_i("defense_per_marker", 0),
            defense_per_two: e.param_i("defense_per_two", 0),
            enemy_ap_per_two: e.param_i("enemy_ap_per_two", 0),
            attacks_per_marker: e.param_i("attacks_per_marker", 0),
        };
        if (g.ap_per_marker, g.ap_per_two, g.hit_per_marker, g.hit_per_two,
            g.defense_per_marker, g.defense_per_two, g.enemy_ap_per_two,
            g.attacks_per_marker, g.on_ignore_wound) == (0, 0, 0, 0, 0, 0, 0, 0, false) {
            un.push(Unimplemented { rule: g.name.clone(), why:
                "Growth Markers params carry no facet this port consumes — the attack facets (main.gd:4287/:5675-5680) and the epoch-6 wave (defense_per_marker/defense_per_two, enemy_ap_per_two, on_ignore_wound, attacks_per_marker) are read; min_ap/all_models/scope are not".into() });
        }
        out.push(g);
    }
    out
}

/// The registry read behind `AiEv.stamp_conditional_ap` ai_ev.gd:291-306: the
/// conditional-AP spec of ONE rule name (None when the book has no entry, or an
/// entry without a `condition` key — the presence of that key IS the gate) plus
/// the entry's `on6_ap`, which the same GDScript loop stamps on the way past.
fn cond_ap_of(reg: &mut Registries, p: &Profile, base: &str) -> (Option<CondAp>, i64) {
    let map = reg.rules_for(&p.game_system);
    let Some(e) = map.lookup(&p.faction_folder, base) else {
        return (None, 0);
    };
    let on6 = e.param_i("on6_ap", 0);
    if e.params.get("condition").is_none() {
        return (None, on6);
    }
    (
        Some(CondAp {
            ap_bonus: e.param_i("ap_bonus", 0),
            charge_only: e.param_b("charge_only"),
            gate: e.param_s("gate").to_string(),
            over_in: e.param_f("over_in", LONG_RANGE_IN),
            condition: e.param_s("condition").to_string(),
            threshold: e.param_i("threshold", 0),
            bypass_regen: e.param_b("bypass_regen"),
            melee_only: e.param_b("melee_only"),
            shooting_only: e.param_b("shooting_only"),
            // Rules 3.6 hook: a new spelling carries its rule name, so the dice
            // folds' rules-must-log line names it; older spellings stay unnamed.
            name: if crate::combat::cond_ap_why(e.param_s("condition")).is_empty() && e.param_s("condition") != "on_charge" { String::new() } else { base.to_string() },
            say_name: base.to_string(),
            ..Default::default()
        }),
        on6,
    )
}

/// LEGACY REPLAY ONLY — skip the NML-1103 conditional-AP stamp, so
/// `profile_ev` prices Shatter / Tear / Disintegrate / Melee Slayer / Piercing
/// Assault / Piercing Hunter at their PRINTED AP the way the pre-NML-1103
/// `BattleSim` did. Nothing else in this crate reads it, and `false` (the
/// default, and the only setting a fresh corpus may use) is the shipped rule.
///
/// Why a switch exists at all: `AiEv.stamp_conditional_ap` was never called in
/// the sim path, so every frozen corpus under `~/selfplay_out` recorded a search
/// that valued those weapons at AP(0) while the TABLE resolved them with the
/// bonus (`main.gd:6319`). Replaying one of those games against the fixed EV
/// measures the fix, not the search loop the corpus was cut to pin.
///
/// NEITHER READING IS GAME-TRUE FOREVER. The corpora pin the SEARCH LOOP, not
/// the rule; a corpus re-recorded after NML-1105 (the `core_selfplay.gd` loader)
/// will differ from both, and this flag retires with it. Never set it to make a
/// NEW recording agree with an old one.
pub static LEGACY_NO_COND_AP: AtomicBool = AtomicBool::new(false);

/// `AiEv.stamp_conditional_ap` ai_ev.gd:283-315 — NML-1103. The pass
/// in `UnitStatic::build_for` runs right after the `stamp_sergeant` equivalent,
/// on the melee and the ranged array alike. WEAPON rules stamp their own spec;
/// the MODEL-level members of the family (Slayer / Piercing Hunter: "when this
/// model shoots…") sit on the UNIT and are stamped onto every profile, deduped
/// against the weapon's own rules BY NAME.
fn stamp_conditional_ap(
    reg: &mut Registries,
    p: &Profile,
    rules_epoch: u32,
    shoot: &mut [ShootProfile],
) {
    if LEGACY_NO_COND_AP.load(Ordering::Relaxed) {
        return; // frozen-corpus replay — see the flag's own note
    }
    // Rules 3.6 (SHO-20) — from `EPOCH_73_V36` the Slayer family's shooting leg
    // reads a HOLD, not the over-9" gap; the stamp carries the new spelling and
    // every pre-73 record keeps the old one (byte-exact replays).
    let hold_gate = |mut c: CondAp| -> CondAp {
        if rule_on(rules_epoch, crate::acts::EPOCH_73_V36) && c.gate == "ranged_over_or_charge" {
            c.gate = "hold_or_charge".to_string();
        }
        // The gff / aofs aura rows carry the spec themselves: the same Hold shot as the named arm below.
        if rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) && c.say_name.starts_with("Ranged Slayer") {
            c.gate = "hold_shot".to_string();
        }
        c
    };
    let mut unit_specs: Vec<(String, CondAp)> = Vec::new();
    for r in &p.special_rules {
        let base = base_rule_name(r);
        // Army books 3.6.1: the carried Enhanced form ("always") replaces its base's closest-target leg - never both.
        let enhanced = has_exact_rule(&p.special_rules, &format!("Enhanced {base}"));
        if let (Some(c), _) = cond_ap_of(reg, p, &base) {
            if enhanced && c.condition == "closest" {
                continue;
            }
            unit_specs.push((base, hold_gate(c)));
        }
    }
    for sp in shoot.iter_mut() {
        let rules = sp.rules.clone();
        let mut seen: Vec<String> = Vec::new();
        for r in &rules {
            let base = base_rule_name(r);
            let (spec, on6) = cond_ap_of(reg, p, &base);
            if let Some(c) = spec {
                // EPOCH 46 DISINTEGRATE REGEN — the table's weapon-rule arm
                // (main.gd:7133-7137): the entry's own `bypass_regen`, the
                // facet checked against THIS array's reach, the rule NAME
                // carried for the refusal line. Gated at the STAMP behind the
                // frozen constant, so every pre-46 record stamps an empty
                // field and replays its silent heal.
                if rule_on(rules_epoch, EPOCH_46_DISINTEGRATE_REGEN)
                    && c.bypass_regen
                    && facet_applies(c.melee_only, c.shooting_only, sp.range)
                {
                    sp.regen_bypass_rule = base.clone();
                }
                sp.cond_ap.push(hold_gate(c));
                seen.push(base.clone());
            }
            // Crack's on-6-to-hit AP upgrade (:305-307) — a plain assignment in
            // GDScript, so the LAST rule of the weapon wins, not the largest.
            if on6 > 0 {
                sp.on6_ap = on6;
                sp.on6_rule = base;
            }
        }
        for (n, c) in &unit_specs {
            if !seen.contains(n) {
                sp.cond_ap.push(c.clone());
            }
        }
    }
}

/// Wave 4 (rules-wave4-condap) — the conditional-AP family's three remaining
/// printed shapes, read off the registry BY NAME (the census's own-token
/// evidence; never the primitive whole, #489). Called by `build_for` behind
/// the FROZEN `EPOCH_7_TABLE_RULES` only, AFTER the generic pass:
///   * "Piercing Fighter" (melee-only AP(+1)): the entry's
///     `in_melee` spelling is inert on the shared match — the generic pass
///     has stamped it unnamed at every epoch, so the match must keep
///     answering 0 — and the named arm states the always leg on the MELEE
///     array alone (the Havocbound Boost mechanism, facet-scoped);
///   * "Point-Blank Piercing" (AP(+1) on shooting targets within 12"):
///     the entry's own `within_in` cap on the SHOOT array — combat.rs's
///     `ranged_within` arm reads it, and the generic pass stamps 0.0;
///   * "Melee Slayer": on the charge, its weapons gain AP(+2) when most models in the target have Tough(3) or higher;
///     the rule is live at every
///     epoch off the generic pass (`cond_ap_of`'s charge_only + vs_tough_ge,
///     fired by dice.rs's melee fold with the real `charging`) — no
///     arithmetic delta; the arm NAMES that stamped spec so the strike logs
///     it (rules-must-log). Naming, never a second spec: two would double.
///   * "Piercing Warrior" (wave 4, rules-wave4-renames — gf/havoc_brothers,
///     aof/havoc_dwarves, aof/havoc_warriors): Havocbound's printed shape, AP(+1) on shots over 9" or
///     on the charge; its own `condition: ranged_over_or_charge` is inert on the shared match —
///     so the same two printed legs, on_charge plus ranged_over at the
///     entry's own over_in, on both arrays (the epoch-6 Havocbound arm's
///     mechanism, born at 7 for this spelling). No Boost couples to it:
///     "Havocbound Boost" `upgrades` the name "Havocbound" exactly.
///     The dice folds log the named forms; the unnamed generic specs stay
///     silent, so every earlier epoch's replay is byte-identical.
fn stamp_conditional_ap_named(
    reg: &mut Registries,
    p: &Profile,
    rules_epoch: u32,
    shoot: &mut [ShootProfile],
    melee: &mut [ShootProfile],
) {
    let map = reg.rules_for(&p.game_system);
    let mut seen: Vec<String> = Vec::new();
    for raw in &p.special_rules {
        let n = base_rule_name(raw);
        if n.is_empty() || seen.contains(&n) {
            continue;
        }
        seen.push(n.clone());
        let Some(e) = map.lookup(&p.faction_folder, &n) else {
            continue;
        };
        let ap = e.param_i("ap_bonus", 0);
        if ap <= 0 {
            continue;
        }
        match n.as_str() {
            "Piercing Fighter" => {
                for sp in melee.iter_mut() {
                    sp.cond_ap.push(CondAp {
                        ap_bonus: ap,
                        condition: "always".into(),
                        name: n.clone(),
                        ..Default::default()
                    });
                }
            }
            "Point-Blank Piercing" => {
                let within_in = e.param_f("within_in", 0.0);
                if within_in <= 0.0 {
                    continue;
                }
                for sp in shoot.iter_mut() {
                    sp.cond_ap.push(CondAp {
                        ap_bonus: ap,
                        condition: "ranged_within".into(),
                        within_in,
                        name: n.clone(),
                        ..Default::default()
                    });
                }
            }
            "Ranged Slayer" => {
                // Wave 4 follow-up (rules-ranged-slayer): Slayer's printed
                // shape with the charge leg deleted ("AP(+2) … over 9" away,
                // if most models in the target have Tough(3)+"). The entry
                // carries gate `ranged_over` but NO `condition` key, so the
                // generic pass stays inert (cond_ap_of returns None) — this
                // arm stamps the spec the family reads: vs_tough_ge + the
                // shooting-only gate, on the SHOOT array alone. The aura
                // ("Ranged Slayer Aura") grants the base via the epoch-6
                // Aura-Channel fold, so the carrier rides the same spec.
                for sp in shoot.iter_mut() {
                    sp.cond_ap.push(CondAp {
                        ap_bonus: ap,
                        condition: "vs_tough_ge".into(),
                        // Army books 3.6.1: Hold actions and shooting, no distance (`EPOCH_199_MARK_GRANTS`).
                        gate: if rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) { "hold_shot".into() } else { e.param_s("gate").to_string() },
                        over_in: e.param_f("over_in", LONG_RANGE_IN),
                        threshold: e.param_i("threshold", 0),
                        name: n.clone(),
                        ..Default::default()
                    });
                }
            }
            "Melee Slayer" => {
                let threshold = e.param_i("threshold", 0);
                for sp in shoot.iter_mut().chain(melee.iter_mut()) {
                    for c in sp.cond_ap.iter_mut() {
                        if c.name.is_empty()
                            && c.charge_only
                            && c.gate.is_empty()
                            && c.condition == "vs_tough_ge"
                            && c.ap_bonus == ap
                            && c.threshold == threshold
                        {
                            c.name = n.clone();
                        }
                    }
                }
            }
            // Army books 3.6.1: a `closest` row is the generic pass's live spec; the two 3.6.0 legs stand down.
            "Piercing Warrior" if e.param_s("condition") != "closest" => {
                for sp in shoot.iter_mut().chain(melee.iter_mut()) {
                    sp.cond_ap.push(CondAp {
                        ap_bonus: ap,
                        condition: "on_charge".into(),
                        charge_over_in: crate::combat::charge_over_in(rules_epoch),
                        name: n.clone(),
                        ..Default::default()
                    });
                    sp.cond_ap.push(CondAp {
                        ap_bonus: ap,
                        condition: "ranged_over".into(),
                        over_in: e.param_f("over_in", LONG_RANGE_IN),
                        name: n.clone(),
                        ..Default::default()
                    });
                }
            }
            _ => {}
        }
    }
}

/// DS-GMC3 (`EPOCH_92_MELEE_CAUSES`) — expand weapon-seat `condition: "ranged_over_or_charge"`
/// conditional-AP rules (`Havocbound`, `Piercing Warrior`) into the same `on_charge` + `ranged_over`
/// legs that the unit-seat arms stamp, deduplicated against unit-seat stamps by name.
fn stamp_weapon_ranged_over_or_charge(
    reg: &mut Registries,
    p: &Profile,
    rules_epoch: u32,
    shoot: &mut [ShootProfile],
    melee: &mut [ShootProfile],
) {
    let map = reg.rules_for(&p.game_system);
    let havoc_boosted = p.special_rules.iter().any(|r| base_rule_name(r) == "Enhanced Havocbound");
    for sp in shoot.iter_mut().chain(melee.iter_mut()) {
        let mut seen: Vec<String> = Vec::new();
        for raw in &sp.rules {
            let n = base_rule_name(raw);
            if n.is_empty()
                || seen.contains(&n)
                || (n == "Havocbound" && havoc_boosted)
                || sp.cond_ap.iter().any(|c| c.name == n)
            {
                continue;
            }
            seen.push(n.clone());
            let Some(e) = map.lookup(&p.faction_folder, &n) else {
                continue;
            };
            if e.param_s("condition") != "ranged_over_or_charge" {
                continue;
            }
            let ap = e.param_i("ap_bonus", 0);
            if ap <= 0 {
                continue;
            }
            sp.cond_ap.push(CondAp {
                ap_bonus: ap,
                condition: "on_charge".into(),
                charge_over_in: crate::combat::charge_over_in(rules_epoch),
                name: n.clone(),
                ..Default::default()
            });
            sp.cond_ap.push(CondAp {
                ap_bonus: ap,
                condition: "ranged_over".into(),
                over_in: e.param_f("over_in", LONG_RANGE_IN),
                name: n,
                ..Default::default()
            });
        }
    }
}

/// Wave 4 (rules-wave4-renames) — the UNIT-level "Takedown when Shooting"
/// (aof/saurians: Takedown on the model's shooting attacks), the table's
/// `AiEv.takedown_rule_for_profile` ai_ev.gd:210-235: a carried Takedown-
/// primitive entry WITHOUT an `extra_attack_q` (the once-per-game "Takedown
/// Shot"/"Takedown Strike" bonus groups are a different mechanism — dice.rs's
/// own NOT-PORTED note) flags every profile its facet reaches, so
/// `shooting_only` keeps the melee array plain. Read BY NAME, never the
/// primitive whole (#489), off the unit's own rules plus its item grants —
/// the table's `unit_rules_of_primitive` universe. The flag routes to the
/// EXISTING Takedown consumers (the resolve-first sort and the `unported`
/// mark for the unit-of-[1] pick this port does not reproduce, dice.rs), and
/// the name lands in `takedown_rule` so the volley fold logs it
/// (rules-must-log). Called by `build_for` behind the FROZEN
/// `EPOCH_7_TABLE_RULES` only — a record below 7 keeps the flag off and
/// replays byte-exact.
fn stamp_takedown_named(
    reg: &mut Registries,
    p: &Profile,
    shoot: &mut [ShootProfile],
    melee: &mut [ShootProfile],
    name: &str,
) {
    if !has_exact_rule(&p.special_rules, name) && !has_exact_rule(&p.item_grants, name) {
        return;
    }
    let map = reg.rules_for(&p.game_system);
    let Some(e) = map.lookup(&p.faction_folder, name) else {
        return;
    };
    if e.primitive.as_deref() != Some("Takedown") || e.param_i("extra_attack_q", 0) > 0 {
        return;
    }
    let (melee_only, shooting_only) = (e.param_b("melee_only"), e.param_b("shooting_only"));
    for sp in shoot.iter_mut().chain(melee.iter_mut()) {
        if facet_applies(melee_only, shooting_only, sp.range) {
            sp.takedown = true;
            sp.takedown_rule = name.to_string();
        }
    }
}

/// Wave 4 follow-up (port-bloodthirsty-fighter) — the UNIT-level
/// "Bloodthirsty Fighter" (aof/war_disciples): for each unmodified 1 the
/// DEFENDER rolls blocking this model's melee weapon, +1 extra attack with
/// that weapon at the same to-hit target, pooled through normal saves and
/// never chaining (the book's own `no_recursion` param; the table's
/// count of natural save ones, collected during the save batch, consumed
/// and reset in the blocked-1s leg). The entry is primitive-self with
/// `melee_only: true`, so the flag rides the MELEE array only. Read BY NAME,
/// never the primitive whole (#489); the flag routes to the dice.rs melee
/// fold's blocked-1s leg, and the name lands in `bloodthirsty_rule` for the
/// rules-must-log line. Behind the FROZEN `EPOCH_7_TABLE_RULES` only — a
/// record below 7 keeps the flag empty and replays byte-exact.
fn stamp_bloodthirsty_named(
    reg: &mut Registries,
    p: &Profile,
    melee: &mut [ShootProfile],
    name: &str,
) {
    if !has_exact_rule(&p.special_rules, name) && !has_exact_rule(&p.item_grants, name) {
        return;
    }
    let map = reg.rules_for(&p.game_system);
    let Some(e) = map.lookup(&p.faction_folder, name) else {
        return;
    };
    if !e.param_b("melee_only") {
        return;
    }
    for sp in melee.iter_mut() {
        sp.bloodthirsty_rule = name.to_string();
        // The entry's own per-one count (dead-parameter recount 2026-09-15,
        // family 2) — 1 replays the recorded one-extra-attack-per-blocked-1.
        sp.extra_attack_per_enemy_save_one = e.param_i("extra_attack_per_enemy_save_one", 1);
    }
}

/// Takedown Shot and Strike (v3.6.1) give X attacks in one group. An upgrade
/// or grant can carry the rating alongside an unrated copy of the same rule.
fn takedown_attacks(p: &Profile, name: &str, rules_epoch: u32) -> Option<i64> {
    let rated = rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS);
    p.special_rules.iter().chain(&p.item_grants)
        .filter(|r| base_rule_name(r) == name)
        .map(|r| if rated { crate::rules::rule_rating(r, 1).max(1) } else { 1 })
        .max()
}

/// Wave 4 follow-up (port-takedown-strike) — the once-per-game bonus melee
/// attack "Takedown Strike" (gf x5 / aof x7, primitive `Takedown` with
/// `extra_attack_q: 2, ap: 2, uses_per_game: 1`; the printed text adds
/// Deadly(3)): once per game, on its melee turn this model may make one
/// attack at Quality 2+ with AP(2), Deadly(3), and Takedown. The table's
/// `_solo_takedown_bonus_groups` main.gd:16756
/// appends a synthetic single-attack group `{quality: extra_attack_q, ap,
/// deadly: 3, takedown: true}`, joined into the strike groups at
/// :6032-6034, spent once per game per bearer
/// (`takedown_bonus_used_<name>`).
///
/// Here: the stamp APPENDS one synthetic melee profile carrying the entry's
/// own params (`extra_attack_q` for the Quality override, `ap`, `deadly` at
/// the table's own default of 3), `takedown: true` so the EXISTING Takedown
/// landing path resolves it, and `limited: true` so the EXISTING
/// `limited_used` once-per-game ledger spends it by name — the exact
/// "limited_used shape" the dice.rs doc note asks for, never a flat
/// always-on stamp (#489's over-credit). One bonus group per bearer even
/// if a book duplicates the rule (the append runs once). Added at
/// `EPOCH_7_TABLE_RULES` — a record below 7 keeps the melee array as
/// the weapons built it and replays byte-exact.
fn stamp_takedown_strike_named(
    reg: &mut Registries,
    p: &Profile,
    melee: &mut Vec<ShootProfile>,
    name: &str,
    rules_epoch: u32,
) {
    let Some(attacks) = takedown_attacks(p, name, rules_epoch) else { return };
    let map = reg.rules_for(&p.game_system);
    let Some(e) = map.lookup(&p.faction_folder, name) else {
        return;
    };
    if e.primitive.as_deref() != Some("Takedown") {
        return;
    }
    let q = e.param_i("extra_attack_q", 0);
    if q <= 0 {
        return; // the always-on Takedown family — `stamp_takedown_named`'s read
    }
    melee.push(ShootProfile {
        name: name.to_string(),
        attacks,
        count: 1,
        ap: e.param_i("ap", 2),
        deadly: e.param_i("deadly", 3),
        takedown: true,
        limited: true,
        extra_attack_q: q,
        ..Default::default()
    });
}

/// FEAT PR 2 (docs/archive/plans/FEAT_DESIGN_2026-09-08.md §4) — the once-per-game
/// bonus RANGED attack "Takedown Shot" (gf x2 — Human Inquisition, Ratmen
/// Clans; primitive `Takedown` with `extra_attack_q: 2, ap: 2,
/// uses_per_game: 1`; the printed text adds Deadly(3)): "Once per game,
/// when this model shoots, it may make one extra attack at Quality 2+ with
/// AP(2), Deadly(3), and Takedown." The table's `_solo_takedown_bonus_groups`
/// main.gd:17005 appends a synthetic single-model shot `{quality:
/// extra_attack_q, ap, deadly: 3, takedown: true, "reach": 9999.0}` to the
/// volley (main.gd:3097/:10089), spent once per game per bearer
/// (`takedown_bonus_used_<name>`).
///
/// Here: the stamp APPENDS one synthetic shoot profile carrying the entry's
/// own params, at the table's own 9999 reach so no range gate refuses it,
/// `takedown: true` so the EXISTING Takedown landing path resolves it —
/// and NO `limited` flag: the once-per-game ledger is the #827 FEAT latch
/// (`State.feats_used`), spent by the volley seam (sim.rs), not by the
/// Limited shape. The latch lives in runtime state, never in statics
/// (unit.rs:794's dead-data rule) — the stamp only carries the params.
/// One bonus group per bearer even if a book duplicates the rule (the
/// append runs once). Added at `EPOCH_7_TABLE_RULES` — a
/// record below 7 keeps the shoot array as the weapons built it and
/// replays byte-exact.
fn stamp_takedown_shot_named(
    reg: &mut Registries,
    p: &Profile,
    shoot: &mut Vec<ShootProfile>,
    name: &str,
    rules_epoch: u32,
) {
    let Some(attacks) = takedown_attacks(p, name, rules_epoch) else { return };
    let map = reg.rules_for(&p.game_system);
    let Some(e) = map.lookup(&p.faction_folder, name) else {
        return;
    };
    if e.primitive.as_deref() != Some("Takedown") {
        return;
    }
    let q = e.param_i("extra_attack_q", 0);
    if q <= 0 {
        return; // the always-on Takedown family — `stamp_takedown_named`'s read
    }
    shoot.push(ShootProfile {
        name: name.to_string(),
        attacks,
        count: 1,
        // The table's synthetic shot carries "reach": 9999.0 (main.gd:3101)
        // — in range at any board distance, its own range gate never refuses.
        range: 9999,
        ap: e.param_i("ap", 2),
        deadly: e.param_i("deadly", 3),
        takedown: true,
        extra_attack_q: q,
        ..Default::default()
    });
}

/// `AiShooting.profiles_in_range` ai_shooting.gd:14-26 — the merged RANGED set,
/// UNSTAMPED (the `AiEv.stamp_sergeant` pass belongs to the later profile build,
/// not to this function). `UnitStatic::build` calls it at 0.0 and stamps after;
/// `rows::board_rows` calls it at `EV_REF_DIST_IN` and stamps NOT AT ALL, which
/// is exactly what battle_sim.gd:206 does.
pub(crate) fn profiles_in_range(weapons: &[Weapon], dist_in: f64) -> Vec<ShootProfile> {
    let mut raw: Vec<ShootProfile> = Vec::new();
    for w in weapons {
        // `AiShooting._field_i(w, "range_value", 0)` — an int read; the
        // recorded value is `OPRWeapon.range_value`, already an integer.
        let rng_in = w.range as i64;
        if rng_in <= 0 || (rng_in as f64) < dist_in {
            continue;
        }
        if weapon_strafes(w) {
            continue; // NML-002: fires only through the move-through trigger
        }
        let attacks = w.attacks.max(0) * w.count.max(1);
        if attacks <= 0 {
            continue;
        }
        raw.push(base_profile(w, attacks, rng_in));
    }
    merge_identical(raw)
}

/// The melee list at the record's epoch — `AiShooting.melee_profiles`
/// ai_shooting.gd:44-56. MEL-01 (D-ASSAULT, `EPOCH_73_V36`):
/// a ranged weapon carrying Assault also yields a melee copy, in weapon order,
/// at range 0, printed range kept in `printed_range`. AIG-G2 R3 (same epoch): a Crossing Strike weapon never strikes here.
pub(crate) fn melee_profiles_at(weapons: &[Weapon], rules_epoch: u32) -> Vec<ShootProfile> {
    let assault = rule_on(rules_epoch, crate::acts::EPOCH_73_V36);
    let mut raw: Vec<ShootProfile> = Vec::new();
    for w in weapons {
        if assault && weapon_strafes(w) {
            continue; // AIG-G2 R3 (same epoch gate): fires only through the move-through trigger
        }
        let copy = assault && w.range as i64 > 0 && weapon_has(w, "Assault");
        if w.range as i64 > 0 && !copy {
            continue;
        }
        let attacks = w.attacks.max(0) * w.count.max(1);
        if attacks <= 0 {
            continue;
        }
        let mut p = base_profile(w, attacks, 0);
        if copy {
            p.printed_range = w.range as i64;
        }
        raw.push(p);
    }
    merge_identical(raw)
}

/// `AiShooting.strafing_profiles` ai_shooting.gd:30-39 — the NML-002 move-through
/// trigger's OWN set: every weapon carrying "Strafing" or "Crossing Strike", one profile per weapon,
/// NO merge_identical (the table's function does not merge) and NO range gate
/// (the trigger's reach test happens at the volley, not at the build). Mirrors
/// the table exactly; consumed by `sim::tray_strafing` alone.
pub(crate) fn strafing_profiles(weapons: &[Weapon]) -> Vec<ShootProfile> {
    let mut raw: Vec<ShootProfile> = Vec::new();
    for w in weapons {
        if !weapon_strafes(w) {
            continue;
        }
        let attacks = w.attacks.max(0) * w.count.max(1);
        if attacks <= 0 {
            continue;
        }
        raw.push(base_profile(w, attacks, w.range as i64));
    }
    raw
}

/// Which weapon list the table asks for: `AiShooting.profiles_in_range` (weapons reaching `dist_in`), `melee_profiles`
/// or `strafing_profiles`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum TableList {
    Ranged { dist_in: f64 },
    Melee,
    Strafing,
}

/// The table's weapon profiles (the Godot profile door): the core's own lists above (`profiles_in_range`,
/// `melee_profiles_at`, `strafing_profiles`, built by `base_profile`), each with the index of its first weapon. Two
/// readings are the table's: Imprecise counts from `EPOCH_73_V36` (the core gates it where it reads it), and two
/// weapons merge only with the same attacks per copy (Bash (A2) x1 and Bash (A1) x2 stay apart: the table's strike
/// scaler reads attacks / count per profile). The strafing list never merges.
pub fn table_profiles(weapons: &[Weapon], list: TableList, rules_epoch: u32) -> Vec<(usize, ShootProfile)> {
    let v36 = rule_on(rules_epoch, crate::acts::EPOCH_73_V36);
    let mut raw: Vec<(usize, ShootProfile)> = Vec::new();
    for (i, w) in weapons.iter().enumerate() {
        let rng = w.range as i64;
        let attacks = w.attacks.max(0) * w.count.max(1);
        let copy = list == TableList::Melee && v36 && rng > 0 && weapon_has(w, "Assault");
        let keep = attacks > 0 && match list {
            TableList::Ranged { dist_in } => rng > 0 && (rng as f64) >= dist_in && !weapon_strafes(w),
            TableList::Melee => !(v36 && weapon_strafes(w)) && (rng <= 0 || copy),
            TableList::Strafing => weapon_strafes(w),
        };
        if !keep {
            continue;
        }
        let mut p = base_profile(w, attacks, if list == TableList::Melee { 0 } else { rng });
        p.imprecise &= v36;
        if copy {
            p.printed_range = rng;
        }
        raw.push((i, p));
    }
    if list == TableList::Strafing {
        return raw;
    }
    let mut out: Vec<(usize, ShootProfile, i64)> = Vec::with_capacity(raw.len());
    for (i, p) in raw {
        let per_copy = p.attacks / p.count.max(1);
        if !(p.limited || p.takedown) {
            if let Some(t) = out.iter_mut().find(|(_, t, pc)| *pc == per_copy && t.merges_with(&p)) {
                t.1.attacks += p.attacks;
                t.1.count += p.count;
                continue;
            }
        }
        out.push((i, p, per_copy));
    }
    out.into_iter().map(|(i, p, _)| (i, p)).collect()
}

/// `AiShooting._has_rule` for the Godot door: a weapon rule list carries `rule` (exact name or its parametrised form).
pub fn rules_have(rules: &[String], rule: &str) -> bool {
    rules.iter().any(|r| rule_name_matches(r, rule))
}

/// The Bane family's WIDENED save re-roll window, stamped off ONE named Boost
/// entry: the entry's own widening param (`widening` — `reroll_save_low` for
/// "Mischievous Boost"/"Bestial Boost", `reroll_save_from` for "Scrapper
/// Boost", the same window under its own param spelling) + `over_in`, and
/// only when the model also carries the entry's `upgrades` base rule. Read
/// BY NAME, never by iterating the shared primitive (the census's
/// trusted-whole trap, #489) — the carry gate IS the port: a faction lookup
/// alone would stamp every bane carrier in the faction, carried Boost or
/// not. Stamped on the SHOOT array only: the volley consumes the window
/// strictly past the entry's own `over_in` (dice.rs `save_batch`); the melee
/// resolve never widens — no pre-charge gap (the shred2 precedent). Wave 3
/// calls it for "Mischievous Boost" (gf+aof goblins) behind
/// `EPOCH_6_TABLE_RULES`, wave 4 for "Bestial Boost" (aof/beastmen) behind
/// `EPOCH_7_TABLE_RULES`, and the Scrapper Boost wave for "Scrapper Boost"
/// (gf/jackals) behind `EPOCH_30_SCRAPPER_BOOST`; each name states its own
/// epoch at the call site, so neither can back-date the other.
fn stamp_bane_boost(
    reg: &mut Registries,
    p: &Profile,
    shoot: &mut [ShootProfile],
    name: &'static str,
    widening: &'static str,
    rules_epoch: u32,
    trace73: bool,
) {
    let map = reg.rules_for(&p.game_system);
    let Some(e) = map
        .lookup(&p.faction_folder, name)
        .filter(|_| has_exact_rule(&p.special_rules, name))
    else {
        return;
    };
    let base = e.param_s("upgrades");
    let low = e.param_i(widening, 0);
    if e.primitive.as_deref() != Some("Bane") || low <= 1 || !has_exact_rule(&p.special_rules, base)
    {
        return;
    }
    // `EPOCH_199_MARK_GRANTS`: an Enhanced form has no distance or charge condition (army books 3.6.1).
    let over = if rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) && name.starts_with("Enhanced ") {
        -1.0
    } else {
        v36_over_in(e.param_f("over_in", 9.0), rules_epoch)
    };
    // SHO-10: the optional target condition that opens the window. Gated at
    // EPOCH_73_V36 so an epoch-72 record that already spells the key replays
    // the unconditional window; no shipped entry spells it either way.
    let cond = if rule_on(rules_epoch, EPOCH_73_V36) { e.param_s("condition").to_string() } else { String::new() };
    let threshold = e.param_i("threshold", 0);
    let mut stamped = 0;
    for sp in shoot.iter_mut().filter(|sp| sp.bane) {
        sp.bane_low = low;
        sp.bane_over_in = over;
        sp.bane_rule = name;
        sp.bane_condition = cond.clone();
        sp.bane_threshold = threshold;
        stamped += 1;
    }
    trace_stamp(trace73 && stamped != 0, "bane-boost", name,
        &format!("{}: {} stamped {}+ over {}in", p.name, name, low, over));
}

/// How many dice a Bounding placement rolls: an explicit `dice_count`, else
/// the head of an "NdM" `place_die` ("2d3" -> 2), else one. The table asks
/// it through `NmlCore.bounding_dice` (its rings, the capture's worst-case
/// reach and the AI's own roll), so the parse lives here only.
pub fn bounding_dice_count(e: &crate::rules::Entry) -> i64 {
    let explicit = e.param_i("dice_count", 0);
    if explicit > 0 {
        return explicit.max(1);
    }
    let pd = e.param_s("place_die").to_lowercase();
    match pd.split_once('d') {
        Some((head, _)) => head.trim().parse::<i64>().unwrap_or(1).max(1),
        None => 1,
    }
}

/// Wave 4 (rules-wave4-boostbases2) — "Wave-Step Boost"'s own placement dice
/// count (aof/deep_sea_elves, `place_die: "2d3"` behind its own `upgrades`
/// coupling, the Wave-Step upgrade): 2d3 instead of the base entry's
/// single D3. Read BY NAME behind the FROZEN `EPOCH_7_TABLE_RULES`; 0 = no
/// Boost, the single-die base, so every earlier record reads zero.
///
/// EVIDENCE-ONLY, the accepted `bounding` shape (PR #653, see
/// `UnitStatic::bounding`): the placement itself reaches this core
/// PRECOMPUTED — the table draws one die per head and records every face
/// (`AiActRecorder.traced("bounding_d3", faces, plus)`,
/// solo_controller.gd:1685-1703), and `sim::bounding_bonus_in` sums whatever
/// was recorded, so a 2d3 draw already replays exactly. Re-drawing the die
/// here would desync from the table; this stamp is the core's own per-entry
/// read, never a simulation input.
fn bounding_boost_dice_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> i64 {
    if !rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
        return 0;
    }
    let map = reg.rules_for(&p.game_system);
    let Some(e) = map
        .lookup(&p.faction_folder, "Enhanced Wave-Step")
        .filter(|_| has_exact_rule(&p.special_rules, "Enhanced Wave-Step"))
    else {
        return 0;
    };
    if e.primitive.as_deref() != Some("Bounding")
        || !has_exact_rule(&p.special_rules, e.param_s("upgrades"))
    {
        return 0;
    }
    bounding_dice_count(e)
}

/// Nimble is Bounding's word-for-word twin, own D3 reach vs Bounding's D3+1
/// (AUDIT_armybook_flanks_2026-09-02.md rung C) — same named-carrier loop as
/// `unpredictable_shooting_params` above.
fn bounding_of(reg: &mut Registries, p: &Profile) -> Option<f64> {
    for name in ["Bounding", "Nimble"] {
        if unit_rule_active(reg, p, name) {
            let map = reg.rules_for(&p.game_system);
            return Some(match map.lookup(&p.faction_folder, name) {
                Some(e) => e.param_f("place_d3_plus", 1.0),
                None => 1.0,
            });
        }
    }
    None
}

/// EPOCH_26_PLACE_D3 — one `Bounding`-primitive carrier's placement read:
/// the rule name the table logs, the dice count and the flat `place_d3_plus`.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct PlaceSpec {
    /// The rule name the table logs ("Bounding", "Wolfborn", "Rapid Blink").
    pub name: String,
    /// `bounding_dice_count` — the entry's `dice_count`, else the head of an
    /// "NdM" `place_die`, else one.
    pub dice: i64,
    /// `place_d3_plus` — 1.0 default for the named rule, 0.0 for an alias.
    pub plus: f64,
}

/// EPOCH_26_PLACE_D3 — the activation placement's own read, the table's own
/// pick (solo_controller.gd:1660-1687): `unit_rule_active(.., "Bounding")`
/// takes the named entry (`place_d3_plus` default 1, `bounding_dice_count`
/// dice); otherwise the `Bounding` primitive's DATA-alias family (Wolfborn,
/// Rapid Blink, Wave-Step, …) is scanned in rule order and the LONGEST reach
/// wins (`dice * 2 + plus` — the dice's average faces), so a unit carrying
/// both a base alias and its Boost uses the UPGRADE. None below the gate —
/// below 26 the placement reaches the core only through the RECORDED
/// `bounding_d3` trace, byte-exact.
fn bounding_place_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Option<PlaceSpec> {
    if !rule_on(rules_epoch, crate::acts::EPOCH_26_PLACE_D3) {
        return None;
    }
    bounding_place_pick_at(reg, p, rules_epoch)
}

/// The Bounding family member a unit moves by on activation (legacy epoch-0 view; keeps `Dash` pre-move).
pub fn bounding_place_pick(reg: &mut Registries, p: &Profile) -> Option<PlaceSpec> {
    bounding_place_pick_at(reg, p, 0)
}

fn best_bounding_alias(reg: &mut Registries, p: &Profile, skip_end: bool, only_end: bool) -> Option<PlaceSpec> {
    let hits = rules_of_primitive(reg, p, "Bounding");
    let map = reg.rules_for(&p.game_system);
    let mut best: Option<PlaceSpec> = None;
    let mut best_reach = -1.0f64;
    for hit in hits {
        if hit.name == "Bounding" && !only_end { continue; }
        let Some(e) = map.lookup(&p.faction_folder, &hit.name) else { continue };
        let is_end = e.param_s("timing") == "end_of_activation";
        if (skip_end && is_end) || (only_end && !is_end) { continue; }
        let dice = bounding_dice_count(e);
        let plus = e.param_f("place_d3_plus", 0.0);
        let reach = dice as f64 * 2.0 + plus;
        if reach > best_reach {
            best_reach = reach;
            best = Some(PlaceSpec { name: hit.name.clone(), dice, plus });
        }
    }
    best
}

/// The Bounding family member a unit moves by at activation start at `rules_epoch`: from `EPOCH_198_GRANT_SCOPE`
/// (198), entries with `timing: "end_of_activation"` (`Dash`) leave pre-move Bounding for `dash_place_pick`.
pub fn bounding_place_pick_at(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Option<PlaceSpec> {
    if unit_rule_active(reg, p, "Bounding") {
        let (dice, plus) = match reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Bounding") {
            Some(e) => (bounding_dice_count(e), e.param_f("place_d3_plus", 1.0)),
            None => (1, 1.0),
        };
        return Some(PlaceSpec { name: "Bounding".into(), dice, plus });
    }
    best_bounding_alias(reg, p, rule_on(rules_epoch, crate::acts::EPOCH_198_GRANT_SCOPE), false)
}

/// Core rules 3.6.1 Immobile ("may not move or be moved"; `"unmovable": true` on its `next` row).
pub fn is_unmovable(reg: &mut Registries, p: &Profile) -> bool {
    (has_special_rule(&p.special_rules, "Immobile") || has_special_rule(&p.item_grants, "Immobile"))
        && reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Immobile").is_some_and(|e| e.param_b("unmovable"))
}

/// `EPOCH_198_GRANT_SCOPE` (198): end-of-activation Bounding member (`timing: "end_of_activation"`, e.g. `Dash`).
pub fn dash_place_pick(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Option<PlaceSpec> {
    (rule_on(rules_epoch, crate::acts::EPOCH_198_GRANT_SCOPE) && !is_unmovable(reg, p))
        .then(|| best_bounding_alias(reg, p, false, true))
        .flatten()
}

/// The Bounding family's activation roll: one `randi_range(1, 3)` per die
/// (`dice.max(1)`), on the caller's stream - the same draws as
/// `sim::bounding_move_in` and the table's former `_draw_traced(1, 3,
/// "bounding_d3")` loop, so the stream ends where it always did.
pub fn bounding_roll(spec: &PlaceSpec, rng: &mut crate::rng::GodotRng) -> Vec<i64> {
    (0..spec.dice.max(1)).map(|_| rng.randi_range(1, 3)).collect()
}

/// What the hold-only and Cumbersome rules leave of an action (`action_gate`).
#[derive(Debug, Clone, PartialEq)]
pub struct ActionGate {
    /// The action after the gate (`sim::HOLD` .. `sim::CHARGE`).
    pub action: i64,
    /// Whether the unit still shoots.
    pub shoot: bool,
    /// The rule that cut the action ("Immobile", "Artillery", "Cumbersome"), "" when nothing did.
    pub rule: String,
}

/// GF and AoF 3.6.1 p.2, Indirect. Use the final declaration, including any planner
/// replacement of the Solo instruction. Movement and other Hold rules keep their own reading.
pub fn indirect_hold(declared: i64, rules_epoch: u32) -> Option<bool> {
    rule_on(rules_epoch, crate::acts::EPOCH_157_INDIRECT_DECLARED_HOLD).then_some(declared == crate::sim::HOLD)
}

/// Solo p. 60, before the planner. The table checks the unit's adjusted reach once,
/// then visits ranged weapons and their printed rules in order. A later plan may replace Hold.
pub fn solo_hold_instruction(weapons: &[Weapon], reach_in: i64, distance_in: f64, indirect_enabled: bool,
    action: i64, shoot: bool) -> ActionGate {
    if reach_in > 0 && distance_in <= reach_in as f64 {
        for weapon in weapons.iter().filter(|w| w.range > 0.0) {
            for label in &weapon.rules {
                // Same strip_edges and parenthesised qualifier as GameUnit.rule_name_matches.
                let rule = crate::rules::movement_rule_base_name(label);
                if rule == "Relentless" || (rule == "Indirect" && indirect_enabled) {
                    return ActionGate { action: crate::sim::HOLD, shoot: true, rule: rule.to_owned() };
                }
            }
        }
    }
    ActionGate { action, shoot, rule: String::new() }
}

/// The action limits of GF / AoF 3.5.1 p.13 (Immobile, and Artillery below `EPOCH_73_V36`: "may only use Hold
/// actions") and rules 3.6 SHO-16 Cumbersome (only Hold or an Advance, and no shot after moving) applied to the
/// AI's picked `action`. A hold-only carrier holds and shoots when `can_shoot` (only when `with_hold`); a Cumbersome
/// unit keeps an Advance without its shot and any other move becomes a Hold that shoots when `can_shoot`. The
/// carried name is read in rule order, as the table's log names it; the entry's `hold_only` param (default true)
/// switches the limit off. An Aircraft (GF Core Rules v3.6.1 p. 2: "May only use Advance actions ... (even if
/// Shaken)") always Advances and comes first; a `shaken` one stays idle (p. 1 Shaken: "Must stay idle"), so no shot.
#[allow(clippy::too_many_arguments)]
pub fn action_gate(reg: &mut Registries, p: &Profile, rules_epoch: u32, action: i64, shoot: bool, can_shoot: bool,
    with_hold: bool, shaken: bool) -> ActionGate {
    use crate::sim::{ADVANCE, HOLD};
    if unit_rule_active(reg, p, "Aircraft") {
        return ActionGate { action: ADVANCE, shoot: shoot && !shaken, rule: "Aircraft".to_string() };
    }
    let artillery_holds = !rule_on(rules_epoch, crate::acts::EPOCH_73_V36);
    let hold_rule = p.special_rules.iter().find_map(|r| {
        if rule_name_matches(r, "Immobile") {
            Some("Immobile")
        } else if artillery_holds && rule_name_matches(r, "Artillery") {
            Some("Artillery")
        } else {
            None
        }
    });
    if let Some(rule) = hold_rule.filter(|_| with_hold) {
        let param_of = p.special_rules.iter().find_map(|r| {
            ["Immobile", "Artillery"].into_iter().find(|n| rule_name_matches(r, n))
        });
        let hold_only = param_of.is_none_or(|n| {
            reg.rules_for(&p.game_system).lookup(&p.faction_folder, n).is_none_or(|e| e.param_b_or("hold_only", true))
        });
        if hold_only {
            return ActionGate { action: HOLD, shoot: can_shoot, rule: rule.to_string() };
        }
    }
    if action != HOLD && !artillery_holds && unit_rule_active(reg, p, "Cumbersome") {
        return if action == ADVANCE {
            ActionGate { action, shoot: false, rule: "Cumbersome".to_string() }
        } else {
            ActionGate { action: HOLD, shoot: can_shoot, rule: "Cumbersome".to_string() }
        };
    }
    ActionGate { action, shoot, rule: String::new() }
}

/// Signed inches from one registry entry on raw properties, before any profile stamp.
#[derive(Debug, PartialEq, Eq)]
pub struct MovementEntry {
    pub advance: i64,
    pub rush: i64,
    pub charge: i64,
    pub widened: bool,
}

impl MovementEntry {
    /// Offset added to the table's running Rush distance.
    pub fn charge_extra(&self) -> i64 {
        self.charge - self.rush
    }
}

/// Exact registry primitives eligible for the permanent movement band pass
/// (`scripts/movement_range_controller.gd:move_bands_for_props`).
pub const PERMANENT_MOVE_BAND_PRIMITIVES: [&str; 7] = [
    "Fast",
    "Slow",
    "Quick",
    "Rapid Advance",
    "Rapid Rush",
    "Royal Legion",
    "Teleport",
];

/// Permanent movement band eligibility and Aura-alias deduplication key:
/// strips trailing `" Aura"` so `"X Aura"` and bare `"X"` share one key, skips keys already in `applied_keys`,
/// requires `entry.primitive` in `PERMANENT_MOVE_BAND_PRIMITIVES`, and excludes once-per-game feats
/// (`uses_per_game > 0`, e.g. Speed Feat). Returns `Some(dedup_key)` when eligible, `None` otherwise;
/// callers record the key only at the original consumption point after placement/terrain/delta.
pub fn permanent_move_band_key(base_name: &str, entry: &crate::rules::Entry, applied_keys: &[String]) -> Option<String> {
    let key = base_name.strip_suffix(" Aura").unwrap_or(base_name);
    if applied_keys.iter().any(|k| k == key) {
        return None;
    }
    let prim = entry.primitive.as_deref()?;
    if !PERMANENT_MOVE_BAND_PRIMITIVES.contains(&prim) {
        return None;
    }
    if entry.param_i("uses_per_game", 0) > 0 {
        return None;
    }
    Some(key.to_string())
}

/// A missing Charge inherits the printed Rush even on a charge-only entry. The caller
/// consumes the key even when terrain or a nonpositive modifier leaves no bonus to log.
pub fn movement_entry(advance: i64, rush: i64, charge: Option<i64>, charge_only: bool,
    in_terrain: bool, advance_done: bool, rush_done: bool) -> MovementEntry {
    let advance = if in_terrain && !advance_done { advance } else { 0 };
    let eligible = in_terrain && !rush_done;
    let charge = if eligible { charge.unwrap_or(rush) } else { 0 };
    let rush = if eligible && !charge_only { rush } else { 0 };
    MovementEntry { advance, rush, charge, widened: advance > 0 || rush > 0 || charge > 0 }
}

/// The SOLO move-grant family's own registry params (`EPOCH_19_MOVE_GRANTS_FOLD`),
/// stamped per profile exactly the way `move_rule_mods_of` stamps the printed
/// carriers: the table's band pass (movement_range_controller.gd:126-150)
/// spends these same `advance_mod`/`rush_mod` numbers (`charge_mod` fallback)
/// by NAME, and the live fold (`sim.rs`, the `band_in` accumulation) spends
/// them the moment the ledger grants one of the five names. Swift carries no
/// inches — it cancels a granted Slow by name, the read at the fold. The
/// `*_printed` flags carry `unit_rule_active`'s answer per name: a PRINTED
/// carrier's numbers already reached this core inside the profile
/// `move_bands` (the loader's band fold), and the table's own overlay never
/// re-grants a rule the unit already has (main.gd:3858) — the fold skips a
/// granted name the profile prints, the twins' per-name dedupe. `None` below
/// `EPOCH_19_MOVE_GRANTS_FOLD`: every corpus recorded before the fold reads
/// `None` and replays byte-exact; a fresh `play_game()` (epoch 19) carries
/// the numbers.
#[derive(Debug, Clone, Copy, Default)]
pub struct SoloMoveGrantMods {
    pub fast_advance: f64,
    pub fast_rush: f64,
    pub slow_advance: f64,
    pub slow_rush: f64,
    pub rapid_advance: f64,
    pub rapid_rush: f64,
    pub fast_printed: bool,
    pub slow_printed: bool,
    pub swift_printed: bool,
    pub rapid_advance_printed: bool,
    pub rapid_rush_printed: bool,
}

fn solo_move_grant_mods_of(
    reg: &mut Registries, p: &Profile, rules_epoch: u32,
) -> Option<SoloMoveGrantMods> {
    if !rule_on(rules_epoch, EPOCH_19_MOVE_GRANTS_FOLD) {
        return None;
    }
    // The borrow trap the Highborn Boost block documents below: each name's
    // registry read is scoped to its own statement, `unit_rule_active` needs
    // the borrow free.
    let (mut s, mut hit) = (SoloMoveGrantMods::default(), false);
    for (name, fast) in [("Fast", true), ("Slow", false)] {
        let params = {
            let map = reg.rules_for(&p.game_system);
            map.lookup(&p.faction_folder, name).map(|e| e.move_band_mods())
        };
        if let Some((adv, rsh)) = params {
            if fast {
                s.fast_advance = adv;
                s.fast_rush = rsh;
            } else {
                s.slow_advance = adv;
                s.slow_rush = rsh;
            }
            hit = true;
        }
    }
    if let Some(e) = reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Rapid Advance") {
        s.rapid_advance = e.param_f("advance_mod", 0.0);
        hit = true;
    }
    if let Some(e) = reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Rapid Rush") {
        s.rapid_rush = e.param_f("rush_mod", 0.0);
        hit = true;
    }
    // The printed-name dedupe flags — `unit_rule_active`'s answer per name.
    // Swift never mints the stamp alone: it has no inches, the cancel is the
    // fold's own name read.
    s.fast_printed = unit_rule_active(reg, p, "Fast");
    s.slow_printed = unit_rule_active(reg, p, "Slow");
    s.swift_printed = unit_rule_active(reg, p, "Swift");
    s.rapid_advance_printed = unit_rule_active(reg, p, "Rapid Advance");
    s.rapid_rush_printed = unit_rule_active(reg, p, "Rapid Rush");
    if hit { Some(s) } else { None }
}

/// The Quick/Fast move-band family's own per-entry param read — a named-
/// carrier loop credited by each name's OWN literal, never by a shared
/// primitive token (the census's trusted-whole trap, #489; the bare `fast`
/// token already exists as `doctrine.rs::StyleLabel::Fast` and must not start
/// crediting Fast-primitive entries). Sums every carrier the way the two band
/// passes stack them: per rule NAME, each contributing its own
/// `advance_mod`/`rush_mod` (`charge_mod` as the fallback). Epoch-gated:
/// `None` below `CURRENT_RULES_EPOCH` — see `UnitStatic::move_rule_mods`.
fn move_rule_mods_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Option<Bands> {
    if !rule_on(rules_epoch, EPOCH_3_TABLE_RULES) {
        return None;
    }
    // zero-banded, NOT `Bands::default()` — those serde defaults are the
    // 6"/12" OPR fallback, not zero.
    let (mut acc, mut hit) = (Bands { advance: 0.0, rush: 0.0, ..Default::default() }, false);
    let mut charge_delta = 0.0;
    let charge_from_199 = rule_on(rules_epoch, EPOCH_199_MARK_GRANTS);
    for name in [
        "Agile",
        "Highborn",
        "Quick",
        "Scurry",
        "Rapid Charge",
        "Rapid Charge Aura",
        // Wave 3 (epoch 6): "Reach Hunt" is Royal Legion/Lustbound's
        // word-for-word twin (+4" range when shooting — the loader-side
        // `shooting_range_bonus` half, unmodelled on this core exactly like
        // the twins' — and +2" on Charge actions, this arm). Its registry
        // entry ships with this wave, so a record below
        // `EPOCH_6_TABLE_RULES` keeps NOT seeing it.
        "Reach Hunt",
        // Rules 3.6 (DAT-10): Lustbound's entry is a Quick-shaped alias (+1"/+2")
        // the table's band pass already reads; gated on the frozen `EPOCH_73_V36`.
        "Lustbound",
        // `acts::EPOCH_176_SPINOFF_ROWS`: Runner (gff City Runners, aofs Treasure Hunters), Scurry's word-for-word twin.
        "Runner",
    ] {
        if !unit_rule_active(reg, p, name) {
            continue;
        }
        if name == "Runner" && !rule_on(rules_epoch, crate::acts::EPOCH_176_SPINOFF_ROWS) {
            continue;
        }
        if wave3_alias(name) && !rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
            continue;
        }
        if name == "Lustbound" && !rule_on(rules_epoch, EPOCH_73_V36) {
            continue;
        }
        let map = reg.rules_for(&p.game_system);
        if let Some(e) = map.lookup(&p.faction_folder, name) {
            let adv = e.param_f("advance_mod", 0.0);
            let rsh = if charge_from_199 {
                e.param_f("rush_mod", 0.0)
            } else {
                e.param_f("rush_mod", e.param_f("charge_mod", 0.0))
            };
            acc.advance += adv;
            acc.rush += rsh;
            if charge_from_199 {
                if let Some(c) = e.params.get("charge_mod").and_then(|v| v.as_f64()) {
                    charge_delta += c - rsh;
                }
            }
            hit = true;
            if wave3_alias(name) {
                let charge = if charge_from_199 {
                    e.param_f("charge_mod", e.param_f("rush_mod", 0.0))
                } else {
                    e.param_f("rush_mod", e.param_f("charge_mod", 0.0))
                };
                trace_rule(
                    "move_bands",
                    name,
                    &format!(
                        "move-band alias on {} — charge actions +{:.0}\"",
                        p.name,
                        charge
                    ),
                );
            }
        }
    }
    // WAVE 3 Fast family (rules-wave3-fastband), gated on
    // `EPOCH_6_TABLE_RULES` (frozen at 6, never the literal or
    // `CURRENT_RULES_EPOCH`): the two move-band Boost upgrades stamp BY NAME
    // (the census's own-token evidence), each firing only with the base rule
    // its entry's `upgrades` param names ("If this model has
    // Highborn/Scurry") and contributing its own advance_mod/rush_mod — the
    // same per-name stack both band passes fold (Highborn 2/2 + Highborn
    // Boost 4/4 = 6/6). Grounded Speed stays OUT: its `terrain_within_in`
    // gate is a per-activation majority read no statics-time stamp can
    // answer, so a flat stamp would be #489's over-credit, not a port.
    if rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
        // `acts::EPOCH_176_SPINOFF_ROWS`: Enhanced Runner (gff City Runners, aofs Treasure Hunters) joins the twins.
        let spinoff = rule_on(rules_epoch, crate::acts::EPOCH_176_SPINOFF_ROWS);
        for name in ["Enhanced Highborn", "Enhanced Scurry", "Enhanced Runner"] {
            if !unit_rule_active(reg, p, name) || (name == "Enhanced Runner" && !spinoff) {
                continue;
            }
            // The registry read is scoped: `map`/`e` borrow `reg` mutably,
            // and the `upgrades` prereq check below needs that borrow free.
            let (base, adv, rsh, chg) = {
                let map = reg.rules_for(&p.game_system);
                let Some(e) = map.lookup(&p.faction_folder, name) else {
                    continue;
                };
                let adv = e.param_f("advance_mod", 0.0);
                let (rsh, chg) = if charge_from_199 {
                    (
                        e.param_f("rush_mod", 0.0),
                        e.params.get("charge_mod").and_then(|v| v.as_f64()),
                    )
                } else {
                    (e.param_f("rush_mod", e.param_f("charge_mod", 0.0)), None)
                };
                (e.param_s("upgrades").to_string(), adv, rsh, chg)
            };
            if base.is_empty() || !unit_rule_active(reg, p, &base) {
                continue;
            }
            acc.advance += adv;
            acc.rush += rsh;
            if let Some(c) = chg {
                charge_delta += c - rsh;
            }
            hit = true;
            // Rules-must-log: one stderr line when NML_TRACE_RULES=1, same
            // shape as sim.rs's S10 arms / rollout.rs's round-start leg.
            let detail = if let Some(c) = chg {
                format!("{}: +{adv}\" advance, +{rsh}\" rush, +{c}\" charge from {base}", p.name)
            } else {
                format!("{}: +{adv}\" advance, +{rsh}\" rush/charge from {base}", p.name)
            };
            crate::sim::trace_rule("move-bands", name, &detail);
        }
    }
    // Grant-closed wave (rules-grant-missing, epoch 7): "Rapid Advance"
    // ("This model moves +4\" when using Advance actions") — the entry's own
    // `advance_mod` onto the advance band, the same flat per-name fold BOTH
    // band passes ship (the table name pass's RAPID_ADVANCE_BONUS constant
    // and its registry twin's `advance_mod`; movement_range_controller.gd
    // counts per NAME, the import expansion appends the bare base the aura
    // carries). Evidence-only standing like the rest of this fold (the
    // accepted `bounding` shape, PR #653): the +4" reaches this core
    // precomputed inside the RECORDED `state.bands` (battle_sim.gd:1650 ->
    // io.rs:755-765), so a live re-fold at the move seam would double-count
    // a recorded band — this stamp is the core's own per-entry read, never
    // a simulation input. The "Rapid Advance Aura" entries carry only
    // `grants`, so the aura needs no arm of its own: the census follows the
    // grant. Gated on the FROZEN `EPOCH_7_TABLE_RULES`, never the literal.
    if rule_on(rules_epoch, EPOCH_7_TABLE_RULES) && unit_rule_active(reg, p, "Rapid Advance") {
        let map = reg.rules_for(&p.game_system);
        if let Some(e) = map.lookup(&p.faction_folder, "Rapid Advance") {
            let advance = e.param_f("advance_mod", 0.0);
            acc.advance += advance;
            hit = true;
            crate::sim::trace_rule(
                "move-bands",
                "Rapid Advance",
                &format!("{}: +{advance}\" advance", p.name),
            );
        }
    }
    // Wave 4 follow-up (rules-musician, epoch 7): "Musician" ("This model
    // and its unit moves +1\" when using move actions") — the entry's own
    // `move_bonus_in` onto BOTH bands, the table's `sim_move_bands`
    // (solo_controller.gd:5515-5522) flat add, which the recorded
    // `state.bands` (battle_sim.gd:1650 -> io.rs:755-765) already carries
    // precomputed. Evidence-only standing like the rest of this fold (the
    // accepted `bounding` shape, PR #653): this stamp is the core's own
    // per-entry read, never a simulation input — a live re-fold at the move
    // seam would double-count a recorded band. No Boost couples to the name
    // ("Great Musician" is a separate Utility-Buff name, UTILITY_BUFF_SEAMS
    // 2026-09-05 sec.2, not covered here). Gated on the FROZEN
    // `EPOCH_7_TABLE_RULES`, never the literal.
    if rule_on(rules_epoch, EPOCH_7_TABLE_RULES) && unit_rule_active(reg, p, "Musician") {
        let map = reg.rules_for(&p.game_system);
        if let Some(e) = map.lookup(&p.faction_folder, "Musician") {
            let bonus = e.param_f("move_bonus_in", 0.0);
            acc.advance += bonus;
            acc.rush += bonus;
            hit = true;
            crate::sim::trace_rule(
                "move-bands",
                "Musician",
                &format!("{}: +{bonus}\" advance, +{bonus}\" rush/charge", p.name),
            );
        }
    }
    // Grant-closed wave (rules-grant-missing, epoch 7): "Rapid Rush" ("This
    // model moves +6\" when using Rush actions") — the entry's own `rush_mod`
    // onto the rush band, the same flat per-name fold BOTH band passes ship
    // (the table name pass's RAPID_RUSH_BONUS constant and its registry
    // twin's `rush_mod`; movement_range_controller.gd counts per NAME, the
    // import expansion appends the bare base the aura carries). Evidence-only
    // standing like the rest of this fold (the accepted `bounding` shape, PR
    // #653): the +6" reaches this core precomputed inside the RECORDED
    // `state.bands` (battle_sim.gd:1650 -> io.rs:755-765), so a live re-fold
    // at the move seam would double-count a recorded band — this stamp is
    // the core's own per-entry read, never a simulation input. The "Rapid
    // Rush Aura" entries carry only `grants`, so the aura needs no arm of
    // its own: the census follows the grant. Gated on the FROZEN
    // `EPOCH_7_TABLE_RULES`, never the literal.
    if rule_on(rules_epoch, EPOCH_7_TABLE_RULES) && unit_rule_active(reg, p, "Rapid Rush") {
        let map = reg.rules_for(&p.game_system);
        if let Some(e) = map.lookup(&p.faction_folder, "Rapid Rush") {
            let rush = e.param_f("rush_mod", 0.0);
            acc.rush += rush;
            if rule_on(rules_epoch, EPOCH_66_DISTANCE_TRUTH) && e.params.get("charge_mod").is_some() {
                charge_delta += e.param_f("charge_mod", rush) - rush;
            }
            hit = true;
            crate::sim::trace_rule(
                "move-bands",
                "Rapid Rush",
                &format!("{}: +{rush}\" rush", p.name),
            );
        }
    }
    // Wave 5 bounded stamp (rules-fast-static, epoch 7): "Fast" ("Moves +2\"
    // when using Advance, and +4\" when using Rush/Charge") — the entry's own
    // `advance_mod`/`rush_mod` (+2/+4) onto BOTH bands, the loader twin's
    // band fold (list_to_profile.py:531-536, the table's name pass
    // movement_range_controller.gd:110-115; the registry's `common` "Fast"
    // entries carry exactly those params, gf+aof 3.5.1). Evidence-only
    // standing like the rest of this fold (the accepted `bounding` shape, PR
    // #653): the +2"/+4" reach the core precomputed inside the recorded
    // `state.bands`, so a live re-fold at the move seam would double-count —
    // the stamp is the core's own per-entry read, never a simulation input.
    // This arm is the honest replacement for the soft `StyleLabel::Fast`
    // name-token credit at doctrine.rs:29 (UTILITY_SEAM2_SEAM3_SEMANTICS
    // sec.2.2); no Swift-style cancel exists for Fast. Gated on the FROZEN
    // `EPOCH_7_TABLE_RULES`, never the literal.
    if rule_on(rules_epoch, EPOCH_7_TABLE_RULES) && unit_rule_active(reg, p, "Fast") {
        let map = reg.rules_for(&p.game_system);
        if let Some(e) = map.lookup(&p.faction_folder, "Fast") {
            let (adv, rsh) = e.move_band_mods();
            acc.advance += adv;
            acc.rush += rsh;
            hit = true;
            crate::sim::trace_rule(
                "move-bands",
                "Fast",
                &format!("{}: +{adv}\" advance, +{rsh}\" rush/charge", p.name),
            );
        }
    }
    // Wave 5 bounded stamp (rules-slow, epoch 7): "Slow" ("This model is
    // slowed ... -2\" Advance ... -4\" Rush/Charge") — the entry's own
    // `advance_mod`/`rush_mod` (-2/-4) onto BOTH bands, the loader twin's
    // band fold (list_to_profile.py:537-543, the table's name fallback
    // movement_range_controller.gd:116-121; the registry's `common` "Slow"
    // entries carry exactly those params, gf+aof 3.5.1). Evidence-only
    // standing like the rest of this fold (the accepted `bounding` shape,
    // PR #653): the -2"/-4" reach the core precomputed inside the recorded
    // `state.bands`, so a live re-fold at the move seam would double-count —
    // the stamp is the core's own per-entry read, never a simulation input.
    // Swift arm (maintainer 11.09.2026): "Swift" cancels the fold by name —
    // the twins ship the pair (table `move_bands_for_props`
    // scripts/movement_range_controller.gd:92-109, loader `_move_bands`
    // core/nml-core-py/python/list_to_profile.py:525-536), and Swift Aura's
    // Aura-Channel fold grants Swift to the unit and its heroes BEFORE this
    // stamp, so `unit_rule_active(reg, p, "Swift")` resolves for both. The
    // cancel is itself traced (a rule that fires silently is not shipped).
    // Gated on the FROZEN `EPOCH_7_TABLE_RULES`, never the literal.
    if rule_on(rules_epoch, EPOCH_7_TABLE_RULES) && unit_rule_active(reg, p, "Slow") {
        if unit_rule_active(reg, p, "Swift") {
            crate::sim::trace_rule(
                "move-bands",
                "Swift",
                &format!("{}: cancels Slow", p.name),
            );
        } else {
            let map = reg.rules_for(&p.game_system);
            if let Some(e) = map.lookup(&p.faction_folder, "Slow") {
                let (adv, rsh) = e.move_band_mods();
                acc.advance += adv;
                acc.rush += rsh;
                hit = true;
                crate::sim::trace_rule(
                    "move-bands",
                    "Slow",
                    &format!("{}: {adv}\" advance, {rsh}\" rush/charge", p.name),
                );
            }
        }
    }

    // Wave "ghost bands" (rules-ethereal-bands, epoch 25): "Ethereal" ("This
    // model moves -6\" when using Advance, and -6\" when using Rush/Charge")
    // prints the Teleport primitive, and its registry entry carries the
    // `advance_mod`/`rush_mod` (-6/-6) the table's primitive pass spends
    // (movement_range_controller.gd:142-164, "Teleport" in the allowlist via
    // NML-1121; charge inherits the rush band the same pass's `charge_mod`
    // fallback does). The fold rides the PRINTED NAME — the #489 lesson: the
    // real "Teleport" rule shares the primitive with NO band mods (only
    // `advance_bonus_in`/`rush_bonus_in`) and must stay out of this arm, so
    // a primitive-token gate would either miss Ethereal's numbers or
    // over-credit Teleport. Evidence-only standing like the rest of this
    // fold (the accepted `bounding` shape, PR #653): the -6"/-6" reach this
    // core precomputed inside the RECORDED `state.bands` (battle_sim.gd:1650
    // -> io.rs:755-765), so a live re-fold at the move seam would
    // double-count a recorded band — this stamp is the core's own per-entry
    // read, never a simulation input. Rules-must-log: the band trace names
    // the printed rule once per profile. Gated on the FROZEN
    // `EPOCH_25_ETHEREAL_BANDS`, never the literal.
    if rule_on(rules_epoch, EPOCH_25_ETHEREAL_BANDS) && unit_rule_active(reg, p, "Ethereal") {
        let map = reg.rules_for(&p.game_system);
        if let Some(e) = map.lookup(&p.faction_folder, "Ethereal") {
            let (adv, rsh) = (
                e.param_f("advance_mod", 0.0),
                e.param_f("rush_mod", e.param_f("charge_mod", 0.0)),
            );
            if rule_on(rules_epoch, EPOCH_73_V36) {
                // Rules 3.6 (MOR-19b): the place-within-6" is optional, so the STATIC
                // bands carry the unplaced value; the table re-applies the -6"/-6" only
                // while `teleport_used_this_activation` is set for the activation.
                crate::sim::trace_rule(
                    "move-bands",
                    "Ethereal",
                    &format!(
                        "Ethereal: not placed (static) — 3.6 keeps the {adv}\" advance / {rsh}\" rush only while placed"
                    ),
                );
            } else {
                acc.advance += adv;
                acc.rush += rsh;
                hit = true;
                crate::sim::trace_rule(
                    "move-bands",
                    "Ethereal",
                    &format!("Ethereal: {adv}\" advance / {rsh}\" rush from the printed rule"),
                );
            }
        }
    }

    if charge_delta != 0.0 {
        acc.charge = Some(acc.rush + charge_delta);
    }
    if hit { Some(acc) } else { None }
}

/// MOR-19b (`EPOCH_73_V36`): Ethereal placement gate for one movement-band entry (`move_bands_for_props`).
/// Non-Ethereal rules and epochs below `EPOCH_73_V36` apply unconditionally (`apply = true`, `trace = ""`).
/// From `EPOCH_73_V36`, Ethereal applies only when `teleport_activation == activation_serial`, returning the exact
/// single `band_trace` verdict line.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct EtherealBandVerdict {
    pub apply: bool,
    pub placed: bool,
    pub trace: String,
}

pub fn ethereal_band_gate(
    rule_name: &str, teleport_activation: i64, activation_serial: i64, advance_mod: i64, rush_mod: i64, rules_epoch: u32,
) -> EtherealBandVerdict {
    if rule_name != "Ethereal" || !rule_on(rules_epoch, EPOCH_73_V36) {
        return EtherealBandVerdict { apply: true, placed: false, trace: String::new() };
    }
    let placed = teleport_activation == activation_serial;
    let trace = if placed {
        format!("{rule_name}: placed — -{}\"/-{}\" for this activation", advance_mod.abs(), rush_mod.abs())
    } else {
        format!("{rule_name}: not placed — no movement penalty this activation")
    };
    EtherealBandVerdict { apply: placed, placed, trace }
}

/// G4R4 C-GRANTED-RANGE (`EPOCH_73_V36`): the Royal Legion-primitive rules (with their `range_bonus_in`) that a spell of
/// the unit's faction hands out as a `grants_rule` ("Lust Boon" -> "Enhanced Lustbound" +8"). The table reads such a grant
/// per member when it measures reach; the volley reads these names off the live ledger. Empty below 73.
fn granted_reach_rules(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> Vec<(String, f64)> {
    if !rule_on(rules_epoch, EPOCH_73_V36) {
        return Vec::new();
    }
    let names: Vec<String> = reg.spells_for(&p.game_system, &p.faction_folder).iter().map(|s| s.grants_rule.clone()).collect();
    let map = reg.rules_for(&p.game_system);
    let mut out: Vec<(String, f64)> = Vec::new();
    for n in names {
        if n.is_empty() || out.iter().any(|(o, _)| *o == n) {
            continue;
        }
        let Some(e) = map.lookup(&p.faction_folder, &n) else { continue };
        let b = e.param_f("range_bonus_in", 0.0);
        if e.primitive.as_deref() == Some("Royal Legion") && b > 0.0 {
            out.push((n, b));
        }
    }
    out
}

/// The Royal Legion family (wave 3, epoch 6) — every carried Royal
/// Legion-primitive entry's two live halves, folded the way the twins ship
/// them: `range_bonus_in` takes the alias-MAX (`_shooting_range_bonus`'s
/// `best`), `charge_mod` flat-folds per name (the move-band pass's per-name
/// stack — MOVE_PRIMITIVES carries "Royal Legion"). The Boost entries'
/// `upgrades` condition is read by nobody on this core — neither twin's band
/// or range pass reads it either (the `move_rule_mods` precedent), so the
/// flat fold IS the shipped behaviour. The primitive-NULL "Lustbound Boost
/// Aura" (no params anyone reads) rides the import's aura expansion through
/// its own raw-name arm — the `versatile_reach_charge_in` shape; an aura
/// whose own entry IS primitive-bearing (aof's Royal Legion Boost Aura,
/// every Increased Shooting Range Aura) was already folded under its own
/// name and is skipped here. Rules-must-log: one `trace_rule` line per
/// stamped unit. Epoch-gated: `EPOCH_6_TABLE_RULES` — a record stamped
/// `rules_epoch: 5` (the Gen-3 fleet's own window) predates wave 3.
fn royal_legion_family_of(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> (f64, f64, String) {
    if !rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
        return (0.0, 0.0, String::new());
    }
    let hits = rules_of_primitive(reg, p, "Royal Legion");
    let map = reg.rules_for(&p.game_system);
    let (mut range, mut charge) = (0.0_f64, 0.0_f64);
    // The book name of the entry that set `range` — the battle-log line names it.
    let mut range_rule = String::new();
    let mut folded: Vec<String> = Vec::new();
    for hit in hits {
        let Some(e) = map.lookup(&p.faction_folder, &hit.name) else { continue };
        if e.param_f("range_bonus_in", 0.0) > range {
            range = e.param_f("range_bonus_in", 0.0);
            range_rule = hit.name.clone();
        }
        charge += e.param_f("charge_mod", 0.0);
        folded.push(hit.name);
    }
    for (aura, base) in [("Enhanced Lustbound Aura", "Enhanced Lustbound")] {
        if !has_special_rule(&p.special_rules, aura) || folded.iter().any(|n| n == base) {
            continue;
        }
        if let Some(e) = map.lookup(&p.faction_folder, aura) {
            if e.primitive.as_deref() == Some("Royal Legion") {
                continue;
            }
        }
        let Some(e) = map.lookup(&p.faction_folder, base) else { continue };
        if e.param_f("range_bonus_in", 0.0) > range {
            range = e.param_f("range_bonus_in", 0.0);
            range_rule = base.to_string();
        }
        charge += e.param_f("charge_mod", 0.0);
        folded.push(base.to_string());
    }
    if !folded.is_empty() {
        crate::sim::trace_rule(
            "W3-royal-legion",
            &folded.join(", "),
            &format!("{}: +{:.0}\" shooting range, +{:.0}\" charge", p.name, range, charge),
        );
    }
    // The range half of Versatile Reach: a unit never shoots and charges in one activation, so every shot has it. It adds
    // to a range rule of another name (core rules 3.6.1: only instances of the SAME rule do not stack).
    if rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
        if let Some(vr) = versatile_reach_in(reg, p, "range_bonus_in", 4.0) {
            range += vr;
            range_rule = if range_rule.is_empty() { "Versatile Reach".into() } else { format!("{range_rule}, Versatile Reach") };
        }
    }
    (range, charge, range_rule)
}

/// One half of Versatile Reach (army books 3.6.1: "either get +4\" range when shooting, or move +2\" when charging"), `key` of
/// its book entry; `None` without the rule. The Aura is read by its own name too: below epoch 6 nothing hands its bearer the rule.
fn versatile_reach_in(reg: &mut Registries, p: &Profile, key: &str, default: f64) -> Option<f64> {
    if !unit_rule_active(reg, p, "Versatile Reach") && !has_special_rule(&p.special_rules, "Versatile Reach Aura") {
        return None;
    }
    Some(reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Versatile Reach").map_or(default, |e| e.param_f(key, default)))
}

/// DOOR-R: the Royal Legion family's range bonus of the unit `p` (`royal_legion_family_of`'s range half, what every ranged
/// profile carries as `reach_bonus_in` from `EPOCH_73_V36`) for a unit read with no board: the activation recorder's
/// `prof` and the tools' stand-in units. A board's live bonus (grants, spell buffs) is `sim::shoot_reach`.
/// From `EPOCH_199_MARK_GRANTS` the Aura Channel fold runs first so the boardless read matches the static stamp; below it
/// the old reading stays byte-exact for recorded games.
pub fn royal_legion_range_in(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> f64 {
    reg.set_rules_epoch(rules_epoch);
    if !rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
        return royal_legion_family_of(reg, p, rules_epoch).0;
    }
    let mut expanded = p.clone();
    apply_aura_channel(reg, &mut expanded, rules_epoch);
    read_picked_grants(reg, &mut expanded, rules_epoch);
    royal_legion_family_of(reg, &expanded, rules_epoch).0
}

/// PR-4 (act doors B6 range leg, B9): the unit's own shooting permissions read with no board.
/// `quick_shot`: army-book Quick Shot "may shoot after using Rush actions" carried and live in its book (the statics'
/// `quick_shot_active`); a spell grant is the caller's (`AiSpell.granted_rules_of`). `versatile_reach_range_in`: Versatile
/// Reach "pick one effect: +4\" range when shooting, or +2\" when charging" - the range half's inches off the book entry
/// (`range_bonus_in`, 4" when the entry carries none), 0 without the rule.
pub struct ShootFlags {
    pub quick_shot: bool,
    pub versatile_reach_range_in: f64,
}

pub fn shoot_flags(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> ShootFlags {
    reg.set_rules_epoch(rules_epoch);
    ShootFlags {
        quick_shot: unit_rule_active(reg, p, "Quick Shot"),
        versatile_reach_range_in: if unit_rule_active(reg, p, "Versatile Reach") {
            unit_param_f(reg, p, "Versatile Reach", "range_bonus_in", 4.0)
        } else {
            0.0
        },
    }
}

/// Quick Shot ("may shoot after using Rush actions"): own book rule, own shooting grant,
/// or (from `EPOCH_199_MARK_GRANTS`) an attackers-side Quick Shot mark on `target`.
pub fn quick_shot_allows(
    reg: &mut Registries,
    p: &Profile,
    own_dead: bool,
    own: &[crate::mods::TableMod],
    target: &[crate::mods::TableMod],
    rules_epoch: u32,
) -> bool {
    // From 199 in GF / AoF it is the model's rule (`sim::rush_shooters`): a unit whose own models are dead (`own_dead`)
    // brings none, a joined Hero that has it shoots for itself; the caller sends the living ones.
    let by_model = rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) && matches!(p.game_system.as_str(), "gf" | "aof");
    if !(by_model && own_dead) && shoot_flags(reg, p, rules_epoch).quick_shot {
        return true;
    }
    if by_model && p.attached_hero_rules.iter().any(|hr| {
        let hero = Profile { special_rules: hr.clone(), ..p.clone() };
        has_special_rule(hr, "Quick Shot Aura") || unit_rule_active(reg, &hero, "Quick Shot")
    }) {
        return true;
    }
    let vs: &[crate::mods::TableMod] = if rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
        target
    } else {
        &[]
    };
    crate::mods::table_granted_rules(own, vs, true).iter().any(|r| r == "Quick Shot")
}
impl UnitStatic {
    /// The legacy epoch-0 build — every corpus recorded before
    /// `Knobs::rules_epoch` existed reads back that epoch, so this answers
    /// exactly what it always answered. The epoch-aware caller is
    /// `build_for` (and a `StaticsCache` built `with_epoch`).
    pub fn build(reg: &mut Registries, p: &Profile) -> UnitStatic {
        Self::build_for(reg, p, 0)
    }

    /// The epoch-aware build: `rules_epoch` is the RECORD's own
    /// `Knobs::rules_epoch`, and the epoch-gated rule ports inside
    /// (`regen_targets`' Regeneration-family alias wave, the Bane family's
    /// scope ladder) stamp their behaviour only when
    /// `acts::rule_on(rules_epoch, CURRENT_RULES_EPOCH)`. The statics of one
    /// record are built from that record's header —
    /// `lib::build_statics`/`act_statics` and the two host caches do — so the
    /// gate rides the same line the profile table does.
    pub fn build_for(reg: &mut Registries, p: &Profile, rules_epoch: u32) -> UnitStatic {
        // Stamp the registry with the record's own epoch: the 3.6 folder aliases
        // (`EPOCH_93_DANGER_RULES_RIDER`) switch on from 93 for every read below,
        // and a pre-93 record keeps its old common-only faction reads byte-exact.
        reg.set_rules_epoch(rules_epoch);
        // Wave 3 aura expansion reads (`EPOCH_6_TABLE_RULES`, frozen): the
        // core's own additive leg of the import expansion — post-import
        // profiles expand byte-identical (the loader's dedup), a
        // `LEGACY_CORE_SELFPLAY` feed gains the leg its loader twin skips,
        // and a Borrowed cow keeps every earlier-epoch replay clone-free.
        // Chained: Aura Channel first, then Boost Aura sees its output — both
        // are additive/dedup-checked against their OWN disjoint name lists,
        // so the order between the two independent families is inert.
        let aura_leg = expand_aura_channel(p, rules_epoch);
        let p: &Profile = &aura_leg;
        let boost_leg = expand_boost_aura(p, rules_epoch);
        let p: &Profile = &boost_leg;
        // The generic "<X> Aura" grant (EPOCH_138_GENERIC_AURA): the leg the listed-name waves missed.
        let generic_leg = expand_generic_aura(reg, p, rules_epoch);
        let p: &Profile = &generic_leg;
        let mut unimplemented: Vec<Unimplemented> = Vec::new();
        // The Aura-Channel fold (rules-wave3-aura1, epoch 6) runs BEFORE any
        // read: the granted bases join a CLONE of the profile's own rule lists
        // (each name once), so every stamp/ctx read below sees them exactly as
        // the import expansion's fold delivered them on recorded corpora.
        // Shadowing `p` keeps every existing read site untouched.
        let mut p = p.clone();
        apply_aura_channel(reg, &mut p, rules_epoch);
        // Sweep F row `Fortified Aura` (epoch 55) — the aofs/gff aura
        // spelling's own fold: capped grants + the trace line, after the
        // Aura-Channel fold so both additive legs see disjoint names.
        apply_fortified_aura_picks(reg, &mut p, rules_epoch);
        apply_picked_aura_grants(reg, &mut p, rules_epoch);
        let p = &p;
        let trace73 = rule_on(rules_epoch, EPOCH_73_V36) && crate::mv::plain_memo::trace_rules_on();
        let mut shoot = profiles_in_range(&p.weapons, 0.0);
        let mut indirect_stamp = IndirectStamp::default();
        // Rules 3.6: the table bridges a unit's own Relentless onto its weapon
        // profile at the reading seam, so the weapon does not have to print it.
        // Mirror that on the shoot array only; the melee array carries range 0
        // and can never reach the over-9" bonus. Gated at `EPOCH_73_V36`.
        if rule_on(rules_epoch, EPOCH_73_V36) && has_special_rule(&p.special_rules, "Relentless") {
            for sp in shoot.iter_mut() {
                sp.relentless = true;
            }
        }
        stamp(reg, p, &mut shoot, &mut unimplemented, rules_epoch, trace73);
        stamp_conditional_ap(reg, p, rules_epoch, &mut shoot);
        stamp_unit_strikers(reg, p, &mut shoot, rules_epoch);
        stamp_regen_unit_arm(reg, p, &mut shoot, rules_epoch);
        stamp_shot_modifier(reg, p, &mut shoot, trace73, rules_epoch);

        let mut melee = melee_profiles_at(&p.weapons, rules_epoch);
        // EPOCH_96_PARITY_BATCH: the unit's own Imprecise reaches its strikes as the weapon-borne flag does (one -1, never two).
        if unit_imprecise_carried(reg, p, rules_epoch) {
            melee.iter_mut().for_each(|sp| sp.imprecise = true);
        }
        // NML-002 Strafing — the move-through trigger's own array, stamped
        // UNGATED and UNSTAMPED: the table builds it raw off the weapons
        // (`AiShooting.strafing_profiles`, main.gd:2976-2985) and the
        // once-per-activation volley reads it exactly as built.
        let mut strafe_shoot = strafing_profiles(&p.weapons);
        // S6 (#2612, EPOCH_75_TABLE_FIXES): the volley is a shooting attack, so the unit-level
        // Shred family is stamped like `stamp` step 6 does; a range-0 weapon reads reach max(range, 1).
        if rule_on(rules_epoch, crate::acts::EPOCH_75_TABLE_FIXES) {
            let plain_shred = unit_rule_active(reg, p, "Shred");
            let mut hits = rules_of_primitive(reg, p, "Shred");
            hits.retain(|h| !wave3_alias(&h.name) || rule_on(rules_epoch, EPOCH_6_TABLE_RULES));
            for sp in strafe_shoot.iter_mut() {
                if plain_shred || hits.iter().any(|h| facet_applies(h.melee_only, h.shooting_only, sp.range.max(1))) {
                    sp.shred_alias = true;
                }
            }
        }
        // The same stamping runs on the melee array (`stamp` followed by
        // `stamp_conditional_ap` takes the identical path); a rule the port
        // cannot model is reported ONCE, not once per array.
        let mut melee_unimpl: Vec<Unimplemented> = Vec::new();
        stamp(reg, p, &mut melee, &mut melee_unimpl, rules_epoch, trace73);
        stamp_conditional_ap(reg, p, rules_epoch, &mut melee);
        stamp_unit_strikers(reg, p, &mut melee, rules_epoch);
        // Lacerate+Counter wave, epoch-gated (`acts::rule_on`, epoch 3): the
        // Counter DATA aliases live on the MODEL — the table's strike-first
        // gate reads them unit-level (`_solo_has_counter`'s coverage wave,
        // main.gd:5932-5935) — so they stamp the melee array's own `counter`
        // flag, the same field the weapon-level rule lands on
        // (ai_shooting.gd:135). Melee-only by nature: the shooting array never
        // sees the flag. `rules_epoch` defaults to 0, so every pre-wave
        // record replays the Gen-0 rule set untouched.
        if (rule_on(rules_epoch, EPOCH_3_TABLE_RULES)
            && (rule_on_all_models(p, "Counter-Attack")
                || rule_on_all_models(p, "Counter in Melee")))
            || (rule_on(rules_epoch, crate::acts::EPOCH_92_MELEE_CAUSES)
                && (has_special_rule(&p.special_rules, "Counter")
                    || has_special_rule(&p.item_grants, "Counter")))
        {
            for sp in melee.iter_mut() {
                sp.counter = true;
            }
        }
        // Dead-parameter recount 2026-09-15 (family 1) — the mark's own
        // switch, the table's `unit_param(member, "Counter", "strikes_first",
        // true)` (main.gd:4457), stamped behind the FROZEN
        // `EPOCH_7_TABLE_RULES`: below 7 the field stays None and every
        // earlier replay keeps the mark byte-exact.
        if rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
            let strikes_first = reg
                .rules_for(&p.game_system)
                .lookup(&p.faction_folder, "Counter")
                .map(|e| e.param_b_or("strikes_first", true));
            if let Some(sf) = strikes_first {
                for sp in melee.iter_mut() {
                    if sp.counter {
                        sp.counter_strikes_first = Some(sf);
                    }
                }
            }
        }
        // Surge family wave 2 (rules-wave2-surge2), gated on
        // `EPOCH_5_TABLE_RULES` (frozen at 5, never the literal 4 or the
        // CURRENT_RULES_EPOCH symbol) so a wave-3 bump cannot re-date the
        // reading: the five bonus-hits-per-six names are the
        // plain auto-hit form's own aliases (ai_ev.gd's alias loop stamps each
        // exactly like block 3 above; `bonus_hits_per_six` is read by table
        // and twin alike, and Great Sergeant's printed 5-6 is dead data in the
        // table's own stamp loop). The named walk states that facet BY NAME —
        // the census's own-token evidence — while the wave-2 gate keeps every
        // epoch-3 replay on the generic walk alone. "Surge Mark" LEFT the
        // family at `EPOCH_44_SURGE_MARK`: the entry is a vs_target Utility
        // Buff now, placed by `tray_vs_marks` and consumed by the Surge folds
        // against the marked target only, so the walk no longer carries the
        // name — the flipped registry cannot answer the Surge primitive.
        // Row MOR-12: Great Sergeant leaves the walk from rules 3.6 (stamp step 3 reports it).
        if rule_on(rules_epoch, EPOCH_5_TABLE_RULES) {
            for hit in rules_of_primitive(reg, p, "Surge").into_iter().filter(|hit| {
                matches!(
                    hit.name.as_str(),
                    "Brutal" | "Great Sergeant" | "Devout" | "Surge when Shooting" | "Lucky"
                ) && !(hit.name == "Great Sergeant" && rule_on(rules_epoch, crate::acts::EPOCH_73_V36))
            }) {
                // EPOCH_17_SURGE_SCOPE: "Surge when Shooting" is the only name
                // of the walk that carries `shooting_only` (sweep B) — honoured
                // from 17, the unscooped walk below (the corpus replay).
                let scope_live =
                    hit.shooting_only && rule_on(rules_epoch, EPOCH_17_SURGE_SCOPE);
                for sp in shoot.iter_mut().chain(melee.iter_mut()) {
                    if facet_applies(hit.melee_only, scope_live, sp.range) {
                        sp.surge = true;
                        sp.surge_alias_rule = hit.name.clone();
                        sp.bonus_hits_per_six = hit.bonus_hits_per_six;
                    }
                }
            }
        }
        // EPOCH_44_SURGE_MARK — the OLD leg: below the gate every recorded
        // corpus replays the permanent self-Surge the old Surge-alias entry
        // stamped on EVERY profile at EVERY epoch (the generic walk, both
        // arrays). The flipped registry carries the name under the Utility
        // Buff primitive, so no Surge-primitive walk can see it anymore —
        // this leg reads it BY NAME, the lookup shape `unit_rule_active`
        // already answers.
        if !rule_on(rules_epoch, EPOCH_44_SURGE_MARK)
            && unit_rule_active(reg, p, "Surge Mark")
        {
            for sp in shoot.iter_mut().chain(melee.iter_mut()) {
                sp.surge = true;
            }
        }
        // Piercing Hunter family wave 3 (rules-wave3-piercehunt), gated on
        // `EPOCH_6_TABLE_RULES` (the FROZEN wave-3 constant — never the
        // literal 6, never CURRENT_RULES_EPOCH) so every record stamped 5 or
        // below (the Gen-3 recording fleet included) replays byte-exact. The
        // family's own spellings, read off the registry BY NAME — the
        // census's own-token evidence:
        //   * "Piercing Hunter" is live at every epoch off the generic
        //     pass's ranged_over spec (NML-1103) — no delta, name only;
        //   * "Havocbound"'s entry spelling (condition:
        //     "ranged_over_or_charge") is INERT on the shared match — its
        //     two printed legs are stated instead: on_charge (the charge
        //     leg) plus ranged_over at the entry's own over_in (the shoot
        //     leg);
        //   * "Piercing Shooter" ("gets AP(+1) when shooting") is the
        //     ranged_over spelling at its degenerate bound (over_in -1: any
        //     MEASURED distance fires; the unknown-distance sentinel stays
        //     shut, the table's own conservative reading, main.gd:6382).
        // The named forms log at the dice folds (rules-must-log); the
        // generic pass's unnamed specs keep every earlier epoch's replay
        // byte-identical. Wave 4 (rules-wave4-boostbases) ports "Havocbound
        // Boost" onto the same mechanism (the always leg + the `upgrades`
        // coupling, above); Point-Blank Piercing (a `within_in` cap) is
        // wave 4's condap arm below (epoch 7), not this block.
        if rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
            let mut live: Vec<CondAp> = Vec::new();
            let map = reg.rules_for(&p.game_system);
            let mut seen: Vec<String> = Vec::new();
            // Wave 4 (rules-wave4-boostbases): "Havocbound Boost" REPLACES its
            // base's two conditional legs when carried — the printed "always
            // … (instead of only when …)" — so the walk knows before it
            // reaches either name.
            let havoc_boosted = p.special_rules.iter().any(|r| base_rule_name(r) == "Enhanced Havocbound");
            for raw in &p.special_rules {
                let n = base_rule_name(raw);
                if n.is_empty() || seen.contains(&n) {
                    continue;
                }
                seen.push(n.clone());
                let Some(e) = map.lookup(&p.faction_folder, &n) else {
                    continue;
                };
                if e.primitive.as_deref() != Some("Piercing Hunter") {
                    continue;
                }
                let ap = e.param_i("ap_bonus", 0);
                if ap <= 0 {
                    continue;
                }
                match n.as_str() {
                    "Piercing Hunter" => {} // live off the generic pass at every epoch — no delta
                    // Army books 3.6.1: a `closest` row is the generic pass's live spec; the two 3.6.0 legs stand down.
                    "Havocbound" if !havoc_boosted && e.param_s("condition") != "closest" => {
                        live.push(CondAp {
                            ap_bonus: ap,
                            condition: "on_charge".into(),
                            charge_over_in: crate::combat::charge_over_in(rules_epoch),
                            name: n.clone(),
                            ..Default::default()
                        });
                        live.push(CondAp {
                            ap_bonus: ap,
                            condition: "ranged_over".into(),
                            over_in: e.param_f("over_in", LONG_RANGE_IN),
                            name: n.clone(),
                            ..Default::default()
                        });
                    }
                    "Piercing Shooter" => {
                        live.push(CondAp {
                            ap_bonus: ap,
                            condition: "ranged_over".into(),
                            over_in: -1.0,
                            name: n.clone(),
                            ..Default::default()
                        });
                    }
                    "Enhanced Havocbound" | "Enhanced Piercing Warrior" if has_exact_rule(&p.special_rules, e.param_s("upgrades")) => {
                        // Wave 4 — the always leg, the entry's own `upgrades`
                        // coupling (the Havocbound upgrade); the
                        // volley's and the strike's named cond_ap lines log.
                        live.push(CondAp {
                            ap_bonus: ap, condition: "always".into(), name: n.clone(),
                            ..Default::default()
                        });
                    }
                    _ => {}
                }
            }
            if !live.is_empty() {
                for sp in shoot.iter_mut().chain(melee.iter_mut()) {
                    sp.cond_ap.extend(live.iter().cloned());
                }
                trace_stamp(trace73, "piercing-hunter", &live[0].name,
                    &format!("{}: {} stamped AP+{}", p.name, live[0].name, live[0].ap_bonus));
            }
        }
        // Wave 4 (rules-wave4-condap), gated on the FROZEN
        // `EPOCH_7_TABLE_RULES` (never the literal 7, never
        // CURRENT_RULES_EPOCH): the conditional-AP family's three remaining
        // printed shapes, read off the registry BY NAME — see
        // `stamp_conditional_ap_named`. A record below epoch 7 runs none of
        // it and replays byte-exact.
        if rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
            stamp_conditional_ap_named(reg, p, rules_epoch, &mut shoot, &mut melee);
        }
        if rule_on(rules_epoch, crate::acts::EPOCH_92_MELEE_CAUSES) {
            stamp_weapon_ranged_over_or_charge(reg, p, rules_epoch, &mut shoot, &mut melee);
        }
        // Wave 4 (rules-wave4-renames), gated on the FROZEN
        // `EPOCH_7_TABLE_RULES`: "Takedown when Shooting" is Takedown's
        // ranged facet under a unit-level name — see `stamp_takedown_named`.
        // A record below epoch 7 keeps every profile's flag as the weapon
        // tag alone set it and replays byte-exact.
        if rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
            stamp_takedown_named(reg, p, &mut shoot, &mut melee, "Takedown when Shooting");
        }
        // Wave 4 follow-up (port-bloodthirsty-fighter), gated on the FROZEN
        // `EPOCH_7_TABLE_RULES`: "Bloodthirsty Fighter" is the melee
        // extra-attack rule under its own name — see `stamp_bloodthirsty_named`.
        // A record below epoch 7 keeps the flag empty and replays byte-exact.
        if rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
            stamp_bloodthirsty_named(reg, p, &mut melee, "Bloodthirsty Fighter");
        }
        // Wave 4 follow-up (port-takedown-strike), gated on the FROZEN
        // `EPOCH_7_TABLE_RULES`: "Takedown Strike" is the once-per-game bonus
        // melee attack under its own name — see `stamp_takedown_strike_named`.
        // A record below epoch 7 keeps the melee array as the weapons built
        // it and replays byte-exact.
        if rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
            stamp_takedown_strike_named(reg, p, &mut melee, "Takedown Strike", rules_epoch);
        }
        // FEAT PR 2 (docs/archive/plans/FEAT_DESIGN_2026-09-08.md §4), gated on the
        // FROZEN `EPOCH_7_TABLE_RULES`: "Takedown Shot" is the once-per-game
        // bonus RANGED attack under its own name — see
        // `stamp_takedown_shot_named`. A record below epoch 7 keeps the
        // shoot array as the weapons built it and replays byte-exact.
        if rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
            stamp_takedown_shot_named(reg, p, &mut shoot, "Takedown Shot", rules_epoch);
        }
        // Boostbases wave (rules-wave4-boostbases), gated on the FROZEN
        // `EPOCH_6_TABLE_RULES`: "Mischievous Boost" is the Bane family's
        // widened save re-roll window — the entry's own `reroll_save_low` +
        // `over_in`, firing only when the model also carries the entry's
        // `upgrades` base rule, the shred2 arm 6b's own shape. Stamped on
        // the SHOOT array only: the volley consumes the window strictly past
        // the entry's own over_in distance (dice.rs `save_batch`); melee
        // never widens — no pre-charge gap (the shred2 precedent). Read BY
        // NAME, never by iterating the shared primitive (#489).
        if rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
            stamp_bane_boost(reg, p, &mut shoot, "Enhanced Mischievous", "reroll_save_low", rules_epoch, trace73);
        }
        // Wave 4 (rules-wave4-boostbases2), gated on the FROZEN
        // `EPOCH_7_TABLE_RULES`: "Bestial Boost" is the aof/beastmen twin of
        // the arm above — the same Bane-primitive entry shape
        // (`reroll_save_low: 5` + `over_in: 9` behind its own `upgrades`
        // coupling, "If this model has Bestial"), so it rides the same seam
        // instead of a second mechanism. An epoch-6 record reads the base
        // 6s-only window and replays byte-exact.
        if rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
            stamp_bane_boost(reg, p, &mut shoot, "Enhanced Bestial", "reroll_save_low", rules_epoch, trace73);
        }
        // Wave 6 (rules-wave6-scrapper), gated on the FROZEN
        // `EPOCH_30_SCRAPPER_BOOST`: "Scrapper Boost" (gf/jackals) is the Bane
        // family's third widened save re-roll window — the entry's own
        // `reroll_save_from: 5` + `over_in: 9` behind its own `upgrades`
        // coupling (the Scrapper upgrade), the same shape the
        // Mischievous (epoch 6) and Bestial (epoch 7) Boosts stamp through
        // `reroll_save_low` (DEAD_PARAM_TRIAGE_2026-09-14 dead-knob row 1:
        // the param had no reader anywhere, so the bearer re-rolled fewer
        // saves than the book gives). Stamped on the SHOOT array only: melee
        // never widens — no pre-charge gap (the shred2 precedent). Read BY
        // NAME, never by iterating the shared primitive. A record below
        // epoch 30 reads the base 6s-only window and replays byte-exact.
        if rule_on(rules_epoch, EPOCH_30_SCRAPPER_BOOST) {
            stamp_bane_boost(reg, p, &mut shoot, "Enhanced Scrapper", "reroll_save_from", rules_epoch, trace73);
        }
        // `acts::EPOCH_176_SPINOFF_ROWS`: Enhanced Raider (aofs Outskirt Raiders), Enhanced Bestial's word-for-word twin.
        if rule_on(rules_epoch, crate::acts::EPOCH_176_SPINOFF_ROWS) {
            stamp_bane_boost(reg, p, &mut shoot, "Enhanced Raider", "reroll_save_low", rules_epoch, trace73);
        }
        // `EPOCH_199_MARK_GRANTS`: the Enhanced forms hold in melee and on a strike-back.
        if rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
            for (name, widening) in [("Enhanced Mischievous", "reroll_save_low"), ("Enhanced Bestial", "reroll_save_low"),
                ("Enhanced Scrapper", "reroll_save_from"), ("Enhanced Raider", "reroll_save_low")]
            {
                stamp_bane_boost(reg, p, &mut melee, name, widening, rules_epoch, trace73);
            }
        }
        // Shred wave 3 (rules-wave3-shred3): the family's per-face wound
        // amount is now READ off the carried Shred-primitive entry
        // (`extra_wound_per_save_one`) instead of hard-coded — the wave-1
        // alias arm's fixed +1 stays every pre-epoch-6 reading's value, so
        // Warbound/Infected/Destroyer flip STAMPED -> PORTED only when the
        // core actually consumes the param. Gated on `EPOCH_6_TABLE_RULES`
        // (frozen, never the literal or CURRENT_RULES_EPOCH): the alias leg
        // already shreds at epoch >= 3 and every epoch-5 record replays
        // byte-exact. Read by dice.rs::save_batch, which names the firing
        // in ShootResult.log (rules-must-log).
        if rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
            for hit in rules_of_primitive(reg, p, "Shred") {
                let amt = hit.extra_wound_per_save_one;
                if amt <= 0 {
                    continue;
                }
                for sp in shoot.iter_mut().chain(melee.iter_mut()) {
                    if sp.shred_alias
                        && facet_applies(hit.melee_only, hit.shooting_only, sp.range)
                        && amt > sp.shred_ones_wound_bonus
                    {
                        sp.shred_ones_wound_bonus = amt;
                        sp.shred_ones_rule = hit.name.clone();
                        sp.shred_ones_owner = p.name.clone();
                    }
                }
            }
        }
        // Versatile Attack family wave 3 (rules-wave3-versatile), gated on
        // `EPOCH_6_TABLE_RULES` (the FROZEN wave-3 constant — never the
        // literal 6, never CURRENT_RULES_EPOCH) so every record stamped 5 or
        // below (the Gen-3 recording fleet included) replays byte-exact.
        // The family's own spellings, read off the registry BY NAME — the
        // census's own-token evidence:
        //   * "Watchborn" and "Vinci Tech" are live at every epoch off the
        //     generic pass (`stamp`'s rules_of_primitive walk, ungated since
        //     the first core stage) — no delta, name only (the surge2
        //     shape);
        //   * "Vinci Tech Boost" (`pick_one: false`) is the BOTH-arms form:
        //     AP(+1) AND +1 to hit instead of the pick — but only when the
        //     model also carries Vinci Tech, the rule's own printed
        //     condition; the volley fold consumes it (dice.rs) and the EV
        //     imagination reads the same stamped flag (combat.rs).
        // The named forms log at the volley fold (rules-must-log); the
        // generic stamps keep every earlier epoch's replay byte-identical.
        if rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
            let map = reg.rules_for(&p.game_system);
            let mut seen: Vec<String> = Vec::new();
            let mut name: Option<String> = None;
            let (mut boost, mut has_vinci, mut both) = (false, false, false);
            for raw in &p.special_rules {
                let n = base_rule_name(raw);
                if n.is_empty() || seen.contains(&n) {
                    continue;
                }
                seen.push(n.clone());
                if n == "Vinci Tech" {
                    has_vinci = true;
                }
                let Some(e) = map.lookup(&p.faction_folder, &n) else {
                    continue;
                };
                if e.primitive.as_deref() != Some("Versatile Attack") {
                    continue;
                }
                match n.as_str() {
                    "Watchborn" | "Vinci Tech" => name = Some(n.clone()),
                    // The pick's log line names the BOOK rule, as the table's `primitive_book_name` does.
                    "Versatile Expert" if rule_on(rules_epoch, EPOCH_73_V36) => name = Some(n.clone()),
                    "Enhanced Vinci Tech" => boost = true,
                    _ => {}
                }
            }
            if boost && has_vinci {
                name = Some("Enhanced Vinci Tech".to_string());
                // EPOCH_96_PARITY_BATCH: one pick at any range (the gate opens in `ctx_of`), never both arms.
                both = !rule_on(rules_epoch, crate::acts::EPOCH_96_PARITY_BATCH);
            }
            if let Some(vn) = name {
                for sp in shoot.iter_mut().chain(melee.iter_mut()) {
                    sp.versatile_name = vn.clone();
                    sp.versatile_both = both;
                }
            }
        }
        // The tray's pick line says what the table's `primitive_book_name` does, whatever the family spelling (Versatile Warrior, Enhanced
        // Watchborn, ...): the recorded log keeps `versatile_name` above, so only a supplied tray (a door) says the new name.
        if let Some(book) = rules_of_primitive(reg, p, "Versatile Attack").into_iter().map(|h| h.name).find(|n| n != "Versatile Attack") {
            for sp in shoot.iter_mut().chain(melee.iter_mut()) {
                sp.versatile_say_name = book.clone();
            }
        }
        for u in melee_unimpl {
            if !unimplemented.contains(&u) {
                unimplemented.push(u);
            }
        }

        // Indirect family (rules-wave3-indirect), gated `EPOCH_6_TABLE_RULES`
        // (frozen at 6 — the recorder fleet stamps `rules_epoch: 5`, and its
        // records carry no wave-3 rules): the two unit-level names state
        // their facets BY NAME off the same primitive walk block 5 rides.
        // "Indirect when Shooting" stamps the plain `indirect` flag the save
        // gate, the EV imagination and the sight waiver all read; "Ignores
        // Cover when Shooting" stamps plain `ignores_cover` like block 5's
        // ungated arm (whose effect predates this gate) — each alongside its
        // `*_alias` marker, which only the volley log reads. A record below
        // `rules_epoch` 6 replays untouched.
        if rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
            for hit in rules_of_primitive(reg, p, "Indirect") {
                match hit.name.as_str() {
                    "Indirect when Shooting" => {
                        for sp in shoot.iter_mut() {
                            if sp.range > 0 {
                                sp.indirect = true;
                                sp.indirect_alias = true;
                            }
                        }
                    }
                    "Ignores Cover when Shooting" => {
                        for sp in shoot.iter_mut() {
                            if sp.range > 0 {
                                sp.ignores_cover = true;
                                sp.ignores_cover_alias = true;
                            }
                        }
                    }
                    _ => {}
                }
            }
        }
        // AoFS v3.6.1 Saurians, Reliable when Shooting: the model's weapons are Reliable when shooting, so every ranged
        // profile stamps the plain flag the hit roll reads, beside its log-only `reliable_alias`. Read BY NAME off the
        // Reliable primitive walk (own rules and item grants); the weapon tag `Reliable` keeps its own read.
        if rule_on(rules_epoch, crate::acts::EPOCH_177_RELIABLE_WHEN_SHOOTING)
            && rules_of_primitive(reg, p, "Reliable").iter().any(|h| h.name == "Reliable when Shooting")
        {
            for sp in shoot.iter_mut().filter(|sp| sp.range > 0) {
                sp.reliable = true;
                sp.reliable_alias = true;
            }
        }
        // From epoch 195 (`EPOCH_195_V361_UNREAD_UNIT_RULES`): GF / GF: Firefight Thrust in Melee grants
        // Thrust on the model's weapons in melee. Read by name off the Thrust primitive walk (own rules and item
        // grants); ranged profiles and the weapon tag `Thrust` stay untouched.
        if rule_on(rules_epoch, crate::acts::EPOCH_195_V361_UNREAD_UNIT_RULES)
            && (rules_of_primitive(reg, p, "Thrust").iter().any(|h| h.name == "Thrust in Melee")
                || thrust_aura_borne(p, rules_epoch))
        {
            for sp in melee.iter_mut() {
                if !sp.thrust {
                    sp.thrust = true;
                    sp.thrust_alias = true;
                }
            }
        }

        // Wave 4 (port-quick-readjustment) — the penalty leg: every ranged
        // profile the Indirect facets reached takes the system's own
        // `moved_hit_penalty` off the "Indirect" mechanics entry — the
        // table's `unit_param(member, "Indirect", "moved_hit_penalty", 1)`
        // (main.gd:3223-3224, the book's -1 to hit after a move), behind the
        // FROZEN `EPOCH_7_TABLE_RULES`: a record below 7 replays untouched.
        if rule_on(rules_epoch, EPOCH_7_TABLE_RULES) {
            let entry = reg
                .rules_for(&p.game_system)
                .lookup(&p.faction_folder, "Indirect");
            let pen = entry.as_ref().map_or(1, |e| e.param_i("moved_hit_penalty", 1));
            // Rules 3.6 (SHO-02): the map key stays the EPOCH_72 leg; from 73
            // the stamp is 0 and the dice seams never fold the moved penalty.
            if pen > 0 && !rule_on(rules_epoch, EPOCH_73_V36) {
                for sp in shoot.iter_mut() {
                    if sp.indirect {
                        sp.indirect_moved_hit_penalty = pen;
                    }
                }
            }
            // Dead-parameter recount 2026-09-15 (family 3) — the waiver's own
            // switch, the entry's `ignores_los`; the shipped entry answers
            // the true every fold assumed, so replays stay byte-exact.
            let ignores_los =
                entry.as_ref().is_none_or(|e| e.param_b_or("ignores_los", true));
            indirect_stamp.los_waiver_off = !ignores_los;
            for sp in shoot.iter_mut() {
                if sp.indirect {
                    sp.indirect_ignores_los = Some(ignores_los);
                }
            }
        }
        // Rules 3.6 (SHO-01a): the "Indirect" entry's `*_needs_hold`; a unit rule printing it false lifts it.
        if rule_on(rules_epoch, EPOCH_73_V36) {
            let mut needs_hold = |key: &str| {
                unit_param_b_or(reg, p, "Indirect", key, false)
                    && !rules_of_primitive(reg, p, "Indirect").iter().any(|h| {
                        reg.rules_for(&p.game_system).lookup(&p.faction_folder, &h.name)
                            .is_some_and(|e| !e.param_b_or(key, true))
                    })
            };
            let los = needs_hold("los_needs_hold");
            let cover = needs_hold("cover_needs_hold");
            (indirect_stamp.los_needs_hold, indirect_stamp.cover_needs_hold) = (los, cover);
            for sp in shoot.iter_mut().filter(|sp| sp.indirect) {
                sp.indirect_los_needs_hold = los;
                sp.indirect_cover_needs_hold = cover;
            }
        }

        let is_caster = has_special_rule(&p.special_rules, "Caster")
            || has_special_rule(&p.special_rules, "Caster Group");
        let spells = if is_caster {
            reg.spells_for(&p.game_system, &p.faction_folder).to_vec()
        } else {
            Vec::new()
        };
        let royal_legion = royal_legion_family_of(reg, p, rules_epoch);
        // Rules 3.6 (`EPOCH_73_V36`): the range half reaches every ranged weapon's gates, per
        // member — the table's `shooting_range_bonus(member)` reads the member's own rules.
        if rule_on(rules_epoch, crate::acts::EPOCH_73_V36) && royal_legion.0 > 0.0 {
            for sp in shoot.iter_mut().filter(|sp| sp.range > 0) {
                sp.reach_bonus_in = royal_legion.0;
                sp.reach_bonus_rule = royal_legion.2.clone();
            }
        }

        // WAVE 3 — the family's own registry names for the rules-must-log
        // line, stamped behind the same frozen `EPOCH_6_TABLE_RULES` gate.
    let fa = if rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
        fortified_alias_of(reg, p, rules_epoch)
    } else {
        Default::default()
    };
    // Wave 4 (`rules-wave4-boostbases`) — the Hit & Run Boost band, stamped
    // behind the same FROZEN `EPOCH_6_TABLE_RULES` gate (the sim fold reads
    // the field, the rules-must-log line reads the name).
    let (hnr_move_in, hnr_rule) = hit_and_run_boost_of(reg, p, rules_epoch);
        // Dead-parameter recount 2026-09-15 (family 2) — the forces_hold
        // gate's own switch, the carried Immobile/Artillery entry's
        // `hold_only`, behind the FROZEN `EPOCH_6_TABLE_RULES`. `None` = no
        // carried name with a registry entry — the menu keeps the recorded
        // constant.
        let hold_only = if rule_on(rules_epoch, EPOCH_6_TABLE_RULES) {
            ["Immobile", "Artillery"].iter().find_map(|n| {
                if has_special_rule(&p.special_rules, n)
                    || has_special_rule(&p.item_grants, n)
                {
                    reg.rules_for(&p.game_system)
                        .lookup(&p.faction_folder, n)
                        .map(|e| e.param_b_or("hold_only", true))
                } else {
                    None
                }
            })
        } else {
            None
        };
        let (battleborn_recover_target, battleborn_recover_rule) =
            battleborn_recover_of(reg, p, rules_epoch);
        UnitStatic {
            ctx: ctx_for(reg, p, rules_epoch),
            name: p.name.clone(),
            system: crate::rules::book(&p.game_system).system,
            lent_uses: rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS).then(|| reg.lent_uses(&p.game_system, &p.faction_folder)),
            brace_rule: brace_of(reg, p, rules_epoch).map(|b| b.0).unwrap_or_default(),
            parry_weapons: parry_weapons_of(reg, p, rules_epoch),
            brace_weapons: p.weapons.iter().filter(|w| weapon_has(w, "Brace")).map(|w| w.name.clone()).collect(),
            fortified_alias_name: fa.alias_name,
            fortified_boost_name: fa.boost_name,
            morale_family: banner_family_name(reg, p, rules_epoch),
            hold_only,
            melee_shroud_unmoved: shroud_unmoved(reg, p),
            darkborn: darkborn_choices(reg, p, rules_epoch),
            unmovable: is_unmovable(reg, p),
            rules_epoch,
            shoot,
            melee,
            strafe_shoot,
            indirect_stamp,
            model_count: p.model_count,
            wounds_max: p.wounds_max.clone(),
            quality: p.quality,
            cost: p.cost,
            fearless: if rule_on(rules_epoch, EPOCH_65_MELEE_TRUTH) {
                rule_on_all_models(p, "Fearless")
            } else {
                has_special_rule(&p.special_rules, "Fearless")
            },
            fearless_own: has_special_rule(&p.special_rules, "Fearless"),
            base_radius: p.base_radius,
            is_caster,
            spells,
            caster_group: crate::caster_tokens::is_group(&p.special_rules),
            casts_per_round: if crate::caster_tokens::is_group(&p.special_rules) {
                crate::caster_tokens::income(&p.special_rules, p.model_count, &p.game_system, rules_epoch)
            } else { p.caster_value },
            lends_per_round: if rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) { crate::caster_tokens::lends_value(&p.special_rules) } else { 0 },
            // Wave 4 follow-up (port-spell-accumulator), gated on the FROZEN
            // `EPOCH_7_TABLE_RULES`: a record below 7 keeps the flag off and
            // replays byte-exact.
            spell_accumulator: rule_on(rules_epoch, EPOCH_7_TABLE_RULES)
                && (has_special_rule(&p.special_rules, "Spell Accumulator")
                    || has_special_rule(&p.item_grants, "Spell Accumulator")),
            // Spell Conduit (design #824 §4 PR 2), gated on the FROZEN
            // `EPOCH_8_PLANNER_MENU` — the #838 epoch-8 ruling (a MENU change
            // is a NEW frozen gate): below epoch 8 every field stays inert
            // and the replay is byte-exact.
            spell_conduit: rule_on(rules_epoch, EPOCH_8_PLANNER_MENU)
                && (has_special_rule(&p.special_rules, "Spell Conduit")
                    || has_special_rule(&p.item_grants, "Spell Conduit")),
            spell_conduit_reach_in: unit_param_f(reg, p, "Spell Conduit", "range_in", 12.0),
            spell_conduit_casting_mod: unit_param_i(reg, p, "Spell Conduit", "casting_mod", 1),
            spell_conduit_needs_steady: unit_param_b_or(
                reg, p, "Spell Conduit", "requires_not_shaken", true,
            ),
            // Rules 3.6 (`EPOCH_73_V36`) — Spell Amplifier rides the WEAPON's
            // rule list, so the bearer's own cast target drops by its
            // `casting_mod`. A `special_rules` entry deliberately does not
            // qualify (the row is weapon-borne).
            spell_amplifier_casting_mod: if rule_on(rules_epoch, EPOCH_73_V36)
                && p.weapons
                    .iter()
                    .flat_map(|w| w.rules.iter())
                    .any(|r| base_rule_name(r) == "Spell Amplifier")
            {
                unit_param_i(reg, p, "Spell Amplifier", "casting_mod", 1)
            } else {
                0
            },
            battleborn_active: unit_rule_active(reg, p, "Battleborn")
                && (!rule_on(rules_epoch, EPOCH_73_V36)
                    || most_models_family_on(p, "Battleborn", rules_epoch)),
            steadfast_active: unit_rule_active(reg, p, "Steadfast")
                && (!rule_on(rules_epoch, EPOCH_73_V36)
                    || most_models_family_on(p, "Steadfast", rules_epoch)),
            // Sweep H row Steadfast — the free-clear gate flag: the round-start
            // Shaken clear for Steadfast stays free only BELOW the FROZEN
            // `EPOCH_40_STEADFAST_ROLL`; from 40 the playout rolls the die
            // instead (rollout.rs `battleborn_recovery_roll` off the alias
            // stamp's own arm). A record below 40 keeps `false` and replays
            // the free-clear reading byte-exact.
            steadfast_recovery_rolls: rule_on(rules_epoch, EPOCH_40_STEADFAST_ROLL),
            // Sweep E row Battleborn — the free-clear gate flag: the round-start
            // Shaken clear for a plain "Battleborn" unit stays free only BELOW
            // the FROZEN `EPOCH_43_BATTLEBORN_ROLL`; from 43 the playout rolls
            // the die instead (rollout.rs `battleborn_recovery_roll` off the
            // alias stamp's plain-name arm). A record below 43 keeps `false`
            // and replays the free-clear reading byte-exact.
            battleborn_recovery_rolls: rule_on(rules_epoch, EPOCH_43_BATTLEBORN_ROLL),
            // Battleborn family wave 3 (rules-wave3-battleborn): the four
            // die-roll recover aliases ride the Battleborn primitive; each
            // alias is stamped BY NAME (the census's own-token evidence,
            // mirroring main.gd:`_solo_round_start_recovery_rule`'s alias
            // loop) at the LOWEST `recover_target` it carries — "Vale Oath
            // Boost"'s text recovers on 3+ INSTEAD of only on 4+, so min is
            // the reading. Gated on `EPOCH_6_TABLE_RULES` (frozen at 6, never
            // the literal or `CURRENT_RULES_EPOCH`) so an epoch-5 corpus
            // replay stays byte-exact; from the FROZEN
            // `EPOCH_40_STEADFAST_ROLL` the plain "Steadfast" entry rides the
            // same stamp (sweep H row Steadfast, its OWN `recover_target`),
            // and from the FROZEN `EPOCH_43_BATTLEBORN_ROLL` the plain
            // "Battleborn" entry joins it the same way (sweep E row
            // Battleborn).
            battleborn_recover_target,
            battleborn_recover_rule,
            mend_active: unit_rule_active(reg, p, "Mend"),
            breath_attack_active: unit_rule_active(reg, p, "Breath Attack"),
            // Rules 3.6 named heroes carry "Unique Hero" in place of "Hero"
            // (a Hero for every purpose). No epoch gate: the name is absent
            // from every 3.5 book, so no recorded game changes.
            is_hero: has_special_rule(&p.special_rules, "Hero")
                || has_special_rule(&p.special_rules, "Unique Hero"),
            bounding: bounding_of(reg, p),
            bounding_dice: bounding_boost_dice_of(reg, p, rules_epoch),
            bounding_place: bounding_place_of(reg, p, rules_epoch),
            dash_place: dash_place_pick(reg, p, rules_epoch),
            move_rule_mods: move_rule_mods_of(reg, p, rules_epoch),
            solo_move_grant_mods: solo_move_grant_mods_of(reg, p, rules_epoch),
            royal_legion_range_in: royal_legion.0,
            reach_grants: granted_reach_rules(reg, p, rules_epoch),
            royal_legion_charge_in: royal_legion.1,
            versatile_reach_charge_in: versatile_reach_in(reg, p, "charge_bonus_in", 2.0),
            rapid_charge_grant_in: if rule_on(rules_epoch, EPOCH_66_DISTANCE_TRUTH) {
                reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Rapid Charge")
                    .map_or(0.0, |e| e.param_f("rush_mod", 0.0))
            } else { 0.0 },
            reposition_artillery_active: unit_rule_active(reg, p, "Re-Position Artillery"),
            hit_and_run_active: unit_rule_active(reg, p, "Hit & Run")
                || unit_rule_active(reg, p, "Guerrilla")
                || unit_rule_active(reg, p, "Harassing"),
            // BLOCK C1 — the half pick, solo_controller.gd:9667: credited by
            // each name's OWN literal, never by iterating a shared primitive
            // (the census's trusted-whole trap, #489).
            hit_and_run_shooter_active: unit_rule_active(reg, p, "Hit & Run Shooter"),
            hit_and_run_fighter_active: unit_rule_active(reg, p, "Hit & Run Fighter"),
            // Wave 4 — the Boost band (0.0 = the base 3" const) and the
            // firing name for the battle-log twin.
            hit_and_run_move_in: hnr_move_in,
            hit_and_run_rule: hnr_rule,
            quick_shot_active: unit_rule_active(reg, p, "Quick Shot"),
            cumbersome: unit_rule_active(reg, p, "Cumbersome"),
            second_wind_active: unit_rule_active(reg, p, "Second Wind")
                || unit_rule_active(reg, p, "Inquisitorial Agent")
                || unit_rule_active(reg, p, "Martial Prowess"),
            delayed_action_active: crate::rules::has_special_rule(&p.special_rules, "Delayed Action")
                || crate::rules::has_special_rule(&p.item_grants, "Delayed Action"),
            coordinate_range_in: if unit_rule_active(reg, p, "Coordinate") {
                unit_param_f(reg, p, "Coordinate", "range_in", COORDINATE_RANGE_IN)
            } else {
                0.0
            },
            vengeance_active: unit_rule_active(reg, p, "Vengeance"),
            infiltrating_precision_strike: rule_on(rules_epoch, crate::acts::EPOCH_73_V36)
                && has_special_rule(&p.special_rules, "Infiltrating Precision Strike"),
            ambush_family: ambush_family_of(reg, p, rules_epoch),
            reinforcement: reinforcement_of(reg, p, rules_epoch),
            spawn: spawn_of(reg, p, rules_epoch),
            re_deployment_max_units: re_deployment_max_units_of(reg, p, rules_epoch),
            utility_buffs: utility_buffs_of(reg, p, rules_epoch, &mut unimplemented),
            storm: storm_of(reg, p, rules_epoch),
            reanimation: reanimation_of(reg, p, rules_epoch),
            crossing_attack: crossing_attack_of(reg, p, rules_epoch),
            surprise_attack: surprise_attack_of(reg, p, rules_epoch),
            speed_feat: speed_feat_of(reg, p, rules_epoch),
            precision_feat_hit: feat_latch_stamps(reg, p, rules_epoch).0,
            piercing_feat_ap: feat_latch_stamps(reg, p, rules_epoch).1,
            reckless_piercing: reckless_piercing_of(reg, p, rules_epoch),
            fatigue_debuff: fatigue_debuff_of(reg, p, rules_epoch),
            grounded_speed: grounded_speed_of(reg, p, rules_epoch),
            mind_control: mind_control_of(reg, p, rules_epoch),
            retreating_strikes: retreating_strikes_of(reg, p, rules_epoch),
            ebr: ebr_of(reg, p, rules_epoch),
            teleport: teleport_of(reg, p, rules_epoch),
            growth: growth_of_epoch(reg, p, rules_epoch, &mut unimplemented),
            piercing_tags: piercing_tags_of(reg, p, rules_epoch),
            unimplemented,
        }
    }
}

/// NML-1073 M2-5b — the derived per-unit closure for a profile TABLE, memoised
/// by that table's identity (`Rc::ptr_eq`).
///
/// `ProfileCache` hands back the same `Rc<Profiles>` for as long as the game's
/// dynamic reading holds, so this cache rebuilds `UnitStatic` only on the
/// activation where something actually changed — a hero falling, a spell
/// granting a rule — and never once per activation.
///
/// Bounded on purpose: a long game produces one distinct reading per such
/// event, and `ProfileCache` only ever asks for two of them (the header's and
/// the current one). Slot 0 — the header's table — is never evicted, so a game
/// that returns to its deployment reading finds it still here.
#[derive(Default)]
pub struct StaticsCache {
    entries: Vec<(Rc<Profiles>, Rc<Vec<UnitStatic>>)>,
    /// How many tables were rebuilt (a diagnostic — the cost this cache exists
    /// to keep off the per-activation path).
    pub builds: u64,
    /// The record's `Knobs::rules_epoch` — handed to `UnitStatic::build_for`
    /// so the epoch-gated rule ports stamp on the cache's closures too.
    /// `new()` keeps 0 (the legacy reading every pre-epoch corpus replays);
    /// the host runners that know a fresh record's header take `with_epoch`.
    rules_epoch: u32,
}

impl std::fmt::Debug for StaticsCache {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("StaticsCache")
            .field("entries", &self.entries.len())
            .field("builds", &self.builds)
            .finish()
    }
}

/// Distinct profile tables kept at once. Two is the steady state (the header's
/// and the current reading); the rest is slack for a game that flips back.
const STATICS_CACHE_CAP: usize = 4;

impl StaticsCache {
    pub fn new() -> StaticsCache {
        StaticsCache::default()
    }

    /// The cache for ONE record's epoch — `rules_epoch` is that record's own
    /// `Knobs::rules_epoch` (0 for every header recorded before the field
    /// existed). Replacing a cache mid-record is the caller's business: the
    /// py host rebuilds `self.statics` at every `set_header`.
    pub fn with_epoch(rules_epoch: u32) -> StaticsCache {
        StaticsCache { rules_epoch, ..StaticsCache::default() }
    }

    /// Retune an existing cache to `rules_epoch` — the godot host's path, whose
    /// cache outlives the header it was built empty with. Entries built for a
    /// different epoch are stale by definition and dropped.
    pub fn set_epoch(&mut self, rules_epoch: u32) {
        if self.rules_epoch != rules_epoch {
            self.rules_epoch = rules_epoch;
            self.entries.clear();
        }
    }

    /// The closure for `profiles`, built once per distinct table.
    pub fn get(&mut self, reg: &mut Registries, profiles: &Rc<Profiles>) -> Rc<Vec<UnitStatic>> {
        if let Some((_, s)) = self.entries.iter().find(|(p, _)| Rc::ptr_eq(p, profiles)) {
            return Rc::clone(s);
        }
        let epoch = self.rules_epoch;
        let built: Vec<UnitStatic> =
            profiles.list.iter().map(|p| UnitStatic::build_for(reg, p, epoch)).collect();
        let rc = Rc::new(built);
        self.builds += 1;
        if self.entries.len() >= STATICS_CACHE_CAP {
            self.entries.remove(1); // slot 0 is the header's table — keep it
        }
        self.entries.push((Rc::clone(profiles), Rc::clone(&rc)));
        rc
    }
}

// ------------------------------------------------------------ the AI estimate's unit facts (AiEv.ctx_for) --

/// One member of a joined unit as the table's estimate reads it (`AiEv.ctx_for`): the host or one attached hero, its
/// rules, item grants, system, faction and OPR weapons in `p`, its living model count in `alive`.
#[derive(Debug, Clone)]
pub struct TableMember {
    pub p: Profile,
    pub alive: i64,
}

/// The rule facts of a live unit the table's estimate context carries (`AiEv.ctx_for`'s keys of the same names), read
/// the table's way: the quantifiers count the LIVING host models and each living joined hero as one model at the call.
#[derive(Debug, Default, Clone, PartialEq)]
pub struct TableUnitFacts {
    pub melee_evasion: bool,
    pub fortified: bool,
    pub fortified_over_in: f64,
    /// Guarded OR Versatile Defense's consistently-played def-half (both: +1 Defense when shot or charged from afar).
    pub guarded: bool,
    pub shielded: bool,
    pub brace_models: i64,
    pub parry_dice: i64,
    pub parry_carrier_dice: i64,
    pub regen_target: i64,
    pub regen_target_spell: i64,
    pub aircraft_hit_penalty: i64,
    /// MOR-09: the Valiant-family share of the Banner bonus, the best of the living members (`valiant_bonus_of`).
    pub valiant_bonus: i64,
    /// The best `Morale(X)` rating of the living members (`morale_rating_of`), without the epoch gate of the stamp.
    pub morale_rating: i64,
}

/// `RulesRegistry.unit_rules_of_primitive` with the entry's params and the carried rating: own rules then item grants,
/// one hit per base name, in that order.
fn table_hits(reg: &mut Registries, p: &Profile, primitive: &str) -> Vec<(String, serde_json::Value, i64)> {
    let map = reg.rules_for(&p.game_system);
    let mut seen: Vec<String> = Vec::new();
    let mut out = Vec::new();
    for raw in p.special_rules.iter().chain(p.item_grants.iter()) {
        let n = base_rule_name(raw);
        if n.is_empty() || seen.contains(&n) {
            continue;
        }
        seen.push(n.clone());
        if let Some(e) = map.lookup(&p.faction_folder, &n).filter(|e| e.primitive.as_deref() == Some(primitive)) {
            out.push((n, e.params.clone(), rule_rating(raw, 0)));
        }
    }
    out
}

/// `int(params.get(key, ...))`: a number truncates, a string reads its leading integer the GDScript way ("X" is 0).
fn table_param_i(params: &serde_json::Value, key: &str) -> Option<i64> {
    match params.get(key)? {
        serde_json::Value::String(s) => {
            let t = s.trim();
            let (sign, rest) = match t.strip_prefix('-') { Some(r) => (-1, r), None => (1, t.strip_prefix('+').unwrap_or(t)) };
            Some(sign * rest.chars().take_while(|c| c.is_ascii_digit()).collect::<String>().parse::<i64>().unwrap_or(0))
        }
        v => v.as_f64().map(|f| f as i64),
    }
}

/// Live capture before the cause, movement and casualty adjustments in sim.
/// GF 3.6.1 p. 1, Morale Tests. Alien Hives, Valiant requires most models.
/// War Disciples, Bravery Aura grants a separate +1. The table splits it from
/// epoch 73, while the recorded profile fold keeps its epoch 75 boundary.
pub fn captured_morale(
    reg: &mut Registries, host: &TableMember, heroes: &[TableMember], epoch: u32,
) -> (i64, String) {
    reg.set_rules_epoch(epoch);
    let split = rule_on(epoch, EPOCH_73_V36);
    let (mut banner, mut hold) = (false, false);
    let mut best = (0, String::from("Banner"));
    let mut bravery = (0, String::new());
    let mut rating = 0;
    for member in std::iter::once(host).chain(heroes).filter(|m| m.alive > 0) {
        let mut p = member.p.clone();
        read_picked_grants(reg, &mut p, epoch);
        let p = &p;
        // First source wins ties. Check the named Banner before this member's aliases.
        if unit_rule_active(reg, p, "Banner") {
            banner = true;
            let bonus = unit_param_i(reg, p, "Banner", "morale_bonus", BANNER_MORALE_BONUS);
            if bonus > best.0 {
                best = (bonus, String::from("Banner"));
            }
        }
        for (name, params, _) in table_hits(reg, p, "Banner") {
            if name == "Banner" || (valiant_needs_most(&name, epoch) && !table_on_most(host, heroes, &name)) {
                continue;
            }
            let bonus = table_param_i(&params, "morale_bonus").unwrap_or(0);
            hold |= name == "Hold the Line";
            let source = if split && BRAVERY_FAMILY.contains(&name.as_str()) { &mut bravery } else { &mut best };
            if bonus > source.0 {
                *source = (bonus, name);
            }
        }
        for (_, params, value) in table_hits(reg, p, "Morale") {
            if params.get("rating").and_then(|v| v.as_str()) == Some("X") {
                rating = rating.max(value);
            }
        }
    }
    if banner && hold && rule_on(epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
        best = (best.0 + BANNER_MORALE_BONUS, "Banner + Hold the Line".into());
    }
    let name = match (best.0, bravery.0) {
        (_, 0) => best.1,
        (0, _) => bravery.1,
        _ => format!("{} + {}", best.1, bravery.1),
    };
    (best.0 + bravery.0 + rating, name)
}

/// `AiEv.rule_on_all_models`: every LIVING member carries `rule` (a dead host or hero neither withholds nor grants it).
fn table_on_all(host: &TableMember, heroes: &[TableMember], rule: &str) -> bool {
    let mut found = false;
    for m in std::iter::once(host).chain(heroes.iter()) {
        if m.alive > 0 {
            found = true;
            if !has_special_rule(&m.p.special_rules, rule) {
                return false;
            }
        }
    }
    found
}

/// `AiEv.rule_on_most_models`: a strict majority of the living models, each living hero one model.
fn table_on_most(host: &TableMember, heroes: &[TableMember], rule: &str) -> bool {
    let alive = host.alive;
    let mut with = if has_special_rule(&host.p.special_rules, rule) { alive } else { 0 };
    let mut total = alive;
    for h in heroes.iter().filter(|h| h.alive > 0) {
        total += 1;
        if has_special_rule(&h.p.special_rules, rule) {
            with += 1;
        }
    }
    most_models_of(with, total)
}

/// `AiEv.regen_family_on` / `rule_on_defence_family` / `guarded_family_on` / `most_models_family_on`: most models for
/// the family's names from `EPOCH_73_V36`, else every model.
fn table_family_on(host: &TableMember, heroes: &[TableMember], family: &[&str], rule: &str, rules_epoch: u32) -> bool {
    if rule_on(rules_epoch, EPOCH_73_V36) && family.contains(&rule) {
        table_on_most(host, heroes, rule)
    } else {
        table_on_all(host, heroes, rule)
    }
}

/// Which quantifier `table_rule_on` reads.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TableQuantifier {
    /// Every living member carries the rule.
    All,
    /// A strict majority of the living models, each living joined hero one model (ruling D-MOST).
    Most,
    /// Row MOR-06: most models for the `MOST_MODELS_MOR06` names from `EPOCH_73_V36`, else every model.
    Family,
}

/// The table's "does the unit carry `rule`" read of a joined unit (`host` and its attached `heroes`, dead ones included:
/// the quantifiers skip them). Takedown's unit of [1] passes no heroes. The table asks it through `NmlCore.ev_rule_on_*`.
pub fn table_rule_on(host: &TableMember, heroes: &[TableMember], rule: &str, q: TableQuantifier, rules_epoch: u32) -> bool {
    match q {
        TableQuantifier::All => table_on_all(host, heroes, rule),
        TableQuantifier::Most => table_on_most(host, heroes, rule),
        TableQuantifier::Family => table_family_on(host, heroes, &MOST_MODELS_MOR06, rule, rules_epoch),
    }
}

/// GF Battle Brothers v3.6.1, Battleborn, and Change Disciples, Steadfast.
/// The live tray names the first qualifying rule in table order. The rollout's
/// battleborn_recover_target_of instead prices the lowest threshold across aliases.
pub fn table_round_recovery(
    host: &TableMember, heroes: &[TableMember], epoch: u32, book_empty: bool,
    battleborn: &crate::rules::Entry, steadfast: &crate::rules::Entry,
    aliases: &[(String, crate::rules::Entry)],
) -> Option<(String, i64)> {
    let applies = |name: &str| if rule_on(epoch, crate::acts::EPOCH_73_V36) {
        table_on_most(host, heroes, name)
    } else {
        table_on_all(host, heroes, name)
    };
    let offer = |name: &str, entry: &crate::rules::Entry| {
        (name.to_owned(), entry.param_i("recover_target", crate::combat::BATTLEBORN_RECOVER_TARGET))
    };
    if applies("Battleborn") {
        return Some(offer("Battleborn", battleborn));
    }
    if applies("Steadfast") && has_special_rule(&host.p.special_rules, "Steadfast")
        && (book_empty || steadfast.has_primitive())
    {
        return Some(offer("Steadfast", steadfast));
    }
    let mut offers = aliases.iter().filter(|(name, _)| name != "Battleborn" && name != "Steadfast" && applies(name)).map(|(name, entry)| offer(name, entry));
    // A rule lent once stands last in the list: the better target counts, not the first.
    if rule_on(epoch, crate::acts::EPOCH_199_MARK_GRANTS) { offers.min_by_key(|o| o.1) } else { offers.next() }
}

/// `table_regen_target`: the best wound-ignore target of the unit (0 = none), at the spell threshold when `from_spell`.
fn table_regen_target(reg: &mut Registries, host: &TableMember, heroes: &[TableMember], from_spell: bool, rules_epoch: u32) -> i64 {
    let p = &host.p;
    let v36 = rule_on(rules_epoch, EPOCH_73_V36);
    let regen = if v36 {
        table_family_on(host, heroes, regen_most_models(rules_epoch), "Regeneration", rules_epoch)
    } else {
        has_special_rule(&p.special_rules, "Regeneration")
    };
    let fold = |best: i64, t: i64| if best == 0 { t } else { best.min(t) };
    let mut best = 0;
    if regen || has_special_rule(&p.special_rules, "Medical Training") {
        best = unit_param_i(reg, p, "Regeneration", "ignore_target", REGENERATION_TARGET);
    }
    if table_family_on(host, heroes, regen_most_models(rules_epoch), "Self-Repair", rules_epoch) {
        best = fold(best, unit_param_i(reg, p, "Self-Repair", "ignore_target", SELF_REPAIR_TARGET));
    }
    let key = if from_spell { "ignore_target_spell" } else { "ignore_target" };
    for res in ["Resistance", "Spell Resistance"] {
        if (res == "Resistance" || v36) && table_family_on(host, heroes, regen_most_models(rules_epoch), res, rules_epoch) {
            best = fold(best, unit_param_i(reg, p, res, key, if from_spell { 2 } else { 6 }));
        }
    }
    for (name, params, _) in table_hits(reg, p, "Regeneration") {
        if ["Regeneration", "Self-Repair", "Resistance"].contains(&name.as_str()) {
            continue;
        }
        if params.get("all_models").and_then(|v| v.as_bool()) == Some(true)
            && !table_family_on(host, heroes, regen_most_models(rules_epoch), &name, rules_epoch) {
            continue;
        }
        let v36_key = from_spell && v36 && ["Warding", "Knightborn", "Angelic Blessing"].contains(&name.as_str());
        let target = if v36_key {
            table_param_i(&params, "ignore_target_spell_v36").unwrap_or(2)
        } else {
            table_param_i(&params, key).or_else(|| table_param_i(&params, "ignore_target")).unwrap_or(0)
        };
        if target > 0 && (best == 0 || target < best) {
            best = target;
        }
    }
    best
}

/// The unit-rule leg of the table's Brace cut (the old `AiEv.brace_unit_rule`): the first UNIT rule resolving to the
/// Brace primitive ("Brace in Melee"), `(book name, X)` with X = max(params.rating, carried rating, 1); None without
/// one. The weapon leg stays out; `table_unit_facts` folds this into `brace_models`, the `ev_brace_unit_rule` door
/// answers it per member.
pub fn table_brace_unit_rule(reg: &mut Registries, p: &Profile) -> Option<(String, i64)> {
    table_hits(reg, p, "Brace").into_iter().next()
        .map(|(name, params, rating)| (name, table_param_i(&params, "rating").unwrap_or(0).max(rating).max(1)))
}

/// The table estimate's unit facts (`AiEv.ctx_for`): `host` and its attached `heroes` (dead ones included; the
/// quantifiers skip them), `fatigued` the host's state, at `rules_epoch`. Each field mirrors the table helper that
/// computed it: `melee_evasion_on`, `rule_on_defence_family`, `fortified_over_in`, `guarded_family_on`, `brace_models`,
/// `parry_dice`, `parry_carrier_dice`, `table_regen_target`, `aircraft_hit_penalty`.
pub fn table_unit_facts(reg: &mut Registries, host: &TableMember, heroes: &[TableMember], fatigued: bool, rules_epoch: u32) -> TableUnitFacts {
    reg.set_rules_epoch(rules_epoch);
    let p = &host.p;
    let v36 = rule_on(rules_epoch, EPOCH_73_V36);
    let defence = |rule: &str| table_family_on(host, heroes, &MOST_MODELS_DEFENCE, rule, rules_epoch);
    // melee_evasion_on: the plain family, then (not Fatigued) every other entry on the primitive (Dodge).
    let mut melee_evasion = table_family_on(host, heroes, &MOST_MODELS_MOR06, "Melee Evasion", rules_epoch);
    if !melee_evasion && !fatigued {
        melee_evasion = table_hits(reg, p, "Melee Evasion").into_iter().any(|(name, params, _)| {
            if params.get("most_models").and_then(|v| v.as_bool()) == Some(true) {
                v36 && table_on_most(host, heroes, &name)
            } else {
                table_on_all(host, heroes, &name)
            }
        });
    }
    // `fortified_over_in`: the lowest `over_in` of a Fortified-primitive alias the unit holds (-1 = none).
    let mut fortified_over_in = -1.0;
    for (name, params, _) in table_hits(reg, p, "Fortified") {
        if name == "Fortified" || !defence(&name) {
            continue;
        }
        let t = params.get("over_in").and_then(|v| v.as_f64()).unwrap_or(0.0);
        if fortified_over_in < 0.0 || t < fortified_over_in {
            fortified_over_in = t;
        }
    }
    // `brace_models`: the Impact dice the unit's Brace takes off - the single best Brace(X) of the living members (a Brace
    // weapon, else a unit rule on the primitive); from `EPOCH_166_BRACE_STACKS` the sum of X over the living carriers.
    let mut brace_models = 0;
    if v36 {
        let stacks = rule_on(rules_epoch, EPOCH_166_BRACE_STACKS);
        for m in std::iter::once(host).chain(heroes.iter()).filter(|m| m.alive > 0) {
            // (X, carriers): a Brace weapon's X on the models carrying it, a unit rule's X on every model.
            let mut x = (0, 0);
            if let Some(w) = m.p.weapons.iter().find(|w| weapon_has(w, "Brace")) {
                x = (weapon_rating(w, "Brace").max(1), brace_weapon_carriers(&m.p));
            }
            if let Some((_, rule_x)) = table_brace_unit_rule(reg, &m.p) {
                if rule_x > x.0 {
                    x = (rule_x, m.alive);
                }
            }
            brace_models = if stacks { brace_models + x.0 * x.1.min(m.alive) } else { brace_models.max(x.0) };
        }
    }
    // `parry_dice` / `parry_carrier_dice`: the unit rule's X, else the best melee Parry weapon; the carriers' dice.
    let parry_rated = unit_rule_active(reg, p, "Parry") && unit_rating(&p.special_rules, "Parry") > 0;
    let melee_parry = || p.weapons.iter().filter(|w| w.range <= 0.0);
    let parry_dice = if !v36 {
        0
    } else if parry_rated {
        unit_rating(&p.special_rules, "Parry")
    } else {
        melee_parry().filter(|w| weapon_has(w, "Parry")).map(|w| weapon_rating(w, "Parry").max(1)).max().unwrap_or(0)
    };
    let parry_carrier_dice = if !rule_on(rules_epoch, EPOCH_75_TABLE_FIXES) || parry_rated {
        0
    } else {
        melee_parry().map(|w| weapon_rating(w, "Parry") * w.count.max(1)).sum()
    };
    let aircraft_hit_penalty = if v36 && unit_rule_active(reg, p, "Aircraft") {
        unit_param_i(reg, p, "Aircraft", "target_hit_penalty", 0)
    } else {
        0
    };
    let most = |name: &str| table_on_most(host, heroes, name);
    let (mut valiant_bonus, mut morale_rating) = (0, 0);
    for m in std::iter::once(host).chain(heroes.iter()).filter(|m| m.alive > 0) {
        let mp = &m.p;
        valiant_bonus = valiant_bonus.max(valiant_bonus_with(reg, mp, &mp.special_rules, rules_epoch, most));
        morale_rating = morale_rating.max(morale_rating_of(reg, mp, &mp.special_rules));
    }
    TableUnitFacts {
        melee_evasion,
        fortified: defence("Fortified"),
        fortified_over_in,
        guarded: table_family_on(host, heroes, &MOST_MODELS_GUARDED, "Guarded", rules_epoch)
            || table_family_on(host, heroes, &MOST_MODELS_GUARDED, "Versatile Defense", rules_epoch),
        shielded: defence("Shielded"),
        brace_models,
        parry_dice,
        parry_carrier_dice,
        regen_target: table_regen_target(reg, host, heroes, false, rules_epoch),
        regen_target_spell: table_regen_target(reg, host, heroes, true, rules_epoch),
        aircraft_hit_penalty,
        valiant_bonus,
        morale_rating,
    }
}

/// The Counter facts of a live unit, the one answer the table asks (strike-back prompt, the AI's activation overlay and
/// estimate): `has_counter` (a living member fights with Counter: the rule, its data aliases Counter-Attack / Counter
/// in Melee, or a Counter melee weapon), `strikes_back` (a living member keeps an unspent melee weapon),
/// `strikes_first` (the Counter strike-first switch: from `EPOCH_73_V36` never Fatigued or Shaken, nor without a
/// strike back - GF / AoF 3.6.1 p.2 Counter "May strike first with this weapon when charged, unless this unit is
/// Fatigued", p.1 Shaken "may strike back counting as Fatigued"; the entry's `strikes_first` param, default true) and
/// `counter_models` (the pre-3.6 Impact cut, v3.5.1 p.13 "-1 total Impact rolls per model with Counter": a unit-wide
/// Counter counts every living model, else the Counter melee-weapon copies capped at the living models; 0 from
/// `EPOCH_73_V36`, where Counter cuts no Impact dice).
#[derive(Debug, Default, Clone, PartialEq)]
pub struct TableCounterFacts {
    pub has_counter: bool,
    pub strikes_back: bool,
    pub strikes_first: bool,
    pub counter_models: i64,
}

/// One member for `table_counter_facts`: the host or an attached hero, with the names of its Limited weapons already
/// fired (`unit_properties["limited_used"]`).
#[derive(Debug, Clone)]
pub struct CounterMember {
    pub member: TableMember,
    pub limited_used: Vec<String>,
}

/// The unit names of the Counter rule a member fights with (GF / AoF 3.6.1 p.2; the two data aliases the books print).
const COUNTER_NAMES: [&str; 3] = ["Counter", "Counter-Attack", "Counter in Melee"];

/// See `TableCounterFacts`. `members` lists the host first, then its attached heroes (dead ones too: every fact skips
/// them); `fatigued` and `shaken` are the host's states.
pub fn table_counter_facts(
    reg: &mut Registries, members: &[CounterMember], fatigued: bool, shaken: bool, rules_epoch: u32,
) -> TableCounterFacts {
    reg.set_rules_epoch(rules_epoch);
    let v36 = rule_on(rules_epoch, EPOCH_73_V36);
    let mut f = TableCounterFacts::default();
    for cm in members.iter().filter(|cm| cm.member.alive > 0) {
        let p = &cm.member.p;
        let melee = table_profiles(&p.weapons, TableList::Melee, rules_epoch);
        let hits = table_hits(reg, p, "Counter");
        f.has_counter |= COUNTER_NAMES.iter().any(|n| has_special_rule(&p.special_rules, n))
            || hits.iter().any(|(name, _, _)| name != "Counter")
            || melee.iter().any(|(_, sp)| sp.counter);
        f.strikes_back |= melee.iter().any(|(_, sp)| !crate::limited::is_spent(sp.limited, &cm.limited_used, &sp.name));
        if v36 {
            continue;
        }
        f.counter_models += if let Some((_, params, _)) = hits.first() {
            cm.member.alive * table_param_i(params, "impact_reduction_per_model").unwrap_or(1)
        } else {
            let bearers: i64 = p.weapons.iter()
                .filter(|w| (w.range as i64) <= 0 && weapon_has(w, "Counter"))
                .map(|w| w.count.max(1))
                .sum();
            bearers.min(cm.member.alive) * unit_param_i(reg, p, "Counter", "impact_reduction_per_model", 1)
        };
    }
    f.strikes_first = !(v36 && (fatigued || shaken || !f.strikes_back))
        && members.first().is_none_or(|host| {
            let p = &host.member.p;
            reg.rules_for(&p.game_system).lookup(&p.faction_folder, "Counter")
                .is_none_or(|e| e.param_b_or("strikes_first", true))
        });
    f
}

/// The rule facts of the AI estimate context (`AiEv.ctx_for`): its defense, morale, artillery, offensive, defensive and
/// Counter keys, all read from the live unit the table's way. Each field mirrors a former GDScript direct rule read.
#[derive(Debug, Default, Clone, PartialEq)]
pub struct TableEstimateCtx {
    pub defense: i64,
    pub morale_bonus: i64,
    pub valiant_bonus: i64,
    pub tough: i64,
    pub artillery: bool,
    pub artillery_shooter_over_in: f64,
    pub artillery_shooter_needs_hold: bool,
    pub artillery_target_over_in: f64,
    pub artillery_target_hit_penalty_v36: i64,
    pub artillery_target_most_models: bool,
    pub furious: bool,
    pub fearless: bool,
    pub impact: i64,
    pub heavy_impact: i64,
    pub ravage: i64,
    pub stealth: bool,
    pub evasive: bool,
    pub melee_evasion: bool,
    pub fortified: bool,
    pub fortified_over_in: f64,
    pub guarded: bool,
    pub guarded_charge_over_in: f64,
    pub ranged_shrouding: bool,
    pub shielded: bool,
    pub counter_strikes_first: bool,
    pub brace_models: i64,
    pub parry_dice: i64,
    pub parry_carrier_dice: i64,
    pub regeneration: bool,
    pub regen_target: i64,
    pub regen_target_spell: i64,
    pub aircraft_hit_penalty: i64,
}

/// See `TableEstimateCtx`. `members` lists the host first, then its attached heroes (dead ones included: every fact
/// skips them); `fatigued` and `shaken` are the host's states. Read at `rules_epoch`.
pub fn table_estimate_ctx(
    reg: &mut Registries, members: &[CounterMember], fatigued: bool, shaken: bool, rules_epoch: u32,
) -> TableEstimateCtx {
    reg.set_rules_epoch(rules_epoch);
    let Some(host_cm) = members.first() else { return TableEstimateCtx::default() };
    let host = &host_cm.member;
    let heroes: Vec<TableMember> = members.iter().skip(1).map(|m| m.member.clone()).collect();
    let facts = table_unit_facts(reg, host, &heroes, fatigued, rules_epoch);
    let p = &host.p;
    let v36 = rule_on(rules_epoch, EPOCH_73_V36);
    let (armor, _) = armor_rule(reg, p, rules_epoch);
    let morale_bonus = if v36 {
        captured_morale(reg, host, &heroes, rules_epoch).0 - facts.morale_rating
    } else if unit_rule_active(reg, p, "Banner") {
        unit_param_i(reg, p, "Banner", "morale_bonus", BANNER_MORALE_BONUS)
    } else {
        0
    };
    let counter_strikes_first = table_counter_facts(reg, members, fatigued, shaken, rules_epoch).strikes_first;
    TableEstimateCtx {
        defense: armored_defense(p.defense, armor),
        morale_bonus,
        valiant_bonus: if v36 { facts.valiant_bonus } else { 0 },
        tough: unit_rating(&p.special_rules, "Tough").max(1),
        artillery: has_special_rule(&p.special_rules, "Artillery"),
        artillery_shooter_over_in: if v36 { unit_param_f(reg, p, "Artillery", "shooter_over_in", 0.0) } else { 0.0 },
        artillery_shooter_needs_hold: v36 && unit_param_b_or(reg, p, "Artillery", "shooter_requires_hold", false),
        artillery_target_over_in: if v36 { unit_param_f(reg, p, "Artillery", "target_over_in", 0.0) } else { 0.0 },
        artillery_target_hit_penalty_v36: if v36 { unit_param_i(reg, p, "Artillery", "target_hit_penalty_v36", 1) } else { 0 },
        artillery_target_most_models: v36 && table_on_most(host, &heroes, "Artillery"),
        furious: has_special_rule(&p.special_rules, "Furious"),
        fearless: table_on_all(host, &heroes, "Fearless"),
        impact: unit_rating(&p.special_rules, "Impact"),
        heavy_impact: unit_rating(&p.special_rules, "Heavy Impact"),
        ravage: unit_rating(&p.special_rules, "Ravage"),
        stealth: if v36 { table_on_most(host, &heroes, "Stealth") } else { table_on_all(host, &heroes, "Stealth") },
        evasive: table_family_on(host, &heroes, &MOST_MODELS_MOR06, "Evasive", rules_epoch),
        melee_evasion: facts.melee_evasion,
        fortified: facts.fortified,
        fortified_over_in: facts.fortified_over_in,
        guarded: facts.guarded,
        guarded_charge_over_in: crate::combat::charge_over_in(rules_epoch),
        ranged_shrouding: table_family_on(host, &heroes, &MOST_MODELS_MOR06, "Ranged Shrouding", rules_epoch),
        shielded: facts.shielded,
        counter_strikes_first,
        brace_models: facts.brace_models,
        parry_dice: facts.parry_dice,
        parry_carrier_dice: facts.parry_carrier_dice,
        regeneration: facts.regen_target > 0,
        regen_target: facts.regen_target,
        regen_target_spell: facts.regen_target_spell,
        aircraft_hit_penalty: facts.aircraft_hit_penalty,
    }
}

#[cfg(test)]
#[path = "tests/unit/mod.rs"]
mod tests;
