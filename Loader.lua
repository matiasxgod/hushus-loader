local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local PhysicsService = game:GetService("PhysicsService")
local Lighting = game:GetService("Lighting")
local teleportConn
local env = (getgenv and getgenv()) or _G
if env.SilentAimCleanup then
    pcall(env.SilentAimCleanup)
end
local LocalPlayer = Players.LocalPlayer
-- Xeno and Solara are blocked: kick right away with an explanation.
do
    local execName = ""
    pcall(function()
        if type(identifyexecutor) == "function" then
            execName = tostring(identifyexecutor() or "")
        end
    end)
    local lower = string.lower(execName)
    if string.find(lower, "xeno", 1, true) or string.find(lower, "solara", 1, true) then
        pcall(function()
            LocalPlayer:Kick("Solara & Xeno not supported and they never will be.")
        end)
        return
    end
end

-- Anonymous usage counter (execution count + executor name only, no user
-- data). Set ANALYTICS_URL to your deployed AnalyticsWorker URL; while it
-- still contains REPLACE_ME nothing is sent.
local ANALYTICS_URL = "https://xgod-hub-zday.matiasxgod.workers.dev"
task.spawn(function()
    if string.find(ANALYTICS_URL, "REPLACE_ME", 1, true) then
        return
    end
    pcall(function()
        local execName = "Unknown"
        if type(identifyexecutor) == "function" then
            execName = tostring(identifyexecutor() or "Unknown")
        end
        game:HttpGet(ANALYTICS_URL .. "/ping?e=" .. HttpService:UrlEncode(execName))
    end)
end)
local LEGACY_CONFIG_FILE = "SilentAimConfig.json"
local CONFIG_FOLDER = "SilentAimConfigs"
local UI_SETTINGS_FILE = "SilentAimUI.json"
local MIN_FOV, MAX_FOV = 10, 500
local WINDOW_W, WINDOW_H = 500, 380
do -- fit the window to small (phone) screens; WindUI clamps to its own minimum otherwise
    local cam = workspace.CurrentCamera
    if cam then
        local vp = cam.ViewportSize
        if vp.X > 0 and vp.Y > 0 then
            WINDOW_W = math.max(280, math.min(WINDOW_W, math.floor(vp.X) - 16))
            WINDOW_H = math.max(240, math.min(WINDOW_H, math.floor(vp.Y) - 16))
        end
    end
end
local UI_LIBRARY_URL = "https://sirius.menu/rayfield"
local THEMES = { "Default", "AmberGlow", "Amethyst", "Bloom", "DarkBlue", "Green", "Light", "Ocean", "Serenity" }
local OPT_KEYS = { "shadows", "postfx", "effects", "meshLow", "smoothPlastic", "hideDecals", "water", "quality" }
local HL_COLORS = {
    Red = Color3.fromRGB(255, 60, 60),
    Green = Color3.fromRGB(80, 230, 110),
    Blue = Color3.fromRGB(70, 130, 255),
    Yellow = Color3.fromRGB(255, 230, 60),
    Orange = Color3.fromRGB(255, 140, 40),
    Purple = Color3.fromRGB(170, 90, 255),
    White = Color3.fromRGB(255, 255, 255),
    Cyan = Color3.fromRGB(60, 230, 230),
    Pink = Color3.fromRGB(255, 110, 200),
}
local HL_VALUES = { "Red", "Green", "Blue", "Yellow", "Orange", "Purple", "White", "Cyan", "Pink", "Rainbow" }
local ESP_BOOL_KEYS = { "enabled", "box", "skeleton", "name", "hpBar", "hpText", "distance", "highlight" }
local ESP_DEFAULTS = {
    enabled = true, box = true, skeleton = false, name = true, hpBar = true, hpText = true,
    distance = true, highlight = false, maxDistance = 300, highlightColor = "Red",
}
local BIND_FIELDS = { "ToggleKey", "FOVKey", "GuiKey", "stretch", "esp" }
local TARGET_MODES = { "Nearest", "Low Health" }
local active = true
local cleaned = false
local DEFAULT_CONFIG = {
    Enabled = false,
    Mode = "Nearest",
    WallCheck = true,
    FOVEnabled = true,
    FOVRadius = 120,
    FOVVisible = true,
    ToggleKey = "F",
    FOVKey = "V",
    GuiKey = "RightControl",
}
local Config = {}
for k, v in pairs(DEFAULT_CONFIG) do
    Config[k] = v
end
local connections = {}
local targetScratch = {}
-- Shared with the Reload section: while Infinite Ammo is on, shots are
-- counted here so the server's magazine can be re-synced (silent Reload
-- remote) before it runs dry, without ever entering the reload state.
local infiniteShotSync = { enabled = false, count = 0 }
-- True while a left-mouse press that started on the menu window is held
-- (e.g. dragging it); shots are swallowed so dragging never fires.
local menuFireBlock = { active = false }
local function connect(signal, fn)
    local c = signal:Connect(fn)
    table.insert(connections, c)
    return c
end
-- Validation helpers
local function isKeyName(name)
    if type(name) ~= "string" or name == "" or name == "Unknown" then
        return false
    end
    if name == "None" then
        return true
    end
    if name == "MouseButton1" or name == "MouseButton2" or name == "MouseButton3" then
        return true
    end
    local ok, valid = pcall(function()
        return Enum.KeyCode[name] ~= nil
    end)
    return ok and valid
end
local function cleanName(text)
    if type(text) ~= "string" then
        return nil
    end
    local s = text:match("^%s*(.-)%s*$")
    if s == "" or #s > 32 or not s:match("^[%w_%- ]+$") then
        return nil
    end
    return s
end
local function validNumber(v, lo, hi)
    return type(v) == "number" and v == v and v >= lo and v <= hi
end
local function sanitizeConfig(data)
    local clean = {}
    for k, v in pairs(DEFAULT_CONFIG) do
        clean[k] = v
    end
    if type(data) ~= "table" then
        return clean
    end
    for k, v in pairs(DEFAULT_CONFIG) do
        local incoming = data[k]
        if incoming ~= nil and type(incoming) == type(v) then
            clean[k] = incoming
        end
    end
   
    if data.Mode == "FOV" then
        clean.Mode = "Nearest"
        if type(data.FOVEnabled) ~= "boolean" then
            clean.FOVEnabled = true
        end
    end
    if type(clean.FOVRadius) ~= "number" or clean.FOVRadius ~= clean.FOVRadius then
        clean.FOVRadius = DEFAULT_CONFIG.FOVRadius
    end
    clean.FOVRadius = math.clamp(clean.FOVRadius, MIN_FOV, MAX_FOV)
    if clean.Mode ~= "Nearest" and clean.Mode ~= "Low Health" then
        clean.Mode = "Nearest"
    end
    if not isKeyName(clean.ToggleKey) then
        clean.ToggleKey = DEFAULT_CONFIG.ToggleKey
    end
    if not isKeyName(clean.FOVKey) then
        clean.FOVKey = DEFAULT_CONFIG.FOVKey
    end
    if not isKeyName(clean.GuiKey) then
        clean.GuiKey = DEFAULT_CONFIG.GuiKey
    end
    return clean
end
local function applyConfig(clean)
    for k in pairs(DEFAULT_CONFIG) do
        Config[k] = clean[k]
    end
end
local function configPath(name)
    return CONFIG_FOLDER .. "/" .. name .. ".json"
end
local function readJson(path)
    if type(isfile) ~= "function" or type(readfile) ~= "function" then
        return nil
    end
    local okExists, exists = pcall(isfile, path)
    if not okExists or not exists then
        return nil
    end
    local ok, data = pcall(function()
        return HttpService:JSONDecode(readfile(path))
    end)
    if ok and type(data) == "table" then
        return data
    end
    return nil
end
local function writeJson(path, tbl)
    if type(writefile) ~= "function" then
        return false, "writefile not available"
    end
    return pcall(function()
        writefile(path, HttpService:JSONEncode(tbl))
    end)
end
local function ensureFolder()
    if type(makefolder) ~= "function" then
        return
    end
    local okIs, exists = pcall(function()
        return type(isfolder) == "function" and isfolder(CONFIG_FOLDER)
    end)
    if not (okIs and exists) then
        pcall(makefolder, CONFIG_FOLDER)
    end
end
local function listConfigNames()
    local names = {}
    if type(listfiles) ~= "function" then
        return names
    end
    local okIs, folderExists = pcall(function()
        return type(isfolder) ~= "function" or isfolder(CONFIG_FOLDER)
    end)
    if not okIs or not folderExists then
        return names
    end
    local ok, files = pcall(listfiles, CONFIG_FOLDER)
    if not ok or type(files) ~= "table" then
        return names
    end
    for _, path in ipairs(files) do
        local base = tostring(path):match("([^/\\]+)$")
        local raw = base and base:match("^(.-)%.json$")
        local name = cleanName(raw)
        if name then
            table.insert(names, name)
        end
    end
    table.sort(names)
    return names
end
local function writeConfig(name)
    ensureFolder()
    return writeJson(configPath(name), Config)
end
local function sanitizeOpt(data)
    local o = { qualityLevel = 1 }
    for _, key in ipairs(OPT_KEYS) do
        o[key] = false
    end
    if type(data) == "table" then
        for _, key in ipairs(OPT_KEYS) do
            if type(data[key]) == "boolean" then
                o[key] = data[key]
            end
        end
        if validNumber(data.qualityLevel, 1, 21) then
            o.qualityLevel = math.floor(data.qualityLevel + 0.5)
        end
    end
    return o
end
local function sanitizeVisual(data)
    local v = { stretch = false, amount = 70, esp = {} }
    for k, d in pairs(ESP_DEFAULTS) do
        v.esp[k] = d
    end
    if type(data) == "table" then
        if type(data.stretch) == "boolean" then
            v.stretch = data.stretch
        end
        if validNumber(data.amount, 30, 100) then
            v.amount = math.floor(data.amount + 0.5)
        end
        if type(data.esp) == "table" then
            for _, k in ipairs(ESP_BOOL_KEYS) do
                if type(data.esp[k]) == "boolean" then
                    v.esp[k] = data.esp[k]
                end
            end
            if validNumber(data.esp.maxDistance, 50, 1000) then
                v.esp.maxDistance = math.floor(data.esp.maxDistance + 0.5)
            end
            if type(data.esp.highlightColor) == "string" and table.find(HL_VALUES, data.esp.highlightColor) then
                v.esp.highlightColor = data.esp.highlightColor
            end
        end
    end
    return v
end
local function sanitizeBinds(data)
    local b = { stretch = "None", esp = "None" }
    if type(data) == "table" then
        if isKeyName(data.stretch) then
            b.stretch = data.stretch
        end
        if isKeyName(data.esp) then
            b.esp = data.esp
        end
    end
    return b
end
local function sanitizeCombat(data)
    local c = { fastReload = false, infiniteAmmo = false, autoSprint = false, autoReload = false }
    if type(data) == "table" then
        for k in pairs(c) do
            if type(data[k]) == "boolean" then
                c[k] = data[k]
            end
        end
    end
    return c
end
local function sanitizeUISettings(data)
    local s = {
        theme = "Dark",
        autoSave = false,
        autoExecute = false,
        lastConfig = "default",
        window = nil,
        opt = sanitizeOpt(nil),
        visual = sanitizeVisual(nil),
        binds = sanitizeBinds(nil),
        combat = sanitizeCombat(nil),
    }
    if type(data) ~= "table" then
        return s
    end
    if type(data.theme) == "string" and table.find(THEMES, data.theme) then
        s.theme = data.theme
    end
    if type(data.autoSave) == "boolean" then
        s.autoSave = data.autoSave
    end
    if type(data.autoExecute) == "boolean" then
        s.autoExecute = data.autoExecute
    end
    local name = cleanName(data.lastConfig)
    if name then
        s.lastConfig = name
    end
    local w = data.window
    if type(w) == "table"
        and validNumber(w.xs, -2, 2) and validNumber(w.xo, -10000, 10000)
        and validNumber(w.ys, -2, 2) and validNumber(w.yo, -10000, 10000) then
        s.window = { xs = w.xs, xo = w.xo, ys = w.ys, yo = w.yo }
    end
    s.combat = sanitizeCombat(data.combat)
    s.opt = sanitizeOpt(data.opt)
    s.visual = sanitizeVisual(data.visual)
    s.binds = sanitizeBinds(data.binds)
    return s
end
local uiSettings = sanitizeUISettings(readJson(UI_SETTINGS_FILE))
local function saveUISettings()
    writeJson(UI_SETTINGS_FILE, uiSettings)
end
local function loadStartupConfig()
    local name = uiSettings.lastConfig
    local data = readJson(configPath(name))
    if not data and name == "default" then
        data = readJson(LEGACY_CONFIG_FILE)
    end
    applyConfig(sanitizeConfig(data))
end
loadStartupConfig()
local autoSaveToken = 0
local function autoSaveSoon()
    if not uiSettings.autoSave then
        return
    end
    autoSaveToken = autoSaveToken + 1
    local token = autoSaveToken
    task.delay(0.4, function()
        if token == autoSaveToken and uiSettings.autoSave and not cleaned then
            writeConfig(uiSettings.lastConfig)
        end
    end)
end
local function findModule(name, timeoutSec)
    local t0 = os.clock()
    repeat
        for _, inst in ipairs(game:GetDescendants()) do
            if inst:IsA("ModuleScript") and inst.Name == name then
                return inst
            end
        end
        task.wait(0.5)
    until os.clock() - t0 > (timeoutSec or 15)
    return nil
end
local BulletsInst = findModule("Bullets", 20)
local ZombieRendererInst = findModule("ZombieRenderer", 20)
local FireRemote
do
    local ok, remotes = pcall(function()
        return ReplicatedStorage:WaitForChild("Remotes", 15)
    end)
    if ok and remotes then
        local ok2, remote = pcall(function()
            return remotes:WaitForChild("Fire", 15)
        end)
        if ok2 then
            FireRemote = remote
        end
    end
end
if not BulletsInst or not ZombieRendererInst then
    if getgenv then getgenv().SilentAimRunning = nil end
    return
end
local oldIdentity = getthreadidentity and getthreadidentity()
local ok1, BulletsModule = pcall(require, BulletsInst)
local ok2, ZR = pcall(require, ZombieRendererInst)
if oldIdentity and setthreadidentity then
    pcall(setthreadidentity, oldIdentity)
