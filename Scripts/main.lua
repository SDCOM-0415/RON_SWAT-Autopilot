--[[
    SWAT Autopilot v1.5.20 by CostMillion (UE4SS) - Ready or Not

    At the start of the mission your SWAT squad enters the building on its own:
      1. the nearest available outside entry door is selected,
      2. the squad moves to the outside of that door,
      3. a random entry scenario is played (open / move / kick / breaching shotgun / ram / C2,
         with or without a grenade),
      4. Smart Commander schedules native SearchAndSecure and breach orders,
         preferring unresolved report/evidence tasks and avoiding visited/glow-marked areas.
         Successful score updates are observed, never fabricated.

    Press F8 to cycle four modes. Default: RED sweeps independently while BLUE obeys
    captain orders and resumes escort / near-captain aftermath after completion.

    Safety nets: re-issues the move order if the squad is stuck, tries another scenario if the game
    refuses the order, and runs a "go to the door -> move and clear" cycle if the door is open but
    nobody goes in. All timers use the game clock, so pausing the game is respected.
]]

local MOD_NAME = "SWAT Autopilot"
local MOD_VERSION = "1.5.20-restrain-reported-downed"
local MOD_AUTHOR = "CostMillion (unofficial four-mode Captain First extension)"

-- ---------------------------------------------------------------- settings
local DEBUG = true                  -- true: print detailed logs in the UE4SS console
local TOGGLE_KEY = "F8"             -- cycle 1 Default -> 2 Captain-first Auto -> 3 Full Auto -> 4 Off -> 1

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

local HURRY_UP = false                -- the squad no longer waits for stragglers: go on after WAIT_MAX_S
local WAIT_MAX_S = 4                -- max seconds the game may keep answering "team not in position yet"

local FALLIN_THRESHOLD = 12         -- FallIn activities per period above which we call it a "loop"
local AUTO_IDLE_S = 8               -- autopilot started while walking: nobody moves / acts for this long -> back to "move to the door"
local MOVE_EPS = 100                -- a SWAT that moved less than this over that time counts as "not moving"
local STALL_S = 12                  -- auto planner runs after this much genuine inactivity
local SMART_SCAN_S = 3              -- avoid scanning the world on every tick
local SMART_TASK_S = 24             -- time to let the SWAT perform a task before re-planning
local SMART_ACTIVITY_GRACE_S = 4     -- do not override an arrest, evidence or breach activity
local SMART_RANGE = 3000           -- local-range threshold is used ONLY for logging, never for filtering
SWAT_AUTOPILOT_SWEEP_CFG={
    door_cache_s=15, retry_backoff_s=42, travel_speed=260,
    travel_max_s=160, nav_stall_s=18, nav_progress_eps=120,
    stage_ready_radius=950, stage_near_radius=700,
    stage_retry_s=10, remote_door_stall_s=11, stage_max_wait_s=40, stage_min_s=6,
    -- A genuinely open door can be traversed sooner; closed-door native breach
    -- keeps the full 6 second staging safeguard.
    stage_open_min_s=2, stage_progress_max_s=88, stage_member_stall_s=12,
    stage_member_move_eps=75, stage_tactical_stall_s=29,
    stage_retry_grace_s=7, -- one confirmed move retry gets bounded time before FAST abort
    stage_target_gain_eps=160, stage_no_gain_s=52, stage_no_gain_min_age_s=62,
    -- Observe live native MoveTo before replacing an in-flight path, but cap
    -- this grace so a silently stuck request cannot stall the planner forever.
    native_inflight_grace_s=18,
    -- Observed crossings only: near a recently reached far-side anchor is a
    -- SOFT preference, never a claimed room connection or NavMesh path.
    frontier_anchor_near_s=180, frontier_anchor_origin_radius=1500,
    frontier_anchor_candidate_radius=1100, frontier_max_bonus=260,
    -- Real displacement without net target approach is not proof of route progress.
    -- Evaluate disabled stack-up on all loaded candidates; cache native results.
    stack_precheck_radius=math.huge,
    breach_max_s=32, breach_settle_s=9, breach_motion_stall_s=17,
    score_replan_s=4, remote_objective_prefer_door=1600,
    replan_quiet_s=1,
    -- Repeated native breach failures are not a navigation timeout. They can
    -- trap RED in an endless two-door ping-pong. Quarantine failed doors with
    -- exponential backoff, while leaving them eligible for later retry.
    door_failure_base_s=70, door_failure_max_s=420,
    -- Only traverse a FAR-side point when the native door confirms it is open.
    open_door_traverse_s=18, open_after_breach_s=11,
    open_door_offset=180, open_door_retry_s=8, open_door_retry_timeout_s=10,
    open_door_tactical_grace_s=23, open_door_motion_eps=75,
    open_door_traverse_max_s=30, open_door_exhaust_after=2,
    -- An exhausted open doorway may be reconsidered ONCE only after the team
    -- has substantially relocated and the original quarantine has elapsed.
    open_door_rearm_s=160, open_door_rearm_dist=1800,
    open_door_priority_penalty=520,
    -- Dispatch policies: fail-closed objective completion and bounded BLUE handoff.
    mission_finish_confirm_s=8, blue_handoff_s=15,
    crowding_near_s=6, crowding_member_gap=130, crowding_retry_s=26,
    aftermath_radius=950, aftermath_origin_radius=1450,
    aftermath_hold_max_s=65, aftermath_log_s=18,
}
SWAT_AUTOPILOT_SAFE_HOOK_PROFILE=true -- reduce native hook surface during crash isolation
local SMART_GLOW_RADIUS = 550       -- approximate cleared-zone radius around a deployed glowstick
local SMART_FLOOR_HEIGHT = 230      -- don't mark a different floor as cleared
local SMART_MAX_ATTEMPTS = 3       -- after this many attempts, use a longer cooldown, not a permanent ban
local SMART_DEBUG = true           -- readable [SMART] entries in UE4SS.log
local SMART_TARGET_SCAN_S = 12     -- cache expensive object discovery
-- GameMechanics compatibility: the AI-retaliation controller can inspect/modify team hostility.
-- Always preserve the squad leader as-is; legacy fake-friendly-killed takeover is removed.
local SMART_PROBE_RANGE = 900       -- search/secure around SWAT if score says there are unresolved items
local SMART_ARRIVAL_RANGE = 600     -- physical visit heuristic, NOT proof of room cleared
local SMART_START_GRACE_S = 4       -- let the initial entry activity settle
local SMART_LOG_EVERY_S = 30       -- throttle repeated diagnosis

local WATCH_AUTO_S = 40             -- how long an autopilot started while walking is watched

-- ---------------------------------------------------------------- state
local current = nil                 -- context of the entry in progress
local session = 0                   -- incremented at every mission start (cancels old chains)
-- Four-state controller. Starts at DEFAULT for every fresh game launch, persists
-- across mission restarts so the user can choose a mode before entering a map.
local MODE_DEFAULT, MODE_TEAM_AUTO, MODE_FULL_AUTO, MODE_OFF = 1, 2, 3, 4
local mode = MODE_DEFAULT
local enabled = true                -- derived: mode ~= MODE_OFF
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

-- ---------------------------------------------------------------- captain first / native Red + Blue roles
-- Never guess team enum values: a wrong value could redirect orders to Gold or another team.
-- ETeamType values are discovered from the running game (UE4SS UEnum reflection).
local TEAM_RED, TEAM_BLUE = nil, nil
local roles_checked = false
local own_command_depth = 0
local GUARD_TASK_RADIUS = 780       -- only safe people/evidence close to the captain
local GUARD_REJOIN_RADIUS = 700     -- follow if either BLUE operator lags behind
local GUARD_REISSUE_S = 6          -- escort orders refresh only if captain/team drift; avoid static cover
local GUARD_SCAN_S = 6
local GUARD_TASK_COOLDOWN_S = 5
local function split_roles() return type(TEAM_RED)=="number" and type(TEAM_BLUE)=="number" and TEAM_RED~=TEAM_BLUE end
local function team_sweep() return split_roles() and TEAM_RED or TEAM_SQUAD end
local function team_guard() return split_roles() and TEAM_BLUE or nil end
local function own_order(fn)
    own_command_depth=own_command_depth+1
    local ok, result=pcall(fn)
    own_command_depth=math.max(0,own_command_depth-1)
    return ok,result
end
local function discover_roles()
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
local function captain_lock(ctx,team,method,location)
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
local function role_blocked(ctx,which)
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
local function decode_team(param)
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
local function monitor_captain_commands()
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

-- ---------------------------------------------------------------- F8 indicator on game-native HUD (research-driven)
-- SDK now confirms /Script/ReadyOrNot.SubtitlesStatics:PlaySubtitles
-- is reflected; literal-text behavior remains UNVERIFIED. This release uses
-- verified HUD AddToast first and the established UMG Overlay as fallback.
-- FSubtitleManager::QueueSubtitles is still a native C++ API, not a reflected UObject
-- call.  Public ReadyOrNot-MissionObjectiveCounter source verifies this game's
-- W_HumanCharacter_HUD_V2_C.CanvasPanel_Root is a UOverlay and demonstrates
-- attaching UMG widgets to it on the game thread.  This is deliberately a
-- non-interactive native-HUD caption, not an injected dialogue subtitle cue.
-- Reference: https://github.com/Nokama0/ReadyOrNot-MissionObjectiveCounter
local HUD_STATUS_SECONDS = 3.6
local HUD_RETRY_MS = 250
local HUD_MAX_RETRIES = 44  -- HUD binding may complete after UObject construction
local HUD_NAME = 'W_HumanCharacter_HUD_V2_C'
local HUD_PREFIX = 'SAP_Caption_'
local hud_toast = { shell=nil, border=nil, text=nil, root=nil, hud=nil, serial=0 }
local hud_name_counter = 0
local hud_class_cache = {}
local hud_pinned_names = {}
local hud_last_warning = ''

