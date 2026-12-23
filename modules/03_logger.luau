-- Galaxis module: 03_logger.luau
-- Loaded by beta.luau into the shared Galaxis environment.
      function cell(v)
    local s=tostring(v==nil and "" or v)
    return (s:gsub("[\t\r\n]"," "))
end
      function search(root,names)
    if not root then return nil end
    local function check(obj)
        for _,name in ipairs(names) do
            local a=obj:GetAttribute(name)
            if a~=nil then return a end
            if obj.Name==name and obj:IsA("ValueBase") then return obj.Value end
        end
    end
    local value=check(root)
    if value~=nil then return value end
    for _,child in ipairs(root:GetDescendants()) do
        value=check(child)
        if value~=nil then return value end
    end
end
      function stat(names)
    local stats=P:FindFirstChild("Stats")
    if stats then
        for _,name in ipairs(names) do
            local v=stats:GetAttribute(name)
            if v~=nil then return v end
            local child=stats:FindFirstChild(name)
            if child and child:IsA("ValueBase") then return child.Value end
        end
        local v=search(stats,names)
        if v~=nil then return v end
    end
    for _,name in ipairs(names) do
        local v=P:GetAttribute(name)
        if v~=nil then return v end
    end
    return "UNKNOWN"
end
      function zone()
    local v=P:GetAttribute("LastDeposit")
    if v==nil then
        local st=P:FindFirstChild("Stats")
        v=st and st:GetAttribute("LastDeposit")
    end
    if v==nil then v=search(P:FindFirstChild("Data"),{"LastDeposit"}) end
    if v==nil then v=P:GetAttribute("CurrentDeposit") end
    if v==nil then v=P:GetAttribute("CurrentArea") end
    if typeof(v)=="Instance" then return v.Name end
    return v==nil and "UNKNOWN" or tostring(v)
end
      function itemData(item)
    local d=item:FindFirstChild("ItemData")
    if not d then return nil,nil,false end
    local weight=d:GetAttribute("Weight")
    local mutation=d:GetAttribute("Modifier")
    if weight==nil then weight=search(d,{"Weight"}) end
    if mutation==nil then mutation=search(d,{"Modifier","Mutation"}) end
    return weight,mutation,true
end

-- Snapshot only replicated attributes and the visible Boosts UI, once per pan.
-- Attribute timers are raw observations, not proof that an event is active.
local patterns={
    "nomad","totem","meteor","geodeshower","blizzard","snowstorm","mythicrift",
    "nimue","riverrapids","solar","volcanic","swampfog","modifiersurge","starfall",
    "sandstorm","void","hallow","candycane","roserain","egghunt","shiftingtide",
    "bonfire","adminshower","adminblessing","thunderstorm","cookie","rainbow",
    "christmas","ornament","presentrain","doubleshard","buffvote","sunblessing",
    "infernalheart","firefly","potion","ambrosia","brew","stardustshake",
    "travelersmix","wateroflife","temporaryevent","boostedluck","luckevent",
    "luckboost","globalbuff","serverbuff","doubleluck","quadrupleluck","eightluck",
    "weather","eventactive","eventtimer","worldevent","activeevent","presentdelivery",
    "giftstorm","rain","fog"
}
local function normalized(v)
    return tostring(v):lower():gsub("[^%w]","")
end
local function relevant(name)
    local k=normalized(name)
    if k=="meteorshards" or k=="voidshards" or k=="voidstone"
        or k=="permluckstacks" then return false end
    for _,p in ipairs(patterns) do
        if k:find(p,1,true) then return true end
    end
    return k=="event" or k=="buff" or k=="buffs"
end
local function detail(name)
    local k=normalized(name)
    return k=="active" or k=="enabled" or k=="stacks" or k=="count"
        or k=="progress" or k=="fill" or k=="amount" or k=="boostname"
        or k=="charge" or k=="percent" or k=="percentage" or k=="level"
        or k:find("fill",1,true)~=nil
        or k=="value" or k:find("timer",1,true)~=nil
        or k:find("remaining",1,true)~=nil
