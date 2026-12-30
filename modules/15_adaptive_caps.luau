-- Adaptive Luck Cap trials: aggregate only, single-target objectives.
-- Never compare different deposits, build/stat/boost contexts, or trial arms.
local FILE="GalaxisHub_AdaptiveCaps_v1.json"
local data={}
local dirty=false
local MAX_CONTEXTS=96
local MAX_ARMS=16
local MIN_PANS=25
local MIN_HITS=5
if type(readfile)=="function" then
    local ok,raw=pcall(readfile,FILE)
    if ok and type(raw)=="string" and #raw<=512000 then
        local decoded,value=pcall(function() return HttpService:JSONDecode(raw) end)
        if decoded and type(value)=="table" then data=value end
    end
end
local function active()
    return E.GalaxisDynamicCaps~=false
end
local function atom(v)
    if type(v)=="number" then return string.format("%.6f",v) end
    return tostring(v)
end
local function context(zone, mineral, available)
    local stats=P:FindFirstChild("Stats")
    if not stats then return nil end
    local parts={tostring(game.PlaceVersion),zone,mineral,S.buildAppliedKey or "manual","uncapped="..atom(available)}
    local function attributes(obj,prefix,all)
        if not obj then return end
        for k,v in pairs(obj:GetAttributes()) do
            local name=k:lower()
            local relevant=all or name:find("event",1,true) or name:find("totem",1,true)
                or name:find("luck",1,true) or name:find("potion",1,true) or name:find("blessing",1,true)
                or name:find("firefly",1,true) or name:find("solar",1,true) or name:find("christmas",1,true)
                or name:find("rain",1,true) or name:find("buff",1,true) or name:find("boost",1,true)
                or name:find("meteor",1,true) or name:find("nomad",1,true) or name:find("candy",1,true)
                or name:find("ornament",1,true) or name:find("night",1,true) or name:find("weather",1,true)
            if relevant and name~="luck" and not name:find("maximumluck",1,true) and not name:find("luckcap",1,true) and (type(v)=="number" or type(v)=="boolean" or type(v)=="string") then
                if not all and type(v)=="number" and (name:find("timer",1,true) or name:find("remaining",1,true)) then
                    v=v>0
                end
                -- Currency/account counters are not active boosts.
                if name~="meteorshards" and name~="voidshards" then
                    parts[#parts+1]=prefix..k.."="..atom(v)
                end
            end
        end
    end
    attributes(stats,"s:",true)
    attributes(P,"p:",false)
    attributes(workspace,"w:",false)
    local map=workspace:FindFirstChild("Map")
    attributes(map and map:FindFirstChild("EventStuff"),"e:",false)
    local pg=P:FindFirstChild("PlayerGui")
    local main=pg and pg:FindFirstChild("MainUI")
    local boosts=main and main:FindFirstChild("Boosts")
    if boosts then
        for _,v in ipairs(boosts:GetChildren()) do
            if v:IsA("GuiObject") and v.Visible then parts[#parts+1]="boost:"..v.Name end
        end
    end
    parts[#parts+1]="turbo="..tostring(S.turbo)
    parts[#parts+1]="doubleShake="..tostring(S.doubleShake)
    -- Avoid crossing half-hour rotation windows in the Void.
    if zone:find("The Void",1,true) then parts[#parts+1]="rotation="..math.floor(os.time()/1800) end
    table.sort(parts)
    return table.concat(parts,"|")
end
local function prune()
    local keys={}
    for k,v in pairs(data) do
        if type(v)~="table" or type(v.arms)~="table" then data[k]=nil
        else keys[#keys+1]=k end
    end
    table.sort(keys,function(a,b) return (tonumber(data[a].last) or 0)>(tonumber(data[b].last) or 0) end)
    for i=MAX_CONTEXTS+1,#keys do data[keys[i]]=nil end
end
prune()
local function getEntry(key)
    local e=data[key]
    if not e then e={arms={},visits=0,last=os.time()};data[key]=e end
    e.last=os.time()
    prune()
    return e
end
local function armKey(cap) return cap and tostring(cap) or "NONE" end
local function row(e,key)
    local a=e.arms[key]
    if type(a)~="table" then
        local count=0
        for _ in pairs(e.arms) do count+=1 end
        if count>=MAX_ARMS then return nil end
        a={n=0,hits=0,seconds=0,luckSum=0,visits=0};e.arms[key]=a
    end
    return a
end
local function eligible(group)
    return active() and #group==1 and group[1].m~="Firefly Stone"
end
function S.prepareAdaptiveCap(group,id)
    if not eligible(group) or S.adaptiveTrial or S.adaptiveTrialSkipped then return true end
    if S.dredgeAppliedCap=="NONE" or S.dredgeAppliedCap=="UNSET" then return true end
    local rem=RS:FindFirstChild("Remotes")
    local settings=rem and rem:FindFirstChild("Settings")
    local cap=settings and settings:FindFirstChild("ChangeSetting")
    if not cap or not pcall(function() cap:FireServer("MaximumLuck","None") end) then
        return false
    end
    S.dredgeAppliedCap="NONE"
    S.dredgeCapLockedZone=nil;S.dredgeCapLockedKey=nil
    S.dredgeUncappedLuck=nil
    S.dredgeLuckReadyAt=os.clock()+1
    S.dredgeBuildReplan=true
    return false
end
function S.pickAdaptiveCap(zone,group,baseline,available)
    if not eligible(group) or type(available)~="number" or available<=0 then return baseline end
    if S.adaptiveTrial then return S.adaptiveTrial.cap end
    if S.adaptiveTrialSkipped then return baseline end
    local mineral=group[1].m
    local key=context(zone,mineral,available)
    if not key then S.adaptiveTrialSkipped=true;return baseline end
    if baseline and baseline>=available then baseline=nil end
    local entry=getEntry(key)
    local allowed={}
    local low=S.buildAppliedKey=="Item Farming"
    local limit=S.itemFarmingLuckLimit and S.itemFarmingLuckLimit() or 25000
    for _,v in ipairs(CAPS) do
        if v<available and (not low or v<=limit) then allowed[#allowed+1]=v end
    end
    -- Uncapped is a candidate only if it stays within the current
    -- charged/uncharged Item Farming limit.
    if not low or available<=limit then allowed[#allowed+1]=math.huge end
    local function capKeyFor(v) return v==math.huge and "NONE" or tostring(v) end
    local center=baseline or math.huge
    -- Once a neighbor has enough evidence, use it as the next center and
    -- explore one additional step in either direction on future visits.
    local baseArm=entry.arms[capKeyFor(center)]
    if baseArm and baseArm.n>=MIN_PANS and baseArm.seconds>0 then
        local best=baseArm.hits/baseArm.seconds
        for _,v in ipairs(allowed) do
            local a=entry.arms[capKeyFor(v)]
            if a and a.n>=MIN_PANS and a.hits>=MIN_HITS and a.seconds>0 then
                local rate=a.hits/a.seconds
                if rate>best*1.10 then center=v;best=rate end
            end
        end
    end
    local nearest
    for i,v in ipairs(allowed) do if v==center then nearest=i;break end end
    if not nearest then S.adaptiveTrialSkipped=true;return baseline end
    local candidates={allowed[nearest]}
    if nearest>1 then candidates[#candidates+1]=allowed[nearest-1] end
    if nearest<#allowed then candidates[#candidates+1]=allowed[nearest+1] end
    local function asCap(v) if v==math.huge then return nil end return v end
    local chosen=candidates[1]
    entry.visits=(entry.visits or 0)+1
    -- Explore baseline, lower, higher on separate objective visits until
    -- sufficient data exists. Rare targets with no hits cannot win by noise.
    local pending=nil
    for _,v in ipairs(candidates) do
        local a=row(entry,armKey(asCap(v)))
        if a and a.n<MIN_PANS and (not pending or (a.visits or 0)<pending.visits) then
            pending={v=v,visits=a.visits or 0}
        end
    end
    if pending then chosen=pending.v else
        local base=row(entry,armKey(asCap(chosen)))
        local best=base and base.seconds>0 and base.hits/base.seconds or 0
        for _,v in ipairs(candidates) do
            local a=row(entry,armKey(asCap(v)))
            if a and a.n>=MIN_PANS and a.hits>=MIN_HITS and a.seconds>0 and a.hits/a.seconds>best*1.10 then
                chosen=v;best=a.hits/a.seconds
            end
        end
        if entry.visits%5==0 then
            local least=nil
            for _,v in ipairs(candidates) do
                local a=row(entry,armKey(asCap(v)))
                if a and (not least or a.n<least.n) then least={v=v,n=a.n} end
            end
            if least then chosen=least.v end
        end
    end
    local cap=asCap(chosen)
    local a=row(entry,armKey(cap))
    if not a then S.adaptiveTrialSkipped=true;return baseline end
    a.visits=(a.visits or 0)+1
    dirty=true
    S.adaptiveTrial={key=key,zone=zone,mineral=mineral,available=available,cap=cap,arm=armKey(cap)}
    S.dredgeCapLockedZone=nil;S.dredgeCapLockedKey=nil
    S.diagEvent("ADAPTIVE_CAP",mineral.." @ "..zone.." | baseline="..armKey(baseline).." | testing="..armKey(cap).." | prior pans="..a.n)
    return cap
end
function S.adaptivePanStart()
    local t=S.adaptiveTrial
    if not active() or not t or S.dredgeAppliedCap~=t.arm then return nil end
    local key=context(t.zone,t.mineral,t.available)
    local st=P:FindFirstChild("Stats")
    local luck=st and tonumber(st:GetAttribute("Luck"))
    if key~=t.key or not luck or luck<=0 then return nil end
    return {trial=t,luck=luck}
end
function S.adaptivePanDone(sample,elapsed)
    if not sample or not active() or sample.trial~=S.adaptiveTrial or elapsed<=0 or elapsed>90 then return end
    local t=sample.trial
    if S.dredgeAppliedCap~=t.arm or (S.rewards or 0)<=0 then return end
    local st=P:FindFirstChild("Stats")
    local luck=st and tonumber(st:GetAttribute("Luck"))
    if not luck or math.abs(luck-sample.luck)>math.max(1,sample.luck*.01) or context(t.zone,t.mineral,t.available)~=t.key then return end
    local e=data[t.key]
    local a=e and row(e,t.arm)
    if not a then return end
    if a.n>0 and math.abs(sample.luck-a.luckSum/a.n)>math.max(1,a.luckSum/a.n*.03) then return end
    local hits=0
    for item in pairs(S.seen or {}) do
        if typeof(item)=="Instance" and item.Name==t.mineral then hits+=1 end
    end
    a.n+=1; a.hits+=hits; a.seconds+=elapsed; a.luckSum+=sample.luck
    e.last=os.time()
    dirty=true
end
-- Small aggregate file, not raw mineral logs. One background save at most
-- per 20 seconds, and a final save after closing.
task.spawn(function()
    while S.alive do
        task.wait(20)
        if dirty and type(writefile)=="function" then
            local ok,raw=pcall(function() return HttpService:JSONEncode(data) end)
            if ok and #raw<=512000 then
                local saved,result=pcall(writefile,FILE,raw)
                if saved and result~=false then dirty=false end
            end
        end
    end
end)
E.GalaxisAdaptiveCapsReport=function()
    local ok,raw=pcall(function() return HttpService:JSONEncode(data) end)
    return ok and raw or ""
end
