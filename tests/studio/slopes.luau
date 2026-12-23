-- Paths over wedges and tilted blocks.
for _, c in workspace:GetChildren() do if c:IsA("BasePart") and c.ClassName ~= "Terrain" then c:Destroy() end end
local function probe(prefix, run)
	for line in run():gmatch("[^\n]+") do
		local name, answer = line:match("^(.-) = (.*)$")
		if name then P(prefix .. " " .. name, answer) end
	end
end
-- Walls whose height changes partway.
probe("walls", function()
local out={"PCOP"} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local o,k k=-1
local function tile() k+=1 o=V((k%14)*128+32,900,-8928+(k//14)*128) end
local function block(size,p,mat) local b=Instance.new("Part") b.Anchored=true b.Size=size b.Position=o+p b.Material=mat or Enum.Material.Plastic b.Parent=workspace J[#J+1]=b return b end
local todo={}
-- a wall along an axis from -6 to 6, its heights given by stretches {to,height}, and a pad of 1 after it
local function wall(n,list) for _,d in {"z","x","-z","-x"} do tile() local at=o block(V(56,1,56),V(0,-.5,0))
 local function put(a,b,h,w) local mid,len=(a+b)/2,b-a if d:sub(1,1)=="-" then mid=-mid end local s=d:find"z" and V(w,h,len) or V(len,h,w) block(s,d:find"z" and V(w/2,h/2,mid) or V(mid,h/2,w/2)) end
 local from=-6 for _,q in list do put(from,q[1],q[2],4) from=q[1] end put(6,8,1,4)
 todo[#todo+1]=function() o=at local t={} for c=-7,7 do for _,e in {-.5} do local m=c+.5 if d:sub(1,1)=="-" then m=-m end local p=d:find"z" and V(e,2,m) or V(m,2,e) local w=PS:CreatePath({AgentRadius=1,AgentHeight=5,AgentCanJump=false}) w:ComputeAsync(o+p,o+p+V(-.1,0,-.1)) w=w:GetWaypoints()[1] t[#t+1]=if w then string.format("%.3g",w.Position.Y-900) else "!" end end out[#out+1]=n.." "..d.." = "..table.concat(t," ") end end end
wall("10",{{6,10}}) wall("2",{{6,2}}) wall("3",{{6,3}})
wall("3 2",{{0,3},{6,2}}) wall("10 2",{{0,10},{6,2}}) wall("10 3",{{0,10},{6,3}}) wall("4 3",{{0,4},{6,3}}) wall("2 3",{{0,2},{6,3}}) wall("2 10",{{0,2},{6,10}})
wall("5 4",{{0,5},{6,4}}) wall("7 6",{{0,7},{6,6}}) wall("10 6",{{0,10},{6,6}}) wall("6 7",{{0,6},{6,7}})
wall("4 3 2",{{-2,4},{2,3},{6,2}}) wall("3 2 at -3",{{-3,3},{6,2}}) wall("3 2 at 3",{{3,3},{6,2}}) wall("3 2 3",{{-2,3},{1,2},{6,3}})
task.wait(6)
for _,f in todo do f() end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
-- The height of the ground at every stud of a wedge or corner wedge.
probe("heights", function()
local NAME="PCOR" local out={NAME} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local o,k k=-1
local function tile() k+=1 o=V((k%14)*128+32,900,-8928+(k//14)*128) end
local function block(size,p,mat) local b=Instance.new("Part") b.Anchored=true b.Size=size b.Position=o+p b.Material=mat or Enum.Material.Plastic b.Parent=workspace J[#J+1]=b return b end
local C90={1,0,-1,0} local S90={0,1,0,-1}
local function yaw(b,n) local c,s=C90[n%4+1],S90[n%4+1] local p=b.Position b.CFrame=CFrame.new(p.X,p.Y,p.Z,c,0,s,0,1,0,-s,0,c) end
local todo={}
local function map(n,make) tile() local at=o block(V(60,1,40),V(0,-.5,0)) make()
 todo[#todo+1]=function() o=at for z=-10,9 do local t={} for x=-10,9 do local p=PS:CreatePath({AgentRadius=1,AgentHeight=5,AgentCanJump=false}) p:ComputeAsync(o+V(x+.5,20,z+.5),o+V(x+.5,20,z+.6)) local w=p:GetWaypoints()[1] t[#t+1]=if w then string.format("%.3g",w.Position.Y-900) else "!" end out[#out+1]=n.." whole "..z.." = "..table.concat(t," ") end end end
local function wedge(sx,h,sz,n,dy,deg) map(("w%d/%d/%d r%d y%g d%d"):format(sx,h,sz,n,dy,deg or 0),function() local b=block(V(sx,h,sz),V(sx%2/2,h/2+dy,sz%2/2)) b.Shape=Enum.PartType.Wedge if deg then b.Orientation=V(0,deg,0) else yaw(b,n) end end) end
local function corner(sx,h,sz,n,dy) map(("c%d/%d/%d r%d y%g"):format(sx,h,sz,n,dy),function() local b=Instance.new("CornerWedgePart") b.Anchored=true b.Size=V(sx,h,sz) b.Position=o+V(sx%2/2,h/2+dy,sz%2/2) b.Parent=workspace J[#J+1]=b yaw(b,n) end) end
wedge(13,8,6,2,0) wedge(9,4,16,1,0) wedge(12,6,11,3,0) corner(5,6,15,1,0) corner(14,5,13,2,0) corner(11,8,5,0,0) wedge(12,5,14,0,.25) wedge(9,8,5,0,0,-100)
task.wait(5) local t0=os.clock()
for _,f in todo do f() task.wait() if os.clock()-t0>300 then out[#out+1]="late" break end end
out[#out+1]="time "..(os.clock()-t0)
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
-- 320 routes over random maps with slopes that were kept out of the first work on them.
probe("maps", function()
local NAME,SEEDS="PCRD",{107,108} local function gen(NAME,SEEDS) local out={NAME} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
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
