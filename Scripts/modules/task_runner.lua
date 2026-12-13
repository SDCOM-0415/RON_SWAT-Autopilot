-- SWAT Autopilot v1.5.22 / task_runner
-- Factory installed into a private shared mod environment.
return function(state)
    local _ENV = state
SWAT_AUTOPILOT_1512_NAV={}
function SWAT_AUTOPILOT_1512_NAV.tactical(sw)
    if not sw or not valid(sw.ctl) then return false,nil end
    local ok,a=pcall(function() return sw.ctl.CurrentActivity end)
    if not ok or not valid(a) then return false,nil end
    local okname,act=pcall(function() return name(a):lower() end)
    if not okname or type(act)~='string' then return false,nil end
    local tactical=act:find('combat',1,true) or act:find('shoot',1,true)
        or act:find('engage',1,true) or act:find('suppress',1,true)
        or act:find('cover',1,true) or act:find('aim',1,true)
        or act:find('threat',1,true) or act:find('arrest',1,true)
        or act:find('restrain',1,true) or act:find('breach',1,true)
        or act:find('stack',1,true) or act:find('fireat',1,true)
    if not tactical then return false,act end
    local okdone,done=pcall(function() return a:IsActivityComplete() end)
    if okdone and done==true then return false,act end
    return true,act
end

-- Query ongoing tactical work before replacing a squad's native path request.
-- Unlike a per-stall check, this also protects the first 10 seconds of combat.
function SWAT_AUTOPILOT_1512_NAV.role_tactical_busy(ctx,role,allow_stack)
    local members=split_roles() and SWAT_AUTOPILOT_153_ROLES.team_members(ctx,role) or (ctx.swats or {})
    for _,sw in ipairs(members) do
        local active,activity=SWAT_AUTOPILOT_1512_NAV.tactical(sw)
        -- A native StackUp order is not equivalent to active combat. Let
        -- ready officers advance to breach, but still protect stack motion
        -- against an early retry while they have not reached the door.
        if active and not (allow_stack and activity and activity:find('stack',1,true)) then
            return true
        end
    end
    return false
end

function SWAT_AUTOPILOT_1512_NAV.traverse_motion(ctx,role,task,t)
    local members=split_roles() and SWAT_AUTOPILOT_153_ROLES.team_members(ctx,role) or (ctx.swats or {})
    task.traverse_members=task.traverse_members or {}
    local seen,moved,tactical=0,0,0
    for i,sw in ipairs(members) do
        local p=loc(sw.pawn)
        if p then
            seen=seen+1
            local state=task.traverse_members[i]
            if not state then
                state={pos=p,t=t}; task.traverse_members[i]=state
            elseif dist(p,state.pos)>=SWAT_AUTOPILOT_SWEEP_CFG.open_door_motion_eps then
                state.pos=p; state.t=t; moved=moved+1
                task.last_motion_t=t
            end
            local busy=SWAT_AUTOPILOT_1512_NAV.tactical(sw)
            if busy then tactical=tactical+1 end
        end
    end
    return seen,moved,tactical
end

-- Project along the near->far horizontal normal from the far-side threat
-- anchor. Those anchors mark aiming locations, not safe nav endpoints;
-- this is a best-effort destination, not a NavMesh reachability guarantee.
function SWAT_AUTOPILOT_1512_NAV.traverse_target(task)
    if not task.pos or not task.far then return nil end
    local dx,dy=task.far.X-task.pos.X,task.far.Y-task.pos.Y
    local len=math.sqrt(dx*dx+dy*dy)
    if len<20 then return task.far end
    local ext=SWAT_AUTOPILOT_SWEEP_CFG.open_door_offset
    return {X=task.far.X+dx/len*ext,Y=task.far.Y+dy/len*ext,Z=task.far.Z}
end

