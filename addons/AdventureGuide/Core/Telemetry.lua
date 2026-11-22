-- AdventureGuide / Core / Telemetry.lua
--
-- In-game observation log ("telemetry"): passively records what the live Forever client actually
-- shows, so the offline database can be confirmed against it (docs/dev/DB_SOURCES.md, "Телеметрия").
-- Nothing is sent anywhere: everything stays in the account-wide SavedVariable
-- AdventureGuideTelemetry (see the TOC), written by the client at logout and read offline by
-- tools/ingest_telemetry.py.
--
-- What is recorded (latest wins; per-bucket caps keep the file small):
--   offers   questID -> npcID -> { by = "race/class/level", title, t }  a quest this NPC offered
--            to this character (gossip and greeting frames; availability by race/class is exactly
--            what the overrides need to confirm, e.g. 92700 for a Skyborne)
--   log      questID -> { title, level, objectives = { { text, need } }, t }
--            the latest journal snapshot: real objective texts and counts
--   details  questID -> { title, level, xp, t }   what QUEST_DETAIL showed (real XP)
--   turnedIn questID -> { xp, t }                 XP of the latest turn-in (real reward)
--   players  "Realm|Name" -> { race, class, first, last, levels }  who produced all this
--
-- /ag telemetry [on|off|status|wipe] switches it (default on; ns.db.telemetry).
-- Everything is defensive: every game call is guarded, a failure skips the record, never the play.

local _, ns = ...

local Telemetry = {}
ns.Telemetry = Telemetry

local select, type, tonumber, format = select, type, tonumber, string.format
local tinsert, tsort, time = table.insert, table.sort, time

local VERSION = 1
local CAPS = { offers = 2400, log = 1200, details = 1200, turnedIn = 4000, players = 60 }

-- the SavedVariable (nil in the offline mock harness until a test assigns it)
local sv

local function enabled()
    return ns.db and ns.db.telemetry ~= false
end

local function pcall1(fn, ...)
    local ok, a, b = pcall(fn, ...)
    if ok then return a, b end
    return nil
end

local function npcIdOf(unit)
    local guid = pcall1(UnitGUID, unit)
    if type(guid) ~= "string" then return nil end
    -- Creature-0-<server>-<instance>-<map>-<npcID>-<spawn>: the 6th dash field
    local id = tonumber((select(6, strsplit("-", guid))))
    return id
end

local function nowStamp()
    return date("!%Y-%m-%dT%H:%M:%SZ")
end

local function playerKey()
    local name, realm = pcall1(UnitFullName, "player")
    if not name then name = pcall1(GetUnitName, "player") or "?" end
    return tostring(realm or "") .. "|" .. tostring(name)
end

local function context()
    local race = select(2, pcall1(UnitRace, "player")) or "?"
    local class = pcall1(UnitClassBase, "player") or "?"
    local level = pcall1(UnitLevel, "player") or 0
    return race, class, level, format("%s/%s/%d", race, class, level)
end

local function touchPlayer()
    if not sv or not sv.players then return end
    local race, class, level = context()
    local key = playerKey()
    local p = sv.players[key]
    if not p then
        p = { race = race, class = class, first = nowStamp(), levels = {} }
        sv.players[key] = p
    end
    p.last = nowStamp()
    p.race, p.class = race, class
    p.levels[tostring(level)] = true
end

local function prune(bucket)
    local t = sv and sv[bucket]
    if type(t) ~= "table" then return end
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    if #keys <= CAPS[bucket] then return end
    -- drop the entries with the oldest stamp (offers keep a nested table: use its newest inner t)
    local stamp = {}
    for _, k in ipairs(keys) do
        local v = t[k]
        local best = 0
        if type(v) == "table" then
            if type(v.t) == "number" then
                best = v.t
            else
                for _, inner in pairs(v) do
                    if type(inner) == "table" and type(inner.t) == "number" and inner.t > best then
                        best = inner.t
                    end
                end
            end
        end
        stamp[k] = best
    end
    tsort(keys, function(a, b) return stamp[a] < stamp[b] end)
    for i = 1, #keys - CAPS[bucket] do t[keys[i]] = nil end
end

local function recordOffer(questID, npcID, title)
    if not (sv and sv.offers and questID and npcID) then return end
    local _, _, _, by = context()
    local bucket = sv.offers[tostring(questID)]
    if not bucket then
        bucket = {}
        sv.offers[tostring(questID)] = bucket
    end
    bucket[tostring(npcID)] = { by = by, title = title, t = time() }
    prune("offers")
end

local function captureAvailable(list, npcID)
    for _, q in ipairs(list or {}) do
        if type(q) == "table" and q.questID then
            recordOffer(q.questID, npcID, q.title)
        end
    end
end

local function onGossip()
    local C = ns.Compat
    if not C then return end
    local npcID = npcIdOf("npc")
    if not npcID then return end
    if C.GetGossipAvailableQuests then captureAvailable(C.GetGossipAvailableQuests(), npcID) end
    -- active quests are not offers, but they prove the NPC handles the quest at all
    local active = C.GetGossipActiveQuests and C.GetGossipActiveQuests()
    for _, q in ipairs(active or {}) do
        if type(q) == "table" and q.questID and sv and sv.offers then
            local bucket = sv.offers[tostring(q.questID)]
            if not bucket then
                bucket = {}
                sv.offers[tostring(q.questID)] = bucket
            end
            bucket[tostring(npcID)] = bucket[tostring(npcID)]
                or { by = select(4, context()), title = q.title, t = time() }
        end
    end
