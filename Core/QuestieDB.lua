-- AdventureGuide / Core / QuestieDB.lua
--
-- LibQuestieDB provider for the knowledge base. Data/Content.lua contributes the curated zones, goals and
-- BiS records; the quest records themselves are built here from the live QuestieDB view (the addon bundles
-- no quest database of its own).

local _, ns = ...

local type, pairs, ipairs, pcall = type, pairs, ipairs, pcall
local floor, max = math.floor, math.max
local rawget, loadstring = rawget, loadstring

local QuestieDB = {
    ADDON = "QuestieDB",
    CONTRACT = 4,
    applied = {},
}
ns.QuestieDB = QuestieDB

local function hasBit(mask, bit)
    return type(mask) == "number" and floor(mask / bit) % 2 == 1
end

local function masksOverlap(a, b)
    if type(a) ~= "number" or type(b) ~= "number" then return false end
    while a > 0 and b > 0 do
        if a % 2 == 1 and b % 2 == 1 then return true end
        a, b = floor(a / 2), floor(b / 2)
    end
    return false
end

local function decodeTable(encoded)
    if type(encoded) ~= "string" or not loadstring then return {} end
    local chunk = loadstring(encoded)
    if not chunk then return {} end
    local ok, value = pcall(chunk)
    return ok and type(value) == "table" and value or {}
end

function QuestieDB:Load()
    if self.db then return true end
    if self.failed then return false, self.failed end
    if not ns.Compat.IsAddOnLoaded(self.ADDON) and C_AddOns and C_AddOns.LoadAddOn then
        pcall(C_AddOns.LoadAddOn, self.ADDON)
    end
    local db = rawget(_G, "LibQuestieDB")
    if type(db) ~= "table" or type(db.Quest) ~= "table" or type(db.RequireContract) ~= "function" then
        self.failed = "MISSING"
        return false, self.failed
    end
    local ok, compatible, reason = pcall(db.RequireContract, self.CONTRACT)
    if not ok or not compatible then
        self.failed = ok and reason or compatible
        return false, self.failed
    end
    self.db = db

    local support = db.Support and db.Support.Get and db.Support.Get("ZoneDB")
    local private = support and support.private
    self.areaToMap = decodeTable(private and private.areaIdToUiMapId)
    local overrides = decodeTable(private and private.areaIdToUiMapIdOverride)
    for area, map in pairs(overrides) do self.areaToMap[area] = map end
    return true
end

