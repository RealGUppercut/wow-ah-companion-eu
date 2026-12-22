-- Charts.lua -- Native in-game price curves, 7d median, 3h sell-window bars & tooltip enrichment for WowAhCompanion v2.1.0
-- 100% official Blizzard Lua APIs, zero memory reading, zero network calls, zero automation.

WowAhCharts = {}
local WC = WowAhCharts

local ZONES = {
  VALLE = { label = "Good Buy (Dip)", r = 0.56, g = 0.89, b = 0.64 },
  PICO = { label = "High Demand (Peak)", r = 0.96, g = 0.72, b = 0.24 },
  RESET_FALSO = { label = "Fake Reset Risk", r = 1.00, g = 0.36, b = 0.32 },
  ESTABLE = { label = "Fair Range", r = 0.58, g = 0.77, b = 0.99 },
}

local TRAMOS = { "00-03", "03-06", "06-09", "09-12", "12-15", "15-18", "18-21", "21-24" }
local BASE_TZ_HOURS = -3
local parsedCache = {}

function WC.LocalTzHours(overrideHours)
  if overrideHours ~= nil then return tonumber(overrideHours) or BASE_TZ_HOURS end
  if date and time then
    local now = time()
    local okL, loc = pcall(date, "*t", now)
    local okU, utc = pcall(date, "!*t", now)
    if okL and okU and type(loc) == "table" and type(utc) == "table" then
      local dh = (loc.hour or 0) - (utc.hour or 0)
      if loc.year ~= utc.year then
        dh = dh + ((loc.year > utc.year) and 24 or -24)
      elseif loc.yday ~= utc.yday then
        dh = dh + ((loc.yday > utc.yday) and 24 or -24)
      end
      return dh + ((loc.min or 0) - (utc.min or 0)) / 60
    end
  end
  return BASE_TZ_HOURS
end

function WC.ShiftWindow(winStr, tzHours, shortFmt)
  local s = tostring(winStr or "-")
  local h1, h2 = string.match(s, "^(%d+)%-(%d+)$")
  if not h1 then return s end
  local tz = WC.LocalTzHours(tzHours)
  local delta = math.floor((tz - BASE_TZ_HOURS) + 0.5)
  local s1 = (tonumber(h1) + delta) % 24
  local s2 = (tonumber(h2) + delta) % 24
  if shortFmt then
    return string.format("%02d-%02d", s1, s2)
  end
  return string.format("%02d:00-%02d:00", s1, s2)
end

WC.HOUSES = {
  [110] = "EU PvP Alliance (House 110)",
  [113] = "EU PvP Horde (House 113)",
  [111] = "EU Normal Alliance (House 111)",
  [114] = "EU Normal Horde (House 114)",
}
WC.HOUSE_ORDER = { 110, 113, 111, 114 }

-- Blizzard publishes a new snapshot about once an hour, so anything older than this means updates have stopped.
WC.STALE_SECONDS = 3 * 3600

function WC.AgeText(updatedAt, now)
  local t = tonumber(updatedAt) or 0
  if t <= 0 then return "unknown age", true end
  local age = math.max(0, (now or (time and time()) or t) - t)
  local txt
  if age < 3600 then txt = string.format("%dm ago", math.floor(age / 60))
  elseif age < 86400 then txt = string.format("%dh %dm ago", math.floor(age / 3600), math.floor((age % 3600) / 60))
  else txt = string.format("%dd ago", math.floor(age / 86400)) end
  return txt, age > WC.STALE_SECONDS
end

