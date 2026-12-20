-- Galaxis module: 09_farming.luau
-- Loaded by beta.luau into the shared Galaxis environment.
      function getSell()
    local rem=RS:FindFirstChild("Remotes")
    local shop=rem and rem:FindFirstChild("Shop")
    local r=shop and shop:FindFirstChild("SellAll")
    return r and r:IsA("RemoteFunction") and r or nil
end
-- Exactly one SellAll request for each successfully completed pan
-- while Auto Sell is enabled. Sequential queue prevents dropped pans.
-- Sales run separately, so digging is never blocked by selling.
      function autoSell(id,cycle)
    if not S.sell or not valid(id) or S.lastQueuedCycle==cycle then return end
    -- Do not suppress all future sales because one Treasure Chest Tool
    -- exists in inventory. SellAll's actual item filtering is server-owned.
    -- Treasure routing temporarily sets S.sell=false to pause new requests.
    S.lastQueuedCycle=cycle
    S.sellQueue[#S.sellQueue+1]={id=id,cycle=cycle,queuedAt=os.clock()}
    S.diagEvent("SELL_QUEUED","pan "..tostring(cycle))
    if S.selling then return end
    S.selling=true
    task.spawn(function()
        while S.alive and #S.sellQueue>0 do
            local job=table.remove(S.sellQueue,1)
            if valid(job.id) and S.sell then
                -- Let rewards replicate and the logger flush before selling.
                -- Do not wait for newer pans indefinitely.
                local deadline=os.clock()+2.5
                while valid(job.id) and S.sell and os.clock()<deadline do
                    if os.clock()-job.queuedAt>=CFG.logGap
                        and #L.pending==0 and #L.unsaved==0 and not L.writing then
                        break
                    end
                    task.wait(.025)
                end
                if valid(job.id) and S.sell then
                    local r=getSell()
                    if r then
                        local startedAt=os.clock()
                        S.diagEvent("SELL_START","pan "..tostring(job.cycle))
                        local ok,response=pcall(function() return r:InvokeServer() end)
                        local accepted=ok and response~=false
                        S.diagLastSellResponse=ok and tostring(response)
                            or ("ERROR: "..tostring(response))
                        S.diagLastSellCycle=job.cycle
                        S.diagLastSellAt=os.clock()
                        S.diagEvent(accepted and "SELL_END" or "SELL_ERROR",
                            string.format("pan %s | %.3fs | %s",
                                tostring(job.cycle),os.clock()-startedAt,
                                S.diagLastSellResponse))
                        if not accepted then
                            show("Auto Sell failed/rejected on pan "..job.cycle..
                                ": "..S.diagLastSellResponse:sub(1,60))
                        end
                    else
                        S.sell=false
                        sellB.Text="AUTO SELL: OFF"
                        show("SellAll unavailable")
                    end
                end
            end
        end
        S.selling=false
    end)
end

-- Present Rain uses landed models in workspace.PresentRainLocal.
-- Run on the EXISTING farm coroutine, never a competing movement loop.
S.presentEnabled=true
S.presentBusy=false
S.presentRadius=150
S.presentIgnored=setmetatable({}, {__mode="k"})
S.presentNextScan=0

function S.presentCycle(id)
    if not valid(id) or not S.running or not S.dredge
        or not S.presentEnabled or S.presentBusy
        or S.treasureBusy or S.treasureDispatchBusy
        or S.treasurePanCycleActive
        or not workspace:GetAttribute("PresentRain") then
        return false
    end
    if os.clock()<S.presentNextScan then return false end
    S.presentNextScan=os.clock()+.35
    local folder=workspace:FindFirstChild("PresentRainLocal")
    if not folder then return false end

    local function characterParts()
        local c=P.Character
        local h=c and c:FindFirstChildOfClass("Humanoid")
        local rr=c and c:FindFirstChild("HumanoidRootPart")
        if h and rr and h.Health>0 then return c,h,rr end
    end
    local function active()
        return valid(id) and S.running and S.dredge and S.presentEnabled
            and not S.treasureBusy and not S.treasureDispatchBusy
            and workspace:GetAttribute("PresentRain") and folder.Parent==workspace
    end
    local function landed(model)
        if not model:IsA("Model") then return false end
        for _,obj in ipairs(model:GetDescendants()) do
            if obj:IsA("PointLight") and math.abs(obj.Brightness-1.5)<.01
                and math.abs(obj.Range-10)<.01
                and obj.Color==Color3.fromRGB(255,214,120) then
                return true
            end
        end
        return false
    end
    local function clear(c,rr,pos)
        -- Check a corridor, not just a point. Use physical collision geometry
        -- and exclude the avatar and temporary present visuals.
        local delta=pos-rr.Position
        if math.abs(delta.Y)>12 then return false end
        local flat=Vector3.new(delta.X,0,delta.Z)
        if flat.Magnitude<.1 then return true end
        local side=Vector3.new(-flat.Z,0,flat.X).Unit*.85
        local params=RaycastParams.new()
        params.FilterType=Enum.RaycastFilterType.Exclude
        params.FilterDescendantsInstances={c,folder}
        params.IgnoreWater=true
        params.RespectCanCollide=true
        for _,offset in ipairs({Vector3.zero,side,-side,Vector3.new(0,1.4,0)}) do
            local from=rr.Position+offset
            local to=pos+Vector3.new(0,1.5,0)+offset
            if workspace:Raycast(from,to-from,params) then return false end
        end
        return true
    end
    local function nearest(c,rr)
        local best,bestDist=nil,S.presentRadius
        local now=os.clock()
        for _,obj in ipairs(folder:GetChildren()) do
            if (S.presentIgnored[obj] or 0)<=now and landed(obj) then
                local pos=obj:GetPivot().Position
                local dist=(pos-rr.Position).Magnitude
                if dist<bestDist and clear(c,rr,pos) then
                    best,bestDist=obj,dist
                end
            end
        end
        return best,bestDist
    end
    local c,h,rr=characterParts()
    if not c then return false end
    local target,dist=nearest(c,rr)
    if not target then return false end
    S.presentBusy=true
    local oldWork=S.dredgeCurrentWork
    local oldNext=S.dredgeNextWork
    local removed=0
    local ok,err=pcall(function()
        local sessionStart=os.clock()
        while target and active() and os.clock()-sessionStart<45 do
            c,h,rr=characterParts()
            if not c then break end
            local originalCharacter=c
            local started,lastProgress,best=os.clock(),os.clock(),math.huge
            local nextMove=0
            local nearSince=nil
            S.dredgeCurrentWork="Collecting Present Rain boxes"
            S.dredgeNextWork="Resume Dredge quest"
            dredgeText(string.format("Present Rain | walking %.0f studs",dist))
            S.diagEvent("PRESENT_WALK",string.format("%.1f studs",dist))
            while target.Parent==folder and active() do
                c,h,rr=characterParts()
                if c~=originalCharacter or not rr then break end
                local pos=target:GetPivot().Position
                local distance=(rr.Position-pos).Magnitude
                if not clear(c,rr,pos) then
                    S.presentIgnored[target]=os.clock()+5
                    break
                end
                local now=os.clock()
                if distance<best-.35 then
                    best=distance;lastProgress=now
                end
                if distance<=4 then
                    nearSince=nearSince or now
                    if now-nearSince>=2.5 then
                        S.presentIgnored[target]=now+10
                        break
                    end
                else
                    nearSince=nil
                end
                if now-started>20 or now-lastProgress>5 then
                    S.presentIgnored[target]=now+10
                    break
                end
                if now>=nextMove then
                    h:MoveTo(pos)
                    nextMove=now+.3
                end
                task.wait(.1)
            end
            if not target.Parent then
                removed+=1
                S.diagEvent("PRESENT_REMOVED","Present disappeared during approach")
            elseif target.Parent==folder and active() then
                S.presentIgnored[target]=os.clock()+10
            end
            if not active() then break end
            c,h,rr=characterParts()
            if not c then break end
            target,dist=nearest(c,rr)
        end
    end)
    -- Cancel only our movement, never a newer worker's movement.
    local _,currentHum,currentRoot=characterParts()
    if currentHum and currentRoot and (S.token==id or not S.running) then
        currentHum:MoveTo(currentRoot.Position)
    end
    S.presentBusy=false
    S.presentNextScan=os.clock()+.25
    if S.token==id then
        S.dredgeCurrentWork=oldWork
        S.dredgeNextWork=oldNext
        if valid(id) and S.dredge then
            dredgeText("Present Rain | resuming Dredge")
        end
    end
    if not ok then S.diagEvent("PRESENT_ERROR",tostring(err)) end
    return true
end

-- TURBO / DOUBLE SHAKE CLASSIC FARM: the older, reliable core.
-- Deliberately no adaptive Pan delays, per-call position corrections,
-- early movement, automatic tuning, or nested recovery state machine.
      function farming(id,r,target)
    while valid(id) do
        -- The independent Treasure dispatcher can claim the worker
        -- BETWEEN completed pan cycles. Do not start another pan while
        -- Treasure owns movement / pan equipment.
        if S.treasureBusy or S.treasureDispatchBusy then
            if not pause(.15,id) then return end
            continue
        end
        if S.presentCycle and S.presentCycle(id) then
            if not valid(id) then return end
            continue
        end
        if S.dredge and not dredgeCycle(id) then
            if not valid(id) then return end
            if not pause(.3,id) then return end
            continue
        end
        -- An individual Dredge Collect task may have completed during
        -- the last pan. Handoff BEFORE starting the next dig/pan cycle.
        if S.dredge and S.treasureDredgeQuestReady
            and S.treasureCanStart and S.treasureCanStart() then
            return "TREASURE_REQUESTED"
        end
        -- Check again after Dredge travel; presents may have landed en route.
        if S.presentCycle and S.presentCycle(id) then
            if not valid(id) then return end
            continue
        end
        target=S.capacity() or target
        S.treasurePanCycleActive=true
        local cycleStart=os.clock()
        local timing={
            digMove=0,collectTotal=0,collectMax=0,collectCount=0,
            collectReplicationWait=0,waterMove=0,
            panTotal=0,panAttempts=0,panRetryWait=0,
            shakeWait=0,deliberateWait=0
        }
        S.diagEvent("CYCLE_START","fill="..tostring(fill(r))..
            " target="..tostring(target).." zone="..tostring(S.dredgeAt or S.activeZone))
        show("Digging")
        S.traceBegin("MOVE_TO_DIG","")
        local digMoveStart=os.clock()
        local moved=farmMove(S.dig,id)
        timing.digMove=os.clock()-digMoveStart
        S.traceEnd("MOVE_TO_DIG","success="..tostring(moved))
        if not moved then return "Dig teleport failed" end
        if S.treasureStandalone and not S.running then
            -- Server-side Collect can reject immediately after a teleport.
            -- Require a stable DIG position before the FIRST dig request.
            if not stableAt(S.dig,id,6,.3,3) then
                return "Dig position unstable: teleport was not accepted by the server"
            end
            if S.treasureStatus then
                S.treasureStatus.Text="Farming maps | DIG position confirmed; filling pan"
            end
        end

        S.traceBegin("COLLECT_TO_CAPACITY",tostring(fill(r)).." / "..tostring(target))
        local lastProgress=os.clock()
        S.diagDigProgressAt=lastProgress
        S.diagDigCalls=0
        for _=1,CFG.maxDig do
            if not valid(id) then return end
            local before=fill(r)
            if before==nil then return "Fill unavailable" end
            if before>=target-.01 then break end
            if S.treasureStandalone and not S.running then
                if not requirePanEquipped(r,id) then
                    return "Treasure farm: pan not equipped for Collect"
                end
                if not ensureFarmPosition(S.dig,id,"TREASURE_COLLECT") then
                    return "Treasure farm: could not hold DIG position"
                end
                if S.treasureStatus then
                    S.treasureStatus.Text=string.format(
                        "Farming maps | DIG Collect | fill %.1f / %.1f",
                        before,target)
                end
            end
            local sent=os.clock()
            S.diagCollectPendingAt=sent
            local ok,response,err=invoke(r.dig,id,1)
            S.diagCollectPendingAt=nil
            local collectElapsed=os.clock()-sent
            timing.collectCount+=1
            timing.collectTotal+=collectElapsed
            timing.collectMax=math.max(timing.collectMax,collectElapsed)
            S.diagDigCalls+=1
            S.diagLastCollectMs=math.floor(collectElapsed*1000+.5)
            S.diagLastCollectResult=ok and tostring(response) or tostring(err)
            if not ok then
                if tostring(err):find("Prior Collect request settled",1,true) then
                    S.diagEvent("COLLECT_RECOVERY_RECHECK", "Prior result settled; checking Fill")
                    -- Re-evaluate Fill before sending any new Collect.
                    lastProgress=os.clock()
                    S.diagDigProgressAt=lastProgress
                    continue
                end
                return "Collect failed: "..tostring(err)
            end
            -- Collect is a RemoteFunction: its response is our pacing gate.
            -- Do not add a second fixed delay after the server has replied.
            local after=fill(r)
            if S.treasureStandalone and not S.running and (not after or after<=before+.001) then
                -- One extra replication window after a Collect response.
                -- Don't change the normal Auto Farm turbo pacing.
                local replicationStart=os.clock()
                local untilAt=replicationStart+.65
                while valid(id) and os.clock()<untilAt do
                    task.wait(.05)
                    after=fill(r)
                    if after and after>before+.001 then break end
                end
                local replicationElapsed=os.clock()-replicationStart
                timing.collectReplicationWait+=replicationElapsed
                timing.deliberateWait+=replicationElapsed
                if not after or after<=before+.001 then
                    return "Treasure farm: Collect did not increase pan Fill ("
                        ..tostring(before).." -> "..tostring(after)
                        .."); check DIG deposit and shovel"
                end
            end
            if after and after>before+.001 then
                lastProgress=os.clock()
                S.diagDigProgressAt=lastProgress
            elseif os.clock()-lastProgress>3 then
                -- The player can be rubber-banded to water after a recent
                -- teleport. Fix position only on a real stall, never per dig.
                local avatar=root()
                local drift=avatar and S.dig and
                    (avatar.Position-S.dig.Position).Magnitude or math.huge
                if drift>7 then
                    S.diagEvent("DIG_DRIFT_REPAIR",string.format("%.1f studs",drift))
                    if not farmMove(S.dig,id) then return "Dig position correction failed" end
                    lastProgress=os.clock()
                    S.diagDigProgressAt=lastProgress
                else
                    return "Digging stalled (3s without Fill progress)"
                end
            end
        end
        S.traceEnd("COLLECT_TO_CAPACITY","fill="..tostring(fill(r))..
            " / "..tostring(target).." calls="..tostring(S.diagDigCalls))
        if (fill(r) or 0)<target-.01 then return "Pan not full" end
        local digTime=os.clock()-cycleStart

        show("Panning")
        local waterStart=os.clock()
        S.traceBegin("MOVE_TO_WATER","")
        moved=farmMove(S.water,id)
        timing.waterMove=os.clock()-waterStart
        S.traceEnd("MOVE_TO_WATER","success="..tostring(moved))
        if not moved then return "Water teleport failed" end
        if S.treasureStandalone and not S.running then
            if not stableAt(S.water,id,6,.3,3) then
                return "Water position unstable: teleport was not accepted by the server"
            end
            if S.treasureStatus then
                S.treasureStatus.Text="Farming maps | PANNING full pan"
            end
        end
        if S.dredge and S.water then
            local avatar=root()
            local remaining=avatar and
                (avatar.Position-S.water.Position).Magnitude or math.huge
            S.diagEvent("PAN_WATER_POSITION",string.format(
                "zone=%s distance=%.2f",
                tostring(S.dredgeAt),remaining))
        end
        -- farmMove already confirms arrival; no extra zone-entry sleep.
        local waterTime=os.clock()-waterStart
        S.rewards=0;S.lastReward=0;S.completed=false;S.waiting=true;S.seen={}
        local panStart=os.clock()
        S.traceBegin("PAN_INVOKE","fill="..tostring(fill(r)))
        local accepted=false
        local panAttempts=0
        for _=1,15 do
            if not valid(id) then return end
            if not requirePanEquipped(r,id) then return "Pan not equipped" end
            -- Immediately try Pan after arriving at water.
            -- Position checks are reserved for rejected Dredge calls.
            panAttempts+=1
            local panCallStart=os.clock()
            local ok,response,err=invoke(r.pan,id)
            timing.panTotal+=os.clock()-panCallStart
            timing.panAttempts=panAttempts
            if not ok then return "Pan call failed: "..tostring(err) end
            if response==true then accepted=true;break end
            -- Dredge and independent Treasure farming can repair pan-water
            -- drift after explicit server rejection. Regular Farm unchanged.
            if S.dredge or (S.treasureStandalone and not S.running) then
                local avatar=root()
                local drift=avatar and S.water and
                    (avatar.Position-S.water.Position).Magnitude or math.huge
                if drift>2.5 then
                    S.diagEvent("PAN_REJECT_DRIFT",string.format(
                        "attempt=%d distWater=%.1f",panAttempts,drift))
                    if not farmMove(S.water,id) then return "Water recovery failed" end
                end
            end
            local retryWaitStart=os.clock()
            if not pause(S.timing("panRetry"),id) then return end
            local retryWait=os.clock()-retryWaitStart
            timing.panRetryWait+=retryWait
            timing.deliberateWait+=retryWait
        end
        if not accepted then return "Pan rejected" end
        S.traceEnd("PAN_INVOKE",string.format(
            "accepted after %d attempt(s), %.3fs",panAttempts,os.clock()-panStart))
        local panTime=os.clock()-panStart

        show("Shaking")
        S.traceBegin("SHAKE_LOOP","doubleShake="..tostring(S.doubleShake))
        local shakeStart=os.clock()
        local function finished()
            return S.completed or
                (S.rewards>0 and os.clock()-S.lastReward>=CFG.rewardGap)
        end
        local done=false
        for _=1,CFG.maxShake do
            if not valid(id) then return end
            if finished() then done=true;break end
            if not requirePanEquipped(r,id) then return "Pan unequipped during shake" end
            if not pcall(function() r.shake:FireServer() end) then return "Shake failed" end
            if S.doubleShake then
                local gapStart=os.clock()
                if not pause(S.timing("shakeGap"),id,finished) then return end
                local gapWait=os.clock()-gapStart
                timing.shakeWait+=gapWait
                timing.deliberateWait+=gapWait
                if not finished() then
                    if not pcall(function() r.shake:FireServer() end) then
                        return "Shake failed"
                    end
                end
            end
            local shakeWaitStart=os.clock()
            if not pause(S.timing("shake"),id,finished) then return end
            local shakeWait=os.clock()-shakeWaitStart
            timing.shakeWait+=shakeWait
            timing.deliberateWait+=shakeWait
        end
        if not done then
            local deadline=os.clock()+1.5
            while valid(id) and os.clock()<deadline do
                if finished() then done=true;break end
                task.wait(.02)
            end
        end
        if not done then return "No completion detected" end
        S.traceEnd("SHAKE_LOOP","completed="..tostring(S.completed)..
            " locallyObservedRewards="..tostring(S.rewards))
        S.waiting=false
        if S.dredge then
            S.dredgeFailureCount=0
            S.dredgeFailureZone=S.dredgeAt
        end
        S.cycles+=1
        S.simpleFailures=0
        local total=os.clock()-cycleStart
        S.totalCycleTime+=total
        local recent=S.recentTimes
        recent[#recent+1]=total
        if #recent>10 then table.remove(recent,1) end
        local shakeElapsed=os.clock()-shakeStart
        local collectAvg=timing.collectCount>0 and
            timing.collectTotal/timing.collectCount or 0
        local timingReport=string.format(
            "cycle=%d total=%.3fs digMove=%.3fs collect=%d calls avg=%.0fms max=%.0fms sum=%.3fs collectReplicationWait=%.3fs waterMove=%.3fs pan=%d attempts rpc=%.3fs retryWait=%.3fs shake=%.3fs shakeWait=%.3fs deliberateWait=%.3fs",
            S.cycles,total,timing.digMove,timing.collectCount,
            collectAvg*1000,timing.collectMax*1000,timing.collectTotal,
            timing.collectReplicationWait,timing.waterMove,timing.panAttempts,
            timing.panTotal,timing.panRetryWait,shakeElapsed,
            timing.shakeWait,timing.deliberateWait)
        -- diagEvent is intentionally disabled in core, so emit this directly.
        print("[GALAXIS FARM TIMING v3] "..timingReport)
        -- Treasure-only mode runs a SINGLE complete pan, then hands control
        -- back to the independent map-hunt loop to inspect newly earned maps.
        if S.treasureStandalone and not S.running then
            return "TREASURE_FARM_CYCLE_DONE"
        end
        autoSell(id,S.cycles)
        S.treasurePanCycleActive=false
        -- Read task progress after a completed pan, before beginning any
        -- other objective. This lets task 1 hand off without waiting for
        -- the Dredge Master turn-in at the end of the whole quest.
        if S.dredge and S.trackDredgeTaskCompletion then
            S.trackDredgeTaskCompletion(getQuest() or S.dredgeServerProgress)
        end
        -- Nearby presents take priority at the completed-pan boundary.
        if S.presentCycle then S.presentCycle(id) end
        if not valid(id) then return end
        -- Run treasure routing only after the full pan cycle has completed.
        if S.treasureCycle then
            local ok,err=pcall(S.treasureCycle,id,r)
            if not ok then S.diagEvent("TREASURE_HOOK_ERROR",tostring(err)) end
        end
        -- Treasure restores the previous farming/Dredge state itself.
    end
end
