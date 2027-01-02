//! `PENDING_EPOCH_HERO_OWN_BASE` (AoF: Regiments Advanced Rules v3.6.1, Measuring Distances, and Heroes & Units with Mixed Base Sizes): a Hero
//! in a block stands on his own square or rectangular base, turned with the block. Another unit reads the gap to that base, its corner too, and
//! a charge that touches nothing but this corner is in contact. One epoch below he is a round base in his square.
use super::charge_align::{duel, fight_out, no_room_in_front};
use super::*;
use crate::acts::PENDING_EPOCH_HERO_OWN_BASE as NEW;
use crate::mv::step::tests::board;
use crate::regiment::{block, gap_in, rects_ahead_m, rects_gap_m, rects_hit, shapes};
use crate::regiment_move::{check, stood, units_gap_in, Mode, Pose};
use crate::terrain::Obb;

/// Unit `host` of `st` with its model `k` taken by a Hero, unit 3.
fn led(mut st: State, host: usize, k: usize) -> State {
    st.positions[3] = vec![st.positions[host].remove(k)];
    (st.regiment[3], st.alive[3]) = (None, 1);
    st.alive[host] -= 1;
    let mut radii = (*st.radii).clone();
    radii[host].truncate(st.positions[host].len());
    radii[3].truncate(1);
    let (mut attached, mut attached_to) = ((*st.attached).clone(), (*st.attached_to).clone());
    (attached[host], attached_to[3]) = (vec![3], Some(host));
    (st.radii, st.attached, st.attached_to) = (Rc::new(radii), Rc::new(attached), Rc::new(attached_to));
    st
}

/// A small square `he` metres to each side with its centre on `c` (metres), looking along +z.
fn probe(c: [f64; 2], he: f64) -> Vec<Obb> {
    vec![Obb { c, he: [he; 2], yaw: 0.0, kind: crate::terrain::NONE, slabs: Vec::new() }]
}

/// Every reading of the Hero, worked out by hand: a 50 x 75 mm base in a block that faces +x, so 75 mm run along x and 50 mm along z.
#[test]
fn his_base_is_turned_with_the_block() {
    let mut st = led(duel("aofr", 0.0, 0.0, 0.0), 0, 0);
    st.positions[1].iter_mut().for_each(|p| p[0] -= 20.0 * IN2M);
    st.regiment[1].as_mut().unwrap().anchor[0] -= 20.0 * IN2M;
    own_base(&mut st, &[3], 0.05);
    let (mut list, hero) = (st.profiles.list.clone(), st.roster.profile[3]);
    (list[hero].base_w_mm, list[hero].base_d_mm) = (50.0, 75.0);
    st.profiles = Rc::new(crate::state::Profiles { list, index: Default::default() });
    Rc::make_mut(&mut st.radii)[3] = vec![0.0375];
    let b = block(&st, 0).unwrap();
    st = stood(&st, 0, Pose { centre: b.centre, facing_rad: std::f64::consts::FRAC_PI_2 }).unwrap();
    let [x, _, z] = st.positions[3][0];
    for (epoch, ahead, beside, corner) in [(NEW, 0.0, 0.0125, 0.0), (NEW - 1, 0.0, 0.0, 0.0375 * (2.0_f64.sqrt() - 1.0))] {
        st.command_epoch = epoch;
        let gap = |c: [f64; 2]| rects_gap_m(&probe(c, 0.001), &st, 3);
        let near = |got: f64, want: f64, what: &str| assert!((got - want).abs() < 1e-4, "{what} at {epoch}: {got} for {want}");
        near(gap([x + 0.0375 + 0.011, z]), 0.01 + ahead, "before his front");
        near(gap([x, z + 0.025 + 0.0135]), beside, "beside him, 12.5 mm from his base");
        if epoch < NEW { near(gap([x + 0.0385, z + 0.0385]), corner, "off the corner of the circle"); }
        let on = probe([x + 0.0365, z + 0.024], 0.001); // wholly on his corner
        assert_eq!(rects_hit(&on, &st, 3, 0.0005), epoch >= NEW, "his corner at {epoch}");
        // a square that looks along +z comes from behind z: it meets the long side of his base, near its end
        let way = rects_ahead_m(&probe([x + 0.036, z - 0.2], 0.001), &shapes(&st, 3));
        if epoch >= NEW { near(way, 0.2 - 0.025 - 0.001, "the way to him"); } else { assert!(way > 0.184, "the way to the circle: {way}"); }
    }
}

