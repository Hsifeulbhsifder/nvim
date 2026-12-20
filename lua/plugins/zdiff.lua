return {
  "martindur/zdiff.nvim",
  cmd = "Zdiff",
  config = function()
    -- DiffAdd/DiffDelete colours live in colourschemes.lua so they also apply to `nvim -d`
    require("zdiff").setup({})
  end,
  keys = {
    {
      "<leader>zd",
      function()
        local last_branch = vim.g.zdiff_last_branch or ""
        vim.ui.input({ prompt = "Diff against branch: ", default = last_branch }, function(branch)
          if branch then
            vim.g.zdiff_last_branch = branch
            vim.cmd("Zdiff " .. branch)
          end
        end)
      end,
      desc = "Diff <branch>",
    },
  },
}
