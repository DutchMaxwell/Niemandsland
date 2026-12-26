//! Spells that give the ATTACKERS something (`beneficiary: "attackers"`: the record lies on the picked enemy). Every rule such a
//! spell row names has a reader on the attackers' side, or is named here with the seam that reads it.
use super::*;
use crate::acts::CURRENT_RULES_EPOCH;
use crate::mods::LiveMod;

/// Read outside `ctx_live_vs`: the Quick Shot door (`sim.rs`), the charge verdict (`charge_vs`) and the volley's Indirect mark.
const READ_ELSEWHERE: [&str; 3] = ["Quick Shot", "Rapid Charge", "Indirect"];
/// Not read yet, on purpose: only a Regiments book prints it.
const NOT_YET: [&str; 1] = ["Indirect when Shooting"];

/// Every `(grants_rule, scope)` the shipped spell rows hand to the attackers.
fn attacker_grants() -> std::collections::BTreeSet<(String, String)> {
    let mut out = std::collections::BTreeSet::new();
    for system in ["gf", "gff", "aof", "aofr", "aofs"] {
        let path = format!("{}/../../assets/solo/spells_mechanics_{system}.json", env!("CARGO_MANIFEST_DIR"));
        let doc: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(path).expect("the spell rows")).expect("json");
        for faction in doc["factions"].as_object().expect("factions").values() {
            for effect in faction["spells"].as_array().expect("spells").iter().map(|s| &s["effect"]) {
                if effect["beneficiary"] == "attackers" {
                    if let Some(rule) = effect["grants_rule"].as_str() {
                        out.insert((rule.to_string(), effect["scope"].as_str().unwrap_or("").to_string()));
                    }
                }
            }
        }
    }
    out
}

/// A spell record lying on the picked enemy, for whoever attacks it.
fn on_the_enemy(rule: &str, scope: &str, range_in: i64) -> LiveMod {
    LiveMod {
        hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0, range_in: range_in as _,
        grants_rule: rule.into(), scope: scope.into(), model: false, attackers: true, once: true, game: false, name: "spell".into(),
    }
}

#[test]
fn every_rule_a_spell_hands_to_the_attackers_has_a_reader() {
    let (st, statics) = buff_line();
    let read = |st: &State, melee: bool| format!("{:?}", ctx_live_vs(Ctx::default(), &statics, st, 0, 2, melee, CURRENT_RULES_EPOCH));
    let unread: Vec<String> = attacker_grants()
        .into_iter()
        // Unwieldy is the picked unit's own handicap, not the attackers' gain: its row is tested apart.
        .filter(|(rule, _)| rule != "Unwieldy" && !READ_ELSEWHERE.contains(&rule.as_str()) && !NOT_YET.contains(&rule.as_str()))
        .filter(|(rule, scope)| {
            let mut marked = st.clone();
            marked.buffs[2].push(on_the_enemy(rule, scope, 0));
            [false, true].iter().all(|&melee| read(&marked, melee) == read(&st, melee))
        })
        .map(|(rule, scope)| format!("{rule} [{scope}]"))
        .collect();
    assert!(unread.is_empty(), "granted to the attackers and read by nothing: {unread:?}");
}

