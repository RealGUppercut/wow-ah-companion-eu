-- WowAhCompanion: Optional MIT opt-in companion for wow.czai.dev
-- 1. Passively exports read-only character professions, known recipes, and bag counts to WowAhCompanionDB.
-- 2. Renders a clean T2 order checklist (/wowah or /t2) with 1:1 human-click assistance on AH, Vendor, and TradeSkill.
-- Zero timers, zero auto-buy, zero auto-craft, zero network calls, zero obfuscation.

local ADDON_NAME = ...
WowAhCompanionDB = WowAhCompanionDB or {}

local C = {
  prof = "",
  market = "",
  title = "",
  buys = {},
  crafts = {},
  craftDone = {},
  craftManual = {},
  rawOrder = "",
  tab = "chart",
  chartItemId = nil,
  rows = {},
}

local COLORS = {
  bg = { 0.08, 0.08, 0.11 },
  border = { 0.48, 0.38, 0.19 },
  header = { 0.11, 0.10, 0.07 },
  cardBg = { 0.11, 0.11, 0.14 },
  cardBorder = { 0.19, 0.19, 0.23 },
  btnBg = { 0.11, 0.11, 0.15 },
  btnBorder = { 0.20, 0.21, 0.25 },
  activeBg = { 0.23, 0.18, 0.08 },
  activeBorder = { 0.54, 0.44, 0.20 },
  gold = { 1.00, 0.82, 0.18 },
  text = { 0.92, 0.91, 0.86 },
  muted = { 0.62, 0.62, 0.66 },
  green = { 0.56, 0.89, 0.64 },
  red = { 1.00, 0.36, 0.32 },
}

local function setBackdrop(f, bg, border)
  if not f or not f.SetBackdrop then return end
  f:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Buttons\\WHITE8X8",
    edgeSize = 1,
  })
  f:SetBackdropColor(bg[1], bg[2], bg[3], 1)
  f:SetBackdropBorderColor(border[1], border[2], border[3], 1)
end

local function makeText(parent, template, txt, width, justify)
  local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlightSmall")
  if width then fs:SetWidth(width) end
  if justify then fs:SetJustifyH(justify) end
  if fs.SetWordWrap then fs:SetWordWrap(false) end
  fs:SetText(txt or "")
  return fs
end

local function paintButton(b, active)
  b.active = active and true or false
  if active then
    setBackdrop(b, COLORS.activeBg, COLORS.activeBorder)
    b.fs:SetTextColor(COLORS.gold[1], COLORS.gold[2], COLORS.gold[3])
  else
    setBackdrop(b, COLORS.btnBg, COLORS.btnBorder)
    b.fs:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3])
  end
end

