//! Standalone Dangerous Terrain and Wound Morale step entries (`step_dangerous`, `step_wound_morale`).
//! Reuses existing `sim` and `round` primitives with no second rules copy and no replay epoch bump.

use crate::{
    acts::{rule_on, EPOCH_184_TRAY_TERRAIN_MARK, EPOCH_73_V36}, dice::{Roll, ShootResult}, io::Seams, landing::Landing,
    logline::{Category, LogLine}, mods, round::{morale_face_spend, step_morale, MoraleArgs, MoraleStep},
    sim::{
        self, chain_snapshot, dangerous_dice, dangerous_wounds, hero_morale_available, land_chain_report,
        land_pool_picked, land_pool_wounds, morale_alive, morale_wounds_left, open_alloc_id,
        shooting_morale_line, shooting_morale_trigger, tray_morale_step, unit_shaken, Cover, MoraleRun, CITE, DANGEROUS_TARGET,
    },
    state::State, step::{step_with, Step}, terrain::Terrain, unit::UnitStatic,
};

/// Live members of a joined unit. A model without a scene node still contributes
/// remaining wounds to the unit but has no base that can trigger the test.
pub struct StandingModel {
    pub base: Option<(crate::geom::V3, f64)>,
    pub tough: i64,
    pub wounds: i64,
    /// Its own unit's Flying (the host's or the joined Hero's).
    pub flying: bool,
}

pub struct StandingStatus {
    pub aircraft: bool,
    /// The host's Flying, and whether it stands as a regiment block.
    pub flying: bool,
    pub block: bool,
    pub reserve: bool,
    pub embarked: bool,
    pub debuff: bool,
}

/// GF Core Rules v3.6.1 pp. 1–2, Dangerous Terrain, Flying and Aircraft.
/// Count exposed bases and dice without rolling. The live sampler also works
/// before a board capture, including a terrain grant with no painted cells.
pub fn standing_dangerous(
    members: impl Iterator<Item = StandingModel>,
    status: StandingStatus,
    epoch: u32,
    type_at: impl Fn(crate::geom::V3) -> i32,
) -> (i64, i64) {
    if status.aircraft || status.reserve || status.embarked {
        return (0, 0);
    }
    let granted = status.debuff && rule_on(epoch, crate::acts::EPOCH_27_TERRAIN_DEBUFF);
    let (mut exposed, mut tough, mut remaining) = (0, 0, 0);
    for model in members {
        remaining += model.wounds.max(1);
        if crate::sim::flies_over_dangerous(status.block, model.flying, status.flying, epoch) { continue; }
        let Some((at, radius)) = model.base else { continue };
        if granted || crate::terrain::base_in_terrain_at(at, crate::terrain::standing_radius(radius, epoch), crate::terrain::is_dangerous, &type_at) {
            exposed += 1;
            tough += model.tough.max(1);
        }
    }
    // As in sim::dangerous_dice, legacy replays test only the affected models.
    let whole = exposed > 0 && rule_on(epoch, EPOCH_73_V36);
    (exposed, if whole { remaining } else { tough })
}

#[derive(Debug, Clone, Default)]
pub struct DangerousArgs {
    pub protection: Option<String>,
    pub dice: i64, pub unstable: bool, pub wreck: bool, pub cite: String,
    pub human_owner: bool, pub check_morale: bool, pub skip_hero: bool, pub ask_hero_morale: bool,
    /// `MoraleArgs::land` / `MoraleArgs::alloc` for the test the wounds trigger.
    pub land: bool, pub morale_alloc: String,
    /// The move this test is owed for (world metres): where each mover stands now (the host's models, or the whole chain host
    /// first) and the paths walked; the state still holds the start. `None` = a unit that stands. Read only with `dice` 0.
    pub walked: Option<Walked>,
    /// The end pose of `walked`, for a block placed by its pose.
    pub pose: Option<crate::activation::BlockPose>,
    /// A move after the activation's own one (a step after an attack, Dash), read only with `dice` 0: where each mover stood before
    /// it and the path it took; the state holds its end. A mover that stayed put owes nothing.
    pub stepped: Option<Walked>,
}

/// A placement: the movers' spots and their walked paths.
pub type Walked = (Vec<[f64; 3]>, Vec<Vec<[f64; 2]>>);

/// The dice the activation's own test rolls, counted as the resolver counts them after a move (`dangerous_dice`): GF / AoF /
/// GFF / AoFS Core Rules v3.6.1, Dangerous Terrain (models that move across it, or that activate in it).
fn owed_dice(statics: &[UnitStatic], state: &State, moved: &mut State, i: usize, args: &DangerousArgs, terrain: &Terrain, seams: Seams) -> Result<i64, String> {
    let count = |after: &State, land: Option<&crate::mv::step::Landing>|
        dangerous_dice(statics, state, after, i, seams, land, Cover::Board(terrain), &mut ShootResult::default(), false);
    let Some((at, trails)) = args.stepped.as_ref().or(args.walked.as_ref()) else { return Ok(count(state, None)) };
    if args.stepped.is_none() && crate::activation::block_only_turned(state, i, sim::HOLD, at, args.pose, seams.rules_epoch) {
        return Ok(count(state, None));
    }
    let chain = at.len() == crate::activation::placed_chain_len(state, i);
    if !chain && at.len() != state.positions[i].len() {
        return Err(format!("the placement has {} models, {} has {}", at.len(), statics[state.roster.profile[i]].name, state.positions[i].len()));
    }
    let mut spots = at.iter().copied();
    for u in std::iter::once(i).chain(state.attached[i].iter().copied().filter(|_| chain)) {
        let n = moved.positions[u].len();
        moved.positions[u] = spots.by_ref().take(n).collect();
    }
    if args.stepped.is_some() {
        let land = crate::mv::step::placed_landing(state, i, terrain, trails, 0.0, seams.hero_attach, seams.rules_epoch);
        let dice = sim::late_move::owed(statics, moved, state, i, seams, Some(&land), Cover::Board(terrain));
        moved.clone_from(state);
        return Ok(dice);
    }
    let land = (!trails.is_empty()).then(|| crate::mv::step::placed_landing(moved, i, terrain, trails, 0.0, seams.hero_attach, seams.rules_epoch));
    let dice = count(moved, land.as_ref());
    // The test precedes the attack. Its saves need both the end positions and the activation's move.
    if dice > 0 && rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
        sim::stamp_moved(moved, i, seams.hero_attach, seams.rules_epoch);
    } else {
        moved.clone_from(state);
    }
    Ok(dice)
}

