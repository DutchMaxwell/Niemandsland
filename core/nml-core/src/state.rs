//! Battle state as a struct-of-arrays plus the immutable profile table.
//!
//! Origin: `BattleSim.capture()` battle_sim.gd:1128-1240 (units are a Dict —
//! INSERTION ORDER is roster order and load-bearing), flattened to plain JSON by
//! `BattleSim.state_to_plain` battle_sim.gd:1255-1284. Every per-unit array here
//! is indexed by that capture order; never iterate a hash map instead.
//!
//! All numbers are `f64`. The engine's `Vector3` is single precision, but the
//! score only ever reads geometry through an integer (`needed`), so the width
//! difference cannot move a score away from a ring boundary — and `CONTROL_EPS`
//! guards the one inclusive comparison.

use std::collections::{BTreeMap, HashMap};
use std::rc::Rc;

use crate::geom;

use serde::{Deserialize, Serialize};

/// One weapon line of the static profile — `BattleSim._unit_profile` :1304-1330.
#[derive(Debug, PartialEq, Clone, Deserialize)]
pub struct Weapon {
    pub name: String,
    #[serde(default)]
    pub range: f64,
    #[serde(default)]
    pub attacks: i64,
    #[serde(default)]
    pub count: i64,
    #[serde(default)]
    pub ap: i64,
    #[serde(default)]
    pub rules: Vec<String>,
}

/// Everything `resolve`/`score` read off a live `GameUnit`, flattened once per
/// game — `BattleSim._unit_profile` battle_sim.gd:1304-1330.
#[derive(Debug, PartialEq, Clone, Deserialize)]
pub struct Profile {
    pub unit_id: String,
    pub name: String,
    #[serde(default)]
    pub quality: i64,
    #[serde(default)]
    pub defense: i64,
    #[serde(default)]
    pub tough: i64,
    /// The unit's Army Forge points cost as the army list states it — base cost
    /// plus the selected upgrades' costs (a combined partner's half is folded
    /// into its anchor), the same number `GameUnit.get_cost()` answers
    /// (game_unit.gd:240-241) and `opr_api_client.gd` sums (base :773 + upgrades
    /// :1809). `0` on every corpus recorded before the points strength knob
    /// existed, which keeps the raw-wounds reading byte-identical.
    #[serde(default)]
    pub cost: i64,
    #[serde(default)]
    pub wounds_max: Vec<i64>,
    #[serde(default)]
    pub model_count: i64,
    #[serde(default)]
    pub weapons: Vec<Weapon>,
    #[serde(default)]
    pub special_rules: Vec<String>,
    /// Ruling D16: the (up to two) friendly units an AoF: Skirmish Banner or Musician lends its bonus to besides its own,
    /// by unit key - fixed ONCE at deployment end by whoever deploys (selfplay, the table) and only read here; absent =
    /// none (every record before it), the bonus then reaches the bearer's own unit only.
    #[serde(default)]
    pub command_picks: Vec<String>,
    /// A skirmish "<X> Aura" reaches its bearer's unit and up to two friendly units picked before the start of the game
    /// (Firefight / AoF: Skirmish army books, 3.6.1) - one list PER aura rule, by unit key, fixed at deployment end like
    /// `command_picks`; absent = none (every record before it).
    #[serde(default)]
    pub aura_picks: std::collections::BTreeMap<String, Vec<String>>,
    #[serde(default)]
    pub caster_value: i64,
    #[serde(default)]
    pub base_radius: f64,
    /// NML-1073 M5 D5-4b (#447) — the base SHAPE `base_radius` cannot carry.
    /// That scalar is `BaseShape.bounding_radius()`, the CIRCUMSCRIBING circle,
    /// while the table measures an oval's exact support extent
    /// (separation_checker.gd:290). "oval" / "round"; absent on every corpus
    /// recorded before #447, and "" then reads as round — today's path.
    #[serde(default)]
    pub base_shape: String,
    /// The unit's UNSCALED base axes in millimetres (battle_sim.gd:1649-1655),
    /// local X and local Z. Zero when the header did not write them.
    #[serde(default)]
    pub base_w_mm: f64,
    #[serde(default)]
    pub base_d_mm: f64,
    #[serde(default)]
    pub game_system: String,
    #[serde(default)]
    pub faction_folder: String,
    /// Item-granted rule names, flattened in `item_grants.values()` order —
    /// `RulesRegistry.unit_rules_of_primitive` rules_registry.gd:167-170 counts
    /// them as the unit's own.
    #[serde(default)]
    pub item_grants: Vec<String>,
    /// The special rules of every ALIVE attached hero — the quantifier
    /// `AiEv.rule_on_all_models` (ai_ev.gd:79-83) evaluates before a unit-wide
    /// rule may fire.
    #[serde(default)]
    pub attached_hero_rules: Vec<Vec<String>>,
    /// `SoloController.sim_move_bands(unit)` — the only live read left in
    /// the table's presence calculation (`score::presence`), static per unit.
    #[serde(default)]
    pub move_bands: MoveBands,
}

#[derive(Debug, PartialEq, Clone, Copy, Deserialize)]
pub struct MoveBands {
    #[serde(default)]
    pub advance: f64,
    /// The original presence calculation reads it as `bands.get("rush", 12)` —
    /// the 12" fallback lives in that default, not in the caller.
    #[serde(default = "twelve")]
    pub rush: f64,
    /// The profile's distinct charge reach — `Some(val)` when the profile's
    /// `move_bands` carries a `charge` key, `None` when it does not (every
    /// charge seam falls back to `rush`). Same shape as `Bands::charge`.
    #[serde(default)]
    pub charge: Option<f64>,
}

fn twelve() -> f64 {
    12.0
}

impl Default for MoveBands {
    fn default() -> Self {
        MoveBands { advance: 0.0, rush: 12.0, charge: None }
    }
}

fn six() -> f64 {
    6.0
}

/// `SoloController.sim_move_bands(unit)` as the recorder writes it into the
/// DYNAMIC layer — `BattleSim.state_to_plain` battle_sim.gd:1402. Distinct from
/// `Profile.move_bands` on purpose: the profile's copy is written ONCE per game,
/// this one is re-read per activation because `move_bands_for_props`
/// (movement_range_controller.gd:80) derives the bands from a dict that GROWS
/// during a live game. The two defaults are the caller's own fallbacks —
/// `bands.get("advance", 6)` (ai_planner.gd:713) and `bands.get("rush", 12)`
/// (ai_planner.gd:1192) — so an absent key answers what the GDScript answers.
#[derive(Debug, Clone, Copy, PartialEq, Deserialize, Serialize)]
pub struct Bands {
    #[serde(default = "six")]
    pub advance: f64,
    #[serde(default = "twelve")]
    pub rush: f64,
    /// The table's distinct `bands["charge"]` reach (the `charge_only`
    /// move-band rules: "Rapid Charge", "Rapid Charge Aura" — the ONLY two the
    /// 12.09. census measured). `Some(val)` = a distinct charge reach every
    /// charge seam reads as `charge.unwrap_or(rush)`; `None` = the key is
    /// absent, fall back to `rush`. `Some(0.0)` is an explicit zero reach and
    /// must survive a serialise/parse round trip.
    #[serde(default)]
    pub charge: Option<f64>,
}

impl Default for Bands {
    fn default() -> Self {
        Bands { advance: 6.0, rush: 12.0, charge: None }
    }
}

/// The immutable per-game profile table; units index into it.
#[derive(Debug, PartialEq, Default)]
pub struct Profiles {
    pub list: Vec<Profile>,
    pub index: HashMap<String, usize>,
}

/// `Profiles::index` key of a table with lent entries, and the first letter of their keys; no unit key has it.
pub(crate) const LENT: &str = "\u{1}";

impl Profiles {
    pub fn get(&self, key: &str) -> Option<&Profile> {
        self.index.get(key).map(|&i| &self.list[i])
    }

    /// The entry of the unit in `entry` once a spell has lent it `rule`; `None` when it has the rule or no caster can lend it.
    pub fn lent_entry(&self, entry: usize, rule: &str) -> Option<usize> {
        self.index.get(&format!("{LENT}{entry} {rule}")).copied()
    }

    pub fn has_lent_entries(&self) -> bool {
        self.index.contains_key(LENT)
    }

    /// Appends the lent entries: each unit as if its casters' rules were printed on it, under the name the table's own grant
    /// writes ("<rule> (spell)"). `books` holds the rules one army's casters lend (`mods::lent_by_spells`), sorted; every mix
    /// of one army's rules gets an entry. `mods::sync_lent` moves a unit between its entries.
    pub fn lend(&mut self, books: &[Vec<String>]) {
        if books.is_empty() {
            return;
        }
        let printed = self.list.len();
        self.index.insert(LENT.into(), printed);
        for (unit, book) in (0..printed).flat_map(|u| books.iter().map(move |b| (u, b))) {
            let mut mixes = vec![unit];
            for rule in book {
                for from in mixes.clone() {
                    let mut lent = self.list[from].clone();
                    let lacks = |names: &&mut Vec<String>| !names.iter().any(|n| crate::rules::movement_rule_base_name(n) == rule);
                    let lists = std::iter::once(&mut lent.special_rules).chain(&mut lent.attached_hero_rules).filter(lacks);
                    if self.lent_entry(from, rule).is_some() || lists.map(|names| names.push(format!("{rule} (spell)"))).count() == 0 {
                        continue;
                    }
                    self.index.insert(format!("{LENT}{from} {rule}"), self.list.len());
                    mixes.push(self.list.len());
                    self.list.push(lent);
                }
            }
        }
    }
}

