-- AdventureGuide/Guides / Route.lua
-- The routes of the module: one guide per race and class, id "<race>-<class>", registered from one table.
-- Routes own nothing: every segment is a shared segment (Segments/**), every class and race step a shared
-- insert (Classes/*.lua, Races/*.lua). This is the last file of the TOC.
--
-- A race gets its routes only when its start zone has announced itself: the last segment file of the zone sets
--   ns.startZones.<Zone> = { "<segment id>", ..., only = { "<CLASS>", ... } }
-- (keys Tirisfal, Zephras, Durotar, Mulgore; the array part is the list of start segments; while `only` is
-- present, only these classes of the zone's races are registered). A zone whose files are placeholders announces
-- nothing, so no route of its races exists.
--
if not AdventureGuide.AddLibraryInsert then return end
local _, ns = ...

-- Quest and item data come from QuestieDB. These are only route-specific place aliases: AreaTable IDs let
-- the client localize flight/hearth names and match the localized hearthstone bind location.
AdventureGuide.AddLibraryData({
    places = {
        ["Bloodhoof Village"] = { area = 222, en = "Bloodhoof Village", ru = "Деревня Кровавого Копыта" },
        ["Bloodvenom Post"] = { area = 1997, en = "Bloodvenom Post" },
        ["Booty Bay"] = { area = 35, en = "Booty Bay" },
        ["Brackenwall Village"] = { area = 496, en = "Brackenwall Village" },
        ["Brill"] = { area = 159, en = "Brill", ru = "Брилл" },
        ["Camp Mojache"] = { area = 1099, en = "Camp Mojache" },
        ["Camp Taurajo"] = { area = 378, en = "Camp Taurajo", ru = "Лагерь Таурахо" },
        ["Cenarion Hold"] = { area = 3425, en = "Cenarion Hold" },
        ["Everlook"] = { area = 2255, en = "Everlook" },
        ["Flame Crest"] = { area = 251, en = "Flame Crest" },
        ["Freewind Post"] = { area = 484, en = "Freewind Post" },
        ["Gadgetzan"] = { area = 976, en = "Gadgetzan" },
        ["Grom'gol Base Camp"] = { area = 117, en = "Grom'gol Base Camp" },
        ["Hammerfall"] = { area = 321, en = "Hammerfall" },
        ["Kargath"] = { area = 340, en = "Kargath" },
        ["Light's Hope Chapel"] = { area = 2268, en = "Light's Hope Chapel" },
        ["Marshal's Refuge"] = { area = 541, en = "Marshal's Refuge" },
        ["Orgrimmar"] = { area = 1637, en = "Orgrimmar", ru = "Оргриммар" },
        ["Ratchet"] = { area = 392, en = "Ratchet", ru = "Кабестан" },
        ["Razor Hill"] = { area = 362, en = "Razor Hill", ru = "Колючий Холм" },
        ["Revantusk Village"] = { area = 3317, en = "Revantusk Village" },
        ["Shadowprey Village"] = { area = 2408, en = "Shadowprey Village" },
        ["Splintertree Post"] = { area = 431, en = "Splintertree Post" },
        ["Stonard"] = { area = 75, en = "Stonard" },
        ["Sun Rock Retreat"] = { area = 460, en = "Sun Rock Retreat", ru = "Приют Солнечного Камня" },
        ["Tarren Mill"] = { area = 272, en = "Tarren Mill" },
        ["The Crossroads"] = { area = 380, en = "The Crossroads", ru = "Перекресток" },
        ["The Sepulcher"] = { area = 228, en = "The Sepulcher", ru = "Гробница" },
        ["Thendal Village"] = { area = 16635, en = "Thendal Village" },
        ["Thorium Point"] = { area = 1446, en = "Thorium Point" },
        ["Thunder Bluff"] = { area = 1638, en = "Thunder Bluff", ru = "Громовой Утес" },
        ["Undercity"] = { area = 1497, en = "Undercity", ru = "Подгород" },
        ["Valanaar"] = { area = 16638, en = "Valanaar", ru = "Валанаар" },
        ["Valormok"] = { area = 1237, en = "Valormok" },
        ["Zoram'gar Outpost"] = { area = 2897, en = "Zoram'gar Outpost", ru = "Застава Зорам'гар" },
    },
})

-- the shared path from the merge on; the order is the route order
local SILVERPINE_ON = {
    "h-13-silverpine", "h-15-barrens", "h-18-stonetalon-ashenvale",
    "h-22-hillsbrad", "h-24-barrens-stonetalon", "h-27-ashenvale-needles", "h-31-hillsbrad-arathi",
    "h-34-stranglethorn", "h-37-desolace-dustwallow", "h-41-arathi-badlands", "h-44-swamp-stranglethorn",
    "h-46-tanaris-feralas", "h-50-hinterlands-searing-steppes", "h-53-azshara-ungoro-silithus",
    "h-56-felwood-winterspring-plaguelands",
}
local VISIT = "h-12-orgrimmar-tirisfal" -- Orgrimmar + the trip to Tirisfal; every race but the Undead

local CLASSES = {
    WARRIOR = { slug = "warrior", ru = "воин", en = "Warrior" },
    HUNTER = { slug = "hunter", ru = "охотник", en = "Hunter" },
    ROGUE = { slug = "rogue", ru = "разбойник", en = "Rogue" },
    SHAMAN = { slug = "shaman", ru = "шаман", en = "Shaman" },
    WARLOCK = { slug = "warlock", ru = "чернокнижник", en = "Warlock" },
    MAGE = { slug = "mage", ru = "маг", en = "Mage" },
    PRIEST = { slug = "priest", ru = "жрец", en = "Priest" },
    DRUID = { slug = "druid", ru = "друид", en = "Druid" },
    PALADIN = { slug = "paladin", ru = "паладин", en = "Paladin" },
}

-- race = raceFile token; slug / ru / en = how the id and the title name the race; zone = key of the start-zone
-- announcement; start = the start zone in the description (it follows a colon); visit = the chain contains
-- VISIT; aliases = former route ids per class (saved progress follows the rename)
local RACES = {
    { race = "Orc", slug = "orc", ru = "Орк", en = "Orc", zone = "Durotar", visit = true,
      start = { ru = "Долина Испытаний и Дуротар", en = "the Valley of Trials and Durotar" },
      classes = { "HUNTER", "MAGE", "ROGUE", "SHAMAN", "WARLOCK", "WARRIOR" } },
    { race = "Troll", slug = "troll", ru = "Тролль", en = "Troll", zone = "Durotar", visit = true,
      start = { ru = "Долина Испытаний и Дуротар", en = "the Valley of Trials and Durotar" },
      classes = { "HUNTER", "MAGE", "PRIEST", "ROGUE", "SHAMAN", "WARLOCK", "WARRIOR" } },
    { race = "Tauren", slug = "tauren", ru = "Таурен", en = "Tauren", zone = "Mulgore", visit = true,
      start = { ru = "Лагерь Нараче и Мулгор", en = "Camp Narache and Mulgore" },
      classes = { "DRUID", "HUNTER", "SHAMAN", "WARRIOR" } },
    { race = "Scourge", slug = "undead", ru = "Нежить", en = "Undead", zone = "Tirisfal", visit = false,
      start = { ru = "Мертвый Звон и Тирисфальские леса", en = "Deathknell and Tirisfal Glades" },
      classes = { "MAGE", "PALADIN", "PRIEST", "ROGUE", "WARLOCK", "WARRIOR" },
      aliases = { PALADIN = "horde-undead-paladin" } },
    { race = "Skyborne", slug = "skyborne", ru = "Скайборн", en = "Skyborne", zone = "Zephras", visit = true,
      start = { ru = "остров Зефрас", en = "Zephras Isle" },
      classes = { "DRUID", "HUNTER", "ROGUE", "SHAMAN", "WARRIOR" },
      aliases = { DRUID = "horde-skyborne-druid" } },
}

-- the zones every route walks after its start zone (description text)
local PATH = {
    ru = "затем Серебряный бор, Степи, Когтистые горы и Ясеневый лес до 22-го уровня, дальше Хилсбрад, Тысяча Игл, "
        .. "Тернистая долина, Пустоши, Бесплодные земли, Танарис, Фералас, Внутренние земли, Ун'Горо, Силитус, "
        .. "Оскверненный лес, Зимние Ключи и Чумные земли.",
    en = "then Silverpine Forest, the Barrens, Stonetalon Mountains and Ashenvale up to level 22, on through "
        .. "Hillsbrad, Thousand Needles, Stranglethorn, Desolace, the Badlands, Tanaris, Feralas, the Hinterlands, "
        .. "Un'Goro, Silithus, Felwood, Winterspring and the Plaguelands.",
}

-- the segment chain of a race: its start segments, then the shared path (the Undead join it at
-- h-13-silverpine on foot, every other race at h-12-orgrimmar-tirisfal)
local function chain(r, start)
    local list = {}
    for j = 1, #start do list[#list + 1] = start[j] end
    if r.visit then list[#list + 1] = VISIT end
    for j = 1, #SILVERPINE_ON do list[#list + 1] = SILVERPINE_ON[j] end
    return list
end

for i = 1, #RACES do
    local r = RACES[i]
    local start = ns.startZones and ns.startZones[r.zone] -- announced by the zone's last segment file
    if start then
        local segments = chain(r, start)
        local only
        if start.only then
            only = {}
            for j = 1, #start.only do only[start.only[j]] = true end
        end
        for j = 1, #r.classes do
            local class = r.classes[j]
            if not only or only[class] then
                local c = CLASSES[class]
                local id = r.slug .. "-" .. c.slug
                AdventureGuide.RegisterRoute({
                    api = 1,
                    id = id,
                    title = { ru = r.ru .. "-" .. c.ru .. " 1-60", en = r.en .. " " .. c.en .. " 1-60" },
                    description = {
                        ru = r.ru .. "-" .. c.ru .. ", скоростная прокачка 1-60: " .. r.start.ru .. ", " .. PATH.ru,
                        en = r.en .. " " .. c.en .. ", speed leveling 1-60: " .. r.start.en .. ", " .. PATH.en,
                    },
                    faction = "Horde",
                    races = { r.race },
                    classes = { class },
                    levels = { 1, 60 },
                    version = "0.6.0",
                    author = "AdventureGuide",
                    default = true,
                    aliases = r.aliases and r.aliases[class] or nil,
                })
                AdventureGuide.UseSegments(id, segments)
            end
        end
    end
end
