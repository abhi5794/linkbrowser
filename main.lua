--[[--
Main plugin logic: hook into readerlink, manage settings and history.

BUG FIXES (vs. previous version):
1. Plugin is now a WidgetContainer:extend{...} class so the loader can call
   plugin.new(plugin, attr) — the old plain table had no .new, causing
   "Failed to initialize linkbrowser plugin: attempt to call a nil value".
2. addToExternalLinkDialog(idx, fn_button): fn_button must be a FUNCTION
   (this, link_url) -> button table, matching readerlink.lua:1641
   (local button = fn_button(self, link_url)).
3. addToMainMenu(menu_items) uses menu_items.key = {...}, not
   table.insert(tab.items, ...) — menu_items is a keyed table, not a list.
4. dismissableRunInSubprocess returns (completed, unpack(ret_values)); we
   return a single table from the task to avoid multi-value serialization.

All hook points verified against KOReader commit 37c3f53.

@module koplugin.linkbrowser.main
]]

local DataStorage = require("datastorage")
local InfoMessage = require("ui/widget/infomessage")
local LuaSettings = require("luasettings")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local LinkBrowser = WidgetContainer:extend{
    name = "linkbrowser",
    is_doc_only = true,

    settings = nil,
    history = nil,
    history_max = 50,

    _original_onGoToExternalLink = nil,
    _info_dialog = nil,
}

function LinkBrowser:init()
    self.settings = LuaSettings:open(
        DataStorage:getDataDir() .. "/settings.linkbrowser.lua"
    )

    self.history = {}

    -- Hook into the readerlink external-link dialog
    local link = self.ui and self.ui.link
    if link then
        -- Add "Open in Link browser" button to the external-link dialog.
        -- fn_button is called as fn_button(this, link_url) and must return a
        -- button table { text = ..., callback = ... } (see readerlink.lua:1641).
        link:addToExternalLinkDialog("10_linkbrowser", function(this, link_url)
            return {
                text = _("Open in Link browser"),
                callback = function()
                    if this.external_link_dialog then
                        UIManager:close(this.external_link_dialog)
                    end
                    self:openUrl(link_url)
                end,
            }
        end)

        -- Optionally override onGoToExternalLink for direct-tap mode
        if self:isOverrideEnabled() then
            self:_installOverride()
        end
    end

    self.ui.menu:registerToMainMenu(self)
end

--- Check whether direct-tap override mode is enabled.
function LinkBrowser:isOverrideEnabled()
    local val = self.settings:readSetting("override_external_link", false)
    return val == true
end

--- Install the override on link.onGoToExternalLink (saves original).
--- readerlink.lua:979 — onGoToExternalLink(link_url) returns true.
function LinkBrowser:_installOverride()
    local link = self.ui.link
    if not link then return end

    if not self._original_onGoToExternalLink then
        self._original_onGoToExternalLink = link.onGoToExternalLink
    end

    link.onGoToExternalLink = function(this, link_url)
        self:openUrl(link_url)
        return true
    end
end

--- Remove the override, restoring the original method.
function LinkBrowser:_removeOverride()
    local link = self.ui.link
    if not link then return end

    if self._original_onGoToExternalLink then
        link.onGoToExternalLink = self._original_onGoToExternalLink
        self._original_onGoToExternalLink = nil
    end
end

--- Toggle direct-tap override mode from the plugin menu.
function LinkBrowser:toggleOverride()
    local current = self:isOverrideEnabled()
    local new_val = not current
    self.settings:saveSetting("override_external_link", new_val)
    self.settings:flush()

    if new_val then
        self:_installOverride()
        UIManager:show(InfoMessage:new{
            text = _("Link browser: direct tap enabled"),
        })
    else
        self:_removeOverride()
        UIManager:show(InfoMessage:new{
            text = _("Link browser: direct tap disabled"),
        })
    end
end

