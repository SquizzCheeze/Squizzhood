-- ShoppingFunds.lua
-- What the shopping list costs, and whether you (or your warband, or one of
-- your alts) can pay for it. Shopping.lua draws it.
--
-- A cost is a list of { kind, id, amount } per item: kind "c" currency, "g"
-- gold (id 0, copper), "i" item. Where a cost comes from, best first:
--   1. seen at the vendor's shop (vendorCosts, recorded by Shopping.lua);
--   2. Data/VendorData.lua's costs (AllTheThings);
--   3. the housing catalog's cost text ("5000" and a currency icon), read
--      through a currency-icon -> currencyID map.
--
-- Who has what, by kind:
--   * gold: you, the warband bank (C_Bank.FetchDepositedMoney works anywhere),
--     and each alt's gold as of their last login (the game shows addons no
--     other character's gold, so SquizzHood notes it at each login).
--   * a warband-wide currency (isAccountWide): one pool everyone shares.
--   * a transferable currency (isAccountTransferable): each character's own
--     amount, live from C_CurrencyInfo.FetchCurrencyDataFromAccountCharacters.
--     The warband total is what could arrive HERE: yours plus each alt's
--     amount after the transfer cost (GetCostToTransferCurrency).
--   * a character-only currency, and items: yours, and each alt's as of their
--     last login. Items count the warband bank as yours.
--
-- Storage, in SquizzHoodDB (account-wide, like everything here):
--   chars[guid] = { name, realm, class, money, cur = {[id] = n}, items = {[id] = n}, at }

local addonName, ns = ...
local Hood = ns.Hood
if not (Hood and Hood.Available and Hood.Available() and Hood.Decor) then return end
local Decor = Hood.Decor
local VD = ns.VendorData or { vendors = {}, items = {}, costs = {} }

local Funds = {}
Hood.Funds = Funds

local function D()
    local db = Hood.DB()
    if not db then return nil end
    db.chars = db.chars or {}
    db.vendorCosts = db.vendorCosts or {}
    return db
end

-- ============================================================================
-- Costs
-- ============================================================================

-- VendorData stores a cost flat: kind, id, amount, kind, id, amount ...
local function Unflatten(flat)
    if not flat then return nil end
    local out = {}
    for i = 1, #flat, 3 do out[#out + 1] = { flat[i], flat[i + 1], flat[i + 2] } end
    return out
end

-- iconFileID -> currencyID, preferring currencies you have discovered.
local iconMap
local function IconMap()
    if iconMap then return iconMap end
    iconMap = {}
    local seen = {}
    for id = 1, 5000 do
        local info = C_CurrencyInfo.GetCurrencyInfo(id)
        if info and info.iconFileID and info.name and info.name ~= "" then
            local known = info.discovered or (info.quantity or 0) > 0
            if not iconMap[info.iconFileID] or (known and not seen[info.iconFileID]) then
                iconMap[info.iconFileID] = id
                if known then seen[info.iconFileID] = true end
            end
        end
    end
    return iconMap
end

