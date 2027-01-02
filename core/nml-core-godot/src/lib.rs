//! NML-1073 M1-5 — the GDExtension seam.
//!
//! Wraps the pure-Rust rollout node (`nml-core`) as the Godot `RefCounted` class
//! `NmlCore`. Nothing here re-implements a rule: the crate below owns the port,
//! this file owns the marshalling and a handle slab.
//!
//! CONTRACT
//! - `capture_plain(plain)` takes exactly what `BattleSim.state_to_plain(state)`
//!   produces (battle_sim.gd:1255, `with_profile = true`) and returns a handle.
//! - `clone(h)` / `resolve(h, action)` return NEW handles; the source is
//!   untouched, the way `BattleSim.clone_state`/`resolve` leave their input.
//! - `score(h, player, rich)` prices the state; `rich` computes the reply threat
//!   in Rust first (`Policy::policy_step`).
//! - `release(h)` frees a slot; `plain_of(h)` hands the state back in the same
//!   plain form for parity checks.
//! - Handle 0 is never valid. A failed call returns 0 and leaves the reason in
//!   `last_error()`.
//!
//! PLAYER SAFETY (rules of record R1/R2): this library is OPTIONAL. Godot loads
//! it if `core/nml_core.gdextension` (installed from the tracked
//! `core/nml_core.gdextension.in` by `core/install_gdextension.sh`, only when
//! this .so exists) finds it; if it does not, the class simply does not exist
//! and `BattleSim.core_enabled()` is false — the GDScript path runs unchanged. Nothing in the game calls this class unless NML_CORE=1.

use std::path::Path;
use std::rc::Rc;
use std::sync::{Once, OnceLock};

use godot::prelude::*;

use nml_core::joined_auras::{joined_aura_rules, AuraItem, Member};
use nml_core::state::{ProfileCache, Profiles, Roster};
use nml_core::terrain::Terrain;
use nml_core::unit::{StaticsCache, UnitStatic};
use nml_core::{
    reply_threat, resolve, score, ActStatics, Action, Knobs, Pick,
    PolicyMode, Registries, Seams,
};

mod actcall;
mod blockcall;
mod boardcall;
mod movecall;
mod mvcall;
mod positioncall;
mod profileevcall;
mod roundcall;
mod arrivecall;
mod deploycall;
mod estimatecall;
mod sightcall;
mod spellcall;
mod chargeevcall;
mod spellevcall;
mod plain;
mod brain_transport;
mod brain;
#[cfg(any(feature = "onnx-tract", feature = "onnx-ort"))]
pub mod onnx_spike;
#[cfg(feature = "onnx-tract")]
pub mod onnx;
#[cfg(feature = "onnx-tract")]
pub mod onnx_hook;

/// The brain record of one ONNX-priced activation: `name` is always `onnx`,
/// `hash` the model's hex SHA-256, `batches`/`batch_us` the tract runs the
/// search consumed and their wall time.
#[cfg(feature = "onnx-tract")]
pub struct OnnxRun { pub name: String, pub hash: String, pub batches: u64, pub batch_us: u64 }

/// `NML_BRAIN_ONNX=<path>` (+ optional `NML_BRAIN_ONNX_SHA256`): None when unset,
/// `Err` with the loader's decline, else the brain with its hex SHA-256. Not
/// developer-gated — this is the ship path.
#[cfg(feature = "onnx-tract")]
pub fn onnx_brain_from_env() -> Option<Result<(onnx::Brain, String), String>> {
    let path = std::env::var("NML_BRAIN_ONNX").unwrap_or_default();
    if path.is_empty() { return None; }
    Some((|| {
        let bytes = std::fs::read(&path).map_err(|e| format!("onnx: read {path}: {e}"))?;
        let expected = std::env::var("NML_BRAIN_ONNX_SHA256").ok().filter(|s| !s.is_empty());
        let brain = onnx::load(&bytes, expected.as_deref()).map_err(|u| format!("{u:?}"))?;
        let sha = brain.sha256().to_string();
        Ok((brain, sha))
    })())
}

/// Leaf-value weight for the in-process brain: `NML_BRAIN_W` (default 1).
#[cfg(feature = "onnx-tract")]
fn onnx_weight() -> f64 {
    std::env::var("NML_BRAIN_W").ok().and_then(|s| s.parse::<f64>().ok())
        .filter(|w| w.is_finite() && *w > 0.0).unwrap_or(1.0)
}

/// `plan_with_rollout`'s ONNX leg without the marshalling: the same search as
/// the default path, priced by `OnnxHook`. Declines `LeafValueBridge(NotConsumed)`
/// when the search never asked the brain (a plan that ran no rollout leaf).
#[cfg(feature = "onnx-tract")]
#[allow(clippy::too_many_arguments)]
pub fn plan_with_onnx(
    state: &nml_core::state::State, terrain: &Terrain, statics: &[UnitStatic], knobs: &Knobs,
    act: &ActStatics, player: i64, sig: Option<i64>, root: &str, brain: &onnx::Brain,
) -> Result<(Pick, OnnxRun), nml_core::sim::Unsupported> {
    let hook = onnx_hook::OnnxHook {
        brain, statics, terrain,
        rows: std::cell::RefCell::new(nml_core::rows::RowEncoder::new(root)),
        hero_attach: knobs.hero_attach, opener_seat: act.opener_seat,
    };
    let before = (brain.batches(), brain.micros());
    let pick = nml_core::plan::plan_with_leaf_value(state, terrain, statics, knobs, act, player, sig,
        Some(&hook as &dyn nml_core::plan::LeafValue), onnx_weight())?;
    if brain.batches() == before.0 {
        return Err(nml_core::sim::Unsupported::LeafValueBridge("NotConsumed"));
    }
    Ok((pick, OnnxRun { name: "onnx".to_string(), hash: brain.sha256().to_string(),
        batches: brain.batches() - before.0, batch_us: brain.micros() - before.1 }))
}

use plain::Captured;

struct NmlCoreExtension;

#[gdextension]
unsafe impl ExtensionLibrary for NmlCoreExtension {}

/// One live state: the port's `State` plus what `plain_of` needs to write it
/// back in the shape it came in.
struct Slot {
    cap: Captured,
    statics: Rc<Vec<UnitStatic>>,
}

/// The interned per-game closure. Every node of one game carries the same unit
/// keys and the same static profiles, so the profile table, the roster and the
/// derived `UnitStatic` closure are built ONCE and shared by every capture —
/// the same interning `nml_core::io::roster_of` does for the JSONL corpus.
#[derive(Default)]
struct RosterCache {
    /// The unit dictionary keys in capture order. In every corpus and every live
    /// capture the key IS the unit_id, so matching on it identifies the roster.
    keys: Vec<String>,
    profiles: Option<Rc<Profiles>>,
    roster: Option<Rc<Roster>>,
    statics: Option<Rc<Vec<UnitStatic>>>,
    /// The header epoch the statics were built at (step 42e).
    epoch: u32,
    /// Who bears what per unit (`nml_core::losses`): the entries for a loss were built from it.
    rows: Vec<Vec<nml_core::losses::Row>>,
}

/// The per-GAME closure the SEARCH needs on top of a single state — the exact
/// three objects `AiActRecorder._header_line` (act_recorder.gd:118-134) writes
/// as line 1 of the act corpus. Set ONCE per game by `set_game_header`; a state
/// whose keys are not in `profiles` is refused rather than defaulted.
struct GameHeader {
    profiles: Rc<Profiles>,
    terrain: Terrain,
    knobs: Knobs,
    /// NML-1073 M2-5b: the header table is the DEPLOYMENT reading. This turns
    /// each activation's own `prof` blocks into the table that activation is
    /// searched on — the header's own `Rc` while nothing has moved, one interned
    /// rebuild per distinct reading after that.
    pcache: ProfileCache,
    /// The roster for the last state seen, interned across activations the way
    /// `io::roster_of` interns it across corpus lines.
    keys: Vec<String>,
    roster: Option<Rc<Roster>>,
}

#[derive(GodotClass)]
#[class(base = RefCounted, init)]
pub struct NmlCore {
    #[allow(dead_code)]
    base: Base<RefCounted>,
    slab: Vec<Option<Slot>>,
    free: Vec<usize>,
    cache: RosterCache,
    /// The derived `UnitStatic` closure per profile TABLE — rebuilt only on the
    /// activation where the game's dynamic reading actually changed.
    scache: StaticsCache,
    reg: Option<Registries>,
    repo_root: Option<String>,
    seams: Option<Seams>,
    last_error: String,
    dropped: Vec<String>,
    header: Option<GameHeader>,
    /// `Seams::human_seats` of this game (`set_human_seats`): the seats a person plays, read by the step doors only.
    human_seats: u32,
    brain: Option<Result<brain::Client, String>>,
    /// The in-process ONNX brain (`NML_BRAIN_ONNX`, feature `onnx-tract`): the ship
    /// path. Loaded once per game in `set_game_header`; takes precedence over the
    /// loopback HTTP brain in `plan_with_rollout`.
    #[cfg(feature = "onnx-tract")]
    onnx: Option<Result<(onnx::Brain, String), String>>,
    /// The SHIPPED model: bytes the game hands over through `set_brain_onnx`
    /// (read from the PCK with FileAccess — the extension cannot `std::fs` a
    /// packed file). Used by `set_game_header` when no `NML_BRAIN_ONNX` is set.
    #[cfg(feature = "onnx-tract")]
    onnx_shipped: Option<(Vec<u8>, Option<String>)>,
    /// The reach board (`reach_board_adopt`): a copy of one capture's state kept OUTSIDE the handle slab, so the
    /// AI's many shooting-reach reads share one board without holding a live handle (`live_handles` never counts it)
    /// and it dies with this object.
    reach_board: Option<(nml_core::state::State, Rc<Vec<UnitStatic>>)>,
    /// Bound table dice stream (`bind_dice_stream`): live `RandomNumberGenerator` handle whose state Rust reads and
    /// advances inside stream-backed dice doors without table adapters touching an RNG.
    dice_stream: Option<Gd<godot::classes::RandomNumberGenerator>>,
}

/// The file whose presence says a folder holds the rule files (`assets/solo/rules_mechanics_<system>.json`).
const RULES_PROBE_FILE: &str = "assets/solo/rules_mechanics_gf.json";

/// Where an instance reads the rule files from when nobody called `set_repo_root`: `env` (`$NML_CORE_REPO`), else
/// `staged` (`CoreAssets.root()`), else `res`. In an export `res://` globalizes to "" (the files are inside the pack,
/// which Rust cannot read), so `staged` has to come before it.
fn default_root(env: String, staged: impl FnOnce() -> String, res: impl FnOnce() -> String) -> String {
    if !env.is_empty() {
        return env;
    }
    let dir = staged();
    if dir.is_empty() { res() } else { dir }
}

/// `CoreAssets.root()`, asked once per process: it copies the rule files out of the pack before it answers.
/// Empty when the script is not there (a host project without the game's scripts).
fn staged_root() -> String {
    static STAGED: OnceLock<String> = OnceLock::new();
    STAGED
        .get_or_init(|| {
            godot::classes::ResourceLoader::singleton()
                .load("res://scripts/solo/core_assets.gd")
                .and_then(|mut script| script.call("root", &[]).try_to::<GString>().ok())
                .map(|dir| dir.to_string())
                .unwrap_or_default()
        })
        .clone()
}

#[cfg(test)]
mod default_root_tests {
    use super::default_root;

    fn none() -> String {
        String::new()
    }

    #[test]
    fn an_export_reads_the_staged_folder_because_res_is_empty_there() {
        assert_eq!(default_root(none(), || "/staged/".into(), none), "/staged/");
    }

    #[test]
    fn the_environment_wins_and_res_is_the_last_resort() {
        assert_eq!(default_root("/repo".into(), || "/staged/".into(), || "/res/".into()), "/repo");
        assert_eq!(default_root(none(), none, || "/res/".into()), "/res/");
    }
}

fn registry_entry(entry: &VarDictionary) -> nml_core::rules::Entry {
    nml_core::rules::Entry {
        primitive: entry.get("primitive").and_then(|v| {
            v.try_to::<GString>().ok().map(|s| s.to_string())
                .or_else(|| v.try_to::<StringName>().ok().map(|s| s.to_string()))
        }),
        params: mvcall::flat(&entry.get("params").unwrap_or_default()),
        ..Default::default()
    }
}

#[godot_api]
impl NmlCore {
    /// Where `assets/solo/rules_mechanics_<system>.json` and
    /// `spells_mechanics_<system>.json` are read from. Default: `default_root`
    /// (`$NML_CORE_REPO`, else the folder `CoreAssets` staged them into). Must be set before the
    /// first capture; changing it drops the profile cache.
    #[func]
    fn set_repo_root(&mut self, path: GString) {
        self.repo_root = Some(path.to_string());
        self.reg = None;
        self.cache = RosterCache::default();
    }

    /// The A/B seams `resolve` branches on — `BattleSim.spacing_enabled()` /
    /// `cast_phase_enabled()` (battle_sim.gd:25-42). Default: the same
    /// NML_SIM_SPACING / NML_SIM_CAST environment read the GDScript does.
    ///
    /// The ARITY is fixed: two GDScript callers pass exactly these two
    /// (solo_controller.gd:3103, tools/node_core_check.gd:85). The third seam
    /// (NML-1073 M4-7 `path`) therefore keeps its ENVIRONMENT reading here and
    /// gets `set_seam_path` of its own for a caller that wants to pin it.
    #[func]
    fn set_seams(&mut self, spacing: bool, cast: bool) {
        let path = self.seams_now().path;
        self.seams = Some(Seams {
            spacing,
            cast,
            path,
            hero_attach: false,
            charge_landing: false,
            sighting: false,
            movement: false,
            move_rigid: false,
            melee_reach: false,
            // D1-B8: inert without a tray — this seat resolves expected values.
            no_dangerous: false,
            // D5-4: inert — this seat never turns `hero_attach` on.
            no_engage_fold: false,
            // NML-1157: a HEADER knob, not an env one — inert for this seat,
            // which never turns `hero_attach` on either.
            hero_last: false,
            cast_fold: false,
            // NML-1160: the sight seams ride the HEADER knobs, not this one —
            // the in-game state carries the arena's own per-unit `los` already.
            los_model: false,
            // W1 and every seam added after it: this seat is the SHIPPED table,
            // which plays the crate's defaults.
            ..Seams::default()
        });
    }

    /// NML-1073 M4-7 — NML_SIM_PATH: the imagined move follows a tier-2
    /// `mv::reach` route instead of a straight line. Default OFF.
    #[func]
    fn set_seam_path(&mut self, path: bool) {
        let s = self.seams_now();
        self.seams = Some(Seams { path, ..s });
    }

    #[func]
    fn seams(&mut self) -> VarDictionary {
        let s = self.seams_now();
        let mut d = VarDictionary::new();
        d.set("spacing", s.spacing);
        d.set("cast", s.cast);
        d.set("path", s.path);
        let prefolded = self.header.as_ref().map(|h| h.knobs.bands_prefolded).unwrap_or(false);
        d.set("bands_prefolded", prefolded);
        d
    }

    /// Builds a state from the plain form and returns its handle (0 = failed).
    #[func]
    fn capture_plain(&mut self, plain: VarDictionary) -> i64 {
        self.last_error.clear();
        let keys = plain::unit_keys(&plain);
        if let Err(e) = self.ensure_closure(&plain, &keys) {
            self.last_error = e;
            return 0;
        }
        let profiles = Rc::clone(self.cache.profiles.as_ref().unwrap());
        let roster = Rc::clone(self.cache.roster.as_ref().unwrap());
        let statics = Rc::clone(self.cache.statics.as_ref().unwrap());
        // The header's epoch, 0 without one: `ensure_closure`'s own reading.
        let epoch = self.header.as_ref().map(|h| h.knobs.rules_epoch).unwrap_or(0);
        match plain::build_state(&plain, profiles, roster, epoch) {
            Ok(cap) => {
                for d in &cap.dropped {
                    if !self.dropped.iter().any(|x| x == d) {
                        self.dropped.push(d.clone());
                    }
                }
                self.push(Slot { cap, statics })
            }
            Err(e) => {
                self.last_error = e;
                0
            }
        }
    }

    /// `BattleSim.clone_state` battle_sim.gd:463-505 — a new handle on a deep
    /// copy; the profile table and the LOS matrix stay shared.
    #[func]
    fn clone(&mut self, h: i64) -> i64 {
        self.last_error.clear();
        let Some(i) = self.index(h) else { return 0 };
        let slot = self.slab[i].as_ref().unwrap();
        let cap = Captured {
            state: slot.cap.state.clone(),
            extras: slot.cap.extras.clone(),
            mask: slot.cap.mask.clone(),
            has_los: slot.cap.has_los,
            dropped: Vec::new(),
        };
        let statics = Rc::clone(&slot.statics);
        self.push(Slot { cap, statics })
    }

    /// The board of `h` once `unit` left its transport and stands at `positions` (`activation::stand_after_exit`), on a new handle;
    /// 0 when the core does not take them. `pose` = a Regiments block's front there, as a drop names it; null otherwise.
    #[func]
    fn stand_after_exit(&mut self, h: i64, unit: GString, positions: PackedVector3Array, pose: Variant) -> i64 {
        let (seams, copy) = (self.seams_for_step(), self.clone(h));
        let Some(i) = self.index(copy) else { return 0 };
        let at: Vec<_> = positions.as_slice().iter().map(|p| [p.x as f64, p.y as f64, p.z as f64]).collect();
        let state = &mut self.slab[i].as_mut().unwrap().cap.state;
        let front = actcall::block_pose(pose.clone());
        // A unit captured aboard carries no block: its width and start count come with the front at its place.
        let aboard = state.roster.index.get(&unit.to_string()).copied();
        if let (Some(u), Some(p), Ok(d)) = (aboard, front, pose.try_to::<VarDictionary>()) {
            state.regiment.resize(state.units(), None); // empty while no other block stands on the table
            if let (Some(block @ None), Some(width), Some(start)) = (state.regiment.get_mut(u), d.get("frontage"), d.get("start_models")) {
                let (frontage, start_models) = (crate::plain::int(&width) as u8, crate::plain::int(&start) as u16);
                *block = Some(nml_core::state::RegimentPose { facing_rad: p.facing_rad, anchor: p.anchor, frontage, start_models });
            }
        }
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        let Some(stood) = nml_core::activation::stand_after_exit(state, &unit.to_string(), &at, front, seams, terrain) else { self.release(copy); return 0 };
        *state = stood;
        copy
    }

    /// `BattleSim.resolve` battle_sim.gd:570-652 on a NEW handle.
    ///
    /// The action is the planner's own dictionary (`kind`, `unit`, `dest`,
    /// `shoot`, `charge`, `patient`; `dest` may be a `Vector3` or an `[x, y, z]`
    /// array). Two OPTIONAL keys stand in for the Callables a plain state cannot
    /// carry — exactly the two the recorder writes into the node corpus:
    /// `cover_dest` (bool, the `terrain_at` answer at the destination,
    /// battle_sim.gd:596-598) and `cast_los` (a `"0101…"` row, the post-move
    /// line-of-fire answers the cast sub-phase needs, see `State::los_clear`).
    /// Absent `cover_dest` leaves the mover's cover flag untouched.
    #[func]
    fn resolve(&mut self, h: i64, action: VarDictionary) -> i64 {
        self.last_error.clear();
        let Some(i) = self.index(h) else { return 0 };
        let seams = self.seams_at_header_epoch();
        let act = action_of(&action);
        let cover = action.get("cover_dest").map(|v| plain::flag(&v));
        let cast_los: Option<Vec<bool>> = action
            .get("cast_los")
            .map(|v| plain::text(&v).chars().map(|c| c == '1').collect());
        let (statics, out, extras, mask, has_los) = {
            let slot = self.slab[i].as_ref().unwrap();
            let statics = Rc::clone(&slot.statics);
            let out = resolve(
                &statics,
                &slot.cap.state,
                &act,
                cover,
                seams,
                cast_los.as_deref(),
            );
            (
                statics,
                out,
                slot.cap.extras.clone(),
                slot.cap.mask.clone(),
                slot.cap.has_los,
            )
        };
        match out {
            Ok(state) => self.push(Slot {
                cap: Captured { state, extras, mask, has_los, dropped: Vec::new() },
                statics,
            }),
            Err(u) => {
                self.last_error = format!("{u:?}");
                0
            }
        }
    }

    /// One-core P3: one step of `unit`'s activation on handle `h`, over the table's ordered `transcript`
    /// (`{"t":"begin"|"cancel"}`, `{"t":"intent","kind","shoot","split"?: [{"member","weapon","target"}]}`, `{"t":"faces","faces":[int]}`,
    /// `{"t":"placed","positions":[Vector3]}`). Returns `{"step": "need_roll"|"open"|"refused"|"done"|"cancelled", ..}`;
    /// on `done` a new slot holds the state (`"handle"`). `enforce` = "Enforce Movement Limit": an overrun of the
    /// unit's allowance is refused when on, accepted with one log line naming it when off.
    #[func]
    fn step_activation(&mut self, h: i64, unit: GString, transcript: VarArray, enforce: bool) -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::refused(0, "unknown handle") };
        let t = match actcall::inputs_of(&transcript) {
            Ok(t) => t,
            Err(at) => return actcall::refused(at, &format!("input {at} is not understood")),
        };
        let seams = self.seams_for_step();
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        let slot = self.slab[i].as_ref().unwrap();
        let statics = Rc::clone(&slot.statics);
        let (mut out, next) = actcall::run(&statics, &slot.cap.state, &unit.to_string(), terrain, seams, &t, enforce);
        if let Some(state) = next {
            let cap = Captured { state, extras: slot.cap.extras.clone(), mask: slot.cap.mask.clone(), has_los: slot.cap.has_los, dropped: Vec::new() };
            out.set("handle", self.push(Slot { cap, statics }));
        }
        out
    }

    /// Spell names `caster` has already tried in handle `h`'s open activation (`nml_core::activation::tried_spells`,
    /// gated on `EPOCH_179_CASTER_ONCE_PER_SPELL`).
    #[func]
    fn tried_spells(&mut self, h: i64, caster: GString) -> PackedStringArray {
        let Some(i) = self.index(h) else { return PackedStringArray::new() };
        let rules_epoch = self.seams_at_header_epoch().rules_epoch;
        let slot = self.slab[i].as_ref().unwrap();
        let mut out = PackedStringArray::new();
        for name in nml_core::activation::tried_spells(&slot.cap.state, &caster.to_string(), rules_epoch) {
            out.push(&GString::from(name.as_str()));
        }
        out
    }

    /// The `tag_target:` ids the activation of `unit` in handle `h` may ask its owner (`nml_core::sim::open_pick_ids`).
    #[func]
    fn pick_ids(&mut self, h: i64, unit: GString) -> PackedStringArray {
        let mut out = PackedStringArray::new();
        let Some(i) = self.index(h) else { return out };
        let seams = self.seams_for_step();
        let slot = self.slab[i].as_ref().unwrap();
        let Some(&si) = slot.cap.state.roster.index.get(&unit.to_string()) else { return out };
        for id in nml_core::sim::open_pick_ids(&slot.statics, &slot.cap.state, si, seams) {
            out.push(&GString::from(id.as_str()));
        }
        out
    }

    /// The card of the choice `id` the core asked with `options`: `{"title", "text", "ok", "cancel", "name", "max"}`, `{unit}`
    /// in the text standing for the bearer's name; empty for a choice the core writes no card for.
    #[func]
    fn pick_card(&mut self, h: i64, id: GString, options: VarArray) -> VarDictionary {
        let mut out = VarDictionary::new();
        let Some(i) = self.index(h) else { return out };
        let seams = self.seams_for_step();
        let slot = self.slab[i].as_ref().unwrap();
        let first = options.get(0).map(|v| v.to_string()).unwrap_or_default();
        let has_max = first.starts_with("max:");
        let max = first.strip_prefix("max:").and_then(|n| n.parse().ok()).unwrap_or(1);
        let targets = options.len().saturating_sub(usize::from(has_max));
        let Some(c) = nml_core::sim::pick_card_at(&slot.statics, &slot.cap.state, &id.to_string(), max, targets, seams.rules_epoch) else { return out };
        out.set("title", c.title.as_str());
        out.set("text", c.text.as_str());
        out.set("ok", c.ok);
        out.set("cancel", c.cancel);
        if c.keep { out.set("keep", true); }
        out.set("name", c.name.as_str());
        out.set("max", c.max as i64);
        let mut notes = VarDictionary::new();
        for option in options.iter_shared().map(|v| v.to_string()) {
            if let Some(note) = nml_core::sim::option_note(&option) {
                notes.set(option.as_str(), note.as_str());
            }
        }
        out.set("notes", &notes);
        out
    }

    /// The volley_shots DOOR: the weapons `unit`'s volley fires, read from the resolver's own selection seam on a
    /// throw-away replay of `transcript` (the session's inputs plus the `{"t":"intent","shoot":..}`) on handle `h`.
    /// `enforce` as `step_activation`'s. `h` is only read: no slot is made, nothing is rolled. `{"step", "exact", "shots": [{"target", "member", "weapon",
    /// "index", "attacks", "models", "why"}]}`, roll order; an unknown handle or input is a `refused` step.
    #[func]
    fn volley_shots(&mut self, h: i64, unit: GString, transcript: VarArray, enforce: bool) -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::refused(0, "unknown handle") };
        let t = match actcall::inputs_of(&transcript) {
            Ok(t) => t,
            Err(at) => return actcall::refused(at, &format!("input {at} is not understood")),
        };
        let seams = self.seams_for_step();
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        let slot = self.slab[i].as_ref().unwrap();
        actcall::volley_shots(&slot.statics, &slot.cap.state, &unit.to_string(), terrain, seams, &t, enforce)
    }

    /// `EPOCH_130_SPEED_FEAT_FAMILY`: the seats a person plays in this game (player ids). The step doors (`step_activation`,
    /// `check_move`, `move_allowance`) give a unit of such a seat no endgame Speed Feat auto-spend: the player spends it through
    /// `speed_feat_spend`. The search and the AI seats keep the auto-spend. Replaces the previous set; ids outside 0..32 are ignored.
    #[func]
    fn set_human_seats(&mut self, seats: VarArray) {
        self.human_seats = seats.iter_shared().filter_map(|v| v.try_to::<i64>().ok())
            .filter(|p| (0..32).contains(p)).fold(0u32, |m, p| m | (1 << p));
    }

    /// The Speed Feat spend door (`nml_core::sim::speed_feat_open`): may `unit` on handle `h` spend its once-per-game Speed Feat
    /// now, and for how much. No endgame window (the player's choice); the latch reads the family at the header epoch (a spent
    /// "Speed Feat Aura" closes it from 130). `{"ok": true, "open": true, "name", "advance_mod", "rush_mod"}`, `{"ok": true,
    /// "open": false}` (no feat or spent), with `name` and `reason` on an unspent feat after activation, or `{"ok": false, "reason"}`.
    #[func]
    fn speed_feat_spend(&mut self, h: i64, unit: GString) -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::not_ok("unknown handle") };
        let rules_epoch = self.seams_at_header_epoch().rules_epoch;
        let slot = self.slab[i].as_ref().unwrap();
        actcall::speed_feat_spend_of(&slot.statics, &slot.cap.state, &unit.to_string(), rules_epoch)
    }

    /// Whether the settled AI action spends a Speed Feat already offered for this unit.
    #[func]
    fn speed_feat_moves(&self, action: i64) -> bool {
        nml_core::sim::speed_feat_moves(action)
    }

    /// GF/AoF 3.6.1 core rules p. 2 Limited (`limited::is_spent`): whether a weapon profile is spent,
    /// read from the unit's ledger (`unit_properties["limited_used"]`, the names already fired).
    #[func]
    fn limited_spent(&self, limited: bool, ledger: PackedStringArray, weapon_name: GString) -> bool {
        let used: Vec<String> = ledger.as_slice().iter().map(GString::to_string).collect();
        nml_core::limited::is_spent(limited, &used, &weapon_name.to_string())
    }

    /// The unit's Limited ledger after `weapon_name` fired (`limited::spend`): appended once, in spend
    /// order; an already spent weapon returns the ledger unchanged.
    #[func]
    fn limited_spend(&self, ledger: PackedStringArray, weapon_name: GString) -> PackedStringArray {
        let used: Vec<String> = ledger.as_slice().iter().map(GString::to_string).collect();
        match nml_core::limited::spend(&used, &weapon_name.to_string()) {
            Some(after) => after.iter().map(GString::from).collect(),
            None => ledger,
        }
    }

    /// Marker and carried-objective requests for one joined hero.
    #[func]
    fn joined_shaken(&self, host: bool, hero: bool) -> VarDictionary {
        let change = nml_core::sim::joined_shaken(host, hero);
        vdict! { "toggle" => change.toggle, "drop_carried" => change.drop_carried }
    }

    /// The ordinary idle recovery verdict without replaying the activation or rolling dice.
    #[func]
    fn idle_shaken_recovery(&self, was_shaken: bool, kind: i64, shot: bool, flew: bool) -> bool {
        nml_core::sim::idle_shaken_recovery(was_shaken, kind, shot, flew)
    }

    /// Mandatory start before choosing a target, heading or ground action.
    #[func]
    fn solo_activation_start(&self, shaken: bool, aircraft: bool, aboard: bool, placed: bool, solo_move_in: f64) -> VarDictionary {
        let start = nml_core::sim::solo_activation_start(shaken, aircraft, aboard, placed, solo_move_in);
        let mut out = vdict! { "route" => start.route, "idle_shaken" => start.idle_shaken, "flight_in" => start.flight_in };
        if let Some(action) = start.action {
            out.set("action", action);
        }
        out
    }

    /// Ask about Rush before picking a shooting target. An empty reason leaves the offer alone.
    #[func]
    fn rush_shot_refusal(&mut self, h: i64, unit: GString, declared: i64, transcript: VarArray) -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::not_ok("unknown handle") };
        let seams = self.seams_for_step();
        let slot = self.slab[i].as_ref().unwrap();
        let state = &slot.cap.state;
        let Some(&si) = state.roster.index.get(&unit.to_string()) else { return actcall::not_ok("unknown unit") };
        let t = match actcall::inputs_of(&transcript) {
            Ok(t) => t,
            Err(at) => return actcall::not_ok(&format!("input {at} is not understood")),
        };
        let flat = nml_core::terrain::Terrain::default();
        let board = self.header.as_ref().map(|hd| &hd.terrain).filter(|t| t.is_valid()).unwrap_or(&flat);
        let stepped = nml_core::activation::stepped_on_hold(state, si, declared, &t, seams, board);
        let why = nml_core::activation::rush_shot_refusal_at(&slot.statics, state, si, declared, &t, seams, board);
        let mut out = vdict! { "ok" => true, "reason" => why.as_deref().unwrap_or("") };
        if stepped { out.set("stepped", true); }
        out
    }

    #[func]
    fn instinctive_check(&mut self, h: i64, unit: GString, kind: i64, targets: PackedStringArray) -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::not_ok("unknown handle"); };
        let seams = self.seams_for_step();
        let board = self.header.as_ref().map(|hd| &hd.terrain).filter(|t| t.is_valid());
        let slot = self.slab[i].as_ref().unwrap();
        let state = &slot.cap.state;
        let Some(&si) = state.roster.index.get(&unit.to_string()) else { return actcall::not_ok("unknown unit"); };
        let mut refused = VarDictionary::new();
        for t in targets.as_slice() {
            let tk = t.to_string();
            if let Some(why) = state.roster.index.get(&tk).copied()
                .and_then(|ti| nml_core::sim::instinctive_target_refusal(&slot.statics, state, board, si, kind, ti, seams))
            {
                refused.set(tk, why);
            }
        }
        let declined = targets.is_empty()
            .then(|| nml_core::sim::instinctive_declined_line(&slot.statics, state, board, si, seams)).flatten();
        let (mk, mt) = targets.is_empty()
            .then(|| nml_core::sim::instinctive_mandatory_attack(&slot.statics, state, board, si, seams)).flatten()
            .map_or((-1i64, ""), |(k, e)| (k, state.key(e)));
        let has_valid = if targets.is_empty() {
            mk >= 0
        } else {
            nml_core::sim::instinctive_has_valid(&slot.statics, state, board, si, kind == nml_core::sim::CHARGE, seams)
        };
        vdict! { "ok" => true, "has_valid" => has_valid, "refused" => &refused,
            "declined" => declined.unwrap_or_default(), "mandatory_kind" => mk, "mandatory_target" => mt }
    }

    /// Whether this action bars a follow-up shot under the activation's Rush rule.
    #[func]
    fn rush_blocks_shooting(&self, kind: i64) -> bool {
        nml_core::activation::rush_blocks_shooting(kind)
    }

    /// Human preview in inches. A missing band starts at zero. Keep the original dictionary
    /// on a no-op and share nested values when widening a shallow copy.
    #[func]
    fn human_preview_bands(&self, raw: VarDictionary, musician: f64, bounding: f64) -> VarDictionary {
        let read = |key: &str| raw.get(key).as_ref().map_or(0, plain::int);
        let bands = [read("advance"), read("rush"), read("charge")];
        let Some([advance, rush, charge]) = nml_core::activation::human_preview_bands(bands, musician, bounding) else {
            return raw;
        };
        let mut out = raw.duplicate_shallow();
        out.set("advance", advance);
        out.set("rush", rush);
        out.set("charge", charge);
        out
    }

    /// Boardless so the recording path can use it while constructing a snapshot.
    #[func]
    fn simulation_bands(&self, raw: VarDictionary, bonus: f64) -> VarDictionary {
        let mut out = raw.duplicate_shallow();
        let defaults = nml_core::state::Bands::default();
        let read = |key: &str| raw.get(key).as_ref().map(plain::num);
        let bands = nml_core::state::Bands {
            advance: read("advance").unwrap_or(defaults.advance),
            rush: read("rush").unwrap_or(defaults.rush),
            charge: read("charge"),
        };
        if let Some([advance, rush, charge]) = nml_core::activation::simulation_bands(bands, bonus) {
            out.set("advance", advance);
            out.set("charge", charge);
            out.set("rush", rush);
        }
        out
    }

    /// The final band assembly of the table's raw-props pass (`move_bands_for_props`,
    /// `scripts/movement_range_controller.gd:220-226`, `nml_core::activation::fold_move_bands`): the active spell movement
    /// offsets join the printed Advance/Rush bands, the Rush offset also feeds the Charge band, the charge-only extra is
    /// added BEFORE the independent floor, and every band floors at 0. `[advance, rush, charge]` in inches; a missing
    /// offset is 0.
    #[func]
    fn fold_move_bands(&self, advance: i64, rush: i64, charge_extra: i64, spell_advance: i64, spell_rush: i64) -> PackedInt64Array {
        PackedInt64Array::from(&nml_core::activation::fold_move_bands(advance, rush, charge_extra, spell_advance, spell_rush)[..])
    }

    /// Return only the names to append. Keep the caller's array and its original element types intact.
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn fold_move_bands_with_rules(&self, advance: i64, rush: i64, charge_extra: i64, spell_advance: i64, spell_rush: i64,
        printed: PackedStringArray, registry: PackedStringArray, widened: PackedByteArray, prior: godot::builtin::AnyArray) -> VarDictionary {
        let unpack = |names: PackedStringArray| names.as_slice().iter().map(GString::to_string).collect::<Vec<_>>();
        let names = nml_core::activation::move_band_rules(&unpack(printed), &unpack(registry), widened.as_slice())
            .into_iter().map(GString::from).filter(|name| !prior.contains(&name.to_variant())).collect::<PackedStringArray>();
        let bands = self.fold_move_bands(advance, rush, charge_extra, spell_advance, spell_rush);
        vdict! { "bands" => &bands, "applied" => &names }
    }

    /// The AI activation's working bands on handle `h` (`nml_core::activation::activation_bands`): `unit` against `target`
    /// with the activation's own choices handed in - the inches its Bounding roll gave, the Speed Feat it spends (advance,
    /// rush; 0.0 = none) and the Versatile Reach charge inches its pick took - at the table's `rules_epoch`. Answers `{"ok":
    /// true, "advance", "rush", "reach", "rapid_mark_in", "charge", "charge_band", "shroud": [penalty_in, floor_in] or [], "lines": the band verdicts to log}`
    /// or `{"ok": false, "reason"}`. One board serves the whole band block: the caller frees `h`.
    /// An empty target requests the untargeted bands. Unknown nonempty target IDs are refused.
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn activation_bands(&mut self, h: i64, unit: GString, target: GString, bounding_in: Variant, feat_advance_in: f64, feat_rush_in: f64,
        vr_charge_in: f64, rules_epoch: i64) -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::not_ok("unknown handle") };
        let seams = Seams { rules_epoch: u32::try_from(rules_epoch).unwrap_or(0), ..self.seams_for_step() };
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        let slot = self.slab[i].as_ref().unwrap();
        actcall::activation_bands_of(&slot.statics, &slot.cap.state, &unit.to_string(), &target.to_string(), actcall::start_inches(bounding_in),
            [feat_advance_in, feat_rush_in], vr_charge_in, seams, terrain)
    }

    /// Raw movement before a board exists. The components are Advance and Rush in inches.
    #[func]
    fn base_move_bands(&self) -> Vector2i {
        let b = nml_core::state::Bands::default();
        Vector2i::new(b.advance as i32, b.rush as i32)
    }

    #[func]
    fn teleport_reach_in(&self, rule: GString, declared: i64, exited: bool, rules_epoch: i64) -> f64 {
        nml_core::activation::teleport_reach_in(&rule.to_string(), declared, exited, rules_epoch.max(0) as u32)
    }

    #[func]
    fn teleport_cap_in(&self, rule: GString, rush: bool) -> f64 {
        nml_core::unit::teleport_cap_in(&rule.to_string(), rush)
    }

    /// The bearer's teleport rule name (`unit::teleport_rule_name`): "Teleport", else the first other Teleport-primitive
    /// name it carries (printed or granted, e.g. Ethereal), else "". `view` is `BattleSim._unit_profile`-shaped (its
    /// `game_system`, `faction_folder`, `special_rules`, `item_grants`); the rule is the core's, this only converts.
    #[func]
    fn teleport_rule_name(&mut self, view: VarDictionary, rules_epoch: i64) -> GString {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let p = crate::plain::rules_member(&view).p;
        GString::from(nml_core::unit::teleport_rule_name(reg, &p, rules_epoch.max(0) as u32).as_str())
    }

    /// A live probe in world XZ metres, before spacing, terrain and scoring.
    #[func]
    fn teleport_candidate_in_range(&self, cap_in: f64, from: Vector2, point: Vector2) -> bool {
        nml_core::sim::teleport_candidate_in_range(cap_in, [from.x, 0.0, from.y], [point.x, 0.0, point.y])
    }

    /// One verdict per candidate in input order. Malformed geometry returns no mask.
    #[func]
    fn teleport_clearance(&self, points: PackedVector2Array, radius: f64, walls: VarArray, discs: VarArray) -> VarArray {
        let Some(table) = actcall::teleport_space(radius, walls, discs) else { return VarArray::new(); };
        let xy = |v: Vector2| [v.x, v.y];
        points.as_slice().iter().map(|&p| table.allows(xy(p)).to_variant()).collect()
    }

    /// One rest verdict per point in input order (`TeleportClearance::rest_spot_legal`): on the table of half extents
    /// `half` (metres), off forbidden rest ground read through `type_at` (Vector3 -> terrain type; invalid = none), clear
    /// of `walls` and of the spacing `discs` (the `teleport_clearance` packing). Malformed geometry returns no verdicts.
    #[func]
    #[allow(clippy::too_many_arguments)] // a Godot binding: the table hands the rest space as plain Godot values
    fn rest_spots_legal(&self, points: PackedVector2Array, y: f64, radius: f64, walls: VarArray, discs: VarArray,
        half: Vector2, type_at: Callable) -> VarArray {
        let Some(table) = actcall::teleport_space(radius, walls, discs) else { return VarArray::new(); };
        let read = |p: [f32; 3]| i32::try_from(type_at.call(&[Vector3::new(p[0], p[1], p[2]).to_variant()]).try_to::<i64>().unwrap_or(0)).unwrap_or(0);
        let sampler: Option<&dyn Fn([f32; 3]) -> i32> = if type_at.is_valid() { Some(&read) } else { None };
        let half = [f64::from(half.x), f64::from(half.y)];
        points.as_slice().iter().map(|&p| table.rest_spot_legal([p.x, p.y], y as f32, half, sampler).to_variant()).collect()
    }

    /// `p` kept 2 cm inside a table of half extents `half` (metres), its height unchanged (`mv::step::clamp_to_bounds`).
    #[func]
    fn clamp_to_table(&self, p: Vector3, half: Vector2) -> Vector3 {
        let c = nml_core::mv::step::clamp_to_bounds([p.x, p.y, p.z], [f64::from(half.x), f64::from(half.y)]);
        Vector3::new(c[0], c[1], c[2])
    }

    /// Does the straight path `from` -> `to` (a base of `probe_r` metres) AND both 4" detours cross Dangerous ground
    /// read through `type_at` (`gate::corridor_forced_through_at`)? An invalid Callable reads no terrain.
    #[func]
    fn dangerous_corridor_forced(&self, from: Vector3, to: Vector3, probe_r: f64, type_at: Callable) -> bool {
        if !type_at.is_valid() {
            return false;
        }
        let read = |p: [f32; 3]| i32::try_from(type_at.call(&[Vector3::new(p[0], p[1], p[2]).to_variant()]).try_to::<i64>().unwrap_or(0)).unwrap_or(0);
        nml_core::gate::corridor_forced_through_at([from.x, from.y, from.z], [to.x, to.y, to.z], probe_r,
            nml_core::terrain::is_dangerous, &read)
    }

    /// Does any leg of `trails` (per model its Vector3 points, world metres) pass over a base disc of `discs`
    /// (flat `x, z, radius` rows, metres)? `sim::legs_cross_discs`, the strike's own crossing test.
    #[func]
    fn legs_cross_discs(&self, trails: VarArray, discs: PackedFloat64Array) -> bool {
        let mut legs: Vec<([f64; 2], [f64; 2])> = Vec::new();
        for t in trails.iter_shared() {
            let pts: Vec<Vector3> = plain::any_array(&t).iter_shared().filter_map(|p| p.try_to::<Vector3>().ok()).collect();
            legs.extend(pts.windows(2).map(|p| ([p[0].x as f64, p[0].z as f64], [p[1].x as f64, p[1].z as f64])));
        }
        nml_core::sim::legs_cross_discs(&legs, discs.as_slice().as_chunks::<3>().0)
    }

    #[func]
    fn printed_movement(&mut self, system: GString, names: PackedStringArray) -> VarDictionary {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let names: Vec<_> = names.as_slice().iter().map(GString::to_string).collect();
        let ([a, r, c], consumed, applied) = reg.rules_for(&system.to_string()).printed_movement(&names);
        let packed = |rows: Vec<&str>| rows.into_iter().map(GString::from).collect::<PackedStringArray>();
        vdict! { "delta" => Vector3i::new(a, r, c), "consumed" => &packed(consumed), "applied" => &packed(applied) }
    }

    #[func]
    fn printed_move_delta(&mut self, system: GString, name: GString, swift: bool) -> Variant {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        reg.rules_for(&system.to_string()).printed_move_delta(&name.to_string(), swift)
            .map_or_else(Variant::nil, |[a, r]| Vector2i::new(a, r).to_variant())
    }

    /// One-core P3: `unit`'s move allowance on handle `h` at its activation start, `{"advance", "rush", "charge"}` in
    /// inches and `"widened_by"` (the rules that add to the printed band). Empty, with `last_error()` set, for an
    /// unknown handle or unit. A `done` step_activation answer also carries `"delta"` (what changed, per unit).
    #[func]
    fn move_allowance(&mut self, h: i64, unit: GString) -> VarDictionary {
        self.last_error.clear();
        let Some(i) = self.index(h) else {
            self.last_error = "unknown handle".to_string();
            return VarDictionary::new();
        };
        let seams = self.seams_for_step();
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        let slot = self.slab[i].as_ref().unwrap();
        let out = actcall::allowance_of(&slot.statics, &slot.cap.state, &unit.to_string(), terrain, seams);
        if out.is_empty() {
            self.last_error = "unknown unit".to_string();
        }
        out
    }

    /// The longest charge (inches) `unit` has on handle `h` against any living enemy, with `bounding_in` rolled inches: the
    /// player's drag cap on Charge (`activation::charge_most`). 0.0 = unknown handle or unit, or no enemy.
    #[func]
    fn charge_most(&mut self, h: i64, unit: GString, bounding_in: Variant) -> f64 {
        let Some(i) = self.index(h) else { return 0.0 };
        let seams = self.seams_for_step();
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        let slot = self.slab[i].as_ref().unwrap();
        slot.cap.state.roster.index.get(&unit.to_string()).map_or(0.0, |&si| nml_core::activation::charge_most(&slot.statics, &slot.cap.state, si, actcall::start_inches(bounding_in.clone()), seams, terrain))
    }

    /// What `unit` itself gets of the rolled inches `rolled` of its unit's activation on handle `h` (`StartInches::of`, the drop
    /// check's own question, so ring, drag and drop cannot say different numbers). 0.0 = unknown handle or unit.
    #[func]
    fn rolled_of(&mut self, h: i64, unit: GString, rolled: Variant) -> f64 {
        let Some(i) = self.index(h) else { return 0.0 };
        let epoch = self.seams_for_step().rules_epoch;
        let state = &self.slab[i].as_ref().unwrap().cap.state;
        state.roster.index.get(&unit.to_string()).map_or(0.0, |&u| actcall::start_inches(rolled.clone()).of(state, state.attached_to[u].unwrap_or(u), u, epoch))
    }

    /// The start rolls of the joined unit `unit` on handle `h` (`actcall::start_rolls_of`); `{}` for an unknown handle too.
    #[func]
    fn roll_start_inches(&mut self, h: i64, unit: GString, state: i64, rules_epoch: i64) -> VarDictionary {
        let Some(i) = self.index(h) else { return VarDictionary::new() };
        let slot = self.slab[i].as_ref().unwrap();
        actcall::start_rolls_of(&slot.statics, &slot.cap.state, &unit.to_string(), state, u32::try_from(rules_epoch).unwrap_or(0))
    }

    /// A model's own movement rings when a mark is live in its unit.
    #[func]
    fn mover_preview(&mut self, h: i64, unit: GString, number: i64, bounding_in: f64) -> VarDictionary {
        let Some(i) = self.index(h) else { return VarDictionary::new() };
        let seams = self.seams_for_step();
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        let slot = self.slab[i].as_ref().unwrap();
        let state = &slot.cap.state;
        let Some(&si) = state.roster.index.get(&unit.to_string()) else { return VarDictionary::new() };
        match nml_core::activation::mover_preview(&slot.statics, state, (si, number), bounding_in, seams, terrain) {
            Some([a, r, c]) => vdict! { "advance" => a, "rush" => r, "charge" => c },
            None => VarDictionary::new(),
        }
    }

    /// Preview the entire regiment trace against the captured start, without advancing state or dice.
    #[func]
    fn block_path(&self, h: i64, spec: VarDictionary) -> VarDictionary {
        let Some(slot) = usize::try_from(h).ok().and_then(|n| n.checked_sub(1)).and_then(|i| self.slab.get(i)?.as_ref()) else {
            return actcall::not_ok("unknown handle");
        };
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        let base = self.header.as_ref().map(|h| nml_core::plan::seams_of(&h.knobs)).or(self.seams).unwrap_or_default();
        let seams = Seams { rules_epoch: slot.cap.state.command_epoch, human_seats: self.human_seats, ..step_seams(base) };
        blockcall::path(&slot.statics, &slot.cap.state, terrain, seams, &spec).unwrap_or_else(actcall::not_ok)
    }

    /// One-core P3: the move check of one drop of `unit` on handle `h`. `drop` = `{"mode": int (1 Advance, 2 Rush, 3 Charge),
    /// "positions": PackedVector3Array, "trails": Array of PackedVector2Array (per model, world XZ metres; absent = none)}`.
    /// A regiment adds `"pose": {"anchor": Vector3, "facing": float}` and is checked as one block, mode 0 (Hold) included.
    /// `"target"`: the enemy the player names for a Charge that already stands; the drop is held to the band against it.
    /// Returns `{"ok": true, "lines": [..]}` or `{"ok": false, "reason"}`; an overrun is refused when `enforce`, else accepted
    /// with one line. A dictionary, not more parameters: later steps add keys without changing the signature.
    #[func]
    fn check_move(&mut self, h: i64, unit: GString, drop: VarDictionary, enforce: bool) -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::not_ok("unknown handle") };
        let seams = self.seams_for_step();
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        let slot = self.slab[i].as_ref().unwrap();
        actcall::check_of(&slot.statics, &slot.cap.state, &unit.to_string(), terrain, seams, &drop, enforce)
    }

    /// Read-only price of one drag of `unit` on handle `h` (`spec`: mode, anchor, offsets, path, optional models, prior,
    /// bounding_in, exited). Returns `{ok, keep, model:{unit,index}, used, band, dry, why, reason}` with keep in metres and
    /// used/band in inches; `{"ok": false, "reason"}` when the handle, unit or spec is not understood. No state is written.
    #[func]
    fn drag_price(&mut self, h: i64, unit: GString, spec: VarDictionary) -> VarDictionary {
        let Some(i) = self.index(h) else {
            return actcall::not_ok("unknown handle");
        };
        let seams = self.seams_for_step();
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        let slot = self.slab[i].as_ref().unwrap();
        actcall::drag_price_of(&slot.statics, &slot.cap.state, &unit.to_string(), terrain, seams, &spec)
    }

    /// Classify one sample when the drag has no activation handle for `move_difficult`.
    #[func]
    fn terrain_is_difficult(&self, terrain_type: i64) -> bool {
        i32::try_from(terrain_type).is_ok_and(nml_core::terrain::is_difficult)
    }

    /// Does the move check hold this drop of `unit` on handle `h` to the 6" Difficult cap? `drop` as `check_move` takes it
    /// (the mode is not read). `{"ok": true, "difficult": bool}` or `{"ok": false, "reason"}`. Reads only: the table's
    /// drag band asks it, so band and drop check never disagree.
    #[func]
    fn move_difficult(&mut self, h: i64, unit: GString, drop: VarDictionary) -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::not_ok("unknown handle") };
        let seams = self.seams_for_step();
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        let slot = self.slab[i].as_ref().unwrap();
        actcall::difficult_of(&slot.cap.state, &unit.to_string(), terrain, &drop, seams)
    }

    /// Does the drag leg `from` -> `to` (world XZ metres) touch Difficult terrain, or do `rules` ignore it?
    /// Stateless twin of `move_difficult` for a drag with no open move session: `legs` is flat
    /// `ax, az, bx, bz, radius_m` rows; `board` is the overlay's own board (`TerrainOverlay.sight`, rebuilt only when it changes).
    #[func]
    fn drag_difficult(&self, rules: Variant, legs: PackedFloat64Array, board: Gd<sightcall::NmlSight>, rules_epoch: i64) -> bool {
        let names = rule_names(&plain::any_array(&rules));
        let epoch = u32::try_from(rules_epoch).unwrap_or(0);
        if let Some(ans) = nml_core::unit::drag_difficult_override(&names, epoch) { return ans; }
        let board = board.bind();
        legs.as_slice().as_chunks::<5>().0.iter().any(|r| {
            nml_core::gate::crosses_difficult([r[0] as f32, 0.0, r[1] as f32], [r[2] as f32, 0.0, r[3] as f32], r[4], board.terrain(), epoch)
        })
    }

    /// FALL-REPLACE (D-27c): does a model of `unit` on handle `h` stand more than 1 in from its fallen model `model_slot`
    /// (`nml_core::sim::fall_replace_needed`)? The table's End-door lock asks it; false for an unknown handle, unit or slot.
    #[func]
    fn fall_replace_needed(&mut self, h: i64, unit: GString, model_slot: i64) -> bool {
        let Some(i) = self.index(h) else { return false };
        let st = &self.slab[i].as_ref().unwrap().cap.state;
        let (Some(&u), Ok(m)) = (st.roster.index.get(&unit.to_string()), usize::try_from(model_slot)) else { return false };
        nml_core::sim::fall_replace_needed(st, u, m)
    }

    /// Does `unit` on handle `h` recover from Shaken as a regiment block, which may turn in its idle activation
    /// (`nml_core::activation::recovers_as_block`)? False for an unknown handle or unit.
    #[func]
    fn recovers_as_block(&mut self, h: i64, unit: GString) -> bool {
        let (Some(i), seams) = (self.index(h), self.seams_for_step()) else { return false };
        let st = &self.slab[i].as_ref().unwrap().cap.state;
        st.roster.index.get(&unit.to_string()).is_some_and(|&u| nml_core::activation::recovers_as_block(st, u, seams.rules_epoch))
    }

    /// Where `unit`'s casualties on handle `h` stand back up if its owner brings them back (`nml_core::sim::revive_spots`):
    /// `[{"id": "dead:<member>:<k>", "at": Vector3}]`, each spot claimed before the next; a casualty with no legal spot is left out.
    /// The step's seams (the header's rules epoch), so the rings and the landing share one spot rule. Reads only, no die; empty for
    /// an unknown handle or unit.
    #[func]
    fn revive_spots(&mut self, h: i64, unit: GString) -> VarArray {
        let mut out = VarArray::new();
        let Some(i) = self.index(h) else { return out };
        let seams = self.seams_for_step();
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        let slot = self.slab[i].as_ref().unwrap();
        let Some(&si) = slot.cap.state.roster.index.get(&unit.to_string()) else { return out };
        for (id, at) in nml_core::sim::revive_spots(&slot.statics, &slot.cap.state, si, seams, terrain.is_valid().then_some(terrain)) {
            let mut d = VarDictionary::new();
            d.set("id", id.as_str());
            d.set("at", Vector3::new(at[0] as f32, at[1] as f32, at[2] as f32));
            out.push(&d.to_variant());
        }
        out
    }

    /// The Precision Spotter's once-per-ACTIVATION gate (`nml_core::sim::spot_round_open`): `false` when the
    /// unit's `spotted_round` stamp already names `current_round` (it spotted this round, the radial refuses a
    /// second pick). The table passes the stamp and round it reads; no board or session needed. Reads only.
    #[func]
    fn spot_round_open(&self, spotted_round: i64, current_round: i64) -> bool {
        nml_core::sim::spot_round_open(spotted_round, current_round)
    }

    /// The Precision Spotter picks open to `unit`'s chain on handle `h` (`nml_core::sim::spot_targets`), with the chain standing
    /// at `positions` (WORLD metres: the unit's alive models, then each joined hero's, as a `placed` input holds them; any other
    /// count keeps where the handle has them): `[{"bearer": key, "targets": [enemy keys in the entry's range and sight]}]`, one per
    /// bearer whose spot is still open this round. Reads only, no die: the radial rings these, the pick is `spot_target:<bearer>`.
    #[func]
    fn spot_targets(&mut self, h: i64, unit: GString, positions: PackedVector3Array) -> VarArray {
        let mut out = VarArray::new();
        let Some(i) = self.index(h) else { return out };
        let seams = self.seams_for_step();
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        let slot = self.slab[i].as_ref().unwrap();
        let Some(&si) = slot.cap.state.roster.index.get(&unit.to_string()) else { return out };
        let mut st = slot.cap.state.clone();
        let p: Vec<[f64; 3]> = positions.as_slice().iter().map(|v| [v.x as f64, v.y as f64, v.z as f64]).collect();
        let chain: Vec<usize> = std::iter::once(si).chain(st.attached[si].iter().copied().filter(|_| seams.hero_attach)).collect();
        if p.len() == chain.iter().map(|&u| st.positions[u].len()).sum::<usize>() {
            let mut at = 0;
            for u in chain {
                let n = st.positions[u].len();
                st.positions[u] = p[at..at + n].to_vec();
                at += n;
            }
        }
        for (bearer, targets) in nml_core::sim::spot_targets(&slot.statics, &st, si, seams, terrain.is_valid().then_some(terrain)) {
            let mut d = VarDictionary::new();
            d.set("bearer", st.roster.keys[bearer].as_str());
            d.set("targets", &targets.iter().map(|&t| st.roster.keys[t].as_str().to_variant()).collect::<VarArray>());
            out.push(&d.to_variant());
        }
        out
    }

    /// "Place for me" after a fall: the core's 1 in placer (`nml_core::sim::regroup_around`, ruling D14) for `unit` around
    /// its model `model_slot` on handle `h`. `{"ok": true, "positions": [Vector3 per model], "line"}` (line empty = nobody
    /// moved) or `{"ok": false, "reason"}`. Reads only: the table lands the positions as a move.
    #[func]
    fn regroup_around(&mut self, h: i64, unit: GString, model_slot: i64) -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::not_ok("unknown handle") };
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        actcall::regroup_of(&self.slab[i].as_ref().unwrap().cap.state, &unit.to_string(), model_slot, terrain)
    }

    /// T19 — the Hit & Run step the core's `tray_hit_and_run` takes for `unit` on handle `h` after its own attack: the
    /// gate (the family / the matching half, the mixed unit, once per round) and the move are the core's. `after_shoot`
    /// is the table's trigger (true after a volley, false after melee). Answers `{"ok": true, "moved", "mixed", "rule",
    /// "move_in", "units": {key: [Vector3, ..]}}` (the unit and its living joined heroes, world metres); the table lands
    /// the positions with its own writer. Reads only.
    #[func]
    fn hit_and_run(&mut self, h: i64, unit: GString, after_shoot: bool, attacked: bool) -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::not_ok("unknown handle") };
        let seams = self.seams_for_step();
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        let slot = self.slab[i].as_ref().unwrap();
        actcall::hit_and_run_of(&slot.statics, &slot.cap.state, &unit.to_string(), terrain, seams, after_shoot, attacked)
    }

    /// End-of-activation Dash step (`sim::dash_step`, `EPOCH_198_GRANT_SCOPE` 198) on handle `h`.
    #[func]
    fn dash_step(&mut self, h: i64, unit: GString, state: i64) -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::not_ok("unknown handle") };
        let (seams, absent) = (self.seams_for_step(), Terrain::absent());
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        let slot = self.slab[i].as_ref().unwrap();
        actcall::dash_step_of(&slot.statics, &slot.cap.state, &unit.to_string(), terrain, seams, state)
    }

    /// The step a player's unit may make after its shot: the rule, its inches (`move_in`) and the round stamp a step of
    /// `distance_in` leaves. It moves nothing and spends nothing. `each`: the members of a joined unit are asked one by one.
    #[func]
    fn hit_and_run_proposal(&mut self, h: i64, unit: GString, distance_in: f64, shot_round: i64, replacing: bool) -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::not_ok("unknown handle") };
        let epoch = self.seams_for_step().rules_epoch;
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let state = &self.slab[i].as_ref().unwrap().cap.state;
        let Some(&si) = state.roster.index.get(&unit.to_string()) else { return actcall::not_ok("unknown unit") };
        let a = nml_core::sim::hit_and_run_proposal(reg, state, si, epoch, distance_in, shot_round, replacing);
        vdict! { "ok" => true, "refused" => a.refused, "hit_and_run_round" => a.hit_and_run_round,
            "rule" => a.rule.as_str(), "move_in" => a.move_in, "log" => a.log.as_str(), "note" => a.note.as_str(), "each" => a.each }
    }

    /// The charge close-in (`nml_core::mv::close_in`, from `EPOCH_113_CHARGE_CLOSE_IN`): on handle `h` (the board after the
    /// charge move and the snap), every model of `charger` (and its joined heroes) not yet in base contact with `target` is
    /// re-placed from `origins` (WORLD metres, where each stood before the charge: the unit's alive models, then each joined
    /// hero's) within `band_in` inches, into base contact or as close as possible, keeping coherency.
    /// `{"ok": true, "moved": int, "units": {key: Array of Vector3}}` (alive order per unit) or `{"ok": false, "reason"}`.
    #[func]
    fn charge_close_in(&mut self, h: i64, charger: GString, target: GString, origins: PackedVector3Array, band_in: Variant,
        rules_epoch: i64) -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::not_ok("unknown handle") };
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        actcall::close_in_of(&self.slab[i].as_ref().unwrap().cap.state, terrain, &charger.to_string(), &target.to_string(),
            &origins, &band_in, u32::try_from(rules_epoch).unwrap_or(0))
    }

    /// One straight Aircraft trail per model, packed as successive start/end pairs in world metres.
    /// Both heading and table half extents use the XZ plane.
    #[func]
    fn aircraft_trails(&self, starts: PackedVector3Array, heading: Vector2, move_in: f64, half_m: Vector2) -> PackedVector3Array {
        let points: Vec<_> = starts.as_slice().iter().map(|p| [p.x, p.y, p.z]).collect();
        nml_core::mv::step::aircraft_trails(&points, [heading.x, heading.y], move_in, [half_m.x as f64, half_m.y as f64])
            .into_iter().flatten().map(|[x, y, z]| Vector3::new(x, y, z)).collect()
    }

    /// The move door (one-core-move B1): one automatic move of `unit` on handle `h` (the board before it), solved by the
    /// core's own executor and checked by its legality checker before the table lands it. `kind` 3 = a charge on `target`
    /// (`charge_move`, then the snap; `dest` unread); any other kind (an Advance, a Rush, a move away, a consolidation, a
    /// separation, Hit & Run) = a plain move toward `dest` (world metres) within `band_in` inches. `fast` / `guard` are the
    /// planner's per-game statics. Answers `movecall::unit_move_of` (`ok` false + `reason` + `illegal` = the table holds;
    /// `torn` = the landing leaves the unit out of coherency).
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn unit_move(&mut self, h: i64, unit: GString, kind: i64, dest: Vector3, target: GString, band_in: Variant, fast: bool,
        guard: i64, rules_epoch: i64, player: bool) -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::not_ok("unknown handle") };
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        let (unit, target) = (unit.to_string(), target.to_string());
        let ask = movecall::Ask { unit: &unit, kind, dest, target: &target, band_in: &band_in, fast, guard,
            rules_epoch: u32::try_from(rules_epoch).unwrap_or(0), player };
        movecall::unit_move_of(&self.slab[i].as_ref().unwrap().cap.state, terrain, &ask)
    }

    /// The move door's Aircraft run (one-core-move MV-6): `unit`'s mandatory straight run on handle `h` along `heading`
    /// (XZ) for `move_in` inches inside the table's half extents `half_m` (world metres), checked by the door's legality
    /// checker; answers `movecall::aircraft_move_of` in `unit_move`'s shape (`ok` false = the table holds).
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn aircraft_move(&mut self, h: i64, unit: GString, heading: Vector2, move_in: f64, half_m: Vector2, rules_epoch: i64,
        rows: PackedFloat64Array) -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::not_ok("unknown handle") };
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        movecall::aircraft_move_of(&self.slab[i].as_ref().unwrap().cap.state, terrain, &unit.to_string(), [heading.x, heading.y],
            move_in, [half_m.x as f64, half_m.y as f64], u32::try_from(rules_epoch).unwrap_or(0), contact_bases(&rows, rules_epoch))
    }

    /// The fraction of a flight that fits, and the clearance at its requested end in metres.
    #[func]
    fn aircraft_lane(&self, rows: PackedFloat64Array, delta: Vector2, half: Vector2, rules_epoch: i64) -> Vector2 {
        let (scale, margin) = nml_core::mv::step::aircraft_lane(&contact_bases(&rows, rules_epoch),
            [delta.x, 0.0, delta.y], [half.x as f64, half.y as f64]);
        Vector2::new(scale as f32, margin as f32)
    }

    /// DOOR (T25): whether `unit` may take an activation of its own on handle `h` at `rules_epoch` — the core's
    /// `State::can_activate_table`, the table's own reading (`SoloController.is_eligible`): a joined hero never
    /// activates alone, except that one whose host is wiped out fights on alone (GF Advanced Rules v3.5.1 p.14,
    /// from `EPOCH_139_LONE_HERO_ACTIVATES`). False on an unknown handle or unit key.
    #[func]
    fn unit_can_activate(&mut self, h: i64, unit: GString, player: i64, rules_epoch: i64) -> bool {
        let Some(i) = self.index(h) else { return false };
        let slot = self.slab[i].as_ref().unwrap();
        let st = &slot.cap.state;
        let Some(u) = st.roster.index.get(&unit.to_string()).copied() else { return false };
        st.can_activate_table(u, player, u32::try_from(rules_epoch).unwrap_or(0))
    }

    /// Indices into the friendly activation pool. A bearer index of -1 means it has already left the pool.
    #[func]
    fn coordinate_receivers(&self, alive: bool, bearer: i64, reach: f64, gaps: PackedFloat64Array) -> PackedInt64Array {
        nml_core::round::coordinate_receivers(alive, usize::try_from(bearer).ok(), reach, gaps.as_slice())
            .into_iter().map(|i| i as i64).collect()
    }

    #[func]
    fn coordinate_reservation(&self, offered: PackedInt64Array, chosen: i64, ai: bool) -> VarDictionary {
        let Some(r) = nml_core::round::coordinate_reservation(offered.as_slice(), chosen, ai) else {
            return VarDictionary::new();
        };
        vdict! { "via_coordinate" => r.via_coordinate, "hold" => r.hold, "forced" => r.forced }
    }

    #[func]
    fn coordinate_hold(&self, id: i64, alive: bool, acted: bool, reserve: bool, actor: Variant) -> VarDictionary {
        let (hold, lapsed) = nml_core::round::coordinate_hold(id, alive, acted, reserve, actor.try_to::<i64>().ok());
        vdict! { "hold" => hold, "lapsed" => lapsed }
    }

    #[func]
    fn coordinate_reply_debt(&self, via_coordinate: bool) -> i64 {
        nml_core::round::coordinate_reply_debt(via_coordinate)
    }

    #[func]
    fn coordinate_refusal(&self, alive: bool, via_coordinate: bool, candidates: i64, shaken: bool, rules_epoch: i64) -> GString {
        GString::from(nml_core::round::coordinate_refusal(alive, via_coordinate, candidates, shaken,
            rules_epoch.clamp(0, i64::from(u32::MAX)) as u32))
    }

    /// Positions in metres, host models followed by joined heroes in table order.
    #[func]
    fn intent_moved(&self, action: i64, before: PackedVector3Array, after: PackedVector3Array) -> bool {
        let points = |rows: &PackedVector3Array| rows.as_slice().iter().map(|p| [p.x, p.y, p.z]).collect::<Vec<_>>();
        nml_core::sim::intent_moved(action, &points(&before), &points(&after))
    }

    /// Ordered [path index, moved round] pairs for the animation's model owners.
    #[func]
    fn animated_move_stamps(&self, round: i64, owners: PackedInt64Array) -> PackedInt64Array {
        nml_core::sim::animated_move_stamps(round, owners.as_slice()).into_iter()
            .flat_map(|(index, stamp)| [index as i64, stamp]).collect()
    }

    /// One owner's on-table units in army order. Rows are activated, alive, host alive (-1 if unattached).
    /// Refuse the whole set if an old record and the table disagree about a lone hero.
    #[func]
    fn activation_set(&self, ids: PackedStringArray, rows: PackedInt64Array, rules_epoch: i64) -> VarDictionary {
        let (facts, rest) = rows.as_slice().as_chunks::<3>();
        if !rest.is_empty() || facts.len() != ids.len() { return actcall::not_ok("activation rows"); }
        let epoch = u32::try_from(rules_epoch).unwrap_or(0);
        let mut eligible = PackedStringArray::new();
        let mut reasons = VarDictionary::new();
        for (id, &[activated, alive, host_alive]) in ids.as_slice().iter().zip(facts) {
            let host = (host_alive >= 0).then_some(host_alive);
            let blocker = nml_core::state::activation_blocker(activated != 0, alive, host, epoch);
            if blocker == Some("legacy_host") { return actcall::not_ok("legacy_host"); }
            if blocker.is_none() { eligible.push(id); }
            reasons.set(id, blocker.unwrap_or("eligible"));
        }
        vdict! { "ok" => true, "ids" => &eligible, "reasons" => &reasons }
    }

    /// Keep row indices alongside the IDs so an unmatched roster can recover the exact live objects.
    #[func]
    fn activation_supplement(&self, ids: PackedStringArray, rows: PackedInt64Array, human: bool, pool: i32) -> VarDictionary {
        let (facts, rest) = rows.as_slice().as_chunks::<4>();
        if !rest.is_empty() || facts.len() != ids.len() || pool < 0 { return actcall::not_ok("passenger rows"); }
        let (pending, total) = nml_core::state::activation_supplement(human, pool as usize, facts);
        let mut passengers = PackedStringArray::new();
        let mut indices = PackedInt64Array::new();
        for i in pending {
            passengers.push(&ids.as_slice()[i]);
            indices.push(i as i64);
        }
        vdict! { "ok" => true, "ids" => &passengers, "indices" => &indices, "total" => total as i64 }
    }

    /// Live roster facts only. A null ride flag means the unit is not embarked.
    #[func]
    fn live_unit_eligible(&self, activated: bool, alive: i64, host_alive: i64, held: bool, ride_held: Variant, ai: bool) -> bool {
        nml_core::state::live_unit_eligible(activated, alive, (host_alive >= 0).then_some(host_alive),
            held, ride_held.try_to::<bool>().ok(), ai)
    }

    #[func]
    fn passenger_action(&self, fits: bool, placed: bool, has_foe: bool, preferred_move: i64) -> VarDictionary {
        let report = nml_core::sim::passenger_action(fits, placed, has_foe, preferred_move);
        vdict! { "disembarked" => report.disembarked, "action" => report.action,
            "shoot" => report.shoot, "can_shoot" => report.shoot }
    }

    /// Ask for the same board facts lazily. Gap and sight providers can call this core
    /// again, so keep no borrow of the instance while sampling them.
    #[func(gd_self)]
    fn post_move_fire(
        _this: Gd<Self>, intent: VarDictionary,
        gap: Callable, sight: Callable, waiver: Callable, granted: Callable, cumbersome: Callable,
    ) -> VarDictionary {
        use nml_core::sim::PostMoveFire::*;
        let fields = nml_core::sim::FireIntent {
            kind: plain::int(&intent.get("action").unwrap_or_default()),
            shoot: plain::flag(&intent.get("shoot").unwrap_or_default()),
            quick: plain::flag(&intent.get("quick_shot").unwrap_or_default()),
            reach: plain::num(&intent.get("shoot_range_in").unwrap_or_default()),
            player: plain::text(&intent.get("source").unwrap_or_default()) == "player",
            rules_epoch: intent.get("rules_epoch").and_then(|v| v.try_to::<u32>().ok()).unwrap_or(0),
            aircraft_centre_in: intent.get("aircraft_centre_in").map(|v| plain::num(&v)),
        };
        let heavy = || plain::flag(&cumbersome.call(&[]));
        let answer = if let Some(ok) = intent.get("fires") {
            nml_core::sim::post_move_fire_if(fields, || plain::flag(&ok), heavy)
        } else { nml_core::sim::post_move_fire(fields,
            || gap.call(&[]).try_to::<f64>().unwrap_or(f64::INFINITY),
            || plain::flag(&sight.call(&[])), || plain::flag(&waiver.call(&[])),
            || plain::flag(&granted.call(&[])), heavy) };
        vdict! { "direct" => matches!(answer, Direct | QuickShot), "quick" => answer == QuickShot,
            "retry" => matches!(answer, Retarget | Explain), "pick" => answer == Retarget }
    }

    /// Eligibility per enemy candidate of the post-move fallback scan. `reach_in` and `gap_in`
    /// are the core's reach and gap answers; `sight` and `granted` are asked only when needed.
    #[func(gd_self)]
    fn fallback_shot_eligible(_this: Gd<Self>, candidates: VarArray, epoch: u32, sight: Callable, granted: Callable) -> VarArray {
        let rows: Vec<_> = candidates.iter_shared().map(|value| {
            let row = value.try_to::<VarDictionary>().unwrap_or_default();
            let flag = |key: &str| plain::flag(&row.get(key).unwrap_or_default());
            nml_core::sim::ShotCandidate {
                reserve: flag("reserve"), destroyed: flag("destroyed"),
                combined_alive: plain::int(&row.get("combined_alive").unwrap_or_default()),
                attached: flag("attached"), reach_in: plain::int(&row.get("reach_in").unwrap_or_default()),
                gap_in: plain::num(&row.get("gap_in").unwrap_or_default()), indirect: flag("indirect"),
            }
        }).collect();
        let verdicts = nml_core::sim::fallback_shot_eligible(&rows, epoch,
            |i| plain::flag(&sight.call(&[(i as i64).to_variant()])),
            |i| plain::flag(&granted.call(&[(i as i64).to_variant()])));
        let mut out = VarArray::new();
        for ok in verdicts {
            out.push(&ok.to_variant());
        }
        out
    }

    /// GF/AoF 3.6.1 pp. 1-2 Shooting: why an armed unit has no shot (`sim::NoShotExplanation`).
    /// `candidates` carries the enemy rows; `sight` is asked lazily for an in-range row.
    #[func(gd_self)]
    fn no_shot_reason(_this: Gd<Self>, has_board: bool, base_range_in: i64, candidates: VarArray, sight: Callable) -> VarDictionary {
        let rows: Vec<_> = candidates.iter_shared().map(|value| {
            let row = value.try_to::<VarDictionary>().unwrap_or_default();
            let flag = |key: &str| plain::flag(&row.get(key).unwrap_or_default());
            nml_core::sim::NoShotCandidate {
                destroyed: flag("destroyed"), reserve: flag("reserve"), attached: flag("attached"),
                reach_in: plain::int(&row.get("reach_in").unwrap_or_default()),
                gap_in: plain::num(&row.get("gap_in").unwrap_or_default()),
            }
        }).collect();
        let answer = nml_core::sim::no_shot_reason(has_board, base_range_in, &rows,
            |i| plain::flag(&sight.call(&[(i as i64).to_variant()])));
        let cause = answer.cause.code();
        vdict! {
            "cause" => cause,
            "count" => answer.in_range_no_los,
            "nearest_in" => answer.nearest_in.unwrap_or(0.0),
            "range_in" => answer.base_range_in,
        }
    }

    /// GF/AoF 3.6.1 pp. 1-2 Shooting: the held reading of a unit's round stamp (`sim::unit_held`).
    #[func]
    fn unit_held(&self, moved_round: i64, round: i64) -> bool {
        nml_core::sim::unit_held(moved_round, round)
    }

    /// A range bonus may query this instance again. Hold no borrow across the callback.
    #[func(gd_self)]
    fn joined_shoot_reach(_this: Gd<Self>, members: VarArray, epoch: u32, bonus: Callable) -> i64 {
        use nml_core::sim::MemberReach;
        let rows: Vec<_> = members.iter_shared().map(|value| {
            let row = value.try_to::<VarDictionary>().unwrap_or_default();
            let guns = row.get("guns").and_then(|v| v.try_to::<VarArray>().ok()).unwrap_or_default();
            MemberReach {
                alive: plain::flag(&row.get("alive").unwrap_or_default()),
                guns: guns.iter_shared().filter_map(|v| {
                    let pair = v.try_to::<VarArray>().ok()?;
                    Some((plain::int(&pair.get(0)?), plain::int(&pair.get(1)?)))
                }).collect(),
            }
        }).collect();
        nml_core::sim::joined_shoot_reach(&rows, epoch, |i| plain::int(&bonus.call(&[(i as i64).to_variant()])))
    }

    /// DOOR-R, the core's shooting reach (`nml_core::sim::shoot_reach`) on handle `h`: `shooter`'s range bonus and the printed
    /// `range_in` (plus that bonus when `with_bonus`) against `target` as the volley's sight gate measures it (Aircraft cut,
    /// then live Ranged Shrouding, whole inches). Either key may be "" (no bonus / the range as given). `{"ok": true, "bonus_in", "reach_in", "aircraft_cut_in",
    /// "shroud"}` or `{"ok": false, "reason"}`. Reads only.
    #[func]
    fn shoot_reach(&mut self, h: i64, shooter: GString, target: GString, range_in: f64, with_bonus: bool, rules_epoch: i64)
        -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::not_ok("unknown handle") };
        let slot = self.slab[i].as_ref().unwrap();
        reach_dict(&slot.statics, &slot.cap.state, &shooter, &target, range_in, with_bonus, rules_epoch)
    }

    /// Keeps a copy of handle `h`'s state as the reach board (replacing the last one); false on an unknown handle.
    /// The caller still owns and releases `h`.
    #[func]
    fn reach_board_adopt(&mut self, h: i64) -> bool {
        let Some(i) = self.index(h) else { return false };
        let slot = self.slab[i].as_ref().unwrap();
        self.reach_board = Some((slot.cap.state.clone(), Rc::clone(&slot.statics)));
        true
    }

    /// Drops the reach board.
    #[func]
    fn reach_board_clear(&mut self) {
        self.reach_board = None;
    }

    /// `shoot_reach` on the reach board; `{"ok": false, "reason": "no reach board"}` without one.
    #[func]
    fn shoot_reach_board(&mut self, shooter: GString, target: GString, range_in: f64, with_bonus: bool, rules_epoch: i64)
        -> VarDictionary {
        let Some((st, statics)) = self.reach_board.as_ref() else { return actcall::not_ok("no reach board") };
        reach_dict(statics, st, &shooter, &target, range_in, with_bonus, rules_epoch)
    }

    /// One target on the current board, with the same seam settings as volley_shots.
    #[func]
    fn shot_preview(&mut self, unit: GString, target: GString, held: bool) -> VarDictionary {
        let seams = self.seams_for_step();
        let Some((st, statics)) = self.reach_board.as_ref() else { return VarDictionary::new() };
        let index = |key: GString| st.roster.index.get(&key.to_string()).copied();
        let (Some(si), Some(ti)) = (index(unit), index(target)) else { return VarDictionary::new() };
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        let (fires, gap, reach) = nml_core::sim::shot_preview(statics, st, si, ti, terrain, held, seams);
        vdict! { "fires" => fires, "gap_in" => gap, "reach_in" => reach as i64,
            "shortfall" => (gap - reach).max(0.), "sight" => !fires && gap <= reach }
    }

    /// The inches the block `unit` may Charge `target` on the reach board (`nml_core::activation::block_charge_reach`);
    /// `started` = the inches rolled at its activation's start. 0 without a board or for an unknown unit. Reads only.
    #[func]
    fn block_charge_reach(&mut self, unit: GString, target: GString, started: Variant, rules_epoch: i64) -> f64 {
        let Some((st, statics)) = self.reach_board.as_ref() else { return 0.0 };
        let index = |key: GString| st.roster.index.get(&key.to_string()).copied();
        let (Some(si), Some(ti)) = (index(unit), index(target)) else { return 0.0 };
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        let seams = nml_core::io::Seams { rules_epoch: u32::try_from(rules_epoch).unwrap_or(0), ..Default::default() };
        nml_core::activation::block_charge_reach(statics, st, si, ti, &actcall::start_inches(started), seams, terrain)
    }

    /// `unit`'s charge band against `target` on the reach board (`nml_core::activation::charge_vs`): `band_in` plus the target's
    /// attackers-side Rapid Charge grant as the core's charge reads it, then the target's Melee Shrouding, at `rules_epoch`.
    /// Answers `{"ok": true, "rapid_mark_in", "charge", "charge_band", "shroud": [penalty_in, floor_in] or []}` or
    /// `{"ok": false, "reason"}` (no reach board, an unknown unit).
    #[func]
    fn charge_vs_board(&mut self, unit: GString, target: GString, band_in: Variant, rules_epoch: i64) -> VarDictionary {
        let Some((st, statics)) = self.reach_board.as_ref() else { return actcall::not_ok("no reach board") };
        actcall::charge_vs_of(statics, st, &unit.to_string(), &target.to_string(), &band_in, u32::try_from(rules_epoch).unwrap_or(0))
    }

    /// DOOR-I: `nml_core::sim::indirect_sight_waiver` read with no board - whether the shooter's own Indirect weapons
    /// waive the sight test when its action is (`held`) or is not Hold. `profiles` are the table's profile dictionaries
    /// of the shooter and (for the chain) its joined heroes, built at `rules_epoch` (`UnitStatic::build_for`).
    #[func]
    fn indirect_waiver(&mut self, profiles: VarArray, held: bool, rules_epoch: i64) -> bool {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let epoch = rules_epoch.max(0) as u32;
        let statics: Vec<UnitStatic> = profiles.iter_shared()
            .filter_map(|v| v.try_to::<VarDictionary>().ok())
            .map(|d| UnitStatic::build_for(reg, &crate::plain::profile_of(&d), epoch))
            .collect();
        nml_core::sim::indirect_sight_waiver(&statics, held)
    }

    /// Charge declaration gate (one-core-move MV-9b): on handle `h`, asks `MoveRules::charge_reach` whether `unit`'s
    /// executable charge corridor reaches base contact with `target` within `band_in` at `rules_epoch`.
    /// Returns `{"ok": true, "reaches", "band_in_used", "arc_in", "remaining_in", "residual_in", "failed_clauses", "reason"}`
    /// or `{"ok": false, "reason"}`.
    #[func]
    fn charge_reach(&mut self, h: i64, unit: GString, target: GString, band_in: Variant, rules_epoch: i64) -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::not_ok("unknown handle") };
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        movecall::charge_reach_of(&self.slab[i].as_ref().unwrap().cap.state, terrain, &unit.to_string(),
            &target.to_string(), &band_in, u32::try_from(rules_epoch).unwrap_or(0))
    }

    /// Whether a charge declaration on handle `h` runs its corridor probe (`CoreActivation.charge_gate`'s `probe`):
    /// the nearest charger/target base-shape pair has a finite gap and a non-degenerate table-plane direction
    /// (`nml_core::mv::step::charge_needs_probe`). False on an unknown handle or unit key.
    #[func]
    fn charge_needs_probe(&mut self, h: i64, unit: GString, target: GString) -> bool {
        let Some(i) = self.index(h) else { return false };
        let st = &self.slab[i].as_ref().unwrap().cap.state;
        let (Some(&si), Some(&ti)) = (st.roster.index.get(&unit.to_string()), st.roster.index.get(&target.to_string()))
        else { return false };
        nml_core::mv::step::charge_needs_probe(st, si, ti)
    }

    /// The charge declaration gate (`movecall::charge_gate_of`): on handle `h`, the rule clauses of `nml_core::gate::charge_clauses`
    /// for `unit` charging `target` (Aircraft, `gap_in` over `band_in`, the p.11 difficult cap between the unit centres `from` and
    /// `to`), each on its own, then - when they pass and `probe` is set - the executable corridor (`MoveRules::charge_reach`).
    /// `band_in` is the caller's band with Melee Shrouding and the Rapid Charge Mark folded. Answers `{"ok": true, "aircraft",
    /// "out_of_band", "difficult", "probed", "reachable", "effective_band_in", "arc_in", "remaining_in", "residual_in",
    /// "failed_clauses", "reason", "clause"}` or `{"ok": false, "reason"}`.
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn charge_gate(&mut self, h: i64, unit: GString, target: GString, band_in: Variant, gap_in: f64, from: Vector3, to: Vector3,
        probe: bool, rules_epoch: i64) -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::not_ok("unknown handle") };
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        movecall::charge_gate_of(&self.slab[i].as_ref().unwrap().cap.state, terrain, &unit.to_string(), &target.to_string(),
            &band_in, gap_in, from, to, probe, u32::try_from(rules_epoch).unwrap_or(0))
    }

    /// The move-to-point difficult cap (`movecall::reach_capped_of`, `nml_core::gate::reach_capped`): on handle `h`, is
    /// `unit`'s move of `dist_in` inches from `from` to `to` (world metres) held to 6" by difficult ground on every corridor
    /// (Strider / Flying exempt)? Answers `{"ok": true, "capped", "held_in"}` or `{"ok": false, "reason"}`.
    #[func]
    fn reach_capped(&mut self, h: i64, unit: GString, dist_in: f64, from: Vector3, to: Vector3) -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::not_ok("unknown handle") };
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        let epoch = self.header.as_ref().map(|h| h.knobs.rules_epoch).unwrap_or(0);
        movecall::reach_capped_of(&self.slab[i].as_ref().unwrap().cap.state, terrain, &unit.to_string(), dist_in, from, to, epoch)
    }

    /// The defender's pile-in (`nml_core::mv::step::MoveRules::pile_in_state`; the book pile-in from
    /// `EPOCH_113_CHARGE_CLOSE_IN`): on handle `h`, `defender` (and its joined heroes) piles in up to 3" against `charger`.
    /// Answers as `charge_close_in`, the units being the defender's.
    #[func]
    fn pile_in(&mut self, h: i64, defender: GString, charger: GString, rules_epoch: i64) -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::not_ok("unknown handle") };
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        actcall::pile_in_of(&self.slab[i].as_ref().unwrap().cap.state, terrain, &defender.to_string(), &charger.to_string(),
            u32::try_from(rules_epoch).unwrap_or(0))
    }

    /// May the models of the units `unit_ids` (roster keys) REST where they stand on handle `h`?
    /// `{"ok": bool, "illegal": [{"unit", "model", "kind", "other", "other_model", "by_in"}]}` (`nml_core::mv::legal`), or
    /// `{"ok": false, "reason"}` for an unknown handle or key. Reads only; a `done` step carries the same list as `"illegal"`.
    #[func]
    fn check_rest(&mut self, h: i64, unit_ids: PackedStringArray) -> VarDictionary {
        let Some(i) = self.index(h) else { return actcall::not_ok("unknown handle") };
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map(|hd| &hd.terrain).unwrap_or(&absent);
        let epoch = self.header.as_ref().map(|h| h.knobs.rules_epoch).unwrap_or(0);
        actcall::rest_of(&self.slab[i].as_ref().unwrap().cap.state, terrain, &unit_ids, epoch)
    }

    /// One-core P3 (O5) + Firefight step 7: may a unit begin its activation? `open_name` = the unit whose
    /// activation is open ("" = nobody); also refuses a loaded header that mixes game systems.
    /// `{"ok": true}` or `{"ok": false, "reason", "lines"}`.
    #[func]
    fn check_begin(&self, open_name: GString) -> VarDictionary {
        let systems: Vec<&str> = self.header.as_ref()
            .map(|hd| hd.profiles.list.iter().map(|p| p.game_system.as_str()).collect())
            .unwrap_or_default();
        actcall::begin_of(&open_name.to_string(), &systems)
    }

    /// Round end on handle `h` (`nml_core::round::end_round_full`), covering plain and marker missions
    /// (secret reveals, relic pickups, destructible markers, round/end VP). `words` = `{"labels": {player id: label},
    /// "cite": String, "placed_by": {unit key: rule}}`. Returns `{"owners", "vp", "vp_memo", "lines", "markers",
    /// "destroy_seq", "reveals", "carried", "handle"}` or `{"refused": reason}`. Secret `"trap"` reveals emit
    /// `reveals` entries without rolling trap hits; the caller rolls D6+1 trap hits on each `"trap"` reveal.
    #[func]
    fn round_end(&mut self, h: i64, words: VarDictionary) -> VarDictionary {
        let Some((mut cap, statics)) = self.copy_of(h) else { return roundcall::refused("unknown handle") };
        match roundcall::words_of(&words) {
            Ok(w) => {
                let res = nml_core::round::end_round_full(&statics, &mut cap.state, &w);
                let mut out = roundcall::end_of(&cap.state, &res);
                out.set("handle", self.push(Slot { cap, statics }));
                out
            }
            Err(reason) => {
                self.last_error = reason.to_string();
                roundcall::refused(reason)
            }
        }
    }

    /// Referee end-of-game verdict ("p1" / "p2" / "draw") for handle `h` (0 = pure `args` verdict).
    /// Returns `""` on an unknown handle or a role mission (`escort`/`extract`) missing `table_w_in`/`table_d_in`.
    #[func]
    fn mission_winner(&mut self, h: i64, args: VarDictionary) -> GString {
        if h == 0 {
            return GString::from(roundcall::mission_winner_of(None, &args));
        }
        let Some(i) = self.index(h) else { return GString::new() };
        let st = &self.slab[i].as_ref().unwrap().cap.state;
        GString::from(roundcall::mission_winner_of(Some(st), &args))
    }

    /// The round-begin reset for live table members, also before a handle is available.
    #[func]
    fn round_fatigue_resets(&self, flags: Dictionary<i64, bool>) -> PackedInt64Array {
        nml_core::round::fatigue_resets(flags.iter_shared()).collect()
    }

    /// One-core P3 (N3 b): the round begin on handle `h` (`nml_core::round::begin_round`). `finished_first` = the side
    /// that finished activating first last round, 0 = none (the head count). While any reserve waits,
    /// the opener is 0 and lines are empty. Expiry and fatigue resets still apply. Returns `{"opener", "lines": [..],
    /// "expired_buffs": {unit_id: [{"index", "spell", "scope"}]}, "fatigue_resets": [unit_id, ...],
    /// "handle"}` (the next round's state, on a NEW handle),
    /// or `{"refused": reason}` for an unknown handle.
    #[func]
    fn round_begin(&mut self, h: i64, finished_first: i64) -> VarDictionary {
        let Some((mut cap, statics)) = self.copy_of(h) else { return roundcall::refused("unknown handle") };
        let res = nml_core::round::begin_round(&statics, &mut cap.state, (finished_first != 0).then_some(finished_first));
        let mut out = roundcall::begin_of(&res);
        out.set("handle", self.push(Slot { cap, statics }));
        out
    }

    /// Round stamps may arrive as floats after a JSON save round trip.
    #[func]
    fn replied_this_round(&self, mark: Variant, round: i64) -> bool {
        use nml_core::round::ReplyMark;
        let saved = match mark.get_type() {
            VariantType::BOOL => ReplyMark::Legacy(mark.to::<bool>()),
            VariantType::INT | VariantType::FLOAT => ReplyMark::Round(plain::int(&mark)),
            _ => ReplyMark::Absent,
        };
        nml_core::round::replied_this_round(saved, round)
    }

    #[func]
    fn tracks_second_wind_start(&self, epoch: i64) -> bool {
        nml_core::sim::tracks_second_wind_start(u32::try_from(epoch).unwrap_or(0))
    }

    /// Army order. After the five unit facts (`second_wind_host`) come the hero count, (alive, rule count) pairs and host fractions.
    #[func]
    fn second_wind_pool(&self, rows: VarArray, uses: i64, starting: i64, epoch: i64, selected: i64) -> VarDictionary {
        let epoch = u32::try_from(epoch).unwrap_or(0);
        let mut pool = nml_core::sim::SecondWindPool::default();
        let mut eligible = PackedInt64Array::new();
        let Ok(rows) = rows.iter_shared().map(|r| r.try_to::<PackedInt64Array>()).collect::<Result<Vec<_>, _>>()
            else { return actcall::not_ok("carrier row"); };
        let Some(facts) = rows.iter().map(|v| v.as_slice().first_chunk::<5>().copied()).collect::<Option<Vec<_>>>()
            else { return actcall::not_ok("carrier facts"); };
        for (i, v) in rows.iter().enumerate() {
            let &[alive, reserve, _, activated, _, count, ref tail @ ..] = v.as_slice()
                else { return actcall::not_ok("carrier facts"); };
            let (attached, used) = nml_core::sim::second_wind_host(epoch, &facts, i);
            let Some((heroes, fractions)) = usize::try_from(count).ok().and_then(|n| n.checked_mul(2))
                .and_then(|n| tail.split_at_checked(n)) else { return actcall::not_ok("joined heroes"); };
            let (joined, _) = heroes.as_chunks::<2>();
            let members = joined.iter().map(|&[alive, rules]| (alive, rules > 0));
            if !nml_core::sim::second_wind_members(epoch, members) { continue; }
            if pool.offer(alive, reserve != 0, attached, activated != 0, used, fractions) {
                eligible.push(i as i64);
            }
        }
        let start = (starting >= 0).then_some(starting);
        let reopen = pool.reopen(uses, start, eligible.as_slice(), selected).map(|d| {
            vdict! { "uses" => d.uses, "used" => d.used, "activated" => d.activated, "fatigued" => d.fatigued,
                "locks_open" => nml_core::sim::second_wind_opens_locks(epoch) }
        }).unwrap_or_default();
        vdict! { "ok" => true, "eligible" => &eligible, "starting" => pool.starting,
            "open" => pool.open(uses, start), "reopen" => &reopen }
    }

    /// The next round's opener, asked after the round-start arrivals landed (`round::round_opener`): `finished_first`
    /// unless it has no unit on the table and the other side has one.
    #[func]
    fn round_opener(&self, finished_first: i64, has_first: bool, has_other: bool) -> i64 {
        nml_core::round::round_opener(finished_first, has_first, has_other)
    }

    /// Who is on turn at a round start, asked after the round-start arrivals landed (`round::first_turn`): the opener,
    /// the other side when the opener has no unit on the table, 0 when neither side has one.
    #[func]
    fn first_turn(&self, finished_first: i64, has_first: bool, has_other: bool) -> i64 {
        nml_core::round::first_turn(finished_first, has_first, has_other)
    }

    /// Whether the AI climbs at `rules_epoch` (`acts::climb_on`: from `EPOCH_70_TRAY_EXACT`).
    #[func]
    fn climb_on(&self, rules_epoch: i64) -> bool {
        nml_core::acts::climb_on(rules_epoch.max(0) as u32)
    }

    /// The order of the beats at the start of every round after the first for a record stamped `rules_epoch`
    /// (`round::round_start_beats`): names from "growth", "mobile_marker", "recovery", "ambush", "reinforcement". The table
    /// runs each beat in this order.
    #[func]
    fn round_start_beats(&self, rules_epoch: i64) -> PackedStringArray {
        nml_core::round::round_start_beats(rules_epoch.clamp(0, i64::from(u32::MAX)) as u32).iter().map(|b| GString::from(*b)).collect()
    }

    /// One Growth Markers registry entry at the round sweep, without mutating its carrier. `flags` also names the `rule` and
    /// gives the whole `unit` it is on (`AiEv.rules_view` of the host), for the rules that ask for most models.
    #[func]
    fn growth_round_award(&self, epoch: i64, opening: bool, flags: VarDictionary, params: VarDictionary, before: i64) -> VarDictionary {
        use nml_core::round::{growth_needs_most, growth_round_award, GrowthCarrier};
        let flag = |k: &str| plain::flag(&flags.get(k).unwrap_or_default());
        let rule = flags.get("rule").map_or(String::new(), |v| plain::text(&v));
        let (host, heroes) = plain::rules_unit(&plain::sub_dict(&flags, "unit"));
        let epoch = epoch.clamp(0, i64::from(u32::MAX)) as u32;
        let carrier = GrowthCarrier {
            minority: growth_needs_most(&rule, epoch)
                && !nml_core::unit::table_rule_on(&host, &heroes, &rule, nml_core::unit::TableQuantifier::Most, epoch),
            alive: flag("alive"), reserve: flag("reserve"), attached: flag("attached"),
            shaken: flag("shaken"), host_shaken: flag("host_shaken"),
        };
        let per_round = plain::flag(&params.get("per_round").unwrap_or_default());
        let cap = params.get("max_markers").map_or(4, |v| plain::int(&v));
        let mut out = VarDictionary::new();
        if let Some((reason, after)) = growth_round_award(epoch, opening, carrier, per_round, before, cap) {
            out.set("reason", reason);
            out.set("after", after);
            out.set("cap", cap);
        }
        out
    }

    /// Whether the round-1 opening sweeps the growth markers after the Rapid Ambush arrivals (`round::opening_growth_after_arrivals`).
    #[func]
    fn opening_growth_after_arrivals(&self, rules_epoch: i64) -> bool {
        nml_core::round::opening_growth_after_arrivals(rules_epoch.clamp(0, i64::from(u32::MAX)) as u32)
    }

    /// Whether round `round` is the last of a `rounds_total`-round game, so the game ends when it does (`round::final_round`).
    #[func]
    fn final_round(&self, round: i64, rounds_total: i64) -> bool {
        nml_core::round::final_round(round, rounds_total)
    }

    /// Rounds still to play including `round` (1 on the final round or beyond; `round::rounds_left`).
    #[func]
    fn rounds_left(&self, round: i64, rounds_total: i64) -> i64 {
        nml_core::round::rounds_left(round, rounds_total)
    }

    /// Empty when the owner may act. The host mirrors the correction to its peers.
    #[func]
    fn seat_refusal(&self, automatic: bool, on_turn: i64, owner: i64, placing: i64) -> VarDictionary {
        let Some(r) = nml_core::round::seat_refusal(automatic, on_turn, owner, placing) else {
            return VarDictionary::new();
        };
        vdict! { "side" => r.side, "activated" => r.activated, "round" => r.round, "message" => r.message.as_str() }
    }

    /// One packed row per hotseat unit, in the order documented by `round::hotseat_round`.
    #[func]
    fn hotseat_round(&self, rows: PackedInt64Array) -> VarDictionary {
        let (facts, rest) = rows.as_slice().as_chunks::<6>();
        if !rest.is_empty() { return actcall::not_ok("hotseat rows"); }
        let ([a, b], spent) = nml_core::round::hotseat_round(facts);
        let counts = vdict! { 1 => a as i64, 2 => b as i64 };
        vdict! { "ok" => true, "counts" => &counts, "spent" => spent }
    }

    /// The side on turn after `just_acted` finished an activation (`round::next_on_turn`); 0 = the round is over.
    #[func]
    fn next_on_turn(&self, just_acted: i64, left_own: i64, left_other: i64) -> i64 {
        let n = |v: i64| usize::try_from(v).unwrap_or(0);
        nml_core::round::next_on_turn(just_acted, n(left_own), n(left_other))
    }

    /// Next solo action, with the human total including unspent passengers.
    #[func]
    fn solo_turn(&self, pending: i64, human: i64, ai: i64) -> i64 {
        nml_core::round::solo_turn(pending, human, ai) as i64
    }

    /// The Reinforcement beat of a round start on handle `h` (`nml_core::rollout::reinforcement_round_start`), after the
    /// Ambush arrivals. `promises` = `{unit key: due round}` for every carrier waiting for its copy (the table's
    /// `reinforcement_due_round`): each enters as the core's promise, a fresh full-strength copy parked off the table.
    /// Returns `{"arrive": [{"unit", "positions": PackedVector2Array}], "lost": [unit key], "withdraw": [unit key],
    /// "handle"}` in roster order (`withdraw` = every carrier the rule may take off now, both seats; the table applies it
    /// to AI seats only), or `{"refused": reason}`.
    #[func]
    fn reinforcement_round_start(&mut self, h: i64, round: i64, promises: VarDictionary) -> VarDictionary {
        let seams = self.seams_at_header_epoch();
        let Some((mut cap, statics)) = self.copy_of(h) else { return roundcall::refused("unknown handle") };
        let Some(terrain) = self.header.as_ref().map(|hd| &hd.terrain) else { return roundcall::refused("no header") };
        let st = &mut cap.state;
        st.round = round;
        for (k, v) in promises.iter_shared() {
            let (Some(&i), Ok(due)) = (st.roster.index.get(&k.to::<GString>().to_string()), v.try_to::<i64>()) else { continue };
            let p = &st.profiles.list[st.roster.profile[i]];
            let n = p.model_count.max(1);
            let mut wounds = p.wounds_max.clone();
            wounds.resize(n as usize, wounds.last().copied().unwrap_or(1));
            (st.dormant[i], st.dormant_models[i], st.dormant_wounds[i]) = (true, n, wounds);
            (st.earliest_arrival_round[i], st.reinforcement_used[i], st.alive[i]) = (due, true, 0);
            st.positions[i].clear();
        }
        let before: Vec<(bool, bool)> = (0..st.units()).map(|i| (st.dormant[i], st.reinforcement_used[i])).collect();
        nml_core::rollout::reinforcement_round_start(&statics, terrain, seams, st);
        let (mut arrive, mut lost, mut withdraw) = (VarArray::new(), PackedStringArray::new(), PackedStringArray::new());
        for (i, &(was_dormant, was_used)) in before.iter().enumerate() {
            let key = GString::from(st.key(i));
            if was_dormant && was_used && !st.dormant[i] {
                let mut d = VarDictionary::new();
                d.set("unit", &key);
                d.set("positions", &st.positions[i].iter().map(|p| Vector2::new(p[0] as f32, p[2] as f32)).collect::<PackedVector2Array>());
                arrive.push(&d.to_variant());
            } else if was_dormant && was_used && st.earliest_arrival_round[i] < 0 {
                lost.push(&key);
            } else if !was_dormant && st.dormant[i] && st.reinforcement_used[i] {
                withdraw.push(&key);
            }
        }
        let mut out = VarDictionary::new();
        out.set("arrive", &arrive);
        out.set("lost", &lost);
        out.set("withdraw", &withdraw);
        out.set("handle", self.push(Slot { cap, statics }));
        out
    }

    /// Standalone morale test step on handle `h` (`nml_core::round::step_morale`).
    #[func]
    fn step_morale(&mut self, h: i64, unit: GString, opts: VarDictionary, supplied: VarArray) -> VarDictionary {
        let Some(i) = self.index(h) else { return roundcall::morale_refused("unknown handle") };
        let (args, ep) = roundcall::morale_args_of(&opts);
        let mut seams = self.seams_for_step();
        if let Some(rules_epoch) = ep {
            seams.rules_epoch = rules_epoch;
        }
        let Ok(faces) = roundcall::supplied_of(&supplied) else { return roundcall::morale_refused("supplied dice faces must be in 1..=6") };
        let slot = self.slab[i].as_ref().unwrap();
        roundcall::morale_step_of(&slot.cap.state, nml_core::round::step_morale(&slot.statics, &slot.cap.state, &unit.to_string(), &args, seams, &faces))
    }

    /// Standalone Dangerous Terrain step on handle `h` (`nml_core::dangerous::step_dangerous`).
    #[func]
    fn step_dangerous(&mut self, h: i64, unit: GString, opts: VarDictionary, supplied: VarArray, choice: GString) -> VarDictionary {
        let Some(i) = self.index(h) else { return roundcall::morale_refused("unknown handle") };
        let Ok(faces) = roundcall::supplied_of(&supplied) else { return roundcall::morale_refused("supplied dice faces must be in 1..=6") };
        let (args, ep) = roundcall::dangerous_args_of(&opts);
        let mut seams = self.seams_for_step(); if let Some(e) = ep { seams.rules_epoch = e; }
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map_or(&absent, |hd| &hd.terrain);
        let (mut out, next, meta, statics) = {
            let s = self.slab[i].as_ref().unwrap();
            let (mut out, next) = roundcall::dangerous_step_of(&s.cap.state, nml_core::dangerous::step_dangerous(&s.statics, &s.cap.state, &unit.to_string(), terrain, &args, seams, &faces, &choice.to_string()));
            if let Some(st) = &next {
                if st.feats_used != s.cap.state.feats_used
                    || st.growth_regenerative_strength != s.cap.state.growth_regenerative_strength
                {
                    out.set("delta", &actcall::delta_array(&s.cap.state, st, &s.statics, seams.rules_epoch));
                }
            }
            (out, next, (s.cap.extras.clone(), s.cap.mask.clone(), s.cap.has_los), Rc::clone(&s.statics))
        };
        if let Some(state) = next { out.set("handle", self.push(Slot { cap: Captured { state, extras: meta.0, mask: meta.1, has_los: meta.2, dropped: Vec::new() }, statics })); }
        out
    }

    /// Standalone deferred wound-morale step on handle `h` (`nml_core::dangerous::step_wound_morale`).
    #[func]
    fn step_wound_morale(&mut self, h: i64, unit: GString, opts: VarDictionary, supplied: VarArray) -> VarDictionary {
        let Some(i) = self.index(h) else { return roundcall::morale_refused("unknown handle") };
        let Ok(faces) = roundcall::supplied_of(&supplied) else { return roundcall::morale_refused("supplied dice faces must be in 1..=6") };
        let (args, ep) = roundcall::wound_morale_args_of(&opts);
        let mut seams = self.seams_for_step(); if let Some(e) = ep { seams.rules_epoch = e; }
        let s = self.slab[i].as_ref().unwrap();
        roundcall::wound_morale_step_of(&s.cap.state, nml_core::dangerous::step_wound_morale(&s.statics, &s.cap.state, &unit.to_string(), &args, seams, &faces))
    }

    /// Same latch field as a completed burst, available even when capture fails.
    #[func]
    fn surprise_hold_delta(&self, alive: i64, carries: bool, spent: bool) -> VarDictionary {
        if nml_core::effect::surprise_hold_spends(alive, carries, spent) {
            vdict! { "surprise_attack_used" => true }
        } else {
            VarDictionary::new()
        }
    }

    /// Standalone Surprise Attack burst on handle `h` (`nml_core::effect::step_surprise`): `offers` = the choice ids the
    /// caller asks (`wound_alloc:<bearer>:<target>:surprise`, `hero_morale:<target>`), `answers` = {id: option} so far.
    /// Done carries `handle` (the state after the burst) and `latched` (the bearers whose once-per-game latch it set).
    #[func]
    fn step_surprise(&mut self, h: i64, unit: GString, offers: VarArray, answers: VarDictionary, supplied: VarArray) -> VarDictionary {
        let Some(i) = self.index(h) else { return roundcall::morale_refused("unknown handle") };
        let Ok(faces) = roundcall::supplied_of(&supplied) else { return roundcall::morale_refused("supplied dice faces must be in 1..=6") };
        let offers: Vec<String> = offers.iter_shared().map(|v| plain::text(&v)).collect();
        let answers: Vec<(String, String)> = answers.iter_shared().map(|(k, v)| (plain::text(&k), plain::text(&v))).collect();
        let seams = self.seams_for_step();
        let absent = Terrain::absent();
        let terrain = self.header.as_ref().map_or(&absent, |hd| &hd.terrain);
        let (out, next, meta, statics) = {
            let s = self.slab[i].as_ref().unwrap();
            let (out, next) = roundcall::surprise_step_of(&s.cap.state, &s.statics, seams.rules_epoch,
                nml_core::effect::step_surprise(&s.statics, &s.cap.state, &unit.to_string(), terrain, &offers, &answers, seams, &faces));
            (out, next, (s.cap.extras.clone(), s.cap.mask.clone(), s.cap.has_los), Rc::clone(&s.statics))
        };
        let mut out = out;
        if let Some(state) = next { out.set("handle", self.push(Slot { cap: Captured { state, extras: meta.0, mask: meta.1, has_los: meta.2, dropped: Vec::new() }, statics })); }
        out
    }

    /// Standalone effect hits step on handle `h` (`nml_core::effect::step_effect_hits`, Trap / generic effect hits).
    #[func]
    fn step_effect_hits(&mut self, h: i64, unit: GString, opts: VarDictionary, supplied: VarArray, choice: GString) -> VarDictionary {
        let Some(i) = self.index(h) else { return roundcall::morale_refused("unknown handle") };
        let (args, ep) = roundcall::effect_args_of(&opts);
        let mut seams = self.seams_for_step();
        if let Some(rules_epoch) = ep {
            seams.rules_epoch = rules_epoch;
        }
        let Ok(faces) = roundcall::supplied_of(&supplied) else { return roundcall::morale_refused("supplied dice faces must be in 1..=6") };
        let ch_s = choice.to_string();
        let ch = (!ch_s.is_empty()).then_some(ch_s.as_str());
        let (step, next_state) = {
            let slot = self.slab[i].as_ref().unwrap();
            nml_core::effect::step_effect_hits(&slot.statics, &slot.cap.state, &unit.to_string(), &args, seams, &faces, ch)
        };
        let slot = self.slab[i].as_ref().unwrap();
        let mut out = roundcall::effect_step_of(step, &slot.cap.state);
        if let Some(st) = next_state {
            out.set("delta", &actcall::delta_array(&slot.cap.state, &st, &slot.statics, seams.rules_epoch));
            let mut copy = self.copy_of(h).unwrap();
            copy.0.state = st;
            out.set("handle", self.push(Slot { cap: copy.0, statics: copy.1 }));
        }
        out
    }

    /// `AiMissionEval.score(state, player[, reply_threat])` ai_mission_eval.gd:344.
    /// `rich` = the leaf that prices the reply threat first (ai_planner.gd:508-510).
    #[func]
    fn score(&mut self, h: i64, player: i64, rich: bool) -> f64 {
        self.last_error.clear();
        let Some(i) = self.index(h) else { return 0.0 };
        let slot = self.slab[i].as_ref().unwrap();
        if rich {
            let inc = reply_threat(&slot.statics, &slot.cap.state, player);
            score(&slot.cap.state, player, &inc)
        } else {
            score(&slot.cap.state, player, nml_core::NO_INCOMING)
        }
    }

    /// NML-936: the keys of `side`'s Shaken `Spell Accumulator` batteries whose tokens cannot feed
    /// friendly casters (`nml_core::sim::shaken_spell_lenders`, `solo_controller.shaken_lenders`'s
    /// twin). Table order; empty for an unknown handle.
    #[func]
    fn shaken_spell_lenders(&mut self, h: i64, side: i64) -> PackedStringArray {
        self.last_error.clear();
        let Some(i) = self.index(h) else { return PackedStringArray::new() };
        let slot = self.slab[i].as_ref().unwrap();
        nml_core::sim::shaken_spell_lenders(&slot.statics, &slot.cap.state, side)
            .iter()
            .map(|&u| GString::from(slot.cap.state.key(u)))
            .collect()
    }

    /// Who pays `threshold` for a cast of `caster` on this board (`nml_core::sim::cast_payers`): `[[unit key, tokens]..]` in
    /// spend order, the caster first; empty when they hold fewer, or for an unknown handle or unit.
    #[func]
    fn cast_payers(&mut self, h: i64, caster: GString, threshold: i64) -> VarArray {
        self.last_error.clear();
        let Some(i) = self.index(h) else { return VarArray::new() };
        let seams = self.seams_for_step();
        let slot = self.slab[i].as_ref().unwrap();
        let state = &slot.cap.state;
        let Some(&ci) = state.roster.index.get(&caster.to_string()) else { return VarArray::new() };
        let rows = nml_core::sim::cast_payers(&slot.statics, state, ci, threshold, seams).unwrap_or_default();
        rows.iter().enumerate().map(|(i, &(u, n))| {
            let key = if i == 0 { state.key(u).to_string() } else { nml_core::sim::lender_key(&slot.statics, state, u) };
            varray![&GString::from(&key), n].to_variant()
        }).collect()
    }

    /// The default bearer slot of a Caster Group unit (`nml_core::sim::caster_group_default`): the living carrier with
    /// the most legal spell-and-target pairs, ties by roster order; -1 when not eligible or no living model.
    #[func]
    fn caster_group_default(&mut self, h: i64, unit: GString) -> i64 {
        self.last_error.clear();
        let Some(i) = self.index(h) else { return -1 };
        let seams = self.seams_for_step();
        let board = self.header.as_ref().map(|hd| &hd.terrain).filter(|t| t.is_valid());
        let slot = self.slab[i].as_ref().unwrap();
        let state = &slot.cap.state;
        let Some(&u) = state.roster.index.get(&unit.to_string()) else { return -1 };
        nml_core::sim::caster_group_default(&slot.statics, state, u, seams, board).map_or(-1, |s| s as i64)
    }

    /// Extended Buff Range: the keys of the friendly units `caster`'s unit relays the rule to
    /// (`nml_core::sim::ebr_relayed`), table order; empty for an unknown handle or unit.
    #[func]
    fn ebr_relayed(&mut self, h: i64, caster: GString) -> PackedStringArray {
        self.last_error.clear();
        let Some(i) = self.index(h) else { return PackedStringArray::new() };
        let seams = self.seams_for_step();
        let slot = self.slab[i].as_ref().unwrap();
        let state = &slot.cap.state;
        let Some(&ci) = state.roster.index.get(&caster.to_string()) else { return PackedStringArray::new() };
        nml_core::sim::ebr_relayed(&slot.statics, state, ci, seams)
            .iter()
            .map(|&u| GString::from(state.key(u)))
            .collect()
    }

    /// Whether the value brain plays a game of `game_system` (`nml_core::plan::brain_plays`).
    #[func]
    fn brain_plays(&self, game_system: GString) -> bool {
        nml_core::plan::brain_plays(&game_system.to_string())
    }

    /// The SHIPPED leaf evaluator: the game reads the packed model with
    /// FileAccess and hands the bytes over (an export has no file on disk).
    /// Validates now — a bad file returns false with the loader's reason in
    /// `last_error()` — and is used by every later `set_game_header` unless a
    /// developer's `NML_BRAIN_ONNX` overrides it. `expected_sha256` may be "".
    #[func]
    fn set_brain_onnx(&mut self, bytes: PackedByteArray, expected_sha256: GString) -> bool {
        self.last_error.clear();
        #[cfg(feature = "onnx-tract")]
        {
            let sha = expected_sha256.to_string();
            let sha = if sha.is_empty() { None } else { Some(sha) };
            let raw = bytes.to_vec();
            match onnx::load(&raw, sha.as_deref()) {
                Ok(_) => { self.onnx_shipped = Some((raw, sha)); true }
                Err(u) => { self.last_error = format!("onnx: {u:?}"); self.onnx_shipped = None; false }
            }
        }
        #[cfg(not(feature = "onnx-tract"))]
        {
            let _ = (bytes, expected_sha256);
            self.last_error = "onnx evaluator not compiled into this extension (feature onnx-tract)".to_string();
            false
        }
    }

    /// NML-1073 M2-5 — the SEARCH seam, half one: the per-GAME closure.
    ///
    /// `header` is exactly the dictionary `AiActRecorder._header_line`
    /// (act_recorder.gd:118-134) writes as line 1 of `acts.jsonl`:
    /// `{"profiles": {unit_key: profile}, "terrain": {...}|null, "knobs": {...}}`.
    /// Call it ONCE per game, before the first `plan_with_rollout`. Returns
    /// false and leaves the reason in `last_error()` when the table is unusable.
    #[func]
    fn set_game_header(&mut self, header: VarDictionary) -> bool {
        self.last_error.clear();
        let Some(pdict) = header.get("profiles").and_then(|v| v.try_to::<VarDictionary>().ok()) else {
            self.last_error = "game header carries no \"profiles\"".to_string();
            return false;
        };
        let profiles = plain::profiles_of_header(&pdict);
        // One routing for the whole game: a game the brain does not play loads no brain, shipped or developer.
        let brain_off = profiles.list.iter().find(|p| !nml_core::plan::brain_plays(&p.game_system));
        if let Some(p) = brain_off {
            godot_print!("brain: off for this {} game, the search reads its unarmed leaf", p.game_system);
        }
        let brain_off = brain_off.is_some();
        self.brain = if brain_off { None } else { brain::Client::from_env(godot::classes::Os::singleton().is_debug_build()) };
        if let Some(Ok(client)) = &self.brain {
            godot_print!("brain: {} {} at {}, w={}", client.identity["name"].as_str().unwrap(),
                client.identity["hash"].as_str().unwrap(), client.url, client.weight);
        }
        #[cfg(feature = "onnx-tract")]
        {
            // Precedence: the developer's NML_BRAIN_ONNX file, else a WORKING developer
            // NML_BRAIN_URL (debug builds only; brain.rs refuses it in release builds), else
            // the shipped bytes. A refused or unreachable URL keeps the shipped brain.
            let dev_url = matches!(self.brain, Some(Ok(_)));
            self.onnx = if brain_off { None } else { onnx_brain_from_env() }.or_else(|| {
                if dev_url || brain_off { return None; }
                self.onnx_shipped.as_ref().map(|(bytes, sha)| {
                    onnx::load(bytes, sha.as_deref()).map_err(|u| format!("{u:?}"))
                        .map(|b| { let s = b.sha256().to_string(); (b, s) })
                })
            });
            // R5: the row encoder reads data/encoder_rule_vocab_v1.json from the root; a
            // brain fed broken rows is worse than no brain, so decline it here, loudly.
            if matches!(self.onnx, Some(Ok(_))) {
                let root = self.root();
                let vocab = nml_core::rows::RowVocab::for_version(&root, nml_core::rows::RULE_VOCAB_VERSION);
                if !vocab.loaded {
                    self.onnx = Some(Err(format!("row vocab at {root}: {}", vocab.error.unwrap_or_default())));
                }
            }
            match &self.onnx {
                Some(Ok((b, sha))) => godot_print!("brain: onnx {} rows={} width={} members={} batch={} w={}",
                    sha, b.rows(), b.width(), b.members(), b.static_batch(), onnx_weight()),
                Some(Err(e)) => godot_print!("brain: onnx declined: {e}"),
                None => {}
            }
        }
        if !self.validate_rules_files(&profiles) {
            return false;
        }
        let terrain = match header.get("terrain").and_then(|v| v.try_to::<VarDictionary>().ok()) {
            Some(t) => Terrain::build(&plain::terrain_of(&t)),
            None => Terrain::absent(),
        };
        let mut knobs = plain::knobs_of(&plain::sub_dict(&header, "knobs"));
        // S4-U4: `acts::header_of`'s rule. A header carrying `books` is a table
        // recording whose bands already fold every move grant.
        knobs.bands_prefolded |= header.contains_key("books");
        // The header's own `rules_epoch` — `acts::rule_on`'s build-time leg.
        self.scache = StaticsCache::with_epoch(knobs.rules_epoch);
        let root = self.root();
        if self.reg.is_none() {
            self.reg = Some(Registries::new(&root));
        }
        let profiles = Rc::new(profiles);
        // The closures are built under THIS record's rule set —
        // `Knobs::rules_epoch` gates the epoch-gated rule ports inside
        // `UnitStatic::build_for`; a retune drops entries built for a
        // different epoch (stale by definition).
        self.scache.set_epoch(knobs.rules_epoch);
        // The closure for the header's own reading is built here rather than on
        // the first activation, so a broken registry path is a `set_game_header`
        // failure and not a mid-game decline.
        let reg = self.reg.as_mut().unwrap();
        let pcache = ProfileCache::for_game(Rc::clone(&profiles), reg, knobs.rules_epoch);
        let _ = self.scache.get(reg, pcache.game());
        self.header = Some(GameHeader {
            pcache,
            profiles,
            terrain,
            knobs,
            keys: Vec::new(),
            roster: None,
        });
        true
    }

    /// The board changed since the header (a free piece dragged, rotated, added or deleted, a container placed, a cell
    /// painted): the header's `"terrain"` section again, `AiActRecorder._terrain_line`, replacing ONLY the terrain. The
    /// board mints a new uid, so every memo keyed on it rebuilds. false (reason in `last_error()`) without a header.
    #[func]
    fn set_terrain(&mut self, terrain: VarDictionary) -> bool {
        self.last_error.clear();
        let Some(h) = self.header.as_mut() else {
            self.last_error = "set_game_header has not been called".to_string();
            return false;
        };
        h.terrain = Terrain::build(&plain::terrain_of(&terrain));
        true
    }

    /// The core's line of sight over the game header's board at its rules epoch (`sightcall::NmlSight`): the same zones
    /// the table's volley reads. null (reason in `last_error()`) without a header.
    #[func]
    fn sight_view(&mut self) -> Option<Gd<sightcall::NmlSight>> {
        self.last_error.clear();
        let Some(h) = self.header.as_ref() else {
            self.last_error = "set_game_header has not been called".to_string();
            return None;
        };
        Some(sightcall::NmlSight::over(h.terrain.clone(), h.knobs.rules_epoch))
    }

    /// The keys of `keys` the game header holds no profile for: units that joined the game after the header was sent
    /// (a Spawn or Split unit, a Reinforcement copy, a Last Stand recycle copy). Empty without a header.
    #[func]
    fn header_missing(&self, keys: PackedStringArray) -> PackedStringArray {
        let Some(h) = self.header.as_ref() else { return PackedStringArray::new() };
        keys.as_slice().iter().filter(|k| !h.profiles.index.contains_key(&k.to_string())).cloned().collect()
    }

    /// The header's `"profiles"` section for units that joined after it: each key the header lacks is appended (the
    /// units already in it keep their profile index), the rest is left alone. Returns how many were added, -1 (reason in
    /// `last_error()`) without a header. Without this the search refused every later activation as a stale header.
    #[func]
    fn add_header_profiles(&mut self, profiles: VarDictionary) -> i64 {
        self.last_error.clear();
        let incoming = plain::profiles_of_header(&profiles);
        if self.header.is_none() {
            self.last_error = "set_game_header has not been called".to_string();
            return -1;
        }
        if !self.validate_rules_files(&incoming) {
            return -1;
        }
        let h = self.header.as_mut().unwrap();
        let Some(joined) = plain::profiles_joined(&h.profiles, incoming) else {
            return 0;
        };
        let added = (joined.list.len() - h.profiles.list.len()) as i64;
        let joined = Rc::new(joined);
        h.pcache = ProfileCache::for_game(Rc::clone(&joined), self.reg.as_mut().unwrap(), h.knobs.rules_epoch);
        h.profiles = joined;
        h.keys.clear();
        h.roster = None;
        added
    }

    /// NML-1073 M2-5 — the SEARCH seam, half two: ONE activation.
    ///
    /// `AiPlanner.plan_with_rollout(state, player)` (ai_planner.gd:118-275) over
    /// the plain state `BattleSim.state_to_plain(state, false)` writes, with the
    /// per-activation class statics (`AiActRecorder.begin`, act_recorder.gd:62-63)
    /// and the playout signature for (state, player) handed in rather
    /// than guessed.
    ///
    /// Answers either the pick — the SAME dictionary the GDScript returns, minus
    /// `intent` (a battle-log label the caller composes from the live GameUnits),
    /// plus `leaf_state` (the winning rollout's post-opener leaf, plain) and the
    /// search trace — or `{"used": false, "unsupported": "<reason>"}` when the
    /// port declines. It never crashes the game: a panic inside the port is
    /// caught and answered as a decline like any other.
    #[func]
    fn plan_with_rollout(
        &mut self,
        state_plain: VarDictionary,
        player: i64,
        statics: VarDictionary,
        sig: i64,
    ) -> VarDictionary {
        self.last_error.clear();
        let caught = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            self.plan_inner(&state_plain, player, &statics, sig)
        }));
        let out = match caught {
            Ok(r) => r,
            Err(_) => Err("panic inside the port".to_string()),
        };
        match out {
            Ok(d) => d,
            Err(e) => {
                self.last_error = e.clone();
                let mut d = VarDictionary::new();
                d.set("used", false);
                d.set("unsupported", &GString::from(e.as_str()));
                d
            }
        }
    }

    /// NML-1073 M2-5 diagnostic: what the port actually PARSED out of the game
    /// header, as counts. The GDScript prints the same counts off the dictionary
    /// it sent, so a marshalling gap (a typed Godot array read as empty, a
    /// missing terrain) shows up as a number instead of as a wrong rollout.
    #[func]
    fn header_digest(&mut self) -> VarDictionary {
        let mut d = VarDictionary::new();
        let Some(h) = self.header.as_ref() else {
            d.set("header", false);
            return d;
        };
        d.set("header", true);
        d.set("profiles", h.profiles.list.len() as i64);
        // Which value brain answers this game's leaves: "onnx", "loopback" (a developer URL) or "none".
        #[cfg(feature = "onnx-tract")]
        let onnx = matches!(self.onnx, Some(Ok(_)));
        #[cfg(not(feature = "onnx-tract"))]
        let onnx = false;
        let dev = matches!(self.brain, Some(Ok(_)));
        d.set("brain", if onnx { "onnx" } else if dev { "loopback" } else { "none" });
        d.set("terrain_valid", h.terrain.is_valid());
        d.set("sandbox_pieces", h.terrain.sandbox_pieces() as i64);
        let mut rules = 0i64;
        let mut weapons = 0i64;
        let mut wrules = 0i64;
        let mut grants = 0i64;
        let mut heroes = 0i64;
        let mut wmax = 0i64;
        let mut bands = 0.0f64;
        for p in &h.profiles.list {
            rules += p.special_rules.len() as i64;
            weapons += p.weapons.len() as i64;
            for w in &p.weapons {
                wrules += w.rules.len() as i64;
            }
            grants += p.item_grants.len() as i64;
            heroes += p.attached_hero_rules.iter().map(|r| r.len() as i64).sum::<i64>();
            wmax += p.wounds_max.iter().sum::<i64>();
            bands += p.move_bands.advance + p.move_bands.rush;
        }
        d.set("special_rules", rules);
        d.set("weapons", weapons);
        d.set("weapon_rules", wrules);
        d.set("item_grants", grants);
        d.set("hero_rules", heroes);
        d.set("wounds_max_sum", wmax);
        d.set("move_bands_sum", bands);
        d.set("top_k", h.knobs.top_k);
        d.set("seam_spacing", h.knobs.seam_spacing);
        d.set("seam_path", h.knobs.seam_path);
        d.set("statics_builds", self.scache.builds as i64);
        d
    }

    /// NML-1073 M2-5b — how often the port had to REBUILD the per-unit static
    /// closure because an activation's dynamic profile reading differed from the
    /// last one (a hero fell, a spell granted or expired a rule). 1 = the game
    /// header's own build and nothing has moved since.
    #[func]
    fn statics_builds(&self) -> i64 {
        self.scache.builds as i64
    }

    /// NML-1073 M4-6a — the MOVE seam: ONE `MovementPlanner.plan_unit_step`
    /// call (movement_planner.gd:496).
    ///
    /// `call` is the very dictionary `MoveRecorder.begin` receives
    /// (solo_controller.gd:6065) — the caller hands the SAME object to both, so
    /// the corpus a gate replays and the call the game makes are one thing. It
    /// is marshalled into the recorder's own JSON line and read back through
    /// `io::read_moves`, the corpus gate's reader, before the port sees it.
    ///
    /// `fast_planner` / `fast_planner_guard` are `MovementPlanner`'s two class
    /// statics (movement_planner.gd:54-61). They are per-GAME — the recorder
    /// writes them into the corpus HEADER, not into a call line — so they come
    /// in beside the call instead of being guessed. `fast_planner` is NOT always
    /// true in the interactive game (main.gd:2276).
    ///
    /// Answers `{"ok": true, "planned": [Vector2, …], "trails": [[Vector2, …],
    /// …], "flow_order": [int, …]}` or `{"ok": false, "error": "…"}`. A panic
    /// inside the port is caught and answered as a decline like any other — the
    /// seam never takes the game down (rule R1).
    #[func]
    fn plan_unit_step(
        &mut self,
        call: VarDictionary,
        fast_planner: bool,
        fast_planner_guard: i64,
    ) -> VarDictionary {
        self.last_error.clear();
        let caught = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            // Optional harness envelope: same public arity, shared core executor.
            // Production calls omit this field and keep their original path.
            if call.contains_key("position_action") {
                return positioncall::run(&plain::sub_dict(&call, "position_action"),
                    fast_planner, fast_planner_guard);
            }
            let line = mvcall::call_line(&call);
            let mc = nml_core::mv::entry::read_call_line(&line)?;
            nml_core::mv::entry::plan_unit_step_call(&mc, fast_planner, fast_planner_guard)
                .map(|p| mvcall::planned_out(&p))
        }));
        let out = match caught {
            Ok(r) => r,
            Err(_) => Err("panic inside the port".to_string()),
        };
        match out {
            Ok(p) => p,
            Err(e) => {
                self.last_error = e.clone();
                let mut d = VarDictionary::new();
                d.set("ok", false);
                d.set("error", &GString::from(e.as_str()));
                d.set("decline_reason", if e == "panic inside the port" {
                    "caught_panic"
                } else {
                    "parse_error"
                });
                d
            }
        }
    }

    /// NML-1140 step 10a — the doctrine's placement choice for the table: the
    /// SAME dispatcher the twin's `nml_core.doctrine_place` runs (pyo3 seam,
    /// nml-core-py lib.rs:1665-1706) — one implementation, two seams (design 0;
    /// gate 2(ii) asserts the markers across both). Inputs are the pyo3 seam's,
    /// in its order: `terrain` (Dictionary or null -> `Terrain::absent`),
    /// `mode` ("style"|"search"), `armies` = the PAIR `[army_a, army_b]` of
    /// profile dictionaries (unit key -> the `_unit_profile` block), the
    /// ALREADY drawn marker `count` (the seed stream stays the caller's — the
    /// doctrine draws nothing, design 1), the zones object `style` (e.g.
    /// `{"zones": {"1": …, "2": …}}`), and the table dims in inches (72x48,
    /// pyo3's defaults — GDScript passes them explicitly). `armies` and
    /// `style` must be UNTYPED `Array`/`Dictionary` — gdext refuses a typed
    /// `Array[Dictionary]` or `Dictionary[K, V]` at the boundary (plain.rs:125),
    /// so the caller passes plain literals. Answers
    /// `{"mode", "positions": [[x, z] inches, …], "swept"}`; an EMPTY
    /// dictionary with the reason in `last_error()` otherwise — including a
    /// `count` outside 0..=5, refused FIRST like the pyo3 seam (8^count search
    /// blow-up, d3+2 tops out at 5; the step-5 UNSURE, coordinator-approved),
    /// and "random"/unknown mode words, which `doctrine::place` turns into an
    /// Err — never a silent fallback. A panic inside the port is caught like
    /// on every other seam (rule R1).
    #[func]
    fn doctrine_place(
        &mut self,
        terrain: Variant,
        mode: GString,
        armies: VarArray,
        count: i64,
        style: VarDictionary,
        table_w_in: f64,
        table_d_in: f64,
    ) -> VarDictionary {
        self.last_error.clear();
        let caught = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            self.doctrine_place_inner(&terrain, &mode, &armies, count, &style, table_w_in, table_d_in)
        }));
        let out = match caught {
            Ok(r) => r,
            Err(_) => Err("panic inside the port".to_string()),
        };
        match out {
            Ok(d) => d,
            Err(e) => {
                self.last_error = e.clone();
                VarDictionary::new()
            }
        }
    }

    /// NML-1073 M4-6a GATE B, half one: the canonical JSON the reader produced
    /// out of a live-shaped `plan_unit_step` DICTIONARY. Empty = the call did
    /// not parse; `last_error()` says why.
    #[func]
    fn move_call_roundtrip(&mut self, call: VarDictionary) -> GString {
        self.last_error.clear();
        let line = mvcall::call_line(&call);
        match nml_core::mv::entry::read_call_line(&line) {
            Ok(mc) => GString::from(nml_core::mv::entry::canonical_input(&mc).as_str()),
            Err(e) => {
                self.last_error = e;
                GString::new()
            }
        }
    }

    /// NML-1073 M4-6a GATE B, the input side: one recorded `moves_calls.jsonl`
    /// line rebuilt as the LIVE dictionary the controller would have sent —
    /// `Vector2` positions, a `Vector2i`-keyed terrain grid, nested option
    /// dictionaries. Feeding THAT back through `plan_unit_step`'s own door is
    /// what makes the round-trip a statement about the Variant boundary rather
    /// than about Godot's JSON parser. Empty = the line did not parse.
    #[func]
    fn move_line_to_dict(&mut self, line: GString) -> VarDictionary {
        self.last_error.clear();
        match nml_core::mv::entry::read_call_line(&line.to_string()) {
            Ok(mc) => mvcall::call_dict(&mc),
            Err(e) => {
                self.last_error = e;
                VarDictionary::new()
            }
        }
    }

    /// NML-1073 M4-6a GATE B, half two: the same canonical JSON out of a
    /// RECORDED `moves_calls.jsonl` line. The two strings must be identical —
    /// that, and nothing weaker, is what "the Dictionary marshalling loses
    /// nothing" means.
    #[func]
    fn move_line_canonical(&mut self, line: GString) -> GString {
        self.last_error.clear();
        match nml_core::mv::entry::read_call_line(&line.to_string()) {
            Ok(mc) => GString::from(nml_core::mv::entry::canonical_input(&mc).as_str()),
            Err(e) => {
                self.last_error = e;
                GString::new()
            }
        }
    }

    /// Frees the slot. Releasing an already-free or unknown handle is a no-op.
    #[func]
    fn release(&mut self, h: i64) {
        if let Some(i) = self.index(h) {
            self.slab[i] = None;
            self.free.push(i);
        }
    }

    /// Every live handle at once — the rollout loop's teardown.
    #[func]
    fn release_all(&mut self) {
        for i in 0..self.slab.len() {
            if self.slab[i].is_some() {
                self.slab[i] = None;
                self.free.push(i);
            }
        }
    }

    /// The state back in the plain form, for parity checks — the shape
    /// `BattleSim.state_to_plain(state, false)` writes, key set included.
    #[func]
    fn plain_of(&mut self, h: i64) -> VarDictionary {
        self.last_error.clear();
        let Some(i) = self.index(h) else {
            return VarDictionary::new();
        };
        plain::plain_of(&self.slab[i].as_ref().unwrap().cap)
    }

    /// Why the last call returned 0 / an empty dictionary. Empty = no failure.
    #[func]
    fn last_error(&self) -> GString {
        GString::from(self.last_error.as_str())
    }

    /// Plain-form keys seen but not modelled by the port (`dormant_models`,
    /// `dormant_wounds`). Empty on every corpus recorded so far.
    #[func]
    fn dropped_keys(&self) -> PackedStringArray {
        self.dropped.iter().map(GString::from).collect()
    }

    /// #3862: `rules::command_limit` over a list - `units` = one `[name, PackedStringArray labels]` per unit, in list order.
    /// "" when `system`'s book accepts the list's command upgrades, else the sentence naming the second unit and the upgrade.
    /// The rule itself is the core's; this only converts.
    #[func]
    fn command_limit(&self, system: GString, units: VarArray) -> GString {
        let units: Vec<(String, Vec<String>)> = units.iter_shared().filter_map(|v| {
            let u = v.try_to::<VarArray>().ok()?;
            let labels = u.get(1)?.try_to::<PackedStringArray>().ok()?;
            Some((u.get(0)?.to_string(), labels.as_slice().iter().map(|l| l.to_string()).collect()))
        }).collect();
        nml_core::rules::command_limit(&system.to_string(), &units).err().map(|e| GString::from(e.as_str())).unwrap_or_default()
    }

    #[func]
    fn command_pick_refusal(&self, command: bool, aura: Variant, deploying: bool, ai: bool, local: bool) -> GString {
        GString::from(nml_core::rules::command_pick_refusal(command, aura.try_to::<bool>().ok(), deploying, ai, local))
    }

    #[func]
    fn command_pick_click(&self, admitted: bool, owner: i64, clicked: Variant, same: bool) -> bool {
        nml_core::rules::command_pick_click(admitted, owner, clicked.try_to::<i64>().ok(), same)
    }

    #[func]
    fn command_recipients(&self, picks: PackedStringArray, owner: i64, key: GString, player: i64, alive: i64, same: bool) -> VarDictionary {
        let ids = picks.as_slice().iter().map(GString::to_string).collect();
        let mut out = VarDictionary::new();
        match nml_core::rules::command_recipients(ids, owner, &key.to_string(), player, alive, same) {
            Ok(next) => out.set("picks", &next.iter().map(|k| GString::from(k.as_str()).to_variant()).collect::<VarArray>()),
            Err(why) => out.set("reason", why),
        }
        out
    }

    #[func]
    fn carries_command(&self, system: GString, rules: PackedStringArray, rules_epoch: i64) -> bool {
        let rules: Vec<String> = rules.as_slice().iter().map(|r| r.to_string()).collect();
        nml_core::rules::carries_command(&system.to_string(), &rules, rules_epoch as u32)
    }

    /// Ruling D16 (CMD-ROUNDTRIP CR3): the default command-group picks the table writes into a unit at game start - empty
    /// unless a unit of `system` with `rules` carries a command group; else the two nearest living friendly units of
    /// `others` (each `[key, player, alive, Vector2 centre]`, world XZ metres), ties by key. `at` = the unit's model centre.
    /// The rule itself is `rules::default_command_picks_of`; this only converts.
    #[func]
    fn default_command_picks(&self, system: GString, rules: PackedStringArray, player: i64, at: Vector2, others: VarArray, rules_epoch: i64) -> PackedStringArray {
        if !self.carries_command(system, rules, rules_epoch) {
            return PackedStringArray::new();
        }
        let others: Vec<(String, i64, bool, [f64; 2])> = others.iter_shared().filter_map(|v| {
            let o = v.try_to::<VarArray>().ok()?;
            let c = o.get(3)?.try_to::<Vector2>().ok()?;
            Some((o.get(0)?.to_string(), o.get(1)?.try_to::<i64>().ok()?, o.get(2)?.try_to::<bool>().ok()?, [f64::from(c.x), f64::from(c.y)]))
        }).collect();
        nml_core::rules::default_command_picks_of(player, [f64::from(at.x), f64::from(at.y)], &others).iter().map(GString::from).collect()
    }

    /// The carried "<X> Aura" rules of the unit `profile` (the table's profile dictionary) that reach picked units at
    /// `rules_epoch` (`nml_core::rules::picked_auras`): empty outside the skirmish books or below their epoch. The rule is
    /// the core's; this only converts.
    #[func]
    fn picked_auras(&mut self, profile: VarDictionary, rules_epoch: i64) -> PackedStringArray {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let p = crate::plain::profile_of(&profile);
        nml_core::rules::picked_auras(reg, &p, rules_epoch.max(0) as u32).iter().map(GString::from).collect()
    }

    /// The picks every picking skirmish aura of `units` takes before the first unit deploys, at `rules_epoch`
    /// (`nml_core::rules::deployment_aura_picks`): one `[key, name, player, cost, rules]` row per unit of one side, in its
    /// book `system` / `faction`. Answers one `{bearer, aura, picks, line}` per aura; empty below the epoch and outside the
    /// skirmish books. The rule is the core's; this only converts.
    #[func]
    fn deployment_aura_picks(&mut self, system: GString, faction: GString, units: VarArray, rules_epoch: i64) -> VarArray {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let units: Vec<nml_core::rules::PickUnit> = units.iter_shared().filter_map(|v| {
            let row = v.try_to::<VarArray>().ok()?;
            Some(nml_core::rules::PickUnit {
                key: plain::text(&row.get(0)?), name: plain::text(&row.get(1)?), player: plain::int(&row.get(2)?),
                cost: plain::int(&row.get(3)?),
                rules: plain::any_array(&row.get(4)?).iter_shared().map(|r| plain::text(&r)).collect(),
            })
        }).collect();
        nml_core::rules::deployment_aura_picks(reg, &system.to_string(), &faction.to_string(), &units, rules_epoch.max(0) as u32)
            .iter().map(|p| {
                let mut d = VarDictionary::new();
                d.set("bearer", p.bearer.as_str());
                d.set("aura", p.aura.as_str());
                d.set("picks", &p.picks.iter().map(|k| k.as_str().to_variant()).collect::<VarArray>());
                d.set("line", p.line.as_str());
                d.to_variant()
            }).collect()
    }

    /// DOOR-R: the Royal Legion family's range bonus of the unit `profile` (the table's profile dictionary;
    /// `nml_core::unit::royal_legion_range_in`), for a unit read with no board. The board's live bonus is `shoot_reach`.
    #[func]
    fn royal_legion_range_in(&mut self, profile: VarDictionary, rules_epoch: i64) -> f64 {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        nml_core::unit::royal_legion_range_in(reg, &crate::plain::profile_of(&profile), rules_epoch.max(0) as u32)
    }

    /// PR-4: a unit's own shooting permissions (`nml_core::unit::shoot_flags`) off the table's profile dictionary, read with
    /// no board: `{"quick_shot", "versatile_reach_range_in"}`.
    #[func]
    fn shoot_flags(&mut self, profile: VarDictionary, rules_epoch: i64) -> VarDictionary {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let f = nml_core::unit::shoot_flags(reg, &crate::plain::profile_of(&profile), rules_epoch.max(0) as u32);
        let mut d = VarDictionary::new();
        d.set("quick_shot", f.quick_shot);
        d.set("versatile_reach_range_in", f.versatile_reach_range_in);
        d
    }

    /// Quick Shot door (`nml_core::unit::quick_shot_allows`): own Quick Shot rule, own shooting grant,
    /// or (from `EPOCH_199_MARK_GRANTS`) an attackers-side Quick Shot mark on the target.
    #[func]
    fn quick_shot_allows(&mut self, profile: VarDictionary, own: Variant, target: Variant, rules_epoch: i64) -> bool {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let (own, target) = (plain::table_mods(&own), plain::table_mods(&target));
        let own_dead = profile.get("own_dead").is_some_and(|v| v.booleanize());
        nml_core::unit::quick_shot_allows(reg, &crate::plain::profile_of(&profile), own_dead, &own, &target, rules_epoch.max(0) as u32)
    }

    /// MOR-15 (rules 3.6, `EPOCH_73_V36`): a WEAPON-borne "Spell Amplifier" adds its `casting_mod` to the bearer's own
    /// casting rolls — the `UnitStatic::spell_amplifier_casting_mod` stamp `sim::casting_net_of` folds. Off the table's
    /// profile dictionary (`BattleSim._unit_profile`), read with no board; 0 below the gate or without the rule.
    #[func]
    fn spell_amplifier_casting_mod(&mut self, profile: VarDictionary, rules_epoch: i64) -> i64 {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let p = crate::plain::profile_of(&profile);
        UnitStatic::build_for(reg, &p, rules_epoch.max(0) as u32).spell_amplifier_casting_mod
    }

    /// The caster's casting net and its cast roll's base target (`spell::casting_net`, `spell::cast_base_target`): `chain`
    /// holds the `spell_records` of the caster, then of the unit it joined, each read as the capture reads a ledger's
    /// `buffs`; `amplifier` is the caster's Spell Amplifier mod, `conduit_mod` the Spell Conduit's, `base` the Caster
    /// entry's cast target. Returns `{"net", "target"}`; unreadable records are reported and count nothing.
    #[func]
    fn casting_net(&self, chain: VarArray, amplifier: i64, conduit_mod: i64, base: i64, rules_epoch: i64) -> VarDictionary {
        let epoch = rules_epoch.max(0) as u32;
        let mods: Vec<Vec<nml_core::mods::LiveMod>> = chain.iter_shared().map(|records| {
            let json = serde_json::json!({ "buffs": plain::integral(crate::mvcall::flat(&records)) });
            serde_json::from_value::<nml_core::io::PlainLedger>(json).map_or_else(|e| {
                godot_error!("NmlCore.casting_net: unreadable spell records ({e})");
                Vec::new()
            }, |l| nml_core::io::ledger_buffs(&l, epoch))
        }).collect();
        let rows: Vec<(&[nml_core::mods::LiveMod], i64)> = mods.iter().map(|m| (&m[..], 0)).collect();
        let net = nml_core::spell::casting_net("the caster", &rows, amplifier, epoch) + conduit_mod;
        vdict! { "net" => net, "target" => nml_core::spell::cast_base_target(base, net) }
    }

    /// A1: whether a profile's Bane flag comes from Lacerate alone at `rules_epoch` (`estimate::lacerate_only`).
    #[func]
    fn estimate_lacerate_only(&self, profile: VarDictionary, rules_epoch: i64) -> bool {
        let f = estimatecall::fields_of(&profile);
        nml_core::estimate::lacerate_only(&f, rules_epoch.max(0) as u32)
    }

    /// The distance gate a Surge or Bane entry stamps (`estimate::over_in_gate`).
    #[func]
    fn estimate_over_in_gate(&self, params: VarDictionary, rules_epoch: i64) -> f64 {
        let p = crate::mvcall::flat(&params.to_variant());
        nml_core::estimate::over_in_gate(&p, rules_epoch.max(0) as u32)
    }

    /// The Takedown rule a profile reach carries (`estimate::takedown_rule_for_profile`).
    #[func]
    fn estimate_takedown_rule(&self, view: VarDictionary, profile_range: i64, lookup: Callable) -> GString {
        let unit = estimatecall::unit_of(&view);
        let mut read = |name: &str| estimatecall::lookup_entry(&lookup, name);
        GString::from(nml_core::estimate::takedown_rule_for_profile(&unit, profile_range, &mut read).as_str())
    }

    /// `AiEv.stamp_sergeant`'s leading passes (`estimate::stamp_profile_basics`): mutates the table
    /// profile dictionaries in place.
    #[func]
    fn estimate_stamp_profile_basics(&self, view: VarDictionary, profiles: VarArray, rules_epoch: i64,
            versatile_enabled: bool, lookup: Callable) {
        let unit = estimatecall::unit_of(&view);
        let mut fields: Vec<nml_core::estimate::Fields> = Vec::new();
        let mut handles: Vec<VarDictionary> = Vec::new();
        for v in profiles.iter_shared() {
            if let Ok(d) = v.try_to::<VarDictionary>() {
                fields.push(estimatecall::fields_of(&d));
                handles.push(d);
            }
        }
        let before = fields.clone();
        let mut read = |name: &str| estimatecall::lookup_entry(&lookup, name);
        nml_core::estimate::stamp_profile_basics(
            &unit,
            &mut fields,
            rules_epoch.max(0) as u32,
            versatile_enabled,
            &mut read,
        );
        for ((d, b), a) in handles.iter_mut().zip(&before).zip(&fields) {
            estimatecall::apply_fields(d, b, a);
        }
    }

    /// `AiEv.stamp_sergeant`'s Surge-family passes (`estimate::stamp_profile_surge`): mutates the
    /// table profile dictionaries in place.
    #[func]
    fn estimate_stamp_profile_surge(&self, view: VarDictionary, profiles: VarArray, rules_epoch: i64,
            lookup: Callable) {
        let unit = estimatecall::unit_of(&view);
        let mut fields: Vec<nml_core::estimate::Fields> = Vec::new();
        let mut handles: Vec<VarDictionary> = Vec::new();
        for v in profiles.iter_shared() {
            if let Ok(d) = v.try_to::<VarDictionary>() {
                fields.push(estimatecall::fields_of(&d));
                handles.push(d);
            }
        }
        let before = fields.clone();
        let mut read = |name: &str| estimatecall::lookup_entry(&lookup, name);
        nml_core::estimate::stamp_profile_surge(
            &unit,
            &mut fields,
            rules_epoch.max(0) as u32,
            &mut read,
        );
        for ((d, b), a) in handles.iter_mut().zip(&before).zip(&fields) {
            estimatecall::apply_fields(d, b, a);
        }
    }

    /// `AiEv.stamp_sergeant`'s remaining passes (`estimate::stamp_profile_tail`): mutates the
    /// table profile dictionaries in place.
    #[func]
    fn estimate_stamp_profile_tail(
        &self,
        view: VarDictionary,
        profiles: VarArray,
        rules_epoch: i64,
        lookup: Callable,
    ) {
        let unit = estimatecall::unit_of(&view);
        let mut fields: Vec<nml_core::estimate::Fields> = Vec::new();
        let mut handles: Vec<VarDictionary> = Vec::new();
        for v in profiles.iter_shared() {
            if let Ok(d) = v.try_to::<VarDictionary>() {
                fields.push(estimatecall::fields_of(&d));
                handles.push(d);
            }
        }
        let before = fields.clone();
        let mut read = |name: &str| estimatecall::lookup_entry(&lookup, name);
        nml_core::estimate::stamp_profile_tail(
            &unit,
            &mut fields,
            rules_epoch.max(0) as u32,
            &mut read,
        );
        for ((d, b), a) in handles.iter_mut().zip(&before).zip(&fields) {
            estimatecall::apply_fields(d, b, a);
        }
    }

    /// `AiEv._stamp_weapon_bane_alias` (`estimate::stamp_weapon_bane_alias`): mutates the profile in place.
    #[func]
    fn estimate_stamp_weapon_bane_alias(&self, profile: VarDictionary, rules_epoch: i64, lookup: Callable) {
        let mut d = profile;
        let before = estimatecall::fields_of(&d);
        let mut after = before.clone();
        let mut read = |name: &str| estimatecall::lookup_entry(&lookup, name);
        nml_core::estimate::stamp_weapon_bane_alias(&mut after, rules_epoch.max(0) as u32, &mut read);
        estimatecall::apply_fields(&mut d, &before, &after);
    }

    /// `AiEv._stamp_map_cover_regen` (`estimate::stamp_map_cover_regen`): mutates the profile in place.
    #[func]
    fn estimate_stamp_map_cover_regen(&self, profile: VarDictionary, view: VarDictionary, lookup: Callable) {
        let unit = estimatecall::unit_of(&view);
        let mut d = profile;
        let before = estimatecall::fields_of(&d);
        let mut after = before.clone();
        let mut read = |name: &str| estimatecall::lookup_entry(&lookup, name);
        nml_core::estimate::stamp_map_cover_regen(&unit, &mut after, &mut read);
        estimatecall::apply_fields(&mut d, &before, &after);
    }

    /// The expected hits a Parry defender cancels (`estimate::parry_cancels`).
    #[func]
    fn estimate_parry_cancels(&self, def_ctx: VarDictionary, hits: f64, rules_epoch: i64) -> f64 {
        let ctx = crate::mvcall::flat(&def_ctx.to_variant());
        nml_core::estimate::parry_cancels(&ctx, hits, rules_epoch.max(0) as u32)
    }

    /// Whether the Surge/Shred alias families pay at this distance (`estimate::alias_gate_fires`).
    #[func]
    fn estimate_alias_gate_fires(&self, melee: bool, dist_in: f64, rules_epoch: i64) -> bool {
        nml_core::estimate::alias_gate_fires(melee, dist_in, rules_epoch.max(0) as u32)
    }

    /// Whether a profile's stamped Bane condition opens against the target (`estimate::bane_applies`).
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn estimate_bane_applies(&self, profile: VarDictionary, target_tough: i64, target_defense: i64,
            dist_in: f64, melee: bool, target: VarDictionary) -> bool {
        let p = estimatecall::fields_of(&profile);
        let t = crate::mvcall::flat(&target.to_variant());
        nml_core::estimate::bane_applies(&p, target_tough, target_defense, dist_in, melee, &t)
    }

    /// `AiEv.ctx_for`'s rule facts of a live unit (`unit::table_unit_facts`, the table's reading): `view` is the host's
    /// member dictionary (`plain::table_member`) with `fatigued` and `heroes` (one member dictionary per attached hero).
    /// Answers `melee_evasion`, `fortified`, `fortified_over_in`, `guarded`, `shielded`, `brace_models`, `parry_dice`,
    /// `parry_carrier_dice`, `regen_target`, `regen_target_spell`, `aircraft_hit_penalty`, `valiant_bonus`,
    /// `morale_rating`. The rule is the core's; this only converts.
    #[func]
    fn ev_unit_facts(&mut self, view: VarDictionary, rules_epoch: i64) -> VarDictionary {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let host = crate::plain::table_member(&view);
        let heroes: Vec<nml_core::unit::TableMember> = crate::plain::any_array(&view.get("heroes").unwrap_or_default())
            .iter_shared()
            .map(|h| crate::plain::table_member(&h.try_to::<VarDictionary>().unwrap_or_default()))
            .collect();
        let fatigued = crate::plain::flag(&view.get("fatigued").unwrap_or_default());
        let f = nml_core::unit::table_unit_facts(reg, &host, &heroes, fatigued, rules_epoch.max(0) as u32);
        let mut d = VarDictionary::new();
        d.set("melee_evasion", f.melee_evasion);
        d.set("fortified", f.fortified);
        d.set("fortified_over_in", f.fortified_over_in);
        d.set("guarded", f.guarded);
        d.set("shielded", f.shielded);
        d.set("brace_models", f.brace_models);
        d.set("parry_dice", f.parry_dice);
        d.set("parry_carrier_dice", f.parry_carrier_dice);
        d.set("regen_target", f.regen_target);
        d.set("regen_target_spell", f.regen_target_spell);
        d.set("aircraft_hit_penalty", f.aircraft_hit_penalty);
        d.set("valiant_bonus", f.valiant_bonus);
        d.set("morale_rating", f.morale_rating);
        d
    }

    /// The AI estimate context's rule facts (`unit::table_estimate_ctx`, `AiEv.ctx_for`'s rule keys): `view` is
    /// `AiEv._facts_view` (host member + `fatigued`, `shaken`, `heroes`, each with `limited_used`). Answers the
    /// estimate rule keys. The rule is the core's; this only converts.
    #[func]
    fn ev_estimate_ctx(&mut self, view: VarDictionary, rules_epoch: i64) -> VarDictionary {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let member = |d: &VarDictionary| nml_core::unit::CounterMember {
            member: crate::plain::table_member(d),
            limited_used: crate::plain::any_array(&d.get("limited_used").unwrap_or_default())
                .iter_shared()
                .map(|v| crate::plain::text(&v))
                .collect(),
        };
        let members: Vec<nml_core::unit::CounterMember> = std::iter::once(member(&view))
            .chain(
                crate::plain::any_array(&view.get("heroes").unwrap_or_default())
                    .iter_shared()
                    .map(|h| member(&h.try_to::<VarDictionary>().unwrap_or_default())),
            )
            .collect();
        let flag = |k: &str| crate::plain::flag(&view.get(k).unwrap_or_default());
        let f = nml_core::unit::table_estimate_ctx(
            reg,
            &members,
            flag("fatigued"),
            flag("shaken"),
            rules_epoch.max(0) as u32,
        );
        let mut d = VarDictionary::new();
        d.set("defense", f.defense);
        d.set("morale_bonus", f.morale_bonus);
        d.set("valiant_bonus", f.valiant_bonus);
        d.set("tough", f.tough);
        d.set("artillery", f.artillery);
        d.set("artillery_shooter_over_in", f.artillery_shooter_over_in);
        d.set(
            "artillery_shooter_needs_hold",
            f.artillery_shooter_needs_hold,
        );
        d.set("artillery_target_over_in", f.artillery_target_over_in);
        d.set(
            "artillery_target_hit_penalty_v36",
            f.artillery_target_hit_penalty_v36,
        );
        d.set(
            "artillery_target_most_models",
            f.artillery_target_most_models,
        );
        d.set("furious", f.furious);
        d.set("fearless", f.fearless);
        d.set("impact", f.impact);
        d.set("heavy_impact", f.heavy_impact);
        d.set("ravage", f.ravage);
        d.set("stealth", f.stealth);
        d.set("evasive", f.evasive);
        d.set("melee_evasion", f.melee_evasion);
        d.set("fortified", f.fortified);
        d.set("fortified_over_in", f.fortified_over_in);
        d.set("guarded", f.guarded);
        d.set("guarded_charge_over_in", f.guarded_charge_over_in);
        d.set("ranged_shrouding", f.ranged_shrouding);
        d.set("shielded", f.shielded);
        d.set("counter_strikes_first", f.counter_strikes_first);
        d.set("brace_models", f.brace_models);
        d.set("parry_dice", f.parry_dice);
        d.set("parry_carrier_dice", f.parry_carrier_dice);
        d.set("regeneration", f.regeneration);
        d.set("regen_target", f.regen_target);
        d.set("regen_target_spell", f.regen_target_spell);
        d.set("aircraft_hit_penalty", f.aircraft_hit_penalty);
        d
    }

    /// The Counter facts of a live unit (`unit::table_counter_facts`): `view` is the host's member dictionary
    /// (`plain::table_member`, its weapons with `name` and `attacks`) with `limited_used`, `fatigued`, `shaken` and
    /// `heroes` (one member dictionary with its own `limited_used` per attached hero). Answers `has_counter`,
    /// `strikes_back`, `strikes_first`, `counter_models`. The rule is the core's; this only converts.
    #[func]
    fn counter_facts(&mut self, view: VarDictionary, rules_epoch: i64) -> VarDictionary {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let member = |d: &VarDictionary| nml_core::unit::CounterMember {
            member: crate::plain::table_member(d),
            limited_used: crate::plain::any_array(&d.get("limited_used").unwrap_or_default()).iter_shared()
                .map(|v| crate::plain::text(&v)).collect(),
        };
        let members: Vec<nml_core::unit::CounterMember> = std::iter::once(member(&view))
            .chain(crate::plain::any_array(&view.get("heroes").unwrap_or_default()).iter_shared()
                .map(|h| member(&h.try_to::<VarDictionary>().unwrap_or_default())))
            .collect();
        let flag = |k: &str| crate::plain::flag(&view.get(k).unwrap_or_default());
        let f = nml_core::unit::table_counter_facts(reg, &members, flag("fatigued"), flag("shaken"),
            rules_epoch.max(0) as u32);
        let mut d = VarDictionary::new();
        d.set("has_counter", f.has_counter);
        d.set("strikes_back", f.strikes_back);
        d.set("strikes_first", f.strikes_first);
        d.set("counter_models", f.counter_models);
        d
    }

    /// The unit-rule leg of one member's Brace cut (`unit::table_brace_unit_rule`, the old `AiEv.brace_unit_rule`): the
    /// first UNIT rule resolving to the Brace primitive, `{"x": X, "rule": book name}`; `{}` without one. `view` is the
    /// member dictionary (`plain::profile_of`); the Brace weapon leg stays the caller's. The rule is the core's; this
    /// only converts.
    #[func]
    fn ev_brace_unit_rule(&mut self, view: VarDictionary, rules_epoch: i64) -> VarDictionary {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        reg.set_rules_epoch(rules_epoch.max(0) as u32);
        let p = crate::plain::profile_of(&view);
        let mut d = VarDictionary::new();
        if let Some((name, x)) = nml_core::unit::table_brace_unit_rule(reg, &p) {
            d.set("x", x);
            d.set("rule", name);
        }
        d
    }

    /// The play-time granted rules the core plays on their recipient by these exact names (`mods::PLAY_TIME_GRANTS`):
    /// the table's solo "not automated" note mutes a live grant only when its name is listed. The list is the core's.
    #[func]
    fn play_time_grants(&self) -> PackedStringArray {
        nml_core::mods::PLAY_TIME_GRANTS.iter().map(|n| GString::from(*n)).collect()
    }

    /// The granted bases of a unit's carried "<X> Aura" rules (`unit::table_aura_granted_bases`, the old
    /// `AiEv.aura_granted_rules`): `view` is the member dictionary (`plain::profile_of`-shaped) - `game_system`,
    /// `faction_folder`, `special_rules` and `attached_hero_rules` (one rule list per attached hero). Answers one
    /// entry per granted base, deduped, in carried order. The rule is the core's; this only converts.
    #[func]
    fn ev_aura_grants(&mut self, view: VarDictionary, rules_epoch: i64) -> PackedStringArray {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let epoch = rules_epoch.max(0) as u32;
        reg.set_rules_epoch(epoch);
        let p = crate::plain::profile_of(&view);
        nml_core::unit::table_aura_granted_bases(reg, &p, epoch)
            .iter().map(|b| GString::from(b.as_str())).collect()
    }

    /// The auras in `carried` (a model's items) that lend its unit a rule (`unit::lent_auras`): `granted` = the names the unit has
    /// from an aura, `heroes` = the rules of its living joined Heroes. Any array type, as the import has them.
    #[func]
    fn lent_auras(
        &mut self, system: GString, faction: GString, carried: Variant, granted: Variant, heroes: Variant, rules_epoch: i64,
    ) -> VarArray {
        let names = |v: &Variant| plain::any_array(v).iter_shared().map(|r| plain::text(&r)).collect::<Vec<_>>();
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let lent = nml_core::unit::lent_auras(reg, &system.to_string(), &faction.to_string(), &names(&carried), &names(&granted),
            &names(&heroes), u32::try_from(rules_epoch).unwrap_or(0));
        lent.iter().map(|a| a.to_variant()).collect()
    }

    /// The name the core reads a picked skirmish aura grant `rule` ("<X> (aura)") under, for `system` / `faction` at
    /// `rules_epoch` (`unit::picked_aura_read`), "" when the grant is read as it stands: the table's solo "not automated"
    /// note stays silent for a grant the core plays this way. The rule is the core's; this only converts.
    #[func]
    fn picked_aura_grant_read(&mut self, system: GString, faction: GString, rule: GString, rules_epoch: i64) -> GString {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let read = nml_core::unit::picked_aura_read(reg, &system.to_string(), &faction.to_string(), &rule.to_string(),
            u32::try_from(rules_epoch).unwrap_or(0));
        GString::from(read.unwrap_or_default().as_str())
    }

    /// Whether EVERY living member of the joined unit carries `rule` (`unit::table_rule_on`, All). `view` is
    /// `AiEv.rules_view`: `alive`, `special_rules` and `heroes` (one such member per attached hero; none for Takedown's
    /// unit of [1]). The rule is the core's; this only converts.
    #[func]
    fn ev_rule_on_all(&self, view: VarDictionary, rule: GString) -> bool {
        let (host, heroes) = crate::plain::rules_unit(&view);
        nml_core::unit::table_rule_on(&host, &heroes, &rule.to_string(), nml_core::unit::TableQuantifier::All, 0)
    }

    /// Whether MOST living models of the joined unit carry `rule` (`unit::table_rule_on`, Most; ruling D-MOST): a
    /// strict majority, each living joined hero one model. `view` as in `ev_rule_on_all`.
    #[func]
    fn ev_rule_on_most(&self, view: VarDictionary, rule: GString) -> bool {
        let (host, heroes) = crate::plain::rules_unit(&view);
        nml_core::unit::table_rule_on(&host, &heroes, &rule.to_string(), nml_core::unit::TableQuantifier::Most, 0)
    }

    /// Ordered charge penalty and floor for the recorded target, or an empty array.
    #[func]
    fn captured_melee_shroud(&mut self, view: VarDictionary, rules_epoch: i64) -> VarArray {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let (host, heroes) = plain::rules_unit(&view);
        nml_core::unit::captured_melee_shroud(reg, &host, &heroes, rules_epoch.max(0) as u32)
            .into_iter().flatten().map(|x| x.to_variant()).collect()
    }

    /// The live morale seed and its source for the joined unit in an AiEv facts view.
    #[func]
    fn captured_morale(&mut self, view: VarDictionary, rules_epoch: i64) -> VarDictionary {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let (host, heroes) = plain::rules_unit(&view);
        let (bonus, name) = nml_core::unit::captured_morale(reg, &host, &heroes, rules_epoch.max(0) as u32);
        vdict! { "bonus" => bonus, "name" => name.as_str() }
    }

    /// Row MOR-06: the most-models read for its names from `EPOCH_73_V36`, else every model (`unit::table_rule_on`,
    /// Family). `view` as in `ev_rule_on_all`.
    #[func]
    fn ev_rule_on_family(&self, view: VarDictionary, rule: GString, rules_epoch: i64) -> bool {
        let (host, heroes) = crate::plain::rules_unit(&view);
        nml_core::unit::table_rule_on(&host, &heroes, &rule.to_string(), nml_core::unit::TableQuantifier::Family,
            rules_epoch.max(0) as u32)
    }

    #[func]
    fn battleborn_host(&self, shaken: bool, attached: bool) -> bool {
        nml_core::round::battleborn_host(shaken, attached)
    }

    #[func]
    fn battleborn_recovered(&self, faces: PackedInt64Array, target: i64) -> bool {
        nml_core::round::battleborn_recovered(faces.as_slice(), target)
    }

    /// Read the live book entries, including the table's faction aliases and edition.
    #[func]
    fn round_start_recovery(&self, view: VarDictionary, rules_epoch: i64) -> VarDictionary {
        let (host, heroes) = plain::rules_unit(&view);
        let entry = |key: &str| {
            registry_entry(&view.get(key).unwrap_or_default().try_to::<VarDictionary>().unwrap_or_default())
        };
        let aliases: Vec<_> = plain::any_array(&view.get("aliases").unwrap_or_default()).iter_shared()
            .filter_map(|v| v.try_to::<VarDictionary>().ok())
            .map(|row| (plain::text(&row.get("name").unwrap_or_default()), registry_entry(&row)))
            .collect();
        let empty = plain::flag(&view.get("book_empty").unwrap_or_default());
        match nml_core::unit::table_round_recovery(&host, &heroes, rules_epoch.max(0) as u32, empty,
            &entry("battleborn"), &entry("steadfast"), &aliases) {
            Some((name, target)) => vdict! { "rule" => name.as_str(), "target" => target },
            None => VarDictionary::new(),
        }
    }

    /// The name the move bands look the rule `rule` of a unit of `system` / `faction` up under (`unit::move_rule_read`).
    #[func]
    fn move_rule_read(&mut self, system: GString, faction: GString, rule: GString, rules_epoch: i64) -> GString {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let read = nml_core::unit::move_rule_read(reg, &system.to_string(), &faction.to_string(), &rule.to_string(), rules_epoch.max(0) as u32);
        GString::from(read.as_str())
    }

    /// What member `me` of a joined unit reads (`joined_auras::joined_aura_rules`): `{rules, lost}`. `members` = one
    /// `[living models, rules, the names an aura gave it, items]` each, an item `[rules, per carrier: it lives]`. An imported army
    /// has typed lists (`Array[String]`), so each list is read as any array; an entry the core leaves stays as it is.
    #[func]
    fn joined_aura_rules(&mut self, system: GString, faction: GString, rules: Variant, me: i64, members: VarArray, rules_epoch: i64) -> VarDictionary {
        let names = |v: &Variant| plain::any_array(v).iter_shared().map(|r| plain::text(&r)).collect::<Vec<_>>();
        let item = |v: Variant| plain::any_array(&v);
        let members: Vec<Member> = members.iter_shared().map(item).map(|m| Member {
            alive: plain::int(&m.at(0)) > 0,
            rules: names(&m.at(1)),
            lent: names(&m.at(2)),
            items: plain::any_array(&m.at(3)).iter_shared().map(item)
                .map(|i| AuraItem { rules: names(&i.at(0)), carriers: plain::any_array(&i.at(1)).iter_shared().map(|c| c.booleanize()).collect() }).collect(),
        }).collect();
        let (own, me) = (names(&rules), usize::try_from(me).unwrap_or(usize::MAX));
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let read = joined_aura_rules(reg, &system.to_string(), &faction.to_string(), &own, me, &members,
            u32::try_from(rules_epoch).unwrap_or(0));
        let printed = plain::any_array(&rules);
        let kept = printed.iter_shared().zip(own.iter().zip(&read));
        let rules: VarArray = kept.filter_map(|(entry, (was, now))| now.as_ref().map(|n| if n == was { entry } else { n.to_variant() })).collect();
        let lost = own.iter().zip(&read).filter(|(_, now)| now.is_none()).map(|(was, _)| was.to_variant());
        vdict! { "rules" => &rules, "lost" => &lost.collect::<VarArray>() }
    }

    /// The bands `[advance, rush, charge]` self-play's list import gives a unit with `rules` (`activation::captured_move_bands`).
    /// No game path asks it: the suite that walks every rule row holds it to the table's own bands.
    #[func]
    fn captured_move_bands(&mut self, system: GString, faction: GString, rules: PackedStringArray, rules_epoch: i64) -> PackedFloat64Array {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let rules: Vec<String> = rules.as_slice().iter().map(GString::to_string).collect();
        let bands = nml_core::activation::captured_move_bands(reg, &system.to_string(), &faction.to_string(), &rules, rules_epoch.max(0) as u32);
        PackedFloat64Array::from(&bands[..])
    }

    /// One ordered list of base names for all passes over the same movement rules. Retain duplicates and Aura.
    #[func]
    fn movement_rule_names(&self, rules: PackedStringArray) -> PackedStringArray {
        rules.as_slice().iter()
            .map(|rule| GString::from(nml_core::rules::movement_rule_base_name(&rule.to_string())))
            .collect()
    }

    /// Ordered printed rules and item lists. The supplied lookup reads the table's active
    /// system, faction and edition, including maps loaded from alternate paths.
    #[func]
    fn rules_primitive_rows(&self, printed: VarArray, grants: VarArray, primitive: GString, lookup: Callable) -> VarArray {
        let mut granted = Vec::new();
        for list in grants.iter_shared() {
            granted.extend(plain::any_array(&list).iter_shared().map(|v| v.to_string()));
        }
        let rows = nml_core::rules::primitive_rows(&rule_names(&printed), &granted, &primitive.to_string(), |name| {
            let entry = lookup.call(&[name.to_variant()]).try_to::<VarDictionary>().ok()?;
            let kind = entry.get("primitive")?;
            if kind.get_type() != VariantType::STRING { return None; }
            Some((kind.to_string(), entry.get("params").unwrap_or_else(|| VarDictionary::new().to_variant())))
        });
        let mut out = VarArray::new();
        for (name, rating, params) in rows {
            let row = vdict! { "name" => name.as_str(), "rating" => rating, "params" => &params };
            out.push(&row.to_variant());
        }
        out
    }

    /// The rating X of the host's unit-level "Name(X)" rule (`rules::unit_rating`), 0 when absent. `view` is
    /// `AiEv.rules_view` (its `special_rules`; a `{"name": ...}` entry carries no rating, as on the table).
    #[func]
    fn rules_unit_rating(&self, view: VarDictionary, rule_name: GString) -> i64 {
        nml_core::rules::unit_rating(&crate::plain::table_member(&view).p.special_rules, &rule_name.to_string())
    }

    /// A unit's spell tokens (`caster_tokens`): `value` its Caster rating, `income` its income per round and starting
    /// tokens, `group` whether it is a Caster Group, `refill` its tokens after the round-start refill from `current`
    /// with the income `per_round` it holds. `view` is `AiEv.rules_view` (its `special_rules`, `alive` and
    /// `game_system`), read as its system's book at `rules_epoch`.
    #[func]
    fn caster_tokens(&self, view: VarDictionary, current: i64, per_round: i64, rules_epoch: i64) -> VarDictionary {
        let member = crate::plain::table_member(&view);
        let rules = &member.p.special_rules;
        let system = member.p.game_system.as_str();
        let epoch = u32::try_from(rules_epoch.max(0)).unwrap_or(0);
        let alive = view.get("alive").map_or(0, |v| plain::int(&v));
        let group = nml_core::caster_tokens::is_group(rules);
        vdict! {
            "value" => nml_core::caster_tokens::value(rules, alive, system, epoch),
            "income" => nml_core::caster_tokens::income(rules, alive, system, epoch),
            "group" => group,
            "refill" => nml_core::caster_tokens::refill(current, per_round, group, alive, system, epoch),
            "lends" => nml_core::caster_tokens::lends_value(rules),
        }
    }

    /// Whether `view` is a Caster Group unit the rules core reads at `rules_epoch` (`nml_core::caster_group::eligible`).
    #[func]
    fn caster_group_eligible(&self, view: VarDictionary, rules_epoch: i64) -> bool {
        let member = crate::plain::rules_member(&view);
        let epoch = u32::try_from(rules_epoch.max(0)).unwrap_or(0);
        nml_core::caster_group::eligible(&member.p, epoch)
    }

    /// The per-activation charge exemption from the live unit's own rule entries.
    #[func]
    fn charge_ignores_difficult(&self, rules: VarArray) -> bool {
        nml_core::unit::charge_ignores_difficult(&rule_names(&rules))
    }

    /// Whether the host carries `rule` by its EXACT name, rating stripped (`unit::has_exact_rule`). `view` is
    /// `AiEv.rules_view`.
    #[func]
    fn rules_has_exact(&self, view: VarDictionary, rule: GString) -> bool {
        nml_core::unit::has_exact_rule(&crate::plain::rules_member(&view).p.special_rules, &rule.to_string())
    }

    /// Whether `view` (`AiEv.rules_view`) - the host or any hero joined to it - carries `rule` (`unit::table_chain_has_special_rule`).
    #[func]
    fn rules_chain_has(&self, view: VarDictionary, rule: GString) -> bool {
        let (host, heroes) = crate::plain::rules_unit(&view);
        nml_core::unit::table_chain_has_special_rule(&host, &heroes, &rule.to_string())
    }

    /// Whether a Flying unit moves through other units at `rules_epoch` (`unit::table_flies_through_units`): `rules` is
    /// the unit's special-rule list (strings or `{"name"}` entries).
    #[func]
    fn flies_through_units(&self, rules: VarArray, rules_epoch: i64) -> bool {
        nml_core::unit::table_flies_through_units(&rule_names(&rules), rules_epoch.max(0) as u32)
    }

    /// Whether a once-per-game Shot Modifier / Piercing Assault entry is spent at `rules_epoch` (`unit::shot_feat_spent`).
    #[func]
    fn shot_feat_spent(&self, rules_epoch: i64, uses_per_game: i64, latched: bool) -> bool {
        nml_core::unit::shot_feat_spent(rules_epoch.max(0) as u32, uses_per_game, latched)
    }

    #[func]
    fn printed_rule_active(&self, printed: bool, missing: bool, registered: bool) -> bool {
        nml_core::unit::printed_rule_active(printed, || (missing, registered))
    }

    #[func]
    fn delayed_action_carrier(&self, alive: i64, rules: VarArray, alias: bool) -> bool {
        nml_core::pass_turn::table_carrier(alive, &rule_names(&rules), alias)
    }

    #[func]
    fn delayed_action_surplus(&self, opponent: i64, own: i64) -> bool {
        nml_core::pass_turn::surplus(opponent, own)
    }

    #[func]
    fn delayed_action_spent(&self, stamp: i64, round: i64) -> bool {
        nml_core::pass_turn::pass_spent(stamp, round)
    }

    #[func]
    fn settle_pass(&self, round: i64, pending: i64, ai: bool, advance_replies: bool) -> PackedInt64Array {
        let (stamp, replies) = nml_core::pass_turn::settle_pass(round, pending, ai, advance_replies);
        PackedInt64Array::from(&[stamp, replies][..])
    }

    #[func]
    fn delayed_action_refusal(&self, carrier: bool, activated: bool, used: bool, opponent: i64, own: i64) -> GString {
        GString::from(nml_core::pass_turn::refusal(carrier, activated, used, opponent, own).as_str())
    }

    /// G4-T2 (`unit::chain_holder`): which member of the joined unit `view` (`AiEv.rules_view`) holds its models now -
    /// 0 the host, k the k-th entry of its `heroes`, -1 nobody. `rules_epoch` is the game's (`AiActRecorder.rules_epoch`).
    #[func]
    fn rules_chain_holder(&self, view: VarDictionary, rules_epoch: i64) -> i64 {
        let (host, heroes) = crate::plain::rules_unit(&view);
        let epoch = u32::try_from(rules_epoch).unwrap_or(0);
        nml_core::unit::chain_holder(host.alive, heroes.iter().map(|h| h.alive), epoch).map_or(-1, |k| k as i64)
    }

    /// `unit::rules_holder`: which member's printed rules answer for the joined unit `view` (`AiEv.rules_view`), 0 the host.
    #[func]
    fn rules_holder(&self, view: VarDictionary, rules_epoch: i64) -> i64 {
        let ((host, heroes), system) = (crate::plain::rules_unit(&view), view.get("game_system").map_or_else(String::new, |v| crate::plain::text(&v)));
        nml_core::unit::rules_holder(&system, host.alive, heroes.iter().map(|h| h.alive), u32::try_from(rules_epoch).unwrap_or(0)) as i64
    }

    /// The living models of the joined unit `view` (`AiEv.rules_view`): the host's own plus each attached hero's
    /// (`unit::combined_alive`, the resolver's `sim::combined_alive`). The table's `SoloController.combined_alive`
    /// asks it; the rule is the core's, this only converts.
    #[func]
    fn rules_combined_alive(&self, view: VarDictionary) -> i64 {
        let (host, heroes) = crate::plain::rules_unit(&view);
        nml_core::unit::combined_alive(host.alive, heroes.iter().map(|h| h.alive))
    }

    /// The starting size of the joined unit `view`: `models` of the host plus `models` of each entry of its `heroes`
    /// (`unit::combined_total`, the resolver's `sim::combined_total`). The rule is the core's; this only converts.
    #[func]
    fn rules_combined_total(&self, view: VarDictionary) -> i64 {
        let models = |d: &VarDictionary| crate::plain::int(&d.get("models").unwrap_or_default());
        let heroes = crate::plain::any_array(&view.get("heroes").unwrap_or_default()).iter_shared()
            .map(|h| models(&h.try_to::<VarDictionary>().unwrap_or_default())).collect::<Vec<_>>();
        nml_core::unit::combined_total(models(&view), heroes)
    }

    #[func]
    fn split_target_pick(&self, declared: bool, first: i64, candidate: i64) -> VarDictionary {
        use nml_core::activation::{split_target_pick, SplitTargetPick};
        let pick = split_target_pick(declared, first, candidate);
        vdict! { "locked" => pick == SplitTargetPick::Locked, "duplicate_target" => pick == SplitTargetPick::Duplicate }
    }

    #[func]
    fn human_attack_outcome(&self, melee: bool, handled: bool, target_matches: bool) -> VarDictionary {
        let out = nml_core::activation::human_attack_outcome(melee, handled, target_matches);
        vdict! { "free_roll" => out.free_roll, "hold_charge" => out.hold_charge,
            "shot" => out.shot, "complete_and_close" => out.complete_and_close }
    }

    #[func]
    fn human_attack_completion(&self, spent: bool, cancelled: bool, optional_shot: bool) -> VarDictionary {
        let end = nml_core::activation::human_attack_completion(spent, cancelled, optional_shot);
        vdict! { "activate" => end.activate, "hold_fire" => end.hold_fire, "pump" => end.pump }
    }

    #[func]
    fn targeting_refusal(&self, activated: bool, owner: i64, on_turn: Variant) -> GString {
        GString::from(nml_core::activation::targeting_refusal(activated, owner, on_turn.try_to::<i64>().ok()))
    }

    /// GF Core Rules v3.6.1 p.1, Shaken: why a Shaken unit (host or living joined Hero) cannot cast, or "" when it may.
    #[func]
    fn shaken_idle_refusal(&self, host_shaken: bool, hero_shaken: bool, rules_epoch: i64) -> GString {
        GString::from(nml_core::activation::shaken_idle_refusal(host_shaken, hero_shaken,
            rules_epoch.clamp(0, i64::from(u32::MAX)) as u32))
    }

    /// GF Core Rules v3.6.1 p.1, Shaken: whether the whole unit is Shaken from the table's flags (`host` and each
    /// joined Hero as `[alive, shaken]`). From EPOCH_199_MARK_GRANTS any living member counts; below 199 only the host.
    #[func]
    fn whole_unit_shaken(&self, host_alive: bool, host_shaken: bool, heroes: VarArray, rules_epoch: i64) -> bool {
        let rows: Vec<(bool, bool)> = heroes.iter_shared().map(|h| {
            let r = h.try_to::<VarArray>().unwrap_or_default();
            (r.get(0).map(|v| plain::flag(&v)).unwrap_or(false), r.get(1).map(|v| plain::flag(&v)).unwrap_or(false))
        }).collect();
        nml_core::sim::whole_unit_shaken_flags(host_alive, host_shaken, &rows,
            rules_epoch.clamp(0, i64::from(u32::MAX)) as u32)
    }

    /// U23a prove-only: one drag's ordered guards, marshalled from the table's facts.
    #[func]
    fn drag_admission(&self, view: VarDictionary) -> VarDictionary {
        let (f, i) = (|k: &str| plain::flag(&view.get(k).unwrap_or_default()), |k: &str| plain::int(&view.get(k).unwrap_or_default()));
        let a = nml_core::activation::drag_admission(&nml_core::activation::DragInput {
            playing: f("playing"), automatic: f("automatic"), on_turn: i("on_turn"), owner: i("owner"), replacing: f("replacing"),
            finished: f("finished"), arrival: f("arrival"), lifecycle: f("lifecycle"), open_self: f("open_self"),
            open_host: f("open_host"), activated: f("activated"), enforce: f("enforce"), for_drag: f("for_drag"),
            name: plain::text(&view.get("name").unwrap_or_default()), in_reserve: f("in_reserve"), mission_reserve: f("mission_reserve"),
        });
        vdict! { "off_turn" => a.off_turn, "off_reason" => a.off_reason, "reserve" => a.reserve,
            "blocked" => a.blocked, "drag_reason" => a.drag_reason }
    }

    #[func]
    fn targeting_enemy(&self, owner: i64, other: i64, ai: bool, automatic: bool, alive: i64, reserve: bool) -> bool {
        nml_core::activation::targeting_enemy(owner, other, ai, automatic, alive, reserve)
    }

    #[func]
    fn has_statline(&self, quality: i64, defense: i64) -> bool {
        nml_core::activation::has_statline(quality, defense)
    }

    #[func]
    fn activation_unit_gone(&self, view: VarDictionary, rules_epoch: i64) -> bool {
        let (host, heroes) = crate::plain::rules_unit(&view);
        nml_core::activation::activation_unit_gone(host.alive, heroes.iter().map(|h| h.alive), rules_epoch.max(0) as u32)
    }

    /// The core's blocking decision for one sight line (`sight::blocker_units`, the walk `blockers_of_at` runs before
    /// it shapes any cylinder): whose models stand between two units, and which keys are the endpoints' own
    /// see-through chains (`sight::sight_excluded`). `view` carries the table's live facts, read not decided: `keys`
    /// one instance id per game unit in table order, `hosts` each unit's host key (-1 for none), `reserve` each
    /// unit's Ambush-reserve flag, `heroes` the joined heroes as (host key, hero key) pairs, and `from` / `to` the
    /// two endpoints' keys (0 = none). Answers `{"excluded": [the endpoints' chain keys], "blockers": [the blocking
    /// units' keys, in table order]}`; `{}` (reason in `last_error()`) without a `keys` list. The rule is the
    /// core's; this only marshals.
    #[func]
    fn los_blockers(&mut self, view: VarDictionary, rules_epoch: i64) -> VarDictionary {
        self.last_error.clear();
        let mut d = VarDictionary::new();
        let list = |k: &str| view.get(k).map(|v| crate::plain::any_array(&v)).unwrap_or_default();
        let keys: Vec<i64> = list("keys").iter_shared().map(|v| crate::plain::int(&v)).collect();
        if keys.is_empty() {
            self.last_error = "los_blockers: the view carries no keys".to_string();
            return d;
        }
        let hosts: Vec<i64> = list("hosts").iter_shared().map(|v| crate::plain::int(&v)).collect();
        let heroes: Vec<i64> = list("heroes").iter_shared().map(|v| crate::plain::int(&v)).collect();
        let reserve: Vec<bool> = list("reserve").iter_shared().map(|v| crate::plain::flag(&v)).collect();
        let mut slot_of = std::collections::HashMap::new();
        for (i, k) in keys.iter().enumerate() {
            slot_of.entry(*k).or_insert(i);
        }
        let mut attached = vec![Vec::new(); keys.len()];
        let mut attached_to: Vec<Option<usize>> = vec![None; keys.len()];
        for (i, hk) in hosts.iter().enumerate().take(keys.len()) {
            // -1 or a key the view does not carry is no host; the State read drops unknown keys the same way.
            if let Some(&s) = slot_of.get(hk) {
                attached_to[i] = Some(s);
            }
        }
        for pair in heroes.as_chunks::<2>().0 {
            if let (Some(&a), Some(&b)) = (slot_of.get(&pair[0]), slot_of.get(&pair[1])) {
                attached[a].push(b);
            }
        }
        let dormant: Vec<bool> = (0..keys.len()).map(|i| reserve.get(i).copied().unwrap_or(false)).collect();
        let from = view.get("from").map_or(0, |v| crate::plain::int(&v));
        let to = view.get("to").map_or(0, |v| crate::plain::int(&v));
        let mut endpoints = Vec::new();
        if let Some(&f) = slot_of.get(&from) {
            endpoints.push(f);
        }
        if let Some(&t) = slot_of.get(&to) {
            endpoints.push(t);
        }
        let epoch = u32::try_from(rules_epoch).unwrap_or(0);
        let excluded = nml_core::sight::sight_excluded(&attached, &attached_to, &endpoints, epoch);
        let blocking = nml_core::sight::blocker_units(&attached, &attached_to, &dormant, &endpoints, epoch);
        d.set("excluded", &(0..keys.len()).filter(|&i| excluded.contains(&i)).map(|i| keys[i]).collect::<PackedInt64Array>());
        d.set("blockers", &blocking.iter().map(|&i| keys[i]).collect::<PackedInt64Array>());
        d
    }

    /// Cover Terrain (GF/AoF Advanced Rulebook v3.6.0 p.12, `terrain::majority_in_cover`): one unit's living models as
    /// 4-number rows `[x, y, z, base radius m]`, `built_models` the models it was built with, `type_at` the board read
    /// (`SoloController.terrain_type_at`, Vector3 -> terrain type). An invalid Callable reads no cover.
    #[func]
    fn cover_majority_in(&self, rows: PackedFloat64Array, built_models: i64, type_at: Callable) -> bool {
        if !type_at.is_valid() {
            return false;
        }
        let (at, radii): (Vec<[f32; 3]>, Vec<f64>) =
            rows.as_slice().as_chunks::<4>().0.iter().map(|m| ([m[0] as f32, m[1] as f32, m[2] as f32], m[3])).unzip();
        let built = usize::try_from(built_models).unwrap_or(0);
        nml_core::terrain::majority_in_cover(&at, &radii, built, |p| {
            let t = type_at.call(&[Vector3::new(p[0], p[1], p[2]).to_variant()]);
            i32::try_from(t.try_to::<i64>().unwrap_or(0)).unwrap_or(0)
        })
    }

    /// One row per live model: x, y, z, radius (metres), Tough, wounds left, has node, its own unit flies.
    #[func]
    fn standing_dangerous(
        &self, rows: PackedFloat64Array, flags: VarDictionary, rules_epoch: i64, type_at: Callable,
    ) -> VarDictionary {
        use nml_core::dangerous::{standing_dangerous, StandingModel, StandingStatus};
        let (models, tail) = rows.as_slice().as_chunks::<8>();
        if !tail.is_empty() {
            return VarDictionary::new();
        }
        let members = models.iter().map(|m| StandingModel {
            flying: m[7] != 0.0,
            base: (m[6] != 0.0).then_some(([m[0] as f32, m[1] as f32, m[2] as f32], m[3])),
            tough: m[4] as i64,
            wounds: m[5] as i64,
        });
        let flag = |k: &str| plain::flag(&flags.get(k).unwrap_or_default());
        let status = StandingStatus {
            aircraft: flag("aircraft"), flying: flag("flying"), block: flag("block"), reserve: flag("reserve"),
            embarked: flag("embarked"), debuff: flag("debuff"),
        };
        let (models, dice) = standing_dangerous(members, status, u32::try_from(rules_epoch).unwrap_or(0), |p| {
            if !type_at.is_valid() {
                return nml_core::terrain::NONE;
            }
            let t = type_at.call(&[Vector3::new(p[0], p[1], p[2]).to_variant()]);
            i32::try_from(t.try_to::<i64>().unwrap_or(0)).unwrap_or(0)
        });
        vdict! { "models" => models, "dice" => dice }
    }

    /// Epoch-aware Grounded Speed terrain check (`terrain::grounded_in_terrain_at_epoch`): below `EPOCH_76_MOVE_FIXES`
    /// samples only the first `[x, y, z, r]` model with `fallback_radius_m`; from 76 evaluates strict majority across
    /// all models with their per-model radii widened by `within_in` inches via `type_at(Vector3) -> int`.
    #[func]
    fn grounded_in_terrain(
        &self, rows: PackedFloat64Array, fallback_radius_m: f64, within_in: f64, rules_epoch: i64, type_at: Callable,
    ) -> bool {
        if !type_at.is_valid() {
            return false;
        }
        let (at, radii): (Vec<[f32; 3]>, Vec<f64>) =
            rows.as_slice().as_chunks::<4>().0.iter().map(|m| ([m[0] as f32, m[1] as f32, m[2] as f32], m[3])).unzip();
        let fallback = if fallback_radius_m > 0.0 { fallback_radius_m } else { nml_core::sim::DEFAULT_BASE_RADIUS_M };
        let epoch = u32::try_from(rules_epoch).unwrap_or(0);
        nml_core::terrain::grounded_in_terrain_at_epoch(&at, &radii, fallback, within_in, epoch, |p| {
            let t = type_at.call(&[Vector3::new(p[0], p[1], p[2]).to_variant()]);
            i32::try_from(t.try_to::<i64>().unwrap_or(0)).unwrap_or(0)
        })
    }

    /// The melee/shooting gate of a unit-level facet (`unit::facet_applies`): the mechanics entry's `params`
    /// (`melee_only`, `shooting_only`) against a weapon profile of `profile_range` inches (0 = melee).
    #[func]
    fn rules_facet_applies(&self, params: VarDictionary, profile_range: i64) -> bool {
        let flag = |k: &str| crate::plain::flag(&params.get(k).unwrap_or_default());
        nml_core::unit::facet_applies(flag("melee_only"), flag("shooting_only"), profile_range)
    }

    /// D7 — the Ambush reserve claim of the unit `profile` (the table's profile dictionary; `deployment::reserve_claim`):
    /// `{"reserve", "alias" ("" = none), "counts_as", "infiltrate_alias", "rapid"}`. GF v3.6 Ambush: "May be set aside before
    /// deployment"; `rapid` = Rapid Ambush ("including the first" round).
    #[func]
    fn reserve_claim(&mut self, profile: VarDictionary, rules_epoch: i64) -> VarDictionary {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let c = nml_core::deployment::reserve_claim(reg, &crate::plain::profile_of(&profile), rules_epoch.max(0) as u32);
        let mut d = VarDictionary::new();
        d.set("reserve", c.reserve);
        d.set("alias", &GString::from(&c.alias));
        d.set("counts_as", &GString::from(&c.counts_as));
        d.set("infiltrate_alias", c.infiltrate_alias);
        d.set("rapid", c.rapid);
        d
    }

    /// D7 (M4) — the arrival rings of the unit `profile` (the table's profile dictionary; `deployment::arrival_rings`), in
    /// metres: `{"ring_m"` (kept from enemies when it arrives), `"repel_m"` (Repel Ambushers onto enemy arrivals, 0 = none),
    /// `"beacon_m"` (Ambush Beacon waiver per model, 0 = none)`}`. The rule is the core's; this only converts.
    #[func]
    fn arrival_rings(&mut self, profile: VarDictionary, rules_epoch: i64) -> VarDictionary {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        // A joined Hero brings the profile of the living unit it joined (`host`).
        let host = profile.get("host").and_then(|h| h.try_to::<VarDictionary>().ok()).map(|h| crate::plain::profile_of(&h));
        let r = nml_core::deployment::arrival_rings_joined(reg, &crate::plain::profile_of(&profile), host.as_ref(), rules_epoch.max(0) as u32);
        let mut d = VarDictionary::new();
        d.set("ring_m", r.ring_m);
        d.set("repel_m", r.repel_m);
        d.set("edge_band_m", r.edge_band_m);
        d.set("beacon_m", r.beacon_m);
        d
    }

    /// How the deployment doors treat the unit `profile` (the table's profile dictionary; `deployment::deploy_unit_kind`):
    /// `{"ignores_terrain"` (Strider / Flying), `"vanguard"`, `"place_in_in"` (the Vanguard entry's reach, 9" default),
    /// `"place_gap_in"` (its placement stays over this from enemy units without the rule),
    /// `"skirmish"` (book chain at or under 6")`}`. The rule is the core's; this only converts.
    #[func]
    fn deploy_unit_kind(&mut self, profile: VarDictionary, rules_epoch: i64) -> VarDictionary {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let k = nml_core::deployment::deploy_unit_kind(reg, &crate::plain::profile_of(&profile), rules_epoch.max(0) as u32);
        let mut d = VarDictionary::new();
        d.set("ignores_terrain", k.ignores_terrain);
        d.set("vanguard", k.vanguard);
        d.set("place_in_in", k.place_in_in);
        d.set("place_gap_in", nml_core::deployment::VANGUARD_GAP_IN);
        d.set("skirmish", k.skirmish);
        d
    }

    /// Whether the deployment doors treat the unit `profile` as a Scout (`deployment::deploy_scout`): the unit's own
    /// rule or an item-granted one. The flag `SideUnit.scout` carries into `deploy_order` / `scouts_set_aside`.
    #[func]
    fn deploy_scout(&self, profile: VarDictionary) -> bool {
        nml_core::deployment::deploy_scout(&crate::plain::profile_of(&profile))
    }

    /// D7 (M5) — the worst ring breach of a human Ambush arrival (`deployment::arrival_breach`): `own_in` the arriver's
    /// ring, `enemies` one `[gap_in, repel_in]` per enemy unit on the table. `{}` when no ring is breached, else
    /// `{"gap_in", "ring_in", "repel"}`. The rule is the core's; this only converts.
    #[func]
    fn arrival_breach(&self, own_in: f64, enemies: VarArray) -> VarDictionary {
        let num = |v: Variant| v.try_to::<f64>().ok().or_else(|| v.try_to::<i64>().ok().map(|i| i as f64));
        let enemies: Vec<(f64, f64)> = enemies.iter_shared().filter_map(|v| {
            let e = v.try_to::<VarArray>().ok()?;
            Some((num(e.get(0)?)?, num(e.get(1)?)?))
        }).collect();
        let mut d = VarDictionary::new();
        if let Some(b) = nml_core::deployment::arrival_breach(own_in, &enemies) {
            d.set("gap_in", b.gap_in);
            d.set("ring_in", b.ring_in);
            d.set("repel", b.repel);
        }
        d
    }

    /// D7 (M7) — the edge band breach of a human Ambush or Infiltrate arrival (`deployment::arrival_edge_breach`).
    /// `query_json`: `{"bases": [base...], "board_w_in", "board_d_in", "band_in", "epoch"}`, a base `[x_m, z_m, radius_m,
    /// oval, semi_x_m, semi_z_m, yaw, square]` as for `deploy_break`. `{}` when no band applies or every base edge is
    /// within it, else `{"gap_in", "band_in"}`. The rule is the core's; this only converts.
    #[func]
    fn arrival_edge_breach(&self, query_json: GString) -> VarDictionary {
        use nml_core::deployment::JudgedBase;
        let q: serde_json::Value = serde_json::from_str(&query_json.to_string()).unwrap_or_default();
        let epoch = u32::try_from(q["epoch"].as_i64().unwrap_or(0)).unwrap_or(0);
        let block_on = nml_core::acts::rule_on(epoch, nml_core::acts::PENDING_EPOCH_AOFR_BLOCK_DEPLOY);
        let f = |b: &serde_json::Value, i: usize| b.get(i).and_then(|v| v.as_f64()).unwrap_or(0.0);
        let bases: Vec<JudgedBase> = q["bases"].as_array().map(|a| a.as_slice()).unwrap_or(&[]).iter().map(|b| JudgedBase {
            pos: (b.get(0).and_then(serde_json::Value::as_f64).unwrap_or(f64::NAN), f(b, 1)), radius: f(b, 2),
            oval: b.get(3).and_then(|v| v.as_bool()).unwrap_or(false), semi_x: f(b, 4), semi_z: f(b, 5),
            yaw: f(b, 6) as f32, square: block_on && b.get(7).and_then(|v| v.as_bool()).unwrap_or(false),
        }).collect();
        let mut d = VarDictionary::new();
        if let Some(b) = nml_core::deployment::arrival_edge_breach(&bases, q["board_w_in"].as_f64().unwrap_or(0.0),
            q["board_d_in"].as_f64().unwrap_or(0.0), q["band_in"].as_f64().unwrap_or(0.0)) {
            d.set("gap_in", b.gap_in);
            d.set("band_in", b.band_in);
        }
        d
    }

    /// D7 (M5) — the Ambush Beacon reads of an arriving unit (`deployment::beacon_reads`): `models` its model positions
    /// (world XZ), `beacons` the side's beacon models `[Vector2 pos, radius_m]`. `{"cover": read or {}, "nearest": read or
    /// {}}`, a read being `{"beacon" (index into beacons), "dist_in", "radius_in", "covered"}`.
    #[func]
    fn beacon_reads(&self, models: PackedVector2Array, beacons: VarArray) -> VarDictionary {
        let models: Vec<(f64, f64)> = models.as_slice().iter().map(|v| (f64::from(v.x), f64::from(v.y))).collect();
        let beacons: Vec<nml_core::deployment::ArrivalBeacon> = beacons.iter_shared().filter_map(|v| {
            let b = v.try_to::<VarArray>().ok()?;
            let pos = b.get(0)?.try_to::<Vector2>().ok()?;
            let r = b.get(1)?;
            let radius_m = r.try_to::<f64>().ok().or_else(|| r.try_to::<i64>().ok().map(|i| i as f64))?;
            Some(nml_core::deployment::ArrivalBeacon { pos: (f64::from(pos.x), f64::from(pos.y)), radius_m })
        }).collect();
        let (cover, nearest) = nml_core::deployment::beacon_reads(&models, &beacons);
        let read = |r: Option<nml_core::deployment::BeaconRead>| {
            let mut d = VarDictionary::new();
            if let Some(r) = r {
                d.set("beacon", r.beacon as i64);
                d.set("dist_in", r.dist_in);
                d.set("radius_in", r.radius_in);
                d.set("covered", r.covered);
                d.set("notice", r.notice);
            }
            d
        };
        let mut d = VarDictionary::new();
        d.set("cover", &read(cover));
        d.set("nearest", &read(nearest));
        d
    }

    /// D7 (M5) — the human Ambush arrival warning (`deployment::arrival_warning`): `arrival_breach`'s worst breach plus
    /// the beacon waiver (`covered` = `beacon_reads` found a cover). `{}` when no ring is breached, else
    /// `{"gap_in", "ring_in", "repel", "waived"}`. The rule is the core's; this only converts.
    #[func]
    fn arrival_warning(&self, own_in: f64, enemies: VarArray, covered: bool) -> VarDictionary {
        let num = |v: Variant| v.try_to::<f64>().ok().or_else(|| v.try_to::<i64>().ok().map(|i| i as f64));
        let enemies: Vec<(f64, f64)> = enemies.iter_shared().filter_map(|v| {
            let e = v.try_to::<VarArray>().ok()?;
            Some((num(e.get(0)?)?, num(e.get(1)?)?))
        }).collect();
        let mut d = VarDictionary::new();
        if let Some(w) = nml_core::deployment::arrival_warning(own_in, &enemies, covered) {
            d.set("gap_in", w.breach.gap_in);
            d.set("ring_in", w.breach.ring_in);
            d.set("repel", w.breach.repel);
            d.set("waived", w.waived);
        }
        d
    }

    /// D7 (M4) — what one side's `units` project onto an Ambush arrival (`deployment::arrival_projection`). Each unit is
    /// `{"alive", "reserve", "embarked", "repel_m", "beacon_m", "models": [[Vector2 pos, base_r_m], ...]}`. Returns
    /// `{"enemies": [{"pos", "min_dist_m", "pad_m"}], "enemy_units": PackedInt64Array, "beacons": [{"pos", "radius_m",
    /// "unit" (index)}]}`. The rule (who casts a ring or a beacon circle) is the core's; this only converts.
    #[func]
    fn arrival_projection(&self, units: VarArray) -> VarDictionary {
        let num = |v: Option<Variant>| v.and_then(|v| v.try_to::<f64>().ok().or_else(|| v.try_to::<i64>().ok().map(|i| i as f64)));
        let flag = |d: &VarDictionary, k: &str| d.get(k).and_then(|v| v.try_to::<bool>().ok()).unwrap_or(false);
        let units: Vec<nml_core::deployment::FieldUnit> = units.iter_shared().map(|v| {
            let d = v.try_to::<VarDictionary>().unwrap_or_default();
            let models = d.get("models").and_then(|m| m.try_to::<VarArray>().ok()).map(|ms| ms.iter_shared().filter_map(|m| {
                let m = m.try_to::<VarArray>().ok()?;
                let p = m.get(0)?.try_to::<Vector2>().ok()?;
                Some(((f64::from(p.x), f64::from(p.y)), num(m.get(1))?, m.get(2).is_none_or(|v| plain::flag(&v))))
            }).collect()).unwrap_or_default();
            nml_core::deployment::FieldUnit {
                alive: flag(&d, "alive"),
                reserve: flag(&d, "reserve"),
                embarked: flag(&d, "embarked"),
                repel_m: num(d.get("repel_m")).unwrap_or(0.0),
                beacon_m: num(d.get("beacon_m")).unwrap_or(0.0),
                models,
            }
        }).collect();
        let f = nml_core::deployment::arrival_projection(&units);
        let v2 = |p: (f64, f64)| Vector2::new(p.0 as f32, p.1 as f32);
        let mut enemies = VarArray::new();
        for e in &f.enemies {
            let mut d = VarDictionary::new();
            d.set("pos", v2(e.pos));
            d.set("min_dist_m", e.min_dist_m);
            d.set("pad_m", e.pad_m);
            enemies.push(&d.to_variant());
        }
        let mut beacons = VarArray::new();
        for (b, i) in &f.beacons {
            let mut d = VarDictionary::new();
            d.set("pos", v2(b.pos));
            d.set("radius_m", b.radius_m);
            d.set("unit", *i as i64);
            beacons.push(&d.to_variant());
        }
        let mut d = VarDictionary::new();
        d.set("enemies", &enemies);
        d.set("enemy_units", &f.enemy_units.iter().map(|&i| i as i64).collect::<PackedInt64Array>());
        d.set("beacons", &beacons);
        d
    }

    /// D7 — whether the unit `profile` may use Ambush Re-Deployment now (`deployment::may_ambush_redeploy`): the rule on
    /// the unit and every living joined hero, alive, not attached, not in reserve, the once-per-game use unspent.
    #[func]
    fn may_ambush_redeploy(&self, profile: VarDictionary, alive: bool, used: bool, in_reserve: bool, attached: bool) -> bool {
        nml_core::deployment::may_ambush_redeploy(&crate::plain::profile_of(&profile), alive, used, in_reserve, attached)
    }

    /// D7 (D4) — the round an Ambush Re-Deployment withdrawal of `profile` in round `round` returns in; 0 = it may not
    /// withdraw now (`deployment::ambush_redeploy_return_round`).
    #[func]
    fn ambush_redeploy_return_round(&self, profile: VarDictionary, alive: bool, used: bool, in_reserve: bool, attached: bool, round: i64) -> i64 {
        nml_core::deployment::ambush_redeploy_return_round(&crate::plain::profile_of(&profile), alive, used, in_reserve, attached, round)
    }

    /// D7 (D4) — the Reinforcement judge (`deployment::reinforcement_refusal`). `own` = the unit's rule lines, `heroes` = one
    /// rule-line array per joined hero; a line is a String or a `{name}` Dictionary. Answers `{reason, hero}`: reason ""
    /// (the rule may fire), "no_rule", "hero_lacks" (hero = the index into `heroes`), "on_the_way", "spent" or "not_shaken".
    #[func]
    fn reinforcement_refusal(&self, own: VarArray, heroes: VarArray, due: bool, spent: bool, shaken: bool, destroyed: bool) -> VarDictionary {
        use nml_core::deployment::ReinforcementRefusal as R;
        let heroes: Vec<Vec<String>> =
            heroes.iter_shared().map(|h| rule_names(&h.try_to::<VarArray>().unwrap_or_default())).collect();
        let answer = nml_core::deployment::reinforcement_refusal(&rule_names(&own), &heroes, due, spent, shaken, destroyed);
        let (reason, hero) = match answer {
            None => ("", -1),
            Some(R::NoRule) => ("no_rule", -1),
            Some(R::HeroLacks(i)) => ("hero_lacks", i as i64),
            Some(R::OnTheWay) => ("on_the_way", -1),
            Some(R::Spent) => ("spent", -1),
            Some(R::NotShakenNorDestroyed) => ("not_shaken", -1),
        };
        let mut d = VarDictionary::new();
        d.set("reason", &GString::from(reason));
        d.set("hero", hero);
        d
    }

    /// D7 (D4) — the lines a returning Reinforcement copy DROPS (`deployment::reinforcement_copy_drop`): the INDICES into
    /// `own` (the ORIGINAL's rule lines, a String or a `{name}` Dictionary each) whose exact name is the rule. "This rule
    /// doesn't apply to the new copy of the unit": the table removes those entries and keeps every other one as it was.
    #[func]
    fn reinforcement_copy_drop(&self, own: VarArray) -> PackedInt64Array {
        nml_core::deployment::reinforcement_copy_drop(&rule_names(&own)).into_iter().map(|i| i as i64).collect()
    }

    /// D7-R12/R10 — the Reinforcement landing zone of the unit `profile` (the table's profile dictionary of the ORIGINAL,
    /// never the rule-stripped copy) removed in `round` (`deployment::reinforcement_zone`): `{"edge_m"` (the band from any
    /// table edge, 0 = not a carrier), `"ring_m"` (kept from every enemy base), `"arrival_round"}`. This only converts.
    #[func]
    fn reinforcement_zone(&mut self, profile: VarDictionary, round: i64, rules_epoch: i64) -> VarDictionary {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let epoch = u32::try_from(rules_epoch).unwrap_or(0);
        let stat = UnitStatic::build_for(reg, &crate::plain::profile_of(&profile), epoch);
        let z = nml_core::deployment::reinforcement_zone(&stat, round, epoch);
        let mut d = VarDictionary::new();
        d.set("edge_m", z.edge_m);
        d.set("ring_m", z.ring_m);
        d.set("arrival_round", z.arrival_round);
        d
    }

    /// D7-R12 — the Reinforcement blocker circles (`deployment::reinforcement_blockers`): `models` = one row per
    /// standing model `[player, x, z, base_radius_m, reserve, embarked]` (world XZ metres), `own_player` = the
    /// returning copy's owner (-1 = no original unit: plain bases), `enemy_ring_m` = the reinforcement enemy ring
    /// (`reinforcement_zone`'s `ring_m`). Answers one `{"pos": Vector2, "radius"}` circle per blocking model: every
    /// live, non-reserve, non-embarked model blocks with its own base radius, an ENEMY model's circle grows by the
    /// ring. This only converts.
    #[func]
    fn reinforcement_blockers(&self, models: VarArray, own_player: i64, enemy_ring_m: f64) -> VarArray {
        let facts: Vec<nml_core::deployment::ReinforcementBlocker> = models.iter_shared().filter_map(|v| {
            let a = v.try_to::<VarArray>().ok()?;
            if a.len() < 6 {
                return None;
            }
            Some(nml_core::deployment::ReinforcementBlocker {
                player: plain::int(&a.at(0)),
                pos: (plain::num(&a.at(1)), plain::num(&a.at(2))),
                base_radius_m: plain::num(&a.at(3)),
                reserve: plain::flag(&a.at(4)),
                embarked: plain::flag(&a.at(5)),
            })
        }).collect();
        let circles = nml_core::deployment::reinforcement_blockers(&facts, own_player, enemy_ring_m);
        let mut out = VarArray::new();
        for c in circles {
            let mut d = VarDictionary::new();
            d.set("pos", Vector2::new(c.pos.0 as f32, c.pos.1 as f32));
            d.set("radius", c.radius);
            out.push(&d.to_variant());
        }
        out
    }

    /// D7-R8 — whether a Reinforcement copy with `placed` of its `size` models placed arrives (`"arrive"`) or is lost
    /// (`"lost"`; `deployment::reinforcement_place_outcome`, the whole copy or nothing).
    #[func]
    fn reinforcement_place_outcome(&self, placed: i64, size: i64) -> GString {
        use nml_core::deployment::ReinforcementPlace as P;
        match nml_core::deployment::reinforcement_place_outcome(placed.max(0) as usize, size.max(0) as usize) {
            P::Arrive => GString::from("arrive"),
            P::Lost => GString::from("lost"),
        }
    }

    /// One picking aura at battle start. Read the current grant only for its recipients.
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn battle_aura_picks(
        &self, bearer: GString, aura: GString, chosen: PackedStringArray, player: i64,
        at: Vector2, others: VarArray, has: Callable,
    ) -> VarDictionary {
        let others: Vec<(String, i64, bool, [f64; 2])> = others.iter_shared().filter_map(|v| {
            let o = v.try_to::<VarArray>().ok()?;
            let c = o.get(3)?.try_to::<Vector2>().ok()?;
            Some((o.get(0)?.to_string(), o.get(1)?.try_to::<i64>().ok()?, o.get(2)?.try_to::<bool>().ok()?, [f64::from(c.x), f64::from(c.y)]))
        }).collect();
        let plan = nml_core::unit::battle_aura_picks(
            &bearer.to_string(), &aura.to_string(), chosen.as_slice().iter().map(GString::to_string).collect(),
            player, [f64::from(at.x), f64::from(at.y)], &others,
            |key, grant| plain::flag(&has.call(&[key.to_variant(), grant.to_variant()])),
        );
        let ids = |keys: &[String]| keys.iter().map(|k| k.as_str().to_variant()).collect::<VarArray>();
        let mut out = VarDictionary::new();
        out.set("picks", &ids(&plan.picks));
        out.set("grant", plan.grant.as_str());
        out.set("add", &ids(&plan.add));
        out.set("log", &ids(&plan.log));
        out
    }

    /// Ordered [aura, picks, [[alive count, printed rules], ...]] per picking source.
    #[func]
    fn live_aura_rules(&self, target: GString, granted: Variant, rules: Variant, sources: VarArray) -> VarDictionary {
        let names = |v: &Variant| plain::any_array(v).iter_shared().map(|r| plain::text(&r)).collect::<Vec<_>>();
        let rows = sources.iter_shared().filter_map(|v| {
            let row = v.try_to::<VarArray>().ok()?;
            let members = plain::any_array(&row.get(2)?).iter_shared().filter_map(|value| {
                let pair = value.try_to::<VarArray>().ok()?;
                Some((plain::int(&pair.get(0)?) > 0, names(&pair.get(1)?)))
            }).collect();
            Some(nml_core::unit::AuraSource { aura: plain::text(&row.get(0)?), picks: names(&row.get(1)?), members })
        });
        let (lost, keep) = nml_core::unit::live_aura_rules(&target.to_string(), &names(&granted), &names(&rules), rows);
        let mut out = VarDictionary::new();
        if !lost.is_empty() {
            let all = plain::any_array(&rules);
            out.set("lost", &lost.iter().map(|s| s.as_str().to_variant()).collect::<VarArray>());
            out.set("rules", &keep.into_iter().filter_map(|i| all.get(i)).collect::<VarArray>());
        }
        out
    }

    /// [[key, printed name, off the table], ...] and [[alive count, printed rules], ...] of one picking source: from 194
    /// the picks that keep a fallen aura's grant and their battle-log lines (`unit::fallen_aura_keeps`), {} while a living
    /// member carries the aura and below 194.
    #[func]
    fn fallen_aura_keeps(&self, rules_epoch: i64, aura: GString, picks: VarArray, members: VarArray) -> VarDictionary {
        let names = |v: &Variant| plain::any_array(v).iter_shared().map(|r| plain::text(&r)).collect::<Vec<_>>();
        let members = members.iter_shared().filter_map(|value| {
            let pair = value.try_to::<VarArray>().ok()?;
            Some((plain::int(&pair.get(0)?) > 0, names(&pair.get(1)?)))
        }).collect();
        let rows: Vec<_> = picks.iter_shared().filter_map(|v| {
            let row = v.try_to::<VarArray>().ok()?;
            Some((plain::text(&row.get(0)?), plain::text(&row.get(1)?), plain::flag(&row.get(2)?)))
        }).collect();
        let source = nml_core::unit::AuraSource { aura: aura.to_string(), picks: rows.iter().map(|r| r.0.clone()).collect(), members };
        let mut out = VarDictionary::new();
        if let Some((keep, lines)) = nml_core::unit::fallen_aura_keeps(u32::try_from(rules_epoch).unwrap_or(0), &source, &rows) {
            out.set("keep", &keep.iter().map(|s| s.as_str().to_variant()).collect::<VarArray>());
            out.set("lines", &lines.iter().map(|s| s.as_str().to_variant()).collect::<VarArray>());
        }
        out
    }

    /// One ordered registry pass. The table pairs each base name with its lookup, including misses.
    /// An absent terrain sample must not overwrite an earlier placement trace.
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn registry_move_bands(
        &self, names: PackedStringArray, printed: VarDictionary, entries: Array<VarDictionary>,
        teleport_activation: i64, activation_serial: i64, rules_epoch: i64,
        spell_advance: i64, spell_rush: i64,
        terrain: VarDictionary, prior: godot::builtin::AnyArray,
    ) -> VarDictionary {
        let list = |key: &str| printed.get(key)?.try_to::<PackedStringArray>().ok();
        let (Some(delta), Some(consumed), Some(applied)) = (
            printed.get("delta").and_then(|v| v.try_to::<Vector3i>().ok()), list("consumed"), list("applied"),
        ) else { return VarDictionary::new() };
        if names.len() != entries.len() { return VarDictionary::new(); }
        let unpack = |arr: PackedStringArray| arr.as_slice().iter().map(GString::to_string).collect();
        let pass = nml_core::activation::PrintedMovement {
            delta: [delta.x, delta.y, delta.z], consumed: unpack(consumed), applied: unpack(applied),
        };
        let rows = names.as_slice().iter().zip(entries.iter_shared()).map(|(name, entry)| {
            (name.to_string(), registry_entry(&entry))
        });
        let grounded = |within| {
            let sample = terrain.get("terrain_at")?.try_to::<Callable>().ok()?;
            let points = terrain.get("rows")?.try_to::<PackedFloat64Array>().ok()?;
            if !sample.is_valid() || points.is_empty() { return None; }
            Some(self.grounded_in_terrain(points, plain::num(&terrain.get("fallback")?), within, rules_epoch, sample))
        };
        let result = nml_core::activation::registry_move_bands(pass, rows, teleport_activation, activation_serial,
            u32::try_from(rules_epoch).unwrap_or(0), [spell_advance, spell_rush], grounded);
        let applied = result.applied.iter().map(GString::from)
            .filter(|name| !prior.contains(&name.to_variant())).collect::<PackedStringArray>();
        vdict! { "bands" => &PackedInt64Array::from(&result.bands[..]), "applied" => &applied,
            "band_trace" => &GString::from(result.band_trace.as_str()) }
    }

    /// One raw movement entry. The table stores Charge as an offset from Rush.
    /// Permanent movement band eligibility and Aura-alias deduplication key (`unit::permanent_move_band_key`):
    /// returns the dedup key (`base_name` with trailing `" Aura"` stripped) when `entry` carries an accepted
    /// permanent movement primitive and `uses_per_game <= 0` and the key is not already in `applied_keys`, or
    /// `null` otherwise. Callers record consumed keys only at the original consumption point.
    #[func]
    fn permanent_move_band_key(
        &self, base_name: GString, entry: VarDictionary, applied_keys: PackedStringArray,
    ) -> Variant {
        let parsed = registry_entry(&entry);
        let applied: Vec<String> = applied_keys.as_slice().iter().map(|s| s.to_string()).collect();
        nml_core::unit::permanent_move_band_key(&base_name.to_string(), &parsed, &applied)
            .map_or_else(Variant::nil, |k| GString::from(k.as_str()).to_variant())
    }

    #[func]
    #[allow(clippy::too_many_arguments)]
    fn movement_entry(&self, advance: i64, rush: i64, charge: i64, has_charge: bool, charge_only: bool,
        in_terrain: bool, advance_done: bool, rush_done: bool) -> VarDictionary {
        let entry = nml_core::unit::movement_entry(advance, rush, has_charge.then_some(charge), charge_only,
            in_terrain, advance_done, rush_done);
        let mut out = VarDictionary::new();
        out.set("advance", entry.advance);
        out.set("rush", entry.rush);
        out.set("charge", entry.charge);
        out.set("charge_extra", entry.charge_extra());
        out.set("widened", entry.widened);
        out
    }

    /// How many D3 a Bounding-family placement rolls (`nml_core::unit::bounding_dice_count`): the rule entry's
    /// `dice_count`, else the head of an "NdM" `place_die` ("2d3" -> 2), else one. `params_json` is the registry entry's
    /// `params` as JSON (malformed = no params = one die).
    #[func]
    fn bounding_dice(&self, params_json: GString) -> i64 {
        let params: serde_json::Value = serde_json::from_str(&params_json.to_string()).unwrap_or_default();
        nml_core::unit::bounding_dice_count(&nml_core::rules::Entry { primitive: None, params, since_epoch: None, next: None })
    }

    /// The Bounding family's activation roll for the unit `profile` (the table's profile dictionary; army books 3.6
    /// Bounding "may move ... by up to D3+1\"", Wolfborn / Rapid Blink / Wave-Step D3, their Enhanced forms 2D3): the
    /// carried member (`unit::bounding_place_pick`), then one D3 per die on the caller's RandomNumberGenerator stream
    /// (`state` = its `rng.state`, `unit::bounding_roll`), the maps read at `rules_epoch`. `{"rule", "dice", "plus",
    /// "faces", "inches", "state"}`; the caller writes `state` back, so every later draw stays where its own dice would
    /// have left it. `{}` without one.
    fn roll_place_spec(&mut self, profile: VarDictionary, rules_epoch: i64, state: i64, dash: bool) -> VarDictionary {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let epoch = rules_epoch.max(0) as u32;
        reg.set_rules_epoch(epoch);
        let mut d = VarDictionary::new();
        let prof = crate::plain::profile_of(&profile);
        let Some(spec) = (if dash { nml_core::unit::dash_place_pick(reg, &prof, epoch) } else { nml_core::unit::bounding_place_pick_at(reg, &prof, epoch) }) else { return d };
        let mut rng = nml_core::rng::GodotRng { state: state as u64, inc: (nml_core::rng::PCG_DEFAULT_INC_64 << 1) | 1 };
        let faces = nml_core::unit::bounding_roll(&spec, &mut rng);
        // The flat inches are whole (the table always read them through `int()`).
        let plus = spec.plus as i64;
        d.set("rule", &GString::from(&spec.name));
        d.set("dice", spec.dice);
        d.set("plus", plus);
        d.set("inches", (plus + faces.iter().sum::<i64>()) as f64);
        d.set("faces", &faces.iter().copied().collect::<PackedInt64Array>());
        d.set("state", rng.state_i64());
        d
    }

    #[func] fn bounding_roll(&mut self, profile: VarDictionary, rules_epoch: i64, state: i64) -> VarDictionary { self.roll_place_spec(profile, rules_epoch, state, false) }

    /// End-of-activation Dash roll (`unit::dash_place_pick` + `unit::bounding_roll`, `EPOCH_198_GRANT_SCOPE` 198).
    /// Returns `{}` when `shaken` or Immobile (`unit::is_unmovable`), matching `sim::tray_dash`.
    #[func] fn dash_roll(&mut self, profile: VarDictionary, rules_epoch: i64, state: i64, shaken: bool) -> VarDictionary {
        if shaken { VarDictionary::new() } else { self.roll_place_spec(profile, rules_epoch, state, true) }
    }

    /// The Bounding family member the unit `profile` moves by on activation, with no roll (`unit::bounding_place_pick_at`, the
    /// pick `bounding_roll` rolls for), the maps read at `rules_epoch`: `{"rule", "dice", "plus"}`, `{}` without one. The
    /// table's worst-case reach (3" per die plus the flat: the human's rings and strict cap, the capture's advance bonus).
    #[func]
    fn bounding_place(&mut self, profile: VarDictionary, rules_epoch: i64) -> VarDictionary {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let epoch = rules_epoch.max(0) as u32;
        reg.set_rules_epoch(epoch);
        let mut d = VarDictionary::new();
        let Some(spec) = nml_core::unit::bounding_place_pick_at(reg, &crate::plain::profile_of(&profile), epoch) else { return d };
        // The flat inches are whole (the table always read them through `int()`).
        d.set("rule", &GString::from(&spec.name));
        d.set("dice", spec.dice);
        d.set("plus", spec.plus as i64);
        d
    }

    /// Indirect only. The table supplies the final declaration and its legacy movement read.
    #[func]
    fn indirect_hold(&self, declared: i64, effective_held: bool, rules_epoch: i64) -> bool {
        nml_core::unit::indirect_hold(declared, rules_epoch as u32).unwrap_or(effective_held)
    }

    #[func]
    fn indirect_uses_declaration(&self, rules_epoch: i64) -> bool {
        nml_core::acts::rule_on(rules_epoch as u32, nml_core::acts::EPOCH_157_INDIRECT_DECLARED_HOLD)
    }

    /// Solo Hold instruction on the ordered OPRWeapon objects, before any planner replacement.
    #[func]
    fn solo_hold_instruction(&self, weapons: Variant, reach_in: i64, distance_in: f64, indirect_enabled: bool,
        action: i64, shoot: bool) -> VarDictionary {
        let rows: Vec<_> = plain::any_array(&weapons).iter_shared()
            .filter(|w| w.get_type() == VariantType::OBJECT).map(|w| weapon_of(&w).0).collect();
        let g = nml_core::unit::solo_hold_instruction(&rows, reach_in, distance_in, indirect_enabled, action, shoot);
        let mut d = VarDictionary::new();
        d.set("action", g.action);
        d.set("shoot", g.shoot);
        d.set("rule", &GString::from(&g.rule));
        d
    }

    /// The hold-only (Immobile; Artillery before rules 3.6) and Cumbersome limits on the AI's picked `action` for the
    /// unit `profile` at `rules_epoch` (`unit::action_gate`): `{"action", "shoot", "rule"}`, `rule` "" when nothing cut
    /// it. `can_shoot`: a target is in range; `with_hold`: the hold-only limit is asked too; `shaken`: an Aircraft's
    /// mandatory Advance keeps no shot.
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn action_gate(&mut self, profile: VarDictionary, rules_epoch: i64, action: i64, shoot: bool, can_shoot: bool,
        with_hold: bool, shaken: bool) -> VarDictionary {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let epoch = rules_epoch.max(0) as u32;
        reg.set_rules_epoch(epoch);
        let g = nml_core::unit::action_gate(reg, &crate::plain::profile_of(&profile), epoch, action, shoot, can_shoot, with_hold,
            shaken);
        let mut d = VarDictionary::new();
        d.set("action", g.action);
        d.set("shoot", g.shoot);
        d.set("rule", &GString::from(&g.rule));
        d
    }

    /// The coherency chain (inches) of `system`'s rules book at `rules_epoch` (`nml_core::rules::Book::chain_in_at`): what the
    /// table's coherency check and visualiser draw, so they never hold a twin of the book.
    #[func]
    fn book_chain_in(&self, system: GString, rules_epoch: i64) -> f64 {
        nml_core::rules::book(&system.to_string()).chain_in_at(u32::try_from(rules_epoch).unwrap_or(0))
    }

    /// The epoch's vertical strike reach in inches (`combat::melee_reach_in`.1) and whether two world heights (metres)
    /// are within it (`combat::within_melee_height_at`): GF/AoF Advanced Rules v3.5.1 p.9 Who Can Strike, 3" up from
    /// `EPOCH_73_V36`, 4" before. The table's vertical strike test and the height-blocked refusal's "reaches N" read
    /// this (`CoreActivation.melee_vertical_reach`); it decides nothing. Answers `[reach_in, 1.0 when within else 0.0]`.
    #[func]
    fn melee_vertical_reach(&self, y_a: f64, y_b: f64, rules_epoch: i64) -> PackedFloat64Array {
        let epoch = u32::try_from(rules_epoch).unwrap_or(0);
        let reach_in = nml_core::combat::melee_reach_in(epoch).1;
        let within = nml_core::combat::within_melee_height_at(y_a, y_b, epoch);
        PackedFloat64Array::from(&[reach_in, if within { 1.0 } else { 0.0 }][..])
    }

    /// The turn a base standing at `rotation.y` = `yaw` is measured at (`geom::base_turn`): the table's own measuring and
    /// drawing of an oval base (`SeparationChecker.turn_sign`) read it, so both sides turn a base the same way.
    #[func]
    fn base_turn(&self, yaw: f64, rules_epoch: i64) -> f64 {
        f64::from(epoch_turn(yaw, rules_epoch))
    }

    /// The nearest base-edge gap between two units (`nml_core::combat::contact_gap_in`, GF/AoF Advanced Rulebook v3.6.0
    /// p.5 closest model to closest model, base to base; p.9 the vertical strike reach). `a` / `b`: each unit's living
    /// models with its joined heroes' as 8-number rows `[x, y, z, oval (0 / 1), radius, semi_x, semi_z, yaw]` (world
    /// metres and radians, `SeparationChecker.shape_for_model`). `in_reach`: only the pairs within the epoch's vertical
    /// reach (`combat::melee_reach_in`) count. Answers `[gap_in (INF = no pair), height_in of that pair]`.
    #[func]
    fn melee_gap(&self, a: PackedFloat64Array, b: PackedFloat64Array, in_reach: bool, rules_epoch: i64) -> PackedFloat64Array {
        use nml_core::combat::{contact_gap_in, melee_reach_in};
        let vertical = in_reach.then(|| melee_reach_in(u32::try_from(rules_epoch).unwrap_or(0)).1);
        let (gap, height) = contact_gap_in(&contact_bases(&a, rules_epoch), &contact_bases(&b, rules_epoch), vertical);
        PackedFloat64Array::from(&[gap, height][..])
    }

    /// The nearest base pair of two units, flat (`nml_core::combat::nearest_contact_pair`, GF/AoF Core Rules v3.6.1 p.1
    /// Melee: a charge closes it). Rows as [`Self::melee_gap`]. Answers `[gap_in, i, j]`: the edge-to-edge gap and the row
    /// index of each base of the pair; `[INF, -1, -1]` when either side has no row.
    #[func]
    fn nearest_contact_pair(&self, a: PackedFloat64Array, b: PackedFloat64Array, rules_epoch: i64) -> PackedFloat64Array {
        let (gap, i, j) = nml_core::combat::nearest_contact_pair(&contact_bases(&a, rules_epoch), &contact_bases(&b, rules_epoch), None)
            .map_or((f64::INFINITY, -1.0, -1.0), |(g, i, j)| (g, i as f64, j as f64));
        PackedFloat64Array::from(&[gap, i, j][..])
    }

    /// Who Can Strike (`nml_core::combat::striking_bases`, GF/AoF Core Rules v3.6.1 p.1 Melee): how many `striker` bases
    /// lie within the epoch's strike reach (across and up) of any `enemy` base, edge to edge. Rows as [`Self::melee_gap`];
    /// no enemy row: every striker row counts. The table's strike count and the AI's "can it strike" read this.
    #[func]
    fn melee_strikers(&self, striker: PackedFloat64Array, enemy: PackedFloat64Array, rules_epoch: i64) -> i64 {
        nml_core::combat::striking_bases(&contact_bases(&striker, rules_epoch), &contact_bases(&enemy, rules_epoch),
            u32::try_from(rules_epoch).unwrap_or(0))
    }

    /// Who Can Strike in centre space (`nml_core::combat::striking_models`): the striker positions within the epoch's
    /// reach plus the 1" base-contact allowance of any enemy position. Each side is `[x, y, z]` triplets in world metres;
    /// an empty side keeps every striker. The table's fallback for models without base shapes reads this.
    #[func]
    fn melee_strikers_centre(&self, striker: PackedFloat64Array, enemy: PackedFloat64Array, rules_epoch: i64) -> i64 {
        let xyz = |p: &PackedFloat64Array| p.as_slice().as_chunks::<3>().0.to_vec();
        nml_core::combat::striking_models(&xyz(&striker), &xyz(&enemy), u32::try_from(rules_epoch).unwrap_or(0))
    }

    /// Pre-charge / nearest-model distance (`nml_core::combat::charge_from_distance_in`): returns `centre_in` below
    /// `EPOCH_73_V36` or when no live base pair exists (`INF`), else the flat nearest base-edge gap across `a` and `b`.
    #[func]
    fn charge_from_in(&self, a: PackedFloat64Array, b: PackedFloat64Array, centre_in: f64, rules_epoch: i64) -> f64 {
        nml_core::combat::charge_from_distance_in(&contact_bases(&a, rules_epoch), &contact_bases(&b, rules_epoch), centre_in, u32::try_from(rules_epoch).unwrap_or(0))
    }

    /// Roster indices in target order. Sight may re-enter this core, so do not borrow it across the call.
    #[func(gd_self)]
    fn table_spell_targets(_this: Gd<Self>, rows: VarArray, request: VarDictionary, sight: Callable) -> PackedInt64Array {
        use nml_core::sim::{SpellUnit, TableCast, spell_targets_by};
        let units: Vec<_> = rows.iter_shared().map(|row| {
            let d = row.try_to::<VarDictionary>().unwrap_or_default();
            let bases = d.get("bases").and_then(|v| v.try_to::<PackedFloat64Array>().ok()).unwrap_or_default();
            SpellUnit {
                side: plain::int(&d.get("side").unwrap_or_default()),
                alive: plain::flag(&d.get("alive").unwrap_or_default()),
                reserve: plain::flag(&d.get("reserve").unwrap_or_default()),
                attached: plain::flag(&d.get("attached").unwrap_or_default()),
                conduit_in: d.get("conduit_in").map(|v| plain::num(&v)),
                bases: contact_bases(&bases, plain::int(&request.get("epoch").unwrap_or_default())),
                origin: d.get("origin").and_then(|v| v.try_to::<PackedFloat64Array>().ok())
                    .map(|b| contact_bases(&b, plain::int(&request.get("epoch").unwrap_or_default()))),
                unit: plain::int(&d.get("of").unwrap_or_default()),
                shaken: plain::flag(&d.get("shaken").unwrap_or_default()),
                conduit_needs_steady: d.get("steady").map(|v| plain::flag(&v)).unwrap_or(true),
            }
        }).collect();
        let cast = TableCast {
            caster: request.get("caster").and_then(|v| usize::try_from(plain::int(&v)).ok()).unwrap_or(usize::MAX),
            own: plain::int(&request.get("own").unwrap_or_default()),
            other: plain::int(&request.get("other").unwrap_or_default()),
            friendly: plain::flag(&request.get("friendly").unwrap_or_default()),
            range_in: plain::num(&request.get("range_in").unwrap_or_default()),
            needs_los: plain::flag(&request.get("needs_los").unwrap_or_default()),
            epoch: plain::int(&request.get("epoch").unwrap_or_default()).max(0) as u32,
        };
        let pair = request.get("pair").and_then(|v| v.try_to::<Callable>().ok());
        let gap = |o: usize, t: usize, link: bool| {
            let reach = if link { units[o].conduit_in? } else { cast.range_in };
            pair.as_ref()?.call(&[(o as i64).to_variant(), (t as i64).to_variant(),
                link.to_variant(), reach.to_variant()]).try_to::<f64>().ok()
        };
        spell_targets_by(&units, &cast, gap, |o, t| plain::flag(&sight.call(&[(o as i64).to_variant(), (t as i64).to_variant()])))
            .into_iter().map(|i| i as i64).collect()
    }

    /// The melee target verdict of the table's target gate (`main._solo_validate_target`'s melee leg, through
    /// `CoreActivation.melee_verdict`): the two gap facts [`melee_gap`] measures — the nearest pair within the
    /// epoch's vertical strike reach (`gap_in`, INF when no pair clears it, with its `height_in`) and the flat
    /// pair (`flat_gap_in`, `flat_height_in`) — against the engage distance (`sim::MELEE_ENGAGE_IN`, GF/AoF
    /// Advanced Rules v3.5.1 p.8/p.9: a charge landing within 1" of base edge snaps into contact and fights).
    /// An Aircraft cannot engage in melee from epoch 154. Answers `{"ok", "reason":
    /// "in_range" | "above" | "out_of_range" | "aircraft", "gap_in", "height_in"}` — the pair the reason names; the table
    /// keeps the measuring and the refusal texts only.
    #[func]
    fn melee_engage_verdict(&self, gap_in: f64, height_in: f64, flat_gap_in: f64, flat_height_in: f64,
        aircraft: bool, rules_epoch: i64) -> VarDictionary {
        let (ok, reason, gap, height) = if nml_core::activation::aircraft_passage(aircraft, u32::try_from(rules_epoch).unwrap_or(0)) {
            (false, "aircraft", gap_in, height_in)
        } else {
            nml_core::combat::melee_engage_verdict(gap_in, height_in, flat_gap_in, flat_height_in)
        };
        let mut d = VarDictionary::new();
        d.set("ok", ok);
        d.set("reason", &GString::from(reason));
        d.set("gap_in", gap);
        d.set("height_in", height);
        d
    }

    /// MOR-19b (`unit::ethereal_band_gate`): Ethereal placement gate and exact `band_trace` line at `rules_epoch`.
    #[func]
    fn ethereal_band_gate(
        &self, rule_name: GString, teleport_activation: i64, activation_serial: i64,
        advance_mod: i64, rush_mod: i64, rules_epoch: i64,
    ) -> VarDictionary {
        let v = nml_core::unit::ethereal_band_gate(
            &rule_name.to_string(), teleport_activation, activation_serial, advance_mod, rush_mod,
            u32::try_from(rules_epoch).unwrap_or(0));
        let mut d = VarDictionary::new();
        d.set("apply", v.apply);
        d.set("placed", v.placed);
        d.set("trace", &GString::from(v.trace.as_str()));
        d
    }

    /// Are the current movers required to Regroup? Same base rows and standing heights as unit_coherency, no slack;
    /// the core reads the elevation links from its elevation epoch only (the table plane below it).
    #[func]
    fn regroup_required(&self, query_json: GString, system: GString, rules_epoch: i64, regiment: bool) -> bool {
        let q: serde_json::Value = serde_json::from_str(&query_json.to_string()).unwrap_or_default();
        let bases = coherency_bases(&q, true, rules_epoch);
        nml_core::coherency::regroup_required(&bases, &system.to_string(), u32::try_from(rules_epoch).unwrap_or(0), regiment)
    }

    /// One unit's coherency report (`nml_core::coherency::unit_report`, p.11 chain + p.12 3" across elevation).
    /// `query_json`: `{"bases": [[x_m, z_m, y_m, radius_m, oval_w_mm, oval_d_mm, yaw]...], "max_chain_in", "slack_in",
    /// "rules_epoch"}`, `yaw` = Godot's `rotation.y`, measured as `geom::base_turn` reads it at that epoch;
    /// `radius_m` is the circumscribing radius, `oval_w_mm`/`oval_d_mm` 0 for a round base. Returns `{"valid",
    /// "main_pick": "largest" | "tie_first_model", "isolated": [[i, nearest (-1 = none), gap_in]...], "spread": [] or
    /// [a, b, gap_in, max_in], "links": [[i, j]...] (every linked pair, i < j: the chain the visualiser draws)}`.
    #[func]
    fn unit_coherency(&self, query_json: GString) -> VarDictionary {
        use nml_core::coherency::{linked, unit_report};
        let q: serde_json::Value = serde_json::from_str(&query_json.to_string()).unwrap_or_default();
        let bases = coherency_bases(&q, true, q["rules_epoch"].as_i64().unwrap_or(0));
        let slack = q["slack_in"].as_f64().unwrap_or(0.0);
        let rep = unit_report(&bases, q["max_chain_in"].as_f64().unwrap_or(9.0), slack);
        let mut out = VarDictionary::new();
        out.set("valid", rep.valid);
        out.set("main_pick", &GString::from(rep.main_pick));
        let mut iso = VarArray::new();
        for x in &rep.isolated {
            let mut row = VarArray::new();
            row.push(&(x.i as i64).to_variant());
            row.push(&x.nearest.map_or(-1, |j| j as i64).to_variant());
            row.push(&x.gap_in.to_variant());
            iso.push(&row.to_variant());
        }
        out.set("isolated", &iso);
        let mut spread = VarArray::new();
        if let Some(s) = rep.spread {
            for v in [(s.a as i64).to_variant(), (s.b as i64).to_variant(), s.gap_in.to_variant(), s.max_in.to_variant()] {
                spread.push(&v);
            }
        }
        out.set("spread", &spread);
        let mut links = VarArray::new();
        for i in 0..bases.len() {
            for j in (i + 1)..bases.len() {
                if linked(&bases[i], &bases[j], slack) {
                    links.push(&varray![i as i64, j as i64].to_variant());
                }
            }
        }
        out.set("links", &links);
        out
    }

    /// Living model indices in removal order (`nml_core::casualty::casualty_order_models`, GF/AoF 3.6.1 pp.1-2).
    #[func]
    fn casualty_order(&self, models: VarArray, rules_epoch: i64) -> PackedInt64Array {
        let ep = u32::try_from(rules_epoch).unwrap_or(0);
        nml_core::casualty::casualty_order_models(&casualty_models_of(&models), ep).into_iter().map(|i| i as i64).collect()
    }

    /// Model index of the attacker's Takedown pick (`nml_core::casualty::attacker_pick_models`, GF/AoF 3.6.1 p.2), or -1.
    #[func]
    fn attacker_pick_model(&self, models: VarArray, rules_epoch: i64) -> i64 {
        let ep = u32::try_from(rules_epoch).unwrap_or(0);
        nml_core::casualty::attacker_pick_models(&casualty_models_of(&models), ep).map_or(-1, |i| i as i64)
    }

    /// The table's casualty order with the survivors' chain kept:
    /// `casualty::chain_order_over` on `{"bases": [[x_m, z_m, y_m, radius_m, oval_w_mm, oval_d_mm, yaw_rad?]...] (the host's group,
    /// joined heroes included), "order": [slot...] (the value order), "forced": [slot...] (wounded Tough bodies),
    /// "rules_epoch" (optional, defaults to unturned), "max_chain_in", "max_picks" (-1 = all)}`; slots index `bases`. Returns the slots in removal order.
    #[func]
    fn casualty_chain_order(&self, query_json: GString) -> PackedInt64Array {
        use nml_core::casualty::{chain_order_over, ChainBase};
        use nml_core::geom::BaseShape;
        let q: serde_json::Value = serde_json::from_str(&query_json.to_string()).unwrap_or_default();
        let num = |v: &serde_json::Value, i: usize| v.get(i).and_then(|x| x.as_f64()).unwrap_or(0.0);
        let slots = |k: &str| -> Vec<usize> { q[k].as_array().map_or(Vec::new(), |a| a.iter().filter_map(|x| x.as_u64()).map(|x| x as usize).collect()) };
        let epoch = q["rules_epoch"].as_i64().unwrap_or(0);
        let turned = nml_core::acts::rule_on(u32::try_from(epoch).unwrap_or(0), nml_core::acts::PENDING_EPOCH_TURNED_OVAL_BASE);
        let bases: Vec<ChainBase> = q["bases"].as_array().cloned().unwrap_or_default().iter().map(|b| {
            let (w, d) = (num(b, 4), num(b, 5));
            let yaw = if turned { epoch_turn(num(b, 6), epoch) } else { 0.0 };
            let shape = if w > 0.0 && d > 0.0 { BaseShape::Oval { w_mm: w, d_mm: d, yaw } } else { BaseShape::Round };
            ChainBase { p: [num(b, 0), num(b, 2), num(b, 1)], shape, r: num(b, 3) }
        }).collect();
        let mut forced = vec![false; bases.len()];
        for s in slots("forced").into_iter().filter(|&s| s < bases.len()) {
            forced[s] = true;
        }
        let order: Vec<usize> = slots("order").into_iter().filter(|&s| s < bases.len()).collect();
        let picks = q["max_picks"].as_i64().filter(|&k| k >= 0).map(|k| k as usize);
        let max_chain = q["max_chain_in"].as_f64().unwrap_or(9.0);
        chain_order_over(&bases, order, &forced, max_chain, picks).into_iter().map(|s| s as i64).collect()
    }

    /// Legal next wound-allocation slots after partial clicks (`sim::wound_alloc_options`) on captured board handle `h`,
    /// reusing `hero_blocked_by_host` and `wounded_tough_lead`. `rules_epoch < 0` uses the header epoch; fails closed. `deadly` = the
    /// question's own list (`need_choice`), the first picks place it.
    #[func]
    fn wound_alloc_options(&mut self, h: i64, unit: GString, picks: PackedInt64Array, rules_epoch: i64, deadly: PackedInt64Array) -> VarDictionary {
        let Some(slot_idx) = self.index(h) else { return VarDictionary::new(); };
        let epoch = if rules_epoch < 0 { Ok(self.seams_for_step().rules_epoch) } else {
            u32::try_from(rules_epoch).map_err(|_| format!("invalid wound_alloc_options rules_epoch: {rules_epoch}"))
        };
        let unit_key = unit.to_string();
        let picks_res: Result<Vec<usize>, String> = picks.as_slice().iter()
            .map(|&p| usize::try_from(p).map_err(|_| format!("negative wound_alloc_options pick: {p}"))).collect();
        let state = self.slab[slot_idx].as_ref().map(|s| s.cap.state.clone());
        self.deploy_call("wound_alloc_options", || {
            let (ep, picks_u, st) = (epoch?, picks_res?, state.ok_or_else(|| format!("handle {h} is not live"))?);
            let &ti = st.roster.index.get(&unit_key).ok_or_else(|| format!("unknown unit \"{unit_key}\" in handle {h}"))?;
            let out = nml_core::sim::wound_alloc_options(&st, ti, &picks_u, deadly.as_slice(), ep);
            let idx = |v: &[usize]| -> PackedInt64Array { v.iter().map(|&x| x as i64).collect() };
            let mut d = VarDictionary::new();
            d.set("ok", true);
            d.set("legal", &idx(&out.legal));
            d.set("hero_blocked", &idx(&out.hero_blocked));
            d.set("kills", &idx(&out.kills));
            d.set("remaining", &out.remaining.iter().copied().collect::<PackedInt64Array>());
            d.set("total_remaining", out.total_remaining);
            d.set("tough_lead", out.tough_lead.map_or(-1i64, |i| i as i64));
            d.set("tough_blocked", &idx(&out.tough_blocked));
            d.set("deals", out.deals);
            Ok(d)
        })
    }

    /// A mission's distance gates for a unit a player placed (`deployment::gate_break`). `query_json`: `{"unit": [base...],
    /// "enemies": [base...], "friends": [base...], "markers": [[x_m, z_m]...], "gates": {"min_from_enemy_in",
    /// "min_from_marker_in", "max_from_friend_in"}}`, a base `[x_m, z_m, radius_m]`. Returns `{"kind": "" | "enemy" |
    /// "marker" | "friend", "limit_in"}`.
    #[func]
    fn deploy_gate_break(&self, query_json: GString) -> VarDictionary {
        use nml_core::deployment::{GateBreak, Occupied};
        let q: serde_json::Value = serde_json::from_str(&query_json.to_string()).unwrap_or_default();
        let num = |v: &serde_json::Value, i: usize| v.get(i).and_then(|x| x.as_f64()).unwrap_or(0.0);
        let list = |k: &str| q[k].as_array().cloned().unwrap_or_default();
        let bases = |k: &str| -> Vec<Occupied> {
            list(k).iter().map(|b| Occupied { pos: (num(b, 0), num(b, 1)), radius: num(b, 2) }).collect()
        };
        let markers: Vec<(f64, f64)> = list("markers").iter().map(|p| (num(p, 0), num(p, 1))).collect();
        let gate = |k: &str| q["gates"][k].as_f64().unwrap_or(0.0);
        let found = nml_core::deployment::gate_break(&bases("unit"), gate("min_from_enemy_in"), gate("min_from_marker_in"),
            gate("max_from_friend_in"), &bases("enemies"), &markers, &bases("friends"));
        let (kind, limit_in) = match found {
            None => ("", 0.0),
            Some(GateBreak::FromEnemy(v)) => ("enemy", v),
            Some(GateBreak::FromMarker(v)) => ("marker", v),
            Some(GateBreak::FromFriend(v)) => ("friend", v),
        };
        let mut d = VarDictionary::new();
        d.set("kind", kind);
        d.set("limit_in", limit_in);
        d
    }

    /// The core's reserve arrival layout at `spot` (`deployment::place_arrived_models` on the footprint `arrive_one` checks,
    /// `deploy_footprint_offsets(n, base_r, false)`), in metres: the table's parity test lands the same unit beside it.
    #[func]
    fn arrival_layout(&self, spot: Vector2, n: i64, base_r: f64, rules_epoch: i64) -> PackedVector2Array {
        let n = usize::try_from(n).unwrap_or(0);
        let fp = nml_core::deployment::deploy_footprint_offsets(n, base_r, false);
        nml_core::deployment::place_arrived_models((f64::from(spot.x), f64::from(spot.y)), n, &fp, u32::try_from(rules_epoch).unwrap_or(0))
            .iter()
            .map(|m| Vector2::new(m.0 as f32, m.1 as f32))
            .collect()
    }

    /// Where a unit's `n` models (its own and its joined heroes') stand when it is put down at `spot`
    /// (`deployment::place_loose_models`), in metres: `leg` "deploy" / "arrival" = on the footprint the deploy placer /
    /// the reserve arrival checked (from `EPOCH_113_ZONE_LAYOUT` / `EPOCH_114_ARRIVAL_LAYOUT`), anything else = the fixed
    /// grid; `system` the unit's game_system (its book chain shrinks the footprint); a `regiment` whose tray is gone takes
    /// the fixed grid. The rule is the core's; this only converts.
    // The table drop's inputs one to one (parity-critical), like `deployment::place_loose_models`.
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn place_models(&self, spot: Vector2, n: i64, base_r: f64, system: GString, regiment: bool, leg: GString, rules_epoch: i64) -> PackedVector2Array {
        use nml_core::deployment::PlaceLeg;
        let leg = match leg.to_string().as_str() {
            "deploy" => PlaceLeg::Deploy,
            "arrival" => PlaceLeg::Arrival,
            _ => PlaceLeg::Fixed,
        };
        let (n, epoch) = (usize::try_from(n).unwrap_or(0), u32::try_from(rules_epoch).unwrap_or(0));
        nml_core::deployment::place_loose_models((f64::from(spot.x), f64::from(spot.y)), n, base_r, &system.to_string(), regiment, leg, epoch)
            .iter()
            .map(|m| Vector2::new(m.0 as f32, m.1 as f32))
            .collect()
    }

    /// Where the `n` models of the heroes joined to a regiment stand when the regiment is put down at `spot`
    /// (`deployment::regiment_hero_models`: one row behind its block), in metres.
    #[func]
    fn regiment_hero_spots(&self, spot: Vector2, n: i64) -> PackedVector2Array {
        nml_core::deployment::regiment_hero_models((f64::from(spot.x), f64::from(spot.y)), usize::try_from(n).unwrap_or(0))
            .iter()
            .map(|m| Vector2::new(m.0 as f32, m.1 as f32))
            .collect()
    }

    /// Each model's slot `[x, z]` in metres in an AoF: Regiments block of `frontage` files, centred on the origin,
    /// front rank toward +z (`regiment::slot_offsets`). `footprints` are each base's `[width, depth]` in metres.
    #[func]
    fn regiment_slot_offsets(&self, footprints: PackedVector2Array, frontage: i64) -> PackedVector2Array {
        let fps: Vec<[f64; 2]> = footprints.as_slice().iter().map(|p| [f64::from(p.x), f64::from(p.y)]).collect();
        let frontage = usize::try_from(frontage).unwrap_or(0);
        nml_core::regiment::slot_offsets(&fps, frontage)
            .iter()
            .map(|o| Vector2::new(o[0] as f32, o[1] as f32))
            .collect()
    }

    /// The slots `[x, z]` in metres in the tray's frame of a regiment's `n` models on `host` bases with its joined heroes'
    /// bases `heroes` (`[width, depth]`, metres) at `frontage`: the models first, then one slot per hero. One answer holds
    /// `slots`, and `depth` in metres of all occupied ranks for these `n` models, a fitting hero's among them. The slots'
    /// origin is the middle of that depth, so the front edge lies `depth / 2` ahead. `n` models are left of `start_models`;
    /// the start decides which hero fits. Empty before the hero front-row epoch.
    #[func]
    fn regiment_block_seats(&self, host: Vector2, n: i64, start_models: i64, heroes: PackedVector2Array, frontage: i64, rules_epoch: i64) -> VarDictionary {
        let heroes: Vec<[f64; 2]> = heroes.as_slice().iter().map(|h| [f64::from(h.x), f64::from(h.y)]).collect();
        let (n, start_models) = (usize::try_from(n).unwrap_or(0), usize::try_from(start_models).unwrap_or(0));
        let (frontage, epoch) = (usize::try_from(frontage).unwrap_or(1), u32::try_from(rules_epoch).unwrap_or(0));
        let mut out = VarDictionary::new();
        if let Some((slots, depth)) = nml_core::deployment::regiment_block_seats([f64::from(host.x), f64::from(host.y)], n, start_models, &heroes, frontage, epoch) {
            out.set("slots", &slots.iter().map(|s| Vector2::new(s[0] as f32, s[1] as f32)).collect::<PackedVector2Array>());
            out.set("depth", depth);
        }
        out
    }

    /// Models per row of a Regiments unit of `start_models` in its book formation (`regiment::book_frontage`: AoF:
    /// Regiments Advanced Rules v3.6.1, Unit Formations: 5 for 5 / 10, 3 for 3 / 6, our reading for the rest). The table
    /// forms with it and refuses a re-rank in rules-automated play; it decides nothing.
    #[func]
    fn regiment_frontage(&self, start_models: i64) -> i64 {
        i64::from(nml_core::regiment::book_frontage(usize::try_from(start_models).unwrap_or(0)))
    }

    /// Ordered passenger positions or an empty result if any model cannot fit.
    /// Blockers are successive x, y, z, radius rows in metres. Heading is in radians.
    #[func]
    fn passenger_exit(&self, origin: Vector3, transport_r: f64, heading: f64, radii: PackedFloat64Array,
        blockers: PackedFloat64Array) -> PackedVector3Array {
        let (rows, rest) = blockers.as_slice().as_chunks::<4>();
        if !rest.is_empty() { return PackedVector3Array::new(); }
        let discs: Vec<_> = rows.iter().map(|b| ([b[0] as f32, b[1] as f32, b[2] as f32], b[3])).collect();
        nml_core::deployment::passenger_exit([origin.x, origin.y, origin.z], transport_r, heading, radii.as_slice(), &discs)
            .into_iter().map(|[x, y, z]| Vector3::new(x, y, z)).collect()
    }

    /// Clearance in metres for the fixed deployment grid, including the largest living base.
    #[func]
    fn deploy_footprint_radius(&self, n: i64, base_r: f64) -> f64 {
        nml_core::deployment::deploy_footprint_radius(usize::try_from(n).unwrap_or(0), base_r)
    }

    /// The checked deployment footprint of `n` models (`deployment::deploy_footprint_for`: base radius `base_r`, the
    /// chain of `system`'s book at `rules_epoch`), offsets in metres from the drop anchor - what the pregame and
    /// arrival dump tools record.
    #[func]
    fn deploy_footprint(&self, n: i64, base_r: f64, system: GString, rules_epoch: i64) -> PackedVector2Array {
        let (n, epoch) = (usize::try_from(n).unwrap_or(0), u32::try_from(rules_epoch).unwrap_or(0));
        nml_core::deployment::deploy_footprint_for(n, base_r, &system.to_string(), epoch)
            .iter()
            .map(|m| Vector2::new(m.0 as f32, m.1 as f32))
            .collect()
    }

    /// The epoch's Scout band and Scout gap in inches (`deployment::scout_band_in` / `scout_gap_in`):
    /// `{"band_in": 9 | 12, "gap_in": 9 | 0}`.
    #[func]
    fn scout_band(&self, rules_epoch: i64) -> VarDictionary {
        let e = u32::try_from(rules_epoch).unwrap_or(0);
        let mut d = VarDictionary::new();
        d.set("band_in", nml_core::deployment::scout_band_in(e));
        d.set("gap_in", nml_core::deployment::scout_gap_in(e));
        d
    }

    /// Why a hand-placed unit breaks deployment (`deployment::deploy_break`, warn and allow). `query_json`:
    /// `{"unit": [base...], "scout": bool, "enemies": [base...] (the enemy's bases), "enemy_facts": [[scout, reserved,
    /// off_table]...] (one row per enemy base; the core keeps the bases the Scout gap counts; absent = all),
    /// "area": "edge" | "edge_x" | "style" | "custom", "board_d_in", "neg_z" (edge), "board_w_in", "neg_x" (edge_x),
    /// "zones" (style: the side's catalogue polygons),
    /// "others": [base...] (every other unit's bases on the table, asked for a regiment's block), "epoch"}`, a base `[x_m,
    /// z_m, radius_m, oval, semi_x_m, semi_z_m, yaw, square]` (`square`: a regiment's base, read from
    /// `PENDING_EPOCH_AOFR_BLOCK_DEPLOY`; absent = no). Returns `{"kind": "" | "scout_gap" | "outside_zone" | "past_edge" |
    /// "too_close", "gap_in", "enemy", "other" (the index in "others"), "far_in", "limit_in"}`.
    #[func]
    fn deploy_break(&self, query_json: GString) -> VarDictionary {
        use nml_core::deployment::{DeployArea, DeployBreak};
        let q: serde_json::Value = serde_json::from_str(&query_json.to_string()).unwrap_or_default();
        let epoch = u32::try_from(q["epoch"].as_i64().unwrap_or(0)).unwrap_or(0);
        // a regiment is judged as one block of square bases from its epoch; below it by its bases' round radius
        let block_on = nml_core::acts::rule_on(epoch, nml_core::acts::PENDING_EPOCH_AOFR_BLOCK_DEPLOY);
        let bases = |k: &str| judged_bases(&q[k], block_on);
        let area = match q["area"].as_str().unwrap_or("") {
            "edge" => DeployArea::Edge { board_d_in: q["board_d_in"].as_f64().unwrap_or(0.0), neg_z: q["neg_z"].as_bool().unwrap_or(false) },
            "edge_x" => DeployArea::EdgeX { board_w_in: q["board_w_in"].as_f64().unwrap_or(0.0), neg_x: q["neg_x"].as_bool().unwrap_or(false) },
            "style" => DeployArea::Style(nml_core::objectives::zones_of_list(&q["zones"])),
            _ => DeployArea::Custom,
        };
        // The Scout gap counts placed enemy units that are not Scouts (`deployment::scout_gap_foes`): `enemy_facts`
        // = one `[scout, reserved, off_table]` row per `enemies` base; without it every base counts.
        let (kept, foes) = counted_foes(&q, block_on);
        let mut d = VarDictionary::new();
        let unit = bases("unit");
        let too_close = || block_neighbour(&q, &unit, block_on);
        let kind = match nml_core::deployment::deploy_break(&unit, q["scout"].as_bool().unwrap_or(false), &foes, &area, epoch).or_else(too_close) {
            None => "",
            Some(DeployBreak::TooClose { gap_in, other }) => {
                d.set("gap_in", gap_in);
                d.set("other", other as i64);
                "too_close"
            }
            Some(DeployBreak::ScoutGap { gap_in, enemy, limit_in }) => {
                d.set("gap_in", gap_in);
                d.set("enemy", kept[enemy] as i64);
                d.set("limit_in", limit_in);
                "scout_gap"
            }
            Some(DeployBreak::OutsideZone) => "outside_zone",
            Some(DeployBreak::PastEdge { far_in, limit_in }) => {
                d.set("far_in", far_in);
                d.set("limit_in", limit_in);
                "past_edge"
            }
        };
        d.set("kind", kind);
        d
    }

    /// Why a player's Vanguard placement breaks its rule (`deployment::vanguard_place_break`). `query_json`: `{"unit":
    /// [base...], "from": [[x_m, z_m]...] (where each of them was deployed), "enemies", "enemy_facts": [[vanguard, reserved,
    /// off_table]...], "others", "reach_in", "epoch", "moves"?: [bool per model of "unit"]}`, bases as in `deploy_break`. Returns `{"kind": "" | "too_far" |
    /// "fixed" | "enemy_gap" | "too_close", "model", "far_in", "gap_in", "enemy", "other", "limit_in"}`.
    #[func]
    fn vanguard_place_break(&self, query_json: GString) -> VarDictionary {
        use nml_core::deployment::{DeployBreak, VanguardBreak};
        let q: serde_json::Value = serde_json::from_str(&query_json.to_string()).unwrap_or_default();
        let epoch = u32::try_from(q["epoch"].as_i64().unwrap_or(0)).unwrap_or(0);
        let block_on = nml_core::acts::rule_on(epoch, nml_core::acts::PENDING_EPOCH_AOFR_BLOCK_DEPLOY);
        let from: Vec<(f64, f64)> = q["from"].as_array().map(|a| a.as_slice()).unwrap_or(&[]).iter()
            .map(|p| (p[0].as_f64().unwrap_or(f64::NAN), p[1].as_f64().unwrap_or(f64::NAN))).collect();
        let (kept, foes) = counted_foes(&q, block_on);
        let mut d = VarDictionary::new();
        let unit = judged_bases(&q["unit"], block_on);
        let may: Vec<bool> = q["moves"].as_array().map(|a| a.iter().map(|v| v.as_bool().unwrap_or(true)).collect()).unwrap_or_default();
        let kind = match nml_core::deployment::vanguard_place_break_by(&unit, &from, &may, &foes, q["reach_in"].as_f64().unwrap_or(0.0), epoch) {
            None => match block_neighbour(&q, &unit, block_on) {
                Some(DeployBreak::TooClose { gap_in, other }) => {
                    d.set("gap_in", gap_in);
                    d.set("other", other as i64);
                    "too_close"
                }
                _ => "",
            },
            Some(VanguardBreak::Fixed { model }) => {
                d.set("model", model as i64);
                "fixed"
            }
            Some(VanguardBreak::TooFar { far_in, limit_in }) => {
                d.set("far_in", far_in);
                d.set("limit_in", limit_in);
                "too_far"
            }
            Some(VanguardBreak::EnemyGap { gap_in, enemy, limit_in }) => {
                d.set("gap_in", gap_in);
                d.set("enemy", kept[enemy] as i64);
                d.set("limit_in", limit_in);
                "enemy_gap"
            }
        };
        d.set("kind", kind);
        d
    }

    /// Why a hand-placed unit breaks the deployment order (`deployment::deploy_order_break`, warn and allow).
    /// `query_json`: `{"scout": bool, "waiting_non_scouts", "slot", "first_slot", "mine", "theirs", "other_waiting": bool}`.
    /// Returns `{"kind": "" | "scout_early" | "out_of_turn", "waiting", "mine", "theirs"}`.
    #[func]
    fn deploy_order_break(&self, query_json: GString) -> VarDictionary {
        use nml_core::deployment::OrderBreak;
        let q: serde_json::Value = serde_json::from_str(&query_json.to_string()).unwrap_or_default();
        let n = |k: &str| u32::try_from(q[k].as_i64().unwrap_or(0)).unwrap_or(0);
        let b = |k: &str| q[k].as_bool().unwrap_or(false);
        let slot = u8::try_from(n("slot")).unwrap_or(0);
        let first = u8::try_from(n("first_slot")).unwrap_or(0);
        let mut d = VarDictionary::new();
        let kind = match nml_core::deployment::deploy_order_break(b("scout"), n("waiting_non_scouts"), slot, first, n("mine"), n("theirs"), b("other_waiting")) {
            None => "",
            Some(OrderBreak::ScoutEarly { waiting }) => {
                d.set("waiting", i64::from(waiting));
                "scout_early"
            }
            Some(OrderBreak::OutOfTurn { mine, theirs }) => {
                d.set("mine", i64::from(mine));
                d.set("theirs", i64::from(theirs));
                "out_of_turn"
            }
        };
        d.set("kind", kind);
        d
    }

    /// The rulebook objective layout (`objectives::generate`, "PLACING OBJECTIVES"): D3+2 markers (or the mission's fixed
    /// count), the roll-off for the first placer, then alternate markers outside both deployment zones, over 9" apart and
    /// never on impassable terrain. `query_json`: `{"seed", "count" (the mission's raw catalog value), "style" (a
    /// DeploymentCatalog style), "cells": [[cx, cz, type], ...] (the board's 3" grid, non-empty cells), "n" (grid
    /// dimension), "table_in": [w, d], "ai_slots" (optional: the slots that place by the Solo & Co-op procedure),
    /// "placer" (optional: single-placer slot for missions such as Smash & Grab; 0 or omitted = alternating),
    /// "rules_epoch" (optional, 0 = the recorded draw)}`. Returns the stamp `{mode, count_roll, first_placer, layout_seed,
    /// edge_margin_in, positions: [[x, z], ...] (integer inches, table-centred), placed_by, swept, log}` (`log`: one
    /// battle-log line per AI marker, `objectives::generate_solo_for`).
    #[func]
    fn objectives_generate(&self, query_json: GString) -> VarDictionary {
        let q: serde_json::Value = serde_json::from_str(&query_json.to_string()).unwrap_or_default();
        let int = |v: &serde_json::Value| v.as_i64().or_else(|| v.as_f64().map(|f| f as i64)).unwrap_or(0);
        let cells = objective_cells(&q);
        let size = |i: usize, d: f64| q["table_in"].get(i).and_then(|v| v.as_f64()).unwrap_or(d);
        let count = if q["count"].is_null() { serde_json::json!("d3+2") } else { q["count"].clone() };
        let ai: Vec<i64> = q["ai_slots"].as_array().map(|a| a.iter().map(int).collect()).unwrap_or_default();
        let placer = match int(&q["placer"]) { p if p > 0 => Some(p), _ => None };
        let epoch = int(&q["rules_epoch"]).clamp(0, u32::MAX as i64) as u32;
        let mut lay = nml_core::objectives::generate_solo_for(int(&q["seed"]), &count, &q["style"], &cells, size(0, 72.0),
            size(1, 48.0), &ai, placer, None, epoch);
        if nml_core::acts::rule_on(epoch, nml_core::acts::EPOCH_190_MISSION_MARKER_SPOTS) {
            nml_core::objectives::ground::Ground::new(&cells, &q["board"], &q["style"], size(0, 72.0), size(1, 48.0))
                .adjust_layout(&mut lay, &ai);
        }
        let mut positions = VarArray::new();
        for &(x, z) in &lay.positions {
            positions.push(&varray![x, z].to_variant());
        }
        let mut d = VarDictionary::new();
        d.set("mode", "rulebook");
        d.set("count_roll", lay.count_roll);
        d.set("first_placer", lay.first_placer);
        d.set("layout_seed", lay.layout_seed);
        d.set("edge_margin_in", lay.edge_margin_in);
        d.set("positions", &positions);
        d.set("placed_by", &lay.placed_by.iter().copied().collect::<PackedInt64Array>());
        d.set("swept", lay.swept);
        d.set("log", &lay.log.iter().map(|l| GString::from(l.as_str())).collect::<PackedStringArray>());
        d
    }

    /// One AI marker while the players place in turns (`objectives::ai_ply`). `query_json`: `{"seed", "ply" (0-based),
    /// "placer", "placed": [[x, z], ...] (integer inches), "style", "cells", "n", "table_in": [w, d], "rules_epoch"}`.
    /// Returns `{pos: [x, z], log}` (`log` empty below the procedure's epoch), or `{}` when no legal spot is left.
    #[func]
    fn objectives_ai_ply(&self, query_json: GString) -> VarDictionary {
        let q: serde_json::Value = serde_json::from_str(&query_json.to_string()).unwrap_or_default();
        let (int, cells, placed) = objective_query(&q);
        let size = |i: usize, d: f64| q["table_in"].get(i).and_then(|v| v.as_f64()).unwrap_or(d);
        let epoch = int(&q["rules_epoch"]).clamp(0, u32::MAX as i64) as u32;
        let mut d = VarDictionary::new();
        if let Some(((x, z), log)) = nml_core::objectives::ai_ply(int(&q["seed"]), int(&q["ply"]), int(&q["placer"]),
            &placed, &q["style"], &cells, size(0, 72.0), size(1, 48.0), epoch) {
            d.set("pos", &varray![x, z]);
            d.set("log", &GString::from(log.unwrap_or_default().as_str()));
        }
        d
    }

    /// The defender's one marker within `radius_in` of the table centre (The Raid, The Rescue, Last Stand), placed by an AI
    /// defender with the Solo & Co-op procedure (`objectives::solo_disc_spot`). `query_json`: `{"seed", "radius_in",
    /// "cells", "n", "table_in": [w, d] (inches), "style" (the DeploymentCatalog style: the defender's own edge),
    /// "placer", "rules_epoch"}`.
    /// Returns `{pos: [x, z] (integer inches, table-centred), log}`, or `{}` below the epoch (the marker keeps the centre).
    #[func]
    fn objectives_disc_spot(&self, query_json: GString) -> VarDictionary {
        let q: serde_json::Value = serde_json::from_str(&query_json.to_string()).unwrap_or_default();
        let int = |v: &serde_json::Value| v.as_i64().or_else(|| v.as_f64().map(|f| f as i64)).unwrap_or(0);
        let size = |i: usize, d: f64| q["table_in"].get(i).and_then(|v| v.as_f64()).unwrap_or(d);
        let epoch = int(&q["rules_epoch"]).clamp(0, u32::MAX as i64) as u32;
        let mut d = VarDictionary::new();
        if let Some(((x, z), log)) = nml_core::objectives::solo_disc_spot(int(&q["seed"]), int(&q["radius_in"]),
            &objective_cells(&q), size(0, 72.0), size(1, 48.0), nml_core::objectives::solo_side_of(&q["style"], int(&q["placer"])),
            int(&q["placer"]), epoch) {
            d.set("pos", &varray![x, z]);
            d.set("log", &GString::from(log.as_str()));
        }
        d
    }

    /// The VIP Escort marker of an AI defender within `band_in` of any edge (`objectives::solo_band_spot`). `query_json`:
    /// `{"seed", "band_in", "cells", "n", "table_in": [w, d] (inches), "side" (the defender's own edge, -1 or 1),
    /// "placer", "rules_epoch"}`. Returns `{pos: [x, z] (integer inches, table-centred), log}`, or `{}` below the epoch.
    #[func]
    fn objectives_band_spot(&self, query_json: GString) -> VarDictionary {
        let q: serde_json::Value = serde_json::from_str(&query_json.to_string()).unwrap_or_default();
        let int = |v: &serde_json::Value| v.as_i64().or_else(|| v.as_f64().map(|f| f as i64)).unwrap_or(0);
        let size = |i: usize, d: f64| q["table_in"].get(i).and_then(|v| v.as_f64()).unwrap_or(d);
        let epoch = int(&q["rules_epoch"]).clamp(0, u32::MAX as i64) as u32;
        let mut d = VarDictionary::new();
        if let Some(((x, z), log)) = nml_core::objectives::solo_band_spot(int(&q["seed"]), int(&q["band_in"]),
            &objective_cells(&q), size(0, 72.0), size(1, 48.0), int(&q["side"]), int(&q["placer"]), epoch) {
            d.set("pos", &varray![x, z]);
            d.set("log", &GString::from(log.as_str()));
        }
        d
    }

    /// Why a human's marker spot is refused (`objectives::spot_refusal`, the gate every marker passes); the spot is in
    /// whole table inches. `query_json`: `{"x", "z", "placed", "style", "cells", "n"}`. Returns `{}` when the spot is
    /// legal, else `{reason: "too_close" | "in_zone" | "impassable", index, dist_in}` (`index`: the nearest blocking
    /// marker in `placed`, with its distance in inches; -1 and 0.0 for the other reasons).
    #[func]
    fn objectives_spot_check(&self, query_json: GString) -> VarDictionary {
        use nml_core::objectives::SpotRefusal;
        let q: serde_json::Value = serde_json::from_str(&query_json.to_string()).unwrap_or_default();
        let (int, cells, placed) = objective_query(&q);
        let zones = nml_core::objectives::zones_of_style(&q["style"]);
        let mut d = VarDictionary::new();
        let (reason, index, dist) = match nml_core::objectives::spot_refusal(int(&q["x"]), int(&q["z"]), &placed, &zones, &cells) {
            None => return d,
            Some(SpotRefusal::TooClose { index, dist_in }) => ("too_close", index as i64, dist_in),
            Some(SpotRefusal::InZone) => ("in_zone", -1, 0.0),
            Some(SpotRefusal::Impassable) => ("impassable", -1, 0.0),
        };
        d.set("reason", reason);
        d.set("index", index);
        d.set("dist_in", dist);
        d
    }

    #[func]
    fn formation_off_table(&self, points: PackedVector2Array, table: Rect2) -> bool {
        let pts: Vec<_> = points.as_slice().iter().map(|p| [p.x, p.y]).collect();
        nml_core::deployment::formation_off_table(&pts, [table.position.x, table.position.y], [table.size.x, table.size.y])
    }

    /// The start gate (`deployment::deploy_start_refusal`): which units still have to be placed before play may start.
    /// `rows_json`: `[[alive, attached, reserve, ambush, embarked, off_table], ...]` (bools, one row per unit). Returns
    /// the row indices that hold the start; empty = play may start.
    #[func]
    fn deploy_start_refusal(&self, rows_json: GString) -> PackedInt64Array {
        let q: serde_json::Value = serde_json::from_str(&rows_json.to_string()).unwrap_or_default();
        let units: Vec<nml_core::deployment::GateUnit> = q.as_array().map(|a| a.as_slice()).unwrap_or(&[]).iter().map(|r| {
            let b = |i: usize| r.get(i).and_then(|v| v.as_bool()).unwrap_or(false);
            nml_core::deployment::GateUnit { alive: b(0), attached: b(1), reserve: b(2), ambush: b(3), embarked: b(4), off_table: b(5) }
        }).collect();
        nml_core::deployment::deploy_start_refusal(&units).iter().map(|&i| i as i64).collect()
    }

    /// The roll-off (`deployment::roll_off_traced`: one die each, tied dice roll again) on the caller's own
    /// RandomNumberGenerator stream: `state` is its `rng.state`. Returns `{"attempts": [d1, d2, d1, d2, ...],
    /// "winner": 1 or 2, "state": the stream after the last die}`; the caller writes `state` back, so every later draw
    /// stays where the table's own dice would have left it.
    #[func]
    fn roll_off(&self, state: i64) -> VarDictionary {
        let mut rng = nml_core::rng::GodotRng { state: state as u64, inc: (nml_core::rng::PCG_DEFAULT_INC_64 << 1) | 1 };
        let r = nml_core::deployment::roll_off_traced(&mut rng);
        let mut d = VarDictionary::new();
        d.set("attempts", &r.attempts.iter().flat_map(|&(a, b)| [a, b]).collect::<PackedInt64Array>());
        d.set("winner", r.winner);
        d.set("state", rng.state_i64());
        d
    }

    /// The roll-off (`deployment::roll_off_traced`: one die each, tied dice roll again) advancing the caller's
    /// `RandomNumberGenerator` inside the binding itself: reads `rng.get_state()`, draws the dice in Rust, and writes
    /// `rng.set_state(state)` back before returning `{"attempts": [[d1, d2], ...], "winner": 1 or 2}`. Returns an
    /// empty dictionary and sets `last_error()` when `rng` is null (fail closed).
    #[func]
    fn roll_off_stream(&mut self, rng: Option<Gd<godot::classes::RandomNumberGenerator>>) -> VarDictionary {
        self.last_error.clear();
        let Some(mut stream) = rng else {
            self.last_error = "roll_off_stream: null RandomNumberGenerator".to_string();
            return VarDictionary::new();
        };
        let mut core_rng = nml_core::rng::GodotRng {
            state: stream.get_state(),
            inc: (nml_core::rng::PCG_DEFAULT_INC_64 << 1) | 1,
        };
        let r = nml_core::deployment::roll_off_traced(&mut core_rng);
        stream.set_state(core_rng.state);
        let mut attempts = VarArray::new();
        for &(a, b) in &r.attempts {
            attempts.push(&varray![a, b].to_variant());
        }
        let mut d = VarDictionary::new();
        d.set("attempts", &attempts);
        d.set("winner", r.winner);
        d
    }

    /// The solo opponent's activation pick by deployment-edge sections (`ai_sections::pick`), live from
    /// `acts::EPOCH_188_AI_ACTIVATION_SECTIONS`. `query_json` = `{edge, w_m, d_m, units: [{id, x_m, z_m, prefer}]}`.
    /// Below the epoch: `{"live": false}` and no draw. From it: the D3 and the die drawn off the caller's
    /// `RandomNumberGenerator` (state written back), `{"live": true, "sizes": [n1, n2, n3], "rolled", "used", "die",
    /// "picked" (index into units), "drawn_from" (the units the die ran over)}`; `{}` + `last_error()` on a null stream, a bad query or nothing to pick.
    #[func]
    fn ai_activation_section(
        &mut self, rng: Option<Gd<godot::classes::RandomNumberGenerator>>, query_json: GString, rules_epoch: i64,
    ) -> VarDictionary {
        self.last_error.clear();
        let mut d = VarDictionary::new();
        if !nml_core::acts::rule_on(u32::try_from(rules_epoch).unwrap_or(0), nml_core::acts::EPOCH_188_AI_ACTIVATION_SECTIONS) {
            d.set("live", false);
            return d;
        }
        let Some(mut stream) = rng else {
            self.last_error = "ai_activation_section: null RandomNumberGenerator".to_string();
            return d;
        };
        let q: nml_core::ai_sections::SectionQuery = match serde_json::from_str(&query_json.to_string()) {
            Ok(q) => q,
            Err(e) => {
                self.last_error = format!("ai_activation_section: bad query: {e}");
                return d;
            }
        };
        let mut core_rng = nml_core::rng::GodotRng { state: stream.get_state(), inc: (nml_core::rng::PCG_DEFAULT_INC_64 << 1) | 1 };
        let Some(p) = nml_core::ai_sections::pick(&q, &mut core_rng) else {
            self.last_error = format!("ai_activation_section: nothing to pick on edge '{}'", q.edge);
            return d;
        };
        stream.set_state(core_rng.state);
        d.set("live", true);
        d.set("sizes", &p.sizes.iter().map(|&n| n as i64).collect::<PackedInt64Array>());
        d.set("rolled", p.rolled);
        d.set("used", p.used);
        d.set("die", p.die);
        d.set("picked", p.picked as i64);
        d.set("drawn_from", p.drawn_from as i64);
        d
    }

    /// The roll-off on a stream the core seeds from `seed` (`deployment::roll_off_seeded`): the caller hands a seed,
    /// never a generator. Returns `{"attempts": [d1, d2, d1, d2, ...], "winner": 1 or 2}`.
    #[func]
    fn roll_off_seeded(&self, seed: i64) -> VarDictionary {
        let r = nml_core::deployment::roll_off_seeded(seed);
        let mut d = VarDictionary::new();
        d.set("attempts", &r.attempts.iter().flat_map(|&(a, b)| [a, b]).collect::<PackedInt64Array>());
        d.set("winner", r.winner);
        d
    }

    /// Who wins one pair of roll-off dice (`deployment::roll_off_winner`, GF / AoF Advanced Rulebook v3.6.0 p.4): 1 or 2
    /// for the higher die, 0 for a tie or a value that is no die result. The online guest judges the host's result with it.
    #[func]
    fn roll_off_winner(&self, a: i64, b: i64) -> i64 {
        nml_core::deployment::roll_off_winner(a, b)
    }

    /// The side that places the first Re-Deployment unit (`deployment::redeploy_first_side`): the player that activates
    /// next, i.e. round 1's first turn, which the deployment roll-off's winner holds (p.7). 0 when the winner is no side.
    #[func]
    fn redeploy_first_side(&self, roll_off_winner: i64) -> i64 {
        nml_core::deployment::redeploy_first_side(roll_off_winner)
    }

    /// Re-Deployment with players (`deployment::redeploy_turns`): the sides still to answer, one entry per unit they may
    /// move. `sides[i]` / `caps[i]` = a carrier's side and its `max_units`; `used` / `passed` = the answers so far.
    #[func]
    fn redeploy_turns(&self, sides: PackedInt64Array, caps: PackedInt64Array, first: i64, used: PackedInt64Array, passed: PackedInt64Array) -> PackedInt64Array {
        let rows: Vec<(i64, i64)> = sides.as_slice().iter().zip(caps.as_slice()).map(|(&s, &c)| (s, c)).collect();
        nml_core::deployment::redeploy_turns(&rows, first, used.as_slice(), passed.as_slice()).into_iter().collect()
    }

    /// The verdict on what the side on turn moved (`deployment::redeploy_move`): `{"ok": true, "unit": id | ""}` or
    /// `{"ok": false, "reason"}`.
    #[func]
    fn redeploy_move(&self, moved: PackedStringArray, done: PackedStringArray) -> VarDictionary {
        let list = |a: &PackedStringArray| a.as_slice().iter().map(|s| s.to_string()).collect::<Vec<_>>();
        let (moved, done) = (list(&moved), list(&done));
        let mut d = VarDictionary::new();
        match nml_core::deployment::redeploy_move(&moved, &done) {
            Ok(unit) => { d.set("ok", true); d.set("unit", unit.unwrap_or("")); }
            Err(why) => { d.set("ok", false); d.set("reason", why); }
        }
        d
    }

    /// The seeded 48 x 48 in heightfield board for `seed` (`nml_core::boardgen`, point-symmetric): `cells` (`level` 0-3,
    /// inches in `level_in`), `lots`, `arteries`, `connectors` (all `Ladder`, with `edge_in`), `landmarks` (kind, footprint, core
    /// `terrain` class, `solid`), `problems` (empty = accepted).
    /// Pure data; nothing in the rules reads it.
    #[func]
    fn boardgen_layout(&self, seed: i64) -> VarDictionary {
        plain::variant_of(&boardcall::layout_value(seed)).try_to::<VarDictionary>().unwrap_or_default()
    }

    /// [`boardgen_layout`] for a board theme: `"ruintown"` (the ruined town; the layout then carries `theme: "RuinTown"`), `""` or
    /// `"deepworks"` (the original board, no `theme` key). Any other id gives the original board and the problem "unknown theme".
    #[func]
    fn boardgen_layout_themed(&self, seed: i64, theme: GString) -> VarDictionary {
        plain::variant_of(&boardcall::layout_value_themed(seed, &theme.to_string())).try_to::<VarDictionary>().unwrap_or_default()
    }

    /// [`boardgen_layout_themed`] as generator `version` made it (the number in a board code, 1 ..= the current one); another
    /// version gives the current board and the problem "unknown generator version".
    #[func]
    fn boardgen_layout_versioned(&self, seed: i64, theme: GString, version: i64) -> VarDictionary {
        plain::variant_of(&boardcall::layout_value_versioned(seed, &theme.to_string(), version)).try_to::<VarDictionary>().unwrap_or_default()
    }

    /// [`boardgen_tiers`] as generator `version` made it; its `version` names that version.
    #[func]
    fn boardgen_tiers_versioned(&self, seed: i64, theme: GString, version: i64) -> VarDictionary {
        plain::variant_of(&boardcall::tiers_value_versioned(seed, &theme.to_string(), version)).try_to::<VarDictionary>().unwrap_or_default()
    }

    /// Plan step 27-pre P1: the ledges the core plays on for the board of `seed` / `theme` (as
    /// [`boardgen_layout_themed`] names it): `{"tiers": {nx, nz, cell_in, level_in, ladders, stairs}, "solid_cells": [..]}`,
    /// `boardgen::plain::to_plain`'s, for the table's terrain line; GEN-2: also `cells` (cover classes), `version`, `digest`
    /// (16 hex) and `problems` (empty = accepted). Pure data.
    #[func]
    fn boardgen_tiers(&self, seed: i64, theme: GString) -> VarDictionary {
        plain::variant_of(&boardcall::tiers_value_themed(seed, &theme.to_string())).try_to::<VarDictionary>().unwrap_or_default()
    }

    /// GEN-15, the layout fallback: [`boardgen_layout_themed`]'s value of a carried layout JSON (`JSON.stringify` of that
    /// value, as a save or an MP host keeps it), for a build that makes another board of the same seed;
    /// `{"problems": ["not a layout"]}` when the text is none. Pure data.
    #[func]
    fn boardgen_layout_of(&self, layout_json: GString) -> VarDictionary {
        plain::variant_of(&boardcall::layout_value_from_json(&layout_json.to_string())).try_to::<VarDictionary>().unwrap_or_default()
    }

    /// GEN-15: [`boardgen_tiers_versioned`]'s value of a carried layout JSON (the core's ledges, cover cells, digest of that
    /// board) as generator `version` (the board record's; -1 = the current one) reads it.
    #[func]
    fn boardgen_tiers_of(&self, layout_json: GString, version: i64) -> VarDictionary {
        plain::variant_of(&boardcall::tiers_value_from_json(&layout_json.to_string(), version)).try_to::<VarDictionary>().unwrap_or_default()
    }

    #[func]
    fn secret_pick(&self, relic: i64, index: i64) -> GString {
        GString::from(nml_core::mission::secret_pick(relic, index))
    }

    /// Roll/parse the defender marker count (`objectives::count_of`) and judge `placed` (`mission::defender_marker_plan`).
    #[func]
    fn defender_marker_plan(&self, seed: i64, count_spec: Variant, placed: i64, secret: bool) -> VarDictionary {
        let spec = match count_spec.get_type() {
            godot::builtin::VariantType::INT | godot::builtin::VariantType::FLOAT => serde_json::json!(plain::int(&count_spec)),
            godot::builtin::VariantType::STRING | godot::builtin::VariantType::STRING_NAME if !plain::text(&count_spec).trim().is_empty() => serde_json::json!(plain::text(&count_spec)),
            _ => serde_json::json!("d3+2"),
        };
        let c = nml_core::mission::defender_marker_plan(seed, &spec, placed, secret);
        vdict! { "required" => c.required, "placed" => c.placed, "delta" => c.delta, "status" => c.status }
    }

    /// Rounded AI target points for both Attack & Defend roles (`mission::points_advice`).
    #[func]
    fn points_advice(&self, factor: f64, human_points: i64) -> VarDictionary {
        let adv = nml_core::mission::points_advice(factor, human_points);
        vdict! { "ai_defends" => adv.ai_defends, "ai_attacks" => adv.ai_attacks }
    }

    /// Attacker and defender slots from the roll-off winner's role pick (`mission::roles_assign`).
    #[func]
    fn roles_assign(&self, winner_slot: i64, other_slot: i64, winner_role: GString) -> VarDictionary {
        let roles = nml_core::mission::roles_assign(winner_slot, other_slot, &winner_role.to_string());
        vdict! { "attacker" => roles.attacker, "defender" => roles.defender }
    }

    /// Ordered per-marker metadata from a mission's marker specification (`mission::marker_metadata`).
    #[func]
    fn marker_metadata(&self, spec: VarDictionary) -> VarArray {
        let count = match spec.get("count") {
            None => nml_core::mission::MarkerCount::Default,
            Some(v) if v.get_type() == godot::builtin::VariantType::INT =>
                nml_core::mission::MarkerCount::Fixed(v.try_to::<i64>().unwrap_or(0)),
            Some(v) if v.get_type() == godot::builtin::VariantType::FLOAT => {
                let f = v.try_to::<f64>().unwrap_or(0.0);
                nml_core::mission::MarkerCount::Fixed(if f.is_finite() { f as i64 } else { 0 })
            }
            Some(_) => nml_core::mission::MarkerCount::Unsized,
        };
        let flag = |k: &str| spec.get(k).is_some_and(|v| plain::flag(&v));
        let drop_in = spec.get("drop_in").map(|v| {
            v.try_to::<GString>()
                .ok()
                .and_then(|s| s.to_string().parse::<f64>().ok())
                .unwrap_or_else(|| plain::num(&v))
        });
        let parsed = nml_core::mission::MarkerSpec {
            count,
            owned: flag("owned"),
            destructible: flag("destructible"),
            carry: flag("carry"),
            drop_in,
            carry_by: spec.get("carry_by").map(|v| plain::text(&v)).unwrap_or_default(),
            secret: flag("secret"),
            mobile: flag("mobile"),
            deploy_edge: spec.get("deploy_edge").map(|v| plain::int(&v)).unwrap_or(0),
        };
        nml_core::mission::marker_metadata(&parsed).into_iter().map(|m| {
            let mut d = VarDictionary::new();
            if let Some(o) = m.owned {
                d.set("owned_by", o.owned_by);
                d.set("destructible", o.destructible);
                d.set("destroyed", o.destroyed);
                d.set("destroyed_seq", o.destroyed_seq);
            }
            if let Some(c) = m.carry {
                d.set("carry", true);
                d.set("carried_by", "");
                if let Some(reach) = c.drop_in {
                    d.set("drop_in", reach);
                }
                if c.attacker_only {
                    d.set("attacker_only", true);
                }
            }
            if m.secret {
                d.set("secret", "");
                d.set("revealed", false);
            }
            if let Some(edge) = m.mobile_deploy_edge {
                d.set("mobile", true);
                d.set("deploy_edge", edge);
            }
            d.to_variant()
        }).collect()
    }

    /// One sparse update per assigned objective, in marker order.
    #[func]
    fn secret_setup(&self, count: i64, defaults: PackedStringArray, relic: i64, trap: i64) -> VarArray {
        let kinds: Vec<String> = defaults.as_slice().iter().map(|k| k.to_string()).collect();
        nml_core::mission::secret_setup(count.max(0) as usize, &kinds, relic, trap).into_iter().map(|(kind, reset)| {
            let mut patch = vdict! { "secret" => kind };
            if reset {
                patch.set("carry", true);
                patch.set("carried_by", "");
            }
            patch.to_variant()
        }).collect()
    }

    /// Positions-only callers retain their existing contract.
    #[func]
    fn mission_marker_positions(&self, placement: GString, edge_in: f64, style_json: GString, table_w_in: f64, table_d_in: f64,
        board_json: GString) -> PackedVector2Array {
        self.mission_marker_layout(placement, edge_in, style_json, table_w_in, table_d_in, board_json).at("positions").to()
    }

    /// The fixed mission anchors and one line per relocation. Older games keep GEN-20.
    #[func]
    fn mission_marker_layout(&self, placement: GString, edge_in: f64, style_json: GString, w: f64, d: f64,
        board_json: GString) -> VarDictionary {
        use nml_core::objectives::{self, ground::Ground};
        let style = serde_json::from_str(&style_json.to_string()).unwrap_or_default();
        let data: serde_json::Value = serde_json::from_str(&board_json.to_string()).unwrap_or_default();
        let placement = placement.to_string();
        let epoch = data["rules_epoch"].as_f64().unwrap_or_default() as u32;
        let mut log = Vec::new();
        let points = if nml_core::acts::rule_on(epoch, nml_core::acts::EPOCH_190_MISSION_MARKER_SPOTS) {
            let raw = objectives::marker_positions(&placement, edge_in, &style, w, d);
            Ground::new(&objective_cells(&data), &data, &style, w, d).adjust(&raw, &placement, &[], false, |_, line| log.push(line))
        } else {
            let board = objectives::board_of(&data);
            objectives::marker_positions_on(&placement, edge_in, &style, w, d, board.as_ref().map(|(t, s)| (t, s.as_slice())))
        };
        marker_result(points, log)
    }

    /// Editor coordinates are table-centred inches. Resolve both ends of a mirrored click together.
    #[func]
    fn objective_snap(&self, query: GString, click: Vector2, table: Vector2, mirror: bool) -> VarDictionary {
        let q = serde_json::from_str(&query.to_string()).unwrap_or_default();
        let (_, cells, placed) = objective_query(&q);
        let placed: Vec<_> = placed.into_iter().map(|(x, z)| (x as f64, z as f64)).collect();
        let ground = nml_core::objectives::ground::Ground::new(&cells, &q["board"], &q["style"], table.x.into(), table.y.into());
        let mut log = Vec::new();
        marker_result(ground.adjust(&[(click.x.into(), click.y.into())], "editor", &placed, mirror, |_, line| log.push(line)), log)
    }

    /// AI Ambush / reserve arrival placement (`deployment::arrive_one_plan_for_facts`): resolves
    /// mission-reserve beacon waiver, mission vs unit arrival distances/zone, and Strider/Flying
    /// terrain class from raw facts (`mission_reserve`, `mission_arrival`, `arrival_rings`,
    /// `special_rules`, with legacy `own_ring_m`/`min_from_marker_m`/`flying` fallback), then
    /// searches beacons and the ringed zone, returning
    /// `{"placed", "spot", "positions", "radius", "beacon_index"}`. Empty dictionary + `last_error()` on bad input.
    #[func]
    fn arrive_one(&mut self, query: VarDictionary) -> VarDictionary {
        self.last_error.clear();
        let caught = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| arrivecall::arrive_one(&query)));
        match caught {
            Ok(Ok(d)) => d,
            Ok(Err(e)) => {
                self.last_error = e;
                VarDictionary::new()
            }
            Err(_) => {
                self.last_error = "panic inside arrive_one".to_string();
                VarDictionary::new()
            }
        }
    }

    /// The arrival stamp a rule-created unit carries (`deployment::arrival_stamp`): a unit a Spawn or
    /// Split rule places counts as having arrived in `origin_round`, the same `ambush_arrived_round`
    /// stamp the core's own arrivals write (rules 3.6 UX-16; no stamp below `EPOCH_73_V36`). Answers
    /// `-1` when `origin` is no rule-unit arrival or the epoch predates the rule; the table only writes
    /// the answer.
    #[func]
    fn arrival_stamp(&self, origin: GString, origin_round: i64, rules_epoch: i64) -> i64 {
        nml_core::deployment::arrival_stamp(&origin.to_string(), origin_round, rules_epoch.max(0) as u32)
    }

    #[func]
    fn split_before_removal(&self, joined_alive: i64, present: bool, parked: bool) -> VarDictionary {
        let loss = nml_core::sim::split_before_removal(joined_alive, present, parked);
        vdict! { "destroyed" => loss.destroyed, "check_split" => loss.check_split }
    }

    /// Pooled regiment landing: unique capture slots, the Split verdict before the final wound and the
    /// wound count that keeps one anchor model.
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn regiment_split_wound(&self, core_w: PackedInt64Array, models: VarArray, wounds_taken: i64,
        pool_left: i64, alive_models: i64, joined_alive: i64, split_available: bool) -> VarDictionary {
        let rows: Vec<_> = models.iter_shared().map(|value| {
            let row = value.try_to::<VarDictionary>().unwrap_or_default();
            nml_core::sim::PooledModel {
                slot: plain::int(&row.get("slot").unwrap_or_default()),
                dead: plain::flag(&row.get("dead").unwrap_or_default()),
                wounds_left: plain::int(&row.get("wounds_left").unwrap_or_default()),
            }
        }).collect();
        let answer = nml_core::sim::regiment_split_wound(
            core_w.as_slice(), &rows, wounds_taken, pool_left, alive_models, joined_alive, split_available);
        vdict! { "landed" => answer.landed, "lethal" => answer.lethal, "check_split" => answer.check_split,
            "keep_wounds" => answer.keep_wounds, "final_taken" => answer.final_taken,
            "core_w" => &PackedInt64Array::from(&answer.core_w[..]) }
    }

    /// Ordered active members, each carrying its printed rows and resolved Split entry.
    #[func]
    fn split_entries(&self, members: Array<VarDictionary>) -> VarArray {
        let rows = members.iter_shared().map(|member| {
            let rules = member.get("rules").and_then(|v| v.try_to::<PackedStringArray>().ok()).unwrap_or_default();
            let entry = member.get("entry").and_then(|v| v.try_to::<VarDictionary>().ok()).unwrap_or_default();
            (rules.as_slice().iter().map(GString::to_string).collect(), registry_entry(&entry))
        });
        let mut out = VarArray::new();
        for (index, raw, reach) in nml_core::unit::split_entries(rows) {
            let row = vdict! { "index" => index as i64, "raw" => raw.as_str(), "reach" => reach };
            out.push(&row.to_variant());
        }
        out
    }

    /// The two dictionaries belong to the same member as the model slot.
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn spawn_offer(
        &self, reserve: bool, entry: VarDictionary, slot: i64, raw: GString, round: i64,
        spent: VarDictionary, offered: VarDictionary,
    ) -> VarDictionary {
        let mut out = VarDictionary::new();
        let usage = |key: &str| (spent.contains_key(key), offered.get(key).map_or(-1, |v| plain::num(&v) as i64));
        if let Some(plan) = nml_core::deployment::spawn_offer(
            reserve, &registry_entry(&entry), slot, &raw.to_string(), round, usage,
        ) {
            out.set("key", plan.key.as_str());
            out.set("eligible", plan.eligible);
            out.set("reach", plan.reach);
        }
        out
    }

    /// Apply this delta to the offering member's spent map after scene insertion.
    #[func]
    fn spawn_commit(&self, offer_key: GString, inserted: bool) -> VarDictionary {
        let mut spent = VarDictionary::new();
        if let Some(key) = nml_core::deployment::spawn_commit(&offer_key.to_string(), inserted) {
            spent.set(key, true);
        }
        spent
    }

    /// Approve the exact points from arrive_one or the accepted ghost. Empty means no unit.
    #[func]
    fn rule_unit_creation(&self, facts: VarDictionary, positions: PackedVector3Array, round: i64, rules_epoch: i64) -> VarDictionary {
        let read = |key: &str| facts.get(key).and_then(|v| v.try_to::<bool>().ok());
        let Some(alive) = read("anchor_alive") else { return VarDictionary::new() };
        let accepted = read("accepted").unwrap_or(false);
        let size = facts.get("profile_size").and_then(|v| v.try_to::<i64>().ok()).unwrap_or(0);
        let origin = facts.get("origin").and_then(|v| v.try_to::<GString>().ok()).unwrap_or_default().to_string();
        let Some(unit) = nml_core::deployment::rule_unit_creation(
            &origin, alive, size, accepted, positions.len(), round, rules_epoch.max(0) as u32,
        ) else { return VarDictionary::new() };
        vdict! { "positions" => &positions, "origin" => unit.origin, "origin_round" => unit.round,
            "activated" => unit.activated, "arrived" => unit.arrived }
    }

    /// Whether a hand-placed formation is legal (`deployment::ghost_legal`, `PlacementGhost.validate`'s law). Fail closed:
    /// a malformed query answers false and sets `last_error()`.
    #[func]
    fn ghost_legal(&mut self, query: VarDictionary) -> bool {
        self.last_error.clear();
        match std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| arrivecall::ghost_legal(&query))) {
            Ok(Ok(b)) => b,
            Ok(Err(e)) => {
                self.last_error = e;
                false
            }
            Err(_) => {
                self.last_error = "ghost_legal panicked".to_string();
                false
            }
        }
    }

    /// Why a list's joined Hero may not deploy as part of its host (`rules::hero_join_refusal_for`): "" when it may.
    /// `host_models` = the host's model count, `host_heroes` = Heroes already joined to it, `host_is_hero` = the host is
    /// a Hero itself.
    #[func]
    fn hero_join_refusal(
        &self,
        system: GString,
        rules_epoch: i64,
        hero_tough: i64,
        host_models: i64,
        host_heroes: i64,
        host_is_hero: bool,
    ) -> GString {
        let epoch = u32::try_from(rules_epoch.max(0)).unwrap_or(u32::MAX);
        nml_core::rules::hero_join_refusal_for(&system.to_string(), epoch, hero_tough, host_models, host_heroes, host_is_hero)
            .unwrap_or("")
            .into()
    }

    /// Whether world-metre point `point_m` lies inside a JSON list of catalog zone elements (`deployment::zones_contain`).
    #[func]
    fn deploy_zone_contains(&self, zones_json: GString, point_m: Vector2) -> bool {
        arrivecall::zone_contains(&zones_json.to_string(), point_m)
    }

    /// Whether a base of radius `base_r_m` centred at world-metre `point_m` stands inside a JSON list of catalog zone
    /// elements - the deploy placer's own test (`deployment::zone_admits_base`): from `EPOCH_105_ZONE_BASE_EDGE` the
    /// WHOLE base ("fully within", GF / AoF 3.6 p.6), below it the centre.
    #[func]
    fn deploy_zone_admits_base(&self, zones_json: GString, point_m: Vector2, base_r_m: f64, rules_epoch: i64) -> bool {
        arrivecall::zone_admits_base(&zones_json.to_string(), point_m, base_r_m, rules_epoch)
    }

    /// The AI's transport fill at deployment (`deployment::transport_fill_spaces`) on the caller's
    /// RandomNumberGenerator stream (`state` = its `rng.state`): `capacities` = the fill candidates in list order
    /// (0 = may ride), `needs` = the spaces each candidate takes (`unit_embark_spaces`, -1 = untransportable).
    /// Returns `{"fills": [transport, cargo, ...] candidate indices, "state"}`; the caller writes `state` back.
    /// Fail closed: lists of different lengths answer `{}` + `last_error()`.
    #[func]
    fn deploy_fill(&mut self, capacities: PackedInt64Array, needs: PackedInt64Array, state: i64) -> VarDictionary {
        self.deploy_call("deploy_fill", || {
            if needs.len() != capacities.len() {
                return Err(format!("deploy_fill: {} capacities but {} needs", capacities.len(), needs.len()));
            }
            Ok(deploycall::fill(capacities.as_slice(), needs.as_slice(), state))
        })
    }

    /// [`deploy_fill`] on a stream the core seeds from `seed` (`GodotRng::new(seed)` = the table's
    /// `rng.seed = seed`): the caller hands its deployment seed, never a generator. Returns `{"fills", "state"}`;
    /// `state` is the stream after the fill, the input of [`deploy_order`]. Fail closed as [`deploy_fill`].
    #[func]
    fn deploy_fill_seeded(&mut self, capacities: PackedInt64Array, needs: PackedInt64Array, seed: i64)
            -> VarDictionary {
        let state = nml_core::rng::GodotRng::new(seed).state_i64();
        self.deploy_fill(capacities, needs, state)
    }

    /// GF Core Rules v3.6.1 p.2 Transport(X): cargo capacity X from a unit's own special rules (0 = not a transport).
    #[func]
    fn transport_capacity(&self, rules: godot::builtin::AnyArray) -> i64 {
        nml_core::deployment::transport_capacity_of_rules(&any_rule_names(&rules))
    }

    /// GF Core Rules v3.6.1 p.2 Tough(X): Tough rating X from a unit member's own special rules (0 = none).
    #[func]
    fn transport_tough(&self, rules: godot::builtin::AnyArray) -> i64 {
        nml_core::deployment::transport_tough_of_rules(&any_rule_names(&rules))
    }

    /// GF Core Rules v3.6.1 p.2 Transport(X): spaces one model occupies inside a transport, or -1 if untransportable.
    #[func]
    fn transport_model_spaces(&self, hero: bool, tough: i64) -> i64 {
        nml_core::deployment::model_embark_spaces(hero, tough)
    }

    /// GF Core Rules v3.6.1 p.2 Transport(X): total spaces a unit's living models (host + joined Heroes) occupy, or -1
    /// if any model cannot embark. `models` is flattened `[hero (0|1), tough, ...]`; odd length fails closed (-1).
    #[func]
    fn transport_unit_spaces(&self, models: PackedInt64Array) -> i64 {
        let (chunks, rem) = models.as_slice().as_chunks::<2>();
        if !rem.is_empty() {
            return nml_core::deployment::UNTRANSPORTABLE;
        }
        let pairs: Vec<(bool, i64)> = chunks.iter().map(|&[h, t]| (h != 0, t)).collect();
        nml_core::deployment::unit_embark_spaces(&pairs)
    }

    /// GF Core Rules v3.6.1 p.2 Transport(X): whether `models` (`[hero (0|1), tough, ...]`) fit in `capacity` with
    /// `used` spaces already taken. Odd length fails closed (`false`).
    #[func]
    fn transport_fits(&self, models: PackedInt64Array, capacity: i64, used: i64) -> bool {
        let (chunks, rem) = models.as_slice().as_chunks::<2>();
        if !rem.is_empty() {
            return false;
        }
        let pairs: Vec<(bool, i64)> = chunks.iter().map(|&[h, t]| (h != 0, t)).collect();
        nml_core::deployment::transport_fits(&pairs, capacity, used)
    }

    /// GF Core Rules v3.6.1 p.2 Transport(X): embark legality gate for one candidate unit and transport.
    #[func]
    fn transport_can_embark(&self, query: VarDictionary) -> VarDictionary {
        deploycall::can_embark(&query)
    }

    /// The legal deployment edges for `system` at `rules_epoch`, each with its opposite edge.
    #[func]
    fn deploy_edges(&self, system: GString, rules_epoch: i64) -> VarDictionary {
        deploycall::edges(&system.to_string(), rules_epoch.max(0) as u32)
    }

    /// P-4 — one side's deployment setup after the roll-off winner picked the edges: `query_json` = `{mission,
    /// ai_neg_z, ai_slot, human_slot, w_m, d_m}` (`depth_m` optional, default the core's 12" strip). Returns `{"zone": [x, z, w, h]` (the side's strip, metres)`,
    /// "marker_owners": [-Z owner, +Z owner]` (owned-marker missions) `| []}`; `{}` + `last_error()` on a bad query.
    #[func]
    fn deploy_side_setup(&mut self, query_json: GString) -> VarDictionary {
        self.deploy_call("deploy_side_setup", || deploycall::side_setup(&query_json.to_string()))
    }

    /// D6: whose deployment turn it is at this hand-over (`deployment::deploy_next`). `query_json` = a `TurnState`:
    /// `first`, `stage`, `last` (slot or null), `phases` ([[side 0|1, share]]), `phase_i`, `phase_done`, `main_total`,
    /// `main_placed`, `scouts_total`, `scouts_placed`, `out`, `scouts_out`, `reserve` ([slot 1, slot 2] each). Returns
    /// `{"stage", "slot" (0 = done), "owed", "phase_i", "reserved_1", "reserved_2", "alone", "opens", "skipped"}`; `{}` + `last_error()` on a bad query.
    #[func]
    fn deploy_turn(&mut self, query_json: GString) -> VarDictionary {
        self.deploy_call("deploy_turn", || deploycall::turn(&query_json.to_string()))
    }

    /// D7 — whose round-start arrival it is (GF v3.6 p.13: "Players alternate in placing Ambush units, starting with
    /// the player that activates next"). `query_json`: `round`, `opener`, `last_activator` (slot or null: the side that
    /// took the last activation; when given the core names the opener, `deployment::arrival_opener`, and `opener` is not
    /// read), `last` (slot or null), `held` ([slot 1,
    /// slot 2] lists of `{key, rapid, return_round, mission_round}`), `passed` ([slot 1, slot 2]). Returns `{"slot"
    /// (0 = done), "ready", "alone"}`. Supplying `solo_epoch` also returns `refresh_blockers` for the
    /// handover after a human placement. A bad query returns `{}` and sets `last_error()`.
    #[func]
    fn arrival_turn(&mut self, query_json: GString) -> VarDictionary {
        self.deploy_call("arrival_turn", || deploycall::arrival(&query_json.to_string()))
    }

    /// Which AI units the transport fill may use and which deploy as their own drop (`deployment::fill_candidates`,
    /// `deployment::own_drops`), which of the player's units the Scout stage holds back (`deployment::scouts_set_aside`)
    /// and which units of a side deploy in the main stage (`deployment::main_stage_units`): `units_json` = `[[alive,
    /// attached, riding, capacity, scout, reserved], ...]` in list order. Returns `{"fill", "drops", "scouts_aside",
    /// "main"}` (row indices); empty dictionary + `last_error()` on a malformed query.
    #[func]
    fn deploy_side_units(&mut self, units_json: GString) -> VarDictionary {
        self.deploy_call("deploy_side_units", || deploycall::side_units(&units_json.to_string()))
    }

    /// D7 — one held unit's arrival window (`deployment::arrival_round` / `may_arrive`): `row_json` = `{key, rapid,
    /// return_round, mission_round}` (the `arrival_turn` row). Returns `{"earliest" (-1 = no date yet), "now" (may it
    /// arrive at the start of `round`)}`; `{}` + `last_error()` on a bad row.
    #[func]
    fn arrival_window(&mut self, row_json: GString, round: i64) -> VarDictionary {
        self.deploy_call("arrival_window", || deploycall::window(&row_json.to_string(), round))
    }

    /// The AI side's deployment partitions and draws after the fill (`deployment::deploy_partitions`).
    /// `state` = the caller's `rng.state`, `units_json` = `[[scout, ambush], ...]`. Returns `{"section_of", "main",
    /// "scouts", "reserved", "state"}`; empty dictionary + `last_error()` on a malformed query.
    #[func]
    fn deploy_order(&mut self, state: i64, units_json: GString) -> VarDictionary {
        self.deploy_call("deploy_order", || deploycall::order(state, &units_json.to_string()))
    }

    /// One AI unit's deployment spot (`deployment::deploy_turn`): `query_json` per `deploycall::PlaceQuery`, `terrain`
    /// the table's terrain line (null = none). Returns `{"spot", "models", "pushed", "base_r", "occupied", "events"}`;
    /// empty dictionary + `last_error()` on a malformed query or when no spot exists (fail closed).
    #[func]
    fn deploy_place(&mut self, query_json: GString, terrain: Variant) -> VarDictionary {
        self.deploy_call("deploy_place", || deploycall::place(&query_json.to_string(), &terrain))
    }

    /// Which bases on the table cannot physically stand where they are during deployment (`deploycall::impossible`).
    #[func]
    fn impossible_rest(&mut self, query_json: GString, terrain: Variant) -> VarDictionary {
        self.deploy_call("impossible_rest", || deploycall::impossible(&query_json.to_string(), &terrain))
    }

    /// The spot where an AoF: Regiments block may leave its transport: see `deploycall::regiment_exit`.
    #[func]
    fn regiment_exit(&mut self, query_json: GString, terrain: Variant) -> VarDictionary {
        self.deploy_call("regiment_exit", || deploycall::regiment_exit(&query_json.to_string(), &terrain))
    }

    /// The deployment finish (`deployment::deploy_finish_fixed` + `settle_verdicts`): see `deploycall::settle`.
    #[func]
    fn deploy_settle(&mut self, query_json: GString, terrain: Variant) -> VarDictionary {
        self.deploy_call("deploy_settle", || deploycall::settle(&query_json.to_string(), &terrain))
    }

    /// Re-Deployment at the game-start transition (`deployment::redeployment_pass_from`): `query_json` per
    /// `deploycall::RedeployQuery`, `terrain` the table's terrain line (null = none). Returns `{"re_placed": [{key, side,
    /// spot, models, gain_in}], "events"}`; empty dictionary + `last_error()` on a malformed query (fail closed).
    #[func]
    fn deploy_redeploy(&mut self, query_json: GString, terrain: Variant) -> VarDictionary {
        self.deploy_call("deploy_redeploy", || deploycall::redeploy(&query_json.to_string(), &terrain))
    }

    /// Who carries Re-Deployment on the unit `profile` (`deployment::redeploy_carrier`), asked in place of the table's
    /// own registry walk: `{"hero_index"` -1 nobody, 0 the unit itself, k >= 1 its k-th living attached hero,
    /// `"max_units"` the carrier's book entry `max_units` (2 when the entry names none, 0 when nobody carries)`}`.
    /// The rule is the core's; this only converts.
    #[func]
    fn redeploy_carrier(&mut self, profile: VarDictionary, rules_epoch: i64) -> VarDictionary {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let (hero_index, max_units) = nml_core::deployment::redeploy_carrier(reg, &crate::plain::profile_of(&profile), rules_epoch.max(0) as u32);
        let mut d = VarDictionary::new();
        d.set("hero_index", hero_index);
        d.set("max_units", max_units);
        d
    }

    /// The rule facts of one Re-Deployment query row (`deployment::redeploy_unit_facts`), read off the unit `profile`:
    /// `{"scout"` (`RulesRegistry.unit_rule_active`), `"ignores_terrain"` (Strider / Flying), `"skirmish"` (book chain at
    /// or under 6"), `"hero_index"` (the Re-Deployment carrier, -1 nobody), `"max_units"` (the carrier's book entry)`}`.
    /// The table packs the profile and lands the pass; it reads no rule itself.
    #[func]
    fn redeploy_unit_facts(&mut self, profile: VarDictionary, rules_epoch: i64) -> VarDictionary {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let f = nml_core::deployment::redeploy_unit_facts(reg, &crate::plain::profile_of(&profile), rules_epoch.max(0) as u32);
        let mut d = VarDictionary::new();
        d.set("scout", f.scout);
        d.set("ignores_terrain", f.ignores_terrain);
        d.set("skirmish", f.skirmish);
        d.set("hero_index", f.hero_index);
        d.set("max_units", f.max_units);
        d
    }

    /// Mission reserves (`deployment::mission_arrivals`): `faces` = one tray die per held unit, in held order;
    /// returns one bool per die, true = the unit arrives this round.
    #[func]
    fn mission_arrivals(&self, faces: PackedInt64Array, round_no: i64, from_round: i64, arrive_on: i64) -> VarArray {
        let mut out = VarArray::new();
        for b in nml_core::deployment::mission_arrivals(faces.as_slice(), round_no, from_round, arrive_on) {
            out.push(&b.to_variant());
        }
        out
    }

    /// Bind a live `RandomNumberGenerator` handle to this `NmlCore` instance for stream-backed dice doors
    /// (`mission_arrivals_draw`). Returns `false` and sets `last_error()` when `rng` is null.
    #[func]
    fn bind_dice_stream(&mut self, rng: Option<Gd<godot::classes::RandomNumberGenerator>>) -> bool {
        self.last_error.clear();
        self.dice_stream = rng;
        if self.dice_stream.is_none() {
            self.last_error = "bind_dice_stream: null RandomNumberGenerator".to_string();
            return false;
        }
        true
    }

    /// D8a mission reserves (`deployment::mission_arrival_draw`) on the stream bound via `bind_dice_stream`: draws
    /// `count` d6s in held order (none before `from_round`), writes the advanced state back to the stream, and returns
    /// `{"faces": PackedInt64Array, "arrives": Array[bool]}`. Fails closed (`{}` + `last_error()`) when unbound or
    /// `count < 0`.
    #[func]
    fn mission_arrivals_draw(&mut self, count: i64, round_no: i64, from_round: i64, arrive_on: i64) -> VarDictionary {
        self.last_error.clear();
        let Some(mut stream) = self.dice_stream.clone() else {
            self.last_error = "mission_arrivals_draw: null RandomNumberGenerator".to_string();
            return VarDictionary::new();
        };
        if count < 0 {
            self.last_error = format!("mission_arrivals_draw: negative count {count}");
            return VarDictionary::new();
        }
        let mut core_rng = nml_core::rng::GodotRng {
            state: stream.get_state(),
            inc: (nml_core::rng::PCG_DEFAULT_INC_64 << 1) | 1,
        };
        let (faces, arrives) =
            nml_core::deployment::mission_arrival_draw(&mut core_rng, count as usize, round_no, from_round, arrive_on);
        stream.set_state(core_rng.state);
        let mut arr = VarArray::new();
        for b in arrives {
            arr.push(&b.to_variant());
        }
        let mut d = VarDictionary::new();
        d.set("faces", &PackedInt64Array::from(faces.as_slice()));
        d.set("arrives", &arr);
        d
    }

    /// D8a: the slots a mission's reserve rule (`reserves_json` = the catalog entry) covers, attacker first
    /// (`deployment::mission_reserve_sides`). Returns `{"sides"}`; `{}` + `last_error()` on a malformed entry.
    #[func]
    fn mission_reserve_sides(&mut self, reserves_json: GString, attacker: i64, defender: i64) -> VarDictionary {
        self.deploy_call("mission_reserve_sides", || deploycall::reserve_sides(&reserves_json.to_string(), attacker, defender))
    }

    /// D8a/D11a: a mission's reserves at a round start, per covered side (`deployment::mission_reserve_round`): see
    /// `deploycall::reserve_round`.
    #[func]
    fn mission_reserve_round(&mut self, query_json: GString) -> VarDictionary {
        self.deploy_call("mission_reserve_round", || deploycall::reserve_round(&query_json.to_string()))
    }

    /// D8a: the first mission reserve a player's hand-over places against its rule (`deployment::mission_reserve_judge`):
    /// see `deploycall::reserve_judge`.
    #[func]
    fn mission_reserve_judge(&mut self, query_json: GString, centres: PackedVector2Array) -> VarDictionary {
        self.deploy_call("mission_reserve_judge", || deploycall::reserve_judge(&query_json.to_string(), centres.as_slice()))
    }

    /// Accepted VIP point or nil on cancel, with the defender's default choice. Coordinates in inches.
    #[func]
    fn vip_setup(&self, defender: i64, start: Vector2, edge: i64, picked: Variant, board: Vector2) -> VarDictionary {
        let point = |p: Vector2| (p.x as f64, p.y as f64);
        let setup = nml_core::mission::vip_setup(defender, point(start), edge, picked.try_to::<Vector2>().ok().map(point), point(board));
        let pos = Vector2::new(setup.pos.0 as f32, setup.pos.1 as f32);
        vdict! { "pos" => pos, "deploy_edge" => setup.deploy_edge, "owner" => setup.owner, "radius_in" => setup.radius_in }
    }

    #[func]
    fn vip_walk(&self, pos: Vector3, edge: i64, board: Vector2) -> Vector3 {
        let [x, y, z] = nml_core::mission::vip_walk(
            [pos.x as f64, pos.y as f64, pos.z as f64], edge, [board.x as f64, board.y as f64]);
        Vector3::new(x as f32, y as f32, z as f32)
    }

    /// D10b (R10a): the z (inches) a mobile VIP marker walks to at the round start: straight toward the edge opposite
    /// `deploy_edge`, up to 12", stopping 6" short of it (`mission::vip_walk_z`).
    #[func]
    fn vip_walk_z(&self, z_in: f64, deploy_edge: i64, depth_in: f64) -> f64 {
        nml_core::vip_walk_z(z_in, deploy_edge, depth_in)
    }

    #[func]
    fn table_drops(&self, markers: VarArray, carrier: GString, side: i64, human: Variant, batch: bool, both_ai: bool) -> VarDictionary {
        let facts: Vec<_> = markers.iter_shared().map(|v| {
            let m = v.try_to::<VarDictionary>().unwrap_or_default();
            (m.get("carry").is_some_and(|x| plain::flag(&x)), m.get("carried_by").map(|x| plain::text(&x)).unwrap_or_default(),
             m.get("drop_in").map(|x| plain::num(&x)))
        }).collect();
        let plan = nml_core::mission::table_drops(&facts, &carrier.to_string(), side, human.try_to::<i64>().ok(), batch, both_ai);
        let mut drops = VarArray::new();
        for (i, reach) in plan.markers {
            drops.push(&varray![i as i64, reach].to_variant());
        }
        vdict! { "markers" => &drops, "placer" => plan.placer, "prompt" => plan.prompt }
    }

    /// Drop point for a carried marker (`mission::drop_point`): `drop_in` inches past the carrier's
    /// first base edge toward the nearest living opposing model horizontally (`enemies_xz` packed `[x, z, ...]`).
    #[func]
    fn drop_point(&self, centre: Vector3, radius_m: f64, enemies_xz: PackedFloat64Array, drop_in: f64) -> Vector3 {
        let (pairs, _) = enemies_xz.as_slice().as_chunks::<2>();
        let p = nml_core::mission::drop_point(
            [f64::from(centre.x), f64::from(centre.y), f64::from(centre.z)],
            radius_m,
            pairs,
            drop_in,
        );
        Vector3::new(p[0] as f32, p[1] as f32, p[2] as f32)
    }

    /// D10b: whether a mission marker walks at this round start: mobile, not destroyed, with a deploy edge, held by the
    /// defender (`3 - attacker`) (`mission::marker_walks`).
    #[func]
    fn marker_walks(&self, mobile: bool, destroyed: bool, deploy_edge: i64, owner: i64, attacker: i64) -> bool {
        nml_core::marker_walks(mobile, destroyed, deploy_edge, owner, attacker)
    }

    /// Whether a side with `held` mission reserves and `on_table` standing units loses them at this round's start
    /// (`deployment::mission_reserves_lost`).
    #[func]
    fn mission_reserves_lost(&self, recycle: bool, round_no: i64, from_round: i64, on_table: i64, held: i64) -> bool {
        let n = |v: i64| usize::try_from(v).unwrap_or(0);
        nml_core::deployment::mission_reserves_lost(recycle, round_no, from_round, n(on_table), n(held))
    }

    /// Whether a destroyed unit returns to reserve as its one copy (`deployment::mission_recycle_due`).
    #[func]
    fn mission_recycle_due(&self, recycle: bool, covered: bool, recycled: bool, held: bool, copy_made: bool) -> bool {
        nml_core::deployment::mission_recycle_due(recycle, covered, recycled, held, copy_made)
    }

    /// A deployment phase's unit count (`deployment::phase_quota`): "half" = floor(n / 2), "rest" = what is left, else all.
    #[func]
    fn deploy_phase_quota(&self, share: GString, total: i64, placed: i64) -> i64 {
        let n = |v: i64| usize::try_from(v).unwrap_or(0);
        nml_core::deployment::phase_quota(&share.to_string(), n(total), n(placed)) as i64
    }

    // ------------------------------------------------------------ spell records --

    #[func]
    fn spell_stamps(&self, members: VarArray) -> VarDictionary {
        let rows: Vec<_> = members.iter_shared().map(|records| plain::table_mods(&records)).collect();
        let stamps = nml_core::mods::spell_stamps(&rows);
        let movement = stamps.movement.map_or_else(Variant::nil, |(advance, rush)| {
            vdict! { "advance" => advance, "rush" => rush }.to_variant()
        });
        let range = stamps.range.map_or_else(Variant::nil, |inches| inches.to_variant());
        vdict! { "movement" => &movement, "range" => &range }
    }

    /// Common fields arrive normalized by SpellsRegistry. Preserve the table's insertion order.
    #[func]
    fn spell_record(&self, fields: VarDictionary, used: bool, no_live_grant: bool, rules_epoch: i64) -> VarDictionary {
        let text = |k: &str| fields.get(k).map(|v| plain::text(&v)).unwrap_or_default();
        let mut d = VarDictionary::new();
        let Some(r) = nml_core::mods::spell_record(plain::table_mod(&fields), text("beneficiary"), text("duration"),
            used, no_live_grant, rules_epoch.max(0) as u32) else { return d; };
        let f = r.fields;
        d.set("spell", f.spell.as_str());
        d.set("hit_mod", f.hit_mod);
        d.set("def_mod", f.def_mod);
        d.set("casting_mod", f.casting_mod);
        d.set("morale_mod", f.morale_mod);
        d.set("range_in", f.range_in);
        d.set("advance_in", f.advance_in);
        d.set("rush_in", f.rush_in);
        if f.ap_mod != 0 { d.set("ap_mod", f.ap_mod); }   // only the AP once-record carries the key: older records stay identical
        d.set("grants_rule", f.grants_rule.as_str());
        d.set("scope", f.scope.as_str());
        d.set("beneficiary", r.beneficiary.as_str());
        d.set("duration", r.duration.as_str());
        if let Some(value) = r.used { d.set("used", value); }
        if r.no_live_grant { d.set("no_live_grant", true); }
        if fields.get("model").is_some_and(|v| plain::flag(&v)) { d.set("model", true); }
        d
    }

    /// Keep a slot for every record so the caller can update the original dictionaries.
    #[func]
    fn defensive_grants(&self, records: Variant, epoch: i64) -> VarDictionary {
        let rows = plain::any_array(&records).iter_shared().map(|v| {
            let d = v.try_to::<VarDictionary>().unwrap_or_default();
            let text = |k: &str| d.get(k).map(|v| plain::text(&v)).unwrap_or_default();
            (text("grants_rule"), text("duration"))
        }).collect::<Vec<_>>();
        let (attacked, regen) = nml_core::mods::defensive_grants(&rows, epoch.max(0) as u32);
        let pack = |v: Vec<usize>| v.into_iter().map(|i| i as i64).collect::<PackedInt64Array>();
        vdict! { "attacked" => &pack(attacked), "regen" => &pack(regen) }
    }

    #[func]
    fn spell_refreshed(&self, rec: VarDictionary, held: VarArray, rules_epoch: i64) -> bool {
        let records: Vec<_> = held.iter_shared().map(|v| mvcall::flat(&v)).collect();
        nml_core::mods::spell_refreshed(&mvcall::flat(&rec.to_variant()), &records, rules_epoch.max(0) as u32)
    }

    /// Whether `rec` already matches an unspent record the target holds (`mods::spell_already_active`).
    #[func]
    fn spell_already_active(&self, rec: VarDictionary, held: VarArray, rules_epoch: i64) -> bool {
        let records: Vec<_> = held.iter_shared().map(|v| mvcall::flat(&v)).collect();
        nml_core::mods::spell_already_active(&mvcall::flat(&rec.to_variant()), &records, rules_epoch.max(0) as u32)
    }

    /// The copies of `requested` (table records built from `step_activation`'s `beat_buffs_left`) still to land on a
    /// unit holding `held` (`mods::beat_buffs_to_land`), as indices into `requested`.
    #[func]
    fn beat_buffs_to_land(&self, requested: VarArray, held: VarArray, rules_epoch: i64) -> PackedInt64Array {
        let req: Vec<_> = requested.iter_shared().map(|v| mvcall::flat(&v)).collect();
        let got: Vec<_> = held.iter_shared().map(|v| mvcall::flat(&v)).collect();
        nml_core::mods::beat_buffs_to_land(&req, &got, rules_epoch.max(0) as u32)
            .into_iter().map(|i| i as i64).collect()
    }

    /// `AiSpell.mods_for`: the records one role reads, in order, as the very dictionaries handed in
    /// (`mods::table_matches`, the table's reading). `source` "spell" = the read serves a spell hit. An unknown role
    /// or a non-dictionary entry reads nothing.
    #[func]
    fn spell_mods_for(&self, records: Variant, role: GString, melee: bool, source: GString) -> VarArray {
        let mut out = VarArray::new();
        let Some(role) = nml_core::mods::table_role(&role.to_string()) else { return out };
        let spell = source == "spell";
        for v in plain::any_array(&records).iter_shared() {
            let Ok(d) = v.try_to::<VarDictionary>() else { continue };
            if nml_core::mods::table_matches(&plain::table_mod(&d), role, melee, spell) {
                out.push(&v);
            }
        }
        out
    }

    /// `SoloController.active_mod_net_of`: the net of a unit's live spell records (`mods::table_net`), the same effect
    /// once. `{"hit", "def", "morale"}` as ints, `{"range_in", "advance", "rush"}` as inches; a non-dictionary entry is
    /// skipped. The rule is the core's; this only converts.
    #[func]
    fn spell_net(&self, records: Variant) -> VarDictionary {
        let recs: Vec<_> = plain::any_array(&records).iter_shared()
            .filter_map(|v| v.try_to::<VarDictionary>().ok().map(|d| (plain::table_mod(&d), v)))
            .filter_map(|(m, v)| mvcall::flat(&v).as_object().cloned().map(|o| (m, o)))
            .collect();
        let n = nml_core::mods::table_net(&recs);
        vdict! { "hit" => n.hit, "def" => n.def, "morale" => n.morale, "range_in" => n.range_in as f64,
            "advance" => n.advance as f64, "rush" => n.rush as f64 }
    }

    /// Whether this human activation spends the chain's once-only speed records.
    #[func]
    fn spend_moved_speed_once(&self, current_round: i64, moved_round: i64) -> bool {
        nml_core::mods::spend_moved_speed_once(current_round, moved_round)
    }

    /// `_solo_spend_once_mods`'s pick as ORIGINAL record indices in spend order (`mods::spend_once_ids`).
    /// A non-dictionary entry keeps its slot as a default record, so the indices stay the table's.
    #[func]
    #[allow(clippy::too_many_arguments)] // the GDScript loop's exact signature; splitting it would un-mirror the table
    fn spend_once_ids(
        &self, records: Variant, roles: Variant, melee: bool, keep_spell: GString, attacking: bool,
        only: Variant, rules_epoch: i64,
    ) -> PackedInt64Array {
        let rows: Vec<nml_core::mods::TableMod> = plain::any_array(&records).iter_shared()
            .map(|v| match v.try_to::<VarDictionary>() {
                Ok(d) => plain::table_mod(&d),
                Err(_) => nml_core::mods::TableMod::default(),
            })
            .collect();
        let roles: Vec<String> = plain::any_array(&roles).iter_shared().map(|v| plain::text(&v)).collect();
        nml_core::mods::spend_once_ids(&rows, &roles, melee, &keep_spell.to_string(), attacking,
            &plain::table_mods(&only), rules_epoch.max(0) as u32)
            .into_iter().map(|i| i as i64).collect::<PackedInt64Array>()
    }

    /// `CoreActivation.land_late_once_records`' per-unit pick as ORIGINAL record indices (`mods::late_once_ids`):
    /// the once-records the capture `seen_h` did not hold, for the current handle `h`. `known` = the capture's
    /// signatures, `sigs` = the current records' signatures (`rec_sig`), `skip` = spells a cast placed.
    /// A non-dictionary entry keeps its slot as a default record, so the indices stay the table's.
    #[func]
    fn late_once_ids(
        &self, h: i64, seen_h: i64, known: Variant, records: Variant, sigs: Variant, skip: Variant,
    ) -> PackedInt64Array {
        let texts = |v: &Variant| -> Vec<String> { plain::any_array(v).iter_shared().map(|t| plain::text(&t)).collect() };
        let rows: Vec<nml_core::mods::TableMod> = plain::any_array(&records).iter_shared()
            .map(|v| v.try_to::<VarDictionary>().map(|d| plain::table_mod(&d)).unwrap_or_default())
            .collect();
        nml_core::mods::late_once_ids(h, seen_h, &texts(&known), &texts(&sigs), &rows, &texts(&skip))
            .into_iter().map(|i| i as i64).collect::<PackedInt64Array>()
    }

    /// Member IDs and rule lines in joined order. Preserve an absent recipient list vs an empty one.
    #[func]
    fn spell_live_grant(&self, record: VarDictionary, members: VarDictionary) -> VarDictionary {
        let r = plain::table_mod(&record);
        let blocked = record.get("no_live_grant").is_some_and(|v| plain::flag(&v));
        let rows: Vec<_> = members.iter_shared().map(|(id, rules)| {
            (plain::int(&id), rule_names(&plain::any_array(&rules)))
        }).collect();
        let Some(ids) = nml_core::mods::live_grant_targets(&r, blocked, &rows) else {
            return VarDictionary::new();
        };
        let mut granted_to = VarArray::new();
        for id in ids { granted_to.push(&id.to_variant()); }
        vdict! { "rule" => r.grants_rule.as_str(), "granted_to" => &granted_to }
    }

    /// The rule a landed marked-target spell (Coordinated Aggression, Ancestral Guidance) hands friendly attackers of the picked
    /// unit at `rules_epoch`, "" otherwise (`spell::marked_target_grant`): the table's record carries it as an attackers-side
    /// once-record in the grant's scope (`marked_target_scope`), the same record the core's cast places.
    #[func]
    fn marked_target_grant(&self, spell: GString, rules_epoch: i64) -> GString {
        GString::from(nml_core::spell::marked_target_grant(&spell.to_string(), rules_epoch.max(0) as u32))
    }

    /// Whether the core's own cast resolves a landed `effect_kind` spell at `rules_epoch` (`spell::tray_resolves_utility`): the
    /// table then writes no manual-application note for it.
    #[func]
    fn tray_resolves_utility(&self, spell: GString, effect_kind: GString, rules_epoch: i64) -> bool {
        nml_core::spell::tray_resolves_utility(&spell.to_string(), &effect_kind.to_string(), u32::try_from(rules_epoch).unwrap_or(0))
    }

    /// The attack a marked-target `grant` is read and spent by (`spell::mark_scope`): "melee" for Berserker Frenzy's mark,
    /// "shooting" for the others. The table's record takes it, so the core reads and spends the record as its own cast's.
    #[func]
    fn marked_target_scope(&self, grant: GString) -> GString {
        GString::from(nml_core::spell::mark_scope(&grant.to_string()))
    }

    /// The terrain a landed Cursed Stride / Summoned Vipers / Aura of Pestilence / Desert Storm makes the picked unit count as
    /// being in once at `rules_epoch`, "" otherwise (`spell::terrain_mark_of`): the table's record carries it as a once-grant.
    #[func]
    fn terrain_mark(&self, spell: GString, rules_epoch: i64) -> GString {
        GString::from(nml_core::spell::terrain_mark_of(&spell.to_string(), rules_epoch.max(0) as u32))
    }

    /// The own-weapon AP once-record a landed Corrode Weapons / Elemental Form / Psy-Emowerment leaves at `rules_epoch`
    /// (`spell::utility_ap_once`): `{ap_mod, scope}`, empty otherwise. The table's record takes its number from here.
    #[func]
    fn utility_ap_once(&self, spell: GString, rules_epoch: i64) -> VarDictionary {
        let mut d = VarDictionary::new();
        if let Some((ap, scope)) = nml_core::spell::utility_ap_once(&spell.to_string(), rules_epoch.max(0) as u32) {
            d.set("ap_mod", ap);
            d.set("scope", scope);
        }
        d
    }

    /// `AiSpell.bridge_flag_for`: the attack-profile flag a granted rule bridges onto, "" when none (`mods::bridge_flag`).
    #[func]
    fn spell_bridge_flag(&self, grant: GString) -> GString {
        GString::from(nml_core::mods::bridge_flag(&grant.to_string()))
    }

    /// `AiSpell.spell_facets`: what a damage spell's weapon-rule tokens grant at `rules_epoch` (`spell::spell_facets`; GF
    /// 3.6.1 p.2 AP(X), Bane, Blast(X), Deadly(X)), as the estimate's facet dictionary. Unknown tokens grant nothing.
    #[func]
    fn spell_facets(&self, weapon_rules: godot::builtin::AnyArray, rules_epoch: i64) -> VarDictionary {
        let epoch = u32::try_from(rules_epoch).unwrap_or(0);
        spellcall::facets_dict(&nml_core::spell::spell_facets(&any_rule_names(&weapon_rules), epoch))
    }

    /// `AiSpell.effective_ap`: a spell's AP against this defender, its conditional tokens included (`spell::effective_ap`).
    #[func]
    fn spell_effective_ap(&self, facets: VarDictionary, def_ctx: VarDictionary) -> i64 {
        nml_core::spell::effective_ap(&spellcall::facets_of(&facets), &spellcall::defender_of(&def_ctx))
    }

    /// `AiSpell.bane_window`: whether a spell has Bane against this defender and from which save roll its re-roll
    /// starts, `{"bane", "from"}` (`spell::bane_window`; `from` 6 = sixes only).
    #[func]
    fn spell_bane_window(&self, facets: VarDictionary, def_ctx: VarDictionary) -> VarDictionary {
        let (bane, from) = nml_core::spell::bane_window(&spellcall::facets_of(&facets), &spellcall::defender_of(&def_ctx));
        vdict! { "bane" => bane, "from" => from }
    }

    /// `AiSpell.attacker_grants_from_target`: the rules a target's records hand its attackers (`mods::table_grants_vs`).
    #[func]
    fn spell_grants_vs(&self, records: Variant) -> PackedStringArray {
        nml_core::mods::table_grants_vs(&plain::table_mods(&records)).into_iter().map(GString::from).collect()
    }

    /// `AiSpell.attacker_grant_source`: the record behind an attackers-side grant of `rule` (`mods::table_grant_source`).
    #[func]
    fn spell_grant_source(&self, records: Variant, rule: GString) -> GString {
        GString::from(nml_core::mods::table_grant_source(&plain::table_mods(&records), &rule.to_string()))
    }

    /// `AiSpell.granted_rules_of`: the rules an attacker's next attack carries from its own and its target's records
    /// (`mods::table_granted_rules`).
    #[func]
    fn spell_granted_rules(&self, own: Variant, target: Variant, shooting: bool) -> PackedStringArray {
        let (own, target) = (plain::table_mods(&own), plain::table_mods(&target));
        nml_core::mods::table_granted_rules(&own, &target, shooting).iter().map(GString::from).collect()
    }

    #[func]
    fn caster_rule_active(&self, caster: bool, group: bool, empty_book: bool, live_caster: bool, live_group: bool) -> bool {
        nml_core::spell::caster_rule_active(caster, group, empty_book, live_caster, live_group)
    }

    #[func]
    fn table_conduit(&self, rows: VarArray, epoch: i64) -> VarDictionary {
        let facts: Vec<_> = rows.iter_shared().map(|row| {
            let d = row.try_to::<VarDictionary>().unwrap_or_default();
            let params = d.get("params").and_then(|v| v.try_to::<VarDictionary>().ok()).unwrap_or_default();
            nml_core::sim::TableConduit {
                caster: plain::flag(&d.get("caster").unwrap_or_default()),
                alive: plain::int(&d.get("alive").unwrap_or_default()),
                reserve: plain::flag(&d.get("reserve").unwrap_or_default()),
                gap_in: d.get("gap_in").map(|v| plain::num(&v)).unwrap_or(f64::INFINITY),
                range_in: params.get("range_in").map(|v| plain::num(&v)).unwrap_or(12.0),
                shaken: plain::flag(&d.get("shaken").unwrap_or_default()),
                needs_steady: params.get("requires_not_shaken").map(|v| plain::flag(&v)).unwrap_or(true),
                casting_mod: params.get("casting_mod").map(|v| plain::int(&v)).unwrap_or(1),
                same: plain::flag(&d.get("same").unwrap_or_default()),
            }
        }).collect();
        let (source, skipped) = nml_core::sim::table_conduit(&facts, u32::try_from(epoch).unwrap_or(0));
        let (index, bonus) = source.map_or((-1, 0), |(i, bonus)| (i as i64, bonus));
        let shaken: PackedInt64Array = skipped.into_iter().map(|i| i as i64).collect();
        vdict! { "source" => index, "mod" => bonus, "shaken" => &shaken }
    }

    #[func]
    fn cast_sides(&self, owner: i64, solo: bool, human: i64, ai: i64, slots: PackedInt64Array) -> VarDictionary {
        let (own, opponents) = nml_core::spell::cast_sides(owner, solo.then_some((human, ai)), slots.as_slice());
        let mut foes = VarArray::new();
        for slot in opponents { foes.push(&slot.to_variant()); }
        vdict! { "own" => own, "foes" => &foes }
    }

    /// Keep the mechanical record and the token on the same duration.
    #[func]
    fn spell_duration(&self, text: GString, has_once: bool, once: bool, duration: GString) -> VarDictionary {
        let value = nml_core::spell::spell_duration(&text.to_string(), has_once.then_some(once), &duration.to_string());
        let mut out = VarDictionary::new();
        out.set("duration", value);
        out.set("once", value == "once");
        out
    }

    /// Pool indices into the supplied member walk. Only old sight checks call back into the table.
    /// The table calls los_blockers on this same instance, so do not borrow it across the callback.
    #[func(gd_self)]
    fn spell_lenders(
        _this: Gd<Self>, members: VarArray, exclude: i64, aura_in: f64, epoch: i64, sight: Callable,
    ) -> PackedInt64Array {
        let mut near = Vec::new();
        let rows: Vec<_> = members.iter_shared().map(|v| {
            let r = v.try_to::<VarDictionary>().unwrap_or_default();
            let flag = |k: &str| plain::flag(&r.get(k).unwrap_or_default());
            near.push(r.get("near").and_then(|v| v.try_to::<PackedFloat64Array>().ok()).unwrap_or_default().to_vec());
            nml_core::sim::SpellLender {
                id: plain::int(&r.get("id").unwrap_or_default()),
                tokens: plain::int(&r.get("tokens").unwrap_or_default()),
                d: plain::num(&r.get("d").unwrap_or_default()),
                gap: r.get("gap").map_or(f64::INFINITY, |v| plain::num(&v)),
                host_live: flag("host_live"), held: flag("held"), live: flag("live"),
                caster: flag("caster"), battery: flag("battery"), blocked: flag("blocked"), same: flag("same"),
                unit: plain::int(&r.get("of").unwrap_or_default()),
            }
        }).collect();
        nml_core::sim::spell_lenders(&rows, &near, exclude, aura_in, u32::try_from(epoch).unwrap_or(0), |i| {
            plain::flag(&sight.call(&[(i as i64).to_variant()]))
        }).into_iter().map(|i| i as i64).collect()
    }

    /// Defaults for callers without a per-caster registry value.
    #[func]
    fn spell_defaults(&self) -> VarDictionary {
        let mut defaults = VarDictionary::new();
        defaults.set("cast_target", nml_core::spell::CAST_BASE_TARGET);
        defaults.set("aura_in", nml_core::spell::CASTER_BOOST_AURA_IN);
        defaults
    }

    /// `AiSpell.cast_target`: the cast roll target after boost and interference tokens (`spell::cast_target`). A nil
    /// `base_target` is the core's own `spell::CAST_BASE_TARGET`; a caller's explicit value is used as given.
    #[func]
    fn spell_cast_target(&self, boost: i64, interference: i64, base_target: Variant) -> i64 {
        nml_core::spell::cast_target(cast_base(&base_target), boost, interference)
    }

    /// The price of a player's cast attempt (`spell::cast_price`): the caster's tokens left after paying `threshold`,
    /// or -1 when it holds fewer (the attempt is refused before any die).
    #[func]
    fn spell_cast_price(&self, tokens: i64, threshold: i64) -> i64 {
        nml_core::spell::cast_price(tokens, threshold).unwrap_or(-1)
    }

    /// The ordered draw of `total` spell tokens across the helpers' held counts (`spell::draw_aura_tokens`): one
    /// payment per helper in input order, 0 for a helper that pays nothing. GF / AoF 3.6.1 p.2 Caster(X).
    #[func]
    fn aura_token_draw(&self, held: PackedInt64Array, total: i64) -> PackedInt64Array {
        let takes = nml_core::spell::draw_aura_tokens(held.as_slice(), total);
        PackedInt64Array::from(&takes[..])
    }

    /// Number of spell tokens this utility spell drains at `rules_epoch` (`spell::token_drain_of`),
    /// or 0 when not a token-drain utility spell or below `EPOCH_168_SPELL_TOKEN_DRAIN`.
    #[func]
    fn spell_token_drain(&self, spell_name: GString, effect_kind: GString, rules_epoch: i64) -> i64 {
        nml_core::spell::token_drain_of(&spell_name.to_string(), &effect_kind.to_string(), u32::try_from(rules_epoch).unwrap_or(0))
    }

    /// `AiSpell.cast_success_chance`: the chance the cast roll meets that target (`combat::success_chance`).
    #[func]
    fn spell_cast_success_chance(&self, boost: i64, interference: i64, base_target: Variant) -> f64 {
        nml_core::combat::success_chance(nml_core::spell::cast_target(cast_base(&base_target), boost, interference))
    }

    /// `AiSpell.plan_interference`: the counter tokens worth spending on a cast of `effect_value` against `boost`, the
    /// caster's base target as the core's casting net (`spell::plan_interference`).
    #[func]
    fn spell_plan_interference(&self, effect_value: f64, available: i64, boost: i64, base_target: Variant) -> i64 {
        let base_target = cast_base(&base_target);
        nml_core::spell::plan_interference(effect_value, available, boost, nml_core::spell::CAST_BASE_TARGET - base_target)
    }

    /// GF 3.6.1 pp. 1–2 Caster(X): the ordered cast payment (`spell::cast_payment`) from the spell's actual
    /// `cost`, `threshold` (`lent` = its part paid by Spell Accumulators) and boost/interference payers at the requested or header epoch; answers `{"ok", "debits", "why"}`.
    #[func]
    fn cast_payment(&self, request: VarDictionary) -> VarDictionary {
        let reply = |ok: bool, debits: Vec<(String, i64)>, why: String| {
            let mut out = VarDictionary::new();
            out.set("ok", ok);
            out.set("debits", &debits.into_iter().map(|(k, n)| {
                let mut pair = VarArray::new();
                pair.push(&GString::from(&k));
                pair.push(n);
                pair.to_variant()
            }).collect::<VarArray>());
            out.set("why", &GString::from(&why));
            out
        };
        let num = |k: &str| request.get(k).map_or(0, |v| plain::int(&v));
        let (Some(tokens), Some(lent), Some(bs), Some(ins)) = (
            actcall::payers_of(request.get("tokens")),
            actcall::payers_of(request.get("lent")),
            actcall::payers_of(request.get("boost_sources")),
            actcall::payers_of(request.get("interference_sources")),
        ) else { return reply(false, Vec::new(), "tokens/sources is not a payer list".into()) };
        let caster = plain::text(&request.get("caster").unwrap_or_default());
        let rules_epoch = request.get("rules_epoch").map_or_else(
            || self.header.as_ref().map_or(nml_core::acts::CURRENT_RULES_EPOCH, |h| h.knobs.rules_epoch),
            |v| u32::try_from(plain::int(&v)).unwrap_or(0));
        match nml_core::spell::cast_payment(num("cost"), &caster, num("threshold"), &lent, num("boost"), &bs,
            num("interference"), &ins, rules_epoch, |key| tokens.iter().find(|(k, _)| k == key).map(|(_, n)| *n)) {
            Ok(debits) => reply(true, debits, String::new()),
            Err(err) => reply(false, Vec::new(), err.message(&plain::text(&request.get("spell").unwrap_or_default()), str::to_string)),
        }
    }

    // ------------------------------------------------------------ combat primitives --
    // The AI estimate's save-side numbers, asked of the core (`nml_core::combat`): each door calls the core function it
    // names. The defence folds use the summed-modifier reading (`DEF_FLOOR_SUMMED`): the estimate never floors a step.

    /// The chance one die meets `target`: a 6 always succeeds, a 1 always fails (`combat::success_chance`).
    #[func]
    fn combat_success_chance(&self, target: i64) -> f64 {
        nml_core::combat::success_chance(target)
    }

    /// Defense worsened by AP, the raw sum (`combat::save_target`); its one clamp is the reader's (the chance above).
    #[func]
    fn combat_save_target(&self, defense: i64, ap: i64) -> i64 {
        nml_core::combat::save_target(defense, ap)
    }

    /// How many `faces` succeed at `target`: a 6 always, a 1 never, 0 = no target (`dice::faces_to_hits`).
    #[func]
    fn combat_faces_to_hits(&self, faces: PackedInt64Array, target: i64) -> i64 {
        let faces: Vec<u8> = faces.as_slice().iter().map(|&f| f.clamp(0, 255) as u8).collect();
        nml_core::dice::faces_to_hits(&faces, target.clamp(0, 255) as u8) as i64
    }

    /// Defense after Shielded's +1 (`combat::shielded_defense` with the core's `SHIELDED_DEFENSE_BONUS`).
    #[func]
    fn combat_shielded_defense(&self, defense: i64, shielded: bool) -> i64 {
        let bonus = if shielded { nml_core::combat::SHIELDED_DEFENSE_BONUS } else { 0 };
        nml_core::combat::shielded_defense(defense, bonus, nml_core::unit::DEF_FLOOR_SUMMED)
    }

    /// Defense after Cover (`combat::covered_defense`).
    #[func]
    fn combat_covered_defense(&self, defense: i64, in_cover: bool) -> i64 {
        nml_core::combat::covered_defense(defense, in_cover, nml_core::unit::DEF_FLOOR_SUMMED)
    }

    /// Defense after the Guarded family's +1, `applies` = the caller's range gate (`combat::guarded_defense`).
    #[func]
    fn combat_guarded_defense(&self, defense: i64, applies: bool) -> i64 {
        nml_core::combat::guarded_defense(defense, applies, nml_core::unit::DEF_FLOOR_SUMMED)
    }

    /// Defense under Armor(X), best of the two (`combat::armored_defense`).
    #[func]
    fn combat_armored_defense(&self, defense: i64, armor_x: i64) -> i64 {
        nml_core::combat::armored_defense(defense, armor_x)
    }

    /// A hit's AP against a Fortified defender, min 0 (`combat::fortified_ap`).
    #[func]
    fn combat_fortified_ap(&self, ap: i64, is_fortified: bool) -> i64 {
        nml_core::combat::fortified_ap(ap, is_fortified)
    }

    /// Whether `alive` of `total` is at or below half strength (`combat::at_or_below_half`).
    #[func]
    fn combat_at_or_below_half(&self, alive: i64, total: i64) -> bool {
        nml_core::combat::at_or_below_half(alive, total)
    }

    /// A weapon group's attacks after casualties (`combat::effective_attacks`): the base attacks scaled by
    /// `alive` / `max_models`, GDScript's `round()` (half away from zero), never below 0, and the base unchanged
    /// when no maximum is known (`max_models <= 0`). The table asks it through `SoloController.effective_attacks`.
    #[func]
    fn combat_effective_attacks(&self, base_attacks: i64, alive: i64, max_models: i64) -> i64 {
        nml_core::combat::effective_attacks(base_attacks, alive, max_models)
    }

    /// How many living models' kits carry `weapon_name` (`sim::alive_bearers_of`); -1 when no loadout data.
    #[func]
    fn combat_alive_bearers_of(
        &self, weapon_name: GString, attacks_per_copy: i64, has_loadout: bool,
        alive_names: PackedStringArray, alive_attacks: PackedInt64Array,
    ) -> i64 {
        let owned: Vec<String> = alive_names.as_slice().iter().map(GString::to_string).collect();
        let pairs: Vec<(&str, i64)> = owned.iter().zip(alive_attacks.as_slice()).map(|(n, &a)| (n.as_str(), a)).collect();
        nml_core::sim::alive_bearers_of(&weapon_name.to_string(), attacks_per_copy, has_loadout, &pairs)
    }

    // The AI estimate's to-hit side and reach, asked of the core the same way.

    /// A to-hit target under a net roll modifier, bounded to 2..6 (`combat::modified_hit_target`); `roll_mod` 0 reads a
    /// running sum (a save too) the way the player sees it.
    #[func]
    fn combat_modified_hit_target(&self, base_target: i64, roll_mod: i64) -> i64 {
        nml_core::combat::modified_hit_target(base_target, roll_mod)
    }

    /// The net to-hit modifier of a shot (`combat::shooting_hit_modifier`, its arguments in its order).
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn combat_shooting_hit_modifier(
        &self,
        dist_in: f64,
        attacker_artillery: bool,
        target_stealth: bool,
        target_artillery: bool,
        target_evasive: bool,
        shot_hit_bonus: i64,
        shot_hit_bonus_over9: i64,
        stealth_alias_penalty: i64,
        stealth_alias_over_in: f64,
        artillery_shooter_hit_bonus: i64,
        artillery_target_hit_penalty: i64,
    ) -> i64 {
        nml_core::combat::shooting_hit_modifier(
            dist_in,
            attacker_artillery,
            target_stealth,
            target_artillery,
            target_evasive,
            shot_hit_bonus,
            shot_hit_bonus_over9,
            stealth_alias_penalty,
            stealth_alias_over_in,
            artillery_shooter_hit_bonus,
            artillery_target_hit_penalty,
        )
    }

    /// The net to-hit modifier of a melee strike (`combat::melee_hit_modifier`, its arguments in its order).
    #[func]
    fn combat_melee_hit_modifier(
        &self,
        target_evasive: bool,
        target_melee_evasion: bool,
        stealth_alias_penalty: i64,
        stealth_alias_over_in: f64,
        stealth_alias_applies_charged: bool,
        charge_from_in: f64,
    ) -> i64 {
        nml_core::combat::melee_hit_modifier(
            target_evasive,
            target_melee_evasion,
            stealth_alias_penalty,
            stealth_alias_over_in,
            stealth_alias_applies_charged,
            charge_from_in,
        )
    }

    /// A charging Thrust weapon's to-hit target (`combat::thrust_to_hit`), unclamped: the summed reading.
    #[func]
    fn combat_thrust_to_hit(&self, quality: i64, is_charging: bool) -> i64 {
        nml_core::combat::thrust_to_hit(quality, is_charging, nml_core::unit::DEF_FLOOR_SUMMED)
    }

    /// Whether a weapon with `rules` ignores the target's positive Defense modifiers at `rules_epoch` (`dice::pierce_ignores_of`).
    #[func]
    fn combat_pierce_ignores(&self, rules: PackedStringArray, rules_epoch: i64) -> bool {
        let rules: Vec<String> = rules.as_slice().iter().map(GString::to_string).collect();
        nml_core::dice::pierce_ignores_of(&rules, u32::try_from(rules_epoch).unwrap_or(0))
    }

    /// A reach after a Shrouding-family cut, never below `floor_in` and never lengthened (`combat::shrouded_reach`).
    #[func]
    fn combat_shrouded_reach(&self, reach_in: f64, penalty_in: f64, floor_in: f64) -> f64 {
        nml_core::combat::shrouded_reach(reach_in, penalty_in, floor_in)
    }

    #[func]
    fn profile_waives_sight(&self, indirect: bool, waiver: bool, own_grant: bool, target_grant: bool) -> bool {
        nml_core::sim::profile_waives_sight(indirect, waiver, own_grant, target_grant)
    }

    /// The nearest living-model gap from a point in inches (`geom::nearest_model_gap_in`), INF when no positions.
    #[func]
    fn nearest_model_gap_in(&self, positions: PackedVector3Array, point: Vector3) -> f64 {
        let ps: Vec<[f64; 3]> = positions.as_slice().iter().map(|p| [p.x as f64, p.y as f64, p.z as f64]).collect();
        nml_core::geom::nearest_model_gap_in(&ps, [point.x as f64, point.y as f64, point.z as f64])
    }

    /// Per-profile scaled attacks and silence cause (`sim::count_living_bearers` + `sim::bearer_scaled_attacks_report`).
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn combat_scaled_attacks_report(
        &self, attacks: i64, count: i64, sighted: i64, max_models: i64, weapon_name: GString,
        has_loadout: bool, alive_names: PackedStringArray, alive_attacks: PackedInt64Array,
    ) -> VarDictionary {
        let owned: Vec<String> = alive_names.as_slice().iter().map(GString::to_string).collect();
        let pairs: Vec<(&str, i64)> = owned.iter().zip(alive_attacks.as_slice()).map(|(n, &a)| (n.as_str(), a)).collect();
        let living = nml_core::sim::count_living_bearers(&weapon_name.to_string(), attacks, count, has_loadout, &pairs);
        let rep = nml_core::sim::bearer_scaled_attacks_report(attacks, count, max_models, sighted, living);
        let mut d = VarDictionary::new();
        d.set("attacks", rep.attacks);
        d.set("silence", rep.silence.code());
        d.set("bearers", rep.bearers);
        d
    }

    // ------------------------------------------------------------ combat rule numbers --
    // The rule numbers the table and the AI estimate read, each the core constant or helper it names
    // (`nml_core::combat`): one typed door per number, so a caller never carries its own copy.

    /// The over-9" range gate of Stealth / Relentless / Guarded / Versatile Attack (`combat::LONG_RANGE_IN`).
    #[func]
    fn combat_long_range_in(&self) -> f64 {
        nml_core::combat::LONG_RANGE_IN
    }

    /// The pre-charge gap a charge's range gate measures against: 6" from `EPOCH_73_V36`, 9" below (`combat::charge_gate_in`).
    #[func]
    fn combat_charge_gate_in(&self, rules_epoch: i64) -> f64 {
        nml_core::combat::charge_gate_in(u32::try_from(rules_epoch).unwrap_or(0))
    }

    /// The Guarded family's charge band: 6" from `EPOCH_73_V36`, 0.0 below (`combat::charge_over_in`).
    #[func]
    fn combat_charge_over_in(&self, rules_epoch: i64) -> f64 {
        nml_core::combat::charge_over_in(u32::try_from(rules_epoch).unwrap_or(0))
    }

    /// A charging Thrust weapon's AP(+1) (`combat::THRUST_AP_BONUS`).
    #[func]
    fn combat_thrust_ap_bonus(&self) -> i64 {
        nml_core::combat::THRUST_AP_BONUS
    }

    /// Rending's AP(+4) on unmodified sixes (`combat::RENDING_AP_BONUS`).
    #[func]
    fn combat_rending_ap_bonus(&self) -> i64 {
        nml_core::combat::RENDING_AP_BONUS
    }

    /// Artillery's own +1 to hit (`combat::ARTILLERY_SHOOTER_HIT_BONUS`).
    #[func]
    fn combat_artillery_shooter_hit_bonus(&self) -> i64 {
        nml_core::combat::ARTILLERY_SHOOTER_HIT_BONUS
    }

    /// The -2 to hit against an Artillery target (`combat::ARTILLERY_TARGET_HIT_PENALTY`).
    #[func]
    fn combat_artillery_target_hit_penalty(&self) -> i64 {
        nml_core::combat::ARTILLERY_TARGET_HIT_PENALTY
    }

    /// The Impact die target, 2+ (`combat::IMPACT_HIT_TARGET`).
    #[func]
    fn combat_impact_hit_target(&self) -> i64 {
        nml_core::combat::IMPACT_HIT_TARGET
    }

    /// The Ravage die target, 6+ (`combat::RAVAGE_WOUND_TARGET`).
    #[func]
    fn combat_ravage_wound_target(&self) -> i64 {
        nml_core::combat::RAVAGE_WOUND_TARGET
    }

    /// The unmodified six (`combat::UNMODIFIED_SIX`).
    #[func]
    fn combat_unmodified_six(&self) -> i64 {
        nml_core::combat::UNMODIFIED_SIX
    }

    /// Ranged Shrouding's -6" range (`combat::SHROUD_RANGE_PENALTY_IN`).
    #[func]
    fn combat_shroud_range_penalty_in(&self) -> f64 {
        nml_core::combat::SHROUD_RANGE_PENALTY_IN
    }

    /// Melee Shrouding's -3" charge (`combat::SHROUD_CHARGE_PENALTY_IN`).
    #[func]
    fn combat_shroud_charge_penalty_in(&self) -> f64 {
        nml_core::combat::SHROUD_CHARGE_PENALTY_IN
    }

    /// The Shrouding family's 6" floor (`combat::SHROUD_FLOOR_IN`).
    #[func]
    fn combat_shroud_floor_in(&self) -> f64 {
        nml_core::combat::SHROUD_FLOOR_IN
    }

    /// Banner's +1 to morale test rolls (`combat::BANNER_MORALE_BONUS`).
    #[func]
    fn combat_banner_morale_bonus(&self) -> i64 {
        nml_core::combat::BANNER_MORALE_BONUS
    }

    /// Musician's +1" on move actions (`sim::MUSICIAN_MOVE_IN`).
    #[func]
    fn combat_musician_move_bonus_in(&self) -> f64 {
        nml_core::sim::MUSICIAN_MOVE_IN
    }

    /// The bearer's live rule names and the Musician row selected by the current book and epoch.
    #[func]
    fn musician_bearer_bonus_in(&self, rules: VarArray, book_empty: bool, row: VarDictionary) -> f64 {
        let entry = nml_core::rules::Entry {
            primitive: row.get("primitive").and_then(|v| v.try_to::<GString>().ok()).map(|s| s.to_string()),
            params: mvcall::flat(&row.get("params").unwrap_or_default()),
            ..Default::default()
        };
        nml_core::unit::musician_move_bonus_in(&rule_names(&rules), book_empty, &entry)
    }

    /// Reanimation preflight on the live host and its attached heroes, before capture.
    #[func]
    fn reanimation_start_candidate(&self, lines: VarArray, book_empty: bool, mapped: bool) -> bool {
        nml_core::activation::reanimation_start_candidate(&rule_strings(&lines), book_empty, mapped)
    }

    /// The Reanimation activation-start once-per-round gate (`nml_core::activation::reanimation_round_open`):
    /// `false` when the unit's `reanimated_round` stamp already names `current_round` (it rolled or was skipped
    /// this round, so the start is closed). The table passes the stamp and round it reads; no board or session
    /// needed. Reads only.
    #[func]
    fn reanimation_round_open(&self, reanimated_round: i64, current_round: i64) -> bool {
        nml_core::activation::reanimation_round_open(reanimated_round, current_round)
    }

    /// The Battleborn-family recovery target, 4+ (`combat::BATTLEBORN_RECOVER_TARGET`).
    #[func]
    fn combat_battleborn_recover_target(&self) -> i64 {
        nml_core::combat::BATTLEBORN_RECOVER_TARGET
    }

    /// Impact dice of a charge: X per charging model minus the cut, never negative (`combat::impact_total_dice`).
    #[func]
    fn combat_impact_total_dice(&self, impact_x: i64, charging_models: i64, counter_models: i64) -> i64 {
        nml_core::combat::impact_total_dice(impact_x, charging_models, counter_models)
    }

    /// Reliable's Quality 2+ (`combat::reliable_quality`).
    #[func]
    fn combat_reliable_quality(&self, quality: i64, is_reliable: bool) -> i64 {
        nml_core::combat::reliable_quality(quality, is_reliable)
    }

    /// Deadly(X)'s multiplier, capped at the target's Tough (1 without) (`combat::deadly_multiplier`).
    #[func]
    fn combat_deadly_multiplier(&self, deadly_x: i64, target_tough: i64) -> i64 {
        nml_core::combat::deadly_multiplier(deadly_x, target_tough)
    }

    /// The expected wounds one unsaved Deadly(X) wound deals against the Regeneration family (`combat::deadly_regen_dealt`).
    #[func]
    fn combat_deadly_regen_dealt(&self, deadly_x: i64, target_tough: i64, keep: f64) -> f64 {
        nml_core::combat::deadly_regen_dealt(deadly_x, target_tough, keep)
    }

    /// Stamps the table's weapon `profiles` (dictionaries with `name`, `range`, `attacks`, `count`, `rules`) of the unit
    /// `unit_profile` (the table's profile dictionary) with the conditional-AP specs the core stamps on the same weapons
    /// at `rules_epoch` (`UnitStatic::build_for`, built from these profiles): `cond_ap` (spec dictionaries, only when the
    /// core stamps one) and `on6_ap` (only when above 0). A profile is matched by name and rule list, ranged (`range` > 0)
    /// in the core's shooting set, else in its melee set.
    #[func]
    fn combat_cond_ap_stamp(&mut self, unit_profile: VarDictionary, profiles: VarArray, rules_epoch: i64) {
        let root = self.root();
        let reg = self.reg.get_or_insert_with(|| Registries::new(&root));
        let mut p = crate::plain::profile_of(&unit_profile);
        let table: Vec<VarDictionary> = profiles.iter_shared().filter_map(|v| v.try_to::<VarDictionary>().ok()).collect();
        let key = |d: &VarDictionary| -> (String, i64, Vec<String>) {
            let rules = d.get("rules").map(|r| crate::plain::any_array(&r)).unwrap_or_default();
            (d.get("name").map(|n| crate::plain::text(&n)).unwrap_or_default(),
                d.get("range").map(|r| crate::plain::int(&r)).unwrap_or(0),
                rules.iter_shared().map(|r| crate::plain::text(&r)).collect())
        };
        p.weapons = table.iter().map(|d| {
            let (name, range, rules) = key(d);
            let attacks = d.get("attacks").map(|a| crate::plain::int(&a)).unwrap_or(0);
            nml_core::state::Weapon { name, range: range as f64, attacks: attacks.max(1), count: 1, ap: 0, rules }
        }).collect();
        let st = UnitStatic::build_for(reg, &p, u32::try_from(rules_epoch).unwrap_or(0));
        for mut d in table {
            let (name, range, rules) = key(&d);
            let set = if range > 0 { &st.shoot } else { &st.melee };
            let Some(sp) = set.iter().find(|sp| sp.name == name && sp.rules == rules) else { continue };
            if !sp.cond_ap.is_empty() {
                let specs: VarArray = sp.cond_ap.iter().map(|c| cond_ap_out(c).to_variant()).collect();
                d.set("cond_ap", &specs);
            }
            if sp.on6_ap > 0 {
                d.set("on6_ap", sp.on6_ap);
            }
        }
    }

    /// The extra AP the conditional-AP `spec` (a `cond_ap` entry stamped above) grants against the target
    /// (`combat::conditional_ap_bonus_vs`). `target` may carry `weapon_range_in`, `held`, `above_half_strength`,
    /// `shaken_or_fatigued`, `near_terrain` and `attacker_closest`; an absent key reads 0 / false.
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn combat_conditional_ap_bonus(&self, spec: VarDictionary, target_tough: i64, target_defense: i64, is_charging: bool,
            dist_in: f64, melee: bool, target: VarDictionary) -> i64 {
        let t = cond_target_of(target_tough, target_defense, &target);
        nml_core::combat::conditional_ap_bonus_vs(&cond_ap_of(&spec), &t, is_charging, dist_in, melee)
    }

    /// Whether the target condition `condition` at `threshold` holds (`combat::cond_met`, the spec carrying no range
    /// knobs): the save re-roll window's test. `target` as for `combat_conditional_ap_bonus`.
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn combat_cond_met(&self, condition: GString, threshold: i64, target_tough: i64, target_defense: i64,
            is_charging: bool, dist_in: f64, melee: bool, target: VarDictionary) -> bool {
        let c = nml_core::unit::CondAp { condition: condition.to_string(), threshold, ..Default::default() };
        nml_core::combat::cond_met(&c, &cond_target_of(target_tough, target_defense, &target), is_charging, dist_in, melee)
    }

    // ------------------------------------------------------------ weapon profiles --
    // The table's weapon profiles (`AiShooting`), built by the core (`unit::table_profiles`, `unit::rules_have`,
    // `unit::rules_rating`). A weapon is an OPRWeapon or a dictionary with `name`, `range_value`, `attacks`, `count` and
    // `special_rules`; an absent field reads "Weapon", 0, 1, 1 and no rules.

    /// The profiles of `weapons`: `list` 0 = the ranged weapons reaching `dist_in`, 1 = melee, 2 = strafing. Each is the
    /// table's profile dictionary (`name`, `attacks`, `count`, `ap`, the rule flags and ratings, `range`, `rules`, and
    /// `printed_range` on an Assault weapon's melee copy); `rules` is the first weapon's own rule array. `weapons` is any
    /// array, typed or not (a unit's `Array[OPRWeapon]` arrives typed).
    #[func]
    fn weapon_profiles(&self, weapons: Variant, list: i64, dist_in: f64, rules_epoch: i64) -> VarArray {
        let src: Vec<(nml_core::state::Weapon, Variant)> =
            plain::any_array(&weapons).iter_shared().map(|w| weapon_of(&w)).collect();
        let plain: Vec<nml_core::state::Weapon> = src.iter().map(|(w, _)| w.clone()).collect();
        let list = match list {
            0 => nml_core::unit::TableList::Ranged { dist_in },
            1 => nml_core::unit::TableList::Melee,
            _ => nml_core::unit::TableList::Strafing,
        };
        nml_core::unit::table_profiles(&plain, list, u32::try_from(rules_epoch).unwrap_or(0)).iter()
            .map(|(i, p)| table_profile_out(p, &src[*i].1).to_variant()).collect()
    }

    /// Whether `weapon` carries the rule `rule`, exact name or its parametrised form (`unit::rules_have`).
    #[func]
    fn weapon_has_rule(&self, weapon: Variant, rule: GString) -> bool {
        nml_core::unit::rules_have(&rule_strings(&weapon_rules(&weapon)), &rule.to_string())
    }

    /// X of `weapon`'s rule "`rule`(X)", 0 when absent (`unit::rules_rating`).
    #[func]
    fn weapon_rating(&self, weapon: Variant, rule: GString) -> i64 {
        nml_core::unit::rules_rating(&rule_strings(&weapon_rules(&weapon)), &rule.to_string())
    }

    /// Indices of the original drop rows to stamp, before resolving crossings.
    #[func]
    fn human_drop_stamps(&self, inches: PackedFloat64Array, placement: bool) -> VarDictionary {
        let rows = nml_core::sim::human_drop_stamps(inches.as_slice(), placement);
        let indices = PackedInt64Array::from(rows.as_deref().unwrap_or_default());
        vdict! { "placement" => rows.is_none(), "indices" => &indices }
    }

    /// Whether a human drag qualifies for move-through Strafing (`sim::human_strafe_drop_open`: `EPOCH_73_V36`, non-AI, > 0.1").
    #[func]
    fn human_strafe_drop_open(&self, rules_epoch: i64, inches: f64, is_ai: bool) -> bool {
        nml_core::sim::human_strafe_drop_open(u32::try_from(rules_epoch).unwrap_or(0), inches, is_ai)
    }

    /// Strafing / Crossing Strike eligibility and nearest-crossed-target pick (`sim::strafing_pick`).
    #[func]
    #[allow(clippy::too_many_arguments)]
    fn strafing_pick(
        &self, strafe_round: i64, current_round: i64, weapons: Variant, rules_epoch: i64,
        unit_centre: Vector3, trails: VarArray, enemies: VarArray,
    ) -> VarDictionary {
        let plain_weapons: Vec<nml_core::state::Weapon> = plain::any_array(&weapons).iter_shared().map(|w| weapon_of(&w).0).collect();
        let mut legs: Vec<([f64; 2], [f64; 2])> = Vec::new();
        for t in trails.iter_shared() {
            let pts: Vec<Vector3> = plain::any_array(&t).iter_shared().filter_map(|p| p.try_to::<Vector3>().ok()).collect();
            legs.extend(pts.windows(2).map(|p| ([p[0].x as f64, p[0].z as f64], [p[1].x as f64, p[1].z as f64])));
        }
        let enemy_rows: Vec<nml_core::sim::StrafeEnemy> = enemies.iter_shared().map(|e| {
            let d = e.try_to::<VarDictionary>().unwrap_or_default();
            let c = d.get("centre").and_then(|v| v.try_to::<Vector3>().ok()).unwrap_or(Vector3::ZERO);
            let flat = d.get("discs").and_then(|v| v.try_to::<PackedFloat64Array>().ok()).unwrap_or_default();
            nml_core::sim::StrafeEnemy {
                alive: d.get("alive").and_then(|v| v.try_to::<bool>().ok()).unwrap_or(false),
                in_reserve: d.get("in_reserve").and_then(|v| v.try_to::<bool>().ok()).unwrap_or(false),
                attached: d.get("attached").and_then(|v| v.try_to::<bool>().ok()).unwrap_or(false),
                supported: d.get("supported").and_then(|v| v.try_to::<bool>().ok()).unwrap_or(false),
                centre_xz: [c.x as f64, c.z as f64],
                discs: flat.as_slice().as_chunks::<3>().0.to_vec(),
            }
        }).collect();
        let receipt = nml_core::sim::strafing_pick(strafe_round, current_round, &plain_weapons,
            u32::try_from(rules_epoch).unwrap_or(0), [unit_centre.x as f64, unit_centre.z as f64], &legs, &enemy_rows);
        let mut out = VarDictionary::new();
        out.set("ok", receipt.pick.is_some());
        out.set("spent_round", receipt.spent_round);
        if let Some(pick) = receipt.pick {
            out.set("target_index", pick.target_index as i64); out.set("rule_name", pick.rule_name);
            out.set("strafe_round", pick.strafe_round); out.set("unsupported_target", pick.unsupported_target);
            out.set("crossed", &PackedInt64Array::from_iter(pick.crossed.iter().map(|&i| i as i64)));
        }
        out
    }

    #[func]
    fn live_handles(&self) -> i64 {
        self.slab.iter().filter(|s| s.is_some()).count() as i64
    }

    // ------------------------------------------------------------ internals --

    /// A deployment door's body: an error or a panic leaves an empty dictionary and `last_error()` (fail closed).
    fn deploy_call(&mut self, name: &str, f: impl FnOnce() -> Result<VarDictionary, String>) -> VarDictionary {
        self.last_error.clear();
        match std::panic::catch_unwind(std::panic::AssertUnwindSafe(f)) {
            Ok(Ok(d)) => d,
            Ok(Err(e)) => {
                self.last_error = e;
                VarDictionary::new()
            }
            Err(_) => {
                self.last_error = format!("panic inside {name}");
                VarDictionary::new()
            }
        }
    }

    /// The body of `plan_with_rollout`, in `Result` form so every decline is one
    /// `?` and the public wrapper owns the marshalling of the failure.
    fn plan_inner(
        &mut self,
        plain: &VarDictionary,
        player: i64,
        statics: &VarDictionary,
        sig: i64,
    ) -> Result<VarDictionary, String> {
        // BEFORE the header borrow: `seams_now` needs `&mut self`, and the path
        // seam has to reach `plan_with_rollout` through the KNOBS, which is
        // where `plan.rs` reads its three seams from.
        let path_seam = self.seams_now().path;
        let keys = plain::unit_keys(plain);
        // NML-1073 M2-5b: the profile table THIS activation reads. The per-unit
        // `prof` blocks the seam stamps carry every field a live game rewrites
        // (a fallen hero's inherited rules above all), so the search is handed
        // the reading of the moment, not the deployment one.
        let effective = {
            let h = self
                .header
                .as_mut()
                .ok_or_else(|| "set_game_header has not been called".to_string())?;
            if h.roster.is_none() || h.keys != keys {
                let r = plain::roster_of_keys(&keys, &h.profiles)?;
                h.keys = keys;
                h.roster = Some(Rc::new(r));
            }
            let dyns = plain::dyn_profiles(plain);
            h.pcache.effective(h.roster.as_ref().unwrap(), &dyns)
        };
        let root = self.root();
        if self.reg.is_none() {
            self.reg = Some(Registries::new(&root));
        }
        let unit_statics = {
            let reg = self.reg.as_mut().unwrap();
            self.scache.get(reg, &effective)
        };
        let h = self.header.as_ref().unwrap();
        let cap = plain::build_state(
            plain,
            Rc::clone(&effective),
            Rc::clone(h.roster.as_ref().unwrap()),
            h.knobs.rules_epoch,
        )?;
        for d in &cap.dropped {
            if !self.dropped.iter().any(|x| x == d) {
                self.dropped.push(d.clone());
            }
        }
        let act = act_statics_of(statics);
        let mut knobs = h.knobs;
        knobs.seam_path = knobs.seam_path || path_seam;
        #[cfg(feature = "onnx-tract")]
        if let Some(loaded) = self.onnx.as_ref() {
            // ONNX precedence: an in-process brain is loaded only when no working
            // developer URL displaced the shipped bytes (set_game_header); it answers the leaves.
            let (brain, _sha) = loaded.as_ref().map_err(Clone::clone)?;
            let (pick, run) = plan_with_onnx(&cap.state, &h.terrain, &unit_statics, &knobs, &act,
                player, Some(sig), &root, brain).map_err(|u| format!("{u:?}"))?;
            let mut out = pick_out(&pick, &cap, sig);
            let mut info = VarDictionary::new();
            info.set("name", &GString::from(run.name.as_str()));
            info.set("hash", &GString::from(run.hash.as_str()));
            info.set("batches", run.batches as i64);
            info.set("batch_us", run.batch_us as i64);
            out.set("brain", &info);
            return Ok(out);
        }
        let client = self.brain.as_ref().map(Result::as_ref).transpose()?;
        let hook = client.map(|client| brain::Hook {
            client, statics: &unit_statics, terrain: &h.terrain,
            rows: std::cell::RefCell::new(nml_core::rows::RowEncoder::new(&root)),
            hero_attach: knobs.hero_attach, opener_seat: act.opener_seat,
        });
        let before = client.map(|c| (c.batches.get(), c.micros.get()));
        let pick = nml_core::plan::plan_with_leaf_value(
            &cap.state,
            &h.terrain,
            &unit_statics,
            &knobs,
            &act,
            player,
            Some(sig),
            hook.as_ref().map(|h| h as &dyn nml_core::plan::LeafValue),
            client.map_or(0.0, |c| c.weight),
        )
        .map_err(|u| format!("{u:?}"))?;
        let mut out = pick_out(&pick, &cap, sig);
        if let (Some(client), Some((batches, micros))) = (client, before) {
            if client.batches.get() == batches {
                return Err("LeafValueBridge(NotConsumed)".into());
            }
            let mut info = VarDictionary::new();
            info.set("name", &GString::from(client.identity["name"].as_str().unwrap()));
            info.set("hash", &GString::from(client.identity["hash"].as_str().unwrap()));
            info.set("batches", (client.batches.get() - batches) as i64);
            info.set("batch_us", (client.micros.get() - micros) as i64);
            out.set("brain", &info);
        }
        Ok(out)
    }

    /// The body of `doctrine_place` in `Result` form — the marshalling is
    /// `mvcall::flat`, the same Variant -> serde_json reader the move seam
    /// uses (mvcall.rs:33), so the doctrine sees byte-identical Values from
    /// both seams.
    fn doctrine_place_inner(
        &mut self,
        terrain: &Variant,
        mode: &GString,
        armies: &VarArray,
        count: i64,
        style: &VarDictionary,
        table_w_in: f64,
        table_d_in: f64,
    ) -> Result<VarDictionary, String> {
        if count > 5 {
            return Err(format!(
                "count must be <= 5 (d3+2 is the mission ceiling; the search tree is 8^count), got {count}"
            ));
        }
        if count < 0 {
            return Err(format!("count must be >= 0 — a drawn marker count, got {count}"));
        }
        if armies.len() != 2 {
            return Err(format!(
                "armies must be the pair [army_a, army_b] of profile dicts, got {} entries",
                armies.len()
            ));
        }
        let pair: Vec<serde_json::Value> = armies.iter_shared().map(|v| mvcall::flat(&v)).collect();
        let style_value = mvcall::flat(&style.to_variant());
        let t = if terrain.get_type() == VariantType::NIL {
            Terrain::absent()
        } else {
            match terrain.try_to::<VarDictionary>() {
                Ok(d) => Terrain::build(&plain::terrain_of(&d)),
                Err(_) => return Err("terrain must be a Dictionary or null".to_string()),
            }
        };
        let placed = nml_core::doctrine_place(
            mode.to_string().as_str(),
            &pair[0],
            &pair[1],
            &style_value,
            &nml_core::objectives::Cells::from_terrain(&t),
            count as usize,
            table_w_in,
            table_d_in,
        )?;
        let mut out = VarDictionary::new();
        out.set("mode", mode);
        let mut positions = VarArray::new();
        for &(x, z) in &placed.cells {
            let mut cell = VarArray::new();
            cell.push(&x.to_variant());
            cell.push(&z.to_variant());
            positions.push(&cell.to_variant());
        }
        out.set("positions", &positions);
        out.set("swept", placed.swept as i64);
        Ok(out)
    }

    fn seams_now(&mut self) -> Seams {
        if self.seams.is_none() {
            // battle_sim.gd:38-43 — cast: "1"/"on", anything else is off.
            let on = |k: &str| {
                matches!(std::env::var(k).unwrap_or_default().as_str(), "1" | "on")
            };
            // battle_sim.gd:26-31 — spacing (NML-1073 S3): default ON, "0"/"off"
            // (case-insensitive) opts out.
            let spacing_off = |k: &str| {
                matches!(std::env::var(k).unwrap_or_default().to_lowercase().as_str(), "0" | "off")
            };
            self.seams = Some(Seams {
                spacing: !spacing_off("NML_SIM_SPACING"),
                cast: on("NML_SIM_CAST"),
                // NML-1073 M4-7. Read ONCE, here, like its two siblings.
                path: on("NML_SIM_PATH"),
                // NML-1073 M5 D1-B4b/BUG-3. Not read from the environment here:
                // `plan_inner` takes `hero_attach` off the HEADER knobs (which
                // `act_recorder.gd` stamps from `BattleSim.hero_fold_enabled()`),
                // so the seat's own knob decides. This struct only supplies
                // `path` to the planner; the two below are inert for it.
                hero_attach: false,
                // NML-1073 M5 D5-1 — same reasoning: a header knob, not an env one.
                charge_landing: false,
                // NML-1157 — likewise a header knob: `plan_inner` takes it off
                // the header the way it takes `hero_attach`.
                hero_last: false,
                cast_fold: false,
                // NML-1073 M5 D6a-B4, same reasoning: `sighting` rides the
                // HEADER knobs into the tray resolver and is inert here.
                sighting: false,
                // NML-1073 M5 D5-2 — likewise. The in-game `BattleSim` keeps its
                // rigid imagination; only the trainer's header turns this on.
                movement: false,
                move_rigid: false,
                // D1-B8: inert without a tray — this seat resolves expected values.
                no_dangerous: false,
                // D5-4: inert — this seat never turns `hero_attach` on.
                no_engage_fold: false,
                // NML-1160 — a header knob, not an env one, and inert in-game:
                // `BattleSim.capture` already fills the per-unit `los` rows.
                los_model: false,
                // W2 S0 — a header-only knob for the trainer, inert in-game.
                melee_reach: false,
                // W1 and every seam added after it: the SHIPPED table plays the
                // crate's defaults.
                ..Seams::default()
            });
        }
        self.seams.unwrap()
    }

    /// The seams the planner plays this game with: `plan::seams_of` over the HEADER's knobs, with the path seam OR-ed in
    /// exactly as `plan_inner` does — the rules epoch, `tray_exact`, and every rule switch the table stamps
    /// (`dangerous_end_morale`, `range_by_base_edge`, `sighting`, `hero_attach`, `bands_prefolded`, ...). Without a header
    /// `seams_now()` (epoch 0, `capture_plain`'s reading). What `resolve` hands the core, and `seams_for_step`'s base.
    fn seams_at_header_epoch(&mut self) -> Seams {
        let path = self.seams_now().path;
        match self.header.as_ref() {
            Some(h) => Seams { path: h.knobs.seam_path || path, ..nml_core::plan::seams_of(&h.knobs) },
            None => self.seams_now(),
        }
    }

    /// The table's activation step path (`step_activation`, `check_move`, `move_allowance`): the header epoch's seams
    /// with the moving shot ON — at the table a unit that advanced may still shoot — and the table's sight: each model
    /// fires only with its own line of sight (`sighting`), and free shelf pieces block it too (`shelf_sight`), as
    /// `main._solo_sighted_count` reads the board (review B2). `resolve` keeps the planner's reading. The joined-hero fold
    /// (`hero_attach`) is forced ON: the header's value is the AI preset's search knob, while the table plays a hero inside
    /// its host's activation whichever seat asks, so the placed chain moves it and its own weapons fire.
    /// The six table-fidelity rule seams (`AiPlanner.table_fidelity_stamp`) are forced ON for the same reason: the header
    /// stamps them only when the preset carries `table_fidelity`, which the legacy `nachtmahr` grade does not, yet the
    /// table always measures base edge to base edge, fire per model in range, keeps special bearers last, counts a hero in
    /// the unit's size, prices charge paths and rolls Fearless when Shaken (`main._solo_sighted_count`,
    /// `combat::at_or_below_half`, `round::step_morale`). `charge_needs_path` is a menu knob, not a seam: untouched.
    /// R5: verify every game system named by `profiles` has readable, non-empty rules and spells files.
    fn validate_rules_files(&mut self, profiles: &nml_core::state::Profiles) -> bool {
        let root = self.root();
        let mut systems: Vec<String> = profiles.list.iter().map(|p| p.game_system.clone()).collect();
        systems.sort();
        systems.dedup();
        if self.reg.is_none() {
            self.reg = Some(Registries::new(&root));
        }
        let mut empty_system: Option<String> = None;
        for s in &systems {
            if self.reg.as_mut().unwrap().rules_for(s).empty && empty_system.is_none() {
                empty_system = Some(s.clone());
            }
        }
        for s in &systems {
            let _ = self.reg.as_mut().unwrap().spells_for(s, "");
        }
        let missing = self.reg.as_ref().unwrap().missing_files().to_vec();
        if !missing.is_empty() {
            self.last_error = format!("rules files unreadable at {root}: {} — core declines the game", missing.join(", "));
            return false;
        }
        if let Some(s) = empty_system {
            self.last_error = format!("rules registry empty for system \"{s}\" at {root} — core declines the game");
            return false;
        }
        true
    }

    fn seams_for_step(&mut self) -> Seams {
        Seams { human_seats: self.human_seats, ..step_seams(self.seams_at_header_epoch()) }
    }

    fn root(&mut self) -> String {
        let root = self.repo_root.get_or_insert_with(|| {
            default_root(
                std::env::var("NML_CORE_REPO").unwrap_or_default(),
                staged_root,
                || godot::classes::ProjectSettings::singleton().globalize_path("res://").to_string(),
            )
        });
        let root = root.clone();
        // Never silent: without the files every rule question answers empty, which reads like "no such rule".
        if self.reg.is_none() && !Path::new(&root).join(RULES_PROBE_FILE).is_file() {
            self.last_error = format!("rule files not readable under '{root}': rule questions answer empty");
            static SAID: Once = Once::new();
            SAID.call_once(|| godot_error!("NmlCore: {}", self.last_error));
        }
        root
    }

    /// Builds (or reuses) the profile table, roster and static closure for the
    /// roster this plain state carries.
    fn ensure_closure(&mut self, plain: &VarDictionary, keys: &[String]) -> Result<(), String> {
        // Step 42e: the closure is kept only while the units' profiles (and the header epoch) are the ones it was built
        // from. A unit keeps its key when a spell grant adds or revokes a rule, a joined hero falls or a Caster Group loses
        // models - but its profile changes, and the next capture must read that one.
        let (mut profiles, roster) = plain::build_roster(plain)?;
        let epoch = self.header.as_ref().map(|h| h.knobs.rules_epoch).unwrap_or(0);
        let rows: Vec<_> = plain::dyn_profiles(plain).into_iter().map(|d| d.map_or_else(Vec::new, |d| d.joined)).collect();
        if self.cache.statics.is_some() && self.cache.keys == keys && self.cache.epoch == epoch && self.cache.rows == rows
            && self.cache.profiles.as_ref().is_some_and(|p| p.list.starts_with(&profiles.list)) {
            return Ok(());
        }
        let root = self.root();
        if self.reg.is_none() {
            self.reg = Some(Registries::new(&root));
        }
        let reg = self.reg.as_mut().unwrap();
        rows.iter().for_each(|r| nml_core::losses::enter(&mut profiles, reg, epoch, r));
        profiles.lend(&nml_core::mods::lent_by_spells(reg, &profiles, epoch));
        let statics: Vec<UnitStatic> = profiles.list.iter().map(|p| UnitStatic::build_for(reg, p, epoch)).collect();
        self.cache.keys = keys.to_vec();
        self.cache.epoch = epoch;
        self.cache.rows = rows;
        self.cache.profiles = Some(Rc::new(profiles));
        self.cache.roster = Some(Rc::new(roster));
        self.cache.statics = Some(Rc::new(statics));
        Ok(())
    }

    fn push(&mut self, slot: Slot) -> i64 {
        match self.free.pop() {
            Some(i) => {
                self.slab[i] = Some(slot);
                (i + 1) as i64
            }
            None => {
                self.slab.push(Some(slot));
                self.slab.len() as i64
            }
        }
    }

    /// A deep copy of handle `h`'s state for a call that writes a NEW handle (the profile table and the LOS matrix stay
    /// shared), as `clone` makes it. `None` (and `last_error()`) for a handle that is not live: `index` checks the slot.
    fn copy_of(&mut self, h: i64) -> Option<(Captured, Rc<Vec<UnitStatic>>)> {
        let i = self.index(h)?;
        let slot = self.slab[i].as_ref()?;
        let cap = Captured { state: slot.cap.state.clone(), extras: slot.cap.extras.clone(), mask: slot.cap.mask.clone(), has_los: slot.cap.has_los, dropped: Vec::new() };
        Some((cap, Rc::clone(&slot.statics)))
    }

    fn index(&mut self, h: i64) -> Option<usize> {
        let i = (h - 1) as usize;
        if h <= 0 || i >= self.slab.len() || self.slab[i].is_none() {
            self.last_error = format!("handle {h} is not live");
            return None;
        }
        Some(i)
    }
}

/// `Policy::policy_candidates` — the planner's own
/// action dictionary, read off a Variant.
fn action_of(d: &VarDictionary) -> Action {
    let dest = d.get("dest").and_then(|v| {
        if let Ok(p) = v.try_to::<Vector3>() {
            return Some([p.x as f64, p.y as f64, p.z as f64]);
        }
        Some(plain::any_array(&v)).map(|a| {
            let mut out = [0.0f64; 3];
            for (i, slot) in out.iter_mut().enumerate() {
                if i < a.len() {
                    *slot = plain::num(&a.at(i));
                }
            }
            out
        })
    });
    let opt = |k: &str| -> Option<String> {
        d.get(k).map(|v| plain::text(&v)).filter(|s| !s.is_empty())
    };
    Action {
        teleport: None,
        kind: d.get("kind").map(|v| plain::int(&v)).unwrap_or(-1),
        unit: d.get("unit").map(|v| plain::text(&v)).unwrap_or_default(),
        dest,
        shoot: opt("shoot"),
        charge: opt("charge"),
        patient: d.get("patient").map(|v| plain::flag(&v)).unwrap_or(false),
        // The live table hands the planner a pooled act; per-weapon aim exists only in
        // the recorded sidecar (NML-1150), so the bridge never carries a split.
        split: None,
        // NML-1152 B14 step 1: the search seam decides the PICK before `_act()` ever
        // rolls Bounding's die (solo_controller.gd timing), so this live bridge never
        // has a trace to carry — the movement executor applies it afterward regardless
        // of which side (this seam or the GDScript fallback) chose the action.
        traced: None,
    }
}

/// `AiActRecorder.begin`'s `"statics"` object (act_recorder.gd:62-63) read off a
/// Variant. `playout_net` only ever has to answer "empty or not" — a non-empty
/// net is a different brain and the port declines it (`Unsupported::NetPlayout`).
fn act_statics_of(d: &VarDictionary) -> ActStatics {
    let net = d
        .get("playout_net")
        .and_then(|v| v.try_to::<VarDictionary>().ok())
        .map(|n| n.len())
        .unwrap_or(0);
    let mut m = serde_json::Map::new();
    if net > 0 {
        m.insert("net".to_string(), serde_json::Value::Bool(true));
    }
    // NML-1158b step 5 — `AiPlanner.policy_mode` (act_recorder.gd's statics
    // block, once step 6 stamps it): anything other than the literal "order"
    // reads as `Off`, the same silently-safe default `playout_net`'s emptiness
    // check uses above.
    let policy_mode = match d.get("policy_mode").map(|v| plain::text(&v)) {
        Some(s) if s == "order" => PolicyMode::Order,
        _ => PolicyMode::Off,
    };
    ActStatics {
        opener_seat: d.get("opener_seat").map(|v| plain::flag(&v)).unwrap_or(false),
        playout_search: d.get("playout_search").map(|v| plain::flag(&v)).unwrap_or(false),
        fit_mode: d.get("fit_mode").map(|v| plain::flag(&v)).unwrap_or(false),
        policy_mode,
        playout_net: serde_json::Value::Object(m),
    }
}

/// The pick as `AiPlanner.plan_with_rollout` returns it (ai_planner.gd:272-275),
/// plus the two things a Dictionary can carry that the GDScript keeps in class
/// statics: the winning rollout's LEAF (`Pick::last_leaf`) and the search
/// TRACE (`AiPlanner.trace`, :97) in its own recorded shape.
fn pick_out(p: &Pick, root: &plain::Captured, sig: i64) -> VarDictionary {
    let mut out = VarDictionary::new();
    out.set("used", true);
    out.set("unit_key", &GString::from(p.unit_key.as_str()));
    out.set("action", &plain::candidate_out(&p.action));
    let mut exp = VarDictionary::new();
    exp.set("before", p.expectation_before);
    exp.set("after", p.expectation_after);
    out.set("expectation", &exp);
    let mut runner = VarDictionary::new();
    if let Some((k, c, s)) = &p.runner_up {
        runner.set("unit_key", &GString::from(k.as_str()));
        runner.set("action", &plain::candidate_out(c));
        runner.set("score", *s);
    }
    out.set("runner_up", &runner);
    out.set("waits", p.waits);
    let mut rolled = VarArray::new();
    for k in &p.rolled_units {
        rolled.push(&GString::from(k.as_str()).to_variant());
    }
    out.set("rolled_units", &rolled);
    match &p.last_leaf {
        Some(leaf) => out.set("leaf_state", &plain::plain_of_derived(leaf, root)),
        None => out.set("leaf_state", &VarDictionary::new()),
    }
    // --- the trace, in `AiPlanner.trace`'s own shape (ai_planner.gd:145-155) ---
    let mut scored = VarArray::new();
    for (idx, unit, kind, sc) in &p.scored {
        let mut r = VarDictionary::new();
        r.set("idx", *idx);
        r.set("unit", &GString::from(unit.as_str()));
        r.set("kind", *kind);
        r.set("score", *sc);
        scored.push(&r.to_variant());
    }
    out.set("scored", &scored);
    let mut pool = VarArray::new();
    for i in &p.pool_idx {
        pool.push(&(*i as i64).to_variant());
    }
    out.set("pool_idx", &pool);
    let mut rs = VarArray::new();
    for (idx, v) in &p.rs {
        let mut r = VarDictionary::new();
        r.set("idx", *idx);
        r.set("rs", *v);
        rs.push(&r.to_variant());
    }
    out.set("rs", &rs);
    out.set("best_idx", p.best_idx);
    out.set("runner_idx", p.runner_idx);
    match &p.arbitration {
        Some(a) => {
            let mut d = VarDictionary::new();
            d.set("sig", sig);
            d.set("n", a.n);
            d.set("sum_b", a.sum_b);
            d.set("sum_r", a.sum_r);
            d.set("swapped", a.swapped);
            out.set("arbitration", &d);
        }
        None => out.set("arbitration", &Variant::nil()),
    }
    // `deadline_us`: the key rides ONLY a pool pick where the knob was set.
    if let Some(dl) = &p.deadline {
        let mut d = VarDictionary::new();
        d.set("completed", dl.completed as i64);
        d.set("cut", dl.cut);
        d.set("elapsed_us", dl.elapsed_us as i64);
        if let Some(f) = dl.fallback {
            d.set("fallback", f);
        }
        if let Some(us) = dl.preselect_us {
            d.set("preselect_us", us as i64);
        }
        out.set("deadline", &d);
    }
    out
}

/// The bases of a deployment query's list `rows` (`NmlCore.deploy_break` has the row's fields); `block_on`: a square base counts as one.
fn judged_bases(rows: &serde_json::Value, block_on: bool) -> Vec<nml_core::deployment::JudgedBase> {
    let f = |b: &serde_json::Value, i: usize| b.get(i).and_then(|v| v.as_f64()).unwrap_or(0.0);
    rows.as_array().map(|a| a.as_slice()).unwrap_or(&[]).iter().map(|b| nml_core::deployment::JudgedBase {
        // an empty row (a model without a node) has no place on the table
        pos: (b.get(0).and_then(serde_json::Value::as_f64).unwrap_or(f64::NAN), f(b, 1)), radius: f(b, 2), oval: b.get(3).and_then(|v| v.as_bool()).unwrap_or(false),
        semi_x: f(b, 4), semi_z: f(b, 5), yaw: f(b, 6) as f32,
        square: block_on && b.get(7).and_then(|v| v.as_bool()).unwrap_or(false),
    }).collect()
}

/// The other unit a regiment's block stands too close to (`deployment::block_too_close` over the query's `others`).
fn block_neighbour(q: &serde_json::Value, unit: &[nml_core::deployment::JudgedBase], block_on: bool) -> Option<nml_core::deployment::DeployBreak> {
    unit.iter().any(|b| b.square).then(|| nml_core::deployment::block_too_close(unit, &judged_bases(&q["others"], block_on))).flatten()
}

/// The enemy bases of a deployment query that its gap counts (`deployment::scout_gap_foes` over `enemy_facts`; absent = all),
/// with their places in `enemies`.
fn counted_foes(q: &serde_json::Value, block_on: bool) -> (Vec<usize>, Vec<nml_core::deployment::JudgedBase>) {
    let all = judged_bases(&q["enemies"], block_on);
    let kept: Vec<usize> = match q["enemy_facts"].as_array() {
        Some(rows) => {
            let fact = |r: &serde_json::Value, i: usize| r.get(i).and_then(serde_json::Value::as_bool).unwrap_or(false);
            let facts: Vec<[bool; 3]> = rows.iter().map(|r| [fact(r, 0), fact(r, 1), fact(r, 2)]).collect();
            nml_core::deployment::scout_gap_foes(&facts).into_iter().filter(|&k| k < all.len()).collect()
        }
        None => (0..all.len()).collect(),
    };
    let foes = kept.iter().map(|&k| all[k]).collect();
    (kept, foes)
}

/// A core conditional-AP spec as the table carries it in a profile's `cond_ap` (the fields the bonus reads, and the name).
fn cond_ap_out(c: &nml_core::unit::CondAp) -> VarDictionary {
    let mut d = VarDictionary::new();
    d.set("ap_bonus", c.ap_bonus);
    d.set("charge_only", c.charge_only);
    d.set("gate", &GString::from(&c.gate));
    d.set("over_in", c.over_in);
    d.set("charge_over_in", c.charge_over_in);
    d.set("within_in", c.within_in);
    d.set("condition", &GString::from(&c.condition));
    d.set("threshold", c.threshold);
    d.set("name", &GString::from(&c.say_name));
    d
}

/// `cond_ap_out`'s inverse; an absent key reads the core's default.
fn cond_ap_of(d: &VarDictionary) -> nml_core::unit::CondAp {
    let f = |k: &str| d.get(k).map(|v| plain::num(&v)).unwrap_or(0.0);
    nml_core::unit::CondAp {
        ap_bonus: d.get("ap_bonus").map(|v| plain::int(&v)).unwrap_or(0),
        charge_only: d.get("charge_only").map(|v| plain::flag(&v)).unwrap_or(false),
        gate: d.get("gate").map(|v| plain::text(&v)).unwrap_or_default(),
        over_in: f("over_in"),
        charge_over_in: f("charge_over_in"),
        within_in: f("within_in"),
        condition: d.get("condition").map(|v| plain::text(&v)).unwrap_or_default(),
        threshold: d.get("threshold").map(|v| plain::int(&v)).unwrap_or(0),
        ..Default::default()
    }
}

/// The conditional-AP check's view of the target (`combat::CondApTarget`) from the table's keys.
fn cond_target_of(tough: i64, defense: i64, t: &VarDictionary) -> nml_core::combat::CondApTarget {
    let b = |k: &str| t.get(k).map(|v| plain::flag(&v)).unwrap_or(false);
    nml_core::combat::CondApTarget {
        tough,
        defense,
        weapon_range_in: t.get("weapon_range_in").map(|v| plain::num(&v)).unwrap_or(0.0),
        shooter_held: b("held"),
        above_half_strength: b("above_half_strength"),
        shaken_or_fatigued: b("shaken_or_fatigued"),
        near_terrain: b("near_terrain"),
        attacker_closest: b("attacker_closest"),
    }
}

/// Parse packed living model rows for `NmlCore.casualty_order` and `NmlCore.attacker_pick_model`.
fn casualty_models_of(rows: &VarArray) -> Vec<nml_core::casualty::CasualtyModel> {
    rows.iter_shared().enumerate().filter_map(|(i, v)| {
        let d = v.try_to::<VarDictionary>().ok()?;
        let int_of = |k: &str| d.get(k).and_then(|x| x.try_to::<i64>().ok());
        let wounds_max = int_of("wounds_max").unwrap_or(1);
        Some(nml_core::casualty::CasualtyModel {
            index: int_of("index").and_then(|x| usize::try_from(x).ok()).unwrap_or(i),
            weapons: d.get("weapons").map(|x| plain::any_array(&x).iter_shared().map(|w| w.to_string()).collect()).unwrap_or_default(),
            equipment: int_of("equipment").map_or(0, |x| x.clamp(0, u16::MAX as i64) as u16),
            auras: d.get("auras").map(|x| plain::any_array(&x).iter_shared().map(|a| a.to_string()).collect()).unwrap_or_default(),
            wounds_max,
            wounds_current: int_of("wounds").unwrap_or(wounds_max),
            pos: d.get("pos").and_then(|x| x.try_to::<Vector3>().ok()).map(|p| [p.x as f64, p.y as f64, p.z as f64]),
        })
    }).collect()
}

/// A weapon rule list as strings (`str()` of each entry, the table's reading).
fn rule_strings(rules: &VarArray) -> Vec<String> {
    rules.iter_shared().map(|r| r.stringify().to_string()).collect()
}

/// A unit's rule lines as the name each carries: a `{name}` Dictionary yields its name, any other entry its `str()` (the
/// table's reading). `reinforcement_refusal` and `reinforcement_copy_drop` both compare those names exactly.
fn rule_names(lines: &VarArray) -> Vec<String> {
    lines
        .iter_shared()
        .map(|v| match v.try_to::<VarDictionary>() {
            Ok(d) => d.get("name").map(|n| n.to_string()).unwrap_or_default(),
            Err(_) => v.to_string(),
        })
        .collect()
}

/// Same as [`rule_names`], accepting both untyped `Array` and typed `Array[String]` (imported rosters).
fn any_rule_names(lines: &godot::builtin::AnyArray) -> Vec<String> {
    (0..lines.len())
        .filter_map(|i| lines.get(i))
        .map(|v| match v.try_to::<VarDictionary>() {
            Ok(d) => d.get("name").map(|n| n.to_string()).unwrap_or_default(),
            Err(_) => v.to_string(),
        })
        .collect()
}

/// One field of a table weapon (an OPRWeapon or a dictionary); None when absent or null.
fn weapon_field(w: &Variant, k: &str) -> Option<Variant> {
    if !matches!(w.get_type(), VariantType::OBJECT | VariantType::DICTIONARY) {
        return None;
    }
    let v = w.call("get", &[k.to_variant()]);
    (!v.is_nil()).then_some(v)
}

/// A table weapon's own rule array (`special_rules`), an empty array when absent.
fn weapon_rules(w: &Variant) -> VarArray {
    weapon_field(w, "special_rules").map(|v| plain::any_array(&v)).unwrap_or_default()
}

/// One table weapon (an OPRWeapon or a dictionary) as the core's `Weapon`, plus its own rule array: `AiShooting`'s field
/// readers, an absent field reading the table's fallback.
fn weapon_of(w: &Variant) -> (nml_core::state::Weapon, Variant) {
    let field = |k: &str| weapon_field(w, k);
    let rules_v = field("special_rules").unwrap_or_else(|| VarArray::new().to_variant());
    let weapon = nml_core::state::Weapon {
        name: field("name").map(|v| v.stringify().to_string()).unwrap_or_else(|| "Weapon".to_string()),
        range: field("range_value").map(|v| plain::int(&v)).unwrap_or(0) as f64,
        attacks: field("attacks").map(|v| plain::int(&v)).unwrap_or(1),
        count: field("count").map(|v| plain::int(&v)).unwrap_or(1),
        ap: 0,
        rules: rule_strings(&plain::any_array(&rules_v)),
    };
    (weapon, rules_v)
}

/// The table's profile dictionary of one core profile: the keys the table's readers use, in the order the table wrote them.
fn table_profile_out(p: &nml_core::unit::ShootProfile, rules: &Variant) -> VarDictionary {
    let mut d = VarDictionary::new();
    d.set("name", &GString::from(&p.name));
    d.set("attacks", p.attacks);
    d.set("count", p.count);
    d.set("ap", p.ap);
    d.set("hazardous", p.hazardous);
    d.set("deadly", p.deadly);
    d.set("relentless", p.relentless);
    d.set("blast", p.blast);
    d.set("reliable", p.reliable);
    d.set("strafing", p.strafing);
    d.set("ignores_cover", p.ignores_cover);
    d.set("precise", p.precise);
    d.set("imprecise", p.imprecise);
    d.set("surge", p.surge);
    d.set("rending", p.rending);
    d.set("bane", p.bane);
    d.set("thrust", p.thrust);
    d.set("unstoppable", p.unstoppable);
    d.set("counter", p.counter);
    d.set("destructive", p.destructive);
    d.set("shred", p.shred);
    d.set("indirect", p.indirect);
    d.set("limited", p.limited);
    d.set("takedown", p.takedown);
    d.set("range", p.range);
    d.set("rules", rules);
    if p.printed_range > 0 {
        d.set("printed_range", p.printed_range);
    }
    d
}

/// The table's activation step path seams, layered on top of the header epoch's seams (`plan::table_step_seams`, which
/// the golden harness plays too). Forces `hero_attach: true` AND `no_engage_fold: false` so joined heroes participate in
/// `engage_gap_in` regardless of the AI preset's `BattleSim.hero_fold_enabled()` search knob.
fn step_seams(base: Seams) -> Seams {
    nml_core::plan::table_step_seams(base)
}

/// A door row's `yaw` (Godot's `rotation.y`) as the turn its base is measured at (`geom::base_turn`).
fn epoch_turn(yaw: f64, rules_epoch: i64) -> f32 {
    nml_core::geom::base_turn(yaw as f32, u32::try_from(rules_epoch).unwrap_or(0))
}

fn coherency_bases(q: &serde_json::Value, standing_height: bool, rules_epoch: i64) -> Vec<nml_core::coherency::Base> {
    use nml_core::coherency::Base;
    use nml_core::geom::BaseShape;
    let num = |v: &serde_json::Value, i: usize| v.get(i).and_then(|x| x.as_f64()).unwrap_or(0.0);
    q["bases"].as_array().into_iter().flatten().map(|b| {
        let (w, d) = (num(b, 4), num(b, 5));
        Base {
            c: [num(b, 0) / nml_core::IN2M, num(b, 1) / nml_core::IN2M],
            y_in: if standing_height { num(b, 2) / nml_core::IN2M } else { 0.0 },
            r: num(b, 3) / nml_core::IN2M,
            shape: if w > 0.0 && d > 0.0 && w != d {
                BaseShape::Oval { w_mm: w, d_mm: d, yaw: epoch_turn(num(b, 6), rules_epoch) }
            } else {
                BaseShape::Round
            },
        }
    }).collect()
}

/// Unpacks 8-number base rows `[x, y, z, kind, radius, semi_x, semi_z, yaw]`. Kind 2 is a regiment base.
fn contact_bases(rows: &PackedFloat64Array, rules_epoch: i64) -> Vec<nml_core::combat::ContactBase> {
    unpack_bases(rows.as_slice(), rules_epoch)
}

fn unpack_bases(rows: &[f64], rules_epoch: i64) -> Vec<nml_core::combat::ContactBase> {
    use nml_core::geom::Footprint;
    let blocks = rules_epoch >= i64::from(nml_core::acts::PENDING_EPOCH_REGIMENT_BASE_RANGE);
    rows.as_chunks::<8>().0.iter().map(|m| nml_core::combat::ContactBase {
        at: [m[0], m[1], m[2]],
        foot: if blocks && m[3] == 2.0 {
            Footprint::Rect { sx: m[5], sz: m[6], yaw: m[7] as f32 }
        } else if m[3] != 0.0 {
            Footprint::Oval { sx: m[5], sz: m[6], yaw: epoch_turn(m[7], rules_epoch) }
        } else { Footprint::Round(m[4]) },
    }).collect()
}

/// The spell doors' optional caster base target: nil (the AI's unmodified cast) is the core's `spell::CAST_BASE_TARGET`.
fn cast_base(v: &Variant) -> i64 {
    if v.is_nil() { nml_core::spell::CAST_BASE_TARGET } else { plain::int(v) }
}

/// `NmlCore.shoot_reach`'s answer on one board: unit keys resolved through the roster ("" = none).
fn reach_dict(statics: &[UnitStatic], st: &nml_core::state::State, shooter: &GString, target: &GString, range_in: f64,
    with_bonus: bool, rules_epoch: i64) -> VarDictionary {
    let key = |k: &GString| if k.is_empty() { Ok(None) } else { st.roster.index.get(&k.to_string()).copied().map(Some).ok_or(k.to_string()) };
    let (si, ti) = match (key(shooter), key(target)) {
        (Ok(si), Ok(ti)) => (si, ti),
        (Err(k), _) | (_, Err(k)) => return actcall::not_ok(&format!("unknown unit {k}")),
    };
    let r = nml_core::sim::shoot_reach(statics, st, si, ti, range_in, with_bonus, u32::try_from(rules_epoch).unwrap_or(0));
    let mut d = VarDictionary::new();
    d.set("ok", true);
    d.set("bonus_in", r.bonus_in);
    d.set("reach_in", r.reach_in);
    d.set("aircraft_cut_in", r.aircraft_cut_in);
    d.set("shroud", r.shroud);
    d
}

/// The parts of an objective query both turn-by-turn doors read: the integer reader (whole inches; a float rounds),
/// the board's non-empty 3" cells (`"cells": [[cx, cz, type], ...]`, `"n"`) and the markers `"placed": [[x, z], ...]`.
#[allow(clippy::type_complexity)]
fn objective_query(q: &serde_json::Value) -> (fn(&serde_json::Value) -> i64, nml_core::objectives::Cells, Vec<(i64, i64)>) {
    fn int(v: &serde_json::Value) -> i64 {
        v.as_i64().or_else(|| v.as_f64().map(|f| f.round() as i64)).unwrap_or(0)
    }
    let rows = |key: &str| q[key].as_array().map(|a| a.as_slice()).unwrap_or(&[]).to_vec();
    let pairs: Vec<((i64, i64), i32)> = rows("cells").iter()
        .filter_map(|c| c.as_array().filter(|c| c.len() >= 3).map(|c| ((int(&c[0]), int(&c[1])), int(&c[2]) as i32)))
        .collect();
    let placed = rows("placed").iter().filter_map(|p| p.as_array().filter(|p| p.len() >= 2).map(|p| (int(&p[0]), int(&p[1]))))
        .collect();
    (int, nml_core::objectives::Cells::from_pairs(&pairs, int(&q["n"])), placed)
}

fn marker_result(points: Vec<(f64, f64)>, log: Vec<String>) -> VarDictionary {
    let mut d = VarDictionary::new();
    d.set("positions", &points.into_iter().map(|(x, z)| Vector2::new(x as f32, z as f32)).collect::<PackedVector2Array>());
    d.set("log", &log.iter().map(|l| GString::from(l.as_str())).collect::<PackedStringArray>());
    d
}

/// The board's non-empty 3" cells of an objective query (`"cells": [[cx, cz, type], ...]`, `"n"`: grid dimension).
fn objective_cells(q: &serde_json::Value) -> nml_core::objectives::Cells {
    let int = |v: &serde_json::Value| v.as_i64().or_else(|| v.as_f64().map(|f| f as i64)).unwrap_or(0);
    let pairs: Vec<((i64, i64), i32)> = q.get("grid").unwrap_or(&q["cells"]).as_array().map(|a| a.as_slice()).unwrap_or(&[]).iter()
        .filter_map(|c| c.as_array().filter(|c| c.len() >= 3).map(|c| ((int(&c[0]), int(&c[1])), int(&c[2]) as i32)))
        .collect();
    nml_core::objectives::Cells::from_pairs(&pairs, int(&q["n"]))
}

#[cfg(test)]
mod tests {
    use super::*;
    use nml_core::activation::{step_activation, ActStep, Input};
    use nml_core::acts::{Knobs, EPOCH_73_V36};
    use nml_core::io::state_from_json;
    use nml_core::sim::CHARGE;
    use nml_core::state::ProfileCache;
    use nml_core::terrain::{PlainTerrain, Terrain};
    use nml_core::unit::{ShootProfile, UnitStatic};

    #[test]
    fn regiment_row_contact_turn_and_old_radius() {
        let row = |x, epoch| unpack_bases(&[x, 0., 0., 2., 0.0125, 0.0125, 0.0125, std::f64::consts::FRAC_PI_4], epoch);
        let x = 23.999 * nml_core::IN2M + 0.025 * 2f64.sqrt();
        let gap = |epoch| nml_core::combat::contact_gap_in(&row(0., epoch), &row(x, epoch), None).0;
        assert!(gap(272) > 24.);
        assert!((gap(273) - 23.999).abs() < 1e-5);
    }

    /// A joined hero whose host fell before melee must still engage on the step path even when the
    /// header stamped `engage_fold: false` (`BattleSim.hero_fold_enabled() == false`, the default
    /// solo preset). RED without `no_engage_fold: false`: `engage_gap_in` checks
    /// `seams.hero_attach && !seams.no_engage_fold` and reports `falls short (inf")`.
    #[test]
    fn step_seams_folds_joined_hero_engage_gap_when_hero_fold_is_off() {
        let knobs = Knobs { engage_fold: false, hero_attach: false, rules_epoch: EPOCH_73_V36, ..Default::default() };
        let base = nml_core::plan::seams_of(&knobs);
        assert!(!base.hero_attach && base.no_engage_fold, "header with hero_fold=false stamps no_engage_fold=true");
        let seams = step_seams(base);
        let header = nml_core::read_act_header(
            r#"{"kind":"header","knobs":{},"profiles":{"a":{"unit_id":"a","name":"Sisters","quality":4,"defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"robot_legions","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[]},"ah":{"unit_id":"ah","name":"Leader","quality":4,"defense":4,"tough":3,"wounds_max":[3],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"robot_legions","special_rules":["Hero"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[]},"b":{"unit_id":"b","name":"Guard","quality":4,"defense":4,"tough":1,"wounds_max":[10],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"robot_legions","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[]}}}"#,
        ).expect("header");
        let mut cache = ProfileCache::new(header.profiles);
        let mut roster = None;
        let state = state_from_json(
            r#"{"round":1,"rounds_total":4,"scoring":"end","units":{"a":{"player":2,"alive":0,"wounds":[],"radii":[],"positions":[],"in_cover":false,"shaken":false,"fatigued":false,"activated":false,"casts":0,"morale_bonus":0,"aircraft":false,"dormant":false,"ambush_arrived_round":-1,"earliest_arrival_round":-1,"wound_frac":0.0,"mods":{},"mods_base":{},"bands":{"advance":6.0,"rush":12.0},"attached":["ah"]},"ah":{"player":2,"alive":1,"wounds":[3],"radii":[0.016],"positions":[[0.0127,0.0,0.0]],"in_cover":false,"shaken":false,"fatigued":false,"activated":false,"casts":0,"morale_bonus":0,"aircraft":false,"dormant":false,"ambush_arrived_round":-1,"earliest_arrival_round":-1,"wound_frac":1.0,"mods":{},"mods_base":{},"bands":{"advance":6.0,"rush":12.0},"attached_to":"a"},"b":{"player":1,"alive":1,"wounds":[10],"radii":[0.016],"positions":[[0.2032,0.0,0.0]],"in_cover":false,"shaken":false,"fatigued":false,"activated":false,"casts":0,"morale_bonus":0,"aircraft":false,"dormant":false,"ambush_arrived_round":-1,"earliest_arrival_round":-1,"wound_frac":1.0,"mods":{},"mods_base":{},"bands":{"advance":6.0,"rush":12.0}}}}"#,
            &mut cache,
            &mut roster,
        ).expect("state");
        assert_eq!(state.attached[0], vec![1], "joined hero wired into state.attached");
        let plain_t: PlainTerrain = serde_json::from_value(serde_json::json!({
            "cells": [], "sandbox": [],
            "cell_params": {"table_size_feet": [6.0, 4.0], "grid_rotation_degrees": 0.0, "grid_size_inches": 3.0, "inches_to_meters": 0.0254}
        })).expect("terrain");
        let terrain = Terrain::build(&plain_t);
        let club = ShootProfile { name: "Club".into(), attacks: 4, count: 1, ..Default::default() };
        let statics = vec![
            UnitStatic { name: "Sisters".into(), quality: 4, model_count: 1, wounds_max: vec![1], base_radius: 0.016, melee: vec![club.clone()], ..Default::default() },
            UnitStatic { name: "Leader".into(), quality: 4, model_count: 1, wounds_max: vec![3], base_radius: 0.016, melee: vec![club], ..Default::default() },
            UnitStatic { name: "Guard".into(), quality: 4, model_count: 1, wounds_max: vec![10], base_radius: 0.016, ..Default::default() },
        ];
        let run = |s: Seams| -> Vec<String> {
            let mut t = vec![
                Input::Begin,
                Input::Paid { start: true, dangerous: true, beats: true, surprise: true, pre_melee: [1, 0], wounds_start: None, bounding_in: 0.0.into() },
                Input::Intent { kind: CHARGE, shoot: None, split: None, charge: Some("b".into()), no_step: false, no_defender_step: false, teleport: None },
            ];
            loop {
                match step_activation(&statics, &state, "a", &terrain, s, &t, true) {
                    ActStep::NeedRoll { faces, .. } => t.push(Input::Faces(vec![6; faces])),
                    ActStep::Done { lines, .. } => return lines.into_iter().map(|l| l.text).collect(),
                    other => panic!("unexpected step: {other:?}"),
                }
                assert!(t.len() < 16);
            }
        };
        let buggy = run(Seams { no_engage_fold: true, ..seams });
        assert!(buggy.iter().any(|l| l.contains("falls short (inf\")")), "control: with no_engage_fold=true the joined hero is ignored: {buggy:?}");
        let texts = run(seams);
        assert!(seams.hero_attach && !seams.no_engage_fold, "step path forces hero_attach=true and no_engage_fold=false (got lines: {texts:?})");
        assert!(texts.iter().all(|l| !l.contains("falls short")), "charge must not fall short: {texts:?}");
        assert!(texts.iter().any(|l| l.contains("Leader strikes with Club at Guard")), "hero must strike: {texts:?}");
        assert!(texts.iter().any(|l| l.starts_with("Melee result: ")), "melee must resolve: {texts:?}");
    }
}
