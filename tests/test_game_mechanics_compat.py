"""Guard existing co-existence boundaries for Changes in Game Mechanics."""
from modular_source import source_text

from pathlib import Path
import unittest

LUA=(Path(__file__).resolve().parents[1]/'Scripts'/'main.lua')

class GameMechanicsCompatibilityTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls): cls.source=source_text()

    def test_safe_actor_tasks_not_gated_by_score(self):
        self.assertIn('target=closest_target(ctx,origin,ctx.smart_people,t,"guard_task",skip_blue)',self.source)
        self.assertIn('target=closest_target(ctx,origin,ctx.smart_evidence,t,"guard_task",skip_blue)',self.source)
        self.assertIn('if not item then item=safe_local(ctx.smart_people) end',self.source)
        self.assertIn('if not item then item=safe_local(ctx.smart_evidence) end',self.source)
        self.assertNotIn('if not target and score.ep~=0',self.source)

    def test_unidentified_objectives_do_not_trigger_unbounded_search(self):
        self.assertIn('score.ep and score.ep>0 or score.rp and score.rp>0',self.source)

    def test_team_and_scoring_are_read_only(self):
        for forbidden in (':Server_SetTeamType(',':SetTeam(','.KnownEnemies=', 'ctx.scoring:SetScore('):
            self.assertNotIn(forbidden,self.source)

    def test_damage_unsafe_hooks_still_disabled(self):
        self.assertIn('SWAT_AUTOPILOT_DT_NATIVE_DAMAGE_HOOKS = false',self.source)

    def test_score_divergence_logging_is_throttled(self):
        self.assertIn('[COMPAT][SCORE_ACTOR_DIVERGENCE]',self.source)
        self.assertIn('ctx.score_actor_divergence_log_t or -1e9)>=30',self.source)
