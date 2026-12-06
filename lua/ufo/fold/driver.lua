local cmd = vim.cmd
local fn = vim.fn

local utils = require('ufo.utils')

local function convertToFoldRanges(ranges, rowPairs)
    -- just check the last range only to filter out same ranges
    local lastStartLine, lastEndLine
    local foldRanges = {}
    local minLines = vim.wo.foldminlines
    for _, r in ipairs(ranges) do
        local startLine, endLine = r.startLine, r.endLine
        if not rowPairs[startLine] and endLine - startLine >= minLines and
            (lastStartLine ~= startLine or lastEndLine ~= endLine) then
            lastStartLine, lastEndLine = startLine, endLine
            table.insert(foldRanges, {startLine + 1, endLine + 1})
        end
    end
    return foldRanges
end

local function prepareFoldRanges(ranges, rowPairs, level)
    local foldRanges = convertToFoldRanges(ranges, level == 0 and {} or rowPairs)
    local closedRanges = {}
    for row, endRow in pairs(rowPairs) do
        table.insert(closedRanges, {row + 1, endRow + 1})
    end
    if level == 0 then
        -- Build the complete tree before restoring open folds. In particular, a
        -- closed child can share its start line with an open parent.
        vim.list_extend(foldRanges, closedRanges)
        closedRanges = {}
        table.sort(foldRanges, function(a, b)
            return a[1] == b[1] and a[2] < b[2] or a[1] > b[1]
        end)
        for i = #foldRanges, 2, -1 do
            local a, b = foldRanges[i - 1], foldRanges[i]
            if a[1] == b[1] and a[2] == b[2] then
                table.remove(foldRanges, i)
            end
        end
    end
    return foldRanges, closedRanges
end

local function getOpenFoldRanges(foldRanges, rowPairs)
    local opened, visited = {}, {}
    for _, r in ipairs(foldRanges) do
        local lnum = r[1]
        if not visited[lnum] and fn.foldlevel(lnum) > 0 then
            visited[lnum] = true
            local startLine, endLine = fn.foldclosed(lnum), fn.foldclosedend(lnum)
            local count = 0
            -- Closing at this line reveals the exact bounds of each open
            -- ancestor, even when a closed child has the same start line.
            -- Restore them immediately so other candidates see the same tree.
            while true do
                cmd(('%dfoldclose'):format(lnum))
                local s, e = fn.foldclosed(lnum), fn.foldclosedend(lnum)
                if s == startLine and e == endLine then
                    break
                end
                opened[s] = opened[s] or {}
                opened[s][e] = true
                startLine, endLine = s, e
                count = count + 1
            end
            for _ = 1, count do
                cmd(('%dfoldopen'):format(lnum))
            end
        end
    end
    local res = {}
    -- foldRanges is ordered inner-first for creation; reopen outer-first.
    for i = #foldRanges, 1, -1 do
        local r = foldRanges[i]
        if opened[r[1]] and opened[r[1]][r[2]] and rowPairs[r[1] - 1] ~= r[2] - 1 then
            table.insert(res, r)
        end
    end
    return res
end

local function restoreOpenFolds(ranges)
    for _, r in ipairs(ranges) do
        -- A newly added closed ancestor must keep its default state, even if
        -- it now contains a fold that used to be open.
        if fn.foldclosed(r[1]) == r[1] and fn.foldclosedend(r[1]) == r[2] then
            cmd(('%dfoldopen'):format(r[1]))
        end
    end
end

---@type UfoFoldDriverNonFFI|UfoFoldDriverFFI
local FoldDriver

local tmpname
local tmpFD

---@class UfoFoldDriverBase
---@field _tmpname string
---@field _tmpFD userdata
local FoldDriverBase = {}
FoldDriverBase.__index = FoldDriverBase

function FoldDriverBase:getTmpHandle()
    if not tmpFD then
        tmpFD = assert(io.open(tmpname, 'r'))
    end
    return tmpFD
end