/// Only the corner of the charger's Hero comes to the target, which has to turn to close up: in contact, so the melee is fought.
#[test]
fn a_charge_that_touches_with_its_heros_corner_is_fought() {
    for (epoch, fights) in [(NEW, true), (NEW - 1, false)] {
        let st = led(no_room_in_front(), 0, 4);
        let (after, log, _) = fight_out(st, epoch, &[], &board(vec![]), Some(0), [None, None], |_, _, faces| vec![1; faces]);
        assert_eq!(log.contains(&"Charge: b turns to close up on a".to_string()), fights, "the target turns at {epoch}: {log:#?}");
        assert_eq!(log.iter().any(|l| l.starts_with("a strikes")), fights, "a melee at {epoch}: {log:#?}");
        assert_eq!(after.fatigued[0], fights, "fatigued at {epoch}");
    }
}

/// Unit "a" goes ahead by `mode` and ends beside the Hero of another block, `diag` inches off the corner of his base on both axes.
fn beside(diag: f64, mode: Mode, epoch: u32) -> Result<(), String> {
    let mut st = led(duel("aofr", 0.0, 0.0, 0.0), 1, 4);
    st.command_epoch = epoch;
    let hero = st.positions[3][0];
    let side = (hero[0] - st.positions[1][0][0]).signum();
    let half = block(&st, 0).unwrap().half_extents;
    let end = [hero[0] + side * (0.0125 + diag * IN2M + half[0]), hero[2] + 0.0125 + diag * IN2M + half[1]];
    st = stood(&st, 0, Pose { centre: [end[0], 0.0, end[1] + 4.0 * IN2M], facing_rad: std::f64::consts::PI }).unwrap();
    let to = Pose { centre: [end[0], 0.0, end[1]], facing_rad: std::f64::consts::PI };
    check(&st, 0, "a", to, mode, 6.0).map(|_| ())
}

/// 0.9" from his corner is within the inch, and a charge may touch it but not end on it; the round base leaves room for both.
#[test]
fn no_block_ends_within_an_inch_of_his_corner() {
    let walk = |gap: f64, epoch: u32| beside(gap / 2.0_f64.sqrt(), Mode::Advance, epoch);
    assert_eq!(walk(1.02, NEW), Ok(()));
    assert!(walk(0.9, NEW).is_err_and(|why| why.contains("ends 0.90\" from")), "{:?}", walk(0.9, NEW));
    assert_eq!(walk(0.9, NEW - 1), Ok(()), "the round reading");
    let charge = |diag: f64, epoch: u32| beside(diag, Mode::Charge, epoch);
    assert_eq!(charge(0.0, NEW), Ok(()));
    assert!(charge(-0.1, NEW).is_err_and(|why| why.contains("would end on")), "{:?}", charge(-0.1, NEW));
    assert_eq!(charge(-0.1, NEW - 1), Ok(()), "the round reading");
}

/// A Hero whose block has fallen has no tray to be turned with: he stays the round base he was.
#[test]
fn a_hero_without_his_block_stays_round() {
    let mut st = led(duel("aofr", 0.0, 8.0, 180.0), 1, 4);
    st.command_epoch = NEW;
    (st.positions[1], st.alive[1]) = (Vec::new(), 0);
    assert!(matches!(shapes(&st, 3), crate::regiment::Shapes::Discs(_)));
    assert!(gap_in(&st, 0, 3).is_some() && units_gap_in(&st, 0, 3).is_some());
}

/// A pair that is too far off is not measured: the least gap and the overlap of two groups are those of every pair, to the last digit.
#[test]
fn what_is_not_measured_changes_no_answer() {
    let mut st = led(duel("aofr", 0.0, 8.0, 180.0), 1, 4);
    st.command_epoch = NEW;
    let mut state = 20_270_102_u64;
    let mut roll = || { state = state.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407); (state >> 33) as f64 / f64::from(1_u32 << 31) };
    let (mut touching, mut apart) = (0, 0);
    for _ in 0..4000 {
        let c = [(roll() - 0.5) * 0.3, (roll() - 0.5) * 0.3];
        let own: Vec<Obb> = (0..3).map(|k| Obb { c: [c[0] + 0.05 * f64::from(k), c[1]], he: [0.0125, 0.0125 + 0.025 * roll()], yaw: 6.3 * roll(), kind: crate::terrain::NONE, slabs: Vec::new() }).collect();
        for v in [1, 3] {
            let crate::regiment::Shapes::Bases(theirs) = shapes(&st, v) else { panic!("unit {v} stands on real bases") };
            let every = own.iter().flat_map(|a| theirs.iter().map(move |b| crate::regiment::obb_gap_m(a, b))).fold(f64::INFINITY, f64::min);
            let on = own.iter().any(|a| theirs.iter().any(|b| crate::regiment::obbs_overlap(a, b, 0.0005)));
            assert_eq!((rects_gap_m(&own, &st, v).to_bits(), rects_hit(&own, &st, v, 0.0005)), (every.to_bits(), on), "unit {v}: {own:?}");
            if on { touching += 1 } else { apart += 1 }
        }
    }
    assert!(touching > 500 && apart > 500, "both answers are asked: {touching} and {apart}");
}
