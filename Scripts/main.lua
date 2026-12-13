--[[ SWAT Autopilot v1.5.21 — UE4SS module bootstrap
Original SWAT Autopilot by CostMillion. Subsequent modifications are unofficial.
All gameplay code lives in Scripts/modules; keep exactly one copy installed.
]]
-- Each required module exports an installer. UE4SS 4.0 supports local Lua
-- modules relative to this mod's Scripts directory. A slash-based module name
-- works with both the stock package.path and UE4SS's custom searcher.
local state=setmetatable({}, {__index=_G})
local modules={
    "modules/config",
    "modules/core",
    "modules/roles_captain",
    "modules/hud_toast",
    "modules/entry",
    "modules/world_scanner",
    "modules/routing_recovery",
    "modules/aftermath",
    "modules/routing_graph",
    "modules/task_runner",
    "modules/blue_guard",
    "modules/scheduler",
    "modules/damage_tracker",
    "modules/init",
}
for _,name in ipairs(modules) do
    local install=require(name)
    if type(install)~="function" then
        error("[SWAT Autopilot] module did not return an installer: "..name)
    end
    install(state)
end
