-- Requires Neovim and a checkout of kevinhwang91/promise-async.
-- `make test NVIM=/path/to/nvim PROMISE_ASYNC=/path/to/promise-async` runs both drivers.
vim.opt.runtimepath:prepend(vim.env.UFO_TEST_ROOT or vim.fn.getcwd())
vim.opt.runtimepath:prepend(vim.env.PROMISE_ASYNC or 'build/promise-async')

-- Exercise the Vim-command fallback on the same LuaJIT build as the FFI driver.
if vim.env.UFO_TEST_DRIVER == 'nonffi' then
    local savedJit = jit
    jit = nil
    require('ufo.fold.driver')
    jit = savedJit
end

local api = vim.api
local cmd = vim.cmd
local fn = vim.fn
local ufo = require('ufo')
ufo.setup({
    provider_selector = function()
        -- Supply ranges synchronously below so provider timing cannot affect assertions.
        return function() return {} end
    end
})
local manager = require('ufo.fold.manager')

local function eq(expected, actual, message)
    assert(vim.deep_equal(expected, actual), ('%s: expected %s, got %s'):format(
        message, vim.inspect(expected), vim.inspect(actual)))
end

local function fresh()
    cmd('silent! only!')
    vim.o.foldlevelstart = 0
    cmd('enew!')
    vim.wo.foldmethod = 'manual'
    vim.wo.foldenable = true
    vim.wo.foldminlines = 0
    local lines = {}
    for i = 1, 30 do
        lines[i] = ('line %d'):format(i)
    end
    api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.bo.filetype = 'lua'
    ufo.attach()
    assert(manager:get(api.nvim_get_current_buf()), 'test buffer was not attached')
end

local function range(first, last)
    return {startLine = first - 1, endLine = last - 1}
end

local function apply(ranges)
    -- Redraw populates ufo's closed-fold extmarks, as it would in an interactive session.
    cmd('redraw!')
    assert(manager:applyFoldRanges(api.nvim_get_current_buf(), ranges) ~= -1,
        'fold ranges were not applied')
    cmd('redraw!')
end

local function closed(first, last)
    eq(first, fn.foldclosed(first), 'closed fold start')
    eq(last, fn.foldclosedend(first), 'closed fold end')
end

local function opened(line)
    eq(-1, fn.foldclosed(line), 'open fold at line ' .. line)
    assert(fn.foldlevel(line) > 0, 'expected an existing fold at line ' .. line)
end

