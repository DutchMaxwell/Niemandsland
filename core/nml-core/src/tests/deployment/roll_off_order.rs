//! The roll-off winner of one pair of dice and the first Re-Deployment side, as the core names them
//! (`deployment::roll_off_winner`, `deployment::redeploy_first_side`). Book text: GF / AoF Advanced Rulebook v3.6.0 p.4
//! ROLL-OFFS ("The player with the highest result wins the roll-off, and in the event of a tie the players must re-roll")
//! and p.7 ("On the first round of the game, the player that won the deployment roll-off gets the first turn"); army
//! books 3.6.1 Re-Deployment ("starting with the player that activates next").

use crate::deployment::{redeploy_first_side, roll_off_seeded, roll_off_winner};

#[test]
fn the_higher_die_wins_and_a_tie_names_no_winner() {
    for a in 1..=6 {
        for b in 1..=6 {
            let want = if a > b { 1 } else if b > a { 2 } else { 0 };
            assert_eq!(roll_off_winner(a, b), want, "dice {a} vs {b}");
        }
    }
}

#[test]
fn a_value_that_is_no_die_result_names_no_winner() {
    for (a, b) in [(0, 3), (3, 0), (7, 2), (2, 7), (-1, 4), (0, 0)] {
        assert_eq!(roll_off_winner(a, b), 0, "dice {a} vs {b}");
    }
}

#[test]
fn the_rolled_roll_off_names_the_winner_of_its_last_pair() {
    for seed in 0..200 {
        let r = roll_off_seeded(seed);
        let &(a, b) = r.attempts.last().expect("one pair at least");
        assert_eq!(r.winner, roll_off_winner(a, b), "seed {seed}");
        for &(x, y) in &r.attempts[..r.attempts.len() - 1] {
            assert_eq!(roll_off_winner(x, y), 0, "seed {seed}: only ties roll again");
        }
    }
}

#[test]
fn the_roll_off_winner_places_the_first_re_deployment_unit() {
    assert_eq!(redeploy_first_side(1), 1);
    assert_eq!(redeploy_first_side(2), 2);
    for none in [0, 3, -1] {
        assert_eq!(redeploy_first_side(none), 0, "winner {none}");
    }
}