end
if not ok1 or not ok2 then
    return
end
local function screenGuiSet()
    local set = {}
    local containers = {}
    if type(gethui) == "function" then
        local okHui, hui = pcall(gethui)
        if okHui and hui then
            table.insert(containers, hui)
        end
    end
    local okCore, coreGui = pcall(function()
        return game:GetService("CoreGui")
    end)
    if okCore and coreGui then
        table.insert(containers, coreGui)
    end
    local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
    if playerGui then
        table.insert(containers, playerGui)
    end
    for _, container in ipairs(containers) do
        pcall(function()
            for _, child in ipairs(container:GetChildren()) do
                if child:IsA("ScreenGui") then
                    set[child] = true
                end
            end
        end)
    end
    return set
end
local function findSizedFrame(gui, w, h)
    for _, d in ipairs(gui:GetDescendants()) do
        if d:IsA("Frame")
            and d.Size.X.Scale == 0 and d.Size.X.Offset == w
            and d.Size.Y.Scale == 0 and d.Size.Y.Offset == h then
            return d
        end
    end
    return nil
end
local guisBeforeFluent = screenGuiSet()
local okLib, Rayfield = pcall(function()
    return loadstring(game:HttpGet(UI_LIBRARY_URL))()
end)
if not okLib or type(Rayfield) ~= "table" then
    return
end

-- Fluent adapter: the rest of the script keeps using the small Fluent-style
-- surface it already had (AddTab/AddToggle/OnChanged/SetValue/...); every
-- call is translated to WindUI here so no feature code had to change.
local Fluent = {}
local rawWindow = nil
local TAB_ICONS = { Combat = "crosshair", Visual = "eye", Misc = "wrench", ["Skin Changer"] = "shirt", Optimization = "zap", Theme = "palette", Config = "settings" }
local function mapTheme(name)
    if type(name) == "string" and table.find(THEMES, name) then
        return name
    end
    return "Default"
end
local function wrapElement(el)
    local w = { _el = el }
    function w:OnChanged(fn)
        self._fn = fn
    end
    function w:_fire(v)
        self.Value = v
        if self._fn then
            self._fn(v)
        end
    end
    function w:_try(methods, ...)
        if not self._el then
            return false
        end
        for _, m in ipairs(methods) do
            local f = self._el[m]
            if type(f) == "function" then
                return (pcall(f, self._el, ...))
            end
        end
        return false
    end
    function w:SetValue(v)
        if not self:_try({ "Set", "SetValue", "Select" }, v) then
            self:_fire(v)
        end
    end
    function w:SetTitle(t)
        -- Rayfield buttons rename via :Set(text), others via :SetTitle
        self:_try({ "SetTitle", "Set" }, t)
    end
    function w:SetValues(vals)
        if not self:_try({ "SetValues", "Refresh" }, vals) then
            error("dropdown refresh unsupported")
        end
    end
    return w
end
local function wrapTab(raw)
    local t = {}
    function t:AddSection(title)
        pcall(function()
            raw:CreateSection(title)
        end)
        return t
    end
    function t:AddParagraph(cfg)
        pcall(function()
            raw:CreateParagraph({ Title = cfg.Title or "", Content = cfg.Content or "" })
        end)
    end
    function t:AddToggle(idx, cfg)
        local w
        local el
        local _ok, _err = pcall(function()
            el = raw:CreateToggle({
                Name = cfg.Title or "",
                CurrentValue = cfg.Default == true,
                Flag = idx,
                Callback = function(v)
                    if w then
                        w:_fire(v)
                    end
                end,
            })
        end)
        w = wrapElement(el)
        w.Value = cfg.Default
        return w
    end
    function t:AddSlider(idx, cfg)
        local w
        local el
        local _ok, _err = pcall(function()
            el = raw:CreateSlider({
                Name = cfg.Title or "",
                Range = { cfg.Min or 0, cfg.Max or 100 },
                Increment = (cfg.Rounding and cfg.Rounding > 0) and (10 ^ (-cfg.Rounding)) or 1,
                CurrentValue = cfg.Default or cfg.Min or 0,
                Flag = idx,
                Callback = function(v)
                    if w then
                        w:_fire(v)
                    end
                end,
            })
        end)
        w = wrapElement(el)
        w.Value = cfg.Default
        return w
    end
    function t:AddDropdown(idx, cfg)
        local w
        local el
        local _ok, _err = pcall(function()
            local defOpt = cfg.Default
            if type(defOpt) == "number" and type(cfg.Values) == "table" then
                defOpt = cfg.Values[defOpt]
            end
            el = raw:CreateDropdown({
                Name = cfg.Title or "",
                Options = cfg.Values or {},
                CurrentOption = defOpt and { defOpt } or {},
                MultipleOptions = cfg.Multi or false,
                Flag = idx,
                Callback = function(v)
                    if w then
                        w:_fire(type(v) == "table" and v[1] or v)
                    end
                end,
            })
        end)
        w = wrapElement(el)
        w.Value = defOpt
        function w:SetValue(v)
            local ok = el and pcall(function()
                el:Set(type(v) == "table" and v or { v })
            end)
            if not ok then
                self:_fire(v)
            end
        end
        return w
    end
    function t:AddButton(cfg)
        local w
        local el
        local _ok, _err = pcall(function()
            el = raw:CreateButton({
                Name = cfg.Title or "",
                Callback = cfg.Callback,
            })
        end)
        w = wrapElement(el)
        return w
    end
    function t:AddInput(idx, cfg)
        local w
        local el
        local _ok, _err = pcall(function()
            el = raw:CreateInput({
                Name = cfg.Title or "",
                CurrentValue = cfg.Default or "",
                PlaceholderText = cfg.Placeholder or "",
                RemoveTextAfterFocusLost = false,
                Flag = idx,
                Callback = function(v)
                    if w then
                        w:_fire(v)
                    end
                end,
            })
        end)
        w = wrapElement(el)
        return w
    end
    return t
end
local function RayfieldGuiRef()
    local roots = {}
    pcall(function() table.insert(roots, gethui()) end)
    pcall(function() table.insert(roots, game:GetService("CoreGui")) end)
    pcall(function() table.insert(roots, LocalPlayer:FindFirstChildOfClass("PlayerGui")) end)
    for _, root in ipairs(roots) do
        if root then
            local gui = root:FindFirstChild("Rayfield")
            if gui and gui:IsA("ScreenGui") then
                return gui
            end
        end
    end
    return nil
end
function Fluent:CreateWindow(cfg)
    local win
    local _wok, _werr = pcall(function()
        win = Rayfield:CreateWindow({
            Name = cfg.Title or "XGOD Hub",
            Icon = "crosshair",
            LoadingTitle = "XGOD Hub",
            LoadingSubtitle = "",
            Theme = mapTheme(cfg.Theme),
            ConfigurationSaving = { Enabled = false },
            KeySystem = false,
        })
    end)
    rawWindow = win
    local W = {}
    function W:AddTab(tc)
        local raw
        local ok, err = pcall(function()
            raw = win:CreateTab(tc.Title or "", TAB_ICONS[tc.Title])
        end)
        if not ok then
            raw = nil
        end
        return wrapTab(raw)
    end
    function W:SelectTab(i)
        pcall(function()
            win:SelectTab(i)
        end)
    end
    function W:Minimize()
        pcall(function()
            local gui = RayfieldGuiRef and RayfieldGuiRef()
            local main = gui and gui:FindFirstChild("Main")
            if main then
                main.Visible = not main.Visible
                win.Minimized = not main.Visible
            elseif gui then
                gui.Enabled = not gui.Enabled
                win.Minimized = not gui.Enabled
            end
        end)
    end
    return W
end
function Fluent:GetRawWindow()
    return rawWindow
end
function Fluent:Notify(cfg)
    pcall(function()
        Rayfield:Notify({
            Title = cfg.Title or "XGOD Hub",
            Content = cfg.Content or "",
            Duration = cfg.Duration or 2,
        })
    end)
end
function Fluent:Destroy()
    pcall(function()
        Rayfield:Destroy()
    end)
end
function Fluent:SetTheme(name)
    if not rawWindow or type(rawWindow.ModifyTheme) ~= "function" then
        return false
    end
    return (pcall(rawWindow.ModifyTheme, mapTheme(name)))
end
local wallParams = RaycastParams.new()
wallParams.FilterType = Enum.RaycastFilterType.Exclude
local okGroup, hasBulletsGroup = pcall(PhysicsService.IsCollisionGroupRegistered, PhysicsService, "Bullets")
if okGroup and hasBulletsGroup then
    wallParams.CollisionGroup = "Bullets"
end
local wallFilterSet = false
local wallCam, wallChar, wallFx = nil, nil, nil
local function updateWallFilter()
    local cam = workspace.CurrentCamera
    local char = LocalPlayer.Character
    local fx = workspace:FindFirstChild("ZY_Effects")
    if wallFilterSet and cam == wallCam and char == wallChar and fx == wallFx then
        return
    end
    wallCam, wallChar, wallFx = cam, char, fx
    local ignore = { cam }
    if char then
        table.insert(ignore, char)
    end
    if fx then
        table.insert(ignore, fx)
    end
    wallParams.FilterDescendantsInstances = ignore
    wallFilterSet = true
end
local function isVisible(origin, head, rec)
    if not Config.WallCheck then
        return true
    end
    updateWallFilter()
    local res = workspace:Raycast(origin, head.Position - origin, wallParams)
    if not res then
        return true
    end
    local model = rec.model or (rec.body and rec.body.model) or head.Parent
    return res.Instance == head or (model ~= nil and res.Instance:IsDescendantOf(model))
end
local function getAimCenter(camera)
    if UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter
        or (UserInputService.TouchEnabled and not UserInputService.MouseEnabled) then
        local vp = camera.ViewportSize
        return Vector2.new(vp.X / 2, vp.Y / 2)
    end
    return UserInputService:GetMouseLocation()
end
local function pickTarget(rayOrigin)
    table.clear(targetScratch)
    local list = ZR.targets(targetScratch)
    local camera = workspace.CurrentCamera
    if not camera then return nil end
    local char = LocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    local hrpPos = hrp and hrp.Position
    local charHead = char and char:FindFirstChild("Head")
    local camCF = camera.CFrame
    local camPos = camCF.Position
    local camLook = camCF.LookVector
    local thirdPerson = hrpPos ~= nil and (camPos - hrpPos).Magnitude > 2
    local visOrigin = rayOrigin or (charHead and charHead.Position) or camPos
    local originPos = hrpPos or camPos
    local lowHealth = Config.Mode == "Low Health"
    local center = Config.FOVEnabled and getAimCenter(camera) or nil
    local fovRadius = Config.FOVRadius
    local best, bestHp, bestScore = nil, nil, nil
    for _, rec in ipairs(list) do
        local head = rec.body and rec.body.parts and rec.body.parts.Head
        if head and head.Parent then
            local headPos = head.Position
            local inFov = true
            local score = (headPos - originPos).Magnitude
            if center then
                inFov = false
                if not thirdPerson or (headPos - hrpPos):Dot(camLook) >= 0 then
                    local screenPos, onScreen = camera:WorldToViewportPoint(headPos)
                    if onScreen and screenPos.Z > 0 then
                        score = (Vector2.new(screenPos.X, screenPos.Y) - center).Magnitude
                        inFov = score <= fovRadius
                    end
                end
            end
            if inFov then
                local hp = tonumber(rec.health) or math.huge
                local better
                if not best then
                    better = true
                elseif lowHealth then
                    better = hp < bestHp or (hp == bestHp and score < bestScore)
                else
                    better = score < bestScore
                end
                if better and isVisible(visOrigin, head, rec) then
                    best, bestHp, bestScore = rec, hp, score
                end
            end
        end
    end
    return best
end
local function isTriggerActive()
    return active and Config.Enabled
end
local cachedTarget, cachedAt = nil, 0
local function targetStillValid(t, rayOrigin)
    if t == nil or t.body == nil or t.body.parts == nil or t.body.parts.Head == nil or t.body.parts.Head.Parent == nil then
        return false
    end
    if rayOrigin and Config.WallCheck then
        return isVisible(rayOrigin, t.body.parts.Head, t)
    end
    return true
end
local function getSharedTarget(rayOrigin)
    local now = os.clock()
  
    if (now - cachedAt) < 0.05 and targetStillValid(cachedTarget, rayOrigin) then
        return cachedTarget
    end
    local ok, t = pcall(pickTarget, rayOrigin)
    if ok then
        cachedTarget, cachedAt = t, now
        return t
    end
    return nil
end
local originalFire = BulletsModule.fire
local function hookedFire(args)
    if menuFireBlock.active then return nil end
    if infiniteShotSync.enabled and (args.pellet == nil or args.pellet == 1) then
        infiniteShotSync.count = infiniteShotSync.count + 1
    end
    if isTriggerActive() then
        local origin = args.origin or args.muzzle
        local target = getSharedTarget(origin)
        if target then
            local head = target.body and target.body.parts and target.body.parts.Head
            if head and head.Parent and origin then
                local toHead = head.Position - origin
                if toHead.Magnitude > 0.01 then
                    args.direction = toHead.Unit
                    args.target = nil
                    return originalFire(args)
                end
            end
        end
    end
    return originalFire(args)
end
BulletsModule.fire = hookedFire
local originalNamecall
local namecallWrapper
local namecallHooked = false
if FireRemote and type(hookmetamethod) == "function" and type(newcclosure) == "function" and type(getnamecallmethod) == "function" then
    local ok = pcall(function()
        namecallWrapper = newcclosure(function(self, ...)
       
            if self ~= FireRemote or not isTriggerActive() then
                return originalNamecall(self, ...)
            end
            if checkcaller and checkcaller() then
                return originalNamecall(self, ...)
            end
            local method = getnamecallmethod()
            if method == "FireServer" then
                if menuFireBlock.active then return nil end
                local callArgs = { ... }
                local payload = callArgs[1]
                if typeof(payload) == "table" and typeof(payload.o) == "Vector3" and typeof(payload.d) == "Vector3" then
                    local origin = payload.o
                    local target = getSharedTarget(origin)
                    local head = target and target.body and target.body.parts and target.body.parts.Head
                    if head and head.Parent then
                        local toHead = head.Position - origin
                        if toHead.Magnitude > 0.01 then
                            local newDir = toHead.Unit
                            payload.d = newDir
                            if typeof(payload.e) == "Vector3" then
                                payload.e = head.Position
                            end
                            if type(payload.p) == "table" then
                                for i = 1, #payload.p do
                                    payload.p[i] = newDir
                                end
                            end
                            if setnamecallmethod then
                                setnamecallmethod(method)
                            end
                            return originalNamecall(self, table.unpack(callArgs))
                        end
                    end
                end
                if setnamecallmethod then
                    setnamecallmethod(method)
                end
                return originalNamecall(self, table.unpack(callArgs))
            end
            return originalNamecall(self, ...)
        end)
        originalNamecall = hookmetamethod(game, "__namecall", namecallWrapper)
    end)
    namecallHooked = ok and originalNamecall ~= nil
