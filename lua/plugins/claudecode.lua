local SPLIT_SIDE = "right"
local SPLIT_WIDTH = 0.40 -- Claude terminal width normally
local DIFF_SPLIT_WIDTH = 0.20 -- Claude terminal width while a diff is open
local REFOCUS_CLAUDE_ON_CLOSE = true -- hand focus back to the Claude pane once the last diff closes

-- Inside Rex, Claude runs in a separate Rex pane, so the plugin's own diff resize (which only resizes Neovim windows)
-- does nothing. Resize the Rex panes and move Rex focus ourselves from the diff lifecycle events.
local function setup_rex_diff_layout()
  local nvim_block = vim.env.REX_BLOCK
  if not nvim_block or nvim_block == "" or vim.fn.executable("rex") == 0 then
    return
  end

  local session = vim.env.REX_SESSION ~= "" and vim.env.REX_SESSION or nil
  local open_diffs = 0

  -- Runs `rex` without blocking the editor; `on_ok` gets stdout when it exits 0.
  local function rex(args, on_ok)
    local argv = { "rex", "--autostart=false" }
    vim.list_extend(argv, args)
    vim.system(argv, { text = true }, function(res)
      if res.code == 0 and on_ok then
        on_ok(res.stdout)
      end
    end)
  end

  local function with_session(fn)
    if session then
      return fn(session)
    end
    rex({ "block", "inspect", nvim_block, "--json" }, function(out)
      local ok, info = pcall(vim.json.decode, out)
      if ok and type(info) == "table" and type(info.session_id) == "string" then
        session = info.session_id
        fn(session)
      end
    end)
  end

  -- The claudecode Rex provider labels its pane "claudecode:<nvim pid>".
  local function with_claude_block(fn)
    with_session(function(s)
      rex({ "block", "ls", "-s", s, "--json" }, function(out)
        local ok, res = pcall(vim.json.decode, out)
        if not ok or type(res) ~= "table" or type(res.blocks) ~= "table" then
          return
        end
        local wanted = "claudecode:" .. vim.fn.getpid()
        for _, b in ipairs(res.blocks) do
          if b.label == wanted and b.placement ~= "detached" then
            return fn(s, b.block_id)
          end
        end
      end)
    end)
  end

  local function api(s, method, params)
    params.session_id = s
    rex({ "api", "call", "-s", s, method, vim.json.encode(params) })
  end

  -- `ratio` is the share of the left pane, so convert from the Claude pane's width.
  local function set_claude_width(s, claude, width)
    local claude_left = SPLIT_SIDE == "left"
    api(s, "session.resize_pane", {
      direction = "horizontal",
      before_block_id = claude_left and claude or nvim_block,
      after_block_id = claude_left and nvim_block or claude,
      ratio = claude_left and width or (1 - width),
    })
  end

  local group = vim.api.nvim_create_augroup("claudecode_rex_diff_layout", { clear = true })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "ClaudeCodeDiffOpened",
    callback = function()
      open_diffs = open_diffs + 1
      with_claude_block(function(s, claude)
        set_claude_width(s, claude, DIFF_SPLIT_WIDTH)
        api(s, "session.focus_block", { block_id = nvim_block })
      end)
    end,
  })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "ClaudeCodeDiffClosed",
    callback = function()
      open_diffs = math.max(0, open_diffs - 1)
      if open_diffs > 0 then
        return -- another diff is still showing; keep the diff layout
      end
      with_claude_block(function(s, claude)
        set_claude_width(s, claude, SPLIT_WIDTH)
        if REFOCUS_CLAUDE_ON_CLOSE then
          api(s, "session.focus_block", { block_id = claude })
        end
      end)
    end,
  })
end

return {
  {
    "coder/claudecode.nvim",
    dependencies = { "folke/snacks.nvim" },
    config = function(_, opts)
      require("claudecode").setup(opts)
      setup_rex_diff_layout()
    end,
    opts = {
      focus_after_send = false,
      diff_opts = {
        layout = "vertical",
        open_in_new_tab = true,
      },
      terminal = {
        -- Rex pane when Neovim runs inside Rex (REX_BLOCK set), otherwise the snacks split.
        -- Explicit rather than "auto" so Ghostty never gets picked.
        provider = vim.env.REX_BLOCK and "rex" or "snacks",
        split_side = SPLIT_SIDE, -- "left" or "right"
        split_width_percentage = SPLIT_WIDTH,
        -- Terminal width while a diff is open. The plugin applies it to the snacks split; inside Rex,
        -- setup_rex_diff_layout() above applies it to the Rex panes.
        diff_split_width_percentage = DIFF_SPLIT_WIDTH,
      },
    },
    keys = {
      { "<leader>a", nil, desc = "AI/Claude Code" },
      { "<leader>ac", "<cmd>ClaudeCode<cr>", desc = "Toggle Claude" },
      { "<leader>af", "<cmd>ClaudeCodeFocus<cr>", desc = "Focus Claude" },
      { "<leader>ar", "<cmd>ClaudeCode --resume<cr>", desc = "Resume Claude" },
      { "<leader>aC", "<cmd>ClaudeCode --continue<cr>", desc = "Continue Claude" },
      { "<leader>am", "<cmd>ClaudeCodeSelectModel<cr>", desc = "Select Claude model" },
      { "<leader>ab", "<cmd>ClaudeCodeAdd %<cr>", desc = "Add current buffer" },
      { "<leader>ac", "<cmd>ClaudeCodeSend<cr>", mode = "v", desc = "Send to Claude" },
      {
        "<leader>as",
        "<cmd>ClaudeCodeTreeAdd<cr>",
        desc = "Add file",
        ft = { "NvimTree", "neo-tree", "oil", "minifiles", "netrw" },
      },
      -- Diff management
      { "<leader>aa", "<cmd>ClaudeCodeDiffAccept<cr>", desc = "Accept diff" },
      { "<leader>ad", "<cmd>ClaudeCodeDiffDeny<cr>", desc = "Deny diff" },
    },
  },
}
