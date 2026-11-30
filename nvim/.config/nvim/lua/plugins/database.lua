-- Databases: dadbod, dadbod-ui and completion come from LazyVim's lang.sql
-- extra (lazyvim.json). Connections come from KeePassXC (config/keepass_dbs.lua):
-- the first <leader>Dd asks for the master password and fills the drawer with
-- the connections of the project nvim runs in.
-- Connections added with DBUIAddConnection go to connections.json in
-- plain text, so keep the ones with passwords in KeePassXC.
--
-- Everything is under <leader>D, as http.nvim's is under <leader>H:
-- <leader>Dd toggles the database view; in a query buffer <CR> (or
-- <leader>Ds) executes, <leader>Dw saves, <leader>De edits bind parameters,
-- <leader>Dx exports to CSV, <leader>Di puts an INSERT template; in a result <leader>Dr toggles the layout,
-- cc edits a cell and K peeks at the row a foreign key points to.
-- dadbod-ui's own <leader>W/E/S in query buffers are off, and its <leader>R in
-- results is removed.
vim.g.db_ui_disable_mappings_sql = 1

-- The extra turns off Vim's sqlcomplete for blink, but the SQL ftplugin still
-- maps <Left>/<Right> in insert mode to sqlcomplete functions (E117 on every
-- arrow key in a query buffer). Drop those maps.
vim.g.omni_sql_no_default_maps = 1

-- Connecting in the drawer (and completion's table list) waits for psql with
-- Neovim blocked, and a host that drops the packets (IP not whitelisted)
-- would hold it for the kernel's TCP timeout, about two minutes. libpq gives
-- up after this many seconds instead; it covers every psql and pg_dump that
-- Neovim starts, and a connect_timeout in a connection URL still wins.
if not vim.env.PGCONNECT_TIMEOUT then
  vim.env.PGCONNECT_TIMEOUT = "5"
end

-- Query buffer keys. dadbod-ui defines its <Plug> maps only in the buffers it
-- opens, so elsewhere these do nothing (and <CR> in other sql files stays a
-- plain <CR>). Execute in normal mode runs the whole buffer, or the query with
-- bind parameters; in visual mode the selection. Export to CSV is
-- config/db_export.lua.
vim.api.nvim_create_autocmd("FileType", {
  pattern = { "sql", "mysql", "plsql" },
  callback = function(ev)
    local function plug(modes, lhs, name, desc)
      vim.keymap.set(modes, lhs, "<Plug>(DBUI_" .. name .. ")", { buffer = ev.buf, remap = true, desc = desc })
    end
    -- After dadbod-ui's buffer setup, which runs once the filetype is set
    vim.schedule(function()
      if not vim.api.nvim_buf_is_valid(ev.buf) or not vim.b[ev.buf].dbui_db_key_name then
        return
      end
      plug({ "n", "x" }, "<CR>", "ExecuteQuery", "Execute Query")
    end)
    plug({ "n", "x" }, "<leader>Ds", "ExecuteQuery", "Execute Query")
    plug("n", "<leader>Dw", "SaveQuery", "Save Query")
    plug("n", "<leader>De", "EditBindParameters", "Edit Bind Parameters")
    local export = require("config.db_export")
    vim.keymap.set("n", "<leader>Dx", export.export_paragraph, { buffer = ev.buf, desc = "Export Query to CSV" })
    vim.keymap.set("x", "<leader>Dx", export.export_selection, { buffer = ev.buf, desc = "Export Selection to CSV" })
    -- INSERT template for the buffer's table (config/db_insert.lua)
    vim.keymap.set("n", "<leader>Di", function()
      require("config.db_insert").insert()
    end, { buffer = ev.buf, desc = "Insert Template" })
    -- <C-s> in a new query (a scratch file in the tmp dir) asks for a name and
    -- saves it under Saved queries, as <leader>Dw does; dadbod-ui defines the
    -- <Plug> map only in those buffers, so everywhere else it is a plain :w.
    vim.keymap.set({ "i", "x", "n", "s" }, "<C-s>", function()
      local plug = vim.fn.maparg("<Plug>(DBUI_SaveQuery)", "n", false, true)
      local keys = plug.buffer == 1 and "<C-\\><C-n><Plug>(DBUI_SaveQuery)" or "<cmd>w<cr><esc>"
      vim.api.nvim_feedkeys(vim.keycode(keys), "m", false)
    end, { buffer = ev.buf, desc = "Save Query" })
  end,
})

-- Cancelling: dadbod's <C-c> in a result pane (and closing the pane) stops
-- the client with SIGTERM, and psql then just drops the connection while the
-- server keeps running the statement. SIGINT makes psql send the server a
-- cancel request first, as Ctrl-C at a psql prompt does.
local function interrupt(job)
  local ok, pid = pcall(vim.fn.jobpid, job)
  if ok and pid > 0 then
    vim.uv.kill(pid, "sigint")
  end
end

local function running(job)
  return vim.fn.jobwait({ job }, 0)[1] == -1
end

vim.api.nvim_create_autocmd("FileType", {
  pattern = "dbout",
  callback = function(ev)
    -- After dadbod's own buffer setup, which maps <C-c> too
    vim.schedule(function()
      if not vim.api.nvim_buf_is_valid(ev.buf) then
        return
      end
      vim.keymap.set("n", "<C-c>", function()
        local query = vim.b[ev.buf].db
        local job = type(query) == "table" and query.job
        if not job then
          vim.notify("No query running")
          return
        end
        interrupt(job)
        -- psql exits once the server has cancelled; stop it if it hangs
        vim.defer_fn(function()
          if running(job) then
            vim.fn["db#cancel"](ev.buf)
          end
        end, 3000)
      end, { buffer = ev.buf, desc = "Cancel Query" })
      -- Change the cell under the cursor (config/db_edit.lua)
      vim.keymap.set("n", "cc", function()
        require("config.db_edit").edit()
      end, { buffer = ev.buf, desc = "Edit Cell" })
      -- The row a foreign key cell points to, in a float (config/db_peek.lua)
      vim.keymap.set("n", "K", function()
        require("config.db_peek").peek()
      end, { buffer = ev.buf, desc = "Peek Foreign Key" })
      -- dadbod-ui's <leader>R, moved under <leader>D with the rest; its other
      -- result keys (<C-]>, vic, yh) are not leader keys and stay
      pcall(vim.keymap.del, "n", "<leader>R", { buffer = ev.buf })
      vim.keymap.set(
        "n",
        "<leader>Dr",
        "<Plug>(DBUI_ToggleResultLayout)",
        { buffer = ev.buf, remap = true, desc = "Toggle Result Layout" }
      )
    end)
  end,
})

