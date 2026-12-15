-- QuickInvite: a small social button on the side of the minimap.
-- Hover it to see who's online, guild first and friends below, and click a
-- name to invite that player to your group.
--
--   Hover the button        show who's online
--   Left-click the button   keep the list open (Esc or click again closes it)
--   Right-click the button  open the Social window
--   Drag the button         move it
--   In the list: left-click invites, right-click whispers
--
-- Two looks (/qi style):
--   tab     a tiny square attached to the outside of a minimap edge; drag
--           slides it along the edges (default: left edge, bottom)
--   button  a classic round minimap button that drags around the rim
--
--   /qi              open or close the list
--   /qi style tab|button
--   /qi reset        put the button back in its default spot
--   /qi hide         hide the button (/qi show brings it back)

local ADDON_NAME, ns = ...

local DEFAULTS = {
    style  = "tab",   -- "tab" or "button"
    edge   = "LEFT",  -- tab: which minimap edge it's attached to
    offset = 0,       -- tab: distance along that edge from its bottom/left end
    angle  = 225,     -- button: degrees around the minimap (0 = right, 90 = top)
    hidden = false,
}

local TAB_SIZE     = 18
local ROUND_SIZE   = 31
local ROUND_RADIUS = 5      -- round button: how far its center sits outside the rim
local ROW_HEIGHT   = 16
local MAX_ROWS     = 24     -- rows on screen at once; the mouse wheel scrolls the rest
local PANEL_WIDTH  = 280
local PAD          = 8
local FOOTER       = 16
local HIDE_DELAY   = 0.25   -- seconds the list stays up after the mouse leaves
local REFRESH_EVERY = 60    -- seconds between background roster requests (for the count)
local WHITE        = "Interface\\Buttons\\WHITE8X8"
local ICON_ATLAS   = "socialqueuing-icon-group"
local ICON_FILE    = "Interface\\FriendsFrame\\UI-Toast-FriendOnlineIcon"

local COLOR = {
    bg      = { 0.05, 0.05, 0.07, 0.94 },
    border  = { 0, 0, 0, 1 },
    hover   = { 1, 0.82, 0, 1 },
    header  = "ffffd100",
    count   = "ff8c8c8c",
    dim     = "ff8c8c8c",
    zone    = "ff999999",
    bnet    = "ff82c5ff",
    afk     = "ffff9900",
    dnd     = "ffff3333",
}

local db
local button, panel   -- button: whichever launcher (tab or round) is in use
local launchers = {}  -- launchers.tab, launchers.button
local rows = {}
local entries = {}
local scroll = 0
local pinned = false
local hideTimer = 0

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

-- Midnight-era clients can hand addons "secret" values that can be shown
-- but not compared. Skip anything like that rather than erroring.
local function IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v) == true
end

local function Print(msg)
    print("|cffffd100QuickInvite|r: " .. msg)
end

local function Short(name, context)
    if Ambiguate then return Ambiguate(name, context or "none") end
    return (name:gsub("%-.*$", ""))
end

local function ClassHex(classFile)
    local c = classFile and ((C_ClassColor and C_ClassColor.GetClassColor and C_ClassColor.GetClassColor(classFile))
        or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]))
    if not c then return "ffffffff" end
    if c.GenerateHexColor then return c:GenerateHexColor() end
    if c.colorStr then return c.colorStr end
    return string.format("ff%02x%02x%02x", c.r * 255, c.g * 255, c.b * 255)
end

local function ClassFromGUID(guid)
    if not guid or IsSecret(guid) or not GetPlayerInfoByGUID then return end
    local ok, _, classFile = pcall(GetPlayerInfoByGUID, guid)
    if ok and type(classFile) == "string" and not IsSecret(classFile) and classFile ~= "" then
        return classFile
    end
end

local function InGroup(name)
    if not (IsInGroup and IsInGroup()) then return false end
    local n = Short(name, "none")
    return (UnitInParty and UnitInParty(n)) or (UnitInRaid and UnitInRaid(n) ~= nil) or false
end

local function Call(fn, ...)
    if fn then return pcall(fn, ...) end
end

---------------------------------------------------------------------------
-- Who's online
---------------------------------------------------------------------------

