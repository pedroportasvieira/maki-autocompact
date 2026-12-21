-- SPDX-License-Identifier: MIT
-- Status bar segment for the main context of each session. Text is derived
-- purely from the scope; writes are de-duplicated per session.
local Safe = require("maki_autocompact.safe")
local M = {}

M.SEGMENT = "autocompact"
local FALLBACK_STYLE = "status_dim"

local function percent(value)
    return string.format("%d%%", math.floor(value))
end

function M.tokens(n)
    if type(n) ~= "number" then return "?" end
    if n >= 1000000 then return string.format("%.1fM", n / 1000000) end
    if n >= 1000 then return string.format("%dk", math.floor(n / 1000 + 0.5)) end
    return string.format("%d", math.floor(n))
end

-- Returns text and style, or nil when nothing should be shown.
function M.describe(scope, settings)
    if not scope or not settings.enabled then return nil end
    local shown = scope.percent and ("ctx " .. percent(scope.percent)) or "ctx"
    if scope.phase == "pending" then return shown .. " · compact queued", "warning" end
    if scope.phase == "compacting" then return shown .. " · compacting", "warning" end
    if scope.failed then return shown .. " · compact failed", "error" end
    if scope.percent and scope.percent >= settings.threshold then
        return shown .. " ≥ " .. percent(settings.threshold), "warning"
    end
    return nil
end

function M.new()
    return { shown = {}, styles = {} }
end

local function style_for(host, cache, style)
    if cache.styles[style] == nil then
        local found = host.ui and Safe.call(host.ui.theme_style, style)
        cache.styles[style] = found and style or FALLBACK_STYLE
    end
    return cache.styles[style]
end

function M.render(host, cache, session_id, text, style)
    if not host.ui then return end
    if not text then
        if cache.shown[session_id] == nil then return end
        cache.shown[session_id] = nil
        Safe.run(host.ui.status_segment, { id = M.SEGMENT, session = session_id, remove = true })
        return
    end
    local resolved = style_for(host, cache, style or FALLBACK_STYLE)
    local key = resolved .. "\0" .. text
    if cache.shown[session_id] == key then return end
    local ok = Safe.run(host.ui.status_segment, {
        id = M.SEGMENT, session = session_id, text = text, style = resolved,
    })
    -- Retry on the next change when the host refused the segment.
    cache.shown[session_id] = ok and key or nil
end

function M.clear(host, cache, session_id)
    M.render(host, cache, session_id, nil)
end

function M.clear_all(host, cache)
    cache.shown = {}
    if host.ui then Safe.run(host.ui.status_segment, nil) end
end

return M
