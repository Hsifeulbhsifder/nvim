-- Clipboard provider that copies to another Mac's clipboard through a Rex host.
-- Rex doesn't forward OSC 52 from a remote server to the Mac app, so each yank is
-- pushed with `rex -S <host> run -- pbcopy`. Rex caps requests at 64 KiB, so text is
-- sent as base64 chunks appended to a temp file on the Mac, then piped to pbcopy.
-- Yanks also go to the local clipboard, and paste reads from the local clipboard.

local M = {}

local SESSION = "clipboard-sync" -- empty Rex session on the Mac that hosts the copy commands
local CHUNK = 48000 -- base64 bytes per request; a multiple of 4 so each chunk decodes alone
local SCRIPT = [[printf %s "$3" | base64 -D >> "$2" && if [ "$1" = last ]; then pbcopy < "$2"; rm -f "$2"; fi]]

local host
local busy, pending = false, nil
local counter = 0
local last = { text = nil, regtype = "v" }

local function rex(args, on_exit)
  vim.system(vim.list_extend({ "rex", "-S", host }, args), { text = true }, vim.schedule_wrap(on_exit))
end

local function send(text)
  busy = true
  counter = counter + 1
  local file = string.format("/tmp/nvim-clip-%s-%d-%d", vim.fn.hostname(), vim.fn.getpid(), counter)
  local b64 = vim.base64.encode(text)
  local chunks = {}
  for i = 1, math.max(#b64, 1), CHUNK do
    chunks[#chunks + 1] = b64:sub(i, i + CHUNK - 1)
  end

  local function finish(err)
    if err then
      vim.notify("Copy to " .. host .. " failed: " .. vim.trim(err), vim.log.levels.WARN)
    end
    busy = false
    if pending then
      local next_text = pending
      pending = nil
      send(next_text)
    end
  end

  local function step(i, created)
    local mode = i == #chunks and "last" or "more"
    local cmd = { "--shell=none", "--", "/bin/sh", "-c", SCRIPT, "sh", mode, file, chunks[i] }
    rex(vim.list_extend({ "run", "--wait", "--focus=false", "-s", SESSION }, cmd), function(res)
      if res.code ~= 0 and i == 1 and not created and (res.stderr or ""):find("not found") then
        -- First use on this Mac: create the session (it stays around once empty), then retry.
        return rex({ "new", SESSION, "--shell=none", "--", "true" }, function(res2)
          if res2.code ~= 0 then
            return finish(res2.stderr)
          end
          step(1, true)
        end)
      end
      if res.code ~= 0 then
        return finish(res.stderr ~= "" and res.stderr or ("exit " .. res.code))
      end
      if i == #chunks then
        finish()
      else
        step(i + 1, created)
      end
    end)
  end

  step(1, false)
end

local function copy(lines, regtype)
  local text = table.concat(lines, "\n") -- linewise yanks already end with an empty line
  last = { text = text, regtype = regtype }
  vim.system({ "pbcopy" }, { stdin = text })
  if busy then
    pending = text -- only the newest yank matters
  else
    send(text)
  end
end

local function paste()
  local text = vim.fn.system({ "pbpaste" })
  -- Keep the register type (e.g. linewise) when the clipboard still holds our last yank.
  if text == last.text and last.regtype == "V" then
    return { vim.split(text:sub(1, -2), "\n"), "V" }
  elseif text == last.text then
    return { vim.split(text, "\n"), last.regtype }
  end
  return vim.split(text, "\n")
end

---@param remote string Rex host label, as shown by `rex hosts`
function M.setup(remote)
  host = remote
  vim.opt.clipboard = "unnamedplus"
  vim.g.clipboard = {
    name = "rex:" .. remote,
    copy = { ["+"] = copy, ["*"] = copy },
    paste = { ["+"] = paste, ["*"] = paste },
  }
end

return M
