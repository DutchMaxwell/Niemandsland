#!/usr/bin/env python3
"""Refuse a rules PR that bumps the epoch without proving BOTH legs of its gate.

An epoch gate exists so that every already recorded game replays unchanged. A PR that bumps
`CURRENT_RULES_EPOCH` and tests only the NEW behaviour has proved half of that and asserted the
other half. Until 2026-09-14 the lead read every such PR by hand; this is that reading, mechanised.

Rules enforced, all derived from incidents in this repo:
  1. A bump must introduce a NEW frozen constant `EPOCH_<n>_<NAME> = <n>` matching the new epoch.
     (Without it, gates get written against the moving symbol -- see rule 2.)
  2. No NEW gate may read `rule_on(<x>, CURRENT_RULES_EPOCH)`. That symbol moves with the next
     bump, silently re-dating every gate written against it; it cost this repo an incident at
     epoch 4 and a repeat on 2026-09-13 (#921), and `acts.rs` has said so since #928.
  3. The diff must add at least one test that pins the OLD epoch (`<n-1>` or lower), so the
      pre-bump behaviour is asserted and not merely hoped for. Since #972 the pin must MOVE
      with a renumber: only the frozen constant or a test name carrying the epoch proves
      the leg; a bare literal (`rules_epoch: 12`, `epoch(49)`) still counts in the census
      but the #972 renumber left such pins silently running below the new gate.
   4. Same for the NEW leg: pin by constant or test name; a bare literal is refused alike.
   5. A diff that adds a NEW `EPOCH_<n>_<NAME>` constant WITHOUT bumping `CURRENT_RULES_EPOCH` is
      refused (reported as "rule 4") -- a rules fix landing below the live epoch gates nothing.
   6. `CURRENT_RULES_EPOCH` must move UP (reported as "rule 5") -- a stale rebase re-dates the gate.
   7. When the bump is to N, the GDScript recorder mirror `scripts/solo/act_recorder.gd` must set
      `static var rules_epoch: int = N` in the SAME diff (reported as "rule 6"), or the diff carries a
      literal `MIRROR HOLD:` reason (the #935 pattern). A core-only port that skips the mirror leaves
      table recordings stamping a stale epoch, which replays with every newer gate OFF (2026-09-14).


Usage: epoch_gate_check.py <diff-file> [--repo-root <path>]   (reads a unified diff plus acts.rs and src/pending/*.rs; exit 1 on refusal)
"""
from pathlib import Path
import re
import sys

CONST_RE = re.compile(r"^\+\s*pub const EPOCH_(\d+)_([A-Z0-9_]+)\s*:\s*u32\s*=\s*(\d+)\s*;")
CURRENT_RE = re.compile(r"^\+\s*pub const CURRENT_RULES_EPOCH\s*:\s*u32\s*=\s*(\d+)\s*;")
CURRENT_OLD_RE = re.compile(r"^-\s*pub const CURRENT_RULES_EPOCH\s*:\s*u32\s*=\s*(\d+)\s*;")
LIVE_GATE_RE = re.compile(r"^\+(?![^\n]*//).*rule_on\s*\([^,]+,\s*CURRENT_RULES_EPOCH\s*\)")
MIRROR_RE = re.compile(r"^\+\s*static var rules_epoch\s*:\s*int\s*=\s*(\d+)")
MIRROR_HOLD_RE = re.compile(r"MIRROR HOLD:\s*\S")