/// NML-1073 M2-5b — the DYNAMIC half of `Profile`: every field a LIVE game
/// rewrites between two activations. `BattleSim.unit_profile_dyn`
/// (battle_sim.gd) reads them fresh per activation and `AiActRecorder.
/// _stamp_gate_reads` stamps them into the act line under the unit key `prof`;
/// the header's copy of the same fields is the DEPLOYMENT reading and is the
/// fallback for a corpus recorded before this contract.
///
/// Why each one moves (the GDScript source of the drift):
/// * `special_rules` — `main.gd` `_solo_apply_grant` / `_solo_revoke_grant`
///   add and remove a `" (spell)"`-suffixed rule per cast.
/// * `tough` — `AiEv.unit_rating(u, "Tough")`, derived from `special_rules`.
/// * `caster_value` — `GameUnit.get_caster_value` answers a **Caster Group**
///   unit with its ALIVE model count (game_unit.gd:382-414).
/// * `item_grants` — `unit_properties["item_grants"]`, the registry input of
///   `RulesRegistry.unit_rules_of_primitive` (rules_registry.gd:167-170).
/// * `attached_hero_rules` — ALIVE attached heroes only. A hero that FALLS
///   stops voting in `AiEv.rule_on_all_models` (ai_ev.gd:79-83), so the host
///   GAINS every unit-wide rule that hero happened to lack. This is the gap
///   this record exists for.
///
/// `shooting_range_bonus` / `max_activation_advance_bonus_in` travel in the same
/// act block but are deliberately absent here: no function of this port reads
/// them (the menu prices reach off the weapons' own ranges), so parsing them
/// would only make the struct claim a coverage it does not have. They are read
/// by the GDScript stand-in in tools/node_recheck.gd.
#[derive(Debug, Clone, Default, Deserialize, PartialEq)]
pub struct ProfileDyn {
    #[serde(default)]
    pub special_rules: Vec<String>,
    #[serde(default)]
    pub tough: i64,
    #[serde(default)]
    pub caster_value: i64,
    #[serde(default)]
    pub item_grants: Vec<String>,
    #[serde(default)]
    pub attached_hero_rules: Vec<Vec<String>>,
    /// From `EPOCH_199_MARK_GRANTS`, on the unit a Hero joined or whose items give rules: who bears what (`losses`). Not a field of
    /// `Profile`; absent in every older record, and then no rule ends before the next activation.
    #[serde(default, deserialize_with = "crate::losses::recorded")]
    pub joined: Vec<crate::losses::Row>,
}

impl Profile {
    /// The recorded footprint as `SeparationChecker.shape_for_model` :267-278
    /// builds it. Anything but "oval" — including the "rect" the readers accept
    /// and the recorder never writes — is a ROUND base, which is exactly what
    /// that function does with a `base_is_square` unit.
    pub fn shape(&self) -> geom::BaseShape {
        if self.base_shape == "oval" && self.base_w_mm > 0.0 && self.base_d_mm > 0.0 {
            geom::BaseShape::Oval { w_mm: self.base_w_mm, d_mm: self.base_d_mm, yaw: 0.0 }
        } else {
            geom::BaseShape::Round
        }
    }
}

impl ProfileDyn {
    /// The reading the HEADER profile itself carries — what an act with no
    /// `prof` block answers with, and the baseline every comparison starts from.
    pub fn of(p: &Profile) -> ProfileDyn {
        ProfileDyn {
            special_rules: p.special_rules.clone(),
            tough: p.tough,
            caster_value: p.caster_value,
            item_grants: p.item_grants.clone(),
            attached_hero_rules: p.attached_hero_rules.clone(),
            joined: Vec::new(),
        }
    }

    /// `p` with this activation's reading in place of the header's.
    pub fn apply(&self, p: &Profile) -> Profile {
        let mut out = p.clone();
        out.special_rules = self.special_rules.clone();
        out.tough = self.tough;
        out.caster_value = self.caster_value;
        out.item_grants = self.item_grants.clone();
        out.attached_hero_rules = self.attached_hero_rules.clone();
        out
    }
}

/// NML-1073 M2-5b — interns the per-ACTIVATION profile table.
///
/// The header's own table is handed back unchanged while every unit's `prof`
/// block still reads the way the header does; the first activation that differs
/// (a hero falls, a spell grants a rule) gets ONE rebuild that is then reused
/// for as long as the reading holds. Pointer identity is load-bearing, not an
/// optimisation: `StaticsCache` keys the derived `UnitStatic` closure on
/// `Rc::ptr_eq`, so handing back a fresh `Rc` with identical contents would
/// rebuild the whole closure on every activation.
#[derive(Debug)]
pub struct ProfileCache {
    base: Rc<Profiles>,
    base_dyn: Vec<ProfileDyn>,
    last: Option<(Vec<ProfileDyn>, Rc<Profiles>)>,
    /// What the casters of this game can lend (`Profiles::lend`), and `base` with those entries: the table the game reads.
    books: Vec<Vec<String>>,
    game: Rc<Profiles>,
    /// What `losses::enter` asks, and at which epoch.
    reg: crate::Registries,
    rules_epoch: u32,
}

impl ProfileCache {
    pub fn new(base: Rc<Profiles>) -> ProfileCache {
        let base_dyn = base.list.iter().map(ProfileDyn::of).collect();
        ProfileCache { game: Rc::clone(&base), base, base_dyn, last: None, books: Vec::new(), reg: Default::default(), rules_epoch: 0 }
    }

    /// The cache of a game at `rules_epoch`: from 199 the tables it hands to the game carry the entries of the rules its casters
    /// can lend. `base` never does: a lent entry has its unit's id, and what is asked per unit is what is printed on it.
    pub fn for_game(base: Rc<Profiles>, reg: &mut crate::Registries, rules_epoch: u32) -> ProfileCache {
        let books = crate::mods::lent_by_spells(reg, &base, rules_epoch);
        let mut cache = ProfileCache { books, reg: crate::Registries::new(&reg.root), rules_epoch, ..ProfileCache::new(base) };
        cache.game = cache.with_lent(cache.base.list.clone(), &[]);
        cache
    }

    fn with_lent(&mut self, list: Vec<Profile>, now: &[ProfileDyn]) -> Rc<Profiles> {
        let mut table = Profiles { list, index: self.base.index.clone() };
        now.iter().for_each(|d| crate::losses::enter(&mut table, &mut self.reg, self.rules_epoch, &d.joined));
        table.lend(&self.books);
        Rc::new(table)
    }

    /// The table of an activation that changes no unit's profile.
    pub fn game(&self) -> &Rc<Profiles> {
        &self.game
    }

    /// The HEADER table this cache overrides — what `roster_of` has to resolve
    /// unit keys against, so a caller never has to carry the two side by side
    /// and let them drift apart.
    pub fn base(&self) -> &Rc<Profiles> {
        &self.base
    }

    /// The table THIS activation reads. `dyns` is in ROSTER order and
    /// `roster.profile[i]` names the profile entry each one overrides; `None`
    /// (a corpus without the block) keeps the header's reading for that unit.
    pub fn effective(&mut self, roster: &Roster, dyns: &[Option<ProfileDyn>]) -> Rc<Profiles> {
        let mut want = self.base_dyn.clone();
        for (i, d) in dyns.iter().enumerate() {
            if let (Some(d), Some(&pi)) = (d.as_ref(), roster.profile.get(i)) {
                if pi < want.len() {
                    want[pi] = d.clone();
                }
            }
        }
        if want == self.base_dyn {
            return Rc::clone(&self.game);
        }
        if let Some((k, t)) = self.last.as_ref() {
            if *k == want {
                return Rc::clone(t);
            }
        }
        let table = self.with_lent(self.base.list.iter().zip(&want).map(|(p, d)| d.apply(p)).collect(), &want);
        self.last = Some((want, Rc::clone(&table)));
        table
    }
}

/// How many `State::profile` reads found no profile (see there); logged on stderr, the 1st hit and every power of two.
pub static PROFILE_MISSES: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);

