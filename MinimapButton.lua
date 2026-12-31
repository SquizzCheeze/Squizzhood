-- MinimapButton.lua
-- The minimap button, on LibDBIcon-1.0 (Libs/), the standard library minimap
-- button bags (Leatrix Plus, MinimapButtonButton and others) know how to
-- collect. A hand-made button showed in Leatrix's bag as a blank "custom
-- button" (user report 2026-12-31), so this is the library's.
--   left-click   open or close the window
--   right-click  scan all
--   drag         move it round the minimap (LibDBIcon saves the position)
--   tooltip      the datatext's: your endeavour and your favourites
-- /sqhood minimap shows or hides it. Settings: SquizzHoodDB.minimap, in
-- LibDBIcon's shape { hide = bool, minimapPos = degrees }.

local _, ns = ...
local Hood = ns.Hood
if not (Hood and Hood.Available and Hood.Available()) then return end

local LDB = LibStub("LibDataBroker-1.1", true)
local DBIcon = LibStub("LibDBIcon-1.0", true)
if not (LDB and DBIcon) then return end

local NAME = "SquizzHood"

local function Settings()
    local db = Hood.DB()
    if not db then return {} end
    local m = db.minimap or {}
    db.minimap = m
    -- The first, hand-made button saved its position as "angle".
    if m.angle and not m.minimapPos then m.minimapPos = m.angle end
    m.angle = nil
    return m
end

local launcher = LDB:NewDataObject(NAME, {
    type = "launcher",
    label = "SquizzHood",
    icon = "Interface\\AddOns\\SquizzHood\\Media\\Icon.tga",
    OnClick = function(_, button)
        if button == "RightButton" then
            if Hood.Busy() then
                print("|cff33cc99SquizzHood:|r a scan is already running.")
            else
                Hood.Scan("all", false)
            end
        else
            Hood.ToggleWindow()
        end
    end,
    OnTooltipShow = function(tt)
        if Hood.DataTooltip then
            Hood.DataTooltip(nil, tt)
        else
            tt:AddLine("SquizzHood", 1, 1, 1)
            tt:AddLine("Click: open the window.  Right-click: scan all.", 0.5, 0.5, 0.5)
        end
        tt:AddLine("/sqhood minimap hides this button.", 0.5, 0.5, 0.5)
    end,
})

function Hood.SetMinimapButtonShown(on)
    Settings().hide = not on
    if on then DBIcon:Show(NAME) else DBIcon:Hide(NAME) end
end

function Hood.MinimapButtonShown()
    return not Settings().hide
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function()
    if launcher then DBIcon:Register(NAME, launcher, Settings()) end
end)
