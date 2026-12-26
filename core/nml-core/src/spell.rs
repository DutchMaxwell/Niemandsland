//! The damage-spell EV that rides the shooting volley while the cast sub-phase
//! seam is OFF: `spell_ev_of`, `spell_ev_from`
//! and `spell_damage_ev_of`, over `AiSpell.spell_facets`
//! (ai_spell.gd:130-167), `effective_ap` (:181-190) and `spell_damage_ev`
//! (:205-235).
//!
//! Scope is the GDScript's own v0 scope, quoted at battle_sim.gd:760-765:
//! DAMAGE spells only, unit-level tokens — the EV helpers here keep the
//! no-boost v0 reading (`cast_success_chance_base`), while the cast
//! sub-phase itself (sim::cast_phase) spends boost tokens from
//! `EPOCH_48_CASTER_BOOST` on, and the OPPOSING casters' interference from
//! `EPOCH_51_CASTER_INTERFERENCE` (the pool's opposing-side mirror).

use crate::acts::rule_on;
use crate::combat::{block_chance_from, deadly_multiplier, deadly_regen_dealt, success_chance, SIX_P};
use crate::rules::Spell;
use crate::unit::Ctx;

/// Spell text controls expiry (GF 3.6.1 Titan Lords, Shock Speed). Only missing text
/// consults the stored fields. An explicit false overrides a stale "once" duration.
pub fn spell_duration(text: &str, once: Option<bool>, duration: &str) -> &'static str {
    let single_use = if text.is_empty() {
        once.unwrap_or(duration == "once")
    } else {
        let lower = text.to_lowercase();
        !lower.contains("until the end of") && lower.contains("next time")
    };
    if single_use { "once" } else { "round" }
}

/// Base cast roll target when the caster has no registry override.
pub const CAST_BASE_TARGET: i64 = 4;

/// Boost and interference reach in inches when the caster has no registry override.
pub const CASTER_BOOST_AURA_IN: f64 = 18.0;

/// The registry `Caster` entry's `boost_per_token=1` (gf common): +1 to the
/// cast roll per token spent (ai_spell.gd:105-107, the table's own fold).
pub const CASTER_BOOST_PER_TOKEN: i64 = 1;

/// `AiSpell.TOKEN_VALUE_EPS` ai_spell.gd:38 — the marginal expected wounds a
/// boost token must buy before the deterministic token economy spends it.
pub const TOKEN_VALUE_EPS: f64 = 0.05;

/// `AiSpell.COIN_FLIP_P` ai_spell.gd:41 — at or below this cast chance the
/// boost economy drops its opportunity-cost floor (see `plan_boost`).
pub const COIN_FLIP_P: f64 = 0.5;

/// `AiSpell.UNPRICED_EFFECT_VALUE` ai_spell.gd:51 — the stand-in value of an
/// effect the EV chain cannot price (a "castable"-status spell, or in the
/// core a buff/debuff pick with no damage arithmetic): strictly positive,
/// small enough to stay under the token floor's break-even.
pub const UNPRICED_EFFECT_VALUE: f64 = 0.01;

/// GF v3.6.1 p.2 Caster and High Elf Fleets, Caster Group. Only the matching
/// book entry can activate a printed rule. A missing map leaves both forms available.
pub fn caster_rule_active(caster: bool, group: bool, empty_book: bool, live_caster: bool, live_group: bool) -> bool {
    (caster && (empty_book || live_caster)) || (group && (empty_book || live_group))
}

/// The caster's side supplies friendly boosts. In solo and co-op only the AI opposes
/// the cast. At a local table each other fielded slot gets one turn, in slot order.
pub fn cast_sides(owner: i64, solo: Option<(i64, i64)>, slots: &[i64]) -> (i64, Vec<i64>) {
    if let Some((human, ai)) = solo {
        return (if owner > 0 { owner } else { human }, vec![ai]);
    }
    let mut foes: Vec<_> = slots.iter().copied().filter(|&s| s > 0 && s != owner).collect();
    foes.sort_unstable();
    foes.dedup();
    (owner, foes)
}

/// `AiSpell.cast_success_chance(0, 0)` ai_spell.gd:112-113 with no tokens on
/// either side — `cast_target` then reduces to the plain base target.
#[inline]
pub fn cast_success_chance_base() -> f64 {
    success_chance(CAST_BASE_TARGET.clamp(2, 6))
}

/// SEAM 1 — the cast target with a live `casting_mod` net folded in, the
/// table's own fold (`main.gd:3416`: `base_target = clampi(base_target -
/// casting_mod, 2, 6)`): a positive net (a friendly Casting Buff,
/// `casting_mod +1`) LOWERS the target and so RAISES the chance; a negative
/// net (Casting Debuff, `casting_mod -1`, or an enemy's "-X to casting
/// rolls") raises the target and lowers the chance. The second argument is
/// the BOOST term (`EPOCH_48_CASTER_BOOST`, sim::cast_phase): +1 per spent
/// token off the target (`AiSpell.cast_target`'s own fold, ai_spell.gd:105-
/// 107), never below the [2,6] clamp. `casting_net == 0, boost_tokens == 0`
/// reduces to exactly `cast_success_chance_base()` — same constant, same
/// clamp. The caller (`sim::cast_phase`) is the one that gates the boost
/// behind its frozen epoch, passing 0 below it — this function does not
/// know about epochs. The interference term rides
/// `cast_success_chance_vs`'s third argument (wave 6,
/// `EPOCH_51_CASTER_INTERFERENCE`).
#[inline]
pub fn cast_success_chance(casting_net: i64, boost_tokens: i64) -> f64 {
    cast_success_chance_vs(casting_net, boost_tokens, 0)
}

/// SEAM 2 (wave 6, port-caster-interference, `EPOCH_51_CASTER_INTERFERENCE`)
/// — the same fold with the INTERFERENCE term, the table's own
/// (`AiSpell.cast_target` ai_spell.gd:102-107): +1 per enemy token ONTO the
/// target (`maxi(interference_tokens, 0)`), one step lower per token for the
/// caster, never past the [2,6] clamp. The caller (`sim::cast_phase`) is the
/// one that gates the counter behind its frozen epoch, passing 0 below it —
/// this function does not know about epochs, like the boost term.
#[inline]
pub fn cast_success_chance_vs(
    casting_net: i64,
    boost_tokens: i64,
    interference_tokens: i64,
) -> f64 {
    success_chance(cast_target(CAST_BASE_TARGET - casting_net, boost_tokens, interference_tokens))
}

/// `AiSpell.cast_target`: the cast roll target from a caster's base target, one step easier per boost token and one
/// harder per interference token (negative counts read 0), clamped to [2, 6]: a natural 1 always fails and a natural 6
/// always succeeds, so no number of tokens makes a cast certain or hopeless.
pub fn cast_target(base_target: i64, boost_tokens: i64, interference_tokens: i64) -> i64 {
    (base_target - boost_tokens.max(0) * CASTER_BOOST_PER_TOKEN + interference_tokens.max(0)).clamp(2, 6)
}

