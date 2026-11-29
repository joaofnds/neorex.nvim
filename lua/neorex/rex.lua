local M = {}

function M.inside()
  return (vim.env.REX_BLOCK or "") ~= "" and (vim.env.REX_SERVER or "") ~= ""
end

function M.run(args, stdin)
  local bin_dir = vim.env.REX_BIN_DIR
  local cli = "rex"
  if bin_dir and bin_dir ~= "" then
    cli = vim.fs.joinpath(bin_dir, "rex")
  end

  local argv = { cli, "--autostart=false", "--timeout=750ms" }
  vim.list_extend(argv, args)

  local started, process = pcall(vim.system, argv, { stdin = stdin })
  if not started then
    return nil, tostring(process)
  end

  local result = process:wait(1000)
  if not result or result.code == 124 then
    return nil, "timed out waiting for rex"
  end

  if result.signal ~= 0 then
    return nil, "rex terminated by signal " .. result.signal
  end

  if result.code ~= 0 then
    local detail = vim.trim(result.stderr)
    if detail == "" then
      detail = "rex exited with code " .. result.code
    end

    return nil, detail
  end

  return result.stdout
end

function M.request(args, stdin)
  local output, err = M.run(args, stdin)
  if not output then
    return nil, err
  end

  return true
end

function M.call(method, args)
  local command = { "api", "call", "-s", vim.env.REX_BLOCK, method }
  if args then
    table.insert(command, vim.json.encode(args))
  end
  return M.request(command)
end

return M