/// Clearview Leaves, Eternal Guidance, Cyberspace Vision: +6" for whoever shoots the picked unit, nothing for the picked unit.
#[test]
fn a_range_spell_on_the_enemy_lengthens_the_shot_at_it_not_its_own() {
    let (mut st, mut statics) = buff_line();
    statics[2].shoot = vec![gun("Rifle", 1, 24)];
    st.positions[2] = (0..3).map(|i| [(28.0 + f64::from(i) * 0.02) * IN2M, 0.0, 0.0]).collect();
    st.positions[1] = vec![[-2.0 * IN2M, 5.0 * IN2M, 0.0]];
    let said = std::cell::RefCell::new(Vec::new());
    let fires = |st: &State, unit: &str, at: &str| {
        let mut action = buff_action(Some(at));
        action.unit = unit.into();
        let seams = Seams { sighting: true, rules_epoch: CURRENT_RULES_EPOCH, ..Default::default() };
        let (terrain, mut tray) = (crate::terrain::Terrain::default(), Tray::seeded(11));
        let shot = resolve_stochastic_tray_on_board(&statics, st, &action, &terrain, seams, &mut crate::rng::GodotRng::new(0), &mut tray);
        let shot = shot.expect("the volley resolves").1;
        *said.borrow_mut() = shot.log;
        shot.rolls.iter().any(|r| r.kind == "attack")
    };
    assert_eq!((fires(&st, "a", "b"), fires(&st, "b", "a")), (false, false), "28\" is past both 24\" rifles without a spell");
    st.buffs[2].push(on_the_enemy("", "shooting", 6));
    assert_eq!((fires(&st, "a", "b"), fires(&st, "b", "a")), (true, false), "(the attacker reaches the marked unit, the marked unit gains nothing)");
    fires(&st, "a", "b");
    let log = said.borrow().join("\n");
    assert!(log.contains("spell: ") && log.contains("+6\" reach on"), "the applied spell names itself: {log}");
    assert!(!log.contains("Increased Shooting Range Mark"), "no line of a rule nobody has: {log}");
    // With the mark on the same unit, 34" needs both, and each line carries its own inches.
    st.buffs[2].push(on_the_enemy(crate::mods::RANGE_MARK_GRANT, "shooting", 0));
    st.positions[2] = (0..3).map(|i| [(34.0 + f64::from(i) * 0.02) * IN2M, 0.0, 0.0]).collect();
    assert!(fires(&st, "a", "b"), "24 + 6 + 6 reaches 34\"");
    let log = said.borrow().join("\n");
    assert!(log.contains("Increased Shooting Range Mark: ") && log.contains("spell: "), "both name themselves: {log}");
    assert!(!log.contains("+12\""), "neither line carries the other's inches: {log}");
}

/// Crack Spirits and the like: the picked enemy itself is Unwieldy, so it strikes last when it charges.
#[test]
fn an_unwieldy_spell_sits_on_the_picked_unit_itself() {
    let (st, statics) = buff_line();
    let row: crate::io::PlainBuff = serde_json::from_str(
        r#"{"spell": "Crack Spirits", "grants_rule": "Unwieldy", "scope": "melee", "beneficiary": "attackers", "duration": "once"}"#,
    ).expect("a table record");
    for (epoch, last) in [(CURRENT_RULES_EPOCH, true), (CURRENT_RULES_EPOCH - 1, false)] {
        let mut marked = st.clone();
        marked.buffs[2].push(row.to_live_mod(epoch));
        let seams = Seams { rules_epoch: epoch, ..Seams::default() };
        assert_eq!(charger_strikes_last(&statics, &marked, 2, seams), last, "the picked unit strikes last from 199");
        assert!(!charger_strikes_last(&statics, &marked, 0, seams), "its attacker does not");
        // Being charged leaves it waiting: it applies when its bearer charges.
        spend_def_wounded(&statics, &mut marked, 2, Blow { melee: false, wounded: true, ..Default::default() }, epoch);
        assert_eq!(charger_strikes_last(&statics, &marked, 2, seams), last);
    }
}