fn missing_profile(i: usize, pi: Option<usize>, table: usize) -> &'static Profile {
    thread_local! {
        static EMPTY: &'static Profile =
            Box::leak(Box::new(serde_json::from_str(r#"{"unit_id": "", "name": ""}"#).expect("an empty profile parses")));
    }
    let n = PROFILE_MISSES.fetch_add(1, std::sync::atomic::Ordering::Relaxed) + 1;
    if n.is_power_of_two() {
        eprintln!("[core-profile] unit #{i}: profile index {pi:?} outside the table of {table} - an empty profile read (hit #{n})");
    }
    EMPTY.with(|p| *p)
}

/// Capture order + the profile index per unit. Only `mods::sync_lent` writes it after capture (a
/// rule a spell lends), so clones share it (`clone_state` battle_sim.gd:463-505 keeps the GameUnit ref).
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Roster {
    pub keys: Vec<String>,
    pub index: HashMap<String, usize>,
    pub profile: Vec<usize>,
}

impl Roster {
    pub fn len(&self) -> usize {
        self.keys.len()
    }
    pub fn is_empty(&self) -> bool {
        self.keys.is_empty()
    }
}

fn f64_is_zero(v: &f64) -> bool {
    *v == 0.0
}

/// Per-unit modifier snapshot — `mods` is per clone, `mods_base` is the
/// capture-time reading and is never written (battle_sim.gd:475-479).
/// All are FLOATS, not integers: `BattleSim._apply_cast_effect`
/// (battle_sim.gd:976-982) adds `landed * modifier`, and `landed` is the D3
/// weight times the cast chance — a third of a half. A snapshot that has never
/// been cast on carries plain `0`, which is why the M1-2 port could type the
/// first three as ints and get away with it.
#[derive(Debug, PartialEq, Clone, Copy, Default, Deserialize, Serialize)]

pub struct Mods {
    #[serde(default)]
    pub hit: f64,
    #[serde(default)]
    pub def: f64,
    #[serde(default)]
    pub morale: f64,
    /// The cast-roll snapshot slot (epoch 62): `apply_cast_effect` writes the
    /// scaled spell `casting_mod` here, `casting_net_of` folds the ROUNDED
    /// reading into the cast target — mirror of the unit-rule ledger's
    /// `LiveMod.casting_mod` (EPOCH_6), for the spell-side debuff family.
    /// Written only from epoch 62 on; earlier records carry plain 0.
    // 16.09. (D-MAGIC step 3): the slot is new — a zero is NOT written back, so every record
    // recorded before it round-trips byte-identical (`state_of(plain).plain() == plain`, GATE P4)
    // and the table, which writes no `casting` key yet, keeps its reading. A landed casting
    // debuff (nonzero) is written and read like the other slots.
    #[serde(default, skip_serializing_if = "f64_is_zero")]
    pub casting: f64,
    #[serde(default)]
    pub range_in: f64,
    #[serde(default)]
    pub advance: f64,
    #[serde(default)]
    pub rush: f64,
}

#[derive(Debug, PartialEq, Clone, Copy, Deserialize, Serialize)]
pub struct Objective {
    pub pos: [f64; 3],
    #[serde(default)]
    pub owner: i64,
}

/// Marker-mission state from the solo controller, read by `score::score_hand`.
#[derive(Debug, PartialEq, Clone, Deserialize, Serialize)]
pub struct Marker {
    #[serde(default)]
    pub owned_by: i64,
    #[serde(default)]
    pub destructible: bool,
    #[serde(default)]
    pub destroyed: bool,
    /// `BattleSim.apply_destroy_step` (:405-423) stamps the destruction ORDER
    /// here; `vp_score_round`'s demolition branch (:365-383) reads it back to
    /// decide who collects the revenge VP.
    #[serde(default)]
    pub destroyed_seq: i64,
    #[serde(default, skip_serializing_if = "is_false")]
    pub carry: bool,
    #[serde(default = "no_carrier", skip_serializing_if = "is_no_carrier")]
    pub carried_by: i64,
    /// D10a: the VIP marker, moved at every round start while the defender controls it.
    #[serde(default, skip_serializing_if = "is_false")]
    pub mobile: bool,
    /// D10a: original edge (+/-1 for z, +/-2 for x), 0 = unset.
    #[serde(default, skip_serializing_if = "is_zero")]
    pub deploy_edge: i64,
    /// D12a: `Some("trap" | "relic" | "")` marks a secret marker (Smash & Grab); `None` = not secret.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub secret: Option<String>,
    /// D12a: the attacker has turned the marker up.
    #[serde(default, skip_serializing_if = "is_false")]
    pub revealed: bool,
    /// D12c: the attacker's view of an unrevealed secret marker — the kind is masked, only the
    /// fact that it IS one survives (`BattleSim.mask_secret_for`).
    #[serde(default, skip_serializing_if = "is_false")]
    pub secret_hidden: bool,
    /// D14.5: how far (inches) past the carrier's base edge a dropped relic lands; 0 = the default 1".
    #[serde(default, skip_serializing_if = "is_zero_f")]
    pub drop_in: f64,
    /// D14.5d: only the ATTACKER's units pick this relic up (Rescue: "if an attacking unit seizes the marker").
    #[serde(default, skip_serializing_if = "is_false")]
    pub attacker_only: bool,
}

fn is_zero(v: &i64) -> bool { *v == 0 }
fn is_zero_f(v: &f64) -> bool { *v == 0.0 }
fn no_carrier() -> i64 { -1 }
fn is_false(v: &bool) -> bool { !*v }
fn is_no_carrier(v: &i64) -> bool { *v == -1 }

impl Default for Marker {
    fn default() -> Self {
        Self { owned_by: 0, destructible: false, destroyed: false, destroyed_seq: 0,
            carry: false, carried_by: -1, mobile: false, deploy_edge: 0, secret: None, revealed: false, secret_hidden: false, drop_in: 0.0, attacker_only: false }
    }
}

/// The table controller shares eight small-base sidestep attempts per round.
/// The arena reuses that controller across both seats, so this is one ledger.
#[derive(Debug, PartialEq, Clone, Copy, Default, serde::Serialize, serde::Deserialize)]
pub struct SidestepBudget {
    pub round: i64,
    pub used: i64,
}

impl SidestepBudget {
    pub(crate) fn available(self, round: i64) -> bool {
        self.round != round || self.used < 8
    }
    pub(crate) fn spend(&mut self, round: i64) {
        self.used = if self.round == round { self.used.max(0) + 1 } else { 1 };
        self.round = round;
    }
}

/// Tray-exact series S1 — one living model as `SoloController.casualty_order`
/// (solo_controller.gd:9151-9220) ranks it: its weapon entries (unit-local name
/// ids into `State::kit_names`, duplicates kept, like the table's array), its
/// equipment count and its own Tough (`wounds_max`).
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Kit {
    pub weapons: Vec<u16>,
    pub equipment: u16,
    pub wounds_max: i64,
}

/// AoF: Regiments Advanced Rules v3.6.1, Unit Facing and Formation (pp.5-6; design L14): a regiment's pose as the table
/// set it. The anchor is the centre of the block's FRONT edge, kept with the facing and the starting size and never
/// derived from the surviving models (casualties come off the last rank, so they never move it).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct RegimentPose {
    /// The tray's yaw, Godot's `rotation.y` in radians: the front is the tray's local +Z.
    pub facing_rad: f64,
    /// The centre of the front edge, world `[x, y, z]` in metres.
    pub anchor: [f64; 3],
    /// Models per full rank (files).
    pub frontage: u8,
    /// The unit's models at the start of the game.
    pub start_models: u16,
}

/// The dynamic layer. `#[derive(Clone)]` reproduces `BattleSim.clone_state`
/// battle_sim.gd:463-505 exactly: positions/wounds/radii/mods/objectives/
/// markers_meta/destroy_seq are deep, roster + profiles + mods_base + los + the
/// vp blobs are shared `Rc`s, and `reserves` simply does not exist here — the
/// GDScript clone drops it, so every rollout node reads it as absent.
/// The answer of one unit in `State::near_terrain`. Test builds keep the models it was measured for, `None` when the unit had no
/// rule that asks: a rule that reads the answer after they moved or fell stops the test (`Ctx::beside_terrain`).
#[derive(Debug, Clone)]
pub struct Near {
    pub beside: bool,
    #[cfg(any(test, debug_assertions))]
    pub seen: Option<(Vec<[f32; 3]>, Vec<f64>)>,
}

impl PartialEq for Near {
    fn eq(&self, other: &Near) -> bool {
        self.beside == other.beside
    }
}

#[derive(Debug, PartialEq, Clone)]
pub struct State {
    pub sidestep_budget: SidestepBudget,
    pub roster: Rc<Roster>,
    pub profiles: Rc<Profiles>,
    pub round: i64,
    pub rounds_total: i64,
    pub scoring: Rc<str>,
    pub objectives: Vec<Objective>,
    pub markers_meta: Vec<Marker>,
    pub destroy_seq: Vec<i64>,
    /// Attack & Defend: the attacker's player slot (1 or 2); 0 = no roles (every older record).
    pub attacker: i64,
    pub vp: Option<Rc<serde_json::Value>>,
    pub vp_flavour: Option<Rc<serde_json::Value>>,
    pub vp_memo: Option<Rc<serde_json::Value>>,
    pub cast_events: Vec<Rc<serde_json::Value>>,
    // --- per-unit arrays, indexed by `roster` order (= capture order) ---
    pub player: Vec<i64>,
    /// Real owner seat per unit when it differs from the projected side in `player` (co-op).
    /// Empty whenever every unit's owner equals its side (all non-co-op games and old replays).
    pub owner: Vec<i64>,
    pub alive: Vec<i64>,
    pub activated: Vec<bool>,
    pub shaken: Vec<bool>,
    pub fatigued: Vec<bool>,
    pub in_cover: Vec<bool>,
    /// Most living models of the unit stand within 1" of any terrain, measured by `sim::mark_near_terrain` from
    /// `EPOCH_199_MARK_GRANTS`. EMPTY = not measured (`get`): the Grounded rules then read `in_cover`.
    pub near_terrain: Vec<Near>,
    pub aircraft: Vec<bool>,
    pub dormant: Vec<bool>,
    /// The strength a DORMANT unit keeps on the tray (`battle_sim.gd:1539-1544`
    /// writes `dormant_models`/`dormant_wounds` only inside its `if dormant:`
    /// arm, so a live unit carries `0` / `[]` here and nothing else means
    /// anything). Ambush Re-Deployment withdraws a DAMAGED unit into reserve
    /// (`solo_controller.gd:9951-9958`), so the arrival step has to rebuild it
    /// from these and not from `Profile.wounds_max`, which would heal it on the
    /// way back in.
    pub dormant_models: Vec<i64>,
    pub dormant_wounds: Vec<Vec<i64>>,
    pub casts: Vec<i64>,
    /// The accumulator tokens of a model that is Caster(X) and Spell Accumulator(X) at once (`caster_tokens::lends_value`);
    /// a Spell Accumulator that is no caster keeps its tokens in `casts`.
    pub lends: Vec<i64>,
    pub morale_bonus: Vec<i64>,
    pub ambush_arrived_round: Vec<i64>,
    pub earliest_arrival_round: Vec<i64>,
    pub wound_frac: Vec<f64>,
    pub positions: Vec<Vec<[f64; 3]>>,
    pub wounds: Vec<Vec<i64>>,
    pub radii: Rc<Vec<Vec<f64>>>,
    /// Per living model, its base's turn in radians (Godot's `rotation.y`), slot-aligned with
    /// `positions`/`wounds`/`radii`. An EMPTY list for a unit, or a missing one, means every
    /// model stands straight (0).
    pub base_turns: Rc<Vec<Vec<f64>>>,
    /// Tray-exact series S1: per living model, what the table's `casualty_order`
    /// reads (`Kit`), slot-aligned with `positions`/`wounds`/`radii`. An EMPTY
    /// list means the state carried none (every record before the key), and so
    /// does a MISSING unit entry (hand-built fixtures leave the Vec empty):
    /// readers use `get`, and keep the slot-order behaviour. `kit_names` maps the
    /// unit-local weapon ids back to names for `plain_of`.
    pub kits: Vec<Rc<Vec<Kit>>>,
    pub kit_names: Vec<Rc<Vec<String>>>,
    /// The input epoch keeps the bearer key absent when writing older Firefight games back out.
    pub command_epoch: u32,
    /// Command groups (ruling D16): per unit, the CURRENT slot of the model that carries its Banner or
    /// Musician, `None` once it is killed (or none carried). Kept by `kit_remove` / `kits_drop` as models leave; EMPTY =
    /// no unit carries one (every record before it: readers use `get`).
    pub cmd_bearer: Vec<Option<usize>>,
    /// KIT-BEARER-NAME (lead ruling 26.11.): the Musician's own bearer when another model than the Banner's carries it,
    /// kept like `cmd_bearer`. EMPTY (or a unit past its end) = the Musician rides with `cmd_bearer` (one model carries
    /// both, every record before it). Read through `musician_bearer`.
    pub cmd_musician: Vec<Option<usize>>,
    /// Caster Group (pending epoch 246): per unit, the CURRENT slot of the model that carries the unit's Caster rule,
    /// `None` once the last bearer falls; EMPTY = no unit carries one (every record before it).
    pub caster_bearer: Vec<Option<usize>>,
    /// Caster Group: per unit, true once this group's first cast attempt has locked its bearer for the game.
    pub caster_committed: Vec<bool>,
    /// Card numbers aligned with positions for Caster Group and Speed Debuff. Empty falls back to slot + 1.
    pub model_numbers: Vec<Vec<i64>>,
    /// Pending Speed Debuff picks per member. Empty for games without a pick.
    pub speed_debuff: Vec<Vec<crate::mods::SpeedDebuff>>,
    /// (slot, rule) for every rule a model lends through an item: its auras (names ending " Aura", from the kit's `auras`)
    /// and the other rules its item gives (the kit's `carries`). Shifts with `kit_remove`.
    pub bearers: Vec<Rc<Vec<(usize, String)>>>,
    /// Per unit: rule -> how many of its models had it from their items when the game began (auras aside; fallen models
    /// count). Empty, or a unit past the end = none, as every record before them.
    pub carried_rules: Vec<Rc<std::collections::BTreeMap<String, i64>>>,
    /// Per unit what each of its models carried when the board was read, and which of them stands in each slot now (`returned_gear`);
    /// empty below pending epoch 256.
    pub outfits: Rc<Vec<crate::returned_gear::Outfit>>,
    /// AoF: Regiments (RG-01, design L14): per unit, the pose the table set on a regiment's tray, `None` for every other
    /// unit. EMPTY = no unit carries one (every record before it, every other game system: readers use `regiment::block`).
    pub regiment: Vec<Option<RegimentPose>>,
    /// (unit, ranks) while a block's walk and the charge that ends it are judged (`regiment::walked`); `None` otherwise.
    pub walk_ranks: Option<(usize, u8)>,
    /// The inches rolled at the start of the activation whose move is judged (`start_step::own_of`); empty otherwise.
    pub walk_start: crate::start_rolls::StartInches,
    pub mods: Vec<Mods>,
    pub mods_base: Vec<Rc<Mods>>,
    /// `capture()`'s attachment keys resolved to ROSTER indices — battle_sim.gd:
    /// 1249-1258 stamps `attached` (a unit's attached heroes' snapshot keys, in
    /// capture order) and `attached_to` (its host's key, "" for none).
    /// `sim::in_unit_group` reads them and nothing ever writes
    /// them, so `clone_state` shares the reference (battle_sim.gd:490-494) and an
    /// `Rc` bump is the whole copy here. A key the roster does not carry is
    /// dropped: the GDScript puts it in the key set too, but the obstacle loop
    /// walks `next["units"]` and can never match it. Empty/None on a corpus
    /// recorded before NML-1073 S1.
    pub attached: Rc<Vec<Vec<usize>>>,
    pub attached_to: Rc<Vec<Option<usize>>>,
    pub los: Vec<Option<Rc<HashMap<String, bool>>>>,
    /// Dense n x n copy of `sees` (`sees_tab[i * n + j]` = `sees(i, key(j))`), derived from `los`
    /// and the roster by `rebuild_sees`; `None` = ask the String rows. Whoever writes `los` or
    /// grows the roster must call `rebuild_sees` (shared across clones, like `los` itself).
    pub sees_tab: Option<Rc<Vec<bool>>>,
    /// `State::los_clear` answers for this state, as
    /// a row-major n x n matrix in capture order: `los_pairs[i * n + j]` is true
    /// when the line of fire from unit i to unit j is clear. `None` = the state
    /// carried no `los_blocked` seam, and `State::los_clear` then returns true for
    /// every pair. Shared across clones because it is never rewritten — see the
    /// staleness note on `sim::resolve`.
    pub los_pairs: Option<Rc<Vec<bool>>>,
    // --- NML-1073 M2-0c/M2-0d gate reads, per unit, act corpus only ---
    /// `SoloController.sim_move_bands(unit)` at capture time — battle_sim.gd:1402.
    pub bands: Vec<Bands>,
    /// `[penalty_in, floor_in]` of `SoloController.melee_shroud_charge_in`
    /// (:5150), resolved at record time — `AiActRecorder._melee_shroud_params`.
    /// `None` = the victim carries no rule of the Melee-Shrouding family, and
    /// the charge reach is then the raw band.
    pub shroud: Vec<Option<[f64; 2]>>,
    /// `has_special_rule("Strider") or has_special_rule("Flying")` — the p.13
    /// difficult-terrain exemption (`AiActRecorder._stamp_gate_reads`).
    pub charge_no_difficult: Vec<bool>,
    /// `SoloController._move_base_radius_m(_moving_models(unit))` (:4735/:4915) —
    /// NOT `radii`: the gate measures unit PLUS attached heroes and floors at
    /// `SeparationChecker.DEFAULT_BASE_RADIUS_M`.
    pub charge_probe_r: Vec<f64>,
    // --- NML block B2b: the LIVE modifier ledger (see `crate::mods`) ---
    /// `main._solo_spell_mods` (main.gd:370) — the DICE path's own buff
    /// records, per unit. Written by the Utility-Buff arms on the tray path and
    /// read back at the roll; deep-cloned with the state like `mods` is, and
    /// deliberately NOT serialised: the table's own snapshot carries the NET
    /// (`SoloController.active_mod_net_of`, battle_sim.gd:1530), never records,
    /// so a captured state can only start this ledger empty.
    pub buffs: Vec<Vec<crate::mods::LiveMod>>,
    /// CAST-O7 / CC-8c: the buff / debuff effects THIS activation's casts landed (`tray_spell_effect`), once or round, effect-less
    /// spells included (those sit here only, never in `buffs`), as (unit, record, spent). `spent` turns true when
    /// `spend_once_except` removes a once record equal to it. A record placed and spent inside one activation is in neither the
    /// capture nor the end board, so the delta's before/after diff cannot name it; `delta_of` reads this list for both:
    /// `buffs_spent` takes the spent ones, `buffs_gained` the others. Cleared at the activation's start, not serialised (the
    /// `buffs` shape); empty on every path with no tray cast.
    pub cast_buffs: Vec<(usize, crate::mods::LiveMod, bool)>,
    /// Pre-attack beat buff / debuff records this activation placed (`record_buff`, `push_precision_target`), as
    /// `(unit, record, spent)`. `spent` turns true when `spend_once_except` removes an equal once record in the same
    /// activation; `delta_of` reads unspent entries into `beat_buffs_left` (deriving duration from `once` / `game`).
    /// Cleared at activation start and not serialised (same shape as `cast_buffs`).
    pub beat_buffs: Vec<(usize, crate::mods::LiveMod, bool)>,
    /// Whose Teleport / Ethereal reposition executed in this activation (`sim::teleport_beat`): each member it placed, or the unit placed
    /// as a whole. Cleared at activation start and not serialised (`plain_of` ignores it, same lifecycle as `beat_buffs`).
    pub beat_teleported: Vec<usize>,
    /// The lent rules (unit, record, offered by this activation) for the move after a volley that the core leaves to its player
    /// (`lent::offer`): the drag is judged by the unit's rules, so they stay as long as a printed rule allows it. The offer ends
    /// with that drag (the table's), when the unit starts again (`lent::end_offers`) and with the round. Not serialised.
    pub step_offered: Vec<(usize, crate::mods::LiveMod, bool)>,
    /// The rules lent to a unit after the move of its open activation: that move did not have them, so it does not use them up
    /// (`lent::moved`). Written by a cast after the move, read and cleared when the activation is resolved. Not serialised.
    pub lent_late: Vec<(usize, crate::mods::LiveMod)>,
    /// `EPOCH_94_PARITY_BATCH`: the casualty order measures a model's distance to the centroid the table's way (f32, see
    /// `casualty::casualty_order_of`). Set from the seams at the activation's start (`sim::resolve_with`), not serialised;
    /// false on every board that never ran one, so a capture reads the old order.
    pub casualty_f32: bool,
    /// `unit_properties["vs_mark_round"]` (main.gd:16752) — the once-per-
    /// activation stamp of the vs-target Mark arm, -1 for never.
    pub vs_mark_round: Vec<i64>,
    /// Block B5 — `unit_properties["hit_and_run_round"]` (solo_controller.gd:
    /// 9685), the once-per-ROUND stamp of the Hit & Run free move, -1 for
    /// never; the same shape as `vs_mark_round`.
    pub hit_and_run_round: Vec<i64>,
    /// `unit_properties["fired_round"]`: the round in which this member of a joined unit rolled attacks in the last volley of his unit, a miss
    /// counts; -1 when he did not. Kept by `sim::step_after` alone, and not the table's `shot_round`, which any member's shot sets.
    pub fired_round: Vec<i64>,
    /// `EPOCH_198_GRANT_SCOPE` (198): round stamp of the once-per-round end-of-activation Dash move (-1 = never).
    pub dash_round: Vec<i64>,
    /// Wave 4 (port-entrenched) — `unit_properties["moved_round"]`
    /// (main.gd:7786): the round of this unit's last EXECUTED move, -1 for
    /// never; the `hit_and_run_round` shape (self-clears by comparison).
    pub moved_round: Vec<i64>,
    /// Army books 3.6.1 (lead ruling R2): the round of the unit's last move made DURING ITS OWN ACTIVATION (`moved_round`
    /// counts every executed move; a consolidation in another unit's activation, a push or a fall does not count here).
    /// -1 for never. Read by `Ctx::unmoved_this_round` from `EPOCH_110_EDITION_361`.
    pub act_moved_round: Vec<i64>,
    /// Wave 4 — `unit_properties["delayed_action_round"]`
    /// (`SoloController.DELAYED_ACTION_STAMP`, solo_controller.gd:7950): the
    /// round this carrier already spent its once-per-round Pass Turn in, -1 for
    /// never. The `hit_and_run_round` shape, and it self-clears the same way —
    /// the reader compares against `State::round`, so a new round needs no
    /// sweep.
    pub delayed_action_round: Vec<i64>,
    /// Wave 4 — `unit_properties["activated_via_coordinate"]`
    /// (`GameUnit.mark_activated_via_coordinate`, game_unit.gd:323-329) as a
    /// ROUND, -1 for never: the round in which this unit took its activation
    /// from somebody else's Coordinate hand-off. The table keeps a bool and
    /// erases it at the round reset (game_unit.gd:351, "a unit coordinated in
    /// round 2 may hand off again in round 3"); a round stamp compared against
    /// `State::round` self-clears instead, the `hit_and_run_round` shape, so no
    /// sweep is needed. This is the rule's own anti-chain clause: "May not be
    /// used if this unit was activated via Coordinate."
    pub coordinate_via_round: Vec<i64>,
    /// Wave 4 follow-up — Reckless Piercing's round-scoped stamps
    /// (main.gd:16948-16967): `reckless_rolled_round` is the once-per-ROUND
    /// roll gate, `reckless_ap_round` the buff stamp on the bearer's chain
    /// (`unit_properties["reckless_ap_round"]`), `reckless_backfire_round`
    /// the enemies'-AP stamp (`unit_properties["reckless_backfire_round"]`).
    /// All -1 for never, the `vs_mark_round` shape.
    pub reckless_rolled_round: Vec<i64>,
    pub reckless_ap_round: Vec<i64>,
    pub reckless_backfire_round: Vec<i64>,
    /// EPOCH_38_WATCHBORN_LATCH — `unit_properties["versatile_pick_round"]`
    /// (the table's own per-unit round stamp): the round this unit made its
    /// once-per-ACTIVATION Versatile pick, -1 for never. One act per unit per
    /// round makes the round comparison the activation latch — the
    /// `hit_and_run_round` shape, no sweep needed. Read by the volley fold,
    /// the melee fold's versatile leg and the EV planner (`combat::profile_ev`)
    /// through the latched pick `sim::versatile_latch` stamps into the
    /// member's `Ctx`.
    pub versatile_pick_round: Vec<i64>,
    /// The latched pick of `versatile_pick_round`: 0 = none, 1 = +1 to hit,
    /// 2 = AP(+1) — the EV-best mode the FIRST eligible attack of the
    /// activation decided, reused by every later volley/charge of it.
    pub versatile_pick_mode: Vec<i64>,
    /// Wave 4 follow-up — `unit_properties["retreating_strike_round"]`
    /// (main.gd:5861/:5866): the once-per-ROUND stamp of the Retreating
    /// Strike, per bearer, -1 for never; the `hit_and_run_round` shape.
    pub retreating_strike_round: Vec<i64>,
    /// MOR-18 (`EPOCH_73_V36`) — `unit_properties["mind_control_moved_round"]`:
    /// the round Mind Control already MOVED this unit, -1 for never. A second
    /// bearer that picks it in the same round still forces its morale test (and
    /// the Shaken that follows), but the displacement is skipped; the
    /// `retreating_strike_round` shape self-clears at the round start.
    pub mind_control_moved_round: Vec<i64>,
    /// The unit's Growth markers. Earlier recordings include ignored wounds here.
    pub growth_markers: Vec<i64>,
    /// Regenerative Strength belongs to the bearer, including a hero attached to a host.
    pub growth_regenerative_strength: Vec<i64>,
    /// The last ROUND this unit's `per_round` marker ticked (main.gd:17011's
    /// once-per-round gate, `_solo_growth_round_start`) — the `hit_and_run_
    /// round` shape, -1 for never.
    pub growth_round: Vec<i64>,
    /// MEL-12 (`EPOCH_73_V36`) — `unit_properties["regenerative_strength_round"]`:
    /// the once-per-ROUND latch of the bearer's token dice, per member, -1 for
    /// never; the `growth_round` shape, no sweep needed.
    pub growth_strike_round: Vec<i64>,
    /// Wave 4 follow-up — `unit_properties["vengeance_markers"]` (main.gd:
    /// 5898): the Vengeance markers ON this unit, banked by the DESTROYER when
    /// a Vengeance unit fully dies (`sim::vengeance_on_kill`, the
    /// `growth_markers` shape). The markers sit on the chain HOST only
    /// (main.gd:5897's `chain[0]`), so the fold reads the host slot.
    pub vengeance_markers: Vec<i64>,
    /// Block B8 — `unit_properties["second_wind_used"]` (solo_controller.gd:
    /// 10474): per unit, ONCE per game — unlike every other ledger flag above,
    /// this never resets on a later round.
    pub second_wind_used: Vec<bool>,
    /// D19 (a), `EPOCH_67_MARKERS_BURSTS` — `unit_properties["surprise_attack_used"]`
    /// (`sim::tray_surprise_attack`): Surprise Attack's "first
    /// activation" latch, the `second_wind_used` shape — burns whether or not
    /// a target was found, never resets on a later round. Read by
    /// `sim::tray_surprise_attack` in place of the old `round != 1` gate.
    pub surprise_attack_used: Vec<bool>,
    /// Wave 4 — `unit_properties["reinforcement_spent"]` (main.gd:10344): the
    /// S5 withdraw-and-recreate promise, kept ONCE per unit and never reset on
    /// a later round, the `second_wind_used` shape. It is a per-UNIT flag and
    /// not a static, because the table's copy is a different GameUnit that has
    /// LOST the rule (`reinforcement_copy_rules`, solo_controller.gd:6055)
    /// while the core has one roster index for both — the statics are per
    /// PROFILE, so the two instances would share one.
    pub reinforcement_used: Vec<bool>,
    /// Round of the Second Wind grants below. -1 means none counted yet.
    pub second_wind_round: i64,
    /// Grants spent per army. Older records share a single count.
    pub second_wind_uses: Rc<BTreeMap<i64, i64>>,
    /// Starting carriers by army. Missing on old saves and pre-147 activation records.
    pub second_wind_start: Rc<HashMap<i64, i64>>,
    /// GF v3.5.1 "Limited" — "may only be used once per game"
    /// (`unit_properties["limited_used"]`, solo_controller.gd:7681-7722).
    /// Per unit, weapon names fired this game; never resets on a later round.
    pub limited_used: Rc<Vec<Vec<String>>>,
    /// Wave 3 — `unit_properties["piercing_tag_used"]` (main.gd:17015): the
    /// Piercing-Tag family's once-per-GAME placement stamp, per member (the
    /// acting unit or an attached hero), shared across all three family names
    /// — the table keeps ONE flag, not one per name. Never resets on a later
    /// round, the `second_wind_used` shape.
    pub piercing_tag_used: Vec<bool>,
    /// Wave 3 — `unit_properties["piercing_tag_markers"]` (main.gd:17023):
    /// the marker pool ON the tagged unit — added by the tagger's activation
    /// (`sim::tray_piercing_tag`), spent whole by the next volley at this
    /// unit for +AP per marker (main.gd:3123 AI / :9857 human, shooting only).
    pub piercing_tag_markers: Vec<i64>,
    /// Wave 3 batch D (`EPOCH_67_MARKERS_BURSTS`, D42 a) — set true on the
    /// tagged unit by the placement (`tray_piercing_tag`) only for the
    /// "Piercing Target" name (`unit_properties["piercing_tag_source"]`,
    /// act_recorder.gd `_ledger_of`): while true, `piercing_tag_spend` reads
    /// the pool WITHOUT zeroing it — the book text has no removal clause,
    /// unlike Tag/Spotter which still spend whole. False below the gate and
    /// for every other family name.
    pub piercing_tag_persistent: Vec<bool>,
    /// `EPOCH_199_MARK_GRANTS` — `unit_properties["piercing_spot_markers"]`: the Piercing Spotter tokens ON the unit, apart
    /// from the Tag's pool, because an attack removes any number of them (`sim::piercing_spot_spend`) and one Tag token.
    pub piercing_spot_markers: Vec<i64>,
    /// Wave 3 batch D (`EPOCH_67_MARKERS_BURSTS`, W3-4 a) — the round Piercing
    /// Spotter last rolled its 4+, per bearer (the `spot_round` shape): -1 =
    /// never. Below the gate `place_roll` stays dead data and the bearer's
    /// placement gates on `piercing_tag_used` instead, so this field is
    /// unread there.
    pub piercing_spot_round: Vec<i64>,
    /// Wave 3 — `unit_properties["storm_used_<rule>"]` (main.gd:17244): the
    /// Storm Attack family's ONCE-per-game flags, per unit the DISPLAY names
    /// already fired this game (the recorder stamps them off the same flags,
    /// act_recorder.gd `_ledger_of`); never resets on a later round.
    pub storm_used: Rc<Vec<Vec<String>>>,
    /// Wave 5 group (b) — the once-per-game FEAT latch, the Storm Attack
    /// shape: per unit, the DISPLAY names already declared this game
    /// (`unit_properties["speed_feat_used_<snake>"]`, solo_controller.gd:1712;
    /// the recorder stamps them off the same flags, act_recorder.gd
    /// `_ledger_of`'s `feats_used` block). Never resets on a later round —
    /// `uses_per_game` is once per GAME. The move seam's Speed Feat read
    /// (sim.rs) is gated on this latch and on `EPOCH_7_TABLE_RULES`, so a
    /// record below 7 never carries the key.
    pub feats_used: Rc<Vec<Vec<String>>>,
    /// Wave 5 — `unit_properties["teleport_used_this_activation"]` (main.gd
    /// :17456; the beat erases it at its start — reset semantics). The beat's
    /// reads sit behind `EPOCH_8_PLANNER_MENU` (#831's epoch-8 move).
    pub teleport_used: Vec<bool>,
    /// Wave 6 (`EPOCH_61_PRECISION_MARKERS`) — `unit_properties["spot_markers"]
    /// (main.gd:10067): the Precision Spotter marker pool ON this unit, added
    /// by a spotter's 4+ placement, spent whole by the next friendly volley
    /// (+1 to hit per marker, main.gd:3119 AI / :10429 human, shooting only).
    pub spot_markers: Vec<i64>,
    /// `unit_properties["tag_markers"]`: the Precision Tag pool ON this unit —
    /// the Spotter pool's once-per-game sister (X markers per placement, same
    /// +1-per-removed removal mapping).
    pub tag_markers: Vec<i64>,
    /// `unit_properties["spotted_round"]` (main.gd:10182): the round this
    /// unit's Precision Spotter last fired (the once-per-ACTIVATION gate) —
    /// the `vs_mark_round` shape, -1 for never.
    pub spot_round: Vec<i64>,
    /// The Precision family's once-per-GAME latches (the `feats_used` shape):
    /// per unit, the DISPLAY names already spent — "Precision Tag" /
    /// "Precision Target" (`unit_properties["precision_tag_used"]` /
    /// `["precision_target_used"]`, the recorder stamps them off the same
    /// flags, act_recorder.gd `_ledger_of`). Never resets on a later round.
    pub precision_used: Rc<Vec<Vec<String>>>,
    /// GF / GFF / AoF / AoFS / AoFR v3.6.1, Caster(X) (`EPOCH_179_CASTER_ONCE_PER_SPELL`):
    /// spell names already attempted by each caster in the current activation (per-activation
    /// memory only: cleared when the activation ends, on Second Wind, and at round refresh).
    pub spells_tried: Rc<Vec<Vec<String>>>,
}

/// Activation within one owner's roster. Only a folded hero supplies a host count.
/// A pre-139 recording refuses the lone hero where the live table lets it act.
pub fn activation_blocker(activated: bool, alive: i64, host_alive: Option<i64>, rules_epoch: u32) -> Option<&'static str> {
    if activated { return Some("activated"); }
    if alive <= 0 { return Some("destroyed"); }
    if host_alive? > 0 { return Some("attached"); }
    (!crate::acts::rule_on(rules_epoch, crate::acts::EPOCH_139_LONE_HERO_ACTIVATES)).then_some("legacy_host")
}

