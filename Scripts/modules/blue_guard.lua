-- SWAT Autopilot v1.5.21 / blue_guard
-- Factory installed into a private shared mod environment.
return function(state)
    local _ENV = state
-- ---------------------------------------------------------------- independent BLUE autonomous tasking (modes 2 and 3)
-- Red/Blue only; GOLD fallback is handled once by the RED planner. Neither
-- branch issues a direct report/evidence RPC: native SearchAndSecure does it.
function blue_auto_dispatch(ctx,t)
    if not enabled or mode==MODE_DEFAULT or mode==MODE_OFF or not split_roles()
        or role_blocked(ctx,"blue") or not ctx or not ctx.auto_on or ctx.phase~="auto" then return false end
    if t-(ctx.blue_auto_scan_t or -1e9)<SMART_SCAN_S then return false end
    ctx.blue_auto_scan_t=t
    ctx.smart_attempts=ctx.smart_attempts or {}
    ctx.smart_visited=ctx.smart_visited or {}
    local score=score_snapshot(ctx)
    scan_world(ctx,t)
    if current_task_result(ctx,t,score,"guard_task") then return false end
    if t-((ctx.team_activity_t or {}).blue or -1e9)<SMART_ACTIVITY_GRACE_S then return false end
    if t<(ctx.blue_replan_after or -1e9) then return false end
    local origin=command_origin(ctx,"blue")
    if not origin then return false end
    local target,pending=SWAT_AUTOPILOT_1518_AFTERMATH.pick(ctx,origin,t,'smart_task')
    if not target and SWAT_AUTOPILOT_1518_AFTERMATH.hold(ctx,pending,t,'smart_task') then return false end
    if not target then target=closest_target(ctx,origin,ctx.smart_people,t,"smart_task") end
    if not target then target=closest_target(ctx,origin,ctx.smart_restrain,t,"smart_task") end
    if not target then target=closest_target(ctx,origin,ctx.smart_evidence,t,"smart_task") end
    if target and target.kind~='door' and not target.aftermath
        and dist(origin,target.pos)>SWAT_AUTOPILOT_SWEEP_CFG.remote_objective_prefer_door then
        local doorway=closest_room(ctx,origin,t,"smart_task")
        if doorway and dist(origin,doorway.pos)+300<dist(origin,target.pos) then target=doorway end
    end
    if not target then target=closest_room(ctx,origin,t,"smart_task") end
    if not target and (score.ep and score.ep>0 or score.rp and score.rp>0) then
        target=probe_nearby(ctx,origin,t)
        if target and ctx.smart_task and ctx.smart_task.id==target.id then target=nil end
    end
    if target then
        if target.kind=='report' or target.kind=='evidence' or target.kind=='restrain' then
            smartlog('[PRIORITY][BLUE] '..target.kind..' '..tostring(target.label))
        end
        return issue_task(ctx,target,t,score,team_guard(),"guard_task")
    end
    return false
end

-- Release BLUE's manual override only after the actual BLUE activity ends.
-- This deliberately polls existing CurrentActivity data instead of adding a
-- global activity-finish native hook (past builds had UE4SS hook crashes).
function SWAT_AUTOPILOT_156_CAPTAIN.release_blue_manual(ctx,t,reason)
    if not ctx.blue_manual then return false end
    local m=ctx.blue_manual
    ctx.blue_manual=nil
    ctx.manual_locks=ctx.manual_locks or {}
    ctx.manual_locks.blue=nil
    ctx.guard_task=nil
    ctx.guard_last_order=nil
    ctx.guard_last_scan=nil
    ctx.guard_last_task=nil
    ctx.blue_replan_after=nil
    log('[CAPTAIN][BLUE_RESUME] '..m.method..' '..reason..'; restore escort + nearby people/evidence')
    return true
