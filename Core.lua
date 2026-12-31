-- Core.lua
-- SquizzHood's groundwork, loaded before everything else: the client check,
-- the "can I act right now?" gate, saved variables, and the datatext bridge.
--
-- SquizzHood began inside Squizzumables (Housing/, December 2026) and was
-- split out before it ever shipped there. The engine files still reach a few
-- things through ns.BH and ns.DataTexts, the names they had in Squizzumables;
-- this file provides small stand-ins for them.

local addonName, ns = ...

ns.BH = ns.BH or {}
local BH = ns.BH

-- ============================================================================
-- Client
-- ============================================================================
-- Housing is retail only today, so the TOC lists retail only. Should housing
-- reach WoW Forever (interface 16000-19999): add its interface number to the
-- TOC, check the housing APIs in the Forever UI source, and set
-- FOREVER_HAS_HOUSING to true. Neighbourhoods.lua's Available() refuses
-- Forever until then, even if stub APIs exist there.

local interface = select(4, GetBuildInfo()) or 0
BH.IS_FOREVER = interface >= 16000 and interface < 20000
ns.FOREVER_HAS_HOUSING = false

-- ============================================================================
-- Gate: combat and addon restrictions
-- ============================================================================
-- 12.1 has more than combat: Enum.AddOnRestrictionType also covers encounters,
-- Mythic+ keys, PvP matches and maps. Scans and visits wait while any of these
-- is in force. (Chat governs addon messages, which nothing here uses.)

local Gate = {}
BH.Gate = Gate

local RESTRICTIONS = { "Encounter", "ChallengeMode", "PvPMatch", "Map" }
local RA = C_RestrictedActions
local hasRestrictions = RA and RA.IsAddOnRestrictionActive and Enum and Enum.AddOnRestrictionType and true or false

function Gate.Restriction()
    if not hasRestrictions then return nil end
    local types = Enum.AddOnRestrictionType
    for _, name in ipairs(RESTRICTIONS) do
        local t = types[name]
        if t ~= nil and RA.IsAddOnRestrictionActive(t) then return name end
    end
end

function Gate.Blocked()
    if InCombatLockdown() then return "Combat" end
    return Gate.Restriction()
end

-- ============================================================================
-- Saved variables: SquizzHoodDB
-- ============================================================================
-- The whole table is what Neighbourhoods.lua's DB() returns (people, hoods,
-- endeavours, plus what Decor and Extras keep). It is nil until ADDON_LOADED,
-- and DB() answers nil until then, so nothing is written into a table the
-- saved copy would replace.
--
-- One-time move from Squizzumables: while housing lived there it saved into
-- SquizzumablesDB.hood. Squizzumables is an OptionalDep, so when it is
-- installed its saved variables are loaded before ours and can be read here.

local function Import(db)
    if db.importedFromSquizzumables then return end
    db.importedFromSquizzumables = true
    local old = type(_G.SquizzumablesDB) == "table" and _G.SquizzumablesDB.hood
    if type(old) ~= "table" then return end
    -- Only into an empty table: a SquizzHood that has already scanned keeps
    -- its own data.
    if next(db.people or {}) or next(db.hoods or {}) then return end
    for k, v in pairs(old) do
        if db[k] == nil then db[k] = v end
    end
    _G.SquizzumablesDB.hood = nil   -- moved, not copied: Squizzumables no longer reads it
    ns.importedNote = true
end

local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", function(self, event, name)
    if event == "ADDON_LOADED" and name == addonName then
        if type(SquizzHoodDB) ~= "table" then SquizzHoodDB = {} end
        Import(SquizzHoodDB)
    elseif event == "PLAYER_LOGIN" then
        self:UnregisterAllEvents()
        if ns.importedNote then
            print("|cff33cc99SquizzHood:|r your neighbourhood data from Squizzumables has been moved over.")
        end
    end
end)

-- ============================================================================
-- Datatexts
-- ============================================================================
-- NeighbourhoodsExtras.lua registers one datatext through ns.DataTexts with
-- Squizzumables' shape: Register(key, {label, events, text, onEnter, onClick}),
-- Refresh(key) and Format(label, value). Two places can show it:
--   * Squizzumables' own datatext bar, through its public
--     SquizzumablesDataTexts table. Registered at once: Squizzumables loads
--     first and reads its slots at PLAYER_LOGIN.
--   * LibDataBroker-1.1, which Titan Panel, ChocolateBar, Bazooka, ElvUI and
--     others display. We do not ship the library: when another addon carries
--     it, it is there by PLAYER_LOGIN and we add a feed to it. (Since the
--     minimap button we ship it too, in Libs/.)

local DT = {}
ns.DataTexts = DT
local defs = {}
local feeds = {}

local function Plain(s)
    return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

function DT.Format(label, value)
    local sq = _G.SquizzumablesDataTexts
    if sq and sq.Format then return sq.Format(label, value) end
    return label .. ": |cffffd100" .. tostring(value) .. "|r"
end

function DT.Register(key, def)
    defs[key] = def
    local sq = _G.SquizzumablesDataTexts
    if sq and sq.Register then sq.Register(key, def) end
end

local function UpdateFeed(key)
    local obj, def = feeds[key], defs[key]
    if not (obj and def and def.text) then return end
    -- A broker shows its own label, so only the value goes in the text.
    local text = Plain(def.text())
    obj.text = text:match("^[^:]+:%s*(.*)$") or text
end

function DT.Refresh(key)
    local sq = _G.SquizzumablesDataTexts
    if sq and sq.Refresh then sq.Refresh(key) end
    UpdateFeed(key)
end

local broker = CreateFrame("Frame")
broker:RegisterEvent("PLAYER_LOGIN")
broker:SetScript("OnEvent", function(self, event)
    if event ~= "PLAYER_LOGIN" then
        for key in pairs(feeds) do UpdateFeed(key) end
        return
    end
    local LDB = LibStub and LibStub("LibDataBroker-1.1", true)
    if not LDB then return end
    for key, def in pairs(defs) do
        local obj = LDB:NewDataObject("SquizzHood: " .. key, {
            type = "data source",
            label = def.label or key,
            text = "-",
            icon = "Interface\\AddOns\\SquizzHood\\Media\\Icon.tga",
            OnClick = function(frame, button) if def.onClick then def.onClick(frame, button) end end,
            OnTooltipShow = function(tt) if def.onEnter then def.onEnter(nil, tt) end end,
        })
        if obj then
            feeds[key] = obj
            for _, e in ipairs(def.events or {}) do pcall(self.RegisterEvent, self, e) end
            UpdateFeed(key)
        end
    end
end)

-- ============================================================================
-- Addon compartment (the minimap's addon list)
-- ============================================================================

_G.SquizzHood_OnAddonCompartmentClick = function()
    local Hood = ns.Hood
    if Hood and Hood.ToggleWindow then Hood.ToggleWindow() end
end

_G.SquizzHood_OnAddonCompartmentEnter = function(_, button)
    GameTooltip:SetOwner(button or UIParent, "ANCHOR_LEFT")
    GameTooltip:SetText("SquizzHood")
    GameTooltip:AddLine("Click to open neighbourhood endeavours.", 1, 1, 1)
    GameTooltip:Show()
end

_G.SquizzHood_OnAddonCompartmentLeave = function()
    GameTooltip:Hide()
end
