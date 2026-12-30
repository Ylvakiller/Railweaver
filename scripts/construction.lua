-- Paid construction primitives for Railweaver 0.1.0 / Factorio 2.1.24.
-- context: {player?, train?, surface, force, inventories?}; an explicit inventory
-- array overrides the selected sources. Cargo only by default; personal main
-- inventory is opt-in. Fuel and equipment inventories are excluded.
-- build_batch(ctx, defs, opts) returns {ok, entities, reused, spent, error?}.
-- defs use create_entity fields, including rail_layer. It reserves all costs,
-- places supports/ramps before rails, and rolls back only its own new entities.
-- revive_ghosts is deliberately partial: it preserves blueprint settings/wires,
-- leaves blocked or unpaid ghosts and outstanding item requests for later work.
-- connect_poles(poles, previous, {red?,green?,copper?}) -> last_pole, statistics.
local C = {}
local SurfaceRules=require("__railweaver__/scripts/surface-rules")
local I=require("__railweaver__/scripts/inventory-sources")
local D=require("__railweaver__/scripts/clearing")

local function valid(object) return object and object.valid end
local function name(value)
  if type(value) == "string" then return value end
  return value and value.name
end
local function quality(value) return name(value) or "normal" end
local function position(value) return {x=value.x or value[1], y=value.y or value[2]} end
local function distance_squared(a,b)
  return (a.position.x-b.position.x)^2+(a.position.y-b.position.y)^2
end

function C.collect_inventories(player,train,include_player)
  return I.collect{player=player,train=train,include_player=include_player}
end
local function inventories(ctx) return I.collect(ctx) end
local function context(ctx)
  if not ctx or not valid(ctx.surface) then return nil,"No valid construction surface" end
  if not ctx.force or not ctx.force.valid then return nil,"No valid construction force" end
  return inventories(ctx)
end
local function count(invs,item,q)
  local total=0
  for _,inventory in ipairs(invs) do
    if valid(inventory) then total=total+inventory.get_item_count{name=item,quality=q} end
  end
  return total