/// The table spends the same way: the picked unit's own shot keeps its range record, the volley at it spends it.
#[test]
fn the_table_spends_a_range_record_with_the_volley_at_its_unit() {
    let row = crate::mods::TableMod {
        range_in: 6, attackers: true, duration: "once".into(), spell: "Eternal Guidance".into(), ..Default::default()
    };
    let spent = |roles: &[&str], melee: bool, epoch: u32| {
        let roles: Vec<String> = roles.iter().map(|r| r.to_string()).collect();
        crate::mods::spend_once_ids(std::slice::from_ref(&row), &roles, melee, "", false, &[], epoch)
    };
    let (own, attacked) = (["attacker_own", "grant", "range"], ["vs_target", "defense", "grant", "grant_vs"]);
    assert_eq!(spent(&own, false, CURRENT_RULES_EPOCH), Vec::<usize>::new(), "its own shot keeps it");
    assert_eq!(spent(&attacked, false, CURRENT_RULES_EPOCH), vec![0], "the volley at it spends it");
    assert_eq!(spent(&attacked, true, CURRENT_RULES_EPOCH), Vec::<usize>::new(), "a melee does not");
    assert_eq!(spent(&own, false, CURRENT_RULES_EPOCH - 1), vec![0], "below 199 as recorded");
    assert_eq!(spent(&attacked, false, CURRENT_RULES_EPOCH - 1), Vec::<usize>::new());
}

/// Magical Surge: the spell's Bane on a friendly unit, in melee only.
#[test]
fn a_melee_bane_spell_on_a_friendly_unit_arms_its_melee() {
    let (mut st, statics) = buff_line();
    let mut surge = on_the_enemy("Bane", "melee", 0);
    surge.attackers = false;
    st.buffs[0].push(surge);
    let armed = |melee, epoch| ctx_live(Ctx::default(), &statics, &st, 0, melee, epoch).bane_spell_grant;
    assert!(armed(true, CURRENT_RULES_EPOCH), "its strikes get Bane");
    assert!(!armed(false, CURRENT_RULES_EPOCH), "its shots do not");
    assert!(!armed(true, CURRENT_RULES_EPOCH - 1), "below 199 as recorded");
    let attacking = ctx_live_vs(Ctx::default(), &statics, &st, 0, 2, true, CURRENT_RULES_EPOCH);
    assert!(attacking.bane_spell_grant, "the target-side read keeps it");
}

/// A lent Shred arrives twice: as the live record and as "Shred (spell)" on the rule list the weapon stamp reads. It adds
/// its one wound per unmodified 1 once, at any distance.
#[test]
fn a_lent_shred_adds_its_wound_once() {
    let wounds = |rule: bool, record: bool, dist: f64| {
        let (mut st, mut statics) = buff_line();
        statics[0].shoot = vec![ShootProfile { shred: rule, ..gun("Rifle", 60, 24) }];
        st.positions[2] = (0..3).map(|i| [(dist + f64::from(i) * 0.02) * IN2M, 0.0, 0.0]).collect();
        st.positions[1] = vec![[-2.0 * IN2M, 5.0 * IN2M, 0.0]];
        st.wounds[2] = vec![100; 3]; // room to count every wound
        if record {
            let mut lent = on_the_enemy("Shred", "", 0);
            lent.attackers = false;
            st.buffs[0].push(lent);
        }
        let seams = Seams { sighting: true, rules_epoch: CURRENT_RULES_EPOCH, ..Default::default() };
        let (terrain, mut tray) = (crate::terrain::Terrain::default(), Tray::seeded(5));
        let shot = resolve_stochastic_tray_on_board(
            &statics, &st, &buff_action(Some("b")), &terrain, seams, &mut crate::rng::GodotRng::new(0), &mut tray);
        100 * 3 - shot.expect("the volley resolves").0.wounds[2].iter().sum::<i64>()
    };
    for dist in [6.0, 12.0] {
        let (plain, both) = (wounds(false, false, dist), wounds(true, true, dist));
        assert_ne!(plain, both, "the rule adds wounds at {dist}\"");
        assert_eq!(wounds(true, false, dist), both, "rule and record together count once at {dist}\"");
        assert_eq!(wounds(false, true, dist), both, "the record alone counts the same at {dist}\"");
    }
}

