-- Welcome.lua
-- The first-run greeting and the "what changed" note after an update, the
-- same arrangement as Squizzumables' Core/Welcome.lua, drawn in SquizzHood's
-- own look (EndeavourTheme.lua).
--
-- The notes are a short highlight list, not CHANGELOG.txt: an addon cannot
-- read its own text files at runtime, so anything shown in game is duplicated
-- here by hand. A few lines per release; add an entry with every version bump.

local addonName, ns = ...
local Hood = ns.Hood
local T = ns.EndeavourTheme
if not (Hood and T) then return end
local COL = T.colors
local FLAT = T.textures.flat

-- Highlights per version, newest first. Keyed by the .toc Version string.
local RELEASE_NOTES = {
    ["1.5"] = {
        "Decor can be sorted by type, and filtered by type, indoors or outdoors, collected, dyeable, first-time bonus and the game's own tags: click Sort.",
        "Decor that was missing from the Decor tab but is in Blizzard's catalog now shows.",
    },
    ["1.4"] = {
        "Right-click decor in Blizzard's housing windows (storage, catalog, placed decor) to add it to your shopping list.",
        "Every item on the shopping list has arrows to change how many you need, a box to type the number, and a bin to remove it.",
    },
    ["1.3"] = {
        "The shopping list knows the promotional decor vendors: Tuuran in Stormwind, Gabbi in Orgrimmar and Dennia Silvertongue in Silvermoon, with their prices.",
        "Any decor vendor's stock is remembered when you open their shop, wherever they stand.",
        "Waypoints to vendors in Stormwind, Orgrimmar and other old-world zones work again.",
    },
    ["1.2"] = {
        "A player with several characters in your guild is listed once in their neighbourhood, with how many characters they have there. Your own alts are no longer listed as other people.",
        "Friends and guild members are no longer filed under each other's houses when the server answers slowly. Run Scan all once to clear what was misfiled.",
        "Neighbourhoods keep their names after a scan.",
    },
    ["1.1"] = {
        "Shopping list (Kelli's idea): add decor on the Decor tab with how many you want. A small card on screen shows what to buy, from which vendor and where.",
        "Pin a vendor and SquizzHood routes you there: portals, your flight paths and teleports, one step at a time on TomTom or Blizzard's map pin.",
        "Routes use your hearthstones, the Arcantina key and your house teleport, with a button under the arrow to use them.",
        "See what it all costs and whether you can pay: your warband's currencies and which of your alts have enough.",
        "Items that need a reputation you don't have say so, and which of your alts has it.",
        "At the vendor's shop, Buy all buys everything on your list that they sell, in one click.",
    },
    ["1.0"] = {
        "The endeavour running in every neighbourhood your Battle.net friends, guild members and you live in, plus the house finder's public ones, all in one window.",
        "Visit a friend's house or a public neighbourhood in one click.",
        "Decor: every decor item, where it comes from and what it costs, and who is running the endeavour that sells it right now. Keep a wishlist.",
        "Favourites, friend tooltips, chat links, a minimap button and a datatext.",
        "Moving from Squizzumables? Your neighbourhood data has come across.",
    },
}

local function CurrentVersion()
    return (C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(addonName, "Version")) or "?"
end

-- ONE UPDATE NOTE AT A TIME, across all of the Squizz addons.
-- SquizzFrames, Squizzumables, Avatar Continued and SquizzHood each carry a
-- copy of this block; they share the table, so its shape is an interface
-- between them. KEEP IT IDENTICAL to Squizzumables' Core/Welcome.lua.
local NotesQueue = _G.SquizzNotesQueue or { pending = {} }
_G.SquizzNotesQueue = NotesQueue

local function PresentNotes(f, queued)
    local active = NotesQueue.active
    if queued and active and active ~= f and active:IsShown() then
        for _, waiting in ipairs(NotesQueue.pending) do
            if waiting == f then return end
        end
        table.insert(NotesQueue.pending, f)
        return
    end
    NotesQueue.active = f
    f:Show()
    f:Raise()
end

local function OnNotesHidden(f)
    if NotesQueue.active ~= f then return end
    NotesQueue.active = nil
    local nextFrame = table.remove(NotesQueue.pending, 1)
    if nextFrame then
        PresentNotes(nextFrame, false)
    end
end

-- ============================================================================
-- The window
-- ============================================================================

local W, H = 500, 400
local SCENE_H = 120
local BODY_W = W - 40 - 22   -- padding and the scroll bar's gutter

local frame

local function Fill(parent, c, layer, sub, a)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sub)
    t:SetTexture(FLAT)
    t:SetVertexColor(c[1], c[2], c[3], a or 1)
    return t
end

local function Button(parent, label, w, primary)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, 34)
    local c = primary and COL.accent or COL.list
    Fill(b, c):SetAllPoints()
    Fill(b, COL.text, "HIGHLIGHT", nil, primary and 0.18 or 0.08):SetAllPoints()
    local fs = b:CreateFontString(nil, "OVERLAY")
    fs:SetFontObject(T:Font("bold", 16))
    local tc = primary and COL.onAccent or COL.text
    fs:SetTextColor(tc[1], tc[2], tc[3])
    fs:SetPoint("CENTER")
    fs:SetText(label)
    return b
