-- A corner is defined by the innermost lane, including its first exit straight.
-- The other lanes connect two blueprint cross-sections around that fixed path.
-- Planning uses cached native geometry and never creates rails in the live world.
local N=require("__railweaver__/scripts/rail-geometry")
local B=require("__railweaver__/scripts/blueprints")
local C=require("__railweaver__/scripts/construction")
local R=require("__railweaver__/scripts/rail-path")
local Supports=require("__railweaver__/scripts/corner-supports")
local K={}
local EPS=0.002
local function add(a,b) return {x=a.x+b.x,y=a.y+b.y} end
local function sub(a,b) return {x=a.x-b.x,y=a.y-b.y} end
local function scale(a,n) return {x=a.x*n,y=a.y*n} end
local function dot(a,b) return a.x*b.x+a.y*b.y end
local function equal(a,b) return math.abs(a.x-b.x)<EPS and math.abs(a.y-b.y)<EPS end
local function turn(a,b) return (b-a+8)%16-8 end
local function vector(h) local a=h*math.pi/8;return {x=math.sin(a),y=-math.cos(a)} end
local function step(h) local f=vector(h);return {x=math.floor(f.x*math.sqrt(2)+0.5),y=math.floor(f.y*math.sqrt(2)+0.5)} end
local function node(def,h)
 local elevated=prototypes.entity[def.name].type:find("^elevated")~=nil
 return {shape=def,location={position=add(def.position,step(h)),direction=h,rail_layer=elevated and defines.rail_layer.elevated or defines.rail_layer.ground}}
end
local function extension(cursor,wanted,steer,force)
 local best,score
 for _,e in ipairs(N.extensions(cursor.shape,cursor.location,"rail",force)) do
  if e.goal.rail_layer==cursor.location.rail_layer then
   local d=turn(cursor.location.direction,e.goal.direction)
   local s=steer==0 and math.abs(d)*100 or d*steer>0 and math.abs(d) or d==0 and 100 or 200+math.abs(d)
   if wanted~=nil and e.goal.direction~=wanted then s=s+1000 end
   if not score or s<score then best=e;score=s end
  end
 end
 return best