end
local function protectAndParent(gui)
    pcall(function()
        local protect = (syn and syn.protect_gui) or protect_gui
        if protect then
            protect(gui)
        end
    end)
    local parented = false
    if type(gethui) == "function" then
        parented = pcall(function()
            gui.Parent = gethui()
        end) and gui.Parent ~= nil
    end
    if not parented then
        parented = pcall(function()
            gui.Parent = game:GetService("CoreGui")
        end) and gui.Parent ~= nil
    end
    if not parented then
        gui.Parent = LocalPlayer:WaitForChild("PlayerGui")
    end
    return gui.Parent
end
local function createFOVCircle()
    local gui = Instance.new("ScreenGui")
    gui.Name = HttpService:GenerateGUID(false)
    gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true
    gui.DisplayOrder = 999
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    local frame = Instance.new("Frame")
    frame.AnchorPoint = Vector2.new(0.5, 0.5)
    frame.BackgroundTransparency = 1
    frame.BorderSizePixel = 0
    frame.Visible = false
    frame.Parent = gui
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(1, 0)
    corner.Parent = frame
    local stroke = Instance.new("UIStroke")
    stroke.Thickness = 1
    stroke.Color = Color3.fromRGB(255, 255, 255)
    stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
    stroke.Parent = frame
    local parent = protectAndParent(gui)
    local state = {}
    local proxy = {}
    setmetatable(proxy, {
        __newindex = function(_, key, value)
            if state[key] == value then
                return
            end
            state[key] = value
            if key == "Visible" then
                frame.Visible = value
            elseif key == "Position" then
                frame.Position = UDim2.fromOffset(value.X, value.Y)
            elseif key == "Radius" then
                frame.Size = UDim2.fromOffset(value * 2, value * 2)
            elseif key == "Color" then
                stroke.Color = value
            end
        end,
        __index = {
            Remove = function()
                gui:Destroy()
            end,
        },
    })
    return proxy
end
local FOVCircle = createFOVCircle()
local CIRCLE_COLOR_OFF = Color3.fromRGB(255, 255, 255)
local CIRCLE_COLOR_ON = Color3.fromRGB(80, 220, 120)
FOVCircle.Visible = false
FOVCircle.Radius = Config.FOVRadius
FOVCircle.Color = CIRCLE_COLOR_OFF
local circleVisible = false
local circleRadius = Config.FOVRadius
local circleColorOn = false
connect(RunService.RenderStepped, function()
    local camera = workspace.CurrentCamera
    if not camera or not Config.FOVVisible then
        if circleVisible then
            circleVisible = false
            FOVCircle.Visible = false
        end
        return
    end
    if not circleVisible then
        circleVisible = true
        FOVCircle.Visible = true
    end
    FOVCircle.Position = getAimCenter(camera)
    local r = Config.FOVRadius
    if r ~= circleRadius then
        circleRadius = r
        FOVCircle.Radius = r
    end
    local on = Config.Enabled
    if on ~= circleColorOn then
        circleColorOn = on
        FOVCircle.Color = on and CIRCLE_COLOR_ON or CIRCLE_COLOR_OFF
    end
end)
local function inputName(input)
    if input.UserInputType == Enum.UserInputType.Keyboard then
        if input.KeyCode ~= Enum.KeyCode.Unknown then
            return input.KeyCode.Name
        end
        return nil
    end
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.MouseButton2
        or input.UserInputType == Enum.UserInputType.MouseButton3 then
        return input.UserInputType.Name
    end
    return nil
end
local optSaved = {}      
local optConns = {}     
local optQualitySaved = nil
local optSaveToken = 0
local EFFECT_CLASSES = { ParticleEmitter = true, Trail = true, Beam = true, Fire = true, Smoke = true, Sparkles = true }
local POSTFX_CLASSES = { BloomEffect = true, BlurEffect = true, ColorCorrectionEffect = true, SunRaysEffect = true, DepthOfFieldEffect = true }
local function optSaveSoon()
    optSaveToken = optSaveToken + 1
    local token = optSaveToken
    task.delay(0.4, function()
        if token == optSaveToken and not cleaned then
            saveUISettings()
        end
    end)
end
local function optSet(key, inst, prop, value)
    local bucket = optSaved[key]
    if not bucket then
        bucket = setmetatable({}, { __mode = "k" })
        optSaved[key] = bucket
    end
    local props = bucket[inst]
    if not props then
        props = {}
        bucket[inst] = props
    end
    if props[prop] == nil then
        local okGet, current = pcall(function()
            return inst[prop]
        end)
        if not okGet or current == nil then
            return
        end
        props[prop] = current
    end
    pcall(function()
        inst[prop] = value
    end)
end
local function optTrack(key, conn)
    if not optConns[key] then
        optConns[key] = {}
    end
    table.insert(optConns[key], conn)
    table.insert(connections, conn)
end
local function optWatch(key, root, fn)
    for _, d in ipairs(root:GetDescendants()) do
        fn(d)
    end
    optTrack(key, root.DescendantAdded:Connect(fn))
end
local function optRestore(key)
    local bucket = optSaved[key]
    if bucket then
        for inst, props in pairs(bucket) do
            for prop, original in pairs(props) do
                pcall(function()
                    inst[prop] = original
                end)
            end
        end
    end
    optSaved[key] = nil
    for _, c in ipairs(optConns[key] or {}) do
        pcall(function()
            c:Disconnect()
        end)
    end
    optConns[key] = nil
end
local function qualityEnum(n)
    local ok, e = pcall(function()
        return Enum.QualityLevel["Level" .. string.format("%02d", n)]
    end)
    return ok and e or nil
end
local function applyQuality()
    local okRender, rendering = pcall(function()
        return settings().Rendering
    end)
    if not okRender or not rendering then
        return
    end
    if optQualitySaved == nil then
        local okGet, current = pcall(function()
            return rendering.QualityLevel
        end)
        if okGet and current then
            optQualitySaved = current
        end
    end
    local level = qualityEnum(uiSettings.opt.qualityLevel)
    if level then
        pcall(function()
            rendering.QualityLevel = level
        end)
    end
end
local function restoreQuality()
    if optQualitySaved ~= nil then
        local original = optQualitySaved
        optQualitySaved = nil
        pcall(function()
            settings().Rendering.QualityLevel = original
        end)
    end
end
local function applyOptFeature(key)
    if key == "shadows" then
        optSet(key, Lighting, "GlobalShadows", false)
    elseif key == "postfx" then
        optWatch(key, Lighting, function(d)
            if POSTFX_CLASSES[d.ClassName] then
                optSet(key, d, "Enabled", false)
            end
        end)
    elseif key == "effects" then
        optWatch(key, workspace, function(d)
            if EFFECT_CLASSES[d.ClassName] then
                optSet(key, d, "Enabled", false)
            end
        end)
    elseif key == "meshLow" then
        optWatch(key, workspace, function(d)
            if d:IsA("MeshPart") then
                optSet(key, d, "RenderFidelity", Enum.RenderFidelity.Performance)
            end
        end)
    elseif key == "smoothPlastic" then
        optWatch(key, workspace, function(d)
            if d:IsA("BasePart") and not d:IsA("Terrain") then
                optSet(key, d, "Material", Enum.Material.SmoothPlastic)
            end
        end)
    elseif key == "hideDecals" then
        optWatch(key, workspace, function(d)
            if d:IsA("Decal") or d:IsA("Texture") then
                optSet(key, d, "Transparency", 1)
            end
        end)
    elseif key == "water" then
        local terrain = workspace.Terrain
        optSet(key, terrain, "WaterWaveSize", 0)
        optSet(key, terrain, "WaterWaveSpeed", 0)
        optSet(key, terrain, "WaterReflectance", 0)
        optSet(key, terrain, "Decoration", false)
    end
end
local function optSetState(key, on)
    if key == "quality" then
        restoreQuality()
        if on then
            applyQuality()
        end
        return
    end
    optRestore(key)
    if on then
        applyOptFeature(key)
    end
end
local function restoreAllOpt()
    for _, key in ipairs(OPT_KEYS) do
        optSetState(key, false)
    end
end
-- Notification helper (above the ESP block so ESP toggles can use it)
local function notify(text, duration, title)
    pcall(function()
        Fluent:Notify({
            Title = title or "XGOD Hub",
            Content = text,
            SubContent = "",
            Duration = duration or 2,
        })
    end)
