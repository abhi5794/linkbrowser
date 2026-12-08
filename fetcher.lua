--[[--
HTTP fetching for linkbrowser, with redirect handling, content-type checks
and size caps. Mirrors the patterns of plugins/opds.koplugin/opdsclient.lua
and frontend/socketutil.lua against KOReader 37c3f53.

@module koplugin.linkbrowser.fetcher
]]

local socket = require("socket")
local socketutil = require("socketutil")
local http = require("socket.http")

local logger = require("logger")

local Fetcher = {}

local MAX_BYTES = 2 * 1024 * 1024 -- 2 MB cap
local BLOCK_TIMEOUT = socketutil.FILE_BLOCK_TIMEOUT  -- 15
local TOTAL_TIMEOUT = socketutil.FILE_TOTAL_TIMEOUT  -- 60

--- Check if a URL is safe to fetch (http/https only).
local function isValidUrl(u)
    if not u then return false end
    local scheme = u:match("^([a-zA-Z][a-zA-Z0-9+.-]*)://")
    if not scheme then return false end
    scheme = scheme:lower()
    return scheme == "http" or scheme == "https"
end

--- Check content-type is acceptable.
local function isAcceptableContentType(ct)
    if not ct then return true end -- servers may omit it; assume html
    ct = ct:lower()
    return ct:find("text/html") ~= nil
        or ct:find("text/plain") ~= nil
        or ct:find("application/xhtml") ~= nil
end

--- Fetch a URL using socket.http (which follows redirects automatically).
--- @string url The URL to fetch.
--- @return table|nil result { body = string, final_url = string, content_type = string } or nil, err_string
function Fetcher.fetch(url)
    if not isValidUrl(url) then
        return nil, "Not an http(s) URL"
    end

    local body_chunks = {}

    socketutil:set_timeout(BLOCK_TIMEOUT, TOTAL_TIMEOUT)

    local code, headers, status = socket.skip(1, http.request{
        url = url,
        method = "GET",
        headers = {
            ["Accept"] = "text/html,application/xhtml+xml;q=0.9,*/*;q=0.5",
        },
        sink = socketutil.table_sink(body_chunks),
    })

    socketutil:reset_timeout()

    -- Retry once on SSL handshake failure (LuaSec quirk, see opdsclient.lua)
    if code == socketutil.SSL_HANDSHAKE_CODE then
        socketutil:set_timeout(BLOCK_TIMEOUT, TOTAL_TIMEOUT)
        code, headers, status = socket.skip(1, http.request{
            url = url,
            method = "GET",
            headers = {
                ["Accept"] = "text/html,application/xhtml+xml;q=0.9,*/*;q=0.5",
            },
            sink = socketutil.table_sink(body_chunks),
        })
        socketutil:reset_timeout()
    end

    if not code then
        logger.dbg("linkbrowser: request failed for", url, ":", status)
        return nil, status or "Request failed"
    end

    if code ~= 200 then
        return nil, string.format("HTTP %d", code)
    end

    if not isAcceptableContentType(headers and headers["content-type"]) then
        return nil, "Not an HTML/text page (got "
            .. (headers and headers["content-type"] or "?") .. ")"
    end

    local body = table.concat(body_chunks)

    -- Enforce size cap
    if #body > MAX_BYTES then
        body = body:sub(1, MAX_BYTES)
    end

    return {
        body = body,
        final_url = url,
        content_type = headers and headers["content-type"] or "text/html",
    }
end

--- Check if a URL looks like a non-HTML resource (PDF, image, etc.)
--- and should be offered as a QR code instead of fetched.
function Fetcher.isNonHtmlResource(url)
    if not url then return false end
    local path = url:match("^[a-zA-Z][a-zA-Z0-9+.-]*://[^/]*(/.*)") or ""
    local ext = path:match("%.(%w+)(?:%?|#|$)")
    if not ext then return false end
    ext = ext:lower()
    local non_html = {
        pdf = true, zip = true, epub = true, djvu = true,
        png = true, jpg = true, jpeg = true, gif = true, webp = true,
        mp3 = true, mp4 = true, ogg = true, opus = true,
        exe = true, apk = true, deb = true, dmg = true, iso = true,
        gz = true, tar = true, bz2 = true, xz = true, ["7z"] = true,
    }
    return non_html[ext] ~= nil
end

return Fetcher