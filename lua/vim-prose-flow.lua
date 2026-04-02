-- IMPORTANT: Single newlines (hard wrapping) DO NOT terminate a sentence.
-- Sentences only end with . ! or ? possibly followed by whitespace/newlines.
-- Do NOT use line-by-line processing that assumes sentences are self-contained.
-- IGNORE: YAML preambles (--- ... ---) and HTML tags (<...>) must not be highlighted
-- or included in length calculations.
-- IGNORE: Markdown images (![...](...)) and URL parts of links ([text](url)) or standalone URLs.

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
    show_stats = true,      -- Display sentence length at EOL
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

    local line_starts = {}
    local max_line_width = 0
    local current_offset = 0
    for i, line in ipairs(lines) do
        line_starts[i] = current_offset
        current_offset = current_offset + #line + 1
        local width = vim.fn.strdisplaywidth(line)
        if width > max_line_width then max_line_width = width end
    end
    line_starts[#lines + 1] = current_offset

    local full_text = table.concat(lines, "\n")
    local is_masked = {}
    for i = 1, #full_text do is_masked[i] = false end
    
    -- Mask YAML preamble
    if full_text:sub(1, 3) == "---" then
        local yaml_end = full_text:find("\n---", 4, true)
        if yaml_end then
            local end_of_yaml_line = full_text:find("\n", yaml_end + 4, true) or #full_text
            for i = 1, end_of_yaml_line do is_masked[i] = true end
        end
    end

    -- Mask Markdown Images: ![alt](url)
    local img_start = 1
    while true do
        local s, e = full_text:find("!%[.-%]%(.-%)", img_start)
        if not s then break end
        for i = s, e do is_masked[i] = true end
        img_start = e + 1
    end

    -- Mask Markdown Links (brackets and URL part): [text](url)
    local link_start = 1
    while true do
        local s, e = full_text:find("%[.-%]%(.-%)", link_start)
        if not s then break end
        is_masked[s] = true -- mask '['
        local mid = full_text:find("%]%(", s)
        if mid then
            for i = mid, e do is_masked[i] = true end -- mask '](url)'
        end
        link_start = e + 1
    end

    -- Mask HTML tags
    local tag_start = 1
    while true do
        local s, e = full_text:find("<[^>]+>", tag_start)
        if not s then break end
        for i = s, e do is_masked[i] = true end
        tag_start = e + 1
    end

    -- Mask Standalone URLs
    local url_start = 1
    while true do
        local s, e = full_text:find("https?://[%w-_%.%?%+%:=&%%#/]+", url_start)
        if not s then break end
        for i = s, e do is_masked[i] = true end
        url_start = e + 1
    end

    local function pos_to_row_col(pos)
        local offset = pos - 1
        for i = #line_starts, 1, -1 do
            if offset >= line_starts[i] then
                return i - 1, offset - line_starts[i]
            end
        end
        return 0, 0
    end

    local detection_parts = {}
    for i = 1, #full_text do
        detection_parts[i] = is_masked[i] and " " or full_text:sub(i, i)
    end
    local detection_text = table.concat(detection_parts)

    local row_to_display = {}
    local sentence_list = {}

    local offset = 1
    while true do
        local start_pos, end_pos = detection_text:find("([^.!?]+[.!?]?)%s*", offset)
        if not start_pos then break end
        
        local raw_match = detection_text:sub(start_pos, end_pos)
        local text_start_rel = raw_match:find("%S")
        
        if text_start_rel then
            local actual_start = start_pos + text_start_rel - 1
            local sentence_content = detection_text:sub(actual_start, end_pos)
            local length = #sentence_content:gsub("%s+", " ")
            
            if length > 3 then
                local hl_group = get_hl_group(length)
                local start_row, _ = pos_to_row_col(actual_start)
                local end_row, _ = pos_to_row_col(end_pos)

                table.insert(sentence_list, { 
                    length = length, 
                    hl = hl_group, 
                    rows = {start = start_row, stop = end_row} 
                })
                
                local chunk_start = nil
                for i = actual_start, end_pos do
                    if not is_masked[i] then
                        if not chunk_start then chunk_start = i end
                    else
                        if chunk_start then
                            local r1, c1 = pos_to_row_col(chunk_start)
                            local r2, c2 = pos_to_row_col(i)
                            pcall(vim.api.nvim_buf_set_extmark, bufnr, ns_id, r1, c1, {
                                end_row = r2, end_col = c2,
                                hl_group = hl_group, priority = 100,
                            })
                            chunk_start = nil
                        end
                    end
                end
                if chunk_start then
                    local r1, c1 = pos_to_row_col(chunk_start)
                    local r2, c2 = pos_to_row_col(end_pos + 1)
                    pcall(vim.api.nvim_buf_set_extmark, bufnr, ns_id, r1, c1, {
                        end_row = r2, end_col = c2,
                        hl_group = hl_group, priority = 100,
                    })
                end
            end
        end
        offset = end_pos + 1
    end

    -- Assign each sentence exactly one line for its count
    for _, sent in ipairs(sentence_list) do
        for r = sent.rows.start, sent.rows.stop do
            if not row_to_display[r] then
                -- Check if this line has ANY unmasked non-space characters (prose)
                local l_start = line_starts[r + 1] + 1
                local l_end = line_starts[r + 2] or #full_text
                if detection_text:sub(l_start, l_end):match("%S") then
                    row_to_display[r] = { length = sent.length, hl = sent.hl }
                    break
                end
            end
        end
    end

    if M.config.show_stats then
        local target_col = max_line_width + 4
        local win_width = vim.api.nvim_win_get_width(0)
        
        if target_col + 5 < win_width then
            for row, data in pairs(row_to_display) do
                pcall(vim.api.nvim_buf_set_extmark, bufnr, ns_id, row, 0, {
                    virt_text = { { tostring(data.length), data.hl } },
                    virt_text_pos = "overlay",
                    virt_text_win_col = target_col,
                })
            end
        end
    end
end

function M.toggle()
    local bufnr = vim.api.nvim_get_current_buf()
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

    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "BufWinEnter", "TabEnter", "WinResized" }, {
        group = vim.api.nvim_create_augroup("SentenceWeightGroup", { clear = true }),
        callback = function(args)
            local bufnr = args.buf
            if vim.api.nvim_buf_is_valid(bufnr) and vim.b[bufnr].prose_flow_enabled then
                timer:stop()
                timer:start(M.config.debounce_ms, 0, vim.schedule_wrap(function()
                    update_highlights(bufnr)
                end))
            end
        end,
    })

    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_valid(bufnr) and vim.b[bufnr].prose_flow_enabled then
            update_highlights(bufnr)
        end
    end
end

return M
