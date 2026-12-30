//! Standalone non-activation effect resolvers (`one-core-effects`):
//! Trap (`2D3` hits from epoch 155) and generic effect hit pools routed through `sim::tray_effect_hits`,
//! sharing the `step_with` request/supply pattern with `round::step_morale` and `activation::step`.

use crate::dice::{Tray, WoundChoice};
use crate::io::Seams;
use crate::landing::Landing;
use crate::logline::LogLine;
use crate::state::State;
use crate::step::{step_with, Step};
use crate::unit::UnitStatic;
use std::cell::RefCell;

/// Inputs for `step_effect_hits`.
#[derive(Debug, Clone)]
pub struct EffectHitsArgs {
    pub name: String,
    pub mission_trap: bool,
    pub hits_dice: String,
    pub hits: i64,
    pub ap: i64,
    pub melee_defense: bool,
    pub human_owner: bool,
    /// Separate from wound allocation. None plays automatically, an empty string asks.
    pub protection: Option<String>,
}

impl Default for EffectHitsArgs {
    fn default() -> Self {
        Self::mission_trap(false)
    }
}

impl EffectHitsArgs {
    /// Only a Smash and Grab trap switches dice with the recording epoch.
    pub fn mission_trap(human_owner: bool) -> Self {
        Self {
            name: "Trap".into(),
            mission_trap: true,
            hits_dice: String::new(),
            hits: 0,
            ap: 0,
            melee_defense: true,
            human_owner,
            protection: human_owner.then(String::new),
        }
    }
}

/// GF Advanced v3.6.0 pp.4,26: halve each D6 separately, rounding up. A generic
/// D6+1 effect has no mission epoch and keeps its die even in a new recording.
pub(crate) fn roll_hits(tray: &mut Tray, trap_epoch: Option<u32>) -> (Vec<u8>, i64) {
    if trap_epoch.is_some_and(|e| crate::acts::rule_on(e, crate::acts::EPOCH_155_TRAP_HITS)) {
        let faces = tray.roll(2);
        let hits = faces.iter().copied().map(crate::sim::mend_d3).sum();
        (faces, hits)
    } else {
        let faces = tray.roll(1);
        let hits = i64::from(faces[0]) + 1;
        (faces, hits)
    }
}

/// One step of a standalone effect-hits resolution on supplied dice faces and optional wound-allocation choice.
#[derive(Debug)]
pub enum EffectStep {
    NeedRoll {
        index: usize,
        faces: usize,
        kind: &'static str,
        count: i64,
        target: i64,
        owner: String,
        lines: Vec<LogLine>,
        landings: Vec<Landing>,
    },
    NeedChoice {
        id: String,
        options: Vec<String>,
        owner: String,
        wounds: i64,
        lines: Vec<LogLine>,
        landings: Vec<Landing>,
    },
    Done {
        landings: Vec<Landing>,
        lines: Vec<LogLine>,
        wounds_landed: i64,
        spent_regen_grant: bool,
    },
    Refused(String),
}

fn parse_wound_alloc(raw: &str) -> Result<Vec<usize>, String> {
    if raw == "auto" {
        return Ok(Vec::new());
    }
    let mut out = Vec::new();
    for part in raw.split(',') {
        let num = part.strip_prefix("slot:").unwrap_or(part);
        let idx = num.parse::<usize>().map_err(|_| format!("bad wound_alloc option '{part}'"))?;
        out.push(idx);
    }
    Ok(out)
}

/// Run one step of standalone effect hits on `state` for roster key `key`.
/// Choice id shape: `wound_alloc:effect:<key>:0` (asked only when `args.human_owner` is true and allocation matters).
pub fn step_effect_hits(
    statics: &[UnitStatic],
    state: &State,
    key: &str,
    args: &EffectHitsArgs,
    seams: Seams,
    supplied: &[Vec<u8>],
    choice: Option<&str>,
) -> (EffectStep, Option<State>) {
    let Some(ti) = state.roster.keys.iter().position(|k| k == key) else {
        return (EffectStep::Refused("unknown unit".into()), None);
    };
    let parsed_choice = match choice {
        None => None,
        Some(raw) => match parse_wound_alloc(raw) {
            Ok(slots) => Some(slots),
            Err(why) => return (EffectStep::Refused(why), None),
        },
    };
    let choice_id = format!("wound_alloc:effect:{key}:0");
    let reached: RefCell<Vec<WoundChoice>> = RefCell::new(Vec::new());
    let mut protection = None;
    let resolve = |tray: &mut Tray| {
        crate::sim::offer_protection(state, ti, "effect", seams.rules_epoch, args.protection.as_deref(), tray);
        if args.human_owner {
            tray.offer_wound_alloc(choice_id.clone(), parsed_choice.clone());
        }
        let mut next = state.clone();
        let (shot, wounds, spent) = crate::sim::tray_effect_hits(
            statics,
            &mut next,
            ti,
            args,
            &choice_id,
            seams,
            tray,
        );
        crate::caster_group::emit_logs(state, &next, tray);
        protection = tray.feed().and_then(|f| f.free_choices.first().cloned());
        *reached.borrow_mut() = tray.feed().map(|f| f.wound_choices.clone()).unwrap_or_default();
        (next, shot, wounds, spent)
    };
    let step = step_with(supplied, resolve, |(_, s, _, _)| &s.rolls);
    // Speculative dice beyond the supplied prefix cannot open a question.
    if let Some(c) = protection.filter(|_| !matches!(step, Step::Refused { .. })) {
        if let Some((_, owner)) = c.reached.filter(|(at, _)| *at <= supplied.len()) {
            if let Some(bad) = c.bad {
                return (EffectStep::Refused(bad), None);
            }
            if c.answer.is_none() {
                return (EffectStep::NeedChoice {
                    id: c.id, options: c.hints, owner, wounds: 0, lines: c.lines, landings: c.landings,
                }, None);
            }
        }
    }
    match step {
        Step::NeedRoll { index, faces, kind, count, target, owner, lines, landings, .. } => (
            EffectStep::NeedRoll { index, faces, kind, count, target, owner, lines, landings },
            None,
        ),
        Step::Refused { reason, .. } => (EffectStep::Refused(reason), None),
        Step::Done((next, _shot, wounds, spent), lines, landings) => {
            for c in reached.into_inner() {
                if let Some((_at, options, owner)) = c.reached {
                    if let Some(bad) = c.bad {
                        return (EffectStep::Refused(bad), None);
                    }
                    if c.answer.is_none() {
                        return (
                            EffectStep::NeedChoice {
                                id: c.id,
                                options: options.iter().map(|s| format!("slot:{s}")).collect(),
                                owner,
                                wounds,
                                lines: c.lines,
                                landings: c.landings,
                            },
                            None,
                        );
                    }
                }
            }
            (
                EffectStep::Done {
                    landings,
                    lines,
                    wounds_landed: wounds,
                    spent_regen_grant: spent,
                },
                Some(next),
            )
        }
    }
}