end

local function onGreeting()
    local C = ns.Compat
    if not C then return end
    local npcID = npcIdOf("npc")
    if not npcID then return end
    if C.GetGreetingAvailableQuests then captureAvailable(C.GetGreetingAvailableQuests(), npcID) end
    if C.GetGreetingActiveQuests then
        for _, q in ipairs(C.GetGreetingActiveQuests() or {}) do
            if type(q) == "table" and q.questID and sv and sv.offers then
                local bucket = sv.offers[tostring(q.questID)]
                if not bucket then
                    bucket = {}
                    sv.offers[tostring(q.questID)] = bucket
                end
                bucket[tostring(npcID)] = bucket[tostring(npcID)]
                    or { by = select(4, context()), title = q.title, t = time() }
            end
        end
    end
end

local function onDetail()
    local C = ns.Compat
    local questID = C and C.GetDialogQuestID and C.GetDialogQuestID()
    if not questID or not (sv and sv.details) then return end
    local title = pcall1(C_QuestLog.GetTitleForQuestID, questID)
    local level = pcall1(C_QuestLog.GetQuestDifficultyLevel, questID)
    local xp
    local frame = QuestInfoXPFrame and QuestInfoXPFrame.Text
    if frame and frame.GetText then
        local text = pcall1(frame.GetText, frame) or ""
        local n = tonumber((text:gsub("[%s,]", ""):match("(%d+)")))
        xp = n
    end
    local rec = { t = time() }
    if title then rec.title = title end
    if level then rec.level = level end
    if xp then rec.xp = xp end
    sv.details[tostring(questID)] = rec
    prune("details")
end

local logPending = false
local function snapshotLog()
    logPending = false
    if not (sv and sv.log) then return end
    local ok, err = pcall(function()
        for i = 1, (pcall1(C_QuestLog.GetNumQuestLogEntries) or 0) do
            local info = pcall1(C_QuestLog.GetInfo, i)
            if type(info) == "table" and info.questID and not info.isHeader then
                local objectives = pcall1(C_QuestLog.GetQuestObjectives, info.questID)
                local rec = { t = time() }
                if info.title then rec.title = info.title end
                if info.level then rec.level = info.level end
                if type(objectives) == "table" then
                    local objs = {}
                    for _, o in ipairs(objectives) do
                        if type(o) == "table" and o.text then
                            objs[#objs + 1] = { text = o.text, need = tonumber(o.numRequired) }
                        end
                    end
                    if #objs > 0 then rec.objectives = objs end
                end
                sv.log[tostring(info.questID)] = rec
            end
        end
    end)
    if not ok then return end -- a snapshot that fails mid-way simply stays as it was
    prune("log")
end

local function onQuestLogUpdate()
    if logPending then return end
    logPending = true
    C_Timer.After(0.5, snapshotLog)
end

local function onTurnedIn(questID, xp)
    if not (sv and sv.turnedIn) then return end
    if type(questID) ~= "number" then return end
    sv.turnedIn[tostring(questID)] = { xp = tonumber(xp) or 0, t = time() }
    prune("turnedIn")
end

---------------------------------------------------------------------------
-- /ag telemetry
---------------------------------------------------------------------------

--- Whether the capture events are armed (a /ag telemetry on asks for a reload otherwise).
function Telemetry:Armed()
    return armed
end

function Telemetry:Status()
    if not sv then return "no-data" end
    local n = function(t)
        local c = 0
        for _ in pairs(t or {}) do c = c + 1 end
        return c
    end
    return sv, n(sv.offers), n(sv.log), n(sv.details), n(sv.turnedIn)
end

function Telemetry:Wipe()
    if sv then wipe(sv) end
    Telemetry:Init(true)
end

---------------------------------------------------------------------------
-- wiring
---------------------------------------------------------------------------

function Telemetry:Init(force)
    if sv and not force then return sv end
    if AdventureGuideTelemetry == nil then AdventureGuideTelemetry = {} end
    if force or type(AdventureGuideTelemetry) ~= "table" then
        AdventureGuideTelemetry = {}
    end
    sv = AdventureGuideTelemetry
    sv.version = VERSION
    sv.updated = nowStamp()
    sv.offers = sv.offers or {}
    sv.log = sv.log or {}
    sv.details = sv.details or {}
    sv.turnedIn = sv.turnedIn or {}
    sv.players = sv.players or {}
    return sv
end

local armed = false

ns:On("PLAYER_LOGIN", function()
    if not enabled() then return end
    armed = true
    Telemetry:Init()
    touchPlayer()
    ns:On("GOSSIP_SHOW", onGossip)
    ns:On("QUEST_GREETING", onGreeting)
    ns:On("QUEST_DETAIL", onDetail)
    ns:On("QUEST_LOG_UPDATE", onQuestLogUpdate)
    ns:On("QUEST_TURNED_IN", onTurnedIn)
    ns:On("PLAYER_LEVEL_UP", function() touchPlayer() end)
end)

-- a logout marker per session helps the ingest see how fresh the data is
ns:On("PLAYER_LOGOUT", function()
    if sv then sv.updated = nowStamp() end
end)

ns:Listen("DB_READY", function()
    if enabled() then Telemetry:Init() end
end)
