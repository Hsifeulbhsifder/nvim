-- Review comments collected in Neovim, exported to the clipboard (for Claude), Gerrit or GitHub.
-- `:RemarkExport review` picks the forge from the repo's remotes: Gerrit or GitLab for work repos, GitHub for FRC
-- and personal ones (see lua/config/remark_review.lua). <leader>r is compile-mode's, so these live under <leader>R.
return {
  "smnatale/remark.nvim",
  cmd = {
    "RemarkComment",
    "RemarkComments",
    "RemarkEdit",
    "RemarkDelete",
    "RemarkDone",
    "RemarkView",
    "RemarkExport",
    "RemarkStart",
    "RemarkClear",
  },
  opts = {
    github = {
      -- creates a pending review, which nobody sees until it's submitted from the PR's files tab
      mode = "run",
      open = true,
    },
  },
  config = function(_, opts)
    require("remark").setup(opts)
    require("config.remark_review").register()
  end,
  keys = {
    { "<leader>Rc", ":RemarkComment<cr>", mode = { "n", "x" }, silent = true, desc = "Remark comment" },
    { "<leader>Rf", "<cmd>RemarkComment!<cr>", desc = "Remark on file" },
    { "<leader>Rl", "<cmd>RemarkComments<cr>", desc = "List remarks" },
    { "<leader>Re", "<cmd>RemarkEdit<cr>", desc = "Edit remark" },
    { "<leader>Rx", "<cmd>RemarkDelete<cr>", desc = "Delete remark" },
    { "<leader>Rv", "<cmd>RemarkView<cr>", desc = "View review" },
    { "<leader>Rd", "<cmd>RemarkDone<cr>", desc = "Copy review (for Claude)" },
    { "<leader>Rp", "<cmd>RemarkExport review<cr>", desc = "Post review (Gerrit/GitLab/GitHub)" },
  },
}