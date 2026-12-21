//! `PENDING_EPOCH_CHAIN_CASUALTY_COUNT` (183) on a REAL board: from 183 the casualty pick counts a host's joined
//! Heroes, so a group of more than two bodies runs the coherency pick, which reads every member's base. The boards
//! are recorded table states with joined Heroes and kits (`tests/fixtures/joined_engaged_*.jsonl`, real army lists,
//! decoded by the loader the doors use), so every member's profile comes from the capture, never a hand-built table.

use nml_core::acts::{load_acts, PENDING_EPOCH_CHAIN_CASUALTY_COUNT};
use nml_core::casualty::{casualty_order, chain_casualty_order};
use nml_core::state::State;

const FIXTURES: [&str; 3] = ["joined_engaged_gf_s7", "joined_engaged_gf_s13", "joined_engaged_aof_s20"];

/// Every recorded host with a joined Hero whose own models are at most two but whose group is longer: the case
/// 183 moves from the short cut onto the coherency pick.
fn joined_groups(st: &State) -> Vec<usize> {
    (0..st.roster.len())
        .filter(|&u| st.attached_to[u].is_none() && !st.attached[u].is_empty())
        .filter(|&u| {
            let own = casualty_order(st, u).map_or(0, |o| o.len());
            let group = st.positions[u].len() + st.attached[u].iter().map(|&h| st.positions[h].len()).sum::<usize>();
            own > 0 && own <= 2 && group > 2
        })
        .collect()
}

/// RED/GREEN: below 183 the short cut keeps the value order; at 183 the same recorded groups run the coherency pick
/// on their recorded profiles and return a permutation of the unit's models, with no panic.
#[test]
fn a_joined_hero_group_on_a_recorded_board_runs_the_coherency_pick_at_183() {
    let (old, new) = (PENDING_EPOCH_CHAIN_CASUALTY_COUNT - 1, PENDING_EPOCH_CHAIN_CASUALTY_COUNT);
    let mut seen = 0;
    let acts = FIXTURES.iter().flat_map(|f| {
        let path = format!("{}/tests/fixtures/{f}.jsonl", env!("CARGO_MANIFEST_DIR"));
        load_acts(&path).unwrap_or_else(|e| panic!("{e}")).acts
    });
    for (a, act) in acts.enumerate() {
        let st = &act.state;
        for u in joined_groups(st) {
            assert!(st.roster.profile[u] < st.profiles.list.len(), "act {a} unit {u}: a recorded profile index");
            for &h in st.attached[u].iter() {
                assert!(st.roster.profile[h] < st.profiles.list.len(), "act {a} hero {h}: a recorded profile index");
            }
            let value = casualty_order(st, u).expect("kits recorded");
            assert_eq!(chain_casualty_order(st, u, None, old), Some(value.clone()), "act {a} unit {u}: 182 keeps the short cut");
            let mut picked = chain_casualty_order(st, u, None, new).expect("kits recorded");
            picked.sort_unstable();
            let mut want = value;
            want.sort_unstable();
            assert_eq!(picked, want, "act {a} unit {u}: 183 orders the same models");
            seen += 1;
        }
    }
    assert!(seen > 0, "fixture: the recorded game has a joined-Hero group of more than two bodies");
}
