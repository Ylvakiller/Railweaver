-- Unsnapped roboports form independently spaced, powered logistics corridors.
local R={}
local B=require("__railweaver__/scripts/blueprints")
local C=require("__railweaver__/scripts/construction")
local D=require("__railweaver__/scripts/clearing")
local copy=require("util").table.deepcopy
local EPS=0.001
local function dist(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
local function dot(a,b) return a.x*b.x+a.y*b.y end
local function sub(a,b) return {x=a.x-b.x,y=a.y-b.y} end
local function at(a,f,n) return {x=a.x+f.x*n,y=a.y+f.y*n} end
local function option(ctx,k) return ctx.player.mod_settings["railweaver-"..k].value end
local function notify(ctx,key,text) if ctx.notify then ctx.notify("roboport:"..key,text) end end
local function snap(proto,p,direction)
  local w,h=proto.tile_width,proto.tile_height
  if (direction or 0)%8~=0 then w,h=h,w end
  local x,y=w%2==1 and 0.5 or 0,h%2==1 and 0.5 or 0
  return {x=math.floor(p.x-x+0.5)+x,y=math.floor(p.y-y+0.5)+y}
end
local function definition(source,plan)
  local proto=prototypes.entity[source.name];local p=B.rotate(source.position,plan.rotation)
  local d={name=source.name,quality=source.quality or "normal",direction=((source.direction or 0)+plan.rotation)%16}
  if not proto.supports_direction then d.direction=0 end
  d.position=snap(proto,{x=plan.origin.x+p.x,y=plan.origin.y+p.y},d.direction)
  return d
end
local function box(def)
  local p=prototypes.entity[def.name];local b=p.collision_box
  local lo,hi={x=math.huge,y=math.huge},{x=-math.huge,y=-math.huge}
  for _,v in ipairs{{b.left_top.x,b.left_top.y},{b.left_top.x,b.right_bottom.y},{b.right_bottom.x,b.left_top.y},{b.right_bottom.x,b.right_bottom.y}} do
    local r=B.rotate({x=v[1],y=v[2]},def.direction or 0)
    lo.x=math.min(lo.x,r.x+def.position.x);lo.y=math.min(lo.y,r.y+def.position.y)
    hi.x=math.max(hi.x,r.x+def.position.x);hi.y=math.max(hi.y,r.y+def.position.y)
  end
  return lo,hi
end
local function collision(a,b)
  local al,ah=box(a);local bl,bh=box(b)
  return al.x<bh.x-EPS and ah.x>bl.x+EPS and al.y<bh.y-EPS and ah.y>bl.y+EPS
end
function R.covers(pole,port)
  local r=prototypes.entity[pole.name].get_supply_area_distance(pole.quality or "normal") or 0
  local lo,hi=box(port);local p=pole.position
  return p.x+r>lo.x+EPS and p.x-r<hi.x-EPS and p.y+r>lo.y+EPS and p.y-r<hi.y-EPS
end
local function viable(ctx,def)
  return C.find_existing(ctx,def) or ctx.surface.can_place_entity{name=def.name,position=def.position,direction=def.direction,force=ctx.force,build_check_type=defines.build_check_type.ghost_revive} or D.possible(ctx,def) or ctx.prepare_terrain and #D.blockers(ctx,def)==0
end
local function radius(name)
  local p=prototypes.entity[name];local params=p.logistic_parameters
  return math.min(p.logistic_radius or 0,params and params.logistics_connection_distance or p.logistic_radius or 0)
end
function R.linked(a,b)
  local r=radius(a.name)+radius(b.name)
  return r>0 and math.abs(a.position.x-b.position.x)<=r+EPS and math.abs(a.position.y-b.position.y)<=r+EPS
end
local function reach(source,ctx)
  local proto=prototypes.entity[source.name];local r=proto.get_max_wire_distance(source.quality or "normal")
  if option(ctx,"red-wire") or option(ctx,"green-wire") then r=math.min(r,proto.get_max_circuit_wire_distance(source.quality or "normal")) end
  return r
end
-- Initial lookback may reuse existing assets, never extend construction back
-- through infrastructure that was already behind this activation's entry.
local function ahead_entry(s,def,kind)
  local entry=s.entry
  return not entry or dot(sub(def.position,entry[kind]),entry.f)>=-EPS
end
local function power_position(ctx,port,preferred,s)
  local proto=prototypes.entity[preferred.name];local r=proto.get_supply_area_distance(preferred.quality) or 0
  local lo,hi=box(port);local pb=proto.collision_box
  local hw=math.max(math.abs(pb.left_top.x),math.abs(pb.right_bottom.x));local hh=math.max(math.abs(pb.left_top.y),math.abs(pb.right_bottom.y))
  if preferred.direction%8~=0 then hw,hh=hh,hw end
  local px=math.max(lo.x-r+EPS,math.min(hi.x+r-EPS,preferred.position.x))
  local py=math.max(lo.y-r+EPS,math.min(hi.y+r-EPS,preferred.position.y))
  local xs={preferred.position.x,px,lo.x-hw-0.51,hi.x+hw+0.51,port.position.x}
  local ys={preferred.position.y,py,lo.y-hh-0.51,hi.y+hh+0.51,port.position.y}
  local candidates={};local seen={}
  for _,x in ipairs(xs) do for _,y in ipairs(ys) do
    local d=copy(preferred);d.position=snap(proto,{x=x,y=y},d.direction)
    local key=d.position.x..":"..d.position.y
    if not seen[key] and not collision(d,port) and R.covers(d,port) then seen[key]=true;candidates[#candidates+1]=d end
  end end
  table.sort(candidates,function(a,b) local da,db=dist(a.position,preferred.position),dist(b.position,preferred.position);if math.abs(da-db)>EPS then return da<db end;return a.position.x==b.position.x and a.position.y<b.position.y or a.position.x<b.position.x end)
  for _,d in ipairs(candidates) do if (not s or ahead_entry(s,d,"pole") or C.find_existing(ctx,d)) and viable(ctx,d) then return d end end
end
local function covering(ctx,port,preferred)
  if not storage.railweaver_max_supply then
    local maximum=0
    for _,proto in pairs(prototypes.entity) do if proto.type=="electric-pole" then
      for _,quality in pairs(prototypes.quality) do maximum=math.max(maximum,proto.get_supply_area_distance(quality) or 0) end
    end end
    storage.railweaver_max_supply=maximum
  end
  local search=storage.railweaver_max_supply
  local lo,hi=box(port)
  local best,score
  for _,pole in pairs(ctx.surface.find_entities_filtered{type="electric-pole",force=ctx.force,area={{lo.x-search,lo.y-search},{hi.x+search,hi.y+search}}}) do
    local def={name=pole.name,quality=pole.quality.name,position=pole.position,direction=pole.direction}
    if not collision(def,port) and R.covers(def,port) then
      local value=dist(pole.position,preferred and preferred.position or port.position)
      if not score or value<score-EPS or math.abs(value-score)<=EPS and pole.unit_number<best.unit_number then best=pole;score=value end
    end
  end
  return best
end
local function build_pole(ctx,state,s,def,port,connect)
  if not ahead_entry(s,def,"pole") and not C.find_existing(ctx,def) then return false end
  if collision(def,port) or not viable(ctx,def) then return false end
  local previous=s.pole
  if previous and previous.valid then
    local maximum=math.min(reach(def,ctx),previous.prototype.get_max_wire_distance(previous.quality))
    if option(ctx,"red-wire") or option(ctx,"green-wire") then maximum=math.min(maximum,previous.prototype.get_max_circuit_wire_distance(previous.quality)) end
    if dist(previous.position,def.position)>maximum+EPS then return false end
    state.last_pole=previous
  end
  local result=C.build_batch(ctx,{def})
  if result.ok then
    local entity=result.entities[1] or result.reused[1] or C.find_existing(ctx,def);if not entity then return false end;connect(ctx,state,{entity});s.pole=entity;s.pole_position=entity.position
    return true
  end
  if result.error and result.error:find("Missing",1,true) then s.pole=nil;s.pole_position=copy(def.position);return true end
  state.extra_note=result.error;return false
end
local function endpoint(ctx,state,s,port,preferred,connect)
  local old=covering(ctx,port,preferred)
  if old then
    -- Reuse a covering pole when possible; connect it back to the route too.
    connect(ctx,state,{old},true);s.pole=old;s.pole_position=old.position;return true,old.position
  end
  if not option(ctx,"poles") or not preferred then
    notify(ctx,"power","Cannot supply this roboport: enable Poles and include a suitable electric pole in the blueprint.");return false
  end
  local target=power_position(ctx,port,preferred,s)
  if not target then notify(ctx,"power","No collision-free supply position for "..port.name.." using "..preferred.name..".");return false end
  local max=reach(preferred,ctx)
  if s.pole and s.pole.valid then max=math.min(max,s.pole.prototype.get_max_wire_distance(s.pole.quality));if option(ctx,"red-wire") or option(ctx,"green-wire") then max=math.min(max,s.pole.prototype.get_max_circuit_wire_distance(s.pole.quality)) end end
  if max<=0 then notify(ctx,"wire","The blueprint pole has no usable wire reach.");return false end
  if s.pole and not s.pole.valid then s.pole=nil;s.pole_position=nil end
  if s.pole_position then
    local origin=copy(s.pole_position);local n=math.max(1,math.ceil(dist(origin,target.position)/(max-1)))
    if n>128 then notify(ctx,"power-gap","Power gap needs more than 128 poles; connect the existing network closer first.");return false end
    for i=1,n do
      local d=copy(target);d.position=snap(prototypes.entity[d.name],{x=origin.x+(target.position.x-origin.x)*i/n,y=origin.y+(target.position.y-origin.y)*i/n},d.direction)
      if dist(s.pole_position,d.position)>max+EPS or not build_pole(ctx,state,s,d,port,connect) then return false end
    end
  elseif not build_pole(ctx,state,s,target,port,connect) then return false end
  return true,target.position
end
local function build_port(ctx,state,s,source,def)
  local existing=C.find_existing(ctx,def)
  if existing then s.entity=existing;return true end
  C.prepare_block(ctx,{def})
  local ghost,why=B.roboport_ghost(ctx,source,def)
  if not ghost then state.extra_note=why;return false end
  local result=C.revive_ghosts(ctx,{ghost})
  for _,g in ipairs(result.remaining) do if ctx.on_ghost then ctx.on_ghost(g,def) end end
  for _,e in ipairs(result.entities) do
    if e.item_request_proxy then state.request_targets=state.request_targets or {};state.request_targets[#state.request_targets+1]=e end
  end
  if result.ok or result.error and result.error:find("Missing",1,true) then s.entity=C.find_existing(ctx,def);return true end
  state.extra_note=result.error;return false
end
local function commit(ctx,state,s,source,def,pref,connect)
  if not ahead_entry(s,def,"port") and not C.find_existing(ctx,def) then return false end
  local powered=endpoint(ctx,state,s,def,pref,connect)
  if not powered then return false end
  if not build_port(ctx,state,s,source,def) then return false end
  s.last=copy(def);s.leg=nil;s.candidate=nil
  state.roboports_built=(state.roboports_built or 0)+1
  return true
end
local function bridge(ctx,state,s,source,def,pref,connect)
  if R.linked(s.last,def) then return true end
  local r=radius(s.last.name)+radius(def.name);if r<=0 then return false end
  local origin=copy(s.last.position);local delta=sub(def.position,origin)
  local n=math.max(1,math.ceil(math.max(math.abs(delta.x),math.abs(delta.y))/r-EPS))
  if n>16 then notify(ctx,"gap","Logistics gap needs more than sixteen intermediate roboports; resume closer to the existing network.");return false end
  for i=1,n do
    if R.linked(s.last,def) then return true end
    local goal=copy(def);goal.position=snap(prototypes.entity[def.name],{x=origin.x+delta.x*i/n,y=origin.y+delta.y*i/n},def.direction)
    local candidates={goal};local size=prototypes.entity[def.name]
    local search=math.min(16,math.ceil(math.max(size.tile_width,size.tile_height)/2)+2)
    for step=1,search do for _,v in ipairs{{step,0},{-step,0},{0,step},{0,-step},{step,step},{-step,-step},{step,-step},{-step,step}} do
      local d=copy(goal);d.position={x=d.position.x+v[1],y=d.position.y+v[2]};candidates[#candidates+1]=d
    end end
    local placed=false
    for _,d in ipairs(candidates) do if R.linked(s.last,d) and viable(ctx,d) then
      local p=copy(pref);local offset=sub(pref.position,def.position);p.position={x=d.position.x+offset.x,y=d.position.y+offset.y}
      if commit(ctx,state,s,source,d,p,connect) then placed=true;break end
    end end
    if not placed then notify(ctx,"gap","Cannot fit a connected, powered roboport around this turn; clear the route before continuing.");return false end
  end
  return R.linked(s.last,def)
end
local function new_leg(ctx,s,def,pref,heading)
  local a=heading*math.pi/8;local f={x=math.sin(a),y=-math.cos(a)}
  local cross=math.abs((def.position.x-s.last.position.x)*f.y-(def.position.y-s.last.position.y)*f.x)
  local origin=cross<0.75 and copy(s.last.position) or copy(def.position)
  local r=radius(s.last.name)+radius(def.name);local limit=math.huge
  for _,axis in ipairs{"x","y"} do if math.abs(f[axis])>EPS then
    local bound=s.last.position[axis]+(f[axis]>0 and r or -r)
    limit=math.min(limit,(bound-origin[axis])/f[axis])
  end end
  if limit<=EPS or r<=0 then return nil end
  local goal=copy(def);goal.position=snap(prototypes.entity[def.name],at(origin,f,limit),def.direction)
  -- Rounding must never exceed either native logistics-connection boundary.
  for _=1,4 do if R.linked(s.last,goal) then break end;limit=limit-1;goal.position=snap(prototypes.entity[def.name],at(origin,f,limit),def.direction) end
  local endpref=copy(pref);local offset=sub(pref.position,def.position);endpref.position={x=goal.position.x+offset.x,y=goal.position.y+offset.y}
  local endpole=power_position(ctx,goal,endpref,s)
  if not endpole then return nil end
  local start=s.pole_position and copy(s.pole_position) or copy(pref.position)
  local max=reach(pref,ctx);if max<=0 then return nil end
  local n=math.max(1,math.ceil(dist(start,endpole.position)/max-EPS))
  for _=1,4 do
    local previous=start;local safe=true
    for i=1,math.min(n,512) do
      local p=snap(prototypes.entity[pref.name],{x=start.x+(endpole.position.x-start.x)*i/n,y=start.y+(endpole.position.y-start.y)*i/n},pref.direction)
      if dist(previous,p)>max+EPS then safe=false;break end;previous=p
    end
    if safe then break end;n=n+1
  end
  return {heading=heading,origin=origin,f=f,length=limit,goal=goal,start=start,ending=endpole,intervals=n,next_pole=1,max=max}
end
local function resume_power(ctx,state,s,port,pref,connect)
  if not pref then return end
  local best,score
  local max=reach(pref,ctx)
  for _,pole in pairs(ctx.surface.find_entities_filtered{type="electric-pole",position=pref.position,radius=max,force=ctx.force}) do
    local span=dist(pole.position,pref.position)
    local limit=math.min(max,pole.prototype.get_max_wire_distance(pole.quality))
    if option(ctx,"red-wire") or option(ctx,"green-wire") then limit=math.min(limit,pole.prototype.get_max_circuit_wire_distance(pole.quality)) end
    if span<=limit+EPS and (not score or span<score-EPS or math.abs(span-score)<=EPS and pole.unit_number<best.unit_number) then best=pole;score=span end
  end
  if best then connect(ctx,state,{best},true);s.pole=best;s.pole_position=copy(best.position)
  else endpoint(ctx,state,s,port,pref,connect) end
end
function R.place(ctx,state,lane_state,template,plan,connect)
  local used={};local sources=template.managed_roboports or {}
  lane_state.roboports=lane_state.roboports or {}
  for i,source in ipairs(sources) do
    local def=definition(source,plan);local pref,index,best
    for j,pole in ipairs(template.managed_poles or {}) do
      local d=definition(pole,plan);local n=dist(d.position,def.position)
      if not best or n<best then pref,index,best=d,j,n end
    end
    if not pref then
      local name=option(ctx,"pole");local proto=prototypes.entity[name]
      if proto and proto.type=="electric-pole" then pref={name=name,quality="normal",direction=0,position=copy(def.position)} end
    end
    if index then used[index]=true end
    local s=lane_state.roboports[i] or {};lane_state.roboports[i]=s
    if s.surface~=ctx.surface.index then s={surface=ctx.surface.index};lane_state.roboports[i]=s end
    if not s.heading then
      local angle=plan.heading*math.pi/8
      s.entry={f={x=math.sin(angle),y=-math.cos(angle)},port=copy(def.position),pole=copy(pref and pref.position or def.position)}
    elseif s.heading~=plan.heading then s.entry=nil;s.corner_bridge=true end
    s.heading=plan.heading
    if not s.last then
      local angle=plan.heading*math.pi/8;local f={x=math.sin(angle),y=-math.cos(angle)}
      local nearest,score
      local r=2*radius(def.name)
      for _,other in pairs(ctx.surface.find_entities_filtered{type="roboport",position=def.position,radius=r*1.415,force=ctx.force}) do
        local delta=sub(other.position,def.position)
        local old={name=other.name,position=other.position,quality=other.quality.name,direction=other.direction}
        if dot(delta,f)<=EPS and math.abs(delta.x*f.y-delta.y*f.x)<0.75 and R.linked(old,def) and (not score or dist(delta,{x=0,y=0})<score) then nearest=other;score=dist(delta,{x=0,y=0}) end
      end
      if nearest then
        s.last={name=nearest.name,position=copy(nearest.position),quality=nearest.quality.name,direction=nearest.direction};s.entity=nearest
        resume_power(ctx,state,s,def,pref,connect)
      else commit(ctx,state,s,source,def,pref,connect) end
    end
    if s.last and pref then
      if s.leg and (s.leg.heading~=plan.heading or math.abs(s.leg.max-reach(pref,ctx))>EPS) then
        if s.candidate and dist(s.last.position,s.candidate.position)>4 and R.linked(s.last,s.candidate) then
          local p=copy(pref);local offset=sub(pref.position,def.position);p.position={x=s.candidate.position.x+offset.x,y=s.candidate.position.y+offset.y}
          commit(ctx,state,s,source,s.candidate,p,connect)
        end
        s.leg=nil
      end
      if not R.linked(s.last,def) then
        if s.corner_bridge then if bridge(ctx,state,s,source,def,pref,connect) then s.corner_bridge=nil end
        else notify(ctx,"gap","Cannot extend logistics through the blocked span; no construction will be backfilled behind the starting point.") end
      end
      if not s.leg then s.leg=new_leg(ctx,s,def,pref,plan.heading) end
      local leg=s.leg
      if leg then
        local progress=dot(sub(def.position,leg.origin),leg.f)
        -- Record a clear fallback within range in case the maximum site is blocked.
        if R.linked(s.last,def) and ahead_entry(s,def,"port") and viable(ctx,def) then s.candidate=copy(def) end
        if option(ctx,"poles") then
          local budget=0
          while leg.next_pole<=leg.intervals and progress+EPS>=leg.length*leg.next_pole/leg.intervals and budget<32 do
            local d=copy(leg.ending);local t=leg.next_pole/leg.intervals
            d.position=snap(prototypes.entity[d.name],{x=leg.start.x+(leg.ending.position.x-leg.start.x)*t,y=leg.start.y+(leg.ending.position.y-leg.start.y)*t},d.direction)
            if s.pole_position and dist(s.pole_position,d.position)>leg.max+EPS then s.leg=nil;break end
            if not build_pole(ctx,state,s,d,leg.goal,connect) then break end
            leg.next_pole=leg.next_pole+1;budget=budget+1
          end
        end
        if progress+EPS>=leg.length then
          local target=viable(ctx,leg.goal) and leg.goal or s.candidate
          if target and dist(s.last.position,target.position)>EPS and R.linked(s.last,target) then
            local p=copy(pref);local offset=sub(pref.position,def.position);p.position={x=target.position.x+offset.x,y=target.position.y+offset.y}
            if commit(ctx,state,s,source,target,p,connect) then s.corner_bridge=nil end
          else notify(ctx,"gap","No connected roboport site within logistics reach; clear the route before continuing.") end
        end
      else notify(ctx,"plan","Cannot extend a powered logistics corridor with this roboport/pole layout at the current turn.") end
    end
  end
  return used
end
return R