/// A strafe attacks as if shooting, so it spends what a volley spends: the next attack finds the spell gone.
#[test]
fn a_strafe_spends_the_spell_it_used_like_a_volley() {
    let (mut st, mut statics) = super::strafing::strafe_line();
    (st.wounds[1], statics[1].wounds_max) = (vec![100], vec![100]);
    st.buffs[1].push(on_the_enemy("Bane", "", 0));
    let left = |epoch| {
        let seams = Seams { rules_epoch: epoch, ..Seams::default() };
        let (terrain, mut rng, mut tray) = (crate::terrain::Terrain::default(), crate::rng::GodotRng::new(0), Tray::seeded(1));
        let (next, shot) = resolve_stochastic_tray_on_board(&statics, &st, &advance_to(12.0), &terrain, seams, &mut rng, &mut tray).unwrap();
        assert!(shot.rolls.iter().any(|r| r.owner == "Strafer"), "the strafe fired");
        (next.buffs[1].len(), ctx_live_vs(Ctx::default(), &statics, &next, 0, 1, false, epoch).bane_spell_grant)
    };
    assert_eq!(left(CURRENT_RULES_EPOCH), (0, false), "spent by the strafe, the next shooter finds nothing");
    assert_eq!(left(CURRENT_RULES_EPOCH - 1).0, 1, "below 199 the strafe spends the Bane Mark only");
}

/// The target's own book naming the rule does not keep the attackers' record on it: the lent rules of a unit are its own.
#[test]
fn an_attackers_record_is_spent_though_the_targets_book_names_the_rule() {
    use crate::lent::{LentUse, Part};
    let (mut st, mut statics) = buff_line();
    let bane = LentUse { part: Part::Attack, melee: None, charge: false, over_in: 0.0, unmoved: false, still: false, terrain: false, tough: 0, to_hit: false,
        moves: [false; 3], inches: [0.0; 3], start: false, slow: false, die: "" };
    statics[2].lent_uses = Some(Rc::new([("Bane".to_string(), bane)].into()));
    st.buffs[2].push(on_the_enemy("Bane", "", 0));
    let mut action = buff_action(Some("b"));
    action.unit = "a".into();
    let seams = Seams { rules_epoch: CURRENT_RULES_EPOCH, ..Seams::default() };
    let (terrain, mut rng, mut tray) = (crate::terrain::Terrain::default(), crate::rng::GodotRng::new(0), Tray::seeded(11));
    let (next, shot) = resolve_stochastic_tray_on_board(&statics, &st, &action, &terrain, seams, &mut rng, &mut tray).unwrap();
    assert!(shot.rolls.iter().any(|r| r.kind == "attack"), "the volley fired");
    assert!(next.buffs[2].is_empty(), "spent with the volley at it");
}

/// The +6" on an unseen target counts for the Indirect gate and for "has a target", from a spell as from the mark.
#[test]
fn range_on_the_target_counts_where_an_unseen_target_is_gated() {
    let (mut st, mut statics) = buff_line();
    statics[0].shoot = vec![ShootProfile { indirect: true, ..gun("Mortar", 1, 24) }];
    st.positions[2] = (0..3).map(|i| [(28.0 + f64::from(i) * 0.02) * IN2M, 0.0, 0.0]).collect();
    st.alive[3] = 0;
    let gates = |st: &State, epoch| {
        let seams = Seams { rules_epoch: epoch, ..Seams::default() };
        (indirect_waives_gate(&statics, st, 0, 2, false, seams), has_shoot_target(&statics, st, 0, seams, None))
    };
    assert_eq!(gates(&st, CURRENT_RULES_EPOCH), (false, false), "28\" is past the 24\" mortar");
    for record in [on_the_enemy("", "shooting", 6), on_the_enemy(crate::mods::RANGE_MARK_GRANT, "shooting", 0)] {
        let mut lit = st.clone();
        lit.buffs[2].push(record);
        assert_eq!(gates(&lit, CURRENT_RULES_EPOCH), (true, true), "24 + 6 reaches it");
        assert_eq!(gates(&lit, CURRENT_RULES_EPOCH - 1), (false, false), "below 199 as recorded");
    }
}
