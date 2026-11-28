-- Resolve item placeholders only while formatting labels. Stored history and
-- auction requests continue to use their original item keys.
local waiting, requested, failed = {}, {}, {}
-- A recycled row can wait for several names. Keep both directions so a reply
-- visits just its subscribers and rebinding a row removes every old subscription.
local subscribers = {}
local function forget(label)
  local state = waiting[label]
  if not state then return end
  for id in pairs(state.ids) do
    local group = subscribers[id]
    if group then
      group[label] = nil
      if not next(group) then subscribers[id] = nil end
    end
  end
  waiting[label] = nil
end
-- Replication supplies localized names even when the client item cache is cold.
-- Store only unambiguous base names; random-suffix gear shares a base ID.
local function savedNames()
  local db = ForeverMarketDB
  if not db then return end
  local locale = GetLocale and GetLocale() or 'enUS'
  db.itemNamesByLocale = db.itemNamesByLocale or {}
  db.itemNamesByLocale[locale] = db.itemNamesByLocale[locale] or {}
  return db.itemNamesByLocale[locale]
end
function ForeverMarketRememberAuctionName(id, name)
  if id == 82800 or type(name) ~= 'string' or name == '' then return end
  local canonical = C_Item.GetItemNameByID(id)
  if not canonical then
    local _, _, _, equip
    if C_Item.GetItemInfoInstant then _, _, _, equip = C_Item.GetItemInfoInstant(id) end
    if equip ~= '' and equip ~= 'INVTYPE_AMMO' then return end
  end
  local cache = savedNames()
  if cache then cache[id] = canonical or name end
end
function ForeverMarketItemName(id)
  if not id then return end
  local name = C_Item.GetItemNameByID(id)
  if name and name ~= '' then return name end
  local cache = savedNames()
  return cache and cache[id]
end
-- Only visible unresolved labels need the full item-info lookup.
local function visibleName(id)
  local name = ForeverMarketItemName(id)
  if name then return name end
  if C_Item.GetItemInfo then name = C_Item.GetItemInfo(id) end
  if name and name ~= '' then
    local cache = savedNames()
    if cache then cache[id] = name end
    return name
  end
end
local listener
local pattern = '%f[%a][Ii]tem #?(%d+)%f[%D]'

function ForeverMarketSetItemText(label, source)
  forget(label)
  if type(source) ~= 'string' or not source:find(pattern) then
    label:SetText(source)
    return
  end
  local missing = {}
  local display = source:gsub(pattern, function(key)
    local id = tonumber(key)
    local name = visibleName(id)
    if name and name ~= '' then return name end
    if failed[id] and GetTime() < failed[id] then return 'Unknown item ('..key..')' end
    missing[id] = true
    return 'Loading item name...'
  end)
  label:SetText(display)
  if not next(missing) then return end
  waiting[label] = {source=source, display=display, ids=missing}
  for id in pairs(missing) do
    subscribers[id] = subscribers[id] or {}
    subscribers[id][label] = waiting[label]
  end
  if not listener then
    listener = CreateFrame('Frame')
    listener:RegisterEvent('GET_ITEM_INFO_RECEIVED')
    pcall(listener.RegisterEvent, listener, 'ITEM_DATA_LOAD_RESULT')
    listener:SetScript('OnEvent', function(_, event, id, success)
      if not requested[id] then return end
      local name = visibleName(id)
      if not name and success ~= false then return end
      requested[id] = nil
      if not name then failed[id] = GetTime()+60 end
      -- Detach the completed group before redrawing. Redraw can subscribe again.
      local redraw = subscribers[id] or {}
      subscribers[id] = nil
      for widget, state in pairs(redraw) do
        if widget:GetText() == state.display then
          ForeverMarketSetItemText(widget, state.source)
        else
          forget(widget)
        end
      end
    end)
  end
  for id in pairs(missing) do
    if not requested[id] or GetTime()-requested[id] >= 30 then
      local started = GetTime()
      requested[id] = started
      if C_Timer and C_Timer.After then
        -- Some clients warm the item cache without delivering the legacy event.
        local function check(final)
          if requested[id] ~= started then return end
          local loaded = visibleName(id)
          if loaded or final then
            listener:GetScript('OnEvent')(listener, nil, id, loaded ~= nil)
          end
        end
        C_Timer.After(1, function() check(false) end)
        C_Timer.After(8, function() check(true) end)
      end
      if C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id)
      else C_Item.GetItemInfo(id) end
    end
  end
end
-- Chat cannot edit a line after printing. Resolve its item names first.
function ForeverMarketPrintItemText(text)
  local line = {}
  function line:GetText() return self.text end
  function line:SetText(value)
    self.text = value
    if not value:find('Loading item name...',1,true) then print(value) end
  end
  ForeverMarketSetItemText(line,text)
end
