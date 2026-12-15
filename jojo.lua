--[[
    JOJO GRAPHICS OVERDRIVE
    Version 0.8 - OPTIMIZER EDITION

    Botao OPT no topo: troca o menu pro tema verde e abre as abas de otimizacao.

    Tudo roda SO no seu client (nada replica pro servidor nem pros outros jogadores).

    Mudancas da 0.6:
    - Menu virou gaveta fixa na borda direita (abre/fecha com animacao)
    - Blur no jogo enquanto a gaveta esta aberta
    - Tudo comeca DESLIGADO: o jogo fica igual ao original ate voce ligar algo
    - Bloom bem mais fraco por padrao
    - Bugs corrigidos (stepPBR/pbrReset inexistentes, MenuBlur fora de escopo,
      LayoutOrder, slider de AO que nao existe, efeitos do jogo sendo desligados,
      Sky criado sem precisar, etc.)

    Atalho: RightShift abre/fecha a gaveta.
]]

--==================================================
-- SERVICES
--==================================================

local Players = game:GetService("Players")
local Lighting = game:GetService("Lighting")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local HttpService = game:GetService("HttpService")
local MaterialService = game:GetService("MaterialService")

local Player = Players.LocalPlayer
local PlayerGui = Player:WaitForChild("PlayerGui")
local Terrain = workspace:FindFirstChildOfClass("Terrain") or workspace:WaitForChild("Terrain")

local env = (typeof(getgenv) == "function" and getgenv()) or _G

if env.JGO_Unload then
    pcall(env.JGO_Unload)
end

--==================================================
-- CONFIG
--==================================================

local CONFIG = {
    Version = "0.8",
    ConfigFile = "JGO_Overdrive_Config_v08.json",
    ToggleKey = Enum.KeyCode.RightShift,
    StartOpen = true, -- false = a gaveta comeca fechada

    Background = Color3.fromRGB(20, 21, 25),
    Panel = Color3.fromRGB(34, 35, 40),
    Card = Color3.fromRGB(255, 255, 255),
    CardHover = Color3.fromRGB(255, 255, 255),

    Accent = Color3.fromRGB(214, 218, 228),
    Accent2 = Color3.fromRGB(160, 168, 182),

    Text = Color3.fromRGB(244, 245, 248),
    Secondary = Color3.fromRGB(156, 160, 170),

    Success = Color3.fromRGB(150, 214, 176),
    Warning = Color3.fromRGB(224, 196, 140),
    Danger = Color3.fromRGB(226, 128, 138)
}

--==================================================
-- HELPERS
--==================================================

local function create(class, properties, parent)
    local object = Instance.new(class)

    for property, value in pairs(properties or {}) do
        object[property] = value
    end

    object.Parent = parent

    return object
end

local function corner(object, radius)
    return create("UICorner", { CornerRadius = UDim.new(0, radius or 10) }, object)
end

local function stroke(object, color, transparency)
    return create("UIStroke", {
        Color = color or CONFIG.Accent,
        Transparency = transparency or 0.75,
        Thickness = 1
    }, object)
end

local function tween(object, duration, properties, style)
    local animation = TweenService:Create(
        object,
        TweenInfo.new(duration, style or Enum.EasingStyle.Quart, Enum.EasingDirection.Out),
        properties
    )

    animation:Play()
    return animation
end

local function safeSet(object, property, value)
    return pcall(function()
        object[property] = value
    end)
end

local function safeGet(object, property, fallback)
    local success, value = pcall(function()
        return object[property]
    end)

    if success and value ~= nil then
        return value
    end

    return fallback
end

local function scaleColor(color, k)
    return Color3.new(
        math.clamp(color.R * k, 0, 1),
        math.clamp(color.G * k, 0, 1),
        math.clamp(color.B * k, 0, 1)
    )
end

local connections = {}

local function connect(signal, callback)
    local connection = signal:Connect(callback)
    table.insert(connections, connection)
    return connection
end

local function isPress(input)
    return input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch
end

local function isMove(input)
    return input.UserInputType == Enum.UserInputType.MouseMovement
        or input.UserInputType == Enum.UserInputType.Touch
end

local hasFS = typeof(writefile) == "function"
    and typeof(readfile) == "function"
    and typeof(isfile) == "function"

-- preenchidos mais abaixo (UI)
local notify
local setStatus

--==================================================
-- LIGHTING BACKUP
--==================================================

local LightingProperties = {
    "GlobalShadows", "ShadowSoftness",
    "Brightness", "ClockTime", "ExposureCompensation",
    "Ambient", "OutdoorAmbient",
    "EnvironmentDiffuseScale", "EnvironmentSpecularScale",
    "ColorShift_Top", "ColorShift_Bottom",
    "PrioritizeLightingQuality", "LightingStyle",
    "FogColor", "FogStart", "FogEnd"
}

local OriginalLighting = {}

for _, property in ipairs(LightingProperties) do
    OriginalLighting[property] = safeGet(Lighting, property, nil)
end

local OriginalTechnology = safeGet(Lighting, "Technology", nil)
local OriginalUse2022 = safeGet(MaterialService, "Use2022Materials", nil)

-- escreve em Lighting so quando o valor muda (nao briga com scripts do jogo)
local ManagedProps = { "ExposureCompensation", "ShadowSoftness", "ColorShift_Top", "ColorShift_Bottom", "Ambient", "OutdoorAmbient" }
local lastW = {}

local function resyncL()
    table.clear(lastW)

    for _, property in ipairs(ManagedProps) do
        lastW[property] = OriginalLighting[property]
    end
end

local function setL(property, value)
    if lastW[property] ~= value then
        lastW[property] = value
        safeSet(Lighting, property, value)
    end
end

resyncL()

--==================================================
-- EFFECT MANAGER
--==================================================

local Effects = {}
local EffectBackup = {}
local CreatedEffects = {}

local function acquireEffect(className, name, properties, exact)
    local effect = Lighting:FindFirstChild(name)

    if effect and effect.ClassName ~= className then
        effect = nil
    end

    if not effect and not exact then
        effect = Lighting:FindFirstChildOfClass(className)
    end

    local created = false

    if not effect then
        effect = Instance.new(className)
        effect.Name = name

        -- efeito novo nasce NEUTRO/desligado
        if className == "Atmosphere" then
            effect.Density = 0
            effect.Haze = 0
            effect.Glare = 0
        else
            effect.Enabled = false
        end

        effect.Parent = Lighting
        created = true
    end

    local backup = {}

    for _, property in ipairs(properties) do
        backup[property] = safeGet(effect, property, nil)
    end

    Effects[name] = effect
    EffectBackup[name] = backup
    CreatedEffects[name] = created

    return effect
end

local Bloom = acquireEffect("BloomEffect", "JGO_Bloom", { "Enabled", "Intensity", "Size", "Threshold" })
local ColorFX = acquireEffect("ColorCorrectionEffect", "JGO_Color", { "Enabled", "Brightness", "Contrast", "Saturation", "TintColor" })
local Rays = acquireEffect("SunRaysEffect", "JGO_SunRays", { "Enabled", "Intensity", "Spread" })
local DOF = acquireEffect("DepthOfFieldEffect", "JGO_DepthOfField", { "Enabled", "FarIntensity", "FocusDistance", "InFocusRadius", "NearIntensity" })
local Blur = acquireEffect("BlurEffect", "JGO_Blur", { "Enabled", "Size" }, true)
local MotionBlur = acquireEffect("BlurEffect", "JGO_MotionBlur", { "Enabled", "Size" }, true)
local Atmos = acquireEffect("Atmosphere", "JGO_Atmosphere", { "Density", "Haze", "Glare", "Offset", "Color", "Decay" })

-- blur do fundo quando a gaveta esta aberta (declarado aqui pro unload enxergar)
local MenuBlur = create("BlurEffect", { Name = "JGO_MenuBlur", Size = 0, Enabled = false }, Lighting)

local function applyEnabled(name, effect, on)
    local value = on

    if not on then
        local backup = EffectBackup[name]
        value = (not CreatedEffects[name]) and backup.Enabled == true
    end

    if effect.Enabled ~= value then
        effect.Enabled = value
    end
end

--==================================================
-- TERRAIN: AGUA / NUVENS / CEU
--==================================================

local WaterBackup = {}

for _, property in ipairs({ "WaterColor", "WaterReflectance", "WaterTransparency", "WaterWaveSize", "WaterWaveSpeed" }) do
    WaterBackup[property] = safeGet(Terrain, property, nil)
end

local Clouds = Terrain:FindFirstChildOfClass("Clouds")
local cloudsCreated = false

if not Clouds then
    Clouds = Instance.new("Clouds")
    Clouds.Enabled = false
    Clouds.Parent = Terrain
    cloudsCreated = true
end

local CloudsBackup = {
    Enabled = Clouds.Enabled, Cover = Clouds.Cover, Density = Clouds.Density, Color = Clouds.Color
}

-- Sky so e criado se voce mexer nos sliders de ceu
local Sky = Lighting:FindFirstChildOfClass("Sky")
local skyCreated = false
local SkyBackup = nil

if Sky then
    SkyBackup = { StarCount = Sky.StarCount, SunAngularSize = Sky.SunAngularSize, MoonAngularSize = Sky.MoonAngularSize }
end

local function ensureSky()
    if not Sky then
        Sky = Instance.new("Sky")
        Sky.Name = "JGO_Sky"
        Sky.Parent = Lighting
        skyCreated = true
        SkyBackup = { StarCount = Sky.StarCount, SunAngularSize = Sky.SunAngularSize, MoonAngularSize = Sky.MoonAngularSize }
    end

    return Sky
end

--==================================================
-- DEFAULTS / ESTADO  (tudo comeca desligado)
--==================================================

local origExposure = math.clamp(safeGet(Lighting, "ExposureCompensation", 0), -3, 3)

local Defaults = {
    ShadowSoftness = safeGet(Lighting, "ShadowSoftness", 0.2),
    Diffuse = safeGet(Lighting, "EnvironmentDiffuseScale", 1),
    Specular = safeGet(Lighting, "EnvironmentSpecularScale", 1),
    BloomEnabled = false, BloomIntensity = 0.25, BloomSize = 20, BloomThreshold = 1.5,
    ColorEnabled = false, Saturation = 0.08, Contrast = 0.06, ColorBrightness = 0,
    TintR = 255, TintG = 250, TintB = 245, Exposure = origExposure,
    RaysEnabled = false, RayIntensity = 0.05, RaySpread = 0.8,
    DOFEnabled = false, DOFFocus = 20, DOFRadius = 30, DOFNear = 0.1, DOFFar = 0.2,
    BlurEnabled = false, BlurSize = 8,
    AtmosEnabled = false, Density = 0.1, Haze = 0.6, Glare = 0.1, Offset = 0.1
}

-- o que os presets ligam por cima do Defaults
local LookOn = { BloomEnabled = true, ColorEnabled = true, RaysEnabled = true, AtmosEnabled = true }
local LookReset = { ShadowDepth = 0, Bounce = 0, Reflect = 0, Wetness = 0, Contact = 0, Vignette = 0, AutoStrength = 1 }

-- valores "base" (o que o usuario escolheu). O motor soma modificadores automaticos por cima.
local Base = {
    ShadowSoftness = Defaults.ShadowSoftness,
    RayIntensity = Defaults.RayIntensity,
    Exposure = Defaults.Exposure,
    ShadowDepth = 0,
    Bounce = 0,
    Reflect = 0,
    Wetness = 0,
    Contact = 0,
    MotionBlur = 0,
    Vignette = 0,
    AutoStrength = 0,
    TargetFPS = 0,
    ForceShadows = false,
    LightShadows = false,
    AutoFocus = true,
    CloudsOn = Clouds.Enabled
}

local User = { Bloom = false, Rays = false, DOF = false, Blur = false, Color = false }

-- limites impostos pelo governador de FPS
local Q = { DOF = true, Rays = true, Contact = true, LightShadows = true, Bloom = true, PartShadows = true }

local Tint = { R = Defaults.TintR, G = Defaults.TintG, B = Defaults.TintB }

local Flags = {
    Running = true,
    Rainbow = false, Pulse = false, Disco = false, Shake = false,
    FreezeTime = false, FOV = false, Fullbright = false
}

local Tuning = {
    RainbowSpeed = 0.15, PulseSpeed = 3, PulseAmp = 0.25,
    DiscoSpeed = 0.1, ShakeAmount = 0.4,
    FOV = 70, FrozenTime = Lighting.ClockTime
}

-- estado automatico (suavizado)
local Auto = { Gold = 0, Night = 0, Indoor = 0, Elev = 0, Phase = "DAY", FocusDist = 60 }

local OrigAmbient = OriginalLighting.Ambient or Color3.fromRGB(70, 70, 70)
local OrigOutdoor = OriginalLighting.OutdoorAmbient or Color3.fromRGB(127, 127, 127)

local AmbientBase = { Ambient = OrigAmbient, Outdoor = OrigOutdoor }

local AtmosphereSettings = {
    Enabled = Defaults.AtmosEnabled,
    Density = Defaults.Density,
    Haze = Defaults.Haze,
    Glare = Defaults.Glare,
    Offset = Defaults.Offset
}

local AtmosOrig = {
    Color = CreatedEffects.JGO_Atmosphere and Color3.fromRGB(235, 240, 255) or Atmos.Color,
    Decay = CreatedEffects.JGO_Atmosphere and Color3.fromRGB(130, 140, 155) or Atmos.Decay
}

local AtmosBase = { Color = AtmosOrig.Color, Decay = AtmosOrig.Decay }

local K = {}

