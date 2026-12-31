-- MinimapButton.lua
-- A button on the minimap's edge (written from scratch, no library; the same
-- shape as SquizzTalents' one):
--   left-click   open or close the window
--   right-click  scan all
--   drag         move it round the minimap (angle saved account-wide)
--   tooltip      the datatext's: your endeavour and your favourites
-- /sqhood minimap shows or hides it. Settings: SquizzHoodDB.minimap =
-- { hide = true|nil, angle = degrees }.

local _, ns = ...
local Hood = ns.Hood
if not (Hood and Hood.Available and Hood.Available()) then return end

local RADIUS = 80
local button

local function Settings()
    local db = Hood.DB()
    if not db then return {} end
    db.minimap = db.minimap or {}
    return db.minimap
end

local function Place(angle)
    local r = math.rad(angle)
    button:ClearAllPoints()
    button:SetPoint("CENTER", Minimap, "CENTER", math.cos(r) * RADIUS, math.sin(r) * RADIUS)
end

local function ShowTooltip(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    if Hood.DataTooltip then
        Hood.DataTooltip(self, GameTooltip)
    else
        GameTooltip:AddLine("SquizzHood", 1, 1, 1)
        GameTooltip:AddLine("Click: open the window.  Right-click: scan all.", 0.5, 0.5, 0.5)
    end
    GameTooltip:AddLine("Drag: move this button.  /sqhood minimap hides it.", 0.5, 0.5, 0.5)
    GameTooltip:Show()
end

local function Create()
    button = CreateFrame("Button", "SquizzHoodMinimapButton", Minimap)
    button:SetSize(31, 31)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(8)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:RegisterForDrag("LeftButton")
    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    local bg = button:CreateTexture(nil, "BACKGROUND")
    bg:SetSize(24, 24)
    bg:SetPoint("CENTER")
    bg:SetColorTexture(0, 0, 0, 0.6)

    local icon = button:CreateTexture(nil, "ARTWORK")
    icon:SetSize(22, 22)
    icon:SetPoint("CENTER")
    icon:SetTexture("Interface\\AddOns\\SquizzHood\\Media\\Icon.tga")

    local border = button:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

    local mask = button:CreateMaskTexture()
    mask:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask")
    mask:SetSize(22, 22)
    mask:SetPoint("CENTER", icon)
    icon:AddMaskTexture(mask)
    bg:AddMaskTexture(mask)

    button:SetScript("OnDragStart", function(self)
        GameTooltip:Hide()
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            local angle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
            Settings().angle = angle
            Place(angle)
        end)
    end)
    button:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)

    button:SetScript("OnClick", function(_, which)
        if which == "RightButton" then
            if Hood.Busy() then
                print("|cff33cc99SquizzHood:|r a scan is already running.")
            else
                Hood.Scan("all", false)
            end
        else
            Hood.ToggleWindow()
        end
    end)
    button:SetScript("OnEnter", ShowTooltip)
    button:SetScript("OnLeave", function() GameTooltip:Hide() end)

    Place(Settings().angle or 220)
end

function Hood.SetMinimapButtonShown(on)
    Settings().hide = (not on) and true or nil
    if on and not button then Create() end
    if button then button:SetShown(on) end
end

function Hood.MinimapButtonShown()
    return not Settings().hide
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function()
    if not Settings().hide then Create() end
end)
