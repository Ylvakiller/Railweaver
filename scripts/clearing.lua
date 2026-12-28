local F=require("__railweaver__/scripts/landfill")
local D={}
local I=require("__railweaver__/scripts/inventory-sources")
local X=require("__railweaver__/scripts/cliffs")
local protected={character=true,locomotive=true,["cargo-wagon"]=true,["fluid-wagon"]=true,["artillery-wagon"]=true,
 ["train-stop"]=true,car=true,["spider-vehicle"]=true,["entity-ghost"]=true,["tile-ghost"]=true,resource=true}
local function corners(box)
  local a,b=box.left_top,box.right_bottom
  local cx,cy=(a.x+b.x)/2,(a.y+b.y)/2
  local c,s=math.cos((box.orientation or 0)*2*math.pi),math.sin((box.orientation or 0)*2*math.pi)
  local result={}
  for _,p in ipairs{{a.x,a.y},{b.x,a.y},{b.x,b.y},{a.x,b.y}} do
    result[#result+1]={x=cx+(p[1]-cx)*c-(p[2]-cy)*s,y=cy+(p[1]-cx)*s+(p[2]-cy)*c}
  end
  return result
end
local function overlap(a,b)
  local ca,cb=corners(a),corners(b)
  for _,poly in ipairs{ca,cb} do for i=1,2 do
    local p,q=poly[i],poly[i+1];local dx,dy=-(q.y-p.y),q.x-p.x
    local amin,amax,bmin,bmax=math.huge,-math.huge,math.huge,-math.huge
    for _,v in ipairs(ca) do local n=v.x*dx+v.y*dy;amin=math.min(amin,n);amax=math.max(amax,n) end
    for _,v in ipairs(cb) do local n=v.x*dx+v.y*dy;bmin=math.min(bmin,n);bmax=math.max(bmax,n) end
    if amax<=bmin+0.00001 or bmax<=amin+0.00001 then return false end
  end end
  return true
end
function D.boxes(ctx,def)
  local px,py=def.position.x or def.position[1],def.position.y or def.position[2]
  local proto=prototypes.entity[def.name];local native=proto.type:find("curved%-rail") or proto.type:find("half%-diagonal")
  local boxes=native and F.native_rail_boxes(def,ctx.force) or {proto.collision_box,proto.secondary_collision_box}
  if not boxes then return {} end
  local result={};local angle=(def.direction or 0)*math.pi/8;local c,s=math.cos(angle),math.sin(angle)
  for _,box in pairs(boxes) do
    local a,b=box.left_top,box.right_bottom;local cx,cy=(a.x+b.x)/2,(a.y+b.y)/2
    local ox,oy=native and cx or cx*c-cy*s,native and cy or cx*s+cy*c
    result[#result+1]={left_top={x=px+ox-(b.x-a.x)/2,y=py+oy-(b.y-a.y)/2},
      right_bottom={x=px+ox+(b.x-a.x)/2,y=py+oy+(b.y-a.y)/2},orientation=native and (box.orientation or 0) or (def.direction or 0)/16}
  end
  return result
end
local function allowed(ctx,e)
  if e.type=="cliff" then return X.removable(ctx,e) end
  if not e.minable or protected[e.type] or e.type:find("rail") then return false end
  if e.force==game.forces.neutral and (e.type=="tree" or e.type=="simple-entity") then return true end
  return ctx.clear_built and e.force==ctx.force
end
local function track(kind)
  return kind=="straight-rail" or kind=="half-diagonal-rail" or kind=="curved-rail-a" or kind=="curved-rail-b"
    or kind=="elevated-straight-rail" or kind=="elevated-half-diagonal-rail" or kind=="elevated-curved-rail-a" or kind=="elevated-curved-rail-b"
end
function D.blockers(ctx,def)
  local proto=prototypes.entity[def.name]
  local mask=(def.rail_layer==defines.rail_layer.elevated and proto.elevated_collision_mask or proto.collision_mask).layers
  local list,seen={},{}
  for _,box in ipairs(D.boxes(ctx,def)) do
    local c=corners(box);local minx,miny,maxx,maxy=math.huge,math.huge,-math.huge,-math.huge
    for _,p in ipairs(c) do minx=math.min(minx,p.x);miny=math.min(miny,p.y);maxx=math.max(maxx,p.x);maxy=math.max(maxy,p.y) end
    for _,e in pairs(ctx.surface.find_entities_filtered{area={{minx,miny},{maxx,maxy}}}) do
      -- Rail overlap has special native rules (junctions, diagonals and
      -- layers). Broad boxes can overlap even when both rails are legal.
      -- Never mine existing track; let the final native placement check
      -- decide rail compatibility after clearing actual non-rail obstacles.
      if e.valid and not seen[e] and not (track(proto.type) and track(e.type)) then
        local collides=false;for layer in pairs(e.prototype.collision_mask.layers) do if mask[layer] then collides=true;break end end
        if collides and overlap(box,e.bounding_box) then seen[e]=true;list[#list+1]=e end
      end
    end
  end
  return list
end
function D.possible(ctx,def)
  local list=D.blockers(ctx,def)
  if #list==0 then return false end
  for _,e in ipairs(list) do if not allowed(ctx,e) then return false end end
  return true
end
function D.preparable(ctx,def)
  local list=D.blockers(ctx,def);local cliffs=false
  if #list==0 then return false,false end
  for _,e in ipairs(list)do if not allowed(ctx,e)then return false,false end;if e.type=="cliff"then cliffs=true end end
  return ctx.surface.can_place_entity{name=def.name,position=def.position,direction=def.direction,force=ctx.force,build_check_type=defines.build_check_type.script_ghost,forced=true},cliffs
end
function D.clear(ctx,definitions)
  if not ctx.player or not ctx.player.valid then return end
  local inventory=I.player_inventory(ctx.player);if not inventory then return end
  for _,def in ipairs(definitions) do
    local list=D.blockers(ctx,def)
    -- Do not mine a tree merely to discover a protected factory underneath it.
    local safe=true;for _,e in ipairs(list) do if e.type~="cliff" and not allowed(ctx,e) then safe=false end end
    if safe then
      local cliffs=X.clear(ctx,list)
      if not cliffs.ok then return false,cliffs.error end
      for _,e in ipairs(list) do
      if e.valid then
        -- Player main inventories are proxies and are rejected by entity.mine
        -- in 2.1. Mine into a script inventory, then transfer or spill exactly
        -- what the engine produced (including quality and random rock yields).
        local mined=game.create_inventory(128);local point=e.position
        local ok,why=pcall(e.mine,{inventory=mined,force=true,raise_destroyed=true})
        local destinations={inventory}
        if ctx.train and ctx.train.valid then for _,wagon in pairs(ctx.train.cargo_wagons) do destinations[#destinations+1]=wagon.get_inventory(defines.inventory.cargo_wagon) end end
        for i=1,#mined do
          local stack=mined[i]
          if stack.valid_for_read then
            local remaining=stack.count
            for _,destination in ipairs(destinations) do
              if remaining>0 then remaining=remaining-destination.insert{name=stack.name,quality=stack.quality,count=remaining} end
            end
            if remaining>0 then
              local drop=ctx.position or ctx.player.physical_position
              if (drop.x-point.x)^2+(drop.y-point.y)^2<256 then drop={x=point.x+32,y=point.y} end
              ctx.surface.spill_item_stack{position=drop,stack={name=stack.name,quality=stack.quality,count=remaining},enable_looted=true,force=ctx.force,allow_belts=false}
            end
          end
        end
        mined.destroy();if not ok then error(why) end
      end
    end end
  end
  return true
end
return D