end
function SWAT_AUTOPILOT_156_CAPTAIN.blue_manual_watch(ctx,t)
    if mode~=MODE_DEFAULT or not ctx or not ctx.blue_manual then return false end
    local m=ctx.blue_manual
    local elapsed=t-m.started
    if m.persistent then
        -- Hold and CoverArea have no natural completion. Honour them for at most
        -- 30 GAME seconds, then restore BLUE escort + captain-local aftermath.
        -- A subsequent external order starts a fresh 30-second window.
        local limit=SWAT_AUTOPILOT_156_CAPTAIN.BLUE_MANUAL_PERSISTENT_TIMEOUT_S
        if elapsed>=limit then
            return SWAT_AUTOPILOT_156_CAPTAIN.release_blue_manual(ctx,t,
                string.format('persistent Hold/CoverArea limit reached (%.0fs)',limit))
        end
        return true
    end
    local members=SWAT_AUTOPILOT_153_ROLES.team_members(ctx,'blue')
    local active,observed,total,at_goal=0,m.observed and 1 or 0,0,0
    for _,sw in ipairs(members) do
        if valid(sw.ctl) then
            local ok,a=pcall(function() return sw.ctl.CurrentActivity end)
            if ok and valid(a) then
                local text=name(a):lower()
                local is_work=text:find('move',1,true) or text:find('stack',1,true)
                    or text:find('breach',1,true) or text:find('door',1,true)
                    or text:find('arrest',1,true) or text:find('restrain',1,true)
                    or text:find('search',1,true) or text:find('report',1,true)
                    or text:find('collect',1,true) or text:find('evidence',1,true)
                    or text:find('secure',1,true)
                if is_work then
                    local done=false
                    pcall(function() done=(a:IsActivityComplete()==true) end)
                    if not done then active=active+1 end
                end
            end
        end
        if m.move_target then
            local p=loc(sw.pawn)
            if p then
                total=total+1
                if dist(p,m.move_target)<=SWAT_AUTOPILOT_156_CAPTAIN.BLUE_MANUAL_POSITION_RADIUS then at_goal=at_goal+1 end
            end
        end
    end
    if m.method=='GiveFallInCommand' then
        local captain=valid(ctx.pc) and loc(ctx.pc.Pawn) or nil
        if captain then
            local nearby=0
            for _,sw in ipairs(members) do
                local p=loc(sw.pawn)
                if p and dist(p,captain)<=GUARD_REJOIN_RADIUS then nearby=nearby+1 end
            end
            if elapsed>=SWAT_AUTOPILOT_156_CAPTAIN.BLUE_MANUAL_START_GRACE_S and #members>0 and nearby>=math.min(2,#members) then
                return SWAT_AUTOPILOT_156_CAPTAIN.release_blue_manual(ctx,t,'fall-in completed near captain')
            end
        end
    end
    if m.method=='GiveMoveCommand' and m.move_target and elapsed>=SWAT_AUTOPILOT_156_CAPTAIN.BLUE_MANUAL_START_GRACE_S
        and total>0 and at_goal>=math.min(2,total) and active==0 then
        return SWAT_AUTOPILOT_156_CAPTAIN.release_blue_manual(ctx,t,'move destination reached')
    end
    if elapsed>=SWAT_AUTOPILOT_156_CAPTAIN.BLUE_MANUAL_START_GRACE_S and observed>0 and active==0
        and t-(m.last_active_t or m.last_signal or m.started)>=SWAT_AUTOPILOT_156_CAPTAIN.BLUE_MANUAL_QUIET_S then
        return SWAT_AUTOPILOT_156_CAPTAIN.release_blue_manual(ctx,t,'observed BLUE native activity finished')
    end
    -- If the game refused the manual command, it must not suppress escort
    -- permanently. Never interpret a submitted command as accepted without
    -- seeing an actual AI activity or destination arrival.
    if not m.observed and elapsed>=SWAT_AUTOPILOT_156_CAPTAIN.BLUE_MANUAL_START_TIMEOUT_S then
        return SWAT_AUTOPILOT_156_CAPTAIN.release_blue_manual(ctx,t,'no native BLUE activity detected (timeout)')
    end
    if elapsed>=SWAT_AUTOPILOT_156_CAPTAIN.BLUE_MANUAL_MAX_S and active==0 then
        return SWAT_AUTOPILOT_156_CAPTAIN.release_blue_manual(ctx,t,'safe maximum wait elapsed with no active work')
    end
    return true
end

