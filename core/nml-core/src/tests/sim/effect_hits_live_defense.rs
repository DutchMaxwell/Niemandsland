//! Live defense rules (Grounded Defense, Grounded Protection, lent Defense, lent ignore rules,
//! and once-per-game Protection Feat) on Breath Attack, Storm Attack, Surprise Attack, and
//! post-melee Self-Destruct hits at `EPOCH_199_MARK_GRANTS` (below 199 stays byte-identical).
use super::*;
use crate::io::{Action, Seams};
use crate::mods::LiveMod;
use crate::rules::Registries;
use crate::state::{Profile, Profiles, Roster};
use crate::terrain::{CellParams, PlainTerrain, Terrain, RUINS};
use crate::unit::{StormFacet, StormSpec, SurpriseAttackSpec, UnitStatic};

const NEW: u32 = crate::acts::EPOCH_199_MARK_GRANTS;
const BESIDE: f64 = -1.0; // 0.5" beside the ruin edge (not inside cover)
const OPEN: f64 = -10.0;

fn make_profile(fac: &str, id: &str, n: usize, rules: &[&str], melee_weapon: bool) -> Profile {
    let weapons = if melee_weapon {
        vec![serde_json::json!({"name": "Blade", "range": 0.0, "attacks": 2, "count": 1, "ap": 0, "rules": []})]
    } else {
        vec![serde_json::json!({"name": "Gun", "range": 24.0, "attacks": 2, "count": 1, "ap": 0, "rules": []})]
    };
    serde_json::from_value(serde_json::json!({
        "unit_id": id, "name": id, "quality": 4, "defense": 4, "tough": 1,
        "wounds_max": vec![1; n], "model_count": n,
        "weapons": weapons,
        "game_system": "aof", "faction_folder": fac,
        "special_rules": rules, "caster_value": 0, "item_grants": [], "attached_hero_rules": [],
    }))
    .unwrap()
}

fn def_buff(def_mod: i64, scope: &str, once: bool) -> LiveMod {
    LiveMod {
        hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0,
        def_mod, defense_mod: 0, move_mod: 0, range_in: 0,
        grants_rule: Rc::from(""), scope: Rc::from(scope),
        model: false, attackers: false, once, game: false, name: Rc::from("Defense Ward"),
    }
}

fn setup_fac(
    epoch: u32,
    fac: &str,
    b_rules: &[&str],
    b_x: f64,
    c_rules: Option<&[&str]>,
    c_x: f64,
    melee: bool,
) -> (Vec<UnitStatic>, State, Terrain) {
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    reg.set_rules_epoch(epoch);
    let list = vec![
        make_profile(fac, "a", 1, &[], melee),
        make_profile(fac, "ah", 1, &[], melee),
        make_profile(fac, "b", 5, b_rules, melee),
        make_profile(fac, "c", 5, c_rules.unwrap_or(&[]), melee),
    ];
    let statics: Vec<UnitStatic> = list.iter().map(|p| UnitStatic::build_for(&mut reg, p, epoch)).collect();
    let mut st = four_unit_line();
    let keys: Vec<String> = ["a", "ah", "b", "c"].iter().map(|k| k.to_string()).collect();
    let index = keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect();
    st.roster = Rc::new(Roster { keys, index, profile: vec![0, 1, 2, 3] });
    st.profiles = Rc::new(Profiles { list, index: HashMap::new() });
    (st.round, st.rounds_total, st.player) = (2, 4, vec![1, 1, 2, 2]);
    (st.moved_round, st.act_moved_round) = (vec![1; 4], vec![1; 4]);
    st.attached = Rc::new(vec![vec![]; 4]);
    st.attached_to = Rc::new(vec![None; 4]);
    let board = Terrain::build(&PlainTerrain {
        cells: (0..24).map(|z| [22.0, f64::from(z), f64::from(RUINS)]).collect(),
        cell_params: CellParams {
            table_size_feet: [6.0, 4.0], grid_rotation_degrees: 0.0,
            grid_size_inches: 3.0, inches_to_meters: IN2M,
        },
        ..Default::default()
    });
    let edge = (0..720)
        .map(|k| -36.0 + f64::from(k) * 0.1)
        .find(|&x| board.type_at([(x * IN2M) as f32, 0.0, 0.0]) == RUINS)
        .expect("ruins edge");
    let at = |x: f64, z: f64| [(edge + x) * IN2M, 0.0, z * IN2M];
    let ax = if melee { b_x - 1.0 } else { b_x - 4.0 };
    let places = [
        vec![at(ax, 0.0)],
        vec![],
        (0..5).map(|k| at(b_x, k as f64 * 1.1)).collect(),
        if c_rules.is_some() { (0..5).map(|k| at(c_x, -2.0 - k as f64 * 1.1)).collect() } else { vec![] },
    ];
    for (i, p) in places.into_iter().enumerate() {
        st.alive[i] = p.len() as i64;
        st.wounds[i] = vec![1; p.len()];
        let pts: Vec<V3> = p.iter().map(|&q| geom::to_f32(q)).collect();
        st.in_cover[i] = crate::terrain::majority_in_cover(&pts, &vec![0.5 * IN2M; p.len()], p.len(), |q| board.type_at(q));
        st.positions[i] = p;
    }
    st.radii = Rc::new(st.positions.iter().map(|p| vec![0.5 * IN2M; p.len()]).collect());
    (statics, st, board)
}

