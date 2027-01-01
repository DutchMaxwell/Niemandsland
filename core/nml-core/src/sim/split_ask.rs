//! Split fire: what the attacker's owner decides is asked for every target before the first die. GFF and AoFS v3.6.1 p.8,
//! Multiple Weapon Types: each weapon group's target is declared before rolling and all weapons fire at the same time, so the
//! second target's questions must not wait for the first target's dice.
use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS;

/// How the volley sees and measures, as its group loop hands it to `volley_member_shots`.
pub(super) struct Aim<'a> {
    pub zones: &'a [sight::Zone],
    pub held: bool,
    pub base_edge: bool,
    /// The table that decides which enemies are in sight (none: only the sight the state carries).
    pub table: Option<&'a Terrain>,
}

/// The board as it stands before the first die of a split volley. All weapons fire at the same time, so a first target that
/// loses models does not make the second one the closest.
pub(super) fn before_first_die(next: &State, groups: &[SplitGroup], seams: Seams) -> Option<State> {
    (groups.len() > 1 && rule_on(seams.rules_epoch, EPOCH_199_MARK_GRANTS)).then(|| next.clone())
}

/// Is `ti` the closest of the enemies member `m`'s shot may be aimed at: in sight, and within the longest range (inches) of the
/// weapons it fires? The questions below and the volley both read it here.
pub(super) fn closest_shot(statics: &[UnitStatic], board: &State, aim: &Aim, (m, ti): (usize, usize), sc: &Scratch, seams: Seams) -> bool {
    let fire_in = statics[board.roster.profile[m]].shoot.iter().enumerate()
        .filter(|(pi, _)| sc.keep.contains(pi)).map(|(_, p)| p.range as f64).fold(0.0, f64::max);
    rule_on(seams.rules_epoch, crate::acts::EPOCH_110_EDITION_361)
        && closest_valid_target(board, m, ti, seams.rules_epoch, |e| valid_shot_target_on(board, aim.table, m, e, fire_in, seams))
}

/// Each member's gap to the group is the one its weapons are gated by: the host's `g.d`, a joined Hero's own from 3.6.
pub(super) fn member_gap(state: &State, si: usize, m: usize, g: &SplitGroup, base_edge: bool, seams: Seams) -> f64 {
    if m == si || !rule_on(seams.rules_epoch, EPOCH_73_V36) {
        return g.d;
    }
    chain_gap_in(state, g.ti, seams, |t| {
        if base_edge { range_gap_in(state, &state.positions[m], m, t) } else { geom::dist_in(&state.positions[m], &state.positions[t]) }
    })
}

/// Reaches the marker questions of every group and the once-per-shot ones (feats, the Versatile mode) of every member that fires,
/// with the volley's own readers. The answers are read again where they apply; nothing is spent here.
pub(super) fn ask_attacker(statics: &[UnitStatic], board: &State, si: usize, groups: &[SplitGroup], aim: &Aim, seams: Seams, tray: &mut Tray) {
    let epoch = seams.rules_epoch;
    if groups.len() < 2 || tray.feed().is_none() || !rule_on(epoch, EPOCH_199_MARK_GRANTS) {
        return;
    }
    let mut next = board.clone();
    let a = board.key(si);
    for g in groups {
        if cut_out_of_reach(statics, board, si, g.ti, seams, |m| member_gap(board, si, m, g, aim.base_edge, seams)) {
            continue;
        }
        let mut fires = false;
        for mi in std::iter::once(si).chain(board.attached[si].iter().copied()).filter(|&m| board.alive[m] > 0) {
            let um = &statics[board.roster.profile[mi]];
            let (mut sc, mut spends) = (Scratch { rules_epoch: epoch, bearers_last: seams.casualties_bearers_last, ..Default::default() }, Vec::new());
            if volley_member_shots(statics, board, si, mi, g, seams, aim.zones, aim.held, aim.base_edge, &mut sc, &mut spends, None, |_, _, _, _| ()).is_none() {
                continue;
            }
            if spends.last() == Some(&mi) {
                let _ = keep_takedown(statics, board, (si, mi), &mut sc, false, epoch, tray);
            }
            if !fires && sc.attacks.iter().any(|&n| n > 0) {
                fires = true; // the tokens on the target are only up for a group that has a shot
                ask_markers(&mut next, a, g.ti, epoch, tray);
            }
            for (feat, carried) in [(Feat::Precision, um.precision_feat_hit), (Feat::Piercing, um.piercing_feat_ap)] {
                if carried > 0 {
                    spend_attack_feat(statics, &mut next, Some(board), (si, mi), feat, &sc, epoch, tray, &mut ShootResult::default());
                }
            }
            let mut att = ctx_live_vs(ctx_of(um, board, mi), statics, board, mi, g.ti, false, epoch);
            att.target_closest = closest_shot(statics, board, aim, (mi, g.ti), &sc, seams);
            let picks = |p: &ShootProfile| (p.versatile_attack || att.versatile_grant) && !p.versatile_both;
            if versatile_mode(board, statics, mi, epoch).is_none()
                && att.versatile_gate_open(g.mod_d, crate::combat::LONG_RANGE_IN)
                && sc.keep.iter().zip(&sc.attacks).any(|(&k, &n)| n > 0 && picks(&um.shoot[k]))
            {
                tray.versatile_mode();
            }
        }
    }
}

/// Reaches the question of every kind of marker token that lies on `ti`, for the attacker `a`.
fn ask_markers(next: &mut State, a: &str, ti: usize, epoch: u32, tray: &mut Tray) {
    let homes = std::iter::once(ti).chain(hero_alone::take_over_tokens(next, ti, epoch));
    let piercing_tag = homes.filter(|&u| !next.piercing_tag_persistent[u]).map(|u| next.piercing_tag_markers[u].min(1)).sum();
    let b = next.key(ti);
    for (id, pool) in [
        (format!("spot_markers:{a}:{b}:tag:ap"), piercing_tag),
        (format!("spot_markers:{a}:{b}:ap"), next.piercing_spot_markers[ti]),
        (format!("spot_markers:{a}:{b}"), next.spot_markers[ti]),
        (format!("spot_markers:{a}:{b}:tag"), next.tag_markers[ti].min(1)),
    ] {
        if pool > 0 {
            tray.interference(&id, pool, a, Vec::new());
        }
    }
}
