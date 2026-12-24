//! Army books 3.6.1. The host prefers +1 to hit, the joined Hero prefers AP(+1).
use super::lent_rules::table;
use super::*;
use crate::acts::{EPOCH_198_GRANT_SCOPE as OLD, EPOCH_199_MARK_GRANTS as NEW};

#[derive(Copy, Clone, Debug)]
enum Attack { Shot, Split, Charge }
use Attack::*;

fn run(rule: &str, attack: Attack, epoch: u32, host: bool, hero: bool) -> (State, ShootResult) {
    let book = if rule == "Watchborn" { ("gf", "watch_brothers") } else { ("aof", "duchies_of_vinci") };
    let a = [rule];
    let h = ["Hero", rule];
    let (mut units, mut st) = table(book, if host { &a } else { &[] }, if hero { &h } else { &["Hero"] }, epoch);
    let at = |x: f64, z: f64| [x * IN2M, 0.0, z * IN2M];
    st.positions = [0.0, 2.0, 8.0, 19.0].map(|x| vec![at(x, 0.0)]).to_vec();
    st.bands = vec![crate::state::Bands { advance: 6.0, rush: 12.0, charge: None }; 4];
    st.round = 1;
    st.wound_frac.fill(0.0);
    st.wounds[2] = vec![30];
    st.versatile_pick_round.fill(-1);
    st.versatile_pick_mode.fill(0);
    for (i, u) in units.iter_mut().take(4).enumerate() {
        u.model_count = 1;
        u.wounds_max = st.wounds[i].clone();
        u.ctx.quality = if i == 0 { 5 } else { 3 };
        u.ctx.defense = 4;
        for p in u.melee.iter_mut().chain(u.shoot.iter_mut()) {
            p.attacks = 1;
            p.count = 1;
            p.ap = 0;
        }
        if i > 1 {
            u.melee.clear();
            u.shoot.clear();
        }
    }
    let seams = Seams { rules_epoch: epoch, hero_attach: true, tray_exact: true, ..Seams::default() };
    let mut tray = Tray::supplied(vec![vec![1], vec![1]]);
    let action = if matches!(attack, Charge) {
        tray.place(vec![at(6.0, 0.0), at(6.0, 2.0)], vec![]);
        vr_charge()
    } else if matches!(attack, Split) {
        st.positions[2] = vec![at(-4.0, 0.0)];
        st.positions[3] = vec![at(8.0, 0.0)];
        let aim = |member: &str, target: &str| crate::io::SplitShot {
            member: member.into(), weapon: "Gun".into(), target: target.into(),
        };
        Action { kind: HOLD, shoot: Some("b".into()), charge: None,
            split: Some(vec![aim("a", "b"), aim("ah", "bh")]), ..vr_charge() }
    } else {
        Action { kind: HOLD, shoot: Some("b".into()), charge: None, ..vr_charge() }
    };
    resolve_stochastic_tray_on_board(&units, &st, &action, &Terrain::default(), seams,
        &mut crate::rng::GodotRng::new(0), &mut tray).unwrap()
}

fn shared(rule: &str, attack: Attack) {
    let (st, shot) = run(rule, attack, NEW, true, true);
    let hits: Vec<_> = shot.rolls.iter().filter(|r| r.kind == "attack").map(|r| r.target).collect();
    assert_eq!(&st.versatile_pick_mode[..2], &[1, 1], "{rule} {hits:?} {:?}", shot.log);
    assert_eq!(hits, [4, 2]);
    assert_eq!(shot.log.iter().filter(|l| l.starts_with(rule)).count(), 1);
}

#[test]
fn watchborn_volley() { shared("Watchborn", Shot); }
#[test]
fn watchborn_charge() { shared("Watchborn", Charge); }
#[test]
fn vinci_tech_volley() { shared("Vinci Tech", Shot); }
#[test]
fn vinci_tech_charge() { shared("Vinci Tech", Charge); }

#[test]
fn split_fire_against_each_members_closest_enemy() {
    for rule in ["Watchborn", "Vinci Tech"] { shared(rule, Split); }
}

#[test]
fn no_bonus_for_a_member_without_the_rule_and_no_change_to_old_picks() {
    for rule in ["Watchborn", "Vinci Tech"] {
        for attack in [Shot, Split, Charge] {
            for (host, hero, epoch, modes) in [(true, false, NEW, [1, 0]), (false, true, NEW, [0, 2]), (true, true, OLD, [1, 2])] {
                let (st, shot) = run(rule, attack, epoch, host, hero);
                assert_eq!(&st.versatile_pick_mode[..2], &modes, "{rule} {attack:?} {:?}", shot.log);
            }
        }
    }
}