-- Column names stay on top while scrolling a result (config/db_sticky.lua)
require("config.db_sticky").setup()

-- Each query buffer keeps its own result, shown when you go to the query
-- and deleted with it (config/db_results.lua)
require("config.db_results").setup()

-- Production connections in red: the winbar of their query and result
-- windows, and their line in the drawer (config/db_env.lua)
require("config.db_env").setup()

-- Closing a result pane (gq, <leader>Dd) runs dadbod's BufUnload, which stops
-- psql at once; this one is defined earlier so it runs first and lets psql
-- cancel on the server, waiting up to a second for it.
vim.api.nvim_create_autocmd("BufUnload", {
  pattern = "*.dbout",
  callback = function(ev)
    local query = vim.b[ev.buf].db
    local job = type(query) == "table" and query.job
    if job and running(job) then
      interrupt(job)
      vim.fn.jobwait({ job }, 1000)
    end
  end,
})

local function keepass_dbs()
  return require("config.keepass_dbs")
end

-- dadbod-ui opens queries only in a normal file window and splits off a new
-- one otherwise, so the start screen would keep a third of the width. Swap it
-- for an empty buffer that the first query then takes over.
local function replace_dashboard()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "snacks_dashboard" then
      vim.api.nvim_win_call(win, function()
        vim.cmd.enew()
      end)
    end
  end
end

local function is_db_buf(buf)
  local ft = vim.bo[buf].filetype
  return ft == "dbui" or ft == "dbout" or vim.b[buf].dbui_db_key_name ~= nil
end

local last_query, last_file

