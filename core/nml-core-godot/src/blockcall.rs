//! Regiment path preview. The table exchanges front midpoints in metres and absolute Godot yaw in radians.
//! The core works in centre poses. The returned accepted trace can be sent back unchanged on the next pickup.
use crate::{actcall, plain};
use godot::prelude::*;
use nml_core::{activation::BlockPose, regiment::{block, ranks, turned_with, turns, walked, Block}, regiment_move::{trace::preview, Mode, Pose},
    state::State, terrain::Terrain, unit::UnitStatic};

fn front(b: Block, p: Pose) -> VarDictionary {
    let end = Block { centre: p.centre, facing_rad: p.facing_rad, ..b };
    let [x, y, z] = end.to_world([0., b.half_extents[1]]);
    vdict! { "anchor" => Vector3::new(x as f32, y as f32, z as f32), "facing" => p.facing_rad }
}

fn centre(b: Block, p: BlockPose) -> Option<Pose> {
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
    let trace = spec.get("trace").filter(|v| v.get_type() == VariantType::ARRAY).ok_or("trace needs an array")?;
    let kept = plain::any_array(&trace).iter_shared().map(actcall::block_pose).collect::<Option<Vec<_>>>().ok_or("invalid block pose")?;
    // the block is read as deep as its pivot was made: a model lost since then changes no leg of the walk
    let held = walked(state, u, turned_with(state, u, &kept));
    let state = held.as_ref();
    let b = block(state, u).ok_or("not a regiment block")?;
    let mode = match string("mode").as_deref() {
        Some("hold") => Mode::Hold,
        Some("advance") => Mode::Advance,
        Some("rush") => Mode::Rush,
        Some("charge") => Mode::Charge,
        _ => return Err("unknown movement mode"),
    };
    let rolled = spec.get("bounding_in").map_or(0.0, |v| plain::num(&v));
    let half = spec.get("half_m").and_then(|v| v.try_to::<Vector2>().ok()).ok_or("half_m needs a Vector2")?;
    let named: Vec<Option<u8>> = kept.iter().map(|p| p.ranks).collect();
    let poses = kept.into_iter().map(|p| centre(b, p)).collect::<Option<Vec<_>>>().ok_or("invalid block pose")?;
    let target = if spec.contains_key("target") {
        let name = string("target").ok_or("unknown unit or target")?;
        Some(nml_core::activation::Drop::default().against(state, &name, seams).target.ok_or("unknown unit or target")?)
    } else { None };
    let out = preview(state, u, statics, terrain, [half.x as f64, half.y as f64], mode, rolled, &poses, target, seams)?;
    // each row answers with the depth it was judged with: the one it names, else this reading's (a charge's end too)
    let read_with = ranks(state, u);
    let deep = |mut pose: VarDictionary, own: Option<u8>| {
        if let Some(n) = own.or(read_with) { pose.set("ranks", i64::from(n)); }
        pose
    };
    let accepted = out.accepted.iter().enumerate()
        .map(|(i, &p)| deep(front(b, p), named.get(i).copied().flatten()).to_variant()).collect::<VarArray>();
    let other = out.target_pose.and_then(|p| Some(front(block(state, target?)?, p)));
    Ok(vdict! {
        "ok" => out.reason.is_none(), "reason" => out.reason.as_deref().unwrap_or(""),
        // whether the accepted way turns the block: what a later drop reads its ranks by
        "turned" => out.accepted.iter().any(|p| turns(state, u, p.facing_rad)),
        "accepted" => &accepted, "pose" => &deep(front(b, out.pose), None), "target_pose" => &other.map_or_else(Variant::nil, |d| d.to_variant()),
        "spent_in" => out.spent_in, "left_in" => out.left_in, "spent_rad" => out.spent_rad, "left_rad" => out.left_rad,
    })
}
