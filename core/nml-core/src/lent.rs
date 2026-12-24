//! What uses up a rule that a spell or a printed Buff rule lends a unit once. GF/AoF 3.6.1, army books: the unit has it "once
//! (next time the effect would apply)". The rule's own data say at which step of the game that is; there is no list of spells.

use std::collections::BTreeMap;

use crate::{acts::rule_on, combat::CHARGE_LONG_RANGE_IN, mods::{self, LiveMod, Role}, rules::{movement_rule_base_name, RulesMap}};
use crate::{state::{Profile, State}, unit::UnitStatic};

/// The step of the game a lent rule changes.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Part {
    /// The unit's own volley or strikes, the strike back included.
    Attack,
    /// A volley or strikes against the unit, being struck back included.
    Attacked,
    /// Wounds that come in to the unit.
    Wounded,
    /// The melee the unit is charged into, from its first strike to the end.
    Charged,
    /// The move after an attack.
    Step,
}

/// What uses up one rule, read from its data. The conditions are the rule's own: an attack that does not meet them had no
/// effect to apply and leaves the rule with the unit.
#[derive(Debug, Clone, PartialEq)]
pub struct LentUse {
    pub part: Part,
    /// `Some(true)` = in melee only, `Some(false)` = when shooting only.
    pub melee: Option<bool>,
    /// In a melee only on the charge.
    pub charge: bool,
    /// Only from more than this many inches away, 0 = from anywhere. A charge has its own gate (`combat::CHARGE_LONG_RANGE_IN`).
    pub over_in: f64,
    /// Only while the unit has not activated and moved this round.
    pub unmoved: bool,
    /// Only while nothing has moved the unit this round.
    pub still: bool,
    /// Only while the unit is near terrain (the Grounded rules).
    pub terrain: bool,
    /// Only against this Tough or more.
    pub tough: i64,
    /// It changes the roll to hit, so hits that come without one leave it with the unit.
    pub to_hit: bool,
}

/// One attack as it uses up lent rules: `from_in` = the shooting distance or where the charge began, in inches.
#[derive(Debug, Clone, Copy, Default)]
pub struct Blow {
    pub melee: bool,
    pub charging: bool,
    pub from_in: f64,
    pub tough: i64,
    pub wounded: bool,
    /// Hits without a roll to hit (Breath Attack, Storm, Surprise Attack, Self-Destruct): they use up nothing but what is in here.
    pub no_roll: bool,
}

/// `None` = a rule of another step (moves, morale); an attack uses it up as before.
fn use_of(book: &RulesMap, faction: &str, name: &str) -> Option<LentUse> {
    let e = book.lookup(faction, name)?;
    let prim = e.primitive.as_deref()?;
    let part = match prim {
        "Aura Channel" if e.param_s("grants") != name => return use_of(book, faction, e.param_s("grants")),
        "Bane" | "Furious" | "Melee Slayer" | "Piercing Assault" | "Piercing Hunter" | "Relentless" | "Rending" | "Shot Modifier" | "Shred"
        | "Surge" | "Thrust" | "Unpredictable Fighter" | "Unpredictable Shooter" | "Unstoppable" | "Versatile Attack" => Part::Attack,
        "Evasive" | "Fortified" | "Guarded" | "Melee Evasion" | "Ranged Shrouding" | "Shielded" | "Stealth" => Part::Attacked,
        "Regeneration" | "Resistance" => Part::Wounded,
        "Counter" => Part::Charged,
        "Hit & Run" | "Hit & Run Fighter" | "Hit & Run Shooter" => Part::Step,
        _ => return None,
    };
    let when = e.param_s("condition");
    let on_charge = e.param_b("charge_only") || when == "on_charge";
    let base_shoots = book.lookup(faction, e.param_s("upgrades")).is_some_and(|b| b.param_b("shooting_only"));
    let shoots = base_shoots || prim == "Relentless" || (prim == "Stealth" && !e.param_b("applies_charged")) || e.param_b("shooting_only") || when == "ranged_over" || e.param_s("after") == "shoot" || name.ends_with("Shooting") || name.ends_with("Shooter");
    let fights = on_charge || e.param_b("melee_only") || when == "in_melee" || e.param_s("after") == "melee" || name.ends_with("in Melee") || name.ends_with("Fighter");
    let over_in = if prim == "Guarded" { 0.0 } else { e.param_f("over_in", 0.0) }; // 3.6.1: from any distance, `Ctx::guarded_gap_open`
    let always = name.starts_with("Enhanced "); // as `unit::stamp_hit_rules` applies it: struck back and countered too
    Some(LentUse {
        part,
        melee: if shoots { Some(false) } else { fights.then_some(true) },
        charge: on_charge || prim == "Ranged Shrouding" || (prim == "Stealth" && !always) || (prim == "Versatile Attack" && over_in > 0.0),
        over_in,
        unmoved: prim == "Guarded",
        still: e.param_b("requires_stationary"),
        terrain: e.param_f("terrain_within_in", 0.0) > 0.0,
        tough: if when == "vs_tough_ge" { e.param_i("threshold", 0) } else { 0 },
        to_hit: matches!(prim, "Evasive" | "Melee Evasion" | "Ranged Shrouding" | "Stealth"),
    })
}

