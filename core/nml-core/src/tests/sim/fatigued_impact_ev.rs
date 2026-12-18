//! GF/AoF Core Rules v3.6.1 (Impact): a Fatigued charger rolls no Impact or Heavy Impact dice.
//! `EPOCH_161_FATIGUED_IMPACT_EV` (161) gates this fix in the EV paths (`resolve_with` with
//! `dice = None` and `melee_threat_at_epoch`), keeping shipped epochs (145 and below) byte-identical.

use super::*;
use crate::acts::{EPOCH_145_GROWTH_BALANCES, EPOCH_161_FATIGUED_IMPACT_EV};
use crate::state::Weapon;
use crate::Registries;

fn unit_profile(name: &str, quality: i64, models: i64, specials: &[&str], weapons: Vec<Weapon>) -> Profile {
    Profile {
        cost: 0,
        unit_id: name.into(),
        name: name.into(),
        quality,
        defense: 4,
        tough: 1,
        wounds_max: vec![1; models as usize],
        model_count: models,
        weapons,
        special_rules: specials.iter().map(|s| (*s).to_string()).collect(),
        command_picks: Vec::new(),
        aura_picks: Default::default(),
        caster_value: 0,
        base_radius: 0.0,
        base_shape: String::new(),
        base_w_mm: 0.0,
        base_d_mm: 0.0,
        game_system: "gf".into(),
        faction_folder: "robot_legions".into(),
        item_grants: vec![],
        attached_hero_rules: vec![],
        move_bands: MoveBands::default(),
    }
}

/// 3-model Q4+ 4A charger carrying `impact_rule` vs a 6-model Q2+ D4+ weaponless defender placed
/// 4" away (base-edge gap 2"). Q2+ and 6 models prevent expected melee morale from wiping the
/// defender so `resolve_with` exposes the exact EV wound total via `(6 - alive) + wound_frac`.
fn fixture(epoch: u32, impact_rule: &str, fatigued: bool) -> (Vec<UnitStatic>, State) {
    let mut reg = Registries::new(&repo_root());
    let att_prof = unit_profile(
        "Charger",
        4,
        3,
        &[impact_rule],
        vec![Weapon { name: "Claws".into(), range: 0.0, attacks: 4, count: 1, ap: 0, rules: vec![] }],
    );
    let def_prof = unit_profile("Defender", 2, 6, &[], vec![]);
    let statics = vec![
        UnitStatic::build_for(&mut reg, &att_prof, epoch),
        UnitStatic::build_for(&mut reg, &def_prof, epoch),
    ];
    let mut st = four_unit_line();
    st.roster = Rc::new(Roster {
        keys: vec!["a".into(), "b".into()],
        index: [("a".into(), 0), ("b".into(), 1)].into_iter().collect(),
        profile: vec![0, 1],
    });
    st.profiles = Rc::new(Profiles {
        list: vec![att_prof, def_prof],
        index: HashMap::new(),
    });
    st.player = vec![1, 2];
    st.alive = vec![3, 6];
    st.activated = vec![false, false];
    st.shaken = vec![false, false];
    st.fatigued = vec![fatigued, false];
    st.in_cover = vec![false, false];
    st.wound_frac = vec![0.0, 0.0];
    st.attached = Rc::new(vec![vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, None]);
    st.positions = vec![vec![[0.0, 0.0, 0.0]; 3], vec![[4.0 * IN2M, 0.0, 0.0]; 6]];
    st.wounds = vec![vec![1; 3], vec![1; 6]];
    st.radii = Rc::new(vec![vec![IN2M; 3], vec![IN2M; 6]]);
    st.bands = vec![Bands { advance: 6.0, rush: 12.0, charge: Some(12.0) }; 2];
    (statics, st)
}

fn close(got: f64, want: f64, label: &str) {
    assert!((got - want).abs() < 1e-9, "{label}: got {got}, want {want}");
}

fn ev_charge_wounds(epoch: u32, impact_rule: &str, fatigued: bool) -> (i64, f64) {
    let (statics, st) = fixture(epoch, impact_rule, fatigued);
    let action = Action {
        kind: CHARGE,
        unit: "a".into(),
        dest: Some([4.0 * IN2M, 0.0, 0.0]),
        shoot: None,
        charge: Some("b".into()),
        patient: false,
        split: None,
        traced: None,
        teleport: None,
    };
    let seams = Seams { rules_epoch: epoch, ..Seams::default() };
    let next = resolve_with(&statics, &st, &action, Cover::Recorded(None), seams, None, None, None, None)
        .expect("EV charge resolves");
    let landed = 6 - next.alive[1];
    (landed, landed as f64 + next.wound_frac[1])
}

#[test]
fn melee_threat_keeps_fatigued_impact_and_heavy_impact_at_epoch_145() {
    let (statics, st) = fixture(EPOCH_145_GROWTH_BALANCES, "Impact(2)", true);
    let plain = melee_threat_at_epoch(&statics, &st, 0, 1, EPOCH_145_GROWTH_BALANCES);
    close(plain, 1.0 / 3.0 + 2.5, "Impact(2) fatigued threat at 145");

    let (statics_h, st_h) = fixture(EPOCH_145_GROWTH_BALANCES, "Heavy Impact(1)", true);
    let heavy = melee_threat_at_epoch(&statics_h, &st_h, 0, 1, EPOCH_145_GROWTH_BALANCES);
    close(heavy, 1.0 / 3.0 + 5.0 / 3.0, "Heavy Impact(1) fatigued threat at 145");
}

