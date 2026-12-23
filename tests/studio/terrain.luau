-- Voxels, fills and the surface of smooth terrain.
for _, c in workspace:GetChildren() do if c:IsA("BasePart") and c.ClassName ~= "Terrain" then c:Destroy() end end
local function probe(prefix, run)
	for line in run():gmatch("[^\n]+") do
		local name, answer = line:match("^(.-) = (.*)$")
		if name then P(prefix .. " " .. name, answer) end
	end
end
-- What a voxel holds after each way of filling it.
probe("write", function()
local NAME="TSV" local out={NAME} local V=Vector3.new local T=workspace.Terrain T:Clear() local M=Enum.Material local G,A,Wt=M.Grass,M.Air,M.Water
local cell=Region3.new(V(0,0,0),V(4,4,4)) local ch={"SolidMaterial","SolidOccupancy","LiquidOccupancy"}
local function rd() local r=T:ReadVoxelChannels(cell,4,ch) local m,q=T:ReadVoxels(cell,4) return ("%.4f %.4f / %s %.4f"):format(r.SolidOccupancy[1][1][1]*255,r.LiquidOccupancy[1][1][1]*255,m[1][1][1].Name,q[1][1][1]*256) end
for _,q in {.001,.002,.003,.1,.25,.3,.5,.7,.9,.99,.996,.998,.9999,1} do for _,m in {G,Wt} do T:Clear() T:WriteVoxels(cell,4,{{{m}}},{{{q}}}) local a=rd() T:Clear() T:FillBlock(CFrame.new(2,2*q,2),V(4,4*q,4),m) local b=rd() T:Clear() T:FillBall(V(2,2,2),4*q-2,m) local d=rd() T:Clear() T:WriteVoxelChannels(cell,4,{SolidMaterial={{{G}}},SolidOccupancy={{{m==G and q or 0}}},LiquidOccupancy={{{m==Wt and q or 0}}}}) out[#out+1]=m.Name.." "..q.." = write "..a.." | block "..b.." | ball "..d.." | channel "..rd() end end
T:Clear() T:WriteVoxels(cell,4,{{{G}}},{{{.4}}}) T:FillBlock(CFrame.new(2,.8,2),V(4,1.6,4),Wt) out[#out+1]="both = "..rd() T:ReplaceMaterial(cell,4,G,Wt) out[#out+1]="replaced = "..rd() T:ReplaceMaterial(cell,4,Wt,G) out[#out+1]="back = "..rd()
T:Clear() T:WriteVoxels(cell,4,{{{Wt}}},{{{.4}}}) out[#out+1]="w = "..rd() T:ReplaceMaterial(cell,4,Wt,G) out[#out+1]="w to g = "..rd() T:ReplaceMaterial(cell,4,G,Wt) out[#out+1]="g to w = "..rd() T:ReplaceMaterial(cell,4,Wt,A) out[#out+1]="w to a = "..rd()
T:Clear() T:FillBlock(CFrame.new(2,.8,2),V(4,1.6,4),G) T:FillBlock(CFrame.new(2,1.2,2),V(4,2.4,4),Wt) out[#out+1]="shore = "..rd() T:ReplaceMaterial(cell,4,Wt,A) out[#out+1]="shore w to a = "..rd() T:FillBlock(CFrame.new(2,1.2,2),V(4,2.4,4),Wt) T:ReplaceMaterial(cell,4,Wt,M.Rock) out[#out+1]="shore w to r = "..rd() T:ReplaceMaterial(cell,4,G,Wt) out[#out+1]="shore g to w = "..rd() T:Clear() return table.concat(out,"\n")
end)
-- Materials, sizes and regions that terrain refuses.
probe("fill", function()
local NAME="TSU" local out={NAME} local V=Vector3.new local T=workspace.Terrain T:Clear() local M=Enum.Material local G,A,Wt=M.Grass,M.Air,M.Water
local cell=Region3.new(V(0,0,0),V(4,4,4)) local I=CFrame.identity
local function rd() local m,q=T:ReadVoxels(cell,4) return m[1][1][1].Name.." "..q[1][1][1]*256 end
local function try(n,f,...) T:Clear() local ok,e=pcall(f,...) out[#out+1]=n.." = "..tostring(ok).." "..(ok and "" or tostring(e)).." | "..rd() end
local big=Region3.new(V(0,0,0),V(4,4,4)*200)
for _,m in {M.Plastic,M.Neon,M.Metal,M.CorrodedMetal,M.Wood,M.Cardboard,M.Rubber} do try("fillball "..m.Name,T.FillBall,T,V(2,2,2),8,m) try("write "..m.Name,T.WriteVoxels,T,cell,4,{{{m}}},{{{1}}}) end
try("fillregion plastic",T.FillRegion,T,cell,4,M.Plastic) try("replace plastic to",function() T:FillRegion(cell,4,G) T:ReplaceMaterial(cell,4,G,M.Plastic) end) try("replace plastic from",T.ReplaceMaterial,T,cell,4,M.Plastic,G)
try("res 2",T.FillRegion,T,cell,2,G) try("unaligned",T.FillRegion,T,Region3.new(V(0,0,0),V(3,4,4)),4,G) try("write unaligned",T.WriteVoxels,T,Region3.new(V(1,0,0),V(5,4,4)),4,{{{G}}},{{{1}}}) try("read unaligned",T.ReadVoxels,T,Region3.new(V(1,0,0),V(5,4,4)),4) try("read res",T.ReadVoxels,T,cell,3)
try("big read",T.ReadVoxels,T,big,4)
try("write occ 2",T.WriteVoxels,T,cell,4,{{{G}}},{{{2}}}) try("write occ -1",T.WriteVoxels,T,cell,4,{{{G}}},{{{-1}}}) try("write occ nan",T.WriteVoxels,T,cell,4,{{{G}}},{{{0/0}}}) try("write occ str",T.WriteVoxels,T,cell,4,{{{G}}},{{{"x"}}}) try("write mat str",T.WriteVoxels,T,cell,4,{{{"Grass"}}},{{{1}}}) try("write missing",T.WriteVoxels,T,cell,4,{{}},{{}}) try("write missing2",T.WriteVoxels,T,cell,4,{},{}) try("write air",T.WriteVoxels,T,cell,4,{{{A}}},{{{1}}}) try("write water",T.WriteVoxels,T,cell,4,{{{Wt}}},{{{.3}}}) try("write extra",T.WriteVoxels,T,cell,4,{{{G,G}}},{{{1,1}}})
try("ball r0",T.FillBall,T,V(2,2,2),0,G) try("ball r-1",T.FillBall,T,V(2,2,2),-1,G) try("ball r nan",T.FillBall,T,V(2,2,2),0/0,G) try("block neg",T.FillBlock,T,I,V(-8,8,8),G) try("block zero",T.FillBlock,T,I,V(0,8,8),G) try("cyl neg",T.FillCylinder,T,I,-8,8,G) try("wedge zero",T.FillWedge,T,I,V(8,8,0),G)
try("ball far",T.FillBall,T,V(1e6,0,0),8,G) try("block 3000",T.FillBlock,T,I,V(3000,4,3000),G) try("block 5000",T.FillBlock,T,I,V(5000,4,5000),G) try("ball 300",T.FillBall,T,V(0,0,0),300,G) 
local e=Region3.new(V(0,0,0),V(4,4,4)*170) try("fillregion 170",T.FillRegion,T,e,4,G)
local ch={"SolidMaterial","SolidOccupancy","LiquidOccupancy"} try("channel none",T.ReadVoxelChannels,T,cell,4,{"X"}) try("channel plastic",T.WriteVoxelChannels,T,cell,4,{SolidMaterial={{{M.Plastic}}},SolidOccupancy={{{1}}}}) try("channel water",T.WriteVoxelChannels,T,cell,4,{SolidMaterial={{{Wt}}},SolidOccupancy={{{1}}}}) try("channel 2",T.WriteVoxelChannels,T,cell,4,{SolidMaterial={{{G}}},SolidOccupancy={{{2}}}}) try("channel onlymat",T.WriteVoxelChannels,T,cell,4,{SolidMaterial={{{G}}}}) try("channel onlyocc",T.WriteVoxelChannels,T,cell,4,{SolidOccupancy={{{1}}}}) try("channel missing",T.WriteVoxelChannels,T,cell,4,{SolidMaterial={},SolidOccupancy={}})
T:Clear() return table.concat(out,"\n")
end)
-- Single voxels from every side.
probe("shell", function()
local NAME="TSO" local out={NAME} local V=Vector3.new local T=workspace.Terrain T:Clear() local G,A=Enum.Material.Grass,Enum.Material.Air
local n=0 local todo={} local W=RaycastParams.new()
local function put(c,q,w) T:WriteVoxelChannels(Region3.new(c*4,(c+V(1,1,1))*4),4,{SolidMaterial={{{if q>0 then G else A}}},SolidOccupancy={{{q}}},LiquidOccupancy={{{w}}}}) end
-- a solid voxel at the middle, water round it: down/up/side rays through the middle
local function try(name,list,mid,col) n+=1 local c=V((n%12)*9+2,4,(n//12)*9+2) put(c,mid or 1,0) for _,l in list do put(c+l[1],l[3] or 0,l[2]) end
 todo[#todo+1]=function() local o=(c+V(.5,.5,.5))*4 local t={} for _,d in {{V(0,16,0),V(0,-32,0)},{V(0,-16,0),V(0,32,0)},{V(16,-1.9,0),V(-32,0,0)},{V(-16,-1.9,0),V(32,0,0)},{V(0,-1.9,16),V(0,0,-32)},{V(0,-1.9,-16),V(0,0,32)}} do local r=workspace:Raycast(o+d[1]+V(.05,0,.05),d[2],W) t[#t+1]=if r then ("%.3f%s"):format((r.Position-o):Dot(-d[2].Unit),r.Material.Name:sub(1,1)) else "!" end out[#out+1]=name.." = "..table.concat(t," ") end end
for x=-1,1 do for y=-1,1 do for z=-1,1 do if x~=0 or y~=0 or z~=0 then try(("one %d,%d,%d"):format(x,y,z),{{V(x,y,z),1}}) end end end end
try("x.9 -x.3",{{V(1,0,0),.9},{V(-1,0,0),.3}}) try("x.3 -x.9",{{V(1,0,0),.3},{V(-1,0,0),.9}}) try("x.3 z.9",{{V(1,0,0),.3},{V(0,0,1),.9}}) try("x.9 z.3",{{V(1,0,0),.9},{V(0,0,1),.3}})
try("up.3 x.9",{{V(0,1,0),.3},{V(1,0,0),.9}}) try("up.9 x.3",{{V(0,1,0),.9},{V(1,0,0),.3}})
try("x.3 xz.9",{{V(1,0,0),.3},{V(1,0,1),.9}}) try("x.9 xz.3",{{V(1,0,0),.9},{V(1,0,1),.3}})
try("chain: W at 2",{{V(1,0,0),0,1},{V(2,0,0),1}}) try("chain -: W at -2",{{V(-1,0,0),0,1},{V(-2,0,0),1}}) try("chain z",{{V(0,0,1),0,1},{V(0,0,2),1}})
try("mixed nb",{{V(1,0,0),.8,.5}}) try("own .5",{{V(1,0,0),1}},.5)
task.wait(3) for _,f in todo do f() end T:Clear() return table.concat(out,"\n")
end)
-- Heights and materials of random ground of mixed materials.
probe("ground", function()
local out={"TPS"} local V=Vector3.new local T=workspace.Terrain T:Clear() local M=Enum.Material local kinds={M.Grass,M.Rock,M.Sand,M.Mud,M.Slate}
local R=Random.new(9) local maps={}
for k=1,4 do local o=V(k*256,0,3072) local n=20 local m,c={},{} local nk=k==1 and 2 or k==2 and 3 or 5
for x=1,n do m[x],c[x]={},{} for y=1,8 do m[x][y],c[x][y]={},{} end for z=1,n do local h=k==4 and 10+6*math.noise(x*.2,z*.2,3.3) or 10 local kk=kinds[R:NextInteger(1,nk)]
 for y=1,8 do local f=math.clamp((h-(y-1)*4)/4,0,1) m[x][y][z]=f>0 and kk or M.Air c[x][y][z]=f end end end
T:WriteVoxels(Region3.new(o+V(-40,-16,-40),o+V(40,16,40)),4,m,c) maps[k]=o end task.wait(1)
for k,o in maps do for i=-9,8 do local s={} for j=-9,8 do for _,d in {{1.5,2.5},{2.5,1.5},{2.5,2.5}} do local r=workspace:Raycast(o+V(i*4+d[1],30,j*4+d[2]),V(0,-60,0)) s[#s+1]=r and ("%.2f%s"):format(r.Position.Y-o.Y,r.Material.Name:sub(1,1)) or "-" end end out[#out+1]="map"..k.." "..i.." = "..table.concat(s," ") end end
T:Clear() return table.concat(out,"\n")
end)
-- Rays from every direction.
probe("ray", function()
local out={"TPV"} local V=Vector3.new local T=workspace.Terrain T:Clear()
local M=Enum.Material local k,amp,freq,mats=8,16,.12,{M.Grass,M.Rock,M.Sand}
local o=V((k%5)*320-640,0,2048+(k//5)*320) local n=40 local m,c={},{}
for x=1,n do m[x],c[x]={},{} for y=1,14 do m[x][y],c[x][y]={},{} for z=1,n do
 local h=16+amp*(math.noise(x*freq+k*5.9+40,z*freq,k*2.3+11)) local f=math.clamp((h-(y-1)*4)/4,0,1)
 m[x][y][z]=f>0 and mats[1+math.floor((math.noise(x*.3,z*.3,k+.5)+.5)*#mats*.999)] or M.Air c[x][y][z]=f end end end
T:WriteVoxels(Region3.new(o+V(-80,-16,-80),o+V(80,40,80)),4,m,c) task.wait(2)
for i=-32,31 do local s={} for j=-32,31 do local r=workspace:Raycast(o+V(i+.5,60,j+.5),V(0,-120,0)) s[#s+1]=r and ("%.2f%s"):format(r.Position.Y-o.Y,r.Material.Name:sub(1,1)) or "-" end out[#out+1]="V"..i.." = "..table.concat(s," ") end
T:Clear() return table.concat(out,"\n")
end)