local function makeButton(parent, w, h, label, onClick)
  local b = CreateFrame("Button", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  b:SetSize(w, h)
  b.fs = makeText(b, "GameFontHighlightSmall", label)
  b.fs:SetPoint("CENTER", 0, 0)
  local hl = b:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints(b)
  hl:SetColorTexture(1, 1, 1, 0.08)
  b:SetScript("OnClick", onClick)
  paintButton(b, false)
  return b
end

local function makeRule(parent, x, y, w)
  local tex = parent:CreateTexture(nil, "BORDER")
  tex:SetColorTexture(0.24, 0.20, 0.14, 1)
  tex:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
  tex:SetSize(w, 1)
  return tex
end

-- Read-only passive context export
local function scanBagsAndChar()
  local bags = {}
  local numSlots = NUM_BAG_SLOTS or 4
  if C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerItemInfo then
    for bag = 0, numSlots do
      local slots = C_Container.GetContainerNumSlots(bag) or 0
      for slot = 1, slots do
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if info and info.itemID and info.stackCount then
          bags[info.itemID] = (bags[info.itemID] or 0) + info.stackCount
        end
      end
    end
  end

  local profs = {}
  if GetProfessions and GetProfessionInfo then
    local p1, p2, _, _, cook = GetProfessions()
    for _, idx in ipairs({ p1, p2, cook }) do
      if idx then
        local name, _, rank, maxRank = GetProfessionInfo(idx)
        if name then
          profs[#profs + 1] = { name = name, rank = rank or 0, maxRank = maxRank or 0 }
        end
      end
    end
  end

  WowAhCompanionDB.schema = "wowahcompanion.v1"
  WowAhCompanionDB.updatedAt = time and time() or 0
  WowAhCompanionDB.level = UnitLevel and UnitLevel("player") or 0
  WowAhCompanionDB.copper = GetMoney and GetMoney() or 0
  WowAhCompanionDB.professions = profs
  WowAhCompanionDB.bags = bags
end

local function scanKnownRecipes()
  if not C_TradeSkillUI or not C_TradeSkillUI.GetAllRecipeIDs then return end
  local ok, ids = pcall(C_TradeSkillUI.GetAllRecipeIDs)
  if not ok or type(ids) ~= "table" then return end
  local known = WowAhCompanionDB.knownRecipes or {}
  local knownItems = WowAhCompanionDB.knownRecipeItems or {}
  local knownNames = WowAhCompanionDB.knownRecipeNames or {}
  local itemToSpell = WowAhCompanionDB.itemToSpell or {}
  for _, id in ipairs(ids) do
    local okInfo, info = pcall(C_TradeSkillUI.GetRecipeInfo, id)
    if okInfo and info and info.learned then
      known[tostring(id)] = info.name or true
      if type(info.name) == "string" and info.name ~= "" then
        knownNames[string.lower(info.name)] = true
      end
      local outItemId = nil
      if C_TradeSkillUI.GetRecipeSchematic then
        local okSch, sch = pcall(C_TradeSkillUI.GetRecipeSchematic, id, false)
        if okSch and type(sch) == "table" and sch.outputItemID then
          outItemId = sch.outputItemID
        end
      end
      if not outItemId and C_TradeSkillUI.GetRecipeItemLink then
        local okL, link = pcall(C_TradeSkillUI.GetRecipeItemLink, id)
        if okL and type(link) == "string" then
          outItemId = tonumber(string.match(link, "item:(%d+)"))
        end
      end
      if outItemId then
        knownItems[tostring(outItemId)] = info.name or true
        itemToSpell[tostring(outItemId)] = tonumber(id)
      end
    end
  end
  WowAhCompanionDB.knownRecipes = known
  WowAhCompanionDB.knownRecipeItems = knownItems
  WowAhCompanionDB.knownRecipeNames = knownNames
  WowAhCompanionDB.itemToSpell = itemToSpell
end

local function parsePairs(raw)
  local list = {}
  if not raw or raw == "" then return list end
  for token in string.gmatch(raw, "([^,]+)") do
    local idStr, qtyStr = string.match(token, "^%s*(%d+):(%d+)%s*$")
    if idStr and qtyStr then
      local id, qty = tonumber(idStr), tonumber(qtyStr)
      if id and qty and id > 0 and qty > 0 then
        list[#list + 1] = { id = id, qty = qty }
      end
    end
  end
  return list
end

local requestItemLoad

local function parseT2(text)
  if type(text) ~= "string" then return false, "Empty order" end
  local clean = string.gsub(text, "[\r\n]", "")
  clean = string.gsub(clean, "^%s*(.-)%s*$", "%1")
  -- WoW EditBox escapes pasted '|' into '||'; unescape only when header starts with 'T2||'
  -- so unescaped empty fields ('||') are not collapsed.
  if string.find(clean, "^T2||") then
    clean = string.gsub(clean, "||", "|")
  end
  local ver, prof, market, buyRaw, craftRaw = string.match(clean, "^T2|(v%d+)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
  if not ver then
    return false, "Invalid format. Expected T2|v1|..."
  end
  C.prof = prof or ""
  C.market = market or ""
  C.title = (C.prof ~= "" and C.prof or "Order") .. (C.market ~= "" and (" - " .. C.market) or "")
  C.buys = parsePairs(buyRaw)
  C.crafts = parsePairs(craftRaw)
  for _, b in ipairs(C.buys) do
    requestItemLoad(b.id)
  end
  C.craftDone = {}
  C.craftManual = {}
  C.rawOrder = clean
  return true, nil
end

-- Bag-only count (false) so items sitting in bank never block buying/crafting
local function bagCount(itemId)
  if C_Item and C_Item.GetItemCount then return C_Item.GetItemCount(itemId, false) or 0 end
  if GetItemCount then return GetItemCount(itemId, false) or 0 end
  return 0
end

local function totalCount(itemId)
  if C_Item and C_Item.GetItemCount then return C_Item.GetItemCount(itemId, true) or 0 end
  if GetItemCount then return GetItemCount(itemId, true) or 0 end
  return 0
end

local requestedItems = {}
local refreshUI

requestItemLoad = function(itemId)
  if not itemId or requestedItems[itemId] then return end
  requestedItems[itemId] = true
  if C_Item and C_Item.RequestLoadItemDataByID then
    pcall(C_Item.RequestLoadItemDataByID, itemId)
  end
  if Item and Item.CreateFromItemID then
    local ok, it = pcall(Item.CreateFromItemID, Item, itemId)
    if ok and it and it.ContinueOnItemLoad then
      pcall(it.ContinueOnItemLoad, it, function()
        if frame and frame:IsShown() and refreshUI then
          refreshUI()
        end
      end)
    end
  end
end

local function itemName(itemId)
  if C_Item and C_Item.GetItemNameByID then
    local n = C_Item.GetItemNameByID(itemId)
    if n then return n end
  end
  if GetItemInfo then
    local n = GetItemInfo(itemId)
    if n then return n end
  end
  requestItemLoad(itemId)
  return "Item #" .. tostring(itemId)
end

local function itemIcon(itemId)
  if C_Item and C_Item.GetItemIconByID then
    local ic = C_Item.GetItemIconByID(itemId)
    if ic then return ic end
  end
  if GetItemIcon then
    local ic = GetItemIcon(itemId)
    if ic then return ic end
  end
  return "Interface\\Icons\\INV_Misc_QuestionMark"
end

local function spellName(spellId)
  if C_Spell and C_Spell.GetSpellName then
    local n = C_Spell.GetSpellName(spellId)
    if n then return n end
  end
  if GetSpellInfo then
    local n = GetSpellInfo(spellId)
    if n then return n end
  end
  return "Recipe #" .. tostring(spellId)
end

local function spellIcon(spellId)
  if C_Spell and C_Spell.GetSpellTexture then
    local ic = C_Spell.GetSpellTexture(spellId)
    if ic then return ic end
  end
  if GetSpellTexture then
    local ic = GetSpellTexture(spellId)
    if ic then return ic end
  end
  return "Interface\\Icons\\Trade_Alchemy"
end

-- 1:1 Human-Click Assistance #1 (Auction House) & #2 (Vendor NPC)
-- Ported directly from proven NQA_QuestTrail click flow (zero timers, zero auto-buy).
local AH_BUS_SOURCE = "WowAhCompanion"

local function openAhBuy(entry, need)
  local name = itemName(entry.id)
  local A = rawget(_G, "Auctionator")
  local C_AH = rawget(_G, "C_AuctionHouse")

  -- 1. Auctionator Commodity Buy Screen (opens item + pre-fills quantity)
  local showComm = type(A) == "table" and A.Buying and A.Buying.Events and A.Buying.Events.ShowCommodityBuy
  local tab = rawget(_G, "AuctionatorTabs_Shopping")
  if showComm and A.EventBus and tab and C_AH and C_AH.MakeItemKey and C_AH.GetItemKeyInfo then
    local itemKey = C_AH.MakeItemKey(entry.id)
    local info = C_AH.GetItemKeyInfo(itemKey)
    if info and info.isCommodity then
      local q = need > 0 and need or 1
      pcall(tab.Click, tab)
      pcall(function()
        A.EventBus:RegisterSource(AH_BUS_SOURCE, AH_BUS_SOURCE)
          :Fire(AH_BUS_SOURCE, showComm, { itemKey = itemKey, purchaseQuantity = q, minPrice = 0 }, info)
          :UnregisterSource(AH_BUS_SOURCE)
      end)
      local shownEv = A.Shopping and A.Shopping.Tab and A.Shopping.Tab.Events and A.Shopping.Tab.Events.BuyScreenShown
      if shownEv then
        pcall(function()
          A.EventBus:RegisterSource(AH_BUS_SOURCE, AH_BUS_SOURCE)
            :Fire(AH_BUS_SOURCE, shownEv)
            :UnregisterSource(AH_BUS_SOURCE)
        end)
      end
      print("|cff60a5fa[WoW AH Companion]|r Opening " .. name .. " x" .. q .. " in Auctionator")
      return true
    end
  end

  -- 2. Auctionator Exact Search fallback (non-commodities or uncached ItemKeyInfo)
  local multiExact = type(A) == "table" and A.API and A.API.v1 and A.API.v1.MultiSearchExact
  if multiExact then
    local ok = pcall(multiExact, AH_BUS_SOURCE, { name })
    if ok then
      print("|cff60a5fa[WoW AH Companion]|r Searching " .. name .. " in Auctionator")
      return true
    end
  end

  -- 3. Blizzard AuctionHouseFrame SearchBar fallback
  local ah = rawget(_G, "AuctionHouseFrame")
  local sb = ah and ah.SearchBar
  local box = type(sb) == "table" and sb.SearchBox
  if ah and ah.IsShown and ah:IsShown() and type(box) == "table" then
    local mode = rawget(_G, "AuctionHouseFrameDisplayMode")
    if type(mode) == "table" and mode.Buy and ah.SetDisplayMode then
      pcall(ah.SetDisplayMode, ah, mode.Buy)
    end
    pcall(box.SetText, box, name)
    if sb.StartSearch then pcall(sb.StartSearch, sb) end
    print("|cff60a5fa[WoW AH Companion]|r Searching AH for " .. name .. (need > 0 and (" (need " .. need .. ")") or ""))
    return true
  end

  return false
end

local function handleBuyClick(entry)
  if IsShiftKeyDown and IsShiftKeyDown() and ChatEdit_InsertLink then
    local gi = (C_Item and C_Item.GetItemInfo) or rawget(_G, "GetItemInfo")
    local link = gi and select(2, gi(entry.id))
    if link then ChatEdit_InsertLink(link) end
    return
  end

  local inBag = bagCount(entry.id)
  local need = math.max(0, entry.qty - inBag)
  local name = itemName(entry.id)

  if MerchantFrame and MerchantFrame:IsShown() and BuyMerchantItem then
    local num = GetMerchantNumItems and GetMerchantNumItems() or 0
    for i = 1, num do
      local mId = GetMerchantItemID and GetMerchantItemID(i)
      if not mId and GetMerchantItemLink then
        local link = GetMerchantItemLink(i)
        mId = link and tonumber(string.match(link, "item:(%d+)"))
      end
      if mId == entry.id then
        local buyQty = need > 0 and need or 1
        local maxStack = (GetMerchantItemMaxStack and GetMerchantItemMaxStack(i)) or 20
        local batch = math.min(buyQty, math.max(1, maxStack))
        BuyMerchantItem(i, batch)
        print("|cff34d399[WoW AH Companion]|r Vendor buy x" .. batch .. " " .. name)
        return
      end
    end
  end

  local ah = rawget(_G, "AuctionHouseFrame")
  local ahLegacy = rawget(_G, "AuctionFrame")
  if ((ah and ah.IsShown and ah:IsShown()) or (ahLegacy and ahLegacy.IsShown and ahLegacy:IsShown())) and openAhBuy(entry, need) then
    return
  end

  local ref = rawget(_G, "ItemRefTooltip")
  if ref and ref.SetHyperlink then
    pcall(function()
      if ShowUIPanel then ShowUIPanel(ref) end
      if not ref:IsShown() then ref:SetOwner(UIParent, "ANCHOR_PRESERVE") end
      ref:SetHyperlink("item:" .. entry.id)
    end)
  end
  print("|cffeab308[WoW AH Companion]|r Open Auction House or Vendor, then click " .. name .. " (need " .. need .. " in bags).")
end

-- 1:1 Human-Click Assistance #3 (TradeSkill Open + RecipeList Fallback + Pre-fill Qty)
local function resolveCraftSpellId(id)
  if not id then return id end
  local key = tostring(id)
  if type(WowAhCompanionDB) == "table" then
    if type(WowAhCompanionDB.knownRecipes) == "table" and WowAhCompanionDB.knownRecipes[key] then
      return id
    end
    if type(WowAhCompanionDB.itemToSpell) == "table" and WowAhCompanionDB.itemToSpell[key] then
      return tonumber(WowAhCompanionDB.itemToSpell[key]) or id
    end
  end
  return id
end

local function handleCraftClick(entry)
  if InCombatLockdown and InCombatLockdown() then
    print("|cffff5555[WoW AH Companion]|r Cannot open recipe while in combat.")
    return
  end
  if not C_TradeSkillUI or not C_TradeSkillUI.OpenRecipe then
    print("|cffff5555[WoW AH Companion]|r Open your profession window first.")
    return
  end
  local recipeId = resolveCraftSpellId(entry.id)
  local tsReady = C_TradeSkillUI.IsTradeSkillReady and C_TradeSkillUI.IsTradeSkillReady()
  local dbKnown = type(WowAhCompanionDB) == "table" and type(WowAhCompanionDB.knownRecipes) == "table" and WowAhCompanionDB.knownRecipes[tostring(recipeId)]
  if tsReady and not dbKnown and C_TradeSkillUI.GetRecipeInfo then
    local okInfo, rInfo = pcall(C_TradeSkillUI.GetRecipeInfo, recipeId)
    if okInfo and type(rInfo) == "table" and rInfo.learned == false then
      print("|cffff5555[WoW AH Companion]|r Recipe not learned yet: " .. spellName(recipeId))
      return
    end
  end

  local ok = pcall(C_TradeSkillUI.OpenRecipe, recipeId)
  local P = rawget(_G, "ProfessionsFrame")
  local cp = P and P.CraftingPage
  local sf = cp and cp.SchematicForm
  local selected = false
  if sf and sf.GetRecipeInfo then
    local okS, sInfo = pcall(sf.GetRecipeInfo, sf)
    if okS and type(sInfo) == "table" and sInfo.recipeID == recipeId then
      selected = true
    end
  end
  if not selected and cp and cp.RecipeList and cp.RecipeList.SelectRecipe and C_TradeSkillUI.GetRecipeInfo then
    local okR, rInfo = pcall(C_TradeSkillUI.GetRecipeInfo, recipeId)
    if okR and type(rInfo) == "table" then
      pcall(cp.RecipeList.SelectRecipe, cp.RecipeList, rInfo, true)
      selected = true
    end
  end
  if not ok and not selected then
    print("|cffff5555[WoW AH Companion]|r Open your profession window first: " .. spellName(entry.id))
    return
  end

  local done = C.craftDone[entry.id] or 0
  local rem = math.max(1, entry.qty - done)
  local box = cp and cp.CreateMultipleInputBox
  if box and box.SetValue then
    pcall(box.SetValue, box, rem)
  end
  print("|cff60a5fa[WoW AH Companion]|r Opened " .. spellName(entry.id) .. " x" .. rem)
end

-- Import missing AH items directly into Auctionator Shopping List
local function importToAuctionator()
  if #C.buys == 0 then
    print("|cffeab308[WoW AH Companion]|r No buy items in current order.")
    return
  end
  local A = rawget(_G, "Auctionator")
  local imp = type(A) == "table" and A.Shopping and A.Shopping.Lists and A.Shopping.Lists.BatchImportFromString
  if not imp then
    print("|cffff5555[WoW AH Companion]|r Auctionator addon is not loaded.")
    return
  end
  local safeProf = C.prof ~= "" and string.gsub(C.prof, '["^]', "") or "Order"
  local lines = { "WowAH " .. (safeProf ~= "" and safeProf or "Order") }
  local added = 0
  for _, b in ipairs(C.buys) do
    local need = math.max(0, b.qty - bagCount(b.id))
    if need > 0 then
      local n = string.gsub(itemName(b.id), '["^]', "")
      lines[#lines + 1] = '"' .. n .. '"' .. string.rep(";", 13) .. need
      added = added + 1
    end
  end
  if added == 0 then
    print("|cff34d399[WoW AH Companion]|r All materials already in bags.")
    return
  end
  local payload = table.concat(lines, "^")
  local ok, err = pcall(imp, payload)
  if ok then
    local shopTab = rawget(_G, "AuctionatorTabs_Shopping")
    local ah = rawget(_G, "AuctionHouseFrame")
    if ah and ah.IsShown and ah:IsShown() and shopTab and shopTab.Click then
      pcall(shopTab.Click, shopTab)
    end
    print("|cff34d399[WoW AH Companion]|r Imported " .. added .. " items into Auctionator Shopping List.")
  else
    print("|cffff5555[WoW AH Companion]|r Auctionator import error: " .. tostring(err))
  end
end

-- Build clean dark-slate card/tab UI
local frame = CreateFrame("Frame", "WowAhCompanionFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
frame:SetSize(640, 470)
frame:SetPoint("CENTER")
frame:SetMovable(true)
frame:EnableMouse(true)
frame:SetClampedToScreen(true)
frame:RegisterForDrag("LeftButton")
frame:SetScript("OnDragStart", frame.StartMoving)
frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
setBackdrop(frame, COLORS.bg, COLORS.border)
frame:Hide()
if UISpecialFrames then table.insert(UISpecialFrames, "WowAhCompanionFrame") end

-- Header Bar
local cab = frame:CreateTexture(nil, "BORDER")
cab:SetColorTexture(COLORS.header[1], COLORS.header[2], COLORS.header[3], 1)
cab:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
cab:SetSize(638, 42)
makeRule(frame, 1, -43, 638)

local brand = makeText(frame, "GameFontNormalLarge", "WoW AH Companion")
brand:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -13)

local closeBtn = makeButton(frame, 24, 24, "x", function() frame:Hide() end)
closeBtn:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -10, -10)

local footerRule = makeRule(frame, 16, -414, 608)

local footerText = makeText(frame, "GameFontDisableSmall", "Paste T2 or !WCHART", 170)
footerText:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 16, 16)

local orderLabel = makeText(frame, "GameFontDisableSmall", "Order", 44, "RIGHT")
orderLabel:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -342, 16)

local edit = CreateFrame("EditBox", "WowAhCompanionOrderBox", frame, "InputBoxTemplate")
edit:SetSize(256, 20)
edit:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -78, 13)
edit:SetAutoFocus(false)
if edit.SetMaxLetters then edit:SetMaxLetters(0) end
edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

local loadBtn = makeButton(frame, 58, 22, "Load", nil)
loadBtn:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -16, 12)

