//! Regiment path preview. The table exchanges front midpoints in metres and absolute Godot yaw in radians.
//! The core works in centre poses. The returned accepted trace can be sent back unchanged on the next pickup.
use crate::{actcall, plain};
use godot::prelude::*;
use nml_core::{regiment::{block, Block}, regiment_move::{trace::preview, Mode, Pose}, state::State, terrain::Terrain, unit::UnitStatic};

fn front(b: Block, p: Pose) -> VarDictionary {
    let end = Block { centre: p.centre, facing_rad: p.facing_rad, ..b };
    let [x, y, z] = end.to_world([0., b.half_extents[1]]);
    vdict! { "anchor" => Vector3::new(x as f32, y as f32, z as f32), "facing" => p.facing_rad }
}

fn centre(b: Block, value: Variant) -> Option<Pose> {
    let p = actcall::block_pose(value)?;
    let [x, y, z] = p.anchor;
    let (s, c) = p.facing_rad.sin_cos();
    let d = b.half_extents[1];
    (p.facing_rad.is_finite() && p.anchor.iter().all(|v| v.is_finite())).then_some(Pose {
        centre: [x - d * s, y, z - d * c], facing_rad: p.facing_rad,
    })
}

pub fn path(statics: &[UnitStatic], state: &State, terrain: &Terrain, seams: nml_core::io::Seams, spec: &VarDictionary) -> Result<VarDictionary, &'static str> {
    let string = |key: &str| spec.get(key).and_then(|v| v.try_to::<GString>().ok()).map(|s| s.to_string());
    let id = |key: &str| string(key).and_then(|s| state.roster.index.get(&s).copied()).ok_or("unknown unit or target");
    let u = id("unit")?;
    let b = block(state, u).ok_or("not a regiment block")?;
    let mode = match string("mode").as_deref() {
        Some("hold") => Mode::Hold,
        Some("advance") => Mode::Advance,
        Some("rush") => Mode::Rush,
        Some("charge") => Mode::Charge,
        _ => return Err("unknown movement mode"),
    };
    let al = nml_core::activation::allowance(statics, state, u, seams, terrain);
    // As on a drop, include the inches rolled at activation start once for the whole trace.
    let rolled = spec.get("bounding_in").map_or(0.0, |v| plain::num(&v));
    let band = match mode {
        Mode::Hold => 0.,
        Mode::Advance => al.advance + rolled,
        Mode::Rush => al.rush + rolled,
        Mode::Charge => al.charge + rolled,
    };
    let half = spec.get("half_m").and_then(|v| v.try_to::<Vector2>().ok()).ok_or("half_m needs a Vector2")?;
    let trace = spec.get("trace").filter(|v| v.get_type() == VariantType::ARRAY).ok_or("trace needs an array")?;
    let poses = plain::any_array(&trace).iter_shared().map(|v| centre(b, v)).collect::<Option<Vec<_>>>().ok_or("invalid block pose")?;
    let holds = spec.get("target_holds").map(|v| v.try_to::<bool>()).transpose().map_err(|_| "target_holds needs a bool")?;
    let target = if spec.contains_key("target") {
        let v = id("target")?;
        Some((v, holds.unwrap_or(false) || statics[state.roster.profile[v]].unmovable))
    } else { None };
    let out = preview(state, u, &statics[state.roster.profile[u]], terrain, [half.x as f64, half.y as f64], mode, band, &poses, target)?;
    let accepted = out.accepted.iter().map(|&p| front(b, p).to_variant()).collect::<VarArray>();
    let other = out.target_pose.and_then(|p| Some(front(block(state, target?.0)?, p)));
    Ok(vdict! {
        "ok" => out.reason.is_none(), "reason" => out.reason.as_deref().unwrap_or(""),
        "accepted" => &accepted, "pose" => &front(b, out.pose), "target_pose" => &other.map_or_else(Variant::nil, |d| d.to_variant()),
        "spent_in" => out.spent_in, "left_in" => out.left_in, "spent_rad" => out.spent_rad, "left_rad" => out.left_rad,
    })
}