fn setup(
    epoch: u32,
    b_rules: &[&str],
    b_x: f64,
    c_rules: Option<&[&str]>,
    c_x: f64,
    melee: bool,
) -> (Vec<UnitStatic>, State, Terrain) {
    let fac = if b_rules.contains(&"Protection Feat") { "saurians" } else { "volcanic_dwarves" };
    setup_fac(epoch, fac, b_rules, b_x, c_rules, c_x, melee)
}

fn first_save_and_ignore(shot: &ShootResult, owner: &str) -> (i64, usize) {
    let target = shot.rolls.iter().find(|r| r.kind == "defense" && r.owner == owner).expect("defense roll").target;
    let ignores = shot.rolls.iter().filter(|r| r.kind == "attack" && r.owner == owner && r.target == 5).count();
    (target, ignores)
}

fn run_breath(
    epoch: u32,
    b_rules: &[&str],
    b_x: f64,
    buffs: Vec<LiveMod>,
    faces: Vec<Vec<u8>>,
) -> (State, ShootResult) {
    let (mut statics, mut st, board) = setup(epoch, b_rules, b_x, None, OPEN, false);
    statics[0].breath_attack_active = true;
    st.buffs[2] = buffs;
    let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Seams::default() };
    let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: None, charge: None, patient: false, split: None, traced: None, teleport: None };
    let mut tray = Tray::supplied(faces);
    resolve_stochastic_tray_on_board(&statics, &st, &action, &board, seams, &mut crate::rng::GodotRng::new(0), &mut tray).unwrap()
}

fn run_storm(
    epoch: u32,
    b_rules: &[&str],
    b_x: f64,
    buffs: Vec<LiveMod>,
    faces: Vec<Vec<u8>>,
) -> (State, ShootResult) {
    let (mut statics, mut st, board) = setup(epoch, b_rules, b_x, None, OPEN, false);
    statics[0].storm = vec![StormSpec {
        name: "Storm of War".into(), dice: 3, trigger: 2, range_in: 12.0, hits: 3, facet: StormFacet::Ap1,
    }];
    st.buffs[2] = buffs;
    let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Seams::default() };
    let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: None, charge: None, patient: false, split: None, traced: None, teleport: None };
    let mut tray = Tray::supplied(faces);
    resolve_stochastic_tray_on_board(&statics, &st, &action, &board, seams, &mut crate::rng::GodotRng::new(0), &mut tray).unwrap()
}

fn run_surprise(
    epoch: u32,
    b_rules: &[&str],
    b_x: f64,
    buffs: Vec<LiveMod>,
    faces: Vec<Vec<u8>>,
) -> (State, ShootResult) {
    let (mut statics, mut st, board) = setup(epoch, b_rules, b_x, None, OPEN, false);
    statics[0].surprise_attack = Some(SurpriseAttackSpec { dice: 3, trigger: 2, range_in: 12.0, ap: 1, needs_los: false });
    st.buffs[2] = buffs;
    let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Seams::default() };
    let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: None, charge: None, patient: false, split: None, traced: None, teleport: None };
    let mut tray = Tray::supplied(faces);
    resolve_stochastic_tray_on_board(&statics, &st, &action, &board, seams, &mut crate::rng::GodotRng::new(0), &mut tray).unwrap()
}

fn run_self_destruct(
    epoch: u32,
    b_rules: &[&str],
    b_x: f64,
    buffs: Vec<LiveMod>,
    faces: Vec<Vec<u8>>,
) -> (State, ShootResult) {
    let (mut statics, mut st, board) = setup(epoch, b_rules, b_x, None, OPEN, true);
    statics[0].ctx.self_destruct_rating = 3;
    st.buffs[2] = buffs;
    let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Seams::default() };
    mark_near_terrain(&statics, &mut st, Cover::Board(&board), seams);
    let mut shot = ShootResult::default();
    let mut tray = Tray::supplied(faces);
    self_destruct_post_melee(&statics, &mut st, 0, 2, seams, &mut tray, &mut shot);
    (st, shot)
}