-- Remembers a player so the same person isn't listed twice (a guildie who is
-- also on your friends list shows once, under Guild).
local function MarkSeen(seen, name, guid)
    if guid then seen[guid] = true end
    if name then seen[Short(name, "none")] = true end
end

local function WasSeen(seen, name, guid)
    return (guid and seen[guid]) or (name and seen[Short(name, "none")]) or false
end

local function SortByName(list)
    table.sort(list, function(a, b) return a.display:lower() < b.display:lower() end)
end

local function CollectGuild(seen)
    local list = {}
    if not (IsInGuild and IsInGuild()) or not GetNumGuildMembers then return list end
    local total = GetNumGuildMembers() or 0
    for i = 1, total do
        local name, rank, _, level, className, zone, note, _, online, status, classFile,
              _, _, isMobile, _, _, guid = GetGuildRosterInfo(i)
        -- Mobile members are on the companion app: they can't be invited.
        if name and online and not isMobile and not IsSecret(name) and not WasSeen(seen, name, guid) then
            MarkSeen(seen, name, guid)
            list[#list + 1] = {
                kind = "guild", name = name, display = Short(name, "guild"),
                level = level, classFile = classFile, className = className,
                zone = zone, rank = rank, note = note,
                afk = status == 1, dnd = status == 2,
            }
        end
    end
    SortByName(list)
    return list
end

local function CollectCharacterFriends(seen, list)
    if not (C_FriendList and C_FriendList.GetNumFriends) then return end
    for i = 1, C_FriendList.GetNumFriends() or 0 do
        local f = C_FriendList.GetFriendInfoByIndex(i)
        if f and f.connected and not f.mobile and f.name and not IsSecret(f.name)
           and not WasSeen(seen, f.name, f.guid) then
            MarkSeen(seen, f.name, f.guid)
            list[#list + 1] = {
                kind = "friend", name = f.name, display = Short(f.name, "none"),
                level = f.level, classFile = ClassFromGUID(f.guid), className = f.className,
                zone = f.area, note = f.notes, afk = f.afk, dnd = f.dnd,
            }
        end
    end
end

-- A Battle.net friend counts only while logged in to this same game (WoW
-- Forever, not retail or Classic) in your region, since those are the only
-- ones you can group with.
local function IsInvitableGame(g)
    return g and g.isOnline and g.clientProgram == (BNET_CLIENT_WOW or "WoW")
        and (WOW_PROJECT_ID == nil or g.wowProjectID == WOW_PROJECT_ID)
        and g.isInCurrentRegion ~= false
        and g.characterName and g.characterName ~= "" and not IsSecret(g.characterName)
end

local function BNetGame(i, account)
    local n = C_BattleNet.GetFriendNumGameAccounts and C_BattleNet.GetFriendNumGameAccounts(i) or 0
    for j = 1, n do
        local g = C_BattleNet.GetFriendGameAccountInfo(i, j)
        if IsInvitableGame(g) then return g end
    end
    if IsInvitableGame(account.gameAccountInfo) then return account.gameAccountInfo end
end

local function CollectBNetFriends(seen, list)
    if not (BNGetNumFriends and C_BattleNet and C_BattleNet.GetFriendAccountInfo) then return end
    for i = 1, BNGetNumFriends() or 0 do
        local a = C_BattleNet.GetFriendAccountInfo(i)
        local g = a and BNetGame(i, a)
        if g then
            local realm = g.realmName
            local name = (realm and realm ~= "") and (g.characterName .. "-" .. realm:gsub("%s", "")) or g.characterName
            if not WasSeen(seen, name, g.playerGuid) then
                MarkSeen(seen, name, g.playerGuid)
                list[#list + 1] = {
                    kind = "bnet", name = name, display = g.characterName,
                    level = g.characterLevel, classFile = ClassFromGUID(g.playerGuid), className = g.className,
                    zone = g.areaName, realm = g.realmDisplayName or realm, faction = g.factionName,
                    accountName = a.accountName, guid = g.playerGuid, gameAccountID = g.gameAccountID,
                    note = a.note, afk = a.isAFK or g.isGameAFK, dnd = a.isDND or g.isGameBusy,
                }
            end
        end
    end