function FoldDriverBase:getFoldsAndClosedInfo(winid)
    local vop = vim.o.viewoptions
    local foundFolds = vop:find('folds', 1, true) ~= nil
    if not foundFolds then
        cmd('noa set viewoptions+=folds')
    end
    utils.winCall(winid, function()
        cmd('mkview! ' .. tmpname)
    end)
    if not foundFolds then
        cmd('noa set viewoptions=' .. vop)
    end
    local fd = self:getTmpHandle()
    fd:seek('set')
    local pairs = {}
    local closed = {}
    local lastLine
    local flag = 0
    for line in fd:lines() do
        if flag == 1 then
            local s, e = line:match('(%d+),(%d+)fold$')
            if s then
                s, e = tonumber(s), tonumber(e)
                ---@diagnostic disable-next-line: need-check-nil
                pairs[s] = e
            else
                flag = 2
            end
        elseif flag == 2 then
            if line:match('! zc$') then
                local s = tonumber(lastLine)
                if s then
                    table.insert(closed, s)
                end
            end
        else
            if flag == 0 and line:match('! zE$') then
                flag = 1
            end
        end
        lastLine = line
    end
    return pairs, closed
end

---@class UfoFoldDriverFFI:UfoFoldDriverBase
---@field _wffi UfoWffi
local FoldDriverFFI = {}
FoldDriverFFI.__index = FoldDriverFFI
setmetatable(FoldDriverFFI, FoldDriverBase)

function FoldDriverFFI:new(wffi)
    local o = setmetatable({}, self)
    self._wffi = wffi
    return o
end

---
---@param winid number
---@param ranges UfoFoldingRange
---@param rowPairs table<number, number>
function FoldDriverFFI:createFolds(winid, ranges, rowPairs)
    utils.winCall(winid, function()
        local wo = vim.wo
        local level = wo.foldlevel
        local foldRanges, closedRanges = prepareFoldRanges(ranges, rowPairs, level)
        local view = level == 0 and utils.saveView(0)
        local openRanges = level == 0 and getOpenFoldRanges(foldRanges, rowPairs)
        self._wffi.clearFolds(winid)
        self._wffi.createFolds(winid, foldRanges)
        wo.foldmethod = 'manual'
        wo.foldenable = true
        wo.foldlevel = level
        self._wffi.createFolds(winid, closedRanges)
        if openRanges then
            restoreOpenFolds(openRanges)
            utils.restView(0, view)
        end
    end)
end

---@class UfoFoldDriverNonFFI:UfoFoldDriverBase
local FoldDriverNonFFI = {}
FoldDriverNonFFI.__index = FoldDriverNonFFI
setmetatable(FoldDriverNonFFI, FoldDriverBase)

function FoldDriverNonFFI:new()
    local o = setmetatable({}, self)
    return o
end

---
---@param winid number
---@param ranges UfoFoldingRange
---@param rowPairs table<number, number>
function FoldDriverNonFFI:createFolds(winid, ranges, rowPairs)
    utils.winCall(winid, function()
        local level = vim.wo.foldlevel
        local cmds = {}
        local foldRanges, closedRanges = prepareFoldRanges(ranges, rowPairs, level)
        local view = utils.saveView(0)
        local openRanges = level == 0 and getOpenFoldRanges(foldRanges, rowPairs)
        for _, r in ipairs(foldRanges) do
            table.insert(cmds, ('%d,%d:fold'):format(r[1], r[2]))
        end
        cmd('norm! zE')
        utils.restView(0, view)
        table.insert(cmds, 'setl foldmethod=manual')
        table.insert(cmds, 'setl foldenable')
        table.insert(cmds, 'setl foldlevel=' .. level)
        table.sort(closedRanges, function(a, b)
            return a[1] == b[1] and a[2] < b[2] or a[1] > b[1]
        end)
        for _, r in ipairs(closedRanges) do
            table.insert(cmds, ('%d,%dfold'):format(r[1], r[2]))
        end
        cmd(table.concat(cmds, '|'))
        if openRanges then
            restoreOpenFolds(openRanges)
            utils.restView(0, view)
        end
    end)
end

local function init()
    tmpname = fn.tempname()
    if jit ~= nil then
        FoldDriver = FoldDriverFFI:new(require('ufo.wffi'))
    else
        FoldDriver = FoldDriverNonFFI:new()
    end
end

init()

return FoldDriver
