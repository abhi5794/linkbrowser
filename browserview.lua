--[[--
Modal browser view for linkbrowser: an InputContainer holding a
FrameContainer with TitleBar, ScrollHtmlWidget, and ButtonTable.

Patterned after frontend/ui/widget/footnotewidget.lua and
frontend/ui/widget/textviewer.lua (verified against KOReader commit 37c3f53).

Content updates use ScrollHtmlWidget.htmlbox_widget:setContent() to avoid
rebuilding the entire widget tree.

BUG FIX: ScrollHtmlWidget uses scrollText(direction) with numeric 1/-1
(direction parameter, not a string like "down"/"up"). See scrollhtmlwidget.lua:411.

@module koplugin.linkbrowser.browserview
]]

local _ = require("gettext")
local Device = require("device")
local Blitbuffer = require("ffi/blitbuffer")
local Screen = Device.screen
local Size = require("ui/size")
local Geom = require("ui/geometry")

local InputContainer = require("ui/widget/container/inputcontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local CenterContainer = require("ui/widget/container/centercontainer")
local VerticalGroup = require("ui/widget/verticalgroup")
local TitleBar = require("ui/widget/titlebar")
local ButtonTable = require("ui/widget/buttontable")
local ScrollHtmlWidget = require("ui/widget/scrollhtmlwidget")
local UIManager = require("ui/uimanager")
local logger = require("logger")

--- Default font size: matches ScrollHtmlWidget's own default (scaleBySize(24)).
--- Font sizes are stored as unscaled values and passed through Screen:scaleBySize()
--- before layout, exactly like textviewer/dictquicklookup do.
local DEFAULT_FONT_SIZE = 24
local MIN_FONT_SIZE = 12
local MAX_FONT_SIZE = 48

--- Simple CSS. MuPDF supports only part of CSS.
--- body padding keeps text off the widget edges (fixes clipped edge fields).
local CSS = [[
body { background: white; color: black; line-height: 1.4; margin: 0; padding: 0.5em; }
a { color: #0066cc; text-decoration: underline; }
p { margin: 0.5em 0; }
h1, h2, h3, h4, h5, h6 { margin: 0.5em 0 0.3em 0; font-weight: bold; }
blockquote { margin: 0.5em 1em; padding-left: 0.5em; border-left: 2px solid #ccc; }
pre, code { font-family: monospace; background: #f0f0f0; }
table { border-collapse: collapse; width: 100%; }
td, th { border: 1px solid #ccc; padding: 0.3em; }
ul, ol { margin: 0.5em 0; padding-left: 1.5em; }
li { margin: 0.2em 0; }
]]

local BrowserView = InputContainer:extend{
    url = nil,           -- current URL
    title = nil,         -- page title
    html_body = nil,     -- sanitized HTML body
    linkbrowser = nil,   -- reference to the LinkBrowser plugin
    history = nil,       -- history stack: array of {url, title, html_body}
    font_size = nil,

    scroll_widget = nil,
    titlebar = nil,
    button_table = nil,
}

--- Build the browser view widget.
function BrowserView:init()
    local screen_w = Screen:getWidth()
    local screen_h = Screen:getHeight()

    -- 85% width, 75% height
    local widget_w = math.floor(screen_w * 0.85)
    local widget_h = math.floor(screen_h * 0.75)

    self.font_size = self.font_size or DEFAULT_FONT_SIZE
    self.history = self.history or {}

    -- Title bar with close button (✕ icon on the right)
    self.titlebar = TitleBar:new{
        title = self.title or _("Page"),
        width = widget_w,
        align = "left",
        with_bottom_line = true,
        close_callback = function()
            self:close()
        end,
    }

    -- HTML widget: leave room for title + buttons
    local title_h = self.titlebar:getHeight()
    local buttons_h = 80 -- approximate for a 3-row ButtonTable
    local html_height = widget_h - title_h - buttons_h
    if html_height < 100 then html_height = 100 end

    self.scroll_widget = ScrollHtmlWidget:new{
        html_body = self.html_body or "<p>No content</p>",
        css = CSS,
        width = widget_w - 2 * Size.padding.small,
        height = html_height,
        default_font_size = Screen:scaleBySize(self.font_size),
        is_xhtml = false,
        dialog = self,
        html_link_tapped_callback = function(link)
            -- link is a mupdf link object with .uri field (readerlink.lua:856)
            self:onLinkTapped(link)
        end,
        highlight_text_selection = false,
    }

    -- Button table
    self.button_table = ButtonTable:new{
        width = widget_w,
        buttons = {
            {
                {
                    text = _("◀ Back"),
                    enabled = #self.history > 0,
                    callback = function() self:goBack() end,
                },
                {
                    text = _("A−"),
                    callback = function() self:adjustFontSize(-2) end,
                },
            },
            {
                {
                    text = _("A+"),
                    callback = function() self:adjustFontSize(2) end,
                },
                {
                    text = _("Reload"),
                    callback = function() self:reload() end,
                },
            },
            {
                {
                    text = _("QR"),
                    callback = function() self:showQR() end,
                },
                {
                    text = _("Close"),
                    callback = function() self:close() end,
                },
            },
        },
        zero_sep = true,
    }

    -- Stack vertically inside a frame
    local frame = FrameContainer:new{
        radius = Size.radius.window,
        padding = Size.padding.small,
        margin = 0,
        bordersize = Size.border.window,
        background = Blitbuffer.COLOR_WHITE,
        VerticalGroup:new{
            self.titlebar,
            CenterContainer:new{
                dimen = Geom:new{ w = widget_w - 2 * Size.padding.small, h = html_height },
                self.scroll_widget,
            },
            CenterContainer:new{
                dimen = Geom:new{ w = widget_w - 2 * Size.padding.small, h = buttons_h },
                self.button_table,
            },
        },
    }

    -- Center the frame on screen (CenterContainer computes the centered dimen)
    local center = CenterContainer:new{
        dimen = Geom:new{ w = screen_w, h = screen_h },
        frame,
    }
    self[1] = center

    -- Compute the frame's actual on-screen geometry so setDirty/refresh
    -- targets the correct region (fixes missing refresh + edge clipping).
    local frame_size = frame:getSize()
    local fx = math.floor((screen_w - frame_size.w) / 2)
    local fy = math.floor((screen_h - frame_size.h) / 2)
    self.dimen = Geom:new{ x = fx, y = fy, w = frame_size.w, h = frame_size.h }
end

--- Handle a link tap inside the HTML widget.
--- link.uri is the URL field from mupdf (readerlink.lua:856, readerdictionary.lua:868).
function BrowserView:onLinkTapped(link)
    local uri = link.uri
    if not uri or uri == "" then return end

    -- Only handle http(s) links
    if not uri:lower():match("^https?://") then return end

    -- Skip pure anchors
    if uri:match("^#") then return end

    -- Push current state onto history
    table.insert(self.history, {
        url = self.url,
        title = self.title,
        html_body = self.html_body,
    })

    -- Load the new URL (fetch + sanitize)
    self:loadUrl(uri)
end

--- Fetch a URL, sanitize, and update the displayed content in place.
function BrowserView:loadUrl(url)
    local Trapper = require("ui/trapper")
    local InfoMessage = require("ui/widget/infomessage")
    local Fetcher = require("fetcher")
    local Sanitizer = require("sanitizer")
    local NetworkMgr = require("ui/network/manager")

    if not NetworkMgr:isOnline() then
        UIManager:show(InfoMessage:new{ text = _("Not connected to Wi-Fi.") })
        return
    end

    Trapper:wrap(function()
        local completed, result = Trapper:dismissableRunInSubprocess(function()
            local res, err = Fetcher.fetch(url)
            if err then
                return { error = err }
            end
            return { ok = res }
        end, _("Loading…"))

        if not completed then return end
        if not result or result.error then
            UIManager:show(InfoMessage:new{
                text = (result and result.error) or _("Failed to load page"),
            })
            return
        end

        local sanitized = Sanitizer.sanitize(result.ok.body, url)

        if Sanitizer.isProbablyJS(sanitized.body) then
            UIManager:show(InfoMessage:new{
                text = _("This page probably needs JavaScript."),
            })
        end

        self.url = url
        self.title = sanitized.title or url
        self.html_body = sanitized.body
        self:setContent(self.url, self.html_body, self.title)
    end)
end

--- Update the displayed content in place without pushing to history.
--- Used for reload.
function BrowserView:reload()
    if not self.url then return end

    local Trapper = require("ui/trapper")
    local InfoMessage = require("ui/widget/infomessage")
    local Fetcher = require("fetcher")
    local Sanitizer = require("sanitizer")
    local NetworkMgr = require("ui/network/manager")

    if not NetworkMgr:isOnline() then
        UIManager:show(InfoMessage:new{ text = _("Not connected to Wi-Fi.") })
        return
    end

    Trapper:wrap(function()
        local completed, result = Trapper:dismissableRunInSubprocess(function()
            local res, err = Fetcher.fetch(self.url)
            if err then
                return { error = err }
            end
            return { ok = res }
        end, _("Reloading…"))

        if not completed then return end
        if not result or result.error then
            UIManager:show(InfoMessage:new{
                text = (result and result.error) or _("Failed to reload page"),
            })
            return
        end

        local sanitized = Sanitizer.sanitize(result.ok.body, self.url)
        self.html_body = sanitized.body
        self:setContent(self.url, self.html_body, self.title)
    end)
end

--- Replace the displayed content in place.
--- Uses htmlbox_widget:setContent() to avoid rebuilding the widget tree.
function BrowserView:setContent(url, html_body, title)
    self.url = url
    self.html_body = html_body
    self.title = title

    -- Update title bar
    if self.titlebar then
        self.titlebar:setTitle(title or _("Page"))
    end

    -- Update HTML content in place
    if self.scroll_widget and self.scroll_widget.htmlbox_widget then
        self.scroll_widget.htmlbox_widget:setContent(
            html_body, CSS, Screen:scaleBySize(self.font_size), false, nil, nil
        )
        -- Reset scroll position to top (resetScroll exists at scrollhtmlwidget.lua:124)
        if self.scroll_widget.resetScroll then
            self.scroll_widget:resetScroll()
        end
    end

    -- Full refresh so the whole modal (content + title bar) is redrawn.
    UIManager:setDirty(self, function()
        return "ui", self.dimen
    end)
end

--- Go back in history.
function BrowserView:goBack()
    if #self.history == 0 then
        self:close()
        return
    end

    local prev = table.remove(self.history)
    self:setContent(prev.url, prev.html_body, prev.title)
end

--- Adjust font size by delta (persisted to plugin settings).
function BrowserView:adjustFontSize(delta)
    self.font_size = math.max(MIN_FONT_SIZE, math.min(MAX_FONT_SIZE, self.font_size + delta))
    -- Persist so the new size becomes the default next time
    if self.linkbrowser and self.linkbrowser.setFontSize then
        self.linkbrowser:setFontSize(self.font_size)
    end
    -- Update content with new font size
    if self.scroll_widget and self.scroll_widget.htmlbox_widget then
        self.scroll_widget.htmlbox_widget:setContent(
            self.html_body, CSS, Screen:scaleBySize(self.font_size), false, nil, nil
        )
        if self.scroll_widget.resetScroll then
            self.scroll_widget:resetScroll()
        end
    end
    -- Full refresh so the resized text is fully redrawn
    UIManager:setDirty(self, function()
        return "ui", self.dimen
    end)
end

--- Show QR code for the current URL.
function BrowserView:showQR()
    local QRMessage = require("ui/widget/qrmessage")
    UIManager:show(QRMessage:new{
        text = self.url or "",
    })
end

--- Close the browser view.
function BrowserView:close()
    UIManager:close(self)
end

--- onShow: full-screen refresh so the modal is drawn cleanly on open.
--- (UIManager dispatches the "Show" event here; see eventlistener.lua:35.)
function BrowserView:onShow()
    UIManager:setDirty(nil, function()
        return "ui", nil
    end)
    return true
end

--- onCloseWidget: full-screen refresh so the underlying screen is repainted
--- cleanly after the modal closes (no ghosting/garbage at the edges).
function BrowserView:onCloseWidget()
    UIManager:setDirty(nil, function()
        return "ui", nil
    end)
    return true
end

return BrowserView