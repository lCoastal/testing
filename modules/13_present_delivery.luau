-- Hourly Present Delivery: owns the existing Dredge coroutine.
-- The game's own PresentRunClient handles delivering within 10 studs.
S.deliveryEnabled=true
S.deliveryBusy=false
S.deliveryNextAttempt=0
S.deliveryStartGate=0
local pendingStart=nil

local function now() return workspace:GetServerTimeNow() end
local function ends() return tonumber(P:GetAttribute("PresentRunEndsAt")) or 0 end
local function active() return ends()>now() end
local function count() return tonumber(P:GetAttribute("PresentRunDelivered")) or 0 end
local function permitted(id)
    return valid(id) and S.running and S.dredge and S.deliveryEnabled
        and workspace:GetAttribute("Christmas")==true
        and not S.treasureBusy and not S.treasureDispatchBusy
end
local function status(s)
    S.dredgeCurrentWork="Present Delivery | "..s
    S.dredgeNextWork="Resume Dredge after delivery"
    dredgeText(S.dredgeCurrentWork)
end
function S.deliveryDue()
    if not S.deliveryEnabled or not S.running or not S.dredge
        or workspace:GetAttribute("Christmas")~=true
        or S.dredgeRiskZone or P:GetAttribute("TombPhase")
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
-- Walk and use the game's ordinary waypoint travel, no flight.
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
    for _,a in ipairs(stones) do
        local first=(a.cf.Position-rr.Position).Magnitude
        for _,b in ipairs(stones) do
            if a.obj~=b.obj then
                local cost=first+(b.cf.Position-pos).Magnitude
                if cost<best then from,to,best=a,b,cost end
            end
        end
    end
    if from and to and guard() then
        status("walking to "..from.name.." stone")
        local approach=walkRoute(from.cf,id,1200,true,guard)
        rr=root()
        if approach and rr and guard() and (rr.Position-from.cf.Position).Magnitude<=52 then
            local rem=RS:FindFirstChild("Remotes")
            local misc=rem and rem:FindFirstChild("Misc")
            local remote=misc and misc:FindFirstChild("FastTravel")
            if remote and remote:IsA("RemoteEvent") then
                status("warp "..from.name.." -> "..to.name)
                S.diagEvent("PRESENT_RUN_WARP",from.name.." -> "..to.name)
                local sent=pcall(function() remote:FireServer(from.obj,to.obj) end)
                if sent then
                    local deadline=os.clock()+9
                    repeat
                        task.wait(.15)
                        rr=root()
                    until not guard() or not rr
                        or (rr.Position-to.cf.Position).Magnitude<=65 or os.clock()>=deadline
                    if not guard() then return false,"Cancelled" end
                    if rr and (rr.Position-to.cf.Position).Magnitude<=65 then
                        task.wait(.7)
                    else
                        S.diagEvent("PRESENT_RUN_WARP_UNCONFIRMED",to.name)
                        return false,"Warp not confirmed"
                    end
                end
            end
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
        local ok,why=goWaypoint("North Pole",id)
        if S.token==id then S.dredgeAt=nil;S.dredgeResumeZone=nil end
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
            if failures>=2 then return false,"Could not reach/confirm "..name,25 end
            task.wait(.6)
        end
    end
    if not permitted(id) then return false,"Cancelled",10 end
    S.diagEvent("PRESENT_RUN_FINISHED","Last confirmed deliveries="..lastCount)
    return true,"Run ended | last confirmed deliveries: "..lastCount,3
end
function S.deliveryCycle(id)
    if not valid(id) or S.deliveryBusy or S.presentBusy or S.treasureBusy
        or S.treasureDispatchBusy or S.treasurePanCycleActive
        or not S.deliveryDue() then return false end
    S.deliveryBusy=true
    S.presentBusy=true -- blocks concurrent treasure handoff
    local oldWork,oldNext=S.dredgeCurrentWork,S.dredgeNextWork
    local ok,success,reason,delay=pcall(perform,id)
    stopWalk(id)
    S.deliveryBusy=false
    S.presentBusy=false
    S.deliveryNextAttempt=os.clock()+(ok and (delay or 25) or 60)
    if S.token==id and valid(id) and S.dredge then
        S.dredgeAt=nil;S.dredgeResumeZone=nil
        S.dredgeWarped={};S.dredgeTravelFailed={}
        S.dredgeTravelRetryAt=nil;S.dredgeReadyAt=0
        S.dredgeCurrentWork=oldWork;S.dredgeNextWork=oldNext
        local detail=ok and tostring(reason) or tostring(success)
        S.diagEvent(ok and success and "PRESENT_RUN_DONE" or "PRESENT_RUN_RETRY",detail)
        dredgeText("Present Delivery | "..detail.." | resuming Dredge")
    end
    return true
end
-- Reuse every existing Present Rain checkpoint.
local collectBoxes=S.presentCycle
S.presentCycle=function(id)
    if S.deliveryCycle(id) then return true end
    return collectBoxes and collectBoxes(id) or false
end
bind(UIS.InputBegan,function(input,processed)
    if processed or UIS:GetFocusedTextBox() then return end
    if input.KeyCode==Enum.KeyCode.O then
        S.deliveryEnabled=not S.deliveryEnabled
        show("Auto Present Delivery: "..(S.deliveryEnabled and "ON" or "OFF"))
        S.diagEvent("PRESENT_RUN_TOGGLE",tostring(S.deliveryEnabled))
    end
end)
print("[GALAXIS PRESENT DELIVERY] Loaded | Auto Dredge priority ON | O toggles")
