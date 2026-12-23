//! `EPOCH_199_MARK_GRANTS`, army books 3.6.1 (Enhanced Watchborn and its siblings): "it always gets either AP(+1) or
//! +1 to hit", so a strike-back has it too. The pick of the unit's own activation this round stays; without one the
//! better effect is taken here. No question is asked, and nothing is stamped: the unit's activation picks for itself.

use crate::dice::{say_rule, Tray};
use crate::state::State;
use crate::unit::{Ctx, UnitStatic};

/// Sets `att`'s pick for one strike-back of member `mi` against `def`, and says which in both logs.
#[allow(clippy::too_many_arguments)] // the unit, both sides' numbers and the two log sinks of one pick
pub(crate) fn pick(next: &State, statics: &[UnitStatic], mi: usize, att: &mut Ctx, def: &Ctx,
                   log: &mut Vec<String>, tray: &mut Tray) {
    let us = &statics[next.roster.profile[mi]];
    let prof = us.melee.iter().find(|p| p.versatile_attack);
    if !att.versatile_always || (prof.is_none() && !att.versatile_grant) {
        return;
    }
    let (hit, ap) = if next.versatile_pick_round[mi] == next.round {
        ((next.versatile_pick_mode[mi] == 1) as i64, (next.versatile_pick_mode[mi] == 2) as i64)
    } else if att.fatigued {
        (0, 1) // a Fatigued unit hits on unmodified 6s only: +1 to hit would do nothing
    } else {
        crate::combat::versatile_best_mode(
            crate::combat::reliable_quality(att.quality, prof.is_some_and(|p| p.reliable)),
            crate::combat::shielded_defense(def.defense, def.shielded_bonus(), def.def_floor()),
            prof.map_or(0, |p| p.ap),
            prof.is_some_and(|p| p.bane),
        )
    };
    (att.versatile_pick_hit, att.versatile_pick_ap, att.versatile_latched) = (hit, ap, true);
    let mode = if ap > 0 { "AP(+1)" } else { "+1 to hit" };
    let name = prof.map(|p| p.versatile_name.as_str()).filter(|n| !n.is_empty()).unwrap_or("Versatile Attack");
    let said = prof.map(|p| p.versatile_say_name.as_str()).filter(|n| !n.is_empty()).unwrap_or(name);
    log.push(format!("{name}: {} strikes back with {mode}", us.name));
    say_rule(tray, "versatile", next.player[mi], || format!("{said}: {} strikes back with {mode}", us.name));
}
