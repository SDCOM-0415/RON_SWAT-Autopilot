-- SWAT Autopilot v1.5.21 / hud_toast
-- Factory installed into a private shared mod environment.
return function(state)
    local _ENV = state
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
HUD_STATUS_SECONDS = 3.6
HUD_RETRY_MS = 250
HUD_MAX_RETRIES = 44  -- HUD binding may complete after UObject construction
HUD_NAME = 'W_HumanCharacter_HUD_V2_C'
HUD_PREFIX = 'SAP_Caption_'
hud_toast = { shell=nil, border=nil, text=nil, root=nil, hud=nil, serial=0 }
hud_name_counter = 0
hud_class_cache = {}
hud_pinned_names = {}
hud_last_warning = ''

function hud_warn(msg)
    if hud_last_warning == msg then return end
    hud_last_warning=msg
    log('[SUBTITLE] '..msg)
end
function hud_class(part)
    local cls=hud_class_cache[part]
    if cls and valid(cls) then return cls end
    local ok,value=pcall(StaticFindObject,'/Script/UMG.'..part)
    if ok and valid(value) then hud_class_cache[part]=value; return value end
    return nil
end
function hud_make(part,owner,marked)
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
function hud_find()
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
function hud_cleanup_old(root)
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
function hud_attach()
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
function hud_show_native_toast(text)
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
function hud_show_caption(text,mode_number)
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
MODE_LABELS={
    [MODE_DEFAULT]="模式 1/4 · 红队自主清图(忽略队长) | 蓝队服从命令，完成后护航/善后",
    [MODE_TEAM_AUTO]="模式 2/4 · 全队自动 | 两队自主执行，队长指令优先",
    [MODE_FULL_AUTO]="模式 3/4 · 完全自主 | 两队持续清图、上报和收集",
    [MODE_OFF]="模式 4/4 · 完全关闭 | 停止自动派单，队长手动指挥",
}
function notify_mode()
    local text="[SWAT] "..MODE_LABELS[mode]
    log("[MODE] F8 -> "..text)
    hud_show_caption(text,mode)
end

function after(ms, fn)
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

function name(o)
    if not valid(o) then return "nil" end
    local ok, n = pcall(function() return o:GetFullName() end)
    if not ok then return "?" end
    n = tostring(n)
    return n:match("([^%.:]+)$") or n
end

function loc(o)
    local ok, x, y, z = pcall(function()
        local v = o:K2_GetActorLocation()
        return v.X, v.Y, v.Z
    end)
    if ok and x then return { X = x, Y = y, Z = z } end
    return nil
end

function dist(a, b)
    if not a or not b then return 1e12 end
    local dx, dy, dz = a.X - b.X, a.Y - b.Y, a.Z - b.Z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function dist2d(a, b)
    local dx, dy = a.X - b.X, a.Y - b.Y
    return math.sqrt(dx * dx + dy * dy)
end


end
