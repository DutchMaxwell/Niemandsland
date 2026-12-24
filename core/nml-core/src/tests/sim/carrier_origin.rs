//! Only the model at the far end of the line has the upgrade.
use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as NEW;
use crate::terrain::{CellParams, ContainerObb, PlainTerrain, Terrain};

const PICKS: &[&str] = &[
    "Precision Spotter",
    "Piercing Spotter",
    "Precision Target",
    "Piercing Target",
    "Precision Tag",
    "Piercing Tag",
    "Spell Drain",
    "Stealth Buff",
    "Precision Fighter Buff",
    "Versatile Warrior Buff",
    "Enhanced Angelic Blessing Buff",
    "Precision Debuff",
    "Morale Debuff",
];

fn line(system: &str, rule: &str) -> (State, Vec<UnitStatic>) {
    let (mut st, mut units) = buff_line();
    st.attached = Rc::new(vec![vec![]; 4]);
    st.attached_to = Rc::new(vec![None; 4]);
    Rc::get_mut(&mut st.profiles).unwrap().list[0].game_system = system.into();
    st.bearers = vec![Rc::new(vec![(1, rule.into())])];
    st.positions[0] = vec![[5. * IN2M, 0., 0.], [0.; 3]];
    st.positions[1][0][0] = 16. * IN2M;
    st.positions[2].fill([16. * IN2M, 0., 0.]);
    units[0].spell_conduit = true;
    units[0].spell_conduit_reach_in = 12.;
    units[1].is_caster = true;
    (st, units)
}

fn reaches(st: &State, units: &[UnitStatic], rule: &str, epoch: u32, board: Option<&Terrain>) -> bool {
    let seams = Seams {
        rules_epoch: epoch,
        ..Seams::default()
    };
    let mut b = ub(rule);
    b.needs_los = board.is_some();
    b.max_targets = 5;
    match rule {
        "cast" => {
            let spell = crate::rules::Spell {
                name: "Probe".into(),
                range_in: b.range_in,
                needs_los: b.needs_los,
                ..Default::default()
            };
            best_spell_target(units, st, 1, &spell, &[true; 4], &[(0, 0)], (seams, board)).is_some()
        }
        "Mend" => mend_reach_in(st, &[0], &st.positions[0], (1, 0), epoch) <= b.range_in,
        "Spell Conduit" => !cast_origins(units, st, 1, seams).is_empty(),
        "Spell Accumulator" => battery_reaches(units, st, 0, 1, 0., false, epoch),
        _ if rule.ends_with("Buff") => utility_targets(units, st, 0, &b, seams, board).contains(&1),
        _ if rule.ends_with("Debuff") || rule == "Spell Drain" => {
            b.target = "enemy".into();
            utility_targets(units, st, 0, &b, seams, board).contains(&2)
        }
        _ => {
            b.target = "enemy".into();
            let offered = utility_targets(units, st, 0, &b, seams, board).contains(&2);
            assert_eq!(
                offered,
                precision_candidates(st, 0, &b, seams, board)
                    .iter()
                    .any(|&(_, i)| i == 2),
                "{rule}"
            );
            offered
        }
    }
}

#[test]
fn the_companions_range_cannot_be_borrowed() {
    let mut leaked = vec![];
    for rule in PICKS
        .iter()
        .copied()
        .chain(["Mend", "Spell Conduit", "Spell Accumulator"])
    {
        for system in ["gf", "gff", "aof", "aofs", "aofr"] {
            let (mut st, units) = line(system, rule);
            assert!(reaches(&st, &units, rule, NEW - 1, None), "{rule}");
            if reaches(&st, &units, rule, NEW, None) != (system == "aofr") {
                leaked.push((system, rule));
            }
            st.positions[0].swap(0, 1);
            assert!(reaches(&st, &units, rule, NEW, None), "{system} {rule}");
        }
    }
    assert!(leaked.is_empty(), "{leaked:?}");
}

#[test]
fn the_companions_view_around_a_wall_cannot_be_borrowed() {
    let board = Terrain::build(&PlainTerrain {
        containers: vec![ContainerObb {
            c: [4. * IN2M, 0.],
            he: [1. * IN2M, 1.5 * IN2M],
            yaw: 0.,
        }],
        cell_params: CellParams {
            table_size_feet: [6., 4.],
            grid_rotation_degrees: 0.,
            grid_size_inches: 3.,
            inches_to_meters: IN2M,
        },
        ..Default::default()
    });
    for rule in ["cast", "Precision Spotter", "Precision Debuff"] {
        let (mut st, units) = line("gf", if rule == "cast" { "Spell Conduit" } else { rule });
        st.positions[0][0] = [4. * IN2M, 0., 6. * IN2M];
        st.positions[1][0] = [-10. * IN2M, 0., 0.];
        st.positions[2].fill([8. * IN2M, 0., 0.]);
        assert!(reaches(&st, &units, rule, NEW - 1, Some(&board)));
        assert!(!reaches(&st, &units, rule, NEW, Some(&board)), "{rule}");
        st.positions[0].swap(0, 1);
        assert!(reaches(&st, &units, rule, NEW, Some(&board)));
    }
}

#[test]
fn the_conduit_is_the_origin_of_the_spell_in_both_directions() {
    let (mut st, units) = line("gf", "Spell Conduit");
    assert!(reaches(&st, &units, "cast", NEW - 1, None));
    assert!(!reaches(&st, &units, "cast", NEW, None));
    st.positions[0].swap(0, 1);
    assert!(reaches(&st, &units, "cast", NEW, None));
}

#[test]
fn the_carriers_own_base_sets_the_limit() {
    let rule = "Precision Tag";
    let (mut st, units) = line("gff", rule);
    st.positions[2].fill([14. * IN2M, 0., 0.]);
    Rc::make_mut(&mut st.radii)[0] = vec![IN2M, 0.5 * IN2M];
    assert!(!reaches(&st, &units, rule, NEW, None));
    st.bearers[0] = Rc::new(vec![(0, rule.into()), (1, rule.into())]);
    assert!(reaches(&st, &units, rule, NEW, None));
    st.bearers.clear();
    assert!(reaches(&st, &units, rule, NEW, None));
    st.carried_rules = vec![Rc::new(std::collections::BTreeMap::from([(rule.to_owned(), 1)]))];
    assert!(!reaches(&st, &units, rule, NEW, None));
}