/// GF Core Rules v3.6.1 p.1 Playing the Game, p.2 Transport and Hero. AI cargo
/// already belongs to the automatic pool. A human owes one choice per independent
/// passenger on a deployed ride, even when the ride itself has acted.
/// Rows in army order: spent, alive, attached, ride reserve (-1 absent, 0 deployed, 1 held).
pub fn activation_supplement(human: bool, pool: usize, rows: &[[i64; 4]]) -> (Vec<usize>, usize) {
    if !human { return (Vec::new(), pool); }
    let mut pending = Vec::new();
    for (i, &[spent, alive, attached, ride]) in rows.iter().enumerate() {
        if ride == 0 && attached == 0
            && activation_blocker(spent != 0, alive, None, crate::acts::CURRENT_RULES_EPOCH).is_none()
        {
            pending.push(i);
        }
    }
    let total = pool + pending.len();
    (pending, total)
}

/// Live table only. Ambush holds the unit and its passengers off table. Only AI cargo auto-activates
/// to disembark (Solo p.58). A lone hero already acted on the table before recordings caught up at 139.
pub fn live_unit_eligible(activated: bool, alive: i64, host_alive: Option<i64>, held: bool,
    ride_held: Option<bool>, ai: bool) -> bool {
    !held && ride_held.is_none_or(|reserved| ai && !reserved)
        && activation_blocker(activated, alive, host_alive, crate::acts::CURRENT_RULES_EPOCH).is_none()
}

