//! Skirmish catalogue census instrument (ignored; NML_DEAD_RES_IN=<dead_profile_census.tsv> NML_DEAD_RES_OUT=<tsv>): every
//! row resolved through `step_activation` in four scenes - the carrier shoots, is shot, charges, is charged - with its unit
//! statics built by `UnitStatic::build_for` on the REAL catalogues, against an unknown twin name, in the skirmish book and
//! its gf / aof sibling. Every roll is answered by a fixed face pattern, every choice by its first option. dead = some
//! scene differs in the sibling, none in the skirmish book; alive = both differ; unmeasured = neither.
use super::*;
use crate::rules::Registries;
use crate::state::Profile;
use crate::unit::UnitStatic;
use std::rc::Rc;

thread_local! {
    static REG: std::cell::RefCell<Registries> = std::cell::RefCell::new(Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR"))));
}

/// `UnitStatic::build_for` on the shared catalogues (`build_for` stamps the record epoch into the registry itself).
fn build(p: &Profile, e: u32) -> UnitStatic {
    REG.with(|r| UnitStatic::build_for(&mut r.borrow_mut(), p, e))
}

fn profile(system: &str, faction: &str, key: &str, rule: Option<(&str, bool)>) -> Profile {
    let on_weapon = rule.filter(|r| !r.1).map(|r| r.0);
    let w = |n: &str, range: i64| serde_json::json!({"name": n, "range": range, "attacks": 3, "count": 1,
        "rules": on_weapon.map(|r| vec![r]).unwrap_or_default()});
    let mut p: Profile = serde_json::from_value(serde_json::json!({"unit_id": key, "name": key, "quality": 4, "defense": 4,
        "tough": 3, "wounds_max": [3, 3], "model_count": 2, "weapons": [w("Rifle", 24), w("Blade", 0)]})).unwrap();
    (p.game_system, p.faction_folder) = (system.into(), faction.into());
    p.special_rules = rule.filter(|r| r.1).map(|r| vec![r.0.to_string()]).unwrap_or_default();
    p
}

/// One scene's resolution text with the rule's name masked.
/// `book` = (game system, faction folder).
fn resolve_at(e: u32, book: (&str, &str), rule: &str, on_unit: bool, carrier: &str, kind: i64, offset: usize) -> String {
    let (system, faction) = book;
    let (mut st, _) = crate::sim::tests::volley_landings::volley_line();
    // Nearly in base contact (1" bases): the hand-built profile carries no move bands, so the charge must connect without a move.
    st.positions[2] = vec![[2.2 * crate::IN2M, 0.0, 0.0], [2.2 * crate::IN2M, 0.0, 2.5 * crate::IN2M]];
    let keys = ["a", "ah", "b", "bh"];
    let profiles: Vec<Profile> = keys.iter().map(|k| profile(system, faction, k, (*k == carrier).then_some((rule, on_unit)))).collect();
    let statics: Vec<UnitStatic> = profiles.iter().map(|p| build(p, e)).collect();
    st.profiles = Rc::new(crate::state::Profiles { list: profiles, index: Default::default() });
    let seams = Seams { rules_epoch: e, tray_exact: true, ..Seams::default() };
    let (shoot, charge) = if kind == CHARGE { (None, Some("b".to_string())) } else { (Some("b".to_string()), None) };
    let mut t = vec![Input::Begin, Input::Intent { kind, shoot, split: None, charge, no_step: false, no_defender_step: false, teleport: None }];
    let mut n = offset;
    let out = loop {
        if t.len() > 200 { break "LOOP".to_string(); }
        match step_activation(&statics, &st, "a", &Terrain::default(), seams, &t, true) {
            ActStep::NeedRoll { faces, .. } => {
                t.push(Input::Faces((0..faces).map(|i| ((i + n) % 6 + 1) as u8).collect()));
                n += 1;
            }
            ActStep::NeedChoice { id, options, .. } => t.push(Input::Choice { id, option: options.first().cloned().unwrap_or_default() }),
            // Explicit fields only: `State`'s Debug carries HashMaps (the roster index) whose order changes per run.
            ActStep::Done { state, lines, .. } => break format!("{lines:?}|{:?}|{:?}|{:?}|{:?}|{:?}", state.alive, state.wounds,
                state.positions, state.shaken, state.fatigued),
            ActStep::Refused { reason, .. } => break format!("refused {reason}"),
            ActStep::Cancelled { lines } => break format!("cancelled {lines:?}"),
            ActStep::Open => break "open".to_string(),
        }
    };
    out.replace(rule, "@RULE@")
}

fn resolve(system: &str, faction: &str, rule: &str, on_unit: bool, carrier: &str, kind: i64, offset: usize) -> String {
    resolve_at(crate::acts::CURRENT_RULES_EPOCH, (system, faction), rule, on_unit, carrier, kind, offset)
}

fn differs(system: &str, faction: &str, rule: &str, on_unit: bool) -> bool {
    let twin = rule.replacen(|c: char| c.is_alphabetic(), "Q", 1).replace(' ', "_") + "zzunknown";
    // Three face offsets: one fixed pattern can land every die where a +/-1 changes nothing.
    [("a", HOLD), ("b", HOLD), ("a", CHARGE), ("b", CHARGE)].iter().any(|&(c, k)| (0..3).any(|o| {
        resolve(system, faction, rule, on_unit, c, k, o * 2) != resolve(system, faction, &twin, on_unit, c, k, o * 2).replace(&twin, "@RULE@")
    }))
}

#[test]
#[ignore]
fn skirmish_dead_resolution() {
    let (Ok(src), Ok(out)) = (std::env::var("NML_DEAD_RES_IN"), std::env::var("NML_DEAD_RES_OUT")) else { return };
    let mut tsv = String::from("system\trule\tfaction\tplace\tprofile\tresolution\n");
    for row in std::fs::read_to_string(src).unwrap().lines().skip(1) {
        let c: Vec<&str> = row.split('\t').collect();
        let (sys, rule, fac, place, prof) = (c[0], c[1], c[2], c[3], c[4]);
        if prof == "alive" { continue; }
        let on_unit = place == "unit";
        let sib = if sys == "gff" { "gf" } else { "aof" };
        let ch = |s: &str| differs(s, fac, rule, on_unit) || differs(s, fac, &format!("{rule}(2)"), on_unit);
        let v = match (ch(sib), ch(sys)) { (true, false) => "dead", (true, true) => "alive", (false, true) => "skirmish-only", _ => "unmeasured" };
        tsv.push_str(&format!("{sys}\t{rule}\t{fac}\t{place}\t{prof}\t{v}\n"));
    }
    std::fs::write(out, tsv).unwrap();
}


/// The rule's effect at epoch `e` (rule vs its unknown twin): the built unit (profile) and the four resolution scenes, per
/// placement (unit-borne, weapon-borne) and rating form. `UnitStatic`'s Debug is compared with the name masked.
fn effect_at(e: u32, system: &str, faction: &str, rule: &str, weapon_too: bool) -> Vec<bool> {
    let twin = |r: &str| r.replacen(|c: char| c.is_alphabetic(), "Q", 1).replace(' ', "_") + "zzunknown";
    let mut out = Vec::new();
    for r in [rule.to_string(), format!("{rule}(2)")] {
        for on_unit in [true, false].into_iter().filter(|&u| u || weapon_too) {
            let built = |n: &str| format!("{:?}", build(&profile(system, faction, "a", Some((n, on_unit))), e)).replace(n, "@RULE@");
            out.push(built(&r) != built(&twin(&r)));
            for (c, k) in [("a", HOLD), ("b", HOLD), ("a", CHARGE), ("b", CHARGE)] {
                out.push((0..3).any(|o| resolve_at(e, (system, faction), &r, on_unit, c, k, o * 2)
                    != resolve_at(e, (system, faction), &twin(&r), on_unit, c, k, o * 2).replace(&twin(&r), "@RULE@")));
            }
        }
    }
    out
}

/// The skirmish catalogue batches (each row at its own `since_epoch`): for one row per primitive family of the batch
/// (`tools/rules_mechanics_skirmish_rows.json`), the skirmish unit at the batch epoch shows EXACTLY its sibling's effect -
/// built unit and resolution alike, so a rule that also has a by-name reader is not counted twice. Families whose sibling
/// shows no effect in these scenes are named on stderr (they need their own scene), not asserted.
/// RED: the rows removed from the skirmish maps -> every measured family differs from its sibling.
#[test]
fn every_batch_family_resolves_in_skirmish_as_in_its_sibling() {
    let root = format!("{}/../..", env!("CARGO_MANIFEST_DIR"));
    // [system, faction, rule, sibling, epoch, placement, sibling faction, (params overlay)] - the overlay is optional.
    let raw: Vec<Vec<serde_json::Value>> =
        serde_json::from_str(&std::fs::read_to_string(format!("{root}/tools/rules_mechanics_skirmish_rows.json")).unwrap()).unwrap();
    let txt = |v: &serde_json::Value| v.as_str().unwrap_or_default().to_string();
    // Rows whose overlay changes how the rule resolves (a threshold, a target count) differ from their sibling BY DESIGN -
    // they carry their own mechanic tests; the pick keys of an aura do not change a resolution and stay in.
    const RESOLUTION_KEYS: [&str; 2] = ["threshold", "max_targets"];
    let differs_by_design = |r: &Vec<serde_json::Value>| r.get(7).and_then(|o| o.as_object())
        .is_some_and(|o| o.keys().any(|k| RESOLUTION_KEYS.contains(&k.as_str())));
    let rows: Vec<(String, String, String, String, u32, String, String)> = raw.iter().filter(|r| !differs_by_design(r))
        .map(|r| (txt(&r[0]), txt(&r[1]), txt(&r[2]), txt(&r[3]), r[4].as_u64().unwrap_or(0) as u32, txt(&r[5]), txt(&r[6])))
        .collect();
    let mut reg = Registries::new(&root);
    let mut seen = std::collections::BTreeSet::new();
    let (mut measured, mut blind) = (Vec::new(), Vec::new());
    // Each row at its own epoch (a later batch starts later; below it the skirmish row is not in play).
    for (sys, fac, rule, sib, e, place, sib_fac) in rows {
        // The skirmish side under its 3.6 folder, the sibling under its own (a renamed book keeps the old folder there).
        let f = if fac == "common" { String::new() } else { fac.clone() };
        let sf = if fac == "common" || sib_fac == "common" { String::new() } else { sib_fac.clone() };
        let family = reg.rules_for(&sib).lookup(&sf, &rule).and_then(|en| en.primitive.clone()).unwrap_or_default();
        if !seen.insert((sys.clone(), family.clone())) { continue; }
        // Only the placements the 3.6.1 books use: a unit rule borne by a weapon is no game state.
        let w = place == "both";
        let (want, got) = (effect_at(e, &sib, &sf, &rule, w), effect_at(e, &sys, &f, &rule, w));
        if want.iter().any(|&b| b) {
            assert_eq!(got, want, "{sys} {family} ({rule}, {fac}): the skirmish unit must resolve as its {sib} sibling");
            measured.push(format!("{sys}:{family}"));
        } else {
            blind.push(format!("{sys}:{family}"));
        }
    }
    eprintln!("BATCH-FAMILIES measured {} {:?}\nBATCH-FAMILIES no scene effect {} {:?}", measured.len(), measured, blind.len(), blind);
    assert!(!measured.is_empty(), "the instrument measured no family at all");
}
