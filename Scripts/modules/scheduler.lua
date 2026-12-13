-- SWAT Autopilot v1.5.21 / scheduler
-- Factory installed into a private shared mod environment.
return function(state)
    local _ENV = state
function watch_stall(s, ctx, token)
    if s~=session or ctx~=current or ctx.stall_token~=token or not ctx.auto_on or not enabled then return end
    -- CRITICAL: schedule the next tick BEFORE UObject/native operations.
    -- A thrown Lua/UE4SS wrapper error must not silently strand this team.
    after(TICK_MS,function() watch_stall(s,ctx,token) end)
    ctx.red_heartbeat_t=now()
    if not validate(ctx) or not name(ctx.pc.Pawn):find("^BasePlayer") then return end
    local t=now()
    if mode==MODE_TEAM_AUTO then
        local ok,err=xpcall(function() SWAT_AUTOPILOT_156_CAPTAIN.tick_mode2_locks(ctx,t) end,debug.traceback)
        if not ok then log('[SCHED][LOCK_ERROR] '..tostring(err)) end
    end
    -- Mode 1 BLUE manual work is watched ONLY by the independent BLUE loop;
    -- errors there must never prevent autonomous RED from clearing/reporting.
    local sn=ctx.stall_snap
    -- Planner owns order pacing; it can issue a safe task before the squad
    -- becomes fully stuck. Active native tasks have their own timeout/grace.
    local sent=false
    local ok_red,red_err=xpcall(function() sent=smart_dispatch(ctx,t,false) end,debug.traceback)
    if not ok_red then
        ctx.red_error_count=(ctx.red_error_count or 0)+1
        log('[SCHED][RED_ERROR] # '..ctx.red_error_count..' '..tostring(red_err))
        -- Discard stale native task state after repeated failures, not the entire scheduler.
        if ctx.red_error_count>=2 then
            ctx.smart_task=nil
            ctx.smart_scan_t=nil
            ctx.red_replan_after=t+3
            ctx.red_error_count=0
            log('[SCHED] RED task state cleared; loop will continue')
        end
    else
        ctx.red_error_count=0
    end
    -- BLUE has its own watcher. Never couple its native operations to RED's tick.

    if not sn then
        ctx.stall_snap={t=t,pos=snapshot(ctx)}
    elseif t-sn.t>=STALL_S then
        local moved=count_moved(ctx,sn.pos)
        local activity=(ctx.smart_last_meaningful_activity or 0)>sn.t
        local idle=moved==0 and not activity
        -- Unlike v1.0, DO NOT endlessly send a move-to-leader command.
        if idle and not sent and not ctx.smart_task then
            ctx.smart_hold_n=(ctx.smart_hold_n or 0)+1
            if ctx.smart_hold_n==1 or ctx.smart_hold_n%8==0 then
                smartlog("squad idle; no safe task chosen, holding rather than overriding native AI (#"..ctx.smart_hold_n..")")
            end
        else
            ctx.smart_hold_n=0
        end
        ctx.stall_snap={t=t,pos=snapshot(ctx)}
    end
end

-- Removed v1.0 watch_auto: its first active-mode guard returned before the
-- later `if not ctx.auto_on` guard, so it never performed recovery. The RED
-- task scheduler and its independent watchdog remain the only recovery owners.