#[derive(Debug)]
pub enum DangerousStep {
    NeedRoll { index: usize, faces: usize, kind: &'static str, count: i64, target: i64, owner: String, skip_great_banner: bool, spend_roles: Vec<String>, keep_spell: &'static str, lines: Vec<LogLine>, landings: Vec<Landing> },
    NeedChoice { id: String, options: Vec<String>, owner: String, wounds: i64, lines: Vec<LogLine>, landings: Vec<Landing> },
    Done { state: Box<State>, landings: Vec<Landing>, lines: Vec<LogLine>, wounds_landed: i64, spent_regen_grant: bool, regen_spent: Option<Vec<(usize, usize)>>, morale: Option<MoraleRun>, skip_great_banner: bool },
    Refused(String),
}

#[derive(Debug, Clone, Default)]
pub struct WoundMoraleArgs {
    pub alive_before: i64, pub wounds_before: i64, pub cause: String,
    pub melee: bool, pub skip_hero: bool, pub ask_hero_morale: bool,
    pub land: bool, pub human_owner: bool, pub morale_alloc: String,
}

pub(crate) enum AllocIn { Ask, Auto, Slots(Vec<usize>) }
/// An open allocation choice: its options, and the lines and landings said up to it.
pub(crate) type AllocAsk = Box<(Vec<String>, Vec<LogLine>, Vec<Landing>)>;
enum Pending { Bad(String), Ask(AllocAsk) }

impl AllocIn {
    /// Names choice `id` on the transcript: unanswered (`Ask`) or answered (`Slots`); `Auto` names nothing.
    pub(crate) fn offer(&self, tray: &mut crate::dice::Tray, id: &str) {
        match self {
            AllocIn::Ask => tray.offer_wound_alloc(id.to_string(), None),
            AllocIn::Slots(s) => tray.offer_wound_alloc(id.to_string(), Some(s.clone())),
            AllocIn::Auto => {}
        }
    }
}

/// The step's answer at choice `id` once the landing reached it: `Err(why)` = a refused answer (a slot outside the options,
/// or a pick the landing refused), `Ok` = still unanswered; `None` = answered or never reached.
pub(crate) fn pending_alloc(tray: &crate::dice::Tray, id: &str) -> Option<Result<AllocAsk, String>> {
    let c = tray.feed()?.wound_choices.iter().find(|c| c.id == id && c.reached.is_some())?;
    if let Some(bad) = &c.bad { return Some(Err(bad.clone())); }
    let opts = c.reached.as_ref().map(|(_, s, _)| s.iter().map(|n| format!("slot:{n}")).collect()).unwrap_or_default();
    c.answer.is_none().then(|| Ok(Box::new((opts, c.lines.clone(), c.landings.clone()))))
}

pub(crate) fn parse_alloc(choice: &str, id: &str) -> Result<AllocIn, String> {
    if choice.is_empty() { return Ok(AllocIn::Ask); }
    if choice == "auto" { return Ok(AllocIn::Auto); }
    choice.split(',').map(|s| s.strip_prefix("slot:")?.parse::<usize>().ok()).collect::<Option<Vec<_>>>()
        .map(AllocIn::Slots).ok_or_else(|| format!("{choice} is not a slot list (slot:<n>,..) for {id}"))
}

fn combat_line(rule: &'static str, side: i64, text: String) -> LogLine { LogLine { rule, category: Category::Combat, side, text, detail: None } }

/// Unit `u` takes the Dangerous Terrain test of `n` dice it owes on `next` (GF / AoF Core Rules v3.6.1, Dangerous
/// Terrain): the roll, Regeneration, the wounds with the owner's picks and their landings. Returns the wounds it
/// ignored, and, when it took any, how many (alive, wounds) it stood at before them.
#[allow(clippy::too_many_arguments)]
pub(crate) fn take_toll(statics: &[UnitStatic], next: &mut State, u: usize, n: i64, cover: Cover, seams: Seams,
    tray: &mut crate::dice::Tray, shot: &mut ShootResult) -> (i64, Option<(i64, i64)>) {
    // From 199 a Hero whose unit fell goes by his own name, and the wounds are told.
    let now = rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS);
    let named = if now { sim::standing_member(next, u, seams).unwrap_or(u) } else { u };
    tray.owner_next(now.then_some(named));
    tray.name_next("dangerous"); // the table's kind (`resolve_with`): its dice line counts the 1s
    let faces = tray.roll(n as usize);
    let caused = dangerous_wounds(&faces);
    shot.rolls.push(Roll { kind: "attack", count: n, target: DANGEROUS_TARGET, faces, owner: statics[next.roster.profile[named]].name.clone() });
    let (w, _) = sim::dangerous_regeneration(statics, next, u, caused, cover, seams, tray, shot);
    if now { say_wounds(tray, next.player[u], &statics[next.roster.profile[named]].name, w); }
    if w <= 0 {
        return (caused - w, None);
    }
    // main.gd:1042-1043 — the snapshot for a later morale test, taken BEFORE these wounds land.
    let before = (morale_alive(next, u, seams), morale_wounds_left(next, u, seams));
    // One-core P3 step 59: the unit chain (host, then its joined heroes) before the wounds land, as the volley's step 7.
    // Only a supplied tray takes it: a seeded one clones nothing.
    let chain_before = tray.feed().is_some().then(|| std::iter::once(u)
        .chain(next.attached[u].iter().copied())
        .map(|m| (m, next.positions[m].clone(), next.wounds[m].clone())).collect::<Vec<_>>());
    // R3-X2a (`EPOCH_73_V36`, lead ruling 2): the surplus wounds the host's models cannot soak go on to the joined hero
    // (heroes last); below 73 `land_pool_wounds` drops them as before.
    let left = open_alloc_id(next, u, &format!("wound_alloc:dangerous:{}:0", next.key(u)), (w, &[]), tray)
        .map_or(w, |mut a| land_pool_picked(next, u, w, &mut a, tray, seams.rules_epoch));
    if left > 0 { land_pool_wounds(next, u, left, seams.tray_exact, seams, &mut shot.log); }
    // One-core P3 step 59: one landing per changed chain member, stamped right after the test's draw.
    for (m, at, wounds) in chain_before.into_iter().flatten() {
        if let Some(l) = sim::landing_of(next, m, &at, &wounds, &tray.dead_slots(m)) {
            tray.land(|| l);
        }
    }
    (caused - w, Some(before))
}

