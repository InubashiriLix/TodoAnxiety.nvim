-- Pure helpers for the quick postpone / snooze choices offered by the batch
-- reminder window. Options carry either a relative `seconds` value or an
-- absolute `at` epoch; absolute targets are resolved against the scheduler's
-- clock at apply time so minute rounding never drifts past the chosen time.
local M = {}

local DAY = 86400

local function L(en, zh)
    return require("todo.config").get().language == "zh-CN" and zh or en
end

function M.parse_clock(value)
    local hh, mm = tostring(value or ""):match("^(%d%d?):(%d%d)$")
    hh, mm = tonumber(hh), tonumber(mm)
    if not hh or hh > 23 or mm > 59 then
        return nil
    end
    return hh, mm
end

-- Epoch for hh:mm local time, `days` calendar days after `now`'s date.
function M.at(now, days, hh, mm)
    local t = os.date("*t", now)
    return os.time({ year = t.year, month = t.month, day = t.day + days, hour = hh, min = mm, sec = 0 })
end

-- Next occurrence of weekday `wday` (os.date convention: 1 = Sunday) at hh:mm
-- that is strictly in the future.
function M.next_weekday(now, wday, hh, mm)
    local days = (wday - os.date("*t", now).wday) % 7
    local target = M.at(now, days, hh, mm)
    if target <= now then
        target = M.at(now, days + 7, hh, mm)
    end
    return target
end

local weekdays_zh = { "周日", "周一", "周二", "周三", "周四", "周五", "周六" }

local function stamp(epoch)
    local t = os.date("*t", epoch)
    local day = L(os.date("%a", epoch), weekdays_zh[t.wday])
    return string.format("%s %s", os.date("%m-%d", epoch), day)
end

function M.postpone_options(now, clock, opts)
    opts = opts or {}
    local hh, mm = M.parse_clock(clock)
    if not hh then
        hh, mm = 9, 0
    end
    local time = string.format("%02d:%02d", hh, mm)
    local tomorrow = M.at(now, 1, hh, mm)
    local friday = M.next_weekday(now, 6, hh, mm)
    -- "Next Monday" always means the first Monday after today (never today).
    local monday_days = (2 - os.date("*t", now).wday) % 7
    local monday = M.at(now, monday_days == 0 and 7 or monday_days, hh, mm)
    local options = {
        { key = "1", label = L("+1 day (default)", "+1 天（默认）"), seconds = DAY, default = true },
        { key = "h", label = L("+1 hour", "+1 小时"), seconds = 3600 },
        { key = "t", label = L("Tomorrow ", "明天 ") .. time .. "  " .. stamp(tomorrow), at = tomorrow },
        { key = "f", label = L("Friday ", "周五 ") .. time .. "  " .. stamp(friday), at = friday },
        { key = "w", label = L("Next Monday ", "下周一 ") .. time .. "  " .. stamp(monday), at = monday },
    }
    -- Spreading only makes sense for several tasks at once.
    if (opts.count or 1) > 1 then
        local spread = opts.spread or {}
        local days = spread.workdays or 3
        local step = spread.step_minutes or 30
        options[#options + 1] = {
            key = "x",
            label = L(
                string.format("Spread over %d workdays (%s, every %dm)", days, time, step),
                string.format("错开到 %d 个工作日（%s 起，间隔 %d 分钟）", days, time, step)
            ),
            spread = "workdays",
        }
        options[#options + 1] = {
            key = "i",
            label = L(
                string.format("Tomorrow from %s, every %dm", time, step),
                string.format("明天 %s 起每隔 %d 分钟", time, step)
            ),
            spread = "interval",
        }
    end
    options[#options + 1] = { key = "c", label = L("Custom duration…", "自定义时长…"), custom = opts.custom or "1d" }
    return options
end

local function is_workday(epoch)
    local wday = os.date("*t", epoch).wday
    return wday ~= 1 and wday ~= 7
end

-- Absolute targets for `count` tasks so they do not all come due together.
--   "workdays": distribute evenly over the next `workdays` Mon–Fri days after
--               today, staggering tasks that share a day by `step_minutes`.
--   "interval": tomorrow at `clock`, then one task every `step_minutes`.
-- Earlier list positions get earlier targets.
function M.spread(now, count, mode, clock, spread)
    spread = spread or {}
    local hh, mm = M.parse_clock(clock)
    if not hh then
        hh, mm = 9, 0
    end
    local step = (spread.step_minutes or 30) * 60
    local targets = {}
    if mode == "interval" then
        local base = M.at(now, 1, hh, mm)
        for index = 1, count do
            targets[index] = base + (index - 1) * step
        end
        return targets
    end
    local days, offset = {}, 1
    local wanted = math.max(1, spread.workdays or 3)
    while #days < wanted do
        local day = M.at(now, offset, hh, mm)
        if is_workday(day) then
            days[#days + 1] = day
        end
        offset = offset + 1
    end
    local used = {}
    for index = 1, count do
        local slot = math.floor((index - 1) * #days / count) + 1
        used[slot] = (used[slot] or 0) + 1
        targets[index] = days[slot] + (used[slot] - 1) * step
    end
    return targets
end

function M.snooze_options(now, clock, opts)
    opts = opts or {}
    local hh, mm = M.parse_clock(clock)
    if not hh then
        hh, mm = 9, 0
    end
    local tomorrow = M.at(now, 1, hh, mm)
    return {
        { key = "1", label = L("15 minutes", "15 分钟"), seconds = 900 },
        { key = "2", label = L("1 hour (default)", "1 小时（默认）"), seconds = 3600, default = true },
        { key = "3", label = L("3 hours", "3 小时"), seconds = 3 * 3600 },
        {
            key = "t",
            label = L("Tomorrow ", "明天 ") .. string.format("%02d:%02d", hh, mm) .. "  " .. stamp(tomorrow),
            at = tomorrow,
        },
        { key = "c", label = L("Custom duration…", "自定义时长…"), custom = opts.custom or "1h" },
    }
end

-- Converts an option value ({ at = epoch } or seconds) into positive seconds.
function M.resolve(value, now)
    if type(value) == "table" and value.at then
        local seconds = math.floor(value.at - now)
        return seconds > 0 and seconds or nil
    end
    return value
end

return M
