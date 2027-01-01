-- Hand-written additions to Data/VendorData.lua, which is GENERATED (do not
-- edit that one). Loaded right after it, and merged into ns.VendorData so
-- every reader (Shopping, ShoppingFunds, Routing) sees one table.
--
-- For vendors AllTheThings has no stock for: the promotional decor
-- resupply vendors, who sell more copies of a promotion's decor to anyone who
-- got it while the promotion ran. ATT lists Tuuran and Gabbi with a position
-- only, and leaves the Zillow decor out of Dennia's stock. Only items known
-- to be on sale go in here; the shop also learns stock when it is opened
-- (Shopping.lua, shopStock), which covers the rest.
--
-- faction: [npcID] = "Alliance" | "Horde" -- the other faction is never told
-- to go there.

local _, ns = ...
local VD = ns.VendorData
if not VD then return end
VD.faction = VD.faction or {}

local PROMO_GOLD = 5000000   -- 500g, in copper

local extras = {
    vendors = {
        [261231] = { "Tuuran", { 84, 48.5, 58.8 } },    -- Stormwind City
        [261262] = { "Gabbi", { 85, 48.4, 81.0 } },     -- Orgrimmar
        -- [256828] Dennia Silvertongue is in VendorData (Silvermoon City).
    },
    faction = {
        [261231] = "Alliance",
        [261262] = "Horde",
    },
    items = {
        [264397] = { 261231, 261262, 256828 },   -- Simply Adorned Vase and Flowers (Zillow)
    },
    costs = {
        [261231] = { [264397] = { "g", 0, PROMO_GOLD } },
        [261262] = { [264397] = { "g", 0, PROMO_GOLD } },
        [256828] = { [264397] = { "g", 0, PROMO_GOLD } },
    },
}

for id, v in pairs(extras.vendors) do
    if not VD.vendors[id] then VD.vendors[id] = v end
end
for id, f in pairs(extras.faction) do VD.faction[id] = f end
for itemID, npcs in pairs(extras.items) do
    local list = VD.items[itemID] or {}
    VD.items[itemID] = list
    for _, id in ipairs(npcs) do
        local have = false
        for _, x in ipairs(list) do if x == id then have = true end end
        if not have then list[#list + 1] = id end
    end
end
VD.costs = VD.costs or {}
for id, byItem in pairs(extras.costs) do
    VD.costs[id] = VD.costs[id] or {}
    for itemID, c in pairs(byItem) do
        if not VD.costs[id][itemID] then VD.costs[id][itemID] = c end
    end
end
