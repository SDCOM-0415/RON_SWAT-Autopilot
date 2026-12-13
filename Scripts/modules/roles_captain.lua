-- SWAT Autopilot v1.5.21 / roles_captain
-- Factory installed into a private shared mod environment.
return function(state)
    local _ENV = state
-- ---------------------------------------------------------------- captain first / native Red + Blue roles
-- Never guess team enum values: a wrong value could redirect orders to Gold or another team.
-- ETeamType values are discovered from the running game (UE4SS UEnum reflection).
TEAM_RED, TEAM_BLUE = nil, nil
roles_checked = false
own_command_depth = 0
GUARD_TASK_RADIUS = 780       -- only safe people/evidence close to the captain
GUARD_REJOIN_RADIUS = 700     -- follow if either BLUE operator lags behind
GUARD_REISSUE_S = 6          -- escort orders refresh only if captain/team drift; avoid static cover
GUARD_SCAN_S = 6
GUARD_TASK_COOLDOWN_S = 5
function split_roles() return type(TEAM_RED)=="number" and type(TEAM_BLUE)=="number" and TEAM_RED~=TEAM_BLUE end
function team_sweep() return split_roles() and TEAM_RED or TEAM_SQUAD end
function team_guard() return split_roles() and TEAM_BLUE or nil end
function own_order(fn)
    own_command_depth=own_command_depth+1
    local ok, result=pcall(fn)
    own_command_depth=math.max(0,own_command_depth-1)
    return ok,result
end
function discover_roles()
    if roles_checked then return split_roles() end
    roles_checked=true
    -- Grounded in the user's live 2026-12-12 UE4SS SDK dump:
    -- types/ReadyOrNot_enums.lua -> ETeamType:
    -- TT_NONE=0, TT_SERT_RED=1, TT_SERT_BLUE=2, TT_SQUAD=5.
    -- The old UEnum:ForEachName() path threw LUA_ERRRUN on UE4SS 4.0.0;
    -- this current-build mapping avoids calling that broken binding.
    local ok,enum=pcall(StaticFindObject,"/Script/ReadyOrNot.ETeamType")
    if ok and enum~=nil then
        TEAM_RED,TEAM_BLUE=1,2
        log("[TEAM] SDK verified: RED=1 (TT_SERT_RED), BLUE=2 (TT_SERT_BLUE), GOLD=5 (TT_SQUAD); enum object present")
        return true
    end
    log("[TEAM] ETeamType not found in running game; using GOLD only rather than applying version-specific values")
    return false
