"""v1.5.17 objective, BLUE handoff and no-unsafe-sidestep regression tests.

Runs real production Lua function bodies against mocked game state with
liblua5.4; no UE4SS native calls or third-party assets.
"""
from modular_source import source_text

from pathlib import Path
import unittest
from test_ai_behaviour_1516 import lua54_run, extract

ROOT = Path(__file__).resolve().parents[1]
MAIN = ROOT / 'Scripts' / 'main.lua'


class ObjectiveCoordination1517Tests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.source = source_text()

    def test_dynamic_objective_handoff_and_crowding_scenarios(self):
        src = self.source
        objectives = extract(src, 'SWAT_AUTOPILOT_1517_OBJECTIVES={}', '\nfunction score_snapshot(ctx)')
        coordination = extract(src, 'SWAT_AUTOPILOT_1517_COORDINATION={}', '\n-- SDK-backed safe door eligibility.')
        lua = r'''
local checks=0
local function check(x,why) checks=checks+1;assert(x,why) end
local SWAT_AUTOPILOT_SWEEP_CFG={mission_finish_confirm_s=8,blue_handoff_s=15,crowding_near_s=6,
    crowding_member_gap=130,stage_ready_radius=950}
local MODE_DEFAULT,mode=1,1
local SMART_FLOOR_HEIGHT,GUARD_TASK_RADIUS,GUARD_REJOIN_RADIUS=230,780,700
local function dist(a,b)
    local x,y,z=a.X-b.X,a.Y-b.Y,a.Z-b.Z
    return math.sqrt(x*x+y*y+z*z)
end
local function valid(o) return o~=nil end
local function split_roles() return true end
local function role_blocked(ctx,r) return ctx.manual_locks and ctx.manual_locks[r] end
local function loc(o) return o and o.pos end
SWAT_AUTOPILOT_153_ROLES={team_members=function(ctx,role) return ctx.blue_members or {} end}
SWAT_AUTOPILOT_1512_NAV={role_tactical_busy=function(ctx,role) return ctx.tactical end}
-- INJECT --
local mgr={GetObjectiveCompletionStatus=function(self,a,b,c)
    a.ObjectivesComplete=4;b.ObjectivesFailed=0;c.TotalObjectives=4
end}
local oc,of,ot=SWAT_AUTOPILOT_1517_OBJECTIVES.snapshot(mgr)
check(oc==4 and of==0 and ot==4,'objective out params')
local ctx={smart_people={},smart_evidence={}}
check(not SWAT_AUTOPILOT_1517_OBJECTIVES.confirmed(ctx,{oc=4,of=0,ot=4},100),'first snapshot must not stop')
check(not SWAT_AUTOPILOT_1517_OBJECTIVES.confirmed(ctx,{oc=4,of=0,ot=4},107.9),'time gate')
check(SWAT_AUTOPILOT_1517_OBJECTIVES.confirmed(ctx,{oc=4,of=0,ot=4},108),'stable objectives')
check(not SWAT_AUTOPILOT_1517_OBJECTIVES.confirmed(ctx,{rc=24,rt=24,ec=31,et=31},110),'scores alone must never halt')
check(not SWAT_AUTOPILOT_1517_OBJECTIVES.confirmed(ctx,{oc=4,of=0,ot=4},111),'reset after unknown')
check(not SWAT_AUTOPILOT_1517_OBJECTIVES.confirmed(ctx,{oc=4,of=1,ot=4},130),'failed objective')
check(not SWAT_AUTOPILOT_1517_OBJECTIVES.confirmed(ctx,{oc=0,of=0,ot=0},131),'zero objective total')
check(not SWAT_AUTOPILOT_1517_OBJECTIVES.confirmed(ctx,{oc=3,of=0,ot=4},132),'active objective')
ctx.smart_people={{id='person'}}
check(not SWAT_AUTOPILOT_1517_OBJECTIVES.confirmed(ctx,{oc=4,of=0,ot=4},140),'pending safe report blocks stop')
ctx.smart_people={};ctx.smart_evidence={{id='weapon'}}
check(not SWAT_AUTOPILOT_1517_OBJECTIVES.confirmed(ctx,{oc=4,of=0,ot=4},160),'pending safe evidence blocks stop')
local bad={GetObjectiveCompletionStatus=function() error('unsupported native signature') end}
check(SWAT_AUTOPILOT_1517_OBJECTIVES.snapshot(bad)==nil,'invalid reflected call must fail closed')
local bad2={GetObjectiveCompletionStatus=function(self,a,b,c) a.ObjectivesComplete=0;c.TotalObjectives=0 end}
check(SWAT_AUTOPILOT_1517_OBJECTIVES.snapshot(bad2)==nil,'missing fields must fail closed')
local bad3={GetObjectiveCompletionStatus=function(self,a,b,c) a.ObjectivesComplete=6;b.ObjectivesFailed=0;c.TotalObjectives=4 end}
check(SWAT_AUTOPILOT_1517_OBJECTIVES.snapshot(bad3)==nil,'inconsistent count must fail closed')
local p=function(x,y) return {pos={X=x,Y=y,Z=0}} end
local item={id='evidence1',pos={X=300,Y=0,Z=0}}
ctx={pc={Pawn=p(0,0)},blue_members={{pawn=p(100,0)}},manual_locks={}}
check(SWAT_AUTOPILOT_1517_COORDINATION.defer_to_blue(ctx,item,5),'handoff starts')
check(SWAT_AUTOPILOT_1517_COORDINATION.defer_to_blue(ctx,item,19.9),'handoff bounded but still active')
check(not SWAT_AUTOPILOT_1517_COORDINATION.defer_to_blue(ctx,item,20),'handoff lease expires')
check(not SWAT_AUTOPILOT_1517_COORDINATION.defer_to_blue(ctx,{id='remote',pos={X=3000,Y=0,Z=0}},9),'remote actor must be RED eligible')
ctx.manual_locks.blue=true
check(not SWAT_AUTOPILOT_1517_COORDINATION.defer_to_blue(ctx,{id='new',pos=item.pos},9),'manual BLUE lock')
ctx.manual_locks.blue=nil;ctx.blue_manual={}
check(not SWAT_AUTOPILOT_1517_COORDINATION.defer_to_blue(ctx,{id='new',pos=item.pos},9),'BLUE manual order')
ctx.blue_manual=nil;ctx.guard_task={}
check(not SWAT_AUTOPILOT_1517_COORDINATION.defer_to_blue(ctx,{id='new',pos=item.pos},9),'BLUE already handling a task')
ctx.guard_task=nil;ctx.blue_members={}
check(not SWAT_AUTOPILOT_1517_COORDINATION.defer_to_blue(ctx,{id='new',pos=item.pos},9),'missing BLUE members')
ctx.blue_members={{pawn=p(100,0)}};mode=2
check(not SWAT_AUTOPILOT_1517_COORDINATION.defer_to_blue(ctx,{id='new',pos=item.pos},9),'no default-mode handoff in mode 2')
mode=1
local task={pos={X=0,Y=0,Z=0},stage_member_samples={{motion_t=0},{motion_t=0}}}
ctx.blue_members={{pawn=p(1400,0)},{pawn=p(1480,0)}}
check(SWAT_AUTOPILOT_1517_COORDINATION.crowding(ctx,'red',task,13),'stationary close pair')
ctx.tactical=true
check(not SWAT_AUTOPILOT_1517_COORDINATION.crowding(ctx,'red',task,13),'do not label tactical pair as collision')
ctx.tactical=nil;task.stage_member_samples[2].motion_t=12
check(not SWAT_AUTOPILOT_1517_COORDINATION.crowding(ctx,'red',task,13),'one moving officer')
task.stage_member_samples[2].motion_t=0;ctx.blue_members[2]= {pawn=p(1700,0)}
check(not SWAT_AUTOPILOT_1517_COORDINATION.crowding(ctx,'red',task,13),'far apart pair')
ctx.blue_members[2]={pawn=p(1450,0)};ctx.blue_members[1]={pawn=p(200,0)}
check(not SWAT_AUTOPILOT_1517_COORDINATION.crowding(ctx,'red',task,13),'ready member invalidates crowding')
print('v1.5.17 dynamic scenarios passed',checks)
'''
        lua = lua.replace('-- INJECT --', objectives + '\n' + coordination)
        lua54_run(lua,execute=True)

    def test_objective_stop_only_from_actual_game_objective_state(self):
        self.assertIn('GetObjectiveCompletionStatus',self.source)
        self.assertIn('SWAT_AUTOPILOT_1517_OBJECTIVES.confirmed(ctx,score,t)',self.source)
        self.assertNotIn('score.rc==score.rt and score.ec==score.et',self.source)
        self.assertIn("ctx.smart_task and ctx.smart_task.kind=='door'",self.source)
        self.assertIn('all native mission objectives complete',self.source)

    def test_crowding_never_invents_unverified_navigation_coordinates(self):
        code=extract(self.source,'SWAT_AUTOPILOT_1517_COORDINATION={}', '\n-- SDK-backed safe door eligibility.')
        self.assertNotIn('GiveMoveCommand',code)
        self.assertNotIn('ProjectPointToNavigation',code)
        self.assertNotIn('SetActorLocation',code)
        self.assertIn('CROWDING_POSSIBLE',self.source)
        self.assertIn('crowding_retry_s=26',self.source)
        self.assertIn("category=='CROWDING_POSSIBLE'",self.source)

    def test_blue_preference_is_bounded_and_off_by_default_in_other_modes(self):
        self.assertIn('mode==MODE_DEFAULT',self.source)
        self.assertIn('blue_handoff_s=15',self.source)
        self.assertIn('target=closest_target(ctx,origin,ctx.smart_people,t,"guard_task",skip_blue)',self.source)
        self.assertIn('target=closest_target(ctx,origin,ctx.smart_evidence,t,"guard_task",skip_blue)',self.source)

    def test_no_third_party_team_mutations(self):
        self.assertNotIn(':Server_SetTeamType(',self.source)
        self.assertNotIn('ctx.scoring:SetScore(',self.source)
        self.assertIn('SWAT_AUTOPILOT_DT_NATIVE_DAMAGE_HOOKS = false',self.source)
        self.assertIn('within>=math.min(2,total)',self.source)

if __name__=='__main__':
    unittest.main()
