-- Batch reminder list: quick-time math, grouped undo, scheduler routing and
-- the NUI list window.
-- Run with: nvim --clean --headless --cmd 'set runtimepath+=.' -l spec/reminder_batch.lua
local root = vim.fn.getcwd()
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local passed, failed, skipped = 0, 0, 0
local function test(name, fn)
    local ok, err = xpcall(fn, debug.traceback)
    if ok then
        passed = passed + 1
        print("ok - " .. name)
    else
        failed = failed + 1
        print("not ok - " .. name .. "\n" .. err)
    end
end
local function eq(actual, expected, message)
    if not vim.deep_equal(actual, expected) then
        error(
            (message or "values differ")
                .. "\nexpected: "
                .. vim.inspect(expected)
                .. "\nactual: "
                .. vim.inspect(actual)
        )
    end
end

require("todo.config").setup({ keymaps = { toggle = false }, language = "en" })

local NOW = os.time()

local function overdue_task(id, overrides)
    local due = NOW - 86400 * id
    local value = {
        id = id,
        kind = "task",
        title = "Task " .. id,
        description = "",
        status = "todo",
        priority = 2,
        tags = {},
        due_date = os.date("%Y-%m-%d", due),
        due_time = "09:00",
        created_at = NOW - 900000,
        sync_revision = "1",
        reminder = {
            enabled = true,
            repeat_interval_seconds = 600,
            scheduled_at = due,
            next_reminder_at = due,
            occurrence_started_at = due,
            recurrence = { kind = "once", every = 1, weekdays = {} },
        },
    }
    for key, item in pairs(overrides or {}) do
        value[key] = item
    end
    return value
end

