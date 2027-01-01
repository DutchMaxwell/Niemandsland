#!/usr/bin/env python3
"""Static census of the GDScript table: how many lines are left, and who still calls them.

tools/table_census.json maps groups to "file:function" ids (a whole file when the id has
no ':'). Per id: lines (function = its column-0 `func` up to the next top-level
declaration, excluding the next function's leading `##` block; whole file = its line count) and callers: `name(` call sites (plus
Callable/call("name") references) in scripts/ + tools/ (prod) and test/ (test). The
report ends with `TABLE LINES LEFT: N`. The report is NOT committed: a committed copy changed its TOTAL rows and
counter in every census PR, so every merge left the other open PRs in conflict on a generated file. --check compares
the report with the same report computed on the base commit (see below); the comparison reads two numbers per row
(lines, prod callers), never the test-caller column the printed report adds, so a test edit never moves it. The
manifest's planner_tags
list EVERY column-0 function of the planner files under exactly one tag of tag_vocabulary; the report prints the
function count and code lines per tag (no trailing blank/comment lines) just above the counter, which is unchanged.
Below the tag table the printed report adds `TEST CALLERS BY TAG`: per tag the functions that have a caller in test/
and their call sites, counted like the group callers (`name(` and Callable/call("name")) but only when the line names
the class of the function's file, so a same-named function of another planner file is not charged. The section is
printed, never committed.

The manifest's `owners` section (Plan H, H-1) names the groups whose prod call sites are counted per owner: each calling
function maps to an owner, each owner to the plan step that retires its sites. The report carries
`owner <group> <owner> <sites> <retire>` rows (plus a TOTAL per group); --check is red on a call site whose enclosing
function has no owner row.

The manifest's `ai_layer` section maps an id (same form as in a group) to a reason sentence: planner code that only
CHOOSES for the AI (a spell, a target, a spot), rolls no dice and decides no rule outcome. Such an id leaves its group,
so the group rows and TABLE LINES LEFT hold counted lines only; the report lists it as `ai_layer <id> <lines> <reason>`
under `AI LAYER LINES: N`, just above the counter. Hard failures (ai_layer()): an id that is also counted in a group
(or overlaps a counted id of the same file), an empty reason, a dice or random token in its source or in any function of
scripts/ it reaches by calls or property get/set bodies (DICE_TOKENS; CallGraph: by name, transitive, the message names
the chain; its limit is spelled out there), an id that is gone, and a caller in a counted rule function of RULE_FILES.

The manifest's `sweeps` section names rule families taken by call graph instead of by name: {sweep: {"groups": [...],
"adapters": {function id: reason}}}. The groups are counted as always; an adapter decides nothing (it packs a core
door's query and applies its answer, draws a panel, writes a log text, relays to a peer) and is listed as
`adapter <sweep> <id> <lines> <reason>` under `ADAPTER LINES: N`, outside the counter. Hard failures (sweeps()): an
adapter that is counted too, has no reason, holds a dice token or is gone, and the closure: a function that no group,
ai_layer or adapter lists while every one of its callers sits in the sweep.

The manifest's `rule_facts` section maps a function id to one sentence naming the rule fact it still computes in
GDScript for the AI (who has Counter, the melee reach, the EBR relay) and the book rule. Its lines are counted apart, as
`rule_fact <id> <lines> <reason>` rows under `RULE FACT LINES LEFT: N`, outside TABLE LINES LEFT; --check is red when
they grow against the base (the base report without the section sets none), on an id that is gone (a finished move
deletes its id in the same diff) and on an id that a group, ai_layer or adapter also lists (rule_facts()).

  python3 tools/table_census.py            print the report
  python3 tools/table_census.py --write   rewrite tools/table_census.json in its committed form: two-space JSON, one list
                                           entry per line, key and list order as they stand (manifest_text); --txt PATH
                                           also writes the report (lines and prod callers only) to a local file
  python3 tools/table_census.py --runtime census.json   print the report + the soak's table share of AI volleys
                                           (+ the SHADOW and DENY MODE sections when the soak carries them)
  python3 tools/table_census.py --check    check against the BASE report: the report the base commit's own tool prints
                                           on the base commit's tree (--base REF). By default a pull_request or a push
                                           to the default branch uses the first parent. Other branch pushes use the
                                           merge base with the default branch. Local runs use the merge base with origin/main.
                                           Prints `TABLE LINES LEFT: base -> head`. Rows that grew above the
                                           base are red with the diff unless the PR carries the label `census-growth`
                                           (growth_accepted: pull_request runs only; a push run warns). --check --txt
                                           PATH compares with a report file instead (the old ratchet). Exit 1
                                           if a census/manifest entry is missing from code or manifest, if a planner
                                           function has no tag, if an unlisted prod caller appears ("file:function"
                                           or "@group"), or if an ai_layer entry breaks one of its guards (also red
                                           for --write). A listed caller that is gone is fine on purpose.
  python3 tools/table_census.py --gate-tag gd_search   exit 1 while a test still calls a function of that tag and
                                           list each one as file:function (the gate for clearing the GDScript search)
  python3 tools/table_census.py --gate-file tools/x.gd --gate-tag gd_search,tools_only   the same gate for a tool
                                           script: prints `tool_callers <tag> <file> <sites>` per tag and file (sites counted
                                           like the test callers: class-qualified calls, comments ignored), exit 1 while any
                                           is > 0, exit 2 when a file is missing unless --allow-missing (a retired tool)
"""
import argparse
import bisect
import contextlib
import difflib
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

FUNC = re.compile(r"^(?:static\s+)?func\s+(\w+)")
TOP = re.compile(r"^(?:static\b|func\b|class\b|const\b|var\b|signal\b|enum\b|extends\b|@)")
# A top-level data declaration (`file:NAME` ids): const / var / static var / enum at column 0, annotations allowed.
TOP_DECL = re.compile(r"^(?:@\w+(?:\([^)]*\))?\s+)*(?:static\s+)?(?:const|var|enum)\s+(\w+)")
CALLISH = re.compile(r"\b(?:call|call_deferred|callv|Callable|bind)\b")
CLASS = re.compile(r"^class_name\s+(\w+)")
# The dice and random entry points of scripts/: none may appear in the source of an ai_layer id, nor in any function it
# reaches by calls (comments do not count). Table dice: the AI controller's traced draw, the tray roll and its
# owner/free-roll doors, the Parry and ignore-group rolls, the core roll, the quick roll, `.roll(` / `.reroll(` on the
# dice roller and every `roll_...(` call; engine randomness: randi/randf/randfn/randomize (+ _range), a `..._rng`
# object, RandomNumberGenerator, shuffle() and pick_random(). A bare `rng` counts too (BARE_RNG), unless the function
# declares it as a plain local that is no generator (NOT_AN_RNG: `var rng := int(...)`, a range in inches).
DICE_TOKENS = (r"\b_draw_traced\b", r"\b_solo_tray_roll\b", r"\b_owner_roll\w*", r"\b_solo_human_free_roll\b",
               r"\b_solo_parry_roll\b", r"\b_solo_roll_ignore_group\b", r"\bcore_roll\b", r"\bquick_roll\b",
               r"\.(?:roll|reroll)\(", r"\broll_\w+\(", r"\brand(?:i|f|fn|omize)(?:_range)?\b", r"\b\w*_rng\b",
               r"\bRandomNumberGenerator\b", r"\bshuffle\(", r"\bpick_random\(")
