//! Standalone non-activation effect resolvers (`one-core-effects`):
//! Trap (`D6+1` hits) and generic effect hit pools routed through `sim::tray_effect_hits`,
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
    pub hits_dice: String,
    pub hits: i64,
    pub ap: i64,
    pub melee_defense: bool,
    pub human_owner: bool,
}

impl Default for EffectHitsArgs {
    fn default() -> Self {
        Self {
            name: "Trap".into(),
            hits_dice: "d6+1".into(),
            hits: 0,
            ap: 0,
            melee_defense: true,
            human_owner: false,
        }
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
    let resolve = |tray: &mut Tray| {
        if args.human_owner {
            tray.offer_wound_alloc(choice_id.clone(), parsed_choice.clone());
        }
        let mut next = state.clone();
        let (shot, wounds, spent) = crate::sim::tray_effect_hits(
            statics,
            &mut next,
            ti,
            &args.name,
            &args.hits_dice,
            args.hits,
            args.ap,
            args.melee_defense,
            &choice_id,
            seams,
            tray,
        );
        *reached.borrow_mut() = tray.feed().map(|f| f.wound_choices.clone()).unwrap_or_default();
        (next, shot, wounds, spent)
    };
    match step_with(supplied, resolve, |(_, s, _, _)| &s.rolls) {
        Step::NeedRoll { index, faces, kind, count, target, owner, lines, landings, .. } => (
            EffectStep::NeedRoll { index, faces, kind, count, target, owner, lines, landings },
            None,
        ),
        Step::Refused { reason, .. } => (EffectStep::Refused(reason), None),
        Step::Done((next, _shot, wounds, spent), lines, landings) => {
            for c in reached.into_inner() {
                if let Some((_at, options, owner)) = c.reached {
                    if let Some(bad) = c.bad {
                        return (
                            EffectStep::Refused(format!("slot:{bad} is not an option of {}", c.id)),
                            None,
                        );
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
            attackers: false, once: true, game: false, name: Rc::from("Regen Blessing"),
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
}
