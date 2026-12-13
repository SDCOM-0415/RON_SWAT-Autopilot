-- SWAT Autopilot v1.5.21 / routing_graph
-- Factory installed into a private shared mod environment.
return function(state)
    local _ENV = state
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

function stackup_precheck(ctx,door,id,near,front,d,t)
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

function closest_room(ctx, origin, t, avoid_slot)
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

function probe_zone_id(p)
    -- Coarse region cache, not an actual room identifier.
    local function round_grid(v) return math.floor(v/SMART_PROBE_RANGE+0.5) end
    return string.format("probe:%d:%d:%d", round_grid(p.X),round_grid(p.Y),round_grid(p.Z))
end

function probe_nearby(ctx,origin,t)
    if not origin then return nil end
    local id=probe_zone_id(origin)
    if attempts_ok(ctx,id,t) and not ctx.smart_visited[id] then
        return {kind="search",id=id,pos=origin,label="local SearchAndSecure"}
    end
    return nil
end

function record_attempt(ctx,item,t)
    local prev=ctx.smart_attempts[item.id]
    ctx.smart_attempts[item.id]={n=(prev and prev.n or 0)+1,t=t}
end

-- NAV 1.5.12: Tactical activity is a finite grace period, never infinite
-- immunity. Movement-only activities do not explain a motionless pawn.

end
