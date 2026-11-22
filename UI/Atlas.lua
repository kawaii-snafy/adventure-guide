-- AdventureGuide / UI / Atlas.lua
--
-- The atlas window: portrait, title, close button, a tab bar and the tab pages. The minimap button,
-- `/ag atlas` and the settings open it. Tabs (TABS below, in display order): "Your adventure"
-- (UI/AtlasNarrative.lua), "Knowledge base" (UI/AtlasKnowledge.lua) and "BiS" (UI/AtlasBis.lua).
-- A tab's page is built the first time it is shown and refreshed while visible. The window and its
-- selected tab live in ns.db.frames.atlas (position: UI.MakeMovable / UI.RestorePosition). The named
-- frame is listed in UISpecialFrames, so Escape closes it.

-- luacheck: ignore 212/self (singleton module keeps the colon method style)

local _, ns = ...

local UI = ns.UI
local L = UI.L
local tinsert = table.insert

local Atlas = {}
ns.Atlas = Atlas

local WIDTH, HEIGHT = 760, 560
local PAD = 18                   -- the tab pages are 724 px wide: PAGE_WIDTH of the tab modules
local DEFAULT_TAB = "adventure"
local FRAME_NAME = "AdventureGuideFrame"
local frame

local TABS = {
    { key = "adventure", label = "UI_ATLAS_TAB_ADVENTURE",
        build = ns.AtlasNarrative.build, refresh = ns.AtlasNarrative.refresh },
    { key = "knowledge", label = "UI_ATLAS_TAB_KNOWLEDGE",
        build = ns.AtlasKnowledge.build, refresh = ns.AtlasKnowledge.refresh },
    { key = "bis", label = "UI_ATLAS_TAB_BIS", build = ns.AtlasBis.build, refresh = ns.AtlasBis.refresh },
}
local TAB_BY_KEY = {}
for _, t in ipairs(TABS) do TAB_BY_KEY[t.key] = t end

local function atlasDB() return UI.FramesDB("atlas") end

function Atlas:Create()
    if frame then return frame end
    frame = CreateFrame("Frame", FRAME_NAME, UIParent, "ButtonFrameTemplate")
    frame:SetSize(WIDTH, HEIGHT)
    frame:SetFrameStrata("HIGH")
    frame:SetToplevel(true)
    ButtonFrameTemplate_HideButtonBar(frame)

    local title = frame.TitleText or (frame.TitleContainer and frame.TitleContainer.TitleText)
    if not title then title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal") end
    frame.TitleText = title
    title:SetText(L.UI_TITLE)
    title:ClearAllPoints()
    title:SetPoint("TOP", frame, "TOP", 0, -8)
    title:SetTextColor(1, 0.82, 0)

    local portrait = frame.portrait or (frame.PortraitContainer and frame.PortraitContainer.portrait)
    if portrait then
        portrait:SetTexture("Interface\\Icons\\INV_Misc_Map_01")
        portrait:SetTexCoord(0.05, 0.95, 0.05, 0.95)
        frame.portrait, frame.icon = frame.portrait or portrait, portrait
    else
        portrait = CreateFrame("Frame", nil, frame)
        portrait:SetSize(52, 52)
        portrait:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, 8)
        local icon = portrait:CreateTexture(nil, "ARTWORK")
        icon:SetSize(27, 27)
        icon:SetPoint("CENTER", portrait, "CENTER", 0, 0)
        icon:SetTexture("Interface\\Icons\\INV_Misc_Map_01")
        icon:SetTexCoord(0.05, 0.95, 0.05, 0.95)
        local ring = portrait:CreateTexture(nil, "OVERLAY")
        ring:SetSize(58, 58)
        ring:SetPoint("TOPLEFT", portrait, "TOPLEFT", -3, 3)
        ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
        frame.portrait, frame.icon = portrait, icon
    end

    local close = frame.CloseButton or frame.closeButton
        or (frame.TitleContainer and frame.TitleContainer.CloseButton)
        or (frame.BorderBox and frame.BorderBox.CloseButton)
    if not close then
        close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -3, -3)
    end
    frame.CloseButton = close
    close:SetScript("OnClick", function() Atlas:Close() end)

    UI.MakeMovable(frame, "atlas")
    UI.RestorePosition(frame, "atlas", "CENTER", "CENTER", 0, 40) -- default: ns.DEFAULTS.db.frames.atlas

    frame.tabs, frame.pages = {}, {}
    local prev
    for _, t in ipairs(TABS) do
        local key = t.key
        local b = UI.CreateButton(frame, L[t.label], nil, function() Atlas:SelectTab(key) end, 160, 24)
        b:SetNormalFontObject("GameFontNormal")
        b:SetHighlightFontObject("GameFontHighlight")
        if prev then
            b:SetPoint("LEFT", prev, "RIGHT", 6, 0)
        else
            b:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -32)
        end
        frame.tabs[key], prev = b, b
    end

    frame:SetScript("OnShow", function() Atlas:Refresh() end)
    frame:Hide()
    tinsert(UISpecialFrames, FRAME_NAME) -- Escape closes it, like the Blizzard windows
    return frame