DICE = re.compile("|".join(DICE_TOKENS))
BARE_RNG = re.compile(r"\brng\b")
NOT_AN_RNG = re.compile(r"\bvar\s+rng\b[^=]*=(?!.*(?:rng|RandomNumberGenerator))")
ANY_FUNC = re.compile(r"^(\s*)(?:static\s+)?func\s+(\w+)")
CALL = re.compile(r"(?:\b([A-Za-z_]\w*)\s*\.\s*)?\b([A-Za-z_]\w*)\s*\(")
SOLO_PARAM = re.compile(r"^(?:static\s+)?func\s+\w+\s*\(\s*(\w+)\s*:\s*SoloController\s*[,)]")
CORE_MOVE = re.compile(r"^\s*return\s+(\w+)\s*\.\s*_core_node_ready\s*\(\s*\)\s*\.\s*(unit_move)\s*\(")
PRELOAD = re.compile(r"^\s*(?:const|var)\s+(\w+)\s*(?::\s*\w+\s*)?:?=\s*preload\(\s*[\"']res://([^\"']+)[\"']")
INNER = re.compile(r"^\s*class\s+(\w+)")
AUTOLOAD = re.compile(r"^(\w+)\s*=\s*\"\*?res://([^\"]+)\"")
DECL = re.compile(r"\b(?:var|const|for)\s+(\w+)|\bfunc\b[^(]*\(([^)]*)")
PROP = re.compile(r"^(\s*)(?:@\w+(?:\([^)]*\))?\s+)*(?:static\s+)?var\s+(\w+)\b(.*)$")
INLINE_ACCESSOR = re.compile(r":\s*(?:get|set)\s*=")
ATTR = re.compile(r"\.\s*([A-Za-z_]\w*)\b(?!\s*\()")
WORD = re.compile(r"[A-Za-z_]\w*")
# Rule code for the ai_layer caller guard: a counted function of these files resolves rules on the table, so a
# function it calls is not a mere AI choice. (The AI's own decision code in scripts/solo/ may call its choosers.)
RULE_FILES = ("scripts/main.gd",)
# Entered by the engine, not by a caller: a sweep never takes one in for having no caller outside the family.
ENGINE_ENTRY = re.compile(r"^_(?:ready|process|physics_process|input|unhandled_input|unhandled_key_input|notification|init|enter_tree|exit_tree|draw)$|^_on_")


def strip_comment(line):
    quote = None
    for i, ch in enumerate(line):
        if quote:
            quote = None if ch == quote and line[i - 1] != "\\" else quote
        elif ch in "\"'":
            quote = ch
        elif ch == "#":
            return line[:i]
    return line


class Source:
    def __init__(self, path, rel):
        self.rel = rel
        self.lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
        self.code = [strip_comment(ln) if "#" in ln else ln for ln in self.lines]
        self.text = "\n".join(self.code)
        self.funcs = [(i, m.group(1)) for i, ln in enumerate(self.lines) if (m := FUNC.match(ln))]
        self.decls = [(i, m.group(1)) for i, ln in enumerate(self.lines) if (m := TOP_DECL.match(ln))]

    def start(self, name):
        """First line of a column-0 function or, failing that, of a top-level data declaration (const/var/enum)."""
        return next((i for i, n in self.funcs + self.decls if n == name), None)

    def is_decl(self, name):
        return all(n != name for _, n in self.funcs) and any(n == name for _, n in self.decls)

    def span(self, name):
        """Count up to the next top-level declaration. Between functions, leave out only the
        contiguous column-zero doc block attached to the next function. Keep separator lines."""
        start = self.start(name)
        if start is None:
            return None
        end = next((i for i in range(start + 1, len(self.lines)) if TOP.match(self.lines[i])), len(self.lines))
        if end < len(self.lines) and FUNC.match(self.lines[start]) and FUNC.match(self.lines[end]):
            while self.lines[end - 1].startswith("##"):
                end -= 1
        return end - start

    def code_span(self, name):
        """span without the blank and column-0 comment lines before the next declaration (they belong to that one)."""
        start = next(i for i, n in self.funcs if n == name)
        end = start + self.span(name)
        while end - 1 > start and (not self.lines[end - 1].strip() or self.lines[end - 1].startswith("#")):
            end -= 1
        return end - start

    def enclosing(self, i):
        k = bisect.bisect_right([s for s, _ in self.funcs], i) - 1
        return self.funcs[k][1] if k >= 0 else "<file>"


def load_sources(root):
    sources = {}
    for sub in ("scripts", "tools", "test"):
        for p in sorted((root / sub).rglob("*.gd")):
            sources[p.relative_to(root).as_posix()] = Source(p, p.relative_to(root).as_posix())
    return sources


def census(root, manifest, sites=None, sources=None):
    """Return (rows, new callers). rows: (group, id, lines, prod, test). A list passed as `sites` collects every prod
    call site as (group, id, "file:enclosing function"), the input of owner_rows."""
    sources = load_sources(root) if sources is None else sources
    members = {i: g for g, ids in manifest["groups"].items() for i in ids}
    allowed = manifest.get("allowed_callers", {})
    rows, bad = [], set()
    klasses = {m.group(1): rel for rel, s in sources.items() for ln in s.lines[:40] if (m := CLASS.match(ln))}
    for group, ids in sorted(manifest["groups"].items()):
        for ident in sorted(ids):
            file, _, name = ident.partition(":")
            src = sources.get(file)
            if src is None or (name and src.span(name) is None):
                raise SystemExit(f"table census: {ident} not found (a deleted function leaves the manifest in the same diff)")
            n = {True: 0, False: 0}  # is-prod -> count
            if not name:
                klass = next((m.group(1) for ln in src.lines if (m := re.match(r"class_name\s+(\w+)", ln))), "(?!)")
                pat = re.compile(r"\b%s\b|res://%s" % (klass, re.escape(file)))
                for rel, other in sources.items():
                    if rel != file and pat.search(other.text):
                        n[not rel.startswith("test/")] += 1
                rows.append((group, ident, len(src.lines), n[True], n[False]))
                continue
            call, ref = re.compile(r"\b%s\(" % name), re.compile(r"[\"']%s[\"']" % name)
            own = range(0)
            if src.is_decl(name):  # a data declaration is "called" wherever its name is read; its own lines are not a reader
                call, own = re.compile(r"\b%s\b" % name), range(src.start(name), src.start(name) + src.span(name))
                klass = next((m.group(1) for ln in src.lines if (m := CLASS.match(ln))), None)
                far = re.compile(r"\b%s\.%s\b" % (klass, name) if klass else r"\.%s\b" % name)  # another file names the class
            for rel, other in sources.items():
                for i, code in enumerate(other.code if name in other.text else ()):
                    if ((m := FUNC.match(code)) and m.group(1) == name) or (rel == file and i in own):
                        continue
                    if own and rel != file:
                        hit = far.search(code)
                    else:
                        hit = call.search(code) or (ref.search(code) and CALLISH.search(code))
                        if hit and rel != file and other.span(name) is not None and not other.is_decl(name) \
                                and not re.search(r"\.\s*%s\(" % name, code) and not ref.search(code):
                            hit = None   # a bare name( in a file with its own function of that name calls its own
                        if hit and (q := re.search(r"\b([A-Z]\w*)\s*\.\s*%s\(" % name, code)) and \
                                klasses.get(q.group(1), file) != file and len(call.findall(code)) == 1:
                            hit = None   # Other.name( names another script class that has its own function of that name
                    if hit:
                        n[not rel.startswith("test/")] += 1
                        caller = f"{rel}:{other.enclosing(i)}"
                        ok = {caller, "@" + members.get(caller, "\0")} & set(allowed.get(ident, []))
                        if not rel.startswith("test/") and sites is not None:
                            sites.append((group, ident, caller))
                        if not rel.startswith("test/") and not ok:
                            bad.add((ident, caller))
            rows.append((group, ident, src.span(name), n[True], n[False]))
    return rows, sorted(bad)


def owner_rows(sites, manifest):
    """Return (rows, unowned). The manifest's `owners` section names the groups whose prod call sites are counted per owner
    (`groups`), maps each calling function to an owner (`functions`, "file:function") and each owner to the plan step that
    retires its sites (`retire`, one token). `by_group` (group -> {"file:function": owner}) names the owner of ONE group's sites
    where the function already owns another group's (the AI body calls the Dangerous test and the beats; each retires apart).
    rows: (group, owner, sites, retire), sorted, plus one `TOTAL` row per group;
    unowned: the call sites whose enclosing function has no owner row, as (callee, caller). A listed function that is gone is
    fine on purpose (its sites shrink); an owner without a retire token is a manifest error."""
    spec = manifest.get("owners")
    if not spec:
        return [], []
    counts, unowned = {}, []
    for group, ident, caller in sites:
        if group not in spec["groups"]:
            continue
        owner = spec.get("by_group", {}).get(group, {}).get(caller) or spec["functions"].get(caller)
        if owner is None:
            unowned.append((ident, caller))
            continue
        if owner not in spec["retire"]:
            raise SystemExit(f"table census: owner {owner!r} of {caller} has no retire step in owners.retire")
        counts[(group, owner)] = counts.get((group, owner), 0) + 1
    rows = [(g, o, n, spec["retire"][o]) for (g, o), n in sorted(counts.items())]
    rows += [(g, "TOTAL", sum(n for (gg, _), n in counts.items() if gg == g), "-") for g in sorted({g for g, _ in counts})]
    return sorted(rows, key=lambda r: (r[0], r[1] == "TOTAL", r[1])), sorted(set(unowned))


