local ADDON = ...
local started = false

local function Init()
if started then return end
local LDB = LibStub and LibStub:GetLibrary("LibDataBroker-1.1", true)
if not LDB then return false end
started = true

BrokerProfessionsDB = BrokerProfessionsDB or {}
local db = BrokerProfessionsDB
-- bar text modes: 1 icon + skill, 2 icon + name + skill, 3 name + skill, 4 book icon only
if not db.mode then
  if db.showIcons == false then db.mode = 3
  elseif db.showNames then db.mode = 2
  else db.mode = 1 end
end
local MODE_COUNT = 4

local professions = {}
local retries = 0
local RefreshPopup
local ICON_FMT = "|T%s:14:14:0:0:64:64:4:60:4:60|t"

-- green at max, yellow mid, red low (same idea as Broker_Everything)
local function SkillColor(rank, max)
  if not max or max == 0 then return "888888" end
  local p = rank / max
  if p >= 1 then return "999999" end
  return format("ff%02x00", math.floor(255 * p))
end

local function Fmt(v)
  local c = SkillColor(v.rank, v.max)
  local mod = (v.modifier and v.modifier > 0) and format("|cff00ff00+%d|r", v.modifier) or ""
  return format("|cff%s%d|r%s|cff%s/%d|r", c, v.rank, mod, c, v.max)
end

-- spell that opens the profession window
local function GetSpellForOffset(offset)
  if not offset then return end
  if C_SpellBook and C_SpellBook.GetSpellBookItemInfo and Enum and Enum.SpellBookSpellBank then
    local info = C_SpellBook.GetSpellBookItemInfo(1 + offset, Enum.SpellBookSpellBank.Player)
    if info then return info.spellID, info.name, info.iconID end
    return nil, nil, nil, true -- spellbook not ready yet
  elseif GetSpellBookItemInfo and BOOKTYPE_PROFESSION then
    local _, spellId = GetSpellBookItemInfo(1 + offset, BOOKTYPE_PROFESSION)
    return spellId
  end
end

local function ScanModern()
  local retry = false
  for _, index in pairs({ GetProfessions() }) do
    local name, icon, rank, max, _, offset, skillLine, modifier, _, _, fullName = GetProfessionInfo(index)
    if name then
      local spellId, spellName, spellIcon, notReady = GetSpellForOffset(offset)
      if notReady then retry = true end
      professions[#professions + 1] = {
        name = name, -- profession name (the spellbook spell can have a different name, e.g. Gardening)
        fullName = fullName or name,
        icon = spellIcon or icon,
        rank = rank or 0,
        max = max or 0,
        modifier = modifier or 0,
        skillLine = skillLine,
        spellId = spellId,
      }
    end
  end
  return retry
end

