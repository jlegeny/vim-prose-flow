local M = {}

local ns_id = vim.api.nvim_create_namespace("SentenceWeight")
local timer = vim.loop.new_timer()

M.config = {
    thresholds = { 20, 40, 60, 80, 100 },
    hl_groups = { "SentLen1", "SentLen2", "SentLen3", "SentLen4", "SentLen5", "SentLen6" },
    debounce_ms = 150,
}

local function setup_highlights()
    local colors = {
        { "SentLen1", { bg = "#2e3440", fg = "#616e88" } },
        { "SentLen2", { bg = "#434c5e", fg = "#d8dee9" } },
        { "SentLen3", { bg = "#5e81ac", fg = "#eceff4" } },
        { "SentLen4", { bg = "#81a1c1", fg = "#2e3440" } },
        { "SentLen5", { bg = "#88c0d0", fg = "#2e3440" } },
        { "SentLen6", { bg = "#ebcb8b", fg = "#2e3440", bold = true } },
    }
    for _, hl in ipairs(colors) do
        vim.api.nvim_set_hl(0, hl[1], hl[2])
    end
end

local function update_highlights(bufnr)
    if not vim.api.nvim_buf_is_valid(bufnr) then return end
    
    -- Check if the plugin is enabled for THIS buffer
    if not vim.b[bufnr].prose_flow_enabled then 
        vim.api.nvim_buf_clear_namespace(bufnr, ns_id, 0, -1)
        return 
    end

    vim.api.nvim_buf_clear_namespace(bufnr, ns_id, 0, -1)
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    
    for row, line in ipairs(lines) do
        local line_idx = row - 1
        local offset = 1
        while true do
            local start_col, end_col = line:find("([^.!?]+[.!?]?)%s*", offset)
            if not start_col then break end
            
            local sentence = line:sub(start_col, end_col)
            local length = #sentence
            
            local hl_group = M.config.hl_groups[1]
            for i, threshold in ipairs(M.config.thresholds) do
                if length > threshold then
                    hl_group = M.config.hl_groups[i + 1]
                end
            end

            pcall(vim.api.nvim_buf_set_extmark, bufnr, ns_id, line_idx, start_col - 1, {
                end_row = line_idx,
                end_col = end_col,
                hl_group = hl_group,
                priority = 100,
            })
            offset = end_col + 1
        end
    end
end

-- The Toggle Switch
function M.toggle()
    local bufnr = vim.api.nvim_get_current_buf()
    -- Toggle the buffer-local variable
    vim.b[bufnr].prose_flow_enabled = not vim.b[bufnr].prose_flow_enabled
    
    if vim.b[bufnr].prose_flow_enabled then
        print("Prose Flow: Enabled")
        update_highlights(bufnr)
    else
        print("Prose Flow: Disabled")
        vim.api.nvim_buf_clear_namespace(bufnr, ns_id, 0, -1)
    end
end

function M.setup(user_config)
    M.config = vim.tbl_deep_extend("force", M.config, user_config or {})
    setup_highlights()

    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "BufEnter" }, {
        group = vim.api.nvim_create_augroup("SentenceWeightGroup", { clear = true }),
        callback = function(args)
            local bufnr = args.buf
            -- Only run if explicitly enabled for this buffer
            if vim.b[bufnr].prose_flow_enabled then
                timer:stop()
                timer:start(M.config.debounce_ms, 0, vim.schedule_wrap(function()
                    update_highlights(bufnr)
                end))
            end
        end,
    })
end

return M