-- Tabs (Chart | Buy | Craft) right below header
local chartTab = makeButton(frame, 88, 24, "Chart", nil)
chartTab:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -50)

local buyTab = makeButton(frame, 88, 24, "Buy", nil)
buyTab:SetPoint("TOPLEFT", frame, "TOPLEFT", 110, -50)

local craftTab = makeButton(frame, 88, 24, "Craft", nil)
craftTab:SetPoint("TOPLEFT", frame, "TOPLEFT", 204, -50)

makeRule(frame, 16, -78, 608)

-- Order Title & Action Buttons Row (visible in Buy/Craft)
local orderTitle = makeText(frame, "GameFontNormalLarge", "Paste a T2|v1|... order above", 340)
orderTitle:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -86)

local clearBtn = makeButton(frame, 64, 24, "Clear", nil)
clearBtn:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -16, -84)

local aucBtn = makeButton(frame, 118, 24, "Auctionator List", importToAuctionator)
aucBtn:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -86, -84)

local copyBtn = makeButton(frame, 64, 24, "Copy", nil)
copyBtn:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -210, -84)

-- Summary Cards (To Buy | Materials Ready | Crafted | Market)
local cardDefs = { "To Buy", "Materials Ready", "Crafted", "Market" }
local cardFrames = {}
local stats = {}
for k, label in ipairs(cardDefs) do
  local card = CreateFrame("Frame", nil, frame, BackdropTemplateMixin and "BackdropTemplate" or nil)
  card:SetSize(146, 46)
  card:SetPoint("TOPLEFT", frame, "TOPLEFT", 16 + (k - 1) * 154, -118)
  setBackdrop(card, COLORS.cardBg, COLORS.cardBorder)
  local tt = makeText(card, "GameFontDisableSmall", label, 132)
  tt:SetPoint("TOPLEFT", card, "TOPLEFT", 8, -7)
  local val = makeText(card, "GameFontHighlight", "-", 132)
  val:SetPoint("TOPLEFT", card, "TOPLEFT", 8, -24)
  cardFrames[k] = card
  stats[k] = val