/// Why a planned cast cannot be paid, before any die; the caller keeps its refusal sentences.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CastPaymentError {
    Sum { what: &'static str, want: i64, got: Option<i64> },
    Underpaid { cost: i64, asked: i64 },
    UnknownPayer { key: String },
    Short { key: String, held: i64, asked: i64 },
}

impl CastPaymentError {
    pub fn message(&self, spell: &str, name: impl Fn(&str) -> String) -> String {
        match self {
            Self::Sum { what, want, got } => format!("{spell} has {what} {want} but its payers give {}",
                got.map_or_else(|| "overflow".into(), |n| n.to_string())),
            Self::Underpaid { cost, asked } => format!("{spell} costs {cost} token(s) but the plan asks {asked}"),
            Self::UnknownPayer { key } => format!("{key} is no unit of this game (a payer for {spell})"),
            Self::Short { key, held, asked } => format!("{} holds {held} token(s) but {spell} asks {asked} of it", name(key)),
        }
    }
}

/// GF 3.6.1 pp. 1–2 Caster(X): ordered debits (threshold, boost, interference; zero spends skipped) from the
/// selected payers against `balance`. `lent` = the part of the threshold Spell Accumulators pay (`sim::cast_payers`), the
/// caster pays the rest. Earlier epochs keep the planned threshold even below the spell's cost.
#[allow(clippy::too_many_arguments)] // ordered payer lists and balance are the contract; a struct hides them at each call site
pub fn cast_payment(
    cost: i64, caster: &str, threshold: i64, lent: &[(String, i64)], boost: i64, boost_sources: &[(String, i64)],
    interference: i64, interference_sources: &[(String, i64)], rules_epoch: u32, balance: impl Fn(&str) -> Option<i64>,
) -> Result<Vec<(String, i64)>, CastPaymentError> {
    for (what, want, payers) in [("boost", boost, boost_sources), ("interference", interference, interference_sources)] {
        let given = payers.iter().try_fold(0i64, |acc, p| acc.checked_add(p.1));
        if given != Some(want) {
            return Err(CastPaymentError::Sum { what, want, got: given });
        }
    }
    let own = lent.iter().fold(threshold, |left, (_, n)| left.saturating_sub(*n));
    let pays = std::iter::once((caster.to_string(), own)).chain(lent.iter().cloned())
        .chain(boost_sources.iter().cloned()).chain(interference_sources.iter().cloned());
    let mut left: std::collections::HashMap<String, i64> = std::collections::HashMap::new();
    let mut debits: Vec<(String, i64)> = Vec::new();
    for (key, n) in pays {
        let held = match left.get(&key) {
            Some(v) => *v,
            None => {
                let Some(v) = balance(&key) else { return Err(CastPaymentError::UnknownPayer { key }) };
                left.insert(key.clone(), v);
                v
            }
        };
        if n < 0 || held < n {
            return Err(CastPaymentError::Short { key, held, asked: n });
        }
        left.insert(key.clone(), held - n);
        if n > 0 { debits.push((key, n)); }
    }
    if rule_on(rules_epoch, crate::acts::EPOCH_160_CAST_UNDERPAID) && threshold < cost {
        return Err(CastPaymentError::Underpaid { cost, asked: threshold });
    }
    Ok(debits)
}

/// GF v3.6.1 p.2, Caster(X): "spend as many tokens as the spell's value to try casting". The price of one attempt
/// before the picker or the boost pool opens: the caster's tokens left after paying `threshold` (the spell's value),
/// or `None` when it holds fewer. The left tokens are what the caster itself can still lend to its own boost.
pub fn cast_price(tokens: i64, threshold: i64) -> Option<i64> {
    (tokens >= threshold).then(|| tokens - threshold)
}

/// The ordered spell-token draw across the helpers of a cast (`SoloController._draw_aura_tokens`): each helper pays up
/// to its held tokens, in the caller's list order (nearest-first), until `total` is met. Answers how many tokens each
/// helper pays (0 for a helper that pays nothing). GF / AoF 3.6.1 p.2 Caster(X): "Models within 18\" of the Caster may
/// spend any number of spell tokens at the same time before rolling..."
pub fn draw_aura_tokens(held: &[i64], total: i64) -> Vec<i64> {
    let mut left = total;
    held.iter().map(|&t| {
        if left <= 0 {
            return 0;
        }
        let take = t.min(left);
        if take > 0 {
            left -= take;
        }
        take.max(0)
    }).collect()
}

/// `AiSpell.plan_boost` ai_spell.gd:328-339, ported as-is (the caster side
/// plans its boost BLIND to the counter — the table's own call shape,
/// solo_controller.gd:4363, `plan_boost(boost_value, boost_pool, 0,
/// priced_target)` with the interference argument defaulted;
/// `plan_interference` plans against the committed boost afterwards): spend
/// while the NEXT token's marginal EV — the chance gain times the effect's
/// value — beats `TOKEN_VALUE_EPS`, with the COIN-FLIP CLAUSE dropping the
/// floor to zero while the cast sits at or under `COIN_FLIP_P`. The [2,6]
/// clamp naturally stops the spend once the roll cannot improve.
///
/// `casting_net` is the live fold the ROLL uses (`cast_success_chance`'s own
/// first argument), so the plan prices the table's `priced_target`: a positive
/// net (Spell Amplifier, friendly Casting Buff) already lowers the target and
/// with it the marginal gain of a token. The caller (`sim::cast_phase`) gates
/// the argument behind `EPOCH_73_V36`, passing 0 below it so the old BLIND
/// pricing and every recorded corpus stay byte-exact; this function knows no
/// epochs.
pub fn plan_boost(effect_value: f64, available: i64, casting_net: i64) -> i64 {
    let mut boost = 0i64;
    while boost < available {
        let p_now = cast_success_chance(casting_net, boost);
        let gain = (cast_success_chance(casting_net, boost + 1) - p_now) * effect_value.max(0.0);
        let floor_now: f64 = if p_now <= COIN_FLIP_P { 0.0 } else { TOKEN_VALUE_EPS };
        if gain <= floor_now {
            break;
        }
        boost += 1;
    }
    boost
}

/// `AiSpell.plan_interference` ai_spell.gd:518-527, ported as-is — the
/// OPPOSING casters' deterministic counter-spend against an announced cast
/// worth `effect_value` TO THE CASTER (the same `chosen_ev` the boost priced,
/// solo_controller.gd:4384 — the value of PREVENTING it is the value of
/// landing it), with `boost` the caster side's already-committed boost:
/// spend while the P-reduction per token times the effect's value beats
/// `TOKEN_VALUE_EPS`. The mirror of `plan_boost` WITHOUT the coin-flip
/// clause — the floor never drops on this side (the table's own asymmetry:
/// the clause prices a HELD boost token against a future cast of the same
/// caster, and a counter token has no such future cast of its own). Priced
/// at the cast's own raw EV, so an unpriced cast draws no counter — and the
/// [2,6] clamp stops the spend at 6+.
///
/// `casting_net` is the same live fold the ROLL uses, so the counter prices
/// the table's `priced_target`; the caller (`sim::cast_phase`) passes 0 below
/// `EPOCH_73_V36` to keep the old blind pricing byte-exact.
pub fn plan_interference(effect_value: f64, available: i64, boost: i64, casting_net: i64) -> i64 {
    let mut inter = 0i64;
    while inter < available {
        let gain = (cast_success_chance_vs(casting_net, boost, inter)
            - cast_success_chance_vs(casting_net, boost, inter + 1))
            * effect_value.max(0.0);
        if gain <= TOKEN_VALUE_EPS {
            break;
        }
        inter += 1;
    }
    inter
}

