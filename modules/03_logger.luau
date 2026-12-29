-- Dredge Lite: reward tracking only. Full mineral logger stays in main.
-- Shared compatibility shims keep existing stop/sell/UI code intact.
L.running=false
L.pending={}
L.unsaved={}
L.writing=false
L.error=nil
L.seen=nil
S.eventLoggingEnabled=false
S.eventLogFile="Full tools only"
function S.refreshMineralLoggerControls()
    if S.mineralLoggerButton then S.mineralLoggerButton.Text="MINERAL LOG: FULL TOOLS ONLY" end
    if S.mineralFileLabel then S.mineralFileLabel.Text="Mineral logger not loaded" end
end
function S.setMineralLogging() return false,"Use the full tools version" end
function S.switchToNewMineralLog() return false,"Use the full tools version" end
function S.setEventLogging() return false,"Use the full tools version" end
function S.stopEventLogger() end
function finishBatch() end
function stopLogger() end
backpack=P:WaitForChild("BackpackTwo")
-- Preserve the existing reward detection independently of mineral logging.
bind(backpack.ChildAdded,function(item)
    if not S.running or not S.waiting then return end
    local id,cycle=S.token,S.cycles
    task.delay(.02,function()
        if not valid(id) or not S.waiting or S.cycles~=cycle or not item:IsA("Tool") then return end
        if item:GetAttribute("ItemType")=="Valuable" and not S.seen[item] then
            S.seen[item]=true
            S.rewards+=1
            S.lastReward=os.clock()
        end
    end)
end)