local function copyKnown(list, included, selfId)
    if type(list) ~= "table" then return nil end
    local out = {}
    for _, id in ipairs(list) do
        if included[id] and id ~= selfId then out[#out + 1] = id end
    end
    return #out > 0 and out or nil
end

local function npcIds(list, npcDB, excludeFaction)
    if type(list) ~= "table" then return nil end
    local out = {}
    for _, id in ipairs(list) do
        if npcDB.friendlyToFaction(id) ~= excludeFaction then out[#out + 1] = id end
    end
    return #out > 0 and out or nil
end

local function convertPlace(place, npcDB, excludeFaction)
    if type(place) ~= "table" then return nil end
    local out = {
        n = npcIds(place[1], npcDB, excludeFaction),
        o = type(place[2]) == "table" and #place[2] > 0 and place[2] or nil,
        i = type(place[3]) == "table" and #place[3] > 0 and place[3] or nil,
    }
    return (out.n or out.o or out.i) and out or nil
end

function QuestieDB:Apply(data)
    if self.applied[data] then return true end
    local loaded, reason = self:Load()
    if not loaded then return false, reason end

    local db = self.db
    local Quest, Npc = db.Quest, db.Npc
    local zones = type(data.zones) == "table" and data.zones or {}
    local oldQuests = type(data.quests) == "table" and data.quests or {}
    local faction = data.faction
    local factionMask = db.Enum and db.Enum.factionRaceMasks and db.Enum.factionRaceMasks[faction]
    local excludeFaction = faction == "Horde" and "A" or faction == "Alliance" and "H" or nil
    local autoRewarded = db.Enum and db.Enum.questFlags and db.Enum.questFlags.AUTO_REWARDED or 1024
    local xp = db.Support and db.Support.Get and db.Support.Get("QuestXP")
    xp = xp and xp.db or {}

    local zoneBySort, zoneByArea, zoneByMap, classZone = {}, {}, {}, {}
    local otherZone
    for key, zone in pairs(zones) do
        if zone.area then zoneByArea[zone.area] = key end
        if zone.map then zoneByMap[zone.map] = key end
        if zone.en == "Other" then otherZone = key end
        if zone.class and db.Enum and db.Enum.sortKeys then
            local sort = db.Enum.sortKeys[zone.class]
            if sort then classZone[sort] = key end
        end
    end
    if not otherZone then
        otherZone = #zones + 1
        zones[otherZone] = { en = "Other", ru = "Другое" }
    end

    local function zoneFor(sort, old)
        sort = type(sort) == "number" and sort or 0
        if old and old.z then
            zoneBySort[sort] = old.z
            return old.z
        end
        local key = zoneBySort[sort]
        if key then return key end
        if sort > 0 then
            key = zoneByArea[sort]
            local map = self.areaToMap[sort]
            if not key and map then key = zoneByMap[map] end
            if not key then
                key = #zones + 1
                zones[key] = {
                    area = sort,
                    en = ns.Compat.AreaName(sort) or (map and ns.Compat.GetMapName(map)) or ("area " .. sort),
                }
                zoneByArea[sort] = key
            end
        else
            key = classZone[sort] or otherZone
        end
        zoneBySort[sort] = key
        return key
    end

    local converted, included = {}, {}
    for _, id in ipairs(Quest.GetAllIds()) do
        local races = Quest.requiredRaces(id) or 0
        if not factionMask or races == 0 or masksOverlap(races, factionMask) then
            local started = convertPlace(Quest.startedBy(id), Npc, excludeFaction)
            local finished = convertPlace(Quest.finishedBy(id), Npc, excludeFaction)
            local flags = Quest.questFlags(id) or 0
            if not (hasBit(flags, autoRewarded) and not started and not finished) then
                local old = oldQuests[id]
                local sort = Quest.zoneOrSort(id) or 0
                local requiredSkill = Quest.requiredSkill(id)
                local requiredSpell = Quest.requiredSpell(id) or 0
                local reward = xp[id]
                local q = {
                    n = Quest.name(id) or (old and old.n) or tostring(id),
                    l = Quest.questLevel(id) or (old and old.l) or 0,
                    r = max(Quest.requiredLevel(id) or 1, 1),
                    z = zoneFor(sort, old),
                    ra = races ~= 0 and races ~= factionMask and races or nil,
                    cl = (Quest.requiredClasses(id) or 0) ~= 0 and Quest.requiredClasses(id) or nil,
                    sk = type(requiredSkill) == "table" and requiredSkill[1] and requiredSkill or nil,
                    sp = requiredSpell < 0 and -requiredSpell or nil,
                    s = started,
                    e = finished,
                    x = reward and reward[2] > 0 and reward[2] or nil,
                }
                converted[id], included[id] = q, true
            end
        end
    end

    for id, q in pairs(converted) do
        q.pa = copyKnown(Quest.preQuestGroup(id), included, id)
        q.py = copyKnown(Quest.preQuestSingle(id), included, id)
        local nextQuest = Quest.nextQuestInChain(id)
        q.nx = nextQuest and included[nextQuest] and nextQuest ~= id and nextQuest or nil
    end

    data.zones = zones
    data.quests = converted
    data.questieDB = db
    self.applied[data] = true
    return true
end

function QuestieDB:Entity(kind, id)
    if not self.db then return nil end
    local entity = kind == "o" and self.db.Object or self.db.Npc
    if type(entity) ~= "table" then return nil end
    local name = entity.name(id)
    if not name then return nil end
    local spawns = entity.spawns(id)
    if type(spawns) ~= "table" then return name end

    local best, bestMap, bestCount
    for area, points in pairs(spawns) do
        local map = self.areaToMap[area]
        if map and map ~= 0 and type(points) == "table" and #points > 0 then
            if not bestCount or #points > bestCount or (#points == bestCount and map < bestMap) then
                best, bestMap, bestCount = points, map, #points
            end
        end
    end
    if not best then return name end
    local point = best[1]
    if type(point) ~= "table" or type(point[1]) ~= "number" or type(point[2]) ~= "number"
        or point[1] < 0 or point[2] < 0 then return name end
    return name, bestMap, point[1], point[2]
end

function QuestieDB:ItemName(id)
    return self.db and self.db.Item and self.db.Item.name(id) or nil
end
