-- Derive the two diagonal rail-grid phases for a simple straight corridor.
-- Entities are captured from native rails/sockets; arbitrary machines and
-- paving still need explicit blueprints because Factorio cannot rotate those
-- complete layouts by 45 degrees.
local B=require("__railweaver__/scripts/blueprints")
local G={};local Q=require("__railweaver__/scripts/probes")
function G.diagonal(template,heading,force)
  if not template.linear_corridor or #template.tiles>0 or template.diagonal then return end
  for _,lane in ipairs(template.lanes) do if math.abs(lane.offset)>80 then return nil,"Corridors wider than 160 tiles need explicit diagonal blueprints." end end
  for _,pole in ipairs(template.managed_poles) do if math.abs(pole.position.x-template.anchor.position.x)+math.abs(pole.position.y-template.anchor.position.y)>80 then return nil,"This pole layout needs an explicit diagonal blueprint." end end
  local name=Q.name("diagonal-layout")
  local surface=game.create_surface(name,{default_enable_all_autoplace_controls=false})
  surface.generate_with_lab_tiles=true;surface.ignore_surface_conditions=true
  surface.request_to_generate_chunks({0,0},3);surface.force_generate_chunk_requests()
  local inventory=game.create_inventory(1)
  local ok,result,why=pcall(function()
    local sx=heading==2 and 1 or -1
    local function at(lateral,longitudinal) return {x=1+sx*lateral+longitudinal,y=1+lateral-sx*longitudinal} end
    for _,lane in ipairs(template.lanes) do
      local rail=assert(surface.create_entity{name=lane.name,position=at(lane.offset,0),direction=heading,quality=lane.quality,force=force})
      local travel=lane.travel
      if lane.offset==0 then travel=1 end
      if travel~=0 then for _,rd in ipairs{0,1} do
        local ending=rail.get_rail_end(rd)
        if ending.location.direction==(heading+(travel==-1 and 8 or 0))%16 then
          local socket=ending.out_signal_location or ending.alternative_out_signal_location
          if socket then assert(surface.create_entity{name=lane.offset==0 and "rail-chain-signal" or "rail-signal",position=socket.position,direction=socket.direction,rail_layer=socket.rail_layer,quality=lane.signal_quality,force=force}) end
        end
      end end
    end
    local angle=template.heading*math.pi/8;local fx,fy=math.sin(angle),-math.cos(angle)
    for _,source in ipairs(template.managed_poles) do
      local dx,dy=source.position.x-template.anchor.position.x,source.position.y-template.anchor.position.y
      surface.create_entity{name=source.name,position=at(-dx*fy+dy*fx,dx*fx+dy*fy),quality=source.quality,force=force}
    end
    for _,source in ipairs(template.managed_roboports or {}) do
      local dx,dy=source.position.x-template.anchor.position.x,source.position.y-template.anchor.position.y
      local p=at(-dx*fy+dy*fx,dx*fx+dy*fy)
      local proto=prototypes.entity[source.name];local ox=proto.tile_width%2==1 and 0.5 or 0;local oy=proto.tile_height%2==1 and 0.5 or 0
      p={x=math.floor(p.x-ox+0.5)+ox,y=math.floor(p.y-oy+0.5)+oy}
      surface.create_entity{name=source.name,position=p,quality=source.quality,force=force}
    end
    local bp=inventory[1];bp.set_stack{name="blueprint"}
    bp.create_blueprint{surface=surface,force=force,area={{-100,-100},{100,100}}}
    local t,error_=B.import(bp,{force=force})
    if t then t.automatic=true;t.label="Automatic diagonal corridor" end
    return t,error_
  end)
  inventory.destroy();game.delete_surface(surface)
  if not ok then return nil,tostring(result) end
  return result,why
end
return G
