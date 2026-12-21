-- SPDX-License-Identifier: MIT
-- Settings storage in the plugin's own directory under Maki's state
-- directory. Never touches Maki's configuration files.
local Config = require("maki_autocompact.config")
local Safe = require("maki_autocompact.safe")
local M = {}

M.DIR = "maki-autocompact"
M.FILE = "settings.json"
M.MAX_BYTES = 65536
-- Patch value that deletes a key, restoring its default.
M.REMOVE = setmetatable({}, { __tostring = function() return "<remove>" end })

function M.path(host)
    local state, err = Safe.call(host.env.state_dir)
    if type(state) ~= "string" or state == "" then
        return nil, "Maki state directory unavailable" .. (err and (": " .. err) or "")
    end
    local dir = host.fs.joinpath(state, M.DIR)
    return host.fs.joinpath(dir, M.FILE), dir
end

-- Returns the decoded object ({} when the file is missing), or nil and an
-- error. The path and directory follow on success.
local function read_raw(host)
    local path, dir = M.path(host)
    if not path then return nil, dir end
    local meta, meta_err = Safe.call(host.fs.metadata, path)
    if meta_err then return nil, path .. ": " .. meta_err end
    if not meta then return {}, nil, path, dir end
    if not meta.is_file or type(meta.size) ~= "number" or meta.size > M.MAX_BYTES then
        return nil, path .. ": expected a regular file of at most 64 KiB"
    end
    local text, read_err = Safe.call(host.fs.read, path)
    if type(text) ~= "string" then
        return nil, path .. ": " .. tostring(read_err or "cannot read settings")
    end
    local value, decode_err = Safe.call(host.json.decode, text)
    if decode_err or type(value) ~= "table" then
        return nil, path .. ": settings must be a JSON object"
    end
    return value, nil, path, dir
end

-- Effective settings (defaults merged), or nil and an error.
function M.load(host)
    local raw, err, path = read_raw(host)
    if not raw then return nil, err end
    local settings, invalid = Config.validate(raw)
    if not settings then return nil, path .. ": " .. invalid end
    return settings
end

-- Reload, merge the patch over the existing keys, validate and replace the
-- file atomically. An invalid existing file is never overwritten. Atomic
-- replacement prevents partial files, not concurrent-writer races.
function M.update(host, patch)
    local raw, err, path, dir = read_raw(host)
    if not raw then return nil, err end
    local _, invalid = Config.validate(raw)
    if invalid then return nil, path .. ": " .. invalid end
    -- Copy into a plain table so a decoded empty array cannot stay an array.
    local merged = {}
    for key, value in pairs(raw) do merged[key] = value end
    for key, value in pairs(patch) do
        if value == M.REMOVE then merged[key] = nil else merged[key] = value end
    end
    local settings, merged_err = Config.validate(merged)
    if not settings then return nil, merged_err end
    local text, encode_err = "{}", nil
    if next(merged) ~= nil then text, encode_err = Safe.call(host.json.encode, merged) end
    if type(text) ~= "string" or #text > M.MAX_BYTES then
        return nil, "cannot encode settings: " .. tostring(encode_err or "too large")
    end
    local meta, meta_err = Safe.call(host.fs.metadata, dir)
    if meta_err then return nil, dir .. ": " .. meta_err end
    if not meta then
        local made, mkdir_err = Safe.call(host.fs.mkdir, dir, { parents = true })
        if not made then return nil, dir .. ": " .. tostring(mkdir_err or "cannot create directory") end
    elseif not meta.is_dir then
        return nil, dir .. ": not a directory"
    end
    local written, write_err = Safe.call(host.fs.atomic_write, path, text .. "\n")
    if not written then return nil, path .. ": " .. tostring(write_err or "cannot write settings") end
    return settings
end

return M