end

-- Live-client UI probe. Unlike the offline mock this records the real template's regions and anchors.
-- The result stays in AdventureGuideTelemetry.uiDump and is written with the other SavedVariables.
local function pack(...) return { n = select("#", ...), ... } end

local function call(obj, method, ...)
    local fn = obj and obj[method]
    if type(fn) ~= "function" then return nil end
    local result = pack(pcall(fn, obj, ...))
    if not result[1] then return nil end
    local out = { n = result.n - 1 }
    for i = 2, result.n do out[i - 1] = result[i] end
    return out
end

local function number(v)
    return type(v) == "number" and math.floor(v * 1000 + 0.5) / 1000 or v
end

local function numbers(result)
    if not result then return nil end
    local out = {}
    for i = 1, result.n do out[i] = number(result[i]) end
    return out
end

local function plain(value, depth)
    if type(value) ~= "table" or (depth or 0) > 4 then return value end
    local out = {}
    for k, v in pairs(value) do
        if type(k) ~= "table" and type(v) ~= "function" then out[k] = plain(v, (depth or 0) + 1) end
    end
    return out
end

local function atlasValue(method, value)
    if not (C_Texture and type(C_Texture[method]) == "function") then return nil end
    local result = pack(pcall(C_Texture[method], value))
    return result[1] and result[2] or nil
end

function Atlas:Dump()
    self:Open()
    local sv = ns.Telemetry and ns.Telemetry:Init()
    if not sv then return nil end

    local ids, nextId, count = {}, 0, 0
    local function identify(obj)
        if not obj then return nil end
        if not ids[obj] then
            nextId = nextId + 1
            ids[obj] = nextId
        end
        return ids[obj]
    end

    local function capture(obj, parentId, depth)
        if not obj or depth > 32 then return nil end
        local id = identify(obj)
        count = count + 1
        local n = { id = id, parent = parentId }
        local scalar = {
            objectType = "GetObjectType", name = "GetName", parentKey = "GetParentKey",
            shown = "IsShown", visible = "IsVisible", frameStrata = "GetFrameStrata",
            frameLevel = "GetFrameLevel", layer = "GetDrawLayer", texture = "GetTexture", atlas = "GetAtlas",
            blendMode = "GetBlendMode", justifyH = "GetJustifyH", justifyV = "GetJustifyV",
            horizTile = "GetHorizTile", vertTile = "GetVertTile",
        }
        for key, method in pairs(scalar) do
            local result = call(obj, method)
            if result and result[1] ~= nil then n[key] = result[1] end
        end
        local vectors = {
            size = "GetSize", effectiveScale = "GetEffectiveScale", scale = "GetScale",
            alpha = "GetAlpha", effectiveAlpha = "GetEffectiveAlpha", rect = "GetRect",
            scaledRect = "GetScaledRect", center = "GetCenter", textColor = "GetTextColor",
            vertexColor = "GetVertexColor", texCoord = "GetTexCoord", font = "GetFont",
            backdropColor = "GetBackdropColor", backdropBorderColor = "GetBackdropBorderColor",
        }
        for key, method in pairs(vectors) do
            local result = numbers(call(obj, method))
            if result and result[1] ~= nil then n[key] = result end
        end
        if type(n.texture) == "number" then n.texturePath = atlasValue("GetFilenameFromFileDataID", n.texture) end
        if n.atlas then n.atlasInfo = plain(atlasValue("GetAtlasInfo", n.atlas)) end
        local text = call(obj, "GetText")
        if text and text[1] ~= nil and text[1] ~= "" then n.text = text[1] end
        local backdrop = call(obj, "GetBackdrop")
        if backdrop and type(backdrop[1]) == "table" then n.backdrop = backdrop[1] end

        n.points = {}
        local numPoints = call(obj, "GetNumPoints")
        for i = 1, (numPoints and numPoints[1] or 0) do
            local p = call(obj, "GetPoint", i)
            if p then
                n.points[#n.points + 1] = {
                    point = p[1], relative = identify(p[2]), relativeName = p[2] and p[2]:GetName() or nil,
                    relativePoint = p[3], x = number(p[4]), y = number(p[5]),
                }
            end
        end
        n.children, n.regions = {}, {}
        local children = call(obj, "GetChildren")
        for i = 1, (children and children.n or 0) do
            n.children[#n.children + 1] = capture(children[i], id, depth + 1)
        end
        local regions = call(obj, "GetRegions")
        for i = 1, (regions and regions.n or 0) do
            n.regions[#n.regions + 1] = capture(regions[i], id, depth + 1)
        end
        return n
    end

    local build = pack(GetBuildInfo())
    local dump = {
        version = 1, capturedAt = date("!%Y-%m-%dT%H:%M:%SZ"), locale = GetLocale(),
        build = { build[1], build[2], build[3], build[4] },
        screen = { GetScreenWidth(), GetScreenHeight() }, template = "ButtonFrameTemplate",
        root = capture(frame, nil, 0), nodes = count,
    }
    sv.uiDump = dump
    sv.updated = dump.capturedAt
    return dump
end

function Atlas:GetFrame() return frame end

--- The page frame of a tab (built on first use).
local function page(key)
    local p = frame.pages[key]
    if p then return p end
    p = CreateFrame("Frame", nil, frame)
    p:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -68)
    p:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PAD, -PAD)
    TAB_BY_KEY[key].build(p)
    frame.pages[key] = p
    return p
