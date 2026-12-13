-- SWAT Autopilot v1.5.21 / routing_recovery
-- Factory installed into a private shared mod environment.
return function(state)
    local _ENV = state
-- v1.5.16: reasons are observable symptoms, not invented NavMesh errors.
-- A busy tactical team must never count as an impassable open door.
SWAT_AUTOPILOT_1516_FAILURE={}
function SWAT_AUTOPILOT_1516_FAILURE.classify(reason)
    local r=tostring(reason or ''):lower()
    if r:find('tactical',1,true) or r:find('interaction remained busy',1,true) then
        return 'TACTICAL_BUSY'
    elseif r:find('stack-up disabled',1,true) or r:find('stackup disabled',1,true) then
        return 'STACK_DISABLED'
    elseif r:find('became invalid',1,true) or r:find('non-commandable',1,true)
        or r:find('membership lost',1,true) or r:find('state unreadable',1,true) then
        return 'INVALID_STATE'
    elseif r:find('suspected team crowding',1,true) then
        return 'CROWDING_POSSIBLE'
    elseif r:find('native breach rejected',1,true) then
        return 'NATIVE_REJECTED'
    elseif r:find('traverse + secure both stalled',1,true)
        or r:find('traverse bounded max reached',1,true) then
        return 'TRAVERSE_STALLED'
    elseif r:find('without measurable approach',1,true) then
        return 'PATH_NO_GAIN'
    elseif r:find('breach accepted but team stalled',1,true) then
        return 'BREACH_STALLED'
    elseif r:find('stalled',1,true) or r:find('no member movement',1,true)
        or r:find('stationary',1,true) then
        return 'APPROACH_STALLED'
    end
    return 'UNKNOWN'
end
-- End v1.5.16 failure taxonomy.

SWAT_AUTOPILOT_1510_RECOVERY={}
function SWAT_AUTOPILOT_1510_RECOVERY.defer_door(ctx,task,t,reason)
    ctx.smart_door_failures=ctx.smart_door_failures or {}
    local before=ctx.smart_door_failures[task.id]
    local n=(before and before.n or 0)+1
    local cfg=SWAT_AUTOPILOT_SWEEP_CFG
    local category=SWAT_AUTOPILOT_1516_FAILURE.classify(reason)
    local backoff=math.min(cfg.door_failure_max_s,cfg.door_failure_base_s*2^math.min(n-1,4))
    if category=='TACTICAL_BUSY' then backoff=math.min(backoff,30) end
    if category=='INVALID_STATE' then backoff=math.min(backoff,45) end
    if category=='CROWDING_POSSIBLE' then backoff=math.min(backoff,cfg.crowding_retry_s) end
    local opened=valid(task.obj) and door_open(task.obj) or false
    -- Only observed traversal stalls count against the two-failure route cap.
    -- Combat/cover occupying the same doorway is NOT a failed traversal.
    local traverse_failure=opened and task.step=='traverse' and category=='TRAVERSE_STALLED'
    local open_failures=(before and before.open_failures or 0)+(traverse_failure and 1 or 0)
    ctx.smart_door_failures[task.id]={n=n,t=t,retry_at=t+backoff,reason=reason,
        category=category,was_open=opened,open_failures=open_failures}
    ctx.smart_nav_stats=ctx.smart_nav_stats or {submitted=0,failed=0,crossed=0,retried=0}
    ctx.smart_nav_stats.failed=ctx.smart_nav_stats.failed+1
    if traverse_failure and open_failures>=cfg.open_door_exhaust_after then
        -- A route that repeatedly cannot be traversed is NOT proof of a
        -- cleared room. Exclude it as a navigation candidate this mission.
        ctx.smart_open_exhausted=ctx.smart_open_exhausted or {}
        ctx.smart_open_exhausted[task.id]={n=open_failures,reason=reason,t=t,
            origin=command_origin(ctx,task.role or 'red')}
        smartlog(string.format('[NAV][OPEN_EXHAUSTED] %s traversals=%d; not visited / not cleared; excluded from automatic re-selection this mission',
            tostring(task.label),open_failures))
    end
    smartlog(string.format('[RECOVERY][DOOR_QUARANTINE] %s fail=%d category=%s reason=%s retry_after=%.0fs; no fake clear',
        tostring(task.label),n,category,tostring(reason),backoff))
    return backoff
end
function SWAT_AUTOPILOT_1510_RECOVERY.door_succeeded(ctx,task)
    if ctx.smart_door_failures then ctx.smart_door_failures[task.id]=nil end
end

function closest_target(ctx, origin, list, t, avoid_slot, skip)
    local nearest, d0
    for _,item in ipairs(list or {}) do
        if item.pos then
            local d=dist(origin,item.pos)
            local claimed=(avoid_slot and ctx[avoid_slot] and ctx[avoid_slot].id==item.id)
            if not claimed and attempts_ok(ctx,item.id,t) and not (skip and skip(item)) then
                if not d0 or d<d0 then nearest,d0=item,d end
            end
        end
    end
    return nearest
end



end