-- Observe each assigned member, not the arithmetic centre of the squad.
-- Two pawns walking in opposite directions can have a stationary average.
-- Only a MEMBER that is outside staging range and has personally stopped
-- moving counts as a straggler. No extra native hooks are installed.
SWAT_AUTOPILOT_1511_FAST={}
function SWAT_AUTOPILOT_1511_FAST.observe_stage(ctx,role,task,t)
    local members=split_roles() and SWAT_AUTOPILOT_153_ROLES.team_members(ctx,role) or (ctx.swats or {})
    task.stage_member_samples=task.stage_member_samples or {}
    local stationary,observed,moving,tactical_wait=0,0,0,0
    local details={}
    local cfg=SWAT_AUTOPILOT_SWEEP_CFG
    for i,sw in ipairs(members) do
        local p=loc(sw.pawn)
        if p then
            observed=observed+1
            local prev=task.stage_member_samples[i]
            if not prev then
                prev={pos=p,motion_t=t}
                task.stage_member_samples[i]=prev
            elseif dist(p,prev.pos)>=cfg.stage_member_move_eps then
                prev.pos=p
                prev.motion_t=t
                task.last_member_motion_t=t
            end
            local target_dist=dist(p,task.pos)
            if not prev.best_dist then prev.best_dist=target_dist end
            if target_dist<=prev.best_dist-cfg.stage_target_gain_eps then
                prev.best_dist=target_dist
                task.last_target_progress_t=t
            end
            local stopped_for=t-(prev.motion_t or task.t)
            local state='READY'
            if target_dist>cfg.stage_ready_radius and stopped_for>=cfg.stage_member_stall_s then
                local tactical=SWAT_AUTOPILOT_1512_NAV.tactical(sw)
                if tactical and stopped_for<cfg.stage_tactical_stall_s then
                    tactical_wait=tactical_wait+1
                    state='TACTICAL'
                else
                    stationary=stationary+1
                    state='STALLED'
                end
            elseif target_dist>cfg.stage_ready_radius then
                moving=moving+1
                state='PENDING'
            end
            details[#details+1]=string.format('%d:%s dist=%.0f idle=%.1f',i,state,target_dist,stopped_for)
        end
    end
    -- A diagnostic snapshot, not evidence of genuine NavMesh progress.
    task.stage_member_diag=table.concat(details,'; ')
    return stationary,observed,moving,tactical_wait
end

function SWAT_AUTOPILOT_1511_FAST.stage_diagnostic(task,role,t,within,total,nearest,
    stationary,tactical_wait,motion_idle,reason)
    smartlog(string.format('[NAV][STAGE_DIAG] %s door=%s reason=%s age=%.1f near=%d/%d closest=%.0f idle=%.1f stationary=%d tactical=%d retry=%s members={%s}',
        role,tostring(task.label),reason,t-(task.t or t),within,total,nearest or -1,
        motion_idle,stationary,tactical_wait,tostring(task.move_retry_t~=nil),
        task.stage_member_diag or 'unavailable'))
end

-- v1.5.16: feedback is OBSERVATION of native SWAT activity, never proof
-- that GiveMove/Breach/Search succeeded. No new native hooks are installed.
SWAT_AUTOPILOT_1516_COMMAND={}
function SWAT_AUTOPILOT_1516_COMMAND.baseline(ctx,role)
    local seen={}
    local members=split_roles() and SWAT_AUTOPILOT_153_ROLES.team_members(ctx,role) or (ctx.swats or {})
    for _,sw in ipairs(members) do
        local pawn_id=valid(sw.pawn) and object_id(sw.pawn) or nil
        if pawn_id and valid(sw.ctl) then
            local ok,act=pcall(function() return sw.ctl.CurrentActivity end)
            if ok and valid(act) then
                local act_id=object_id(act)
                if act_id then seen[pawn_id]=act_id end
            end
        end
    end
    return seen
end
function SWAT_AUTOPILOT_1516_COMMAND.begin(ctx,task,phase,t,baseline)
    if not (ctx and task) then return end
    if not task.command_serial then
        ctx.smart_command_serial=(ctx.smart_command_serial or 0)+1
        task.command_serial=ctx.smart_command_serial
    end
    task.command_phase=phase
    task.command_since=t
    task.command_activity_seen=nil
    task.command_motion_seen=nil
    task.command_member_samples=nil
    task.command_baseline=baseline
    smartlog(string.format('[CMD][SUBMITTED] #%d %s %s %s; native outcome not yet confirmed',
        task.command_serial,tostring(task.role),tostring(phase),tostring(task.label)))
end
function SWAT_AUTOPILOT_1516_COMMAND.accepts(task,act)
    if not (task and type(act)=='string') then return false end
    act=act:lower()
    if task.command_phase=='APPROACH' or task.command_phase=='TRAVERSE' then
        return act:find('move',1,true)~=nil or act:find('stack',1,true)~=nil
    elseif task.command_phase=='BREACH' then
        return act:find('breach',1,true)~=nil or act:find('door',1,true)~=nil
            or act:find('stack',1,true)~=nil
    else
        return act:find('search',1,true)~=nil or act:find('secure',1,true)~=nil
            or act:find('report',1,true)~=nil or act:find('collect',1,true)~=nil
            or act:find('arrest',1,true)~=nil or act:find('restrain',1,true)~=nil
    end
end
function SWAT_AUTOPILOT_1516_COMMAND.activity(ctx,role,act,t)
    if not (ctx and role and act) then return end
    local task=(role=='red' and ctx.smart_task) or (role=='blue' and ctx.guard_task)
    if task and task.command_since and t>=task.command_since
        and SWAT_AUTOPILOT_1516_COMMAND.accepts(task,act)
        and not task.command_activity_seen then
        task.command_activity_seen=true
        task.command_activity_t=t
        smartlog(string.format('[CMD][ACTIVITY_OBSERVED] #%d %s activity=%s; not attributed to order success',
            task.command_serial,task.command_phase,tostring(act)))
    end
end
function SWAT_AUTOPILOT_1516_COMMAND.poll(ctx,task,role,t)
    if not (ctx and task and task.command_since) then return end
    local members=split_roles() and SWAT_AUTOPILOT_153_ROLES.team_members(ctx,role) or (ctx.swats or {})
    task.command_member_samples=task.command_member_samples or {}
    local moved=false
    for _,sw in ipairs(members) do
        -- Identity must be shared by position and activity checks for this pawn.
        local id=valid(sw.pawn) and object_id(sw.pawn) or nil
        if valid(sw.pawn) then
            local pos=loc(sw.pawn)
            if id and pos then
                local prev=task.command_member_samples[id]
                if prev and dist(prev,pos)>=SWAT_AUTOPILOT_SWEEP_CFG.stage_member_move_eps then
                    moved=true
                end
                task.command_member_samples[id]=pos
            end
        end
        if not task.command_activity_seen and valid(sw.ctl) then
            local ok,a=pcall(function() return sw.ctl.CurrentActivity end)
            if ok and valid(a) then
                local okdone,done=pcall(function() return a:IsActivityComplete() end)
                if not (okdone and done==true) then
                    local okname,act=pcall(function() return name(a) end)
                    local activity_id=object_id(a)
                    local same_old_activity=(id and activity_id and task.command_baseline
                        and task.command_baseline[id]==activity_id)
                    if okname and not same_old_activity
                        and SWAT_AUTOPILOT_1516_COMMAND.accepts(task,act) then
                        SWAT_AUTOPILOT_1516_COMMAND.activity(ctx,role,act,t)
                    end
                end
            end
        end
    end
    if moved then
        task.command_last_motion_t=t
        if not task.command_motion_seen then
            task.command_motion_seen=true
            smartlog(string.format('[CMD][MOTION_OBSERVED] #%d %s one member moved; not proof of target arrival',
                task.command_serial,tostring(task.command_phase)))
        end
    end
end
function SWAT_AUTOPILOT_1516_COMMAND.inflight(task,t)
    -- A one-time retry already has its own short response window. Do not
    -- start a second in-flight grace for that same retry indefinitely.
    if not (task and task.command_phase=='APPROACH' and not task.move_retried
        and task.command_activity_seen and not task.command_motion_seen
        and task.command_since) then return false end
    return t-task.command_since>=0
        and t-task.command_since<SWAT_AUTOPILOT_SWEEP_CFG.native_inflight_grace_s
end
function SWAT_AUTOPILOT_1516_COMMAND.finish(task,outcome,reason)
    if task and task.command_serial then
        smartlog(string.format('[CMD][%s] #%d %s %s; %s',
            tostring(outcome),task.command_serial,tostring(task.role),
            tostring(task.label),tostring(reason or 'no actor confirmation')))
    end
end
-- End v1.5.16 native order observations.

function issue_task(ctx,item,t,score,team,slot_name)
    team=team or team_sweep()
    slot_name=slot_name or "smart_task"
    local owner_role=slot_name=="guard_task" and "blue" or "red"
    local origin=command_origin(ctx,owner_role)
    if not valid(ctx.mgr) or not item.pos then return false end
    -- Recheck at DISPATCH as well as during scanning: an old cached restraint
    -- candidate must never bypass a verified report on this actor.
    -- Dead/downed people CAN be cuffed in Ready or Not after being reported.
    -- Do not confuse bIsDead with bIsArrested/bHandcuffed and do not send a
    -- new order if the person is already restrained or their state is unsafe.
    if item.kind=='restrain' then
        local obj=item.obj
        if not valid(obj)
            or known_flag(obj,{"bHasBeenReported","bIsReported","bReported","bWasReported"})~=true
            or known_flag(obj,{"bIsArrested","bArrested","bHandcuffed","bIsHandcuffed","bIsRestrained"})==true
            or (known_flag(obj,{"bIsDead","bDead"})~=true
                and known_flag(obj,{"bIsSurrendered","bSurrendered","bHasSurrendered","bIsCompliant"})~=true
                and known_flag(obj,{"bIsIncapacitated","bIncapacitated","bIsUnconscious"})~=true) then
            ctx.smart_world_t=nil
            smartlog('[AFTERMATH][REPORT_REQUIRED] restraint deferred until actor report and safe state confirmed: '..tostring(item.label))
            return false
        end
    end
    local initial_dist=(origin and item.pos) and dist(origin,item.pos) or 0
    -- Capture the old team's native activities BEFORE giving the new order.
    -- Merely seeing an old MoveTo activity later cannot earn a fresh wait grace.
    local prior_activities=SWAT_AUTOPILOT_1516_COMMAND.baseline(ctx,owner_role)
    local used="GiveSearchAndSecureCommand"
    local ok,err,step
    if item.kind=="door" then
        if not valid(item.obj) then return false end
        -- Gate complex native breach calls behind *real* team proximity.
        -- A pcall returning true does NOT mean the engine accepted a remote
        -- breach; remote/unloaded routes can dereference absent door/AI data.
        local ready,total,within,nearest=SWAT_AUTOPILOT_153_ROLES.door_stage_ready(ctx,owner_role,item.pos)
        if total==0 then
            smartlog("[STAGE] "..owner_role.." members not resolved; no order to "..item.label)
            return false
        end
        -- Always begin with move-only, even if somebody is already nearby.
        -- Confirm real assigned-team location on a later planner tick.
        if not SWAT_AUTOPILOT_153_ROLES.door_commandable(item.obj,item.front) then return false end
        used="GiveMoveCommand [staged approach]"
        ok,err=own_order(function() ctx.mgr:GiveMoveCommand(team,item.pos) end)
        step="approach"
        smartlog(string.format("[STAGE] %s %s door=%s members=%d near=%d nearest=%.0f target=%.0f",
            owner_role,step,item.label,total,within,nearest or -1,initial_dist))
    else
        ok,err=own_order(function()
            ctx.mgr:GiveSearchAndSecureCommand(team,item.pos,false)
        end)
        if not ok then
            used="GiveMoveCommand [fallback: no secure action]"
            ok,err=own_order(function() ctx.mgr:GiveMoveCommand(team,item.pos) end)
        end
    end
    record_attempt(ctx,item,t)
    if not ok then
        smartlog("command ERROR: "..item.kind.." "..tostring(err))
        return false
    end
    if item.kind=='door' then
        ctx.smart_nav_stats=ctx.smart_nav_stats or {submitted=0,failed=0,crossed=0,retried=0}
        ctx.smart_nav_stats.submitted=ctx.smart_nav_stats.submitted+1
        SWAT_AUTOPILOT_1514_ROUTING.mark_rearm(ctx,item)
    end
    local timeout=math.min(SWAT_AUTOPILOT_SWEEP_CFG.travel_max_s,SMART_TASK_S+initial_dist/SWAT_AUTOPILOT_SWEEP_CFG.travel_speed)
    if step=="approach" then
        timeout=math.min(SWAT_AUTOPILOT_SWEEP_CFG.travel_max_s, math.max(60,initial_dist/SWAT_AUTOPILOT_SWEEP_CFG.travel_speed+45))
    elseif step=="breach" then timeout=SWAT_AUTOPILOT_SWEEP_CFG.breach_max_s end
    ctx[slot_name]={kind=item.kind,id=item.id,obj=item.obj,t=t,pos=item.pos,far=item.far,front=item.front,
                    step=step,team=team,ec=score.ec,rc=score.rc,label=item.label,timeout=timeout,
                    last_motion_pos=origin,last_motion_t=t,initial_dist=initial_dist,role=owner_role,
                    aftermath=item.aftermath==true}
    SWAT_AUTOPILOT_1516_COMMAND.begin(ctx,ctx[slot_name],
        step=='approach' and 'APPROACH' or 'SEARCH',t,prior_activities)
    if step=='approach' then
        SWAT_AUTOPILOT_1511_FAST.observe_stage(ctx,owner_role,ctx[slot_name],t)
        ctx[slot_name].last_member_motion_t=t
        ctx[slot_name].last_target_progress_t=t
    end
    if initial_dist>SMART_RANGE then
        smartlog(string.format("[GLOBAL] %s task distance=%.0f UE units; timeout=%.0f s; no range cap",
            owner_role,initial_dist,timeout))
    end
    ctx.smart_no_target_logged=nil
    smartlog(string.format("dispatched %s via %s -> %s (reports %s/%s; evidence %s/%s); not confirmed complete",
        (slot_name=="guard_task" and "BLUE " or "RED ")..item.kind,used,item.label or item.id,tostring(score.rc),tostring(score.rt),
        tostring(score.ec),tostring(score.et)))
    return true
end

SWAT_AUTOPILOT_153_ROLES.defer_task=function(ctx,task,slot_name,t,reason)
    local a=ctx.smart_attempts and ctx.smart_attempts[task.id]
    if a then a.t=t end
    if task.kind=='door' then
        SWAT_AUTOPILOT_1510_RECOVERY.defer_door(ctx,task,t,reason)
    end
    SWAT_AUTOPILOT_1516_COMMAND.finish(task,'ABORT',reason)
    smartlog('[STAGE] '..tostring(reason)..' -> release '..tostring(task.label)..' (not marked cleared)')
    ctx[(slot_name=='guard_task') and 'blue_replan_after' or 'red_replan_after']=t+SWAT_AUTOPILOT_SWEEP_CFG.replan_quiet_s
    ctx[slot_name]=nil
    return false
end

-- Safe, single-shot native movement toward a far-side point.  Do not use it
-- for a closed/locked door: an absent NavMesh link may make that command fail.
function SWAT_AUTOPILOT_1510_RECOVERY.try_traverse(ctx,task,t,role,reason)
    if not task.far or not valid(task.obj) or not valid(ctx.mgr) or not door_open(task.obj) then return false end
    if task.traverse_sent then return false end
    local dest=SWAT_AUTOPILOT_1512_NAV.traverse_target(task)
    if not dest then return false end
    local prior=SWAT_AUTOPILOT_1516_COMMAND.baseline(ctx,role)
    local ok,err=own_order(function() ctx.mgr:GiveMoveCommand(task.team,dest) end)
    if not ok then
        smartlog('[RECOVERY][TRAVERSE_ERROR] '..tostring(task.label)..' '..tostring(err))
        return false
    end
    task.traverse_sent=true
    task.step='traverse'
    task.t=t
    task.traverse_started=t
    task.traverse_target=dest
    task.traverse_members=nil
    task.timeout=SWAT_AUTOPILOT_SWEEP_CFG.open_door_traverse_s
    task.last_motion_pos=command_origin(ctx,role)
    task.last_motion_t=t
    SWAT_AUTOPILOT_1516_COMMAND.begin(ctx,task,'TRAVERSE',t,prior)
    SWAT_AUTOPILOT_1512_NAV.traverse_motion(ctx,role,task,t)
    smartlog('[NAV][TRAVERSE]'..' open; offset into room='..
        tostring(SWAT_AUTOPILOT_SWEEP_CFG.open_door_offset)..' units; reason='..tostring(reason))
    return true
end

-- Task state transitions are split by responsibility; the dispatcher below
-- preserves the old stage ordering and `nil` (continue) vs boolean results.
function task_handle_approach(ctx,t,task,slot_name)
        local owner_role=slot_name=="guard_task" and "blue" or "red"
        if not valid(task.obj) or not valid(ctx.mgr) then
            return SWAT_AUTOPILOT_153_ROLES.defer_task(ctx,task,slot_name,t,"door or SWATManager became invalid")
        end
        local ready,total,within,nearest=SWAT_AUTOPILOT_153_ROLES.door_stage_ready(ctx,owner_role,task.pos)
        if total==0 then
            return SWAT_AUTOPILOT_153_ROLES.defer_task(ctx,task,slot_name,t,"team membership lost")
        end
        local open_now=door_open(task.obj)
        local stage_min=open_now and SWAT_AUTOPILOT_SWEEP_CFG.stage_open_min_s
            or SWAT_AUTOPILOT_SWEEP_CFG.stage_min_s
        if ready and t-task.t>=stage_min then
            -- Avoid replacing combat/arrest/cover activities with a new breach.
            -- End this hold after a bounded window so RED cannot stay locked.
            if SWAT_AUTOPILOT_1512_NAV.role_tactical_busy(ctx,owner_role,true) then
                task.ready_tactical_since=task.ready_tactical_since or t
                if t-task.ready_tactical_since>=SWAT_AUTOPILOT_SWEEP_CFG.stage_tactical_stall_s
                    or t-task.t>=SWAT_AUTOPILOT_SWEEP_CFG.stage_progress_max_s then
                    return SWAT_AUTOPILOT_153_ROLES.defer_task(ctx,task,slot_name,t,
                        'staged squad remains tactically busy; no unsafe breach override')
                end
                if t-(task.ready_tactical_log_t or task.t)>=12 then
                    task.ready_tactical_log_t=t
                    smartlog('[NAV][READY_TACTICAL] '..tostring(task.label)
                        ..' squad at door but current activity still busy; waiting without native override')
                end
                return true
            end
            task.ready_tactical_since=nil
            if not SWAT_AUTOPILOT_153_ROLES.door_commandable(task.obj,task.front) then
                return SWAT_AUTOPILOT_153_ROLES.defer_task(ctx,task,slot_name,t,"door became non-commandable")
            end
            local okbusy,busy=pcall(function() return task.obj:IsAnyInteractionPlaying() end)
            if not okbusy then
                return SWAT_AUTOPILOT_153_ROLES.defer_task(ctx,task,slot_name,t,
                    'door interaction state unreadable; skipping unsafe native breach')
            end
            if busy==true then
                -- Door interactions can get stuck too. Respect the native
                -- interaction while active, but never let it block RED forever.
                task.door_interaction_since=task.door_interaction_since or t
                if t-task.door_interaction_since>=SWAT_AUTOPILOT_SWEEP_CFG.stage_tactical_stall_s
                    or t-task.t>=SWAT_AUTOPILOT_SWEEP_CFG.stage_progress_max_s then
                    return SWAT_AUTOPILOT_153_ROLES.defer_task(ctx,task,slot_name,t,
                        'door interaction remained busy beyond bounded waiting window')
                end
                return true
            end
            task.door_interaction_since=nil
            -- Open doors should NOT receive another complex BreachAndClear.
            -- The last session repeatedly sent breach orders to two already
            -- approached doors without ever crossing them.
            if door_open(task.obj) and SWAT_AUTOPILOT_1510_RECOVERY.try_traverse(ctx,task,t,owner_role,'open at staging') then
                return true
            end
            -- Reject disabled stack-up locations before entering native AI.
            local okstack,disabled=pcall(function() return task.obj:IsStackUpDisabled(task.pos) end)
            if okstack and disabled==true then
                return SWAT_AUTOPILOT_153_ROLES.defer_task(ctx,task,slot_name,t,'native stack-up disabled at this side')
            end
            -- Only now may native AI attempt a breach: this team's own pawns
            -- are physically at the door, not merely some SWAT officer.
            local opening=door_open(task.obj) and BREACH.Move or BREACH.Kick
            smartlog('[STAGE][NATIVE_BEGIN] '..owner_role..' breach '..tostring(task.label))
            local ok,err=own_order(function()
                ctx.mgr:GiveBreachAndClearCommand(task.obj,opening,task.team,task.pos,
                    nil,nil,false,false,true,true,0,true)
            end)
            if not ok then
                return SWAT_AUTOPILOT_153_ROLES.defer_task(ctx,task,slot_name,t,"native breach rejected: "..tostring(err))
            end
            smartlog('[STAGE][NATIVE_END] '..owner_role..' breach '..tostring(task.label))
            task.step="breach"
            SWAT_AUTOPILOT_1516_COMMAND.begin(ctx,task,'BREACH',t)
            task.t=t
            task.timeout=SWAT_AUTOPILOT_SWEEP_CFG.breach_max_s
            task.last_motion_t=t
            smartlog(string.format("[STAGE] %s arrived (members=%d near=%d); BREACH submitted -> %s",
                owner_role,total,within,task.label))
            return true
        end
        -- Use actual movement by each RED/BLUE member. The average position
        -- can remain static while pawns walk in opposite directions.
        local stationary,observed,moving,tactical_wait=SWAT_AUTOPILOT_1511_FAST.observe_stage(ctx,owner_role,task,t)
        local motion_idle=t-(task.last_member_motion_t or task.t)
        local age=t-task.t
        if tactical_wait>0 and t-(task.tactical_log_t or task.t)>=12 then
            task.tactical_log_t=t
            smartlog('[NAV][TACTICAL_PAUSE] '..owner_role..' activity active outside staging area; bounded grace, no forced move override: '..tostring(task.label))
        end
        local cfg=SWAT_AUTOPILOT_SWEEP_CFG
        -- The old tactical_wait counter only starts after 12 seconds of zero
        -- displacement; the 11-second REMOTE_STALLED abort could beat it.
        -- Protect an active native tactical order immediately, with its own
        -- finite clock instead of a permanent activity exemption.
        local tactical_active=SWAT_AUTOPILOT_1512_NAV.role_tactical_busy(ctx,owner_role)
        if tactical_active then
            task.tactical_active_since=task.tactical_active_since or t
        else
            task.tactical_active_since=nil
        end
        local tactical_grace=tactical_active and
            t-(task.tactical_active_since or t)<cfg.stage_tactical_stall_s
        -- Two stopped officers in one tiny space are *possibly* crowding.
        -- Prefer releasing the task to another frontier rather than guessing
        -- a sideways point that could land inside a wall and crash the engine.
        -- Respect any bounded in-flight native request before classifying.
        if age>=cfg.stage_member_stall_s and not tactical_grace and tactical_wait==0
            and not SWAT_AUTOPILOT_1516_COMMAND.inflight(task,t)
            and SWAT_AUTOPILOT_1517_COORDINATION.crowding(ctx,owner_role,task,t) then
            smartlog('[NAV][CROWDING_POSSIBLE] '..tostring(task.label)
                ..' two stationary members nearby; route rotation, not NavMesh or collision proof')
            return SWAT_AUTOPILOT_153_ROLES.defer_task(ctx,task,slot_name,t,
                'suspected team crowding outside staging range')
        end
        -- Give one real native movement retry before declaring a straggler
        -- irrecoverable. Never override combat/cover/arrest to force movement.
        if motion_idle>=cfg.stage_retry_s and not task.move_retried and tactical_wait==0
            and not tactical_active and not SWAT_AUTOPILOT_1516_COMMAND.inflight(task,t) then
            task.move_retried=true
            local ok=own_order(function() ctx.mgr:GiveMoveCommand(task.team,task.pos) end)
            if ok then
                task.move_retry_t=t
                ctx.smart_nav_stats=ctx.smart_nav_stats or {submitted=0,failed=0,crossed=0,retried=0}
                ctx.smart_nav_stats.retried=ctx.smart_nav_stats.retried+1
                SWAT_AUTOPILOT_1516_COMMAND.begin(ctx,task,'APPROACH',t)
            end
            SWAT_AUTOPILOT_1511_FAST.stage_diagnostic(task,owner_role,t,within,total,nearest,
                stationary,tactical_wait,motion_idle,ok and 'MOVE_RETRY' or 'MOVE_RETRY_ERROR')
        end
        local retry_grace=task.move_retry_t and (t-task.move_retry_t)<cfg.stage_retry_grace_s
            and age<cfg.stage_progress_max_s
        local native_inflight=SWAT_AUTOPILOT_1516_COMMAND.inflight(task,t)
        -- Fix v1.5.12: a tactical member and an idle partner must not cancel
        -- the entire task during the SAME tactical grace tick.
        if observed>0 and stationary>0 and tactical_wait==0 and not tactical_grace
            and not retry_grace and not native_inflight
            and age>=cfg.stage_member_stall_s then
            SWAT_AUTOPILOT_1511_FAST.stage_diagnostic(task,owner_role,t,within,total,nearest,
                stationary,tactical_wait,motion_idle,'MEMBER_STALLED')
            return SWAT_AUTOPILOT_153_ROLES.defer_task(ctx,task,slot_name,t,
                '[FAST] required team member stationary outside staging range')
        end
        if task.initial_dist and task.initial_dist>1100 and tactical_wait==0
            and not tactical_grace and not retry_grace and not native_inflight
            and motion_idle>=cfg.remote_door_stall_s then
            SWAT_AUTOPILOT_1511_FAST.stage_diagnostic(task,owner_role,t,within,total,nearest,
                stationary,tactical_wait,motion_idle,'REMOTE_STALLED')
            return SWAT_AUTOPILOT_153_ROLES.defer_task(ctx,task,slot_name,t,
                '[FAST] remote door no member movement')
        end
        -- Some engines keep walking an unproductive circle on an unreachable
        -- route. Require a substantial near-door gain over a long time window
        -- instead of treating any motion as infinite path validity.
        if observed>0 and within==0 and age>=cfg.stage_no_gain_min_age_s
            and t-(task.last_target_progress_t or task.t)>=cfg.stage_no_gain_s
            and tactical_wait==0 and not tactical_grace then
            SWAT_AUTOPILOT_1511_FAST.stage_diagnostic(task,owner_role,t,within,total,nearest,
                stationary,tactical_wait,motion_idle,'PATH_NO_GAIN')
            return SWAT_AUTOPILOT_153_ROLES.defer_task(ctx,task,slot_name,t,
                '[NAV] long movement without measurable approach to any staging member')
        end
        local deadline=math.min(task.timeout,cfg.stage_max_wait_s)
        if tactical_grace then
            deadline=math.max(deadline,task.tactical_active_since-task.t+cfg.stage_tactical_stall_s)
        elseif tactical_wait>0 then
            deadline=math.max(deadline,cfg.stage_tactical_stall_s+6)
        end
        if retry_grace then
            deadline=math.max(deadline,task.move_retry_t-task.t+cfg.stage_retry_grace_s)
        end
        if native_inflight then
            deadline=math.max(deadline,task.command_since-task.t+cfg.native_inflight_grace_s)
        end
        local still_moving=(observed>0 and stationary==0
            and motion_idle<SWAT_AUTOPILOT_SWEEP_CFG.stage_member_stall_s)
        -- Keep a real cross-floor/long-route march going (max 88s), but
        -- never prolong an idle task just to satisfy the old fixed 40s wait.
        if age>=deadline and still_moving and age<SWAT_AUTOPILOT_SWEEP_CFG.stage_progress_max_s then
            if t-(task.progress_log_t or task.t)>=12 then
                task.progress_log_t=t
                smartlog(string.format('[FAST][MOVING] %s approaching %s members=%d/%d moving=%d; safely extending active travel',
                    owner_role,task.label,within,total,moving))
            end
        elseif (motion_idle>=cfg.nav_stall_s and tactical_wait==0
            and not tactical_grace and not retry_grace and not native_inflight)
            or age>=deadline then
            SWAT_AUTOPILOT_1511_FAST.stage_diagnostic(task,owner_role,t,within,total,nearest,
                stationary,tactical_wait,motion_idle,'APPROACH_TIMEOUT')
            return SWAT_AUTOPILOT_153_ROLES.defer_task(ctx,task,slot_name,t,'approach stalled/no arrival')
        end
        if t-(task.last_stage_log or task.t)>=12 then
            task.last_stage_log=t
            SWAT_AUTOPILOT_1511_FAST.stage_diagnostic(task,owner_role,t,within,total,nearest,
                stationary,tactical_wait,motion_idle,'APPROACH')
        end
        return true
end

function task_handle_actor_progress(ctx,t,score,task,slot_name)
    -- A component/object transition is stronger evidence for this SPECIFIC
    -- target than a global scoring count, which GameMechanics may reshape.
    -- Compatibility guard: if another mod or a game transition resets the
    -- actor's reported state mid-task, stop our restraint planning and re-scan.
    -- Native AI activity cannot be cancelled safely from this observer.
    if task.kind=='restrain' and known_flag(task.obj,
        {"bHasBeenReported","bIsReported","bReported","bWasReported"})~=true then
        ctx.smart_world_t=nil
        ctx[slot_name]=nil
        smartlog('[AFTERMATH][REPORT_REQUIRED] report state lost during restraint task: '..tostring(task.label))
        return false
    end
    -- A person becoming downed or dying mid-task does NOT cancel the
    -- restraint requirement. The native AI may cuff downed bodies after a
    -- verified report; success is still confirmed only by actor handcuff flags.
    if task.kind=='restrain' and known_flag(task.obj,
        {"bIsArrested","bArrested","bHandcuffed","bIsHandcuffed","bIsRestrained"})==true then
        ctx.smart_resolved=ctx.smart_resolved or {}
        ctx.smart_resolved[task.id]=true -- id suffix; separate report task remains eligible
        ctx.smart_world_t=nil -- refresh any remaining local aftermath tasks
        smartlog('[AFTERMATH][RESTRAIN_CONFIRMED] '..tostring(task.label)..'; continue remaining aftermath tasks')
        ctx[slot_name]=nil
        return false
    end
    if task.kind=="report" and known_flag(task.obj,
        {"bHasBeenReported","bIsReported","bReported","bWasReported"})==true then
        ctx.smart_resolved=ctx.smart_resolved or {}
        ctx.smart_resolved[task.id]=true
        ctx.smart_world_t=nil
        smartlog("[AFTERMATH][REPORT_CONFIRMED] actor reported; scan for pending restraint: "..tostring(task.label))
        ctx[slot_name]=nil
        return false
    end
    if task.kind=="evidence" and valid(task.obj) and evidence_is_done(nil,task.obj) then
        ctx.smart_resolved=ctx.smart_resolved or {}
        ctx.smart_resolved[task.id]=true
        ctx.smart_world_t=nil
        smartlog("[COMPAT] evidence actor shows collected state: "..tostring(task.label))
        ctx[slot_name]=nil
        return false
    end
    -- Score advancement is NOT actor-level proof, but must not hold the entire
    -- team hostage to a stale actor wrapper. Reschedule, never mark completed.
    local score_kind=(task.kind=='evidence' and 'evidence') or (task.kind=='report' and 'report') or nil
    if score_kind then
        local done_count=(score_kind=='evidence' and score.ec) or score.rc
        local total_count=(score_kind=='evidence' and score.et) or score.rt
        local base_count=(score_kind=='evidence' and task.ec) or task.rc
        local fully_done=(type(done_count)=='number' and type(total_count)=='number'
            and total_count>0 and done_count>=total_count)
        local progressed=(type(done_count)=='number' and type(base_count)=='number' and done_count>base_count)
        if fully_done and not task.aftermath then
            smartlog('[SCORE_REPLAN] all '..score_kind..' scored ('..done_count..'/'..total_count..'); releasing stale target, NOT actor-confirmed: '..tostring(task.label))
            local a=ctx.smart_attempts and ctx.smart_attempts[task.id]
            if a then a.t=t end
            ctx[slot_name]=nil
            ctx[(slot_name=='guard_task') and 'blue_replan_after' or 'red_replan_after']=t+1
            return false
        end
        if progressed and not task.aftermath then
            task.score_change_t=task.score_change_t or t
            if t-task.score_change_t>=SWAT_AUTOPILOT_SWEEP_CFG.score_replan_s then
                local a=ctx.smart_attempts and ctx.smart_attempts[task.id]
                if a then a.t=t+9 end -- temporary pause; not permanently resolved
                smartlog('[SCORE_REPLAN] '..score_kind..' count advanced but actor unconfirmed; revisit later: '..tostring(task.label))
                ctx[slot_name]=nil
                ctx[(slot_name=='guard_task') and 'blue_replan_after' or 'red_replan_after']=t+1
                return false
            end
        end
    end
    local report_change=score.rc and task.rc and score.rc>task.rc
    local evidence_change=score.ec and task.ec and score.ec>task.ec
    if (report_change or evidence_change) and not task.score_change_logged then
        task.score_change_logged=true
        smartlog(string.format("global score changed while %s was active: +report=%s +evidence=%s; NOT cancelling this team's order (actor attribution unverified)",
            task.kind,tostring(report_change),tostring(evidence_change)))
        -- BLUE may secure evidence while RED is clearing, or vice versa.
        -- Global scoring is not proof that the other element completed its task.
    end
    return nil -- no actor-level terminal transition
end

function task_handle_door_crossing(ctx,t,task,slot_name)
    if task.kind=="door" then
        -- A glowstick is a room-level indicator. Being physically past the door
        -- is merely a 'visited' indicator; do NOT log it as a cleared room.
        if task.far and glow_marked(ctx,task.far) then
            ctx.smart_visited[task.id]=true
            SWAT_AUTOPILOT_1510_RECOVERY.door_succeeded(ctx,task)
            smartlog("door excluded: actual glowstick near far side -> "..task.label)
            ctx[slot_name]=nil
            return false
        end
        if task.far and (task.step=='breach' or task.step=='traverse')
            and t-task.t>=(task.step=='traverse' and 3 or SWAT_AUTOPILOT_SWEEP_CFG.breach_settle_s)
            and door_open(task.obj) then
            local owner_role=slot_name=="guard_task" and "blue" or "red"
            local candidates=split_roles() and SWAT_AUTOPILOT_153_ROLES.team_members(ctx,owner_role) or ctx.swats
            for _,s in ipairs(candidates) do
                local p=loc(s.pawn)
                local crossed=false
                if p and task.pos and task.far then
                    local vx,vy,vz=task.far.X-task.pos.X,task.far.Y-task.pos.Y,task.far.Z-task.pos.Z
                    local mx,my,mz=(task.far.X+task.pos.X)*0.5,(task.far.Y+task.pos.Y)*0.5,(task.far.Z+task.pos.Z)*0.5
                    local dot=(p.X-mx)*vx+(p.Y-my)*vy+(p.Z-mz)*vz
                    local separation=math.sqrt(vx*vx+vy*vy+vz*vz)
                    crossed=(separation>1 and dot>30*separation and dist(p,task.far)<=1800)
                end
                -- Must genuinely cross the oriented door plane and be >30
                -- world units inside. Proximity to far Threat point alone
                -- does NOT prove crossing when both Threat points are close.
                if p and crossed then
                    ctx.smart_visited[task.id]=true
                    SWAT_AUTOPILOT_1510_RECOVERY.door_succeeded(ctx,task)
                    SWAT_AUTOPILOT_1516_GRAPH.record_crossing(ctx,task,owner_role,t)
                    SWAT_AUTOPILOT_1516_COMMAND.finish(task,'CROSSED','verified player-plane geometry, not room cleared')
                    smartlog("[STAGE] assigned "..owner_role.." crossed door plane/far side (NOT proof room cleared): "..task.label)
                    ctx[(slot_name=="guard_task") and "blue_replan_after" or "red_replan_after"]=t+SWAT_AUTOPILOT_SWEEP_CFG.replan_quiet_s
                    ctx[slot_name]=nil
                    return false
                end
            end
        end
    end
    return nil -- no confirmed door-plane crossing
end

function task_handle_breach_traverse(ctx,t,task,slot_name)
    if task.kind=='door' and task.step=='breach'
        and t-task.t>=SWAT_AUTOPILOT_SWEEP_CFG.open_after_breach_s
        and door_open(task.obj) then
        local role=slot_name=='guard_task' and 'blue' or 'red'
        if SWAT_AUTOPILOT_1510_RECOVERY.try_traverse(ctx,task,t,role,'breach returned but no far-side crossing') then
            return true
        end
    end
    -- Breach may be accepted by Lua but rejected by the native AI planner.
    -- Avoid a 44-second silent wait if the element has stopped moving after
    -- the door interaction settles. Do not claim success or room clearance.
    if task.kind=='door' and task.step=='breach' and t-task.t>=SWAT_AUTOPILOT_SWEEP_CFG.breach_settle_s then
        local role=slot_name=='guard_task' and 'blue' or 'red'
        local origin=command_origin(ctx,role)
        if origin and task.last_motion_pos then
            if dist(origin,task.last_motion_pos)>=SWAT_AUTOPILOT_SWEEP_CFG.nav_progress_eps then
                task.last_motion_pos=origin; task.last_motion_t=t
            elseif t-(task.last_motion_t or task.t)>=SWAT_AUTOPILOT_SWEEP_CFG.breach_motion_stall_s then
                return SWAT_AUTOPILOT_153_ROLES.defer_task(ctx,task,slot_name,t,'breach accepted but team stalled')
            end
        end
    end
    if task.kind=='door' and task.step=='traverse' then
        local role=slot_name=='guard_task' and 'blue' or 'red'
        local cfg=SWAT_AUTOPILOT_SWEEP_CFG
        local seen,moving,tactical=SWAT_AUTOPILOT_1512_NAV.traverse_motion(ctx,role,task,t)
        local idle=t-(task.last_motion_t or task.t)
        local age=t-(task.traverse_started or task.t)
        if tactical>0 and idle>=cfg.open_door_retry_s then
            -- Don't replace an active combat/cover/arrest task with Search &
            -- Secure just because its original finite grace expired.
            -- The hard limit still prevents a permanently occupied door slot.
            if age>=cfg.open_door_traverse_max_s then
                return SWAT_AUTOPILOT_153_ROLES.defer_task(ctx,task,slot_name,t,
                    'open door tactical busy beyond bounded traversal; no forced order')
            end
            if t-(task.traverse_tactical_log_t or task.t)>=12 then
                task.traverse_tactical_log_t=t
                smartlog('[NAV][TRAVERSE_TACTICAL] '..tostring(task.label)
                    ..' activity active; preserving native order until bounded deadline')
            end
            task.timeout=math.max(task.timeout,math.min(cfg.open_door_traverse_max_s,age+6))
            return true
        end
        if idle>=cfg.open_door_retry_s and not task.traverse_fallback then
            task.traverse_fallback=true
            -- Never reuse the extended point that just failed GiveMoveCommand.
            -- The native search command gets the distinct far-side threat
            -- anchor (still not a NavMesh reachability guarantee).
            local ok,err=own_order(function()
                ctx.mgr:GiveSearchAndSecureCommand(task.team,task.far,false)
            end)
            if ok then
                task.t=t
                task.timeout=cfg.open_door_retry_timeout_s
                task.traverse_members=nil
                task.last_motion_t=t
                SWAT_AUTOPILOT_1516_COMMAND.begin(ctx,task,'SEARCH',t)
                SWAT_AUTOPILOT_1512_NAV.traverse_motion(ctx,role,task,t)
                smartlog('[NAV][TRAVERSE_SECURE] '..tostring(task.label)..' motion stalled; far-side anchor fallback (NOT cleared)')
                return true
            end
            smartlog('[NAV][TRAVERSE_SECURE_ERROR] '..tostring(task.label)..' '..tostring(err))
        end
        if idle>=cfg.open_door_retry_timeout_s and task.traverse_fallback then
            return SWAT_AUTOPILOT_153_ROLES.defer_task(ctx,task,slot_name,t,'open door traverse + secure both stalled')
        end
        if age>=cfg.open_door_traverse_max_s then
            return SWAT_AUTOPILOT_153_ROLES.defer_task(ctx,task,slot_name,t,'open door traverse bounded max reached')
        end
        if idle<cfg.open_door_retry_s then
            -- A moving pawn is allowed to take more than a fixed 18s to enter.
            task.timeout=math.max(task.timeout,math.min(cfg.open_door_traverse_max_s,t-task.t+6))
        end
    end
    return nil -- continue to bounded timeout/deadline logic
end

function task_handle_timeout(ctx,t,task,slot_name)
    -- Monitor the assigned team's motion rather than forcing a 26 s timeout
    -- during long map traversals. Detours via stairs may temporarily move
    -- away from the target, so any actual movement counts as progress.
    if task.step~='traverse' and task.timeout and task.timeout>SMART_TASK_S and t-task.t>=SMART_TASK_S then
        local owner_role=slot_name=="guard_task" and "blue" or "red"
        local origin=command_origin(ctx,owner_role)
        if origin and task.last_motion_pos then
            if dist(origin,task.last_motion_pos)>=SWAT_AUTOPILOT_SWEEP_CFG.nav_progress_eps then
                task.last_motion_pos=origin
                task.last_motion_t=t
            elseif task.pos and dist(origin,task.pos)>SMART_ARRIVAL_RANGE
                and t-(task.last_motion_t or task.t)>=SWAT_AUTOPILOT_SWEEP_CFG.nav_stall_s then
                if task.kind=='door' then
                    return SWAT_AUTOPILOT_153_ROLES.defer_task(ctx,task,slot_name,t,
                        '[GLOBAL] navigation stalled')
                end
                local a=ctx.smart_attempts and ctx.smart_attempts[task.id]
                if a then a.t=t end
                smartlog("[GLOBAL] no team motion for "..tostring(SWAT_AUTOPILOT_SWEEP_CFG.nav_stall_s)..
                    " s; deferring unreachable target (not cleared): "..tostring(task.label))
                ctx[slot_name]=nil
                return false
            end
        end
    end
    if t-task.t<(task.timeout or SMART_TASK_S) then return true end
    if task.kind=='door' then
        return SWAT_AUTOPILOT_153_ROLES.defer_task(ctx,task,slot_name,t,'door task timeout after '..tostring(task.step))
    end
    local a=ctx.smart_attempts and ctx.smart_attempts[task.id]
    if a then a.t=t end -- retry cooldown begins after the timed-out order
    smartlog("task timeout; not assuming success, will retry after cooldown: "..task.kind.." "..tostring(task.label))
    ctx[(slot_name=="guard_task") and "blue_replan_after" or "red_replan_after"]=t+SWAT_AUTOPILOT_SWEEP_CFG.replan_quiet_s
    ctx[slot_name]=nil
    return false
end

smart_dispatch=function(ctx,t,idle)
    if not enabled or not ctx.auto_on or ctx.phase~="auto" or role_blocked(ctx,"red") then return false end
    if t-(ctx.auto_t or t)<SMART_START_GRACE_S then return false end
    if t-(ctx.smart_scan_t or -1e9)<SMART_SCAN_S then return false end
    ctx.smart_scan_t=t
    ctx.smart_attempts=ctx.smart_attempts or {}
    ctx.smart_visited=ctx.smart_visited or {}
    local score=score_snapshot(ctx)
    if not ctx.smart_score_logged then
        ctx.smart_score_logged=true
        smartlog(string.format("score baseline: report=%s/%s evidence=%s/%s",
            tostring(score.rc),tostring(score.rt),tostring(score.ec),tostring(score.et)))
    end
    scan_world(ctx,t)
    SWAT_AUTOPILOT_1516_GRAPH.health(ctx,t)
    SWAT_AUTOPILOT_PERSONNEL_DIAG.poll(ctx,t)
    if ((score.rp==0 and #(ctx.smart_people or {})>0)
        or (score.ep==0 and #(ctx.smart_evidence or {})>0))
        and t-(ctx.score_actor_divergence_log_t or -1e9)>=30 then
        ctx.score_actor_divergence_log_t=t
        smartlog(string.format('[COMPAT][SCORE_ACTOR_DIVERGENCE] pending actor candidates despite zero global remainder: people=%d restrain=%d report_remaining=%s evidence=%d evidence_remaining=%s; actor state wins, scoring config unchanged',
            #(ctx.smart_people or {}),#(ctx.smart_restrain or {}),tostring(score.rp),
            #(ctx.smart_evidence or {}),tostring(score.ep)))
    end
    if SWAT_AUTOPILOT_1517_OBJECTIVES.confirmed(ctx,score,t) then
        if not ctx.mission_completion_logged then
            ctx.mission_completion_logged=true
            smartlog(string.format('[OBJECTIVE][COMPLETE] native objectives=%d/%d failed=%d; RED stops NEW doorway dispatch (not a room-clear claim)',
                score.oc,score.ot,score.of))
        end
        -- Release the Lua slot without force-interrupting the native team AI.
        -- Never mark the assigned door as cleared or mutate objective scores.
        if ctx.smart_task and ctx.smart_task.kind=='door' then
            SWAT_AUTOPILOT_1516_COMMAND.finish(ctx.smart_task,'RELEASE',
                'all native mission objectives complete')
            ctx.smart_task=nil
        end
        return false
    end
    if current_task_result(ctx,t,score) then return false end
    -- Team-specific activity grace: BLUE escort/arrest/evidence MUST NOT block
    -- RED's search planner. A currently issued RED task still has its own
    -- SMART_TASK_S timeout and cannot be overwritten while active.
    if t-((ctx.team_activity_t or {}).red or -1e9)<SMART_ACTIVITY_GRACE_S then return false end
    if t<(ctx.red_replan_after or -1e9) then return false end
    local origin=command_origin(ctx,"red")
    if not origin then return false end
    local target
    -- Safe aftermath around a neutralized suspect precedes fresh door search.
    -- Do not infer this pocket is fully cleared; observed live threats veto it.
    local skip_blue=nil
    if split_roles() and mode==MODE_DEFAULT then
        skip_blue=function(item)
            return SWAT_AUTOPILOT_1517_COORDINATION.defer_to_blue(ctx,item,t)
        end
    end
    local local_pending
    target,local_pending=SWAT_AUTOPILOT_1518_AFTERMATH.pick(ctx,origin,t,
        split_roles() and 'guard_task' or nil,skip_blue)
    if not target and SWAT_AUTOPILOT_1518_AFTERMATH.hold(ctx,local_pending,t,
        split_roles() and 'guard_task' or nil) then
        return false -- bounded pause for nearby pending collection/hand-off
    end
    -- priority: SAFE report candidates -> outstanding evidence -> local sweep
    -- -> unexplored room. Never order an officer toward a known active armed suspect.
    -- GameMechanics may change required score groups independently of actor state.
    -- Always consider scanned, confirmed-safe report/collectable candidates;
    -- a zero/unknown GLOBAL remaining score must not hide a pending actor.
    -- Score-only fallback probes remain gated by positive score counters.
    if split_roles() then
        -- Objective-first: only already-safe, confirmed reportable people and
        -- collectible evidence. Native SWAT AI handles threatening suspects
        -- under game ROE; this mod never directly orders a lethal shot.
        -- Clearing doors is an auxiliary action for reaching/discovering more
        -- reportable persons and evidence.
        if not target then
            target=closest_target(ctx,origin,ctx.smart_people,t,"guard_task",skip_blue)
        end
        if not target then target=closest_target(ctx,origin,ctx.smart_restrain,t,"guard_task",skip_blue) end
        if not target then
            target=closest_target(ctx,origin,ctx.smart_evidence,t,"guard_task",skip_blue)
        end
        -- Long-distance items are not made ineligible. They are deferred in
        -- favour of a nearer safe doorway, because a weapon behind a locked
        -- room has no traversable path even if Euclidean distance is short.
        if target and target.kind~='door' and not target.aftermath
            and dist(origin,target.pos)>SWAT_AUTOPILOT_SWEEP_CFG.remote_objective_prefer_door then
            local doorway=closest_room(ctx,origin,t,"guard_task")
            if doorway and dist(origin,doorway.pos)+300<dist(origin,target.pos) then
                if t-(ctx.red_frontier_log_t or -1e9)>15 then
                    ctx.red_frontier_log_t=t
                    smartlog('[FRONTIER] remote '..target.kind..' deferred behind closer doorway '..doorway.label)
                end
                target=doorway
            end
        end
        if not target then target=closest_room(ctx,origin,t,"guard_task") end
        if mode==MODE_DEFAULT and target and target.kind=='door' and dist(origin,target.pos)>SMART_RANGE then
            if t-(ctx.red_extended_log_t or -1e9)>=25 then
                ctx.red_extended_log_t=t
                smartlog("[RED] objective search: door access beyond local radius "..tostring(target.label)..
                    " at "..math.floor(dist(origin,target.pos)).." units")
            end
        end
        if not target and (score.ep and score.ep>0 or score.rp and score.rp>0) then
            target=probe_nearby(ctx,origin,t)
        end
    else
        -- RED/BLUE team enum unavailable: dispatch through GOLD only once.
        -- No guessed team IDs and no second simultaneous BLUE command.
        if not target then target=closest_target(ctx,origin,ctx.smart_people,t) end
        if not target then target=closest_target(ctx,origin,ctx.smart_restrain,t) end
        if not target then target=closest_target(ctx,origin,ctx.smart_evidence,t) end
        if not target then target=closest_room(ctx,origin,t) end
        if not target and (score.ep and score.ep>0 or score.rp and score.rp>0) then
            target=probe_nearby(ctx,origin,t)
        end
    end
    if target then
        if target.kind=='report' or target.kind=='evidence' or target.kind=='restrain' then
            smartlog('[PRIORITY][RED] '..target.kind..' '..tostring(target.label)..' (native SearchAndSecure; completion must be verified)')
        end
        return issue_task(ctx,target,t,score,team_sweep(),"smart_task")
    end
    if not ctx.smart_no_target_logged or t-ctx.smart_no_target_logged>SMART_LOG_EVERY_S then
        ctx.smart_no_target_logged=t
        smartlog('[RECOVERY][RED_BLOCKED] no eligible safe loaded doors, report or evidence; possible closed/locked/NavMesh-blocked region. Scheduler alive; do not issue the same failing breach again. BLUE escort independent.')
    end
    return false
end


function current_task_result(ctx,t,score,slot_name)
    slot_name=slot_name or "smart_task"
    local task=ctx[slot_name]
    if not task then return false end
    SWAT_AUTOPILOT_1516_COMMAND.poll(ctx,task,task.role or
        (slot_name=='guard_task' and 'blue' or 'red'),t)
    if task.kind=='door' and task.step=='approach' then
        return task_handle_approach(ctx,t,task,slot_name)
    end
    local result=task_handle_actor_progress(ctx,t,score,task,slot_name)
    if result~=nil then return result end
    result=task_handle_door_crossing(ctx,t,task,slot_name)
    if result~=nil then return result end
    result=task_handle_breach_traverse(ctx,t,task,slot_name)
    if result~=nil then return result end
    return task_handle_timeout(ctx,t,task,slot_name)
end


end
