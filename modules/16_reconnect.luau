-- Reconnect handoff: one-shot state, not an ordinary auto-start preference.
local RESUME_FILE="GalaxisHub_DredgeReconnect.json"
local BOOT="https://raw.githubusercontent.com/lCoastal/testing/dredge-lite/beta.luau"
local fields={"dredgePurifying","dredgeRisk","antiAfk","turbo","doubleShake","sell",
    "fallbackEnabled","treasureEnabled","autoFlareCraftEnabled","presentEnabled"}
local function writeState(value)
    if type(writefile)~="function" then return false,"writefile unavailable" end
    local ok,result=pcall(function() return writefile(RESUME_FILE,HttpService:JSONEncode(value)) end)
    return ok and result~=false,ok and "Saved" or tostring(result)
end
local function readState()
    if type(readfile)~="function" then return nil end
    local ok,raw=pcall(readfile,RESUME_FILE)
    if not ok or type(raw)~="string" or #raw>16384 then return nil end
    local decoded,v=pcall(function() return HttpService:JSONDecode(raw) end)
    return decoded and type(v)=="table" and v or nil
end
local function setText(button,text,state)
    if button then
        button.Text=text
        if state~=nil then button.BackgroundColor3=state and Color3.fromRGB(49,83,62) or PANEL end
    end
end
local function refreshControls()
    setText(ringButton,"PURIFYING RING: "..(S.dredgePurifying and "YES" or "NO"),S.dredgePurifying)
    setText(riskButton,"RISKY ZONES: "..(S.dredgeRisk and "ON" or "OFF"),S.dredgeRisk)
    setText(S.antiAfkButton,"ANTI-AFK: "..(S.antiAfk and "ON" or "OFF"))
    setText(S.turboButton,"TURBO: "..(S.turbo and "ON" or "OFF"))
    setText(S.doubleShakeButton,"DOUBLE SHAKE: "..(S.doubleShake and "ON" or "OFF"))
    setText(sellB,"AUTO SELL: "..(S.sell and "ON" or "OFF"))
    setText(S.fallbackToggle,"FALLBACK: "..(S.fallbackEnabled and "ON" or "OFF"),S.fallbackEnabled)
    if S.fallbackInput then S.fallbackInput.Text=S.fallbackMineral end
    if S.fallbackStatus then S.fallbackStatus.Text=S.fallbackEnabled and ("Fallback target: "..S.fallbackMineral) or "Fallback disabled." end
    setText(S.autoFlareCraftButton,"AUTO CRAFT FIREFLY FLARES: "..(S.autoFlareCraftEnabled and "ON" or "OFF"),S.autoFlareCraftEnabled)
    setText(S.treasureToggle,"AUTO DIG MAPS: "..(S.treasureEnabled and "ON" or "OFF"),S.treasureEnabled)
    if S.treasureMinInput then S.treasureMinInput.Text=tostring(S.treasureMinMaps) end
end
function S.armDredgeReconnect()
    if not S.alive then return false,"Hub closed" end
    if S.treasureBusy or S.waiting or S.buildBusy then return false,"Wait for a safe pan boundary" end
    local state={pending=true,version=1,user=P.UserId,place=game.PlaceId,job=game.JobId,time=os.time(),
        token=HttpService:GenerateGUID(false),resumeDredge=(S.running and S.dredge)==true,
        fallbackMineral=S.fallbackMineral,treasureMinMaps=S.treasureMinMaps,
        autoBuilds=E.GalaxisAutoBuilds~=false,dynamicCaps=E.GalaxisDynamicCaps~=false}
    for _,k in ipairs(fields) do state[k]=S[k]==true end
    local saved,msg=writeState(state)
    if not saved then return false,msg end
    local queue=E.queue_on_teleport or queue_on_teleport
    if type(queue)~="function" and type(syn)=="table" then queue=syn.queue_on_teleport end
    local queued=false
    if type(queue)=="function" then
        local source=string.format([[
            local e=getgenv()
            e.GalaxisReconnectToken=%q
            if not game:IsLoaded() then game.Loaded:Wait() end
            repeat task.wait(.25) until game:GetService("Players").LocalPlayer
            loadstring(game:HttpGet(%q,true))()
        ]],state.token,BOOT)
        local ok,result=pcall(queue,source)
        queued=ok and result~=false
    end
    return true,queued and "Saved settings and queued loader" or "Saved settings; automatic loader unavailable"
end
E.GalaxisArmReconnect=S.armDredgeReconnect
E.GalaxisCancelReconnect=function()
    E.GalaxisReconnectToken=nil
    return writeState({pending=false})
end
local state=readState()
if state and state.pending==true and state.version==1 and state.user==P.UserId and state.place==game.PlaceId then
    local age=os.time()-(tonumber(state.time) or 0)
    local queued=type(state.token)=="string" and E.GalaxisReconnectToken==state.token
    local newJob=type(state.job)=="string" and state.job~="" and state.job~=game.JobId
    if age>=0 and age<=900 and (queued or newJob) then
        -- Consume before starting. Never repeat a stale auto-start after an error.
        local consumed=writeState({pending=false})
        E.GalaxisReconnectToken=nil
        if consumed then
            task.spawn(function()
                local deadline=os.clock()+60
                repeat
                    if not S.alive then return end
                    task.wait(.25)
                until (P:GetAttribute("DataLoaded")==true and P.Character and P:FindFirstChild("Stats")) or os.clock()>=deadline
                if not S.alive or P:GetAttribute("DataLoaded")~=true then
                    warn("[GALAXIS] Reconnect data not ready; start Dredge manually")
                    return
                end
                for _,k in ipairs(fields) do if type(state[k])=="boolean" then S[k]=state[k] end end
                if type(state.fallbackMineral)=="string" and #state.fallbackMineral<=100 then S.fallbackMineral=state.fallbackMineral end
                if type(state.treasureMinMaps)=="number" then S.treasureMinMaps=math.clamp(math.floor(state.treasureMinMaps),1,100) end
                E.GalaxisAutoBuilds=state.autoBuilds==true
                E.GalaxisDynamicCaps=state.dynamicCaps==true
                E.GalaxisTreasureMinMaps=S.treasureMinMaps
                refreshControls()
                if state.resumeDredge and not S.running then
                    S.dredgeWanted=true
                    S.dredgeResumeZone=nil -- old avatar position is invalid in a new job.
                    startWorker(true)
                    if not S.running then S.dredgeWanted=false end
                end
                print("[GALAXIS] Reconnect settings restored; Dredge reads live quest state.")
            end)
        end
    elseif age>900 then
        writeState({pending=false})
    end
end
