local GeminiDevelopMapper = {}

local keySpecs = {}
local orderedKeys = {}
local localMaskKeySpecs = {}
local orderedLocalMaskKeys = {}
local coreRequiredKeys = {
    "Exposure2012",
    "Contrast2012",
    "Highlights2012",
    "Shadows2012",
    "Whites2012",
    "Blacks2012",
    "Temperature",
    "Tint",
    "Texture",
    "Clarity2012",
    "Dehaze",
    "Vibrance",
    "Saturation",
    "Sharpness",
    "SharpenRadius",
    "SharpenDetail",
    "SharpenEdgeMasking",
}
local hslRequiredKeys = {}
local calibrationRequiredKeys = {
    "RedHue",
    "RedSaturation",
    "GreenHue",
    "GreenSaturation",
    "BlueHue",
    "BlueSaturation",
}
local colorGradingRequiredKeys = {
    "SplitToningShadowHue",
    "SplitToningShadowSaturation",
    "SplitToningHighlightHue",
    "SplitToningHighlightSaturation",
    "ColorGradeMidtoneHue",
    "ColorGradeMidtoneSat",
    "ColorGradeGlobalHue",
    "ColorGradeGlobalSat",
}
local parametricRequiredKeys = {
    "ParametricHighlights",
    "ParametricLights",
    "ParametricDarks",
    "ParametricShadows",
    "ParametricHighlightSplit",
    "ParametricMidtoneSplit",
    "ParametricShadowSplit",
}
local detailNoiseRequiredKeys = {
    "LuminanceSmoothing",
    "LuminanceNoiseReductionDetail",
    "LuminanceNoiseReductionContrast",
    "ColorNoiseReduction",
    "ColorNoiseReductionDetail",
    "ColorNoiseReductionSmoothness",
}
local localMaskTargets = { "subject", "sky", "background" }
local localMaskMaxSlots = 3
local localMaskPlanMarker = "LOCAL_MASK_PLAN:"
local localMaskTargetLookup = {
    subject = true,
    sky = true,
    background = true,
}
local intensityScales = {
    conservative = 0.7,
    balanced = 1.0,
    aggressive = 1.2,
}
local refinementRiskKeys = {
    Temperature = true,
    Tint = true,
    Texture = true,
    Clarity2012 = true,
    Dehaze = true,
    Vibrance = true,
    Saturation = true,
    Sharpness = true,
    SharpenRadius = true,
    SharpenDetail = true,
    SharpenEdgeMasking = true,
    PostCropVignetteAmount = true,
    PostCropVignetteMidpoint = true,
    PostCropVignetteFeather = true,
    PostCropVignetteRoundness = true,
    PostCropVignetteStyle = true,
    PostCropVignetteHighlightContrast = true,
    SplitToningShadowHue = true,
    SplitToningShadowSaturation = true,
    SplitToningHighlightHue = true,
    SplitToningHighlightSaturation = true,
    ColorGradeMidtoneHue = true,
    ColorGradeMidtoneSat = true,
    ColorGradeGlobalHue = true,
    ColorGradeGlobalSat = true,
}

