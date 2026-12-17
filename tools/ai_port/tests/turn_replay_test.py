"""Small controls for the offline comparison, without launching a game."""

from copy import deepcopy
import json
from pathlib import Path
import tempfile
import unittest

import turn_replay as replay


class ReplayTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.trace = self.root / "copy.jsonl"
        self.header = dict(kind="header", rule_text_ok=True, rule_text_source="snapshot")
        self.pick = dict(used=True, unit_key="a", runner_up={}, action=dict(unit="a", kind=1))
        self.turn = dict(kind="act", player=1, pick=self.pick, trace={"menus": {}})
        self.clock = dict(cut=False, completed=2, preselect_us=10)
        self.answer = dict(line=2, wall_us=20, answer=dict(**self.pick, deadline=self.clock))

    def test_planted_choice_in_copy(self):
        second = dict(self.turn, player=2)
        original = self.root / "original.jsonl"
        original.write_text("\n".join(map(json.dumps, [self.header, self.turn, second])))
        lines, turns = replay.read_turns(original)
        answers = [self.answer, dict(self.answer, line=3)]
        self.assertEqual(len(replay.check_core(turns, answers)), 2)
        lines[1]["pick"]["unit_key"] = "b"
        self.trace.write_text("\n".join(map(json.dumps, lines)))
        with self.assertRaisesRegex(ValueError, "core line 2.unit_key"):
            replay.check_core(replay.read_turns(self.trace)[1], answers)
        self.assertEqual(replay.read_turns(original)[1][0][1]["pick"], self.pick)

    def test_cut_and_missing_turn_fail(self):
        with self.assertRaisesRegex(ValueError, "core count"):
            replay.check_core([(2, self.turn)], [])
        self.clock["cut"] = True
        with self.assertRaisesRegex(ValueError, "incomplete search"):
            replay.check_core([(2, self.turn)], [self.answer])

    def test_unit_order_preserves_target_changes(self):
        left = ["1700000000.1_42", "1700000000.2_42"]
        right = ["1700000100.3_14", "1700000100.5_15"]
        before = replay.stable({left[0]: left[1]}, left)
        self.assertEqual(before, replay.stable({right[0]: right[1]}, right))
        self.assertNotEqual(before, replay.stable({right[0]: right[0]}, right))

    def test_only_destinations_use_single_precision(self):
        answer = deepcopy(self.answer)
        answer["answer"]["action"]["dest"] = [0.1, 0, 0]
        self.pick["action"]["dest"] = [0.10000000149011612, 0, 0]
        replay.check_core([(2, self.turn)], [answer])
        answer["answer"]["action"]["dest"][0] += 1e-7
        with self.assertRaisesRegex(ValueError, "dest"):
            replay.check_core([(2, self.turn)], [answer])

    def test_limit_counts_only_decisions_over_eight_seconds(self):
        stats = replay.samples([7_999_999, 8_000_000, 8_000_001])
        self.assertEqual(stats["over_8s"], 1)
        self.assertEqual(stats["median"], 8_000_000)
        self.assertEqual(stats["p95"], 8_000_001)
        with self.assertRaisesRegex(ValueError, "missing timing"):
            replay.samples([0])
