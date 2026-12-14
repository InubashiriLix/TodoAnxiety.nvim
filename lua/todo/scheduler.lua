local M = {}
M.__index = M

local function default_timer()
    return (vim.uv or vim.loop).new_timer()
end

function M.new(service, opts)
    opts = opts or {}
    return setmetatable({
        service = service,
        now = opts.now or os.time,
        timer = opts.timer or default_timer(),
        presenter = opts.presenter or function(task, callback)
            require("todo.ui.reminder_popup").show(task, callback)
        end,
        dismiss = opts.dismiss or function()
            require("todo.ui.reminder_popup").close()
        end,
        batch_presenter = opts.batch_presenter or function(tasks, handlers)
            return require("todo.ui.reminder_batch").show(tasks, handlers)
        end,
        batch_threshold = opts.batch_threshold,
        play_sound = opts.play_sound or function()
            require("todo.sound").play(require("todo.config").get().reminders.sound)
        end,
        queue = {},
        pending_ids = {},
        presenting = false,
        running = false,
    }, M)
end

local function error_key(errors)
    return errors and errors.revision and "postpone_conflict"
        or errors and errors.eligible and "postpone_ineligible"
        or errors and errors.duration and "postpone_invalid"
        or errors and errors.id and "postpone_not_found"
end

local function error_text(ok, result, errors)
    local i18n = require("todo.i18n")
    local key = error_key(errors)
    return key and i18n.t(key) or i18n.t("db_error", tostring(ok and vim.inspect(errors) or result))
end

-- Applies one reminder action to a presented task. Returns pcall-style
-- ok, result, errors; a task whose revision moved since it was presented
-- yields errors.revision = "conflict". `value` may be seconds or { at = epoch }.
function M:_apply(task, action, value)
    return pcall(function()
        if self.service.store and self.service.store.get and task.sync_revision then
            local current = self.service.store:get(task.id)
            if not current or current.sync_revision ~= task.sync_revision then
                return nil, { revision = "conflict" }
            end
        end
        local now = self.now()
        if action == "snooze" or action == "postpone" then
            value = require("todo.quick_time").resolve(value, now)
            if value == nil then
                return nil, { duration = "invalid" }
            end
        end
        if action == "complete" then
            return self.service:complete_reminder(task.id, now)
        elseif action == "archive" then
            return self.service:archive(task.id)
        elseif action == "snooze" then
            return self.service:snooze(task.id, value, now)
        elseif action == "postpone" then
            return self.service:postpone(task.id, value, now, task.sync_revision)
        end
        return true
    end)
end

function M:_batch_threshold()
    local value = self.batch_threshold
    if value == nil then
        local ok, cfg = pcall(function()
            return require("todo.config").get().reminders
        end)
        value = ok and cfg and cfg.batch_threshold
    end
    if type(value) ~= "number" or value < 2 then
        return nil
    end
    return value
end

function M:_present_batch()
    local tasks = self.queue
    self.queue = {}
    self.presenting = true
    self.batch_ids = {}
    for _, task in ipairs(tasks) do
        self.batch_ids[task.id] = true
    end
    self.play_sound(tasks[1])
    local closed = false
    local handle = self.batch_presenter(tasks, {
        now = self.now,
        get = function(id)
            return self.service.store and self.service.store.get and self.service.store:get(id) or nil
        end,
        apply = function(task, action, value)
            return self:_apply(task, action, value)
        end,
        error_text = error_text,
        batch = function(fn)
            if self.service.batch then
                return self.service:batch(fn)
            end
            return fn()
        end,
        after_change = function()
            pcall(function()
                require("todo.ui.panel").refresh()
            end)
            self:reschedule()
        end,
        on_close = function()
            closed = true
            for id in pairs(self.batch_ids or {}) do
                self.pending_ids[id] = nil
            end
            self.batch, self.batch_ids = nil, nil
            self.presenting = false
            self:reconcile()
            self:reschedule()
            self:_drain()
        end,
    })
    if not closed then
        self.batch = handle or { append = function() end, close = function() end }
    end
end

function M:_drain()
    if self.batch then
        if #self.queue > 0 then
            local tasks = self.queue
            self.queue = {}
            for _, task in ipairs(tasks) do
                self.batch_ids[task.id] = true
            end
            self.batch.append(tasks)
        end
        return
    end
    if self.presenting or #self.queue == 0 then
        return
    end
    local threshold = self:_batch_threshold()
    if threshold and #self.queue >= threshold then
        return self:_present_batch()
    end
    local task = table.remove(self.queue, 1)
    self.presenting = true
    self.active_task = task
    self.play_sound(task)
    self.presenter(task, function(action, value)
        local ok, result, errors = self:_apply(task, action, value)
        -- A stale presentation only blocks postpone; other actions on a task
        -- that changed elsewhere are silently ignored (previous behavior).
        if ok and not result and errors and errors.revision and action ~= "postpone" then
            result, errors = true, nil
        end
        if not ok or not result then
            vim.notify(error_text(ok, result, errors), vim.log.levels.ERROR)
        elseif action == "postpone" and type(result) == "table" then
            vim.notify(
                require("todo.i18n").t("postponed", require("todo.model").deadline_text(result)),
                vim.log.levels.INFO
            )
        end

        pcall(function()
            require("todo.ui.panel").refresh()
        end)
        self.pending_ids[task.id] = nil
        self.presenting = false
        self.active_task = nil
        if action == "postpone" and ok and result then
            self:reconcile()
        end
        self:reschedule()
        self:_drain()
    end)
end

function M:reconcile()
    local function valid(task)
        local current = self.service.store:get(task.id)
        return current
            and current.sync_revision == task.sync_revision
            and not current.archived_at
            and current.reminder
            and current.reminder.enabled
            and (current.status == "todo" or current.status == "in_progress")
    end
    self.queue = vim.tbl_filter(function(task)
        if valid(task) then
            return true
        end
        self.pending_ids[task.id] = nil
        return false
    end, self.queue)
    if self.active_task and not valid(self.active_task) then
        self.dismiss()
    end
    if self.running then
        self:tick()
    end
end

function M:tick()
    if not self.running then
        return
    end
    local now = self.now()
    pcall(function()
        local workspace = self.service.store.workspace
        if workspace then
            require("todo.routines").run(workspace, self.service, os.date("%Y-%m-%d", now))
        end
    end)
    for _, task in ipairs(self.service:due_reminders(now)) do
        if not self.pending_ids[task.id] then
            local marked = self.service:mark_reminded(task.id, now)
            if marked then
                self.pending_ids[task.id] = true
                self.queue[#self.queue + 1] = marked
            end
        end
    end
    self:reschedule()
    self:_drain()
end

function M:reschedule()
    if not self.running then
        return
    end
    self.timer:stop()
    local next_at = self.service:next_reminder_time()
    if not next_at then
        return
    end
    local seconds = next_at - self.now()
    local delay = seconds <= 0 and next(self.pending_ids) and 30000
        or math.max(10, math.min(2147483647, seconds * 1000))
    self.timer:start(
        delay,
        0,
        vim.schedule_wrap(function()
            self:tick()
        end)
    )
end

function M:start()
    if self.running then
        self:reschedule()
        return
    end
    self.running = true
    self:tick()
end

function M:stop()
    self.running = false
    self.queue = {}
    if self.active_task then
        self.dismiss()
    end
    if self.batch then
        self.batch.close()
        self.batch, self.batch_ids, self.presenting = nil, nil, false
    end
    self.pending_ids = {}
    self.timer:stop()
    if not self.timer:is_closing() then
        self.timer:close()
    end
end

return M