end
SWAT_AUTOPILOT_156_CAPTAIN={}
-- Captain command policy:
-- Mode 1: RED ignores the captain; GOLD/RED/BLUE native commands are routed
-- to BLUE before SWATManager executes. BLUE pauses automatic escort until the
-- accepted captain command completes. Hold/CoverArea release after 30 seconds.
-- Mode 2: preserve the previous captain-priority locks until F8 OFF -> ON.
-- Mode 3: unrestricted automatic tasking; Mode 4: no automatic dispatch.
SWAT_AUTOPILOT_156_CAPTAIN.BLUE_MANUAL_START_GRACE_S=6
SWAT_AUTOPILOT_156_CAPTAIN.BLUE_MANUAL_QUIET_S=5
SWAT_AUTOPILOT_156_CAPTAIN.BLUE_MANUAL_START_TIMEOUT_S=38
SWAT_AUTOPILOT_156_CAPTAIN.BLUE_MANUAL_MAX_S=200
SWAT_AUTOPILOT_156_CAPTAIN.BLUE_MANUAL_PERSISTENT_TIMEOUT_S=30 -- Hold/CoverArea resume escort after 30 game seconds
SWAT_AUTOPILOT_156_CAPTAIN.MODE2_START_GRACE_S=8
SWAT_AUTOPILOT_156_CAPTAIN.MODE2_PERSISTENT_S=30
SWAT_AUTOPILOT_156_CAPTAIN.MODE2_MAX_WAIT_S=90
SWAT_AUTOPILOT_156_CAPTAIN.MODE2_NO_ACTIVITY_S=22
SWAT_AUTOPILOT_156_CAPTAIN.BLUE_MANUAL_POSITION_RADIUS=800
SWAT_AUTOPILOT_156_CAPTAIN.BLUE_MANUAL_PERSISTENT={
    GiveHoldCommand=true,
    GiveCoverAreaCommand=true,
}
function captain_lock(ctx,team,method,location)
    if not ctx or not enabled or mode==MODE_FULL_AUTO then return end
    ctx.manual_locks=ctx.manual_locks or {}
    if mode==MODE_DEFAULT and split_roles() then
        -- Do not clear/interrupt the RED planner. Command routing happens
        -- BEFORE this function, in the native UFunction prehook.
        ctx.manual_locks.red=nil
        ctx.manual_locks.blue=true
        ctx.guard_task=nil
        local t=now()
        ctx.blue_manual={
            method=method,origin_team=team,started=t,last_signal=t,
            observed=false,last_active_t=nil,move_target=location,
            persistent=SWAT_AUTOPILOT_156_CAPTAIN.BLUE_MANUAL_PERSISTENT[method]==true,
        }
        ctx.guard_last_scan=nil
        ctx.guard_last_order=nil
        log('[CAPTAIN] mode1 BLUE manual task started: '..method..' requested='..tostring(team)..
            ' routed=BLUE; RED continues independent sweep')
        return
    end
    if not split_roles() or team==TEAM_SQUAD or team==nil then
        ctx.manual_locks.red=true; ctx.manual_locks.blue=true
    elseif team==TEAM_RED then ctx.manual_locks.red=true
    elseif team==TEAM_BLUE then ctx.manual_locks.blue=true
    else ctx.manual_locks.red=true; ctx.manual_locks.blue=true end
    -- Mode 2 captain precedence is a task lease, not an infinite lock.
    local ts=now()
    ctx.manual_lock_meta=ctx.manual_lock_meta or {}
    for _,which in ipairs({'red','blue'}) do
        if ctx.manual_locks[which] then
            ctx.manual_lock_meta[which]={started=ts,method=method,observed=false,last_active=ts,
                persistent=(method=='GiveHoldCommand' or method=='GiveCoverAreaCommand')}
        end
    end
    if ctx.manual_locks.red then ctx.smart_task=nil end
    if ctx.manual_locks.blue then ctx.guard_task=nil end
    if not ctx.manual_message or ctx.manual_message~=method then
        ctx.manual_message=method
        log('[CAPTAIN] mode2 external order takes precedence: '..method..' team='..tostring(team)..
            '; affected autonomous team paused until command completion / bounded timeout')
    end
end
function role_blocked(ctx,which)
    -- A stale lock from mode 2 may never stop RED in mode 1.
    if mode==MODE_DEFAULT and which=='red' then return false end
    return ctx and ctx.manual_locks and ctx.manual_locks[which]==true
