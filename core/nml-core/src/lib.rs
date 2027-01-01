//! Niemandsland fast rules core — NML-1073, milestone 1.
//!
//! At milestone 1 the game loaded none of this crate. It started as a standalone Rust port of
//! the GDScript rollout node (`BattleSim` + `AiMissionEval`); the JSONL node
//! corpus written by the original planner and read by `io` is the contract between the two.
//! At that milestone each ported function named its GDScript origin as `file:line`.

pub mod acts;
pub mod activation;
pub mod ai_sections;
pub mod arbitration;
pub mod boardgen;
pub mod buff_grants;
pub mod cast_move_ev;
pub mod caster_group;
pub mod caster_tokens;
pub mod casualty;
pub mod charge_ev;
pub mod coherency;
pub mod combat;
pub mod dangerous;
pub mod deployment;
pub mod dice;
pub mod doctrine;
pub mod effect;
pub mod estimate;
pub mod profile_ev;
pub mod fasthash;
pub mod gate;
pub mod fitted;
pub mod geom;
pub mod io;
pub mod joined_auras;
pub mod landing;
pub mod lent;
pub mod losses;
pub mod limited;
pub mod logline;
pub mod menu;
pub mod mission;
pub mod model_allowance;
pub(crate) mod placement;
pub mod mods;
pub mod mv;
pub mod objectives;
pub mod parry_choice;
pub mod pass_turn;
pub mod plan;
pub mod policy;
pub mod playout;
pub mod playout_memo;
pub mod regiment;
pub mod regiment_arrival;
pub mod regiment_exit;
mod regiment_face;
pub mod regiment_move;
mod regiment_terrain;
pub mod returned_gear;
pub mod rng;
pub mod rollout;
pub mod round;
pub mod rows;
pub mod rules;
pub mod safe_memo;
pub mod score;
pub mod shot_refusal;
pub mod sight;
pub mod sim;
pub mod spell;
pub mod spell_ev;
pub mod step;
pub mod start_rolls;
pub mod state;
mod strike_back_pick;
pub mod terrain;
pub mod tokens;
#[cfg(test)]
mod tests;
pub mod unit;

/// `BattleSim.IN2M` — battle_sim.gd:11. Table units are metres, the book is inches.
pub const IN2M: f64 = 0.0254;
/// `SoloController.OBJECTIVE_CONTROL_IN` — solo_controller.gd:21.
pub const OBJECTIVE_CONTROL_IN: f64 = 3.0;
/// `BattleSim.CONTROL_EPS` — battle_sim.gd:656, the float guard on the 3" ring.
pub const CONTROL_EPS: f64 = 0.001;
/// `AiMissionEval.DISCOUNT` — ai_mission_eval.gd:11.
pub const DISCOUNT: f64 = 0.5;
/// `AiMissionEval.DESTROY_DEFENCE_WEIGHT` — ai_mission_eval.gd:410.
pub const DESTROY_DEFENCE_WEIGHT: f64 = 0.8;