fn second_wind_uses_key(epoch: u32, player: i64) -> i64 {
    if crate::acts::rule_on(epoch, crate::acts::EPOCH_199_MARK_GRANTS) { player } else { -1 }
}

impl State {
    pub fn second_wind_uses_at(&self, epoch: u32, player: i64) -> i64 {
        if self.second_wind_round != self.round { return 0; }
        self.second_wind_uses.get(&second_wind_uses_key(epoch, player)).copied().unwrap_or(0)
    }

    pub fn set_second_wind_uses(&mut self, epoch: u32, player: i64, uses: i64) {
        let counts = Rc::make_mut(&mut self.second_wind_uses);
        if self.second_wind_round != self.round {
            counts.clear();
            self.second_wind_round = self.round;
        }
        counts.insert(second_wind_uses_key(epoch, player), uses);
    }

    /// NML-1073 M5 D1-B4b — may unit `i` take an activation of its OWN this
    /// round? `SoloController.can_activate` (solo_controller.gd:405-411) ends on
    /// `not u.is_attached()`: a joined hero NEVER activates alone. It acts
    /// inside its host's activation — firing its own guns in the host's volley
    /// (`main._run_ai_shooting` :2954-2958) and moving with the host's models
    /// (`SoloController._moving_models` :5319-5321, which walks
    /// `get_alive_models_with_attached()`).
    ///
    /// The other three terms are the GDScript planner's own pool filter
    /// verbatim (ai_planner.gd:27, :131, :645): the unit's side, its `activated`
    /// flag and a living model — and they are ALL the filter unless
    /// `hero_attach` is on. `BattleSim`/`AiPlanner` never refuse a joined hero
    /// (only `SoloController` does, one layer up), and a table RECORDING carries
    /// attachment on every host, so an unconditional refusal here would move
    /// every recorded rollout value and redden GATE G5. `Seams::hero_attach`
    /// (io.rs) is therefore the switch, default OFF.
    ///
    /// From `EPOCH_139_LONE_HERO_ACTIVATES` the fold has the table's own
    /// exception: a joined hero whose host is wiped out activates on its own
    /// (GF Advanced Rules v3.5.1 p.14, "fights on alone"). Below 139 the answer
    /// is the old one, so every record stamped 138 or below replays unchanged.
    pub fn can_activate(&self, i: usize, player: i64, hero_attach: bool, rules_epoch: u32) -> bool {
        // GF Advanced Rules v3.5.1 p.14: a joined hero whose host unit is wiped out "fights on alone" — it IS the
        // unit now and activates on its own (`SoloController.is_eligible` solo_controller.gd:561-571, NML-1087).
        // Below `EPOCH_139_LONE_HERO_ACTIVATES` every joined hero is refused, as the core always answered.
        let host_alive = self.attached_to[i].filter(|_| hero_attach)
            .map(|host| self.alive.get(host).copied().unwrap_or(0));
        self.player[i] == player
            && activation_blocker(self.activated[i], self.alive[i], host_alive, rules_epoch).is_none()
    }