end

-- Builds the list the panel shows: a Guild section (if you're in a guild)
-- and a Friends section, each with a header row. Returns the list and how
-- many players are online in total.
local function BuildEntries()
    local seen = {}
    MarkSeen(seen, UnitName and UnitName("player"), UnitGUID and UnitGUID("player"))

    local guild = CollectGuild(seen)
    local friends = {}
    CollectCharacterFriends(seen, friends)
    CollectBNetFriends(seen, friends)
    SortByName(friends)

    local out = {}
    local function Section(title, list, emptyText)
        out[#out + 1] = { kind = "header", title = title, count = #list }
        if #list == 0 then
            out[#out + 1] = { kind = "empty", text = emptyText }
        end
        for _, e in ipairs(list) do out[#out + 1] = e end
    end
    if IsInGuild and IsInGuild() then
        Section("Guild", guild, "No guild members online")
    end
    Section("Friends", friends, "No friends online")
    return out, #guild + #friends
end

---------------------------------------------------------------------------
-- Actions
---------------------------------------------------------------------------

local function Invite(e)
    if InGroup(e.name) then
        Print(e.display .. " is already in your group.")
        return
    end
    if e.kind == "bnet" and e.gameAccountID then
        -- The Social window's own path: invites, or asks to join their group
        -- if they're already in one.
        if FriendsFrame_InviteOrRequestToJoin and e.guid then
            if Call(FriendsFrame_InviteOrRequestToJoin, e.guid, e.gameAccountID) then return end
        end
        if BNInviteFriend and Call(BNInviteFriend, e.gameAccountID) then return end
    end
    Call((C_PartyInfo and C_PartyInfo.InviteUnit) or InviteUnit, e.name)
end

local function Whisper(e)
    if e.kind == "bnet" and e.accountName then
        local tell = ChatFrame_SendBNetTell or (ChatFrameUtil and ChatFrameUtil.SendBNetTell)
        if tell then Call(tell, e.accountName) return end
    end
    Call(ChatFrame_SendTell or (ChatFrameUtil and ChatFrameUtil.SendTell), e.name)
end

local function RequestData()
    if IsInGuild and IsInGuild() then
        Call((C_GuildInfo and C_GuildInfo.GuildRoster) or GuildRoster)
    end
    if C_FriendList and C_FriendList.ShowFriends then Call(C_FriendList.ShowFriends) end
end

---------------------------------------------------------------------------
-- The list
---------------------------------------------------------------------------

-- Which side of the button the list (and its tooltips) opens on, so it
-- grows toward the middle of the screen.
local function OpensLeft()
    local x = button:GetCenter()
    local w = UIParent:GetWidth() * UIParent:GetEffectiveScale() / button:GetEffectiveScale()
    return x and w and x > w / 2
end

local function OpensDown()
    local _, y = button:GetCenter()
    local h = UIParent:GetHeight() * UIParent:GetEffectiveScale() / button:GetEffectiveScale()
    return not (y and h) or y > h / 2
end

local function StatusTag(e)
    if e.dnd then return " |c" .. COLOR.dnd .. "<DND>|r" end
    if e.afk then return " |c" .. COLOR.afk .. "<AFK>|r" end
    return ""
end

local function ShowRowTooltip(row)
    local e = row.entry
    if not (e and GameTooltip) then return end
    GameTooltip:SetOwner(row, "ANCHOR_NONE")
    GameTooltip:ClearAllPoints()
    if OpensLeft() then
        GameTooltip:SetPoint("TOPRIGHT", panel, "TOPLEFT", -4, 0)
    else
        GameTooltip:SetPoint("TOPLEFT", panel, "TOPRIGHT", 4, 0)
    end
    GameTooltip:AddLine("|c" .. ClassHex(e.classFile) .. e.display .. "|r" .. StatusTag(e))
    if e.kind == "bnet" and e.accountName then
        GameTooltip:AddLine("|c" .. COLOR.bnet .. e.accountName .. "|r")
    end
    local levelLine = (e.level and e.level > 0) and ("Level " .. e.level) or ""
    if e.className and e.className ~= "" then levelLine = levelLine .. " " .. e.className end
    if levelLine ~= "" then GameTooltip:AddLine(levelLine, 1, 1, 1) end
    if e.zone and e.zone ~= "" then GameTooltip:AddLine(e.zone, 0.8, 0.8, 0.8) end
    if e.realm and e.realm ~= "" then GameTooltip:AddLine(e.realm, 0.6, 0.6, 0.6) end
    if e.rank and e.rank ~= "" then GameTooltip:AddLine("Rank: " .. e.rank, 0.6, 0.6, 0.6) end
    if e.note and e.note ~= "" then GameTooltip:AddLine(e.note, 0.6, 0.6, 0.6, true) end
    GameTooltip:AddLine(" ")
    if InGroup(e.name) then
        GameTooltip:AddLine("Already in your group", 0.6, 0.6, 0.6)
    else
        GameTooltip:AddLine("Click to invite", 0.25, 1, 0.25)
    end
    GameTooltip:AddLine("Right-click to whisper", 0.6, 0.6, 0.6)
    GameTooltip:Show()
end

local function SetRow(row, e)
    row.entry = nil
    row.level:SetText("")
    row.zone:SetText("")
    row:SetAlpha(1)
    row:EnableMouse(false)
    row.line:Hide()
    if not e then row:Hide() return end
    row:Show()

    if e.kind == "header" then
        row.name:SetText("|c" .. COLOR.header .. e.title:upper() .. "|r  |c" .. COLOR.count .. e.count .. "|r")
        row.line:Show()
    elseif e.kind == "empty" then
        row.name:SetText("|c" .. COLOR.dim .. e.text .. "|r")
    else
        row.entry = e
        row:EnableMouse(true)
        row.level:SetText((e.level and e.level > 0) and e.level or "")
        local text = "|c" .. ClassHex(e.classFile) .. e.display .. "|r" .. StatusTag(e)
        if e.kind == "bnet" and e.accountName then
            text = text .. " |c" .. COLOR.bnet .. e.accountName .. "|r"
        end
        row.name:SetText(text)
        row.zone:SetText(e.zone and ("|c" .. COLOR.zone .. e.zone .. "|r") or "")
        if InGroup(e.name) then row:SetAlpha(0.4) end
    end
end

local function Render()
    entries = BuildEntries()
    local visible = math.min(#entries, MAX_ROWS)
    scroll = math.max(0, math.min(scroll, #entries - visible))
    for i = 1, MAX_ROWS do
        SetRow(rows[i], i <= visible and entries[scroll + i] or nil)
    end
    local below = #entries - scroll - visible
    if below > 0 then
        panel.footer:SetText(below .. " more below (scroll)")
    else
        panel.footer:SetText("Click: invite   Right-click: whisper")
    end
    panel:SetHeight(PAD * 2 + visible * ROW_HEIGHT + FOOTER)
end

local function PlacePanel()
    panel:ClearAllPoints()
    local h = OpensLeft() and "RIGHT" or "LEFT"
    local v = OpensDown() and "TOP" or "BOTTOM"
    local away = OpensLeft() and "LEFT" or "RIGHT"
    panel:SetPoint(v .. h, button, v .. away, OpensLeft() and -4 or 4, 0)
end

local function OpenPanel()
    if not panel:IsShown() then
        scroll = 0
        RequestData()
    end
    Render()
    PlacePanel()
    hideTimer = 0
    panel:Show()
end

local function TogglePinned()
    if pinned and panel:IsShown() then
        pinned = false
        panel:Hide()
    else
        pinned = true
        OpenPanel()
    end
end

---------------------------------------------------------------------------
-- Button count (refreshed whenever the roster or friends list changes)
---------------------------------------------------------------------------

local refreshQueued = false

local function UpdateCount()
    local _, online = BuildEntries()
    for _, f in pairs(launchers) do f.count:SetText(online > 0 and online or "") end
end

local function QueueRefresh()
    if not button or refreshQueued then return end
    refreshQueued = true
    local function run()
        refreshQueued = false
        UpdateCount()
        if panel:IsShown() then Render() end
    end
    if C_Timer and C_Timer.After then C_Timer.After(0.3, run) else run() end
end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------

local function Backdrop(f)
    f:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    f:SetBackdropColor(unpack(COLOR.bg))
    f:SetBackdropBorderColor(unpack(COLOR.border))
end

local function CreateRow(i)
    local row = CreateFrame("Button", nil, panel)
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -PAD - (i - 1) * ROW_HEIGHT)
    row:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -PAD, -PAD - (i - 1) * ROW_HEIGHT)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")

    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.08)

    row.line = row:CreateTexture(nil, "ARTWORK")
    row.line:SetColorTexture(1, 0.82, 0, 0.25)
    row.line:SetHeight(1)
    row.line:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 1)
    row.line:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 1)

    row.level = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.level:SetPoint("LEFT", row, "LEFT", 0, 0)
    row.level:SetWidth(20)
    row.level:SetJustifyH("LEFT")
    row.level:SetTextColor(0.6, 0.6, 0.6)

    row.zone = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.zone:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    row.zone:SetWidth(100)
    row.zone:SetJustifyH("RIGHT")
    row.zone:SetWordWrap(false)

    row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.name:SetPoint("LEFT", row.level, "RIGHT", 2, 0)
    row.name:SetPoint("RIGHT", row.zone, "LEFT", -4, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)

    row:SetScript("OnClick", function(self, mouse)
        if not self.entry then return end
        if mouse == "RightButton" then Whisper(self.entry) else Invite(self.entry) end
    end)
    row:SetScript("OnEnter", ShowRowTooltip)
    row:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    return row
end

local function CreatePanel()
    panel = CreateFrame("Frame", "QuickInvitePanel", UIParent, "BackdropTemplate")
    panel:SetWidth(PANEL_WIDTH)
    panel:SetFrameStrata("DIALOG")
    panel:SetClampedToScreen(true)
    panel:EnableMouse(true)
    panel:EnableMouseWheel(true)
    panel:Hide()
    Backdrop(panel)

    for i = 1, MAX_ROWS do rows[i] = CreateRow(i) end

    panel.footer = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    panel.footer:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", PAD, PAD - 2)
    panel.footer:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -PAD, PAD - 2)
    panel.footer:SetJustifyH("LEFT")

    panel:SetScript("OnMouseWheel", function(_, delta)
        scroll = scroll - delta * 3
        Render()
    end)
    -- Closes the list once the mouse has been off both it and the button for
    -- a moment, unless it was pinned open with a click.
    panel:SetScript("OnUpdate", function(self, elapsed)
        if pinned or self:IsMouseOver() or button:IsMouseOver() then
            hideTimer = 0
            return
        end
        hideTimer = hideTimer + elapsed
        if hideTimer > HIDE_DELAY then self:Hide() end
    end)
    panel:SetScript("OnHide", function() pinned = false end)

    -- Esc closes it.
    if UISpecialFrames then table.insert(UISpecialFrames, "QuickInvitePanel") end
end

---------------------------------------------------------------------------
-- The launcher: a square tab on a minimap edge, or a round minimap button
---------------------------------------------------------------------------

local function Clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

-- Tab: flush against the outside of one minimap edge, `offset` along it.
local function PlaceTab(f)
    local edge = db.edge
    local along = (edge == "TOP" or edge == "BOTTOM") and Minimap:GetWidth() or Minimap:GetHeight()
    local off = Clamp(db.offset or 0, 0, math.max(0, along - TAB_SIZE))
    f:ClearAllPoints()
    if edge == "RIGHT" then
        f:SetPoint("BOTTOMLEFT", Minimap, "BOTTOMRIGHT", 0, off)
    elseif edge == "TOP" then
        f:SetPoint("BOTTOMLEFT", Minimap, "TOPLEFT", off, 0)
    elseif edge == "BOTTOM" then
        f:SetPoint("TOPLEFT", Minimap, "BOTTOMLEFT", off, 0)
    else
        f:SetPoint("BOTTOMRIGHT", Minimap, "BOTTOMLEFT", 0, off)
    end
end

-- Round button: on the rim at `angle`. UI addons with a square minimap
-- report it through GetMinimapShape(); then the button follows the sides.
local function PlaceRound(f)
    local rad = math.rad(db.angle or DEFAULTS.angle)
    local x, y = math.cos(rad), math.sin(rad)
    local w = Minimap:GetWidth() / 2 + ROUND_RADIUS
    local h = Minimap:GetHeight() / 2 + ROUND_RADIUS
    if GetMinimapShape and GetMinimapShape() == "SQUARE" then
        x = Clamp(x * math.sqrt(2) * w, -w, w)
        y = Clamp(y * math.sqrt(2) * h, -h, h)
    else
        x, y = x * w, y * h
    end
    f:ClearAllPoints()
    f:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local function PlaceButton()
    for _, f in pairs(launchers) do f:Hide() end
    if db.style ~= "button" then db.style = "tab" end
    button = launchers[db.style]
    if db.style == "button" then PlaceRound(button) else PlaceTab(button) end
    button:SetShown(not db.hidden)
end

-- The cursor in the minimap's own coordinates.
local function CursorOnMinimap()
    local x, y = GetCursorPosition()
    local s = Minimap:GetEffectiveScale()
    return x / s, y / s
end

-- While dragging the tab: snap to the nearest minimap edge and slide along it.
local function DragTab(self)
    local cx, cy = CursorOnMinimap()
    local l, b = Minimap:GetLeft(), Minimap:GetBottom()
    if not (l and b) then return end
    local w, h = Minimap:GetWidth(), Minimap:GetHeight()
    local dist = {
        LEFT = math.abs(cx - l), RIGHT = math.abs(cx - (l + w)),
        BOTTOM = math.abs(cy - b), TOP = math.abs(cy - (b + h)),
    }
    local edge, best = "LEFT", math.huge
    for _, e in ipairs({ "LEFT", "RIGHT", "BOTTOM", "TOP" }) do
        if dist[e] < best then edge, best = e, dist[e] end
    end
    db.edge = edge
    if edge == "LEFT" or edge == "RIGHT" then
        db.offset = Clamp(cy - b - TAB_SIZE / 2, 0, h - TAB_SIZE)
    else
        db.offset = Clamp(cx - l - TAB_SIZE / 2, 0, w - TAB_SIZE)
    end
    PlaceTab(self)
end

-- While dragging the round button: follow the cursor around the rim.
local function DragRound(self)
    local cx, cy = CursorOnMinimap()
    local mx, my = Minimap:GetCenter()
    if not mx then return end
    db.angle = math.deg(math.atan2(cy - my, cx - mx)) % 360
    PlaceRound(self)
end

local function SetIcon(tex)
    if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(ICON_ATLAS) then
        tex:SetAtlas(ICON_ATLAS)
    else
        tex:SetTexture(ICON_FILE)
    end
end

-- Hover, click and drag behave the same for both looks.
local function Wire(f, drag, onEnter, onLeave)
    f:SetFrameStrata("MEDIUM")
    f:SetFrameLevel((Minimap:GetFrameLevel() or 1) + 8)
    f:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnEnter", function(self)
        if self.dragging then return end
        if onEnter then onEnter(self) end
        OpenPanel()
    end)
    f:SetScript("OnLeave", function(self)
        if onLeave then onLeave(self) end
    end)
    f:SetScript("OnClick", function(_, mouse)
        if mouse == "RightButton" then
            panel:Hide()
            Call(ToggleFriendsFrame)
        else
            TogglePinned()
        end
    end)
    f:SetScript("OnDragStart", function(self)
        self.dragging = true
        panel:Hide()
        self:SetScript("OnUpdate", drag)
    end)
    f:SetScript("OnDragStop", function(self)
        self:SetScript("OnUpdate", nil)
        self.dragging = false
    end)