--- Open a URL: fetch, sanitize, display in modal browser view.
function LinkBrowser:openUrl(url)
    if not NetworkMgr:isOnline() then
        UIManager:show(InfoMessage:new{
            text = _("Not connected to Wi-Fi.\nConnect and try again."),
        })
        return
    end

    local Trapper = require("ui/trapper")
    Trapper:wrap(function()
        local fetcher = require("fetcher")
        local sanitizer = require("sanitizer")

        -- dismissableRunInSubprocess returns (completed, unpack(ret_values)).
        -- Return a single table from the task to avoid multi-value issues.
        local completed, result = Trapper:dismissableRunInSubprocess(function()
            local res, err = fetcher.fetch(url)
            if err then
                return { error = err }
            end
            return { ok = res }
        end, _("Fetching page…"))

        if not completed then
            UIManager:show(InfoMessage:new{ text = _("Cancelled.") })
            return
        end
        if not result then
            UIManager:show(InfoMessage:new{ text = _("Fetch failed.") })
            return
        end
        if result.error then
            UIManager:show(InfoMessage:new{
                text = T(_("Fetch failed: %1"), result.error),
            })
            return
        end

        local cleaned = sanitizer.sanitize(result.ok.body, url)

        if sanitizer.isProbablyJS(cleaned.body) then
            UIManager:show(InfoMessage:new{
                text = _("This page requires JavaScript,\n"
                    .. "which KOReader cannot run.\n\n"
                    .. "Try viewing it on a phone or desktop."),
            })
            return
        end

        self:_addToHistory(url, cleaned.title or "", cleaned.body)

        local browserview = require("browserview")
        local view = browserview:new{
            url = url,
            title = cleaned.title or _("Untitled"),
            html_body = cleaned.body,
            font_size = self:getFontSize(),
            linkbrowser = self,
        }
        UIManager:show(view)
    end)
end

--- Get font size setting.
function LinkBrowser:getFontSize()
    return self.settings:readSetting("font_size", 24)
end

--- Set font size.
function LinkBrowser:setFontSize(size)
    self.settings:saveSetting("font_size", size)
    self.settings:flush()
end

--- Add URL to history.
function LinkBrowser:_addToHistory(url, title, html_body)
    table.insert(self.history, 1, {
        url = url,
        title = title,
        html_body = html_body,
        timestamp = os.time(),
    })
    while #self.history > self.history_max do
        table.remove(self.history)
    end
end

--- Get history.
function LinkBrowser:getHistory()
    return self.history
end

--- Clear history.
function LinkBrowser:clearHistory()
    self.history = {}
    UIManager:show(InfoMessage:new{ text = _("History cleared") })
end

--- Register in the reader menu.
--- menu_items is a keyed table (see readermenu.lua:341, kosync.lua:206).
function LinkBrowser:addToMainMenu(menu_items)
    menu_items.linkbrowser = {
        text = _("Link browser"),
        callback = function()
            self:showInfo()
        end,
    }
end

--- Show plugin info dialog.
function LinkBrowser:showInfo()
    local ButtonDialog = require("ui/widget/buttondialog")
    local history_count = #self.history
    local override_status = self:isOverrideEnabled() and _("ON") or _("OFF")

    local buttons = {
        {
            {
                text = T(_("Toggle direct tap: %1"), override_status),
                callback = function()
                    self:toggleOverride()
                    if self._info_dialog then
                        UIManager:close(self._info_dialog)
                    end
                end,
            },
        },
        {
            {
                text = T(_("History: %1 entries"), history_count),
                callback = function()
                    local history_text = {}
                    for i, entry in ipairs(self.history) do
                        if i <= 20 then
                            table.insert(history_text,
                                string.format("%d. %s", i, entry.title or entry.url))
                        end
                    end
                    local text = #history_text > 0
                        and table.concat(history_text, "\n")
                        or _("History is empty")
                    UIManager:show(InfoMessage:new{ text = text })
                end,
            },
        },
        {
            {
                text = _("Clear history"),
                callback = function()
                    self:clearHistory()
                    if self._info_dialog then
                        UIManager:close(self._info_dialog)
                    end
                end,
            },
        },
        {
            {
                text = _("Close"),
                callback = function()
                    if self._info_dialog then
                        UIManager:close(self._info_dialog)
                    end
                end,
            },
        },
    }

    self._info_dialog = ButtonDialog:new{
        title = _("Link browser"),
        buttons = buttons,
    }
    UIManager:show(self._info_dialog)
end

return LinkBrowser