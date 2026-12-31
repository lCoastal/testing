-- Dredge Lite: verified loadout request signatures (2026-12-30).
-- Manual integration test only. Quest dispatch will use this after profiles
-- and server acknowledgement behavior have been verified.
local remotes=RS:WaitForChild("Remotes")
local inventory=remotes:WaitForChild("Inventory")
local museum=remotes:WaitForChild("Museum")
S.buildBusy=false

-- The held/standard-backpack pan is the selected pan. BackpackTwo
-- contains owned items, so a matching item there is not proof of equip.
local function currentPanMatches(id)
    local current=panTool()
    if not current then
        local bag=P:FindFirstChildOfClass("Backpack")
        local candidate=S.panInBackpack()
        if candidate and bag and candidate.tool.Parent==bag then current=candidate end
    end
    local tool=current and current.tool
    if not tool then return false end
    local itemID=tool:GetAttribute("ItemID")
    if itemID~=nil then return tostring(itemID)==tostring(id) end
    -- Some replicated active tools omit ItemID; exact known names suffice.
    local names={["510"]="pharaohspan",["301"]="nebulapan",["266"]="gingerbreadpan"}
    local normalized=tool.Name:lower():gsub("[^%w]","")
    return names[tostring(id)]~=nil and normalized==names[tostring(id)]
end

