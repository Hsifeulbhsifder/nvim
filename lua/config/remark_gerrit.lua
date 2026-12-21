-- Gerrit exporter for remark.nvim (`:RemarkExport gerrit`).
--
-- Gerrit's SSH API (`gerrit review --json`) publishes comments straight away (it can't make drafts), so the export
-- always asks first and can copy the command instead of running it. Before posting it checks for drift: HEAD has to
-- be an uploaded patch set, and the commented files must have no uncommitted or unsaved edits, otherwise remark's
-- line numbers won't match what Gerrit shows.
local util = require("config.remark_util")

local M = {}

-- 29418 is Gerrit's ssh port, the host name doesn't always say gerrit
function M.is_remote(url)
  return url:match("^ssh://[^/]*:29418/") ~= nil or url:match("^https://gerrit[^/]*/") ~= nil
end

-- { user, host, port, project } from ssh://[user@]host:port/project or https://host/[a/]project
function M.parse_remote(url)
  local user, host, port, project = url:match("^ssh://([^@/]+)@([^:/]+):(%d+)/(.+)$")
  if not host then
    host, port, project = url:match("^ssh://([^@:/]+):(%d+)/(.+)$")
  end
  if not host then
    host, project = url:match("^https://([^/]+)/(.+)$")
    project = project and project:gsub("^a/", "")
    port = host and "29418"
  end
  if not host then
    return nil
  end
  return { user = user, host = host, port = port, project = (project:gsub("%.git$", ""):gsub("/$", "")) }
end

function M.remote(root)
  for _, url in ipairs(util.remote_urls(root)) do
    if M.is_remote(url) then
      return M.parse_remote(url)
    end
  end
end

-- BatchMode so an expired session fails instead of hanging on a password prompt nobody can see
local function ssh_cmd(remote, args)
  local target = (remote.user and (remote.user .. "@") or "") .. remote.host
  return vim.list_extend({ "ssh", "-o", "BatchMode=yes", "-p", remote.port, target, "gerrit" }, args)
end

local function ssh(remote, args, stdin)
  local out, err = util.run(ssh_cmd(remote, args), { stdin = stdin })
  if not out then
    error(string.format("ssh to %s failed: %s (expired ssh credentials?)", remote.host, tostring(err)), 0)
  end
  return out
end

-- the change (and patch set) whose revision is HEAD, w/ that patch set's file list
local function find_change(remote, head)
  local out = ssh(remote, { "query", "--format=JSON", "--patch-sets", "--files", "commit:" .. head })
  for _, line in ipairs(vim.split(out, "\n", { trimempty = true })) do
    local ok, row = pcall(vim.json.decode, line, { luanil = { object = true } })
    if ok and row.type ~= "stats" and row.project == remote.project then
      local current, ps = 0, nil
      for _, p in ipairs(row.patchSets or {}) do
        current = math.max(current, tonumber(p.number))
        if p.revision == head then
          ps = p
        end
      end
      if ps then
        local files = {}
        for _, f in ipairs(ps.files or {}) do
          files[f.file] = true
        end
        return {
          number = row.number,
          url = row.url,
          status = row.status,
          patchset = tonumber(ps.number),
          current = current,
          files = files,
        }
      end
    end
  end
end

-- Gerrit only takes inline/file comments on files in the patch set, the rest go in the review message
function M.plan(review, root, files)
  local plan = { comments = {}, inline = 0, file = 0, folded = {}, paths = {} }
  for _, c in ipairs(review.comments) do
    local path, abs = util.repo_path(root, c.path)
    if path and files[path] then
      local ci = { message = c.text }
      if c.start_line then
        ci.line = c.end_line
        if c.start_line ~= c.end_line then
          local last = c.code and c.code[#c.code] or ""
          ci.range = { start_line = c.start_line, start_character = 0, end_line = c.end_line, end_character = #last }
        end
        plan.inline = plan.inline + 1
      else
        plan.file = plan.file + 1
      end
      plan.comments[path] = plan.comments[path] or {}
      table.insert(plan.comments[path], ci)
      plan.paths[path] = abs
    else
      table.insert(plan.folded, { label = util.label(path or c.path, c), body = c.text })
    end
  end
  return plan
end

function M.message(plan)
  return util.folded_message("Remarks on files that aren't in this patch set:", plan.folded)
end

local function check_drift(root, change, plan)
  local warnings = {}
  if change.status ~= "NEW" then
    table.insert(warnings, string.format("change %d is %s", change.number, change.status))
  end
  if change.patchset ~= change.current then
    table.insert(
      warnings,
      string.format(
        "HEAD is patch set %d but %d is current, comments will land on PS%d",
        change.patchset,
        change.current,
        change.patchset
      )
    )
  end
  return vim.list_extend(warnings, util.dirty_warnings(root, plan.paths))
end

local function save_input(change, input)
  local path = vim.fs.joinpath(vim.fn.stdpath("cache"), "remark", string.format("gerrit-%d.json", change.number))
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile({ input }, path)
  return path
end

local function export(review)
  local root = util.git_root()
  if not root then
    error("not in a git repo", 0)
  end
  local remote = M.remote(root)
  if not remote then
    error("no Gerrit remote in " .. root, 0)
  end
  local head = util.must(util.run({ "git", "-C", root, "rev-parse", "HEAD" }))

  util.notify("looking up HEAD on " .. remote.host .. "...")
  local change = find_change(remote, head)
  if not change then
    error(string.format("HEAD %s isn't a patch set on Gerrit yet, push it first", head:sub(1, 10)), 0)
  end

  local plan = M.plan(review, root, change.files)
  local warnings = check_drift(root, change, plan)
  local counts = string.format("%d inline, %d file, %d in the message", plan.inline, plan.file, #plan.folded)
  local input = vim.json.encode({
    message = M.message(plan),
    comments = plan.comments,
    -- remark keeps comments after exporting, so exporting again shouldn't post them twice
    omit_duplicate_comments = true,
  })
  local target = string.format("%d,%d", change.number, change.patchset)

  for _, w in ipairs(warnings) do
    util.notify(w, vim.log.levels.WARN)
  end
  local choice = util.select({ "Publish now", "Copy ssh command", "Cancel" }, {
    prompt = string.format(
      "%sPublish %s on change %d PS%d? Gerrit posts them right away (no drafts over ssh)",
      #warnings > 0 and ("WARNING: " .. table.concat(warnings, "; ") .. ". ") or "",
      counts,
      change.number,
      change.patchset
    ),
  })

  if choice == "Copy ssh command" then
    local file = save_input(change, input)
    local cmd = table.concat(ssh_cmd(remote, { "review", "--json", target }), " ") .. string.format(' < "%s"', file)
    vim.fn.setreg("+", cmd)
    util.notify(string.format("copied gerrit command for %s (%s)", target, counts))
  elseif choice == "Publish now" then
    util.notify(string.format("publishing %s on %s...", counts, target))
    ssh(remote, { "review", "--json", target }, input)
    util.notify(string.format("published %s on %s: %s", counts, target, change.url or ""))
  end
end

function M.export(review)
  util.async("gerrit", function()
    export(review)
  end)
end

return M