-- The catalog's cost text: pairs of a number and an icon.
local function ParseCostText(s)
    if type(s) ~= "string" or s == "" then return nil end
    local out, copper = {}, 0
    for num, icon in s:gmatch("([%d][%d,%.]*)%s*|T([^:|]+)") do
        local n = tonumber((num:gsub("[,%.]", "")))
        -- The catalog gives coin icons as file IDs (user report 2027-01-01:
        -- "2000 [Ancient Mana] 1000 [gold]" read as not known); paths too.
        local low = icon:lower()
        local fid = tonumber(icon)
        if n then
            if fid == 237618 or low:find("goldicon") then copper = copper + n * 10000
            elseif fid == 237620 or low:find("silvericon") then copper = copper + n * 100
            elseif fid == 237617 or low:find("coppericon") then copper = copper + n
            else
                local id = IconMap()[tonumber(icon) or icon]
                if not id then return nil end   -- a cost we cannot name: say "not known"
                out[#out + 1] = { "c", id, n }
            end
        end
    end
    if copper > 0 then table.insert(out, 1, { "g", 0, copper }) end
    return #out > 0 and out or nil
end

--- The cost of one, from vendor v (a Shop.VendorsFor entry), or nil.
function Funds.UnitCosts(decorID, v, itemID)
    local db = D()
    local npc = v and v.npcID
    if db and npc and itemID then
        local seen = db.vendorCosts[npc] and db.vendorCosts[npc][itemID]
        if seen then return seen end
        local data = VD.costs and VD.costs[npc] and VD.costs[npc][itemID]
        if data then return Unflatten(data) end
    end
    local _, cat = Decor.CatalogState()
    local c = cat and cat[decorID]
    return ParseCostText((v and v.cost) or (c and c.cost))
end

--- The cost of one of merchant item i, as { kind, id, amount } (open shop only).
function Funds.MerchantCosts(i)
    local out = {}
    local info = C_MerchantFrame.GetItemInfo(i)
    local per = math.max(1, info and info.stackCount or 1)
    if info and info.price and info.price > 0 then out[#out + 1] = { "g", 0, info.price / per } end
    for j = 1, GetMerchantItemCostInfo(i) or 0 do
        local _, value, link, currencyName = GetMerchantItemCostItem(i, j)
        if value and value > 0 and type(link) == "string" then
            if currencyName then
                local id = C_CurrencyInfo.GetCurrencyIDFromLink(link)
                if id and id > 0 then out[#out + 1] = { "c", id, value / per } end
            else
                local id = tonumber(link:match("item:(%d+)"))
                if id then out[#out + 1] = { "i", id, value / per } end
            end
        end
    end
    return out
end

--- Remember what a decor vendor's stock costs (called at the shop).
function Funds.LearnShop(npcID, isDecor)
    local db = D()
    if not (db and npcID and isDecor) then return end
    for i = 1, GetMerchantNumItems() or 0 do
        local itemID = GetMerchantItemID(i)
        if itemID and isDecor(itemID) then
            db.vendorCosts[npcID] = db.vendorCosts[npcID] or {}
            db.vendorCosts[npcID][itemID] = Funds.MerchantCosts(i)
        end
    end
end

-- ============================================================================
-- What you and your alts hold
-- ============================================================================

local function Guid() return UnitGUID("player") end

-- Every currency and item any decor cost names: what each login notes down.
local watched
local function Watched()
    if watched then return watched end
    watched = { c = {}, i = {} }
    for _, byItem in pairs(VD.costs or {}) do
        for _, flat in pairs(byItem) do
            for i = 1, #flat, 3 do
                if flat[i] == "c" or flat[i] == "i" then watched[flat[i]][flat[i + 1]] = true end
            end
        end
    end
    return watched
end

local function Watch(kind, id)
    local w = Watched()
    if (kind == "c" or kind == "i") and not w[kind][id] then w[kind][id] = true; return true end
    return false
end

--- Note this character's gold, currencies and cost items.
function Funds.Snapshot()
    local db = D()
    local guid = Guid()
    if not (db and guid) then return end
    local name, realm = UnitFullName("player")
    local _, class = UnitClass("player")
    local me = db.chars[guid] or {}
    db.chars[guid] = me
    -- UnitFullName can answer an empty realm early in a login; that showed as
    -- "Name-" (user report 2027-01-01).
    if not realm or realm == "" then realm = GetNormalizedRealmName() end
    if (not realm or realm == "") and GetRealmName then realm = (GetRealmName() or ""):gsub("[%s%-]", "") end
    me.name, me.class = name, class
    if realm and realm ~= "" then me.realm = realm end
    me.money = GetMoney()
    me.cur, me.items = me.cur or {}, me.items or {}
    local w = Watched()
    for id in pairs(w.c) do
        local info = C_CurrencyInfo.GetCurrencyInfo(id)
        me.cur[id] = info and info.quantity or nil
    end
    for id in pairs(w.i) do
        local n = C_Item.GetItemCount(id, true, false, true, false)
        me.items[id] = (n and n > 0) and n or nil
    end
    me.at = time()
end

local function MyRealm() return GetNormalizedRealmName() end

local function Who(c)
    local realm = c.realm
    local n = c.name or "?"
    if realm and realm ~= "" and realm ~= MyRealm() then n = n .. "-" .. realm end
    return n
end
Funds.Who = Who

-- Live alt amounts of a transferable currency, once the game has sent them.
local function AccountReady()
    return C_CurrencyInfo.IsAccountCharacterCurrencyDataReady and C_CurrencyInfo.IsAccountCharacterCurrencyDataReady()
end
local function LiveAlts(id)
    if not (AccountReady() and C_CurrencyInfo.FetchCurrencyDataFromAccountCharacters) then return nil end
    local ok, list = pcall(C_CurrencyInfo.FetchCurrencyDataFromAccountCharacters, id)
    return ok and list or nil
end

-- How much of Q an alt holds could arrive here after the transfer cost.
local function Deliverable(id, Q)
    if not (Q and Q > 0) then return 0 end
    if not C_CurrencyInfo.GetCostToTransferCurrency then return Q end
    local ok, cost = pcall(C_CurrencyInfo.GetCostToTransferCurrency, id, Q)
    if not ok or not cost then return Q end
    if cost <= Q then return Q end
    local lo, hi = 0, Q          -- most q whose cost still fits in Q
    while lo < hi do
        local mid = math.floor((lo + hi + 1) / 2)
        local ok2, c2 = pcall(C_CurrencyInfo.GetCostToTransferCurrency, id, mid)
        if ok2 and c2 and c2 <= Q then lo = mid else hi = mid - 1 end
    end
    return lo
end

local function CurrencyName(id)
    local info = C_CurrencyInfo.GetCurrencyInfo(id)
    return info and info.name, info and info.iconFileID, info
end

--- One line of what the list needs. key "c:3363" and friends.
--- Returns { kind, id, need, name, icon, me, warband, shared, transferable,
---           alts = { {who, class, amount, enough, live, at} }, best }
function Funds.Holdings(kind, id, need)
    local db = D()
    local out = { kind = kind, id = id, need = need, alts = {} }
    local guid = Guid()
    local function AltList(field)
        for g, c in pairs(db and db.chars or {}) do
            if g ~= guid then
                local n
                if field == "money" then n = c.money
                elseif c[field] then n = c[field][id] end
                if n then
                    out.alts[#out.alts + 1] = { guid = g, who = Who(c), class = c.class, amount = n, at = c.at }
                end
            end
        end
    end
    if kind == "g" then
        out.name, out.icon = "Gold", nil
        out.me = GetMoney()
        local bank = C_Bank and C_Bank.FetchDepositedMoney and Enum.BankType
            and C_Bank.FetchDepositedMoney(Enum.BankType.Account) or 0
        out.bank = bank
        AltList("money")
        local sum = out.me + bank
        for _, a in ipairs(out.alts) do sum = sum + a.amount end
        out.warband = sum
    elseif kind == "c" then
        local name, icon, info = CurrencyName(id)
        out.name, out.icon = name or ("Currency " .. id), icon
        out.me = info and info.quantity or 0
        if info and info.isAccountWide then
            out.shared = true
            out.warband = out.me
        elseif info and info.isAccountTransferable then
            out.transferable = true
            local live = LiveAlts(id)
            if live then
                for _, a in ipairs(live) do
                    if a.characterGUID ~= guid then
                        local c = db and db.chars[a.characterGUID]
                        out.alts[#out.alts + 1] = { guid = a.characterGUID, who = a.characterName or a.fullCharacterName or "?",
                            class = c and c.class, amount = a.quantity or 0, live = true }
                    end
                end
            else
                AltList("cur")
            end
            local sum = out.me
            for _, a in ipairs(out.alts) do sum = sum + Deliverable(id, a.amount) end
            out.warband = sum
        else
            AltList("cur")
        end
    else -- item
        local name = C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
        out.name = name or ("Item " .. id)
        out.icon = C_Item.GetItemIconByID and C_Item.GetItemIconByID(id)
        out.me = C_Item.GetItemCount(id, true, false, true, true) or 0
        AltList("items")
    end
    out.best = out.me
    for _, a in ipairs(out.alts) do
        a.enough = a.amount >= need
        if a.amount > out.best then out.best = a.amount end
    end
    table.sort(out.alts, function(a, b) return a.amount > b.amount end)
    return out
end

--- Who could pay for ALL of these alone (holdings from Funds.Holdings).
--- Warband-wide currencies count for everyone; anything without a record
--- for a character rules them out.
--- reps (optional): Reps.Status results; a character must meet each one too.
function Funds.WhoCanPayAll(lines, reps)
    local db = D()
    local guid = Guid()
    local names, me = {}, true
    for _, h in ipairs(lines) do
        if h.me < h.need then me = false end
    end
    for _, s in ipairs(reps or {}) do
        if Hood.Reps.Meets(s, guid) == false then me = false end
    end
    for g, c in pairs(db and db.chars or {}) do
        if g ~= guid then
            local ok = true
            for _, s in ipairs(reps or {}) do
                if not Hood.Reps.Meets(s, g) then ok = false end
            end
            for _, h in ipairs(lines) do
                local n
                if h.shared then n = h.me
                else
                    for _, a in ipairs(h.alts) do if a.guid == g then n = a.amount end end
                end
                if not n or n < h.need then ok = false; break end
            end
            if ok then names[#names + 1] = { who = Who(c), class = c.class } end
        end
    end
    table.sort(names, function(a, b) return a.who < b.who end)
    return me, names
end

function Funds.Format(kind, id, amount, icon)
    if kind == "g" then return GetMoneyString(math.floor(amount + 0.5), true) end
    local n = BreakUpLargeNumbers(math.ceil(amount))
    return icon and string.format("%s |T%s:0|t", n, tostring(icon)) or n
end

function Funds.Watch(kind, id) if Watch(kind, id) then Funds.Snapshot() end end

-- ============================================================================
-- Events
-- ============================================================================

local snapTimer
local function SnapSoon()
    if snapTimer then return end
    snapTimer = C_Timer.NewTimer(2, function() snapTimer = nil; Funds.Snapshot() end)
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_LOGOUT")
ev:RegisterEvent("PLAYER_MONEY")
ev:RegisterEvent("CURRENCY_DISPLAY_UPDATE")
ev:RegisterEvent("BAG_UPDATE_DELAYED")
ev:RegisterEvent("ACCOUNT_CHARACTER_CURRENCY_DATA_RECEIVED")
ev:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        Funds.Snapshot()
        if C_CurrencyInfo.RequestCurrencyDataForAccountCharacters then
            C_CurrencyInfo.RequestCurrencyDataForAccountCharacters()
        end
        return
    elseif event == "PLAYER_LOGOUT" then
        Funds.Snapshot()
        return
    elseif event == "ACCOUNT_CHARACTER_CURRENCY_DATA_RECEIVED" then
        if Hood.Shop and Hood.Shop.Refresh then Hood.Shop.Refresh() end
        return
    end
    SnapSoon()
end)
