-- Rail geometry is supplied by Factorio's planner. No rail offsets or curve
-- radii are approximated here: that is especially important for the 16-way
-- rail ends introduced with the modern curves and half-diagonal rails.
local R = {}
local SurfaceRules=require("__railweaver__/scripts/surface-rules")

local function valid_end(rail_end)
  return rail_end and rail_end.valid and rail_end.rail and rail_end.rail.valid
end

local function signed_turn(from, to)
  return ((to - from + 8) % 16) - 8
end

local function normalize_steering(steering)
  if steering == "left" or steering == -1 then return -1 end
  if steering == "right" or steering == 1 then return 1 end
  return 0
end

function R.heading(rail_end)
  if valid_end(rail_end) then return rail_end.location.direction end
end

function R.layer(rail_end)
  if valid_end(rail_end) then return rail_end.location.rail_layer end
end

function R.turn(from, to)
  return signed_turn(from, to)
end

function R.extensions(rail_end, planner)
  if not valid_end(rail_end) then return nil, "The construction rail end is no longer valid." end
  planner = planner or "rail"
  local item = prototypes.item[planner]
  if not item or item.type ~= "rail-planner" then
    return nil, "The selected item is not a rail planner: " .. tostring(planner)
  end
  return rail_end.get_rail_extensions(planner)
end

local function transition_available(rail_end,extension)
  for _,connection in ipairs{defines.rail_connection_direction.straight,defines.rail_connection_direction.left,defines.rail_connection_direction.right} do
    local next_end=rail_end.make_copy()
    if next_end.move_forward(connection) and next_end.rail.name==extension.name and
       math.abs(next_end.rail.position.x-extension.position.x)<0.01 and
       math.abs(next_end.rail.position.y-extension.position.y)<0.01 then return true end
  end
  return rail_end.rail.surface.can_place_entity{
    name=extension.name,position=extension.position,direction=extension.direction,
    force=rail_end.rail.force,build_check_type=defines.build_check_type.ghost_revive
  }
end

-- Steering is "left"/"straight"/"right" or the explicit signed values -1/0/1.
-- It is intentionally not a defines.riding.direction value: the controller
-- normalizes those values before calling this helper.
function R.choose(rail_end, planner, steering, target_layer)
  local extensions, error = R.extensions(rail_end, planner)
  if not extensions then return nil, error end
  local location = rail_end.location
  target_layer = target_layer == nil and location.rail_layer or target_layer
  local requested_turn = normalize_steering(steering)

  -- The native planner only offers a ramp where the geometry allows one.
  -- Changing layers wins over steering at such a location. At non-cardinal
  -- headings keep constructing on the current layer, allowing the driver to
  -- finish the turn before the requested ramp becomes possible.
  if target_layer ~= location.rail_layer then
    for _, extension in ipairs(extensions) do
      if extension.goal.rail_layer == target_layer and transition_available(rail_end,extension) then return extension end
    end
  end

  local best, best_score
  for _, extension in ipairs(extensions) do
    if extension.goal.rail_layer == location.rail_layer then
      local delta = signed_turn(location.direction, extension.goal.direction)
      local score
      if requested_turn == 0 then
        score = math.abs(delta) * 100
      elseif delta * requested_turn > 0 then
        score = math.abs(delta) -- Prefer the smallest legal turn in that direction.
      elseif delta == 0 then
        score = 100
      else
        score = 200 + math.abs(delta)
      end
      -- Stable native enumeration breaks equal scores deterministically.
      if best_score == nil or score < best_score then best, best_score = extension, score end
    end
  end
  if not best then return nil, "The rail planner has no extension on the requested layer." end
  return best
end

-- Return a NEW RailEnd pointing away from the original end on the built rail.
-- move_forward performs the native connection calculation and handles all
-- straight, curved, half-diagonal and ramp transitions without special cases.
function R.advance(rail_end, built_entity)
  if not valid_end(rail_end) then return nil, "The original rail end is no longer valid." end
  if not built_entity or not built_entity.valid then return nil, "The new rail entity is invalid." end
  for _, connection in ipairs{
    defines.rail_connection_direction.straight,
    defines.rail_connection_direction.left,
    defines.rail_connection_direction.right
  } do
    local next_end = rail_end.make_copy()
    if next_end.move_forward(connection) and next_end.rail == built_entity then return next_end end
  end
  return nil, "The placed rail did not connect to the construction end."
end

-- Native endpoint locations are also legal support attachment candidates.
-- Construction still checks support placement and then verifies the supported
-- rail with can_place_entity; a generic create_entity call bypasses that rule.
function R.support_candidates(extension, planner)
  local item = prototypes.item[planner or "rail"]
  local support = item and item.support
  if not support or extension.goal.rail_layer ~= defines.rail_layer.elevated then return {} end
  local goal = extension.goal
  return {{name=support.name, position={x=goal.position.x,y=goal.position.y}, direction=goal.direction}}
end

local function same_position(a,b)
  return math.abs(a.x-b.x)<0.01 and math.abs(a.y-b.y)<0.01
end

local function parameters(definition,force)
  return {name=definition.name,position=definition.position,direction=definition.direction,quality=definition.quality,
    force=force,raise_built=false,create_build_effect_smoke=false,snap_to_grid=false,preserve_ghosts_and_corpses=true,
    build_check_type=defines.build_check_type.ghost_revive}
end

local function definition(extension)
  return {name=extension.name,position={x=extension.position.x,y=extension.position.y},
    direction=extension.direction,goal={position={x=extension.goal.position.x,y=extension.goal.position.y},
      direction=extension.goal.direction,rail_layer=extension.goal.rail_layer}}
