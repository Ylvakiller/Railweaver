-- Blueprint metadata stays plain Lua data in storage. A short-lived script
-- inventory is reconstructed only while placing a block, preserving native
-- entity settings, module requests, qualities, tiles and wire definitions.
local B = {}
local F=require("__railweaver__/scripts/landfill")
local P=require("__railweaver__/scripts/layouts")
local deepcopy = require("util").table.deepcopy
local EPSILON = 1 / 256
local Q=require("__railweaver__/scripts/probes")
local rail_types = {
  ["straight-rail"]=true, ["half-diagonal-rail"]=true,
  ["curved-rail-a"]=true, ["curved-rail-b"]=true, ["rail-ramp"]=true,
  ["elevated-straight-rail"]=true, ["elevated-half-diagonal-rail"]=true,
  ["elevated-curved-rail-a"]=true, ["elevated-curved-rail-b"]=true
}

local function position(value)
  return {x=value.x or value[1], y=value.y or value[2]}
end

local function same_position(a,b)
  return math.abs(a.x-b.x)<EPSILON and math.abs(a.y-b.y)<EPSILON
end

local function rotate(p,direction)
  local turns=(direction % 16)/4
  if turns==0 then return {x=p.x,y=p.y} end
  if turns==1 then return {x=-p.y,y=p.x} end
  if turns==2 then return {x=-p.x,y=-p.y} end
  return {x=p.y,y=-p.x}
end

