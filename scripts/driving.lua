-- Remote view is a camera; remote driving is a separate virtual driver.
local D={}
function D.blocked(player)
  local current=player.vehicle
  if current and current.valid and current~=player.physical_vehicle then return "remote" end
  if player.controller_type==defines.controllers.remote then
    if player.vehicle and player.vehicle.valid then return "remote" end
    if player.mod_settings["railweaver-disable-in-map-view"].value then return "map" end
  end
end
function D.physical_vehicle(player,allow_disconnected)
  if not player or not player.valid or not player.connected and not allow_disconnected then return nil end
  if player.physical_controller_type~=defines.controllers.character then return nil end
  local character,vehicle=player.character,player.physical_vehicle
  if not character or not character.valid or character.player~=player then return nil end
  if not vehicle or not vehicle.valid or vehicle.type~="locomotive" or character.vehicle~=vehicle then return nil end
  if vehicle.get_driver()~=character then return nil end
  return vehicle
end
function D.vehicle(player,allow_disconnected)
  if not player or not player.valid then return nil end
  local blocked=D.blocked(player)
  if blocked then return nil,blocked end
  return D.physical_vehicle(player,allow_disconnected)
end
function D.train(player,allow_disconnected)
  local vehicle,reason=D.vehicle(player,allow_disconnected)
  return vehicle and vehicle.train,vehicle,reason
end
function D.riding_state(player) return player.character.riding_state end
function D.set_riding_state(player,value) player.character.riding_state=value end
function D.reason(reason)
  if reason=="remote" then return "Remote driving is not supported; enter the physical locomotive driver seat" end
  if reason=="map" then return "Disabled in map view by your per-player setting" end
  return "Enter the locomotive driver seat to enable"
end
return D
