-- SPDX-License-Identifier: MIT
-- Per-scope compaction policy. A scope is a session's main context or one
-- of its subagents. Pure: callers pass usage and settings, then perform the
-- returned action themselves.
--
-- Phases:
--   idle        armed; a usage at or above the threshold requests compaction
--   pending     a request is queued and waits for CompactionDone
--   compacting  Maki's own automatic compaction is running
--   cooldown    re-arming needs usage below the threshold minus a margin
local M = {}

-- Percentage points below the threshold that usage must reach to re-arm.
-- Without it, a compaction that only just gets under the threshold is
-- followed by another one on the next response.
M.REARM_MARGIN = 5

-- Model responses seen while pending or compacting without CompactionDone,
-- after which the request is treated as unanswered (skipped, empty summary).
M.UNANSWERED_RESPONSES = 3

function M.new_scope()
    return { phase = "idle", responses = 0, percent = nil, failed = false, ours = false }
end

-- Usage worth acting on, or nil when the size or window is unknown.
function M.usage(size, window)
    if type(size) ~= "number" or type(window) ~= "number" then return nil end
    if size ~= size or window ~= window then return nil end
    if size < 0 or window <= 0 or window == math.huge then return nil end
    return { size = size, window = window, percent = size / window * 100 }
end

function M.over(usage, settings)
    return usage ~= nil and usage.percent >= settings.threshold
end

function M.rearms(usage, settings)
    return usage ~= nil and usage.percent < settings.threshold - M.REARM_MARGIN
end

-- Record one model response of the scope. Returns "unanswered" when a
-- pending or running compaction never reported back.
function M.response(scope)
    if scope.phase ~= "pending" and scope.phase ~= "compacting" then return nil end
    scope.responses = scope.responses + 1
    if scope.responses < M.UNANSWERED_RESPONSES then return nil end
    scope.phase = "cooldown"
    scope.responses = 0
    scope.ours = false
    return "unanswered"
end

-- Apply an observed usage. Returns "request" when the caller should ask
-- Maki to compact now.
function M.observe(scope, usage, settings, may_request)
    if not usage then return nil end
    scope.percent = usage.percent
    if not M.over(usage, settings) then
        if scope.phase == "cooldown" and M.rearms(usage, settings) then scope.phase = "idle" end
        scope.failed = false
        return nil
    end
    if scope.phase == "idle" and may_request then return "request" end
    return nil
end

-- Classify a request_compact error by its text.
function M.classify(err)
    local text = string.lower(tostring(err or ""))
    if text:find("nothing", 1, true) or text:find("already compacted", 1, true) then
        return "nothing"
    end
    if text:find("already", 1, true) or text:find("queued", 1, true)
        or text:find("pending", 1, true) or text:find("in progress", 1, true) then
        return "queued"
    end
    return "failed"
end

-- Apply the result of request_compact. Returns "queued" for the plugin's
-- own request, "already" when another request was queued, "nothing" or
-- "failed".
function M.requested(scope, ok, err)
    scope.responses = 0
    if ok then
        scope.phase = "pending"
        scope.ours = true
        return "queued"
    end
    local kind = M.classify(err)
    if kind == "queued" then
        scope.phase = "pending"
        scope.ours = false
        return "already"
    end
    scope.phase = "cooldown"
    scope.ours = false
    scope.failed = kind == "failed"
    return kind
end

function M.auto_compacting(scope)
    scope.responses = 0
    if scope.phase ~= "pending" then scope.phase = "compacting" end
end

-- Apply CompactionDone. Re-arm only when the reported size is clearly below
-- the threshold, so a compaction that cannot shrink the context enough
-- never loops.
function M.compaction_done(scope, before, after, window, settings)
    local ours = scope.phase == "pending" and scope.ours
    local usage = M.usage(after, window)
    scope.responses = 0
    scope.ours = false
    scope.failed = false
    if usage then scope.percent = usage.percent end
    local rearmed = M.rearms(usage, settings)
    scope.phase = rearmed and "idle" or "cooldown"
    return {
        ours = ours,
        before = type(before) == "number" and before or nil,
        after = usage and usage.size or nil,
        percent = usage and usage.percent or nil,
        rearmed = rearmed,
        still_over = M.over(usage, settings),
    }
end

return M
