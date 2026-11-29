"""Guard: a gdUnit suite's after-hook restores the rules epoch it FOUND, never a literal epoch.

`AiActRecorder.rules_epoch` is a static: a suite that "restores" it to a hard-coded epoch (`EPOCH_73_V36` was the current epoch
when four v36 suites were written) leaves every later suite in the same Godot process on that epoch - a test then passes or fails
by the order the shard runner happens to pick. Restore the value captured in before_test / before instead.

Run:  python3 -m pytest tools/test_epoch_restore_guard.py
"""
import glob
import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
AFTER = re.compile(r"func (after_test|after)\(\)[^\n]*\n((?:\t[^\n]*\n|\n)*)")
SET = re.compile(r"AiActRecorder\.rules_epoch\s*=\s*([A-Za-z_0-9.]+)")


def literal_restores(text: str) -> list:
    out = []
    for hook in AFTER.finditer(text):
        for value in SET.findall(hook.group(2)):
            if value[0].isdigit() or value.startswith("AiActRecorder."):
                out.append(value)
    return out


def test_no_after_hook_restores_a_literal_epoch():
    bad = []
    for path in sorted(glob.glob(os.path.join(ROOT, "test", "**", "*.gd"), recursive=True)):
        found = literal_restores(open(path, encoding="utf-8").read())
        if found:
            bad.append((os.path.relpath(path, ROOT), found))
    assert not bad, "after-hooks that restore a literal rules epoch (restore the captured value): %s" % bad


def test_the_guard_sees_a_literal_restore():
    text = "func after_test() -> void:\n\tAiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36\n"
    assert literal_restores(text) == ["AiActRecorder.EPOCH_73_V36"]
    assert literal_restores("func after_test() -> void:\n\tAiActRecorder.rules_epoch = _epoch0\n") == []