def _overlap(a, b):
    """Two ids cover the same lines: the same id, or a whole file and one of its functions."""
    (fa, _, na), (fb, _, nb) = a.partition(":"), b.partition(":")
    return fa == fb and (na == nb or not na or not nb)


def ai_layer(root, manifest, sources):
    """Return (rows, problems) for the manifest's `ai_layer` section ({id: reason}). rows: (id, lines, reason), lines by
    the census span rule. The model: an AI-layer id is NOT a member of any group, so a group's rows and TOTAL stay the
    sum of counted lines and nothing is subtracted behind the reader's back. Problems (each red for --check/--write):
    (a) the id is also counted (in a group, or it overlaps a counted or another ai_layer id of the same file: it would
    be listed twice and never leave the counter); (b) no reason; (c) a dice token (dice_tokens) in its source or in any
    function it reaches by calls (CallGraph: name-based and transitive, the message names the chain); (d) the id is not in
    the source; (e) a caller in a counted function of RULE_FILES (a function id: a `name(`/Callable site like the group
    callers; a whole file: its class name or path inside such a function)."""
    spec = manifest.get("ai_layer", {})
    counted = {i: g for g, ids in manifest["groups"].items() for i in ids}
    rows, bad, live, graph = [], [], [], CallGraph(sources, root) if spec else None
    for ident, reason in sorted(spec.items()):
        file, _, name = ident.partition(":")
        src = sources.get(file)
        if src is None or (name and src.span(name) is None):
            bad.append(f"ai_layer {ident} is not in the source (a deleted function leaves the manifest in the same diff)")
            continue
        live.append(ident)
        if not isinstance(reason, str) or not reason.strip():
            bad.append(f"ai_layer {ident} has no reason (say in one sentence why it is an AI choice)")
        bad += [f"ai_layer {ident} is also counted in group {g} as {o}: an AI-layer id leaves its group, it is never in both"
                for o, g in sorted(counted.items()) if _overlap(ident, o)]
        bad += [f"ai_layer {ident} overlaps the ai_layer id {o}: its lines would be listed twice"
                for o in sorted(spec) if o != ident and _overlap(ident, o)]
        start = src.start(name) if name else 0
        lines = src.span(name) if name else len(src.lines)
        if dice := dice_tokens(src.code[start:start + lines]):
            bad.append(f"ai_layer {ident} holds a dice or random token ({', '.join(dice)}): dice are rules, not an AI choice")
        elif hit := graph.dice_chain(
                [n for nodes in graph.by_file.get(file, {}).values() for n in nodes if not name or (n[1] == name and n[2] == start)] +
                [n for nodes in graph.props_of.get(file, {}).values() for n in nodes if not name]):
            chain = " -> ".join([ident] + [f"{rel}:{fn}" for rel, fn, _, _ in hit[0][1 if name else 0:]])
            bad.append(f"ai_layer {ident} reaches a dice or random token by calls: {chain} -> {', '.join(hit[1])} "
                       "(dice are rules, not an AI choice)")
        rows.append((ident, lines, " ".join(str(reason).split()) if isinstance(reason, str) else ""))
    rule = {i: g for i, g in counted.items() if i.partition(":")[0] in RULE_FILES and ":" in i}
    sites = []
    census(root, {"groups": {"ai_layer": [i for i in live if ":" in i]}}, sites, sources)
    bad += [f"ai_layer {ident} is called from rule code {caller} (group {rule[caller]}): it decides a rule outcome there"
            for _, ident, caller in sorted(set(sites)) if caller in rule]
    # Data is stricter than calls: a top-level declaration read by ANY counted function (not only RULE_FILES) is rule
    # data, whether it is an ai_layer id of its own or sits inside a whole-file ai_layer id.
    fn_ids = {i: g for i, g in counted.items() if ":" in i}
    bad += [f"ai_layer {ident} is read by counted code {caller} (group {fn_ids[caller]}): rule data stays counted"
            for _, ident, caller in sorted(set(sites))
            if caller in fn_ids and caller not in rule and sources[ident.partition(":")[0]].is_decl(ident.partition(":")[2])]
    for ident in (i for i in live if ":" not in i):
        klass = next((m.group(1) for ln in sources[ident].lines if (m := CLASS.match(ln))), "(?!)")
        pat = re.compile(r"\b%s\b|res://%s" % (klass, re.escape(ident)))
        for caller, g in sorted(rule.items()):
            src, name = sources.get(caller.partition(":")[0]), caller.partition(":")[2]
            start = next((i for i, n in src.funcs if n == name), None) if src else None
            body = "\n".join(src.code[start:start + src.span(name)]) if start is not None else ""
            if start is not None and pat.search(body):
                bad.append(f"ai_layer {ident} is used by rule code {caller} (group {g}): it decides a rule outcome there")
        names = "|".join(sorted({n for _, n in sources[ident].decls}))
        data = re.compile(r"\b%s\.(%s)\b" % (klass, names)) if names else None
        for caller, g in sorted(fn_ids.items()) if data else ():
            src, name = sources.get(caller.partition(":")[0]), caller.partition(":")[2]
            start = src.start(name) if src else None
            if start is not None and src.rel != ident and (m := data.search("\n".join(src.code[start:start + src.span(name)]))):
                bad.append(f"ai_layer {ident}: its declaration {m.group(1)} is read by counted code {caller} (group {g}): "
                           "rule data stays counted")
    return rows, bad


def sweeps(root, manifest, sources):
    """Return (rows, problems) for the manifest's `sweeps` section: {name: {"groups": [group, ...], "adapters": {function
    id: reason}}}. A sweep is one rule family taken by its call graph instead of by its names: its counted groups plus
    its adapters (functions that decide nothing: they pack a core door's query and apply its answer, draw a panel, write
    a log line, relay to a peer). rows: (sweep, id, lines, reason); adapter lines never enter the counter. Problems:
    an adapter that is no function id, is not in the source, has no reason, is also counted or an ai_layer id, or holds a
    dice or random token (dice are rules); and the closure: a column-0 function of scripts/ that no group, ai_layer or
    adapter lists, is no engine entry (ENGINE_ENTRY) and whose callers (CallGraph, at least one) ALL sit in the sweep.
    Such a function belongs to the family whatever its name is, so somebody has to say what it is."""
    spec = manifest.get("sweeps", {})
    if not spec:
        return [], []
    counted = {i: g for g, ids in manifest["groups"].items() for i in ids}
    classified = set(counted) | set(manifest.get("ai_layer", {})) | {i for sw in spec.values() for i in sw.get("adapters", {})}
    graph, rows, bad, callers = CallGraph(sources, root), [], [], {}
    ident = lambda node: f"{node[0]}:{node[1]}"
    for nodes in graph.by_name.values():
        for node in nodes:
            for callee in graph.callees(node):
                callers.setdefault(callee, set()).add(ident(node))
    for sweep, sw in sorted(spec.items()):
        adapters = sw.get("adapters", {})
        # A file retired from whole-file counting still owns every function, including unused helpers.
        # Only class metadata and comments can live outside the individually checked adapters.
        for file in sw.get("adapter_files", []):
            src = sources.get(file)
            if not src or not src.funcs or not file.startswith("scripts/"):
                bad.append(f"adapter file {file} needs a production script with functions")
                continue
            for line, code in enumerate(src.code):
                if not code.strip() or (line > src.funcs[0][0] and code[0].isspace()):
                    continue
                if m := FUNC.match(code):
                    if f"{file}:{m[1]}" not in adapters:
                        bad.append(f"adapter file {file}: unclassified function {m[1]} in sweep {sweep}")
                elif not re.fullmatch(r"(?:class_name\s+\w+|extends\s+RefCounted)\s*", code):
                    bad.append(f"adapter file {file}: unclassified declaration at line {line + 1}")
        for i, reason in sorted(adapters.items()):
            file, _, name = i.partition(":")
            src = sources.get(file)
            if not name:
                bad.append(f"adapter {i} is not a function id (a sweep lists functions, 'file:function')")
                continue
            if src is None or src.span(name) is None:
                bad.append(f"adapter {i} is not in the source (a deleted function leaves the manifest in the same diff)")
                continue
            if not isinstance(reason, str) or not reason.strip():
                bad.append(f"adapter {i} has no reason (name the door it calls, or say why it decides nothing)")
            bad += [f"adapter {i} is also counted in group {g} as {o}: a function is a rule or an adapter, never both"
                    for o, g in sorted(counted.items()) if _overlap(i, o)]
            bad += [f"adapter {i} is also the ai_layer id {o}" for o in sorted(manifest.get("ai_layer", {})) if _overlap(i, o)]
            if dice := dice_tokens(src.code[src.start(name):src.start(name) + src.span(name)]):
                bad.append(f"adapter {i} holds a dice or random token ({', '.join(dice)}): dice are rules, it is counted")
            rows.append((sweep, i, src.span(name), " ".join(str(reason).split()) if isinstance(reason, str) else ""))
        family = {i for g in sw.get("groups", []) for i in manifest["groups"].get(g, [])} | set(adapters)
        for rel, funcs in sorted(graph.by_file.items()):
            for name, nodes in sorted(funcs.items()):
                node = next((n for n in nodes if n[2] == sources[rel].start(name)), None)
                who = callers.get(node, set()) - {f"{rel}:{name}"}
                if node and who and who <= family and f"{rel}:{name}" not in classified and rel not in classified \
                        and not ENGINE_ENTRY.match(name):
                    bad.append(f"sweep {sweep}: {rel}:{name} is not classified - every caller sits in the sweep "
                               f"({', '.join(sorted(who)[:3])}): list it in a group of the sweep, or as an adapter with its reason")
    return rows, bad


