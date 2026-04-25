local LrApplication = import "LrApplication"
local LrApplicationView = import "LrApplicationView"
local LrDevelopController = import "LrDevelopController"
local LrDialogs = import "LrDialogs"
local LrFunctionContext = import "LrFunctionContext"
local LrLogger = import "LrLogger"
local LrTasks = import "LrTasks"

local Json = require "GeminiJson"
local GeminiClient = require "GeminiClient"
local GeminiDevelopMapper = require "GeminiDevelopMapper"
local GeminiDialog = require "GeminiDialog"
local GeminiFiles = require "GeminiFiles"
local GeminiPrompt = require "GeminiPrompt"
local GeminiReviewDialog = require "GeminiReviewDialog"
local GeminiScope = require "GeminiScope"

local GeminiDevelopAssistant = {}

local logger = LrLogger("GeminiDevelopAssistant")
logger:enable("logfile")

local MASK_SELECTION_POLL_SECONDS = 0.25
local MASK_SELECTION_MAX_ATTEMPTS = 120
local PREVIEW_SNAPSHOT_PREFIX = "__GeminiDevelopAssistantPreview"

local function safeFormatted(photo, key)
    local ok, value = pcall(function()
        return photo:getFormattedMetadata(key)
    end)
    return ok and value or nil
end

local function safeRaw(photo, key)
    local ok, value = pcall(function()
        return photo:getRawMetadata(key)
    end)
    return ok and value or nil
end

local function buildPhotoInfo(photo)
    return {
        localIdentifier = photo.localIdentifier,
        fileName = safeFormatted(photo, "fileName"),
        path = safeRaw(photo, "path"),
        uuid = safeRaw(photo, "uuid"),
        width = safeRaw(photo, "width"),
        height = safeRaw(photo, "height"),
        iso = safeRaw(photo, "isoSpeedRating"),
        shutterSpeed = safeRaw(photo, "shutterSpeed"),
        aperture = safeRaw(photo, "aperture"),
        focalLength = safeRaw(photo, "focalLength"),
        rating = safeRaw(photo, "rating"),
        pickStatus = safeRaw(photo, "pickStatus"),
        isVideo = safeRaw(photo, "isVideo"),
        cameraModel = safeFormatted(photo, "cameraModel"),
        lens = safeFormatted(photo, "lens"),
    }
end

local function clamp(value, minimum, maximum)
    if value < minimum then
        return minimum
    elseif value > maximum then
        return maximum
    end
    return value
end

local function createProgressScope(context, options)
    if options.applyMode == "review" then
        return {
            setCaption = function(_, caption)
                if caption and caption ~= "" then
                    pcall(function()
                        LrDialogs.showBezel(caption, 1)
                    end)
                end
            end,
            setPortionComplete = function() end,
            isCanceled = function()
                return false
            end,
            done = function() end,
        }
    end

    return LrDialogs.showModalProgressDialog {
        title = "Gemini Develop Assistant",
        caption = "Preparing photos...",
        functionContext = context,
    }
end

local function normalizeRange(minimum, maximum)
    if minimum ~= nil and maximum ~= nil and minimum > maximum then
        return maximum, minimum
    end
    return minimum, maximum
end

local function traceController(runtimeState, message)
    local tracePath = runtimeState and runtimeState.controllerTracePath
    if not tracePath then
        return
    end

    pcall(function()
        GeminiFiles.appendText(
            tracePath,
            string.format("[%s] %s\n", os.date("%H:%M:%S"), tostring(message or ""))
        )
    end)
end

local function describeError(err)
    if type(err) == "table" then
        return tostring(err.message or err.apiStatus or err.httpStatus or "unknown model error")
    end
    return tostring(err or "")
end

local function extractErrorRecord(err)
    if type(err) == "table" then
        return {
            message = tostring(err.message or ""),
            http_status = err.httpStatus,
            api_status = err.apiStatus,
            api_code = err.apiCode,
            requestUrl = err.requestUrl or "",
            requestBody = err.requestBody or "",
            responseBody = err.responseBody or "",
            responseHeaders = err.responseHeaders or {},
        }
    end

    return {
        message = tostring(err or ""),
        requestUrl = "",
        requestBody = "",
        responseBody = "",
        responseHeaders = {},
    }
end

