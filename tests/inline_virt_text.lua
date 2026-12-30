-- Inline virtual text (inlay hints, markview icons, ...) must stay on a closed fold line.
-- Run: nvim --headless --clean -l tests/inline_virt_text.lua (from the repository root)
vim.opt.rtp:prepend('.')
local api = vim.api
local bufnr = api.nvim_get_current_buf()
api.nvim_buf_set_lines(bufnr, 0, -1, false, {'foo'})
local ns = api.nvim_create_namespace('test')
for _, m in ipairs({{0, '<A>'}, {2, '<B>'}, {2, '<b>'}, {3, '<C>'}}) do
    api.nvim_buf_set_extmark(bufnr, ns, 0, m[1], {virt_text = {{m[2]}}, virt_text_pos = 'inline'})
end
-- a deleted mark with invalidate=true is not on screen
local gone = api.nvim_buf_set_extmark(bufnr, ns, 0, 1, {virt_text = {{'gone'}}, virt_text_pos = 'inline',
    end_col = 2, invalidate = true})
api.nvim_buf_set_text(bufnr, 0, 1, 0, 2, {'o'})
assert(api.nvim_buf_get_extmark_by_id(bufnr, ns, gone, {details = true})[3].invalid)

local render = require('ufo.render')
local virtText = render.captureVirtText(bufnr, 'foo', 1, false, {ns}, 0)
local text = table.concat(vim.tbl_map(function(c) return c[1] end, virtText))
assert(text == '<A>fo<B><b>o<C>', 'got ' .. text)
