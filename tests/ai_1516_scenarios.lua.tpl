-- Extracted-unit simulation; NO engine or UE4SS native calls.
local logs={} local calls={}
function smartlog(s) logs[#logs+1]=s end
function split_roles() return true end
function valid(o) return o~=nil end
function loc(o) return o and o.pos end
function name(o) return o and o.name or '' end
function dist(a,b) local x,y,z=a.X-b.X,a.Y-b.Y,a.Z-b.Z;return math.sqrt(x*x+y*y+z*z) end
function door_open(o) return o.is_open end
function glow_marked() return false end
function own_order(f) local ok,err=pcall(f);return ok,err end
function command_origin(ctx,role) return ctx.swats[1].pawn.pos end
local SWAT_AUTOPILOT_153_ROLES={}
function SWAT_AUTOPILOT_153_ROLES.team_members(ctx,role) return ctx.swats end
function SWAT_AUTOPILOT_153_ROLES.door_stage_ready(ctx,role,pos)
    local within,nearest=0,math.huge
    for _,sw in ipairs(ctx.swats) do
        local d=dist(sw.pawn.pos,pos)
        if d<=SWAT_AUTOPILOT_SWEEP_CFG.stage_ready_radius then within=within+1 end
        if d<nearest then nearest=d end
    end
    return within==2 and nearest<=SWAT_AUTOPILOT_SWEEP_CFG.stage_near_radius,2,within,nearest
end
function SWAT_AUTOPILOT_153_ROLES.door_commandable() return true end
function SWAT_AUTOPILOT_153_ROLES.defer_task(ctx,task,slot_name,t,reason)
    ctx.aborted=reason
    ctx[slot_name]=nil
    return false
end
local SWAT_AUTOPILOT_1510_RECOVERY={}
function SWAT_AUTOPILOT_1510_RECOVERY.door_succeeded(ctx,task) ctx.success=true end
function SWAT_AUTOPILOT_1510_RECOVERY.try_traverse() return false end
local BREACH={Move=1,Kick=2}
local SMART_TASK_S=24
local SMART_ARRIVAL_RANGE=600

SMART_FLOOR_HEIGHT=230
function object_id(obj) return tostring(obj) end

SWAT_AUTOPILOT_1517_COORDINATION={crowding=function() return false end}
-- REPLACE_WITH_PRODUCTION_LUA --
local function pawn(x,y,tactic)
    local a=tactic and {name='Combat',IsActivityComplete=function() return false end} or nil
    return {pawn={pos={X=x,Y=y,Z=0}},ctl={CurrentActivity=a}}
end
local function make_ctx(open)
    local ctx={swats={pawn(1400,0,true),pawn(1600,0,false)},smart_visited={}}
    ctx.mgr={
        GiveMoveCommand=function(self,team,pos) calls[#calls+1]={kind='move',pos=pos} end,
        GiveSearchAndSecureCommand=function(self,team,pos,flag) calls[#calls+1]={kind='secure',pos=pos} end,
        GiveBreachAndClearCommand=function(self,...) calls[#calls+1]={kind='breach'} end
    }
    local door={is_open=open,IsAnyInteractionPlaying=function() return false end,
        IsStackUpDisabled=function() return false end}
    ctx.smart_task={kind='door',step='approach',label='test-door',id='d1',obj=door,
        t=0,pos={X=0,Y=0,Z=0},far={X=-200,Y=0,Z=0},
        initial_dist=1600,team=1,timeout=60}
    SWAT_AUTOPILOT_1511_FAST.observe_stage(ctx,'red',ctx.smart_task,0)
    return ctx
end
local function count(kind)
    local n=0
    for _,c in ipairs(calls) do if c.kind==kind then n=n+1 end end
    return n
end
local function reset() logs={} calls={} end
local tests=0
local function check(x,msg) assert(x,msg);tests=tests+1 end
-- Tactical member + idle teammate: the 12-second FAST abort must not win.
reset()
local c=make_ctx(false)
check(current_task_result(c,12.1,{},'smart_task')==true,'premature tactical abort')
check(c.smart_task~=nil and not c.aborted,'tactical+idle released door')
check(count('move')==0,'tactical action was overwritten')
-- A tactical member cannot be interrupted by a movement retry, even at
-- 10 seconds before the stalled-member tactic window is classified.
reset()
c=make_ctx(false)
check(current_task_result(c,10.5,{},'smart_task')==true,'early tactical not preserved')
check(current_task_result(c,11.2,{},'smart_task')==true,'remote stall aborted tactical before 12s')
check(count('move')==0,'active native tactical path overwritten at 10s')
check(current_task_result(c,12.1,{},'smart_task')==true,'bounded tactical stage interrupted')
check(current_task_result(c,29.1,{},'smart_task')==true and not c.aborted,'active tactical lease ended before bound')
check(current_task_result(c,40.0,{},'smart_task')==false and c.aborted~=nil,'stuck tactical stage not bounded')
check(count('move')==0,'active combat received forced move command')
check(not c.smart_visited.d1,'failed door marked visited')
-- Even if both members are in staging radius, an active tactical order takes
-- precedence over the next complex native breach. No false room completion.
reset()
c=make_ctx(false)
c.swats[1].pawn.pos.X=350;c.swats[2].pawn.pos.X=450
check(current_task_result(c,6.5,{},'smart_task')==true and count('breach')==0,'combat overwritten by breach')
c.swats[1].ctl.CurrentActivity=nil
check(current_task_result(c,7.5,{},'smart_task')==true and count('breach')==1,'safe ready breach not issued')
-- A native stack activity at an otherwise ready door should NOT be mistaken
-- for active combat. Otherwise the new tactical guard blocks every breach.
reset()
c=make_ctx(false)
c.swats[1].pawn.pos.X=350;c.swats[2].pawn.pos.X=450
c.swats[1].ctl.CurrentActivity={name='StackUpActivity',IsActivityComplete=function() return false end}
check(current_task_result(c,6.5,{},'smart_task')==true and count('breach')==1,
    'native stack activity deadlocked ready breach')
-- Native door-interaction state must have a finite exit if it never ends.
reset()
c=make_ctx(false)
c.swats[1].pawn.pos.X=350;c.swats[2].pawn.pos.X=450
c.swats[1].ctl.CurrentActivity=nil
c.smart_task.obj.IsAnyInteractionPlaying=function() return true end
check(current_task_result(c,6.5,{},'smart_task')==true and count('breach')==0,
    'door interaction was overwritten immediately')
check(current_task_result(c,35.6,{},'smart_task')==false and c.aborted~=nil,
    'stuck door interaction blocked scheduler indefinitely')
check(count('breach')==0,'native breach sent to interacting door')


-- Two idle members: bounded retry at 10s, then abort rather than ping-pong.
reset()
c=make_ctx(false);c.swats[1].ctl.CurrentActivity=nil
check(current_task_result(c,10.5,{},'smart_task')==true and count('move')==1,'idle retry missing')
check(current_task_result(c,12.1,{},'smart_task')==true,'idle retry killed prematurely')
check(current_task_result(c,17.7,{},'smart_task')==false and c.aborted~=nil,'idle retry never exited')
check(count('move')==1,'multiple risky retries')
-- One member is already near: preserve approach and keep native two-member staging gate.
reset()
c=make_ctx(false);c.swats[1].ctl.CurrentActivity=nil;c.swats[1].pawn.pos.X=500
SWAT_AUTOPILOT_1511_FAST.observe_stage(c,'red',c.smart_task,0)
check(current_task_result(c,10.5,{},'smart_task')==true and count('move')==1,'partial staging retry missing')
check(count('breach')==0,'native breach sent before two members arrived')
c.swats[2].pawn.pos.X=600
check(current_task_result(c,12.5,{},'smart_task')==true and count('breach')==1,'two member breach never submitted')
-- A distant element which is actually moving should not be aborted at 12s.
reset()
c=make_ctx(false);c.swats[1].ctl.CurrentActivity=nil
for t=1.5,60,1.5 do
    c.swats[1].pawn.pos={X=c.swats[1].pawn.pos.X+85,Y=0,Z=0}
    c.swats[2].pawn.pos={X=c.swats[2].pawn.pos.X+90,Y=0,Z=0}
    check(current_task_result(c,t,{},'smart_task')==true,'moving element aborted at '..t)
end
check(count('breach')==0 and not c.aborted,'moving remote should remain in approach')
-- Moving far away from the destination for 60+ seconds is not usable
-- progress, even if each pawn shifts by more than the motion threshold.
check(current_task_result(c,63.0,{},'smart_task')==false and c.aborted~=nil,
    'unproductive moving path was allowed past target-gain window')
-- A long route with occasional genuine gains must not trip the no-gain
-- watchdog. Keep the element outside staging while improving closest range.
reset()
c=make_ctx(false);c.swats[1].ctl.CurrentActivity=nil
c.swats[1].pawn.pos={X=7000,Y=0,Z=0}
c.swats[2].pawn.pos={X=7200,Y=0,Z=0}
c.smart_task.initial_dist=7000
c.smart_task.stage_member_samples=nil
SWAT_AUTOPILOT_1511_FAST.observe_stage(c,'red',c.smart_task,0)
c.smart_task.last_member_motion_t=0
c.smart_task.last_target_progress_t=0
for t=1.5,63,1.5 do
    if t%12<1.5 then
        local a=c.swats[1].pawn.pos; local b=c.swats[2].pawn.pos
        c.swats[1].pawn.pos={X=a.X-180,Y=a.Y,Z=0}
        c.swats[2].pawn.pos={X=b.X-180,Y=b.Y,Z=0}
    else
        local a=c.swats[1].pawn.pos; local b=c.swats[2].pawn.pos
        c.swats[1].pawn.pos={X=a.X,Y=a.Y+80,Z=0}
        c.swats[2].pawn.pos={X=b.X,Y=b.Y+80,Z=0}
    end
    check(current_task_result(c,t,{},'smart_task')==true,'progressing long detour aborted at '..t)
end
check(c.aborted==nil,'improving long route erroneously discarded')

-- Traverse: 180-unit extension, 8-second alternate target, bounded failure.
reset()
c=make_ctx(true);c.smart_task.step='traverse';c.smart_task.traverse_started=0
c.swats[1].pawn.pos={X=-1400,Y=0,Z=0};c.swats[2].pawn.pos={X=-1600,Y=0,Z=0}
c.smart_task.far={X=200,Y=0,Z=0}
c.smart_task.traverse_target={X=380,Y=0,Z=0}
c.swats[1].ctl.CurrentActivity=nil
c.smart_task.last_motion_t=0;c.smart_task.timeout=18
SWAT_AUTOPILOT_1512_NAV.traverse_motion(c,'red',c.smart_task,0)
local d=SWAT_AUTOPILOT_1512_NAV.traverse_target(c.smart_task)
check(math.abs(d.X-380)<0.01,'traverse offset not 180')
check(current_task_result(c,8.2,{},'smart_task')==true and count('secure')==1,'no native fallback')
check(calls[#calls].pos==c.smart_task.far,'fallback reused unsafe extended target')
check(current_task_result(c,18.4,{},'smart_task')==false and c.aborted~=nil,'fallback stuck unbounded')
check(not c.smart_visited.d1,'failed open-door attempt marked visited')
-- Active tactical traverse holds temporarily but cannot hold beyond hard max.
reset()
c=make_ctx(true);c.smart_task.step='traverse';c.smart_task.traverse_started=0
c.swats[1].pawn.pos={X=-1400,Y=0,Z=0};c.swats[2].pawn.pos={X=-1600,Y=0,Z=0}
c.smart_task.far={X=200,Y=0,Z=0}
c.smart_task.last_motion_t=0;c.smart_task.timeout=18
SWAT_AUTOPILOT_1512_NAV.traverse_motion(c,'red',c.smart_task,0)
check(current_task_result(c,8.1,{},'smart_task')==true and count('secure')==0,'tactical crossing overwritten')
check(current_task_result(c,22.0,{},'smart_task')==true and count('secure')==0,'tactical grace prematurely ended')
check(current_task_result(c,24.0,{},'smart_task')==true and count('secure')==0,'tactical fallback should not overwrite combat')
check(current_task_result(c,31.0,{},'smart_task')==false,'traverse exceeded hard max')
check(count('secure')==0,'tactical active after 23s received a forced search')
-- Reconsider an open exhausted route only once, with actual displacement,
-- original quarantine already cleared, and an open door. No native command.
local id={id='door8',short='Door8'}
local exhausted={t=0,origin={X=0,Y=0,Z=0}}
local box={smart_open_exhausted={door8=exhausted}}
local r=SWAT_AUTOPILOT_1514_ROUTING.rearm_open
check(r(box,id,exhausted,{X=2200,Y=0,Z=0},100,true,true)==false,'rearm before cooldown')
check(r(box,id,exhausted,{X=500,Y=0,Z=0},170,true,true)==false,'rearm without relocation')
check(r(box,id,exhausted,{X=2200,Y=0,Z=0},170,false,true)==false,'rearm during quarantine')
check(r(box,id,exhausted,{X=2200,Y=0,Z=0},170,true,false)==false,'rearm after door reclosed')
check(r(box,id,exhausted,{X=2200,Y=0,Z=0},170,true,true)==true,'repositioned one-time rearm missed')
check(box.smart_open_exhausted.door8==exhausted and box.smart_open_rearmed==nil,
    'candidate scanning consumed rearm before native dispatch')
check(SWAT_AUTOPILOT_1514_ROUTING.mark_rearm(box,{id='door8',label='Door8',open_retest=true})==true,
    'dispatched candidate did not consume rearm')
check(box.smart_open_exhausted.door8==nil and box.smart_open_rearmed.door8==true,'rearm bookkeeping')
box.smart_open_exhausted.door8=exhausted
check(r(box,id,exhausted,{X=4000,Y=0,Z=0},400,true,true)==false,'exhausted door repeatedly rearmed')
-- v1.5.16: command feedback is not native order success.
reset()
c=make_ctx(false)
c.swats[1].ctl.CurrentActivity={name='MoveToActivity',IsActivityComplete=function() return false end}
local command=SWAT_AUTOPILOT_1516_COMMAND
command.begin(c,c.smart_task,'APPROACH',0)
command.poll(c,c.smart_task,'red',0)
check(c.smart_task.command_activity_seen==true,'native MoveTo activity was not observed')
check(command.inflight(c.smart_task,10.5),'initial MoveTo request not protected')
check(current_task_result(c,10.5,{},'smart_task')==true,'active native request aborted before grace')
check(count('move')==0,'in-flight MoveTo incorrectly overwritten at 10 s')
check(current_task_result(c,17.0,{},'smart_task')==true,'initial native activity grace was too short')
check(current_task_result(c,18.1,{},'smart_task')==true and count('move')==1,
    'bounded in-flight task did not get one safe retry')
check(c.smart_task.command_serial==1,'move retry changed task identity')
check(current_task_result(c,20.0,{},'smart_task')==true,'move retry grace not respected')
check(current_task_result(c,26.0,{},'smart_task')==false,'stuck MoveTo held after bounded retry')
check(count('move')==1,'multiple unsafe movement retries')
-- Motion is observational, never a command-success or clearance flag.
reset()
c=make_ctx(false)
c.swats[1].ctl.CurrentActivity={name='MoveToActivity',IsActivityComplete=function() return false end}
command.begin(c,c.smart_task,'APPROACH',0)
command.poll(c,c.smart_task,'red',0)
c.swats[1].pawn.pos={X=1500,Y=0,Z=0}
command.poll(c,c.smart_task,'red',3)
check(c.smart_task.command_motion_seen==true,'real displacement not observed')
check(command.inflight(c.smart_task,3)==false,'progressing move incorrectly classified as pending')
check(not c.smart_visited.d1,'observed motion falsely marked door complete')
-- Actual traversal graph: only verified crossing events add a confirmed edge.
reset()
local graph=SWAT_AUTOPILOT_1516_GRAPH
local gctx={}
local task1={kind='door',id='doorA',label='doorA',pos={X=-150,Y=0,Z=0},far={X=150,Y=0,Z=0}}
local near={X=380,Y=0,Z=0}
local origin={X=220,Y=0,Z=0}
check(graph.frontier_bonus(gctx,'red',origin,{id='doorB'},near,5,false,nil)==0,
    'invented room graph edge without physical crossing')
check(graph.record_crossing(gctx,task1,'red',0)==true,'verified door traversal missing from graph')
check(graph.record_crossing(gctx,task1,'red',1)==false,'crossing duplicated graph edge')
check(gctx.smart_route_graph.edges.doorA~=nil,'observed crossing graph has no edge')
local hint=graph.frontier_bonus(gctx,'red',origin,{id='doorB'},near,10,false,nil)
check(hint>0 and hint<=SWAT_AUTOPILOT_SWEEP_CFG.frontier_max_bonus,
    'confirmed frontier preference missing or unbounded')
check(graph.frontier_bonus(gctx,'red',origin,{id='doorA'},near,10,false,nil)==0,
    'frontier marked same door as new room')
check(graph.frontier_bonus(gctx,'blue',origin,{id='doorB'},near,10,false,nil)==0,
    'red frontier hint crossed into blue planning')
check(graph.frontier_bonus(gctx,'red',origin,{id='doorB'},near,10,true,nil)==0,
    'open route unexpectedly boosted')
check(graph.frontier_bonus(gctx,'red',origin,{id='doorB'},near,10,false,{n=1})==0,
    'failed route unexpectedly boosted')
check(graph.frontier_bonus(gctx,'red',origin,{id='doorB'},near,190,false,nil)==0,
    'old frontier hint not expired')
check(graph.frontier_bonus(gctx,'red',{X=3000,Y=0,Z=0},{id='doorB'},near,10,false,nil)==0,
    'frontier hint reached distant team with no evidence')
check(graph.frontier_bonus(gctx,'red',origin,{id='doorB'},{X=380,Y=0,Z=400},10,false,nil)==0,
    'frontier guessed different-floor connection')
-- Distinguish a tactical hold from an observed failure to traverse.
local failure=SWAT_AUTOPILOT_1516_FAILURE
check(failure.classify('open door tactical busy beyond bounded traversal; no forced order')=='TACTICAL_BUSY',
    'tactical occupation misclassified as nav fault')
check(failure.classify('open door traverse + secure both stalled')=='TRAVERSE_STALLED',
    'two failed crossing commands not classified')
check(failure.classify('open door traverse bounded max reached')=='TRAVERSE_STALLED',
    'bounded crossing timeout not classified')
check(failure.classify('[NAV] long movement without measurable approach')=='PATH_NO_GAIN',
    'false long route progress not classified')
check(failure.classify('native stack-up disabled at this side')=='STACK_DISABLED',
    'native stackup status not classified')
check(failure.classify('unknown engine response')=='UNKNOWN',
    'unknown engine behavior was invented')
local fctx={swats={pawn(1000,0,false)},smart_door_failures={}}
local ftask={kind='door',id='doorF',label='doorF',step='traverse',role='red',obj={is_open=true}}
SWAT_AUTOPILOT_1510_RECOVERY.defer_door(fctx,ftask,30,'open door tactical busy beyond bounded traversal; no forced order')
check(fctx.smart_door_failures.doorF.open_failures==0 and not fctx.smart_open_exhausted,
    'combat time-out counted as an open-door traversal failure')
SWAT_AUTOPILOT_1510_RECOVERY.defer_door(fctx,ftask,90,'open door traverse + secure both stalled')
check(fctx.smart_door_failures.doorF.open_failures==1,'actual open-door failure not tracked')
SWAT_AUTOPILOT_1510_RECOVERY.defer_door(fctx,ftask,250,'open door traverse bounded max reached')
check(fctx.smart_door_failures.doorF.open_failures==2 and fctx.smart_open_exhausted.doorF~=nil,
    'two genuine traversal failures did not quarantine route')
print('Nav and AI behavior simulation checks passed:',tests)
