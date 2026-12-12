"""Statically guard compatibility invariants for Changes in Game Mechanics.

Run at repository root: python -m unittest discover -s tests -p 'test_*.py'
No third-party GameMechanics assets or dependencies are included.
"""
from pathlib import Path
import re
import unittest

LUA = (Path(__file__).resolve().parents[1] / "Scripts" / "main.lua")

class GameMechanicsCompatibilityTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.source = LUA.read_text(encoding="utf-8")

    def test_physical_report_and_evidence_candidates_not_gated_by_scores(self):
        for fragment in (
            'target=closest_target(ctx,origin,ctx.smart_people,t,"guard_task")',
            'target=closest_target(ctx,origin,ctx.smart_evidence,t,"guard_task")',
            'target=closest_target(ctx,origin,ctx.smart_people,t)',
            'target=closest_target(ctx,origin,ctx.smart_evidence,t)',
            'local target=closest_target(ctx,origin,ctx.smart_people,t,"smart_task")',
            'target=closest_target(ctx,origin,ctx.smart_evidence,t,"smart_task")',
            'local item=safe_local(ctx.smart_people) or safe_local(ctx.smart_evidence)',
        ):
            self.assertIn(fragment, self.source)
        self.assertNotRegex(self.source, r"\(score\.(?:rp|ep)\s*~=\s*0\)\s*and\s*closest_target")
        self.assertNotRegex(self.source, r"if\s+not\s+target\s+and\s+score\.(?:rp|ep)\s*~=\s*0")

    def test_score_only_probe_still_requires_pending_score(self):
        self.assertIn("score.ep and score.ep>0 or score.rp and score.rp>0", self.source)

    def test_never_mutate_third_party_team_or_scoring(self):
        for pattern in (
            r":(?:Server_)?SetTeam(?:Type)?\s*\(",
            r"\.(?:SquadLeader|bSquadLeader|KnownEnemies|KnownFriendlies|KnownNeutrals)\s*=",
            r":(?:AddScore|SetScore)\s*\(",
        ):
            self.assertNotRegex(self.source, pattern)

    def test_native_damage_hooks_remain_disabled(self):
        self.assertRegex(self.source, r"SWAT_AUTOPILOT_DT_NATIVE_DAMAGE_HOOKS\s*=\s*false")

    def test_compat_diagnostic_throttled(self):
        self.assertIn("[COMPAT][SCORE_ACTOR_DIVERGENCE]", self.source)
        self.assertIn("ctx.score_actor_divergence_log_t or -1e9)>=30", self.source)

if __name__ == "__main__":
    unittest.main()