    /// The TABLE's activation reading (`SoloController.is_eligible`): the joined-hero fold (`hero_attach` on) with
    /// the lone-hero exception. The `NmlCore.unit_can_activate` door answers exactly this.
    pub fn can_activate_table(&self, i: usize, player: i64, rules_epoch: u32) -> bool {
        self.can_activate(i, player, true, rules_epoch)
    }
    /// The slots of unit `u` whose living model carries `rule` through an item (exact name, no rating), in slot order.
    pub fn carrier_slots<'a>(&'a self, u: usize, rule: &'a str) -> impl Iterator<Item = usize> + 'a {
        self.bearers.get(u).into_iter().flat_map(|b| b.iter()).filter(move |b| b.1 == rule).map(|b| b.0)
    }

    /// How many living models of unit `u` carry `rule` through an item.
    pub fn carrier_count(&self, u: usize, rule: &str) -> i64 {
        self.carrier_slots(u, rule).count() as i64
    }

    /// How many models of unit `u` had `rule` from their items when the game began; 0 = no item of a model gives it.
    pub fn carried_at_start(&self, u: usize, rule: &str) -> i64 {
        self.carried_rules.get(u).and_then(|c| c.get(rule).copied()).unwrap_or(0)
    }

    /// Tray-exact S1b: slot `i` of unit `u` left the table — its kit goes with it, so `kits`
    /// stays slot-aligned with `positions`. A no-op when the unit carries none.
    pub fn kit_remove(&mut self, u: usize, i: usize) {
        crate::returned_gear::falls(self, u, i);
        if let Some(k) = self.kits.get_mut(u).filter(|k| i < k.len()) {
            Rc::make_mut(k).remove(i);
        }
        if let Some(a) = self.bearers.get_mut(u).filter(|a| !a.is_empty()) {
            let a = Rc::make_mut(a);
            a.retain(|b| b.0 != i);
            a.iter_mut().filter(|b| b.0 > i).for_each(|b| b.0 -= 1);
        }
        // the command-group bearers: killed with their slot, else they move up past a removed slot before them
        for b in [self.cmd_bearer.get_mut(u), self.cmd_musician.get_mut(u)].into_iter().flatten() {
            *b = match *b {
                Some(s) if s == i => None,
                Some(s) if s > i => Some(s - 1),
                other => other,
            };
        }
        crate::caster_group::compact(self, u, i);
        crate::mods::sync_lent(self, u);   // from here on every reader takes the rules that are left to the joined unit
    }

    /// KIT-BEARER-NAME: the Musician's bearer of unit `u` - its own slot when one is kept, else the Banner's (`cmd_bearer`).
    /// `None` = no list of bearers at all, `Some(None)` = killed.
    pub fn musician_bearer(&self, u: usize) -> Option<Option<usize>> {
        self.cmd_musician.get(u).or(self.cmd_bearer.get(u)).copied()
    }

    pub fn carries_command(&self, u: usize) -> bool {
        crate::rules::carries_command(&self.profile(u).game_system, &self.profile(u).special_rules, self.command_epoch)
    }

    /// Ruling D16: the bearer a command group starts with when nothing names one - the LAST slot (no per-model data
    /// marks the carrier yet; KIT-BEARER-NAME), so it is removed last under slot order. `None` for every other unit.
    pub fn initial_cmd_bearer(&self, u: usize) -> Option<usize> {
        (self.carries_command(u) && !self.positions.get(u).is_none_or(|p| p.is_empty())).then(|| self.positions[u].len() - 1)
    }

