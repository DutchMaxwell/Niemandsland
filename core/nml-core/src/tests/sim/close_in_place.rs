//! `mv::close_in::CloseIn`: each model not in base contact is re-placed from its origin within its allowance - into base
//! contact where the ring has room, else as close as possible - without overlapping a base, crossing a wall or splitting the
//! unit. Driven directly on a two-unit board (the wiring into the charge comes with its epoch).

mod place_checks {
    use crate::acts::read_act_header;
    use crate::io;
    use crate::mv::close_in::CloseIn;
    use crate::state::{ProfileCache, State};
    use crate::terrain::{CellParams, PlainTerrain, Terrain};
    use crate::IN2M;
    use serde_json::json;

    fn profile(id: &str, n: usize) -> String {
        format!(r#""{id}":{{"unit_id":"{id}","name":"{id}","quality":4,"defense":4,"tough":1,"wounds_max":{w},"model_count":{n},
            "caster_value":0,"base_radius":0.0,"game_system":"gf","faction_folder":"robot_legions","special_rules":[],"item_grants":[],
            "attached_hero_rules":[],"move_bands":{{"advance":6.0,"rush":12.0}},"weapons":[]}}"#, w = json!(vec![1; n]))
    }

    /// Unit 0 at `a`, unit 1 at `b` (inches), base radii `ra` / `rb` (inches).
    fn state(a: &[[f64; 2]], ra: f64, b: &[[f64; 2]], rb: f64) -> State {
        let unit = |player: i64, p: &[[f64; 2]], r: f64| json!({"player": player, "alive": p.len(), "wounds": vec![1; p.len()],
            "radii": vec![r * IN2M; p.len()], "positions": p.iter().map(|q| [q[0] * IN2M, 0.0, q[1] * IN2M]).collect::<Vec<_>>(),
            "in_cover": false, "shaken": false, "fatigued": false, "activated": false, "casts": 0, "morale_bonus": 0, "aircraft": false,
            "dormant": false, "ambush_arrived_round": -1, "earliest_arrival_round": -1, "wound_frac": 0.0, "mods": {}, "mods_base": {},
            "bands": {"advance": 6.0, "rush": 12.0}, "ledger": {}, "attached": [], "attached_to": ""});
        let head = format!(r#"{{"kind":"header","knobs":{{}},"profiles":{{{},{}}}}}"#, profile("p1_0_a", a.len()), profile("p2_0_b", b.len()));
        let plain = json!({"round": 1, "rounds_total": 4, "scoring": "end", "units": {"p1_0_a": unit(1, a, ra), "p2_0_b": unit(2, b, rb)}});
        let mut cache = ProfileCache::new(read_act_header(&head).expect("header").profiles);
        io::state_from_json(&plain.to_string(), &mut cache, &mut None).expect("state")
    }

    fn board(walls: &[[[f64; 2]; 2]]) -> Terrain {
        Terrain::build(&PlainTerrain {
            walls: walls.iter().map(|w| w.map(|p| [p[0] * IN2M, p[1] * IN2M])).collect(),
            cell_params: CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
            ..Default::default()
        })
    }

    /// Unit 0 closes on unit 1 from where it stands, `budget` each; the end spots (inches) and the models moved.
    fn close(st: &mut State, t: &Terrain, budget: f64) -> usize {
        close_as(st, t, budget, false)
    }

    fn close_as(st: &mut State, t: &Terrain, budget: f64, flying: bool) -> usize {
        let n = st.positions[0].len();
        CloseIn { t, movers: (0..n).map(|k| (0, k)).collect(), foes: (0..st.positions[1].len()).map(|k| (1, k)).collect(),
            origin: st.positions[0].clone(), budget: vec![budget; n], chain_in: 9.0, ways: vec![crate::mv::close_in::Passage { flying, ..Default::default() }; n], whole_base: true, toll: crate::mv::close_route::Toll::Free }.run(st)
    }

    fn gaps(st: &State) -> Vec<f64> {
        st.positions[0].iter().enumerate().map(|(i, p)| st.positions[1].iter().enumerate()
            .map(|(j, q)| (p[0] - q[0]).hypot(p[2] - q[2]) / IN2M - (st.radii[0][i] + st.radii[1][j]) / IN2M).fold(f64::INFINITY, f64::min)).collect()
    }

    fn overlaps(st: &State) -> usize {
        let all: Vec<([f64; 3], f64)> = (0..2).flat_map(|u| st.positions[u].iter().zip(&st.radii[u]).map(|(p, r)| (*p, *r))).collect();
        (0..all.len()).flat_map(|i| (i + 1..all.len()).map(move |j| (i, j)))
            .filter(|&(i, j)| (all[i].0[0] - all[j].0[0]).hypot(all[i].0[2] - all[j].0[2]) - all[i].1 - all[j].1 < -0.001 * IN2M).count()
    }

    /// Six models 2-4" off a row of three: all six end in base contact (round the row's ends too), nothing overlaps.
    /// RED proof (planted 01.12.): one closest pass instead of the contact passes first fails this and the next test (a
    /// model parks off the ring where a friend could have touched; the near model cannot move up again).
    #[test]
    fn six_models_close_round_a_row_into_contact() {
        let r = 0.016 / IN2M;
        let mut st = state(&[[-0.5, -2.0], [0.9, -2.2], [2.3, -2.1], [3.7, -2.4], [0.2, -3.6], [1.6, -3.7]], r, &[[0.0, 0.0], [1.4, 0.0], [2.8, 0.0]], r);
        assert_eq!(close(&mut st, &board(&[]), 6.0), 6);
        assert!(gaps(&st).iter().all(|g| *g <= 0.05 && *g >= -0.01), "{:?}", gaps(&st));
        assert_eq!(overlaps(&st), 0);
    }

    /// A model that cannot reach contact (the target 10" out, 6" to move) ends as close as its allowance takes it, in a
    /// straight line - and never splits the unit: its friend 1" behind keeps it in coherency.
    #[test]
    fn out_of_reach_ends_as_close_as_possible() {
        let mut st = state(&[[-10.5, 0.0], [-11.5, 1.0]], 0.5, &[[0.0, 0.0]], 0.5);
        let start = st.positions[0][0];
        close(&mut st, &board(&[]), 6.0);
        let g = gaps(&st);
        assert!(g[0] > 3.0 && g[0] < 5.0, "the near model moves up, keeping coherency: {g:?}");
        assert!((st.positions[0][0][0] - start[0]) / IN2M <= 6.0 + 1e-6);
        assert_eq!(crate::mv::close_route::split_count(&st.positions[0].iter().map(|p| [p[0] / IN2M, p[2] / IN2M]).collect::<Vec<_>>(),
            &[0.5, 0.5]), 1, "the unit stays one chain");
    }

    /// A wall between: the model goes round the wall end into contact and never ends on or across the wall.
    #[test]
    fn a_wall_is_gone_round_into_contact() {
        let mut st = state(&[[-3.0, 0.0]], 0.5, &[[1.5, 0.0]], 0.5);
        close(&mut st, &board(&[[[-1.0, -3.0], [-1.0, 3.0]]]), 12.0);
        assert!(gaps(&st)[0] <= 0.05, "{:?}", gaps(&st));
        let p = [st.positions[0][0][0] / IN2M, st.positions[0][0][2] / IN2M];
        assert!(p[0] > -0.5 || p[1].abs() > 3.5, "ended behind the wall at {p:?}");
    }

    /// A flier crosses a wall but never ends on one: the target stands 0.3" east of a wall, the flier comes from the west.
    /// Its nearest contact spot (west of the target) lies on the wall; it takes a contact spot clear of it instead. RED
    /// (planted 01.12.): the end check reading the flier's (empty) route walls - it ends on the wall.
    #[test]
    fn a_flier_never_ends_on_a_wall() {
        let mut st = state(&[[-3.0, 0.0]], 0.5, &[[-0.2, 0.0]], 0.5);
        let t = board(&[[[-1.0, -3.0], [-1.0, 3.0]]]);
        close_as(&mut st, &t, 12.0, true);
        let p = [st.positions[0][0][0] / IN2M, st.positions[0][0][2] / IN2M];
        assert!(gaps(&st)[0] <= 0.05, "{:?}", gaps(&st));
        let off = if p[1].abs() <= 3.0 { (p[0] + 1.0).abs() } else { ((p[0] + 1.0).powi(2) + (p[1].abs() - 3.0).powi(2)).sqrt() };
        assert!(off >= 0.5, "the flier ended on the wall at {p:?} ({off:.2} in from it)");
    }
}
