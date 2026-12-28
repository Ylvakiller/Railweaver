-- Measure in the source blueprint's travel frame: quarter-turn rotations of
-- both the layout and its grid leave this longitudinal distance unchanged.
local A={minimum=2,maximum=512}
local vectors={{0,-1},{1,-2},{1,-1},{2,-1},{1,0},{2,1},{1,1},{1,2},
  {0,1},{-1,2},{-1,1},{-2,1},{-1,0},{-2,-1},{-1,-1},{-1,-2}}
local function gcd(a,b) while b~=0 do a,b=b,a%b end;return a end
local function lcm(a,b) return a/gcd(a,b)*b end
local function coordinates(p) return p.x or p[1],p.y or p[2] end
local function footprint(template)
  local direction=vectors[(template.heading or 0)%16+1]
  local norm=math.sqrt(direction[1]^2+direction[2]^2)
  local fx,fy=direction[1]/norm,direction[2]/norm
  local low,high=math.huge,-math.huge
  if template.rail_extent then low,high=template.rail_extent.low,template.rail_extent.high end
  local function include(x,y)
    local projection=x*fx+y*fy
    low=math.min(low,projection);high=math.max(high,projection)
  end
  for _,entity in ipairs(template.entities or {}) do
    local x,y=coordinates(entity.position)
    local prototype=prototypes.entity[entity.name]
    local kind=prototype and prototype.type or ""
    local rail=kind:find("rail") and kind~="rail-support" and kind~="rail-signal" and kind~="rail-chain-signal"
    local managed=kind=="electric-pole" or kind=="rail-signal" or kind=="rail-chain-signal" or kind=="roboport" and not template.snap
    if rail and not template.rail_extent then
      -- Older saved templates have no native endpoint extent. Their rail
      -- centres and average reference pitch preserve a one-row diagonal.
      local count=0;for _ in pairs(template.reference_rail_numbers or {}) do count=count+1 end
      local pitch=(template.rail_length or 2)/math.max(1,count)
      include(x-fx*pitch/2,y-fy*pitch/2);include(x+fx*pitch/2,y+fy*pitch/2)
    end
    if not rail and not managed then
    local box=prototype and prototype.selection_box
    local a,b=box and box.left_top,box and box.right_bottom
    local ax,ay=a and a.x or -0.5,a and a.y or -0.5
    local bx,by=b and b.x or 0.5,b and b.y or 0.5
    local angle=(entity.direction or 0)*math.pi/8
    local c,s=math.cos(angle),math.sin(angle)
    for _,corner in ipairs{{ax,ay},{ax,by},{bx,ay},{bx,by}} do
      include(x+corner[1]*c-corner[2]*s,y+corner[1]*s+corner[2]*c)
    end
    end
  end
  for _,tile in ipairs(template.tiles or {}) do
    local x,y=coordinates(tile.position)
    include(x,y);include(x+1,y);include(x,y+1);include(x+1,y+1)
  end
  if low==math.huge then return template.repeat_distance or 0 end
  return math.max(template.rail_length or 0,high-low)
end
local function grid_length(template)
  local x,y=coordinates(template.snap)
  if x<=0 or y<=0 then return nil end
  local vector=vectors[(template.heading or 0)%16+1]
  -- Rail anchors advance on a two-tile lattice. Odd or rectangular grids may
  -- require several cells before the next rail anchor actually snaps again.
  if x==math.floor(x) and y==math.floor(y) then
    local multiplier=2
    if vector[1]~=0 then multiplier=lcm(multiplier,x/gcd(x,math.abs(vector[1]))) end
    if vector[2]~=0 then multiplier=lcm(multiplier,y/gcd(y,math.abs(vector[2]))) end
    return multiplier*math.sqrt(vector[1]^2+vector[2]^2)
  end
  return math.abs(vector[1])*x+math.abs(vector[2])*y
end
function A.measure(template,use_grid)
  if not template then return nil end
  local grid=use_grid and template.snap~=nil
  local cache=template.lookahead_lengths or {};template.lookahead_lengths=cache
  local key=grid and "block-grid-v4" or "block-track-v4"
  local requested=cache[key]
  if not requested then
    local extent=footprint(template)
    -- Snap spacing can deliberately be smaller than the blueprint. It is
    -- the repeat interval, not permission to truncate the placed block.
    requested=grid and math.max(grid_length(template) or 0,extent) or extent
    if not requested then return nil end
    -- Rounding a diagonal 2*sqrt(2) row up to 3 tiles requests two
    -- rail pieces. Keep the native length, including fractional lengths.
    requested=math.max(0,requested);cache[key]=requested
  end
  return math.max(A.minimum,math.min(A.maximum,requested)),
    {requested=requested,source=grid and "1 snapped blueprint block" or "1 blueprint block",capped=requested>A.maximum}
end
return A
