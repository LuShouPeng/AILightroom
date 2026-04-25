local LrDialogs = import "LrDialogs"
local LrFunctionContext = import "LrFunctionContext"
local LrView = import "LrView"

local GeminiReviewDialog = {}

local function trim(value)
    value = tostring(value or "")
    value = value:gsub("^%s+", "")
    value = value:gsub("%s+$", "")
    return value
end

local function joinLines(lines)
    local filtered = {}
    for _, line in ipairs(lines or {}) do
        line = trim(line)
        if line ~= "" then
            filtered[#filtered + 1] = line
        end
    end
    return table.concat(filtered, "\n")
end

local function formatWarnings(warnings)
    warnings = warnings or {}
    if #warnings == 0 then
        return "无"
    end
    return table.concat(warnings, "\n")
end

local function formatGlobalAdjustments(normalized, limit)
    local items = {}
    for key, value in pairs(normalized.delta_settings or {}) do
        local numericValue = tonumber(value)
        if numericValue and numericValue ~= 0 then
            items[#items + 1] = {
                key = key,
                value = numericValue,
                magnitude = math.abs(numericValue),
            }
        end
    end

    table.sort(items, function(a, b)
        if a.magnitude == b.magnitude then
            return a.key < b.key
        end
        return a.magnitude > b.magnitude
    end)

    if #items == 0 then
        return "无明显全局调整"
    end

    local lines = {}
    for index = 1, math.min(limit or 18, #items) do
        local item = items[index]
        lines[#lines + 1] = string.format("%s = %s", item.key, tostring(item.value))
    end

    return table.concat(lines, "\n")
end

local function formatLocalMasks(normalized)
    local lines = {}
    local localMasks = normalized.local_masks or {}
    if #localMasks == 0 then
        return "无"
    end

    for _, mask in ipairs(localMasks) do
        local parts = {}
        for key, value in pairs(mask.adjustments or {}) do
            parts[#parts + 1] = string.format("%s=%s", key, tostring(value))
        end
        table.sort(parts)
        lines[#lines + 1] = string.format(
            "[%s] %s%s",
            tostring(mask.target),
            trim(mask.summary) ~= "" and (mask.summary .. " | ") or "",
            table.concat(parts, ", ")
        )
    end

    return table.concat(lines, "\n")
end

function GeminiReviewDialog.show(photo, photoInfo, normalized, attemptIndex, options)
    options = options or {}
    normalized = normalized or {}

    return LrFunctionContext.callWithContext("GeminiDevelopAssistant.reviewDialog", function(context)
        local f = LrView.osFactory()
        local styleNotes = type(normalized.style_notes) == "string" and normalized.style_notes or ""
        local summaryText = joinLines {
            normalized.summary,
            styleNotes ~= "" and ("风格备注： " .. styleNotes) or nil,
        }

        local contents = f:column {
            spacing = f:dialog_spacing(),
            fill = 1,

            f:row {
                spacing = f:control_spacing(),
                fill = 1,

                f:catalog_photo {
                    photo = photo,
                    width = 240,
                    height = 240,
                    frame_width = 1,
                },

                f:column {
                    spacing = f:control_spacing(),
                    fill = 1,

                    f:static_text {
                        title = string.format(
                            "%s%s",
                            tostring(photoInfo.fileName or "Photo"),
                            attemptIndex > 1 and string.format("  (重跑 %d)", attemptIndex - 1) or ""
                        ),
                        width_in_chars = 58,
                    },

                    f:static_text {
                        title = string.format(
                            "风格：%s    强度：%s    优化轮次：%s",
                            tostring(options.stylePreset or "balanced"),
                            tostring(options.intensityPreset or "balanced"),
                            tostring(options.optimizationRounds or 1)
                        ),
                        width_in_chars = 58,
                    },

                    f:separator {
                        fill_horizontal = 1,
                    },

                    f:static_text {
                        title = "摘要",
                    },
                    f:static_text {
                        title = summaryText ~= "" and summaryText or "无",
                        width_in_chars = 58,
                        height_in_lines = 5,
                    },

                    f:static_text {
                        title = "Warnings",
                    },
                    f:static_text {
                        title = formatWarnings(normalized.warnings),
                        width_in_chars = 58,
                        height_in_lines = 4,
                    },
                },
            },

            f:separator {
                fill_horizontal = 1,
            },

            f:static_text {
                title = "关键全局调整",
            },
            f:static_text {
                title = formatGlobalAdjustments(normalized, 18),
                width_in_chars = 90,
                height_in_lines = 10,
            },

            f:static_text {
                title = "局部蒙版",
            },
            f:static_text {
                title = formatLocalMasks(normalized),
                width_in_chars = 90,
                height_in_lines = 5,
            },
        }

        local result = LrDialogs.presentModalDialog {
            title = "Gemini 审核应用",
            contents = contents,
            actionVerb = "应用",
            cancelVerb = "跳过",
            otherVerb = "重跑",
            resizable = true,
        }

        if result == "ok" then
            return "apply"
        elseif result == "other" then
            return "rerun"
        end

        return "skip"
    end)
end

return GeminiReviewDialog