-- borda de vidro: brilha nos cantos e some no meio
function K.glassStroke(object, transparency)
    local line = create("UIStroke", {
        Color = Color3.new(1, 1, 1),
        Transparency = transparency or 0.5,
        Thickness = 1
    }, object)

    create("UIGradient", {
        Rotation = 45,
        Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 0),
            NumberSequenceKeypoint.new(0.5, 0.78),
            NumberSequenceKeypoint.new(1, 0.25)
        })
    }, line)

    return line
end
K.WARM = Color3.fromRGB(255, 218, 178)
K.COOL = Color3.fromRGB(190, 208, 255)
K.GOLD_ATMOS = Color3.fromRGB(255, 185, 130)
K.NIGHT_ATMOS = Color3.fromRGB(70, 85, 130)
K.CLOUD_NIGHT = Color3.fromRGB(60, 70, 100)

--==================================================
-- APLICACAO CENTRAL (base + modificadores automaticos)
--==================================================

local function applyAmbient()
    if Flags.Disco or Flags.Fullbright then
        return
    end

    local k = 1 - Base.ShadowDepth * 0.75

    setL("Ambient", scaleColor(AmbientBase.Ambient, k))
    setL("OutdoorAmbient", scaleColor(AmbientBase.Outdoor, k))
end

local atmosActive = false

local function updateAtmosphere()
    if not AtmosphereSettings.Enabled then
        if atmosActive then
            atmosActive = false

            for property, value in pairs(EffectBackup.JGO_Atmosphere) do
                if value ~= nil then
                    safeSet(Atmos, property, value)
                end
            end
        end

        return
    end

    atmosActive = true

    local s = Base.AutoStrength

    local haze = AtmosphereSettings.Haze + (Auto.Gold * 0.8 + Auto.Night * 0.3) * s
    local glare = AtmosphereSettings.Glare + Auto.Gold * 0.5 * s

    Atmos.Density = AtmosphereSettings.Density
    Atmos.Haze = math.clamp(haze, 0, 10)
    Atmos.Glare = math.clamp(glare, 0, 10)
    Atmos.Offset = AtmosphereSettings.Offset

    Atmos.Color = AtmosBase.Color
        :Lerp(K.GOLD_ATMOS, math.clamp(Auto.Gold * s, 0, 1))
        :Lerp(K.NIGHT_ATMOS, math.clamp(Auto.Night * s, 0, 1))

    Atmos.Decay = AtmosBase.Decay
end

local function refreshFX()
    if not Flags.Running then
        return
    end

    local s = Base.AutoStrength
    local g, n, i = Auto.Gold * s, Auto.Night * s, Auto.Indoor

    -- liga/desliga (usuario E governador). Desligado = volta ao que o jogo tinha
    applyEnabled("JGO_Bloom", Bloom, User.Bloom and Q.Bloom)
    applyEnabled("JGO_SunRays", Rays, User.Rays and Q.Rays)
    applyEnabled("JGO_DepthOfField", DOF, User.DOF and Q.DOF)
    applyEnabled("JGO_Blur", Blur, User.Blur)
    applyEnabled("JGO_Color", ColorFX, User.Color)

    -- raios de sol: mais fortes com sol baixo, sem sol de noite/interior
    if User.Rays then
        local rayMul = (1 + g * 1.6) * (1 - math.clamp(n, 0, 1)) * (1 - i * 0.8)
        Rays.Intensity = math.clamp(Base.RayIntensity * rayMul, 0, 1)
    end

    -- exposicao: olho se adapta no escuro/interior
    setL("ExposureCompensation", Base.Exposure + g * 0.04 + n * 0.12 + i * 0.18 * s)

    -- cor da imagem
    if User.Color and not Flags.Rainbow then
        local base = Color3.fromRGB(Tint.R, Tint.G, Tint.B)
        ColorFX.TintColor = base:Lerp(K.WARM, math.clamp(g * 0.7, 0, 1)):Lerp(K.COOL, math.clamp(n * 0.6, 0, 1))
    end

    -- sombras
    setL("ShadowSoftness", math.clamp(Base.ShadowSoftness + g * 0.1, 0, 1))

    local topBase = OriginalLighting.ColorShift_Top or Color3.new(0, 0, 0)
    setL("ColorShift_Top", topBase:Lerp(Color3.fromRGB(255, 170, 100), math.clamp(g * 0.5, 0, 1)))

    if Base.Bounce > 0 then
        setL("ColorShift_Bottom", scaleColor(Color3.fromRGB(120, 98, 76), Base.Bounce))
    else
        setL("ColorShift_Bottom", OriginalLighting.ColorShift_Bottom or Color3.new(0, 0, 0))
    end

    applyAmbient()
    updateAtmosphere()

    -- nuvens acompanham a luz
    if Clouds.Parent ~= Terrain then
        Clouds.Parent = Terrain
    end

    if Clouds.Enabled ~= Base.CloudsOn then
        Clouds.Enabled = Base.CloudsOn
    end

    if Base.CloudsOn then
        local color = CloudsBackup.Color
            :Lerp(K.GOLD_ATMOS, math.clamp(g * 0.8, 0, 1))
            :Lerp(K.CLOUD_NIGHT, math.clamp(n * 0.85, 0, 1))

        if Clouds.Color ~= color then
            Clouds.Color = color
        end
    end
end

--==================================================
-- FUTURE / PBR 2022 (so quando voce pedir)
--==================================================

local function tryFuture()
    local ok = pcall(function()
        Lighting.Technology = Enum.Technology.Future
    end)

    if not ok and typeof(sethiddenproperty) == "function" then
        ok = pcall(sethiddenproperty, Lighting, "Technology", Enum.Technology.Future)
    end

    return ok
end

local function setPBRMaterials(on)
    local ok = pcall(function()
        MaterialService.Use2022Materials = on
    end)

    if not ok and typeof(sethiddenproperty) == "function" then
        ok = pcall(sethiddenproperty, MaterialService, "Use2022Materials", on)
    end

    return ok
end

-- valores iniciais SO nos efeitos criados por este script
if CreatedEffects.JGO_Bloom then
    Bloom.Intensity = Defaults.BloomIntensity
    Bloom.Size = Defaults.BloomSize
    Bloom.Threshold = Defaults.BloomThreshold
end

if CreatedEffects.JGO_Color then
    ColorFX.Brightness = Defaults.ColorBrightness
    ColorFX.Contrast = Defaults.Contrast
    ColorFX.Saturation = Defaults.Saturation
end

if CreatedEffects.JGO_SunRays then
    Rays.Spread = Defaults.RaySpread
    Rays.Intensity = Defaults.RayIntensity
end

if CreatedEffects.JGO_DepthOfField then
    DOF.FocusDistance = Defaults.DOFFocus
    DOF.InFocusRadius = Defaults.DOFRadius
    DOF.NearIntensity = Defaults.DOFNear
    DOF.FarIntensity = Defaults.DOFFar
end

if CreatedEffects.JGO_Blur then
    Blur.Size = Defaults.BlurSize
end

MotionBlur.Enabled = false
MotionBlur.Size = 0

--==================================================
-- MATERIAL ENGINE (reflexo estilo PBR + chao molhado)
--==================================================

local Spec = {}
local Wet = {}

do
    local specByName = {
        Metal = 0.30, DiamondPlate = 0.35, Foil = 0.55, CorrodedMetal = 0.12,
        Glass = 0.18, Ice = 0.20, Glacier = 0.15, Marble = 0.10, Granite = 0.07,
        SmoothPlastic = 0.05, Plastic = 0.03, Concrete = 0.02, Pavement = 0.02,
        Asphalt = 0.02, Slate = 0.04, Basalt = 0.04, Cobblestone = 0.02, Brick = 0.02,
        Rock = 0.02, Limestone = 0.02, Sandstone = 0.01, Wood = 0.02, WoodPlanks = 0.02,
        Salt = 0.03, Snow = 0.04, Mud = 0.02
    }

    local wetByName = {
        Asphalt = 1, Pavement = 1, Concrete = 0.8, Cobblestone = 1, Slate = 0.9,
        Basalt = 0.9, Rock = 0.5, Brick = 0.6, Granite = 0.6, Limestone = 0.5,
        Sandstone = 0.3, Marble = 0.3, Pebble = 0.5, Mud = 0.7
    }

    for name, value in pairs(specByName) do
        local ok, material = pcall(function() return Enum.Material[name] end)
        if ok and material then Spec[material] = value end
    end

    for name, value in pairs(wetByName) do
        local ok, material = pcall(function() return Enum.Material[name] end)
        if ok and material then Wet[material] = value end
    end
end

local ReflBackup = setmetatable({}, { __mode = "k" })
local ShadowBackup = setmetatable({}, { __mode = "k" })
local LightBackup = setmetatable({}, { __mode = "k" })

local ScanSource = {}
local scanIndex = 1
local rescanAt = nil
local scanActive = false -- so varre o mapa depois que voce ligar algo de material/sombra

local contactFolder = create("Folder", { Name = "JGO_Contacts" }, workspace)

local function requestRescan(delay)
    scanActive = true
    rescanAt = os.clock() + (delay or 0.35)
end

local function processInstance(inst)
    if not inst.Parent or inst:IsDescendantOf(contactFolder) then
        return
    end

    if inst:IsA("Light") then
        if LightBackup[inst] == nil then
            LightBackup[inst] = inst.Shadows
        end

        local want = Flags.Running and Q.LightShadows and Base.LightShadows
        inst.Shadows = want or LightBackup[inst]

    elseif inst:IsA("BasePart") and not inst:IsA("Terrain") then
        if inst.Parent and inst.Parent:FindFirstChildOfClass("Humanoid") then
            return
        end

        -- sombras
        if ShadowBackup[inst] == nil then
            ShadowBackup[inst] = inst.CastShadow
        end

        local wantShadow = ShadowBackup[inst]
            or (Flags.Running and Q.PartShadows and Base.ForceShadows
                and inst.Transparency < 0.95 and inst.Size.Magnitude > 0.8)
            or false

        if inst.CastShadow ~= wantShadow then
            inst.CastShadow = wantShadow
        end

        -- reflexo
        if ReflBackup[inst] == nil then
            ReflBackup[inst] = inst.Reflectance
        end

        local original = ReflBackup[inst]
        local target = original
        local spec = Spec[inst.Material]

        if Flags.Running and spec and not inst:FindFirstChildOfClass("SurfaceAppearance") then
            target = spec * Base.Reflect

            local wet = Wet[inst.Material]

            if wet then
                target += wet * 0.3 * Base.Wetness
            end

            target = math.clamp(math.max(original, target), 0, 1)
        end

        if math.abs(inst.Reflectance - target) > 0.001 then
            inst.Reflectance = target
        end
    end
end

connect(workspace.DescendantAdded, function(inst)
    if scanActive and (inst:IsA("BasePart") or inst:IsA("Light")) then
        table.insert(ScanSource, inst)
    end
end)

local function stepScan()
    if rescanAt and os.clock() >= rescanAt then
        rescanAt = nil
        ScanSource = workspace:GetDescendants()
        scanIndex = 1
    end

    if scanIndex > #ScanSource then
        return
    end

    local t0 = os.clock()

    while scanIndex <= #ScanSource and os.clock() - t0 < 0.003 do
        local inst = ScanSource[scanIndex]
        scanIndex += 1

        if inst.ClassName ~= "Terrain" then
            pcall(processInstance, inst)
        end
    end
end

local function restoreParts()
    for part, value in pairs(ReflBackup) do
        if part.Parent then pcall(function() part.Reflectance = value end) end
    end

    for part, value in pairs(ShadowBackup) do
        if part.Parent then pcall(function() part.CastShadow = value end) end
    end

    for light, value in pairs(LightBackup) do
        if light.Parent then pcall(function() light.Shadows = value end) end
    end
end

--==================================================
-- CONTACT SHADOWS (sombra de contato nos personagens)
--==================================================

local contacts = {}
local filterList = { contactFolder }
local filterTimer = 0

local contactParams = RaycastParams.new()
contactParams.FilterType = Enum.RaycastFilterType.Exclude
contactParams.IgnoreWater = true

local function clearContacts()
    for plr, disc in pairs(contacts) do
        disc:Destroy()
        contacts[plr] = nil
    end
end

local function rebuildFilter()
    filterList = { contactFolder }

    for _, plr in ipairs(Players:GetPlayers()) do
        if plr.Character then
            table.insert(filterList, plr.Character)
        end
    end
end

local function makeDisc()
    return create("Part", {
        Name = "JGO_Contact",
        Shape = Enum.PartType.Cylinder,
        Material = Enum.Material.SmoothPlastic,
        Color = Color3.new(0, 0, 0),
        Anchored = true,
        CanCollide = false,
        CanQuery = false,
        CanTouch = false,
        CastShadow = false,
        Transparency = 1,
        Size = Vector3.new(0.05, 3, 3)
    }, contactFolder)
end

local function stepContacts()
    if Base.Contact <= 0.01 or not Q.Contact or not Flags.Running then
        if next(contacts) then
            clearContacts()
        end

        return
    end

    local camera = workspace.CurrentCamera
    local camPos = camera and camera.CFrame.Position or Vector3.zero

    contactParams.FilterDescendantsInstances = filterList

    local present = {}

    for _, plr in ipairs(Players:GetPlayers()) do
        local char = plr.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")

        if hrp and (hrp.Position - camPos).Magnitude < 150 then
            present[plr] = true

            local hit = workspace:Raycast(hrp.Position, Vector3.new(0, -12, 0), contactParams)
            local disc = contacts[plr]

            if hit then
                if not disc then
                    disc = makeDisc()
                    contacts[plr] = disc
                end

                local dist = (hit.Position - hrp.Position).Magnitude
                local size = 3.2 * (1 + dist * 0.08)

                disc.Size = Vector3.new(0.05, size, size)
                disc.CFrame = CFrame.new(hit.Position + hit.Normal * 0.04, hit.Position + hit.Normal)
                    * CFrame.Angles(0, math.pi / 2, 0)

                disc.Transparency = 1 - Base.Contact * 0.6 * math.clamp(1 - dist / 12, 0, 1)
            elseif disc then
                disc.Transparency = 1
            end
        end
    end

    for plr, disc in pairs(contacts) do
        if not present[plr] then
            disc:Destroy()
            contacts[plr] = nil
        end
    end