end

local function find_existing(surface,def,force)
  for _,entity in pairs(surface.find_entities_filtered{name=def.name,position=def.position,radius=0.05,force=force}) do
    local modulus=(entity.type=="rail-support" or entity.type:find("straight%-rail")) and 8 or 16
    if entity.valid and same_position(entity.position,def.position) and entity.direction%modulus==(def.direction or 0)%modulus and (not def.quality or entity.quality.name==def.quality) then return entity end
  end
end

-- Supports must attach to a real native support spot. Merely planting a remote
-- support does not make the first unsupported rail legal: build FROM that
-- support back toward the current end. The planner below discovers geometry in
-- one synchronous Lua call, cleans up all temporary entities before returning,
-- and validates every piece in the same reverse order that construction uses.
-- No build events are raised, no inventory is touched, and existing entities
-- are never destroyed. The controller must still reserve items and commit the
-- returned build_order after building the support. Both ends are filled when
-- needed to bridge the full legal support range without an unsupported gap.
function R.plan_span(rail_end,planner,steering,target_layer,opts)
  opts=opts or {}
  if not valid_end(rail_end) then return nil,"The construction rail end is no longer valid." end
  planner=planner or "rail"
  local item=prototypes.item[planner]
  local support=opts.support_name and prototypes.entity[opts.support_name] or item and item.support
  if not support then return nil,"The selected rail planner has no elevated rail support." end
  local surface,force=rail_end.rail.surface,rail_end.rail.force
  local restricted=SurfaceRules.reason(surface,support.name) or SurfaceRules.reason(surface,rail_end.rail.name)
  if restricted then return nil,restricted end
  local created={}
  local function cleanup()
    for i=#created,1,-1 do if created[i].valid then created[i].destroy{raise_destroy=false} end end
    created={}
  end
  local function create_owned(def)
    local entity=surface.create_entity(parameters(def,force))
    if entity then created[#created+1]=entity end
    return entity
  end
  local ok,result,message=pcall(function()
    local rails,candidates={},{}
    local cursor=rail_end.make_copy()
    local length=0
    local range=support.support_range or 11
    local max_length=math.max(4,math.min(opts.max_length or opts.max_distance or range*2,range*2,64))
    local max_steps=math.max(1,math.min(opts.max_steps or 32,64))
    for step=1,max_steps do
      local current_steering=steering
      if opts.target_heading~=nil then
        local delta=signed_turn(cursor.location.direction,opts.target_heading)
        current_steering=delta<0 and "left" or delta>0 and "right" or "straight"
      end
      local extension,error=R.choose(cursor,planner,current_steering,target_layer)
      if not extension then return nil,error end
      local def=definition(extension);def.quality=opts.rail_quality
      local existing=find_existing(surface,def,force)
      local entity=existing or create_owned(def)
      if not entity then break end
      local next_end,advance_error=R.advance(cursor,entity)
      if not next_end then return nil,advance_error end
      length=length+entity.rail_length
      rails[#rails+1]=def
      cursor=next_end
      if cursor.location.rail_layer==defines.rail_layer.elevated then
        local available=R.support_candidates(extension,planner)
        for _,candidate in ipairs(available) do
          candidate.name=support.name;candidate.quality=opts.support_quality
          candidates[#candidates+1]={support=candidate,count=#rails,length=length,goal=def.goal}
        end
      end
      if length>=max_length then break end
    end
    cleanup()
    -- Try the farthest terminal support first, then shorter spans. This finds
    -- the next legal support attachment without leaving an unsupported gap.
    for pass=1,2 do
    for i=#candidates,1,-1 do
      local candidate=candidates[i]
      local support_entity=find_existing(surface,candidate.support,force)
      local support_existing=support_entity~=nil
      local support_params=parameters(candidate.support,force)
      local free=support_entity~=nil or surface.can_place_entity(support_params)
      local prepare,cliffs=false,false
      if not free and opts.can_prepare then prepare,cliffs=opts.can_prepare(candidate.support)end
      -- Prefer a legal location requiring no explosives, trying all shorter
      -- native support spots before considering cliff removal at all.
      local eligible=pass==1 and (free or prepare and not cliffs) or pass==2 and prepare and cliffs
      if eligible then
        support_entity=support_entity or create_owned(candidate.support)
        if support_entity then
          local pending,build_order={},{}
          for n=candidate.count,1,-1 do pending[#pending+1]=rails[n]end
          local progress=true
          while #pending>0 and progress do
            progress=false;local again={}
            for _,def in ipairs(pending)do
              if find_existing(surface,def,force)then progress=true
              elseif surface.can_place_entity(parameters(def,force))then
                if create_owned(def)then build_order[#build_order+1]=def;progress=true else again[#again+1]=def end
              else again[#again+1]=def end
            end
            pending=again
          end
          local valid=#pending==0
          if valid then
            local chosen={}
            for n=1,candidate.count do chosen[#chosen+1]=rails[n] end
            local answer={rails=chosen,support=candidate.support,goal=candidate.goal,
              length=candidate.length,support_existing=support_existing,reverse_build=true,build_order=build_order}
            cleanup()
            return answer
          end
        end
      end
      cleanup()
    end
    end
    return nil,"No supported span fits the next legal rail-support spot; terrain or clearance blocks construction."
  end)
  cleanup()
  if not ok then return nil,"Rail span planning failed safely: "..tostring(result) end
  return result,message
end

return R
