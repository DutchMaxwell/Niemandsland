use super::a_flight_ends_clear_199::{pieces, table};
use super::a_move_on_foot_ends_clear_199::{stand, walk};
use crate::acts::EPOCH_199_MARK_GRANTS as LIVE;

// A move can be granted less than its band for two reasons: the Difficult cap (GF / AoF Core Rules v3.6.1 p. 2), and the whole unit
// stopping sooner to keep its models together (Unit Coherency, p. 1). The core notes the second, so the log names the right one.

/// Budget and note of an Advance (6") or Rush (12") of `own` towards the far side, others at `others`, with or without a wood.
fn granted(epoch: u32, own: &[(f64, f64)], others: &[(f64, f64)], band: f64, wood: bool) -> (f64, Option<f64>) {
    let t = if wood { pieces(crate::terrain::FOREST, vec![[5.0, 0.0, 0.5, 20.0]], vec![]) } else { table() };
    let (land, _) = walk(&t, epoch, &stand(own, others, 2), (20.0, 0.0), band);
    (land.budget_in, land.notes.shortened_from)
}

#[test]
fn a_unit_that_stops_sooner_to_stay_together_says_so() {
    let pair = [(0.0, 0.0), (0.0, 2.2)];
    let ten: Vec<(f64, f64)> = (0..10).map(|i| (-1.6 * f64::from(i / 5), 1.6 * f64::from(i % 5) - 3.2)).collect();
    // On free ground: only the unit's own coherency.
    assert_eq!(granted(LIVE, &ten, &[(4.0, 2.0)], 6.0, false), (4.5, Some(6.0)));
    assert_eq!(granted(LIVE, &ten, &[(3.0, 0.0)], 12.0, false), (3.0, Some(12.0)));
    // A wood on the way of a Rush: the cap alone, then the cap and a shorter move on top.
    assert_eq!(granted(LIVE, &ten, &[(6.0, 0.0)], 12.0, true), (6.0, None));
    assert_eq!(granted(LIVE, &ten, &[(4.0, 2.0)], 12.0, true), (4.5, Some(6.0)));
    assert_eq!(granted(LIVE, &pair, &[(5.0, 0.0)], 12.0, true), (3.0, Some(6.0)));
    // Three others across the way: the unit steps aside and has its whole band again.
    assert_eq!(granted(LIVE, &pair, &[(2.2, -1.3), (2.2, 1.1), (2.2, 3.5)], 6.0, false), (6.0, None));
    // Held back, but no shorter move gets further: it is not shortened.
    assert_eq!(granted(LIVE, &pair, &[(3.0, 1.0)], 12.0, false), (12.0, None));
    // The whole band, a single model, and an older game: nothing to say.
    assert_eq!(granted(LIVE, &ten, &[(20.0, 20.0)], 6.0, false), (6.0, None));
    assert_eq!(granted(LIVE, &pair[..1], &[(4.0, 0.0)], 6.0, false), (6.0, None));
    assert_eq!(granted(198, &ten, &[(4.0, 2.0)], 6.0, false), (4.5, None));
}