end

local function CreateTab()
    local f = CreateFrame("Button", "QuickInviteTab", Minimap, "BackdropTemplate")
    f:SetSize(TAB_SIZE, TAB_SIZE)
    Backdrop(f)

    local icon = f:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("TOPLEFT", 2, -2)
    icon:SetPoint("BOTTOMRIGHT", -2, 2)
    SetIcon(icon)

    f.count = f:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    f.count:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 3, -3)

    Wire(f, DragTab,
        function(self) self:SetBackdropBorderColor(unpack(COLOR.hover)) end,
        function(self) self:SetBackdropBorderColor(unpack(COLOR.border)) end)
    return f
end

-- Built like every other addon's minimap button (gold tracking ring), so it
-- sits with them and button-collector addons can pick it up.
local function CreateRound()
    local f = CreateFrame("Button", "QuickInviteButton", Minimap)
    f:SetSize(ROUND_SIZE, ROUND_SIZE)
    f:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    local bg = f:CreateTexture(nil, "BACKGROUND")
    bg:SetSize(20, 20)
    bg:SetPoint("TOPLEFT", 7, -5)
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")

    local icon = f:CreateTexture(nil, "ARTWORK")
    icon:SetSize(17, 17)
    icon:SetPoint("TOPLEFT", 7, -6)
    SetIcon(icon)

    local ring = f:CreateTexture(nil, "OVERLAY")
    ring:SetSize(53, 53)
    ring:SetPoint("TOPLEFT")
    ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

    f.count = f:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    f.count:SetDrawLayer("OVERLAY", 7)
    f.count:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -3, 3)

    Wire(f, DragRound)
    return f
