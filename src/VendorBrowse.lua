-- Live bargain discovery. A browse row has a starting price but no auction
-- ID. Read the exact key's buyouts before exposing an equipment purchase.
local M,api=ForeverMarketTools,C_AuctionHouse
if not api or not api.SendBrowseQuery or not api.GetBrowseResults or not api.HasFullBrowseResults
    or not api.RequestMoreBrowseResults or not api.SendSearchQuery or not api.GetItemKeyInfo
    or not api.GetNumItemSearchResults or not api.GetItemSearchResultInfo
    or not api.GetNumCommoditySearchResults or not api.GetCommoditySearchResultInfo then return end

local active
function M.liveVendorOpen() return active~=nil and not active.interrupted end
local Search={}
Search.__index=Search
local priceSort={{sortOrder=0,reverseSort=false}}
local buyoutSort={{sortOrder=4,reverseSort=false}}
-- An empty itemClassFilters list includes every class the server supports.
-- Category choices only narrow an explicit focused search.
local scopes={[0]={name='All items'}}
for _,option in ipairs({{2,'Weapons'},{4,'Armor'},{7,'Trade goods'},{0,'Consumables'},
    {1,'Containers'},{9,'Recipes'},{15,'Miscellaneous'},{3,'Gems'},{5,'Reagents'},
    {6,'Ammunition'},{8,'Item enhancements'},{11,'Quivers'},{12,'Quest items'},
    {13,'Keys'},{16,'Glyphs'},{17,'Battle pets'},{19,'Professions'}}) do
  local getName=C_Item.GetItemClassInfo or GetItemClassInfo
  local ok,name
  if getName then ok,name=pcall(getName,option[1]) end
  if not getName or (ok and type(name)=='string' and name~='') then
    scopes[#scopes+1]={classID=option[1],name=name or option[2]}
  end
end
M.vendorScopes=scopes
local function token(k)
  return table.concat({k.itemID,k.itemLevel or 0,k.itemSuffix or 0,k.battlePetSpeciesID or 0},'/')
end
function M.newVendorBrowse(update,focus)
  local self=setmetatable({rows={},display={},seen={},items={},cold={},queue={},head=1,tail=0,scope=scopes[focus or 0],focus=focus,
    pages=0,checks=0,turns=0,started=GetTime(),update=update},Search)
  active=self
  return self
end
function Search:stop()
  if active==self then active=nil end
end
function Search:status()
  if self.cash==0 then return 'No spendable trading cash. Check Set fund in Market Buy.' end
  local first=self.firstBuy and (' / first Buy %.1fs'):format(self.firstBuy) or ''
  local timeouts=self.timeouts and (' / '..self.timeouts..' timed out') or ''
  return ('Live %s / %d pages / %d checked / %d deals%s%s'):format(self.scope.name,self.pages,self.checks,#self.rows,first,timeouts)
end
function Search:remove(k)
  local old=self.display[k]
  if old then
    self.display[k]=nil
    for i,row in ipairs(self.rows) do if row==old then table.remove(self.rows,i);break end end
    self.dirty=true
  end
end
function Search:publish(c,price,qty,value,offer,name)
  local row=self.display[c.token]
  if not row then
    row={id=c.key.itemID,key=c.key,token=c.token};self.display[c.token]=row
    self.rows[#self.rows+1]=row
  end
  if offer and row.offer and row.offer.auctionID==offer.auctionID and row.offer.link==offer.link and row.offer.total==offer.total and row.offer.n==offer.n and row.vendor==value then
    row.offer.at,row.offer.liveUntil=offer.at,offer.liveUntil
    offer=row.offer
  end
  row.price,row.qty,row.vendor,row.name,row.offer=price,qty,value,name or c.name,offer
  row.expires=GetTime()+20
  if offer and not self.firstBuy then self.firstBuy=GetTime()-self.started end
  self.dirty=true
end
function Search:consider(c)
  local id=c.key.itemID
  local pet=(c.key.battlePetSpeciesID or 0)>0
  local itemKey=pet and c.token or id
  local item=self.items[itemKey]
  if not item then
    if pet then
      local info=api.GetItemKeyInfo(c.key)
      if not info then return false end
      item={name=info.itemName,value=M.vendorPrice(info.battlePetLink,c.key),maxStack=1,commodity=false}
    else
      local name,_,_,level,_,_,_,maxStack,_,_,value=C_Item.GetItemInfo(id)
      item={name=name,value=value,level=level,maxStack=maxStack or 1}
    end
    if item.value==nil then return false end
    self.items[itemKey]=item
  end
  if pet and item.value<=0 then self:remove(c.token);return true end
  if c.price>self.cash then self:remove(c.token);return true end
  -- A suffix or scaled item level can change the merchant price of an
  -- individual listing. Its actual link supplies the final value.
  local variant=(c.key.itemSuffix or 0)~=0 or (c.key.itemLevel or 0)>0 and c.key.itemLevel~=item.level
  local possibleLot=item.maxStack>1 and c.quantity>1 and item.value*math.min(item.maxStack,c.quantity)>c.price
  if item.value<=c.price and not variant and not possibleLot then self:remove(c.token);return true end
  if item.commodity==nil then
    local info=api.GetItemKeyInfo(c.key)
    if not info or info.isCommodity==nil then return false end
    item.commodity=info.isCommodity
  end
  if item.commodity and item.value<=c.price then self:remove(c.token);return true end
  c.name,c.vendor,c.commodity=item.name,item.value,item.commodity
  c.queued=true
  self.tail=self.tail+1;self.queue[self.tail]=c
  return true
end
function Search:screenPage()
  local batch=self.batch
  local last=math.min(batch.index+95,#batch.rows)
  local now=GetTime()
  self.cash=ForeverMarketSpendable(true)
  for i=batch.index,last do
    local b=batch.rows[i];local k=b.itemKey
    if k and k.itemID and (b.minPrice or 0)>0 and (b.totalQuantity or 0)>0 then
      local t=token(k);local prev=self.seen[t]
      local shown=self.display[t]
      if batch.present then batch.present[t]=true end
      if shown and b.minPrice>(shown.offer and shown.offer.total or shown.price) then self:remove(t) end
      if not prev or prev.price~=b.minPrice or prev.quantity~=b.totalQuantity or not prev.queued and now-prev.at>=(self.focus and 1 or 8) then
        local c={key=k,token=t,price=b.minPrice,quantity=b.totalQuantity,at=now}
        self.seen[t]=c;self.cold[t]=nil
        if not self:consider(c) then self.cold[t]=c end
      end
    end
  end
  batch.index=last+1
  if last>=#batch.rows then
    -- Focus mode repeatedly replaces one price-sorted page. As soon as a
    -- key leaves that page, retire its old button and any deferred check.
    if batch.present then
      for t in pairs(self.seen) do
        if not batch.present[t] then
          self.seen[t]=nil;self.cold[t]=nil;self:remove(t)
        end
      end
    end
    self.batch=nil
  end
end
function Search:readPage(added,page)
  local all=api.GetBrowseResults() or {}
  local delta=added and type(page)=='table'
  self.batch={rows=delta and page or all,index=added and not delta and self.pageCount+1 or 1,present=self.focus and not added and {}}
  self:screenPage()
  self.pages=self.pages+1
  self.more=not self.focus and not api.HasFullBrowseResults() and #all>self.pageCount
  self.pageCount=#all
  if not self.more then self.nextSweep=GetTime()+1 end
  self.wait=nil;self.dirty=true
end
-- Some AH pages include bids, own auctions and gear with different suffixes.
-- Only an exact, affordable, profitable buyout becomes a ready Buy row.
function Search:readDetail(c,fromCache)
  local id,key=c.key.itemID,c.key
  local q={id=id,key=key,n=1,max=math.huge,direct=true,vendorOnly=true,wholeLot=true,liveBrowse=true,at=GetTime()}
  local full,request,count,found,loading
  if c.commodity then
    count=api.GetNumCommoditySearchResults(id)
    local price,qty
    for i=1,count do
      local v=api.GetCommoditySearchResultInfo(id,i)
      local n=v and (v.quantity or 0)-(v.numOwnerItems or 0) or 0
      if n>0 and (v.unitPrice or 0)>0 and (not price or v.unitPrice<=price) then
        if price~=v.unitPrice then qty=0 end
        price,qty=v.unitPrice,qty+n
      end
    end
    if price and price<c.vendor and not M.vendorLimit(q,price) then
      self:publish(c,price,qty,c.vendor);found=true
    end
    full=api.HasFullCommoditySearchResults;request=api.RequestMoreCommoditySearchResults
  else
    local r,link,value,cold=M.materialOffer(key,q)
    loading=cold
    if r then
      q.n=r.quantity or 1
      q.auctionID,q.link,q.total,q.vendorValue=r.auctionID,link,r.buyoutAmount,value
      q.liveUntil=q.at+20
      self:publish(c,math.ceil(q.total/q.n),q.n,value,q,link);found=true
    end
    count=api.GetNumItemSearchResults(key)
    full=api.HasFullItemSearchResults;request=api.RequestMoreItemSearchResults
  end
  local arg=c.commodity and id or key
  if not fromCache and not found and full and not full(arg) and request and c.count~=count then
    c.count=count;self.moreDetail=c
  elseif not found then
    self:remove(c.token)
    if loading then c.waitLink=true;self.cold[c.token]=c end
  end
  if not fromCache then self.wait=nil;self.checks=self.checks+1 end
  self.dirty=true
end
function Search:tick()
  if active~=self then return end
  local now=GetTime()
  if self.batch then self:screenPage() end
  if not self.maintain or now>=self.maintain then
    self.maintain=now+.25
    for i=#self.rows,1,-1 do
      local r=self.rows[i]
      if now>=r.expires and not (M.quote and M.quote.id==r.id) then self:remove(r.token) end
    end
    -- Retry a bounded number of cold keys without holding up warm ones.
    local retry=self.retry or {};self.retry=retry
    if #retry==0 then
      for t in pairs(self.cold) do retry[#retry+1]=t end
    end
    self.cash=ForeverMarketSpendable(true)
    for i=1,math.min(32,#retry) do
      local t=table.remove(retry);local c=self.cold[t]
      if c then
        if now-c.at>20 then self.cold[t]=nil
        elseif c.waitLink then
          self.cold[t]=nil;self:readDetail(c,true)
        elseif self:consider(c) then self.cold[t]=nil end
      end
    end
  end
  if self.dirty then self.dirty=nil;self.update() end
  if M.quote or ForeverMarketTradingFund().pending or self.interrupted or self.hover and now<self.hoverUntil and self.display[self.hover] then return end
  if self.wait then
    if now-self.sent<4 then return end
    self.timeouts=(self.timeouts or 0)+1;self.dirty=true
    if self.wait=='browse' then self.more=false end
    self.wait=nil;self.detail=nil
  end
  if api.IsThrottledMessageSystemReady and not api.IsThrottledMessageSystemReady() then return end
  -- Interleave live detail checks with new pages. Never hold the first
  -- buyable result behind a whole category or start parallel AH requests.
  if self.moreDetail or self.head<=self.tail and (self.turns<4 or self.nextSweep and now<self.nextSweep) then
    local c=self.moreDetail
    local more=c~=nil
    if c then self.moreDetail=nil
    else
      c=self.queue[self.head];self.queue[self.head]=nil;self.head=self.head+1
      if self.seen[c.token]~=c then return end
      c.queued=nil
    end
    self.turns=self.turns+1;self.detail=c;self.wait='detail';self.sent=now
    local ok
    if more then
      if c.commodity then ok=pcall(api.RequestMoreCommoditySearchResults,c.key.itemID)
      else ok=pcall(api.RequestMoreItemSearchResults,c.key) end
    else ok=pcall(api.SendSearchQuery,c.key,c.commodity and priceSort or buyoutSort,true) end
    if not ok then self.wait=nil;self.detail=nil end
    return
  end
  if self.batch or self.nextSweep and now<self.nextSweep then return end
  self.nextSweep=nil;self.turns=0;self.sent=now;self.wait='browse'
  local ok
  if self.more then
    self.more=false;ok=pcall(api.RequestMoreBrowseResults)
  else
    self.pageCount=0
    local class=self.scope.classID
    self.query={searchString='',filters={},sorts=priceSort,itemClassFilters=class and {{classID=class}} or {}}
    ok=pcall(api.SendBrowseQuery,self.query)
  end
  if not ok then self.wait=nil;self.nextSweep=now+1 end
end

local events=CreateFrame('Frame')
for _,ev in ipairs({'AUCTION_HOUSE_CLOSED','AUCTION_HOUSE_BROWSE_FAILURE','AUCTION_HOUSE_BROWSE_RESULTS_UPDATED','AUCTION_HOUSE_BROWSE_RESULTS_ADDED',
  'ITEM_SEARCH_RESULTS_UPDATED','ITEM_SEARCH_RESULTS_ADDED','COMMODITY_SEARCH_RESULTS_UPDATED','COMMODITY_SEARCH_RESULTS_ADDED'}) do pcall(events.RegisterEvent,events,ev) end
events:SetScript('OnEvent',function(_,ev,arg)
  local s=active
  if not s or s.interrupted then return end
  if ev=='AUCTION_HOUSE_CLOSED' then s:stop();return end
  if s.wait=='browse' then
    if ev=='AUCTION_HOUSE_BROWSE_RESULTS_UPDATED' or ev=='AUCTION_HOUSE_BROWSE_RESULTS_ADDED' then
      s:readPage(ev=='AUCTION_HOUSE_BROWSE_RESULTS_ADDED',arg)
    elseif ev=='AUCTION_HOUSE_BROWSE_FAILURE' then s.wait=nil;s.nextSweep=GetTime()+1 end
  elseif s.wait=='detail' then
    local c=s.detail
    local item=ev=='ITEM_SEARCH_RESULTS_UPDATED' or ev=='ITEM_SEARCH_RESULTS_ADDED'
    local commodity=ev=='COMMODITY_SEARCH_RESULTS_UPDATED' or ev=='COMMODITY_SEARCH_RESULTS_ADDED'
    if (item and not c.commodity and arg and token(arg)==c.token) or (commodity and c.commodity and arg==c.key.itemID) then
      s:readDetail(c)
      if s.dirty then s.dirty=nil;s.update() end
    end
  end
end)
-- Browse results are shared with Blizzard and other addons. Yield ownership
-- when a different query replaces ours; Search starts a fresh live sweep.
local function interrupt()
  if active then active.interrupted=true;active.wait=nil;active.update() end
end
if hooksecurefunc then
  hooksecurefunc(api,'SendBrowseQuery',function(query)if active and query~=active.query then interrupt() end end)
  if api.SearchForItemKeys then hooksecurefunc(api,'SearchForItemKeys',interrupt) end
end