end
local ZombieESP = {}
ZombieESP.toggles = {}
do
    local BIND = "ZombieESP_" .. HttpService:GenerateGUID(false)
    local EDGE = 2
    local LINE_THICK = 1.5
    local MAX_DRAW = 80
    local MAX_DRIFT = 40
    local COLOR_NORMAL = Color3.fromRGB(255, 70, 70)
    local COLOR_BOSS = Color3.fromRGB(255, 170, 0)
    local HP_TEXT_COLOR = Color3.fromRGB(70, 230, 90)
    local BONES = {
        { "Head", 0, "Torso", 1 },
        { "Torso", 1, "Torso", -1 },
        { "Torso", 1, "Left Arm", 1 },
        { "Left Arm", 1, "Left Arm", -1 },
        { "Torso", 1, "Right Arm", 1 },
        { "Right Arm", 1, "Right Arm", -1 },
        { "Torso", -1, "Left Leg", 1 },
        { "Left Leg", 1, "Left Leg", -1 },
        { "Torso", -1, "Right Leg", 1 },
        { "Right Leg", 1, "Right Leg", -1 },
    }
    local zr = nil
    local gui = nil
    local entries = {}
    local seen = {}
    local scratch = {}
    local built = false
    local bound = false
    local espConn = nil
    local errCount = 0
    local lastErrWarn = 0
    local stats = { recs = 0, drawn = 0, far = 0, behind = 0, bad = 0 }
    
    local function hpColor(r)
        r = math.clamp(r or 0, 0, 1)
        local green = Color3.fromRGB(70, 230, 90)
        local orange = Color3.fromRGB(255, 150, 40)
        local red = Color3.fromRGB(255, 50, 50)
        if r >= 0.8 then
            return green
        elseif r >= 0.5 then
            return green:Lerp(orange, (0.8 - r) / 0.3)
        elseif r >= 0.2 then
            return orange:Lerp(red, (0.5 - r) / 0.3)
        end
        return red
    end
    local function findIndex(list, value)
        for i, v in ipairs(list) do
            if v == value then
                return i
            end
        end
        return 1
    end
    local function espError(msg)
        errCount = errCount + 1
        local now = os.clock()
        if now - lastErrWarn > 5 then
            lastErrWarn = now
        end
    end
    local function newEntry()
        local e = { lines = {} }
        local box = Instance.new("Frame")
        box.BackgroundTransparency = 1
        box.BorderSizePixel = 0
        box.Visible = false
        box.Parent = gui
        local stroke = Instance.new("UIStroke")
        stroke.Thickness = EDGE
        stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
        stroke.Parent = box
        local label = Instance.new("TextLabel")
        label.BackgroundTransparency = 1
        label.AnchorPoint = Vector2.new(0.5, 1)
        label.Size = UDim2.fromOffset(300, 16)
        label.Font = Enum.Font.GothamBold
        label.TextSize = 12
        label.TextColor3 = Color3.new(1, 1, 1)
        label.TextStrokeTransparency = 0.4
        label.Visible = false
        label.Parent = gui
        local hpLabel = Instance.new("TextLabel")
        hpLabel.BackgroundTransparency = 1
        hpLabel.AnchorPoint = Vector2.new(0.5, 0)
        hpLabel.Size = UDim2.fromOffset(160, 14)
        hpLabel.Font = Enum.Font.GothamBold
        hpLabel.TextSize = 12
        hpLabel.TextColor3 = HP_TEXT_COLOR
        hpLabel.TextStrokeTransparency = 0.4
        hpLabel.Visible = false
        hpLabel.Parent = gui
        local hpBack = Instance.new("Frame")
        hpBack.BackgroundColor3 = Color3.new(0, 0, 0)
        hpBack.BackgroundTransparency = 0.4
        hpBack.BorderSizePixel = 0
        hpBack.Visible = false
        hpBack.Parent = gui
        local hpFill = Instance.new("Frame")
        hpFill.BorderSizePixel = 0
        hpFill.Size = UDim2.new(1, 0, 1, 0)
        hpFill.Parent = hpBack
        e.box, e.stroke, e.label, e.hpLabel, e.hpBack, e.hpFill = box, stroke, label, hpLabel, hpBack, hpFill
        return e
    end
    local function getLine(e, i)
        local f = e.lines[i]
        if not f then
            f = Instance.new("Frame")
            f.AnchorPoint = Vector2.new(0.5, 0.5)
            f.BorderSizePixel = 0
            f.Visible = false
            f.Parent = gui
            e.lines[i] = f
        end
        return f
    end
    local function setLine(f, x1, y1, x2, y2, color)
        local dx, dy = x2 - x1, y2 - y1
        f.Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy), LINE_THICK)
        f.Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2)
        f.Rotation = math.deg(math.atan2(dy, dx))
        f.BackgroundColor3 = color
        f.Visible = true
    end
    local function getHighlight(e)
        if not e.hl then
            local hl = Instance.new("Highlight")
            hl.FillTransparency = 0.5
            hl.OutlineTransparency = 0
            hl.OutlineColor = Color3.new(1, 1, 1)
            hl.Enabled = false
            hl.Parent = gui
            e.hl = hl
        end
        return e.hl
    end
    local function hideEntry(e)
        e.box.Visible = false
        e.label.Visible = false
        e.hpLabel.Visible = false
        e.hpBack.Visible = false
        for _, f in ipairs(e.lines) do
            f.Visible = false
        end
        if e.hl then
            e.hl.Enabled = false
        end
    end
    local function destroyEntry(e)
        pcall(function()
            e.box:Destroy()
            e.label:Destroy()
            e.hpLabel:Destroy()
            e.hpBack:Destroy()
            for _, f in ipairs(e.lines) do
                f:Destroy()
            end
            if e.hl then
                e.hl:Destroy()
            end
        end)
    end
    local function measure(rec, camera, camPos, vpX, vpY, maxDist)
        local body = rec.body
        local parts = body and body.parts
        if type(parts) ~= "table" then
            return "bad"
        end
        local torso = parts.Torso
        if typeof(torso) ~= "Instance" or not torso.Parent or typeof(rec.position) ~= "Vector3" then
            return "bad"
        end
        if (rec.position - torso.Position).Magnitude > MAX_DRIFT then
            return "bad"
        end
        local dist = (torso.Position - camPos).Magnitude
        if dist > maxDist then
            return "far", 0, 0, 0, 0, dist
        end
        local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
        local front = false
        for _, part in pairs(parts) do
            if typeof(part) == "Instance" and part:IsA("BasePart") and part.Parent then
                local cf = part.CFrame
                local hx, hy, hz = part.Size.X * 0.5, part.Size.Y * 0.5, part.Size.Z * 0.5
                for sx = -1, 1, 2 do
                    for sy = -1, 1, 2 do
                        for sz = -1, 1, 2 do
                            local sp = camera:WorldToViewportPoint(cf * Vector3.new(sx * hx, sy * hy, sz * hz))
                            if sp.Z > 0 then
                                front = true
                                if sp.X < minX then minX = sp.X end
                                if sp.X > maxX then maxX = sp.X end
                                if sp.Y < minY then minY = sp.Y end
                                if sp.Y > maxY then maxY = sp.Y end
                            end
                        end
                    end
                end
            end
        end
        if not front or maxX < 0 or maxY < 0 or minX > vpX or minY > vpY then
            return "behind", 0, 0, 0, 0, dist
        end
        return "ok", minX, minY, maxX, maxY, dist
    end
    local function drawEntry(e, rec, esp, camera, minX, minY, maxX, maxY, dist, color)
        local body = rec.body
        local parts = body.parts
        local w, h = maxX - minX, maxY - minY
        local isBoss = rec.cfg and rec.cfg.Boss
        local boxColor = isBoss and COLOR_BOSS or COLOR_NORMAL
        if esp.box then
            e.box.Visible = true
            e.box.Position = UDim2.fromOffset(minX, minY)
            e.box.Size = UDim2.fromOffset(w, h)
            e.stroke.Color = boxColor
        else
            e.box.Visible = false
        end
      
        local hp = tonumber(rec.health) or 1
        local ratio, hpText
        if hp <= 1 then
            ratio = math.clamp(hp, 0, 1)
            hpText = math.floor(ratio * 100 + 0.5) .. "%"
        else
            ratio = math.clamp(hp / 100, 0, 1)
            hpText = "HP " .. math.floor(hp + 0.5)
        end
        if esp.hpBar then
            e.hpBack.Visible = true
            e.hpBack.Position = UDim2.fromOffset(minX - 6, minY)
            e.hpBack.Size = UDim2.fromOffset(4, h)
            e.hpFill.Position = UDim2.new(0, 0, 1 - ratio, 0)
            e.hpFill.Size = UDim2.new(1, 0, ratio, 0)
            e.hpFill.BackgroundColor3 = hpColor(ratio)
        else
            e.hpBack.Visible = false
        end
       
        if esp.hpText then
            e.hpLabel.Text = hpText
            e.hpLabel.Position = UDim2.fromOffset((minX + maxX) / 2, maxY + 2)
            e.hpLabel.Visible = true
        else
            e.hpLabel.Visible = false
        end
        local texts = {}
        if esp.name then
            local name = (rec.cfg and rec.cfg.Name) or "Zombie"
            if type(rec.tier) == "number" and rec.tier > 1 then
                name = name .. " T" .. rec.tier
            end
            table.insert(texts, tostring(name))
        end
        if esp.distance then
            table.insert(texts, string.format("%dm", math.floor(dist + 0.5)))
        end
        if #texts > 0 then
            e.label.Text = table.concat(texts, " | ")
            e.label.Position = UDim2.fromOffset((minX + maxX) / 2, minY - 2)
            e.label.Visible = true
        else
            e.label.Visible = false
        end
        local used = 0
        if esp.skeleton then
            for _, b in ipairs(BONES) do
                local pa, pb = parts[b[1]], parts[b[3]]
                if typeof(pa) == "Instance" and typeof(pb) == "Instance" and pa:IsA("BasePart") and pb:IsA("BasePart") then
                    local wa = pa.CFrame * Vector3.new(0, b[2] * pa.Size.Y * 0.5, 0)
                    local wb = pb.CFrame * Vector3.new(0, b[4] * pb.Size.Y * 0.5, 0)
                    local sa = camera:WorldToViewportPoint(wa)
                    local sb = camera:WorldToViewportPoint(wb)
                    if sa.Z > 0 and sb.Z > 0 then
                        used = used + 1
                        setLine(getLine(e, used), sa.X, sa.Y, sb.X, sb.Y, boxColor)
                    end
                end
            end
        end
        for i = used + 1, #e.lines do
            e.lines[i].Visible = false
        end
        if esp.highlight then
            local hl = getHighlight(e)
            local adornee = rec.model
            if typeof(adornee) ~= "Instance" then
                adornee = body.model
            end
            hl.Adornee = adornee
            hl.FillColor = color
            hl.Enabled = true
        elseif e.hl then
            e.hl.Enabled = false
        end
    end
    local function step()
        local esp = uiSettings.visual.esp
        local camera = workspace.CurrentCamera
        if not gui or not camera or not zr then
            return
        end
        if not esp.enabled then
            for _, e in pairs(entries) do
                hideEntry(e)
            end
            return
        end
        table.clear(scratch)
        local okT, res = pcall(zr.targets, scratch)
        local list = scratch
        if okT and type(res) == "table" then
            list = res
        elseif not okT then
            espError("ZR.targets: " .. tostring(res))
        end
        local camPos = camera.CFrame.Position
        local vp = camera.ViewportSize
        local vpX, vpY = vp.X, vp.Y
        local maxDist = esp.maxDistance
        local color
        if esp.highlightColor == "Rainbow" then
            color = Color3.fromHSV((os.clock() * 0.25) % 1, 1, 1)
        else
            color = HL_COLORS[esp.highlightColor] or HL_COLORS.Red
        end
        table.clear(seen)
        stats.recs = #list
        stats.drawn = 0
        stats.far = 0
        stats.behind = 0
        stats.bad = 0
        for i = 1, #list do
            local rec = list[i]
            seen[rec] = true
            local status, minX, minY, maxX, maxY, dist = measure(rec, camera, camPos, vpX, vpY, maxDist)
            if status == "ok" and stats.drawn >= MAX_DRAW then
                status = "far"
            end
            if status == "ok" then
                stats.drawn = stats.drawn + 1
                local e = entries[rec]
                if not e then
                    e = newEntry()
                    entries[rec] = e
                end
                drawEntry(e, rec, esp, camera, minX, minY, maxX, maxY, dist, color)
            else
                if status == "far" then
                    stats.far = stats.far + 1
                elseif status == "behind" then
                    stats.behind = stats.behind + 1
                else
                    stats.bad = stats.bad + 1
                end
                local e = entries[rec]
                if e then
                    hideEntry(e)
                end
            end
        end
        for rec, e in pairs(entries) do
            if not seen[rec] then
                destroyEntry(e)
                entries[rec] = nil
            end
        end
    end
    local function runStep()
        local ok, err = pcall(step)
        if not ok then
            espError(err)
        end
    end
    local function startLoop()
        local ok = pcall(function()
            RunService:BindToRenderStep(BIND, Enum.RenderPriority.Last.Value, runStep)
        end)
        if ok then
            bound = true
            return
        end
        espConn = RunService.RenderStepped:Connect(runStep)
    end
    local function stopLoop()
        if bound then
            bound = false
            pcall(function()
                RunService:UnbindFromRenderStep(BIND)
            end)
        end
        if espConn then
            pcall(function()
                espConn:Disconnect()
            end)
            espConn = nil
        end
    end
    function ZombieESP.Build(tab, zrModule, afterEnabled)
        if built then
            return
        end
        built = true
        zr = zrModule
        gui = Instance.new("ScreenGui")
        gui.Name = HttpService:GenerateGUID(false)
        gui.ResetOnSpawn = false
        gui.IgnoreGuiInset = true
        gui.DisplayOrder = 900
        protectAndParent(gui)
        local function espToggle(key, title, desc)
            local t = tab:AddToggle("ESP_" .. key, {
                Title = title,
                Description = desc,
                Default = uiSettings.visual.esp[key],
            })
            ZombieESP.toggles[key] = t
            t:OnChanged(function(value)
                if uiSettings.visual.esp[key] == value then
                    return
                end
                uiSettings.visual.esp[key] = value
                optSaveSoon()
                if key == "enabled" then
                    notify(value and "Enabled" or "Disabled", 2, "ESP")
                end
            end)
        end
        tab:AddSection("Zombie ESP")
        espToggle("enabled", "ESP Enabled")
        if afterEnabled then
            afterEnabled(tab)
        end
        espToggle("box", "Box")
        espToggle("skeleton", "Skeleton", "Costs more FPS with many zombies")
        espToggle("name", "Name")
        espToggle("hpBar", "Health Bar")
        espToggle("hpText", "Health Text")
        espToggle("distance", "Distance")
        espToggle("highlight", "Highlight")
        local distSlider = tab:AddSlider("ESP_MaxDistance", {
            Title = "Max Distance",
            Description = "Studs. Zombies farther than this are not drawn",
            Default = uiSettings.visual.esp.maxDistance,
            Min = 50,
            Max = 1000,
            Rounding = 0,
        })
        distSlider:OnChanged(function(value)
            value = tonumber(value)
            if not value then
                return
            end
            value = math.clamp(math.floor(value + 0.5), 50, 1000)
            if uiSettings.visual.esp.maxDistance == value then
                return
            end
            uiSettings.visual.esp.maxDistance = value
            optSaveSoon()
        end)
        local colorDropdown = tab:AddDropdown("ESP_HighlightColor", {
            Title = "Highlight Color",
            Values = HL_VALUES,
            Multi = false,
            Default = findIndex(HL_VALUES, uiSettings.visual.esp.highlightColor),
        })
        colorDropdown:OnChanged(function(value)
            if type(value) ~= "string" or not table.find(HL_VALUES, value) then
                return
            end
            if uiSettings.visual.esp.highlightColor == value then
                return
            end
            uiSettings.visual.esp.highlightColor = value
            optSaveSoon()
        end)
        startLoop()
    end
    function ZombieESP.Unload()
        stopLoop()
        for rec, e in pairs(entries) do
            destroyEntry(e)
            entries[rec] = nil
        end
        table.clear(seen)
        if gui then
            pcall(function()
                gui:Destroy()
            end)
        end
        gui = nil
        zr = nil
        built = false
    end
end
local STRETCH_BIND = "SilentAimStretch_" .. HttpService:GenerateGUID(false)
local stretchOn = false
local stretchBase = nil
local stretchApplied = nil
local function stretchStep()
    local cam = workspace.CurrentCamera
    if not cam then
        return
    end
    local cf = cam.CFrame
    if not (stretchApplied and stretchBase and cf == stretchApplied) then
        stretchBase = cf
    end
    local s = uiSettings.visual.amount / 100
    local applied = stretchBase * CFrame.new(0, 0, 0, 1, 0, 0, 0, s, 0, 0, 0, 1)
    cam.CFrame = applied
    stretchApplied = applied
end
local function startStretch()
    if stretchOn then
        return
    end
    local ok = pcall(function()
        RunService:BindToRenderStep(STRETCH_BIND, Enum.RenderPriority.Camera.Value + 1, stretchStep)
    end)
    stretchOn = ok
end
local function stopStretch()
    if not stretchOn then
        return
    end
    stretchOn = false
    pcall(function()
        RunService:UnbindFromRenderStep(STRETCH_BIND)
    end)
    local cam = workspace.CurrentCamera
    if cam and stretchBase and stretchApplied and cam.CFrame == stretchApplied then
        cam.CFrame = stretchBase
    end
    stretchBase = nil
    stretchApplied = nil
end
local function applyStretch()
    if uiSettings.visual.stretch then
        startStretch()
    else
        stopStretch()
    end
end
local windowGui = nil
local windowFrame = nil
local windowSavePending = false
local windowLastChange = 0
local function captureWindowPosition()
    if not windowFrame then
        return
    end
    pcall(function()
        local p = windowFrame.Position
        uiSettings.window = { xs = p.X.Scale, xo = p.X.Offset, ys = p.Y.Scale, yo = p.Y.Offset }
    end)
end
local function windowPositionSaveSoon()
    windowLastChange = os.clock()
    if windowSavePending then
        return
    end
    windowSavePending = true
    task.spawn(function()
        while not cleaned do
            local remaining = 0.5 - (os.clock() - windowLastChange)
            if remaining <= 0 then
                break
            end
            task.wait(remaining)
        end
        windowSavePending = false
        if not cleaned then
            captureWindowPosition()
            saveUISettings()
        end
    end)
end
local savedMouseBehavior = nil
local savedMouseIcon = nil
local menuCursorOpen = false
local CURSOR_BIND = "SilentAimMenuCursor"
local function enforceMenuCursor()
    if not menuCursorOpen or cleaned then
        return
    end
    -- While right mouse is held the player is steering the camera; forcing
    -- Default here would fight Roblox camera control, so leave it alone
    -- until the button is released.
    if UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) then
        return
    end
    -- The game can re-lock/hide the mouse on its own step while the menu is
    -- being dragged; re-apply after it (Last priority) so the cursor stays.
    UserInputService.MouseBehavior = Enum.MouseBehavior.Default
    UserInputService.MouseIconEnabled = true
