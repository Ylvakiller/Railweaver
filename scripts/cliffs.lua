local I=require("__railweaver__/scripts/inventory-sources")
local X={}
function X.enabled(ctx)
  if ctx.cliff_explosives~=nil then return ctx.cliff_explosives end
  local p=ctx.player;local s=p and p.valid and p.mod_settings["railweaver-cliff-explosives"]
  return s and s.value or false
end
function X.removable(ctx,cliff)
  return X.enabled(ctx) and ctx.force.cliff_deconstruction_enabled and cliff.prototype.cliff_explosive_prototype~=nil
end
local function quality(q) return type(q)=="string" and q or q and q.name or "normal" end
local function refund(entry)
  if entry.inventory.valid then
    local left=entry.count-entry.inventory.insert{name=entry.name,quality=entry.quality,count=entry.count}
    return left
  end
  return entry.count
end
-- Reserve every required explosive before changing terrain. Any quality is
-- accepted, preferring the selected inventory order and lower qualities.
function X.clear(ctx,entities)
  local cliffs={};for _,e in ipairs(entities)do if e.valid and e.type=="cliff"then cliffs[#cliffs+1]=e end end
  if #cliffs==0 then return {ok=true,removed=0}end
  if not X.enabled(ctx) then return {ok=false,error="Cliff explosives are disabled; a cliff blocks construction"}end
  if not ctx.force.cliff_deconstruction_enabled then return {ok=false,error="Cliff removal is not researched"}end
  local stock={}
  for _,inventory in ipairs(I.collect(ctx))do
    local items=inventory.get_contents()
    table.sort(items,function(a,b)
      local aq,bq=quality(a.quality),quality(b.quality);local al,bl=prototypes.quality[aq].level,prototypes.quality[bq].level
      return al==bl and aq<bq or al<bl
    end)
    for _,item in ipairs(items)do stock[#stock+1]={inventory=inventory,name=item.name,quality=quality(item.quality),count=item.count}end
  end
  local plan={}
  for _,cliff in ipairs(cliffs)do
    local item=cliff.prototype.cliff_explosive_prototype
    if not item or not prototypes.item[item]then return {ok=false,error="This cliff has no supported cliff explosive"}end
    local selected
    for _,entry in ipairs(stock)do if entry.name==item and entry.count>0 then selected=entry;entry.count=entry.count-1;break end end
    if not selected then
      if ctx.notify then ctx.notify("missing:"..item..":cliff","Out of "..item.."; cliff clearing is waiting for supplies.")end
      return {ok=false,error="Missing "..item.." for cliff clearing"}
    end
    plan[#plan+1]={cliff=cliff,inventory=selected.inventory,name=item,quality=selected.quality,count=1}
  end
  local reserved={}
  local function refund_from(first)
    for i=first,#reserved do
      local entry=reserved[i];local left=refund(entry)
      if left>0 then
        for _,inventory in ipairs(I.collect(ctx))do if inventory.valid then left=left-inventory.insert{name=entry.name,quality=entry.quality,count=left};if left==0 then break end end end
        if left>0 then ctx.surface.spill_item_stack{position=ctx.position or ctx.player.physical_position,stack={name=entry.name,quality=entry.quality,count=left},force=ctx.force,enable_looted=true,allow_belts=false}end
      end
    end
  end
  for _,entry in ipairs(plan)do
    if entry.inventory.remove{name=entry.name,quality=entry.quality,count=1}~=1 then refund_from(1);return {ok=false,error="Missing explosives while reserving cliff clearing"}end
    reserved[#reserved+1]=entry
  end
  local removed=0
  for i,entry in ipairs(reserved)do
    if entry.cliff.valid then
      local ok,result=pcall(entry.cliff.destroy,{do_cliff_correction=true,raise_destroy=true})
      if entry.cliff.valid then refund_from(i);return {ok=false,removed=removed,error=ok and "Cliff could not be removed"or tostring(result)}end
      removed=removed+1
    else
      local left=refund(entry)
      if left>0 then ctx.surface.spill_item_stack{position=ctx.position or ctx.player.physical_position,stack={name=entry.name,quality=entry.quality,count=left},force=ctx.force,enable_looted=true,allow_belts=false}end
    end
  end
  return {ok=true,removed=removed}
end
return X