end

-- Progress Bar
local barBg = frame:CreateTexture(nil, "BORDER")
barBg:SetColorTexture(0.14, 0.15, 0.18, 1)
barBg:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -172)
barBg:SetSize(608, 6)

local barFill = frame:CreateTexture(nil, "ARTWORK")
barFill:SetColorTexture(0.88, 0.71, 0.18, 1)
barFill:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -172)
barFill:SetSize(1, 6)

local WC = rawget(_G, "WowAhCharts")
local chartPanel = WC and WC.CreatePanel and WC.CreatePanel(frame, function(itemId)
  C.chartItemId = itemId
  if not itemId and type(WowAhCompanionDB) == "table" then
    WowAhCompanionDB.lastChartId = nil
  end
  C.tab = "chart"
  refreshUI()
end) or nil

local warnBanner = CreateFrame("Frame", nil, frame, BackdropTemplateMixin and "BackdropTemplate" or nil)
warnBanner:SetSize(608, 22)
warnBanner:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -182)
setBackdrop(warnBanner, { 0.22, 0.07, 0.08 }, COLORS.red)
local warnText = makeText(warnBanner, "GameFontHighlightSmall", "", 592)
warnText:SetPoint("LEFT", warnBanner, "LEFT", 8, 0)
warnText:SetTextColor(1.00, 0.45, 0.42)
warnBanner:Hide()

