-- Hourly Present Delivery: independent, opt-in travel worker.
-- The game's own PresentRunClient handles delivering within 10 studs.
S.deliveryEnabled=false
S.deliveryStandalone=false
S.deliveryUseWarpDevice=false
S.deliveryBusy=false
S.deliveryNextAttempt=0
S.deliveryStartGate=0
local pendingStart=nil

local function now() return workspace:GetServerTimeNow() end
local function ends() return tonumber(P:GetAttribute("PresentRunEndsAt")) or 0 end
local function active() return ends()>now() end
local function count() return tonumber(P:GetAttribute("PresentRunDelivered")) or 0 end
local function permitted(id)
    return valid(id) and S.deliveryStandalone and S.deliveryEnabled
        and not S.running and not S.treasureStandalone
        and workspace:GetAttribute("Christmas")==true
        and not S.treasureBusy and not S.treasureDispatchBusy
end
local function status(s)
    S.deliveryStatusText="Present Delivery | "..s
    if S.deliveryStatusLabel then S.deliveryStatusLabel.Text=S.deliveryStatusText end
end
function S.deliveryDue()
    if not S.deliveryEnabled or S.running or S.treasureStandalone
        or S.treasureBusy or S.treasureEnabled or S.dredgeRespawnPending
        or workspace:GetAttribute("Christmas")~=true
        or P:GetAttribute("TombPhase")
        or os.clock()<S.deliveryNextAttempt then return false end
    if active() then return true end
    if os.clock()<S.deliveryStartGate then return false end
    if pendingStart and not pendingStart.done then return false end
    local ready=tonumber(P:GetAttribute("PresentRunReadyAt"))
    return ready~=nil and ready<=now()
end
local function stopWalk(id)
    if S.token~=id then return end
    local c=P.Character
    local h=c and c:FindFirstChildOfClass("Humanoid")
    local rr=root()
    if h and rr then h:MoveTo(rr.Position) end
end
local function santaPosition()
    local rr=root()
    if not rr then return nil end
    local best,distance=nil,math.huge
    for _,obj in ipairs(workspace:GetDescendants()) do
        if obj.Name=="Santa" then
            local part
            if obj:IsA("BasePart") then part=obj
            elseif obj:IsA("Model") then
                part=obj:FindFirstChild("HumanoidRootPart")
                    or obj.PrimaryPart or obj:FindFirstChildWhichIsA("BasePart",true)
            end
            if part and part:IsA("BasePart") then
                local d=(rr.Position-part.Position).Magnitude
                if d<distance then best,distance=part.Position,d end
            end
        end
    end
    return best
end
-- Prefer waypoint travel. Device assist is optional and uses the existing
-- FastTravel(from,to) call only; WarpRelic's signature is not known.
local nextWarpAt=0
local function deviceEquip(guard)
    local c=P.Character
    local h=c and c:FindFirstChildOfClass("Humanoid")
    if not c or not h then return nil end
    local previous=c:FindFirstChildWhichIsA("Tool")
    local device=c:FindFirstChild("Warp Device")
    if not device then
        local custom=P:FindFirstChild("BackpackTwo")
        local bag=P:FindFirstChildOfClass("Backpack")
        device=(custom and custom:FindFirstChild("Warp Device",true))
            or (bag and bag:FindFirstChild("Warp Device"))
    end
    if not device or not device:IsA("Tool") then return nil end
    if device.Parent~=c then
        local rem=RS:FindFirstChild("Remotes")
        local custom=rem and rem:FindFirstChild("CustomBackpack")
        local equip=custom and custom:FindFirstChild("EquipRemote")
        if equip and equip:IsA("RemoteEvent") then
            pcall(function() equip:FireServer(device) end)
        end
        local bag=P:FindFirstChildOfClass("Backpack")
        if bag and device.Parent==bag then pcall(function() h:EquipTool(device) end) end
        local deadline=os.clock()+1.8
        repeat
            if c:FindFirstChild("Warp Device") then break end
            task.wait(.1)
        until not guard() or os.clock()>=deadline
    end
    if guard() and c:FindFirstChild("Warp Device") then return c,previous end
    return nil
end
local function restoreTool(c,previous)
    if c~=P.Character then return end
    local h=c and c:FindFirstChildOfClass("Humanoid")
    if not h then return end
    if previous and previous.Parent and previous.Name~="Warp Device" then
        local rem=RS:FindFirstChild("Remotes")
        local custom=rem and rem:FindFirstChild("CustomBackpack")
        local equip=custom and custom:FindFirstChild("EquipRemote")
        if equip and equip:IsA("RemoteEvent") then
            pcall(function() equip:FireServer(previous) end)
        end
        local bag=P:FindFirstChildOfClass("Backpack")
        if bag and previous.Parent==bag then pcall(function() h:EquipTool(previous) end) end
    end
