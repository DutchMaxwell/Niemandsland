use super::*;

const IN: f64 = 0.0254;
/// A 72" x 48" table, metres.
const W: f64 = 72.0 * IN;
const D: f64 = 48.0 * IN;

fn unit(id: &str, x_in: f64, z_in: f64) -> SectionUnit {
    SectionUnit { id: id.to_string(), x_m: x_in * IN, z_m: z_in * IN, prefer: false }
}

fn query(edge: &str, units: Vec<SectionUnit>) -> SectionQuery {
    SectionQuery { edge: edge.to_string(), w_m: W, d_m: D, units }
}

/// The section of a point for every edge: section 1 (index 0) is the AI's left as it faces the table.
#[test]
fn the_sections_run_from_the_ais_left_on_every_edge() {
    // An AI on +z faces -z: its left is -x.
    assert_eq!(section_of("pos_z", W, D, -30.0 * IN, 0.0), Some(0));
    assert_eq!(section_of("pos_z", W, D, 30.0 * IN, 0.0), Some(2));
    // On -z it faces +z: its left is +x.
    assert_eq!(section_of("neg_z", W, D, 30.0 * IN, 0.0), Some(0));
    assert_eq!(section_of("neg_z", W, D, -30.0 * IN, 0.0), Some(2));
    // On -x it faces +x: its left is -z. On +x it faces -x: its left is +z. The edge is the table depth.
    assert_eq!(section_of("neg_x", W, D, 0.0, -20.0 * IN), Some(0));
    assert_eq!(section_of("neg_x", W, D, 0.0, 20.0 * IN), Some(2));
    assert_eq!(section_of("pos_x", W, D, 0.0, 20.0 * IN), Some(0));
    assert_eq!(section_of("pos_x", W, D, 0.0, -20.0 * IN), Some(2));
    // A depth that is not the edge does not move the section.
    assert_eq!(section_of("pos_z", W, D, -30.0 * IN, 23.0 * IN), Some(0));
    assert_eq!(section_of("up", W, D, 0.0, 0.0), None);
    assert_eq!(section_of("pos_z", 0.0, D, 0.0, 0.0), None);
}

/// The exact thirds (12" either side of the centre on a 72" edge) and both ends: half-open sections, the far end closed,
/// a centre off the table clamped into the outer section.
#[test]
fn the_third_boundaries_are_half_open_and_the_far_end_closed() {
    assert_eq!(section_of("pos_z", W, D, -36.0 * IN, 0.0), Some(0));
    assert_eq!(section_of("pos_z", W, D, -12.0 * IN - 1e-6, 0.0), Some(0));
    assert_eq!(section_of("pos_z", W, D, -12.0 * IN, 0.0), Some(1));
    assert_eq!(section_of("pos_z", W, D, 12.0 * IN - 1e-6, 0.0), Some(1));
    assert_eq!(section_of("pos_z", W, D, 12.0 * IN, 0.0), Some(2));
    assert_eq!(section_of("pos_z", W, D, 36.0 * IN, 0.0), Some(2));
    assert_eq!(section_of("pos_z", W, D, -40.0 * IN, 0.0), Some(0));
    assert_eq!(section_of("pos_z", W, D, 40.0 * IN, 0.0), Some(2));
    // The 48" depth edge: thirds at -8" and +8".
    assert_eq!(section_of("pos_x", W, D, 0.0, 8.0 * IN), Some(1));
    assert_eq!(section_of("pos_x", W, D, 0.0, 8.0 * IN + 1e-6), Some(0));
    assert_eq!(section_of("pos_x", W, D, 0.0, -8.0 * IN), Some(2));
}

/// The draws are the engine's: a D3 `randi_range(1, 3)`, then `randi_range(0, n - 1)` on the same stream.
#[test]
fn the_pick_draws_a_d3_then_one_die_on_the_engine_stream() {
    let q = query("pos_z", vec![unit("L", -20.0, 0.0), unit("M1", -2.0, 0.0), unit("M2", 2.0, 0.0), unit("R", 20.0, 0.0)]);
    for seed in 1..64 {
        let mut a = GodotRng::new(seed);
        let mut b = GodotRng::new(seed);
        let p = pick(&q, &mut a).unwrap();
        let d3 = b.randi_range(1, 3);
        let section: Vec<usize> = match d3 { 1 => vec![0], 2 => vec![1, 2], _ => vec![3] };
        let die = b.randi_range(0, section.len() as i64 - 1);
        assert_eq!((p.sizes, p.rolled, p.used, p.die, p.picked, p.drawn_from),
            ([1, 2, 1], d3, d3, die, section[die as usize], section.len()));
        assert_eq!(a.state, b.state, "seed {seed}: the stream after the pick");
    }
}

