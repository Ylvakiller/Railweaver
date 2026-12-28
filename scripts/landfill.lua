-- Discover terrain-covering items from prototypes rather than hard-coded mod
-- names. Native tile ghosts enforce placement restrictions and entity safety.
local F={}
local I=require("__railweaver__/scripts/inventory-sources")
local cached,by_item,by_tile
local Q=require("__railweaver__/scripts/probes")
local function native_rail_boxes(def,force)
  storage.railweaver_terrain_boxes=storage.railweaver_terrain_boxes or {}
  local rail_boxes=storage.railweaver_terrain_boxes
  local px,py=(def.position.x or def.position[1])%2,(def.position.y or def.position[2])%2
  local key=def.name..":"..(def.direction or 0)..":"..px..":"..py
  if rail_boxes[key] then return rail_boxes[key] end
  local surface=game.create_surface(Q.name("terrain-probe"),{width=32,height=32})
  local ok,result=pcall(function()
    local ghost=surface.create_entity{name="entity-ghost",inner_name=def.name,position={px,py},direction=def.direction,force=force,snap_to_grid=false}
    assert(ghost,"Could not inspect native rail footprint")
    local boxes={ghost.bounding_box,ghost.secondary_bounding_box}
    for _,box in pairs(boxes) do
      box.left_top.x=box.left_top.x-px;box.left_top.y=box.left_top.y-py
      box.right_bottom.x=box.right_bottom.x-px;box.right_bottom.y=box.right_bottom.y-py
    end
    ghost.destroy()
    return boxes
  end)
  game.delete_surface(surface)
  if not ok then return nil,tostring(result) end
  rail_boxes[key]=result;return result