local function selected_entities(entities,reference_numbers,omit,managed,ports,supports)
  local result=deepcopy(entities)
  if not omit and not managed then return result end
  local kept={};local allowed={}
  for _,entity in ipairs(result) do
    local kind=prototypes.entity[entity.name].type
    if not (omit and reference_numbers[entity.entity_number]) and not (managed and (kind=="electric-pole" or kind=="rail-signal" or kind=="rail-chain-signal" or ports and kind=="roboport" or supports and kind=="rail-support")) then kept[#kept+1]=entity;allowed[entity.entity_number]=true end
  end
  for _,entity in ipairs(kept) do
    if entity.wires then
      local wires={}
      for _,wire in ipairs(entity.wires) do if allowed[wire[1]] and allowed[wire[3]] then wires[#wires+1]=wire end end
      entity.wires=wires
    end
  end
  return kept
end

-- build_blueprint recentres its contents around an internally calculated
-- pivot. That pivot changes with entity mix and with rails omitted. Calibrate
-- actual native ghosts once instead of approximating its bounding-box rules.
local function calibrate(surface,export,entities,marker,anchor,reference_numbers,span,force,ports)
  local inventory=game.create_inventory(1)
  local ok,result=pcall(function()
    local item=inventory[1]
    if item.import_stack(export)==1 then error("The blueprint export could not be restored.") end
    item.blueprint_absolute_snapping=false;item.blueprint_snap_to_grid=nil
    local origin={x=4096,y=4096}
    surface.request_to_generate_chunks(origin,math.ceil(span/64)+4)
    surface.force_generate_chunk_requests()
    local offsets={full={},accessories={},managed={}}
    local modes={"full","accessories","managed"}
    if prototypes.entity[anchor.name].type=="elevated-straight-rail" then modes[#modes+1]="managed_supports";offsets.managed_supports={} end
    local has_ports=false;for _,e in ipairs(entities) do if prototypes.entity[e.name].type=="roboport" then has_ports=true end end
    if has_ports and not ports then
      modes[#modes+1]="managed_no_roboports";offsets.managed_no_roboports={}
      if offsets.managed_supports then modes[#modes+1]="managed_supports_no_roboports";offsets.managed_supports_no_roboports={} end
    end
    for _,mode in ipairs(modes) do
      local managed=mode=="managed" or mode=="managed_no_roboports" or mode=="managed_supports" or mode=="managed_supports_no_roboports"
      local reference=managed and anchor or marker
      local content=selected_entities(entities,reference_numbers,mode=="accessories",managed,ports or mode=="managed_no_roboports" or mode=="managed_supports_no_roboports",mode=="managed_supports" or mode=="managed_supports_no_roboports")
      for _,entity in ipairs(content) do
        if entity.entity_number==reference.entity_number then
          entity.tags=entity.tags or {};entity.tags.railweaver_calibration_marker=true
        end
      end
      item.set_blueprint_entities(content,false)
      for _,rotation in ipairs{0,4,8,12} do
        local ghosts=item.build_blueprint{surface=surface,force=force,position=origin,direction=rotation,
          build_mode=defines.build_mode.forced,skip_fog_of_war=false}
        local marked
        for _,ghost in ipairs(ghosts) do
          if ghost.valid and ghost.type=="entity-ghost" and ghost.tags and ghost.tags.railweaver_calibration_marker then marked=ghost end
        end
        if not marked then
          for _,ghost in ipairs(ghosts) do if ghost.valid then ghost.destroy() end end
          error("The blueprint could not be calibrated with its chain marker.")
        end
        local relative=rotate({x=reference.position.x-anchor.position.x,y=reference.position.y-anchor.position.y},rotation)
        offsets[mode][rotation]={x=marked.position.x-origin.x-relative.x,y=marked.position.y-origin.y-relative.y}
        for _,ghost in ipairs(ghosts) do if ghost.valid then ghost.destroy() end end
      end
    end
    return offsets
  end)
  inventory.destroy()
  if not ok then error(result) end
  return result
end

local function source_blueprint(input,player)
  if not input or not input.valid then return nil,"Hold a blueprint or blueprint book first." end
  if input.object_name=="LuaPlayer" then
    player=input
    input=player.cursor_record or player.cursor_stack
    if not input or not input.valid then return nil,"Hold a blueprint or blueprint book first." end
  end
  for depth=1,16 do
    if input.object_name=="LuaRecord" then
      if input.type=="blueprint" then return input,player end
      if input.type~="blueprint-book" or not player then return nil,"Select a blueprint inside the book first." end
      input=input.get_selected_record(player)
    else
      if not input.valid_for_read then return nil,"Hold a blueprint or blueprint book first." end
      if input.is_blueprint then return input,player end
      if not input.is_blueprint_book then return nil,"The held item is not a blueprint." end
      local inventory=input.get_inventory(defines.inventory.item_main)
      local index=input.active_index
      if not inventory or not index or index<1 or index>#inventory then return nil,"Select a blueprint inside the book first." end
      input=inventory[index]
    end
    if not input or not input.valid then return nil,"The selected blueprint book entry is empty." end
  end
  return nil,"Blueprint books are nested too deeply. Hold the blueprint itself."
end

-- Resolve the marker against the engine's real signal sockets rather than a
-- nearest-rail heuristic, which picks the wrong line in double-track layouts.
local function analyze(entities,marker,force,export,converted,span,ports)
  local surface_name=Q.name("blueprint-analysis")
  local surface=game.create_surface(surface_name,{
    default_enable_all_autoplace_controls=false,
    autoplace_settings={entity={treat_missing_as_default=false,settings={}},decorative={treat_missing_as_default=false,settings={}}}
  })
  surface.generate_with_lab_tiles=true
  surface.ignore_surface_conditions=true
  local ok,result,why=pcall(function()
    local made={}
    local number_by_unit={}
    for _,entity in ipairs(entities) do
      local prototype=prototypes.entity[entity.name]
      if prototype and (rail_types[prototype.type] or prototype.type=="rail-support") then
        surface.request_to_generate_chunks(entity.position,1)
      end
    end
    surface.force_generate_chunk_requests()
    -- Supports first: actual elevated rail validity can depend on them.
    for _,entity in ipairs(entities) do
      local prototype=prototypes.entity[entity.name]
      if prototype and prototype.type=="rail-support" then
        surface.create_entity{name=entity.name,position=entity.position,direction=entity.direction or 0,force=force,quality=entity.quality}
      end
    end
    for _,entity in ipairs(entities) do
      local prototype=prototypes.entity[entity.name]
      if prototype and rail_types[prototype.type] then
        local actual=surface.create_entity{name=entity.name,position=entity.position,direction=entity.direction or 0,force=force,quality=entity.quality}
        if not actual then return nil,"A blueprint rail could not be analyzed; include its required supports and use modern rails." end
        if not same_position(actual.position,entity.position) then
          return nil,"A blueprint rail is off its native rail grid. Recreate the blueprint from placed rails."
        end
        made[#made+1]={actual=actual,source=entity}
        if actual.unit_number then number_by_unit[actual.unit_number]=entity.entity_number end
      end
    end
    local wanted_layer=marker.rail_layer=="elevated" and defines.rail_layer.elevated or defines.rail_layer.ground
    local candidates={}
    local function matches(location)
      return location and location.direction==(marker.direction or 0)
        and location.rail_layer==wanted_layer and same_position(location.position,marker.position)
    end
    for _,rail in ipairs(made) do
      for _,ending in ipairs{defines.rail_direction.front,defines.rail_direction.back} do
        local endpoint=rail.actual.get_rail_end(ending)
        if matches(endpoint.out_signal_location) or matches(endpoint.alternative_out_signal_location) then
          candidates[#candidates+1]={rail=rail,heading=endpoint.location.direction,layer=endpoint.location.rail_layer}
        elseif matches(endpoint.in_signal_location) or matches(endpoint.alternative_in_signal_location) then
          candidates[#candidates+1]={rail=rail,heading=(endpoint.location.direction+8)%16,layer=endpoint.location.rail_layer}
        end
      end
    end
    if #candidates~=1 then
      return nil,#candidates==0 and "The chain signal is not attached to a blueprint rail. Capture a placed signal and its rail."
        or "The chain signal matches more than one blueprint rail. Move the marker to an unambiguous rail socket."
    end
    local selected=candidates[1]
    -- Connected reference-line rails may optionally be omitted during relative
    -- accessory placement while the live rail planner supplies the main line.
    local reference_numbers={}
    local queue={selected.rail.actual};local visited={};local head=1
    while head<=#queue do
      local rail=queue[head];head=head+1
      if rail.unit_number and not visited[rail.unit_number] then
        visited[rail.unit_number]=true
        local number=number_by_unit[rail.unit_number]
        if number then reference_numbers[number]=true end
        for _,ending in ipairs{defines.rail_direction.front,defines.rail_direction.back} do
          for _,connection in ipairs{defines.rail_connection_direction.left,defines.rail_connection_direction.straight,defines.rail_connection_direction.right} do
            local other=rail.get_connected_rail{rail_direction=ending,rail_connection_direction=connection}
            if other and other.unit_number and number_by_unit[other.unit_number] and not visited[other.unit_number] then queue[#queue+1]=other end
          end
        end
      end
    end
    local offsets=calibrate(surface,export,converted,marker,selected.rail.source,reference_numbers,span,force,ports)
    local a=selected.rail.source.position
    local angle=selected.heading*math.pi/8
    local fx,fy=math.sin(angle),-math.cos(angle)
    local rx,ry=-fy,fx
    local lanes,groups={},{}
    local rail_length=0
    for _,r in ipairs(made) do
      if reference_numbers[r.source.entity_number] then
        local f,b=r.actual.get_rail_end(0).location.position,r.actual.get_rail_end(1).location.position
        rail_length=rail_length+math.sqrt((f.x-b.x)^2+(f.y-b.y)^2)
      end
      if r.actual.type==selected.rail.actual.type and r.actual.type:find("straight%-rail") and r.actual.direction%8==selected.rail.actual.direction%8 then
        local dx,dy=r.source.position.x-a.x,r.source.position.y-a.y
        local lateral=dx*rx+dy*ry;local k=math.floor(lateral*256+0.5)
        local g=groups[k]
        if not g then g={name=r.source.name,quality=r.source.quality or "normal",offset=lateral,travel=0,source=deepcopy(r.source),longitudinal=math.abs(dx*fx+dy*fy)};groups[k]=g;lanes[#lanes+1]=g end
        if math.abs(dx*fx+dy*fy)<g.longitudinal then g.source=deepcopy(r.source);g.longitudinal=math.abs(dx*fx+dy*fy) end
        for _,signal in ipairs(entities) do
          local t=prototypes.entity[signal.name].type
          if t=="rail-signal" or t=="rail-chain-signal" then
            for _,rd in ipairs{0,1} do
              local e=r.actual.get_rail_end(rd)
              local function hit(s) return s and same_position(s.position,signal.position) and s.direction==(signal.direction or 0) end
              local out=hit(e.out_signal_location) or hit(e.alternative_out_signal_location)
              local incoming=hit(e.in_signal_location) or hit(e.alternative_in_signal_location)
              if out or incoming then
                local h=(e.location.direction+(incoming and 8 or 0))%16
                g.travel=h==selected.heading and 1 or h==(selected.heading+8)%16 and -1 or 0
                g.signal_quality=signal.quality or "normal"
              end
            end
          end
        end
      end
    end
    table.sort(lanes,function(l,r) return l.offset<r.offset end)
    local low,high=math.huge,-math.huge
    for _,r in ipairs(made) do for _,rd in ipairs{0,1} do
      local p=r.actual.get_rail_end(rd).location.position
      local projection=p.x*fx+p.y*fy;low=math.min(low,projection);high=math.max(high,projection)
    end end
    local driving_lane;for i,l in ipairs(lanes) do if math.abs(l.offset)<0.01 then driving_lane=i end end
    return {anchor=deepcopy(selected.rail.source),heading=selected.heading,native_offsets=offsets,
      lanes=lanes,driving_lane=driving_lane,rail_length=rail_length,rail_extent={low=low,high=high},
      layer=selected.layer==defines.rail_layer.elevated and "elevated" or "ground",
      reference_rail_numbers=reference_numbers}
  end)
  if surface.valid then game.delete_surface(surface) end
  if not ok then return nil,"Blueprint analysis failed: "..tostring(result) end
  return result,why
end

function B.import(input,opts)
  opts=opts or {}
  local source,player_or_error=source_blueprint(input,opts.player)
  if not source then return nil,player_or_error end
  local player=player_or_error
  if not source.is_blueprint_setup() then return nil,"The selected blueprint is empty." end
  local entities=source.get_blueprint_entities() or {}
  local tiles=source.get_blueprint_tiles() or {}
  if #entities>4096 then return nil,"Use a blueprint with at most 4096 entities." end
  if #tiles>16384 then return nil,"Use a blueprint with at most 16384 paving tiles per block." end
  local marker
  local minimum={x=math.huge,y=math.huge};local maximum={x=-math.huge,y=-math.huge}
  for _,entity in ipairs(entities) do
    local prototype=prototypes.entity[entity.name]
    if not prototype then return nil,"Missing blueprint entity prototype: "..entity.name end
    if prototype.type=="rail-chain-signal" then
      if marker then return nil,"Use exactly one chain signal to mark the driving track; use normal signals elsewhere." end
      marker=entity
    end
    minimum.x=math.min(minimum.x,entity.position.x);minimum.y=math.min(minimum.y,entity.position.y)
    maximum.x=math.max(maximum.x,entity.position.x);maximum.y=math.max(maximum.y,entity.position.y)
  end
  if not marker then return nil,"Add one chain signal on the track that the train should follow." end
  for _,tile in ipairs(tiles) do
    minimum.x=math.min(minimum.x,tile.position.x);minimum.y=math.min(minimum.y,tile.position.y)
    maximum.x=math.max(maximum.x,tile.position.x);maximum.y=math.max(maximum.y,tile.position.y)
  end
  if maximum.x-minimum.x>2048 or maximum.y-minimum.y>2048 then return nil,"Use a blueprint no wider or taller than 2048 tiles." end
  local export=source.object_name=="LuaRecord" and source.export_record() or source.export_stack()
  local converted=deepcopy(entities)
  for _,entity in ipairs(converted) do
    if entity.entity_number==marker.entity_number then entity.name="rail-signal" end
  end
  local analysis,why=analyze(entities,marker,opts.force or (player and player.force) or "player",export,converted,
    math.max(maximum.x-minimum.x,maximum.y-minimum.y),not source.blueprint_snap_to_grid)
  if not analysis then return nil,why end
  local anchor=analysis.anchor
  anchor.type=prototypes.entity[anchor.name].type
  anchor.direction=anchor.direction or 0
  local curved=anchor.type:find("curved%-rail")~=nil
  local radians=analysis.heading*math.pi/8
  local forward={x=math.sin(radians),y=-math.cos(radians)}
  local low,high=math.huge,-math.huge
  for _,entity in ipairs(entities) do
    local projection=entity.position.x*forward.x+entity.position.y*forward.y
    low=math.min(low,projection);high=math.max(high,projection)
  end
  local template={export=export,entities=converted,tiles=deepcopy(tiles),
    marker=deepcopy(marker),anchor=anchor,heading=analysis.heading,layer=analysis.layer,
    diagonal=analysis.heading%4~=0,curved=curved,
    snap=source.blueprint_snap_to_grid and deepcopy(source.blueprint_snap_to_grid) or nil,
    absolute=source.blueprint_absolute_snapping,
    grid_offset=source.blueprint_position_relative_to_grid and deepcopy(source.blueprint_position_relative_to_grid) or nil,
    label=source.label or "Rail layout",bounds={minimum=minimum,maximum=maximum},
    repeat_distance=math.max(2,analysis.rail_length),reference_rail_numbers=analysis.reference_rail_numbers,
    lanes=analysis.lanes,driving_lane=analysis.driving_lane,rail_length=analysis.rail_length,rail_extent=analysis.rail_extent,
    native_offsets=analysis.native_offsets}
  template.slot=B.select_slot(template)
  B.configure(template)
  P.describe(template)
  return template
end

function B.configure(template)
  template.managed_poles={};template.managed_roboports={};template.managed_supports={};template.has_roboports=false;template.linear_corridor=#template.lanes>0
  for _,entity in ipairs(template.entities) do
    local proto=prototypes.entity[entity.name];local kind=proto and proto.type or ""
    if kind=="roboport" then template.has_roboports=true end
    if kind=="rail-support" then template.managed_supports[#template.managed_supports+1]=deepcopy(entity) end
    if kind=="electric-pole" then template.managed_poles[#template.managed_poles+1]=deepcopy(entity)
    elseif kind=="roboport" and not template.snap then template.managed_roboports[#template.managed_roboports+1]=deepcopy(entity)
    elseif not (kind=="rail-support" and not template.snap) and kind~="rail-signal" and kind~="rail-chain-signal" and (kind~=template.anchor.type or (entity.direction or 0)%8~=template.anchor.direction%8) then template.linear_corridor=false end
  end
  local a=template.heading*math.pi/8;local fx,fy=math.sin(a),-math.cos(a)
  local function ordered(left,right)
    local lx,ly=left.position.x-template.anchor.position.x,left.position.y-template.anchor.position.y
    local rx,ry=right.position.x-template.anchor.position.x,right.position.y-template.anchor.position.y
    local l,r=-lx*fy+ly*fx,-rx*fy+ry*fx
    if math.abs(l-r)>0.01 then return l<r end
    l,r=lx*fx+ly*fy,rx*fx+ry*fy
    if math.abs(l-r)>0.01 then return l<r end
    return left.entity_number<right.entity_number
  end
  table.sort(template.managed_poles,ordered);table.sort(template.managed_roboports,ordered)
  template.roboport_policy=2;template.support_policy=1
end
function B.upgrade(template,force)
  if template.roboport_policy==2 and (template.layer~="elevated" or template.support_policy==1) then return template end
  local port=false
  for _,e in ipairs(template.entities) do if prototypes.entity[e.name] and prototypes.entity[e.name].type=="roboport" then port=true end end
  if not port and template.layer~="elevated" then B.configure(template);template.lookahead_lengths=nil;return template end
  local inv=game.create_inventory(1)
  local ok,result,why=pcall(function()
    if inv[1].import_stack(template.export)~=0 then return nil,"Could not restore stored roboport layout" end
    return B.import(inv[1],{force=force})
  end)
  inv.destroy()
  if not ok then return nil,tostring(result) end
  if result then result.automatic=template.automatic end
  return result,why
end
-- A one-entity native blueprint keeps roboport control settings and item
-- requests while allowing its spacing to be independent of the rail row.
function B.roboport_ghost(ctx,source,def)
  local inv=game.create_inventory(1)
  local ok,result=pcall(function()
    local item=inv[1];item.set_stack{name="blueprint"}
    local e=deepcopy(source);e.entity_number=1;e.position={x=0,y=0};e.direction=def.direction;e.quality=def.quality
    e.wires=nil;e.connections=nil;e.neighbours=nil
    item.set_blueprint_entities({e},false)
    local ghosts=item.build_blueprint{surface=ctx.surface,force=ctx.force,position=def.position,direction=0,build_mode=defines.build_mode.forced,skip_fog_of_war=false}
    for _,g in pairs(ghosts) do
      if g.valid and g.type=="entity-ghost" and g.ghost_name==def.name then
        if not same_position(g.position,def.position) then g.destroy();error("Roboport did not align with its native footprint") end
        return g
      end
    end
    return nil
  end)
  inv.destroy()
  if not ok then return nil,tostring(result) end
  return result,result and nil or "Roboport blueprint position is blocked"
end

-- Preflight the export in a temporary stack, so a missing prototype or an
-- invalid stored string cannot damage the player's empty blueprint.
function B.copy_to_empty(template,target)
  if not target or not target.valid_for_read or not target.is_blueprint or target.is_blueprint_setup() then
    return false,"Hold an empty blueprint to copy this cell."
  end
  local inventory=game.create_inventory(1)
  local ok,result=pcall(function()
    if inventory[1].import_stack(template.export)~=0 then error("The stored blueprint could not be restored completely.") end
    assert(target.set_stack(inventory[1]),"Could not copy into the held blueprint.")
    return true
  end)
  inventory.destroy()
  return ok and result or false,not ok and tostring(result) or nil
end

function B.select_slot(template)
  if template.curved then
    local kind=template.anchor.type:find("curved%-rail%-a") and "A" or "B"
    return template.layer.."-curve-"..kind.."-"..((template.anchor.direction or 0)%4).."-"..(template.heading%4)
  end
  if template.anchor.type=="rail-ramp" then return template.layer.."-ramp-"..(template.heading%4) end
  if template.anchor.type:find("half%-diagonal") then
    return template.layer.."-half-diagonal-"..(template.anchor.direction%4).."-"..(template.heading%4)
  end
  return template.layer..(template.diagonal and "-diagonal" or "-cardinal")
end

function B.placement(template,target,heading,opts)
  opts=opts or {}
  if not template or not template.anchor then return nil,"No blueprint template is loaded." end
  local actual=target and target.object_name=="LuaEntity" and target or nil
  if actual and not actual.valid then return nil,"The reference rail no longer exists." end
  local target_position=position(actual and actual.position or target)
  heading=heading or template.heading
  local rotation=(heading-template.heading)%16
  if rotation%4~=0 then return nil,"A separate template is required for this rail heading; whole blueprints rotate in 90-degree steps." end
  if actual then
    if actual.type~=template.anchor.type then return nil,"The blueprint reference rail shape does not match this rail." end
    local expected=((template.anchor.direction or 0)+rotation)%16
    local modulus=actual.type:find("straight%-rail") and 8 or 16
    if expected%modulus~=actual.direction%modulus then return nil,"The blueprint rail is the wrong curve hand or rail-grid phase." end
  end
  local source_offset=rotate(template.anchor.position,rotation)
  local origin={x=target_position.x-source_offset.x,y=target_position.y-source_offset.y}
  local mode=opts.auto_supports and (opts.include_roboports==false and template.snap and template.has_roboports and "managed_supports_no_roboports" or "managed_supports") or opts.managed and (opts.include_roboports==false and template.snap and template.has_roboports and "managed_no_roboports" or "managed") or opts.omit_reference_rails and "accessories" or "full"
  local offset=template.native_offsets and template.native_offsets[mode][rotation]
  if not offset then return nil,"Reload this blueprint to calibrate its native placement pivot." end
  local native_position={x=target_position.x-offset.x,y=target_position.y-offset.y}
  local grid_origin
  if opts.use_grid~=false and template.snap then
    local swapped=rotation%8~=0
    local size={x=swapped and template.snap.y or template.snap.x,y=swapped and template.snap.x or template.snap.y}
    if size.x<=0 or size.y<=0 then return nil,"The blueprint snapping grid must be positive." end
    grid_origin=template.absolute and rotate(template.grid_offset or {x=0,y=0},rotation)
      or (opts.grid_origin and position(opts.grid_origin)) or deepcopy(origin)
    for _,axis in ipairs{"x","y"} do
      local cell=(origin[axis]-grid_origin[axis])/size[axis]
      if math.abs(cell-math.floor(cell+0.5))*size[axis]>=EPSILON then
        return nil,"Waiting for the blueprint snapping grid.","off-grid"
      end
    end
  end
  local key=math.floor(origin.x*256+0.5)..":"..math.floor(origin.y*256+0.5)..":"..rotation
  return {position=native_position,origin=origin,rotation=rotation,key=key,
    anchor=target_position,heading=heading,grid_origin=grid_origin}
end

local function omitted_fill_positions(template,plan,opts)
  local positions={}
  if opts.include_landfill~=false then return positions end
  for _,tile in ipairs(template.tiles or {}) do
    if F.is_fill(tile.name) then
      local p=rotate({x=tile.position.x+0.5,y=tile.position.y+0.5},plan.rotation)
      positions[#positions+1]={x=math.floor(plan.origin.x+p.x)+0.5,y=math.floor(plan.origin.y+p.y)+0.5}
    end
  end
  return positions
end
-- Native blueprint placement can skip an obstructed entity without returning a
-- ghost. Inspect the complete requested block so callers can retry those gaps.
function B.inspect(template,surface,force,plan,opts)
  opts=opts or {}
  local result={complete=true,missing=0,ghosts={},entities={},entity_map={}}
  local seen={}
  local function quality(value) return type(value)=="string" and value or value and value.name or "normal" end
  local function add_ghost(ghost)
    if not seen[ghost] then seen[ghost]=true;result.ghosts[#result.ghosts+1]=ghost end
  end
  for _,source in ipairs(selected_entities(template.entities,template.reference_rail_numbers,opts.omit_reference_rails,opts.managed,not template.snap or opts.include_roboports==false,opts.auto_supports)) do
    local offset=rotate(source.position,plan.rotation)
    local point={x=plan.origin.x+offset.x,y=plan.origin.y+offset.y}
    local direction=((source.direction or 0)+plan.rotation)%16
    local kind=prototypes.entity[source.name].type
    local modulus=(kind:find("straight%-rail") or kind=="rail-support") and 8 or 16
    local found
    local function matches(entity,ghost)
      if quality(entity.quality)~=quality(source.quality) then return false end
      if prototypes.entity[source.name].supports_direction and entity.direction%modulus~=direction%modulus then return false end
      if kind=="rail-signal" or kind=="rail-chain-signal" then
        local layer=source.rail_layer=="elevated" and defines.rail_layer.elevated or defines.rail_layer.ground
        if not ghost and entity.rail_layer~=layer then return false end
      end
      return true
    end
    for _,entity in pairs(surface.find_entities_filtered{name=source.name,position=point,radius=EPSILON,force=force}) do
      if matches(entity,false) then
        found=entity;result.entities[#result.entities+1]=entity;result.entity_map[source.entity_number]=entity;break
      end
    end
    if not found then
      for _,ghost in pairs(surface.find_entities_filtered{type="entity-ghost",ghost_name=source.name,position=point,radius=EPSILON,force=force}) do
        if matches(ghost,true) then found=ghost;add_ghost(ghost);break end
      end
    end
    if not found then result.missing=result.missing+1 end
  end
  for _,source in ipairs(template.tiles or {}) do
    if opts.include_landfill~=false or not F.is_fill(source.name) then
    local offset=rotate({x=source.position.x+0.5,y=source.position.y+0.5},plan.rotation)
    local point={x=math.floor(plan.origin.x+offset.x),y=math.floor(plan.origin.y+offset.y)}
    if surface.get_tile(point).name~=source.name then
      local found
      for _,ghost in pairs(surface.find_entities_filtered{type="tile-ghost",position={point.x+0.5,point.y+0.5},radius=0.1,force=force}) do
        if ghost.ghost_name==source.name then found=ghost;add_ghost(ghost);break end
      end
      if not found then result.missing=result.missing+1 end
    end
    end
  end
  result.complete=result.missing==0
  return result
end

function B.apply(template,surface,force,target,heading,opts)
  opts=opts or {}
  local plan,why,code=B.placement(template,target,heading,opts)
  if not plan then return nil,why,code end
  local inventory=game.create_inventory(1)
  local ok,result=pcall(function()
    local stack=inventory[1]
    if stack.import_stack(template.export)==1 then error("The stored blueprint could not be imported.") end
    stack.blueprint_absolute_snapping=false
    stack.blueprint_snap_to_grid=nil
    local entities=selected_entities(template.entities,template.reference_rail_numbers,opts.omit_reference_rails,opts.managed,not template.snap or opts.include_roboports==false,opts.auto_supports)
    stack.set_blueprint_entities(entities,false)
    local omitted=omitted_fill_positions(template,plan,opts)
    local existing={}
    for index,point in ipairs(omitted) do
      existing[index]={}
      for _,ghost in pairs(surface.find_entities_filtered{type="tile-ghost",position=point,radius=0.1}) do
        existing[index][#existing[index]+1]={name=ghost.ghost_name,force=ghost.force}
      end
    end
    local ghosts=stack.build_blueprint{surface=surface,force=force,position=plan.position,direction=plan.rotation,
      build_mode=opts.build_mode or defines.build_mode.normal,skip_fog_of_war=false,
      by_player=opts.player,raise_built=opts.raise_built or false}
    -- Keep the original native pivot; removing tiles before placement can move
    -- it. Remove only newly created fill ghosts, preserving pre-existing plans.
    for index,point in ipairs(omitted) do
      for _,ghost in pairs(surface.find_entities_filtered{type="tile-ghost",position=point,radius=0.1,force=force}) do
        local keep=false
        for _,prior in ipairs(existing[index]) do if ghost.ghost_name==prior.name and ghost.force==prior.force then keep=true end end
        if not keep and F.is_fill(ghost.ghost_name) then ghost.destroy() end
      end
      -- Native placement can replace the LuaEntity wrapper of a tile ghost.
      -- Preserve the prior plan by tile name/force/position rather than identity.
      for _,prior in ipairs(existing[index]) do
        local found=false
        for _,ghost in pairs(surface.find_entities_filtered{type="tile-ghost",position=point,radius=0.1,force=prior.force}) do
          if ghost.ghost_name==prior.name then found=true end
        end
        if not found then surface.create_entity{name="tile-ghost",inner_name=prior.name,position=point,force=prior.force} end
      end
    end
    local inspection=B.inspect(template,surface,force,plan,opts)
    plan.ghosts=inspection.ghosts;plan.entities=inspection.entities;plan.entity_map=inspection.entity_map
    plan.complete=inspection.complete;plan.missing=inspection.missing
    return plan
  end)
  inventory.destroy()
  if not ok then return nil,"Blueprint placement failed: "..tostring(result) end
  return result
end

B.rotate=rotate
return B
