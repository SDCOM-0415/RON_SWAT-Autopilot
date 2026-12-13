-- UE4SS runtime-light smoke for actual `require` modules, game API stubbed.
local root=assert(arg[1])
package.path=root..'/?.lua;'..package.path
local hooks,binds,delayed={},{},{}
Key={F8=119}
RegisterHook=function(name,pre,post)
    assert(type(name)=='string' and type(pre)=='function')
    hooks[#hooks+1]={name=name,pre=pre,post=post}
    return #hooks
end
RegisterKeyBind=function(key,fn)
    assert(key==Key.F8 and type(fn)=='function')
    binds[#binds+1]=fn
end
ExecuteWithDelay=function(ms,fn)
    assert(type(ms)=='number' and type(fn)=='function')
    delayed[#delayed+1]=fn
end
ExecuteInGameThread=function(fn) fn() end
FindFirstOf=function() return nil end
FindAllOf=function() return {} end
StaticFindObject=function() return nil end
local output={}
print=function(...) output[#output+1]=table.concat({...},' ') end
local seconds=20
os.clock=function() return seconds end
assert(loadfile(root..'/main.lua'))()
assert(#binds==1,'missing or duplicated F8 keybind')
assert(#hooks==13,'cold-start native hook list has unexpectedly changed: '..#hooks)
assert(#delayed==1,'unexpected timers at startup: '..#delayed)
local s
for i=1,40 do
    local name,value=debug.getupvalue(binds[1],i)
    if not name then break end
    if name=='_ENV' then s=value break end
end
assert(type(s)=='table','F8 callback lost module-private state')
assert(s.MOD_VERSION=='1.5.21-modular-responsibilities')
assert(s.SWAT_AUTOPILOT_SWEEP_CFG.open_door_offset==180)
assert(s.mode==1 and s.enabled==true)
assert(type(s.smart_dispatch)=='function' and type(s.current_task_result)=='function')
assert(type(s.scan_world)=='function' and type(s.guard_dispatch)=='function')
assert(type(s.start_mission)=='function' and type(s.dt_setup)=='function')
assert(rawget(_G,'SWAT_AUTOPILOT_1516_GRAPH')==nil,'internal module namespace leaked to _G')
assert(s.SWAT_AUTOPILOT_DT_NATIVE_DAMAGE_HOOKS==false,'unsafe damage hook must stay off')
local expected={2,3,4,1}
for i=1,4 do
    seconds=seconds+1
    binds[1]()
    assert(s.mode==expected[i],'F8 order mismatch at '..i)
    assert(s.enabled==(s.mode~=4),'F8 enabled mode mismatch')
end
local names={}
for _,h in ipairs(hooks) do names[#names+1]=h.name end
table.sort(names)
assert(names[1]:find('Multicast_OnGameStarted',1,true))
local startup=table.concat(names,'|')
assert(startup:find('GiveSearchAndSecureCommand',1,true))
assert(startup:find('OnActivityStarted',1,true))
assert(not startup:find('ReceiveAnyDamage',1,true))
assert(#output>0,'startup and F8 diagnostics missing')
print('UE4SS modular startup and 4-mode F8 smoke passed')
