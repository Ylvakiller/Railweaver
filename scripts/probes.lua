local Q={}
function Q.name(kind)
  local name
  repeat
    storage.railweaver_probe_serial=(storage.railweaver_probe_serial or 0)+1
    name="railweaver-"..kind.."-"..storage.railweaver_probe_serial
  until not game.get_surface(name)
  return name
end
return Q
