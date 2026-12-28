//! What the computer is offered and what it fears of a plain unit (army books 3.6.1: Rapid Charge mark, Versatile Reach, Speed Feat,
//! Grounded Speed): the menu counts the inches the charge itself counts.
use super::joined_charge::{charged_over, facing, rapid_charge_mark, wood};
use super::*;
use crate::acts::PENDING_EPOCH_CHARGE_COUNT as NEW;

const HELP: [&str; 5] = ["nothing", "Rapid Charge Mark", "Versatile Reach", "Speed Feat", "Grounded Speed"];

/// The squad of `facing` without its Hero, `gap` inches before the enemy, with `help` on its side; the ground it stands on.
fn plain(help: &str, gap: f64, epoch: u32) -> (State, Vec<UnitStatic>, crate::terrain::Terrain) {
    let (mut st, mut statics) = facing(&[], &[], 0, gap, epoch);
    (st.alive[1], st.positions[1], st.wounds[1]) = (0, Vec::new(), Vec::new());
    Rc::make_mut(&mut st.radii)[1].clear();
    (Rc::make_mut(&mut st.attached)[0], Rc::make_mut(&mut st.attached_to)[1]) = (Vec::new(), None); // a unit that never had a Hero
    statics.iter_mut().for_each(|s| s.rules_epoch = epoch);
    match help {
        "Rapid Charge Mark" => { statics[0].rapid_charge_grant_in = 4.0; st.buffs[2].push(rapid_charge_mark()); }
        "Versatile Reach" => statics[0].versatile_reach_charge_in = Some(2.0),
        "Speed Feat" => {
            (st.round, st.rounds_total) = (4, 4);
            statics[0].speed_feat = Some(crate::unit::SpeedFeatSpec { name: "Speed Feat".into(), advance_mod: 2.0, rush_mod: 4.0 });
        }
        "Grounded Speed" => {
            st.positions[..3].iter_mut().flatten().for_each(|p| p[0] += 1.6 * IN2M); // beside the wood, not in it
            statics[0].grounded_speed = Some(crate::unit::GroundedSpeedSpec { advance_mod: 2, rush_mod: 4, terrain_within_in: 1.0 });
        }
        _ => {}
    }
    (st, statics, if help == "Grounded Speed" { wood(-3, 0) } else { super::lent_moves::open_ground() })
}

/// The gate, the check of the nearest enemy and the menu the shipped search picks from, with the way round walls and units.
fn offered(st: &State, statics: &[UnitStatic], ground: &crate::terrain::Terrain) -> [bool; 3] {
    let gap = geom::edge_gap_in(&st.positions[0], &st.radii[0], &st.positions[2], &st.radii[2], DEFAULT_BASE_RADIUS_M).max(0.0);
    let tuning = crate::menu::Tuning { charge_needs_path: true, ..Default::default() };
    [!crate::gate::charge_illegal(st, statics, ground, 0, 2, gap, None, None), valid_charge_target(st, statics, Some(ground), 0, 2),
        crate::menu::candidates_tuned(st, ground, statics, 0, &mut Scratch::default(), tuning).iter().any(|c| c.kind == CHARGE)]
}

/// Half inch by half inch from 11.5 to 17: from 254 what is offered is fought and the other way round. One epoch below nobody was
/// offered more than his printed twelve.
#[test]
fn a_plain_unit_is_offered_the_charge_it_can_make() {
    for help in HELP {
        for epoch in [NEW - 1, NEW] {
            let mut furthest = 0.0f64;
            for half in 0..12 {
                let gap = 11.5 + f64::from(half) * 0.5;
                let (st, statics, ground) = plain(help, gap, epoch);
                let (_, fought) = charged_over(&ground, &st, &statics, epoch);
                let seen = offered(&st, &statics, &ground);
                assert_eq!(seen, [fought && (epoch >= NEW || gap <= 12.0); 3], "{help}, {gap} inches, epoch {epoch}");
                if fought { furthest = furthest.max(gap); }
            }
            assert_eq!(furthest > 12.0, help != "nothing", "{help} at {epoch}: {furthest}");
        }
    }
}

/// What the computer fears: the enemy who gets there with those inches strikes, one epoch below he was not counted.
#[test]
fn the_reply_counts_the_same_inches() {
    for help in &HELP[1..] {
        for (epoch, feared) in [(NEW - 1, false), (NEW, true)] {
            let (st, statics, ground) = plain(help, 13.5, epoch);
            let (gap, reach) = speed_charge_in(&statics, &st, Some(&ground), 0, 2, epoch);
            assert_eq!(gap <= reach, feared, "{help} at {epoch}: {gap} of {reach}");
        }
    }
}

