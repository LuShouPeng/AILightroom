local LrHttp = import "LrHttp"
local LrStringUtils = import "LrStringUtils"
local LrTasks = import "LrTasks"

local Json = require "GeminiJson"

local GeminiClient = {}
local THUMBNAIL_RETRY_DELAY_SECONDS = 0.75
local THUMBNAIL_MAX_ATTEMPTS = 8
local GENERATE_MAX_ATTEMPTS = 4
local GENERATE_RETRYABLE_STATUS = {
    [429] = true,
    [500] = true,
    [502] = true,
    [503] = true,
    [504] = true,
}
local DEFAULT_OPENAI_API_URL = "https://api.openai.com/v1/chat/completions"

local function safeDecodeJson(text)
    if type(text) ~= "string" or text == "" then
        return nil
    end

    local ok, decoded = pcall(function()
        return Json.decode(text)
    end)
    if ok then
        return decoded
    end
    return nil
end

local function getEndpointType(options)
    local endpoint = tostring(options and options.endpoint or "gemini")
    if endpoint == "openai" then
        return "openai"
    end
    return "gemini"
end

local function getProviderLabel(options)
    if getEndpointType(options) == "openai" then
        return "OpenAI"
    end
    return "Gemini"
end

local function buildApiError(options, message, requestUrl, requestBody, responseBody, responseHeaders, decodedResponse)
    local apiStatus = nil
    local apiCode = nil
    if type(decodedResponse) == "table" and type(decodedResponse.error) == "table" then
        apiStatus = decodedResponse.error.status or decodedResponse.error.type
        apiCode = decodedResponse.error.code
    end

    return {
        message = tostring(message or (getProviderLabel(options) .. " request failed")),
        requestUrl = requestUrl,
        requestBody = requestBody,
        responseBody = responseBody,
        responseHeaders = responseHeaders,
        decodedResponse = decodedResponse,
        httpStatus = responseHeaders and responseHeaders.status or nil,
        apiStatus = apiStatus,
        apiCode = apiCode,
    }
end

local function trimLeadingModelPath(modelName)
    modelName = tostring(modelName or "")
    modelName = modelName:gsub("^/+", "")
    return modelName
end

local function normalizeGeminiModelPath(modelName)
    modelName = trimLeadingModelPath(modelName)
    if modelName == "" then
        return ""
    end
    if not modelName:find("/", 1, true) then
        return "models/" .. modelName
    end
    return modelName
end

local function trim(value)
    value = tostring(value or "")
    value = value:gsub("^%s+", "")
    value = value:gsub("%s+$", "")
    return value
end

local function normalizeOpenAIApiUrl(apiUrl)
    apiUrl = trim(apiUrl)
    if apiUrl == "" then
        return DEFAULT_OPENAI_API_URL
    end

    apiUrl = apiUrl:gsub("/+$", "")
    if apiUrl:find("/chat/completions", 1, true) then
        return apiUrl
    end
    if apiUrl:find("/v1", 1, true) then
        return apiUrl .. "/chat/completions"
    end
    return apiUrl .. "/v1/chat/completions"
end

local function appendQueryParam(url, key, value)
    if url:find("?", 1, true) then
        return url .. "&" .. key .. "=" .. value
    end
    return url .. "?" .. key .. "=" .. value
end

local function normalizeGeminiApiUrl(apiUrl, modelName, apiKey)
    local modelPath = normalizeGeminiModelPath(modelName)
    local keyValue = tostring(apiKey or "")

    apiUrl = trim(apiUrl)
    if apiUrl == "" then
        return string.format(
            "https://generativelanguage.googleapis.com/v1beta/%s:generateContent?key=%s",
            modelPath,
            keyValue
        )
    end

    apiUrl = apiUrl:gsub("/+$", "")

    if not apiUrl:find(":generateContent", 1, true) then
        if apiUrl:find("/models/", 1, true) then
            apiUrl = apiUrl .. ":generateContent"
        elseif apiUrl:find("/v1beta", 1, true) then
            apiUrl = apiUrl .. "/" .. modelPath .. ":generateContent"
        else
            apiUrl = apiUrl .. "/v1beta/" .. modelPath .. ":generateContent"
        end
    end

    if keyValue ~= "" and not apiUrl:find("key=", 1, true) then
        apiUrl = appendQueryParam(apiUrl, "key", keyValue)
    end

    return apiUrl
end