/// Every rule of an army book that has a step of its own (`rules::Registries::lent_uses` keeps it, one per book).
pub fn uses_of(book: &RulesMap, faction: &str) -> BTreeMap<String, LentUse> {
    book.rule_names(faction).filter_map(|n| use_of(book, faction, &n).map(|u| (n, u))).collect()
}

fn use_in<'a>(us: &'a UnitStatic, r: &LiveMod) -> Option<&'a LentUse> {
    // A record for the unit's attackers is not lent to the unit: its own book says nothing about when it is spent.
    let lent = r.once && !r.attackers && !r.grants_rule.is_empty() && !r.name.ends_with(" Mark");
    us.lent_uses.as_ref().filter(|_| lent)?.get(movement_rule_base_name(&r.grants_rule))
}

/// The lent rules of `i` that `blow` leaves with the unit: their step is another one, or the attack did not meet their condition.
/// `part` = the side of the attack the unit is on.
pub fn kept<'a>(statics: &'a [UnitStatic], state: &State, i: usize, part: Part, blow: Blow) -> impl Fn(&LiveMod) -> bool + 'a {
    let us = &statics[state.roster.profile[i]];
    let beside = state.near_terrain.get(i).is_some_and(|n| n.beside);
    let [walked, moved] = [&state.act_moved_round, &state.moved_round].map(|at| at[i] == state.round);
    move |r| use_in(us, r).map_or(blow.no_roll, |u| {
        let gate = if blow.melee { u.over_in.min(CHARGE_LONG_RANGE_IN) } else { u.over_in };
        (if u.part == Part::Wounded { !blow.wounded } else { u.part != part })
            || u.melee.is_some_and(|m| m != blow.melee) || (u.charge && blow.melee && !blow.charging)
            || (u.to_hit && blow.no_roll) || (gate > 0.0 && blow.from_in <= gate) || (u.terrain && !beside) || (u.unmoved && walked) || (u.still && moved) || blow.tough < u.tough
    })
}

/// `i` starts an activation: the move after its last volley is over, and each open offer takes its one record with it (a copy lent
/// since then stays). The offers of the other units stay open.
pub fn end_offers(state: &mut State, i: usize) {
    let chain = mods::chain(state, i);
    for (u, r, _) in std::mem::take(&mut state.step_offered) {
        if !chain.contains(&u) {
            state.step_offered.push((u, r, false));
        } else if let Some(at) = state.buffs[u].iter().position(|b| *b == r) {
            state.buffs[u].remove(at);
        }
    }
    mods::sync_lent(state, i);
}

/// The core leaves the move after `i`'s volley to its player: the lent rules for it stay until the offer ends.
pub fn offer(statics: &[UnitStatic], state: &mut State, i: usize) {
    let us = &statics[state.roster.profile[i]];
    let step = |r: &&LiveMod| use_in(us, r).is_some_and(|u| u.part == Part::Step && u.melee != Some(true));
    let offers: Vec<_> = mods::chain(state, i).into_iter().flat_map(|u| state.buffs[u].iter().filter(step).map(move |r| (u, r.clone(), true))).collect();
    state.step_offered.extend(offers);
}

/// The profile the move by hand after `i`'s volley is judged by, from `EPOCH_199_MARK_GRANTS`: the unit's own rules and those its joined
/// chain is lent. A rule lent once counts only while that move is offered: lent after the shot, it waits for the next one. The table's
/// list ("... (spell)") is not read: two spells that lend one rule share an entry there, and the first to end takes it.
pub fn step_profile(state: &State, i: usize, epoch: u32) -> Profile {
    let mut p = state.profile(i).clone();
    if !rule_on(epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
        return p;
    }
    p.special_rules.retain(|r| !r.ends_with(" (spell)"));
    for u in std::iter::once(i).chain(state.attached_to[i]).chain(state.attached[i].iter().copied()) {
        let open = |r: &&LiveMod| !r.attackers && !r.grants_rule.is_empty() && (!r.once || state.step_offered.iter().any(|o| o.0 == u && o.1 == **r));
        p.special_rules.extend(state.buffs[u].iter().filter(open).map(|r| r.grants_rule.to_string()));
    }
    p
}

/// Uses up the lent rules of `i` whose step has come: `Part::Step` once the move after its attack is taken or offered to its
/// player, `Part::Charged` when the melee it was charged into is over.
pub fn spend(statics: &[UnitStatic], state: &mut State, i: usize, part: Part, melee: bool) {
    let us = &statics[state.roster.profile[i]];
    mods::spend_once_except(state, i, &[Role::Grant], melee, |r| !use_in(us, r).is_some_and(|u| u.part == part && u.melee.is_none_or(|m| m == melee)));
}