/// A charged block's own closing (`hit.target`): what it passes on it, and the Dangerous Terrain test it owes for it. `before` is the
/// board it closed up from, `next` has it where it ends. AoF: Regiments Advanced Rules v3.6.1, Charge Moves.
#[allow(clippy::too_many_arguments)]
pub(crate) fn closing_toll(statics: &[UnitStatic], before: &State, next: &mut State, ti: usize, hit: &crate::mv::block::ChargeHit,
    cover: Cover, seams: Seams, tray: &mut crate::dice::Tray, shot: &mut ShootResult) {
    let (Cover::Board(t), Some(to), Some(b)) = (cover, hit.target, crate::regiment::block(before, ti)) else { return };
    let mut slide = crate::mv::block::closing_landing(before, t, ti, &b, [crate::regiment_move::Pose::from(&b), hit.via, to], 0.0, seams.rules_epoch);
    sim::say_move_lines(std::mem::take(&mut slide.notes.lines), before.player[ti], tray, shot, seams.rules_epoch);
    if seams.no_dangerous {
        return;
    }
    let n = dangerous_dice(statics, before, next, ti, seams, Some(&slide), cover, shot, false);
    if n > 0 {
        let (ignored, _) = take_toll(statics, next, ti, n, cover, seams, tray, shot);
        sim::growth_from_effect(statics, next, ti, ignored, seams.rules_epoch, tray, shot);
    }
}

/// The sentence after a Dangerous terrain test: the wounds the unit takes, those it ignored left out; none when it takes none.
pub(crate) fn say_wounds(tray: &mut crate::dice::Tray, side: i64, name: &str, wounds: i64) {
    if wounds > 0 {
        tray.say(|| combat_line("dangerous_wounds", side, format!("{name} takes {wounds} wound{} from dangerous terrain", if wounds == 1 { "" } else { "s" })));
    }
}