local function applyBuild(profile,id)
    if type(profile)~="table" then return false,"Expected a build table" end
    if not S.alive then return false,"Hub is closed" end
    if S.buildBusy then return false,"Build switch already in progress" end
    local automatic=id~=nil
    if (automatic and (not valid(id) or not S.dredge)) or (not automatic and S.running) or S.waiting or S.treasureBusy or S.deliveryStandalone then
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
                if not S.alive or (automatic and not valid(id)) or (not automatic and S.running) then error("Worker state changed during build switch") end
                -- Re-equipping an already selected Pharaoh's Pan resets
                -- its Sun Blessing charge. Check immediately before the
                -- request, including after any museum/equipment changes.
                if step.key=="pan" and currentPanMatches(value) then
                    report[#report+1]="pan = "..tostring(value).." | already selected, skipped"
                    continue
                end
                local started=os.clock()
                if step.method=="FireServer" then
                    step.remote:FireServer(value)
                    report[#report+1]=step.key.." = "..tostring(value).." | request sent (not confirmed)"
                else
                    local result
                    if automatic then
                        local called,response,err=invoke(step.remote,id,value)
                        if not called then error(tostring(err)) end
                        result=table.pack(response)
                    else
                        result=table.pack(step.remote:InvokeServer(value))
                    end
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
    if not automatic then
        S.dredgeCurrent=nil
        S.dredgeGroup=nil
        S.buildAppliedKey=nil
    end
    if not ok then report[#report+1]="Stopped: "..tostring(reason) end
    local output=table.concat(report,"\n")
    if not automatic then print("[GALAXIS BUILD]\n"..output) end
    return ok,output
end
S.applyDredgeBuild=function(profile) return applyBuild(profile,nil) end
E.GalaxisApplyBuild=S.applyDredgeBuild

-- User-defined profiles. Candy Cane Shovel reaches toughness 10 with
-- the trinket saved to the Gingerbread Pan, as confirmed by the user.
local itemBuild={equipment="Item Farming",museum=4,pan="266",shovel="Candy Cane Shovel"}
local highBuild={equipment="Dredge",museum=3,pan="510",shovel="Pharaoh's Shovel"}
local nebulaBuild={equipment="Dredge",museum=3,pan="301",shovel="Starcrusher"}
local function fullSunBlessing()
    return (tonumber(P:GetAttribute("SunBlessing")) or 0)>=100
end
function S.itemFarmingLuckLimit()
    return fullSunBlessing() and 50000 or 25000
end
local zoneToughness={
    ["Timelocked Sanctuary"]=8,["Rubble Creek Deposits"]=2,["Rubble Creek Sands"]=1,
    ["Rubble Creek"]=1,["Rotwood Swamp"]=7,["Deeproot Spring"]=6,["Fungal Marsh"]=7,
    ["Abyssal Depth"]=7,["Meteor Falls"]=8,["Sunset Beach"]=3,["The Void"]=0,
    ["Tomb Vein I"]=10,["Starfall River"]=9,["Enchanted Ruins"]=6,["Volcanic Sands"]=4,
    ["Fortune River Delta"]=4,["Overgrown Grotto"]=6,["Haunted Creek"]=1,
    ["Frostbite River"]=5,["Mystic Floodplains"]=10,["Fortune River"]=3,
    ["Seashell Beach"]=999,["Tomb Vein III"]=10,["Frozen Peak"]=6,["Frostbite Waterfall"]=6,
    ["Lifespring Oasis"]=11,["Magma Furnace"]=5,["Azuralite Oasis"]=5,["North Pole"]=1,
    ["Sandstone Stream"]=10,["Tomb Vein II"]=10,["Infernal Heart"]=5,
    ["Crystal Cavern River"]=4,["Volcanic Springs"]=5,["Windswept Beach"]=4,["Astral Caverns"]=10
}
function S.chooseDredgeBuild(group,zone)
    local names={}
    for _,q in ipairs(group) do names[#names+1]=q.m end
    table.sort(names)
    local limit=S.itemFarmingLuckLimit()
    local signature=zone.."|"..table.concat(names,"|").."|"..tostring(limit)
    if S.buildChoiceSignature~=signature then
        local planned=S.dredgeTargetCap
        -- Re-evaluate the cap using the last measured Dredge luck when
        -- planning from Item Farming's much lower available luck.
        if S.buildAppliedKey=="Item Farming" and S.buildHighLuck and not (#group==1 and group[1].m=="Firefly Stone") then
            local reference=groupBest(group,{zone},S.buildHighLuck,1)
            if reference then planned=reference.cap end
        end
        local toughness=zoneToughness[baseDrop(zone)]
        local low=type(planned)=="number" and planned<=limit and toughness~=nil and toughness<=10
        S.buildChoiceSignature=signature
        S.buildChoiceKey=low and "Item Farming" or "Dredge"
        S.buildToughnessFailedSignature=nil
        S.nebulaFailedSignature=nil
    end
    local currentCap=S.dredgeTargetCap
    local required=zoneToughness[baseDrop(zone)]
    if not S.adaptiveTrial and S.buildChoiceKey=="Dredge" and S.buildToughnessFailedSignature~=signature and type(currentCap)=="number" and currentCap<=limit and required and required<=10 then
        S.buildChoiceKey="Item Farming"
    end
    return S.buildChoiceKey,S.buildChoiceKey=="Item Farming" and itemBuild or highBuild
end
function S.ensureDredgeBuild(group,zone,id)
    if E.GalaxisAutoBuilds==false then return true,false end
    local key,profile=S.chooseDredgeBuild(group,zone)
    local required=zoneToughness[baseDrop(zone)]
    local stats=P:FindFirstChild("Stats")
    local toughness=stats and tonumber(stats:GetAttribute("Toughness"))
    if key=="Item Farming" and S.buildAppliedKey==key and required and (not toughness or toughness<required) then
        key,profile="Dredge",highBuild
        S.buildChoiceKey=key
        S.buildToughnessFailedSignature=S.buildChoiceSignature
    end
    -- Use Nebula only at full charge and where toughness 10 is sufficient.
    -- Pharaoh is still required for toughness 11 or to rebuild the charge.
    if key=="Dredge" and fullSunBlessing() and required and required<=10
        and S.nebulaFailedSignature~=S.buildChoiceSignature then
        key,profile="Nebula",nebulaBuild
        if S.buildAppliedKey==key and (not toughness or toughness<required) then
            S.nebulaFailedSignature=S.buildChoiceSignature
            key,profile="Dredge",highBuild
        end
    end
    if S.buildAppliedKey==key then return true,false end
    dredgeText("Switching build: "..key)
    -- Nebula and Pharaoh share museum/equipment. Only switch the two tools.
    local previous=S.buildAppliedKey
    if (previous=="Dredge" or previous=="Nebula") and (key=="Dredge" or key=="Nebula") then
        profile={pan=profile.pan,shovel=profile.shovel}
    end
    local ok,report=applyBuild(profile,id)
    if not ok then
        S.diagEvent("BUILD_SWITCH_FAILED",tostring(report))
        stop()
        dredgeText("Build switch failed: "..key)
        return false,false
    end
    if not valid(id) then return false,false end
    local setting=remotes:FindFirstChild("Settings")
    local cap=setting and setting:FindFirstChild("ChangeSetting")
    if not cap or not pcall(function() cap:FireServer("MaximumLuck","None") end) then
        stop();dredgeText("Could not clear previous build luck cap")
        return false,false
    end
    S.buildAppliedKey=key
    S.adaptiveTrial=nil;S.adaptiveTrialSkipped=nil
    local stats=P:FindFirstChild("Stats")
    local toughness=stats and tonumber(stats:GetAttribute("Toughness"))
    if key=="Item Farming" and required and (not toughness or toughness<required) then
        S.buildChoiceKey="Dredge"
        S.buildToughnessFailedSignature=S.buildChoiceSignature
        S.diagEvent("BUILD_TOUGHNESS_FALLBACK","Item Farming has "..tostring(toughness).." versus required "..required)
    elseif key=="Nebula" and required and (not toughness or toughness<required) then
        S.nebulaFailedSignature=S.buildChoiceSignature
        S.diagEvent("BUILD_TOUGHNESS_FALLBACK","Nebula has "..tostring(toughness).." versus required "..required)
    elseif key=="Dredge" and required and (not toughness or toughness<required) then
        stop();dredgeText("Dredge build lacks deposit toughness")
        return false,false
    end
    S.buildRevision=(S.buildRevision or 0)+1
    S.dredgeAppliedCap="NONE"
    S.dredgeUncappedLuck=nil
    S.dredgeLuckReadyAt=os.clock()+1
    S.dredgeBuildReplan=true
    S.diagEvent("BUILD_SWITCH",key.." for "..zone)
    return true,true
end
