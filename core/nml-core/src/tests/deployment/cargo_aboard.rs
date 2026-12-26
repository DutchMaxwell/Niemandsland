use super::*;

    #[test]
    fn passenger_exit_includes_the_far_edge_at_six_inches_and_never_partially_exits() {
        // GF 3.6.1 p.2 Transport. 12 mm formation gap + 140.4 mm diameter = 6 inches.
        let slots = |radii: &[f64]| passenger_exit([0.0; 3], 0.016, 0.0, radii, &[]);
        assert_eq!(slots(&[0.0702]), [[0.0982, 0.0, 0.0]]);
        assert!(slots(&[0.07020001]).is_empty());
        assert_eq!(slots(&[0.016]), [[0.044, 0.0, 0.0]]);
        assert!(slots(&[0.016, 0.0705]).is_empty());
    }

    #[test]
    fn passenger_exit_tries_the_positive_angle_first_and_respects_earlier_bases() {
        let exit = |radii: &[f64], blocks: &[([f32; 3], f64)]| passenger_exit([0.0; 3], 0.016, 0.0, radii, blocks);
        let pair = exit(&[0.016, 0.016], &[]);
        assert_eq!(pair.len(), 2);
        assert!(pair[1][2] > 0.0);
        assert_eq!(exit(&[0.016], &[(pair[0], 0.016)]), [pair[1]]);
        assert!(exit(&[0.016], &[([0.0; 3], 0.5)]).is_empty());
    }

    // ---- EPOCH_126_DEPLOY_CARGO_ABOARD. Transport(X) (GF Core Rules v3.6.0): carries up to X friendly models, or
    //      Heroes of Tough(6) or less, and non-Heroes of Tough(3) or less take 3 spaces apiece; a transport may deploy
    //      with its cargo already aboard. The table fills each transport counting SPACES (`deploy_fill` with
    //      `unit_embark_spaces`) and the cargo leaves the roster before the groups, sections and order are drawn
    //      (`SoloController.deploy_begin`'s `all_units`). From 126 the core's `deploy_begin` does the same.

    fn spec(key: &str, cap: i64, spaces: i64, ambush: bool) -> UnitSpec {
        UnitSpec { key: key.into(), model_count: 1, transport_capacity: cap, embark_spaces: Some(spaces), ambush, ..UnitSpec::default() }
    }

    /// A wagon (capacity 11) and five units: 10, 5, 5, 12 (too big for the hold) and 1 spaces.
    fn roster() -> Vec<UnitSpec> {
        vec![spec("a", 0, 10, false), spec("wagon", 11, 1, false), spec("b", 0, 5, false), spec("c", 0, 5, true),
            spec("big", 0, 12, false), spec("d", 0, 1, false)]
    }

    fn zone() -> Rect {
        Rect::new(-0.9144, -0.6096, 1.8288, 0.3048)
    }

    #[test]
    fn epoch_126_the_filled_cargo_rides_its_transport_and_is_never_its_own_drop() {
        for seed in 1..40 {
            let specs = roster();
            let q = deploy_begin(&specs, &zone(), seed, EPOCH_126_DEPLOY_CARGO_ABOARD);
            let cargo: Vec<usize> = q.out.fills.iter().map(|(_, c)| specs.iter().position(|s| &s.key == c).unwrap()).collect();
            assert!(!cargo.is_empty(), "seed {seed}: the wagon loads something");
            let spaces: i64 = cargo.iter().map(|&i| specs[i].embark_spaces.unwrap()).sum();
            assert!(spaces <= 11, "seed {seed}: the hold counts spaces, got {spaces}");
            assert!(!cargo.contains(&4), "seed {seed}: a 12-space unit never fits an 11-space hold");
            for &i in &cargo {
                assert!(!q.main.contains(&i) && !q.scouts.contains(&i), "seed {seed}: cargo {} deploys as its own drop", specs[i].key);
                assert!(!q.out.reserved.contains(&specs[i].key), "seed {seed}: cargo {} set aside on its own", specs[i].key);
            }
            let reserved_own = (0..specs.len()).filter(|i| specs[*i].ambush && !cargo.contains(i)).count();
            assert_eq!(q.main.len() + cargo.len() + reserved_own, specs.len(), "seed {seed}: every other unit still deploys");
        }
    }

    /// The draws after the fill run over the REDUCED roster - exactly the table's `deploy_order` door over `all_units`.
    #[test]
    fn the_order_is_drawn_over_the_roster_without_the_cargo() {
        for seed in 1..40 {
            let specs = roster();
            let q = deploy_begin(&specs, &zone(), seed, EPOCH_126_DEPLOY_CARGO_ABOARD);
            let mut rng = GodotRng::new(seed);
            let caps: Vec<i64> = specs.iter().map(|s| s.transport_capacity).collect();
            let needs: Vec<i64> = specs.iter().map(|s| s.embark_spaces.unwrap()).collect();
            let fills = transport_fill_spaces(&caps, &needs, &mut rng);
            let left: Vec<usize> = (0..specs.len()).filter(|&i| !fills.iter().any(|&(_, c)| c == i)).collect();
            let groups = split_into_groups(left.len(), &mut rng);
            let _ = assign_sections(groups.len(), &mut rng);
            let sub: Vec<UnitSpec> = left.iter().map(|&i| specs[i].clone()).collect();
            let want: Vec<usize> = placement_order(&sub, &mut rng).into_iter().map(|j| left[j]).collect();
            assert_eq!(q.main, want, "seed {seed}");
        }
    }

    /// Below 126 the old leg replays: one space per unit, the cargo keeps its own slot in the roster.
    #[test]
    fn epoch_125_keeps_the_cargo_in_the_roster() {
        let specs = roster();
        let q = deploy_begin(&specs, &zone(), 7, EPOCH_126_DEPLOY_CARGO_ABOARD - 1);
        assert_eq!(q.out.fills.len(), 5, "unit count: the five non-transports all fit 11 'spaces'");
        assert_eq!(q.main.len(), specs.len() - 1, "the cargo still deploys as its own drop (all but the Ambush unit)");
        assert_eq!(q.out.reserved, vec!["c".to_string()], "and the ambush cargo is still set aside on its own");
    }

    /// A list without a transport draws exactly as before on both legs.
    #[test]
    fn a_list_without_a_transport_draws_the_same_on_both_legs() {
        let specs: Vec<UnitSpec> = (0..7).map(|i| spec(&format!("u{i}"), 0, 1 + i, i == 3)).collect();
        for seed in 1..20 {
            let new = deploy_begin(&specs, &zone(), seed, EPOCH_126_DEPLOY_CARGO_ABOARD);
            let old = deploy_begin(&specs, &zone(), seed, EPOCH_126_DEPLOY_CARGO_ABOARD - 1);
            assert_eq!((new.main, new.section_of, new.out.reserved), (old.main, old.section_of, old.out.reserved), "seed {seed}");
        }
    }
