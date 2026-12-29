-- Dredge Lite: verified loadout request signatures (2026-12-30).
-- Manual integration test only. Quest dispatch will use this after profiles
-- and server acknowledgement behavior have been verified.
local remotes=RS:WaitForChild("Remotes")
local inventory=remotes:WaitForChild("Inventory")
local museum=remotes:WaitForChild("Museum")
S.buildBusy=false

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
    print("[GALAXIS BUILD]\n"..output)
    return ok,output
end
S.applyDredgeBuild=function(profile) return applyBuild(profile,nil) end
E.GalaxisApplyBuild=S.applyDredgeBuild

-- User-defined profiles. Starcrusher is the only toughness-10 shovel in
-- the Dec 26 dump; override if a renamed/new Gingerbread shovel is confirmed.
local itemBuild={equipment="Item Farming",museum=4,pan="266",shovel=E.GalaxisItemFarmingShovel or "Starcrusher"}
local highBuild={equipment="Dredge",museum=3,pan="510",shovel="Pharaoh's Shovel"}
local lowMinerals={}
for name in string.gmatch("Amethyst|Blue Ice|Copper|Gold|Obsidian|Pearl|Platinum|Pyrite|Seashell|Silver|Coral|Electrum|Glowberry|Malachite|Neodymium|Nickel|Rock Candy|Sapphire|Smoky Quartz|Tinsel Quartz|Titanium|Topaz|Zircon|Amber|Azuralite|Candy Cane|Diopside|Glacial Quartz|Gloomberry|Jade|Lapis Lazuli|Meteoric Iron|Natron Salt|Onyx|Peridot|Pyrelith|Ruby|Sandsteel|Silver Clamshell","[^|]+") do
    lowMinerals[name]=true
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
    local limit=itemBuild.shovel=="Candy Cane Shovel" and 9 or 10
    local low=zoneToughness[baseDrop(zone)]~=nil and zoneToughness[baseDrop(zone)]<=limit and #group>0
    for _,q in ipairs(group) do if not lowMinerals[q.m] then low=false end end
    return low and "Item Farming" or "Dredge",low and itemBuild or highBuild
end
function S.ensureDredgeBuild(group,zone,id)
    if E.GalaxisAutoBuilds==false then return true,false end
    local key,profile=S.chooseDredgeBuild(group,zone)
    if S.buildAppliedKey==key then return true,false end
    dredgeText("Switching build: "..key)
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
    S.buildRevision=(S.buildRevision or 0)+1
    S.dredgeAppliedCap="NONE"
    S.dredgeUncappedLuck=nil
    S.dredgeLuckReadyAt=os.clock()+1
    S.dredgeBuildReplan=true
    S.diagEvent("BUILD_SWITCH",key.." for "..zone)
    return true,true
end