local function applyAbsoluteControllerValues(adjustments, isLocalParam, runtimeState)
    if not next(adjustments or {}) then
        return false
    end

    local ok, err = pcall(function()
        if isLocalParam then
            local selectedMaskId = LrDevelopController.getSelectedMask()
            local selectedMaskToolId = nil
            pcall(function()
                selectedMaskToolId = LrDevelopController.getSelectedMaskTool()
            end)
            traceController(
                runtimeState,
                string.format(
                    "localSelection maskId=%s maskToolId=%s",
                    tostring(selectedMaskId),
                    tostring(selectedMaskToolId)
                )
            )
            if not selectedMaskId or not selectedMaskToolId then
                error("Selected local mask is not ready for local adjustments")
            end
        end

        for key, rawValue in pairs(adjustments) do
            local numericValue = tonumber(rawValue)
            if numericValue ~= nil and numericValue ~= 0 then
                traceController(runtimeState, "getRange begin key=" .. tostring(key))
                local minimum, maximum = normalizeRange(LrDevelopController.getRange(key))
                traceController(
                    runtimeState,
                    string.format("getRange ok key=%s min=%s max=%s", tostring(key), tostring(minimum), tostring(maximum))
                )
                local finalValue = numericValue
                if minimum ~= nil and maximum ~= nil then
                    finalValue = clamp(finalValue, minimum, maximum)
                end
                traceController(
                    runtimeState,
                    string.format("setValue begin key=%s raw=%s final=%s", tostring(key), tostring(numericValue), tostring(finalValue))
                )
                LrDevelopController.setValue(key, finalValue)
                traceController(runtimeState, "setValue ok key=" .. tostring(key))
            end
        end
    end)

    if not ok then
        traceController(runtimeState, "controller error=" .. tostring(err))
        error(err)
    end

    return true
end

local function ensureDevelopModule(runtimeState)
    if not runtimeState.currentModule then
        runtimeState.currentModule = LrApplicationView.getCurrentModuleName()
        runtimeState.originalModule = runtimeState.currentModule
    end

    if runtimeState.currentModule ~= "develop" then
        LrApplicationView.switchToModule("develop")
        runtimeState.currentModule = "develop"
        for _ = 1, 10 do
            if LrApplicationView.getCurrentModuleName() == "develop" then
                break
            end
            LrTasks.yield()
        end
    end
end

local function ensureLibraryModule(runtimeState)
    local actualModule = LrApplicationView.getCurrentModuleName()
    if actualModule then
        runtimeState.currentModule = actualModule
    end

    if not runtimeState.currentModule then
        runtimeState.currentModule = actualModule
        runtimeState.originalModule = runtimeState.currentModule
    end

    if runtimeState.currentModule == "develop" then
        traceController(runtimeState, "ensureLibraryModule switch begin")
        LrApplicationView.switchToModule("library")
        for attempt = 1, 20 do
            if LrApplicationView.getCurrentModuleName() == "library" then
                runtimeState.currentModule = "library"
                traceController(runtimeState, "ensureLibraryModule switch ok attempt=" .. tostring(attempt))
                return true
            end
            LrTasks.yield()
        end
        runtimeState.currentModule = LrApplicationView.getCurrentModuleName()
        traceController(runtimeState, "ensureLibraryModule switch timeout")
    end

    return false
end

