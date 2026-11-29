-- Register the README's exact mappings in tests without a plugin manager.
local readme = table.concat(vim.fn.readfile(vim.env.NEOREX_CHECKOUT .. "/README.md"), "\n")
local example = assert(readme:match('```lua\n(return {\n  "joaofnds/neorex.nvim",.-)\n```'))
local spec = assert(loadstring(example, "@README.md"))()
for _, key in ipairs(spec.keys) do
  vim.keymap.set(key.mode or "n", key[1], key[2], { desc = key.desc })
end
