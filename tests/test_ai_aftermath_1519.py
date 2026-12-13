"""Report must be confirmed before the Lua scheduler submits any restraint task.

Dynamic tests extract v1.5.19 production issue_task() and simulate game responses.
"""
from modular_source import source_text

from pathlib import Path
import unittest
from test_ai_behaviour_1516 import extract, lua54_run

LUA = (Path(__file__).resolve().parents[1] / 'Scripts/main.lua')

class ReportBeforeRestraint1519Tests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.src = source_text()

    def test_native_dispatch_preflight_dynamic(self):
        issue = extract(self.src, 'function issue_task(', '\nSWAT_AUTOPILOT_153_ROLES.defer_task=')
        harness = r'''
local checks=0
local function check(ok,msg) checks=checks+1;assert(ok,msg) end
local function pos(x) return {X=x,Y=0,Z=0} end
local function dist(a,b) return math.abs(a.X-b.X) end
local function valid(o) return type(o)=='table' and not o.invalid end
local function loc(o) return o and o.pos end
local function known_flag(o,fields)
    if not o then return nil end
    local seen=false
    for _,f in ipairs(fields) do
        if o[f]~=nil then
            if o[f]==true then return true end
            seen=true
        end
    end
    if seen then return false end
    return nil
end
local logs={}
local function smartlog(s) logs[#logs+1]=s end
local function team_sweep() return 1 end
local function command_origin(ctx,role) return pos(0) end
local function own_order(fn) local ok,err=pcall(fn);return ok,err end
local function record_attempt(ctx,item,t) ctx.attempts=(ctx.attempts or 0)+1 end
local SMART_RANGE,SMART_TASK_S=3000,24
local SWAT_AUTOPILOT_SWEEP_CFG={travel_max_s=160,travel_speed=260}
local SWAT_AUTOPILOT_1516_COMMAND={begin=function(ctx,task,phase,t) task.command_phase=phase end, baseline=function() return {} end}
local SWAT_AUTOPILOT_1514_ROUTING={mark_rearm=function() end}
local SWAT_AUTOPILOT_153_ROLES={door_stage_ready=function() return true,2,2,100 end,door_commandable=function() return true end}
local SWAT_AUTOPILOT_1511_FAST={observe_stage=function() end}
local function name(o) return o and o.label end
-- INJECT --
local submitted=0
local mgr={GiveSearchAndSecureCommand=function() submitted=submitted+1 end}
local ctx={mgr=mgr,smart_world_t=123}
local actor={id='surrendered',bIsReported=false,bIsDead=false,bIsSurrendered=true,bIsArrested=false}
local restraint={kind='restrain',id='surrendered:restrain',obj=actor,pos=pos(100),label='Surrendered suspect'}
local report={kind='report',id='surrendered',obj=actor,pos=pos(100),label='Surrendered suspect'}
local score={ec=0,rc=0,et=2,rt=2}
check(not issue_task(ctx,restraint,10,score,1,'smart_task'),'unreported may not trigger cuff command')
check(submitted==0 and ctx.attempts==nil,'no native order or attempt consumed for premature cuff')
check(ctx.smart_world_t==nil,'reject stale candidate and rescan immediately')
check(issue_task(ctx,report,11,score,1,'smart_task'),'native report-target search may be submitted before cuff')
check(submitted==1 and ctx.smart_task.kind=='report','report task accepted, without claiming it finished')
check(ctx.smart_resolved==nil,'native command success does not mark report complete')
ctx.smart_task=nil
actor.bIsReported=nil
check(not issue_task(ctx,restraint,12,score,1,'smart_task'),'unknown report state must fail closed')
check(submitted==1,'unknown report never sends cuff command')
actor.bIsReported=true;actor.bIsSurrendered=false
check(not issue_task(ctx,restraint,13,score,1,'smart_task'),'reported but noncompliant suspect never cuffed')
actor.bIsDead=true
check(issue_task(ctx,restraint,14,score,1,'smart_task'),
    'reported dead suspect must be eligible for native cuff action')
check(submitted==2 and ctx.smart_task.kind=='restrain',
    'native order submitted for reported corpse, no fake success flags')
ctx.smart_task=nil
actor.bIsArrested=true
check(not issue_task(ctx,restraint,15,score,1,'smart_task'),
    'already-cuffed dead suspect must not be ordered a second time')
check(submitted==2,'existing corpse cuffs cause no duplicate native order')
actor.bIsDead=false;actor.bIsArrested=false;actor.bIsSurrendered=true
check(issue_task(ctx,restraint,16,score,1,'smart_task'),
    'reported living compliant suspect also eligible for cuff task')
check(submitted==3 and ctx.smart_task.kind=='restrain',
    'ordinary compliant suspect cuff still works')
ctx.smart_task=nil
actor.bIsDead=true;actor.bIsReported=nil
check(not issue_task(ctx,restraint,17,score,1,'smart_task'),
    'unconfirmed report remains prohibited even on a corpse')
local found=false
for _,l in ipairs(logs) do if l:find('[AFTERMATH][REPORT_REQUIRED]',1,true) then found=true end end
check(found,'refusal emits explicit diagnostic')
print('v1.5.19 report-before-restraint dispatch checks passed',checks)
'''
        lua54_run(harness.replace('-- INJECT --',issue),execute=True)

    def test_all_team_fallback_order_report_before_restraint(self):
        src=self.src
        red=extract(src,'smart_dispatch=function(ctx,t,idle)', '\n-- ---------------------------------------------------------------- independent BLUE autonomous tasking')
        blue=extract(src,'function blue_auto_dispatch(', '\n-- Release BLUE\'s manual override')
        guard=extract(src,'function guard_dispatch(', '\nfunction guard_watch(')
        for label,block in [('RED',red),('BLUE',blue)]:
            self.assertLess(block.find('ctx.smart_people,t'),block.find('ctx.smart_restrain,t'),label)
        self.assertLess(guard.find('safe_local(ctx.smart_people)'),guard.find('safe_local(ctx.smart_restrain)'))

    def test_cuff_requires_report_both_at_scan_and_at_dispatch(self):
        src=self.src
        scan=extract(src, 'function scan_world(ctx, t)', '\nfunction glow_marked(')
        self.assertIn('if reported~=true and safe_person then',scan)
        self.assertIn('elseif reported==true and arrested~=true',scan)
        self.assertIn('(dead==true or incapacitated==true or surrendered==true)',scan)
        issue=extract(src,'function issue_task(', '\nSWAT_AUTOPILOT_153_ROLES.defer_task=')
        self.assertIn("if item.kind=='restrain' then",issue)
        self.assertIn('})~=true',issue)
        self.assertIn('[AFTERMATH][REPORT_REQUIRED]',issue)
        self.assertIn('if task.kind==\'restrain\' and known_flag(task.obj,',src)

    def test_no_mutation_of_game_mechanics_or_premature_actor_success(self):
        for forbidden in (':SetTeam(',':Server_SetTeamType(',':SetScore(',':Kill(', 'SetActorLocation('):
            self.assertNotIn(forbidden,self.src)
        self.assertIn('SWAT_AUTOPILOT_DT_NATIVE_DAMAGE_HOOKS = false',self.src)
        self.assertIn('if task.kind=="report" and known_flag(task.obj,',self.src)
        self.assertIn('if task.kind=="evidence" and valid(task.obj) and evidence_is_done',self.src)

if __name__=='__main__': unittest.main()
