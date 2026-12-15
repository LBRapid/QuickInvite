-- Runs QuickInvite against a small fake WoW API, outside the game.
-- Usage (from the repo root):  luajit tests/run_tests.lua
-- Needs Lua 5.1 or LuaJIT, the Lua version WoW uses.

local addonPath = arg[1] or "QuickInvite.lua"

---------------------------------------------------------------------------
-- Fake frames
---------------------------------------------------------------------------

local Methods = {}
local function newObj(kind)
  local o = { _kind = kind, _scripts = {}, _points = {}, _alpha = 1, _shown = true, _mouse = false, _events = {} }
  return setmetatable(o, { __index = function(_, k)
    local m = Methods[k]
    if m then return m end
    -- Any other widget method is a harmless no-op; plain fields stay nil.
    if type(k) == "string" and k:match("^%u") then return function() end end
  end })
end

function Methods.SetScript(self, n, f) self._scripts[n] = f end
function Methods.GetScript(self, n) return self._scripts[n] end
function Methods.Show(self) self._shown = true end
function Methods.Hide(self) local was = self._shown; self._shown = false; if was and self._scripts.OnHide then self._scripts.OnHide(self) end end
function Methods.SetShown(self, s) if s then self:Show() else self:Hide() end end
function Methods.IsShown(self) return self._shown end
function Methods.SetAlpha(self, a) self._alpha = a end
function Methods.GetAlpha(self) return self._alpha end
function Methods.IsMouseOver(self) return self._mouse end
function Methods.SetPoint(self, ...) self._points[#self._points + 1] = { ... } end
function Methods.ClearAllPoints(self) self._points = {} end
function Methods.SetText(self, t) self._text = t end
function Methods.GetText(self) return self._text end
function Methods.SetHeight(self, h) self._h = h end
function Methods.GetHeight(self) return self._h or 140 end
function Methods.GetWidth(self) return self._w or 140 end
function Methods.SetSize(self, w, h) self._w, self._h = w, h end
function Methods.GetEffectiveScale() return 1 end
function Methods.GetFrameLevel() return 1 end
function Methods.GetCenter(self) return self._cx, self._cy end
function Methods.GetLeft(self) return self._cx and self._cx - self:GetWidth() / 2 end
function Methods.GetBottom(self) return self._cy and self._cy - self:GetHeight() / 2 end
function Methods.RegisterEvent(self, e) self._events[e] = true end
function Methods.CreateTexture() return newObj("Texture") end
function Methods.CreateFontString() return newObj("FontString") end
function Methods.SetAtlas(self, a) self._atlas = a end
function Methods.SetTexture(self, t) self._texture = t end

local frames = {}
function CreateFrame(kind, name, parent)
  local f = newObj(kind)
  f._name, f._parent = name, parent
  if name then _G[name] = f end
  frames[#frames + 1] = f
  return f
end

UIParent = newObj("Frame"); UIParent._w, UIParent._h = 1920, 1080
Minimap = newObj("Frame"); Minimap._w, Minimap._h = 140, 140; Minimap._cx, Minimap._cy = 1800, 960
GameTooltip = newObj("GameTooltip")
GameTooltip.lines = {}
function GameTooltip:AddLine(t) self.lines[#self.lines + 1] = t end
function GameTooltip:SetOwner() self.lines = {} end
UISpecialFrames = {}
local cursor = { 0, 0 }
function GetCursorPosition() return cursor[1], cursor[2] end
SlashCmdList = {}

---------------------------------------------------------------------------
-- Fake game data
---------------------------------------------------------------------------

local function guildMember(name, level, class, zone, online, opts)
  opts = opts or {}
  return { name .. "-Realm", "Member", 3, level, class, zone, opts.note or "", "", online, opts.status or 0,
           class:upper(), 0, 0, opts.mobile or false, false, 0, "Player-" .. name }
end

local state = {}
local function reset()
  state.inGuild = true
  state.guild = {
    guildMember("Me", 60, "Rogue", "Orgrimmar", true),
    guildMember("Dana", 58, "Warrior", "Stranglethorn Vale", true, { status = 1 }),
    guildMember("alice", 60, "Mage", "Molten Core", true, { note = "raid lead" }),
    guildMember("Bob", 60, "Priest", "", false),
    guildMember("Carl", 60, "Hunter", "", true, { mobile = true }),
  }
  state.friends = {
    { connected = true, name = "Eve", level = 40, className = "Druid", area = "Ashenvale", guid = "Player-Eve" },
    { connected = true, name = "Alice", level = 60, className = "Mage", area = "Molten Core", guid = "Player-alice" },
    { connected = false, name = "Gus", level = 12, className = "Shaman", guid = "Player-Gus" },
  }
  local function wow(char, guid, project, online)
    return { isOnline = online ~= false, clientProgram = "WoW", wowProjectID = project or 99, characterName = char,
             realmName = "Other Realm", realmDisplayName = "Other Realm", characterLevel = 55, className = "Paladin",
             areaName = "Tanaris", playerGuid = guid, gameAccountID = #char, isInCurrentRegion = true, factionName = "Horde" }
  end
  state.bnet = {
    { accountName = "Frankie", games = { wow("Frank", "Player-Frank") } },
    { accountName = "Retailer", games = { wow("Zed", "Player-Zed", 1) } },          -- other WoW version
    { accountName = "Offline", games = { wow("Off", "Player-Off", 99, false) } },
    { accountName = "DanaBN", games = { wow("Dana", "Player-Dana") } },             -- already listed as guildie
    { accountName = "Phone", games = { { isOnline = true, clientProgram = "BSAp" } } },
  }
  state.group = {}
  state.invited, state.bnInvited, state.told, state.bnTold, state.rosterRequests = {}, {}, {}, {}, 0
end
reset()

WOW_PROJECT_ID = 99
BNET_CLIENT_WOW = "WoW"
RAID_CLASS_COLORS = setmetatable({}, { __index = function() return { r = 1, g = 1, b = 1, colorStr = "ffffffff" } end })

function UnitName() return "Me" end
function UnitGUID() return "Player-Me" end
function Ambiguate(n, ctx) if ctx == "none" or ctx == "guild" then return (n:gsub("%-Realm$", "")) end return (n:gsub("%-.*$", "")) end
function IsInGuild() return state.inGuild end
function GetNumGuildMembers() return #state.guild end
function GetGuildRosterInfo(i) return unpack(state.guild[i], 1, 17) end
function IsInGroup() return next(state.group) ~= nil end
function UnitInParty(n) return state.group[n] or false end
function UnitInRaid() return nil end
function GetPlayerInfoByGUID(guid) return "Class", (guid:match("Player%-(.*)") or ""):upper() end
C_GuildInfo = { GuildRoster = function() state.rosterRequests = state.rosterRequests + 1 end }
C_FriendList = {
  GetNumFriends = function() return #state.friends end,
  GetFriendInfoByIndex = function(i) return state.friends[i] end,
  ShowFriends = function() end,
}
function BNGetNumFriends() return #state.bnet, #state.bnet end
C_BattleNet = {
  GetFriendAccountInfo = function(i) local a = state.bnet[i]; return { accountName = a.accountName, gameAccountInfo = a.games[1] } end,
  GetFriendNumGameAccounts = function(i) return #state.bnet[i].games end,
  GetFriendGameAccountInfo = function(i, j) return state.bnet[i].games[j] end,
}
C_PartyInfo = { InviteUnit = function(n) state.invited[#state.invited + 1] = n end }
function BNInviteFriend(id) state.bnInvited[#state.bnInvited + 1] = id end
function ChatFrame_SendTell(n) state.told[#state.told + 1] = n end
function ChatFrame_SendBNetTell(n) state.bnTold[#state.bnTold + 1] = n end
function IsShiftKeyDown() return false end

---------------------------------------------------------------------------
-- Load the addon
---------------------------------------------------------------------------

local ns = {}
assert(loadfile(addonPath))("QuickInvite", ns)

local function fire(event)
  for _, f in ipairs(frames) do
    if (event == "PLAYER_LOGIN" or f._events[event]) and f._scripts.OnEvent then f._scripts.OnEvent(f, event) end
  end
end
fire("PLAYER_LOGIN")

local button, panel = ns.GetButton(), ns.GetPanel()

---------------------------------------------------------------------------
-- Tests
---------------------------------------------------------------------------

local passed, failed = 0, 0
local function test(name, fn)
  reset()
  panel:Hide()
  local ok, err = pcall(fn)
  if ok then passed = passed + 1 else failed = failed + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
end
local function eq(a, b, msg) if a ~= b then error((msg or "") .. " expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end
local function strip(s) return (s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") end

local function shownRows()
  local out = {}
  for _, r in ipairs(ns.rows) do if r._shown then out[#out + 1] = strip(r.name:GetText()) end end
  return out
end

local function hover() button = ns.GetButton(); button._scripts.OnEnter(button) end
local function rowFor(display)
  for _, r in ipairs(ns.rows) do
    if r._shown and r.entry and r.entry.display == display then return r end
  end
  error("no row for " .. display)
end

test("defaults to a small tab on the minimap's left edge, at the bottom", function()
  eq(button, ns.launchers.tab)
  assert(button:IsShown(), "tab shown")
  assert(not ns.launchers.button:IsShown(), "round button hidden")
  local p = button._points[1]
  eq(p[1], "BOTTOMRIGHT"); eq(p[2], Minimap); eq(p[3], "BOTTOMLEFT"); eq(p[4], 0); eq(p[5], 0)
  eq(button._w, 18, "tab size")
end)

test("guild first, then friends, deduped, sorted, self/offline/mobile skipped", function()
  hover()
  assert(panel:IsShown(), "panel should open on hover")
  local got = table.concat(shownRows(), " | ")
  eq(got, "GUILD  2 | alice | Dana <AFK> | FRIENDS  2 | Eve | Frank Frankie")
end)

test("button shows the online count", function()
  hover()
  fire("GUILD_ROSTER_UPDATE")
  eq(button.count:GetText(), 4)
end)

test("no guild: only the friends section", function()
  state.inGuild = false
  hover()
  eq(shownRows()[1], "FRIENDS  4") -- guildies on your friends list now show here
end)

test("empty friends shows a placeholder", function()
  state.friends, state.bnet = {}, {}
  hover()
  local r = shownRows()
  eq(r[#r], "No friends online")
end)

test("left-click invites a guildie by name", function()
  hover()
  local r = rowFor("alice")
  r._scripts.OnClick(r, "LeftButton")
  eq(state.invited[1], "alice-Realm")
end)

test("left-click invites a Battle.net friend through Battle.net", function()
  hover()
  local r = rowFor("Frank")
  r._scripts.OnClick(r, "LeftButton")
  eq(state.bnInvited[1], 5)
  eq(#state.invited, 0)
end)

test("right-click whispers", function()
  hover()
  local r = rowFor("Eve")
  r._scripts.OnClick(r, "RightButton")
  eq(state.told[1], "Eve")
  r = rowFor("Frank")
  r._scripts.OnClick(r, "RightButton")
  eq(state.bnTold[1], "Frankie")
end)

test("someone already in the group is dimmed and not re-invited", function()
  state.group = { alice = true }
  hover()
  local r = rowFor("alice")
  eq(r._alpha, 0.4)
  r._scripts.OnClick(r, "LeftButton")
  eq(#state.invited, 0)
end)

test("long lists scroll with the mouse wheel", function()
  for i = 1, 40 do state.guild[#state.guild + 1] = guildMember(string.format("G%02d", i), 60, "Mage", "", true) end
  hover()
  eq(#shownRows(), 24)
  assert(panel.footer:GetText():find("more below"), "footer should say there's more")
  panel._scripts.OnMouseWheel(panel, -1)
  eq(shownRows()[1], "G01") -- 3 rows per wheel step: header, alice, Dana scroll away
end)

test("list hides after the mouse leaves, unless pinned", function()
  hover()
  panel._scripts.OnUpdate(panel, 1)
  assert(not panel:IsShown(), "should hide when the mouse is away")
  button._scripts.OnClick(button, "LeftButton")
  assert(panel:IsShown(), "click pins it open")
  panel._scripts.OnUpdate(panel, 1)
  assert(panel:IsShown(), "pinned stays open")
  button._scripts.OnClick(button, "LeftButton")
  assert(not panel:IsShown(), "second click closes")
end)

-- Minimap is 140x140 centered at (1800, 960): left 1730, bottom 890.
local function drag(x, y)
  button._scripts.OnDragStart(button)
  cursor[1], cursor[2] = x, y
  button._scripts.OnUpdate(button, 0.01)
  button._scripts.OnDragStop(button)
end

test("dragging the tab slides it along the nearest edge", function()
  SlashCmdList.QUICKINVITE("reset")
  drag(1725, 960)                     -- just left of the left edge, halfway up
  eq(QuickInviteDB.edge, "LEFT"); eq(QuickInviteDB.offset, 61)
  drag(1800, 1035)                    -- above the top edge, centered
  eq(QuickInviteDB.edge, "TOP"); eq(QuickInviteDB.offset, 61)
  local p = button._points[1]
  eq(p[1], "BOTTOMLEFT"); eq(p[3], "TOPLEFT"); eq(p[4], 61)
  drag(1700, 850)                     -- past the bottom-left corner: clamps to the end
  eq(QuickInviteDB.offset, 0)
  SlashCmdList.QUICKINVITE("reset")
  eq(QuickInviteDB.edge, "LEFT"); eq(QuickInviteDB.offset, 0)
end)

test("/qi style button switches to a round minimap button on the rim", function()
  SlashCmdList.QUICKINVITE("style button")
  button = ns.GetButton()
  eq(button, ns.launchers.button)
  assert(not ns.launchers.tab:IsShown(), "tab hidden")
  local p = button._points[1]
  eq(p[1], "CENTER")
  -- 225 degrees, radius 70 + 5: bottom-left of the rim
  assert(math.abs(p[4] + 53.03) < 0.01 and math.abs(p[5] + 53.03) < 0.01, p[4] .. "," .. p[5])
  drag(1800, 1100)                    -- straight above the center
  eq(QuickInviteDB.angle, 90)
  hover()
  assert(panel:IsShown(), "round button opens the list too")
  SlashCmdList.QUICKINVITE("style")   -- plain /qi style switches back
  button = ns.GetButton()
  eq(button, ns.launchers.tab)
  eq(QuickInviteDB.style, "tab")
end)

test("a square minimap puts the round button on its sides", function()
  SlashCmdList.QUICKINVITE("style button")
  button = ns.GetButton()
  GetMinimapShape = function() return "SQUARE" end
  SlashCmdList.QUICKINVITE("reset")
  local p = button._points[1]
  eq(p[4], -75); eq(p[5], -75)        -- the bottom-left corner
  GetMinimapShape = nil
  SlashCmdList.QUICKINVITE("style tab")
  button = ns.GetButton()
end)

test("tooltip offers invite and whisper", function()
  hover()
  local r = rowFor("alice")
  r._scripts.OnEnter(r)
  local text = table.concat(GameTooltip.lines, "\n")
  assert(text:find("Click to invite"), text)
  assert(text:find("raid lead"), "shows the guild note")
end)

print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
