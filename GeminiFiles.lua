local LrFileUtils = import "LrFileUtils"
local LrPathUtils = import "LrPathUtils"

local GeminiFiles = {}

local function sanitize(value)
    value = tostring(value or "unknown")
    value = value:gsub("[\\/:*?\"<>|]", "_")
    value = value:gsub("%s+", "_")
    value = value:gsub("_+", "_")
    return value
end

function GeminiFiles.ensureDirectory(path)
    local success = LrFileUtils.createAllDirectories(path)
    if not success then
        error("Unable to create directory: " .. tostring(path))
    end
    return path
end

function GeminiFiles.writeText(path, contents)
    local file, openError = io.open(path, "wb")
    if not file then
        error("Unable to open file for writing: " .. tostring(openError))
    end
    local ok, writeError = file:write(contents)
    file:close()
    if not ok then
        error("Unable to write file: " .. tostring(writeError))
    end
end

function GeminiFiles.writeBinary(path, contents)
    GeminiFiles.writeText(path, contents)
end

function GeminiFiles.appendText(path, contents)
    local file, openError = io.open(path, "ab")
    if not file then
        error("Unable to open file for appending: " .. tostring(openError))
    end
    local ok, writeError = file:write(contents)
    file:close()
    if not ok then
        error("Unable to append file: " .. tostring(writeError))
    end
end

function GeminiFiles.createRunDirectory()
    local root = LrPathUtils.child(LrPathUtils.getStandardFilePath("temp"), "GeminiDevelopAssistant")
    GeminiFiles.ensureDirectory(root)

    local stamp = os.date("%Y%m%d-%H%M%S")
    local runDir = LrPathUtils.child(root, stamp)
    local suffix = 2
    while LrFileUtils.exists(runDir) do
        runDir = LrPathUtils.child(root, string.format("%s-%d", stamp, suffix))
        suffix = suffix + 1
    end
    GeminiFiles.ensureDirectory(runDir)
    return runDir
end

function GeminiFiles.createPhotoDirectory(runDir, index, photoInfo)
    local folderName = string.format(
        "%03d_%s_%s",
        index,
        sanitize(photoInfo.fileName or "photo"),
        sanitize(photoInfo.uuid or photoInfo.localIdentifier or index)
    )
    local photoDir = LrPathUtils.child(runDir, folderName)
    GeminiFiles.ensureDirectory(photoDir)
    return photoDir
end

return GeminiFiles
