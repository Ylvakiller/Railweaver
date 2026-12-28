-- One source policy for entities, requests, terrain fill and refunds.
local I={}
function I.include_player(ctx)
  if ctx.include_player~=nil then return ctx.include_player==true end
  local player=ctx.player
  local setting=player and player.valid and player.mod_settings["railweaver-take-from-inventory"]
  return setting and setting.value==true or false
end
function I.player_inventory(player)
  if player.controller_type==defines.controllers.remote then
    local character=player.character
    return character and character.valid and character.get_main_inventory() or nil
  end
  return player.get_main_inventory()
end
function I.collect(ctx)
  if ctx.inventories then return ctx.inventories end
  local result,seen={},{}
  local function add(inv)
    if inv and inv.valid and not seen[inv] then seen[inv]=true;result[#result+1]=inv end
  end
  if I.include_player(ctx) and ctx.player and ctx.player.valid then add(I.player_inventory(ctx.player)) end
  if ctx.train and ctx.train.valid then
    for _,wagon in ipairs(ctx.train.cargo_wagons) do add(wagon.get_inventory(defines.inventory.cargo_wagon)) end
  end
  return result
end
return I
