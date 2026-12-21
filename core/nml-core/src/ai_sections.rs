//! The solo opponent's activation order by deployment-edge sections (GF / AoF Advanced Rulebook v3.6.0, GF: Firefight /
//! AoF: Skirmish Advanced Rules v3.6.1, Solo & Co-op "Activation Order"): the AI's deployment-zone edge is split into
//! three sections numbered 1-3; on the AI's turn a D3 picks the section, a section without an eligible unit passes to
//! the next section with one going clockwise, and a die picks the unit within the section. Live from
//! `acts::PENDING_EPOCH_AI_ACTIVATION_SECTIONS`; the table asks it only at or above that epoch.
//!
//! Conventions where the books are silent:
//! - The sections are three equal strips across the full table depth. A unit's section comes from its unit centre
//!   projected onto the edge, `t` in [0, 1] from the AI's left end: `clamp(floor(3 t), 0, 2)` (half-open, far end closed).
//! - Section 1 is the AI's left as it faces the table, 3 its right.
//! - Clockwise is as seen from above: along the AI's own edge it runs from its right toward its left, so 3 -> 2 -> 1 -> 3.

use crate::rng::GodotRng;

/// The number of sections along the AI's deployment-zone edge (the books: "three different sections").
pub const SECTION_COUNT: usize = 3;

/// One eligible AI unit: its centre on the table in metres (table centred on the origin) and whether the AI layer prefers
/// it within its section (a free choice the die then honours: the die only picks among the preferred units when some,
/// but not all, of the section's units are preferred).
#[derive(Debug, Clone, PartialEq, serde::Deserialize)]
pub struct SectionUnit {
    pub id: String,
    pub x_m: f64,
    pub z_m: f64,
    #[serde(default)]
    pub prefer: bool,
}

/// The question: the AI's deployment edge (`neg_z`, `pos_z`, `neg_x` or `pos_x`), the table in metres and the pool.
#[derive(Debug, Clone, PartialEq, serde::Deserialize)]
pub struct SectionQuery {
    pub edge: String,
    pub w_m: f64,
    pub d_m: f64,
    pub units: Vec<SectionUnit>,
}

/// The answer: the eligible units per section, the D3 face, the section used after the clockwise fallback (both 1-3),
/// the die face and the drawn unit (its index into `units`).
#[derive(Debug, Clone, PartialEq)]
pub struct SectionPick {
    pub sizes: [usize; SECTION_COUNT],
    pub rolled: i64,
    pub used: i64,
    pub die: i64,
    pub picked: usize,
    /// How many units the die ran over (the used section, or its preferred units).
    pub drawn_from: usize,
}

/// The slack added to `3 t` before it is floored, in sections. The table hands positions and the table size as Godot's
/// float32 (`Vector3`, `Vector2`): a centre placed exactly on a third boundary arrives a hair below it (8" = 0.2032 m is
/// stored as 0.20319999...) and would floor into the section before. Measured over every whole-inch edge from 12" to
/// 120", with the table size built from inches or from feet as the table builds it, the shortfall is at most 5.1e-8 of
/// a section. 1e-6 covers that about twenty times over and is 0.4 micrometres on a 16" section, so a centre on the
/// boundary falls in the section its exact value floors to, while a centre one micrometre short of it does not.
const FLOAT32_SECTION_TOLERANCE: f64 = 1e-6;

/// The section (0 = the AI's left) of a point at `(x_m, z_m)` for an AI on `edge`, or `None` for an unknown edge.
pub fn section_of(edge: &str, w_m: f64, d_m: f64, x_m: f64, z_m: f64) -> Option<usize> {
    // Facing into the table from its edge, the AI's left runs toward: neg_z -> +x, pos_z -> -x, neg_x -> -z, pos_x -> +z.
    let (along, len) = match edge {
        "neg_z" => (-x_m, w_m),
        "pos_z" => (x_m, w_m),
        "neg_x" => (z_m, d_m),
        "pos_x" => (-z_m, d_m),
        _ => return None,
    };
    if len <= 0.0 {
        return None;
    }
    let t = along / len + 0.5;
    Some(((SECTION_COUNT as f64 * t + FLOAT32_SECTION_TOLERANCE).floor().max(0.0) as usize).min(SECTION_COUNT - 1))
}

/// The pick: a D3 off `rng`, the clockwise walk without another roll, then one die over the used section's units.
/// `None` (and no draw) for an unknown edge, a table without length or an empty pool.
pub fn pick(q: &SectionQuery, rng: &mut GodotRng) -> Option<SectionPick> {
    if q.units.is_empty() {
        return None;
    }
    let mut members: [Vec<usize>; SECTION_COUNT] = Default::default();
    for (i, u) in q.units.iter().enumerate() {
        members[section_of(&q.edge, q.w_m, q.d_m, u.x_m, u.z_m)?].push(i);
    }
    let sizes = [members[0].len(), members[1].len(), members[2].len()];
    let rolled = rng.randi_range(1, SECTION_COUNT as i64);
    let used = (0..SECTION_COUNT as i64)
        .map(|k| (rolled - 1 - k).rem_euclid(SECTION_COUNT as i64) + 1)
        .find(|&s| !members[(s - 1) as usize].is_empty());
    let used = used?;
    let section = &members[(used - 1) as usize];
    let preferred: Vec<usize> = section.iter().copied().filter(|&i| q.units[i].prefer).collect();
    let draw_from = if !preferred.is_empty() && preferred.len() < section.len() { &preferred } else { section };
    let die = rng.randi_range(0, draw_from.len() as i64 - 1);
    Some(SectionPick { sizes, rolled, used, die, picked: draw_from[die as usize], drawn_from: draw_from.len() })
}

#[cfg(test)]
#[path = "tests/ai_sections.rs"]
mod tests;