end

--==================================================
-- NUVENS 3D LOCAIS (volumetricas, so no seu client)
--==================================================

local CL = {
    on = false, count = 30, alt = 300, speed = 6, opacity = 0.45, R = 1300,
    clouds = {}, windX = 0, windZ = 0, y = nil, acc = 0, rebuildAt = nil, folder = nil
}

function CL.clear()
    if CL.folder then
        CL.folder:Destroy()
        CL.folder = nil
    end

    CL.clouds = {}
end

function CL.build()
    CL.clear()
    CL.rebuildAt = nil

    if not CL.on then
        return
    end

    CL.folder = create("Folder", { Name = "JGO_Clouds" }, workspace)

    local rng = Random.new(os.time())

    for _ = 1, CL.count do
        local w = rng:NextNumber(120, 260)

        local cloud = {
            x = rng:NextNumber(-CL.R, CL.R),
            z = rng:NextNumber(-CL.R, CL.R),
            dy = rng:NextNumber(-50, 70),
            blobs = {}
        }

        for _ = 1, rng:NextInteger(5, 8) do
            local bw = w * rng:NextNumber(0.45, 0.85)
            local height = rng:NextNumber(-0.05, 0.28) * w

            local part = create("Part", {
                Name = "Puff",
                Shape = Enum.PartType.Ball,
                Material = Enum.Material.SmoothPlastic,
                Anchored = true,
                CanCollide = false,
                CanQuery = false,
                CanTouch = false,
                CastShadow = false,
                Transparency = 1,
                Size = Vector3.new(bw, bw * rng:NextNumber(0.35, 0.5), bw * rng:NextNumber(0.7, 1))
            }, CL.folder)

            table.insert(cloud.blobs, {
                part = part,
                off = Vector3.new(rng:NextNumber(-0.6, 0.6) * w, height, rng:NextNumber(-0.4, 0.4) * w),
                shade = 0.8 + math.clamp(height / w, 0, 0.28) * 0.7,
                k = rng:NextNumber(0.75, 1)
            })
        end

        table.insert(CL.clouds, cloud)
    end
end

function CL.step(dt)
    if CL.rebuildAt and os.clock() >= CL.rebuildAt then
        CL.build()
    end

    if not CL.on or not CL.folder then
        return
    end

    CL.acc += dt

    if CL.acc < 0.1 then
        return
    end

    local d = CL.acc
    CL.acc = 0

    local camera = workspace.CurrentCamera

    if not camera then
        return
    end

    local cam = camera.CFrame.Position

    CL.y = CL.y and (CL.y + (cam.Y - CL.y) * math.min(1, d * 1.5)) or cam.Y
    CL.windX += d * CL.speed
    CL.windZ += d * CL.speed * 0.35

    local R = CL.R

    local tint = Color3.new(1, 1, 1)
        :Lerp(K.GOLD_ATMOS, math.clamp(Auto.Gold * 0.75, 0, 1))
        :Lerp(K.CLOUD_NIGHT, math.clamp(Auto.Night * 0.85, 0, 1))

    local plist, clist, n = {}, {}, 0

    for _, cloud in ipairs(CL.clouds) do
        local dx = ((cloud.x + CL.windX - cam.X + R) % (2 * R)) - R
        local dz = ((cloud.z + CL.windZ - cam.Z + R) % (2 * R)) - R
        local dist = math.sqrt(dx * dx + dz * dz)
        local fade = math.clamp((dist - R * 0.5) / (R * 0.4), 0, 1)
        local base = Vector3.new(cam.X + dx, CL.y + CL.alt + cloud.dy, cam.Z + dz)

        for _, blob in ipairs(cloud.blobs) do
            local part = blob.part
            local tr = 1 - CL.opacity * blob.k

            tr = tr + (1 - tr) * fade

            if math.abs(part.Transparency - tr) > 0.01 then
                part.Transparency = tr
            end

            part.Color = scaleColor(tint, blob.shade)

            n += 1
            plist[n] = part
            clist[n] = CFrame.new(base + blob.off)
        end
    end

    if n > 0 then
        workspace:BulkMoveTo(plist, clist, Enum.BulkMoveMode.FireCFrameChanged)
    end
end

--==================================================
-- AUTO ENGINE (sol, interior, foco, motion blur, governador)
--==================================================

local sampleParams = RaycastParams.new()
sampleParams.FilterType = Enum.RaycastFilterType.Exclude
sampleParams.IgnoreWater = true

local function castRay(origin, direction)
    local list = table.clone(filterList)
    sampleParams.FilterDescendantsInstances = list

    for _ = 1, 4 do
        local result = workspace:Raycast(origin, direction, sampleParams)

        if not result then
            return nil
        end

        local inst = result.Instance

        if inst == Terrain or inst.Transparency <= 0.85 then
            return result
        end

        table.insert(list, inst)
        sampleParams.FilterDescendantsInstances = list
    end

    return nil
end

local indoorTarget = 0
local sampleTimer = 0

local function stepSample()
    local camera = workspace.CurrentCamera

    if not camera then
        return
    end

    local origin = camera.CFrame.Position
    local sunDir = Lighting:GetSunDirection()
    local dir = sunDir.Y > 0.05 and sunDir or Vector3.new(0, 1, 0)

    indoorTarget = castRay(origin, dir * 600) and 1 or 0

    local focus = castRay(origin, camera.CFrame.LookVector * 400)
    Auto.FocusDist = focus and math.clamp((focus.Position - origin).Magnitude, 4, 400) or 400
end

local function stepAuto(dt)
    local elev = Lighting:GetSunDirection().Y

    local goldTarget = math.clamp(1 - math.abs(elev - 0.1) / 0.28, 0, 1)
    local nightTarget = math.clamp((-elev + 0.02) * 4, 0, 1)

    local a = 1 - math.exp(-dt * 2.5)

    Auto.Elev = elev
    Auto.Gold += (goldTarget - Auto.Gold) * a
    Auto.Night += (nightTarget - Auto.Night) * a
    Auto.Indoor += (indoorTarget - Auto.Indoor) * (1 - math.exp(-dt * 1.5))

    if Auto.Night > 0.5 then
        Auto.Phase = "NIGHT"
    elseif Auto.Gold > 0.45 then
        Auto.Phase = "GOLDEN HOUR"
    else
        Auto.Phase = "DAY"
    end

    -- auto foco do DOF
    if User.DOF and Q.DOF and Base.AutoFocus then
        DOF.FocusDistance += (Auto.FocusDist - DOF.FocusDistance) * (1 - math.exp(-dt * 4))
    end
end

local lastLook = Vector3.new(0, 0, 1)
local motionSize = 0

local function stepMotionBlur(dt)
    local camera = workspace.CurrentCamera

    if not camera or dt <= 0 then
        return
    end

    local look = camera.CFrame.LookVector
    local angle = math.deg(math.acos(math.clamp(look:Dot(lastLook), -1, 1)))
    lastLook = look

    local speed = angle / dt
    local target = math.clamp((speed - 40) / 8, 0, 20) * Base.MotionBlur

    motionSize += (target - motionSize) * math.min(1, dt * 12)

    local on = Flags.Running and motionSize > 0.4

    if MotionBlur.Enabled ~= on then
        MotionBlur.Enabled = on
    end

    if on then
        MotionBlur.Size = motionSize
    end
end

-- governador de FPS: baixa a qualidade sozinho se o jogo ficar pesado
local qualityTier = 3
local govLow, govHigh = 0, 0
local startClock = os.clock()

local function setTier(tier)
    qualityTier = tier

    Q.DOF = tier >= 3
    Q.Contact = tier >= 3
    Q.Rays = tier >= 2
    Q.LightShadows = tier >= 2
    Q.Bloom = tier >= 1
    Q.PartShadows = tier >= 1

    refreshFX()

    if scanActive then
        requestRescan(0.2)
    end

    if notify then
        notify("Qualidade automatica: nivel " .. tier .. "/3", tier >= 2 and CONFIG.Success or CONFIG.Warning)
    end
end

--==================================================
-- OTIMIZADOR (tudo local e reversivel)
--==================================================

local OPT = {
    f = { noshadows = false, lightshadows = false, flat = false, textures = false,
        particles = false, lights = false, hideall = false, hideacc = false },
    hideDist = 0,
    bk = setmetatable({}, { __mode = "k" }),
    hidden = setmetatable({}, { __mode = "k" }),
    removed = {}, postBk = {}, atmoBk = {},
    src = {}, idx = 1, rescanAt = nil, active = false,
    state = {}, postOn = false,
    auto = false, autoTarget = 25, autoLow = 0, stage = 0,
    acc = 0, hacc = 0
}

function OPT.get(inst)
    local b = OPT.bk[inst]

    if not b then
        b = {}
        OPT.bk[inst] = b
    end

    return b
end

function OPT.process(inst)
    if not inst.Parent then
        return
    end

    local f = OPT.f

    if inst:IsA("BasePart") then
        if inst.ClassName == "Terrain" or inst:IsDescendantOf(contactFolder) or inst.Parent == CL.folder then
            return
        end

        if inst.Parent:FindFirstChildOfClass("Humanoid") or inst:FindFirstAncestorOfClass("Accessory") then
            return
        end

        local b = OPT.get(inst)

        if b.cast == nil then
            b.cast = inst.CastShadow
            b.mat = inst.Material
            b.refl = inst.Reflectance
        end

        local wantCast = b.cast and not f.noshadows

        if inst.CastShadow ~= wantCast then
            inst.CastShadow = wantCast
        end

        local m = b.mat
        local flat = f.flat and m ~= Enum.Material.Glass and m ~= Enum.Material.Neon and m ~= Enum.Material.ForceField

        local wantMat = flat and Enum.Material.SmoothPlastic or b.mat
        local wantRefl = flat and 0 or b.refl

        if inst.Material ~= wantMat then
            inst.Material = wantMat
        end

        if inst.Reflectance ~= wantRefl then
            inst.Reflectance = wantRefl
        end

    elseif inst:IsA("Decal") or inst:IsA("Texture") then
        local model = inst:FindFirstAncestorOfClass("Model")

        if model and model:FindFirstChildOfClass("Humanoid") then
            return
        end

        local b = OPT.get(inst)

        if b.tr == nil then
            b.tr = inst.Transparency
        end

        local want = f.textures and 1 or b.tr

        if inst.Transparency ~= want then
            inst.Transparency = want
        end

    elseif inst:IsA("SurfaceAppearance") then
        if f.textures then
            local b = OPT.get(inst)
            b.parent = inst.Parent
            table.insert(OPT.removed, inst)
            inst.Parent = nil
        end

    elseif inst:IsA("ParticleEmitter") or inst:IsA("Trail") or inst:IsA("Beam")
        or inst:IsA("Fire") or inst:IsA("Smoke") or inst:IsA("Sparkles") then
        local b = OPT.get(inst)

        if b.en == nil then
            b.en = inst.Enabled
        end

        local want = b.en and not f.particles

        if inst.Enabled ~= want then
            inst.Enabled = want
        end

    elseif inst:IsA("Light") then
        local b = OPT.get(inst)

        if b.en == nil then
            b.en = inst.Enabled
            b.sh = inst.Shadows
        end

        local wantEn = b.en and not f.lights
        local wantSh = b.sh and not f.lightshadows

        if inst.Enabled ~= wantEn then
            inst.Enabled = wantEn
        end

        if inst.Shadows ~= wantSh then
            inst.Shadows = wantSh
        end
    end
end

function OPT.restoreInst(inst, b)
    if not inst.Parent then
        return
    end

    if b.cast ~= nil then
        inst.CastShadow = b.cast
        inst.Material = b.mat
        inst.Reflectance = b.refl
    elseif b.tr ~= nil then
        inst.Transparency = b.tr
    elseif b.en ~= nil then
        inst.Enabled = b.en

        if b.sh ~= nil then
            inst.Shadows = b.sh
        end
    end
end

function OPT.restoreSA()
    for _, inst in ipairs(OPT.removed) do
        local b = OPT.bk[inst]

        if b and b.parent and b.parent.Parent then
            inst.Parent = b.parent
        end
    end

    OPT.removed = {}
end

function OPT.rescan(delay)
    OPT.active = true
    OPT.rescanAt = os.clock() + (delay or 0.3)
end

function OPT.stepScan()
    if OPT.rescanAt and os.clock() >= OPT.rescanAt then
        OPT.rescanAt = nil
        OPT.src = workspace:GetDescendants()
        OPT.idx = 1
    end

    local src = OPT.src

    if OPT.idx > #src then
        if #src > 0 then
            OPT.src = {}
            OPT.idx = 1
        end

        return
    end

    local t0 = os.clock()

    while OPT.idx <= #src and os.clock() - t0 < 0.003 do
        local inst = src[OPT.idx]
        OPT.idx += 1
        pcall(OPT.process, inst)
    end
end

connect(workspace.DescendantAdded, function(inst)
    if OPT.active then
        table.insert(OPT.src, inst)
    end
end)

-- opcoes globais (cada uma lembra o valor original)