end
local function setMenuCursor(open)
    if open == menuCursorOpen then
        return
    end
    menuCursorOpen = open
    pcall(function()
        if open then
            savedMouseBehavior = UserInputService.MouseBehavior
            savedMouseIcon = UserInputService.MouseIconEnabled
            enforceMenuCursor()
            RunService:BindToRenderStep(CURSOR_BIND, Enum.RenderPriority.Last.Value, enforceMenuCursor)
        else
            menuFireBlock.active = false
            RunService:UnbindFromRenderStep(CURSOR_BIND)
            if savedMouseBehavior ~= nil then
                UserInputService.MouseBehavior = savedMouseBehavior
            end
            if savedMouseIcon ~= nil then
                UserInputService.MouseIconEnabled = savedMouseIcon
            end
            savedMouseBehavior = nil
            savedMouseIcon = nil
        end
    end)
end
local function restoreNamecall()
    if not namecallHooked or type(getrawmetatable) ~= "function" then
        return false
    end
    local okMt, mt = pcall(getrawmetatable, game)
    if not okMt or type(mt) ~= "table" then
        return false
    end
    local okCur, current = pcall(function()
        return rawget(mt, "__namecall")
    end)
    if not okCur or current ~= namecallWrapper then
        return false
    end
    return (pcall(hookmetamethod, game, "__namecall", originalNamecall))
end
local cleanupReload
local cleanupSkin
local mobileButtonGui
local function cleanupAll()
    if cleaned then
        return
    end
    cleaned = true
    active = false
    if cleanupReload then pcall(cleanupReload) end
    if cleanupSkin then pcall(cleanupSkin) end
    if mobileButtonGui then pcall(function() mobileButtonGui:Destroy() end) mobileButtonGui = nil end
    if env.SilentAimCleanup == cleanupAll then
        env.SilentAimCleanup = nil
    end
    if BulletsModule.fire == hookedFire then
        BulletsModule.fire = originalFire
    end
    local namecallRestored = restoreNamecall()
    stopStretch()
   
    restoreAllOpt()
    setMenuCursor(false)
    if teleportConn then pcall(function() teleportConn:Disconnect() end) teleportConn = nil end
    pcall(ZombieESP.Unload)
    captureWindowPosition()
    saveUISettings()
    for _, c in ipairs(connections) do
        pcall(function()
            c:Disconnect()
        end)
    end
    table.clear(connections)
    pcall(function()
        FOVCircle:Remove()
    end)
    pcall(function()
        Fluent:Destroy()
    end)
end
env.SilentAimCleanup = cleanupAll
-- Menu (Fluent)
local refreshEnabledUI
local refreshFOVVisibleUI
local syncUI
local configDropdown
local refreshConfigList
local selectedConfig = nil
local listeningFor = nil
local keyButtons = {}
local keyLabels = {
    ToggleKey = "Toggle Key",
    FOVKey = "FOV Circle Key",
    GuiKey = "GUI Show/Hide Key",
    stretch = "Stretch Mode",
    esp = "ESP",
}
local function bindGet(field)
    if field == "stretch" or field == "esp" then
        return uiSettings.binds[field]
    end
    return Config[field]
end
local function bindSet(field, name)
    if field == "stretch" or field == "esp" then
        uiSettings.binds[field] = name
    else
        Config[field] = name
    end
end
local function bindConflict(field, name)
    if name == "None" then
        return nil
    end
    for _, f in ipairs(BIND_FIELDS) do
        if f ~= field and bindGet(f) == name then
            return keyLabels[f]
        end
    end
    return nil
end
local function saveBind(field)
    if field == "stretch" or field == "esp" then
        optSaveSoon()
    else
        autoSaveSoon()
    end
end
local function keyButtonTitle(field, waiting)
    if waiting then
        return keyLabels[field] .. ": press a key... (Esc = cancel)"
    end
    return keyLabels[field] .. ": " .. tostring(bindGet(field))
end
local function refreshKeyButton(field, waiting)
    local button = keyButtons[field]
    if button then
        pcall(function()
            button:SetTitle(keyButtonTitle(field, waiting))
        end)
    end
end
-- Drop Fluent's own startup notice that mentions the F15 minimize key (we show the real menu key below)
do
    local origNotify = Fluent.Notify
    if type(origNotify) == "function" then
        pcall(function()
            Fluent.Notify = function(self, cfg, ...)
                if type(cfg) == "table" then
                    local text = tostring(cfg.Title or "") .. " " .. tostring(cfg.Content or "") .. " " .. tostring(cfg.SubContent or "")
                    if text:find("F15", 1, true) then
                        return
                    end
                end
                return origNotify(self, cfg, ...)
            end
        end)
    end
end
local Window = Fluent:CreateWindow({
    Title = "XGOD Hub",
    SubTitle = "",
    TabWidth = 140,
    Size = UDim2.fromOffset(WINDOW_W, WINDOW_H),
    Acrylic = false,
    Theme = uiSettings.theme,
    MinimizeKey = Enum.KeyCode.F15,
})
-- Touch fix: on Android executors the gethui()/CoreGui container never
-- delivers Activated/MouseButton1Click for touch taps (measured), while
-- PlayerGui does. WindUI lives in gethui by default, so move its GUIs to
-- PlayerGui and keep them across respawns.
local IS_TOUCH_DEVICE = UserInputService.TouchEnabled
do
    local newGuis = {}
    for gui in pairs(screenGuiSet()) do
        if not guisBeforeFluent[gui] then
            table.insert(newGuis, gui)
        end
    end
    for _, gui in ipairs(newGuis) do
        local frame = findSizedFrame(gui, WINDOW_W, WINDOW_H)
        if frame then
            windowGui, windowFrame = gui, frame
            break
        end
    end
    if not windowFrame then
        pcall(function()
            local gui = RayfieldGuiRef()
            local main = gui and gui:FindFirstChild("Main")
            if main then
                windowFrame = main
                windowGui = gui
            end
        end)
    end
    if not windowGui and #newGuis > 0 then
        windowGui = newGuis[1]
    end
    -- WindUI parents its ScreenGui at DisplayOrder -99999 (bottom layer).
    -- On touch devices the game's HUD/control layers sit above it and eat
    -- taps before they reach the menu, so raise all WindUI layers directly
    -- on the library object (the found windowGui is not always that layer).
    if windowGui then
        pcall(function() windowGui.DisplayOrder = 1000 end)
        connect(windowGui.Destroying, function()
            cleanupAll()
        end)
        connect(windowGui.AncestryChanged, function(_, parent)
            if parent == nil then
                cleanupAll()
            end
        end)
    end
    if windowGui and not windowFrame then
        -- Rayfield's main frame is not our size, so the frame-based input
        -- sink below never runs; still make its buttons sink input so
        -- clicks on the menu do not reach the game.
        pcall(function()
            local function sinkBtn(obj)
                if obj:IsA("GuiButton") and not obj.Active then
                    pcall(function() obj.Active = true end)
                end
            end
            for _, d in ipairs(windowGui:GetDescendants()) do
                sinkBtn(d)
            end
            connect(windowGui.DescendantAdded, sinkBtn)
        end)
    end
    if windowFrame then
        if type(uiSettings.window) == "table" then
            pcall(function()
                local w = uiSettings.window
                windowFrame.Position = UDim2.new(w.xs, w.xo, w.ys, w.yo)
            end)
        end
        connect(windowFrame.Destroying, function()
            cleanupAll()
        end)
        connect(windowFrame.AncestryChanged, function(_, parent)
            if parent == nil then
                cleanupAll()
            end
        end)
        connect(windowFrame:GetPropertyChangedSignal("Position"), windowPositionSaveSoon)
    
        connect(windowFrame:GetPropertyChangedSignal("Visible"), function()
            setMenuCursor(windowFrame.Visible)
        end)
        local function sinkInput(obj)
            if obj:IsA("GuiObject") and not obj:IsA("TextBox") and not obj.Active and (obj:IsA("GuiButton") or obj == windowFrame) then
                pcall(function() obj.Active = true end)
            end
        end
        pcall(function()
            sinkInput(windowFrame)
            for _, d in ipairs(windowGui:GetDescendants()) do
                sinkInput(d)
            end
            connect(windowGui.DescendantAdded, sinkInput)
        end)
        local function mouseOverWindow()
            if not windowFrame or not windowFrame.Visible then
                return false
            end
            local ok, over = pcall(function()
                local m = UserInputService:GetMouseLocation()
                local pos, size = windowFrame.AbsolutePosition, windowFrame.AbsoluteSize
                return m.X >= pos.X and m.Y >= pos.Y and m.X <= pos.X + size.X and m.Y <= pos.Y + size.Y
            end)
            return ok and over == true
        end
        connect(UserInputService.InputBegan, function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 and mouseOverWindow() then
                menuFireBlock.active = true
            end
        end)
        connect(UserInputService.InputEnded, function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 then
                menuFireBlock.active = false
            end
        end)
        setMenuCursor(windowFrame.Visible)
    else
    end
end
do -- menu button is shown for everyone, not only touch devices
    pcall(function()
        local gui = Instance.new("ScreenGui")
        gui.Name = HttpService:GenerateGUID(false)
        gui.ResetOnSpawn = false
        gui.DisplayOrder = 999
        protectAndParent(gui)
        mobileButtonGui = gui
        local btn = Instance.new("ImageButton")
        btn.Name = "MenuButton"
        btn.Size = UDim2.fromOffset(58, 58)
        btn.Position = UDim2.new(1, -74, 0.5, -29)
        btn.AnchorPoint = Vector2.new(0, 0.5)
        btn.BackgroundColor3 = Color3.fromRGB(24, 26, 30)
        btn.BackgroundTransparency = 0.15
        btn.ScaleType = Enum.ScaleType.Crop
        btn.Active = true
        -- The image is downloaded once into the executor folder and then
        -- loaded as a custom asset, so it shows for everyone who runs this
        -- script, not only for people who already have the file.
        pcall(function()
            if type(getcustomasset) ~= "function" then
                return
            end
            local path = "SilentAimMenuButton.jpg"
            local have = type(isfile) == "function" and isfile(path)
            if not have and type(writefile) == "function" then
                pcall(function()
                    writefile(path, game:HttpGet("https://raw.githubusercontent.com/matiasxgod/xgodhub/refs/heads/main/SilentAimMenuButton.jpg"))
                end)
            end
            local ok, asset = pcall(getcustomasset, path)
            if ok and asset then
                btn.Image = asset
            end
        end)
        local btnLabel = Instance.new("TextLabel")
        btnLabel.Size = UDim2.fromScale(1, 1)
        btnLabel.BackgroundTransparency = 1
        btnLabel.TextColor3 = Color3.new(1, 1, 1)
        btnLabel.TextSize = 11
        btnLabel.Font = Enum.Font.GothamBold
        btnLabel.Text = btn.Image ~= "" and "" or "MENU"
        btnLabel.Parent = btn
        btn.Parent = gui
        local corner = Instance.new("UICorner")
        corner.CornerRadius = UDim.new(0.5, 0)
        corner.Parent = btn
        local dragStart, btnStart, dragging, moved
        btn.InputBegan:Connect(function(input)
            if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
                dragging, moved = true, false
                dragStart = input.Position
                btnStart = btn.Position
            end
        end)
        connect(UserInputService.InputChanged, function(input)
            if dragging and (input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseMovement) then
                local delta = input.Position - dragStart
                if delta.Magnitude > 8 then
                    moved = true
                end
                btn.Position = UDim2.new(btnStart.X.Scale, btnStart.X.Offset + delta.X, btnStart.Y.Scale, btnStart.Y.Offset + delta.Y)
            end
        end)
        btn.InputEnded:Connect(function(input)
            if input.UserInputType ~= Enum.UserInputType.Touch and input.UserInputType ~= Enum.UserInputType.MouseButton1 then
                return
            end
            local wasDrag = moved
            dragging, moved = false, false
            if wasDrag or cleaned then
                return
            end
            pcall(function()
                Window:Minimize()
            end)
            pcall(function()
                local raw = Fluent:GetRawWindow()
                setMenuCursor(not (raw and raw.Minimized))
            end)
        end)
    end)
end
-- Startup notice with the real menu key
task.delay(1.5, function()
    if cleaned then
        return
    end
    local k = Config.GuiKey
    if type(k) == "string" and k ~= "None" then
        notify("Press " .. k .. " to show/hide the menu", 5)
    else
        notify("Menu key is not set. Set one in the Config tab", 5)
    end
end)
local function indexOf(list, value)
    for i, v in ipairs(list) do
        if v == value then
            return i
        end
    end
    return 1
end
local function createKeyButton(tab, field)
    keyButtons[field] = tab:AddButton({
        Title = keyButtonTitle(field, false),
        Description = "Click, then press a key (Backspace = clear, Esc = cancel)",
        Callback = function()
            if listeningFor and listeningFor ~= field then
                refreshKeyButton(listeningFor, false)
            end
            listeningFor = field
            refreshKeyButton(field, true)
            notify(keyLabels[field] .. ": press a key (Esc = cancel)", 3)
        end,
    })
end
local MainTab = Window:AddTab({ Title = "Combat", Icon = "" })
if not namecallHooked then
    MainTab:AddParagraph({
        Title = "Warning",
        Content = "Could not hook Remotes.Fire on this executor. Visuals will redirect but damage will not register.",
    })
end
MainTab:AddSection("Aim")
local EnabledToggle = MainTab:AddToggle("SilentAimEnabled", {
    Title = "Silent Aim (Head)",
    Default = Config.Enabled,
})
EnabledToggle:OnChanged(function(value)
    if Config.Enabled == value then
        return
    end
    Config.Enabled = value
    autoSaveSoon()
    notify(value and "Enabled" or "Disabled", 2, "Silent Aim")
end)
refreshEnabledUI = function()
    pcall(function()
        EnabledToggle:SetValue(Config.Enabled)
    end)
