use super::super::*;
use std::rc::Rc;

const QUICK_MORTAR: &str = r#"{"kind":"header","knobs":{},"profiles":{
  "carrier":{"unit_id":"carrier","name":"Carrier","quality":4,
    "defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,
    "base_radius":0.016,"game_system":"SYSTEM","faction_folder":"FACTION",
    "special_rules":["Quick Throw"],"item_grants":[],
    "attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},
    "weapons":[{"name":"Mortar","range":24,"attacks":1,"count":1,"ap":0,
      "rules":["Indirect"]}]}}}"#;

fn quick_mortar(system: &str, faction: &str, epoch: u32) -> Vec<ShootProfile> {
    let header = QUICK_MORTAR.replace("SYSTEM", system).replace("FACTION", faction);
    let parsed = crate::acts::read_act_header(&header).expect("header parses");
    let mut reg = crate::rules::Registries::new(&repo_root());
    let p = parsed.profiles.get("carrier").expect("carrier");
    UnitStatic::build_for(&mut reg, p, epoch).shoot
}

fn quick_line(system: &str, faction: &str, kind: i64, in_sight: bool, indirect: bool, epoch: u32) -> (Vec<String>, Vec<String>) {
    let (mut st, mut statics) = buff_line();
    st.player = vec![1, 1, 0, 0];
    st.profiles = Rc::new(Profiles { list: vec![st.profiles.list[0].clone(); 4], index: HashMap::new() });
    st.positions[0] = vec![[0.0, 0.0, 0.0]];
    st.wounds[0] = vec![1];
    st.alive[0] = 1;
    Rc::make_mut(&mut st.radii)[0] = vec![IN2M];
    (statics[0].name, statics[2].name) = ("Att".into(), "Def".into());
    statics[0].model_count = 1;
    statics[0].wounds_max = vec![1];
    statics[0].ctx.rules_epoch = epoch;
    statics[0].shoot = quick_mortar(system, faction, epoch);
    if !indirect {
        statics[0].shoot[0].indirect = false;
    }
    if !in_sight {
        let mut dark = vec![true; 16];
        dark[2] = false;
        st.los_pairs = Some(Rc::new(dark));
    }
    let mut act = buff_action(Some("b"));
    act.kind = kind;
    if kind == ADVANCE {
        act.dest = Some([-IN2M, 0.0, 0.0]);
    }
    let seams = Seams { sighting: true, moved_shoot: true, rules_epoch: epoch, tray_exact: true, ..Default::default() };
    let mut tray = Tray::supplied(vec![vec![1]]);
    let (_, shot) = resolve_stochastic_tray_on_board(&statics, &st, &act, &Terrain::absent(), seams, &mut GodotRng::new(0), &mut tray).unwrap();
    (tray.all_lines().into_iter().map(|l| l.text).collect(), shot.log)
}

fn assert_quick_line(system: &str, faction: &str) {
    let (lines, log) = quick_line(system, faction, ADVANCE, false, true, crate::acts::CURRENT_RULES_EPOCH);
    let want = "Quick Throw: Att fires at Def out of sight without holding";
    assert_eq!(lines.iter().filter(|l| *l == want).count(), 1, "{lines:?}");
    let said = lines.iter().position(|l| l == want).unwrap_or_else(|| panic!("no Quick Throw line: {lines:?}"));
    let announce = lines.iter().position(|l| l == "Att fires at Def").unwrap_or_else(|| panic!("no announce: {lines:?}"));
    assert!(said < announce, "the Quick Throw line stands before the announce: {lines:?}");
    assert_eq!(log.iter().filter(|l| *l == want).count(), 1, "{log:?}");
}

#[test]
fn quick_throw_names_itself_for_gff_ratmen_clans() {
    assert_quick_line("gff", "ratmen_clans");
}

#[test]
fn quick_throw_names_itself_for_aofs_ratmen() {
    assert_quick_line("aofs", "ratmen");
}

#[test]
fn quick_throw_stays_silent_in_sight_holding_and_without_indirect() {
    let want = "Quick Throw: Att fires at Def out of sight without holding";
    for (kind, in_sight, indirect, label) in [
        (ADVANCE, true, true, "target in sight"),
        (HOLD, false, true, "unit held"),
        (ADVANCE, true, false, "weapon without Indirect"),
    ] {
        let (lines, log) = quick_line("gff", "ratmen_clans", kind, in_sight, indirect, crate::acts::CURRENT_RULES_EPOCH);
        assert!(lines.iter().any(|l| l == "Att fires at Def"), "{label}: the control shot fires: {lines:?}");
        assert!(!lines.iter().any(|l| l == want), "{label}: no Quick Throw line: {lines:?}");
        assert!(!log.iter().any(|l| l == want), "{label}: no recorded Quick Throw line: {log:?}");
    }
}

/// A game recorded below epoch 199 fires the same shot and replays with the log it was recorded with, without this line; the
/// table's battle log has it at every epoch.
#[test]
fn quick_throw_is_not_added_to_a_record_below_199() {
    let want = "Quick Throw: Att fires at Def out of sight without holding";
    for (system, faction) in [("gff", "ratmen_clans"), ("aofs", "ratmen")] {
        for epoch in [181, crate::acts::EPOCH_199_MARK_GRANTS - 1] {
            let (lines, log) = quick_line(system, faction, ADVANCE, false, true, epoch);
            assert_eq!(lines.iter().filter(|l| *l == want).count(), 1, "{system} {epoch}: {lines:?}");
            assert!(!log.iter().any(|l| l == want), "{system} {epoch}: {log:?}");
        }
    }
}