def rule_facts(manifest, sources):
    """Return (rows, problems) for the manifest's `rule_facts` section ({"file:function": reason}). rows: (id, lines,
    reason), lines by the census span rule. Problems (red for --check/--write): no function id, not in the source, no
    reason, and an id that a group, ai_layer or adapter also lists (its lines would be counted twice)."""
    counted = {i: f"group {g}" for g, ids in manifest["groups"].items() for i in ids}
    counted |= {i: "ai_layer" for i in manifest.get("ai_layer", {})}
    counted |= {i: f"adapter of sweep {s}" for s, sw in manifest.get("sweeps", {}).items() for i in sw.get("adapters", {})}
    rows, bad = [], []
    for ident, reason in sorted(manifest.get("rule_facts", {}).items()):
        file, _, name = ident.partition(":")
        src = sources.get(file)
        if src is None or not name or all(n != name for _, n in src.funcs):
            bad.append(f"rule_fact {ident} is not a function in the source (a finished move deletes its id from rule_facts "
                       "in the same diff)")
            continue
        if not isinstance(reason, str) or not reason.strip():
            bad.append(f"rule_fact {ident} has no reason (name the rule fact it computes and the book rule)")
        bad += [f"rule_fact {ident} is also listed as {o} ({kind}): a function is counted once"
                for o, kind in sorted(counted.items()) if _overlap(ident, o)]
        rows.append((ident, src.span(name), " ".join(reason.split()) if isinstance(reason, str) else ""))
    return rows, bad


def dice_tokens(lines):
    """The dice and random tokens in a function's code lines (DICE, plus a bare `rng` that is not a plain local)."""
    found = {m.group(0).lstrip(".") for code in lines for m in DICE.finditer(code)}
    if any(BARE_RNG.search(code) for code in lines) and not any(NOT_AN_RNG.search(code) for code in lines):
        found.add("rng")
    return sorted(found)


class CallGraph:
    """The functions of scripts/ and who calls whom, by name (no types are known): the input of the transitive dice
    guard. A function = any `func`, also one of an inner class, and any property with a get/set body; its body runs to
    the next top-level declaration (column 0) or to the next line indented no deeper (inner class, property). Inside
    a body the guard follows:
    - `Name.f(` where Name is a script class (class_name), an autoload singleton of project.godot, a preloaded script
      or an inner class: that file's `f`. A capitalised Name that is none of these and is not declared in the calling
      file (var, const, parameter, loop variable) is an engine class and is not followed;
    - a bare `f(` or `self.f(`: this file's `f`, else every `f` of scripts/ (an inherited one);
    - `anything.f(`, also on a capitalised variable: the one `f` of scripts/ when a single file defines it; when
      several do, the `f` of this file and of every class this file names (the receiver's type has to come from
      somewhere);
    - a property with a get/set body: a bare mention of one of this file's, and `anything.name` (read or written)
      resolved like `anything.f(`;
    - a bare mention of a function of this file without `(` (a Callable, a signal connection): that function;
    - a quoted "f" on a call/Callable line: every `f` of scripts/.
    Wide on purpose: a false red is a manifest question, a false green hides a die. NOT followed (the guard's limit):
    a Callable that arrives as a value (a parameter, a stored lambda); a signal emission into its handlers; a
    function name built at run time; calls into the engine; and a method or property that several scripts define when
    it is used on a value whose class the calling file never names (a typed parameter, a member or `super.` whose
    run-time subclass is named nowhere in the file)."""

    def __init__(self, sources, root=None):
        self.src = {rel: s for rel, s in sources.items() if rel.startswith("scripts/")}
        self.by_name, self.by_file, self.klass, self.alias, self._callees, self._named = {}, {}, {}, {}, {}, {}
        self.props, self.props_of, self.declared = {}, {}, {}
        project, section = (root / "project.godot" if root else None), ""
        for ln in project.read_text(encoding="utf-8", errors="replace").splitlines() if project and project.is_file() else ():
            section = ln.strip() if ln.startswith("[") else section
            if section == "[autoload]" and (m := AUTOLOAD.match(ln)) and m.group(2) in self.src:
                self.klass[m.group(1)] = m.group(2)   # an autoload singleton is a script, with or without class_name
        for rel, s in self.src.items():
            self.declared[rel] = {d.group(1) for ln in s.code for d in DECL.finditer(ln) if d.group(1)} | \
                {w.group(0) for ln in s.code for d in DECL.finditer(ln) if d.group(2)
                 for part in d.group(2).split(",") if (w := WORD.search(part))}
            for i, ln in enumerate(s.lines):
                if m := CLASS.match(ln):
                    self.klass[m.group(1)] = rel
                elif m := PRELOAD.match(ln):
                    self.alias[(rel, m.group(1))] = m.group(2)
                elif m := INNER.match(ln):
                    self.alias[(rel, m.group(1))] = rel
                inline = (m := PROP.match(s.code[i])) and INLINE_ACCESSOR.search(m.group(3))
                if m and (inline or (m.group(3).rstrip().endswith(":") and "func" not in m.group(3))):
                    end = i + 1 if inline else next((k for k in range(i + 1, len(s.lines)) if s.code[k].strip() and
                                                         len(s.code[k]) - len(s.code[k].lstrip()) <= len(m.group(1))), len(s.lines))
                    node = (rel, m.group(2), i, end)   # a property with a get/set body: a function of its own
                    self.props.setdefault(m.group(2), []).append(node)
                    self.props_of.setdefault(rel, {}).setdefault(m.group(2), []).append(node)
            for i, ln in enumerate(s.lines):
                if not (m := ANY_FUNC.match(ln)):
                    continue
                if m.group(1):
                    end = next((k for k in range(i + 1, len(s.lines)) if s.code[k].strip() and
                                len(s.code[k]) - len(s.code[k].lstrip()) <= len(m.group(1))), len(s.lines))
                else:
                    end = i + s.span(m.group(2)) if next(k for k, n in s.funcs if n == m.group(2)) == i else \
                        next((k for k in range(i + 1, len(s.lines)) if TOP.match(s.lines[k])), len(s.lines))
                node = (rel, m.group(2), i, end)
                self.by_name.setdefault(m.group(2), []).append(node)
                self.by_file.setdefault(rel, {}).setdefault(m.group(2), []).append(node)

    def names(self, rel):
        """The files whose class `rel` names (its own, a class_name it mentions, a script it preloads)."""
        if rel not in self._named:
            words = set(WORD.findall(self.src[rel].text))
            self._named[rel] = {rel} | {f for k, f in self.klass.items() if k in words} | \
                {f for (r, _), f in self.alias.items() if r == rel}
        return self._named[rel]

    def code(self, node):
        return self.src[node[0]].code[node[2]:node[3]]

    def callees(self, node):
        if node not in self._callees:
            mine, out = self.by_file.get(node[0], {}), []
            mine_props, named = self.props_of.get(node[0], {}), self.names(node[0])
            is_prop = node in self.props.get(node[1], ())
            body = self.code(node)
            solo = SOLO_PARAM.match(body[0])
            for code in body[0 if is_prop else 1:]:
                # The typed controller returns NmlCore here. Hide only that method token from both
                # the call and bare Callable scans. Still follow the getter and every argument.
                if solo and (query := CORE_MOVE.match(code)) and query[1] == solo[1]:
                    code = code[:query.start(2)] + code[query.end(2):]
                for name in ATTR.findall(code) if self.props else ():
                    hits = self.props.get(name, [])   # a property read or written on any receiver: its get/set body
                    out += hits if len({n[0] for n in hits}) == 1 else [n for n in hits if n[0] in named]
                out += [n for w in WORD.findall(code) if w in mine_props for n in mine_props[w]]
                for m in CALL.finditer(code):
                    qual, name = m.group(1) or "", m.group(2)
                    if name not in self.by_name:
                        continue
                    dotted = not qual and code[:m.start()].rstrip().endswith(".")
                    home = self.alias.get((node[0], qual)) or self.klass.get(qual)
                    if home and name in self.by_file.get(home, {}):
                        out += self.by_file[home][name]
                    elif qual[:1].isupper() and not home and qual not in self.declared[node[0]]:
                        continue                      # an engine class (FileAccess.open, Vector2.from_angle)
                    elif not dotted and qual in ("", "self"):
                        out += mine.get(name) or self.by_name[name]
                    elif len({n[0] for n in self.by_name[name]}) == 1:
                        out += self.by_name[name]
                    else:
                        out += [n for n in self.by_name[name] if n[0] in named]
                out += [n for w in WORD.findall(code) if w in mine for n in mine[w]]
                if CALLISH.search(code):
                    out += [n for q in re.findall(r"[\"'](\w+)[\"']", code) for n in self.by_name.get(q, [])]
            self._callees[node] = list(dict.fromkeys(n for n in out if n != node))
        return self._callees[node]

    def dice_chain(self, roots):
        """Breadth first from `roots` (nodes): the shortest call chain to a function that holds a dice token, as
        ([node, ...], tokens), or None. Every function is visited once, so a call cycle ends."""
        seen, queue = set(roots), [(r, [r]) for r in roots]
        while queue:
            node, path = queue.pop(0)
            if tokens := dice_tokens(self.code(node)):
                return path, tokens
            for nxt in self.callees(node):
                if nxt not in seen:
                    seen.add(nxt)
                    queue.append((nxt, path + [nxt]))
        return None