/// `AiSpell.boost_value_of` ai_spell.gd:344-345 — the value plan_boost prices
/// a chosen cast at: its computed EV, or the unpriced stand-in above.
pub fn boost_value_of(effect_value: f64) -> f64 {
    if effect_value > 0.0 {
        effect_value
    } else {
        UNPRICED_EFFECT_VALUE
    }
}

/// `AiSpell.spell_facets` ai_spell.gd:130-167 — the knobs a spell's weapon-rule
/// token list grants. Unknown tokens are a conservative no-op.
#[derive(Debug, Clone, Copy, Default)]
pub struct Facets {
    pub ap: i64,
    pub blast: i64,
    pub deadly: i64,
    pub bane: bool,
    pub shred: bool,
    pub surge: bool,
    pub on6_ap: i64,
    pub ignores_regen: bool,
    /// Rule token that set `ignores_regen` (first match in spell rule order).
    pub ignores_regen_rule: &'static str,
    pub ap_vs_tough3: i64,
    pub ap_vs_tough9: i64,
    pub ap_vs_def3: i64,
    /// Rules 3.6 (`EPOCH_73_V36`): the Destructive token's AP(+1) against a
    /// defender still above half its starting size / Tough value.
    pub ap_vs_above_half: i64,
    /// Rules 3.6 (`EPOCH_73_V36`): Purge's AP(+2) against a shaken or
    /// fatigued defender.
    pub ap_vs_shaken: i64,
    /// Rules 3.6 (`EPOCH_73_V36`): Decimate's Bane against a defender still
    /// above half; created only when its condition holds.
    pub bane_above_half: bool,
    /// Rules 3.6 (`EPOCH_73_V36`): the widened Bane window vs Tough(3)+
    /// (Obliterate); 0 = unset, 5 = successful saves of 5 and 6 re-roll.
    pub bane_tough3_low: i64,
    /// Rules 3.6 (`EPOCH_73_V36`): the widened Bane window against a shaken
    /// or fatigued defender (Reap).
    pub bane_shaken_low: i64,
    /// Rules 3.6 (`EPOCH_73_V36`): the widened Bane window against a
    /// defender at Defense 5-6 (Fragment).
    pub bane_def56_low: i64,
    pub bane_tough9_low: i64,
    pub bane_def46_low: i64,
}

/// Rules 3.6 (`EPOCH_73_V36`) spell-token ratings from
/// `assets/solo/rules_mechanics_{gf,aof}.json` (both systems identical):
/// Purge's `ap_bonus`, and the widened save window the three Bane tokens name.
const PURGE_AP_BONUS: i64 = 2;

/// `AiSpell._rating` ai_spell.gd:170-175 — "AP(2)" -> 2, never negative.
fn rating(rule: &str) -> i64 {
    let (Some(open), Some(close)) = (rule.find('('), rule.find(')')) else {
        return 0;
    };
    if close <= open {
        return 0;
    }
    let inner: String = rule[open + 1..close].chars().filter(|c| *c != '+').collect();
    inner.trim().parse::<i64>().unwrap_or(0).max(0)
}

pub fn spell_facets(weapon_rules: &[String], rules_epoch: u32) -> Facets {
    spell_facets_for(weapon_rules, crate::rules::book("gf"), rules_epoch)
}

pub fn spell_facets_for(weapon_rules: &[String], book: &crate::rules::Book, rules_epoch: u32) -> Facets {
    let mut f = Facets::default();
    let v36 = rule_on(rules_epoch, crate::acts::EPOCH_73_V36);
    let v361 = rule_on(rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS);
    let (widened, tough_thr) = (crate::combat::widened_save_from(rules_epoch), book.tough_threshold_at(rules_epoch));
    for r in weapon_rules {
        let s = r.trim();
        let base = s.split('(').next().unwrap_or("").trim();
        match base {
            "AP" => f.ap = f.ap.max(rating(s)),
            "Blast" => f.blast = rating(s),
            "Deadly" => f.deadly = rating(s),
            "Bane" => {
                f.bane = true;
                f.ignores_regen = true;
                if f.ignores_regen_rule.is_empty() { f.ignores_regen_rule = "Bane"; }
            }
            // A1: Lacerate re-rolls the sixes only; below 72 its `bane` still bypasses (EV below).
            "Lacerate" => f.bane = true,
            "Shred" => f.shred = true,
            "Surge" => f.surge = true,
            "Crack" => f.on6_ap = f.on6_ap.max(2),
            // RENDING_AP_BONUS — ai_spell.gd:152-153. From 73 the token adds
            // AP(+1) against a defender still above half instead.
            "Destructive" => {
                if v36 {
                    let ap = rating(s);
                    f.ap_vs_above_half = f.ap_vs_above_half.max(if ap > 0 { ap } else { 1 });
                } else {
                    f.on6_ap = f.on6_ap.max(4);
                }
            }
            "Hazardous" => f.ap = f.ap.max(4),
            // Rules 3.6 (EPOCH_73_V36) re-pointed the four spell tokens below;
            // the 3.5 arms stay byte-identical under the epoch flag.
            "Fracture" => {
                if v36 {
                    f.on6_ap = f.on6_ap.max(2);
                }
            }
            "Puncture" => {
                if v36 {
                    f.ignores_regen = true;
                    if f.ignores_regen_rule.is_empty() { f.ignores_regen_rule = "Puncture"; }
                    f.ap_vs_def3 = 2;
                }
            }
            "Disintegrate" => {
                f.ignores_regen = true;
                if f.ignores_regen_rule.is_empty() { f.ignores_regen_rule = "Disintegrate"; }
                if v36 {
                    if tough_thr >= 9 { f.ap_vs_tough9 = f.ap_vs_tough9.max(2); }
                    else { f.ap_vs_tough3 = f.ap_vs_tough3.max(2); }
                } else {
                    f.ap_vs_def3 = 2;
                }
            }
            "Shatter" => {
                if v36 {
                    f.on6_ap = f.on6_ap.max(3);
                } else {
                    f.ap_vs_tough3 = 2;
                }
            }
            "Tear" => f.ap_vs_tough9 = 4,
            // Rules 3.6 (`EPOCH_73_V36`) — the nine spell tokens of the new
            // weapon family. Five are priced here; the three arms above the
            // `_` stay explicit no-ops (never a guessed value):
            //   Pierce / Smash — `over_half_range` needs a cast distance,
            //                    which the spell EV context does not carry.
            //   Demolish       — `near_terrain` is deliberately unknown in
            //                    the spell EV; its Ignore Cover is moot (the
            //                    spell save already ignores Cover).
            //   Scourge        — phantom wounds feed the shooting-morale
            //                    trigger and the melee tally, never damage.
            "Pierce" | "Smash" => {}
            "Demolish" => {}
            "Scourge" => {}
            "Purge" if v36 => f.ap_vs_shaken = PURGE_AP_BONUS,
            "Decimate" if v36 => f.bane_above_half = true,
            "Obliterate" if v36 => {
                if tough_thr >= 9 { f.bane_tough9_low = widened; } else { f.bane_tough3_low = widened; }
                f.ignores_regen = true;
                if f.ignores_regen_rule.is_empty() { f.ignores_regen_rule = "Obliterate"; }
            }
            "Reap" if v36 => f.bane_shaken_low = widened,
            "Fragment" if v36 => if v361 { f.bane_def46_low = widened; } else { f.bane_def56_low = widened; },
            _ => {}
        }
    }
    f
}

