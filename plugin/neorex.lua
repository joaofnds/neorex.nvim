vim.api.nvim_create_user_command("Neorex", function(command)
  require("neorex.commands").execute(command.fargs, command.range > 0)
end, {
  nargs = "*",
  range = true,
  desc = "Focus a split or pane, or operate a Rex runner",
  complete = function(lead, line, cursor)
    return require("neorex.commands").complete(lead, line, cursor)
  end,
})