#[test]
fn breath_attack_uses_live_defense_and_spends_protection_feat_once_at_199() {
    // Grounded Defense alone beside ruin: AP(1) vs Def 4+ -> 4+ at 199, 5+ at 198 and in the open.
    let (_, s199) = run_breath(NEW, &["Grounded Defense"], BESIDE, vec![], vec![vec![6], vec![4, 4, 4]]);
    let (_, s198) = run_breath(NEW - 1, &["Grounded Defense"], BESIDE, vec![], vec![vec![6], vec![4, 4, 4], vec![6]]);
    let (_, sopen) = run_breath(NEW, &["Grounded Defense"], OPEN, vec![], vec![vec![6], vec![4, 4, 4], vec![6]]);
    assert_eq!(first_save_and_ignore(&s199, "b"), (4, 0), "Breath Grounded Defense beside ruin at 199");
    assert_eq!(first_save_and_ignore(&s198, "b"), (5, 0), "Breath Grounded Defense beside ruin at 198");
    assert_eq!(first_save_and_ignore(&sopen, "b"), (5, 0), "Breath Grounded Defense in open at 199");

    // Grounded Protection alone beside ruin: rolls 5+ ignore at 199, not at 198 or in the open.
    let (_, gp199) = run_breath(NEW, &["Grounded Protection"], BESIDE, vec![], vec![vec![6], vec![1, 1, 6], vec![5, 5]]);
    let (_, gp198) = run_breath(NEW - 1, &["Grounded Protection"], BESIDE, vec![], vec![vec![6], vec![1, 1, 6]]);
    let (_, gpopen) = run_breath(NEW, &["Grounded Protection"], OPEN, vec![], vec![vec![6], vec![1, 1, 6]]);
    assert_eq!(first_save_and_ignore(&gp199, "b"), (5, 1), "Breath Grounded Protection beside ruin at 199");
    assert_eq!(first_save_and_ignore(&gp198, "b"), (5, 0), "Breath Grounded Protection beside ruin at 198");
    assert_eq!(first_save_and_ignore(&gpopen, "b"), (5, 0), "Breath Grounded Protection in open at 199");

    // Lent Defense (+1 to Defense grant, Grounded Defense grant beside ruin, LiveMod def_mod=+1).
    let (_, ld_g) = run_breath(NEW, &[], OPEN, vec![super::v361_buff_grants::grant("+1 to Defense")], vec![vec![6], vec![4, 4, 4]]);
    let (_, ld_gd) = run_breath(NEW, &[], BESIDE, vec![super::v361_buff_grants::grant("Grounded Defense")], vec![vec![6], vec![4, 4, 4]]);
    let (_, ld_m) = run_breath(NEW, &[], OPEN, vec![def_buff(1, "", false)], vec![vec![6], vec![4, 4, 4]]);
    let (_, ld_198) = run_breath(NEW - 1, &[], OPEN, vec![def_buff(1, "", false)], vec![vec![6], vec![4, 4, 4], vec![6]]);
    assert_eq!(first_save_and_ignore(&ld_g, "b").0, 4, "Breath lent +1 to Defense at 199");
    assert_eq!(first_save_and_ignore(&ld_gd, "b").0, 4, "Breath lent Grounded Defense beside ruin at 199");
    assert_eq!(first_save_and_ignore(&ld_m, "b").0, 4, "Breath lent def_mod=+1 at 199");
    assert_eq!(first_save_and_ignore(&ld_198, "b").0, 5, "Breath lent def_mod=+1 at 198");

    // Lent ignore rule (Regeneration grant): rolls 5+ at 199, spends once-grant, ignored at 198.
    let (st_r, lr199) = run_breath(NEW, &[], OPEN, vec![super::v361_buff_grants::grant("Regeneration")], vec![vec![6], vec![1, 6, 6], vec![5]]);
    let (_, lr198) = run_breath(NEW - 1, &[], OPEN, vec![super::v361_buff_grants::grant("Regeneration")], vec![vec![6], vec![1, 6, 6]]);
    assert_eq!(first_save_and_ignore(&lr199, "b"), (5, 1), "Breath lent Regeneration at 199");
    assert!(st_r.buffs[2].is_empty(), "Breath spends once Regeneration grant after incoming wound");
    assert_eq!(first_save_and_ignore(&lr198, "b"), (5, 0), "Breath lent Regeneration at 198");

    // Once-only Defense buff is spent on Breath Attack; an unrelated attacker-side grant (Slayer) survives.
    let (st_once, ld_once) = run_breath(
        NEW, &[], OPEN,
        vec![def_buff(1, "", true), super::v361_buff_grants::grant("Slayer")],
        vec![vec![6], vec![4, 4, 4]],
    );
    assert_eq!(first_save_and_ignore(&ld_once, "b").0, 4, "Breath uses once Defense buff");
    assert_eq!(st_once.buffs[2].len(), 1, "Breath spends once Defense buff but keeps unrelated Slayer grant");
    assert_eq!(&*st_once.buffs[2][0].grants_rule, "Slayer");

    // Protection Feat (once per game): rolls on first Breath Attack, spends feats_used, does NOT roll on a second Breath Attack.
    let (mut statics, mut st, board) = setup(NEW, &["Protection Feat"], OPEN, None, OPEN, false);
    statics[0].breath_attack_active = true;
    let seams = Seams { rules_epoch: NEW, tray_exact: true, hero_attach: true, ..Seams::default() };
    let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: None, charge: None, patient: false, split: None, traced: None, teleport: None };
    let (st1, shot1) = resolve_stochastic_tray_on_board(
        &statics, &st, &action, &board, seams, &mut crate::rng::GodotRng::new(0),
        &mut Tray::supplied(vec![vec![6], vec![1, 6, 6], vec![5]]),
    ).unwrap();
    assert_eq!(first_save_and_ignore(&shot1, "b"), (5, 1), "first Breath rolls Protection Feat");
    assert!(st1.feats_used[2].iter().any(|n| n == PROTECTION_FEAT), "first Breath spends Protection Feat");
    st = st1;
    let (_, shot2) = resolve_stochastic_tray_on_board(
        &statics, &st, &action, &board, seams, &mut crate::rng::GodotRng::new(0),
        &mut Tray::supplied(vec![vec![6], vec![1, 6, 6]]),
    ).unwrap();
    assert_eq!(first_save_and_ignore(&shot2, "b"), (5, 0), "second Breath does NOT re-roll spent Protection Feat");
}

