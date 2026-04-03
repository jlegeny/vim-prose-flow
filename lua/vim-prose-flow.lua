--[[
ProseFlow: A Neovim plugin for visualizing sentence length and rhythm.
CORE PRINCIPLES:
1. Sentences span multiple lines (hard-wrapped).
2. Ignore non-prose: YAML, HTML tags, Markdown images, and URLs.
3. Show exactly one length marker per sentence, aligned after the longest line.
]]--

local M = {}
local ns_id = vim.api.nvim_create_namespace("ProseFlow")
local timer = vim.loop.new_timer()

M.config = {
    min_length = 20,
    max_length = 150,
    low_color = "#2e3440",  -- Deep Nord Blue
    high_color = "#81a1c1", -- Clear Nord Blue
    low_fg = "#616e88",     -- Muted Blue-Gray
    high_fg = "#eceff4",    -- Bright Snow
    debounce_ms = 150,
    show_stats = true,
}

--------------------------------------------------------------------------------
-- COLOR HELPERS
--------------------------------------------------------------------------------

local function hex_to_rgb(hex)
    hex = hex:gsub("#", "")
    return {
        r = tonumber(hex:sub(1, 2), 16),
        g = tonumber(hex:sub(3, 4), 16),
        b = tonumber(hex:sub(5, 6), 16),
    }
end

local function interpolate_color(ratio)
    local low = hex_to_rgb(M.config.low_color)
    local high = hex_to_rgb(M.config.high_color)
    local l_fg = hex_to_rgb(M.config.low_fg)
    local h_fg = hex_to_rgb(M.config.high_fg)

    local function mix(a, b) return math.floor(a + (b - a) * ratio) end

    local bg = string.format("#%02x%02x%02x", mix(low.r, high.r), mix(low.g, high.g), mix(low.b, high.b))
    local fg = string.format("#%02x%02x%02x", mix(l_fg.r, h_fg.r), mix(l_fg.g, h_fg.g), mix(l_fg.b, h_fg.b))
    
    local hl_name = "ProseFlow_" .. bg:gsub("#", "") .. fg:gsub("#", "")
    vim.api.nvim_set_hl(0, hl_name, { bg = bg, fg = fg })
    return hl_name
end

--------------------------------------------------------------------------------
-- CONTENT MASKING (The "Ignore" Logic)
--------------------------------------------------------------------------------

local function create_mask(text)
    local is_masked = {}
    for i = 1, #text do is_masked[i] = false end

    local function apply_mask(pat)
        local start = 1
        while true do
            local s, e = text:find(pat, start)
            if not s then break end
            for i = s, e do is_masked[i] = true end
            start = e + 1
        end
    end

    -- 1. YAML Preamble
    if text:sub(1, 3) == "---" then
        local yaml_end = text:find("\n---", 4, true)
        if yaml_end then
            local end_line = text:find("\n", yaml_end + 4, true) or #text
            for i = 1, end_line do is_masked[i] = true end
        end
    end

    -- 2. Markdown Images and Standalone URLs
    apply_mask("!%[.-%]%(.-%)")
    apply_mask("https?://[%w-_%.%?%+%:=&%%#/]+")
    apply_mask("<[^>]+>")

    -- 3. Markdown Links: Keep text, mask brackets and URL part
    local link_start = 1
    while true do
        local s, e = text:find("%[.-%]%(.-%)", link_start)
        if not s then break end
        is_masked[s] = true -- '['
        local mid = text:find("%]%(", s)
        if mid then
            for i = mid, e do is_masked[i] = true end -- '](url)'
        end
        link_start = e + 1
    end

    -- Build the detection string (masked = spaces)
    local detection_parts = {}
    for i = 1, #text do
        detection_parts[i] = is_masked[i] and " " or text:sub(i, i)
    end

    return table.concat(detection_parts), is_masked
end

--------------------------------------------------------------------------------
-- RENDERING
--------------------------------------------------------------------------------

local function get_pos_info(pos, line_starts)
    local offset = pos - 1
    for i = #line_starts, 1, -1 do
        if offset >= line_starts[i] then
            return i - 1, offset - line_starts[i]
        end
    end
    return 0, 0
end

