return {
  {
    "olimorris/onedarkpro.nvim",
    priority = 1000, -- Ensure it loads first
    config = function()
      require("onedarkpro").setup({
        options = {
          transparency = true,
        },
        -- Opaque, brighter diff backgrounds so `nvim -d` and zdiff stay readable through the transparency
        highlights = {
          DiffAdd = { bg = "#2f5f37" },
          DiffDelete = { bg = "#5a2f33" },
          DiffChange = { bg = "#253d39" },
          DiffText = { bg = "#2f6a5f" },
        },
      })
      vim.cmd("colorscheme onedark_dark")
    end,
  },
  --{
  --  "LazyVim/LazyVim",
  --  opts = {
  --    colorscheme = "onedark_dark", -- This is the primary LazyVim way
  --  },
  --},
}
