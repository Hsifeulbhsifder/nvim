-- Helpers shared by the remark.nvim exporters in this config (remark_gerrit, remark_gitlab, remark_review).
-- Exporters run in a coroutine so ssh/glab calls don't freeze the editor.
local M = {}

function M.notify(msg, level)
  vim.notify("remark: " .. msg, level or vim.log.levels.INFO)
end

local function resume(label, co, ...)
  local ok, err = coroutine.resume(co, ...)
  if not ok then
    M.notify(label .. " export failed: " .. tostring(err), vim.log.levels.ERROR)
  end
end

-- runs fn in a coroutine, errors are reported as "<label> export failed: ..."
function M.async(label, fn)
  local co = coroutine.create(fn)
  M.labels = M.labels or setmetatable({}, { __mode = "k" })
  M.labels[co] = label
  resume(label, co)
end

local function current_label()
  return M.labels and M.labels[coroutine.running()] or "remark"
end

-- runs cmd and yields until it exits, returns stdout or nil + error. opts: { stdin, cwd }
function M.run(cmd, opts)
  opts = opts or {}
  local co, label = coroutine.running(), current_label()
  local ok, err = pcall(
    vim.system,
    cmd,
    { text = true, stdin = opts.stdin, cwd = opts.cwd, timeout = 30000 },
    function(res)
      vim.schedule(function()
        resume(label, co, res)
      end)
    end
  )
  if not ok then
    return nil, tostring(err)
  end
  local res = coroutine.yield()
  if res.code ~= 0 then
    local stderr = vim.trim(res.stderr or "")
    local stdout = vim.trim(res.stdout or "")
    return nil, stderr ~= "" and stderr or stdout ~= "" and stdout or ("exited w/ code " .. res.code)
  end
  return res.stdout
end

function M.must(out, err)
  if not out then
    error(err, 0)
  end
  return vim.trim(out)
end

-- vim.ui.select that also works w/ pickers that answer later (the default one answers straight away)
function M.select(items, opts)
  local co, label = coroutine.running(), current_label()
  local answered, choice, waiting = false, nil, false
  vim.ui.select(items, opts, function(c)
    if waiting then
      resume(label, co, c)
    else
      answered, choice = true, c
    end
  end)
  if answered then
    return choice
  end
  waiting = true
  return coroutine.yield()
end

function M.git_root()
  local out = vim.fn.systemlist({ "git", "rev-parse", "--show-toplevel" })
  if vim.v.shell_error ~= 0 or not out[1] then
    return nil
  end
  return vim.uv.fs_realpath(out[1]) or out[1]
end

function M.remote_urls(root)
  local lines = vim.fn.systemlist({ "git", "-C", root, "remote", "-v" })
  if vim.v.shell_error ~= 0 then
    return {}
  end
  local out = {}
  for _, l in ipairs(lines) do
    local url = l:match("^%S+%s+(%S+)")
    if url then
      table.insert(out, url)
    end
  end
  return out
end

-- path relative to the repo root, nil for non-file buffers (diffview:// etc.) and files outside the repo
function M.repo_path(root, path)
  if path:match("^%a[%w+.-]*://") then
    return nil, nil
  end
  local abs = vim.fn.fnamemodify(path, ":p")
  return vim.fs.relpath(root, vim.uv.fs_realpath(abs) or abs), abs
end

function M.label(path, c)
  if not c.start_line then
    return path
  elseif c.start_line == c.end_line then
    return string.format("%s:%d", path, c.start_line)
  end
  return string.format("%s:%d-%d", path, c.start_line, c.end_line)
end

-- folded = { { label, body } }, for remarks that can't go inline
function M.folded_message(header, folded)
  if #folded == 0 then
    return nil
  end
  local lines = { header, "" }
  for _, f in ipairs(folded) do
    local text = vim.split(f.body, "\n", { plain = true })
    table.insert(lines, string.format("- %s: %s", f.label, text[1]))
    for i = 2, #text do
      table.insert(lines, "  " .. text[i])
    end
  end
  return table.concat(lines, "\n")
end

-- the line numbers come from the working tree, so they only match the review if the commented files are clean.
-- paths = { [repo-relative path] = absolute path }
function M.dirty_warnings(root, paths)
  local warnings = {}
  local rel = vim.tbl_keys(paths)
  if #rel == 0 then
    return warnings
  end
  local status = M.run(vim.list_extend({ "git", "-C", root, "status", "--porcelain", "--" }, rel))
  if status and vim.trim(status) ~= "" then
    table.insert(warnings, "commented files have uncommitted changes, line numbers might not match")
  end
  for _, abs in pairs(paths) do
    local bufnr = vim.fn.bufnr(abs)
    if bufnr ~= -1 and vim.bo[bufnr].modified then
      table.insert(warnings, "commented files have unsaved changes, line numbers might not match")
      break
    end
  end
  return warnings
end

return M