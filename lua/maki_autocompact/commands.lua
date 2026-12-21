-- SPDX-License-Identifier: MIT
-- /compact-threshold [<n> | reset | on | off]
local Config = require("maki_autocompact.config")
local Safe = require("maki_autocompact.safe")
local Settings = require("maki_autocompact.settings")
local Status = require("maki_autocompact.status")

local M = {}

M.NAME = "/compact-threshold"
M.USAGE = string.format("Usage: %s [%d-%d | reset | on | off]", M.NAME,
    Config.MIN_THRESHOLD, Config.MAX_THRESHOLD)
M.DESCRIPTION = string.format("Show or set the auto-compaction threshold (%d-%d%% | reset | on | off)",
    Config.MIN_THRESHOLD, Config.MAX_THRESHOLD)

-- Pure: words to an action table, or nil and an error.
function M.parse(fargs)
    fargs = fargs or {}
    if #fargs == 0 then return { action = "show" } end
    if #fargs > 1 then return nil, "expected at most one argument" end
    local word = string.lower(fargs[1])
    if word == "reset" or word == "on" or word == "off" then return { action = word } end
    local value, err = Config.parse_threshold(word)
    if not value then return nil, err end
    return { action = "set", value = value }
end

local function describe(controller)
    local settings = controller.settings
    local parts = {
        settings.enabled and "on" or "off",
        string.format("threshold %d%% (%d-%d)", settings.threshold, Config.MIN_THRESHOLD, Config.MAX_THRESHOLD),
        "subagents " .. (settings.subagents and "on" or "off"),
        "instructions " .. (settings.instructions ~= "" and "custom" or "none"),
    }
    local session_id = Safe.call(controller.host.session.current)
    local usage = type(session_id) == "string" and controller:read_usage(session_id) or nil
    if usage then
        parts[#parts + 1] = string.format("context %d%% of %s", math.floor(usage.percent),
            Status.tokens(usage.window))
    else
        parts[#parts + 1] = "context unknown"
    end
    if controller.settings_error then parts[#parts + 1] = "settings file invalid, see log" end
    return table.concat(parts, " · ")
end

local function save(controller, patch, message)
    local settings, err = Settings.update(controller.host, patch)
    if not settings then
        controller:notify("could not save settings: " .. tostring(err), "error")
        return false
    end
    controller.settings = settings
    controller.settings_error = nil
    controller:refresh_focused()
    controller:notify(message(settings), "info")
    return true
end

function M.run(controller, command)
    local parsed, err = M.parse(command and command.fargs)
    if not parsed then
        controller:notify(err .. ". " .. M.USAGE, "warn")
        return false
    end
    if parsed.action == "show" then
        controller:load_settings()
        controller:notify(describe(controller), "info")
        return true
    end
    if parsed.action == "set" then
        return save(controller, { threshold = parsed.value }, function(settings)
            return string.format("auto-compaction threshold set to %d%%", settings.threshold)
        end)
    end
    if parsed.action == "reset" then
        return save(controller, { threshold = Settings.REMOVE }, function(settings)
            return string.format("auto-compaction threshold reset to %d%% (default)", settings.threshold)
        end)
    end
    local enabled = parsed.action == "on"
    local saved = save(controller, { enabled = enabled }, function()
        return enabled and "auto-compaction on" or "auto-compaction off; queued requests still run"
    end)
    if saved and not enabled then Status.clear_all(controller.host, controller.status) end
    return saved
end

return M
