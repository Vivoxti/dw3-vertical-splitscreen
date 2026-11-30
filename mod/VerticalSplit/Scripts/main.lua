-- Vertical Split Screen for DYNASTY WARRIORS 3: Complete Edition Remastered
-- Splits the 2-player screen side by side (P1 left, P2 right) and moves each player's HUD to their half.
-- Settings are changed in game: F8 picks the setting (shown on screen), [ and ] change it.
-- Settings: split side by side / top-bottom, and per player: wider view (side-by-side mode only),
-- own HP gauge, strong enemy's gauge and minimap block scale; one scale for all overhead gauges.
-- They are saved to settings.txt next to this mod. Requires UE4SS.

local MOD_NAME = "VerticalSplit"
local VERSION = "1.4.1"

local Config = {
    VerticalSplit = true,  -- default mode when settings.txt doesn't exist yet

    -- Controls: SelectKey moves to the next setting and shows it, Down/Up change it.
    SelectKey = Key.F8,
    DownKey = Key.OEM_FOUR, -- [
    UpKey = Key.OEM_SIX,    -- ]

    -- FOV widening in percent of the view size (camera overscan), side-by-side mode only.
    -- Applied on top of the game's own camera, so its zooms keep working. 0 = the game's default view.
    FovStep = 5,
    FovMin = 0,
    FovMax = 50,

    -- HUD scale in percent, per player, both split modes: own HP gauge, strong enemy's gauge, minimap block.
    GaugeScaleStep = 10,
    GaugeScaleMin = 50,
    GaugeScaleMax = 200,

    -- Scale in percent of the HP bars and names above officers' and soldiers' heads, one for both players:
    -- the game draws each of them once, as a panel in the 3D world that both cameras see.
    -- Shrinking only: the panel has a fixed size, a bigger gauge gets cut off at its edges.
    HeadScaleStep = 5,
    HeadScaleMin = 30,
    HeadScaleMax = 100,
    -- Height of the point the gauges shrink toward, 0 = panel top, 1 = panel bottom (right above the head).
    -- Lower values keep a smaller gauge higher above the head.
    HeadPivotY = 0.5,

    -- Battle message bars (event notices, officers' lines) in side-by-side mode: one per player,
    -- across that player's half, BarGap HUD units above the top of their HP gauge.
    BarGap = 8,
    BarFallbackY = 0.8, -- bar position in screen height if the HP gauge can't be measured
    TalkWidth = 1300,   -- width of the officers' lines (portrait + text); shrunk if the half is narrower
    TalkTextWidth = 1000, -- an officer's line longer than this wraps onto the next line
    BarMargin = 0.03,   -- event notices wrap this far (share of the half's width) from each side of the half
    BarFadeSeconds = 0.15, -- fade in / out time of the message text (no background, no other animation)

    HintSeconds = 3,
}

---------------------------------------------------------------------------
-- helpers

local function log(fmt, ...)
    print(string.format("[%s] " .. fmt .. "\n", MOD_NAME, ...))
end

local function try(f, ...)
    local ok, r = pcall(f, ...)
    if ok then return r end
    return nil
end

local function prop(obj, name)
    return try(function() return obj[name] end)
end

local function valid(o)
    return o ~= nil and try(function() return o:IsValid() end) == true
end

local function nameOf(o) return try(function() return o:GetFName():ToString() end) or "?" end
local function classOf(o) return try(function() return o:GetClass():GetFName():ToString() end) or "?" end
local function fullName(o) return try(function() return o:GetFullName() end) or "?" end

local ClassCache = {}
local function isA(o, path)
    local c = ClassCache[path]
    if not valid(c) then
        c = StaticFindObject(path)
        ClassCache[path] = c
    end
    return valid(c) and try(function() return o:IsA(c) end) == true
end

local function guarded(fn)
    return function()
        local ok, err = pcall(fn)
        if not ok then log("error: %s", tostring(err)) end
    end
end

local function inGameThread(fn)
    ExecuteInGameThread(guarded(fn))
end

-- Runs fn on the game thread after ms. Not ExecuteWithDelay: that calls back into Lua from its own
-- thread while the game thread runs our per-frame loop, which can corrupt the Lua state and crash.
local function delayed(ms, fn)
    ExecuteInGameThreadWithDelay(ms, guarded(fn))
end

local ModDir = (function()
    local src = debug.getinfo(1, "S").source:gsub("^@", "")
    return src:match("^(.*)[/\\]Scripts[/\\][^/\\]*$") or "."
end)()

---------------------------------------------------------------------------
-- settings file: split mode + per-player FOV and gauge scale

local FovOffset = { 0, 0 }
local GaugeOrder = { "Hp", "Enemy", "Map" }
local GaugeLabel = { Hp = "HP gauge", Enemy = "Enemy gauge", Map = "Minimap" }
local GaugeScale = { Hp = { 100, 100 }, Enemy = { 100, 100 }, Map = { 100, 100 } }
local HeadScale = 100
local SettingsFile = ModDir .. "/settings.txt"
local LegacyFovFile = ModDir .. "/fov.txt" -- v1.1.0

local function LoadSettings()
    local f = io.open(SettingsFile, "r") or io.open(LegacyFovFile, "r")
    if not f then return end
    for line in f:lines() do
        local key, v = line:match("^%s*(%w+)%s*=%s*(-?%d+%.?%d*)")
        v = tonumber(v)
        if key == "Vertical" and v then
            Config.VerticalSplit = v ~= 0
        elseif key == "HeadScale" and v then
            HeadScale = math.max(Config.HeadScaleMin, math.min(Config.HeadScaleMax, v))
        elseif key and v then
            local i = tonumber(key:match("^P(%d)$"))
            if i and FovOffset[i] then FovOffset[i] = math.max(Config.FovMin, math.min(Config.FovMax, v)) end
            local kind, p = key:match("^(%a+)ScaleP(%d)$")
            local scale = GaugeScale[kind]
            p = tonumber(p)
            if scale and scale[p] then scale[p] = math.max(Config.GaugeScaleMin, math.min(Config.GaugeScaleMax, v)) end
        end
    end
    f:close()
    log("settings: %s split, FOV P1 +%g%%, P2 +%g%%, HP gauge P1 %g%%, P2 %g%%, enemy gauge P1 %g%%, P2 %g%%, "
        .. "minimap P1 %g%%, P2 %g%%, overhead gauges %g%%", Config.VerticalSplit and "vertical" or "horizontal",
        FovOffset[1], FovOffset[2], GaugeScale.Hp[1], GaugeScale.Hp[2], GaugeScale.Enemy[1], GaugeScale.Enemy[2],
        GaugeScale.Map[1], GaugeScale.Map[2], HeadScale)
end

local function SaveSettings()
    local f = io.open(SettingsFile, "w")
    if not f then
        log("cannot write %s", SettingsFile)
        return
    end
    f:write(string.format("Vertical=%d\nP1=%g\nP2=%g\n", Config.VerticalSplit and 1 or 0, FovOffset[1], FovOffset[2]))
    for _, kind in ipairs(GaugeOrder) do
        for i, s in ipairs(GaugeScale[kind]) do f:write(string.format("%sScaleP%d=%g\n", kind, i, s)) end
    end
    f:write(string.format("HeadScale=%g\n", HeadScale))
    f:close()
end

---------------------------------------------------------------------------
-- splitscreen orientation

local function ApplySplitLayout()
    local settings = StaticFindObject("/Script/EngineSettings.Default__GameMapsSettings")
    if not valid(settings) then
        log("GameMapsSettings not found, split orientation unchanged")
        return
    end
    -- ETwoPlayerSplitScreenType: 0 = Horizontal (top/bottom), 1 = Vertical (side by side)
    settings.TwoPlayerSplitscreenLayout = Config.VerticalSplit and 1 or 0

    -- the engine only reads the setting when it lays out the player viewports; toggling the
    -- splitscreen override makes it re-layout right now (skipped if the game itself disabled splitscreen)
    local gvc = FindFirstOf("GameViewportClient")
    if valid(gvc) and try(function() return gvc:IsSplitscreenForceDisabled() end) == false then
        gvc:SetForceDisableSplitscreen(true)
        gvc:SetForceDisableSplitscreen(false)
    end
    log("2P split: %s", Config.VerticalSplit and "vertical" or "horizontal")
end

---------------------------------------------------------------------------
-- HUD relayout

-- visit(widget, ctx) for every widget below root, descending into child UserWidgets;
-- visit returns false to skip the widget's children, or a new ctx for them
local function walk(w, visit, ctx)
    if not valid(w) then return end
    local r = visit(w, ctx)
    if r == false then return end
    ctx = r or ctx
    if isA(w, "/Script/UMG.UserWidget") then
        local tree = prop(w, "WidgetTree")
        if valid(tree) then walk(prop(tree, "RootWidget"), visit, ctx) end
    elseif isA(w, "/Script/UMG.PanelWidget") then
        local slots = prop(w, "Slots")
        if slots then
            slots:ForEach(function(_, e)
                local s = e:get()
                if valid(s) then walk(prop(s, "Content"), visit, ctx) end
            end)
        end
    end
end

local LEFT = { Minimum = { X = 0.0, Y = 0.0 }, Maximum = { X = 0.5, Y = 1.0 } }
local RIGHT = { Minimum = { X = 0.5, Y = 0.0 }, Maximum = { X = 1.0, Y = 1.0 } }

-- widgets inside BP_2d_hud_multi -> half of the screen they belong to (P1 = left, P2 = right)
local HalfTargets = {
    BP_parts_2d_hud_split_screen_up = LEFT,
    BP_parts_2d_hud_split_screen_down = RIGHT,
    BP_parts_count_1000ko_direction_up = LEFT,
    BP_parts_count_1000ko_direction_down = RIGHT,
}

local Saved = {} -- slot full name -> original (top/bottom) layout

local function saveSlot(slot)
    local key = fullName(slot)
    if Saved[key] then return end
    local ld = slot.LayoutData
    Saved[key] = {
        Anchors = { Minimum = { X = ld.Anchors.Minimum.X, Y = ld.Anchors.Minimum.Y }, Maximum = { X = ld.Anchors.Maximum.X, Y = ld.Anchors.Maximum.Y } },
        Offsets = { Left = ld.Offsets.Left, Top = ld.Offsets.Top, Right = ld.Offsets.Right, Bottom = ld.Offsets.Bottom },
        Alignment = { X = ld.Alignment.X, Y = ld.Alignment.Y },
        AutoSize = slot.bAutoSize,
    }
end

local function setCanvasLayout(slot, l)
    slot:SetAutoSize(l.AutoSize or false)
    slot:SetAnchors(l.Anchors)
    slot:SetOffsets(l.Offsets)
    slot:SetAlignment(l.Alignment)
end

local RelayoutBars -- message bars, below

local function RelayoutMultiHud(hud, sideBySide)
    local tree = prop(hud, "WidgetTree")
    if not valid(tree) then return end
    local done = 0
    walk(prop(tree, "RootWidget"), function(w)
        local target = HalfTargets[nameOf(w)]
        local slot = prop(w, "Slot")
        if target and valid(slot) and classOf(slot) == "CanvasPanelSlot" then
            saveSlot(slot)
            if sideBySide then
                setCanvasLayout(slot, { Anchors = target, Offsets = { Left = 0, Top = 0, Right = 0, Bottom = 0 }, Alignment = { X = 0, Y = 0 }, AutoSize = false })
            else
                setCanvasLayout(slot, Saved[fullName(slot)])
            end
            done = done + 1
        end
    end)
    log("2P HUD %s (%d widgets)", sideBySide and "side by side" or "original", done)
    if RelayoutBars then
        local ok, err = pcall(RelayoutBars, hud, sideBySide)
        if not ok then log("message bars error: %s", tostring(err)) end
    end
end

local function RelayoutAll()
    for _, hud in ipairs(FindAllOf("BP_2d_hud_multi_C") or {}) do
        RelayoutMultiHud(hud, Config.VerticalSplit)
    end
end

---------------------------------------------------------------------------
-- per-player gauge scale (own HP gauge, strong enemy's gauge, minimap block)

local PartPlayer = { BP_parts_2d_hud_split_screen_up = 1, BP_parts_2d_hud_split_screen_down = 2 }

-- gauge widget class -> setting it follows + pivot (the corner it grows from)
local TOP_LEFT, BOTTOM_LEFT = { X = 0, Y = 0 }, { X = 0, Y = 1 }
local TOP_RIGHT, BOTTOM_RIGHT = { X = 1, Y = 0 }, { X = 1, Y = 1 }
local GaugeClasses = {
    bp_parts_gauge_pc_multi_C = { kind = "Hp", pivot = BOTTOM_LEFT },
    bp_parts_gauge_pc_C = { kind = "Hp", pivot = BOTTOM_LEFT },
    BP_parts_gauge_enemy_multi_C = { kind = "Enemy", pivot = TOP_LEFT },
    BP_parts_gauge_enemy_C = { kind = "Enemy", pivot = TOP_LEFT },
    BP_parts_minimap_C = { kind = "Map", pivot = TOP_RIGHT },
    -- morale bar right above the minimap: grows up from the same edge, so the two stay together
    BP_parts_gauge_moral_C = { kind = "Map", pivot = BOTTOM_RIGHT },
}
local Gauges = {} -- { w = gauge widget, kind, pivot, i = player index }

-- list of { w, kind, pivot, i }; gauges nested inside another gauge are left to their parent
local function findGauges(hud)
    local found, loose = {}, {} -- class -> player index -> widget / class -> widgets outside the player parts
    walk(prop(prop(hud, "WidgetTree"), "RootWidget"), function(w, player)
        local p = PartPlayer[nameOf(w)]
        if p then return p end
        local cls = classOf(w)
        if not GaugeClasses[cls] then return end
        if player then
            found[cls] = found[cls] or {}
            found[cls][player] = found[cls][player] or w
        else
            loose[cls] = loose[cls] or {}
            table.insert(loose[cls], w)
        end
        return false -- don't look inside a gauge
    end)
    local list = {}
    for cls, info in pairs(GaugeClasses) do
        for i, w in pairs(found[cls] or loose[cls] or {}) do -- fallback: tree order = player order
            list[#list + 1] = { w = w, kind = info.kind, pivot = info.pivot, i = i }
        end
    end
    return list
end

local function setGaugeScale(g)
    local s = GaugeScale[g.kind][g.i] / 100
    g.w:SetRenderTransformPivot(g.pivot)
    g.w:SetRenderScale({ X = s, Y = s })
end

local function ApplyGaugeScaleAll(quiet)
    local before = #Gauges
    Gauges = {}
    for _, hud in ipairs(FindAllOf("BP_2d_hud_multi_C") or {}) do
        for _, g in ipairs(findGauges(hud)) do
            if GaugeScale[g.kind][g.i] then
                setGaugeScale(g)
                Gauges[#Gauges + 1] = g
            end
        end
    end
    if not quiet or #Gauges ~= before then
        log("HP gauge P1 %g%%, P2 %g%%, enemy gauge P1 %g%%, P2 %g%%, minimap P1 %g%%, P2 %g%% (%d widgets)",
            GaugeScale.Hp[1], GaugeScale.Hp[2], GaugeScale.Enemy[1], GaugeScale.Enemy[2],
            GaugeScale.Map[1], GaugeScale.Map[2], #Gauges)
    end
end

-- After a setting change: rescale the gauges found earlier, search the HUD again only if one is gone.
local function RescaleGauges()
    local missing = #Gauges == 0
    for _, g in ipairs(Gauges) do
        if valid(g.w) then setGaugeScale(g) else missing = true end
    end
    if missing then ApplyGaugeScaleAll() end
end

-- Once a second: put the scale back if the game reset a gauge's render transform.
-- Every 5 s: look for gauges again if a scaled one is missing (e.g. the HUD was rebuilt).
local KeepTick = 0
local function KeepGaugeScale()
    KeepTick = KeepTick + 1
    local have = {}
    for _, g in ipairs(Gauges) do
        if valid(g.w) then
            have[g.kind .. g.i] = true
            local x = try(function() return g.w.RenderTransform.Scale.X end)
            if x and math.abs(x - GaugeScale[g.kind][g.i] / 100) > 0.001 then setGaugeScale(g) end
        end
    end
    if KeepTick % 5 ~= 0 then return end
    for kind, scale in pairs(GaugeScale) do
        for i, s in ipairs(scale) do
            if s ~= 100 and not have[kind .. i] then
                ApplyGaugeScaleAll(true)
                return
            end
        end
    end
end

---------------------------------------------------------------------------
-- overhead gauges (HP bars and names above heads): one scale for all of them, both players

local HeadClass = "BP_parts_gauge_head_C"
local HEAD_PIVOT = { X = 0.5, Y = Config.HeadPivotY }
local HeadWidgets = {} -- address -> widget
local HeadNew = {}     -- created since the last frame
local HeadHostLogged = false

local function headScaled(w)
    local x = try(function() return w.RenderTransform.Scale.X end)
    return x == nil or math.abs(x - HeadScale / 100) <= 0.001
end

local function setHeadScale(w)
    if headScaled(w) then return end
    local s = HeadScale / 100
    w:SetRenderTransformPivot(HEAD_PIVOT)
    w:SetRenderScale({ X = s, Y = s })
end

-- once: which component draws the gauges (a world-space WidgetComponent cuts off a bigger gauge)
local function logHeadHost()
    HeadHostLogged = true
    for _, c in ipairs(FindAllOf("WidgetComponent") or {}) do
        local w = prop(c, "Widget")
        if valid(w) and classOf(w) == HeadClass then
            log("overhead gauges drawn by %s, space %s", fullName(c), tostring(prop(c, "Space")))
            return
        end
    end
    log("overhead gauges: not drawn by a WidgetComponent")
end

local function ApplyHeadScaleAll()
    HeadWidgets = {}
    local n = 0
    for _, w in ipairs(FindAllOf(HeadClass) or {}) do
        if valid(w) then
            HeadWidgets[w:GetAddress()] = w
            setHeadScale(w)
            n = n + 1
        end
    end
    log("overhead gauges %g%% (%d widgets)", HeadScale, n)
    if n > 0 and HeadScale ~= 100 and not HeadHostLogged then logHeadHost() end
end

-- Every frame: scale the gauges created since the last one. With check (once a second): put the
-- scale back if the game reset it. Nothing to do at 100%, new widgets already have it.
local function KeepHeadScale(check)
    local new = HeadNew
    HeadNew = {}
    if HeadScale == 100 then return end
    for _, w in ipairs(new) do
        if valid(w) then
            HeadWidgets[w:GetAddress()] = w
            setHeadScale(w)
        end
    end
    if not check then return end
    for addr, w in pairs(HeadWidgets) do
        if valid(w) then setHeadScale(w) else HeadWidgets[addr] = nil end
    end
end

---------------------------------------------------------------------------
-- per-player FOV

local GameEngine
local function localPlayerCameras()
    if not valid(GameEngine) then GameEngine = FindFirstOf("GameEngine") end
    local gi = valid(GameEngine) and prop(GameEngine, "GameInstance")
    local lps = valid(gi) and prop(gi, "LocalPlayers")
    local cams = {}
    if lps then
        local n = 0 -- own counter: player order = LocalPlayers order (P1 first)
        lps:ForEach(function(_, e)
            n = n + 1
            local lp = e:get()
            local pc = valid(lp) and prop(lp, "PlayerController")
            local pcm = valid(pc) and prop(pc, "PlayerCameraManager")
            if valid(pcm) then cams[n] = pcm end
        end)
    end
    return cams
end

-- The game animates CameraComponent.FieldOfView itself (it interpolates from the current value),
-- so writing to it fights the game. Instead we use the camera's Overscan, which widens the view
-- frustum by a fraction on top of the FOV and is never touched by the game. Only player pawns'
-- cameras are changed; cutscene cameras keep their authored framing.
local Cams = {} -- player index -> { vt = view target address, cam = CameraComponent, orig, applied }

local function findViewCamera(vt)
    local best
    for _, c in ipairs(FindAllOf("CameraComponent") or {}) do
        local owner = try(function() return c:GetOwner() end)
        if valid(owner) and owner:GetAddress() == vt:GetAddress() then
            if try(function() return c:IsActive() end) then return c end
            best = best or c
        end
    end
    return best
end

local function cameraFor(i, pcm)
    local vt = try(function() return pcm.ViewTarget.Target end)
    if not valid(vt) then return nil end
    local vtAddr = vt:GetAddress()
    local e = Cams[i]
    if e and e.vt == vtAddr then
        if valid(e.cam) then return e end
        -- no camera found for this view target: retry only every ~5 s, FindAllOf is not free
        e.retry = (e.retry or 0) + 1
        if e.retry < 300 then return nil end
    end
    -- switching view target: give the previous camera its original overscan back
    if e and valid(e.cam) and e.applied then try(function() e.cam.Overscan = e.orig end) end
    local cam = isA(vt, "/Script/Engine.Pawn") and findViewCamera(vt) or nil
    e = { vt = vtAddr, cam = cam, orig = valid(cam) and prop(cam, "Overscan") or 0 }
    Cams[i] = e
    return valid(cam) and e or nil
end

local function wantedFov(i)
    return Config.VerticalSplit and (FovOffset[i] or 0) or 0
end

local function overscanApplied(i)
    return Cams[i] and Cams[i].applied and Cams[i].applied ~= 0
end

local Frame = 0
local function ApplyFov()
    Frame = Frame + 1
    if wantedFov(1) == 0 and wantedFov(2) == 0 and not overscanApplied(1) and not overscanApplied(2) then
        return
    end
    for i, pcm in pairs(localPlayerCameras()) do
        local e = cameraFor(i, pcm)
        if e then
            local want = wantedFov(i) / 100
            -- write only when the wanted value changes; re-check once a second in case something resets it
            if e.applied ~= want or Frame % 60 == 0 then
                if prop(e.cam, "Overscan") ~= want then
                    e.cam.Overscan = want
                    try(function() e.cam.bCropOverscan = false end)
                    try(function() e.cam.bScaleResolutionWithOverscan = false end)
                end
                if e.applied ~= want then
                    log("P%d FOV +%g%% (%s)", i, wantedFov(i), fullName(e.cam))
                end
                e.applied = want
            end
        end
    end
end

---------------------------------------------------------------------------
-- battle message bars: event notices (BP_parts_smes) and officers' lines with portrait (BP_talk).
-- The 2P HUD has one of each, stretched across the middle of the screen. In side-by-side mode the
-- game's bar keeps running (its timing and message queue) but is drawn far above the screen; each player gets
-- a copy in their half right above their HP gauge. The copies show only the text (and the portrait):
-- no background, no flashing, no slide/flash animations, just a short fade in and out that follows
-- when the game's bar shows a message. Messages are the same for both players: the game has one queue.

local BarNames = { "BP_parts_smes", "BP_talk" }
-- name -> { hud, orig, all, contents, copies = { P1, P2 }, slots, pairs = { per copy }, alpha, key, placed, failed }
local Bars = {}
local BAR_HALF_HEIGHT = 30 -- the bars are 60 units high, centered on their anchor
local BAR_VISIBLE, BAR_COLLAPSED, BAR_HIDDEN, BAR_HIT_TEST_INVISIBLE = 0, 1, 2, 3

local function hudRoot(hud)
    local tree = prop(hud, "WidgetTree")
    local root = valid(tree) and prop(tree, "RootWidget")
    if valid(root) and isA(root, "/Script/UMG.CanvasPanel") then return root end
end

local function canvasChild(root, name)
    local found
    local slots = prop(root, "Slots")
    if not slots then return nil end
    slots:ForEach(function(_, e)
        local s = e:get()
        local c = valid(s) and prop(s, "Content")
        if valid(c) and nameOf(c) == name then found = c end
    end)
    return found
end

-- widgets in tree order, each with whether it is inside the background ("base" panel)
local function flatten(w)
    local list = {}
    -- ctx is a string: walk() treats a returned false as "skip the children"
    walk(w, function(x, ctx)
        local inBase = ctx == "base" or nameOf(x) == "base"
        list[#list + 1] = { w = x, base = inBase }
        return inBase and "base" or "out"
    end, "out")
    return list
end

-- original and copy widgets matched by tree order (same class, so same tree)
local function makePairs(orig, copy)
    local a, b = flatten(orig), flatten(copy)
    if #a == 0 or #a ~= #b then return nil end
    local list = {}
    for k = 1, #a do
        local o, c = a[k].w, b[k].w
        if classOf(o) ~= classOf(c) then return nil end
        local kind
        if isA(o, "/Script/UMG.TextBlock") or isA(o, "/Script/UMG.RichTextBlock") then
            kind = "text"
        elseif isA(o, "/Script/UMG.Image") then
            kind = "image"
        end
        list[k] = { o = o, c = c, kind = kind, base = a[k].base, root = (k == 1) }
    end
    return list
end

local function findNamed(orig, name)
    for _, e in ipairs(flatten(orig)) do
        if nameOf(e.w) == name then return e.w end
    end
end

local function near(a, b) return math.abs(a - b) < 0.001 end

-- what the game's bar would show: texts, portrait and which of them are visible
local function contentKey(pairs)
    local parts = {}
    for _, p in ipairs(pairs) do
        if not p.root and not p.base then
            parts[#parts + 1] = tostring(p.o:GetVisibility())
            if p.kind == "text" then
                parts[#parts + 1] = p.o:GetText():ToString()
            elseif p.kind == "image" then
                local res = p.o.Brush.ResourceObject
                parts[#parts + 1] = valid(res) and tostring(res:GetAddress()) or "-"
            end
        end
    end
    return table.concat(parts, "\1")
end

-- copy the game's content into a copy; background hidden, everything else fully opaque and still
local function syncCopy(pairs)
    for _, p in ipairs(pairs) do
        if not p.root then
            local c = p.c
            if p.base then
                if c:GetVisibility() ~= BAR_COLLAPSED then c:SetVisibility(BAR_COLLAPSED) end
            else
                local v = p.o:GetVisibility()
                if c:GetVisibility() ~= v then c:SetVisibility(v) end
                if not near(c.RenderOpacity, 1) then c:SetRenderOpacity(1) end
                if p.kind == "text" then
                    local s = p.o:GetText():ToString()
                    if s ~= p.text then
                        p.text = s
                        c:SetText(FText(s))
                    end
                elseif p.kind == "image" then
                    local res = p.o.Brush.ResourceObject -- officer portrait changes per line
                    local addr = valid(res) and res:GetAddress() or 0
                    if addr ~= p.res then
                        p.res = addr
                        if addr ~= 0 then c:SetBrushResourceObject(res) end
                    end
                    local a = c.ColorAndOpacity
                    if not near(a.A, 1) then c:SetColorAndOpacity({ R = a.R, G = a.G, B = a.B, A = 1 }) end
                end
            end
        end
    end
end

-- true while the game's bar shows a message: it is on (collapsed between messages) and its own
-- (native) fade times its appear/disappear animations is at least GAME_SHOWN
local GAME_SHOWN = 0.3
local function gameShows(b)
    local v = b.orig:GetVisibility()
    if v == BAR_COLLAPSED or v == BAR_HIDDEN then return false end
    local a = valid(b.all) and b.all.RenderOpacity or 1
    local c = valid(b.contents) and b.contents.RenderOpacity or 1
    return b.orig.RenderOpacity * a * c >= GAME_SHOWN
end

local Statics
local function frameSeconds(ctx)
    if not valid(Statics) then Statics = StaticFindObject("/Script/Engine.Default__GameplayStatics") end
    local dt = try(function() return Statics:GetWorldDeltaSeconds(ctx) end)
    if not dt or dt <= 0 or dt > 0.25 then dt = 1 / 60 end
    return dt
end

-- The game's bar keeps running in its place but is drawn far above the screen. Only the render
-- offset moves: Slate stops ticking (and animating) a widget whose layout is off screen.
local ORIG_HIDE_Y = -20000
local function hideOriginal(b)
    local t = b.orig.RenderTransform.Translation
    if not (near(t.X, 0) and near(t.Y, ORIG_HIDE_Y)) then
        b.orig:SetRenderTranslation({ X = 0, Y = ORIG_HIDE_Y })
    end
end

-- Long messages wrap onto a second line. These are set before the copy is built: Slate takes them
-- from the widget then. Returns how many text widgets took them.
local function prepWrap(copy, name)
    local done = 0
    for _, e in ipairs(flatten(copy)) do
        local w = e.w
        if not e.base and (isA(w, "/Script/UMG.RichTextBlock") or isA(w, "/Script/UMG.TextBlock")) then
            local ok = try(function()
                if name == "BP_talk" then
                    w.WrapTextAt = Config.TalkTextWidth -- its box sizes itself to the text: wrap at a fixed width
                else
                    w.AutoWrapText = true -- wraps at the width of its box (the player's half)
                    w.Justification = 1   -- centered lines
                end
                return true
            end)
            if ok then done = done + 1 end
        end
    end
    return done
end

-- the event notice's text boxes: fixed height, centered on the bar
local function textBoxes(copy)
    local list = {}
    for _, e in ipairs(flatten(copy)) do
        local slot = not e.base and nameOf(e.w):find("^Contents") and prop(e.w, "Slot")
        if valid(slot) and classOf(slot) == "CanvasPanelSlot" and not slot.bAutoSize then
            local ld = slot.LayoutData
            list[#list + 1] = { w = e.w, slot = slot,
                anchors = { Minimum = { X = ld.Anchors.Minimum.X, Y = ld.Anchors.Minimum.Y },
                            Maximum = { X = ld.Anchors.Maximum.X, Y = ld.Anchors.Maximum.Y } },
                align = { X = ld.Alignment.X, Y = ld.Alignment.Y },
                top = ld.Offsets.Top, height = ld.Offsets.Bottom }
        end
    end
    return list
end

-- A text box grows upward when its text wraps, so the last line stays where a single line was.
-- The text's own size is known from the frame after it is set; the copy is still nearly clear then.
local function fitBoxes(b, i)
    local m = b.margin or 0
    for _, x in ipairs(b.boxes and b.boxes[i] or {}) do
        local d = try(function() return x.w:GetDesiredSize() end)
        local h = math.max(x.height, d and d.Y or 0)
        if not (x.h and near(x.h, h) and x.m == m) then
            x.h, x.m = h, m
            setCanvasLayout(x.slot, {
                Anchors = x.anchors,
                Offsets = { Left = m, Top = x.top + (1 - x.align.Y) * (x.height - h), Right = m, Bottom = h },
                Alignment = x.align,
                AutoSize = false,
            })
        end
    end
end

local function updateBar(b, dt)
    hideOriginal(b)
    for _, c in ipairs(b.copies) do
        if c:IsAnyAnimationPlaying() then c:StopAllAnimations() end
    end

    local key = gameShows(b) and contentKey(b.pairs[1]) or nil
    -- new content waits until the old one has faded out
    if b.alpha == 0 and key and key ~= b.key then
        for _, pl in ipairs(b.pairs) do syncCopy(pl) end
        b.key = key
    end
    local target = (key ~= nil and key == b.key) and 1 or 0

    local step = dt / math.max(Config.BarFadeSeconds, 0.01)
    local alpha = b.alpha
    if target > alpha then
        alpha = math.min(1, alpha + step)
    elseif target < alpha then
        alpha = math.max(0, alpha - step)
    end
    b.alpha = alpha
    if alpha == 0 then b.key = nil end
    local vis = alpha > 0 and BAR_HIT_TEST_INVISIBLE or BAR_COLLAPSED
    for i, c in ipairs(b.copies) do
        if c:GetVisibility() ~= vis then c:SetVisibility(vis) end
        if not near(c.RenderOpacity, alpha) then c:SetRenderOpacity(alpha) end
        if alpha > 0 then fitBoxes(b, i) end
    end
end

local WidgetLib, LayoutLib

-- top of player i's HP gauge as a fraction of the screen height: the gauge grows up from the
-- bottom edge with its scale, at 100% its top is at BarFallbackY
local function gaugeTop(i)
    local s = (GaugeScale.Hp[i] or 100) / 100
    return 1 - (1 - Config.BarFallbackY) * s
end

-- half of the screen width in HUD units (nil if unknown)
local function halfWidth(ctx)
    return try(function()
        if not valid(LayoutLib) then LayoutLib = StaticFindObject("/Script/UMG.Default__WidgetLayoutLibrary") end
        local size = LayoutLib:GetViewportSize(ctx)
        local scale = LayoutLib:GetViewportScale(ctx)
        if size.X > 0 and scale > 0 then return size.X / scale / 2 end
    end)
end

local PlacedLog = ""
local function PlaceBars(force)
    if not next(Bars) then return end
    local hud = FindFirstOf("BP_2d_hud_multi_C")
    local half = valid(hud) and halfWidth(hud)
    local ys = { gaugeTop(1), gaugeTop(2) }
    local talkScale = half and math.min(1, half * 0.96 / Config.TalkWidth) or 1
    for name, b in pairs(Bars) do
        b.margin = half and math.floor(half * Config.BarMargin + 0.5) or 0
        for i, slot in ipairs(b.slots or {}) do
            local y = ys[i]
            if valid(slot) and (force or not b.placed[i] or math.abs(b.placed[i] - y) > 0.002) then
                b.placed[i] = y
                setCanvasLayout(slot, {
                    Anchors = { Minimum = { X = (i - 1) * 0.5, Y = y }, Maximum = { X = i * 0.5, Y = y } },
                    Offsets = { Left = 0, Top = -(BAR_HALF_HEIGHT + Config.BarGap), Right = 0, Bottom = 2 * BAR_HALF_HEIGHT },
                    Alignment = { X = 0.5, Y = 0.5 },
                    AutoSize = false,
                })
            end
        end
        if name == "BP_talk" and b.copies and (force or not b.scale or not near(b.scale, talkScale)) then
            b.scale = talkScale
            for _, w in ipairs(b.copies) do
                if valid(w) then
                    w:SetRenderTransformPivot({ X = 0.5, Y = 1 })
                    w:SetRenderScale({ X = talkScale, Y = talkScale })
                end
            end
        end
    end
    local msg = string.format("message bars: P1 at %.3f, P2 at %.3f of screen height, officers' lines %.0f%%%s",
        ys[1], ys[2], talkScale * 100, half and "" or " (screen width unknown)")
    if msg ~= PlacedLog then
        PlacedLog = msg
        log("%s", msg)
    end
end

local function createCopy(hud, orig)
    if not valid(WidgetLib) then WidgetLib = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary") end
    local pc = try(function() return hud:GetOwningPlayer() end)
    if not valid(pc) then pc = FindFirstOf("PlayerController") end
    local copy = try(function() return WidgetLib:Create(hud, orig:GetClass(), pc) end)
    return valid(copy) and copy or nil
end

local function dropBar(b)
    if not b then return end
    for _, c in ipairs(b.copies or {}) do
        if valid(c) then try(function() c:RemoveFromParent() end) end
    end
    if valid(b.orig) and b.origOffset then
        try(function() b.orig:SetRenderTranslation(b.origOffset) end)
    end
end

local function makeBar(hud, root, name, orig)
    local t = orig.RenderTransform.Translation
    local b = { hud = fullName(hud), orig = orig, copies = {}, slots = {}, pairs = {}, placed = {}, alpha = 0,
        all = findNamed(orig, "All"), contents = findNamed(orig, "Contents"),
        origOffset = near(t.Y, ORIG_HIDE_Y) and { X = 0, Y = 0 } or { X = t.X, Y = t.Y } }
    b.boxes = {}
    local wraps = 0
    for i = 1, 2 do
        local copy = createCopy(hud, orig)
        if copy then wraps = prepWrap(copy, name) end
        local slot = copy and root:AddChildToCanvas(copy)
        local pl = valid(slot) and makePairs(orig, copy)
        if not pl then
            if copy then try(function() copy:RemoveFromParent() end) end
            dropBar(b)
            log("%s: cannot make the per-player copies, the game's own bar stays", name)
            return { hud = b.hud, orig = orig, failed = true }
        end
        copy:SetVisibility(BAR_COLLAPSED)
        copy:SetRenderOpacity(0)
        -- the copy never gets a message: keep its blueprint Tick (message timer) from running anything
        try(function() copy.bHasScriptImplementedTick = false end)
        if prop(copy, "DefaultTimeSec") then try(function() copy.DefaultTimeSec = 1e9 end) end
        local ok, err = pcall(syncCopy, pl) -- hides the background right away
        if not ok then log("%s: %s", name, tostring(err)) end
        b.copies[i], b.slots[i], b.pairs[i] = copy, slot, pl
        b.boxes[i] = textBoxes(copy)
    end
    hideOriginal(b)
    log("%s: per-player copies made (%d widgets each, %d texts wrap)", name, #b.pairs[1], wraps)
    return b
end

RelayoutBars = function(hud, sideBySide)
    local root = hudRoot(hud)
    if not root then return end
    local key = fullName(hud)
    for _, name in ipairs(BarNames) do
        local orig = canvasChild(root, name)
        local b = Bars[name]
        if sideBySide then
            local current = b and b.hud == key and valid(b.orig)
                and (b.failed or (valid(b.copies[1]) and valid(b.copies[2])))
            if valid(orig) and not current then
                dropBar(b)
                Bars[name] = makeBar(hud, root, name, orig)
            end
        else
            dropBar(b)
            Bars[name] = nil
        end
    end
    if sideBySide then PlaceBars(true) end
end

-- every frame in side-by-side mode; re-place the bars twice a second (HP gauge scale may change)
local function UpdateBars()
    if not Config.VerticalSplit or not next(Bars) then return end
    local dt
    for name, b in pairs(Bars) do
        if not b.failed then
            if valid(b.orig) and valid(b.copies[1]) and valid(b.copies[2]) then
                dt = dt or frameSeconds(b.orig)
                local ok, err = pcall(updateBar, b, dt)
                if not ok and not b.errorLogged then
                    b.errorLogged = true
                    log("%s: %s", name, tostring(err))
                end
            else
                dropBar(b) -- HUD gone; RelayoutBars makes new copies with the next HUD
                Bars[name] = nil
            end
        end
    end
    if Frame % 30 == 15 then PlaceBars(false) end
end

---------------------------------------------------------------------------
-- on-screen hint inside the 2P HUD (one text per player, placed in that player's view)

local Hints = {}    -- player index -> { hud, text, slot }
local HintGen = { 0, 0 }
local VIS_COLLAPSED, VIS_HIT_TEST_INVISIBLE = 1, 3

local function findHudFont(hud)
    local font
    walk(prop(prop(hud, "WidgetTree"), "RootWidget"), function(w)
        if not font and classOf(w) == "TextBlock" then font = prop(w, "Font") end
    end)
    return font
end

local function hintAnchor(i)
    if Config.VerticalSplit then
        return (i == 1) and 0.25 or 0.75, 0.08 -- top center of the left/right half
    end
    return 0.5, (i == 1) and 0.06 or 0.56     -- top center of the upper/lower half
end

local function hintText(i)
    local hud = FindFirstOf("BP_2d_hud_multi_C")
    if not valid(hud) then return nil end
    local h = Hints[i]
    if not (h and h.hud == fullName(hud) and valid(h.text)) then
        local tree = prop(hud, "WidgetTree")
        local root = valid(tree) and prop(tree, "RootWidget")
        if not valid(root) or not isA(root, "/Script/UMG.CanvasPanel") then return nil end
        local text = StaticConstructObject(StaticFindObject("/Script/UMG.TextBlock"), tree)
        if not valid(text) then return nil end
        local font = findHudFont(hud)
        if font then try(function() text:SetFont(font) end) end
        try(function() text:SetShadowOffset({ X = 2, Y = 2 }) end)
        try(function() text:SetShadowColorAndOpacity({ R = 0, G = 0, B = 0, A = 0.85 }) end)
        local slot = root:AddChildToCanvas(text)
        slot:SetAlignment({ X = 0.5, Y = 0.5 })
        slot:SetOffsets({ Left = 0, Top = 0, Right = 0, Bottom = 0 })
        slot:SetAutoSize(true)
        slot:SetZOrder(100)
        text:SetVisibility(VIS_COLLAPSED)
        h = { hud = fullName(hud), text = text, slot = slot }
        Hints[i] = h
    end
    local x, y = hintAnchor(i)
    h.slot:SetAnchors({ Minimum = { X = x, Y = y }, Maximum = { X = x, Y = y } })
    return h.text
end

local function ShowHint(i, msg)
    local text = hintText(i)
    if not text then return end
    text:SetText(FText(msg))
    text:SetVisibility(VIS_HIT_TEST_INVISIBLE)
    HintGen[i] = HintGen[i] + 1
    local gen = HintGen[i]
    delayed(Config.HintSeconds * 1000, function()
        if HintGen[i] == gen and valid(text) then text:SetVisibility(VIS_COLLAPSED) end
    end)
end

---------------------------------------------------------------------------
-- settings menu: F8 picks a setting, [ / ] change it

local function ToggleSplit()
    Config.VerticalSplit = not Config.VerticalSplit
    SaveSettings()
    ApplySplitLayout()
    RelayoutAll()
    -- FOV follows automatically: ApplyFov drops the widening in horizontal mode
end

local function ChangeFov(i, dir)
    FovOffset[i] = math.max(Config.FovMin, math.min(Config.FovMax, FovOffset[i] + dir * Config.FovStep))
    SaveSettings()
end

local function ChangeGaugeScale(kind, i, dir)
    local scale = GaugeScale[kind]
    scale[i] = math.max(Config.GaugeScaleMin, math.min(Config.GaugeScaleMax, scale[i] + dir * Config.GaugeScaleStep))
    SaveSettings()
    RescaleGauges()
end

local function ChangeHeadScale(dir)
    HeadScale = math.max(Config.HeadScaleMin, math.min(Config.HeadScaleMax, HeadScale + dir * Config.HeadScaleStep))
    SaveSettings()
    ApplyHeadScaleAll()
end

-- player = whose half shows the hint (nil = both); sideBySideOnly = skipped in top/bottom mode
local Settings = {
    {
        label = "Split",
        value = function() return Config.VerticalSplit and "side by side" or "top / bottom" end,
        change = function() ToggleSplit() end,
    },
    {
        label = "Overhead gauges",
        value = function() return string.format("%g%%", HeadScale) end,
        change = function(dir) ChangeHeadScale(dir) end,
    },
}
for i = 1, 2 do
    table.insert(Settings, {
        player = i, sideBySideOnly = true, label = string.format("FOV P%d", i),
        value = function() return string.format("+%g%%", FovOffset[i]) end,
        change = function(dir) ChangeFov(i, dir) end,
    })
    for _, kind in ipairs(GaugeOrder) do
        table.insert(Settings, {
            player = i, label = string.format("%s P%d", GaugeLabel[kind], i),
            value = function() return string.format("%g%%", GaugeScale[kind][i]) end,
            change = function(dir) ChangeGaugeScale(kind, i, dir) end,
        })
    end
end

local Selected = 1

local function available(s)
    return not (s.sideBySideOnly and not Config.VerticalSplit)
end

local function ShowSetting()
    local s = Settings[Selected]
    local msg = string.format("%s: %s    [ / ] change, F8 next", s.label, s.value())
    if s.player then
        ShowHint(s.player, msg)
    else
        ShowHint(1, msg)
        ShowHint(2, msg)
    end
end

local function SelectNext()
    repeat
        Selected = Selected % #Settings + 1
    until available(Settings[Selected])
    ShowSetting()
end

local function ChangeSelected(dir)
    if not available(Settings[Selected]) then Selected = 1 end
    Settings[Selected].change(dir)
    ShowSetting()
end

---------------------------------------------------------------------------
-- hooks

NotifyOnNewObject("/Script/UMG.UserWidget", function(obj)
    local cls = classOf(obj)
    if cls == HeadClass then
        HeadNew[#HeadNew + 1] = obj -- scaled on the next frame, once constructed
    elseif cls == "BP_2d_hud_multi_C" then
        delayed(500, function()
            if not valid(obj) then return end
            if Config.VerticalSplit then RelayoutMultiHud(obj, true) end
            ApplyGaugeScaleAll()
        end)
    end
end)

-- The 2P HUD lives on the GameInstance and may be reused between battles;
-- re-apply after every map load in case the game resets its slots.
local RestartPending = false
RegisterHook("/Script/Engine.PlayerController:ClientRestart", function()
    if RestartPending then return end
    RestartPending = true
    delayed(1500, function()
        RestartPending = false
        if Config.VerticalSplit then RelayoutAll() end
        ApplyGaugeScaleAll()
        if HeadScale ~= 100 then ApplyHeadScaleAll() end
    end)
end)

RegisterKeyBind(Config.SelectKey, function() inGameThread(SelectNext) end)
RegisterKeyBind(Config.DownKey, function() inGameThread(function() ChangeSelected(-1) end) end)
RegisterKeyBind(Config.UpKey, function() inGameThread(function() ChangeSelected(1) end) end)

local FovErrorLogged, GaugeErrorLogged, HeadErrorLogged, BarsErrorLogged = false, false, false, false
LoopInGameThreadAfterFrames(1, function()
    local ok, err = pcall(ApplyFov)
    if not ok and not FovErrorLogged then
        FovErrorLogged = true
        log("FOV error: %s", tostring(err))
    end
    if Frame % 60 == 30 then
        ok, err = pcall(KeepGaugeScale)
        if not ok and not GaugeErrorLogged then
            GaugeErrorLogged = true
            log("gauge scale error: %s", tostring(err))
        end
    end
    ok, err = pcall(KeepHeadScale, Frame % 60 == 45)
    if not ok and not HeadErrorLogged then
        HeadErrorLogged = true
        log("overhead gauge scale error: %s", tostring(err))
    end
    ok, err = pcall(UpdateBars)
    if not ok and not BarsErrorLogged then
        BarsErrorLogged = true
        log("message bars error: %s", tostring(err))
    end
    return false
end)

LoadSettings()
inGameThread(ApplySplitLayout)
log("v%s loaded", VERSION)
