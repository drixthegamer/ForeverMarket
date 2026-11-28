-- Saved comparisons are deliberately independent of the live purchase queue.
-- One row per history key keeps equipment levels separate. No AH calls here.
local function compare(history,today)
  local result={}
  for key,h in pairs(history) do
    local raw=tostring(key)
    local base,level=raw:match('^g:(%d+):(%d+)$')
    local id=tonumber(base or raw)
    if id and id>0 and h.day and h.day<=today and h.day>=today-14 and h.m and h.m>0 then
      local samples,low,high={}
      for day,highAsk in pairs(h.h or {}) do
        local d=tonumber(day)
        local lowAsk=h.l and (h.l[day] or h.l[d]) or highAsk
        if d and d<h.day and d>=h.day-14 and lowAsk and lowAsk>0 then
          samples[#samples+1]=lowAsk
          low=math.min(low or lowAsk,lowAsk)
          high=math.max(high or highAsk,highAsk)
        end
      end
      table.sort(samples)
      local n=#samples
      local median=n>=3 and (samples[math.floor((n+1)/2)]+samples[math.ceil((n+1)/2)])/2
      result[#result+1]={id=id,level=level,key=raw,ask=h.m,age=today-h.day,low=low,high=high,
        ratio=median and h.m/median or math.huge}
    end
  end
  table.sort(result,function(a,b)
    if a.age~=b.age then return a.age<b.age end
    if a.ratio~=b.ratio then return a.ratio<b.ratio end
    return a.key<b.key
  end)
  return result
end

function ForeverMarketPriceBoard(parent)
  local board=CreateFrame('Frame',nil,parent)
  board:SetSize(674,314)
  local function text(x,y,width,style)
    local t=board:CreateFontString(nil,'OVERLAY',style or 'GameFontHighlightSmall')
    t:SetPoint('TOPLEFT',x,y);t:SetWidth(width);t:SetJustifyH('LEFT');t:SetWordWrap(false)
    return t
  end
  local title=text(8,-3,430,'GameFontNormal')
  local caption=text(8,-26,663)
  local cols={{'Item',8,175},{'Saved ask',188,112},{'14-day low',304,110},{'14-day high',419,110},{'Vs. typical',535,137}}
  for _,c in ipairs(cols) do text(c[2],-49,c[3],'GameFontNormalSmall'):SetText(c[1]) end
  local cells={}
  for i=1,10 do
    local y=-72-(i-1)*23
    ForeverMarketRowArt(board,y+4,670,i)
    cells[i]={}
    for j,c in ipairs(cols) do cells[i][j]=text(c[2],y,c[3]) end
  end
  local records,page={},1
  local prev,nextPage
  local function draw()
    local pages=math.max(1,math.ceil(#records/10))
    title:SetText(('Saved price comparisons  /  %d items  /  %d of %d'):format(#records,page,pages))
    caption:SetText(#records>0 and 'Per item. Colors compare the saved ask to prior daily lows. Find flips checks live offers.' or 'Run Market Scan to save local prices for this auction house.')
    prev:SetEnabled(page>1);nextPage:SetEnabled(page<pages)
    for i,fields in ipairs(cells) do
      local r=records[(page-1)*10+i]
      local name=r and (ForeverMarketItemName(r.id) or 'Item '..r.id)
      if r and r.level then name=name..' ('..r.level..')' end
      ForeverMarketSetItemText(fields[1],name or '')
      for j,k in ipairs({'ask','low','high'}) do
        fields[j+1]:SetText(r and (r[k] and ForeverMarketCoins(r[k]) or '-') or '')
      end
      local value=''
      if r then
        if r.age>0 then value=('Saved %dd ago'):format(r.age)
        elseif r.ratio==math.huge then value='Limited history'
        else
          local grade=r.ratio<.85 and '|cff65e590Low' or r.ratio>1.15 and '|cffff7979High' or '|cffffd35eTypical'
          value=('%s %d%%|r'):format(grade,math.floor(r.ratio*100+.5))
        end
      end
      fields[5]:SetText(value)
    end
  end
  local function button(label,x,delta)
    local b=CreateFrame('Button',nil,board,'UIPanelButtonTemplate')
    b:SetPoint('TOPLEFT',x,0);b:SetSize(70,20);b:SetText(label)
    b:SetScript('OnClick',function() page=page+delta;draw() end)
    return b
  end
  prev=button('Previous',515,-1);nextPage=button('Next',590,1)
  function board:refresh()
    records=compare(ForeverMarketHistory(),math.floor(time()/86400))
    page=1;draw()
  end
  return board
end