local function apply_visuals(bufnr, masked_text, is_masked, line_starts, max_width)
    local sentences = {}
    local offset = 1

    -- Stage 1: Identify Sentences in clean text
    while true do
        local s, e = masked_text:find("([^.!?]+[.!?]?)%s*", offset)
        if not s then break end
        
        local prose_match = masked_text:sub(s, e):find("%S")
        if prose_match then
            local actual_s = s + prose_match - 1
            local length = #masked_text:sub(actual_s, e):gsub("%s+", " ")
            
            if length > 3 then
                local ratio = math.max(0, math.min((length - M.config.min_length) / (M.config.max_length - M.config.min_length), 1))
                local quantized = math.floor(ratio * 255 + 0.5) / 255
                table.insert(sentences, { start_pos = actual_s, end_pos = e, length = length, hl = interpolate_color(quantized) })
            end
        end
        offset = e + 1
    end

    -- Stage 2: Draw Highlights (Fragmented to avoid masked tags/links)
    for _, sent in ipairs(sentences) do
        local chunk_start = nil
        for i = sent.start_pos, sent.end_pos do
            local highlightable = not is_masked[i]
            if highlightable and not chunk_start then
                chunk_start = i
            elseif not highlightable and chunk_start then
                local r1, c1 = get_pos_info(chunk_start, line_starts)
                local r2, c2 = get_pos_info(i, line_starts)
                vim.api.nvim_buf_set_extmark(bufnr, ns_id, r1, c1, { end_row = r2, end_col = c2, hl_group = sent.hl })
                chunk_start = nil
            end
        end
        if chunk_start then
            local r1, c1 = get_pos_info(chunk_start, line_starts)
            local r2, c2 = get_pos_info(sent.end_pos + 1, line_starts)
            vim.api.nvim_buf_set_extmark(bufnr, ns_id, r1, c1, { end_row = r2, end_col = c2, hl_group = sent.hl })
        end
    end

    -- Stage 3: Draw Stats
    if M.config.show_stats then
        local target_col = max_width + 4
        local row_claimed = {}
        for _, sent in ipairs(sentences) do
            local start_row = get_pos_info(sent.start_pos, line_starts)
            local end_row = get_pos_info(sent.end_pos, line_starts)
            for r = start_row, end_row do
                local line_prose = masked_text:sub(line_starts[r+1] + 1, line_starts[r+2] or #masked_text):match("%S")
                if not row_claimed[r] and line_prose then
                    vim.api.nvim_buf_set_extmark(bufnr, ns_id, r, 0, {
                        virt_text = { { tostring(sent.length), sent.hl } },
                        virt_text_pos = "overlay",
                        virt_text_win_col = target_col,
                    })
                    row_claimed[r] = true
                    break
                end
            end
        end
    end
end

--------------------------------------------------------------------------------
-- MAIN LOOP & API
--------------------------------------------------------------------------------

local function update_highlights(bufnr)
    if not vim.api.nvim_buf_is_valid(bufnr) or not vim.b[bufnr].prose_flow_enabled then
        vim.api.nvim_buf_clear_namespace(bufnr, ns_id, 0, -1)
        return 
    end

    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local line_starts, max_width, offset = {0}, 0, 0
    for i, line in ipairs(lines) do
        offset = offset + #line + 1
        line_starts[i+1] = offset
        max_width = math.max(max_width, vim.fn.strdisplaywidth(line))
    end

    local full_text = table.concat(lines, "\n")
    local masked_text, is_masked = create_mask(full_text)

    vim.api.nvim_buf_clear_namespace(bufnr, ns_id, 0, -1)
    apply_visuals(bufnr, masked_text, is_masked, line_starts, max_width)
end

function M.toggle()
    local bufnr = vim.api.nvim_get_current_buf()
    vim.b[bufnr].prose_flow_enabled = not vim.b[bufnr].prose_flow_enabled
    update_highlights(bufnr)
    print("Prose Flow: " .. (vim.b[bufnr].prose_flow_enabled and "On" or "Off"))
end

function M.toggle_stats()
    M.config.show_stats = not M.config.show_stats
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_valid(bufnr) and vim.b[bufnr].prose_flow_enabled then
            update_highlights(bufnr)
        end
    end
    print("Prose Flow Stats: " .. (M.config.show_stats and "On" or "Off"))
end

function M.setup(user_config)
    M.config = vim.tbl_deep_extend("force", M.config, user_config or {})
    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "BufWinEnter", "WinResized" }, {
        group = vim.api.nvim_create_augroup("ProseFlowGroup", { clear = true }),
        callback = function(args)
            if vim.b[args.buf].prose_flow_enabled then
                timer:stop()
                timer:start(M.config.debounce_ms, 0, vim.schedule_wrap(function() update_highlights(args.buf) end))
            end
        end,
    })
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_valid(bufnr) and vim.b[bufnr].prose_flow_enabled then update_highlights(bufnr) end
    end
end

return M