function OPT.quality(v)
    v = math.floor(v)

    if v <= 0 and not OPT.state.q then
        return true
    end

    if OPT.origQ == nil then
        pcall(function() OPT.origQ = settings().Rendering.QualityLevel end)
    end

    local ok = pcall(function()
        if v <= 0 then
            settings().Rendering.QualityLevel = OPT.origQ
        else
            settings().Rendering.QualityLevel = Enum.QualityLevel[string.format("Level%02d", v)]
        end
    end)

    OPT.state.q = v > 0
    return ok
end

function OPT.tech(on)
    if not on and not OPT.state.tech then
        return true
    end

    local target = on and Enum.Technology.Compatibility or OriginalTechnology

    if not target then
        return false
    end

    local ok = pcall(function() Lighting.Technology = target end)

    if not ok and typeof(sethiddenproperty) == "function" then
        ok = pcall(sethiddenproperty, Lighting, "Technology", target)
    end

    OPT.state.tech = on and ok
    return ok
end

function OPT.gshadows(on)
    if not on and not OPT.state.gs then
        return
    end

    if on then
        safeSet(Lighting, "GlobalShadows", false)
    else
        safeSet(Lighting, "GlobalShadows", OriginalLighting.GlobalShadows ~= false)
    end

    OPT.state.gs = on
end

function OPT.postfx(on)
    if on then
        local ours = {}

        for _, effect in pairs(Effects) do
            ours[effect] = true
        end

        local function strip(container)
            for _, e in ipairs(container:GetChildren()) do
                if not ours[e] and e.Name ~= "JGO_MenuBlur" then
                    if e:IsA("PostEffect") then
                        if OPT.postBk[e] == nil then
                            OPT.postBk[e] = e.Enabled
                        end

                        e.Enabled = false
                    elseif e:IsA("Atmosphere") then
                        if OPT.atmoBk[e] == nil then
                            OPT.atmoBk[e] = { e.Density, e.Haze }
                        end

                        e.Density = 0
                        e.Haze = 0
                    end
                end
            end
        end

        strip(Lighting)

        if workspace.CurrentCamera then
            strip(workspace.CurrentCamera)
        end
    else
        for e, v in pairs(OPT.postBk) do
            if e.Parent then e.Enabled = v end
        end

        for e, v in pairs(OPT.atmoBk) do
            if e.Parent then
                e.Density = v[1]
                e.Haze = v[2]
            end
        end

        table.clear(OPT.postBk)
        table.clear(OPT.atmoBk)
    end
end

function OPT.water(on)
    if not on and not OPT.state.water then
        return
    end

    if on then
        safeSet(Terrain, "WaterWaveSize", 0)
        safeSet(Terrain, "WaterWaveSpeed", 0)
        safeSet(Terrain, "WaterReflectance", 0)
    else
        for property, value in pairs(WaterBackup) do
            if value ~= nil then safeSet(Terrain, property, value) end
        end
    end

    OPT.state.water = on
end

function OPT.decor(on)
    if not on and not OPT.state.decor then
        return true
    end

    if OPT.origDecor == nil then
        OPT.origDecor = safeGet(Terrain, "Decoration", true)
    end

    local value = false

    if not on then
        value = OPT.origDecor
    end

    local ok = pcall(function() Terrain.Decoration = value end)

    if not ok and typeof(sethiddenproperty) == "function" then
        ok = pcall(sethiddenproperty, Terrain, "Decoration", value)
    end

    OPT.state.decor = on and ok
    return ok
end

function OPT.reverb(on)
    if not on and not OPT.state.rev then
        return
    end

    local service = game:GetService("SoundService")

    if OPT.origRev == nil then
        OPT.origRev = safeGet(service, "AmbientReverb", Enum.ReverbType.NoReverb)
    end

    safeSet(service, "AmbientReverb", on and Enum.ReverbType.NoReverb or OPT.origRev)
    OPT.state.rev = on
end

-- esconder outros jogadores (so no seu client)
function OPT.stepHide()
    local f = OPT.f
    local active = f.hideall or f.hideacc or OPT.hideDist > 0

    if not active and not next(OPT.hidden) then
        return
    end

    local camera = workspace.CurrentCamera
    local camPos = camera and camera.CFrame.Position or Vector3.zero

    for _, plr in ipairs(Players:GetPlayers()) do
        local char = plr ~= Player and plr.Character

        if char then
            local hrp = char:FindFirstChild("HumanoidRootPart")
            local far = OPT.hideDist > 0 and hrp and (hrp.Position - camPos).Magnitude > OPT.hideDist
            local hideAll = active and (f.hideall or far)

            for _, d in ipairs(char:GetDescendants()) do
                if d:IsA("BasePart") then
                    local want = 0

                    if hideAll then
                        want = 1
                    elseif f.hideacc and d:FindFirstAncestorOfClass("Accessory") then
                        want = 1
                    end

                    if d.LocalTransparencyModifier ~= want then
                        d.LocalTransparencyModifier = want
                        OPT.hidden[d] = want == 1 or nil
                    end
                end
            end
        end
    end
end

function OPT.tick(dt, fps)
    OPT.hacc += dt

    if OPT.hacc >= 0.5 then
        OPT.hacc = 0
        pcall(OPT.stepHide)
    end

    OPT.acc += dt

    if OPT.acc < 1 then
        return
    end

    OPT.acc = 0

    if OPT.postOn then
        pcall(OPT.postfx, true)
    end

    if OPT.auto and os.clock() - startClock > 8 then
        if fps < OPT.autoTarget then
            OPT.autoLow += 1
        else
            OPT.autoLow = 0
        end

        if OPT.autoLow >= 5 and OPT.stage < 3 then
            local names = { "LEVE", "MEDIO", "ULTRA" }

            OPT.autoLow = 0
            OPT.stage += 1
            OPT.preset(names[OPT.stage])
            notify("Auto Boost: perfil " .. names[OPT.stage], CONFIG.Warning)
        end
    end
end

function OPT.analyze()
    local c = { parts = 0, mesh = 0, decals = 0, fx = 0, lights = 0, pbr = 0 }

    for _, d in ipairs(workspace:GetDescendants()) do
        if d:IsA("BasePart") then
            c.parts += 1

            if d:IsA("MeshPart") then
                c.mesh += 1
            end
        elseif d:IsA("Decal") or d:IsA("Texture") then
            c.decals += 1
        elseif d:IsA("ParticleEmitter") or d:IsA("Trail") or d:IsA("Beam")
            or d:IsA("Fire") or d:IsA("Smoke") or d:IsA("Sparkles") then
            c.fx += 1
        elseif d:IsA("Light") then
            c.lights += 1
        elseif d:IsA("SurfaceAppearance") then
            c.pbr += 1
        end
    end

    return c
end

function OPT.shutdown()
    for inst, b in pairs(OPT.bk) do
        pcall(OPT.restoreInst, inst, b)
    end

    OPT.restoreSA()
    OPT.postOn = false
    OPT.postfx(false)
    OPT.gshadows(false)
    OPT.tech(false)
    OPT.quality(0)
    OPT.water(false)
    OPT.decor(false)
    OPT.reverb(false)

    for part in pairs(OPT.hidden) do
        pcall(function() part.LocalTransparencyModifier = 0 end)
    end

    table.clear(OPT.hidden)

    for key in pairs(OPT.f) do
        OPT.f[key] = false
    end

    OPT.hideDist = 0
end

--==================================================
-- GUI ROOT
--==================================================

local guiParent = PlayerGui

pcall(function()
    if typeof(gethui) == "function" then
        guiParent = gethui()
    end
end)

local previous = guiParent:FindFirstChild("JGO_Overdrive_UI")

if previous then
    previous:Destroy()
end

local screen = create("ScreenGui", {
    Name = "JGO_Overdrive_UI",
    ResetOnSpawn = false,
    DisplayOrder = 999,
    IgnoreGuiInset = true,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling
}, guiParent)

pcall(function()
    screen.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
end)

--==================================================
-- VINHETA
--==================================================

local vignetteGradients = {}

local function vignetteEdge(position, size, rotation)
    local frame = create("Frame", {
        Position = position,
        Size = size,
        BackgroundColor3 = Color3.new(0, 0, 0),
        BorderSizePixel = 0,
        Active = false,
        ZIndex = 0
    }, screen)

    table.insert(vignetteGradients, create("UIGradient", { Rotation = rotation }, frame))
end

vignetteEdge(UDim2.new(0, 0, 0, 0), UDim2.new(0.28, 0, 1, 0), 0)
vignetteEdge(UDim2.new(0.72, 0, 0, 0), UDim2.new(0.28, 0, 1, 0), 180)
vignetteEdge(UDim2.new(0, 0, 0, 0), UDim2.new(1, 0, 0.32, 0), 90)
vignetteEdge(UDim2.new(0, 0, 0.68, 0), UDim2.new(1, 0, 0.32, 0), 270)

local function updateVignette()
    local strength = Flags.Running and Base.Vignette or 0

    for _, gradient in ipairs(vignetteGradients) do
        gradient.Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 1 - strength * 0.85),
            NumberSequenceKeypoint.new(1, 1)
        })
    end
end

updateVignette()

--==================================================
-- TOASTS
--==================================================

local ToastHolder = create("Frame", {
    AnchorPoint = Vector2.new(0.5, 0),
    Position = UDim2.new(0.5, 0, 0, 12),
    Size = UDim2.fromOffset(280, 220),
    BackgroundTransparency = 1,
    ZIndex = 50
}, screen)

create("UIListLayout", {
    Padding = UDim.new(0, 6),
    HorizontalAlignment = Enum.HorizontalAlignment.Center,
    SortOrder = Enum.SortOrder.LayoutOrder
}, ToastHolder)

notify = function(text, color)
    local toast = create("TextLabel", {
        Size = UDim2.fromOffset(260, 32),
        BackgroundColor3 = Color3.fromRGB(30, 31, 36),
        BackgroundTransparency = 1,
        Text = text,
        TextColor3 = CONFIG.Text,
        TextTransparency = 1,
        Font = Enum.Font.GothamMedium,
        TextSize = 11,
        ZIndex = 51
    }, ToastHolder)

    corner(toast, 8)

    local toastStroke = create("UIStroke", {
        Color = color or CONFIG.Accent,
        Transparency = 1,
        Thickness = 1
    }, toast)

    tween(toast, 0.2, { BackgroundTransparency = 0.2, TextTransparency = 0 })
    tween(toastStroke, 0.2, { Transparency = 0.3 })

    task.delay(2.2, function()
        if toast.Parent then
            tween(toast, 0.3, { BackgroundTransparency = 1, TextTransparency = 1 })
            tween(toastStroke, 0.3, { Transparency = 1 })
            task.wait(0.35)

            if toast.Parent then
                toast:Destroy()
            end
        end
    end)
end

--==================================================
-- JANELA PRINCIPAL (GAVETA)
--==================================================

local viewport = workspace.CurrentCamera.ViewportSize

local windowWidth = math.min(460, math.max(300, viewport.X - 24))
local windowHeight = math.clamp(viewport.Y - 24, 300, 720)

K.MARGIN = 12
local OPEN_POS = UDim2.new(1, -K.MARGIN, 0.5, 0)
local CLOSED_POS = UDim2.new(1, windowWidth + 30, 0.5, 0)

local Main = create("Frame", {
    Name = "Main",
    AnchorPoint = Vector2.new(1, 0.5),
    Position = CLOSED_POS,
    Size = UDim2.fromOffset(windowWidth, windowHeight),
    BackgroundColor3 = CONFIG.Background,
    BackgroundTransparency = 0.32,
    BorderSizePixel = 0,
    ClipsDescendants = true,
    Active = true,
    Visible = CONFIG.StartOpen
}, screen)

corner(Main, 22)
K.glassStroke(Main, 0.45)

-- reflexo de luz no topo do vidro
do
    local gloss = create("Frame", {
        Name = "Gloss",
        Size = UDim2.fromScale(1, 0.5),
        BackgroundColor3 = Color3.new(1, 1, 1),
        BorderSizePixel = 0,
        Active = false,
        ZIndex = 0
    }, Main)

    corner(gloss, 22)

    create("UIGradient", {
        Rotation = 90,
        Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 0.9),
            NumberSequenceKeypoint.new(1, 1)
        })
    }, gloss)
end

local Topbar = create("Frame", {
    Size = UDim2.new(1, 0, 0, 48),
    BackgroundTransparency = 1,
    BorderSizePixel = 0
}, Main)

local AccentLine = create("Frame", {
    Position = UDim2.new(0, 16, 1, -1),
    Size = UDim2.new(1, -32, 0, 1),
    BackgroundColor3 = Color3.new(1, 1, 1),
    BorderSizePixel = 0
}, Topbar)

local LineGradient = create("UIGradient", {
    Transparency = NumberSequence.new({
        NumberSequenceKeypoint.new(0, 1),
        NumberSequenceKeypoint.new(0.5, 0.45),
        NumberSequenceKeypoint.new(1, 1)
    })
}, AccentLine)

create("TextLabel", {
    Position = UDim2.new(0, 15, 0, 0),
    Size = UDim2.new(1, -150, 1, 0),
    TextTruncate = Enum.TextTruncate.AtEnd,
    BackgroundTransparency = 1,
    Text = "JGO  /  OVERDRIVE",
    TextColor3 = CONFIG.Text,
    Font = Enum.Font.GothamBold,
    TextSize = 15,
    TextXAlignment = Enum.TextXAlignment.Left
}, Topbar)

corner(create("TextLabel", {
    AnchorPoint = Vector2.new(1, 0.5),
    Position = UDim2.new(1, -48, 0.5, 0),
    Size = UDim2.fromOffset(38, 20),
    BackgroundColor3 = Color3.new(1, 1, 1),
    BackgroundTransparency = 0.86,
    Text = CONFIG.Version,
    TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold,
    TextSize = 10
}, Topbar), 6)