end

---------------------------------------------------------------------------
-- Slash command, addon compartment, events
---------------------------------------------------------------------------

function QuickInvite_OnAddonCompartmentClick()
    if button then TogglePinned() end
end

SLASH_QUICKINVITE1 = "/qi"
SLASH_QUICKINVITE2 = "/quickinvite"
SlashCmdList.QUICKINVITE = function(msg)
    if not button then return end
    local cmd, arg = (msg or ""):lower():match("^%s*(%S*)%s*(%S*)")
    if cmd == "" then
        TogglePinned()
    elseif cmd == "style" or cmd == "tab" or cmd == "button" then
        local want = cmd == "style" and arg or cmd
        if want ~= "tab" and want ~= "button" then
            want = db.style == "tab" and "button" or "tab" -- plain /qi style switches
        end
        db.style = want
        panel:Hide()
        PlaceButton()
        UpdateCount()
        Print(want == "tab" and "Using the square tab on the minimap's edge."
            or "Using a round minimap button. /qi style tab switches back.")
    elseif cmd == "reset" then
        db.edge, db.offset, db.angle, db.hidden = DEFAULTS.edge, DEFAULTS.offset, DEFAULTS.angle, false
        PlaceButton()
        Print("Button moved back to the bottom-left of the minimap.")
    elseif cmd == "hide" then
        db.hidden = true
        panel:Hide()
        PlaceButton()
        Print("Button hidden. /qi show brings it back; /qi still opens the list.")
    elseif cmd == "show" then
        db.hidden = false
        PlaceButton()
    else
        Print("/qi  open the list   /qi style tab | button   /qi reset   /qi hide | show")
    end