function follow(s, ctx)
    if s ~= session then return end
    if not validate(ctx) then log("mission over or state lost: follow-up stopped") return end
    if not name(ctx.pc.Pawn):find("^BasePlayer") then log("player dead: follow-up stopped") return end

    if not enabled or role_blocked(ctx,"red") then -- captain overrides scripted RED entry until F8 reset
        after(TICK_MS, function() follow(s, ctx) end)
        return
    end

    if ctx.phase == "walk" then
        local d = mean_distance(ctx, ctx.point)
        if d <= ARRIVAL_RADIUS and now() - (ctx.count_t or 0) >= 6 then   -- wait until the SWAT count is stable
            log("in front of the door -> entry scenario")
            ctx.phase = "entry"
            ctx.entry_started_t=now()
            launch_scenario(ctx)
        elseif d > ARRIVAL_RADIUS and now() - ctx.ref_t >= WINDOW_S then
            if d > ctx.ref_d - MIN_PROGRESS then
                log("stuck while walking -> autopilot directly")
                start_auto(ctx)
                ctx.phase = "auto"
                return
            end
            ctx.ref_d, ctx.ref_t = d, now()
        end

    elseif ctx.phase == "entry" then
        if ctx.entry_started_t and now()-ctx.entry_started_t>=34 then
            log("[RED] initial entry timeout (34s) -> independent room planner; BLUE escort does not hold RED")
            start_auto(ctx)
            return
        end
        local open = door_open(ctx.door)
        if not open and ctx.rescue then   -- the door closed again: rescue abandoned
            ctx.rescue, ctx.open_t = nil, nil
        end

        if open then
            if not ctx.open_t then
                ctx.open_t = now()
                log("door open")
            end
            if mean_depth(ctx) >= ENTRY_DEPTH then
                log("SWAT inside -> autopilot")
                start_auto(ctx)
                return
            end
            if ctx.rescue then
                if continue_rescue(ctx) then return end
            elseif now() - math.max(ctx.open_t, ctx.prog_t or 0) >= FORCED_ENTRY_S then
                if start_rescue(ctx) then return end
            end

        elseif ctx.resume_t then
            -- "move to" given in front of the door: wait, then ask for the same scenario again
            if now() >= ctx.resume_t then
                ctx.resume_t = nil
                launch_scenario(ctx, true)
            end

        elseif not ctx.activity and ctx.cur and now() - ctx.t0 >= REFUSAL_S then
            -- the game ignored the order (no entry activity): remember it for this door
            ctx.refused_gi[ctx.cur.key] = true
            ctx.refused[ctx.cur.t] = (ctx.refused[ctx.cur.t] or 0) + 1
            log("order refused by the game: " .. ctx.cur.t .. " -> another scenario")
            launch_scenario(ctx)

        elseif ctx.activity then
            -- C2 placed = progress (the charge waits before blowing)
            local c2 = false
            pcall(function() c2 = ctx.door:IsC2Placed() == true end)
            if c2 then ctx.prog_t, ctx.prog_name = now(), "C2 placed" end
            if now() - (ctx.prog_t or ctx.t0) >= ENTRY_WINDOW_S then
                ctx.entry_stucks = (ctx.entry_stucks or 0) + 1
                dump_swats(ctx, "entry stuck #" .. ctx.entry_stucks)
                if ctx.entry_stucks >= ENTRY_STUCK_MAX then
                    log("entry stuck " .. ctx.entry_stucks .. " times -> autopilot directly")
                    start_auto(ctx)
                    ctx.phase = "auto"
                    return
                end
                log("entry stuck (last activity: " .. tostring(ctx.prog_name) .. ") -> move to the door, same scenario")
                own_order(function() ctx.mgr:GiveMoveCommand(team_sweep(), ctx.point) end)
                ctx.resume_t = now() + RESUME_S
            end
        end
    end

    after(TICK_MS, function() follow(s, ctx) end)
end

-- start_mission is declared later; forward bind so F8 works in a mission
-- that started while Mode 4 (OFF) was selected.
start_mission = nil

-- ---------------------------------------------------------------- F8: four-state finite state machine
-- OFF disables this script's command dispatch; previously issued native game
-- commands may still finish. It never disables the game's ordinary SWAT AI.
function toggle()
    local previous=mode
    mode=(mode % 4)+1
    enabled=(mode~=MODE_OFF)
    local ctx=current
    -- Game state can be missing in briefing/lobby, but F8 still selects the
    -- next desired mode. The selection persists when a mission begins.
    if ctx and validate(ctx) and name(ctx.pc.Pawn):find("^BasePlayer") then
        -- Do not allow an active autonomous task to leak between policies.
        ctx.smart_task=nil
        ctx.guard_task=nil
        ctx.blue_manual=nil
        ctx.manual_lock_meta={}
        if mode==MODE_DEFAULT then
            ctx.manual_locks={}  -- mode1 RED never carries a stale mode2 lock
            ctx.manual_message=nil
        end
        ctx.smart_scan_t=nil
        ctx.blue_auto_scan_t=nil
        ctx.guard_last_scan=nil
        ctx.smart_no_target_logged=nil
        ctx.red_extended_log_t=nil
        ctx.team_activity_t={}
        ctx.red_replan_after=nil; ctx.blue_replan_after=nil
        ctx.smart_world_t=nil
        ctx.smart_doors_t=nil
        ctx.guard_last_task=nil
        ctx.guard_last_order=nil
        ctx.guard_last_anchor=nil
        ctx.blue_protect_until=nil
        ctx.mission_completion_since=nil
        ctx.mission_completion_logged=nil
        if mode==MODE_OFF then
            if ctx.auto_on then
                ctx.resume_auto=true
                cancel_auto(ctx)
            end
            -- No extra move/fall-in command: mode 4 leaves player orders intact.
        else
            -- Mode 3 explicitly disregards captain-command locks; switching
            -- back on from OFF resets old, now-stale manual locks.
            if mode==MODE_FULL_AUTO or previous==MODE_OFF then
                ctx.manual_locks={}
                ctx.manual_message=nil
            end
            if ctx.resume_auto then
                ctx.resume_auto=false
                start_auto(ctx)
            else
                -- Even a still-active mode-to-mode switch repairs a lost RED loop.
                -- No duplicate chain: arm_red_dispatch increments stall_token.
                if ctx.auto_on and ctx.phase=='auto' then
                    arm_red_dispatch(ctx,'F8 mode switch')
                end
                -- The original entry/rescue timers must be rebased so changing
                -- modes cannot accidentally trigger a false stuck diagnosis.
                local t=now()
                ctx.ref_d,ctx.ref_t=mean_distance(ctx,ctx.point),t
                ctx.t0,ctx.prog_t=t,t
                if ctx.open_t then ctx.open_t=t end
                if ctx.resume_t then ctx.resume_t=t+RESUME_S end
                if ctx.rescue then ctx.rescue.t=t end
            end
            if mode~=MODE_DEFAULT and split_roles() and ctx.phase=="walk" then
                -- In modes 2/3 both elements participate in reaching the entry;
                -- the RED entry choreography remains the single breach owner.
                own_order(function() ctx.mgr:GiveMoveCommand(team_guard(),ctx.point) end)
            end
        end
    elseif enabled and previous==MODE_OFF and current==nil and session>0 then
        -- Game already began while mode 4 was selected; arrange first entry.
        local s=session
        after(350,function() start_mission(s) end)
    end
    notify_mode()