local Close = create("TextButton", {
    AnchorPoint = Vector2.new(1, 0.5),
    Position = UDim2.new(1, -12, 0.5, 0),
    Size = UDim2.fromOffset(26, 26),
    BackgroundColor3 = Color3.new(1, 1, 1),
    BackgroundTransparency = 0.88,
    Text = ">",
    TextColor3 = Color3.new(1, 1, 1),
    Font = Enum.Font.GothamBold,
    TextSize = 15,
    AutoButtonColor = false
}, Topbar)

corner(Close, 7)

K.modeBtn = create("TextButton", {
    AnchorPoint = Vector2.new(1, 0.5),
    Position = UDim2.new(1, -94, 0.5, 0),
    Size = UDim2.fromOffset(40, 22),
    BackgroundColor3 = Color3.new(1, 1, 1),
    BackgroundTransparency = 0.86,
    Text = "OPT",
    TextColor3 = CONFIG.Accent,
    Font = Enum.Font.GothamBold,
    TextSize = 10,
    AutoButtonColor = false
}, Topbar)

corner(K.modeBtn, 8)

connect(K.modeBtn.Activated, function()
    K.setMode(K.mode == "opt" and "gfx" or "opt")
end)

--==================================================
-- SIDEBAR / PAGES
--==================================================

local Sidebar = create("ScrollingFrame", {
    Position = UDim2.new(0, 10, 0, 58),
    Size = UDim2.new(0, 104, 1, -68),
    BackgroundColor3 = Color3.new(0, 0, 0),
    BackgroundTransparency = 0.72,
    BorderSizePixel = 0,
    ScrollBarThickness = 0,
    CanvasSize = UDim2.new(),
    AutomaticCanvasSize = Enum.AutomaticSize.Y
}, Main)

corner(Sidebar, 16)
K.glassStroke(Sidebar, 0.78)

local Content = create("Frame", {
    Position = UDim2.new(0, 122, 0, 58),
    Size = UDim2.new(1, -132, 1, -68),
    BackgroundTransparency = 1,
    BorderSizePixel = 0
}, Main)

create("UIListLayout", { Padding = UDim.new(0, 7), SortOrder = Enum.SortOrder.LayoutOrder }, Sidebar)

create("UIPadding", {
    PaddingTop = UDim.new(0, 10), PaddingBottom = UDim.new(0, 10),
    PaddingLeft = UDim.new(0, 7), PaddingRight = UDim.new(0, 7)
}, Sidebar)

local Navigation = {
    { "Overview", "HOME", "gfx" },
    { "Auto", "AUTO", "gfx" },
    { "Shadows", "SHADOWS", "gfx" },
    { "Materials", "MATERIALS", "gfx" },
    { "PostFX", "POST FX", "gfx" },
    { "Atmosphere", "ATMOS", "gfx" },
    { "World", "WORLD", "gfx" },
    { "Chaos", "CHAOS", "gfx" },
    { "OptBoost", "BOOST", "opt" },
    { "OptRender", "RENDER", "opt" },
    { "OptWorld", "MUNDO", "opt" },
    { "OptPlayers", "PLAYERS", "opt" },
    { "Config", "CONFIG", "both" }
}

K.navMode = {}
local pages, navButtons, navBars = {}, {}, {}

for index, item in ipairs(Navigation) do
    local pageName = item[1]
    K.navMode[pageName] = item[3]

    local button = create("TextButton", {
        Size = UDim2.new(1, 0, 0, 37),
        BackgroundColor3 = Color3.new(1, 1, 1),
        BackgroundTransparency = 1,
        Text = item[2],
        TextColor3 = CONFIG.Secondary,
        TextSize = 10,
        Font = Enum.Font.GothamBold,
        AutoButtonColor = false,
        LayoutOrder = index
    }, Sidebar)

    corner(button, 12)

    local bar = create("Frame", {
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 3, 0.5, 0),
        Size = UDim2.fromOffset(3, 0),
        BackgroundColor3 = Color3.new(1, 1, 1),
        BorderSizePixel = 0
    }, button)

    corner(bar, 3)

    navButtons[pageName] = button
    navBars[pageName] = bar

    local page = create("ScrollingFrame", {
        Name = pageName,
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = 3,
        ScrollBarImageColor3 = CONFIG.Accent,
        CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        Visible = false
    }, Content)

    create("UIPadding", {
        PaddingTop = UDim.new(0, 5), PaddingBottom = UDim.new(0, 12),
        PaddingLeft = UDim.new(0, 3), PaddingRight = UDim.new(0, 8)
    }, page)

    create("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, page)

    pages[pageName] = page
end

local function switchPage(name)
    for pageName, page in pairs(pages) do
        local selected = pageName == name

        page.Visible = selected

        tween(navButtons[pageName], 0.18, {
            BackgroundTransparency = selected and 0.8 or 1,
            TextColor3 = selected and Color3.new(1, 1, 1) or CONFIG.Secondary
        })

        tween(navBars[pageName], 0.18, { Size = UDim2.fromOffset(3, selected and 18 or 0) })
    end
end

for pageName, button in pairs(navButtons) do
    connect(button.Activated, function()
        switchPage(pageName)
    end)
end

-- modo inicial: so as abas graficas aparecem
for name, button in pairs(navButtons) do
    button.Visible = K.navMode[name] ~= "opt"
end

--==================================================
-- TEMAS (cinza = grafico / verde = otimizador)
--==================================================

K.mode = "gfx"
K.theme = "gray"

K.Themes = {
    gray = {
        Background = Color3.fromRGB(20, 21, 25), Panel = Color3.fromRGB(34, 35, 40),
        Accent = Color3.fromRGB(214, 218, 228), Accent2 = Color3.fromRGB(160, 168, 182),
        Secondary = Color3.fromRGB(156, 160, 170), Glass = Color3.new(1, 1, 1)
    },
    green = {
        Background = Color3.fromRGB(9, 24, 16), Panel = Color3.fromRGB(14, 38, 26),
        Accent = Color3.fromRGB(104, 236, 156), Accent2 = Color3.fromRGB(62, 186, 118),
        Secondary = Color3.fromRGB(134, 176, 152), Glass = Color3.fromRGB(190, 255, 214)
    }
}

function K.near(a, b)
    return math.abs(a.R - b.R) < 0.008 and math.abs(a.G - b.G) < 0.008 and math.abs(a.B - b.B) < 0.008
end

function K.applyTheme(name)
    local old, new = K.Themes[K.theme], K.Themes[name]

    if not new or name == K.theme then
        return
    end

    local keys = { "Background", "Panel", "Accent", "Accent2", "Secondary" }

    local function swap(color)
        for _, key in ipairs(keys) do
            if K.near(color, old[key]) then
                return new[key]
            end
        end

        return nil
    end

    for _, d in ipairs(screen:GetDescendants()) do
        if d:IsA("GuiObject") then
            local bg = swap(d.BackgroundColor3)

            if bg then
                d.BackgroundColor3 = bg
            elseif K.near(d.BackgroundColor3, old.Glass) and (d.BackgroundTransparency >= 0.5 or d.Name == "Gloss") then
                d.BackgroundColor3 = new.Glass
            end

            if d:IsA("TextLabel") or d:IsA("TextButton") or d:IsA("TextBox") then
                local text = swap(d.TextColor3)

                if text then
                    d.TextColor3 = text
                end
            end

            if d:IsA("ScrollingFrame") then
                local bar = swap(d.ScrollBarImageColor3)

                if bar then
                    d.ScrollBarImageColor3 = bar
                end
            end
        elseif d:IsA("UIStroke") then
            if K.near(d.Color, old.Glass) then
                d.Color = new.Glass
            end
        elseif d:IsA("UIGradient") then
            local points = d.Color.Keypoints

            if #points == 2 and K.near(points[1].Value, old.Accent) and K.near(points[2].Value, old.Accent2) then
                d.Color = ColorSequence.new(new.Accent, new.Accent2)
            end
        end
    end

    for _, key in ipairs(keys) do
        CONFIG[key] = new[key]
    end

    K.theme = name
end

function K.setMode(mode)
    K.mode = mode

    local opt = mode == "opt"

    K.applyTheme(opt and "green" or "gray")
    K.BLUR_SIZE = opt and 12 or 26

    if MenuBlur.Enabled then
        tween(MenuBlur, 0.3, { Size = K.BLUR_SIZE })
    end

    for name, button in pairs(navButtons) do
        local m = K.navMode[name]
        button.Visible = (m == "both") or (m == mode)
    end

    if K.modeBtn then
        K.modeBtn.Text = opt and "GFX" or "OPT"
    end

    switchPage(opt and "OptBoost" or "Overview")
    notify(opt and "Modo otimizador ligado" or "Modo grafico", CONFIG.Success)
end

--==================================================
-- COMPONENTES
--==================================================

local controls = {}
local activeSlider = nil

-- ordem garantida dos itens em cada pagina
local orderCounter = setmetatable({}, { __mode = "k" })

local function nextOrder(parent)
    orderCounter[parent] = (orderCounter[parent] or 0) + 1
    return orderCounter[parent]
end

local function addHeader(parent, title, description)
    local holder = create("Frame", {
        Size = UDim2.new(1, -3, 0, 57), BackgroundTransparency = 1, LayoutOrder = nextOrder(parent)
    }, parent)

    create("TextLabel", {
        Size = UDim2.new(1, 0, 0, 28), BackgroundTransparency = 1, Text = title,
        TextColor3 = CONFIG.Text, Font = Enum.Font.GothamBold, TextSize = 17,
        TextXAlignment = Enum.TextXAlignment.Left
    }, holder)

    create("TextLabel", {
        Position = UDim2.new(0, 0, 0, 27), Size = UDim2.new(1, 0, 0, 28),
        BackgroundTransparency = 1, Text = description, TextColor3 = CONFIG.Secondary,
        Font = Enum.Font.Gotham, TextSize = 10, TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top
    }, holder)
end

local function addSection(parent, title)
    return create("TextLabel", {
        Size = UDim2.new(1, -3, 0, 24), BackgroundTransparency = 1,
        Text = string.upper(title), TextColor3 = CONFIG.Accent2,
        Font = Enum.Font.GothamBold, TextSize = 11, TextXAlignment = Enum.TextXAlignment.Left,
        LayoutOrder = nextOrder(parent)
    }, parent)
end

local function makeCard(parent, height)
    local card = create("Frame", {
        Size = UDim2.new(1, -3, 0, height),
        BackgroundColor3 = CONFIG.Card,
        BackgroundTransparency = 0.93,
        BorderSizePixel = 0,
        LayoutOrder = nextOrder(parent)
    }, parent)

    corner(card, 14)
    create("UIStroke", { Color = Color3.new(1, 1, 1), Transparency = 0.9, Thickness = 1 }, card)

    connect(card.MouseEnter, function() tween(card, 0.12, { BackgroundTransparency = 0.87 }) end)
    connect(card.MouseLeave, function() tween(card, 0.12, { BackgroundTransparency = 0.93 }) end)

    return card
end

local function addInfo(parent, text, height)
    local card = makeCard(parent, height or 46)

    local label = create("TextLabel", {
        Position = UDim2.new(0, 12, 0, 0), Size = UDim2.new(1, -24, 1, 0),
        BackgroundTransparency = 1, Text = text, TextColor3 = CONFIG.Secondary,
        Font = Enum.Font.Gotham, TextSize = 10, TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Center
    }, card)

    return label
end

local function addSlider(parent, key, title, min, max, initial, step, callback)
    local card = makeCard(parent, 65)

    create("TextLabel", {
        Position = UDim2.new(0, 12, 0, 6), Size = UDim2.new(1, -90, 0, 22),
        BackgroundTransparency = 1, Text = title, TextColor3 = CONFIG.Text,
        Font = Enum.Font.GothamMedium, TextSize = 11, TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd
    }, card)

    local valueLabel = create("TextLabel", {
        AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -12, 0, 6),
        Size = UDim2.fromOffset(68, 22), BackgroundTransparency = 1,
        TextColor3 = CONFIG.Accent2, Text = "", Font = Enum.Font.GothamBold,
        TextSize = 10, TextXAlignment = Enum.TextXAlignment.Right
    }, card)

    local hit = create("Frame", {
        Position = UDim2.new(0, 12, 0, 32), Size = UDim2.new(1, -24, 0, 24),
        BackgroundTransparency = 1, Active = true
    }, card)

    local bar = create("Frame", {
        AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 0, 0.5, 0),
        Size = UDim2.new(1, 0, 0, 6), BackgroundColor3 = Color3.new(1, 1, 1),
        BackgroundTransparency = 0.84,
        BorderSizePixel = 0
    }, hit)

    corner(bar, 5)

    local fill = create("Frame", {
        Size = UDim2.new(0, 0, 1, 0), BackgroundColor3 = CONFIG.Accent, BorderSizePixel = 0
    }, bar)

    corner(fill, 5)
    create("UIGradient", { Color = ColorSequence.new(CONFIG.Accent, CONFIG.Accent2) }, fill)

    local knob = create("Frame", {
        AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0, 0.5),
        Size = UDim2.fromOffset(14, 14), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0
    }, bar)

    corner(knob, 20)

    initial = math.clamp(initial, min, max)
    local value = initial

    local function render()
        local percent = (value - min) / (max - min)

        fill.Size = UDim2.new(percent, 0, 1, 0)
        knob.Position = UDim2.new(percent, 0, 0.5, 0)

        if step < 0.1 then
            valueLabel.Text = string.format("%.2f", value)
        elseif step < 1 then
            valueLabel.Text = string.format("%.1f", value)
        else
            valueLabel.Text = tostring(math.floor(value + 0.5))
        end
    end

    local function setValue(newValue, silent)
        value = math.clamp(math.floor((newValue / step) + 0.5) * step, min, max)
        render()

        if not silent then
            callback(value)
        end
    end

    local function fromX(x)
        local width = bar.AbsoluteSize.X

        if width > 0 then
            setValue(min + (max - min) * math.clamp((x - bar.AbsolutePosition.X) / width, 0, 1))
        end
    end

    connect(hit.InputBegan, function(input)
        if isPress(input) then
            activeSlider = { fromX = fromX, page = parent }
            parent.ScrollingEnabled = false
            tween(knob, 0.1, { Size = UDim2.fromOffset(18, 18) })
            fromX(input.Position.X)
        end
    end)

    connect(hit.InputEnded, function(input)
        if isPress(input) then
            tween(knob, 0.1, { Size = UDim2.fromOffset(14, 14) })
        end
    end)

    render()

    controls[key] = { set = setValue, get = function() return value end, default = initial }