local function memory_store(tasks)
    local records = {}
    for _, value in ipairs(tasks) do
        records[value.id] = vim.deepcopy(value)
    end
    local store = { writes = 0 }
    local function bump(record)
        record.sync_revision = tostring((tonumber(record.sync_revision) or 0) + 1)
        store.writes = store.writes + 1
        return vim.deepcopy(record)
    end
    function store:get(id)
        return records[id] and vim.deepcopy(records[id]) or nil
    end
    function store:list()
        local out = {}
        for _, value in pairs(records) do
            out[#out + 1] = vim.deepcopy(value)
        end
        return out
    end
    function store:update(id, value, expected)
        local current = records[id]
        if not current or (expected ~= nil and current.sync_revision ~= expected) then
            return nil
        end
        for key, item in pairs(value) do
            current[key] = vim.deepcopy(item)
        end
        return bump(current)
    end
    function store:set_status(id, status)
        records[id].status = status
        return bump(records[id])
    end
    function store:archive(id)
        records[id].archived_at = os.time()
        return bump(records[id])
    end
    function store:snooze(id, until_at)
        records[id].reminder.snoozed_until = until_at
        records[id].reminder.next_reminder_at = until_at
        return bump(records[id])
    end
    function store:restore_snapshot(id, snapshot, expected)
        local current = records[id]
        if not current or (expected ~= nil and current.sync_revision ~= expected) then
            return nil
        end
        for key, item in pairs(snapshot) do
            current[key] = vim.deepcopy(item)
        end
        current.archived_at = snapshot.archived_at
        return bump(current)
    end
    function store:due_reminders(now)
        local out = {}
        for _, value in pairs(records) do
            local r = value.reminder
            if
                r
                and r.enabled
                and not value.archived_at
                and (value.status == "todo" or value.status == "in_progress")
                and (r.next_reminder_at or math.huge) <= now
            then
                out[#out + 1] = vim.deepcopy(value)
            end
        end
        table.sort(out, function(a, b)
            return a.id < b.id
        end)
        return out
    end
    function store:next_reminder_time()
        return nil
    end
    function store:mark_reminded(id, now)
        records[id].reminder.last_reminded_at = now
        records[id].reminder.next_reminder_at = now + records[id].reminder.repeat_interval_seconds
        return bump(records[id])
    end
    function store:add(value)
        records[value.id] = vim.deepcopy(value)
    end
    return store
end

local function service_for(store)
    local svc = require("todo.service").new(store)
    require("todo.history").attach(svc)
    return svc
end

local fake_timer = {
    stop = function() end,
    start = function() end,
    is_closing = function()
        return true
    end,
    close = function() end,
}

-- ---------------------------------------------------------------------------
test("quick_time computes tomorrow, Friday and next Monday in the future", function()
    local qt = require("todo.quick_time")
    -- Monday 2026-12-14 10:00 local time.
    local monday = os.time({ year = 2026, month = 12, day = 14, hour = 10, min = 0, sec = 0 })
    local options = qt.postpone_options(monday, "09:00")
    local by_key = {}
    for _, option in ipairs(options) do
        by_key[option.key] = option
    end
    eq(os.date("%Y-%m-%d %H:%M", by_key.t.at), "2026-12-15 09:00")
    eq(os.date("%Y-%m-%d %H:%M", by_key.f.at), "2026-12-18 09:00")
    eq(os.date("%Y-%m-%d %H:%M", by_key.w.at), "2026-12-21 09:00", "next Monday is never today")
    eq(by_key["1"].seconds, 86400)
    assert(by_key["1"].default)
    -- Friday after 09:00 rolls to next week's Friday.
    local friday = os.time({ year = 2026, month = 12, day = 18, hour = 10, min = 0, sec = 0 })
    for _, option in ipairs(qt.postpone_options(friday, "09:00")) do
        if option.key == "f" then
            eq(os.date("%Y-%m-%d", option.at), "2026-12-25")
        end
    end
    eq(qt.resolve({ at = monday + 120 }, monday), 120)
    eq(qt.resolve({ at = monday - 1 }, monday), nil)
    eq(qt.resolve(3600, monday), 3600)
    eq(qt.parse_clock("25:00"), nil)
end)

test("service:batch folds a bulk operation into one undo step", function()
    local store = memory_store({ overdue_task(1), overdue_task(2), overdue_task(3) })
    local svc = service_for(store)
    svc:batch(function()
        for id = 1, 3 do
            assert(svc:archive(id))
        end
    end)
    eq(#svc.history.undo_stack, 1, "three archives should be one undo entry")
    local undone = assert(svc:undo())
    eq(#undone.group, 3)
    for id = 1, 3 do
        eq(store:get(id).archived_at, nil, "undo restores every task")
    end
    assert(svc:redo())
    for id = 1, 3 do
        assert(store:get(id).archived_at, "redo re-archives every task")
    end
    -- A single-entry batch stays a plain entry.
    assert(svc:undo())
    svc:batch(function()
        svc:set_status(1, "done")
    end)
    assert(svc.history.undo_stack[#svc.history.undo_stack].id == 1)
end)

test("grouped undo refuses everything when one member changed elsewhere", function()
    local store = memory_store({ overdue_task(1), overdue_task(2) })
    local svc = service_for(store)
    svc:batch(function()
        svc:archive(1)
        svc:archive(2)
    end)
    store:update(2, { title = "edited elsewhere" })
    local result, errors = svc:undo()
    eq(result, nil)
    eq(errors.history, "conflict")
    assert(store:get(1).archived_at, "no partial restore")
end)

local function make_scheduler(store, svc, opts)
    local log = { single = 0, batches = {} }
    local scheduler = require("todo.scheduler").new(
        svc,
        vim.tbl_extend("force", {
            now = function()
                return NOW
            end,
            timer = fake_timer,
            play_sound = function() end,
            presenter = function()
                log.single = log.single + 1
            end,
            batch_presenter = function(tasks, handlers)
                local entry = { tasks = tasks, handlers = handlers, appended = {} }
                log.batches[#log.batches + 1] = entry
                return {
                    append = function(more)
                        vim.list_extend(entry.appended, more)
                    end,
                    close = function()
                        handlers.on_close()
                    end,
                }
            end,
        }, opts or {})
    )
    return scheduler, log
end

test("scheduler keeps single popups below the threshold", function()
    local store = memory_store({ overdue_task(1), overdue_task(2) })
    local scheduler, log = make_scheduler(store, service_for(store))
    scheduler:start()
    eq(log.single, 1)
    eq(#log.batches, 0)
end)

test("scheduler opens one batch list at 3+ and appends later arrivals", function()
    local store = memory_store({ overdue_task(1), overdue_task(2), overdue_task(3) })
    local svc = service_for(store)
    local scheduler, log = make_scheduler(store, svc)
    scheduler:start()
    eq(log.single, 0, "no per-task popups")
    eq(#log.batches, 1)
    eq(#log.batches[1].tasks, 3)

    store:add(overdue_task(4))
    scheduler:tick()
    eq(#log.batches, 1, "no second window")
    eq(#log.batches[1].appended, 1, "new due task appended to the open list")
    eq(log.batches[1].appended[1].id, 4)

    -- apply resolves absolute targets with the scheduler clock.
    local handlers = log.batches[1].handlers
    local target = NOW + 7200 - (NOW % 60)
    local task = store:get(1)
    local ok, result, perr = handlers.apply(task, "postpone", { at = target })
    assert(ok and result, "postpone should succeed: " .. vim.inspect({ ok, result, perr }))
    eq(result.due_date .. " " .. result.due_time, os.date("%Y-%m-%d %H:%M", target))

    -- A stale presentation reports a revision conflict instead of acting.
    local ok2, result2, errors2 = handlers.apply(task, "archive")
    assert(ok2 and not result2 and errors2.revision, "stale task must not be archived")
    eq(store:get(1).archived_at, nil)

    scheduler.batch.close()
    eq(scheduler.batch, nil)
    eq(scheduler.presenting, false)
    eq(next(scheduler.pending_ids), nil, "closing frees every pending id")
end)

test("batch_threshold = false keeps the old one-by-one behavior", function()
    local store = memory_store({ overdue_task(1), overdue_task(2), overdue_task(3) })
    local scheduler, log = make_scheduler(store, service_for(store), { batch_threshold = false })
    scheduler.batch_threshold = nil
    require("todo.config").setup({ keymaps = { toggle = false }, language = "en", reminders = { batch_threshold = false } })
    scheduler:start()
    eq(log.single, 1)
    eq(#log.batches, 0)
    require("todo.config").setup({ keymaps = { toggle = false }, language = "en" })
end)

-- ---------------------------------------------------------------------------
-- NUI window
-- ---------------------------------------------------------------------------
test("quick_time.spread distributes over workdays and staggers within a day", function()
    local qt = require("todo.quick_time")
    local function fmt(list)
        return vim.tbl_map(function(epoch)
            return os.date("%a %m-%d %H:%M", epoch)
        end, list)
    end
    local monday = os.time({ year = 2026, month = 12, day = 14, hour = 10, min = 0, sec = 0 })
    eq(fmt(qt.spread(monday, 5, "workdays", "09:00", { workdays = 3, step_minutes = 30 })), {
        os.date("%a", monday + 86400) .. " 12-15 09:00",
        os.date("%a", monday + 86400) .. " 12-15 09:30",
        os.date("%a", monday + 2 * 86400) .. " 12-16 09:00",
        os.date("%a", monday + 2 * 86400) .. " 12-16 09:30",
        os.date("%a", monday + 3 * 86400) .. " 12-17 09:00",
    })
    -- From Friday the weekend is skipped: Mon, Tue, Wed.
    local friday = os.time({ year = 2026, month = 12, day = 18, hour = 10, min = 0, sec = 0 })
    local days = vim.tbl_map(function(epoch)
        return os.date("%Y-%m-%d %H:%M", epoch)
    end, qt.spread(friday, 3, "workdays", "09:00", { workdays = 3, step_minutes = 30 }))
    eq(days, { "2026-12-21 09:00", "2026-12-22 09:00", "2026-12-23 09:00" })
    local interval = qt.spread(monday, 3, "interval", "08:30", { step_minutes = 20 })
    eq(vim.tbl_map(function(epoch)
        return os.date("%m-%d %H:%M", epoch)
    end, interval), { "12-15 08:30", "12-15 08:50", "12-15 09:10" })
    -- Spread choices only appear for several tasks.
    local function keys(options)
        return table.concat(vim.tbl_map(function(option)
            return option.key
        end, options))
    end
    eq(keys(qt.postpone_options(monday, "09:00")), "1htfwc")
    eq(keys(qt.postpone_options(monday, "09:00", { count = 4 })), "1htfwxic")
end)

-- ---------------------------------------------------------------------------
-- NUI window
-- ---------------------------------------------------------------------------
if not pcall(require, "nui.popup") then
    skipped = skipped + 1
    print("skip - NUI batch window (nui.nvim not available)")
else
    local function press(keys)
        vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "xt", false)
    end

    local function open_window(tasks)
        local store = memory_store(tasks)
        local svc = service_for(store)
        package.loaded.todo = {
            _service = function()
                return svc
            end,
        }
        local scheduler = require("todo.scheduler").new(svc, {
            now = os.time,
            timer = fake_timer,
            play_sound = function() end,
            presenter = function() end,
        })
        scheduler:start()
        local ui = require("todo.ui.reminder_batch")
        local owner = assert(ui.inspect_state(), "batch window should be open")
        assert(vim.wait(300, function()
            return vim.api.nvim_get_current_win() == owner.component.winid
        end), "batch window should take focus")
        return store, svc, scheduler, owner, ui
    end

    local function strike_rows(owner)
        local ns = vim.api.nvim_create_namespace("TodoReminderBatch")
        local struck = {}
        for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(owner.component.bufnr, ns, 0, -1, { details = true })) do
            if mark[4].hl_group == "TodoBatchDone" then
                struck[#struck + 1] = mark[2]
            end
        end
        table.sort(struck)
        return struck
    end

    test("window lists every due reminder and P + t postpones all to tomorrow", function()
        local store, svc, scheduler, owner, ui =
            open_window({ overdue_task(1), overdue_task(2), overdue_task(3) })
        eq(#owner.rows, 3)
        local text = table.concat(vim.api.nvim_buf_get_lines(owner.component.bufnr, 0, -1, false), "\n")
        for id = 1, 3 do
            assert(text:find("Task " .. id, 1, true), "row for task " .. id)
        end
        assert(text:find("overdue", 1, true), "overdue age is shown")

        press("P")
        assert(vim.wait(300, function()
            return owner.transient ~= nil
        end), "P opens the quick-time menu")
        press("t")
        assert(vim.wait(300, function()
            return #strike_rows(owner) == 3
        end), "every row struck through after postpone")
        local tomorrow = os.date("%Y-%m-%d", os.time() + 86400)
        for id = 1, 3 do
            eq(store:get(id).due_date, tomorrow)
            eq(store:get(id).due_time, "09:00")
        end
        eq(#svc.history.undo_stack, 1, "bulk postpone is one undo step")
        assert(ui.inspect_state(), "rows stay visible after handling")

        press("U")
        assert(vim.wait(300, function()
            return #strike_rows(owner) == 0
        end), "undo reopens every row")
        eq(store:get(1).due_date, os.date("%Y-%m-%d", NOW - 86400))
        press("<C-r>")
        assert(vim.wait(300, function()
            return #strike_rows(owner) == 3
        end), "redo strikes rows again")

        press("q")
        assert(vim.wait(300, function()
            return ui.inspect_state() == nil
        end), "q closes the window")
        eq(scheduler.batch, nil)
        scheduler:stop()
    end)

    test("Space selects rows and d completes only the selection", function()
        local store, _, scheduler, owner, ui =
            open_window({ overdue_task(1), overdue_task(2), overdue_task(3), overdue_task(4) })
        local first = owner.rows[1].task.id
        local second = owner.rows[2].task.id
        press("<Space><Space>")
        eq(owner.rows[1].selected and owner.rows[2].selected, true)
        press("d")
        assert(vim.wait(300, function()
            return #strike_rows(owner) == 2
        end))
        eq(store:get(first).status, "done")
        eq(store:get(second).status, "done")
        eq(store:get(owner.rows[3].task.id).status, "todo")
        -- Cursor lands on the next open row; a single `a` archives it.
        press("a")
        assert(vim.wait(300, function()
            return #strike_rows(owner) == 3
        end))
        eq(vim.tbl_count(vim.tbl_filter(function(row)
            return row.outcome == nil
        end, owner.rows)), 1)
        ui.close()
        scheduler:stop()
    end)

    test("P + x spreads the postponed tasks over the next workdays", function()
        local store, _, scheduler, owner, ui =
            open_window({ overdue_task(1), overdue_task(2), overdue_task(3), overdue_task(4) })
        local order = vim.tbl_map(function(row)
            return row.task.id
        end, owner.rows)
        press("P")
        assert(vim.wait(300, function()
            return owner.transient ~= nil
        end))
        press("x")
        assert(vim.wait(300, function()
            return #strike_rows(owner) == 4
        end), "every row postponed")
        local expected = require("todo.quick_time").spread(os.time(), 4, "workdays", "09:00", {
            workdays = 3,
            step_minutes = 30,
        })
        local seen = {}
        for index, id in ipairs(order) do
            local task = store:get(id)
            eq(task.due_date .. " " .. task.due_time, os.date("%Y-%m-%d %H:%M", expected[index]))
            seen[task.due_date .. task.due_time] = true
        end
        eq(vim.tbl_count(seen), 4, "no two tasks share a deadline")
        ui.close()
        scheduler:stop()
    end)

    test("single reminder popup offers quick postpone and snooze choices", function()
        local popup = require("todo.ui.reminder_popup")
        local action, value
        popup.show(overdue_task(1), function(a, v)
            action, value = a, v
        end)
        assert(vim.wait(200, function()
            local state = popup.inspect_state()
            return state and vim.api.nvim_get_current_win() == state.component.winid
        end))
        press("p")
        press("t")
        assert(vim.wait(300, function()
            return action ~= nil
        end))
        eq(action, "postpone")
        local tomorrow = require("todo.quick_time").at(os.time(), 1, 9, 0)
        eq(value, { at = tomorrow })

        action, value = nil, nil
        popup.show(overdue_task(2), function(a, v)
            action, value = a, v
        end)
        vim.wait(50)
        press("s")
        press("<CR>")
        assert(vim.wait(300, function()
            return action ~= nil
        end))
        eq({ action, value }, { "snooze", 3600 })

        -- Esc in the menu returns to the reminder instead of closing it.
        action = nil
        popup.show(overdue_task(3), function(a, v)
            action, value = a, v
        end)
        vim.wait(50)
        press("p")
        press("<Esc>")
        assert(vim.wait(300, function()
            local state = popup.inspect_state()
            return state and state.component and vim.api.nvim_get_current_win() == state.component.winid
        end), "menu cancel restores the reminder")
        eq(action, nil)
        popup.close()
    end)

    test("s with the default snooze choice snoozes one row for an hour", function()
        local store, _, scheduler, owner, ui =
            open_window({ overdue_task(1), overdue_task(2), overdue_task(3) })
        local id = owner.rows[1].task.id
        local t0 = os.time()
        press("s")
        assert(vim.wait(300, function()
            return owner.transient ~= nil
        end))
        press("<CR>")
        assert(vim.wait(300, function()
            return #strike_rows(owner) == 1
        end))
        local until_at = store:get(id).reminder.snoozed_until
        assert(until_at >= t0 + 3600 and until_at <= os.time() + 3600, "snoozed for one hour")
        ui.close()
        scheduler:stop()
    end)
end

print(string.format("\n%d passed, %d failed, %d skipped", passed, failed, skipped))
if failed > 0 then
    os.exit(1)
end
vim.cmd("qa!")