end

local REFRESH_EVENTS = {
    "GUILD_ROSTER_UPDATE", "PLAYER_GUILD_UPDATE", "FRIENDLIST_UPDATE",
    "BN_FRIEND_INFO_CHANGED", "BN_FRIEND_ACCOUNT_ONLINE", "BN_FRIEND_ACCOUNT_OFFLINE",
    "GROUP_ROSTER_UPDATE",
}

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(self, event)
    if event ~= "PLAYER_LOGIN" then
        QueueRefresh()
        return
    end
    QuickInviteDB = QuickInviteDB or {}
    db = QuickInviteDB
    for k, v in pairs(DEFAULTS) do
        if db[k] == nil then db[k] = v end
    end
    db.x, db.y = nil, nil -- v1.0.0 saved a free position; the tab now snaps to an edge
    CreatePanel()
    launchers.tab = CreateTab()
    launchers.button = CreateRound()
    PlaceButton()
    -- Some of these don't exist on every client; registering an unknown
    -- event errors, so try each one.
    for _, e in ipairs(REFRESH_EVENTS) do pcall(self.RegisterEvent, self, e) end
    RequestData()
    UpdateCount()
    if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(REFRESH_EVERY, RequestData) end
end)

-- For tests.
ns.BuildEntries = BuildEntries
ns.rows = rows
ns.GetPanel = function() return panel end
ns.GetButton = function() return button end
ns.launchers = launchers