FILE_CURRENT_RE = re.compile(r"^\s*pub const CURRENT_RULES_EPOCH\s*:\s*u32\s*=\s*(\d+)\s*;", re.M)
FILE_AOFR_START_RE = re.compile(r"^\s*pub const AOFR_EPOCH_BLOCK_START\s*:\s*u32\s*=\s*(\d+)\s*;", re.M)
FILE_PENDING_RE = re.compile(r"^\s*pub const (PENDING_EPOCH_[A-Z0-9_]+)\s*:\s*u32\s*=\s*(\d+)\s*;", re.M)
FILE_FROZEN_RE = re.compile(r"^\s*pub const (EPOCH_(\d+)_[A-Z0-9_]+)\s*:\s*u32\s*=\s*(\d+)\s*;", re.M)
RECORDER_RE = re.compile(r"^\s*static var rules_epoch\s*:\s*int\s*=\s*(\d+)", re.M)
AOFR_BLOCK_END = 239
#: Every assigned Regiments epoch number (200-222 and later additions). Update this
#: inventory with the Rust `regiments_epoch_block.rs` inventory when a new number lands.
AOFR_ASSIGNED_EPOCHS = tuple(range(200, 223))


def check_pending_registry(repo_root: Path):
    """Validate PENDING_EPOCH_* declarations across acts.rs and src/pending/*.rs."""
    acts_path = repo_root / "core/nml-core/src/acts.rs"
    if not acts_path.is_file():
        return []
    acts_text = acts_path.read_text(encoding="utf-8", errors="replace")
    cur_m = FILE_CURRENT_RE.search(acts_text)
    if not cur_m:
        return [f"pending registry: CURRENT_RULES_EPOCH not found in {acts_path}"]
    current_epoch = int(cur_m.group(1))
    aofr_m = FILE_AOFR_START_RE.search(acts_text)
    aofr_start = int(aofr_m.group(1)) if aofr_m else 200
    fails = []
    sources = [("core/nml-core/src/acts.rs", acts_text)]
    pdir = repo_root / "core/nml-core/src/pending"
    if pdir.is_dir():
        sources += [(f"core/nml-core/src/pending/{p.name}", p.read_text(encoding="utf-8", errors="replace"))
                    for p in sorted(pdir.glob("*.rs"), key=lambda x: x.name)]
    by_num, by_name = {}, {}
    for rel, text in sources:
        for m in FILE_PENDING_RE.finditer(text):
            name, num = m.group(1), int(m.group(2))
            if num <= current_epoch:
                fails.append(f"pending registry: {name} = {num} ({rel}) must be above CURRENT_RULES_EPOCH ({current_epoch})")
            in_block, is_aofr = aofr_start <= num <= AOFR_BLOCK_END, name.startswith("PENDING_EPOCH_AOFR_")
            if in_block != is_aofr:
                fails.append(f"pending registry: {name} = {num} ({rel}) violates reserved AoF: Regiments block ({aofr_start}-{AOFR_BLOCK_END})")
            if is_aofr and num not in AOFR_ASSIGNED_EPOCHS:
                fails.append(f"pending registry: {name} = {num} ({rel}) is not in the assigned Regiments inventory")
            if num in by_num:
                fails.append(f"pending registry: duplicate pending epoch number {num}: {by_num[num][0]} ({by_num[num][1]}) and {name} ({rel})")
            else:
                by_num[num] = (name, rel)
            if name in by_name:
                fails.append(f"pending registry: duplicate pending epoch name {name}: {by_name[name][0]} ({by_name[name][1]}) and {num} ({rel})")
            else:
                by_name[name] = (num, rel)

    if current_epoch < aofr_start:
        if current_epoch >= 200:
            fails.append(f"pending registry: CURRENT_RULES_EPOCH ({current_epoch}) is not below 200 until release")
        return fails

    # Completed reservation (release has moved CURRENT_RULES_EPOCH past the block):
    # every assigned Regiments constant is frozen at its own number, no pending
    # Regiments entry remains, all other pending entries stay above current, and
    # the recorder mirror matches the live epoch.
    frozen_by_num = {}
    for rel, text in sources:
        for m in FILE_FROZEN_RE.finditer(text):
            name, num, value = m.group(1), int(m.group(2)), int(m.group(3))
            if aofr_start <= num <= AOFR_BLOCK_END:
                if num not in AOFR_ASSIGNED_EPOCHS:
                    fails.append(f"pending registry: {name} = {num} ({rel}) is not in the assigned Regiments inventory")
                if num in frozen_by_num:
                    fails.append(f"pending registry: duplicate frozen epoch number {num}: {frozen_by_num[num][0]} ({frozen_by_num[num][1]}) and {name} ({rel})")
                else:
                    frozen_by_num[num] = (name, value, rel)
            if value != num:
                fails.append(f"pending registry: {name} = {value} ({rel}) is not frozen at its number {num}")
    for n in AOFR_ASSIGNED_EPOCHS:
        if n not in frozen_by_num:
            fails.append(f"pending registry: missing assigned Regiments constant EPOCH_{n}_*")
        else:
            name, value, rel = frozen_by_num[n]
            if value != n:
                fails.append(f"pending registry: {name} = {value} ({rel}) is not frozen at its number {n}")
    for rel, text in sources:
        for m in FILE_PENDING_RE.finditer(text):
            name, num = m.group(1), int(m.group(2))
            if name.startswith("PENDING_EPOCH_AOFR_"):
                fails.append(f"pending registry: {name} = {num} ({rel}) remains after the completed reservation")
    recorder_path = repo_root / "scripts/solo/act_recorder.gd"
    if not recorder_path.is_file():
        fails.append("pending registry: scripts/solo/act_recorder.gd is missing")
    else:
        rec_m = RECORDER_RE.search(recorder_path.read_text(encoding="utf-8", errors="replace"))
        if not rec_m:
            fails.append("pending registry: scripts/solo/act_recorder.gd has no rules_epoch mirror")
        elif int(rec_m.group(1)) != current_epoch:
            fails.append(f"pending registry: recorder mirror rules_epoch {rec_m.group(1)} is stale, CURRENT_RULES_EPOCH is {current_epoch}")
    return fails


