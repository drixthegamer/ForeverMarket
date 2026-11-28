-- Exercise the same table and pagination callbacks used in the auction window.
local strings,buttons={},{}
local function widget()
  local f={}
  function f:SetText(value) self.text=value end
  function f:SetEnabled(value) self.enabled=value end
  function f:SetScript(key,fn) self[key]=fn end
  for _,key in ipairs({'SetSize','SetPoint','SetWidth','SetJustifyH','SetWordWrap'}) do f[key]=function()end end
  function f:CreateFontString() local s=widget();strings[#strings+1]=s;return s end
  return f
end
function CreateFrame(kind)
  local f=widget()
  if kind=='Button' then buttons[#buttons+1]=f end
  return f
end
time=function() return 100*86400 end
local history={}
ForeverMarketHistory=function() return history end
ForeverMarketRowArt=function()end
ForeverMarketSetItemText=function(t,s)t:SetText(s)end
ForeverMarketCoins=tostring
ForeverMarketItemName=function(id)return 'Name '..id end
C_AuctionHouse=setmetatable({},{__index=function()error('Saved comparisons issued an AH query')end})
dofile('src/PriceBoard.lua')
local board=ForeverMarketPriceBoard({})
local function visible(text)
  for _,s in ipairs(strings) do if s.text and s.text:find(text,1,true) then return true end end
end
board:refresh()
assert(visible('Run Market Scan'))
local function add(id,ask,day)
  history[tostring(id)]={day=day or 100,m=ask,l={[95]=80,[96]=100,[97]=120},h={[95]=100,[96]=130,[97]=150}}
end
add(1,50);add(2,100);add(3,130);add(4,5,99)
history['5']={day=100,m=25,h={[100]=25}}
board:refresh()
assert(visible('Low 50%') and visible('Typical 100%') and visible('High 130%'))
assert(visible('80') and visible('150') and visible('Limited history') and visible('Saved 1d ago'))
for i=6,7000 do add(i,100) end
local started=os.clock()
board:refresh()
print(('PASS: populated 7,000 saved comparisons in %.3fs without AH requests'):format(os.clock()-started))
assert(visible('1 of 700') and #strings<70)
buttons[2]:OnClick();assert(visible('2 of 700') and buttons[1].enabled)
