-- Floating terminal, toggled with <C-\>.
-- Inside Rex the key never reaches Neovim: the Rex action "floaterminal_toggle" in ~/.config/rex/init.lua catches it
-- and opens a floating Rex layer over this pane. This file then only reports Neovim's cwd to Rex (OSC 7), so the float
-- starts there, and closes the float when Neovim exits. Outside Rex, <C-\> toggles a Neovim floating terminal.
return {
  "nvim-lua/plenary.nvim", -- dummy dep to satisfy lazy spec requirement
  lazy = true,
  init = function()
    vim.keymap.set("t", "<esc><esc>", "<c-\\><c-n>")

    local rex_block = vim.env.REX_BLOCK
    if rex_block ~= nil and rex_block ~= "" and vim.fn.executable("rex") == 1 then
      local group = vim.api.nvim_create_augroup("floaterminal_rex", { clear = true })

      -- OSC 7 on stderr reaches the terminal; Rex then answers `pwd` for this block with Neovim's cwd.
      local function report_cwd()
        local path = vim.fn.getcwd():gsub("[^%w%-%._~/]", function(c)
          return string.format("%%%02X", string.byte(c))
        end)
        vim.fn.chansend(vim.v.stderr, "\27]7;file://" .. vim.fn.hostname() .. path .. "\27\\")
      end
      vim.api.nvim_create_autocmd({ "VimEnter", "DirChanged" }, { group = group, callback = report_cwd })
      if vim.v.vim_did_enter == 1 then
        report_cwd()
      end

      ---Runs `rex` (never starting a server) and returns its exit code and stdout.
      local function rex(args)
        local stdout = {}
        local ok, job = pcall(vim.fn.jobstart, vim.list_extend({ "rex", "--autostart=false" }, args), {
          stdout_buffered = true,
          on_stdout = function(_, data)
            stdout = data or {}
          end,
        })
        if not ok or job <= 0 then
          return -1, ""
        end
        vim.fn.chanclose(job, "stdin")
        local code = vim.fn.jobwait({ job }, 3000)[1]
        if code < 0 then
          pcall(vim.fn.jobstop, job)
        end
        return code, table.concat(stdout, "\n")
      end

      -- Close this pane's float on exit, so its shell doesn't outlive Neovim.
      vim.api.nvim_create_autocmd("VimLeavePre", {
        group = group,
        callback = function()
          local session = vim.env.REX_SESSION
          if session == nil or session == "" then
            local code, out = rex({ "block", "inspect", rex_block, "--json" })
            local ok, info = pcall(vim.json.decode, code == 0 and out or "")
            session = ok and type(info) == "table" and info.session_id or nil
          end
          if type(session) ~= "string" then
            return
          end
          local code, out = rex({ "block", "ls", "-s", session, "--json" })
          local ok, list = pcall(vim.json.decode, code == 0 and out or "")
          if not ok or type(list) ~= "table" or type(list.blocks) ~= "table" then
            return
          end
          for _, block in ipairs(list.blocks) do
            if type(block) == "table" and block.label == "floaterminal:" .. rex_block then
              rex({ "block", "close", "-s", session, block.block_id })
            end
          end
        end,
      })
    end

    local state = {
      floating = {
        buf = -1,
        win = -1,
      },
    }

    local function create_floating_window(opts)
      opts = opts or {}
      local width = opts.width or math.floor(vim.o.columns * 0.8)
      local height = opts.height or math.floor(vim.o.lines * 0.8)

      local col = math.floor((vim.o.columns - width) / 2)
      local row = math.floor((vim.o.lines - height) / 2)

      local buf = nil
      if vim.api.nvim_buf_is_valid(opts.buf) then
        buf = opts.buf
      else
        buf = vim.api.nvim_create_buf(false, true)
      end

      local win_config = {
        relative = "editor",
        width = width,
        height = height,
        col = col,
        row = row,
        style = "minimal",
        border = "rounded",
      }

      local win = vim.api.nvim_open_win(buf, true, win_config)
      return { buf = buf, win = win }
    end

    local toggle_terminal = function()
      if not vim.api.nvim_win_is_valid(state.floating.win) then
        state.floating = create_floating_window({ buf = state.floating.buf })
        if vim.bo[state.floating.buf].buftype ~= "terminal" then
          vim.cmd.terminal()
        end
        vim.cmd("startinsert")
      else
        vim.api.nvim_win_hide(state.floating.win)
      end
    end

    vim.keymap.set({ "n", "t" }, "<C-\\>", toggle_terminal, { desc = "Toggle floating terminal" })
  end,
}