    /// Ruling D16: the default command-group picks for unit `u` at deployment end - the two nearest living friendly units by
    /// unit-centre distance, ties by unit key; empty for a unit without a command group. Pure: the deployer calls it once
    /// and writes the answer into the profile (`Profile::command_picks`); the core never recomputes it mid-game.
    pub fn default_command_picks(&self, u: usize) -> Vec<String> {
        if !self.carries_command(u) || self.positions[u].is_empty() {
            return Vec::new();
        }
        let xz = |o: usize| { let c = crate::geom::centre(&self.positions[o]); [f64::from(c[0]), f64::from(c[2])] };
        let others: Vec<(String, i64, bool, [f64; 2])> = (0..self.units()).filter(|&o| o != u && !self.positions[o].is_empty())
            .map(|o| (self.roster.keys[o].clone(), self.player[o], self.alive[o] > 0, xz(o))).collect();
        crate::rules::default_command_picks_of(self.player[u], xz(u), &others)
    }

    /// Tray-exact S1b: the unit's slots changed in a way no kit can follow (all models gone,
    /// or a body came back whose kit is unknown) — it carries none from here (slot order).
    pub fn kits_drop(&mut self, u: usize) {
        crate::returned_gear::forget(self, u);
        if let Some(k) = self.kits.get_mut(u).filter(|k| !k.is_empty()) {
            *k = Rc::new(Vec::new());
        }
        if let Some(a) = self.bearers.get_mut(u) {
            *a = Rc::default();
        }
        // a unit with no model left has no bearer; a revived body is not the bearer come back
        if self.positions.get(u).is_some_and(|p| p.is_empty()) {
            if let Some(picks) = self.speed_debuff.get_mut(u) { picks.clear(); }
            for b in [self.cmd_bearer.get_mut(u), self.cmd_musician.get_mut(u)].into_iter().flatten() {
                *b = None;
            }
        }
        crate::mods::sync_lent(self, u);   // from here on every reader takes the rules that are left to the joined unit
        crate::caster_group::sync(self, u, self.command_epoch);
    }

    /// Did `u` arrive from reserve this round? GF and AoF Core Rules v3.6.1 p. 2, Hero: a joined Hero arrives with its unit, and only
    /// the unit is stamped; from `EPOCH_199_MARK_GRANTS` that stamp counts for the Hero's own rules too.
    pub fn arrived_now(&self, u: usize) -> bool {
        self.ambush_arrived_round[u] == self.round || crate::acts::rule_on(self.command_epoch, crate::acts::EPOCH_199_MARK_GRANTS)
            && self.attached_to[u].is_some_and(|host| self.ambush_arrived_round[host] == self.round)
    }

    /// Transport (GF Core Rules 3.6.1 p.2). A passenger keeps its wounds and kits until exit.
    pub fn on_field(&self, u: usize) -> bool {
        self.alive[u] > 0 && (!self.positions[u].is_empty() || !crate::acts::rule_on(self.command_epoch, crate::acts::EPOCH_199_MARK_GRANTS))
    }

    /// Is `u` a Hero that counts with its unit? GF and AoF Core Rules v3.6.1 p. 2, Hero: from `EPOCH_199_MARK_GRANTS` the first
    /// living Hero of a unit without own models is that unit, so whoever looks for a unit finds it.
    pub fn joined(&self, u: usize) -> bool {
        self.attached_to[u].is_some_and(|host| self.alive[host] > 0 || !crate::acts::rule_on(self.command_epoch, crate::acts::EPOCH_199_MARK_GRANTS)
            || self.attached[host].iter().find(|&&h| self.alive[h] > 0) != Some(&u))
    }

    pub fn model_slots(&self, u: usize) -> usize {
        if self.alive[u] > 0 && !self.on_field(u) { self.alive[u] as usize } else { self.positions[u].len() }
    }

    pub fn units(&self) -> usize {
        self.roster.len()
    }
    pub fn key(&self, i: usize) -> &str {
        &self.roster.keys[i]
    }
    /// Real owner seat of unit `i`: reads `owner[i]` when present, else `player[i]`.
    pub fn owner_of(&self, i: usize) -> i64 { self.owner.get(i).copied().unwrap_or(self.player[i]) }
    /// Combined count for the activation summary and the existing observation column.
    pub fn growth_total(&self, i: usize) -> i64 {
        self.growth_markers[i] + self.growth_regenerative_strength[i]
    }
    /// Unit `i`'s profile. An index past the roster or the table (a malformed capture; the loader's `roster_of`
    /// refuses an unknown key, so a decoded board never has one) reads an empty profile and is logged, never a panic.
    pub fn profile(&self, i: usize) -> &Profile {
        let pi = self.roster.profile.get(i).copied();
        match pi.and_then(|pi| self.profiles.list.get(pi)) {
            Some(p) => p,
            None => missing_profile(i, pi, self.profiles.list.len()),
        }
    }
    /// Game-system book for unit `i` (falls back to `"gf"` when a synthetic test omits `profiles.list` entries).
    pub fn book(&self, i: usize) -> &'static crate::rules::Book {
        let sys = self.roster.profile.get(i)
            .and_then(|&pi| self.profiles.list.get(pi))
            .map_or("", |p| p.game_system.as_str());
        crate::rules::book(sys)
    }
    /// The unit's recorded base footprint — `Profile::shape`, per unit, so an
    /// attached hero (its own roster slot) answers with its own base.
    pub fn base_shape(&self, i: usize) -> geom::BaseShape {
        self.profile(i).shape()
    }
    /// The footprint of model `model` of unit `i`: its oval base turned by its recorded base turn from
    /// `PENDING_EPOCH_TURNED_OVAL_BASE` on; below it (or with no turn recorded) the unturned `base_shape`.
    pub fn shape_at(&self, i: usize, model: usize) -> geom::BaseShape {
        if !crate::acts::rule_on(self.command_epoch, crate::acts::PENDING_EPOCH_TURNED_OVAL_BASE) {
            return self.base_shape(i);
        }
        match self.base_shape(i) {
            geom::BaseShape::Oval { w_mm, d_mm, .. } => {
                let yaw = self.base_turns.get(i).and_then(|t| t.get(model)).copied().unwrap_or(0.0);
                geom::BaseShape::Oval { w_mm, d_mm, yaw: geom::base_turn(yaw as f32, self.command_epoch) }
            }
            other => other,
        }
    }
    /// Drop model `slot` of unit `u` from both per-model lists, as a casualty does.
    pub(crate) fn remove_model_at(&mut self, u: usize, slot: usize) {
        self.keep_model_numbers(u, self.radii[u].len());
        if let Some(picks) = self.speed_debuff.get_mut(u) {
            picks.retain_mut(|p| {
                if p.0 == slot { return false; }
                if p.0 > slot { p.0 -= 1; }
                true
            });
        }
        if slot < self.radii[u].len() {
            Rc::make_mut(&mut self.radii)[u].remove(slot);
        }
        if self.base_turns.get(u).is_some_and(|t| slot < t.len()) {
            Rc::make_mut(&mut self.base_turns)[u].remove(slot);
        }
        if self.model_numbers.get(u).is_some_and(|n| slot < n.len()) {
            self.model_numbers[u].remove(slot);
        }
    }
    /// Insert a revived model at `slot` of unit `u`: its radius `r`, and its turn 0 (straight) only
    /// when the unit already carries a turn list.
    pub(crate) fn insert_model_at(&mut self, u: usize, slot: usize, r: f64) {
        self.keep_model_numbers(u, self.radii[u].len());
        if let Some(picks) = self.speed_debuff.get_mut(u) {
            for p in picks.iter_mut().filter(|p| p.0 >= slot) { p.0 += 1; }
        }
        Rc::make_mut(&mut self.radii)[u].insert(slot, r);
        if let Some(len) = self.base_turns.get(u).map(Vec::len).filter(|&len| len > 0) {
            Rc::make_mut(&mut self.base_turns)[u].insert(slot.min(len), 0.0);
        }
        if let Some(numbers) = self.model_numbers.get_mut(u).filter(|n| !n.is_empty()) {
            // Distinguish returned bases for picks while keeping them outside the card's positive numbers.
            let number = if crate::acts::rule_on(self.command_epoch, crate::acts::PENDING_EPOCH_SPEED_DEBUFF_MODEL) {
                numbers.iter().copied().min().unwrap_or(0).min(0).saturating_sub(1)
            } else { 0 };
            numbers.insert(slot.min(numbers.len()), number);
        }
    }
    /// Clear both per-model lists of unit `u` when it leaves the table.
    pub(crate) fn clear_models(&mut self, u: usize) {
        // Retire the group while the card's model numbers are still slot-aligned (the wounds are gone by now).
        crate::caster_group::sync(self, u, self.command_epoch);
        if let Some(picks) = self.speed_debuff.get_mut(u) { picks.clear(); }
        Rc::make_mut(&mut self.radii)[u].clear();
        if self.base_turns.get(u).is_some_and(|t| !t.is_empty()) {
            Rc::make_mut(&mut self.base_turns)[u].clear();
        }
        if let Some(numbers) = self.model_numbers.get_mut(u) {
            numbers.clear();
        }
    }
    /// Replace unit `u`'s model radii with a fresh full-strength list; fresh models stand straight
    /// (empty turn list).
    pub(crate) fn replace_models(&mut self, u: usize, radii: Vec<f64>) {
        Rc::make_mut(&mut self.radii)[u] = radii;
        if self.base_turns.get(u).is_some_and(|t| !t.is_empty()) {
            Rc::make_mut(&mut self.base_turns)[u].clear();
        }
    }
    /// Add one new unit slot with no models yet; it carries no turns (absent means straight).
    pub(crate) fn push_empty_models(&mut self) {
        Rc::make_mut(&mut self.radii).push(Vec::new());
    }
    /// Permute the first `r` model slots of unit `u` by `perm` (new slot -> old slot), as
    /// `align_restored_slots` does; a non-empty turn list moves with its radii.
    pub(crate) fn permute_models(&mut self, u: usize, r: usize, perm: &[usize]) {
        crate::returned_gear::reorder(self, u, perm);
        let old_r: Vec<f64> = self.radii[u][..r].to_vec();
        for (new_slot, &old_slot) in perm.iter().take(r).enumerate() {
            Rc::make_mut(&mut self.radii)[u][new_slot] = old_r[old_slot];
        }
        if self.base_turns.get(u).is_some_and(|t| !t.is_empty() && t.len() >= r) {
            let old_t: Vec<f64> = self.base_turns[u][..r].to_vec();
            for (new_slot, &old_slot) in perm.iter().take(r).enumerate() {
                Rc::make_mut(&mut self.base_turns)[u][new_slot] = old_t[old_slot];
            }
        }
    }
    /// `BattleSim.sees` battle_sim.gd:683-686 — no matrix means everyone sees
    /// everyone; a present matrix defaults an unlisted key to `true`.
    pub fn sees(&self, i: usize, other_key: &str) -> bool {
        match &self.los[i] {
            None => true,
            Some(m) => *m.get(other_key).unwrap_or(&true),
        }
    }

    /// Re-derive `sees_tab` from `los` + roster: the same `unwrap_or(true)` rule as `sees`, once.
    pub fn rebuild_sees(&mut self) {
        let n = self.units();
        self.sees_tab = self.los.iter().any(Option::is_some).then(|| {
            let mut t = vec![true; n * n];
            for (i, row) in self.los.iter().enumerate() {
                if let Some(m) = row {
                    for j in 0..n {
                        t[i * n + j] = *m.get(self.key(j)).unwrap_or(&true);
                    }
                }
            }
            Rc::new(t)
        });
    }

    /// `sees(i, key(j))` by index: one table read instead of a String-keyed hash lookup.
    #[inline]
    pub fn sees_idx(&self, i: usize, j: usize) -> bool {
        let Some(t) = &self.sees_tab else { return self.sees(i, self.key(j)) };
        let v = t[i * self.units() + j];
        debug_assert_eq!(v, self.sees(i, self.key(j)), "sees_tab is stale: a writer of `los` skipped rebuild_sees");
        v
    }

    /// The line-of-fire check in `State::los_clear` reads the recorded
    /// answers. No matrix = no `los_blocked` seam on the state = clear for
    /// every pair, which is what an ARENA state is: only the trainer twin
    /// (`tools/core_selfplay.gd:675`) ever stamps that Callable.
    ///
    /// Lives here, beside `sees`, because two callers now ask it — the resolve
    /// (`sim.rs`) and, under `Tuning::shoot_los`, the menu — and one rule with
    /// two copies is one rule that drifts.
    #[inline]
    pub fn los_clear(&self, i: usize, j: usize) -> bool {
        match &self.los_pairs {
            None => true,
            Some(m) => m[i * self.units() + j],
        }
    }
}

