-- Loads the generated addon in TOC order with a stubbed WoW API.
local dir, T0 = arg[1], tonumber(arg[2])
local now, region, realm, faction = T0 + 3600 + 1500, 3, "Some Realm", "Horde"
local printed, scripts = {}, {}
local realPrint = print
function print(s) printed[#printed + 1] = s end
function time() return now end
date = os.date
function GetCurrentRegion() return region end
function GetRealmName() return realm end
function UnitFactionGroup() return faction end
local function mk()
  local f = {}
  return setmetatable(f, { __index = function(_, k)
    if k == "CreateTexture" or k == "CreateFontString" or k == "CreateLine" then return mk end
    if k == "SetScript" then return function(_, ev, fn) if ev == "OnEvent" then scripts[#scripts + 1] = fn end end end
    if k == "IsShown" then return function() return false end end
    if type(k) == "string" and k:match("^%u") then return function() end end
  end })
end
function CreateFrame() return mk() end
UIParent, SlashCmdList, UISpecialFrames, tinsert = mk(), {}, {}, table.insert
local files = {}
for line in io.lines(dir .. "/WowAhCompanionEU.toc") do
  local f = line:match("^([%w_]+%.lua)")
  if f then files[#files + 1] = f end
end
assert(#files == 6)
for _, f in ipairs(files) do assert(loadfile(dir .. "/" .. f))("WowAhCompanionEU", {}) end
for _, fn in ipairs(scripts) do fn(nil, "PLAYER_LOGIN") end

local WC = WowAhCharts
assert(WC.activeHouse == 113)
assert(table.concat(printed):find("EU PvP Horde (House 113) prices from 25m ago", 1, true), table.concat(printed))
local d = WC.GetItemData(13463)
assert(d.name == "Dreamfoil" and d.minPrice == 1130)
assert(WC.GetItemData(777).name == 'Say "Hi"   \\')

-- Tooltip shows the age, and says STALE once updates stop
local rows = WC.TooltipRows(13463)
assert(rows[#rows].left == "Price Data" and rows[#rows].right == "25m ago")
now = now + 4 * 3600
rows = WC.TooltipRows(13463)
assert(rows[#rows].right == "STALE - 4h 25m ago")
assert(WC.LoginMessages()[1]:find("STALE", 1, true))

-- Older in-game scans and pasted charts lose to a newer snapshot; newer ones win
WowAhCompanionDB.ahCache = { [13463] = { itemId = 13463, minPrice = 5, updatedAt = T0, prices = {} } }
WowAhCompanionDB.charts = { [13463] = { itemId = 13463, minPrice = 6, updatedAt = T0, prices = {} } }
assert(WC.GetItemData(13463).minPrice == 1130)
WC.RecordScanPrice(13463, 7)
assert(WC.GetItemData(13463).minPrice == 7)

-- A missing house shows nothing rather than another house's prices
WC._byHouse[114] = nil
WC.SetHouse(114)
assert(WC.GetItemData(777) == nil)
assert(WC.LoginMessages()[1]:find("No price data", 1, true))
region = 1
assert(WC.LoginMessages()[1]:find("not on an EU realm", 1, true))
WC.SetHouse(113)
local p = WC.CreatePanel(mk()); p:Render(13463); p:Render(nil)
realPrint("addon ok")
