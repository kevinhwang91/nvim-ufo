local api = vim.api

local M = {}

function M.getIdsByRange(bufnr, startRange, endRange, namespaces)
    local ids = {}
    for _, ns in pairs(namespaces or {}) do
        local marks = api.nvim_buf_get_extmarks(bufnr, ns, startRange, endRange, {})
        for _, m in ipairs(marks) do
            table.insert(ids, m[1])
        end
    end
    return ids
end

---
---@param bufnr number
---@param startRange number[]
---@param endRange number[]
---@param namespaces number[]
---@return table, table
function M.getHighlightsAndInlayByRange(bufnr, startRange, endRange, namespaces)
    local hlRes, inlayRes = {}, {}
    local startRow, startCol = startRange[1], startRange[2]
    local endRow, endCol = endRange[1], endRange[2]
    for _, ns in pairs(namespaces) do
        local marks = api.nvim_buf_get_extmarks(bufnr, ns, startRange, endRange, {details = true})
        for _, m in ipairs(marks) do
            local sr, sc, details = m[2], m[3], m[4]
            local er = details.end_row or sr
            local ec = details.end_col or (sc + 1)
            local hlGroup = details.hl_group
            local priority = details.priority or 4096
            local conceal = details.conceal
            if details.line_hl_group then
                local line = api.nvim_buf_get_lines(bufnr, sr, sr + 1, false)[1] or ''
                local left = sr == startRow and startCol or 0
                local right = sr == endRow and math.min(#line, endCol) or #line
                if left < right then
                    table.insert(hlRes, {sr, left, sr, right, details.line_hl_group, priority})
                end
            end
            if conceal then
                hlGroup = hlGroup or 'Normal'
            end
            if hlGroup then
                if er > endRow then
                    er, ec = endRow, endCol
                elseif er == endRow and ec > endCol then
                    er = endCol
                end
                table.insert(hlRes, {sr, sc, er, ec, hlGroup, priority, conceal})
            end
            if virtTextPos == 'inline' then
                table.insert(inlayRes, {sr, sc, details.virt_text, priority})
            end
        end
    end
    return hlRes, inlayRes
end

function M.setHighlight(bufnr, ns, row, col, endRow, endCol, hlGroup, priority)
    return api.nvim_buf_set_extmark(bufnr, ns, row, col, {
        end_row = endRow,
        end_col = endCol,
        hl_group = hlGroup,
        priority = priority
    })
end

function M.setVirtText(bufnr, ns, row, col, virtText, opts)
    opts = opts or {}
    local textPos = opts.virt_text_pos
    local winCol = not textPos and col == 0 and 0 or nil
    return api.nvim_buf_set_extmark(bufnr, ns, row, col, {
        id = opts.id,
        virt_text = virtText,
        virt_text_win_col = winCol,
        virt_text_pos = textPos or 'eol',
        priority = opts.priority or 10,
        hl_mode = opts.hl_mode or 'combine'
    })
end

return M
