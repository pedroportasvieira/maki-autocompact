-- SPDX-License-Identifier: MIT
-- Gated host calls raise when a permission is missing, and UI calls can
-- raise while the host tears down. Turn both into (nil, err) returns.
local M = {}

function M.call(fn, ...)
    if type(fn) ~= "function" then return nil, "host function unavailable" end
    local ok, value, err = pcall(fn, ...)
    if not ok then return nil, tostring(value) end
    return value, err
end

-- For calls that return nothing: true on success, or nil and the error.
function M.run(fn, ...)
    if type(fn) ~= "function" then return nil, "host function unavailable" end
    local ok, err = pcall(fn, ...)
    if not ok then return nil, tostring(err) end
    return true
end

return M
