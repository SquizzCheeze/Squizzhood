-- Shopping.lua
-- The decor SHOPPING LIST (Kelli's request): "I leave the house knowing I need
-- something from town, get there and buy the wrong things."
--
--   * The list: decor and how many to buy. Progress is counted from what you
--     own (housing catalog: stored + placed + unredeemed, plus copies still in
--     your bags) against what you owned when it went on the list, so buying
--     by hand counts too, and an item leaves the list once you have them all.
--   * Who sells it, and where: the vendor's stock as learned at their shop
--     (Decor.lua), else Data/VendorData.lua (AllTheThings' NPCs and
--     coordinates, matched by itemID), else the catalog's vendor and zone.
--     A position measured when you open a vendor's shop beats the data file.
--   * Waypoints: TomTom when it is loaded, else Blizzard's map pin (one at a
--     time; the setting picks). The housing neighbourhoods may refuse a map
--     pin, which is said rather than failing quietly.
--   * The tracker: a small movable card listing what to buy, by vendor, with
--     the zone (Squizzcap's toast is the model).
--   * At the shop: a panel beside the merchant window lists what this vendor
--     sells from your list, the total cost, and buys it all in one click after
--     one confirmation. BuyMerchantItem skips Blizzard's own "this costs X"
--     prompt, which is why ours exists. It buys only what you can afford, in
--     batches no bigger than the item's max stack, a few per second.
--
-- Storage, in SquizzHoodDB:
--   shopping[decorID] = { want = n, base = owned when added (nil until known) }
--   vendorPos[npcID]  = { uiMapID, x, y }  (percent, measured at the shop)
--   shopStock[npcID]  = { name, items = { [itemID] = decorID }, seen }  (any decor shop)
--   shopUI = { hidden, point = {p, rp, x, y}, collapsed, pins = auto|tomtom|map, locked }

local addonName, ns = ...
local Hood = ns.Hood
if not (Hood and Hood.Available and Hood.Available() and Hood.Decor) then return end
local Decor = Hood.Decor
local T = ns.EndeavourTheme
local COL = T.colors
local FLAT = T.textures.flat
local VD = ns.VendorData or { vendors = {}, items = {} }

local Shop = {}
Hood.Shop = Shop

local PREFIX = "|cff33cc99SquizzHood:|r "
local function Say(fmt, ...) print(PREFIX .. string.format(fmt, ...)) end

local FOUNDERS_POINT, RAZORWIND_SHORES = 2352, 2351
local BUY_INTERVAL = 0.3

local function D()
    local db = Hood.DB()
    if not db then return nil end
    db.shopping = db.shopping or {}
    db.vendorPos = db.vendorPos or {}
    db.shopUI = db.shopUI or {}
    return db
end

-- ============================================================================
-- The list
-- ============================================================================

-- What you have of a decor: owned per the catalog plus copies in your bags.
-- nil when the catalog cannot say yet (early after login).
local function Have(decorID)
    local owned, info = Decor.Owned(decorID)
    if not owned then return nil, info end
    local bags = 0
    if info and info.itemID and C_Item and C_Item.GetItemCount then
        bags = C_Item.GetItemCount(info.itemID, true) or 0
    end
    return owned + bags, info
end

local function ItemOf(decorID)
    local _, info = Decor.Owned(decorID)
    if info and info.itemID then return info.itemID end
    local _, cat = Decor.CatalogState()
    return cat and cat[decorID] and cat[decorID].itemID
end
Shop.ItemOf = ItemOf

--- Still to buy, and the wanted total. 0, nil when not on the list.
function Shop.Remaining(decorID)
    local db = D()
    local e = db and db.shopping[decorID]
    if not e then return 0, nil end
    local have = Have(decorID)
    if not (have and type(e.base) == "number") then return e.want, e.want end
    -- base never moves down. It used to follow a lower reading (a destroyed
    -- one), but zoning reads 0 owned for a moment, so base fell to 0 and the
    -- real count coming back looked like a purchase (user report 2027-01-01).
    return math.max(0, e.want - math.max(0, have - e.base)), e.want
end

function Shop.IsListed(decorID)
    local db = D()
    return db and db.shopping[decorID] ~= nil or false
end

local Refresh   -- forward

-- Storage counts read low around a loading screen. No list maths until
-- they have had a few seconds to come back.
local settledAt = 0
function Shop.Unsettled() return GetTime() < settledAt end
local function Unsettle(secs) settledAt = math.max(settledAt, GetTime() + secs) end

--- Change how many to buy. n <= 0 takes it off the list.
function Shop.Set(decorID, n)
    local db = D()
    if not (db and decorID) then return end
    local e = db.shopping[decorID]
    if not n or n <= 0 then
        db.shopping[decorID] = nil
    else
        if not e then
            -- Added mid-zoning, the count is not trusted: Settle fills it in.
            db.shopping[decorID] = { base = (not Shop.Unsettled() and Have(decorID)) or "pending", want = n }
            db.shopUI.hidden = nil   -- adding something brings the tracker back
        else
            -- want counts from base: with 2 of 5 bought (3 left), "3 more" sets
            -- n = 6 and want becomes 5 - 3 + 6 = 8.
            local left = Shop.Remaining(decorID)
            e.want = e.want - left + n
        end
    end
    Hood.Changed()
end

--- Add n more (default 1) to what is still to buy.
function Shop.Add(decorID, n)
    local left = Shop.Remaining(decorID)
    Shop.Set(decorID, left + (n or 1))
end

function Shop.Remove(decorID) Shop.Set(decorID, 0) end

-- Right-click menus in Blizzard's own housing UI: the storage/catalog grid
-- (house editor and Housing Dashboard) and the placed-decor list. Menu.ModifyMenu
-- is the sanctioned way in; Blizzard runs it under securecallfunction, so its
-- own buttons in the same menu (destroy, remove, add to cart) stay untainted.
local function AddShopButtons(root, decorID)
    if type(decorID) ~= "number" then return end
    if root:HasElements() then root:CreateDivider() end
    root:CreateTitle("SquizzHood")
    if Shop.IsListed(decorID) then
        root:CreateButton("One More On Shopping List", function() Shop.Add(decorID, 1) end)
        root:CreateButton("Remove From Shopping List", function() Shop.Remove(decorID) end)
    else
        root:CreateButton("Add To Shopping List", function() Shop.Add(decorID, 1) end)
        root:CreateButton("Add Five To Shopping List", function() Shop.Add(decorID, 5) end)
    end
end
if Menu and Menu.ModifyMenu then
    Menu.ModifyMenu("MENU_HOUSING_CATALOG_ENTRY", function(owner, root)
        local v = owner and (owner --[[@as any]]).entryVariantID
        if v and v.entryType == Enum.HousingCatalogEntryType.Decor then
            AddShopButtons(root, v.recordID)
        end
    end)
    Menu.ModifyMenu("MENU_HOUSING_PLACED_DECOR", function(owner, root)
        local info = owner and (owner --[[@as any]]).instanceInfo
        AddShopButtons(root, info and info.decorID)
    end)
end

function Shop.Clear()
    local db = D()
    if not db then return end
    wipe(db.shopping)
    Hood.Changed()
end

-- Take finished items off the list, with a line in chat.
local function Settle()
    local db = D()
    if not db then return end
    if Shop.Unsettled() then return end   -- counts read low around a loading screen
    local done = {}
    for decorID, e in pairs(db.shopping) do
        local have = Have(decorID)
        if have and (not e.base or e.base == "pending") then e.base = have end
        if have and e.base and Shop.Remaining(decorID) == 0 then done[#done + 1] = decorID end
    end
    for _, decorID in ipairs(done) do
        local e = db.shopping[decorID]
        db.shopping[decorID] = nil
        Say("shopping list: got %s%s.", e.want > 1 and (e.want .. " x ") or "", Decor.Name(decorID))
    end
    if #done > 0 then
        PlaySound(SOUNDKIT.UI_70_ARTIFACT_FORGE_TRAIT_GOLDTRAIT or SOUNDKIT.TELL_MESSAGE)
        Hood.Changed()
    end
end

-- ============================================================================
-- Vendors and positions
-- ============================================================================

local function MapName(mapID)
    local info = mapID and C_Map.GetMapInfo(mapID)
    return info and info.name
end

local nameIndex
local function VendorsNamed(name)
    if not nameIndex then
        nameIndex = {}
        for npcID, v in pairs(VD.vendors) do
            local l = nameIndex[v[1]] or {}
            nameIndex[v[1]] = l
            l[#l + 1] = npcID
        end
    end
    return nameIndex[name]
end

-- The best of several positions: where you are, then your faction's
-- neighbourhood (endeavour vendors stand in both), then the first.
local function PickCoord(list)
    if not list or #list == 0 then return nil end
    local here = C_Map.GetBestMapForUnit("player")
    local faction = UnitFactionGroup("player")
    local pref = faction == "Alliance" and FOUNDERS_POINT or faction == "Horde" and RAZORWIND_SHORES or nil
    for _, c in ipairs(list) do if c[1] == here then return c end end
    for _, c in ipairs(list) do if c[1] == pref then return c end end
    return list[1]
end

local function CoordsOf(db, npcID)
    if not npcID then return nil end
    if db.vendorPos[npcID] then return { db.vendorPos[npcID] } end
    local v = VD.vendors[npcID]
    if not v or #v < 2 then return nil end
    local out = {}
    for i = 2, #v do out[#out + 1] = v[i] end
    return out
end

--- Everyone known to sell a decor, best first. Each:
---   { npcID, name, cost, coord = {map, x, y}, zone, during, learned }
function Shop.VendorsFor(decorID)
    local db = D()
    if not db then return {} end
    local out, seen = {}, {}
    local _, cat = Decor.CatalogState()
    local c = cat and cat[decorID]
    local faction = UnitFactionGroup("player")
    local function Add(npcID, name, cost, learned)
        if npcID then
            if seen[npcID] then return end
            -- Tuuran/Gabbi: each serves one faction (Data/VendorExtras.lua).
            local only = VD.faction and VD.faction[npcID]
            if only and faction and only ~= faction then return end
            seen[npcID] = true
        end
        local coord = PickCoord(CoordsOf(db, npcID))
        out[#out + 1] = { npcID = npcID, name = name or "Vendor", cost = cost, coord = coord,
            zone = coord and MapName(coord[1]), learned = learned,
            during = name and Decor.KNOWN_VENDORS[name] }
    end
    for npcID, v in pairs(db.vendors or {}) do
        for _, it in pairs(v.items or {}) do
            if it.decorID == decorID then Add(npcID, v.name, it.cost, true) end
        end
    end
    for npcID, s in pairs(db.shopStock or {}) do
        for _, id in pairs(s.items or {}) do
            if id == decorID then
                local v = VD.vendors[npcID]
                Add(npcID, s.name or (v and v[1]), nil, true)
            end
        end
    end
    local itemID = ItemOf(decorID)
    for _, npcID in ipairs(itemID and VD.items[itemID] or {}) do
        local v = VD.vendors[npcID]
        Add(npcID, v and v[1])
    end
    if #out == 0 and c and c.vendor then
        for _, npcID in ipairs(VendorsNamed(c.vendor) or {}) do Add(npcID, c.vendor) end
        if #out == 0 then Add(nil, c.vendor) end
    end
    for _, o in ipairs(out) do
        o.cost = o.cost or (c and c.cost)
        o.zone = o.zone or (c and c.zone)
    end
    -- With a position first, then on the map you are on, then always-there
    -- before endeavour-only, then the ones you have seen.
    local here = C_Map.GetBestMapForUnit("player")
    table.sort(out, function(a, b)
        if (a.coord ~= nil) ~= (b.coord ~= nil) then return a.coord ~= nil end
        local ah = (a.coord and a.coord[1] == here) or false
        local bh = (b.coord and b.coord[1] == here) or false
        if ah ~= bh then return ah end
        if (a.during == nil) ~= (b.during == nil) then return a.during == nil end
        if (a.learned or false) ~= (b.learned or false) then return a.learned or false end
        return (a.name or "") < (b.name or "")
    end)
    return out
end

local function NpcID(unit)
    local guid = UnitGUID(unit)
    if not guid or (canaccessvalue and not canaccessvalue(guid)) then return nil end
    local kind, _, _, _, _, id = strsplit("-", guid)
    if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
    return tonumber(id)
end

local function IsDecorItem(itemID)
    if not (itemID and C_HousingCatalog and C_HousingCatalog.GetCatalogEntryInfoByItem) then return false end
    local ok, info = pcall(C_HousingCatalog.GetCatalogEntryInfoByItem, itemID)
    return ok and info and info.recordID and true or false
end

-- At a shop: remember where this decor vendor stands.
local function LearnPosition()
    local db = D()
    local id = NpcID("npc")
    if not (db and id) then return end
    local decor = VD.vendors[id] ~= nil
    if not decor then
        for i = 1, GetMerchantNumItems() or 0 do
            if IsDecorItem(GetMerchantItemID(i)) then decor = true; break end
        end
    end
    if not decor then return end
    -- What this shop sells, wherever it stands (Decor.lua learns only inside
    -- neighbourhoods): fills in vendors the data files do not know, such as
    -- the promotional decor resupply vendors.
    local stock = {}
    for i = 1, GetMerchantNumItems() or 0 do
        local itemID = GetMerchantItemID(i)
        local ok, info = false, nil
        if itemID and C_HousingCatalog and C_HousingCatalog.GetCatalogEntryInfoByItem then
            ok, info = pcall(C_HousingCatalog.GetCatalogEntryInfoByItem, itemID)
        end
        if ok and info and info.recordID then stock[itemID] = info.recordID end
    end
    if next(stock) then
        db.shopStock = db.shopStock or {}
        local name = UnitName("npc")
        if name and canaccessvalue and not canaccessvalue(name) then name = nil end
        db.shopStock[id] = { name = name, items = stock, seen = time() }
    end
    if Hood.Funds then Hood.Funds.LearnShop(id, IsDecorItem) end
    if Hood.Reps then Hood.Reps.LearnShop(IsDecorItem) end
    local map = C_Map.GetBestMapForUnit("player")
    if not map then return end
    local ok, pos = pcall(C_Map.GetPlayerMapPosition, map, "player")
    if not (ok and pos) then return end
    local x, y = pos:GetXY()
    if not (x and y) or (canaccessvalue and not (canaccessvalue(x) and canaccessvalue(y))) then return end
    if x <= 0 and y <= 0 then return end
    db.vendorPos[id] = { map, math.floor(x * 1000 + 0.5) / 10, math.floor(y * 1000 + 0.5) / 10 }
end

-- ============================================================================
-- Waypoints
-- ============================================================================

local function PinMode()
    local db = D()
    return db and db.shopUI.pins or "auto"
end

local function HasTomTom() return _G.TomTom and _G.TomTom.AddWaypoint and true or false end

function Shop.PinModeName()
    local m = PinMode()
    if m == "map" or (m == "auto" and not HasTomTom()) then return "map pin" end
    return "TomTom"
end

function Shop.SetPinMode(mode)
    local db = D()
    if not db then return end
    db.shopUI.pins = mode
    Say("waypoints: %s.", mode == "auto" and "TomTom when loaded, else the map pin"
        or mode == "tomtom" and "TomTom" or "Blizzard's map pin")
end

--- Put the arrow on one spot: TomTom (returns its waypoint) or the map pin
--- (returns true). nil if neither could take it.
function Shop.PinPoint(map, x, y, title, quiet)
    local zone = MapName(map) or "?"
    local mode = PinMode()
    if mode ~= "map" and HasTomTom() then
        local uid = _G.TomTom:AddWaypoint(map, x / 100, y / 100, { title = title .. " (SquizzHood)", from = "SquizzHood",
            persistent = false, minimap = true, world = true, crazy = true })
        if not quiet then Say("TomTom: %s, %s %.1f, %.1f.", title, zone, x, y) end
        return uid or true
    end
    if mode == "tomtom" and not quiet then Say("TomTom isn't loaded, so it's Blizzard's map pin.") end
    if C_Map.CanSetUserWaypointOnMap and C_Map.CanSetUserWaypointOnMap(map) then
        C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(map, x / 100, y / 100))
        if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
        if not quiet then Say("map pin: %s, %s %.1f, %.1f.", title, zone, x, y) end
        return true
    end
    Say("%s can't hold a map pin. %s is at %.1f, %.1f there.", zone, title, x, y)
    return nil
end

--- Pin a vendor from Shop.VendorsFor: the route there when Routing.lua can
--- find one (direct = just the vendor). quiet: no chat line on success.
function Shop.Pin(v, quiet, direct)
    if not v then return false end
    local c = v.coord
    if not c then
        Say("no position for %s yet%s. Open their shop once and SquizzHood remembers where they stand.",
            v.name or "that vendor", v.zone and (" (" .. v.zone .. ")") or "")
        return false
    end
    if not direct and Hood.Route and Hood.Route.Start(v, quiet) then return true end
    return Shop.PinPoint(c[1], c[2], c[3], v.name or "Vendor", quiet) ~= nil
end

-- ============================================================================
-- The tracker
-- ============================================================================

local tracker

local function Fill(parent, c, layer, sub, a)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sub)
    t:SetTexture(FLAT)
    t:SetVertexColor(c[1], c[2], c[3], a or 1)
    return t
end

local function Text(parent, style, size, c, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    fs:SetFontObject(T:Font(style, size))
    c = c or COL.text
    fs:SetTextColor(c[1], c[2], c[3])
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
end

local function Border(f, c)
    for _, spec in ipairs({ { "TOPLEFT", "TOPRIGHT", true }, { "BOTTOMLEFT", "BOTTOMRIGHT", true },
                            { "TOPLEFT", "BOTTOMLEFT", false }, { "TOPRIGHT", "BOTTOMRIGHT", false } }) do
        local t = Fill(f, c, "BORDER")
        t:SetPoint(spec[1])
        t:SetPoint(spec[2])
        if spec[3] then t:SetHeight(1) else t:SetWidth(1) end
    end
end

local function SmallButton(parent, label, w, h, primary)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, h)
    b.bg = Fill(b, primary and COL.accent or COL.list)
    b.bg:SetAllPoints()
    Fill(b, COL.text, "HIGHLIGHT", nil, primary and 0.18 or 0.1):SetAllPoints()
    if not primary then Border(b, COL.border) end
    b.text = Text(b, "bold", 13, primary and COL.onAccent or COL.text, "CENTER")
    b.text:SetPoint("CENTER")
    b.text:SetText(label)
    return b
end

-- A small button showing one of Blizzard's common-icon atlases, with its
-- "-disable" twin where the game has one (the arrows do, the bin does too).
local function IconButton(parent, atlas, size, tip)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(size, size)
    b.tex = b:CreateTexture(nil, "ARTWORK")
    b.tex:SetAllPoints()
    b.tex:SetAtlas(atlas)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetAtlas(atlas)
    hl:SetBlendMode("ADD")
    hl:SetAlpha(0.5)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(tip, 1, 1, 1)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", GameTooltip_Hide)
    function b:SetUsable(on)
        self:SetEnabled(on)
        self.tex:SetAtlas(on and atlas or (atlas .. "-disable"))
    end
    return b
end

-- The count itself: type a number and press Enter (or click away). Escape
-- puts it back; 0 takes the item off the list.
local function QtyBox(parent)
    local e = CreateFrame("EditBox", nil, parent)
    e:SetSize(30, 16)
    e:SetAutoFocus(false)
    e:SetNumeric(true)
    e:SetMaxLetters(3)
    e:SetFontObject(T:Font("bold", 13))
    e:SetTextColor(COL.text[1], COL.text[2], COL.text[3])
    e:SetJustifyH("CENTER")
    Fill(e, COL.inset):SetAllPoints()
    Border(e, COL.border)
    local function Shown(self)
        local it = self:GetParent().item
        if it then self:SetText(tostring(it.left)) end
    end
    e:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    e:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    e:SetScript("OnEscapePressed", function(self)
        self.cancel = true
        self:ClearFocus()
    end)
    e:SetScript("OnEditFocusLost", function(self)
        self:HighlightText(0, 0)
        local it = self:GetParent().item
        local n = tonumber(self:GetText())
        if self.cancel or not (it and n) then
            self.cancel = nil
            Shown(self)
        elseif n <= 0 then
            Shop.Remove(it.decorID)
        elseif n ~= it.left then
            Shop.Set(it.decorID, n)
        end
    end)
    e.ShowCount = Shown
    return e
end

local TRACK_W = 280
local ROW_H = 18

-- The list grouped by each item's best vendor, in vendor-name order.
local function Groups()
    local db = D()
    local groups, byKey = {}, {}
    for decorID in pairs(db and db.shopping or {}) do
        local left = Shop.Remaining(decorID)
        if left > 0 then
            local vendors = Shop.VendorsFor(decorID)
            local v = vendors[1]
            local key = v and (v.npcID or v.name) or "?"
            local g = byKey[key]
            if not g then
                g = { vendor = v, items = {} }
                byKey[key] = g
                groups[#groups + 1] = g
            end
            g.items[#g.items + 1] = { decorID = decorID, left = left, name = Decor.Name(decorID),
                itemID = ItemOf(decorID), vendors = vendors }
        end
    end
    for _, g in ipairs(groups) do
        table.sort(g.items, function(a, b) return a.name < b.name end)
    end
    table.sort(groups, function(a, b)
        local av, bv = a.vendor, b.vendor
        if (av == nil) ~= (bv == nil) then return av ~= nil end
        return (av and av.name or "") < (bv and bv.name or "")
    end)
    return groups
end

local function SavePoint(f)
    local db = D()
    if not db then return end
    local p, _, rp, x, y = f:GetPoint(1)
    db.shopUI.point = { p, rp, x, y }
end

local function ItemMenu(owner, it)
    if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
    MenuUtil.CreateContextMenu(owner, function(_, root)
        root:CreateTitle(it.name)
        root:CreateButton("One More", function() Shop.Add(it.decorID, 1) end)
        root:CreateButton("Five More", function() Shop.Add(it.decorID, 5) end)
        if it.left > 1 then root:CreateButton("One Fewer", function() Shop.Set(it.decorID, it.left - 1) end) end
        root:CreateButton("Remove", function() Shop.Remove(it.decorID) end)
        if #it.vendors > 1 then
            root:CreateDivider()
            root:CreateTitle("Also sold by")
            for i = 2, math.min(#it.vendors, 6) do
                local v = it.vendors[i]
                root:CreateButton((v.name or "?") .. (v.zone and (", " .. v.zone) or ""), function() Shop.Pin(v) end)
            end
        end
        if Hood.ShowDecor then
            root:CreateDivider()
            root:CreateButton("Show in SquizzHood", function() Hood.ShowDecor(it.decorID) end)
        end
    end)
end

local function HeaderMenu(owner)
    if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
    local db = D()
    MenuUtil.CreateContextMenu(owner, function(_, root)
        root:CreateTitle("Shopping list")
        root:CreateTitle("Waypoints")
        local function IsMode(m) return PinMode() == m end
        root:CreateRadio("TomTom If Loaded, Else Map Pin", IsMode, function() Shop.SetPinMode("auto") end, "auto")
        root:CreateRadio("TomTom", IsMode, function() Shop.SetPinMode("tomtom") end, "tomtom")
        root:CreateRadio("Blizzard Map Pin", IsMode, function() Shop.SetPinMode("map") end, "map")
        root:CreateDivider()
        root:CreateCheckbox("Lock Position", function() return db.shopUI.locked end,
            function() db.shopUI.locked = not db.shopUI.locked end)
        root:CreateButton("Clear The List", function() Shop.Clear() end)
        root:CreateButton("Hide (/sqhood shop)", function() Shop.SetShown(false) end)
    end)
end

local function BuildTracker()
    local f = CreateFrame("Frame", "SquizzHoodShoppingList", UIParent)
    tracker = f
    f:SetSize(TRACK_W, 60)
    f:SetFrameStrata("MEDIUM")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    local db = D()
    local pt = db and db.shopUI.point
    if pt then f:SetPoint(pt[1], UIParent, pt[2], pt[3], pt[4])
    else f:SetPoint("RIGHT", UIParent, "RIGHT", -260, 120) end
    Fill(f, COL.detail, "BACKGROUND", nil, 0.94):SetAllPoints()
    Border(f, COL.border)
    local strip = Fill(f, COL.accent, "ARTWORK")
    strip:SetPoint("TOPLEFT", 1, -1)
    strip:SetPoint("BOTTOMLEFT", 1, 1)
    strip:SetWidth(3)

    local head = CreateFrame("Button", nil, f)
    head:SetPoint("TOPLEFT")
    head:SetPoint("TOPRIGHT")
    head:SetHeight(32)
    head:RegisterForDrag("LeftButton")
    head:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    head:SetScript("OnDragStart", function() if not D().shopUI.locked then f:StartMoving() end end)
    head:SetScript("OnDragStop", function() f:StopMovingOrSizing(); SavePoint(f) end)
    head:SetScript("OnClick", function(self, button)
        if button == "RightButton" then HeaderMenu(self)
        else
            local u = D().shopUI
            u.collapsed = not u.collapsed
            Refresh()
        end
    end)
    head:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText("Shopping list")
        GameTooltip:AddLine("Click to fold, drag to move, right-click for waypoints and more.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    head:SetScript("OnLeave", GameTooltip_Hide)
    f.title = Text(head, "heading", 18)
    f.title:SetPoint("LEFT", 14, 0)
    f.title:SetText("Shopping list")
    f.count = Text(head, "body", 13, COL.mutedOn)
    f.count:SetPoint("LEFT", f.title, "RIGHT", 8, -1)
    local close = CreateFrame("Button", nil, head)
    close:SetSize(16, 16)
    close:SetPoint("RIGHT", -8, 0)
    close.icon = close:CreateTexture(nil, "ARTWORK")
    close.icon:SetAllPoints()
    close.icon:SetTexture(T.textures.close)
    close.icon:SetVertexColor(COL.mutedOn[1], COL.mutedOn[2], COL.mutedOn[3])
    close:SetScript("OnClick", function() Shop.SetShown(false) end)
    f.chev = head:CreateTexture(nil, "ARTWORK")
    f.chev:SetSize(12, 12)
    f.chev:SetPoint("RIGHT", close, "LEFT", -8, 0)
    f.chev:SetTexture(T.textures.chevron)
    f.chev:SetVertexColor(COL.mutedOn[1], COL.mutedOn[2], COL.mutedOn[3])

    f.body = CreateFrame("Frame", nil, f)
    f.body:SetPoint("TOPLEFT", 0, -32)
    f.body:SetPoint("TOPRIGHT", 0, -32)
    f.body:SetHeight(1)
    f.vrows, f.irows = {}, {}

    f.pinAll = SmallButton(f, "Pin all vendors", 120, 22)
    f.pinAll:SetScript("OnClick", function()
        local n = 0
        for _, g in ipairs(Groups()) do if g.vendor and Shop.Pin(g.vendor, true, true) then n = n + 1 end end
        Say("pinned %d vendor%s in TomTom.", n, n == 1 and "" or "s")
    end)
    return f
end

local function Routed(v)
    local R = Hood.Route
    if not R then return nil end
    local rv, step, n = R.Active()
    if rv and v and rv.npcID == v.npcID and rv.name == v.name then return step, n end
    return nil
end

local function VendorRow(i)
    local f = tracker
    local r = f.vrows[i]
    if r then return r end
    r = CreateFrame("Button", nil, f.body)
    r:SetHeight(36)
    r:RegisterForClicks("LeftButtonUp")
    r.name = Text(r, "bold", 14, COL.accent)
    r.name:SetPoint("TOPLEFT", 14, -2)
    r.name:SetPoint("RIGHT", -44, 0)
    r.zone = Text(r, "body", 12, COL.mutedOn)
    r.zone:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2)
    r.zone:SetPoint("RIGHT", -44, 0)
    -- The route's next step, while this vendor is the one being routed to.
    r.step = Text(r, "body", 12, COL.text)
    r.step:SetPoint("TOPLEFT", r.zone, "BOTTOMLEFT", 0, -2)
    r.step:SetWidth(TRACK_W - 24)
    r.step:SetWordWrap(true)
    r.step:SetJustifyH("LEFT")
    ---@type table|nil
    r.vendor = nil
    r.pin = SmallButton(r, "Pin", 36, 20)
    r.pin:SetPoint("TOPRIGHT", -8, -4)
    r.pin:SetScript("OnClick", function()
        if Routed(r.vendor) then Hood.Route.Stop() else Shop.Pin(r.vendor) end
    end)
    r.pin:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        local v = r.vendor
        if Routed(v) then
            GameTooltip:SetText("Stop the route")
            GameTooltip:Show()
            return
        end
        GameTooltip:SetText(v and v.coord and ("Route to " .. (v.name or "vendor")) or "No position yet")
        if v and v.coord then
            GameTooltip:AddLine(string.format("%s %.1f, %.1f (%s)", v.zone or "?", v.coord[2], v.coord[3],
                Shop.PinModeName()), 1, 1, 1)
            GameTooltip:AddLine("The quickest way: portals, the flight paths you know and teleports you have used, the arrow on each step in turn.", 0.7, 0.82, 0.79, true)
        else
            GameTooltip:AddLine("Open their shop once and SquizzHood remembers where they stand.", 1, 1, 1, true)
        end
        GameTooltip:Show()
    end)
    r.pin:SetScript("OnLeave", GameTooltip_Hide)
    f.vrows[i] = r
    return r
end

local function ItemRow(i)
    local f = tracker
    local r = f.irows[i]
    if r then return r end
    r = CreateFrame("Button", nil, f.body)
    r:SetHeight(ROW_H)
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    Fill(r, COL.text, "HIGHLIGHT", nil, 0.06):SetAllPoints()
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(14, 14)
    r.icon:SetPoint("TOPLEFT", 22, -2)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    ---@type table|nil
    r.item = nil
    -- Quantity controls on the first line, right to left: remove, more, the
    -- count (type a number, Enter), fewer. Shift on an arrow steps by 5.
    r.del = IconButton(r, "common-icon-delete", 14, "Remove from the list")
    r.del:SetPoint("TOPRIGHT", -8, -2)
    r.del:SetScript("OnClick", function(self) Shop.Remove(self:GetParent().item.decorID) end)
    r.inc = IconButton(r, "common-icon-forwardarrow", 14, "One more (Shift: five)")
    r.inc:SetPoint("RIGHT", r.del, "LEFT", -6, 0)
    r.inc:SetScript("OnClick", function(self)
        Shop.Add(self:GetParent().item.decorID, IsShiftKeyDown() and 5 or 1)
    end)
    r.box = QtyBox(r)
    r.box:SetPoint("RIGHT", r.inc, "LEFT", -2, 0)
    r.dec = IconButton(r, "common-icon-backarrow", 14, "One fewer (Shift: five)")
    r.dec:SetPoint("RIGHT", r.box, "LEFT", -2, 0)
    r.dec:SetScript("OnClick", function(self)
        local it = self:GetParent().item
        -- Never down to nothing: the bin does that, on purpose.
        Shop.Set(it.decorID, math.max(1, it.left - (IsShiftKeyDown() and 5 or 1)))
    end)
    r.name = Text(r, "body", 13, COL.text)
    r.name:SetPoint("TOPLEFT", r, "TOPLEFT", 40, 0)
    r.name:SetPoint("RIGHT", r.dec, "LEFT", -4, 0)
    r.name:SetHeight(ROW_H)
    -- A second line when the item needs a reputation (ShoppingReps.lua).
    r.req = Text(r, "body", 11, COL.mutedOn)
    r.req:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, 1)
    r.req:SetWidth(TRACK_W - 80)
    r.req:SetWordWrap(true)
    r.req:SetJustifyH("LEFT")
    ---@type table|nil
    r.rep = nil
    r:SetScript("OnClick", function(self) ItemMenu(self, self.item) end)
    r:SetScript("OnEnter", function(self)
        local it = self.item
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        if it.itemID then GameTooltip:SetItemByID(it.itemID) else GameTooltip:SetText(it.name) end
        local v = it.vendors[1]
        if v and v.cost and v.cost ~= "" then GameTooltip:AddLine("Cost: " .. Decor.NameCurrencies(v.cost), 1, 1, 1) end
        local s = self.rep
        if s then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Needs " .. Hood.Reps.NeedText(s.req), 1, 0.82, 0)
            if s.meText then
                local c = s.meMet and { 0.44, 0.88, 0.69 } or { 1, 0.55, 0.48 }
                GameTooltip:AddDoubleLine("You", s.meText, 1, 1, 1, c[1], c[2], c[3])
            end
            if s.warband then
                GameTooltip:AddLine("Warband reputation: every character shares it.", 0.7, 0.82, 0.79, true)
            elseif #s.alts > 0 then
                for i, a in ipairs(s.alts) do
                    if i > 10 then break end
                    local c = a.met and { 0.44, 0.88, 0.69 } or { 0.8, 0.8, 0.8 }
                    local cc = a.class and C_ClassColor and C_ClassColor.GetClassColor(a.class)
                    GameTooltip:AddDoubleLine(cc and cc:WrapTextInColorCode(a.who) or a.who, a.text,
                        1, 1, 1, c[1], c[2], c[3])
                end
            elseif s.meMet == false then
                GameTooltip:AddLine("Log in on your other characters once and SquizzHood notes their standing.",
                    0.7, 0.82, 0.79, true)
            end
        end
        GameTooltip:AddLine(string.format("%d still to buy. Click for more options.", it.left), 0.7, 0.82, 0.79)
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", GameTooltip_Hide)
    f.irows[i] = r
    return r
end

-- ----------------------------------------------------------------------------
-- What it all costs (ShoppingFunds.lua): one row per currency, coloured by
-- who can pay, with the details on hover.
-- ----------------------------------------------------------------------------

local GOOD, CLOSE, SHORT = { 0.44, 0.88, 0.69 }, COL.accent, { 1, 0.55, 0.48 }

local function Totals(groups)
    local Funds = Hood.Funds
    if not Funds then return {}, 0 end
    local need, order, unknown = {}, {}, 0
    for _, g in ipairs(groups) do
        for _, it in ipairs(g.items) do
            local costs = Funds.UnitCosts(it.decorID, g.vendor, it.itemID)
            if not costs or #costs == 0 then
                unknown = unknown + 1
            else
                for _, c in ipairs(costs) do
                    local key = c[1] .. ":" .. c[2]
                    if not need[key] then
                        need[key] = { kind = c[1], id = c[2], amount = 0 }
                        order[#order + 1] = key
                        Funds.Watch(c[1], c[2])
                    end
                    need[key].amount = need[key].amount + c[3] * it.left
                end
            end
        end
    end
    local lines = {}
    for _, key in ipairs(order) do
        local n = need[key]
        lines[#lines + 1] = Funds.Holdings(n.kind, n.id, n.amount)
    end
    -- Gold first, then by name.
    table.sort(lines, function(a, b)
        if (a.kind == "g") ~= (b.kind == "g") then return a.kind == "g" end
        return (a.name or "") < (b.name or "")
    end)
    return lines, unknown
end

local function ClassName(who, class)
    local c = class and C_ClassColor and C_ClassColor.GetClassColor(class)
    return c and c:WrapTextInColorCode(who) or who
end

local function Ago(t)
    if not t then return "" end
    local d = time() - t
    if d < 3600 then return "" end
    if d < 86400 then return string.format(" (%dh ago)", math.floor(d / 3600)) end
    return string.format(" (%dd ago)", math.floor(d / 86400))
end

local function CostTooltip(self)
    local h = self.hold
    if not h then return end
    local F = Hood.Funds
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:SetText(h.name or "?")
    GameTooltip:AddDoubleLine("Needed for the list", F.Format(h.kind, h.id, h.need, h.icon), 1, 1, 1, 1, 1, 1)
    local mc = h.me >= h.need and GOOD or SHORT
    GameTooltip:AddDoubleLine("You have", F.Format(h.kind, h.id, h.me, h.icon), 1, 1, 1, mc[1], mc[2], mc[3])
    if h.kind == "g" then
        if (h.bank or 0) > 0 then
            GameTooltip:AddDoubleLine("Warband bank", F.Format("g", 0, h.bank), 1, 1, 1, 1, 1, 1)
        end
        GameTooltip:AddDoubleLine("Whole warband", F.Format("g", 0, h.warband or h.me), 1, 1, 1, 1, 1, 1)
    elseif h.shared then
        GameTooltip:AddLine("Warband currency: every character shares this amount.", 0.7, 0.82, 0.79, true)
    elseif h.transferable then
        local wc = (h.warband or 0) >= h.need and GOOD or SHORT
        GameTooltip:AddDoubleLine("Warband could bring here", F.Format("c", h.id, h.warband or h.me, h.icon),
            1, 1, 1, wc[1], wc[2], wc[3])
        GameTooltip:AddLine("Transferable: move it from an alt in the currency window. That total allows for "
            .. "the transfer cost.", 0.7, 0.82, 0.79, true)
    elseif h.kind == "c" then
        GameTooltip:AddLine("Each character has their own; it cannot be moved.", 0.7, 0.82, 0.79, true)
    end
    if not h.shared and #h.alts > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Your other characters", 1, 0.82, 0)
        for i, a in ipairs(h.alts) do
            if i > 10 then
                GameTooltip:AddLine(string.format("and %d more", #h.alts - 10), 0.7, 0.82, 0.79)
                break
            end
            local c = a.enough and GOOD or { 0.8, 0.8, 0.8 }
            GameTooltip:AddDoubleLine(ClassName(a.who, a.class) .. (a.live and "" or Ago(a.at)),
                F.Format(h.kind, h.id, a.amount, h.icon) .. (a.enough and "  enough" or ""),
                1, 1, 1, c[1], c[2], c[3])
        end
    elseif not h.shared then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Log in on your other characters once and SquizzHood notes what they hold.",
            0.7, 0.82, 0.79, true)
    end
    GameTooltip:Show()
end

local function CostRow(i)
    local f = tracker
    f.crows = f.crows or {}
    local r = f.crows[i]
    if r then return r end
    r = CreateFrame("Button", nil, f.body)
    r:SetHeight(ROW_H)
    Fill(r, COL.text, "HIGHLIGHT", nil, 0.06):SetAllPoints()
    r.left = Text(r, "body", 13, COL.text)
    r.left:SetPoint("LEFT", 22, 0)
    r.right = Text(r, "bold", 13, COL.text, "RIGHT")
    r.right:SetPoint("RIGHT", -8, 0)
    r.left:SetPoint("RIGHT", r.right, "LEFT", -6, 0)
    ---@type table|nil
    r.hold = nil
    r:SetScript("OnEnter", CostTooltip)
    r:SetScript("OnLeave", GameTooltip_Hide)
    f.crows[i] = r
    return r
end

-- Draws the cost block at y, returns the new y.
local function DrawCosts(groups, y)
    local f = tracker
    for _, r in ipairs(f.crows or {}) do r:Hide() end
    if not Hood.Funds then return y end
    local lines, unknown = Totals(groups)
    if #lines == 0 and unknown == 0 then
        if f.costHead then f.costHead:Hide(); f.costNote:Hide() end
        return y
    end
    if not f.costHead then
        f.costHead = Text(f.body, "body", 12, COL.mutedOn)
        f.costNote = Text(f.body, "body", 12, COL.mutedOn)
        f.costNote:SetWordWrap(true)
        f.costNote:SetJustifyV("TOP")
        f.divider = Fill(f.body, COL.border, "ARTWORK")
        f.divider:SetHeight(1)
    end
    f.divider:ClearAllPoints()
    f.divider:SetPoint("TOPLEFT", f.body, "TOPLEFT", 14, -y)
    f.divider:SetPoint("RIGHT", f.body, "RIGHT", -8, 0)
    f.divider:Show()
    y = y + 6
    f.costHead:ClearAllPoints()
    f.costHead:SetPoint("TOPLEFT", f.body, "TOPLEFT", 14, -y)
    f.costHead:SetText("To buy it all")
    f.costHead:Show()
    y = y + 18
    for i, h in ipairs(lines) do
        local r = CostRow(i)
        r.hold = h
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", f.body, "TOPLEFT", 0, -y)
        r:SetPoint("RIGHT", f.body, "RIGHT")
        local F = Hood.Funds
        r.left:SetText(F.Format(h.kind, h.id, h.need, h.icon) .. (h.kind == "g" and "" or ("  " .. (h.name or ""))))
        local c, have
        if h.me >= h.need then c, have = GOOD, "you have it"
        elseif (h.warband or 0) >= h.need and not h.shared then c, have = CLOSE, "warband has it"
        elseif h.best >= h.need then c, have = CLOSE, "an alt has it"
        else c, have = SHORT, "short " .. F.Format(h.kind, h.id, h.need - math.max(h.me, h.warband or 0)) end
        r.right:SetText(have)
        r.right:SetTextColor(c[1], c[2], c[3])
        r:Show()
        y = y + ROW_H
    end
    -- Who could buy the whole list alone.
    local note
    if #lines > 0 then
        local reps = {}
        if Hood.Reps then
            for _, g in ipairs(groups) do
                for _, it in ipairs(g.items) do
                    local req = Hood.Reps.ForItem(it.itemID, it.decorID)
                    if req and req.need then reps[#reps + 1] = Hood.Reps.Status(req) end
                end
            end
        end
        local me, alts = Hood.Funds.WhoCanPayAll(lines, reps)
        if me then note = "|cff70e0b0You can buy all of it.|r"
        elseif #alts > 0 then
            local names = {}
            for i, a in ipairs(alts) do
                if i > 4 then names[#names + 1] = "+" .. (#alts - 4); break end
                -- Name only: "Name-Realm" broke at the hyphen and the realm
                -- went under the button (user report 2027-01-01). Hovering a
                -- currency line shows the realms.
                names[#names + 1] = ClassName((a.who:match("^[^-]+")) or a.who, a.class)
            end
            note = "Could buy all of it: " .. table.concat(names, ", ")
        else
            note = "No one character can buy all of it."
        end
    end
    if unknown > 0 then
        local u = string.format("Cost not known yet for %d item%s: open the vendor's shop once.",
            unknown, unknown == 1 and "" or "s")
        note = note and (note .. "\n" .. u) or u
    end
    f.costNote:ClearAllPoints()
    f.costNote:SetPoint("TOPLEFT", f.body, "TOPLEFT", 14, -(y + 4))
    f.costNote:SetWidth(TRACK_W - 24)
    f.costNote:SetText(note or "")
    f.costNote:Show()
    -- A freshly set string can report its unwrapped height until the next
    -- frame; draw again once if the measured height moves.
    local h = f.costNote:GetStringHeight()
    if f.noteH ~= h then
        f.noteH = h
        C_Timer.After(0, function()
            if f.costNote:GetStringHeight() ~= f.noteH then Refresh() end
        end)
    end
    y = y + 8 + h
    return y + 6
end

local function DrawTracker()
    local db = D()
    if not db then return end
    local groups = Groups()
    local total = 0
    for _, g in ipairs(groups) do for _, it in ipairs(g.items) do total = total + it.left end end
    if #groups == 0 or db.shopUI.hidden then
        if tracker then tracker:Hide() end
        return
    end
    local f = tracker or BuildTracker()
    f.count:SetText(string.format("%d item%s", total, total == 1 and "" or "s"))
    local collapsed = db.shopUI.collapsed
    f.chev:SetRotation(collapsed and 0 or -math.pi / 2)
    for _, r in ipairs(f.vrows) do r:Hide() end
    for _, r in ipairs(f.irows) do r:Hide() end
    f.pinAll:Hide()
    for _, r in ipairs(f.crows or {}) do r:Hide() end
    if collapsed then
        f.body:Hide()
        f:SetHeight(32)
        f:Show()
        return
    end
    f.body:Show()
    local y, vi, ii, pinnable = 4, 0, 0, 0
    for _, g in ipairs(groups) do
        vi = vi + 1
        local r = VendorRow(vi)
        local v = g.vendor
        r.vendor = v
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", f.body, "TOPLEFT", 0, -y)
        r:SetPoint("RIGHT", f.body, "RIGHT")
        r.name:SetText(v and v.name or "Seller not known")
        local where = v and v.zone or "Zone not known"
        if v and v.during then where = where .. "  \194\183  during " .. v.during end
        r.zone:SetText(where)
        r.pin:SetShown(v ~= nil)
        if v and v.coord then
            r.pin:SetAlpha(1)
            pinnable = pinnable + 1
        else
            r.pin:SetAlpha(0.45)
        end
        local step, left = Routed(v)
        r.pin.text:SetText(step and "Stop" or "Pin")
        local h = 38
        if step then
            r.step:SetText(left > 0
                and string.format("|cffffd100Next|r (%d step%s): %s", left, left == 1 and "" or "s", step.text)
                or ("|cffffd100Route:|r " .. step.text))
            r.step:Show()
            h = 38 + math.ceil(r.step:GetStringHeight()) + 2
        else
            r.step:Hide()
        end
        r:SetHeight(h - 2)
        r:Show()
        y = y + h
        for _, it in ipairs(g.items) do
            ii = ii + 1
            local ir = ItemRow(ii)
            ir.item = it
            ir:ClearAllPoints()
            ir:SetPoint("TOPLEFT", f.body, "TOPLEFT", 0, -y)
            ir:SetPoint("RIGHT", f.body, "RIGHT")
            local icon = it.itemID and C_Item.GetItemIconByID and C_Item.GetItemIconByID(it.itemID)
            ir.icon:SetTexture(icon or 134400)
            -- Not while typing in it: a redraw would throw the digits away.
            if not ir.box:HasFocus() then ir.box:ShowCount() end
            ir.dec:SetUsable(it.left > 1)
            ir.name:SetText(it.name)
            local req = Hood.Reps and Hood.Reps.ForItem(it.itemID, it.decorID)
            local s = req and Hood.Reps.Status(req)
            ir.rep = s
            local h = ROW_H
            if s then
                local line = "Needs " .. Hood.Reps.NeedText(req)
                if s.meMet then line = "|cff70e0b0" .. line .. "  you have it|r"
                elseif s.warband or s.meMet == nil then line = "|cffffd100" .. line .. "|r"
                elseif s.anyAlt then line = "|cffffd100" .. line .. "|r  |cff70e0b0an alt has it|r"
                else line = "|cffff8c7a" .. line .. "|r" end
                ir.req:SetText(line)
                ir.req:Show()
                -- Wraps rather than cutting off (user report 2027-01-01).
                h = ROW_H + math.ceil(ir.req:GetStringHeight()) + 2
            else
                ir.req:Hide()
            end
            ir:SetHeight(h)
            ir:Show()
            y = y + h
        end
        y = y + 6
    end
    y = DrawCosts(groups, y)
    if pinnable > 1 and PinMode() ~= "map" and HasTomTom() then
        f.pinAll:ClearAllPoints()
        f.pinAll:SetPoint("TOPLEFT", f.body, "TOPLEFT", 14, -y)
        f.pinAll:Show()
        y = y + 30
    end
    f.body:SetHeight(y)
    f:SetHeight(32 + y + 4)
    f:Show()
end

function Shop.SetShown(on)
    local db = D()
    if not db then return end
    db.shopUI.hidden = not on or nil
    if not on then Say("shopping list hidden. /sqhood shop shows it again.") end
    Refresh()
end

function Shop.Toggle()
    local db = D()
    if not db then return end
    if not next(db.shopping) then
        Say("your shopping list is empty. Add decor from the Decor tab (/sqhood).")
        return
    end
    Shop.SetShown(db.shopUI.hidden and true or false)
end

-- ============================================================================
-- At the vendor
-- ============================================================================

local panel
local buying        -- { queue = {...}, ticker } while a purchase runs

local function MerchantMatches()
    local db = D()
    if not db or not next(db.shopping) then return {} end
    local byItem = {}
    for decorID in pairs(db.shopping) do
        local itemID = ItemOf(decorID)
        if itemID then byItem[itemID] = decorID end
    end
    local out = {}
    for i = 1, GetMerchantNumItems() or 0 do
        local itemID = GetMerchantItemID(i)
        local decorID = itemID and byItem[itemID]
        if decorID then
            local left = Shop.Remaining(decorID)
            if left > 0 then
                local info = C_MerchantFrame.GetItemInfo(i)
                out[#out + 1] = { index = i, itemID = itemID, decorID = decorID, left = left, info = info,
                    name = Decor.Name(decorID, info and info.name) }
            end
        end
    end
    return out
end

-- What one of merchant item i costs, as a list of { key, amount, tex, name, link, money }.
local function UnitCost(i, info)
    local per = math.max(1, info and info.stackCount or 1)
    local costs = {}
    if info and info.price and info.price > 0 then
        costs[#costs + 1] = { key = "gold", amount = info.price / per, money = true }
    end
    for j = 1, GetMerchantItemCostInfo(i) or 0 do
        local tex, value, link, currencyName = GetMerchantItemCostItem(i, j)
        if value and value > 0 then
            local name = currencyName or (type(link) == "string" and link:match("|h%[(.-)%]|h"))
            costs[#costs + 1] = { key = link or name or tostring(tex), amount = value / per, tex = tex,
                name = name, link = link, currency = currencyName ~= nil }
        end
    end
    return costs
end

local function Holding(c)
    if c.money then return GetMoney() end
    if c.currency and c.link and C_CurrencyInfo.GetCurrencyInfoFromLink then
        local info = C_CurrencyInfo.GetCurrencyInfoFromLink(c.link)
        return info and info.quantity or 0
    end
    if c.link then return C_Item.GetItemCount(c.link, false, false, true) or 0 end
    return 0
end

local function CostString(c, amount)
    if c.money then return GetMoneyString(math.floor(amount + 0.5), true) end
    return string.format("%s |T%s:0|t %s", BreakUpLargeNumbers(math.ceil(amount)), tostring(c.tex or 134400), c.name or "")
end

-- Plan a purchase: how many of each we can afford, what it costs, what's short.
local function Plan(matches)
    local budget, plan, total, short = {}, {}, {}, {}
    for _, m in ipairs(matches) do
        local costs = UnitCost(m.index, m.info)
        local can = m.left
        local avail = m.info and m.info.numAvailable
        if avail and avail >= 0 then can = math.min(can, avail) end
        if m.info and m.info.isPurchasable == false then can = 0 end
        for _, c in ipairs(costs) do
            if budget[c.key] == nil then budget[c.key] = Holding(c) end
            if c.amount > 0 then can = math.min(can, math.floor(budget[c.key] / c.amount + 1e-6)) end
        end
        can = math.max(0, can)
        for _, c in ipairs(costs) do
            budget[c.key] = budget[c.key] - c.amount * can
            local t = total[c.key] or { c = c, amount = 0 }
            total[c.key] = t
            t.amount = t.amount + c.amount * can
        end
        if can > 0 then plan[#plan + 1] = { index = m.index, itemID = m.itemID, n = can, name = m.name } end
        if can < m.left then short[#short + 1] = { name = m.name, missing = m.left - can,
            locked = m.info and m.info.isPurchasable == false } end
    end
    local parts = {}
    for _, t in pairs(total) do if t.amount > 0 then parts[#parts + 1] = CostString(t.c, t.amount) end end
    table.sort(parts)
    return plan, table.concat(parts, ", "), short
end

local function StopBuying(msg)
    if buying and buying.ticker then buying.ticker:Cancel() end
    buying = nil
    if msg then Say("%s", msg) end
end

local function StartBuying(plan)
    local queue = {}
    for _, p in ipairs(plan) do
        local stack = math.max(1, GetMerchantItemMaxStack(p.index) or 1)
        local left = p.n
        while left > 0 do
            local n = math.min(left, stack)
            queue[#queue + 1] = { index = p.index, itemID = p.itemID, n = n }
            left = left - n
        end
    end
    if #queue == 0 then return end
    buying = { queue = queue, bought = 0 }
    local function Step()
        local q = buying and table.remove(buying.queue, 1)
        if not q then StopBuying(); return end
        if not (MerchantFrame and MerchantFrame:IsShown()) or GetMerchantItemID(q.index) ~= q.itemID then
            StopBuying("stopped buying: the shop closed or changed.")
            return
        end
        BuyMerchantItem(q.index, q.n)
        buying.bought = buying.bought + q.n
        if #buying.queue == 0 then
            Say("bought %d item%s from your shopping list.", buying.bought, buying.bought == 1 and "" or "s")
            StopBuying()
        end
    end
    Step()   -- the first batch on the click itself
    if buying then buying.ticker = C_Timer.NewTicker(BUY_INTERVAL, Step) end
end

StaticPopupDialogs["SQUIZZHOOD_BUY_LIST"] = {
    text = "Buy %s from your shopping list for %s?",
    button1 = YES,
    button2 = NO,
    OnAccept = function(_, data) if data then StartBuying(data) end end,
    timeout = 0,
    whileDead = false,
    hideOnEscape = true,
    preferredIndex = 3,
}

local function BuildPanel()
    local p = CreateFrame("Frame", "SquizzHoodMerchantList", MerchantFrame)
    panel = p
    p:SetWidth(250)
    p:SetPoint("TOPLEFT", MerchantFrame, "TOPRIGHT", 6, -20)
    p:SetFrameStrata(MerchantFrame:GetFrameStrata())
    Fill(p, COL.detail, "BACKGROUND", nil, 0.96):SetAllPoints()
    Border(p, COL.border)
    p.title = Text(p, "heading", 18)
    p.title:SetPoint("TOPLEFT", 12, -10)
    p.title:SetText("Shopping list")
    p.sub = Text(p, "body", 12, COL.mutedOn)
    p.sub:SetPoint("TOPLEFT", p.title, "BOTTOMLEFT", 0, -2)
    p.sub:SetText("What this vendor sells from your list")
    p.lines = Text(p, "body", 13, COL.text)
    p.lines:SetPoint("TOPLEFT", p.sub, "BOTTOMLEFT", 0, -10)
    p.lines:SetWidth(226)
    p.lines:SetWordWrap(true)
    p.lines:SetSpacing(3)
    p.lines:SetJustifyV("TOP")
    p.cost = Text(p, "body", 13, COL.mutedOn)
    p.cost:SetPoint("TOPLEFT", p.lines, "BOTTOMLEFT", 0, -10)
    p.cost:SetWidth(226)
    p.cost:SetWordWrap(true)
    p.buy = SmallButton(p, "Buy all", 226, 30, true)
    p.buy.text:SetFontObject(T:Font("bold", 15))
    p.buy:SetPoint("TOPLEFT", p.cost, "BOTTOMLEFT", 0, -10)
    p.buy:SetScript("OnClick", function()
        if buying then return end
        local plan, costText = Plan(MerchantMatches())
        if #plan == 0 then
            Say("nothing on your list here that you can afford right now.")
            return
        end
        local n = 0
        for _, x in ipairs(plan) do n = n + x.n end
        local what = n == 1 and plan[1].name or string.format("%d items", n)
        StaticPopup_Show("SQUIZZHOOD_BUY_LIST", what, costText ~= "" and costText or "nothing", plan)
    end)
    return p
end

local function DrawPanel()
    if not (MerchantFrame and MerchantFrame:IsShown()) then
        if panel then panel:Hide() end
        return
    end
    -- Not on the buyback tab.
    if MerchantFrame.selectedTab and MerchantFrame.selectedTab ~= 1 then
        if panel then panel:Hide() end
        return
    end
    local matches = MerchantMatches()
    if #matches == 0 then
        if panel then panel:Hide() end
        return
    end
    local p = panel or BuildPanel()
    local lines = {}
    for _, m in ipairs(matches) do lines[#lines + 1] = string.format("|cffffbf47%dx|r %s", m.left, m.name) end
    p.lines:SetText(table.concat(lines, "\n"))
    local plan, costText, short = Plan(matches)
    local n = 0
    for _, x in ipairs(plan) do n = n + x.n end
    local cost = n > 0 and ("Cost: " .. costText) or ""
    if #short > 0 then
        local s = {}
        for _, x in ipairs(short) do
            s[#s + 1] = string.format("%s (%d%s)", x.name, x.missing, x.locked and ", not available to you yet" or " short")
        end
        cost = cost .. (cost ~= "" and "\n" or "") .. "|cffff8c7aCan't buy: " .. table.concat(s, ", ") .. "|r"
    end
    p.cost:SetText(cost)
    p.buy.text:SetText(n > 0 and string.format("Buy all (%d)", n) or "Can't afford any")
    p.buy:SetEnabled(n > 0 and not buying)
    p.buy:SetAlpha(n > 0 and 1 or 0.5)
    p:SetHeight(10 + 20 + 16 + 10 + p.lines:GetStringHeight() + 10 + p.cost:GetStringHeight() + 10 + 30 + 12)
    p:Show()
end

-- ============================================================================
-- Refresh and events
-- ============================================================================

local refreshTimer
Refresh = function()
    if refreshTimer then return end
    refreshTimer = C_Timer.NewTimer(0.2, function()
        refreshTimer = nil
        Settle()
        DrawTracker()
        DrawPanel()
    end)
end
Shop.Refresh = Refresh

Hood.OnChange(Refresh)

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:RegisterEvent("LOADING_SCREEN_ENABLED")
ev:RegisterEvent("LOADING_SCREEN_DISABLED")
ev:RegisterEvent("MERCHANT_SHOW")
ev:RegisterEvent("MERCHANT_UPDATE")
ev:RegisterEvent("MERCHANT_CLOSED")
ev:RegisterEvent("BAG_UPDATE_DELAYED")
ev:RegisterEvent("HOUSING_STORAGE_UPDATED")
ev:RegisterEvent("CURRENCY_DISPLAY_UPDATE")
ev:RegisterEvent("PLAYER_MONEY")
ev:SetScript("OnEvent", function(_, event)
    if event == "LOADING_SCREEN_ENABLED" then Unsettle(60); return end
    if event == "PLAYER_ENTERING_WORLD" or event == "LOADING_SCREEN_DISABLED" then
        if event == "LOADING_SCREEN_DISABLED" then settledAt = 0 end
        Unsettle(8)
        C_Timer.After(8.5, function() if Refresh then Refresh() end end)
        return
    end
    if event == "PLAYER_LOGIN" then
        -- The list is account-wide (SquizzHoodDB), so it is on screen on every
        -- character from the moment they log in. The catalog answers owned
        -- counts a little after login, so draw again then; its full read names
        -- the vendor for decor no data file knows (Decor.lua).
        Refresh()
        C_Timer.After(5, Refresh)
        local db = D()
        if db and next(db.shopping) then
            C_Timer.After(16, function()
                if Decor.CatalogState() ~= "ready" then Decor.LoadCatalog() end
            end)
        end
        if MerchantFrame then
            hooksecurefunc("MerchantFrame_Update", Refresh)   -- tab switches
        end
        return
    elseif event == "MERCHANT_SHOW" then
        LearnPosition()
    elseif event == "MERCHANT_CLOSED" then
        if buying then StopBuying("stopped buying: the shop closed.") end
        StaticPopup_Hide("SQUIZZHOOD_BUY_LIST")
    elseif event == "CURRENCY_DISPLAY_UPDATE" or event == "PLAYER_MONEY" then
        if not (MerchantFrame and MerchantFrame:IsShown()) then return end
    end
    Refresh()
end)