#[test]
fn melee_threat_zeroes_fatigued_impact_and_heavy_impact_at_pending_epoch_161() {
    let (statics, st) = fixture(EPOCH_161_FATIGUED_IMPACT_EV, "Impact(2)", true);
    let plain = melee_threat_at_epoch(&statics, &st, 0, 1, EPOCH_161_FATIGUED_IMPACT_EV);
    close(plain, 1.0 / 3.0, "Impact(2) fatigued threat at 161");

    let (statics_h, st_h) = fixture(EPOCH_161_FATIGUED_IMPACT_EV, "Heavy Impact(1)", true);
    let heavy = melee_threat_at_epoch(&statics_h, &st_h, 0, 1, EPOCH_161_FATIGUED_IMPACT_EV);
    close(heavy, 1.0 / 3.0, "Heavy Impact(1) fatigued threat at 161");

    // Control: a fresh (non-Fatigued) charger keeps full Impact and Heavy Impact at 161.
    let (statics_f, st_f) = fixture(EPOCH_161_FATIGUED_IMPACT_EV, "Impact(2)", false);
    close(
        melee_threat_at_epoch(&statics_f, &st_f, 0, 1, EPOCH_161_FATIGUED_IMPACT_EV),
        1.0 + 2.5,
        "Impact(2) fresh threat at 161",
    );
    let (statics_fh, st_fh) = fixture(EPOCH_161_FATIGUED_IMPACT_EV, "Heavy Impact(1)", false);
    close(
        melee_threat_at_epoch(&statics_fh, &st_fh, 0, 1, EPOCH_161_FATIGUED_IMPACT_EV),
        1.0 + 5.0 / 3.0,
        "Heavy Impact(1) fresh threat at 161",
    );
}

#[test]
fn resolve_with_ev_charge_keeps_fatigued_impact_and_heavy_impact_at_epoch_145() {
    let (landed, total) = ev_charge_wounds(EPOCH_145_GROWTH_BALANCES, "Impact(2)", true);
    assert_eq!(landed, 2, "Impact(2) fatigued EV charge lands 2 whole wounds at 145");
    close(total, 1.0 / 3.0 + 2.5, "Impact(2) fatigued EV charge total at 145");

    let (landed_h, total_h) = ev_charge_wounds(EPOCH_145_GROWTH_BALANCES, "Heavy Impact(1)", true);
    assert_eq!(landed_h, 2, "Heavy Impact(1) fatigued EV charge lands 2 whole wounds at 145");
    close(total_h, 1.0 / 3.0 + 5.0 / 3.0, "Heavy Impact(1) fatigued EV charge total at 145");
}

#[test]
fn resolve_with_ev_charge_zeroes_fatigued_impact_and_heavy_impact_at_pending_epoch_161() {
    let (landed, total) = ev_charge_wounds(EPOCH_161_FATIGUED_IMPACT_EV, "Impact(2)", true);
    assert_eq!(landed, 0, "Impact(2) fatigued EV charge lands 0 whole wounds at 161");
    close(total, 1.0 / 3.0, "Impact(2) fatigued EV charge total at 161");

    let (landed_h, total_h) = ev_charge_wounds(EPOCH_161_FATIGUED_IMPACT_EV, "Heavy Impact(1)", true);
    assert_eq!(landed_h, 0, "Heavy Impact(1) fatigued EV charge lands 0 whole wounds at 161");
    close(total_h, 1.0 / 3.0, "Heavy Impact(1) fatigued EV charge total at 161");

    // Control: a fresh (non-Fatigued) charger still lands Impact wounds at 161.
    let (landed_f, total_f) = ev_charge_wounds(EPOCH_161_FATIGUED_IMPACT_EV, "Impact(2)", false);
    assert_eq!(landed_f, 3, "Impact(2) fresh EV charge lands 3 whole wounds at 161");
    close(total_f, 1.0 + 2.5, "Impact(2) fresh EV charge total at 161");
}

#[test]
fn fatigued_impact_ev_is_live_from_epoch_161_and_kept_at_160() {
    let live = crate::acts::CURRENT_RULES_EPOCH;
    let (s160, st160) = fixture(EPOCH_161_FATIGUED_IMPACT_EV - 1, "Impact(2)", true);
    let (s161, st161) = fixture(EPOCH_161_FATIGUED_IMPACT_EV, "Impact(2)", true);
    let (slive, stlive) = fixture(live, "Impact(2)", true);
    assert!((melee_threat_at_epoch(&s160, &st160, 0, 1, EPOCH_161_FATIGUED_IMPACT_EV - 1) - (1.0 / 3.0 + 2.5)).abs() < 1e-9,
        "160 keeps fatigued Impact EV");
    assert!((melee_threat_at_epoch(&s161, &st161, 0, 1, EPOCH_161_FATIGUED_IMPACT_EV) - 1.0 / 3.0).abs() < 1e-9,
        "161 zeroes fatigued Impact EV");
    assert!((melee_threat_at_epoch(&slive, &stlive, 0, 1, live) - 1.0 / 3.0).abs() < 1e-9,
        "live epoch must zero fatigued Impact EV");
}
