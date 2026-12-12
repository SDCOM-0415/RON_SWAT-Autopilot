"""v1.5.18 region cleanup priority with source-extracted Lua runtime scenarios.

No game assets, no weapon or damage hooks, no direct arrests/score mutation.
"""
from pathlib import Path
import unittest
from test_ai_behaviour_1516 import extract, lua54_run

ROOT=Path(__file__).resolve().parents[1]
SOURCE=ROOT/'Scripts'/'main.lua'

class Aftermath1518Tests(unittest.TestCase):
    @classmethod
    def setUpClass(cls): cls.src=SOURCE.read_text('utf-8')

    def test_actual_scanner_and_local_picker(self):
        evidence_done=extract(self.src,'local function evidence_is_done(', '\nlocal function inserted(')
        scanner=extract(self.src,'local function inserted(', '\nlocal function glow_marked(')
        attempts=extract(self.src,'local function attempts_ok(', '\n-- v1.5.16: reasons')
        picker=extract(self.src,'SWAT_AUTOPILOT_1518_AFTERMATH={}', '\n-- v1.5.17: don\'t take a near-captain')
        harness=r'''
local checks=0
local function check(ok,msg) checks=checks+1;assert(ok,msg) end
local function pos(x,y,z) return {X=x,Y=y,Z=z or 0} end
local function dist(a,b) local x,y,z=a.X-b.X,a.Y-b.Y,a.Z-b.Z return math.sqrt(x*x+y*y+z*z) end
local function valid(v) return type(v)=='table' and not v.invalid end
local function loc(o) return o and o.pos end
local function name(o) return o and (o.label or o.id) or '<nil>' end
local function object_id(o) return o and o.id end
local function get_prop(o,k) return o and o[k] end
local function known_flag(o,names)
    if not o then return nil end
    local seen=false
    for _,k in ipairs(names) do
        if o[k]~=nil then
            if o[k]==true then return true end
            seen=true
        end
    end
    return seen and false or nil
end
local SMART_TARGET_SCAN_S,SMART_TASK_S,SMART_MAX_ATTEMPTS=12,24,3
local SMART_FLOOR_HEIGHT=230
local SWAT_AUTOPILOT_SWEEP_CFG={afterma th=1,retry_backoff_s=42,aftermath_radius=950,aftermath_origin_radius=1450,
    aftermath_hold_max_s=65,aftermath_log_s=18}
local logs={}
local function smartlog(s) logs[#logs+1]=s end
local GLOW_CLASSES,EVIDENCE_COMPONENT_CLASSES,EVIDENCE_ACTOR_CLASSES,PERSON_CLASSES={},{},{},{}
local glows,evidences,people={}, {}, {}
local function find_objects(classes,limit)
    if classes==GLOW_CLASSES then return glows end
    if classes==EVIDENCE_COMPONENT_CLASSES then return {} end
    if classes==EVIDENCE_ACTOR_CLASSES then return evidences end
    if classes==PERSON_CLASSES then return people end
    return {}
end
-- REPLACE --
local body={id='suspect_deceased',label='Suspect Dead',pos=pos(0,0),bIsDead=true,bIsReported=false,killer='any faction'}
local compliant={id='suspect_surrendered',label='Suspect Compliant',pos=pos(260,0),
    bIsDead=false,bIsSurrendered=true,bIsArrested=false,bIsReported=false}
local live={id='suspect_armed',label='Suspect Armed',pos=pos(2300,0),bIsDead=false,bIsSurrendered=false}
local e1={id='evidence_1',label='Weapon From Another Shooter',pos=pos(180,0),bIsCollected=false}
local e2={id='evidence_2',label='Weapon From NPC',pos=pos(330,0),bIsCollected=false}
local attached={id='evidence_attached',pos=pos(140,0),bIsCollected=false,GetAttachParentActor=function() return body end}
local refused={id='evidence_refused',pos=pos(140,0),bIsCollected=false,CanBeCollected=function() return false end}
evidences={{id=e1.id,short=e1.label,obj=e1},{id=e2.id,short=e2.label,obj=e2},
    {id=attached.id,short='Attached',obj=attached},{id=refused.id,short='Refused',obj=refused}}
people={{id=body.id,short=body.label,obj=body},{id=compliant.id,short=compliant.label,obj=compliant},
    {id=live.id,short=live.label,obj=live}}
local ctx={smart_attempts={}}
scan_world(ctx,12)
check(#ctx.smart_evidence==2,'all collectible dropped weapons regardless shooter')
check(#ctx.smart_people==1,'dead person needs report')
check(#ctx.smart_restrain==1,'surrendered alive person must be restrained')
check(ctx.smart_restrain[1].id~=ctx.smart_people[1].id,'separate task identities')
check(#ctx.smart_aftermath_anchors==1,'deceased suspect anchors safe pocket')
check(#ctx.smart_active_suspects==1,'distant armed suspect remains an observed threat')
local origin=pos(0,0)
local chosen,pending=SWAT_AUTOPILOT_1518_AFTERMATH.pick(ctx,origin,12,'guard_task')
check(chosen==ctx.smart_restrain[1],'restrain first, before reports and physical evidence')
check(pending==4,'entire local backlog recognized')
check(SWAT_AUTOPILOT_1518_AFTERMATH.hold(ctx,pending,20,'guard_task'),'pending keeps local cleanup priority')
check(not SWAT_AUTOPILOT_1518_AFTERMATH.hold(ctx,pending,80,'guard_task'),'bounded wait prevents deadlock')
check(not SWAT_AUTOPILOT_1518_AFTERMATH.hold(ctx,pending,20,'smart_task'),'different element gets own lease')
check(not SWAT_AUTOPILOT_1518_AFTERMATH.safe_pocket(ctx,pos(2500,0),chosen),'other distant region not safe')
check(not SWAT_AUTOPILOT_1518_AFTERMATH.safe_pocket(ctx,pos(0,0,600),chosen),'wrong floor is not same pocket')
live.pos=pos(120,0)
scan_world(ctx,25)
local unsafe,nunsafe=SWAT_AUTOPILOT_1518_AFTERMATH.pick(ctx,origin,25,'guard_task')
check(unsafe==nil and nunsafe==0,'nearby active suspect vetoes cleanup preference')
live.pos=pos(2300,0)
scan_world(ctx,38)
scan_world(ctx,38)
ctx.smart_attempts[ctx.smart_restrain[1].id]={n=1,t=38}
local blocked,still_pending=SWAT_AUTOPILOT_1518_AFTERMATH.pick(ctx,origin,39,'guard_task')
check(blocked==nil and still_pending==4,'cooling restraint blocks any premature evidence work')
ctx.smart_attempts={}
scan_world(ctx,51)
local chosen2,pending2=SWAT_AUTOPILOT_1518_AFTERMATH.pick(ctx,origin,51,'guard_task')
check(chosen2 and chosen2.kind=='restrain','both weapons still pending but cuff has priority')
check(pending2==4,'entire backlog stays queued')
local restrain_id=chosen2.id
compliant.bIsArrested=true
scan_world(ctx,64)
local chosen3=SWAT_AUTOPILOT_1518_AFTERMATH.pick(ctx,origin,64,'guard_task')
check(chosen3 and chosen3.kind=='report' and chosen3.id==body.id,'report dead subject before weapons')
check(restrain_id~=compliant.id,'restrain task id distinct from report')
body.bIsReported=true
scan_world(ctx,77)
local chosen4=SWAT_AUTOPILOT_1518_AFTERMATH.pick(ctx,origin,77,'guard_task')
check(chosen4 and chosen4.id==compliant.id,'restrained living subject still needs report')
compliant.bIsReported=true
scan_world(ctx,90)
local chosen5=SWAT_AUTOPILOT_1518_AFTERMATH.pick(ctx,origin,90,'guard_task')
check(chosen5 and chosen5.id==e1.id,'first collectible weapon after all known person tasks')
e1.bIsCollected=true
scan_world(ctx,103)
local chosen6=SWAT_AUTOPILOT_1518_AFTERMATH.pick(ctx,origin,103,'guard_task')
check(chosen6 and chosen6.id==e2.id,'second evidence remains required regardless of shooter')
e2.bIsCollected=true
scan_world(ctx,116)
local cleared,remaining=SWAT_AUTOPILOT_1518_AFTERMATH.pick(ctx,origin,116,'guard_task')
check(cleared==nil and remaining==0,'no pending after verified cuff, report and all evidence')
-- Test unknown killer; state-only logic must be invariant to attribution.
body.bIsReported=false;body.killer='player';scan_world(ctx,129)
local chosen7=SWAT_AUTOPILOT_1518_AFTERMATH.pick(ctx,origin,129,'guard_task')
check(chosen7 and chosen7.id==body.id,'killer identity has zero influence on reports')
ctx.smart_attempts[body.id]={n=1,t=129}
local unavailable,count=SWAT_AUTOPILOT_1518_AFTERMATH.pick(ctx,origin,130,'guard_task')
check(unavailable==nil and count==1,'report cooldown does not promote evidence')
check(not SWAT_AUTOPILOT_1518_AFTERMATH.hold(ctx,count,130,'smart_task'),'separate BLUE lease unaffected')
print('v1.5.18 live Lua aftermath checks passed',checks)
'''
        # keep the production snippet, don't use a copied implementation
        harness=harness.replace('afterma th=1,','')
        harness=harness.replace('-- REPLACE --',evidence_done+'\n'+scanner+'\n'+attempts+'\n'+picker)
        lua54_run(harness,execute=True)

    def test_cuff_before_report_but_never_cuff_confirmed_corpses(self):
        s=extract(self.src,'local function scan_world(ctx, t)', '\nlocal function glow_marked(')
        self.assertIn("if arrested~=true and dead~=true",s)
        self.assertIn("(surrendered==true or incapacitated==true)",s)
        self.assertIn("'restrain'",s)
        self.assertIn('if reported~=true and (dead==true or incapacitated==true or arrested==true)',s)

    def test_actor_evidence_independent_of_killer_and_global_score(self):
        s=extract(self.src,'local function scan_world(ctx, t)', '\nlocal function glow_marked(')
        self.assertNotIn('KilledBy',s)
        self.assertNotIn('DamageCauser',s)
        self.assertNotIn('score.',s)
        self.assertIn('collectible~=false',s)
        self.assertIn('not attached',s)

    def test_cleanup_does_not_bypass_game_safety_or_create_native_hooks(self):
        s=extract(self.src,'SWAT_AUTOPILOT_1518_AFTERMATH={}', "\n-- v1.5.17: don't take a near-captain")
        self.assertNotIn('RegisterHook(',s)
        self.assertNotIn('GiveMoveCommand',s)
        self.assertNotIn('SetTeam(',s)
        self.assertNotIn('SetScore(',s)
        self.assertIn('ctx.smart_active_suspects',s)
        self.assertIn('aftermath_hold_max_s',s)
        self.assertIn("for _,list in ipairs({ctx.smart_restrain or {},ctx.smart_people or {},ctx.smart_evidence or {}})",s)
        self.assertIn('if group_pending>0 and not high_priority_seen then',s)

    def test_native_processing_and_separate_actor_confirmation(self):
        self.assertIn('GiveSearchAndSecureCommand(team,item.pos,false)',self.src)
        self.assertIn("task.kind=='restrain' and known_flag",self.src)
        self.assertIn("ctx.smart_world_t=nil -- refresh to discover the newly reportable person",self.src)
        self.assertIn("if fully_done and not task.aftermath then",self.src)
        self.assertIn("or #(ctx.smart_restrain or {})>0",self.src)

if __name__=='__main__': unittest.main()
