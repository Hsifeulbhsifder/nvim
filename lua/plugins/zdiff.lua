return {
  "martindur/zdiff.nvim",
  cmd = "Zdiff",
  -- No setup(): the rewritten zdiff has no options (calling setup() only warns) and no default buffer mappings.
  -- DiffAdd/DiffDelete colours live in colourschemes.lua so they also apply to `nvim -d`
  init = function()
    vim.api.nvim_create_autocmd("FileType", {
      pattern = "zdiff",
      callback = function(event)
        local opts = { buffer = event.buf, silent = true }
        vim.keymap.set("n", "<CR>", "<cmd>ZdiffOpen<cr>", opts)
        vim.keymap.set("n", "<Tab>", "<cmd>ZdiffToggle<cr>", opts)
        vim.keymap.set("n", "R", "<cmd>ZdiffRefresh<cr>", opts)
        vim.keymap.set("n", "q", "<cmd>bdelete<cr>", opts)
        -- Flip between uncommitted changes and the last branch used with <leader>zd (main if none)
        vim.keymap.set("n", "m", function()
          if vim.b.zdiff.base == "" then
            local branch = vim.g.zdiff_last_branch
            vim.cmd("Zdiff " .. ((branch and branch ~= "") and branch or "main"))
          else
            vim.cmd("Zdiff")
          end
        end, opts)
      end,
    })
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
