"""Protect Ready or Not's report-then-cuff flow for dead and downed actors."""
from modular_source import source_text

from pathlib import Path
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / 'Scripts' / 'main.lua'

class DownedRestraint1520Tests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.source = source_text()

    def test_scanned_dead_actor_is_reported_then_restrained(self):
        code = self.source.split('function scan_world(ctx, t)', 1)[1].split('\nfunction glow_marked(', 1)[0]
        self.assertIn('if reported~=true and safe_person then', code)
        self.assertIn('elseif reported==true and arrested~=true', code)
        self.assertIn('(dead==true or incapacitated==true or surrendered==true)', code)
        self.assertNotIn('arrested~=true and dead~=true', code)

    def test_dispatch_requires_report_not_living(self):
        code = self.source.split('function issue_task(ctx,item,t,score,team,slot_name)', 1)[1].split('\nSWAT_AUTOPILOT_153_ROLES.defer_task=', 1)[0]
        self.assertIn('known_flag(obj,{"bIsDead","bDead"})~=true', code)
        self.assertIn('known_flag(obj,{"bIsArrested","bArrested","bHandcuffed","bIsHandcuffed","bIsRestrained"})==true', code)
        self.assertIn('[AFTERMATH][REPORT_REQUIRED]', code)

    def test_death_during_restrain_does_not_abort(self):
        code = self.source.split('function task_handle_actor_progress(', 1)[1].split('\nfunction task_handle_door_crossing(', 1)[0]
        self.assertNotIn('if task.kind==\'restrain\' and known_flag(task.obj,{"bIsDead"', code)
        self.assertIn('[AFTERMATH][RESTRAIN_CONFIRMED]', code)

    def test_game_mechanics_protection(self):
        for forbidden in (':Server_SetTeamType(', ':SetTeam(', ':SetScore(', ':Kill(', 'SetActorLocation('):
            self.assertNotIn(forbidden, self.source)
        self.assertIn('SWAT_AUTOPILOT_DT_NATIVE_DAMAGE_HOOKS = false', self.source)
