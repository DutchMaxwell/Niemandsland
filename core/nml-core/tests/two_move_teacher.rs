//! Integration tests for `Knobs::two_move_teacher`:
//! - header parsing, default-off byte-identity on `acts_25.jsonl`;
//! - `admissible()` refusals by name for incompatible knob combinations;
//! - `K = 1` reproduces the one-move pick when the opponent reply is a no-op;
//! - constructed charge-trap board where one-move walks into a free charge and the teacher avoids it;
//! - round-end boundary bookkeeping when both sides are dry (after own move or after reply);
//! - dry-opponent follow-up using our own next activation in turn order;
//! - seat-hook calls and no depth mixing outside top-K.

use std::cell::RefCell;
use std::collections::HashMap;
use std::rc::Rc;

use nml_core::acts::{ActStatics, SearchMode};
use nml_core::plan::{seams_of, tuning_of, LeafValue, Search};
use nml_core::playout::Policy;
use nml_core::rollout::Rollout;
use nml_core::sim::{Scratch, Unsupported, HOLD};
use nml_core::state::{Profile, ProfileCache, Profiles, State};
use nml_core::terrain::CellParams;
use nml_core::unit::UnitStatic;
use nml_core::{
    build_act_statics, load_acts, read_act_header, state_from_json, Bands, CURRENT_RULES_EPOCH,
    Knobs, Pick, PlainTerrain, Registries, Terrain, IN2M,
};
use serde_json::json;

mod common;

const FIXTURE: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/fixtures/acts_25.jsonl");
const REPO: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../..");

fn open_terrain() -> Terrain {
    Terrain::build(&PlainTerrain {
        cells: vec![],
        sandbox: vec![],
        walls: vec![],
        pieces: vec![],
        containers: vec![],
        cell_params: CellParams {
            table_size_feet: [6.0, 4.0],
            grid_rotation_degrees: 0.0,
            grid_size_inches: 3.0,
            inches_to_meters: IN2M,
        },
        ..Default::default()
    })
}

fn make_profile(
    id: &str,
    quality: i64,
    defense: i64,
    models: usize,
    cost: i64,
    attacks: i64,
    ap: i64,
) -> Profile {
    let v = json!({
        "unit_id": id,
        "name": id,
        "quality": quality,
        "defense": defense,
        "tough": 1,
        "cost": cost,
        "wounds_max": vec![1; models],
        "model_count": models,
        "base_radius": 0.016,
        "game_system": "gf",
        "faction_folder": "battle_brothers",
        "special_rules": [],
        "item_grants": [],
        "attached_hero_rules": [],
        "move_bands": {"advance": 6.0, "rush": 12.0},
        "weapons": [{"name": "Blade", "range": 0, "attacks": attacks, "count": models, "ap": ap, "rules": []}]
    });
    serde_json::from_value(v).unwrap()
}

fn build_board(
    profs: Vec<Profile>,
    units_spec: &[(&str, i64, f64, usize, bool)],
    objs_x_in: &[f64],
    round: i64,
    scoring: &str,
    flavour: serde_json::Value,
) -> (Vec<UnitStatic>, State) {
    let mut index = HashMap::new();
    for (i, p) in profs.iter().enumerate() {
        index.insert(p.unit_id.clone(), i);
    }
    let mut reg = Registries::new(REPO);
    let statics: Vec<UnitStatic> = profs
        .iter()
        .map(|p| UnitStatic::build_for(&mut reg, p, CURRENT_RULES_EPOCH))
        .collect();
    let profiles = Rc::new(Profiles { list: profs, index });
    let mut cache = ProfileCache::new(profiles);
    let mut units = serde_json::Map::new();
    for &(id, player, x_in, models, activated) in units_spec {
        let cols = models.min(5);
        let positions: Vec<serde_json::Value> = (0..models)
            .map(|m| {
                let row = m / cols;
                let col = m % cols;
                let dx = row as f64 * 0.035;
                let dz = (col as f64 - (cols as f64 - 1.0) * 0.5) * 0.035;
                json!([x_in * IN2M + dx, 0.0, dz])
            })
            .collect();
        units.insert(
            id.to_string(),
            json!({
                "player": player,
                "alive": models,
                "wounds": vec![1; models],
                "radii": vec![0.016; models],
                "positions": positions,
                "activated": activated
            }),
        );
    }
    let objectives: Vec<serde_json::Value> = objs_x_in
        .iter()
        .enumerate()
        .map(|(i, &x)| json!({"id": format!("o{i}"), "pos": [x * IN2M, 0.0, 0.0], "owner": 0}))
        .collect();
    let plain = json!({
        "round": round,
        "rounds_total": 4,
        "scoring": scoring,
        "vp": [0, 0],
        "vp_flavour": flavour,
        "vp_memo": {},
        "objectives": objectives,
        "units": units
    });
    let mut st = state_from_json(&plain.to_string(), &mut cache, &mut None).unwrap();
    st.bands.fill(Bands { advance: 6.0, rush: 12.0, charge: None });
    st.los_pairs = None;
    (statics, st)
}

