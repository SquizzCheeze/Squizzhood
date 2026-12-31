-- Routing.lua
-- The quickest way to a vendor: portals, the flight paths you know, and
-- teleports you have used, one step at a time, with the arrow (TomTom or
-- Blizzard's map pin) on the next step.
--
-- Blizzard's own routing (C_Navigation) covers only quests, so this is ours.
-- The graph:
--   * PORTALS: Data/PortalData.lua, the client's travel graph (the tables
--     Blizzard's quest routing reads), with each step's PlayerCondition
--     evaluated here: faction, race, class, quests, spells (mage portals),
--     auras, achievements. Kinds we cannot evaluate count as "allowed".
--   * FLIGHT PATHS: C_TaxiMap.GetTaxiNodesForMap on every continent, the
--     ones you have discovered only; any two on one continent link.
--   * TRAVEL: between any two points in the same world (instance), timed by
--     distance at your mount's rough speed.
--   * LEARNED (SquizzHoodDB.travel): every time you are moved a long way at
--     once, where from and where to. After a spell (hearthstone, a mage
--     teleport, a toy) it is a teleport usable from anywhere while the spell
--     is ready; otherwise a portal at that spot. A learned portal near a
--     data portal also moves that portal to where you really stood, so a
--     wrong position in the data mends itself.
--
-- Positions are world coordinates (yards) per instance, converted to and
-- from map coordinates with C_Map.GetWorldPosFromMapPos/GetMapPosFromWorldPos.

local addonName, ns = ...
local Hood = ns.Hood
if not (Hood and Hood.Available and Hood.Available()) then return end
---@type any
local PD = ns.PortalData
if not PD then return end

local Route = {}
local PREFIX = "|cff33cc99SquizzHood:|r "
local function Say(fmt, ...) print(PREFIX .. string.format(fmt, ...)) end
Hood.Route = Route

local function D()
    local db = Hood.DB()
    if not db then return nil end
    db.travel = db.travel or {}
    local t = db.travel
    t.spells = t.spells or {}     -- [spellID] = { inst, x, y, name, at }
    t.portals = t.portals or {}   -- { { fi, fx, fy, ti, tx, ty, at } }
    t.fix = t.fix or {}           -- [nodeID] = { x, y }: where you really took it
    return db
end

local band, rshift = bit.band, bit.rshift

-- IsPlayerSpell is deprecated; this is what it calls.
local function Known(id) return C_SpellBook.IsSpellKnown(id, Enum.SpellBookSpellBank.Player) end

-- ============================================================================
-- Who may use a step (PlayerCondition / ModifierTree from the data)
-- ============================================================================

local condMemo, treeMemo
local race, classID, level, faction

local function Fresh()
    condMemo, treeMemo = {}, {}
    race = select(3, UnitRace("player"))
    classID = select(3, UnitClass("player"))
    level = UnitLevel("player")
    faction = UnitFactionGroup("player")
end

local function HasAura(id)
    local ok, a = pcall(C_UnitAuras.GetPlayerAuraBySpellID, id)
    return ok and a ~= nil
end

local function QuestDone(id) return C_QuestLog.IsQuestFlaggedCompleted(id) end
local function OnQuest(id) return C_QuestLog.IsOnQuest(id) end
local function Knows(id) return Known(id) end
local function Achieved(id)
    local ok, _, _, _, done = pcall(GetAchievementInfo, id)
    return ok and done or false
end

-- The client's list logic: per slot an optional negation (bit 16+i), and
-- between slots AND (1) or OR (2) from two bits each. Empty slots read true.
local function Logic(list, test)
    local logic = list[1]
    local res = {}
    for i = 1, 4 do
        local id = list[i + 1]
        local r = (not id or id == 0) and true or (test(id) and true or false)
        if band(rshift(logic, 16 + i - 1), 1) == 1 then r = not r end
        res[i] = r
    end
    local out = res[1]
    for i = 2, 4 do
        local op = band(rshift(logic, 2 * (i - 2)), 3)
        if op == 1 then out = out and res[i] elseif op == 2 then out = out or res[i] end
    end
    return out
end

local Cond, Tree

-- One leaf: true / false, or nil for a kind we cannot read (then allowed).
local function Leaf(kind, asset)
    if kind == 2 then return Cond(asset)
    elseif kind == 8 then return HasAura(asset)
    elseif kind == 25 then return race == asset
    elseif kind == 26 then return classID == asset
    elseif kind == 73 then return Tree(asset)
    elseif kind == 84 then return QuestDone(asset)
    elseif kind == 86 then return Achieved(asset)
    elseif kind == 110 then return OnQuest(asset)
    elseif kind == 116 then return (asset == 0 and faction == "Horde") or (asset == 1 and faction == "Alliance")
    end
    return nil
end

Tree = function(id)
    if treeMemo[id] ~= nil then return treeMemo[id] end
    treeMemo[id] = true   -- a loop reads as allowed
    local t = PD.trees[id]
    local r = true
    if t then
        local op, amount = t[1], t[2]
        if op == 2 or op == 3 then
            local v = Leaf(t[3], t[4])
            if v == nil then r = true elseif op == 2 then r = v else r = not v end
        elseif op == 4 or op == 8 then
            local n, kids = 0, 0
            for i = 6, #t do
                kids = kids + 1
                if Tree(t[i]) then n = n + 1 end
            end
            if op == 4 then r = n == kids else r = n >= math.max(1, amount) end
        end
    end
    treeMemo[id] = r
    return r
end

Cond = function(id)
    if not id or id == 0 then return true end
    if condMemo[id] ~= nil then return condMemo[id] end
    condMemo[id] = true
    local c = PD.conds[id]
    local r = true
    if c then
        if c.race then
            local found = false
            for _, x in ipairs(c.race) do if x == race then found = true; break end end
            r = found
        end
        if r and c.class then r = band(c.class, bit.lshift(1, classID - 1)) ~= 0 end
        if r and c.minLevel then r = level >= c.minLevel end
        if r and c.quests then r = Logic(c.quests, QuestDone) end
        if r and c.onQuests then r = Logic(c.onQuests, OnQuest) end
        if r and c.spells then r = Logic(c.spells, Knows) end
        if r and c.auras then r = Logic(c.auras, HasAura) end
        if r and c.ach then r = Logic(c.ach, Achieved) end
        if r and c.tree then r = Tree(c.tree) end
    end
    condMemo[id] = r
    return r
end

-- ============================================================================
-- Coordinates
-- ============================================================================

local swap   -- nil = not checked yet; true when worldPos.x is the data's Y

local function V(x, y) return CreateVector2D(x, y) end

-- Orgrimmar's portal room is a fixed point to check the axis order against.
local function CheckAxes()
    if swap ~= nil then return end
    swap = false
    local n = PD.nodes[437]
    if not n then return end
    local ok, map = pcall(C_Map.GetMapPosFromWorldPos, n[2], V(n[3], n[4]))
    local want = C_Map.GetMapInfo(85)
    local got = ok and map and C_Map.GetMapInfo(map)
    if not (want and got and got.name == want.name) then
        local ok2, map2 = pcall(C_Map.GetMapPosFromWorldPos, n[2], V(n[4], n[3]))
        local got2 = ok2 and map2 and C_Map.GetMapInfo(map2)
        if got2 and got2.name == want.name then swap = true end
    end
end

--- world (instance, x, y) -> uiMapID, x, y (0..100), or nil.
local function ToMap(inst, wx, wy)
    CheckAxes()
    local v = swap and V(wy, wx) or V(wx, wy)
    local ok, map, pos = pcall(C_Map.GetMapPosFromWorldPos, inst, v)
    if not (ok and map and pos) then return nil end
    return map, pos.x * 100, pos.y * 100
end
Route.ToMap = ToMap

--- uiMapID, x, y (0..100) -> instance, world x, world y, or nil.
local function ToWorld(map, x, y)
    CheckAxes()
    local ok, inst, w = pcall(C_Map.GetWorldPosFromMapPos, map, V(x / 100, y / 100))
    if not (ok and inst and w) then return nil end
    if swap then return inst, w.y, w.x end
    return inst, w.x, w.y
end

local function PlayerWorld()
    local map = C_Map.GetBestMapForUnit("player")
    if not map then return nil end
    local ok, pos = pcall(C_Map.GetPlayerMapPosition, map, "player")
    if not (ok and pos) then return nil end
    local x, y = pos:GetXY()
    if not x or (x == 0 and y == 0) then return nil end
    return ToWorld(map, x * 100, y * 100)
end
Route.PlayerWorld = PlayerWorld

local function Dist(ax, ay, bx, by)
    local dx, dy = ax - bx, ay - by
    return math.sqrt(dx * dx + dy * dy)
end

-- ============================================================================
-- Speeds (rough, in yards a second)
-- ============================================================================

local function TravelSpeed()
    if Known(90265) or Known(34090) or Known(376777) then return 30 end   -- can fly
    if Known(33391) or Known(33388) then return 14 end                            -- can ride
    return 7
end
local TAXI_SPEED, TAXI_WIND, TAXI_WAIT = 28, 1.25, 15

-- ============================================================================
-- Flight paths you know
-- ============================================================================

local function KnownFlightPaths()
    local out, seen = {}, {}
    if not (C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap and C_Map.GetMapChildrenInfo) then return out end
    local mine = faction == "Horde" and Enum.FlightPathFaction and Enum.FlightPathFaction.Horde
        or faction == "Alliance" and Enum.FlightPathFaction and Enum.FlightPathFaction.Alliance
    local conts = C_Map.GetMapChildrenInfo(946, Enum.UIMapType.Continent, true) or {}
    for _, c in ipairs(conts) do
        local ok, nodes = pcall(C_TaxiMap.GetTaxiNodesForMap, c.mapID)
        for _, n in ipairs(ok and nodes or {}) do
            local fac = n.faction
            local neutral = Enum.FlightPathFaction and fac == Enum.FlightPathFaction.Neutral
            if not n.isUndiscovered and not seen[n.nodeID] and (neutral or not mine or fac == mine) then
                local inst, wx, wy = ToWorld(c.mapID, n.position.x * 100, n.position.y * 100)
                if inst then
                    seen[n.nodeID] = true
                    out[#out + 1] = { inst = inst, x = wx, y = wy, name = n.name }
                end
            end
        end
    end
    return out
end

-- ============================================================================
-- The graph, and the quickest way through it
-- ============================================================================

local SPELL_COST = 20   -- cast and loading screen

local function SpellReady(id)
    local ok, cd = pcall(C_Spell.GetSpellCooldown, id)
    if not ok or type(cd) ~= "table" then return true end
    if issecretvalue and (issecretvalue(cd.startTime) or issecretvalue(cd.duration)) then return true end
    local ok2, ready = pcall(function()
        return (cd.startTime or 0) == 0 or (cd.startTime + (cd.duration or 0) - GetTime()) < 30
    end)
    return not ok2 or ready
end

local function SpellUsable(id)
    if id == 8690 then return C_Item.GetItemCount(6948) > 0 and SpellReady(id) end   -- Hearthstone
    return Known(id) and SpellReady(id)
end

local function Build(goal)
    Fresh()
    local db = D()
    local fix = db and db.travel.fix or {}
    local verts, byInst = {}, {}
    local function Add(v)
        verts[#verts + 1] = v
        v.i = #verts
        if v.inst then
            byInst[v.inst] = byInst[v.inst] or {}
            table.insert(byInst[v.inst], v)
        end
        return v
    end
    local sInst, sx, sy = PlayerWorld()
    if not sInst then return nil, "no position" end
    local S = Add({ kind = "start", inst = sInst, x = sx, y = sy, out = {} })
    local G = Add({ kind = "goal", inst = goal.inst, x = goal.x, y = goal.y, out = {}, name = goal.name })

    -- Data portals.
    local nodeV = {}
    for id, n in pairs(PD.nodes) do
        if Cond(n[5]) then
            if n[1] == 11 then
                nodeV[id] = { kind = "cast", id = id, text = n[6], out = {} }   -- not placed
            else
                local f = fix[id]
                nodeV[id] = Add({ kind = "node", id = id, type = n[1], inst = n[2],
                    x = f and f[1] or n[3], y = f and f[2] or n[4], text = n[6], out = {} })
            end
        end
    end
    local E = PD.edges
    for i = 1, #E, 4 do
        local a, b = nodeV[E[i]], nodeV[E[i + 1]]
        if a and b and b.i and Cond(E[i + 3]) then
            local cost = math.max(5, E[i + 2])
            if a.kind == "cast" then
                -- A portal you cast leaves from wherever you are.
                table.insert(S.out, { to = b, cost = cost + SPELL_COST, step = { text = a.text, spell = true } })
            else
                table.insert(a.out, { to = b, cost = cost, step = { text = a.text, at = a } })
            end
        end
    end

    -- Learned teleports and portals.
    if db then
        for spellID, t in pairs(db.travel.spells) do
            if SpellUsable(spellID) then
                local to = Add({ kind = "arrive", inst = t[1], x = t[2], y = t[3], out = {} })
                local name = C_Spell.GetSpellName(spellID) or t[4] or "a teleport"
                table.insert(S.out, { to = to, cost = SPELL_COST, step = { text = "Use " .. name, spell = true } })
            end
        end
        for _, p in ipairs(db.travel.portals) do
            local from = Add({ kind = "learned", inst = p[1], x = p[2], y = p[3], out = {} })
            local to = Add({ kind = "arrive", inst = p[4], x = p[5], y = p[6], out = {} })
            table.insert(from.out, { to = to, cost = 30,
                step = { text = "Take the portal here (one you used before)", at = from } })
        end
    end

    -- Flight paths.
    local fps = KnownFlightPaths()
    local fpV = {}
    for _, f in ipairs(fps) do
        fpV[#fpV + 1] = Add({ kind = "taxi", inst = f.inst, x = f.x, y = f.y, name = f.name, out = {} })
    end
    return verts, byInst, S, G, TravelSpeed()
end

--- The quickest steps from here to goal {inst, x, y, name}, or nil, why.
local function Plan(goal)
    local verts, byInst, S, G, speed = Build(goal)
    if not verts then return nil, byInst end
    local INF = math.huge
    local dist, prev, via, done = {}, {}, {}, {}
    for i = 1, #verts do dist[i] = INF end
    dist[S.i] = 0
    while true do
        local u, best = nil, INF
        for i = 1, #verts do
            if not done[i] and dist[i] < best then u, best = i, dist[i] end
        end
        if not u or u == G.i then break end
        done[u] = true
        local uv = verts[u]
        local function Relax(v, cost, step)
            if not done[v.i] and best + cost < dist[v.i] then
                dist[v.i], prev[v.i], via[v.i] = best + cost, u, step
            end
        end
        for _, e in ipairs(uv.out) do Relax(e.to, e.cost, e.step) end
        -- Travel within one world. Arrival-only nodes are not worth walking to.
        if uv.inst then
            for _, v in ipairs(byInst[uv.inst] or {}) do
                if v ~= uv and not (v.kind == "node" and v.type == 2) and v.kind ~= "arrive" then
                    local d = Dist(uv.x, uv.y, v.x, v.y)
                    if uv.kind == "taxi" and v.kind == "taxi" then
                        local tc = d * TAXI_WIND / TAXI_SPEED + TAXI_WAIT
                        if tc < d / speed then
                            Relax(v, tc, { text = "Fly from " .. uv.name .. " to " .. v.name, at = uv, taxi = true })
                        else
                            Relax(v, d / speed)
                        end
                    else
                        Relax(v, d / speed)
                    end
                end
            end
        end
    end
    if dist[G.i] == INF then return nil, "no route" end
    -- Back from the goal: keep the steps that take a portal, a flight or a
    -- spell, and the points on the way (type 0, "Exit the Wizard's Sanctum").
    local steps, i = {}, G.i
    while prev[i] do
        local v = verts[i]
        local step = via[i]
        if step then
            table.insert(steps, 1, step)
        elseif v.kind == "node" and v.type == 0 then
            table.insert(steps, 1, { text = v.text, at = v })
        end
        i = prev[i]
    end
    table.insert(steps, { text = "Go to " .. (goal.name or "the vendor"), at = G, final = true })
    return steps, dist[G.i]
end

-- ============================================================================
-- Following a route
-- ============================================================================

local active   -- { vendor, goal = {inst,x,y,name}, steps, at }
local tomtomUID

local function ClearArrow()
    if tomtomUID and _G.TomTom and _G.TomTom.RemoveWaypoint then pcall(_G.TomTom.RemoveWaypoint, _G.TomTom, tomtomUID) end
    tomtomUID = nil
end

local function PointArrow(step, quiet)
    local at = step.at
    if not at then ClearArrow(); return end
    local map, x, y = ToMap(at.inst, at.x, at.y)
    if not map then return end
    ClearArrow()
    tomtomUID = Hood.Shop.PinPoint(map, x, y, step.text, quiet)
end

local function Redraw() if Hood.Shop and Hood.Shop.Refresh then Hood.Shop.Refresh() end end

local Replan
local function RetrySoon()
    if not active or active.retrying then return end
    active.retrying = true
    C_Timer.After(3, function()
        if active then active.retrying = nil; Replan(true) end
    end)
end

Replan = function(quiet)
    if not active then return end
    if InCombatLockdown() then return end   -- PLAYER_REGEN_ENABLED replans
    local steps, why = Plan(active.goal)
    if not steps then
        -- Right after a portal or loading screen the game has no position for
        -- you for a moment. That used to end the route (user report
        -- 2027-01-01); now it keeps the route and tries again.
        if why == "no position" then
            active.steps = nil
            RetrySoon()
            Redraw()
            return
        end
        -- No way out that SquizzHood knows of, as in the Arcantina, whose exit
        -- portal is not in the game's travel data (user report 2027-01-01).
        -- Keep the route: going through any portal replans from where you
        -- come out, and learns that portal for next time.
        if not active.stuck and not quiet then
            Say("no way from here that I know of. Take a portal out and the route carries on from where you arrive.")
        end
        active.stuck = true
        active.steps = nil
        ClearArrow()
        Redraw()
        return
    end
    active.stuck = nil
    local first = steps[1]
    local same = active.steps and active.steps[1] and active.steps[1].text == first.text
    active.steps = steps
    if not same then
        PointArrow(first, true)
        if not quiet and #steps > 1 then Say("route: %s.", first.text) end
    end
    Redraw()
end

--- Route to vendor v (a Shop.VendorsFor entry with coord). false if it can't.
function Route.Start(v, quiet)
    if not (v and v.coord) then return false end
    local inst, wx, wy = ToWorld(v.coord[1], v.coord[2], v.coord[3])
    if not inst then return false end
    active = { vendor = v, goal = { inst = inst, x = wx, y = wy, name = v.name } }
    Replan(quiet)
    return active ~= nil
end

function Route.Stop()
    active = nil
    ClearArrow()
    Redraw()
end

--- The vendor being routed to, its next step, and how many steps remain.
function Route.Active()
    if not active then return nil end
    if not active.steps then
        return active.vendor, { text = active.stuck and "no known way from here: take a portal out and the route picks up"
            or "working out the route from here..." }, 0
    end
    return active.vendor, active.steps[1], #active.steps
end

-- Close to the next step's spot: done with it (the last one: arrived).
local function Near()
    if not (active and active.steps) then return end
    local step = active.steps[1]
    if not (step and step.at) then return end
    local inst, x, y = PlayerWorld()
    if not inst or inst ~= step.at.inst then return end
    if Dist(x, y, step.at.x, step.at.y) < (step.final and 25 or 15) then
        if step.final then
            Say("you're at %s.", active.vendor.name or "the vendor")
            Route.Stop()
        elseif not (step.taxi or step.spell or (step.at.kind == "node" and step.at.type == 1)
            or step.at.kind == "learned") then
            -- A point on the way ("Exit the Wizard's Sanctum"): on to the next.
            table.remove(active.steps, 1)
            if active.steps[1] then PointArrow(active.steps[1], true) end
            Redraw()
        elseif not active.waiting then
            -- Standing at a portal or flight master: the next step shows once
            -- you have taken it (a jump or a zone change replans).
            active.waiting = true
        end
    end
end

-- ============================================================================
-- Learning: being moved a long way at once
-- ============================================================================

local last              -- { inst, x, y, t }
local lastSpell         -- { id, t }
local skipUntil = 0     -- after a summon, death or taxi

local function NearestNode(inst, x, y, types, within)
    local best, bd
    for id, n in pairs(PD.nodes) do
        if n[2] == inst and types[n[1]] then
            local d = Dist(x, y, n[3], n[4])
            if d < within and (not bd or d < bd) then best, bd = id, d end
        end
    end
    return best
end

local function Learn(from, to)
    local db = D()
    if not db then return end
    local now = time()
    if lastSpell and GetTime() - lastSpell.t < 20 then
        local name = C_Spell.GetSpellName(lastSpell.id)
        db.travel.spells[lastSpell.id] = { to.inst, to.x, to.y, name, now }
        lastSpell = nil
        return
    end
    -- A portal at "from". Mend a data portal close by.
    local nodeID = NearestNode(from.inst, from.x, from.y, { [0] = true, [1] = true }, 80)
    if nodeID then
        db.travel.fix[nodeID] = { from.x, from.y }
        return
    end
    for _, p in ipairs(db.travel.portals) do
        if p[1] == from.inst and Dist(p[2], p[3], from.x, from.y) < 40 then
            p[4], p[5], p[6], p[7] = to.inst, to.x, to.y, now
            return
        end
    end
    table.insert(db.travel.portals, { from.inst, from.x, from.y, to.inst, to.x, to.y, now })
end

local function Sample()
    if UnitOnTaxi("player") or UnitIsDeadOrGhost("player") then
        skipUntil = GetTime() + 5
        last = nil
        return
    end
    local inst, x, y = PlayerWorld()
    if not inst then return end   -- inside a dungeon or loading: keep the last spot
    local now = GetTime()
    if last and now > skipUntil then
        local jumped = inst ~= last.inst or (now - last.t <= 3 and Dist(x, y, last.x, last.y) > 500)
        if jumped then
            Learn(last, { inst = inst, x = x, y = y })
            if active then active.waiting = nil; Replan(true) end
        end
    end
    last = { inst = inst, x = x, y = y, t = now }
    if active then Near() end
end

-- ============================================================================
-- Events
-- ============================================================================

local ticker
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
ev:RegisterEvent("CONFIRM_SUMMON")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:RegisterEvent("PLAYER_CONTROL_GAINED")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:SetScript("OnEvent", function(_, event, unit, _, spellID)
    if event == "PLAYER_LOGIN" then
        ticker = ticker or C_Timer.NewTicker(1, Sample)
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        if unit == "player" and spellID and not (issecretvalue and issecretvalue(spellID)) then
            lastSpell = { id = spellID, t = GetTime() }
        end
    elseif event == "CONFIRM_SUMMON" then
        skipUntil = GetTime() + 120
    elseif event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_CONTROL_GAINED" then
        -- Landed from a flight or out of a loading screen: replan once the
        -- position settles.
        if active then C_Timer.After(2, function() if active then active.waiting = nil; Replan(true) end end) end
    elseif event == "PLAYER_REGEN_ENABLED" then
        if active and not active.steps then Replan(true) end
    end
end)