end
local function travel(pos,id,guard,description)
    local rr=root()
    if not rr or not guard() then return false,"Cancelled" end
    local direct=(pos-rr.Position).Magnitude
    if direct<=8 then return true end
    local folder=S.waypointFolder()
    local stones={}
    if folder then
        for _,name in ipairs(WAYPOINT_NAMES) do
            local obj=folder:FindFirstChild(name)
            local cf=obj and S.getWaypointCF(obj)
            if cf then stones[#stones+1]={obj=obj,cf=cf,name=name} end
        end
    end
    local from,to,best=nil,nil,direct-120
    local nearest,nearestGap=nil,math.huge
    local destination,destinationGap=nil,math.huge
    for _,a in ipairs(stones) do
        local first=(a.cf.Position-rr.Position).Magnitude
        local final=(a.cf.Position-pos).Magnitude
        if first<nearestGap then nearest,nearestGap=a,first end
        if final<destinationGap then destination,destinationGap=a,final end
        for _,b in ipairs(stones) do
            if a.obj~=b.obj then
                local cost=first+(b.cf.Position-pos).Magnitude
                if cost<best then from,to,best=a,b,cost end
            end
        end
    end
    local function warp(a,b)
        if not guard() or os.clock()<nextWarpAt then return false,"Warp cooldown" end
        local rem=RS:FindFirstChild("Remotes")
        local misc=rem and rem:FindFirstChild("Misc")
        local remote=misc and misc:FindFirstChild("FastTravel")
        if not remote or not remote:IsA("RemoteEvent") then return false,"FastTravel unavailable" end
        status("warp "..a.name.." -> "..b.name)
        S.diagEvent("PRESENT_RUN_WARP",a.name.." -> "..b.name)
        nextWarpAt=os.clock()+12
        local sent,err=pcall(function() remote:FireServer(a.obj,b.obj) end)
        if not sent then return false,tostring(err) end
        local deadline=os.clock()+8
        repeat
            rr=root()
            if rr and (rr.Position-b.cf.Position).Magnitude<=65 then
                task.wait(.5)
                return true
            end
            task.wait(.15)
        until not guard() or os.clock()>=deadline
        S.diagEvent("PRESENT_RUN_WARP_UNCONFIRMED",b.name)
        return false,"Warp not confirmed"
    end
    local attempted=false
    -- A nearby stone needs no approach. Prefer this even if walking is blocked.
    if nearest and destination and nearest.obj~=destination.obj and nearestGap<=52
        and direct-destinationGap>=120 and os.clock()>=nextWarpAt then
        attempted=true
        warp(nearest,destination)
    elseif S.deliveryUseWarpDevice and nearest and destination
        and nearest.obj~=destination.obj and direct-destinationGap>=120
        and os.clock()>=nextWarpAt then
        status("equipping Warp Device")
        local c,previous=deviceEquip(guard)
        if c then
            attempted=true
            S.diagEvent("PRESENT_RUN_DEVICE","Equipped; trying ordinary waypoint command")
            local ok,err=pcall(function() warp(nearest,destination) end)
            if valid(id) then restoreTool(c,previous) end
            if not ok then S.diagEvent("PRESENT_RUN_DEVICE_ERROR",tostring(err)) end
        end
    end
    if not attempted and from and to and guard() and os.clock()>=nextWarpAt then
        status("walking to "..from.name.." stone")
        local approach=walkRoute(from.cf,id,1200,true,guard)
        rr=root()
        if approach and rr and guard() and (rr.Position-from.cf.Position).Magnitude<=52 then
            warp(from,to)
        end
    end
    if not guard() then return false,"Cancelled" end
    status("walking to "..description)
    return walkRoute(CFrame.new(pos),id,1600,true,guard)
end
local function startRun(id)
    local rem=RS:FindFirstChild("Remotes")
    local temp=rem and rem:FindFirstChild("TemporaryEvents")
    local remote=temp and temp:FindFirstChild("StartPresentRun")
    if not remote or not remote:IsA("RemoteFunction") then
        return false,"StartPresentRun missing"
    end
    local guard=function() return permitted(id) end
    local rr=root()
    local santa=santaPosition()
    if not rr then return false,"Character unavailable" end
    if not santa or (rr.Position-santa).Magnitude>100 then
        status("travelling to North Pole")
        local folder=S.waypointFolder()
        local stone=folder and folder:FindFirstChild("North Pole")
        local cf=stone and S.getWaypointCF(stone)
        local destination=santa or (cf and cf.Position)
        if not destination then return false,"North Pole waypoint not found" end
        local ok,why=travel(destination,id,guard,"North Pole")
        if not ok then return false,"North Pole: "..tostring(why) end
        local deadline=os.clock()+8
        repeat
            santa=santaPosition()
            if santa then break end
            task.wait(.5)
        until not guard() or os.clock()>=deadline
    end
    if not santa then return false,"Santa NPC not found" end
    if not guard() then return false,"Cancelled" end
    rr=root()
    if not rr then return false,"Character unavailable" end
    if (rr.Position-santa).Magnitude>20 then
        local ok,why=walkRoute(CFrame.new(santa),id,500,true,guard)
        if not ok then return false,"Santa approach: "..tostring(why) end
    end
    stopWalk(id)
    rr=root()
    if not rr or (rr.Position-santa).Magnitude>25 then return false,"Santa outside start range" end
    if active() then return true end
    if not guard() then return false,"Cancelled" end
    if pendingStart and not pendingStart.done then return false,"Start pending" end
    local call={done=false,ok=false,response=nil}
    pendingStart=call
    status("starting run at Santa")
    S.diagEvent("PRESENT_RUN_START_REQUEST","Attempting StartPresentRun() within range")
    -- Signature is not present in the export; verify against replicated state.
    task.spawn(function()
        call.ok,call.response=pcall(function() return remote:InvokeServer() end)
        call.done=true
    end)
    local deadline=os.clock()+10
    repeat
        if active() then return true end
        if not guard() then return false,"Cancelled" end
        task.wait(.2)
    until os.clock()>=deadline
    return false,call.done and ("Start not confirmed; reply="..tostring(call.response))
        or "Start request pending"
end
local function perform(id)
    if not active() then
        local ok,why=startRun(id)
        if not ok then return false,why,120 end
    end
    -- Avoid duplicate starts. The actual ReadyAt attribute remains authoritative.
    S.deliveryStartGate=math.max(S.deliveryStartGate,
        os.clock()+math.max(0,ends()-now()+3120))
    S.diagEvent("PRESENT_RUN_ACTIVE","EndsAt="..tostring(ends()))
    local failures,lastCount,missingSince=0,count(),nil
    while permitted(id) and active() do
        local pos=P:GetAttribute("PresentRunTargetPos")
        if typeof(pos)~="Vector3" then
            missingSince=missingSince or os.clock()
            if os.clock()-missingSince>10 then return false,"Target not replicated",20 end
            task.wait(.2)
            continue
        end
        missingSince=nil
        local name=tostring(P:GetAttribute("PresentRunTargetName") or "NPC")
        local area=tostring(P:GetAttribute("PresentRunTargetArea") or "?")
        local before,endAt=count(),ends()
        local legDeadline=os.clock()+75
        local function guard()
            return permitted(id) and active() and ends()==endAt
                and P:GetAttribute("PresentRunTargetPos")==pos
                and count()==before and os.clock()<legDeadline
        end
        status(string.format("%d delivered | %s (%s) | %ds left",
            before,name,area,math.max(0,math.ceil(endAt-now()))))
        S.diagEvent("PRESENT_RUN_TARGET",name.." | "..area.." | delivered="..before)
        local ok,why=travel(pos,id,guard,name.." ("..area..")")
        stopWalk(id)
        local deadline=os.clock()+5
        while guard() and os.clock()<deadline do
            local rr=root()
            if not rr or (rr.Position-pos).Magnitude>10 then break end
            task.wait(.2)
        end
        local current=count()
        if current>lastCount then
            S.diagEvent("PRESENT_RUN_DELIVERED",
                string.format("%d total | +%d base ornaments",current,(current-lastCount)*5))
            lastCount=current;failures=0
        elseif P:GetAttribute("PresentRunTargetPos")~=pos then
            failures=0
        elseif not active() or not permitted(id) then break
        else
            failures+=1
            S.diagEvent("PRESENT_RUN_TARGET_FAILED",name.." | "..tostring(why or ok))
            if failures>=2 then return false,"Could not reach/confirm "..name,5 end
            task.wait(.6)
        end
    end
    if not permitted(id) then return false,"Cancelled",10 end
    S.diagEvent("PRESENT_RUN_FINISHED","Last confirmed deliveries="..lastCount)
    return true,"Run ended | last confirmed deliveries: "..lastCount,3
end
-- A delivery run uses its own token while all other automation is idle.
-- Never change Dredge flags, quest data, mining positions or Treasure settings.
local function deliveryCycle()
    if S.deliveryBusy or not S.deliveryDue() then return end
    S.deliveryStandalone=true
    S.deliveryBusy=true
    S.token+=1
    local id=S.token
    local ok,success,reason,delay=pcall(perform,id)
    stopWalk(id)
    S.deliveryBusy=false
    S.deliveryStandalone=false
    S.deliveryNextAttempt=os.clock()+(ok and (delay or 8) or 15)
    local detail=ok and tostring(reason) or tostring(success)
    if S.alive then
        S.diagEvent(ok and success and "PRESENT_RUN_DONE" or "PRESENT_RUN_RETRY",detail)
        status(detail)
    end
end

-- Dedicated tab, not a Dredge checkpoint or a Dredge toggle.
local christmasPage=page()
local tabIndex=#TAB_NAMES+1
TAB_NAMES[tabIndex]="XMAS"
TAB_PAGES[tabIndex]=christmasPage
tabButtons[tabIndex]=button("XMAS",0,36,45,32,Body)
bind(tabButtons[tabIndex].MouseButton1Click,function() openTab(tabIndex) end)
local title=label("CHRISTMAS / PRESENT DELIVERY",14,12,312,30,13,FG)
relocate(title,christmasPage,14,12)
S.deliveryToggle=button("AUTO DELIVERY: OFF",14,50,312,40,christmasPage)
S.deliveryDeviceToggle=button("USE WARP DEVICE: OFF",14,98,312,36,christmasPage)
S.deliveryStatusLabel=label("OFF | Independent from Dredge",14,145,312,110,12,FG)
S.deliveryStatusLabel.TextWrapped=true
S.deliveryStatusLabel.TextYAlignment=Enum.TextYAlignment.Top
relocate(S.deliveryStatusLabel,christmasPage,14,145)
local help=label("Turn off Dredge, Auto Farm and Auto Dig Maps to run deliveries. Uses waypoint travel and walks the final leg. Warp Device assist is optional and may consume a device.",14,268,312,108,11,MUTED)
help.TextWrapped=true
help.TextYAlignment=Enum.TextYAlignment.Top
relocate(help,christmasPage,14,268)
local function refreshButtons()
    S.deliveryToggle.Text="AUTO DELIVERY: "..(S.deliveryEnabled and "ON" or "OFF")
    S.deliveryToggle.BackgroundColor3=S.deliveryEnabled and Color3.fromRGB(49,83,62) or PANEL
    S.deliveryDeviceToggle.Text="USE WARP DEVICE: "..(S.deliveryUseWarpDevice and "ON" or "OFF")
    S.deliveryDeviceToggle.BackgroundColor3=S.deliveryUseWarpDevice and Color3.fromRGB(49,83,62) or PANEL
end
local function toggle()
    S.deliveryEnabled=not S.deliveryEnabled
    refreshButtons()
    if S.deliveryEnabled then
        S.deliveryNextAttempt=0
        status("ON | checking availability")
    else
        status("OFF | stopping at next movement check")
    end
    S.diagEvent("PRESENT_RUN_TOGGLE",tostring(S.deliveryEnabled))
end
bind(S.deliveryToggle.MouseButton1Click,toggle)
bind(S.deliveryDeviceToggle.MouseButton1Click,function()
    S.deliveryUseWarpDevice=not S.deliveryUseWarpDevice
    refreshButtons()
end)
bind(UIS.InputBegan,function(input,processed)
    if processed or UIS:GetFocusedTextBox() then return end
    if input.KeyCode==Enum.KeyCode.O then toggle() end
end)
refreshButtons()
openTab(1)
task.spawn(function()
    while S.alive do
        task.wait(.5)
        if not S.deliveryEnabled then
            if not S.deliveryBusy then status("OFF | independent from Dredge") end
        elseif S.running or S.treasureStandalone or S.treasureBusy or S.treasureEnabled or S.dredgeRespawnPending then
            status("ON | waiting for other automation to be OFF")
        elseif workspace:GetAttribute("Christmas")~=true then
            status("ON | Christmas event unavailable")
        elseif P:GetAttribute("TombPhase") then
            status("ON | exit the tomb first")
        elseif S.deliveryDue() then
            deliveryCycle()
        elseif active() then
            status(string.format("Retry in %ds | %d delivered | %ds left",
                math.max(0,math.ceil(S.deliveryNextAttempt-os.clock())),count(),math.max(0,math.ceil(ends()-now()))))
        else
            local ready=tonumber(P:GetAttribute("PresentRunReadyAt"))
            local waitFor=math.max(0,(ready or now())-now(),
                S.deliveryStartGate-os.clock(),S.deliveryNextAttempt-os.clock())
            if pendingStart and not pendingStart.done then
                status("Waiting for start response")
            elseif ready then
                status(string.format("ON | next check in %02d:%02d",
                    math.floor(waitFor/60),math.floor(waitFor%60)))
            else
                status("ON | waiting for readiness data")
            end
        end
    end
end)
print("[GALAXIS PRESENT DELIVERY] Independent XMAS tab | OFF by default | O toggles")
