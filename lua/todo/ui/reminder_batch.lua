-- Batch reminder window: when several reminders are due at once the scheduler
-- hands them all here instead of stacking one popup per task. Rows stay in
-- place after being handled (struck through) so undo/redo stays visible.
local config = require("todo.config")
local duration = require("todo.duration")
local quick_time = require("todo.quick_time")

local Input = require("nui.input")
local Popup = require("nui.popup")

local M = {}
local current
local ns = vim.api.nvim_create_namespace("TodoReminderBatch")
local HEADER_LINES = 2

local function L(en, zh)
    return config.get().language == "zh-CN" and zh or en
end

local function ensure_highlights()
    local ok, comment = pcall(vim.api.nvim_get_hl, 0, { name = "Comment", link = false })
    local fg = ok and type(comment) == "table" and comment.fg or nil
    vim.api.nvim_set_hl(0, "TodoBatchDone", { default = true, strikethrough = true, fg = fg })
end

local function remember_focus()
    local winid = vim.api.nvim_get_current_win()
    return {
        winid = winid,
        cursor = vim.api.nvim_win_is_valid(winid) and vim.api.nvim_win_get_cursor(winid) or nil,
        mode = vim.api.nvim_get_mode().mode,
    }
end

local function restore_focus(origin)
    if origin.winid and vim.api.nvim_win_is_valid(origin.winid) then
        vim.api.nvim_set_current_win(origin.winid)
        if origin.cursor then
            pcall(vim.api.nvim_win_set_cursor, origin.winid, origin.cursor)
        end
        if origin.mode:sub(1, 1) == "i" then
            vim.schedule(function()
                if vim.api.nvim_get_current_win() == origin.winid then
                    vim.cmd("startinsert")
                end
            end)
        end
    end
end

local function deadline_epoch(task)
    local y, m, d = tostring(task.due_date or ""):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    if not y then
        return nil
    end
    local hh, mm = tostring(task.due_time or ""):match("^(%d%d):(%d%d)$")
    return os.time({
        year = tonumber(y),
        month = tonumber(m),
        day = tonumber(d),
        hour = tonumber(hh) or 23,
        min = tonumber(mm) or 59,
        sec = 0,
    })
end

local function short_span(seconds)
    if seconds >= 86400 then
        return math.floor(seconds / 86400) .. "d"
    elseif seconds >= 3600 then
        return math.floor(seconds / 3600) .. "h"
    end
    return math.max(1, math.floor(seconds / 60)) .. "m"
end

local function fit(text, width)
    text = tostring(text or ""):gsub("[\r\n]+", " ")
    if vim.fn.strdisplaywidth(text) <= width then
        return text .. string.rep(" ", width - vim.fn.strdisplaywidth(text))
    end
    local chars = vim.fn.strchars(text)
    local result = ""
    for index = 0, chars - 1 do
        local next_text = result .. vim.fn.strcharpart(text, index, 1)
        if vim.fn.strdisplaywidth(next_text) > width - 1 then
            break
        end
        result = next_text
    end
    result = result .. "…"
    return result .. string.rep(" ", math.max(0, width - vim.fn.strdisplaywidth(result)))
end

local function postponable(task)
    return require("todo.ui.actions").allowed(task, "postpone")
end

-- The business fields an action changes; used to tell whether a handled row
-- still reflects its outcome after undo/redo.
local function footprint(task)
    local reminder = task.reminder or {}
    return {
        status = task.status,
        archived_at = task.archived_at,
        due_date = task.due_date,
        due_time = task.due_time,
        snoozed_until = reminder.snoozed_until,
        scheduled_at = reminder.scheduled_at,
    }
end

local function sort_rows(rows, now)
    local function key(row)
        return deadline_epoch(row.task) or (row.task.reminder or {}).scheduled_at or now
    end
    table.sort(rows, function(a, b)
        local pa, pb = postponable(a.task), postponable(b.task)
        if pa ~= pb then
            return pa
        end
        local ka, kb = key(a), key(b)
        if ka ~= kb then
            return ka < kb
        end
        return tostring(a.task.id) < tostring(b.task.id)
    end)
