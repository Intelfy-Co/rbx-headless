-- Paths that climb trusses.
for _, c in workspace:GetChildren() do if c:IsA("BasePart") and c.ClassName ~= "Terrain" then c:Destroy() end end
local function probe(prefix, run)
	for line in run():gmatch("[^\n]+") do
		local name, answer = line:match("^(.-) = (.*)$")
		if name then P(prefix .. " " .. name, answer) end
	end
end
-- Where a truss may be climbed.
probe("climb", function()
local NAME="CLMA" local out={NAME} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local o,k k=-1
local function tile() k+=1 o=V((k%14)*128+32,900,-8928+(k//14)*128) end
local function block(size,p,class) local b=Instance.new(class or "Part") b.Anchored=true b.Size=size b.Position=o+p b.Parent=workspace J[#J+1]=b return b end
local todo={}
local function show(p,at) local s={} for _,w in p:GetWaypoints() do local q=w.Position-at s[#s+1]=string.format("%.2f,%.2f,%.2f%s%s",q.X,q.Y,q.Z,w.Action.Name=="Walk" and "" or "!"..w.Action.Name:sub(1,2),w.Label=="Plastic" and "" or w.Label:sub(1,5)) end return p.Status.Name:sub(1,4).." "..table.concat(s," ") end
local function go(n,a,b,opt) local at=o opt=opt or {} if opt.AgentCanClimb==nil then opt.AgentCanClimb=true end if opt.AgentCanJump==nil then opt.AgentCanJump=false end opt.WaypointSpacing=1000 todo[#todo+1]=function() local s={} for _,t in {{a,b},{b,a}} do local p=PS:CreatePath(opt) p:ComputeAsync(at+t[1],at+t[2]) s[#s+1]=show(p,at) end out[#out+1]=n.." = "..table.concat(s," ; ") end end
-- a truss against a tower; tower top h, truss from y0 to y1, face gap g, sideways s
local function tower(n,h,y0,y1,g,side,opt,class,size) tile() block(V(60,1,60),V(0,-.5,0)) block(V(16,h,16),V(18,h/2,0)) block(size or V(2,y1-y0,2),V(9-g,(y0+y1)/2,side),class or "TrussPart") go(n,V(-10,3,0),V(18,h+2,0),opt) end
for _,s in {0,.3,.5,1,3,6,7,8,10} do tower("side "..s,20,0,20,0,s) end
for _,g in {0,.5,1,2,3} do tower("gap "..g,20,0,20,g,0) end
for _,t in {8,12,16,18,20,22,24,28} do tower("top "..t,20,0,t,0,1) end
for _,b in {2,4,6} do tower("bottom "..b,20,b,b+18,0,1) end
for _,h in {2,3,4,6,8} do tower("low "..h,h,0,math.max(h,2),0,1) end
tower("not allowed",20,0,20,0,1,{AgentCanClimb=false}) tower("cost 3",20,0,20,0,1,{Costs={Climb=3}}) tower("cost huge",20,0,20,0,1,{Costs={Climb=math.huge}}) tower("part",20,0,20,0,1,nil,"Part") tower("wide truss",20,0,20,0,1,nil,nil,V(4,20,6)) tower("jump too",20,0,20,0,1,{AgentCanJump=true}) tower("r3",20,0,20,0,1,{AgentRadius=3})
tile() block(V(60,1,60),V(0,-.5,0)) block(V(4,20,4),V(0,10,0),"TrussPart") go("alone",V(-10,3,0),V(0,22,0))
tile() block(V(60,1,60),V(0,-.5,0)) block(V(2,20,2),V(0,10,0),"TrussPart") go("alone thin",V(-10,3,0),V(0,22,0))
tile() block(V(60,1,60),V(0,-.5,0)) block(V(16,1,16),V(18,19.5,0)) block(V(2,20,2),V(9,10,1),"TrussPart") go("deck",V(-10,3,0),V(18,22,0)) go("deck from under",V(18,3,0),V(18,22,0))
tile() block(V(60,1,60),V(0,-.5,0)) block(V(16,20,16),V(18,10,0)) block(V(2,20,2),V(9,10,1),"TrussPart") block(V(2,8,8),V(4,4,1)) go("wall before",V(-10,3,0),V(18,22,0))
task.wait(6) for _,f in todo do f() end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
-- From each side, and past walls.
probe("facing", function()
local NAME="CLMB" local out={NAME} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local o,k k=-1
local function tile() k+=1 o=V((k%14)*128+32,900,-8928+(k//14)*128) end
local function block(size,p,class) local b=Instance.new(class or "Part") b.Anchored=true b.Size=size b.Position=o+p b.Parent=workspace J[#J+1]=b return b end
local todo={}
local function show(p,at,turn) local s={} for _,w in p:GetWaypoints() do local q=turn(w.Position-at) s[#s+1]=string.format("%.2f,%.2f,%.2f%s%s",q.X,q.Y,q.Z,w.Action.Name=="Walk" and "" or "!"..w.Action.Name:sub(1,2),w.Label=="Plastic" and "" or w.Label:sub(1,5)) end return p.Status.Name:sub(1,4).." "..table.concat(s," ") end
local id=function(v) return v end
local function go(n,a,b,opt,turn) turn=turn or id local at=o opt=opt or {} opt.AgentCanClimb=true if opt.AgentCanJump==nil then opt.AgentCanJump=false end opt.WaypointSpacing=1000 todo[#todo+1]=function() local p=PS:CreatePath(opt) p:ComputeAsync(at+a,at+b) out[#out+1]=n.." = "..show(p,at,turn) end end
-- four directions: u the way to the tower
local D={["+x"]=V(1,0,0),["-x"]=V(-1,0,0),["+z"]=V(0,0,1),["-z"]=V(0,0,-1)}
for _,d in {"+x","-x","+z","-z"} do local u=D[d] local v=V(-u.Z,0,u.X) local a=V(math.abs(u.X),0,math.abs(u.Z)) local c=V(1,0,1)-a
 for _,s in {1,0,3,-4} do tile() block(V(60,1,60),V(0,-.5,0)) block(V(16,20,16),u*18+V(0,10,0)) block(V(2,20,2),u*9+c*s+V(0,10,0),"TrussPart") go(d.." side "..s,u*-10+V(0,3,0),u*18+V(0,22,0)) end
 -- a truss in the middle of a side reached only sideways: walls in front
 for _,w in {0,1,2,3,4} do tile() block(V(60,1,60),V(0,-.5,0)) block(V(16,20,16),u*18+V(0,10,0)) block(V(2,20,2),u*9+c+V(0,10,0),"TrussPart") block(a*2+c*8+V(0,8,0),u*(7-w)+c+V(0,4,0)) go(d.." wall "..w.." off",u*-10+V(0,3,0),u*18+V(0,22,0)) end
 -- a deck with the truss through its edge
 tile() block(V(60,1,60),V(0,-.5,0)) block(a*16+c*16+V(0,1,0),u*18+V(0,19.5,0)) block(V(2,20,2),u*9+c+V(0,10,0),"TrussPart") go(d.." deck",u*-10+V(0,3,0),u*18+V(0,22,0)) go(d.." deck under",u*18+V(0,3,0),u*18+V(0,22,0))
end
local function tower(n,h,y0,y1,opt) tile() block(V(60,1,60),V(0,-.5,0)) block(V(16,h,16),V(18,h/2,0)) block(V(2,y1-y0,2),V(9,(y0+y1)/2,1),"TrussPart") go(n,V(-10,3,0),V(18,h+2,0),opt) end
for _,h in {6.5,7,7.5,8,9,10,11,12} do tower("low "..h,h,0,h) end
for _,b in {1,2,2.4,2.6,3,3.5} do tower("bottom "..b,20,b,20) end
for _,h in {8,12} do for _,b in {1,2} do tower("low "..h.." bottom "..b,h,b,h) end end
for _,h in {2,4,6,8,10,14} do tower("height "..h,20,0,20,{AgentHeight=h}) end
-- two trusses, one on the other; a truss split in parts of 2
tile() block(V(60,1,60),V(0,-.5,0)) block(V(16,20,16),V(18,10,0)) block(V(2,10,2),V(9,5,1),"TrussPart") block(V(2,10,2),V(9,15,1),"TrussPart") go("stacked",V(-10,3,0),V(18,22,0))
tile() block(V(60,1,60),V(0,-.5,0)) block(V(16,20,16),V(18,10,0)) block(V(2,8,2),V(9,4,1),"TrussPart") block(V(2,10,2),V(9,15,1),"TrussPart") go("stacked gap 2",V(-10,3,0),V(18,22,0))
tile() block(V(60,1,60),V(0,-.5,0)) block(V(16,20,16),V(18,10,0)) block(V(2,20,2),V(9,10,1),"TrussPart") block(V(1,1,8),V(7.5,12.5,0)) go("lintel before",V(-10,3,0),V(18,22,0))
tile() block(V(60,1,60),V(0,-.5,0)) block(V(16,20,16),V(18,10,0)) block(V(2,20,2),V(9,10,1),"TrussPart") block(V(1,1,8),V(6.5,12.5,0)) go("lintel 2 before",V(-10,3,0),V(18,22,0))
tile() block(V(60,1,60),V(0,-.5,0)) block(V(16,20,16),V(18,10,0)) block(V(2,20,2),V(9,10,1),"TrussPart") block(V(16,1,16),V(10,25.5,0)) go("roof 5 over",V(-10,3,0),V(18,22,0))
tile() block(V(60,1,60),V(0,-.5,0)) block(V(16,20,16),V(18,10,0)) local t=block(V(2,20,2),V(9,10,1),"TrussPart") t.CanCollide=false go("no collide",V(-10,3,0),V(18,22,0))
tile() block(V(60,1,60),V(0,-.5,0)) block(V(16,20,16),V(18,10,0)) local t=block(V(2,20,2),V(8.7,10,1),"TrussPart") t.Orientation=V(0,45,0) go("turned 45",V(-10,3,0),V(18,22,0))
task.wait(6) for _,f in todo do f() end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
-- Near the corner of a tower.
probe("corner", function()
local NAME="CLME" local out={NAME} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local o,k k=-1
local function tile() k+=1 o=V((k%14)*128+32,900,-8928+(k//14)*128) end
local function block(size,p,class) local b=Instance.new(class or "Part") b.Anchored=true b.Size=size b.Position=o+p b.Parent=workspace J[#J+1]=b return b end
local todo={}
local function show(p,at) local s={} for _,w in p:GetWaypoints() do local q=w.Position-at if w.Action.Name=="Custom" then local l=s[#s] s={l} end s[#s+1]=string.format("%.4g,%.4g,%.4g",q.X,q.Y,q.Z) if w.Action.Name=="Custom" then return table.concat(s," > ") end end return p.Status.Name:sub(1,4) end
local function go(n,a,b,opt) local at=o opt=opt or {} opt.AgentCanClimb=true opt.AgentCanJump=false opt.WaypointSpacing=1000 opt.AgentRadius=opt.AgentRadius or .5 todo[#todo+1]=function() local p=PS:CreatePath(opt) p:ComputeAsync(at+a,at+b) out[#out+1]=n.." = "..show(p,at) end end
for _,kind in {"tower","deck"} do
 for s=3,10 do for _,front in {"open","shut"} do for _,g in {0,.5} do tile() block(V(60,1,60),V(0,-.5,0)) if kind=="tower" then block(V(16,20,16),V(18,10,0)) else block(V(16,1,16),V(18,19.5,0)) end block(V(2,20,2),V(9-g,10,s),"TrussPart") if front=="shut" then block(V(1,1,4),V(5.5,10.5,s)) end
  go(kind.." "..front.." g"..g.." s"..s.." from +z",V(12,3,28),V(18,22,0)) go(kind.." "..front.." g"..g.." s"..s.." from -z",V(12,3,-28),V(18,22,0)) end end end
end
-- how far the top goes on beside the way: a tower of depth 2..8 past the truss
for w=0,8 do tile() block(V(60,1,60),V(0,-.5,0)) block(V(16,20,12+w),V(18,10,-6+w/2+1)) block(V(2,20,2),V(9,10,0),"TrussPart") block(V(1,1,4),V(5.5,10.5,0)) go("past "..w,V(12,3,28),V(18,22,-6)) end
-- the neighbour at other heights
for _,h in {10,17,18,19,20,21,22,24} do tile() block(V(60,1,60),V(0,-.5,0)) block(V(16,20,12),V(18,10,-5)) block(V(16,h,8),V(18,h/2,5)) block(V(2,20,2),V(9,10,0),"TrussPart") block(V(1,1,4),V(5.5,10.5,0)) go("beside h"..h,V(12,3,28),V(18,22,-6)) end
-- a lone pole of truss with a floor only on one corner
for _,z in {-3,-2,-1,0,1,2,3} do tile() block(V(60,1,60),V(0,-.5,0)) block(V(8,1,8),V(14,19.5,z+(z>=0 and 4 or -4))) block(V(2,20,2),V(9,10,0),"TrussPart") go("corner "..z.." +z",V(12,3,28),V(14,22,z+(z>=0 and 4 or -4))) go("corner "..z.." -z",V(12,3,-28),V(14,22,z+(z>=0 and 4 or -4))) go("corner "..z.." -x",V(-20,3,0),V(14,22,z+(z>=0 and 4 or -4))) end
task.wait(7) for _,f in todo do f() end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
-- Which ground beside the way up rules it out.
probe("beside", function()
local NAME="CLMF" local out={NAME} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local o,k k=-1
local function tile() k+=1 o=V((k%14)*128+32,900,-8928+(k//14)*128) end
local function block(size,p,class) local b=Instance.new(class or "Part") b.Anchored=true b.Size=size b.Position=o+p b.Parent=workspace J[#J+1]=b return b end
local todo={}
local function show(p,at) local s={} for _,w in p:GetWaypoints() do local q=w.Position-at if w.Action.Name=="Custom" then local l=s[#s] s={l} end s[#s+1]=string.format("%.4g,%.4g,%.4g",q.X,q.Y,q.Z) if w.Action.Name=="Custom" then return table.concat(s," > ") end end return p.Status.Name:sub(1,4) end
local function go(n,a,b,opt) local at=o opt=opt or {} opt.AgentCanClimb=true opt.AgentCanJump=false opt.WaypointSpacing=1000 opt.AgentRadius=opt.AgentRadius or .5 todo[#todo+1]=function() local p=PS:CreatePath(opt) p:ComputeAsync(at+a,at+b) out[#out+1]=n.." = "..show(p,at) end end
local function base() tile() block(V(60,1,60),V(0,-.5,0)) block(V(16,20,16),V(18,10,0)) block(V(2,20,2),V(9,10,1),"TrussPart") end
local function run() local A,B=V(-10,3,0),V(18,22,0) return A,B end
-- both sides, bars going outward from d, in the column f only, at height 10
for f=-1,6 do for d=1,4 do base() block(V(1,1,12),V(8.5-f,9.5,1+d+6)) block(V(1,1,12),V(8.5-f,9.5,1-d-6)) go("out f"..f.." d"..d,run()) end end
-- on one side only, so one column stays open or none
for f=0,5 do for d=1,3 do base() block(V(1,1,12),V(8.5-f,9.5,1+d+6)) go("side f"..f.." d"..d,run()) end end
-- going outward from the front, at sideways d
for d=1,4 do for f=1,6 do base() for _,s in {1,-1} do block(V(12,1,1),V(9-f-6,9.5,1+s*(d+.5))) end go("along d"..d.." f"..f,run()) end end
-- across the front, from f outward
for f=1,7 do base() block(V(10,1,10),V(9-f-5,9.5,1)) go("over f"..f,run()) end
-- heights
for _,y in {1,2,3,4,5,6,8,14,18,19,20,21,22,23,24} do for _,f in {2,4} do base() block(V(1,.5,12),V(8.5-f,y-.25,1)) go("top "..y.." f"..f,run()) end end
for _,y in {1,2,3,4,5,6,8,14,18,19,20,21,22,23,24} do base() block(V(1,.5,12),V(5.5,y-.25,8)) block(V(1,.5,12),V(5.5,y-.25,-6)) go("sidetop "..y,run()) end
-- how much ground it takes
for n=3,12 do base() block(V(1,1,n),V(5.5,9.5,n%2==0 and 1 or 1.5)) go("cells "..n,run()) end
-- the ground itself ending
for f=1,7 do tile() block(V(16,20,16),V(18,10,0)) block(V(2,20,2),V(9,10,1),"TrussPart") block(V(f,1,40),V(8-f/2,-.5,0)) block(V(30,1,4),V(8-15,-.5,12)) go("ground "..f,V(-10,3,12),V(18,22,0)) end
for f=1,6 do base() block(V(1,1,1),V(8.5-f,.5,.5)) block(V(1,1,1),V(8.5-f,.5,1.5)) go("bump f"..f,run()) end
task.wait(7) for _,f in todo do f() end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
-- The sizes a truss takes.
probe("size", function()
local NAME="CLMC" local out={NAME} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
for i,s in {V(4,20,6),V(2,20,2),V(1,1,1),V(3,5,3),V(20,2,2),V(2,2,20),V(20,20,2),V(2.5,7.3,2),V(0,0,0),V(2,100,2),V(2,65,2),V(4,4,4),V(5,3,9),V(3,3,2),V(2,3,3),V(3,2,3),V(6,20,20),V(70,2,2),V(2,2,2),V(2,3,2),V(2,3.9,2),V(2,4.1,2)} do local t=Instance.new("TrussPart") t.Anchored=true t.CFrame=CFrame.new(5,6,7) t.Size=s out[#out+1]="size "..tostring(s).." = "..tostring(t.Size).." at "..tostring(t.Position) t.Parent=workspace out[#out+1]="size in "..tostring(s).." = "..tostring(t.Size) t:Destroy() end
do local t=Instance.new("TrussPart") t.Size=V(2,10,2) t.Size=V(2,10,5) out[#out+1]="again = "..tostring(t.Size) t.Size=V(12,3,2) out[#out+1]="again 2 = "..tostring(t.Size) out[#out+1]="grow = "..tostring(t:Resize(Enum.NormalId.Top,3)).." "..tostring(t.Size) end
return table.concat(out,"\n")
end)
-- Random maps that were not looked at beforehand.
probe("map", function()
local NAME="CLMG" local out={NAME} local V=Vector3.new local PS=game:GetService("PathfindingService") local J={}
local o,k k=-1
local function tile() k+=1 o=V((k%14)*128+32,900,-8928+(k//14)*128) end
local function block(size,p,class) local b=Instance.new(class or "Part") b.Anchored=true b.Size=size b.Position=o+p b.Parent=workspace J[#J+1]=b return b end
local function show(p,at) local s={} for _,w in p:GetWaypoints() do local q=w.Position-at s[#s+1]=string.format("%.2f,%.2f,%.2f%s%s",q.X,q.Y,q.Z,w.Action.Name=="Walk" and "" or "!"..w.Action.Name:sub(1,2),w.Label=="Plastic" and "" or w.Label:sub(1,2)) end return table.concat(s," ") end
local todo={}
for _,seed in {303,304} do local R=Random.new(seed)
 for m=1,40 do tile() block(V(80,1,80),V(0,-.5,0)) local tops={}
  for i=1,R:NextInteger(3,7) do local w,d,h=R:NextInteger(6,20),R:NextInteger(6,20),R:NextInteger(3,18) local x,z=R:NextInteger(-28,28),R:NextInteger(-28,28) block(V(w,h,d),V(x,h/2,z)) tops[#tops+1]={x,h,z,w,d} end
  for _,t in tops do if R:NextNumber()<.75 then local h=t[2] local f=R:NextInteger(0,3) local s=if f<2 then R:NextInteger(-t[5]//2+1,t[5]//2-1) else R:NextInteger(-t[4]//2+1,t[4]//2-1) local g=R:NextNumber()<.3 and .5 or 0
    local p=if f==0 then V(t[4]/2+1+g,0,s) elseif f==1 then V(-t[4]/2-1-g,0,s) elseif f==2 then V(s,0,t[5]/2+1+g) else V(s,0,-t[5]/2-1-g) block(V(2,h,2),V(t[1],h/2,t[3])+p,"TrussPart") end end
  for q=1,4 do local a=V(R:NextNumber(-38,38),R:NextInteger(1,9),R:NextNumber(-38,38)) local t=tops[R:NextInteger(1,#tops)] local b=V(t[1],t[2]+1,t[3]) if q==1 then b=V(R:NextNumber(-38,38),R:NextInteger(1,9),R:NextNumber(-38,38)) end
   local opt={AgentRadius=({.5,1,1.5,2.5})[R:NextInteger(1,4)],AgentCanJump=q%2==0,AgentCanClimb=true,WaypointSpacing=if q==4 then 6 else 1000,Costs={Climb=R:NextNumber(.5,2)}} local at=o
   todo[#todo+1]=function() local p=PS:CreatePath(opt) p:ComputeAsync(at+a,at+b) out[#out+1]=seed.."."..m.."."..q.." k"..(q-1).." = "..#p:GetWaypoints().." "..show(p,at) end end end end
task.wait(7) for _,f in todo do f() end
for _,p in J do p:Destroy() end return table.concat(out,"\n")
end)
