-- IMPORTANT: Single newlines (hard wrapping) DO NOT terminate a sentence.
-- Sentences only end with . ! or ? possibly followed by whitespace/newlines.
-- Do NOT use line-by-line processing that assumes sentences are self-contained.

local M = {}

local ns_id = vim.api.nvim_create_namespace("SentenceWeight")
local timer = vim.loop.new_timer()

M.config = {
    min_length = 20,
    max_length = 150,
    low_color = "#2e3440",  -- Deep Nord Blue
    high_color = "#81a1c1", -- Clear Nord Blue
    low_fg = "#616e88",     -- Muted Blue-Gray
    high_fg = "#eceff4",    -- Bright Snow
    debounce_ms = 150,
}

local function hex_to_rgb(hex)
    hex = hex:gsub("#", "")
    return {
        r = tonumber(hex:sub(1, 2), 16),
        g = tonumber(hex:sub(3, 4), 16),
        b = tonumber(hex:sub(5, 6), 16),
    }
end

local function rgb_to_hex(rgb)
    return string.format("#%02x%02x%02x", 
        math.max(0, math.min(255, rgb.r)), 
        math.max(0, math.min(255, rgb.g)), 
        math.max(0, math.min(255, rgb.b)))
end

local function interpolate(start_val, end_val, ratio)
    return math.floor(start_val + (end_val - start_val) * ratio)
end

local function get_hl_group(length)
    local ratio = math.max(0, math.min((length - M.config.min_length) / (M.config.max_length - M.config.min_length), 1))
    
    local low_rgb = hex_to_rgb(M.config.low_color)
    local high_rgb = hex_to_rgb(M.config.high_color)
    local low_fg_rgb = hex_to_rgb(M.config.low_fg)
    local high_fg_rgb = hex_to_rgb(M.config.high_fg)

    local bg = {
        r = interpolate(low_rgb.r, high_rgb.r, ratio),
        g = interpolate(low_rgb.g, high_rgb.g, ratio),
        b = interpolate(low_rgb.b, high_rgb.b, ratio),
    }
    
    local fg = {
        r = interpolate(low_fg_rgb.r, high_fg_rgb.r, ratio),
        g = interpolate(low_fg_rgb.g, high_fg_rgb.g, ratio),
        b = interpolate(low_fg_rgb.b, high_fg_rgb.b, ratio),
    }

    local bg_hex = rgb_to_hex(bg)
    local fg_hex = rgb_to_hex(fg)
    local hl_name = "ProseFlow_" .. bg_hex:gsub("#", "") .. fg_hex:gsub("#", "")
    
    vim.api.nvim_set_hl(0, hl_name, { bg = bg_hex, fg = fg_hex })
    return hl_name
end

local function update_highlights(bufnr)
    if not vim.api.nvim_buf_is_valid(bufnr) then return end
    
    if not vim.b[bufnr].prose_flow_enabled then 
        vim.api.nvim_buf_clear_namespace(bufnr, ns_id, 0, -1)
        return 
    end

    vim.api.nvim_buf_clear_namespace(bufnr, ns_id, 0, -1)
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    if #lines == 0 then return end

    -- Map character offsets back to (row, col)
    local line_starts = {}
    local current_offset = 0
    for i, line in ipairs(lines) do
        line_starts[i] = current_offset
        current_offset = current_offset + #line + 1 -- +1 for the newline
    end
    line_starts[#lines + 1] = current_offset

    local full_text = table.concat(lines, "\n")
    
    local function pos_to_row_col(pos)
        local offset = pos - 1
        for i = #line_starts, 1, -1 do
            if offset >= line_starts[i] then
                return i - 1, offset - line_starts[i]
            end
        end
        return 0, 0
    end

    local offset = 1
    while true do
        -- Pattern matches sentences spanning newlines, including trailing whitespace
        local start_pos, end_pos = full_text:find("([^.!?]+[.!?]?)%s*", offset)
        if not start_pos then break end
        
        local sentence_text = full_text:sub(start_pos, end_pos)
        -- Length excludes internal newlines/excess whitespace for coloring calculation
        local length = #sentence_text:gsub("%s+", " ")
        
        local hl_group = get_hl_group(length)
        local start_row, start_col = pos_to_row_col(start_pos)
        local end_row, end_col = pos_to_row_col(end_pos + 1)

        pcall(vim.api.nvim_buf_set_extmark, bufnr, ns_id, start_row, start_col, {
            end_row = end_row,
            end_col = end_col,
            hl_group = hl_group,
            priority = 100,
        })
        offset = end_pos + 1
    end
end

function M.toggle()
    local bufnr = vim.api.nvim_get_current_buf()
    vim.b[bufnr].prose_flow_enabled = not vim.b[bufnr].prose_flow_enabled
    
    if vim.b[bufnr].prose_flow_enabled then
        print("Prose Flow: Enabled (Multiline Gradient)")
        update_highlights(bufnr)
    else
        print("Prose Flow: Disabled")
        vim.api.nvim_buf_clear_namespace(bufnr, ns_id, 0, -1)
    end
end

function M.setup(user_config)
    M.config = vim.tbl_deep_extend("force", M.config, user_config or {})

    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "BufEnter" }, {
        group = vim.api.nvim_create_augroup("SentenceWeightGroup", { clear = true }),
        callback = function(args)
            local bufnr = args.buf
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
