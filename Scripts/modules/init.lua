-- SWAT Autopilot v1.5.22 / init
-- Factory installed into a private shared mod environment.
return function(state)
    local _ENV = state
-- ---------------------------------------------------------------- init
-- SWAT Unleashed exposes these optional bridge globals when present.
-- Never auto-route orders to another command owner from this project: its
-- SDK warns that a successful dispatch is NOT proof of an in-game action.
if type(rawget(_G,'SWATUnleashedRefV1'))=='function'
    or type(rawget(_G,'SWATUnleashedOrderV1'))=='function' then
    log('[COMPAT][SWAT_UNLEASHED] native command provider detected; simultaneous autonomous command ownership may conflict. No external API calls issued.')
end
watch_activities()
watch_waiting()
monitor_captain_commands()
dt_setup()

ok, err = pcall(function()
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

key_ok, key_err = pcall(function()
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

end