end
local function take(invs,item,q,amount,ledger)
  local remaining=amount
  for _,inventory in ipairs(invs) do
    if remaining<=0 then break end
    if valid(inventory) then
      local removed=inventory.remove{name=item,quality=q,count=remaining}
      if removed>0 then
        ledger[#ledger+1]={inventory=inventory,name=item,quality=q,count=removed}
        remaining=remaining-removed
      end
    end
  end
  return amount-remaining
end
local function refund(ctx,invs,ledger)
  for _,entry in ipairs(ledger) do
    local remaining=entry.count
    if valid(entry.inventory) then
      remaining=remaining-entry.inventory.insert{name=entry.name,quality=entry.quality,count=remaining}
    end
    for _,inventory in ipairs(invs) do
      if remaining<=0 then break end
      if valid(inventory) and inventory~=entry.inventory then
        remaining=remaining-inventory.insert{name=entry.name,quality=entry.quality,count=remaining}
      end
    end
    if remaining>0 then
      ctx.surface.spill_item_stack{
        position=ctx.position or valid(ctx.player) and ctx.player.physical_position or {0,0},
        stack={name=entry.name,quality=entry.quality,count=remaining},
        enable_looted=true,force=ctx.force,allow_belts=false
      }
    end
  end
end

-- Placement alternatives are alternatives, not a combined bill of materials.
function C.placement_cost(entity_name,q)
  local prototype=prototypes.entity[name(entity_name)] or prototypes.tile[name(entity_name)]
  if not prototype then return nil,"Unknown entity "..tostring(name(entity_name)) end
  local alternatives={}
  for _,item in ipairs(prototype.items_to_place_this or {}) do
    alternatives[#alternatives+1]={name=item.name,count=item.count,quality=quality(q)}
  end
  if #alternatives==0 then return nil,"No placeable item for "..prototype.name end
  return alternatives
end

local function same_direction(entity,def)
  if def.direction==nil or not entity.prototype.supports_direction then return true end
  local entity_type=entity.type
  if entity_type=="straight-rail" or entity_type=="elevated-straight-rail" or entity_type=="rail-support" then
    return entity.direction%8==def.direction%8
  end
  return entity.direction==def.direction
end
function C.find_existing(ctx,def)
  if not valid(ctx.surface) or not def or not def.name or not def.position then return nil end
  for _,entity in ipairs(ctx.surface.find_entities_filtered{name=name(def.name),position=def.position,radius=0.01,force=ctx.force}) do
    if quality(entity.quality)==quality(def.quality) and same_direction(entity,def) then
      if def.rail_layer==nil or (entity.type~="rail-signal" and entity.type~="rail-chain-signal") or entity.rail_layer==def.rail_layer then return entity end
    end
  end
end
local function priority(def)
  local prototype=prototypes.entity[name(def.name)]
  local t=prototype and prototype.type or ""
  if t=="rail-support" then return 1 end
  if t=="rail-ramp" then return 2 end
  if t:find("rail",1,true) and t~="rail-signal" and t~="rail-chain-signal" then return 3 end
  if t=="rail-signal" or t=="rail-chain-signal" then return 4 end
  if t=="electric-pole" then return 5 end
  return 6
end
local function definition_key(def)
  local p=position(def.position)
  return table.concat({name(def.name),p.x,p.y,def.direction or 0,quality(def.quality),def.rail_layer or ""},":")
end
local function reserve(ctx,invs,def,ledger)
  local alternatives,error_message=C.placement_cost(def.name,def.quality)
  if not alternatives then return nil,error_message end
  for _,item in ipairs(alternatives) do
    if count(invs,item.name,item.quality)>=item.count then
      local removed=take(invs,item.name,item.quality,item.count,ledger)
      if removed==item.count then return item end
      return nil,"Inventory changed while reserving "..item.name
    end
  end
  local item=alternatives[1]
  if ctx.notify then ctx.notify("missing:"..item.name..":"..item.quality,"Out of "..item.quality.." "..item.name.."; leaving ghosts until supplies are available.") end
  return nil,"Missing "..item.count.." "..item.quality.." "..item.name
end

function C.make_ghosts(ctx,definitions)
  local ghosts={}
  for _,def in ipairs(definitions) do
    if not C.find_existing(ctx,def) then
      local found
      for _,g in pairs(ctx.surface.find_entities_filtered{type="entity-ghost",position=def.position,radius=0.01,force=ctx.force}) do
        if g.ghost_name==def.name and g.direction==(def.direction or 0) and quality(g.quality)==quality(def.quality) then found=g;break end
      end
      if not found then found=ctx.surface.create_entity{name="entity-ghost",inner_name=def.name,position=def.position,direction=def.direction,quality=def.quality,force=ctx.force,rail_layer=def.rail_layer,expires=false,snap_to_grid=false} end
      if found then ghosts[#ghosts+1]=found;if ctx.on_ghost then ctx.on_ghost(found,def) end end
    end
  end
  return ghosts
end
function C.prepare_block(ctx,definitions)
  local invs=inventories(ctx)
  for _,def in ipairs(definitions) do
    if not SurfaceRules.reason(ctx.surface,name(def.name)) then
      local costs=C.placement_cost(def.name,def.quality)
      for _,item in ipairs(costs or {}) do
        if count(invs,item.name,item.quality)>=item.count then D.clear(ctx,{def});break end
      end
    end
  end
end
local function rollback(ctx,invs,created,ledger)
  for i=#created,1,-1 do if valid(created[i]) then created[i].destroy{raise_destroy=false} end end
  refund(ctx,invs,ledger)
end
function C.rollback_result(ctx,result)
  rollback(ctx,inventories(ctx),result.entities or {},result.spent or {})
end

function C.build_batch(ctx,definitions,opts)
  opts=opts or {}
  local invs,error_message=context(ctx)
  if not invs then return {ok=false,entities={},reused={},spent={},error=error_message} end
  local queue,reused,seen={}, {}, {}
  for index,def in ipairs(definitions or {}) do
    if not def.name or not def.position or not prototypes.entity[name(def.name)] then
      return {ok=false,entities={},reused=reused,spent={},error="Invalid construction definition "..index}
    end
    local key=definition_key(def)
    if not seen[key] then
      seen[key]=true
      local existing=C.find_existing(ctx,def)
      if existing then reused[#reused+1]=existing
      else
        local restricted=SurfaceRules.reason(ctx.surface,name(def.name))
        if restricted then return {ok=false,entities={},reused=reused,spent={},error=restricted}end
        queue[#queue+1]={definition=def,index=index,priority=priority(def)}
      end
    end
  end
  if not opts.preserve_order then
    table.sort(queue,function(a,b) return a.priority==b.priority and a.index<b.index or a.priority<b.priority end)
  end
  local ledger,created={},{}
  for _,entry in ipairs(queue) do
    local item,why=reserve(ctx,invs,entry.definition,ledger)
    if not item then
      refund(ctx,invs,ledger)
      C.make_ghosts(ctx,definitions)
      return {ok=false,entities={},reused=reused,spent={},error=why}
    end
  end
  for _,entry in ipairs(queue) do
    local def=entry.definition
    local kind=prototypes.entity[name(def.name)].type
    local elevated_signal=def.rail_layer==defines.rail_layer.elevated and (kind=="rail-signal" or kind=="rail-chain-signal")
    local check={name=name(def.name),position=def.position,direction=def.direction,force=ctx.force,build_check_type=defines.build_check_type.ghost_revive}
    if not elevated_signal and not ctx.surface.can_place_entity(check) then
      local cleared,why=D.clear(ctx,{def})
      if cleared==false then
        rollback(ctx,invs,created,ledger)
        if why and why:find("Missing",1,true)then C.make_ghosts(ctx,definitions)end
        return {ok=false,entities={},reused=reused,spent={},error=why}
      end
    end
    if not elevated_signal and ctx.prepare_terrain and not ctx.surface.can_place_entity(check) then
      local fill=ctx.prepare_terrain(ctx,{def})
      if not fill.ok then
        rollback(ctx,invs,created,ledger)
        if fill.error and fill.error:find("Missing",1,true) then C.make_ghosts(ctx,definitions) end
        return {ok=false,entities={},reused=reused,spent={},error=fill.error}
      end
    end
    if not elevated_signal and not ctx.surface.can_place_entity(check) then
      rollback(ctx,invs,created,ledger)
      return {ok=false,entities={},reused=reused,spent={},error="Blocked placement: "..name(def.name)}
    end
    local parameters={}
    for key,value in pairs(def) do parameters[key]=value end
    parameters.name=name(def.name)
    parameters.quality=quality(def.quality)
    parameters.force=ctx.force
    parameters.player=valid(ctx.player) and ctx.player or nil
    parameters.raise_built=false
    parameters.snap_to_grid=def.snap_to_grid==true
    parameters.create_build_effect_smoke=false
    parameters.preserve_ghosts_and_corpses=true
    local ok,entity
    if elevated_signal then
      -- can_place_entity has no rail_layer argument. Native ghost revival is
      -- the authoritative check for elevated signals, including over water.
      local ghost=C.make_ghosts(ctx,{def})[1]
      local collided
      if ghost then ok,collided,entity=pcall(ghost.silent_revive,{raise_revive=false}) end
    else ok,entity=pcall(ctx.surface.create_entity,parameters) end
    if not ok or not valid(entity) then
      rollback(ctx,invs,created,ledger)
      return {ok=false,entities={},reused=reused,spent={},error="Could not build "..name(def.name)..(not ok and (": "..tostring(entity)) or "")}
    end
    created[#created+1]=entity
  end
  if opts.raise_events then
    for _,entity in ipairs(created) do if valid(entity) then script.raise_script_built{entity=entity} end end
  end
  return {ok=true,entities=created,reused=reused,spent=ledger}
end

-- Fill exact inventory positions requested by the native blueprint proxy. Missing
-- items and equipment-grid requests remain on the proxy for normal construction.
function C.fill_requests(ctx,proxy)
  local invs=context(ctx)
  if not invs or not valid(proxy) or proxy.type~="item-request-proxy" then return 0 end
  local target=proxy.proxy_target
  if not valid(target) then return 0 end
  local remaining,inserted={},0
  for _,plan in ipairs(proxy.insert_plan) do
    local item=name(plan.id.name)
    local q=quality(plan.id.quality)
    local pending={}
    for _,request in ipairs(plan.items.in_inventory or {}) do
      local inv=target.get_inventory(request.inventory)
      local wanted=request.count or 1
      local actual=0
      if valid(inv) and request.stack+1<=#inv then
        local stack=inv[request.stack+1]
        local occupied=stack.valid_for_read and stack.count or 0
        local matches=not stack.valid_for_read or (stack.name==item and quality(stack.quality)==q)
        local available=math.min(wanted,count(invs,item,q))
        if matches and available>0 then
          while available>0 and not stack.can_set_stack{name=item,quality=q,count=occupied+available} do available=available-1 end
          if available>0 then
            local ledger={}
            local taken=take(invs,item,q,available,ledger)
            if taken>0 and stack.set_stack{name=item,quality=q,count=occupied+taken} then actual=taken
            else refund(ctx,invs,ledger) end
          end
        end
      end
      inserted=inserted+actual
      if actual<wanted and ctx.notify then ctx.notify("missing:"..item..":"..q,"Out of "..q.." "..item.."; blueprint item requests are waiting for supplies.") end
      if actual<wanted then pending[#pending+1]={inventory=request.inventory,stack=request.stack,count=wanted-actual} end
    end
    if #pending>0 or (plan.items.grid_count or 0)>0 then
      remaining[#remaining+1]={id={name=item,quality=q},items={in_inventory=pending,grid_count=plan.items.grid_count}}
    end
  end
  if valid(proxy) then
    if #remaining==0 then proxy.destroy()
    else proxy.insert_plan=remaining end
  end
  return inserted
end

function C.revive_ghosts(ctx,ghosts,opts)
  opts=opts or {}
  local invs,error_message=context(ctx)
  if not invs then return {ok=false,entities={},built=0,remaining=ghosts or {},error=error_message,requests_pending=0} end
  local pending={}
  for i,ghost in ipairs(ghosts or {}) do
    if valid(ghost) then pending[#pending+1]={ghost=ghost,index=i,priority=ghost.type=="tile-ghost" and 0 or ghost.type=="entity-ghost" and priority{name=ghost.ghost_name} or 7} end
  end
  table.sort(pending,function(a,b) return a.priority==b.priority and a.index<b.index or a.priority<b.priority end)
  local created,errors={},{}
  local built=0
  local progress=true
  local attempted=0
  local scanned=0
  local limit=opts.limit or 512
  local scan_limit=math.max(0,math.min(opts.scan_limit or 4096,4096))
  while progress and #pending>0 and attempted<limit and scanned<scan_limit do
    progress=false
    local again={}
    for _,entry in ipairs(pending) do
      local ghost=entry.ghost
      if valid(ghost) then
        local why
        if attempted>=limit then why="Blueprint work budget reached"
        elseif scanned>=scan_limit then why="Blueprint scan budget reached"
        elseif ghost.type~="entity-ghost" and ghost.type~="tile-ghost" then why="Unsupported blueprint ghost type"
        elseif ghost.surface~=ctx.surface or ghost.force~=ctx.force then why="Ghost belongs to another surface or force"
        elseif ghost.type=="entity-ghost" and SurfaceRules.reason(ctx.surface,ghost.ghost_name) then why=SurfaceRules.reason(ctx.surface,ghost.ghost_name)
        else
          scanned=scanned+1
          local ledger={}
          local cost
          cost,why=reserve(ctx,invs,{name=ghost.ghost_name,quality=ghost.quality},ledger)
          if cost then
            -- Missing materials are a cheap lookup, not a placement attempt:
            -- unpaid paving must not starve affordable rails later in the block.
            attempted=attempted+1
            local clear_error
            if ghost.type=="entity-ghost" then local _,err=D.clear(ctx,{{name=ghost.ghost_name,position=ghost.position,direction=ghost.direction,rail_layer=ctx.ghost_rail_layers and ctx.ghost_rail_layers[ghost.unit_number]}});clear_error=err end
            local ok,collided,entity,proxy=pcall(ghost.silent_revive,{raise_revive=opts.raise_events or false})
            local terrain_error=clear_error
            local entity_ghost=valid(ghost) and ghost.type=="entity-ghost"
            local signal=entity_ghost and (ghost.ghost_type=="rail-signal" or ghost.ghost_type=="rail-chain-signal")
            local layer=entity_ghost and ctx.ghost_rail_layers and ctx.ghost_rail_layers[ghost.unit_number]
            if ok and not clear_error and entity_ghost and ctx.prepare_terrain and (not signal or layer~=nil) then
              local fill=ctx.prepare_terrain(ctx,{{name=ghost.ghost_name,position=ghost.position,direction=ghost.direction,rail_layer=layer}})
              if fill.ok then ok,collided,entity,proxy=pcall(ghost.silent_revive,{raise_revive=opts.raise_events or false}) else terrain_error=fill.error end
            end
            if ok and (valid(entity) or not valid(ghost)) then
              if valid(entity) then created[#created+1]=entity end
              built=built+1
              progress=true
              if valid(proxy) then C.fill_requests(ctx,proxy) end
            else
              refund(ctx,invs,ledger)
              why="Blocked blueprint entity: "..(valid(ghost) and ghost.ghost_name or "unknown")
              if terrain_error then why=why..": "..terrain_error end
              if not ok then why=why..": "..tostring(collided) end
            end
          else refund(ctx,invs,ledger) end
        end
        if why then entry.error=why;again[#again+1]=entry end
      end
    end
    pending=again
  end
  local remaining={}
  for _,entry in ipairs(pending) do
    if valid(entry.ghost) then remaining[#remaining+1]=entry.ghost;errors[#errors+1]=entry.error end
  end
  local requests=0
  for _,entity in ipairs(created) do
    if valid(entity) and valid(entity.item_request_proxy) then requests=requests+#entity.item_request_proxy.item_requests end
  end
  return {ok=#remaining==0,entities=created,built=built,remaining=remaining,error=errors[1],requests_pending=requests,attempted=attempted,scanned=scanned}
end

local function connected(a,b)
  for _,connection in ipairs(a.connections) do if connection.target==b then return true end end
  return false
end
function C.connect_poles(poles,previous,opts)
  opts=opts or {}
  local statistics={copper=0,red=0,green=0,already_connected=0,failed=0}
  local remaining,seen={},{}
  for _,pole in ipairs(poles or {}) do
    if valid(pole) and pole.type=="electric-pole" and not seen[pole] then remaining[#remaining+1]=pole;seen[pole]=true end
  end
  local last=valid(previous) and previous.type=="electric-pole" and previous or nil
  local colors={
    {name="copper",id=defines.wire_connector_id.pole_copper,enabled=opts.copper~=false},
    {name="red",id=defines.wire_connector_id.circuit_red,enabled=opts.red},
    {name="green",id=defines.wire_connector_id.circuit_green,enabled=opts.green}
  }
  while #remaining>0 do
    if last then table.sort(remaining,function(a,b) return distance_squared(a,last)<distance_squared(b,last) end) end
    local pole=table.remove(remaining,1)
    if last and last~=pole and last.surface==pole.surface and last.force==pole.force then
      for _,color in ipairs(colors) do
        if color.enabled then
          local a=last.get_wire_connector(color.id,true)
          local b=pole.get_wire_connector(color.id,true)
          if a and b then
            if connected(a,b) then statistics.already_connected=statistics.already_connected+1
            elseif a.connect_to(b,true) then statistics[color.name]=statistics[color.name]+1
            else statistics.failed=statistics.failed+1 end
          end
        end
      end
    end
    last=pole
  end
  return last,statistics
end

return C