end
function SWAT_AUTOPILOT_156_CAPTAIN.tick_mode2_locks(ctx,t)
    if mode~=MODE_TEAM_AUTO or not ctx or not ctx.manual_lock_meta then return end
    for _,which in ipairs({'red','blue'}) do
        local lock=ctx.manual_lock_meta[which]
        if lock and ctx.manual_locks and ctx.manual_locks[which] then
            local elapsed=t-lock.started
            local active=false
            local seen=false
            if not lock.persistent then
                local team=SWAT_AUTOPILOT_153_ROLES.team_members(ctx,which)
                for _,sw in ipairs(team) do
                    if valid(sw.ctl) then
                        local ok,activity=pcall(function() return sw.ctl.CurrentActivity end)
                        if ok and valid(activity) then
                            local okname,fullname=pcall(function() return activity:GetFullName() end)
                            local n=okname and tostring(fullname):lower() or ''
                            local work=n:find('move',1,true) or n:find('breach',1,true)
                                or n:find('secure',1,true) or n:find('arrest',1,true)
                                or n:find('stack',1,true) or n:find('report',1,true)
                                or n:find('collect',1,true) or n:find('search',1,true)
                            if work then
                                seen=true
                                local okdone,done=pcall(function() return activity:IsActivityComplete() end)
                                if not(okdone and done==true) then active=true end
                            end
                        end
                    end
                end
                if seen then lock.observed=true; lock.last_active=t end
            end
            local reason=nil
            if lock.persistent and elapsed>=SWAT_AUTOPILOT_156_CAPTAIN.MODE2_PERSISTENT_S then
                reason='persistent 30s lease expired'
            elseif not lock.persistent and lock.observed and not active
                and elapsed>=SWAT_AUTOPILOT_156_CAPTAIN.MODE2_START_GRACE_S then
                reason='captain activity completed'
            elseif not lock.persistent and not lock.observed
                and elapsed>=SWAT_AUTOPILOT_156_CAPTAIN.MODE2_NO_ACTIVITY_S then
                reason='captain order did not start activity'
            elseif elapsed>=SWAT_AUTOPILOT_156_CAPTAIN.MODE2_MAX_WAIT_S then
                reason='captain order max lease expired'
            end
            if reason then
                ctx.manual_locks[which]=nil
                ctx.manual_lock_meta[which]=nil
                ctx[(which=='red') and 'red_replan_after' or 'blue_replan_after']=t+2
                log('[CAPTAIN][MODE2_RESUME] '..which..' '..tostring(lock.method)..' '..reason)
            end
        end
    end
end
function SWAT_AUTOPILOT_156_CAPTAIN.hook_location(param)
    if not param then return nil end
    local ok,value=pcall(function() return param:get() end)
    if not ok then return nil end
    local ok2,pos=pcall(function()
        local x,y,z=tonumber(value.X),tonumber(value.Y),tonumber(value.Z)
        if not x or not y or not z then return nil end
        return {X=x,Y=y,Z=z}
    end)
    return ok2 and pos or nil
end
function SWAT_AUTOPILOT_156_CAPTAIN.rewrite_native_team(param,expected)
    if not param then return false,'missing team argument' end
    local ok,err=pcall(function() param:set(expected) end)
    if not ok then return false,tostring(err) end
    -- The value is written into the native UFunction's input buffer; the
    -- original command runs with the replacement team after this prehook.
    return true,nil
end
function decode_team(param)
    if param==nil then return nil end
    local ok,v=pcall(function() return param:get() end)
    if ok then param=v end
    if type(param)=="number" then return param end
    if type(param)=="table" then
        for k,v in pairs(param) do
            if type(v)=="number" and tostring(k):upper():find("TT_",1,true) then return v end
        end
    end
    local n=tonumber(param)
    if n then return n end
    local s=tostring(param):upper()
    if s:find("SQUAD",1,true) or s:find("GOLD",1,true) then return TEAM_SQUAD end
    if split_roles() and s:find("RED",1,true) then return TEAM_RED end
    if split_roles() and s:find("BLUE",1,true) then return TEAM_BLUE end
    return nil -- conservative: unknown manual command pauses both teams
