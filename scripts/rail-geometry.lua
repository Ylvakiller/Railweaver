-- Native geometry is translation invariant on the rail grid. Cache it as plain
-- data so connector searches never create thousands of speculative rails in
-- the player's world. Only final route validation touches that surface.
local N={};local Q=require("__railweaver__/scripts/probes")
function N.extensions(def,location,planner,force)
  storage.railweaver_geometry=storage.railweaver_geometry or {}
  local cache=storage.railweaver_geometry
  local px,py=def.position.x%4,def.position.y%4
  local key=table.concat({planner,def.name,def.direction or 0,location.direction,px,py,location.rail_layer},":")
  local entry=cache[key]
  if not entry then
    local surface=game.create_surface(Q.name("geometry"),{width=32,height=32,default_enable_all_autoplace_controls=false})
    local ok,result=pcall(function()
      local rail=assert(surface.create_entity{name=def.name,position={px,py},direction=def.direction,force=force,snap_to_grid=false})
      local ending
      for _,rd in ipairs{0,1} do local e=rail.get_rail_end(rd);if e.location.direction==location.direction and e.location.rail_layer==location.rail_layer then ending=e end end
      assert(ending,"Native rail endpoint could not be resolved")
      local relative={}
      for _,extension in ipairs(ending.get_rail_extensions(planner)) do
        local next_rail=assert(surface.create_entity{name=extension.name,position=extension.position,direction=extension.direction,force=force,snap_to_grid=false})
        local length=next_rail.rail_length;next_rail.destroy()
        relative[#relative+1]={name=extension.name,direction=extension.direction,position={x=extension.position.x-px,y=extension.position.y-py},
          length=length,
          goal={position={x=extension.goal.position.x-px,y=extension.goal.position.y-py},direction=extension.goal.direction,rail_layer=extension.goal.rail_layer}}
      end
      rail.destroy();return relative
    end)
    game.delete_surface(surface)
    if not ok then error(result) end
    entry=result;cache[key]=entry
  end
  local result={}
  for _,extension in ipairs(entry) do
    result[#result+1]={name=extension.name,direction=extension.direction,length=extension.length,position={x=def.position.x+extension.position.x,y=def.position.y+extension.position.y},
      goal={position={x=def.position.x+extension.goal.position.x,y=def.position.y+extension.goal.position.y},direction=extension.goal.direction,rail_layer=extension.goal.rail_layer}}
  end
  return result
end
return N