-- Column Header Row
local colHeader = CreateFrame("Frame", nil, frame)
colHeader:SetSize(608, 18)
colHeader:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -186)
local colTexts = {}
for i = 1, 5 do
  colTexts[i] = makeText(colHeader, "GameFontDisableSmall", "")
end

-- Scroll List
local scroll = CreateFrame("ScrollFrame", "WowAhCompanionScroll", frame, "UIPanelScrollFrameTemplate")
scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -208)
scroll:SetSize(584, 196)
local content = CreateFrame("Frame", nil, scroll)
content:SetSize(580, 190)
scroll:SetScrollChild(content)

-- Copy Modal (clean EditBox for Ctrl+C)
local copyBox = CreateFrame("Frame", nil, frame, BackdropTemplateMixin and "BackdropTemplate" or nil)
copyBox:SetSize(440, 88)
copyBox:SetPoint("CENTER")
setBackdrop(copyBox, COLORS.bg, COLORS.activeBorder)
copyBox:SetFrameStrata("DIALOG")
copyBox:Hide()
local copyTitle = makeText(copyBox, "GameFontNormal", "Press Ctrl+C to copy order payload", 400)
copyTitle:SetPoint("TOPLEFT", copyBox, "TOPLEFT", 14, -12)
local copyEdit = CreateFrame("EditBox", nil, copyBox, "InputBoxTemplate")
copyEdit:SetSize(340, 22)
copyEdit:SetPoint("TOPLEFT", copyBox, "TOPLEFT", 18, -38)
copyEdit:SetAutoFocus(false)
local copyClose = makeButton(copyBox, 56, 22, "Close", function() copyBox:Hide() end)
copyClose:SetPoint("TOPRIGHT", copyBox, "TOPRIGHT", -14, -38)

copyBtn:SetScript("OnClick", function()
  if C.rawOrder == "" then return end
  copyEdit:SetText(C.rawOrder)
  copyBox:Show()
  copyEdit:SetFocus()
  copyEdit:HighlightText()
end)

local clearConfirm = false
clearBtn:SetScript("OnClick", function()
  if not clearConfirm then
    clearConfirm = true
    clearBtn.fs:SetText("Sure?")
    return
  end
  clearConfirm = false
  clearBtn.fs:SetText("Clear")
  C.prof, C.market, C.title = "", "", ""
  C.buys, C.crafts, C.craftDone, C.craftManual = {}, {}, {}, {}
  C.rawOrder = ""
  orderTitle:SetText("Paste a T2|v1|... order above")
  if refreshUI then refreshUI() end
end)

local function acquireRow(idx)
  local r = C.rows[idx]
  if r then return r end
  r = CreateFrame("Frame", nil, content)
  r:SetSize(576, 28)

  r.hl = r:CreateTexture(nil, "BACKGROUND")
  r.hl:SetAllPoints(r)
  r.hl:SetColorTexture(1, 1, 1, 0.03)
  r.hl:Hide()

  r.check = makeButton(r, 18, 18, "", nil)
  r.check:SetPoint("LEFT", r, "LEFT", 2, 0)

  r.num = makeText(r, "GameFontDisableSmall", "", 18, "RIGHT")
  r.num:SetPoint("LEFT", r, "LEFT", 22, 0)

  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(20, 20)
  r.icon:SetPoint("LEFT", r, "LEFT", 44, 0)

  r.actionBtn = CreateFrame("Button", nil, r)
  r.actionBtn:SetPoint("LEFT", r, "LEFT", 68, 0)
  r.actionBtn:SetSize(220, 24)
  r.nameTxt = makeText(r.actionBtn, "GameFontHighlightSmall", "", 218, "LEFT")
  r.nameTxt:SetPoint("LEFT", r.actionBtn, "LEFT", 0, 0)
  local rowHl = r.actionBtn:CreateTexture(nil, "HIGHLIGHT")
  rowHl:SetAllPoints(r.actionBtn)
  rowHl:SetColorTexture(1, 1, 1, 0.07)

  r.colA = makeText(r, "GameFontHighlightSmall", "", 54, "RIGHT")
  r.colA:SetPoint("LEFT", r, "LEFT", 292, 0)

  r.colB = makeText(r, "GameFontHighlightSmall", "", 54, "RIGHT")
  r.colB:SetPoint("LEFT", r, "LEFT", 350, 0)

  r.minusBtn = makeButton(r, 18, 18, "-", nil)
  r.minusBtn:SetPoint("LEFT", r, "LEFT", 294, 0)

  r.countTxt = makeText(r, "GameFontHighlightSmall", "", 60, "CENTER")
  r.countTxt:SetPoint("LEFT", r, "LEFT", 314, 0)

  r.plusBtn = makeButton(r, 18, 18, "+", nil)
  r.plusBtn:SetPoint("LEFT", r, "LEFT", 376, 0)

  r.statusTxt = makeText(r, "GameFontHighlightSmall", "", 164, "LEFT")
  r.statusTxt:SetPoint("LEFT", r, "LEFT", 408, 0)

  C.rows[idx] = r
  return r
