-- LuaPlayer.print is private to the initiating player, including multiplayer.
local N={}
function N.send(player,message) player.print(message) end
return N