fn shipped_knobs(teacher_k: usize) -> Knobs {
    Knobs {
        top_k: 128,
        horizon: 1,
        leaf_opener_only: true,
        imagined_round_end: true,
        eval_variant: 4,
        strength_by_points: true,
        reply_v2: true,
        reply_skip_activated: true,
        reply_hold_gate: true,
        reply_threat_by_speed: true,
        no_end_threat: true,
        opener_by_finish: true,
        rules_epoch: CURRENT_RULES_EPOCH,
        two_move_teacher: teacher_k,
        ..Knobs::default()
    }
}

fn run_search(
    statics: &[UnitStatic],
    terrain: &Terrain,
    st: &State,
    knobs: Knobs,
    player: i64,
    hook: Option<&dyn LeafValue>,
    w: f64,
) -> Result<Pick, Unsupported> {
    let mut p = Policy::new(statics, terrain, seams_of(&knobs));
    p.tuning = tuning_of(&knobs);
    let act = ActStatics { opener_seat: true, ..ActStatics::default() };
    let mut sc = Scratch::default();
    let mut search = Search::new(Rollout::new(p, knobs), &act);
    search.leaf_value = hook;
    search.leaf_value_w = w;
    search.run(st, player, &mut sc, None)
}

#[test]
fn two_move_teacher_parses_and_defaults_off_byte_identical() {
    let head = |extra: &str| {
        format!(
            r#"{{"kind":"header","profiles":{{}},"terrain":null,"knobs":{{{extra}}}}}"#
        )
    };
    assert_eq!(Knobs::default().two_move_teacher, 0);
    assert_eq!(read_act_header(&head("")).unwrap().knobs.two_move_teacher, 0);
    assert_eq!(
        read_act_header(&head(r#""two_move_teacher":8"#))
            .unwrap()
            .knobs
            .two_move_teacher,
        8
    );

    common::pin_legacy_no_cond_ap();
    let c = load_acts(FIXTURE).unwrap();
    let statics = build_act_statics(&c, REPO);
    let mut sc = Scratch::default();
    for (ai, act) in c.acts.iter().take(6).enumerate() {
        let mut k_def = c.knobs;
        k_def.leaf_opener_only = true;
        let mut k_zero = k_def;
        k_zero.two_move_teacher = 0;
        let p_def = {
            let mut pol = Policy::new(&statics, &c.terrain, seams_of(&k_def));
            pol.tuning = tuning_of(&k_def);
            Search::new(Rollout::new(pol, k_def), &act.statics)
                .run(&act.state, act.player, &mut sc, None)
                .unwrap()
        };
        let p_zero = {
            let mut pol = Policy::new(&statics, &c.terrain, seams_of(&k_zero));
            pol.tuning = tuning_of(&k_zero);
            Search::new(Rollout::new(pol, k_zero), &act.statics)
                .run(&act.state, act.player, &mut sc, None)
                .unwrap()
        };
        assert_eq!(p_def.unit_key, p_zero.unit_key, "act {ai}: zero changed unit");
        assert_eq!(p_def.pool_idx, p_zero.pool_idx, "act {ai}: zero changed pool");
        for (g, w) in p_zero.rs.iter().zip(&p_def.rs) {
            assert_eq!((g.0, g.1.to_bits()), (w.0, w.1.to_bits()), "act {ai}: zero changed rs");
        }
    }
}

#[test]
fn two_move_teacher_admissible_declines_incompatible_knobs() {
    let terrain = open_terrain();
    let (statics, st) = build_board(
        vec![
            make_profile("u1", 4, 4, 5, 100, 1, 0),
            make_profile("e1", 4, 4, 5, 100, 1, 0),
        ],
        &[("u1", 1, -15.0, 5, false), ("e1", 2, 15.0, 5, false)],
        &[0.0],
        2,
        "end",
        json!({}),
    );

    let mut no_opener = shipped_knobs(8);
    no_opener.leaf_opener_only = false;
    assert_eq!(
        run_search(&statics, &terrain, &st, no_opener, 1, None, 0.0).unwrap_err(),
        Unsupported::KnobPair("two_move_teacher without leaf_opener_only")
    );

    let mut tree = shipped_knobs(8);
    tree.search_mode = SearchMode::Tree;
    assert_eq!(
        run_search(&statics, &terrain, &st, tree, 1, None, 0.0).unwrap_err(),
        Unsupported::KnobPair("two_move_teacher + tree")
    );

    let mut grid = shipped_knobs(8);
    grid.grid_k = 4;
    struct Zero;
    impl LeafValue for Zero {
        fn value(&self, leaves: &[&State], _side: i64) -> Result<Vec<f64>, Unsupported> {
            Ok(vec![0.0; leaves.len()])
        }
    }
    assert_eq!(
        run_search(&statics, &terrain, &st, grid, 1, Some(&Zero), 0.0).unwrap_err(),
        Unsupported::KnobPair("two_move_teacher + grid_k")
    );

    let mut reply_net = shipped_knobs(8);
    reply_net.reply_by_net = true;
    assert_eq!(
        run_search(&statics, &terrain, &st, reply_net, 1, None, 0.0).unwrap_err(),
        Unsupported::KnobPair("reply_by_net + leaf_opener_only")
    );

    let k = shipped_knobs(8);
    let mut pol = Policy::new(&statics, &terrain, seams_of(&k));
    pol.tuning = tuning_of(&k);
    let act = ActStatics { playout_search: true, ..ActStatics::default() };
    let mut sc = Scratch::default();
    assert_eq!(
        Search::new(Rollout::new(pol, k), &act)
            .run(&st, 1, &mut sc, None)
            .unwrap_err(),
        Unsupported::KnobPair("two_move_teacher + playout_search")
    );
}

#[test]
fn two_move_teacher_k1_reproduces_one_ply_when_reply_is_noop() {
    let terrain = open_terrain();
    // u1 sits near the objective at x = -18"; e1 is far at x = +30" (48" away, cannot interact
    // with u1 or the objective in one move) and already out of reach; its reply cannot change
    // the objective contest or threaten u1.
    let (statics, st) = build_board(
        vec![
            make_profile("u1", 4, 4, 5, 100, 1, 0),
            make_profile("e1", 4, 4, 1, 50, 1, 0),
        ],
        &[("u1", 1, -24.0, 5, false), ("e1", 2, 30.0, 1, false)],
        &[-18.0],
        2,
        "end",
        json!({}),
    );
    let one = run_search(&statics, &terrain, &st, shipped_knobs(0), 1, None, 0.0).unwrap();
    let k1 = run_search(&statics, &terrain, &st, shipped_knobs(1), 1, None, 0.0).unwrap();

    assert_eq!(k1.pool_idx.len(), 1, "K=1 must evaluate only the top-1 candidate");
    assert_eq!(k1.rs.len(), 1, "K=1 rs must contain only the top-1 after-reply value");
    assert_eq!(k1.unit_key, one.unit_key);
    assert_eq!(k1.action.kind, one.action.kind);
    assert_eq!(k1.action.dest, one.action.dest);
    assert_eq!(k1.action.shoot, one.action.shoot);
    assert_eq!(k1.action.charge, one.action.charge);
}

#[test]
fn two_move_teacher_avoids_free_charge_that_one_ply_walks_into() {
    let terrain = open_terrain();
    // Fragile P1 unit (5 models, Q4 D5, 100 pts) starts at x = -15" (safe: 21" from P2's hammer).
    // Unowned objective sits at x = -4" (11" from u1 -> reachable by RUSH, 10" from hammer ->
    // comfortably inside hammer's 12" charge!). P2's melee hammer (10 models, Q2 D3, A3 AP2,
    // 400 pts) sits at x = +6.0": cannot reach u1 if u1 stays back, easily charges & wipes u1 if
    // u1 steps onto the marker, AND seizes the marker in the same charge.
    let (statics, st) = build_board(
        vec![
            make_profile("u1", 4, 5, 5, 100, 1, 0),
            make_profile("hammer", 2, 3, 10, 400, 3, 2),
        ],
        &[("u1", 1, -15.0, 5, false), ("hammer", 2, 6.0, 10, false)],
        &[-4.0],
        2,
        "end",
        json!({}),
    );

    let one = run_search(&statics, &terrain, &st, shipped_knobs(0), 1, None, 0.0).unwrap();
    let teacher = run_search(&statics, &terrain, &st, shipped_knobs(8), 1, None, 0.0).unwrap();

    let dest_x_in = |p: &Pick| -> f64 {
        p.action
            .dest
            .map(|d| d[0] / IN2M)
            .unwrap_or(-15.0)
    };
    let one_x = dest_x_in(&one);
    let teacher_x = dest_x_in(&teacher);
    // 1-ply walks within 12" charge range of the hammer at +6.0" (x > -6.0").
    assert!(
        6.0 - one_x <= 12.0,
        "expected one-ply to walk into the hammer's charge band, got x={one_x:.2}\" ({:?})",
        one.action
    );
    // Teacher sees the hammer's counter-charge wipe and stays out of charge range (or holds back).
    assert!(
        6.0 - teacher_x > 12.0,
        "expected teacher to stay outside hammer's 12\" charge band, got x={teacher_x:.2}\" ({:?}); one_ply x={one_x:.2}\"; rs={:?}; cands={:?}; leaf={:?}",
        teacher.action,
        teacher.rs,
        teacher.cands,
        teacher.last_leaf.as_ref().map(|s| (&s.roster.keys, &s.alive, &s.activated, &s.positions[0][0], &s.positions[1][0], &s.objectives))
    );
}

#[test]
fn two_move_teacher_books_round_end_when_both_sides_dry() {
    let terrain = open_terrain();
    // Case A: Round 4 round_vp (majority=round), P2 is ALREADY activated far away.
    // P1 sits on the marker (x = 0"). After P1 activates, BOTH sides are dry -> round 4 ends!
    // Without round-end bookkeeping, unbooked round 4 has left=0 so HOLD and leaving score identically.
    // With two_move_teacher, imagined_round_end books the seize & round VP ([2, 0]).
    let (statics, st_a) = build_board(
        vec![
            make_profile("u1", 4, 4, 5, 100, 1, 0),
            make_profile("e1", 4, 4, 5, 100, 1, 0),
        ],
        &[("u1", 1, 0.0, 5, false), ("e1", 2, 24.0, 5, true)],
        &[0.0],
        4,
        "round_vp",
        json!({"majority": "round"}),
    );
    let pick_a = run_search(&statics, &terrain, &st_a, shipped_knobs(8), 1, None, 0.0).unwrap();
    let leaf_a = pick_a.last_leaf.as_ref().expect("teacher must emit last_leaf");
    assert_eq!(pick_a.action.kind, HOLD, "must hold the marker to bank round 4 VP");
    assert_eq!(leaf_a.objectives[0].owner, 1, "imagined_round_end must seize marker for P1");
    let vp_a = nml_core::mission::vp_of(leaf_a.vp.as_deref());
    assert_eq!(vp_a, [2, 0], "imagined_round_end must book marker + round majority VP, got {vp_a:?}");

    // Case B: P2 has 1 un-activated unit far away -> P2 replies as the LAST activation of Round 4,
    // making both sides dry AFTER the reply. imagined_round_end must STILL book round 4!
    let (statics_b, st_b) = build_board(
        vec![
            make_profile("u1", 4, 4, 5, 100, 1, 0),
            make_profile("e1", 4, 4, 5, 100, 1, 0),
        ],
        &[("u1", 1, 0.0, 5, false), ("e1", 2, 24.0, 5, false)],
        &[0.0],
        4,
        "round_vp",
        json!({"majority": "round"}),
    );
    let pick_b = run_search(&statics_b, &terrain, &st_b, shipped_knobs(8), 1, None, 0.0).unwrap();
    let leaf_b = pick_b.last_leaf.as_ref().expect("teacher must emit last_leaf");
    assert_eq!(leaf_b.objectives[0].owner, 1, "post-reply round end must seize marker for P1");
    let vp_b = nml_core::mission::vp_of(leaf_b.vp.as_deref());
    assert_eq!(vp_b, [2, 0], "post-reply round end must book round 4 VP, got {vp_b:?}");
}

#[test]
fn two_move_teacher_uses_own_next_activation_when_opponent_is_dry() {
    let terrain = open_terrain();
    // P2 is already activated; P1 has TWO un-activated units.
    // The teacher's second ply must be P1's own remaining unit, after which both sides are dry.
    let (statics, st) = build_board(
        vec![
            make_profile("u1", 4, 4, 5, 100, 1, 0),
            make_profile("u2", 4, 4, 5, 100, 1, 0),
            make_profile("e1", 4, 4, 5, 100, 1, 0),
        ],
        &[
            ("u1", 1, -12.0, 5, false),
            ("u2", 1, -12.0, 5, false),
            ("e1", 2, 24.0, 5, true),
        ],
        &[-6.0],
        2,
        "end",
        json!({}),
    );
    let pick = run_search(&statics, &terrain, &st, shipped_knobs(4), 1, None, 0.0).unwrap();
    let leaf = pick.last_leaf.as_ref().expect("teacher must emit last_leaf");
    let i1 = leaf.roster.index["u1"];
    let i2 = leaf.roster.index["u2"];
    assert!(
        leaf.activated[i1] && leaf.activated[i2],
        "both own units must be activated after the dry-opponent follow-up: u1={} u2={}",
        leaf.activated[i1],
        leaf.activated[i2]
    );
}

#[test]
fn two_move_teacher_consults_seat_hook_and_never_mixes_depths() {
    let terrain = open_terrain();
    let (statics, st) = build_board(
        vec![
            make_profile("u1", 4, 4, 5, 100, 1, 0),
            make_profile("e1", 4, 4, 5, 100, 1, 0),
        ],
        &[("u1", 1, -12.0, 5, false), ("e1", 2, 12.0, 5, false)],
        &[-6.0, 6.0],
        2,
        "end",
        json!({}),
    );

    // Mock hook that scores post-reply leaves (both u1 & e1 activated) sharply negative (-5.0)
    // and post-opener leaves (only u1 activated) positive (+2.0), while logging every call.
    // If depths were mixed, a non-top-K 1-ply candidate (+2.0) would beat all top-K 2-ply
    // candidates (-5.0). With no depth mixing, winner MUST stay in the top-K set (len == 2).
    struct DepthProbe {
        own_calls: RefCell<usize>,
        opp_calls: RefCell<Vec<(i64, bool)>>,
    }
    impl LeafValue for DepthProbe {
        fn value(&self, leaves: &[&State], _side: i64) -> Result<Vec<f64>, Unsupported> {
            *self.own_calls.borrow_mut() += 1;
            Ok(leaves
                .iter()
                .map(|s| if s.activated.iter().filter(|&&a| a).count() >= 2 { -5.0 } else { 2.0 })
                .collect())
        }
        fn value_for_seat(
            &self,
            leaves: &[&State],
            side: i64,
            opener_seat: bool,
        ) -> Result<Vec<f64>, Unsupported> {
            self.opp_calls.borrow_mut().push((side, opener_seat));
            Ok(vec![0.0; leaves.len()])
        }
    }

    let full = run_search(&statics, &terrain, &st, shipped_knobs(0), 1, None, 0.0).unwrap();
    assert!(full.pool_idx.len() > 2, "fixture must have > 2 candidates, got {}", full.pool_idx.len());

    let probe = DepthProbe { own_calls: RefCell::new(0), opp_calls: RefCell::new(Vec::new()) };
    let pick = run_search(&statics, &terrain, &st, shipped_knobs(2), 1, Some(&probe), 1.0).unwrap();

    assert_eq!(pick.pool_idx.len(), 2, "pool_idx must hold only top-2 teacher rows");
    assert_eq!(pick.rs.len(), 2, "rs must hold only top-2 after-reply values");
    let winner_idx = pick.scored[pick.best_idx as usize].0 as usize;
    assert!(pick.pool_idx.contains(&winner_idx), "winner must come from the top-2 after-reply set");
    assert!(
        pick.expectation_after < 0.0,
        "winner must carry the after-reply value (< 0), never a 1-ply value (+2): {}",
        pick.expectation_after
    );
    assert_eq!(*probe.own_calls.borrow(), 2, "expected 2 own hook batches (1-ply + top-K leaves)");
    let opp = probe.opp_calls.borrow();
    assert_eq!(opp.len(), 2, "expected 2 opponent reply hook calls (one per top-2 candidate)");
    assert!(
        opp.iter().all(|&(side, opener)| side == 2 && !opener),
        "opponent reply must query side=2 with flipped opener_seat=false: {opp:?}"
    );
}
