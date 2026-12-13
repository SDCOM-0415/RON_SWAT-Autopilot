-- SWAT Autopilot v1.5.21 / config
-- Factory installed into a private shared mod environment.
return function(state)
    local _ENV = state
--[[
    SWAT Autopilot v1.5.22 by SDCOM (UE4SS) - Ready or Not
    Based on the original SWAT Autopilot by CostMillion (Nexus #8900).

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

MOD_NAME = "SWAT Autopilot"
MOD_VERSION = "1.5.22-ecosystem-reviewed"
MOD_AUTHOR = "SDCOM"

-- ---------------------------------------------------------------- settings
DEBUG = true                  -- true: print detailed logs in the UE4SS console
TOGGLE_KEY = "F8"             -- cycle 1 Default -> 2 Captain-first Auto -> 3 Full Auto -> 4 Off -> 1

TEAM_SQUAD = 5                -- ETeamType::TT_SQUAD
START_DELAY_S = 5             -- wait this long after the mission start (all the AIs spawn) before giving the first order
TICK_MS = 1500                -- follow-up period
DOOR_DISTANCE = 300           -- distance of the waiting point in front of the door
PORTAL_DISTANCE = 200         -- max distance door <-> "outside" opening
ARRIVAL_RADIUS = 800          -- average distance to the point to count as "arrived"
ENTRY_DEPTH = 100             -- average depth past the door to count as "inside"

WINDOW_S = 6                  -- progress evaluation window while walking
MIN_PROGRESS = 150            -- minimum progress over that window, otherwise "stuck"
REFUSAL_S = 3                 -- no entry activity after this delay: the game refused the order
ENTRY_WINDOW_S = 12           -- time without new activity before changing / replaying the scenario
ENTRY_STUCK_MAX = 3           -- entry stuck this many times in a row: hand over to the AI (autopilot)
RESUME_S = 5                  -- wait after the unstuck "move to" before replaying the scenario
FORCED_ENTRY_S = 8            -- door open this long with nobody inside: start the rescue cycle

RESCUE_MAX = 3                -- max rescue cycles before forcing the autopilot
RESCUE_MOVE_MIN_S = 2         -- minimum wait after the rescue "move to"
RESCUE_MOVE_MAX_S = 10        -- maximum wait to reach the door
RESCUE_ENTRY_S = 12           -- time without activity after "move and clear" before starting over

ACTIVE_SWAT = 4               -- how many SWATs the autopilot "listens to" (the ones that really follow orders).
                                    -- With a mod adding extra SWATs, the others are ignored in the distance / depth averages.
RESCAN_S = 10                 -- the SWAT list is refreshed every 2 s during this many seconds after the mission start
                                    -- (extra SWATs spawn in that window), then never again

HURRY_UP = false                -- the squad no longer waits for stragglers: go on after WAIT_MAX_S
WAIT_MAX_S = 4                -- max seconds the game may keep answering "team not in position yet"

MOVE_EPS = 100                -- a SWAT that moved less than this over that time counts as "not moving"
STALL_S = 12                  -- auto planner runs after this much genuine inactivity
SMART_SCAN_S = 3              -- avoid scanning the world on every tick
SMART_TASK_S = 24             -- time to let the SWAT perform a task before re-planning
SMART_ACTIVITY_GRACE_S = 4     -- do not override an arrest, evidence or breach activity
SMART_RANGE = 3000           -- local-range threshold is used ONLY for logging, never for filtering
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
    -- Read-only, throttled personnel totals for diagnosing unfinished objectives.
    personnel_diag_interval_s=45,
}
SWAT_AUTOPILOT_SAFE_HOOK_PROFILE=true -- reduce native hook surface during crash isolation
SMART_GLOW_RADIUS = 550       -- approximate cleared-zone radius around a deployed glowstick
SMART_FLOOR_HEIGHT = 230      -- don't mark a different floor as cleared
SMART_MAX_ATTEMPTS = 3       -- after this many attempts, use a longer cooldown, not a permanent ban
SMART_DEBUG = true           -- readable [SMART] entries in UE4SS.log
SMART_TARGET_SCAN_S = 12     -- cache expensive object discovery
-- GameMechanics compatibility: the AI-retaliation controller can inspect/modify team hostility.
-- Always preserve the squad leader as-is; legacy fake-friendly-killed takeover is removed.
SMART_PROBE_RANGE = 900       -- search/secure around SWAT if score says there are unresolved items
SMART_ARRIVAL_RANGE = 600     -- physical visit heuristic, NOT proof of room cleared
SMART_START_GRACE_S = 4       -- let the initial entry activity settle
SMART_LOG_EVERY_S = 30       -- throttle repeated diagnosis


-- ---------------------------------------------------------------- state
current = nil                 -- context of the entry in progress
session = 0                   -- incremented at every mission start (cancels old chains)
-- Four-state controller. Starts at DEFAULT for every fresh game launch, persists
-- across mission restarts so the user can choose a mode before entering a map.
MODE_DEFAULT, MODE_TEAM_AUTO, MODE_FULL_AUTO, MODE_OFF = 1, 2, 3, 4
mode = MODE_DEFAULT
enabled = true                -- derived: mode ~= MODE_OFF
last_toggle = 0               -- debounce of the toggle key

math.randomseed(os.time())


end
