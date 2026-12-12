--[[
    SWAT Autopilot v1.0 by CostMillion (UE4SS) - Ready or Not

    At the start of the mission your SWAT squad enters the building on its own:
      1. an entry door is picked at random,
      2. the squad moves to the outside of that door,
      3. a random entry scenario is played (open / move / kick / breaching shotgun / ram / C2,
         with or without a grenade),
      4. once inside, the AI takes over for the rest of the mission.

    Press the toggle key (F8 by default) at any time to take the lead back; press it again to hand
    the squad back to the AI.

    Safety nets: re-issues the move order if the squad is stuck, tries another scenario if the game
    refuses the order, and runs a "go to the door -> move and clear" cycle if the door is open but
    nobody goes in. All timers use the game clock, so pausing the game is respected.
]]

local MOD_NAME = "SWAT Autopilot"
local MOD_VERSION = "1.0"
local MOD_AUTHOR = "CostMillion"

-- ---------------------------------------------------------------- settings
local DEBUG = true                  -- true: print detailed logs in the UE4SS console
local TOGGLE_KEY = "F8"             -- key that switches the autopilot off / on (any key name: "F9", "K", "L"...)

local TEAM_SQUAD = 5                -- ETeamType::TT_SQUAD
local START_DELAY_S = 5             -- wait this long after the mission start (all the AIs spawn) before giving the first order
local TICK_MS = 1500                -- follow-up period
local DOOR_DISTANCE = 300           -- distance of the waiting point in front of the door
local PORTAL_DISTANCE = 200         -- max distance door <-> "outside" opening
local ARRIVAL_RADIUS = 800          -- average distance to the point to count as "arrived"
local ENTRY_DEPTH = 100             -- average depth past the door to count as "inside"

local WINDOW_S = 6                  -- progress evaluation window while walking
local MIN_PROGRESS = 150            -- minimum progress over that window, otherwise "stuck"
local REFUSAL_S = 3                 -- no entry activity after this delay: the game refused the order
local ENTRY_WINDOW_S = 12           -- time without new activity before changing / replaying the scenario
local ENTRY_STUCK_MAX = 3           -- entry stuck this many times in a row: hand over to the AI (autopilot)
local RESUME_S = 5                  -- wait after the unstuck "move to" before replaying the scenario
local FORCED_ENTRY_S = 8            -- door open this long with nobody inside: start the rescue cycle

local RESCUE_MAX = 3                -- max rescue cycles before forcing the autopilot
local RESCUE_MOVE_MIN_S = 2         -- minimum wait after the rescue "move to"
local RESCUE_MOVE_MAX_S = 10        -- maximum wait to reach the door
local RESCUE_ENTRY_S = 12           -- time without activity after "move and clear" before starting over

local ACTIVE_SWAT = 4               -- how many SWATs the autopilot "listens to" (the ones that really follow orders).
                                    -- With a mod adding extra SWATs, the others are ignored in the distance / depth averages.
local RESCAN_S = 10                 -- the SWAT list is refreshed every 2 s during this many seconds after the mission start
                                    -- (extra SWATs spawn in that window), then never again

local HURRY_UP = true                -- the squad no longer waits for stragglers: go on after WAIT_MAX_S
local WAIT_MAX_S = 4                -- max seconds the game may keep answering "team not in position yet"

local FALLIN_THRESHOLD = 12         -- FallIn activities per period above which we call it a "loop"
local AUTO_IDLE_S = 8               -- autopilot started while walking: nobody moves / acts for this long -> back to "move to the door"
local MOVE_EPS = 100                -- a SWAT that moved less than this over that time counts as "not moving"
local STALL_S = 12                  -- autopilot running: nobody moves / acts for this long -> everybody goes to the leader
local WATCH_AUTO_S = 40             -- how long an autopilot started while walking is watched

-- ---------------------------------------------------------------- state
local current = nil                 -- context of the entry in progress
local session = 0                   -- incremented at every mission start (cancels old chains)
local enabled = true                -- autopilot switched on (default: full auto)
local last_toggle = 0               -- debounce of the toggle key

math.randomseed(os.time())

-- ---------------------------------------------------------------- helpers
local function log(s)
    if DEBUG then print("[" .. MOD_NAME .. "] " .. s .. "\n") end
end

local function valid(o)
    if o == nil then return false end
    local ok, v = pcall(function() return o:IsValid() end)
    return ok and v == true
