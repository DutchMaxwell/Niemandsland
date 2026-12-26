//! Marks and picks the books place "before attacking": they happen in every activation with a legal enemy in range and sight,
//! whatever the unit then attacks, also on a Hold without a shot.
use super::*;
use crate::acts::CURRENT_RULES_EPOCH;
use crate::sim::pick_card;
use crate::state::{Profile, Weapon};

/// A one-model unit of `system` whose only rule is `rule`, built off the shipped registry.
fn bearer_of(system: &str, faction: &str, rule: &str) -> UnitStatic {
    let p = Profile {
        cost: 0, unit_id: "a".into(), name: "a".into(), quality: 4, defense: 4, tough: 1, wounds_max: vec![1], model_count: 1,
        weapons: vec![Weapon { name: "Rifle".into(), range: 24.0, attacks: 2, count: 1, ap: 0, rules: vec![] }],
        special_rules: vec![rule.into()], command_picks: Vec::new(), aura_picks: Default::default(), caster_value: 0,
        base_radius: 0.0, base_shape: String::new(), base_w_mm: 0.0, base_d_mm: 0.0, game_system: system.into(),
        faction_folder: faction.into(), item_grants: vec![], attached_hero_rules: vec![], move_bands: MoveBands::default(),
    };
    let mut reg = crate::rules::Registries::new(&format!("{}/../..", env!("CARGO_MANIFEST_DIR")));
    UnitStatic::build_for(&mut reg, &p, CURRENT_RULES_EPOCH)
}

/// "a" holds and shoots nothing; "b" is the enemy 12" away.
fn hold(st: &State, statics: &[UnitStatic]) -> (State, ShootResult) {
    let action = buff_action(None);
    let mut tray = Tray::seeded(9);
    let seams = Seams { rules_epoch: CURRENT_RULES_EPOCH, tray_exact: true, ..Seams::default() };
    let terrain = crate::terrain::Terrain::default();
    resolve_stochastic_tray_on_board(statics, st, &action, &terrain, seams, &mut crate::rng::GodotRng::new(0), &mut tray).unwrap()
}

#[test]
fn piercing_shooting_mark_is_placed_before_attacking_and_pays_the_next_shooter() {
    let (st, mut statics) = buff_line();
    statics[0].utility_buffs = bearer_of("aofs", "furious_tribes", "Piercing Shooting Mark").utility_buffs;
    let (after, shot) = hold(&st, &statics);
    let shooter = |s: &State| format!("{:?}", ctx_live_vs(Ctx::default(), &statics, s, 1, 2, false, CURRENT_RULES_EPOCH));
    assert_ne!(shooter(&after), shooter(&st), "a friendly shooter gains AP on the marked enemy: {:?}", shot.log);
    let left = |s: &State| crate::activation::delta_of(&st, s).into_iter()
        .find(|row| row.key == st.roster.keys[2]).unwrap().marks_left;
    let mut old = after.clone();
    old.command_epoch = crate::acts::EPOCH_199_MARK_GRANTS - 1;
    assert!(left(&old).is_empty());
    assert_eq!(left(&after), [("Piercing Shooting Mark".into(), String::new(), "AP(+1) when shooting".into())]);
}

#[test]
fn spell_drain_picks_before_attacking_also_on_a_hold() {
    let (mut st, mut statics) = buff_line();
    statics[0].utility_buffs = bearer_of("aof", "beastmen", "Spell Drain").utility_buffs;
    st.casts[2] = 3;
    let (_, shot) = hold(&st, &statics);
    assert!(shot.log.iter().any(|l| l.starts_with("Spell Drain:")), "no drain without a shot at the enemy: {:?}", shot.log);
}

/// Versatile Warrior Buff lends Versatile Warrior, whose pick pays against the closest valid target.
#[test]
fn a_lent_versatile_warrior_pays_on_the_closest_target() {
    let (mut st, statics) = buff_line();
    st.buffs[0].push(crate::mods::LiveMod {
        hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0, range_in: 0,
        grants_rule: "Versatile Attack".into(), scope: "".into(), model: false, attackers: false, once: true, game: false,
        name: "Versatile Warrior Buff".into(),
    });
    let closest = |epoch| ctx_live(Ctx::default(), &statics, &st, 0, false, epoch).versatile_closest;
    assert!(closest(CURRENT_RULES_EPOCH), "closest valid target from 199");
    assert!(!closest(CURRENT_RULES_EPOCH - 1), "below 199 as recorded");
}

