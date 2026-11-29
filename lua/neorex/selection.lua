local M = {}

local function characterwise_lines(first, last)
  if first[2] == last[2] then
    return vim.fn.getregion(first, last)
  end

  -- Interior rows are whole lines. Read each endpoint within its own row
  -- so Neovim resolves partial tabs and virtual spaces in that row.
  local lines = vim.fn.getbufline("%", first[2], last[2])
  if first[3] <= #lines[1] then
    local eol = { 0, first[2], vim.v.maxcol, 0 }
    lines[1] = vim.fn.getregion(first, eol, { exclusive = true })[1]
  else
    lines[1] = ""
  end

  local start = { 0, last[2], 1, 0 }
  if vim.o.selection == "exclusive" and vim.deep_equal(start, last) then
    lines[#lines] = ""
  else
    lines[#lines] = vim.fn.getregion(start, last)[1]
  end

  return lines
end

local function characterwise(first, last)
  local lines = characterwise_lines(first, last)

  -- A physical end-of-line cell includes the newline when another row follows.
  local includes_end = vim.o.selection == "inclusive" or vim.deep_equal(first, last)
  if
    includes_end
    and vim.o.selection ~= "old"
    and last[2] < vim.fn.line("$")
    and vim.fn.getregion(last, last)[1] == ""
  then
    table.insert(lines, "")
  end

  return lines
end

local function visual_lines(mode)
  local first, last = vim.fn.getpos("v"), vim.fn.getpos(".")
  if first[2] > last[2] or (first[2] == last[2] and vim.fn.virtcol("v") > vim.fn.virtcol(".")) then
    first, last = last, first
  end
  if mode == "v" then
    return characterwise(first, last)
  end

  -- The two corners describe a fixed rectangle. Visual-block $ extends it
  -- to the widest line, including the starting position's virtual offset.
  if mode == "\22" and vim.fn.getcurpos()[5] == vim.v.maxcol then
    local left = math.min(vim.fn.virtcol("v", true)[1], vim.fn.virtcol(".", true)[1])
    local right = left
    for row = first[2], last[2] do
      right = math.max(right, vim.fn.virtcol({ row, "$", first[4] }, true)[2])
    end
    mode = mode .. (right - left + 1)
  end

  return vim.fn.getregion(first, last, { type = mode })
end

function M.visual_text()
  local mode = vim.fn.mode()
  if mode ~= "v" and mode ~= "V" and mode ~= "\22" then
    return nil
  end

  local lines = visual_lines(mode)
  for _, line in ipairs(lines) do
    if line:find("\n", 1, true) then
      return nil, "selection contains a NUL byte"
    end
  end

  return table.concat(lines, "\n")
end

return M