def planner_tags(root, manifest):
    """Return (rows, problems). rows: tag -> [functions, lines]. A column-0 function of a planner_tags file with no tag,
    two tags or a tag outside tag_vocabulary is a problem; a tagged name that is gone is an error, like in groups."""
    vocab, rows, bad = set(manifest.get("tag_vocabulary", "").split()), {}, []
    for file, tags in sorted(manifest.get("planner_tags", {}).items()):
        src, seen = Source(root / file, file), {}
        for tag, names in sorted(tags.items()):
            if tag not in vocab:
                bad.append(f"{file} uses the unknown planner tag {tag!r} (tag_vocabulary)")
            for name in names.split():
                if src.span(name) is None:
                    raise SystemExit(f"table census: {file}:{name} not found (a deleted function leaves the manifest in the same diff)")
                if name in seen:
                    bad.append(f"{file}:{name} carries two planner tags ({seen[name]}, {tag})")
                seen[name] = tag
                row = rows.setdefault(tag, [0, 0])
                row[0], row[1] = row[0] + 1, row[1] + src.code_span(name)
        bad += [f"{file}:{n} has no planner tag (add it to planner_tags in tools/table_census.json)" for _, n in src.funcs if n not in seen]
    return rows, bad


def _count_calls(src, name, klass):
    """Lines of `src` (a Source) that call `name` of a planner file whose class is `klass`: `name(` or a Callable/call
    reference, but only when the line also names `klass`, so a same-named function of another class is not charged;
    comments and the definition itself never count. No class (a file without class_name) = nothing is countable."""
    if not klass or name not in src.text:
        return 0
    call, ref = re.compile(r"\b%s\(" % name), re.compile(r"[\"']%s[\"']" % name)
    qual, n = re.compile(r"\b%s\b" % klass), 0
    for code in src.code:
        if (m := FUNC.match(code)) and m.group(1) == name:
            continue
        if qual.search(code) and (call.search(code) or (ref.search(code) and CALLISH.search(code))):
            n += 1
    return n


def test_callers(root, manifest):
    """Return (rows, hits). rows: every planner tag -> [functions with a caller in test/, call sites]; hits: tag ->
    the "file:function" ids a test still calls. A test line counts like a group caller (`name(` or a Callable/call
    reference) but only when it also names the class of the function's file (AiPlanner, BattleSim, ...), so a
    same-named function of another planner file is not charged. Test files only; nothing here reaches the report."""
    tests = [Source(p, p.relative_to(root).as_posix()) for p in sorted((root / "test").rglob("*.gd"))]
    rows, hits = {}, {}
    for file, tags in sorted(manifest.get("planner_tags", {}).items()):
        src = Source(root / file, file)
        klass = next((m.group(1) for ln in src.lines if (m := CLASS.match(ln))), None)
        for tag, names in sorted(tags.items()):
            row = rows.setdefault(tag, [0, 0])
            for name in names.split():
                n = sum(_count_calls(other, name, klass) for other in tests)
                if n:
                    row[0], row[1] = row[0] + 1, row[1] + n
                    hits.setdefault(tag, []).append(f"{file}:{name}")
    return rows, hits


def tool_callers(root, manifest, files):
    """Return (rows, hits) for tool scripts (`files`, paths relative to root, all present). rows: file -> planner tag ->
    [functions called, call sites]; hits: file -> tag -> ["planner file:function xN"]. Counted by _count_calls, the same
    matcher as test_callers: a call site is a line that names the class of the function's file."""
    rows, hits = {}, {}
    for rel in files:
        tool = Source(root / rel, rel)
        for file, tags in sorted(manifest.get("planner_tags", {}).items()):
            src = Source(root / file, file)
            klass = next((m.group(1) for ln in src.lines if (m := CLASS.match(ln))), None)
            for tag, names in sorted(tags.items()):
                row = rows.setdefault(rel, {}).setdefault(tag, [0, 0])
                for name in names.split():
                    if n := _count_calls(tool, name, klass):
                        row[0], row[1] = row[0] + 1, row[1] + n
                        hits.setdefault(rel, {}).setdefault(tag, []).append(f"{file}:{name} x{n}")
    return rows, hits


def render(rows, tags=None, callers=None, owners=None, groups=(), ai=None, adapters=None, adapter_files=(), facts=None):
    """`groups`: the manifest's group names; a group whose functions are all deleted (an empty list) still prints its
    `TOTAL 0` row, so the report shows the retired group. `ai`: the ai_layer rows (None = the manifest has no such
    section, nothing is printed; an empty list prints `AI LAYER LINES: 0`). They never enter the counter. `facts`: the
    rule_facts rows, the same way (`RULE FACT LINES LEFT: N`)."""
    out, total = [], 0
    for group in sorted({r[0] for r in rows} | set(groups)):
        mine = [r for r in rows if r[0] == group]
        out += [" ".join(map(str, r)) for r in mine]
        out.append(f"{group} TOTAL " + " ".join(str(sum(r[k] for r in mine)) for k in (2, 3, 4)))
        total += sum(r[2] for r in mine)
    for tag, (n, lines) in sorted((tags or {}).items()):
        out.append(f"planner_tag {tag} {n} {lines}")
    if tags:
        out.append(f"planner_tag TOTAL {sum(n for n, _ in tags.values())} {sum(ln for _, ln in tags.values())}")
    out += [f"owner {g} {o} {n} {retire}" for g, o, n, retire in owners or []]
    if ai is not None:
        out.append(f"AI LAYER LINES: {sum(n for _, n, _ in ai)}")
        out += [f"ai_layer {ident} {n} {reason}" for ident, n, reason in ai]
    if adapters:
        out.append(f"ADAPTER LINES: {sum(r[2] for r in adapters)}")
        out += [f"adapter {sweep} {ident} {n} {reason}" for sweep, ident, n, reason in adapters]
    # Keep whole-file identity, line and caller growth visible to the ratchet without counting spans twice.
    out += [f"adapter_file {file} {n} {prod}" for _, file, n, prod, _ in adapter_files]
    if facts is not None:
        out.append(f"RULE FACT LINES LEFT: {sum(n for _, n, _ in facts)}")
        out += [f"rule_fact {ident} {n} {reason}" for ident, n, reason in facts]
    out.append(f"TABLE LINES LEFT: {total}")
    if callers:
        out += ["", "TEST CALLERS BY TAG"] + [f"test_callers {tag} {n} {sites}" for tag, (n, sites) in sorted(callers.items())]
    return "\n".join(out) + "\n"