-- ---------------------------------------------------------------- BLUE escort / aftermath element
-- One team follows and covers the player, only working on safe, local people
-- and evidence. The game owns combat, ROE, arrests and actual interactions.
-- A team-level SearchAndSecure may temporarily use both BLUE operators;
-- this script does not promise a continuously firing individual bodyguard.
function is_guard_clearly_busy(ctx,t)
    -- A RED clearing activity must never freeze BLUE escort, and the reverse
    -- also holds. If the runtime does not report a team for this controller,
    -- task ownership/cooldown are safer than a global last-activity lock.
    return t-((ctx.team_activity_t or {}).blue or -1e9)<SMART_ACTIVITY_GRACE_S
end
function guard_rejoin(ctx,t,protective)
    if role_blocked(ctx,'blue') or not split_roles() then return false end
    if ctx.guard_task and not protective then return false end
    if is_guard_clearly_busy(ctx,t) and not protective then return false end
    local player_pos=valid(ctx.pc) and loc(ctx.pc.Pawn) or nil
    if not player_pos or not valid(ctx.mgr) then return false end
    local blue=team_guard()
    if not blue then return false end
    local members=SWAT_AUTOPILOT_153_ROLES.team_members(ctx,'blue')
    if #members==0 then return false end
    local nearby,faraway=0,0
    for _,sw in ipairs(members) do
        local p=loc(sw.pawn)
        if p then
            local d=dist(p,player_pos)
            if d<=GUARD_REJOIN_RADIUS then nearby=nearby+1 end
            if d>GUARD_REJOIN_RADIUS then faraway=faraway+1 end
        end
    end
    local elapsed=t-(ctx.guard_last_order or -1e9)
    local moved=ctx.guard_last_anchor and dist(player_pos,ctx.guard_last_anchor) or math.huge
    -- Do not keep a static 'nearby >= 2' latch forever. Re-follow when the
    -- leader moves or any BLUE soldier drifts beyond escort radius.
    local needs_follow=(not ctx.guard_last_order) or faraway>0 or moved>=300
    if not needs_follow then return false end
    local interval=protective and 4 or GUARD_REISSUE_S
    if elapsed<interval then return false end
    local ok,err=false,nil
    for _,method in ipairs({'GiveFallInCommand','GiveFallinCommand'}) do
        ok,err=own_order(function()
            local fn=ctx.mgr[method]
            if not fn then error('native fall-in unavailable') end
            fn(ctx.mgr,blue,0)
        end)
        if ok then break end
    end
    if not ok then
        ok,err=own_order(function() ctx.mgr:GiveMoveCommand(blue,player_pos) end)
    end
    ctx.guard_last_order=t
    ctx.guard_last_anchor={X=player_pos.X,Y=player_pos.Y,Z=player_pos.Z}
    if ok then
        smartlog(protective and '[BLUE][DYNAMIC] moving escort while protecting captain (native ROE handles threats)'
            or '[BLUE][DYNAMIC] escort refreshed after captain/element drift')
    else
        smartlog('[BLUE] dynamic follow unavailable: '..tostring(err))
    end
    return ok
end
-- BLUE priority zero: immediately defend the captain when damage is observed.
-- We NEVER call character Kill(), set health, or issue a fabricated fire order.
-- SWATManager has CoverArea/FallIn but no verified force-attack interface;
-- combat and surrender recognition are the responsibility of native AI ROE.
SWAT_AUTOPILOT_158_GUARD = { CHECK_S=3, HOLD_S=14, REISSUE_S=8, LOOK_RADIUS=2600, COVER_OFFSET=380 }
function SWAT_AUTOPILOT_158_GUARD.blue_recent_damage(ctx,t)
    local pawn=valid(ctx.pc) and ctx.pc.Pawn or nil
    if not valid(pawn) then return false end
    local hit=false
    local ok,v=pcall(function() return pawn:HasRecentlyTakenDamage(3.5) end)
    if ok and v==true then hit=true end
    local hp_ok,hp=pcall(function() return pawn:GetCurrentHealth() end)
    if hp_ok and type(hp)=='number' and hp>=0 then
        if ctx.blue_guard_hp and hp<ctx.blue_guard_hp-0.5 then hit=true end
        ctx.blue_guard_hp=hp
    end
    if hit then ctx.blue_last_damage_t=t end
    return hit