function GeminiClient.requestThumbnail(photo, edgeSize)
    local lastErrorMessage = nil

    for attempt = 1, THUMBNAIL_MAX_ATTEMPTS do
        local complete = false
        local jpegData
        local errorMessage
        local requestRef

        requestRef = photo:requestJpegThumbnail(edgeSize, edgeSize, function(data, err)
            jpegData = data
            errorMessage = err
            complete = true
            requestRef = nil
        end)

        while not complete do
            LrTasks.yield()
        end

        if jpegData then
            return jpegData
        end

        lastErrorMessage = errorMessage
        if attempt < THUMBNAIL_MAX_ATTEMPTS then
            LrTasks.sleep(THUMBNAIL_RETRY_DELAY_SECONDS)
        end
    end

    error("Unable to render preview JPEG: " .. tostring(lastErrorMessage))
end

local function buildGeminiRequestBody(promptText, jpegData, schema)
    local parts = {
        { text = promptText },
    }

    if jpegData then
        parts[#parts + 1] = {
            inlineData = {
                mimeType = "image/jpeg",
                data = LrStringUtils.encodeBase64(jpegData),
            },
        }
    end

    local request = {
        contents = {
            {
                role = "user",
                parts = parts,
            },
        },
        generationConfig = {
            temperature = 0.2,
            responseMimeType = "application/json",
            responseJsonSchema = schema,
        },
    }

    return Json.encode(request)
end

local function buildOpenAIRequestBody(options, promptText, jpegData, schema)
    local content = {
        { type = "text", text = promptText },
    }

    if jpegData then
        content[#content + 1] = {
            type = "image_url",
            image_url = {
                url = "data:image/jpeg;base64," .. LrStringUtils.encodeBase64(jpegData),
            },
        }
    end

    local request = {
        model = tostring(options.model or ""),
        temperature = 0.2,
        messages = {
            {
                role = "user",
                content = content,
            },
        },
        response_format = {
            type = "json_schema",
            json_schema = {
                name = "lightroom_develop_suggestion",
                strict = true,
                schema = schema,
            },
        },
    }

    return Json.encode(request)
end

function GeminiClient.buildRequestBody(options, promptText, jpegData, schema)
    if getEndpointType(options) == "openai" then
        return buildOpenAIRequestBody(options, promptText, jpegData, schema)
    end
    return buildGeminiRequestBody(promptText, jpegData, schema)
end

local function extractGeminiText(decodedResponse)
    if type(decodedResponse) ~= "table" then
        return nil
    end

    local candidates = decodedResponse.candidates
    if type(candidates) ~= "table" then
        return nil
    end

    for _, candidate in ipairs(candidates) do
        local content = candidate and candidate.content
        local parts = content and content.parts
        if type(parts) == "table" then
            for _, part in ipairs(parts) do
                if type(part) == "table" and type(part.text) == "string" and part.text ~= "" then
                    return part.text
                end
            end
        end
    end

    return nil
end

local function extractOpenAIRefusal(decodedResponse)
    if type(decodedResponse) ~= "table" then
        return nil
    end

    local choices = decodedResponse.choices
    if type(choices) ~= "table" then
        return nil
    end

    for _, choice in ipairs(choices) do
        local message = choice and choice.message
        if type(message) == "table" and type(message.refusal) == "string" and message.refusal ~= "" then
            return message.refusal
        end
    end

    return nil
end

local function summarizeOpenAIMessage(decodedResponse)
    if type(decodedResponse) ~= "table" then
        return nil
    end

    local choices = decodedResponse.choices
    if type(choices) ~= "table" then
        return nil
    end

    local choice = choices[1]
    if type(choice) ~= "table" then
        return nil
    end

    local message = choice.message
    if type(message) ~= "table" then
        return "choices[1].message is missing"
    end

    if message.content == nil then
        return "choices[1].message.content is null"
    end

    return "choices[1].message.content type=" .. type(message.content)
end