#[cfg(test)]
mod lone_hero_tests {
    use super::*;
    use crate::acts::{read_act_header, EPOCH_138_GENERIC_AURA, EPOCH_139_LONE_HERO_ACTIVATES};
    use crate::io::state_from_json;

    const HEADER: &str = r#"{"kind":"header","knobs":{},"profiles":{"a":{"unit_id":"a","name":"Squad","quality":4,"defense":4,"tough":1,"wounds_max":[1],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"robot_legions","special_rules":[],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[]},"ah":{"unit_id":"ah","name":"Leader","quality":4,"defense":4,"tough":3,"wounds_max":[3],"model_count":1,"caster_value":0,"base_radius":0.016,"game_system":"gf","faction_folder":"robot_legions","special_rules":["Hero"],"item_grants":[],"attached_hero_rules":[],"move_bands":{"advance":6.0,"rush":12.0},"weapons":[]}}}"#;

    fn state(host_alive: i64, host_wounds: &str, host_radii: &str, host_positions: &str) -> State {
        let header = read_act_header(HEADER).expect("header");
        let mut cache = ProfileCache::new(header.profiles);
        let mut roster = None;
        let plain = format!(
            r#"{{"round":1,"rounds_total":4,"scoring":"end","units":{{"a":{{"player":2,"alive":{host_alive},"wounds":{host_wounds},"radii":{host_radii},"positions":{host_positions},"in_cover":false,"shaken":false,"fatigued":false,"activated":false,"casts":0,"morale_bonus":0,"aircraft":false,"dormant":false,"ambush_arrived_round":-1,"earliest_arrival_round":-1,"wound_frac":0.0,"mods":{{}},"mods_base":{{}},"bands":{{"advance":6.0,"rush":12.0}},"attached":["ah"]}},"ah":{{"player":2,"alive":1,"wounds":[3],"radii":[0.016],"positions":[[0.0254,0.0,0.0]],"in_cover":false,"shaken":false,"fatigued":false,"activated":false,"casts":0,"morale_bonus":0,"aircraft":false,"dormant":false,"ambush_arrived_round":-1,"earliest_arrival_round":-1,"wound_frac":1.0,"mods":{{}},"mods_base":{{}},"bands":{{"advance":6.0,"rush":12.0}},"attached_to":"a"}}}}}}"#
        );
        state_from_json(&plain, &mut cache, &mut roster).expect("state")
    }

    fn wiped_host() -> State {
        state(0, "[]", "[]", "[]")
    }

    fn living_host() -> State {
        state(1, "[1]", "[0.016]", "[[0.0,0.0,0.0]]")
    }

    #[test]
    fn activation_reasons_distinguish_the_legacy_lone_hero_gap() {
        let epoch = EPOCH_139_LONE_HERO_ACTIVATES;
        assert_eq!(activation_blocker(false, 1, None, epoch), None);
        assert_eq!(activation_blocker(true, 1, None, epoch), Some("activated"));
        assert_eq!(activation_blocker(false, 0, None, epoch), Some("destroyed"));
        assert_eq!(activation_blocker(false, 1, Some(1), epoch), Some("attached"));
        assert_eq!(activation_blocker(false, 1, Some(0), epoch), None);
        assert_eq!(activation_blocker(false, 1, Some(0), EPOCH_138_GENERIC_AURA), Some("legacy_host"));
    }

    #[test]
    fn activation_supplement_counts_only_independent_passengers_in_roster_order() {
        let rows = [[0, 2, 0, 0], [1, 1, 0, 0], [0, 1, 1, 0], [0, 0, 0, 0],
                    [0, 1, 0, 1], [0, 1, 0, -1], [0, 1, 0, 0]];
        assert_eq!(activation_supplement(true, 3, &rows), (vec![0, 6], 5));
        assert_eq!(activation_supplement(false, 3, &rows), (vec![], 3));
    }

    #[test]
    fn live_activation_only_auto_picks_passengers_of_the_ai_in_a_deployed_ride() {
        for ai in [false, true] {
            for ride in [None, Some(false), Some(true)] {
                let expected = ride.is_none() || (ai && ride == Some(false));
                assert_eq!(live_unit_eligible(false, 1, None, false, ride, ai), expected);
                assert_eq!(live_unit_eligible(false, 1, Some(0), false, ride, ai), expected);
                assert!(!live_unit_eligible(false, 1, Some(1), false, ride, ai));
                assert!(!live_unit_eligible(false, 1, None, true, ride, ai));
                assert!(!live_unit_eligible(true, 1, None, false, ride, ai));
                assert!(!live_unit_eligible(false, 0, None, false, ride, ai));
            }
        }
    }

    /// GF Advanced Rules v3.5.1 p.14: a lone joined hero "fights on alone" and
    /// activates on its own from `EPOCH_139_LONE_HERO_ACTIVATES`; below it the
    /// core keeps its old answer (a joined hero never activates alone).
    #[test]
    fn a_lone_hero_activates_from_epoch_139_and_not_at_138() {
        let st = wiped_host();
        let hero = 1;
        assert_eq!(st.attached_to[hero], Some(0), "the hero is joined to the host");
        assert!(!st.can_activate_table(hero, 2, EPOCH_138_GENERIC_AURA), "at 138 the hero stays folded into its dead host");
        assert!(!st.can_activate_table(hero, 2, 0), "at 0 the pre-139 answer is unchanged");
        assert!(st.can_activate_table(hero, 2, EPOCH_139_LONE_HERO_ACTIVATES), "from 139 the lone hero activates");
        assert!(st.can_activate_table(hero, 2, crate::acts::CURRENT_RULES_EPOCH), "a fresh record plays at the live epoch");
        assert!(!st.can_activate_table(hero, 1, EPOCH_139_LONE_HERO_ACTIVATES), "the enemy still cannot activate it");
    }

    /// A hero whose host still has a living model activates with it, never on its own — the old rule holds at 139 too.
    #[test]
    fn a_hero_with_a_living_host_still_activates_with_it() {
        let st = living_host();
        assert!(st.can_activate_table(0, 2, EPOCH_139_LONE_HERO_ACTIVATES), "the host activates");
        assert!(!st.can_activate_table(1, 2, EPOCH_139_LONE_HERO_ACTIVATES), "the hero acts inside its living host");
        assert!(!st.can_activate_table(1, 2, EPOCH_138_GENERIC_AURA), "and below 139 the same");
    }

    /// The `NmlCore.unit_can_activate` door answers `can_activate_table`; that is exactly the internal
    /// `can_activate(.., hero_attach = true, ..)`, at every epoch, on both fixtures.
    #[test]
    fn the_unit_can_activate_door_answers_the_internal_can_activate() {
        for st in [wiped_host(), living_host()] {
            for epoch in [0, EPOCH_138_GENERIC_AURA, EPOCH_139_LONE_HERO_ACTIVATES, crate::acts::CURRENT_RULES_EPOCH] {
                for i in 0..st.units() {
                    assert_eq!(
                        st.can_activate_table(i, 2, epoch),
                        st.can_activate(i, 2, true, epoch),
                        "the door's answer parts from the internal value for unit {i} at epoch {epoch}"
                    );
                }
            }
        }
    }
}
