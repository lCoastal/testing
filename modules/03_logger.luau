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
      function flush()
    if L.writing or #L.unsaved==0 then return end
    L.writing=true
    -- Move queued rows aside BEFORE a potentially yielding file operation.
    -- New batches appended during a write must not be erased afterward.
    local batch=L.unsaved
    L.unsaved={}
    local chunk=table.concat(batch)
    local destination=FILE
    local ok,err=false,nil
    -- Prefer appendfile, but fall back to read+write if the executor exposes
    -- appendfile but its implementation fails for this file.
    if type(appendfile)=="function" then
        ok,err=pcall(appendfile,destination,chunk)
    end
    if not ok and type(readfile)=="function" and type(writefile)=="function" then
        local readOk,existing=pcall(readfile,destination)
        if readOk and type(existing)=="string" then
            ok,err=pcall(writefile,destination,existing..chunk)
        else
            err="Could not read existing mineral log: "..tostring(existing)
        end
    end
    if ok then
        L.error=nil
    else
        local retry={}
        for _,line in ipairs(batch) do retry[#retry+1]=line end
        for _,line in ipairs(L.unsaved) do retry[#retry+1]=line end
        L.unsaved=retry
        L.error=tostring(err or "No supported file-write API")
        outputWarning("mineral-file-"..tostring(err),"[GALAXIS HUB LOGGER] Write failure:",err)
    end
    L.writing=false
end
      function finishBatch()
    if #L.pending>0 then
        L.pan+=1
        local lines={}
        for _,d in ipairs(L.pending) do
            local w,m,has=itemData(d.item)
            w=w or d.weight or "UNKNOWN"
            m=m or d.mutation or (has and "None" or "UNKNOWN")
            lines[#lines+1]=table.concat({
                cell(d.time),cell(L.pan),cell(d.name),cell(m),cell(w),
                cell(d.id),cell(d.luck),cell(d.size),cell(d.mod),cell(d.cap),cell(d.zone)
            },"\t")
        end
        L.minerals+=#L.pending
        L.pending={}
        L.unsaved[#L.unsaved+1]=table.concat(lines,"\n").."\n"
    end
    flush()
end
      function logItem(item)
    if not L.running or L.seen[item] or not item:IsA("Tool") then return end
    if item:GetAttribute("ItemType")~="Valuable" then return end
    L.seen[item]=true
    local w,m=itemData(item)
    L.pending[#L.pending+1]={
        item=item,time=os.date("%Y-%m-%d %H:%M:%S"),name=item.Name,weight=w,mutation=m,
        id=item:GetAttribute("ItemID") or "UNKNOWN",
        luck=stat({"TotalLuck","ActiveLuck","MiningLuck","Luck"}),
        size=stat({"SizeBoost","SizeMultiplier"}),
        mod=stat({"ModifierBoost","ModBoost","MutationBoost"}),
        cap=stat({"Capacity","PanCapacity"}),zone=zone()
    }
    L.lastItem=os.clock()
end
-- Read the existing log once at startup to resume pan numbering.
function S.logStats(raw)
    local maxPan,count=0,0
    for line in raw:gmatch("[^\r\n]+") do
        local n=tonumber(line:match("^[^\t]*\t([^\t]+)\t"))
        if n then
            maxPan=math.max(maxPan,n)
            count+=1
        end
    end
    return maxPan,count
end
function S.initializeMineralFile()
    if type(writefile)~="function" then
        L.error="writefile unavailable"
        return
    end
    if fileExists(FILE) then
        if type(readfile)~="function" then
            L.error="readfile required to resume an existing mineral log"
            return
        end
        local ok,raw=pcall(readfile,FILE)
        if not ok then L.error="Cannot read existing log: "..tostring(raw);return end
        if raw~="" then
            if raw:sub(1,#HEADER)~=HEADER then
                L.error="Existing log format differs; cannot safely append"
                return
            end
            L.pan,L.minerals=S.logStats(raw)
        else
            local written,err=pcall(writefile,FILE,HEADER)
            if not written then L.error=tostring(err) end
        end
    else
        local ok,err=pcall(writefile,FILE,HEADER)
        if not ok then L.error=tostring(err) end
    end
end
L.running=false -- Mineral logging disabled; preserve farming reward tracking.
L.nextRotationAt=os.clock()+1800
function S.switchToNewMineralLog()
    if not L.running then return false,"Logger stopped" end
    if L.writing then return false,"Write in progress; try again" end
    finishBatch()
    if L.writing or #L.unsaved>0 or L.error then
        return false,L.error or "Old log couldn't be flushed"
    end
    if type(writefile)~="function" then return false,"writefile unavailable" end
    local base="GalaxisHub_Minerals_"..os.date("%Y%m%d_%H%M%S")
    local candidate=base..".txt"
    local suffix=1
    while fileExists(candidate) do
        suffix+=1
        candidate=base.."_"..suffix..".txt"
    end
    local ok,err=pcall(writefile,candidate,HEADER)
    if not ok then return false,tostring(err) end
    local saved,saveErr=pcall(writefile,ACTIVE_LOG_POINTER,candidate)
    if not saved then
        return false,"Failed to save current log filename: "..tostring(saveErr)
    end
    FILE=candidate
    L.logFile=FILE
    L.pan=0
    L.minerals=0
    L.error=nil
    L.nextRotationAt=os.clock()+1800
    S.diagEvent("MINERAL_LOG_NEW_FILE",FILE)
    return true,FILE
end
      backpack=P:WaitForChild("BackpackTwo")
for _,item in ipairs(backpack:GetChildren()) do L.seen[item]=true end
      function stopLogger()
    if not L.running then return end
    L.running=false
    finishBatch()
end
E.StopUniversalLogger=stopLogger
bind(backpack.ChildAdded,function(item)
    if L.running then
        logItem(item)
        if item:GetAttribute("ItemType")==nil then
            task.delay(.1,function() if L.running then logItem(item) end end)
        end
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
task.spawn(function()
    while L.running do
        task.wait(.05)
        if #L.pending>0 and os.clock()-L.lastItem>=CFG.logGap then
            finishBatch()
        elseif #L.unsaved>0 then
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
end)

-- Remove half-initialized GUIs left behind by earlier startup crashes.
-- Also cleans old windows whose Close handler was never installed.

-- Independent, read-only temporary-effect/world-event logger.
-- Deliberately separate from L.running and the disabled action trace.
do
    local W = game:GetService("Workspace")
    local lighting = game:GetService("Lighting")
    local file, fileSize, ready = nil, 0, false
    local queue, state = {}, {}
    local dropped, writing, stopped = 0, false, false
    local MAX_QUEUE, MAX_BYTES = 400, 256 * 1024
    local HEADER = "Time (local)\tServer Job\tKind\tSignal\tSource\tPrevious\tCurrent\tObserved seconds\n"
    local job = tostring(game.JobId)
    local patterns = {
        "nomad", "totem", "meteor", "geodeshower", "blizzard", "snowstorm",
        "mythicrift", "nimue", "riverrapids", "solarf", "volcaniceruption",
        "swampfog", "modifiersurge", "starfall", "sandstorm", "void",
        "hallow", "candycane", "roserain", "egghunt", "shiftingtide",
        "bonfire", "adminshower", "adminblessing", "thunderstorm",
        "cookie", "rainbow", "christmas", "ornament", "presentrain",
        "doubleshard", "buffvote", "sunblessing", "infernalheart",
        "firefly", "potion", "ambrosia", "brew", "stardustshake",
        "travelersmix", "wateroflife", "temporaryevent", "boostedluck",
        "luckevent", "luckboost", "globalbuff", "serverbuff", "doubleluck",
        "quadrupleluck", "eightluck", "weather", "eventactive", "eventtimer",
        "worldevent", "activeevent", "presentdelivery", "giftstorm"
    }
    local function normalized(v)
        return tostring(v):lower():gsub("[^%w]", "")
    end
    local function relevant(v)
        local k = normalized(v)
        if k == "rain" or k == "fog" or k == "eruption" or k == "rapids"
            or k == "solar" or k == "event" or k == "events" or k == "eventtime"
            or k == "buff" or k == "buffs" then return true end
        -- These are currencies, equipment or persistent stats, not live effects.
        if k == "meteorshards" or k == "voidshards" or k == "friendtotemluck"
            or k == "permluckstacks" or k == "voidstone" then return false end
        for _, pattern in ipairs(patterns) do
            if k:find(pattern, 1, true) then return true end
        end
        return false
    end
    local function field(v)
        if v == nil then return "-" end
        return (tostring(v):gsub("[%c]", " ")):sub(1, 200)
    end
    local function row(kind, label, source, prev, value, duration)
        local line = table.concat({
            os.date("%Y-%m-%d %H:%M:%S"), field(job), field(kind), field(label),
            field(source), field(prev), field(value), field(duration)
        }, "\t") .. "\n"
        if #queue >= MAX_QUEUE then
            table.remove(queue, 1)
            dropped = dropped + 1
        end
        queue[#queue+1] = line
    end
    local function openLog()
        if type(writefile) ~= "function" then return false, "writefile unavailable" end
        local base = "GalaxisHub_Events_" .. os.date("%Y%m%d_%H%M%S")
        local candidate, i = base .. ".txt", 1
        while fileExists(candidate) do
            candidate = base .. "_" .. i .. ".txt"
            i = i + 1
        end
        local ok, err = pcall(writefile, candidate, HEADER)
        if not ok then return false, err end
        file, fileSize, ready = candidate, #HEADER, true
        S.eventLogFile, S.eventLogError = file, nil
        if S.eventLogFileLabel then S.eventLogFileLabel.Text = "EVENT LOG: " .. file end
        print("[GALAXIS EVENTS] Log file: " .. file)
        return true
    end
    local function flushEvents()
        if writing or (#queue == 0 and dropped == 0) then return end
        writing = true
        local batch, lost = queue, dropped
        queue, dropped = {}, 0
        local warningRow = ""
        if lost > 0 then
            warningRow = table.concat({
                os.date("%Y-%m-%d %H:%M:%S"), field(job), "WARNING",
                "Queue overflow", "Event logger", "-", tostring(lost) .. " rows dropped", "-"
            }, "\t") .. "\n"
        end
        local chunk = warningRow .. table.concat(batch)
        local ok, err = true, nil
        if not ready or fileSize + #chunk > MAX_BYTES then ok, err = openLog() end
        if ok then
            ok, err = false, "appendfile unavailable"
            if type(appendfile) == "function" then
                ok, err = pcall(appendfile, file, chunk)
            end
            if not ok and type(readfile) == "function" and type(writefile) == "function" then
                local readOK, old = pcall(readfile, file)
                if readOK and type(old) == "string" and #old <= MAX_BYTES then
                    ok, err = pcall(writefile, file, old .. chunk)
                end
            end
        end
        if ok then
            fileSize = fileSize + #chunk
            S.eventLogError = nil
            if S.eventLogFileLabel then S.eventLogFileLabel.Text = "EVENT LOG: " .. file end
        else
            -- Bounded retry queue even if executor file I/O fails repeatedly.
            for _, line in ipairs(queue) do batch[#batch+1] = line end
            local excess = math.max(0, #batch - MAX_QUEUE)
            local retry = {}
            for i = excess + 1, #batch do retry[#retry+1] = batch[i] end
            queue = retry
            dropped = dropped + excess + lost
            S.eventLogError = tostring(err)
            if S.eventLogFileLabel then S.eventLogFileLabel.Text = "EVENT LOG: WRITE ERROR" end
            outputWarning("event-log-write", "[GALAXIS EVENTS] Write failed:", err)
        end
        writing = false
    end
    -- Interpret only explicit clock/number strings as timers. Keep other
    -- values (e.g. "Ready" or "3/6" Nomad progress) as raw observations.
    local function seconds(v)
        if type(v) == "number" then return v end
        if type(v) ~= "string" then return nil end
        local t = v:match("^%s*(.-)%s*$")
        local h, m, s = t:match("^(%d+):(%d%d):(%d%d)$")
        if h then return tonumber(h)*3600 + tonumber(m)*60 + tonumber(s) end
        m, s = t:match("^(%d+):(%d%d)$")
        if m then return tonumber(m)*60 + tonumber(s) end
        local n = t:match("^(%d+)%s*[sS]$") or t:match("^(%d+)$")
        return tonumber(n)
    end
    local function timerName(name)
        local k = normalized(name)
        return k:find("timer", 1, true) ~= nil or k:find("cooldown", 1, true) ~= nil
            or k:find("remaining", 1, true) ~= nil or k:find("expires", 1, true) ~= nil
            or k:find("readyat", 1, true) ~= nil or k:find("endtime", 1, true) ~= nil
    end
    local function observe(key, label, source, value, mode, seen)
        if seen then seen[key] = true end
        local old = state[key]
        if value == nil then
            if old then
                row("UNOBSERVED", label, source, old.value, nil)
                state[key] = nil
            end
            return
        end
        local now = os.clock()
        if not old then
            state[key] = {value=value, label=label, source=source, mode=mode,
                activeAt=value == true and now or nil}
            row("INITIAL", label, source, nil, value)
            return
        end
        if old.value == value then return end
        local prev = old.value
        old.value = value
        if mode == "ui" then
            row(value == true and "UI_SHOWN" or "UI_HIDDEN", label, source, prev, value)
        elseif mode == "timer" then
            local a, b = seconds(prev), seconds(value)
            if a and b then
                if a <= 0 and b > 0 then
                    row("TIMER_STARTED", label, source, prev, value)
                elseif a > 0 and b <= 0 then
                    row("TIMER_ZERO", label, source, prev, value)
                elseif b > a + 2 then
                    row("TIMER_RESET_OR_EXTENDED", label, source, prev, value)
                end
                -- Normal countdown ticks are intentionally not logged.
            else
                row("TIMER_TEXT_CHANGED", label, source, prev, value)
            end
        elseif type(value) == "boolean" and type(prev) == "boolean" then
            if value then
                old.activeAt = now
                row("ON", label, source, prev, value)
            else
                row("OFF", label, source, prev, value,
                    old.activeAt and math.floor(now-old.activeAt) or nil)
                old.activeAt = nil
            end
        else
            row("VALUE_CHANGED", label, source, prev, value)
        end
    end
    local function attr(root, name, value, seen)
        local path = root:GetFullName()
        local key = path .. "@" .. name
        observe(key, name, key, value, timerName(name) and "timer" or "value", seen)
    end
    local function attributes(root, seen, scoped)
        if not root then return end
        for name, value in pairs(root:GetAttributes()) do
            if relevant(name) or (scoped and (timerName(name) or normalized(name) == "active"
                or normalized(name) == "enabled" or normalized(name) == "stacks"
                or normalized(name) == "progress")) then
                attr(root, name, value, seen)
            end
        end
    end
    local function valueChild(child, seen)
        if child:IsA("ValueBase") and relevant(child.Name) then
            local path = child:GetFullName()
            observe(path, child.Name, path, child.Value,
                timerName(child.Name) and "timer" or "value", seen)
        end
    end
    local function uiText(child, label, mode, seen)
        if not child then return end
        local value = nil
        if child:IsA("TextLabel") or child:IsA("TextButton") or child:IsA("TextBox") then
            value = child.Text
        elseif child:IsA("ValueBase") then
            value = child.Value
        end
        if value ~= nil then
            local path = child:GetFullName()
            observe(path .. "#text", label, path, value, mode, seen)
        end
    end
    local function sample()
        local seen = {}
        attributes(W, seen)
        attributes(P, seen)
        attributes(lighting, seen)
        local stats = P:FindFirstChild("Stats")
        if stats then
            attributes(stats, seen)
            for i, child in ipairs(stats:GetChildren()) do
                if i > 100 then break end
                valueChild(child, seen)
            end
        end
        -- Only this small replicated event folder, never Workspace descendants.
        local map = W:FindFirstChild("Map")
        local eventStuff = map and map:FindFirstChild("EventStuff")
        if eventStuff then
            attributes(eventStuff, seen)
            for i, child in ipairs(eventStuff:GetChildren()) do
                if i > 100 then break end
                valueChild(child, seen)
                if relevant(child.Name) then
                    attributes(child, seen, true)
                end
            end
        end
        -- The prior discovery confirmed MainUI.Boosts.Nomad's Compass.Timer.
        -- Monitor all direct Boosts entries for new/unknown effects too.
        local gui = P:FindFirstChild("PlayerGui")
        local main = gui and gui:FindFirstChild("MainUI")
        local boosts = main and main:FindFirstChild("Boosts")
        if boosts then
            for i, boost in ipairs(boosts:GetChildren()) do
                if i > 70 then break end
                if boost:IsA("GuiObject") then
                    local path = boost:GetFullName()
                    if relevant(boost.Name) or boost:FindFirstChild("Timer") then
                        observe(path .. "#visible", boost.Name, path .. ".Visible", boost.Visible, "ui", seen)
                        attributes(boost, seen, true)
                        uiText(boost:FindFirstChild("Timer"), boost.Name .. " timer", "timer", seen)
                        for _, name in ipairs({"Stacks", "Count", "Progress", "Fill", "Amount", "BoostName"}) do
                            uiText(boost:FindFirstChild(name), boost.Name .. " " .. name, "value", seen)
                        end
                    end
                end
            end
        end
        -- Removed attributes/GUI objects are unobserved, not a proven expiration.
        for key, old in pairs(state) do
            if not seen[key] then observe(key, old.label, old.source, nil, old.mode) end
        end
    end
    local function sampleSafely()
        local ok, err = pcall(sample)
        if not ok then
            outputWarning("event-log-sample", "[GALAXIS EVENTS] Read failed:", err)
        end
    end
    -- Immediate changes to replicated flags; one connection each, not one
    -- per attribute. The bounded one-second sample also picks up UI changes.
    for _, root in ipairs({W, P, lighting}) do
        bind(root.AttributeChanged, function(name)
            if not stopped and S.alive and relevant(name) then
                attr(root, name, root:GetAttribute(name))
            end
        end)
    end
    S.eventLogFile = "(initializing)"
    S.stopEventLogger = function()
        if stopped then return end
        stopped = true
        row("SESSION_END", "Event logger", "Beta", nil, "Closed")
        flushEvents()
    end
    row("SESSION_START", "Event logger", "Beta", nil, "Read-only; timers are observations")
    sampleSafely()
    flushEvents()
    task.spawn(function()
        local nextFlush = os.clock() + 3
        while S.alive and not stopped do
            task.wait(1)
            if not S.alive or stopped then break end
            sampleSafely()
            if os.clock() >= nextFlush then
                flushEvents()
                nextFlush = os.clock() + 3
            end
        end
        -- If the GUI closed during a yielding write, flush the queued end row.
        flushEvents()
    end)
end