end

-- Removed blue_find_attacker_tracking_captain and its uncalled threat
-- helper: they had no call sites, performed extra reflected targeting reads,
-- and were unrelated to HP-based captain protection.
SWAT_AUTOPILOT_158_GUARD.HOLD_S=8
function SWAT_AUTOPILOT_158_GUARD.blue_protect_captain(ctx,t)
    if not (enabled and mode==MODE_DEFAULT and split_roles() and ctx.auto_on
        and ctx.phase=='auto' and valid(ctx.pc) and valid(ctx.pc.Pawn) and valid(ctx.mgr)) then return false end
    if t-(ctx.blue_guard_scan_t or -1e9)<SWAT_AUTOPILOT_158_GUARD.CHECK_S then
        return (ctx.blue_protect_until or -1e9)>t
    end
    ctx.blue_guard_scan_t=t
    local hit=SWAT_AUTOPILOT_158_GUARD.blue_recent_damage(ctx,t)
    if hit then
        local was_protecting=(ctx.blue_protect_until or -1e9)>t
        ctx.blue_protect_until=t+SWAT_AUTOPILOT_158_GUARD.HOLD_S
        ctx.guard_task=nil
        ctx.manual_locks=ctx.manual_locks or {}
        if ctx.manual_locks.blue or ctx.blue_manual then
            ctx.manual_locks.blue=nil; ctx.blue_manual=nil
            log('[BLUE][PROTECT] captain hit, interrupt BLUE manual work')
        end
        if not was_protecting then
            -- A static CoverArea order can pin the squad to the old location.
            -- Clear its anchor once so the next BLUE watchdog tick issues
            -- a dynamic FallIn order even if officers already look nearby.
            ctx.guard_last_order=nil; ctx.guard_last_anchor=nil
        end
        if not ctx.blue_protect_log_t or t-ctx.blue_protect_log_t>=6 then
            ctx.blue_protect_log_t=t
            log('[BLUE][PROTECT] damage detected; BLUE will stay mobile with captain; native AI handles threats and surrender')
        end
    elseif ctx.blue_protect_until and t>=ctx.blue_protect_until then
        ctx.blue_protect_until=nil
        ctx.guard_last_scan=nil
        log('[BLUE][PROTECT] protection grace ended; dynamic escort and nearby objectives resumed')
    end
    return (ctx.blue_protect_until or -1e9)>t
end
function guard_dispatch(ctx,t)
    if not enabled or not split_roles() or role_blocked(ctx,"blue") then return false end
    if not ctx or not ctx.auto_on or ctx.phase~="auto" then return false end
    if t-(ctx.guard_last_scan or -1e9)<GUARD_SCAN_S then return false end
    ctx.guard_last_scan=t
    ctx.smart_attempts=ctx.smart_attempts or {}
    ctx.smart_visited=ctx.smart_visited or {}
    local player_pos=loc(ctx.pc.Pawn)
    if not player_pos then return false end
    if ctx.guard_task then
        local behind=0
        for _,sw in ipairs(SWAT_AUTOPILOT_153_ROLES.team_members(ctx,'blue')) do
            local p=loc(sw.pawn)
            if p and dist(p,player_pos)>1100 then behind=behind+1 end
        end
        if behind>0 then
            smartlog('[BLUE][DYNAMIC] captain moved away; interrupting nearby aftermath to resume escort')
            ctx.guard_task=nil
            ctx.guard_last_order=nil
            return guard_rejoin(ctx,t,true)
        end
    end
    -- Keep captain as priority even while processing evidence: do not
    -- send BLUE far across the level just to satisfy global score counts.
    local score=score_snapshot(ctx)
    scan_world(ctx,t)
    if current_task_result(ctx,t,score,"guard_task") then return false end
    if is_guard_clearly_busy(ctx,t) then return false end
    if t-(ctx.guard_last_task or -1e9)<GUARD_TASK_COOLDOWN_S then return false end
    local function safe_local(list)
        local best,d0=nil,nil
        for _,item in ipairs(list or {}) do
            local d=dist(player_pos,item.pos)
            local claimed=ctx.smart_task and ctx.smart_task.id==item.id
            if not claimed and d<=GUARD_TASK_RADIUS
                and math.abs(item.pos.Z-player_pos.Z)<=SMART_FLOOR_HEIGHT
                and attempts_ok(ctx,item.id,t) then
                if not d0 or d<d0 then best,d0=item,d end
            end
        end
        return best
    end
    -- GameMechanics may suppress ordinary evidence scoring or adjust report groups.
    -- A known safe actor stays actionable regardless of the global counters.
    local item,pending=SWAT_AUTOPILOT_1518_AFTERMATH.pick(ctx,player_pos,t,'smart_task',nil,GUARD_TASK_RADIUS)
    if not item and SWAT_AUTOPILOT_1518_AFTERMATH.hold(ctx,pending,t,'smart_task') then
        -- Keep BLUE available for captain protection and dynamic rejoin,
        -- but do not promote cuffs/evidence while reports are pending.
        return guard_rejoin(ctx,t)
    end
    if not item then item=safe_local(ctx.smart_people) end
    if not item then item=safe_local(ctx.smart_restrain) end
    if not item then item=safe_local(ctx.smart_evidence) end
    if item then
        -- Explicitly favour maintaining escort proximity over remote tasks.
        local ok=issue_task(ctx,item,t,score,team_guard(),"guard_task")
        if ok then ctx.guard_last_task=t end
        return ok
    end
    return guard_rejoin(ctx,t)