#[test]
fn the_core_writes_the_cards_of_spell_drain_and_piercing_target() {
    let (st, mut statics) = buff_line();
    statics[0].utility_buffs = vec![UtilityBuff { range_in: 18.0, target: "enemy".into(), spell_token_drain: 2, ..ub("Spell Drain") }];
    assert_eq!(pick_card(&statics, &st, "tag_target:a:Spell Drain", 2).expect("a card").text,
        "{unit}'s Spell Drain: check up to 2 enemy models, each takes a Morale test, on a fail its caster loses 2 spell tokens.");
    let seams = Seams { rules_epoch: CURRENT_RULES_EPOCH, ..Seams::default() };
    let (mut tagger_st, tagger) = super::tag_line("Piercing Target", 2, 18.0);
    assert_eq!(crate::sim::open_pick_ids(&tagger, &tagger_st, 0, seams), vec!["tag_target:a".to_string()]);
    let text = |st: &State, max| pick_card(&tagger, st, "tag_target:a", max).expect("a card").text;
    assert_eq!(text(&tagger_st, 2), "{unit}'s Piercing Target: check up to 2 enemies (1 token each):");
    assert_eq!(text(&tagger_st, 1), "{unit}'s Piercing Target: check 1 enemy (1 token):");
    tagger_st.piercing_tag_used[0] = true;
    assert!(crate::sim::open_pick_ids(&tagger, &tagger_st, 0, seams).is_empty());
}

/// "a" drains (18"); the enemy "b" (no caster) stands at `host_at`" with its joined Hero "bh", a caster with 3 tokens, at
/// `hero_at`". Every die shows 1. Returns b's and bh's tokens and whether "bh" was offered by its own name.
fn drain_line(host_at: f64, hero_at: f64, host_casts: bool, answer: &str) -> (i64, i64, Vec<String>) {
    let (b, bh, offered, _) = drain_run(CURRENT_RULES_EPOCH, None, host_at, hero_at, host_casts, answer);
    (b, bh, offered)
}

/// The same at `epoch` while "a" shoots `shoot`, with the number of the lost-tokens lines the table is handed.
fn drain_run(epoch: u32, shoot: Option<&str>, host_at: f64, hero_at: f64, host_casts: bool, answer: &str) -> (i64, i64, Vec<String>, usize) {
    use crate::activation::{step_activation, ActStep, Input};
    let (mut st, mut statics) = buff_line();
    statics[0].utility_buffs = bearer_of("aof", "beastmen", "Spell Drain").utility_buffs;
    st.attached = Rc::new(vec![vec![1], vec![], vec![3], vec![]]);   // "ah" stays with "a": no one stands in the sight line
    st.attached_to = Rc::new(vec![None, Some(0), None, Some(2)]);
    st.positions[2] = vec![[host_at * IN2M, 0.0, 0.0]];
    st.positions[3] = vec![[hero_at * IN2M, 0.0, 0.0]];
    Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
    st.wounds[3] = vec![1];
    st.alive[3] = 1;
    statics[2].is_caster = host_casts;
    statics[3].is_caster = true;
    (st.casts[2], st.casts[3]) = (if host_casts { 3 } else { 0 }, 3);
    let seams = Seams { rules_epoch: epoch, hero_attach: true, ..Seams::default() };
    let board = crate::terrain::Terrain::default();
    let id = format!("tag_target:{}:Spell Drain", "a");
    let mut t = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: shoot.map(Into::into), split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
    t.push(Input::Choice { id: id.clone(), option: answer.into() });
    for _ in 0..40 {
        match step_activation(&statics, &st, "a", &board, seams, &t, false) {
            ActStep::NeedRoll { faces, .. } => t.push(Input::Faces(vec![1; faces])),
            ActStep::NeedChoice { options, .. } => return (-1, -1, options, 0),
            ActStep::Done { state, lines, .. } => {
                return (state.casts[2], state.casts[3], Vec::new(), lines.iter().filter(|l| l.rule == "drain").count())
            }
            other => panic!("{other:?}"),
        }
    }
    panic!("no end in 40 steps")
}

/// A recorded game below 199 replays with the lines it had: the loss has no table line of its own there.
#[test]
fn the_lost_tokens_line_starts_with_199() {
    let old = crate::acts::EPOCH_199_MARK_GRANTS - 1;
    assert_eq!(drain_run(old, Some("b"), 12.0, 14.0, true, "b"), (1, 3, vec![], 0));
    assert_eq!(drain_run(CURRENT_RULES_EPOCH, Some("b"), 12.0, 14.0, true, "b"), (1, 3, vec![], 1));
}