fn spell_cond(def: &Ctx, condition: &str, threshold: i64) -> bool {
    let spec = crate::unit::CondAp { condition: condition.into(), threshold, ..Default::default() };
    crate::combat::cond_met(&spec, &crate::combat::CondApTarget::of(def, 0.0), false, 0.0, false)
}

/// `AiSpell.effective_ap` ai_spell.gd:181-190.
pub fn effective_ap(f: &Facets, def: &Ctx) -> i64 {
    let mut ap = f.ap;
    if f.ap_vs_tough3 > 0 && spell_cond(def, "vs_tough_ge", 3) { ap += f.ap_vs_tough3; }
    if f.ap_vs_tough9 > 0 && spell_cond(def, "vs_tough_ge", 9) { ap += f.ap_vs_tough9; }
    if f.ap_vs_def3 > 0 && spell_cond(def, "vs_armor", 3) { ap += f.ap_vs_def3; }
    if def.above_half_strength { ap += f.ap_vs_above_half; }
    if def.shaken_or_fatigued { ap += f.ap_vs_shaken; }
    ap
}

/// Rules 3.6 (`EPOCH_73_V36`) — the Bane window the spell's token list opens
/// against THIS defender. `(bane, from)`: `from` 6 is the base sixes-only leg.
pub fn bane_window(f: &Facets, def: &Ctx) -> (bool, i64) {
    let mut bane = f.bane;
    let mut from = 6i64;
    if f.bane_above_half && def.above_half_strength { bane = true; }
    for (low, cond, thr) in [
        (f.bane_tough3_low, "vs_tough_ge", 3), (f.bane_tough9_low, "vs_tough_ge", 9),
        (f.bane_shaken_low, "shaken_or_fatigued", 0), (f.bane_def56_low, "def_5_6", 0),
        (f.bane_def46_low, "def_4_6", 0),
    ] {
        if low > 1 && spell_cond(def, cond, thr) { bane = true; from = from.min(low); }
    }
    (bane, from)
}

/// `AiSpell.spell_damage_ev` ai_spell.gd:205-235 — a spell has no to-hit roll,
/// and its saves ignore BOTH Shielded and Cover (the raw Defense of the ctx).
pub fn spell_damage_ev(hits: i64, def: &Ctx, f: &Facets) -> f64 {
    if hits <= 0 {
        return 0.0;
    }
    let mut h = hits as f64;
    if f.surge {
        h += (hits as f64) * SIX_P;
    }
    let mut six_hits = if f.on6_ap > 0 { (hits as f64) * SIX_P } else { 0.0 };
    if f.blast > 1 {
        h *= f.blast.clamp(1, def.models.max(1)) as f64;
    }
    six_hits = six_hits.min(h);
    let defense = def.defense - i64::from(def.grounded_defense && def.beside_terrain());
    let (bane, bane_from) = bane_window(f, def);
    let ap = effective_ap(f, def);
    let mut unsaved = (h - six_hits) * (1.0 - block_chance_from(defense, ap, bane, bane_from))
        + six_hits * (1.0 - block_chance_from(defense, ap + f.on6_ap, bane, bane_from));
    let deadly_cap = def.tough.max(1);
    let deadly_unsaved = unsaved; // A4: the raw unsaved count, before ×X
    if f.deadly > 0 {
        unsaved *= deadly_multiplier(f.deadly, deadly_cap) as f64;
    }
    if f.shred {
        unsaved += h * SIX_P;
    }
    // A1 (`EPOCH_72_PLAYTEST_RULES`): only Bane / Disintegrate bypass; below 72 Lacerate's `bane` did too.
    if def.regeneration && def.regen_target_spell > 0 {
        // Block B10 — the SPELL-wound leg reads the spell twin
        // (the table's `from_spell` flag in `unit::table_regen_target`): a whole-unit
        // Resistance carrier ignores on `ignore_target_spell` (2+), every
        // other unit repeats `regen_target` (ctx_for always writes both).
        let keep = crate::combat::wound_kept(def, def.regen_target_spell, f.ignores_regen || (f.bane && !def.playtest_rules));
        unsaved *= keep;
        // A4 (`EPOCH_72_PLAYTEST_RULES`, ai_spell.gd): all X wounds are rolled before the cap.
        if keep < 1.0 && def.playtest_rules && f.deadly > deadly_cap {
            unsaved += deadly_unsaved * (deadly_regen_dealt(f.deadly, deadly_cap, keep) - deadly_cap as f64 * keep);
        }
    }
    unsaved
}

/// `spell_damage_ev_of` prices damage spells using hits, target count and weapon facets.
pub fn spell_damage_ev_of(sp: &Spell, def: &Ctx, rules_epoch: u32) -> f64 {
    spell_damage_ev_for(sp, def, crate::rules::book("gf"), rules_epoch)
}

pub fn spell_damage_ev_for(sp: &Spell, def: &Ctx, book: &crate::rules::Book, rules_epoch: u32) -> f64 {
    if sp.effect_kind != "damage" { return 0.0; }
    spell_damage_ev(sp.effect_hits * sp.target_count.max(1), def, &spell_facets_for(&sp.weapon_rules, book, rules_epoch))
}

/// `spell_ev_from` — the best affordable
/// DAMAGE spell in range; returns (ev, cost). Ties keep the FIRST spell
/// (strict `>`), which is why the book order of the list is rule data.
pub fn spell_ev_from(spells: &[Spell], tokens: i64, def: &Ctx, d: f64, rules_epoch: u32) -> (f64, i64) {
    spell_ev_from_for(spells, tokens, def, d, crate::rules::book("gf"), rules_epoch)
}