end
local function snapshotBonuses()
    if not S.eventLoggingEnabled then return "DISABLED" end
    local out={}
    local function add(name,v,includeZero)
        if #out>=150 or v==nil or v==false then return end
        if not includeZero and (v==0 or v=="" or v=="0" or v=="0:00" or v=="00:00") then return end
        out[#out+1]=cell(name):sub(1,100).."="..cell(v):sub(1,120)
    end
    local function attrs(obj,prefix,scoped)
        if not obj then return end
        for name,value in pairs(obj:GetAttributes()) do
            if relevant(name) or (scoped and detail(name)) then
                add(prefix..name,value,scoped)
            end
        end
    end
    local function values(obj,prefix,limit)
        if not obj then return end
        for i,child in ipairs(obj:GetChildren()) do
            if i>limit then break end
            if child:IsA("ValueBase") and relevant(child.Name) then
                add(prefix..child.Name,child.Value)
            end
        end
    end
    local W=game:GetService("Workspace")
    local stats=P:FindFirstChild("Stats")
    attrs(W,"World.")
    attrs(P,"Player.")
    attrs(stats,"Stats.")
    values(stats,"Stats.",100)
    attrs(game:GetService("Lighting"),"Lighting.")
    local map=W:FindFirstChild("Map")
    local events=map and map:FindFirstChild("EventStuff")
    if events then
        attrs(events,"Event.")
        values(events,"Event.",100)
        for i,child in ipairs(events:GetChildren()) do
            if i>100 then break end
            if relevant(child.Name) then attrs(child,"Event."..child.Name..".",true) end
        end
    end
    local gui=P:FindFirstChild("PlayerGui")
    local main=gui and gui:FindFirstChild("MainUI")
    local boosts=main and main:FindFirstChild("Boosts")
    if boosts then
        for i,boost in ipairs(boosts:GetChildren()) do
            if i>70 then break end
            -- Only visible boost entries; decorative children are excluded.
            if boost:IsA("GuiObject") and boost.Visible and
                (relevant(boost.Name) or boost:FindFirstChild("Timer") or
                boost:FindFirstChild("Fill") or boost:FindFirstChild("Progress")) then
                local prefix="Boost."..boost.Name
                add(prefix,"VISIBLE")
                attrs(boost,prefix..".",true)
                for j,child in ipairs(boost:GetDescendants()) do
                    if j>40 then break end
                    if detail(child.Name) or relevant(child.Name) then
                        if child:IsA("TextLabel") or child:IsA("TextButton") or child:IsA("TextBox") then
                            add(prefix.."."..child.Name,child.Text,true)
                        elseif child:IsA("ValueBase") then
                            add(prefix.."."..child.Name,child.Value,true)
                        elseif child:IsA("GuiObject") and normalized(child.Name)=="fill" then
                            add(prefix..".FillScale",string.format("%.3f,%.3f",child.Size.X.Scale,child.Size.Y.Scale),true)
                        end
                        attrs(child,prefix.."."..child.Name..".",true)
                    end
                end
            end
        end
    end
    table.sort(out)
    return #out>0 and table.concat(out,"; ") or "NONE OBSERVED"
end
local function panSnapshot()
    local ok,bonuses=pcall(snapshotBonuses)
    return {
        time=os.date("%Y-%m-%d %H:%M:%S"),
        luck=stat({"TotalLuck","ActiveLuck","MiningLuck","Luck"}),
        size=stat({"SizeBoost","SizeMultiplier"}),
        mod=stat({"ModifierBoost","ModBoost","MutationBoost"}),
        cap=stat({"Capacity","PanCapacity"}),zone=zone(),
        bonuses=ok and bonuses or "SNAPSHOT ERROR: "..cell(bonuses)
    }
end
local LOG_HEADER="Time\tPan\tRecord\tMineral\tMutation\tWeight (kg)\tItemID\tLuck\tSize Boost\tModifier Boost\tCapacity\tZone\tObserved bonuses/events\n"
local FLUSH_INTERVAL, FLUSH_BYTES = 10, 32768
L.bytes=0
L.nextFlushAt=os.clock()+FLUSH_INTERVAL
S.eventLoggingEnabled=true
S.eventLogFile="Included in mineral log"
function S.setEventLogging(enabled)
    if not S.alive then return false,"Hub closed" end
    S.eventLoggingEnabled=enabled==true
    if S.eventLoggerButton then
        S.eventLoggerButton.Text="PAN BONUSES: "..(S.eventLoggingEnabled and "ON" or "OFF")
    end
    return true,S.eventLogFile
end
function S.stopEventLogger() end -- No separate event worker or file.

      function flush()
    if L.writing or #L.unsaved==0 then return end
    L.writing=true
    -- Move queued rows aside BEFORE a potentially yielding file operation.
    -- New batches appended during a write must not be erased afterward.
    local batch=L.unsaved
    local batchBytes=L.bytes
    L.unsaved={}
    L.bytes=0
    local chunk=table.concat(batch)
    local destination=FILE
    local ok,err=false,nil
    -- Never read or rewrite an existing log, even on append failure.
    if type(appendfile)=="function" then
        local called,result=pcall(appendfile,destination,chunk)
        ok=called and result~=false
        if not ok then err=result end
    else
        err="appendfile unavailable"
    end
    if ok then
        L.error=nil
        L.retryAt=0
        L.nextFlushAt=os.clock()+FLUSH_INTERVAL
    else
        local retry={}
        for _,line in ipairs(batch) do retry[#retry+1]=line end
        for _,line in ipairs(L.unsaved) do retry[#retry+1]=line end
        L.unsaved=retry
        L.bytes+=batchBytes
        L.error=tostring(err or "No supported file-write API")
        L.retryAt=os.clock()+5
        L.running=false
        if S.refreshMineralLoggerControls then S.refreshMineralLoggerControls() end
        outputWarning("mineral-file-write","[GALAXIS HUB LOGGER] Write failure:",err)
    end
    L.writing=false
end
      function finishBatch(force)
    if #L.pending>0 then
        L.pan+=1
        local p=L.snapshot or panSnapshot()
        local lines={table.concat({
            cell(p.time),cell(L.pan),"PAN","","","","",
            cell(p.luck),cell(p.size),cell(p.mod),cell(p.cap),cell(p.zone),cell(p.bonuses)
        },"\t")}
        for _,d in ipairs(L.pending) do
            local w,m,has=itemData(d.item)
            w=w or d.weight or "UNKNOWN"
            m=m or d.mutation or (has and "None" or "UNKNOWN")
            lines[#lines+1]=table.concat({
                cell(d.time),cell(L.pan),"MINERAL",cell(d.name),cell(m),cell(w),
                cell(d.id),"","","","","",""
            },"\t")
        end
        L.minerals+=#L.pending
        L.pending={}
        L.snapshot=nil
        L.snapshotCycle=nil
        local chunk=table.concat(lines,"\n").."\n"
        L.unsaved[#L.unsaved+1]=chunk
        L.bytes+=#chunk
    end
    if force then flush() end
end
      function logItem(item)
    if not L.running or L.seen[item] or not item:IsA("Tool") then return end
    if item:GetAttribute("ItemType")~="Valuable" then return end
    L.seen[item]=true
    -- If rewards from two auto cycles arrive less than logGap apart, split them.
    if #L.pending>0 and S.waiting and L.snapshotCycle~=S.cycles then finishBatch() end
    if #L.pending==0 then
        L.snapshot=panSnapshot()
        L.snapshotCycle=S.cycles
    end
    local w,m=itemData(item)
    L.pending[#L.pending+1]={
        item=item,time=os.date("%Y-%m-%d %H:%M:%S"),name=item.Name,weight=w,mutation=m,
        id=item:GetAttribute("ItemID") or "UNKNOWN"
    }
    L.lastItem=os.clock()
end
L.running=false -- OFF by default; farming reward tracking stays independent.
L.initialized=false
L.controlBusy=false
L.generation=0
L.retryAt=0
L.nextRotationAt=os.clock()+1800
function S.refreshMineralLoggerControls()
    if S.mineralLoggerButton then
        S.mineralLoggerButton.Text="MINERAL LOG: "..(L.running and "ON" or "OFF")
    end
    if S.mineralFileLabel then
        local name=L.error and ("WRITE ERROR: "..cell(L.error):sub(1,90)) or
            (L.initialized and FILE or "(not started)")
        S.mineralFileLabel.Text="MINERAL LOG: "..(L.running and "ON" or "OFF").." | "..name
    end
end
local function rotateMineralFile()
    if L.writing then return false,"Write in progress; try again" end
    finishBatch(true)
    if L.writing or #L.unsaved>0 then
        return false,L.error or "Old log couldn't be flushed"
    end
    if type(writefile)~="function" or type(appendfile)~="function" then
        return false,"writefile and appendfile are required (no read/rewrite fallback)"
    end
    -- Unique names avoid checking or reading the contents of existing logs.
    local candidate="GalaxisHub_Minerals_"..os.date("%Y%m%d_%H%M%S").."_"..
        HttpService:GenerateGUID(false):sub(1,8)..".txt"
    local ok,err=pcall(writefile,candidate,LOG_HEADER)
    if not ok or err==false then return false,tostring(err) end
    FILE=candidate
    L.logFile=FILE
    L.pan=0
    L.minerals=0
    L.error=nil
    L.initialized=true
    L.retryAt=0
    L.nextRotationAt=os.clock()+1800
    L.nextFlushAt=os.clock()+FLUSH_INTERVAL
    S.refreshMineralLoggerControls()
    S.diagEvent("MINERAL_LOG_NEW_FILE",FILE)
    return true,FILE
end
local function withMineralControl(action)
    if L.controlBusy or L.writing then return false,"Logger busy; try again" end
    L.controlBusy=true
    local ran,ok,detail=pcall(action)
    L.controlBusy=false
    if not ran then return false,tostring(ok) end
    return ok,detail
end
function S.switchToNewMineralLog()
    -- A new file is allowed even with logging OFF. Don't silently turn it ON.
    return withMineralControl(rotateMineralFile)
end
      backpack=P:WaitForChild("BackpackTwo")
for _,item in ipairs(backpack:GetChildren()) do L.seen[item]=true end
      function stopLogger()
    L.running=false
    L.generation+=1
    finishBatch(true)
    S.refreshMineralLoggerControls()
end
function S.setMineralLogging(enabled)
    if not enabled then
        if L.controlBusy then return false,"Logger busy; try again" end
        stopLogger()
        return true,FILE
    end
    if L.running then return true,FILE end
    return withMineralControl(function()
        if not S.alive then return false,"Hub closed" end
        if not L.initialized then
            -- Start a fresh session file instead of rereading a potentially huge old log.
            local ok,err=rotateMineralFile()
            if not ok then return false,err end
        else
            finishBatch(true)
            if L.writing or #L.unsaved>0 then
                return false,L.error or "Old log couldn't be flushed"
            end
        end
        if not S.alive then return false,"Hub closed" end
        -- Don't log items acquired while disabled or recount existing inventory.
        for _,item in ipairs(backpack:GetChildren()) do L.seen[item]=true end
        L.generation+=1
        L.running=true
        L.error=nil
        L.nextRotationAt=os.clock()+1800
        S.refreshMineralLoggerControls()
        return true,FILE
    end)
end
E.StopUniversalLogger=stopLogger
bind(backpack.ChildAdded,function(item)
    if L.running then
        logItem(item)
        if item:GetAttribute("ItemType")==nil then
            local generation=L.generation
            task.delay(.1,function()
                if L.running and L.generation==generation then logItem(item) end
            end)
        end
    elseif item:IsA("Tool") then
        -- Preserve the dedup set for items acquired or re-equipped while OFF.
        L.seen[item]=true
    end
    if not S.running or not S.waiting then return end
    local id=S.token
    task.delay(.02,function()
        if not valid(id) or not S.waiting or not item:IsA("Tool") then return end
        if item:GetAttribute("ItemType")=="Valuable" and not S.seen[item] then
            S.seen[item]=true
            S.rewards+=1
            S.lastReward=os.clock()
        end
    end)
end)
-- One worker for the Hub lifetime; toggling does not spawn duplicates.
task.spawn(function()
    while S.alive do
        task.wait(L.running and .05 or .5)
        if not S.alive then break end
        if not L.controlBusy then
            if #L.pending>0 and (not L.running or os.clock()-L.lastItem>=CFG.logGap) then
                finishBatch()
            end
            if #L.unsaved>0 and os.clock()>=L.retryAt and
                (not L.running or L.bytes>=FLUSH_BYTES or os.clock()>=L.nextFlushAt) then
                flush()
            end
            if L.running and not L.writing and os.clock()>=L.nextRotationAt then
                local ok,err=S.switchToNewMineralLog()
                if not ok then
                    L.nextRotationAt=os.clock()+30
                    outputWarning("mineral-rotation","[GALAXIS HUB LOGGER] Rotation failed:",err)
                end
            end
        end
    end
    -- Flush a final queued batch if a write was already underway when closed.
    if #L.pending>0 or #L.unsaved>0 then finishBatch(true) end
end)

