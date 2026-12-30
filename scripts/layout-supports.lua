-- Unsnapped elevated layouts describe lane positions and support prototypes.
-- Native supported spans, rather than blueprint repetition, decide column pitch.
local R=require("__railweaver__/scripts/rail-path")
local C=require("__railweaver__/scripts/construction")
local B=require("__railweaver__/scripts/blueprints")
local D=require("__railweaver__/scripts/clearing")
local L={}
local function transformed(source,plan)
 local point=B.rotate(source.position,plan.rotation)
 return {name=source.name,quality=source.quality,position={x=plan.origin.x+point.x,y=plan.origin.y+point.y},direction=((source.direction or 0)+plan.rotation)%16}
end
function L.build(ctx,template,plan,definitions)
 local angle=plan.heading*math.pi/8;local fx,fy=math.sin(angle),-math.cos(angle)
 local vx,vy=math.floor(fx*math.sqrt(2)+0.5),math.floor(fy*math.sqrt(2)+0.5)
 local queue={};for _,def in ipairs(definitions)do queue[#queue+1]=def end
 table.sort(queue,function(a,b)
  local x,y=a.position.x*fx+a.position.y*fy,b.position.x*fx+b.position.y*fy
  if math.abs(x-y)>0.001 then return x<y end
  return a.position.x<b.position.x
 end)
 for _,def in ipairs(queue)do
  if not C.find_existing(ctx,def) then
   local supported=ctx.surface.can_place_entity{name=def.name,position=def.position,direction=def.direction,force=ctx.force,build_check_type=defines.build_check_type.ghost_revive}
   local batch={def}
   if not supported then
    local column,score
    for _,source in ipairs(template.managed_supports or {})do
     local candidate=transformed(source,plan)
     local dx,dy=candidate.position.x-def.position.x,candidate.position.y-def.position.y
     local cost=math.abs(-dx*fy+dy*fx)*1000+math.abs(dx*fx+dy*fy)
     if not score or cost<score then column=candidate;score=cost end
    end
    local prototype=column and prototypes.entity[column.name] or prototypes.item.rail.support
    if not prototype then return {ok=false,error="No elevated rail support prototype is available"}end
    local previous
    local pitch=2*math.sqrt(vx*vx+vy*vy)
    for n=1,math.ceil(((prototype.support_range or 11)*2+8)/pitch)do
     local old={name=def.name,quality=def.quality,direction=def.direction,position={x=def.position.x-2*n*vx,y=def.position.y-2*n*vy}}
     previous=C.find_existing(ctx,old);if previous then break end
    end
    if previous then
     local ending=previous.get_rail_end(0);if ending.location.direction~=plan.heading then ending=previous.get_rail_end(1)end
     local span,why=R.plan_span(ending,"rail","straight",defines.rail_layer.elevated,{support_name=prototype.name,support_quality=column and column.quality,rail_quality=def.quality,can_prepare=function(candidate)return D.preparable(ctx,candidate)end})
     if not span then return {ok=false,error=why}end
     batch={span.support};for _,rail in ipairs(span.build_order)do batch[#batch+1]=rail end
    else
     -- Bootstrap a newly added lane from its authored socket. Subsequent
     -- columns are spaced by native span validation, including lookback.
     column=column or {name=prototype.name,position={x=def.position.x+vx,y=def.position.y+vy},direction=plan.heading}
     batch={column,def}
    end
   end
   local result=C.build_batch(ctx,batch,{preserve_order=true})
   if not result.ok then return result end
   if not C.find_existing(ctx,def)then return {ok=false,error="Supported span did not reach the blueprint rail"}end
  end
 end
 return {ok=true}
end
return L