pub fn spell_ev_from_for(
    spells: &[Spell], tokens: i64, def: &Ctx, d: f64, book: &crate::rules::Book, rules_epoch: u32,
) -> (f64, i64) {
    let mut best_ev = 0.0f64;
    let mut best_cost = 0i64;
    for e in spells {
        if e.status == "unmodeled" || e.effect_kind != "damage" || e.threshold > tokens || d > e.range_in + 0.001 {
            continue;
        }
        let ev = cast_success_chance_base() * spell_damage_ev_for(e, def, book, rules_epoch);
        if ev > best_ev {
            best_ev = ev;
            best_cost = e.threshold;
        }
    }
    (best_ev, best_cost)
}

/// `BattleSim.spell_ev_of` battle_sim.gd:766-773 — zeros unless the caster has
/// tokens left AND `GameUnit.is_caster()` (game_unit.gd:374-377).
pub fn spell_ev_of(is_caster: bool, spells: &[Spell], tokens: i64, def: &Ctx, d: f64, rules_epoch: u32) -> (f64, i64) {
    spell_ev_of_for(is_caster, spells, tokens, def, d, crate::rules::book("gf"), rules_epoch)
}

pub fn spell_ev_of_for(
    is_caster: bool, spells: &[Spell], tokens: i64, def: &Ctx, d: f64, book: &crate::rules::Book, rules_epoch: u32,
) -> (f64, i64) {
    if tokens <= 0 || !is_caster { return (0.0, 0); }
    spell_ev_from_for(spells, tokens, def, d, book, rules_epoch)
}

/// `AiSpell.official_pick_order` ai_spell.gd:305-312 — the book list rotated by
/// the D3 face plus the caster's rating, then walked in order.
pub fn official_pick_order(list_size: usize, d3: i64, caster_x: i64) -> Vec<usize> {
    if list_size == 0 {
        return Vec::new();
    }
    let start = ((d3.clamp(1, 3) + caster_x.max(0) - 1) as usize) % list_size;
    (0..list_size).map(|i| (start + i) % list_size).collect()
}

/// EPOCH 52 UTILITY SPELLS (CASTER_SEAM_2026-09-14.md row 5 + port 3) — one
/// utility-kind spell archetype the sim has an arithmetic for. The committed
/// maps carry every utility instance as the bare `{"kind": "utility"}` (the
/// export grammar parsed the assignment clause but no effect shape), so the
/// mapping keys on the exact spell NAME; the effects were grouped off the
/// pinned army-book texts. 47 of the 56 castable instances land; the 9 that
/// stay skipped (Berserker Frenzy, Furious Frenzy, Coordinated Aggression,
/// Deep Hypnosis, Seductive Invocation) have no read side in this sim. From
/// `EPOCH_169_MORALE_TEST_SPELLS` Deep Hypnosis and Seductive Invocation
/// land too (`PushOnFailedMorale`, `on_at`), from `EPOCH_170_MARKED_TARGET_SPELLS`
/// Coordinated Aggression, and from `EPOCH_182_GFF_MELEE_MARK` Berserker
/// Frenzy (`MarkVs`); Furious Frenzy still skips.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum UtilityArchetype {
    /// "counts as being in Difficult/Dangerous Terrain once (next time the
    /// effect would apply)" — the unit-level terrain-debuff grant the move
    /// path already folds (`mods::granted_terrain_debuff`, EPOCH_27).
    TerrainHazard { dangerous: bool },
    /// "must take a morale test. If failed, it becomes fatigued" — the flag
    /// `tray_fatigue_debuff` writes on the tray; the expectation path stamps
    /// it at cast success (the Quality die is not re-rolled here, the same
    /// land-whole shape every spell grant rides).
    FatigueOnFailedMorale,
    /// the target's OWN attacks gain/lose flat AP ("get/lose AP(+1) ... once")
    /// — a `Role::Ap` ledger record, folded by `ctx_live`'s ap_mod net and
    /// dice's `att.ap_mod`.
    ApOwn { ap: i64, scope: &'static str },
    /// Deep Hypnosis / Seductive Invocation: after a failed Morale Test the caster may move the target up to 6" in a
    /// straight line in any direction; a unit can be moved this way only once per round. The Mind Control test and push
    /// (`sim::mind_control_on`) run on the tray; the expectation path lands the Shaken whole at cast success and
    /// declines the optional push. From `EPOCH_169_MORALE_TEST_SPELLS` only (`on_at`).
    PushOnFailedMorale { move_in: i64 },
    /// GF / GFF / AoF / AoFS v3.6.1 ("Shifting Form", "Aether-Cloud Rune",
    /// "Burn the Heretic"): enemy unit loses `tokens` spell tokens in total
    /// (host first, then living joined heroes in join order, floor 0); the
    /// target may not spend those `tokens` spell tokens to prevent the effect.
    TokenDrain { tokens: i64 },
    /// Pick up to two enemy units; friendly units get <grant> on their weapons (shooting) against them once
    /// — an attackers-side once-record on the picked unit, read by the next friendly volley against it and spent by that
    /// exchange (`EPOCH_170_MARKED_TARGET_SPELLS`).
    MarkVs { grant: &'static str },
}

/// The grant Coordinated Aggression's mark hands a volley against the marked unit: the Piercing Shooting mark's own
/// "AP(+1) when shooting" record, so the volley's existing AP leg reads it.
pub const MARK_AP_SHOOTING: &str = "AP(+1) when shooting";
/// The grant Ancestral Guidance's mark hands a volley against the marked unit: its weapons shoot as Indirect weapons.
/// Its own name, so the older sight-only "Indirect" mark reader (`mods::granted_vs(.., "Indirect")`) never reads it.
pub const MARK_INDIRECT_WEAPONS: &str = "Indirect weapons";
/// The grant Berserker Frenzy's mark hands the next friendly melee against the marked unit: AP(+1) once. A key of its
/// own, so the epoch-94 Piercing Fighting Mark reader (`mods::granted_vs_exact(.., "AP(+1) in melee")`) never reads it
/// as well and the melee gets one AP step, not two.
pub const MARK_AP_MELEE: &str = "AP(+1) in melee against";

/// The epoch a marked-target `grant` lands from: `EPOCH_182_GFF_MELEE_MARK` for the melee mark, else
/// `EPOCH_170_MARKED_TARGET_SPELLS`. The one gate for the archetype's activation and for `marked_target_grant`.
pub fn mark_since_epoch(grant: &str) -> u32 {
    if grant == MARK_AP_MELEE { crate::acts::EPOCH_182_GFF_MELEE_MARK } else { crate::acts::EPOCH_170_MARKED_TARGET_SPELLS }
}

/// The attack a marked-target `grant` is read and spent by: "melee" for the melee mark, "shooting" for the others.
pub fn mark_scope(grant: &str) -> &'static str {
    if grant == MARK_AP_MELEE { "melee" } else { "shooting" }
}

impl UtilityArchetype {
    /// The friendly-utility pick takes the caster's unit (the buff
    /// convention); the enemy-utility pick takes the nearest enemy (a utility
    /// prices at EV 0, the debuff convention).
    pub fn friendly(self) -> bool {
        matches!(self, UtilityArchetype::ApOwn { ap: 1.., .. })
    }