end
function monitor_captain_commands()
    -- Exact positions from the user's ReadyOrNot.lua SDK dump. To reduce
    -- native-hook crash surface, keep a small set of common command hooks.
    -- Optional wider coverage can be enabled only after stable game testing.
    local team_param={
        GiveMoveCommand=1, GiveSearchAndSecureCommand=1,
        GiveFallInCommand=1, GiveHoldCommand=1, GiveCoverAreaCommand=1,
        GiveDropChemlightAtLocation=1, GiveDeployShield=1,
        GiveDeployGrenadeAtLocation=1,
        GiveBreachAndClearCommand=3,
        GiveStackUpCommand=2, GiveScanDoorCommand=2, GiveRestrainCommand=2,
        GiveReportTargetCommand=2, GiveCollectEvidenceCommand=2,
        GiveWedgeDoorCommand=2, GiveRemoveWedgeCommand=2,
        GivePickLockCommand=2, GiveOpenDoorCommand=2, GiveCloseDoorCommand=2,
        GiveDisarmTrapOnDoorCommand=2, GiveDisarmStandaloneTrapCommand=2,
        GiveDeployNonLethalItemAtTargetCommand=2,
        GiveCheckForTrapsCommand=2, GiveCheckForContactsCommand=2,
    }
    if SWAT_AUTOPILOT_SAFE_HOOK_PROFILE then
        local essential={
            GiveMoveCommand=true, GiveSearchAndSecureCommand=true,
            GiveFallInCommand=true, GiveHoldCommand=true, GiveCoverAreaCommand=true,
            GiveBreachAndClearCommand=true, GiveStackUpCommand=true,
            GiveRestrainCommand=true, GiveOpenDoorCommand=true,
            GiveReportTargetCommand=true, GiveCollectEvidenceCommand=true,
        }
        for method in pairs(team_param) do
            if not essential[method] then team_param[method]=nil end
        end
    end
    local registered=0
    for method,index in pairs(team_param) do
        local path='/Script/ReadyOrNot.SWATManager:'..method
        local ok,pre_id=pcall(RegisterHook,path,function(self,...)
            if own_command_depth>0 or not enabled or mode==MODE_FULL_AUTO or not current then return end
            local okself,source=pcall(function() return self:get() end)
            if okself and valid(source) and valid(current.mgr) then
                local oka,a=pcall(function() return tostring(source:GetFullName()) end)
                local okb,b=pcall(function() return tostring(current.mgr:GetFullName()) end)
                if oka and okb and a~=b then return end
            end
            local arguments={...}
            local requested=decode_team(arguments[index])
            if mode==MODE_DEFAULT and split_roles() then
                if requested==TEAM_SQUAD or requested==TEAM_RED then
                    local success,reason=SWAT_AUTOPILOT_156_CAPTAIN.rewrite_native_team(arguments[index],TEAM_BLUE)
                    if not success then
                        log('[CAPTAIN][WARN] routing '..method..' to BLUE FAILED ('..tostring(reason)..
                            '); RED may receive native manual command; no unsafe cancellation attempted')
                        return
                    end
                    log('[CAPTAIN][ROUTE] '..method..' '..tostring(requested)..' -> BLUE ('..tostring(TEAM_BLUE)..')')
                elseif requested~=TEAM_BLUE then
                    log('[CAPTAIN][WARN] team unknown for '..method..'; RED isolation cannot be guaranteed')
                    return
                end
                local location=nil
                if method=='GiveMoveCommand' or method=='GiveSearchAndSecureCommand'
                    or method=='GiveCoverAreaCommand' then
                    location=SWAT_AUTOPILOT_156_CAPTAIN.hook_location(arguments[2])
                elseif method=='GiveBreachAndClearCommand' then
                    location=SWAT_AUTOPILOT_156_CAPTAIN.hook_location(arguments[4])
                elseif method=='GiveStackUpCommand' or method=='GiveRestrainCommand'
                    or method=='GiveOpenDoorCommand' then
                    location=SWAT_AUTOPILOT_156_CAPTAIN.hook_location(arguments[3])
                end
                captain_lock(current,requested,method,location)
            else
                captain_lock(current,requested,method)
            end
        end)
        if ok and pre_id~=nil then registered=registered+1 end
    end
    log('[CAPTAIN] captain command hooks='..registered..' (safe profile='..
        tostring(SWAT_AUTOPILOT_SAFE_HOOK_PROFILE)..'); mode1 GOLD/RED rerouted to BLUE; mode2 retains captain locks')
end


end
