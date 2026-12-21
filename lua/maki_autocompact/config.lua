-- SPDX-License-Identifier: MIT
-- Settings contract: defaults, bounds and validation. No host calls.
local M = {}

M.DEFAULT_THRESHOLD = 78
-- Below 20 the compacted context (system prompt, tools, summary) sits too
-- close to the threshold even in large windows. Pi uses 30.
M.MIN_THRESHOLD = 20
-- 99 and 100 leave no room for the compaction itself.
M.MAX_THRESHOLD = 98
M.MAX_INSTRUCTIONS = 4096

local TYPES = {
    threshold = "number",
    enabled = "boolean",
    subagents = "boolean",
    instructions = "string",
}

function M.defaults()
    return {
        threshold = M.DEFAULT_THRESHOLD,
        enabled = true,
        subagents = false,
        instructions = "",
    }
end

function M.valid_threshold(value)
    return type(value) == "number" and value == math.floor(value)
        and value >= M.MIN_THRESHOLD and value <= M.MAX_THRESHOLD
end

-- Validate a decoded settings object and merge it over the defaults.
-- Unknown keys are allowed and ignored here; storage preserves them.
function M.validate(raw)
    if type(raw) ~= "table" then return nil, "settings must be a JSON object" end
    local settings = M.defaults()
    for key, value in pairs(raw) do
        if type(key) ~= "string" then return nil, "settings must be a JSON object" end
        local expected = TYPES[key]
        if expected then
            if type(value) ~= expected then
                return nil, key .. " must be a " .. expected
            end
            if key == "threshold" and not M.valid_threshold(value) then
                return nil, string.format("threshold must be an integer from %d to %d",
                    M.MIN_THRESHOLD, M.MAX_THRESHOLD)
            end
            if key == "instructions" and #value > M.MAX_INSTRUCTIONS then
                return nil, string.format("instructions must be at most %d bytes", M.MAX_INSTRUCTIONS)
            end
            settings[key] = value
        end
    end
    return settings
end

-- "60" or "60%". Returns the integer, or nil and a usage error.
function M.parse_threshold(text)
    if type(text) ~= "string" then return nil, "missing threshold" end
    local digits = text:match("^(%d+)%%?$")
    local value = digits and tonumber(digits)
    if not value or not M.valid_threshold(value) then
        return nil, string.format("threshold must be an integer from %d to %d",
            M.MIN_THRESHOLD, M.MAX_THRESHOLD)
    end
    return value
end

return M
