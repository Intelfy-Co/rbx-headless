-- Paths over PathfindingLinks.
for _, c in workspace:GetChildren() do if c:IsA("BasePart") and c.ClassName ~= "Terrain" then c:Destroy() end end
local function probe(prefix, run)
	for line in run():gmatch("[^\n]+") do
		local name, answer = line:match("^(.-) = (.*)$")
		if name then P(prefix .. " " .. name, answer) end
	end
end
-- Where a link may end, and what it costs.
probe("links", function()
local NAME="LNKA" local out={NAME} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local o,k k=-1
local function tile() k+=1 o=V((k%14)*128+32,900,-8928+(k//14)*128) end
local function block(size,p,mat) local b=Instance.new("Part") b.Anchored=true b.Size=size b.Position=o+p b.Material=mat or Enum.Material.Plastic b.Parent=workspace J[#J+1]=b return b end
local function link(p,a,b,label,two) local x=Instance.new("Attachment") x.Parent=p x.WorldPosition=o+a local y=Instance.new("Attachment") y.Parent=p y.WorldPosition=o+b local l=Instance.new("PathfindingLink") l.Attachment0=x l.Attachment1=y l.Label=label or "Boat" if two==false then l.IsBidirectional=false end l.Parent=workspace J[#J+1]=l return l end
local todo={}
local function go(n,a,b,opt) local at=o opt=opt or {} if opt.AgentCanJump==nil then opt.AgentCanJump=false end todo[#todo+1]=function() local p=PS:CreatePath(opt) p:ComputeAsync(at+a,at+b) local s={} for _,w in p:GetWaypoints() do local q=w.Position-at s[#s+1]=string.format("%.2f,%.2f,%.2f%s%s",q.X,q.Y,q.Z,w.Action.Name=="Walk" and "" or "!"..w.Action.Name:sub(1,2),w.Label=="Plastic" and "" or w.Label:sub(1,2)) end out[#out+1]=n.." = "..p.Status.Name:sub(1,4).." "..table.concat(s," ") end end
-- the old test
tile() block(V(8,1,28),V(-20,-.5,10)) block(V(8,1,28),V(20,-.5,10)) local mud=block(V(34,1,6),V(0,-.5,0),Enum.Material.Mud) link(mud,V(-14,.5,0),V(14,.5,0))
go("mud huge",V(-20,3,0),V(20,3,0),{Costs={Mud=math.huge}}) go("mud huge back",V(20,3,0),V(-20,3,0),{Costs={Mud=math.huge}}) go("mud free",V(-20,3,0),V(20,3,0))
-- two pads 20 apart, link ends at x from inside to outside of the pads
for _,e in {8,9,9.5,10,10.4,10.6,11,12,13,14,16} do tile() local p=block(V(20,1,20),V(-20,-.5,0)) block(V(20,1,20),V(20,-.5,0)) link(p,V(-e,.5,.3),V(e,.5,.3)) go("end "..e,V(-20,3,0),V(20,3,0)) end
-- height of the ends over the ground
for _,h in {-3,-1,0,1,3,5,7,8,12} do tile() local p=block(V(20,1,20),V(-20,-.5,0)) block(V(20,1,20),V(20,-.5,0)) link(p,V(-12,h,2.3),V(12,h,2.3)) go("height "..h,V(-20,3,0),V(20,3,0)) end
-- cost against walking round: a U of ground, link across
for _,c in {.5,1,1.5,2,3,5} do tile() local p=block(V(40,1,10),V(0,-.5,20)) block(V(10,1,30),V(-15,-.5,0)) block(V(10,1,30),V(15,-.5,0)) link(p,V(-12,0,-10),V(12,0,-10)) go("cost "..c,V(-15,3,-10),V(15,3,-10),{Costs={Boat=c}}) go("cost spaced1000 "..c,V(-15,3,-10),V(15,3,-10),{Costs={Boat=c},WaypointSpacing=1000}) end
-- direction, labels, costs given to Walk
tile() do local p=block(V(20,1,20),V(-20,-.5,0)) block(V(20,1,20),V(20,-.5,0)) link(p,V(-12,0,5),V(12,0,-5),"Boat",false) go("one way",V(-20,3,0),V(20,3,0)) go("one way back",V(20,3,0),V(-20,3,0)) go("huge",V(-20,3,0),V(20,3,0),{Costs={Boat=math.huge}}) go("jump too",V(-20,3,0),V(20,3,0),{AgentCanJump=true}) go("wide",V(-20,3,0),V(20,3,0),{AgentRadius=4}) go("start on link",V(-12,3,5),V(12,3,-5)) end
tile() do local p=block(V(20,1,20),V(-20,-.5,0)) block(V(20,9,20),V(20,3.5,0)) link(p,V(-12,0,5),V(12,8,-5),"") go("up nolabel",V(-20,3,0),V(20,10,0)) go("down nolabel",V(20,10,0),V(-20,3,0)) end
task.wait(6) for _,f in todo do f() end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
-- How far its ends may be from the ground, and routes that begin or end there.
probe("ends", function()
local NAME="LNKB" local out={NAME} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local o,k k=-1
local function tile() k+=1 o=V((k%14)*128+32,900,-8928+(k//14)*128) end
local function block(size,p,mat) local b=Instance.new("Part") b.Anchored=true b.Size=size b.Position=o+p b.Material=mat or Enum.Material.Plastic b.Parent=workspace J[#J+1]=b return b end
local function link(p,a,b,label,two) local x=Instance.new("Attachment") x.Parent=p x.WorldPosition=o+a local y=Instance.new("Attachment") y.Parent=p y.WorldPosition=o+b local l=Instance.new("PathfindingLink") l.Attachment0=x l.Attachment1=y l.Label=label or "Boat" if two==false then l.IsBidirectional=false end l.Parent=workspace J[#J+1]=l return l end
local todo={}
local function show(p,at) local s={} for _,w in p:GetWaypoints() do local q=w.Position-at s[#s+1]=string.format("%.2f,%.2f,%.2f%s%s",q.X,q.Y,q.Z,w.Action.Name=="Walk" and "" or "!"..w.Action.Name:sub(1,2),w.Label=="Plastic" and "" or w.Label:sub(1,2)) end return p.Status.Name:sub(1,4).." "..table.concat(s," ") end
local function go(n,a,b,opt) local at=o opt=opt or {} if opt.AgentCanJump==nil then opt.AgentCanJump=false end opt.WaypointSpacing=opt.WaypointSpacing or 1000 todo[#todo+1]=function() local p=PS:CreatePath(opt) p:ComputeAsync(at+a,at+b) out[#out+1]=n.." = "..show(p,at) end end
local function pads(y) local p=block(V(20,1,20),V(-20,-.5,0)) block(V(20,1,20),V(20,-.5,0)) return p end
-- how far up and down each end may be, forth and back
do local res={} for _,h in {-2.6,-2.4,-2.1,-1.9,-1.6,-1.4,-1.1,1.1,1.4,1.6,1.9,2.1,2.4,2.6} do for e=0,1 do tile() local p=pads() link(p,V(-12,e==0 and h or 0,2.3),V(12,e==1 and h or 0,2.3)) local at=o todo[#todo+1]=function() local s={} for _,t in {{-20,20},{20,-20}} do local q=PS:CreatePath({AgentCanJump=false}) q:ComputeAsync(at+V(t[1],3,0),at+V(t[2],3,0)) s[#s+1]=q.Status.Name:sub(1,4) end out[#out+1]="up "..h.." end"..e.." = "..table.concat(s," ") end end end end
for _,d in {.05,.1,.2,.24,.26,.3,.4,.45,.49} do for e=0,1 do for _,ax in {"x","z"} do tile() local p=pads() local a,b=V(-12,0,2),V(12,0,2) if ax=="x" then if e==0 then a=V(-10+d,0,2) else b=V(10-d,0,2) end else if e==0 then a=V(-12,0,10+d) else b=V(12,0,10+d) end end link(p,a,b) go("off "..d.." end"..e.." "..ax,V(-20,3,0),V(20,3,0)) go("off "..d.." end"..e.." "..ax.." back",V(20,3,0),V(-20,3,0)) end end end
-- starting or ending on a link's end
tile() do local p=pads() link(p,V(-12,0,5),V(12,0,-5)) for _,q in {{"a at",V(-12,3,5),V(20,3,0)},{"b at",V(-20,3,0),V(12,3,-5)},{"both",V(-12,3,5),V(12,3,-5)},{"both back",V(12,3,-5),V(-12,3,5)},{"a near",V(-12,3,5.2),V(20,3,0)},{"b near",V(-20,3,0),V(12.2,3,-5)}} do go(q[1],q[2],q[3]) go(q[1].." spaced",q[2],q[3],{WaypointSpacing=4}) end end
-- chains, links within one floor, over water between blocks, bends beside the ends, materials
tile() do local p=block(V(60,1,60),V(0,-.5,0)) block(V(4,8,50),V(0,4,0)) link(p,V(-6,0,3),V(6,0,7)) go("through wall",V(-20,3,0),V(20,3,0)) go("through wall far",V(-20,3,20),V(20,3,-20)) go("through wall costly",V(-20,3,0),V(20,3,0),{Costs={Boat=10}}) go("through wall cheap",V(-20,3,20),V(20,3,20),{Costs={Boat=.1}}) go("zero",V(-20,3,28),V(20,3,28),{Costs={Boat=0}}) end
tile() do local p=block(V(60,1,60),V(0,-.5,0),Enum.Material.Grass) link(p,V(-20,0,0),V(20,0,0)) go("open tie",V(-20,3,0),V(20,3,0)) go("open cheap",V(-25,3,3),V(25,3,3),{Costs={Boat=.5}}) go("open grass",V(-25,3,3),V(25,3,3),{Costs={Grass=3}}) go("open spaced",V(-25,3,3),V(25,3,3),{Costs={Boat=.5},WaypointSpacing=6}) end
tile() do local p=pads() block(V(10,1,10),V(0,9.5,0)) link(p,V(-12,0,5),V(-3,10,2),"A") link(p,V(3,10,-2),V(12,0,-5),"B") go("chain",V(-20,3,0),V(20,3,0)) go("chain back",V(20,3,0),V(-20,3,0)) go("chain spaced",V(-20,3,0),V(20,3,0),{WaypointSpacing=3}) end
tile() do local p=pads() block(V(8,6,2),V(-16,3,0)) block(V(8,6,2),V(16,3,0)) link(p,V(-12,0,3),V(12,0,3)) go("bends",V(-18,3,-6),V(18,3,-6)) go("bends r3",V(-18,3,-6),V(18,3,-6),{AgentRadius=3}) end
tile() do local p=pads() link(p,V(-12,0,3),V(12,0,3),"X") link(p,V(-12,0,3),V(12,0,3),"Y") link(p,V(-12,0,-3),V(12,0,-3),"Z") go("equal",V(-20,3,0),V(20,3,0)) go("equal back",V(20,3,0),V(-20,3,0)) go("equal y cheap",V(-20,3,0),V(20,3,0),{Costs={Y=.9}}) end
-- links that are not in the world, or hang on a model or a loose part
tile() do local p=pads() local l=link(p,V(-12,0,3),V(12,0,3)) l.Parent=nil go("no parent",V(-20,3,0),V(20,3,0)) end
tile() do local p=pads() local l=link(p,V(-12,0,3),V(12,0,3)) l.Parent=game.ReplicatedStorage go("in storage",V(-20,3,0),V(20,3,0)) end
tile() do local p=pads() local l=link(p,V(-12,0,3),V(12,0,3)) l.Parent=p go("in part",V(-20,3,0),V(20,3,0)) end
tile() do local p=pads() local l=link(p,V(-12,0,3),V(12,0,3)) l.Attachment1=nil go("half",V(-20,3,0),V(20,3,0)) end
task.wait(6) for _,f in todo do f() end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
-- More of the same, and 320 routes over random maps with links that were kept out of the work.
probe("maps", function()
local NAME="LNKC" local out={NAME} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local o,k k=-1
local function tile() k+=1 o=V((k%14)*128+32,900,-8928+(k//14)*128) end
local function block(size,p,mat) local b=Instance.new("Part") b.Anchored=true b.Size=size b.Position=o+p b.Material=mat or Enum.Material.Plastic b.Parent=workspace J[#J+1]=b return b end
local function link(p,a,b,label,two) local x=Instance.new("Attachment") x.Parent=p x.WorldPosition=o+a local y=Instance.new("Attachment") y.Parent=p y.WorldPosition=o+b local l=Instance.new("PathfindingLink") l.Attachment0=x l.Attachment1=y l.Label=label or "Boat" if two==false then l.IsBidirectional=false end l.Parent=workspace J[#J+1]=l return l end
local todo={}
local function show(p,at) local s={} for _,w in p:GetWaypoints() do local q=w.Position-at s[#s+1]=string.format("%.2f,%.2f,%.2f%s%s",q.X,q.Y,q.Z,w.Action.Name=="Walk" and "" or "!"..w.Action.Name:sub(1,2),w.Label=="Plastic" and "" or w.Label:sub(1,2)) end return p.Status.Name:sub(1,4).." "..table.concat(s," ") end
local function ways(n,a,b) local at=o todo[#todo+1]=function() local s={} for _,t in {{a,b},{b,a}} do local q=PS:CreatePath({AgentCanJump=false,WaypointSpacing=1000}) q:ComputeAsync(at+t[1],at+t[2]) s[#s+1]=show(q,at) end out[#out+1]=n.." = "..table.concat(s," ; ") end end
local function pads(d) local p=block(V(20,1,20),V(-20,-.5,0)) block(V(20,1,20),V(d or 20,-.5,0)) return p end
for _,h in {-.98,-1.02,.98,1.02} do tile() link(pads(),V(-12,h,2),V(12,0,2)) ways("e0 "..h,V(-20,3,0),V(20,3,0)) end
for _,h in {2.9,3.1,3.9,4.1,5,6,6.9,7.1,8,10,15,-2.9,-3.1,-4.1,-5,-6.1,-7.1,-8,-12} do tile() link(pads(),V(-12,0,2),V(12,h,2)) ways("e1 "..h,V(-20,3,0),V(20,3,0)) tile() link(pads(40),V(-12,0,2),V(35,h,2)) ways("e1 far tile "..h,V(-20,3,0),V(40,3,0)) end
for _,h in {-1.5,-.9,.9,1.5} do tile() link(pads(40),V(-12,h,2),V(35,0,2)) ways("e0 far tile "..h,V(-20,3,0),V(40,3,0)) end
for _,h in {.5,2,4,6,8} do tile() local p=pads() block(V(20,1,20),V(20,7.5,0)) link(p,V(-12,0,2),V(12,h,2)) ways("two floors "..h,V(-20,3,0),V(20,3,0)) ways("two floors up "..h,V(-20,3,0),V(20,10,0)) end
-- random maps
local todo2={} for _,seed in {201,202} do local R=Random.new(seed)
 for m=1,40 do tile() local base=block(V(80,1,80),V(0,-.5,0)) local tops={}
  for i=1,R:NextInteger(3,8) do local w,d,h=R:NextInteger(3,20),R:NextInteger(3,20),R:NextInteger(1,9) local x,z=R:NextInteger(-28,28),R:NextInteger(-28,28) block(V(w,h,d),V(x,h/2,z)) tops[#tops+1]=V(x+(w%2)/2,h,z+(d%2)/2) end
  for i=1,R:NextInteger(1,4) do local function e() if R:NextNumber()<.5 then return tops[R:NextInteger(1,#tops)] end return V(R:NextNumber(-36,36),0,R:NextNumber(-36,36)) end link(base,e(),e(),"L"..i,R:NextNumber()<.7) end
  for q=1,4 do local a,b=V(R:NextNumber(-38,38),R:NextInteger(1,9),R:NextNumber(-38,38)),V(R:NextNumber(-38,38),R:NextInteger(1,9),R:NextNumber(-38,38)) if q>2 then b=tops[R:NextInteger(1,#tops)]+V(0,1,0) end
   local opt={AgentRadius=({.5,1,1.5,2.5})[R:NextInteger(1,4)],AgentCanJump=q%2==0,WaypointSpacing=if q==4 then 6 else 1000,Costs={L1=R:NextNumber(.3,1),L2=R:NextNumber(.5,2)}} local at=o
   todo2[#todo2+1]=function() local p=PS:CreatePath(opt) p:ComputeAsync(at+a,at+b) out[#out+1]=seed.."."..m.."."..q.." k"..(q-1).." = "..#p:GetWaypoints().." "..show(p,at):sub(6) end end end end
task.wait(7) for _,f in todo do f() end for _,f in todo2 do f() end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
