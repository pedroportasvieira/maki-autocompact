-- SPDX-License-Identifier: MIT
-- Fake-host tests. They exercise the plugin's own logic against a fake
-- Maki host, not native Maki execution.
package.path = "lua/?.lua;lua/?/init.lua;" .. package.path
local Config = require("maki_autocompact.config")
local Policy = require("maki_autocompact.policy")
local Settings = require("maki_autocompact.settings")
local Status = require("maki_autocompact.status")
local Commands = require("maki_autocompact.commands")
local Controller = require("maki_autocompact.controller")
local Plugin = require("maki_autocompact")

local passed, failed = 0, 0
local function equal(a, b, label)
    if a ~= b then
        error((label and (label .. ": ") or "") .. "expected " .. tostring(b) .. ", got " .. tostring(a), 2)
    end
end
local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then passed = passed + 1; print("PASS " .. name)
    else failed = failed + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
end

-- Minimal JSON for the fake host: objects, arrays, strings, numbers,
-- booleans and null. Keys are encoded in sorted order.
local NULL = setmetatable({}, { __tostring = function() return "null" end })
local ARRAY = {}
local json = {}
function json.encode(value)
    local kind = type(value)
    if value == NULL or value == nil then return "null" end
    if kind == "boolean" or kind == "number" then return tostring(value) end
    if kind == "string" then
        return '"' .. value:gsub('[%c"\\]', function(c)
            return string.format("\\u%04x", c:byte())
        end) .. '"'
    end
    if kind ~= "table" then return nil, "cannot encode " .. kind end
    local parts = {}
    if getmetatable(value) == ARRAY then
        for i = 1, #value do parts[i] = json.encode(value[i]) end
        return "[" .. table.concat(parts, ",") .. "]"
    end
    local keys = {}
    for key in pairs(value) do keys[#keys + 1] = tostring(key) end
    table.sort(keys)
    for _, key in ipairs(keys) do parts[#parts + 1] = json.encode(key) .. ":" .. json.encode(value[key]) end
    return "{" .. table.concat(parts, ",") .. "}"
end
function json.decode(text)
    local pos = 1
    local function space() pos = text:find("[^ \t\r\n]", pos) or #text + 1 end
    local value
    local function fail() error("invalid JSON at " .. pos, 0) end
    local function str()
        local out, i = {}, pos + 1
        while true do
            local c = text:sub(i, i)
            if c == "" then fail() end
            if c == '"' then pos = i + 1; return table.concat(out) end
            if c == "\\" then
                local e = text:sub(i + 1, i + 1)
                if e == "u" then out[#out + 1] = string.char(tonumber(text:sub(i + 2, i + 5), 16)); i = i + 6
                else out[#out + 1] = ({ n = "\n", t = "\t", r = "\r" })[e] or e; i = i + 2 end
            else out[#out + 1] = c; i = i + 1 end
        end
    end
    function value()
        space()
        local c = text:sub(pos, pos)
        if c == "{" then
            local obj = {}; pos = pos + 1; space()
            if text:sub(pos, pos) == "}" then pos = pos + 1; return obj end
            while true do
                space(); if text:sub(pos, pos) ~= '"' then fail() end
                local key = str(); space()
                if text:sub(pos, pos) ~= ":" then fail() end
                pos = pos + 1; obj[key] = value(); space()
                local d = text:sub(pos, pos); pos = pos + 1
                if d == "}" then return obj elseif d ~= "," then fail() end
            end
        elseif c == "[" then
            local arr = setmetatable({}, ARRAY); pos = pos + 1; space()
            if text:sub(pos, pos) == "]" then pos = pos + 1; return arr end
            while true do
                arr[#arr + 1] = value(); space()
                local d = text:sub(pos, pos); pos = pos + 1
                if d == "]" then return arr elseif d ~= "," then fail() end
            end
        elseif c == '"' then return str()
        elseif text:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
        elseif text:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
        elseif text:sub(pos, pos + 3) == "null" then pos = pos + 4; return NULL end
        local number = text:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
        if not number or number == "" then fail() end
        pos = pos + #number
        return tonumber(number) or fail()
    end
    local ok, result = pcall(function()
        local v = value(); space()
        if pos <= #text then fail() end
        return v
    end)
    if not ok then return nil, result end
    return result
end

local SETTINGS_DIR = "/state/maki-autocompact"
local SETTINGS_PATH = SETTINGS_DIR .. "/settings.json"

-- Fake Maki host recording every call that matters.
local function fake(opts)
    opts = opts or {}
    local files, dirs = {}, { ["/state"] = true }
    local log = { requests = {}, segments = {}, notices = {}, logs = {}, autocmds = {}, commands = {} }
    local sessions = { s1 = { context_size = 10000, context_window = 100000 } }
    local host
    host = {
        NIL = NULL,
        json = { encode = json.encode, decode = json.decode },
        env = { state_dir = function()
            if opts.no_state then error("permission denied: 'fs_read' not granted for this plugin") end
            return "/state"
        end },
        fs = {
            joinpath = function(...) return table.concat({ ... }, "/") end,
            metadata = function(path)
                if host.before_metadata then host.before_metadata(path) end
                if files[path] then return { is_file = true, is_dir = false, size = #files[path] } end
                if dirs[path] then return { is_file = false, is_dir = true, size = 0 } end
                return nil
            end,
            read = function(path)
                if files[path] then return files[path] end
                return nil, "not found"
            end,
            mkdir = function(path, mkdir_opts)
                equal(mkdir_opts.parents, true)
                dirs[path] = true
                return true
            end,
            atomic_write = function(path, content)
                if host.write_error then return nil, host.write_error end
                log.writes = (log.writes or 0) + 1
                files[path] = content
                return true
            end,
        },
        session = {
            current = function() return "s1" end,
            read = function(read_opts)
                local snapshot = sessions[read_opts.session]
                if not snapshot then return nil, "unknown session" end
                return snapshot
            end,
            request_compact = function(request)
                log.requests[#log.requests + 1] = request
                if host.request_error then return nil, host.request_error end
                return true
            end,
        },
        ui = {
            theme_style = function(name)
                if name == "warning" or name == "error" or name == "status_dim" then return {} end
                return nil
            end,
            status_segment = function(segment)
                log.segments[#log.segments + 1] = segment or "all"
            end,
        },
        notify = function(message, level) log.notices[#log.notices + 1] = { message = message, level = level } end,
        log = {
            info = function(m) log.logs[#log.logs + 1] = "info " .. m end,
            warn = function(m) log.logs[#log.logs + 1] = "warn " .. m end,
            error = function(m) log.logs[#log.logs + 1] = "error " .. m end,
        },
        api = {
            create_autocmd = function(event, autocmd)
                log.autocmds[event] = log.autocmds[event] or {}
                table.insert(log.autocmds[event], autocmd.callback)
                return #log.autocmds[event]
            end,
            register_command = function(spec) log.commands[#log.commands + 1] = spec end,
        },
    }
    return host, log, files, sessions, dirs
end

local function last_segment(log)
    return log.segments[#log.segments]
end
local function last_notice(log)
    return log.notices[#log.notices]
end
local function turn_complete(size, window, extra)
    local data = { session_id = "s1", context_size = size, context_window = window or 100000 }
    for k, v in pairs(extra or {}) do data[k] = v end
    return { event = "TurnComplete", data = data }
end
local function write_settings(files, table_value)
    files[SETTINGS_PATH] = json.encode(table_value)
end

-- Configuration -----------------------------------------------------------

test("defaults and bounds", function()
    local d = Config.defaults()
    equal(d.threshold, 78); equal(d.enabled, true); equal(d.subagents, false); equal(d.instructions, "")
    assert(Config.valid_threshold(20)); assert(Config.valid_threshold(98))
    for _, bad in ipairs({ 19, 99, 100, 0, -40, 78.5, 0 / 0, math.huge }) do
        assert(not Config.valid_threshold(bad), tostring(bad))
    end
    assert(not Config.valid_threshold("78"))
end)

test("settings validation", function()
    local s = assert(Config.validate({ threshold = 60, enabled = false, subagents = true, instructions = "keep tests", future = 1 }))
    equal(s.threshold, 60); equal(s.enabled, false); equal(s.subagents, true); equal(s.instructions, "keep tests")
    equal(s.future, nil)
    assert(Config.validate({}))
    for _, bad in ipairs({
        { threshold = 99 }, { threshold = "78" }, { threshold = NULL }, { enabled = "yes" },
        { subagents = 1 }, { instructions = false }, { instructions = string.rep("x", 4097) }, { 1, 2 },
    }) do
        local value, err = Config.validate(bad)
        equal(value, nil); assert(err)
    end
    equal(Config.validate("x"), nil)
end)

test("threshold argument parsing", function()
    equal(Config.parse_threshold("60"), 60)
    equal(Config.parse_threshold("60%"), 60)
    equal(Config.parse_threshold("20"), 20)
    equal(Config.parse_threshold("98"), 98)
    for _, bad in ipairs({ "19", "99", "100", "abc", "60.5", "-40", "", " 60", "60%%" }) do
        local value, err = Config.parse_threshold(bad)
        equal(value, nil, bad); assert(err:find("20 to 98", 1, true))
    end
    equal(Config.parse_threshold(nil), nil)
end)

-- Policy --------------------------------------------------------------------

local defaults = Config.defaults()

test("unknown usage is skipped", function()
    for _, args in ipairs({ { nil, 100 }, { 50, nil }, { 50, 0 }, { 50, -1 }, { -1, 100 }, { 0 / 0, 100 }, { 5, math.huge }, { "5", 100 } }) do
        equal(Policy.usage(args[1], args[2]), nil)
    end
    local scope = Policy.new_scope()
    equal(Policy.observe(scope, nil, defaults, true), nil)
    equal(scope.phase, "idle")
end)

test("threshold gating", function()
    local scope = Policy.new_scope()
    equal(Policy.observe(scope, Policy.usage(77999, 100000), defaults, true), nil)
    equal(Policy.observe(scope, Policy.usage(78000, 100000), defaults, true), "request")
    equal(Policy.observe(scope, Policy.usage(90000, 100000), defaults, false), nil)
    equal(Policy.observe(Policy.new_scope(), Policy.usage(31, 100), { threshold = 30 }, true), "request")
end)

test("single pending request", function()
    local scope = Policy.new_scope()
    equal(Policy.observe(scope, Policy.usage(80, 100), defaults, true), "request")
    equal(Policy.requested(scope, true), "queued")
    equal(scope.phase, "pending")
    for _ = 1, 2 do
        equal(Policy.response(scope), nil)
        equal(Policy.observe(scope, Policy.usage(95, 100), defaults, true), nil)
    end
end)

test("re-arm only after CompactionDone and a new crossing", function()
    local scope = Policy.new_scope()
    Policy.observe(scope, Policy.usage(80, 100), defaults, true)
    Policy.requested(scope, true)
    local report = Policy.compaction_done(scope, 80000, 20000, 100000, defaults)
    equal(report.ours, true); equal(report.after, 20000); equal(report.still_over, false)
    equal(scope.phase, "idle")
    equal(Policy.observe(scope, Policy.usage(50, 100), defaults, true), nil)
    equal(Policy.observe(scope, Policy.usage(79, 100), defaults, true), "request")
end)

test("compaction that stays above the threshold never loops", function()
    local scope = Policy.new_scope()
    Policy.requested(scope, true)
    local report = Policy.compaction_done(scope, 90000, 85000, 100000, defaults)
    equal(report.still_over, true); equal(scope.phase, "cooldown")
    equal(Policy.observe(scope, Policy.usage(86, 100), defaults, true), nil)
    equal(Policy.observe(scope, Policy.usage(40, 100), defaults, true), nil)
    equal(scope.phase, "idle")
    equal(Policy.observe(scope, Policy.usage(80, 100), defaults, true), "request")
    -- Unknown size after compaction also waits for a lower observation.
    local unknown = Policy.new_scope()
    Policy.requested(unknown, true)
    equal(Policy.compaction_done(unknown, nil, nil, 100000, defaults).still_over, false)
    equal(unknown.phase, "cooldown")
end)

test("a compaction that lands just under the threshold does not re-arm", function()
    local scope = Policy.new_scope()
    Policy.requested(scope, true)
    local report = Policy.compaction_done(scope, 90000, 75000, 100000, defaults)
    equal(report.rearmed, false); equal(report.still_over, false); equal(scope.phase, "cooldown")
    equal(Policy.observe(scope, Policy.usage(80, 100), defaults, true), nil)
    equal(Policy.observe(scope, Policy.usage(74, 100), defaults, true), nil)
    equal(scope.phase, "cooldown")
    equal(Policy.observe(scope, Policy.usage(72, 100), defaults, true), nil)
    equal(scope.phase, "idle")
    equal(Policy.observe(scope, Policy.usage(79, 100), defaults, true), "request")
    equal(Policy.REARM_MARGIN, 5)
end)

test("minimum threshold re-arms only below 15%", function()
    local low = { threshold = 20, enabled = true }
    local scope = Policy.new_scope()
    equal(Policy.observe(scope, Policy.usage(20, 100), low, true), "request")
    Policy.requested(scope, true)
    local report = Policy.compaction_done(scope, 20000, 16000, 100000, low)
    equal(report.rearmed, false); equal(scope.phase, "cooldown")
    equal(Policy.observe(scope, Policy.usage(21, 100), low, true), nil)
    equal(Policy.observe(scope, Policy.usage(14, 100), low, true), nil)
    equal(scope.phase, "idle")
    equal(Policy.observe(scope, Policy.usage(20, 100), low, true), "request")
    Policy.requested(scope, true)
    report = Policy.compaction_done(scope, 20000, 14000, 100000, low)
    equal(report.rearmed, true); equal(scope.phase, "idle")
end)

test("request error classification", function()
    equal(Policy.classify("a compaction is already queued"), "queued")
    equal(Policy.classify("compaction pending"), "queued")
    equal(Policy.classify("Compaction in progress"), "queued")
    equal(Policy.classify("Nothing to compact"), "nothing")
    equal(Policy.classify("Already compacted"), "nothing")
    equal(Policy.classify("session is not live"), "failed")
    equal(Policy.classify(nil), "failed")
    local scope = Policy.new_scope()
    equal(Policy.requested(scope, nil, "already queued"), "already"); equal(scope.phase, "pending"); equal(scope.ours, false)
    scope = Policy.new_scope()
    equal(Policy.requested(scope, nil, "Nothing to compact"), "nothing"); equal(scope.phase, "cooldown"); equal(scope.failed, false)
    scope = Policy.new_scope()
    equal(Policy.requested(scope, nil, "boom"), "failed"); equal(scope.phase, "cooldown"); equal(scope.failed, true)
    Policy.observe(scope, Policy.usage(10, 100), defaults, true)
    equal(scope.failed, false); equal(scope.phase, "idle")
end)

test("unanswered request falls back to cooldown", function()
    local scope = Policy.new_scope()
    Policy.requested(scope, true)
    equal(Policy.response(scope), nil)
    equal(Policy.response(scope), nil)
    equal(Policy.response(scope), "unanswered")
    equal(scope.phase, "cooldown")
    equal(Policy.observe(scope, Policy.usage(99, 100), defaults, true), nil)
    local auto = Policy.new_scope()
    Policy.auto_compacting(auto)
    equal(auto.phase, "compacting")
    for _ = 1, Policy.UNANSWERED_RESPONSES do Policy.response(auto) end
    equal(auto.phase, "cooldown")
    equal(Policy.response(Policy.new_scope()), nil)
end)

test("built-in compaction keeps a pending request pending", function()
    local scope = Policy.new_scope()
    Policy.requested(scope, true)
    Policy.auto_compacting(scope)
    equal(scope.phase, "pending")
    equal(Policy.compaction_done(scope, 100, 10, 100, defaults).ours, true)
end)

-- Status ---------------------------------------------------------------------

test("status text", function()
    local scope = Policy.new_scope()
    equal(Status.describe(scope, defaults), nil)
    scope.percent = 79.9
    equal(Status.describe(scope, defaults), "ctx 79% ≥ 78%")
    scope.phase = "pending"
    local text, style = Status.describe(scope, defaults)
    equal(text, "ctx 79% · compact queued"); equal(style, "warning")
    scope.phase = "compacting"; equal(Status.describe(scope, defaults), "ctx 79% · compacting")
    scope.phase = "cooldown"; scope.failed = true
    text, style = Status.describe(scope, defaults)
    equal(text, "ctx 79% · compact failed"); equal(style, "error")
    equal(Status.describe(scope, { threshold = 78, enabled = false }), nil)
    scope.percent = nil; equal(Status.describe(scope, defaults), "ctx · compact failed")
    equal(Status.describe(nil, defaults), nil)
    equal(Status.tokens(950), "950"); equal(Status.tokens(42400), "42k"); equal(Status.tokens(1250000), "1.2M")
    equal(Status.tokens(nil), "?")
end)

test("status writes are de-duplicated and styles fall back", function()
    local host, log = fake()
    local cache = Status.new()
    Status.render(host, cache, "s1", "a", "warning")
    Status.render(host, cache, "s1", "a", "warning")
    equal(#log.segments, 1); equal(log.segments[1].style, "warning"); equal(log.segments[1].session, "s1")
    Status.render(host, cache, "s1", "b", "unknown_style")
    equal(log.segments[2].style, "status_dim")
    Status.clear(host, cache, "s1"); Status.clear(host, cache, "s1")
    equal(#log.segments, 3); equal(log.segments[3].remove, true)
    host.ui.status_segment = function() error("no UI") end
    Status.render(host, cache, "s1", "c", "warning")
    equal(cache.shown.s1, nil)
    Status.render({}, cache, "s1", "d", "warning")
end)

-- Settings storage -------------------------------------------------------------

test("settings load defaults, file and errors", function()
    local host, _, files, _, dirs = fake()
    equal(Settings.load(host).threshold, 78)
    write_settings(files, { threshold = 50 })
    equal(Settings.load(host).threshold, 50)
    files[SETTINGS_PATH] = "{"
    local value, err = Settings.load(host)
    equal(value, nil); assert(err:find("JSON object", 1, true))
    files[SETTINGS_PATH] = '{"threshold": 101}'
    value, err = Settings.load(host)
    equal(value, nil); assert(err:find("threshold", 1, true))
    files[SETTINGS_PATH] = string.rep(" ", Settings.MAX_BYTES + 1)
    equal(Settings.load(host), nil)
    files[SETTINGS_PATH] = "{}"
    local read = host.fs.read
    host.fs.read = function() return nil, "permission denied" end
    value, err = Settings.load(host)
    equal(value, nil); assert(err:find("permission denied", 1, true))
    host.fs.read = read
    files[SETTINGS_PATH] = nil; dirs[SETTINGS_PATH] = true
    equal(Settings.load(host), nil)
    local denied = fake({ no_state = true })
    value, err = Settings.load(denied)
    equal(value, nil); assert(err:find("state directory", 1, true))
end)

test("settings update merges keys atomically", function()
    local host, log, files, _, dirs = fake()
    local settings = assert(Settings.update(host, { threshold = 60 }))
    equal(settings.threshold, 60); assert(dirs[SETTINGS_DIR]); equal(log.writes, 1)
    files[SETTINGS_PATH] = '{"threshold":60,"future":{"a":[1,2]},"instructions":"keep ids"}'
    assert(Settings.update(host, { enabled = false }))
    local saved = json.decode(files[SETTINGS_PATH])
    equal(saved.enabled, false); equal(saved.threshold, 60); equal(saved.instructions, "keep ids")
    equal(saved.future.a[2], 2)
    assert(files[SETTINGS_PATH]:sub(-1) == "\n")
    assert(Settings.update(host, { threshold = Settings.REMOVE }))
    saved = json.decode(files[SETTINGS_PATH])
    equal(saved.threshold, nil); equal(saved.enabled, false)
    equal(tostring(Settings.REMOVE), "<remove>")
end)

test("settings update refuses invalid states", function()
    local host, _, files, _, dirs = fake()
    files[SETTINGS_PATH] = '{"threshold": "high"}'
    local value, err = Settings.update(host, { threshold = 60 })
    equal(value, nil); assert(err:find("threshold", 1, true))
    equal(files[SETTINGS_PATH], '{"threshold": "high"}')
    files[SETTINGS_PATH] = "[1]"
    equal(Settings.update(host, { threshold = 60 }), nil)
    files[SETTINGS_PATH] = nil
    equal(Settings.update(host, { threshold = 19 }), nil)
    host.write_error = "disk full"
    value, err = Settings.update(host, { threshold = 60 })
    equal(value, nil); assert(err:find("disk full", 1, true))
    host.write_error = nil
    files[SETTINGS_DIR] = "file"
    value, err = Settings.update(host, { threshold = 60 })
    equal(value, nil); assert(err:find("not a directory", 1, true))
    files[SETTINGS_DIR] = nil
    dirs[SETTINGS_DIR] = nil
    host.fs.mkdir = function() return nil, "read-only" end
    value, err = Settings.update(host, { threshold = 60 })
    equal(value, nil); assert(err:find("read-only", 1, true))
    dirs[SETTINGS_DIR] = true
    host.json.encode = function() return nil, "boom" end
    value, err = Settings.update(host, { threshold = 60 })
    host.json.encode = json.encode
    equal(value, nil); assert(err:find("encode", 1, true))
    host.fs.metadata = function() return nil, "io error" end
    equal(Settings.update(host, { threshold = 60 }), nil)
    -- An empty object after a reset still writes valid JSON.
    local clean, _, clean_files = fake()
    clean_files[SETTINGS_PATH] = '{"threshold":50}'
    assert(Settings.update(clean, { threshold = Settings.REMOVE }))
    equal(clean_files[SETTINGS_PATH], "{}\n")
end)

-- Controller ------------------------------------------------------------------

test("mid-run request, single pending, CompactionDone report and status", function()
    local host, log = fake()
    local c = Controller.new(host)
    c:on_turn_complete(turn_complete(50000))
    equal(#log.requests, 0); equal(#log.segments, 0)
    c:on_turn_complete(turn_complete(80000))
    equal(#log.requests, 1)
    equal(log.requests[1].session, "s1"); equal(log.requests[1].task, nil); equal(log.requests[1].instructions, nil)
    equal(last_segment(log).text, "ctx 80% · compact queued")
    -- Compaction summary response and the next tool batch: still one request.
    c:on_turn_complete(turn_complete(95000))
    c:on_tool_start({ data = { session_id = "s1" } })
    equal(#log.requests, 1)
    c:on_compaction_done({ data = { session_id = "s1", context_size_before = 160000, context_size_after = 42000, context_window = 200000 } })
    equal(last_notice(log).message, "compacted 160k → 42k tokens"); equal(last_notice(log).level, "info")
    equal(last_segment(log).remove, true)
    -- Re-armed: a new crossing requests again.
    c:on_turn_complete(turn_complete(85000))
    equal(#log.requests, 2)
end)

test("threshold changes apply without restart", function()
    local host, log, files = fake()
    local c = Controller.new(host)
    c:on_turn_complete(turn_complete(50000))
    equal(#log.requests, 0)
    write_settings(files, { threshold = 40 })
    c:on_turn_complete(turn_complete(50000))
    equal(#log.requests, 1)
end)

test("instructions are passed when configured", function()
    local host, log, files = fake()
    write_settings(files, { instructions = "keep failing test names" })
    Controller.new(host):on_turn_complete(turn_complete(90000))
    equal(log.requests[1].instructions, "keep failing test names")
end)

test("subagent events are ignored by default", function()
    local host, log = fake()
    local c = Controller.new(host)
    c:on_turn_complete(turn_complete(95000, nil, { id = "task-1" }))
    equal(#log.requests, 0); equal(#log.segments, 0)
end)

test("subagents are compacted through task when enabled", function()
    local host, log, files = fake()
    write_settings(files, { subagents = true })
    local c = Controller.new(host)
    c:on_turn_complete(turn_complete(95000, nil, { id = "task-1" }))
    equal(#log.requests, 1); equal(log.requests[1].task, "task-1"); equal(log.requests[1].session, "s1")
    equal(#log.segments, 0)
    c:on_turn_complete(turn_complete(96000, nil, { id = "task-1" }))
    equal(#log.requests, 1)
    -- The main context keeps its own scope.
    c:on_turn_complete(turn_complete(90000))
    equal(#log.requests, 2); equal(log.requests[2].task, nil)
    -- A finished task is forgotten; a new task with the same id starts armed.
    c:on_task_status({ data = { session_id = "s1", id = "task-1", status = "working" } })
    assert(c.registry.sessions.s1.scopes["task:task-1"])
    c:on_task_status({ data = { session_id = "s1", id = "task-1", status = "done" } })
    equal(c.registry.sessions.s1.scopes["task:task-1"], nil)
    c:on_task_status({ data = { session_id = "other", id = "x", status = "done" } })
    c:on_task_status({ data = {} })
    -- Subagent CompactionDone with an id reaches the task scope only.
    c:on_turn_complete(turn_complete(95000, nil, { id = "task-2" }))
    c:on_compaction_done({ data = { session_id = "s1", id = "task-2", context_size_after = 1000, context_window = 100000 } })
    equal(c.registry.sessions.s1.scopes["task:task-2"].phase, "idle")
    equal(c.registry.sessions.s1.scopes.main.phase, "pending")
end)

test("built-in auto-compaction suppresses requests until done", function()
    local host, log = fake()
    local c = Controller.new(host)
    c:on_auto_compacting({ data = { session_id = "s1", context_size = 81000, context_window = 100000 } })
    equal(last_segment(log).text, "ctx 81% · compacting")
    c:on_turn_complete(turn_complete(85000))
    equal(#log.requests, 0)
    c:on_compaction_done({ data = { session_id = "s1", context_size_before = 85000, context_size_after = 20000, context_window = 100000 } })
    equal(#log.notices, 0)
    equal(last_segment(log).remove, true)
    c:on_turn_complete(turn_complete(80000))
    equal(#log.requests, 1)
    c:on_auto_compacting({ data = {} })
end)

test("failed request warns, keeps the run going and does not retry", function()
    local host, log = fake()
    host.request_error = "session is not live"
    local c = Controller.new(host)
    c:on_turn_complete(turn_complete(90000))
    equal(#log.requests, 1)
    equal(last_notice(log).level, "warn")
    assert(last_notice(log).message:find("run continues", 1, true))
    equal(last_segment(log).text, "ctx 90% · compact failed"); equal(last_segment(log).style, "error")
    c:on_turn_complete(turn_complete(92000))
    c:on_tool_start({ data = { session_id = "s1" } })
    equal(#log.requests, 1)
    -- A drop below the threshold clears the failure and re-arms.
    c:on_turn_complete(turn_complete(10000))
    equal(last_segment(log).remove, true)
    host.request_error = nil
    c:on_turn_complete(turn_complete(90000))
    equal(#log.requests, 2)
end)

test("already queued and nothing to compact are handled quietly", function()
    local host, log = fake()
    host.request_error = "a compaction is already queued"
    local c = Controller.new(host)
    c:on_turn_complete(turn_complete(90000))
    equal(#log.notices, 0); equal(last_segment(log).text, "ctx 90% · compact queued")
    c:on_turn_complete(turn_complete(91000))
    equal(#log.requests, 1)
    local quiet, quiet_log = fake()
    quiet.request_error = "Nothing to compact"
    local q = Controller.new(quiet)
    q:on_turn_complete(turn_complete(90000))
    q:on_turn_complete(turn_complete(90000))
    equal(#quiet_log.requests, 1); equal(#quiet_log.notices, 0)
    equal(last_segment(quiet_log).text, "ctx 90% ≥ 78%")
end)

test("unknown context window or usage skips the check", function()
    local host, log, _, sessions = fake()
    local c = Controller.new(host)
    c:on_turn_complete(turn_complete(nil))
    c:on_turn_complete(turn_complete(90000, 0))
    sessions.s1 = { context_size = 90000 }
    c:on_tool_start({ data = { session_id = "s1" } })
    sessions.s1 = nil
    c:on_session_status({ data = { session_id = "s1", status = "working" } })
    c:on_turn_complete({ data = {} })
    c:on_turn_complete({})
    equal(#log.requests, 0); equal(#log.segments, 0)
end)

test("preflight when the session starts working and tool starts read the session snapshot", function()
    local host, log, _, sessions = fake()
    local c = Controller.new(host)
    sessions.s1.context_size = 85000
    c:on_session_status({ data = { session_id = "s1", status = "working", focused = true } })
    equal(#log.requests, 1)
    local other, other_log, _, other_sessions = fake()
    local o = Controller.new(other)
    other_sessions.s1.context_size = 85000
    o:on_tool_start({ data = { session_id = "s1", tool_id = "t1", tool = "bash" } })
    equal(#other_log.requests, 1)
end)

test("session status other than working is ignored", function()
    local host, log, _, sessions = fake()
    local c = Controller.new(host)
    sessions.s1.context_size = 85000
    for _, status in ipairs({ "idle", "needs_input", "stored" }) do
        c:on_session_status({ data = { session_id = "s1", status = status } })
    end
    c:on_session_status({ data = { session_id = "s1" } })
    c:on_session_status({})
    equal(#log.requests, 0); equal(#log.segments, 0)
end)

test("TurnEnd shows the status but never requests", function()
    local host, log = fake()
    local c = Controller.new(host)
    c:on_turn_end({ data = { session_id = "s1", context_size = 85000, context_window = 100000, reason = "finished" } })
    equal(#log.requests, 0)
    equal(last_segment(log).text, "ctx 85% ≥ 78%")
    c:on_turn_end({ data = { session_id = "s1", context_size = 1000, context_window = 100000 } })
    equal(last_segment(log).remove, true)
end)

test("disabled plugin neither requests nor shows status", function()
    local host, log, files = fake()
    local c = Controller.new(host)
    c:on_turn_end({ data = { session_id = "s1", context_size = 85000, context_window = 100000 } })
    write_settings(files, { enabled = false })
    c:on_turn_complete(turn_complete(95000))
    equal(#log.requests, 0)
    equal(last_segment(log).remove, true)
    c:on_turn_complete(turn_complete(95000, nil, { id = "t" }))
    equal(#log.requests, 0)
end)

test("invalid settings warn once and keep the last valid values", function()
    local host, log, files = fake()
    local c = Controller.new(host)
    write_settings(files, { threshold = 40 })
    c:on_turn_complete(turn_complete(10000))
    files[SETTINGS_PATH] = "not json"
    c:on_turn_complete(turn_complete(20000))
    c:on_turn_complete(turn_complete(30000))
    equal(#log.notices, 1); equal(log.notices[1].level, "warn")
    assert(log.notices[1].message:find("last valid", 1, true))
    c:on_turn_complete(turn_complete(45000))
    equal(#log.requests, 1)
    write_settings(files, { threshold = 40 })
    c:on_turn_complete(turn_complete(10000))
    equal(c.settings_error, nil)
end)

test("session reset and end drop state and stale callbacks", function()
    local host, log = fake()
    local c = Controller.new(host)
    c:on_turn_complete(turn_complete(80000))
    equal(#log.requests, 1)
    c:on_session_gone({ event = "SessionReset", data = { session_id = "s1" } })
    equal(c.registry.sessions.s1, nil)
    equal(last_segment(log).remove, true)
    -- Same id, fresh record: armed again.
    c:on_turn_complete(turn_complete(80000))
    equal(#log.requests, 2)
    -- The session ends while the settings are being read (a parking call).
    host.before_metadata = function()
        host.before_metadata = nil
        c:on_session_gone({ event = "SessionEnd", data = { session_id = "s1", reason = "delete" } })
    end
    c:on_session_gone({ data = { session_id = "s1" } })
    c:on_turn_complete(turn_complete(90000))
    equal(#log.requests, 2)
    -- Ends while the session snapshot is read.
    local stale, stale_log, _, sessions = fake()
    local s = Controller.new(stale)
    sessions.s1.context_size = 90000
    local read = stale.session.read
    stale.session.read = function(opts)
        s:on_session_gone({ data = { session_id = "s1" } })
        return read(opts)
    end
    s:on_tool_start({ data = { session_id = "s1" } })
    equal(#stale_log.requests, 0)
    -- Ends while the request is being queued: the old record is not touched.
    local late, late_log = fake()
    local l = Controller.new(late)
    late.session.request_compact = function(request)
        late_log.requests[#late_log.requests + 1] = request
        l:on_session_gone({ data = { session_id = "s1" } })
        return true
    end
    l:on_turn_complete(turn_complete(90000))
    equal(#late_log.requests, 1); equal(l.registry.sessions.s1, nil)
    c:on_session_gone({ data = {} })
end)

test("CompactionDone without a known scope or with growth after it", function()
    local host, log = fake()
    local c = Controller.new(host)
    c:on_compaction_done({ data = { session_id = "unknown" } })
    c:on_compaction_done({ data = {} })
    c:on_turn_complete(turn_complete(10000))
    c:on_compaction_done({ data = { session_id = "s1", id = "nope" } })
    c:on_turn_complete(turn_complete(90000))
    c:on_compaction_done({ data = { session_id = "s1", context_size_after = 85000, context_window = 100000 } })
    equal(last_notice(log).level, "warn")
    assert(last_notice(log).message:find("at 85% after compaction; auto-compaction re-arms below 73%", 1, true))
    equal(last_segment(log).text, "ctx 85% ≥ 78%")
    c:on_turn_complete(turn_complete(86000))
    equal(#log.requests, 1)
    -- Somebody else's compaction that stays high is only logged.
    c:on_turn_complete(turn_complete(10000))
    local notices = #log.notices
    c:on_compaction_done({ data = { session_id = "s1", context_size_after = 85000, context_window = 100000 } })
    equal(#log.notices, notices)
end)

test("unanswered request stops waiting after repeated responses", function()
    local host, log = fake()
    local c = Controller.new(host)
    c:on_turn_complete(turn_complete(80000))
    for _ = 1, Policy.UNANSWERED_RESPONSES do c:on_turn_complete(turn_complete(82000)) end
    equal(#log.requests, 1)
    equal(c.registry.sessions.s1.scopes.main.phase, "cooldown")
    local found = false
    for _, line in ipairs(log.logs) do if line:find("no CompactionDone", 1, true) then found = true end end
    assert(found)
end)

test("notify falls back to the log", function()
    local host, log = fake()
    host.notify = nil
    local c = Controller.new(host)
    c:notify("hello", "error")
    equal(log.logs[#log.logs], "error maki-autocompact: hello")
    host.log = nil
    c:log("info", "dropped")
end)

-- Command -----------------------------------------------------------------------

test("command parsing", function()
    equal(Commands.parse({}).action, "show")
    equal(Commands.parse(nil).action, "show")
    equal(Commands.parse({ "reset" }).action, "reset")
    equal(Commands.parse({ "ON" }).action, "on")
    equal(Commands.parse({ "off" }).action, "off")
    local set = Commands.parse({ "60%" }); equal(set.action, "set"); equal(set.value, 60)
    local value, err = Commands.parse({ "60", "70" })
    equal(value, nil); assert(err:find("at most one", 1, true))
    value, err = Commands.parse({ "nope" })
    equal(value, nil); assert(err:find("20 to 98", 1, true))
    assert(Commands.USAGE:find("20-98 | reset | on | off", 1, true))
end)

test("command show, set, reset, on and off", function()
    local host, log, files, sessions = fake()
    local c = Controller.new(host)
    sessions.s1.context_size = 70000; sessions.s1.context_window = 200000
    assert(Commands.run(c, { fargs = {} }))
    equal(last_notice(log).message, "on · threshold 78% (20-98) · subagents off · instructions none · context 35% of 200k")
    assert(Commands.run(c, { fargs = { "30%" } }))
    equal(last_notice(log).message, "auto-compaction threshold set to 30%")
    equal(json.decode(files[SETTINGS_PATH]).threshold, 30)
    equal(c.settings.threshold, 30)
    -- The focused session's status refreshes without a request.
    equal(last_segment(log).text, "ctx 35% ≥ 30%"); equal(#log.requests, 0)
    assert(Commands.run(c, { fargs = { "reset" } }))
    equal(last_notice(log).message, "auto-compaction threshold reset to 78% (default)")
    equal(json.decode(files[SETTINGS_PATH]).threshold, nil)
    equal(last_segment(log).remove, true)
    assert(Commands.run(c, { fargs = { "off" } }))
    equal(json.decode(files[SETTINGS_PATH]).enabled, false)
    equal(last_segment(log), "all")
    assert(last_notice(log).message:find("queued requests still run", 1, true))
    assert(Commands.run(c, { fargs = { "on" } }))
    equal(json.decode(files[SETTINGS_PATH]).enabled, true)
    equal(last_notice(log).message, "auto-compaction on")
end)

test("command errors are reported without writing", function()
    local host, log, files, sessions = fake()
    local c = Controller.new(host)
    equal(Commands.run(c, { fargs = { "99" } }), false)
    equal(last_notice(log).level, "warn"); assert(last_notice(log).message:find("Usage:", 1, true))
    equal(files[SETTINGS_PATH], nil)
    files[SETTINGS_PATH] = "{oops"
    equal(Commands.run(c, { fargs = { "50" } }), false)
    equal(last_notice(log).level, "error"); equal(files[SETTINGS_PATH], "{oops")
    sessions.s1 = nil
    assert(Commands.run(c, { fargs = {} }))
    assert(last_notice(log).message:find("context unknown · settings file invalid", 1, true))
    host.session.current = function() return nil, "no UI" end
    c:refresh_focused()
end)

test("command with the plugin off clears the focused status", function()
    local host, log, files, sessions = fake()
    write_settings(files, { enabled = false })
    local c = Controller.new(host)
    c:on_turn_end({ data = { session_id = "s1", context_size = 1, context_window = 100 } })
    sessions.s1.context_size = 99000
    assert(Commands.run(c, { fargs = { "40" } }))
    equal(#log.requests, 0)
    for _, segment in ipairs(log.segments) do assert(segment.text == nil) end
end)

-- Setup -------------------------------------------------------------------------

test("setup registers events and the command once", function()
    local host, log = fake()
    local controller = Plugin.setup(host)
    equal(Plugin.setup(host), controller)
    for _, event in ipairs({ "TurnComplete", "ToolStart", "SessionStatusChanged", "TurnEnd", "AutoCompacting",
        "CompactionDone", "TaskStatusChanged", "SessionReset", "SessionEnd" }) do
        equal(#(log.autocmds[event] or {}), 1, event)
    end
    -- Events whose content Maki withholds without session_read, and warns about.
    for _, event in ipairs({ "TurnStart", "ToolDone", "InputChanged" }) do
        equal(log.autocmds[event], nil, event)
    end
    equal(#log.commands, 1)
    local spec = log.commands[1]
    equal(spec.name, "/autocompact"); equal(spec.nargs, "*"); assert(spec.description:find("20-98", 1, true))
    log.autocmds.TurnComplete[1](turn_complete(90000))
    equal(#log.requests, 1)
    spec.handler({ args = "", fargs = {} })
    assert(last_notice(log).message:find("threshold 78%", 1, true))
end)

test("handler errors are contained and logged", function()
    local host, log = fake()
    Plugin.setup(host)
    host.session.request_compact = function() error("boom") end
    log.autocmds.TurnComplete[1](turn_complete(90000))
    equal(last_notice(log).level, "warn")
    host.json = nil
    log.autocmds.TurnComplete[1](turn_complete(90000))
    host.ui = nil
    log.autocmds.TurnEnd[1]({ data = { session_id = "s1", context_size = 1, context_window = 0 } })
    log.autocmds.CompactionDone[1](nil)
    assert(log.logs[#log.logs]:find("error maki-autocompact: on_compaction_done", 1, true))
    log.commands[1].handler({ fargs = { {} } })
    equal(last_notice(log).level, "error")
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
