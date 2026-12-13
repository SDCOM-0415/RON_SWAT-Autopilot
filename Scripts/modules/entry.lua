-- SWAT Autopilot v1.5.21 / entry
-- Factory installed into a private shared mod environment.
return function(state)
    local _ENV = state
-- ---------------------------------------------------------------- lookups (expensive: one-shot only)
function swat_controllers()
    local res = {}
    for _, c in ipairs(FindAllOf("BP_SWAT_GOAP_Controller_C") or {}) do
        if valid(c) then
            local ok, pawn = pcall(function() return c.Pawn end)
            if ok and valid(pawn) and name(pawn):find("^CyberneticsSwat_") then
                res[#res + 1] = { ctl = c, pawn = pawn }
            end
        end
    end
    return res
end

function player()
    local pc = FindFirstOf("ReadyOrNotPlayerController")
    if not valid(pc) or not name(pc.Pawn):find("^BasePlayer") then return nil end
    return pc
end

function manager()
    local mgr = FindFirstOf("SWATManager")
    if valid(mgr) then return mgr end
    return nil
end

-- ---------------------------------------------------------------- entry doors
-- PortalVolumes with bIsOutside are the openings to the outdoors. A main door closer than
-- PORTAL_DISTANCE to one of them is an entry door. The outside is the side whose threat actor
-- is farthest from the building center.
function entry_doors()
    local list, st = {}, { total = 0, volumes = 0 }

    local volumes = {}
    for _, v in ipairs(FindAllOf("PortalVolume") or {}) do
        if valid(v) then
            local outside = false
            pcall(function() outside = v.bIsOutside == true end)
            local l = outside and loc(v)
            if l then volumes[#volumes + 1] = l end
        end
    end
    st.volumes = #volumes

    local doors, sx, sy, n = {}, 0, 0, 0
    for _, d in ipairs(FindAllOf("Door") or {}) do
        if valid(d) and not name(d):find("^Default__") then
            local ok, f, b = pcall(function() return d.FrontThreat, d.BackThreat end)
            local lf, lb = ok and valid(f) and loc(f), ok and valid(b) and loc(b)
            if lf and lb then
                sx, sy, n = sx + lf.X + lb.X, sy + lf.Y + lb.Y, n + 2
                local sub = false
                pcall(function() sub = d:IsNonMainSubdoor() == true end)
                if not sub then doors[#doors + 1] = { d = d, lf = lf, lb = lb } end
            end
        end
    end
    st.total = #doors
    if n == 0 then return list, st end
    local center = { X = sx / n, Y = sy / n }

    for _, p in ipairs(doors) do
        local dl = loc(p.d)
        if dl then
            local near = false
            for _, v in ipairs(volumes) do
                if dist2d(dl, v) <= PORTAL_DISTANCE then near = true break end
            end
            if near then
                local outside, inside = p.lb, p.lf
                if dist2d(p.lf, center) > dist2d(p.lb, center) then outside, inside = p.lf, p.lb end
                list[#list + 1] = { door = p.d, dl = dl, outside = outside, inside = inside }
            end
        end
    end
    return list, st
end

-- ---------------------------------------------------------------- entry scenarios
BREACH = { Open = 1, Move = 2, Kick = 3, Shotgun = 4, Ram = 5, C2 = 6 }   -- EDoorBreachType

W = "/Game/Blueprints/Items/WeaponsRevised/"
CLS_BREACH = {
    Shotgun = W .. "Device_870MCS_Breach.Device_870MCS_Breach_C",
    Ram = "/Game/Blueprints/Items/Pickups/EquipOnly/BP_BatteringRam.BP_BatteringRam_C",
    C2 = W .. "Device_C2_Charge.Device_C2_Charge_C",
}
CLS_ALT = {
    Shotgun = { W .. "Device_S590_Breach_v2.Device_S590_Breach_v2_C", W .. "Device_870MCS_Breach.Device_870MCS_Breach_C" },
}
GRENADES = {
    { name = "no grenade" },
    { name = "flashbang", cls = W .. "Grenade_Flashbang_V2.Grenade_Flashbang_V2_C" },
    { name = "stinger", cls = W .. "Grenade_Stinger_V2.Grenade_Stinger_V2_C" },
    { name = "CS gas", cls = W .. "Grenade_CSGas_V2.Grenade_CSGas_V2_C" },
    { name = "launcher flash", cls = W .. "Launcher_M320_Bang.Launcher_M320_Bang_C" },
    { name = "launcher stinger", cls = W .. "Launcher_M320_Stinger.Launcher_M320_Stinger_C" },
    { name = "launcher gas", cls = W .. "Launcher_M320_Gas.Launcher_M320_Gas_C" },
}

function class(path)
    if not path then return nil end
    local ok, c = pcall(StaticFindObject, path)
    if ok and valid(c) then return c end
    log("class not found: " .. path)
    return nil
end

-- CURRENT door state (open or destroyed)
function door_open(door)
    local ok, r = pcall(function() return door:IsOpen() or door:IsDoorBroken() end)
    return ok and r == true
end

-- possible opening types: door flags + what the game already refused on THIS door
function possible_types(door, refused)
    local function flag(n)
        local ok, v = pcall(function() return door[n] end)
        if ok and type(v) == "boolean" then return v end
        return true
    end
    local locked, open = false, false
    pcall(function() locked = door:IsLocked() == true end)
    pcall(function() open = door:IsOpen() == true end)
    local t = {}
    local function add(n)
        if not (refused and refused[n] and refused[n] >= 2) then t[#t + 1] = n end
    end
    if open then add("Move") return t end
    if not locked then add("Open"); add("Move") end
    if not flag("bKickAlwaysFails") then add("Kick") end
    if flag("bCanUseBSG") then add("Shotgun") end
    if flag("bCanUseRam") then add("Ram") end
    if flag("bCanUseC2") then add("C2") end
    if #t == 0 then t[1] = "Kick" end
    return t
end

-- what the SWATs ACTUALLY carry (InventoryComp.InventoryItems of each pawn)
function inventory(ctx)
    local names, total = {}, 0
    for _, sw in ipairs(ctx.swats) do
        pcall(function()
            sw.pawn.InventoryComp.InventoryItems:ForEach(function(_, e)
                local it = e
                local ok, v = pcall(function() return e:get() end)
                if ok and v ~= nil then it = v end
                local okn, n = pcall(function() return it:GetFullName() end)
                if okn and n then
                    names[#names + 1] = tostring(n)
                    total = total + 1
                end
            end)
        end)
    end
    return names, total
end

-- true if at least one SWAT carries the item; also true when the inventory is unreadable (no filtering)
function carried(inv, path)
    if inv.total == 0 then return true end
    local cls = path and path:match("%.([^%.]+)$")
    if not cls then return true end
    for _, n in ipairs(inv.names) do
        if n:find(cls, 1, true) then return true end
    end
    return false
end

-- class path to use for this opening type ("none" = no item needed, nil = nothing carried)
function carried_class(inv, t)
    local list = CLS_ALT[t] or (CLS_BREACH[t] and { CLS_BREACH[t] }) or nil
    if not list then return "none", true end
    if inv.total == 0 then return list[1], true end
    for _, path in ipairs(list) do
        if carried(inv, path) then return path, true end
    end
    return nil, false
end

function launch_scenario(ctx, replay)
    local c = replay and ctx.cur or nil      -- replay: give EXACTLY the same order again
    if not c then
        ctx.refused = ctx.refused or {}
        ctx.refused_gi = ctx.refused_gi or {}
        local names, total = inventory(ctx)
        local inv = { names = names, total = total }

        local types = {}
        ctx.paths = ctx.paths or {}
        for _, t in ipairs(possible_types(ctx.door, ctx.refused)) do
            local path, ok = carried_class(inv, t)
            if ok then types[#types + 1] = t; ctx.paths[t] = path end
        end
        if #types == 0 then types = { "Kick" } end

        local combos = {}
        for _, t in ipairs(types) do
            for gi = 1, #GRENADES do
                local key = t .. "/" .. gi
                if key ~= ctx.last and not ctx.refused_gi[key] and carried(inv, GRENADES[gi].cls) then
                    combos[#combos + 1] = { t = t, gi = gi, key = key }
                end
            end
        end
        if #combos == 0 then   -- everything was refused: start over
            ctx.refused, ctx.refused_gi, ctx.last = {}, {}, nil
            for _, t in ipairs(possible_types(ctx.door, ctx.refused)) do
                for gi = 1, #GRENADES do combos[#combos + 1] = { t = t, gi = gi, key = t .. "/" .. gi } end
            end
        end
        c = combos[math.random(#combos)]
    end

    ctx.cur = c
    ctx.last = c.key
    ctx.t0 = now()
    ctx.activity = false
    ctx.open_t = nil
    ctx.resume_t = nil
    ctx.prog_t, ctx.prog_name = now(), "(launch)"
    current = ctx

    local gren = GRENADES[c.gi]
    local style = replay and (((ctx.style or 0) + 1) % 4) or math.random(0, 3)   -- EStackUpStyle: 0 Auto, 1 Split, 2 Left, 3 Right
    ctx.style = style
    local path = ctx.paths[c.t]
    local ok, err = own_order(function()
        -- bAutoClear / bLastAutoClear = true: same as "... and clear"
        ctx.mgr:GiveBreachAndClearCommand(ctx.door, BREACH[c.t], team_sweep(), ctx.point,
            class(path ~= "none" and path or nil), class(gren.cls),
            false, false, true, true, style, true)
    end)
    log("scenario: " .. c.t .. " + " .. gren.name .. " (stack-up " .. style .. ") ok=" .. tostring(ok)
        .. (ok and "" or (" " .. tostring(err))))
    if not ok then   -- call error (not a game refusal): quickly retry with another scenario
        ctx.cur, ctx.activity = nil, true
        ctx.t0 = now() - ENTRY_WINDOW_S + 2
        ctx.prog_t = ctx.t0
    end
end

-- ---------------------------------------------------------------- follow-up
function validate(ctx)
    if not valid(ctx.mgr) then ctx.mgr = manager() end
    if not valid(ctx.pc) then ctx.pc = player() end
    if not ctx.mgr or not ctx.pc then return false end
    local t = now()
    ctx.born = ctx.born or t
    if t - ctx.born < RESCAN_S and t - (ctx.scan_t or 0) >= 2 then   -- only while extra SWATs may still spawn
        ctx.scan_t = t
        local fresh = swat_controllers()
        if #fresh > 0 then
            if #fresh ~= #ctx.swats then
                log("SWAT count: " .. #ctx.swats .. " -> " .. #fresh)
                ctx.count_t = t
                if #fresh > #ctx.swats and ctx.phase == "walk" then
                    -- new SWATs missed the first order: give it again so they walk to the door too
                    own_order(function() ctx.mgr:GiveMoveCommand(team_sweep(), ctx.point) end)
                    ctx.ref_t = t
                    log("new SWATs -> move order given again")
                end
            end
            ctx.swats = fresh
        end
    end
    local alive = {}
    for _, s in ipairs(ctx.swats) do
        if valid(s.pawn) and valid(s.ctl) then alive[#alive + 1] = s end
    end
    ctx.swats = alive
    return #ctx.swats > 0
end

-- average of the k best (smallest) values: the SWATs that really follow the order
SWAT_AUTOPILOT_153_ROLES = {}

function best_mean(vals, k, smallest)
    if #vals == 0 then return nil end
    table.sort(vals, function(x, y) if smallest then return x < y else return x > y end end)
    local n = math.min(k, #vals)
    local sum = 0
    for i = 1, n do sum = sum + vals[i] end
    return sum / n
end

function mean_distance(ctx, p)
    local v = {}
    local reds=split_roles() and SWAT_AUTOPILOT_153_ROLES.team_members(ctx,"red") or {}
    local candidates=(#reds>0) and reds or ctx.swats
    for _, s in ipairs(candidates) do
        local l=loc(s.pawn)
        if l then v[#v+1]=dist(l,p) end
    end
    return best_mean(v, split_roles() and 2 or ACTIVE_SWAT, true) or 1e12
end

-- average depth of the leading SWATs past the door (positive = inside)
function mean_depth(ctx)
    local v = {}
    local reds=split_roles() and SWAT_AUTOPILOT_153_ROLES.team_members(ctx,"red") or {}
    local candidates=(#reds>0) and reds or ctx.swats
    for _, s in ipairs(candidates) do
        local l=loc(s.pawn)
        if l then v[#v+1]=(l.X-ctx.dl.X)*ctx.nx+(l.Y-ctx.dl.Y)*ctx.ny end
    end
    return best_mean(v, split_roles() and 2 or ACTIVE_SWAT, false) or -1e12
end

-- DEBUG only: where each SWAT is and what it last did (shows which ones the game really manages)
function dump_swats(ctx, why)
    if not DEBUG then return end
    log("---- SWAT state (" .. why .. ") : " .. #ctx.swats .. " SWAT ----")
    local t = now()
    for i, sw in ipairs(ctx.swats) do
        local l = loc(sw.pawn)
        local d = l and math.floor(dist(l, ctx.point)) or -1
        local la = ctx.last_act and ctx.last_act[name(sw.ctl)]
        log(string.format("  #%d %s dist=%d last=%s", i, name(sw.pawn), d,
            la and (la.act .. " (" .. math.floor(t - la.t) .. "s ago)") or "NO ACTIVITY EVER"))
    end
end

watch_stall = nil
smart_dispatch = nil

function arm_red_dispatch(ctx, reason)
    if not ctx or not ctx.auto_on or not enabled or ctx.phase~='auto' then return false end
    ctx.stall_token=(ctx.stall_token or 0)+1
    local s,tk=session,ctx.stall_token
    ctx.red_heartbeat_t=now()
    ctx.red_error_count=0
    -- The previous generation exits when it wakes up, preventing duplicate dispatch.
    after(TICK_MS,function() watch_stall(s,ctx,tk) end)
    log('[SCHED] RED dispatch armed generation='..tostring(tk)..' reason='..tostring(reason))
    return true
end

-- GameMechanics compatibility: never manufacture a friendly-death event or
-- rewrite SquadLeader/bSquadLeader. RON_GameMechanics' dedicated
-- BP_NoTurnTraitor_Controller uses team/hostility state and must own it.
function start_auto(ctx)
    -- There is NO leadership takeover in Smart Commander mode. Other gameplay
    -- mods may change these fields during a mission; leave them untouched.
    log("[COMPAT] native-command mode: no fake friendly death / no leader writes")
    ctx.auto_on = true
    ctx.phase = "auto"
    ctx.auto_t = now()
    if split_roles() then
        local r,b=#SWAT_AUTOPILOT_153_ROLES.team_members(ctx,"red"),#SWAT_AUTOPILOT_153_ROLES.team_members(ctx,"blue")
        log("[TEAM] native GetTeam membership: RED="..r.." BLUE="..b.."; "..
            ((r>0 and b>0) and "team-specific positions/activities enabled" or "partial/unknown; distance fallback for missing roles"))
    end
    ctx.idle_snap = nil
    dump_swats(ctx, "autopilot start")
    after(10000, function() if valid(ctx.pc) and validate(ctx) then dump_swats(ctx, "autopilot +10s") end end)
    ctx.fallin_n, ctx.fallin_streak = 0, 0
    ctx.stall_snap = nil
    arm_red_dispatch(ctx, "start_auto")
    log("autopilot started (" .. #ctx.swats .. " SWAT)")
end

-- The original v1.3 reset squad leadership on F8 even when it had never
-- taken it. This could override the game's state or another mod's changes.
function cancel_auto(ctx)
    ctx.auto_on = false
    log("[COMPAT] autopilot stopped; team/hostility state left unchanged")
end

-- ---------------------------------------------------------------- rescue: door open but SWATs outside
-- Same as the manual "move and clear" order (SC_MoveAndClear) on an ALREADY open door.
function move_and_clear(ctx)
    local ok, err = own_order(function()
        ctx.mgr:GiveBreachAndClearCommand(ctx.door, BREACH.Move, team_sweep(), ctx.point,
            nil, nil, false, false, true, true, 0, true)
    end)
    log("[RESCUE] move and clear ok=" .. tostring(ok) .. (ok and "" or (" " .. tostring(err))))
end

-- returns true if the autopilot was forced (follow-up stops)
function start_rescue(ctx)
    ctx.rescue_n = (ctx.rescue_n or 0) + 1
    if ctx.rescue_n > RESCUE_MAX then
        log("[RESCUE] cycles exhausted -> autopilot forced")
        start_auto(ctx)
        return true
    end
    own_order(function() ctx.mgr:GiveMoveCommand(team_sweep(), ctx.point) end)
    ctx.rescue = { step = "move", t = now() }
    log("[RESCUE #" .. ctx.rescue_n .. "] not inside -> move to the door")
    return false
end

function continue_rescue(ctx)
    local rs, t = ctx.rescue, now()
    if rs.step == "move" then
        local el = t - rs.t
        if el >= RESCUE_MOVE_MAX_S or (el >= RESCUE_MOVE_MIN_S and mean_distance(ctx, ctx.point) <= ARRIVAL_RADIUS) then
            move_and_clear(ctx)
            rs.step, rs.t = "enter", t
        end
    elseif rs.step == "enter" then
        -- any activity other than walking pushes the deadline back (see ctx.prog_t)
        if t - math.max(rs.t, ctx.prog_t or 0) >= RESCUE_ENTRY_S then
            ctx.rescue = nil
            return start_rescue(ctx)
        end
    end
    return false
end

follow = nil

-- positions of all SWATs (to detect a squad that does nothing)
function snapshot(ctx)
    local p = {}
    for _, sw in ipairs(ctx.swats) do
        local l = loc(sw.pawn)
        if l then p[name(sw.pawn)] = l end
    end
    return p
end

function count_moved(ctx, old)
    local n = 0
    for _, sw in ipairs(ctx.swats) do
        local l, o = loc(sw.pawn), old[name(sw.pawn)]
        if l and o and dist(l, o) >= MOVE_EPS then n = n + 1 end
    end
    return n
end

-- where the AI leader is (fallback: first SWAT)
function leader_location(ctx)
    local l = nil
    pcall(function()
        local ld = ctx.mgr.SquadLeader
        if valid(ld) then l = loc(ld) end
    end)
    if l then return l end
    for _, sw in ipairs(ctx.swats) do
        local p = loc(sw.pawn)
        if p then return p end
    end
    return nil
end


end