end

local function BuildFrame()
    if frame then return frame end
    frame = CreateFrame("Frame", "SquizzHoodWelcome", UIParent)
    frame:SetSize(W, H)
    frame:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
    frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:SetToplevel(true)
    frame:Hide()
    frame:HookScript("OnHide", OnNotesHidden)
    tinsert(UISpecialFrames, "SquizzHoodWelcome")

    Fill(frame, COL.detail):SetAllPoints()

    -- The village: a band through the houses, as much of the picture's
    -- height as a W x SCENE_H strip shows at its width (1024 x 452 used).
    local tc = T.sceneTexCoord
    local share = (1024 / 452) / (W / SCENE_H)
    local start = 0.33
    local top, bottom = tc[4] * start, tc[4] * math.min(1, start + share)
    for i, key in ipairs({ "sceneBase", "sceneTint" }) do
        local t = frame:CreateTexture(nil, "BACKGROUND", nil, i)
        t:SetTexture(T.textures[key])
        t:SetTexCoord(0, 1, top, bottom)
        t:SetPoint("TOPLEFT")
        t:SetSize(W, SCENE_H)
        if key == "sceneTint" then t:SetVertexColor(COL.accent[1], COL.accent[2], COL.accent[3]) end
    end

    local title = frame:CreateFontString(nil, "OVERLAY")
    title:SetFontObject(T:Font("heading", 28))
    title:SetTextColor(COL.text[1], COL.text[2], COL.text[3])
    title:SetJustifyH("LEFT")
    title:SetPoint("TOPLEFT", 20, -(SCENE_H + 14))
    title:SetWidth(W - 40)
    frame.title = title

    local scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -12)
    scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -22 - 20, 62)
    frame.scroll = scroll
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(BODY_W, 1)
    scroll:SetScrollChild(content)
    frame.content = content
    local body = content:CreateFontString(nil, "OVERLAY")
    body:SetFontObject(T:Font("body", 16))
    body:SetTextColor(COL.mutedOn[1], COL.mutedOn[2], COL.mutedOn[3])
    body:SetPoint("TOPLEFT")
    body:SetWidth(BODY_W)
    body:SetJustifyH("LEFT")
    body:SetJustifyV("TOP")
    body:SetSpacing(4)
    frame.body = body

    local open = Button(frame, "Open SquizzHood", 170, true)
    open:SetPoint("BOTTOMLEFT", 20, 16)
    open:SetScript("OnClick", function()
        frame:Hide()
        if Hood.ToggleWindow and not (_G.SquizzHoodWindow and _G.SquizzHoodWindow:IsShown()) then Hood.ToggleWindow() end
    end)
    local close = Button(frame, "Close", 100, false)
    close:SetPoint("BOTTOMRIGHT", -20, 16)
    close:SetScript("OnClick", function() frame:Hide() end)
    return frame
end

local function Show(titleText, bodyText, queued)
    local f = BuildFrame()
    f.title:SetText(titleText)
    f.body:SetText(bodyText)
    -- Sized after SetText, so the height is the wrapped one.
    f.content:SetHeight(math.max(1, f.body:GetStringHeight() + 4))
    f.scroll:SetVerticalScroll(0)
    PresentNotes(f, queued)
end

local function ShowFirstRun(queued)
    Show("Welcome to SquizzHood",
        "Your housing companion. SquizzHood finds the neighbourhoods your Battle.net friends, guild "
     .. "members and you live in, plus the house finder's public ones, and reads the endeavour each "
     .. "one is running.\n\n"
     .. "Open it and press Scan all: it asks the game about one person at a time, so a big friends "
     .. "list takes a minute or two. After that, Visit takes you to any of them in one click, and "
     .. "the Decor tab shows where every decor item comes from.\n\n"
     .. "Open it any time with the minimap button or /sqhood. /sqhood help lists the rest.", queued)
end

local function ShowUpdated(version, queued)
    local notes = RELEASE_NOTES[version]
    local body = "SquizzHood has been updated to " .. version .. ".\n\n"
    if notes then
        for _, line in ipairs(notes) do body = body .. "- " .. line .. "\n" end
        body = body .. "\nThe full changelog is in CHANGELOG.txt in the addon folder."
    else
        body = body .. "See CHANGELOG.txt in the addon folder for what changed."
    end
    Show("SquizzHood updated", body, queued)
end

-- Its own key straight on SquizzHoodDB; /sqhood wipe keeps it, so wiping the
-- neighbourhood data does not greet you again.
local function CheckVersion()
    local db = SquizzHoodDB
    if type(db) ~= "table" then return end
    local version = CurrentVersion()
    local seen = db.lastSeenVersion
    if seen == nil then
        ShowFirstRun(true)
    elseif seen ~= version then
        ShowUpdated(version, true)
    end
    db.lastSeenVersion = version
end

local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", function()
    C_Timer.After(4, CheckVersion)
end)

-- /sqhood notes and /sqhood welcome.
function Hood.ShowReleaseNotes() ShowUpdated(CurrentVersion()) end
function Hood.ShowWelcome() ShowFirstRun() end