end
createKeyButton(MainTab, "ToggleKey")
local WallCheckToggle = MainTab:AddToggle("SilentAimWallCheck", {
    Title = "Wall Check",
    Default = Config.WallCheck,
})
WallCheckToggle:OnChanged(function(value)
    if Config.WallCheck == value then
        return
    end
    Config.WallCheck = value
    cachedTarget = nil
    autoSaveSoon()
end)
local TargetModeDropdown = MainTab:AddDropdown("SilentAimTargetMode", {
    Title = "Target Mode",
    Values = TARGET_MODES,
    Multi = false,
    Default = indexOf(TARGET_MODES, Config.Mode),
})
TargetModeDropdown:OnChanged(function(value)
    if (value ~= "Nearest" and value ~= "Low Health") or Config.Mode == value then
        return
    end
    Config.Mode = value
    cachedTarget = nil
    autoSaveSoon()
    notify("Target mode: " .. value, 2)
end)
MainTab:AddSection("FOV")
local FOVEnabledToggle = MainTab:AddToggle("SilentAimFOVEnabled", {
    Title = "Enable FOV",
    Description = "On: only enemies inside the FOV circle are targeted",
    Default = Config.FOVEnabled,
})
FOVEnabledToggle:OnChanged(function(value)
    if Config.FOVEnabled == value then
        return
    end
    Config.FOVEnabled = value
    cachedTarget = nil
    autoSaveSoon()
end)
local FOVVisibleToggle = MainTab:AddToggle("SilentAimFOVVisible", {
    Title = "Show FOV Circle",
    Default = Config.FOVVisible,
})
FOVVisibleToggle:OnChanged(function(value)
    if Config.FOVVisible == value then
        return
    end
    Config.FOVVisible = value
    autoSaveSoon()
    notify(value and "Enabled" or "Disabled", 2, "FOV Circle")
end)
refreshFOVVisibleUI = function()
    pcall(function()
        FOVVisibleToggle:SetValue(Config.FOVVisible)
    end)
end
createKeyButton(MainTab, "FOVKey")
local FOVSlider = MainTab:AddSlider("SilentAimFOVRadius", {
    Title = "FOV Radius",
    Description = "Pixels",
    Default = Config.FOVRadius,
    Min = MIN_FOV,
    Max = MAX_FOV,
    Rounding = 0,
})
FOVSlider:OnChanged(function(value)
    value = tonumber(value)
    if not value then
        return
    end
    value = math.clamp(math.floor(value + 0.5), MIN_FOV, MAX_FOV)
    if Config.FOVRadius == value then
        return
    end
    Config.FOVRadius = value
    cachedTarget = nil
    autoSaveSoon()
end)
MainTab:AddParagraph({
    Title = "How it works",
    Content = "Toggle Key turns Silent Aim on/off, no holding required. FOV Key shows/hides the FOV circle. GUI Key minimizes/restores this menu. Target Mode: Nearest, or Low Health (lowest HP). Enable FOV limits targets to the FOV circle. Wall Check skips enemies behind walls. Aim redirect is always Instant. Shots fire normally when no target is found. Close the window with X to unload the script completely.",
})
local buildTrainingUI
;(function()
    MainTab:AddSection("Reload")
    local ATTR, QUICK_MUL, RETRY = "QuickReload", 0.05, 0.3
    local fast, auto = false, false
    local original, written
    local RAPID_ATTR = "FireRateMul"
    local rapid, rapidMul = false, 3
    local rapidOriginal, rapidWritten
    local INFINITE_ATTR = "NoAmmo"
    local infinite, infiniteOriginal = false, nil
    local infiniteCapacity, infiniteCapacityCfg
    local sprint, sprintCaptured, sprintPrevious = false, false, nil
    local trainOn, rebirthOn = false, false
    local afkOn, lastAwake = false, 0
    local controller, weapons, ammo
    local pump, pumpOriginal, pumpWritten
    local pumpCapacity, pumpCapacityCfg
    local lastScan, lastTry = -math.huge, -math.huge
    local scanning, warnedScan, warnedInput = false, false, false
    local scanStarted
    local focused, rHeld = true, false
    local input

    local function applyAttribute()
        written = (type(original) == "number" and original or 1) * QUICK_MUL
        LocalPlayer:SetAttribute(ATTR, written)
    end

    local function restorePump()
        if pump and pump.Time == pumpWritten then
            pcall(function() pump.Time = pumpOriginal end)
        end
        pump, pumpOriginal, pumpWritten = nil, nil, nil
    end

    local function stopFast()
        if not fast then return end
        fast = false
        restorePump()
        if LocalPlayer:GetAttribute(ATTR) == written then
            LocalPlayer:SetAttribute(ATTR, original)
        end
        original, written = nil, nil
    end

    local function applyRapid()
        rapidWritten = (type(rapidOriginal) == "number" and rapidOriginal or 1) * rapidMul
        LocalPlayer:SetAttribute(RAPID_ATTR, rapidWritten)
    end

    local function stopRapid()
        if not rapid then return end
        rapid = false
        if LocalPlayer:GetAttribute(RAPID_ATTR) == rapidWritten then
            LocalPlayer:SetAttribute(RAPID_ATTR, rapidOriginal)
        end
        rapidOriginal, rapidWritten = nil, nil
    end

    -- True Infinite Ammo: NoAmmo stops fireOnce from decrementing the
    -- magazine, and the heartbeat below also pins the magazine to full so
    -- the two stay consistent. No reload is ever triggered.
    local function applyInfinite()
        if LocalPlayer:GetAttribute(INFINITE_ATTR) ~= true then
            LocalPlayer:SetAttribute(INFINITE_ATTR, true)
        end
    end

    local function stopInfinite()
        if not infinite then return end
        infinite = false
        infiniteShotSync.enabled = false
        infiniteShotSync.count = 0
        if LocalPlayer:GetAttribute(INFINITE_ATTR) == true then
            LocalPlayer:SetAttribute(INFINITE_ATTR, infiniteOriginal)
        end
        infiniteOriginal = nil
    end

    local reloadRemote
    local function silentReloadSync()
        infiniteShotSync.count = 0
        if not reloadRemote then
            local remotes = ReplicatedStorage:FindFirstChild("Remotes")
            reloadRemote = remotes and remotes:FindFirstChild("Reload")
        end
        if reloadRemote then
            pcall(function() reloadRemote:FireServer() end)
        end
    end

    local function applySprint()
        if not controller then return end
        if not sprintCaptured then
            sprintCaptured = true
            sprintPrevious = controller.pushRun
        end
        if controller.pushRun ~= true then
            pcall(function() controller.pushRun = true end)
        end
    end

    local function stopSprint()
        if not sprint then return end
        sprint = false
        if controller and sprintCaptured and controller.pushRun == true then
            pcall(function() controller.pushRun = sprintPrevious end)
        end
        sprintCaptured, sprintPrevious = false, nil
    end

    local function releaseR()
        if rHeld then
            rHeld = false
            pcall(function() input:SendKeyEvent(false, Enum.KeyCode.R, false, game) end)
        end
    end

    cleanupReload = function()
        auto = false
        trainOn, rebirthOn, afkOn = false, false, false
        releaseR()
        stopSprint()
        stopInfinite()
        stopRapid()
        stopFast()
    end

    connect(LocalPlayer:GetAttributeChangedSignal(ATTR), function()
        if cleaned or not fast then return end
        local current = LocalPlayer:GetAttribute(ATTR)
        if current ~= written then
            original = current
            applyAttribute()
        end
    end)

    connect(LocalPlayer:GetAttributeChangedSignal(INFINITE_ATTR), function()
        if cleaned or not infinite then return end
        if LocalPlayer:GetAttribute(INFINITE_ATTR) ~= true then
            applyInfinite()
        end
    end)

    connect(LocalPlayer:GetAttributeChangedSignal(RAPID_ATTR), function()
        if cleaned or not rapid then return end
        local current = LocalPlayer:GetAttribute(RAPID_ATTR)
        if current ~= rapidWritten then
            rapidOriginal = current
            applyRapid()
        end
    end)

    local function discover()
        if not controller then
            local function find(instances)
                for _, instance in ipairs(instances) do
                    if cleaned or not (fast or auto or sprint) then return end
                    if instance:IsA("ModuleScript") and instance.Name == "WeaponController" then
                        local ok, result = pcall(require, instance)
                        if ok and type(result) == "table" and type(result.update) == "function"
                            and type(result.weapon) == "function" and type(result.able) == "function" then
                            return result
                        end
                    end
                end
            end
            controller = find(game:GetDescendants())
            if not controller and getnilinstances then
                controller = find(getnilinstances())
            end
        end
        if not controller or cleaned then return end

        local function inspect(value)
            if type(value) ~= "table" then return end
            if not weapons and type(value.magazine) == "function" then weapons = value end
            if not ammo then
                for _, entry in next, value do
                    if type(entry) == "table" and type(rawget(entry, "mag")) == "number" then
                        ammo = value
                        break
                    end
                end
            end
        end

        local upvalues
        if type(debug.getupvalues) == "function" then
            local ok, result = pcall(debug.getupvalues, controller.update)
            if ok and type(result) == "table" then upvalues = result end
        end
        if upvalues then
            for _, value in pairs(upvalues) do inspect(value) end
        elseif type(debug.getupvalue) == "function" then
            for index = 1, 80 do
                local ok, first, second = pcall(debug.getupvalue, controller.update, index)
                if not ok or first == nil then break end
                inspect(second ~= nil and second or first)
            end
        end
    end

    local function readAmmo()
        local ok, cfg = pcall(controller.weapon)
        if not ok or type(cfg) ~= "table" then return end
        for name, value in next, weapons do
            if value == cfg then
                local entry = rawget(ammo, name)
                if type(entry) == "table" and type(entry.mag) == "number" then
                    return cfg, entry.mag, entry.reserve, entry
                end
            end
        end
    end

    local function stepPump(cfg, mag)
        local current = cfg and cfg.Pump
        if not fast or type(current) ~= "table" or type(current.Time) ~= "number" or mag == nil then
            restorePump()
            return
        end
        if pump and pump ~= current then restorePump() end
        -- Pump.Time must already be shortened BEFORE R is pressed: the game
        -- reads it when the reload starts, so shortening only once mag hits
        -- 0 leaves the first shell on the original (~0.5s) timer. Keep it
        -- shortened while the magazine is below capacity and restore it as
        -- soon as the magazine is full again. Capacity comes from
        -- weapons.magazine(cfg); if that does not return a number, fall back
        -- to keeping it shortened while this pump weapon is equipped.
        if pumpCapacityCfg ~= cfg then
            pumpCapacityCfg, pumpCapacity = cfg, nil
            if type(weapons.magazine) == "function" then
                local ok, res = pcall(weapons.magazine, cfg, LocalPlayer)
                if not (ok and type(res) == "number" and res > 0) then
                    ok, res = pcall(weapons.magazine, cfg)
                end
                if ok and type(res) == "number" and res > 0 then
                    pumpCapacity = res
                end
            end
        end
        local belowCapacity = (pumpCapacity == nil) or (mag < pumpCapacity)
        if not pump then
            if belowCapacity then
                local originalTime = current.Time
                local quickTime = originalTime * QUICK_MUL
                local ok = pcall(function() current.Time = quickTime end)
                if ok and current.Time == quickTime and quickTime ~= originalTime then
                    pump, pumpOriginal, pumpWritten = current, originalTime, quickTime
                end
            end
            return
        end
        if not belowCapacity then restorePump() end
    end

    local function pressR(force)
        if cleaned or (not auto and not force) or not focused or rHeld or UserInputService:GetFocusedTextBox()
            or UserInputService:IsKeyDown(Enum.KeyCode.R) then return end
        local ok, err = pcall(function()
            input = input or game:GetService("VirtualInputManager")
            input:SendKeyEvent(true, Enum.KeyCode.R, false, game)
        end)
        if not ok then
            if not warnedInput then
                warnedInput = true
            end
            return
        end
        rHeld = true
        task.delay(0.03, releaseR)
    end

    connect(UserInputService.WindowFocused, function() focused = true end)
    connect(UserInputService.WindowFocusReleased, function()
        focused = false
        releaseR()
    end)
    local lastTick = 0
    connect(RunService.Heartbeat, function()
        if cleaned or not (fast or auto or sprint or infinite) then
            scanStarted = nil
            return
        end
        local now = os.clock()
        if now - lastTick < 0.05 then return end
        lastTick = now
        if not (controller and weapons and ammo) then
            if controller and sprint and not (fast or auto or infinite) then
                applySprint()
                return
            end
            scanStarted = scanStarted or now
            if not scanning and now - lastScan >= 1 then
                lastScan, scanning = now, true
                task.spawn(function()
                    if not cleaned then pcall(discover) end
                    scanning = false
                end)
            end
            if sprint then applySprint() end
            if (fast or auto or infinite) and not warnedScan and now - scanStarted >= 10 then
                warnedScan = true
            end
            return
        end
        if sprint then applySprint() end
        local cfg, mag, reserve, entry = readAmmo()
        if cleaned then return end
        stepPump(cfg, mag)
        if infinite and entry then
            if infiniteCapacityCfg ~= cfg then
                infiniteCapacityCfg, infiniteCapacity = cfg, nil
                if type(weapons.magazine) == "function" then
                    local ok, res = pcall(weapons.magazine, cfg, LocalPlayer)
                    if not (ok and type(res) == "number" and res > 0) then
                        ok, res = pcall(weapons.magazine, cfg)
                    end
                    if ok and type(res) == "number" and res > 0 then
                        infiniteCapacity = res
                    end
                end
            end
            if infiniteCapacity and entry.mag < infiniteCapacity then
                entry.mag = infiniteCapacity
                mag = entry.mag
            end
            local syncAt = infiniteCapacity and (infiniteCapacity - 1) or 15
            if infiniteShotSync.count >= syncAt then
                silentReloadSync()
            end
        end
        if not auto or mag ~= 0 or now - lastTry < RETRY then return end
        lastTry = now
        if type(reserve) == "number" and reserve > 0 then
            pressR()
        elseif type(weapons.endless) == "function" then
            local ok, endless = pcall(weapons.endless, cfg)
            if ok and endless then pressR() end
        end
    end)

    local fastToggle = MainTab:AddToggle("SilentAimFastReload", {
        Title = "Fast Reload",
        Default = uiSettings.combat.fastReload,
    })
    fastToggle:OnChanged(function(value)
        if cleaned then return end
        if value and not fast then
            original = LocalPlayer:GetAttribute(ATTR)
            fast = true
            applyAttribute()
        elseif not value then
            stopFast()
        end
        uiSettings.combat.fastReload = fast
        saveUISettings()
    end)

    local infiniteToggle = MainTab:AddToggle("SilentAimInfiniteAmmo", {
        Title = "Infinite Ammo",
        Description = "Magazine never decreases or empties; no reloading",
        Default = uiSettings.combat.infiniteAmmo,
    })
    infiniteToggle:OnChanged(function(value)
        if cleaned then return end
        if value and not infinite then
            infiniteOriginal = LocalPlayer:GetAttribute(INFINITE_ATTR)
            infinite = true
            infiniteShotSync.enabled = true
            infiniteShotSync.count = 0
            applyInfinite()
            silentReloadSync()
        elseif not value then
            stopInfinite()
        end
        uiSettings.combat.infiniteAmmo = infinite
        saveUISettings()
    end)

    local sprintToggle = MainTab:AddToggle("SilentAimAutoSprint", {
        Title = "Auto Sprint",
        Description = "Character always sprints while moving",
        Default = uiSettings.combat.autoSprint,
    })
    sprintToggle:OnChanged(function(value)
        if cleaned then return end
        if value and not sprint then
            sprint = true
            applySprint()
        elseif not value then
            stopSprint()
        end
        uiSettings.combat.autoSprint = sprint
        saveUISettings()
    end)

    local autoToggle = MainTab:AddToggle("SilentAimAutoReload", {
        Title = "Auto Reload",
        Description = "Reloads automatically when the magazine is empty",
        Default = uiSettings.combat.autoReload,
    })
    autoToggle:OnChanged(function(value)
        if cleaned then return end
        auto = value == true
        if not auto then releaseR() end
        uiSettings.combat.autoReload = auto
        saveUISettings()
    end)

    MainTab:AddSection("Fire")
    if uiSettings.combat.fastReload and not fast then
        original = LocalPlayer:GetAttribute(ATTR)
        fast = true
        applyAttribute()
    end
    if uiSettings.combat.infiniteAmmo and not infinite then
        infiniteOriginal = LocalPlayer:GetAttribute(INFINITE_ATTR)
        infinite = true
        infiniteShotSync.enabled = true
        infiniteShotSync.count = 0
        applyInfinite()
        silentReloadSync()
    end
    if uiSettings.combat.autoSprint and not sprint then
        sprint = true
        applySprint()
    end
    if uiSettings.combat.autoReload and not auto then
        auto = true
    end

    local rapidToggle = MainTab:AddToggle("SilentAimRapidFire", {
        Title = "Rapid Fire",
        Description = "Multiplies the game's FireRateMul attribute",
        Default = false,
    })
    rapidToggle:OnChanged(function(value)
        if cleaned then return end
        if value and not rapid then
            rapidOriginal = LocalPlayer:GetAttribute(RAPID_ATTR)
            rapid = true
            applyRapid()
        elseif not value then
            stopRapid()
        end
    end)

    local rapidSlider = MainTab:AddSlider("SilentAimRapidFireMul", {
        Title = "Rapid Fire Multiplier",
        Description = "Fire rate multiplier (default 3x)",
        Default = rapidMul,
        Min = 2,
        Max = 5,
        Rounding = 0,
    })
    rapidSlider:OnChanged(function(value)
        value = tonumber(value)
        if not value then return end
        value = math.clamp(math.floor(value + 0.5), 2, 5)
        if rapidMul == value then return end
        rapidMul = value
        if rapid then applyRapid() end
    end)

    -- ===== Auto Train / Auto Rebirth (Gym) =====
    -- From Gym.lua: training runs while the character attribute "Curling"
    -- is true; each accepted click is Gym:FireServer("Click"), capped by
    -- Strength.Clicks per second. Rebirth is Gym:FireServer("Rebirth")
    -- once StrengthLevel >= RebirthAt (and canRebirth allows it).
    local gymRemote, strengthCfg, clicksCap = nil, nil, 10
    local function getGymRemote()
        if gymRemote then return gymRemote end
        local remotes = ReplicatedStorage:FindFirstChild("Remotes")
        gymRemote = remotes and remotes:FindFirstChild("Gym")
        return gymRemote
    end
    local function getStrengthCfg()
        if strengthCfg then return strengthCfg end
        pcall(function()
            local shared = ReplicatedStorage:WaitForChild("Shared", 2)
            local cfgMod = shared and shared:WaitForChild("Config", 2)
            local mod = cfgMod and cfgMod:WaitForChild("Strength", 2)
            if mod then
                strengthCfg = require(mod)
                if type(strengthCfg.Clicks) == "number" and strengthCfg.Clicks > 0 then
                    clicksCap = strengthCfg.Clicks
                end
            end
        end)
        return strengthCfg
    end

    local nextClickAt, nextRebirthAt = 0, 0
    connect(RunService.Heartbeat, function()
        if cleaned or not (trainOn or rebirthOn or afkOn) then return end
        local now = os.clock()
        if trainOn and now >= nextClickAt then
            local char = LocalPlayer.Character
            if char and char:GetAttribute("Curling") == true and not UserInputService:GetFocusedTextBox() then
                local remote = getGymRemote()
                if remote then
                    getStrengthCfg()
                    nextClickAt = now + 1 / clicksCap
                    pcall(function() remote:FireServer("Click") end)
                end
            end
        end
        -- Gym's AFK timer (onAwake) resets on any real input event; a
        -- zero-delta virtual mouse move every 30s keeps it fed without
        -- touching the character or the camera.
        if afkOn and now - lastAwake >= 30 then
            lastAwake = now
            pcall(function()
                local vim = game:GetService("VirtualInputManager")
                local m = UserInputService:GetMouseLocation()
                vim:SendMouseMoveEvent(m.X, m.Y, game)
            end)
        end
        if rebirthOn and now >= nextRebirthAt then
            nextRebirthAt = now + 0.5
            local level = LocalPlayer:GetAttribute("StrengthLevel")
            if type(level) ~= "number" then
                local cfg = getStrengthCfg()
                local strength = LocalPlayer:GetAttribute("Strength") or 0
                if cfg and type(cfg.level) == "function" then
                    local ok, res = pcall(cfg.level, strength)
                    if ok then level = res end
                end
            end
            local rebirthAt = LocalPlayer:GetAttribute("RebirthAt")
            if type(rebirthAt) ~= "number" and getStrengthCfg() then
                rebirthAt = strengthCfg.First
            end
            local allowed = true
            local cfg2 = getStrengthCfg()
            if cfg2 and type(cfg2.canRebirth) == "function" then
                local ok, res = pcall(cfg2.canRebirth, LocalPlayer:GetAttribute("Rebirths") or 0)
                if ok then allowed = res == true end
            end
            if type(level) == "number" and type(rebirthAt) == "number" and level >= rebirthAt and allowed then
                local remote = getGymRemote()
                if remote then
                    nextRebirthAt = now + 3
                    pcall(function() remote:FireServer("Rebirth") end)
                end
            end
        end
    end)

    buildTrainingUI = function(tab)
    tab:AddSection("Training")
    local trainToggle = tab:AddToggle("SilentAimAutoTrain", {
        Title = "Auto Train",
        Description = "Clicks for you while training (Curling)",
        Default = false,
    })
    trainToggle:OnChanged(function(value)
        if cleaned then return end
        trainOn = value == true
        nextClickAt = 0
    end)

    local rebirthToggle = tab:AddToggle("SilentAimAutoRebirth", {
        Title = "Auto Rebirth",
        Description = "Rebirths as soon as the level requirement is met",
        Default = false,
    })
    rebirthToggle:OnChanged(function(value)
        if cleaned then return end
        rebirthOn = value == true
        nextRebirthAt = 0
    end)

    local afkToggle = tab:AddToggle("SilentAimAntiAfk", {
        Title = "Anti AFK",
        Description = "Sends a tiny mouse move every 30s so training is not interrupted",
        Default = false,
    })
    afkToggle:OnChanged(function(value)
        if cleaned then return end
        afkOn = value == true
        lastAwake = 0
    end)
    end
end)()
local VisualTab = Window:AddTab({ Title = "Visual", Icon = "" })
local MiscTab = Window:AddTab({ Title = "Misc", Icon = "" })
if buildTrainingUI then
    buildTrainingUI(MiscTab)
