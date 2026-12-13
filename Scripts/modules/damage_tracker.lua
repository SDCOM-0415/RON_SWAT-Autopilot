-- SWAT Autopilot v1.5.21 / damage_tracker
-- Factory installed into a private shared mod environment.
return function(state)
    local _ENV = state
-- ---------------------------------------------------------------- DamageTracker v1.3 (read-only)
-- Unreal's Receive*Damage UFunctions can expose the instigator controller and
-- damage-causing actor. OnTakeAnyDamage is a DELEGATE, not hookable via
-- UE4SS RegisterHook; therefore this module hooks the Receive* UFunctions.
-- Ready or Not may use custom damage paths: hook registration is NOT proof that
-- the game will call them. HP fallback never identifies an unknown attacker.
DT_ON = true
SWAT_AUTOPILOT_DT_NATIVE_DAMAGE_HOOKS = false -- polling retained; unverified script damage hooks disabled during crash isolation
DT_HP_POLL_MS = 700
DT_DUP_WINDOW_S = 0.12
DT_ASSOC_WINDOW_S = 2.5
dt = {
    mission=0, hits=0, last_hit=nil, prev_hp=nil, player_id=nil,
    hp_comp=nil, hp_comp_check=0, hp_reader=nil, hook_status={},
    printed_no_health=false, last_warning_time=-1000,
    game_killer=nil, game_incapacitated=nil,game_source_seen={},player_ref=nil,
}

function dt_log(msg)
    print("[DamageTracker] " .. msg .. "\n")
end

-- UE4SS RemoteParam:get() applies ONLY to parameters received from
-- RegisterHook. Direct UObject properties and UFunction return values are
-- ALREADY Lua values/UObject wrappers. Calling :get() on them can crash C++.
function dt_hook_arg(param)
    if param == nil then return nil end
    local ok, value = pcall(function() return param:get() end)
    return ok and value or nil
end
function dt_object(param)
    local o = dt_hook_arg(param) -- only used by optional native damage hooks
    return valid(o) and o or nil
end
function dt_full_name(o)
    if not valid(o) then return "unknown" end
    local ok, value = pcall(function() return tostring(o:GetFullName()) end)
    if ok and value ~= "" then return value end
    return "unknown"
end
function dt_short(o)
    if not valid(o) then return "unknown" end
    return name(o)
end
function dt_number(value)
    -- Direct Lua numeric value, never attempt RemoteParam:get().
    local ok, num = pcall(function() return tonumber(value) end)
    if ok and num and num == num and math.abs(num) < 1e12 then return num end
    return nil
end
function dt_member(o, member)
    if not valid(o) then return nil end
    local ok, value = pcall(function() return o[member] end)
    if ok then return value end -- UObject properties are NOT RemoteParam
    return nil
end
function dt_invoke(o, fn)
    if not valid(o) then return nil end
    local ok, value = pcall(function() return o[fn](o) end)
    if ok then return value end -- function returns are NOT RemoteParam
    return nil
end

function dt_is_local_victim(o)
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

function dt_resolve_controller_pawn(controller)
    if not valid(controller) then return nil end
    local pawn = dt_member(controller, "Pawn")
    if valid(pawn) then return pawn end
    pawn = dt_invoke(controller, "GetPawn")
    if valid(pawn) then return pawn end
    return nil
end

function dt_identity(instigator, causer)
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
function dt_check_game_source(_pawn)
    return nil
end

function dt_read_hp(pawn)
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

function dt_format_hit(hit)
    if not hit then return "none" end
    return string.format("event=%s dmg=%s category=%s actor=%s origin=%s controller=%s causer=%s type=%s",
        hit.kind, hit.damage and string.format("%.1f",hit.damage) or "?",
        hit.category,hit.actor,hit.origin,hit.controller,hit.causer,hit.damage_type)
end

function dt_on_damage(kind, victim, damage, dtype, instigator, causer)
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

function dt_on_any(ctx,dmg,dtype,inst,causer)
    local ok,err=pcall(dt_on_damage,"AnyDamage",ctx,dmg,dtype,inst,causer)
    if not ok then dt_log("AnyDamage callback error: "..tostring(err)) end
end
function dt_on_point(ctx,dmg,dtype,hitloc,normal,component,bone,shot,inst,causer,hitinfo)
    local ok,err=pcall(dt_on_damage,"PointDamage",ctx,dmg,dtype,inst,causer)
    if not ok then dt_log("PointDamage callback error: "..tostring(err)) end
end
function dt_on_radial(ctx,dmg,dtype,origin,hitinfo,inst,causer)
    local ok,err=pcall(dt_on_damage,"RadialDamage",ctx,dmg,dtype,inst,causer)
    if not ok then dt_log("RadialDamage callback error: "..tostring(err)) end
end

function dt_poll()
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

function dt_new_mission()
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

function dt_setup()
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


end
