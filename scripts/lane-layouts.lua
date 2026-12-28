-- Connect the secondary rails of successive blueprint blocks. All geometry is
-- native; missing room/supports produces a visible deferred job, never a guess.
local L=require("__railweaver__/scripts/lane-path")
local C=require("__railweaver__/scripts/construction")
local H={}
local directions={defines.rail_direction.front,defines.rail_direction.back}
local connections={defines.rail_connection_direction.straight,defines.rail_connection_direction.left,defines.rail_connection_direction.right}
local function distance(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
local function turn(a,b) return (b-a+8)%16-8 end
local function is_rail(entity) return entity and entity.valid and entity.type:find("rail") and entity.type~="rail-support" and entity.type~="rail-signal" and entity.type~="rail-chain-signal" end
local function endpoint(record)
  if record and is_rail(record.rail) then return record.rail.get_rail_end(record.direction) end
end
local function linked(a,b)
  if not is_rail(a) or not is_rail(b) then return false end
  local queue={a};local seen={[a.unit_number]=true};local head=1
  while head<=#queue and head<=256 do
    local rail=queue[head];head=head+1
    if rail==b then return true end
    for _,direction in ipairs(directions) do for _,connection in ipairs(connections) do
      local next_=rail.get_connected_rail{rail_direction=direction,rail_connection_direction=connection}
      if next_ and not seen[next_.unit_number] and distance(a.position,next_.position)<160 then
        seen[next_.unit_number]=true;queue[#queue+1]=next_
      end
    end end
  end
  return false
end
local function capture(template,map,anchor,heading)
  local available={}
  for number,entity in pairs(map or {}) do
    if not template.reference_rail_numbers[number] and is_rail(entity) then available[entity.unit_number]=entity end
  end
  local groups={};local seen={}
  local angle=heading*math.pi/8
  for unit,first in pairs(available) do
    if not seen[unit] then
      local group={rails={},forward={},back={},offset=0};local queue={first};seen[unit]=true;local head=1
      while head<=#queue do
        local rail=queue[head];head=head+1;group.rails[#group.rails+1]=rail
        group.offset=group.offset+(rail.position.x-anchor.x)*math.cos(angle)+(rail.position.y-anchor.y)*math.sin(angle)
        for _,direction in ipairs(directions) do
          local ending=rail.get_rail_end(direction)
          if ending.location.direction==heading then group.forward[#group.forward+1]={rail=rail,direction=direction} end
          if ending.location.direction==(heading+8)%16 then group.back[#group.back+1]={rail=rail,direction=direction} end
          for _,connection in ipairs(connections) do
            local next_=rail.get_connected_rail{rail_direction=direction,rail_connection_direction=connection}
            if next_ and available[next_.unit_number] and not seen[next_.unit_number] then seen[next_.unit_number]=true;queue[#queue+1]=next_ end
          end
        end
      end
      group.offset=group.offset/#group.rails/(heading%4==2 and math.sqrt(2) or 1)
      local function projection(record) local ending=endpoint(record);return ending.location.position.x*math.sin(angle)-ending.location.position.y*math.cos(angle) end
      table.sort(group.forward,function(a,b) return projection(a)>projection(b) end)
      table.sort(group.back,function(a,b) return projection(a)<projection(b) end)
      if #group.forward>0 and #group.back>0 then groups[#groups+1]=group end
    end
  end
  table.sort(groups,function(a,b) return a.offset<b.offset end)
  return groups
end
local function closest(groups,offset)
  local best,score
  for _,group in ipairs(groups) do
    if group.offset*offset>0 and (not score or math.abs(group.offset-offset)<score) then best=group;score=math.abs(group.offset-offset) end
  end
  return best
end
function H.accept(ctx,state,template,plan,entity_map)
  local groups=capture(template,entity_map,plan.anchor,plan.heading)
  if #groups==0 then return end
  state.lane_history=state.lane_history or {}
  state.lane_jobs=state.lane_jobs or {}
  local history=state.lane_history
  local previous=history[#history]
  if previous and previous.surface==ctx.surface.index and previous.force==ctx.force.index and previous.layer==template.layer then
    for _,group in ipairs(groups) do
      local old=closest(previous.groups,group.offset)
      if old and is_rail(old.rails[1]) and not linked(old.rails[1],group.rails[1]) then
        local key=previous.heading..":"..plan.heading..":"..math.floor(old.offset*16+0.5)
        state.lane_jobs[key]={old_heading=previous.heading,new_heading=plan.heading,offset=old.offset,new=group,
          surface=ctx.surface.index,force=ctx.force.index,layer=template.layer}
      end
    end
  end
  local unresolved=0;local built=0
  for key,job in pairs(state.lane_jobs) do
    if job.surface==ctx.surface.index and job.force==ctx.force.index and job.layer==template.layer and math.abs(turn(job.new_heading,plan.heading))<=2 then
      job.new=closest(groups,job.offset) or job.new
      local target=endpoint(job.new.back[1])
      local candidates={}
      for i=#history,1,-1 do
        local old=history[i]
        if old.heading==job.old_heading and old.surface==ctx.surface.index and old.layer==job.layer then
          local lane=closest(old.groups,job.offset)
          if lane then for _,record in ipairs(lane.forward) do
            local ending=endpoint(record)
            if ending and target and distance(ending.location.position,target.location.position)<=96 then candidates[#candidates+1]=ending end
          end end
        end
      end
      local connected=false
      for _,ending in ipairs(candidates) do if linked(ending.rail,target.rail) then connected=true;break end end
      if not connected then
        -- Look back along the old lane rather than insisting on its final stub:
        -- an outer parallel curve must start before the main-track corner.
        table.sort(candidates,function(a,b) return distance(a.location.position,target.location.position)<distance(b.location.position,target.location.position) end)
        for index=1,math.min(4,#candidates) do
          local route,why=L.plan(candidates[index],target,{max_nodes=400,max_distance=96,max_length=128,ctx=ctx})
          if route then
            local defs={}
            for i=1,#route.rails do defs[#defs+1]=route.rails[route.reverse_build and (#route.rails-i+1) or i] end
            local result=C.build_batch(ctx,defs,{preserve_order=true})
            if result.ok then connected=true;built=built+#defs;break else job.error=result.error end
          else job.error=why end
        end
      end
      if connected then state.lane_jobs[key]=nil else unresolved=unresolved+1 end
    end
  end
  history[#history+1]={surface=ctx.surface.index,force=ctx.force.index,layer=template.layer,heading=plan.heading,groups=groups}
  if #history>12 then table.remove(history,1) end
  local pending=0;for _ in pairs(state.lane_jobs) do pending=pending+1 end
  state.lane_note=pending>0 and (pending.." parallel lane gap(s) need more room/supports or a corner blueprint") or nil
  state.lane_rails_built=(state.lane_rails_built or 0)+built
  return {built=built,unresolved=unresolved}
end
return H
