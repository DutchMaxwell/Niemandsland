//! Shaken recovery for AoF: Regiments (Advanced Rules v3.6.1 p.12).

use super::{placed_chain_len, rule_on, BlockPose, Category, LogLine, Seams, State, Tray, UnitStatic, INCHES_TO_METERS, PLACED_OFF_POSE_IN};
use std::borrow::Cow;
use std::f64::consts::{PI, TAU};

use crate::acts::PENDING_EPOCH_AOFR_SHAKEN_PIVOT;
use crate::dice::ShootResult;
use crate::regiment::{block, Block};
use crate::regiment_face::face_nearest;
use crate::regiment_move::MOVE_TURN_RAD;
use crate::sim::post_melee_block::turned;
use crate::terrain::Terrain;

pub(super) fn block_at(state: &State, u: usize, epoch: u32) -> Option<Block> {
    if !rule_on(epoch, PENDING_EPOCH_AOFR_SHAKEN_PIVOT) {
        return None;
    }
    block(state, u)
}

/// Owner answer `pivot:<signed degrees>`. Zero keeps the current facing.
pub(super) fn pivot_id(unit: &str) -> String {
    format!("shaken_pivot:{unit}")
}

/// The degrees a player turned a Shaken block by hand, as its pivot takes them (Advanced Rules v3.6.1 p.8, p.12): about
/// its own centre, at most 90, to a legal end, every model (`placed`; empty = the pose alone) where that turn puts it.
/// `Err` is the player's reason: anything else is no pivot, and a Shaken unit does nothing else.
pub(super) fn turn_by_hand(state: &State, u: usize, name: &str, pose: BlockPose, (placed, trails): (&[[f64; 3]], &[Vec<[f64; 2]>]), seams: Seams,
                           terrain: &Terrain) -> Result<f64, String> {
    let only = || format!("{name} is Shaken: it may only turn on the spot, up to 90 degrees.");
    let Some(from) = block_at(state, u, seams.rules_epoch) else { return Err(only()) };
    let deg = ((pose.facing_rad - from.facing_rad + PI).rem_euclid(TAU) - PI).to_degrees();
    let deg = (deg * 10.0).round() / 10.0; // the table's yaw is single precision
    let ((s, c), deep, slack) = (pose.facing_rad.sin_cos(), from.half_extents[1], PLACED_OFF_POSE_IN * INCHES_TO_METERS);
    let away = (pose.anchor[0] - s * deep - from.centre[0]).hypot(pose.anchor[2] - c * deep - from.centre[2]);
    if away > slack || deg.abs() > MOVE_TURN_RAD.to_degrees() {
        return Err(only());
    }
    // no turn and no walked way moves nothing: where the block stands is not judged anew (deployment can leave one over
    // the edge or on a unit)
    let next = if deg == 0.0 && !trails.iter().any(|w| super::walked(w)) { Cow::Borrowed(state) } else { Cow::Owned(turned(state, u, name, from.facing_rad + deg.to_radians(), seams, terrain)?) };
    let heroes = state.attached[u].iter().filter(|_| seams.hero_attach && placed.len() == placed_chain_len(state, u));
    let want: Vec<&[f64; 3]> = std::iter::once(&u).chain(heroes).flat_map(|&m| &next.positions[m]).collect();
    let astray = placed.len() != want.len() || placed.iter().zip(want).any(|(a, b)| (a[0] - b[0]).hypot(a[2] - b[2]) > slack);
    if !placed.is_empty() && astray {
        return Err(only());
    }
    Ok(deg)
}

/// Resolve once, immediately before the idle activation clears Shaken.
pub(crate) fn recover(
    state: &mut State,
    u: usize,
    profile: &UnitStatic,
    ground: Option<&Terrain>,
    seams: Seams,
    mut dice: Option<(&mut Tray, &mut ShootResult)>,
) {
    let Some(from) = block_at(state, u, seams.rules_epoch) else { return };
    let owner = &state.roster.keys[u];
    let id = pivot_id(owner);
    let answer = dice.as_mut().and_then(|(tray, _)| tray.reach_free(&id, owner));
    let answered = answer.is_some();
    // Immobile (p.16) does not stop it: a turn on the spot is not movement, as on a Hold.
    let (bare, limit) = (Terrain::default(), MOVE_TURN_RAD.to_degrees());
    let ground = ground.unwrap_or(&bare);
    let facing = if let Some(value) = answer {
        let turn = value.strip_prefix("pivot:").and_then(|s| s.parse::<f64>().ok());
        let Some(deg) = turn.filter(|d| d.abs() <= limit) else {
            if let Some((tray, _)) = dice {
                tray.refuse_free(&id, format!("Shaken requires pivot:<degrees> between -{limit} and {limit}."));
            }
            return;
        };
        if deg == 0.0 {
            return;
        }
        from.facing_rad + deg.to_radians()
    } else {
        // AI layer: toward the nearest living enemy, as after a melee; no turn when none is left or the end is not legal.
        let Some(to) = face_nearest(state, u, &profile.name, limit, seams, ground) else { return };
        to.facing_rad
    };
    // The turn must end on a legal place and never leave the table: the owner hears why not, the computer stays.
    let next = match turned(state, u, &profile.name, facing, seams, ground) {
        Ok(next) => next,
        Err(why) => {
            if let Some((tray, _)) = dice.filter(|_| answered) {
                tray.refuse_free(&id, why);
            }
            return;
        }
    };
    state.regiment[u] = next.regiment[u];
    for member in std::iter::once(u).chain(state.attached[u].clone().into_iter().filter(|_| seams.hero_attach)) {
        state.positions[member] = next.positions[member].clone();
    }
    if let Some((tray, shot)) = dice {
        let deg = ((facing - from.facing_rad).to_degrees() * 10.0).round() / 10.0;
        let text = format!("Shaken: {} turns {deg} degrees and stays idle", profile.name);
        tray.say(|| LogLine {
            rule: "shaken",
            category: Category::Movement,
            side: state.player[u],
            text: text.clone(),
            detail: None,
        });
        shot.log.push(text);
        crate::sim::land_block(state, u, tray); // the table's tray turns with its models
    }
}
