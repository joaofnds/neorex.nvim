-- Exercise the mappings users actually copy from the README.
local readme = table.concat(vim.fn.readfile(vim.env.NEOREX_CHECKOUT .. "/README.md"), "\n")
for example in readme:gmatch("```lua\n(.-)\n```") do
  if example:find("vim.keymap.set", 1, true) then
    assert(loadstring(example, "@README.md"))()
  end
end