    /// Does this archetype land at `rules_epoch` on the tray and expectation paths? Every archetype from
    /// `EPOCH_52_UTILITY_SPELLS` (the callers' own gate) except the morale-test push and the melee mark, which wait for
    /// their own `since_epoch` (`EPOCH_169_MORALE_TEST_SPELLS`, `EPOCH_182_GFF_MELEE_MARK`).
    pub fn on_at(self, rules_epoch: u32) -> bool {
        match self {
            UtilityArchetype::PushOnFailedMorale { .. } => crate::acts::rule_on(rules_epoch, self.since_epoch()),
            // The melee mark waits for its own gate here too; the epoch-170 marks keep the callers' gate as before.
            UtilityArchetype::MarkVs { grant } if grant == MARK_AP_MELEE => crate::acts::rule_on(rules_epoch, self.since_epoch()),
            _ => true,
        }
    }

    /// The epoch at which this utility archetype activates.
    pub fn since_epoch(self) -> u32 {
        match self {
            UtilityArchetype::TokenDrain { .. } => crate::acts::EPOCH_168_SPELL_TOKEN_DRAIN,
            UtilityArchetype::PushOnFailedMorale { .. } => crate::acts::EPOCH_169_MORALE_TEST_SPELLS,
            UtilityArchetype::MarkVs { grant } => mark_since_epoch(grant),
            _ => crate::acts::EPOCH_52_UTILITY_SPELLS,
        }
    }

    /// The rules-must-log line's archetype label.
    pub fn label(self) -> &'static str {
        match self {
            UtilityArchetype::TerrainHazard { dangerous: false } => "difficult-terrain mark",
            UtilityArchetype::TerrainHazard { dangerous: true } => "dangerous-terrain mark",
            UtilityArchetype::FatigueOnFailedMorale => "fatigue",
            UtilityArchetype::ApOwn { .. } => "attacker-side AP record",
            UtilityArchetype::PushOnFailedMorale { .. } => "Shaken (failed Morale Test)",
            UtilityArchetype::TokenDrain { .. } => "spell token loss",
            UtilityArchetype::MarkVs { .. } => "mark for friendly attackers",
        }
    }
}

/// The per-effect table (exact spell-name comparison, the committed map's own
/// spellings). `None` = the kind filter keeps skipping the name.
pub fn utility_archetype_of(name: &str) -> Option<UtilityArchetype> {
    match name {
        "Aura of Pestilence" | "Desert Storm" => {
            Some(UtilityArchetype::TerrainHazard { dangerous: false })
        }
        "Cursed Stride" | "Summoned Vipers" => {
            Some(UtilityArchetype::TerrainHazard { dangerous: true })
        }
        "Terrifying Fury" | "Searing Heat" => Some(UtilityArchetype::FatigueOnFailedMorale),
        // Up to three friendly units within 18" get AP(+1) in melee once, or AP(1) when attacking once;
        // the committed map carries the book's own "Psy-Emowerment" spelling and the parser
        // accepts both spellings.
        "Elemental Form" => Some(UtilityArchetype::ApOwn { ap: 1, scope: "melee" }),
        "Psy-Emowerment" | "Psy-Empowerment" => Some(UtilityArchetype::ApOwn { ap: 1, scope: "" }),
        // Up to two enemy units within 18" lose AP(1) when shooting once — the Piercing Debuff shape.
        // Same `ApOwn` shape with a negative AP.
        "Corrode Weapons" => Some(UtilityArchetype::ApOwn { ap: -1, scope: "shooting" }),
        // Deep Hypnosis / Seductive Invocation: a failed Morale Test lets the caster move the target up to 6" in a straight
        // line in any direction (GF Soul-Snatcher Cults, AoF Vampiric Undead v3.6.1).
        "Deep Hypnosis" | "Seductive Invocation" => Some(UtilityArchetype::PushOnFailedMorale { move_in: 6 }),
        // GF / GFF / AoF / AoFS / AoFR (from PENDING_EPOCH_AOFR_SPELLS) v3.6.1: utility spells that drain 2 spell tokens.
        "Shifting Form" | "Aether-Cloud Rune" | "Burn the Heretic" => Some(UtilityArchetype::TokenDrain { tokens: 2 }),
        // GF v3.6.1 DAO Union / AoF v3.6.1 Dragon Empire: two enemy units within 18" in sight get a
        // once-record: friendly shooting against them gets AP(1) / Indirect.
        "Coordinated Aggression" => Some(UtilityArchetype::MarkVs { grant: MARK_AP_SHOOTING }),
        "Ancestral Guidance" => Some(UtilityArchetype::MarkVs { grant: MARK_INDIRECT_WEAPONS }),
        // GF: Firefight v3.6.1 Berserker Clans: up to two enemy units in sight within 18"; the next friendly melee against
        // each gets AP+1, once (only the gff map carries the name; AoF: Skirmish's Furious Frenzy stays off).
        "Berserker Frenzy" => Some(UtilityArchetype::MarkVs { grant: MARK_AP_MELEE }),
        _ => None,
    }
}

/// Spell tokens drained by a utility spell at `rules_epoch` (0 for aofr 3.5 debuffs below PENDING_EPOCH_AOFR_SPELLS or below gate).
pub fn token_drain_of(name: &str, effect_kind: &str, rules_epoch: u32) -> i64 {
    match (effect_kind == "utility").then(|| utility_archetype_of(name)).flatten() {
        Some(a @ UtilityArchetype::TokenDrain { tokens }) if rule_on(rules_epoch, a.since_epoch()) => tokens,
        _ => 0,
    }
}

/// Whether the tray cast (`sim::tray_cast`, the engine-play activation) resolves a landed `effect_kind` spell itself at
/// `rules_epoch`, so the table must not ask the player to apply it by hand. Every archetype answers from the gate its own
/// effect lands by; an unmapped utility keeps the table's manual note.
pub fn tray_resolves_utility(name: &str, effect_kind: &str, rules_epoch: u32) -> bool {
    match (effect_kind == "utility").then(|| utility_archetype_of(name)).flatten() {
        Some(UtilityArchetype::TokenDrain { .. }) => token_drain_of(name, effect_kind, rules_epoch) > 0,
        Some(a @ UtilityArchetype::PushOnFailedMorale { .. }) => a.on_at(rules_epoch),
        Some(UtilityArchetype::MarkVs { .. }) => !marked_target_grant(name, rules_epoch).is_empty(),
        Some(UtilityArchetype::TerrainHazard { .. }) => !terrain_mark_of(name, rules_epoch).is_empty(),
        Some(UtilityArchetype::FatigueOnFailedMorale) => rule_on(rules_epoch, crate::acts::EPOCH_185_TRAY_FATIGUE_TEST),
        Some(UtilityArchetype::ApOwn { .. }) => utility_ap_once(name, rules_epoch).is_some(),
        None => false,
    }
}

/// Splits a unit-wide loss of `drain` spell tokens host-first across living casters, floor 0.
pub fn token_drain_split(held: &[i64], drain: i64) -> Vec<i64> { draw_aura_tokens(held, drain) }

