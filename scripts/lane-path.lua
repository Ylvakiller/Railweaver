-- Bounded native rail-planner connector for gaps between parallel template
-- lanes. Search previews exist only during this synchronous call and are all
-- removed before returning. This module never consumes items or raises events.
local L={}
local N=require("__railweaver__/scripts/rail-geometry")
local D=require("__railweaver__/scripts/clearing")
local function turn(a,b) return ((b-a+8)%16)-8 end
local function equal_position(a,b) return math.abs(a.x-b.x)<0.01 and math.abs(a.y-b.y)<0.01 end
local function distance(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
local function state_key(location,kind)
  return math.floor(location.position.x*256+0.5)..":"..math.floor(location.position.y*256+0.5)..":"..location.direction..":"..location.rail_layer..":"..kind
end
local function copy_location(location)
  return {position={x=location.position.x or location.position[1],y=location.position.y or location.position[2]},direction=location.direction,rail_layer=location.rail_layer}
end
local function copy_def(extension)
  return {name=extension.name,position={x=extension.position.x,y=extension.position.y},direction=extension.direction}
end
local function params(def,force)
  return {name=def.name,position=def.position,direction=def.direction,force=force,
    raise_built=false,create_build_effect_smoke=false,snap_to_grid=false,
    build_check_type=defines.build_check_type.ghost_revive}
end
local function existing(surface,def,force)
  for _,entity in pairs(surface.find_entities_filtered{name=def.name,position=def.position,radius=0.05,force=force}) do
    if entity.valid and equal_position(entity.position,def.position) and entity.direction==def.direction then return entity end
  end
end
local function endpoint_at(rail,location)
  for _,direction in ipairs{defines.rail_direction.front,defines.rail_direction.back} do
    local endpoint=rail.get_rail_end(direction)
    local point=endpoint.location
    if point.direction==location.direction and point.rail_layer==location.rail_layer and equal_position(point.position,location.position) then return endpoint end
  end
end

-- A RailEnd target points BACK toward the gap: its direction is reversed for
-- the connector's arrival. A plain RailLocation already gives FORWARD arrival.
-- For a rail entity the nearer end is used as the incoming end.
function L.target_location(target,start_location)
  if not target then return nil,"A target rail or location is required." end
  if target.object_name=="LuaRailEnd" then
    if not target.valid then return nil,"The target rail end is invalid." end
    local result=copy_location(target.location)
    result.direction=(result.direction+8)%16
    return result,target.rail
  elseif target.object_name=="LuaEntity" then
    if not target.valid then return nil,"The target rail is invalid." end
    local a=target.get_rail_end(defines.rail_direction.front)
    local b=target.get_rail_end(defines.rail_direction.back)
    local selected=distance(a.location.position,start_location.position)<=distance(b.location.position,start_location.position) and a or b
    return L.target_location(selected,start_location)
  elseif target.position and target.direction~=nil then
    local result=copy_location(target)
    if type(result.position.x)~="number" or type(result.position.y)~="number" then return nil,"The target location needs numeric x and y coordinates." end
    result.rail_layer=result.rail_layer or start_location.rail_layer
    return result
  end
  return nil,"The connector target is not a rail end or RailLocation."
end

function L.plan(start_end,target,opts)
  opts=opts or {}
  if not start_end or not start_end.valid or not start_end.rail.valid then return nil,"The previous lane end is invalid." end
  local start=copy_location(start_end.location)
  local goal,target_rail=L.target_location(target,start)
  if not goal then return nil,target_rail end
  if goal.rail_layer~=start.rail_layer then return nil,"Lane connectors require both ends to be on the same rail layer." end
  local planner=opts.planner or "rail"
  local item=prototypes.item[planner]
  if not item or item.type~="rail-planner" then return nil,"The lane connector requires a rail planner item." end
  local max_nodes=math.max(1,math.min(opts.max_nodes or 500,1200))
  local max_length=math.max(4,math.min(opts.max_length or 128,256))
  local margin=math.max(8,math.min(opts.margin or 32,96))
  local max_distance=math.max(8,math.min(opts.max_distance or 96,192))
  if distance(start.position,goal.position)>max_distance then return nil,"Lane ends are farther apart than the connector search limit." end
  local surface,force=start_end.rail.surface,start_end.rail.force
  local owned={}
  local function cleanup()
    for i=#owned,1,-1 do if owned[i].valid then owned[i].destroy{raise_destroy=false} end end
    owned={}
  end
  local function create(def)
    local rail=surface.create_entity(params(def,force))
    if rail then owned[#owned+1]=rail end
    return rail
  end
  local function in_bounds(location)
    local p=location.position
    return p.x>=math.min(start.position.x,goal.position.x)-margin and p.x<=math.max(start.position.x,goal.position.x)+margin
       and p.y>=math.min(start.position.y,goal.position.y)-margin and p.y<=math.max(start.position.y,goal.position.y)+margin
       and distance(start.position,p)<=max_distance
  end
  local function heuristic(location)
    return distance(location.position,goal.position)+2*math.abs(turn(location.direction,goal.direction))
  end
  local ok,result,error=pcall(function()
    local initial={name=start_end.rail.name,position=start_end.rail.position,direction=start_end.rail.direction}
    local open={{shape=initial,kind=start_end.rail.type,location=start,g=0,f=heuristic(start),depth=0}}
    local best={[state_key(start,start_end.rail.type)]=0}
    local count=0
    local found
    while #open>0 and count<max_nodes do
      local index=1
      for i=2,#open do if open[i].f<open[index].f then index=i end end
      local node=table.remove(open,index)
      local key=state_key(node.location,node.kind)
      if node.g<=best[key] then
        count=count+1
        if equal_position(node.location.position,goal.position) and node.location.direction==goal.direction then found=node;break end
        if node.depth<64 then
          for _,extension in ipairs(N.extensions(node.shape,node.location,planner,force)) do
            if extension.goal.rail_layer==start.rail_layer and in_bounds(extension.goal) then
              local def=copy_def(extension)
              local kind=prototypes.entity[def.name].type
                  local g=node.g+extension.length
                  local next_key=state_key(extension.goal,kind)
                  if g<=max_length and (not best[next_key] or g<best[next_key]-0.001) then
                    best[next_key]=g
                    open[#open+1]={shape=def,kind=kind,location=copy_location(extension.goal),g=g,
                      f=g+heuristic(extension.goal)*1.15,parent=node,definition=def,depth=node.depth+1}
                  end
            end
          end
        end
      end
    end
    if not found then return nil,"No rail connector fits the two lane ends within the bounded search; leave more room beyond the corner or use a matching corner blueprint." end
    local reverse={}
    local node=found
    while node.definition do reverse[#reverse+1]=node.definition;node=node.parent end
    local rails={}
    for i=#reverse,1,-1 do rails[#rails+1]=reverse[i] end
    cleanup()
    -- Search uses native geometry. Validate the selected path again against the
    -- real world, with every search preview removed and no fast replacement.
    local reverse_build=start.rail_layer==defines.rail_layer.elevated and target_rail~=nil
    for index=1,#rails do
      local def=rails[reverse_build and (#rails-index+1) or index]
      if not existing(surface,def,force) then
        local possible=surface.can_place_entity(params(def,force)) or opts.ctx and D.possible(opts.ctx,def)
        if not possible or not create(def) then
          return nil,"The lane connector path is blocked or requires additional elevated supports."
        end
      end
    end
    if target_rail then
      local ending=#rails>0 and endpoint_at(existing(surface,rails[#rails],force),goal) or start_end
      local connected=false
      if ending then
        for _,connection in ipairs{defines.rail_connection_direction.straight,defines.rail_connection_direction.left,defines.rail_connection_direction.right} do
          local next_end=ending.make_copy()
          if next_end.move_forward(connection) and next_end.rail==target_rail then connected=true;break end
        end
      end
      if not connected then return nil,"The native planner could not attach the lane connector to the target rail." end
    end
    local answer={rails=rails,goal=goal,length=found.g,nodes=count,reverse_build=reverse_build}
    cleanup()
    return answer
  end)
  cleanup()
  if not ok then return nil,"Lane connector planning failed safely: "..tostring(result) end
  return result,error
end

return L