-- Classic-style fallback (skill list)
local function ScanClassic()
  local headers = {
    [TRADE_SKILLS or "Professions"] = true,
    [SECONDARY_SKILLS or "Secondary Skills"] = true,
  }
  local collapsed = {}
  for i = GetNumSkillLines(), 1, -1 do
    local n, isHeader, isExpanded = GetSkillLineInfo(i)
    if isHeader and not isExpanded then ExpandSkillHeader(i); collapsed[n] = true end
  end
  local inProf = false
  for i = 1, GetNumSkillLines() do
    local n, isHeader, _, rank, _, modifier, max = GetSkillLineInfo(i)
    if isHeader then inProf = headers[n] or false
    elseif inProf and n then
      professions[#professions + 1] = { name = n, fullName = n, rank = rank or 0, max = max or 0, modifier = modifier or 0 }
    end
  end
  for i = GetNumSkillLines(), 1, -1 do
    local n, isHeader = GetSkillLineInfo(i)
    if isHeader and collapsed[n] then CollapseSkillHeader(i) end
  end
end

local obj = LDB:NewDataObject("Professions", {
  type = "data source",
  label = "Professions",
  text = "Professions",
  icon = "Interface\\Icons\\INV_Misc_Book_09",
})

local function Update()
  wipe(professions)
  windowLines = nil -- rebuilt on demand, so windows the client reports later are clickable
  local retry = false
  if GetProfessions and GetProfessionInfo then
    retry = ScanModern()
  elseif GetNumSkillLines then
    ScanClassic()
  end
  if retry and retries < 5 and C_Timer then
    retries = retries + 1
    C_Timer.After(3, Update)
  end

  if db.mode == 4 then
    -- hide everything: only the plugin's own book icon stays on the bar
    obj.text = ""
    if RefreshPopup then RefreshPopup() end
    return
  end
  if #professions == 0 then obj.text = "No professions"; if RefreshPopup then RefreshPopup() end; return end
  local parts = {}
  for _, v in ipairs(professions) do
    local mode = db.mode
    local s = ""
    if mode ~= 3 and v.icon then s = format(ICON_FMT, v.icon) .. " " end
    if mode >= 2 or not v.icon then s = s .. v.name .. " " end
    parts[#parts + 1] = s .. Fmt(v)
  end
  obj.text = table.concat(parts, "  ")
  if RefreshPopup then RefreshPopup() end
end

-- skill lines that have a crafting window (built lazily from the trade skill API)
local windowLines
-- professions that must never be clickable: skill line IDs (Herbalism 182, Mining 186, Fishing 356, Skinning 393) and English names as fallback
local NEVER_CLICKABLE_IDS = {}
local NEVER_CLICKABLE_NAMES = {}
-- always clickable regardless of what the trade skill API reports: Herbalism (182), Mining (186), Fishing (356), Skinning (393), Cooking (185), First Aid (129), Poisons (40)
local ALWAYS_CLICKABLE_IDS = { [182] = true, [186] = true, [356] = true, [393] = true, [185] = true, [129] = true, [40] = true }
local ALWAYS_CLICKABLE_NAMES = { ["Herbalism"] = true, ["Mining"] = true, ["Fishing"] = true, ["Skinning"] = true, ["Cooking"] = true, ["First Aid"] = true, ["Poisons"] = true }
local function HasWindow(v)
  if (v.skillLine and NEVER_CLICKABLE_IDS[v.skillLine]) or NEVER_CLICKABLE_NAMES[v.name or ""] then return false end
  if (v.skillLine and ALWAYS_CLICKABLE_IDS[v.skillLine]) or ALWAYS_CLICKABLE_NAMES[v.name or ""] then return true end
  if not v.skillLine then return v.spellId ~= nil end
  if windowLines == nil then
    windowLines = {}
    if C_TradeSkillUI and C_TradeSkillUI.GetAllProfessionTradeSkillLines and C_TradeSkillUI.GetProfessionInfoBySkillLineID then
      pcall(function()
        for _, id in ipairs(C_TradeSkillUI.GetAllProfessionTradeSkillLines()) do
          local info = C_TradeSkillUI.GetProfessionInfoBySkillLineID(id)
          if info then
            windowLines[id] = true
            if info.parentProfessionID then windowLines[info.parentProfessionID] = true end
          end
        end
      end)
    end
  end
  if next(windowLines) == nil then return true end -- API gave nothing: don't block anything
  return windowLines[v.skillLine] == true
end

local function CycleDisplay()
  db.mode = (db.mode % MODE_COUNT) + 1
  Update()
end

local function Open(v)
  -- clicking the profession that is already open closes its window
  local closed = false
  pcall(function()
    if ProfessionsFrame and ProfessionsFrame:IsShown() and ProfessionsFrame.GetProfessionInfo then
      local info = ProfessionsFrame:GetProfessionInfo()
      if info and v.skillLine and info.parentProfessionID == v.skillLine then
        HideUIPanel(ProfessionsFrame)
        closed = true
      end
    end
  end)
  if closed then return end

  if v.spellId then
    securecall("CastSpellByID", v.spellId)
  elseif v.name then
    securecall("CastSpellByName", v.name)
  end
end

----------------------------------------------------------------
-- hover menu: all professions listed, only ones with a window are clickable
----------------------------------------------------------------
local menu, menuAnchor
local watcher = CreateFrame("Frame")
watcher:Hide()

local function IsOver(frame)
  if not frame then return false end
  if frame.IsMouseOver then return frame:IsMouseOver() end
  return MouseIsOver and MouseIsOver(frame)
end

local function MenuIsOpen()
  return type(menu) == "table" and menu.IsShown and menu:IsShown()
end

local function CloseMenu()
  pcall(function()
    if type(menu) == "table" and menu.Close then menu:Close()
    elseif Menu and Menu.GetManager then Menu.GetManager():CloseMenus() end
  end)
  menu = nil
  watcher:Hide()
end

-- close the menu shortly after the mouse leaves both the bar entry and the menu
watcher:SetScript("OnUpdate", function(self, elapsed)
  self.t = (self.t or 0) + elapsed
  if self.t < 0.1 then return end
  self.t = 0
  if not MenuIsOpen() then self:Hide(); return end
  if IsOver(menu) or IsOver(menuAnchor) then
    self.grace = 0
  else
    self.grace = (self.grace or 0) + 0.1
    if self.grace >= 0.4 then CloseMenu() end
  end
end)

local function BuildMenu(_, root)
  root:CreateTitle(TRADE_SKILLS or "Professions")
  if #professions == 0 then
    local b = root:CreateButton("No professions learned...", function() end)
    if b and b.SetEnabled then b:SetEnabled(false) end
  end
  for _, v in ipairs(professions) do
    local openable = v.rank > 0 and HasWindow(v)
    local icon = v.icon and (format(ICON_FMT, v.icon) .. " ") or ""
    local nameStr = openable and v.name or ("|cff888888" .. v.name .. "|r")
    local b = root:CreateButton(icon .. nameStr .. "    " .. Fmt(v), function() Open(v) end)
    if not openable and b and b.SetEnabled then b:SetEnabled(false) end
  end
  if root.CreateDivider then root:CreateDivider() end
  root:CreateButton("Bar text: click to cycle style", function() CycleDisplay() end)
end

local function ShowMenu(anchor)
  if MenuIsOpen() then return end
  if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
  menuAnchor = anchor
  menu = MenuUtil.CreateContextMenu(anchor, BuildMenu)
  if menu and menu.ClearAllPoints and menu.SetPoint then
    menu:ClearAllPoints()
    menu:SetPoint("TOP", anchor, "BOTTOM", 0, -2)
  end
  watcher.grace, watcher.t = 0, 0
  watcher:Show()
end

function obj.OnEnter(frame) ShowMenu(frame) end
function obj.OnLeave() end -- the watcher closes the menu when the mouse is away

-- Left click opens the professions book; if this client has no such function,
-- it opens the first profession that has a window.
local function OpenProfessionsPane()
  if ToggleProfessionsBook then
    ToggleProfessionsBook()
    return
  end
  for _, v in ipairs(professions) do
    if v.rank > 0 and HasWindow(v) then
      Open(v)
      return
    end
  end
end

function obj.OnClick(frame, button)
  if button == "RightButton" then CycleDisplay()
  else OpenProfessionsPane() end
end

local f = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "SKILL_LINES_CHANGED", "CHAT_MSG_SKILL", "SPELLS_CHANGED", "NEW_RECIPE_LEARNED" }) do
  pcall(f.RegisterEvent, f, e) -- ignore events this client doesn't have
end
f:SetScript("OnEvent", function() retries = 0; Update() end)
Update()

-- /bpdump : shows what this client's profession APIs return
SLASH_BROKERPROFS1 = "/bpdump"
SlashCmdList["BROKERPROFS"] = function()
  print("|cffffff00BrokerProfessions|r GetProfessions:", tostring(GetProfessions), "GetProfessionInfo:", tostring(GetProfessionInfo),
        "GetNumSkillLines:", tostring(GetNumSkillLines), "C_TradeSkillUI:", tostring(C_TradeSkillUI))
  if GetProfessions then
    for i, idx in pairs({ GetProfessions() }) do
      print(i, idx, idx and GetProfessionInfo(idx))
    end
  end
  print("Found", #professions, "professions")
end

return true
end

-- Libraries come from other addons, so wait until everything has loaded
local starter = CreateFrame("Frame")
starter:RegisterEvent("PLAYER_LOGIN")
starter:SetScript("OnEvent", function()
  if not Init() then
    print("|cffffff00Broker Professions:|r LibDataBroker-1.1 not found. Install a Broker display or put the library in this addon's Libs folder.")
  end
end)