pub use acts::{
    load_acts, read_act_header, read_acts, retired_knob_lines, rule_on, vocab_version_of_header, Act, ActCorpus,
    ActHeader, ActStatics, ArbitrationRec, Expectation, Knobs, MeleeReach, Mission, PickRec,
    PolicyMode, RolloutValue, RunnerRec, Scored, RETIRED_KNOBS, Sighting, CURRENT_RULES_EPOCH,
    EPOCH_7_TABLE_RULES, EPOCH_8_PLANNER_MENU,
};
pub use arbitration::{
    arbitrate_bent, full_playout, full_playout_bent, ArbBend, Arbitration,
    PlayoutResult, PLAYOUT_CAP, PLAYOUT_DECIDE_MARGIN, PLAYOUT_MAX_ROUNDS,
};
pub use dice::{
    faces_to_hits, resolve_shooting_with_tray, resolve_volley_with_tray, Roll, ShootResult,
    Shooter, Tray,
};
pub use gate::{charge_illegal, charge_illegal_tuned};
pub use io::{
    cast_attempts_diff, load_nodes, plain_of, read_nodes, state_from_json, Action, Node, NodeCorpus,
    Seams,
};
pub use menu::{candidates, candidates_in, candidates_tuned, Candidate, Tuning};
pub use mv::{load_moves, read_moves, MoveCall, MoveCorpus, MoveHeader};
pub use objectives::{generate as objective_layout, Cells as ObjectiveCells, Layout as ObjectiveLayoutOut};
pub use doctrine::place as doctrine_place;
pub use doctrine::place_step;
pub use mission::{
    apply_carry_step, apply_destroy_step, apply_marker_move, apply_reveal_step, Reveal, drop_carried, escort_winner, extract_winner, mission_winner, playout_seize,
    marker_walks, role_winner, sabotage_winner, vip_walk_z, vp_end_bonus,
    vp_round_add, vp_score_end, vp_score_round,
};
pub use plan::{
    build_pool, plan, plan_with_rollout, rank, tuning_of, OnePly, Pick,
    PlanBend, ScoredRow, Search,
};
pub use playout::{other_player, Policy};
pub use rollout::{cross_round, imagined_round_end, Rollout};
pub use rows::{
    board_row_indices, features, neutral_defender, snappedf, Cell, RowEncoder, RowVocab,
    EV_REF_DIST_IN, FEATURE_KEYS, FLAG_RULES, LEGACY_VOCAB_VERSION, NO_RESERVES,
    RULE_VOCAB_VERSION,
};
pub use rng::GodotRng;
pub use rules::Registries;
pub use fitted::{Fitted, Net};
pub use score::{
    can_hold_marker, control_gap_in, presence, score, score_with, Incoming, NO_INCOMING,
};
pub use sim::{
    folded_slice, land_wounds, melee_threat, member_profiles_of, reply_threat, resolve,
    resolve_on_board,
    resolve_stochastic_on_board, resolve_stochastic_tray_on_board, Cover, Unsupported,
    ADVANCE, BASE_CONTACT_EPSILON_IN, CHARGE, CHARGE_CONTACT_MARGIN_IN, CONTACT_IN,
    DEFAULT_BASE_RADIUS_M, HOLD, MELEE_ENGAGE_IN, RUSH, SPACING_BISECTIONS, SPACING_SAMPLES,
    UNIT_SPACING_IN,
};
pub use state::{
    Bands, Marker, Mods, Objective, Profile, ProfileCache, ProfileDyn, Profiles, State, Weapon,
};
pub use terrain::{PlainTerrain, Terrain};
pub use unit::{capture_reads, capture_reads_for_epoch, CaptureReads, StaticsCache, Unimplemented, UnitStatic};

/// Builds the per-unit static closure for a whole corpus, in profile-table order.
/// `repo_root` is the checkout the mechanics assets are read from
/// (`assets/solo/rules_mechanics_<system>.json`, `spells_mechanics_<system>.json`).
pub fn build_statics(corpus: &NodeCorpus, repo_root: &str) -> Vec<UnitStatic> {
    statics_of(&corpus.profiles, repo_root, corpus.seams.rules_epoch)
}

/// The ONE static closure of an act corpus whose every activation reads the
/// header's own profile table — the shape the benches and the sweep tests want.
///
/// PANICS on a corpus where a dynamic profile read moved mid-game (a hero fell,
/// a spell granted a rule): there is no single closure for such a corpus, and
/// quietly handing back the header's would be exactly the staleness NML-1073
/// M2-5b removed. Use `act_statics` and a per-act `Policy` there.
pub fn build_act_statics(corpus: &ActCorpus, repo_root: &str) -> Vec<UnitStatic> {
    let moved = corpus
        .acts
        .iter()
        .position(|a| !std::rc::Rc::ptr_eq(&a.state.profiles, &corpus.profiles));
    if let Some(i) = moved {
        panic!(
            "act {} reads a profile table the header does not carry (a dynamic \
             profile read moved mid-game) — use act_statics(), not build_act_statics()",
            i + 1
        );
    }
    statics_of(&corpus.profiles, repo_root, corpus.knobs.rules_epoch)
}

/// The per-ACTIVATION static closure of an act corpus — one entry per act, in
/// act order (NML-1073 M2-5b).
///
/// The act line carries the profile fields a live game rewrites (a dead hero's
/// inherited rules, a Caster Group's alive count, a spelled-on rule list), so a
/// closure derived once from the header answers with the deployment reading from
/// the activation where one of them first moves. Entries are interned: acts that
/// read alike share one `Rc`, and the whole corpus shares one when nothing ever
/// changed.
pub fn act_statics(corpus: &ActCorpus, repo_root: &str) -> Vec<std::rc::Rc<Vec<UnitStatic>>> {
    let mut reg = Registries::new(repo_root);
    // One cache, ONE epoch: the corpus header's `Knobs::rules_epoch` — every
    // activation of this corpus replays under that rule set, so its closures
    // must too (the cache key stays the profile table alone).
    // The corpus header's own epoch — `acts::rule_on`'s build-time leg.
    let mut cache = StaticsCache::with_epoch(corpus.knobs.rules_epoch);
    corpus.acts.iter().map(|a| cache.get(&mut reg, &a.state.profiles)).collect()
}

fn statics_of(profiles: &Profiles, repo_root: &str, rules_epoch: u32) -> Vec<UnitStatic> {
    let mut reg = Registries::new(repo_root);
    profiles.list.iter().map(|p| UnitStatic::build_for(&mut reg, p, rules_epoch)).collect()
}
