-- GitLab exporter for remark.nvim (`:RemarkExport gitlab`), through the glab CLI.
--
-- Remarks become draft notes on the current branch's merge request, which only you can see until you submit the
-- review, then the MR opens in the browser to do that. Like GitHub, GitLab only takes inline comments on lines in
-- the MR's diff (added or context lines), so anything else is folded into one general draft note. Before creating
-- anything it checks for drift: local HEAD has to be the MR's head commit and the commented files must have no
-- uncommitted or unsaved edits, otherwise remark's line numbers won't match the diff.
local util = require("config.remark_util")

local M = {}

function M.is_remote(url)
  return M.host(url) ~= nil
end

-- the GitLab host from [user@]host:path, ssh://[user@]host[:port]/path or https://host/path, if it says gitlab
function M.host(url)
  local host = url:match("^%a+://[^@/]*@([^:/]+)") or url:match("^%a+://([^:/]+)") or url:match("^[^@/:]+@([^:/]+):")
  return host and host:match("gitlab") and host or nil
end

function M.remote_host(root)
  for _, url in ipairs(util.remote_urls(root)) do
    local host = M.host(url)
    if host then
      return host
    end
  end
end

-- { [new_line] = { hunk, type = "new" | nil (context), old = old line counter, new } } for the new side of a diff.
-- old is the old-side counter at that point, which is also what GitLab puts in an added line's line_code
function M.parse_diff(text)
  local lines, hunk, old, new = {}, 0, nil, nil
  for _, l in ipairs(vim.split(text or "", "\n", { plain = true })) do
    local o, n = l:match("^@@ %-(%d+),?%d* %+(%d+)")
    if o then
      hunk, old, new = hunk + 1, tonumber(o), tonumber(n)
    elseif new then
      local c = l:sub(1, 1)
      if c == "+" then
        lines[new] = { hunk = hunk, type = "new", old = old, new = new }
        new = new + 1
      elseif c == " " then
        lines[new] = { hunk = hunk, old = old, new = new }
        old, new = old + 1, new + 1
      elseif c == "-" then
        old = old + 1
      end
    end
  end
  return lines
end

-- { [new_path] = { old_path, lines } } from the MR's /diffs, deleted files left out
function M.parse_diffs(diffs)
  local files = {}
  for _, d in ipairs(diffs) do
    if not d.deleted_file then
      files[d.new_path] = { old_path = d.old_path, lines = M.parse_diff(d.diff) }
    end
  end
  return files
end

-- every line of the range has to be in the diff, in one hunk
local function in_one_hunk(lines, start_line, end_line)
  local first = lines[start_line]
  if not first then
    return false
  end
  for l = start_line + 1, end_line do
    if not lines[l] or lines[l].hunk ~= first.hunk then
      return false
    end
  end
  return true
end

-- line_range ends need GitLab's line_code, sha1(path)_<old>_<new>. sha1 is passed in (it shells out)
local function range_end(info, path_sha)
  return {
    line_code = string.format("%s_%d_%d", path_sha, info.old, info.new),
    type = info.type == "new" and "new" or "old",
    old_line = info.type ~= "new" and info.old or nil,
    new_line = info.new,
  }
end

-- ctx = { root, files = parse_diffs(...), refs = diff_refs, sha1 = fn(path) }
function M.plan(review, ctx)
  local plan = { notes = {}, inline = 0, file = 0, folded = {}, paths = {} }
  for _, c in ipairs(review.comments) do
    local path, abs = util.repo_path(ctx.root, c.path)
    local f = path and ctx.files[path]
    local position
    if f then
      position = {
        base_sha = ctx.refs.base_sha,
        head_sha = ctx.refs.head_sha,
        start_sha = ctx.refs.start_sha,
        new_path = path,
        old_path = f.old_path,
      }
      if not c.start_line then
        position.position_type = "file"
        plan.file = plan.file + 1
      elseif in_one_hunk(f.lines, c.start_line, c.end_line) then
        local last = f.lines[c.end_line]
        position.position_type = "text"
        position.new_line = last.new
        position.old_line = last.type ~= "new" and last.old or nil
        if c.start_line ~= c.end_line then
          local sha = ctx.sha1(path)
          position.line_range = { start = range_end(f.lines[c.start_line], sha), ["end"] = range_end(last, sha) }
        end
        plan.inline = plan.inline + 1
      else
        position = nil
      end
    end
    if position then
      local kind = position.position_type == "file" and "file" or "inline"
      table.insert(plan.notes, { note = c.text, position = position, label = util.label(path, c), kind = kind })
      plan.paths[path] = abs
    else
      table.insert(plan.folded, { label = util.label(path or c.path, c), body = c.text })
    end
  end
  return plan
end