-- <leader>Dd toggles the whole database view: when any dadbod window is up it
-- closes the drawer, the result panes and the query windows (the query
-- buffers stay loaded and listed under the drawer's Buffers), and remembers
-- the query so the next <leader>Dd brings it back next to the drawer.
local function close_db_windows()
  local wins = vim.tbl_filter(function(win)
    return is_db_buf(vim.api.nvim_win_get_buf(win))
  end, vim.api.nvim_tabpage_list_wins(0))
  if #wins == 0 then
    return false
  end
  for _, win in ipairs(wins) do
    local buf = vim.api.nvim_win_get_buf(win)
    if vim.b[buf].dbui_db_key_name and (win == vim.api.nvim_get_current_win() or not last_query) then
      last_query = buf
    end
  end
  -- Query windows go last, so the window that may have to stay open is a
  -- query window and not the result pane: that one is the preview window,
  -- where dadbod puts every result, and a query reopened in it would be
  -- replaced by the next result.
  table.sort(wins, function(a, b)
    local qa = vim.b[vim.api.nvim_win_get_buf(a)].dbui_db_key_name ~= nil
    local qb = vim.b[vim.api.nvim_win_get_buf(b)].dbui_db_key_name ~= nil
    return not qa and qb
  end)
  for _, win in ipairs(wins) do
    if #vim.api.nvim_tabpage_list_wins(0) > 1 then
      vim.api.nvim_win_close(win, false)
    else
      -- The last window: show the file from before <leader>Dd opened them instead
      vim.wo[win].previewwindow = false
      vim.api.nvim_win_call(win, function()
        if last_file and vim.api.nvim_buf_is_valid(last_file) and vim.bo[last_file].buflisted then
          vim.api.nvim_win_set_buf(win, last_file)
        else
          vim.cmd.enew()
        end
      end)
    end
  end
  return true
end

local function open_db_windows()
  replace_dashboard()
  local cur = vim.api.nvim_get_current_buf()
  if vim.bo[cur].buflisted and not is_db_buf(cur) then
    last_file = cur
  end
  local query_win
  if last_query and vim.api.nvim_buf_is_valid(last_query) and not is_db_buf(vim.api.nvim_get_current_buf()) then
    vim.api.nvim_win_set_buf(0, last_query)
    query_win = vim.api.nvim_get_current_win()
  end
  last_query = nil
  vim.cmd("DBUI")
  -- Back in the query it brought back, ready for <CR>, not in the drawer
  if query_win and vim.api.nvim_win_is_valid(query_win) then
    vim.api.nvim_set_current_win(query_win)
  end
end

return {
  {
    "kristijanhusak/vim-dadbod-ui",
    cmd = { "DBUIKeepass" },
    keys = {
      -- The extra's <leader>D (DBUIToggle) would shadow the <leader>D group
      { "<leader>D", false },
      {
        "<leader>Dd",
        function()
          if close_db_windows() then
            return
          end
          if not keepass_dbs().loaded then
            if not keepass_dbs().load() then
              return
            end
          elseif keepass_dbs().apply() then
            -- Another folder than last time: the drawer is for its project
            vim.fn["db_ui#reset_state"]()
          end
          open_db_windows()
        end,
        desc = "Toggle Databases",
      },
    },
    config = function()
      -- Saved queries (<leader>Dw) live with the notes, which Syncthing syncs
      -- and versions; one folder per connection. Scratch buffers stay in the
      -- extra's tmp dir under stdpath("data"). DBUIAddConnection would write
      -- its plain-text connections.json here too, another reason not to use it.
      vim.g.db_ui_save_location = vim.fn.expand("~/notes/queries")
      -- DDL entry under each Postgres table: pg_dump's full definition
      require("config.db_ddl").setup()
      local function redraw_drawer()
        pcall(vim.cmd, "DBUIClose")
        replace_dashboard()
        vim.fn["db_ui#reset_state"]()
        vim.cmd("DBUI")
      end
      -- Re-read KeePassXC after adding or changing an entry there
      vim.api.nvim_create_user_command("DBUIKeepass", function()
        if keepass_dbs().load() then
          redraw_drawer()
        end
      end, { desc = "Reload database connections from KeePassXC" })
      -- a in the drawer: all connections or just the project's
      -- (config/keepass_dbs.lua), without asking for the master password
      vim.api.nvim_create_autocmd("FileType", {
        pattern = "dbui",
        callback = function(ev)
          vim.keymap.set("n", "a", function()
            if keepass_dbs().loaded and keepass_dbs().toggle_all() then
              redraw_drawer()
            end
          end, { buffer = ev.buf, desc = "Toggle All Connections" })
          -- dadbod-ui's A would save the URL, password and all, in plain
          -- text in connections.json
          vim.keymap.set("n", "A", function()
            vim.notify(
              ("New connection: an entry under %s/<project>/ in KeePassXC (URL, username, password), then :DBUIKeepass"):format(
                keepass_dbs().group
              )
            )
          end, { buffer = ev.buf, desc = "Add Connection (KeePassXC)" })
        end,
      })
    end,
  },
  {
    "folke/which-key.nvim",
    opts = { spec = { { "<leader>D", group = "databases", icon = { icon = " ", color = "yellow" } } } },
  },
}
