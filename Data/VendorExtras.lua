-- Hand-written additions to Data/VendorData.lua, which is GENERATED (do not
-- edit that one). Loaded right after it, and merged into ns.VendorData so
-- every reader (Shopping, ShoppingFunds, Routing) sees one table.
--
-- For vendors AllTheThings has no stock for: the promotional decor
-- resupply vendors, who sell more copies of a promotion's decor to anyone who
-- got it while the promotion ran. ATT lists Tuuran and Gabbi with a position
-- only, and leaves most of the promotional decor out of Dennia's stock.
-- The stock list (names, gold prices, which of the three sell it) is from a
-- list the user supplied (2027-01-02), item IDs matched by name in ATT. The
-- shop also learns stock when it is opened (Shopping.lua, shopStock), and a
-- cost seen at the shop beats these.
--
-- faction: [npcID] = "Alliance" | "Horde" -- the other faction is never told
-- to go there.

local _, ns = ...
local VD = ns.VendorData
if not VD then return end
VD.faction = VD.faction or {}
VD.costs = VD.costs or {}

local TUURAN, GABBI, DENNIA_ID = 261231, 261262, 256828

local vendors = {
    [TUURAN] = { "Tuuran", { 84, 48.5, 58.8 } },    -- Stormwind City
    [GABBI] = { "Gabbi", { 85, 48.4, 81.0 } },      -- Orgrimmar
    -- Dennia Silvertongue is in VendorData (Silvermoon City).
}
VD.faction[TUURAN] = "Alliance"
VD.faction[GABBI] = "Horde"

local ALL = { TUURAN, GABBI, DENNIA_ID }
local DENNIA = { DENNIA_ID }

-- { itemID, gold, sold by }
local PROMO = {
    { 264283,  1000, ALL    },   -- Backboard and Hoop Playset
    { 268340,  5000, ALL    },   -- Zephras Drapery
    { 280554,   500, ALL    },   -- Boardcraft Forsaken Figurine
    { 281107,   500, ALL    },   -- BlizzCon Doormat
    { 264282,   750, ALL    },   -- Bluebird's Golden Cage
    { 280556,   500, ALL    },   -- Boardcraft Human Figurine
    { 263383,   250, ALL    },   -- Corked Bottle of Liquid Mystery
    { 285216,  1000, ALL    },   -- Shifty Chest
    { 274736,  5000, ALL    },   -- Framed Alliance Pride
    { 274734,  5000, ALL    },   -- Framed Horde Pride
    { 268722,   500, ALL    },   -- Handmade Shen'dorei Pillow
    { 259055,  1000, ALL    },   -- Hatred's Wolfpelt Rug
    { 260785,  1500, ALL    },   -- Miniature Replica Dark Portal
    { 264396,   500, ALL    },   -- Naturally Elegant Doormat
    { 259046,  1000, ALL    },   -- Paw Pal Bed
    { 259045,  1000, ALL    },   -- Paw Pal Bed and Blanket
    { 264275,  1000, ALL    },   -- Paw Pal Dog House Durotar Roof
    { 259094,  1000, ALL    },   -- Paw Pal Dog House Elwynn Roof
    { 264276,  1000, ALL    },   -- Paw Pal Dog House Eversong Roof
    { 259093,  1000, ALL    },   -- Paw Pal Dog House Frame
    { 264277,  1000, ALL    },   -- Paw Pal Dog House Shadowglen Roof
    { 259044,   500, ALL    },   -- Paw Pal Water Dish
    { 276873,  1000, ALL    },   -- Perch of the Dawnfire Phoenix
    { 259056,  1000, ALL    },   -- Prime Evil's Chest
    { 264281,   500, ALL    },   -- Preserved Gift of Gilneas
    { 274731,  5000, ALL    },   -- Prized Orb of Azeroth
    { 268337,  5000, ALL    },   -- Windwell
    { 259059,   250, ALL    },   -- Sanctuary Chess Dark Bishop
    { 259064,   250, ALL    },   -- Sanctuary Chess Dark King
    { 259063,   250, ALL    },   -- Sanctuary Chess Dark Knight
    { 259062,   250, ALL    },   -- Sanctuary Chess Dark Pawn
    { 259061,   250, ALL    },   -- Sanctuary Chess Dark Queen
    { 259060,   250, ALL    },   -- Sanctuary Chess Dark Rook
    { 259065,   250, ALL    },   -- Sanctuary Chess Light Bishop
    { 259070,   250, ALL    },   -- Sanctuary Chess Light King
    { 259069,   250, ALL    },   -- Sanctuary Chess Light Knight
    { 259068,   250, ALL    },   -- Sanctuary Chess Light Pawn
    { 259067,   250, ALL    },   -- Sanctuary Chess Light Queen
    { 259066,   250, ALL    },   -- Sanctuary Chess Light Rook
    { 259058,  1000, ALL    },   -- Sanctuary's Chess Board
    { 259057,  1000, ALL    },   -- Sanctuary's Chess Match
    { 256764,   500, ALL    },   -- Sanctuary's Horadric Cube
    { 268338,   500, ALL    },   -- Windshaper's Chimes
    { 264280,   250, ALL    },   -- Short Corked Bottle of Liquid Mystery
    { 264397,   500, ALL    },   -- Simply Adorned Vase and Flowers
    { 264278,   500, ALL    },   -- Sturdy Portable Ice Chest
    { 264279,   250, ALL    },   -- Tall Corked Bottle of Liquid Mystery
    { 268339,  2000, ALL    },   -- Shen'dorei Standard
    { 263301,   500, ALL    },   -- Cuddly Green Grrgle
    { 263299,   500, ALL    },   -- Cuddly Horde Red Grrgle
    { 263298,   500, ALL    },   -- Cuddly Alliance Blue Grrgle
    { 265545,   500, ALL    },   -- Cuddly Void Grrgle
    { 263241,   500, DENNIA },   -- Cuddly Seafoam Grrgle
    { 263294,   500, ALL    },   -- Cuddly Gold-Colored Grrgle
    { 263303,   500, ALL    },   -- Cuddly Blue Grrgle
    { 265394,   500, ALL    },   -- Cuddly Pearl Grrgle
    { 265389,   500, ALL    },   -- Cuddly Cotton Candy Grrgle
    { 252668,  5000, DENNIA },   -- "The Harbinger" Painting
    { 252666,  5000, DENNIA },   -- "The High Exarch" Painting
    { 252667,  5000, DENNIA },   -- "The Ranger of the Void" Painting
    { 252669,  5000, DENNIA },   -- "The Redeemer" Painting
    { 244668, 15000, DENNIA },   -- Light-Infused Fountain
    { 246414, 15000, DENNIA },   -- Light-Infused Rotunda
    { 245939, 15000, DENNIA },   -- Void-Corrupted Fountain
    { 248809, 15000, DENNIA },   -- Void-Corrupted Rotunda
}

for id, v in pairs(vendors) do
    if not VD.vendors[id] then VD.vendors[id] = v end
end
for _, row in ipairs(PROMO) do
    local itemID, gold, sellers = row[1], row[2], row[3]
    local list = VD.items[itemID] or {}
    VD.items[itemID] = list
    for _, id in ipairs(sellers) do
        local have = false
        for _, x in ipairs(list) do if x == id then have = true end end
        if not have then list[#list + 1] = id end
        VD.costs[id] = VD.costs[id] or {}
        if not VD.costs[id][itemID] then VD.costs[id][itemID] = { "g", 0, gold * 10000 } end
    end
end