end

-- GAME clock: it stops while the game is paused (unlike os.clock()).
local GS, worldCtx
local function now()
    if not valid(GS) then
        local ok, o = pcall(StaticFindObject, "/Script/Engine.Default__GameplayStatics")
        GS = ok and o or nil
    end
    if valid(GS) then
        if not valid(worldCtx) then
            local ok, o = pcall(FindFirstOf, "ReadyOrNotPlayerController")
            worldCtx = ok and o or nil
        end
        if valid(worldCtx) then
            local ok, t = pcall(function() return GS:GetTimeSeconds(worldCtx) end)
            if ok and type(t) == "number" then return t end
        end
    end
    return os.clock()   -- fallback (not pause-aware)
end

-- message for the player: UE4SS console only.
-- (PrintString was removed: a native call that can crash the game, and pcall cannot catch that)
local function notify(text)
    print("[" .. MOD_NAME .. "] " .. text .. "\n")
end

local function after(ms, fn)
    ExecuteWithDelay(ms, function()
        ExecuteInGameThread(function()
            local ok, e = pcall(fn)
            if not ok then print("[" .. MOD_NAME .. "] internal error: " .. tostring(e) .. "\n") end
        end)
    end)
end

local function name(o)
    if not valid(o) then return "nil" end
    local ok, n = pcall(function() return o:GetFullName() end)
    if not ok then return "?" end
    n = tostring(n)
    return n:match("([^%.:]+)$") or n
end

local function loc(o)
    local ok, x, y, z = pcall(function()
        local v = o:K2_GetActorLocation()
        return v.X, v.Y, v.Z
    end)
    if ok and x then return { X = x, Y = y, Z = z } end
    return nil
end

local function dist(a, b)
    if not a or not b then return 1e12 end
    local dx, dy, dz = a.X - b.X, a.Y - b.Y, a.Z - b.Z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function dist2d(a, b)
    local dx, dy = a.X - b.X, a.Y - b.Y
    return math.sqrt(dx * dx + dy * dy)
end

-- ---------------------------------------------------------------- lookups (expensive: one-shot only)
local function swat_controllers()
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

local function player()
    local pc = FindFirstOf("ReadyOrNotPlayerController")
    if not valid(pc) or not name(pc.Pawn):find("^BasePlayer") then return nil end
    return pc
end

local function manager()
    local mgr = FindFirstOf("SWATManager")
    if valid(mgr) then return mgr end
    return nil
end

-- ---------------------------------------------------------------- entry doors
-- PortalVolumes with bIsOutside are the openings to the outdoors. A main door closer than
-- PORTAL_DISTANCE to one of them is an entry door. The outside is the side whose threat actor
-- is farthest from the building center.
local function entry_doors()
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
local BREACH = { Open = 1, Move = 2, Kick = 3, Shotgun = 4, Ram = 5, C2 = 6 }   -- EDoorBreachType

local W = "/Game/Blueprints/Items/WeaponsRevised/"
local CLS_BREACH = {
    Shotgun = W .. "Device_870MCS_Breach.Device_870MCS_Breach_C",
    Ram = "/Game/Blueprints/Items/Pickups/EquipOnly/BP_BatteringRam.BP_BatteringRam_C",
    C2 = W .. "Device_C2_Charge.Device_C2_Charge_C",
}
local CLS_ALT = {
    Shotgun = { W .. "Device_S590_Breach_v2.Device_S590_Breach_v2_C", W .. "Device_870MCS_Breach.Device_870MCS_Breach_C" },
}
local GRENADES = {
    { name = "no grenade" },
    { name = "flashbang", cls = W .. "Grenade_Flashbang_V2.Grenade_Flashbang_V2_C" },
    { name = "stinger", cls = W .. "Grenade_Stinger_V2.Grenade_Stinger_V2_C" },
    { name = "CS gas", cls = W .. "Grenade_CSGas_V2.Grenade_CSGas_V2_C" },
    { name = "launcher flash", cls = W .. "Launcher_M320_Bang.Launcher_M320_Bang_C" },
    { name = "launcher stinger", cls = W .. "Launcher_M320_Stinger.Launcher_M320_Stinger_C" },
    { name = "launcher gas", cls = W .. "Launcher_M320_Gas.Launcher_M320_Gas_C" },
}