end

-- ---------------------------------------------------------------- SWAT activities
-- Follows what the SWATs really start: entry launched, progress, FallIn loops.
function watch_activities()
    local ok, err = pcall(function()
        RegisterHook("/Script/ReadyOrNot.SWATManager:OnActivityStarted", function(_, a, c)
            if not current then return end
            local act, ctl = "?", "?"
            pcall(function() act = name(a:get()); ctl = name(c:get()) end)

            if act:find("^TeamFallinActivity") then
                current.fallin_n = (current.fallin_n or 0) + 1
                return
            end
            if not ctl:find("SWAT") or act:find("^DuelingCombatMove") then return end
            current.last_act = current.last_act or {}
            current.last_act[ctl] = { act = act, t = now() }
            local activity_team=nil
            -- Existing OnActivityStarted hook; no additional native hooks.
            for _,sw in ipairs(current.swats or {}) do
                if name(sw.ctl)==ctl then
                    activity_team=SWAT_AUTOPILOT_153_ROLES.swat_role(sw)
                    break
                end
            end
            local meaningful=act:find("Breach") or act:find("Door") or act:find("Secure")
                or act:find("Evidence") or act:find("Report") or act:find("Arrest")
                or act:find("Search") or act:find("Collect")
            if activity_team then
                SWAT_AUTOPILOT_1516_COMMAND.activity(current,activity_team,act,now())
            end
            if meaningful then
                current.smart_last_meaningful_activity=now() -- diagnostics only
                if activity_team then
                    current.team_activity_t=current.team_activity_t or {}
                    current.team_activity_t[activity_team]=now()
                end
            end
            if activity_team=='blue' and current.blue_manual and mode==MODE_DEFAULT then
                local m=current.blue_manual
                local started=now()
                if started>=m.started then
                    local command_activity=meaningful or act:find('Move',1,true)
                        or act:find('Stack',1,true) or act:find('Fallin',1,true)
                    if command_activity then
                        m.observed=true
                        m.last_active_t=started
                        m.last_signal=started
                    end
                end
            end
            -- Only RED's activities extend its initial breach deadlines.
            local owns_red=(not split_roles()) or activity_team=="red"
            if owns_red then
                if act:find("^TeamBreachAndClear") or act:find("DoorActivity")
                    or act:find("^Breach") or act:find("Stack") then
                    current.activity=true
                end
                if not act:find("^MoveToActivity") then
                    current.prog_t=now()
                    current.prog_name=act
                end
            end
        end)
    end)
    if not ok then print("[" .. MOD_NAME .. "] OnActivityStarted hook failed: " .. tostring(err) .. "\n") end
end