/// SEAM 1 (Utility Buff, docs/archive/plans/UTILITY_BUFF_SEAMS_2026-09-05.md §1): the caster's casting net over its chain (itself,
/// then the unit it joined; each with its records and its rounded spell-side snapshot slot, `EPOCH_62_CASTING_MOD`) plus
/// the weapon-borne Spell Amplifier of the caster itself (MOR-15, stamped from `EPOCH_73_V36`). Below
/// `EPOCH_6_TABLE_RULES` it is 0: the recorded corpora before it cast on the flat base. Rules-must-log: each
/// contributing record names itself under `NML_TRACE_RULES`. The sim's cast (`sim::casting_net_of`) and the table
/// (`NmlCore.casting_net`) both ask here.
pub fn casting_net(caster: &str, chain: &[(&[crate::mods::LiveMod], i64)], amplifier: i64, rules_epoch: u32) -> i64 {
    if !rule_on(rules_epoch, crate::acts::EPOCH_6_TABLE_RULES) {
        return 0;
    }
    let mut net = 0;
    let say = |m: i64, net: i64, rule: &str| {
        crate::sim::trace_rule("cast", rule, &format!("{m:+} to {caster}'s cast target (casting_net now {net})"));
    };
    for (k, &(records, snapshot)) in chain.iter().enumerate() {
        // The caster comes first in the chain: a record picked for one model of its unit is that model's alone.
        for r in records.iter().filter(|r| (k == 0 || !r.model) && crate::mods::matches(r, crate::mods::Role::Casting, false)) {
            net += r.casting_mod;
            say(r.casting_mod, net, "Casting modifier");
        }
        if snapshot != 0 {
            net += snapshot;
            say(snapshot, net, "Casting modifier");
        }
    }
    if amplifier != 0 {
        net += amplifier;
        say(amplifier, net, "Spell Amplifier");
    }
    net
}

/// The cast roll's base target after the casting net: unchanged at a net of 0, else moved by it within 2+..6+
/// (GF / AoF Core Rules v3.6.1, Caster(X): "on 4+ resolve the spell's effect"; a roll target stays between 2+ and 6+).
pub fn cast_base_target(base: i64, net: i64) -> i64 {
    if net != 0 { (base - net).clamp(2, 6) } else { base }
}

/// `EPOCH_184_TRAY_TERRAIN_MARK`: the terrain a landed Cursed Stride / Summoned Vipers ("Dangerous Terrain") or Aura of
/// Pestilence / Desert Storm ("Difficult Terrain") makes the picked unit count as being in once, "" otherwise. The one answer
/// for the core's tray cast and the table's record (`NmlCore.terrain_mark`).
pub fn terrain_mark_of(spell: &str, rules_epoch: u32) -> &'static str {
    match utility_archetype_of(spell) {
        Some(UtilityArchetype::TerrainHazard { dangerous }) if rule_on(rules_epoch, crate::acts::EPOCH_184_TRAY_TERRAIN_MARK) => {
            if dangerous { "Dangerous Terrain" } else { "Difficult Terrain" }
        }
        _ => "",
    }
}

/// `EPOCH_186_TRAY_AP_ONCE`: the own-weapon AP once-record (AP step, scope) a landed Corrode Weapons, Elemental Form or
/// Psy-Emowerment leaves on each picked unit at `rules_epoch`, `None` otherwise. The one number source for the core's tray cast
/// and the table's record (`NmlCore.utility_ap_once`).
pub fn utility_ap_once(spell: &str, rules_epoch: u32) -> Option<(i64, &'static str)> {
    match utility_archetype_of(spell) {
        Some(UtilityArchetype::ApOwn { ap, scope }) if rule_on(rules_epoch, crate::acts::EPOCH_186_TRAY_AP_ONCE) => Some((ap, scope)),
        _ => None,
    }
}

/// The interned name of an own-weapon AP spell (`Ctx::spell_ap_name`, `Ctx` is `Copy`), "" for any other name.
pub fn utility_ap_name(spell: &str) -> &'static str {
    ["Corrode Weapons", "Elemental Form", "Psy-Emowerment", "Psy-Empowerment"].into_iter()
        .find(|n| *n == spell && matches!(utility_archetype_of(n), Some(UtilityArchetype::ApOwn { .. }))).unwrap_or("")
}

