//! Preview a rigid block from a single captured start. Each pickup must extend the same legal path.
use super::{block, charge_end, check, Band, BlockMove, BlockPath, Ground, Mode, Obb, Pose, State, EPS_M, EPS_RAD, MOVE_TURN_RAD, SNAP_M};
use crate::activation::{difficult_caps, PLAYER_DROP_SLACK_IN};
use crate::{acts, io::Seams, regiment_terrain::{block_terrain, may_stand, may_sweep}, terrain::Terrain, unit::UnitStatic};

pub struct Preview {
    pub accepted: Vec<Pose>,
    pub pose: Pose,
    pub target_pose: Option<Pose>,
    pub spent_in: f64,
    pub left_in: f64,
    pub spent_rad: f64,
    pub left_rad: f64,
    pub reason: Option<String>,
}

// Re-solving just the last pose can erase a detour, a reversal or an earlier pivot. Before the turn,
// the last pickup must lie on the first leg. After it, both the pivot and the heading are fixed.
fn extends(old: BlockPath, next: BlockPath) -> bool {
    let gap = |a: [f64; 3], b: [f64; 3]| (a[0] - b[0]).hypot(a[2] - b[2]);
    let p = old.to.centre;
    let (a, b) = if old.turn_rad.abs() <= EPS_RAD {
        (next.from.centre, next.pivot_m)
    } else {
        if (old.turn_rad - next.turn_rad).abs() > EPS_RAD || gap(old.pivot_m, next.pivot_m) > SNAP_M {
            return false;
        }
        (next.pivot_m, next.to.centre)
    };
    gap(a, p) + gap(p, b) <= gap(a, b) + EPS_M * 2.0
}