function WC.LoginMessages()
  local out = {}
  local region = GetCurrentRegion and GetCurrentRegion()
  if region and region ~= 3 then
    out[#out + 1] = "|cffff5c52This character is not on an EU realm, but these are EU prices.|r"
  end
  local label = WC.HOUSES[WC.activeHouse] or "?"
  local data = rawget(_G, "WowAhMarketData")
  if type(data) ~= "table" then
    out[#out + 1] = "|cffff5c52No price data for " .. label .. ". Is the updater running?|r"
    return out
  end
  local txt, stale = WC.AgeText(data._updated)
  if stale then
    out[#out + 1] = "|cffff5c52" .. label .. " prices are STALE (" .. txt .. "). Check the updater, then /reload.|r"
  else
    out[#out + 1] = label .. " prices from " .. txt .. ". Wrong house? Pick another in /wowah."
  end
  return out
end

function WC.ResolveHouse(rulesetOrRealm, faction, explicitHouse)
  local exp = tonumber(explicitHouse)
  if exp and WC.HOUSES[exp] then return exp end
  local r = string.lower(tostring(rulesetOrRealm or (GetRealmName and GetRealmName()) or "pvp"))
  local f = string.lower(tostring(faction or (UnitFactionGroup and UnitFactionGroup("player")) or "Alliance"))
  r = string.gsub(r, "^%s+", ""):gsub("%s+$", "")
  f = string.gsub(f, "^%s+", ""):gsub("%s+$", "")
  local isNormal = string.find(r, "normal", 1, true) ~= nil or string.find(r, "pve", 1, true) ~= nil
  local isHorde = string.find(f, "horde", 1, true) ~= nil
  if isNormal then
    return isHorde and 114 or 111
  end
  return isHorde and 113 or 110
end

function WC.SetHouse(houseId)
  local hid = tonumber(houseId)
  if not hid or not WC.HOUSES[hid] then return false end
  WC.activeHouse = hid
  if type(WowAhCompanionDB) == "table" then
    WowAhCompanionDB.houseId = hid
  end
  if type(WC._byHouse) == "table" then
    WowAhMarketData = WC._byHouse[hid]
  end
  parsedCache = {}
  return true
end

function WC.InitMarketData(rulesetOrRealm, faction, explicitHouse)
  local byHouse = rawget(_G, "WowAhMarketDataByHouse")
  local saved = (type(WowAhCompanionDB) == "table") and WowAhCompanionDB.houseId or nil
  local houseId = WC.ResolveHouse(rulesetOrRealm, faction, explicitHouse or saved)
  WC.activeHouse = houseId
  if type(byHouse) == "table" then
    WC._byHouse = byHouse
    -- No fallback to another house: missing data is better than the wrong prices.
    WowAhMarketData = byHouse[houseId]
    WowAhMarketDataByHouse = nil
    parsedCache = {}
    if collectgarbage then pcall(collectgarbage, "step", 200) end
  end
  return houseId
end

function WC.ParseMarketString(itemId, raw)
  if type(raw) == "table" then return raw end
  if type(raw) ~= "string" then return nil end
  if parsedCache[itemId] then return parsedCache[itemId] end
  local f = {}
  local s = raw .. "|"
  for part in string.gmatch(s, "([^|]*)|") do f[#f + 1] = part end
  local prices = {}
  for tok in string.gmatch(tostring(f[7] or ""), "([^,]+)") do
    local n = tonumber(tok)
    if n then prices[#prices + 1] = n end
  end
  local blocks = {}
  for tok in string.gmatch(tostring(f[8] or ""), "([^,]+)") do
    local n = tonumber(tok)
    if n then blocks[#blocks + 1] = n end
  end
  local minPrice = tonumber(f[2]) or 0
  local med7d = tonumber(f[3]) or 0
  local signal = (f[4] ~= "" and f[4]) or "ESTABLE"
  if med7d <= 0 and #prices >= 3 then
    local last7 = {}
    local startIdx = math.max(1, #prices - 6)
    for idx = startIdx, #prices do
      if prices[idx] > 0 then last7[#last7 + 1] = prices[idx] end
    end
    if #last7 > 0 then
      table.sort(last7)
      med7d = last7[math.floor((#last7 + 1) / 2)] or 0
    end
  end
  if signal == "ESTABLE" and med7d > 0 and minPrice > 0 then
    if minPrice <= med7d * 0.85 then signal = "VALLE"
    elseif minPrice >= med7d * 1.15 then signal = "PICO" end
  end
  local entry = {
    itemId = tonumber(itemId),
    name = (f[1] ~= "" and f[1]) or ("Item #" .. tostring(itemId)),
    minPrice = minPrice,
    med7d = med7d,
    signal = signal,
    bestBuy = (f[5] ~= "" and f[5]) or "-",
    bestSell = (f[6] ~= "" and f[6]) or "-",
    prices = prices,
    blocks = blocks,
    source = "marketdata",
    updatedAt = (type(WowAhMarketData) == "table" and tonumber(WowAhMarketData._updated)) or 0,
  }
  parsedCache[itemId] = entry
  return entry
end

local function splitPipe(str)
  local out = {}
  local s = tostring(str or "") .. "|"
  for part in string.gmatch(s, "([^|]*)|") do
    out[#out + 1] = part
  end
  return out
end

local function parseNums(csv)
  local out = {}
  for tok in string.gmatch(tostring(csv or ""), "([^,]+)") do
    local n = tonumber(tok)
    if n then out[#out + 1] = n end
  end
  return out
end

function WC.FormatMoney(copper)
  local n = tonumber(copper)
  if not n or n <= 0 then return "-" end
  n = math.floor(n + 0.5)
  local g = math.floor(n / 10000)
  local s = math.floor((n % 10000) / 100)
  local c = n % 100
  if g > 0 then return string.format("%dg %ds %dc", g, s, c) end
  if s > 0 then return string.format("%ds %dc", s, c) end
  return string.format("%dc", c)
end

function WC.FormatMoneyColored(copper)
  local n = tonumber(copper)
  if not n or n <= 0 then return "-" end
  n = math.floor(n + 0.5)
  local g = math.floor(n / 10000)
  local s = math.floor((n % 10000) / 100)
  local c = n % 100
  local gTag = "|cffffd100g|r"
  local sTag = "|cffc7c7cfs|r"
  local cTag = "|cffeda55fc|r"
  if g > 0 then return string.format("%d%s %d%s %d%s", g, gTag, s, sTag, c, cTag) end
  if s > 0 then return string.format("%d%s %d%s", s, sTag, c, cTag) end
  return string.format("%d%s", c, cTag)
end

function WC.ZoneFor(minPrice, med7d, signal)
  local sig = tostring(signal or "ESTABLE")
  if ZONES[sig] then return ZONES[sig] end
  local p = tonumber(minPrice) or 0
  local m = tonumber(med7d) or 0
  if m > 0 and p > 0 then
    if p <= m * 0.85 then return ZONES.VALLE end
    if p >= m * 1.15 then return ZONES.PICO end
  end
  return ZONES.ESTABLE
end

function WC.ParsePayload(raw)
  if type(raw) ~= "string" then return nil, "Empty payload" end
  local clean = string.gsub(raw, "^%s+", ""):gsub("%s+$", "")
  clean = string.gsub(clean, "||", "|")
  if not string.find(clean, "^!WCHART|v1|") then
    return nil, "Expected !WCHART|v1|..."
  end
  local f = splitPipe(clean)
  local itemId = tonumber(f[3])
  if not itemId or itemId <= 0 then return nil, "Invalid item_id" end
  local entry = {
    itemId = itemId,
    name = (f[4] ~= "" and f[4]) or ("Item #" .. itemId),
    minPrice = tonumber(f[5]) or 0,
    med7d = tonumber(f[6]) or 0,
    signal = (f[7] ~= "" and f[7]) or "ESTABLE",
    bestBuy = (f[8] ~= "" and f[8]) or "-",
    bestSell = (f[9] ~= "" and f[9]) or "-",
    prices = parseNums(f[10]),
    blocks = parseNums(f[11]),
    source = "web",
    updatedAt = time and time() or 0,
  }
  WowAhCompanionDB = WowAhCompanionDB or {}
  WowAhCompanionDB.charts = WowAhCompanionDB.charts or {}
  WowAhCompanionDB.charts[itemId] = entry
  WowAhCompanionDB.lastChartId = itemId
  return entry
end

function WC.RecordScanPrice(itemId, copper, name)
  itemId = tonumber(itemId)
  copper = tonumber(copper)
  if not itemId or itemId <= 0 or not copper or copper <= 0 then return end
  WowAhCompanionDB = WowAhCompanionDB or {}
  WowAhCompanionDB.ahCache = WowAhCompanionDB.ahCache or {}
  local rec = WowAhCompanionDB.ahCache[itemId]
  if not rec then
    rec = { itemId = itemId, name = name or ("Item #" .. itemId), prices = {}, source = "local" }
    WowAhCompanionDB.ahCache[itemId] = rec
  end
  if name and name ~= "" then rec.name = name end
  rec.minPrice = copper
  rec.prices[#rec.prices + 1] = copper
  if #rec.prices > 14 then table.remove(rec.prices, 1) end
  local sum = 0
  for _, v in ipairs(rec.prices) do sum = sum + v end
  rec.med7d = math.floor(sum / #rec.prices + 0.5)
  rec.signal = "ESTABLE"
  rec.bestBuy = "-"
  rec.bestSell = "-"
  rec.blocks = {}
  rec.updatedAt = time and time() or 0
end

local function mergeMarketWithLocal(base, localRec)
  if not base then return localRec end
  if not localRec then return base end
  -- A saved in-game scan only wins while it is newer than the downloaded snapshot.
  if (tonumber(localRec.updatedAt) or 0) <= (tonumber(base.updatedAt) or 0) then return base end
  local merged = {}
  for k, v in pairs(base) do merged[k] = v end
  if (not merged.name or merged.name == "" or string.find(merged.name, "^Item #")) and localRec.name then
    merged.name = localRec.name
  end
  if localRec.minPrice and localRec.minPrice > 0 then
    merged.minPrice = localRec.minPrice
  end
  merged.updatedAt = localRec.updatedAt or merged.updatedAt
  merged.source = "merged"
  return merged
end

local STAR_PICKS = {
  { id = 13452, label = "Elixir of the Mongoose" },
  { id = 13512, label = "Flask of Supreme Power" },
  { id = 13463, label = "Dreamfoil" },
  { id = 14342, label = "Mooncloth" },
}

function WC.IsFavorite(itemId)
  local id = tonumber(itemId)
  if not id or type(WowAhCompanionDB) ~= "table" or type(WowAhCompanionDB.favorites) ~= "table" then
    return false
  end
  for _, fav in ipairs(WowAhCompanionDB.favorites) do
    if type(fav) == "table" and tonumber(fav.id) == id then return true end
    if type(fav) == "number" and fav == id then return true end
  end
  return false
end

function WC.ToggleFavorite(itemId, name)
  local id = tonumber(itemId)
  if not id or id <= 0 then return false end
  WowAhCompanionDB = WowAhCompanionDB or {}
  WowAhCompanionDB.favorites = WowAhCompanionDB.favorites or {}
  local favs = WowAhCompanionDB.favorites
  for i, fav in ipairs(favs) do
    local fid = (type(fav) == "table" and tonumber(fav.id)) or tonumber(fav)
    if fid == id then
      table.remove(favs, i)
      return false
    end
  end
  local d = WC.GetItemData(id)
  local label = (name and name ~= "" and name) or (d and d.name) or ("Item #" .. id)
  table.insert(favs, 1, { id = id, name = label })
  if #favs > 24 then table.remove(favs) end
  return true
end

function WC.ReadAuctionatorFavorites()
  local lists = rawget(_G, "AUCTIONATOR_SHOPPING_LISTS")
  if type(lists) ~= "table" then return {} end
  local out, seen = {}, {}
  for _, lst in ipairs(lists) do
    if type(lst) == "table" and type(lst.items) == "table" then
      for _, rawItem in ipairs(lst.items) do
        local name = tostring(rawItem or "")
        local semi = string.find(name, ";", 1, true)
        if semi then name = string.sub(name, 1, semi - 1) end
        name = string.gsub(name, "^\"", ""):gsub("\"$", "")
        name = string.gsub(name, "^%s+", ""):gsub("%s+$", "")
        if name ~= "" then
          local matches = WC.SearchMarket(name, 1)
          if matches and matches[1] and not seen[matches[1].itemId] then
            seen[matches[1].itemId] = true
            out[#out + 1] = { id = matches[1].itemId, label = matches[1].name }
            if #out >= 4 then return out end
          end
        end
      end
    end
  end
  return out
end

function WC.GetQuickPicks()
  local out, seen = {}, {}
  if type(WowAhCompanionDB) == "table" and type(WowAhCompanionDB.favorites) == "table" then
    for _, fav in ipairs(WowAhCompanionDB.favorites) do
      local fid = (type(fav) == "table" and tonumber(fav.id)) or tonumber(fav)
      local fname = (type(fav) == "table" and fav.name) or nil
      if fid and not seen[fid] then
        local d = WC.GetItemData(fid)
        seen[fid] = true
        out[#out + 1] = { id = fid, label = fname or (d and d.name) or ("Item #" .. fid) }
        if #out >= 4 then return out end
      end
    end
  end
  for _, ap in ipairs(WC.ReadAuctionatorFavorites()) do
    if not seen[ap.id] then
      seen[ap.id] = true
      out[#out + 1] = ap
      if #out >= 4 then return out end
    end
  end
  for _, sp in ipairs(STAR_PICKS) do
    if not seen[sp.id] then
      seen[sp.id] = true
      out[#out + 1] = sp
      if #out >= 4 then return out end
    end
  end
  return out
end

function WC.DefaultItemId()
  local ext = rawget(_G, "WowAhMarketData")
  if type(ext) ~= "table" then return nil end
  for _, starId in ipairs({ 13452, 13512, 13463, 13468 }) do
    if ext[starId] then return starId end
  end
  for k, v in pairs(ext) do
    if type(k) == "number" and type(v) == "string" then return k end
  end
  return nil
end

function WC.GetItemData(itemId)
  itemId = tonumber(itemId)
  if not itemId then return nil end
  local paste = WowAhCompanionDB and WowAhCompanionDB.charts and WowAhCompanionDB.charts[itemId]
  local localRec = WowAhCompanionDB and WowAhCompanionDB.ahCache and WowAhCompanionDB.ahCache[itemId]
  local ext = rawget(_G, "WowAhMarketData")
  local mktRaw = type(ext) == "table" and ext[itemId] or nil
  local mkt = mktRaw and WC.ParseMarketString(itemId, mktRaw) or nil

  if paste and mkt and (tonumber(paste.updatedAt) or 0) <= mkt.updatedAt then paste = nil end
  if paste and localRec then
    return mergeMarketWithLocal(paste, localRec)
  end
  if paste then return paste end
  if localRec and mkt then
    return mergeMarketWithLocal(mkt, localRec)
  end
  if localRec then return localRec end
  return mkt
end

function WC.SearchMarket(query, limit)
  limit = tonumber(limit) or 8
  local q = string.lower(string.gsub(tostring(query or ""), "^%s+", ""):gsub("%s+$", ""))
  if q == "" then return {} end
  local qId = tonumber(q)
  local out = {}
  local ext = rawget(_G, "WowAhMarketData")
  if qId and WC.GetItemData(qId) then
    out[#out + 1] = WC.GetItemData(qId)
    return out
  end
  if type(ext) == "table" then
    for id, raw in pairs(ext) do
      if type(id) == "number" and type(raw) == "string" then
        local sep = string.find(raw, "|", 1, true)
        local name = sep and string.sub(raw, 1, sep - 1) or raw
        if string.find(string.lower(name), q, 1, true) then
          out[#out + 1] = WC.ParseMarketString(id, raw)
          if #out >= limit then break end
        end
      end
    end
  end
  return out
end

local function ageRow(d)
  local txt, stale = WC.AgeText(d.updatedAt)
  return {
    left = "Price Data",
    right = stale and ("STALE - " .. txt) or txt,
    lr = 0.72, lg = 0.78, lb = 0.88,
    rr = stale and 1.00 or 0.62, rg = stale and 0.36 or 0.62, rb = stale and 0.32 or 0.66,
  }
end

function WC.TooltipRows(itemId, tzOverride)
  local d = WC.GetItemData(itemId)
  if not d then return nil end
  local z = WC.ZoneFor(d.minPrice, d.med7d, d.signal)
  if (not d.med7d or d.med7d <= 0) and d.minPrice and d.minPrice > 0 then
    return {
      {
        left = "WowAh Min",
        right = WC.FormatMoneyColored(d.minPrice) .. " (low history)",
        lr = 0.72, lg = 0.78, lb = 0.88,
        rr = 0.58, rg = 0.77, rb = 0.99,
      },
      ageRow(d),
    }
  end
  local deltaTxt = ""
  if d.med7d and d.med7d > 0 and d.minPrice and d.minPrice > 0 then
    local pct = math.floor(((d.minPrice - d.med7d) / d.med7d) * 1000 + 0.5) / 10
    deltaTxt = string.format(" (%s%.1f%%)", pct > 0 and "+" or "", pct)
  end
  local rows = {
    {
      left = "WowAh 7d Med",
      right = WC.FormatMoneyColored(d.med7d) .. deltaTxt,
      lr = 0.72, lg = 0.78, lb = 0.88,
      rr = 0.95, rg = 0.95, rb = 0.96,
    },
    {
      left = "Signal",
      right = z.label,
      lr = 0.72, lg = 0.78, lb = 0.88,
      rr = z.r, rg = z.g, rb = z.b,
    },
  }
  if d.bestBuy and d.bestBuy ~= "-" and d.bestSell and d.bestSell ~= "-" then
    rows[#rows + 1] = {
      left = "Buy / Sell (Local)",
      right = string.format("%s / %s", WC.ShiftWindow(d.bestBuy, tzOverride), WC.ShiftWindow(d.bestSell, tzOverride)),
      lr = 0.72, lg = 0.78, lb = 0.88,
      rr = 0.82, rg = 0.86, rb = 0.94,
    }
  end
  rows[#rows + 1] = ageRow(d)
  return rows
end

function WC.TooltipLines(itemId, tzOverride)
  local d = WC.GetItemData(itemId)
  if not d then return nil end
  local z = WC.ZoneFor(d.minPrice, d.med7d, d.signal)
  local line1
  if (not d.med7d or d.med7d <= 0) and d.minPrice and d.minPrice > 0 then
    line1 = string.format("WowAh: Min %s (low history)", WC.FormatMoney(d.minPrice))
  else
    local deltaTxt = ""
    if d.med7d and d.med7d > 0 and d.minPrice and d.minPrice > 0 then
      local pct = math.floor(((d.minPrice - d.med7d) / d.med7d) * 1000 + 0.5) / 10
      deltaTxt = string.format(" (%s%.1f%%)", pct > 0 and "+" or "", pct)
    end
    line1 = string.format("WowAh: %s | 7d Med %s%s", z.label, WC.FormatMoney(d.med7d), deltaTxt)
  end
  local line2 = nil
  if d.bestBuy and d.bestBuy ~= "-" and d.bestSell and d.bestSell ~= "-" then
    line2 = string.format("Best Buy %s | Best Sell %s (Local)", WC.ShiftWindow(d.bestBuy, tzOverride), WC.ShiftWindow(d.bestSell, tzOverride))
  end
  return line1, line2, z
end

local tooltipHooked = false
function WC.AttachTooltip()
  if tooltipHooked then return end
  tooltipHooked = true
  local function onTip(tip)
    if not tip or not tip.GetItem then return end
    local _, link = tip:GetItem()
    local itemId = link and tonumber(string.match(link, "item:(%d+)"))
    if not itemId then return end
    local rows = WC.TooltipRows(itemId)
    if rows and tip.AddDoubleLine then
      for _, row in ipairs(rows) do
        tip:AddDoubleLine(row.left, row.right, row.lr, row.lg, row.lb, row.rr, row.rg, row.rb)
      end
      return
    end
    local l1, l2, z = WC.TooltipLines(itemId)
    if not l1 then return end
    tip:AddLine(l1, z.r, z.g, z.b)
    if l2 then tip:AddLine(l2, 0.72, 0.78, 0.88) end
  end
  local GT = rawget(_G, "GameTooltip")
  if GT and GT.HookScript then
    pcall(GT.HookScript, GT, "OnTooltipSetItem", onTip)
  end
  local TDP = rawget(_G, "TooltipDataProcessor")
  if TDP and TDP.AddTooltipPostCall and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item then
    pcall(TDP.AddTooltipPostCall, Enum.TooltipDataType.Item, onTip)
  end
end

local HOUSE_SHORT = {
  [110] = "PvP A",
  [113] = "PvP H",
  [111] = "Norm A",
  [114] = "Norm H",
}

local function setBoxBackdrop(f, active)
  if not f or not f.SetBackdrop then return end
  f:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Buttons\\WHITE8X8",
    edgeSize = 1,
  })
  if active then
    f:SetBackdropColor(0.23, 0.18, 0.08, 1)
    f:SetBackdropBorderColor(0.54, 0.44, 0.20, 1)
  else
    f:SetBackdropColor(0.11, 0.11, 0.15, 1)
    f:SetBackdropBorderColor(0.24, 0.25, 0.30, 1)
  end
end

function WC.CreatePanel(parent, onSelectItem)
  local panel = CreateFrame("Frame", nil, parent)
  panel:SetPoint("TOPLEFT", parent, "TOPLEFT", 16, -84)
  panel:SetSize(608, 332)
  panel:Hide()

  local searchEdit = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  searchEdit:SetSize(162, 20)
  searchEdit:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, 0)
  searchEdit:SetAutoFocus(false)

  local findBtn = CreateFrame("Button", nil, panel, BackdropTemplateMixin and "BackdropTemplate" or nil)
  findBtn:SetSize(46, 22)
  findBtn:SetPoint("LEFT", searchEdit, "RIGHT", 4, 0)
  setBoxBackdrop(findBtn, false)
  local findFs = findBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  findFs:SetPoint("CENTER", 0, 0)
  findFs:SetText("Find")

  local favsBtn = CreateFrame("Button", nil, panel, BackdropTemplateMixin and "BackdropTemplate" or nil)
  favsBtn:SetSize(48, 22)
  favsBtn:SetPoint("LEFT", findBtn, "RIGHT", 4, 0)
  setBoxBackdrop(favsBtn, false)
  local favsFs = favsBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  favsFs:SetPoint("CENTER", 0, 0)
  favsFs:SetText("Favs")

  local houseBtns = {}
  local function refreshHouseBtns()
    for _, hid in ipairs(WC.HOUSE_ORDER) do
      local hb = houseBtns[hid]
      if hb and hb._fs then
        local active = (WC.activeHouse == hid)
        setBoxBackdrop(hb, active)
        if active then
          hb._fs:SetTextColor(1.00, 0.82, 0.18)
        else
          hb._fs:SetTextColor(0.75, 0.78, 0.84)
        end
      end
    end
  end
  for idx, hid in ipairs(WC.HOUSE_ORDER) do
    local hb = CreateFrame("Button", nil, panel, BackdropTemplateMixin and "BackdropTemplate" or nil)
    hb:SetSize(52, 22)
    hb:SetPoint("LEFT", favsBtn, "RIGHT", 8 + (idx - 1) * 56, 0)
    local hfs = hb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    hfs:SetPoint("CENTER", 0, 0)
    hfs:SetText(HOUSE_SHORT[hid] or tostring(hid))
    hb._fs = hfs
    hb:SetScript("OnClick", function()
      WC.SetHouse(hid)
      refreshHouseBtns()
      if panel._lastItemId then
        panel:Render(panel._lastItemId)
      else
        sub:SetText("Switched to " .. tostring(WC.HOUSES[hid] or ("House " .. hid)))
      end
    end)
    houseBtns[hid] = hb
  end
  refreshHouseBtns()

  local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -30)
  title:SetWidth(380)
  title:SetText("Search any item above or hover items for MarketData tooltips")

  local pinBtn = CreateFrame("Button", nil, panel, BackdropTemplateMixin and "BackdropTemplate" or nil)
  pinBtn:SetSize(72, 20)
  pinBtn:SetPoint("TOPRIGHT", panel, "TOPRIGHT", 0, -28)
  setBoxBackdrop(pinBtn, false)
  local pinFs = pinBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  pinFs:SetPoint("CENTER", 0, 0)
  pinFs:SetText("[*] Pin")
  pinBtn:Hide()

  local badge = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  badge:SetPoint("RIGHT", pinBtn, "LEFT", -8, 0)
  badge:SetWidth(140)
  badge:SetJustifyH("RIGHT")
  badge:SetText("")

  local function refreshPinBtn(itemId, itemName)
    if not itemId then
      pinBtn:Hide()
      return
    end
    local pinned = WC.IsFavorite(itemId)
    setBoxBackdrop(pinBtn, pinned)
    if pinned then
      pinFs:SetText("[*] Pinned")
      pinFs:SetTextColor(1.00, 0.82, 0.18)
    else
      pinFs:SetText("[*] Pin")
      pinFs:SetTextColor(0.75, 0.78, 0.84)
    end
    pinBtn:SetScript("OnClick", function()
      WC.ToggleFavorite(itemId, itemName)
      refreshPinBtn(itemId, itemName)
    end)
    pinBtn:Show()
  end

  local sub = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  sub:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -50)
  sub:SetText("14-day price curve, 7-day median line, and 3-hour buy/sell bars.")

  -- Price curve box (taller now that T2 header is hidden on Chart tab)
  local canvas = CreateFrame("Frame", nil, panel)
  canvas:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -70)
  canvas:SetSize(608, 156)
  local canvasBg = canvas:CreateTexture(nil, "BACKGROUND")
  canvasBg:SetAllPoints(canvas)
  canvasBg:SetColorTexture(0.10, 0.11, 0.14, 1)

  local yMaxLbl = canvas:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  yMaxLbl:SetPoint("TOPLEFT", canvas, "TOPLEFT", 6, -4)
  yMaxLbl:SetText("")

  local yMedLbl = canvas:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  yMedLbl:SetPoint("LEFT", canvas, "LEFT", 6, 0)
  yMedLbl:SetTextColor(0.96, 0.72, 0.24)
  yMedLbl:SetText("")

  local yMinLbl = canvas:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  yMinLbl:SetPoint("BOTTOMLEFT", canvas, "BOTTOMLEFT", 6, 4)
  yMinLbl:SetText("")

  local xLeftLbl = canvas:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  xLeftLbl:SetPoint("BOTTOMLEFT", canvas, "BOTTOMLEFT", 78, 3)
  xLeftLbl:SetText("14d ago")

  local xRightLbl = canvas:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  xRightLbl:SetPoint("BOTTOMRIGHT", canvas, "BOTTOMRIGHT", -6, 3)
  xRightLbl:SetText("Today")

  -- Autocomplete dropdown (up to 6 clickable suggestions)
  local acFrame = CreateFrame("Frame", nil, panel, BackdropTemplateMixin and "BackdropTemplate" or nil)
  if acFrame.SetFrameStrata then acFrame:SetFrameStrata("DIALOG") end
  acFrame:SetPoint("TOPLEFT", searchEdit, "BOTTOMLEFT", -4, -2)
  acFrame:SetSize(268, 124)
  setBoxBackdrop(acFrame, false)
  acFrame:Hide()
  local acRows = {}
  for i = 1, 6 do
    local row = CreateFrame("Button", nil, acFrame)
    row:SetSize(260, 19)
    row:SetPoint("TOPLEFT", acFrame, "TOPLEFT", 4, -4 - (i - 1) * 19)
    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(row)
    hl:SetColorTexture(1, 1, 1, 0.10)
    local nTxt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    nTxt:SetPoint("LEFT", row, "LEFT", 4, 0)
    nTxt:SetWidth(178)
    nTxt:SetJustifyH("LEFT")
    local pTxt = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    pTxt:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    pTxt:SetJustifyH("RIGHT")
    row._name = nTxt
    row._price = pTxt
    row:Hide()
    acRows[i] = row
  end

  local function pickItem(itemId)
    acFrame:Hide()
    searchEdit:ClearFocus()
    if onSelectItem then onSelectItem(itemId) else panel:Render(itemId) end
  end

  local function doSearch()
    local res = WC.SearchMarket(searchEdit:GetText(), 1)
    if res and res[1] then
      pickItem(res[1].itemId)
    else
      acFrame:Hide()
      sub:SetText("No item match in MarketData for: " .. tostring(searchEdit:GetText() or ""))
    end
  end
  findBtn:SetScript("OnClick", doSearch)
  favsBtn:SetScript("OnClick", function()
    acFrame:Hide()
    searchEdit:SetText("")
    searchEdit:ClearFocus()
    if onSelectItem then onSelectItem(nil) else panel:Render(nil) end
  end)
  searchEdit:SetScript("OnEnterPressed", doSearch)
  searchEdit:SetScript("OnEscapePressed", function(self)
    acFrame:Hide()
    self:ClearFocus()
  end)
  searchEdit:SetScript("OnTextChanged", function(self)
    local txt = tostring(self:GetText() or "")
    local clean = string.gsub(txt, "^%s+", ""):gsub("%s+$", "")
    if clean == "" then
      acFrame:Hide()
      if self.HasFocus and self:HasFocus() then
        if onSelectItem then onSelectItem(nil) else panel:Render(nil) end
      end
      return
    end
    if #clean < 2 then
      acFrame:Hide()
      return
    end
    local matches = WC.SearchMarket(clean, 6)
    if not matches or #matches == 0 then
      acFrame:Hide()
      return
    end
    acFrame:SetHeight(8 + (#matches * 19))
    for i = 1, 6 do
      local m = matches[i]
      local row = acRows[i]
      if m then
        row._name:SetText(m.name or ("Item #" .. tostring(m.itemId)))
        row._price:SetText(WC.FormatMoney(m.minPrice))
        row:SetScript("OnClick", function() pickItem(m.itemId) end)
        row:Show()
      else
        row:Hide()
      end
    end
    acFrame:Show()
  end)

  local medLine = canvas:CreateTexture(nil, "ARTWORK")
  medLine:SetColorTexture(0.96, 0.72, 0.24, 0.65)
  medLine:SetSize(526, 1)
  medLine:Hide()

  local dots = {}
  local lines = {}
  for i = 1, 14 do
    local dot = canvas:CreateTexture(nil, "OVERLAY")
    dot:SetSize(5, 5)
    dot:SetColorTexture(0.56, 0.89, 0.64, 1)
    dot:Hide()
    dots[i] = dot
    if i > 1 and canvas.CreateLine then
      local ln = canvas:CreateLine(nil, "ARTWORK")
      ln:SetThickness(2)
      ln:SetColorTexture(0.56, 0.89, 0.64, 0.9)
      ln:Hide()
      lines[i] = ln
    end
  end

  -- 8 x 3-hour intraday bars
  local barsLbl = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  barsLbl:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -238)
  barsLbl:SetText("3-Hour Price Blocks (Local Time | Green = Best Buy, Blue = Best Sell)")

  local ageLbl = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  ageLbl:SetPoint("TOPRIGHT", panel, "TOPRIGHT", 0, -238)
  ageLbl:SetText("")

  local bars = {}
  for i = 1, 8 do
    local bw = 70
    local x = (i - 1) * 76
    local bg = panel:CreateTexture(nil, "BACKGROUND")
    bg:SetPoint("TOPLEFT", panel, "TOPLEFT", x, -256)
    bg:SetSize(bw, 54)
    bg:SetColorTexture(0.11, 0.12, 0.15, 1)

    local fill = panel:CreateTexture(nil, "ARTWORK")
    fill:SetPoint("BOTTOMLEFT", bg, "BOTTOMLEFT", 4, 2)
    fill:SetSize(bw - 8, 4)
    fill:SetColorTexture(0.45, 0.52, 0.65, 0.8)
    fill:Hide()

    local lbl = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    lbl:SetPoint("TOP", bg, "BOTTOM", 0, -3)
    lbl:SetWidth(72)
    lbl:SetJustifyH("CENTER")
    lbl:SetText(WC.ShiftWindow(TRAMOS[i], nil, false))
    bars[i] = { fill = fill, lbl = lbl }
  end

  local quickBtns = {}
  for idx = 1, 4 do
    local col = (idx - 1) % 2
    local row = math.floor((idx - 1) / 2)
    local qb = CreateFrame("Button", nil, canvas, BackdropTemplateMixin and "BackdropTemplate" or nil)
    qb:SetSize(210, 26)
    qb:SetPoint("TOPLEFT", canvas, "TOPLEFT", 90 + col * 224, -44 - row * 34)
    setBoxBackdrop(qb, false)
    local qfs = qb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    qfs:SetPoint("CENTER", 0, 0)
    qfs:SetText("")
    qb._fs = qfs
    qb:Hide()
    quickBtns[idx] = qb
  end

  function panel:Render(itemId)
    panel._lastItemId = itemId
    WC.activeHouse = WC.activeHouse or 110
    refreshHouseBtns()
    local d = WC.GetItemData(itemId)
    if not d then
      title:SetText("Market Chart & 3-Hour Windows")
      ageLbl:SetText("")
      badge:SetText("")
      refreshPinBtn(nil)
      sub:SetText("Search any item above or Shift-Click an item link to inspect 14-day prices & 3-hour sell windows.")
      medLine:Hide()
      yMaxLbl:SetText("")
      yMedLbl:SetText("")
      yMinLbl:SetText("")
      xLeftLbl:Hide()
      xRightLbl:Hide()
      for i = 1, 14 do
        dots[i]:Hide()
        if lines[i] then lines[i]:Hide() end
      end
      for i = 1, 8 do bars[i].fill:Hide() end
      local picks = WC.GetQuickPicks()
      for idx, qb in ipairs(quickBtns) do
        local qp = picks[idx]
        if qp then
          qb._fs:SetText(qp.label)
          qb:SetScript("OnClick", function() pickItem(qp.id) end)
          qb:Show()
        else
          qb:Hide()
        end
      end
      return
    end
    for _, qb in ipairs(quickBtns) do qb:Hide() end
    refreshPinBtn(d.itemId, d.name)
    xLeftLbl:Show()
    xRightLbl:Show()

    local z = WC.ZoneFor(d.minPrice, d.med7d, d.signal)
    title:SetText(d.name .. " (#" .. d.itemId .. ")")
    badge:SetText(z.label)
    badge:SetTextColor(z.r, z.g, z.b)
    local ageTxt, ageStale = WC.AgeText(d.updatedAt)
    ageLbl:SetText(ageStale and ("STALE: " .. ageTxt) or ("Prices: " .. ageTxt))
    if ageStale then ageLbl:SetTextColor(1.00, 0.36, 0.32) else ageLbl:SetTextColor(0.62, 0.62, 0.66) end
    sub:SetText(string.format(
      "Min: %s  |  7d Med: %s  |  Buy: %s  |  Sell: %s (Local)",
      WC.FormatMoney(d.minPrice),
      WC.FormatMoney(d.med7d),
      WC.ShiftWindow(d.bestBuy or "-", nil, false),
      WC.ShiftWindow(d.bestSell or "-", nil, false)
    ))

    local pts = d.prices or {}
    local minP, maxP = math.huge, 0
    for _, v in ipairs(pts) do
      if v > 0 then
        if v < minP then minP = v end
        if v > maxP then maxP = v end
      end
    end
    if d.med7d and d.med7d > 0 then
      if d.med7d < minP then minP = d.med7d end
      if d.med7d > maxP then maxP = d.med7d end
    end
    if maxP <= 0 or minP == math.huge then minP, maxP = 0, 1 end
    local span = math.max(1, maxP - minP)

    yMaxLbl:SetText(WC.FormatMoney(maxP))
    yMinLbl:SetText(WC.FormatMoney(minP))
    if d.med7d and d.med7d > 0 then
      local my = 18 + ((d.med7d - minP) / span) * 124
      medLine:ClearAllPoints()
      medLine:SetPoint("BOTTOMLEFT", canvas, "BOTTOMLEFT", 76, my)
      medLine:Show()
      yMedLbl:SetText("Med " .. WC.FormatMoney(d.med7d))
      yMedLbl:Show()
    else
      medLine:Hide()
      yMedLbl:Hide()
    end

    local prevX, prevY
    local nPts = math.min(14, #pts)
    xLeftLbl:SetText(nPts > 1 and ((nPts - 1) .. "d ago") or "")
    for i = 1, 14 do
      if i <= nPts and pts[i] > 0 then
        local x = 80 + ((i - 1) / math.max(1, nPts - 1)) * 518
        local y = 18 + ((pts[i] - minP) / span) * 124
        dots[i]:ClearAllPoints()
        dots[i]:SetPoint("CENTER", canvas, "BOTTOMLEFT", x, y)
        dots[i]:SetColorTexture(z.r, z.g, z.b, 1)
        dots[i]:Show()
        if lines[i] and prevX then
          lines[i]:SetStartPoint("BOTTOMLEFT", canvas, prevX, prevY)
          lines[i]:SetEndPoint("BOTTOMLEFT", canvas, x, y)
          lines[i]:SetColorTexture(z.r, z.g, z.b, 0.9)
          lines[i]:Show()
        elseif lines[i] then
          lines[i]:Hide()
        end
        prevX, prevY = x, y
      else
        dots[i]:Hide()
        if lines[i] then lines[i]:Hide() end
      end
    end

    local blk = d.blocks or {}
    local maxB = 1
    for i = 1, 8 do
      local v = tonumber(blk[i]) or 0
      if v > maxB then maxB = v end
    end
    for i = 1, 8 do
      local v = tonumber(blk[i]) or 0
      if v > 0 then
        local h = math.max(4, math.floor((v / maxB) * 50))
        bars[i].fill:SetHeight(h)
        if TRAMOS[i] == d.bestBuy then
          bars[i].fill:SetColorTexture(0.56, 0.89, 0.64, 1)
        elseif TRAMOS[i] == d.bestSell then
          bars[i].fill:SetColorTexture(0.30, 0.55, 0.95, 1)
        else
          bars[i].fill:SetColorTexture(0.45, 0.52, 0.65, 0.75)
        end
        bars[i].fill:Show()
      else
        bars[i].fill:Hide()
      end
    end
  end

  return panel
end
