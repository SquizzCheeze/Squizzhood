-- ShoppingReps.lua
-- Reputation and renown a shopping list item needs, and who meets it.
-- Shopping.lua draws it.
--
-- Where a requirement comes from: the game's own tooltip lines, the ones it
-- types UsageRequirement ("Requires Silvermoon Court - Renown 9"):
--   * at the vendor's shop (C_TooltipInfo.GetMerchantItem), which also shows
--     the vendor's own gate; what a shop shows is kept for good, including
--     "no requirement";
--   * else the item's tooltip (C_TooltipInfo.GetItemByID), which shows only a
--     requirement on the item itself.
-- No data file: AllTheThings' reputation notes are sparse and mix standings,
-- renown levels and friendship ranks on one key.
--
-- A requirement is { factionID, name, scale, need, text }:
--   scale "renown"   need = renown level  (C_MajorFactions)
--         "standing" need = reaction 1..8 (Hated .. Exalted)
--         "rank"     need = friendship rank number
--         "text"     need unknown: only your own tooltip colour says if you meet it
-- Who meets it: you, live; a warband reputation (IsAccountWideReputation)
-- counts the same for everyone; otherwise each alt as of their last login
-- (SquizzHoodDB.chars[guid].rep[factionID] = { standing, renown, rank }).

local addonName, ns = ...
local Hood = ns.Hood
if not (Hood and Hood.Available and Hood.Available() and Hood.Decor) then return end

local Reps = {}
Hood.Reps = Reps

local function D()
    local db = Hood.DB()
    if not db then return nil end
    db.itemReqs = db.itemReqs or {}   -- [itemID] = requirement, or false: none
    db.chars = db.chars or {}
    return db
end

-- ============================================================================
-- Reading a requirement line
-- ============================================================================

local factionByName
local function FactionNames()
    if factionByName then return factionByName end
    factionByName = {}
    if not (C_Reputation and C_Reputation.GetFactionDataByID) then return factionByName end
    for id = 1, 4000 do
        local ok, data = pcall(C_Reputation.GetFactionDataByID, id)
        if ok and data and data.name and data.name ~= "" and not factionByName[data.name] then
            factionByName[data.name] = id
        end
    end
    return factionByName
end

local function IsRenown(id)
    return C_MajorFactions and C_MajorFactions.GetMajorFactionData and C_MajorFactions.GetMajorFactionData(id) ~= nil
end

local function IsFriendship(id)
    local f = C_GossipInfo and C_GossipInfo.GetFriendshipReputation and C_GossipInfo.GetFriendshipReputation(id)
    return f and f.friendshipFactionID and f.friendshipFactionID > 0
end

