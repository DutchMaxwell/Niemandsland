//! `EPOCH_199_MARK_GRANTS`: an Enhanced "it always gets either AP(+1) or +1 to hit" pick made at the unit's own
//! activation stays for its strike-back this round; without one the strike-back takes the better effect and says which.
use super::*;
use crate::acts::EPOCH_199_MARK_GRANTS as NOW;
use crate::dice::Tray;
use crate::read_act_header;
use crate::rules::Registries;

/// The army books' Enhanced forms with that sentence: (system, faction, base, Enhanced form).
const PICKS: [(&str, &str, &str, &str); 5] = [
    ("gf", "watch_brothers", "Watchborn", "Enhanced Watchborn"),
    ("aof", "duchies_of_vinci", "Vinci Tech", "Enhanced Vinci Tech"),
    ("aofs", "duchies_of_vinci", "Vinci Tech", "Enhanced Vinci Tech"),
    ("aofs", "trade_federations", "Exotic Gear", "Enhanced Exotic Gear"),
    ("gff", "watch_brothers", "Versatile Warrior", "Enhanced Versatile Warrior"),
];

fn unit(id: &str, sys: &str, fac: &str, rules: &str, attacks: i64, epoch: u32) -> UnitStatic {
    let profile = format!(r#""{id}":{{"unit_id":"{id}","name":"{id}","quality":4,"defense":4,"tough":1,"wounds_max":[40],
      "model_count":1,"caster_value":0,"base_radius":0.0254,"game_system":"{sys}","faction_folder":"{fac}",
      "special_rules":[{rules}],"item_grants":[],"attached_hero_rules":[],"move_bands":{{"advance":6.0,"rush":12.0}},
      "weapons":[{{"name":"Blade","range":0,"attacks":{attacks},"count":1,"ap":0,"rules":[]}}]}}"#);
    let header = read_act_header(&format!(r#"{{"kind":"header","knobs":{{}},"profiles":{{{profile}}}}}"#)).expect("header");
    let mut reg = Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    UnitStatic::build_for(&mut reg, header.profiles.get(id).expect(id), epoch)
}

/// Walkers charge Carriers; `stored` = the pick Carriers made earlier this round (0 none, 1 hit, 2 AP). The
/// strike-back's (to-hit, Defense) targets and its pick lines.
fn struck_back((sys, fac): (&str, &str), rules: &str, stored: i64, epoch: u32) -> ((i64, i64), Vec<String>) {
    let (mut st, mut statics) = buff_line();
    statics[0] = UnitStatic { model_count: 1, wounds_max: vec![40], ..unit("Walkers", sys, fac, "", 1, epoch) };
    statics[2] = UnitStatic { model_count: 1, wounds_max: vec![40], ..unit("Carriers", sys, fac, rules, 12, epoch) };
    (st.alive[0], st.alive[2]) = (1, 1);
    st.positions[0] = vec![[0.0, 0.0, 0.0]];
    st.positions[2] = vec![[2.5 * IN2M, 0.0, 0.0]];
    st.radii = Rc::new(vec![vec![IN2M], vec![IN2M], vec![IN2M], vec![]]);
    (st.wounds[0], st.wounds[2]) = (vec![40], vec![40]);
    if stored > 0 {
        (st.versatile_pick_round[2], st.versatile_pick_mode[2]) = (st.round, stored);
    }
    let charge = Action { kind: CHARGE, unit: "a".into(), dest: None, shoot: None, charge: Some("b".into()), patient: false,
        split: None, traced: None, teleport: None };
    let seams = Seams { rules_epoch: epoch, ..Seams::default() };
    let (_, shot) = resolve_stochastic_tray_on_board(&statics, &st, &charge, &crate::terrain::Terrain::default(), seams,
        &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(3)).unwrap();
    let first = |kind: &str, owner: &str| shot.rolls.iter().find(|r| r.kind == kind && r.owner == owner).expect("strike-back dice").target;
    let targets = (first("attack", "Carriers"), first("defense", "Walkers"));
    (targets, shot.log.into_iter().filter(|l| l.contains("Carriers strikes back with")).collect())
}

#[test]
fn an_enhanced_pick_form_holds_on_a_strike_back_from_199() {
    for (sys, fac, base, enhanced) in PICKS {
        let rules = format!(r#""{base}","{enhanced}""#);
        let (targets, lines) = struck_back((sys, fac), &rules, 0, NOW);
        assert_eq!(lines.len(), 1, "{sys} {enhanced}: said once: {lines:?}");
        assert!(targets == (3, 4) || targets == (4, 5), "{sys} {enhanced}: exactly one of the two, got {targets:?}");
        let (targets, lines) = struck_back((sys, fac), &rules, 0, NOW - 1);
        assert_eq!((targets, lines.len()), ((4, 4), 0), "{sys} {enhanced}: 198 replays");
    }
    // Versatile Expert is picked "when this unit is activated": nothing on a strike-back.
    let (targets, lines) = struck_back(("gf", "watch_brothers"), r#""Versatile Expert""#, 2, NOW);
    assert_eq!((targets, lines.len()), ((4, 4), 0), "Versatile Expert: {lines:?}");
}

#[test]
fn a_pick_made_at_the_own_activation_stays_for_the_strike_back() {
    let rules = r#""Watchborn","Enhanced Watchborn""#;
    for (stored, want, mode) in [(1, (3, 4), "with +1 to hit"), (2, (4, 5), "with AP(+1)")] {
        let (targets, lines) = struck_back(("gf", "watch_brothers"), rules, stored, NOW);
        assert_eq!(targets, want, "stored {stored}: {lines:?}");
        assert!(lines.len() == 1 && lines[0].ends_with(mode), "stored {stored}: {lines:?}");
    }
}
