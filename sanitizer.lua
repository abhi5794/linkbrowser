--[[--
HTML sanitization for linkbrowser: strip scripts/styles/iframes/forms/nav,
prefer <article>/<main> content, absolutize hrefs, replace images with alt text.

@module koplugin.linkbrowser.sanitizer
]]

local socket_url = require("socket.url")
local logger = require("logger")

local Sanitizer = {}

--- Remove dangerous tags and their content.
local function stripTags(html, tags)
    for _, tag in ipairs(tags) do
        -- Remove paired tags and their content (including nested)
        html = html:gsub("(?is)<" .. tag .. "[^>]*>.*?</" .. tag .. ">", "")
        -- Remove self-closing or unclosed variants
        html = html:gsub("(?is)<" .. tag .. "[^>]*>", "")
    end
    return html
end

--- Remove HTML comments.
local function stripComments(html)
    return html:gsub("(?s)<!%-%-.-%-%->", "")
end

--- Remove script/style content blocks.
local function stripScriptStyles(html)
    return stripTags(html, { "script", "style", "noscript" })
end

--- Extract the <title> if present.
local function extractTitle(html)
    local title = html:match("(?is)<title[^>]*>(.-)</title>")
    if title then
        -- Strip any tags inside title and decode basic entities
        title = title:gsub("(?is)<[^>]+>", "")
        title = title:gsub("&amp;", "&"):gsub("&lt;", "<"):gsub("&gt;", ">")
            :gsub("&quot;", '"'):gsub("&#39;", "'"):gsub("&nbsp;", " ")
        title = title:gsub("^%s+", ""):gsub("%s+$", "")
        return title
    end
    return nil
end

--- Prefer <article> or <main> content, else <body>, else the whole thing.
local function extractMainContent(html)
    -- Try <article> first
    local article = html:match("(?is)<article[^>]*>(.*)</article>")
    if article and #article > 100 then
        return article
    end

    -- Try <main>
    local main = html:match("(?is)<main[^>]*>(.*)</main>")
    if main and #main > 100 then
        return main
    end

    -- Try <body>
    local body = html:match("(?is)<body[^>]*>(.*)</body>")
    if body then
        return body
    end

    -- No body found; use everything outside <head>
    local outside_head = html:gsub("(?is)<head[^>]*>.*?</head>", "")
    return outside_head
end

--- Replace <img> tags with their alt text (v1: no images).
local function replaceImagesWithAlt(html)
    return html:gsub("(?is)<img[^>]*>", function(tag)
        local alt = tag:match("(?i)alt%s*=%s*[\"'](.-)[\"']")
            or tag:match("(?i)alt%s*=%s*([%w_]+)")
        if alt and alt ~= "" then
            return " [" .. alt .. "] "
        end
        return ""
    end)
end

--- Rewrite all href attributes to absolute URLs based on base_url.
local function absolutizeHrefs(html, base_url)
    return html:gsub("(?i)href%s*=%s*[\"'](.-)[\"']", function(href)
        -- Skip anchors-only links (#section), javascript:, mailto:, tel:
        if href:match("^#") or href:match("^javascript:") or href:match("^mailto:") or href:match("^tel:") then
            return 'href="' .. href .. '"'
        end
        local absolute = socket_url.absolute(base_url, href)
        return 'href="' .. absolute .. '"'
    end)
end

--- Strip remaining attributes that could trigger behavior (on* handlers, etc.).
local function stripAttributes(html)
    -- Remove on* event handlers
    html = html:gsub("(?is)%s+on%w+%s*=%s*[\"'][^\"']*[\"']", "")
    html = html:gsub("(?is)%s+on%w+%s*=%s*[%w_]+", "")
    -- Remove srcset, data-* that might be large
    html = html:gsub("(?is)%s+srcset%s*=%s*[\"'][^\"']*[\"']", "")
    return html
end

--- Remove navigation and other non-content blocks.
local function stripNonContent(html)
    return stripTags(html, { "nav", "aside", "form", "iframe", "svg", "object", "embed" })
end

--- Count visible text characters in HTML (rough).
local function countText(html)
    local no_tags = html:gsub("(?s)<[^>]+>", "")
    return #no_tags
end

--- Main sanitize entry point.
--- @string html Raw HTML string.
--- @string base_url Base URL for resolving relative hrefs.
--- @return table { body = string, title = string|nil, text_ratio = number }
function Sanitizer.sanitize(html, base_url)
    if not html then
        return { body = "", title = nil, text_ratio = 0 }
    end

    local original_len = #html

    -- Extract title before stripping
    local title = extractTitle(html)

    -- Remove scripts, styles, comments
    html = stripScriptStyles(html)
    html = stripComments(html)

    -- Remove navigation/forms/etc.
    html = stripNonContent(html)

    -- Extract main content
    html = extractMainContent(html)

    -- Replace images with alt text
    html = replaceImagesWithAlt(html)

    -- Absolutize hrefs
    html = absolutizeHrefs(html, base_url)

    -- Strip dangerous attributes
    html = stripAttributes(html)

    -- Truncate very long content (e-ink rendering is slow)
    local MAX_CONTENT = 500 * 1024 -- 500KB of HTML after sanitization
    if #html > MAX_CONTENT then
        html = html:sub(1, MAX_CONTENT)
    end

    local text_len = countText(html)
    local text_ratio = (original_len > 0) and (text_len / original_len) or 0

    return {
        body = html,
        title = title,
        text_ratio = text_ratio,
    }
end

--- Check if a sanitized page has too little text (probably JS-rendered).
function Sanitizer.isProbablyJS(html)
    local text_len = countText(html)
    if text_len < 200 then
        return true
    end
    return false
end

return Sanitizer