local function addSpec(key, minimum, maximum, deltaMinimum, deltaMaximum, precision, controllerOnly)
    local spec = {
        key = key,
        minimum = minimum,
        maximum = maximum,
        deltaMinimum = deltaMinimum,
        deltaMaximum = deltaMaximum,
        precision = precision or 2,
        controllerOnly = controllerOnly or false,
    }
    keySpecs[key] = spec
    orderedKeys[#orderedKeys + 1] = key
end

local function addLocalMaskSpec(key, minimum, maximum, precision)
    local spec = {
        key = key,
        minimum = minimum,
        maximum = maximum,
        precision = precision or 2,
    }
    localMaskKeySpecs[key] = spec
    orderedLocalMaskKeys[#orderedLocalMaskKeys + 1] = key
end

local function extendList(target, values)
    for _, value in ipairs(values or {}) do
        target[#target + 1] = value
    end
end

addSpec("Exposure2012", -5, 5, -2, 2, 2)
addSpec("Temperature", nil, nil, -2000, 2000, 0)
addSpec("Tint", nil, nil, -100, 100, 0)
addSpec("Contrast2012", -100, 100, -60, 60, 0)
addSpec("Highlights2012", -100, 100, -80, 80, 0)
addSpec("Shadows2012", -100, 100, -80, 80, 0)
addSpec("Whites2012", -100, 100, -70, 70, 0)
addSpec("Blacks2012", -100, 100, -70, 70, 0)
addSpec("Texture", nil, nil, -40, 40, 0, true)
addSpec("Clarity2012", -100, 100, -50, 50, 0)
addSpec("Dehaze", -100, 100, -40, 40, 0)
addSpec("Vibrance", -100, 100, -50, 50, 0)
addSpec("Saturation", -100, 100, -35, 35, 0)
addSpec("ParametricHighlights", -100, 100, -40, 40, 0)
addSpec("ParametricLights", -100, 100, -40, 40, 0)
addSpec("ParametricDarks", -100, 100, -40, 40, 0)
addSpec("ParametricShadows", -100, 100, -40, 40, 0)
addSpec("ParametricHighlightSplit", 0, 100, -20, 20, 0)
addSpec("ParametricMidtoneSplit", 0, 100, -20, 20, 0)
addSpec("ParametricShadowSplit", 0, 100, -20, 20, 0)

local colors = {
    "Red",
    "Orange",
    "Yellow",
    "Green",
    "Aqua",
    "Blue",
    "Purple",
    "Magenta",
}

for _, color in ipairs(colors) do
    local hueKey = "HueAdjustment" .. color
    local saturationKey = "SaturationAdjustment" .. color
    local luminanceKey = "LuminanceAdjustment" .. color
    addSpec(hueKey, -100, 100, -40, 40, 0)
    addSpec(saturationKey, -100, 100, -45, 45, 0)
    addSpec(luminanceKey, -100, 100, -45, 45, 0)
    hslRequiredKeys[#hslRequiredKeys + 1] = hueKey
    hslRequiredKeys[#hslRequiredKeys + 1] = saturationKey
    hslRequiredKeys[#hslRequiredKeys + 1] = luminanceKey
end

addSpec("Sharpness", 0, 150, -60, 80, 0)
addSpec("SharpenRadius", 0.5, 3.0, -0.8, 0.8, 2)
addSpec("SharpenDetail", 0, 100, -40, 40, 0)
addSpec("SharpenEdgeMasking", 0, 100, -40, 40, 0)
addSpec("LuminanceSmoothing", 0, 100, -40, 40, 0)
addSpec("LuminanceNoiseReductionDetail", 0, 100, -40, 40, 0)
addSpec("LuminanceNoiseReductionContrast", 0, 100, -40, 40, 0)
addSpec("ColorNoiseReduction", 0, 100, -40, 40, 0)
addSpec("ColorNoiseReductionDetail", 0, 100, -40, 40, 0)
addSpec("ColorNoiseReductionSmoothness", 0, 100, -40, 40, 0)

addSpec("PostCropVignetteAmount", -100, 100, -40, 40, 0)
addSpec("PostCropVignetteMidpoint", 0, 100, -25, 25, 0)
addSpec("PostCropVignetteFeather", 0, 100, -30, 30, 0)
addSpec("PostCropVignetteRoundness", -100, 100, -25, 25, 0)
addSpec("PostCropVignetteStyle", 1, 3, -2, 2, 0)
addSpec("PostCropVignetteHighlightContrast", 0, 100, -25, 25, 0)
addSpec("GrainAmount", 0, 100, -30, 30, 0)
addSpec("GrainSize", 0, 100, -25, 25, 0)
addSpec("GrainFrequency", 0, 100, -25, 25, 0)
addSpec("SplitToningShadowHue", 0, 360, -60, 60, 0)
addSpec("SplitToningShadowSaturation", 0, 100, -30, 30, 0)
addSpec("SplitToningHighlightHue", 0, 360, -60, 60, 0)
addSpec("SplitToningHighlightSaturation", 0, 100, -30, 30, 0)
addSpec("SplitToningBalance", -100, 100, -30, 30, 0)
addSpec("ShadowTint", -100, 100, -40, 40, 0)
addSpec("RedHue", -100, 100, -40, 40, 0)
addSpec("RedSaturation", -100, 100, -40, 40, 0)
addSpec("GreenHue", -100, 100, -40, 40, 0)
addSpec("GreenSaturation", -100, 100, -40, 40, 0)
addSpec("BlueHue", -100, 100, -40, 40, 0)
addSpec("BlueSaturation", -100, 100, -40, 40, 0)
addSpec("ColorGradeShadowLum", nil, nil, -30, 30, 0, true)
addSpec("ColorGradeHighlightLum", nil, nil, -30, 30, 0, true)
addSpec("ColorGradeMidtoneHue", nil, nil, -60, 60, 0, true)
addSpec("ColorGradeMidtoneSat", nil, nil, -30, 30, 0, true)
addSpec("ColorGradeMidtoneLum", nil, nil, -30, 30, 0, true)
addSpec("ColorGradeGlobalHue", nil, nil, -60, 60, 0, true)
addSpec("ColorGradeGlobalSat", nil, nil, -30, 30, 0, true)
addSpec("ColorGradeGlobalLum", nil, nil, -30, 30, 0, true)
addSpec("ColorGradeBlending", nil, nil, -30, 30, 0, true)
addSpec("CurveRefineSaturation", nil, nil, -30, 30, 0, true)
addSpec("LensProfileDistortionScale", nil, nil, -30, 30, 0, true)
addSpec("LensProfileVignettingScale", nil, nil, -30, 30, 0, true)
addSpec("LensManualDistortionAmount", nil, nil, -30, 30, 0, true)
addSpec("DefringePurpleAmount", nil, nil, -10, 10, 0, true)
addSpec("DefringePurpleHueLo", nil, nil, -10, 10, 0, true)
addSpec("DefringePurpleHueHi", nil, nil, -10, 10, 0, true)
addSpec("DefringeGreenAmount", nil, nil, -10, 10, 0, true)
addSpec("DefringeGreenHueLo", nil, nil, -10, 10, 0, true)
addSpec("DefringeGreenHueHi", nil, nil, -10, 10, 0, true)
addSpec("VignetteAmount", nil, nil, -30, 30, 0, true)
addSpec("VignetteMidpoint", nil, nil, -20, 20, 0, true)
addSpec("PerspectiveVertical", nil, nil, -30, 30, 0, true)
addSpec("PerspectiveHorizontal", nil, nil, -30, 30, 0, true)
addSpec("PerspectiveRotate", nil, nil, -10, 10, 2, true)
addSpec("PerspectiveScale", nil, nil, -20, 20, 0, true)
addSpec("PerspectiveAspect", nil, nil, -20, 20, 0, true)
addSpec("PerspectiveX", nil, nil, -20, 20, 0, true)
addSpec("PerspectiveY", nil, nil, -20, 20, 0, true)

addLocalMaskSpec("local_Exposure", -1.5, 1.5, 2)
addLocalMaskSpec("local_Highlights", -60, 60, 0)
addLocalMaskSpec("local_Shadows", -60, 60, 0)
addLocalMaskSpec("local_Contrast", -40, 40, 0)
addLocalMaskSpec("local_Clarity", -35, 35, 0)
addLocalMaskSpec("local_Texture", -35, 35, 0)
addLocalMaskSpec("local_Dehaze", -35, 35, 0)
addLocalMaskSpec("local_Saturation", -35, 35, 0)
addLocalMaskSpec("local_Temperature", -30, 30, 0)
addLocalMaskSpec("local_Tint", -30, 30, 0)

local function clamp(value, minimum, maximum)
    if value < minimum then
        return minimum
    elseif value > maximum then
        return maximum
    end
    return value
end

local function round(value, precision)
    local factor = 10 ^ (precision or 0)
    return math.floor((value * factor) + 0.5) / factor
end

local function getIntensityScale(options)
    local preset = options and options.intensityPreset or "balanced"
    return intensityScales[preset] or intensityScales.balanced
end

local function getRefinementScale(options, key)
    local roundIndex = tonumber(options and options.roundIndex) or 1
    if roundIndex <= 1 then
        return 1.0
    end

    if roundIndex == 2 then
        return refinementRiskKeys[key] and 0.45 or 0.6
    end

    return refinementRiskKeys[key] and 0.25 or 0.45
end

local function applyRefinementDeadband(value, spec, options)
    local roundIndex = tonumber(options and options.roundIndex) or 1
    if roundIndex <= 1 then
        return value
    end

    local threshold
    if (spec.precision or 0) >= 2 then
        threshold = 0.05
    else
        threshold = 2
    end

    if math.abs(value) < threshold then
        return 0
    end

    return value
end

function GeminiDevelopMapper.getKeySpecs()
    return keySpecs
end

function GeminiDevelopMapper.extractCurrentSettings(settings)
    local current = {}
    settings = settings or {}

    for key, value in pairs(settings) do
        local valueType = type(value)
        if valueType == "number" or valueType == "string" or valueType == "boolean" then
            current[key] = value
        end
    end

    return current
end

function GeminiDevelopMapper.buildNormalizedFromFinalSettings(originalSettings, finalSettings, templateNormalized)
    originalSettings = originalSettings or {}
    finalSettings = finalSettings or {}
    templateNormalized = templateNormalized or {}

    local normalizedDelta = {}
    local appliedSettings = {}
    local controllerDeltas = {}
    local controllerTargets = {}

    for _, key in ipairs(orderedKeys) do
        local spec = keySpecs[key]
        local finalValue = tonumber(finalSettings[key])
        local originalValue = tonumber(originalSettings[key])

        if spec and finalValue ~= nil then
            local baseValue = originalValue or 0
            local deltaValue = round(finalValue - baseValue, spec.precision)
            if deltaValue ~= 0 then
                normalizedDelta[key] = deltaValue
                if spec.controllerOnly then
                    controllerDeltas[key] = deltaValue
                    controllerTargets[key] = round(finalValue, spec.precision)
                else
                    appliedSettings[key] = round(finalValue, spec.precision)
                end
            end
        end
    end

    return {
        schema_version = 1,
        summary = templateNormalized.summary or "",
        delta_settings = normalizedDelta,
        applied_settings = appliedSettings,
        controller_deltas = controllerDeltas,
        controller_targets = controllerTargets,
        local_masks = templateNormalized.local_masks or {},
        warnings = templateNormalized.warnings or {},
        style_notes = templateNormalized.style_notes or "",
        unsupported_keys = templateNormalized.unsupported_keys or {},
    }
end

function GeminiDevelopMapper.buildSchema(options)
    options = options or {}
    local requiredDeltaKeys = {}
    extendList(requiredDeltaKeys, coreRequiredKeys)
    extendList(requiredDeltaKeys, hslRequiredKeys)
    extendList(requiredDeltaKeys, calibrationRequiredKeys)
    extendList(requiredDeltaKeys, colorGradingRequiredKeys)
    extendList(requiredDeltaKeys, parametricRequiredKeys)
    extendList(requiredDeltaKeys, detailNoiseRequiredKeys)

    local deltaProperties = {}
    for _, key in ipairs(orderedKeys) do
        local spec = keySpecs[key]
        deltaProperties[key] = {
            type = "number",
            minimum = spec.deltaMinimum,
            maximum = spec.deltaMaximum,
        }
    end

    local properties = {
        schema_version = {
            type = "integer",
            enum = { 1 },
        },
        summary = {
            type = "string",
        },
        delta_settings = {
            type = "object",
            additionalProperties = false,
            required = requiredDeltaKeys,
            minProperties = #requiredDeltaKeys,
            properties = deltaProperties,
        },
        warnings = {
            type = "array",
            items = {
                type = "string",
            },
        },
        style_notes = {
            type = "string",
        },
    }

    return {
        type = "object",
        additionalProperties = false,
        required = {
            "schema_version",
            "summary",
            "delta_settings",
            "warnings",
        },
        properties = properties,
    }
end

function GeminiDevelopMapper.buildAllowedKeyHelp()
    local lines = {}
    for _, key in ipairs(orderedKeys) do
        local spec = keySpecs[key]
        local finalRange
        if spec.minimum == nil or spec.maximum == nil then
            finalRange = "runtime-clamped by Lightroom"
        else
            finalRange = string.format("%s to %s", tostring(spec.minimum), tostring(spec.maximum))
        end
        lines[#lines + 1] = string.format(
            "- %s: delta %s to %s, final %s",
            key,
            tostring(spec.deltaMinimum),
            tostring(spec.deltaMaximum),
            finalRange
        )
    end
    return table.concat(lines, "\n")
end

function GeminiDevelopMapper.buildLocalMaskKeyHelp()
    local lines = {
        "- 不新增任何 schema 字段；局部蒙版计划写进 style_notes 字符串里。",
        "- style_notes 里如果需要局部蒙版，先单独写一行 LOCAL_MASK_PLAN:。",
        "- LOCAL_MASK_PLAN: 之后最多写 3 行，每行一个蒙版。",
        "- 每行格式固定为：target|summary|key=value; key=value",
        "- target 只允许 subject、sky、background。",
        "- summary 可为空，但两个竖线位置要保留，例如：subject||local_Exposure=0.25; local_Clarity=10",
        "- 只能使用下面这些局部参数键；未使用的键不要写。",
    }

    for _, key in ipairs(orderedLocalMaskKeys) do
        local spec = localMaskKeySpecs[key]
        lines[#lines + 1] = string.format(
            "- %s: %s to %s",
            key,
            tostring(spec.minimum),
            tostring(spec.maximum)
        )
    end

    return table.concat(lines, "\n")
end

local function normalizeWarnings(warnings)
    local normalized = {}
    if type(warnings) ~= "table" then
        return normalized
    end

    for _, value in ipairs(warnings) do
        if type(value) == "string" and value ~= "" then
            normalized[#normalized + 1] = value
        end
    end
    return normalized
end

local function applyParsedLocalMaskAdjustment(adjustments, key, rawValue, intensityScale)
    local spec = localMaskKeySpecs[key]
    local numericValue = tonumber(rawValue)
    if not spec or numericValue == nil then
        return
    end

    local scaledValue = round(
        clamp(numericValue * intensityScale, spec.minimum, spec.maximum),
        spec.precision
    )
    if scaledValue ~= 0 then
        adjustments[key] = scaledValue
    end
end

local function parseLocalMaskAdjustmentPlan(planText, intensityScale)
    local adjustments = {}
    if type(planText) ~= "string" or planText == "" then
        return adjustments
    end

    local found = false
    for key, rawValue in planText:gmatch("([%a_][%w_]*)%s*=%s*([-+]?%d*%.?%d+)") do
        applyParsedLocalMaskAdjustment(adjustments, key, rawValue, intensityScale)
        found = true
    end

    if not found then
        for key, rawValue in planText:gmatch("\"([^\"]+)\"%s*:%s*([-+]?%d*%.?%d+)") do
            applyParsedLocalMaskAdjustment(adjustments, key, rawValue, intensityScale)
            found = true
        end
    end

    if not found then
        for key, rawValue in planText:gmatch("'([^']+)'%s*:%s*([-+]?%d*%.?%d+)") do
            applyParsedLocalMaskAdjustment(adjustments, key, rawValue, intensityScale)
        end
    end

    return adjustments
end

local function trim(value)
    value = tostring(value or "")
    value = value:gsub("^%s+", "")
    value = value:gsub("%s+$", "")
    return value
end

local function parseLocalMaskPlanLines(planLines, intensityScale)
    local normalizedMasks = {}
    if type(planLines) ~= "table" then
        return normalizedMasks
    end

    for _, line in ipairs(planLines) do
        local target, summary, adjustmentPlan = line:match("^%s*([^|]+)%s*|%s*([^|]*)%s*|%s*(.+)%s*$")
        target = trim(target)
        summary = trim(summary)
        adjustmentPlan = trim(adjustmentPlan)

        if localMaskTargetLookup[target] then
            local adjustments = parseLocalMaskAdjustmentPlan(adjustmentPlan, intensityScale)
            if next(adjustments) then
                normalizedMasks[#normalizedMasks + 1] = {
                    target = target,
                    summary = summary,
                    adjustments = adjustments,
                }
            end
        end

        if #normalizedMasks >= localMaskMaxSlots then
            break
        end
    end

    return normalizedMasks
end

local function extractStyleNotesAndLocalMasks(styleNotesValue, intensityScale)
    if type(styleNotesValue) ~= "string" or styleNotesValue == "" then
        return "", {}
    end

    local styleLines = {}
    local planLines = {}
    local collectingPlan = false

    for line in styleNotesValue:gmatch("[^\r\n]+") do
        local trimmedLine = trim(line)
        if trimmedLine == localMaskPlanMarker then
            collectingPlan = true
        elseif collectingPlan then
            if trimmedLine ~= "" then
                planLines[#planLines + 1] = trimmedLine
            end
        else
            styleLines[#styleLines + 1] = line
        end
    end

    return trim(table.concat(styleLines, "\n")), parseLocalMaskPlanLines(planLines, intensityScale)
end

function GeminiDevelopMapper.normalizeResponse(decodedResponse, currentSettings, options)
    if type(decodedResponse) ~= "table" then
        error("Model output is not a JSON object")
    end

    local deltaSettings = decodedResponse.delta_settings
    if type(deltaSettings) ~= "table" then
        deltaSettings = {}
    end

    local normalizedDelta = {}
    local appliedSettings = {}
    local controllerDeltas = {}
    local controllerTargets = {}
    local unsupportedKeys = {}
    local intensityScale = getIntensityScale(options)
    local styleNotes, localMasks = extractStyleNotesAndLocalMasks(decodedResponse.style_notes, intensityScale)

    currentSettings = currentSettings or {}

    for key, rawValue in pairs(deltaSettings) do
        local spec = keySpecs[key]
        if spec then
            local numericValue = tonumber(rawValue)
            if numericValue ~= nil then
                local deltaValue = round(
                    clamp(
                        numericValue * intensityScale * getRefinementScale(options, key),
                        spec.deltaMinimum,
                        spec.deltaMaximum
                    ),
                    spec.precision
                )
                deltaValue = applyRefinementDeadband(deltaValue, spec, options)
                normalizedDelta[key] = deltaValue
                if spec.controllerOnly then
                    controllerDeltas[key] = deltaValue
                    local currentValue = tonumber(currentSettings[key])
                    if currentValue ~= nil then
                        local finalValue = currentValue + deltaValue
                        if spec.minimum ~= nil and spec.maximum ~= nil then
                            finalValue = clamp(finalValue, spec.minimum, spec.maximum)
                        end
                        controllerTargets[key] = round(finalValue, spec.precision)
                    end
                else
                    local currentValue = tonumber(currentSettings[key]) or 0
                    local finalValue = currentValue + deltaValue
                    if spec.minimum ~= nil and spec.maximum ~= nil then
                        finalValue = clamp(finalValue, spec.minimum, spec.maximum)
                    end
                    finalValue = round(finalValue, spec.precision)
                    appliedSettings[key] = finalValue
                end
            end
        else
            unsupportedKeys[#unsupportedKeys + 1] = key
        end
    end

    table.sort(unsupportedKeys)

    return {
        schema_version = 1,
        summary = type(decodedResponse.summary) == "string" and decodedResponse.summary or "",
        delta_settings = normalizedDelta,
        applied_settings = appliedSettings,
        controller_deltas = controllerDeltas,
        controller_targets = controllerTargets,
        local_masks = localMasks,
        warnings = normalizeWarnings(decodedResponse.warnings),
        style_notes = styleNotes,
        unsupported_keys = unsupportedKeys,
    }
end

return GeminiDevelopMapper
