local directions = { h = "left", j = "down", k = "up", l = "right" }
local terminal = "com.superlogical.terminal"
-- Add your executable's lowercase basename here if you renamed Neovim.
local editor_names = { nvim = true, nvimdiff = true, lvim = true, [".nvim-wrapped"] = true }

local function basename(path)
  return (path or ""):lower():gsub("%.exe$", ""):match("([^/\\]+)$")
end

---@param block_id string?
local function pass_to_editor(block_id)
  if not block_id then
    return true
  end

  local process = rex.block.call(terminal, "process", { block_id = block_id })
  if not process then
    local details = rex.session.describe_block({ block_id = block_id })
    local creator = details and details.block.creator_name
    return not creator or creator == terminal
  end

  local fg = process.foreground
  if not fg then
    return not process.last_exit
  end

  local path, invoked = basename(fg.path), basename(fg.invoked_path)
  if path or invoked then
    return editor_names[path] or editor_names[invoked]
  end

  local name = basename(fg.name) or basename(fg.argv0)
  return not name or editor_names[name]
end

for key, direction in pairs(directions) do
  rex.bind("ctrl+" .. key, function(ctx)
    if pass_to_editor(ctx.block_id) then
      return false
    end

    local moved, err = rex.session.focus_direction({ direction = direction })
    assert(moved, err)
    return true
  end)
end