end

local function unlearnedCraftWarnings()
  if type(WowAhCompanionDB) ~= "table" or type(WowAhCompanionDB.knownRecipes) ~= "table" then return {} end
  if next(WowAhCompanionDB.knownRecipes) == nil then return {} end
  local known = WowAhCompanionDB.knownRecipes
  local knownItems = WowAhCompanionDB.knownRecipeItems or {}
  local knownNames = WowAhCompanionDB.knownRecipeNames or {}
  local missing = {}
  for _, cr in ipairs(C.crafts) do
    local key = tostring(cr.id)
    local nm = itemName(cr.id)
    local ok = known[key] or knownItems[key] or (type(WowAhCompanionDB.itemToSpell) == "table" and WowAhCompanionDB.itemToSpell[key]) or (nm and knownNames[string.lower(nm)])
    if not ok then
      missing[#missing + 1] = nm or ("Item #" .. key)
    end
  end
  return missing
end

local function effectiveBuyNeed(qty, craftDoneTotal, craftGoalTotal)
  if not craftGoalTotal or craftGoalTotal <= 0 or not craftDoneTotal or craftDoneTotal <= 0 then
    return qty
  end
  local rem = math.max(0, craftGoalTotal - craftDoneTotal)
  if rem == 0 then return 0 end
  return math.ceil((qty * rem) / craftGoalTotal - 1e-6)
end

refreshUI = function()
  for _, r in ipairs(C.rows) do r:Hide() end
  paintButton(buyTab, C.tab == "buy")
  paintButton(craftTab, C.tab == "craft")
  paintButton(chartTab, C.tab == "chart")

  -- Update summary cards
  local craftDoneTotal, craftGoalTotal = 0, 0
  for _, cr in ipairs(C.crafts) do
    local d = C.craftManual[cr.id] and cr.qty or math.min(cr.qty, C.craftDone[cr.id] or 0)
    craftDoneTotal = craftDoneTotal + d
    craftGoalTotal = craftGoalTotal + cr.qty
  end
  local buyMissingItems, buyReadyItems = 0, 0
  for _, b in ipairs(C.buys) do
    local needNow = effectiveBuyNeed(b.qty, craftDoneTotal, craftGoalTotal)
    if bagCount(b.id) >= needNow then buyReadyItems = buyReadyItems + 1 else buyMissingItems = buyMissingItems + 1 end
  end

  if #C.buys == 0 and #C.crafts == 0 then
    stats[1]:SetText("-")
    stats[2]:SetText("-")
    stats[3]:SetText("-")
    stats[4]:SetText("-")
    barFill:SetWidth(1)
  else
    stats[1]:SetText(buyMissingItems == 0 and "|cff8fe3a4None|r" or (buyMissingItems .. " items"))
    stats[2]:SetText(buyReadyItems .. " of " .. #C.buys)
    stats[3]:SetText(craftDoneTotal .. " of " .. craftGoalTotal)
    stats[4]:SetText(C.market ~= "" and C.market or "-")
    local totalUnits = #C.buys + craftGoalTotal
    local doneUnits = buyReadyItems + craftDoneTotal
    local pct = totalUnits > 0 and (doneUnits / totalUnits) or 0
    barFill:SetWidth(math.max(1, math.floor(608 * math.min(1, pct))))
  end

  for _, t in ipairs(colTexts) do
    t:ClearAllPoints()
    t:SetText("")
  end
  local showOrder = (C.tab ~= "chart")
  local orderWidgets = { orderTitle, clearBtn, aucBtn, copyBtn, barBg, barFill }
  for _, w in ipairs(orderWidgets) do
    if showOrder then w:Show() else w:Hide() end
  end
  for _, cf in ipairs(cardFrames) do
    if showOrder then cf:Show() else cf:Hide() end
  end

  if C.tab == "chart" then
    warnBanner:Hide()
    colHeader:Hide()
    scroll:Hide()
    if chartPanel then
      chartPanel:Show()
      local targetId = C.chartItemId or (WowAhCompanionDB and WowAhCompanionDB.lastChartId)
      chartPanel:Render(targetId)
    end
    return
  end
  if chartPanel then chartPanel:Hide() end
  local missingRecipes = unlearnedCraftWarnings()
  if #missingRecipes > 0 then
    warnText:SetText("[!] Recipe not learned: " .. table.concat(missingRecipes, ", ") .. " -- check before buying mats")
    warnBanner:Show()
    colHeader:ClearAllPoints()
    colHeader:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -208)
    scroll:ClearAllPoints()
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -230)
    scroll:SetSize(584, 174)
  else
    warnBanner:Hide()
    colHeader:ClearAllPoints()
    colHeader:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -186)
    scroll:ClearAllPoints()
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -208)
    scroll:SetSize(584, 196)
  end
  colHeader:Show()
  scroll:Show()
  local y = -2
  if C.tab == "buy" then
    colTexts[1]:SetText("Item"); colTexts[1]:SetPoint("LEFT", colHeader, "LEFT", 68, 0)
    colTexts[2]:SetText("Bag"); colTexts[2]:SetPoint("LEFT", colHeader, "LEFT", 286, 0); colTexts[2]:SetWidth(50); colTexts[2]:SetJustifyH("RIGHT")
    colTexts[3]:SetText("Need"); colTexts[3]:SetPoint("LEFT", colHeader, "LEFT", 342, 0); colTexts[3]:SetWidth(48); colTexts[3]:SetJustifyH("RIGHT")
    colTexts[4]:SetText("Status (Click: AH / Vendor)"); colTexts[4]:SetPoint("LEFT", colHeader, "LEFT", 408, 0); colTexts[4]:SetWidth(170); colTexts[4]:SetJustifyH("LEFT")

    for i, b in ipairs(C.buys) do
      local r = acquireRow(i)
      r:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y)
      local inBag = bagCount(b.id)
      local bank = math.max(0, totalCount(b.id) - inBag)
      local needNow = effectiveBuyNeed(b.qty, craftDoneTotal, craftGoalTotal)
      local missing = math.max(0, needNow - inBag)
      local ready = missing == 0

      r.check:Show()
      r.check.fs:SetText(ready and "|cff8fe3a4v|r" or "")
      r.check:SetScript("OnClick", nil)
      r.num:SetText(tostring(i))
      r.icon:SetTexture(itemIcon(b.id))
      r.nameTxt:SetText(itemName(b.id))
      r.nameTxt:SetTextColor(COLORS.text[1], COLORS.text[2], COLORS.text[3])
      r.actionBtn:SetScript("OnClick", function() handleBuyClick({ id = b.id, qty = needNow }) end)
      r.actionBtn:SetScript("OnEnter", function(self)
        local liveName = itemName(b.id)
        if r.nameTxt:GetText() ~= liveName then
          r.nameTxt:SetText(liveName)
          r.icon:SetTexture(itemIcon(b.id))
        end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(liveName)
        GameTooltip:AddLine("In bags: " .. inBag .. " / " .. needNow, 0.9, 0.9, 0.9)
        if bank > 0 then GameTooltip:AddLine("In bank: " .. bank .. " (not counted as bag-ready)", 0.7, 0.7, 0.7) end
        GameTooltip:AddLine("Click: Search AH or Buy at Vendor", 0.56, 0.89, 0.64)
        GameTooltip:Show()
      end)
      r.actionBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

      r.colA:Show(); r.colA:SetText(tostring(inBag))
      r.colB:Show(); r.colB:SetText(tostring(needNow))
      r.minusBtn:Hide(); r.countTxt:Hide(); r.plusBtn:Hide()
      if ready then
        r.statusTxt:SetText("|cff8fe3a4Ready in bags|r")
      else
        local bankHint = bank > 0 and (" (" .. bank .. " in bank)") or ""
        r.statusTxt:SetText("|cffff9e44Missing " .. missing .. bankHint .. "|r")
      end
      if i % 2 == 0 then r.hl:Show() else r.hl:Hide() end
      r:Show()
      y = y - 28
    end
  else
    colTexts[1]:SetText("Recipe (Click: Open)"); colTexts[1]:SetPoint("LEFT", colHeader, "LEFT", 68, 0)
    colTexts[2]:SetText("Crafted"); colTexts[2]:SetPoint("LEFT", colHeader, "LEFT", 294, 0); colTexts[2]:SetWidth(100); colTexts[2]:SetJustifyH("CENTER")
    colTexts[3]:SetText("Progress"); colTexts[3]:SetPoint("LEFT", colHeader, "LEFT", 408, 0); colTexts[3]:SetWidth(164); colTexts[3]:SetJustifyH("LEFT")

    for i, cr in ipairs(C.crafts) do
      local r = acquireRow(i)
      r:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y)
      local done = C.craftManual[cr.id] and cr.qty or math.min(cr.qty, C.craftDone[cr.id] or 0)
      local isDone = done >= cr.qty

      r.check:Show()
      r.check.fs:SetText(isDone and "|cff8fe3a4v|r" or "")
      r.check:SetScript("OnClick", function()
        C.craftManual[cr.id] = not C.craftManual[cr.id]
        refreshUI()
      end)
      r.num:SetText(tostring(i))
      r.icon:SetTexture(spellIcon(cr.id))
      r.nameTxt:SetText(spellName(cr.id))
      r.nameTxt:SetTextColor(isDone and COLORS.muted[1] or COLORS.text[1], isDone and COLORS.muted[2] or COLORS.text[2], isDone and COLORS.muted[3] or COLORS.text[3])
      r.actionBtn:SetScript("OnClick", function() handleCraftClick(cr) end)
      r.actionBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(spellName(cr.id))
        GameTooltip:AddLine("Click: Open recipe & set qty to " .. math.max(1, cr.qty - done), 0.56, 0.89, 0.64)
        GameTooltip:Show()
      end)
      r.actionBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

      r.colA:Hide(); r.colB:Hide()
      r.minusBtn:Show(); r.countTxt:Show(); r.plusBtn:Show()
      r.countTxt:SetText(done .. " of " .. cr.qty)
      r.minusBtn:SetScript("OnClick", function()
        C.craftManual[cr.id] = false
        C.craftDone[cr.id] = math.max(0, (C.craftDone[cr.id] or 0) - 1)
        refreshUI()
      end)
      r.plusBtn:SetScript("OnClick", function()
        local nxt = math.min(cr.qty, (C.craftDone[cr.id] or 0) + 1)
        C.craftDone[cr.id] = nxt
        if nxt >= cr.qty then C.craftManual[cr.id] = true end
        refreshUI()
      end)
      r.statusTxt:SetText(isDone and "|cff8fe3a4Done|r" or ("|cff93c5fd" .. (cr.qty - done) .. " remaining|r"))
      if i % 2 == 0 then r.hl:Show() else r.hl:Hide() end
      r:Show()
      y = y - 28
    end
  end

  content:SetHeight(math.max(220, -y + 8))