#[test]
fn breath_attack_target_pick_sees_grounded_defense_at_199_not_198() {
    // Two equal-size 4+ enemies in 6": "b" has Grounded Defense beside ruin (3+ at 199), "c" is plain (4+).
    for (epoch, want_target) in [(NEW - 1, "b"), (NEW, "c")] {
        let (mut statics, st, board) = setup(epoch, &["Grounded Defense"], BESIDE, Some(&[]), BESIDE, false);
        statics[0].breath_attack_active = true;
        let seams = Seams { rules_epoch: epoch, tray_exact: true, hero_attach: true, ..Seams::default() };
        let action = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: None, charge: None, patient: false, split: None, traced: None, teleport: None };
        let (_, shot) = resolve_stochastic_tray_on_board(
            &statics, &st, &action, &board, seams, &mut crate::rng::GodotRng::new(0),
            &mut Tray::supplied(vec![vec![6], vec![6, 6, 6]]),
        ).unwrap();
        let owner = &shot.rolls.iter().find(|r| r.kind == "defense").expect("defense").owner;
        assert_eq!(owner, want_target, "epoch {epoch}: Breath picks {want_target}");
    }
}

#[test]
fn storm_attack_uses_live_defense_and_spends_protection_feat_once_at_199() {
    // Grounded Defense alone beside ruin: 1 success (roll [6, 1, 1]) -> AP(1) vs 4+ -> 4+ at 199, 5+ at 198 / open.
    let (_, s199) = run_storm(NEW, &["Grounded Defense"], BESIDE, vec![], vec![vec![6, 1, 1], vec![4, 4, 4]]);
    let (_, s198) = run_storm(NEW - 1, &["Grounded Defense"], BESIDE, vec![], vec![vec![6, 1, 1], vec![4, 4, 4], vec![6]]);
    let (_, sopen) = run_storm(NEW, &["Grounded Defense"], OPEN, vec![], vec![vec![6, 1, 1], vec![4, 4, 4], vec![6]]);
    assert_eq!(first_save_and_ignore(&s199, "b"), (4, 0), "Storm Grounded Defense beside ruin at 199");
    assert_eq!(first_save_and_ignore(&s198, "b"), (5, 0), "Storm Grounded Defense beside ruin at 198");
    assert_eq!(first_save_and_ignore(&sopen, "b"), (5, 0), "Storm Grounded Defense in open at 199");

    // Grounded Protection alone beside ruin.
    let (_, gp199) = run_storm(NEW, &["Grounded Protection"], BESIDE, vec![], vec![vec![6, 1, 1], vec![1, 6, 6], vec![5]]);
    let (_, gp198) = run_storm(NEW - 1, &["Grounded Protection"], BESIDE, vec![], vec![vec![6, 1, 1], vec![1, 6, 6]]);
    let (_, gpopen) = run_storm(NEW, &["Grounded Protection"], OPEN, vec![], vec![vec![6, 1, 1], vec![1, 6, 6]]);
    assert_eq!(first_save_and_ignore(&gp199, "b"), (5, 1), "Storm Grounded Protection beside ruin at 199");
    assert_eq!(first_save_and_ignore(&gp198, "b"), (5, 0), "Storm Grounded Protection beside ruin at 198");
    assert_eq!(first_save_and_ignore(&gpopen, "b"), (5, 0), "Storm Grounded Protection in open at 199");

    // Lent Defense + Lent Regeneration.
    let (_, ld_g) = run_storm(NEW, &[], OPEN, vec![super::v361_buff_grants::grant("+1 to Defense")], vec![vec![6, 1, 1], vec![4, 4, 4]]);
    let (_, ld_m) = run_storm(NEW, &[], OPEN, vec![def_buff(1, "", false)], vec![vec![6, 1, 1], vec![4, 4, 4]]);
    let (st_r, lr199) = run_storm(NEW, &[], OPEN, vec![super::v361_buff_grants::grant("Regeneration")], vec![vec![6, 1, 1], vec![1, 6, 6], vec![5]]);
    let (_, lr198) = run_storm(NEW - 1, &[], OPEN, vec![super::v361_buff_grants::grant("Regeneration")], vec![vec![6, 1, 1], vec![1, 6, 6]]);
    assert_eq!(first_save_and_ignore(&ld_g, "b").0, 4, "Storm lent +1 to Defense at 199");
    assert_eq!(first_save_and_ignore(&ld_m, "b").0, 4, "Storm lent def_mod=+1 at 199");
    assert_eq!(first_save_and_ignore(&lr199, "b"), (5, 1), "Storm lent Regeneration at 199");
    assert!(st_r.buffs[2].is_empty(), "Storm spends once Regeneration grant");
    assert_eq!(first_save_and_ignore(&lr198, "b"), (5, 0), "Storm lent Regeneration at 198");

    // Protection Feat across TWO Storm successes ([6, 6, 1]): rolls ONCE on success 1, NOT on success 2.
    let (st_pf, pf) = run_storm(
        NEW, &["Protection Feat"], OPEN, vec![],
        vec![vec![6, 6, 1], vec![1, 6, 6], vec![5], vec![1, 6, 6]],
    );
    assert_eq!(first_save_and_ignore(&pf, "b"), (5, 1), "Storm Protection Feat rolls once across two successes");
    assert!(st_pf.feats_used[2].iter().any(|n| n == PROTECTION_FEAT), "Storm spends Protection Feat");
}

