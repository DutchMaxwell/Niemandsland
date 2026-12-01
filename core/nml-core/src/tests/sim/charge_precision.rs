//! Charge precision: where the charging models and the defender's pile-in END, measured at strike time.
//!
//! GF / AoF 3.6 (Charge Moves, Melee): every charging model moves up to its charge distance to get into base contact with a
//! model of the target, or as close as possible, keeping unit coherency; then every target model not in base contact moves
//! up to 3" to get into base contact with a charging model, or as close as possible, keeping coherency. Models never overlap
//! and never cross a ruin wall. The harness runs the core's own landing chain on a fixed board (`charge_move_direct`, the
//! per-model snap, the close-in, the pile-in) and measures each side: models in base contact, within 2" / 3" of an enemy
//! model, the largest gap, overlaps, wall crossings and coherency.

mod landing_bar {
    use super::super::*;
    use crate::acts::{read_act_header, CURRENT_RULES_EPOCH};
    use crate::io;
    use crate::mv::step::MoveRules;
    use crate::state::ProfileCache;
    use serde_json::{json, Value};

    const CONTACT_IN: f64 = 0.06;

    fn profile(id: &str, models: usize, rules: &[&str]) -> String {
        format!(
            r#""{id}":{{"unit_id":"{id}","name":"{id}","quality":4,"defense":4,"tough":1,"wounds_max":{w},
            "model_count":{models},"caster_value":0,"base_radius":0.0,"game_system":"gf","faction_folder":"robot_legions",
            "special_rules":{r},"item_grants":[],"attached_hero_rules":[],"move_bands":{{"advance":6.0,"rush":12.0}},"weapons":[]}}"#,
            w = json!(vec![1; models]),
            r = json!(rules),
        )
    }

    fn unit(player: i64, pos_in: &[[f64; 2]], r_in: f64) -> Value {
        let pos: Vec<[f64; 3]> = pos_in.iter().map(|p| [p[0] * IN2M, 0.0, p[1] * IN2M]).collect();
        let n = pos.len();
        json!({"player": player, "alive": n, "wounds": vec![1; n], "radii": vec![r_in * IN2M; n], "positions": pos,
            "in_cover": false, "shaken": false, "fatigued": false, "activated": false, "casts": 0, "morale_bonus": 0,
            "aircraft": false, "dormant": false, "ambush_arrived_round": -1, "earliest_arrival_round": -1,
            "wound_frac": 0.0, "mods": {}, "mods_base": {}, "bands": {"advance": 6.0, "rush": 12.0}, "ledger": {},
            "attached": [], "attached_to": ""})
    }

    /// One charge on a fixed board: the charger (unit 0) and the target (unit 1), table-centred inches, base radii in
    /// inches, ruin walls as inch segments, difficult cells as `[cx, cz]` inch centres of 3" cells.
    #[derive(Clone)]
    pub(crate) struct Case {
        pub name: String,
        pub a: Vec<[f64; 2]>,
        pub ra: f64,
        pub b: Vec<[f64; 2]>,
        pub rb: f64,
        pub walls: Vec<[[f64; 2]; 2]>,
        pub difficult: Vec<[f64; 2]>,
        pub band: f64,
    }

    fn state_of(c: &Case) -> State {
        let head = format!(r#"{{"kind":"header","knobs":{{}},"profiles":{{{},{}}}}}"#,
            profile("p1_0_a", c.a.len(), &[]), profile("p2_0_b", c.b.len(), &[]));
        let mut units = serde_json::Map::new();
        units.insert("p1_0_a".into(), unit(1, &c.a, c.ra));
        units.insert("p2_0_b".into(), unit(2, &c.b, c.rb));
        let plain = json!({"round": 1, "rounds_total": 4, "scoring": "end", "units": units});
        let mut cache = ProfileCache::new(read_act_header(&head).expect("header").profiles);
        io::state_from_json(&plain.to_string(), &mut cache, &mut None).expect("state")
    }

    fn board_of(c: &Case) -> crate::terrain::Terrain {
        let walls = c.walls.iter().map(|w| [[w[0][0] * IN2M, w[0][1] * IN2M], [w[1][0] * IN2M, w[1][1] * IN2M]]).collect();
        let cells = c.difficult.iter().map(|p| [p[0], p[1], crate::terrain::FOREST as f64]).collect();
        crate::terrain::Terrain::build(&crate::terrain::PlainTerrain {
            cells, sandbox: vec![], walls, pieces: vec![], containers: Vec::new(),
            cell_params: crate::terrain::CellParams { table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0, grid_size_inches: 3.0, inches_to_meters: IN2M },
            ..Default::default()
        })
    }

    #[derive(Debug, Clone, Default)]
    pub(crate) struct Side {
        pub n: usize,
        pub contact: usize,
        pub within2: usize,
        pub within3: usize,
        pub max_gap: f64,
    }

    #[derive(Debug, Clone, Default)]
    pub(crate) struct Metrics {
        pub fought: bool,
        pub charger: Side,
        pub defender: Side,
        pub overlaps: usize,
        pub wall_hits: usize,
        pub coherent: bool,
        pub max_arc: f64,
        /// Chargers whose straight line to the nearest target model fits the band (an upper bound on the contacts).
        pub reachable: usize,
        /// The largest shortfall of a charger against its straight-line bound `max(0, start gap - band)`.
        pub max_deficit: f64,
        /// Chargers more than 0.5" short of that bound.
        pub short: usize,
    }

    fn gap_of(st: &State, me: usize, i: usize, them: usize) -> f64 {
        let p = st.positions[me][i];
        st.positions[them].iter().enumerate().map(|(j, q)| {
            (p[0] - q[0]).hypot(p[2] - q[2]) / IN2M - st.radii[me][i] / IN2M - st.radii[them][j] / IN2M
        }).fold(f64::INFINITY, f64::min)
    }

    fn side(st: &State, me: usize, them: usize) -> Side {
        let mut s = Side { n: st.positions[me].len(), ..Default::default() };
        for (i, p) in st.positions[me].iter().enumerate() {
            let g = st.positions[them].iter().enumerate().map(|(j, q)| {
                (p[0] - q[0]).hypot(p[2] - q[2]) / IN2M - st.radii[me][i] / IN2M - st.radii[them][j] / IN2M
            }).fold(f64::INFINITY, f64::min);
            s.contact += (g <= CONTACT_IN) as usize;
            s.within2 += (g <= 2.0 + 1e-6) as usize;
            s.within3 += (g <= 3.0 + 1e-6) as usize;
            s.max_gap = s.max_gap.max(g);
        }
        s
    }

    fn coherent(st: &State, u: usize) -> bool {
        let p: Vec<[f32; 2]> = st.positions[u].iter().map(|p| [(p[0] / IN2M) as f32, (p[2] / IN2M) as f32]).collect();
        let r: Vec<f64> = st.radii[u].iter().map(|r| r / IN2M).collect();
        p.len() <= 1 || (crate::mv::form::components_r(&p, &r).len() == 1 && crate::mv::form::max_edge_spread_r(&p, &r) <= 9.0 + 1e-3)
    }

    /// The core's landing chain at `epoch`, as `sim` runs it for a CHARGE on the step path (`charge_direct`): the move, the
    /// per-model snap when the charge engaged, the close-in (from `PENDING_EPOCH_CHARGE_CLOSE_IN`) and the pile-in.
    pub(crate) fn land(c: &Case, epoch: u32) -> (Metrics, State) {
        let (mut st, t) = (state_of(c), board_of(c));
        let start_gap: Vec<f64> = (0..st.positions[0].len()).map(|i| gap_of(&st, 0, i, 1)).collect();
        let start = st.clone();
        let mr = MoveRules { rules_epoch: epoch };
        let land = mr.charge_move_direct(&st, &t, 0, 1, c.band, true, true, crate::mv::FAST_PLANNER_GUARD).expect("landing");
        for (i, m) in land.movers.iter().enumerate() {
            st.positions[m.unit][m.model] = geom::to_f64(land.end[i]);
        }
        let arcs = land.arcs();
        let mut m = Metrics { max_arc: arcs.iter().copied().fold(0.0, f64::max), ..Default::default() };
        let mut trial = st.clone();
        let snap = mr.snap_charge_state_per_model(&mut trial, 0, 1, &arcs, land.budget_in, true);
        if snap.is_some_and(|s| s.0 >= 0.0) {
            st = trial;
            m.fought = true;
            mr.charge_close_in_state(&mut st, &start, &t, 0, 1, &arcs, land.budget_in, true);
            mr.pile_in_state(&mut st, &t, 0, 1, true);
        }
        m.charger = side(&st, 0, 1);
        m.defender = side(&st, 1, 0);
        let all: Vec<(usize, usize)> = (0..2).flat_map(|u| (0..st.positions[u].len()).map(move |k| (u, k))).collect();
        for (x, &(u, k)) in all.iter().enumerate() {
            for &(v, l) in &all[x + 1..] {
                let (p, q) = (st.positions[u][k], st.positions[v][l]);
                if (p[0] - q[0]).hypot(p[2] - q[2]) - st.radii[u][k] - st.radii[v][l] < -0.001 * IN2M {
                    m.overlaps += 1;
                    if std::env::var_os("NML_CHARGE_OVERLAPS").is_some() {
                        let s0 = state_of(c);
                        println!("  OVERLAP {} ({u},{k}) ({v},{l}) by {:.3} in; moved {} {}", c.name,
                            ((p[0] - q[0]).hypot(p[2] - q[2]) - st.radii[u][k] - st.radii[v][l]) / IN2M,
                            s0.positions[u][k] != p, s0.positions[v][l] != q);
                    }
                }
            }
            let pi = [(st.positions[u][k][0] / IN2M) as f32, (st.positions[u][k][2] / IN2M) as f32];
            for w in &c.walls {
                let (a, b) = ([w[0][0] as f32, w[0][1] as f32], [w[1][0] as f32, w[1][1] as f32]);
                if crate::mv::geom2::point_seg_distance(pi, a, b) < st.radii[u][k] / IN2M - 0.01 {
                    m.wall_hits += 1;
                }
            }
        }
        m.coherent = coherent(&st, 0) && coherent(&st, 1);
        for (i, g0) in start_gap.iter().enumerate() {
            let bound = (g0 - c.band).max(0.0);
            let d = gap_of(&st, 0, i, 1) - bound;
            m.reachable += (*g0 <= c.band) as usize;
            m.max_deficit = m.max_deficit.max(d);
            m.short += (d > 0.5) as usize;
        }
        (m, st)
    }

    fn grid(n: usize, per_rank: usize, x0: f64, z0: f64, step: f64, dx: f64) -> Vec<[f64; 2]> {
        (0..n).map(|i| [x0 + dx * (i / per_rank) as f64, z0 + step * (i % per_rank) as f64 - step * (per_rank.min(n) - 1) as f64 * 0.5]).collect()
    }

    /// The maintainer's four samples (game_pool, epoch 112) rebuilt on a fixed board, and five more.
    pub(crate) fn cases() -> Vec<Case> {
        let none = Vec::new();
        vec![
            // 20 infantry (25 mm) in four ranks of five charge three infantry 7" away.
            Case { name: String::from("20v3"), a: grid(20, 5, -8.0, 0.0, 1.2, -1.2), ra: 0.49, b: grid(3, 3, 0.0, 0.0, 1.3, 0.0), rb: 0.49,
                walls: none.clone(), difficult: vec![], band: 12.0 },
            // 20 infantry charge four 32 mm models 7" away.
            Case { name: String::from("20v4"), a: grid(20, 5, -8.0, 0.0, 1.2, -1.2), ra: 0.49, b: grid(4, 4, 0.0, 0.0, 1.5, 0.0), rb: 0.63,
                walls: none.clone(), difficult: vec![], band: 12.0 },
            // 5 vs 5, two lines 8" apart, offset sideways.
            Case { name: String::from("5v5"), a: grid(5, 5, -9.0, 2.0, 1.3, 0.0), ra: 0.49, b: grid(5, 5, 0.0, -1.0, 1.4, 0.0), rb: 0.49,
                walls: none.clone(), difficult: vec![], band: 12.0 },
            // 10 infantry charge one 40 mm model standing just behind a ruin wall's corner (the wall runs along its
            // west side; the charge comes from the south-west).
            Case { name: String::from("10v1_wall"), a: grid(10, 5, -7.0, 6.0, 1.2, -1.2), ra: 0.49, b: vec![[0.0, 0.0]], rb: 0.79,
                walls: vec![[[-1.2, -4.5], [-1.2, 1.5]], [[-1.2, 1.5], [-4.2, 1.5]]], difficult: vec![], band: 12.0 },
            // Big bases: three 60 mm charge two 70 mm.
            Case { name: String::from("3v2_big"), a: grid(3, 3, -9.0, 0.0, 2.6, 0.0), ra: 1.18, b: grid(2, 2, 0.0, 0.0, 3.0, 0.0), rb: 1.37,
                walls: none.clone(), difficult: vec![], band: 12.0 },
            // Difficult ground (two 3" cells) between a 10-model unit and a 5-model target.
            Case { name: String::from("10v5_difficult"), a: grid(10, 5, -7.0, 0.0, 1.2, -1.2), ra: 0.49, b: grid(5, 5, 0.0, 0.0, 1.3, 0.0), rb: 0.49,
                walls: none.clone(), difficult: vec![[-4.5, -1.5], [-4.5, 1.5]], band: 12.0 },
            // A wall between: the target stands behind a 6" wall, the charge must go around its end.
            Case { name: String::from("6v3_wall_between"), a: grid(6, 3, -6.0, 0.0, 1.2, -1.2), ra: 0.49, b: grid(3, 3, 1.5, 0.0, 1.3, 0.0), rb: 0.49,
                walls: vec![[[-1.5, -3.0], [-1.5, 3.0]]], difficult: vec![], band: 12.0 },
            // 10 vs 10 lines 6" apart.
            Case { name: String::from("10v10"), a: grid(10, 5, -7.0, 0.0, 1.2, -1.2), ra: 0.49, b: grid(10, 5, 0.0, 0.0, 1.2, 1.2), rb: 0.49,
                walls: none.clone(), difficult: vec![], band: 12.0 },
            // A long charge: 5 models 10" out reach with only part of the unit.
            Case { name: String::from("5v3_long"), a: grid(5, 5, -11.0, 0.0, 1.2, 0.0), ra: 0.49, b: grid(3, 3, 0.0, 0.0, 1.3, 0.0), rb: 0.49,
                walls: none.clone(), difficult: vec![], band: 12.0 },
        ]
    }

    fn row(c: &Case, m: &Metrics) -> String {
        format!("{:<18} fought={} chg {:>2}/{:<2} contact, {:>2} <=2\", {:>2} <=3\", max {:>5.2}\" | def {:>2}/{:<2} contact, {:>2} <=3\", max {:>5.2}\" | ovl {} wall {} coh {} arc {:.2} | reach {} short {} deficit {:.2}",
            c.name, m.fought as u8, m.charger.contact, m.charger.n, m.charger.within2, m.charger.within3, m.charger.max_gap,
            m.defender.contact, m.defender.n, m.defender.within3, m.defender.max_gap, m.overlaps, m.wall_hits, m.coherent as u8, m.max_arc, m.reachable, m.short, m.max_deficit)
    }

    /// `NML_CHARGE_DUMP=<file>`: every case's start and both landings as JSON lines (for the before/after sheet).
    fn dump(c: &Case, label: &str, st: &State) {
        let Ok(path) = std::env::var("NML_CHARGE_DUMP") else { return };
        let pts = |u: usize| -> Vec<[f64; 3]> { st.positions[u].iter().enumerate().map(|(k, p)| [p[0] / IN2M, p[2] / IN2M, st.radii[u][k] / IN2M]).collect() };
        let line = json!({"case": c.name, "label": label, "a": pts(0), "b": pts(1), "walls": c.walls, "difficult": c.difficult});
        use std::io::Write;
        let mut f = std::fs::OpenOptions::new().create(true).append(true).open(path).expect("dump");
        writeln!(f, "{line}").expect("dump line");
    }

    fn report(cases: &[Case]) {
        for c in cases {
            dump(c, "start", &state_of(c));
        }
        for (label, epoch) in [("current", CURRENT_RULES_EPOCH), ("pending", crate::mv::step::PENDING_EPOCH_CHARGE_CLOSE_IN)] {
            println!("== {label} (epoch {epoch})");
            for c in cases {
                let (m, st) = land(c, epoch);
                println!("{}", row(c, &m));
                dump(c, label, &st);
            }
        }
    }

    /// The report (not a gate): `cargo test charge_precision_report -- --ignored --nocapture`.
    #[test]
    #[ignore]
    fn charge_precision_report() {
        report(&cases());
    }

    /// Real charges (`NML_CHARGE_CASES`: a JSON list of `{name, a, ra, b, rb, walls, band}` in table-centred inches, extracted
    /// from a game pool's pre-charge boards; walls only, no terrain cells): `cargo test charge_precision_pool -- --ignored
    /// --nocapture`.
    #[test]
    #[ignore]
    fn charge_precision_pool() {
        let Ok(path) = std::env::var("NML_CHARGE_CASES") else { return };
        let raw: Vec<Value> = serde_json::from_str(&std::fs::read_to_string(path).expect("cases")).expect("json");
        let pts = |v: &Value| -> Vec<[f64; 2]> { v.as_array().unwrap().iter().map(|p| [p[0].as_f64().unwrap(), p[1].as_f64().unwrap()]).collect() };
        let cases: Vec<Case> = raw.iter().map(|c| Case {
            name: c["name"].as_str().unwrap().to_string(), a: pts(&c["a"]), ra: c["ra"].as_f64().unwrap(), b: pts(&c["b"]),
            rb: c["rb"].as_f64().unwrap(),
            walls: c["walls"].as_array().unwrap().iter().map(|w| { let q = pts(w); [q[0], q[1]] }).collect(),
            difficult: vec![], band: c["band"].as_f64().unwrap_or(12.0),
        }).collect();
        report(&cases);
    }

    /// The book bar for one landing: every charger within `within` of an enemy model, at least `contacts` in base contact,
    /// no overlap, no wall touched, both units coherent.
    fn meets(m: &Metrics, contacts: usize, within: f64) -> bool {
        m.fought && m.charger.contact >= contacts && m.charger.max_gap <= within && m.overlaps == 0 && m.wall_hits == 0 && m.coherent
    }

    /// The maintainer's four samples, rebuilt: from the pending epoch every charger ends within 1.3" of the target (in base
    /// contact where the ring has room, the rest right behind), the defenders all touch, nothing overlaps or touches a wall.
    /// RED below it (the epoch the games were recorded at): the formation landing leaves models 2-3" out and most of the unit
    /// out of contact - the same bar fails on at least three of the four.
    #[test]
    fn the_four_samples_meet_the_book_from_the_pending_epoch() {
        let pending = crate::mv::step::PENDING_EPOCH_CHARGE_CLOSE_IN;
        let bar = [("20v3", 9), ("20v4", 10), ("5v5", 5), ("10v1_wall", 4)];
        let all = cases();
        let mut red = 0;
        for (name, contacts) in bar {
            let c = all.iter().find(|c| c.name == name).expect("case");
            let (now, _) = land(c, pending);
            assert!(meets(&now, contacts, 1.3), "{name} at {pending}: {}", row(c, &now));
            assert_eq!(now.defender.contact, now.defender.n, "{name}: every defender touches after the pile-in: {}", row(c, &now));
            let (old, _) = land(c, CURRENT_RULES_EPOCH);
            red += (!meets(&old, contacts, 1.3)) as usize;
        }
        assert!(red >= 3, "the bar must fail on the recorded epoch's landing (red proof), failed on {red} of 4");
    }

    /// A wall between: the target stands behind a 6" wall, so every charger's straight line crosses it. From the pending
    /// epoch all six go round the wall end into base contact; none ends on or across the wall.
    #[test]
    fn a_charge_goes_round_a_wall_into_contact() {
        let c = cases().into_iter().find(|c| c.name == "6v3_wall_between").expect("case");
        let (m, st) = land(&c, crate::mv::step::PENDING_EPOCH_CHARGE_CLOSE_IN);
        assert_eq!(m.charger.contact, 6, "{}", row(&c, &m));
        assert_eq!(m.wall_hits, 0, "{}", row(&c, &m));
        // every charger ends on the target's side of the wall (x > -1.5) or clear of its span
        for p in &st.positions[0] {
            let (x, z) = (p[0] / IN2M, p[2] / IN2M);
            assert!(x > -1.5 || z.abs() > 3.0, "a charger ended behind the wall at ({x:.2}, {z:.2})");
        }
    }

    /// Below the pending epoch the close-in is off and the pile-in is the recorded one: every recorded game replays as it was.
    #[test]
    fn the_close_in_is_off_below_its_epoch() {
        let pending = crate::mv::step::PENDING_EPOCH_CHARGE_CLOSE_IN;
        for c in cases() {
            let (mut st, t) = (state_of(&c), board_of(&c));
            let start = st.clone();
            st.positions[0].iter_mut().for_each(|p| p[0] += 6.0 * IN2M);
            let before = st.clone();
            let n = MoveRules { rules_epoch: pending - 1 }.charge_close_in_state(&mut st, &start, &t, 0, 1, &[], 12.0, true);
            assert_eq!((n, &st), (0, &before), "{}: the close-in moved models below its epoch", c.name);
        }
    }

    /// Big bases (60 mm into 70 mm) and difficult ground: every charger touches, nothing overlaps.
    #[test]
    fn big_bases_and_difficult_ground_land_in_contact() {
        for name in ["3v2_big", "10v5_difficult", "10v10", "5v3_long"] {
            let c = cases().into_iter().find(|c| c.name == name).expect("case");
            let (m, _) = land(&c, crate::mv::step::PENDING_EPOCH_CHARGE_CLOSE_IN);
            assert!(m.charger.contact == m.charger.n && m.overlaps == 0, "{}", row(&c, &m));
        }
    }

    /// No charger ends inside an enemy base (book: no model overlaps another): from the pending epoch every charging model's
    /// base edge stays at least -0.001" from every target base, on every board. RED below the fix: the landing and the snap
    /// left a charger 0.15" into the target on the wall-between board (and 0.11" on a recorded charge).
    #[test]
    fn no_charger_ends_inside_an_enemy_base() {
        for c in cases() {
            let (_, st) = land(&c, crate::mv::step::PENDING_EPOCH_CHARGE_CLOSE_IN);
            for (i, p) in st.positions[0].iter().enumerate() {
                for (j, q) in st.positions[1].iter().enumerate() {
                    let g = ((p[0] - q[0]).hypot(p[2] - q[2]) - st.radii[0][i] - st.radii[1][j]) / IN2M;
                    assert!(g >= -0.001, "{}: charger {i} ends {g:.3} in into target {j}", c.name);
                }
            }
        }
    }
}
