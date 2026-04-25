local LrSelection = import "LrSelection"

local GeminiScope = {}

local function dedupe(photos)
    local unique = {}
    local seen = {}

    for _, photo in ipairs(photos or {}) do
        if photo and not seen[photo.localIdentifier] then
            seen[photo.localIdentifier] = true
            unique[#unique + 1] = photo
        end
    end

    return unique
end

local function captureSelection(catalog)
    local activePhoto = catalog:getTargetPhoto()
    local targetPhotos = dedupe(catalog:getTargetPhotos())
    local otherPhotos = {}

    for _, photo in ipairs(targetPhotos) do
        if not activePhoto or photo.localIdentifier ~= activePhoto.localIdentifier then
            otherPhotos[#otherPhotos + 1] = photo
        end
    end

    return {
        activePhoto = activePhoto,
        otherPhotos = otherPhotos,
    }
end

local function restoreSelection(catalog, snapshot)
    if snapshot.activePhoto then
        catalog:setSelectedPhotos(snapshot.activePhoto, snapshot.otherPhotos)
    else
        LrSelection.selectNone()
    end
end

GeminiScope.captureSelection = captureSelection
GeminiScope.restoreSelection = restoreSelection

function GeminiScope.resolve(catalog, scope)
    if scope == "active" then
        local activePhoto = catalog:getTargetPhoto()
        return activePhoto and { activePhoto } or {}, nil
    elseif scope == "selected" then
        return dedupe(catalog:getTargetPhotos()), nil
    elseif scope == "visible" then
        local snapshot = captureSelection(catalog)
        LrSelection.selectAll()
        local visiblePhotos = dedupe(catalog:getTargetPhotos())
        return visiblePhotos, function()
            restoreSelection(catalog, snapshot)
        end
    end

    error("Unsupported scope: " .. tostring(scope))
end

return GeminiScope
