local LrBinding = import "LrBinding"
local LrDialogs = import "LrDialogs"
local LrFunctionContext = import "LrFunctionContext"
local LrPasswords = import "LrPasswords"
local LrPrefs = import "LrPrefs"
local LrView = import "LrView"

local prefs = LrPrefs.prefsForPlugin()

local GeminiDialog = {}

local ENDPOINT_ITEMS = {
    { title = "Gemini", value = "gemini" },
    { title = "OpenAI", value = "openai" },
}

local PASSWORD_KEYS = {
    gemini = "gemini_api_key",
    openai = "openai_api_key",
}

local DEFAULT_OPENAI_API_URL = "https://api.openai.com/v1/chat/completions"

local function initPref(key, defaultValue)
    if prefs[key] == nil then
        prefs[key] = defaultValue
    end
end

initPref("endpoint", "gemini")
initPref("geminiModel", prefs.model or "models/gemini-3.1-pro-preview")
initPref("geminiApiUrl", "")
initPref("openaiModel", "gpt-5.4")
initPref("openaiApiUrl", DEFAULT_OPENAI_API_URL)
initPref("scope", "selected")
initPref("previewLongEdge", 1280)
initPref("applySuggestions", true)
if prefs.applyMode == nil then
    prefs.applyMode = prefs.applySuggestions and "auto" or "generate_only"
end
initPref("stylePreset", "balanced")
initPref("intensityPreset", "balanced")
initPref("optimizationRounds", 1)
initPref("enableLocalMasks", false)

local function getPasswordKey(endpoint)
    return PASSWORD_KEYS[endpoint or "gemini"] or PASSWORD_KEYS.gemini
end

local function loadEndpointConfig(endpoint)
    endpoint = endpoint or prefs.endpoint or "gemini"
    if endpoint == "openai" then
        return {
            model = prefs.openaiModel,
            apiUrl = prefs.openaiApiUrl,
            apiKey = LrPasswords.retrieve(getPasswordKey(endpoint)) or "",
        }
    end

    return {
        model = prefs.geminiModel,
        apiUrl = prefs.geminiApiUrl,
        apiKey = LrPasswords.retrieve(getPasswordKey(endpoint)) or "",
    }
end

local function saveEndpointConfig(endpoint, props)
    endpoint = endpoint or "gemini"
    if endpoint == "openai" then
        prefs.openaiModel = props.model
        prefs.openaiApiUrl = props.apiUrl
    else
        prefs.geminiModel = props.model
        prefs.geminiApiUrl = props.apiUrl
    end

    LrPasswords.store(getPasswordKey(endpoint), props.apiKey)
end

local function cloneConfig(config)
    return {
        model = config and config.model or "",
        apiUrl = config and config.apiUrl or "",
        apiKey = config and config.apiKey or "",
    }
end

local function capturePropsConfig(props)
    return {
        model = props.model or "",
        apiUrl = props.apiUrl or "",
        apiKey = props.apiKey or "",
    }
end

local function applyConfigToProps(props, config)
    props.model = config and config.model or ""
    props.apiUrl = config and config.apiUrl or ""
    props.apiKey = config and config.apiKey or ""
end

