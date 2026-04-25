local Json = require "GeminiJson"
local GeminiDevelopMapper = require "GeminiDevelopMapper"

local GeminiPrompt = {}

local stylePresetInstructions = {
    balanced = "通用均衡：自然、干净、兼顾层次与色彩，不刻意制造强风格。",
    portrait = "人像：优先肤色自然、面部层次、不过度锐化，不要把皮肤推向不真实的橙色或洋红。",
    landscape = "风光：优先空间层次、天空与地景分离、色彩通透，但保持可信的自然感。不要靠整体降低色温去做蓝天或冷调，优先使用 HSL、分级、去雾和局部调整。",
    architecture = "建筑：优先透视端正、线条干净、室内外色偏校正和局部明暗秩序。",
    film = "胶片：允许更明确的氛围、色彩偏移和颗粒，但仍需保留可执行的 Lightroom 数值逻辑。",
}

local intensityPresetInstructions = {
    conservative = "保守：优先小到中等幅度调整，避免一次性大改。",
    balanced = "均衡：允许明显改善，但避免夸张和边界值。",
    aggressive = "激进：允许更大胆的风格和层次变化，但仍然要可执行、不要失真。",
}

local function buildRoundInstructions(promptContext)
    promptContext = promptContext or {}
    local roundIndex = promptContext.roundIndex or 1
    local totalRounds = promptContext.totalRounds or 1

    local lines = {}
    if totalRounds > 1 then
        lines[#lines + 1] = string.format(
            "当前是第 %d / %d 轮优化，请在上一轮基础上继续压缩冗余、修正冲突、提高整体完成度。",
            roundIndex,
            totalRounds
        )
    end

    if roundIndex > 1 then
        lines[#lines + 1] = "这是后续精修轮次，不要把它当成重新做一版完整风格。"
        lines[#lines + 1] = "后续轮次以纠偏、减法、回退过度处理、解决残留问题为主。"
        lines[#lines + 1] = "如果上一轮已经基本成立，绝大多数 delta_settings 应返回 0，只保留少量真正还需要修正的键。"
        lines[#lines + 1] = "后续轮次禁止继续堆高 SplitToning、Color Grading、Temperature、Tint、Dehaze、Clarity、Texture、锐化、暗角等风格化强参数。"
        lines[#lines + 1] = "如果上一轮已经偏重、偏脏、偏硬、偏冷、偏艳，优先用小幅负向修正把它拉回自然，而不是继续加码。"
    end

    if (promptContext.rerunCount or 0) > 0 then
        lines[#lines + 1] = string.format(
            "这是用户要求的第 %d 次重跑，请避免与上一版几乎完全相同，优先改进不自然、过强、过弱或风格不准的问题。",
            promptContext.rerunCount
        )
    end

    if promptContext.previousNormalized then
        local previousPlan = {
            summary = promptContext.previousNormalized.summary,
            delta_settings = promptContext.previousNormalized.delta_settings,
            warnings = promptContext.previousNormalized.warnings,
            style_notes = promptContext.previousNormalized.style_notes,
        }
        lines[#lines + 1] = "上一版建议 JSON："
        lines[#lines + 1] = Json.encode(previousPlan)
    end

    return lines
end

function GeminiPrompt.build(photoInfo, currentSettings, options, promptContext)
    options = options or {}
    promptContext = promptContext or {}
    local refinementRound = (promptContext.roundIndex or 1) > 1
    local metadata = {
        file_name = photoInfo.fileName,
        path = photoInfo.path,
        uuid = photoInfo.uuid,
        width = photoInfo.width,
        height = photoInfo.height,
        iso = photoInfo.iso,
        shutter_speed = photoInfo.shutterSpeed,
        aperture = photoInfo.aperture,
        focal_length = photoInfo.focalLength,
        camera_model = photoInfo.cameraModel,
        lens = photoInfo.lens,
        pick_status = photoInfo.pickStatus,
        rating = photoInfo.rating,
    }

    local lines = {
        "你是一个专业的 Lightroom 修图指导助手。",
        "你会收到一张照片预览图，以及这张照片当前尽量完整的 Lightroom develop settings 标量快照。",
        "你的任务是输出一个严格合法的 JSON，只给出可执行的 Lightroom 数值调整建议。",
        "风格预设：",
        stylePresetInstructions[options.stylePreset or "balanced"] or stylePresetInstructions.balanced,
        "强度预设：",
        intensityPresetInstructions[options.intensityPreset or "balanced"] or intensityPresetInstructions.balanced,
    }

    for _, line in ipairs(buildRoundInstructions(promptContext)) do
        lines[#lines + 1] = line
    end

    lines[#lines + 1] = "要求："

    local requirementLines = {
        "1. 只能输出 JSON，不能输出 Markdown，不能输出解释性段落。",
        "2. 输出的是相对当前照片的增量调整，字段放在 delta_settings。",
        "3. 只能使用我给出的键名。",
        refinementRound
            and "4. 这是后续精修轮次，允许非常稀疏。若上一轮已接近完成，绝大多数 delta_settings 都应该返回 0。"
            or "4. 不要输出过于稀疏的结果。除非照片已经几乎完成，否则 delta_settings 应该给出一套完整修图方案，而不是只给 5 到 10 个参数。",
        "5. 核心基础键必须全部返回：Exposure2012、Contrast2012、Highlights2012、Shadows2012、Whites2012、Blacks2012、Temperature、Tint、Texture、Clarity2012、Dehaze、Vibrance、Saturation、Sharpness、SharpenRadius、SharpenDetail、SharpenEdgeMasking。",
        "6. HSL 24 个字段必须默认全部返回：8 种颜色各自的 HueAdjustment、SaturationAdjustment、LuminanceAdjustment。如果某个字段不需要调整，返回 0，不要省略。",
        "7. 校准 6 个字段必须默认全部返回：RedHue、RedSaturation、GreenHue、GreenSaturation、BlueHue、BlueSaturation。不需要就写 0，不要省略。",
        "8. 色彩分级 8 个字段必须默认全部返回：SplitToningShadowHue、SplitToningShadowSaturation、SplitToningHighlightHue、SplitToningHighlightSaturation、ColorGradeMidtoneHue、ColorGradeMidtoneSat、ColorGradeGlobalHue、ColorGradeGlobalSat。不需要就写 0，不要省略。",
        "9. 参数曲线 7 个字段必须默认全部返回：ParametricHighlights、ParametricLights、ParametricDarks、ParametricShadows、ParametricHighlightSplit、ParametricMidtoneSplit、ParametricShadowSplit。不需要就写 0，不要省略。",
        "10. 细节降噪 6 个字段必须默认全部返回：LuminanceSmoothing、LuminanceNoiseReductionDetail、LuminanceNoiseReductionContrast、ColorNoiseReduction、ColorNoiseReductionDetail、ColorNoiseReductionSmoothness。不需要就写 0，不要省略。",
        "11. 除了上面强制返回的字段，还应尽量补充镜头校正、手动变形、颗粒、暗角等数值；有明显天空、建筑、植物、皮肤、食物、霓虹、夜景时，优先增加相关颜色参数。",
        "12. 所有数值必须是明确数字，最多保留两位小数。",
        refinementRound
            and "13. 后续轮次以自然、稳妥、可执行的精修为原则，优先纠偏与回退过度处理，不要继续堆参数。"
            or "13. 调整以自然、稳妥、可执行为原则，但不能过于保守。要给出足够完整的参数集合，让用户能直接套用后得到明显改善。",
        "14. warnings 数组里写简短注意事项，没有就给空数组。",
        "15. schema_version 必须等于 1。",
        "16. Temperature 和 Tint 只用于纠正整张照片的全局白平衡。没有明确的全局偏黄、偏橙、偏绿、偏洋红问题时，Temperature 和 Tint 优先返回 0 或非常小的调整。",
        "17. 不要为了强调天空、水面、阴影或冷暖氛围而降低全局 Temperature。蓝青色氛围优先通过 HSL、色彩分级、Dehaze、局部蒙版实现，而不是把整张照片拉蓝。",
        "18. 如果当前画面没有明确偏暖失真，尤其是当前 Temperature 已经处于正常日光范围时，全局 Temperature 不要轻易给明显负值；宁可保持中性或略暖，也不要系统性偏蓝。",
        refinementRound
            and "19. 后续轮次不要追求更多非零字段；只修改仍然明显有问题的键，其他键应返回 0。"
            or "19. 普通照片的 delta_settings 总字段数应至少 68 个；颜色丰富、建筑明显、夜景、风光、商业片优先达到 70 到 90 个。",
        refinementRound
            and "20. 后续轮次里，HSL、校准、色彩分级、参数曲线、细节降噪如果没有明确残留问题，应大面积返回 0。"
            or "20. 不要把 HSL、校准、色彩分级、参数曲线、细节降噪大面积写成 0。只要画面里能看出对应问题或氛围，就给出小幅但明确的数值，例如 2、-3、5、-6。",
        "21. 如果画面里有天空或环境色，优先增加蓝色、青色、橙色、黄色相关 HSL、校准、色彩分级参数。",
        "22. 如果画面里有建筑、室内、广角、倾斜边线、边缘色边或镜头问题，优先增加 Perspective、Defringe、LensProfile、Vignette 相关参数。",
    }

    for _, line in ipairs(requirementLines) do
        lines[#lines + 1] = line
    end

    if options.enableLocalMasks then
        lines[#lines + 1] = "23. 可以额外输出 AI 局部蒙版，但不要新增任何 schema 字段，也不要输出 local_masks 数组。"
        lines[#lines + 1] = "24. 如果需要局部蒙版，把计划写进 style_notes 字符串里。"
        lines[#lines + 1] = "25. style_notes 里先单独写一行 LOCAL_MASK_PLAN:，然后最多写 3 行蒙版计划。"
        lines[#lines + 1] = "26. 每行格式固定为 target|summary|key=value; key=value。"
        lines[#lines + 1] = "27. target 只允许 subject、sky、background。只有画面里确实存在明确主体、天空或背景时才写对应行。"
        lines[#lines + 1] = "28. 每行里的 key=value 是新建蒙版上的局部参数绝对值，不是相对已有蒙版的增量。"
        lines[#lines + 1] = "29. 示例：LOCAL_MASK_PLAN: 然后下一行写 subject||local_Exposure=0.25; local_Clarity=10"
        lines[#lines + 1] = "30. 如果不需要局部蒙版，style_notes 不要包含 LOCAL_MASK_PLAN:。"
        lines[#lines + 1] = ""
        lines[#lines + 1] = "允许输出的局部蒙版键与范围："
        lines[#lines + 1] = GeminiDevelopMapper.buildLocalMaskKeyHelp()
    else
        lines[#lines + 1] = "23. 不要在 style_notes 里输出 LOCAL_MASK_PLAN:。"
    end

    lines[#lines + 1] = ""
    lines[#lines + 1] = "允许输出的全局键与范围："
    lines[#lines + 1] = GeminiDevelopMapper.buildAllowedKeyHelp()
    lines[#lines + 1] = ""
    lines[#lines + 1] = "照片基础信息 JSON："
    lines[#lines + 1] = Json.encode(metadata)
    lines[#lines + 1] = ""
    lines[#lines + 1] = "当前 develop settings 标量快照 JSON："
    lines[#lines + 1] = Json.encode(currentSettings or {})

    return table.concat(lines, "\n")
end

return GeminiPrompt