def prod_only(text):
    """The report without its printed-only parts (the test-caller column and the TEST CALLERS BY TAG section):
    the text `--write` commits. A test added or removed must not move the committed file nor turn --check red; the
    printed report keeps both."""
    head = text.split("TEST CALLERS BY TAG", 1)[0].rstrip()
    keep = ("owner", "ai_layer", "adapter", "rule_fact", "RULE")   # rows without a test-caller column
    return "".join(" ".join(p[:-1] if len(p) == 5 and p[0] not in keep else p) + "\n" for p in (ln.split() for ln in head.splitlines()))


def _parse_report(text):
    """Parse a prod_only report into {key: (int, ...)} for ratchet comparison."""
    out = {}
    for ln in prod_only(text).splitlines():
        if ln.startswith("TABLE LINES LEFT:"):
            out[("TABLE LINES LEFT:",)] = (int(ln.split(":", 1)[1].strip()),)
        else:
            p = ln.split()
            if ln.startswith("AI LAYER LINES:"):
                out[("AI LAYER LINES:",)] = (int(p[3]),)
            elif ln.startswith("RULE FACT LINES LEFT:"):
                out[("RULE FACT LINES LEFT:",)] = (int(p[4]),)
            elif p and p[0] == "rule_fact":
                out[("rule_fact", p[1])] = (int(p[2]),)
            elif p and p[0] == "ai_layer":
                out[("ai_layer", p[1])] = (int(p[2]),)
            elif p and p[0] == "adapter":
                out[("adapter", p[2])] = (int(p[3]),)
            elif p and p[0] == "owner" and len(p) == 5:
                out[("owner", f"{p[1]}:{p[2]}")] = (int(p[3]),)
            elif len(p) == 4:
                out[(p[0], p[1])] = (int(p[2]), int(p[3]))
    return out


def _ident_exists(root, ident):
    file, _, name = ident.partition(":")
    path = root / file
    return path.is_file() and (not name or Source(path, file).span(name) is not None)


def ratchet_check(root, old_text, want_text):
    """Compare current `want_text` against committed `old_text` as a one-way ratchet.
    Returns (grown, missing_from_manifest, can_shrink)."""
    old_rows, want_rows = _parse_report(old_text), _parse_report(want_text)
    grown = [k for k, wv in want_rows.items()
             if (ov := old_rows.get(k)) is None or any(w > o for w, o in zip(wv, ov))]
    reasons = lambda text: {p[1]: p[3:] for p in (ln.split() for ln in text.splitlines()) if p and p[0] == "ai_layer"}
    old_why = reasons(old_text)
    grown += [("ai_layer", i) for i, why in reasons(want_text).items() if i in old_why and old_why[i] != why]
    if ("RULE FACT LINES LEFT:",) not in old_rows:   # the base has no rule_facts section: its first list is no growth
        grown = [k for k in grown if k[0] not in ("rule_fact", "RULE FACT LINES LEFT:")]
    listed = {k[1] for k in want_rows if len(k) == 2}   # an id relabelled to another group, ai_layer or adapter row
    missing = [k[1] for k in old_rows   # a rule_fact id may leave while its function stays: it asks the core now
               if len(k) == 2 and k[0] not in ("planner_tag", "rule_fact") and k[1] != "TOTAL"
               and k not in want_rows and k[1] not in listed and _ident_exists(root, k[1])]
    can_shrink = not grown and not missing and prod_only(old_text) != want_text
    return grown, missing, can_shrink


def _git(root, *args):
    return subprocess.run(["git", "-C", str(root), *args], capture_output=True, text=True, check=True).stdout.strip()


def _push_merge_base(root, head, default_ref):
    """Fetch both histories, deepening only if the merge base is out of reach.
    FETCH_HEAD names the first requested ref even in a single-branch checkout."""
    for depth in ("--depth=64", "--depth=512", "--unshallow"):
        _git(root, "fetch", "--quiet", "--no-tags", depth, "origin", default_ref, head)
        try:
            return _git(root, "merge-base", "HEAD", "FETCH_HEAD")
        except subprocess.CalledProcessError as exc:
            if exc.returncode != 1 or depth == "--unshallow":
                raise
            if _git(root, "rev-parse", "--is-shallow-repository") != "true":
                raise


def default_base(root):
    """A merge from the default branch takes its first parent from the feature branch. Only the merge
    base includes the default branch's census changes without also including later commits on it."""
    if os.environ.get("GITHUB_ACTIONS") == "true":
        head = _git(root, "rev-parse", "HEAD")
        ref = os.environ.get("GITHUB_REF", "")
        if os.environ.get("GITHUB_EVENT_NAME") == "push" and ref.startswith("refs/heads/"):
            path = os.environ.get("GITHUB_EVENT_PATH")
            event = json.loads(Path(path).read_text()) if path else {}
            default_ref = "refs/heads/" + event.get("repository", {}).get("default_branch", "main")
            if ref != default_ref:
                return _push_merge_base(root, head, default_ref)
        _git(root, "fetch", "--quiet", "--no-tags", "--depth=2", "origin", head)
        return _git(root, "rev-parse", "HEAD^1")
    return _git(root, "merge-base", "HEAD", "origin/main")


@contextlib.contextmanager
def _temp_dir():
    """A temporary directory that is also removed when the tool is stopped by SIGTERM/SIGHUP: those signals
    end Python without running the context manager's finally, leaving the archive tmp????????/base.tar behind."""
    path = tempfile.mkdtemp()
    def _stop(signum, _frame):
        shutil.rmtree(path, ignore_errors=True)
        signal.signal(signum, signal.SIG_DFL)
        os.kill(os.getpid(), signum)
    previous = {}
    for sig in (signal.SIGTERM, getattr(signal, "SIGHUP", None)):
        if sig is None:
            continue
        try:
            previous[sig] = signal.signal(sig, _stop)
        except ValueError:   # not the main thread: no signal handler here
            pass
    try:
        yield Path(path)
    finally:
        for sig, handler in previous.items():
            signal.signal(sig, handler)
        shutil.rmtree(path, ignore_errors=True)


def base_report(root, ref):
    """The prod_only report of commit `ref`: its tree unpacked into a temporary directory and its OWN tool run there
    (the base's tool, manifest and code, so a PR that changes the tool is compared with what main printed). A base
    without the tool has no report ("")."""
    with _temp_dir() as tmp:
        tar = Path(tmp) / "base.tar"
        subprocess.run(["git", "-C", str(root), "archive", "-o", str(tar), ref], check=True)
        tree = Path(tmp) / "tree"
        with tarfile.open(tar) as t:
            t.extractall(tree, filter="data")
        tool = tree / "tools/table_census.py"
        if not tool.exists():
            return ""
        out = subprocess.run([sys.executable, str(tool), "--root", str(tree)], capture_output=True, text=True)
        return prod_only("".join(ln for ln in out.stdout.splitlines(True) if not ln.startswith("::")))


GROWTH_LABEL = "census-growth"


