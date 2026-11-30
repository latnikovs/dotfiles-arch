-- One result per query buffer. dadbod shows every result in the tab's one
-- preview window and deletes the one it replaces (bufhidden=delete), so
-- running a query in a second buffer threw away the first one's result.
-- Here each query buffer keeps its latest result, hidden while another
-- query's is shown:
-- - going to a query buffer puts its result in the result pane, or closes
--   the pane if it has none; showing the query in a window again (e.g. from
--   the drawer's Buffers, or <leader>Dd) opens the pane if it was closed
-- - running the query again replaces its old result
-- - deleting the query buffer deletes its result
local M = {}

local owner = {} -- result buffer -> query buffer
local result = {} -- query buffer -> result buffer

local function is_query(buf)
  return vim.b[buf].dbui_db_key_name ~= nil
end

local function valid(buf)
  return buf and vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_buf_is_loaded(buf)
end

local function preview_win()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.wo[win].previewwindow then
      return win
    end
  end
end

local function forget(res)
  local query = owner[res]
  owner[res] = nil
  if query and result[query] == res then
    result[query] = nil
  end
end

-- Kept when another result takes the pane; dadbod sets this back on every
-- read of the buffer, the one when the query finishes too
local function keep(res)
  if valid(res) then
    vim.bo[res].bufhidden = "hide"
  end
end

local function on_execute(ev)
  local res = vim.fn.bufnr((ev.match:gsub("/DBExecute%a+$", "")))
  if res < 0 then
    return
  end
  if ev.match:find("/DBExecutePost$") then
    return keep(res)
  end
  -- R in a result pane runs it again into the same buffer, from the pane
  local query = vim.api.nvim_get_current_buf()
  if not is_query(query) then
    return keep(res)
  end
  local old = result[query]
  if old and old ~= res then
    forget(old)
    if valid(old) then
      pcall(vim.api.nvim_buf_delete, old, { force = true })
    end
  end
  owner[res], result[query] = query, res
  keep(res)
end

-- The pane shows the result of the query in the current window. open: also
-- when no pane is up
local function follow(query, open)
  local res = result[query]
  if res and not valid(res) then
    forget(res)
    res = nil
  end
  local win = preview_win()
  if win then
    local shown = vim.api.nvim_win_get_buf(win)
    if shown == res or vim.bo[shown].filetype ~= "dbout" then
      return
    end
    if res then
      vim.api.nvim_win_set_buf(win, res)
    else
      vim.api.nvim_win_close(win, false)
    end
  elseif res and open and not vim.wo.previewwindow then
    -- Where dadbod opens it: the bottom, full width
    vim.cmd("botright pedit " .. vim.fn.fnameescape(vim.api.nvim_buf_get_name(res)))
  end
end

function M.setup()
  local group = vim.api.nvim_create_augroup("db_results", { clear = true })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = { "*/DBExecutePre", "*/DBExecutePost" },
    callback = on_execute,
  })
  vim.api.nvim_create_autocmd({ "BufEnter", "BufWinEnter" }, {
    group = group,
    callback = function(ev)
      if not is_query(ev.buf) or vim.api.nvim_get_current_buf() ~= ev.buf then
        return
      end
      local open = ev.event == "BufWinEnter"
      -- After the window switch or drawer layout that brought it here
      vim.schedule(function()
        if vim.api.nvim_get_current_buf() == ev.buf then
          follow(ev.buf, open)
        end
      end)
    end,
  })
  -- :edit! fires BufDelete too (dadbod reloads the result that way when the
  -- query finishes), so a buffer counts as deleted only if it is still gone
  -- afterwards: wiped, or unloaded and unlisted as :bdelete leaves it
  vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    group = group,
    callback = function(ev)
      local buf = ev.buf
      if not owner[buf] and not result[buf] then
        return
      end
      vim.schedule(function()
        if vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_buf_is_loaded(buf) then
          return
        end
        if owner[buf] then
          return forget(buf)
        end
        local res = result[buf]
        if not res then
          return
        end
        result[buf] = nil
        owner[res] = nil
        if valid(res) then
          pcall(vim.api.nvim_buf_delete, res, { force = true })
        end
      end)
    end,
  })
end

return M
