local Json = {}

Json.null = {}

local function isArray(value)
    if type(value) ~= "table" then
        return false
    end

    local maxIndex = 0
    local count = 0

    for key, _ in pairs(value) do
        if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then
            return false
        end
        if key > maxIndex then
            maxIndex = key
        end
        count = count + 1
    end

    return maxIndex == count
end

local function encodeString(value)
    local replacements = {
        ["\\"] = "\\\\",
        ["\""] = "\\\"",
        ["\b"] = "\\b",
        ["\f"] = "\\f",
        ["\n"] = "\\n",
        ["\r"] = "\\r",
        ["\t"] = "\\t",
    }

    return "\"" .. value:gsub("[%z\1-\31\\\"]", function(char)
        return replacements[char] or string.format("\\u%04X", char:byte())
    end) .. "\""
end

local function encodeValue(value)
    local valueType = type(value)

    if value == Json.null then
        return "null"
    elseif valueType == "nil" then
        return "null"
    elseif valueType == "boolean" then
        return value and "true" or "false"
    elseif valueType == "number" then
        if value ~= value or value == math.huge or value == -math.huge then
            error("Cannot encode non-finite number as JSON")
        end
        return tostring(value)
    elseif valueType == "string" then
        return encodeString(value)
    elseif valueType == "table" then
        local parts = {}
        if isArray(value) then
            for index = 1, #value do
                parts[#parts + 1] = encodeValue(value[index])
            end
            return "[" .. table.concat(parts, ",") .. "]"
        end

        for key, item in pairs(value) do
            if type(key) ~= "string" then
                error("JSON object keys must be strings")
            end
            parts[#parts + 1] = encodeString(key) .. ":" .. encodeValue(item)
        end
        table.sort(parts)
        return "{" .. table.concat(parts, ",") .. "}"
    end

    error("Unsupported JSON value type: " .. valueType)
end

function Json.encode(value)
    return encodeValue(value)
end

local Parser = {}
Parser.__index = Parser

function Parser:new(text)
    return setmetatable({
        text = text,
        pos = 1,
        len = #text,
    }, self)
end

function Parser:peek()
    return self.text:sub(self.pos, self.pos)
end

function Parser:next()
    local char = self.text:sub(self.pos, self.pos)
    self.pos = self.pos + 1
    return char
end

function Parser:error(message)
    error(string.format("JSON parse error at position %d: %s", self.pos, message))
end

function Parser:skipWhitespace()
    while self.pos <= self.len do
        local char = self:peek()
        if char == " " or char == "\n" or char == "\r" or char == "\t" then
            self.pos = self.pos + 1
        else
            break
        end
    end
end

local function codepointToUtf8(codepoint)
    if codepoint <= 0x7F then
        return string.char(codepoint)
    elseif codepoint <= 0x7FF then
        local b1 = 0xC0 + math.floor(codepoint / 0x40)
        local b2 = 0x80 + (codepoint % 0x40)
        return string.char(b1, b2)
    elseif codepoint <= 0xFFFF then
        local b1 = 0xE0 + math.floor(codepoint / 0x1000)
        local b2 = 0x80 + (math.floor(codepoint / 0x40) % 0x40)
        local b3 = 0x80 + (codepoint % 0x40)
        return string.char(b1, b2, b3)
    end

    local b1 = 0xF0 + math.floor(codepoint / 0x40000)
    local b2 = 0x80 + (math.floor(codepoint / 0x1000) % 0x40)
    local b3 = 0x80 + (math.floor(codepoint / 0x40) % 0x40)
    local b4 = 0x80 + (codepoint % 0x40)
    return string.char(b1, b2, b3, b4)
end

function Parser:parseUnicodeEscape()
    local hex = self.text:sub(self.pos, self.pos + 3)
    if #hex < 4 or not hex:match("^[0-9A-Fa-f]+$") then
        self:error("Invalid unicode escape")
    end

    self.pos = self.pos + 4
    local codepoint = tonumber(hex, 16)

    if codepoint >= 0xD800 and codepoint <= 0xDBFF then
        if self.text:sub(self.pos, self.pos + 1) ~= "\\u" then
            self:error("Invalid unicode surrogate pair")
        end
        self.pos = self.pos + 2
        local lowHex = self.text:sub(self.pos, self.pos + 3)
        if #lowHex < 4 or not lowHex:match("^[0-9A-Fa-f]+$") then
            self:error("Invalid unicode surrogate pair")
        end
        self.pos = self.pos + 4
        local low = tonumber(lowHex, 16)
        if low < 0xDC00 or low > 0xDFFF then
            self:error("Invalid unicode surrogate pair")
        end
        codepoint = 0x10000 + ((codepoint - 0xD800) * 0x400) + (low - 0xDC00)
    end

    return codepointToUtf8(codepoint)
end

function Parser:parseString()
    if self:next() ~= "\"" then
        self:error("Expected string opening quote")
    end

    local buffer = {}

    while self.pos <= self.len do
        local char = self:next()
        if char == "\"" then
            return table.concat(buffer)
        elseif char == "\\" then
            local escaped = self:next()
            if escaped == "\"" or escaped == "\\" or escaped == "/" then
                buffer[#buffer + 1] = escaped
            elseif escaped == "b" then
                buffer[#buffer + 1] = "\b"
            elseif escaped == "f" then
                buffer[#buffer + 1] = "\f"
            elseif escaped == "n" then
                buffer[#buffer + 1] = "\n"
            elseif escaped == "r" then
                buffer[#buffer + 1] = "\r"
            elseif escaped == "t" then
                buffer[#buffer + 1] = "\t"
            elseif escaped == "u" then
                buffer[#buffer + 1] = self:parseUnicodeEscape()
            else
                self:error("Invalid escape sequence")
            end
        else
            buffer[#buffer + 1] = char
        end
    end

    self:error("Unterminated string")
end

function Parser:parseNumber()
    local fragment = self.text:sub(self.pos)
    local match = fragment:match("^%-?%d+%.?%d*[eE]?[+-]?%d*")

    if not match or match == "" then
        self:error("Invalid number")
    end

    self.pos = self.pos + #match
    local numericValue = tonumber(match)
    if numericValue == nil then
        self:error("Invalid number")
    end
    return numericValue
end

function Parser:parseLiteral(literal, value)
    if self.text:sub(self.pos, self.pos + #literal - 1) ~= literal then
        self:error("Expected literal " .. literal)
    end
    self.pos = self.pos + #literal
    return value
end

function Parser:parseArray()
    self:next()
    self:skipWhitespace()

    local array = {}
    if self:peek() == "]" then
        self:next()
        return array
    end

    while true do
        array[#array + 1] = self:parseValue()
        self:skipWhitespace()

        local char = self:next()
        if char == "]" then
            return array
        elseif char ~= "," then
            self:error("Expected ',' or ']' in array")
        end
        self:skipWhitespace()
    end
end

function Parser:parseObject()
    self:next()
    self:skipWhitespace()

    local object = {}
    if self:peek() == "}" then
        self:next()
        return object
    end

    while true do
        if self:peek() ~= "\"" then
            self:error("Expected string key")
        end
        local key = self:parseString()
        self:skipWhitespace()
        if self:next() ~= ":" then
            self:error("Expected ':' after object key")
        end
        self:skipWhitespace()
        object[key] = self:parseValue()
        self:skipWhitespace()

        local char = self:next()
        if char == "}" then
            return object
        elseif char ~= "," then
            self:error("Expected ',' or '}' in object")
        end
        self:skipWhitespace()
    end
end

function Parser:parseValue()
    self:skipWhitespace()
    local char = self:peek()

    if char == "\"" then
        return self:parseString()
    elseif char == "{" then
        return self:parseObject()
    elseif char == "[" then
        return self:parseArray()
    elseif char == "t" then
        return self:parseLiteral("true", true)
    elseif char == "f" then
        return self:parseLiteral("false", false)
    elseif char == "n" then
        return self:parseLiteral("null", Json.null)
    elseif char == "-" or char:match("%d") then
        return self:parseNumber()
    end

    self:error("Unexpected token")
end

function Json.decode(text)
    local parser = Parser:new(text)
    local value = parser:parseValue()
    parser:skipWhitespace()
    if parser.pos <= parser.len then
        parser:error("Trailing content")
    end
    return value
end

return Json