end
local function append(route,e,quality)
 local def={name=e.name,position={x=e.position.x,y=e.position.y},direction=e.direction,quality=quality}
 route[#route+1]=def
 return {shape=def,location={position={x=e.goal.position.x,y=e.goal.position.y},direction=e.goal.direction,rail_layer=e.goal.rail_layer}}
end
local function integer(n) local r=math.floor(n+0.5);return math.abs(n-r)<EPS and r or nil end
function K.pair(templates,h,layer)
 local prefix=(layer=="elevated" or layer==defines.rail_layer.elevated) and "elevated" or "ground"
 return templates[prefix.."-"..(h%4==0 and "cardinal" or "diagonal")]
end
function K.plan(templates,rail,heading,target,force,opts)
 opts=opts or {}
 local layer=prototypes.entity[rail.name].type:find("^elevated") and "elevated" or "ground"
 local straight=layer=="elevated" and "elevated-straight-rail" or "straight-rail"
 local old,new=K.pair(templates,heading,layer),K.pair(templates,target,layer)
 if not old or not new then return nil,"Load both horizontal and diagonal layouts." end
 for _,template in ipairs{old,new} do for _,entity in ipairs(template.entities) do
  local kind=prototypes.entity[entity.name].type
  if kind:find("rail") and kind~="rail-signal" and kind~="rail-chain-signal" and kind~="rail-support" then
   if kind~=straight or (entity.direction or 0)%8~=template.anchor.direction%8 then return nil,"Automatic corners require parallel straight-rail layouts; use a separate authored block for junctions." end
  end
 end end
 if math.abs(turn(heading,target))~=2 then return nil,"Coordinated corners require one 45-degree turn." end
 if #old.lanes~=#new.lanes or old.driving_lane~=new.driving_lane then return nil,"Both layouts must have the same lane count and driving-track ordinal." end
 if old.layer~=layer or new.layer~=layer then return nil,"The corner layouts must match the current rail layer." end
 local right=turn(heading,target)>0;local inner=right and #old.lanes or 1
 local of,nf=vector(heading),vector(target);local oright={x=-of.y,y=of.x};local nright={x=-nf.y,y=nf.x}
 local ov,nv=step(heading),step(target)
 local oldrot,newrot=(heading-old.heading)%16,(target-new.heading)%16
 if oldrot%4~=0 or newrot%4~=0 then return nil,"Blueprint headings do not rotate to this corner." end
 local oldpos,newpos,seeds,translations={},{},{},{}
 for i,lane in ipairs(old.lanes) do
  oldpos[i]=B.rotate(sub(lane.source.position,old.anchor.position),oldrot)
  newpos[i]=B.rotate(sub(new.lanes[i].source.position,new.anchor.position),newrot)
  seeds[i]={name=lane.name,quality=lane.quality,position=add(rail.position,oldpos[i]),direction=((lane.source.direction or 0)+oldrot)%16}
 end
 for i in ipairs(seeds) do
  local lateral=dot(sub(oldpos[i],oldpos[inner]),oright)
  local goal_lateral=dot(sub(newpos[i],newpos[inner]),nright)
  local along=(goal_lateral-lateral*dot(oright,nright))/dot(of,nright)
  translations[i]=add(scale(oright,lateral),scale(of,along))
 end
 local minimum={}
 for i,seed in ipairs(seeds) do
  minimum[i]=2
  if rail.object_name=="LuaEntity" then
   local peer=C.find_existing({surface=rail.surface,force=force},seed)
   if peer then
    local ending=peer.get_rail_end(0);if ending.location.direction~=heading then ending=peer.get_rail_end(1) end
    local count=0
    for _=1,65 do
     local next_=ending.make_copy()
     if not next_.move_forward(defines.rail_connection_direction.straight) or next_.rail.type~=straight or next_.location.direction~=heading then break end
     count=count+1;ending=next_
    end
    if count>64 then return nil,"Move nearer the end of the existing straight before starting a corner." end
    minimum[i]=math.max(minimum[i],count)
   end
  end
 end
 local approach,inner_start
 for advance=0,64 do
  local candidate=add(node(seeds[inner],heading).location.position,scale(ov,2*advance));local counts={};local valid=true
  for i in ipairs(seeds) do
   local delta=sub(add(candidate,translations[i]),node(seeds[i],heading).location.position)
   local n=integer(dot(delta,ov)/(2*dot(ov,ov)))
   if not n or n<minimum[i] or math.abs(dot(delta,oright))>EPS then valid=false;break end
   counts[i]=n
  end
  if valid then approach=counts;inner_start=candidate;break end
 end
 if not approach then return nil,"The incoming lanes cannot reach a common native corner grid." end
 local paths,cursors={},{}
 for i,seed in ipairs(seeds) do
  paths[i]={seed};local cursor=node(seed,heading)
  for _=1,approach[i] do
   local e=extension(cursor,heading,0,force)
   if not e or e.goal.direction~=heading then return nil,"No straight approach for lane "..i end
   cursor=append(paths[i],e,seed.quality)
  end
  cursors[i]=cursor
 end
 local outline={};local cursor=cursors[inner];local steer=right and 1 or -1
 for _=1,16 do
  if cursor.location.direction==target then break end
  local e=extension(cursor,nil,steer,force)
  if not e then return nil,"Native planner cannot turn the inner lane." end
  outline[#outline+1]=e;cursor={shape={name=e.name,position=e.position,direction=e.direction},location=e.goal}
 end
 if cursor.location.direction~=target then return nil,"Inner lane did not reach the exit heading." end
 local exit=extension(cursor,target,0,force)
 if not exit or not prototypes.entity[exit.name].type:find("straight%-rail") then return nil,"No straight rail to mark the corner exit." end
 outline[#outline+1]=exit
 -- Keep the inner route fixed. Translated native paths connect the other
 -- incoming lane lines to the outgoing blueprint's lane lines.
 for i in ipairs(paths) do
  local c=cursors[i]
  for _,e in ipairs(outline) do
   local wanted=add(e.goal.position,translations[i]);local found
   for _,candidate in ipairs(N.extensions(c.shape,c.location,"rail",force)) do
    if candidate.goal.direction==e.goal.direction and equal(candidate.goal.position,wanted) then found=candidate;break end
   end
   if not found then return nil,"Lane "..i.." cannot follow the inner corner on this native grid." end
   c=append(paths[i],found,seeds[i].quality)
  end
  cursors[i]=c
 end
 local drive=old.driving_lane;local pads
 local minimum_exit={}
 for i,lane in ipairs(new.lanes)do
  local behind=0
  if layer=="elevated" then
   local f=vector(new.heading);local right_={x=-f.y,y=f.x}
   for _,entity in ipairs(new.entities)do
    if entity.name==lane.name then
     local offset=sub(entity.position,lane.source.position)
     if math.abs(dot(offset,right_))<EPS then behind=math.max(behind,-dot(offset,f))end
    end
   end
  end
  minimum_exit[i]=math.ceil(behind/(2*math.sqrt(dot(nv,nv)))-EPS)
 end
 for advance=0,64 do
  local base=add(cursors[drive].location.position,scale(nv,2*advance));local counts={};local valid=true
  for i,c in ipairs(cursors) do
   local delta=sub(add(base,newpos[i]),c.location.position)
   local n=integer(dot(delta,nv)/(2*dot(nv,nv)))
   if not n or n<minimum_exit[i] or math.abs(dot(delta,nright))>EPS then valid=false;break end
   counts[i]=n
  end
  if valid then pads=counts;break end
 end
 if not pads then return nil,"Outgoing blueprint lanes cannot align with the inner corner exit." end
 for i,c in ipairs(cursors) do
  for _=1,pads[i] do
   local e=extension(c,target,0,force)
   if not e or e.goal.direction~=target then return nil,"No exit connector for lane "..i end
   c=append(paths[i],e,seeds[i].quality)
  end
  cursors[i]=c
 end
 local defs={};local order={inner}
 for offset=1,#paths-1 do order[#order+1]=right and inner-offset or inner+offset end
 for _,i in ipairs(order) do for _,def in ipairs(paths[i]) do defs[#defs+1]=def end end
 local plan={definitions=defs,paths=paths,driving_lane=drive,inner_lane=inner,inner_start=inner_start,target=target,heading=heading,layer=layer,
  entry=rail.position,exit=cursors[drive].shape.position,inner_exit=exit.goal.position,old=old,new=new}
 if layer=="elevated" then
  if opts.supports==false then return nil,"Enable automatic rail supports to build elevated corners." end
  local definitions,why,supports=Supports.plan(plan,force,opts)
  if not definitions then return nil,why end
  plan.definitions=definitions;plan.supports=supports
 end
 return plan
end
function K.check(ctx,plan)
 local paths,membership={},{}
 for i,path in ipairs(plan.paths) do
  local actual={}
  for _,def in ipairs(path) do
   local rail=C.find_existing(ctx,def)
   if not rail then return nil,"Missing rail in lane "..i end
   if membership[rail.unit_number] and membership[rail.unit_number]~=i then return nil,"Lanes share a rail." end
   membership[rail.unit_number]=i;actual[#actual+1]=rail
  end
  local ending=actual[1].get_rail_end(0)
  if ending.location.direction~=plan.heading then ending=actual[1].get_rail_end(1) end
  for n=2,#actual do
   local next_,why=R.advance(ending,actual[n])
   if not next_ then return nil,"Lane "..i..": "..tostring(why) end
   ending=next_
  end
  local straight=plan.layer=="elevated" and "elevated-straight-rail" or "straight-rail"
  if ending.location.direction~=plan.target or actual[#actual].type~=straight then return nil,"Lane "..i.." has no aligned exit straight." end
  paths[i]=actual
 end
 for i,path in ipairs(paths) do for _,rail in ipairs(path) do
  for _,rd in ipairs{0,1} do for _,cd in ipairs{0,1,2} do
   local other=rail.get_connected_rail{rail_direction=rd,rail_connection_direction=cd}
   if other and membership[other.unit_number] and membership[other.unit_number]~=i then return nil,"Corner joins lanes "..i.." and "..membership[other.unit_number] end
  end end
 end end
 return paths
end
return K
