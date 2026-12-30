local K=require("__railweaver__/scripts/corners")
local C=require("__railweaver__/scripts/construction")
local Q=require("__railweaver__/scripts/probes")
local V={}
function V.case(templates,heading,delta,force,layer)
 layer=layer or (templates["ground-cardinal"] and "ground" or "elevated")
 local surface=game.create_surface(Q.name("corner-check"),{default_enable_all_autoplace_controls=false,autoplace_settings={entity={treat_missing_as_default=false,settings={}},decorative={treat_missing_as_default=false,settings={}}}})
 surface.generate_with_lab_tiles=true;surface.ignore_surface_conditions=true
 local ok,result=pcall(function()
  local old=K.pair(templates,heading,layer)
  if not old then return {ok=false,error="Missing incoming layout."} end
  local seed=surface.create_entity{name=old.anchor.name,quality=old.lanes[old.driving_lane].quality,position={1,1},direction=(old.anchor.direction+heading-old.heading)%16,force=force}
  local plan,why=K.plan(templates,seed,heading,(heading+delta)%16,force)
  if not plan then return {ok=false,error=why} end
  for _,def in ipairs(plan.definitions) do surface.request_to_generate_chunks(def.position,0) end
  surface.force_generate_chunk_requests()
  local ctx={surface=surface,force=force}
  for _,def in ipairs(plan.definitions) do
   if not C.find_existing(ctx,def) then
    if not surface.can_place_entity{name=def.name,position=def.position,direction=def.direction,force=force,build_check_type=defines.build_check_type.ghost_revive} then return {ok=false,error="Native collision check rejected "..def.name} end
    if not surface.create_entity{name=def.name,quality=def.quality,position=def.position,direction=def.direction,force=force,snap_to_grid=false,raise_built=false} then return {ok=false,error="Native placement failed."} end
   end
  end
  local paths,error_=K.check(ctx,plan)
  return {ok=paths~=nil,error=error_,heading=heading,turn=delta,layer=layer,inner_lane=plan.inner_lane,rails=#plan.definitions,supports=#(plan.supports or {})}
 end)
 game.delete_surface(surface)
 return ok and result or {ok=false,error=tostring(result)}
end
function V.step(job,force)
 local n=job.case or 0
 if not job.layers then
  job.layers={}
  for _,layer in ipairs{"ground","elevated"}do
   if job.templates[layer.."-cardinal"] or job.templates[layer.."-diagonal"] then job.layers[#job.layers+1]=layer end
  end
 end
 if #job.layers==0 then return true,false,"No straight/diagonal layout pair to verify." end
 local layer=job.layers[math.floor(n/16)+1]
 local heading=math.floor((n%16)/2)*2;local delta=n%2==0 and -2 or 2
 local result=V.case(job.templates,heading,delta,force,layer)
 job.results=job.results or {};job.results[#job.results+1]=result
 job.case=n+1
 if not result.ok then return true,false,"Heading "..heading..", "..(delta<0 and "left" or "right")..": "..tostring(result.error) end
 local total=16*#job.layers
 return job.case==total,true,job.case.."/"..total.." corner checks passed"
end
return V