local tests = {
    {'foldlevelstart=0 keeps initial folds closed', function()
        eq(0, vim.wo.foldlevel, 'initial foldlevel')
        apply({range(1, 4), range(6, 9)})
        closed(1, 4)
        closed(6, 9)
    end},
    {'zM then zo survives an edit and preserves other closed folds', function()
        local ranges = {range(1, 4), range(6, 9)}
        apply(ranges)
        cmd('normal! zM')
        cmd('1foldopen')
        opened(1)
        closed(6, 9)
        cmd('redraw!')
        api.nvim_buf_set_text(0, 1, 0, 1, 1, {'L'})
        apply(ranges)
        opened(1)
        closed(6, 9)
        eq(0, vim.wo.foldlevel, 'foldlevel after refresh')
    end},
    {'a new disjoint range remains closed on a later update', function()
        apply({range(1, 4)})
        cmd('normal! zM')
        cmd('1foldopen')
        apply({range(1, 4), range(6, 9)})
        opened(1)
        closed(6, 9)
    end},
    {'a new nested range is not mistaken for its open parent', function()
        apply({range(1, 10)})
        cmd('normal! zM')
        cmd('1foldopen')
        apply({range(1, 10), range(3, 6)})
        opened(1)
        closed(3, 6)
    end},
    {'a new ancestor stays closed around a previously open fold', function()
        apply({range(3, 6)})
        cmd('3foldopen')
        apply({range(1, 10), range(3, 6)})
        closed(1, 10)
        eq(2, fn.foldlevel(3), 'nested depth under new ancestor')
    end},
    {'an open parent and closed child survive a refresh', function()
        local ranges = {range(1, 10), range(3, 6)}
        apply(ranges)
        cmd('normal! zM')
        cmd('1foldopen')
        opened(1)
        closed(3, 6)
        apply(ranges)
        opened(1)
        closed(3, 6)
    end},
    {'open nested folds sharing a start survive a refresh', function()
        local ranges = {range(1, 10), range(1, 5)}
        apply(ranges)
        cmd('1foldopen!')
        opened(1)
        eq(2, fn.foldlevel(1), 'nested fold depth')
        apply(ranges)
        opened(1)
        opened(7)
        eq(2, fn.foldlevel(1), 'nested fold depth after refresh')
    end},
    {'an open parent and closed child sharing a start retain both folds', function()
        local ranges = {range(1, 10), range(1, 5)}
        apply(ranges)
        cmd('normal! zM')
        cmd('1foldopen')
        closed(1, 5)
        opened(7)
        apply(ranges)
        closed(1, 5)
        opened(7)
        eq(2, fn.foldlevel(1), 'nested fold depth after refresh')
    end},
    {'duplicate and unordered ranges retain the intended fold depth', function()
        local ranges = {range(1, 10), range(12, 20), range(3, 6), range(1, 10)}
        apply(ranges)
        cmd('1foldopen!')
        apply(ranges)
        opened(1)
        opened(3)
        closed(12, 20)
        eq(1, fn.foldlevel(1), 'outer fold depth')
        eq(2, fn.foldlevel(3), 'inner fold depth')
    end},
    {'an open fold follows lines inserted before it', function()
        apply({range(6, 9), range(11, 14)})
        cmd('normal! zM')
        cmd('6foldopen')
        cmd('redraw!')
        api.nvim_buf_set_lines(0, 0, 0, false, {'new prefix'})
        apply({range(7, 10), range(12, 15)})
        opened(7)
        closed(12, 15)
        api.nvim_buf_set_lines(0, 0, 1, false, {})
        apply({range(6, 9), range(11, 14)})
        opened(6)
        closed(11, 14)
    end},
    {'existing open native folds survive the first ufo application', function()
        cmd('1,4fold')
        cmd('1foldopen')
        apply({range(1, 4), range(6, 9)})
        opened(1)
        closed(6, 9)
    end},
    {'split windows retain their own open folds', function()
        api.nvim_buf_set_name(0, fn.tempname() .. '.lua')
        local ranges = {range(1, 4), range(6, 9)}
        apply(ranges)
        cmd('normal! zM')
        cmd('1foldopen')
        local first = api.nvim_get_current_win()
        cmd('split')
        local second = api.nvim_get_current_win()
        cmd('normal! zM')
        cmd('6foldopen')
        apply(ranges)
        closed(1, 4)
        opened(6)
        api.nvim_set_current_win(first)
        apply(ranges)
        opened(1)
        closed(6, 9)
        api.nvim_set_current_win(second)
        closed(1, 4)
        opened(6)
    end},
    {'probing open folds preserves the cursor and window view', function()
        local ranges = {range(1, 10), range(12, 20)}
        apply(ranges)
        cmd('1foldopen')
        cmd('12foldopen')
        api.nvim_win_set_cursor(0, {14, 3})
        cmd('normal! zt')
        cmd('redraw!')
        local view = fn.winsaveview()
        apply(ranges)
        eq(view, fn.winsaveview(), 'window view after refresh')
        opened(1)
        opened(12)
    end},
    {'configured closed kinds override a previously open native fold', function()
        vim.bo.filetype = 'ufo_test_closed_kind'
        manager.closeKindsMap.ufo_test_closed_kind = {'comment'}
        cmd('6,9fold')
        cmd('6foldopen')
        local comment = range(6, 9)
        comment.kind = 'comment'
        apply({comment})
        closed(6, 9)
    end},
    {'a high foldlevel still opens new folds', function()
        vim.wo.foldlevel = 99
        apply({range(1, 4), range(6, 9)})
        opened(1)
        opened(6)
        eq(99, vim.wo.foldlevel, 'high foldlevel after refresh')
    end},
    {'a high foldlevel preserves an explicitly closed child after edits', function()
        vim.wo.foldlevel = 99
        local ranges = {range(3, 6), range(1, 10)}
        apply(ranges)
        cmd('3foldclose')
        closed(3, 6)
        cmd('redraw!')
        api.nvim_buf_set_text(0, 1, 0, 1, 1, {'L'})
        apply(ranges)
        opened(1)
        closed(3, 6)
        eq(99, vim.wo.foldlevel, 'high foldlevel after refresh')
    end},
}

local failures = {}
for _, test in ipairs(tests) do
    local ok, err = xpcall(function()
        fresh()
        test[2]()
    end, debug.traceback)
    if not ok then
        table.insert(failures, test[1] .. '\n' .. err)
    end
end
ufo.disable()
if #failures > 0 then
    io.stderr:write(table.concat(failures, '\n\n') .. '\n')
    cmd('cquit')
else
    print(('%d fold tests passed (%s)'):format(#tests, vim.env.UFO_TEST_DRIVER or 'default'))
    cmd('qa!')
end