/// The rule a landed marked-target spell hands friendly attackers of the picked unit, "" when `spell` is none or the record's
/// epoch is below the grant's own gate (`mark_since_epoch`). The one answer for the sim's cast, the core's tray cast and the table's
/// record (`NmlCore.marked_target_grant`), so all three place the same attackers-side once-record.
pub fn marked_target_grant(spell: &str, rules_epoch: u32) -> &'static str {
    match utility_archetype_of(spell) {
        Some(UtilityArchetype::MarkVs { grant }) if rule_on(rules_epoch, mark_since_epoch(grant)) => grant,
        _ => "",
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn caster_preflight_keeps_separate_book_entries_and_ordered_opponents() {
        assert!(caster_rule_active(false, true, true, false, false));
        assert!(!caster_rule_active(false, true, false, true, false));
        assert!(caster_rule_active(true, false, false, true, false));
        assert_eq!(cast_sides(2, None, &[3, 0, 3, 1, 2]), (2, vec![1, 3]));
        assert_eq!(cast_sides(0, Some((1, 3)), &[]), (1, vec![3]));
    }

    /// GF v3.6.1 p.2 Caster: one token short refuses, an exact pool leaves nothing to lend, a spare token stays.
    #[test]
    fn cast_price_refuses_one_short_and_leaves_the_rest() {
        assert_eq!(cast_price(1, 2), None);
        assert_eq!(cast_price(2, 2), Some(0));
        assert_eq!(cast_price(3, 1), Some(2));
        assert_eq!(cast_price(0, 0), Some(0));
    }

    #[test]
    fn spell_duration_prefers_print_over_flags_and_round_over_next_time() {
        assert_eq!(spell_duration("NeXt TiMe it applies", Some(false), "round"), "once");
        assert_eq!(spell_duration("Next time UNTIL THE END OF the round", Some(true), "once"), "round");
        assert_eq!(spell_duration("Target takes hits", Some(true), "once"), "round");
        assert_eq!(spell_duration(" ", Some(true), "once"), "round");
        assert_eq!(spell_duration("", Some(false), "once"), "round");
        assert_eq!(spell_duration("", Some(true), "round"), "once");
        assert_eq!(spell_duration("", None, "once"), "once");
        assert_eq!(spell_duration("", None, "Once"), "round");
        assert_eq!(spell_duration("", None, ""), "round");
    }

    /// Block B10 — the SPELL-wound regeneration leg reads
    /// `Ctx.regen_target_spell` (the counterpart of `from_spell=true` in
    /// `unit::table_regen_target`), not `regen_target`. A whole-unit Resistance carrier
    /// (regen 6+ normal / 2+ vs spells) therefore takes far fewer unsaved
    /// SPELL wounds than a plain 6+ regeneration target. RED (read
    /// `regen_target` here instead): the carrier's unsaved climbs to the
    /// 6+ value and the inequality below flips to equality.
    #[test]
    fn spell_wounds_ignore_on_the_spell_twin_not_the_plain_target() {
        let carrier = Ctx { defense: 4, regeneration: true, regen_target: 6, regen_target_spell: 2, ..Default::default() };
        let plain_six = Ctx { defense: 4, regeneration: true, regen_target: 6, regen_target_spell: 6, ..Default::default() };

        let f = spell_facets(&[], crate::acts::CURRENT_RULES_EPOCH);
        let carrier_unsaved = spell_damage_ev(10, &carrier, &f);
        let six_unsaved = spell_damage_ev(10, &plain_six, &f);

        assert!(
            carrier_unsaved < six_unsaved,
            "the 2+ spell leg must beat the 6+ plain leg: {carrier_unsaved} vs {six_unsaved}"
        );
        // 10 hits into Defense 4, AP 0 -> 5 unsaved before regeneration;
        // a 2+ leg ignores 5/6 of them, leaving 5/6.
        assert!((carrier_unsaved - 5.0 / 6.0).abs() < 1e-9, "2+ ignores 5/6: {carrier_unsaved}");
        assert!((six_unsaved - 25.0 / 6.0).abs() < 1e-9, "6+ ignores 1/6: {six_unsaved}");
    }

    /// SEAM 1 — the pure arithmetic: `casting_net == 0` is the plain base
    /// target (4+, `success_chance(4)`); a +1 net lowers it to 3+
    /// (`success_chance(3)`), a -1 net raises it to 5+
    /// (`success_chance(5)`), and the [2,6] clamp holds at either end.
    #[test]
    fn cast_success_chance_folds_the_casting_net_with_the_tables_own_sign() {
        assert_eq!(cast_success_chance(0, 0), cast_success_chance_base());
        assert_eq!(cast_success_chance(1, 0), success_chance(3));
        assert_eq!(cast_success_chance(-1, 0), success_chance(5));
        assert_eq!(cast_success_chance(10, 0), success_chance(2), "clamped at 2+, never below");
        assert_eq!(cast_success_chance(-10, 0), success_chance(6), "clamped at 6+, never above");
    }

    /// Wave 6 (port-caster-boost) — the boost term rides the SAME fold with
    /// the table's own sign (+1 per token LOWERS the target, ai_spell.gd:
    /// 105-107), the [2,6] clamp stops it, and zero tokens reduce to the
    /// no-boost reading.
    #[test]
    fn cast_success_chance_folds_the_boost_term_one_per_token() {
        assert_eq!(cast_success_chance(0, 1), success_chance(3));
        assert_eq!(cast_success_chance(0, 2), success_chance(2));
        assert_eq!(cast_success_chance(0, 10), success_chance(2), "clamped at 2+, never below");
        assert_eq!(cast_success_chance(1, 1), success_chance(2));
        assert_eq!(cast_success_chance(0, 0), cast_success_chance_base());
    }

    /// Wave 6 (port-caster-boost) — `plan_boost` ported as-is: an unpriced
    /// effect (value 0) buys exactly ONE token (the coin-flip clause), a fat
    /// spell rides the ordinary floor until the [2,6] clamp stops it, and a
    /// thin spell stops under the floor above the coin flip.
    #[test]
    fn plan_boost_ports_the_tables_marginal_ev_calculus() {
        // the table's own worked shape: an unpriced cast buys exactly the one
        // token that lifts it out of the coin flip, never a second
        // (ai_spell.gd:43-51).
        assert_eq!(plan_boost(boost_value_of(0.0), 6, 0), 1);
        // EV 1/2: both tokens' marginal EV (1/12 each) beat the floor (the
        // first via the coin-flip clause), the clamp stops at 2+.
        assert_eq!(plan_boost(0.5, 2, 0), 2);
        assert_eq!(plan_boost(0.5, 10, 0), 2, "the [2,6] clamp ends the spend");
        // EV 1/36: the first token is the coin-flip clause's, the second
        // (1/36 < TOKEN_VALUE_EPS above the flip) stays held.
        assert_eq!(plan_boost(1.0 / 36.0, 6, 0), 1);
        // no tokens, no spend.
        assert_eq!(plan_boost(100.0, 0, 0), 0);
    }

    /// MOR-15 (pre-review FLAG) — the planner prices the SAME live fold the
    /// roll uses: a net that already lowers the target (Spell Amplifier +1 ->
    /// 3+) buys fewer tokens than the blind read, and a net at the 2+ clamp
    /// has no step left to buy.
    #[test]
    fn plan_boost_prices_the_live_casting_net() {
        assert_eq!(plan_boost(0.5, 10, 0), 2, "the blind read stays as-is");
        assert_eq!(plan_boost(0.5, 10, 1), 1, "3+ has one step left, not two");
        assert_eq!(plan_boost(1.0, 10, 2), 0, "a 2+ target has no step left");
    }

    /// `spell_ev_from` -- the best AFFORDABLE
    /// modelled DAMAGE spell in range (inclusive at `range_in`); an `unmodeled`
    /// entry never counts, so the 48" ghost stays out at 30" while 18.5" is past
    /// the 18" zap (a 19" bound would let it in).
    #[test]
    fn spell_ev_from_prices_only_an_affordable_modelled_damage_spell_in_range() {
        let zap = Spell { name: "Zap".into(), threshold: 1, range_in: 18.0, effect_hits: 3,
            effect_kind: "damage".into(), target_count: 1, status: "modeled".into(), ..Default::default() };
        let ghost = Spell { name: "Ghost".into(), threshold: 1, range_in: 48.0, effect_hits: 9,
            effect_kind: "damage".into(), target_count: 1, status: "unmodeled".into(), ..Default::default() };
        let spells = [zap, ghost];
        let def = Ctx { quality: 4, defense: 4, tough: 1, models: 4, ..Default::default() };
        let e = crate::acts::CURRENT_RULES_EPOCH;
        let (ev, cost) = spell_ev_from(&spells, 2, &def, 12.0, e);
        assert!(ev > 0.0 && cost == 1, "{ev} at 12\"");
        assert!(spell_ev_from(&spells, 2, &def, 18.0, e).0 > 0.0, "exactly at the range is in");
        assert_eq!(spell_ev_from(&spells, 2, &def, 18.5, e), (0.0, 0), "a 19\" bound would let it in");
        assert_eq!(spell_ev_from(&spells, 2, &def, 30.0, e), (0.0, 0), "the unmodeled 48\" entry stays out");
        assert_eq!(spell_ev_from(&spells, 0, &def, 12.0, e), (0.0, 0), "no token, no cast");
    }
}

#[cfg(test)]
#[path = "tests/spell_payment.rs"]
mod spell_payment_tests;

#[cfg(test)]
#[path = "tests/spell_token_drain.rs"]
mod spell_token_drain_tests;

#[cfg(test)]
#[path = "tests/tray_resolves_utility.rs"]
mod tray_resolves_utility_tests;