def growth_accepted(env=os.environ):
    """(accepted, why) for census rows that grew above the base. Only a pull_request run in GitHub Actions can accept,
    and only while the PR carries the label GROWTH_LABEL: read live from the REST API (a re-run after labelling sees it;
    the hygiene workflow does not trigger on `labeled`), else from the event payload. A push run is not the gate (the
    PR run is, and main after an accepted merge must stay green): it warns. Outside Actions growth is red."""
    if env.get("GITHUB_ACTIONS") != "true":
        return False, "local run"
    if env.get("GITHUB_EVENT_NAME") != "pull_request":
        return True, f"{env.get('GITHUB_EVENT_NAME', 'non-PR')} run: the pull_request run is the gate"
    try:
        event = json.loads(Path(env["GITHUB_EVENT_PATH"]).read_text())
    except (KeyError, OSError, ValueError):
        return False, "no event payload"
    labels = {lb.get("name") for lb in event.get("pull_request", {}).get("labels", [])}
    number, repo_name = event.get("pull_request", {}).get("number"), env.get("GITHUB_REPOSITORY", "")
    try:
        import urllib.request
        req = urllib.request.Request(f"{env.get('GITHUB_API_URL', 'https://api.github.com')}/repos/{repo_name}/issues/"
                                     f"{number}/labels", headers={"Accept": "application/vnd.github+json"})
        token = (env.get("GITHUB_TOKEN") or "").strip()
        if token:
            req.add_header("Authorization", f"Bearer {token}")
        with urllib.request.urlopen(req, timeout=10) as r:
            labels = {lb.get("name") for lb in json.loads(r.read())}
    except Exception:   # the API is a refresh only; the payload labels stand when it fails
        pass
    return (GROWTH_LABEL in labels), (f"label {GROWTH_LABEL}" if GROWTH_LABEL in labels else f"no label {GROWTH_LABEL}")


def _counter(text, key="TABLE LINES LEFT:"):
    return next((ln.split(":", 1)[1].strip() for ln in text.splitlines() if ln.startswith(key)), "?")


def group_of(reason):
    """The rule group a reason belongs to, shooter or target side: "weapon_rule:AP" / "target_weapon_rule:AP" -> "AP"."""
    reason = reason.removeprefix("target_")
    return reason.partition(":")[2] if ":" in reason else reason


def runtime_report(path):
    """The soak's census.json (tools/table_census_soak.sh): the share of AI volleys the table resolved, the top 15
    reasons and reason sets, and what allowing GROUPS would unlock. A volley is unlocked once every reason it has belongs
    to an allowed group (`no_handle` only follows from the others and is left out). Real volleys carry many groups, so
    "one group alone" is mostly 0; the last block allows the most common groups first and shows the cumulative share."""
    data = json.loads(path.read_text())
    legacy = data.get("legacy", {}).get("ai_volley", {})
    total = int(data.get("ai_volleys", legacy.get("_all", 0) + data.get("core_ai_runs", 0)))
    row = lambda n, label: f"  {100.0 * n / total if total else 0.0:5.1f} %  {n:6d}  {label}"
    best = lambda counts, k=15: sorted(counts.items(), key=lambda kv: (-kv[1], kv[0]))[:k]
    sets = {tuple(k.split("|")): n for k, n in data.get("legacy_sets", {}).get("ai_volley", {}).items()}
    need = {k: {group_of(r) for r in k if r != "no_handle"} for k in sets}   # reason set -> the groups it needs
    out = [f"RUNTIME AI VOLLEYS ON TABLE: {100.0 * legacy.get('_all', 0) / total if total else 0.0:.1f} %"]
    out += [row(n, r) for r, n in best({r: n for r, n in legacy.items() if r != "_all"})]
    if sets:
        alone, freq, widths = {}, {}, {}
        for k, n in sets.items():
            widths[len(need[k])] = widths.get(len(need[k]), 0) + n
            for g in need[k]:
                freq[g] = freq.get(g, 0) + n
                alone[g] = alone.get(g, 0) + (n if len(need[k]) == 1 else 0)
        order = [g for g, _ in best(freq, len(freq))]
        ones = [row(n, g) for g, n in best(alone) if n]
        out += ["UNLOCKED IF THIS GROUP ALONE WERE ALLOWED:"] + (ones or [f"  (none: no volley needs fewer than {min(widths)} groups)"])
        out += ["VOLLEYS BY NUMBER OF GROUPS THEY NEED:"] + [row(n, f"{w} group(s)") for w, n in sorted(widths.items())]
        out += ["MOST COMMON GROUPS ALLOWED FIRST (cumulative unlocked):"]
        for i in sorted({*range(1, 16), 20, 30, 40, 50} & set(range(1, len(order) + 1))):
            out.append(row(sum(n for k, n in sets.items() if need[k] <= set(order[:i])), f"+ {order[i - 1]} (group {i})"))
        out += ["TOP REASON SETS (no_handle left out):"]
        out += [row(n, " + ".join(r for r in k if r != "no_handle") or "(no_handle only)") for k, n in best(sets)]
    return "\n".join(out) + "\n" + shadow_report(data.get("shadow", [])) + deny_report(data.get("shadow", []))


def shadow_report(rows):
    """C-5: the shadow run's volleys (NML_CORE_SHADOW=1, `CoreShadow` records {equal, first_diff, labels, unported}):
    the equal share, mismatches by their first differing part, rule groups by lift (mismatch rate of the volleys that
    carry the group / of those that do not), DENY CANDIDATES (groups none of whose volleys match) and UNEXPLAINED
    (mismatching volleys that carry no group: a core difference no rule label accounts for). Empty without records."""
    if not rows:
        return ""
    n, bad = len(rows), [r for r in rows if not r.get("equal")]
    pct = lambda k, of: f"{100.0 * k / of if of else 0.0:5.1f} %"
    groups = lambda r: {group_of(x) for x in r.get("labels", []) if x != "no_handle"}
    out = [f"SHADOW: {n} volleys replayed in the core, {n - len(bad)} equal ({pct(n - len(bad), n).strip()})",
           "MISMATCHES BY FIRST DIFF:"]
    diffs = {}
    for r in bad:
        diffs[r.get("first_diff", "?")] = diffs.get(r.get("first_diff", "?"), 0) + 1
    out += [f"  {pct(k, n)}  {k:6d}  {d}" for d, k in sorted(diffs.items(), key=lambda kv: (-kv[1], kv[0]))]
    stats = {}
    for r in rows:
        for g in groups(r):
            s = stats.setdefault(g, [0, 0])
            s[0], s[1] = s[0] + 1, s[1] + (not r.get("equal"))
    total_bad = len(bad)

    def lift(g):
        with_n, with_bad = stats[g]
        rest_n, rest_bad = n - with_n, total_bad - with_bad
        rate_with, rate_rest = with_bad / with_n, (rest_bad / rest_n if rest_n else 0.0)
        return rate_with / rate_rest if rate_rest else float("inf") if rate_with else 0.0
    ranked = sorted(stats, key=lambda g: (-lift(g), -stats[g][1], g))
    out += ["RULE GROUPS BY LIFT (volleys, mismatching, mismatch rate, lift):"]
    out += [f"  {stats[g][0]:6d}  {stats[g][1]:6d}  {pct(stats[g][1], stats[g][0])}  {lift(g):6.2f}  {g}"
            for g in ranked[:20]]
    out += ["RULE GROUPS BY MISMATCHING VOLLEYS:"]
    out += [f"  {stats[g][1]:6d} of {stats[g][0]:6d}  {g}"
            for g in sorted(stats, key=lambda g: (-stats[g][1], g))[:15] if stats[g][1]]
    deny = sorted(g for g in stats if stats[g][0] == stats[g][1])
    out += ["DENY CANDIDATES (no volley with the group matches): " + (", ".join(deny) or "(none)")]
    loose = [r for r in bad if not groups(r)]
    out += [f"UNEXPLAINED (mismatching, no rule group): {len(loose)}"]
    out += [f"  {r.get('first_diff', '?')}  unported={','.join(r.get('unported', [])) or '-'}" for r in loose[:10]]
    return "\n".join(out) + "\n"


def deny_report(rows):
    """The deny mode's share of a soak census: `deny` holds the refusal labels of a volley ([] = taken) and `equal`
    says whether the core matched the table. Prints how many volleys were taken, the equal share among those, every
    unequal taken volley with its shooter, targets and first diff, and BLOCKERS: each refusal label (text after the
    first ':') with the number of volleys it blocks, most first. Empty for a census without `deny` fields."""
    if not any("deny" in r for r in rows):
        return ""
    taken = [r for r in rows if not r.get("deny")]
    equal = [r for r in taken if r.get("equal")]
    pct = lambda k, of: f"{100.0 * k / of if of else 0.0:5.1f} %".strip()
    out = [f"DENY MODE: taken {len(taken)} of {len(rows)} ({pct(len(taken), len(rows))}), "
           f"equal {len(equal)} among taken ({pct(len(equal), len(taken))})"]
    out += [f"  UNEQUAL {r.get('shooter', '?')} -> {', '.join(r.get('targets', []))}: {r.get('first_diff', '?')}"
            for r in taken if not r.get("equal")]
    blocked = {}
    for r in rows:
        for label in {group_of(x) for x in r.get("deny") or []}:
            blocked[label] = blocked.get(label, 0) + 1
    out += ["BLOCKERS (volleys, one per label):"]
    out += [f"  {n:6d}  {label}" for label, n in sorted(blocked.items(), key=lambda kv: (-kv[1], kv[0]))] or ["  (none)"]
    return "\n".join(out) + "\n"