-- ---------------------------------------------------------------- "wait for everybody" limiter
-- The game decides "the whole team is in position" with TeamBaseActivity:HasTeamReachedPosition.
-- With many SWATs, one straggler blocks the stack-up / the next room. After WAIT_MAX_S seconds of
-- "no", the answer is forced to "yes" so the squad goes on with the ones that are there.
function watch_waiting()
    if not HURRY_UP then return end
    local waiting = {}      -- [activity name] = time of the first "no" in a row
    local calls, forced = 0, 0
    local ok, err = pcall(function()
        RegisterHook("/Script/ReadyOrNot.TeamBaseActivity:HasTeamReachedPosition", function() end,
            function(self, tol, ret)
                local good = pcall(function()
                    -- This posthook returns an overridden Boolean to UE4SS.
                    -- Scope it to the initial scripted entry only. Never
                    -- force SearchAndSecure / report / arrest activities to
                    -- skip positioning while GameMechanics is tracking them.
                    if not (enabled and current and current.phase=="entry" and not role_blocked(current,"red")) then
                        waiting={}
                        return
                    end
                    calls = calls + 1
                    local key = name(self:get())
                    if ret:get() == true then waiting[key] = nil return end
                    local t = now()
                    waiting[key] = waiting[key] or t
                    if t - waiting[key] >= WAIT_MAX_S then
                        ret:set(true)
                        forced = forced + 1
                        if forced <= 5 or forced % 20 == 0 then
                            log("team not in position for " .. WAIT_MAX_S .. "s -> go on anyway (" .. key .. ", forced " .. forced .. "x / " .. calls .. " calls)")
                        end
                    end
                end)
                if not good then return end
            end)
    end)
    if not ok then print("[" .. MOD_NAME .. "] HasTeamReachedPosition hook failed: " .. tostring(err) .. "\n") end
end

-- ---------------------------------------------------------------- mission start
start_mission = function(s)
    if s ~= session then return end
    if current then return end
    if not enabled then
        log("[MODE] mode 4: entry automation disabled; F8 cycles back to default")
        return
    end
    discover_roles()
    local pc, mgr = player(), manager()
    local swats = swat_controllers()

    if pc and mgr and #swats > 0 then
        local list, st = entry_doors()
        if st.total > 0 then
            if #list == 0 then
                log(string.format("no entry door recognised (doors=%d, outside openings=%d) -> stopping", st.total, st.volumes))
                return
            end
            -- Prefer the outside entrance closest to the player's spawn position.
            -- The original random choice can send the squad across an inaccessible map section.
            local e = list[1]
            local origin = loc(pc.Pawn)
            if origin then
                local best_distance = dist2d(e.dl, origin)
                for _, candidate in ipairs(list) do
                    local d = dist2d(candidate.dl, origin)
                    if d < best_distance then
                        best_distance = d
                        e = candidate
                    end
                end
                log(string.format("nearest entry selected: distance %.0f UE units", best_distance))
            end
            local dx, dy = e.outside.X - e.inside.X, e.outside.Y - e.inside.Y
            local n = math.sqrt(dx * dx + dy * dy)
            if n < 1 then dx, dy, n = 1, 0, 1 end
            dx, dy = dx / n, dy / n    -- normal inside -> outside
            local point = { X = e.dl.X + dx * DOOR_DISTANCE, Y = e.dl.Y + dy * DOOR_DISTANCE, Z = e.dl.Z }

            if own_order(function() mgr:GiveMoveCommand(team_sweep(), point) end) then
                log(string.format("%d entry door(s) out of %d -> chosen: %s (%d SWAT)", #list, st.total, name(e.door), #swats))
                local ctx = {
                    pc = pc, mgr = mgr, swats = swats, door = e.door, dl = e.dl, point = point,
                    nx = -dx, ny = -dy,     -- normal outside -> inside (depth)
                    phase = "walk", ref_d = 1e12, ref_t = now(), t0 = 0,
                }
                current = ctx
                ctx.manual_locks={}
                ctx.blue_manual=nil
                if split_roles() then
                    if mode==MODE_DEFAULT then
                        log("[TEAM] mode1: RED independent (captain GOLD/RED rerouted); BLUE manual until finished, then escort + aftermath")
                    else
                        log("[TEAM] mode"..mode..": RED enters; both teams operate independently afterwards")
                        own_order(function() mgr:GiveMoveCommand(team_guard(),point) end)
                    end
                    after(1200,function() guard_watch(s,ctx) end)
                else
                    log("[TEAM] team enum unavailable: GOLD fallback; no real BLUE escort or two-team control")
                end
                -- Keep the established initial entrance routine. Once team has
                -- entered, staged planner takes over and no longer breaches remote doors.
                after(2000, function()
                    ctx.ref_d, ctx.ref_t = mean_distance(ctx, point), now()
                    follow(s, ctx)
                end)
                return
            end
        end
    end
    after(2000, function() start_mission(s) end)
end


end