def literal_pins(added_lines, max_epoch):
    """Keep bare epoch numbers for diagnostics, never as proof on their own."""
    literal = {}
    for line in added_lines:
        low = line.lower()
        for m in re.finditer(r"rules_epoch\s*:\s*(\d+)", line):
            literal.setdefault(int(m.group(1)), line)
        # positional: a bare integer that could be an epoch, in a call, on a line that is
        # either in a test context or mentions epoch/build_for/stamp explicitly.
        if ("epoch" in low or "build_for" in low or "_of(" in low
                or "deploy_side" in low or "assert" in low or "let " in low):
            for m in re.finditer(r",\s*(\d+)\s*(?=[,)])", line):
                v = int(m.group(1))
                if 1 <= v <= max_epoch:
                    literal.setdefault(v, line)
            # the #972 shape `epoch(49)`: first argument, no comma in front of it.
            for m in re.finditer(r"\b[a-z0-9_]*epoch[a-z0-9_]*\s*\(\s*(\d+)\s*[,)]", low):
                v = int(m.group(1))
                if 1 <= v <= max_epoch:
                    literal.setdefault(v, line)
    return literal


def outcome_pins(lines):
    """Look for added Rust test assertions, not declarations, imports or stamp checks.

    Follow simple local bindings within one test. This checks diff evidence only;
    running the tests still establishes whether the outcomes actually differ.
    """
    pins = set()
    rust = False
    hunk = []
    for line in [*lines, "@@"]:
        if line.startswith(("diff --git ", "+++ ", "@@")):
            if hunk:
                pins.update(test_pins(hunk))
                hunk = []
            if line.startswith("+++ "):
                rust = line.endswith(".rs")
        elif rust and line.startswith(("+", " ")):
            hunk.append(line)
    return pins


def arguments(args, names, aliases):
    for arg in args.split(","):
        arg = arg.strip().split("::")[-1]
        epoch = re.fullmatch(r"EPOCH_(\d+)_[A-Z0-9_]+(\s*-\s*1)?", arg)
        if epoch:
            yield int(epoch[1]) - bool(epoch[2])
        elif arg.isdecimal() and int(arg) in names:
            yield int(arg)
        else:
            yield from aliases.get(arg, ())


