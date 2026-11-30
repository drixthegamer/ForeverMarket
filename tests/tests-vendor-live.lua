-- Exercise the real desk buttons, exact-key scanner and protected-click path.
-- The server is simulated: a query takes 100ms and returns 50 browse rows.
local clock,buttons,frames=0,{},{}
local function frame(kind,parent)
  local f={parent=parent,shown=true,enabled=true,scripts={},events={}}
  local function noop()end
  for _,k in ipairs({'SetWidth','SetSize','SetJustifyH','SetWordWrap','SetAutoFocus','EnableMouse','SetBackdrop','SetBackdropColor','SetFrameLevel','RegisterForClicks'}) do f[k]=noop end
  function f:SetPoint(_,x,y) self.x,self.y=x,y end
  function f:SetScript(k,fn) self.scripts[k]=fn end
  f.HookScript=f.SetScript
  function f:RegisterEvent(e)self.events[e]=true end
  function f:SetText(s)self.text=tostring(s)end
  function f:GetText()return self.text end
  function f:GetFrameLevel()return 0 end
  function f:SetShown(b)self.shown=b end
  function f:IsVisible()return self.shown and (not self.parent or self.parent:IsVisible())end
  function f:Show()self.shown=true end
  function f:Hide()self.shown=false;if self.scripts.OnHide then self.scripts.OnHide(self)end end
  function f:SetEnabled(b)self.enabled=b end
  function f:CreateFontString()return frame('text',self)end
  if kind=='Button' then buttons[#buttons+1]=f end
  frames[#frames+1]=f
  return f
end
CreateFrame=function(kind,_,parent)return frame(kind,parent)end
AuctionHouseFrame=frame();AuctionHouseFrame.SetDisplayMode=function()end
function hooksecurefunc(object,method,hook)
  local original=object[method]
  object[method]=function(...)original(...);hook(...)end
end
local account={build={},stock={}}
local M={account=function()return account end}
ForeverMarketTools=M
local fund={cash=10000};ForeverMarketTradingFund=function()return fund end
ForeverMarketSpendable=function()return fund.cash end
ForeverMarketSnapshot=function()error('Live search waited for replication')end
ForeverMarketPanelArt=function()end;ForeverMarketRowArt=function()end
ForeverMarketSetItemText=function(t,s)t:SetText(s)end
ForeverMarketCoins=tostring;GetTime=function()return clock end;time=function()return math.floor(clock)+100000 end
local cold=true
C_Item={GetItemInfo=function(id)
  if id==29 and cold then return end
  local value=({[42]=80,[29]=60,[12]=20,['item:42:exact']=73,['item:29:exact']=60})[id] or 1
  return 'Item '..id,nil,nil,nil,nil,nil,nil,nil,nil,nil,value
end}
local ready=true
local sends,more,details,bids,quotes,confirms={},{},{},{},{},{}
local results,gearResults,commodityResults,full={}, {},{},false
local api={
  MakeItemKey=function(id)return {itemID=id}end,
  IsThrottledMessageSystemReady=function()return ready end,
  GetItemKeyInfo=function(k)return {isCommodity=k.itemID==12}end,
  SendBrowseQuery=function(q)assert(ready);sends[#sends+1]=q end,
  RequestMoreBrowseResults=function()assert(ready);more[#more+1]=clock end,
  GetBrowseResults=function()return results end,HasFullBrowseResults=function()return full end,
  SendSearchQuery=function(k,sort)assert(ready);details[#details+1]=k end,
  GetNumItemSearchResults=function(k)return #(gearResults[k.itemID] or {})end,
  GetItemSearchResultInfo=function(k,i)return gearResults[k.itemID][i]end,
  HasFullItemSearchResults=function()return true end,
  GetNumCommoditySearchResults=function()return #commodityResults end,
  GetCommoditySearchResultInfo=function(_,i)return commodityResults[i]end,
  HasFullCommoditySearchResults=function()return true end,
  StartCommoditiesPurchase=function(id,n)quotes[#quotes+1]={id,n}end,
  CancelCommoditiesPurchase=function()end,
  ConfirmCommoditiesPurchase=function(id,n)confirms[#confirms+1]={id,n}end,
  PlaceBid=function(id,total)bids[#bids+1]={id,total}end,
}
C_AuctionHouse=api
dofile('src/Crafting.lua');dofile('src/VendorBrowse.lua');dofile('src/TradeDesk.lua')
local function dispatch(event,arg,second)
  M.vendorQuoteEvent(event,arg,second)
  for _,f in ipairs(frames) do if f.events[event] then f.scripts.OnEvent(f,event,arg,second)end end
end
local function button(text)
  for _,b in ipairs(buttons) do if b:IsVisible() and b.text==text then return b end end
end
local function click(b)
  assert(b and b.enabled)
  if b.scripts.OnMouseDown then b.scripts.OnMouseDown(b) end
  b.scripts.OnClick(b)
end
local key={itemID=42,itemLevel=17,itemSuffix=3}
local function row(k,price)return {itemKey=k,minPrice=price,totalQuantity=2} end
local function lot(k,auctionID,price,link)return {itemKey=k,auctionID=auctionID,buyoutAmount=price,itemLink=link,quantity=1}end
local function open()
  M.openVendorDeals();return button('Below vendor').parent
end
local desk=open()
local function tick(dt) clock=clock+(dt or 0);desk.scripts.OnUpdate(desk,dt or 0) end
assert(#sends==1 and sends[1].sorts[1].sortOrder==0 and #sends[1].itemClassFilters==0)
for i=1,48 do results[i]=row({itemID=1000+i},2) end
results[49]=row({itemID=29,itemLevel=3},10);results[50]=row(key,4)
clock=.1;dispatch('AUCTION_HOUSE_BROWSE_RESULTS_UPDATED')
ready=false;tick();assert(#details==0 and not button('Buy'))
ready=true;tick();assert(details[1]==key and #sends==1)
dispatch('ITEM_SEARCH_RESULTS_UPDATED',{itemID=42,itemLevel=1});assert(not button('Buy'))
gearResults[42]={lot(key,98,4,'item:42:exact'),lot(key,99,12,'item:42:exact'),lot(key,100,nil,'item:42:exact')}
gearResults[42][1].containsAccountItem=true
clock=.2;dispatch('ITEM_SEARCH_RESULTS_UPDATED',key)
assert(button('Buy') and button('Buy').enabled and #bids==0 and #quotes==0)
print(('PASS: first clickable equipment Buy at %.2fs with 100ms simulated replies, 50 browse rows, 2 requests, no realm snapshot'):format(clock))
click(button('Buy'));assert(#bids==1 and bids[1][1]==99 and bids[1][2]==12)
assert(not button('Buying...').enabled)
M.vendorPurchaseReceipt(42,1,99);fund.itemOrders[99]=nil
assert(not button('Buy'))
tick();assert(#sends==1 and #more==1)
clock=.3
local materials={row({itemID=12},4)};results[#results+1]=materials[1]
dispatch('AUCTION_HOUSE_BROWSE_RESULTS_ADDED',materials);tick()
assert(details[2].itemID==12)
commodityResults={{quantity=7,numOwnerItems=7,unitPrice=4},{quantity=12,unitPrice=9}}
clock=.4;dispatch('COMMODITY_SEARCH_RESULTS_UPDATED',12)
local find=button('Find');assert(find and not button('Buy'));find.scripts.OnEnter()
assert(#quotes==1 and #confirms==0)
dispatch('COMMODITY_PRICE_UPDATED',9,9);click(button('Buy'));assert(#confirms==1 and fund.pending.total==9)
fund.pending=nil;M.vendorPurchaseReceipt(12,1)
cold=false;tick(.2);assert(details[#details].itemID==29)
gearResults[29]={lot(details[#details],103,60,'item:29:exact')};dispatch('ITEM_SEARCH_RESULTS_UPDATED',details[#details])
assert(not button('Buy'),'equal vendor price was shown')
tick();assert(#sends==1 and #more==2)
local flat=row({itemID=3000},10);results[#results+1]=flat
dispatch('AUCTION_HOUSE_BROWSE_RESULTS_ADDED',{flat});tick();assert(#more==3)
full=true;local changed=row(key,5);results[#results+1]=changed
dispatch('AUCTION_HOUSE_BROWSE_RESULTS_ADDED',{changed});tick()
assert(details[#details]==key);gearResults[42]={lot(key,104,11,'item:42:exact')};dispatch('ITEM_SEARCH_RESULTS_UPDATED',key)
local buy=button('Buy');assert(buy);gearResults[42]={};click(buy)
assert(#bids==1 and not button('Buy'),'gone auction was purchased')
api.SendBrowseQuery({sorts={}});local n=#sends
tick(30);assert(#sends==n and not button('Buy'))
desk:Hide();assert(not M.liveVendorOpen())
ready=false;open();tick(.5);assert(#sends==n)
ready=true;tick();assert(#sends==n+1)
-- Repeated cheap-page scans can be restricted to weapons. The server can
-- clear a different key's item cache, but a displayed exact buyout still
-- names the auction and amount the player reviewed.
click(button('Live: All items'));assert(button('Live: Weapons') and sends[#sends].itemClassFilters[1].classID==2)
results={row(key,7)};full=false;dispatch('AUCTION_HOUSE_BROWSE_RESULTS_UPDATED');tick()
gearResults[42]={lot(key,105,9,'item:42:exact')};dispatch('ITEM_SEARCH_RESULTS_UPDATED',key)
local pinned=button('Buy');assert(pinned)
gearResults[42]={lot(key,106,7,'item:42:exact'),lot(key,105,9,'item:42:exact')}
click(pinned);assert(bids[#bids][1]==105 and bids[#bids][2]==9)
M.vendorPurchaseReceipt(42,1,105);fund.itemOrders[105]=nil
tick(1.1);assert(sends[#sends].itemClassFilters[1].classID==2)
results={row(key,6)};dispatch('AUCTION_HOUSE_BROWSE_RESULTS_UPDATED');tick()
gearResults[42]={lot(key,107,6,'item:42:exact')};dispatch('ITEM_SEARCH_RESULTS_UPDATED',key)
gearResults[42]={};api.HasFullItemSearchResults=function()return false end
click(button('Buy'));assert(bids[#bids][1]==107 and bids[#bids][2]==6)
M.vendorPurchaseReceipt(42,1,107);fund.itemOrders[107]=nil
tick(1.1);results={row(key,5)};dispatch('AUCTION_HOUSE_BROWSE_RESULTS_UPDATED');tick()
gearResults[42]={lot(key,108,5,'item:42:exact')};dispatch('ITEM_SEARCH_RESULTS_UPDATED',key)
assert(button('Buy'))
tick(1.1);results={};dispatch('AUCTION_HOUSE_BROWSE_RESULTS_UPDATED');tick()
assert(not button('Buy'),'a missing key on the new focused page kept its Buy button')
click(button('Live: Weapons'));assert(sends[#sends].itemClassFilters[1].classID==4)
dispatch('AUCTION_HOUSE_CLOSED');assert(not M.liveVendorOpen())
print('PASS: throttle, cold cache, exact suffix, bid-only and own listings, confirmed commodity total, full-market paging, stale buy, interruption and close')

-- The default sweep must reach every page through the same queries, even
-- when a client sells similar-looking items through different AH protocols.
local examples={
  {id=2770,commodity=true,label='ore'}, {id=2447,commodity=true,label='herbs'},
  {id=2589,commodity=true,label='cloth'}, {id=118,commodity=true,label='potions'},
  {id=2512,commodity=true,label='ammunition'}, {id=5571,label='bag'},
  {id=2553,label='recipe'}, {id=2901,label='tool'}, {id=6562,label='scaled armor',variant=true},
  {id=17020,label='whole reagent lot',stack=4}, {id=159,label='no merchant value',zero=true}
}
local byID={}
for _,e in ipairs(examples) do byID[e.id]=e end
C_Item.GetItemInfo=function(item)
  local exact=type(item)=='string'
  local id=exact and tonumber(item:match('item:(%d+)')) or item
  local e=assert(byID[id],tostring(item))
  local value=e.zero and 0 or e.variant and not exact and 2 or 20
  return e.label,nil,1,5,nil,nil,nil,(e.stack or e.commodity) and 20 or 1,nil,nil,value
end
api.GetItemKeyInfo=function(k)
  local e=byID[k.itemID]
  if e and k.itemLevel then return {isCommodity=e.commodity==true} end
end
api.HasFullItemSearchResults=function()return true end
local editor
for _,f in ipairs(frames) do if f.x==505 and f.scripts.OnTextChanged then editor=f end end
assert(editor)
open();assert(button('Live: All items') and #sends[#sends].itemClassFilters==0)
results={};local firstQuery=#sends;local firstMore=#more
for index,e in ipairs(examples) do
  local k={itemID=e.id,itemLevel=e.variant and 11 or 5}
  local summary=row(k,e.stack and 29 or 7);summary.totalQuantity=e.stack or 10
  results[index]=summary;full=index==#examples
  local oldDetails=#details
  if index==1 then dispatch('AUCTION_HOUSE_BROWSE_RESULTS_UPDATED') else dispatch('AUCTION_HOUSE_BROWSE_RESULTS_ADDED',{summary}) end
  tick(.05)
  if e.zero then
    assert(#details==oldDetails and not button('Buy') and not button('Find'))
  elseif e.commodity then
    assert(details[#details]==k,e.label)
    commodityResults={{quantity=10,unitPrice=7,numOwnerItems=1}}
    dispatch('COMMODITY_SEARCH_RESULTS_UPDATED',e.id)
    editor:SetText('3');click(button('Find'))
    assert(quotes[#quotes][1]==e.id and quotes[#quotes][2]==3,e.label)
    dispatch('COMMODITY_PRICE_UPDATED',7,21);click(button('Buy'))
    assert(fund.pending.id==e.id and fund.pending.total==21 and fund.pending.n==3,e.label)
    fund.pending=nil;M.vendorPurchaseReceipt(e.id,3);editor:SetText('1')
  else
    assert(details[#details]==k,e.label)
    local link='item:'..e.id..':exact'
    local listing=lot(k,1000+index,e.stack and 29 or 7,link);listing.quantity=e.stack or 1
    gearResults[e.id]={listing}
    if e.stack then
      -- A lower unit price for an unaffordable lot must not hide the lot
      -- the player actually can buy. No fractional copper is charged.
      fund.cash=35
      local tooLarge=lot(k,77777,40,link);tooLarge.quantity=10
      table.insert(gearResults[e.id],1,tooLarge)
    end
    dispatch('ITEM_SEARCH_RESULTS_UPDATED',k)
    local action=button(e.stack and 'Buy x4' or 'Buy');assert(action,e.label)
    click(action);local order=fund.itemOrders[listing.auctionID]
    assert(order and order.n==listing.quantity and order.total==listing.buyoutAmount,e.label)
    assert(bids[#bids][1]==listing.auctionID and bids[#bids][2]==order.total)
    M.vendorPurchaseReceipt(e.id,order.n,listing.auctionID);fund.itemOrders[listing.auctionID]=nil;fund.cash=10000
  end
  tick(.05)
  if not full then assert(#more-firstMore==index and #sends==firstQuery,'did not continue through all categories') end
end
-- A client's price for the common empty cage must never be attributed to
-- a pet. If a client explicitly prices a species link, verify that link.
open()
api.GetItemKeyInfo=function(k)return {itemName='Pet',isCommodity=false,battlePetLink='battlepet:'..k.battlePetSpeciesID..':1'} end
C_Item.GetItemInfo=function(link)
  local canonical=link=='battlepet:30:1' and link or 'item:82800'
  return 'Pet',canonical,1,1,nil,nil,nil,1,nil,nil,60
end
local pet={itemID=82800,battlePetSpeciesID=30}
full=true;results={row({itemID=82800,battlePetSpeciesID=24},2),row(pet,3)}
dispatch('AUCTION_HOUSE_BROWSE_RESULTS_UPDATED');tick()
assert(details[#details]==pet and not button('Buy'))
gearResults[82800]={lot(pet,300,1,'item:82800'),lot(pet,301,3,'battlepet:30:1')}
dispatch('ITEM_SEARCH_RESULTS_UPDATED',pet);click(button('Buy'))
assert(bids[#bids][1]==301 and bids[#bids][2]==3)
M.vendorPurchaseReceipt(82800,1,301);fund.itemOrders[301]=nil
-- Exercise the category chooser used on clients with Blizzard's menu API.
local choices={}
MenuUtil={CreateContextMenu=function(owner,build)
  build(owner,{CreateRadio=function(_,name,selected,choose,i)
    choices[name]={selected=function()return selected(i)end,choose=function()choose(i)end}
  end})
end}
click(button('Live: All items'));assert(choices['All items'].selected())
for _,option in ipairs(M.vendorScopes) do
  choices[option.name].choose()
  assert(sends[#sends].itemClassFilters[1].classID==option.classID and choices[option.name].selected())
end
choices['All items'].choose();assert(#sends[#sends].itemClassFilters==0)
print('PASS: 11 mixed market pages, material stacks, bags, recipes, tools, variant merchant prices, whole-lot cost and quantity, zero vendor value, every explicit category and All items')