end

connect(UIS.InputChanged, function(input)
    if activeSlider and isMove(input) then
        activeSlider.fromX(input.Position.X)
    end
end)

connect(UIS.InputEnded, function(input)
    if activeSlider and isPress(input) then
        activeSlider.page.ScrollingEnabled = true
        activeSlider = nil
    end
end)

K.OFF_COLOR = Color3.fromRGB(88, 90, 100)

local function addToggle(parent, key, title, initial, callback)
    local card = makeCard(parent, 46)

    create("TextLabel", {
        Position = UDim2.new(0, 12, 0, 0), Size = UDim2.new(1, -75, 1, 0),
        BackgroundTransparency = 1, Text = title, TextColor3 = CONFIG.Text,
        Font = Enum.Font.GothamMedium, TextSize = 11, TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd
    }, card)

    local button = create("TextButton", {
        AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12, 0.5, 0),
        Size = UDim2.fromOffset(43, 23),
        BackgroundColor3 = initial and CONFIG.Accent or K.OFF_COLOR,
        Text = "", AutoButtonColor = false
    }, card)

    corner(button, 20)

    local knob = create("Frame", {
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(initial and 1 or 0, initial and -20 or 3, 0.5, 0),
        Size = UDim2.fromOffset(16, 16),
        BackgroundColor3 = initial and Color3.fromRGB(35, 37, 43) or Color3.new(1, 1, 1),
        BorderSizePixel = 0
    }, button)

    corner(knob, 20)

    local enabled = initial

    local function setValue(state, silent)
        enabled = state and true or false

        tween(button, 0.15, { BackgroundColor3 = enabled and CONFIG.Accent or K.OFF_COLOR })
        tween(knob, 0.15, {
            Position = UDim2.new(enabled and 1 or 0, enabled and -20 or 3, 0.5, 0),
            BackgroundColor3 = enabled and Color3.fromRGB(35, 37, 43) or Color3.new(1, 1, 1)
        })

        if not silent then
            callback(enabled)
        end
    end

    connect(button.Activated, function()
        setValue(not enabled)
    end)

    controls[key] = { set = setValue, get = function() return enabled end, default = initial }
end

local function addAction(parent, title, description, callback, accent)
    local card = makeCard(parent, 52)

    create("Frame", {
        Position = UDim2.new(0, 0, 0.5, 0), AnchorPoint = Vector2.new(0, 0.5),
        Size = UDim2.fromOffset(3, 28), BackgroundColor3 = accent or CONFIG.Accent, BorderSizePixel = 0
    }, card)

    local button = create("TextButton", {
        Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "", AutoButtonColor = false
    }, card)

    create("TextLabel", {
        Position = UDim2.new(0, 14, 0, 5), Size = UDim2.new(1, -30, 0, 19),
        BackgroundTransparency = 1, Text = title, TextColor3 = CONFIG.Text,
        Font = Enum.Font.GothamBold, TextSize = 11, TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd
    }, card)

    create("TextLabel", {
        Position = UDim2.new(0, 14, 0, 25), Size = UDim2.new(1, -30, 0, 18),
        BackgroundTransparency = 1, Text = description, TextColor3 = CONFIG.Secondary,
        Font = Enum.Font.Gotham, TextSize = 9, TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd
    }, card)

    connect(button.Activated, callback)
end

local function noSave(...)
    for _, key in ipairs({ ... }) do
        if controls[key] then
            controls[key].nosave = true
        end
    end
end

local function noReset(...)
    for _, key in ipairs({ ... }) do
        if controls[key] then
            controls[key].noreset = true
        end
    end
end

-- empurra os valores dos sliders pros efeitos quando voce liga um deles
local function pushLook()
    local c = controls

    Bloom.Intensity = c.BloomIntensity.get()
    Bloom.Size = c.BloomSize.get()
    Bloom.Threshold = c.BloomThreshold.get()

    ColorFX.Saturation = c.Saturation.get()
    ColorFX.Contrast = c.Contrast.get()
    ColorFX.Brightness = c.ColorBrightness.get()

    Rays.Spread = c.RaySpread.get()

    DOF.InFocusRadius = c.DOFRadius.get()
    DOF.NearIntensity = c.DOFNear.get()
    DOF.FarIntensity = c.DOFFar.get()

    if not (Base.AutoFocus and User.DOF) then
        DOF.FocusDistance = c.DOFFocus.get()
    end

    Blur.Size = c.BlurSize.get()
end

--==================================================
-- PAGES
--==================================================

local Home = pages.Overview
local AutoPage = pages.Auto
local Shadows = pages.Shadows
local Materials = pages.Materials
local PostFX = pages.PostFX
local AtmospherePage = pages.Atmosphere
local World = pages.World
local Chaos = pages.Chaos
local ConfigPage = pages.Config

addHeader(Home, "Rendering Overview", "JOJO Graphics Overdrive. Tudo comeca desligado: escolha um preset ou ligue o que quiser.")
addHeader(AutoPage, "Auto Engine", "Roda sozinho depois que voce sobe o Auto Grade. Os sliders ajustam a intensidade.")
addHeader(Shadows, "Shadow Engine", "Sombras reais, profundidade, rebote de luz e contato")
addHeader(Materials, "Material Engine", "Reflexo estilo PBR, chao molhado e materiais 2022")
addHeader(PostFX, "Post Processing", "Efeitos de camera e imagem cinematografica")
addHeader(AtmospherePage, "Atmosphere Engine", "Nevoa, brilho e profundidade")
addHeader(World, "World Controller", "Luz, horario, agua, nuvens e ceu")
addHeader(Chaos, "Chaos Lab", "Efeitos malucos. Cuidado com o que voce ativa.")
addHeader(ConfigPage, "Config & System", "Salvar, carregar, restaurar e descarregar")

--==================================================
-- OVERVIEW: STATUS + GRAFICO
--==================================================

addSection(Home, "System status")

local statusCard = makeCard(Home, 118)

local fpsLabel = create("TextLabel", {
    Position = UDim2.new(0, 13, 0, 8), Size = UDim2.new(1, -26, 0, 22),
    BackgroundTransparency = 1, Text = "FPS: medindo...", TextColor3 = CONFIG.Success,
    Font = Enum.Font.GothamBold, TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left
}, statusCard)

local statusLabel = create("TextLabel", {
    Position = UDim2.new(0, 13, 0, 30), Size = UDim2.new(1, -26, 0, 16),
    BackgroundTransparency = 1, Text = "TUDO DESLIGADO (graficos originais)", TextColor3 = CONFIG.Secondary,
    Font = Enum.Font.Gotham, TextSize = 9, TextXAlignment = Enum.TextXAlignment.Left
}, statusCard)

setStatus = function(text)
    statusLabel.Text = text
end

local graph = create("Frame", {
    Position = UDim2.new(0, 13, 0, 52), Size = UDim2.new(1, -26, 0, 54),
    BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.6, BorderSizePixel = 0
}, statusCard)

corner(graph, 6)

K.GRAPH_POINTS = 32
local graphBars, fpsHistory = {}, {}

for i = 1, K.GRAPH_POINTS do
    fpsHistory[i] = 0

    graphBars[i] = create("Frame", {
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.new((i - 1) / K.GRAPH_POINTS, 1, 1, -2),
        Size = UDim2.new(1 / K.GRAPH_POINTS, -2, 0.03, 0),
        BackgroundColor3 = CONFIG.Success, BorderSizePixel = 0
    }, graph)
end

--==================================================
-- PRESETS
--==================================================

local Presets = {
    REALISM = {
        desc = "Sombras fundas, reflexo, rebote e vinheta.",
        v = { BloomIntensity = 0.3, BloomThreshold = 1.5, Saturation = 0.1, Contrast = 0.12,
            Haze = 0.9, Density = 0.12, ShadowDepth = 0.4, Bounce = 0.5, Reflect = 1.3,
            Wetness = 0.25, Contact = 0.8, Vignette = 0.35, RayIntensity = 0.06,
            ForceShadows = true, LightShadows = true }
    },
    CINEMATIC = {
        desc = "Bloom leve, profundidade e cores de cinema.",
        v = { BloomIntensity = 0.4, BloomSize = 24, BloomThreshold = 1.3, Saturation = 0.12,
            Contrast = 0.12, RayIntensity = 0.07, Density = 0.12, Haze = 1.1, Glare = 0.2,
            Vignette = 0.3 }
    },
    VIBRANT = {
        desc = "Mais saturacao e cor intensa.",
        v = { BloomIntensity = 0.35, BloomSize = 20, BloomThreshold = 1.2, Saturation = 0.35,
            Contrast = 0.1, RayIntensity = 0.05, Density = 0.08, Haze = 0.5 }
    },
    NATURAL = {
        desc = "Melhoria sutil, sem exagero.",
        v = { BloomIntensity = 0.15, BloomSize = 18, BloomThreshold = 1.6, Saturation = 0.05,
            Contrast = 0.03, RaysEnabled = false, Density = 0.05, Haze = 0.4, Glare = 0 }
    },
    NOIR = {
        desc = "Preto e branco dramatico.",
        v = { Saturation = -1, Contrast = 0.35, BloomIntensity = 0.2, BloomThreshold = 1.5,
            Haze = 1.5, Density = 0.2, Exposure = -0.2, TintR = 235, TintG = 240, TintB = 255,
            Vignette = 0.6 }
    },
    CYBERPUNK = {
        desc = "Neon roxo e nevoa densa.",
        v = { Saturation = 0.5, Contrast = 0.2, BloomIntensity = 0.8, BloomSize = 32,
            BloomThreshold = 1.0, TintR = 220, TintG = 190, TintB = 255, Haze = 2, Density = 0.25,
            Glare = 0.5, RayIntensity = 0.1, Wetness = 0.6, Reflect = 1.2 }
    },
    SUNSET = {
        desc = "Hora dourada com raios de sol.",
        v = { TintR = 255, TintG = 215, TintB = 175, Saturation = 0.25, Contrast = 0.12,
            BloomIntensity = 0.5, BloomSize = 28, BloomThreshold = 1.2, RayIntensity = 0.12,
            Haze = 1.5, Glare = 0.6, Density = 0.18 }
    },
    HORROR = {
        desc = "Escuro, esverdeado e sufocante.",
        v = { Saturation = -0.35, Contrast = 0.25, ColorBrightness = -0.05, Exposure = -0.6,
            Density = 0.35, Haze = 3, TintR = 190, TintG = 215, TintB = 200, BloomIntensity = 0.15,
            RaysEnabled = false, ShadowDepth = 0.6, Vignette = 0.7 }
    },
    FOOD_PORN = {
        desc = "Tudo parece comida de revista.",
        v = { TintR = 255, TintG = 235, TintB = 205, Saturation = 0.4, Contrast = 0.15,
            BloomIntensity = 0.45, BloomSize = 24, BloomThreshold = 1.2, DOFEnabled = true,
            DOFRadius = 20, DOFNear = 0.15, DOFFar = 0.35, Haze = 0.3, Density = 0.05 }
    }
}

local PresetOrder = { "REALISM", "CINEMATIC", "VIBRANT", "NATURAL", "NOIR", "CYBERPUNK", "SUNSET", "HORROR", "FOOD_PORN" }

local function setControl(key, value)
    local control = controls[key]

    if control then
        control.set(value)
    end
end

local function resetLook()
    for key, default in pairs(Defaults) do
        setControl(key, default)
    end

    for key, value in pairs(LookOn) do
        setControl(key, value)
    end

    for key, value in pairs(LookReset) do
        setControl(key, value)
    end

    setControl("ForceShadows", false)
    setControl("LightShadows", false)
end

local function applyPreset(name)
    local preset = Presets[name]

    if not preset then
        return
    end

    resetLook()

    for key, value in pairs(preset.v) do
        setControl(key, value)
    end

    local label = (string.gsub(name, "_", " "))
    setStatus("PRESET ATIVO: " .. label)
    notify("Preset: " .. label, CONFIG.Accent2)
end

--==================================================
-- AUTO PAGE
--==================================================

addSection(AutoPage, "Estado ao vivo")

local autoLive = addInfo(AutoPage, "carregando...", 96)
autoLive.TextSize = 11
autoLive.Font = Enum.Font.GothamMedium
autoLive.TextColor3 = CONFIG.Text

addSection(AutoPage, "Auto Grade (sol / interior)")

addSlider(AutoPage, "AutoStrength", "Auto Grade Strength (0 = off)", 0, 1.5, Base.AutoStrength, 0.05, function(v)
    Base.AutoStrength = v
end)

addSection(AutoPage, "Camera")

addToggle(AutoPage, "AutoFocus", "DOF Auto Focus (segue a mira)", Base.AutoFocus, function(v)
    Base.AutoFocus = v
end)

