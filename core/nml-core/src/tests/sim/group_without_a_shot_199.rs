//! A weapon group that ends up without a shot is no attack: its owner kept the one extra shot it had, or its only weapon is
//! Limited and used up. Its target keeps the marker tokens and the once-only effects that lie on it, and the owner is not asked
//! for them (GF and AoF Core Rules v3.6.1 p. 1, Shooting; GFF p. 8, Multiple Weapon Types). Below 199 they were spent.
use super::melee_landing_gaps::two_unit_melee;
use super::*;
use crate::activation::{step_activation, ActStep, Input};
use crate::logline::LogLine;
use crate::mods::LiveMod;
use crate::terrain::{CellParams, Obb, PlainTerrain, Terrain, CONTAINER};

const NEW: u32 = crate::acts::EPOCH_199_MARK_GRANTS;
const OLD: u32 = NEW - 1;
const SHOT: &str = "feat:takedown_shot:shoot:a";
const KINDS: [&str; 4] = ["", ":ap", ":tag", ":tag:ap"];

/// A bonus of +1 to hit for one attack: on a target for whoever attacks it, else for the unit's own shot.
fn once(name: &str, attackers: bool) -> LiveMod {
    LiveMod { hit_mod: 1, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0, range_in: 0, grants_rule: "".into(),
        scope: "shooting".into(), model: false, attackers, once: true, game: false, name: name.into() }
}

/// "a" has a Rifle, its joined Hero "ah" nothing but the once-per-game extra shot. "b" and "bh" are two enemies in range, and
/// two tokens of `kind` and one once-only effect lie on each.
fn board(kind: usize) -> (State, Vec<UnitStatic>) {
    let (mut st, mut statics) = split_line();
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    st.positions[3] = vec![[15.0 * IN2M, 0.0, 0.0]];
    let feat = super::feat_takedown_shot::ts_line(NEW).1[0].shoot.clone();
    statics[0] = UnitStatic { name: "a".into(), model_count: 1, shoot: vec![gun("Rifle", 2, 24)], ..Default::default() };
    statics[1] = UnitStatic { name: "ah".into(), model_count: 1, shoot: feat, ..Default::default() };
    for u in [2, 3] {
        [&mut st.spot_markers, &mut st.piercing_spot_markers, &mut st.tag_markers, &mut st.piercing_tag_markers][kind][u] = 2;
        st.buffs[u].push(once("Hex", true));
    }
    (st, statics)
}

/// The tokens of `kind` and the once-only effects that lie on `u`.
fn lies(st: &State, kind: usize, u: usize) -> (i64, usize) {
    ([&st.spot_markers, &st.piercing_spot_markers, &st.tag_markers, &st.piercing_tag_markers][kind][u], st.buffs[u].len())
}

/// "a" holds and shoots at "b"; `aims` splits the fire. A six on every die, until the core asks or is done.
fn fire(st: &State, statics: &[UnitStatic], epoch: u32, aims: &[(&str, &str, &str)], choices: &[(&str, &str)]) -> (ActStep, usize) {
    fire_on(&Terrain::default(), Seams { rules_epoch: epoch, hero_attach: true, ..Default::default() }, st, statics, aims, choices)
}

fn fire_on(board: &Terrain, seams: Seams, st: &State, statics: &[UnitStatic], aims: &[(&str, &str, &str)], choices: &[(&str, &str)]) -> (ActStep, usize) {
    let split = (!aims.is_empty()).then(|| aims.iter().map(|(m, w, t)| split_shot(m, w, t)).collect());
    let mut t = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: Some("b".into()), split, charge: None,
        no_step: false, no_defender_step: false, teleport: None }];
    t.extend(choices.iter().map(|&(id, option)| Input::Choice { id: id.into(), option: option.into() }));
    for throws in 0..40 {
        match step_activation(statics, st, "a", board, seams, &t, false) {
            ActStep::NeedRoll { faces, .. } => t.push(Input::Faces(vec![6; faces])),
            other => return (other, throws),
        }
    }
    panic!("the shot did not finish")
}

fn done(step: (ActStep, usize)) -> (State, Vec<LogLine>, bool) {
    let (ActStep::Done { state, lines, volley_fired, .. }, _) = step else { panic!("not done: {step:?}") };
    (state, lines, volley_fired)
}

const AIMS: [(&str, &str, &str); 2] = [("a", "Rifle", "b"), ("ah", "Takedown Shot", "bh")];