/// The ordered centre poses omit Start. A named target requests contact and free alignment after the last pickup.
#[allow(clippy::too_many_arguments)]
pub fn preview(state: &State, u: usize, us: &UnitStatic, terrain: &Terrain, half_m: [f64; 2], mode: Mode,
               band_in: f64, trace: &[Pose], target: Option<(usize, bool)>) -> Result<Preview, &'static str> {
    let rules_epoch = state.command_epoch;
    let since = if target.is_some() { acts::PENDING_EPOCH_AOFR_CHARGE_ALIGN } else { acts::PENDING_EPOCH_AOFR_BLOCK_MOVE };
    if !acts::rule_on(rules_epoch, since) { return Err("block movement is unavailable at this rules epoch"); }
    let from = Pose::from(&block(state, u).ok_or("not a regiment block")?);
    if !half_m.iter().all(|v| v.is_finite() && *v > 0.) || !band_in.is_finite() || band_in < 0. {
        return Err("invalid table bounds or movement allowance");
    }
    if let Some((v, _)) = target {
        if mode != Mode::Charge || state.player.get(v).is_none_or(|&side| side == state.player[u]) || state.positions[v].is_empty() {
            return Err("a charge needs an enemy on the table");
        }
    }
    let seams = Seams { rules_epoch, ..Seams::default() };
    let full = if mode == Mode::Hold { 0. } else { band_in };
    let turn = if mode == Mode::Hold { std::f64::consts::PI } else { MOVE_TURN_RAD };
    let quick = mode == Mode::Rush && acts::rule_on(rules_epoch, acts::PENDING_EPOCH_AOFR_QUICK_SHOT_RUSH)
        && crate::sim::has_quick_shot(us, state, u);
    let reach = full + PLAYER_DROP_SLACK_IN;
    let band = if us.unmovable { Band::Immobile } else if us.cumbersome { Band::Cumbersome(reach) } else if quick { Band::Quick(reach) } else { Band::Normal(reach) };
    let table = Obb { c: [0.; 2], he: half_m, yaw: 0., kind: crate::terrain::NONE, slabs: Vec::new() };
    // A pure pivot has no walking leg. Test the bases where the next leg would start,
    // with the same per-member exemptions and Hero epoch as block_terrain.
    let capped_here = |st: &State| {
        let heroes = acts::rule_on(rules_epoch, acts::PENDING_EPOCH_AOFR_CHARGE_ALIGN);
        std::iter::once(u).chain(st.attached[u].iter().copied().filter(|_| heroes)).any(|i| {
            let at: Vec<_> = st.positions[i].iter().map(|p| vec![[p[0], p[2]]; 2]).collect();
            difficult_caps(st, i, terrain, &at, rules_epoch)
        })
    };
    let cap = crate::mv::step::DIFFICULT_MOVE_CAP_IN;
    let initial = if full > cap && capped_here(state) { cap } else { full };
    let mut out = Preview { accepted: vec![], pose: from, target_pose: None, spent_in: 0., left_in: initial, spent_rad: 0., left_rad: turn, reason: None };
    let mut previous = None;
    let flies = |i: usize| state.profile(i).special_rules.iter().any(|r| r == "Flying");
    let cost = |mv: &BlockMove, prior: Option<BlockPath>| {
        if prior.is_some_and(|p| !extends(p, mv.path)) { return Err(format!("{}: cannot change an earlier leg or pivot twice", us.name)); }
        let path = &mv.path;
        if !super::turns_inside(state, u, path.pivot_m, path.from.facing_rad, path.turn_rad, &table)
            || !mv.rects.iter().all(|r| crate::regiment::obb_inside(r, &table))
        {
            return Err(format!("{}: the block leaves the table", us.name));
        }
        let walk = block_terrain(state, u, &us.name, seams, terrain, mv)?;
        let spent = walk.walked_in.iter().copied().fold(0., f64::max);
        // Reconstructing the centre from a rotated front anchor can leave sub-epsilon drift.
        let spent = if spent * crate::IN2M <= EPS_M { 0. } else { spent };
        let limit = if mv.path.ahead() { full } else { full / 2. };
        let limit = if walk.difficult { limit.min(cap) } else { limit };
        if spent > limit + PLAYER_DROP_SLACK_IN { return Err(format!("{}: the path exceeds the {limit:.1}\" allowance", us.name)); }
        let long = !(walk.difficult || walk.strode || flies(u)) && spent > cap + 1e-3;
        Ok((spent, limit, long))
    };
    let result = (|| -> Result<(), String> {
        let mut accept = |mv: &BlockMove, prior: Option<BlockPath>| -> Result<(), String> {
            let (spent, limit, _) = cost(mv, prior)?;
            let path = &mv.path;
            // A pivot is free even after a long clear leg. Only a further walk starts on the turned bases.
            let [x, _, z] = path.to.centre;
            let at_pivot = path.turn_rad.abs() > EPS_RAD && (x - path.pivot_m[0]).hypot(z - path.pivot_m[2]) <= EPS_M;
            let capped = limit > cap && (spent == 0. || at_pivot) && super::stood(state, u, path.to).is_some_and(|st| capped_here(&st));
            let usable = if capped { cap } else { limit };
            out.spent_in = spent;
            out.left_in = (usable - spent).max(0.);
            out.spent_rad = path.turn_rad.abs();
            out.left_rad = if out.spent_rad > EPS_RAD { 0. } else { turn };
            out.pose = mv.path.to;
            out.accepted.push(out.pose);
            Ok(())
        };
        for &to in trace {
            let mv = check(state, u, &us.name, to, mode, band)?;
            accept(&mv, previous)?;
            previous = Some(mv.path);
        }
        if let Some((v, holds)) = target {
            let way = |mv: &BlockMove| cost(mv, previous).map(|(_, _, long)| long);
            let sweeps = |rects: &[Obb], i: usize, long: bool| may_sweep(terrain, rects, flies(i), long, rules_epoch);
            let ground = Ground { table: table.clone(), way: &way, stands: &|st, i| may_stand(st, i, seams, terrain), sweeps: &sweeps };
            let end = charge_end(state, u, v, &us.name, band, holds, &ground)?;
            accept(&end.approach, previous)?;
            out.pose = end.charger;
            out.target_pose = end.target;
        }
        Ok(())
    })();
    out.reason = result.err();
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::super::{tests::table, Mode, Pose, IN2M};

    fn pose(x: f64, z: f64, deg: f64) -> Pose {
        Pose { centre: [x * IN2M, 0.0, z * IN2M], facing_rad: deg.to_radians() }
    }

    fn board() -> super::State {
        let mut st = table(1, 0., 0., 0.);
        // The shared obstacle fixture parks joined heroes a hundred inches off the board.
        st.attached = std::rc::Rc::new(vec![vec![]; 4]);
        st.attached_to = std::rc::Rc::new(vec![None; 4]);
        st.command_epoch = 221;
        st
    }

    fn path(st: &super::State, poses: &[Pose], mode: Mode, target: Option<(usize, bool)>) -> Result<super::Preview, &'static str> {
        let us = crate::unit::UnitStatic::build(&mut Default::default(), st.profile(0));
        super::preview(st, 0, &us, &crate::terrain::Terrain::absent(), [1.; 2], mode, 6., poses, target)
    }

    #[test]
    fn corner_must_stay_on_the_table_between_two_legal_headings() {
        let st = board();
        let us = crate::unit::UnitStatic::build(&mut Default::default(), st.profile(0));
        let turn = |deg, half| super::preview(&st, 0, &us, &crate::terrain::Terrain::absent(),
            [half, 1.], Mode::Hold, 0., &[pose(0., 0., deg)], None).unwrap();
        for deg in [-90., 90., 180.] {
            assert!(turn(deg, 0.015).reason.is_some(), "corner leaves during {deg} degrees");
            assert!(turn(deg, 0.0125 * 2_f64.sqrt()).reason.is_none());
        }
        assert!(turn(5., 0.015).reason.is_none());
    }

    #[test]
    fn identical_end_does_not_erase_a_previous_pivot() {
        let st = board();
        let first = pose(0., 2., 60.);
        let end = pose(0., 2., 0.);
        let go = |poses: &[Pose]| path(&st, poses, Mode::Advance, None).unwrap();
        assert_eq!(go(&[end]).reason, None);
        assert_eq!(go(&[first]).reason, None);
        let back = go(&[first, end]);
        assert!(back.reason.is_some(), "the second pivot was lost");
        assert_eq!(back.accepted, vec![first]);
        assert_eq!(back.left_rad, 0.);
    }

    #[test]
    fn pickups_charge_the_whole_path_once_and_refuse_reversals() {
        let st = board();
        let go = |poses: &[Pose]| path(&st, poses, Mode::Advance, None).unwrap();
        let a = pose(0., 2., 0.);
        let turn = pose(0., 2., 90.);
        let end = pose(4., 2., 90.);
        let done = go(&[a, turn, end]);
        assert_eq!(done.reason, None);
        assert!((done.spent_in - 6.).abs() < 1e-5 && done.left_in < 1e-5);
        for bad in [pose(5., 2., 90.), turn, pose(2., 3., 90.)] {
            let refused = go(&[a, turn, end, bad]);
            assert!(refused.reason.is_some());
            assert_eq!(refused.pose, done.pose);
        }
        let side = go(&[pose(2., 0., 0.)]);
        assert!((side.left_in - 1.).abs() < 1e-5);
        assert!(go(&[a, pose(0., 1., 0.)]).reason.is_some());
    }

    #[test]
    fn charge_matches_the_core_and_obeys_the_captured_epoch() {
        let mut st = board();
        st.positions[2] = vec![pose(0., 6., 0.).centre];
        st.regiment[2] = Some(crate::state::RegimentPose { facing_rad: std::f64::consts::PI,
            anchor: [0., 0., 6. * IN2M - 0.0125], frontage: 1, start_models: 1 });
        let ground = super::Ground { table: super::Obb { c: [0.; 2], he: [1.; 2], yaw: 0., kind: crate::terrain::NONE, slabs: vec![] },
            way: &|_| Ok(false), stands: &|_, _| true, sweeps: &|_, _, _| true };
        let direct = super::charge_end(&st, 0, 2, "u", 6., true, &ground).unwrap();
        let hit = path(&st, &[pose(0., 1., 0.)], Mode::Charge, Some((2, true))).unwrap();
        assert_eq!(hit.reason, None);
        assert_eq!(hit.pose, direct.charger);
        assert_eq!(hit.target_pose, direct.target);
        assert!((hit.spent_in - direct.approach.path.distance_in).abs() < 1e-5);
        st.command_epoch = 199;
        assert!(path(&st, &[], Mode::Advance, None).is_err());
    }
}
