-- SPDX-License-Identifier: MIT
-- Per-session records. A record is replaced when its session resets or
-- ends, so a callback that captured the old record can tell it is stale.
local Policy = require("maki_autocompact.policy")
local M = {}

M.MAIN = "main"

function M.new()
    return { sessions = {} }
end

function M.task_key(id)
    return "task:" .. tostring(id)
end

function M.session(registry, id)
    local record = registry.sessions[id]
    if not record then
        record = { id = id, scopes = {} }
        registry.sessions[id] = record
    end
    return record
end

function M.is_current(registry, id, record)
    return registry.sessions[id] == record
end

function M.scope(record, key)
    local scope = record.scopes[key]
    if not scope then
        scope = Policy.new_scope()
        record.scopes[key] = scope
    end
    return scope
end

function M.find_scope(record, key)
    return record and record.scopes[key] or nil
end

function M.forget_scope(record, key)
    if record then record.scopes[key] = nil end
end

function M.forget(registry, id)
    registry.sessions[id] = nil
end

return M