local function hud_warn(msg)
    if hud_last_warning == msg then return end
    hud_last_warning=msg
    log('[SUBTITLE] '..msg)
end
local function hud_class(part)
    local cls=hud_class_cache[part]
    if cls and valid(cls) then return cls end
    local ok,value=pcall(StaticFindObject,'/Script/UMG.'..part)
    if ok and valid(value) then hud_class_cache[part]=value; return value end
    return nil
end
local function hud_make(part,owner,marked)
    local cls=hud_class(part)
    if not cls then return nil end
    local ok,result
    if marked then
        hud_name_counter=hud_name_counter+1
        local name=HUD_PREFIX..tostring(hud_name_counter)..'_'..tostring(math.floor(os.clock()*1000))
        hud_pinned_names[#hud_pinned_names+1]=name
        ok,result=pcall(function() return StaticConstructObject(cls,owner,FName(name)) end)
    else
        ok,result=pcall(function() return StaticConstructObject(cls,owner) end)
    end
    if ok and valid(result) then return result end
    return nil
end
local function hud_find()
    local ok,huds=pcall(FindAllOf,HUD_NAME)
    if ok and huds then
        local count=0
        pcall(function() count=#huds end)
        for i=1,count do
            local h=huds[i]
            if valid(h) then
                local full=''
                pcall(function() full=tostring(h:GetFullName()) end)
                if not full:find('Default__',1,true) then
                    local root=nil
                    pcall(function() root=h.CanvasPanel_Root end)
                    if valid(root) then return h,root end
                end
            end
        end
    end
    local okone,h=pcall(FindFirstOf,HUD_NAME)
    if okone and valid(h) then
        local full=''
        pcall(function() full=tostring(h:GetFullName()) end)
        if not full:find('Default__',1,true) then
            local root=nil
            pcall(function() root=h.CanvasPanel_Root end)
            if valid(root) then return h,root end
        end
    end
    return nil,nil
end
local function hud_cleanup_old(root)
    -- Remove only old Autopilot widgets. Hot reload leaves old Lua-owned UMG
    -- children in the live game's HUD; removing by name is safe for other mods.
    pcall(function()
        local n=root:GetChildrenCount()
        if type(n)~='number' then return end
        local stale={}
        for i=0,n-1 do  -- Unreal UI GetChildAt is 0-indexed
            local child=root:GetChildAt(i)
            if valid(child) then
                local nm=child:GetFName():ToString()
                if type(nm)=='string' and nm:sub(1,#HUD_PREFIX)==HUD_PREFIX then
                    stale[#stale+1]=child
                end
            end
        end
        for _,child in ipairs(stale) do pcall(function() root:RemoveChild(child) end) end
    end)
end
local function hud_attach()
    local hud,root=hud_find()
    if not valid(hud) or not valid(root) then return false,'character HUD or root not ready' end
    if valid(hud_toast.shell) and valid(hud_toast.text)
       and hud_toast.hud==hud and hud_toast.root==root then
        return true
    end
    hud_cleanup_old(root)
    local shell=hud_make('ScaleBox',hud,true)
    local border=hud_make('Border',hud,false)
    local caption=hud_make('TextBlock',hud,false)
    if not (valid(shell) and valid(border) and valid(caption)) then
        return false,'could not construct ScaleBox/Border/TextBlock'
    end
    pcall(function()
        local font=hud.CommandTriggerKey_Text
        if valid(font) then caption.Font=font.Font end
    end)
    pcall(function() caption:SetJustification(1) end)  -- ETextJustify::Center
    pcall(function()
        caption:SetColorAndOpacity({
            SpecifiedColor={R=1.0,G=1.0,B=1.0,A=1.0}, ColorUseRule=0
        })
    end)
    pcall(function() border:SetPadding({Left=18,Top=10,Right=18,Bottom=10}) end)
    local ok1=pcall(function() border:AddChild(caption) end)
    local ok2=pcall(function() shell:AddChild(border) end)
    if not (ok1 and ok2) then return false,'could not assemble caption widget tree' end
    pcall(function() shell.Stretch=7 end) -- ScaleBox user-specified scale
    pcall(function() shell:SetUserSpecifiedScale(1.0) end)
    -- The current game HUD's CanvasPanel_Root is actually a UOverlay.
    local okSlot,slot=pcall(function() return root:AddChildToOverlay(shell) end)
    if not okSlot or not valid(slot) then return false,'AddChildToOverlay failed' end
    local placed=pcall(function()
        slot:SetHorizontalAlignment(2) -- center
        slot:SetVerticalAlignment(3)   -- bottom
        slot:SetPadding({Left=12,Top=0,Right=12,Bottom=110})
    end)
    if not placed then
        pcall(function() root:RemoveChild(shell) end)
        return false,'overlay slot alignment/padding failed'
    end
    pcall(function() shell:SetVisibility(1) end)  -- collapsed until toggled
    hud_toast.shell,hud_toast.border,hud_toast.text=shell,border,caption
    hud_toast.hud,hud_toast.root=hud,root
    hud_last_warning=''
    log('[SUBTITLE] ready: native game HUD Overlay caption, bottom-centre (separate from dialogue subtitles)')
    return true
end
-- Preferred visible mode feedback: the game's own W_HumanCharacter_HUD_V2_C
-- exposes AddToast(FString), verified in the user's SDK. It is native HUD
-- notification, NOT the voice subtitle queue. If it fails, keep old overlay.
local function hud_show_native_toast(text)
    local hud = hud_find()
    if not valid(hud) then return false end
    local ok,err=pcall(function() hud:AddToast(text) end)
    if ok then
        log('[SUBTITLE] native RoN HUD AddToast submitted (actual screen visibility unverified)')
        return true
    end
    hud_warn('AddToast unavailable: '..tostring(err)..'; falling back to Overlay')
    return false
end
local function hud_show_caption(text,mode_number)
    if hud_show_native_toast(text) then return end
    hud_toast.serial=hud_toast.serial+1
    local serial=hud_toast.serial
    local palette={
        {R=.045,G=.19,B=.13,A=.90},
        {R=.04,G=.14,B=.32,A=.90},
        {R=.36,G=.20,B=.03,A=.90},
        {R=.26,G=.08,B=.08,A=.90},
    }
    local function apply_caption()
        local bg=palette[mode_number] or palette[4]
        local painted=pcall(function() hud_toast.border:SetBrushColor(bg) end)
        if not painted then
            pcall(function() hud_toast.border:SetBrushColor(FLinearColor(bg.R,bg.G,bg.B,bg.A)) end)
        end
        local ok,msg=pcall(function()
            hud_toast.text:SetText(FText(text))
            hud_toast.shell:SetVisibility(3) -- hit-test invisible
        end)
        if not ok then hud_warn('caption update failed: '..tostring(msg)); return false end
        log('[SUBTITLE] visible mode '..tostring(mode_number)..' via in-game HUD overlay')
        -- Schedule delay off the game thread, but touch widgets only when
        -- marshalled back to the game thread. Sequence aborts old timers.
        ExecuteWithDelay(math.floor(HUD_STATUS_SECONDS*1000),function()
            ExecuteInGameThread(function()
                if serial~=hud_toast.serial then return end
                if valid(hud_toast.shell) then
                    pcall(function() hud_toast.shell:SetVisibility(1) end)
                end
            end)
        end)
        return true
    end
    local function attempt(n)
        if serial~=hud_toast.serial then return end
        local ok,ready,reason=pcall(hud_attach)
        if ok and ready then apply_caption(); return end
        if n>=HUD_MAX_RETRIES then
            hud_warn('unavailable after HUD retry: '..tostring(reason or ready)..' (F8 mode still changes)')
            return
        end
        ExecuteWithDelay(HUD_RETRY_MS,function()
            ExecuteInGameThread(function()
                local valid_call,err=pcall(attempt,n+1)
                if not valid_call then hud_warn('HUD retry failed: '..tostring(err)) end
            end)
        end)
    end
    attempt(1)
end
local MODE_LABELS={
    [MODE_DEFAULT]="模式 1/4 · 红队自主清图(忽略队长) | 蓝队服从命令，完成后护航/善后",
    [MODE_TEAM_AUTO]="模式 2/4 · 全队自动 | 两队自主执行，队长指令优先",
    [MODE_FULL_AUTO]="模式 3/4 · 完全自主 | 两队持续清图、上报和收集",
    [MODE_OFF]="模式 4/4 · 完全关闭 | 停止自动派单，队长手动指挥",
}
local function notify_mode()
    local text="[SWAT] "..MODE_LABELS[mode]
    log("[MODE] F8 -> "..text)
    hud_show_caption(text,mode)
end

local function after(ms, fn)
    ExecuteWithDelay(ms, function()
        local ok_thread,thread_err=pcall(function()
            ExecuteInGameThread(function()
                local ok,e=xpcall(fn,debug.traceback)
                if not ok then print("[" .. MOD_NAME .. "] [SCHED][CALLBACK_ERROR] " .. tostring(e) .. "\n") end
            end)
        end)
        if not ok_thread then print("[" .. MOD_NAME .. "] [SCHED][THREAD_ERROR] "..tostring(thread_err).."\n") end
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
    local reds=split_roles() and SWAT_AUTOPILOT_153_ROLES.team_members(ctx,"red") or {}
    local candidates=(#reds>0) and reds or ctx.swats
    for _, s in ipairs(candidates) do
        local l=loc(s.pawn)
        if l then v[#v+1]=dist(l,p) end
    end
    return best_mean(v, split_roles() and 2 or ACTIVE_SWAT, true) or 1e12
end

-- average depth of the leading SWATs past the door (positive = inside)
local function mean_depth(ctx)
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
local smart_dispatch -- defined below, game thread only

local function arm_red_dispatch(ctx, reason)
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
local function start_auto(ctx)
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
local function cancel_auto(ctx)
    ctx.auto_on = false
    log("[COMPAT] autopilot stopped; team/hostility state left unchanged")
end

-- ---------------------------------------------------------------- rescue: door open but SWATs outside
-- Same as the manual "move and clear" order (SC_MoveAndClear) on an ALREADY open door.
local function move_and_clear(ctx)
    local ok, err = own_order(function()
        ctx.mgr:GiveBreachAndClearCommand(ctx.door, BREACH.Move, team_sweep(), ctx.point,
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
    own_order(function() ctx.mgr:GiveMoveCommand(team_sweep(), ctx.point) end)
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

-- ---------------------------------------------------------------- SMART commander v1.2
-- The documented native team command is SWATManager:GiveSearchAndSecureCommand(
-- ETeamType::TT_SQUAD [5], FVector position, false).
-- It tells the GAME's AI to search/secure. It is not a direct ReportTarget or
-- EvidenceCollection call and must not be reported as completion until scoring changes.
-- No write to Changes in Game Mechanics, score, reports or evidence fields.
local function smartlog(s)
    if SMART_DEBUG then log("[SMART] " .. s) end
end

local function known_flag(o, fields)
    if not valid(o) then return nil end
    for _, field in ipairs(fields) do
        local ok, value = pcall(function() return o[field] end)
        if ok and type(value) == "boolean" then return value end
    end
    return nil
end

local function get_prop(o, field)
    if not valid(o) then return nil end
    local ok, value = pcall(function() return o[field] end)
    if ok then return value end
    return nil
end

local function object_id(o)
    if not valid(o) then return nil end
    local ok, fullname = pcall(function() return tostring(o:GetFullName()) end)
    if ok and fullname and not fullname:find("Default__",1,true) then return fullname end
    return nil
end

-- Do not enumerate every actor on every tick. All class aliases are optional:
-- a build where a class no longer exists simply yields no candidates.
local function find_objects(classes, limit)
    local output, seen = {}, {}
    for _, cls in ipairs(classes) do
        local ok, objects = pcall(FindAllOf, cls)
        if ok and objects then
            for _, o in ipairs(objects) do
                if #output >= limit then return output end
                local id = object_id(o)
                if id and not seen[id] then
                    seen[id] = true
                    output[#output+1] = {obj=o, id=id, short=name(o)}
                end
            end
        end
    end
    return output
end

-- Candidates are deliberately broad; resolved actor types are emitted in log
-- so users can send a real runtime class dump to refine them safely.
local GLOW_CLASSES = {
    "Glowstick", "GlowStick", "BP_Glowstick_C", "BP_GlowStick_C",
    "ChemLight", "BP_Chemlight_C", "BP_ChemLight_C", "GlowStickActor",
    "BP_ThrowingLight_C", "BP_DeployableGlowStick_C"
}
local EVIDENCE_COMPONENT_CLASSES = {"EvidenceComponent", "EvidenceActorComponent"}
local EVIDENCE_ACTOR_CLASSES = {
    "EvidenceActor", "BP_Evidence_C", "DroppedWeapon", "BP_DroppedWeapon_C",
    "WeaponEvidence", "EvidencePickup", "DroppedItem", "BP_DroppedItem_C"
}
local PERSON_CLASSES = {
    "ReadyOrNotCharacter", "BaseCharacter", "Character",
    "CyberneticsSuspect_C", "CyberneticsCivilian_C", "BP_Suspect_C", "BP_Civilian_C"
}

-- Query the running pawn's reflected ETeamType when available. Do not infer
-- RED from an officer merely being far from the captain if membership can be read.
-- If GetTeam() exposes only TT_SQUAD in this build, retain a spatial heuristic.
SWAT_AUTOPILOT_153_ROLES.swat_role=function(sw)
    if not sw or not valid(sw.pawn) then return nil end
    local ok, team=pcall(function() return sw.pawn:GetTeam() end)
    if not ok then return nil end
    local decoded=decode_team(team)
    if split_roles() and decoded==TEAM_RED then return "red" end
    if split_roles() and decoded==TEAM_BLUE then return "blue" end
    return nil
end

SWAT_AUTOPILOT_153_ROLES.team_members=function(ctx,which)
    local found={}
    for _,sw in ipairs(ctx.swats or {}) do
        if SWAT_AUTOPILOT_153_ROLES.swat_role(sw)==which then found[#found+1]=sw end
    end
    return found
end

-- Never substitute BLUE or all SWATs for a missing RED team when deciding
-- whether the requested element really reached a door.
SWAT_AUTOPILOT_153_ROLES.role_position_status=function(ctx,which,target)
    if not target then return 0,0,nil end
    local members=split_roles() and SWAT_AUTOPILOT_153_ROLES.team_members(ctx,which) or (ctx.swats or {})
    local total,within,nearest,farthest=0,0,math.huge,0
    for _,sw in ipairs(members) do
        local p=loc(sw.pawn)
        if p then
            total=total+1
            local d=dist(p,target)
            if d<nearest then nearest=d end
            if d>farthest then farthest=d end
            if d<=SWAT_AUTOPILOT_SWEEP_CFG.stage_ready_radius then within=within+1 end
        end
    end
    return total,within,(nearest<math.huge and nearest or nil),farthest
end

SWAT_AUTOPILOT_153_ROLES.door_stage_ready=function(ctx,role,point)
    local total,within,nearest,farthest=SWAT_AUTOPILOT_153_ROLES.role_position_status(ctx,role,point)
    -- Require the whole surviving element (normally 2 members) within
    -- the staging radius, and at least one member close enough to the door.
    return total>0 and within>=math.min(2,total)
        and nearest~=nil and nearest<=SWAT_AUTOPILOT_SWEEP_CFG.stage_near_radius,total,within,nearest,farthest
end

local function command_origin(ctx,which)
    which=which or "red"
    local player_pos=valid(ctx.pc) and loc(ctx.pc.Pawn) or nil
    local entries={}
    local known=split_roles() and SWAT_AUTOPILOT_153_ROLES.team_members(ctx,which) or {}
    local source=(#known>0) and known or (ctx.swats or {})
    for _,s in ipairs(source) do
        local p=loc(s.pawn)
        if p then entries[#entries+1]={pos=p,d=player_pos and dist(p,player_pos) or 0} end
    end
    if #entries==0 then return player_pos end
    -- Only use distance as a fallback when a reflected team identity is not
    -- available. RED tends to be farther ahead; BLUE stays near the captain.
    if #known==0 and split_roles() then
        table.sort(entries,function(a,b)
            if which=="blue" then return a.d<b.d end
            return a.d>b.d
        end)
    end
    local n=(#known>0 or not split_roles()) and #entries or math.min(2,#entries)
    local x,y,z=0,0,0
    for i=1,n do
        local p=entries[i].pos
        x=x+p.X;y=y+p.Y;z=z+p.Z
    end
    return {X=x/n,Y=y/n,Z=z/n}
end

-- The out-parameter convention is documented by MissionObjectiveCounter:
-- one fresh Lua table per out-parameter, values indexed by declared field name.
local function get_score_count(mgr, fname, keys)
    if not valid(mgr) then return nil,nil end
    local args={}
    for i=1,#keys do args[i]={} end
    local ok=pcall(function() mgr[fname](mgr, table.unpack(args)) end)
    if not ok then return nil,nil end
    local out={}
    for _,key in ipairs(keys) do
        for _,arg in ipairs(args) do
            if arg[key]~=nil then out[key]=tonumber(arg[key]); break end
        end
    end
    return out[keys[1]],out[keys[2]]
end

-- MissionObjectiveCounter documents the reflected three-out-argument signature.
-- Unknown or malformed objective values MUST remain nil, never be treated as 0.
SWAT_AUTOPILOT_1517_OBJECTIVES={}
function SWAT_AUTOPILOT_1517_OBJECTIVES.snapshot(mgr)
    if not valid(mgr) then return nil,nil,nil end
    local a,b,c={},{},{}
    local ok=pcall(function() mgr:GetObjectiveCompletionStatus(a,b,c) end)
    if not ok then return nil,nil,nil end
    local complete,failed,total=tonumber(a.ObjectivesComplete),
        tonumber(b.ObjectivesFailed),tonumber(c.TotalObjectives)
    if not (complete and failed and total and total>0 and complete>=0
        and failed>=0 and complete<=total and failed<=total) then
        return nil,nil,nil
    end
    return complete,failed,total
end

-- Only game-reported full mission objective completion can halt new RED door
-- scheduling, never 'all reports/evidence collected' by itself. Require two
-- stable reads and no known safe actor work. No mission-score writes occur.
function SWAT_AUTOPILOT_1517_OBJECTIVES.confirmed(ctx,score,t)
    local complete=score and score.oc
    local failed=score and score.of
    local total=score and score.ot
    if not (total and total>0 and complete==total and failed==0)
        or #(ctx.smart_people or {})>0 or #(ctx.smart_restrain or {})>0
        or #(ctx.smart_evidence or {})>0 then
        ctx.mission_completion_since=nil
        return false
    end
    if not ctx.mission_completion_since then
        ctx.mission_completion_since=t
        return false
    end
    return t-ctx.mission_completion_since>=SWAT_AUTOPILOT_SWEEP_CFG.mission_finish_confirm_s
end

local function score_snapshot(ctx)
    if not valid(ctx.scoring) then
        local ok,sm=pcall(FindFirstOf,"ScoringManager")
        if ok then ctx.scoring=sm end
    end
    local ec, et = get_score_count(ctx.scoring,"GetEvidenceCount",{"EvidenceCollected","TotalEvidence"})
    local rc, rt = get_score_count(ctx.scoring,"GetReportCount",{"ReportedCount","TotalReports"})
    local oc, of, ot=SWAT_AUTOPILOT_1517_OBJECTIVES.snapshot(ctx.scoring)
    return {
        ec=ec, et=et, rc=rc, rt=rt, oc=oc, of=of, ot=ot,
        ep=(ec~=nil and et~=nil) and math.max(0,et-ec) or nil,
        rp=(rc~=nil and rt~=nil) and math.max(0,rt-rc) or nil,
    }
end

local function evidence_is_done(comp, actor)
    -- Existing reversal notes: EEvidenceActorState Collected=1; values are
    -- not assumed to have stable Lua enum wrappers across game versions.
    local state=get_prop(comp,"EvidenceState") or get_prop(actor,"EvidenceState")
    if state~=nil then
        local as_number=tonumber(state)
        if as_number==1 then return true end
        local as_string=tostring(state)
        if as_string=="Collected" or as_string:match("%.Collected$") then return true end
    end
    return known_flag(comp,{"bIsCollected","bCollected","bIsSecured"})==true
        or known_flag(actor,{"bIsSecured","bSecured","bCollected","bIsCollected"})==true
end

local function inserted(target, seen, obj, pos, kind, label)
    local id=object_id(obj)
    if not id or not pos then return end
    -- Keep report and restraint task identities separate; reporting is a prerequisite
    -- for restraint, not an action to schedule afterward.
    if kind=='restrain' then id=id..':restrain' end
    if seen[id] then return end
    seen[id]=true
    target[#target+1]={id=id, obj=obj, pos=pos, kind=kind, label=label or name(obj)}
end

local function scan_world(ctx, t)
    if ctx.smart_world_t and t-ctx.smart_world_t<SMART_TARGET_SCAN_S then return end
    ctx.smart_world_t=t
    ctx.smart_glows,ctx.smart_evidence,ctx.smart_people,ctx.smart_restrain={}, {}, {}, {}
    -- Observed nearby inactive suspects define only LOCAL cleanup anchors, not
    -- proven room clearance. No killer attribution is queried or required.
    ctx.smart_aftermath_anchors,ctx.smart_active_suspects={},{}
    local seen_evidence,seen_people,seen_restrain={}, {}, {}
    for _,item in ipairs(find_objects(GLOW_CLASSES,500)) do
        local p=loc(item.obj)
        if p then
            local ok,parent=pcall(function() return item.obj:GetAttachParentActor() end)
            if not ok or not valid(parent) then ctx.smart_glows[#ctx.smart_glows+1]=p end
        end
    end
    for _,item in ipairs(find_objects(EVIDENCE_COMPONENT_CLASSES,550)) do
        local comp=item.obj
        local owner=get_prop(comp,"Owner")
        if not valid(owner) then
            local ok,a=pcall(function() return comp:GetOwner() end)
            if ok then owner=a end
        end
        if valid(owner) and not evidence_is_done(comp,owner) then
            local p=loc(owner)
            local n=name(owner):lower()
            local collectable=nil
            pcall(function() collectable=comp:CanBeCollected() end)
            local attached=false
            pcall(function() attached=valid(owner:GetAttachParentActor()) end)
            -- Never chase helmets, optics, armour or attached SWAT equipment.
            -- CanBeCollected() is an actual reflected UEvidenceComponent method.
            local blocked_name=n:find("armour",1,true) or n:find("armor",1,true)
                or n:find("helmet",1,true) or n:find("nvg",1,true)
                or n:find("breach",1,true) or n:find("equip",1,true)
            if p and collectable~=false and not attached and not blocked_name
                and not n:find("collectedevidence",1,true) then
                inserted(ctx.smart_evidence,seen_evidence,owner,p,"evidence",name(owner))
            end
        end
    end
    for _,item in ipairs(find_objects(EVIDENCE_ACTOR_CLASSES,350)) do
        local n=item.short:lower()
        local attached=false
        pcall(function() attached=valid(item.obj:GetAttachParentActor()) end)
        local collectible=nil
        pcall(function() collectible=item.obj:CanBeCollected() end)
        if not n:find("collectedevidence",1,true)
            and not attached and collectible~=false and not evidence_is_done(nil,item.obj) then
            inserted(ctx.smart_evidence,seen_evidence,item.obj,loc(item.obj),"evidence",item.short)
        end
    end
    for _,item in ipairs(find_objects(PERSON_CLASSES,650)) do
        local id=item.id:lower()
        if (id:find("suspect",1,true) or id:find("civilian",1,true)
            or id:find("hostage",1,true) or id:find("criminal",1,true))
            and not id:find("swat",1,true) and not id:find("player",1,true) then
            local person=item.obj
            local reported=known_flag(person,{"bIsReported","bReported","bHasBeenReported","bWasReported"})
            local dead=known_flag(person,{"bIsDead","bDead"})
            local incapacitated=known_flag(person,{"bIsIncapacitated","bIncapacitated","bIsUnconscious"})
            local arrested=known_flag(person,{"bIsArrested","bArrested","bHandcuffed","bIsHandcuffed","bIsRestrained"})
            local surrendered=known_flag(person,{"bIsSurrendered","bSurrendered","bHasSurrendered","bIsCompliant"})
            if surrendered~=true and dead~=true and incapacitated~=true
                and arrested~=true then
                -- Only query living, unrestrained suspects/civilians. The
                -- native helper is used elsewhere in this mod, but an error
                -- must never be interpreted as compliance.
                local ok,value=pcall(function() return person:IsSurrendered() end)
                if ok and value==true then surrendered=true end
            end
            local position=loc(person)
            local suspect=id:find('suspect',1,true) or id:find('criminal',1,true)
            if suspect and position then
                if dead==true or incapacitated==true then
                    ctx.smart_aftermath_anchors[#ctx.smart_aftermath_anchors+1]=position
                elseif arrested~=true and surrendered~=true then
                    -- Unknown/alive suspects block our 'safe pocket' preference,
                    -- but native SWAT remains responsible for engagement.
                    ctx.smart_active_suspects[#ctx.smart_active_suspects+1]=position
                end
            end
            -- Report first, THEN restrain any still-unsecured safe person,
            -- including dead/ragdoll or incapacitated suspects and civilians.
            -- Ready or Not permits restraining downed bodies after reporting;
            -- dead is NOT the same as already handcuffed. Surrendered living
            -- people follow the same report prerequisite. Missing report state
            -- fails closed for restraint; do not fabricate either actor state.
            local safe_person=(dead==true or incapacitated==true
                or arrested==true or surrendered==true)
            if reported~=true and safe_person then
                inserted(ctx.smart_people,seen_people,person,position,'report',item.short)
            elseif reported==true and arrested~=true
                and (dead==true or incapacitated==true or surrendered==true) then
                inserted(ctx.smart_restrain,seen_restrain,person,position,'restrain',item.short)
            end
        end
    end
    if not ctx.smart_classes_logged then
        ctx.smart_classes_logged=true
        smartlog('[PRIORITY] clear threats > report > restrain/rescue > evidence; only native AI applies combat and arrest rules')
        smartlog(string.format("discovery: glowsticks=%d evidence=%d restrain=%d reportable=%d",
            #ctx.smart_glows,#ctx.smart_evidence,#ctx.smart_restrain,#ctx.smart_people))
        if #ctx.smart_glows==0 then
            smartlog("no glowstick actor recognized: will avoid repeated VISITED doors, but cannot prove glow-marked rooms")
        end
        if #ctx.smart_evidence==0 and #ctx.smart_people==0 and #ctx.smart_restrain==0 then
            smartlog("no reflected targets: native local SearchAndSecure will be used when counters are pending")
        end
    end
end

local function glow_marked(ctx,point)
    if not point then return false end
    for _,g in ipairs(ctx.smart_glows or {}) do
        if math.abs(g.Z-point.Z)<=SMART_FLOOR_HEIGHT and dist2d(g,point)<=SMART_GLOW_RADIUS then
            return true
        end
    end
    return false
end

local function attempts_ok(ctx,id,t)
    if ctx.smart_resolved and ctx.smart_resolved[id] then return false end
    -- Mission-local failure quarantine is distinct from the old dispatch
    -- attempt counter. A successful native Lua return is not AI task success.
    local failure=ctx.smart_door_failures and ctx.smart_door_failures[id]
    if failure and t<(failure.retry_at or 0) then return false end
    local a=ctx.smart_attempts and ctx.smart_attempts[id]
    if not a then return true end
    local cooldown=(a.n>=SMART_MAX_ATTEMPTS) and SWAT_AUTOPILOT_SWEEP_CFG.retry_backoff_s or SMART_TASK_S
    return t-a.t>=cooldown
end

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

local function closest_target(ctx, origin, list, t, avoid_slot, skip)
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


-- v1.5.19: after observed threat reduction, REPORT before restraining,
-- then collect physical evidence regardless of who neutralized a suspect.
-- This is a proximity pocket, NOT a reliable room ID or proof all threats died.
SWAT_AUTOPILOT_1518_AFTERMATH={}
function SWAT_AUTOPILOT_1518_AFTERMATH.safe_anchors(ctx,origin)
    if not origin then return {} end
    local cfg=SWAT_AUTOPILOT_SWEEP_CFG
    local safe={}
    for _,anchor in ipairs(ctx.smart_aftermath_anchors or {}) do
        if math.abs(origin.Z-anchor.Z)<=SMART_FLOOR_HEIGHT
            and dist(origin,anchor)<=cfg.aftermath_origin_radius then
            local threat=false
            for _,p in ipairs(ctx.smart_active_suspects or {}) do
                if math.abs(p.Z-anchor.Z)<=SMART_FLOOR_HEIGHT
                    and dist(p,anchor)<=cfg.aftermath_radius then
                    threat=true;break
                end
            end
            if not threat then safe[#safe+1]=anchor end
        end
    end
    return safe
end
function SWAT_AUTOPILOT_1518_AFTERMATH.within(safe,item)
    if not (item and item.pos) then return false end
    for _,anchor in ipairs(safe) do
        if math.abs(item.pos.Z-anchor.Z)<=SMART_FLOOR_HEIGHT
            and dist(item.pos,anchor)<=SWAT_AUTOPILOT_SWEEP_CFG.aftermath_radius then
            return true
        end
    end
    return false
end
function SWAT_AUTOPILOT_1518_AFTERMATH.safe_pocket(ctx,origin,item)
    return SWAT_AUTOPILOT_1518_AFTERMATH.within(
        SWAT_AUTOPILOT_1518_AFTERMATH.safe_anchors(ctx,origin),item)
end
function SWAT_AUTOPILOT_1518_AFTERMATH.pick(ctx,origin,t,avoid_slot,skip,limit)
    if not origin then return nil,0 end
    local cfg=SWAT_AUTOPILOT_SWEEP_CFG
    local selected=nil
    local pending=0
    -- Evaluate nearby threats once, not once for every evidence/actor pair.
    local safe=SWAT_AUTOPILOT_1518_AFTERMATH.safe_anchors(ctx,origin)
    -- Cleanup follows the maintainer's observed in-game prerequisite:
    -- clear threats, then REPORT, then restrain/rescue, lastly evidence.
    -- A cooldown or manual handoff
    -- in a higher-priority group cannot silently promote evidence.
    -- All actor completion remains verified individually, not by global score.
    local high_priority_seen=false
    for _,list in ipairs({ctx.smart_people or {},ctx.smart_restrain or {},ctx.smart_evidence or {}}) do
        local best,best_dist=nil,nil
        local group_pending=0
        for _,item in ipairs(list) do
            if item.pos then
                local d=dist(origin,item.pos)
                if (not limit or d<=limit)
                    and SWAT_AUTOPILOT_1518_AFTERMATH.within(safe,item) then
                    pending=pending+1
                    group_pending=group_pending+1
                    local claimed=(avoid_slot and ctx[avoid_slot] and ctx[avoid_slot].id==item.id)
                    if not claimed and attempts_ok(ctx,item.id,t)
                        and not (skip and skip(item)) and (not best_dist or d<best_dist) then
                        best,best_dist=item,d
                    end
                end
            end
        end
        if group_pending>0 and not high_priority_seen then
            high_priority_seen=true
            selected=best
        end
    end
    if selected then selected.aftermath=true end
    -- RED and BLUE maintain independent bounded cleanup leases.
    ctx.aftermath_hold_times=ctx.aftermath_hold_times or {}
    local lease=avoid_slot or 'gold'
    if pending>0 then
        if not ctx.aftermath_hold_times[lease] then ctx.aftermath_hold_times[lease]=t end
        if t-(ctx.aftermath_log_t or -1e9)>=cfg.aftermath_log_s then
            ctx.aftermath_log_t=t
            smartlog(string.format('[AFTERMATH][LOCAL] observed pending=%d chosen=%s; clear threats > report > restrain > evidence; no all-clear inference',
                pending,selected and tostring(selected.kind) or 'COOLDOWN'))
        end
    else
        ctx.aftermath_hold_times[lease]=nil
    end
    return selected,pending
end
function SWAT_AUTOPILOT_1518_AFTERMATH.hold(ctx,pending,t,avoid_slot)
    local since=ctx.aftermath_hold_times and ctx.aftermath_hold_times[avoid_slot or 'gold']
    return pending>0 and since~=nil
        and t-since<SWAT_AUTOPILOT_SWEEP_CFG.aftermath_hold_max_s
end

-- v1.5.17: don't take a near-captain, safely reportable actor away from BLUE
-- during default RED sweep. This is a bounded preference, not a reservation:
-- RED may retry after 15 s if BLUE never issues/finishes a safe task.
SWAT_AUTOPILOT_1517_COORDINATION={}
function SWAT_AUTOPILOT_1517_COORDINATION.defer_to_blue(ctx,item,t)
    if not (mode==MODE_DEFAULT and split_roles() and item and item.pos and valid(ctx.pc)
        and valid(ctx.pc.Pawn) and not role_blocked(ctx,'blue') and not ctx.blue_manual
        and not ctx.guard_task and not ctx.blue_protect_until) then return false end
    local captain=loc(ctx.pc.Pawn)
    if not captain or dist(captain,item.pos)>GUARD_TASK_RADIUS
        or math.abs(captain.Z-item.pos.Z)>SMART_FLOOR_HEIGHT then return false end
    local blue=SWAT_AUTOPILOT_153_ROLES.team_members(ctx,'blue')
    if #blue==0 then return false end
    local member_near=false
    for _,sw in ipairs(blue) do
        local p=loc(sw.pawn)
        if p and dist(p,captain)<=GUARD_REJOIN_RADIUS then member_near=true end
    end
    if not member_near then return false end
    ctx.blue_handoff=ctx.blue_handoff or {}
    local since=ctx.blue_handoff[item.id]
    if not since then
        ctx.blue_handoff[item.id]=t
        return true
    end
    return t-since<SWAT_AUTOPILOT_SWEEP_CFG.blue_handoff_s
end

-- A close stationary pair is a congestion SYMPTOM, not proof of collision.
-- Do not invent unsafe offset NavMesh points or take over individual officers.
function SWAT_AUTOPILOT_1517_COORDINATION.crowding(ctx,role,task,t)
    if not (task and task.pos and task.stage_member_samples) then return false end
    if SWAT_AUTOPILOT_1512_NAV.role_tactical_busy(ctx,role) then return false end
    local members=split_roles() and SWAT_AUTOPILOT_153_ROLES.team_members(ctx,role) or (ctx.swats or {})
    if #members~=2 then return false end
    local positions={}
    for i,sw in ipairs(members) do
        local p=loc(sw.pawn)
        local prev=task.stage_member_samples[i]
        if not (p and prev and prev.motion_t and
            t-prev.motion_t>=SWAT_AUTOPILOT_SWEEP_CFG.crowding_near_s
            and dist(p,task.pos)>SWAT_AUTOPILOT_SWEEP_CFG.stage_ready_radius) then
            return false
        end
        positions[#positions+1]=p
    end
    return dist(positions[1],positions[2])<=SWAT_AUTOPILOT_SWEEP_CFG.crowding_member_gap
end

-- SDK-backed safe door eligibility. Native breach can dereference door
-- nav/stack-up internals. Reject non-interactive/decorative/AI-disabled doors
-- before ever giving them to a native command. This is NOT a reachability proof.
SWAT_AUTOPILOT_153_ROLES.door_commandable=function(door,front)
    if not valid(door) then return false end
    if known_flag(door,{"bCanPlayerInteract"})~=true then return false end
    if known_flag(door,{"bNoAutomaticClearing"})==true then return false end
    local key=front and "bCanIssueOrdersOnFrontSide" or "bCanIssueOrdersOnBackSide"
    if known_flag(door,{key})~=true then return false end
    local ok,only=pcall(function() return door:IsDoorwayOnly() end)
    if ok and only==true then return false end
    local ok2,sub=pcall(function() return door:IsNonMainSubdoor() end)
    if ok2 and sub==true then return false end
    return true
end

local function stackup_precheck(ctx,door,id,near,front,d,t)
    -- Do not travel thousands of units to learn that the destination side is
    -- disabled. IsStackUpDisabled is a read-only door query, not a breach.
    if door_open(door) then return false end
    ctx.smart_stack_cache=ctx.smart_stack_cache or {}
    local key=id..(front and ':F' or ':B')
    local cached=ctx.smart_stack_cache[key]
    if not cached or t>=cached.until_t then
        local ok,disabled=pcall(function() return door:IsStackUpDisabled(near) end)
        -- Only a DEFINITIVE true result excludes this door. Failed reflection
        -- is not evidence that it is unreachable; the staging guard remains.
        cached={disabled=(ok and disabled==true),until_t=t+((ok and disabled==true) and 55 or 15)}
        ctx.smart_stack_cache[key]=cached
    end
    return cached.disabled
end

-- Loosely informed by Nexus frontier/recovery reports, implemented here from
-- scratch with existing snapshots only (no external mod assets or binary hooks).
-- A failed doorway can be revisited once ONLY from a different region after
-- its normal quarantine; elapsed time alone never makes it eligible.
SWAT_AUTOPILOT_1514_ROUTING={}
function SWAT_AUTOPILOT_1514_ROUTING.rearm_open(ctx,item,exhausted,origin,t,can_retry,is_open)
    if not (exhausted and is_open and can_retry and origin and exhausted.origin) then return false end
    local cfg=SWAT_AUTOPILOT_SWEEP_CFG
    return not (ctx.smart_open_rearmed and ctx.smart_open_rearmed[item.id])
        and t-(exhausted.t or t)>=cfg.open_door_rearm_s
        and dist(origin,exhausted.origin)>=cfg.open_door_rearm_dist
end
function SWAT_AUTOPILOT_1514_ROUTING.mark_rearm(ctx,item)
    -- Scanning candidates must not consume the one-time rearm. Only a
    -- successfully submitted native move can commit a route opportunity.
    if not item.open_retest or not (ctx.smart_open_exhausted
        and ctx.smart_open_exhausted[item.id]) then return false end
    ctx.smart_open_rearmed=ctx.smart_open_rearmed or {}
    if ctx.smart_open_rearmed[item.id] then return false end
    ctx.smart_open_rearmed[item.id]=true
    ctx.smart_open_exhausted[item.id]=nil
    smartlog('[NAV][OPEN_REARM] '..tostring(item.label)
        ..' one repositioned-route retry submitted; not cleared / not NavMesh verified')
    return true
end

-- v1.5.16: an OBSERVED crossing graph, not a guessed room/NavMesh map.
-- Only the plane-crossing verifier adds confirmed edges. We never join two
-- doors merely because their threat anchors are near each other across a wall.
SWAT_AUTOPILOT_1516_GRAPH={}
function SWAT_AUTOPILOT_1516_GRAPH.record_crossing(ctx,task,role,t)
    if not (task and task.id and task.pos and task.far) then return false end
    ctx.smart_route_graph=ctx.smart_route_graph or {edges={},recent={}}
    local graph=ctx.smart_route_graph
    if graph.edges[task.id] then return false end
    local entry={door=task.id,from=task.pos,to=task.far,role=role,t=t}
    graph.edges[task.id]=entry
    graph.recent[#graph.recent+1]=entry
    ctx.smart_nav_stats=ctx.smart_nav_stats or {submitted=0,failed=0,crossed=0,retried=0}
    ctx.smart_nav_stats.crossed=ctx.smart_nav_stats.crossed+1
    if #graph.recent>24 then table.remove(graph.recent,1) end
    smartlog(string.format('[ROUTE][CROSSED] %s door=%s confirmed_edges=%d; no room-clear or NavMesh claim',
        tostring(role),tostring(task.label or task.id),#graph.recent))
    return true
end
function SWAT_AUTOPILOT_1516_GRAPH.frontier_bonus(ctx,role,origin,item,near,t,is_open,failed)
    if not (role=='red' and origin and item and near) or is_open or failed then return 0 end
    local graph=ctx.smart_route_graph
    if not graph then return 0 end
    local cfg=SWAT_AUTOPILOT_SWEEP_CFG
    local best=0
    for _,edge in ipairs(graph.recent or {}) do
        if edge.role==role and edge.door~=item.id and edge.to
            and t-edge.t>=0 and t-edge.t<=cfg.frontier_anchor_near_s
            and math.abs(origin.Z-edge.to.Z)<=SMART_FLOOR_HEIGHT
            and math.abs(near.Z-edge.to.Z)<=SMART_FLOOR_HEIGHT then
            local d1,d2=dist(origin,edge.to),dist(near,edge.to)
            if d1<=cfg.frontier_anchor_origin_radius
                and d2<=cfg.frontier_anchor_candidate_radius then
                local bonus=math.min(cfg.frontier_max_bonus,
                    math.max(0,cfg.frontier_max_bonus-d2*0.13))
                if bonus>best then best=bonus end
            end
        end
    end
    return best
end
function SWAT_AUTOPILOT_1516_GRAPH.health(ctx,t)
    if not ctx or t-(ctx.smart_nav_health_log_t or -1e9)<45 then return end
    ctx.smart_nav_health_log_t=t
    local m=ctx.smart_nav_stats or {}
    smartlog(string.format('[NAV][HEALTH] submitted=%d failed=%d real_crossings=%d move_retries=%d; crossings are NOT room clears',
        m.submitted or 0,m.failed or 0,m.crossed or 0,m.retried or 0))
end
-- End v1.5.16 observed crossing graph.

local function closest_room(ctx, origin, t, avoid_slot)
    -- Enumerate ALL loaded Door actors, cache per mission to bound UE scans.
    if not ctx.smart_doors or t-(ctx.smart_doors_t or -1e9)>=SWAT_AUTOPILOT_SWEEP_CFG.door_cache_s then
        ctx.smart_doors=find_objects({"Door"},math.huge)
        ctx.smart_doors_t=t
        if not ctx.smart_doors_logged then
            ctx.smart_doors_logged=true
            smartlog("[GLOBAL] loaded Door candidates="..tostring(#ctx.smart_doors).." (no distance or floor gate)")
        end
    end
    local best,best_d
    local stats={invalid=0,threat=0,disabled=0,glow=0,visited=0,cooldown=0,eligible=0,open_exhausted=0}
    for _,item in ipairs(ctx.smart_doors) do
        local door=item.obj
        if valid(door) then
            local ok,a,b=pcall(function() return door.FrontThreat,door.BackThreat end)
            local pa=ok and valid(a) and loc(a) or nil
            local pb=ok and valid(b) and loc(b) or nil
            if pa and pb then
                local front=dist(origin,pa)<=dist(origin,pb)
                local near=front and pa or pb
                local far=front and pb or pa
                local d=dist(origin,near)
                local claimed=(avoid_slot and ctx[avoid_slot] and ctx[avoid_slot].id==item.id)
                -- Height difference changes priority, never eligibility. A
                -- second-floor objective must remain available when ground
                -- floor work is done.
                local can=SWAT_AUTOPILOT_153_ROLES.door_commandable(door,front)
                local is_open=door_open(door)
                local is_glow=glow_marked(ctx,far)
                local is_visited=ctx.smart_visited[item.id]
                local exhausted=ctx.smart_open_exhausted and ctx.smart_open_exhausted[item.id]
                local can_retry=attempts_ok(ctx,item.id,t)
                local failed=ctx.smart_door_failures and ctx.smart_door_failures[item.id]
                local open_retest=SWAT_AUTOPILOT_1514_ROUTING.rearm_open(
                    ctx,item,exhausted,origin,t,can_retry,is_open)
                -- A door that CHANGED from shut to open is a new route.
                -- Allow immediate safe open-door traversal even if its previous
                -- closed-side stack-up attempt is cooling down.
                if not can_retry and is_open and failed and failed.was_open==false
                    and t-(failed.t or t)>=7 then can_retry=true end
                local blocked_stack=(can and not is_glow and not is_visited
                    and (not exhausted or open_retest) and can_retry)
                    and stackup_precheck(ctx,door,item.id,near,front,d,t) or false
                if blocked_stack and t-(ctx.smart_precheck_log_t or -1e9)>=14 then
                    ctx.smart_precheck_log_t=t
                    smartlog('[FAST][PRECHECK_SKIP] native stack-up disabled before RED travel: '..tostring(item.short))
                end
                if not can or blocked_stack then stats.disabled=stats.disabled+1
                elseif is_glow then stats.glow=stats.glow+1
                elseif is_visited then stats.visited=stats.visited+1
                elseif exhausted and not open_retest then stats.open_exhausted=stats.open_exhausted+1
                elseif not can_retry then stats.cooldown=stats.cooldown+1
                else stats.eligible=stats.eligible+1 end
                if can and not blocked_stack and not claimed and not is_glow and not is_visited
                    and (not exhausted or open_retest) and can_retry then
                    local non_main=false
                    pcall(function() non_main=door:IsNonMainSubdoor()==true end)
                    if not non_main then
                        local floor_delta=math.abs(origin.Z-near.Z)
                        -- Prefer actual unopened frontiers; open doors are
                        -- eligible only when there is a useful route to try.
                        -- Never reward repeatedly failed open-door navigation.
                        local frontier_role=(avoid_slot=='smart_task') and 'blue' or 'red'
                        local frontier_bonus=SWAT_AUTOPILOT_1516_GRAPH.frontier_bonus(
                            ctx,frontier_role,origin,item,near,t,is_open,failed)
                        local score=d + (floor_delta>SMART_FLOOR_HEIGHT and floor_delta*1.5 or 0)
                            + (is_open and SWAT_AUTOPILOT_SWEEP_CFG.open_door_priority_penalty or 0)
                            + (failed and failed.n or 0)*180 - frontier_bonus
                        if not best_d or score<best_d then
                            best={kind="door",obj=door,id=item.id,pos=near,far=far,front=front,
                                label=item.short,open_retest=open_retest,frontier_bonus=frontier_bonus}
                            best_d=score
                        end
                    end
                end
            else
                stats.threat=stats.threat+1
            end
        else
            stats.invalid=stats.invalid+1
        end
    end
    if best and (best.frontier_bonus or 0)>0
        and t-(ctx.frontier_bias_log_t or -1e9)>=18 then
        ctx.frontier_bias_log_t=t
        smartlog(string.format('[ROUTE][FRONTIER] %s preference=%.0f based on prior confirmed crossing; not a proven connected room',
            tostring(best.label),best.frontier_bonus))
    end
    if not best and t-(ctx.red_no_route_report_t or -1e9)>=20 then
        ctx.red_no_route_report_t=t
        smartlog(string.format('[RECOVERY][NO_ROUTE] doors=%d valid_choices=%d quarantined=%d open_route_exhausted=%d visited=%d glow=%d command_disabled=%d missing_threat=%d invalid=%d; no safe native path confirmed',
            #ctx.smart_doors,stats.eligible,stats.cooldown,stats.open_exhausted,stats.visited,stats.glow,stats.disabled,stats.threat,stats.invalid))
    end
    return best
end

local function probe_zone_id(p)
    -- Coarse region cache, not an actual room identifier.
    local function round_grid(v) return math.floor(v/SMART_PROBE_RANGE+0.5) end
    return string.format("probe:%d:%d:%d", round_grid(p.X),round_grid(p.Y),round_grid(p.Z))
end

local function probe_nearby(ctx,origin,t)
    if not origin then return nil end
    local id=probe_zone_id(origin)
    if attempts_ok(ctx,id,t) and not ctx.smart_visited[id] then
        return {kind="search",id=id,pos=origin,label="local SearchAndSecure"}
    end
    return nil
end

local function record_attempt(ctx,item,t)
    local prev=ctx.smart_attempts[item.id]
    ctx.smart_attempts[item.id]={n=(prev and prev.n or 0)+1,t=t}
end

-- NAV 1.5.12: Tactical activity is a finite grace period, never infinite
-- immunity. Movement-only activities do not explain a motionless pawn.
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
function SWAT_AUTOPILOT_1516_COMMAND.begin(ctx,task,phase,t)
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
        if valid(sw.pawn) then
            -- Actor identity rather than list index: officers may reorder.
            local id=object_id(sw.pawn)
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
                    if okname and SWAT_AUTOPILOT_1516_COMMAND.accepts(task,act) then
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

local function issue_task(ctx,item,t,score,team,slot_name)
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
        step=='approach' and 'APPROACH' or 'SEARCH',t)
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
    SWAT_AUTOPILOT_1516_COMMAND.begin(ctx,task,'TRAVERSE',t)
    SWAT_AUTOPILOT_1512_NAV.traverse_motion(ctx,role,task,t)
    smartlog('[NAV][TRAVERSE]'..' open; offset into room='..
        tostring(SWAT_AUTOPILOT_SWEEP_CFG.open_door_offset)..' units; reason='..tostring(reason))
    return true
end

local function current_task_result(ctx,t,score,slot_name)
    slot_name=slot_name or "smart_task"
    local task=ctx[slot_name]
    if not task then return false end
    SWAT_AUTOPILOT_1516_COMMAND.poll(ctx,task,task.role or
        (slot_name=='guard_task' and 'blue' or 'red'),t)
    if task.kind=="door" and task.step=="approach" then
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

-- ---------------------------------------------------------------- independent BLUE autonomous tasking (modes 2 and 3)
-- Red/Blue only; GOLD fallback is handled once by the RED planner. Neither
-- branch issues a direct report/evidence RPC: native SearchAndSecure does it.
local function blue_auto_dispatch(ctx,t)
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
local function is_guard_clearly_busy(ctx,t)
    -- A RED clearing activity must never freeze BLUE escort, and the reverse
    -- also holds. If the runtime does not report a team for this controller,
    -- task ownership/cooldown are safer than a global last-activity lock.
    return t-((ctx.team_activity_t or {}).blue or -1e9)<SMART_ACTIVITY_GRACE_S
end
local function guard_rejoin(ctx,t,protective)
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

function SWAT_AUTOPILOT_158_GUARD.blue_suspect_still_threatening(o)
    if not valid(o) then return false end
    local ok,is_suspect=pcall(function() return o:IsSuspect() end)
    if not ok or is_suspect~=true then return false end
    local surrender_ok,surrender_anim=pcall(function() return o:GetIsSurrenderAnimPlaying() end)
    if surrender_ok and surrender_anim==true then return false end
    -- Fail closed. We must never direct a combat response at somebody whose
    -- surrender / arrest state cannot be established from native data.
    for _,fn in ipairs({'IsSurrendered','IsArrested','IsIncapacitated','IsDeadOrUnconscious'}) do
        local worked,flag=pcall(function() return o[fn](o) end)
        if not worked or type(flag)~='boolean' or flag then return false end
    end
    return true
end

function SWAT_AUTOPILOT_158_GUARD.blue_find_attacker_tracking_captain(ctx,player_pos)
    -- Narrow, read-only search. A suspect tracking the captain is a possible
    -- threat, but NOT proof that they fired the bullet. Never label them killer.
    local pawn=ctx.pc.Pawn
    local player_id=object_id(pawn)
    if not player_id then return nil end
    local seen,n={},0
    for _,cls in ipairs({'SuspectCharacter','CyberneticsSuspect_V2_C'}) do
        local ok,actors=pcall(FindAllOf,cls)
        if ok and type(actors)=='table' then
            for _,suspect in ipairs(actors) do
                n=n+1
                if n>64 then return nil end
                if valid(suspect) then
                    local id=object_id(suspect)
                    if id and not seen[id] then
                        seen[id]=true
                        local p=loc(suspect)
                        if p and dist(p,player_pos)<=SWAT_AUTOPILOT_158_GUARD.LOOK_RADIUS
                           and SWAT_AUTOPILOT_158_GUARD.blue_suspect_still_threatening(suspect) then
                            local okctl,c=pcall(function() return suspect:GetController() end)
                            if okctl and valid(c) then
                                local oktc,tc=pcall(function() return c.TargetingComponent end)
                                if oktc and valid(tc) then
                                    local oktarget,target=pcall(function() return tc:GetTrackedTarget() end)
                                    if oktarget and valid(target) and object_id(target)==player_id then
                                        return {label=name(suspect),pos=p,id=id}
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return nil
end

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
local function guard_dispatch(ctx,t)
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
local function guard_watch(s,ctx)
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

-- autopilot started because the squad was not advancing: if it loops on FallIn, go back to "move to the door"
local function watch_auto(s, ctx)
    -- SMART runner replaces the old FallIn/return-to-entry loop.
    if ctx and ctx.auto_on then return end
    if s ~= session then return end
    if not validate(ctx) then return end
    if not name(ctx.pc.Pawn):find("^BasePlayer") then return end
    if not ctx.auto_on then return end

    local n = ctx.fallin_n or 0
    ctx.fallin_n = 0
    if n >= FALLIN_THRESHOLD then ctx.fallin_streak = (ctx.fallin_streak or 0) + 1 else ctx.fallin_streak = 0 end
    if ctx.fallin_streak >= 2 then
        cancel_auto(ctx)
        own_order(function() ctx.mgr:GiveMoveCommand(team_sweep(), ctx.point) end)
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
            own_order(function() ctx.mgr:GiveMoveCommand(team_sweep(), ctx.point) end)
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
                after(TICK_MS, function() watch_auto(s, ctx) end)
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
                    after(TICK_MS, function() watch_auto(s, ctx) end)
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
local start_mission

-- ---------------------------------------------------------------- F8: four-state finite state machine
-- OFF disables this script's command dispatch; previously issued native game
-- commands may still finish. It never disables the game's ordinary SWAT AI.
local function toggle()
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
                if ctx.phase=="auto" then after(TICK_MS,function() watch_auto(session,ctx) end) end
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
local function watch_waiting()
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

-- ---------------------------------------------------------------- DamageTracker v1.3 (read-only)
-- Unreal's Receive*Damage UFunctions can expose the instigator controller and
-- damage-causing actor. OnTakeAnyDamage is a DELEGATE, not hookable via
-- UE4SS RegisterHook; therefore this module hooks the Receive* UFunctions.
-- Ready or Not may use custom damage paths: hook registration is NOT proof that
-- the game will call them. HP fallback never identifies an unknown attacker.
local DT_ON = true
SWAT_AUTOPILOT_DT_NATIVE_DAMAGE_HOOKS = false -- polling retained; unverified script damage hooks disabled during crash isolation
local DT_HP_POLL_MS = 700
local DT_DUP_WINDOW_S = 0.12
local DT_ASSOC_WINDOW_S = 2.5
local dt = {
    mission=0, hits=0, last_hit=nil, prev_hp=nil, player_id=nil,
    hp_comp=nil, hp_comp_check=0, hp_reader=nil, hook_status={},
    printed_no_health=false, last_warning_time=-1000,
    game_killer=nil, game_incapacitated=nil,game_source_seen={},player_ref=nil,
}

local function dt_log(msg)
    print("[DamageTracker] " .. msg .. "\n")
end

-- UE4SS RemoteParam:get() applies ONLY to parameters received from
-- RegisterHook. Direct UObject properties and UFunction return values are
-- ALREADY Lua values/UObject wrappers. Calling :get() on them can crash C++.
local function dt_hook_arg(param)
    if param == nil then return nil end
    local ok, value = pcall(function() return param:get() end)
    return ok and value or nil
end
local function dt_object(param)
    local o = dt_hook_arg(param) -- only used by optional native damage hooks
    return valid(o) and o or nil
end
local function dt_full_name(o)
    if not valid(o) then return "unknown" end
    local ok, value = pcall(function() return tostring(o:GetFullName()) end)
    if ok and value ~= "" then return value end
    return "unknown"
end
local function dt_short(o)
    if not valid(o) then return "unknown" end
    return name(o)
end
local function dt_number(value)
    -- Direct Lua numeric value, never attempt RemoteParam:get().
    local ok, num = pcall(function() return tonumber(value) end)
    if ok and num and num == num and math.abs(num) < 1e12 then return num end
    return nil
end
local function dt_member(o, member)
    if not valid(o) then return nil end
    local ok, value = pcall(function() return o[member] end)
    if ok then return value end -- UObject properties are NOT RemoteParam
    return nil
end
local function dt_invoke(o, fn)
    if not valid(o) then return nil end
    local ok, value = pcall(function() return o[fn](o) end)
    if ok then return value end -- function returns are NOT RemoteParam
    return nil
end

local function dt_is_local_victim(o)
    if not valid(o) then return false end
    local id = dt_full_name(o)
    local pc = player()
    if valid(pc) and valid(pc.Pawn) then
        dt.player_id = dt_full_name(pc.Pawn)
        dt.player_ref = pc.Pawn
        return id == dt.player_id
    end
    -- Following death, PlayerController.Pawn may be nil; reuse this mission's
    -- last known local Pawn, never a random BasePlayer from a coop lobby.
    return dt.player_id ~= nil and id == dt.player_id
end

local function dt_resolve_controller_pawn(controller)
    if not valid(controller) then return nil end
    local pawn = dt_member(controller, "Pawn")
    if valid(pawn) then return pawn end
    pawn = dt_invoke(controller, "GetPawn")
    if valid(pawn) then return pawn end
    return nil
end

local function dt_identity(instigator, causer)
    local inst_pawn = dt_resolve_controller_pawn(instigator)
    local pawn, origin = nil, "unknown"
    if valid(inst_pawn) then
        pawn, origin = inst_pawn, "InstigatedBy.Pawn"
    elseif valid(causer) then
        local raw = dt_invoke(causer,"GetInstigator")
        if valid(raw) then
            pawn, origin = raw, "DamageCauser.GetInstigator"
        else
            -- GetOwner can be a weapon, a pickup, or the WORLD. Do not label
            -- the owner as the shooter unless it actually looks like a pawn.
            local owner = dt_invoke(causer,"GetOwner")
            if valid(owner) then
                local nick = dt_short(owner):lower()
                if nick:find("swat",1,true) or nick:find("suspect",1,true)
                    or nick:find("civilian",1,true) or nick:find("player",1,true) then
                    pawn, origin = owner,"DamageCauser.GetOwner (inferred)"
                end
            end
        end
    end
    local category = "unknown"
    if valid(pawn) then
        local nick = dt_short(pawn):lower()
        if nick:find("swat",1,true) then category="SWAT teammate"
        elseif nick:find("suspect",1,true) then category="suspect"
        elseif nick:find("civilian",1,true) then category="civilian"
        elseif nick:find("player",1,true) then category="player"
        else category="unclassified actor" end
    end
    return pawn, origin, category
end

-- Disabled: KilledBy/IncapacitatedBy can contain stale UObject references,
-- and UE4SS IsValid()/get() itself may dereference invalid C++ memory.
-- Game attribution requires a properly validated event-based native interface,
-- not a 700ms property poll. HP-only telemetry remains available.
local function dt_check_game_source(_pawn)
    return nil
end

local function dt_read_hp(pawn)
    if not valid(pawn) then return nil, nil end
    -- The game's health may be exposed by the Pawn or its health component,
    -- depending on game build. Never write to any health property.
    local comp = dt_member(pawn,"CharacterHealthComponent")
        or dt_member(pawn,"HealthComponent")
    if not valid(comp) then
        if valid(dt.hp_comp) and dt_full_name(dt_invoke(dt.hp_comp,"GetOwner")) == dt_full_name(pawn) then
            comp=dt.hp_comp
        else
            local t=now()
            if t - (dt.hp_comp_check or 0) >= 8 then
                dt.hp_comp_check=t
                local ok, arr = pcall(FindAllOf,"CharacterHealthComponent")
                if ok and type(arr)=="table" then
                    for _,candidate in ipairs(arr) do
                        if valid(candidate) and dt_full_name(dt_invoke(candidate,"GetOwner")) == dt_full_name(pawn) then
                            comp=candidate; dt.hp_comp=candidate; break
                        end
                    end
                end
            end
        end
    end
    for _,obj in ipairs({comp or false,pawn}) do
        if valid(obj) then
            for _,fn in ipairs({"GetHealth","GetCurrentHealth","GetTotalHealth"}) do
                local n=dt_number(dt_invoke(obj,fn))
                if n then return n,dt_short(obj)..":"..fn.."()" end
            end
            for _,field in ipairs({"CurrentHealth","Health","TotalHealth"}) do
                local n=dt_number(dt_member(obj,field))
                if n then return n,dt_short(obj).."."..field end
            end
        end
    end
    return nil,nil
end

local function dt_format_hit(hit)
    if not hit then return "none" end
    return string.format("event=%s dmg=%s category=%s actor=%s origin=%s controller=%s causer=%s type=%s",
        hit.kind, hit.damage and string.format("%.1f",hit.damage) or "?",
        hit.category,hit.actor,hit.origin,hit.controller,hit.causer,hit.damage_type)
end

local function dt_on_damage(kind, victim, damage, dtype, instigator, causer)
    if not DT_ON then return end
    local o=dt_object(victim)
    if not dt_is_local_victim(o) then return end
    local amount=dt_number(dt_hook_arg(damage))
    if amount and amount <= 0 then return end
    local inst=dt_object(instigator)
    local cause=dt_object(causer)
    local type_obj=dt_object(dtype)
    local attacker,origin,category=dt_identity(inst,cause)
    local t=now()
    local causer_id=dt_full_name(cause)
    local controller_id=dt_full_name(inst)
    local prev=dt.last_hit
    -- UE can send both PointDamage and AnyDamage for the same hit. Do not count
    -- that duplicate as two bullets; preserve the more specific event label.
    if prev and t-prev.t<=DT_DUP_WINDOW_S and prev.causer==causer_id
        and prev.controller==controller_id and prev.damage==amount
        and prev.kind~=kind then
        if kind~="AnyDamage" then prev.kind=kind end
        return
    end
    local hp,hp_reader=dt_read_hp(o)
    local hit={t=t, kind=kind, damage=amount, actor=dt_short(attacker),
        category=category, origin=origin, controller=controller_id,
        causer=causer_id, damage_type=dt_full_name(type_obj), hp_before=hp}
    dt.last_hit=hit
    dt.hits=dt.hits+1
    dt_log("HIT #"..dt.hits.." "..dt_format_hit(hit)
        .." hp_before="..(hp and string.format("%.1f",hp) or "unknown")
        .." (event does NOT prove actual HP loss or death)")
    if hp and dt.prev_hp==nil then dt.prev_hp=hp end
    local mission_id=dt.mission
    after(180,function()
        if mission_id~=dt.mission then return end
        local pc=player()
        if not valid(pc) or not valid(pc.Pawn) then return end
        if dt_full_name(pc.Pawn)~=dt.player_id then return end
        -- The game's KilledBy field may be assigned after the pre-damage
        -- callback; checking shortly afterwards can catch that transition.
        -- No potentially stale attribution UObject dereference here.
        local hp_after=dt_read_hp(pc.Pawn)
        if hp_after and (hit.hp_before==nil or math.abs(hp_after-hit.hp_before)>0.01) then
            dt_log("POST_HIT_HP before="..(hit.hp_before and string.format("%.1f",hit.hp_before) or "unknown")
                .." after="..string.format("%.1f",hp_after)
                .." last_hit="..dt_format_hit(hit)
                .." (regeneration / armor / other mods may alter HP)")
        end
    end)
end

local function dt_on_any(ctx,dmg,dtype,inst,causer)
    local ok,err=pcall(dt_on_damage,"AnyDamage",ctx,dmg,dtype,inst,causer)
    if not ok then dt_log("AnyDamage callback error: "..tostring(err)) end
end
local function dt_on_point(ctx,dmg,dtype,hitloc,normal,component,bone,shot,inst,causer,hitinfo)
    local ok,err=pcall(dt_on_damage,"PointDamage",ctx,dmg,dtype,inst,causer)
    if not ok then dt_log("PointDamage callback error: "..tostring(err)) end
end
local function dt_on_radial(ctx,dmg,dtype,origin,hitinfo,inst,causer)
    local ok,err=pcall(dt_on_damage,"RadialDamage",ctx,dmg,dtype,inst,causer)
    if not ok then dt_log("RadialDamage callback error: "..tostring(err)) end
end

local function dt_poll()
    if not DT_ON then return end
    local pc=player()
    if valid(pc) and valid(pc.Pawn) then
        local pid=dt_full_name(pc.Pawn)
        if dt.player_id and pid~=dt.player_id then
            dt.prev_hp=nil; dt.hp_comp=nil; dt.hp_reader=nil
        end
        dt.player_id=pid
        dt.player_ref=pc.Pawn
        local hp,reader=dt_read_hp(pc.Pawn)
        if hp~=nil then
            if reader~=dt.hp_reader then
                dt.hp_reader=reader
                dt_log("HP reader="..reader)
            end
            local before=dt.prev_hp
            if before and hp<before-0.5 then
                local hit=dt.last_hit
                local recent=hit and now()-hit.t<=DT_ASSOC_WINDOW_S
                dt_log(string.format("HP_DROP %.1f -> %.1f | last_recent_hit=%s | %s",
                    before,hp,tostring(recent==true),recent and dt_format_hit(hit) or "attacker=unknown"))
            end
            if hp<=1.5 and (not before or before>1.5) then
                local hit=dt.last_hit
                local recent=hit and now()-hit.t<=DT_ASSOC_WINDOW_S
                dt_log("CRITICAL_HP="..string.format("%.1f",hp)
                    .." possible_last_attacker="..(recent and hit.actor or "unknown")
                    .." (NOT proof of a kill; 1 HP may be revived by HealthRegen)")
            end
            dt.prev_hp=hp
        elseif not dt.printed_no_health then
            dt.printed_no_health=true
            dt_log("HP reader unavailable on this build; Receive*Damage hooks remain active")
        end
    else
        -- Character may have been unpossessed after incapacitation/death.
        -- Inspect the cached player pawn only while the UObject remains valid.
        dt.prev_hp=nil
    end
    after(DT_HP_POLL_MS,dt_poll)
end

local function dt_new_mission()
    if dt.mission>0 then
        dt_log("PREVIOUS_MISSION_SUMMARY hits="..tostring(dt.hits)
            .." game_killed_by="..(dt.game_killer and dt.game_killer.source or "unknown")
            .." game_incapacitated_by="..(dt.game_incapacitated and dt.game_incapacitated.source or "unknown")
            .." last_hit="..dt_format_hit(dt.last_hit)
            .." | last hit alone is NOT proof of a kill")
    end
    dt.mission=dt.mission+1
    dt.hits=0; dt.last_hit=nil; dt.prev_hp=nil; dt.player_id=nil
    dt.hp_comp=nil; dt.hp_comp_check=0; dt.hp_reader=nil
    dt.game_killer=nil; dt.game_incapacitated=nil; dt.game_source_seen={}; dt.player_ref=nil
    dt.printed_no_health=false
    dt_log("MISSION #"..dt.mission.." started; HP-only telemetry, unsafe killer reference polling OFF")
end

local function dt_setup()
    if not DT_ON then return end
    local hooks={
        {"/Script/Engine.Actor:ReceiveAnyDamage",dt_on_any},
        {"/Script/Engine.Actor:ReceivePointDamage",dt_on_point},
        {"/Script/Engine.Actor:ReceiveRadialDamage",dt_on_radial},
    }
    for _,h in ipairs(SWAT_AUTOPILOT_DT_NATIVE_DAMAGE_HOOKS and hooks or {}) do
        local ok,pre,post=pcall(RegisterHook,h[1],h[2])
        dt.hook_status[h[1]]=ok and "registered" or "failed"
        dt_log("hook "..h[1].." -> "..(ok and "registered (not yet proven to fire in RoN)" or ("FAILED: "..tostring(pre))))
    end
    dt_log("unsafe KilledBy/IncapacitatedBy polling disabled; native damage hooks="..tostring(SWAT_AUTOPILOT_DT_NATIVE_DAMAGE_HOOKS))
    -- Passive monitoring. F8 only switches Autopilot; the tracker stays on.
    after(DT_HP_POLL_MS,dt_poll)
end

-- ---------------------------------------------------------------- init
watch_activities()
watch_waiting()
monitor_captain_commands()
dt_setup()

local ok, err = pcall(function()
    RegisterHook("/Script/ReadyOrNot.ReadyOrNotGameState:Multicast_OnGameStarted", function()
        dt_new_mission()
        session = session + 1
        local s = session
        enabled=(mode~=MODE_OFF)
        current=nil
        log("mission started; retained F8 mode="..tostring(mode).." ("..MODE_LABELS[mode]..")")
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
    print("[" .. MOD_NAME .. "] F8 modes: 1 Default -> 2 All Auto/Captain First -> 3 Full Auto -> 4 Off -> 1\n")
else
    print("[" .. MOD_NAME .. "] toggle key unavailable: " .. tostring(key_err) .. "\n")
end
