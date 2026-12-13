-- SWAT Autopilot v1.5.22 / world_scanner
-- Factory installed into a private shared mod environment.
return function(state)
    local _ENV = state
-- ---------------------------------------------------------------- SMART commander v1.2
-- The documented native team command is SWATManager:GiveSearchAndSecureCommand(
-- ETeamType::TT_SQUAD [5], FVector position, false).
-- It tells the GAME's AI to search/secure. It is not a direct ReportTarget or
-- EvidenceCollection call and must not be reported as completion until scoring changes.
-- No write to Changes in Game Mechanics, score, reports or evidence fields.
function smartlog(s)
    if SMART_DEBUG then log("[SMART] " .. s) end
end

function known_flag(o, fields)
    if not valid(o) then return nil end
    for _, field in ipairs(fields) do
        local ok, value = pcall(function() return o[field] end)
        if ok and type(value) == "boolean" then return value end
    end
    return nil
end

function get_prop(o, field)
    if not valid(o) then return nil end
    local ok, value = pcall(function() return o[field] end)
    if ok then return value end
    return nil
end

function object_id(o)
    if not valid(o) then return nil end
    local ok, fullname = pcall(function() return tostring(o:GetFullName()) end)
    if ok and fullname and not fullname:find("Default__",1,true) then return fullname end
    return nil
end

-- Do not enumerate every actor on every tick. All class aliases are optional:
-- a build where a class no longer exists simply yields no candidates.
function find_objects(classes, limit)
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
GLOW_CLASSES = {
    "Glowstick", "GlowStick", "BP_Glowstick_C", "BP_GlowStick_C",
    "ChemLight", "BP_Chemlight_C", "BP_ChemLight_C", "GlowStickActor",
    "BP_ThrowingLight_C", "BP_DeployableGlowStick_C"
}
EVIDENCE_COMPONENT_CLASSES = {"EvidenceComponent", "EvidenceActorComponent"}
EVIDENCE_ACTOR_CLASSES = {
    "EvidenceActor", "BP_Evidence_C", "DroppedWeapon", "BP_DroppedWeapon_C",
    "WeaponEvidence", "EvidencePickup", "DroppedItem", "BP_DroppedItem_C"
}
PERSON_CLASSES = {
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

function command_origin(ctx,which)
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
function get_score_count(mgr, fname, keys)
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

-- Inspired by the open, read-only diagnostic approach documented in
-- Nokama0/MissionObjectiveCounter. This is independently implemented and
-- never used as proof that a specific person or room has been secured.
SWAT_AUTOPILOT_PERSONNEL_DIAG = {}
function SWAT_AUTOPILOT_PERSONNEL_DIAG.read(mgr, method, keys)
    if not valid(mgr) then return nil end
    local args = {}
    for i=1,#keys do args[i]={} end
    local ok = pcall(function() mgr[method](mgr,table.unpack(args)) end)
    if not ok then return nil end
    local out = {}
    for _,key in ipairs(keys) do
        local num = nil
        for _,arg in ipairs(args) do
            if arg[key]~=nil then num=tonumber(arg[key]); break end
        end
        if type(num)~='number' or num<0 or num~=num then return nil end
        out[key]=num
    end
    return out
end
function SWAT_AUTOPILOT_PERSONNEL_DIAG.poll(ctx,t)
    if not ctx or t-(ctx.personnel_diag_t or -1e9)
        <(SWAT_AUTOPILOT_SWEEP_CFG.personnel_diag_interval_s or 45) then return end
    ctx.personnel_diag_t=t
    local s=SWAT_AUTOPILOT_PERSONNEL_DIAG.read(ctx.scoring,'GetSuspectCount',
        {'OutReported','OutArrested','OutKilled','OutTotal'})
    local c=SWAT_AUTOPILOT_PERSONNEL_DIAG.read(ctx.scoring,'GetCivilianCount',
        {'OutReported','OutInjured','OutKilled','OutArrested','OutTotal'})
    local function fmt(v,field) return v and tostring(v[field]) or '?' end
    smartlog(string.format('[OBJECTIVE][PERSONNEL] suspects reported=%s arrested=%s killed=%s total=%s; civilians reported=%s arrested=%s injured=%s killed=%s total=%s; read-only, missing=?',
        fmt(s,'OutReported'),fmt(s,'OutArrested'),fmt(s,'OutKilled'),fmt(s,'OutTotal'),
        fmt(c,'OutReported'),fmt(c,'OutArrested'),fmt(c,'OutInjured'),fmt(c,'OutKilled'),fmt(c,'OutTotal')))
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

function score_snapshot(ctx)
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

function evidence_is_done(comp, actor)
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

function inserted(target, seen, obj, pos, kind, label)
    local id=object_id(obj)
    if not id or not pos then return end
    -- Keep report and restraint task identities separate; reporting is a prerequisite
    -- for restraint, not an action to schedule afterward.
    if kind=='restrain' then id=id..':restrain' end
    if seen[id] then return end
    seen[id]=true
    target[#target+1]={id=id, obj=obj, pos=pos, kind=kind, label=label or name(obj)}
end

function scan_world(ctx, t)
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

function glow_marked(ctx,point)
    if not point then return false end
    for _,g in ipairs(ctx.smart_glows or {}) do
        if math.abs(g.Z-point.Z)<=SMART_FLOOR_HEIGHT and dist2d(g,point)<=SMART_GLOW_RADIUS then
            return true
        end
    end
    return false
end

function attempts_ok(ctx,id,t)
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


end