end
function guard_watch(s,ctx)
    if s~=session or ctx~=current then return end
    -- Re-arm before even validating UObjects: UE4SS wrapper failures must
    -- not permanently kill the independent BLUE watchdog.
    after(3000,function() guard_watch(s,ctx) end)
    if not validate(ctx) then return end
    if ctx.auto_on and enabled and ctx.phase=='auto' then
        local t=now()
        -- Independent BLUE heartbeat can revive a lost RED game-thread callback.
        -- Token generation ensures old callbacks cannot start a second planner.
        if t-(ctx.red_heartbeat_t or t)>12 then
            log('[SCHED][RED_WATCHDOG] no RED heartbeat for '..math.floor(t-(ctx.red_heartbeat_t or t))..'s')
            arm_red_dispatch(ctx,'BLUE watchdog')
        end
    end
    local protecting=false
    if enabled and mode==MODE_DEFAULT and split_roles() then
        local t=now()
        local ok,err=xpcall(function() protecting=SWAT_AUTOPILOT_158_GUARD.blue_protect_captain(ctx,t) end,debug.traceback)
        if not ok then log('[SCHED][BLUE_PROTECT_ERROR] '..tostring(err)) end
    end
    if enabled and split_roles() and not protecting then
        local t=now()
        local ok,err=xpcall(function()
            if mode==MODE_DEFAULT then SWAT_AUTOPILOT_156_CAPTAIN.blue_manual_watch(ctx,t)
            elseif mode==MODE_TEAM_AUTO then SWAT_AUTOPILOT_156_CAPTAIN.tick_mode2_locks(ctx,t) end
        end,debug.traceback)
        if not ok then log('[SCHED][BLUE_LOCK_ERROR] '..tostring(err)) end
    end
    if enabled and split_roles() and protecting then
        local t=now()
        local ok,err=xpcall(function() guard_rejoin(ctx,t,true) end,debug.traceback)
        if not ok then log('[SCHED][BLUE_ESCORT_ERROR] '..tostring(err)) end
    elseif enabled and split_roles() and not role_blocked(ctx,"blue") then
        local t=now()
        local ok,err=xpcall(function()
            if mode==MODE_DEFAULT then
                if ctx.auto_on then guard_dispatch(ctx,t) else guard_rejoin(ctx,t) end
            elseif ctx.auto_on then
                blue_auto_dispatch(ctx,t)
            end
        end,debug.traceback)
        if not ok then log('[SCHED][BLUE_ERROR] '..tostring(err)) end
    end
end

-- runs the WHOLE time the autopilot is on: if nobody moves and nobody starts any activity for STALL_S,
-- the squad is ordered to walk to the leader. Everybody moves again, then the AI takes over by itself.

end