/// Spell Drain picks a MODEL: the host group and each joined Hero by its own distance, and only the picked one loses tokens.
#[test]
fn spell_drain_picks_a_model_by_its_own_reach() {
    assert_eq!(drain_line(12.0, 30.0, false, "auto"), (0, 3, vec![]), "a Hero out of range keeps its tokens");
    assert_eq!(drain_line(30.0, 12.0, false, "auto"), (0, 1, vec![]), "a Hero in range is a target without its host");
    let (_, _, offered) = drain_line(12.0, 14.0, true, "");
    assert_eq!(offered, vec!["max:1".to_string(), "b".into(), "bh".into()], "two models, two entries");
    assert_eq!(drain_line(12.0, 14.0, true, "bh"), (3, 1, vec![]), "only the picked model loses tokens");
    assert_eq!(drain_line(12.0, 14.0, true, "b"), (1, 3, vec![]));
}

/// Casting Buff picks a model: the joined Hero is offered by its own name, and the record is that Hero's alone.
#[test]
fn casting_buff_picks_the_hero_by_its_own_name() {
    use crate::activation::{step_activation, ActStep, Input};
    let (mut st, mut statics) = buff_line();
    statics[0].utility_buffs = vec![UtilityBuff {
        range_in: 24.0, target: "friendly_caster".into(), casting_mod: 1, once: true, ..ub("Casting Buff")
    }];
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    (statics[0].is_caster, statics[1].is_caster) = (true, true);
    let seams = Seams { rules_epoch: CURRENT_RULES_EPOCH, hero_attach: true, ..Seams::default() };
    let board = crate::terrain::Terrain::default();
    let run = |answer: &str| {
        let mut t = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
        t.push(Input::Choice { id: format!("tag_target:{}:Casting Buff", "a"), option: answer.into() });
        for _ in 0..20 {
            match step_activation(&statics, &st, "a", &board, seams, &t, false) {
                ActStep::NeedRoll { faces, .. } => t.push(Input::Faces(vec![6; faces])),
                ActStep::NeedChoice { options, .. } => return (options, vec![]),
                ActStep::Done { state, .. } => return (vec![], vec![state.buffs[0].len(), state.buffs[1].len()]),
                other => panic!("{other:?}"),
            }
        }
        panic!("no end in 20 steps")
    };
    assert_eq!(run("").0, ["max:1", "a", "ah"]);
    assert_eq!(run("ah").1, [0, 1]);
    assert_eq!(run("a").1, [1, 0]);
}

/// A joined Hero fights on after the unit's own models are gone: its Drain still happens before the attack.
#[test]
fn a_joined_hero_still_drains_when_the_units_own_models_are_gone() {
    use crate::activation::{step_activation, ActStep, Input};
    let (mut st, mut statics) = buff_line();
    statics[1].utility_buffs = bearer_of("aof", "beastmen", "Spell Drain").utility_buffs;
    st.attached = Rc::new(vec![vec![1], vec![], vec![3], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, Some(2)]);
    (st.alive[0], st.wounds[0], st.positions[0]) = (0, vec![], vec![]);
    st.positions[3] = vec![[14.0 * IN2M, 0.0, 0.0]];
    Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
    (st.wounds[3], st.alive[3], st.casts[3]) = (vec![1], 1, 3);
    statics[3].is_caster = true;
    let seams = Seams { rules_epoch: CURRENT_RULES_EPOCH, hero_attach: true, ..Seams::default() };
    let board = crate::terrain::Terrain::default();
    let mut t = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
    t.push(Input::Choice { id: "tag_target:ah:Spell Drain".into(), option: String::new() });
    match step_activation(&statics, &st, "a", &board, seams, &t, false) {
        ActStep::NeedChoice { options, .. } => assert_eq!(options, ["max:1", "b", "bh"]),
        ActStep::Done { .. } => panic!("the Hero was asked nothing"),
        other => panic!("{other:?}"),
    }
}

