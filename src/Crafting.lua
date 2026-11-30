local M=ForeverMarketTools
local function linkID(link,kind)
  return link and tonumber(link:match((kind or 'item')..':(%d+)'))
end
local function save(r)
  if r.name and r.key then M.account().recipes[r.key]=r end
end
local function reagent(r,id,n)
  if not id or not n or n<1 then r.issue='Reagent data incomplete';return end
  r.materials[id]=(r.materials[id] or 0)+n
end
function M.capture(craftWindow)
  local a=C_TradeSkillUI
  if a and ((a.IsTradeSkillLinked and a.IsTradeSkillLinked()) or (a.IsTradeSkillGuild and a.IsTradeSkillGuild())) then return end
  local enumerate=a and (a.GetAllRecipeIDs or (not GetNumTradeSkills and a.GetFilteredRecipeIDs))
  local ids=enumerate and enumerate()
  if ids and #ids>0 and a.GetRecipeSchematic and a.GetRecipeInfo then
    for _,id in ipairs(ids) do
      local info=a.GetRecipeInfo(id)
      if info and info.learned then
        local s=a.GetRecipeSchematic(id,false)
        if s then
          local cd=a.GetRecipeCooldown and a.GetRecipeCooldown(id)
          local r={key='s'..id,spell=id,name=info.name or s.name,output=s.outputItemID,
            yield=s.quantityMin or 1,maxYield=s.quantityMax,materials={},ready=time()+(cd or 0)}
          for _,slot in ipairs(s.reagentSlotSchematics or {}) do
            if slot.required then
              local opts=slot.reagents or {}
              if #opts>1 and (slot.quantityRequired or 0)>0 and not next(slot.variableQuantities or {}) then
                local choices={}
                for _,o in ipairs(opts) do if o.itemID then choices[#choices+1]=o.itemID end end
                if #choices==0 then r.issue='Required currency / special reagent'
                else r.choices=r.choices or {};r.choices[#r.choices+1]={ids=choices,n=slot.quantityRequired} end
              elseif #opts~=1 then r.issue='Reagent choice required'
              else reagent(r,opts[1].itemID,slot.quantityRequired) end
            end
          end
          save(r)
        end
      elseif info and info.learned==false then
        local key='s'..id;local a=M.account()
        a.recipes[key]=nil;a.build[key]=nil
      end
    end
    M.invalidate();return
  end
  if IsTradeSkillLinked and IsTradeSkillLinked() then return end
  local function api(craft,trade)
    if craftWindow then return craft end
    return trade
  end
  local count=api(GetNumCrafts,GetNumTradeSkills)
  local info=api(GetCraftInfo,GetTradeSkillInfo)
  local output=api(GetCraftItemLink,GetTradeSkillItemLink)
  local size=api(GetCraftNumReagents,GetTradeSkillNumReagents)
  local mat=api(GetCraftReagentItemLink,GetTradeSkillReagentItemLink)
  local details=api(GetCraftReagentInfo,GetTradeSkillReagentInfo)
  local line=api(GetCraftDisplaySkillLine,GetTradeSkillLine)
  if not (count and info and size and mat and details and line) then return end
  local profession=line()
  if not profession or profession=='UNKNOWN' then return end
  for i=1,count() do
    local name,b,c=info(i);local kind=craftWindow and c or b
    if name and kind~='header' and kind~='subheader' and kind~='trivialheader' then
      local spellLink=not craftWindow and GetTradeSkillRecipeLink and GetTradeSkillRecipeLink(i)
      local spell=linkID(spellLink,'enchant') or linkID(spellLink,'spell') or linkID(spellLink,'trade')
      if not spell and C_Spell and C_Spell.GetSpellInfo then
        local si=C_Spell.GetSpellInfo(name);spell=si and si.spellID
      end
      local r={key=spell and 's'..spell or profession..'/'..name,spell=spell,name=name,output=output and linkID(output(i)),materials={},yield=1}
      if not craftWindow and GetTradeSkillNumMade then r.yield,r.maxYield=GetTradeSkillNumMade(i) end
      local cd=not craftWindow and GetTradeSkillCooldown and GetTradeSkillCooldown(i)
      r.ready=time()+(cd or 0)
      for j=1,size(i) do reagent(r,linkID(mat(i,j)),select(3,details(i,j))) end
      save(r)
    end
  end
  M.invalidate()
end
function M.inputs(r,batches)
  local used,selection={},{}
  for id,n in pairs(r.materials) do used[id]=n end
  local a=M.account();local chosen=a.selections and a.selections[r.key] or {}
  for i,slot in ipairs(r.choices or {}) do
    local best,price
    for _,id in ipairs(slot.ids) do
      local cost=M.craftCost(id,((used[id] or 0)+slot.n)*batches)
      if chosen[i]==id then best=id;break end
      if cost and (not price or cost<price) then best=id;price=cost end
    end
    if not best then return nil end
    selection[i]=best;used[best]=(used[best] or 0)+slot.n
  end
  return used,selection
end
local function requirements(r,batches,need)
  for id,n in pairs(M.inputs(r,batches) or {}) do need[id]=(need[id] or 0)+n*batches end
end
function M.materials()
  local a=M.account();local quantities={}
  for key,n in pairs(a.build) do
    if a.recipes[key] then requirements(a.recipes[key],n,quantities) end
  end
  if M.restockList then for id,r in pairs(M.restockList()) do quantities[id]=(quantities[id] or 0)+r.keep end end
  return quantities
end
function M.missing(id,n)
  local orders=ForeverMarketTradingFund and ForeverMarketTradingFund().itemOrders
  local pending=0
  for _,o in pairs(orders or {}) do if o.craft and o.id==id then pending=pending+o.n end end
  local need=math.max(0,n-M.bagCount(id)-(M.account().transit[id] or 0)-pending)
  if M.account().useTransfers and M.transferPlan then local _,buy=M.transferPlan(id,need);return buy end
  return need
end
local waitingOutputs={}
function M.craftOutputLoaded(id)
  if waitingOutputs[id] then waitingOutputs[id]=nil;return true end
end
function M.estimate(r,batches)
  if r.issue then return nil,r.issue end
  if not r.output then return nil,'Service / no auctionable output' end
  local inputs=M.inputs(r,batches)
  if not inputs then return nil,'Need reagent choice prices' end
  if not next(inputs) or not r.yield or r.yield<=0 then return nil,'Incomplete recipe' end
  if (r.ready or 0)>time() then return nil,'On cooldown' end
  local name,_,_,_,_,_,_,stack,_,_,_,_,_,bind=C_Item.GetItemInfo(r.output)
  if not name or bind==nil then
    if not waitingOutputs[r.output] or GetTime()-waitingOutputs[r.output]>=10 then
      waitingOutputs[r.output]=GetTime()
      if C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(r.output) end
    end
    return nil,'Loading output item'
  end
  if bind==1 or bind==4 or bind==7 or bind==8 or bind==9 then return nil,'Bound output' end
  local post,at=M.prices(r.output)
  if not post then return nil,'Output price unknown' end
  local cash,all,opportunity,estimated=0,0,0,false
  for id,per in pairs(inputs) do
    local n=per*batches
    local cost,saved=M.craftCost(id,n)
    local missing=M.missing(id,n)
    local buy,savedBuy=M.craftCost(id,missing)
    estimated=estimated or saved or savedBuy
    if not cost or not buy then return nil,'Need material prices / supply' end
    cash=cash+buy;all=all+cost
    if n>missing then
      local p=M.prices(id)
      if not p then return nil,'Owned material value unknown' end
      local vendor=select(11,C_Item.GetItemInfo(id)) or 0
      local held=n-missing
      opportunity=opportunity+math.max(vendor*held,ForeverMarketSaleNet(p*held)-ForeverMarketDepositLoss(held))
    end
  end
  local units=r.yield*batches
  stack=math.max(1,stack or 1)
  local net=math.floor(units/stack)*ForeverMarketSaleNet(post*stack)+ForeverMarketSaleNet(post*(units%stack))-ForeverMarketDepositLoss(units)
  return {estimated=estimated,cash=cash,all=all,net=net,post=post,profit=net-all,extra=net-cash-opportunity,units=units,at=at}
end
local reserve,expires,unpriced
function M.invalidate() reserve=nil end
function M.reserve()
  if reserve and GetTime()<expires then return reserve,unpriced end
  local cost,unknown=0,0
  for id,n in pairs(M.materials()) do
    local price=M.cost(id,M.missing(id,n))
    -- Reserve priced materials only. A missing quote is not a claim on the whole wallet.
    if price then cost=cost+price else unknown=unknown+1 end
  end
  reserve,unpriced=cost,unknown;expires=GetTime()+1;return cost,unknown
end
function M.restockContext()
  local ctx={stock={},queued={},needs=M.materials(),budget=ForeverMarketSpendable and ForeverMarketSpendable(true) or GetMoney()}
  local api=C_AuctionHouse
  for i=1,api.GetNumOwnedAuctions() do
    local a=api.GetOwnedAuctionInfo(i)
    if a and a.itemKey and a.status==0 then local id=a.itemKey.itemID;ctx.stock[id]=(ctx.stock[id] or 0)+(a.quantity or 1) end
  end
  local account=M.account()
  for key,n in pairs(account.build) do
    local r=account.recipes[key]
    if r and r.output then ctx.queued[r.output]=(ctx.queued[r.output] or 0)+n*(r.yield or 1) end
  end
  for id,n in pairs(ctx.needs) do ctx.budget=ctx.budget-(M.cost(id,M.missing(id,n)) or math.huge) end
  return ctx
end
function M.restockCraft(r,ctx)
  if not r.output then return 0,'No auctionable output' end
  local name=C_Item.GetItemNameByID(r.output)
  local sales=M.saleCount and M.saleCount(name) or 0
  local stock=M.bagCount(r.output)+(ctx.stock[r.output] or 0)+(ctx.queued[r.output] or 0)
  local group=M.group and M.group(r.output)
  local needed=math.max(0,(group and group.craftStock or math.ceil(sales*3/7))-stock)
  local hi=math.min(999-(M.account().build[r.key] or 0),math.floor(needed/(r.yield or 1)))
  local lo,reason=0,sales==0 and 'No paid sales in 7 days' or 'Stock covers three days'
  while lo<hi do
    local n=math.ceil((lo+hi)/2)
    local e,why=M.estimate(r,n)
    local ok=e and e.extra>0 and e.profit>0
    if ok then
      local cash=0
      for id,per in pairs(M.inputs(r,n)) do
        local existing=ctx.needs[id] or 0
        local total=M.cost(id,M.missing(id,existing+n*per))
        local reserved=M.cost(id,M.missing(id,existing))
        cash=cash+(total and reserved and total-reserved or math.huge)
      end
      local finished=M.cost(r.output,e.units)
      if cash>ctx.budget then ok=false;why='Budget or reagent supply'
      elseif finished and finished<e.net-e.extra then ok=false;why='Cheaper to buy finished' end
    end
    if ok then lo=n else hi=n-1;reason=why or 'Materials pay better' end
  end
  if group and group.minBatch and lo*(r.yield or 1)<group.minBatch then return 0,'Below craft restock minimum' end
  return lo,lo>0 and (sales..' sold / 7d; '..stock..' stocked or queued') or reason
end
function M.queue(key,n)
  if n~=math.floor(n) or n<0 or n>999 then return false end
  local a=M.account()
  if not a.recipes[key] then return false end
  a.selections=a.selections or {}
  if n>0 and not a.build[key] then
    local r=a.recipes[key]
    if r.choices then
      local options,chosen=M.inputs(r,n)
      if not options then return false end
      a.selections[key]=chosen
    end
  elseif n==0 then a.selections[key]=nil end
  a.build[key]=n>0 and n or nil;M.invalidate();return true
end
-- A from-scratch comparison consumes full recipe batches and carries surplus
-- forward across branches. Keep this separate from the AH shopping list.
function M.fromScratch(recipe,batches)
  local byOutput,raw,surplus,path,steps={},{},{},{},{}
  for _,r in pairs(M.account().recipes) do
    if r.output and r.key and not r.issue and (r.ready or 0)<=time() and (r.yield or 0)>0 then
      local prior=byOutput[r.output]
      if not prior or r.key<prior.key then byOutput[r.output]=r end
    end
  end
  local function expand(r,count)
    path[r.output]=true
    local inputs=M.inputs(r,count)
    if not inputs then path[r.output]=nil;return false end
    for id,per in pairs(inputs) do
      local needed=per*count
      local sub=byOutput[id]
      if sub and not path[id] then
        local left=math.min(needed,surplus[id] or 0)
        needed=needed-left;surplus[id]=(surplus[id] or 0)-left
        if needed>0 then
          local crafts=math.ceil(needed/sub.yield)
          if not expand(sub,crafts) then path[r.output]=nil;return false end
          surplus[id]=surplus[id]+crafts*sub.yield-needed
          steps[id]=(steps[id] or 0)+crafts
        end
      else raw[id]=(raw[id] or 0)+needed end
    end
    path[r.output]=nil;return true
  end
  if not recipe.output or not expand(recipe,batches) or not next(steps) then return end
  local total=0
  for id,n in pairs(raw) do
    local value=M.craftCost(id,n)
    if not value then return {steps=steps} end
    total=total+value
  end
  return {cost=total,steps=steps}
end

local producing={}
function M.startCast(spell)
  local a=M.account();local key='s'..tostring(spell);local r=a.recipes[key]
  if a.build[key] and r and r.output then producing[spell]={before=M.bagCount(r.output),r=r} end
end
function M.settleCrafts()
  for spell,t in pairs(producing) do
    if t.success then
      local n=M.bagCount(t.r.output)-t.before
      if n>0 and n>=(t.r.yield or 1) and n<=(t.r.maxYield or t.r.yield or 1) then
        if t.cost>0 then
          local held=ForeverMarketTradingFund().held
          local h=held[t.r.output] or {n=0,cost=0,reserve=0,itemID=t.r.output}
          h.n=h.n+n;h.cost=h.cost+t.cost;held[t.r.output]=h
        end
        producing[spell]=nil
      elseif GetTime()-t.success>5 then producing[spell]=nil end
    end
  end
end
function M.completed(spell)
  local a=M.account();local key='s'..tostring(spell)
  if a.build[key] then
    local t=producing[spell]
    if t then
      t.success=GetTime();t.cost=0
      for id,n in pairs(M.inputs(t.r,1) or {}) do
        local lot=a.materialCosts and a.materialCosts[id]
        if lot and lot.n>0 then
          local take=math.min(n,lot.n);local cost=math.floor(lot.cost*take/lot.n)
          lot.n=lot.n-take;lot.cost=lot.cost-cost;t.cost=t.cost+cost
        end
      end
      M.settleCrafts()
    end
    M.queue(key,a.build[key]-1)
  end
end
-- A material purchase must still fit the fund at its current quote.
function M.startMaterial(id,order)
  local f=ForeverMarketTradingFund()
  if f.pending then return nil,'Waiting for the previous purchase' end
  local n=order and order.n or M.missing(id,M.materials()[id] or 0)
  local max=order and order.cap*n or M.craftCost(id,n)
  local rule=M.restockList and M.restockList()[id]
  local vendor=order and order.vendorOnly
  if not vendor and rule and rule.cap>0 and max and max>rule.cap*n then return nil,"Above shopping list price limit" end
  if not vendor and order and max and n>0 and M.groupPurchaseAllowed and not M.groupPurchaseAllowed(id,M.group(id),max/n,true) then return nil,'Above group shopping ceiling' end
  if n==0 or not max then return nil,'Refresh market supply' end
  if not vendor and max>ForeverMarketSpendable(true) then return nil,'Insufficient trading cash' end
  local key=order and order.key and order.key.itemID==id and order.key or C_AuctionHouse.MakeItemKey(id)
  local item=C_AuctionHouse.GetItemKeyInfo(key)
  if not item or item.isCommodity==nil then return nil,'Item data loading. Try again.' end
  if vendor and C_AuctionHouse.IsThrottledMessageSystemReady and not C_AuctionHouse.IsThrottledMessageSystemReady() then return nil,'Auction house is busy. Try Find again.' end
  M.cancelMaterial()
  local q={id=id,n=n,max=max,at=GetTime(),direct=order~=nil,vendorOnly=vendor,notify=order and order.notify}
  M.quote=q
  local ok
  if item.isCommodity then ok=pcall(C_AuctionHouse.StartCommoditiesPurchase,id,n)
  else
    M.quote.key=key
    q.wholeLot=vendor
    q.unitCap=vendor and order.cap
    M.quote.max=order and order.cap or M.craftCost(id,1) or 0
    local send=vendor and C_AuctionHouse.SendSellSearchQuery or C_AuctionHouse.SendSearchQuery
    ok=pcall(send,key,vendor and {{sortOrder=4,reverseSort=false}} or {},vendor==true)
  end
  if not ok then M.quote=nil;return nil,'Auction house could not start the lookup. Try again.' end
  return true
end
function M.cancelMaterial(reason,remove)
  local q=M.quote
  if not q then return end
  M.quote=nil
  if not q.key then C_AuctionHouse.CancelCommoditiesPurchase() end
  if reason and q.notify then q.notify(q,reason,remove) end
end
-- All caged species share one base item ID. Only accept a merchant value
-- when the item API resolves the pet link back to that same species.
function M.vendorPrice(item,key)
  local species=key and key.battlePetSpeciesID or 0
  if species==0 then return (select(11,C_Item.GetItemInfo(item))) end
  if type(item)~='string' or tonumber(item:match('battlepet:(%d+)'))~=species then return 0 end
  local ok,_,resolved,_,_,_,_,_,_,_,_,value=pcall(C_Item.GetItemInfo,item)
  if ok and resolved==nil then return nil end
  if ok and type(resolved)=='string' and tonumber(resolved:match('battlepet:(%d+)'))==species then return value end
  return 0
end
function M.materialOffer(key,order,auctionID)
  local q=order or M.quote
  if not q or not q.key or not key or key.itemID~=q.id then return end
  local best,bestLink,bestValue,bestUnit,loading
  for i=1,C_AuctionHouse.GetNumItemSearchResults(key) do
    local r=C_AuctionHouse.GetItemSearchResultInfo(key,i)
    local n=r and (r.quantity or 1) or 0
    local total=r and r.buyoutAmount
    local unit=n>0 and total and total/n
    if unit and unit>0 and (n==1 or q.wholeLot) and r.itemKey and r.itemKey.itemID==q.id and not r.containsOwnerItem and not r.containsAccountItem and
       r.auctionID and (not auctionID or r.auctionID==auctionID) and (not best or unit<bestUnit or unit==bestUnit and total<best.buyoutAmount) then
      local link=r.itemLink or (C_AuctionHouse.GetItemSearchResultItemLink and C_AuctionHouse.GetItemSearchResultItemLink(key,i))
      local value
      if q.vendorOnly and link then value=M.vendorPrice(link,key) end
      if q.vendorOnly and not value then loading=true
      elseif (q.vendorOnly and value>unit) or (not q.vendorOnly and total<=(q.direct and q.max or ForeverMarketSpendable(true))) then
        if not q.liveBrowse or not (ForeverMarketTradingFund().itemOrders or {})[r.auctionID] and not M.vendorLimit(q,total,n) then
          best,bestLink,bestValue,bestUnit=r,link,value,unit
        end
      end
    end
  end
  return best,bestLink,bestValue,loading
end
-- A snapshot identifies a candidate. Only the live total can enable Buy.
function M.vendorLimit(q,total,n)
  n=n or q.n
  if total>ForeverMarketSpendable(true) then return 'Insufficient trading cash for the live offer.' end
  if total>(q.unitCap and q.unitCap*n or q.max) then return 'Above your maximum purchase price.' end
  local rule=M.restockList and M.restockList()[q.id]
  if rule and rule.cap>0 and total>rule.cap*n then return 'Above shopping list price limit.' end
  if M.groupPurchaseAllowed and not M.groupPurchaseAllowed(q.id,M.group(q.id),total/n,true) then return 'Above group shopping ceiling.' end
end
function M.vendorQuoteEvent(event,arg,total)
  local q=M.quote
  if not q or not q.vendorOnly then return false end
  local api=C_AuctionHouse
  local value
  if event=='COMMODITY_PRICE_UPDATED' and not q.key then
    if q.checkSupply then return true end
    if not total or total<=0 then M.cancelMaterial('No valid quote. Try Find again.');return true end
    value=select(11,C_Item.GetItemInfo(q.id))
    if not value then M.cancelMaterial('Vendor price is loading. Try Find again.');return true end
    if total>=value*q.n then M.cancelMaterial('Removed: live price meets or exceeds vendor value.',true);return true end
  elseif event=='COMMODITY_PRICE_UNAVAILABLE' and not q.key then
    -- Unavailable can also mean the player requested more than remain. Check
    -- the live book before hiding the item from every quantity in this scan.
    if not q.checkSupply then
      q.checkSupply=true;q.total=nil;q.at=GetTime()
      local ok=pcall(api.SendSearchQuery,api.MakeItemKey(q.id),{{sortOrder=0,reverseSort=false}},true)
      if not ok then M.cancelMaterial('Lookup unavailable. Try Find again.')
      elseif q.notify and M.quote==q then q.notify(q,'Checking remaining supply.') end
    end
    return true
  elseif event=='COMMODITY_SEARCH_RESULTS_UPDATED' or event=='COMMODITY_SEARCH_RESULTS_ADDED' then
    if not q.checkSupply or arg~=q.id then return false end
    local count=api.GetNumCommoditySearchResults(arg)
    value=select(11,C_Item.GetItemInfo(q.id))
    local available=0
    for i=1,count do
      local r=api.GetCommoditySearchResultInfo(arg,i)
      if r and value and r.unitPrice and r.unitPrice>0 and r.unitPrice<value then available=available+math.max(0,(r.quantity or 0)-(r.numOwnerItems or 0)) end
    end
    if available>0 then M.cancelMaterial(available<q.n and ('Only '..available..' seen below vendor. Try a smaller quantity.') or 'Supply changed. Try Find again.')
    elseif not value then M.cancelMaterial('Vendor price is loading. Try Find again.')
    elseif api.HasFullCommoditySearchResults and api.HasFullCommoditySearchResults(arg) then M.cancelMaterial('Removed: no supply below vendor.',true)
    elseif api.RequestMoreCommoditySearchResults and count~=(q.pageCount or -1) then q.pageCount=count;api.RequestMoreCommoditySearchResults(arg) end
    return true
  elseif event=='ITEM_SEARCH_RESULTS_UPDATED' or event=='ITEM_SEARCH_RESULTS_ADDED' then
    if not q.key or not arg or arg.itemID~=q.id or (arg.battlePetSpeciesID or 0)~=(q.key.battlePetSpeciesID or 0) then return false end
    local offer,link,confirmed,loading=M.materialOffer(arg)
    if not offer then
      q.total=nil
      if api.HasFullItemSearchResults and not api.HasFullItemSearchResults(arg) then
        local count=api.GetNumItemSearchResults(arg)
        if api.RequestMoreItemSearchResults and count~=(q.pageCount or -1) then q.pageCount=count;api.RequestMoreItemSearchResults(arg) end
        if M.quote==q and q.notify then q.notify(q,'Checking remaining listings.') end
      elseif loading then M.cancelMaterial('Item details are loading. Try Find again.')
      else M.cancelMaterial('Removed: no live buyout below vendor.',true) end
      return true
    end
    q.resultKey,q.auctionID,q.link=arg,offer.auctionID,link
    q.n=offer.quantity or 1
    if q.unitCap then q.max=q.unitCap*q.n end
    total,value=offer.buyoutAmount,confirmed
  else return false end
  local reason=M.vendorLimit(q,total)
  if reason then M.cancelMaterial(reason);return true end
  if not q.total then q.at=GetTime() end
  q.total,q.vendorValue=total,value
  if q.notify then q.notify(q) end
  return true
end
function M.confirmMaterial()
  local q=M.quote
  if not q or not q.total then return nil,'Awaiting live price' end
  local f=ForeverMarketTradingFund()
  local units=q.key and not q.wholeLot and 1 or q.n
  local rule=M.restockList and M.restockList()[q.id]
  if rule and rule.cap>0 and q.total>rule.cap*units then M.cancelMaterial();return nil,"Above shopping list price limit" end
  if q.vendorOnly then
    local item=q.key and q.link or q.id
    local value
    if item and (not q.key or q.link) then value=M.vendorPrice(item,q.key) end
    if not value then M.cancelMaterial();return nil,'Vendor price is loading. Try Find again.' end
    if value*units<=q.total then
      local reason='Removed: live price meets or exceeds vendor value.'
      M.cancelMaterial(reason,true);return nil,reason
    end
  end
  if q.direct and M.groupPurchaseAllowed and not M.groupPurchaseAllowed(q.id,M.group(q.id),q.total/units,true) then
    M.cancelMaterial();return nil,'Group shopping ceiling changed'
  end
  if f.pending or GetTime()>=(q.liveUntil or q.at+9) or (q.direct and q.total>q.max) or q.total>ForeverMarketSpendable(true)
      or not q.direct and q.n~=M.missing(q.id,M.materials()[q.id] or 0) then
    M.cancelMaterial();return nil,'Fund, quantity or price changed'
  end
  for key,n in pairs(M.account().build) do
    local r=M.account().recipes[key]
    if not q.direct and (M.inputs(r,n) or {})[q.id] then
      local e=M.estimate(r,n)
      local extraCost=math.max(0,q.total-q.max)
      if not e or e.profit<=extraCost or e.extra<=extraCost then M.cancelMaterial();return nil,'Review craft profitability' end
    end
  end
  if q.key then
    local key=q.resultKey or q.key
    local r,link,_,loading=M.materialOffer(key,nil,q.wholeLot and q.auctionID)
    -- Browsing another key can evict the client's previous result cache.
    -- An unexpired exact buyout still identifies one immutable auction and
    -- one amount. Only use it when the cache is empty and explicitly partial.
    if not r and q.liveUntil and not loading and C_AuctionHouse.GetNumItemSearchResults(key)==0
       and C_AuctionHouse.HasFullItemSearchResults and not C_AuctionHouse.HasFullItemSearchResults(key) then
      r,link={auctionID=q.auctionID,buyoutAmount=q.total,quantity=q.n},q.link
    end
    if not r and q.vendorOnly and not loading and C_AuctionHouse.HasFullItemSearchResults and C_AuctionHouse.HasFullItemSearchResults(key) then
      local reason='Removed: no live buyout below vendor.'
      M.cancelMaterial(reason,true);return nil,reason
    end
    if not r or r.auctionID~=q.auctionID or r.buyoutAmount~=q.total or (r.quantity or 1)~=units or (q.vendorOnly and link~=q.link) then
      M.cancelMaterial();return nil,'Auction changed. Find again.'
    end
    f.itemOrders=f.itemOrders or {}
    if f.itemOrders[r.auctionID] then return nil,'Awaiting auction confirmation' end
    f.itemOrders[r.auctionID]={id=q.id,n=units,total=q.total,auctionID=r.auctionID,craft=true,dep=0,at=time()}
    M.quote=nil
    local ok=pcall(C_AuctionHouse.PlaceBid,r.auctionID,q.total)
    if not ok then f.itemOrders[r.auctionID]=nil;return nil,'Purchase failed' end
    return true
  end
  f.pending={id=q.id,n=q.n,total=q.total,dep=0,craft=true,at=time()}
  M.quote=nil
  local ok=pcall(C_AuctionHouse.ConfirmCommoditiesPurchase,q.id,q.n)
  if not ok then f.pending=nil;return nil,'Purchase failed' end
  return true
end
