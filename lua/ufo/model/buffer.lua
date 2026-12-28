local event = require('ufo.lib.event')

local api = vim.api

---@class UfoBuffer
---@field bufnr number
---@field attached boolean
---@field bt string
---@field ft string
---@field _syntax string
---@field _lines table<number, string|boolean> A list of string or boolean
local Buffer = {}

function Buffer:new(bufnr)
    local o = setmetatable({}, self)
    self.__index = self
    o.bufnr = bufnr
    o:reload()
    return o
end

function Buffer:reload()
    self._changedtick = api.nvim_buf_get_changedtick(self.bufnr)
    self._lines = {}
    for _ = 1, api.nvim_buf_line_count(self.bufnr) do
        table.insert(self._lines, false)
    end
end

function Buffer:dispose()
    self.attached = false
    self.bt = nil
    self.ft = nil
end

function Buffer:attach()
    local bt = self:buftype()
    if bt == 'terminal' or bt == 'prompt' then
        return false
    end
    ---@diagnostic disable: redefined-local, unused-local
    self.attached = api.nvim_buf_attach(self.bufnr, false, {
        on_lines = function(name, bufnr, changedtick, firstLine, lastLine,
                            lastLineUpdated, byteCount)
            if not self.attached then
                return true
            end
            if firstLine == lastLine and lastLine == lastLineUpdated and byteCount == 0 then
                return
            end
            -- TODO upstream bug
            -- set foldmethod=expr && change lines from floating window will fire `on_lines`,
            -- skip if changedtick is unchanged
            if self._changedtick == changedtick then
                return
            end
            self._changedtick = changedtick
            self._lines = self:handleLinesChanged(self._lines, firstLine, lastLine, lastLineUpdated)
            event:emit('BufLinesChanged', bufnr, changedtick, firstLine, lastLine,
                lastLineUpdated, byteCount)
        end,
        on_changedtick = function(name, bufnr, changedtick)
            self._changedtick = changedtick
        end,
        on_detach = function(name, bufnr)
            event:emit('BufDetach', bufnr)
        end,
        on_reload = function(name, bufnr)
            self:reload()
            event:emit('BufReload', bufnr)
        end
    })
    ---@diagnostic enable: redefined-local, unused-local
    if self.attached then
        event:emit('BufAttach', self.bufnr)
    end
    return self.attached
end

---lower is less than or equal to lnum
---@param lines table<number, any|boolean>
---@param lnum number
---@param endLnum number
---@return table[]
function Buffer:buildMissingHunk(lines, lnum, endLnum)
    local hunks = {}
    local s, e
    local cnt = 0
    for i = lnum, endLnum do
        if not lines[i] then
            cnt = cnt + 1
            if not s then
                s = i
            end
            e = i
        elseif e then
            table.insert(hunks, {s, e})
            s, e = nil, nil
        end
    end
    if e then
        table.insert(hunks, {s, e})
    end
    -- scan backward
    if #hunks > 0 then
        local firstHunk = hunks[1]
        local fhLnum = firstHunk[1]
        if fhLnum == lnum then
            local i = lnum - 1
            while i > 0 do
                if lines[i] then
                    break
                end
                i = i - 1
            end
            fhLnum = i + 1
            cnt = cnt + lnum - fhLnum
            firstHunk[1] = fhLnum
            lnum = fhLnum
        end
    end
    if cnt > (endLnum - lnum) / 4 and #hunks > 2 then
        hunks = {{lnum, endLnum}}
    end
    return hunks
end

function Buffer:sliceLines(lines, firstLine, lastLine, lastLineUpdated)
    local newLines = {}
    for i = 1, firstLine do
        table.insert(newLines, lines[i])
    end
    for _ = firstLine + 1, lastLineUpdated do
        table.insert(newLines, false)
    end
    for i = lastLine + 1, #lines do
        table.insert(newLines, lines[i])
    end
    return newLines
end

---
---@param lines any[]
---@param firstLine number
---@param lastLine number
---@param lastLineUpdated number
---@return any[]
function Buffer:handleLinesChanged(lines, firstLine, lastLine, lastLineUpdated)
    local delta = lastLineUpdated - lastLine
    if delta == 0 then
        for i = firstLine + 1, lastLine do
            lines[i] = false
        end
    elseif delta > 0 then
        if #lines > 800 and delta > 10 then
            lines = self:sliceLines(lines, firstLine, lastLine, lastLineUpdated)
        else
            for i = firstLine + 1, lastLine do
                lines[i] = false
            end
            for i = firstLine + 1, firstLine + delta do
                table.insert(lines, i, false)
            end
        end
    else
        if #lines > 800 and -delta > 10 then
            lines = self:sliceLines(lines, firstLine, lastLine, lastLineUpdated)
        else
            for i = lastLine, lastLineUpdated + 1, -1 do
                table.remove(lines, i)
            end
            for i = firstLine + 1, lastLineUpdated do
                lines[i] = false
            end
        end
        if #lines == 0 then
            lines = {false}
        end
    end
    return lines
end

---
---@return number
function Buffer:changedtick()
    return self._changedtick
end

---
---@return string
function Buffer:filetype()
    if self.attached and not self.ft then
        self.ft = vim.bo[self.bufnr].ft
    end
    return self.ft
end

---
---@return string
function Buffer:buftype()
    if self.attached and not self.bt then
        self.bt = vim.bo[self.bufnr].bt
    end
    return self.bt
end

function Buffer:syntax()
    if self.attached and not self.syntax then
        self._syntax = vim.bo[self.bufnr].syntax
    end
    return self._syntax
end

---
---@return number
function Buffer:lineCount()
    if self:buftype() == 'quickfix' then
        self:reload()
    end
    return #self._lines
end

---@param lnum number
---@param endLnum? number
---@return string[]
function Buffer:lines(lnum, endLnum)
    local lineCount = self:lineCount()
    -- A buffer can grow before the on_lines callback is attached.
    if lnum > lineCount and api.nvim_buf_line_count(self.bufnr) >= lnum then
        self:reload()
        lineCount = self:lineCount()
    end
    assert(lineCount >= lnum, 'index out of bounds')
    local res = {}
    endLnum = endLnum and endLnum or lnum
    if endLnum < 0 then
        endLnum = lineCount + endLnum + 1
    end
    for _, hunk in ipairs(self:buildMissingHunk(self._lines, lnum, endLnum)) do
        local hs, he = hunk[1], hunk[2]
        local lines = api.nvim_buf_get_lines(self.bufnr, hs - 1, he, true)
        for i = hs, he do
            self._lines[i] = lines[i - hs + 1]
        end
    end
    for i = lnum, endLnum do
        table.insert(res, self._lines[i])
    end
    return res
end

return Buffer