function GeminiDialog.show()
    return LrFunctionContext.callWithContext("GeminiDevelopAssistant.showDialog", function(context)
        local f = LrView.osFactory()
        local props = LrBinding.makePropertyTable(context)
        local sessionConfigs = {
            gemini = cloneConfig(loadEndpointConfig("gemini")),
            openai = cloneConfig(loadEndpointConfig("openai")),
        }
        local currentEndpoint = prefs.endpoint or "gemini"
        local endpointConfig = sessionConfigs[currentEndpoint]

        props.endpoint = currentEndpoint
        applyConfigToProps(props, endpointConfig)
        props.scope = prefs.scope
        props.previewLongEdge = prefs.previewLongEdge
        props.applyMode = prefs.applyMode
        props.stylePreset = prefs.stylePreset
        props.intensityPreset = prefs.intensityPreset
        props.optimizationRounds = prefs.optimizationRounds
        props.enableLocalMasks = prefs.enableLocalMasks

        props:addObserver("endpoint", function(propertyTable, _, value)
            sessionConfigs[currentEndpoint] = capturePropsConfig(propertyTable)
            currentEndpoint = value or "gemini"
            applyConfigToProps(propertyTable, sessionConfigs[currentEndpoint] or {})
        end)

        local contents = f:column {
            bind_to_object = props,
            spacing = f:dialog_spacing(),
            fill = 1,

            f:static_text {
                title = "为当前照片、当前选中照片，或当前筛选后可见照片批量生成修图建议。支持 Gemini 与 OpenAI 端点、只生成、逐张审核后应用、自动应用，以及可选的 AI 局部蒙版。",
                width_in_chars = 76,
                height_in_lines = 3,
            },

            f:row {
                spacing = f:label_spacing(),
                f:static_text {
                    title = "端点",
                    width = LrView.share("label_width"),
                    alignment = "right",
                },
                f:popup_menu {
                    value = LrView.bind("endpoint"),
                    items = ENDPOINT_ITEMS,
                    fill_horizontal = 1,
                },
            },

            f:row {
                spacing = f:label_spacing(),
                f:static_text {
                    title = "API URL",
                    width = LrView.share("label_width"),
                    alignment = "right",
                },
                f:edit_field {
                    value = LrView.bind("apiUrl"),
                    fill_horizontal = 1,
                    width_in_chars = 48,
                },
            },

            f:row {
                spacing = f:label_spacing(),
                f:static_text {
                    title = "API Key",
                    width = LrView.share("label_width"),
                    alignment = "right",
                },
                f:password_field {
                    value = LrView.bind("apiKey"),
                    fill_horizontal = 1,
                    width_in_chars = 48,
                },
            },

            f:row {
                spacing = f:label_spacing(),
                f:static_text {
                    title = "Model",
                    width = LrView.share("label_width"),
                    alignment = "right",
                },
                f:edit_field {
                    value = LrView.bind("model"),
                    fill_horizontal = 1,
                    width_in_chars = 40,
                },
            },

            f:static_text {
                title = "说明：Gemini 端点可将 API URL 留空使用默认接口。OpenAI 端点可填写自定义兼容地址；留空时默认使用官方 chat/completions。",
                width_in_chars = 76,
                height_in_lines = 2,
            },

            f:row {
                spacing = f:label_spacing(),
                f:static_text {
                    title = "作用范围",
                    width = LrView.share("label_width"),
                    alignment = "right",
                },
                f:popup_menu {
                    value = LrView.bind("scope"),
                    items = {
                        { title = "当前照片", value = "active" },
                        { title = "当前选中照片/选中范围", value = "selected" },
                        { title = "当前筛选后全部可见照片", value = "visible" },
                    },
                    fill_horizontal = 1,
                },
            },

            f:row {
                spacing = f:label_spacing(),
                f:static_text {
                    title = "预览长边",
                    width = LrView.share("label_width"),
                    alignment = "right",
                },
                f:popup_menu {
                    value = LrView.bind("previewLongEdge"),
                    items = {
                        { title = "1024 px", value = 1024 },
                        { title = "1280 px", value = 1280 },
                        { title = "1600 px", value = 1600 },
                    },
                    fill_horizontal = 1,
                },
            },

            f:row {
                spacing = f:label_spacing(),
                f:static_text {
                    title = "输出模式",
                    width = LrView.share("label_width"),
                    alignment = "right",
                },
                f:popup_menu {
                    value = LrView.bind("applyMode"),
                    items = {
                        { title = "仅生成，不写回", value = "generate_only" },
                        { title = "逐张审核后应用", value = "review" },
                        { title = "自动应用", value = "auto" },
                    },
                    fill_horizontal = 1,
                },
            },

            f:row {
                spacing = f:label_spacing(),
                f:static_text {
                    title = "风格预设",
                    width = LrView.share("label_width"),
                    alignment = "right",
                },
                f:popup_menu {
                    value = LrView.bind("stylePreset"),
                    items = {
                        { title = "通用均衡", value = "balanced" },
                        { title = "人像", value = "portrait" },
                        { title = "风光", value = "landscape" },
                        { title = "建筑", value = "architecture" },
                        { title = "胶片", value = "film" },
                    },
                    fill_horizontal = 1,
                },
            },

            f:row {
                spacing = f:label_spacing(),
                f:static_text {
                    title = "强度预设",
                    width = LrView.share("label_width"),
                    alignment = "right",
                },
                f:popup_menu {
                    value = LrView.bind("intensityPreset"),
                    items = {
                        { title = "保守", value = "conservative" },
                        { title = "均衡", value = "balanced" },
                        { title = "激进", value = "aggressive" },
                    },
                    fill_horizontal = 1,
                },
            },

            f:row {
                spacing = f:label_spacing(),
                f:static_text {
                    title = "优化轮次",
                    width = LrView.share("label_width"),
                    alignment = "right",
                },
                f:popup_menu {
                    value = LrView.bind("optimizationRounds"),
                    items = {
                        { title = "1 轮", value = 1 },
                        { title = "2 轮", value = 2 },
                        { title = "3 轮", value = 3 },
                    },
                    fill_horizontal = 1,
                },
            },

            f:row {
                spacing = f:label_spacing(),
                f:static_text {
                    title = "AI 局部蒙版",
                    width = LrView.share("label_width"),
                    alignment = "right",
                },
                f:checkbox {
                    title = "允许 subject / sky / background 三类局部蒙版",
                    value = LrView.bind("enableLocalMasks"),
                },
            },
        }

        local result = LrDialogs.presentModalDialog {
            title = "Gemini Develop Assistant",
            contents = contents,
        }

        if result ~= "ok" then
            return nil
        end

        if not props.apiKey or props.apiKey == "" then
            LrDialogs.message("Gemini Develop Assistant", "API Key 不能为空。", "critical")
            return nil
        end

        if not props.model or props.model == "" then
            LrDialogs.message("Gemini Develop Assistant", "Model 不能为空。", "critical")
            return nil
        end

        prefs.endpoint = props.endpoint
        prefs.scope = props.scope
        prefs.previewLongEdge = props.previewLongEdge
        prefs.applyMode = props.applyMode
        prefs.stylePreset = props.stylePreset
        prefs.intensityPreset = props.intensityPreset
        prefs.optimizationRounds = props.optimizationRounds
        prefs.enableLocalMasks = props.enableLocalMasks
        prefs.applySuggestions = props.applyMode ~= "generate_only"
        sessionConfigs[currentEndpoint] = capturePropsConfig(props)
        saveEndpointConfig("gemini", sessionConfigs.gemini)
        saveEndpointConfig("openai", sessionConfigs.openai)
        prefs.model = sessionConfigs.gemini.model

        return {
            endpoint = props.endpoint,
            apiUrl = props.apiUrl,
            apiKey = props.apiKey,
            model = props.model,
            scope = props.scope,
            previewLongEdge = props.previewLongEdge,
            applyMode = props.applyMode,
            applySuggestions = props.applyMode ~= "generate_only",
            stylePreset = props.stylePreset,
            intensityPreset = props.intensityPreset,
            optimizationRounds = props.optimizationRounds,
            enableLocalMasks = props.enableLocalMasks,
        }
    end)
end

return GeminiDialog