#[test]
fn a_group_whose_only_shot_is_kept_leaves_its_target_as_it_is() {
    for (kind, tail) in KINDS.iter().enumerate() {
        let (st, statics) = board(kind);
        let (b, bh) = (["spot_markers:a:b", tail].concat(), ["spot_markers:a:bh", tail].concat());
        for aims in [AIMS, [AIMS[1], AIMS[0]]] {
            let kept = fire(&st, &statics, NEW, &aims, &[(SHOT, "keep"), (&b, "1"), (&bh, "")]);
            let (state, lines, fired) = done(kept);
            assert!(fired, "{tail}: the Rifle fired");
            assert_eq!((lies(&state, kind, 2), lies(&state, kind, 3)), ((1, 0), (2, 1)), "{tail}: {lines:?}");
            // The shot that is used asks before the first die and spends what lies on its target.
            let asked = fire(&st, &statics, NEW, &aims, &[(SHOT, "use"), (&b, "1"), (&bh, "")]);
            assert!(matches!(&asked, (ActStep::NeedChoice { id, .. }, 0) if *id == bh), "{tail}: {asked:?}");
            let (state, ..) = done(fire(&st, &statics, NEW, &aims, &[(SHOT, "use"), (&b, "1"), (&bh, "1")]));
            assert_eq!((lies(&state, kind, 2), lies(&state, kind, 3)), ((1, 0), (1, 0)), "{tail}: used");
        }
    }
}

#[test]
fn one_target_and_a_kept_shot_spend_nothing_on_either_side() {
    for (kind, tail) in KINDS.iter().enumerate() {
        let (mut st, mut statics) = board(kind);
        st.attached = Rc::new(vec![vec![]; 4]);
        st.attached_to = Rc::new(vec![None; 4]);
        statics.swap(0, 1);
        statics[0].name = "a".into();
        st.buffs[0].push(once("Blessing", false));
        let id = ["spot_markers:a:b", tail].concat();
        let (state, lines, fired) = done(fire(&st, &statics, NEW, &[], &[(SHOT, "keep"), (&id, "")]));
        assert_eq!((fired, lies(&state, kind, 2), state.buffs[0].len()), (false, (2, 1), 1), "{tail}: {lines:?}");
        let (state, ..) = done(fire(&st, &statics, NEW, &[], &[(SHOT, "use"), (&id, "1")]));
        assert_eq!((lies(&state, kind, 2), state.buffs[0].len()), ((1, 0), 0), "{tail}: used");
    }
}

#[test]
fn a_used_up_limited_weapon_spends_nothing_and_an_older_record_keeps_its_way() {
    for (kind, tail) in KINDS.iter().enumerate() {
        let (mut st, mut statics) = board(kind);
        let mut mortar = gun("Mortar", 2, 24);
        mortar.limited = true;
        statics[1].shoot = vec![mortar.clone()];
        Rc::make_mut(&mut st.limited_used)[1] = vec!["Mortar".into()];
        let aims = [AIMS[0], ("ah", "Mortar", "bh")];
        let (state, lines, _) = done(fire(&st, &statics, NEW, &aims, &[]));
        assert_eq!(lies(&state, kind, 3), (2, 1), "{tail}: {lines:?}");
        assert_eq!(lies(&state, kind, 2).1, 0, "{tail}: the Rifle's target was attacked");
        let (state, ..) = done(fire(&st, &statics, OLD, &aims, &[]));
        assert!(lies(&state, kind, 3).0 < 2 && lies(&state, kind, 3).1 == 0, "{tail}: spent below the epoch");
        // The same weapon as the unit's only one, at one target. Nobody is asked for the unit's once-per-game feat.
        statics[0].shoot = vec![mortar];
        statics[0].precision_feat_hit = 1;
        Rc::make_mut(&mut st.limited_used)[0] = vec!["Mortar".into()];
        for (epoch, stays) in [(NEW, true), (OLD, false)] {
            let (state, lines, fired) = done(fire(&st, &statics, epoch, &[], &[]));
            assert!(!fired, "{tail} {epoch}: nothing to fire with");
            assert_eq!((lies(&state, kind, 2) == (2, 1), state.feats_used[0].is_empty()), (stays, stays), "{tail} {epoch}: {lines:?}");
        }
    }
}

/// A charge or a strike back with nothing to strike with is no attack either: once-only effects of both sides stay. Impact dice
/// are an attack of the charge.
#[test]
fn a_side_that_strikes_with_nothing_uses_up_nothing_unless_it_rolled_impact_dice() {
    for (charging, impact, epoch, stays) in [(true, false, NEW, true), (false, false, NEW, true), (true, true, NEW, false),
        (true, false, OLD, false), (false, false, OLD, false)] {
        for strikes in [false, true] {
            let (mut statics, mut st) = two_unit_melee(3, 5, 1);
            (statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules) = (epoch, true);
            if !strikes {
                statics[0].melee.clear();
            }
            let effect = |name: &str, attackers: bool| LiveMod { scope: "melee".into(), ..once(name, attackers) };
            st.buffs[0].push(effect("Blessing", false));
            st.buffs[1].push(effect("Hex", true));
            // Every die shows a 1: the Impact dice of the charge hit nobody and are an attack all the same.
            let (mut tray, mut shot) = (Tray::supplied(vec![vec![1; 3]; 9]), ShootResult::default());
            if impact {
                statics[0].ctx.impact = 1;
                impact_phase(&statics, &mut st, 0, 1, &mut tray, &mut shot, 7.0, &ChargeClosest::default(), Seams { rules_epoch: epoch, tray_exact: true, ..Seams::default() });
                assert_eq!(shot.rolls.len(), 1, "the Impact dice: {:?}", shot.rolls);
            }
            strike_phase(&statics, &mut st, 0, 1, charging, 7.0, Seams { rules_epoch: epoch, ..Default::default() }, &mut tray, &mut shot,
                StrikeSet::All, Cover::Recorded(None));
            let left = if stays && !strikes { (1, 1) } else { (0, 0) };
            assert_eq!((st.buffs[0].len(), st.buffs[1].len()), left, "charging {charging}, Impact {impact}, epoch {epoch}, strikes {strikes}");
        }
    }
}