def asserted_epochs(code, names, aliases, results):
    """A stamp is evidence only as a call argument. A result can be asserted directly."""
    for var in re.findall(r"\b\w+\b", code):
        yield from results.get(var, ())
    for call in re.finditer(r"\b(\w+)\s*\(([^()]*)\)", code):
        if call[1] != "rule_on":
            yield from arguments(call[2], names, aliases)


def test_pins(hunk):
    # Keep an addition marker so unchanged context alone never proves a leg.
    text = "\n".join(("\x01" if l[0] == "+" else "") + l[1:] for l in hunk)
    text = re.sub(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\])*"', ' ', text, flags=re.S)
    for match in re.finditer(r"#\[test\][\s\x01]*fn\s+(\w+)\s*\([^)]*\)\s*\{", text):
        names = {int(n) for n in re.findall(r"(?:epoch_?|(?:at|below|above|from)_)(\d+)", match[1])}
        depth = 1
        start = match.end()
        aliases, results = {}, {}
        for token in re.finditer(r"[{};]", text[start:]):
            depth += (token[0] == "{") - (token[0] == "}")
            if not depth or token[0] == ";":
                end = match.end() + token.start()
                first = start + len(text[start:end]) - len(text[start:end].lstrip())
                added = "\x01" in text[text.rfind("\n", 0, first) + 1:end]
                statement = text[start:end]
                start = match.end() + token.end()
                code = statement.replace("\x01", " ")
                binding = re.search(r"\blet\s+(?:mut\s+)?(\w+)\s*=\s*(.*)", code, re.S)
                assertion = re.search(r"\bassert(?:_eq|_ne)?!\s*\((.*)\)", code, re.S)
                loop = re.search(r"\bfor\s+(\w+)\s+in\s+\[([^\]]+)\]", code)
                if loop:
                    aliases[loop[1]] = set(arguments(loop[2], names, aliases))
                if binding:
                    results[binding[1]] = set(asserted_epochs(binding[2], names, aliases, results))
                    aliases[binding[1]] = set(arguments(binding[2], names, aliases))
                elif assertion and added:
                    yield from asserted_epochs(assertion[1], names, aliases, results)
                    for subject in re.findall(r"\bmatch\s+([^{]+)\{", code):
                        yield from asserted_epochs(subject, names, aliases, results)
                if not depth:
                    break


