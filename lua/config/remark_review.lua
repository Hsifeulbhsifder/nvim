-- `:RemarkExport review` picks the forge from the repo's remotes, then hands the review to that exporter:
--   ~/frc            -> GitHub, always (FRC work never goes to a work forge)
--   Gerrit remote    -> Gerrit                             see remark_gerrit.lua
--   GitLab remote    -> GitLab                             see remark_gitlab.lua
--   GitHub remote    -> GitHub, remark's built-in exporter (personal repos, GitHub Enterprise via gh)
local util = require("config.remark_util")
local gerrit = require("config.remark_gerrit")
local gitlab = require("config.remark_gitlab")

local M = {}

local function is_frc(root)
  local frc = vim.uv.fs_realpath(vim.fn.expand("~/frc")) or vim.fn.expand("~/frc")
  return root == frc or vim.startswith(root, frc .. "/")
end

-- "gerrit", "gitlab" or "github" for the repo at root, nil if none fits
function M.forge(root)
  local urls = util.remote_urls(root)
  local function any(pred)
    for _, url in ipairs(urls) do
      if pred(url) then
        return true
      end
    end
    return false
  end
  if is_frc(root) then
    return any(function(u)
      return u:match("github") ~= nil
    end) and "github" or nil
  end
  if any(gerrit.is_remote) then
    return "gerrit"
  elseif any(gitlab.is_remote) then
    return "gitlab"
  elseif any(function(u)
    return u:match("github") ~= nil
  end) then
    return "github"
  end
end

function M.export(review)
  local root = util.git_root()
  if not root then
    error("not in a git repo", 0)
  end
  local forge = M.forge(root)
  if not forge then
    error("no Gerrit, GitLab or GitHub remote in " .. root, 0)
  end
  return require("remark.exporters").get(forge)(review)
end

function M.register()
  local remark = require("remark")
  remark.register_exporter("gerrit", gerrit.export)
  remark.register_exporter("gitlab", gitlab.export)
  remark.register_exporter("review", M.export)
end

return M