/// Beside a wood Grounded Speed takes the enemy two inches further before he shoots.
#[test]
fn the_reply_shoots_after_the_whole_advance() {
    for (epoch, inches) in [(NEW - 1, 6.0), (NEW, 8.0)] {
        let (st, statics, ground) = plain("Grounded Speed", 20.0, epoch);
        assert_eq!(reply_advance_in(&statics, &st, Some(&ground), 0), inches, "at {epoch}");
        let (st, statics, ground) = plain("nothing", 20.0, epoch);
        assert_eq!(reply_advance_in(&statics, &st, Some(&ground), 0), 6.0, "at {epoch}, no rule");
    }
}

/// A joined unit advances in one piece: the two inches count where squad and Hero both have them.
#[test]
fn the_slowest_member_sets_the_advance() {
    for (who, inches) in [(&[0][..], 6.0), (&[1], 6.0), (&[0, 1], 8.0)] {
        let (mut st, mut statics) = facing(&[], &[], 0, 20.0, NEW);
        st.positions[..3].iter_mut().flatten().for_each(|p| p[0] += 1.6 * IN2M);
        statics.iter_mut().for_each(|s| s.rules_epoch = NEW);
        for &u in who { statics[u].grounded_speed = Some(crate::unit::GroundedSpeedSpec { advance_mod: 2, rush_mod: 4, terrain_within_in: 1.0 }); }
        assert_eq!(reply_advance_in(&statics, &st, Some(&wood(-3, 0)), 0), inches, "with the rule: {who:?}");
    }
}

/// The estimate asks that advance: a rifle of 24 inches is feared 31 inches away only from beside the wood.
#[test]
fn the_estimate_shoots_after_the_whole_advance() {
    for (help, gap, epoch, feared) in [("Grounded Speed", 31.0, NEW - 1, false), ("Grounded Speed", 31.0, NEW, true), ("nothing", 31.0, NEW, false), ("nothing", 29.0, NEW, true)] {
        let (st, statics, ground) = plain(help, gap, epoch);
        let o = ReplyOpts { v2: true, by_speed: true, range_edge: true, board: Some(&ground), ..ReplyOpts::default() };
        let wounds = reply_threat_core(&statics, &st, st.player[2], epoch, o)[2];
        assert_eq!(wounds > 0.0, feared, "{help}, {gap} inches, epoch {epoch}: {wounds}");
    }
}

/// The battle log names the inches this charge had, not always twelve.
#[test]
fn the_log_names_the_inches_of_this_charge() {
    for (help, epoch, said) in [("Versatile Reach", NEW - 1, 12), ("Versatile Reach", NEW, 14), ("nothing", NEW, 12)] {
        let (mut st, statics, ground) = plain(help, if help == "nothing" { 11.0 } else { 13.5 }, epoch);
        let first = st.positions[0][0];
        st.positions[0][1] = [first[0] - 1.3 * IN2M, 0.0, first[2]]; // right behind the first, so he closes in after the landing
        let mut action = buff_action(None);
        (action.kind, action.charge) = (CHARGE, Some("b".into()));
        let (_, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &ground, super::joined_allowance::seams(epoch),
            &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap();
        let line = shot.log.iter().find(|l| l.contains("close in to base contact")).unwrap_or_else(|| panic!("{help} at {epoch}: {:?}", shot.log));
        assert!(line.contains(&format!("up to {said}\"")), "{help} at {epoch}: {line}");
    }
}

/// So does the line about a charge drawn by hand: the first model has an inch left for the half inch into contact, the second none after its
/// detour, so it stays.
#[test]
fn the_log_names_the_inches_of_a_charge_drawn_by_hand() {
    for (epoch, said) in [(NEW - 1, 12), (NEW, 14)] {
        let (st, statics, ground) = plain("Versatile Reach", 13.5, epoch);
        let from = st.positions[0].clone();
        let placed: Vec<[f64; 3]> = from.iter().map(|p| [p[0] + 13.0 * IN2M, p[1], p[2]]).collect();
        let trails = from.iter().zip(&placed).zip([0.0, 0.5]).map(|((a, b), back)| vec![[a[0], a[2]], [a[0] - back * IN2M, a[2]], [b[0], b[2]]]).collect();
        let mut action = buff_action(None);
        (action.kind, action.charge, action.dest) = (CHARGE, Some("b".into()), Some(placed[0]));
        let mut tray = Tray::supplied_with(vec![], true);
        tray.place(placed, trails);
        resolve_stochastic_tray_on_board(&statics, &st, &action, &ground, super::joined_allowance::seams(epoch),
            &mut crate::rng::GodotRng::new(0), &mut tray).unwrap();
        let lines: Vec<String> = tray.all_lines().into_iter().map(|l| l.text).collect();
        let line = lines.iter().find(|l| l.contains("at their band")).unwrap_or_else(|| panic!("at {epoch}: {lines:?}"));
        assert!(line.contains(&format!("up to {said}\"")), "at {epoch}: {line}");
    }
}