def main(path, repo_root=None):
    if repo_root is None:
        repo_root = Path(__file__).resolve().parent.parent
    else:
        repo_root = Path(repo_root)

    pending_fails = check_pending_registry(repo_root)

    lines = open(path, encoding="utf-8", errors="replace").read().splitlines()
    added = [l for l in lines if l.startswith("+") and not l.startswith("+++")]

    new_epoch = old_epoch = None
    for l in added:
        m = CURRENT_RE.match(l)
        if m:
            new_epoch = int(m.group(1))
    for l in lines:
        m = CURRENT_OLD_RE.match(l)
        if m:
            old_epoch = int(m.group(1))

    if new_epoch is None:
        fails = list(pending_fails)
        if any(CONST_RE.match(l) for l in added):
            fails.append(
                "rule 4: a new EPOCH_<n> constant was added without bumping "
                "CURRENT_RULES_EPOCH - a rules fix landing below the live epoch gates nothing"
            )
        if fails:
            print("epoch-gate: REFUSED")
            for f in fails:
                print(f"::error::epoch-gate: {f}")
            return 1
        print("epoch-gate: no CURRENT_RULES_EPOCH bump in this diff - nothing to check.")
        return 0
    print(f"epoch-gate: bump {old_epoch} -> {new_epoch}")

    fails = list(pending_fails)

    if old_epoch is not None and new_epoch <= old_epoch:
        fails.append(
            f"rule 5: CURRENT_RULES_EPOCH {new_epoch} is not above the previous {old_epoch} - "
            "renumber to the live epoch + 1 at rebase"
        )

    mirrored = [int(m.group(1)) for m in (MIRROR_RE.match(l) for l in added) if m]
    held = any(MIRROR_HOLD_RE.search(l) for l in added)
    if new_epoch not in mirrored and not held:
        fails.append(
            f"rule 6: core epoch {new_epoch} bumped but the recorder mirror (act_recorder.gd) "
            f"is not {new_epoch} and no 'MIRROR HOLD:' reason is in the diff"
        )

    consts = {int(m.group(1)): m.group(3) for m in (CONST_RE.match(l) for l in added) if m}
    if new_epoch not in consts:
        fails.append(
            f"rule 1: no new `pub const EPOCH_{new_epoch}_<NAME>: u32 = {new_epoch};` was added. "
            "A gate needs a FROZEN constant of its own; gating against the moving symbol re-dates "
            "itself on the next bump."
        )
    elif consts[new_epoch] != str(new_epoch):
        fails.append(f"rule 1: EPOCH_{new_epoch}_* is defined as {consts[new_epoch]}, not {new_epoch}.")

    live = [l for l in added if LIVE_GATE_RE.match(l)]
    if live:
        fails.append(
            "rule 2: %d new gate(s) read `rule_on(.., CURRENT_RULES_EPOCH)`. Use the frozen "
            "EPOCH_<n>_<NAME> instead. First: %s" % (len(live), live[0].strip()[:110])
        )

    literal = literal_pins(added, new_epoch)
    strong = outcome_pins(lines)
    # Rule 3 asks for the epoch IMMEDIATELY below the bump, not "any small number". The loose
    # reading let every test file pass on an unrelated literal; all five rules PRs of 2026-09-13/14
    # pin their exact predecessor, so the tight reading is both correct and achievable.
    # Since #972 the pin must also MOVE with a renumber: a bare literal counts in the
    # census but proves nothing; only the frozen constant or the test name pins a leg.
    old_leg = {old_epoch} & set(strong) if old_epoch is not None else set()
    old_leg_literal = {old_epoch} & set(literal) if old_epoch is not None else set()
    new_leg = {new_epoch} & strong
    new_leg_literal = {new_epoch} & set(literal)
    if not old_leg:
        if old_leg_literal:
            fails.append(
                f"rule 3: epoch {old_epoch} is pinned only by a bare literal "
                f"({literal[old_epoch].strip()[:110]}) -- a renumber silently leaves it below "
                f"the gate (#972), so pin it by its frozen constant (EPOCH_{old_epoch}_<NAME>) "
                "or name the test with the epoch."
            )
        else:
            fails.append(
                f"rule 3: no added test pins epoch {old_epoch}, the one immediately below the bump. "
                "The OLD leg is unproven, so nothing asserts that already recorded games still replay "
                "unchanged. Add a test that runs at {old} and asserts the PRE-bump outcome by value.".format(old=old_epoch)
            )
    if not new_leg:
        if new_leg_literal:
            fails.append(
                f"rule 4: epoch {min(new_leg_literal)} is pinned only by a bare literal "
                f"({literal[min(new_leg_literal)].strip()[:110]}) -- a renumber silently leaves "
                f"it below the gate (#972), so pin it by its frozen constant "
                f"(EPOCH_{new_epoch}_<NAME>) or name the test with the epoch."
            )
        else:
            fails.append(f"rule 4: add a test asserting the outcome at epoch {new_epoch} using its frozen constant or a named test.")

    if fails:
        print("epoch-gate: REFUSED")
        for f in fails:
            print(f"::error::epoch-gate: {f}")
        return 1
    print(f"epoch-gate: OK - old leg pinned at {sorted(old_leg)}, new leg at {sorted(new_leg)}")
    return 0


if __name__ == "__main__":
    args = sys.argv[1:]
    repo_root = None
    if "--repo-root" in args:
        idx = args.index("--repo-root")
        repo_root = args[idx + 1]
        args = args[:idx] + args[idx + 2:]
    sys.exit(main(args[0], repo_root=repo_root))