local function class(path)
    if not path then return nil end
    local ok, c = pcall(StaticFindObject, path)
    if ok and valid(c) then return c end
    log("class not found: " .. path)
    return nil
end

-- CURRENT door state (open or destroyed)
local function door_open(door)
    local ok, r = pcall(function() return door:IsOpen() or door:IsDoorBroken() end)
    return ok and r == true
end

-- possible opening types: door flags + what the game already refused on THIS door
local function possible_types(door, refused)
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
local function inventory(ctx)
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
local function carried(inv, path)
    if inv.total == 0 then return true end
    local cls = path and path:match("%.([^%.]+)$")
    if not cls then return true end
    for _, n in ipairs(inv.names) do
        if n:find(cls, 1, true) then return true end
    end
    return false
end

-- class path to use for this opening type ("none" = no item needed, nil = nothing carried)
local function carried_class(inv, t)
    local list = CLS_ALT[t] or (CLS_BREACH[t] and { CLS_BREACH[t] }) or nil
    if not list then return "none", true end
    if inv.total == 0 then return list[1], true end
    for _, path in ipairs(list) do
        if carried(inv, path) then return path, true end
    end
    return nil, false
end

local function launch_scenario(ctx, replay)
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
    local ok, err = pcall(function()
        -- bAutoClear / bLastAutoClear = true: same as "... and clear"
        ctx.mgr:GiveBreachAndClearCommand(ctx.door, BREACH[c.t], TEAM_SQUAD, ctx.point,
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
local function validate(ctx)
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
                    pcall(function() ctx.mgr:GiveMoveCommand(TEAM_SQUAD, ctx.point) end)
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
local function best_mean(vals, k, smallest)
    if #vals == 0 then return nil end
    table.sort(vals, function(x, y) if smallest then return x < y else return x > y end end)
    local n = math.min(k, #vals)
    local sum = 0
    for i = 1, n do sum = sum + vals[i] end
    return sum / n
end

local function mean_distance(ctx, p)
    local v = {}
    for _, s in ipairs(ctx.swats) do
        local l = loc(s.pawn)
        if l then v[#v + 1] = dist(l, p) end
    end
    return best_mean(v, ACTIVE_SWAT, true) or 1e12
end

-- average depth of the leading SWATs past the door (positive = inside)
local function mean_depth(ctx)
    local v = {}
    for _, s in ipairs(ctx.swats) do
        local l = loc(s.pawn)
        if l then v[#v + 1] = (l.X - ctx.dl.X) * ctx.nx + (l.Y - ctx.dl.Y) * ctx.ny end
    end
    return best_mean(v, ACTIVE_SWAT, false) or -1e12
end

-- DEBUG only: where each SWAT is and what it last did (shows which ones the game really manages)
local function dump_swats(ctx, why)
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

local watch_stall   -- forward declaration

-- AI leader + "friendly killed": the SWATs play on their own
local function start_auto(ctx)
    local pawn = ctx.pc.Pawn
    if ctx.leader_before == nil then   -- remember the original leader so the autopilot can be cancelled
        pcall(function()
            local l = ctx.mgr.SquadLeader
            ctx.leader_before = valid(l) and l or false
            ctx.is_leader_before = ctx.pc.PlayerState.bSquadLeader
        end)
        if ctx.leader_before == nil then ctx.leader_before = false end
    end
    pcall(function()
        ctx.mgr.SquadLeader = ctx.swats[1].pawn
        ctx.pc.PlayerState.bSquadLeader = false
    end)
    for _, s in ipairs(ctx.swats) do
        pcall(function() s.ctl:OnKnownFriendlyKilled(pawn, pawn) end)
    end
    ctx.auto_on = true
    ctx.auto_t = now()
    ctx.idle_snap = nil
    dump_swats(ctx, "autopilot start")
    after(10000, function() if valid(ctx.pc) and validate(ctx) then dump_swats(ctx, "autopilot +10s") end end)
    ctx.fallin_n, ctx.fallin_streak = 0, 0
    ctx.stall_token = (ctx.stall_token or 0) + 1      -- cancels any older stall watchdog
    ctx.stall_snap = nil
    local s, tk = session, ctx.stall_token
    after(TICK_MS, function() watch_stall(s, ctx, tk) end)
    log("autopilot started (" .. #ctx.swats .. " SWAT)")
end

-- gives command back to the player
local function cancel_auto(ctx)
    ctx.auto_on = false
    pcall(function()
        if valid(ctx.leader_before) then
            ctx.mgr.SquadLeader = ctx.leader_before
        else
            ctx.mgr.SquadLeader = nil          -- originally nobody: do NOT leave a SWAT as leader
        end
    end)
    pcall(function()
        if ctx.is_leader_before ~= nil then ctx.pc.PlayerState.bSquadLeader = ctx.is_leader_before end
    end)
end

-- ---------------------------------------------------------------- rescue: door open but SWATs outside
-- Same as the manual "move and clear" order (SC_MoveAndClear) on an ALREADY open door.
local function move_and_clear(ctx)
    local ok, err = pcall(function()
        ctx.mgr:GiveBreachAndClearCommand(ctx.door, BREACH.Move, TEAM_SQUAD, ctx.point,
            nil, nil, false, false, true, true, 0, true)
    end)
    log("[RESCUE] move and clear ok=" .. tostring(ok) .. (ok and "" or (" " .. tostring(err))))
end

-- returns true if the autopilot was forced (follow-up stops)
local function start_rescue(ctx)
    ctx.rescue_n = (ctx.rescue_n or 0) + 1
    if ctx.rescue_n > RESCUE_MAX then
        log("[RESCUE] cycles exhausted -> autopilot forced")
        start_auto(ctx)
        return true
    end
    pcall(function() ctx.mgr:GiveMoveCommand(TEAM_SQUAD, ctx.point) end)
    ctx.rescue = { step = "move", t = now() }
    log("[RESCUE #" .. ctx.rescue_n .. "] not inside -> move to the door")
    return false
end

local function continue_rescue(ctx)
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

local follow   -- forward declaration

-- positions of all SWATs (to detect a squad that does nothing)
local function snapshot(ctx)
    local p = {}
    for _, sw in ipairs(ctx.swats) do
        local l = loc(sw.pawn)
        if l then p[name(sw.pawn)] = l end
    end
    return p
end

local function count_moved(ctx, old)
    local n = 0
    for _, sw in ipairs(ctx.swats) do
        local l, o = loc(sw.pawn), old[name(sw.pawn)]
        if l and o and dist(l, o) >= MOVE_EPS then n = n + 1 end
    end
    return n
end

-- where the AI leader is (fallback: first SWAT)
local function leader_location(ctx)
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

-- runs the WHOLE time the autopilot is on: if nobody moves and nobody starts any activity for STALL_S,
-- the squad is ordered to walk to the leader. Everybody moves again, then the AI takes over by itself.
function watch_stall(s, ctx, token)
    if s ~= session or ctx.stall_token ~= token then return end
    if not ctx.auto_on then return end
    if not validate(ctx) then return end
    if not name(ctx.pc.Pawn):find("^BasePlayer") then return end

    local t = now()
    local sn = ctx.stall_snap
    if not sn then
        ctx.stall_snap = { t = t, pos = snapshot(ctx) }
    elseif t - sn.t >= STALL_S then
        local moved = count_moved(ctx, sn.pos)
        local active = (ctx.prog_t or 0) > sn.t       -- an activity other than walking / fall-in started
        if moved == 0 and not active then
            local p = leader_location(ctx)
            if p and pcall(function() ctx.mgr:GiveMoveCommand(TEAM_SQUAD, p) end) then
                ctx.stall_n = (ctx.stall_n or 0) + 1
                log("squad idle for " .. STALL_S .. "s -> everybody goes to the leader (#" .. ctx.stall_n .. ")")
                dump_swats(ctx, "idle -> go to leader")
            end
            ctx.stall_snap = { t = t + 4, pos = snapshot(ctx) }     -- +4 s: the order needs time to be taken
        else
            ctx.stall_snap = { t = t, pos = snapshot(ctx) }
        end
    end
    after(TICK_MS, function() watch_stall(s, ctx, token) end)
end

-- autopilot started because the squad was not advancing: if it loops on FallIn, go back to "move to the door"
local function watch_auto(s, ctx)
    if s ~= session then return end
    if not validate(ctx) then return end
    if not name(ctx.pc.Pawn):find("^BasePlayer") then return end
    if not ctx.auto_on then return end

    local n = ctx.fallin_n or 0
    ctx.fallin_n = 0
    if n >= FALLIN_THRESHOLD then ctx.fallin_streak = (ctx.fallin_streak or 0) + 1 else ctx.fallin_streak = 0 end
    if ctx.fallin_streak >= 2 then
        cancel_auto(ctx)
        pcall(function() ctx.mgr:GiveMoveCommand(TEAM_SQUAD, ctx.point) end)
        log("autopilot looping (FallIn) -> back to 'move to the door'")
        ctx.phase = "walk"
        ctx.ref_d, ctx.ref_t = mean_distance(ctx, ctx.point), now()
        ctx.fallin_streak = 0
        after(TICK_MS, function() follow(s, ctx) end)
        return
    end
    -- autopilot that does nothing (nobody moves, no activity started): give the lead back to the player
    -- and send the squad to the door again; if THAT gets stuck, follow() switches to the autopilot again
    local t = now()
    if not ctx.idle_snap then ctx.idle_snap = { t = t, pos = snapshot(ctx) } end
    if t - ctx.idle_snap.t >= AUTO_IDLE_S then
        local moved = count_moved(ctx, ctx.idle_snap.pos)
        local active = (ctx.prog_t or 0) > ctx.idle_snap.t     -- an activity other than walking / fall-in started
        if moved == 0 and not active then
            ctx.cycles = (ctx.cycles or 0) + 1
            cancel_auto(ctx)
            pcall(function() ctx.mgr:GiveMoveCommand(TEAM_SQUAD, ctx.point) end)
            log("autopilot idle (nobody moves) -> back to 'move to the door' (cycle " .. ctx.cycles .. ")")
            ctx.phase = "walk"
            ctx.idle_snap, ctx.fallin_streak = nil, 0
            ctx.ref_d, ctx.ref_t = mean_distance(ctx, ctx.point), t + 4    -- +4 s: the order needs time to be taken
            after(TICK_MS, function() follow(s, ctx) end)
            return
        end
        ctx.idle_snap = { t = t, pos = snapshot(ctx) }
    end
    if t - (ctx.auto_t or 0) < WATCH_AUTO_S then
        after(TICK_MS, function() watch_auto(s, ctx) end)
    end
end

function follow(s, ctx)
    if s ~= session then return end
    if not validate(ctx) then log("mission over or state lost: follow-up stopped") return end
    if not name(ctx.pc.Pawn):find("^BasePlayer") then log("player dead: follow-up stopped") return end

    if not enabled then   -- autopilot switched off by the player: keep the state, do nothing
        after(TICK_MS, function() follow(s, ctx) end)
        return
    end

    if ctx.phase == "walk" then
        local d = mean_distance(ctx, ctx.point)
        if d <= ARRIVAL_RADIUS and now() - (ctx.count_t or 0) >= 6 then   -- wait until the SWAT count is stable
            log("in front of the door -> entry scenario")
            ctx.phase = "entry"
            launch_scenario(ctx)
        elseif d > ARRIVAL_RADIUS and now() - ctx.ref_t >= WINDOW_S then
            if d > ctx.ref_d - MIN_PROGRESS then
                log("stuck while walking -> autopilot directly")
                start_auto(ctx)
                ctx.phase = "auto"
                after(TICK_MS, function() watch_auto(s, ctx) end)
                return
            end
            ctx.ref_d, ctx.ref_t = d, now()
        end

    elseif ctx.phase == "entry" then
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
                    after(TICK_MS, function() watch_auto(s, ctx) end)
                    return
                end
                log("entry stuck (last activity: " .. tostring(ctx.prog_name) .. ") -> move to the door, same scenario")
                pcall(function() ctx.mgr:GiveMoveCommand(TEAM_SQUAD, ctx.point) end)
                ctx.resume_t = now() + RESUME_S
            end
        end
    end

    after(TICK_MS, function() follow(s, ctx) end)
end

-- ---------------------------------------------------------------- toggle key
local function toggle()
    local ctx = current
    if not ctx or not validate(ctx) or not name(ctx.pc.Pawn):find("^BasePlayer") then
        notify("nothing to switch (no running mission or player dead)")
        return
    end

    if enabled then
        enabled = false
        if ctx.auto_on then
            cancel_auto(ctx)          -- the player is the squad leader again
            ctx.resume_auto = true
        end
        notify("autopilot OFF - you lead the squad")
    else
        enabled = true
        local t = now()
        if ctx.resume_auto then
            ctx.resume_auto = false
            start_auto(ctx)
            if ctx.phase == "auto" then after(TICK_MS, function() watch_auto(session, ctx) end) end
        else
            -- the scripted entry was paused: restart its timers so nothing counts as "stuck"
            ctx.ref_d, ctx.ref_t = mean_distance(ctx, ctx.point), t
            ctx.t0, ctx.prog_t = t, t
            if ctx.open_t then ctx.open_t = t end
            if ctx.resume_t then ctx.resume_t = t + RESUME_S end
            if ctx.rescue then ctx.rescue.t = t end
        end
        notify("autopilot ON - the AI leads the squad")
    end
end

-- ---------------------------------------------------------------- SWAT activities
-- Follows what the SWATs really start: entry launched, progress, FallIn loops.
local function watch_activities()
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

            if act:find("^TeamBreachAndClear") or act:find("DoorActivity") or act:find("^Breach") or act:find("Stack") then
                current.activity = true
            end
            -- progress: any activity other than plain walking pushes the failure deadline back
            if not act:find("^MoveToActivity") then
                current.prog_t = now()
                current.prog_name = act
            end
        end)
    end)
    if not ok then print("[" .. MOD_NAME .. "] OnActivityStarted hook failed: " .. tostring(err) .. "\n") end
end

-- ---------------------------------------------------------------- "wait for everybody" limiter
-- The game decides "the whole team is in position" with TeamBaseActivity:HasTeamReachedPosition.
-- With many SWATs, one straggler blocks the stack-up / the next room. After WAIT_MAX_S seconds of
-- "no", the answer is forced to "yes" so the squad goes on with the ones that are there.
local function watch_waiting()
    if not HURRY_UP then return end
    local waiting = {}      -- [activity name] = time of the first "no" in a row
    local calls, forced = 0, 0
    local ok, err = pcall(function()
        RegisterHook("/Script/ReadyOrNot.TeamBaseActivity:HasTeamReachedPosition", function() end,
            function(self, tol, ret)
                local good = pcall(function()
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
local function start_mission(s)
    if s ~= session then return end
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

            if pcall(function() mgr:GiveMoveCommand(TEAM_SQUAD, point) end) then
                log(string.format("%d entry door(s) out of %d -> chosen: %s (%d SWAT)", #list, st.total, name(e.door), #swats))
                local ctx = {
                    pc = pc, mgr = mgr, swats = swats, door = e.door, dl = e.dl, point = point,
                    nx = -dx, ny = -dy,     -- normal outside -> inside (depth)
                    phase = "walk", ref_d = 1e12, ref_t = now(), t0 = 0,
                }
                current = ctx
                -- first evaluation after 2 s: the order needs time to be taken into account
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

-- ---------------------------------------------------------------- init
watch_activities()
watch_waiting()

local ok, err = pcall(function()
    RegisterHook("/Script/ReadyOrNot.ReadyOrNotGameState:Multicast_OnGameStarted", function()
        session = session + 1
        local s = session
        enabled, current = true, nil
        log("mission started")
        log("waiting " .. START_DELAY_S .. "s for the AI to spawn")
        after(START_DELAY_S * 1000, function() start_mission(s) end)
    end)
end)
if ok then
    print(MOD_NAME .. " v" .. MOD_VERSION .. " by " .. MOD_AUTHOR .. " is loaded\n")
else
    print("[" .. MOD_NAME .. "] start hook failed: " .. tostring(err) .. "\n")
end

local key_ok, key_err = pcall(function()
    local key = Key[TOGGLE_KEY]
    if key == nil then error("unknown key '" .. tostring(TOGGLE_KEY) .. "'") end
    RegisterKeyBind(key, function()
        local t = os.clock()
        if t - last_toggle < 0.4 then return end   -- ignore key repeat
        last_toggle = t
        ExecuteInGameThread(function()
            local good, e = pcall(toggle)
            if not good then print("[" .. MOD_NAME .. "] internal error: " .. tostring(e) .. "\n") end
        end)
    end)
end)
if key_ok then
    print("[" .. MOD_NAME .. "] press " .. TOGGLE_KEY .. " to switch the autopilot off / on\n")
else
    print("[" .. MOD_NAME .. "] toggle key unavailable: " .. tostring(key_err) .. "\n")
end
