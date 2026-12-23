-- Ground made of parts: ties, materials at one height, and routes over random slopes.
for _, c in workspace:GetChildren() do if c:IsA("BasePart") and c.ClassName ~= "Terrain" then c:Destroy() end end
local function probe(prefix, run)
	for line in run():gmatch("[^\n]+") do
		local name, answer = line:match("^(.-) = (.*)$")
		if name then P(prefix .. " " .. name, answer) end
	end
end
-- Whether a turned wedge fills a stud whose middle its slope goes right through.
probe("ties", function()
local out={"TPT1"} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={} local n=0 local R=Random.new(5)
local function block(cf,size,shape) local b=Instance.new("Part") b.Anchored=true b.Size=size b.CFrame=cf if shape then b.Shape=Enum.PartType.Wedge b.Material=Enum.Material.Grass else b.Material=Enum.Material.Plastic end b.Parent=workspace J[#J+1]=b return b end
local at={}
for _,b in {{32,900,-8928},{352,900,-8544},{2080,40,96},{-96,300,3232},{160,20,-160},{-5088,500,-2016}} do for t=0,2 do local o=V(b[1]+t*64,b[2],b[3])
 block(CFrame.new(o+V(0,-6,0)),V(64,12,64))
 for i=-2,2 do for j=-2,2 do local p=o+V(i*12+.5,-1,j*12+.5) local a=if i==0 and j==0 then 0 else R:NextInteger(1,35)*10 local h,d=R:NextInteger(5,8),R:NextInteger(3,5)
  local w=block(CFrame.new(p)*CFrame.fromOrientation(0,math.rad(a),0),V(4,h,d),true) at[#at+1]={p,a,h,d,w} end end end end
task.wait(6) local left=0 local r={}
for k,t in at do left+=1 task.spawn(function() local s=t[1]+V(0,10,0) local p=PS:CreatePath({AgentRadius=1,AgentHeight=5,AgentCanJump=false}) p:ComputeAsync(s,s+V(0,0,.1)) local w=p:GetWaypoints()[1]
 r[k]=if not w then "!" elseif math.abs(w.Position.X-s.X)+math.abs(w.Position.Z-s.Z)>.02 then "x" elseif w.Label=="Grass" then "G" else "." left-=1 end) end
while left>0 do task.wait() end
for k,t in at do out[#out+1]=("%d,%d,%d a%d h%d d%d = %s"):format((t[1].X)*2,t[1].Y,t[1].Z*2,t[2],t[3],t[4],r[k]) end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
-- How many other materials each one is the ground over, where two end at one height.
probe("order", function()
local out={"TPK2"} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local mats={} for _,m in Enum.Material:GetEnumItems() do local p=Instance.new("Part") if pcall(function() p.Material=m end) and p.Material==m then mats[#mats+1]=m end end
local todo={} local o0=V(32,900,-8928)
for i=1,#mats do for j=i+1,#mats do local n=#todo local t=n//64 local o=o0+V((t%14)*64+((n%8)-3.5)*7,0,(t//14)*64+((n//8)%8-3.5)*7) o=V(math.floor(o.X),900,math.floor(o.Z))
 for q,m in {mats[i],mats[j]} do local b=Instance.new("Part") b.Anchored=true b.Size=V(4,q==(n%2)+1 and 1 or 2,4) b.Position=o+V(0,-b.Size.Y/2,0) b.Material=m b.Parent=workspace J[#J+1]=b end todo[n+1]={mats[i],mats[j],o} end end
task.wait(8) local left=0 local r={}
for i,t in todo do left+=1 task.spawn(function() local at=t[3]+V(.5,2,.5) local p=PS:CreatePath({AgentRadius=1,AgentHeight=5,AgentCanJump=false}) p:ComputeAsync(at,at+V(0,0,.1)) local w=p:GetWaypoints()[1] r[i]=if w then w.Label else "!" left-=1 end) end
while left>0 do task.wait() end
local C,odd={},{} for i,t in todo do local a,b=t[1].Name,t[2].Name if r[i]==a or r[i]==b then C[r[i]]=(C[r[i]] or 0)+1 else odd[#odd+1]=a.."/"..b.."="..r[i] end end
for _,m in mats do out[#out+1]=m.Name.." = "..(C[m.Name] or 0) end out[#out+1]="odd = "..#odd.." "..table.concat(odd,", ",1,math.min(#odd,40))
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
-- The ground where two parts overlap.
probe("tops", function()
local out={"TPK3"} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={} local k=-1
local function tile() k+=1 return V((k%14)*64+32,900,-8928+(k//14)*64) end
local M=Enum.Material local mats={M.Limestone,M.Plastic,M.Grass,M.Wood,M.Slate,M.Ice,M.Concrete}
local R=Random.new(11) local todo={}
for i=1,180 do local o=tile() local P={} local dy={0,R:NextInteger(-2,2)}
 for q=1,2 do local s=V(R:NextInteger(3,10)*2,R:NextInteger(1,6),R:NextInteger(3,10)*2) local b=Instance.new("Part") b.Anchored=true b.Size=s b.Position=o+V(0,dy[q]-s.Y/2,0) b.Material=mats[R:NextInteger(1,7)] P[q]=b end
 local first=R:NextInteger(1,2) P[first].Parent=workspace P[3-first].Parent=workspace J[#J+1]=P[1] J[#J+1]=P[2]
 todo[i]={P[1],P[2],first,o,dy[2]} end
task.wait(6) local left=0 local r={}
for i,t in todo do left+=1 task.spawn(function() local at=t[4]+V(.5,8,.5) local p=PS:CreatePath({AgentRadius=1,AgentHeight=5,AgentCanJump=false}) p:ComputeAsync(at,at+V(0,0,.1)) local w=p:GetWaypoints()[1] r[i]=if w then w.Label..("%.3g"):format(w.Position.Y-900) else "!" left-=1 end) end
while left>0 do task.wait() end
for i,t in todo do local a,b=t[1],t[2] out[#out+1]=("%d %d %s %d %s first%d d%d = %s"):format(i,a.Size.Y,a.Material.Name,b.Size.Y,b.Material.Name,t[3],t[5],r[i]) end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
-- Paths that begin or end at the edge of a block.
probe("starts", function()
local out={"TPD1"} local V=Vector3.new local PS=game:GetService("PathfindingService")
local o=V(32,900,-8928) local J={}
local function b(s,p) local q=Instance.new("Part") q.Anchored=true q.Size=s q.Position=o+p q.Parent=workspace J[#J+1]=q return q end
b(V(60,1,60),V(0,-.5,0)) b(V(10,3,10),V(0,1.5,0)) task.wait(4)
for _,r in {.5,1.5} do for _,h in {1,-1} do for _,s in {5.5,6,6.5,7,7.5,8.5} do for _,e in {4.5,4,3.5,3,2.5,1.5,0} do for _,dz in {0,2} do
 local p=PS:CreatePath({AgentRadius=r,AgentHeight=5,AgentCanJump=true}) local A,B=V(-s,.1,.5),V(-e,3.1,.5+dz) if h<0 then A,B=B,A end p:ComputeAsync(o+A,o+B) local t={} for _,w in p:GetWaypoints() do t[#t+1]=("%.2f,%.1f,%.2f%s"):format(w.Position.X-32,w.Position.Y-900,w.Position.Z+8928,w.Action.Name:sub(1,1)) end
 out[#out+1]=r.." "..h.." "..s.." "..e.." "..dz.." = "..table.concat(t," ") end end end end end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
-- Routes over maps that were not used to find the rules.
probe("maps", function()
local NAME,SEEDS="TPR9",{109,110} local function gen(NAME,SEEDS) local out={NAME} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local M={Enum.Material.Plastic,Enum.Material.Grass,Enum.Material.Wood,Enum.Material.Slate}
local C90={1,0,-1,0} local S90={0,1,0,-1}
local function f2(v) return string.format("%.2f",v) end
for _,seed in SEEDS do local R=Random.new(seed) local todo={}
 for m=1,40 do local o=V(((m-1)%14)*128+32,900,-8928+((m-1)//14)*128)
  local function block(size,p,mat) local b=Instance.new("Part") b.Anchored=true b.Size=size b.Position=o+p b.Material=mat or Enum.Material.Plastic b.Parent=workspace J[#J+1]=b return b end
  local function yaw(b,n) local c,s=C90[n%4+1],S90[n%4+1] local p=b.Position b.CFrame=CFrame.new(p.X,p.Y,p.Z,c,0,s,0,1,0,-s,0,c) end
  local kind=m%4
  block(V(80,1,80),V(0,-.5,0))
  for gx=-1,1 do for gz=-1,1 do local w=R:NextNumber() local sx,sz=R:NextInteger(4,18),R:NextInteger(4,18) local px,pz=gx*21+R:NextInteger(-1,1)+(sx%2)/2,gz*21+R:NextInteger(-1,1)+(sz%2)/2
    if w<.45 then local h=R:NextInteger(2,9) local b=block(V(sx,h,sz),V(px,h/2+(if kind==1 then R:NextInteger(0,2)*.25 else 0),pz),M[R:NextInteger(1,4)]) b.Shape=Enum.PartType.Wedge yaw(b,R:NextInteger(0,3)) if kind==2 then b.Orientation=V(0,R:NextInteger(1,35)*10,0) end
    elseif w<.6 then local h=R:NextInteger(2,8) local b=Instance.new("CornerWedgePart") b.Anchored=true b.Size=V(sx,h,sz) b.Position=o+V(px,h/2,pz) b.Parent=workspace J[#J+1]=b yaw(b,R:NextInteger(0,3))
    elseif w<.8 then local b=block(V(sx,R:NextInteger(1,6),sz),V(px,R:NextInteger(0,2),pz),M[R:NextInteger(1,4)]) if kind==3 then b.Orientation=V(R:NextInteger(-3,3)*10,R:NextInteger(0,8)*10,R:NextInteger(-3,3)*10) end end end end
  for q=1,4 do local a,b=V(R:NextNumber(-35,35),3,R:NextNumber(-35,35)),V(R:NextNumber(-35,35),3,R:NextNumber(-35,35))
   local opt={AgentRadius=({.5,1,1.5,2.5})[R:NextInteger(1,4)],AgentHeight=5,AgentCanJump=q%2==0,WaypointSpacing=if q>2 then 6 else 1000}
   todo[#todo+1]={seed.."."..m.."."..q.." k"..kind,o,a,b,opt} end end
 task.wait(6)
 for _,t in todo do local p=PS:CreatePath(t[5]) p:ComputeAsync(t[2]+t[3],t[2]+t[4]) local w=p:GetWaypoints() local s={} for _,x in w do local q=x.Position-t[2] s[#s+1]=f2(q.X)..","..f2(q.Y)..","..f2(q.Z)..(if x.Action.Name=="Walk" then "" else "!")..(if x.Label=="Plastic" then "" else x.Label:sub(1,2)) end
  out[#out+1]=t[1].." = "..#w.." "..table.concat(s," ") end
 for _,p in J do p:Destroy() end table.clear(J) task.wait(2) end
return table.concat(out,"\n") end
return gen(NAME,SEEDS)
end)