def tool_gate(args, manifest, gate_tags):
    """The --gate-file mode: one `tool_callers <tag> <file> <sites>` line per tag and file, the functions behind every
    non-zero count as ::error lines. 0 = no site, 1 = a site left, 2 = a missing file (unless --allow-missing)."""
    missing = [f for f in args.gate_file if not (args.root / f).is_file()]
    if missing and not args.allow_missing:
        print(f"::error::--gate-file {', '.join(missing)}: no such file (--allow-missing counts a retired tool as 0)", file=sys.stderr)
        return 2
    planner_tags(args.root, manifest)   # a tagged function that is gone from its file raises here: the count would be blind
    present = [f for f in args.gate_file if f not in missing]
    rows, hits = tool_callers(args.root, manifest, present)
    left = 0
    for rel in args.gate_file:
        for tag in gate_tags:
            sites = rows.get(rel, {}).get(tag, [0, 0])[1]
            left += sites
            print(f"tool_callers {tag} {rel} {sites}")
            for hit in hits.get(rel, {}).get(tag, []):
                print(f"::error::tool caller of {tag}: {rel} calls {hit}")
        if rel in missing:
            print(f"::notice::{rel} is missing (allowed): counted as 0 sites")
    return int(left > 0)


def manifest_text(manifest):
    """The manifest as --write writes it: two-space JSON with one list entry per line and a final newline, key order and
    list order as loaded (nothing is sorted). The manifest is a data list for the size hook: an entry added or removed
    is one diff line, not a rewrite of a whole one-line array."""
    return json.dumps(manifest, indent=2, ensure_ascii=False) + "\n"


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[1])
    ap.add_argument("--manifest", type=Path)
    ap.add_argument("--txt", type=Path, help="a report file: --write writes it, --check compares with it (old ratchet)")
    ap.add_argument("--base", metavar="REF", help="--check: the commit whose report is the base (default: see --check)")
    mode = ap.add_mutually_exclusive_group()
    mode.add_argument("--write", action="store_true")
    mode.add_argument("--check", action="store_true")
    ap.add_argument("--runtime", type=Path, help="soak census.json: append the runtime table share to the printed report")
    ap.add_argument("--gate-tag", metavar="TAG", help="exit 1 while a test still calls a function of that planner tag "
                    "(with --gate-file: a comma list of tags judged against the tool files)")
    ap.add_argument("--gate-file", metavar="PATH", action="append", default=[],
                    help="a tool script (repeatable): exit 1 while it calls a function of a --gate-tag tag; prints "
                    "`tool_callers <tag> <file> <sites>`; exit 2 when PATH is missing unless --allow-missing")
    ap.add_argument("--allow-missing", action="store_true", help="a --gate-file that does not exist counts 0 sites (a retired tool)")
    args = ap.parse_args(argv)
    if args.gate_file and not args.gate_tag:
        ap.error("--gate-file needs --gate-tag (the tag or comma list of tags to count)")
    if args.allow_missing and not args.gate_file:
        ap.error("--allow-missing only applies to --gate-file")
    if args.gate_file and (args.write or args.check or args.runtime):
        ap.error("--gate-file only judges the tool files (it prints no report and writes nothing)")
    if args.runtime and (args.write or args.check):
        ap.error("--runtime only extends the printed report (it is not deterministic, never committed)")
    if args.gate_tag and args.write:
        ap.error("--gate-tag only judges the printed report (nothing is written)")
    if args.base and (args.txt or not args.check):
        ap.error("--base only applies to --check without --txt")
    txt_path = args.txt
    manifest_path = args.manifest or args.root / "tools/table_census.json"
    manifest = json.loads(manifest_path.read_text())
    vocab = set(manifest.get("tag_vocabulary", "").split())
    gate_tags = [t for t in args.gate_tag.split(",") if t] if args.gate_file else [args.gate_tag] if args.gate_tag else []
    for t in gate_tags:
        if t not in vocab:
            ap.error(f"--gate-tag {t}: unknown planner tag (tag_vocabulary)")
    if args.gate_file:
        return tool_gate(args, manifest, gate_tags)
    sites, sources = [], load_sources(args.root)
    rows, bad = census(args.root, manifest, sites, sources)
    ai_rows, ai_bad = ai_layer(args.root, manifest, sources) if "ai_layer" in manifest else (None, [])
    adapter_rows, sweep_bad = sweeps(args.root, manifest, sources)
    fact_rows, fact_bad = rule_facts(manifest, sources) if "rule_facts" in manifest else (None, [])
    owners, unowned = owner_rows(sites, manifest)
    tags, untagged = planner_tags(args.root, manifest)
    callers, hits = test_callers(args.root, manifest)
    gate = hits.get(args.gate_tag, []) if args.gate_tag else []
    for ident in gate:
        print(f"::error::test caller of {args.gate_tag}: {ident}")
    files = [f for sw in manifest.get("sweeps", {}).values() for f in sw.get("adapter_files", [])]
    coverage = census(args.root, {"groups": {"adapter_file": files}}, sources=sources)[0] if files and not sweep_bad else []
    text = render(rows, tags, callers, owners, manifest["groups"], ai_rows, adapter_rows, coverage, fact_rows)
    for problem in untagged + ai_bad + sweep_bad + fact_bad:
        print(f"::error::{problem}")
    for callee, caller in unowned:
        print(f"::error::call site of {callee} in {caller} has no owner row (add the function to owners.functions of tools/table_census.json)")
    if (untagged or unowned or ai_bad or sweep_bad or fact_bad) and (args.write or args.check):
        return 1
    want = prod_only(text)
    if args.write:
        manifest_path.write_text(manifest_text(json.loads(manifest_path.read_text())))   # as read, not as the run left it
        if txt_path:
            txt_path.write_text(want)
    elif args.check:
        if txt_path:
            old, label = (txt_path.read_text() if txt_path.exists() else ""), "committed"
        else:
            base = args.base or default_base(args.root)
            old, label = base_report(args.root, base), f"base {base[:9]}"
            print(f"TABLE LINES LEFT: {_counter(old)} ({label}) -> {_counter(want)} (this tree)")
            if fact_rows is not None:
                key = "RULE FACT LINES LEFT:"
                print(f"{key} {_counter(old, key)} ({label}) -> {_counter(want, key)} (this tree)")
        grown, missing, can_shrink = ratchet_check(args.root, old, want)
        growth_red = bool(grown)
        if grown and txt_path:
            print(f"::error::table census counter is stale - run: python3 tools/table_census.py --write --txt {txt_path}")
        elif grown:
            accepted, why = growth_accepted()
            growth_red = not accepted
            print(f"::warning::table census grew above the base ({why}): rows below" if accepted else
                  f"::error::table census grew above the base ({why}): rows below. A counted addition needs the PR label "
                  f"{GROWTH_LABEL} and a reviewer approval line that names the growth; re-run the job after labelling")
            sys.stdout.writelines(difflib.unified_diff(prod_only(old).splitlines(1), want.splitlines(1),
                                                       label, "current"))
        for ident in missing:
            print(f"::error::census function {ident} is missing from tools/table_census.json (still exists in code)")
        if can_shrink and txt_path:
            print(f"::notice::census can shrink: run --write --txt {txt_path}")
        for callee, caller in bad:
            print(f"::error::new caller of {callee}: {caller} (not in allowed_callers of tools/table_census.json)")
        return int(growth_red or bool(missing) or bool(bad) or bool(gate))
    else:
        sys.stdout.write(text + (runtime_report(args.runtime) if args.runtime else ""))
    return int(bool(gate))


if __name__ == "__main__":
    sys.exit(main())
