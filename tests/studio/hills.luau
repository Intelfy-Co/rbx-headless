-- Paths over smooth terrain.
for _, c in workspace:GetChildren() do if c:IsA("BasePart") and c.ClassName ~= "Terrain" then c:Destroy() end end
local function probe(prefix, run)
	for line in run():gmatch("[^\n]+") do
		local name, answer = line:match("^(.-) = (.*)$")
		if name then P(prefix .. " " .. name, answer) end
	end
end
-- Where the ground is one floor.
probe("cells", function()
local out={"TPC"} local V=Vector3.new local PS=game:GetService("PathfindingService") local T=workspace.Terrain T:Clear()
local M=Enum.Material local maps={}
local function ramp(k,deg,base,mat)
 local o=V((k%12)*128+32,400,-8928+(k//12)*128) local n=20 local m,c={},{} local s=math.tan(math.rad(deg))
 for x=1,n do m[x],c[x]={},{} for y=1,25 do m[x][y],c[x][y]={},{} for z=1,n do
  local h=base+16+s*((x-.5)*4-8) local f=math.clamp((h-(y-1)*4)/4,0,1)
  m[x][y][z]=f>0 and mat or M.Air c[x][y][z]=f end end end
 T:WriteVoxels(Region3.new(o+V(-40,-16,-40),o+V(40,84,40)),4,m,c) maps[#maps+1]={k=k,o=o,d=deg,b=base,m=mat.Name}
 if k%6==5 then task.wait() end
end
local k=0 for _,d in {0,8,20,35} do for b=0,3.75,.25 do ramp(k,d,b,M.Grass) k+=1 end end
for _,mt in {M.Sand,M.Rock,M.Concrete,M.Ice} do for b=0,3,1 do ramp(k,0,b,mt) k+=1 end end
task.wait(8)
local todo=0
for _,e in maps do local r={} for i,c in {{-31.4,-31.4},{-31.4,31.4},{31.4,-31.4},{31.4,31.4}} do
 local x,z=c[1],c[2] local h=workspace:Raycast(e.o+V(x,140,z),V(0,-180,0)) local g=h and h.Position.Y-e.o.Y or -99
 todo+=1 task.spawn(function() local p=PS:CreatePath({AgentRadius=1,AgentHeight=5,AgentCanJump=false,WaypointSpacing=1000}) p:ComputeAsync(e.o+V(x,g+2,z),e.o+V(x*.9,g+2,z*.9))
  local w=p:GetWaypoints()[1] r[i]=("%.2f:%s"):format(g,w and ("%.2f"):format(w.Position.Y-e.o.Y) or p.Status.Name) todo-=1 end) end e.r=r end
while todo>0 do task.wait() end
for _,e in maps do out[#out+1]=("%s %d %.2f = "):format(e.m,e.d,e.b)..table.concat(e.r," ") end T:Clear() return table.concat(out,"\n")
end)
-- Heights of the mesh.
probe("heights", function()
local out={"TPM"} local V=Vector3.new local PS=game:GetService("PathfindingService") local T=workspace.Terrain T:Clear() local M=Enum.Material
local maps={{V(160,400,-8800),2},{V(288,0,-8800),2},{V(544,400,-8288),0},{V(160,0,-8672),1},{V(288,0,-8672),3},{V(416,0,-8672),2,M.Ice},{V(160,0,-8544),1,M.Ice},{V(288,0,-8544),0,M.Slate}} local J={}
for _,e in maps do local o,b,mt=e[1],e[2],e[3] or M.Rock local n=20 local m,c={},{}
for x=1,n do m[x],c[x]={},{} for y=1,8 do m[x][y],c[x][y]={},{} for z=1,n do local f=math.clamp((b+16-(y-1)*4)/4,0,1) m[x][y][z]=f>0 and mt or M.Air c[x][y][z]=f end end end
T:WriteVoxels(Region3.new(o+V(-40,-16,-40),o+V(40,16,40)),4,m,c)
local F=Instance.new("Folder") for i=-1,63,4 do for k=1,2 do local p=Instance.new("Part") p.Anchored=true p.Size=k==1 and V(1,60,66) or V(66,60,1) p.Position=o+(k==1 and V(-31.5+i,20,0) or V(0,20,-31.5+i)) p.Parent=F end end F.Parent=workspace J[#J+1]=F task.wait() end task.wait(8)
local todo=0
for _,e in maps do e.r={} for i=0,31 do for j=0,31 do todo+=1 local x,z=-32+(i//2)*4+(i%2==0 and .05 or 2.95),-32+(j//2)*4+(j%2==0 and .05 or 2.95) task.spawn(function() local p=PS:CreatePath({AgentRadius=1,AgentHeight=5,AgentCanJump=false,WaypointSpacing=1000}) p:ComputeAsync(e[1]+V(x,5,z),e[1]+V(x+(i%2==0 and .5 or -.5),5,z)) local w=p:GetWaypoints()[1] e.r[i*32+j+1]=w and ("%d"):format(math.round(w.Position.Y-e[1].Y)) or "-" todo-=1 end) end end task.wait() end
while todo>0 do task.wait() end for i,e in maps do out[#out+1]="nav"..i.." = "..table.concat(e.r," ") end for _,f in J do f:Destroy() end T:Clear() return table.concat(out,"\n")
end)
-- Heights along the edges of tiles.
probe("edges", function()
local out={"TPW"} local V=Vector3.new local PS=game:GetService("PathfindingService") local T=workspace.Terrain T:Clear() local M=Enum.Material
local maps={} for k,q in {{22,.09},{28,.11},{34,.08}} do local o=V(k*320-640,0,2688) local n=36 local m,c={},{}
for x=1,n do m[x],c[x]={},{} for y=1,16 do m[x][y],c[x][y]={},{} for z=1,n do
 local h=24+q[1]*math.noise(x*q[2]+k*7.7+3,z*q[2],k*1.3+5) local f=math.clamp((h-(y-1)*4)/4,0,1) m[x][y][z]=f>0 and M.Grass or M.Air c[x][y][z]=f end end end
T:WriteVoxels(Region3.new(o+V(-72,-16,-72),o+V(72,48,72)),4,m,c) maps[k]=o end task.wait(4)
local todo=0 local G={}
for k,o in maps do for a=1,4 do for t=-60,59.5,.5 do todo+=1 task.spawn(function()
 local s=a%2==1 and -.02 or .02 local x,z=s,t if a>2 then x,z=t,s end
 local h=workspace:Raycast(o+V(x,60,z),V(0,-120,0)) local g if h then local p=PS:CreatePath({AgentRadius=1,AgentHeight=5,AgentCanJump=false})
 p:ComputeAsync(h.Position+V(0,1,0),h.Position+V(0,1,0)+(a>2 and V(.05,0,0) or V(0,0,.05))) local w=p:GetWaypoints()[1] g=w and ("%.1f"):format(w.Position.Y-o.Y) end G[k.." "..a.." "..t]=g or "-" todo-=1 end) end end task.wait() end
while todo>0 do task.wait() end
for k in maps do for a=1,4 do local s={} for t=-60,59.5,.5 do s[#s+1]=G[k.." "..a.." "..t] end out[#out+1]=k.."_"..a.." = "..table.concat(s," ") end end
T:Clear() return table.concat(out,"\n")
end)
-- Routes over the maps the rules were found on.
probe("route", function()
local out={"TPA"} local V=Vector3.new local PS=game:GetService("PathfindingService") local T=workspace.Terrain T:Clear()
local M=Enum.Material local maps={}
local function hill(k,amp,freq,mats)
 -- 16x16 voxels in the middle of a 64-stud tile's square, with room around
 local o=V(k*192+32,400,-8928) local n=20 local m,c={},{}
 for x=1,n do m[x],c[x]={},{} for y=1,14 do m[x][y],c[x][y]={},{} for z=1,n do
  local h=16+amp*(math.noise(x*freq+k*7.3,z*freq,k*1.7)) local f=math.clamp((h-(y-1)*4)/4,0,1)
  m[x][y][z]=f>0 and (mats and mats[1+math.floor((math.noise(x*.3,z*.3,k+.5)+.5)*#mats*.999)] or M.Grass) or M.Air c[x][y][z]=f end end end
 T:WriteVoxels(Region3.new(o+V(-40,-16,-40),o+V(40,40,40)),4,m,c) maps[#maps+1]={k=k,o=o}
end
hill(0,0,.1) hill(1,6,.1) hill(2,12,.1) hill(3,20,.1) hill(4,30,.12) hill(5,16,.25) hill(6,40,.09) hill(7,24,.15,{M.Grass,M.Rock,M.Sand})
task.wait(6)
local R=Random.new(5) local todo=0
for _,e in maps do for i=1,24 do
 local function pt() local x,z=R:NextNumber(-30,30),R:NextNumber(-30,30) local h=workspace:Raycast(e.o+V(x,60,z),V(0,-120,0)) return h and h.Position-e.o+V(0,3,0) or V(x,3,z) end
 local a,b=pt(),pt() todo+=1 local slot=#out+1 out[slot]=""
 task.spawn(function() local p=PS:CreatePath({AgentRadius=i%3==0 and 2 or 1,AgentHeight=5,AgentCanJump=i%2==0,WaypointSpacing=i%4==1 and 4 or 1000}) p:ComputeAsync(e.o+a,e.o+b)
  local t={} for _,w in p:GetWaypoints() do local q=w.Position-e.o t[#t+1]=("%.2f,%.2f,%.2f"):format(q.X,q.Y,q.Z)..(w.Action.Name=="Walk" and "" or w.Action.Name) end out[slot]=e.k.." "..i.." = "..p.Status.Name.." "..table.concat(t," ") todo-=1 end)
end end
while todo>0 do task.wait() end T:Clear() return table.concat(out,"\n")
end)
-- Routes over maps that the first rules were not found on.
probe("held", function()
local out={"TPZ"} local V=Vector3.new local PS=game:GetService("PathfindingService") local T=workspace.Terrain T:Clear()
local M=Enum.Material local maps={}
local function hill(k,amp,freq,mats) local o=V((k%5)*320-640,0,2048+(k//5)*320) local n=40 local m,c={},{}
 for x=1,n do m[x],c[x]={},{} for y=1,14 do m[x][y],c[x][y]={},{} for z=1,n do
  local h=16+amp*(math.noise(x*freq+k*3.1+90,z*freq,k*4.7+21)) local f=math.clamp((h-(y-1)*4)/4,0,1)
  m[x][y][z]=f>0 and (mats and mats[1+math.floor((math.noise(x*.25,z*.25,k+7.5)+.5)*#mats*.999)] or M.Grass) or M.Air c[x][y][z]=f end end end
 T:WriteVoxels(Region3.new(o+V(-80,-16,-80),o+V(80,40,80)),4,m,c) maps[#maps+1]={k=k,o=o} end
hill(0,6,.1) hill(1,10,.07) hill(2,13,.12) hill(3,17,.09) hill(4,21,.1) hill(5,26,.08) hill(6,8,.18,{M.Grass,M.Rock,M.Sand}) hill(7,12,.1,{M.Ground,M.Mud}) hill(8,15,.09,{M.Slate,M.Snow,M.LeafyGrass}) hill(9,20,.08,{M.Grass,M.Sandstone,M.Rock,M.Asphalt})
task.wait(8)
local R=Random.new(4242) local todo=0
for _,e in maps do for i=1,24 do
 local function pt() local x,z=R:NextNumber(-55,55),R:NextNumber(-55,55) local h=workspace:Raycast(e.o+V(x,60,z),V(0,-120,0)) return h and h.Position-e.o+V(0,3,0) or V(x,3,z) end
 local a,b=pt(),pt() todo+=1 local slot=#out+1 out[slot]=""
 task.spawn(function() local p=PS:CreatePath({AgentRadius=i%3==0 and 2 or 1,AgentHeight=5,AgentCanJump=i%2==0,WaypointSpacing=i%4==1 and 4 or 1000}) p:ComputeAsync(e.o+a,e.o+b)
  local t={} for _,w in p:GetWaypoints() do local q=w.Position-e.o t[#t+1]=("%.2f,%.2f,%.2f"):format(q.X,q.Y,q.Z)..(w.Action.Name=="Walk" and "" or w.Action.Name)..w.Label:sub(1,2) end out[slot]=e.k.." "..i.." = "..p.Status.Name.." "..table.concat(t," ") todo-=1 end)
end end
while todo>0 do task.wait() end T:Clear() return table.concat(out,"\n")
end)
-- Routes over maps that were not used to find the rules.
probe("unseen", function()
local out={"TPN"} local V=Vector3.new local PS=game:GetService("PathfindingService") local T=workspace.Terrain T:Clear()
local M=Enum.Material local maps={}
local function hill(k,amp,freq,mats) local o=V((k%5)*320-640,0,2048+(k//5)*320) local n=40 local m,c={},{}
 for x=1,n do m[x],c[x]={},{} for y=1,14 do m[x][y],c[x][y]={},{} for z=1,n do
  local h=16+amp*(math.noise(x*freq+k*7.3+150,z*freq,k*3.9+61)) local f=math.clamp((h-(y-1)*4)/4,0,1)
  m[x][y][z]=f>0 and (mats and mats[1+math.floor((math.noise(x*.27,z*.27,k+31.5)+.5)*#mats*.999)] or M.Grass) or M.Air c[x][y][z]=f end end end
 T:WriteVoxels(Region3.new(o+V(-80,-16,-80),o+V(80,40,80)),4,m,c) maps[#maps+1]={k=k,o=o} end
hill(0,7,.09) hill(1,11,.08) hill(2,15,.11) hill(3,19,.08) hill(4,23,.09) hill(5,30,.07) hill(6,9,.16,{M.Rock,M.Snow}) hill(7,13,.11,{M.Grass,M.Mud,M.Sand}) hill(8,17,.08,{M.Slate,M.Basalt,M.LeafyGrass}) hill(9,22,.07,{M.Ice,M.Sandstone,M.Rock,M.Asphalt})
task.wait(8)
local R=Random.new(9191) local todo=0
for _,e in maps do for i=1,24 do
 local function pt() local x,z=R:NextNumber(-55,55),R:NextNumber(-55,55) local h=workspace:Raycast(e.o+V(x,60,z),V(0,-120,0)) return h and h.Position-e.o+V(0,3,0) or V(x,3,z) end
 local a,b=pt(),pt() todo+=1 local slot=#out+1 out[slot]=""
 task.spawn(function() local p=PS:CreatePath({AgentRadius=({1,2,.5,1.5,3,1})[i%6+1],AgentHeight=5,AgentCanJump=i%2==0,WaypointSpacing=i%4==1 and 4 or 1000}) p:ComputeAsync(e.o+a,e.o+b)
  local t={} for _,w in p:GetWaypoints() do local q=w.Position-e.o t[#t+1]=("%.2f,%.2f,%.2f"):format(q.X,q.Y,q.Z)..(w.Action.Name=="Walk" and "" or w.Action.Name)..w.Label:sub(1,2) end out[slot]=e.k.." "..i.." = "..p.Status.Name.." "..table.concat(t," ") todo-=1 end)
end end
while todo>0 do task.wait() end T:Clear() return table.concat(out,"\n")
end)
-- Ways out of a hollow, for agents of every width.
probe("pocket", function()
local out={"TPX2"} local V=Vector3.new local PS=game:GetService("PathfindingService") local T=workspace.Terrain T:Clear() local M=Enum.Material local maps={}
local function hill(k,amp,freq,mats)
 local o=V((k%5)*320-640,0,2048+(k//5)*320) local n=40 local m,c={},{}
 for x=1,n do m[x],c[x]={},{} for y=1,14 do m[x][y],c[x][y]={},{} for z=1,n do
  local h=16+amp*(math.noise(x*freq+k*5.9+40,z*freq,k*2.3+11)) local f=math.clamp((h-(y-1)*4)/4,0,1)
  m[x][y][z]=f>0 and (mats and mats[1+math.floor((math.noise(x*.3,z*.3,k+.5)+.5)*#mats*.999)] or M.Grass) or M.Air c[x][y][z]=f end end end
 T:WriteVoxels(Region3.new(o+V(-80,-16,-80),o+V(80,40,80)),4,m,c) maps[#maps+1]={k=k,o=o} end
hill(1,9,.12) task.wait(4) local o=maps[1].o local left=0
local function at(x,z) return workspace:Raycast(o+V(x,60,z),V(0,-120,0)).Position+V(0,1,0) end
local P={{64.6,-20},{70,-25},{76,-25.2},{70,-40},{70,-10}}
for _,r in {.5,1.05,1.5,1.7,2} do for i,a in P do for j,b in P do if i~=j then left+=1 local s=#out+1 out[s]="" task.spawn(function() local p=PS:CreatePath({AgentRadius=r,AgentHeight=5,AgentCanJump=false,WaypointSpacing=1000}) p:ComputeAsync(at(a[1],a[2]),at(b[1],b[2])) local t={p.Status.Name} for _,w in p:GetWaypoints() do local q=w.Position-o t[#t+1]=("%.2f,%.2f,%.2f"):format(q.X,q.Y,q.Z) end out[s]=r.." "..i..j.." = "..table.concat(t," ") left-=1 end) end end end end
while left>0 do task.wait() end
T:Clear() return table.concat(out,"\n")
end)