end
local function discover()
  if cached then return end
  cached={};by_item={};by_tile={}
  for name,item in pairs(prototypes.item) do
    local placement=item.place_as_tile_result
    if placement and (placement.result.is_foundation or placement.result.collision_mask.layers.ground_tile) then
      local fills_water=false
      for _,tile in pairs(placement.tile_condition) do
        if tile.collision_mask.layers.water_tile then fills_water=true;break end
      end
      if #placement.tile_condition==0 and placement.condition.layers.ground_tile and not placement.invert then fills_water=true end
      if fills_water then
        local entry={item=name,tile=placement.result.name,localised_name=item.localised_name}
        cached[#cached+1]=entry;by_item[name]=entry;by_tile[entry.tile]=true
      end
    end
  end
  table.sort(cached,function(a,b)
    if a.item=="landfill" then return b.item~="landfill" end
    if b.item=="landfill" then return false end
    return a.item<b.item
  end)
end
function F.types() discover();return cached end
function F.is_fill(tile) discover();return by_tile[tile]==true end
local function inventories(ctx) return I.collect(ctx) end
function F.count(ctx,item)
  local total=0
  for _,inventory in pairs(inventories(ctx)) do
    if inventory and inventory.valid then total=total+inventory.get_item_count{name=item,quality="normal"} end
  end
  return total
end
local function covers(item,tile)
  if tile.name=="out-of-map" or not tile.prototype.allows_being_covered then return false end
  local placement=prototypes.item[item].place_as_tile_result
  if #placement.tile_condition>0 then
    for _,allowed in pairs(placement.tile_condition) do if allowed.name==tile.name then return true end end
    return false
  end
  local collision=false
  for layer in pairs(placement.condition.layers) do if tile.collides_with(layer) then collision=true end end
  return placement.invert and collision or not placement.invert and not collision
end
local function plan(ctx,definitions,item)
  local tiles,seen={},{}
  local function area(def,box,mask,native)
    local x,y=def.position.x or def.position[1],def.position.y or def.position[2]
    local angle=native and (box.orientation or 0)*math.pi*2 or (def.direction or 0)*math.pi/8
    local c,s=math.cos(angle),math.sin(angle)
    local ax,ay=box.left_top.x,box.left_top.y
    local bx,by=box.right_bottom.x,box.right_bottom.y
    if native then
      local ox,oy=(ax+bx)/2,(ay+by)/2
      x=x+ox;y=y+oy;ax=ax-ox;bx=bx-ox;ay=ay-oy;by=by-oy
    end
    local minx,miny,maxx,maxy=math.huge,math.huge,-math.huge,-math.huge
    for _,p in ipairs{{ax,ay},{ax,by},{bx,ay},{bx,by}} do
      local px,py=x+p[1]*c-p[2]*s,y+p[1]*s+p[2]*c
      minx=math.min(minx,px);miny=math.min(miny,py);maxx=math.max(maxx,px);maxy=math.max(maxy,py)
    end
    local radius=(math.abs(c)+math.abs(s))*0.5
    for tx=math.floor(minx+0.00001),math.ceil(maxx-0.00001)-1 do
      for ty=math.floor(miny+0.00001),math.ceil(maxy-0.00001)-1 do
        local lx=(tx+0.5-x)*c+(ty+0.5-y)*s
        local ly=-(tx+0.5-x)*s+(ty+0.5-y)*c
        if lx+radius>ax+0.00001 and lx-radius<bx-0.00001 and ly+radius>ay+0.00001 and ly-radius<by-0.00001 then
          local tile=ctx.surface.get_tile(tx,ty)
          local collides=false
          for layer in pairs(mask.layers or {}) do if tile.collides_with(layer) then collides=true;break end end
          if collides then
            if not covers(item,tile) then return nil,"Selected fill cannot cover "..tile.name end
            local key=tx..":"..ty
            if not seen[key] then seen[key]=true;tiles[#tiles+1]={x=tx,y=ty} end
            if #tiles>512 then return nil,"Landfill work limit reached" end
          end
        end
      end
    end
    return true
  end
  for _,def in ipairs(definitions) do
    if not ctx.surface.can_place_entity{name=def.name,position=def.position,direction=def.direction,force=ctx.force,build_check_type=defines.build_check_type.ghost_revive} then
      local prototype=prototypes.entity[def.name]
      local mask=def.rail_layer==defines.rail_layer.elevated and prototype.elevated_collision_mask or prototype.collision_mask
      local native=prototype.type:find("curved%-rail") or prototype.type:find("half%-diagonal")
      local boxes={prototype.collision_box,prototype.secondary_collision_box}
      if native then
        local err;boxes,err=native_rail_boxes(def,ctx.force);if not boxes then return nil,err end
      end
      for _,box in pairs(boxes) do
        local ok,err=area(def,box,mask,native);if not ok then return nil,err end
      end
      for _,rule in pairs(prototype.tile_buildability_rules or {}) do
        local ok,err=area(def,rule.area,rule.colliding_tiles);if not ok then return nil,err end
      end
    end
  end
  return tiles
end
function F.fill(ctx,definitions)
  discover()
  local item=ctx.landfill_item or "landfill"
  local choice=by_item[item]
  if not choice then return {ok=false,built=0,error="Unavailable landfill type: "..item} end
  local tiles,err=plan(ctx,definitions,item)
  if not tiles then return {ok=false,built=0,error=err} end
  if F.count(ctx,item)<#tiles then
    if ctx.notify then ctx.notify("missing:"..item..":normal","Out of normal "..item.."; leaving terrain ghosts until supplies are available.") end
    for _,point in ipairs(tiles) do
      local ghosts=ctx.surface.find_entities_filtered{type="tile-ghost",position={point.x+0.5,point.y+0.5},radius=0.1}
      if #ghosts==0 then
        local ghost=ctx.surface.create_entity{name="tile-ghost",inner_name=choice.tile,position=point,force=ctx.force}
        if ghost and ctx.on_ghost then ctx.on_ghost(ghost,{name=choice.tile}) end
      end
    end
    return {ok=false,built=0,error="Missing "..#tiles.." "..item.." for terrain"}
  end
  local built=0
  for _,point in ipairs(tiles) do
    local center={point.x+0.5,point.y+0.5}
    local ghost,owned
    for _,existing in pairs(ctx.surface.find_entities_filtered{type="tile-ghost",position=center,radius=0.1}) do
      if existing.force==ctx.force and existing.ghost_name==choice.tile then ghost=existing
      else return {ok=false,built=built,error="Another tile ghost blocks landfill"} end
    end
    if not ghost then ghost=ctx.surface.create_entity{name="tile-ghost",inner_name=choice.tile,position=point,force=ctx.force};owned=true end
    if not ghost then return {ok=false,built=built,error="Cannot place landfill ghost"} end
    local paid
    for _,inventory in pairs(inventories(ctx)) do
      if inventory and inventory.valid and inventory.remove{name=item,quality="normal",count=1}==1 then paid=inventory;break end
    end
    if not paid then if owned and ghost.valid then ghost.destroy() end;return {ok=false,built=built,error="Missing "..item} end
    local ok=pcall(ghost.silent_revive,{raise_revive=false})
    if not ok or ghost.valid then
      paid.insert{name=item,quality="normal",count=1}
      if owned and ghost.valid then ghost.destroy() end
      return {ok=false,built=built,error="Native terrain rules block "..item}
    end
    built=built+1
  end
  return {ok=true,built=built}
end
F.native_rail_boxes=native_rail_boxes
return F
