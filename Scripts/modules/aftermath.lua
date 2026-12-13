-- SWAT Autopilot v1.5.21 / aftermath
-- Factory installed into a private shared mod environment.
return function(state)
    local _ENV = state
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

end
