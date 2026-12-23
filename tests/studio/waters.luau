-- What water does to parts, still and moving.
for _, c in workspace:GetChildren() do if c:IsA("BasePart") and c.ClassName ~= "Terrain" then c:Destroy() end end
local function probe(prefix, run)
	for line in run():gmatch("[^\n]+") do
		local name, answer = line:match("^(.-) = (.*)$")
		if name then P(prefix .. " " .. name, answer) end
	end
end
-- Speeds and turns a frame after a part is let go at some depth.
probe("still", function()
local out={"SWH"} local V=Vector3.new local T=workspace.Terrain T:Clear() local RS=game:GetService("RunService")
T:FillBlock(CFrame.new(150,-60,0),V(500,120,640),Enum.Material.Water) task.wait(1)
local list={} local n=0
local function add(name,size,shape,y,a,b)
 local p=Instance.new("Part") p.Size=size p.Shape=Enum.PartType[shape] p.CustomPhysicalProperties=PhysicalProperties.new(1,.3,0) p.Anchored=true
 local at=CFrame.new(-80+(n%28)*17,y,-300+(n//28)*17)*CFrame.Angles(math.rad(a),0,math.rad(b)) n+=1 p.CFrame=at p.Parent=workspace
 list[#list+1]={name=name,p=p,at=at}
end
local C=V(4,4,4)
for _,d in {0,10,30,45} do for y=-2.8,2.8,.4 do add("z"..d.." "..("%.1f"):format(y),C,"Block",y,0,d) end end
for y=-3.2,3.2,.4 do add("x45z35 "..("%.1f"):format(y),C,"Block",y,45,35.264) add("x20z30 "..("%.1f"):format(y),C,"Block",y,20,30) end
for y=-4,4,.5 do add("long30 "..("%.1f"):format(y),V(8,2,4),"Block",y,0,30) add("long90 "..("%.1f"):format(y),V(8,2,4),"Block",y,0,90) end
for y=-1.8,1.8,.4 do add("ball "..("%.1f"):format(y),C,"Ball",y,0,0) add("cyl "..("%.1f"):format(y),C,"Cylinder",y,0,0) add("cyl90 "..("%.1f"):format(y),C,"Cylinder",y,0,90) add("cyl30 "..("%.1f"):format(y),C,"Cylinder",y,0,30) add("wed "..("%.1f"):format(y),C,"Wedge",y,0,0) add("wed180 "..("%.1f"):format(y),C,"Wedge",y,0,180) add("cor "..("%.1f"):format(y),C,"CornerWedge",y,0,0) end
task.wait(.3)
for _,e in list do e.p.Anchored=false e.p:SetNetworkOwner(nil) end
for i=1,5 do RS.Heartbeat:Wait() end
for _,e in list do e.p.CFrame=e.at e.p.AssemblyLinearVelocity=V() e.p.AssemblyAngularVelocity=V() end
RS.Heartbeat:Wait() for _,e in list do local v,w=e.p.AssemblyLinearVelocity,e.p.AssemblyAngularVelocity e.t=("%.5f/%.6f/%.5f/%.5f/%.5f"):format(v.Y,e.p.Position.Y-e.at.Y,w.X,w.Y,w.Z) end
for _,e in list do out[#out+1]=e.name.." = "..e.t e.p:Destroy() end
T:Clear() return table.concat(out,"\n")
end)
-- The same for moving parts of every shape.
probe("moving", function()
local out={"SWI"} local V=Vector3.new local T=workspace.Terrain T:Clear() local RS=game:GetService("RunService")
T:FillBlock(CFrame.new(150,-60,0),V(500,120,640),Enum.Material.Water) task.wait(1)
local list={} local n=0
local function add(name,size,shape,y,a,b,v,cls)
 local p=Instance.new(cls or "Part") p.Size=size if not cls then p.Shape=Enum.PartType[shape] end p.CustomPhysicalProperties=PhysicalProperties.new(1,.3,0) p.Anchored=true
 local at=CFrame.new(-80+(n%28)*17,y,-300+(n//28)*17)*CFrame.Angles(math.rad(a),0,math.rad(b)) n+=1 p.CFrame=at p.Parent=workspace
 list[#list+1]={name=name,p=p,at=at,v=v or V()}
end
local D={x=V(12,0,0),nx=V(-12,0,0),y=V(0,12,0),ny=V(0,-12,0),z=V(0,0,12),nz=V(0,0,-12)}
for _,k in {"x","nx","y","ny","z","nz"} do for _,s in {"Block","Wedge","CornerWedge","Cylinder","Ball"} do add("deep"..s.." "..k,V(4,4,4),s,-40,0,0,D[k]) end
 add("deepTruss "..k,V(4,4,4),"",-40,0,0,D[k],"TrussPart") add("deepWed2 "..k,V(2,4,8),"Wedge",-40,0,0,D[k]) add("deepCyl2 "..k,V(8,4,4),"Cylinder",-40,0,0,D[k]) add("deepCor2 "..k,V(2,4,8),"CornerWedge",-40,0,0,D[k]) add("deepBall2 "..k,V(2,2,2),"Ball",-40,0,0,D[k]) end
for y=-2.8,2.8,.2 do add("cyl30 "..("%.1f"):format(y),V(4,4,4),"Cylinder",y,0,30) end
for y=-4.6,4.6,.4 do add("cylL30 "..("%.1f"):format(y),V(8,4,4),"Cylinder",y,0,30) add("cylL60 "..("%.1f"):format(y),V(8,4,4),"Cylinder",y,0,60) end
for y=-3,3,.4 do add("cylS45 "..("%.1f"):format(y),V(.4,4,4),"Cylinder",y,0,45) add("wedz30 "..("%.1f"):format(y),V(4,4,4),"Wedge",y,20,30) add("corz30 "..("%.1f"):format(y),V(4,4,4),"CornerWedge",y,20,30) end
for _,y in {-1.4,-.6,0,.6} do for _,k in {"x","y","ny","z","nz"} do add("mCyl"..k.." "..y,V(4,4,4),"Cylinder",y,0,0,D[k]) add("mBall"..k.." "..y,V(4,4,4),"Ball",y,0,0,D[k]) add("mWed"..k.." "..y,V(4,4,4),"Wedge",y,0,0,D[k]) end end
task.wait(.3)
for _,e in list do e.p.Anchored=false e.p:SetNetworkOwner(nil) end
for i=1,5 do RS.Heartbeat:Wait() end
for _,e in list do e.p.CFrame=e.at e.p.AssemblyLinearVelocity=e.v e.p.AssemblyAngularVelocity=V() end
RS.Heartbeat:Wait() for _,e in list do local v,w=e.p.AssemblyLinearVelocity,e.p.AssemblyAngularVelocity e.t=("%.5f/%.5f/%.5f/%.6f/%.5f/%.5f/%.5f"):format(v.X,v.Y,v.Z,e.p.Position.Y-e.at.Y,w.X,w.Y,w.Z) end
for _,e in list do out[#out+1]=e.name.." = "..e.t e.p:Destroy() end
T:Clear() return table.concat(out,"\n")
end)
