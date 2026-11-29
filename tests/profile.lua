-- Run after normal plugin startup with the checkout on 'runtimepath'.
assert(vim.v.vim_did_enter == 1, "profile ran before VimEnter completed")
assert(vim.v.errmsg == "", vim.v.errmsg)
assert(vim.o.loadplugins and #vim.api.nvim_get_runtime_file("lua/neorex.lua", false) == 1)
assert(vim.fn.exists(":Neorex") == 2, "the command was not available after startup")

local function modules_unloaded()
  for name in pairs(package.loaded) do
    assert(name ~= "neorex" and not vim.startswith(name, "neorex."), "loaded " .. name .. " before first use")
  end
end

modules_unloaded()
for _, script in ipairs(vim.fn.getscriptinfo()) do
  local path = vim.fs.relpath(vim.fn.getcwd(), script.name)
  assert(not path or path == "plugin/neorex.lua", "startup sourced " .. script.name)
end

vim.cmd("leftabove vsplit")
local left = vim.api.nvim_get_current_win()
vim.cmd.wincmd("l")
local right = vim.api.nvim_get_current_win()
local visits = 0
vim.api.nvim_create_autocmd("WinEnter", {
  callback = function()
    visits = visits + 1
  end,
})

dofile("tests/mappings.lua")
modules_unloaded()

local function press(key)
  vim.api.nvim_feedkeys(key, "mx", false)
end

local start = vim.uv.hrtime()
press("\8")
local first_us = (vim.uv.hrtime() - start) / 1000
assert(vim.api.nvim_get_current_win() == left)
assert(first_us < 100000, ("first mapped move took %.1f ms"):format(first_us / 1000))
press("\12")

local samples = {}
for batch = 1, 9 do
  start = vim.uv.hrtime()
  for _ = 1, 500 do
    press("\8")
    press("\12")
  end
  samples[batch] = (vim.uv.hrtime() - start) / (1000 * 1000)
end
assert(visits == 9002 and vim.api.nvim_get_current_win() == right)
assert(vim.v.errmsg == "", vim.v.errmsg)
assert(vim.fn.filereadable(vim.env.NEOREX_CALLS) == 0, "local movement contacted Rex")
table.sort(samples)
assert(samples[5] < 1000, ("warm mapped move took %.1f ms/key"):format(samples[5] / 1000))
local report = ("Command registered at startup without loading its modules. First mapped move %.1f us. Warm median %.1f us/key (9 x 1000 moves)."):format(
  first_us,
  samples[5]
)
assert(vim.fn.writefile({ report }, vim.env.NEOREX_REPORT) == 0)
