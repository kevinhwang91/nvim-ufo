-- nvim --headless -u NONE -i NONE --cmd 'set rtp+=../promise-async' -c 'luafile tests/rightleft.lua' -c 'if v:errmsg != "" | cq | endif' -c 'qa!'
vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.cmd('set foldmethod=manual foldenable foldcolumn=1 nosplitright')
vim.cmd('highlight TestFirst cterm=bold gui=bold')
vim.cmd('highlight TestLast cterm=italic gui=italic')
vim.api.nvim_buf_set_lines(0, 0, -1, false, {'first', 'second', 'third', 'outside'})

local ufo = require('ufo')
ufo.setup({
    provider_selector = function()
        return ''
    end,
    fold_virt_text_handler = function()
        return {{'אב', 'TestFirst'}, {'גד', 'TestLast'}}
    end
})
assert(vim.wait(1000, function()
    return ufo.hasAttached()
end))
vim.cmd('1,3fold')

local function firstRow()
    vim.cmd('redraw!')
    local cells = {}
    for col = 1, vim.o.columns do
        cells[col] = vim.fn.screenstring(1, col)
    end
    return table.concat(cells)
end

assert(firstRow():find('אבגד'))
vim.cmd('setlocal rightleft')
assert(firstRow():find('דגבא'), 'rightleft hid the closed fold')
vim.cmd('setlocal norightleft')
assert(firstRow():find('אבגד'))
assert(vim.fn.screenattr(1, 2) ~= vim.fn.screenattr(1, 4), 'lost chunk highlights')
vim.cmd('vsplit')
vim.cmd('setlocal rightleft')
assert(firstRow():find('דגבא.*אבגד'), 'split windows must render independently')
vim.cmd('only')
vim.cmd('normal! zo')
assert(firstRow():find('tsrif'), 'opened fold still shows the overlay')