/// One step of a standalone Dangerous Terrain test (and optional Shaken-idle wound morale).
#[allow(clippy::too_many_arguments)]
pub fn step_dangerous(
    statics: &[UnitStatic], state: &State, key: &str, terrain: &Terrain,
    args: &DangerousArgs, seams: Seams, supplied: &[Vec<u8>], choice: &str,
) -> DangerousStep {
    let Some(i) = state.roster.keys.iter().position(|k| k == key) else { return DangerousStep::Refused("unknown unit".into()) };
    let alloc_id = format!("wound_alloc:dangerous:{key}:0");
    let alloc_in = match parse_alloc(choice, &alloc_id) { Ok(a) => a, Err(r) => return DangerousStep::Refused(r) };
    let morale_id = format!("wound_alloc:morale:{key}:0");
    let morale_in = match parse_alloc(if args.land && args.human_owner { &args.morale_alloc } else { "auto" }, &morale_id) {
        Ok(a) => a,
        Err(r) => return DangerousStep::Refused(r),
    };
    let owed = args.dice <= 0;
    let mut next = state.clone();
    let dice = match if owed { owed_dice(statics, state, &mut next, i, args, terrain, seams) } else { Ok(args.dice) } {
        Ok(n) => n,
        Err(why) => return DangerousStep::Refused(why),
    };
    if dice <= 0 {
        return DangerousStep::Done { state: Box::new(next), landings: Vec::new(), lines: Vec::new(), wounds_landed: 0, spent_regen_grant: false, regen_spent: None, morale: None, skip_great_banner: false };
    }
    let (skip_gb, us, side) = (sim::skip_great_banner(Some("Dangerous terrain"), seams.rules_epoch), &statics[state.roster.profile[i]], state.player[i]);
    // a Hero whose unit fell goes by his own name
    let name = statics[state.roster.profile[sim::standing_member(state, i, seams).unwrap_or(i)]].name.clone();
    let mut protection = None;
    let step = step_with(supplied, |tray| {
        let mut shot = ShootResult::default();
        if args.human_owner {
            match &alloc_in {
                AllocIn::Ask => tray.offer_wound_alloc(alloc_id.clone(), None),
                AllocIn::Slots(s) => tray.offer_wound_alloc(alloc_id.clone(), Some(s.clone())),
                AllocIn::Auto => {}
            }
        }
        morale_in.offer(tray, &morale_id);
        if args.wreck {
            let cite = if args.cite.is_empty() { CITE } else { args.cite.as_str() };
            tray.say(|| combat_line("dangerous", side, format!("{name} takes its Dangerous Terrain test after the wreck ({cite})")));
        }
        let open_text = if args.unstable { format!("{name} moved over 6\" through Unstable ruins: one Dangerous terrain test for the whole unit ({dice} dice)") }
            else if rule_on(seams.rules_epoch, EPOCH_73_V36) { format!("{name} takes one Dangerous terrain test for the whole unit ({dice} dice)") }
            else { format!("{name} takes {dice} Dangerous terrain test dice") };
        tray.say(|| combat_line("dangerous", side, open_text));
        let (alive_before, wounds_before) = (morale_alive(&next, i, seams), morale_wounds_left(&next, i, seams));
        tray.name_next("dangerous"); tray.owner_next(Some(i));
        let faces = tray.roll(dice as usize);
        let caused = dangerous_wounds(&faces);
        shot.rolls.push(Roll { kind: "attack", count: dice, target: DANGEROUS_TARGET, faces, owner: name.clone() });
        let starved0 = tray.feed().and_then(|f| f.starved_at).is_some_and(|(idx, _)| idx == 0);
        let (mut wounds_landed, mut spent_regen_grant, mut pending, mut hero_ask, mut morale, mut morale_pending) = (0, false, None, None, None, None);
        sim::offer_protection(state, i, "dangerous", seams.rules_epoch, args.protection.as_deref(), tray);
        let (wounds, mut regen_spent) = sim::dangerous_regeneration(statics, &mut next, i, caused, Cover::Board(terrain), seams, tray, &mut shot);
        protection = tray.feed().and_then(|f| f.free_choices.first().cloned());
        // Only the saves see the end of the move. Land casualties at the start so the
        // following attack can replay the full move, preserving any grants just spent.
        if owed && args.walked.is_some() && rule_on(seams.rules_epoch, crate::acts::EPOCH_199_MARK_GRANTS) {
            for u in std::iter::once(i).chain(state.attached[i].iter().copied()) {
                next.positions[u].clone_from(&state.positions[u]);
                next.moved_round[u] = state.moved_round[u];
                next.act_moved_round[u] = state.act_moved_round[u];
            }
            next.near_terrain.clone_from(&state.near_terrain);
            // AoF: Regiments: a block that only turned has held. The turn is taken here: a loss must not make a move of it.
            let turn = args.walked.as_ref().and_then(|(at, _)| crate::activation::block_turn::turned(state, i, sim::HOLD, at, args.pose, seams.rules_epoch));
            if let Some((pose, at)) = turn {
                let mut spots = at.into_iter();
                for u in std::iter::once(i).chain(state.attached[i].iter().copied()) {
                    next.positions[u].iter_mut().for_each(|p| *p = spots.next().unwrap_or(*p));
                }
                if let Some(block) = next.regiment[i].as_mut() { (block.facing_rad, block.anchor) = (pose.facing_rad, pose.anchor); }
            }
        }
        if !starved0 && wounds > 0 {
            let before = chain_snapshot(&next, i, tray);
            let picked = open_alloc_id(&next, i, &alloc_id, (wounds, &[]), tray);
            if let Some(c) = tray.feed().and_then(|f| f.wound_choices.iter().find(|c| c.id == alloc_id && c.reached.is_some())) {
                if let Some(bad) = &c.bad { pending = Some(Pending::Bad(bad.clone())); }
                else if c.answer.is_none() {
                    let opts = c.reached.as_ref().map(|(_, s, _)| s.iter().map(|n| format!("slot:{n}")).collect()).unwrap_or_default();
                    pending = Some(Pending::Ask(Box::new((opts, c.lines.clone(), c.landings.clone()))));
                }
            }
            if pending.is_none() {
                let left = picked.map_or(wounds, |mut a| land_pool_picked(&mut next, i, wounds, &mut a, tray, seams.rules_epoch));
                if let Some(Err(why)) = pending_alloc(tray, &alloc_id) { pending = Some(Pending::Bad(why)); }
                if left > 0 { land_pool_wounds(&mut next, i, left, seams.tray_exact, seams, &mut shot.log); }
                land_chain_report(statics, &next, tray, i, before);
                say_wounds(tray, side, &name, wounds);
                wounds_landed = (wounds_before - morale_wounds_left(&next, i, seams)).max(0);
                let had_grant = [Some(i), next.attached_to[i]]
                    .into_iter()
                    .flatten()
                    .any(|u| next.buffs[u].iter().any(mods::is_regen_grant));
                spent_regen_grant = wounds_landed > 0 && had_grant;
                if args.check_morale && sim::standing_member(&next, i, seams).is_some() && shooting_morale_trigger(&next, statics, seams, us, i, alive_before, wounds_before) {
                    if let Some(t) = shooting_morale_line(&next, statics, seams, us, i, alive_before, wounds_before) { tray.say(|| combat_line("morale", side, t)); }
                    if args.ask_hero_morale && !unit_shaken(&next, i, seams) && hero_morale_available(statics, &next, i, seams) { hero_ask = Some((tray.all_lines(), tray.all_landings())); }
                    else {
                        let margs = MoraleArgs { cause: Some("Dangerous terrain".into()), use_hero: !args.skip_hero, land: args.land,
                            human_owner: args.human_owner, alloc: args.morale_alloc.clone(), ..MoraleArgs::default() };
                        morale = Some(tray_morale_step(&mut next, statics, i, &margs, true, seams, tray, &mut shot));
                        morale_pending = pending_alloc(tray, &morale_id);
                    }
                }
            }
        }
        if !starved0 && pending.is_none() {
            sim::growth_from_effect(statics, &mut next, i, caused - wounds, seams.rules_epoch, tray, &mut shot);
        }
        // The activation's own test spends the Dangerous once-mark, as the resolver's does; the table drops it with the grants.
        if owed && rule_on(seams.rules_epoch, EPOCH_184_TRAY_TERRAIN_MARK) {
            for u in [Some(i), state.attached_to[i]].into_iter().flatten() {
                regen_spent.get_or_insert_default().extend(state.buffs[u].iter().enumerate()
                    .filter(|(_, r)| mods::terrain_once_mark(r) && &*r.grants_rule == mods::DANGEROUS_TERRAIN_GRANT).map(|(k, _)| (u, k)));
            }
            sim::spend_terrain_marks(statics, &mut next, i, true, false, Some(tray));
        }
        crate::caster_group::emit_logs(state, &next, tray);
        (next, shot, wounds, wounds_landed, spent_regen_grant, regen_spent, pending, hero_ask, morale, morale_pending)
    }, |out| &out.1.rolls);
    // Speculative dice beyond the supplied prefix cannot open a question.
    if let Some(c) = protection.filter(|_| !matches!(step, Step::Refused { .. })) {
        if let Some((_, owner)) = c.reached.filter(|(at, _)| *at <= supplied.len()) {
            if let Some(bad) = c.bad {
                return DangerousStep::Refused(bad);
            }
            if c.answer.is_none() {
                return DangerousStep::NeedChoice {
                    id: c.id, options: c.hints, owner, wounds: 0, lines: c.lines, landings: c.landings,
                };
            }
        }
    }
    match step {
        Step::NeedRoll { index, faces, kind, count, target, owner, lines, landings, .. } => {
            let (spend_roles, keep_spell) = morale_face_spend(statics, state, i, kind, skip_gb);
            DangerousStep::NeedRoll { index, faces, kind, count, target, owner, skip_great_banner: skip_gb, spend_roles, keep_spell, lines, landings }
        }
        Step::Refused { reason, .. } => DangerousStep::Refused(reason),
        Step::Done((state, _, wounds, wounds_landed, spent_regen_grant, regen_spent, pending, hero_ask, morale, morale_pending), lines, landings) => {
            if let Some(Pending::Bad(b)) = pending { return DangerousStep::Refused(b); }
            match (morale_pending, morale.as_ref()) {
                (Some(Err(b)), _) => return DangerousStep::Refused(b),
                (Some(Ok(ask)), Some(m)) => {
                    let (options, lines, landings) = *ask;
                    return DangerousStep::NeedChoice { id: morale_id, options, owner: key.into(), wounds: m.self_wounds, lines, landings };
                }
                _ => {}
            }
            if let Some(Pending::Ask(b)) = pending {
                return DangerousStep::NeedChoice { id: alloc_id, options: b.0, owner: key.into(), wounds, lines: b.1, landings: b.2 };
            }
            if let Some((lines, landings)) = hero_ask {
                return DangerousStep::NeedChoice { id: format!("hero_morale:{key}"), options: vec!["hero".into(), "unit".into()], owner: key.into(), wounds: 0, lines, landings };
            }
            let skip_great_banner = morale.as_ref().map_or(skip_gb, |r| r.skip_great_banner);
            DangerousStep::Done { state: Box::new(state), landings, lines, wounds_landed, spent_regen_grant, regen_spent, morale, skip_great_banner }
        }
    }
}

