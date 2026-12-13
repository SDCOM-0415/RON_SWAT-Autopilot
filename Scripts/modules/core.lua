-- SWAT Autopilot v1.5.21 / core
-- Factory installed into a private shared mod environment.
return function(state)
    local _ENV = state
-- ---------------------------------------------------------------- helpers
function log(s)
    if DEBUG then print("[" .. MOD_NAME .. "] " .. s .. "\n") end
end

function valid(o)
    if o == nil then return false end
    local ok, v = pcall(function() return o:IsValid() end)
    return ok and v == true
end

-- GAME clock: it stops while the game is paused (unlike os.clock()).
GS, worldCtx = nil, nil
function now()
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


end
