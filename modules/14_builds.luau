-- Dredge Lite: verified loadout request signatures (2026-12-30).
-- Manual integration test only. Quest dispatch will use this after profiles
-- and server acknowledgement behavior have been verified.
local remotes=RS:WaitForChild("Remotes")
local inventory=remotes:WaitForChild("Inventory")
local museum=remotes:WaitForChild("Museum")
S.buildBusy=false

function S.applyDredgeBuild(profile)
    if type(profile)~="table" then return false,"Expected a build table" end
    if not S.alive then return false,"Hub is closed" end
    if S.buildBusy then return false,"Build switch already in progress" end
    if S.running or S.waiting or S.treasureBusy or S.deliveryStandalone then
        return false,"Stop farming and other automation before testing a build"
    end
    -- Validate every supplied field before sending any request.
    if profile.equipment~=nil and (type(profile.equipment)~="string" or profile.equipment=="") then
        return false,"Equipment must be an existing loadout name"
    end
    if profile.museum~=nil and (type(profile.museum)~="number" or profile.museum<1 or profile.museum%1~=0) then
        return false,"Museum must be a positive numeric preset ID"
    end
    if profile.pan~=nil and (type(profile.pan)~="string" or not profile.pan:match("^%d+$")) then
        return false,"Pan must be a string item ID"
    end
    if profile.shovel~=nil and (type(profile.shovel)~="string" or profile.shovel=="") then
        return false,"Shovel must be an existing shovel name"
    end
    local steps={
        {key="equipment",remote=inventory:FindFirstChild("EquipLoadout"),method="InvokeServer"},
        {key="museum",remote=museum:FindFirstChild("LoadMuseum"),method="FireServer"},
        {key="pan",remote=inventory:FindFirstChild("EquipPan"),method="InvokeServer"},
        {key="shovel",remote=inventory:FindFirstChild("EquipShovel"),method="InvokeServer"}
    }
    for _,step in ipairs(steps) do
        if profile[step.key]~=nil then
            local class=step.method=="FireServer" and "RemoteEvent" or "RemoteFunction"
            if not step.remote or not step.remote:IsA(class) then
                return false,"Missing verified remote for "..step.key
            end
        end
    end
    S.buildBusy=true
    local report={}
    local ok,reason=pcall(function()
        for _,step in ipairs(steps) do
            local value=profile[step.key]
            if value~=nil then
                if not S.alive or S.running then error("Automation started during build switch") end
                local started=os.clock()
                if step.method=="FireServer" then
                    step.remote:FireServer(value)
                    report[#report+1]=step.key.." = "..tostring(value).." | request sent (not confirmed)"
                else
                    local result=table.pack(step.remote:InvokeServer(value))
                    local parts={}
                    for i=1,math.min(result.n,5) do
                        parts[#parts+1]=tostring(result[i])
                    end
                    report[#report+1]=step.key.." = "..tostring(value).." | returned: "..table.concat(parts,", ")
                    if result.n>0 and result[1]==false then error("Server explicitly rejected "..step.key) end
                end
                report[#report+1]=string.format("  %.3fs",os.clock()-started)
                -- Let normal replicated equipment changes settle between requests.
                task.wait(.25)
            end
        end
        task.wait(.5)
        local st=P:FindFirstChild("Stats")
        if st then
            for _,key in ipairs({"Luck","Capacity","SizeBoost","ModBoost","DigAmount","DigSpeed","ShakeAmount","ShakeSpeed"}) do
                report[#report+1]=key.." = "..tostring(st:GetAttribute(key))
            end
        end
    end)
    S.buildBusy=false
    -- Planning must never retain an uncapped luck estimate from another build.
    S.dredgeUncappedLuck=nil
    S.dredgeCapLockedZone=nil
    S.dredgeCapLockedKey=nil
    S.dredgeCurrent=nil
    S.dredgeGroup=nil
    if not ok then report[#report+1]="Stopped: "..tostring(reason) end
    local output=table.concat(report,"\n")
    print("[GALAXIS BUILD]\n"..output)
    return ok,output
end
E.GalaxisApplyBuild=function(profile)
    return S.applyDredgeBuild(profile)
end