#[test]
fn surprise_attack_uses_live_defense_and_spends_protection_feat_once_at_199() {
    // Grounded Defense alone beside ruin (activation path + standalone step_surprise path).
    let (_, s199) = run_surprise(NEW, &["Grounded Defense"], BESIDE, vec![], vec![vec![6, 6, 6], vec![4, 4, 4]]);
    let (_, s198) = run_surprise(NEW - 1, &["Grounded Defense"], BESIDE, vec![], vec![vec![6, 6, 6], vec![4, 4, 4], vec![6]]);
    let (_, sopen) = run_surprise(NEW, &["Grounded Defense"], OPEN, vec![], vec![vec![6, 6, 6], vec![4, 4, 4], vec![6]]);
    assert_eq!(first_save_and_ignore(&s199, "b"), (4, 0), "Surprise Grounded Defense beside ruin at 199");
    assert_eq!(first_save_and_ignore(&s198, "b"), (5, 0), "Surprise Grounded Defense beside ruin at 198");
    assert_eq!(first_save_and_ignore(&sopen, "b"), (5, 0), "Surprise Grounded Defense in open at 199");

    // Standalone step_surprise with Grounded Defense alone beside ruin.
    let (mut statics, st, board) = setup(NEW, &["Grounded Defense"], BESIDE, None, OPEN, false);
    statics[0].surprise_attack = Some(SurpriseAttackSpec { dice: 3, trigger: 2, range_in: 12.0, ap: 1, needs_los: false });
    let seams = Seams { rules_epoch: NEW, tray_exact: true, hero_attach: true, ..Seams::default() };
    let crate::effect::SurpriseStep::NeedRoll { target, .. } =
        crate::effect::step_surprise(&statics, &st, "a", &board, &[], &[], seams, &[vec![6, 6, 6]])
    else { panic!("expected Surprise Defense roll") };
    assert_eq!(target, 4, "step_surprise Grounded Defense alone beside ruin saves on 4+");

    // Grounded Protection alone beside ruin.
    let (_, gp199) = run_surprise(NEW, &["Grounded Protection"], BESIDE, vec![], vec![vec![6, 6, 6], vec![1, 6, 6], vec![5]]);
    let (_, gp198) = run_surprise(NEW - 1, &["Grounded Protection"], BESIDE, vec![], vec![vec![6, 6, 6], vec![1, 6, 6]]);
    let (_, gpopen) = run_surprise(NEW, &["Grounded Protection"], OPEN, vec![], vec![vec![6, 6, 6], vec![1, 6, 6]]);
    assert_eq!(first_save_and_ignore(&gp199, "b"), (5, 1), "Surprise Grounded Protection beside ruin at 199");
    assert_eq!(first_save_and_ignore(&gp198, "b"), (5, 0), "Surprise Grounded Protection beside ruin at 198");
    assert_eq!(first_save_and_ignore(&gpopen, "b"), (5, 0), "Surprise Grounded Protection in open at 199");

    // Lent Defense + Lent Regeneration + Protection Feat.
    let (_, ld_g) = run_surprise(NEW, &[], OPEN, vec![super::v361_buff_grants::grant("+1 to Defense")], vec![vec![6, 6, 6], vec![4, 4, 4]]);
    let (_, ld_m) = run_surprise(NEW, &[], OPEN, vec![def_buff(1, "", false)], vec![vec![6, 6, 6], vec![4, 4, 4]]);
    let (st_r, lr199) = run_surprise(NEW, &[], OPEN, vec![super::v361_buff_grants::grant("Regeneration")], vec![vec![6, 6, 6], vec![1, 6, 6], vec![5]]);
    let (_, lr198) = run_surprise(NEW - 1, &[], OPEN, vec![super::v361_buff_grants::grant("Regeneration")], vec![vec![6, 6, 6], vec![1, 6, 6]]);
    let (st_pf, pf) = run_surprise(NEW, &["Protection Feat"], OPEN, vec![], vec![vec![6, 6, 6], vec![1, 6, 6], vec![5]]);
    assert_eq!(first_save_and_ignore(&ld_g, "b").0, 4, "Surprise lent +1 to Defense at 199");
    assert_eq!(first_save_and_ignore(&ld_m, "b").0, 4, "Surprise lent def_mod=+1 at 199");
    assert_eq!(first_save_and_ignore(&lr199, "b"), (5, 1), "Surprise lent Regeneration at 199");
    assert!(st_r.buffs[2].is_empty(), "Surprise spends once Regeneration grant");
    assert_eq!(first_save_and_ignore(&lr198, "b"), (5, 0), "Surprise lent Regeneration at 198");
    assert_eq!(first_save_and_ignore(&pf, "b"), (5, 1), "Surprise rolls Protection Feat at 199");
    assert!(st_pf.feats_used[2].iter().any(|n| n == PROTECTION_FEAT), "Surprise spends Protection Feat");
}