/// An empty section passes clockwise (3 -> 2 -> 1 -> 3) without another roll: past one empty section and past two.
#[test]
fn an_empty_section_passes_clockwise_without_another_roll() {
    let only_left = query("pos_z", vec![unit("L1", -20.0, 0.0), unit("L2", -25.0, 0.0)]);
    let only_right = query("pos_z", vec![unit("R1", 20.0, 0.0), unit("R2", 25.0, 0.0)]);
    let left_and_mid = query("pos_z", vec![unit("L", -20.0, 0.0), unit("M", 0.0, 0.0)]);
    let mut seen = std::collections::BTreeSet::new();
    for seed in 1..200 {
        let rolled = GodotRng::new(seed).randi_range(1, 3);
        let p = pick(&only_left, &mut GodotRng::new(seed)).unwrap();
        assert_eq!((p.rolled, p.used), (rolled, 1));
        let p = pick(&only_right, &mut GodotRng::new(seed)).unwrap();
        // 1 -> 3 directly (one empty section past the wrap), 2 -> 1 -> 3 (two empty sections).
        assert_eq!((p.rolled, p.used), (rolled, 3));
        let p = pick(&left_and_mid, &mut GodotRng::new(seed)).unwrap();
        // A rolled 3 passes clockwise to 2, not to 1.
        assert_eq!(p.used, if rolled == 3 { 2 } else { rolled });
        // No second D3: exactly two draws (the D3 and the die over two units).
        let mut r = GodotRng::new(seed);
        r.randi_range(1, 3);
        r.randi_range(0, 1);
        let mut s = GodotRng::new(seed);
        pick(&only_left, &mut s).unwrap();
        assert_eq!(s.state, r.state);
        seen.insert(rolled);
    }
    assert_eq!(seen.len(), 3, "every face was exercised");
}

/// The AI layer's preference narrows the die only to a strict, non-empty subset of the used section.
#[test]
fn the_preference_narrows_the_die_within_the_section_only() {
    let mut units = vec![unit("Big", 20.0, 0.0), unit("Small", 25.0, 0.0), unit("Left", -20.0, 0.0)];
    units[0].prefer = true;
    let q = query("pos_z", units);
    for seed in 1..64 {
        let p = pick(&q, &mut GodotRng::new(seed)).unwrap();
        match p.used {
            3 => assert_eq!((p.picked, p.drawn_from), (0, 1), "seed {seed}: the preferred big base"),
            1 => assert_eq!(p.picked, 2),
            _ => unreachable!("the middle section is empty and a 2 passes to 1"),
        }
    }
    let mut all = vec![unit("A", 20.0, 0.0), unit("B", 25.0, 0.0)];
    all.iter_mut().for_each(|u| u.prefer = true);
    let picks: std::collections::BTreeSet<usize> =
        (1..64).map(|s| pick(&query("pos_z", all.clone()), &mut GodotRng::new(s)).unwrap().picked).collect();
    assert_eq!(picks.len(), 2, "all preferred = no narrowing");
}

/// Nothing to pick draws nothing.
#[test]
fn an_empty_pool_or_an_unknown_edge_draws_nothing() {
    let mut r = GodotRng::new(7);
    let before = r.state;
    assert_eq!(pick(&query("pos_z", vec![]), &mut r), None);
    assert_eq!(pick(&query("sideways", vec![unit("A", 0.0, 0.0)]), &mut r), None);
    assert_eq!(r.state, before);
}

/// The table hands positions as Godot's float32 (`Vector3`): a unit centre standing exactly on a third boundary arrives a
/// hair off it in either direction (8" = 0.2032 m is stored as 0.20319999...), and must still fall on the half-open side
/// of the convention, on every edge and both boundaries of a 48" and a 72" edge.
#[test]
fn a_float32_position_on_a_third_boundary_falls_on_the_half_open_side() {
    let f32m = |inches: f64| ((inches as f32) * (IN as f32)) as f64;
    for (w_in, d_in) in [(48.0, 48.0), (72.0, 48.0)] {
        let (w, d) = (f32m(w_in), f32m(d_in));
        for edge in ["neg_z", "pos_z", "neg_x", "pos_x"] {
            let len_in = if edge.ends_with('z') { w_in } else { d_in };
            let third = len_in / 6.0;
            // `along` runs from the AI's left; turn it back into the axis coordinate for this edge.
            let at = |along_in: f64| -> (f64, f64) {
                match edge {
                    "neg_z" => (f32m(-along_in), 0.0),
                    "pos_z" => (f32m(along_in), 0.0),
                    "neg_x" => (0.0, f32m(along_in)),
                    _ => (0.0, f32m(-along_in)),
                }
            };
            for (along_in, want) in [(-third, 1), (third, 2)] {
                let (x, z) = at(along_in);
                assert_eq!(section_of(edge, w, d, x, z), Some(want), "{w_in}x{d_in} {edge} at {along_in}\" from the centre");
            }
        }
    }
}
