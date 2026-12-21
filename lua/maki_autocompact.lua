-- SPDX-License-Identifier: MIT
local Commands = require("maki_autocompact.commands")
local Controller = require("maki_autocompact.controller")

local M = {}

local HANDLERS = {
    { "TurnComplete", "on_turn_complete" },
    { "ToolStart", "on_tool_start" },
    { "SessionStatusChanged", "on_session_status" },
    { "TurnEnd", "on_turn_end" },
    { "AutoCompacting", "on_auto_compacting" },
    { "CompactionDone", "on_compaction_done" },
    { "TaskStatusChanged", "on_task_status" },
    { "SessionReset", "on_session_gone" },
    { "SessionEnd", "on_session_gone" },
}

local controllers = setmetatable({}, { __mode = "k" })

-- Register the autocmds and the command once per host. `host` defaults to
-- the global `maki`; tests pass a fake.
function M.setup(host)
    host = host or maki
    if controllers[host] then return controllers[host] end
    local controller = Controller.new(host)

    local function guarded(method)
        return function(ev)
            local ok, err = pcall(controller[method], controller, ev)
            if not ok then controller:log("error", method .. ": " .. tostring(err)) end
        end
    end

    for _, entry in ipairs(HANDLERS) do
        host.api.create_autocmd(entry[1], { callback = guarded(entry[2]) })
    end
    host.api.register_command({
        name = Commands.NAME,
        description = Commands.DESCRIPTION,
        nargs = "*",
        handler = function(command)
            local ok, err = pcall(Commands.run, controller, command)
            if not ok then controller:notify("command failed: " .. tostring(err), "error") end
        end,
    })
    controllers[host] = controller
    return controller
end

return M