local function extractOpenAIText(decodedResponse)
    if type(decodedResponse) ~= "table" then
        return nil
    end

    local choices = decodedResponse.choices
    if type(choices) ~= "table" then
        return nil
    end

    for _, choice in ipairs(choices) do
        local message = choice and choice.message
        local content = message and message.content
        if type(content) == "string" and content ~= "" then
            return content
        end
        if type(content) == "table" then
            local textParts = {}
            for _, part in ipairs(content) do
                if type(part) == "table" then
                    if type(part.text) == "string" and part.text ~= "" then
                        textParts[#textParts + 1] = part.text
                    elseif type(part.type) == "string" and part.type == "text" and type(part.content) == "string" then
                        textParts[#textParts + 1] = part.content
                    end
                end
            end
            if #textParts > 0 then
                return table.concat(textParts, "\n")
            end
        end
    end

    return nil
end

local function extractCandidateText(options, decodedResponse)
    if getEndpointType(options) == "openai" then
        return extractOpenAIText(decodedResponse)
    end
    return extractGeminiText(decodedResponse)
end

local function resolveEndpointAndHeaders(options)
    if getEndpointType(options) == "openai" then
        return normalizeOpenAIApiUrl(options.apiUrl), {
            { field = "Content-Type", value = "application/json" },
            { field = "Authorization", value = "Bearer " .. tostring(options.apiKey or "") },
        }
    end

    return normalizeGeminiApiUrl(options.apiUrl, options.model, options.apiKey), {
        { field = "Content-Type", value = "application/json" },
    }
end

local function callGenerateOnce(options, requestBody)
    local endpoint, headers = resolveEndpointAndHeaders(options)
    local responseBody, responseHeaders = LrHttp.post(endpoint, requestBody, headers, "POST")
    if not responseBody then
        local errorCode
        if responseHeaders and responseHeaders.error then
            errorCode = responseHeaders.error.errorCode or responseHeaders.error.name
        end
        error(buildApiError(
            options,
            getProviderLabel(options) .. " request failed: " .. tostring(errorCode or "unknown network error"),
            endpoint,
            requestBody,
            nil,
            responseHeaders,
            nil
        ))
    end

    if responseBody == "" then
        error(buildApiError(
            options,
            getProviderLabel(options) .. " returned HTTP status " .. tostring(responseHeaders and responseHeaders.status or "?")
                .. " with an empty response body",
            endpoint,
            requestBody,
            responseBody,
            responseHeaders,
            nil
        ))
    end

    if responseHeaders and responseHeaders.status and tonumber(responseHeaders.status) ~= 200 then
        local decodedError = safeDecodeJson(responseBody)
        error(buildApiError(
            options,
            getProviderLabel(options) .. " returned HTTP status " .. tostring(responseHeaders.status),
            endpoint,
            requestBody,
            responseBody,
            responseHeaders,
            decodedError
        ))
    end

    local decodedResponse = safeDecodeJson(responseBody)
    if not decodedResponse then
        error(buildApiError(
            options,
            getProviderLabel(options) .. " response is not valid JSON",
            endpoint,
            requestBody,
            responseBody,
            responseHeaders,
            nil
        ))
    end

    local candidateText = extractCandidateText(options, decodedResponse)
    if not candidateText then
        local refusal = nil
        if getEndpointType(options) == "openai" then
            refusal = extractOpenAIRefusal(decodedResponse)
        end
        error(buildApiError(
            options,
            refusal and (getProviderLabel(options) .. " refused the request: " .. refusal)
                or (getProviderLabel(options) .. " response does not contain candidate text"
                    .. (getEndpointType(options) == "openai"
                        and (" (" .. tostring(summarizeOpenAIMessage(decodedResponse) or "unknown message shape") .. ")")
                        or "")),
            endpoint,
            requestBody,
            responseBody,
            responseHeaders,
            decodedResponse
        ))
    end

    return {
        requestBody = requestBody,
        responseBody = responseBody,
        decodedResponse = decodedResponse,
        candidateText = candidateText,
    }
end

local function isRetryableGenerateError(err)
    if type(err) ~= "table" then
        return false
    end

    local httpStatus = tonumber(err.httpStatus)
    if httpStatus and GENERATE_RETRYABLE_STATUS[httpStatus] then
        return true
    end

    local message = tostring(err.message or "")
    if message:find("unknown network error", 1, true) then
        return true
    end

    return false
end

function GeminiClient.generate(options, promptText, jpegData, schema)
    local requestBody = GeminiClient.buildRequestBody(options, promptText, jpegData, schema)
    local lastErr = nil

    for attempt = 1, GENERATE_MAX_ATTEMPTS do
        local ok, result = LrTasks.pcall(function()
            return callGenerateOnce(options, requestBody)
        end)

        if ok then
            return result
        end

        lastErr = result
        if attempt < GENERATE_MAX_ATTEMPTS and isRetryableGenerateError(result) then
            LrTasks.sleep(attempt)
        else
            error(result)
        end
    end

    error(lastErr)
end

return GeminiClient