addSlider(AutoPage, "MotionBlur", "Motion Blur", 0, 1, Base.MotionBlur, 0.05, function(v)
    Base.MotionBlur = v
end)

addSlider(AutoPage, "Vignette", "Vignette", 0, 1, Base.Vignette, 0.05, function(v)
    Base.Vignette = v
    updateVignette()
end)

addSection(AutoPage, "Auto Quality (governador de FPS)")

addSlider(AutoPage, "TargetFPS", "Target FPS (0 = desligado)", 0, 120, Base.TargetFPS, 5, function(v)
    Base.TargetFPS = v

    if v == 0 and qualityTier < 3 then
        setTier(3)
    end
end)

addInfo(AutoPage, "Se o FPS medio ficar abaixo do alvo, o script desliga DOF, contato, raios, sombras de luz e bloom, nessa ordem. Quando o FPS sobe, ele religa.", 62)

--==================================================
-- SHADOWS PAGE
--==================================================

addSection(Shadows, "Native shadow rendering")

addToggle(Shadows, "GlobalShadows", "Global Shadows", safeGet(Lighting, "GlobalShadows", true), function(v)
    safeSet(Lighting, "GlobalShadows", v)
end)

addToggle(Shadows, "PrioritizeQuality", "Prioritize Lighting Quality", safeGet(Lighting, "PrioritizeLightingQuality", true), function(v)
    safeSet(Lighting, "PrioritizeLightingQuality", v)
end)

addSlider(Shadows, "ShadowSoftness", "Shadow Softness", 0, 1, Defaults.ShadowSoftness, 0.01, function(v)
    Base.ShadowSoftness = v
end)

addSection(Shadows, "Shadow engine")

addSlider(Shadows, "ShadowDepth", "Shadow Depth (sombra mais funda)", 0, 1, Base.ShadowDepth, 0.01, function(v)
    Base.ShadowDepth = v
end)

addSlider(Shadows, "Bounce", "Bounce Light (luz de rebote)", 0, 1, Base.Bounce, 0.01, function(v)
    Base.Bounce = v
end)

addSlider(Shadows, "Contact", "Contact Shadows (personagens)", 0, 1, Base.Contact, 0.05, function(v)
    Base.Contact = v
end)

addToggle(Shadows, "ForceShadows", "Forcar sombra em todas as partes", Base.ForceShadows, function(v)
    Base.ForceShadows = v
    requestRescan()
end)

addToggle(Shadows, "LightShadows", "Sombras em PointLight / SpotLight", Base.LightShadows, function(v)
    Base.LightShadows = v
    requestRescan()
end)

addSection(Shadows, "Lighting style")

addAction(Shadows, "TRY FUTURE LIGHTING", "Tenta trocar pra Future (melhor sombra).", function()
    local ok = tryFuture()
    notify(ok and "Future solicitado (depende do jogo)" or "Future indisponivel aqui",
        ok and CONFIG.Success or CONFIG.Danger)
end)

addAction(Shadows, "REALISTIC LIGHTING", "Estilo Realistic.", function()
    local ok = safeSet(Lighting, "LightingStyle", Enum.LightingStyle.Realistic)
    notify(ok and "Realistic aplicado" or "Indisponivel", ok and CONFIG.Success or CONFIG.Danger)
end, CONFIG.Accent2)

addAction(Shadows, "SOFT LIGHTING", "Estilo Soft (mais leve).", function()
    local ok = safeSet(Lighting, "LightingStyle", Enum.LightingStyle.Soft)
    notify(ok and "Soft aplicado" or "Indisponivel", ok and CONFIG.Success or CONFIG.Danger)
end, CONFIG.Accent2)

addSection(Shadows, "Ambiente")

addSlider(Shadows, "Diffuse", "Environment Diffuse", 0, 1, Defaults.Diffuse, 0.01, function(v)
    safeSet(Lighting, "EnvironmentDiffuseScale", v)
end)

addSlider(Shadows, "Specular", "Environment Specular", 0, 1, Defaults.Specular, 0.01, function(v)
    safeSet(Lighting, "EnvironmentSpecularScale", v)
end)

--==================================================
-- MATERIALS PAGE
--==================================================

addSection(Materials, "PBR nativo")

addToggle(Materials, "PBR2022", "Materiais PBR 2022 (nativo)", OriginalUse2022 == true, function(v)
    local ok = setPBRMaterials(v)
    notify(ok and "Materiais atualizados" or "Nao foi possivel alterar neste jogo",
        ok and CONFIG.Success or CONFIG.Danger)
end)

addSection(Materials, "Reflexo por material")

addSlider(Materials, "Reflect", "Reflection Strength", 0, 3, Base.Reflect, 0.05, function(v)
    Base.Reflect = v
    requestRescan()
end)

addSlider(Materials, "Wetness", "Wetness (chao molhado)", 0, 1, Base.Wetness, 0.05, function(v)
    Base.Wetness = v
    requestRescan()
end)

addInfo(Materials, "Cada material recebe um reflexo proprio (metal alto, vidro medio, concreto baixo). Asfalto, concreto e pedra ganham brilho extra com Wetness. Partes com SurfaceAppearance sao ignoradas.", 76)

--==================================================
-- POST FX PAGE
--==================================================

addSection(PostFX, "Bloom engine")

addToggle(PostFX, "BloomEnabled", "Enable Bloom", Defaults.BloomEnabled, function(v)
    User.Bloom = v
    if v then pushLook() end
end)
addSlider(PostFX, "BloomIntensity", "Bloom Intensity", 0, 3, Defaults.BloomIntensity, 0.05, function(v) Bloom.Intensity = v end)
addSlider(PostFX, "BloomSize", "Bloom Radius", 0, 56, Defaults.BloomSize, 1, function(v) Bloom.Size = v end)
addSlider(PostFX, "BloomThreshold", "Bloom Threshold", 0, 2, Defaults.BloomThreshold, 0.05, function(v) Bloom.Threshold = v end)

addSection(PostFX, "Color correction")

addToggle(PostFX, "ColorEnabled", "Enable Color Correction", Defaults.ColorEnabled, function(v)
    User.Color = v
    if v then pushLook() end
end)
addSlider(PostFX, "Saturation", "Saturation", -1, 1, Defaults.Saturation, 0.01, function(v) ColorFX.Saturation = v end)
addSlider(PostFX, "Contrast", "Contrast", -1, 1, Defaults.Contrast, 0.01, function(v) ColorFX.Contrast = v end)
addSlider(PostFX, "ColorBrightness", "Color Brightness", -1, 1, Defaults.ColorBrightness, 0.01, function(v) ColorFX.Brightness = v end)

addSection(PostFX, "Tint")

addSlider(PostFX, "TintR", "Tint Red", 0, 255, Defaults.TintR, 1, function(v) Tint.R = v end)
addSlider(PostFX, "TintG", "Tint Green", 0, 255, Defaults.TintG, 1, function(v) Tint.G = v end)
addSlider(PostFX, "TintB", "Tint Blue", 0, 255, Defaults.TintB, 1, function(v) Tint.B = v end)

addSection(PostFX, "Light scattering")

addToggle(PostFX, "RaysEnabled", "Enable Sun Rays", Defaults.RaysEnabled, function(v)
    User.Rays = v
    if v then pushLook() end
end)
addSlider(PostFX, "RayIntensity", "Sun Ray Intensity", 0, 1, Defaults.RayIntensity, 0.01, function(v) Base.RayIntensity = v end)
addSlider(PostFX, "RaySpread", "Sun Ray Spread", 0, 1, Defaults.RaySpread, 0.01, function(v) Rays.Spread = v end)

addSection(PostFX, "Depth of field")

addToggle(PostFX, "DOFEnabled", "Enable Depth of Field", Defaults.DOFEnabled, function(v)
    User.DOF = v
    if v then pushLook() end
end)
addSlider(PostFX, "DOFFocus", "Focus Distance (manual)", 1, 500, Defaults.DOFFocus, 1, function(v) DOF.FocusDistance = v end)
addSlider(PostFX, "DOFRadius", "Focus Radius", 1, 200, Defaults.DOFRadius, 1, function(v) DOF.InFocusRadius = v end)
addSlider(PostFX, "DOFNear", "Near Blur", 0, 1, Defaults.DOFNear, 0.01, function(v) DOF.NearIntensity = v end)
addSlider(PostFX, "DOFFar", "Far Blur", 0, 1, Defaults.DOFFar, 0.01, function(v) DOF.FarIntensity = v end)

addSection(PostFX, "Additional effects")

addToggle(PostFX, "BlurEnabled", "Enable Global Blur", Defaults.BlurEnabled, function(v)
    User.Blur = v
    if v then pushLook() end
end)
addSlider(PostFX, "BlurSize", "Blur Intensity", 0, 56, Defaults.BlurSize, 1, function(v) Blur.Size = v end)

--==================================================
-- ATMOSPHERE PAGE
--==================================================

addSection(AtmospherePage, "Atmospheric scattering")

addToggle(AtmospherePage, "AtmosEnabled", "Enable Atmosphere", Defaults.AtmosEnabled, function(v)
    AtmosphereSettings.Enabled = v
end)

addSlider(AtmospherePage, "Density", "Atmosphere Density", 0, 1, Defaults.Density, 0.01, function(v)
    AtmosphereSettings.Density = v
end)

addSlider(AtmospherePage, "Haze", "Atmospheric Haze", 0, 10, Defaults.Haze, 0.1, function(v)
    AtmosphereSettings.Haze = v
end)

addSlider(AtmospherePage, "Glare", "Atmospheric Glare", 0, 10, Defaults.Glare, 0.05, function(v)
    AtmosphereSettings.Glare = v
end)

addSlider(AtmospherePage, "Offset", "Atmosphere Offset", -1, 1, Defaults.Offset, 0.01, function(v)
    AtmosphereSettings.Offset = v
end)

--==================================================
-- WORLD PAGE
--==================================================

addSection(World, "Global lighting")

addSlider(World, "Brightness", "World Brightness", 0, 10,
    math.clamp(safeGet(Lighting, "Brightness", 2), 0, 10), 0.1, function(v)
        safeSet(Lighting, "Brightness", v)
    end)

addSlider(World, "Exposure", "Exposure Compensation", -3, 3, Defaults.Exposure, 0.05, function(v)
    Base.Exposure = v
end)

addSlider(World, "ClockTime", "Time of Day", 0, 24, math.clamp(Lighting.ClockTime, 0, 24), 0.1, function(v)
    Tuning.FrozenTime = v
    safeSet(Lighting, "ClockTime", v)
end)

addToggle(World, "FreezeTime", "Freeze Time of Day", false, function(v)
    Flags.FreezeTime = v
    Tuning.FrozenTime = Lighting.ClockTime
end)

addSection(World, "Agua")

addSlider(World, "WaterReflect", "Water Reflectance", 0, 1, safeGet(Terrain, "WaterReflectance", 0.2), 0.01, function(v) safeSet(Terrain, "WaterReflectance", v) end)
addSlider(World, "WaterTrans", "Water Transparency", 0, 1, safeGet(Terrain, "WaterTransparency", 0.3), 0.01, function(v) safeSet(Terrain, "WaterTransparency", v) end)
addSlider(World, "WaterWave", "Wave Size", 0, 1, safeGet(Terrain, "WaterWaveSize", 0.15), 0.01, function(v) safeSet(Terrain, "WaterWaveSize", v) end)
addSlider(World, "WaterSpeed", "Wave Speed", 0, 40, safeGet(Terrain, "WaterWaveSpeed", 10), 1, function(v) safeSet(Terrain, "WaterWaveSpeed", v) end)

addSection(World, "Ceu e nuvens")

addToggle(World, "Cloud3D", "Nuvens 3D (volumetricas, local)", false, function(v)
    CL.on = v
    CL.build()
end)

addSlider(World, "Cloud3DCount", "Quantidade de nuvens", 6, 80, CL.count, 1, function(v)
    CL.count = v

    if CL.on then
        CL.rebuildAt = os.clock() + 0.4
    end
end)

addSlider(World, "Cloud3DAlt", "Altura das nuvens", 120, 900, CL.alt, 10, function(v) CL.alt = v end)
addSlider(World, "Cloud3DSpeed", "Velocidade do vento", 0, 40, CL.speed, 1, function(v) CL.speed = v end)
addSlider(World, "Cloud3DOpacity", "Opacidade das nuvens", 0.1, 0.9, CL.opacity, 0.05, function(v) CL.opacity = v end)

addToggle(World, "CloudsOn", "Nuvens nativas (Terrain)", Base.CloudsOn, function(v) Base.CloudsOn = v end)
addSlider(World, "CloudCover", "Cloud Cover", 0, 1, Clouds.Cover, 0.01, function(v) Clouds.Cover = v end)
addSlider(World, "CloudDensity", "Cloud Density", 0, 1, Clouds.Density, 0.01, function(v) Clouds.Density = v end)
addSlider(World, "Stars", "Star Count", 0, 6000, Sky and Sky.StarCount or 3000, 100, function(v) safeSet(ensureSky(), "StarCount", v) end)
addSlider(World, "SunSize", "Sun Size", 0, 60, Sky and Sky.SunAngularSize or 21, 1, function(v) safeSet(ensureSky(), "SunAngularSize", v) end)
addSlider(World, "MoonSize", "Moon Size", 0, 60, Sky and Sky.MoonAngularSize or 11, 1, function(v) safeSet(ensureSky(), "MoonAngularSize", v) end)

addSection(World, "Tools")

local fullbrightBackup = nil

