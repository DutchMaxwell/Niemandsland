//! AoF: Regiments, the step of a block whose enemy is gone after a melee (Advanced Rules v3.6.1, p.11; spec RG-24, RG-24b):
//! its owner names the pose, the computer turns toward the nearest living enemy, and `post_melee_block` judges both.

use std::f64::consts::{PI, TAU};

use super::post_melee_block::post_melee_block;
use super::*;
use crate::regiment::Block;
use crate::regiment_face::face_nearest;
use crate::regiment_move::Pose;

/// How far the computer turns after a melee (degrees).
const FACE_LIMIT_DEG: f64 = 180.0;
/// Our slack below which an answer did not turn (degrees) or did not move (inches): the table sends rounded numbers, and a
/// move that turned by the last digit would be refused as both.
const SAME_DEG: f64 = 0.1;
const SAME_IN: f64 = 0.01;

/// The owner's answer `pose:<facing rad>;<anchor x>,<anchor z>` (world metres) as a pose of block `b`; `None` = no such answer.
pub(super) fn pose_of(b: &Block, answer: &str) -> Option<Pose> {
    let (facing, anchor) = answer.strip_prefix("pose:")?.split_once(';')?;
    let (x, z) = anchor.split_once(',')?;
    let number = |v: &str| v.trim().parse::<f64>().ok().filter(|v| v.is_finite());
    let (facing_rad, x, z) = (number(facing)?, number(x)?, number(z)?);
    let (s, c) = facing_rad.sin_cos();
    let centre = [x - s * b.half_extents[1], b.centre[1], z - c * b.half_extents[1]];
    let turn = (facing_rad - b.facing_rad + PI).rem_euclid(TAU) - PI;
    let away = (centre[0] - b.centre[0]).hypot(centre[2] - b.centre[2]) / IN2M;
    Some(Pose { centre: if away < SAME_IN { b.centre } else { centre }, facing_rad: if turn.abs().to_degrees() < SAME_DEG { b.facing_rad } else { facing_rad } })
}

/// The owner's own answer to question `id`; `None` = the computer's block, no question here, or the owner leaves it to the core.
fn asked(next: &State, (winner, si): (usize, usize), (id, owner): (&str, &str), tray: &mut Tray) -> Option<String> {
    let choice = tray.feed()?.free_choices.iter().find(|c| c.id == id)?;
    if choice.answer.as_deref() == Some("auto") {
        return None;
    }
    if winner == si {   // the defender already landed at pile-in
        land_melee_positions(next, si, tray);
    }
    tray.reach_free_hinted(id, owner, ["3", "consolidate", "block"].map(String::from).to_vec())
}

/// Takes the step of block `b` (unit `winner`, called `name`; `si` = the unit whose activation this is).
#[allow(clippy::too_many_arguments)]
pub(super) fn take(statics: &[UnitStatic], next: &mut State, t: &Terrain, (winner, si): (usize, usize), b: &Block, question: (&str, &str),
                   name: &str, seams: Seams, mut dice: Option<(&mut Tray, &mut ShootResult)>) {
    let answer = dice.as_mut().and_then(|(tray, _)| asked(next, (winner, si), question, tray));
    let to = match &answer {
        Some(a) => pose_of(b, a).ok_or_else(|| format!("{a} is no place for a block (pose:<facing>;<x>,<z>)")),
        None => Ok(face_nearest(next, winner, name, FACE_LIMIT_DEG, seams, t).unwrap_or(Pose::from(b))),
    };
    let step = to.and_then(|to| post_melee_block(next, winner, name, to, seams, t).map(|(cand, lines)| (cand, lines, to.centre != b.centre)));
    let (cand, mut lines, moved) = match (step, dice.as_mut()) {
        (Ok(step), _) => step,
        (Err(why), Some((tray, _))) if answer.is_some() => return tray.refuse_free(question.0, why),
        (Err(why), _) => (next.clone(), vec![format!("Consolidation: {why}")], false),   // the computer's Immobile block
    };
    if lines.is_empty() {
        lines.push(format!("Consolidation: {name} stays as it stands"));
    }
    if let Some((tray, shot)) = dice.as_mut() {
        for line in &lines {
            say_melee(tray, next.player[winner], line.clone());
        }
        shot.log.extend(lines);
    }
    let changed = cand.regiment[winner] != next.regiment[winner];
    // A turn reads no ground on its way (p.8) and is no move; a move tests Dangerous ground and counts as one, for the
    // "has not moved" rules only in the unit's own activation.
    let mut n = 0;
    if moved {
        if let Some((_, shot)) = dice.as_mut() {
            n = dangerous_dice(statics, next, &cand, winner, seams, None, Cover::Board(t), shot, true);
        }
    }
    *next = cand;
    if moved {
        let own = next.act_moved_round.clone();
        stamp_moved(next, winner, seams.hero_attach, seams.rules_epoch);
        if winner != si && !next.attached[si].contains(&winner) {
            next.act_moved_round = own;
        }
    }
    if let Some((tray, shot)) = dice {
        if changed {
            land_block(next, winner, tray);   // before the wounds of its Dangerous test, which name the new spots
        }
        late_move::take(statics, next, winner, n, Cover::Board(t), seams, tray, shot);
    }
}
