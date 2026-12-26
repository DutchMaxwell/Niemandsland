//! The owner places every Deadly wound: each one goes to one model and deals its damage there and nowhere else (GF / AoF Core Rules
//! v3.6.1 p. 2). The card's preview (`wound_alloc_options`) and the landing spend the clicks alike.
use super::super::cast_fold_tests::alloc_state;
use super::blast_spill_owner_choice::step_seams;
use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as NEW;
use crate::state::Kit;

fn model(k: usize, tough: i64, wounds: i64) -> (Kit, [f64; 3], i64) {
    (Kit { weapons: vec![k as u16], equipment: 0, wounds_max: tough }, [k as f64 * 0.04, 0.0, 0.0], wounds)
}

/// Lands the Deadly wounds `deadly` (the damage of each) and then `pool` wounds on unit 0 as `picks` say. Returns the wounds left per
/// slot (the unit's models, then its Heroes'), or `None` when the board has nothing to choose.
fn land(st: &State, deadly: &[i64], pool: i64, picks: &[usize], epoch: u32) -> Option<Vec<i64>> {
    let mut next = st.clone();
    let mut tray = Tray::supplied(vec![]);
    tray.offer_wound_alloc("q".into(), Some(picks.to_vec()));
    let groups: Vec<(i64, i64)> = deadly.iter().map(|&x| (1, x)).collect();
    let mut alloc = open_alloc_id(st, 0, "q", (pool, &groups), &mut tray);
    alloc.as_ref()?;
    for (n, x) in groups {
        land_deadly_group(&mut next, 0, n, x, step_seams(epoch), &mut alloc, &mut 0);
    }
    land_pool_picked(&mut next, 0, pool, alloc.as_mut().unwrap(), &mut tray, epoch);
    assert_eq!(tray.feed().unwrap().wound_choices[0].bad, None);
    let chain = std::iter::once(0).chain(st.attached[0].iter().copied());
    Some(chain.flat_map(|u| st.positions[u].iter().map(move |p| (u, *p)))
        .map(|(u, p)| next.positions[u].iter().position(|q| *q == p).map_or(0, |m| next.wounds[u][m])).collect())
}

#[test]
fn preview_and_landing_agree_after_every_click_on_random_boards() {
    let mut seed: u64 = 0x0DEA_D1E5_0000_0291;
    let mut below = |n: usize| -> usize {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (seed >> 33) as usize % n
    };
    let (mut second_model, mut ignored, mut on_hero, mut mixed, mut bound) = (0, 0, 0, 0, 0);
    for board in 0..512 {
        let host: Vec<_> = (0..1 + below(5)).map(|k| {
            let tough = [1, 3, 3, 6][below(4)];
            model(k, tough, if below(3) == 0 { 1 + below(tough as usize) as i64 } else { tough })
        }).collect();
        let n = host.len();
        let heroes: Vec<_> = (0..below(3)).map(|h| vec![model(20 + h, 3, 3)]).collect();
        let st = alloc_state(["gf", "aof"][board % 2], host, heroes);
        let deadly: Vec<i64> = (0..1 + below(4)).map(|_| [0, 1, 3, 3, 6][below(5)]).collect();
        let pool = below(4);
        assert_eq!(land(&st, &deadly, pool as i64, &[], NEW), land(&st, &deadly, pool as i64, &[], NEW - 1), "board {board}: left to the game");
        let mut picks: Vec<usize> = Vec::new();
        for k in 0..deadly.len() + pool {
            let opts = wound_alloc_options(&st, 0, &picks, &deadly, NEW);
            let free: Vec<usize> = opts.legal.iter().copied().filter(|s| !opts.tough_blocked.contains(s)).collect();
            if free.is_empty() { break; }
            // A click on a refused model would land on the wounded one.
            let (lots, plain) = (&deadly[..deadly.len().min(k + 1)], (k + 1).saturating_sub(deadly.len()) as i64);
            if let (Some(&no), Some(lead), true) = (opts.tough_blocked.first(), opts.tough_lead, k < deadly.len()) {
                assert_eq!(land(&st, lots, plain, &[&picks[..], &[no]].concat(), NEW), land(&st, lots, plain, &[&picks[..], &[lead]].concat(), NEW));
                bound += 1;
            }
            let pick = free[below(free.len())];
            let killed = opts.kills.contains(&pick);
            let before = opts.remaining[pick];
            picks.push(pick);
            let after = wound_alloc_options(&st, 0, &picks, &deadly, NEW).remaining;
            assert_eq!(after[pick], (before - opts.deals).max(0), "board {board} click {k}");
            assert_eq!(killed, after[pick] == 0, "board {board} click {k}");
            let Some(left) = land(&st, lots, plain, &picks, NEW) else { break };
            assert_eq!(left, after, "board {board}: {picks:?} of {deadly:?} and {pool}");
            let dead_before = k > 0 && k < deadly.len() && deadly[k - 1] >= 3 && picks[k - 1] != pick;
            second_model += dead_before as usize;
            ignored += (k < deadly.len() && deadly[k] == 0) as usize;
            on_hero += (pick >= n) as usize;
            mixed += (k >= deadly.len()) as usize;
        }
    }
    assert!([second_model, ignored, on_hero, mixed, bound].iter().all(|&c| c > 40), "{second_model} {ignored} {on_hero} {mixed} {bound}");
}

/// Two Deadly(3) wounds and a plain one on Tough(6) models: the second Deadly wound stays on the wounded model.
#[test]
fn a_wound_bound_to_the_wounded_model_spends_its_click_from_199() {
    let st = alloc_state("gf", (0..3).map(|k| model(k, 6, 6)).collect(), vec![]);
    assert_eq!(land(&st, &[3, 3], 1, &[0, 0, 1], NEW), Some(vec![0, 5, 6]));
    assert_eq!(land(&st, &[3, 3], 1, &[0, 1], NEW - 1), Some(vec![0, 5, 6]), "before, it spent none");
    assert_eq!(wound_alloc_options(&st, 0, &[0], &[3, 3], NEW).remaining, vec![3, 6, 6]);
    assert_eq!(wound_alloc_options(&st, 0, &[0], &[3, 3], NEW - 1).remaining, vec![5, 6, 6], "before, a click was one wound");
}

/// The wounded Tough model comes before the next Tough model, not before a model without Tough.
#[test]
fn a_model_without_tough_may_take_a_deadly_wound_from_199() {
    let st = alloc_state("gf", vec![model(0, 3, 2), model(1, 1, 1), model(2, 3, 3)], vec![]);
    let opts = wound_alloc_options(&st, 0, &[], &[3], NEW);
    assert_eq!((opts.legal, opts.tough_blocked, opts.kills), (vec![0, 1, 2], vec![2], vec![0, 1, 2]));
    assert_eq!(land(&st, &[3], 0, &[1], NEW), Some(vec![2, 0, 3]));
    assert_eq!(land(&st, &[3], 0, &[1], NEW - 1), Some(vec![0, 1, 3]));
}