end
local SkinTab = Window:AddTab({ Title = "Skin Changer", Icon = "" })
do
    SkinTab:AddSection("Wrap")
    -- Wrap names come from the game's own Cosmetics config at runtime;
    -- the list below is only a fallback if that module cannot be read.
    local wrapNames = { "Olive", "Woodland", "Desert", "Urban", "Tiger", "Carbon", "Gold", "Platinum", "Arctic", "Autumn", "Cobra", "Dragon", "Neon", "Storm", "Toxic", "Void", "Galaxy", "Molten", "Headhunter", "Guardian", "Apex", "Conqueror", "Nightmare", "Ascendant", "Spectre", "BlackIce", "Aurora", "Eclipse", "Holo", "Diamond", "Ironclad", "Centurion", "Stormbreaker", "Warbringer", "Titan", "Immortal" }
    pcall(function()
        local shared = ReplicatedStorage:WaitForChild("Shared", 5)
        local cfgFolder = shared and shared:WaitForChild("Config", 5)
        local mod = cfgFolder and cfgFolder:WaitForChild("Cosmetics", 5)
        local cosmetics = mod and require(mod)
        if cosmetics and type(cosmetics.Wraps) == "table" then
            local names = {}
            for name in pairs(cosmetics.Wraps) do
                if type(name) == "string" then
                    table.insert(names, name)
                end
            end
            table.sort(names)
            if #names > 0 then
                wrapNames = names
            end
        end
    end)
    local skinOn, skinWrap, skinWritten, skinOriginal = false, wrapNames[1], nil, nil
    local function applySkin()
        skinWritten = "*=" .. skinWrap
        if LocalPlayer:GetAttribute("Wraps") ~= skinWritten then
            LocalPlayer:SetAttribute("Wraps", skinWritten)
        end
    end
    local function stopSkin()
        if not skinOn then return end
        skinOn = false
        if LocalPlayer:GetAttribute("Wraps") == skinWritten then
            LocalPlayer:SetAttribute("Wraps", skinOriginal)
        end
        skinWritten, skinOriginal = nil, nil
    end
    cleanupSkin = stopSkin
    connect(LocalPlayer:GetAttributeChangedSignal("Wraps"), function()
        if cleaned or not skinOn then return end
        if LocalPlayer:GetAttribute("Wraps") ~= skinWritten then
            applySkin()
        end
    end)
    local skinToggle = SkinTab:AddToggle("SkinWrapChanger", {
        Title = "Wrap Changer",
        Description = "Applies the selected wrap to all your guns (visual only)",
        Default = false,
    })
    skinToggle:OnChanged(function(value)
        if cleaned then return end
        if value and not skinOn then
            skinOriginal = LocalPlayer:GetAttribute("Wraps")
            skinOn = true
            applySkin()
        elseif not value then
            stopSkin()
        end
    end)
    local skinDropdown = SkinTab:AddDropdown("SkinWrapList", {
        Title = "Wrap",
        Values = wrapNames,
        Multi = false,
        Default = 1,
    })
    skinDropdown:OnChanged(function(value)
        if type(value) ~= "string" or not table.find(wrapNames, value) then
            return
        end
        skinWrap = value
        if skinOn then
            applySkin()
        end
    end)
end
ZombieESP.Build(VisualTab, ZR, function(t)
    createKeyButton(t, "esp")
end)
MiscTab:AddSection("Stretch")
local StretchToggle = MiscTab:AddToggle("VisualStretch", {
    Title = "Stretch Mode",
    Description = "Squashes the screen vertically",
    Default = uiSettings.visual.stretch,
})
StretchToggle:OnChanged(function(value)
    if uiSettings.visual.stretch == value then
        return
    end
    uiSettings.visual.stretch = value
    saveUISettings()
    applyStretch()
    notify(value and "Enabled" or "Disabled", 2, "Stretch Mode")
end)
createKeyButton(MiscTab, "stretch")
local StretchAmountSlider = MiscTab:AddSlider("VisualStretchAmount", {
    Title = "Stretch Amount",
    Description = "100 = normal, lower = more squashed",
    Default = uiSettings.visual.amount,
    Min = 30,
    Max = 100,
    Rounding = 0,
})
StretchAmountSlider:OnChanged(function(value)
    value = tonumber(value)
    if not value then
        return
    end
    value = math.clamp(math.floor(value + 0.5), 30, 100)
    if uiSettings.visual.amount == value then
        return
    end
    uiSettings.visual.amount = value
    optSaveSoon()
end)
local function toggleStretch()
    uiSettings.visual.stretch = not uiSettings.visual.stretch
    saveUISettings()
    applyStretch()
    pcall(function()
        StretchToggle:SetValue(uiSettings.visual.stretch)
    end)
    notify(uiSettings.visual.stretch and "Enabled" or "Disabled", 2, "Stretch Mode")
end
VisualTab:AddParagraph({
    Title = "Notes",
    Content = "Everything on this page only changes your own view.",
})
local OptTab = Window:AddTab({ Title = "Optimization", Icon = "" })
local optToggles = {}
local function addOptToggle(key, title, desc)
    optToggles[key] = OptTab:AddToggle("Opt_" .. key, {
        Title = title,
        Description = desc,
        Default = uiSettings.opt[key],
    })
    optToggles[key]:OnChanged(function(value)
        if uiSettings.opt[key] == value then
            return
        end
        uiSettings.opt[key] = value
        saveUISettings()
        optSetState(key, value)
    end)