end

--- Key of the selected tab (saved per account, the first tab by default).
function Atlas:SelectedTab()
    local key = (atlasDB() or {}).tab
    return TAB_BY_KEY[key] and key or DEFAULT_TAB
end

--- Show a tab's page, hide the others, remember the choice.
function Atlas:SelectTab(key)
    if not TAB_BY_KEY[key] then key = DEFAULT_TAB end
    local db = atlasDB()
    if db then db.tab = key end
    if not frame then return end
    for k, b in pairs(frame.tabs) do
        if k == key then b:LockHighlight() else b:UnlockHighlight() end
        local p = frame.pages[k]
        if p and k ~= key then p:Hide() end
    end
    page(key):Show()
    self:Refresh()
end

--- Re-read the data of the selected tab (only while the window is shown).
function Atlas:Refresh()
    if not (frame and frame:IsShown()) then return end
    local key = self:SelectedTab()
    local p = frame.pages[key]
    if not p then
        self:SelectTab(key) -- builds the page, then comes back here
        return
    end
    local refresh = TAB_BY_KEY[key].refresh
    if refresh then refresh(p) end
end

--- Open the atlas (optionally on a tab).
function Atlas:Open(key)
    self:Create()
    frame:Show()
    frame:Raise() -- in front also when it was open already (e.g. under the settings panel)
    self:SelectTab(key or self:SelectedTab())
end

function Atlas:Close()
    if frame then frame:Hide() end
end

function Atlas:Toggle()
    if frame and frame:IsShown() then self:Close() else self:Open() end
end

function Atlas:IsShown()
    return frame and frame:IsShown() or false
end

-- What each tab shows changes with these events (the others do not redraw it):
-- adventure: the narrative goals, titles, the arrow's target;
-- knowledge: quest status, titles, the arrow's target, the zone (whether "Lead me" can point there);
-- bis: the character's level (the bracket).
local TAB_EVENTS = {
    adventure = { "ROUTE_CHANGED", "STEP_CHANGED", "PROGRESS_UPDATED", "UI_VISIBILITY_CHANGED", "PLAYER_LEVEL_UP",
        "MODE_CHANGED", "NARRATIVE_UPDATED", "WAYPOINT_CUSTOM", "QUEST_TITLES" },
    knowledge = { "QUEST_TURNED_IN", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TITLES", "WAYPOINT_CUSTOM",
        "ZONE_CHANGED_NEW_AREA" },
    bis = { "PLAYER_LEVEL_UP" },
}
local refreshOn = {}
for key, events in pairs(TAB_EVENTS) do
    for _, e in ipairs(events) do
        refreshOn[e] = refreshOn[e] or {}
        refreshOn[e][key] = true
    end
end

local function onEvent(event)
    local tabs = refreshOn[event]
    if tabs and tabs[Atlas:SelectedTab()] then Atlas:Refresh() end
end

for _, e in ipairs({ "ROUTE_CHANGED", "STEP_CHANGED", "PROGRESS_UPDATED", "UI_VISIBILITY_CHANGED", "WAYPOINT_CUSTOM",
    "MODE_CHANGED", "NARRATIVE_UPDATED" }) do
    ns:Listen(e, function() onEvent(e) end)
end
for _, e in ipairs({ "PLAYER_LEVEL_UP", "QUEST_TURNED_IN", "QUEST_ACCEPTED", "QUEST_REMOVED", "ZONE_CHANGED_NEW_AREA" }) do
    ns:On(e, function() onEvent(e) end)
end
-- localized quest titles of the knowledge base arrive one by one: one QUEST_TITLES refresh for a burst
local titlesPending = false
ns:Listen("QUEST_DATA_LOADED", function()
    if titlesPending or not Atlas:IsShown() then return end
    titlesPending = true
    C_Timer.After(0.2, function()
        titlesPending = false
        onEvent("QUEST_TITLES")
    end)
end)
ns:Listen("SETTINGS_CHANGED", function(_, key)
    -- /ag resetpos: back to the default place
    if key == "frames" and frame then UI.RestorePosition(frame, "atlas", "CENTER", "CENTER", 0, 40) end
end)
