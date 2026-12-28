local C=require("__railweaver__/scripts/construction")
local D=require("__railweaver__/scripts/clearing")
local B=require("__railweaver__/scripts/blueprints")
local E={}
local R=require("__railweaver__/scripts/roboports")
local function distance(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
local function option(ctx,name) return ctx.player.mod_settings["railweaver-"..name].value end
function E.connect(ctx,state,poles,quiet)
  for _,pole in ipairs(poles or {}) do if pole.valid and pole.type=="electric-pole" then
    local previous=state.last_pole
    if not previous or not previous.valid or previous.surface~=pole.surface or distance(previous.position,pole.position)>math.min(previous.prototype.get_max_wire_distance(previous.quality),pole.prototype.get_max_wire_distance(pole.quality)) then
      local best,d
      local reach=pole.prototype.get_max_wire_distance(pole.quality)
      for _,other in pairs(ctx.surface.find_entities_filtered{type="electric-pole",position=pole.position,radius=reach,force=ctx.force}) do
        if other~=pole then
          local span=distance(other.position,pole.position)
          if span<=math.min(reach,other.prototype.get_max_wire_distance(other.quality)) and (not d or span<d) then best=other;d=span end
        end
      end
      previous=best
    end
    C.connect_poles({pole},previous,{copper=true,red=option(ctx,"red-wire"),green=option(ctx,"green-wire")})
    state.last_pole=pole
    local copper=pole.get_wire_connector(defines.wire_connector_id.pole_copper,false)
    if not quiet and (not copper or #copper.connections==0) then
      if ctx.notify then ctx.notify("disconnected-pole","Placed "..pole.name.." at [gps="..pole.position.x..","..pole.position.y..","..pole.surface.name.."] without a connection to another pole.") end
    end
  end end
end
local function snap(proto,p)
  local ox=(proto.tile_width or 1)%2==1 and 0.5 or 0
  local oy=(proto.tile_height or 1)%2==1 and 0.5 or 0
  return {x=math.floor(p.x-ox+0.5)+ox,y=math.floor(p.y-oy+0.5)+oy}
end
local function viable(ctx,def)
  return C.find_existing(ctx,def) or ctx.surface.can_place_entity{name=def.name,position=def.position,direction=def.direction,force=ctx.force,build_check_type=defines.build_check_type.ghost_revive} or D.possible(ctx,def) or ctx.prepare_terrain and #D.blockers(ctx,def)==0
end
-- Walk the actual rail behind the proposed signal. A radius search alone
-- incorrectly suppresses signals on adjacent lanes in a multi-track corridor.
local function existing_signal_behind(ctx,rail,heading,travel,clearance,origin)
  local ending
  for _,rd in ipairs{0,1} do local e=rail.get_rail_end(rd);if e.location.direction==heading then ending=rail.get_rail_end(1-rd) end end
  if not ending then return end
  local walked=0;local seen={}
  for _=1,math.min(512,math.ceil(clearance)+16) do
    local current=ending.rail
    if seen[current.unit_number] then return end;seen[current.unit_number]=true
    do
      local e=travel==1 and current.get_rail_end(1-ending.direction) or ending
        for _,location in pairs{e.out_signal_location,e.alternative_out_signal_location} do
          if distance(location.position,origin)<clearance-0.01 then
            for _,signal in pairs(ctx.surface.find_entities_filtered{type={"rail-signal","rail-chain-signal"},position=location.position,radius=0.01,force=ctx.force}) do
              if signal.direction==location.direction and signal.rail_layer==location.rail_layer then return signal end
            end
          end
        end
    end
    local previous=ending.location.position
    local next_=ending.make_copy()
    if not next_.move_forward(defines.rail_connection_direction.straight) then
      next_=ending.make_copy()
      if not next_.move_forward(defines.rail_connection_direction.left) then next_=ending.make_copy();if not next_.move_forward(defines.rail_connection_direction.right) then return end end
    end
    walked=walked+distance(previous,next_.location.position)
    if walked>=clearance then return end
    ending=next_
  end
end
function E.place(ctx,state,template,plan,map)
  local group=state.accessories or {};state.accessories=group
  local signature=template.signature or template.slot
  local lane_state=group[signature] or {poles={},signals={}};group[signature]=lane_state
  local scheduled=option(ctx,"roboports") and R.place(ctx,state,lane_state,template,plan,E.connect) or {}
  if option(ctx,"poles") then
    for index,source in ipairs(template.managed_poles or {}) do
      if not scheduled[index] then
      local proto=prototypes.entity[source.name]
      local p=B.rotate(source.position,plan.rotation)
      local def={name=source.name,quality=source.quality,direction=((source.direction or 0)+plan.rotation)%16,position=snap(proto,{x=plan.origin.x+p.x,y=plan.origin.y+p.y})}
      local s=lane_state.poles[index] or {};lane_state.poles[index]=s
      local reach=proto.get_max_wire_distance(source.quality or "normal")
      if option(ctx,"red-wire") or option(ctx,"green-wire") then reach=math.min(reach,proto.get_max_circuit_wire_distance(source.quality or "normal")) end
      local function build(candidate)
        if not candidate then return false end
        local result=C.build_batch(ctx,{candidate})
        if result.ok then E.connect(ctx,state,result.entities);s.entity=result.entities[1] or result.reused[1]
        else s.entity=nil end
        -- Missing materials create a queued ghost; its scheduled position still
        -- counts, preventing a new ghost at every subsequent rail position.
        if result.ok or result.error:find("Missing",1,true) then s.position={x=candidate.position.x,y=candidate.position.y};return true end
        state.extra_note=result.error;return false
      end
      if s.entity then
        if s.entity.valid then s.position=s.entity.position
        else s.entity=nil;s.position=nil;s.candidate=nil end
      end
      do
        local nearest,span
        local angle=plan.heading*math.pi/8;local fx,fy=math.sin(angle),-math.cos(angle)
        local last_projection=s.position and ((s.position.x-def.position.x)*fx+(s.position.y-def.position.y)*fy) or -math.huge
        for _,pole in pairs(ctx.surface.find_entities_filtered{type="electric-pole",position=def.position,radius=reach,force=ctx.force}) do
          local d=distance(pole.position,def.position)
          local projection=(pole.position.x-def.position.x)*fx+(pole.position.y-def.position.y)*fy
          if projection<=0.01 and projection>=-reach and projection>last_projection+0.01 and d<=math.min(reach,pole.prototype.get_max_wire_distance(pole.quality)) and (not span or d<span) then nearest=pole;span=d end
        end
        if nearest then E.connect(ctx,state,{nearest},true);s.entity=nearest;s.position=nearest.position end
      end
      if not s.position then
        if viable(ctx,def) then build(def) end
      elseif distance(s.position,def.position)>reach+0.001 then
        if s.candidate and distance(s.position,s.candidate.position)<=reach+0.001 then build(s.candidate)
        elseif viable(ctx,def) then build(def) end
      end
      if s.position and distance(s.position,def.position)<=reach+0.001 and viable(ctx,def) then s.candidate=def end
    end
  end
    end
  if option(ctx,"signals") then
    local clearance=7*(option(ctx,"signal-wagons")+1)
    for i,lane in ipairs(template.lanes or {}) do
      local rail=map[lane.source.entity_number]
      if rail and rail.valid and lane.travel~=0 then
        local desired=(plan.heading+(lane.travel==-1 and 8 or 0))%16
        for _,rd in ipairs{0,1} do
          local ending=rail.get_rail_end(rd)
          if ending.location.direction==desired then
            local location=ending.out_signal_location or ending.alternative_out_signal_location
            if location then
              local last=lane_state.signals[i]
              if not last or distance(last,location.position)>=clearance-0.001 then
                local existing=existing_signal_behind(ctx,rail,plan.heading,lane.travel,clearance,location.position)
                if existing then lane_state.signals[i]=existing.position
                else
                  local result=C.build_batch(ctx,{{name="rail-signal",quality=lane.signal_quality,position=location.position,direction=location.direction,rail_layer=location.rail_layer}})
                  if result.ok or result.error:find("Missing",1,true) then lane_state.signals[i]={x=location.position.x,y=location.position.y}
                  else state.extra_note=result.error end
                end
              end
            end
          end
        end
      end
    end
  end
end
return E
