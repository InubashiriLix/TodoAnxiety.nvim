-- Small keyboard menu of quick choices (postpone / snooze targets). Each
-- option has a key; Enter picks the line under the cursor, which starts on
-- the option flagged `default`. on_pick(option) receives nil on cancel.
local config = require("todo.config")
local Popup = require("nui.popup")

local M = {}
local ns = vim.api.nvim_create_namespace("TodoQuickMenu")

function M.open(opts)
    local options = opts.options
    local lines, default_line, width = {}, 1, 30
    for index, option in ipairs(options) do
        lines[index] = string.format("  [%s] %s", option.key, option.label)
        width = math.max(width, vim.fn.strdisplaywidth(lines[index]) + 2)
        if option.default then
            default_line = index
        end
    end
    width = math.min(width, math.max(20, vim.o.columns - 6))
    local menu = Popup({
        relative = "editor",
        position = "50%",
        size = { width = width, height = #lines },
        enter = true,
        border = {
            style = config.get().ui.float.border,
            text = { top = " " .. opts.title .. " ", top_align = "center" },
        },
        buf_options = { buftype = "nofile", bufhidden = "wipe", swapfile = false },
        win_options = { cursorline = true, winhighlight = "Normal:NormalFloat,FloatBorder:TodoBorder" },
        zindex = opts.zindex or 220,
    })
    menu:mount()
    vim.cmd("stopinsert")
    vim.api.nvim_buf_set_lines(menu.bufnr, 0, -1, false, lines)
    vim.bo[menu.bufnr].modifiable = false
    for index, option in ipairs(options) do
        vim.api.nvim_buf_set_extmark(menu.bufnr, ns, index - 1, 2, {
            end_col = 4 + #option.key,
            hl_group = "TodoHintKey",
        })
    end
    vim.api.nvim_win_set_cursor(menu.winid, { default_line, 0 })
    local done = false
    local function finish(option)
        if done then
            return
        end
        done = true
        pcall(function()
            menu:unmount()
        end)
        opts.on_pick(option)
    end
    menu.finish = finish
    local function map(key, cb)
        vim.keymap.set("n", key, cb, { buffer = menu.bufnr, silent = true, nowait = true })
    end
    for _, option in ipairs(options) do
        map(option.key, function()
            finish(option)
        end)
    end
    map("<CR>", function()
        finish(options[vim.api.nvim_win_get_cursor(menu.winid)[1]])
    end)
    for _, key in ipairs({ "q", "<Esc>", "<C-q>" }) do
        map(key, function()
            finish(nil)
        end)
    end
    vim.api.nvim_create_autocmd("WinLeave", {
        buffer = menu.bufnr,
        once = true,
        callback = function()
            vim.schedule(function()
                finish(nil)
            end)
        end,
    })
    return menu
end

return M