-- Standing labels, longest first so "Unfriendly" wins over "Friendly".
local standingLabels
local function StandingLabels()
    if standingLabels then return standingLabels end
    standingLabels = {}
    for i = 1, 8 do
        for _, key in ipairs({ "FACTION_STANDING_LABEL" .. i, "FACTION_STANDING_LABEL" .. i .. "_FEMALE" }) do
            local s = _G[key]
            if type(s) == "string" and s ~= "" then standingLabels[#standingLabels + 1] = { s, i } end
        end
    end
    table.sort(standingLabels, function(a, b) return #a[1] > #b[1] end)
    return standingLabels
end

local REQ_TYPE = Enum.TooltipDataLineType and Enum.TooltipDataLineType.UsageRequirement

local function IsRed(c)
    return c and c.r and c.r > 0.9 and (c.g or 1) < 0.3 and (c.b or 1) < 0.3
end

--- A requirement named in one line of text ("Requires The Nightfallen -
--- Exalted", "The Nightfallen - Exalted", "Silvermoon Court - Renown 9").
local function ParseReq(text)
    if type(text) ~= "string" or text == "" then return nil end
    local best, bestID
    for name, id in pairs(FactionNames()) do   -- the longest faction name the line contains
        if #name > 3 and text:find(name, 1, true) and (not best or #name > #best) then best, bestID = name, id end
    end
    if not bestID then return nil end
    local s, e = text:find(best, 1, true)
    local rest = text:sub(1, s - 1) .. text:sub(e + 1)
    local req = { factionID = bestID, name = best, text = text }
    local num = tonumber(rest:match("(%d+)"))
    if IsRenown(bestID) and num then req.scale, req.need = "renown", num
    elseif IsFriendship(bestID) then
        if num then req.scale, req.need = "rank", num else req.scale = "text" end
    else
        for _, lab in ipairs(StandingLabels()) do
            if rest:find(lab[1], 1, true) then req.scale, req.need = "standing", lab[2]; break end
        end
        req.scale = req.scale or "text"
    end
    return req
end

--- The reputation requirement in a tooltip's lines.
local function FromLines(lines)
    if not lines then return nil end
    for _, l in ipairs(lines) do
        local text = l.leftText
        if type(text) == "string" and text ~= "" and (not REQ_TYPE or l.type == REQ_TYPE or IsRed(l.leftColor)) then
            local req = ParseReq(text)
            if req then return req end
        end
    end
    return nil
end

-- The catalog's own "Faction: The Nightfallen - Exalted" source line.
local FACTION_LABELS = { faction = true }
if type(_G.FACTION) == "string" then FACTION_LABELS[_G.FACTION:gsub(":%s*$", ""):lower()] = true end

local function FromCatalog(decorID)
    local _, cat = Hood.Decor.CatalogState()
    local c = decorID and cat and cat[decorID]
    for _, l in ipairs(c and c.lines or {}) do
        if l.label and FACTION_LABELS[l.label:lower()] then
            local plain = (l.value or ""):gsub("|T.-|t", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
            local req = ParseReq(plain)
            if req then return req end
        end
    end
    return nil
end

-- ============================================================================
-- Where a character stands
-- ============================================================================

local function LevelNow(req)
    local id = req.factionID
    if req.scale == "renown" then
        return C_MajorFactions.GetCurrentRenownLevel and C_MajorFactions.GetCurrentRenownLevel(id) or 0
    elseif req.scale == "rank" then
        local r = C_GossipInfo.GetFriendshipReputationRanks and C_GossipInfo.GetFriendshipReputationRanks(id)
        return r and r.currentLevel or 0
    elseif req.scale == "standing" then
        local data = C_Reputation.GetFactionDataByID(id)
        return data and data.reaction or 0
    end
    return nil
end

local function LevelText(req, level)
    if level == nil then return nil end
    if req.scale == "renown" then return "Renown " .. level
    elseif req.scale == "rank" then return "rank " .. level
    elseif req.scale == "standing" then return _G["FACTION_STANDING_LABEL" .. level] or tostring(level) end
    return tostring(level)
end
Reps.LevelText = LevelText

function Reps.NeedText(req)
    if req.scale == "text" then return req.text end
    return (LevelText(req, req.need) or "?") .. " with " .. req.name
end

local function IsWarband(id)
    return C_Reputation.IsAccountWideReputation and C_Reputation.IsAccountWideReputation(id) or false
end

-- Factions any known requirement names: what each login notes down.
local function Watched()
    local db = D()
    local out = {}
    for _, req in pairs(db and db.itemReqs or {}) do
        if req then out[req.factionID] = req end
    end
    return out
end

function Reps.Snapshot()
    local db = D()
    local guid = UnitGUID("player")
    if not (db and guid) then return end
    local me = db.chars[guid]
    if not me then return end   -- ShoppingFunds.lua makes the record
    me.rep = me.rep or {}
    for id in pairs(Watched()) do
        local data = C_Reputation.GetFactionDataByID(id)
        local r = C_GossipInfo.GetFriendshipReputationRanks and C_GossipInfo.GetFriendshipReputationRanks(id)
        me.rep[id] = {
            standing = data and data.reaction or nil,
            renown = IsRenown(id) and C_MajorFactions.GetCurrentRenownLevel(id) or nil,
            rank = r and r.currentLevel and r.currentLevel > 0 and r.currentLevel or nil,
        }
    end
end

-- ============================================================================
-- Learning requirements
-- ============================================================================

local checkedItem = {}   -- this session: item tooltips already read

--- The requirement to buy itemID, or nil. Learned at the shop, else from the
--- item's own tooltip (read once a session).
function Reps.ForItem(itemID, decorID)
    local db = D()
    if not (db and itemID) then return nil end
    -- The catalog's Faction line first: the item's own tooltip often has no
    -- requirement, the gate being the vendor's (user report 2027-01-01).
    local cat = FromCatalog(decorID)
    if cat then
        local old = db.itemReqs[itemID]
        if not old or old.factionID ~= cat.factionID or old.need ~= cat.need then
            db.itemReqs[itemID] = cat
            C_Timer.After(0, Reps.Snapshot)
        end
        return cat
    end
    local known = db.itemReqs[itemID]
    if known ~= nil then return known or nil end
    if not checkedItem[itemID] and C_TooltipInfo and C_TooltipInfo.GetItemByID then
        local data = C_TooltipInfo.GetItemByID(itemID)
        if data and data.lines and #data.lines > 1 then
            local req = FromLines(data.lines)
            checkedItem[itemID] = { req = req }
            -- Keep a found one, so alts note their standing with that faction.
            -- "None found" is not kept: the shop may still show a vendor gate.
            if req then db.itemReqs[itemID] = req; C_Timer.After(0, Reps.Snapshot) end
        elseif C_Item.RequestLoadItemDataByID then
            C_Item.RequestLoadItemDataByID(itemID)   -- GET_ITEM_INFO_RECEIVED redraws
        end
    end
    return checkedItem[itemID] and checkedItem[itemID].req or nil
end

--- At a shop: what each decor item there needs (or that it needs nothing).
function Reps.LearnShop(isDecor)
    local db = D()
    if not (db and isDecor and C_TooltipInfo and C_TooltipInfo.GetMerchantItem) then return end
    local any = false
    for i = 1, GetMerchantNumItems() or 0 do
        local itemID = GetMerchantItemID(i)
        if itemID and isDecor(itemID) then
            local data = C_TooltipInfo.GetMerchantItem(i)
            if data and data.lines and #data.lines > 1 then
                local req = FromLines(data.lines)
                db.itemReqs[itemID] = req or false
                if req then any = true end
            end
        end
    end
    if any then Reps.Snapshot() end
end

-- ============================================================================
-- Who meets it
-- ============================================================================

--- { req, meMet, meText, warband, alts = { {guid, who, class, met, text, at} }, anyAlt }
function Reps.Status(req)
    local db = D()
    local out = { req = req, alts = {} }
    local level = LevelNow(req)
    if level ~= nil and req.need then
        out.meMet = level >= req.need
        out.meText = LevelText(req, level)
    end
    out.warband = IsWarband(req.factionID)
    if out.warband then return out end
    local guid = UnitGUID("player")
    local field = req.scale == "renown" and "renown" or req.scale == "rank" and "rank" or "standing"
    for g, c in pairs(db and db.chars or {}) do
        if g ~= guid and c.rep and c.rep[req.factionID] and req.need then
            local lv = c.rep[req.factionID][field]
            if lv then
                local who = Hood.Funds and Hood.Funds.Who(c) or c.name or "?"
                local met = lv >= req.need
                out.alts[#out.alts + 1] = { guid = g, who = who, class = c.class, met = met,
                    text = LevelText(req, lv), at = c.at }
                if met then out.anyAlt = true end
            end
        end
    end
    table.sort(out.alts, function(a, b)
        if a.met ~= b.met then return a.met end
        return a.who < b.who
    end)
    return out
end

--- Does character guid meet this status's requirement? nil when not known.
function Reps.Meets(status, guid)
    if status.warband or guid == UnitGUID("player") then return status.meMet end
    for _, a in ipairs(status.alts) do if a.guid == guid then return a.met end end
    return nil
end

-- ============================================================================
-- Events
-- ============================================================================

local function Redraw() if Hood.Shop and Hood.Shop.Refresh then Hood.Shop.Refresh() end end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_LOGOUT")
ev:RegisterEvent("UPDATE_FACTION")
ev:RegisterEvent("MAJOR_FACTION_RENOWN_LEVEL_CHANGED")
ev:RegisterEvent("GET_ITEM_INFO_RECEIVED")
local snapTimer
ev:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        C_Timer.After(3, Reps.Snapshot)   -- after ShoppingFunds makes the record
        return
    elseif event == "PLAYER_LOGOUT" then
        Reps.Snapshot()
        return
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        Redraw()
        return
    end
    if snapTimer then return end
    snapTimer = C_Timer.NewTimer(2, function() snapTimer = nil; Reps.Snapshot(); Redraw() end)
end)