#[test]
fn self_destruct_post_melee_uses_live_defense_and_spends_protection_feat_once_at_199() {
    // Grounded Defense alone beside ruin: AP(0) vs Def 4+ -> 3+ at 199, 4+ at 198 and in the open.
    let (_, s199) = run_self_destruct(NEW, &["Grounded Defense"], BESIDE, vec![], vec![vec![3, 3, 3]]);
    let (_, s198) = run_self_destruct(NEW - 1, &["Grounded Defense"], BESIDE, vec![], vec![vec![3, 3, 3]]);
    let (_, sopen) = run_self_destruct(NEW, &["Grounded Defense"], OPEN, vec![], vec![vec![3, 3, 3]]);
    assert_eq!(first_save_and_ignore(&s199, "b"), (3, 0), "Self-Destruct Grounded Defense beside ruin at 199");
    assert_eq!(first_save_and_ignore(&s198, "b"), (4, 0), "Self-Destruct Grounded Defense beside ruin at 198");
    assert_eq!(first_save_and_ignore(&sopen, "b"), (4, 0), "Self-Destruct Grounded Defense in open at 199");

    // Grounded Protection alone beside ruin.
    let (_, gp199) = run_self_destruct(NEW, &["Grounded Protection"], BESIDE, vec![], vec![vec![1, 6, 6], vec![5]]);
    let (_, gp198) = run_self_destruct(NEW - 1, &["Grounded Protection"], BESIDE, vec![], vec![vec![1, 6, 6]]);
    let (_, gpopen) = run_self_destruct(NEW, &["Grounded Protection"], OPEN, vec![], vec![vec![1, 6, 6]]);
    assert_eq!(first_save_and_ignore(&gp199, "b"), (4, 1), "Self-Destruct Grounded Protection beside ruin at 199");
    assert_eq!(first_save_and_ignore(&gp198, "b"), (4, 0), "Self-Destruct Grounded Protection beside ruin at 198");
    assert_eq!(first_save_and_ignore(&gpopen, "b"), (4, 0), "Self-Destruct Grounded Protection in open at 199");

    // Lent Defense: melee/any applies (3+), shooting-only does NOT apply (4+).
    let (_, ld_g) = run_self_destruct(NEW, &[], OPEN, vec![super::v361_buff_grants::grant("+1 to Defense")], vec![vec![3, 3, 3]]);
    let (_, ld_m) = run_self_destruct(NEW, &[], OPEN, vec![def_buff(1, "melee", false)], vec![vec![3, 3, 3]]);
    let (_, ld_sh) = run_self_destruct(NEW, &[], OPEN, vec![def_buff(1, "shooting", false)], vec![vec![3, 3, 3]]);
    let (_, ld_198) = run_self_destruct(NEW - 1, &[], OPEN, vec![def_buff(1, "melee", false)], vec![vec![3, 3, 3]]);
    assert_eq!(first_save_and_ignore(&ld_g, "b").0, 3, "Self-Destruct lent +1 to Defense at 199");
    assert_eq!(first_save_and_ignore(&ld_m, "b").0, 3, "Self-Destruct melee def_mod=+1 at 199");
    assert_eq!(first_save_and_ignore(&ld_sh, "b").0, 4, "Self-Destruct ignores shooting-only def_mod");
    assert_eq!(first_save_and_ignore(&ld_198, "b").0, 4, "Self-Destruct melee def_mod=+1 at 198");

    // Lent Regeneration + Protection Feat.
    let (st_r, lr199) = run_self_destruct(NEW, &[], OPEN, vec![super::v361_buff_grants::grant("Regeneration")], vec![vec![1, 6, 6], vec![5]]);
    let (_, lr198) = run_self_destruct(NEW - 1, &[], OPEN, vec![super::v361_buff_grants::grant("Regeneration")], vec![vec![1, 6, 6]]);
    let (st_pf, pf) = run_self_destruct(NEW, &["Protection Feat"], OPEN, vec![], vec![vec![1, 6, 6], vec![5]]);
    assert_eq!(first_save_and_ignore(&lr199, "b"), (4, 1), "Self-Destruct lent Regeneration at 199");
    assert!(st_r.buffs[2].is_empty(), "Self-Destruct spends once Regeneration grant");
    assert_eq!(first_save_and_ignore(&lr198, "b"), (4, 0), "Self-Destruct lent Regeneration at 198");
    assert_eq!(first_save_and_ignore(&pf, "b"), (4, 1), "Self-Destruct rolls Protection Feat at 199");
    assert!(st_pf.feats_used[2].iter().any(|n| n == PROTECTION_FEAT), "Self-Destruct spends Protection Feat");
}