/// GF Alien Hives and Human Inquisition v3.6.1, Surprise Attack. The first activation
/// spends a living bearer's burst even if the table has to resolve it by hand.
/// Snapshot this before the first prompt, when a captured board may not exist.
pub fn surprise_hold_spends(alive: i64, carries: bool, spent: bool) -> bool {
    alive > 0 && carries && !spent
}

/// One step of a standalone Surprise Attack burst (`one-core-beats` DOOR-1a): the core's own
/// `sim::tray_surprise_attack` (latch, the core's automatic pick, burst die, hits, saves, wounds, the shooting morale
/// trigger) outside an activation, for the table sites that used to roll it by hand (a human bearer the core did not
/// resolve, an AI bearer the core did not take, a refused core call). `offers` = the choice ids the caller asks
/// (`tag_target:<bearer>:Surprise Attack`, `wound_alloc:<bearer>:<target>:surprise`, `hero_morale:<target>`); `answers` =
/// (id, option) pairs given so far (an enemy key / `auto` for the target, `slot:<n>,..` / `auto` for a wound allocation,
/// `hero` / `unit` for the morale). An offered id the burst reaches
/// unanswered is `NeedChoice`; an id not offered is the core's automatic answer. `terrain` = the live board the target pick's
/// line of sight is asked on (`sim::rule_sight`, rules epoch 119); an absent board falls back to the door's `los` rows.
#[derive(Debug)]
pub enum SurpriseStep {
    /// `owner_key`: the roster key of the unit whose side rolls ("" when the core cannot tell).
    NeedRoll { index: usize, faces: usize, kind: &'static str, count: i64, target: i64, owner: String, owner_key: String, lines: Vec<LogLine>, landings: Vec<Landing> },
    /// `wounds` = how many an allocation the core opened itself places, else 0.
    NeedChoice { id: String, options: Vec<String>, owner: String, wounds: i64, lines: Vec<LogLine>, landings: Vec<Landing> },
    /// `latched`: the roster keys whose `surprise_attack_used` this call set (the table writes the same flag).
    Done { state: Box<State>, landings: Vec<Landing>, lines: Vec<LogLine>, latched: Vec<String> },
    Refused(String),
}

#[allow(clippy::too_many_arguments)]
pub fn step_surprise(
    statics: &[UnitStatic],
    state: &State,
    key: &str,
    terrain: &crate::terrain::Terrain,
    offers: &[String],
    answers: &[(String, String)],
    seams: Seams,
    supplied: &[Vec<u8>],
) -> SurpriseStep {
    let Some(si) = state.roster.keys.iter().position(|k| k == key) else { return SurpriseStep::Refused("unknown unit".into()) };
    let answer = |id: &str| answers.iter().find(|(i, _)| i == id).map(|(_, o)| o.as_str());
    let automatic = |id: &str| answer(id) == Some("auto");   // left to the core: no second question
    let mut slots: Vec<(String, Option<Vec<usize>>)> = Vec::new();
    let mut heroes: Vec<(String, Option<bool>)> = Vec::new();
    let mut feats: Vec<(String, Option<String>)> = Vec::new();
    let mut picks: Vec<(String, Option<String>)> = Vec::new();
    let opened = answers.iter().map(|(id, _)| id).filter(|id| !offers.contains(id));   // the core asked these by itself
    for id in offers.iter().chain(opened) {
        if id.starts_with("wound_alloc:") {
            let a = match answer(id) {
                None => None,
                Some(raw) => match parse_wound_alloc(raw) { Ok(v) => Some(v), Err(why) => return SurpriseStep::Refused(why) },
            };
            if a.as_ref().is_some_and(Vec::is_empty) { continue; } // `auto`: the core's own allocation
            slots.push((id.clone(), a));
        } else if id.starts_with("hero_morale:") {
            let a = match answer(id) {
                None | Some("auto") => None,
                Some("hero") => Some(true),
                Some("unit") => Some(false),
                Some(o) => return SurpriseStep::Refused(format!("{o} is not an option of {id} (hero, unit)")),
            };
            heroes.push((id.clone(), a));
        } else if id.starts_with("feat:") {
            let a = match answer(id) {
                None | Some("") => None,
                Some(o @ ("use" | "keep")) => Some(o.to_string()),
                Some(o) => return SurpriseStep::Refused(format!("{o} is not an option of {id} (use, keep)")),
            };
            feats.push((id.clone(), a));
        } else if id.starts_with("tag_target:") {
            picks.push((id.clone(), answer(id).filter(|o| !o.is_empty()).map(str::to_string)));
        } else {
            return SurpriseStep::Refused(format!("{id} is not a Surprise Attack choice"));
        }
    }
    let reached: RefCell<(Vec<WoundChoice>, Vec<crate::dice::StrikeBackChoice>, Vec<crate::dice::FreeChoice>)> =
        RefCell::new((Vec::new(), Vec::new(), Vec::new()));
    let resolve = |tray: &mut Tray| {
        for (id, a) in &slots { tray.offer_wound_alloc(id.clone(), a.clone()); }
        for (id, a) in &heroes { tray.offer_strike_back(id.clone(), *a); }
        for (id, a) in feats.iter().chain(&picks) { tray.offer_free(id.clone(), a.clone()); }
        let mut next = state.clone();
        let mut shot = crate::dice::ShootResult::default();
        crate::sim::mark_near_terrain(statics, &mut next, crate::sim::Cover::Board(terrain), seams);
        crate::sim::tray_surprise_attack(statics, state, &mut next, si, seams, tray, &mut shot, Some(terrain).filter(|t| t.is_valid()));
        crate::caster_group::emit_logs(state, &next, tray);
        *reached.borrow_mut() = tray.feed().map_or((Vec::new(), Vec::new(), Vec::new()),
            |f| (f.wound_choices.clone(), f.strike_back_choices.clone(), f.free_choices.clone()));
        (next, shot)
    };
    let step = step_with(supplied, resolve, |(_, s)| &s.rolls);
    let (wound_choices, back_choices, free_choices) = reached.into_inner();
    let free_before = |limit: usize| -> Option<SurpriseStep> {
        for c in &free_choices {
            let Some((at, owner)) = &c.reached else { continue };
            if *at > limit { continue; }
            if let Some(bad) = &c.bad { return Some(SurpriseStep::Refused(bad.clone())); }
            if c.answer.is_none() {
                return Some(SurpriseStep::NeedChoice {
                    id: c.id.clone(), options: c.hints.clone(), owner: owner.clone(), wounds: 0,
                    lines: c.lines.clone(), landings: c.landings.clone(),
                });
            }
        }
        None
    };
    // The wounds and who tests morale: asked before the roll they come before.
    let asked_before = |limit: usize| -> Option<SurpriseStep> {
        for c in &wound_choices {
            let Some((at, options, owner)) = &c.reached else { continue };
            if *at > limit { continue; }
            if let Some(bad) = &c.bad { return Some(SurpriseStep::Refused(bad.clone())); }
            if c.answer.is_none() && !automatic(&c.id) {
                return Some(SurpriseStep::NeedChoice { id: c.id.clone(), options: options.iter().map(|s| format!("slot:{s}")).collect(),
                    owner: owner.clone(), wounds: c.wounds, lines: c.lines.clone(), landings: c.landings.clone() });
            }
        }
        for c in back_choices.iter().filter(|c| c.answer.is_none() && !automatic(&c.id)) {
            let Some((at, owner)) = &c.reached else { continue };
            if *at > limit { continue; }
            return Some(SurpriseStep::NeedChoice { id: c.id.clone(), options: vec!["hero".into(), "unit".into()], owner: owner.clone(), wounds: 0,
                lines: c.lines.clone(), landings: c.landings.clone() });
        }
        None
    };
    match step {
        Step::NeedRoll { index, faces, kind, count, target, owner, owner_unit, caster_slot: _, lines, landings } => {
            if let Some(ask) = free_before(index).or_else(|| asked_before(index)) { return ask; }
            // The burst die names no roller unit (`tray.name_next` only): it is the bearer's side - the chain member named
            // `owner`, else the activating unit.
            let owner_key = owner_unit.map(|u| state.key(u).to_string()).unwrap_or_else(|| {
                std::iter::once(si).chain(state.attached[si].iter().copied())
                    .find(|&u| statics[state.roster.profile[u]].name == owner).map_or(key, |u| state.key(u)).to_string()
            });
            SurpriseStep::NeedRoll { index, faces, kind, count, target, owner, owner_key, lines, landings }
        }
        Step::Refused { reason, .. } => SurpriseStep::Refused(reason),
        Step::Done((next, _), lines, landings) => {
            if let Some(ask) = free_before(usize::MAX).or_else(|| asked_before(usize::MAX)) { return ask; }
            let latched = (0..next.units()).filter(|&u| next.surprise_attack_used[u] && !state.surprise_attack_used[u]).map(|u| next.key(u).to_string()).collect();
            SurpriseStep::Done { state: Box::new(next), landings, lines, latched }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::acts::EPOCH_73_V36;
    use crate::mods::LiveMod;
    use crate::state::Kit;
    use crate::unit::{Ctx, UnitStatic};
    use std::rc::Rc;

    fn trap_board(models: usize, tough: i64, defense: i64, shielded: bool, regen: bool) -> (State, Vec<UnitStatic>) {
        let mut st = crate::sim::tests::four_unit_line();
        st.player = vec![1, 1, 2, 2];
        st.attached = Rc::new(vec![Vec::new(); 4]);
        st.attached_to = Rc::new(vec![None; 4]);
        st.alive[0] = models as i64;
        st.wounds[0] = vec![tough; models];
        st.positions[0] = (0..models).map(|k| [k as f64 * 0.04, 0.0, 0.0]).collect();
        st.kits = (0..4).map(|_| Rc::new(Vec::new())).collect();
        st.kits[0] = Rc::new((0..models).map(|_| Kit { weapons: Vec::new(), equipment: 0, wounds_max: tough }).collect());
        let ctx = Ctx {
            quality: 4,
            defense,
            tough,
            models: models as i64,
            shielded,
            regeneration: regen,
            regen_target: if regen { 5 } else { 0 },
            ..Default::default()
        };
        let us = UnitStatic {
            name: "Victim".into(),
            quality: 4,
            model_count: models as i64,
            wounds_max: vec![tough; models],
            ctx,
            ..Default::default()
        };
        (st, vec![us])
    }

    #[test]
    fn mission_trap_uses_both_ends_of_the_die_and_melee_defense() {
        let (mut st, statics) = trap_board(8, 1, 4, false, false);
        st.buffs[0].push(LiveMod {
            hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 1, defense_mod: 0, move_mod: 0,
            range_in: 0, grants_rule: Rc::from(""), scope: Rc::from("shooting"),
            model: false, attackers: false, once: false, game: false, name: Rc::from("Ranged defense"),
        });
        let seams = Seams { rules_epoch: EPOCH_73_V36, ..Seams::default() };
        for face in [1, 6] {
            let save = |args: EffectHitsArgs| {
                let (EffectStep::NeedRoll { kind, faces, target, .. }, _) =
                    step_effect_hits(&statics, &st, "a", &args, seams, &[vec![face]], None)
                else { panic!("expected saves") };
                assert_eq!(kind, "defense");
                assert_eq!(faces, face as usize + 1);
                target
            };
            let args = EffectHitsArgs::mission_trap(true);
            assert!(args.human_owner);
            assert_eq!(save(args.clone()), 4);
            assert_eq!(save(EffectHitsArgs { ap: 1, ..args.clone() }), 5);
            assert_eq!(save(EffectHitsArgs { melee_defense: false, ..args }), 3);
        }
    }

    #[test]
    fn trap_d6_plus_1_and_shielded_and_regen_step_cleanly() {
        let (st, statics) = trap_board(5, 1, 5, false, true);
        let seams = Seams { rules_epoch: EPOCH_73_V36, hero_attach: true, ..Seams::default() };
        let args = EffectHitsArgs::default();
        // Step 1: needs D6+1 roll
        let (EffectStep::NeedRoll { kind, faces, .. }, _) = step_effect_hits(&statics, &st, "a", &args, seams, &[], None) else {
            panic!("expected effect_hits roll");
        };
        assert_eq!((kind, faces), ("effect_hits", 1));
        // Step 2: D6=2 -> 3 hits -> needs 3 defense saves at 5+
        let (EffectStep::NeedRoll { kind, faces, target, lines, .. }, _) =
            step_effect_hits(&statics, &st, "a", &args, seams, &[vec![2]], None)
        else {
            panic!("expected defense roll");
        };
        assert_eq!((kind, faces, target), ("defense", 3, 5));
        assert!(lines.iter().any(|l| l.text == "Trap: Victim takes 3 hits"));
        // Step 3: saves [1, 1, 6] -> 2 unsaved -> needs 2 regen rolls at 5+
        let (EffectStep::NeedRoll { kind, faces, target, .. }, _) =
            step_effect_hits(&statics, &st, "a", &args, seams, &[vec![2], vec![1, 1, 6]], None)
        else {
            panic!("expected regeneration roll");
        };
        assert_eq!((kind, faces, target), ("regeneration", 2, 5));
        // Step 4: regen [6, 2] -> 1 wound lands -> 4/5 alive
        let (EffectStep::Done { wounds_landed, landings, .. }, Some(next)) =
            step_effect_hits(&statics, &st, "a", &args, seams, &[vec![2], vec![1, 1, 6], vec![6, 2]], None)
        else {
            panic!("expected done");
        };
        assert_eq!((wounds_landed, next.alive[0], landings.len()), (1, 4, 1));
    }

    /// Release pin: Smash and Grab trap hits roll 2D3 (two raw D6 halved up) from 155 and at the
    /// live epoch; recordings through 154 keep one D6+1 hit die.
    #[test]
    fn trap_hits_are_two_d3_from_epoch_155_and_d6_plus_one_at_154() {
        let (st, statics) = trap_board(8, 1, 4, false, false);
        let args = EffectHitsArgs::mission_trap(false);
        let req_faces = |rules_epoch| {
            let seams = Seams { rules_epoch, ..Seams::default() };
            let (EffectStep::NeedRoll { kind, faces, .. }, _) =
                step_effect_hits(&statics, &st, "a", &args, seams, &[], None)
            else {
                panic!("expected effect_hits roll at epoch {rules_epoch}");
            };
            assert_eq!(kind, "effect_hits");
            faces
        };
        let save_faces = |rules_epoch, hit_dice: Vec<u8>| {
            let seams = Seams { rules_epoch, ..Seams::default() };
            let (EffectStep::NeedRoll { kind, faces, .. }, _) =
                step_effect_hits(&statics, &st, "a", &args, seams, &[hit_dice], None)
            else {
                panic!("expected defense roll at epoch {rules_epoch}");
            };
            assert_eq!(kind, "defense");
            faces
        };
        assert_eq!(req_faces(crate::acts::EPOCH_155_TRAP_HITS - 1), 1, "recordings through 154 draw one D6+1 hit die");
        assert_eq!(save_faces(crate::acts::EPOCH_155_TRAP_HITS - 1, vec![6]), 7, "154 turns raw 6 into 7 hits (D6+1)");
        assert_eq!(req_faces(crate::acts::EPOCH_155_TRAP_HITS), 2, "from 155 a Smash and Grab trap draws two D3 dice");
        assert_eq!(save_faces(crate::acts::EPOCH_155_TRAP_HITS, vec![1, 3]), 3, "155 turns raw [1, 3] into 3 hits (2D3)");
        assert_eq!(req_faces(crate::acts::CURRENT_RULES_EPOCH), 2, "the live epoch ships 2D3 trap hits");
        assert_eq!(save_faces(crate::acts::CURRENT_RULES_EPOCH, vec![1, 3]), 3, "the live epoch resolves 2D3 hits");
    }

    #[test]
    fn two_d3_trap_keeps_the_human_wound_choice() {
        let (st, statics) = trap_board(3, 3, 4, false, false);
        let seams = Seams { rules_epoch: 155, hero_attach: true, ..Seams::default() };
        let args = EffectHitsArgs::mission_trap(true);
        let dice = [vec![1, 3], vec![1, 2, 6]];
        let (EffectStep::NeedChoice { wounds, .. }, _) =
            step_effect_hits(&statics, &st, "a", &args, seams, &dice, None)
        else { panic!("expected wound allocation") };
        assert_eq!(wounds, 2);
        // Since epoch 137 the wounded Tough model must take the next wound.
        let (EffectStep::Done { wounds_landed, .. }, Some(next)) =
            step_effect_hits(&statics, &st, "a", &args, seams, &dice, Some("slot:1,slot:1"))
        else { panic!("expected the chosen wounds") };
        assert_eq!((wounds_landed, &next.wounds[0]), (2, &vec![3, 1, 3]));
    }

    #[test]
    fn trap_human_wound_alloc_prompts_and_honours_custom_slots() {
        let (st, statics) = trap_board(3, 3, 4, false, false);
        let seams = Seams { rules_epoch: EPOCH_73_V36, hero_attach: true, ..Seams::default() };
        let args = EffectHitsArgs { human_owner: true, ..Default::default() };
        // D6=2 -> 3 hits, saves [1, 2, 6] -> 2 wounds -> opens wound_alloc:effect:a:0
        let (EffectStep::NeedChoice { id, options, owner, wounds, .. }, _) =
            step_effect_hits(&statics, &st, "a", &args, seams, &[vec![2], vec![1, 2, 6]], None)
        else {
            panic!("expected wound_alloc NeedChoice");
        };
        assert_eq!((id.as_str(), owner.as_str(), wounds), ("wound_alloc:effect:a:0", "a", 2));
        assert_eq!(options, vec!["slot:0", "slot:1", "slot:2"]);
        // Owner chooses slot:1,slot:2 -> wounds [3, 2, 2]
        let (EffectStep::Done { wounds_landed, .. }, Some(next)) =
            step_effect_hits(&statics, &st, "a", &args, seams, &[vec![2], vec![1, 2, 6]], Some("slot:1,slot:2"))
        else {
            panic!("expected done");
        };
        assert_eq!((wounds_landed, next.wounds[0].clone()), (2, vec![3, 2, 2]));
        // Invalid slot is refused
        let (EffectStep::Refused(why), None) =
            step_effect_hits(&statics, &st, "a", &args, seams, &[vec![2], vec![1, 2, 6]], Some("slot:9"))
        else {
            panic!("expected refusal on invalid slot");
        };
        assert!(why.contains("slot:9"));
    }

    #[test]
    fn trap_spends_once_regen_grant_at_epoch_73_when_wounds_incoming() {
        let (mut st, statics) = trap_board(5, 1, 5, false, false);
        st.buffs[0].push(LiveMod {
            hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0,
            range_in: 0, grants_rule: Rc::from("Regeneration"), scope: Rc::from(""),
            model: false, attackers: false, once: true, game: false, name: Rc::from("Regen Blessing"),
        });
        let seams = Seams { rules_epoch: EPOCH_73_V36, hero_attach: true, ..Seams::default() };
        let args = EffectHitsArgs::default();
        // D6=2 -> 3 hits, saves [1, 6, 6] -> 1 incoming -> regen [6] ignores it, grant STILL spent at epoch 73!
        let (EffectStep::Done { wounds_landed, spent_regen_grant, .. }, Some(next)) =
            step_effect_hits(&statics, &st, "a", &args, seams, &[vec![2], vec![1, 6, 6], vec![6]], None)
        else {
            panic!("expected done");
        };
        assert_eq!((wounds_landed, spent_regen_grant, next.buffs[0].len()), (0, true, 0));
    }

    #[test]
    fn surprise_hold_spends_only_a_ready_bearer() {
        assert!(surprise_hold_spends(1, true, false));
        assert!(!surprise_hold_spends(0, true, false));
        assert!(!surprise_hold_spends(1, false, false));
        assert!(!surprise_hold_spends(1, true, true));
    }

    /// DOOR-1a fixture: bearer "a" (player 0, one model, Surprise Attack(2), 6", 2+, AP(1)) at x 0; the enemy "b" (player 1,
    /// `b_models` models of Tough `tough`, Defense 4) at x `b_x` inches; "ah" and "bh" off the table.
    fn surprise_board(b_x: f64, b_models: usize, tough: i64) -> (State, Vec<UnitStatic>) {
        let mut st = crate::sim::tests::four_unit_line();
        st.player = vec![0, 0, 1, 1];
        st.attached = Rc::new(vec![Vec::new(); 4]);
        st.attached_to = Rc::new(vec![None; 4]);
        st.alive = vec![1, 0, b_models as i64, 0];
        st.positions[1] = Vec::new();
        st.positions[3] = Vec::new();
        st.wounds = vec![vec![1], Vec::new(), vec![tough; b_models], Vec::new()];
        st.positions[2] = (0..b_models).map(|k| [b_x * crate::IN2M, 0.0, k as f64 * 1.2 * crate::IN2M]).collect();
        st.radii = Rc::new(vec![vec![crate::IN2M], Vec::new(), vec![crate::IN2M; b_models], Vec::new()]);
        st.kits = (0..4).map(|_| Rc::new(Vec::new())).collect();
        st.kits[2] = Rc::new((0..b_models).map(|_| Kit { weapons: Vec::new(), equipment: 0, wounds_max: tough }).collect());
        let a = UnitStatic {
            name: "a".into(), model_count: 1, wounds_max: vec![1],
            surprise_attack: Some(crate::unit::SurpriseAttackSpec { dice: 2, range_in: 6.0, trigger: 2, ap: 1, needs_los: true }),
            ..Default::default()
        };
        let b = UnitStatic {
            name: "b".into(), model_count: b_models as i64, wounds_max: vec![tough; b_models],
            ctx: Ctx { quality: 4, defense: 4, tough, models: b_models as i64, ..Default::default() }, ..Default::default()
        };
        st.roster = Rc::new(crate::state::Roster {
            keys: st.roster.keys.clone(),
            index: st.roster.keys.iter().enumerate().map(|(i, k)| (k.clone(), i)).collect(),
            profile: vec![0, 1, 2, 3],
        });
        st.profiles = Rc::new(crate::state::Profiles { list: vec![st.profiles.list[0].clone(); 4], index: Default::default() });
        (st, vec![a, UnitStatic { name: "ah".into(), ..Default::default() }, b, UnitStatic { name: "bh".into(), ..Default::default() }])
    }

    fn v36() -> Seams {
        Seams { rules_epoch: EPOCH_73_V36, hero_attach: true, tray_exact: true, ..Seams::default() }
    }

    /// R1: the burst rolls the bearer's dice, the target saves, the wounds land and the latch is set.
    #[test]
    fn a_surprise_burst_rolls_saves_lands_and_latches() {
        let (st, statics) = surprise_board(4.0, 3, 1);
        let SurpriseStep::NeedRoll { kind, faces, target, owner_key, .. } = step_surprise(&statics, &st, "a", &crate::terrain::Terrain::absent(), &[], &[], v36(), &[]) else { panic!("expected the burst roll") };
        assert_eq!((kind, faces, target, owner_key.as_str()), ("surprise", 2, 2, "a"), "the bearer's side rolls the burst");
        let SurpriseStep::NeedRoll { kind, faces, owner_key, .. } = step_surprise(&statics, &st, "a", &crate::terrain::Terrain::absent(), &[], &[], v36(), &[vec![6, 6]]) else { panic!("expected the saves") };
        assert_eq!((kind, faces, owner_key.as_str()), ("defense", 2, "b"), "the target's side rolls its saves");
        let got = step_surprise(&statics, &st, "a", &crate::terrain::Terrain::absent(), &[], &[], v36(), &[vec![6, 6], vec![1, 1], vec![6]]);
        let SurpriseStep::Done { state, latched, lines, landings } = got else { panic!("expected done, got {got:?}") };
        assert_eq!((state.alive[2], latched), (1, vec!["a".to_string()]));
        assert!(lines.iter().any(|l| l.text.starts_with("Surprise Attack: a strikes unawares")), "{lines:?}");
        assert_eq!(landings.len(), 1);
    }

    /// R2: no enemy within 6" - no die, the latch burns all the same (the table's D19 (a)).
    #[test]
    fn a_surprise_burst_with_no_target_rolls_nothing_and_still_latches() {
        let (st, statics) = surprise_board(12.0, 3, 1);
        let SurpriseStep::Done { latched, lines, .. } = step_surprise(&statics, &st, "a", &crate::terrain::Terrain::absent(), &[], &[], v36(), &[]) else { panic!("expected done, got {:?}", step_surprise(&statics, &st, "a", &crate::terrain::Terrain::absent(), &[], &[], v36(), &[])) };
        assert_eq!(latched, vec!["a".to_string()]);
        assert!(lines.is_empty(), "{lines:?}");
    }

    /// R3: an offered wound allocation is the target owner's choice; unoffered it is the core's; a foreign slot is refused.
    #[test]
    fn a_surprise_wound_allocation_is_the_target_owners_choice_when_offered() {
        let (st, statics) = surprise_board(4.0, 3, 3);
        let id = "wound_alloc:a:b:surprise".to_string();
        let faces = [vec![6, 6], vec![1, 1]];
        let first = step_surprise(&statics, &st, "a", &crate::terrain::Terrain::absent(), std::slice::from_ref(&id), &[], v36(), &faces);
        let SurpriseStep::NeedChoice { id: got, owner, options, .. } = first else { panic!("expected the allocation choice, got {first:?}") };
        assert_eq!((got.as_str(), owner.as_str(), options.len()), (id.as_str(), "b", 3));
        let got = step_surprise(&statics, &st, "a", &crate::terrain::Terrain::absent(), std::slice::from_ref(&id), &[(id.clone(), "slot:1,slot:2".into())], v36(), &faces);
        let SurpriseStep::Done { state, .. } = got else { panic!("expected done, got {got:?}") };
        assert_eq!(state.wounds[2], vec![3, 2, 2]);
        let SurpriseStep::Done { .. } = step_surprise(&statics, &st, "a", &crate::terrain::Terrain::absent(), &[], &[], v36(), &faces) else { panic!("unoffered: the core allocates") };
        assert!(matches!(step_surprise(&statics, &st, "a", &crate::terrain::Terrain::absent(), std::slice::from_ref(&id), &[(id.clone(), "slot:9".into())], v36(), &faces), SurpriseStep::Refused(_)));
    }

    /// A person plays the target: the core asks who tests morale after the burst although the table offered nothing, takes the answer
    /// (`auto` = the Hero) and asks no second time. Below 199 nothing is asked.
    #[test]
    fn the_target_owner_is_asked_who_tests_without_an_offer() {
        let (mut st, mut statics) = surprise_board(4.0, 3, 1);
        st.attached = Rc::new(vec![Vec::new(), Vec::new(), vec![3], Vec::new()]);
        st.attached_to = Rc::new(vec![None, None, None, Some(2)]);
        (st.alive[3], st.wounds[3], st.positions[3]) = (1, vec![3], vec![[7.0 * crate::IN2M, 0.0, 0.0]]);
        let mut radii = st.radii.as_ref().clone();
        radii[3] = vec![crate::IN2M];
        st.radii = Rc::new(radii);
        statics[3] = UnitStatic { name: "bh".into(), model_count: 1, wounds_max: vec![3], quality: 2,
            ctx: Ctx { quality: 2, defense: 4, tough: 3, models: 1, ..Default::default() }, ..Default::default() };
        let faces = [vec![6, 6], vec![1, 1], vec![3]];
        let run = |rules_epoch: u32, answers: &[(String, String)]| step_surprise(&statics, &st, "a", &crate::terrain::Terrain::absent(), &[], answers,
            Seams { rules_epoch, human_seats: 1 << 1, ..v36() }, &faces);
        // Asked before the morale die: only the hits and the saves are thrown.
        let first = step_surprise(&statics, &st, "a", &crate::terrain::Terrain::absent(), &[], &[],
            Seams { rules_epoch: crate::acts::EPOCH_199_MARK_GRANTS, human_seats: 1 << 1, ..v36() }, &faces[..2]);
        let SurpriseStep::NeedChoice { id, owner, .. } = first else { panic!("expected the Hero question, got {first:?}") };
        assert_eq!((id.as_str(), owner.as_str()), ("hero_morale:b", "b"));
        for (option, shaken) in [("hero", false), ("auto", false), ("unit", true)] {
            let step = run(199, &[(id.clone(), option.into())]);
            let SurpriseStep::Done { state, .. } = step else { panic!("{option}: {step:?}") };
            assert_eq!(state.shaken[2], shaken, "{option}");
        }
        assert!(matches!(run(198, &[]), SurpriseStep::Done { .. }));
        st.shaken[2] = true;   // it fails without a die: nothing to choose
        let step = step_surprise(&statics, &st, "a", &crate::terrain::Terrain::absent(), &[], &[],
            Seams { rules_epoch: 199, human_seats: 1 << 1, ..v36() }, &faces[..2]);
        assert!(matches!(step, SurpriseStep::Done { .. }), "{step:?}");
    }

    /// The burst fails a No Retreat unit's morale test: its owner is asked which of the two different models takes the wound. No answer
    /// (`auto`) leaves it to the core and ends the question.
    #[test]
    fn a_no_retreat_wound_after_a_burst_is_asked_once() {
        let (mut st, mut statics) = surprise_board(4.0, 4, 1);
        statics[2].ctx.no_retreat = true;
        st.kits[2] = Rc::new((0..4).map(|k| Kit { weapons: Vec::new(), equipment: k, wounds_max: 1 }).collect());
        let faces = [vec![6, 6], vec![1, 1], vec![1], vec![1, 6]];
        let run = |answers: &[(String, String)]| step_surprise(&statics, &st, "a", &crate::terrain::Terrain::absent(), &[], answers,
            Seams { rules_epoch: 199, human_seats: 1 << 1, ..v36() }, &faces);
        let first = run(&[]);
        let SurpriseStep::NeedChoice { id, options, wounds, .. } = first else { panic!("expected the allocation, got {first:?}") };
        assert_eq!((id.as_str(), options.len(), wounds), ("wound_alloc:morale:b:0", 2, 1));
        let left = |option: &str| {
            let step = run(&[(id.clone(), option.into())]);
            let SurpriseStep::Done { state, .. } = step else { panic!("{option}: {step:?}") };
            state.kits[2].iter().map(|k| k.equipment).collect::<Vec<_>>()
        };
        assert_eq!(left("auto").len(), 1);
        assert_ne!(left(&options[0]), left(&options[1]), "the picked model falls");
    }

    /// surprise_board with a second enemy in reach: "bh" (one model) 4" on the other side of "a"; "b" has three models.
    fn two_foes_in_reach() -> (State, Vec<UnitStatic>) {
        let (mut st, mut statics) = surprise_board(4.0, 3, 1);
        st.alive[3] = 1;
        st.wounds[3] = vec![1];
        st.positions[3] = vec![[-4.0 * crate::IN2M, 0.0, 0.0]];
        Rc::make_mut(&mut st.radii)[3] = vec![crate::IN2M];
        statics[3] = UnitStatic { name: "bh".into(), model_count: 1, wounds_max: vec![1], ctx: statics[2].ctx, ..Default::default() };
        (st, statics)
    }

    const PICK: &str = "tag_target:a:Surprise Attack";

    /// Army books 3.6.1, Surprise Attack: the bearer's owner names the unit it strikes, before the dice, from epoch 199.
    #[test]
    fn the_owner_picks_who_the_burst_strikes() {
        let (st, statics) = two_foes_in_reach();
        let faces = [vec![6, 6], vec![1, 1], vec![6], vec![6]];
        let run = |rules_epoch: u32, offered: bool, answer: Option<&str>, faces: &[Vec<u8>]| {
            let offers: Vec<String> = offered.then(|| PICK.to_string()).into_iter().collect();
            let answers: Vec<(String, String)> = answer.map(|o| (PICK.to_string(), o.to_string())).into_iter().collect();
            step_surprise(&statics, &st, "a", &crate::terrain::Terrain::absent(), &offers, &answers, Seams { rules_epoch, ..v36() }, faces)
        };
        let now = crate::acts::EPOCH_199_MARK_GRANTS;
        let first = run(now, true, None, &[]);
        let SurpriseStep::NeedChoice { id, options, owner, lines, .. } = first else { panic!("the owner is asked before the dice: {first:?}") };
        assert_eq!((id.as_str(), options, owner.as_str()), (PICK, vec!["max:1".to_string(), "b".into(), "bh".into()], "a"));
        assert!(lines.is_empty(), "{lines:?}");
        let struck = |rules_epoch, offered, answer| {
            for n in 0..=faces.len() {
                if let SurpriseStep::Done { state, lines, .. } = run(rules_epoch, offered, answer, &faces[..n]) {
                    let said = lines.iter().find(|l| l.rule == "surprise_attack").map(|l| l.text.clone()).unwrap_or_default();
                    return (state.alive[2], state.alive[3], said);
                }
            }
            panic!("no end: {:?}", run(rules_epoch, offered, answer, &faces));
        };
        let plain = "Surprise Attack: a strikes unawares \u{2014} 2 of 2 dice hit (AP(1))";
        assert_eq!(struck(now, true, Some("bh")), (3, 0, format!("{plain} on bh (picked by the owner)")), "the smaller unit, as picked");
        assert_eq!(struck(now, true, Some("auto")), (1, 1, format!("{plain} on b (automatic)")), "no answer: the unit with the most models");
        assert_eq!(struck(now, false, None), (1, 1, plain.to_string()), "nobody to ask: the computer's pick as before");
        assert_eq!(struck(now - 1, true, None), (1, 1, plain.to_string()), "recorded games ask nothing");
        for wrong in ["ah", "zz", "b,bh"] {
            let step = run(now, true, Some(wrong), &[]);
            assert!(matches!(&step, SurpriseStep::Refused(why) if why.starts_with("Surprise Attack")), "{wrong}: {step:?}");
        }
    }

    #[test]
    fn one_foe_in_reach_is_no_question_for_the_burst() {
        let (st, statics) = surprise_board(4.0, 3, 1);
        let step = step_surprise(&statics, &st, "a", &crate::terrain::Terrain::absent(), &[PICK.to_string()], &[],
            Seams { rules_epoch: crate::acts::EPOCH_199_MARK_GRANTS, ..v36() }, &[]);
        assert!(matches!(step, SurpriseStep::NeedRoll { kind: "surprise", .. }), "{step:?}");
    }

    /// The burst inside an activation asks the same question at the same place and strikes the same unit as the standalone one.
    #[test]
    fn the_burst_of_an_activation_asks_its_owner_too() {
        use crate::activation::{step_activation, ActStep, Input};
        let (st, statics) = two_foes_in_reach();
        let seams = Seams { rules_epoch: crate::acts::EPOCH_199_MARK_GRANTS, ..v36() };
        let run = |answer: &str, faces: &[Vec<u8>]| {
            let mut t = vec![Input::Begin, Input::Paid { start: true, dangerous: true, beats: true, surprise: false, pre_melee: [0, 0], wounds_start: None, bounding_in: 0.0.into() },
                Input::Intent { kind: crate::sim::HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None },
                Input::Choice { id: PICK.into(), option: answer.into() }];
            t.extend(faces.iter().cloned().map(Input::Faces));
            step_activation(&statics, &st, "a", &crate::terrain::Terrain::default(), seams, &t, true)
        };
        let first = run("", &[]);
        let ActStep::NeedChoice { id, options, .. } = &first else { panic!("asked before the dice: {first:?}") };
        assert_eq!((id.as_str(), options.len()), (PICK, 3));
        let ActStep::Done { state, lines, .. } = run("bh", &[vec![6, 6], vec![1, 1]]) else { panic!("resolves") };
        assert_eq!((state.alive[2], state.alive[3]), (3, 0));
        assert!(lines.iter().any(|l| l.text.ends_with("on bh (picked by the owner)")), "{lines:?}");
    }

    /// The table offers the question only where a burst is still open, keyed on its bearer; the core writes the card.
    #[test]
    fn the_core_names_the_bursts_that_are_open_and_writes_their_card() {
        let (mut st, mut statics) = two_foes_in_reach();
        let ids = |st: &State, statics: &[UnitStatic], rules_epoch| crate::sim::open_pick_ids(statics, st, 0, Seams { rules_epoch, ..v36() });
        let now = crate::acts::EPOCH_199_MARK_GRANTS;
        assert_eq!(ids(&st, &statics, now), vec![PICK.to_string()]);
        assert!(ids(&st, &statics, now - 1).is_empty(), "recorded games offer nothing");
        let card = crate::sim::pick_card(&statics, &st, PICK, 1).expect("a card");
        assert_eq!((card.title.as_str(), card.text.as_str(), card.ok, card.cancel, card.name.as_str()),
            ("Surprise Attack", "{unit}'s Surprise Attack: check 1 enemy unit.", "Pick", "Automatic", "Surprise Attack target"));
        // A joined Hero with the rule strikes on its own, so it asks on its own.
        statics[1] = UnitStatic { surprise_attack: statics[0].surprise_attack.clone(), ..statics[1].clone() };
        st.alive[1] = 1;
        st.positions[1] = vec![[0.0, 0.0, 1.5 * crate::IN2M]];
        Rc::make_mut(&mut st.radii)[1] = vec![crate::IN2M];
        st.wounds[1] = vec![1];
        st.attached = Rc::new(vec![vec![1], vec![], vec![], vec![]]);
        st.attached_to = Rc::new(vec![None, Some(0), None, None]);
        assert_eq!(ids(&st, &statics, now), vec![PICK.to_string(), "tag_target:ah:Surprise Attack".to_string()]);
        let open = ids(&st, &statics, now);
        let run = |answers: &[(String, String)], faces: &[Vec<u8>]| step_surprise(&statics, &st, "a", &crate::terrain::Terrain::absent(),
            &open, answers, Seams { rules_epoch: now, ..v36() }, faces);
        let mut answers = vec![(open[0].clone(), "bh".to_string())];
        let second = run(&answers, &[vec![1, 1]]);
        let SurpriseStep::NeedChoice { id, owner, .. } = &second else { panic!("the Hero's own question: {second:?}") };
        assert_eq!((id.as_str(), owner.as_str()), (open[1].as_str(), "ah"));
        answers.push((open[1].clone(), "b".into()));
        let SurpriseStep::Done { lines, .. } = run(&answers, &[vec![1, 1], vec![1, 1]]) else { panic!("resolves") };
        let said: Vec<&str> = lines.iter().filter(|l| l.rule == "surprise_attack").filter_map(|l| l.text.split_once(" on ")).map(|(_, whom)| whom).collect();
        assert_eq!(said, ["bh (picked by the owner)", "b (picked by the owner)"]);
        st.surprise_attack_used[0] = true;
        assert_eq!(ids(&st, &statics, now), vec!["tag_target:ah:Surprise Attack".to_string()], "a spent burst asks nothing");
    }

    /// R5: the standalone burst equals the in-activation burst (`[Begin, Paid { surprise: false }, Hold]`) on the same faces:
    /// the same Surprise Attack lines and the same target state.
    #[test]
    fn the_standalone_burst_equals_the_in_activation_burst() {
        use crate::activation::{step_activation, ActStep, Input};
        let (st, statics) = surprise_board(4.0, 3, 1);
        let seams = Seams { rules_epoch: crate::acts::CURRENT_RULES_EPOCH, ..v36() };
        for faces in [vec![vec![6, 6], vec![1, 1], vec![6]], vec![vec![1, 2], vec![1]], vec![vec![6, 1], vec![6]]] {
            let SurpriseStep::Done { state: alone, lines: alone_lines, .. } = step_surprise(&statics, &st, "a", &crate::terrain::Terrain::absent(), &[], &[], seams, &faces)
            else { panic!("{faces:?}: standalone not done") };
            let mut t = vec![Input::Begin, Input::Paid { start: true, dangerous: true, beats: true, surprise: false, pre_melee: [0, 0], wounds_start: None, bounding_in: 0.0.into() },
                Input::Intent { kind: crate::sim::HOLD, shoot: None, split: None, charge: None, no_step: false, no_defender_step: false, teleport: None }];
            t.extend(faces.iter().cloned().map(Input::Faces));
            let ActStep::Done { state: act, lines: act_lines, .. } = step_activation(&statics, &st, "a", &crate::terrain::Terrain::default(), seams, &t, true)
            else { panic!("{faces:?}: activation not done") };
            let burst = |l: &[LogLine]| l.iter().filter(|l| l.rule == "surprise_attack" || l.text.contains("Surprise Attack")).map(|l| l.text.clone()).collect::<Vec<_>>();
            assert_eq!(burst(&alone_lines), burst(&act_lines), "{faces:?}");
            assert_eq!((alone.alive[2], alone.wounds[2].clone(), alone.shaken[2]), (act.alive[2], act.wounds[2].clone(), act.shaken[2]), "{faces:?}");
        }
    }


    #[test]
    fn a_lethal_trap_in_the_standalone_step_says_the_handover_line_once() {
        for picked in [false, true] {
            let (mut st, statics) = trap_board(2, 1, 4, false, false);
            let mut list = st.profiles.list.clone();
            list[0].special_rules = vec!["Caster Group".into()];
            let index = st.profiles.index.clone();
            st.profiles = Rc::new(crate::state::Profiles { list, index });
            st.model_numbers = vec![vec![3, 5], vec![], vec![], vec![]];
            st.caster_bearer = vec![Some(0), None, None, None];
            st.caster_committed = vec![true, false, false, false];
            st.casts = vec![2, 0, 0, 0];
            st.command_epoch = crate::acts::PENDING_EPOCH_CASTER_GROUP;
            let seams = Seams { rules_epoch: crate::acts::PENDING_EPOCH_CASTER_GROUP, ..Default::default() };
            let args = EffectHitsArgs { name: "Trap".into(), mission_trap: false, hits: 1, human_owner: picked, protection: None, ..Default::default() };
            let mut step = step_effect_hits(&statics, &st, "a", &args, seams, &[vec![1]], None).0;
            if let EffectStep::NeedChoice { id, .. } = &step {
                assert!(picked, "only the human owner is asked: {step:?}");
                assert_eq!(id, "wound_alloc:effect:a:0");
                step = step_effect_hits(&statics, &st, "a", &args, seams, &[vec![1]], Some("slot:0")).0;
            }
            let EffectStep::Done { lines, .. } = step else { panic!("picked {picked}: {step:?}") };
            assert_eq!(lines.iter().filter(|l| l.rule == "Caster Group"
                && l.text == "Caster Group: u - model 3 fell, model 5 takes over with 2 spell tokens.").count(), 1,
                "picked {picked}: {:?}", lines.iter().map(|l| (&l.rule, &l.text)).collect::<Vec<_>>());
        }
    }

    #[test]
    fn a_lethal_surprise_attack_in_the_standalone_step_retires_the_pool_once() {
        for offered in [false, true] {
            let (mut st, statics) = surprise_board(4.0, 1, 1);
            let mut list = st.profiles.list.clone();
            list[2].special_rules = vec!["Caster Group".into()];
            let index = st.profiles.index.clone();
            st.profiles = Rc::new(crate::state::Profiles { list, index });
            st.model_numbers = vec![vec![], vec![], vec![5], vec![]];
            st.caster_bearer = vec![None, None, Some(0), None];
            st.caster_committed = vec![false, false, true, false];
            st.casts = vec![0, 0, 2, 0];
            st.command_epoch = crate::acts::PENDING_EPOCH_CASTER_GROUP;
            let seams = Seams { rules_epoch: crate::acts::PENDING_EPOCH_CASTER_GROUP, ..Default::default() };
            let faces = [vec![6, 6], vec![1, 1]];
            let id = "wound_alloc:a:b:surprise".to_string();
            let offers = if offered { vec![id.clone()] } else { Vec::new() };
            let answers = if offered { vec![(id.clone(), "slot:0".to_string())] } else { Vec::new() };
            let step = step_surprise(&statics, &st, "a", &crate::terrain::Terrain::absent(), &offers, &answers, seams, &faces);
            let SurpriseStep::Done { lines, .. } = step else { panic!("offered {offered}: {step:?}") };
            assert_eq!(lines.iter().filter(|l| l.rule == "Caster Group"
                && l.text.contains("model 5 fell") && l.text.contains("retired")).count(), 1,
                "offered {offered}: {:?}", lines.iter().map(|l| (&l.rule, &l.text)).collect::<Vec<_>>());
        }
    }
}
