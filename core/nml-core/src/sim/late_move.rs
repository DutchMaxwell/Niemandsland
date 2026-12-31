//! The Dangerous terrain test of a move that is not the unit's own Advance, Rush or Charge (GF / AoF Core Rules v3.6.1 p. 1): the
//! step after an attack, Dash, the move an enemy makes with the unit, and the move after a melee. One way to count the dice, roll
//! them and land the wounds. Below `EPOCH_199_MARK_GRANTS` only the move after a melee tests, and its wounds land by themselves.
use super::*;

/// What a solved move after an attack brings along: its lines, test dice and any block pose after shooting.
#[derive(Default)]
pub(crate) struct Walked {
    pub lines: Vec<(&'static str, String)>,
    pub dice: i64,
    pub pose: Option<crate::state::RegimentPose>,
    /// The members who stepped while the others of their unit stayed; empty where the whole unit went.
    pub alone: Vec<step_after::Stepper>,
}

/// The dice `unit` owes for going from `before` to `next`: only models that moved count. `walk` = the ways a planned move took.
pub(crate) fn owed(statics: &[UnitStatic], before: &State, next: &State, unit: usize, seams: Seams, walk: Option<&crate::mv::step::Landing>,
                   cover: Cover) -> i64 {
    // `no_dangerous` = the test of the unit's own move is rolled already: this is another move.
    if !rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) || !seams.tray_exact { return 0; }
    dangerous_dice(statics, before, next, unit, seams, walk, cover, &mut ShootResult::default(), true)
}

/// The unit takes the test with `n` dice; its player places the wounds. Returns what the unit had before them (models, wounds) for a
/// morale test at the end of its activation, `None` = unhurt.
#[allow(clippy::too_many_arguments)]
pub(super) fn take(statics: &[UnitStatic], next: &mut State, unit: usize, n: i64, cover: Cover, seams: Seams, tray: &mut Tray,
                   shot: &mut ShootResult) -> Option<(i64, i64)> {
    let had = (morale_alive(next, unit, seams), morale_wounds_left(next, unit, seams));
    if n <= 0 || had.0 <= 0 { return None; }
    let now = rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS);
    let n = if now { n.min(had.1) } else { n }; // a fall may have cost wounds since
    let unit = standing_member(next, unit, seams).unwrap_or(unit);
    let name = statics[next.roster.profile[unit]].name.clone();
    shot.log.push(format!("Dangerous terrain: {name} takes one test for the whole unit ({n} dice)"));
    tray.owner_next(Some(unit));
    tray.name_next("dangerous"); // the table's kind: its dice line names the unit and counts the 1s
    let faces = tray.roll(n as usize);
    let caused = dangerous_wounds(&faces);
    shot.rolls.push(crate::dice::Roll { kind: "attack", count: n, target: DANGEROUS_TARGET, faces, owner: name.clone() });
    let (w, _) = dangerous_regeneration(statics, next, unit, caused, cover, seams, tray, shot);
    if now { crate::dangerous::say_wounds(tray, next.player[unit], &name, w); }
    if w > 0 {
        let before = chain_snapshot(next, unit, tray);
        if now {
            let asked = owner_asked(next, unit, seams) && crate::regiment::block(next, unit).is_none();
            let id = if asked {
                tray.ask_next_wound_alloc(&format!("wound_alloc:dangerous:{}:", next.key(unit)), w)
            } else {
                String::new()
            };
            land_picked_or_auto(next, unit, &id, (w, seams.tray_exact), seams, tray, &mut shot.log);
        } else {
            land_wounds_with(next, unit, w, seams.tray_exact, seams.rules_epoch);
        }
        land_chain_report(statics, next, tray, unit, before);
    }
    growth_from_effect(statics, next, unit, caused - w, seams.rules_epoch, tray, shot);
    if now {
        spend_terrain_marks(statics, next, unit, true, false, Some(tray));
    }
    (w > 0).then_some(had)
}