#[test]
fn player_is_asked_for_protection_feat_on_all_four_hits_and_two_breaths_use_once() {
    let seams = Seams { rules_epoch: NEW, tray_exact: true, hero_attach: true, ..Seams::default() };
    let hold = Action { kind: HOLD, unit: "a".into(), dest: None, shoot: None, charge: None, patient: false, split: None, traced: None, teleport: None };

    // 1. Breath Attack: unanswered asks once, keep spends nothing, use spends once, second Breath neither asks nor rolls.
    let (mut statics, st0, board) = setup(NEW, &["Protection Feat"], OPEN, None, OPEN, false);
    statics[0].breath_attack_active = true;
    let ask_id = "feat:protection:breath:b";
    let mut tray_ask = Tray::supplied(vec![vec![6], vec![1, 6, 6]]);
    tray_ask.offer_free(ask_id.into(), None);
    let (st_ask, shot_ask) = resolve_stochastic_tray_on_board(&statics, &st0, &hold, &board, seams, &mut crate::rng::GodotRng::new(0), &mut tray_ask).unwrap();
    assert!(tray_ask.feed().unwrap().free_choices[0].reached.is_some(), "Breath asks human owner");
    assert_eq!(first_save_and_ignore(&shot_ask, "b"), (5, 0));
    assert!(st_ask.feats_used[2].is_empty(), "unanswered Breath does not spend");

    let mut tray_keep = Tray::supplied(vec![vec![6], vec![1, 6, 6]]);
    tray_keep.offer_free(ask_id.into(), Some("keep".into()));
    let (st_keep, shot_keep) = resolve_stochastic_tray_on_board(&statics, &st0, &hold, &board, seams, &mut crate::rng::GodotRng::new(0), &mut tray_keep).unwrap();
    assert_eq!(first_save_and_ignore(&shot_keep, "b"), (5, 0), "Breath keep rolls no ignore");
    assert!(st_keep.feats_used[2].is_empty(), "Breath keep spends nothing");

    let mut tray_use = Tray::supplied(vec![vec![6], vec![1, 6, 6], vec![5]]);
    tray_use.offer_free(ask_id.into(), Some("use".into()));
    let (st_use, shot_use) = resolve_stochastic_tray_on_board(&statics, &st0, &hold, &board, seams, &mut crate::rng::GodotRng::new(0), &mut tray_use).unwrap();
    assert_eq!(first_save_and_ignore(&shot_use, "b"), (5, 1), "Breath use rolls Protection Feat");
    assert_eq!(st_use.feats_used[2], [PROTECTION_FEAT], "Breath use spends once");

    let mut tray_second = Tray::supplied(vec![vec![6], vec![1, 6, 6]]);
    tray_second.offer_free(ask_id.into(), None);
    let (_, shot_second) = resolve_stochastic_tray_on_board(&statics, &st_use, &hold, &board, seams, &mut crate::rng::GodotRng::new(0), &mut tray_second).unwrap();
    assert!(tray_second.feed().unwrap().free_choices[0].reached.is_none(), "second Breath does not ask once spent");
    assert_eq!(first_save_and_ignore(&shot_second, "b"), (5, 0), "second Breath rolls no ignore once spent");

    // 2. Storm Attack: ask, keep spends nothing, use spends once.
    let (mut statics, st0, board) = setup(NEW, &["Protection Feat"], OPEN, None, OPEN, false);
    statics[0].storm = vec![StormSpec { name: "Storm of War".into(), dice: 3, trigger: 2, range_in: 12.0, hits: 3, facet: StormFacet::Ap1 }];
    let mut tray_k = Tray::supplied(vec![vec![6, 1, 1], vec![1, 6, 6]]);
    tray_k.offer_free("feat:protection:storm:b".into(), Some("keep".into()));
    let (st_k, shot_k) = resolve_stochastic_tray_on_board(&statics, &st0, &hold, &board, seams, &mut crate::rng::GodotRng::new(0), &mut tray_k).unwrap();
    assert!(tray_k.feed().unwrap().free_choices[0].reached.is_some());
    assert_eq!(first_save_and_ignore(&shot_k, "b"), (5, 0));
    assert!(st_k.feats_used[2].is_empty(), "Storm keep spends nothing");

    let mut tray_u = Tray::supplied(vec![vec![6, 1, 1], vec![1, 6, 6], vec![5]]);
    tray_u.offer_free("feat:protection:storm:b".into(), Some("use".into()));
    let (st_u, shot_u) = resolve_stochastic_tray_on_board(&statics, &st0, &hold, &board, seams, &mut crate::rng::GodotRng::new(0), &mut tray_u).unwrap();
    assert_eq!(first_save_and_ignore(&shot_u, "b"), (5, 1));
    assert_eq!(st_u.feats_used[2], [PROTECTION_FEAT], "Storm use spends once");

    // 3. Surprise Attack (standalone step_surprise): asks before morale, keep spends nothing, use rolls and spends once.
    let (mut statics, st0, board) = setup(NEW, &["Protection Feat"], OPEN, None, OPEN, false);
    statics[0].surprise_attack = Some(SurpriseAttackSpec { dice: 3, trigger: 2, range_in: 12.0, ap: 1, needs_los: false });
    let offers = vec!["feat:protection:surprise:b".to_string()];
    let faces = vec![vec![6, 6, 6], vec![1, 1, 1]]; // 3 wounds -> triggers morale if not ignored
    let crate::effect::SurpriseStep::NeedChoice { id, options, .. } =
        crate::effect::step_surprise(&statics, &st0, "a", &board, &offers, &[], seams, &faces)
    else { panic!("standalone Surprise must ask Protection Feat before morale") };
    assert_eq!(id, "feat:protection:surprise:b");
    assert_eq!(options, ["use", "keep"]);

    let keep_ans = vec![("feat:protection:surprise:b".into(), "keep".into())];
    let crate::effect::SurpriseStep::Done { state: st_sk, .. } =
        crate::effect::step_surprise(&statics, &st0, "a", &board, &offers, &keep_ans, seams, &[vec![6, 6, 6], vec![1, 6, 6]])
    else { panic!("Surprise keep completes") };
    assert!(st_sk.feats_used[2].is_empty(), "Surprise keep spends nothing");

    let use_ans = vec![("feat:protection:surprise:b".into(), "use".into())];
    let crate::effect::SurpriseStep::Done { state: st_su, .. } =
        crate::effect::step_surprise(&statics, &st0, "a", &board, &offers, &use_ans, seams, &[vec![6, 6, 6], vec![1, 6, 6], vec![5]])
    else { panic!("Surprise use completes") };
    assert_eq!(st_su.alive[2], 5, "Surprise use ignores the wound on 5+");
    assert_eq!(st_su.feats_used[2], [PROTECTION_FEAT], "Surprise use spends once");

    // 4. Self-Destruct post melee: ask, keep spends nothing, use rolls and spends once.
    let (mut statics, mut st0, board) = setup(NEW, &["Protection Feat"], OPEN, None, OPEN, true);
    statics[0].ctx.self_destruct_rating = 3;
    mark_near_terrain(&statics, &mut st0, Cover::Board(&board), seams);
    let mut st_dk = st0.clone();
    let mut shot_dk = ShootResult::default();
    let mut tray_dk = Tray::supplied(vec![vec![1, 6, 6]]);
    tray_dk.offer_free("feat:protection:self_destruct:b".into(), Some("keep".into()));
    self_destruct_post_melee(&statics, &mut st_dk, 0, 2, seams, &mut tray_dk, &mut shot_dk);
    assert!(tray_dk.feed().unwrap().free_choices[0].reached.is_some());
    assert_eq!(first_save_and_ignore(&shot_dk, "b"), (4, 0));
    assert!(st_dk.feats_used[2].is_empty(), "Self-Destruct keep spends nothing");

    let mut st_du = st0;
    let mut shot_du = ShootResult::default();
    let mut tray_du = Tray::supplied(vec![vec![1, 6, 6], vec![5]]);
    tray_du.offer_free("feat:protection:self_destruct:b".into(), Some("use".into()));
    self_destruct_post_melee(&statics, &mut st_du, 0, 2, seams, &mut tray_du, &mut shot_du);
    assert_eq!(first_save_and_ignore(&shot_du, "b"), (4, 1));
    assert_eq!(st_du.feats_used[2], [PROTECTION_FEAT], "Self-Destruct use spends once");
}