end

buyTab:SetScript("OnClick", function() C.tab = "buy"; refreshUI() end)
craftTab:SetScript("OnClick", function() C.tab = "craft"; refreshUI() end)
chartTab:SetScript("OnClick", function() C.tab = "chart"; refreshUI() end)

local function loadOrderFromBox()
  local raw = edit:GetText()
  if WC and WC.ParsePayload and type(raw) == "string" and string.find(raw, "!WCHART", 1, true) then
    local entry, perr = WC.ParsePayload(raw)
    if not entry then
      orderTitle:SetText("|cffff5555" .. (perr or "Chart parse error") .. "|r")
      return
    end
    edit:SetText("")
    edit:ClearFocus()
    C.chartItemId = entry.itemId
    C.tab = "chart"
    orderTitle:SetText("Chart: " .. entry.name)
    refreshUI()
    return
  end
  local ok, err = parseT2(raw)
  if not ok then
    orderTitle:SetText("|cffff5555" .. (err or "Parse error") .. "|r")
    return
  end
  edit:SetText("")
  edit:ClearFocus()
  orderTitle:SetText(C.title)
  C.tab = (#C.buys > 0) and "buy" or "craft"
  refreshUI()
end

loadBtn:SetScript("OnClick", loadOrderFromBox)
edit:SetScript("OnEnterPressed", loadOrderFromBox)

local createPatterns
local function handleChatLoot(msg)
  if #C.crafts == 0 or type(msg) ~= "string" then return end
  if not createPatterns then
    local function pat(s)
      return "^" .. string.gsub(s, "([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)") .. "$"
    end
    createPatterns = {
      pat(rawget(_G, "LOOT_ITEM_CREATED_SELF_MULTIPLE") or "You create: %sx%d."),
      pat(rawget(_G, "LOOT_ITEM_CREATED_SELF") or "You create: %s."),
    }
  end
  local link, n = string.match(msg, createPatterns[1])
  if not link then link = string.match(msg, createPatterns[2]); n = 1 end
  local itemId = link and tonumber(string.match(link, "item:(%d+)"))
  local qty = tonumber(n) or 1
  if not itemId or qty <= 0 then return end

  local changed = false
  for _, cr in ipairs(C.crafts) do
    local done = C.craftDone[cr.id] or 0
    if done < cr.qty then
      if not cr.outItemId and C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic then
        local okS, sch = pcall(C_TradeSkillUI.GetRecipeSchematic, cr.id, false)
        if okS and type(sch) == "table" and sch.outputItemID then
          cr.outItemId = sch.outputItemID
        end
      end
      if cr.outItemId == itemId then
        local nxt = math.min(cr.qty, done + qty)
        C.craftDone[cr.id] = nxt
        if nxt >= cr.qty then C.craftManual[cr.id] = true end
        changed = true
        break
      end
    end
  end
  if changed and frame:IsShown() then
    refreshUI()
  end
end

local function safeRegisterEvent(f, eventName)
  if f and f.RegisterEvent and type(eventName) == "string" then
    return pcall(f.RegisterEvent, f, eventName)
  end
  return false
end

local ev = CreateFrame("Frame")
safeRegisterEvent(ev, "PLAYER_LOGIN")
safeRegisterEvent(ev, "PLAYER_LOGOUT")
safeRegisterEvent(ev, "BAG_UPDATE_DELAYED")
safeRegisterEvent(ev, "TRADE_SKILL_SHOW")
safeRegisterEvent(ev, "TRADE_SKILL_LIST_UPDATE")
safeRegisterEvent(ev, "GET_ITEM_INFO_RECEIVED")
safeRegisterEvent(ev, "ITEM_DATA_LOAD_RESULT")
safeRegisterEvent(ev, "CHAT_MSG_LOOT")
safeRegisterEvent(ev, "AUCTION_HOUSE_SHOW")
safeRegisterEvent(ev, "AUCTION_ITEM_LIST_UPDATE")
safeRegisterEvent(ev, "COMMODITY_SEARCH_RESULTS_UPDATED")
safeRegisterEvent(ev, "ITEM_SEARCH_RESULTS_UPDATED")
safeRegisterEvent(ev, "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
ev:SetScript("OnEvent", function(_, event, arg1)
  if event == "PLAYER_LOGIN" and WC then
    if WC.InitMarketData then WC.InitMarketData(nil, nil, WowAhCompanionDB and WowAhCompanionDB.houseId) end
    if WC.AttachTooltip then WC.AttachTooltip() end
    for _, line in ipairs(WC.LoginMessages()) do print("|cffeab308[WoW AH Companion EU]|r " .. line) end
    if hooksecurefunc and HandleModifiedItemClick then
      pcall(hooksecurefunc, "HandleModifiedItemClick", function(link)
        if not frame:IsShown() or type(link) ~= "string" then return end
        local id = tonumber(string.match(link, "item:(%d+)"))
        if id and WC.GetItemData and WC.GetItemData(id) then
          C.chartItemId = id
          C.tab = "chart"
          refreshUI()
        end
      end)
    end
  end
  if event == "AUCTION_ITEM_LIST_UPDATE" and WC and WC.RecordScanPrice and GetNumAuctionItems and GetAuctionItemInfo and GetAuctionItemLink then
    local shown = GetNumAuctionItems("list") or 0
    for i = 1, math.min(50, shown) do
      local name, _, count, _, _, _, _, _, _, buyoutPrice = GetAuctionItemInfo("list", i)
      local link = GetAuctionItemLink("list", i)
      local itemId = link and tonumber(string.match(link, "item:(%d+)"))
      if itemId and buyoutPrice and buyoutPrice > 0 and count and count > 0 then
        WC.RecordScanPrice(itemId, math.floor(buyoutPrice / count), name)
      end
    end
    return
  end
  if (event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "COMMODITY_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_UPDATED") and WC and WC.RecordScanPrice and C_AuctionHouse then
    if C_AuctionHouse.GetBrowseResults then
      local ok, results = pcall(C_AuctionHouse.GetBrowseResults)
      if ok and type(results) == "table" then
        for i = 1, math.min(50, #results) do
          local r = results[i]
          local itemId = r and r.itemKey and r.itemKey.itemID
          local minPrice = r and r.minPrice
          if itemId and minPrice and minPrice > 0 then
            WC.RecordScanPrice(itemId, minPrice)
          end
        end
      end
    end
    return
  end
  if event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_LIST_UPDATE" then
    scanKnownRecipes()
    return
  end
  if event == "CHAT_MSG_LOOT" then
    handleChatLoot(arg1)
    return
  end
  if event == "GET_ITEM_INFO_RECEIVED" or event == "ITEM_DATA_LOAD_RESULT" then
    if frame:IsShown() and (#C.buys > 0 or #C.crafts > 0) then
      refreshUI()
    end
    return
  end
  scanBagsAndChar()
  if frame:IsShown() and (#C.buys > 0 or #C.crafts > 0) then
    refreshUI()
  end
end)

SLASH_WOWAH1 = "/wowah"
SLASH_WOWAH2 = "/t2"
SlashCmdList["WOWAH"] = function(msg)
  if msg and msg ~= "" then
    edit:SetText(msg)
    loadOrderFromBox()
  end
  if frame:IsShown() then
    frame:Hide()
  else
    frame:Show()
    refreshUI()
  end
end
