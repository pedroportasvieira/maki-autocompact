-- SPDX-License-Identifier: MIT
-- Event handlers: read usage, apply the policy, request compaction and
-- report. Host-specific; the decisions themselves live in policy.lua.
local Config = require("maki_autocompact.config")
local Policy = require("maki_autocompact.policy")
local Safe = require("maki_autocompact.safe")
local Settings = require("maki_autocompact.settings")
local State = require("maki_autocompact.state")
local Status = require("maki_autocompact.status")

local M = {}
M.__index = M

local NAME = "maki-autocompact"
local ENDED = { done = true, error = true, cancelled = true }
local WORKING = "working"

function M.new(host)
    return setmetatable({
        host = host,
        registry = State.new(),
        status = Status.new(),
        settings = Config.defaults(),
        settings_error = nil,
    }, M)
end

function M:log(level, message)
    local log = self.host.log
    if log and log[level] then Safe.run(log[level], NAME .. ": " .. message) end
end

function M:notify(message, level)
    if not Safe.run(self.host.notify, message, level, { title = NAME }) then
        self:log(level == "error" and "error" or "warn", message)
    end
end

-- Re-read the settings file on every check. An invalid file keeps the last
-- valid settings and warns once per distinct problem.
function M:load_settings()
    local settings, err = Settings.load(self.host)
    if settings then
        self.settings = settings
        self.settings_error = nil
    elseif err ~= self.settings_error then
        self.settings_error = err
        self:notify("ignoring invalid settings (" .. err .. "); using the last valid settings", "warn")
    end
    return self.settings
end

function M:read_usage(session_id)
    local snapshot = Safe.call(self.host.session.read, { session = session_id })
    if type(snapshot) ~= "table" then return nil end
    return Policy.usage(snapshot.context_size, snapshot.context_window)
end

function M:refresh_status(session_id, scope, settings)
    local text, style = Status.describe(scope, settings)
    Status.render(self.host, self.status, session_id, text, style)
end

function M:request(session_id, record, scope, task, settings)
    local opts = { session = session_id, task = task }
    if settings.instructions ~= "" then opts.instructions = settings.instructions end
    local ok, err = Safe.call(self.host.session.request_compact, opts)
    if not State.is_current(self.registry, session_id, record) then return end
    local where = task and ("subagent " .. tostring(task) .. " of session " .. session_id)
        or ("session " .. session_id)
    local at = string.format("%d%%", math.floor(scope.percent or 0))
    local result = Policy.requested(scope, ok, err)
    if result == "queued" then
        self:log("info", "requested compaction of " .. where .. " at " .. at)
    elseif result == "already" then
        self:log("info", "compaction already queued for " .. where)
    elseif result == "nothing" then
        self:log("info", "nothing to compact in " .. where .. ": " .. tostring(err))
    else
        self:notify("compaction request failed for " .. where .. " (" .. tostring(err)
            .. "). The run continues; Maki's built-in compaction stays active.", "warn")
    end
end

-- Shared check. `usage` may be a function so the session snapshot is only
-- read once the settings are known to need it.
function M:check(session_id, task, usage, may_request, is_response)
    if type(session_id) ~= "string" then return end
    local record = State.session(self.registry, session_id)
    local settings = self:load_settings()
    if not State.is_current(self.registry, session_id, record) then return end
    if task ~= nil and not settings.subagents then return end
    local key = task ~= nil and State.task_key(task) or State.MAIN
    local scope = State.scope(record, key)
    if not settings.enabled then
        if task == nil then Status.clear(self.host, self.status, session_id) end
        return
    end
    if is_response and Policy.response(scope) == "unanswered" then
        self:log("info", "no CompactionDone after the request; waiting for usage to drop below the threshold")
    end
    if type(usage) == "function" then
        usage = usage()
        if not State.is_current(self.registry, session_id, record) then return end
    end
    if Policy.observe(scope, usage, settings, may_request) == "request" then
        self:request(session_id, record, scope, task, settings)
        if not State.is_current(self.registry, session_id, record) then return end
    end
    if task == nil then self:refresh_status(session_id, scope, settings) end
end

function M:on_turn_complete(ev)
    local data = ev.data or {}
    self:check(data.session_id, data.id, Policy.usage(data.context_size, data.context_window), true, true)
end

-- Snapshot check for events that carry no sizes. Only metadata events are
-- used, so Maki has no conversation content to withhold and warn about.
function M:check_snapshot(session_id)
    self:check(session_id, nil, function() return self:read_usage(session_id) end, true, false)
end

function M:on_tool_start(ev)
    local data = ev.data or {}
    self:check_snapshot(data.session_id)
end

-- Preflight when a session starts working on a prompt.
function M:on_session_status(ev)
    local data = ev.data or {}
    if data.status ~= WORKING then return end
    self:check_snapshot(data.session_id)
end

function M:on_turn_end(ev)
    local data = ev.data or {}
    self:check(data.session_id, nil, Policy.usage(data.context_size, data.context_window), false, false)
end

function M:on_auto_compacting(ev)
    local data = ev.data or {}
    if type(data.session_id) ~= "string" then return end
    local scope = State.scope(State.session(self.registry, data.session_id), State.MAIN)
    Policy.auto_compacting(scope)
    local usage = Policy.usage(data.context_size, data.context_window)
    if usage then scope.percent = usage.percent end
    self:refresh_status(data.session_id, scope, self.settings)
end

function M:on_compaction_done(ev)
    local data = ev.data or {}
    local session_id = data.session_id
    if type(session_id) ~= "string" then return end
    local record = self.registry.sessions[session_id]
    if not record then return end
    local key = data.id ~= nil and State.task_key(data.id) or State.MAIN
    local scope = State.find_scope(record, key)
    if not scope then return end
    local settings = self:load_settings()
    if not State.is_current(self.registry, session_id, record) then return end
    local report = Policy.compaction_done(scope, data.context_size_before,
        data.context_size_after, data.context_window, settings)
    if report.ours then
        local drop = report.before and (Status.tokens(report.before) .. " → ") or ""
        self:notify("compacted " .. drop .. Status.tokens(report.after) .. " tokens", "info")
    end
    if report.percent and not report.rearmed then
        local message = string.format("context at %d%% after compaction; auto-compaction re-arms below %d%%",
            math.floor(report.percent), settings.threshold - Policy.REARM_MARGIN)
        if report.still_over and report.ours and settings.enabled then
            self:notify(message, "warn")
        else
            self:log("info", message)
        end
    end
    if key == State.MAIN then self:refresh_status(session_id, scope, settings) end
end

function M:on_task_status(ev)
    local data = ev.data or {}
    if data.id == nil or not ENDED[data.status] then return end
    local record = type(data.session_id) == "string" and self.registry.sessions[data.session_id]
    State.forget_scope(record or nil, State.task_key(data.id))
end

function M:on_session_gone(ev)
    local data = ev.data or {}
    if type(data.session_id) ~= "string" then return end
    State.forget(self.registry, data.session_id)
    Status.clear(self.host, self.status, data.session_id)
end

-- Refresh the focused session's status without requesting, after a
-- settings change from the command.
function M:refresh_focused()
    local session_id = Safe.call(self.host.session.current)
    if type(session_id) ~= "string" then return end
    local record = State.session(self.registry, session_id)
    local scope = State.scope(record, State.MAIN)
    if not self.settings.enabled then
        Status.clear(self.host, self.status, session_id)
        return
    end
    Policy.observe(scope, self:read_usage(session_id), self.settings, false)
    self:refresh_status(session_id, scope, self.settings)
end

return M
