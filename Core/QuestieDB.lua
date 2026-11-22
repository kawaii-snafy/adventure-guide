-- AdventureGuide / Core / QuestieDB.lua
--
-- Thin adapter over QuestieDB's public entity API. QuestieDB is a required dependency, so, like
-- Questie itself, we use its named getters directly and never read or duplicate its stored rows.
-- Only metadata used by the route engine is projected and cached; there is no full-database pass.

local _, ns = ...

local type, ipairs, pcall = type, ipairs, pcall
local rawget = rawget

local QuestieDB = {
    CONTRACT = 4,
    metaCache = {},
}
ns.QuestieDB = QuestieDB

local EMPTY = {}

local function fail(self, reason)
    self.failed = tostring(reason or "unknown error")
    if not self.reported then
        self.reported = true
        ns.Print(ns.L.MSG_QUESTIE_DB_UNAVAILABLE, self.failed)
    end
    return false, self.failed
end

--- Bind and validate the public provider once. Entity payloads themselves stay lazy in QuestieDB.
function QuestieDB:Load()
    if self.db then return true end
    if self.failed then return false, self.failed end
    local db = rawget(_G, "LibQuestieDB")
    if type(db) ~= "table" or type(db.Quest) ~= "table" or type(db.Item) ~= "table"
        or type(db.RequireContract) ~= "function" then
        return fail(self, "LibQuestieDB public API is missing")
    end
    local ok, compatible, reason = pcall(db.RequireContract, self.CONTRACT)
    if not ok then return fail(self, compatible) end
    if compatible ~= true then return fail(self, reason) end
    if type(db.Quest.name) ~= "function" or type(db.Quest.questLevel) ~= "function"
        or type(db.Quest.preQuestGroup) ~= "function" or type(db.Quest.preQuestSingle) ~= "function"
        or type(db.Quest.objectives) ~= "function" or type(db.Quest.Exists) ~= "function"
        or type(db.Item.name) ~= "function" then
        return fail(self, "LibQuestieDB entity getters are incomplete")
    end
    self.db = db
    return true
end

--- Localized quest title supplied by QuestieDB.
function QuestieDB:QuestTitle(id)
    if type(id) ~= "number" or not self:Load() then return nil end
    return self.db.Quest.name(id)
end

--- Localized item name supplied by QuestieDB.
function QuestieDB:ItemName(id)
    if type(id) ~= "number" or not self:Load() then return nil end
    return self.db.Item.name(id)
end

-- Unique item IDs from the item-objective group of QuestieDB's six objective groups.
local function objectiveItems(quest, id)
    local objectives = quest.objectives(id) or EMPTY
    local rows = objectives[3]
    if type(rows) ~= "table" then return nil end
    local out, seen = {}, {}
    for _, row in ipairs(rows) do
        local id = type(row) == "table" and row[1] or nil
        if type(id) == "number" and id > 0 and not seen[id] then
            seen[id] = true
            out[#out + 1] = id
        end
    end
    return #out > 0 and out or nil
end

--- Route-engine projection of one quest: level, prerequisites and objective item IDs.
-- Tables returned by QuestieDB are fresh consumer-owned copies, so they can be cached directly.
function QuestieDB:QuestMeta(id)
    if type(id) ~= "number" then return nil end
    local cached = self.metaCache[id]
    if cached ~= nil then return cached or nil end
    if not self:Load() then return nil end
    local quest = self.db.Quest
    if not quest.Exists(id) then
        self.metaCache[id] = false
        return nil
    end
    local meta = {
        level = quest.questLevel(id),
        preAll = quest.preQuestGroup(id),
        preAny = quest.preQuestSingle(id),
        items = objectiveItems(quest, id),
    }
    self.metaCache[id] = meta
    return meta
end