end

local outcome_labels = {
    complete = { "Completed", "已完成" },
    archive = { "Archived", "已归档" },
    snooze = { "Snoozed until ", "稍后提醒于 " },
    postpone = { "Postponed to ", "已延期至 " },
}

local summary_labels = {
    complete = { "Completed %d", "已完成 %d 个" },
    archive = { "Archived %d", "已归档 %d 个" },
    snooze = { "Snoozed %d", "已稍后提醒 %d 个" },
    postpone = { "Postponed %d", "已延期 %d 个" },
}

local function outcome_text(action, result)
    local label = outcome_labels[action]
    local text = L(label[1], label[2])
    if action == "postpone" and type(result) == "table" then
        text = text .. require("todo.model").deadline_text(result)
    elseif action == "snooze" and type(result) == "table" and result.reminder then
        local at = result.reminder.snoozed_until or result.reminder.next_reminder_at
        text = text .. (at and os.date("%m-%d %H:%M", at) or "")
    end
    return text
end

function M.show(tasks, handlers)
    if current then
        current.close()
    end
    ensure_highlights()
    local hints = require("todo.ui.hints")
    local owner = { origin = remember_focus(), closed = false, rows = {} }
    current = owner
    local now = handlers.now or os.time
    local rows = owner.rows

    local function add_tasks(list)
        local added = 0
        for _, task in ipairs(list) do
            local existing
            for _, row in ipairs(rows) do
                if row.task.id == task.id then
                    existing = row
                    break
                end
            end
            if existing then
                existing.task, existing.outcome, existing.skipped = task, nil, nil
            else
                rows[#rows + 1] = { task = task }
                added = added + 1
            end
        end
        return added
    end
    add_tasks(tasks)
    sort_rows(rows, now())

    local function alive()
        return not owner.closed and current == owner
    end

    local function entry(key, label)
        return { key = key, label = label, group = L("Due reminders", "批量提醒") }
    end
    local function context()
        local entries = {
            entry("Space", L("Select / unselect", "选中／取消")),
            entry("*", L("Select all / none", "全选／全不选")),
            entry("d", L("Complete", "完成")),
            entry("p", L("Postpone deadline…", "延期截止时间…")),
            entry("s", L("Snooze reminder…", "稍后提醒…")),
            entry("a", L("Archive", "归档")),
            entry("P", L("Postpone all open", "全部延期")),
            entry("S", L("Snooze all open", "全部稍后提醒")),
        }
        vim.list_extend(entries, require("todo.ui.history").actions())
        entries[#entries + 1] = entry("q / Esc", L("Close (rest remind later)", "关闭（其余稍后再提醒）"))
        return { title = L("Due reminders", "批量提醒"), actions = entries }
    end

    local function counts()
        local done = 0
        for _, row in ipairs(rows) do
            if row.outcome then
                done = done + 1
            end
        end
        return done, #rows
    end

    local function title_text()
        local done, total = counts()
        return " " .. L(string.format("%d reminders due", total), string.format("%d 个提醒到期", total)) .. " "
            .. (done > 0 and (L("· handled ", "· 已处理 ") .. done .. "/" .. total .. " ") or "")
    end

    local function width_of()
        return math.max(30, math.min(96, vim.o.columns - 6))
    end

    local function row_line(row, width)
        local task = row.task
        local mark = row.outcome and "✓" or row.skipped and "!" or row.selected and "●" or "○"
        local prio = "P" .. tostring(task.priority or 2)
        local meta
        local due = deadline_epoch(task)
        local reference = now()
        if task.kind == "notice" then
            local at = (task.reminder or {}).scheduled_at
            meta = L("notice", "通知") .. (at and (" · " .. os.date("%m-%d %H:%M", at)) or "")
        elseif due and due <= reference then
            meta = L("overdue ", "逾期 ") .. short_span(reference - due) .. " · " .. os.date("%m-%d %H:%M", due)
        elseif due then
            meta = L("due ", "截止 ") .. os.date("%m-%d %H:%M", due)
        else
            meta = L("reminder", "提醒")
        end
        local meta_width = math.min(28, math.max(14, vim.fn.strdisplaywidth(meta)))
        local title_width = math.max(8, width - meta_width - 12)
        return string.format("  %s %s  %s  %s", mark, prio, fit(task.title, title_width), fit(meta, meta_width))
    end

    local popup
    local render

    local function row_at_cursor()
        if not popup or not popup.winid or not vim.api.nvim_win_is_valid(popup.winid) then
            return nil
        end
        local line = vim.api.nvim_win_get_cursor(popup.winid)[1]
        return rows[line - HEADER_LINES], line - HEADER_LINES
    end

    local function move_to(index)
        if popup and popup.winid and vim.api.nvim_win_is_valid(popup.winid) and #rows > 0 then
            index = math.max(1, math.min(#rows, index))
            vim.api.nvim_win_set_cursor(popup.winid, { index + HEADER_LINES, 2 })
        end
    end

    local function next_open(from)
        for index = from, #rows do
            if not rows[index].outcome then
                return index
            end
        end
        for index = 1, #rows do
            if not rows[index].outcome then
                return index
            end
        end
        return from
    end

    render = function()
        if not alive() or not popup or not vim.api.nvim_buf_is_valid(popup.bufnr) then
            return
        end
        local width = vim.api.nvim_win_is_valid(popup.winid) and vim.api.nvim_win_get_width(popup.winid) or width_of()
        local done, total = counts()
        local summary = done == total
                and L("  All handled — U to undo, q to close", "  全部处理完毕 —— U 撤回，q 关闭")
            or L(
                "  Space select · p postpone · s snooze · d complete · a archive",
                "  Space 选中 · p 延期 · s 稍后提醒 · d 完成 · a 归档"
            )
        local lines = { summary, "" }
        for _, row in ipairs(rows) do
            lines[#lines + 1] = row_line(row, width)
        end
        lines[#lines + 1] = ""
        local hint_first = #lines
        vim.list_extend(lines, hints.lines(context().actions, width, 3))
        vim.bo[popup.bufnr].modifiable = true
        vim.api.nvim_buf_set_lines(popup.bufnr, 0, -1, false, lines)
        vim.bo[popup.bufnr].modifiable = false
        vim.api.nvim_buf_clear_namespace(popup.bufnr, ns, 0, -1)
        vim.api.nvim_buf_set_extmark(popup.bufnr, ns, 0, 0, { end_col = #lines[1], hl_group = "TodoMuted" })
        for index, row in ipairs(rows) do
            local lnum = index + HEADER_LINES - 1
            local text = lines[lnum + 1]
            if row.outcome then
                vim.api.nvim_buf_set_extmark(popup.bufnr, ns, lnum, 6, { end_col = #text, hl_group = "TodoBatchDone" })
                vim.api.nvim_buf_set_extmark(popup.bufnr, ns, lnum, 2, { end_col = 5, hl_group = "TodoSuccess" })
                vim.api.nvim_buf_set_extmark(popup.bufnr, ns, lnum, 0, {
                    virt_lines = { { { "      → " .. row.outcome.text, "TodoSuccess" } } },
                })
            elseif row.skipped then
                vim.api.nvim_buf_set_extmark(popup.bufnr, ns, lnum, 0, {
                    virt_lines = { { { "      ! " .. row.skipped, "TodoError" } } },
                })
            else
                if row.selected then
                    vim.api.nvim_buf_set_extmark(popup.bufnr, ns, lnum, 0, { end_col = #text, hl_group = "TodoSelected" })
                end
                local prio = tonumber(row.task.priority) or 2
                vim.api.nvim_buf_set_extmark(popup.bufnr, ns, lnum, 6, {
                    end_col = 8,
                    hl_group = "TodoPriority" .. math.max(0, math.min(3, prio)),
                })
                local meta_col = text:find(L("overdue", "逾期"), 1, true)
                if meta_col then
                    vim.api.nvim_buf_set_extmark(popup.bufnr, ns, lnum, meta_col - 1, {
                        end_col = #text,
                        hl_group = "TodoUrgencyOverdue",
                    })
                end
            end
        end
        hints.highlight(popup.bufnr, hint_first, #lines)
        local height = #lines
        for _, row in ipairs(rows) do
            if row.outcome or row.skipped then
                height = height + 1
            end
        end
        pcall(function()
            popup:update_layout({
                size = { width = width_of(), height = math.max(1, math.min(height, vim.o.lines - 4)) },
            })
            popup.border:set_text("top", title_text(), "center")
        end)
    end

    local function close()
        if owner.closed then
            return
        end
        owner.closed = true
        if owner.help then
            pcall(function()
                owner.help:unmount()
            end)
            owner.help = nil
        end
        if owner.transient then
            pcall(function()
                owner.transient:unmount()
            end)
            owner.transient = nil
        end
        if popup then
            pcall(function()
                popup:unmount()
            end)
        end
        if current == owner then
            current = nil
        end
        restore_focus(owner.origin)
        local ids = {}
        for _, row in ipairs(rows) do
            ids[#ids + 1] = row.task.id
        end
        if handlers.on_close then
            handlers.on_close(ids)
        end
    end
    owner.close = close

    local function focus_list()
        if alive() and popup and popup.winid and vim.api.nvim_win_is_valid(popup.winid) then
            vim.api.nvim_set_current_win(popup.winid)
        end
    end

    local function targets()
        local selected = {}
        for _, row in ipairs(rows) do
            if row.selected and not row.outcome then
                selected[#selected + 1] = row
            end
        end
        if #selected > 0 then
            return selected
        end
        local row = row_at_cursor()
        if row and not row.outcome then
            return { row }
        end
        return {}
    end

    local function open_rows()
        return vim.tbl_filter(function(row)
            return not row.outcome
        end, rows)
    end

    -- Applies one action to every target row as a single undo step and
    -- reports a single summary instead of one notification per task.
    local function run(action, list, value)
        if #list == 0 then
            vim.notify(L("Nothing left to handle here", "这里没有待处理的提醒"), vim.log.levels.INFO)
            return
        end
        local applied, skipped, failures = 0, 0, {}
        local function body()
            for index, row in ipairs(list) do
                local row_value = value
                if type(value) == "function" then
                    row_value = value(index)
                end
                local ok, result, errors = handlers.apply(row.task, action, row_value)
                if ok and result then
                    applied = applied + 1
                    local after = type(result) == "table" and result or (handlers.get and handlers.get(row.task.id))
                    row.outcome = {
                        action = action,
                        text = outcome_text(action, after),
                        footprint = after and footprint(after) or nil,
                    }
                    row.skipped, row.selected = nil, false
                    row.last_outcome = row.outcome
                    if after then
                        row.task = after
                    end
                else
                    skipped = skipped + 1
                    local fresh = handlers.get and handlers.get(row.task.id)
                    if errors and errors.revision and fresh then
                        row.task = fresh
                        row.skipped = L("Changed elsewhere; press again to retry", "已在别处修改，再按一次重试")
                    else
                        row.skipped = handlers.error_text and handlers.error_text(ok, result, errors)
                            or L("Failed", "处理失败")
                    end
                    failures[#failures + 1] = row.task.title
                end
            end
        end
        if handlers.batch and #list > 1 then
            handlers.batch(body)
        else
            body()
        end
        if handlers.after_change then
            handlers.after_change()
        end
        local _, index = row_at_cursor()
        render()
        move_to(next_open(index or 1))
        local label = summary_labels[action]
        local message = L(label[1], label[2]):format(applied)
        if skipped > 0 then
            message = message .. L(", skipped ", "，跳过 ") .. skipped
        end
        vim.notify(message, skipped > 0 and vim.log.levels.WARN or vim.log.levels.INFO)
    end

    local function ask_duration(title, initial, on_value)
        local input
        input = Input({
            relative = "editor",
            position = "50%",
            size = { width = math.max(10, math.min(58, vim.o.columns - 6)) },
            border = { style = config.get().ui.float.border, text = { top = " " .. title .. " " } },
            zindex = 220,
        }, {
            default_value = initial,
            on_submit = function(value)
                owner.transient = nil
                local seconds = duration.parse(value)
                if seconds and seconds > 0 and seconds < math.huge then
                    vim.schedule(function()
                        focus_list()
                        on_value(seconds)
                    end)
                else
                    vim.notify(require("todo.i18n").t("invalid_duration"), vim.log.levels.ERROR)
                    vim.schedule(focus_list)
                end
            end,
            on_close = function()
                owner.transient = nil
                vim.schedule(focus_list)
            end,
        })
        owner.transient = input
        input:mount()
        for _, key in ipairs({ "q", "<Esc>" }) do
            vim.keymap.set("n", key, function()
                input:unmount()
            end, { buffer = input.bufnr, silent = true })
        end
        vim.keymap.set({ "n", "i" }, "<C-q>", function()
            vim.schedule(function()
                input:unmount()
            end)
        end, { buffer = input.bufnr, silent = true })
    end

    -- Quick-choice menu. on_value receives seconds, { at = epoch }, or for
    -- spread choices a function(index) returning each row's { at = epoch }.
    local function pick(title, options, count, on_value)
        local menu
        menu = require("todo.ui.quick_menu").open({
            title = title,
            options = options,
            on_pick = function(option)
                if owner.transient == menu then
                    owner.transient = nil
                end
                focus_list()
                if not option or not alive() then
                    return
                end
                if option.custom then
                    ask_duration(title, option.custom, on_value)
                elseif option.spread then
                    local reminders = config.get().reminders
                    local targets =
                        quick_time.spread(now(), count, option.spread, reminders.postpone_time, reminders.spread)
                    on_value(function(index)
                        return { at = targets[index] }
                    end)
                elseif option.at then
                    on_value({ at = option.at })
                else
                    on_value(option.seconds)
                end
            end,
        })
        owner.transient = menu
    end

    local function postpone(list)
        local eligible = vim.tbl_filter(function(row)
            return postponable(row.task)
        end, list)
        local rejected = #list - #eligible
        if #eligible == 0 then
            vim.notify(require("todo.i18n").t("postpone_ineligible"), vim.log.levels.WARN)
            return
        end
        local title = #eligible > 1 and L("Postpone " .. #eligible .. " tasks", "延期 " .. #eligible .. " 个任务")
            or L("Postpone", "延期")
        local reminders = config.get().reminders
        local options = quick_time.postpone_options(now(), reminders.postpone_time, {
            count = #eligible,
            spread = reminders.spread,
        })
        pick(title, options, #eligible, function(value)
            run("postpone", eligible, value)
            if rejected > 0 then
                vim.notify(
                    L(rejected .. " cannot be postponed (snooze them instead)", rejected .. " 个不能延期（可改用稍后提醒）"),
                    vim.log.levels.WARN
                )
            end
        end)
    end

    local function snooze(list)
        if #list == 0 then
            return run("snooze", list)
        end
        local title = #list > 1 and L("Snooze " .. #list .. " reminders", "稍后提醒 " .. #list .. " 项")
            or L("Snooze", "稍后提醒")
        pick(title, quick_time.snooze_options(now(), config.get().reminders.postpone_time), #list, function(value)
            run("snooze", list, value)
        end)
    end

    -- After undo/redo, re-read every row so its strike-through follows the
    -- real task state (an undone postpone reopens the row, redo strikes it).
    local function resync()
        if not handlers.get then
            return
        end
        for _, row in ipairs(rows) do
            local fresh = handlers.get(row.task.id)
            if fresh then
                if row.outcome and not vim.deep_equal(footprint(fresh), row.outcome.footprint) then
                    row.outcome = nil
                elseif not row.outcome and row.last_outcome and vim.deep_equal(footprint(fresh), row.last_outcome.footprint) then
                    row.outcome = row.last_outcome
                end
                if row.outcome then
                    row.last_outcome = row.outcome
                end
                row.task = fresh
                row.skipped = nil
            end
        end
        render()
    end

    function owner.append(list)
        if not alive() then
            return
        end
        local added = add_tasks(list)
        render()
        if added > 0 then
            vim.notify(
                L(added .. " more reminder(s) added to the list", "又有 " .. added .. " 个提醒加入列表"),
                vim.log.levels.INFO
            )
        end
    end

    local width = width_of()
    popup = Popup({
        relative = "editor",
        position = "50%",
        size = { width = width, height = math.max(1, math.min(#rows + 8, vim.o.lines - 4)) },
        enter = true,
        border = {
            style = config.get().ui.float.border,
            text = { top = title_text(), top_align = "center" },
        },
        buf_options = { buftype = "nofile", bufhidden = "wipe", swapfile = false },
        win_options = {
            wrap = false,
            cursorline = true,
            winhighlight = "Normal:NormalFloat,FloatBorder:TodoPriority0",
        },
        zindex = 200,
    })
    owner.component = popup
    popup:mount()
    vim.cmd("stopinsert")
    render()
    move_to(1)

    local bufnr = popup.bufnr
    local map = function(key, cb, mode)
        vim.keymap.set(mode or "n", key, cb, { buffer = bufnr, silent = true, nowait = true })
    end
    vim.api.nvim_create_autocmd("CursorMoved", {
        buffer = bufnr,
        callback = function()
            if not popup.winid or not vim.api.nvim_win_is_valid(popup.winid) or #rows == 0 then
                return
            end
            local line = vim.api.nvim_win_get_cursor(popup.winid)[1]
            local clamped = math.max(HEADER_LINES + 1, math.min(#rows + HEADER_LINES, line))
            if clamped ~= line then
                vim.api.nvim_win_set_cursor(popup.winid, { clamped, 2 })
            end
        end,
    })
    map("<Space>", function()
        local row, index = row_at_cursor()
        if row and not row.outcome then
            row.selected = not row.selected
            render()
        end
        move_to((index or 0) + 1)
    end)
    map("<Space>", function()
        local a, b = vim.fn.line("v"), vim.fn.line(".")
        vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
        for line = math.min(a, b), math.max(a, b) do
            local row = rows[line - HEADER_LINES]
            if row and not row.outcome then
                row.selected = not row.selected
            end
        end
        render()
    end, "x")
    map("*", function()
        local open = open_rows()
        local all = #open > 0
        for _, row in ipairs(open) do
            all = all and row.selected
        end
        for _, row in ipairs(open) do
            row.selected = not all
        end
        render()
    end)
    map("d", function()
        run("complete", targets())
    end)
    map("a", function()
        run("archive", targets())
    end)
    map("p", function()
        postpone(targets())
    end)
    map("s", function()
        snooze(targets())
    end)
    map("P", function()
        postpone(open_rows())
    end)
    map("S", function()
        snooze(open_rows())
    end)
    map("U", function()
        require("todo.ui.history").perform("undo")
        resync()
    end)
    map("<C-r>", function()
        require("todo.ui.history").perform("redo")
        resync()
    end)
    for _, key in ipairs({ "q", "<Esc>", "<C-q>" }) do
        map(key, close)
    end
    hints.attach(bufnr, context, { owner = owner })
    vim.api.nvim_create_autocmd("BufWipeout", {
        buffer = bufnr,
        once = true,
        callback = function()
            vim.schedule(close)
        end,
    })

    return { append = owner.append, close = close }
end

function M.close()
    if current then
        current.close()
    end
end

function M.inspect_state()
    return current
end

return M