local FOLDED_HEADER = "Remarks that aren't on lines changed in this MR:"

-- same note in the same place, so exporting again doesn't make the drafts twice
local function key(note, position)
  position = position or {}
  return table.concat({ note or "", position.new_path or "", tostring(position.new_line or "") }, "\0")
end

local function export(review)
  local root = util.git_root()
  if not root then
    error("not in a git repo", 0)
  end
  local host = M.remote_host(root)
  if not host then
    error("no GitLab remote in " .. root, 0)
  end
  if vim.fn.executable("glab") == 0 then
    error("glab isn't installed", 0)
  end

  local function glab(args, what)
    local out, err = util.run(vim.list_extend({ "glab" }, args), { cwd = root })
    if not out then
      error(string.format("%s failed: %s (glab auth status --hostname %s?)", what, tostring(err), host), 0)
    end
    return out
  end
  local function api(args, what)
    return glab(vim.list_extend({ "api", "--hostname", host }, args), what)
  end
  local function decode(s)
    return vim.json.decode(s, { luanil = { object = true, array = true } })
  end

  util.notify("fetching the MR from " .. host .. "...")
  local branch = util.must(util.run({ "git", "-C", root, "branch", "--show-current" }))
  local mr = decode(glab({ "mr", "view", "-F", "json" }, "finding the MR for " .. branch))
  local base = string.format("projects/%d/merge_requests/%d", mr.project_id, mr.iid)
  local diffs = decode(api({ "--paginate", base .. "/diffs?per_page=100" }, "fetching the MR diff"))

  local sha_cache = {}
  local plan = M.plan(review, {
    root = root,
    files = M.parse_diffs(diffs),
    refs = mr.diff_refs,
    sha1 = function(path)
      if not sha_cache[path] then
        local out = util.run({ "shasum", "-a", "1" }, { stdin = path }) or util.run({ "sha1sum" }, { stdin = path })
        sha_cache[path] = util.must(out, "couldn't sha1 " .. path):match("^(%x+)")
      end
      return sha_cache[path]
    end,
  })

  local warnings = {}
  if mr.state ~= "opened" then
    table.insert(warnings, string.format("!%d is %s", mr.iid, mr.state))
  end
  local head = util.must(util.run({ "git", "-C", root, "rev-parse", "HEAD" }))
  if head ~= mr.sha then
    table.insert(warnings, string.format("local HEAD isn't !%d's head commit, line numbers might be off", mr.iid))
  end
  vim.list_extend(warnings, util.dirty_warnings(root, plan.paths))
  if #warnings > 0 then
    local choice = util.select({ "Yes", "No" }, {
      prompt = table.concat(warnings, ", ") .. ". Create the draft notes anyway?",
    })
    if choice ~= "Yes" then
      return
    end
  end

  local existing = {}
  for _, d in ipairs(decode(api({ "--paginate", base .. "/draft_notes?per_page=100" }, "listing drafts"))) do
    existing[key(d.note, d.position)] = true
  end

  local function create(body)
    local file = vim.fn.tempname()
    vim.fn.writefile({ vim.json.encode(body) }, file)
    local out, err = util.run(
      { "glab", "api", "--hostname", host, "-X", "POST", base .. "/draft_notes", "--input", file },
      { cwd = root }
    )
    vim.fn.delete(file)
    return out, err
  end

  util.notify(string.format("creating draft notes on !%d...", mr.iid))
  local created, skipped = 0, 0
  for _, n in ipairs(plan.notes) do
    if existing[key(n.note, n.position)] then
      skipped = skipped + 1
    else
      local ok, err = create({ note = n.note, position = n.position })
      if ok then
        created = created + 1
      else
        -- GitLab didn't take the position, so it still gets said in the general note
        util.notify(
          string.format("couldn't place %s inline (%s), adding it to the general note", n.label, err),
          vim.log.levels.WARN
        )
        plan[n.kind] = plan[n.kind] - 1
        table.insert(plan.folded, { label = n.label, body = n.note })
      end
    end
  end

  local general = util.folded_message(FOLDED_HEADER, plan.folded)
  if general then
    if existing[key(general)] then
      skipped = skipped + 1
    else
      util.must(create({ note = general }))
      created = created + 1
    end
  end

  util.notify(
    string.format(
      "created %d draft note(s) on !%d (%d inline, %d file, %d in the general note%s), submit the review in the browser",
      created,
      mr.iid,
      plan.inline,
      plan.file,
      #plan.folded,
      skipped > 0 and string.format(", %d already there", skipped) or ""
    )
  )
  local _, err = vim.ui.open(mr.web_url)
  if err then
    util.notify("couldn't open the MR: " .. err, vim.log.levels.WARN)
  end
end

function M.export(review)
  util.async("gitlab", function()
    export(review)
  end)
end

return M