local function requestPreviewThumbnail(photo, options, runtimeState, reason)
    traceController(runtimeState, "requestPreviewThumbnail begin reason=" .. tostring(reason))
    local switchedToLibrary = ensureLibraryModule(runtimeState)
    if switchedToLibrary then
        LrTasks.sleep(0.5)
    end
    local jpegData = GeminiClient.requestThumbnail(photo, options.previewLongEdge)
    traceController(
        runtimeState,
        "requestPreviewThumbnail ok reason=" .. tostring(reason) .. " bytes=" .. tostring(jpegData and #jpegData or 0)
    )
    return jpegData
end

local function ensurePhotoSelected(catalog, photo)
    catalog:setSelectedPhotos(photo, {})
    for _ = 1, 10 do
        local active = catalog:getTargetPhoto()
        if active and active.localIdentifier == photo.localIdentifier then
            return
        end
        LrTasks.yield()
    end
end

local function applyControllerDeltas(photo, controllerDeltas, runtimeState)
    if not next(controllerDeltas or {}) then
        return false
    end

    ensureDevelopModule(runtimeState)

    local catalog = photo.catalog or LrApplication.activeCatalog()
    ensurePhotoSelected(catalog, photo)
    traceController(runtimeState, "controller_deltas=" .. Json.encode(controllerDeltas or {}))
    traceController(runtimeState, "controller_targets=" .. Json.encode(runtimeState.controllerTargets or {}))

    local absoluteValues = {}
    for key, deltaValue in pairs(controllerDeltas) do
        local numericDelta = tonumber(deltaValue)
        if numericDelta ~= nil and numericDelta ~= 0 then
            local targetValue = runtimeState.controllerTargets and tonumber(runtimeState.controllerTargets[key])
            if targetValue ~= nil then
                absoluteValues[key] = targetValue
            else
                local currentValue = tonumber(LrDevelopController.getValue(key))
                if currentValue ~= nil then
                    absoluteValues[key] = currentValue + numericDelta
                end
            end
        end
    end

    traceController(runtimeState, "absolute_controller_values=" .. Json.encode(absoluteValues))

    local applied = false
    if next(absoluteValues) then
        applied = applyAbsoluteControllerValues(absoluteValues, false, runtimeState) or applied
    end

    return applied
end

local function ensureMaskingTool(runtimeState)
    ensureDevelopModule(runtimeState)

    local currentTool = nil
    pcall(function()
        currentTool = LrDevelopController.getSelectedTool()
    end)
    traceController(runtimeState, "ensureMaskingTool currentTool=" .. tostring(currentTool))

    traceController(runtimeState, "ensureMaskingTool goToMasking begin")
    LrDevelopController.goToMasking()
    for attempt = 1, 80 do
        local ok, selectedTool = pcall(function()
            return LrDevelopController.getSelectedTool()
        end)
        traceController(
            runtimeState,
            string.format(
                "ensureMaskingTool poll attempt=%d ok=%s selectedTool=%s",
                attempt,
                tostring(ok),
                tostring(selectedTool)
            )
        )
        if ok and selectedTool == "masking" then
            traceController(runtimeState, "ensureMaskingTool goToMasking ok")
            LrTasks.sleep(0.25)
            break
        end
        LrTasks.yield()
    end
end

local function waitForSelectedMask(previousMaskId, runtimeState, target)
    traceController(
        runtimeState,
        string.format("waitForSelectedMask begin target=%s previousMaskId=%s", tostring(target), tostring(previousMaskId))
    )

    for attempt = 1, MASK_SELECTION_MAX_ATTEMPTS do
        local ok, maskId = pcall(function()
            return LrDevelopController.getSelectedMask()
        end)
        local selectedTool = nil
        local selectedMaskToolId = nil
        pcall(function()
            selectedTool = LrDevelopController.getSelectedTool()
        end)
        pcall(function()
            selectedMaskToolId = LrDevelopController.getSelectedMaskTool()
        end)
        if attempt == 1 or attempt % 4 == 0 then
            traceController(
                runtimeState,
                string.format(
                    "waitForSelectedMask poll target=%s attempt=%d ok=%s selectedTool=%s maskId=%s maskToolId=%s",
                    tostring(target),
                    attempt,
                    tostring(ok),
                    tostring(selectedTool),
                    tostring(maskId),
                    tostring(selectedMaskToolId)
                )
            )
        end
        if ok and maskId and maskId ~= previousMaskId and selectedMaskToolId then
            traceController(
                runtimeState,
                string.format(
                    "waitForSelectedMask ok target=%s maskId=%s maskToolId=%s attempt=%d",
                    tostring(target),
                    tostring(maskId),
                    tostring(selectedMaskToolId),
                    attempt
                )
            )
            return maskId
        end
        LrTasks.sleep(MASK_SELECTION_POLL_SECONDS)
    end

    traceController(
        runtimeState,
        string.format("waitForSelectedMask timeout target=%s previousMaskId=%s", tostring(target), tostring(previousMaskId))
    )
    return nil
end

local function applyLocalMasksToPhoto(photo, normalizedSettings, runtimeState)
    local localMasks = normalizedSettings.local_masks or {}
    if #localMasks == 0 then
        return false
    end

    local catalog = photo.catalog or LrApplication.activeCatalog()
    ensurePhotoSelected(catalog, photo)
    ensureMaskingTool(runtimeState)

    local applied = false
    for _, mask in ipairs(localMasks) do
        local maskOk, maskErr = LrTasks.pcall(function()
            local previousMaskId = nil
            pcall(function()
                previousMaskId = LrDevelopController.getSelectedMask()
            end)
            traceController(
                runtimeState,
                "applyLocalMask begin target=" .. tostring(mask.target) .. " adjustments=" .. Json.encode(mask.adjustments or {})
            )
            traceController(runtimeState, "createNewMask begin target=" .. tostring(mask.target))
            LrDevelopController.createNewMask("aiSelection", mask.target)
            local selectedMaskId = waitForSelectedMask(previousMaskId, runtimeState, mask.target)
            if not selectedMaskId then
                error("createNewMask did not select a new mask for target " .. tostring(mask.target))
            end
            traceController(
                runtimeState,
                "createNewMask ok target=" .. tostring(mask.target) .. " selectedMaskId=" .. tostring(selectedMaskId)
            )
            if applyAbsoluteControllerValues(mask.adjustments or {}, true, runtimeState) then
                applied = true
            end
            traceController(
                runtimeState,
                "applyLocalMask ok target=" .. tostring(mask.target) .. " selectedMaskId=" .. tostring(selectedMaskId)
            )
        end)

        if not maskOk then
            traceController(
                runtimeState,
                "applyLocalMask error target=" .. tostring(mask.target) .. " err=" .. tostring(maskErr)
            )
            logger:warn("Failed to apply local mask for target " .. tostring(mask.target))
            break
        end
    end

    return applied
end

local function applySettingsToPhoto(photo, normalizedSettings, runtimeState, options)
    local applied = false
    local appliedSettings = normalizedSettings.applied_settings or {}
    runtimeState.controllerTargets = normalizedSettings.controller_targets or {}
    traceController(runtimeState, "applySettingsToPhoto begin")

    local ok, err = LrTasks.pcall(function()
        if next(appliedSettings) then
            traceController(runtimeState, "applyDevelopSettings begin")
            local catalog = photo.catalog or LrApplication.activeCatalog()
            catalog:withWriteAccessDo("Apply Gemini Develop Settings", function()
                photo:applyDevelopSettings(appliedSettings, "Gemini Develop Assistant")
            end)
            traceController(runtimeState, "applyDevelopSettings ok")
            applied = true
        end

        traceController(runtimeState, "applyControllerDeltas begin")
        if applyControllerDeltas(photo, normalizedSettings.controller_deltas or {}, runtimeState) then
            traceController(runtimeState, "applyControllerDeltas ok")
            applied = true
        end

        local localMasks = normalizedSettings.local_masks or {}
        if options.enableLocalMasks and #localMasks > 0 then
            traceController(runtimeState, "applyLocalMasks begin count=" .. tostring(#localMasks))
            if applyLocalMasksToPhoto(photo, normalizedSettings, runtimeState) then
                traceController(runtimeState, "applyLocalMasks ok")
                applied = true
            end
        elseif options.enableLocalMasks then
            traceController(runtimeState, "applyLocalMasks skipped empty")
        end
    end)

    runtimeState.controllerTargets = nil
    if not ok then
        traceController(runtimeState, "applySettingsToPhoto error=" .. tostring(err))
        error(err)
    end

    traceController(runtimeState, "applySettingsToPhoto end applied=" .. tostring(applied))
    return applied
end

local function cloneTable(values)
    local copy = {}
    for key, value in pairs(values or {}) do
        copy[key] = value
    end
    return copy
end

local function cloneOptions(options)
    return cloneTable(options)
end

local function findDevelopSnapshotIdByName(photo, snapshotName)
    local snapshots = photo:getDevelopSnapshots() or {}
    for _, snapshot in ipairs(snapshots) do
        if snapshot.name == snapshotName then
            return snapshot.snapshotID or snapshot.id_global or snapshot.id
        end
    end
    return nil
end

local function createPreviewSnapshot(photo, runtimeState)
    local catalog = photo.catalog or LrApplication.activeCatalog()
    local snapshotName = string.format(
        "%s_%s_%s",
        PREVIEW_SNAPSHOT_PREFIX,
        tostring(photo.localIdentifier or "photo"),
        tostring(os.time())
    )

    traceController(runtimeState, "createPreviewSnapshot begin name=" .. snapshotName)
    catalog:withWriteAccessDo("Create Gemini Preview Snapshot", function()
        local created = photo:createDevelopSnapshot(snapshotName, true)
        if not created then
            error("Unable to create preview snapshot")
        end
    end)

    local snapshotId = findDevelopSnapshotIdByName(photo, snapshotName)
    if not snapshotId then
        error("Preview snapshot created but not found")
    end

    traceController(
        runtimeState,
        "createPreviewSnapshot ok name=" .. snapshotName .. " id=" .. tostring(snapshotId)
    )
    return {
        name = snapshotName,
        id = snapshotId,
    }
end

local function restorePreviewSnapshot(photo, snapshotInfo, runtimeState)
    if not snapshotInfo then
        return
    end

    local snapshotId = snapshotInfo.id or findDevelopSnapshotIdByName(photo, snapshotInfo.name)
    if not snapshotId then
        traceController(runtimeState, "restorePreviewSnapshot skipped missing id for " .. tostring(snapshotInfo.name))
        return
    end

    traceController(
        runtimeState,
        "restorePreviewSnapshot begin name=" .. tostring(snapshotInfo.name) .. " id=" .. tostring(snapshotId)
    )
    photo:applyDevelopSnapshot(snapshotId)
    LrTasks.sleep(0.25)

    local catalog = photo.catalog or LrApplication.activeCatalog()
    catalog:withWriteAccessDo("Delete Gemini Preview Snapshot", function()
        photo:deleteDevelopSnapshot(snapshotId)
    end)
    traceController(
        runtimeState,
        "restorePreviewSnapshot ok name=" .. tostring(snapshotInfo.name) .. " id=" .. tostring(snapshotId)
    )
end

local function applyPreviewRoundToPhoto(photo, normalizedSettings, runtimeState, options, roundIndex)
    local previewOptions = cloneOptions(options)
    previewOptions.enableLocalMasks = false
    traceController(runtimeState, "applyPreviewRound begin round=" .. tostring(roundIndex))
    local applied = applySettingsToPhoto(photo, normalizedSettings, runtimeState, previewOptions)
    traceController(
        runtimeState,
        "applyPreviewRound end round=" .. tostring(roundIndex) .. " applied=" .. tostring(applied)
    )
    return applied
end

local function generateSuggestion(photo, options, photoInfo, currentSettings, jpegData, attemptIndex, runtimeState)
    local previousNormalized = nil
    local totalRounds = math.max(1, tonumber(options.optimizationRounds) or 1)
    local effectiveOptions = cloneOptions(options)
    local originalCurrentSettings = cloneTable(currentSettings)
    local roundCurrentSettings = cloneTable(currentSettings)
    local roundJpegData = jpegData
    local finalNormalized = nil
    local finalRound = nil
    local previewSnapshot = nil

    if totalRounds > 1 then
        previewSnapshot = createPreviewSnapshot(photo, runtimeState)
    end

    local generateOk, generateErr = LrTasks.pcall(function()
        for roundIndex = 1, totalRounds do
            local roundOptions = cloneOptions(effectiveOptions)
            roundOptions.roundIndex = roundIndex
            roundOptions.totalRounds = totalRounds
            local roundInputSettings = cloneTable(roundCurrentSettings)
            local roundInputJpegData = roundJpegData
            local promptContext = {
                roundIndex = roundIndex,
                totalRounds = totalRounds,
                rerunCount = math.max(0, (attemptIndex or 1) - 1),
                previousNormalized = previousNormalized,
            }
            local promptText = GeminiPrompt.build(photoInfo, roundCurrentSettings, roundOptions, promptContext)
            local requestSchema = GeminiDevelopMapper.buildSchema(roundOptions)
            local roundOk, response = LrTasks.pcall(function()
                return GeminiClient.generate(roundOptions, promptText, roundJpegData, requestSchema)
            end)

            if not roundOk then
                error(response)
            end

            local modelJson = Json.decode(response.candidateText)
            local normalized = GeminiDevelopMapper.normalizeResponse(modelJson, roundCurrentSettings, roundOptions)
            local roundArtifacts = {
                requestBody = response.requestBody,
                responseBody = response.responseBody,
                requestSchema = requestSchema,
                modelJson = modelJson,
                normalized = normalized,
                inputCurrentSettings = roundInputSettings,
                inputPreviewJpeg = roundInputJpegData,
            }

            previousNormalized = normalized

            if totalRounds > 1 and roundIndex < totalRounds then
                local prefix = string.format("attempt_%02d_round_%02d", attemptIndex, roundIndex)
                GeminiFiles.writeText(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_request_schema.json",
                    Json.encode(roundArtifacts.requestSchema or {})
                )
                GeminiFiles.writeText(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_request_body.json",
                    roundArtifacts.requestBody or ""
                )
                GeminiFiles.writeText(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_response_body.json",
                    roundArtifacts.responseBody or ""
                )
                GeminiFiles.writeText(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_model_output.json",
                    Json.encode(roundArtifacts.modelJson or {})
                )
                GeminiFiles.writeText(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_normalized.json",
                    Json.encode(roundArtifacts.normalized or {})
                )
                GeminiFiles.writeText(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_input_current_settings.json",
                    Json.encode(roundArtifacts.inputCurrentSettings or {})
                )
                GeminiFiles.writeBinary(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_input_preview.jpg",
                    roundArtifacts.inputPreviewJpeg or ""
                )
                applyPreviewRoundToPhoto(photo, normalized, runtimeState, effectiveOptions, roundIndex)
                LrTasks.sleep(0.75)
                promptText = nil
                requestSchema = nil
                response = nil
                modelJson = nil
                normalized = nil
                roundInputSettings = nil
                roundInputJpegData = nil
                roundArtifacts = nil
                roundJpegData = nil
                LrTasks.yield()
                roundCurrentSettings = GeminiDevelopMapper.extractCurrentSettings(photo:getDevelopSettings() or {})
                roundJpegData = requestPreviewThumbnail(photo, options, runtimeState, "round_" .. tostring(roundIndex + 1))
            elseif totalRounds > 1 then
                applyPreviewRoundToPhoto(photo, normalized, runtimeState, effectiveOptions, roundIndex)
                LrTasks.sleep(0.75)
                local finalCurrentSettings = GeminiDevelopMapper.extractCurrentSettings(photo:getDevelopSettings() or {})
                local cumulativeNormalized = GeminiDevelopMapper.buildNormalizedFromFinalSettings(
                    originalCurrentSettings,
                    finalCurrentSettings,
                    normalized
                )
                local prefix = string.format("attempt_%02d_round_%02d", attemptIndex, roundIndex)
                GeminiFiles.writeText(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_request_schema.json",
                    Json.encode(roundArtifacts.requestSchema or {})
                )
                GeminiFiles.writeText(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_request_body.json",
                    roundArtifacts.requestBody or ""
                )
                GeminiFiles.writeText(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_response_body.json",
                    roundArtifacts.responseBody or ""
                )
                GeminiFiles.writeText(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_model_output.json",
                    Json.encode(roundArtifacts.modelJson or {})
                )
                GeminiFiles.writeText(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_normalized.json",
                    Json.encode(roundArtifacts.normalized or {})
                )
                GeminiFiles.writeText(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_input_current_settings.json",
                    Json.encode(roundArtifacts.inputCurrentSettings or {})
                )
                GeminiFiles.writeBinary(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_input_preview.jpg",
                    roundArtifacts.inputPreviewJpeg or ""
                )
                GeminiFiles.writeText(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_cumulative_normalized.json",
                    Json.encode(cumulativeNormalized or {})
                )
                finalNormalized = cumulativeNormalized
                finalRound = {
                    requestBody = roundArtifacts.requestBody,
                    responseBody = roundArtifacts.responseBody,
                    modelJson = roundArtifacts.modelJson,
                }
            else
                local prefix = string.format("attempt_%02d_round_%02d", attemptIndex, roundIndex)
                GeminiFiles.writeText(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_request_schema.json",
                    Json.encode(roundArtifacts.requestSchema or {})
                )
                GeminiFiles.writeText(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_request_body.json",
                    roundArtifacts.requestBody or ""
                )
                GeminiFiles.writeText(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_response_body.json",
                    roundArtifacts.responseBody or ""
                )
                GeminiFiles.writeText(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_model_output.json",
                    Json.encode(roundArtifacts.modelJson or {})
                )
                GeminiFiles.writeText(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_normalized.json",
                    Json.encode(roundArtifacts.normalized or {})
                )
                GeminiFiles.writeText(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_input_current_settings.json",
                    Json.encode(roundArtifacts.inputCurrentSettings or {})
                )
                GeminiFiles.writeBinary(
                    runtimeState.currentPhotoDir .. "\\" .. prefix .. "_input_preview.jpg",
                    roundArtifacts.inputPreviewJpeg or ""
                )
                finalNormalized = normalized
                finalRound = {
                    requestBody = roundArtifacts.requestBody,
                    responseBody = roundArtifacts.responseBody,
                    modelJson = roundArtifacts.modelJson,
                }
            end
        end
    end)

    local restoreOk, restoreErr = LrTasks.pcall(function()
        restorePreviewSnapshot(photo, previewSnapshot, runtimeState)
    end)

    if not generateOk then
        error(generateErr)
    end

    if not restoreOk then
        error(restoreErr)
    end

    return {
        normalized = finalNormalized or previousNormalized,
        finalRound = finalRound,
    }
end

local function writeGenerationArtifacts(photoDir, currentSettings, jpegData, generationResult)
    GeminiFiles.writeBinary(photoDir .. "\\preview.jpg", jpegData)
    GeminiFiles.writeText(photoDir .. "\\current_settings.json", Json.encode(currentSettings))
    local finalRound = generationResult.finalRound
    if finalRound then
        GeminiFiles.writeText(photoDir .. "\\request_body.json", finalRound.requestBody or "")
        GeminiFiles.writeText(photoDir .. "\\response_body.json", finalRound.responseBody or "")
        GeminiFiles.writeText(photoDir .. "\\model_output.json", Json.encode(finalRound.modelJson or {}))
        GeminiFiles.writeText(photoDir .. "\\normalized.json", Json.encode(generationResult.normalized or {}))
    end
end

local function processSinglePhoto(options, runDir, photo, index, total, progressScope, runtimeState)
    local photoInfo = buildPhotoInfo(photo)
    local photoDir = GeminiFiles.createPhotoDirectory(runDir, index, photoInfo)
    runtimeState.currentPhotoDir = photoDir
    runtimeState.controllerTracePath = photoDir .. "\\controller_trace.txt"
    GeminiFiles.writeText(runtimeState.controllerTracePath, "")

    if photoInfo.isVideo then
        GeminiFiles.writeText(photoDir .. "\\skipped.txt", "Video files are not supported by this plugin version.")
        return {
            applied = false,
            skipped = true,
            photoInfo = photoInfo,
            photoDir = photoDir,
        }
    end

    local displayName = photoInfo.fileName or ("Photo " .. tostring(index))
    progressScope:setCaption(string.format("Analyzing %d/%d: %s", index, total, displayName))
    progressScope:setPortionComplete(index - 1, total)

    local currentSettings = GeminiDevelopMapper.extractCurrentSettings(photo:getDevelopSettings() or {})
    local jpegData = requestPreviewThumbnail(photo, options, runtimeState, "initial")
    local attemptIndex = 1
    local reviewDecision = "generated"
    local generationResult
    local normalized
    local applied = false

    while true do
        progressScope:setCaption(string.format(
            "Analyzing %d/%d: %s%s",
            index,
            total,
            displayName,
            attemptIndex > 1 and string.format(" (rerun %d)", attemptIndex - 1) or ""
        ))

        generationResult = generateSuggestion(photo, options, photoInfo, currentSettings, jpegData, attemptIndex, runtimeState)
        normalized = generationResult.normalized
        writeGenerationArtifacts(photoDir, currentSettings, jpegData, generationResult)

        if options.applyMode == "review" then
            local decision = GeminiReviewDialog.show(photo, photoInfo, normalized, attemptIndex, options)
            if decision == "rerun" then
                reviewDecision = "rerun"
                attemptIndex = attemptIndex + 1
            elseif decision == "apply" then
                reviewDecision = "applied"
                applied = applySettingsToPhoto(photo, normalized, runtimeState, options)
                break
            else
                reviewDecision = "skipped"
                break
            end
        elseif options.applyMode == "auto" then
            reviewDecision = "auto_applied"
            applied = applySettingsToPhoto(photo, normalized, runtimeState, options)
            break
        else
            reviewDecision = "generated_only"
            break
        end
    end

    GeminiFiles.writeText(photoDir .. "\\review_decision.txt", reviewDecision)

    progressScope:setPortionComplete(index, total)

    return {
        applied = applied,
        skipped = false,
        photoInfo = photoInfo,
        photoDir = photoDir,
        normalized = normalized,
        attemptCount = attemptIndex,
        reviewDecision = reviewDecision,
    }
end

local function summarizeResults(runDir, results)
    local processed = 0
    local skipped = 0
    local applied = 0
    local failed = 0
    local reviewedAndSkipped = 0
    local reruns = 0

    for _, result in ipairs(results) do
        if result.skipped then
            skipped = skipped + 1
        elseif result.failed then
            failed = failed + 1
        else
            processed = processed + 1
        end
        if result.applied then
            applied = applied + 1
        end
        if result.reviewDecision == "skipped" then
            reviewedAndSkipped = reviewedAndSkipped + 1
        end
        if (result.attemptCount or 1) > 1 then
            reruns = reruns + ((result.attemptCount or 1) - 1)
        end
    end

    local message = string.format(
        "完成。处理 %d 张，失败 %d 张，跳过 %d 张，应用参数 %d 张，审核跳过 %d 张，额外重跑 %d 次。\nJSON 与预览已保存到：\n%s",
        processed,
        failed,
        skipped,
        applied,
        reviewedAndSkipped,
        reruns,
        runDir
    )

    LrDialogs.message("Gemini Develop Assistant", message, "info")
end

function GeminiDevelopAssistant.run()
    LrTasks.startAsyncTask(function()
        local options = GeminiDialog.show()
        if not options then
            return
        end

        local ok, err = LrTasks.pcall(function()
            LrFunctionContext.callWithContext("GeminiDevelopAssistant.run", function(context)
                local progressScope = createProgressScope(context, options)

                local catalog = LrApplication.activeCatalog()
                local originalSelection = GeminiScope.captureSelection(catalog)
                local photos, restoreSelection = GeminiScope.resolve(catalog, options.scope)
                local runDir = GeminiFiles.createRunDirectory()
                local results = {}
                local runtimeState = {
                    originalModule = LrApplicationView.getCurrentModuleName(),
                    currentModule = LrApplicationView.getCurrentModuleName(),
                }

                if #photos == 0 then
                    progressScope:done()
                    LrDialogs.message("Gemini Develop Assistant", "没有可处理的照片。", "warning")
                    pcall(function()
                        GeminiScope.restoreSelection(catalog, originalSelection)
                    end)
                    return
                end

                local processOk, processErr = LrTasks.pcall(function()
                    for index, photo in ipairs(photos) do
                        if progressScope:isCanceled() then
                            break
                        end

                        local singleOk, singleResult = LrTasks.pcall(function()
                            return processSinglePhoto(options, runDir, photo, index, #photos, progressScope, runtimeState)
                        end)

                        if singleOk then
                            results[#results + 1] = singleResult
                        else
                            local photoInfo = buildPhotoInfo(photo)
                            local photoDir = GeminiFiles.createPhotoDirectory(runDir, index, photoInfo)
                            if type(singleResult) == "table" then
                                GeminiFiles.writeText(
                                    photoDir .. "\\error.txt",
                                    Json.encode(extractErrorRecord(singleResult))
                                )
                            else
                                GeminiFiles.writeText(photoDir .. "\\error.txt", tostring(singleResult))
                            end
                            results[#results + 1] = {
                                applied = false,
                                failed = true,
                                skipped = false,
                                photoInfo = photoInfo,
                                photoDir = photoDir,
                            }
                        end
                    end
                end)

                pcall(function()
                    if runtimeState.originalModule and LrApplicationView.getCurrentModuleName() ~= runtimeState.originalModule then
                        LrApplicationView.switchToModule(runtimeState.originalModule)
                    end
                end)
                pcall(function()
                    GeminiScope.restoreSelection(catalog, originalSelection)
                end)
                if restoreSelection then
                    pcall(restoreSelection)
                end

                progressScope:done()

                if not processOk then
                    error(processErr)
                end

                summarizeResults(runDir, results)
            end)
        end)

        if not ok then
            logger:error(err)
            LrDialogs.message("Gemini Develop Assistant", err, "critical")
        end
    end)
end

return GeminiDevelopAssistant