addToggle(World, "Fullbright", "Fullbright", false, function(v)
    Flags.Fullbright = v

    if v then
        fullbrightBackup = Lighting.Brightness
        Lighting.Brightness = 3
        Lighting.Ambient = Color3.fromRGB(190, 190, 190)
        Lighting.OutdoorAmbient = Color3.fromRGB(190, 190, 190)
    else
        if fullbrightBackup then
            Lighting.Brightness = fullbrightBackup
            fullbrightBackup = nil
        end

        lastW.Ambient = nil
        lastW.OutdoorAmbient = nil
        applyAmbient()
    end
end)

local fogBackup = nil

addToggle(World, "NoFog", "Remove Fog", false, function(v)
    if v then
        fogBackup = { FogStart = Lighting.FogStart, FogEnd = Lighting.FogEnd }
        Lighting.FogEnd = 1000000
    elseif fogBackup then
        Lighting.FogStart = fogBackup.FogStart
        Lighting.FogEnd = fogBackup.FogEnd
        fogBackup = nil
    end
end)

local originalFOV = workspace.CurrentCamera.FieldOfView

addToggle(World, "FOVToggle", "Custom Field of View", false, function(v)
    Flags.FOV = v

    if v then
        originalFOV = workspace.CurrentCamera.FieldOfView
    else
        workspace.CurrentCamera.FieldOfView = originalFOV
    end
end)

addSlider(World, "FOV", "Field of View", 30, 120, 70, 1, function(v) Tuning.FOV = v end)

addSection(World, "Color profiles")

local function setMood(ambient, outdoor, tint, decay)
    AmbientBase.Ambient = ambient
    AmbientBase.Outdoor = outdoor
    AtmosBase.Color = tint
    AtmosBase.Decay = decay
    applyAmbient()
end

addAction(World, "K.COOL ATMOSPHERE", "Luz azul / fria.", function()
    setMood(Color3.fromRGB(65, 75, 110), Color3.fromRGB(130, 150, 190),
        Color3.fromRGB(190, 215, 255), Color3.fromRGB(90, 110, 160))
    notify("Mood: cool", CONFIG.Accent2)
end, CONFIG.Accent2)

addAction(World, "K.WARM ATMOSPHERE", "Por do sol dourado.", function()
    setMood(Color3.fromRGB(110, 75, 55), Color3.fromRGB(175, 135, 95),
        Color3.fromRGB(255, 210, 160), Color3.fromRGB(160, 95, 70))
    notify("Mood: warm", CONFIG.Warning)
end, CONFIG.Warning)

addAction(World, "NEUTRAL ATMOSPHERE", "Cores naturais.", function()
    setMood(Color3.fromRGB(90, 90, 95), Color3.fromRGB(150, 150, 155),
        Color3.fromRGB(235, 240, 255), Color3.fromRGB(130, 140, 155))
    notify("Mood: neutral", CONFIG.Success)
end, CONFIG.Success)

addAction(World, "ORIGINAL ATMOSPHERE", "Volta a luz e cor do jogo.", function()
    setMood(OrigAmbient, OrigOutdoor, AtmosOrig.Color, AtmosOrig.Decay)
    notify("Mood: original", CONFIG.Secondary)
end, CONFIG.Secondary)

--==================================================
-- CHAOS PAGE
--==================================================

addSection(Chaos, "Cores malucas")

addToggle(Chaos, "Rainbow", "Rainbow Tint (liga Color Correction)", false, function(v)
    Flags.Rainbow = v

    if v then
        setControl("ColorEnabled", true)
    end
end)
addSlider(Chaos, "RainbowSpeed", "Rainbow Speed", 0.01, 1, Tuning.RainbowSpeed, 0.01, function(v) Tuning.RainbowSpeed = v end)

addToggle(Chaos, "Disco", "Disco Ambient (luz muda de cor)", false, function(v)
    Flags.Disco = v

    if not v then
        lastW.Ambient = nil
        lastW.OutdoorAmbient = nil
        applyAmbient()
    end
end)

addSlider(Chaos, "DiscoSpeed", "Disco Speed", 0.01, 1, Tuning.DiscoSpeed, 0.01, function(v) Tuning.DiscoSpeed = v end)

addSection(Chaos, "Pulso & tremor")

addToggle(Chaos, "Pulse", "Bloom Pulse (liga Bloom)", false, function(v)
    Flags.Pulse = v

    if v then
        setControl("BloomEnabled", true)
    else
        Bloom.Intensity = controls.BloomIntensity.get()
    end
end)

addSlider(Chaos, "PulseSpeed", "Pulse Speed", 0.5, 12, Tuning.PulseSpeed, 0.1, function(v) Tuning.PulseSpeed = v end)
addSlider(Chaos, "PulseAmp", "Pulse Strength", 0.05, 2, Tuning.PulseAmp, 0.05, function(v) Tuning.PulseAmp = v end)
addToggle(Chaos, "Shake", "Camera Shake (terremoto)", false, function(v) Flags.Shake = v end)
addSlider(Chaos, "ShakeAmount", "Shake Strength", 0.05, 3, Tuning.ShakeAmount, 0.05, function(v) Tuning.ShakeAmount = v end)

addSection(Chaos, "Aleatorio")

addAction(Chaos, "SURPREENDA-ME", "Escolhe um preset aleatorio.", function()
    applyPreset(PresetOrder[math.random(1, #PresetOrder)])
end, CONFIG.Danger)

addAction(Chaos, "CAOS TOTAL", "Randomiza varios sliders de uma vez.", function()
    setControl("BloomEnabled", true)
    setControl("ColorEnabled", true)
    setControl("RaysEnabled", true)
    setControl("AtmosEnabled", true)
    setControl("BloomIntensity", math.random() * 1)
    setControl("BloomSize", math.random(8, 40))
    setControl("Saturation", math.random() * 1.4 - 0.4)
    setControl("Contrast", math.random() * 0.6 - 0.1)
    setControl("TintR", math.random(120, 255))
    setControl("TintG", math.random(120, 255))
    setControl("TintB", math.random(120, 255))
    setControl("Haze", math.random() * 4)
    setControl("Density", math.random() * 0.4)
    setControl("RayIntensity", math.random() * 0.3)
    setControl("Wetness", math.random())
    setStatus("ATIVO: CAOS TOTAL")
    notify("CAOS TOTAL ativado", CONFIG.Danger)
end, CONFIG.Danger)

noSave("Rainbow", "RainbowSpeed", "Disco", "DiscoSpeed", "Pulse", "PulseSpeed", "PulseAmp",
    "Shake", "ShakeAmount", "FreezeTime", "Fullbright", "NoFog", "FOVToggle", "FOV", "ClockTime")

noReset("ClockTime")

--==================================================
-- OVERVIEW: PRESETS
--==================================================

addSection(Home, "Modo otimizador")

addAction(Home, "MODO OTIMIZADOR", "Tema verde + ferramentas de FPS.", function()
    K.setMode("opt")
end, CONFIG.Success)

addSection(Home, "Visual presets")

for _, name in ipairs(PresetOrder) do
    addAction(Home, (string.gsub(name, "_", " ")), Presets[name].desc, function()
        applyPreset(name)
    end)
end

--==================================================
-- CONFIG SYSTEM
--==================================================

local function collectConfig()
    local data = {}

    for key, control in pairs(controls) do
        if not control.nosave then
            data[key] = control.get()
        end
    end

    return data
end

local function applyConfig(data)
    for key, value in pairs(data) do
        local control = controls[key]

        if control and type(value) == type(control.get()) then
            control.set(value)
        end
    end
end

local restoreOriginal, unload, resetAll

addSection(ConfigPage, "Perfil")

addAction(ConfigPage, "SAVE CONFIG", hasFS and ("Salva em " .. CONFIG.ConfigFile) or "Executor sem writefile.", function()
    if not hasFS then
        notify("writefile indisponivel", CONFIG.Danger)
        return
    end

    local ok = pcall(function()
        writefile(CONFIG.ConfigFile, HttpService:JSONEncode(collectConfig()))
    end)

    notify(ok and "Config salva!" or "Erro ao salvar", ok and CONFIG.Success or CONFIG.Danger)
end, CONFIG.Success)

addAction(ConfigPage, "LOAD CONFIG", "Carrega o ultimo perfil salvo.", function()
    if not hasFS or not isfile(CONFIG.ConfigFile) then
        notify("Nenhuma config salva", CONFIG.Danger)
        return
    end

    local ok = pcall(function()
        applyConfig(HttpService:JSONDecode(readfile(CONFIG.ConfigFile)))
    end)

    notify(ok and "Config carregada!" or "Erro ao carregar", ok and CONFIG.Success or CONFIG.Danger)
end, CONFIG.Accent2)

addAction(ConfigPage, "COPY CONFIG (JSON)", "Copia o perfil atual pro clipboard.", function()
    if typeof(setclipboard) ~= "function" then
        notify("setclipboard indisponivel", CONFIG.Danger)
        return
    end

    setclipboard(HttpService:JSONEncode(collectConfig()))
    notify("JSON copiado!", CONFIG.Success)
end, CONFIG.Accent2)

addSection(ConfigPage, "Performance")

if typeof(setfpscap) == "function" then
    addSlider(ConfigPage, "FPSCap", "FPS Cap (0 = sem limite)", 0, 360, 0, 5, function(v)
        pcall(setfpscap, v)
    end)
else
    addInfo(ConfigPage, "FPS cap indisponivel neste executor.")
end

addSection(ConfigPage, "Sistema")

addAction(ConfigPage, "RESET (TUDO DESLIGADO)", "Religa o motor e desliga todos os efeitos.", function()
    resetAll()
end, CONFIG.Warning)

addAction(ConfigPage, "RESTORE ORIGINAL GRAPHICS", "Pausa o motor e devolve os graficos do jogo.", function()
    restoreOriginal()
end, CONFIG.Danger)

addAction(ConfigPage, "UNLOAD JGO", "Restaura o jogo e remove o script.", function()
    unload()
end, CONFIG.Danger)

addInfo(ConfigPage, "Atalho: RightShift abre/fecha a gaveta.")

--==================================================
-- OTIMIZADOR: PAGINAS
--==================================================

addHeader(pages.OptBoost, "Modo Otimizador", "Tudo local e reversivel: so afeta o seu client.")
addHeader(pages.OptRender, "Render", "Qualidade, sombras e pos-processamento")
addHeader(pages.OptWorld, "Mundo", "Materiais, texturas, particulas e luzes")
addHeader(pages.OptPlayers, "Jogadores", "Esconda outros jogadores so pra voce")

OPT.keys = {
    "OptQuality", "OptGlobalShadows", "OptNoShadowParts", "OptLightShadows", "OptPostFX", "OptCompat",
    "OptReverb", "OptFlat", "OptTextures", "OptParticles", "OptLights", "OptWater", "OptDecor", "OptSky",
    "OptHideAll", "OptHideAcc", "OptHideDist"
}

OPT.presets = {
    LEVE = {
        OptNoShadowParts = true, OptLightShadows = true, OptPostFX = true, OptParticles = true
    },
    MEDIO = {
        OptNoShadowParts = true, OptLightShadows = true, OptPostFX = true, OptParticles = true,
        OptGlobalShadows = true, OptFlat = true, OptWater = true, OptDecor = true, OptSky = true,
        OptReverb = true, OptQuality = 5
    },
    ULTRA = {
        OptNoShadowParts = true, OptLightShadows = true, OptPostFX = true, OptParticles = true,
        OptGlobalShadows = true, OptFlat = true, OptWater = true, OptDecor = true, OptSky = true,
        OptReverb = true, OptQuality = 1, OptTextures = true, OptLights = true, OptHideAcc = true,
        OptHideDist = 150, OptCompat = true
    },
    OFF = {}
}

function OPT.preset(name)
    local p = OPT.presets[name]

    if not p then
        return
    end

    for _, key in ipairs(OPT.keys) do
        local c = controls[key]

        if c then
            c.set(c.default)
        end
    end

    for key, value in pairs(p) do
        setControl(key, value)
    end

    if name == "OFF" then
        notify("Tudo restaurado", CONFIG.Success)
    else
        notify("Perfil " .. name .. " aplicado", CONFIG.Success)
    end
end

-- BOOST
addSection(pages.OptBoost, "Status")

OPT.info = addInfo(pages.OptBoost, "Toque em ANALISAR MAPA pra ver o que pesa neste jogo.", 74)
OPT.info.TextColor3 = CONFIG.Text

addSection(pages.OptBoost, "Perfis")

addAction(pages.OptBoost, "LEVE", "Sombras, particulas e pos-FX off.", function() OPT.preset("LEVE") end, CONFIG.Accent)
addAction(pages.OptBoost, "MEDIO", "Leve + materiais simples, agua e ceu leves.", function() OPT.preset("MEDIO") end, CONFIG.Accent)
addAction(pages.OptBoost, "ULTRA FPS", "Tudo no minimo: sem texturas, luzes e players longe.", function() OPT.preset("ULTRA") end, CONFIG.Warning)
addAction(pages.OptBoost, "RESTAURAR TUDO", "Desfaz todas as otimizacoes.", function() OPT.preset("OFF") end, CONFIG.Danger)

addSection(pages.OptBoost, "Ferramentas")

addAction(pages.OptBoost, "ANALISAR MAPA", "Conta partes, texturas, efeitos e luzes.", function()
    notify("Analisando o mapa...", CONFIG.Accent2)

    local ok, c = pcall(OPT.analyze)

    if ok then
        OPT.info.Text = string.format(
            "Partes: %d (meshes %d)   |   Luzes: %d\nTexturas/decals: %d   |   PBR: %d\nParticulas/efeitos: %d   |   Memoria Lua: %.1f MB",
            c.parts, c.mesh, c.lights, c.decals, c.pbr, c.fx, collectgarbage("count") / 1024
        )
    else
        OPT.info.Text = "Nao foi possivel analisar o mapa."
    en