-- Validate support locations and a legal rail build order on a disposable
-- surface. Never create speculative entities on the player's surface.
local S={}
local R=require("__railweaver__/scripts/rail-path")
local C=require("__railweaver__/scripts/construction")
local Q=require("__railweaver__/scripts/probes")
local B=require("__railweaver__/scripts/blueprints")
local function parameters(def,force)
 return {name=def.name,position=def.position,direction=def.direction,quality=def.quality,
  force=force,snap_to_grid=false,raise_built=false,build_check_type=defines.build_check_type.ghost_revive}
end
function S.plan(plan,force,opts)
 opts=opts or {}
 local item=prototypes.item.rail
 local prototype=item and item.support
 local quality="normal"
 for _,def in ipairs(plan.old.entities)do
  if prototypes.entity[def.name].type=="rail-support" then prototype=prototypes.entity[def.name];quality=def.quality or "normal";break end
 end
 if not prototype then return nil,"No rail support prototype is available." end
 local surface=game.create_surface(Q.name("corner-supports"),{default_enable_all_autoplace_controls=false,
  autoplace_settings={entity={treat_missing_as_default=false,settings={}},decorative={treat_missing_as_default=false,settings={}}}})
 surface.generate_with_lab_tiles=true;surface.ignore_surface_conditions=true
 local ctx={surface=surface,force=force}
 local ok,definitions,reason,supports=pcall(function()
  local paths={}
  local rotation=(plan.target-plan.new.heading)%16
  local angle=plan.new.heading*math.pi/8;local forward={x=math.sin(angle),y=-math.cos(angle)}
  for index,original in ipairs(plan.paths)do
   local path={};for _,def in ipairs(original)do path[#path+1]=def end
   local lane=plan.new.lanes[index];local continuation={}
   for _,source in ipairs(plan.new.entities)do
    if source.name==lane.name then
     local dx,dy=source.position.x-lane.source.position.x,source.position.y-lane.source.position.y
     local along=dx*forward.x+dy*forward.y;local across=-dx*forward.y+dy*forward.x
     if math.abs(across)<0.002 and along>0.002 then
      local offset=B.rotate({x=source.position.x-plan.new.anchor.position.x,y=source.position.y-plan.new.anchor.position.y},rotation)
      continuation[#continuation+1]={along=along,definition={name=source.name,quality=source.quality,
       position={x=plan.exit.x+offset.x,y=plan.exit.y+offset.y},direction=((source.direction or 0)+rotation)%16}}
     end
    end
   end
   table.sort(continuation,function(a,b)return a.along<b.along end)
   for _,entry in ipairs(continuation)do path[#path+1]=entry.definition end
   paths[index]=path
  end
  for _,path in ipairs(paths)do for _,def in ipairs(path)do surface.request_to_generate_chunks(def.position,0)end end
  surface.force_generate_chunk_requests()
  local endpoints,lengths={},{}
  -- Native endpoints, including those around curves, determine actual column
  -- sockets. Tile-distance estimates cannot describe their support geometry.
  for index,path in ipairs(paths)do
   local actual={};endpoints[index]={};lengths[index]={[0]=0}
   for _,def in ipairs(path)do
    local rail=surface.create_entity(parameters(def,force));assert(rail,"Cannot probe elevated corner rail")
    actual[#actual+1]=rail
   end
   local ending=actual[1].get_rail_end(0)
   if ending.location.direction~=plan.heading then ending=actual[1].get_rail_end(1)end
   for n,rail in ipairs(actual)do
    if n>1 then local next_,why=R.advance(ending,rail);assert(next_,why);ending=next_ end
    local location=ending.location
    endpoints[index][n]={name=prototype.name,quality=quality,position={x=location.position.x,y=location.position.y},direction=location.direction}
    lengths[index][n]=lengths[index][n-1]+rail.rail_length
   end
   for n=#actual,1,-1 do actual[n].destroy{raise_destroy=false}end
  end
  local result,columns={},{}
  -- Reserve the outgoing blueprint's own columns first. Otherwise a generic
  -- socket a tile away can make the first full blueprint after the turn
  -- permanently collide with a column that this corner just placed.
  for _,source in ipairs(plan.new.entities)do
   if prototypes.entity[source.name].type=="rail-support" then
    local offset=B.rotate({x=source.position.x-plan.new.anchor.position.x,y=source.position.y-plan.new.anchor.position.y},rotation)
    local def={name=source.name,quality=source.quality,position={x=plan.exit.x+offset.x,y=plan.exit.y+offset.y},direction=((source.direction or 0)+rotation)%16}
    local available=true
    if opts.can_prepare then available=opts.can_prepare(def)end
    if not available or not surface.can_place_entity(parameters(def,force)) then return nil,"The outgoing blueprint rail supports are obstructed." end
    assert(surface.create_entity(parameters(def,force)),"Cannot reserve an outgoing blueprint support")
    result[#result+1]=def;columns[#columns+1]=def
   end
  end
  local lane_order={plan.inner_lane}
  for offset=1,#paths-1 do lane_order[#lane_order+1]=plan.inner_lane==1 and 1+offset or #paths-offset end
  for _,index in ipairs(lane_order)do
   local path=paths[index];local cursor=0
   while cursor<#path do
    -- Existing supports on earlier spans can already carry the next pieces.
    while cursor<#path do
     local def=path[cursor+1]
     if C.find_existing(ctx,def) then cursor=cursor+1
     elseif surface.can_place_entity(parameters(def,force)) then
      assert(surface.create_entity(parameters(def,force)),"Cannot place a supported corner rail")
      result[#result+1]=def;cursor=cursor+1
     else break end
    end
    if cursor==#path then break end
    local candidates={}
    for finish=cursor+1,#path do
     if lengths[index][finish]-lengths[index][cursor]>(prototype.support_range or 11)*2+0.01 then break end
     local def=endpoints[index][finish]
     local existing=C.find_existing(ctx,def)
     if existing or surface.can_place_entity(parameters(def,force)) then
      local available,cliffs=true,false
      if opts.can_prepare then available,cliffs=opts.can_prepare(def)end
      if available then candidates[#candidates+1]={definition=def,finish=finish,cliffs=cliffs==true}end
     end
    end
    local chosen
    -- Prefer all clear socket options before any requiring cliff removal.
    for pass=1,2 do
     for n=#candidates,1,-1 do
      local candidate=candidates[n]
      if candidate.cliffs==(pass==2) then
       local def=candidate.definition
       local column=C.find_existing(ctx,def);local created_column=not column
       if not column then column=surface.create_entity(parameters(def,force))end
       if column then
        local temporary,order,pending={},{},{}
        for i=candidate.finish,cursor+1,-1 do pending[#pending+1]=path[i]end
        local progress=true
        while progress and #pending>0 do
         progress=false;local again={}
         for _,rail_def in ipairs(pending)do
          if C.find_existing(ctx,rail_def) then progress=true
          elseif surface.can_place_entity(parameters(rail_def,force)) then
           local rail=surface.create_entity(parameters(rail_def,force))
           if rail then temporary[#temporary+1]=rail;order[#order+1]=rail_def;progress=true
           else again[#again+1]=rail_def end
          else again[#again+1]=rail_def end
         end
         pending=again
        end
        if #pending==0 then
         if created_column then result[#result+1]=def;columns[#columns+1]=def end
         for _,rail_def in ipairs(order)do result[#result+1]=rail_def end
         chosen=candidate.finish;break
        end
        for i=#temporary,1,-1 do if temporary[i].valid then temporary[i].destroy{raise_destroy=false}end end
        if created_column and column.valid then column.destroy{raise_destroy=false}end
       end
      end
     end
     if chosen then break end
    end
    if not chosen then return nil,"Lane "..index.." has no legal supported corner span on this rail grid (rail "..cursor.."/"..#path..", sockets "..#candidates..")." end
    cursor=chosen
   end
  end
  return result,nil,columns
 end)
 game.delete_surface(surface)
 if not ok then return nil,"Elevated corner support planning failed: "..tostring(definitions) end
 return definitions,reason,supports
end
return S