/// Deferred wound-triggered morale check (`shooting_morale_trigger` + `shooting_morale_line` + `step_morale`).
pub fn step_wound_morale(
    statics: &[UnitStatic], state: &State, key: &str, args: &WoundMoraleArgs, seams: Seams, supplied: &[Vec<u8>],
) -> Option<MoraleStep> {
    let Some(i) = state.roster.keys.iter().position(|k| k == key) else { return Some(MoraleStep::Refused("unknown unit".into())) };
    let us = &statics[state.roster.profile[i]];
    if !shooting_morale_trigger(state, statics, seams, us, i, args.alive_before, args.wounds_before) { return None; }
    let margs = MoraleArgs {
        melee: args.melee, cause: Some(if args.cause.is_empty() { "Dangerous terrain".into() } else { args.cause.clone() }),
        use_hero: !args.skip_hero, ask_hero_morale: args.ask_hero_morale, land: args.land, human_owner: args.human_owner,
        alloc: args.morale_alloc.clone(), ..MoraleArgs::default()
    };
    let mut out = step_morale(statics, state, key, &margs, seams, supplied);
    if let Some(t) = shooting_morale_line(state, statics, seams, us, i, args.alive_before, args.wounds_before) {
        let p = combat_line("morale", state.player[i], t);
        match &mut out { MoraleStep::NeedRoll { lines, .. } | MoraleStep::NeedChoice { lines, .. } | MoraleStep::Done { lines, .. } => lines.insert(0, p), MoraleStep::Refused(_) => {} }
    }
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::acts::EPOCH_73_V36;
    use crate::dice::Morale;
    use crate::mods::LiveMod;
    use crate::state::Kit;
    use std::rc::Rc;

    fn step_seams(epoch: u32) -> Seams {
        Seams {
            rules_epoch: epoch, hero_attach: true, hero_counts_in_size: true,
            tray_exact: true, fearless_roll_when_shaken: true, ..Seams::default()
        }
    }

    fn squad_state(models: usize, tough: i64, quality: i64) -> (State, Vec<UnitStatic>) {
        let mut st = crate::sim::tests::four_unit_line();
        let n = st.units();
        st.roster = Rc::new(crate::state::Roster { keys: st.roster.keys.clone(), index: st.roster.index.clone(), profile: (0..n).collect() });
        let mut statics = vec![UnitStatic::default(); n];
        let pi = st.roster.profile[0];
        statics[pi].name = "Grunts".into();
        statics[pi].model_count = models as i64;
        statics[pi].ctx.tough = if tough > 1 { tough } else { 0 };
        statics[pi].wounds_max = vec![tough; models];
        statics[pi].quality = quality;
        statics[pi].ctx.quality = quality;
        st.alive[0] = models as i64;
        st.wounds[0] = vec![tough; models];
        st.positions[0] = (0..models).map(|k| [0.0, 0.0, k as f64 * 0.03 + (k * k) as f64 * 0.002]).collect();
        Rc::make_mut(&mut st.radii)[0] = vec![0.016; models];
        st.kits = (0..st.units()).map(|_| Rc::new(Vec::new())).collect();
        st.kits[0] = Rc::new(vec![Kit { wounds_max: tough, weapons: Vec::new(), equipment: 0 }; models]);
        Rc::make_mut(&mut st.attached)[0].clear();
        Rc::make_mut(&mut st.attached_to)[1] = None;
        (st, statics)
    }

    #[test]
    fn dangerous_reports_the_face_spend_decision_on_the_retry() {
        let (st, statics) = squad_state(4, 1, 4);
        let t = Terrain::absent();
        let args = DangerousArgs { dice: 4, check_morale: true, ..Default::default() };
        match step_dangerous(&statics, &st, "a", &t, &args, step_seams(EPOCH_73_V36), &[], "") {
            DangerousStep::NeedRoll { kind, spend_roles, keep_spell, .. } => {
                assert_eq!((kind, spend_roles, keep_spell), ("dangerous", vec![], ""))
            }
            other => panic!("expected dangerous NeedRoll, got {other:?}"),
        }
        match step_dangerous(&statics, &st, "a", &t, &args, step_seams(EPOCH_73_V36), &[vec![1, 1, 5, 6]], "") {
            DangerousStep::NeedRoll { kind, spend_roles, keep_spell, .. } => {
                assert_eq!((kind, spend_roles, keep_spell), ("morale", vec!["morale".to_string()], "Great Banner"))
            }
            other => panic!("expected morale NeedRoll on the retry, got {other:?}"),
        }
    }

    #[test]
    fn plain_zero_unstable_wreck_and_epoch_wording() {
        let (st, statics) = squad_state(4, 1, 4);
        let t = Terrain::absent();
        let args = DangerousArgs { dice: 4, ..Default::default() };
        match step_dangerous(&statics, &st, "a", &t, &args, step_seams(EPOCH_73_V36), &[], "") {
            DangerousStep::NeedRoll { kind: "dangerous", count: 4, target: 6, lines, .. } => {
                assert_eq!(lines.len(), 1);
                assert_eq!(lines[0].text, "Grunts takes one Dangerous terrain test for the whole unit (4 dice)");
            }
            other => panic!("expected NeedRoll, got {other:?}"),
        }
        match step_dangerous(&statics, &st, "a", &t, &args, step_seams(EPOCH_73_V36), &[vec![1, 4, 1, 5]], "") {
            DangerousStep::Done { state, wounds_landed, lines, landings, morale, .. } => {
                assert_eq!((wounds_landed, state.alive[0], morale.is_some(), landings.len()), (2, 2, false, 1));
                assert!(lines.iter().any(|l| l.text == "Grunts takes 2 wounds from dangerous terrain"), "{lines:?}");
            }
            other => panic!("expected Done, got {other:?}"),
        }
        match step_dangerous(&statics, &st, "a", &t, &args, step_seams(EPOCH_73_V36), &[vec![2, 3, 4, 6]], "") {
            DangerousStep::Done { wounds_landed, landings, lines, .. } => assert_eq!((wounds_landed, landings.len(), lines.len()), (0, 0, 1)),
            other => panic!("expected Done, got {other:?}"),
        }
        match step_dangerous(&statics, &st, "a", &t, &args, step_seams(EPOCH_73_V36 - 1), &[], "") {
            DangerousStep::NeedRoll { lines, .. } => assert_eq!(lines[0].text, "Grunts takes 4 Dangerous terrain test dice"),
            other => panic!("expected pre-73 NeedRoll, got {other:?}"),
        }
        let un = DangerousArgs { dice: 4, unstable: true, ..Default::default() };
        match step_dangerous(&statics, &st, "a", &t, &un, step_seams(EPOCH_73_V36), &[], "") {
            DangerousStep::NeedRoll { lines, .. } => assert_eq!(
                lines[0].text,
                "Grunts moved over 6\" through Unstable ruins: one Dangerous terrain test for the whole unit (4 dice)"
            ),
            other => panic!("expected unstable NeedRoll, got {other:?}"),
        }
        let wr = DangerousArgs { dice: 3, wreck: true, cite: "GF 3.6".into(), ..Default::default() };
        match step_dangerous(&statics, &st, "a", &t, &wr, step_seams(EPOCH_73_V36), &[], "") {
            DangerousStep::NeedRoll { lines, .. } => {
                assert_eq!(lines[0].text, "Grunts takes its Dangerous Terrain test after the wreck (GF 3.6)");
                assert_eq!(lines[1].text, "Grunts takes one Dangerous terrain test for the whole unit (3 dice)");
            }
            other => panic!("expected wreck NeedRoll, got {other:?}"),
        }
    }

    #[test]
    fn human_mixed_tough_opens_wound_alloc_and_honors_pick_and_auto_fallback() {
        let (mut st, mut statics) = squad_state(2, 1, 4);
        let pi = st.roster.profile[0];
        statics[pi].wounds_max = vec![1, 3];
        st.wounds[0] = vec![1, 3];
        st.kits[0] = Rc::new(vec![
            Kit { wounds_max: 1, weapons: vec![1], equipment: 0 },
            Kit { wounds_max: 3, weapons: vec![2], equipment: 0 },
        ]);
        let t = Terrain::absent();
        let args = DangerousArgs { dice: 4, human_owner: true, ..Default::default() };
        match step_dangerous(&statics, &st, "a", &t, &args, step_seams(EPOCH_73_V36), &[vec![1, 4, 5, 6]], "") {
            DangerousStep::NeedChoice { id, options, owner, wounds, .. } => {
                assert_eq!(id, "wound_alloc:dangerous:a:0");
                assert_eq!(options, vec!["slot:0", "slot:1"]);
                assert_eq!((owner.as_str(), wounds), ("a", 1));
            }
            other => panic!("expected NeedChoice, got {other:?}"),
        }
        match step_dangerous(&statics, &st, "a", &t, &args, step_seams(EPOCH_73_V36), &[vec![1, 4, 5, 6]], "slot:1") {
            DangerousStep::Done { state, wounds_landed, .. } => assert_eq!((wounds_landed, state.wounds[0].clone()), (1, vec![1, 2])),
            other => panic!("expected Done on slot:1, got {other:?}"),
        }
        match step_dangerous(&statics, &st, "a", &t, &args, step_seams(EPOCH_73_V36), &[vec![1, 4, 5, 6]], "auto") {
            DangerousStep::Done { state, wounds_landed, .. } => assert_eq!((wounds_landed, state.wounds[0].clone()), (1, vec![3])),
            other => panic!("expected Done on auto, got {other:?}"),
        }
        assert!(matches!(
            step_dangerous(&statics, &st, "a", &t, &args, step_seams(EPOCH_73_V36), &[vec![1, 4, 5, 6]], "slot:9"),
            DangerousStep::Refused(_)
        ));
    }

    /// `land`: the test the wounds trigger lands its No Retreat self-wound too, and a human owner places it
    /// (`wound_alloc:morale:<unit>:0`, answered in `morale_alloc`) after the Dangerous wounds' own choice.
    #[test]
    fn land_places_the_triggered_tests_no_retreat_wound() {
        let (mut st, mut statics) = squad_state(4, 1, 5);
        statics[0].ctx.no_retreat = true;
        st.kits[0] = Rc::new((0..4).map(|w| Kit { wounds_max: 1, weapons: vec![w], equipment: 0 }).collect());
        let t = Terrain::absent();
        let faces = [vec![1, 1, 5, 6], vec![2], vec![1, 5]];
        let run = |morale_alloc: &str| {
            let args = DangerousArgs { dice: 4, check_morale: true, human_owner: true, land: true, morale_alloc: morale_alloc.into(), ..Default::default() };
            step_dangerous(&statics, &st, "a", &t, &args, step_seams(EPOCH_73_V36), &faces, "auto")
        };
        let options = match run("") {
            DangerousStep::NeedChoice { id, options, wounds, .. } => {
                assert_eq!((id.as_str(), wounds, options.len()), ("wound_alloc:morale:a:0", 1, 2));
                options
            }
            other => panic!("expected the morale allocation choice, got {other:?}"),
        };
        match run(&options[1]) {
            DangerousStep::Done { state, morale: Some(m), landings, .. } => {
                assert_eq!((m.outcome, m.self_wounds, state.alive[0]), (Morale::Passed, 1, 1));
                assert_eq!(landings.len(), 2, "the Dangerous landing, then the self-wound's: {landings:?}");
            }
            other => panic!("expected Done, got {other:?}"),
        }
    }

    #[test]
    fn shaken_idle_check_morale_and_deferred_single_tough_and_hero_morale_choice() {
        let (mut st, mut statics) = squad_state(4, 1, 5);
        st.alive[0] = 2;
        st.wounds[0] = vec![1, 1];
        st.positions[0].truncate(2);
        Rc::make_mut(&mut st.radii)[0].truncate(2);
        Rc::make_mut(&mut st.kits[0]).truncate(2);
        st.shaken[0] = true;
        let t = Terrain::absent();
        let args = DangerousArgs { dice: 2, check_morale: true, ..Default::default() };
        match step_dangerous(&statics, &st, "a", &t, &args, step_seams(EPOCH_73_V36), &[vec![1, 5]], "") {
            DangerousStep::Done { morale: Some(m), lines, .. } => {
                assert_eq!((m.outcome, m.already_shaken), (Morale::Shaken, true));
                assert!(lines.iter().any(|l| l.text.contains("is already Shaken")), "{lines:?}");
            }
            other => panic!("expected Shaken autofail Done, got {other:?}"),
        }
        let (mut tough_st, tough_stat) = squad_state(1, 3, 4);
        tough_st.wounds[0] = vec![1];
        let wm = WoundMoraleArgs { alive_before: 1, wounds_before: 3, ..Default::default() };
        match step_wound_morale(&tough_stat, &tough_st, "a", &wm, step_seams(EPOCH_73_V36), &[]) {
            Some(MoraleStep::NeedRoll { kind: "morale", target: 4, lines, .. }) => {
                assert!(lines[0].text.contains("is at half its tough value or less (1/3)"), "{lines:?}");
            }
            other => panic!("expected Tough-half NeedRoll, got {other:?}"),
        }
        st.shaken[0] = false;
        st.alive[0] = 1;
        st.wounds[0] = vec![1];
        let hp = st.roster.profile[1];
        statics[hp].name = "Captain".into();
        statics[hp].quality = 3;
        statics[hp].ctx.quality = 3;
        statics[hp].is_hero = true;
        statics[hp].model_count = 1;
        statics[hp].wounds_max = vec![3];
        Rc::make_mut(&mut st.attached)[0] = vec![1];
        Rc::make_mut(&mut st.attached_to)[1] = Some(0);
        st.alive[1] = 1;
        st.wounds[1] = vec![3];
        let hm = WoundMoraleArgs { alive_before: 5, wounds_before: 7, ask_hero_morale: true, ..Default::default() };
        match step_wound_morale(&statics, &st, "a", &hm, step_seams(EPOCH_73_V36), &[]) {
            Some(MoraleStep::NeedChoice { id, options, owner, .. }) => {
                assert_eq!((id.as_str(), owner.as_str()), ("hero_morale:a", "a"));
                assert_eq!(options, vec!["hero", "unit"]);
            }
            other => panic!("expected hero_morale NeedChoice, got {other:?}"),
        }
        let mut tired = st.clone();   // Shaken: it fails without a die, there is nothing to choose
        tired.shaken[0] = true;
        let step = step_wound_morale(&statics, &tired, "a", &hm, step_seams(EPOCH_73_V36), &[]);
        assert!(matches!(step, Some(MoraleStep::Done { already_shaken: true, .. })), "{step:?}");
        (tired.alive[0], tired.wounds[0]) = (2, vec![1, 1]);
        let args = DangerousArgs { dice: 2, check_morale: true, ask_hero_morale: true, ..Default::default() };
        let step = step_dangerous(&statics, &tired, "a", &t, &args, step_seams(EPOCH_73_V36), &[vec![1, 5]], "");
        assert!(matches!(&step, DangerousStep::Done { morale: Some(m), .. } if m.already_shaken), "{step:?}");
        let hm_no = WoundMoraleArgs { alive_before: 5, wounds_before: 7, skip_hero: true, ..Default::default() };
        assert!(matches!(step_wound_morale(&statics, &st, "a", &hm_no, step_seams(EPOCH_73_V36), &[]), Some(MoraleStep::NeedRoll { target: 5, .. })));
        let hm_yes = WoundMoraleArgs { alive_before: 5, wounds_before: 7, ..Default::default() };
        assert!(matches!(step_wound_morale(&statics, &st, "a", &hm_yes, step_seams(EPOCH_73_V36), &[]), Some(MoraleStep::NeedRoll { target: 3, .. })));
    }

    #[test]
    fn host_dead_lone_hero_spills_at_epoch_73() {
        let (mut st, mut statics) = squad_state(1, 1, 4);
        let hp = st.roster.profile[1];
        statics[hp].name = "Champion".into();
        statics[hp].model_count = 1;
        statics[hp].wounds_max = vec![3];
        statics[hp].is_hero = true;
        Rc::make_mut(&mut st.attached)[0] = vec![1];
        Rc::make_mut(&mut st.attached_to)[1] = Some(0);
        st.alive[1] = 1;
        st.wounds[1] = vec![3];
        st.positions[1] = vec![[0.02, 0.0, 0.0]];
        let args = DangerousArgs { dice: 4, ..Default::default() };
        match step_dangerous(&statics, &st, "a", &Terrain::absent(), &args, step_seams(EPOCH_73_V36), &[vec![1, 1, 4, 5]], "") {
            DangerousStep::Done { state, wounds_landed, .. } => {
                assert_eq!((wounds_landed, state.alive[0], state.alive[1], state.wounds[1].clone()), (2, 0, 1, vec![2]));
            }
            other => panic!("expected hero spill Done, got {other:?}"),
        }
    }

    /// The choice runs over host + living joined heroes: a uniform one-wound host with a Tough hero, and a one-model host
    /// with a hero, both open it and the hero's slot is an option. The Hero rule holds: host models first, so a pick on
    /// the hero lands there once the host is gone and is skipped before. No choice = nothing asked.
    #[test]
    fn human_joined_hero_opens_wound_alloc_over_the_chain() {
        for models in [2usize, 1] {
            let (mut st, mut statics) = squad_state(models, 1, 4);
            let hp = st.roster.profile[1];
            statics[hp].name = "Captain".into();
            statics[hp].is_hero = true;
            statics[hp].model_count = 1;
            statics[hp].wounds_max = vec![3];
            Rc::make_mut(&mut st.attached)[0] = vec![1];
            Rc::make_mut(&mut st.attached_to)[1] = Some(0);
            st.alive[1] = 1;
            st.wounds[1] = vec![3];
            st.positions[1] = vec![[0.02, 0.0, 0.0]];
            st.kits[1] = Rc::new(vec![Kit { wounds_max: 3, weapons: Vec::new(), equipment: 0 }]);
            let (t, hero_slot, seams) = (Terrain::absent(), format!("slot:{models}"), step_seams(EPOCH_73_V36));
            let args = DangerousArgs { dice: 4, human_owner: true, ..Default::default() };
            let one = [vec![1, 4, 5, 6]];
            match step_dangerous(&statics, &st, "a", &t, &args, seams, &one, "") {
                DangerousStep::NeedChoice { id, options, wounds, .. } => {
                    assert_eq!((id.as_str(), wounds), ("wound_alloc:dangerous:a:0", 1));
                    assert_eq!(options.len(), models + 1, "{options:?}");
                    assert_eq!(options.last(), Some(&hero_slot));
                }
                other => panic!("{models}-model host + hero: expected NeedChoice, got {other:?}"),
            }
            // Each host slot is honoured (the model that stays is the other one); the hero's slot is skipped while a host model lives.
            for pick in 0..models {
                match step_dangerous(&statics, &st, "a", &t, &args, seams, &one, &format!("slot:{pick}")) {
                    DangerousStep::Done { state, wounds_landed, .. } => {
                        let stay: Vec<[f64; 3]> = (0..models).filter(|k| *k != pick).map(|k| st.positions[0][k]).collect();
                        assert_eq!((wounds_landed, state.positions[0].clone(), state.wounds[1].clone()), (1, stay, vec![3]));
                    }
                    other => panic!("expected Done on slot:{pick}, got {other:?}"),
                }
            }
            match step_dangerous(&statics, &st, "a", &t, &args, seams, &one, &hero_slot) {
                DangerousStep::Done { state, wounds_landed, .. } =>
                    assert_eq!((wounds_landed, state.alive[0], state.wounds[1].clone()), (1, models as i64 - 1, vec![3])),
                other => panic!("expected Done on the hero's slot, got {other:?}"),
            }
            // One wound more than the host has models: the host's slots, then the hero's - the pick lands on the hero.
            let mut faces = vec![6u8; 4];
            faces[..=models].fill(1);
            let picks: Vec<String> = (0..=models).rev().map(|k| format!("slot:{}", (k + models) % (models + 1))).collect();
            match step_dangerous(&statics, &st, "a", &t, &args, seams, &[faces], &picks.join(",")) {
                DangerousStep::Done { state, wounds_landed, lines, .. } => {
                    assert_eq!((wounds_landed, state.alive[0], state.wounds[1].clone()), (models as i64 + 1, 0, vec![2]));
                    let want = format!("a: the owner allocates {} wounds", models + 1);
                    assert!(lines.iter().any(|l| l.text == want), "{lines:?}");
                }
                other => panic!("expected Done on host then hero, got {other:?}"),
            }
            // The reverse: the hero gone, the uniform one-wound host has no choice and is not asked.
            st.alive[1] = 0;
            st.wounds[1] = Vec::new();
            st.positions[1] = Vec::new();
            st.kits[1] = Rc::new(Vec::new());
            assert!(matches!(step_dangerous(&statics, &st, "a", &t, &args, seams, &one, ""), DangerousStep::Done { .. }));
        }
    }

    fn regen_grant(st: &mut State, i: usize) {
        st.buffs[i].push(LiveMod {
            hit_mod: 0, casting_mod: 0, morale_mod: 0, ap_mod: 0, def_mod: 0, defense_mod: 0, move_mod: 0,
            range_in: 0, grants_rule: Rc::from("Regeneration"), scope: Rc::from(""),
            model: false, attackers: false, once: true, game: false, name: Rc::from("Regen Blessing"),
        });
    }

    /// U62 — the standalone Dangerous step reports whether the unit's Regeneration grant was
    /// used by landed wounds, without rolling Regeneration and without spending the record.
    #[test]
    fn dangerous_reports_a_regeneration_grant_receipt_on_landed_wounds() {
        let (mut st, statics) = squad_state(4, 1, 4);
        regen_grant(&mut st, 0);
        let t = Terrain::absent();
        let seams = step_seams(EPOCH_73_V36);
        let args = DangerousArgs { dice: 4, ..Default::default() };
        match step_dangerous(&statics, &st, "a", &t, &args, seams, &[vec![1, 4, 5, 6]], "") {
            DangerousStep::Done { state, wounds_landed, spent_regen_grant, .. } => {
                assert_eq!((wounds_landed, spent_regen_grant, state.buffs[0].len()), (1, true, 1));
            }
            other => panic!("expected Done, got {other:?}"),
        }
        match step_dangerous(&statics, &st, "a", &t, &args, seams, &[vec![2, 3, 4, 6]], "") {
            DangerousStep::Done { wounds_landed, spent_regen_grant, .. } => assert_eq!((wounds_landed, spent_regen_grant), (0, false)),
            other => panic!("expected zero-wound Done, got {other:?}"),
        }
        match step_dangerous(&statics, &st, "a", &t, &args, step_seams(EPOCH_73_V36 - 1), &[vec![1, 4, 5, 6]], "") {
            DangerousStep::Done { wounds_landed, spent_regen_grant, .. } => assert_eq!((wounds_landed, spent_regen_grant), (1, true)),
            other => panic!("expected below-73 Done, got {other:?}"),
        }
        let (plain_st, plain_statics) = squad_state(4, 1, 4);
        match step_dangerous(&plain_statics, &plain_st, "a", &t, &args, seams, &[vec![1, 4, 5, 6]], "") {
            DangerousStep::Done { wounds_landed, spent_regen_grant, .. } => assert_eq!((wounds_landed, spent_regen_grant), (1, false)),
            other => panic!("expected Done without a grant, got {other:?}"),
        }
        let (mut one, one_statics) = squad_state(1, 1, 4);
        regen_grant(&mut one, 0);
        match step_dangerous(&one_statics, &one, "a", &t, &DangerousArgs { dice: 1, ..Default::default() }, seams, &[vec![1]], "") {
            DangerousStep::Done { state, wounds_landed, spent_regen_grant, .. } => {
                assert_eq!((wounds_landed, state.alive[0], spent_regen_grant, state.buffs[0].len()), (1, 0, true, 1));
            }
            other => panic!("expected lethal Done, got {other:?}"),
        }
    }
}