end
OptTab:AddSection("Graphics")
addOptToggle("shadows", "Disable Shadows", "Turns off global shadows")
addOptToggle("postfx", "Disable Post-Processing", "Bloom, blur, color correction, sun rays, depth of field")
addOptToggle("quality", "Force Quality Level", "Uses the Quality Level slider below. Off = game default")
local OptQualitySlider = OptTab:AddSlider("OptQualityLevel", {
    Title = "Quality Level",
    Description = "1 = lowest, 21 = highest (applies when Force Quality Level is on)",
    Default = uiSettings.opt.qualityLevel,
    Min = 1,
    Max = 21,
    Rounding = 0,
})
OptQualitySlider:OnChanged(function(value)
    value = tonumber(value)
    if not value then
        return
    end
    value = math.clamp(math.floor(value + 0.5), 1, 21)
    if uiSettings.opt.qualityLevel == value then
        return
    end
    uiSettings.opt.qualityLevel = value
    optSaveSoon()
    if uiSettings.opt.quality then
        applyQuality()
    end
end)
OptTab:AddSection("Effects & Meshes")
addOptToggle("effects", "Disable Effects", "Particles, trails, beams, fire, smoke, sparkles")
addOptToggle("meshLow", "Low Mesh Detail", "Sets mesh render fidelity to Performance (if supported)")
addOptToggle("smoothPlastic", "Smooth Plastic Materials", "Makes all parts plain SmoothPlastic. Changes the look.")
addOptToggle("hideDecals", "Hide Decals & Textures", "Makes decals and textures transparent. Changes the look.")
addOptToggle("water", "Simplify Terrain", "No grass decoration, no water waves or reflections")
OptTab:AddButton({
    Title = "Restore All Defaults",
    Description = "Turns every optimization off and restores original values",
    Callback = function()
        for _, key in ipairs(OPT_KEYS) do
            uiSettings.opt[key] = false
            optSetState(key, false)
            if optToggles[key] then
                pcall(function()
                    optToggles[key]:SetValue(false)
                end)
            end
        end
        saveUISettings()
        notify("Optimization settings restored", 2)
    end,
})
OptTab:AddParagraph({
    Title = "Notes",
    Content = "Changes are client-side only. Originals are restored when a toggle is turned off, on Restore All Defaults, and when you close the window with X. Saved toggles are re-applied on the next run. Effects spawned while Disable Effects is on are turned off automatically, but if the game re-enables an existing effect, it is not blocked.",
})
local ThemeTab = Window:AddTab({ Title = "Theme", Icon = "" })
local ThemeDropdown = ThemeTab:AddDropdown("SilentAimTheme", {
    Title = "Theme",
    Values = THEMES,
    Multi = false,
    Default = indexOf(THEMES, uiSettings.theme),
})
ThemeDropdown:OnChanged(function(value)
    if not table.find(THEMES, value) or uiSettings.theme == value then
        return
    end
    uiSettings.theme = value
    saveUISettings()
    local okTheme = pcall(function()
        Fluent:SetTheme(value)
    end)
    if okTheme then
        notify("Theme: " .. value, 2)
    else
        notify("Theme change failed on this library version", 3)
    end
end)
local ConfigTab = Window:AddTab({ Title = "Config", Icon = "" })
local AutoSaveToggle = ConfigTab:AddToggle("SilentAimAutoSave", {
    Title = "Auto Save",
    Description = "Off: changes stay in memory until you press Save",
    Default = uiSettings.autoSave,
})
AutoSaveToggle:OnChanged(function(value)
    if uiSettings.autoSave == value then
        return
    end
    uiSettings.autoSave = value
    saveUISettings()
    if value then
        writeConfig(uiSettings.lastConfig)
        notify("Auto save on", 2)
    else
        notify("Auto save off", 2)
    end
end)
do
    local AutoExecToggle = ConfigTab:AddToggle("SilentAimAutoExecute", {
        Title = "Auto Execute Re-Hopping",
        Description = "On: the script runs again by itself after a teleport to another place",
        Default = uiSettings.autoExecute,
    })
    AutoExecToggle:OnChanged(function(value)
        if uiSettings.autoExecute == value then
            return
        end
        uiSettings.autoExecute = value
        saveUISettings()
        local hasQueue = (queue_on_teleport or queueonteleport
            or (syn and syn.queue_on_teleport)
            or (fluxus and fluxus.queue_on_teleport)) ~= nil
        if value and not hasQueue then
            notify("This executor has no queue_on_teleport; Auto Execute will not work", 4)
        else
            notify(value and "Auto execute on" or "Auto execute off", 2)
        end
    end)
end
createKeyButton(ConfigTab, "GuiKey")
local pendingName = uiSettings.lastConfig
ConfigTab:AddInput("SilentAimConfigName", {
    Title = "Config name",
    Description = "Letters, digits, _ or -",
    Default = pendingName,
    Placeholder = "e.g. legit",
    Numeric = false,
    Finished = false,
    Callback = function(value)
        pendingName = value
    end,
})
local initialList = listConfigNames()
configDropdown = ConfigTab:AddDropdown("SilentAimConfigList", {
    Title = "Config list",
    Values = initialList,
    Multi = false,
})
configDropdown:OnChanged(function(value)
    if type(value) == "string" then
        selectedConfig = value
    end
end)
if uiSettings.lastConfig and table.find(initialList, uiSettings.lastConfig) then
    selectedConfig = uiSettings.lastConfig
    pcall(function()
        configDropdown:SetValue(uiSettings.lastConfig)
    end)
end
refreshConfigList = function(selectName)
    local names = listConfigNames()
    local okSet = pcall(function()
        configDropdown:SetValues(names)
    end)
    if not okSet then
        notify("Config list could not refresh on this library version", 3)
    end
    if selectName and table.find(names, selectName) then
        selectedConfig = selectName
        pcall(function()
            configDropdown:SetValue(selectName)
        end)
    end
end
ConfigTab:AddButton({
    Title = "Save As",
    Description = "Writes current settings to the name in the box",
    Callback = function()
        local name = cleanName(pendingName)
        if not name then
            notify("Invalid name: letters, digits, space, _ or - (max 32)", 3)
            return
        end
        local ok = writeConfig(name)
        if not ok then
            notify("Could not write config " .. name, 3)
            return
        end
        uiSettings.lastConfig = name
        saveUISettings()
        refreshConfigList(name)
        notify("Saved: " .. name, 2)
    end,
})
ConfigTab:AddButton({
    Title = "Save Selected",
    Description = "Overwrites the selected config with current settings",
    Callback = function()
        if not selectedConfig then
            notify("Select a config first", 2)
            return
        end
        local ok = writeConfig(selectedConfig)
        if not ok then
            notify("Could not write config " .. selectedConfig, 3)
            return
        end
        uiSettings.lastConfig = selectedConfig
        saveUISettings()
        notify("Saved: " .. selectedConfig, 2)
    end,
})
ConfigTab:AddButton({
    Title = "Load Selected",
    Description = "Applies the selected config",
    Callback = function()
        if not selectedConfig then
            notify("Select a config first", 2)
            return
        end
        local data = readJson(configPath(selectedConfig))
        if not data then
            notify("Config not found: " .. selectedConfig, 3)
            return
        end
        applyConfig(sanitizeConfig(data))
        uiSettings.lastConfig = selectedConfig
        saveUISettings()
        syncUI()
        notify("Loaded: " .. selectedConfig, 2)
    end,
})
local deleteArmed = nil
local deleteArmedAt = 0
ConfigTab:AddButton({
    Title = "Delete Selected",
    Description = "Click twice within 3 seconds to delete",
    Callback = function()
        if not selectedConfig then
            notify("Select a config first", 2)
            return
        end
        if deleteArmed ~= selectedConfig or os.clock() - deleteArmedAt > 3 then
            deleteArmed = selectedConfig
            deleteArmedAt = os.clock()
            notify("Click Delete again within 3s to delete " .. selectedConfig, 3)
            return
        end
        deleteArmed = nil
        if type(delfile) ~= "function" then
            notify("delfile is not available on this executor", 3)
            return
        end
        local okDel = pcall(delfile, configPath(selectedConfig))
        if not okDel then
            notify("Could not delete " .. selectedConfig, 3)
            return
        end
        if uiSettings.lastConfig == selectedConfig then
            uiSettings.lastConfig = "default"
            saveUISettings()
        end
        local deleted = selectedConfig
        selectedConfig = nil
        refreshConfigList(nil)
        notify("Deleted: " .. deleted, 2)
    end,
})
local unloadArmedAt = 0
local unloadButton
unloadButton = ConfigTab:AddButton({
    Title = "Unload Script",
    Description = "Removes the menu and stops every feature",
    Callback = function()
        if os.clock() - unloadArmedAt > 3 then
            unloadArmedAt = os.clock()
            pcall(function()
                unloadButton:SetTitle("Click again to confirm unload")
            end)
            notify("Click Unload again within 3s to confirm", 3)
            return
        end
        cleanupAll()
    end,
})
ConfigTab:AddParagraph({
    Title = "Privacy",
    Content = "Anonymous usage counting: every run only sends the executor name (for example Delta or Wave) to count how many times this script is executed. No usernames, user IDs, or any other personal data are collected or stored.",
})
ConfigTab:AddParagraph({
    Title = "Notes",
    Content = "Auto Save off: nothing is written to a config file until you press Save As or Save Selected. Turning Auto Save on writes the current settings immediately. Theme, Auto Save state, Auto Execute state, window position, visual and optimization settings are stored separately and always saved.",
})
syncUI = function()
    pcall(function() EnabledToggle:SetValue(Config.Enabled) end)
    pcall(function() WallCheckToggle:SetValue(Config.WallCheck) end)
    pcall(function() FOVEnabledToggle:SetValue(Config.FOVEnabled) end)
    pcall(function() FOVVisibleToggle:SetValue(Config.FOVVisible) end)
    pcall(function() FOVSlider:SetValue(Config.FOVRadius) end)
    pcall(function() TargetModeDropdown:SetValue(Config.Mode) end)
    for _, field in ipairs({ "ToggleKey", "FOVKey", "GuiKey" }) do
        refreshKeyButton(field, false)
    end
    cachedTarget = nil
end
connect(UserInputService.InputBegan, function(input)
    if UserInputService:GetFocusedTextBox() then
        return
    end
    local name = inputName(input)
    if not name then
        return
    end
    if listeningFor then
        local field = listeningFor
        if name == "Escape" then
            listeningFor = nil
            refreshKeyButton(field, false)
        elseif name == "MouseButton1" then
          
            return
        elseif name == "Backspace" or name == "Delete" then
            listeningFor = nil
            bindSet(field, "None")
            saveBind(field)
            refreshKeyButton(field, false)
            notify(keyLabels[field] .. " cleared", 2)
        else
            local clash = bindConflict(field, name)
            listeningFor = nil
            if clash then
                refreshKeyButton(field, false)
                notify(name .. " is already used by " .. clash, 3)
            else
                bindSet(field, name)
                saveBind(field)
                refreshKeyButton(field, false)
                notify(keyLabels[field] .. " set to " .. name, 2)
            end
        end
        return
    end
    if name == Config.ToggleKey then
        Config.Enabled = not Config.Enabled
        autoSaveSoon()
        if refreshEnabledUI then refreshEnabledUI() end
        notify(Config.Enabled and "Enabled" or "Disabled", 2, "Silent Aim")
    elseif name == Config.FOVKey then
        Config.FOVVisible = not Config.FOVVisible
        autoSaveSoon()
        if refreshFOVVisibleUI then refreshFOVVisibleUI() end
        notify(Config.FOVVisible and "Enabled" or "Disabled", 2, "FOV Circle")
    elseif name == Config.GuiKey then
        pcall(function()
            Window:Minimize()
        end)
        pcall(function()
            local raw = Fluent:GetRawWindow()
            setMenuCursor(not (raw and raw.Minimized))
        end)
    elseif name == uiSettings.binds.stretch then
        toggleStretch()
    elseif name == uiSettings.binds.esp then
        local espSettings = uiSettings.visual.esp
        espSettings.enabled = not espSettings.enabled
        optSaveSoon()
        pcall(function()
            ZombieESP.toggles.enabled:SetValue(espSettings.enabled)
        end)
        notify(espSettings.enabled and "Enabled" or "Disabled", 2, "ESP")
    end
end)
for _, key in ipairs(OPT_KEYS) do
    if uiSettings.opt[key] then
        optSetState(key, true)
    end
end
-- ===== AUTO RE-EXECUTE ON TELEPORT (runs only when "Auto Execute Re-Hopping" is on) =====
do
    local SCRIPT_URL  = "https://raw.githubusercontent.com/matiasxgod/xgodhub/refs/heads/main/Loader.lua"
    local SCRIPT_FILE = "SilentAim.lua"  
    local queueFn = queue_on_teleport or queueonteleport
        or (syn and syn.queue_on_teleport)
        or (fluxus and fluxus.queue_on_teleport)
    local function buildLoader()
        local body
        if SCRIPT_URL ~= "" then
            body = ('loadstring(game:HttpGet(%q))()'):format(SCRIPT_URL)
        elseif type(isfile) == "function" and isfile(SCRIPT_FILE) then
            body = ('loadstring(readfile(%q))()'):format(SCRIPT_FILE)
        end
        if not body then return nil end
        return 'if not game:IsLoaded() then game.Loaded:Wait() end task.wait(1) ' .. body
    end
    if queueFn then
        local queued = false
        teleportConn = Players.LocalPlayer.OnTeleport:Connect(function(state)
            if cleaned or queued then return end
            if not uiSettings.autoExecute then return end
            if state == Enum.TeleportState.Failed then return end
            local loader = buildLoader()
            if not loader then
                return
            end
            if type(saveUISettings) == "function" then pcall(saveUISettings) end
            local ok, err = pcall(queueFn, loader)
            if ok then queued = true end
        end)
    end
end
applyStretch()
-- Touch fix (applied only now, after every element exists): on Android
-- executors the CoreGui container never delivers Activated/
-- MouseButton1Click for touch taps (measured), while PlayerGui does.
-- Moving the GUI earlier made auto-sized labels lock onto a wrong width
-- during the reparent, so the move happens at the very end instead.
-- Off-screen rescue: if the window ended up (mostly) outside the screen --
-- e.g. born while the camera viewport was still zero on mobile, or a saved
-- position from another device -- pull it back to centre and make sure it
-- is visible. Runs again after a second in case an animation moved it.
local function rescueWindowPosition()
    pcall(function()
        if not windowFrame then
            return
        end
        local cam = workspace.CurrentCamera
        if not cam then
            return
        end
        local vp = cam.ViewportSize
        local pos = windowFrame.AbsolutePosition
        local size = windowFrame.AbsoluteSize
        if size.X < 10 then
            return
        end
        local margin = 8
        local tx = math.clamp(pos.X, margin, math.max(margin, vp.X - size.X - margin))
        local ty = math.clamp(pos.Y, margin, math.max(margin, vp.Y - size.Y - margin))
        if tx ~= pos.X or ty ~= pos.Y then
            local fp = windowFrame.Position
            windowFrame.Position = UDim2.new(fp.X.Scale, fp.X.Offset + (tx - pos.X), fp.Y.Scale, fp.Y.Offset + (ty - pos.Y))
        end
        if not windowFrame.Visible then
            windowFrame.Visible = true
        end
    end)
end
rescueWindowPosition()
task.delay(1, rescueWindowPosition)
pcall(function()
    Window:SelectTab(1)
end)
