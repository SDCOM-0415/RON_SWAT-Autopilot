"""v1.5.22: Independently implemented safe ideas from uploaded Mod packages.

Run real module factories under Lua 5.4 stubs. Does not execute third-party code.
"""
from pathlib import Path
import re
import unittest
from test_ai_behaviour_1516 import lua54_run

ROOT = Path(__file__).resolve().parents[1]


def lua_factory(path, body):
    source = (ROOT / path).read_text('utf-8')
    script = f'''local instance=assert(load({source!r}))()
local state=setmetatable({{SWAT_AUTOPILOT_153_ROLES={{}},SWAT_AUTOPILOT_1510_RECOVERY={{}}}}, {{__index=_G}})
''' + body
    lua54_run(script, execute=True)


class Ecosystem1522Tests(unittest.TestCase):
    def test_personnel_outparam_and_missing_not_zero(self):
        lua_factory('Scripts/modules/world_scanner.lua', r'''
local logs={}
state.valid=function(v) return type(v)=='table' and not v.invalid end
state.log=function(v) logs[#logs+1]=v end
state.SMART_DEBUG=true
state.SWAT_AUTOPILOT_SWEEP_CFG={personnel_diag_interval_s=45}
instance(state)
local fn=state.SWAT_AUTOPILOT_PERSONNEL_DIAG
local mgr={
    GetSuspectCount=function(self,a,b,c,d)
        a.OutReported=2;b.OutArrested=3;c.OutKilled=4;d.OutTotal=9
    end,
    GetCivilianCount=function(self,a,b,c,d,e)
        a.OutReported=1;b.OutInjured=0;c.OutKilled=0;d.OutArrested=2;e.OutTotal=3
    end
}
local keys={'OutReported','OutArrested','OutKilled','OutTotal'}
local v=fn.read(mgr,'GetSuspectCount',keys)
assert(v.OutReported==2 and v.OutArrested==3 and v.OutTotal==9)
assert(fn.read({},'GetSuspectCount',keys)==nil, 'missing function is NOT zero')
mgr.GetSuspectCount=function(self,a) a.OutReported=0 end
assert(fn.read(mgr,'GetSuspectCount',keys)==nil,'partial out data is NOT zero')
mgr.GetSuspectCount=function(self,a,b,c,d)
    a.OutReported=2;b.OutArrested=3;c.OutKilled=4;d.OutTotal=9
end
local ctx={scoring=mgr}
fn.poll(ctx,5)
assert(#logs==1 and logs[1]:find('suspects reported=2',1,true))
assert(logs[1]:find('civilians reported=1',1,true))
fn.poll(ctx,6)
assert(#logs==1,'counts throttled')
ctx.scoring={};fn.poll(ctx,55)
assert(#logs==2 and logs[2]:find('reported=?',1,true),'nil not mistaken for zero')
''')

    def test_preexisting_activity_not_falsely_attributed_to_new_order(self):
        lua_factory('Scripts/modules/task_runner.lua', r'''
local logs={}
state.smartlog=function(v) logs[#logs+1]=v end
state.valid=function(o) return type(o)=='table' and not o.invalid end
state.object_id=function(o) return o and o.id end
state.loc=function(o) return o and o.pos end
state.dist=function(a,b) return math.abs(a.X-b.X) end
state.name=function(o) return o.name end
state.split_roles=function() return false end
state.SWAT_AUTOPILOT_SWEEP_CFG={stage_member_move_eps=75,native_inflight_grace_s=18}
instance(state)
local old={id='old-moving',name='MoveToActivity',IsActivityComplete=function() return false end}
local sw={pawn={id='swat-1',pos={X=100}},ctl={CurrentActivity=old}}
local ctx={swats={sw},smart_task=nil}
local cmd=state.SWAT_AUTOPILOT_1516_COMMAND
local prior=cmd.baseline(ctx,'red')
assert(prior['swat-1']=='old-moving')
local task={role='red',label='Door A'}
ctx.smart_task=task
cmd.begin(ctx,task,'APPROACH',12,prior)
cmd.poll(ctx,task,'red',13)
assert(not task.command_activity_seen,'old MoveTo must not prove new request')
assert(not cmd.inflight(task,13),'must not extend waiting based on old MoveTo')
sw.ctl.CurrentActivity={id='new-moving',name='MoveToActivity',IsActivityComplete=function() return false end}
cmd.poll(ctx,task,'red',14)
assert(task.command_activity_seen,'fresh activity observed')
assert(cmd.inflight(task,14),'new relevant activity can earn bounded wait')
assert(not cmd.inflight(task,31),'18s max on first request')
''')

    def test_author_and_installation_rebranding(self):
        config=(ROOT/'Scripts/modules/config.lua').read_text('utf-8')
        self.assertIn('MOD_AUTHOR = "SDCOM"',config)
        self.assertIn('original SWAT Autopilot by CostMillion',config)
        self.assertIn('1.5.22-ecosystem-reviewed',config)
        from tools.package_vortex import PREFIX
        self.assertEqual(PREFIX,'ue4ss/Mods/SDCOM - SWAT Autopilot')

    def test_no_new_native_hooks_or_unsafe_asset_rebundling(self):
        source='\n'.join(p.read_text('utf-8') for p in (ROOT/'Scripts/modules').glob('*.lua'))
        self.assertIn('[COMPAT][SWAT_UNLEASHED]',source)
        self.assertIn('[OBJECTIVE][PERSONNEL]',source)
        self.assertIn('command_baseline=baseline',source)
        self.assertIn('task.command_baseline[id]==activity_id',source)
        self.assertNotIn('SWATUnleashedOrderV1(',source)
        self.assertIn('SWAT_AUTOPILOT_DT_NATIVE_DAMAGE_HOOKS = false',source)


if __name__=='__main__':
    unittest.main()