/// A Limited weapon stays ready when no model could use it, although the unit fired: the model near enough for the Mortar has a
/// container in front of it, the one behind sees the target from too far away and has the Rifle.
#[test]
fn a_limited_weapon_without_a_die_stays_ready_beside_one_that_fires() {
    let (mut st, mut statics) = board(0);
    (st.attached, st.attached_to) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]));
    st.alive[0] = 2;
    st.positions[0] = vec![[0.0; 3], [-4.0 * IN2M, 0.0, 8.0 * IN2M]];
    st.positions[1] = vec![[-20.0 * IN2M, 0.0, 0.0]];
    st.wounds[0] = vec![1, 1];
    Rc::make_mut(&mut st.radii)[0] = vec![IN2M; 2];
    (statics[0].model_count, statics[0].wounds_max) = (2, vec![1, 1]);
    statics[0].shoot.push(ShootProfile { limited: true, ..gun("Mortar", 2, 14) });
    let walled = Terrain::build(&PlainTerrain {
        sandbox: vec![Obb { c: [6.0 * IN2M, 0.0], he: [1.5 * IN2M; 2], yaw: 0., kind: CONTAINER, slabs: vec![] }],
        cell_params: CellParams { table_size_feet: [6., 4.], grid_rotation_degrees: 0., grid_size_inches: 3., inches_to_meters: IN2M },
        ..Default::default()
    });
    for (wall, epoch, used) in [(true, NEW, false), (true, OLD, true), (false, NEW, true)] {
        let terrain = if wall { walled.clone() } else { Terrain::default() };
        let seams = Seams { rules_epoch: epoch, sighting: true, shelf_sight: true, ..Default::default() };
        let (state, lines, fired) = done(fire_on(&terrain, seams, &st, &statics, &[], &[("spot_markers:a:b", "1")]));
        assert!(fired, "wall {wall}, {epoch}: the Rifle fires: {lines:?}");
        assert_eq!(!state.limited_used[0].is_empty(), used, "wall {wall}, {epoch}: {lines:?}");
    }
}

/// The same in melee, where the weapon is named in the log when it is used up.
#[test]
fn a_limited_strike_without_a_die_is_not_used_up() {
    for (attacks, epoch, used) in [(0, NEW, false), (0, OLD, true), (2, NEW, true)] {
        let (mut statics, mut st) = two_unit_melee(3, 5, 1);
        statics[0].melee.push(ShootProfile { limited: true, ..gun("Charge", attacks, 0) });
        let (mut tray, mut shot) = (Tray::seeded(1), ShootResult::default());
        strike_phase(&statics, &mut st, 0, 1, true, 7.0, Seams { rules_epoch: epoch, ..Default::default() }, &mut tray, &mut shot,
            StrikeSet::All, Cover::Recorded(None));
        let said = shot.log.iter().any(|l| l.contains("Charge (Limited)"));
        assert_eq!((!st.limited_used[0].is_empty(), said), (used, used), "{attacks} dice, {epoch}: {:?}", shot.log);
    }
}

/// Wounds from dice that are no strike (Ravage) are an attack too, although no weapon was left to strike with.
#[test]
fn a_side_without_a_strike_that_wounds_has_attacked() {
    for (face, spent) in [(6, true), (1, false)] {
        let (mut statics, mut st) = two_unit_melee(3, 5, 1);
        (statics[0].ctx.rules_epoch, statics[0].ctx.v36_rules, statics[0].ctx.ravage) = (NEW, true, 1);
        statics[0].melee.clear();
        st.buffs[1].push(LiveMod { scope: "melee".into(), ..once("Hex", true) });
        let mut shot = ShootResult::default();
        strike_phase(&statics, &mut st, 0, 1, true, 7.0, Seams { rules_epoch: NEW, tray_exact: true, ..Default::default() },
            &mut Tray::supplied(vec![vec![face; 3]; 9]), &mut shot, StrikeSet::All, Cover::Recorded(None));
        assert_eq!(st.buffs[1].is_empty(), spent, "every die {face}: {:?}", shot.rolls);
    }
}