/// An automatic Mark takes the enemy this activation attacks where that is legal, and only else the usual order (the computer,
/// and a card left unanswered). "b" (Tough 3) is the usual pick.
#[test]
fn an_automatic_mark_takes_the_attacked_enemy_first() {
    let (mut st, mut statics) = buff_line();
    statics[0].utility_buffs = bearer_of("aofs", "furious_tribes", "Piercing Shooting Mark").utility_buffs;
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    statics[2].ctx.tough = 3;
    st.positions[3] = vec![[14.0 * IN2M, 0.0, 6.0 * IN2M]];
    Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
    (st.wounds[3], st.alive[3]) = (vec![1], 1);
    let marked = |shoot: Option<&str>| {
        let seams = Seams { rules_epoch: CURRENT_RULES_EPOCH, hero_attach: true, tray_exact: true, ..Seams::default() };
        let board = crate::terrain::Terrain::default();
        let shot = resolve_stochastic_tray_on_board(&statics, &st, &buff_action(shoot), &board, seams,
            &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap().1;
        shot.log.iter().find(|l| l.starts_with("Piercing Shooting Mark: a marks")).cloned().unwrap_or_default()
    };
    assert!(marked(None).contains("marks b "), "{}", marked(None));
    assert!(marked(Some("bh")).contains("marks bh "), "{}", marked(Some("bh")));
}

/// A split volley: the Mark takes the first attacked group it may pick. "ah" plays an enemy at 25" (out of the Mark's reach),
/// "b" (Tough 3) is the usual pick, "bh" is the other group.
#[test]
fn an_automatic_mark_takes_the_first_legal_group_of_a_split_volley() {
    let (mut st, mut statics) = buff_line();
    statics[0].utility_buffs = bearer_of("aofs", "furious_tribes", "Piercing Shooting Mark").utility_buffs;
    statics[2].ctx.tough = 3;
    (st.attached, st.attached_to) = (Rc::new(vec![vec![]; 4]), Rc::new(vec![None; 4]));
    st.player[1] = st.player[2];
    st.positions[1] = vec![[0.0, 0.0, 25.0 * IN2M]];
    st.positions[3] = vec![[14.0 * IN2M, 0.0, 6.0 * IN2M]];
    Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
    (st.wounds[3], st.alive[3]) = (vec![1], 1);
    let aim = |target: &str| crate::io::SplitShot { member: "a".into(), weapon: "Rifle".into(), target: target.into() };
    let mut action = buff_action(Some("ah"));
    action.split = Some(vec![aim("ah"), aim("bh")]);
    let seams = Seams { rules_epoch: CURRENT_RULES_EPOCH, hero_attach: true, tray_exact: true, ..Seams::default() };
    let shot = resolve_stochastic_tray_on_board(&statics, &st, &action, &crate::terrain::Terrain::default(), seams,
        &mut crate::rng::GodotRng::new(0), &mut Tray::seeded(9)).unwrap().1;
    let line = shot.log.iter().find(|l| l.starts_with("Piercing Shooting Mark: a marks")).cloned().unwrap_or_default();
    assert!(line.contains("marks bh "), "{line}");
}

/// One line says the whole drain, where the table reads it: the rule, the target, who chose, and what happened.
#[test]
fn one_line_names_the_drain_its_target_and_who_chose() {
    use crate::activation::{step_activation, ActStep, Input};
    let (mut st, mut statics) = buff_line();
    statics[0].utility_buffs = bearer_of("aof", "beastmen", "Spell Drain").utility_buffs;
    st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
    st.attached_to = Rc::new(vec![None, Some(0), None, None]);
    st.positions[3] = vec![[14.0 * IN2M, 0.0, 6.0 * IN2M]];
    Rc::make_mut(&mut st.radii)[3] = vec![IN2M];
    (st.wounds[3], st.alive[3]) = (vec![1], 1);
    (statics[3].is_caster, st.casts[3]) = (true, 3);
    let seams = Seams { rules_epoch: CURRENT_RULES_EPOCH, hero_attach: true, ..Seams::default() };
    let board = crate::terrain::Terrain::default();
    let said = |answer: Option<&str>| {
        let mut t = vec![Input::Begin, Input::Intent { kind: HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
        t.extend(answer.map(|o| Input::Choice { id: format!("tag_target:{}:Spell Drain", "a"), option: o.into() }));
        for _ in 0..20 {
            match step_activation(&statics, &st, "a", &board, seams, &t, false) {
                ActStep::NeedRoll { faces, .. } => t.push(Input::Faces(vec![1; faces])),
                ActStep::Done { lines, .. } => {
                    return lines.into_iter().filter(|l| l.text.starts_with("Spell Drain")).map(|l| l.text).collect::<Vec<_>>();
                }
                other => panic!("{other:?}"),
            }
        }
        panic!("no end in 20 steps")
    };
    assert_eq!(said(Some("bh")), ["Spell Drain: a picks bh (picked by the owner) — bh loses 2 spell tokens"]);
    assert_eq!(said(Some("auto")), ["Spell Drain: a picks bh (automatic) — bh loses 2 spell tokens"]);
    assert_eq!(said(None), ["Spell Drain: a picks bh — bh loses 2 spell tokens"]);
}
