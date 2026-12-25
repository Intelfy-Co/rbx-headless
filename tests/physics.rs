use std::process::Command;

fn run(args: &[&str], code: &str, success: bool) -> String {
    let out = Command::new(env!("CARGO_BIN_EXE_rbx-headless"))
        .args(args)
        // These simulate more than most, and a shared CI runner can be five times slower.
        .args(["--timeout", "60"])
        .args(["--eval", code])
        .output()
        .unwrap();
    let text = format!(
        "{}{}",
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    );
    assert_eq!(out.status.success(), success, "{text}");
    text
}
fn test(code: &str) {
    run(&["--empty"], code, true);
}
#[test]
fn casts_and_lifecycle() {
    test(
        r#"
 local V=Vector3.new
 local p=Instance.new("Part")
 p.Anchored=true p.Size=V(6,6,2) p.Position=V(0,0,10)
 local folder=Instance.new("Folder") folder.Parent=workspace p.Parent=folder
 local dir=V(0,0,20)
 local hit=workspace:Raycast(Vector3.zero,dir)
 assert(hit.Instance==p and math.abs(hit.Distance-9)<0.001 and hit.Normal.Z<-.99)
 local ball=workspace:Spherecast(Vector3.zero,2,dir)
 assert(ball.Instance==p and math.abs(ball.Distance-7)<0.01 and math.abs(ball.Position.Z-9)<.01)
 local q=RaycastParams.new() q.FilterDescendantsInstances={folder}
 assert(not workspace:Raycast(Vector3.zero,dir,q))
 q.FilterType=Enum.RaycastFilterType.Include
 assert(workspace:Raycast(Vector3.zero,dir,q).Instance==p)
 local probe=Instance.new("Part")
 probe.Position=p.Position probe.Size=Vector3.one probe.CanQuery=false probe.CanCollide=false probe.Parent=workspace
 local o=OverlapParams.new() o.FilterDescendantsInstances={folder} o.FilterType=Enum.RaycastFilterType.Include
 assert(workspace:GetPartsInPart(probe,o)[1]==p)
 p.Position=V(10,0,10)
 assert(not workspace:Raycast(Vector3.zero,dir) and #workspace:GetPartsInPart(probe)==0)
 p.CFrame=CFrame.new(0,0,10)*CFrame.Angles(0,math.pi/2,0)
 assert(math.abs(workspace:Raycast(Vector3.zero,dir).Distance-7)<.001)
 p.CanCollide=false p.CanQuery=false
 assert(not workspace:Raycast(Vector3.zero,dir))
 p.CanQuery=true
 q.RespectCanCollide=true
 assert(not workspace:Raycast(Vector3.zero,dir,q))
 assert(workspace:Raycast(Vector3.zero,dir).Instance==p)
 folder.Parent=nil assert(not workspace:Raycast(Vector3.zero,dir))
 folder.Parent=workspace assert(workspace:Raycast(Vector3.zero,dir))
 folder:Destroy()
 p.CFrame=CFrame.identity
 assert(not p.Parent and not workspace:Raycast(Vector3.zero,dir))
 assert(not pcall(function() p.Parent=workspace end))
 "#,
    );
}
#[test]
fn rays_that_start_inside_a_part_miss_it() {
    test(
        r#"
 local V=Vector3.new
 local box=Instance.new("Part") box.Anchored=true box.Size=V(10,10,10) box.Parent=workspace
 local wall=Instance.new("Part") wall.Anchored=true wall.Size=V(10,10,1) wall.Position=V(0,0,20) wall.Parent=workspace
 -- From inside the box the ray passes out of it and hits the wall beyond.
 local hit=workspace:Raycast(Vector3.zero,V(0,0,30))
 assert(hit.Instance==wall and math.abs(hit.Distance-19.5)<.001, hit.Distance)
 local only=RaycastParams.new() only.FilterType=Enum.RaycastFilterType.Include only.FilterDescendantsInstances={box}
 assert(not workspace:Raycast(Vector3.zero,V(0,0,30),only))
 assert(not workspace:Raycast(V(0,0,5),V(0,0,-30),only))
 -- From outside it hits the near face.
 hit=workspace:Raycast(V(0,0,-20),V(0,0,30),only)
 assert(hit.Instance==box and math.abs(hit.Position.Z+5)<.001 and hit.Normal.Z<-.99)
 "#,
    );
}
#[test]
fn navigation_and_blocked_routes() {
    test(include_str!("../examples/navigation.test.luau"));
    test(
        r#"
 local V=Vector3.new
 local function part(at,size)
  local p=Instance.new("Part")
  p.Size=size p.Position=at p.Anchored=true p.Parent=workspace
  return p
 end
 part(V(0,-1,0),V(40,2,40))
 local barrier=part(V(0,10,0),V(1,20,50))
 local path=game:GetService("PathfindingService"):CreatePath({AgentCanJump=false})
 path:ComputeAsync(V(-10,3,0),V(10,3,0))
 assert(path.Status==Enum.PathStatus.NoPath and #path:GetWaypoints()==0)
 barrier:Destroy()
 path:ComputeAsync(V(-10,3,0),V(10,3,0))
 assert(path.Status==Enum.PathStatus.Success)
 "#,
    );
}
#[test]
fn character_replication_and_events() {
    test(
        r#"
 local p=game.Players:GetPlayers()[1]
 local count=0
 p.CharacterAdded:Connect(function() count+=1 end)
 local floor=Instance.new("Part")
 floor.Name="Floor" floor.Anchored=true floor.Size=Vector3.new(80,1,80)
 floor.Position=Vector3.new(0,-0.5,0) floor.Parent=workspace
 p:LoadCharacter() p.Character:PivotTo(CFrame.new(0, 5, 0))
 local model=p.Character
 local root=model.HumanoidRootPart
 local h=model.Humanoid
 assert(game.Players:GetPlayerFromCharacter(model)==p)
 task.wait(0.5)
 -- The root stands half its height plus the default body's HipHeight of 2.1924 up.
 assert(math.abs(root.Position.Y-3.1924)<.05,tostring(root.Position))
 headless.sync()
 h.Jump=true
 task.wait(.15)
 assert(root.Position.Y>4)
 task.wait(.7)
 h:MoveTo(Vector3.new(10,3,0))
 assert(h.MoveToFinished:Wait())
 headless.sync()
 assert(headless.client(p,[=[
    local m=game.Players.LocalPlayer.Character
    local params=RaycastParams.new()
    params.FilterDescendantsInstances={m}
    return m.HumanoidRootPart.Position.X>9 and workspace:Raycast(m.HumanoidRootPart.Position,Vector3.new(0,-10,0),params).Instance==workspace.Floor
 ]=]))
 local hits=0
 h.Died:Once(function() hits+=1 end)
 h:TakeDamage(1000)
 -- It dies on the humanoid's next step.
 assert(hits==0 and h.Health<0)
 task.wait(0.05)
 assert(hits==1 and h.Health==0)
 p:LoadCharacter() p.Character:PivotTo(CFrame.new(0, 5, 0))
 assert(not model.Parent and count==2)
 "#,
    );
}
#[test]
fn humanoids_jump_to_their_jump_height() {
    test(
        r#"
 local V=Vector3.new
 local p=game.Players:GetPlayers()[1]
 local floor=Instance.new("Part")
 floor.Anchored=true floor.Size=V(100,1,100) floor.Position=V(0,-0.5,0) floor.Parent=workspace
 p:LoadCharacter() p.Character:PivotTo(CFrame.new(0, 5, 0))
 task.wait(1)
 local h,root=p.Character.Humanoid,p.Character.HumanoidRootPart
 local function jump()
  local ground=root.Position.Y
  local peak=ground
  local c=game:GetService("RunService").Heartbeat:Connect(function() peak=math.max(peak,root.Position.Y) end)
  h.Jump=true
  task.wait(1.5)
  c:Disconnect()
  return peak-ground
 end
 -- With UseJumpPower, JumpPower sets the launch speed.
 local low=jump()
 assert(math.abs(low-7.27)<0.05,low)
 -- Without it, the humanoid rises to JumpHeight, under any gravity.
 h.UseJumpPower=false
 assert(math.abs(jump()-7.3)<0.05)
 h.JumpHeight=12
 assert(math.abs(jump()-12)<0.2)
 workspace.Gravity=100
 assert(math.abs(jump()-12)<0.2)
 h.JumpHeight=0
 assert(jump()<0.01)
 "#,
    );
}
#[test]
fn humanoids_climb_slopes_up_to_their_max_slope_angle() {
    test(
        r#"
 local V=Vector3.new
 local p=game.Players:GetPlayers()[1]
 local floor=Instance.new("Part")
 floor.Anchored=true floor.Size=V(200,1,200) floor.Position=V(0,-0.5,0) floor.Parent=workspace
 -- Planks 40 studs long rising toward +X from x=10.
 local function ramp(angle,z)
  local a=math.rad(angle)
  local r=Instance.new("Part")
  r.Anchored=true r.Size=V(40,1,10)
  r.CFrame=CFrame.new(10+20*math.cos(a),20*math.sin(a)-0.5*math.cos(a),z)*CFrame.Angles(0,0,a)
  r.Parent=workspace
 end
 ramp(50,0) ramp(20,30)
 p:LoadCharacter()
 task.wait(1)
 local h,root=p.Character.Humanoid,p.Character.HumanoidRootPart
 local function walk(z,seconds)
  p.Character:PivotTo(CFrame.new(5,3.2,z))
  task.wait(0.3)
  h:MoveTo(V(60,0,z))
  task.wait(seconds)
  h.WalkToPoint=root.Position
  task.wait(0.5)
 end
 -- The default MaxSlopeAngle of 89 degrees climbs a 50-degree slope at the walk speed
 -- along it, as in Studio, and the humanoid stands still on it.
 assert(h.MaxSlopeAngle==89)
 walk(0,1.1)
 local at=root.Position
 assert(at.Y>10 and at.X>14,tostring(at))
 task.wait(1.5)
 assert((root.Position-at).Magnitude<0.05,tostring(root.Position-at))
 assert(h:GetState()==Enum.HumanoidStateType.Running)
 -- Below the slope's angle it slides down, and cannot walk up again.
 h.MaxSlopeAngle=30
 task.wait(1.5)
 assert(root.Position.Y<at.Y-4,root.Position.Y)
 walk(0,1)
 assert(root.Position.Y<4 and root.Position.X<11,tostring(root.Position))
 -- A gentler slope is still ground.
 walk(30,1)
 assert(root.Position.Y>6,tostring(root.Position))
 local still=root.Position
 task.wait(1)
 assert((root.Position-still).Magnitude<0.05)
 "#,
    );
}
#[test]
fn characters_walk_up_onto_low_ledges_at_any_speed() {
    test(
        r#"
 local V=Vector3.new
 local floor=Instance.new("Part") floor.Anchored=true floor.Size=V(400,1,400) floor.Position=V(0,-0.5,0) floor.Parent=workspace
 local p=game.Players:GetPlayers()[1]
 p:LoadCharacter() p.Character:PivotTo(CFrame.new(0, 5, 0))
 task.wait(0.5)
 local h,root=p.Character.Humanoid,p.Character.HumanoidRootPart
 local stand=root.Position.Y
 -- A 1-stud ledge and a half-stud curb are steps a humanoid walks up onto, slow or
 -- fast, and it stands on top of them.
 for i,speed in {6,10,16} do
  for j,height in {1,0.5} do
   local x=i*30+j*12
   local ledge=Instance.new("Part") ledge.Anchored=true ledge.Size=V(6,height,6) ledge.Position=V(x,height/2,-8) ledge.Parent=workspace
   p.Character:PivotTo(CFrame.new(x,stand,0))
   task.wait(0.2)
   h.WalkSpeed=speed
   h:MoveTo(V(x,0,-8))
   local reached=h.MoveToFinished:Wait()
   task.wait(0.2)
   assert(reached and h:GetState()==Enum.HumanoidStateType.Running and math.abs(root.Position.Y-(height+stand))<0.05, speed.." "..height.." "..tostring(root.Position))
  end
 end
 "#,
    );
}
#[test]
fn r15_rigs_stand_on_the_hip_height_roblox_presets() {
    test(
        r#"
 local V=Vector3.new
 local P=game:GetService("Players")
 local function rig(set)
  local d=Instance.new("HumanoidDescription")
  for k,v in set do d[k]=v end
  return P:CreateHumanoidModelFromDescription(d,Enum.HumanoidRigType.R15)
 end
 local function near(a,b,e) return math.abs(a-b)<(e or 1e-3) end
 -- An R15 rig gets the HipHeight Studio presets for its body: from the root down the
 -- rig attachments to the bottom of the lower foot, less half the root's height.
 local mixed={WidthScale=1.1,HeightScale=0.95,DepthScale=1.05,HeadScale=1.2,BodyTypeScale=0.6,ProportionScale=0.4}
 for _,c in {
  {{},2.1924},{{BodyTypeScale=0},2},{{HeightScale=1.05},2.302},{{HeightScale=0.9},1.9732},
  {{BodyTypeScale=1,ProportionScale=1},2.6414},{{BodyTypeScale=1,ProportionScale=0},2.9518},{{ProportionScale=0},2.2855},
  {mixed,2.3718},
 } do
  local h=rig(c[1]).Humanoid
  assert(near(h.HipHeight,c[2]),tostring(h.HipHeight))
 end
 -- Its parts are Studio's default body, which BodyTypeScale and ProportionScale reshape.
 local plain=rig({BodyTypeScale=0})
 assert((plain.UpperTorso.Size-V(2,1.6,1)).Magnitude<1e-3 and (plain.LeftUpperLeg.Size-V(1,1.2166,0.9999)).Magnitude<1e-3)
 assert((plain.Head.HatAttachment.Position-V(0,0.6,0)).Magnitude<1e-4 and plain.HumanoidRootPart:FindFirstChild("RootAttachment"))
 local mix=rig(mixed)
 assert((mix.Head.Size-V(1.3697,1.3933,1.3717)).Magnitude<1e-3 and (mix.RightFoot.Size-V(1.1391,0.3215,1.0997)).Magnitude<1e-3, tostring(mix.Head.Size))
 mix.HumanoidRootPart.Anchored=true mix.Parent=workspace
 local at=mix.HumanoidRootPart.CFrame:PointToObjectSpace(mix.RightFoot.Position)
 assert((at-V(0.5546,-3.161,0)).Magnitude<1e-3 and (mix.Head.HatAttachment.Position-V(0,0.6949,0)).Magnitude<1e-3, tostring(at))
 mix:Destroy()
 -- A part tagged as made for Rthro normal proportions keeps its size on an Rthro
 -- body and grows 60% on a classic one, as Roblox's scaling specification gives.
 local function head(kind)
  local m=Instance.new("Model")
  local folder=Instance.new("Folder") folder.Name="R15ArtistIntent" folder.Parent=m
  local part=Instance.new("MeshPart") part.Name="Head" part.Size=V(1,1,1) part.Parent=folder
  local a=Instance.new("Attachment") a.Name="NeckRigAttachment" a.Position=V(0,-0.5,0) a.Parent=part
  local tag=Instance.new("StringValue") tag.Name="AvatarPartScaleType" tag.Value=kind tag.Parent=part
  return m
 end
 headless.assets={[21]=head("ProportionsNormal"),[22]=head("Classic")}
 local rthro,classic,old=rig({Head=21,BodyTypeScale=1,ProportionScale=0}),rig({Head=21,BodyTypeScale=0}),rig({Head=22,BodyTypeScale=1,ProportionScale=0})
 assert((rthro.Head.Size-V(1,1,1)).Magnitude<1e-4 and (classic.Head.Size-V(1.6,1.6,1.6)).Magnitude<1e-4, tostring(rthro.Head.Size))
 assert((old.Head.Size-V(0.942,0.942,0.942)).Magnitude<1e-4, tostring(old.Head.Size))

 -- A standing character holds its RootPart half its height plus HipHeight above the
 -- floor, and a game that sets HipHeight raises or lowers it.
 local floor=Instance.new("Part") floor.Anchored=true floor.Size=V(400,1,400) floor.Position=V(0,-0.5,0) floor.Parent=workspace
 local p=P:GetPlayers()[1]
 p:LoadCharacter() p.Character:PivotTo(CFrame.new(0, 5, 0))
 task.wait(0.5)
 local c=p.Character
 local h,root=c.Humanoid,c.HumanoidRootPart
 assert(near(h.HipHeight,2.1924) and near(root.Position.Y,3.1924,0.01), tostring(root.Position))
 h.HipHeight=4
 task.wait(1)
 assert(near(root.Position.Y,5,0.02) and h:GetState()==Enum.HumanoidStateType.Running, tostring(root.Position))
 h.HipHeight=0.5
 task.wait(1)
 assert(near(root.Position.Y,1.5,0.02), tostring(root.Position))
 -- ScaleTo scales HipHeight with the body, so a character twice the size stands
 -- twice as high.
 h.HipHeight=2.1924
 c:ScaleTo(2)
 assert(near(h.HipHeight,4.3848) and near(c.HumanoidRootPart.RootRigAttachment.Position.Y,-2))
 task.wait(1)
 assert(near(root.Position.Y,6.3848,0.02), tostring(root.Position))
 -- An R6 rig's HipHeight is an offset on top of its Left Leg.
 headless.avatarType=Enum.GameAvatarType.R6
 p:LoadCharacter() p.Character:PivotTo(CFrame.new(0, 5, 0))
 task.wait(0.5)
 c=p.Character
 h,root=c.Humanoid,c.HumanoidRootPart
 assert(h.HipHeight==0 and near(root.Position.Y,3,0.01), tostring(root.Position))
 h.HipHeight=1
 task.wait(1)
 assert(near(root.Position.Y,4,0.02), tostring(root.Position))
 "#,
    );
}
#[test]
fn scale_to_scales_what_a_model_holds() {
    run(
        &["--empty", "--clients", "1"],
        r#"
 local V,I=Vector3.new,Instance.new
 local function model(size)
  local m,p=I("Model"),I("Part")
  p.Size,p.CFrame,p.Parent=size or V(4,2,6),CFrame.new(10,0,0),m
  return m,p
 end
 local function is(a,b,what)
  if typeof(b)=="number" then assert(a==b or math.abs(a-b)<=1e-5*math.abs(b), `{what}: {a}, not {b}`)
  elseif typeof(b)=="Vector3" then assert((a-b).Magnitude<=1e-5*math.max(1,b.Magnitude), `{what}: {a}, not {b}`)
  else assert(a==b, `{what}: {a}, not {b}`) end
 end
 -- Each row's value at scale 1 and at scale 3, as Studio read them on 2026-12-21.
 local rows={
  {"SpringConstraint","FreeLength",1.5,4.5},{"SpringConstraint","Stiffness",1.5,13.5},{"SpringConstraint","Damping",1.5,1.5*3^2.5},{"SpringConstraint","MaxForce",1.5,40.5},
  {"RopeConstraint","Length",5,15},{"RopeConstraint","WinchForce",1.5,40.5},{"RopeConstraint","WinchSpeed",2,6},{"RodConstraint","Thickness",0.1,0.3},
  {"PrismaticConstraint","UpperLimit",5,15},{"PrismaticConstraint","Velocity",1.5,4.5},{"PrismaticConstraint","MotorMaxForce",1.5,40.5},{"CylindricalConstraint","ServoMaxTorque",1.5,40.5},
  {"HingeConstraint","MotorMaxTorque",1.5,40.5},{"HingeConstraint","AngularVelocity",1.5,1.5},{"HingeConstraint","Radius",0.15,0.45},
  {"AlignPosition","MaxForce",10000,270000},{"AlignPosition","MaxVelocity",math.huge,math.huge},{"AlignPosition","Responsiveness",10,10},{"AlignOrientation","MaxTorque",1.5,40.5},
  {"LinearVelocity","VectorVelocity",V(1.5,2.5,3.5),V(4.5,7.5,10.5)},{"LinearVelocity","PlaneVelocity",Vector2.new(1.5,2.5),Vector2.new(4.5,7.5)},{"VectorForce","Force",V(1000,0,0),V(27000,0,0)},{"LineForce","Magnitude",1000,3000},{"Torque","Torque",V(1,2,3),V(27,54,81)},
  {"BodyVelocity","Velocity",V(0,2,0),V(0,6,0)},{"BodyPosition","P",10000,90000},{"BodyGyro","D",500,500*3^2.5},{"BodyForce","Force",V(0,1,0),V(0,27,0)},
  {"ParticleEmitter","Acceleration",V(1.5,2.5,3.5),V(4.5,7.5,10.5)},{"ParticleEmitter","Speed",NumberRange.new(1.5,2.5),NumberRange.new(4.5,7.5)},{"ParticleEmitter","Rate",20,20},
  {"Trail","MaxLength",1.5,4.5},{"Beam","Width0",1,3},{"Beam","CurveSize1",1.5,4.5},{"Smoke","RiseVelocity",1,3},{"Fire","Heat",9,27},{"Explosion","BlastPressure",500000,4500000},{"Explosion","BlastRadius",4,12},
  {"Sound","RollOffMaxDistance",10000,30000},{"Sound","RollOffMinDistance",10,30},{"PointLight","Range",8,8},{"Texture","StudsPerTileU",2,6},{"Texture","OffsetStudsV",1.5,4.5},
  {"ClickDetector","MaxActivationDistance",32,96},{"ProximityPrompt","MaxActivationDistance",10,30},{"DragDetector","MaxDragTranslation",V(1,2,3),V(3,6,9)},
  {"BillboardGui","Size",UDim2.new(1.5,10,2.5,20),UDim2.new(4.5,10,7.5,20)},{"BillboardGui","StudsOffset",V(1,2,3),V(3,6,9)},{"BillboardGui","ExtentsOffset",V(1,2,3),V(1,2,3)},{"SurfaceGui","PixelsPerStud",60,20},{"SurfaceGui","MaxDistance",100,100},
  {"Attachment","Position",V(1,2,3),V(3,6,9)},{"Weld","C0",CFrame.new(1,2,3),CFrame.new(3,6,9)},{"Motor6D","Transform",CFrame.new(1,2,3),CFrame.new(1,2,3)},{"Bone","Transform",CFrame.new(1,2,3),CFrame.new(1,2,3)},{"AnimationConstraint","MaxForce",10000,270000},
  {"Humanoid","WalkSpeed",16,48},{"Humanoid","JumpPower",50,50*3^0.5},{"Humanoid","JumpHeight",7.2,21.6},{"Humanoid","HipHeight",2,6},{"Humanoid","CameraOffset",V(1,2,3),V(3,6,9)},{"Humanoid","MaxHealth",100,100},
  {"Tool","Grip",CFrame.new(1,2,3),CFrame.new(3,6,9)},{"GroundController","GroundOffset",1,3},{"ControllerManager","BaseMoveSpeed",16,48},{"BlockMesh","Offset",V(1,2,3),V(3,6,9)},{"BlockMesh","Scale",V(1,2,3),V(1,2,3)},{"FileMesh","Scale",V(1,2,3),V(3,6,9)},
  {"HumanoidRigDescription","RootTposeAdjustment",CFrame.new(1,2,3),CFrame.new(3,6,9)},{"DigitsRigDescription","IndexRange",V(1,2,3),V(3,6,9)},{"Vector3Value","Value",V(1,2,3),V(1,2,3)},
 }
 for _,row in rows do
  local m,p=model()
  local o=I(row[1]) o[row[2]]=row[3] o.Parent=p
  local before=o[row[2]]
  m:ScaleTo(3)
  is(o[row[2]],row[4],row[1].."."..row[2])
  -- Scaling back gives exactly the value before.
  m:ScaleTo(0.37) m:ScaleTo(1)
  assert(o[row[2]]==before, `{row[1]}.{row[2]} came back as {o[row[2]]}`)
 end
 for kind,scaled in {[Enum.MeshType.FileMesh]=true,[Enum.MeshType.Sphere]=false} do
  local m,p=model() local s=I("SpecialMesh") s.MeshType,s.Scale,s.Parent=kind,V(1,2,3),p
  m:ScaleTo(2) is(s.Scale,if scaled then V(2,4,6) else V(1,2,3),kind.Name)
 end
 do
  local m,p=model() local e=I("ParticleEmitter")
  e.Size=NumberSequence.new({NumberSequenceKeypoint.new(0,1.5,0.5),NumberSequenceKeypoint.new(1,2.5,0.25)}) e.Parent=p
  m:ScaleTo(3) local k=e.Size.Keypoints
  assert(k[1].Value==4.5 and k[1].Envelope==1.5 and k[2].Time==1 and k[2].Value==7.5 and k[2].Envelope==0.75)
 end

 -- No drift, and sizes past Roblox's limits come back too.
 local m,p=model(V(4.1,2.3,6.7))
 local size,at=p.Size,p.Position
 for i=1,50 do m:ScaleTo(0.1+i*0.37) end
 m:ScaleTo(1) assert(p.Size==size and p.Position==at, `{p.Size} {p.Position}`)
 m,p=model(V(1500,1,1)) m:ScaleTo(2) is(p.Size,V(2048,2,2),"largest") m:ScaleTo(1) is(p.Size,V(1500,1,1),"largest back")
 -- A value changed at one scale is scaled from what it is now.
 m,p=model() local s=I("SpringConstraint") s.FreeLength=3 s.Parent=p
 m:ScaleTo(2) s.FreeLength=10 p.Size=V(1,1,1) m:ScaleTo(4) is(s.FreeLength,20,"edited") is(p.Size,V(2,2,2),"edited size")
 m:ScaleTo(1) is(s.FreeLength,5,"edited back")
 -- A truss stays 2 studs across.
 for _,row in {{V(2,10,2),1.3,V(2,13,2)},{V(2,10,2),0.1,V(2,2,2)},{V(2,2,8),2,V(2,2,16)}} do
  m=I("Model") local t=I("TrussPart") t.Size=row[1] t.Parent=m m:ScaleTo(row[2]) is(t.Size,row[3],"truss")
 end

 -- A model inside multiplies its own scale, and its WorldPivot moves.
 local outer,a=model() local inner,b=model() inner.WorldPivot=CFrame.new(12,3,0) outer.WorldPivot=CFrame.new() inner.Parent=outer
 inner:ScaleTo(2) outer:ScaleTo(3)
 is(inner:GetScale(),6,"inner") is(outer:GetScale(),3,"outer") is(b.Size,V(24,12,36),"inner part") is(a.Size,V(12,6,18),"outer part")
 is(inner.WorldPivot.Position,V(36,9,0),"inner pivot") is(outer.WorldPivot.Position,Vector3.zero,"outer pivot")
 inner:ScaleTo(1) is(b.Size,V(4,2,6),"inner back")
 -- A pivot offset scales, so the pivot stays; the part's velocity scales too.
 m,p=model() p.PivotOffset=CFrame.new(1,2,3) m.PrimaryPart=p p.AssemblyLinearVelocity=V(1,2,3)
 local pivot=m:GetPivot().Position m:ScaleTo(2)
 is(m:GetPivot().Position,pivot,"pivot") is(p.PivotOffset.Position,V(2,4,6),"offset") is(p.AssemblyLinearVelocity,V(2,4,6),"velocity")
 -- A part added at scale 2 scales from its own size.
 local late=I("Part") late.Size=V(2,2,2) late.Parent=m m:ScaleTo(4) is(late.Size,V(4,4,4),"late")

 -- Clones and clients keep the scale, a 32-bit float.
 m,p=model() m:ScaleTo(2) local c=m:Clone() is(c:GetScale(),2,"clone") c:ScaleTo(1) is(c.Part.Size,V(4,2,6),"clone back") is(m:GetScale(),2,"source")
 m.Name="Scaled" m.Parent=workspace p.Anchored=true task.wait(0.2)
 local seen=headless.client(game.Players:GetPlayers()[1],"return workspace.Scaled:GetScale()") is(seen,2,"client")
 m:ScaleTo(0.1) assert(m:GetScale()~=0.1 and math.abs(m:GetScale()-0.1)<1e-7)

 local function fails(text,...) local ok,e=pcall(m.ScaleTo,m,...) assert(not ok and tostring(e):find(text,1,true),tostring(e)) end
 fails("Argument 1 missing or nil") fails("Unable to cast string to float","a") fails("Unable to cast Vector3 to float",V())
 fails("Only positive non-zero scale values are allowed.",0) fails("Only positive non-zero scale values are allowed.",-1)
 local kept=m:GetScale() m:ScaleTo(math.huge) m:ScaleTo(0/0) assert(m:GetScale()==kept)

 -- A scaled model scales the joint offsets of the animations it plays.
 headless.animations={[1]={length=1,looped=true,keyframes={{name="A",time=0,poses={Arm=CFrame.new(1,0,0)}}}}}
 local rig,base=model() base.Name="Base" base.Anchored=true
 local arm=I("Part") arm.Name="Arm" arm.Parent=rig
 local motor=I("Motor6D") motor.Part0,motor.Part1,motor.Parent=base,arm,base
 local controller=I("AnimationController") controller.Parent=rig
 local animator=I("Animator") animator.Parent=controller
 rig.Parent=workspace rig:ScaleTo(2)
 local clip=I("Animation") clip.AnimationId="rbxassetid://1"
 animator:LoadAnimation(clip):Play(0) task.wait(0.1)
 is(motor.Transform.Position,V(2,0,0),"pose")
 "#,
        true,
    );
}
#[test]
fn characters_placed_inside_parts_are_pushed_out() {
    test(
        r#"
 local V=Vector3.new
 local p=game.Players:GetPlayers()[1]
 local floor=Instance.new("Part")
 floor.Anchored=true floor.Size=V(200,1,200) floor.Position=V(0,0,0) floor.Parent=workspace
 local wall=Instance.new("Part")
 wall.Anchored=true wall.Size=V(2,10,20) wall.Position=V(-40,5,0) wall.Parent=workspace
 p:LoadCharacter()
 task.wait(0.5)
 local root=p.Character.HumanoidRootPart
 -- Teleported 3 studs above a 1-stud floor's center, the feet start half a stud
 -- inside it; the character rises onto it wherever it lands, rather than sinking.
 for _,at in {V(40,0,40),V(60,0,60),V(60,0,0),V(-25,0,70)} do
  p.Character:PivotTo(CFrame.new(at+V(0,3,0)))
  task.wait(1)
  assert(math.abs(root.Position.Y-3.6924)<0.05,tostring(at).." "..tostring(root.Position))
 end
 -- One placed overlapping a wall moves out of it sideways.
 p.Character:PivotTo(CFrame.new(-39.5,3.5,0))
 task.wait(0.5)
 assert(root.Position.X>-38.1 and math.abs(root.Position.Y-3.6924)<0.05,tostring(root.Position))
 "#,
    );
}
#[test]
fn characters_sit_on_seats_they_touch() {
    test(
        r#"
 local V=Vector3.new
 local p=game.Players:GetPlayers()[1]
 local floor=Instance.new("Part")
 floor.Anchored=true floor.Size=V(200,1,200) floor.Position=V(0,-0.5,0) floor.Parent=workspace
 p:LoadCharacter()
 -- It has landed: a walk that begins in a fast fall ends far from its goal.
 task.wait(1.5)
 local h,root=p.Character.Humanoid,p.Character.HumanoidRootPart
 local seat=Instance.new("Seat")
 seat.Anchored=true seat.Size=V(2,1,2) seat.Position=V(0,0.5,-10) seat.Parent=workspace
 local events,occupants={},0
 h.Seated:Connect(function(active,part) table.insert(events,{active,part}) end)
 seat:GetPropertyChangedSignal("Occupant"):Connect(function() occupants+=1 end)
 -- Walking into the seat sits the character on it.
 h:MoveTo(V(0,0,-14))
 task.wait(1.5)
 local weld=seat:FindFirstChild("SeatWeld")
 assert(weld and weld:IsA("Weld") and weld.Part0==seat and weld.Part1==root)
 -- From the seat's top to under the thighs, as measured in Studio.
 assert(tostring(weld.C0)=="0, 0.5, 0, 1, 0, -0, 0, 0, 1, 0, -1, -0" and tostring(weld.C1):find("^0, %-1%.48635%d*, 0, 1, 0, %-0, 0, 0, 1, 0, %-1, %-0$"),tostring(weld.C1))
 local up=0.5-weld.C1.Y
 assert(seat.Occupant==h and h.SeatPart==seat and h.Sit and h:GetState()==Enum.HumanoidStateType.Seated)
 assert(events[1][1]==true and events[1][2]==seat and occupants==1)
 assert((root.Position-V(0,0.5+up,-10)).Magnitude<1e-3,tostring(root.Position))
 -- The character rides the seat and does not walk.
 seat.CFrame=CFrame.new(10,0.5,-10)
 task.wait(0.1)
 assert((root.Position-V(10,0.5+up,-10)).Magnitude<1e-3,tostring(root.Position))
 -- A jump gets it up, and it cannot sit on that seat again for 3 seconds.
 h.Jump=true
 task.wait(0.2)
 assert(seat.Occupant==nil and h.SeatPart==nil and not h.Sit and weld.Parent==nil)
 assert(events[2][1]==false and events[2][2]==nil and occupants==2)
 task.wait(0.8)
 p.Character:PivotTo(CFrame.new(10,3,-6))
 h:MoveTo(V(10,0,-14))
 task.wait(1.2)
 assert(seat.Occupant==nil)
 task.wait(1.5)
 p.Character:PivotTo(CFrame.new(10,3,-6))
 h:MoveTo(V(10,0,-14))
 task.wait(1.2)
 assert(seat.Occupant==h)
 -- Destroying the SeatWeld frees the seat and gets a player's character up.
 seat.SeatWeld:Destroy()
 task.wait(0.1)
 assert(seat.Occupant==nil and not h.Sit and h.SeatPart==nil)
 assert(h:GetState()==Enum.HumanoidStateType.Running)
 -- Disabling a seat empties it.
 seat:Sit(h)
 assert(seat.Occupant==h and h:GetState()==Enum.HumanoidStateType.Running)
 task.wait()
 assert(h:GetState()==Enum.HumanoidStateType.Seated)
 seat.Disabled=true
 assert(seat.Occupant==nil and h.SeatPart==nil and not h.Sit and not seat:FindFirstChild("SeatWeld"))
 -- A disabled seat is a normal part.
 local bench=Instance.new("Seat")
 bench.Anchored=true bench.Disabled=true bench.Size=V(2,1,2) bench.Position=V(-20,0.5,0) bench.Parent=workspace
 p.Character:PivotTo(CFrame.new(-20,3,4))
 h:MoveTo(V(-20,0,-4))
 task.wait(1.5)
 assert(bench.Occupant==nil)
 -- Sit seats it at once, and a loose seat carries its rider as it falls.
 local stool=Instance.new("VehicleSeat")
 stool.Size=V(2,1,2) stool.Position=V(30,20,0) stool.Parent=workspace
 stool:Sit(h)
 task.wait(1.5)
 assert(stool.Occupant==h and stool.Position.Y<2,tostring(stool.Position))
 assert((root.Position-(stool.CFrame*CFrame.new(0,up,0)).Position).Magnitude<1e-2)
 stool:Sit(workspace)
 assert(stool.Occupant==h)
 "#,
    );
}
#[test]
fn respawning_a_seated_character_frees_the_seat() {
    test(
        r#"
 local V=Vector3.new
 local p=game.Players:GetPlayers()[1]
 local floor=Instance.new("Part")
 floor.Anchored=true floor.Size=V(200,1,200) floor.Position=V(0,-0.5,0) floor.Parent=workspace
 p:LoadCharacter()
 task.wait(0.3)
 local seat=Instance.new("Seat")
 seat.Anchored=true seat.Size=V(2,1,2) seat.Position=V(0,0.5,-10) seat.Parent=workspace
 seat:Sit(p.Character.Humanoid)
 task.wait(0.1)
 assert(seat.Occupant==p.Character.Humanoid)
 -- A respawn destroys the seated character, which leaves the seat free.
 p:LoadCharacter()
 task.wait(0.2)
 assert(seat.Occupant==nil and not seat:FindFirstChild("SeatWeld"))
 local h=p.Character.Humanoid
 seat:Sit(h)
 task.wait(0.1)
 assert(seat.Occupant==h and h.SeatPart==seat)
 p.Character:Destroy()
 task.wait(0.2)
 assert(seat.Occupant==nil)
 "#,
    );
}
#[test]
fn humanoid_control_properties() {
    test(
        r#"
 local V=Vector3.new
 local S=Enum.HumanoidStateType
 local p=game.Players:GetPlayers()[1]
 local floor=Instance.new("Part")
 floor.Anchored=true floor.Size=V(200,1,200) floor.Position=V(0,-0.5,0) floor.Parent=workspace
 p:LoadCharacter() p.Character:PivotTo(CFrame.new(0, 5, 0))
 local h=p.Character.Humanoid
 local root=p.Character.HumanoidRootPart
 assert(h.PlatformStand==false and h.WalkToPoint==V(0,0,0) and h.WalkToPart==nil)
 assert(h.TargetPoint==V(0,0,0) and h.CameraOffset==V(0,0,0) and h.UsesAvatarCollider==false)
 h.CameraOffset=V(0,2,0) h.TargetPoint=V(1,2,3)
 assert(h.CameraOffset==V(0,2,0) and h.TargetPoint==V(1,2,3))
 local ok,err=pcall(function() h.UsesAvatarCollider=true end)
 assert(not ok and err:find("Unable to assign property UsesAvatarCollider. Property is read only"), err)
 h.PlatformStand=1
 assert(h.PlatformStand==true)
 h.PlatformStand=false
 task.wait(0.5)

 -- PlatformStand holds the PlatformStanding state: no walking, jumping or turning.
 local states={}
 h.StateChanged:Connect(function(_,new) table.insert(states,new) end)
 h.PlatformStand=true
 task.wait()
 assert(h:GetState()==S.PlatformStanding and states[1]==S.PlatformStanding)
 task.wait(0.4)
 local start=root.Position
 h:Move(V(1,0,0)) h.Jump=true
 task.wait(0.5)
 assert(h:GetState()==S.PlatformStanding and (root.Position-start).Magnitude<0.1, tostring(root.Position))
 h.PlatformStand=false
 task.wait()
 assert(h:GetState()==S.Running)
 task.wait(0.3)
 assert(root.Position.X>start.X+1)
 h:Move(V(0,0,0))
 -- ChangeState enters the state for a frame, since only the property holds it.
 h:ChangeState(S.PlatformStanding) task.wait() assert(h:GetState()==S.PlatformStanding and h.PlatformStand==false)
 task.wait() assert(h:GetState()==S.Running)

 -- MoveTo sets WalkToPoint and WalkToPart, in the part's space with a part.
 task.wait(0.5)
 h:MoveTo(V(20,3,0))
 assert(h.WalkToPoint==V(20,3,0) and h.WalkToPart==nil)
 assert(h.MoveToFinished:Wait() and math.abs(root.Position.X-20)<1)
 local target=Instance.new("Part") target.Anchored=true target.CFrame=CFrame.new(30,0.5,0)*CFrame.Angles(0,math.rad(90),0) target.Parent=workspace
 h:MoveTo(V(32,3,0),target)
 assert(h.WalkToPart==target and (h.WalkToPoint-V(0,2.5,2)).Magnitude<1e-3, tostring(h.WalkToPoint))
 target.CFrame=CFrame.new(30,0.5,10)*CFrame.Angles(0,math.rad(90),0)
 assert(h.MoveToFinished:Wait())
 assert((root.Position*V(1,0,1)-V(32,0,10)).Magnitude<1, tostring(root.Position))
 -- Setting WalkToPoint starts a walk, whatever its value was, and a zero Move does not end it.
 h:MoveTo(root.Position) assert(h.MoveToFinished:Wait())
 h.WalkToPoint=V(-30,3,0)
 h:Move(V(0,0,0))
 task.wait(0.5)
 assert(root.Position.X<27 and h:GetMoveVelocity()==V(0,0,0), tostring(root.Position))
 h:MoveTo(root.Position) assert(h.MoveToFinished:Wait())
 local stopped=root.Position
 task.wait(0.5)
 assert((root.Position-stopped).Magnitude<1.5 and h:GetMoveVelocity()==V(0,0,0))
 "#,
    );
}
#[test]
fn humanoids_swim_in_terrain_water() {
    test(
        r#"
 local V=Vector3.new
 local S=Enum.HumanoidStateType
 local function part(at,size)
  local q=Instance.new("Part") q.Anchored=true q.Size=size q.Position=at q.Parent=workspace
  return q
 end
 -- Land to x=20, then a pool 20 studs deep with a floor under it.
 part(V(-40,-10,0),V(120,20,400))
 part(V(60,-20.5,0),V(80,1,400))
 workspace.Terrain:FillBlock(CFrame.new(60,-10,0),V(80,20,400),Enum.Material.Water)
 local p=game.Players:GetPlayers()[1]
 p:LoadCharacter()
 local h=p.Character.Humanoid
 local root=p.Character.HumanoidRootPart
 root.CFrame=CFrame.new(10,3,0)
 task.wait(0.3)
 assert(h:GetState()==S.Running)
 local speeds,states={},{}
 h.Swimming:Connect(function(s) table.insert(speeds,s) end)
 h.StateChanged:Connect(function(_,s) table.insert(states,s) end)
 local ran=0
 h.Running:Connect(function() ran+=1 end)

 -- Walking off the edge falls into the water, where it swims a little slower than it
 -- walks, lying forward.
 h:Move(V(1,0,0))
 task.wait(2)
 assert(h:GetState()==S.Swimming and table.find(states,S.Swimming), tostring(h:GetState()))
 assert(root.AssemblyLinearVelocity.X>11.5 and root.AssemblyLinearVelocity.X<13.3 and root.Position.X>25, tostring(root.AssemblyLinearVelocity))
 assert(math.abs(speeds[#speeds]-root.AssemblyLinearVelocity.Magnitude)<0.7 and root.CFrame.UpVector.X>0.7, tostring(speeds[#speeds]))
 ran=0
 -- With no input it turns upright, rises and floats with its head half out.
 h:Move(V(0,0,0))
 task.wait(15)
 assert(h:GetState()==S.Swimming and math.abs(root.Position.Y+0.25)<0.1 and root.CFrame.UpVector.Y>0.999 and root.AssemblyLinearVelocity.Magnitude<0.1, tostring(root.Position))
 assert(speeds[#speeds]<0.1 and ran==0)
 -- A held jump swims up, faster than it floats up.
 root.CFrame=CFrame.new(50,-15,0)
 task.wait(0.5)
 local y=root.Position.Y
 for _=1,15 do h.Jump=true task.wait() end
 assert(root.Position.Y-y>2.5 and root.Position.Y-y<3.5 and h:GetState()==S.Swimming, tostring(root.Position.Y-y))
 -- At the surface a jump leaps out, here onto the shore.
 root.CFrame=CFrame.new(22,0,0)
 task.wait(0.2)
 local jumped=false
 h.Jumping:Connect(function() jumped=true end)
 h:Move(V(-1,0,0))
 h.Jump=true
 task.wait(1.5)
 h:Move(V(0,0,0))
 task.wait(0.3)
 assert(jumped and h:GetState()==S.Running and math.abs(root.Position.Y-3.1924)<0.1 and root.Position.X<20, tostring(root.Position))

 -- ChangeState(Swimming) out of the water gets up instead, as Roblox documents.
 h:ChangeState(S.Swimming)
 task.wait()
 assert(h:GetState()==S.Swimming)
 task.wait()
 assert(h:GetState()==S.GettingUp)
 task.wait()
 assert(h:GetState()==S.Running)
 -- Disabled, Swimming never starts and the humanoid sinks to the bottom.
 h:SetStateEnabled(S.Swimming,false)
 root.CFrame=CFrame.new(50,-5,0)
 task.wait(3)
 assert(h:GetState()==S.Running and math.abs(root.Position.Y+16.8076)<0.1, tostring(root.Position))
"#,
    );
}

#[test]
fn characters_pass_through_their_own_parts() {
    test(
        r#"
 local V=Vector3.new
 local floor=Instance.new("Part") floor.Anchored=true floor.Size=V(400,1,400) floor.Position=V(0,-0.5,0) floor.Parent=workspace
 local p=game.Players:GetPlayers()[1]
 p:LoadCharacter() p.Character:PivotTo(CFrame.new(0, 5, 0))
 local c=p.Character
 local h,root=c.Humanoid,c.HumanoidRootPart
 task.wait(0.3)
 local function attach(name,size,offset)
  local q=Instance.new("Part") q.Name=name q.Size=size q.CFrame=root.CFrame*offset
  local weld=Instance.new("WeldConstraint") weld.Part0=root weld.Part1=q weld.Parent=q
  q.Parent=c
  return q
 end
 -- A collidable part of the character's own under its feet does not hold it up,
 -- and one beside its root does not push it.
 attach("Board",V(4,1,4),CFrame.new(0,-2.5,0))
 attach("Shield",V(1,4,1),CFrame.new(1.2,0,0))
 task.wait(0.5)
 assert(math.abs(root.Position.Y-3.1954)<0.01 and math.abs(root.Position.X)<0.01 and math.abs(root.Position.Z)<0.01, tostring(root.Position))
 h:MoveTo(V(10,0,0))
 assert(h.MoveToFinished:Wait())
 assert(math.abs(root.Position.Z)<0.01 and math.abs(root.Position.Y-3.1954)<0.01, tostring(root.Position))
 -- Another character's collidable part still blocks it.
 local other=game.Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"),Enum.HumanoidRigType.R15)
 other:PivotTo(CFrame.new(20,3,0))
 other.Parent=workspace
 local wall=Instance.new("Part") wall.Size=V(1,6,10) wall.CFrame=other.HumanoidRootPart.CFrame*CFrame.new(-2,0,0)
 local weld=Instance.new("WeldConstraint") weld.Part0=other.HumanoidRootPart weld.Part1=wall weld.Parent=wall
 wall.Parent=other
 task.wait(0.3)
 h:MoveTo(V(30,0,0))
 task.wait(2)
 assert(root.Position.X<18, tostring(root.Position))
"#,
    );
}

#[test]
fn controller_sensors_sense_floors_ladders_and_water() {
    test(
        r#"
        local V = Vector3.new
        local function part(props)
            local p = Instance.new(props.class or "Part")
            p.Anchored = true
            for k, v in props do
                if k ~= "class" then p[k] = v end
            end
            p.Parent = props.Parent or workspace
            return p
        end
        local floor = part({ Size = V(50, 1, 50), Position = V(0, -0.5, 0), Material = Enum.Material.Grass })
        local model = Instance.new("Model")
        model.Parent = workspace
        local root = part({ Size = V(2, 2, 1), Position = V(0, 3, 0), Parent = model })
        part({ Size = V(1, 1, 1), Position = V(0, 1, 0), Parent = model })
        -- Floor mode casts down SearchDistance studs past its part's model, on read.
        local s = Instance.new("ControllerPartSensor")
        assert(s.UpdateType == Enum.SensorUpdateType.OnRead and s.SensorMode == Enum.SensorMode.Floor)
        s.SearchDistance = 5
        s.Parent = root
        local fired = 0
        s.OnSensorOutputChanged:Connect(function() fired += 1 end)
        assert(s.SensedPart == floor and s.HitFrame.Position == V(0, 0, 0) and s.HitNormal == V(0, 1, 0))
        assert(s.SensedMaterial == Enum.Material.Grass and fired == 1)
        assert(s.SensedPart == floor and fired == 1, "unchanged outputs fire nothing")
        root.Position = V(0, 10, 0)
        assert(s.SensedPart == nil and s.SensedMaterial == Enum.Material.Air and fired == 2)
        s.SearchDistance = 12
        assert(s.SensedPart == floor and s.HitFrame.Position == V(0, 0, 0))
        -- Manual outputs change only when a script sets them.
        s.UpdateType = Enum.SensorUpdateType.Manual
        root.Position = V(0, 30, 0)
        assert(s.SensedPart == floor)
        local before = fired
        s.SensedPart = nil
        assert(s.SensedPart == nil and fired == before + 1)
        s:Sense()
        assert(s.SensedPart == nil, "30 studs up is out of reach")
        root.Position = V(0, 3, 0)
        s:Sense()
        assert(s.SensedPart == floor, "Sense senses at once")
        -- Ladder mode looks along the part's LookVector for a truss or rungs.
        local l = Instance.new("ControllerPartSensor")
        l.SensorMode, l.SearchDistance = Enum.SensorMode.Ladder, 3
        l.Parent = root
        assert(l.SensedPart == nil)
        local truss = part({ class = "TrussPart", Size = V(2, 20, 2), Position = V(0, 10, -3) })
        assert(l.SensedPart == truss and l.HitNormal == V(0, 0, 1))
        truss.Parent = nil
        local rungs = {}
        for i = 0, 4 do
            rungs[i] = part({ Size = V(2, 0.4, 0.4), Position = V(0, 0.5 + i * 1.2, -2.5) })
        end
        assert(l.SensedPart == rungs[0] and math.abs(l.HitNormal.Z - 1) < 1e-6, tostring(l.SensedPart))
        for i = 1, 4 do rungs[i].Parent = nil end
        assert(l.SensedPart == nil, "one rung is no ladder")
        -- A BuoyancySensor checks its part's box against terrain water.
        workspace.Terrain:FillBlock(CFrame.new(0, -20, 0), V(40, 20, 40), Enum.Material.Water)
        local buoy = part({ Size = V(2, 2, 2), Position = V(0, -25, 0) })
        local b = Instance.new("BuoyancySensor")
        b.Parent = buoy
        assert(b.TouchingSurface and b.FullySubmerged)
        buoy.Position = V(0, -10, 0)
        assert(b.TouchingSurface and not b.FullySubmerged)
        buoy.Position = V(0, 20, 0)
        assert(not b.TouchingSurface and not b.FullySubmerged)
        local loose = Instance.new("BuoyancySensor")
        assert(not loose.TouchingSurface, "no part, no water")
    "#,
    );
}
#[test]
fn controller_managers_move_their_root_part() {
    test(
        r#"
        local V = Vector3.new
        local function near(a, b, eps)
            return math.abs(a - b) < (eps or 1e-3)
        end
        local floor = Instance.new("Part")
        floor.Anchored, floor.Size, floor.Position = true, V(400, 1, 400), V(0, -0.5, 0)
        floor.Parent = workspace
        local function rig(at)
            local model = Instance.new("Model")
            model.Parent = workspace
            local root = Instance.new("Part")
            root.Size, root.Position = V(2, 2, 1), at
            root.Parent = model
            local m = Instance.new("ControllerManager")
            local sensor = Instance.new("ControllerPartSensor")
            sensor.SearchDistance = 6
            sensor.Parent = root
            local climb = Instance.new("ControllerPartSensor")
            climb.SensorMode, climb.SearchDistance = Enum.SensorMode.Ladder, 2
            climb.Parent = root
            local ground = Instance.new("GroundController")
            ground.GroundOffset = 3
            ground.Parent = m
            m.RootPart, m.GroundSensor, m.ClimbSensor, m.ActiveController = root, sensor, climb, ground
            m.FacingDirection = V(0, 0, -1)
            m.Parent = model
            return m, root, ground
        end
        -- A GroundController stands its root at GroundOffset over the sensed floor and
        -- walks toward MovingDirection at BaseMoveSpeed, ramped by AccelerationTime.
        local m, root, ground = rig(V(0, 5, 0))
        task.wait(1)
        assert(near(root.Position.Y, 3) and root.AssemblyLinearVelocity.Magnitude < 1e-3 and ground.Active)
        ground.AccelerationTime = 0.5
        m.MovingDirection = V(1, 0, 0)
        task.wait(0.25)
        assert(near(root.AssemblyLinearVelocity.X, 8, 0.6), root.AssemblyLinearVelocity.X)
        task.wait(0.5)
        assert(near(root.AssemblyLinearVelocity.X, 16) and near(root.Position.Y, 3))
        ground.DecelerationTime = 0
        m.MovingDirection = V(0, 0, 0)
        task.wait(0.1)
        assert(root.AssemblyLinearVelocity.Magnitude < 1e-3, "stops")
        -- It turns toward FacingDirection at BaseTurnSpeed.
        m.FacingDirection = V(1, 0, 0)
        task.wait(0.05)
        assert(root.CFrame.LookVector.X < 0.9, "turns over time")
        task.wait(1)
        assert(root.CFrame.LookVector:Dot(V(1, 0, 0)) > 0.999 and root.CFrame.UpVector.Y > 0.999)
        -- Without a floor the GroundController is not active and the body falls.
        local _, high, idle = rig(V(50, 40, 0))
        task.wait(0.1)
        assert(not idle.Active and high.AssemblyLinearVelocity.Y < -5)
        -- An AirController pushes across up within MoveMaxForce; gravity acts.
        local air = Instance.new("AirController")
        air.Parent = m
        m.ActiveController = air
        root.AssemblyLinearVelocity = V(0, 30, 0)
        task.wait(0.1)
        assert(air.Active and not ground.Active and root.Position.Y > 4)
        -- A ClimbController climbs the surface its climb sensor senses.
        local truss = Instance.new("TrussPart")
        truss.Anchored, truss.Size, truss.Position = true, V(2, 40, 2), V(-30, 20, -2.5)
        truss.Parent = workspace
        local m3, root3 = rig(V(-30, 3, 0))
        local climb = Instance.new("ClimbController")
        climb.Parent = m3
        m3.ActiveController = climb
        m3.MovingDirection = V(0, 1, 0)
        task.wait(1)
        assert(climb.Active and near(root3.Position.Y, 19, 0.1), tostring(root3.Position))
        m3.MovingDirection = V(0, 0, 0)
        task.wait(0.5)
        assert(near(root3.Position.Y, 19, 0.2), "holds on")
        -- A SwimController floats and swims at the target velocity.
        local m4, root4 = rig(V(100, 30, 0))
        local swim = Instance.new("SwimController")
        swim.Parent = m4
        m4.ActiveController = swim
        m4.MovingDirection = V(0, 0, -1)
        task.wait(1)
        assert(near(root4.Position.Y, 30, 0.05) and near(root4.Position.Z, -16, 0.1), tostring(root4.Position))
        -- A Humanoid that does not evaluate its state machine leaves its character to
        -- the manager.
        local npc = Instance.new("Model")
        npc.Parent = workspace
        local hrp = Instance.new("Part")
        hrp.Name, hrp.Size, hrp.Position = "HumanoidRootPart", V(2, 2, 1), V(0, 3, 60)
        hrp.Parent = npc
        local hum = Instance.new("Humanoid")
        hum.EvaluateStateMachine = false
        hum.Parent = npc
        local mm = Instance.new("ControllerManager")
        local s = Instance.new("ControllerPartSensor")
        s.SearchDistance = 6
        s.Parent = hrp
        local g = Instance.new("GroundController")
        g.GroundOffset = 3
        g.Parent = mm
        mm.RootPart, mm.GroundSensor, mm.ActiveController = hrp, s, g
        mm.Parent = npc
        mm.MovingDirection = V(0, 0, 1)
        task.wait(1)
        assert(g.Active and hrp.Position.Z > 73 and near(hrp.Position.Y, 3), tostring(hrp.Position))
        -- An anchored root is not moved.
        hrp.Anchored = true
        local at = hrp.Position
        task.wait(0.5)
        assert(hrp.Position == at and not g.Active)
    "#,
    );
}
#[test]
fn humanoids_climb_trusses_and_ladders_and_paths_climb_trusses() {
    test(
        r#"
 local V=Vector3.new
 local S=Enum.HumanoidStateType
 local function part(class,at,size)
  local q=Instance.new(class) q.Anchored=true q.Size=size q.Position=at q.Parent=workspace
  return q
 end
 part("Part",V(0,-0.5,0),V(400,1,400))
 part("TrussPart",V(10,10,0),V(2,20,2))
 local p=game.Players:GetPlayers()[1]
 p:LoadCharacter() p.Character:PivotTo(CFrame.new(0, 5, 0))
 local h=p.Character.Humanoid
 local root=p.Character.HumanoidRootPart
 task.wait(0.3)
 local speeds,states={},{}
 h.Climbing:Connect(function(s) table.insert(speeds,s) end)
 h.StateChanged:Connect(function(_,s) table.insert(states,s) end)

 -- Walking into a truss catches it and climbs at 70% of WalkSpeed, facing it.
 h:Move(V(1,0,0))
 task.wait(1)
 assert(h:GetState()==S.Climbing and states[1]==S.Climbing and speeds[1]==0 and math.abs(speeds[#speeds]-0.7*16)<0.6, tostring(h:GetState()))
 assert(math.abs(root.AssemblyLinearVelocity.Y-11.2)<1e-3 and root.Position.Y>6, tostring(root.Position))
 assert(root.Position.X>7.2 and root.Position.X<8.2 and root.CFrame.LookVector:Dot(V(1,0,0))>0.99)
 -- With no input it hangs still.
 h:Move(V(0,0,0))
 task.wait(0.1)
 local y=root.Position.Y
 task.wait(0.5)
 assert(h:GetState()==S.Climbing and math.abs(root.Position.Y-y)<1e-3 and speeds[#speeds]==0, tostring(root.Position))
 -- Moving away climbs down, back to the ground.
 h:Move(V(-1,0,0))
 task.wait(0.2)
 assert(root.Position.Y<y and math.abs(speeds[#speeds]+11.2)<0.6, tostring(speeds[#speeds]))
 task.wait(1)
 assert(h:GetState()==S.Running and math.abs(root.Position.Y-3.1924)<0.1, tostring(root.Position))
 h:Move(V(0,0,0))
 task.wait(0.3)

 -- Climbing to the top steps onto it.
 h:Move(V(1,0,0))
 local frames=0
 repeat task.wait() frames+=1 until (h:GetState()==S.Running and root.Position.X>9.5) or frames>300
 h:Move(V(0,0,0))
 task.wait(0.3)
 assert(h:GetState()==S.Running and math.abs(root.Position.Y-23.1924)<0.1 and math.abs(root.Position.X-10)<1, tostring(root.Position))

 -- A jump leaves the truss.
 root.CFrame=CFrame.new(7.9,8,0)*CFrame.Angles(0,-math.pi/2,0)
 h:Move(V(1,0,0))
 task.wait(0.2)
 assert(h:GetState()==S.Climbing)
 h:Move(V(0,0,0))
 local jumped=false
 h.Jumping:Connect(function() jumped=true end)
 h.Jump=true
 task.wait(0.1)
 assert(jumped and h:GetState()==S.Freefall and root.AssemblyLinearVelocity.Y>0)
 task.wait(1.5)
 assert(h:GetState()==S.Running and root.Position.Y<3.3)

 -- Disabled, the Climbing state never starts.
 h:SetStateEnabled(S.Climbing,false)
 h:Move(V(1,0,0))
 task.wait(1)
 assert(h:GetState()==S.Running and root.Position.Y<3.3, tostring(h:GetState()))
 h:SetStateEnabled(S.Climbing,true)
 h:Move(V(0,0,0))

 -- A ladder of parts with gaps between its rungs climbs; a solid wall does not.
 for i=0,9 do
  part("Part",V(0.5,0.5+i*2,30),V(1,1,4))
 end
 part("Part",V(0.5,10,-30),V(1,20,4))
 root.CFrame=CFrame.new(-3,3,30)
 h:Move(V(1,0,0))
 task.wait(1)
 assert(h:GetState()==S.Climbing and root.Position.Y>6, tostring(root.Position))
 root.CFrame=CFrame.new(-3,3,-30)
 task.wait(1)
 assert(h:GetState()==S.Running and root.Position.Y<3.3 and root.Position.X<-0.45, tostring(root.Position))
 h:Move(V(0,0,0))

 -- AgentCanClimb lets a path climb a truss up a tower's side, at the Climb cost.
 part("Part",V(80,10,0),V(10,20,10))
 part("TrussPart",V(74,10,0),V(2,20,2))
 local PFS=game:GetService("PathfindingService")
 local path=PFS:CreatePath({AgentCanClimb=true})
 path:ComputeAsync(V(60,3,0),V(80,23,0))
 assert(path.Status==Enum.PathStatus.Success)
 local labels={}
 for _,w in path:GetWaypoints() do
  table.insert(labels,w.Label)
  assert((w.Action==Enum.PathWaypointAction.Custom)==(w.Label=="Climb"))
  if w.Label=="Climb" then assert(w.Position==V(73.5,20,0.5), tostring(w.Position)) end
 end
 local text=table.concat(labels,",")
 assert(text:find("Plastic,Climb,Plastic",1,true), text)
 for _,o in {{},{AgentCanClimb=true,Costs={Climb=math.huge}}} do
  local blocked=PFS:CreatePath(o)
  blocked:ComputeAsync(V(60,3,0),V(80,23,0))
  assert(blocked.Status==Enum.PathStatus.NoPath)
 end
 -- A character following the waypoints climbs to the top.
 root.CFrame=CFrame.new(60,3,0)
 task.wait(0.2)
 for _,w in path:GetWaypoints() do
  h:MoveTo(w.Position)
  h.MoveToFinished:Wait()
 end
 assert(math.abs(root.Position.Y-23.1924)<0.1 and math.abs(root.Position.X-80)<1, tostring(root.Position))
 "#,
    );
}
#[test]
fn loose_assemblies_fall_collide_and_come_to_rest() {
    test(
        r#"
 local V=Vector3.new
 local function part(at,size,anchored,parent)
  local q=Instance.new("Part") q.Anchored=anchored q.Size=size q.Position=at q.Parent=parent or workspace
  return q
 end
 local function near(a,b,d) return (a-b).Magnitude<(d or 0.05) end
 part(V(0,-0.5,0),V(200,1,200),true)

 -- A loose part falls under gravity and comes to rest on the floor.
 local box=part(V(0,20,0),V(2,2,2),false)
 task.wait(0.2)
 assert(box.Position.Y<19 and box.AssemblyLinearVelocity.Y<-30, tostring(box.AssemblyLinearVelocity))
 assert(workspace:GetNumAwakeParts()==1)
 task.wait(5)
 assert(math.abs(box.Position.Y-1)<0.05 and box.AssemblyLinearVelocity==V(0,0,0), tostring(box.Position))
 assert(workspace:GetNumAwakeParts()==0 and math.abs(box.AssemblyMass-5.6)<1e-4, box.AssemblyMass)

 -- A second box lands on the first, and a welded pair falls as one body.
 local top=part(box.Position+V(0,6,0),V(2,2,2),false)
 local a=part(V(20,10,0),V(2,2,2),false)
 local b=part(V(23,10,0),V(4,1,1),false)
 local weld=Instance.new("WeldConstraint") weld.Part0=a weld.Part1=b weld.Parent=a
 task.wait(0.1)
 assert(math.abs(a.AssemblyMass-(5.6+2.8))<1e-3, a.AssemblyMass)
 assert(near(a.AssemblyCenterOfMass,(a.Position*5.6+b.Position*2.8)/8.4,1e-3))
 task.wait(4)
 assert(math.abs(top.Position.Y-3)<0.1 and near(top.Position*V(1,0,1),box.Position*V(1,0,1),0.5), tostring(top.Position))
 local offset=a.CFrame:ToObjectSpace(b.CFrame)
 assert(near(offset.Position,V(3,0,0),1e-3) and a.Position.Y<5, tostring(a.Position))

 -- A part welded to an anchored part is grounded and stays; unanchoring lets both fall.
 local anchor=part(V(-20,30,0),V(2,2,2),true)
 local hung=part(V(-20,27,0),V(2,4,2),false)
 local w2=Instance.new("WeldConstraint") w2.Part0=anchor w2.Part1=hung w2.Parent=anchor
 task.wait(0.5)
 assert(hung.Position==V(-20,27,0) and hung:IsGrounded())
 anchor.Anchored=false
 task.wait(0.3)
 assert(hung.Position.Y<26 and near(anchor.CFrame:ToObjectSpace(hung.CFrame).Position,V(0,-3,0),1e-3))

 -- Velocities and impulses move bodies, by their true mass.
 workspace.Gravity=0
 local puck=part(V(0,50,40),V(2,1,2),false)
 task.wait()
 puck.AssemblyLinearVelocity=V(10,0,0)
 task.wait(0.5)
 assert(math.abs(puck.Position.X-5)<0.3 and puck.Position.Y==50, tostring(puck.Position))
 puck:ApplyImpulse(V(0,0,puck.AssemblyMass*4))
 task.wait()
 assert(near(puck.AssemblyLinearVelocity,V(10,0,4),1e-3), tostring(puck.AssemblyLinearVelocity))
 task.wait(0.5)
 assert(puck.Position.Z>41.5)
 puck.AssemblyAngularVelocity=V(0,2,0)
 task.wait(0.5)
 assert(math.abs(puck.Orientation.Y)>40, tostring(puck.Orientation))
 workspace.Gravity=196.2

 -- CanCollide off or a group that does not collide falls through the floor.
 local PS=game:GetService("PhysicsService")
 PS:RegisterCollisionGroup("Ghosts")
 PS:CollisionGroupSetCollidable("Ghosts","Default",false)
 local ghost=part(V(40,5,0),V(2,2,2),false) ghost.CollisionGroup="Ghosts"
 local mist=part(V(44,5,0),V(2,2,2),false) mist.CanCollide=false
 -- Far enough down, parts leave the Workspace with the models they empty.
 local model=Instance.new("Model") model.Parent=workspace
 local lost=part(V(48,5,0),V(2,2,2),false,model) lost.CanCollide=false
 task.wait(1)
 assert(ghost.Position.Y<-10 and mist.Position.Y<-10)
 task.wait(2)
 assert(lost.Parent==nil and model.Parent==nil and ghost.Parent==nil)

 -- A client sees where a body lands.
 local seen=headless.client(game.Players:GetPlayers()[1],"task.wait() return workspace:FindFirstChild('Crate') and workspace.Crate.Position")
 local crate=part(V(60,8,0),V(2,2,2),false) crate.Name="Crate"
 task.wait(4)
 seen=headless.client(game.Players:GetPlayers()[1],"task.wait() return workspace.Crate.Position")
 assert(near(seen,crate.Position,1e-3) and math.abs(crate.Position.Y-1)<0.05, tostring(seen))
 "#,
    );
}
#[test]
fn characters_and_loose_bodies_push_each_other() {
    test(
        r#"
 local V=Vector3.new
 local function part(at,size,density)
  local q=Instance.new("Part") q.Size=size q.Position=at
  if density then q.CustomPhysicalProperties=PhysicalProperties.new(density,0.3,0.5) end
  q.Parent=workspace
  return q
 end
 local floor=part(V(0,-0.5,0),V(400,1,400)) floor.Anchored=true
 local p=game.Players:GetPlayers()[1]
 p:LoadCharacter()
 local h=p.Character.Humanoid
 local root=p.Character.HumanoidRootPart
 root.CFrame=CFrame.new(0,3,0)
 task.wait(0.5)

 -- A low crate is stepped over and stays where it is, as in Studio.
 local low=part(V(6,1,0),V(2,2,2))
 task.wait(0.5)
 h:Move(V(1,0,0))
 task.wait(1)
 assert((low.Position-V(6,1,0)).Magnitude<0.05 and root.Position.X>12, tostring(low.Position).." "..tostring(root.Position))
 low:Destroy()
 h:Move(V(0,0,0))
 root.CFrame=CFrame.new(0,3.2,0)
 -- Walking into a light crate too tall to step over pushes it along.
 local crate=part(V(6,2,0),V(4,4,4))
 task.wait(0.5)
 h:Move(V(1,0,0))
 task.wait(2)
 assert(crate.Position.X>20 and root.Position.X>18 and root.Position.X<crate.Position.X, tostring(crate.Position).." "..tostring(root.Position))
 -- A crate far heavier than the character stops it.
 h:Move(V(0,0,0))
 task.wait(1)
 local heavy=part(root.Position+V(0,1,-8),V(6,6,6),100)
 task.wait(0.5)
 local start=heavy.Position
 h:Move(V(0,0,-1))
 task.wait(2)
 assert((heavy.Position-start).Magnitude<0.5 and root.Position.Z>heavy.Position.Z+3.45, tostring(heavy.Position).." "..tostring(root.Position))

 -- A heavy ball thrown at a standing character knocks it back and slows down.
 h:Move(V(0,0,0))
 root.CFrame=CFrame.new(0,3,60)
 task.wait(1)
 local ball=part(V(0,2,50),V(3,3,3),10) ball.Shape=Enum.PartType.Ball
 task.wait()
 ball.AssemblyLinearVelocity=V(0,0,60)
 task.wait(0.15)
 assert(root.AssemblyLinearVelocity.Z>20 and ball.AssemblyLinearVelocity.Z<55, tostring(root.AssemblyLinearVelocity).." "..tostring(ball.AssemblyLinearVelocity))
 task.wait(1)
 assert(root.Position.Z>65, tostring(root.Position))
 -- A small, light part that hits its chest barely moves it, and bounces off.
 ball:Destroy()
 root.CFrame=CFrame.new(-100,3,0)
 task.wait(1)
 local before=root.Position
 local pebble=part(before+V(0,0.5,-3),V(1,1,1),0.1)
 task.wait()
 pebble.AssemblyLinearVelocity=V(0,0,30)
 task.wait(0.1)
 assert(pebble.AssemblyLinearVelocity.Z<0, tostring(pebble.AssemblyLinearVelocity))
 task.wait(0.5)
 assert(math.abs(root.Position.Z-before.Z)<0.2, tostring(root.Position))

 -- A character standing on one end of a seesaw weighs it down.
 pebble:Destroy()
 local pivot=part(V(80,3,0),V(1,1,1)) pivot.Anchored=true pivot.CanCollide=false
 local plank=part(V(80,3,0),V(16,1,4))
 local function axle(p)
  local a=Instance.new("Attachment") a.Axis=V(0,0,1) a.SecondaryAxis=V(1,0,0) a.Parent=p
  return a
 end
 local hinge=Instance.new("HingeConstraint") hinge.Attachment0=axle(pivot) hinge.Attachment1=axle(plank) hinge.Parent=plank
 task.wait(1)
 assert(math.abs(plank.Orientation.Z)<0.5, tostring(plank.Orientation))
 root.CFrame=CFrame.new(86,6.5,0)
 task.wait(1)
 assert(plank.Orientation.Z<-10, tostring(plank.Orientation))
 "#,
    );
}
#[test]
fn characters_push_each_other_by_their_masses() {
    test(
        r#"
 local V=Vector3.new
 local floor=Instance.new("Part") floor.Anchored=true floor.Size=V(400,1,400) floor.Position=V(0,-0.5,0) floor.Parent=workspace
 local a,b=game.Players:GetPlayers()[1],headless.join(12)
 a:LoadCharacter() b:LoadCharacter()
 local ha,ra,rb=a.Character.Humanoid,a.Character.HumanoidRootPart,b.Character.HumanoidRootPart
 task.wait(0.5)
 -- Characters that overlap move apart.
 assert((ra.Position-rb.Position).Magnitude>0.95, tostring(ra.Position).." "..tostring(rb.Position))
 -- They spawn high up, and land apart.
 task.wait(1.5)
 -- Bodies whose heads collide push level; without, one leans up on the other.
 a.Character.Head.CanCollide=true b.Character.Head.CanCollide=true
 local function place(x,z) a.Character:PivotTo(CFrame.new(0,ra.Position.Y,0)) b.Character:PivotTo(CFrame.new(x,rb.Position.Y,z or 0)) end
 place(10)
 task.wait()
 -- Walking into a character of the same mass pushes it along at half speed.
 ha:Move(V(1,0,0))
 task.wait(2)
 local gap=rb.Position.X-ra.Position.X
 assert(math.abs(gap-1.5)<0.05 and rb.Position.X>16 and math.abs(rb.Position.Z)<0.1, tostring(ra.Position).." "..tostring(rb.Position))
 -- Studio showed 5.7 to 8.1, by the frame in which they met.
 assert(rb.AssemblyLinearVelocity.X>5.5 and rb.AssemblyLinearVelocity.X<8.5, tostring(rb.AssemblyLinearVelocity))
 -- An anchored character stops it.
 rb.Anchored=true
 local held=rb.Position
 task.wait(1)
 assert(rb.Position==held and math.abs(rb.Position.X-ra.Position.X-1.5)<0.05, tostring(ra.Position))
 rb.Anchored=false
 -- A heavier one moves more slowly.
 ha:Move(V(0,0,0))
 for _,q in b.Character:GetDescendants() do
  if q:IsA("BasePart") then q.CustomPhysicalProperties=PhysicalProperties.new(7,0.3,0.5) end
 end
 task.wait(1)
 place(10)
 task.wait()
 ha:Move(V(1,0,0))
 task.wait(2)
 -- At ten times the weight, Studio showed 0.6 studs a second.
 assert(rb.Position.X>10.5 and rb.Position.X<11.5, tostring(rb.Position))
 -- A wall stops both.
 ha:Move(V(0,0,0))
 task.wait(1)
 place(10)
 local wall=Instance.new("Part") wall.Anchored=true wall.Size=V(1,10,20) wall.Position=V(12,5,0) wall.Parent=workspace
 task.wait()
 ha:Move(V(1,0,0))
 task.wait(3)
 assert(math.abs(rb.Position.X-10.5)<0.05 and math.abs(rb.Position.X-ra.Position.X-1.5)<0.05, tostring(ra.Position).." "..tostring(rb.Position))
 wall:Destroy()
 -- Characters whose collision groups do not collide pass through each other.
 ha:Move(V(0,0,0))
 task.wait(1)
 local physics=game:GetService("PhysicsService")
 physics:RegisterCollisionGroup("Ghosts")
 physics:CollisionGroupSetCollidable("Ghosts","Ghosts",false)
 ra.CollisionGroup="Ghosts" rb.CollisionGroup="Ghosts"
 place(5)
 task.wait()
 ha:Move(V(1,0,0))
 task.wait(1)
 assert(ra.Position.X>10 and math.abs(rb.Position.X-5)<0.05, tostring(ra.Position).." "..tostring(rb.Position))
 "#,
    );
}
#[test]
fn characters_turn_each_other_and_slip_past() {
    test(
        r#"
 local V=Vector3.new
 local floor=Instance.new("Part") floor.Anchored=true floor.Size=V(400,4,400) floor.Position=V(0,-2,0) floor.Parent=workspace
 local function npc(x,z,rig,speed)
  local m=game.Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"),rig)
  m:PivotTo(CFrame.new(x,3.2,z)) m.Parent=workspace m.Humanoid.WalkSpeed=speed or 16
  return {h=m.Humanoid,r=m.HumanoidRootPart}
 end
 local R6,R15=Enum.HumanoidRigType.R6,Enum.HumanoidRigType.R15
 -- Two that meet off their middles, and one that walks into a standing one: where the first
 -- is after 180 frames, as in Studio.
 local cases={
  {rig=R6,z=1,speed=16,at=37.7,meet=true},{rig=R6,z=1,speed=8,at=15.2,meet=true},{rig=R6,z=1.5,speed=16,at=39.5,meet=true},
  {rig=R15,z=1.5,speed=8,at=15.7,meet=true},{rig=R15,z=1.5,speed=16,at=39.9,meet=true},
  {rig=R6,z=1,speed=16,at=39.5},{rig=R15,z=1,speed=16,at=39.3},
 }
 for i,c in cases do
  c.y=i*30-120
  c.a,c.b=npc(-6,c.y,c.rig,c.speed),npc(if c.meet then 6 else 0,c.y+c.z,c.rig,c.speed)
 end
 -- Straight on, R15 bodies climb each other and R6 ones stay where they are.
 local up,held=npc(-6,120,R15),npc(-6,150,R6)
 local up2,held2=npc(6,120,R15),npc(6,150,R6)
 task.wait(1.5)
 for _,c in cases do c.a.h:Move(V(1,0,0)) if c.meet then c.b.h:Move(V(-1,0,0)) end end
 for _,c in {up,held} do c.h:Move(V(1,0,0)) end for _,c in {up2,held2} do c.h:Move(V(-1,0,0)) end
 local turned=0
 for _=1,180 do
  task.wait()
  for _,c in cases do turned=math.max(turned,math.deg(math.acos(math.clamp(c.a.r.CFrame.LookVector.X,-1,1)))*(if c.a.r.Position.X>-3 and c.a.r.Position.X<3 then 1 else 0)) end
 end
 for i,c in cases do assert(math.abs(c.a.r.Position.X-c.at)<1.5,i.." "..tostring(c.a.r.Position)) end
 assert(turned>20 and turned<60,"turned "..turned)
 assert(up.r.Position.Y>25 and math.abs(held.r.Position.Y-3)<0.1 and math.abs(held.r.Position.X)<1,tostring(up.r.Position).." "..tostring(held.r.Position))
 "#,
    );
}
#[test]
fn hinges_sliders_ropes_rods_and_springs_join_bodies() {
    test(
        r#"
 local V=Vector3.new
 local function part(at,size,anchored)
  local q=Instance.new("Part") q.Anchored=anchored q.Size=size q.Position=at q.Parent=workspace
  return q
 end
 local function attach(p,pos,axis,secondary)
  local a=Instance.new("Attachment") a.Position=pos or V(0,0,0)
  if axis then a.Axis=axis a.SecondaryAxis=secondary end
  a.Parent=p
  return a
 end
 local function join(class,a,b,props)
  local c=Instance.new(class) c.Attachment0=a c.Attachment1=b
  for k,v in props or {} do c[k]=v end
  c.Parent=a.Parent
  return c
 end
 local up,out=V(0,1,0),V(1,0,0)

 -- A door hangs on a hinge from an anchored post; a motor turns it at its velocity.
 local post=part(V(0,5,0),V(1,10,1),true)
 local door=part(V(3.5,5,0),V(4,8,0.5),false)
 local hinge=join("HingeConstraint",attach(post,V(1,0,0),up,out),attach(door,V(-2.5,0,0),up,out))
 local free=Instance.new("HingeConstraint")
 assert(hinge.Active and not free.Active and free.CurrentAngle==0 and hinge.CurrentAngle==0)
 task.wait(0.5)
 assert(math.abs(door.Position.Y-5)<0.01 and math.abs(hinge.CurrentAngle)<0.5, tostring(door.Position))
 hinge.ActuatorType=Enum.ActuatorType.Motor hinge.AngularVelocity=1 hinge.MotorMaxTorque=math.huge
 task.wait(0.1)
 local before=hinge.CurrentAngle
 task.wait(0.5)
 assert(math.abs(hinge.CurrentAngle-before-math.deg(0.5))<1, hinge.CurrentAngle-before)
 assert(math.abs(door.AssemblyAngularVelocity.Y-1)<0.01 and door.Position.Z<0)
 -- A servo turns to its target angle at its speed, and limits stop a free swing.
 hinge.ActuatorType=Enum.ActuatorType.Servo hinge.TargetAngle=-45 hinge.AngularSpeed=2 hinge.ServoMaxTorque=math.huge
 task.wait(2)
 assert(math.abs(hinge.CurrentAngle+45)<0.5, hinge.CurrentAngle)
 hinge.ActuatorType=Enum.ActuatorType.None hinge.LimitsEnabled=true hinge.LowerAngle=-10 hinge.UpperAngle=10
 door:ApplyAngularImpulse(V(0,1000,0))
 task.wait(1)
 assert(math.abs(hinge.CurrentAngle-10.87)<0.05, hinge.CurrentAngle)
 -- Disabled, the constraint lets go.
 hinge.Enabled=false
 task.wait(0.3)
 assert(not hinge.Active and door.Position.Y<4)

 -- A prismatic servo slides to its target position at its speed.
 local base=part(V(0,30,40),V(2,1,2),true)
 local slider=part(V(0,30,44),V(1,1,1),false)
 local axis,side=V(0,0,1),V(0,1,0)
 local prism=join("PrismaticConstraint",attach(base,nil,axis,side),attach(slider,nil,axis,side),{
  ActuatorType=Enum.ActuatorType.Servo,TargetPosition=8,Speed=4,ServoMaxForce=math.huge,LimitsEnabled=false})
 assert(prism.CurrentPosition==4)
 task.wait(0.6)
 assert(prism.CurrentPosition>5 and prism.CurrentPosition<7.5, prism.CurrentPosition)
 task.wait(1.5)
 assert(math.abs(prism.CurrentPosition-8)<0.05 and math.abs(slider.Position.Y-30)<0.01, prism.CurrentPosition)

 -- A rope swings a bob at its length; a rod keeps two falling bodies at its length.
 local hook=part(V(20,20,0),V(1,1,1),true)
 local bob=part(V(25,20,0),V(1,1,1),false)
 local rope=join("RopeConstraint",attach(hook),attach(bob),{Length=5})
 local a=part(V(30,20,0),V(1,1,1),false)
 local b=part(V(30,20,6),V(1,1,1),false)
 local rod=join("RodConstraint",attach(a),attach(b),{Length=6})
 task.wait(0.6)
 assert(math.abs(rope.CurrentDistance-5.05)<0.02 and bob.Position.X<20 and bob.Position.Y>14.9, tostring(bob.Position))
 assert(math.abs(rod.CurrentDistance-6)<0.05 and a.Position.Y<18, rod.CurrentDistance)

 -- A ball socket keeps its attachments together while the body swings, within its
 -- limit; friction slows the swing.
 local function socket(x,props)
  local pin=part(V(x,20,0),V(1,1,1),true)
  local arm=part(V(x+3,20,0),V(4,1,1),false)
  local s0,s1=attach(pin,V(1,0,0)),attach(arm,V(-2,0,0))
  join("BallSocketConstraint",s0,s1,props)
  return arm,s0,s1
 end
 local arm,s0,s1=socket(50)
 local limited,l0,l1=socket(60,{LimitsEnabled=true,UpperAngle=30})
 local stiff=socket(70,{MaxFrictionTorque=1e6})
 assert(Instance.new("BallSocketConstraint").MaxFrictionTorque==0)
 task.wait(0.5)
 assert((s0.WorldPosition-s1.WorldPosition).Magnitude<0.05 and arm.Position.Y<19.4, tostring(arm.Position))
 local swing=math.deg(math.acos(l0.WorldCFrame.RightVector:Dot(l1.WorldCFrame.RightVector)))
 assert(math.abs(swing-30.87)<0.3, swing)
 assert(stiff.Position.Y>19.5, tostring(stiff.Position))

 -- A winch reels a rope toward its target at its speed.
 local reel=part(V(80,20,0),V(1,1,1),true)
 local load=part(V(80,10,0),V(1,1,1),false)
 local winch=join("RopeConstraint",attach(reel),attach(load),{Length=10,WinchEnabled=true,WinchTarget=4,WinchSpeed=2,WinchResponsiveness=45,WinchForce=math.huge})
 task.wait(1)
 assert(math.abs(winch.CurrentDistance-8)<0.1, winch.CurrentDistance)
 task.wait(5.5)
 assert(math.abs(winch.CurrentDistance-4)<0.02, winch.CurrentDistance)

 -- A spring settles where its stiffness carries the weight.
 local top=part(V(40,20,0),V(1,1,1),true)
 local weight=part(V(40,15,0),V(1,1,1),false)
 local spring=join("SpringConstraint",attach(top),attach(weight),{FreeLength=5,Stiffness=200,Damping=20})
 task.wait(3)
 local stretch=weight.AssemblyMass*workspace.Gravity/200
 assert(math.abs(spring.CurrentLength-5-stretch)<0.02, spring.CurrentLength)

 -- One whose ends all but meet pushes nothing, and its parts fall together.
 for i,gap in {0,0.05,0.2} do
  local a,b=part(V(60,60,i*10),V(1,1,1),false),part(V(60+gap,60,i*10),V(1,1,1),false)
  a.CanCollide,b.CanCollide=false,false
  join("SpringConstraint",attach(a),attach(b),{FreeLength=4,Stiffness=100,Damping=1})
  task.wait(0.3)
  assert(a.Position.Y<55 and math.abs(a.Position.Y-b.Position.Y)<0.01, a.Position.Y)
  local apart=b.Position.X-a.Position.X
  assert(if gap<0.1 then math.abs(apart-gap)<0.001 else apart>1, apart)
 end
 "#,
    );
}
#[test]
fn movers_push_drive_and_align_bodies() {
    test(
        r#"
 local V=Vector3.new
 local function part(at,size,anchored)
  local q=Instance.new("Part") q.Anchored=anchored==true q.Size=size or V(2,2,2) q.Position=at q.Parent=workspace
  return q
 end
 local function mover(class,p,props)
  local a=p:FindFirstChildOfClass("Attachment") or Instance.new("Attachment",p)
  local c=Instance.new(class) c.Attachment0=a
  for k,v in props do c[k]=v end
  c.Parent=p
  return c
 end
 local function near(a,b,d) return math.abs(a-b)<(d or 0.01) end
 local OneP,OneO=Enum.PositionAlignmentMode.OneAttachment,Enum.OrientationAlignmentMode.OneAttachment
 local World=Enum.ActuatorRelativeTo.World
 -- Held in place by a rigid AlignPosition, for the spinning movers.
 local function held(at)
  local p=part(at)
  mover("AlignPosition",p,{Mode=OneP,Position=at,RigidityEnabled=true})
  return p
 end

 -- A VectorForce at the center of mass carries the weight; one too weak does not.
 local float=part(V(0,10,0))
 local lift=mover("VectorForce",float,{RelativeTo=World,ApplyAtCenterOfMass=true,Force=V(0,float.AssemblyMass*workspace.Gravity,0)})
 assert(lift.Active)
 -- A Torque spins a held cube by its inertia, m(a^2+b^2)/12.
 local spun=held(V(10,10,0))
 mover("Torque",spun,{RelativeTo=World,Torque=V(0,50,0)})
 -- LinearVelocity holds its velocity against gravity, unless its force is too small.
 local runner=part(V(20,10,0))
 mover("LinearVelocity",runner,{VectorVelocity=V(5,0,0),ForceLimitsEnabled=false})
 local weak=part(V(30,10,0))
 mover("LinearVelocity",weak,{VectorVelocity=V(0,0,0),MaxForce=1})
 -- In Line mode only the line's axis is driven.
 local rail=part(V(40,10,0))
 mover("LinearVelocity",rail,{VelocityConstraintMode=Enum.VelocityConstraintMode.Line,LineDirection=V(0,0,1),LineVelocity=3,ForceLimitsEnabled=false})
 -- AngularVelocity turns a held part at its rate.
 local wheel=held(V(50,10,0))
 mover("AngularVelocity",wheel,{AngularVelocity=V(0,2,0),MaxTorque=math.huge})
 -- AlignPosition reaches its target, no faster than MaxVelocity.
 local seek=part(V(60,10,0))
 mover("AlignPosition",seek,{Mode=OneP,Position=V(60,20,5),MaxForce=math.huge,Responsiveness=20})
 local slow=part(V(70,10,0))
 mover("AlignPosition",slow,{Mode=OneP,Position=V(70,30,0),MaxForce=math.huge,MaxVelocity=2,Responsiveness=20})
 -- AlignOrientation turns a held part to its CFrame, or to Attachment1's.
 local turn=held(V(80,10,0))
 mover("AlignOrientation",turn,{Mode=OneO,CFrame=CFrame.Angles(0,math.rad(90),0),MaxTorque=math.huge,Responsiveness=20})
 local follow=held(V(90,10,0))
 local guide=part(V(90,20,0),nil,true) guide.CFrame=CFrame.new(90,20,0)*CFrame.Angles(math.rad(30),0,0)
 local both=mover("AlignOrientation",follow,{MaxTorque=math.huge,Responsiveness=20})
 assert(not both.Active)
 both.Attachment1=Instance.new("Attachment",guide)
 assert(both.Active)

 task.wait(1)
 assert(near(float.Position.Y,10) and float.AssemblyLinearVelocity.Magnitude<0.01, tostring(float.Position))
 assert(near(spun.AssemblyAngularVelocity.Y,0.975*50/(spun.AssemblyMass*8/12),0.05), tostring(spun.AssemblyAngularVelocity))
 assert(near(runner.AssemblyLinearVelocity.X,5) and near(runner.Position.Y,10) and near(runner.Position.X,25,0.1), tostring(runner.Position))
 assert(weak.Position.Y<5)
 assert(near(rail.AssemblyLinearVelocity.Z,3) and rail.Position.Y<5 and near(rail.Position.Z,3,0.1), tostring(rail.Position))
 assert(near(wheel.AssemblyAngularVelocity.Y,2) and near(wheel.Orientation.Y,math.deg(2),1), tostring(wheel.Orientation))
 assert((seek.Position-V(60,20,5)).Magnitude<0.02, tostring(seek.Position))
 assert(slow.Position.Y>11.5 and slow.Position.Y<12.5, tostring(slow.Position))
 assert(near(turn.Orientation.Y,90,0.1) and near(turn.Position.Y,10), tostring(turn.Orientation))
 assert(follow.CFrame.Rotation:FuzzyEq(guide.CFrame.Rotation,1e-3), tostring(follow.Orientation))
 "#,
    );
}
#[test]
fn weld_constraints_are_active_in_the_world() {
    test(
        r#"
 local a, b = Instance.new("Part"), Instance.new("Part")
 local w = Instance.new("WeldConstraint")
 assert(w.Active == false)
 w.Part0, w.Part1, w.Parent = a, b, a
 assert(w.Active == false)
 -- Active once the weld and both its parts are in Workspace and it is enabled.
 a.Parent = workspace
 assert(w.Active == false)
 b.Parent = workspace
 assert(w.Active == true)
 w.Enabled = false
 assert(w.Active == false)
 w.Enabled = true
 w.Part1 = a
 assert(w.Active == false)
 w.Part1 = b
 local model = Instance.new("WorldModel")
 model.Parent = workspace
 b.Parent = model
 assert(w.Active == false)
 b.Parent = workspace
 assert(w.Active == true)
 local ok, err = pcall(function() w.Active = false end)
 assert(not ok and err:find("read only"), err)
 "#,
    );
}
#[test]
fn cylindrical_and_universal_constraints_join_bodies() {
    test(
        r#"
 local V=Vector3.new
 local function part(pos, size, anchored)
  local p=Instance.new("Part") p.Size=size p.Position=pos p.Anchored=anchored p.Parent=workspace
  return p
 end
 local function att(p, cf)
  local a=Instance.new("Attachment") a.CFrame=cf a.Parent=p
  return a
 end
 -- A cylinder slides along Attachment0's X axis and turns about its Y axis, at an
 -- InclinationAngle of 90, each axis with its own actuator.
 local base=part(V(-3,20,0), V(0.2,0.2,0.2), true)
 local wheel=part(V(0,20,0), V(2,2,2), false)
 local c=Instance.new("CylindricalConstraint")
 c.Attachment0=att(base, CFrame.new(3,0,0)) c.Attachment1=att(wheel, CFrame.identity)
 c.InclinationAngle=90
 c.ActuatorType=Enum.ActuatorType.Servo c.TargetPosition=3 c.Speed=10 c.ServoMaxForce=1e6
 c.AngularActuatorType=Enum.ActuatorType.Motor c.AngularVelocity=2 c.MotorMaxTorque=1e6
 c.Parent=base
 assert((c.WorldRotationAxis-V(0,1,0)).Magnitude<1e-6, tostring(c.WorldRotationAxis))
 task.wait(2)
 -- It hangs on the axis against gravity, at the servo's target, spinning about Y.
 assert((wheel.Position-V(3,20,0)).Magnitude<0.05, tostring(wheel.Position))
 assert(math.abs(c.CurrentPosition-3)<0.05 and math.abs(wheel.AssemblyAngularVelocity.Y-2)<0.05, tostring(wheel.AssemblyAngularVelocity))
 -- Limits stop the slide; an angular servo turns to its target.
 c.LimitsEnabled=true c.LowerLimit=-1 c.UpperLimit=1
 c.AngularActuatorType=Enum.ActuatorType.Servo c.TargetAngle=45 c.AngularSpeed=5 c.ServoMaxTorque=1e6
 task.wait(3)
 assert(c.CurrentPosition<1.1 and c.CurrentPosition>0.9, c.CurrentPosition)
 assert(math.abs(c.CurrentAngle-45)<1, c.CurrentAngle)
 local look=wheel.CFrame.RightVector
 assert(math.abs(math.deg(math.atan2(-look.Z, look.X))-45)<1, tostring(look))
 -- Unpowered with no inclination, the wheel slides freely along X and turns about it.
 local base2=part(V(7,20,0), V(0.2,0.2,0.2), true)
 local free=part(V(10,20,0), V(2,2,2), false)
 local c2=Instance.new("CylindricalConstraint")
 c2.Attachment0=att(base2, CFrame.new(3,0,0)) c2.Attachment1=att(free, CFrame.identity) c2.Parent=base2
 task.wait(0.05)
 free:ApplyImpulse(V(free.AssemblyMass*4, 0, free.AssemblyMass*4))
 free:ApplyAngularImpulse(V(1,0,0))
 task.wait(0.5)
 assert(free.Position.X>11 and math.abs(free.Position.Z)<0.05 and math.abs(free.Position.Y-20)<0.05, tostring(free.Position))
 assert(math.abs(free.AssemblyAngularVelocity.X)>0.1 and math.abs(c2.CurrentAngle)>1, c2.CurrentAngle)
 -- A universal joint lets a shaft swing down but not twist, keeping the secondary
 -- axes perpendicular.
 local hub=part(V(40,20,0), V(0.2,0.2,0.2), true)
 local shaft=part(V(43.2,20,0), V(6,1,1), false)
 local u=Instance.new("UniversalConstraint")
 u.Attachment0=att(hub, CFrame.identity)
 u.Attachment1=att(shaft, CFrame.new(-3.2,0,0)*CFrame.Angles(math.pi/2,0,0))
 u.Parent=hub
 task.wait(0.05)
 shaft:ApplyAngularImpulse(V(2,0,0))
 task.wait(0.25)
 local y0, y1 = u.Attachment0.WorldCFrame.UpVector, u.Attachment1.WorldCFrame.UpVector
 assert(math.abs(y0:Dot(y1))<0.02 and shaft.Position.Y<19.5, tostring(shaft.Position))
 -- Roblox lets it move off a little within each step: up to 0.045 studs on such an arm.
 assert((u.Attachment0.WorldPosition-u.Attachment1.WorldPosition).Magnitude<0.05)
 local twist=shaft.AssemblyAngularVelocity:Dot(y0:Cross(y1))
 assert(math.abs(twist)<0.05, twist)
 -- With limits on, the shaft stops within MaxAngle of the hub's X axis.
 u.LimitsEnabled=true u.MaxAngle=20
 shaft.CFrame=CFrame.new(43.2,20,0) shaft.AssemblyLinearVelocity=Vector3.zero shaft.AssemblyAngularVelocity=Vector3.zero
 task.wait(2)
 local tilt=math.deg(math.acos(math.clamp(u.Attachment1.WorldCFrame.RightVector:Dot(V(1,0,0)),-1,1)))
 assert(tilt<22 and tilt>15, tilt)
 "#,
    );
}
#[test]
fn physical_animation_constraints_drive_bodies_toward_their_transform() {
    test(
        r#"
 local V=Vector3.new
 local function part(at,size,anchored)
  local q=Instance.new("Part") q.Anchored=anchored q.Size=size q.Position=at q.Parent=workspace
  return q
 end
 local function near(a,b,d) return (a-b).Magnitude<(d or 0.05) end
 part(V(0,-0.5,0),V(200,1,200),true)
 local post=part(V(0,20,0),V(1,1,1),true)
 local arm=part(V(0,17,0),V(1,4,1),false)
 local a0=Instance.new("Attachment") a0.Parent=post
 local a1=Instance.new("Attachment") a1.Position=V(0,2,0) a1.Parent=arm
 local c=Instance.new("AnimationConstraint") c.Attachment0=a0 c.Attachment1=a1
 c.Transform=CFrame.new(0,-1,0)
 c.Parent=post
 assert(not c.IsKinematic)

 -- Attachment1 holds Attachment0's frame times Transform against gravity, and follows it.
 task.wait(0.5)
 assert(not arm:IsGrounded() and near(a1.WorldPosition,V(0,19,0),0.01), tostring(a1.WorldPosition))
 c.Transform=CFrame.new(2,-1,0)*CFrame.Angles(0,0,math.rad(45))
 task.wait(0.5)
 assert(near(a1.WorldPosition,V(2,19,0),0.01) and math.abs(arm.Orientation.Z-45)<0.5, tostring(a1.WorldPosition).." "..tostring(arm.Orientation))
 -- A softer Strength, its natural frequency over 60 Hz, lags behind and sags.
 c.LinearStrength=0.05
 task.wait(0.5)
 c.Transform=CFrame.new(-2,-1,0)
 task.wait(1/30)
 assert((a1.WorldPosition-V(-2,19,0)).Magnitude>2, tostring(a1.WorldPosition))
 task.wait(1)
 assert(near(a1.WorldPosition*V(1,0,1),V(-2,0,0),0.1) and math.abs(a1.WorldPosition.Y-(19-196.2/(2*math.pi*3)^2))<0.1, tostring(a1.WorldPosition))
 -- A Strength of 0 applies nothing, and a MaxForce below the part's weight cannot hold it.
 c.LinearStrength=0
 task.wait(1)
 assert(a1.WorldPosition.Y<8, tostring(a1.WorldPosition))
 c.LinearStrength=1
 task.wait(1)
 assert(near(a1.WorldPosition,V(-2,19,0),0.05), tostring(a1.WorldPosition))
 c.MaxForce=arm.AssemblyMass*workspace.Gravity*0.5
 task.wait(0.5)
 assert(a1.WorldPosition.Y<15, tostring(a1.WorldPosition))
 -- A kinematic one holds the part rigidly instead, grounding it.
 c.MaxForce=10000
 task.wait(1)
 c.IsKinematic=true
 task.wait(0.5)
 assert(arm:IsGrounded() and near(a1.WorldPosition,V(-2,19,0),0.01), tostring(a1.WorldPosition))
 "#,
    );
}
#[test]
fn plane_and_torsion_spring_constraints_and_line_forces() {
    test(
        r#"
 local V=Vector3.new
 local function part(pos, size, anchored)
  local p=Instance.new("Part") p.Size=size p.Position=pos p.Anchored=anchored p.Parent=workspace
  return p
 end
 local function att(p, cf) local a=Instance.new("Attachment") a.CFrame=cf a.Parent=p return a end
 -- A plane through Attachment0 normal to its X axis, here level, holds a puck up
 -- against gravity while it slides freely in the plane.
 local base=part(V(0,30,0), V(0.2,0.2,0.2), true)
 local puck=part(V(0,20,0), V(2,2,2), false)
 local pc=Instance.new("PlaneConstraint")
 pc.Attachment0=att(base, CFrame.new(0,-10,0)*CFrame.Angles(0,0,math.pi/2))
 pc.Attachment1=att(puck, CFrame.identity) pc.Parent=base
 task.wait(0.05)
 puck:ApplyImpulse(V(puck.AssemblyMass*5, 0, puck.AssemblyMass*3))
 task.wait(1)
 assert((puck.Position-V(5,20,3)).Magnitude<0.1, tostring(puck.Position))
 -- A torsion spring swings a hinged door back until the secondary axes line up.
 local post=part(V(20,20,0), V(0.2,4,0.2), true)
 local door=part(V(22.2,20,0), V(4,4,0.2), false)
 local h=Instance.new("HingeConstraint")
 h.Attachment0=att(post, CFrame.Angles(0,0,math.pi/2))
 h.Attachment1=att(door, CFrame.new(-2.2,0,0)*CFrame.Angles(0,0,math.pi/2)) h.Parent=post
 local ts=Instance.new("TorsionSpringConstraint")
 ts.Attachment0=att(post, CFrame.Angles(0,0,-math.pi/2))
 ts.Attachment1=att(door, CFrame.new(-2.2,0,0)*CFrame.Angles(0,0,-math.pi/2))
 ts.Stiffness=2000 ts.Damping=200 ts.Parent=post
 assert(ts.CurrentAngle==0)
 task.wait(0.05)
 door:ApplyAngularImpulse(V(0,300,0))
 task.wait(0.1)
 assert(ts.CurrentAngle>30, ts.CurrentAngle)
 task.wait(3)
 assert(ts.CurrentAngle<1 and (door.Position-V(22.2,20,0)).Magnitude<0.05, ts.CurrentAngle)
 -- Its limit cone stops the door at MaxAngle.
 ts.LimitsEnabled=true ts.MaxAngle=20
 task.wait(0.05)
 local most=0
 local watch=game:GetService("RunService").Heartbeat:Connect(function() most=math.max(most, ts.CurrentAngle) end)
 door:ApplyAngularImpulse(V(0,300,0))
 task.wait(0.3)
 watch:Disconnect()
 assert(most<22 and most>15, most)
 -- A LineForce pulls Attachment0's body toward Attachment1, here up against gravity.
 local target=part(V(40,40,0), V(1,1,1), true)
 local ball=part(V(40,20,0), V(2,2,2), false)
 local lf=Instance.new("LineForce")
 lf.Attachment0=att(ball, CFrame.identity) lf.Attachment1=att(target, CFrame.identity)
 lf.Magnitude=ball.AssemblyMass*workspace.Gravity*2 lf.Parent=ball
 task.wait(0.25)
 assert(ball.Position.Y>22 and ball.AssemblyLinearVelocity.Y>0, tostring(ball.Position))
 -- With the inverse square law and a reaction force, two loose balls pull together.
 lf:Destroy()
 local a, b = part(V(60,100,0), V(1,1,1), false), part(V(70,100,0), V(1,1,1), false)
 local pull=Instance.new("LineForce")
 pull.Attachment0=att(a, CFrame.identity) pull.Attachment1=att(b, CFrame.identity)
 pull.InverseSquareLaw=true pull.Magnitude=a.AssemblyMass*1e4 pull.MaxForce=a.AssemblyMass*400
 pull.ReactionForceEnabled=true pull.Parent=a
 task.wait(0.1)
 assert(a.AssemblyLinearVelocity.X>5 and b.AssemblyLinearVelocity.X<-5, tostring(a.AssemblyLinearVelocity))
 assert(math.abs(a.AssemblyLinearVelocity.X+b.AssemblyLinearVelocity.X)<0.01)
 -- Without the reaction, Attachment1's body feels nothing.
 pull.ReactionForceEnabled=false
 local before=b.AssemblyLinearVelocity.X
 task.wait(0.05)
 assert(math.abs(b.AssemblyLinearVelocity.X-before)<1e-3)
 "#,
    );
}
#[test]
fn no_collision_constraints_keep_two_parts_apart() {
    test(
        r#"
 local V=Vector3.new
 local floor=Instance.new("Part") floor.Anchored=true floor.Size=V(40,1,40) floor.Parent=workspace
 local function box(x, y)
  local b=Instance.new("Part") b.Size=V(2,2,2) b.Position=V(x,y,0) b.Parent=workspace
  return b
 end
 local through, lands = box(0,6), box(6,6)
 local nc=Instance.new("NoCollisionConstraint") nc.Part0=through nc.Part1=floor nc.Parent=workspace
 local calls=0
 through:BindToCollisionSummaries(function() calls+=1 end)
 task.wait(1.5)
 -- The joined pair passes through; the other box lands and collides with the floor.
 assert(through.Position.Y < -5 and calls == 0, through.Position.Y)
 assert(math.abs(lands.Position.Y - 1.5) < 0.05, lands.Position.Y)
 -- A disabled constraint, or one outside the Workspace, filters nothing.
 nc.Enabled=false
 local again=box(-6,6)
 nc.Part0=again nc.Parent=game:GetService("ReplicatedStorage") nc.Enabled=true
 task.wait(1.5)
 assert(math.abs(again.Position.Y - 1.5) < 0.05, again.Position.Y)
 -- Two loose bodies joined by one pass through each other but not the floor.
 local top, bottom = box(12,9), box(12,1.5)
 task.wait(0.5)
 assert(top.Position.Y > 3 and top.Position.Y < 5, top.Position.Y)
 local link=Instance.new("NoCollisionConstraint") link.Part0=top link.Part1=bottom link.Parent=top
 top.Position=V(12,6,0)
 task.wait(1.5)
 assert(math.abs(top.Position.Y - 1.5) < 0.1 and math.abs(bottom.Position.Y - 1.5) < 0.1, top.Position.Y)
 -- Only physical contacts change: queries and GetNoCollisionConstraints still see the pair.
 assert(bottom:GetNoCollisionConstraints()[1]==link and #workspace:GetPartsInPart(top)>0)
 "#,
    );
}
#[test]
fn character_joints_break_on_death_and_ragdoll() {
    test(
        r#"
 local V=Vector3.new
 local S=Enum.HumanoidStateType
 local Players=game:GetService("Players")
 local sp=game:GetService("StarterPlayer")
 local floor=Instance.new("Part")
 floor.Anchored=true floor.Size=V(400,1,400) floor.Position=V(0,-0.5,0) floor.Parent=workspace
 local function near(a,b,e) return (a-b).Magnitude<(e or 1e-3) end
 local function count(m,class) local n=0 for _,o in m:GetDescendants() do if o.ClassName==class then n+=1 end end return n end
 local function same(a,b,e)
  return near(a.Position,b.Position,e) and near(a.LookVector,b.LookVector,e) and near(a.UpVector,b.UpVector,e)
 end
 local function placed(j)
  return same(j.Part0.CFrame*j.C0*j.C1:Inverse(),j.Part1.CFrame)
 end
 -- R6: Studio's six Motor6Ds.
 local r6=Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"),Enum.HumanoidRigType.R6)
 assert(count(r6,"Motor6D")==6 and count(r6,"AnimationConstraint")==0)
 local neck=r6.Torso.Neck
 assert(neck.Part0==r6.Torso and neck.Part1==r6.Head and neck.C0==CFrame.new(0,1,0,-1,0,0,0,0,1,0,1,0))
 assert(r6.HumanoidRootPart.RootJoint.Part1==r6.Torso and r6.Torso["Left Hip"].C1==CFrame.new(-0.5,1,0,0,0,-1,0,1,0,1,0,0))
 for _,j in r6:GetDescendants() do if j:IsA("Motor6D") then assert(placed(j),j.Name) end end
 -- The parts of an R15 body take their places by the joints once in the world.
 -- R15 under the joint upgrade: kinematic AnimationConstraints, ball sockets and
 -- no-collision pairs, joining the whole body into one assembly.
 local r15=Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"),Enum.HumanoidRigType.R15)
 assert(count(r15,"AnimationConstraint")==15 and count(r15,"BallSocketConstraint")==14 and count(r15,"NoCollisionConstraint")==19)
 assert(count(r15,"Motor6D")==0)
 r15.Parent=workspace
 local wrist=r15.LeftHand.LeftWrist
 assert(wrist.IsKinematic and wrist.Attachment0.Parent==r15.LeftLowerArm and wrist.Attachment1.Parent==r15.LeftHand)
 assert(near(wrist.Attachment0.WorldPosition,wrist.Attachment1.WorldPosition))
 local knee=r15.LeftLowerLeg.LeftKneeBallSocket
 assert(knee.LimitsEnabled and knee.UpperAngle==5 and knee.TwistLowerAngle==-120 and knee.TwistUpperAngle==-5)
 local shoulder=r15.LeftUpperArm.LeftShoulderBallSocket
 assert(shoulder.Attachment0.Name=="JointRotation" and shoulder.Attachment0.Parent.Parent==r15.UpperTorso)
 assert(r15.Head.HumanoidRootPartNoCollision.Part1==r15.HumanoidRootPart)
 -- A new Motor6D's Transform is the identity.
 assert(Instance.new("Motor6D").Transform==CFrame.identity and not pcall(function() Instance.new("Motor6D").Transform=1 end))
 -- A humanoid's joints hold its parts to its root; a disabled joint lets a limb go.
 wrist.Enabled=false
 assert(#r15.HumanoidRootPart:GetConnectedParts(true)==15)
 wrist.Enabled=true
 r15.Humanoid:ChangeState(S.Physics)
 assert(#r15.HumanoidRootPart:GetConnectedParts(true)==16)
 wrist.Enabled=false
 assert(#r15.HumanoidRootPart:GetConnectedParts(true)==15)
 wrist.Enabled=true wrist.IsKinematic=false
 assert(#r15.HumanoidRootPart:GetConnectedParts(true)==15)
 r15:Destroy()
 -- With the upgrade disabled, R15 joints are Motor6Ds on the rig attachments.
 sp.AvatarJointUpgrade=Enum.RolloutState.Disabled
 local legacy=Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"),Enum.HumanoidRigType.R15)
 assert(count(legacy,"Motor6D")==15 and count(legacy,"AnimationConstraint")==0 and count(legacy,"BallSocketConstraint")==0)
 legacy.Parent=workspace
 local legacyNeck=legacy.Head.Neck
 assert(legacyNeck.C0==legacy.UpperTorso.NeckRigAttachment.CFrame and legacyNeck.C1==legacy.Head.NeckRigAttachment.CFrame)
 for _,j in legacy:GetDescendants() do if j:IsA("Motor6D") then assert(placed(j),j.Name) end end
 sp.AvatarJointUpgrade=Enum.RolloutState.Default
 -- Dying breaks the joints: body parts collide and fall apart onto the floor.
 local p=Players:GetPlayers()[1]
 p:LoadCharacter() p.Character:PivotTo(CFrame.new(0, 5, 0))
 local c=p.Character
 local h=c.Humanoid
 assert(h.BreakJointsOnDeath)
 task.wait(0.5)
 local died=0
 h.Died:Connect(function() died+=1 end)
 -- A head that a script keeps from colliding does collide once it breaks off.
 c.Head.CanCollide=false
 h:ChangeState(S.Dead)
 assert(h.Health==100 and died==0)
 task.wait()
 assert(h.Health==0 and died==1 and h:GetState()==S.Dead)
 -- The ball sockets stay, disabled.
 assert(not c.Head:FindFirstChild("Neck") and not c.Head.NeckBallSocket.Enabled and count(c,"AnimationConstraint")==0 and count(c,"BallSocketConstraint")==14)
 assert(c.LeftHand.CanCollide and c.Head.CanCollide and c.HumanoidRootPart.CanCollide)
 task.wait(3)
 assert(c.Head.Position.Y<1.5 and c.Head.Position.Y>0, tostring(c.Head.Position))
 assert(c.LeftFoot.Position.Y<1 and c.LeftFoot.Position.Y>0, tostring(c.LeftFoot.Position))
 assert(c.Head.AssemblyRootPart==c.Head and c.UpperTorso.AssemblyRootPart==c.UpperTorso)
 -- The client sees where the parts fell.
 assert(headless.client(p,[=[return game.Players.LocalPlayer.Character.Head.Position.Y<1.5]=]))
 -- Without it, a character ragdolls on its ball sockets.
 sp.CharacterBreakJointsOnDeath=false
 p:LoadCharacter() p.Character:PivotTo(CFrame.new(0, 5, 0))
 c=p.Character h=c.Humanoid
 assert(not h.BreakJointsOnDeath)
 task.wait(0.5)
 h.Health=0
 assert(c.Head:FindFirstChild("Neck") and c.Head:FindFirstChild("NeckBallSocket"))
 task.wait(3)
 for _,ball in c:GetDescendants() do
  if ball:IsA("BallSocketConstraint") then
   -- How far the limits pull a joint apart depends on the pose, up to 0.053 over 14 falls.
   assert(near(ball.Attachment0.WorldPosition,ball.Attachment1.WorldPosition,0.1),ball.Name)
  end
 end
 -- Some stay on their feet for a while: 9 of 24 did in Studio.
 assert(c.Head.AssemblyRootPart==c.Head and c.Head.Position.Y<5.5, tostring(c.Head.Position))
 -- A legacy rig that keeps its joints falls as one body.
 sp.AvatarJointUpgrade=Enum.RolloutState.Disabled
 p:LoadCharacter() p.Character:PivotTo(CFrame.new(0, 5, 0))
 c=p.Character h=c.Humanoid
 h.BreakJointsOnDeath=false
 task.wait(0.5)
 local offset=c.UpperTorso.CFrame:ToObjectSpace(c.Head.CFrame)
 local standing=c.UpperTorso.Position.Y
 c:PivotTo(c:GetPivot()+V(0,10,0))
 h.Health=0
 task.wait(3)
 assert(same(c.UpperTorso.CFrame:ToObjectSpace(c.Head.CFrame),offset,0.01) and c.Head.AssemblyRootPart==c.HumanoidRootPart)
 assert(c.UpperTorso.Position.Y<standing+0.5 and c.UpperTorso.Position.Y>0, tostring(c.UpperTorso.Position))
 sp.AvatarJointUpgrade=Enum.RolloutState.Default
 -- In the Physics state the humanoid applies no force; its parts fall as a body.
 p:LoadCharacter() p.Character:PivotTo(CFrame.new(0, 5, 0))
 c=p.Character h=c.Humanoid
 local root=c.HumanoidRootPart
 task.wait(0.5)
 c:PivotTo(c:GetPivot()+V(0,20,0))
 h:ChangeState(S.Physics)
 h:Move(V(1,0,0))
 task.wait(1)
 assert(h:GetState()==S.Physics and h.Health>0 and root.Position.Y<20, tostring(root.Position))
 assert(c.Head:FindFirstChild("Neck") and c.Head.AssemblyRootPart==root)
 task.wait(2)
 h:ChangeState(S.GettingUp)
 h:Move(V(0,0,0))
 c:PivotTo(CFrame.new(0,3,0))
 local at=root.Position
 h:MoveTo(at+V(8,0,0))
 assert(h.MoveToFinished:Wait())
 assert(root.Position.X>at.X+7, tostring(root.Position))
 "#,
    );
}
#[test]
fn living_characters_hang_loose_limbs_and_drag_bodies() {
    test(
        r#"
 local V=Vector3.new
 local floor=Instance.new("Part") floor.Anchored=true floor.Size=V(400,1,400) floor.Position=V(0,-0.5,0) floor.Parent=workspace
 local p=game.Players:GetPlayers()[1]
 p:LoadCharacter()
 local c=p.Character local h=c.Humanoid local root=c.HumanoidRootPart
 root.CFrame=CFrame.new(0,3,0)
 task.wait(0.5)
 -- A disabled shoulder lets the arm go: it hangs from its ball socket, an assembly
 -- of its own, while the character walks on.
 local shoulder=c.LeftUpperArm.LeftShoulder
 shoulder.Enabled=false
 task.wait(0.2)
 assert(c.LeftHand.AssemblyRootPart==c.LeftUpperArm and #root:GetConnectedParts(true)==13)
 h:Move(V(1,0,0))
 task.wait(1)
 local socket=c.LeftUpperArm.LeftShoulderBallSocket
 local gap=(socket.Attachment0.WorldPosition-socket.Attachment1.WorldPosition).Magnitude
 assert(root.Position.X>10 and h.Health==100 and gap<0.2, tostring(root.Position).." "..gap)
 h:Move(V(0,0,0))
 task.wait(1)
 shoulder.Enabled=true
 task.wait(0.2)
 assert(c.LeftHand.AssemblyRootPart==root and #root:GetConnectedParts(true)==16)
 -- A non-kinematic shoulder drives the loose arm to its Transform with forces.
 local rest=root.CFrame:PointToObjectSpace(c.LeftHand.Position)
 shoulder.IsKinematic=false
 task.wait(0.5)
 assert(c.LeftHand.AssemblyRootPart==c.LeftUpperArm and (root.CFrame:PointToObjectSpace(c.LeftHand.Position)-rest).Magnitude<0.05)
 shoulder.Transform=CFrame.Angles(math.rad(90),0,0)
 task.wait(0.5)
 assert((root.CFrame:PointToObjectSpace(c.LeftHand.Position)-rest).Magnitude>1.5)
 shoulder.Transform=CFrame.identity
 shoulder.IsKinematic=true

 -- A rope from the character's hand drags a crate after it.
 local crate=Instance.new("Part") crate.Size=V(2,2,2) crate.Position=root.Position+V(-8,-2,0) crate.Parent=workspace
 local a0=Instance.new("Attachment") a0.Parent=c.RightHand
 local a1=Instance.new("Attachment") a1.Parent=crate
 local rope=Instance.new("RopeConstraint") rope.Attachment0=a0 rope.Attachment1=a1 rope.Length=10 rope.Parent=crate
 task.wait(0.5)
 local start=crate.Position
 h:Move(V(1,0,0))
 task.wait(2)
 h:Move(V(0,0,0))
 assert(crate.Position.X-start.X>20 and (a0.WorldPosition-a1.WorldPosition).Magnitude<10.5, tostring(crate.Position))

 -- An R6 arm has no ball socket, so it falls away, through the floor it cannot touch.
 headless.avatarType=Enum.GameAvatarType.R6
 p:LoadCharacter()
 c=p.Character h=c.Humanoid root=c.HumanoidRootPart
 root.CFrame=CFrame.new(0,3,40)
 task.wait(0.5)
 c.Torso["Left Shoulder"].Enabled=false
 task.wait(1)
 assert(c["Left Arm"].Position.Y<-20 and math.abs(root.Position.Y-3)<0.1 and h.Health==100, tostring(c["Left Arm"].Position))
 "#,
    );
}
#[test]
fn ragdolls_get_up_and_joints_pass_on_velocity() {
    test(
        r#"
 local V=Vector3.new
 local S=Enum.HumanoidStateType
 local p=game.Players:GetPlayers()[1]
 local floor=Instance.new("Part")
 floor.Anchored=true floor.Size=V(200,1,200) floor.Position=V(0,-0.5,0) floor.Parent=workspace
 p:LoadCharacter() p.Character:PivotTo(CFrame.new(0, 5, 0))
 local h=p.Character.Humanoid
 local root=p.Character.HumanoidRootPart
 task.wait(0.5)
 local log={}
 for _,name in {"Ragdoll","GettingUp","FallingDown","PlatformStanding"} do
  h[name]:Connect(function(active) table.insert(log,name.." "..tostring(active)) end)
 end
 -- On the ground a ragdoll gets up on the next frame, and runs on the one after.
 h:ChangeState(S.Ragdoll)
 assert(h:GetState()==S.Running)
 task.wait()
 assert(h:GetState()==S.Ragdoll)
 task.wait()
 assert(h:GetState()==S.GettingUp)
 task.wait()
 assert(h:GetState()==S.Running)
 assert(table.concat(log,", ")=="Ragdoll true, Ragdoll false, GettingUp true, GettingUp false", table.concat(log,", "))
 -- With GettingUp disabled, Ragdoll and FallingDown stay until changed.
 table.clear(log)
 h:SetStateEnabled(S.GettingUp,false)
 h:ChangeState(S.FallingDown)
 local start=root.Position
 h:Move(V(1,0,0)) h.Jump=true
 task.wait(3.2)
 assert(h:GetState()==S.FallingDown and (root.Position-start).Magnitude<0.1, tostring(root.Position))
 h:Move(V(0,0,0)) h.Jump=false
 h:ChangeState(S.Ragdoll)
 task.wait(1.2)
 assert(h:GetState()==S.Ragdoll)
 h.PlatformStand=true
 task.wait()
 assert(table.concat(log,", ")=="FallingDown true, FallingDown false, Ragdoll true, Ragdoll false, PlatformStanding true", table.concat(log,", "))
 h.PlatformStand=false
 h:SetStateEnabled(S.GettingUp,true)
 h:ChangeState(S.FallingDown)
 task.wait(2.95)
 assert(h:GetState()==S.FallingDown)
 repeat task.wait() until h:GetState()~=S.FallingDown
 assert(h:GetState()==S.GettingUp)
 -- ApplyJointVelocities gives a loose part its motor's Part0 velocity.
 local a,b=Instance.new("Part"),Instance.new("Part")
 a.RootPriority=1 a.Parent=workspace b.Parent=workspace
 a.AssemblyLinearVelocity=V(1,2,3)
 local m=Instance.new("Motor6D") m.Part0,m.Part1,m.Parent=a,b,a
 local animator=Instance.new("Animator")
 animator:ApplyJointVelocities({m})
 assert(b.AssemblyLinearVelocity==V(1,2,3),"joined, it moves with the root")
 m.Enabled=false
 b.AssemblyLinearVelocity=V(0,0,0)
 animator:ApplyJointVelocities({m})
 assert(b.AssemblyLinearVelocity==V(1,2,3))
 m.Parent=nil
 a.AssemblyLinearVelocity=V(0,5,0)
 animator:ApplyJointVelocities({m})
 assert(b.AssemblyLinearVelocity==V(0,5,0))
 assert(not pcall(animator.ApplyJointVelocities,animator,{a}))
 assert(not pcall(animator.ApplyJointVelocities,animator,m))
 "#,
    );
}
#[test]
fn http_fixture_is_mandatory_and_warnings_can_fail_ci() {
    test(
        r#"
 local http=game:GetService("HttpService")
 assert(not pcall(function() http:GetAsync("https://example.invalid") end))
 headless.http=function(method,url,body) return method..url..body end
 assert(http:PostAsync("/local","ok")=="POST/localok")
 "#,
    );
    assert!(
        run(
            &["--empty", "--fail-on-warn"],
            "warn('unhandled spawn')",
            false
        )
        .contains("warning(s) emitted")
    );
    run(
        &["--plain"],
        "assert(Color3==nil and game==nil and Vector3==nil)",
        true,
    );
}
#[test]
fn pcg_stream_is_independent_and_repeatable() {
    test(
        r#"
 local r=Random.new(105)
 math.randomseed(105)
 for i=1,30 do
  assert(r:NextNumber()==math.random())
  assert(r:NextInteger(1,99)==math.random(1,99))
 end
 "#,
    );
}
#[test]
fn late_heartbeat_does_not_resurrect_destroyed_models() {
    test(
        r#"
 local m=Instance.new("Model")
 local p=Instance.new("Part")
 m.Parent=workspace
 p.Parent=m p.Position=Vector3.new(0,5,0)
 m.PrimaryPart=p
 local old=m:GetPivot()
 assert(workspace:Raycast(Vector3.zero,Vector3.yAxis*10))
 m:Destroy()
 assert(m:GetPivot()==old)
 m:PivotTo(CFrame.new(0,4,0))
 assert(not workspace:Raycast(Vector3.zero,Vector3.yAxis*10))
 m:Destroy()
 "#,
    );
}

#[test]
fn waypoint_spacing_keeps_corners_and_skips_redundant_points() {
    test(
        r#"
 local V=Vector3.new
 local floor=Instance.new("Part")
 floor.Anchored=true floor.Size=V(80,2,80) floor.Position=V(0,-1,0) floor.Parent=workspace
 local svc=game:GetService("PathfindingService")
 local function plan(spacing)
  local path=svc:CreatePath({WaypointSpacing=spacing,AgentHeight=6,AgentRadius=2})
  path:ComputeAsync(V(-20,3,0),V(20,3,0))
  assert(path.Status==Enum.PathStatus.Success)
  return path:GetWaypoints()
 end
 local short=plan(4)
 local long=plan(10)
 assert(#long < #short and #long==5, #long)
 local wall=Instance.new("Part")
 wall.Anchored=true wall.Position=V(0,6,0) wall.Size=V(2,12,24) wall.Parent=workspace
 local around=plan(100)
 assert(#around>2)
 for i=2,#around do
  local start=around[i-1].Position
  assert(not workspace:Spherecast(start+V(0,3,0),1.2,around[i].Position-start))
 end
 "#,
    );
}
#[test]
fn path_costs_modifiers_and_links_shape_routes() {
    test(
        r#"
 local V=Vector3.new
 local svc=game:GetService("PathfindingService")
 local function floor(at,size,mat)
  local p=Instance.new("Part")
  p.Anchored=true p.Size=size p.Position=at p.Material=mat or Enum.Material.Plastic p.Parent=workspace
  return p
 end
 -- Two lanes join pads at x=0 and x=40: a short Mud lane at z=0 and a detour at z=20.
 floor(V(0,-.5,10),V(8,1,28)) floor(V(40,-.5,10),V(8,1,28))
 local mud=floor(V(20,-.5,0),V(34,1,6),Enum.Material.Mud)
 floor(V(20,-.5,20),V(34,1,6))
 local function route(params)
  local path=svc:CreatePath(params)
  path:ComputeAsync(V(0,3,0),V(40,3,0))
  local far,labels=0,{}
  for _,w in path:GetWaypoints() do
   far=math.max(far,w.Position.Z)
   labels[w.Label]=w
  end
  return path.Status,far,labels
 end
 local ok,far=route({})
 assert(ok==Enum.PathStatus.Success and far<1)
 ok,far=route({Costs={Mud=10}})
 assert(ok==Enum.PathStatus.Success and far>16)
 ok,far=route({Costs={Mud=math.huge}})
 assert(ok==Enum.PathStatus.Success and far>16)
 assert(not pcall(svc.CreatePath,svc,{Costs=5}))

 -- A labeled region on the detour names its waypoints and takes its cost.
 local zone=Instance.new("Part")
 zone.Anchored=true zone.CanCollide=false zone.Size=V(6,6,8) zone.Position=V(20,2,20) zone.Parent=workspace
 local modifier=Instance.new("PathfindingModifier") modifier.Label="Danger" modifier.Parent=zone
 local _,_,labels=route({Costs={Mud=math.huge}})
 assert(labels.Danger and labels.Danger.Action==Enum.PathWaypointAction.Walk)
 ok=route({Costs={Mud=math.huge,Danger=math.huge}})
 assert(ok==Enum.PathStatus.NoPath)

 -- A link crosses the forbidden mud from pad to pad, ending in a Custom waypoint with its label.
 local a0=Instance.new("Attachment",mud) a0.WorldPosition=V(2,.5,0)
 local a1=Instance.new("Attachment",mud) a1.WorldPosition=V(38,.5,0)
 local link=Instance.new("PathfindingLink")
 link.Attachment0=a0 link.Attachment1=a1 link.Label="Boat" link.Parent=workspace
 ok,far,labels=route({Costs={Mud=math.huge,Danger=math.huge}})
 assert(ok==Enum.PathStatus.Success and far<1)
 assert(labels.Boat.Action==Enum.PathWaypointAction.Custom and labels.Boat.Position==V(38,0,0))
 link.IsBidirectional=false
 local back=svc:CreatePath({Costs={Mud=math.huge,Danger=math.huge}})
 back:ComputeAsync(V(40,3,0),V(0,3,0))
 assert(back.Status==Enum.PathStatus.NoPath)
 link:Destroy()

 -- A PassThrough modifier opens the wall whose center lies inside it.
 floor(V(100,-.5,0),V(8,1,20))
 local wall=floor(V(100,6,0),V(8,12,2))
 local blocked=svc:CreatePath({AgentCanJump=false})
 blocked:ComputeAsync(V(100,3,-6),V(100,3,6))
 assert(blocked.Status==Enum.PathStatus.NoPath)
 local door=Instance.new("Part")
 door.Anchored=true door.CanCollide=false door.Size=V(8,12,3) door.Position=wall.Position door.Parent=workspace
 local pass=Instance.new("PathfindingModifier") pass.PassThrough=true pass.Parent=door
 blocked:ComputeAsync(V(100,3,-6),V(100,3,6))
 assert(blocked.Status==Enum.PathStatus.Success)
 local events=0
 blocked.Blocked:Connect(function() events+=1 end)
 task.wait(.5)
 assert(events==0)
 "#,
    );
}
#[test]
fn edge_approach_requires_clear_line_and_room_to_stand() {
    test(
        r#"
 local V=Vector3.new
 local floor=Instance.new("Part")
 floor.Anchored=true floor.Size=V(50,2,50) floor.Position=V(0,-1,0) floor.Parent=workspace
 local wall=Instance.new("Part")
 wall.Anchored=true wall.Position=V(0,6,0) wall.Size=V(.1,12,60) wall.Parent=workspace
 local path=game:GetService("PathfindingService"):CreatePath({AgentRadius=2,AgentHeight=6})
 path:ComputeAsync(V(-16,3,0),V(-1,2,0))
 assert(path.Status==Enum.PathStatus.Success)
 local points=path:GetWaypoints()
 local last=points[#points].Position
 assert(last==V(-1,0,0), tostring(last))
 -- From a stud higher the wall's top is nearer, as seen in Studio on 2026-12-23.
 path:ComputeAsync(V(-16,3,0),V(-1,3,0))
 assert(path.Status==Enum.PathStatus.NoPath)
 path:ComputeAsync(V(-16,3,0),V(.1,3,0))
 assert(path.Status==Enum.PathStatus.NoPath)
 "#,
    );
}
#[test]
fn narrow_door_between_grid_lines_respects_agent_width() {
    test(
        r#"
 local V=Vector3.new
 local function solid(at,size)
  local p=Instance.new("Part")
  p.Anchored=true p.Size=size p.Position=at p.Parent=workspace
 end
 solid(V(0,-1,0),V(64,2,64))
 solid(V(0,6,23.5),V(10,12,40))
 solid(V(0,6,-19.5),V(10,12,40))
 -- The door is 2 studs wide on the grid, which Studio gives an agent of radius 1 only.
 for _,radius in {.5,1,1.5,2,4} do
  local path=game:GetService("PathfindingService"):CreatePath({AgentRadius=radius,AgentHeight=6,WaypointSpacing=4})
  path:ComputeAsync(V(-16,3,0),V(16,3,0))
  assert((path.Status==Enum.PathStatus.Success)==(radius<=1))
 end
 "#,
    );
}

#[test]
fn find_path_async_computes_for_a_default_character() {
    test(
        r#"
        local V=Vector3.new
        local floor=Instance.new("Part")
        floor.Anchored=true floor.Size=V(200,2,200) floor.Position=V(0,-1,0) floor.Parent=workspace
        local wall=Instance.new("Part")
        wall.Anchored=true wall.Size=V(2,20,200) wall.Position=V(0,10,0) wall.Parent=workspace
        local svc=game:GetService("PathfindingService")
        local path=svc:FindPathAsync(V(-20,3,-20),V(-20,3,20))
        assert(path.Status==Enum.PathStatus.Success and #path:GetWaypoints()>1)
        local same=svc:CreatePath()
        same:ComputeAsync(V(-20,3,-20),V(-20,3,20))
        assert(#same:GetWaypoints()==#path:GetWaypoints())
        -- No route through the wall still returns a Path, with NoPath.
        local none=svc:FindPathAsync(V(-20,3,0),V(20,3,0))
        assert(none.Status==Enum.PathStatus.NoPath and #none:GetWaypoints()==0)
        assert(not pcall(svc.FindPathAsync,svc,V(0,0,0),"far"))
        "#,
    );
}

#[test]
fn paths_report_blocking_and_unblocking_obstacles() {
    test(
        r#"
        local V=Vector3.new
        local function solid(at,size)
            local p=Instance.new("Part")
            p.Anchored=true p.Size=size p.Position=at p.Parent=workspace
            return p
        end
        solid(V(0,-1,0),V(200,2,200))
        for i=1,6 do solid(V(40+i*4,i/2,40),V(4,i,10)) end
        local svc=game:GetService("PathfindingService")
        -- An unchanged world never reads as blocked, on flat ground, stairs or a jump.
        for _,ends in {{V(-20,3,0),V(20,3,0)},{V(30,3,40),V(68,8,40)}} do
            local path=svc:CreatePath({AgentHeight=6,AgentRadius=2})
            path:ComputeAsync(ends[1],ends[2])
            assert(path.Status==Enum.PathStatus.Success and path:CheckOcclusionAsync(1)==-1)
        end
        local path=svc:CreatePath({AgentHeight=6,AgentRadius=2,WaypointSpacing=4})
        path:ComputeAsync(V(-20,3,0),V(20,3,0))
        local points=path:GetWaypoints()
        local events={}
        path.Blocked:Connect(function(i) table.insert(events,"B"..i) end)
        path.Unblocked:Connect(function(i) table.insert(events,"U"..i) end)
        task.wait(.5)
        assert(#events==0)
        -- Between two waypoints nothing is blocked, and neither is what one can step on.
        local rock=solid(V(2,3,0),V(1,6,20))
        solid(V(0,0.5,0),V(2,1,2)).Name="Step"
        task.wait(.5)
        assert(#events==0 and path:CheckOcclusionAsync(1)==-1, table.concat(events,","))
        workspace.Step:Destroy()
        rock.Position=points[6].Position+V(0,3,0)
        local start=os.clock()
        assert(path:CheckOcclusionAsync(1)==6 and os.clock()>start, "CheckOcclusionAsync yields")
        assert(path:CheckOcclusionAsync(5)==6 and path:CheckOcclusionAsync(6)==-1)
        task.wait(.3)
        assert(events[1]=="B7" and #events==1, table.concat(events,","))
        rock:Destroy()
        task.wait(.3)
        assert(events[2]=="U7" and #events==2 and path:CheckOcclusionAsync(0)==-1, table.concat(events,","))
        assert(not pcall(path.CheckOcclusionAsync,path,-1) and not pcall(path.CheckOcclusionAsync,path,#points+1))
        -- A new computation starts from a clear path.
        rock=solid(points[6].Position+V(0,3,0),V(2,6,2))
        path:ComputeAsync(V(-20,3,0),V(20,3,0))
        task.wait(.5)
        assert(#events==2 and path:CheckOcclusionAsync(1)==-1)
        "#,
    );
}

#[test]
fn paths_are_instances() {
    test(
        r#"
        local V=Vector3.new
        local floor=Instance.new("Part")
        floor.Anchored=true floor.Size=V(200,2,200) floor.Position=V(0,-1,0) floor.Parent=workspace
        local svc=game:GetService("PathfindingService")
        local path=svc:CreatePath()
        assert(typeof(path)=="Instance" and path.ClassName=="Path" and path.Name=="Instance" and path.Parent==nil)
        assert(path:IsA("Path") and path:IsA("Instance") and path.Status==Enum.PathStatus.NoPath)
        assert(not pcall(function() path.Status=Enum.PathStatus.Success end))
        path:ComputeAsync(V(-20,3,0),V(20,3,0))
        assert(path.Status==Enum.PathStatus.Success and #path:GetWaypoints()>2)
        path.Name="Route"
        assert(path.Name=="Route" and path:GetFullName()=="Route")
        local found=svc:FindPathAsync(V(-20,3,0),V(20,3,0))
        assert(found:IsA("Path") and found.Status==Enum.PathStatus.Success)
        -- Roblox creates Paths only through CreatePath.
        local ok,err=pcall(Instance.new,"Path")
        assert(not ok and err:find('Unable to create an Instance of type "Path"'),err)
        -- A destroyed path stops reporting obstacles.
        local points=path:GetWaypoints()
        local events=0
        path.Blocked:Connect(function() events+=1 end)
        path:Destroy()
        local rock=Instance.new("Part")
        rock.Anchored=true rock.Size=V(2,6,2) rock.Position=points[4].Position rock.Parent=workspace
        task.wait(.5)
        assert(events==0)
        "#,
    );
}

#[test]
fn groups_tags_events_and_terrain() {
    test(
        r#"
        local physics=game:GetService("PhysicsService")
        physics:RegisterCollisionGroup("NoRay")
        physics:CollisionGroupSetCollidable("NoRay","Default",false)
        assert(not physics:CollisionGroupsAreCollidable("Default","NoRay"))
        local tags=game:GetService("CollectionService")
        local n=0
        tags:GetInstanceAddedSignal("Gem"):Connect(function() n+=1 end)
        tags:GetInstanceRemovedSignal("Gem"):Connect(function() n-=1 end)
        local p=Instance.new("Part")
        p:AddTag("Gem")
        p.Anchored=true p.Position=Vector3.new(0,10,0) p.Size=Vector3.one*4
        p.Parent=workspace
        assert(n==1 and tags:GetTagged("Gem")[1]==p)
        p:RemoveTag("Gem")
        assert(n==0)
        local q=RaycastParams.new()
        q.CollisionGroup="NoRay"
        assert(not workspace:Raycast(Vector3.zero,Vector3.yAxis*20,q))
        assert(workspace:Raycast(Vector3.zero,Vector3.yAxis*20).Instance==p)
        assert(#workspace:GetPartBoundsInRadius(p.Position,4)==1)
        p:Destroy()
        local t=workspace:FindFirstChildOfClass("Terrain") or Instance.new("Terrain")
        t.Parent=workspace
        t:FillBlock(CFrame.new(0,-2,0),Vector3.new(40,4,40),Enum.Material.Rock)
        task.wait()
        local hit=workspace:Raycast(Vector3.yAxis*8,-Vector3.yAxis*12)
        assert(hit.Instance==t and hit.Material==Enum.Material.Rock)
        t:Clear()
        task.wait()
        assert(not workspace:Raycast(Vector3.yAxis*8,-Vector3.yAxis*12))
    "#,
    );
}

#[test]
fn world_models_answer_queries_about_their_own_parts() {
    test(
        r#"
        local model = Instance.new("WorldModel")
        local function part(z, parent)
            local p = Instance.new("Part")
            p.Size, p.Position, p.Parent = Vector3.one * 2, Vector3.new(0, 500, z), parent
            return p
        end
        local a, b = part(10, model), part(20, model)
        local from, ray = Vector3.new(0, 500, 0), Vector3.new(0, 0, 100)
        -- Outside the DataModel it finds nothing.
        assert(model:Raycast(from, ray) == nil)
        for _, parent in { workspace, game:GetService("ReplicatedStorage") } do
            model.Parent = parent
            local hit = model:Raycast(from, ray)
            assert(hit.Instance == a and math.abs(hit.Distance - 9) < 1e-3 and hit.Normal == -Vector3.zAxis)
            assert(workspace:Raycast(from, ray) == nil, "the Workspace saw a WorldModel's part")
        end
        local outside = part(5, workspace)
        outside.Anchored = true
        assert(workspace:Raycast(from, ray).Instance == outside and model:Raycast(from, ray).Instance == a)
        local params = RaycastParams.new()
        params.FilterDescendantsInstances = { a }
        assert(model:Raycast(from, ray, params).Instance == b)
        assert(model:Spherecast(from, 1, ray).Instance == a and model:Blockcast(CFrame.new(from), Vector3.one, ray).Instance == a)
        assert(#model:GetPartBoundsInBox(CFrame.new(0, 500, 15), Vector3.one * 20) == 2)
        assert(model:GetPartBoundsInRadius(b.Position, 3)[1] == b and #model:GetPartsInPart(a) == 0)
        assert(not model:ArePartsTouchingOthers({ a }))
        model:BulkMoveTo({ a }, { b.CFrame * CFrame.new(0, 1, 0) })
        assert(model:ArePartsTouchingOthers({ a }) and model:GetPartsInPart(a)[1] == b)
        -- A WorldModel inside another is its own world.
        local inner = Instance.new("WorldModel")
        inner.Parent = model
        local c = part(-10, inner)
        assert(model:Raycast(from, -ray) == nil and inner:Raycast(from, -ray).Instance == c)
        -- Its parts are not simulated.
        model.Parent = workspace
        task.wait(1)
        assert(b.Position.Y == 500, tostring(b.Position))
        -- Moving a part out puts it in the Workspace's world.
        b.Anchored, b.Parent = true, workspace
        outside:Destroy()
        assert(workspace:Raycast(from, ray).Instance == b)
    "#,
    );
}
#[test]
fn older_ray_and_region_queries_find_parts() {
    test(
        r#"
        local function part(z)
            local p = Instance.new("Part")
            p.Anchored, p.Size, p.Position, p.Parent = true, Vector3.one * 2, Vector3.new(0, 500, z), workspace
            return p
        end
        local a, b, c = part(10), part(20), part(30)
        c.CanCollide = false
        local ray = Ray.new(Vector3.new(0, 500, 0), Vector3.new(0, 0, 100))
        local hit, at, normal, material = workspace:FindPartOnRay(ray)
        assert(hit == a and at == Vector3.new(0, 500, 9) and normal == -Vector3.zAxis and material == Enum.Material.Plastic)
        assert(workspace:FindPartOnRay(ray, a) == b and workspace:findPartOnRay(ray, a) == b)
        assert(workspace:FindPartOnRayWithIgnoreList(ray, { a, b }) == c)
        assert(workspace:FindPartOnRayWithWhitelist(ray, { c }) == c)
        hit, at, normal, material = workspace:FindPartOnRayWithWhitelist(ray, {})
        assert(hit == nil and at == Vector3.new(0, 500, 100) and normal == Vector3.zero and material == Enum.Material.Air)
        local function region(from, to)
            return Region3.new(Vector3.new(-5, 495, from), Vector3.new(5, 505, to))
        end
        local all = region(0, 40)
        assert(#workspace:FindPartsInRegion3(all) == 3 and #workspace:FindPartsInRegion3(all, nil, 1) == 1)
        assert(#workspace:FindPartsInRegion3(all, nil, 0) == 3)
        local left = workspace:FindPartsInRegion3(all, a)
        assert(#left == 2 and not table.find(left, a))
        assert(workspace:FindPartsInRegion3WithIgnoreList(all, { a, b })[1] == c)
        assert(workspace:FindPartsInRegion3WithWhiteList(all, { c })[1] == c)
        assert(#workspace:FindPartsInRegion3WithWhiteList(all, {}) == 0)
        assert(not workspace:IsRegion3Empty(all) and workspace:IsRegion3Empty(region(0, 8.9)))
        assert(#workspace:FindPartsInRegion3(region(0, 9.1)) == 1)
        assert(not workspace:IsRegion3EmptyWithIgnoreList(all, { a, b }))
        assert(workspace:IsRegion3EmptyWithIgnoreList(all, { a, b, c }))
        for z = 41, 70 do part(z) end
        -- New parts are out of sight until a step or another query.
        assert(workspace:IsRegion3Empty(region(40, 80)))
        task.wait()
        assert(#workspace:FindPartsInRegion3(region(40, 80)) == 20, "20 parts by default")
        -- A part no query can see, and water when the caller ignores it.
        a.CanQuery, a.CanCollide = false, false
        assert(workspace:FindPartOnRay(ray) == b)
        workspace.Terrain:FillBlock(CFrame.new(0, 500, 6), Vector3.one * 4, Enum.Material.Water)
        task.wait()
        assert(workspace:FindPartOnRay(ray) == workspace.Terrain and workspace:FindPartOnRay(ray, nil, false, true) == b)
    "#,
    );
}
#[test]
fn make_joints_joins_surfaces_that_touch() {
    test(
        r#"
        local function pair(top, bottom)
            local model = Instance.new("Model")
            model.Parent = workspace
            local a, b = Instance.new("Part"), Instance.new("Part")
            for i, p in { a, b } do
                p.Size, p.Position = Vector3.one * 2, Vector3.new(0, 798 + 2 * i, 0)
                p.Name, p.Anchored = if i == 1 then "a" else "b", true
                p.Parent = model
            end
            a.TopSurface, b.BottomSurface = top, bottom
            return model, a, b
        end
        local function joints(model)
            local list = {}
            for _, o in model:GetDescendants() do
                if o:IsA("JointInstance") then
                    table.insert(list, o)
                end
            end
            return list
        end
        for given, want in {
            ["Smooth Smooth"] = "", ["Smooth Glue"] = "Glue a", ["Glue Weld"] = "Weld a", ["Studs Glue"] = "Glue a",
            ["Studs Studs"] = "", ["Studs Inlet"] = "Snap a", ["Inlet Studs"] = "Snap a", ["Inlet Inlet"] = "",
            ["Universal Universal"] = "Snap a", ["Universal Smooth"] = "", ["Weld Smooth"] = "Weld a",
            ["Hinge Motor"] = "Rotate a", ["Motor Hinge"] = "RotateV a", ["Smooth Hinge"] = "Rotate b", ["Weld Motor"] = "RotateV b",
        } do
            local s = string.split(given, " ")
            local model = pair(s[1], s[2])
            model:MakeJoints()
            local made = {}
            for _, j in joints(model) do
                assert(j.Parent == j.Part0)
                table.insert(made, `{j.ClassName} {j.Part0.Name}`)
            end
            assert(table.concat(made, "&") == want, `{given}: {table.concat(made, "&")}`)
            model:Destroy()
        end
        local model, a, b = pair("Studs", "Inlet")
        model:MakeJoints()
        model:makeJoints()
        local snap = joints(model)[1]
        assert(#joints(model) == 1 and snap.C0 == CFrame.new(0, 1, 0, -1, 0, 0, 0, 0, 1, 0, 1, 0), tostring(snap.C0))
        assert(snap.C1 == CFrame.new(0, -1, 0, -1, 0, 0, 0, 0, 1, 0, 1, 0), tostring(snap.C1))
        model:BreakJoints()
        assert(#joints(model) == 0)
        -- One part joins and breaks its own, weld constraints included.
        b:MakeJoints()
        assert(joints(model)[1].Part0 == b and #a:GetJoints() == 1)
        local weld, apart = Instance.new("WeldConstraint"), Instance.new("NoCollisionConstraint")
        weld.Part0, weld.Part1, weld.Parent = a, b, a
        apart.Part0, apart.Part1, apart.Parent = a, b, model
        a:BreakJoints()
        assert(#joints(model) == 0 and weld.Parent == nil and apart.Parent == model and #a:GetJoints() == 0)
        -- Out of any world, there is nothing to join.
        Instance.new("Part"):MakeJoints()
        Instance.new("Part"):BreakJoints()
        assert(model:GetModelSize() == model:GetExtentsSize() and model:GetModelCFrame() == model:GetBoundingBox())
        model:ResetOrientationToIdentity()
        assert(a.CFrame == CFrame.new(0, 800, 0))
    "#,
    );
}
#[test]
fn query_params_are_typed_values_with_margins_gradients_and_filters() {
    test(
        r#"
        local V=Vector3.new
        local p=Instance.new("Part")
        p.Anchored=true p.Size=V(4,4,4) p.Position=V(0,0,-10)
        local folder=Instance.new("Folder") folder.Parent=workspace p.Parent=folder
        local q=RaycastParams.new()
        assert(typeof(q)=="RaycastParams" and typeof(OverlapParams.new())=="OverlapParams")
        assert(q.Margin==0 and q.SizeGradient==0 and q.IgnoreWater==false and q.BruteForceAllSlow==false)
        assert(q.ExcludeInstances==nil and q.IncludeInstances==nil)
        -- A ray that passes over the part hits it once a margin makes it a sphere.
        assert(not workspace:Raycast(V(0,3,0),V(0,0,-20),q))
        q.Margin=1.5
        local hit=workspace:Raycast(V(0,3,0),V(0,0,-20),q)
        assert(hit.Instance==p and math.abs(hit.Distance-(8-math.sqrt(1.25)))<0.01, hit and hit.Distance)
        q.Margin=0
        -- Filter arrays are copies; AddToFilter extends the filter.
        table.insert(q.FilterDescendantsInstances,p)
        assert(#q.FilterDescendantsInstances==0)
        q:AddToFilter(folder)
        q:AddToFilter({p})
        assert(#q.FilterDescendantsInstances==2)
        assert(not workspace:Raycast(Vector3.zero,V(0,0,-20),q))
        q.FilterDescendantsInstances={}
        q.ExcludeInstances={p}
        assert(not workspace:Raycast(Vector3.zero,V(0,0,-20),q))
        q.ExcludeInstances=nil
        q.IncludeInstances={}
        assert(not workspace:Raycast(Vector3.zero,V(0,0,-20),q))
        q.IncludeInstances={folder}
        assert(workspace:Raycast(Vector3.zero,V(0,0,-20),q).Instance==p)
        q.ExcludeInstances={p}
        assert(not workspace:Raycast(Vector3.zero,V(0,0,-20),q))
        q.ExcludeInstances=nil q.IncludeInstances=nil
        -- Margin grows a block and SizeGradient scales it along the cast.
        assert(math.abs(workspace:Blockcast(CFrame.new(),Vector3.one,V(0,0,-20),q).Distance-7.5)<0.001)
        q.Margin=1
        assert(math.abs(workspace:Blockcast(CFrame.new(),Vector3.one,V(0,0,-20),q).Distance-6.5)<0.01)
        q.Margin=0 q.SizeGradient=1
        hit=workspace:Blockcast(CFrame.new(),Vector3.one,V(0,0,-20),q)
        assert(math.abs(hit.Distance-20*7.5/20.5)<0.01 and hit.Normal.Z>0.99, hit.Distance)
        hit=workspace:Spherecast(Vector3.zero,0.5,V(0,0,-20),q)
        assert(math.abs(hit.Distance-20*7.5/20.5)<0.01, hit.Distance)
        q.SizeGradient=-1
        assert(math.abs(workspace:Blockcast(CFrame.new(),Vector3.one,V(0,0,-20),q).Distance-20*7.5/19.5)<0.01)
        -- Values are checked, and other types are refused.
        local ok,err=pcall(function() q.Margin=-1 end)
        assert(not ok and err:find("Margin must be finite"),err)
        ok,err=pcall(function() q.SizeGradient=-2 end)
        assert(not ok and err:find("SizeGradient"),err)
        q.IgnoreWater=1
        assert(q.IgnoreWater==true,"any value turns a switch on")
        q.IgnoreWater=nil
        assert(q.IgnoreWater==false)
        ok,err=pcall(function() q.CollisionGroup=nil end)
        assert(not ok and err:find("invalid argument #3 (string expected, got nil)",1,true),err)
        ok,err=pcall(function() return q.MaxParts end)
        assert(not ok and err:find("MaxParts is not a valid member of RaycastParams"),err)
        ok,err=pcall(function() return workspace:Raycast(Vector3.zero,Vector3.one,{}) end)
        assert(not ok and err:find("Unable to cast Array to RaycastParams"),err)
        assert(not pcall(function() q.FilterType="Include" end))
        q.FilterType=Enum.RaycastFilterType.Include
        -- Overlap queries: tolerance has bounds and brute force ignores CanQuery.
        local o=OverlapParams.new()
        ok,err=pcall(function() o.Tolerance=1 end)
        assert(not ok and err=="Tolerance outside bounds: Expected 0 - 0.050000, got 1.000000",err)
        assert(o.Tolerance==0 and o.MaxParts==0)
        o.Tolerance=0
        assert(#workspace:GetPartBoundsInBox(CFrame.new(0,0,-7.47),V(1,1,1),o)==0)
        o.Tolerance=0.05
        assert(#workspace:GetPartBoundsInBox(CFrame.new(0,0,-7.47),V(1,1,1),o)==1)
        -- CanQuery only counts once CanCollide is off.
        p.CanQuery=false
        assert(#workspace:GetPartBoundsInBox(p.CFrame,p.Size,o)==1)
        p.CanCollide=false
        assert(#workspace:GetPartBoundsInBox(p.CFrame,p.Size,o)==0)
        o.BruteForceAllSlow=true
        assert(workspace:GetPartBoundsInBox(p.CFrame,p.Size,o)[1]==p)
        o:AddToFilter(p)
        assert(#workspace:GetPartBoundsInBox(p.CFrame,p.Size,o)==0)
        ok,err=pcall(function() return workspace:GetPartBoundsInBox(p.CFrame,p.Size,q) end)
        assert(not ok and err:find("Unable to cast RaycastParams to OverlapParams"),err)
    "#,
    );
}

#[test]
fn terrain_edits_survive_partial_updates_and_clear() {
    test(
        r#"
        local t=workspace.Terrain
        local first=Region3.new(Vector3.new(-4,0,0),Vector3.new(0,4,4))
        local other=Region3.new(Vector3.new(-4,-4,0),Vector3.new(0,0,4))
        t:WriteVoxels(first,4,{{{Enum.Material.Grass}}},{{{.5}}})
        t:WriteVoxels(other,4,{{{Enum.Material.Rock}}},{{{1}}})
        local m,f=t:ReadVoxels(first,4)
        assert(m.Size==Vector3.one and m[1][1][1]==Enum.Material.Grass and f[1][1][1]==.5)
        local p=Vector3.new(-2,8,2)
        task.wait()
        local hit=workspace:Raycast(p,-Vector3.yAxis*16)
        assert(hit.Instance==t and hit.Material==Enum.Material.Grass and math.abs(hit.Position.Y-2)<1)
        t:WriteVoxels(first,4,{{{Enum.Material.Air}}},{{{0}}})
        task.wait()
        assert(workspace:Raycast(p,-Vector3.yAxis*16).Material==Enum.Material.Rock)
        t:Clear()
        assert(t:ReadVoxels(other,4)[1][1][1]==Enum.Material.Air)
        task.wait()
        assert(not workspace:Raycast(p,-Vector3.yAxis*16))
    "#,
    )
}

#[test]
fn terrain_counts_copies_and_pastes_cells_and_prefers_cells_on_edges() {
    test(
        r#"
 local t = workspace.Terrain
 local Grass, Air = Enum.Material.Grass, Enum.Material.Air
 assert(t.MaxExtents.Min == Vector3int16.new(-32000, -32000, -32000) and t.MaxExtents.Max == Vector3int16.new(32000, 32000, 32000))
 assert(t:CountCells() == 0)
 t:FillRegion(Region3.new(Vector3.zero, Vector3.new(8, 4, 8)), 4, Grass)
 local mats, occs = { { { Grass } } }, { { { 0.5 } } }
 t:WriteVoxels(Region3.new(Vector3.new(0, 4, 0), Vector3.new(4, 8, 4)), 4, mats, occs)
 assert(t:CountCells() == 5)
 -- On an edge, the cell above the grass is empty and the one below is solid.
 local edge = Vector3.new(2, 4, 2)
 assert(t:WorldToCell(edge) == Vector3.new(0, 1, 0))
 assert(t:WorldToCellPreferSolid(edge) == Vector3.new(0, 1, 0), "half full counts as solid")
 assert(t:WorldToCellPreferEmpty(Vector3.new(6, 4, 6)) == Vector3.new(1, 1, 1))
 assert(t:WorldToCellPreferSolid(Vector3.new(6, 4, 6)) == Vector3.new(1, 0, 1))
 assert(t:WorldToCellPreferEmpty(Vector3.new(8, 2, 2)) == Vector3.new(2, 0, 0))
 assert(t:WorldToCellPreferSolid(Vector3.new(8, 2, 2)) == Vector3.new(1, 0, 0))
 assert(t:WorldToCellPreferSolid(Vector3.new(30, 30, 30)) == Vector3.new(7, 7, 7), "no solid neighbour")
 assert(t:WorldToCellPreferEmpty(Vector3.new(5, 1, 5)) == Vector3.new(1, 0, 1), "inside a cell")
 assert(not pcall(t.WorldToCellPreferEmpty, t, 1))
 -- A copy keeps the cells; pasting can keep or overwrite what is there.
 task.wait()
 local region = t:CopyRegion(Region3int16.new(Vector3int16.new(0, 0, 0), Vector3int16.new(1, 1, 1)))
 assert(region.ClassName == "TerrainRegion" and region.SizeInCells == Vector3.new(2, 2, 2))
 t:WriteVoxels(Region3.new(Vector3.new(44, 4, 4), Vector3.new(48, 8, 8)), 4, { { { Enum.Material.Rock } } }, { { { 1 } } })
 t:PasteRegion(region, Vector3int16.new(10, 0, 0), false)
 assert(t:CountCells() == 11)
 task.wait()
 local m, o = t:ReadVoxels(Region3.new(Vector3.new(40, 0, 0), Vector3.new(48, 8, 8)), 4)
 assert(m[1][1][1] == Grass and m[1][2][1] == Grass and o[1][2][1] == 0.5 and m[2][2][2] == Enum.Material.Rock, "kept the rock")
 t:PasteRegion(region, Vector3int16.new(10, 0, 0), true)
 task.wait()
 m, o = t:ReadVoxels(Region3.new(Vector3.new(40, 0, 0), Vector3.new(48, 8, 8)), 4)
 assert(m[2][2][2] == Air and t:CountCells() == 10, "overwrote it")
 assert(workspace:Raycast(Vector3.new(42, 20, 2), Vector3.new(0, -30, 0)).Instance == t, "pasted cells collide")
 -- The whole map can be copied, cleared and restored.
 local all = t:CopyRegion(t.MaxExtents)
 assert(all.SizeInCells == Vector3.new(64001, 64001, 64001))
 t:Clear()
 assert(t:CountCells() == 0)
 t:PasteRegion(all, t.MaxExtents.Min, true)
 assert(t:CountCells() == 10)
 assert(Instance.new("TerrainRegion").SizeInCells == Vector3.one)
 task.wait()
 assert(not pcall(t.CopyRegion, t, Region3.new(Vector3.zero, Vector3.one)))
 assert(not pcall(t.PasteRegion, t, region, Vector3.zero, true))
 assert(not pcall(t.PasteRegion, t, workspace, Vector3int16.new(0, 0, 0), true))
 "#,
    );
}

#[test]
fn terrain_voxel_channels_and_material_slots() {
    test(
        r#"
 local t = workspace.Terrain
 local M = Enum.Material
 local function near(a, b) return math.abs(a - b) < 0.006 end
 local function fails(message, fn, ...)
  local ok, err = pcall(fn, t, ...)
  assert(not ok and err == message, `{message} / {ok} {err}`)
 end
 -- The first slots are the materials' own, in the order terrain keeps them.
 local own, _, green = t:GetMaterialSlot(2)
 assert(own == M.Grass and green == t:GetMaterialColor(M.Grass) and t:GetMaterialSlot(0) == M.Air)
 assert(t:GetMaterialSlot(1) == M.Water and t:GetMaterialSlot(22) == M.Pavement and table.pack(t:GetMaterialSlot(23)).n == 0)
 fails("slotIndex is out of range", t.GetMaterialSlot, 64)
 fails("slotIndex is out of range", t.ResetMaterialSlot, -1)
 local variant = Instance.new("MaterialVariant")
 variant.Name, variant.BaseMaterial, variant.Parent = "Swamp", M.Grass, game:GetService("MaterialService")
 local tint = Color3.fromRGB(50, 60, 30)
 t:SetMaterialSlot(32, M.Grass, "Swamp", tint)
 t:SetMaterialSlot(33, M.Rock, "", Color3.new(1, 1, 1))
 local base, name, color = t:GetMaterialSlot(32)
 assert(base == M.Grass and name == "Swamp" and color == tint)
 assert(select(2, t:GetMaterialSlot(33)) == "")
 fails("Air and water slots cannot be set", t.SetMaterialSlot, 1, M.Rock, "", tint)
 fails("Air and water slots cannot be reset", t.ResetMaterialSlot, 0)
 fails("slotIndex is out of range", t.SetMaterialSlot, 64, M.Rock, "", tint)
 fails("Custom air and water slots cannot be set", t.SetMaterialSlot, 4, M.Water, "", tint)
 fails("baseMaterial is not a terrain material", t.SetMaterialSlot, 4, M.Plastic, "", tint)
 fails("MaterialVariant 'Swamp' not found for the specified base material", t.SetMaterialSlot, 4, M.Rock, "Swamp", tint)
 assert(not pcall(t.SetMaterialSlot, t, 4, M.Rock, "", "red"))
 -- Paint by slot, by material and with water, then read back by channel.
 local region = Region3.new(Vector3.zero, Vector3.new(12, 4, 4))
 t:WriteVoxelChannels(region, 4, {
  SolidMaterialIndex = { { { 32 } }, { { 33 } }, { { 0 } } },
  SolidOccupancy = { { { 1 } }, { { 0.5 } }, { { 0 } } },
  LiquidOccupancy = { { { 0 } }, { { 0 } }, { { 0.75 } } },
 })
 local c = t:ReadVoxelChannels(region, 4, { "SolidMaterial", "SolidMaterialIndex", "SolidOccupancy", "LiquidOccupancy" })
 assert(c.Size == Vector3.new(3, 1, 1))
 assert(c.SolidMaterial[1][1][1] == M.Grass and c.SolidMaterialIndex[1][1][1] == 32 and c.SolidOccupancy[1][1][1] == 1)
 -- Whatever a slot past the materials' is made of, it reads as Grass.
 assert(c.SolidMaterial[2][1][1] == M.Grass and c.SolidMaterialIndex[2][1][1] == 33 and near(c.SolidOccupancy[2][1][1], 0.5))
 assert(c.SolidMaterial[3][1][1] == M.Air and c.SolidOccupancy[3][1][1] == 0 and near(c.LiquidOccupancy[3][1][1], 0.75))
 assert(c.SolidMaterialIndex[3][1][1] == 0 and c.LiquidOccupancy[1][1][1] == 0)
 local only = t:ReadVoxelChannels(region, 4, { "LiquidOccupancy" })
 assert(only.SolidMaterial == nil and only.LiquidOccupancy.Size == only.Size)
 local mats = t:ReadVoxels(region, 4)
 assert(mats[1][1][1] == M.Grass and mats[3][1][1] == M.Water)
 -- Writing one channel keeps the others; a material write drops the slot.
 t:WriteVoxelChannels(region, 4, { SolidOccupancy = { { { 0.25 } }, { { 0.5 } }, { { 0 } } } })
 c = t:ReadVoxelChannels(region, 4, { "SolidMaterialIndex", "SolidOccupancy", "LiquidOccupancy" })
 assert(c.SolidMaterialIndex[1][1][1] == 32 and near(c.SolidOccupancy[1][1][1], 0.25) and near(c.LiquidOccupancy[3][1][1], 0.75))
 t:WriteVoxelChannels(region, 4, { SolidMaterial = { { { M.Sand } }, { { M.Rock } }, { { M.Air } } } })
 c = t:ReadVoxelChannels(region, 4, { "SolidMaterial", "SolidMaterialIndex" })
 assert(c.SolidMaterial[1][1][1] == M.Sand and c.SolidMaterialIndex[1][1][1] == 6)
 task.wait()
 assert(workspace:Raycast(Vector3.new(2, 10, 2), Vector3.new(0, -20, 0)).Material == M.Sand)
 -- Errors: both material channels, unset or out-of-range slots, unknown channels, missing cells.
 local one = Region3.new(Vector3.zero, Vector3.new(4, 4, 4))
 fails("Cannot specify both SolidMaterial and SolidMaterialIndex in the same write", t.WriteVoxelChannels, one, 4, { SolidMaterial = { { { M.Rock } } }, SolidMaterialIndex = { { { 2 } } } })
 fails("Empty slot can not be written", t.WriteVoxelChannels, one, 4, { SolidMaterialIndex = { { { 39 } } } })
 fails("Out-of-bounds slot index can not be written", t.WriteVoxelChannels, one, 4, { SolidMaterialIndex = { { { 64 } } } })
 fails("SolidMaterialIndex value -1 out of range [0, 255]", t.WriteVoxelChannels, one, 4, { SolidMaterialIndex = { { { -1 } } } })
 assert(not pcall(t.WriteVoxelChannels, t, one, 4, { Heat = { { { 1 } } } }))
 assert(not pcall(t.WriteVoxelChannels, t, one, 4, { SolidOccupancy = {} }))
 local two = Region3.new(Vector3.new(40, 0, 0), Vector3.new(48, 4, 4))
 assert(not pcall(t.WriteVoxelChannels, t, two, 4, { SolidMaterial = { { { M.Rock } }, { { "Rock" } } }, SolidOccupancy = { { { 1 } }, { { 1 } } } }))
 assert(t:CountCells() == 3, "a rejected write changes nothing")
 -- A solid of Water is water.
 t:WriteVoxelChannels(two, 4, { SolidMaterial = { { { M.Rock } }, { { M.Water } } }, SolidOccupancy = { { { 1 } }, { { 1 } } } })
 assert(t:ReadVoxels(two, 4)[2][1][1] == M.Water)
 assert(not pcall(t.ReadVoxelChannels, t, one, 4, { "Heat" }))
 assert(not pcall(t.ReadVoxelChannels, t, one, 2, { "SolidOccupancy" }))
 -- What a slot is made of changes its voxels, and its number is what they are.
 local function hit()
  task.wait()
  return workspace:Raycast(Vector3.new(2, 10, 2), Vector3.new(0, -20, 0)).Material
 end
 local function slotted(i)
  t:WriteVoxelChannels(one, 4, { SolidMaterialIndex = { { { i } } }, SolidOccupancy = { { { 1 } } } })
 end
 slotted(33)
 assert(hit() == M.Rock)
 t:SetMaterialSlot(33, M.Snow, "", tint)
 assert(hit() == M.Snow and t:ReadVoxels(one, 4)[1][1][1] == M.Grass)
 t:ReplaceMaterial(one, 4, M.Snow, M.Sand)
 t:ReplaceMaterial(one, 4, M.Grass, M.Sand)
 assert(hit() == M.Snow)
 -- A slot that was reset is empty, and what is of it is Grass. It can still be written.
 t:ResetMaterialSlot(33)
 assert(table.pack(t:GetMaterialSlot(33)).n == 0 and hit() == M.Grass)
 slotted(33)
 -- The same goes for the materials' own slots: Grass made of Snow is still Grass.
 slotted(2.6)
 t:SetMaterialSlot(2, M.Snow, "", tint)
 assert(hit() == M.Snow and t:ReadVoxels(one, 4)[1][1][1] == M.Grass)
 t:SetMaterialColor(M.Grass, Color3.new(1, 0, 0))
 assert(select(3, t:GetMaterialSlot(2)) == tint and t:GetMaterialColor(M.Grass) == Color3.new(1, 0, 0))
 t:ReplaceMaterial(one, 4, M.Grass, M.Sand)
 assert(hit() == M.Sand)
 t:SetMaterialSlot(6, M.Sand, "", tint)
 t:SetMaterialColor(M.Sand, Color3.new(0, 1, 0))
 assert(select(3, t:GetMaterialSlot(6)) == Color3.new(0, 1, 0))
 t:SetMaterialSlot(33, M.Snow, "", tint)
 slotted(33)
 -- Copies keep the slot.
 local copy = t:CopyRegion(Region3int16.new(Vector3int16.new(0, 0, 0), Vector3int16.new(0, 0, 0)))
 t:PasteRegion(copy, Vector3int16.new(5, 0, 0), true)
 task.wait()
 assert(t:ReadVoxelChannels(Region3.new(Vector3.new(20, 0, 0), Vector3.new(24, 4, 4)), 4, { "SolidMaterialIndex" }).SolidMaterialIndex[1][1][1] == 33)
 "#,
    );
}

#[test]
fn terrain_cells_hold_water_beside_a_solid() {
    test(
        r#"
 local t = workspace.Terrain
 local M = Enum.Material
 local function near(a, b) return math.abs(a - b) < 0.006 end
 local region = Region3.new(Vector3.zero, Vector3.new(12, 4, 4))
 local all = { "SolidMaterial", "SolidMaterialIndex", "SolidOccupancy", "LiquidOccupancy" }
 local function shore()
  t:WriteVoxelChannels(region, 4, {
   SolidMaterial = { { { M.Sand } }, { { M.Rock } }, { { M.Air } } },
   SolidOccupancy = { { { 0.5 } }, { { 1 } }, { { 0 } } },
   LiquidOccupancy = { { { 0.75 } }, { { 0.5 } }, { { 1 } } },
  })
 end
 -- A partial solid keeps the water written with it; a full one holds none.
 shore()
 local c = t:ReadVoxelChannels(region, 4, all)
 assert(c.SolidMaterial[1][1][1] == M.Sand and near(c.SolidOccupancy[1][1][1], 0.5) and near(c.LiquidOccupancy[1][1][1], 0.75))
 assert(c.SolidMaterialIndex[1][1][1] == 6 and c.SolidMaterialIndex[3][1][1] == 0)
 assert(c.SolidMaterial[2][1][1] == M.Rock and c.SolidOccupancy[2][1][1] == 1 and c.LiquidOccupancy[2][1][1] == 0)
 assert(c.SolidMaterial[3][1][1] == M.Air and c.LiquidOccupancy[3][1][1] == 1)
 assert(t:CountCells() == 3)
 -- ReadVoxels shows the solid, which collides.
 local mats, occs = t:ReadVoxels(region, 4)
 assert(mats[1][1][1] == M.Sand and near(occs[1][1][1], 0.5) and mats[3][1][1] == M.Water and occs[3][1][1] == 1)
 task.wait()
 assert(workspace:Raycast(Vector3.new(2, 10, 2), Vector3.new(0, -20, 0)).Material == M.Sand)
 -- Removing the solid leaves its water.
 t:WriteVoxelChannels(region, 4, { SolidOccupancy = { { { 0 } }, { { 1 } }, { { 0 } } } })
 c = t:ReadVoxelChannels(region, 4, all)
 assert(c.SolidMaterial[1][1][1] == M.Air and near(c.LiquidOccupancy[1][1][1], 0.75) and t:ReadVoxels(region, 4)[1][1][1] == M.Water)
 -- Copies keep both.
 shore()
 task.wait()
 local copy = t:CopyRegion(Region3int16.new(Vector3int16.new(0, 0, 0), Vector3int16.new(0, 0, 0)))
 t:PasteRegion(copy, Vector3int16.new(10, 0, 0), true)
 task.wait()
 local pasted = t:ReadVoxelChannels(Region3.new(Vector3.new(40, 0, 0), Vector3.new(44, 4, 4)), 4, all)
 assert(pasted.SolidMaterial[1][1][1] == M.Sand and near(pasted.SolidOccupancy[1][1][1], 0.5) and near(pasted.LiquidOccupancy[1][1][1], 0.75))
 -- ReplaceMaterial: a solid turned to Water takes the place of the cell's water; Water turns
 -- to a solid only where no other solid shares the cell.
 t:ReplaceMaterial(region, 4, M.Sand, M.Water)
 c = t:ReadVoxelChannels(region, 4, all)
 assert(c.SolidMaterial[1][1][1] == M.Air and near(c.LiquidOccupancy[1][1][1], 0.5))
 shore()
 t:ReplaceMaterial(region, 4, M.Water, M.Grass)
 c = t:ReadVoxelChannels(region, 4, all)
 assert(c.SolidMaterial[1][1][1] == M.Sand and near(c.LiquidOccupancy[1][1][1], 0.75))
 assert(c.SolidMaterial[3][1][1] == M.Grass and c.SolidOccupancy[3][1][1] == 1 and c.LiquidOccupancy[3][1][1] == 0)
 shore()
 t:ReplaceMaterial(region, 4, M.Water, M.Air)
 c = t:ReadVoxelChannels(region, 4, all)
 assert(c.SolidMaterial[1][1][1] == M.Sand and c.LiquidOccupancy[1][1][1] == 0 and t:CountCells() == 3)
 -- Air turned to Water fills what is empty and the rest of what is partly solid; Air turned
 -- to a solid takes only cells that hold nothing.
 local cells = Region3.new(Vector3.new(400, 0, 0), Vector3.new(420, 4, 4))
 local function mixed(to)
  t:WriteVoxelChannels(cells, 4, {
   SolidMaterial = { { { M.Air } }, { { M.Grass } }, { { M.Grass } }, { { M.Air } }, { { M.Grass } } },
   SolidOccupancy = { { { 0 } }, { { 0.5 } }, { { 1 } }, { { 0 } }, { { 0.5 } } },
   LiquidOccupancy = { { { 0 } }, { { 0 } }, { { 0 } }, { { 0.5 } }, { { 0.25 } } },
  })
  t:ReplaceMaterial(cells, 4, M.Air, to)
  local c, out = t:ReadVoxelChannels(cells, 4, all), {}
  for i = 1, 5 do
   table.insert(out, `{c.SolidMaterial[i][1][1].Name} {math.round(c.SolidOccupancy[i][1][1] * 4)} {math.round(c.LiquidOccupancy[i][1][1] * 4)}`)
  end
  t:FillRegion(cells, 4, M.Air)
  return table.concat(out, ", ")
 end
 assert(mixed(M.Water) == "Air 0 4, Grass 2 4, Grass 4 0, Air 0 2, Grass 2 4")
 assert(mixed(M.Sand) == "Sand 4 0, Grass 2 0, Grass 4 0, Air 0 2, Grass 2 1")
 -- WriteVoxels and FillRegion set a whole cell to one material.
 shore()
 t:WriteVoxels(region, 4, { { { M.Grass } }, { { M.Water } }, { { M.Air } } }, { { { 0.5 } }, { { 0.25 } }, { { 0 } } })
 c = t:ReadVoxelChannels(region, 4, all)
 assert(c.SolidMaterial[1][1][1] == M.Grass and c.LiquidOccupancy[1][1][1] == 0)
 assert(c.SolidMaterial[2][1][1] == M.Air and near(c.LiquidOccupancy[2][1][1], 0.25) and c.LiquidOccupancy[3][1][1] == 0)
 -- A crater takes the solid and leaves the water.
 shore()
 local e = Instance.new("Explosion") e.Position = Vector3.new(2, 2, 2) e.BlastRadius = 3 e.DestroyJointRadiusPercent = 0 e.Parent = workspace
 task.wait()
 c = t:ReadVoxelChannels(region, 4, all)
 assert(c.SolidMaterial[1][1][1] == M.Air and near(c.LiquidOccupancy[1][1][1], 0.75), tostring(c.SolidMaterial[1][1][1]))
 -- An occupancy over 1 wraps round, as Studio's does.
 t:WriteVoxelChannels(region, 4, { SolidOccupancy = { { { 0 } }, { { 0 } }, { { 0 } } }, LiquidOccupancy = { { { 2 } }, { { 0 } }, { { 0 } } } })
 assert(near(t:ReadVoxelChannels(region, 4, all).LiquidOccupancy[1][1][1], 254 / 255))
 "#,
    );
}
#[test]
fn camera_roll_occlusion_and_terrain_cell_helpers() {
    test(
        r#"
        local V=Vector3.new
        local cam=workspace.CurrentCamera
        cam.CFrame=CFrame.new(0,0,20)
        cam.CameraType=Enum.CameraType.Custom
        cam:SetRoll(1)
        assert(cam:GetRoll()==0 and headless.status().warnings==1, "roll needs a Scriptable camera")
        cam.CameraType=Enum.CameraType.Scriptable
        cam:SetRoll(math.pi/2)
        assert(cam:GetRoll()==math.pi/2 and cam.CFrame==CFrame.new(0,0,20))
        assert(cam:GetRenderCFrame().UpVector:FuzzyEq(V(-1,0,0)) and cam:GetRenderCFrame().Position==V(0,0,20))
        cam.CameraType=Enum.CameraType.Custom
        assert(cam:GetRoll()==0 and cam:GetRenderCFrame()==cam.CFrame, "changing CameraType drops the roll")
        local function part(z)
            local p=Instance.new("Part") p.Anchored=true p.Position=V(0,0,z) p.Parent=workspace
            return p
        end
        local near,mid,behind=part(10),part(5),part(-5)
        local model=Instance.new("Model") mid.Parent=model model.Parent=workspace
        local hidden=cam:GetPartsObscuringTarget({V(0,0,0),V(0,0,1)},{})
        assert(#hidden==2 and table.find(hidden,near) and table.find(hidden,mid) and not table.find(hidden,behind))
        local some=cam:GetPartsObscuringTarget({Vector3.zero},{model})
        assert(#some==1 and some[1]==near)
        local t=workspace.Terrain
        assert(t:WorldToCell(V(-1,5,8))==V(-1,1,2) and t:WorldToCell(V(3.99,-0.01,0))==V(0,-1,0))
        assert(t:CellCenterToWorld(1,2,3)==V(6,10,14) and t:CellCornerToWorld(-1,0,2)==V(-4,0,8))
        -- Terrain between the camera and the parts hides them.
        t:FillBlock(CFrame.new(0,0,15),V(4,4,4),Enum.Material.Rock)
        task.wait()
        assert(#cam:GetPartsObscuringTarget({V(0,0,0)},{})==0)
        t:Clear()
        t:FillWedge(CFrame.new(0,40,0),V(8,8,16),Enum.Material.Grass)
        local down=V(0,-20,0)
        task.wait()
        assert(workspace:Raycast(V(0,50,3),down).Position.Y>workspace:Raycast(V(0,50,-3),down).Position.Y+1)
        local region=Region3.new(V(0,-8,0),V(8,0,8))
        t:FillRegion(region,4,Enum.Material.Rock)
        local m,o=t:ReadVoxels(region,4)
        assert(m.Size==V(2,2,2) and m[2][2][2]==Enum.Material.Rock and o[1][1][1]==1)
        task.wait()
        assert(workspace:Raycast(V(2,10,2),down).Instance==t)
        t:ReplaceMaterial(Region3.new(V(0,-4,0),V(8,0,8)),4,Enum.Material.Rock,Enum.Material.Snow)
        m,o=t:ReadVoxels(region,4)
        assert(m[1][1][1]==Enum.Material.Rock and m[1][2][1]==Enum.Material.Snow and o[1][2][1]==1)
        task.wait()
        assert(workspace:Raycast(V(2,10,2),down).Material==Enum.Material.Snow)
        t:ReplaceMaterial(Region3.new(V(-8,32,-8),V(8,48,8)),4,Enum.Material.Grass,Enum.Material.Sand)
        task.wait()
        assert(workspace:Raycast(V(0,50,3),down).Material==Enum.Material.Sand)
        t:ReplaceMaterial(Region3.new(V(-8,32,-8),V(0,48,8)),4,Enum.Material.Sand,Enum.Material.Mud)
        -- Only the voxels inside the region change.
        task.wait()
        local mud,sand=workspace:Raycast(V(-3,50,5),down),workspace:Raycast(V(3,50,5),down)
        assert(mud.Material==Enum.Material.Mud and sand.Material==Enum.Material.Sand)
        t:FillRegion(region,4,Enum.Material.Air)
        task.wait()
        assert(t:ReadVoxels(region,4)[1][1][1]==Enum.Material.Air and not workspace:Raycast(V(2,10,2),down))
        assert(not pcall(t.FillRegion,t,Region3.new(V(0,0,0),V(4,4,4)),2,Enum.Material.Rock))
    "#,
    )
}

#[test]
fn touch_transitions_fire_once_and_ignore_anchored_pairs() {
    test(
        r#"
        local a,b=Instance.new("Part"),Instance.new("Part")
        a.Anchored=true a.CanCollide=false a.Parent=workspace
        b.Anchored=true b.Parent=workspace
        local begin,finish=0,0
        a.Touched:Connect(function(part) assert(part==b) begin+=1 end)
        a.TouchEnded:Connect(function(part) assert(part==b) finish+=1 end)
        task.wait(.1)
        assert(begin==0)
        b.Anchored=false
        task.wait(.1)
        assert(begin==1 and finish==0)
        b.Position=Vector3.xAxis*25
        task.wait(.1)
        assert(begin==1 and finish==1)
    "#,
    )
}

#[test]
fn coincident_shapes_follow_order_of_insertion_after_index_activation() {
    test(
        r#"
        local v=Vector3.new(0,0,15)
        assert(not workspace:Raycast(Vector3.zero,v))
        local list={}
        for i=1,24 do
            local p=Instance.new("Part")
            p.Position=Vector3.new(0,0,10) p.Size=Vector3.one p.Parent=workspace
            table.insert(list,p)
        end
        for _,p in list do
            assert(workspace:Raycast(Vector3.zero,v).Instance==p)
            p:Destroy()
        end
    "#,
    )
}

#[test]
fn point_velocity_combines_translation_and_rotation() {
    test(
        r#"
        local p=Instance.new("Part")
        p.Position=Vector3.new(10,0,0)
        p.AssemblyLinearVelocity=Vector3.new(1,0,0)
        p.AssemblyAngularVelocity=Vector3.new(0,2,0)
        assert(p:GetVelocityAtPosition(Vector3.new(13,0,0))==Vector3.new(1,0,-6))
    "#,
    );
}

fn route_test(code: &str) {
    test(&format!(
        r#"
local V=Vector3.new
local function part(pos,size)
    local p=Instance.new("Part")
    p.Size=size p.Position=pos p.Anchored=true p.Parent=workspace
    return p
end
local function plan(a,b,jump,expected)
    local path=game:GetService("PathfindingService"):CreatePath({{AgentRadius=1,AgentHeight=5,AgentCanJump=jump,WaypointSpacing=4}})
    path:ComputeAsync(a,b)
    assert(path.Status==(if expected then Enum.PathStatus.Success else Enum.PathStatus.NoPath),tostring(path.Status))
    local points=path:GetWaypoints()
    assert((#points>0)==expected)
    return points
end
{code}
"#
    ))
}
// The middle of one of the tiles the navigation mesh is made in, where these were seen in
// Studio on 2026-12-23.
const TILE: &str = r#"
local V=Vector3.new
local o=V(32,0,32)
local function block(size,at)
    local p=Instance.new("Part")
    p.Anchored=true p.Size=size p.Position=o+at p.Parent=workspace
    return p
end
local function go(from,to,options)
    options.WaypointSpacing=1000
    local path=game:GetService("PathfindingService"):CreatePath(options)
    path:ComputeAsync(o+from+V(0,3,0),o+to+V(0,3,0))
    local out={}
    for _,w in path:GetWaypoints() do
        local p=w.Position-o
        table.insert(out,string.format("%.2f,%.2f,%.2f%s",p.X,p.Y,p.Z,if w.Action==Enum.PathWaypointAction.Jump then "J" else ""))
    end
    return table.concat(out," ")
end
"#;
#[test]
fn doors_let_agents_through_by_their_radius_as_in_studio() {
    test(&format!(
        "{TILE}{}",
        r#"
        block(V(64,1,64),V(0,-.5,0))
        -- From where to where a door goes, and the widest agent that gets through.
        for _,case in {{0,1,.5},{0,1.5,.5},{0,2,1},{0,3,1.5},{0,4,2},{.5,2.5,.5},{.5,3.5,1},{.75,4,1.5}} do
            for _,thick in {1,10} do
                local a,b,widest=table.unpack(case)
                local one=block(V(thick,12,a+32),V(thick%2/2,6,(a-32)/2))
                local two=block(V(thick,12,32-b),V(thick%2/2,6,(32+b)/2))
                for _,r in {.5,1,1.5,2,2.5,3,4} do
                    local way=go(V(-16,0,0),V(16,0,0),{AgentRadius=r,AgentHeight=6,AgentCanJump=false})
                    assert((way~="")==(r<=widest),`{a}..{b} r{r}: {way}`)
                end
                one:Destroy() two:Destroy()
            end
        end
        "#
    ));
}
#[test]
fn only_walls_make_a_way_too_narrow_as_in_studio() {
    test(&format!(
        "{TILE}{}",
        r#"
        -- A plank between two floors; beside it a wall, or nothing, or a floor that far down.
        block(V(20,1,64),V(-22,-.5,0)) block(V(20,1,64),V(22,-.5,0))
        for _,case in {{nil,nil,math.huge},{nil,12,math.huge},{12,12,1},{-2,-2,math.huge},{1,1,math.huge},{2,2,1},{nil,2,math.huge}} do
            local made={block(V(24,1,2),V(0,-.5,1))}
            local function side(height,z,width)
                if height and height>0 then
                    table.insert(made,block(V(24,height+1,width),V(0,height/2-.5,z)))
                elseif height then
                    table.insert(made,block(V(24,1,width),V(0,height-.5,z)))
                end
            end
            side(case[1],-16,32) side(case[2],17,30)
            for _,r in {.5,1,2,3} do
                local way=go(V(-26,0,1),V(26,0,1),{AgentRadius=r,AgentCanJump=false})
                assert((way~="")==(r<=case[3]),`{case[1]} {case[2]} r{r}: {way}`)
            end
            -- An agent of no stated radius goes where one of radius 1 does.
            assert(go(V(-26,0,1),V(26,0,1),{AgentCanJump=false})~="")
            for _,p in made do p:Destroy() end
        end
        "#
    ));
}
#[test]
fn jumps_begin_and_end_by_the_agents_radius_as_in_studio() {
    test(&format!(
        "{TILE}{}",
        r#"
        local function same(got,want) assert(got==want,`{got} instead of {want}`) end
        local a,b=V(-18,0,.5),V(24,0,.5)
        local floor=block(V(62,1,60),V(0,-.5,0))
        local top=block(V(12,3,60),V(6,1.5,0))
        for r,x in {[.5]=1.5,[1]=2,[2]=3,[3]=4} do
            local want="-18.00,0.00,0.50 %.2f,0.00,0.50 1.00,3.00,0.50J 11.00,3.00,0.50 %.2f,0.00,0.50J 24.00,0.00,0.50"
            same(go(a,b,{AgentRadius=r}),want:format(-x,12+x))
        end
        top:Destroy() floor:Destroy()
        -- Over a gap with an island a stud wide: off the island it is halfway to its edge.
        block(V(31,1,60),V(-15.5,-.5,0)) block(V(1,1,60),V(3.5,-.5,0)) block(V(24,1,60),V(19,-.5,0))
        same(go(a,b,{AgentRadius=1}),"-18.00,0.00,0.50 -2.00,0.00,0.50 3.75,0.00,0.50J 3.25,0.00,0.50 8.00,0.00,0.50J 24.00,0.00,0.50")
        same(go(b,a,{AgentRadius=1}),"24.00,0.00,0.50 9.00,0.00,0.50 3.00,0.00,0.50J 3.75,0.00,0.50 -1.00,0.00,0.50J -18.00,0.00,0.50")
        "#
    ));
}
#[test]
fn a_jump_costs_four_times_a_walk_as_in_studio() {
    test(&format!(
        "{TILE}{}",
        r#"
        block(V(80,1,80),V(0,-.5,0))
        -- A wall's thickness, height and half its length, and a way from one side to the other.
        for _,case in {
            {{1, 3, 6}, V(1.3,0,-4), V(1.3,0,5), "1.30,0.00,-4.00 5.50,0.00,-2.00 5.50,0.00,2.00J 1.30,0.00,5.00"},
            {{4, 3, 9}, V(1.3,0,-14), V(1.3,0,18), "1.30,0.00,-14.00 10.45,0.00,-0.37 10.45,0.00,4.37 1.30,0.00,18.00"},
            {{4, 3, 15}, V(1.3,0,-14), V(1.3,0,18), "1.30,0.00,-14.00 14.50,0.00,-2.00 14.50,0.00,5.00J 1.30,0.00,18.00"},
            {{12, 3, 3}, V(1.3,0,-14), V(1.3,0,26), "1.30,0.00,-14.00 4.50,0.00,-0.09 4.50,0.00,12.09 1.30,0.00,26.00"},
            {{12, 3, 18}, V(1.3,0,-14), V(1.3,0,26), "1.30,0.00,-14.00 4.50,0.00,-2.00 4.50,3.00,1.00J 3.50,3.00,11.00 3.50,0.00,14.00J 1.30,0.00,26.00"},
            {{12, 6, 9}, V(1.3,0,-4), V(1.3,0,16), "1.30,0.00,-4.00 10.28,0.00,-0.78 10.28,0.00,12.78 1.30,0.00,16.00"},
            {{12, 6, 12}, V(1.3,0,-4), V(1.3,0,16), "1.30,0.00,-4.00 1.50,0.00,-2.00 1.50,6.00,1.00J 1.50,6.00,11.00 1.50,0.00,14.00J 1.30,0.00,16.00"},
        } do
            local thick,height,half=table.unpack(case[1])
            local wall=block(V(2*half,height,thick),V(0,height/2,thick/2))
            local way=go(case[2],case[3],{AgentRadius=1,AgentCanJump=true})
            assert(way==case[4],`{way} instead of {case[4]}`)
            wall:Destroy()
        end
        "#
    ));
}
// Searches keep what they know of the ground: a route after a change is the one a search
// that starts anew finds.
#[test]
fn paths_go_by_the_ground_as_it_is_now() {
    test(
        r#"
local V=Vector3.new
local R=Random.new(7)
local parts={}
local function b(s,p) local q=Instance.new("Part") q.Anchored=true q.Size=s q.Position=p q.Parent=workspace return q end
b(V(200,2,200),V(0,-1,0))
for i=1,90 do local w,h,d=R:NextInteger(2,20),R:NextInteger(1,12),R:NextInteger(2,20) parts[i]=b(V(w,h,d),V(R:NextInteger(-90,90),h/2,R:NextInteger(-90,90))) end
local PS=game:GetService("PathfindingService")
local function go(a,c,height,jump) local p=PS:CreatePath({AgentHeight=height,AgentCanJump=jump}) p:ComputeAsync(a,c) local t={} for _,w in p:GetWaypoints() do t[#t+1]=tostring(w.Position)..w.Action.Name end return table.concat(t," ") end
local wrong,n=0,0
for i=1,50 do
    local a,c=V(R:NextInteger(-90,90),3,R:NextInteger(-90,90)),V(R:NextInteger(-90,90),3,R:NextInteger(-90,90))
    local kept=go(a,c,5,i%2==0)
    -- five other heights push out what was known
    for h=6,11 do go(V(0,3,0),V(1,3,1),h,false) end
    if go(a,c,5,i%2==0)~=kept then wrong+=1 end n+=1
    local p=parts[R:NextInteger(1,#parts)]
    if i%5==0 then p.CanCollide=not p.CanCollide elseif i%7==0 then p.Parent=if p.Parent then nil else workspace else p.Position+=V(R:NextInteger(-12,12),0,R:NextInteger(-12,12)) end
end
assert(wrong==0,`{wrong} of {n} routes went by old ground`)
"#,
    );
}
#[test]
fn airborne_endpoints_need_actual_ground() {
    route_test(
        r#"
 part(V(0,-1,0),V(50,2,16))
 local w=plan(V(-16,22,0),V(16,19,0),false,true)
 assert(math.abs(w[#w].Position.Y)<0.01)
 -- Off the floor's side the nearest edge will do, as in Studio.
 w=plan(V(0,3,0),V(36,22,0),true,true)
 assert(w[#w].Position==V(25,0,0),tostring(w[#w].Position))
 plan(V(0,3,0),V(16,120,0),true,false)
 "#,
    );
}
#[test]
fn ramp_and_stairs_allow_walking() {
    route_test(
        r#"
 local ramp=part(V(0,0,0),V(44,2,8))
 ramp.CFrame=CFrame.Angles(0,0,math.atan(0.25))
 local w=plan(V(-16,0,0),V(16,8,0),false,true)
 assert(math.abs(w[#w].Position.Y-5)<=1,tostring(w[#w].Position))
 ramp:Destroy()
 for i=0,9 do part(V(i*3,i-1,0),V(3,2,9)) end
 plan(V(0,3,0),V(27,12,0),false,true)
 "#,
    );
}
#[test]
fn bridge_requires_revisiting_a_cell_on_another_floor() {
    route_test(
        r#"
 part(V(0,-1,0),V(64,2,12))
 part(V(0,8.5,0),V(24,1,12))
 local a,b=V(0,3,0),V(0,12,0)
 plan(a,b,true,false)
 local w=plan(b,a,true,true)
 local outside=false
 for _,p in w do if math.abs(p.Position.X)>12 or math.abs(p.Position.Z)>6 then outside=true end end
 assert(outside,"drop passed through bridge")
 -- A jump 5 up crosses 3 studs, not 4, and with ground between only from the side that
 -- comes first along x, as seen in Studio on 2026-12-23.
 local step=part(V(-22,2,0),V(12,4,12))
 plan(a,b,true,false)
 step.Position=V(21,2,0)
 plan(a,b,true,false)
 step.Position=V(-21,2,0)
 plan(a,b,false,false)
 local steps=plan(a,b,true,true)
 local jumped=false
 for _,p in steps do if p.Action==Enum.PathWaypointAction.Jump then assert(p.Label=="Jump") jumped=true elseif p.Label~="Plastic" then error(p.Label) end end
 assert(jumped)
 "#,
    );
}
#[test]
fn jumps_require_headroom_and_landings() {
    route_test(
        r#"
 part(V(-8,-1,0),V(16,2,8))
 part(V(8,2,0),V(16,4,8))
 local a,b=V(-10,3,0),V(10,7,0)
 plan(a,b,false,false)
 plan(a,b,true,true)
 part(V(-8,6,0),V(16,1,10))
 plan(a,b,true,false)
 "#,
    );
}
#[test]
fn a_gap_is_not_a_walkable_segment() {
    route_test(
        r#"
 part(V(-9,-1,0),V(14,2,8))
 part(V(9,-1,0),V(14,2,8))
 local a,b=V(-10,3,0),V(10,3,0)
 plan(a,b,false,false)
 local points=plan(a,b,true,true)
 for _,p in points do if p.Action==Enum.PathWaypointAction.Jump then return end end
 error("gap needs a jump waypoint")
 "#,
    );
}
#[test]
fn thin_platform_centers_are_supported_but_solid_walls_are_not() {
    route_test(
        r#"
    part(V(0,-1,0),V(48,2,16))
    part(V(12,0.75,0),V(8,1.5,8))
    plan(V(-12,3,0),V(12,0.75,0),false,false)
    local points=plan(V(-12,3,0),V(12,0.75,0),true,true)
    -- Heights are whole studs, rounded up.
    assert(points[#points].Position.Y==2)
    part(V(0,7,0),V(1,14,30))
    -- A point inside a thin wall is the nearest one beside it.
    plan(V(0.2,3,0),V(12,3,0),true,true)
    plan(V(-12,3,0),V(0.2,3,0),true,false)
    plan(V(-0.75,3,0),V(12,3,0),true,false)
    plan(V(-0.75,3,0),V(-12,3,0),true,true)
    "#,
    )
}
#[test]
fn cannot_leap_a_wide_void_or_walk_through_a_low_ceiling() {
    route_test(
        r#"
    part(V(-12,-1,0),V(16,2,12))
    part(V(12,-1,0),V(16,2,12))
    local a,b=V(-10,3,0),V(10,3,0)
    plan(a,b,true,false)
    part(V(0,-1,0),V(8,2,12))
    part(V(0,7,0),V(4,6,16))
    plan(a,b,true,false)
    "#,
    )
}
#[test]
fn jumping_over_a_gap_requires_clearance_above_the_route() {
    route_test(
        r#"
    part(V(-9,-1,0),V(14,2,8))
    part(V(9,-1,0),V(14,2,8))
    local a,b=V(-10,3,0),V(10,3,0)
    part(V(0,8,0),V(12,5,12))
    plan(a,b,true,false)
    "#,
    );
}
#[test]
fn humanoid_follows_jump_waypoint_to_platform() {
    test(include_str!("../examples/jump.test.luau"));
}
#[test]
fn models_move_up_past_obstructions_translate_and_break_joints() {
    test(
        r#"
 local V=Vector3.new
 local function part(size, cf, parent)
  local p=Instance.new("Part") p.Size=size p.CFrame=cf p.Anchored=true p.Parent=parent return p
 end
 local model=Instance.new("Model")
 local turn=CFrame.Angles(0,math.rad(45),0)
 local a=part(V(4,4,4),CFrame.new(-20,10,0)*turn,model)
 local b=part(V(2,2,2),a.CFrame*CFrame.new(0,3,0),model)
 model.PrimaryPart=a model.Parent=workspace
 part(V(10,10,10),CFrame.new(0,10,0),workspace)
 model:MoveTo(V(0,10,0))
 assert((a.Position-V(0,17,0)).Magnitude<1e-3 and (b.Position-V(0,20,0)).Magnitude<1e-3, tostring(a.Position))
 assert(a.CFrame.LookVector:Dot(turn.LookVector)>0.999)
 model:MoveTo(V(30,10,0))
 assert((a.Position-V(30,10,0)).Magnitude<1e-3 and (b.Position-V(30,13,0)).Magnitude<1e-3)
 -- One that cannot collide is no obstruction, as a Studio playtest showed.
 local ghost=part(V(10,10,10),CFrame.new(45,10,0),workspace) ghost.CanCollide=false
 model:MoveTo(V(45,10,0))
 assert((a.Position-V(45,10,0)).Magnitude<1e-3, tostring(a.Position))
 workspace.Terrain:FillBlock(CFrame.new(60,0,0),V(20,8,20),Enum.Material.Grass)
 -- Terrain's surface lies 2 studs above the voxels it fills. It holds up a model that
 -- crosses it, and not one wholly inside.
 task.wait()
 model:MoveTo(V(60,3,0))
 assert((a.Position-V(60,8,0)).Magnitude<1e-3, tostring(a.Position))
 model:MoveTo(V(60,0,0))
 assert((a.Position-V(60,0,0)).Magnitude<1e-3, tostring(a.Position))
 model:TranslateBy(V(0,-4,1))
 assert((a.Position-V(60,-4,1)).Magnitude<1e-3 and (b.Position-V(60,-1,1)).Magnitude<1e-3)
 assert(a.CFrame.LookVector:Dot(turn.LookVector)>0.999)
 local loose=Instance.new("Model") local p=part(V(1,1,1),CFrame.new(),loose)
 loose:MoveTo(V(5,5,5)) assert(p.Position==Vector3.zero)
 loose:TranslateBy(V(1,0,0)) assert(p.Position==V(1,0,0))
 local ok,err=pcall(function() model:MoveTo(5) end) assert(not ok and err:find("Unable to cast double to Vector3"))
 ok,err=pcall(function() model:TranslateBy() end) assert(not ok and err:find("Argument 1 missing or nil"))
 ok,err=pcall(function() return model:FindFirstDescendant("x") end)
 assert(not ok and err:find("FindFirstDescendant is not enabled"))

 local weld=Instance.new("Weld") weld.Part0=a weld.Part1=b weld.Parent=a
 local motor=Instance.new("Motor6D") motor.Part0=a motor.Part1=b motor.Parent=b
 local constraint=Instance.new("WeldConstraint") constraint.Part0=a constraint.Part1=b constraint.Parent=model
 local outside=part(V(1,1,1),CFrame.new(100,0,0),workspace)
 local external=Instance.new("Weld") external.Part0=outside external.Part1=a external.Parent=outside
 local unrelated=Instance.new("Weld") unrelated.Part0=outside unrelated.Parent=outside
 local nocollide=Instance.new("NoCollisionConstraint") nocollide.Part0=a nocollide.Part1=b nocollide.Parent=model
 local h=Instance.new("Humanoid") h.Parent=model
 local died=false h.Died:Connect(function() died=true end)
 model:BreakJoints()
 assert(not weld.Parent and not motor.Parent and not constraint.Parent and not external.Parent)
 assert(unrelated.Parent==outside and nocollide.Parent==model)
 -- A humanoid that had a neck dies at the next step, and this one had none.
 task.wait(0.1) assert(h.Health==100 and not died)
 local body=Instance.new("Model") local head=part(V(2,1,1),CFrame.new(200,1.5,0),body) head.Name="Head"
 local torso=part(V(2,2,1),CFrame.new(200,0,0),body) torso.Name="Torso" head.Anchored=false
 local neck=Instance.new("Motor6D") neck.Part0=torso neck.Part1=head neck.C0=CFrame.new(0,1.5,0) neck.Parent=torso
 h=Instance.new("Humanoid") h.Parent=body body.Parent=workspace
 body:BreakJoints() assert(h.Health==100) task.wait(0.1) assert(h.Health==0)
 local kept=Instance.new("Model") local k0=part(V(1,1,1),CFrame.new(),kept) local k1=part(V(1,1,1),CFrame.new(),kept)
 local keep=Instance.new("Weld") keep.Part0=k0 keep.Part1=k1 keep.Parent=k0
 kept:BreakJoints() assert(keep.Parent==k0)
 "#,
    );
}
#[test]
fn part_orientation_extents_and_model_pivots() {
    test(
        r#"
 local V=Vector3.new
 local function near(a,b,e) return (a-b).Magnitude<(e or 2e-3) end
 -- Values from Roblox Studio.
 local p=Instance.new("Part")
 p.CFrame=CFrame.new(1,2,3)*CFrame.fromOrientation(math.rad(10),math.rad(20),math.rad(30))
 assert(p.Orientation==V(10,20,30), tostring(p.Orientation))
 assert(near(p.Rotation,V(10.628,19.683,26.384)), tostring(p.Rotation))
 p.Rotation=V(10,20,30)
 assert(near(p.Orientation,V(9.391,20.284,33.451)) and p.Position==V(1,2,3))
 p.Orientation=V(400,-200,30)
 assert(near(p.Orientation,V(40,160,30)) and near(p.Rotation,V(138.237,15.189,-136.832)))
 local moved=0 p:GetPropertyChangedSignal("CFrame"):Connect(function() moved+=1 end)
 p.Orientation=V(0,90,0) assert(moved==1 and near(p.CFrame.LookVector,V(-1,0,0),1e-4))
 assert(p.ExtentsCFrame==p.CFrame and p.ExtentsSize==p.Size and p.CenterOfMass==V(0,0,0))
 assert(p.CurrentPhysicalProperties==PhysicalProperties.new(Enum.Material.Plastic))
 p.CustomPhysicalProperties=PhysicalProperties.new(2,0.5,0.2)
 assert(p.CurrentPhysicalProperties==PhysicalProperties.new(2,0.5,0.2))
 assert(p.LocalTransparencyModifier==0 and p.ReceiveAge==0 and p.ResizeIncrement==1)
 local hidden=0 p:GetPropertyChangedSignal("LocalTransparencyModifier"):Connect(function() hidden+=1 end)
 p.LocalTransparencyModifier=0.5 assert(p.LocalTransparencyModifier==0.5 and hidden==1)
 assert(p.ResizeableFaces==Faces.new(Enum.NormalId.Right,Enum.NormalId.Top,Enum.NormalId.Back,Enum.NormalId.Left,Enum.NormalId.Bottom,Enum.NormalId.Front))
 for _,key in {"ExtentsCFrame","ExtentsSize","CenterOfMass","CurrentPhysicalProperties","ReceiveAge","ResizeIncrement","ResizeableFaces"} do
  local ok,err=pcall(function() p[key]=p[key] end)
  assert(not ok and err:find(`Unable to assign property {key}. Property is read only`), err)
 end
 local ok,err=pcall(function() p.Orientation=5 end)
 assert(not ok and err:find("Unable to assign property Orientation. Vector3 expected, got number"), err)
 local w=Instance.new("WedgePart") w.Size=V(4,6,8)
 assert(near(w.CenterOfMass,V(0,-1,4/3),1e-5) and w.ExtentsSize==V(4,6,8))
 local c=Instance.new("CornerWedgePart") assert(near(c.CenterOfMass,V(0.25,-0.5,-0.25),1e-5))
 local cyl=Instance.new("Part") cyl.Shape=Enum.PartType.Cylinder cyl.Size=V(6,3,4) assert(cyl.ExtentsSize==V(6,3,3))
 local t=Instance.new("TrussPart") assert(t.ResizeIncrement==2)
 t.Size=V(2,10,2) assert(t.ResizeableFaces==Faces.new(Enum.NormalId.Top,Enum.NormalId.Bottom))
 local e=Instance.new("Explosion") assert(e.LocalTransparencyModifier==0)

 -- A new model pivots on its bounding box until its pivot is set.
 local m=Instance.new("Model")
 assert(m.WorldPivot==CFrame.identity and m:GetPivot()==CFrame.identity)
 local a=Instance.new("Part") a.CFrame=CFrame.new(7,0,0) a.Parent=m
 local b=Instance.new("Part") b.CFrame=CFrame.new(-7,0,0) b.Parent=m
 assert(m.WorldPivot==CFrame.identity and m:GetPivot()==CFrame.identity)
 b.CFrame=CFrame.new(-3,0,0) assert(m:GetPivot().Position==V(2,0,0))
 m:PivotTo(CFrame.new(0,10,0))
 assert(a.Position==V(5,10,0) and b.Position==V(-5,10,0) and m.WorldPivot==CFrame.new(0,10,0))
 b.CFrame=CFrame.new(-50,0,0) assert(m:GetPivot()==CFrame.new(0,10,0))
 -- As in Studio, TranslateBy leaves a set pivot, and MoveTo moves one that follows twice.
 m:TranslateBy(V(1,0,0)) assert(m.WorldPivot==CFrame.new(0,10,0) and a.Position==V(6,10,0))
 assert(m:Clone().WorldPivot==CFrame.new(0,10,0))
 m.PrimaryPart=a a.PivotOffset=CFrame.new(0,1,0)
 m.WorldPivot=CFrame.new(3,3,3)
 assert(m.WorldPivot==CFrame.new(3,3,3) and m:GetPivot()==a.CFrame*CFrame.new(0,1,0))
 ok,err=pcall(function() m.WorldPivot=5 end)
 assert(not ok and err:find("CoordinateFrame expected, got number"), err)
 local placed=Instance.new("Model") local q=Instance.new("Part") q.Anchored=true q.CFrame=CFrame.new(4,0,0) q.Parent=placed
 placed.Parent=workspace placed:MoveTo(V(20,0,0))
 assert(q.Position==V(20,0,0) and placed.WorldPivot==CFrame.new(36,0,0))
 "#,
    );
}
#[test]
fn attachment_frames_follow_the_parent() {
    test(
        r#"
 local V=Vector3.new
 local function near(a,b) return (a-b).Magnitude<2e-3 end
 -- Values from Roblox Studio.
 local part=Instance.new("Part") part.CFrame=CFrame.new(10,0,0)*CFrame.Angles(0,math.rad(90),0)
 local a=Instance.new("Attachment")
 assert(a.WorldPosition==V(0,0,0) and a.Axis==V(1,0,0) and a.SecondaryAxis==V(0,1,0) and a.WorldAxis==V(1,0,0))
 a.CFrame=CFrame.new(1,2,3)*CFrame.fromOrientation(math.rad(10),math.rad(20),math.rad(30))
 assert(a.Position==V(1,2,3) and near(a.Orientation,V(10,20,30)) and a.WorldPosition==V(1,2,3))
 a.Parent=part
 assert(near(a.WorldPosition,V(13,2,-1)) and near(a.WorldOrientation,V(10,110,30)))
 assert(near(a.WorldAxis,V(-0.2146,0.4924,-0.8435)) and near(a.WorldSecondaryAxis,V(0.3123,0.8529,0.4184)))
 assert(near(a.Axis,V(0.8435,0.4924,-0.2146)) and near(a.SecondaryAxis,V(-0.4184,0.8529,0.3123)))
 assert(a.WorldCFrame==part.CFrame*a.CFrame)
 a.Axis=V(1,1,0)
 assert(near(a.Axis,V(0.7071,0.7071,0)) and near(a.SecondaryAxis,V(-0.6679,0.6679,0.3282)) and a.Position==V(1,2,3))
 a.SecondaryAxis=V(0,0,2) assert(near(a.Axis,V(0.7071,0.7071,0)) and near(a.SecondaryAxis,V(0,0,1)))
 a.WorldPosition=V(10,5,0) assert(near(a.Position,V(0,5,0)) and near(a.WorldPosition,V(10,5,0)))
 a.WorldOrientation=V(0,0,0) assert(near(a.Orientation,V(0,-90,0)) and near(a.WorldCFrame.LookVector,V(0,0,-1)))
 a.Orientation=V(370,0,0) assert(near(a.Orientation,V(10,0,0)))
 a.Axis=V(0,0,0) assert(near(a.Axis,V(1,0,0)))
 a.Axis=V(0,1,0) assert(near(a.Axis,V(0,1,0)) and near(a.SecondaryAxis,V(0,0,1)))
 a.WorldAxis=V(0,0,-1) assert(near(a.Axis,V(1,0,0)))
 a.WorldCFrame=CFrame.new(0,0,0) assert(near(a.Position,V(0,0,-10)) and near(a.WorldPosition,V(0,0,0)))
 local moves=0 a:GetPropertyChangedSignal("CFrame"):Connect(function() moves+=1 end)
 a.Position=V(0,5,0) assert(moves==1)
 -- Attachments and bones under an attachment or bone take its world frame.
 local inner=Instance.new("Attachment") inner.Parent=a inner.Position=V(0,1,0)
 assert(near(inner.WorldPosition,a.WorldCFrame*V(0,1,0)))
 local bone=Instance.new("Bone") bone.Parent=part bone.Position=V(0,1,0)
 local child=Instance.new("Attachment") child.Parent=bone child.Position=V(0,0,1)
 assert(near(bone.WorldPosition,V(10,1,0)) and near(child.WorldPosition,V(11,1,0)))
 local ok,err=pcall(function() a.WorldPosition=CFrame.new() end)
 assert(not ok and err:find("Unable to assign property WorldPosition. Vector3 expected, got CFrame"), err)
 "#,
    );
}
#[test]
fn explosions_hit_parts_break_joints_and_kill_unprotected_characters() {
    test(
        r#"
 local p = game.Players:GetPlayers()[1]
 p:LoadCharacter()
 local character = p.Character
 character:PivotTo(CFrame.new(0, 3, 0))
 local function block(name, pos)
     local part = Instance.new("Part")
     part.Name, part.Size, part.Position, part.Anchored, part.Parent = name, Vector3.new(2, 2, 2), pos, true, workspace
     return part
 end
 local near, far, out = block("Near", Vector3.new(0, 3, 6)), block("Far", Vector3.new(0, 3, 12)), block("Out", Vector3.new(0, 3, 40))
 local function weld(a, b)
     local w = Instance.new("WeldConstraint")
     w.Part0, w.Part1, w.Parent = a, b, a
     return w
 end
 local w1, w2, w3 = weld(near, far), weld(far, out), weld(out, block("Other", Vector3.new(0, 3, 50)))
 local rope = Instance.new("RopeConstraint")
 rope.Parent = near
 -- It goes off at the next resumption point, so Hit can be connected after parenting.
 local e = Instance.new("Explosion")
 e.BlastRadius, e.DestroyJointRadiusPercent = 10, 0.5
 local hits = {}
 e.Parent = workspace
 e.Position = Vector3.new(0, 3, 8)
 e.Hit:Connect(function(part, distance) table.insert(hits, part.Name .. " " .. math.round(distance)) end)
 assert(#hits == 0)
 task.wait()
 assert(hits[1] == "Near 2" and hits[2] == "Far 4" and #hits == 18, table.concat(hits, ","))
 assert(not w1.Enabled and w1.Parent and not w2.Enabled and w3.Enabled and rope.Parent == near)
 assert(character.Humanoid.Health == 100 and e.Parent == workspace)
 task.wait(2.1)
 assert(e.Parent == nil, "it leaves the tree without being destroyed")
 -- Within the destroy radius the neck breaks, unless a ForceField protects the model.
 local function blast(at, pressure)
     character:PivotTo(CFrame.new(0, 3, 0))
     local b = Instance.new("Explosion")
     b.Position, b.BlastRadius = at, 6
     b.BlastPressure = pressure or b.BlastPressure
     local n = 0
     b.Hit:Connect(function() n += 1 end)
     b.Parent = workspace
     task.wait()
     return n
 end
 local shield = Instance.new("ForceField")
 shield.Parent = character
 assert(blast(Vector3.new(0, 3, 0)) > 0 and character.Humanoid.Health == 100)
 shield:Destroy()
 assert(blast(Vector3.new(0, 3, 0), 0) > 0 and character.Humanoid.Health == 100, "no pressure, no damage")
 blast(Vector3.new(0, 3, 0))
 assert(character.Humanoid.Health == 0)
 -- Outside a Workspace nothing is hit; a client's own explosion hits its copies only.
 local stored = Instance.new("Explosion")
 local storedHits = 0
 stored.Hit:Connect(function() storedHits += 1 end)
 stored.Position, stored.Parent = Vector3.new(0, 3, 40), game:GetService("ReplicatedStorage")
 task.wait()
 assert(storedHits == 0)
 headless.sync()
 local got = headless.client(p, [[
     local e = Instance.new("Explosion")
     e.Position, e.BlastRadius = Vector3.new(0, 3, 45), 6
     local names = {}
     e.Hit:Connect(function(part) table.insert(names, part.Name) end)
     e.Parent = workspace
     task.wait()
     return table.concat(names, ",")
 ]])
 assert(got == "Out,Other", got)
 assert(w3.Parent == out, "a client explosion breaks nothing on the server")
 task.wait(2)
 assert(stored.Parent == nil)
 "#,
    );
}

#[test]
fn explosions_push_loose_parts_away_from_the_blast() {
    test(
        r#"
 local V = Vector3.new
 workspace.Gravity = 0
 local function part(at, size, props)
     local q = Instance.new("Part")
     q.Size, q.Position = size, at
     for k, v in props or {} do q[k] = v end
     q.Parent = workspace
     return q
 end
 local function near(a, b, d) return (a - b).Magnitude < (d or 0.01) end
 local function blast(at, props)
     local e = Instance.new("Explosion")
     e.Position, e.BlastRadius, e.DestroyJointRadiusPercent = at, 20, 0
     for k, v in props or {} do e[k] = v end
     local hit = {}
     e.Hit:Connect(function(p) hit[p] = true end)
     e.Parent = workspace
     task.wait()
     return hit
 end
 -- Each part speeds away by the same impulse at any distance: BlastPressure * r^2 / 4560,
 -- with r its bounding sphere's radius, as measured in Studio.
 local o = V(0, 100, 0)
 local close = part(o + V(4, 0, 0), V(2, 2, 2))
 local far = part(o + V(0, 0, -16), V(2, 2, 2))
 local heavy = part(o + V(-8, 0, 0), V(2, 2, 2), { CustomPhysicalProperties = PhysicalProperties.new(10, 0.3, 0.5) })
 local ball = part(o + V(0, 8, 0), V(2, 2, 2), { Shape = Enum.PartType.Ball })
 local rod = part(o + V(6, 0, 6), V(1, 1, 4))
 local ghost = part(o + V(0, -6, 0), V(2, 2, 2), { CanCollide = false, CanQuery = false })
 local fixed = part(o + V(0, 0, 8), V(2, 2, 2), { Anchored = true })
 local beyond = part(o + V(30, 0, 0), V(2, 2, 2))
 task.wait(0.1)
 local hit = blast(o)
 local J = 500000 * 3 / 4560
 assert(near(close.AssemblyLinearVelocity, V(J / 5.6, 0, 0)), tostring(close.AssemblyLinearVelocity))
 assert(near(far.AssemblyLinearVelocity, V(0, 0, -J / 5.6)), tostring(far.AssemblyLinearVelocity))
 assert(near(heavy.AssemblyLinearVelocity * heavy.AssemblyMass, V(-J, 0, 0), 0.05))
 assert(near(ball.AssemblyLinearVelocity * ball.AssemblyMass, V(0, 500000 / 4560, 0), 0.05))
 assert(near(rod.AssemblyLinearVelocity * rod.AssemblyMass, V(1, 0, 1).Unit * (500000 * 4.5 / 4560), 0.05))
 -- And spins about that direction with half the impulse times r.
 local spin = J * math.sqrt(3) / 2 / (5.6 * 8 / 12)
 assert(near(close.AssemblyAngularVelocity, V(spin, 0, 0), 0.1), tostring(close.AssemblyAngularVelocity))
 assert(near(far.AssemblyAngularVelocity, V(0, 0, -spin), 0.1))
 -- Parts it cannot find, anchored parts and parts out of range stay.
 assert(not hit[ghost] and ghost.AssemblyLinearVelocity == V(0, 0, 0))
 assert(hit[fixed] and fixed.Position == o + V(0, 0, 8))
 assert(not hit[beyond] and beyond.AssemblyLinearVelocity == V(0, 0, 0))
 for _, q in { close, far, heavy, ball, rod, ghost, beyond } do q:Destroy() end

 -- A welded pair takes the impulses of the parts in range, at their positions.
 local o2 = V(200, 100, 0)
 local a = part(o2 + V(18, 0, 0), V(2, 2, 2))
 local b = part(o2 + V(24, 0, 0), V(2, 2, 2))
 local weld = Instance.new("WeldConstraint")
 weld.Part0, weld.Part1, weld.Parent = a, b, a
 task.wait(0.1)
 blast(o2)
 assert(near(a.AssemblyLinearVelocity, V(J / 11.2, 0, 0)) and weld.Parent == a, tostring(a.AssemblyLinearVelocity))
 a:Destroy() b:Destroy()
 -- Joints the blast breaks let each piece fly on its own.
 local c = part(o2 + V(5, 0, 0), V(2, 2, 2))
 local d = part(o2 + V(5, 0, 4), V(2, 2, 2))
 weld = Instance.new("WeldConstraint")
 weld.Part0, weld.Part1, weld.Parent = c, d, c
 task.wait(0.1)
 blast(o2, { DestroyJointRadiusPercent = 1 })
 assert(weld.Parent == c and not weld.Enabled, "a broken weld stays, disabled")
 assert(near(c.AssemblyLinearVelocity, V(J / 5.6, 0, 0)), tostring(c.AssemblyLinearVelocity))
 assert(near(d.AssemblyLinearVelocity, V(5, 0, 4).Unit * (J / 5.6)), tostring(d.AssemblyLinearVelocity))
 c:Destroy() d:Destroy()
 -- No pressure, no push; a part centered on the blast goes up.
 local still = part(o2 + V(4, 0, 0), V(2, 2, 2))
 local centered = part(o2, V(2, 2, 2))
 task.wait(0.1)
 blast(o2, { BlastPressure = 0 })
 assert(still.AssemblyLinearVelocity == V(0, 0, 0) and centered.AssemblyLinearVelocity == V(0, 0, 0))
 still:Destroy()
 blast(o2)
 assert(near(centered.AssemblyLinearVelocity, V(0, J / 5.6, 0)), tostring(centered.AssemblyLinearVelocity))
 centered:Destroy()

 -- Characters are pushed too; a ForceField saves their lives, not their footing.
 workspace.Gravity = 196.2
 local floor = part(V(0, -0.5, 400), V(200, 1, 200), { Anchored = true })
 local p = game.Players:GetPlayers()[1]
 p:LoadCharacter()
 local character = p.Character
 character:PivotTo(CFrame.new(0, 3, 400))
 Instance.new("ForceField").Parent = character
 task.wait(1)
 local root = character.HumanoidRootPart
 blast(V(-4, 3, 400), { BlastRadius = 10 })
 assert(root.AssemblyLinearVelocity.X > 20 and character.Humanoid.Health == 100, tostring(root.AssemblyLinearVelocity))
 task.wait(0.5)
 assert(root.Position.X > 3, tostring(root.Position))
 floor:Destroy()
 "#,
    );
}
#[test]
fn explosions_carve_craters_in_terrain_but_not_water() {
    test(
        r#"
 local V=Vector3.new
 local t=workspace.Terrain
 t:FillRegion(Region3.new(V(-40,0,-40), V(40,8,40)), 4, Enum.Material.Sand)
 t:FillRegion(Region3.new(V(-8,8,-8), V(8,12,8)), 4, Enum.Material.Water)
 t:FillBlock(CFrame.new(0,-10,0), V(200,20,200), Enum.Material.Grass)
 t:FillBlock(CFrame.new(60,2,0), V(4,4,4), Enum.Material.Rock)
 local box=Region3.new(V(-40,0,-40), V(40,12,40))
 local function count(m)
  local n, mats = 0, t:ReadVoxels(box, 4)
  for i=1,#mats do for j=1,#mats[i] do for k=1,#mats[i][j] do
   if mats[i][j][k]==m then n+=1 end
  end end end
  return n
 end
 assert(count(Enum.Material.Sand)==800 and count(Enum.Material.Water)==16)
 local function blast(at, radius, kind, pressure)
  local e=Instance.new("Explosion") e.Position=at e.BlastRadius=radius e.DestroyJointRadiusPercent=0
  if kind then e.ExplosionType=kind end
  if pressure then e.BlastPressure=pressure end
  e.Parent=workspace
  task.wait()
 end
 -- NoCraters, or no pressure, leaves the terrain alone.
 blast(V(0,6,0), 12, Enum.ExplosionType.NoCraters)
 blast(V(0,6,0), 12, nil, 0)
 assert(count(Enum.Material.Sand)==800)
 -- A crater is a ball of Air, whose edge leaves voxels partly full. Water stays.
 blast(V(0,6,0), 12)
 local left=count(Enum.Material.Sand)
 assert(left<800 and left>700 and count(Enum.Material.Water)==16, left)
 local hit=workspace:Raycast(V(20,30,20), V(0,-60,0))
 assert(hit and hit.Material==Enum.Material.Sand, "cells outside the radius stay")
 hit=workspace:Raycast(V(0,7,0), V(0,-60,0))
 -- The crater cuts into the block below too, whose surface lies 2 studs above its
 -- voxels.
 assert(hit and hit.Material==Enum.Material.Grass and math.abs(hit.Position.Y+3.672)<0.01, tostring(hit and hit.Position))
 local below=Region3.new(V(-40,-20,-40), V(40,0,40))
 local n, mats=0, t:ReadVoxels(below, 4)
 for i=1,#mats do for j=1,#mats[i] do for k=1,#mats[i][j] do
  if mats[i][j][k]==Enum.Material.Grass then n+=1 end
 end end end
 assert(n==20*5*20-4, n)
 assert(workspace:Raycast(V(-60,30,-60), V(0,-60,0)).Position.Y==2, "the block outside stays")
 assert(workspace:Raycast(V(30,30,30), V(0,-60,0)).Position.Y==10, "sand beyond the crater stays")
 assert(workspace:Raycast(V(60,20,0), V(0,-30,0)).Material==Enum.Material.Rock)
 blast(V(60,2,0), 6, Enum.ExplosionType.Craters)
 -- The rock goes, and so does some of the Grass below.
 assert(math.abs(workspace:Raycast(V(60,20,0), V(0,-30,0)).Position.Y+1.094)<0.01)
 "#,
    );
}
// Edits that cross a Fill primitive change the part inside, and an Air fill empties
// the terrain inside it, cells and primitives alike.
#[test]
fn terrain_edits_cut_into_fill_primitives() {
    test(
        r#"
 local V, M = Vector3.new, Enum.Material
 local t = workspace.Terrain
 local down = V(0, -40, 0)
 local function at(x, z)
  return workspace:Raycast(V(x, 20, z), down)
 end
 t:FillBlock(CFrame.new(0, -2, 0), V(40, 4, 40), M.Grass)
 t:FillBall(V(30, 0, 30), 6, M.Rock)
 task.wait()
 local region = Region3.new(V(0, -4, 0), V(20, 0, 20))
 -- Only the Grass changes, and only inside the region.
 t:ReplaceMaterial(region, 4, M.Grass, M.Sand)
 task.wait()
 assert(at(10, 10).Material == M.Sand and at(10, 10).Position.Y == 2)
 assert(at(-10, -10).Material == M.Grass and at(-10, -10).Position.Y == 2)
 local mats, occs = t:ReadVoxels(Region3.new(V(-4, -4, -4), V(4, 0, 4)), 4)
 assert(mats[1][1][1] == M.Grass and mats[2][1][2] == M.Sand and occs[2][1][2] == 1)
 assert(at(30, 30).Material == M.Rock and math.abs(at(30, 30).Position.Y - 6.607) < 0.001)
 -- An Air fill cuts a hole through a primitive and the cells under it.
 t:FillBlock(CFrame.new(-10, -2, -10), V(8, 4, 8), M.Air)
 task.wait()
 assert(at(-10, -10) == nil and at(-18, -10).Material == M.Grass)
 t:FillBlock(CFrame.new(10, -2, 10), V(8, 4, 8), M.Air)
 task.wait()
 assert(at(10, 10) == nil and at(18, 10).Material == M.Sand)
 -- A cell keeps the share of its volume outside the fill, water included.
 t:FillRegion(Region3.new(V(40, 0, 0), V(44, 4, 4)), 4, M.Rock)
 t:FillBlock(CFrame.new(42, 3, 2), V(4, 2, 4), M.Air)
 task.wait()
 mats, occs = t:ReadVoxels(Region3.new(V(40, 0, 0), V(44, 4, 4)), 4)
 assert(mats[1][1][1] == M.Rock and math.abs(occs[1][1][1] - 0.5) < 0.006 and at(42, 2).Position.Y < 3)
 t:FillBlock(CFrame.new(62, 2, 2), V(12, 4, 4), M.Water)
 t:FillBlock(CFrame.new(62, 2, 2), V(4, 4, 4), M.Air)
 task.wait()
 assert(at(62, 2) == nil and at(58, 2).Material == M.Water and at(66, 2).Material == M.Water)
 -- A primitive wholly inside an Air fill goes without leaving cells.
 local before = t:CountCells()
 t:FillBlock(CFrame.new(-60, 2, 0), V(4, 4, 4), M.Rock)
 task.wait()
 assert(at(-60, 0).Material == M.Rock)
 t:FillBlock(CFrame.new(-60, 2, 0), V(12, 12, 12), M.Air)
 task.wait()
 assert(at(-60, 0) == nil and t:CountCells() == before)
 "#,
    );
}
// Solid and Water fills overwrite the terrain inside them, cell by cell as Studio's
// fills do, and older Fill primitives make way for them.
#[test]
fn fills_overwrite_the_terrain_inside_them() {
    test(
        r#"
 local V, M = Vector3.new, Enum.Material
 local t = workspace.Terrain
 local function near(a, b) return math.abs(a - b) < 0.006 end
 local cell = Region3.new(V(4, 4, 4), V(8, 8, 8))
 -- Each case writes a cell's solid, its occupancy and its water, fills the bottom h
 -- studs of it, and reads back what Studio read after the same steps.
 local cases = {
  { M.Rock, 0.5, 0, M.Grass, 1, M.Rock, 0.5, 0 },
  { M.Rock, 0.5, 0, M.Grass, 2, M.Grass, 0.5, 0 },
  { M.Rock, 0.25, 0, M.Grass, 3, M.Grass, 0.75, 0 },
  { M.Rock, 1, 0, M.Grass, 3, M.Rock, 1, 0 },
  { M.Air, 0, 1, M.Rock, 3, M.Air, 0, 1 },
  { M.Air, 0, 0.5, M.Rock, 2, M.Rock, 0.5, 0 },
  { M.Rock, 0.5, 1, M.Grass, 2, M.Grass, 0.5, 1 },
  { M.Rock, 0.5, 1, M.Grass, 4, M.Grass, 1, 0 },
  { M.Rock, 0.5, 0, M.Water, 1, M.Rock, 0.5, 0.25 },
  { M.Rock, 1, 0, M.Water, 4, M.Rock, 1, 0 },
  { M.Air, 0, 0.5, M.Water, 1, M.Air, 0, 0.5 },
  { M.Rock, 0.75, 0, M.Air, 3, M.Air, 0, 0 },
  { M.Rock, 0.75, 0, M.Air, 2, M.Rock, 0.5, 0 },
  { M.Rock, 0.75, 0, M.Air, 1, M.Rock, 0.75, 0 },
  { M.Rock, 0.5, 1, M.Air, 1, M.Rock, 0.5, 1 },
  { M.Rock, 0.5, 1, M.Air, 2, M.Air, 0, 0 },
  { M.Air, 0, 1, M.Air, 2, M.Air, 0, 0.5 },
 }
 for i, c in cases do
  t:Clear()
  t:WriteVoxelChannels(cell, 4, {
   SolidMaterial = { { { c[1] } } }, SolidOccupancy = { { { c[2] } } }, LiquidOccupancy = { { { c[3] } } },
  })
  t:FillBlock(CFrame.new(6, 4 + c[5] / 2, 6), V(4, c[5], 4), c[4])
  local r = t:ReadVoxelChannels(cell, 4, { "SolidMaterial", "SolidOccupancy", "LiquidOccupancy" })
  local m, s, w = r.SolidMaterial[1][1][1], r.SolidOccupancy[1][1][1], r.LiquidOccupancy[1][1][1]
  assert(m == c[6] and near(s, c[7]) and near(w, c[8]), `case {i}: {m} {s} {w}`)
 end
 -- A road filled into the ground takes the surface where it fills whole cells.
 -- The surface lies 2 studs above the voxels filled, and Rock's is uneven.
 t:Clear()
 local down = V(0, -40, 0)
 local function at(x, z)
  task.wait()
  return workspace:Raycast(V(x, 20, z), down)
 end
 t:FillBlock(CFrame.new(0, -5, 0), V(2048, 10, 2048), M.Rock)
 assert(t:CountCells() == 512 * 3 * 512)
 t:FillBlock(CFrame.new(0, -2, 0), V(8, 4, 400), M.Asphalt)
 task.wait()
 assert(at(0, 0).Material == M.Asphalt and at(0, 0).Position.Y == 2)
 assert(at(10, 0).Material == M.Rock and math.abs(at(10, 0).Position.Y - 2) < 1)
 assert(workspace:Raycast(V(0, -30, 0), V(0, 40, 0)).Position.Y < -10)
 assert(t:CountCells() == 512 * 3 * 512)
 -- A road 2 studs deep covers half of each full cell, so the cells keep the ground,
 -- as Studio's do.
 t:FillBlock(CFrame.new(40, -1, 0), V(8, 2, 400), M.Asphalt)
 task.wait()
 assert(at(40, 0).Material == M.Rock and math.abs(at(40, 0).Position.Y - 2) < 1)
 -- The cells a ball fills wholly take its material and those at its edge keep the
 -- ground's. Its cells above the ground add to the count.
 t:FillBall(V(100, 0, 100), 10, M.Grass)
 local n = t:CountCells() - 512 * 3 * 512
 assert(n > 0 and n <= 6 * 3 * 6, n)
 task.wait()
 local mats = t:ReadVoxels(Region3.new(V(88, -4, 88), V(112, 0, 112)), 4)
 assert(mats[3][1][3] == M.Grass and mats[1][1][1] == M.Rock)
 assert(at(100, 100).Material == M.Grass and math.abs(at(150, 150).Position.Y - 2) < 1)
 -- Water never takes a solid's place, whichever was filled first.
 t:Clear()
 t:FillBlock(CFrame.new(0, -10, 0), V(40, 20, 40), M.Rock)
 t:FillBlock(CFrame.new(0, 0, 0), V(20, 20, 20), M.Water)
 local probe = Instance.new("Part")
 probe.Anchored, probe.Size, probe.Parent = true, V(1, 1, 1), workspace
 local sensor = Instance.new("BuoyancySensor")
 sensor.Parent = probe
 local function wet(p)
  probe.Position = p
  return sensor.TouchingSurface
 end
 assert(wet(V(0, 5, 0)) and not wet(V(0, -5, 0)))
 t:FillBlock(CFrame.new(2, 6, 2), V(4, 4, 4), M.Rock)
 assert(not wet(V(2, 6, 2)) and wet(V(-4, 6, -4)))
 task.wait()
 assert(math.abs(at(-6, -6).Position.Y - 10) < 0.05 and at(-6, -6).Material == M.Water, at(-6, -6))
 "#,
    );
}
// ReadVoxels, the cell helpers, counts and copies see Fill primitives as the cells
// Roblox stores for them, and edits that write cells overwrite the primitives.
#[test]
fn fill_primitives_read_and_write_as_voxels() {
    test(
        r#"
 local V, M = Vector3.new, Enum.Material
 local t = workspace.Terrain
 local function near(a, b) return math.abs(a - b) < 0.006 end
 local cell = Region3.new(V(4, 4, 4), V(8, 8, 8))
 local function fill(h, mat)
  t:FillBlock(CFrame.new(6, 4 + h / 2, 6), V(4, h, 4), mat)
 end
 -- Studio's readings for a cell holding a solid and water, filled again from the
 -- bottom h studs, read the same when Fill primitives made the cell. Each case fills
 -- a solid and water so many studs deep, then fills again.
 local cases = {
  { M.Rock, 2, 0, M.Grass, 1, M.Rock, 0.5, 0 },
  { M.Rock, 2, 0, M.Grass, 2, M.Grass, 0.5, 0 },
  { M.Rock, 1, 0, M.Grass, 3, M.Grass, 0.75, 0 },
  { M.Rock, 4, 0, M.Grass, 3, M.Rock, 1, 0 },
  { M.Air, 0, 4, M.Rock, 3, M.Air, 0, 1 },
  { M.Air, 0, 2, M.Rock, 2, M.Rock, 0.5, 0 },
  { M.Rock, 2, 4, M.Grass, 2, M.Grass, 0.5, 1 },
  { M.Rock, 2, 4, M.Grass, 4, M.Grass, 1, 0 },
  { M.Rock, 2, 0, M.Water, 1, M.Rock, 0.5, 0.25 },
  { M.Rock, 4, 0, M.Water, 4, M.Rock, 1, 0 },
  { M.Air, 0, 2, M.Water, 1, M.Air, 0, 0.5 },
  { M.Rock, 3, 0, M.Air, 3, M.Air, 0, 0 },
  { M.Rock, 3, 0, M.Air, 2, M.Rock, 0.5, 0 },
  { M.Rock, 3, 0, M.Air, 1, M.Rock, 0.75, 0 },
  { M.Rock, 2, 4, M.Air, 1, M.Rock, 0.5, 1 },
  { M.Rock, 2, 4, M.Air, 2, M.Air, 0, 0 },
  { M.Air, 0, 4, M.Air, 2, M.Air, 0, 0.5 },
 }
 for i, c in cases do
  t:Clear()
  if c[2] > 0 then
   fill(c[2], c[1])
  end
  if c[3] > 0 then
   fill(c[3], M.Water)
  end
  fill(c[5], c[4])
  local r = t:ReadVoxelChannels(cell, 4, { "SolidMaterial", "SolidOccupancy", "LiquidOccupancy" })
  local m, s, w = r.SolidMaterial[1][1][1], r.SolidOccupancy[1][1][1], r.LiquidOccupancy[1][1][1]
  assert(m == c[6] and near(s, c[7]) and near(w, c[8]), `case {i}: {m} {s} {w}`)
 end
 t:Clear()
 local down = V(0, -40, 0)
 local function at(x, z)
  task.wait()
  return workspace:Raycast(V(x, 30, z), down)
 end
 t:FillBlock(CFrame.new(0, -2, 0), V(40, 4, 40), M.Grass)
 t:FillBlock(CFrame.new(2, 1, 2), V(4, 2, 4), M.Rock)
 t:FillBall(V(40, 10, 0), 10, M.Sand)
 task.wait()
 local m, o = t:ReadVoxels(Region3.new(V(-4, -4, -4), V(4, 4, 4)), 4)
 assert(m[1][1][1] == M.Grass and o[1][1][1] == 1 and m[2][2][2] == M.Rock and near(o[2][2][2], 0.5))
 assert(m[1][2][1] == M.Air and o[1][2][1] == 0)
 m, o = t:ReadVoxels(Region3.new(V(36, 8, -4), V(40, 12, 0)), 4)
 assert(m[1][1][1] == M.Sand and o[1][1][1] == 1, "the ball's middle is full")
 m, o = t:ReadVoxels(Region3.new(V(44, 16, 0), V(48, 20, 4)), 4)
 assert(m[1][1][1] == M.Sand and o[1][1][1] > 0 and o[1][1][1] < 1, "its edge is partly full")
 local r = t:ReadVoxelChannels(Region3.new(V(0, 0, 0), V(4, 4, 4)), 4, { "SolidMaterial", "SolidOccupancy" })
 assert(r.SolidMaterial[1][1][1] == M.Rock and near(r.SolidOccupancy[1][1][1], 0.5))
 assert(t:WorldToCellPreferSolid(V(-2, 0, -2)) == V(-1, -1, -1))
 assert(t:WorldToCellPreferEmpty(V(-2, 0, -2)) == V(-1, 0, -1))
 local ball = t:CountCells() - 10 * 10 - 1
 assert(ball > 0 and ball <= 6 * 6 * 6, ball)
 -- Clients read the same cells.
 local player = headless.join(77)
 task.wait(1)
 assert(headless.client(player, [[
  local m = workspace.Terrain:ReadVoxels(Region3.new(Vector3.new(0, -4, 0), Vector3.new(4, 0, 4)), 4)
  return m[1][1][1]
 ]]) == M.Grass)
 -- A copy holds the primitives' cells, and a paste lays them down as cells.
 local copy = t:CopyRegion(Region3int16.new(Vector3int16.new(0, -1, 0), Vector3int16.new(1, 0, 1)))
 t:PasteRegion(copy, Vector3int16.new(100, 0, 0), true)
 task.wait()
 m, o = t:ReadVoxels(Region3.new(V(400, 0, 0), V(408, 8, 8)), 4)
 assert(m[1][1][1] == M.Grass and o[1][1][1] == 1 and m[1][2][1] == M.Rock and near(o[1][2][1], 0.5) and m[2][2][2] == M.Air)
 assert(at(402, 2).Material == M.Rock and at(406, 6).Position.Y == 4)
 -- FillRegion and WriteVoxels overwrite the primitives they reach; the rest stays.
 t:FillRegion(Region3.new(V(-8, -4, -8), V(0, 0, 0)), 4, M.Air)
 task.wait()
 assert(at(-4, -4) == nil and at(-12, -4).Material == M.Grass and at(-14, -4).Position.Y == 2)
 m = t:ReadVoxels(Region3.new(V(-8, -4, -8), V(0, 0, 0)), 4)
 assert(m[1][1][1] == M.Air and m[2][1][2] == M.Air)
 local shaft = { { {}, {}, {}, {}, {} } }
 local zeros = { { {}, {}, {}, {}, {} } }
 for j = 1, 5 do
  shaft[1][j][1], zeros[1][j][1] = M.Air, 0
 end
 t:WriteVoxels(Region3.new(V(36, 0, -4), V(40, 20, 0)), 4, shaft, zeros)
 task.wait()
 assert(t:ReadVoxels(Region3.new(V(36, 8, -4), V(40, 12, 0)), 4)[1][1][1] == M.Air, "a shaft through the ball")
 assert(at(46, -2).Material == M.Sand)
 -- Writing one channel keeps the others a primitive left.
 t:WriteVoxelChannels(Region3.new(V(0, 0, 0), V(4, 4, 4)), 4, { LiquidOccupancy = { { { 1 } } } })
 task.wait()
 r = t:ReadVoxelChannels(Region3.new(V(0, 0, 0), V(4, 4, 4)), 4, { "SolidMaterial", "SolidOccupancy", "LiquidOccupancy" })
 assert(r.SolidMaterial[1][1][1] == M.Rock and near(r.SolidOccupancy[1][1][1], 0.5) and r.LiquidOccupancy[1][1][1] == 1)
 -- A paste that skips the region's empty cells keeps a primitive's cells there.
 local empty = t:CopyRegion(Region3int16.new(Vector3int16.new(20, 0, 0), Vector3int16.new(21, 1, 1)))
 t:PasteRegion(empty, Vector3int16.new(-4, -1, 2), false)
 task.wait()
 assert(at(-14, 10).Material == M.Grass and at(-14, 10).Position.Y == 2)
 t:PasteRegion(empty, Vector3int16.new(-4, -1, 2), true)
 task.wait()
 assert(at(-14, 10) == nil and at(-14, 18).Material == M.Grass)
 -- The count is the cells ReadVoxels shows.
 local n = 0
 for _, box in { Region3.new(V(-24, -4, -24), V(56, 24, 24)), Region3.new(V(400, 0, 0), V(408, 8, 8)) } do
  local mats, occs = t:ReadVoxels(box, 4)
  for i = 1, mats.Size.X do
   for j = 1, mats.Size.Y do
    for k = 1, mats.Size.Z do
     if mats[i][j][k] ~= M.Air and occs[i][j][k] > 0 then
      n += 1
     end
    end
   end
  end
 end
 assert(t:CountCells() == n, `{t:CountCells()} {n}`)
 "#,
    );
}
// Places Studio saved with known terrain read back what Studio's ReadVoxels returned
// after reopening them, recorded in tests/fixtures/terrain/voxels.json.
#[test]
fn studio_saved_terrain_reads_back_as_in_studio() {
    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures/terrain");
    let read = std::fs::read_to_string(dir.join("read.luau")).unwrap();
    let code = read.replace(
        "return HttpService:JSONEncode(",
        "print(\"VOXELS\" .. HttpService:JSONEncode(",
    ) + ")";
    let want: serde_json::Value =
        serde_json::from_str(&std::fs::read_to_string(dir.join("voxels.json")).unwrap()).unwrap();
    for name in [
        "terrain.rbxl",
        "terrain.rbxlx",
        "terrain-expanded.rbxl",
        "terrain-expanded.rbxlx",
    ] {
        let place = dir.join(name);
        let out = run(&["-p", place.to_str().unwrap()], &code, true);
        let line = out.lines().find_map(|l| l.strip_prefix("VOXELS")).unwrap();
        let got: serde_json::Value = serde_json::from_str(line).unwrap();
        assert_eq!(got, want["regions"], "{name}");
    }
}
// A place with terrain saved in Terrain.SmoothGrid, written as binary and XML.
fn place_with_terrain(dir: &std::path::Path, blob: &[u8], expanded: bool) -> Vec<String> {
    use lune_roblox::document::{Document, DocumentFormat};
    use lune_roblox::instance::Instance;
    use rbx_types::Variant;
    let game = Instance::new_orphaned("DataModel");
    let ws = Instance::new_orphaned("Workspace");
    ws.set_parent(Some(game.clone()));
    let terrain = Instance::new_orphaned("Terrain");
    terrain.set_property("SmoothGrid", Variant::BinaryString(blob.to_vec().into()));
    if expanded {
        // Studio saves Expanded Terrain voxels in entries of an AssetContentMap.
        let mut map = rbx_types::AssetContentMap::new();
        map.insert("0".into(), vec![1, 2, 3].into());
        terrain.set_property("VoxelGridAssetContentMap", Variant::AssetContentMap(map));
    }
    terrain.set_parent(Some(ws));
    let doc = Document::from_data_model_instance(game).unwrap();
    [
        ("place.rbxl", DocumentFormat::Binary),
        ("place.rbxlx", DocumentFormat::Xml),
    ]
    .into_iter()
    .map(|(name, format)| {
        let path = dir.join(name);
        std::fs::write(&path, doc.to_bytes_with_format(format).unwrap()).unwrap();
        path.to_str().unwrap().to_string()
    })
    .collect()
}
// Air for the rest of a chunk of 32³ cells, in runs of up to 256.
fn air(blob: &mut Vec<u8>, mut left: u32) {
    while left > 0 {
        let run = left.min(256);
        blob.extend([0x80, (run - 1) as u8]);
        left -= run;
    }
}
#[test]
fn terrain_saved_in_the_place_loads_its_cells() {
    // Chunk (0, 0, 0): full Grass, Sand at half occupancy beside water, and full
    // Water. Chunk (-1, 2, 0), offset by interleaved big-endian i32s: a run of 32
    // Rock cells along X.
    let mut blob = vec![1, 5];
    blob.extend([0; 12]);
    blob.extend([0x02, 0xc6, 128, 0, 51, 0x01]);
    air(&mut blob, 32768 - 3);
    blob.extend([0xff, 0, 0, 0xff, 0, 0, 0xff, 0, 0, 0xff, 2, 0]);
    blob.extend([0x88, 31]);
    air(&mut blob, 32768 - 32);
    let root = tempfile::tempdir().unwrap();
    for place in place_with_terrain(root.path(), &blob, false) {
        run(
            &["-p", &place],
            r#"
 local V, M = Vector3.new, Enum.Material
 local t = workspace.Terrain
 local mats, occs = t:ReadVoxels(Region3.new(V(0, 0, 0), V(12, 4, 4)), 4)
 assert(mats[1][1][1] == M.Grass and occs[1][1][1] == 1)
 assert(mats[2][1][1] == M.Sand and occs[2][1][1] == 129 / 256)
 assert(mats[3][1][1] == M.Water and occs[3][1][1] == 1)
 local c = t:ReadVoxelChannels(Region3.new(V(4, 0, 0), V(8, 4, 4)), 4, { "LiquidOccupancy" })
 assert(math.abs(c.LiquidOccupancy[1][1][1] - 52 / 255) < 1e-6)
 assert(t:CountCells() == 35)
 mats = t:ReadVoxels(Region3.new(V(-128, 256, 0), V(0, 260, 4)), 4)
 for i = 1, 32 do
  assert(mats[i][1][1] == M.Rock, i)
 end
 -- Saved cells collide and are queried like edited ones.
 local hit = workspace:Raycast(V(-2, 300, 2), V(0, -100, 0))
 assert(hit and hit.Instance == t and hit.Material == M.Rock and math.abs(hit.Position.Y - 260) < 2)
 hit = workspace:Raycast(V(2, 50, 2), V(0, -100, 0))
 assert(hit and hit.Material == M.Grass and math.abs(hit.Position.Y - 4) < 2)
 t:Clear()
 task.wait()
 assert(t:CountCells() == 0 and not workspace:Raycast(V(-2, 300, 2), V(0, -100, 0)))
 "#,
            true,
        );
    }
    // Unreadable entries and blobs load without terrain, with a warning.
    let empty = "assert(workspace.Terrain:CountCells() == 0)";
    for place in place_with_terrain(root.path(), &blob, true) {
        let out = run(&["-p", &place], empty, true);
        assert!(out.contains("unknown entry 0"), "{out}");
    }
    blob[0] = 9;
    for place in place_with_terrain(root.path(), &blob, false) {
        let out = run(&["-p", &place], empty, true);
        assert!(out.contains("Warning"), "{out}");
    }
}
#[test]
fn surface_joints_join_touching_outsiders() {
    test(
        r#"
 local S = Enum.SurfaceType
 local function part(name, cf, size, surface)
  local p = Instance.new("Part")
  p.Name, p.Anchored, p.Size, p.CFrame = name, true, size, cf
  for _, face in { "Top", "Bottom", "Front", "Back", "Left", "Right" } do
   p[face .. "Surface"] = surface or S.Smooth
  end
  p.Parent = workspace
  return p
 end
 local function joints(p)
  local out = {}
  for _, j in p:GetChildren() do
   if j:IsA("JointInstance") then
    table.insert(out, `{j.ClassName}:{j.Part1.Name}`)
   end
  end
  table.sort(out)
  return table.concat(out, ",")
 end
 local base = part("Base", CFrame.new(0, 0, 0), Vector3.new(20, 1, 20))
 -- Turned on the base, resting on it: a weld that keeps the parts where they are.
 local block = part("Block", CFrame.new(1, 1, 0) * CFrame.Angles(0, 0.3, 0), Vector3.new(2, 1, 2))
 local stacked = part("Stacked", CFrame.new(1, 2, 0) * CFrame.Angles(0, 0.3, 0), Vector3.new(2, 1, 2))
 local floating = part("Floating", CFrame.new(-6, 1.6, 0), Vector3.new(2, 1, 2))
 local edge = part("Edge", CFrame.new(11, 1, 0), Vector3.new(2, 1, 2))
 local ball = part("Ball", CFrame.new(5, 1, 5), Vector3.new(1, 1, 1))
 ball.Shape = Enum.PartType.Ball
 local hinge = part("Hinge", CFrame.new(-5, 1, -5), Vector3.new(2, 1, 2))
 hinge.BottomSurface = S.Hinge
 local motor = part("Motor", CFrame.new(5, 1, -5), Vector3.new(2, 1, 2), S.Motor)
 local plain = part("Plain", CFrame.new(-5, 1, 5), Vector3.new(2, 1, 2), S.SmoothNoOutlines)
 local roller = part("Roller", CFrame.new(8, 1.5, -8), Vector3.new(2, 2, 2))
 roller.Shape = Enum.PartType.Cylinder
 local standing = part("Standing", CFrame.new(-8, 1.5, -8) * CFrame.Angles(0, 0, math.pi / 2), Vector3.new(2, 2, 2))
 standing.Shape = Enum.PartType.Cylinder
 local all = { block, stacked, floating, edge, ball, hinge, motor, plain, roller, standing }
 workspace:JoinToOutsiders(all, Enum.JointCreationMode.None)
 assert(joints(block) == "")
 workspace:JoinToOutsiders(all, Enum.JointCreationMode.Surface)
 assert(joints(block) == "Weld:Base", joints(block))
 assert(joints(stacked) == "", "parts in the list are not joined to each other")
 assert(joints(floating) == "" and joints(edge) == "" and joints(ball) == "")
 for _, p in { hinge, motor, plain } do
  assert(joints(p) == "Weld:Base", "whatever the surface")
 end
 assert(joints(roller) == "", "a cylinder's side does not weld")
 assert(joints(standing) == "Weld:Base", "its end does")
 local weld = block:FindFirstChildOfClass("Weld")
 assert(weld.Part0 == block and weld.Part1 == base)
 local rebuilt = block.CFrame * weld.C0 * weld.C1:Inverse()
 assert((rebuilt.Position - base.Position).Magnitude < 1e-4 and rebuilt.LookVector:Dot(base.CFrame.LookVector) > 0.9999)
 assert(math.abs(weld.C0.ZVector:Dot(Vector3.new(0, -1, 0))) > 0.9999, "Z follows the face normal")
 assert(table.find(block:GetConnectedParts(), base))
 workspace:JoinToOutsiders({ block }, "All")
 assert(joints(block) == "Weld:Base,Weld:Stacked", "the base's joint is kept, not doubled")
 -- Unjoining keeps joints inside the list.
 local constraint = Instance.new("WeldConstraint")
 constraint.Part0, constraint.Part1, constraint.Parent = base, hinge, base
 workspace:UnjoinFromOutsiders({ block, stacked, hinge })
 assert(joints(block) == "Weld:Stacked" and joints(hinge) == "" and constraint.Parent == nil)
 assert(joints(motor) == "Weld:Base", "other parts keep their joints")
 assert(not pcall(workspace.JoinToOutsiders, workspace, { block }, Enum.KeyCode.A))
 assert(not pcall(workspace.JoinToOutsiders, workspace, "x", Enum.JointCreationMode.All))
 assert(not pcall(workspace.UnjoinFromOutsiders, workspace, { 1 }))
 -- Outside a WorldRoot nothing joins.
 local loose = part("Loose", CFrame.new(1, 1, 0), Vector3.new(2, 1, 2))
 loose.Parent = game:GetService("ReplicatedStorage")
 workspace:JoinToOutsiders({ loose }, Enum.JointCreationMode.All)
 assert(joints(loose) == "")
 "#,
    );
}

#[test]
fn motors_turn_toward_their_desired_angle_and_joint_properties_derive() {
    test(
        r#"
 local V=Vector3.new
 local model=Instance.new("Model")
 local root=Instance.new("Part") root.Name="Root" root.Anchored=true root.Size=Vector3.one root.CFrame=CFrame.new(0,5,0) root.Parent=model
 local arm=Instance.new("Part") arm.Name="Arm" arm.Size=V(4,1,1) arm.Parent=model
 model.PrimaryPart=root
 local m=Instance.new("Motor6D") m.Part0=root m.Part1=arm m.C1=CFrame.new(-2,0,0) m.Parent=root
 assert(m.ParentName=="Root" and m.ChildName=="Arm" and not m.Active and m.CurrentAngle==0)
 model.Parent=workspace
 assert(m.Active)
 -- MaxVelocity is radians per 1/60 s; the angle turns Part1 about C0's Z axis.
 m.MaxVelocity=0.1
 m:SetDesiredAngle(math.pi/2)
 assert(math.abs(m.DesiredAngle-math.pi/2)<1e-6 and m.CurrentAngle==0)
 task.wait(1/60)
 assert(math.abs(m.CurrentAngle-0.1)<1e-6, m.CurrentAngle)
 task.wait(1)
 assert(math.abs(m.CurrentAngle-math.pi/2)<1e-6 and (arm.Position-V(0,7,0)).Magnitude<1e-3, tostring(arm.Position))
 m.MaxVelocity=0
 m.CurrentAngle=0
 assert((arm.Position-V(2,5,0)).Magnitude<1e-3, tostring(arm.Position))
 task.wait(0.1)
 assert(m.CurrentAngle==0)
 assert(not pcall(m.SetDesiredAngle,m,"up") and not pcall(function() m.ChildName="x" end))
 m.Enabled=false
 assert(not m.Active)
 -- Accoutrement's hidden properties are AttachmentPoint's position and axes.
 local acc=Instance.new("Accessory")
 assert(acc.AttachmentPos==Vector3.zero and acc.AttachmentForward==V(0,0,-1) and acc.AttachmentRight==V(1,0,0) and acc.AttachmentUp==V(0,1,0))
 acc.AttachmentPos=V(1,2,3)
 assert(acc.AttachmentPoint.Position==V(1,2,3))
 acc.AttachmentForward=V(1,0,0)
 assert((acc.AttachmentPoint.LookVector-V(1,0,0)).Magnitude<1e-6 and acc.AttachmentPos==V(1,2,3))
 -- AlignOrientation's axes are its goal CFrame's X and Y.
 local align=Instance.new("AlignOrientation")
 assert(align.PrimaryAxis==V(1,0,0) and align.SecondaryAxis==V(0,1,0) and align.LookAtPosition==Vector3.zero)
 align.PrimaryAxis=V(0,0,1)
 assert((align.CFrame.RightVector-V(0,0,1)).Magnitude<1e-6 and align.SecondaryAxis==V(0,1,0))
 align.LookAtPosition=V(5,0,0)
 assert(align.LookAtPosition==V(5,0,0))
 -- A VehicleSeat counts the Rotate hinges it can drive; a controller is Active only while its
 -- manager drives a RootPart with it, so one set on a manager without a root is not.
 local seat=Instance.new("VehicleSeat") seat.Parent=workspace
 local wheel=Instance.new("Part") wheel.Parent=workspace
 local hinge=Instance.new("Rotate") hinge.Part0=seat hinge.Part1=wheel hinge.C0=CFrame.Angles(0,math.pi/2,0) hinge.C1=hinge.C0 hinge.Parent=seat
 assert(seat.AreHingesDetected==1)
 hinge.Enabled=false assert(seat.AreHingesDetected==0) hinge.Enabled=true
 seat.Anchored=true assert(seat.AreHingesDetected==0)
 local manager=Instance.new("ControllerManager")
 local ground=Instance.new("GroundController") ground.Parent=manager
 assert(not ground.Active)
 manager.ActiveController=ground
 assert(not ground.Active and not pcall(function() ground.Active=false end))
 "#,
    );
}
#[test]
fn joints_connected_parts_surfaces_and_resize() {
    test(
        r#"
 local function part(name, pos, parent)
  local p = Instance.new("Part")
  p.Name, p.Anchored, p.Size, p.Position = name, true, Vector3.new(4, 1, 2), pos
  p.Parent = parent
  return p
 end
 local function names(list)
  local out = {}
  for _, p in list do
   table.insert(out, p.Name)
  end
  table.sort(out)
  return table.concat(out, ",")
 end
 local a, b, c, d = part("A", Vector3.zero, workspace), part("B", Vector3.new(4, 0, 0), workspace), part("C", Vector3.new(8, 0, 0), workspace), part("D", Vector3.new(12, 0, 0), workspace)
 local w1 = Instance.new("WeldConstraint")
 w1.Part0, w1.Part1, w1.Parent = a, b, workspace
 local w2 = Instance.new("Motor6D")
 w2.Part0, w2.Part1, w2.Parent = b, c, b
 local att0, att1 = Instance.new("Attachment"), Instance.new("Attachment")
 att0.Parent, att1.Parent = c, d
 local rope = Instance.new("RopeConstraint")
 rope.Attachment0, rope.Attachment1, rope.Parent = att0, att1, c
 local nc = Instance.new("NoCollisionConstraint")
 nc.Part0, nc.Part1, nc.Parent = a, d, workspace
 assert(names(a:GetConnectedParts()) == "A,B")
 assert(a:GetConnectedParts()[1] == a)
 assert(names(a:GetConnectedParts(true)) == "A,B,C")
 assert(names(d:GetConnectedParts(true)) == "D")
 assert(#c:GetJoints() == 2 and #d:GetJoints() == 1 and d:GetJoints()[1] == rope)
 assert(#a:GetJoints() == 1 and a:GetNoCollisionConstraints()[1] == nc and #b:GetNoCollisionConstraints() == 0)
 assert(att0:GetConstraints()[1] == rope and #att1:GetConstraints() == 1)
 -- A disabled joint, or one whose part leaves the workspace, is inactive.
 w2.Enabled = false
 assert(names(a:GetConnectedParts(true)) == "A,B")
 w2.Enabled = true
 c.Parent = game:GetService("ReplicatedStorage")
 assert(names(a:GetConnectedParts(true)) == "A,B" and #d:GetJoints() == 0)
 assert(#c:GetConnectedParts(true) == 0 and names(c:GetConnectedParts()) == "C")
 -- Surfaces.
 local box = part("Box", Vector3.new(0, 10, 0), workspace)
 assert(box:GetClosestPointOnSurface(Vector3.new(10, 10, 0)) == Vector3.new(2, 10, 0))
 assert(box:GetClosestPointOnSurface(Vector3.new(1, 10, 0)) == Vector3.new(1, 10, 0))
 local ball = part("Ball", Vector3.new(0, 20, 0), workspace)
 ball.Shape, ball.Size = Enum.PartType.Ball, Vector3.new(4, 4, 4)
 assert((ball:GetClosestPointOnSurface(Vector3.new(10, 20, 0)) - Vector3.new(2, 20, 0)).Magnitude < 1e-4)
 -- Resize, with the results Roblox gives.
 local r = Instance.new("Part")
 r.Size = Vector3.new(4, 4, 4)
 assert(r:Resize(Enum.NormalId.Top, 1.5) and r.Size == Vector3.new(4, 6, 4) and r.Position == Vector3.new(0, 1, 0))
 assert(r:Resize(Enum.NormalId.Top, -0.5) and r.Size == Vector3.new(4, 5, 4))
 assert(not r:Resize(Enum.NormalId.Top, 0.4) and r.Size == Vector3.new(4, 5, 4))
 assert(r:Resize(Enum.NormalId.Right, -10) and math.abs(r.Size.X - 0.001) < 1e-4 and r.Position.X == -5)
 local s = Instance.new("Part")
 s.Shape, s.Size = Enum.PartType.Ball, Vector3.new(4, 4, 4)
 assert(s:Resize(Enum.NormalId.Bottom, 2) and s.Size == Vector3.new(6, 6, 6) and s.Position == Vector3.new(-1, -1, -1))
 local t = Instance.new("Part")
 t.Size, t.CFrame = Vector3.new(4, 4, 4), CFrame.Angles(0, math.rad(90), 0)
 assert(t:Resize(Enum.NormalId.Front, 2) and t.Size == Vector3.new(4, 4, 6) and (t.Position - Vector3.new(-1, 0, 0)).Magnitude < 1e-5)
 local big = Instance.new("Part")
 big.Size = Vector3.new(2000, 4, 4)
 assert(big:Resize(Enum.NormalId.Right, 100) and big.Size.X == 2048)
"#,
    );
}
#[test]
fn assembly_root_parts_follow_roblox_precedence() {
    test(
        r#"
 local V=Vector3.new
 local function part(name, size, class)
  local p=Instance.new(class or "Part") p.Name=name p.Size=size p.Parent=workspace
  return p
 end
 local function weld(a, b)
  local w=Instance.new("WeldConstraint") w.Part0=a w.Part1=b w.Parent=a
  return w
 end
 local small, big = part("Small", V(2,2,2)), part("Big", V(8,1,8))
 big.Position=V(0,5,0)
 assert(small.AssemblyRootPart==small and big.AssemblyRootPart==big)
 local w=weld(small, big)
 -- The largest face wins, then RootPriority, Massless false and anchoring outrank it.
 assert(small.AssemblyRootPart==big and big.AssemblyRootPart==big and small:GetRootPart()==big)
 small.RootPriority=1
 assert(big.AssemblyRootPart==small)
 small.RootPriority=0 big.Massless=true
 assert(big.AssemblyRootPart==small)
 big.Massless=false small.Anchored=true
 assert(big.AssemblyRootPart==small and big:GetRootPart()==small)
 small.Anchored=false
 -- A seat outranks larger parts; a disabled joint splits the assembly.
 local seat=part("Seat", V(1,1,1), "Seat")
 local w2=weld(seat, small)
 assert(big.AssemblyRootPart==seat and seat.AssemblyRootPart==seat)
 w2.Enabled=false
 assert(seat.AssemblyRootPart==seat and small.AssemblyRootPart==big)
 w2:Destroy()
 -- A HumanoidRootPart outranks a larger Torso, which outranks other parts.
 local rig=Instance.new("Model")
 local torso=part("Torso", V(2,2,1)) torso.Parent=rig
 local head=part("Head", V(4,4,4)) head.Parent=rig
 local m=Instance.new("Motor6D") m.Part0=torso m.Part1=head m.Parent=torso
 rig.Parent=workspace
 assert(head.AssemblyRootPart==torso)
 local hrp=part("HumanoidRootPart", V(1,1,1)) hrp.Parent=rig
 local j=Instance.new("Motor6D") j.Part0=hrp j.Part1=torso j.Parent=hrp
 assert(head.AssemblyRootPart==hrp and torso:GetRootPart()==hrp)
 -- A character's parts join its root part's assembly only through joints.
 j:Destroy() m:Destroy()
 assert(head.AssemblyRootPart==head)
 Instance.new("Humanoid").Parent=rig
 assert(head.AssemblyRootPart==head and torso.AssemblyRootPart==torso)
 -- A joint between two anchored assemblies is inactive.
 local a, b, c = part("A", V(1,1,1)), part("B", V(3,3,3)), part("C", V(1,1,1))
 a.Anchored, c.Anchored = true, true
 weld(a, b) weld(b, c)
 assert(b.AssemblyRootPart==a and c.AssemblyRootPart==c)
 -- Outside the Workspace there is no assembly.
 small.Parent=nil
 assert(small.AssemblyRootPart==nil and small:GetRootPart()==nil and big.AssemblyRootPart==big)
 assert(not pcall(function() big.AssemblyRootPart=big end))
 "#,
    );
}
#[test]
fn lighting_time_of_day_moon_and_lighting_changed() {
    test(
        r#"
 local L=game:GetService("Lighting")
 local function near(a,b) return (a-b).Magnitude<1e-4 end
 assert(L:GetMinutesAfterMidnight()==840 and L:GetMoonPhase()==0.75)
 L.GeographicLatitude=58
 L.ClockTime=15.1
 assert(L.TimeOfDay=="15:06:00" and L:GetMinutesAfterMidnight()==906)
 assert(near(L:GetSunDirection(),Vector3.new(-0.59779,0.567281,0.566426)), tostring(L:GetSunDirection()))
 assert(near(L:GetMoonDirection(),Vector3.new(0.59779,-0.567281,0.566426)))
 L.GeographicLatitude=23.5 L.ClockTime=12
 assert(near(L:GetSunDirection(),Vector3.yAxis) and near(L:GetMoonDirection(),-Vector3.yAxis))
 L:SetMinutesAfterMidnight(25*60+30)
 assert(L.ClockTime==1.5 and L.TimeOfDay=="01:30:00" and L:GetMinutesAfterMidnight()==90)
 L.TimeOfDay="21:30"
 assert(L.ClockTime==21.5 and L.TimeOfDay=="21:30:00")
 -- As in Studio: an unreadable time is an error, TimeOfDay wraps and ClockTime does not.
 local ok,err=pcall(function() L.TimeOfDay="not a time" end)
 assert(not ok and err=="bad lexical cast: source type value could not be interpreted as target" and L.ClockTime==21.5)
 L.TimeOfDay="-1:00" assert(L.ClockTime==23)
 L.TimeOfDay="25:30" assert(L.ClockTime==1.5)
 L.ClockTime=-1 assert(L.ClockTime==0 and L.TimeOfDay=="00:00:00")
 L.ClockTime=25.5 assert(L.ClockTime==0)
 assert(not pcall(function() L:SetMinutesAfterMidnight("soon") end))
 local got={}
 L.LightingChanged:Connect(function(sky) table.insert(got,tostring(sky)) end)
 L.Brightness=5 L.Brightness=5 L.FogEnd=10 L.GlobalShadows=false L.Name="Lit"
 local sky=Instance.new("Sky") sky.Parent=L
 sky.StarCount=10 sky.SkyboxOrientation=Vector3.new(1,2,3)
 local air=Instance.new("Atmosphere") air.Parent=L air.Density=0.5
 L:SetMinutesAfterMidnight(600)
 sky:Destroy()
 assert(table.concat(got,",")=="false,true,true,false,false,false,true", table.concat(got,","))
 "#,
    );
}

#[test]
fn solid_modeling_returns_operations_with_the_combined_bounds() {
    test(
        r#"
 local V=Vector3.new
 local function part(size,pos)
  local p=Instance.new("Part") p.Anchored=true p.Size=size p.Position=pos p.Parent=workspace
  return p
 end
 local a=part(V(4,4,4),V(0,10,0)) a.Color=Color3.new(1,0,0) a.Transparency=0.5
 local b=part(V(4,4,4),V(3,10,0))
 local u=a:UnionAsync({b},Enum.CollisionFidelity.Box)
 assert(u.ClassName=="UnionOperation" and u.Name=="Union" and u.Parent==nil)
 assert(u.Size==V(7,4,4) and u.Position==V(1.5,10,0) and u.Color==a.Color and u.Transparency==0.5 and u.Anchored)
 assert(u.CollisionFidelity==Enum.CollisionFidelity.Box and a.Parent==workspace and b.Parent==workspace)
 local i=a:IntersectAsync({b})
 assert(i.ClassName=="IntersectOperation" and i.Name=="Intersect" and i.Size==V(1,4,4) and i.Position==V(1.5,10,0))
 -- It keeps what the part shares with any of several others.
 local few=part(V(1,2,2),V(-1.5,10,0)) local more,none=part(V(1,2,2),V(1.5,10,0)),part(V(1,1,1),V(90,10,0))
 local others={few,more,none} few=a:IntersectAsync(others)
 assert(few.Size==V(4,2,2) and few.Position==V(0,10,0) and math.abs(few.Mass/few.CurrentPhysicalProperties.Density-8)<1e-3)
 for _,p in others do p:Destroy() end
 -- A cut through the whole part trims its bounds; a hole inside keeps them.
 local s=a:SubtractAsync({b})
 assert(s.Size==V(3,4,4) and s.Position==V(-0.5,10,0))
 local hole=part(V(1,1,1),V(0,10,0))
 assert(a:SubtractAsync({hole}).Size==V(4,4,4))
 local cube=Instance.new("Part") cube.Anchored=true cube.Size=V(2,2,2) cube.Parent=workspace
 cube.CFrame=CFrame.new(0,14,0)*CFrame.Angles(0,math.rad(45),0)
 assert(a:UnionAsync({cube}).Size==V(4,7,4))
 local big,far=part(V(10,10,10),V(0,10,0)),part(V(1,1,1),V(50,10,0))
 assert(not pcall(a.SubtractAsync,a,{big}) and not pcall(a.IntersectAsync,a,{far}))
 big:Destroy()
 local mesh=Instance.new("MeshPart") mesh.Parent=workspace
 assert(not pcall(a.UnionAsync,a,{mesh}))
 -- One operand in a DataModel is enough.
 local loose=Instance.new("Part") loose.Position=V(0,30,0)
 assert(a:UnionAsync({loose}).Size.Y>20)
 local ok,err=pcall(loose.UnionAsync,loose,{Instance.new("Part")})
 assert(not ok and err:find("at least one object to be linked to a DataModel",1,true),err)
 assert(not pcall(a.UnionAsync,a,{b},"Nope"))
 -- The result collides and is queried as its box.
 b:Destroy()
 u.Parent=workspace
 assert(workspace:Raycast(V(4.5,20,0),V(0,-20,0)).Instance==u)
 local nested=u:UnionAsync({part(V(1,1,1),V(0,20,0))})
 assert(nested.Size.Y==12.5)
"#,
    )
}

#[test]
fn geometry_service_leaves_exact_solids() {
    test(
        r#"
 local G,V=game:GetService("GeometryService"),Vector3.new
 local function part(size,at,shape)
  local p=Instance.new("Part") p.Anchored=true p.Size=size p.CFrame=if typeof(at)=="CFrame" then at else CFrame.new(at)
  p.Shape=shape or Enum.PartType.Block p.CustomPhysicalProperties=PhysicalProperties.new(1,0.3,0.5)
  return p
 end
 local function near(a,b,what) assert((typeof(a)=="number" and math.abs(a-b) or (a-b).Magnitude)<1e-3,`{what}: {a}, not {b}`) end
 local a,b,hole=part(V(4,4,4),V()),part(V(2,2,8),V(3,0,0)),part(V(2,6,2),V())
 -- Results keep the main part's CFrame, with their geometry off its center. Sizes,
 -- masses and centers are what Studio gave on 2026-12-21.
 local list=G:UnionAsync(a,{b}) local u=list[1]
 assert(#list==1 and u.ClassName=="UnionOperation" and u.Name=="Union" and u.Parent==nil)
 near(u.Size,V(6,4,8),"size") near(u.Position,V(),"position") near(u.ExtentsCFrame.Position,V(1,0,0),"extents")
 near(u.Mass,96,"mass") near(u.CenterOfMass,V(1,0,0),"center")
 local bored=G:SubtractAsync(a,{hole})[1] near(bored.Mass,48,"bored") near(bored.Size,V(4,4,4),"bored size")
 local ball,rod=part(V(3,3,3),V(),Enum.PartType.Ball),part(V(6,2,2),V(),Enum.PartType.Cylinder)
 assert(math.abs(G:SubtractAsync(a,{ball})[1].Mass-50.3033)<0.05 and math.abs(G:SubtractAsync(a,{rod})[1].Mass-51.5926)<0.05)
 local i=G:IntersectAsync(a,{part(V(4,4,4),V(3,0,0))})[1]
 assert(i.ClassName=="IntersectOperation" and i.Name=="Intersection") near(i.Mass,16,"overlap") near(i.ExtentsCFrame.Position,V(1.5,0,0),"overlap center")
 -- Solids that come apart are one part each, left to right; sharing an edge is apart.
 local halves=G:SubtractAsync(a,{part(V(1,9,9),V())})
 assert(#halves==2 and #G:SubtractAsync(a,{part(V(1,9,9),V())},{SplitApart=false})==1)
 near(halves[1].CenterOfMass,V(-1.25,0,0),"left") near(halves[2].Size,V(1.5,4,4),"right") near(halves[2].Position,V(),"right position")
 local touch=G:UnionAsync(part(V(2,2,2),V()),{part(V(2,2,2),V(2,0,0)),part(V(2,2,2),V(-2,2,0))})
 assert(#touch==2) near(touch[1].Mass,8,"edge") near(touch[2].Mass,16,"face")
 assert(#G:IntersectAsync(a,{part(V(1,1,1),V(50,0,0))})==0 and #G:SubtractAsync(a,{part(V(9,9,9),V())})==0 and #G:UnionAsync(a,{})==1)
 -- Wedges and turned blocks cut exactly.
 local wedge=Instance.new("WedgePart") wedge.Size=V(4,4,4) near(G:SubtractAsync(a,{wedge})[1].Mass,32,"wedge")
 near(G:SubtractAsync(a,{part(V(2,9,2),CFrame.Angles(0,math.pi/4,0))})[1].Mass,48,"turned")
 -- Results are operands themselves, at the size they have now.
 near(G:SubtractAsync(bored,{part(V(4,4,2),V(0,2,0))})[1].Mass,40,"nested")
 local big=bored:Clone() big.Size*=2 near(big.Mass,384,"doubled") near(G:UnionAsync(big,{hole},{SplitApart=false})[1].Mass,384+24,"plugged")
 local model=Instance.new("Model") local copy=bored:Clone() copy.Parent=model model:ScaleTo(0.5) near(copy.Mass,6,"scaled")

 -- Looks and physics come from the main part; the rest starts fresh.
 a.Color,a.Material,a.Transparency,a.CanCollide,a.Name,a.CanTouch,a.Massless=Color3.new(1,0,0),Enum.Material.Wood,0.5,false,"Main",false,true
 a:SetAttribute("x",1) a:AddTag("t") Instance.new("Attachment").Parent=a
 local fresh=G:UnionAsync(a,{b},{CollisionFidelity="Hull",RenderFidelity=Enum.RenderFidelity.Precise})[1]
 assert(fresh.Color==a.Color and fresh.Material==a.Material and fresh.Transparency==0.5 and fresh.Anchored and not fresh.CanCollide)
 assert(fresh.CanTouch and not fresh.Massless and fresh:GetAttribute("x")==nil and not fresh:HasTag("t") and #fresh:GetChildren()==0)
 assert(fresh.CollisionFidelity==Enum.CollisionFidelity.Hull and fresh.RenderFidelity==Enum.RenderFidelity.Precise)
 local function fails(text,f,...) local ok,e=pcall(f,G,...) assert(not ok and tostring(e):find(text,1,true),tostring(e)) end
 fails("Argument 1 missing or nil",G.UnionAsync,nil,{b}) fails("Argument 2 missing or nil",G.UnionAsync,a) fails("Unable to cast value to Object",G.UnionAsync,a,{"x"})
 fails("unknown type (error -4)",G.UnionAsync,workspace,{b}) fails("unknown type (error -4)",G.UnionAsync,a,{Instance.new("UnionOperation")})
 fails("unknown type (error -4)",G.UnionAsync,a,{Instance.new("TrussPart")}) fails("Key 'Foo' is not a valid member of CSGOptions",G.SubtractAsync,a,{b},{Foo=1})
 fails("MeshPart",G.UnionAsync,a,{Instance.new("MeshPart")})
 "#,
    )
}

// A mesh or union passes a little into the floor with a corner until that is its deepest,
// so it loses less speed as it rolls than one that lands on each corner at once. Studio
// showed these distances on 2026-12-25.
#[test]
fn unions_roll_from_corner_to_corner() {
    test(
        r#"
 local V=Vector3.new
 local floor=Instance.new("Part") floor.Anchored=true floor.Size=V(400,2,400) floor.Position=V(100,-1,0)
 floor.CustomPhysicalProperties=PhysicalProperties.new(1,1,0) floor.Parent=workspace
 local prism
 for i=0,3 do
  local p=Instance.new("Part") p.Anchored=true p.Size=V(24,24,10) p.CFrame=CFrame.new(0,100,0)*CFrame.Angles(0,0,i*math.pi/8) p.Parent=workspace
  if prism then prism=prism:IntersectAsync({p},Enum.CollisionFidelity.PreciseConvexDecomposition) else prism=p end
 end
 for _,p in workspace:GetChildren() do if p:IsA("Part") and p~=floor then p:Destroy() end end
 local rolls={}
 for i,speed in {12,18,14} do
  local p=prism:Clone() p.CustomPhysicalProperties=PhysicalProperties.new(0.7,1,0) p.Position=V(0,12,i*60-120) p.Anchored=true p.Parent=workspace
  rolls[i]=p
 end
 task.wait(0.3)
 for i,speed in {12,18,14} do
  local p=rolls[i] p.Anchored=false p.AssemblyLinearVelocity=V(speed,0,0) p.AssemblyAngularVelocity=V(0,0,-speed/12)
 end
 for second,want in {{9.6,15.3,11.2},{17.4,27.2,20.6},{24.6,37.7,28.1},{30.8,46.9,34.8}} do
  task.wait(1)
  for i,x in want do local at=rolls[i].Position.X assert(math.abs(at-x)<2,`{i} at {second}: {at}, not {x}`) end
 end
 "#,
    );
}

// Solid modeling works on the operations saved in a union, not its hulls, and a union
// whose physics data cannot be read collides as they leave it.
#[test]
fn saved_unions_keep_their_exact_operations() {
    let place = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("tests/fixtures/unions/unions.project.json");
    run(
        &["-p", place.to_str().unwrap()],
        r#"
 local V=Vector3.new
 local G=game:GetService("GeometryService")
 local folder=workspace:FindFirstChild("ell_Default",true).Parent
 local function near(a,b,what,slack) assert(a and math.abs(a-b)<(slack or 1e-3),`{what}: {a}, not {b}`) end
 local function mass(u) return u.Mass/u.CurrentPhysicalProperties.Density end
 local function volume(list) local sum=0 for _,u in list do sum+=mass(u) end return sum end
 local far=Instance.new("Part") far.Size=Vector3.one far.Position=V(500,0,0)
 -- Whatever they collide as, their operations leave these volumes.
 for name,want in {ell_Default=96,ell_Hull=96,ell_Box=96,ell_Precise=96,gs_off=96,hole_Default=48,resized=48} do
  local u=folder[name] near(volume(G:SubtractAsync(u,{far})),want,name)
 end
 near(volume(G:SubtractAsync(folder.ball_Default,{far})),88.35,"ball_Default",0.2)
 -- Default hulls slope into the notch beside the cube; the operations do not.
 local ell=folder.ell_Default local notch=Instance.new("Part") notch.Size=Vector3.one notch.Position=ell.Position+V(1,1.5,0)
 near(volume(G:IntersectAsync(notch,{ell})),0.5,"notch")
 local plug=Instance.new("Part") plug.Size=V(2,4,2) plug.Position=folder.hole_Default.Position
 near(volume(G:UnionAsync(folder.hole_Default,{plug})),64,"plugged")
 -- An operation on a clone of a clone, and on the older methods.
 local copy=folder.hole_Default:Clone():Clone() copy.Parent=workspace
 near(mass(copy:UnionAsync({plug})),64,"older method") copy:Destroy()
 -- Physics data of an unknown version leaves the operations to collide as.
 local old=ell:Clone() old.PhysicalConfigData = "old" old.Position=V(200,50,0) old.Parent=workspace
 local function top(x,z) local hit=workspace:Raycast(V(200+x,80,z),V(0,-60,0)) return hit and hit.Position.Y-50 end
 near(mass(old),96,"old mass") near(top(-1,0),2,"old cube") near(top(1.5,0),1,"old bar") near(top(2,3.5),1,"old bar end") assert(top(-1,3.5)==nil)
 -- Operations that cannot be read, or that leave another box, are not used.
 for _,data in {"junk",folder.hole_Default.ChildData2} do
  local bad=ell:Clone() bad.PhysicalConfigData = "old" bad.ChildData2 = data bad.Position=V(200,50,0) old.Parent=nil bad.Parent=workspace
  near(top(-1,3.5),2,"box") bad:Destroy()
 end
 "#,
        true,
    );
}

// Unions and MeshParts Studio saved collide as the hulls in their physics data. The
// shapes are described in tests/fixtures/unions/README.md.
#[test]
fn saved_unions_collide_as_their_shape() {
    let place = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("tests/fixtures/unions/unions.project.json");
    run(
        &["-p", place.to_str().unwrap(), "--clients", "1"],
        r#"
 local V=Vector3.new
 local folder=workspace:FindFirstChild("ell_Default",true).Parent
 local fragment=workspace.Fragment
 local list={} for _,u in folder:GetChildren() do list[u.Name]=u end
 for _,u in list do u.Parent=nil end fragment.Parent=nil
 -- The top of a shape under a point, from its center, or nil.
 local function top(u,x,z)
  local at=u.Position local hit=workspace:Raycast(at+V(x,20,z),V(0,-40,0)) return hit and hit.Position.Y-at.Y
 end
 local function near(a,b,what,slack) assert(a==b or (a and b and math.abs(a-b)<(slack or 1e-3)),`{what}: {a}, not {b}`) end
 local function mass(u) return u.Mass/u.CurrentPhysicalProperties.Density end
 local FIDELITY={ell_Default="Default",ell_Hull="Hull",ell_Box="Box",ell_Precise="PreciseConvexDecomposition"}
 for name,fidelity in FIDELITY do
  local u=list[name] u.Parent=workspace
  assert(u.CollisionFidelity.Name==fidelity,name) near(mass(u),96,name)
  -- The cube spans x -3 to 1 and the bar x 1 to 3, half as tall and twice as long.
  -- Roblox's Default hulls slope from one to the other.
  for x=-2.75,2.75,0.5 do for z=-3.75,3.75,0.5 do
   local y=top(u,x,z)
   if fidelity=="PreciseConvexDecomposition" then near(y,if x<1 then (if math.abs(z)<2 then 2 else nil) else 1,`{name} {x} {z}`)
   elseif fidelity=="Default" and (x<0 or math.abs(z)<2) then near(y,if math.abs(z)>2 then nil elseif x<1 then 2 else 2-(x-1)/2,`{name} {x} {z}`)
   elseif fidelity=="Box" then near(y,2,name) end
  end end
  if fidelity=="Hull" then near(top(u,-2.9,3.9),nil,"hull corner") near(top(u,2,0),1.5,"hull slope") end
  u.Parent=nil
 end
 for _,name in {"hole_Default","hole_Precise","resized"} do
  local u=list[name] u.Parent=workspace near(mass(u),48,name)
  local k=u.Size/4
  for x=-1.75,1.75,0.5 do for z=-1.75,1.75,0.5 do
   near(top(u,x*k.X,z*k.Z),if (if name=="hole_Precise" then math.max(math.abs(x),math.abs(z)) else math.abs(x)+math.abs(z))<1 then nil else 2,`{name} {x} {z}`)
  end end
  u.Parent=nil
 end
 -- The ball's curve is exact to its facets.
 local b=list.ball_Default b.Parent=workspace
 near(mass(b),88.3497,"ball mass") near(b.CenterOfMass.X,-0.3805,"ball center")
 for _,p in {{1,0},{2,0.5},{0.5,-1},{2.2,1}} do near(top(b,p[1],p[2]),1+math.sqrt(4-(p[1]-1)^2-p[2]^2),"ball",0.06) end
 near(top(b,-2.99,1.5),1,"cube beside the ball",0.02) near(top(b,2.5,1.8),nil,"past the ball") b.Parent=nil
 -- Geometry off the part's center, as GeometryService leaves it.
 local g=list.gs_off g.Parent=workspace
 near(g.ExtentsCFrame.Position.X-g.Position.X,1,"offset") near(g.CenterOfMass.X,1,"offset center")
 near(top(g,0,0),2,"offset cube") near(top(g,3,3.5),1,"offset bar") near(top(g,0,3.5),nil,"offset gap") g.Parent=nil
 -- A MeshPart, cut by the plane between its sites.
 fragment.Parent=workspace
 near(mass(fragment),31.64,"fragment mass") near(top(fragment,1.9,0),2,"fragment") near(top(fragment,-1,0),nil,"cut away")
 local z=1.5 local edge=(0.3*0.3/2-0.3*z)/2 near(top(fragment,edge+0.02,z),2,"inside the cut") near(top(fragment,edge-0.02,z),nil,"outside the cut") fragment.Parent=nil
 -- Saved shapes are operands with their own geometry, and clients and clones share them.
 local G=game:GetService("GeometryService") local hole=list.hole_Precise
 local plug=Instance.new("Part") plug.Size=V(2,4,2) plug.Position=hole.Position
 near(mass(G:UnionAsync(hole,{plug})[1]),64,"plugged") near(mass(G:SubtractAsync(plug,{hole})[1]),16,"kept plug")
 local copy=hole:Clone() copy.Name="Copy" copy.Parent=workspace near(top(copy,0,0),nil,"clone") near(top(copy,1.5,0),2,"clone rim")
 task.wait(0.2)
 assert(headless.client(game.Players:GetPlayers()[1],[[
  local at=workspace:WaitForChild("Copy").Position local d=Vector3.new(0,-20,0)
  return workspace:Raycast(at+Vector3.new(0,9,0),d)==nil and workspace:Raycast(at+Vector3.new(1.5,9,0),d).Instance.Name=="Copy"
 ]]))
 local other=Instance.new("UnionOperation") assert(other.CollisionFidelity==Enum.CollisionFidelity.Box)
 other:SubstituteGeometry(hole) near(mass(other),48,"substituted")
 -- Data of another kind leaves the box.
 assert(Instance.new("MeshPart").CollisionFidelity==Enum.CollisionFidelity.Box)
 "#,
        true,
    );
}

#[test]
fn geometry_service_breaks_parts_into_fragments() {
    test(
        r#"
 local G,V=game:GetService("GeometryService"),Vector3.new
 local function part(size,at)
  local p=Instance.new("Part") p.Anchored=true p.Size=size p.Position=at p.CustomPhysicalProperties=PhysicalProperties.new(1,0.3,0.5) return p
 end
 local function near(a,b,what) assert((typeof(a)=="number" and math.abs(a-b) or (a-b).Magnitude)<1e-3,`{what}: {a}, not {b}`) end
 local a=part(V(4,4,4),V(0,10,0)) a.Color=Color3.new(1,0,0)
 -- One MeshPart a site, in the sites' order, keeping the part's CFrame, as Studio gave.
 local two=G:FragmentAsync(a,{V(1,10,0),V(-1,10,0),V(0,10,5)})
 assert(#two==2 and two[1].Index==1 and two[2].Index==2)
 local m=two[1].Instance
 assert(m.ClassName=="MeshPart" and m.Name=="MeshPart" and m.Parent==nil and m.Color==a.Color and m.Anchored and m.CollisionFidelity==Enum.CollisionFidelity.Default)
 near(m.Size,V(2,4,4),"size") near(m.Position,V(0,10,0),"position") near(m.ExtentsCFrame.Position,V(1,10,0),"extents") near(m.Mass,32,"mass")
 -- Grouped sites merge their cells, which come apart where they do not touch.
 local groups={{V(-1.5,10,0),V(1.5,10,0)},V(0,10,0)}
 local split=G:FragmentAsync(a,groups) assert(#split==3 and split[1].Index==1 and split[2].Index==1 and split[3].Index==2)
 near(split[1].Instance.ExtentsCFrame.Position,V(-1.375,10,0),"left") near(split[3].Instance.Mass,24,"middle")
 assert(split[1].Instance.CollisionFidelity==Enum.CollisionFidelity.Default and split[3].Instance.CollisionFidelity==Enum.CollisionFidelity.Hull)
 local whole=G:FragmentAsync(a,groups,{SplitApart=false}) assert(#whole==2) near(whole[1].Instance.Mass,40,"both sides")
 assert(#G:FragmentAsync(a,{})==0 and #G:FragmentAsync(a,{V(0,10,0),V(100,10,0)})==1 and #G:FragmentAsync(a,{V(-1,10,0),V(-1,10,0),V(1,10,0)})==3)
 -- Generated sites fill the part with fragments that add up to it.
 for _,row in {{V(4,4,4),nil,8},{V(20,10,1),nil,18},{V(100,1,100),nil,64},{V(4,4,4),1,64},{V(20,10,1),2,50}} do
  assert(#G:GenerateFragmentSites(part(row[1],V()),row[2] and {SiteSpacing=row[2]})==row[3],tostring(row[1]))
 end
 local wall=part(V(20,10,1),V(0,5,0)) wall.CFrame*=CFrame.Angles(0,0.5,0)
 local sum,parts=0,G:FragmentAsync(wall,G:GenerateFragmentSites(wall,{SiteSpacing=2}))
 for _,f in parts do sum+=f.Instance.Mass end
 assert(#parts>30) near(sum,200,"wall") near(parts[1].Instance.CFrame.Position,V(0,5,0),"frame")
 -- Around a point, the first entry holds the sites outside the radius: the wall left over.
 local at=wall.CFrame*V(5,0,0)
 local sites=G:GenerateFragmentSites(wall,{Origin=at,Radius=2})
 assert(type(sites[1])=="table" and #sites>20 and #sites+#sites[1]==344,#sites)
 for i=2,#sites do assert((sites[i]-at).Magnitude<2) end for _,s in sites[1] do assert((s-at).Magnitude>=2) end
 local shot=G:FragmentAsync(wall,sites) wall:Destroy()
 for _,f in shot do local p=f.Instance p.Name=if f.Index==1 then "Rest" else "Chip" p.Anchored=f.Index==1 p.Parent=workspace end
 -- Loose chips fall, some wedged on the rim; without them there is a hole.
 local look=wall.CFrame.LookVector
 local function through(o) return workspace:Raycast(o-look*3,look*6) end
 assert(through(at).Instance.Name=="Chip")
 task.wait(1)
 local fell=0 for _,f in shot do if f.Index>1 then if f.Instance.Position.Y<4.5 then fell+=1 end f.Instance:Destroy() end end
 assert(fell>5,fell) assert(through(at)==nil and through(wall.CFrame*V(-5,0,0)).Instance.Name=="Rest")
 -- Fragments join again, as MeshParts.
 local joined=G:UnionAsync(two[1].Instance,{two[2].Instance}) assert(#joined==1 and joined[1].ClassName=="MeshPart") near(joined[1].Mass,64,"joined")
 local function fails(text,f,...) local ok,e=pcall(f,G,...) assert(not ok and tostring(e):find(text,1,true),tostring(e)) end
 fails("Argument 2 missing or nil",G.FragmentAsync,a) fails("non-Vector3 value",G.FragmentAsync,a,{5}) fails("Key 'Foo' is not a valid option.",G.FragmentAsync,a,{V()},{Foo=1})
 fails("expected 'BasePart' instance type",G.FragmentAsync,Instance.new("Folder"),{V()}) fails("Argument 1 missing or nil",G.GenerateFragmentSites)
 fails("Either both origin and radius",G.GenerateFragmentSites,a,{Radius=1}) fails("SiteSpacing must be a positive number.",G.GenerateFragmentSites,a,{SiteSpacing=-1})
 "#,
    )
}

// The rows Studio returned on 2026-12-22 for the same parts.
#[test]
fn geometry_service_recommends_constraints_to_preserve() {
    test(
        r#"
 local G,V=game:GetService("GeometryService"),Vector3.new
 local O=V(0,50,0)
 local function part(name,size,at) local p=Instance.new("Part") p.Name=name p.Anchored=true p.Size=size p.Position=O+at p.Parent=workspace return p end
 local main,cut=part("Main",V(10,4,4),V()),part("Cut",V(2,6,6),V())
 local left,right,far,mid=part("Left",V(2,2,2),V(-6,0,0)),part("Right",V(2,2,2),V(6,0,0)),part("Far",V(2,2,2),V(0,20,0)),part("Mid",V(2,2,2),V(0,3,0))
 local function att(name,p,at) local a=Instance.new("Attachment") a.Name=name a.Position=at a.Parent=p return a end
 local aL,aR,aM=att("aL",main,V(-5,0,0)),att("aR",main,V(5,0,0)),att("aM",main,V(0,2,0))
 att("free",main,V(-4,2,0)) att("float",main,V(-8,0,0))
 local b1,b2,b3=att("b1",left,V()),att("b2",right,V()),att("b3",mid,V())
 local function con(name,class,a,b,parent) local c=Instance.new(class) c.Name=name c.Attachment0=a c.Attachment1=b c.Parent=parent return c end
 con("hinge","HingeConstraint",aL,b1,main) con("other","HingeConstraint",b2,aR,right) con("rope","RopeConstraint",aM,b3,main)
 con("loose","RodConstraint",aL,b1,workspace) con("self","RopeConstraint",aL,aR,main) con("half","VectorForce",aR,nil,main)
 local function weld(name,class,a,b,parent) local c=Instance.new(class) c.Name=name c.Part0=a c.Part1=b c.Parent=parent return c end
 weld("wL","WeldConstraint",main,left,main) weld("wR","WeldConstraint",right,main,right) weld("wFar","WeldConstraint",main,far,main) weld("wMid","WeldConstraint",main,mid,main)
 weld("nL","NoCollisionConstraint",main,left,main) weld("off","WeldConstraint",main,left,main).Enabled=false weld("rigid","Weld",main,left,main)
 local parts=G:SubtractAsync(main,{cut}) parts[1].Name="A" parts[2].Name="B"
 local function rows(options,results)
  local out={}
  for _,r in G:CalculateConstraintsToPreserve(main,results or parts,options) do
   local function n(key) return r[key] and r[key].Name or "-" end
   local s
   if r.Attachment then s=`{n("Attachment")}>{n("AttachmentParent")} {n("Constraint")}>{n("ConstraintParent")}`
   elseif r.WeldConstraint then s=`{n("WeldConstraint")}>{n("WeldConstraintParent")} {n("WeldConstraintPart0")}+{n("WeldConstraintPart1")}`
   else s=`{n("NoCollisionConstraint")}>{n("NoCollisionParent")} {n("NoCollisionPart0")}+{n("NoCollisionPart1")}` end
   table.insert(out,s)
  end
  table.sort(out) return table.concat(out,"\n")
 end
 local function same(got,want) want=want:split(",") table.sort(want) want=table.concat(want,"\n") assert(got==want,`\n{got}\nnot\n{want}`) end
 local held="aL>A hinge>A,aL>A loose>-,aL>A self>A,aR>B other>Right,aR>B self>B,aR>B half>B"
 local none="nL>A A+Left,nL>B B+Left"
 local welds="wL>A A+Left,wR>Right Right+B,wFar>- Main+Far,wMid>A A+Mid,wMid>B B+Mid"
 same(rows(),`{held},aM>- rope>-,{none},{welds}`)
 -- A tolerance keeps attachments whose surface moved away; free ones stay on request.
 same(rows({tolerance=0.9}),`{held},aM>- rope>-,{none},{welds}`)
 same(rows({tolerance=1,dropAttachmentsWithoutConstraints=false}),`{held},aM>A rope>A,free>A ->-,float>A ->-,{none},{welds}`)
 same(rows({weldConstraintPreserve=Enum.WeldConstraintPreserve.None}),`{held},aM>- rope>-,{none}`)
 same(rows({weldConstraintPreserve="All"}),`{held},aM>- rope>-,{none},wL>A A+Left,wL>B B+Left,wR>Right Right+A,wR>Right Right+B,wFar>A A+Far,wFar>B B+Far,wMid>A A+Mid,wMid>B B+Mid`)
 same(rows(nil,{}),"aL>- hinge>-,aL>- loose>-,aL>- self>-,aR>- other>-,aR>- self>-,aR>- half>-,aM>- rope>-,wL>- Main+Left,wR>- Right+Main,wFar>- Main+Far,wMid>- Main+Mid")
 -- Following the rows moves a hinge onto its half.
 for _,p in parts do p.Parent=workspace end
 for _,r in G:CalculateConstraintsToPreserve(main,parts) do if r.Constraint then r.Attachment.Parent=r.AttachmentParent r.Constraint.Parent=r.ConstraintParent end end
 assert(aL.Parent==parts[1] and parts[1].hinge.Attachment0==aL and (aL.WorldPosition-V(-5,50,0)).Magnitude<1e-3)
 local function fails(text,...) local ok,e=pcall(G.CalculateConstraintsToPreserve,G,...) assert(not ok and tostring(e):find(text,1,true),tostring(e)) end
 fails("Argument 2 missing or nil",main) fails("source cannot be nil",nil,parts) fails("source input must be a BasePart",workspace,parts)
 fails("parts in destination input must be a BasePart",main,{workspace}) fails("Unable to cast value to Object",main,{5}) fails("Unable to cast double to Array",main,5)
 fails("'foo' is not a valid member of CSGConstraintOptions",main,parts,{foo=1}) fails("'tolerance' needs to be a float",main,parts,{tolerance="x"})
 fails("needs to be a Enum.WeldConstraintPreserve",main,parts,{weldConstraintPreserve=1})
 "#,
    );
}

#[test]
fn geometry_service_sweeps_parts() {
    test(
        r#"
 local G,V=game:GetService("GeometryService"),Vector3.new
 local function near(a,b,what,slack) assert((typeof(a)=="number" and math.abs(a-b) or (a-b).Magnitude)<(slack or 1e-3),`{what}: {a}, not {b}`) end
 local function part(size,shape) local p=Instance.new("Part") p.Anchored=true p.Size=size p.Shape=shape or Enum.PartType.Block p.CustomPhysicalProperties=PhysicalProperties.new(1,0.3,0.5) return p end
 local block=part(V(2,2,2)) block.Position=V(500,0,0) block.Color=Color3.new(1,0,0)
 -- The path places the part in the world, wherever the part is.
 local bar=G:SweepPartAsync(block,{CFrame.new(0,10,0),CFrame.new(8,10,0)})
 assert(bar.ClassName=="MeshPart" and bar.Parent==nil and bar.Color==block.Color and bar.Anchored)
 near(bar.Size,V(10,2,2),"bar") near(bar.ExtentsCFrame.Position,V(4,10,0),"bar place") near(bar.Mass,40,"bar mass")
 -- A slanted step is a hull; corners join without counting twice.
 near(G:SweepPartAsync(block,{CFrame.new(),CFrame.new(4,4,0)}).Mass,8+2*(4*2+4*2),"slant")
 local bend=G:SweepPartAsync(block,{CFrame.new(0,10,0),CFrame.new(8,10,0),CFrame.new(8,10,8)},{CollisionFidelity=Enum.CollisionFidelity.PreciseConvexDecomposition})
 near(bend.Mass,2*(10*2+8*2),"bend") near(bend.Size,V(10,2,10),"bend size")
 bend.Parent=workspace
 local function hit(x,z) return workspace:Raycast(V(x,20,z),V(0,-20,0))~=nil end
 assert(hit(0,0) and hit(8,8) and hit(8,0) and not hit(2,6)) bend:Destroy()
 -- One CFrame gives the part's hull there: a dumbbell's is a bar.
 local ends=G:UnionAsync(part(V(2,2,2)),{(function() local p=part(V(2,2,2)) p.Position=V(6,0,0) return p end)()},{SplitApart=false})[1]
 near(ends.Mass,16,"ends") near(G:SweepPartAsync(ends,{CFrame.new(0,5,0)}).Mass,32,"hull")
 -- Roblox's own example, a ball along a spiral, and a cut made with a sweep.
 local ball,path=part(V(1,1,1),Enum.PartType.Ball),{}
 for i=1,50 do path[i]=CFrame.Angles(0,i*0.5,0)*CFrame.new(0,i*0.1,-1) end
 local spring=G:SweepPartAsync(ball,path) near(spring.Size,V(3,5.9,3),"spring",0.05)
 near(spring.Mass,19.3,"spring mass",0.7) spring.Parent=workspace
 assert(workspace:Raycast(V(0,20,0),V(0,-40,0))==nil and workspace:Raycast(V(1,20,0),V(0,-40,0)))
 local tube=G:SweepPartAsync(ball,{CFrame.new(),CFrame.new(10,0,0)}) near(tube.Mass,math.pi*0.25*10+math.pi/6,"tube",0.2)
 local wall=part(V(10,10,1)) local blade=part(V(0.2,0.2,15))
 local halves=G:SubtractAsync(wall,{G:SweepPartAsync(blade,{CFrame.new(-8,-1,0),CFrame.new(0,1,0),CFrame.new(8,-1,0)})})
 assert(#halves==2,#halves) near(halves[1].Mass+halves[2].Mass,100-0.2*10-2*0.2*0.25*5,"halves",0.6)
 local function fails(text,...) local ok,e=pcall(G.SweepPartAsync,G,...) assert(not ok and tostring(e):find(text,1,true),tostring(e)) end
 fails("Argument 1 missing or nil") fails("Argument 2 missing or nil",block) fails("non-CFrame",block,{5}) fails("empty",block,{}) fails("expected 'BasePart' instance type",workspace,path)
 fails("Key 'Foo' is not a valid option.",block,path,{Foo=1}) fails("SplitApart",block,path,{SplitApart=false}) fails("MeshParts",Instance.new("MeshPart"),path)
 "#,
    );
}

#[test]
fn solid_operations_collide_as_their_shape() {
    run(
        &["--empty", "--clients", "1"],
        r#"
 local G,V=game:GetService("GeometryService"),Vector3.new
 local function part(size,at,shape)
  local p=Instance.new("Part") p.Anchored=true p.Size=size p.Position=at p.Shape=shape or Enum.PartType.Block return p
 end
 local down=V(0,-20,0)
 local at=V(0,10,0)
 local plate=part(V(12,2,12),at)
 local function bored(fidelity) return G:SubtractAsync(plate,{part(V(4,6,4),at)},{CollisionFidelity=fidelity})[1] end
 -- Rays, overlaps and nearest points follow the hole, unless the fidelity fills it.
 for _,row in {{"Default",false},{"PreciseConvexDecomposition",false},{"Hull",true},{"Box",true}} do
  local u=bored(Enum.CollisionFidelity[row[1]]) u.Parent=workspace
  local hit=workspace:Raycast(V(0.3,20,0.2),down)
  assert((hit~=nil)==row[2],row[1])
  assert(#workspace:GetPartBoundsInBox(CFrame.new(at),V(1,1,1))==(if row[2] then 1 else 0),row[1])
  local rim=workspace:Raycast(V(4,20,0),down) assert(rim.Instance==u and math.abs(rim.Position.Y-11)<1e-3 and rim.Normal.Y>0.999)
  u:Destroy()
 end
 local u=bored() u.Parent=workspace
 local wall=workspace:Raycast(at,V(9,0,0)) assert(math.abs(wall.Position.X-2)<1e-3 and wall.Normal.X< -0.999)
 assert((u:GetClosestPointOnSurface(at+V(1.5,0,0))-(at+V(2,0,0))).Magnitude<1e-3)
 assert(workspace:Spherecast(V(0,20,0),1.9,down)==nil and workspace:Spherecast(V(0,20,0),2.2,down).Instance==u)
 assert(workspace:Blockcast(CFrame.new(0,20,0),V(3.8,1,3.8),down)==nil and workspace:Blockcast(CFrame.new(0,20,0),V(4.2,1,3.8),down).Instance==u)
 -- A model's box follows geometry that is off its part's center.
 local pair=G:UnionAsync(part(V(4,4,4),V(0,40,0)),{part(V(2,2,8),V(3,40,0))})[1]
 local m=Instance.new("Model") pair.Parent=m m.Parent=workspace
 local cf,size=m:GetBoundingBox() assert((cf.Position-V(1,40,0)).Magnitude<1e-3 and (size-V(6,4,8)).Magnitude<1e-3)
 assert(workspace:Raycast(V(3,60,3.5),V(0,-40,0)) and not workspace:Raycast(V(0,60,3.5),V(0,-40,0)))
 -- A new fidelity takes effect on a part in the world, and a clone shares the solid.
 local c=u:Clone() c.Position=V(40,10,0) c.Parent=workspace
 assert(not workspace:Raycast(V(40,20,0),down) and workspace:Raycast(V(44,20,0),down).Instance==c)
 c.CollisionFidelity=Enum.CollisionFidelity.Box assert(workspace:Raycast(V(40,20,0),down).Instance==c)

 -- A ball drops through the hole and a wider one rests on it.
 local floor=part(V(60,1,60),V(0,0,0)) floor.Parent=workspace
 local small,wide=part(V(3,3,3),V(0,16,0),Enum.PartType.Ball),part(V(6,1,6),V(0,14,0))
 small.Anchored,small.Parent=false,workspace task.wait(2)
 assert(small.Position.Y<2.2,tostring(small.Position)) small:Destroy()
 wide.Anchored,wide.Parent=false,workspace task.wait(2)
 assert(math.abs(wide.Position.Y-11.5)<0.1,tostring(wide.Position)) wide:Destroy()
 -- A loose union falls and settles on its own shape: a table on its legs.
 local top=part(V(6,1,6),V(20,8,0))
 local legs={} for _,x in {-2.5,2.5} do for _,z in {-2.5,2.5} do table.insert(legs,part(V(1,3,1),V(20+x,6,z))) end end
 top.Anchored=false
 local desk=G:UnionAsync(top,legs)[1] desk.Parent=workspace task.wait(2)
 assert(math.abs(desk.ExtentsCFrame.Position.Y-2.5)<0.1 and desk.CFrame.UpVector.Y>0.99,tostring(desk.Position))
 assert(not workspace:Raycast(V(20,1.5,-8),V(0,0,16)) and workspace:Raycast(V(22.5,1.5,-8),V(0,0,16)).Instance==desk)
 -- Clients cast against the same shape.
 u.Name="Plate" task.wait(0.2)
 assert(headless.client(game.Players:GetPlayers()[1],[[
  local d=Vector3.new(0,-5,0)
  return workspace:Raycast(Vector3.new(0,13,0),d)==nil and workspace:Raycast(Vector3.new(4,13,0),d).Instance==workspace.Plate
 ]]))
 -- A character walks over the seams between a floor's pieces and falls down its hole.
 local deck=G:SubtractAsync(part(V(60,2,60),V(200,29,0)),{part(V(8,6,8),V(200,29,0)),part(V(4,6,4),V(185,29,9),Enum.PartType.Block)})[1] deck.Parent=workspace
 local p=game.Players:GetPlayers()[1] p:LoadCharacter() local ch=p.Character
 ch:PivotTo(CFrame.new(175,34,0)) task.wait(0.5)
 local y=ch.HumanoidRootPart.Position.Y
 ch.Humanoid:MoveTo(V(193,30,0)) ch.Humanoid.MoveToFinished:Wait()
 assert(math.abs(ch.HumanoidRootPart.Position.X-193)<1.5 and math.abs(ch.HumanoidRootPart.Position.Y-y)<0.05,tostring(ch.HumanoidRootPart.Position))
 ch.Humanoid:MoveTo(V(200,30,0)) task.wait(1) assert(ch.HumanoidRootPart.Position.Y<y-3,tostring(ch.HumanoidRootPart.Position))
 "#,
        true,
    );
}

#[test]
fn substituted_geometry_keeps_the_part_and_takes_the_source_size() {
    test(
        r#"
 local V=Vector3.new
 local function part(size,cf)
  local p=Instance.new("Part") p.Anchored=true p.Size=size p.CFrame=cf p.Parent=workspace
  return p
 end
 local main=part(V(4,4,4),CFrame.new(0,10,0)):UnionAsync({part(V(2,2,8),CFrame.new(3,10,0))})
 local other=part(V(10,1,1),CFrame.new(50,5,5)):UnionAsync({part(V(1,6,1),CFrame.new(50,5,5))})
 main.Name="Main" main.Color=Color3.new(1,0,0) main:SetAttribute("x",1) main.Parent=workspace
 local at=Instance.new("Attachment") at.Position=V(1,2,3) at.Parent=main
 local cf=main.CFrame
 -- The source's own size does not matter: its geometry keeps the size it was made at.
 other.Size=V(20,12,2)
 main:SubstituteGeometry(other)
 assert(main.Size==V(10,6,1) and main.CFrame==cf and other.Size==V(20,12,2), tostring(main.Size))
 assert(main.Name=="Main" and main.Color==Color3.new(1,0,0) and main:GetAttribute("x")==1 and at.Parent==main)
 assert(workspace:Raycast(V(5.9,20,0),V(0,-20,0)).Instance==main and not workspace:Raycast(V(6.1,20,0),V(0,-20,0)))
 -- Its geometry is now the source's, which it passes on.
 local third=Instance.new("UnionOperation")
 third:SubstituteGeometry(main)
 assert(third.Size==V(10,6,1))
 -- Parts, meshes and nil change nothing; a new operation has no geometry.
 main:SubstituteGeometry(Instance.new("Part"))
 main:SubstituteGeometry(Instance.new("MeshPart"))
 main:SubstituteGeometry(nil)
 assert(main.Size==V(10,6,1))
 main:SubstituteGeometry(Instance.new("NegateOperation"))
 assert(main.Size==V(1,1,1))
 assert(not pcall(main.SubstituteGeometry,main,"x"))
 assert(not pcall(function() return Instance.new("Part"):SubstituteGeometry(other) end))
"#,
    )
}

#[test]
fn collision_summaries_report_each_frames_contacts() {
    test(
        r#"
 local V=Vector3.new
 local floor=Instance.new("Part") floor.Anchored=true floor.Size=V(20,1,20) floor.Parent=workspace
 local box=Instance.new("Part") box.Size=V(2,2,2) box.Position=V(0,1.5,0) box.Parent=workspace
 local ghost=Instance.new("Part") ghost.CanCollide=false ghost.Size=V(2,2,2) ghost.Position=V(0,1.5,1) ghost.Parent=workspace
 local calls,last=0,nil
 local c=box:BindToCollisionSummaries(function(list) calls+=1 last=list end)
 task.wait(0.1)
 assert(calls==6 and #last==1,calls)
 -- The loose box rests on the floor, settling by a hair.
 local s=last[1]
 assert(s.Part0==box and s.Part1==floor and (s.Point-V(0,0.5,0)).Magnitude<0.01 and (s.Normal-V(0,-1,0)).Magnitude<1e-3)
 assert(math.abs(s.Area-4)<0.05 and s.RelativeVelocity.Magnitude<0.5 and s.Time>0, s.Area)
 -- The other part's subscription sees itself as Part0, with the normal flipped.
 local seen
 local d=floor:BindToCollisionSummaries(function(list) seen=list[1] end)
 task.wait()
 assert(seen.Part0==floor and seen.Part1==box and (seen.Normal-V(0,1,0)).Magnitude<1e-3)
 d:Disconnect()
 c:Disconnect()
 assert(not c.Connected)
 local before=calls
 task.wait(0.1)
 assert(calls==before)
 -- A part touching nothing gets no calls; a destroyed part ends its subscriptions.
 box.Position=V(0,10,0)
 local e=box:BindToCollisionSummaries(function() calls+=1 end)
 task.wait(0.1)
 assert(calls==before)
 box:Destroy()
 task.wait()
 assert(not e.Connected)
 assert(not pcall(floor.BindToCollisionSummaries,floor))
 assert(not pcall(Instance.new("Part").BindToCollisionSummaries,Instance.new("Part"),print))
"#,
    )
}

#[test]
fn assembly_mass_sums_the_assemblys_parts() {
    test(
        r#"
 local V=Vector3.new
 local function block(x,density)
  local p=Instance.new("Part") p.Size=V(2,2,2) p.Position=V(x,50,0) p.CanCollide=false
  p.CustomPhysicalProperties=PhysicalProperties.new(density,0,0) return p
 end
 local function weld(a,b) local w=Instance.new("WeldConstraint") w.Part0=a w.Part1=b w.Parent=a end
 -- A character's mass is all its parts', so a force of its weight holds it up.
 local player=game:GetService("Players"):GetPlayers()[1]
 player:LoadCharacterAsync()
 local sum=0
 for _,p in player.Character:GetDescendants() do if p:IsA("BasePart") then sum+=p.Mass end end
 assert(math.abs(player.Character.HumanoidRootPart.AssemblyMass-sum)<1e-3 and sum>10, player.Character.HumanoidRootPart.AssemblyMass)
 -- An assembly with an anchored part has infinite mass, centered on that part.
 local a,b=block(0,1),block(4,1) a.Anchored=true weld(a,b) a.Parent=workspace b.Parent=workspace
 assert(b.AssemblyMass==math.huge and (b.AssemblyCenterOfMass-a.Position).Magnitude<1e-4)
 -- Massless parts count only as the root, and outside the game a part is alone.
 local c,d=block(20,1),block(24,1) d.Massless=true weld(c,d)
 assert(c.AssemblyMass==8 and d.AssemblyMass==8)
 c.Parent=workspace d.Parent=workspace
 assert(math.abs(d.AssemblyMass-8)<1e-3, d.AssemblyMass)
"#,
    )
}
#[test]
fn body_movers_drive_loose_parts_as_in_studio() {
    test(
        r#"
 local V=Vector3.new
 workspace.Gravity=0
 local n=0
 local function mover(class,props,cf)
  n+=1
  local p=Instance.new("Part") p.Size=V(2,2,2) p.CanCollide=false
  p.CustomPhysicalProperties=PhysicalProperties.new(1,0,0)
  p.CFrame=CFrame.new(n*60,900,0)*(cf or CFrame.identity)
  local b=Instance.new(class)
  for k,v in props do b[k]=v end
  if class=="BodyPosition" then b.Position=p.Position+(props.Position or Vector3.zero) end
  b.Parent=p p.Parent=workspace
  return p,b,p.Position
 end
 local function near(a,b,e,what) assert(math.abs(a-b)<=e,`{what}: {a}, want {b}`) end
 local big=Vector3.one*1e9
 -- Velocity is met at once with enough force, whatever P; MaxForce limits each axis.
 local fast=mover("BodyVelocity",{Velocity=V(10,0,0),MaxForce=big,P=1})
 local weak=mover("BodyVelocity",{Velocity=V(10,10,0),MaxForce=V(40,0,0)})
 local push=mover("BodyForce",{Force=V(80,0,0)})
 local thrust=mover("BodyThrust",{Force=V(80,0,0),Location=V(0,0,1)})
 local spin=mover("BodyAngularVelocity",{AngularVelocity=V(0,5,0),MaxTorque=big})
 local slow=mover("BodyAngularVelocity",{AngularVelocity=V(0,5,0),MaxTorque=V(0,20,0)})
 local place,goal,from=mover("BodyPosition",{Position=V(10,0,0),MaxForce=big})
 local reached=0
 goal.ReachedTarget:Connect(function() reached+=1 end)
 -- The default MaxTorque leaves Y alone, so the pitch settles at 1 radian.
 local pitch=mover("BodyGyro",{CFrame=CFrame.Angles(1,1,0)})
 -- Limits are along the part's axes: turned 90 degrees, world pitch is its roll.
 local turned=CFrame.Angles(0,math.pi/2,0)
 local blocked=mover("BodyGyro",{CFrame=CFrame.Angles(0.6,0,0)*turned,MaxTorque=V(1e9,0,0)},turned)
 local rolled=mover("BodyGyro",{CFrame=CFrame.Angles(0.6,0,0)*turned,MaxTorque=V(0,0,1e9)},turned)
 task.wait(0.5)
 near(fast.AssemblyLinearVelocity.X,10,1e-3,"BodyVelocity")
 near(weak.AssemblyLinearVelocity.X,2.5,0.2,"BodyVelocity MaxForce")
 near(weak.AssemblyLinearVelocity.Y,0,1e-4,"BodyVelocity off axis")
 near(push.AssemblyLinearVelocity.X,5,0.35,"BodyForce")
 assert(thrust.AssemblyAngularVelocity.Y>5 and thrust.AssemblyLinearVelocity.Magnitude>2)
 near(spin.AssemblyAngularVelocity.Y,5,1e-2,"BodyAngularVelocity")
 near(slow.AssemblyAngularVelocity.Y,1.875,0.15,"BodyAngularVelocity MaxTorque")
 -- Studio had gone about 7 of the 10 studs after half a second at the default P and D.
 near((place.Position-from).X,7,0.5,"BodyPosition")
 assert(reached==0)
 task.wait(3)
 near((place.Position-from).X,10,0.02,"BodyPosition")
 assert(reached==1,reached)
 goal.Position+=V(0,2,0)
 task.wait(3)
 assert(reached==2,reached)
 local x,y,z=pitch.CFrame:ToOrientation()
 near(x,1,0.01,"BodyGyro pitch") near(y,0,1e-3,"BodyGyro yaw") near(z,0,1e-3,"BodyGyro roll")
 assert(select(3,blocked.CFrame:ToOrientation())==0)
 near(select(3,rolled.CFrame:ToOrientation()),0.6,0.01,"BodyGyro roll")
 assert(goal:GetLastForce()==Vector3.zero)
 -- Destroying a mover ends its hold.
 workspace.Gravity=196.2
 task.wait(0.5)
 near((place.Position-from).Y,2,0.05,"BodyPosition against gravity")
 goal:Destroy()
 task.wait(0.5)
 assert(place.AssemblyLinearVelocity.Y<-80,place.AssemblyLinearVelocity.Y)
"#,
    )
}
#[test]
fn rocket_propulsion_flies_to_its_target() {
    test(
        r#"
 local V=Vector3.new
 workspace.Gravity=0
 local target=Instance.new("Part") target.Anchored=true target.CanCollide=false target.Position=V(60,900,-60) target.Parent=workspace
 local p=Instance.new("Part") p.Size=V(2,2,2) p.CanCollide=false p.Position=V(0,900,0)
 p.CustomPhysicalProperties=PhysicalProperties.new(1,0,0)
 local r=Instance.new("RocketPropulsion") r.Target=target r.Parent=p p.Parent=workspace
 local reached=0
 r.ReachedTarget:Connect(function() reached+=1 end)
 task.wait(0.5)
 assert(p.Position==V(0,900,0),"nothing moves before Fire")
 r:Fire()
 task.wait(1)
 -- It flies at MaxSpeed, facing the target.
 assert(math.abs(p.AssemblyLinearVelocity.Magnitude-30)<0.05,p.AssemblyLinearVelocity.Magnitude)
 assert(p.CFrame.LookVector:Dot((target.Position-p.Position).Unit)>0.999 and reached==0)
 task.wait(1.8)
 assert(reached==1 and (p.Position-target.Position).Magnitude<4,(p.Position-target.Position).Magnitude)
 r:Abort()
 local v=p.AssemblyLinearVelocity
 task.wait(0.2)
 assert((p.AssemblyLinearVelocity-v).Magnitude<1e-3)
"#,
    )
}
#[test]
fn movers_push_and_turn_characters() {
    test(
        r#"
 local V=Vector3.new
 local floor=Instance.new("Part") floor.Size=V(800,1,400) floor.Anchored=true floor.Parent=workspace
 local player=game:GetService("Players"):GetPlayers()[1]
 player:LoadCharacterAsync()
 local character=player.Character
 local root,humanoid=character.HumanoidRootPart,character.Humanoid
 local function near(a,b,e,what) assert(math.abs(a-b)<=e,`{what}: {a}, want {b}`) end
 local during
 local function run(class,props,seconds)
  root.AssemblyLinearVelocity=Vector3.zero
  character:PivotTo(CFrame.new(0,4,0))
  task.wait(0.5)
  local a=Instance.new("Attachment") a.Parent=root
  local m=Instance.new(class)
  for k,v in props do m[k]=v end
  if m:IsA("Constraint") then m.Attachment0=a end
  m.Parent=root
  local from=root.Position
  task.wait(seconds)
  local v,moved,yaw=root.AssemblyLinearVelocity,root.Position-from,select(2,root.CFrame:ToOrientation())
  during=humanoid:GetState()
  m:Destroy() a:Destroy()
  return v,moved,yaw
 end
 local big=Vector3.one*1e9
 -- Strong movers carry a character along the ground, which stays on it.
 local v,moved=run("BodyVelocity",{Velocity=V(50,0,0),MaxForce=big},0.4)
 near(v.X,50,0.01,"BodyVelocity") near(moved.X,20,1.5,"BodyVelocity") near(moved.Y,0,0.05,"height")
 assert(during==Enum.HumanoidStateType.Running,during)
 v=run("LinearVelocity",{VectorVelocity=V(0,0,50),MaxForce=1e9},0.4)
 near(v.Z,50,0.01,"LinearVelocity")
 -- A push the humanoid can resist only shifts it: Studio read 2.78 and 3.48.
 near(run("BodyVelocity",{Velocity=V(50,0,0)},0.4).X,2.78,0.2,"default MaxForce")
 near(run("VectorForce",{Force=V(5000,0,0),RelativeTo=Enum.ActuatorRelativeTo.World},0.4).X,3.48,0.2,"VectorForce")
 task.wait(0.2)
 near(root.AssemblyLinearVelocity.X,0,0.05,"after the push")
 -- Up, and to a point in the air.
 v,moved=run("BodyVelocity",{Velocity=V(0,30,0),MaxForce=big},0.4)
 near(v.Y,30,0.01,"rise") near(moved.Y,12,1,"rise")
 v,moved=run("BodyPosition",{Position=V(0,14,0),MaxForce=big},2.5)
 near(root.Position.Y,14,0.2,"BodyPosition")
 v,moved=run("AlignPosition",{Mode=Enum.PositionAlignmentMode.OneAttachment,Position=V(10,10,0),MaxForce=1e9},1.5)
 near((root.Position-V(10,10,0)).Magnitude,0,0.1,"AlignPosition")
 task.wait(1)
 assert(humanoid.FloorMaterial~=Enum.Material.Air,"it lands once the mover goes")
 -- Turns are about the vertical, and characters stay upright.
 local _,_,yaw=run("BodyGyro",{CFrame=CFrame.Angles(0,1.5,0),MaxTorque=big},2)
 near(yaw,1.5,0.05,"BodyGyro")
 character:PivotTo(CFrame.new(0,4,0))
 _,_,yaw=run("BodyGyro",{CFrame=CFrame.Angles(0,-1.5,0)},0.5)
 near(yaw,0,1e-3,"BodyGyro with the default MaxTorque")
 _,_,yaw=run("AlignOrientation",{Mode=Enum.OrientationAlignmentMode.OneAttachment,CFrame=CFrame.Angles(0,1.5,0),MaxTorque=1e9,Responsiveness=20},1)
 near(yaw,1.5,0.05,"AlignOrientation")
 assert(root.CFrame.UpVector.Y>0.999)
 -- A LocalScript's mover dashes its own character, whose movement its client owns.
 character:PivotTo(CFrame.new(0,4,0))
 task.wait(0.5)
 headless.client(player,[[
  local root=game:GetService("Players").LocalPlayer.Character.HumanoidRootPart
  local dash=Instance.new("BodyVelocity")
  dash.Velocity=Vector3.new(80,0,0) dash.MaxForce=Vector3.new(1e6,0,1e6) dash.Parent=root
  task.delay(0.25,dash.Destroy,dash)
 ]])
 task.wait(1)
 assert(root.Position.X>18 and root.AssemblyLinearVelocity.Magnitude<0.1,root.Position)
"#,
    )
}

#[test]
fn fast_characters_stay_on_the_ground() {
    test(
        r#"
 local floor=Instance.new("Part") floor.Size=Vector3.new(2000,1,400) floor.Anchored=true floor.Parent=workspace
 local ramp=Instance.new("Part") ramp.Size=Vector3.new(400,1,40) ramp.Anchored=true
 ramp.CFrame=CFrame.new(0,40,100)*CFrame.Angles(0,0,math.rad(15)) ramp.Parent=workspace
 local player=game:GetService("Players"):GetPlayers()[1]
 player:LoadCharacterAsync()
 local character=player.Character
 local root,humanoid=character.HumanoidRootPart,character.Humanoid
 local states={}
 humanoid.StateChanged:Connect(function(_,new) table.insert(states,new.Name) end)
 for _,speed in {50,60,100,200} do
  character:PivotTo(CFrame.new(-900,4,0))
  root.AssemblyLinearVelocity=Vector3.zero
  task.wait(0.5)
  humanoid.WalkSpeed=speed
  table.clear(states)
  humanoid:Move(Vector3.xAxis)
  local low,high=math.huge,-math.huge
  for _=1,120 do
   task.wait()
   low,high=math.min(low,root.Position.Y),math.max(high,root.Position.Y)
  end
  humanoid:Move(Vector3.zero)
  assert(#states==0,`{speed}: {table.concat(states,",")}`)
  assert(high-low<0.05,`{speed}: height {low} to {high}`)
  assert(root.Position.X>-900+speed*1.8,`{speed}: {root.Position}`)
 end
 -- Up a slope too.
 character:PivotTo(CFrame.new(-100,20,100))
 root.AssemblyLinearVelocity=Vector3.zero
 task.wait(0.5)
 humanoid.WalkSpeed=100
 table.clear(states)
 humanoid:Move(Vector3.xAxis)
 task.wait(1.5)
 assert(#states==0,`slope: {table.concat(states,",")}`)
 assert(root.Position.Y>45,tostring(root.Position))
 "#,
    );
}

#[test]
fn the_most_responsive_align_movers_settle() {
    test(
        r#"
 local V=Vector3.new
 local p=Instance.new("Part") p.Size=V(2,2,2) p.Position=V(0,50,0) p.Parent=workspace
 local move=Instance.new("AlignPosition") move.Mode=Enum.PositionAlignmentMode.OneAttachment
 move.Attachment0=Instance.new("Attachment",p) move.MaxForce=1e9 move.Responsiveness=200 move.Position=V(0,55,5) move.Parent=p
 local q=Instance.new("Part") q.Size=V(2,2,2) q.Position=V(50,50,0) q.Parent=workspace
 local turn=Instance.new("AlignOrientation") turn.Mode=Enum.OrientationAlignmentMode.OneAttachment
 turn.Attachment0=Instance.new("Attachment",q) turn.MaxTorque=1e9 turn.Responsiveness=200 turn.CFrame=CFrame.Angles(0,1,0) turn.Parent=q
 task.wait(1)
 assert((p.Position-V(0,55,5)).Magnitude<0.01,tostring(p.Position))
 assert(math.abs(q.Orientation.Y-math.deg(1))<0.1,tostring(q.Orientation))
 "#,
    );
}

#[test]
fn sensors_measure_air_and_fluid_forces() {
    test(
        r#"
        local V = Vector3.new
        local function near(got, want, slack)
            assert((got - want).Magnitude <= (slack or 0.002), `{got} is not {want}`)
        end
        local part = Instance.new("Part")
        part.Size, part.Anchored, part.Parent = V(4, 1.2, 2), true, workspace
        local air, fluid = Instance.new("AtmosphereSensor"), Instance.new("FluidForceSensor")
        assert(air.AirDensity == 0 and air.RelativeWindVelocity == Vector3.zero and fluid.Force == Vector3.zero)
        assert(fluid:EvaluateAsync(V(50, 0, 0), Vector3.zero, CFrame.identity) == Vector3.zero)
        air.Parent, fluid.Parent = part, part
        -- Readings Studio gave at each height.
        for y, want in { [0] = 0.0012, [1000] = 0.00116458, [10000] = 0.00088936, [50000] = 0.00026833 } do
            part.Position = V(500, y, 0)
            assert(math.abs(air.AirDensity - want) < 1e-8, air.AirDensity)
        end
        assert(not pcall(function() air.AirDensity = 3 end))
        local changes = 0
        air.OnSensorOutputChanged:Connect(function() changes += 1 end)
        workspace.GlobalWind = V(10, 0, 3)
        near(air.RelativeWindVelocity, V(30, 0, 9))
        task.wait()
        assert(changes == 1)
        air.UpdateType = Enum.SensorUpdateType.Manual
        workspace.GlobalWind = Vector3.zero
        near(air.RelativeWindVelocity, V(30, 0, 9))

        local I, none = CFrame.identity, Vector3.zero
        near(fluid:EvaluateAsync(V(50, 0, 0), none, I), V(-7.2, 0, 0))
        near(fluid:EvaluateAsync(V(0, -50, 0), none, I), V(0, 24, 0))
        near(fluid:EvaluateAsync(V(50, 20, 0), none, CFrame.Angles(0, 0, 0.3)), V(-7.2915, -4.5991, 0))
        near(fluid:EvaluateAsync(V(50, 0, 0), none, CFrame.new(0, 50000, 0)), V(-1.61, 0, 0))
        local _, spin = fluid:EvaluateAsync(none, V(0, 10, 0), I)
        near(spin, V(0, -0.37256, 0))
        local force, torque = fluid:EvaluateAsync(V(50, 0, 0), V(0, 10, 0), I)
        near(force, V(-7.7865, 0, 0))
        near(torque, V(0, -1.6132, 0), 0.1)
        part.EnableFluidForces = false
        near(fluid:EvaluateAsync(V(50, 0, 0), none, I), none)
        part.EnableFluidForces = true
        -- Welded parts add theirs.
        local extra = Instance.new("Part")
        extra.Size, extra.CFrame, extra.Parent = Vector3.one, part.CFrame * CFrame.new(5, 0, 0), workspace
        local weld = Instance.new("WeldConstraint")
        weld.Part0, weld.Part1, weld.Parent = part, extra, part
        near(fluid:EvaluateAsync(V(0, 50, 0), none, I), V(0, -27, 0))
        extra:Destroy()

        local wedge = Instance.new("WedgePart")
        wedge.Size, wedge.Anchored, wedge.Parent = V(2, 4, 6), true, workspace
        fluid.Parent = wedge
        force, torque = fluid:EvaluateAsync(V(0, 50, 0), none, I)
        near(force, V(0, -32.9769, 9.9847))
        near(torque, V(-26.3213, 0, 0), 0.01)
        local corner = Instance.new("CornerWedgePart")
        corner.Size, corner.Anchored, corner.Parent = V(2, 4, 6), true, workspace
        fluid.Parent = corner
        force, torque = fluid:EvaluateAsync(V(50, 0, 0), none, I)
        near(force, V(-34.0997, 8.0501, 0), 0.01)
        near(torque, V(2.0128, 8.5248, 6.671), 0.02)
        local ball = Instance.new("Part")
        ball.Shape, ball.Size, ball.Anchored, ball.Parent = Enum.PartType.Ball, V(2, 2, 2), true, workspace
        fluid.Parent = ball
        near(fluid:EvaluateAsync(V(50, 0, 0), none, I), V(-6.1816, 0, 0), 0.1)
        ball.Shape, ball.Size = Enum.PartType.Cylinder, V(4, 2, 2)
        near(fluid:EvaluateAsync(V(50, 0, 0), none, I), V(-9.3056, 0, 0), 0.1)
        near(fluid:EvaluateAsync(V(0, 50, 0), none, I), V(0, -18.7898, 0), 0.1)
        local ok, err = pcall(fluid.EvaluateAsync, fluid, 1)
        assert(not ok and string.find(err, "Unable to cast double to Vector3", 1, true), err)

        -- The outputs read zero until the place turns fluid forces on.
        fluid.Parent, part.Anchored, part.Position = part, false, V(500, 100, 0)
        part.AssemblyLinearVelocity = V(50, 0, 0)
        assert(fluid.Force == Vector3.zero)
        workspace.FluidForces = Enum.FluidForces.Experimental
        near(fluid.Force, V(-7.1785, 0, 0), 0.01)
    "#,
    );
}

#[test]
fn fluid_forces_push_moving_bodies() {
    test(
        r#"
        local V = Vector3.new
        local function part(size, at, density)
            local p = Instance.new("Part")
            p.Size, p.Position = size, at
            p.CustomPhysicalProperties = PhysicalProperties.new(density, 0.3, 0.5)
            p.Parent = workspace
            return p
        end
        workspace.Gravity = 0
        local cube = part(V(4, 4, 4), V(0, 0, 0), 0.7)
        cube.AssemblyLinearVelocity = V(200, 0, 0)
        task.wait(1)
        assert((cube.AssemblyLinearVelocity - V(200, 0, 0)).Magnitude < 1e-3, "drag while FluidForces is off")

        -- Drag of c v^2 leaves v / (1 + c v t), here with 2 * 0.0012 / 2 * 16 studs^2.
        workspace.FluidForces = Enum.FluidForces.Experimental
        local free = part(V(4, 4, 4), V(0, 0, 100), 0.7)
        free.EnableFluidForces = false
        free.AssemblyLinearVelocity = V(200, 0, 0)
        task.wait(1)
        local want = 200 / (1 + 0.0012 * 16 / cube.Mass * 200)
        assert(math.abs(cube.AssemblyLinearVelocity.X - want) < 0.5, cube.AssemblyLinearVelocity)
        assert((free.AssemblyLinearVelocity - V(200, 0, 0)).Magnitude < 1e-3, "EnableFluidForces off")

        -- A spinning part slows, and air below a height of 0 is no denser than at it.
        local top, deep = part(V(1, 8, 8), V(0, 0, 300), 0.01), part(V(1, 8, 8), V(0, -400, 300), 0.01)
        workspace.AirDensity = 0.0024
        top.AssemblyAngularVelocity = V(0, 10, 0)
        deep.AssemblyAngularVelocity = V(0, 10, 0)
        task.wait(1)
        local a, b = top.AssemblyAngularVelocity.Y, deep.AssemblyAngularVelocity.Y
        assert(a > 0 and a < 8 and math.abs(a - b) < 1e-3, `{a} {b}`)
        workspace.AirDensity = 0.0012
        local sensor = Instance.new("AtmosphereSensor")
        sensor.Parent = deep
        assert(math.abs(sensor.AirDensity - 0.0012) < 1e-9, sensor.AirDensity)

        -- Wind carries loose parts toward its speed, three times GlobalWind.
        local leaf = part(V(4, 4, 4), V(0, 0, 500), 0.01)
        workspace.GlobalWind = V(10, 0, 0)
        task.wait(10)
        local v = leaf.AssemblyLinearVelocity
        assert(v.X > 25 and v.X < 30 and math.abs(v.Z) < 0.1, v)
        workspace.GlobalWind = Vector3.zero

        -- A falling plate settles where the air holds its weight.
        workspace.Gravity = 196.2
        local plate = part(V(8, 0.2, 8), V(0, 0, 700), 0.01)
        task.wait(2)
        want = math.sqrt(plate.Mass * 196.2 / (0.0012 * 64))
        assert(math.abs(plate.AssemblyLinearVelocity.Y + want) < 0.02 * want, plate.AssemblyLinearVelocity)
    "#,
    );
}

#[test]
fn fluid_forces_reach_characters_and_let_bodies_rest() {
    test(
        r#"
        local V = Vector3.new
        local function drop(at)
            local m = game:GetService("Players"):CreateHumanoidModelFromDescription(
                Instance.new("HumanoidDescription"), Enum.HumanoidRigType.R15)
            m:PivotTo(CFrame.new(at))
            m.Parent = workspace
            return m
        end
        local faller = drop(V(0, 4000, 0))
        task.wait(3)
        local free = -faller.HumanoidRootPart.AssemblyLinearVelocity.Y
        assert(free > 580, free)
        workspace.FluidForces = Enum.FluidForces.Experimental
        faller:PivotTo(CFrame.new(0, 4000, 0))
        task.wait(3)
        local slowed = -faller.HumanoidRootPart.AssemblyLinearVelocity.Y
        assert(slowed > 300 and slowed < free, slowed)

        local ground = Instance.new("Part")
        ground.Anchored, ground.Size, ground.Position, ground.Parent = true, V(400, 2, 400), V(3000, 0, 0), workspace
        local walker = drop(V(3000, 5, 0))
        local crate = Instance.new("Part")
        crate.Size, crate.Position, crate.Parent = V(4, 4, 4), V(3050, 3, 0), workspace
        task.wait(1)
        workspace.GlobalWind = V(10, 0, 0)
        local at, box = walker.HumanoidRootPart.Position, crate.Position
        task.wait(3)
        assert((walker.HumanoidRootPart.Position - at).Magnitude < 0.5, "wind blew a standing character away")
        assert((crate.Position - box).Magnitude < 0.05, "wind moved a crate friction holds")
        -- A gale wakes the crate and slides it.
        workspace.GlobalWind = V(300, 0, 0)
        task.wait(2)
        assert(crate.Position.X - box.X > 5, crate.Position)
    "#,
    );
}

// Studio's figures, from playtests on 2026-12-22.
#[test]
fn water_lifts_and_slows_loose_parts() {
    test(
        r#"
        local V = Vector3.new
        workspace.Terrain:FillBlock(CFrame.new(0, -128, 0), V(512, 256, 512), Enum.Material.Water)
        local function part(size, density, at, set)
            local p = Instance.new("Part")
            p.Size, p.Position = size, at
            p.CustomPhysicalProperties = PhysicalProperties.new(density, 0.3, 0.5)
            for k, v in set or {} do (p :: any)[k] = v end
            p.Parent = workspace
            return p
        end
        local cube = V(4, 4, 4)
        local rising = {
            { part(cube, 0.5, V(-200, -150, 0)), 34.42 },
            { part(cube, 0.7, V(-180, -150, 0)), 20.65 },
            { part(cube, 0.9, V(-160, -150, 0)), 6.884 },
            { part(V(12, 2, 4), 0.5, V(-140, -150, 0)), 17.21 },
            { part(cube, 0.5, V(-120, -150, 0), { Shape = Enum.PartType.Ball }), 22.95 },
            { part(cube, 0.5, V(-100, -150, 0), { Shape = Enum.PartType.Cylinder }), 27.03 },
            -- Still speeding up toward 137.7.
            { part(cube, 3, V(-80, -2, 0)), -117.1 },
        }
        local still = part(cube, 1, V(-60, -150, 0))
        local ghost = part(cube, 0.5, V(-40, -20, 0), { CanCollide = false })
        local floats = {}
        for i, density in { 0.2, 0.5, 0.7, 0.9 } do
            floats[density] = part(cube, density, V(i * 20, 0, 0), { EnableFluidForces = false })
        end
        local sliding = part(cube, 0.5, V(0, 0, 100))
        sliding.AssemblyLinearVelocity = V(40, 0, 0)
        -- A heavy keel under a light hull, which floats with the hull 6.785 below its middle.
        local keel, hull = part(cube, 2, V(0, -50, -100)), part(V(4, 8, 4), 0.1, V(0, -44, -100))
        local weld = Instance.new("WeldConstraint")
        weld.Part0, weld.Part1, weld.Parent = keel, hull, keel
        task.wait(1)
        assert(math.abs(ghost.Position.Y + 118) < 4, "a part that collides with nothing sinks")
        assert(sliding.AssemblyLinearVelocity.X < 4 and sliding.AssemblyAngularVelocity.Z < -5, "drag rolls a sliding block over")
        task.wait(1)
        for i, r in rising do
            local v = r[1].AssemblyLinearVelocity.Y
            assert(math.abs(v - r[2]) < math.abs(r[2]) * 0.02, `case {i}: {v}`)
        end
        assert(still.AssemblyLinearVelocity.Magnitude < 1e-3 and math.abs(still.Position.Y + 150) < 0.1)
        task.wait(10)
        for density, p in floats do
            local under = 0.5 - p.Position.Y / 4
            assert(math.abs(under - density) < 0.01 and p.AssemblyLinearVelocity.Magnitude < 0.05, `{density}: {under}`)
        end
        assert(math.abs(keel.Position.Y + 6.785) < 0.05, keel.Position.Y)
        -- Draining the water drops what floated on it, asleep or not.
        local crate = floats[0.5]
        workspace.Terrain:Clear()
        task.wait(1)
        assert(crate.Position.Y < -50, "the crate falls once the water is gone")
    "#,
    );
}

// Each number here was measured in a Studio playtest on 2026-12-22.
#[test]
fn characters_move_as_they_do_in_studio() {
    test(
        r#"
 local V=Vector3.new
 local RunService=game:GetService("RunService")
 local floor=Instance.new("Part") floor.Anchored=true floor.Size=V(600,4,600) floor.Position=V(0,-2,0) floor.Parent=workspace
 local function rig(at)
  local m=game.Players:CreateHumanoidModelFromDescriptionAsync(Instance.new("HumanoidDescription"),Enum.HumanoidRigType.R15)
  m:PivotTo(CFrame.new(at)) m.Parent=workspace
  return m, m:FindFirstChildOfClass("Humanoid"), m:FindFirstChild("HumanoidRootPart")
 end
 local function near(got, want, by) assert(math.abs(got-want)<=by, `{got}, not {want}`) end
 -- An NPC no script touches still falls to its feet and rests 3.192 studs up.
 local m,h,root=rig(V(0,8,0))
 local states={} h.StateChanged:Connect(function(_,to) table.insert(states,to.Name) end)
 task.wait(1.5)
 near(root.Position.Y, 3.192, 0.01)
 assert(h:GetState()==Enum.HumanoidStateType.Running and h.FloorMaterial==Enum.Material.Plastic)
 -- It reaches 16 studs a second within three frames, and MoveTo stops a stud away.
 h:Move(V(1,0,0))
 for _=1,4 do RunService.PostSimulation:Wait() end
 near(root.AssemblyLinearVelocity.X, 16, 0.05)
 h:Move(Vector3.zero) task.wait(0.3)
 near(root.AssemblyLinearVelocity.X, 0, 0.01)
 local from=root.Position
 h:MoveTo(from+V(10,0,0))
 assert(h.MoveToFinished:Wait()==true)
 near(root.Position.X-from.X, 9.238, 0.1)
 task.wait(0.5)
 -- JumpPower 50 leaves the ground at 53 and rises 7.26 studs.
 h.UseJumpPower, h.JumpPower=true, 50
 table.clear(states)
 local base, top=root.Position.Y, 0
 h.Jump=true
 for _=1,60 do RunService.PostSimulation:Wait() top=math.max(top, root.Position.Y-base) end
 near(top, 7.26, 0.05)
 assert(table.concat(states," ")=="Jumping Freefall Landed Running", table.concat(states," "))
 -- It turns toward its heading over several frames rather than at once.
 root.CFrame=CFrame.new(root.Position)
 h:Move(V(1,0,0))
 for _=1,3 do RunService.PostSimulation:Wait() end
 local turned=math.abs(root.Orientation.Y)
 assert(turned>5 and turned<60, turned)
 task.wait(1)
 near(math.abs(root.Orientation.Y), 90, 1)
 h:Move(Vector3.zero)
 -- On ice the floor holds a character less, so it speeds up more slowly.
 floor.CustomPhysicalProperties=PhysicalProperties.new(1,0,0,100,1)
 task.wait(1)
 h:Move(V(0,0,1))
 for _=1,4 do RunService.PostSimulation:Wait() end
 assert(root.AssemblyLinearVelocity.Z<8, root.AssemblyLinearVelocity.Z)
 "#,
    );
}

#[test]
fn flat_landings_do_not_spin_and_brute_force_finds_everything() {
    test(
        r#"
 local V=Vector3.new
 local floor=Instance.new("Part") floor.Anchored=true floor.Size=V(100,4,100) floor.Position=V(0,-2,0) floor.Parent=workspace
 local box=Instance.new("Part") box.Size=V(4,4,4) box.Position=V(0,20,0) box.CustomPhysicalProperties=PhysicalProperties.new(1,0.3,0.5) box.Parent=workspace
 local spun, hops, falling=0, 0, true
 for _=1,240 do
  task.wait()
  spun=math.max(spun, box.AssemblyAngularVelocity.Magnitude)
  local v=box.AssemblyLinearVelocity.Y
  if falling and v>1 then hops+=1 end
  falling=v<=0
 end
 assert(hops>=2, hops)
 assert(spun<0.1, spun)
 assert((box.Position-V(0,2,0)).Magnitude<0.05, tostring(box.Position))
 -- Parts that neither collide nor allow queries are found only by brute force.
 local ghost=Instance.new("Part") ghost.Anchored=true ghost.Size=V(4,4,4) ghost.Position=V(50,50,0)
 ghost.CanQuery, ghost.CanCollide=false, false ghost.Parent=workspace
 local params=OverlapParams.new()
 assert(#workspace:GetPartBoundsInBox(ghost.CFrame, ghost.Size, params)==0)
 params.BruteForceAllSlow=true
 assert(workspace:GetPartBoundsInBox(ghost.CFrame, ghost.Size, params)[1]==ghost)
 "#,
    );
}

#[test]
fn constraints_move_bodies_as_studio_recorded() {
    test(
        r#"
        local V=Vector3.new
        local RS=game:GetService("RunService")
        local function part(at,size,anchored)
            local p=Instance.new("Part")
            p.Size=V(1,1,1)*size p.CanCollide=false p.Anchored=anchored p.Position=at p.Parent=workspace
            return p
        end
        local function pair(d)
            local a,b=part(V(0,1000,0),1,true),part(V(d,1000,0),2,false)
            local x,y=Instance.new("Attachment",a),Instance.new("Attachment",b)
            return a,b,x,y
        end
        local function near(got,want,by,what)
            assert(math.abs(got-want)<=by,`{what}: {got}, Studio's {want}`)
        end
        -- The highest points of a swing after its lowest ones, from the start's height.
        local function tops(b,frames)
            local out,last,before={},0,0
            for _=1,frames do
                RS.PostSimulation:Wait()
                local y=b.Position.Y-1000
                if last>before and last>y then table.insert(out,last) end
                last,before=y,last
            end
            return out
        end
        -- A free hinge and a rope lose a little of each swing.
        local a,b,x,y=pair(0)
        y.Position=V(0,0,3) b.Position=V(0,1000,-3)
        local hinge=Instance.new("HingeConstraint")
        hinge.Attachment0,hinge.Attachment1=x,y hinge.Parent=a
        local swing=tops(b,80)
        near(swing[1],-0.213,0.02,"hinge") near(swing[2],-0.397,0.03,"hinge")
        b:Destroy() a:Destroy()
        a,b,x,y=pair(12)
        local rope=Instance.new("RopeConstraint")
        rope.Attachment0,rope.Attachment1,rope.Length=x,y,12 rope.Parent=a
        swing=tops(b,200)
        near(swing[1],-1.723,0.1,"rope") near(swing[2],-2.986,0.15,"rope")
        b:Destroy() a:Destroy()
        -- A hinge stops at its limit and stays there.
        a,b,x,y=pair(0)
        y.Position=V(0,0,3) x.CFrame=CFrame.new() b.Position=V(0,1000,-3)
        hinge=Instance.new("HingeConstraint")
        hinge.Attachment0,hinge.Attachment1=x,y
        hinge.LimitsEnabled=true hinge.UpperAngle=45 hinge.LowerAngle=-45 hinge.Parent=a
        task.wait(0.5)
        near(hinge.CurrentAngle,-45.869,0.05,"hinge limit")
        b:Destroy() a:Destroy()
        -- An AlignPosition pulls as a critically damped spring: the speed at each place.
        -- Studio stepped this body less often than every 240th of a second, which costs it
        -- some of the first speed.
        a,b,x,y=pair(0)
        local align=Instance.new("AlignPosition")
        align.Mode=Enum.PositionAlignmentMode.OneAttachment align.Attachment0=y
        align.Position=V(10,1000,0) align.MaxForce=1e8 align.Responsiveness=20 align.Parent=b
        local want={{0.9541,29.473},{2.7282,36.645},{4.9924,31.326},{7.0604,20.575},{8.9602,7.830}}
        local at,speed,i=0,0,1
        for _=1,60 do
            RS.PostSimulation:Wait()
            local p,v=b.Position.X,b.AssemblyLinearVelocity.X
            while want[i] and p>=want[i][1] do
                near(speed+(v-speed)*(want[i][1]-at)/(p-at),want[i][2],1.1,`align at {want[i][1]}`)
                i+=1
            end
            at,speed=p,v
        end
        assert(i==#want+1)
        "#,
    );
}

// What swings from a joint loses as much height as in Studio, whose steps are a whole frame
// long where a joint holds well, and strays from the joint within each as far.
#[test]
fn swings_lose_height_as_studio_recorded() {
    test(
        r#"
        local V=Vector3.new
        local RS=game:GetService("RunService")
        local function part(at,size,anchored)
            local p=Instance.new("Part")
            p.Size=V(1,1,1)*size p.CanCollide=false p.Anchored=anchored p.Position=at p.Parent=workspace
            return p
        end
        -- Class, length, arm on the body, the first tops of the swing, and the widest gap.
        for _,case in {
            {"RopeConstraint",12,0,{-1.705,-2.986,-3.981},0.122},
            {"RopeConstraint",6,0,{-1.141,-1.921,-2.481},0.120},
            {"RodConstraint",12,0,{-1.693,-2.973,-3.966},0.051},
            {"RodConstraint",6,0,{-1.127,-1.902,-2.462},0.050},
            {"BallSocketConstraint",0,2,{-0.490,-0.786,-0.988},0.042},
            {"BallSocketConstraint",0,5,{-0.983,-1.648,-2.123},0.048},
            {"HingeConstraint",0,3,{-0.213,-0.397,-0.568},0.003},
        } do
            local class,length,arm,want,widest=table.unpack(case)
            local a,b=part(V(0,1000,0),1,true),part(V(length,1000,-arm),2,true)
            local x,y=Instance.new("Attachment",a),Instance.new("Attachment",b)
            y.Position=V(0,0,arm)
            local c=Instance.new(class)
            c.Attachment0,c.Attachment1=x,y
            if length>0 then c.Length=length end
            c.Parent=a
            task.wait(0.3)
            b.Anchored=false
            local tops,last,before,gap={},0,0,0
            for _=1,240 do
                RS.PostSimulation:Wait()
                local h=b.Position.Y-1000
                gap=math.max(gap,(x.WorldPosition-y.WorldPosition).Magnitude-length)
                if last>before and last>h then table.insert(tops,last) end
                last,before=h,last
            end
            for i,top in want do
                assert(tops[i] and math.abs(tops[i]-top)<0.03,`{class} {length} {arm}: {tops[i]}, Studio's {top}`)
            end
            assert(gap<widest+0.005,`{class}: {gap} apart, Studio's {widest}`)
            a:Destroy() b:Destroy()
        end
        "#,
    );
}

#[test]
fn animated_limbs_and_welds_keep_unit_frames() {
    run(
        &["--empty", "--players", "1"],
        r#"
        local floor=Instance.new("Part") floor.Anchored=true floor.Size=Vector3.new(200,1,200) floor.Position=Vector3.new(0,-1,0) floor.Parent=workspace
        local p=game.Players:GetPlayers()[1] p:LoadCharacter() local c=p.Character
        local hat=Instance.new("Part") hat.Massless=true hat.CanCollide=false hat.CFrame=c.Head.CFrame*CFrame.Angles(0.3,0.2,1) hat.Parent=c
        local weld=Instance.new("WeldConstraint") weld.Part0=c.Head weld.Part1=hat weld.Parent=hat
        local shoulder=c.RightUpperArm.RightShoulder
        for i=1,30 do
            c.Humanoid:MoveTo(Vector3.new(i%2*10,0,i%3*7))
            for _=1,60 do shoulder.Transform=CFrame.Angles(0,0,os.clock()%3) task.wait() end
        end
        for _,part in c:GetDescendants() do
            if part:IsA("BasePart") then
                for _,axis in {part.CFrame.XVector,part.CFrame.YVector,part.CFrame.ZVector} do
                    assert(math.abs(axis.Magnitude-1)<2e-5,`{part}: {axis.Magnitude-1}`)
                end
            end
        end
        "#,
        true,
    );
}
// What Studio's playtest server gave on 2026-12-22 for the default R15 and R6 rigs.
const RIGS: &str = r#"
 local V=Vector3.new
 local S=Enum.HumanoidStateType
 local R15,R6=Enum.HumanoidRigType.R15,Enum.HumanoidRigType.R6
 local function part(size,at,class)
  local q=Instance.new(class or "Part") q.Anchored=true q.Size=size q.Position=at q.Parent=workspace
  return q
 end
 local function rig(at,kind,yaw)
  local m=game.Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"),kind or R15)
  m.PrimaryPart=m:FindFirstChild("HumanoidRootPart")
  m:PivotTo(CFrame.new(at)*CFrame.Angles(0,math.rad(yaw or 0),0)) m.Parent=workspace
  return m.Humanoid,m.PrimaryPart
 end
 local function near(got,want,by,what)
  assert(math.abs(got-want)<=by,what..": "..got.." should be "..want)
 end
 part(V(400,1,2000),V(0,-0.5,0))
"#;
#[test]
fn only_a_characters_torso_and_head_collide() {
    test(&format!(
        "{RIGS}{}",
        r#"
 local runs={}
 -- Doorways 2.1 studs wide let it through and 1.5 do not; it fits under 5.6 studs.
 for i,kind in {R15,R6} do
  for j,wide in {1.5,2.1} do
   local z=(i*2+j)*40
   part(V(2,20,10),V(10,10,z-wide/2-5)) part(V(2,20,10),V(10,10,z+wide/2+5))
   local h,root=rig(V(2,3.2,z),kind)
   table.insert(runs,{h,root,function() if j==1 then near(root.Position.X,8.5,0.05,"doorway") else assert(root.Position.X>15,"door "..root.Position.X) end end})
  end
  for j,high in {4.8,5.6} do
   local z=-(i*2+j)*40
   part(V(20,10,20),V(18,high+5,z))
   local h,root=rig(V(2,3.2,z),kind)
   table.insert(runs,{h,root,function() assert((root.Position.X>15)==(j==2),"ceiling "..high.." "..root.Position.X) end})
  end
 end
 -- Its box turns with it: half a stud deep, and a stud to its side.
 part(V(2,20,20),V(4,10,0))
 local side,flank=rig(V(1,3.2,-5)) side.AutoRotate=false
 table.insert(runs,{side,flank,function() near(flank.Position.X,2,0.02,"side") end})
 local front,chest=rig(V(1,3.2,5),R6,-90)
 table.insert(runs,{front,chest,function() near(chest.Position.X,2.5,0.02,"front") end})
 task.wait(0.5)
 for _,r in runs do r[1]:Move(V(1,0,0)) end
 task.wait(1.2)
 for _,r in runs do r[3]() end
 "#
    ));
}
#[test]
fn a_humanoids_legs_hold_it_up_like_a_spring() {
    test(&format!(
        "{RIGS}{}",
        r#"
 local stand=3.192
 -- A stud too low, it rises as Studio's does, frame by frame.
 local h,root=rig(V(0,3.2,0))
 task.wait(0.5)
 near(root.Position.Y,stand,0.002,"stand")
 root.CFrame=CFrame.new(0,stand-1,0) root.AssemblyLinearVelocity=V(0,0,0)
 for i,y in {2.535,2.819,2.986,3.080,3.131,3.159,3.174,3.182} do
  task.wait() near(root.Position.Y,y,0.01,"frame "..i)
 end
 -- It gives under a hard landing, and recovers.
 root.CFrame=CFrame.new(0,stand+60,0) root.AssemblyLinearVelocity=V(0,0,0)
 local low=9
 for i=1,70 do task.wait() low=math.min(low,root.Position.Y) end
 assert(low>2 and low<2.5,"lowest "..low)
 near(root.Position.Y,stand,0.002,"recovered")
 -- It steps onto anything lower than its torso without slowing, and nothing higher.
 local runs={}
 for i,case in {{R15,2.2,true},{R15,2.4,false},{R6,2,true},{R6,2.2,false}} do
  part(V(20,case[2],10),V(18,case[2]/2,i*30))
  local h,root=rig(V(2,3.2,i*30),case[1])
  table.insert(runs,{h,root,case})
 end
 task.wait(0.5)
 for _,r in runs do r[1]:Move(V(1,0,0)) end
 task.wait(1)
 for _,r in runs do
  if r[3][3] then
   assert(r[2].Position.X>17,r[3][2].." "..r[2].Position.X)
   near(r[2].Position.Y,(if r[3][1]==R15 then stand else 3)+r[3][2],0.02,"on the step")
  else
   near(r[2].Position.X,7.5,0.1,"blocked")
  end
 end
 -- Riding a rising floor it lags behind, as its legs give.
 local lift=part(V(12,1,12),V(100,0.5,0))
 local _,rider=rig(V(100,4.2,0))
 task.wait(0.4)
 for i=1,60 do lift.Position+=V(0,10/60,0) lift.AssemblyLinearVelocity=V(0,10,0) task.wait() end
 assert(rider.Position.Y-lift.Position.Y-0.5<3.15 and rider.Position.Y-lift.Position.Y-0.5>2.6,tostring(rider.Position.Y-lift.Position.Y-0.5))
 "#
    ));
}
#[test]
fn a_humanoid_stands_where_its_legs_reach_the_ground() {
    test(&format!(
        "{RIGS}{}",
        r#"
 workspace.Part:Destroy()
 local runs={}
 -- 0.8 studs past an edge at its side, but not a whole one; 0.3 in front, but not 0.55.
 for i,case in {{0.8,0,true},{1,0,false},{0.3,-90,true},{0.55,-90,false}} do
  for j,kind in {R15,R6} do
   local z=(i*2+j)*30
   part(V(20,1,20),V(-10,-0.5,z))
   local h,root=rig(V(case[1],3.2,z),kind,case[2])
   table.insert(runs,{h,root,case,if kind==R15 then 3.192 else 3})
  end
 end
 -- Over two levels it stands on the average of what its legs find front to back.
 part(V(20,1,20),V(-10,-0.5,-60)) part(V(20,1,20),V(10,0.5,-60))
 local _,both=rig(V(-0.3,4,-60),R15,-90)
 -- It crosses a gap of a stud and a half without falling in.
 part(V(20,1,20),V(-10,-0.5,-120)) part(V(20,1,20),V(11.5,-0.5,-120))
 local walker,feet=rig(V(-5.93,3.2,-120))
 task.wait(0.8)
 for _,r in runs do
  if r[3][3] then near(r[2].Position.Y,r[4],0.01,"held "..r[3][1]) assert(r[1]:GetState()==S.Running)
  else assert(r[2].Position.Y<-10 and r[1]:GetState()==S.Freefall,r[3][1].." "..r[2].Position.Y) end
 end
 near(both.Position.Y,3.59,0.01,"two levels")
 walker:Move(V(1,0,0))
 local low=9
 for i=1,50 do task.wait() low=math.min(low,feet.Position.Y) end
 near(low,3.07,0.02,"over the gap")
 "#
    ));
}
#[test]
fn walk_speed_runs_along_slopes() {
    test(&format!(
        "{RIGS}{}",
        r#"
 local runs={}
 for i,case in {{20,2.99},{45,2.74},{60,2.62}} do
  local a=math.rad(case[1])
  local q=part(V(80,1,10),V(0,0,0))
  q.CFrame=CFrame.new(0,60,i*30)*CFrame.Angles(0,0,a)
  local h,root=rig(V(-10,60-10*math.tan(a)+0.5/math.cos(a)+3.2,i*30))
  table.insert(runs,{h,root,a,case[2]})
 end
 local function gap(r) local p=r[2].Position return p.Y-(60+p.X*math.tan(r[3])+0.5/math.cos(r[3])) end
 task.wait(0.6)
 -- It stands as high above the slope under it as over flat ground, and does not slide.
 for _,r in runs do near(gap(r),3.192,0.01,"standing") r[1]:Move(V(1,0,0)) end
 task.wait(0.5)
 for _,r in runs do
  near(r[2].AssemblyLinearVelocity.X,16*math.cos(r[3]),0.05,"across")
  near(gap(r),r[4],0.1,"walking up")
 end
 "#
    ));
}
#[test]
fn walls_turn_a_humanoid_flat_and_rub() {
    test(&format!(
        "{RIGS}{}",
        r#"
 part(V(2,20,200),V(4,10,0))
 local runs={}
 for i,case in {{30,0},{45,0},{80,90}} do
  local h,root=rig(V(1,3.2,i*20),R6,-90+case[1]) h.AutoRotate=false
  table.insert(runs,{h,root,V(1,0,0),case[2]})
 end
 local slider,shoulder=rig(V(1,3.2,-40),R6)
 task.wait(0.5)
 for _,r in runs do r[1]:Move(r[3]) end
 slider:Move(V(1,0,1).Unit)
 task.wait(0.7)
 for _,r in runs do
  local _,yaw=r[2].CFrame:ToOrientation()
  near(math.deg(yaw)+90,r[4],1,"turned")
 end
 -- Walking into the wall at 45 degrees, friction takes 3.4 studs a second.
 near(shoulder.Position.X,2.5,0.02,"beside the wall")
 near(shoulder.AssemblyLinearVelocity.Z,7.9,0.1,"rubbing")
 "#
    ));
}
#[test]
fn heads_bounce_off_low_ceilings_as_in_studio() {
    test(&format!(
        "{RIGS}{}",
        r#"
 -- The kind, the ceiling, its elasticity, and the height and speed at the end of each frame.
 local runs={}
 for i,case in {
  {R6,6,nil,{{2.966,-3.3},{2.877,-6.5},{2.890,2.5},{2.933,2.3}}},
  {R6,7,nil,{{3.873,51.4},{4.695,48.1},{4.864,-24.0},{4.429,-27.3},{3.940,-30.6}}},
  {R6,7,0,{{3.873,51.4},{4.695,48.1},{5.049,-1.0},{4.997,-4.3}}},
  {R6,7,1,{{3.873,51.4},{4.695,48.1},{4.672,-47.0},{3.854,-50.3}}},
  {R6,8,nil,{{3.873,51.4},{4.695,48.1},{5.463,44.8},{5.914,-21.2},{5.527,-24.5}}},
  {R15,6.5,nil,{{3.158,-3.3},{3.070,-6.5},{3.082,2.5},{3.126,2.3}}},
  {R15,7,nil,{{4.055,50.5},{4.864,47.3},{4.394,-26.1},{3.925,-29.4}}},
  {R15,9,nil,{{4.055,50.5},{4.864,47.3},{5.618,44.0},{6.317,40.7},{6.711,-19.2},{6.358,-22.4}}},
 } do
  local roof=part(V(20,1,8),V(0,case[2]+0.5,i*30))
  if case[3] then roof.CustomPhysicalProperties=PhysicalProperties.new(1,0.3,case[3],1,100) end
  local h,root=rig(V(0,3.2,i*30),case[1])
  table.insert(runs,{h,root,case})
 end
 task.wait(1)
 for _,r in runs do r[1].Jump=true end
 for i=1,6 do
  task.wait()
  for n,r in runs do
   local want=r[3][4][i]
   if want then
    near(r[2].Position.Y,want[1],0.01,"height "..n.." at "..i)
    near(r[2].AssemblyLinearVelocity.Y,want[2],0.35,"speed "..n.." at "..i)
   end
  end
 end
 "#
    ));
}
#[test]
fn movement_events_tell_the_speed_at_the_start_of_a_frame() {
    test(&format!(
        "{RIGS}{}",
        r#"
 local function told(kind,at,go)
  local h,root=rig(at,kind,-90)
  task.wait(0.5)
  local list,frame={},0
  for _,name in {"Running","Climbing"} do h[name]:Connect(function(v) table.insert(list,string.format("%s %.2f@%d",name,v,frame)) end) end
  for _,name in {"Jumping","FreeFalling"} do h[name]:Connect(function(v) table.insert(list,name.." "..tostring(v).."@"..frame) end) end
  h.StateChanged:Connect(function(_,s) table.insert(list,">"..s.Name.."@"..frame) end)
  local tick=game:GetService("RunService").Heartbeat:Connect(function() frame+=1 end)
  go(h,root)
  tick:Disconnect()
  return table.concat(list," ")
 end
 local function frames(n) for _=1,n do task.wait() end end
 local function same(got,want) assert(got==want,got.." should be "..want) end
 -- A walk tells its speed as it grows by over a twentieth, and its end.
 local function walk(h) h:Move(V(1,0,0)) frames(30) h:Move(V(0,0,0)) frames(10) end
 local a=told(R6,V(0,3.2,0),walk)
 same(a:gsub("@%d+",""),"Running 12.36 Running 15.93 Running 3.64 Running 0.00")
 local b=told(R15,V(0,3.2,30),walk)
 same(b:gsub("@%d+",""),"Running 13.93 Running 15.96 Running 2.07 Running 0.00")
 -- Below half a stud a second it stands.
 same(told(R6,V(0,3.2,60),function(h) h.WalkSpeed=0.3 walk(h) end),"")
 -- It tells its speed as it leaves Running and as it comes back.
 local c=told(R6,V(0,3.2,90),function(h) h.Jump=true frames(70) end):gsub("@%d+","")
 same(c,"Running 0.00 Jumping true >Jumping Jumping false FreeFalling true >Freefall FreeFalling false FreeFalling true >Landed FreeFalling false Running 0.00 >Running")
 -- Being put into Climbing where it stands tells nothing.
 local d=told(R6,V(0,3.2,120),function(h) h:ChangeState(S.Climbing) frames(5) end)
 assert(not d:find("Climbing %-?%d"),d)
 "#
    ));
}
#[test]
fn what_a_model_holds_collides_as_in_studio() {
    test(&format!(
        "{RIGS}{}",
        r#"
 local function weld(root,size,off,solid)
  local c=Instance.new("Part") c.Size=size c.CanCollide=solid~=false c.CFrame=root.CFrame*CFrame.new(off)
  local w=Instance.new("WeldConstraint") w.Part0=root w.Part1=c w.Parent=c
  c.Parent=root.Parent
  return c
 end
 local function inside(root,size,at) local c=part(size,at) c.Parent=root.Parent return c end
 -- What each case does, and where Studio's character ends after a second and a half.
 local runs={}
 for i,case in {
  {"own wall",R6,5.01,3,function(root,z) inside(root,V(1,10,8),V(6,5,z)) end},
  {"own wall",R15,4.97,3.19,function(root,z) inside(root,V(1,10,8),V(6,5,z)) end},
  {"own floor",R6,nil,10.5,function(root,z) inside(root,V(80,1,8),V(0,7,z)) root.CFrame+=V(0,8,0) end},
  {"own truss",R6,nil,3,function(root,z) local t=part(V(2,20,2),V(6,10,z),"TrussPart") t.Parent=root.Parent end},
  {"welded",R6,5.51,3,function(root,z) weld(root,V(2,2,2),V(0,0,-2)) part(V(1,10,20),V(9,5,z)) end},
  {"welded",R15,5.51,3.19,function(root,z) weld(root,V(2,2,2),V(0,0,-2)) part(V(1,10,20),V(9,5,z)) end},
  {"welded, open",R6,8.01,3,function(root,z) weld(root,V(2,2,2),V(0,0,-2),false) part(V(1,10,20),V(9,5,z)) end},
  {"under its feet",R6,nil,3.49,function(root) weld(root,V(2,1,2),V(0,-3,0)) end},
 } do
  local z=i*40
  local h,root=rig(V(0,3.2,z),case[2],-90)
  case[5](root,z)
  table.insert(runs,{h,root,case})
 end
 task.wait(1)
 for _,r in runs do r[1]:Move(V(1,0,0)) end
 task.wait(1.5)
 for _,r in runs do
  local c=r[3]
  if c[3] then near(r[2].Position.X,c[3],0.03,c[1]) end
  near(r[2].Position.Y,c[4],0.03,c[1].." height")
  assert(r[1]:GetState()==S.Running,c[1].." "..tostring(r[1]:GetState()))
 end
 -- What is fixed stays where it is as its character walks, and what is loose is pushed.
 local h,root=rig(V(0,3.2,-60),R6,-90)
 local post,crate=inside(root,V(1,1,1),V(0,1,-50)),inside(root,V(3,3,3),V(6,1.5,-60))
 crate.Anchored=false
 h:Move(V(1,0,0))
 task.wait(1)
 assert(post.Position==V(0,1,-50),tostring(post.Position))
 assert(crate.Position.X>10 and root.Position.X>8 and crate.Position.X-root.Position.X>1.9,tostring(crate.Position))
 -- A limb that came off does not hold up the body it came from.
 local h,root=rig(V(0,3.2,-120),R6)
 task.wait(0.3)
 h.RequiresNeck=false
 h.Parent.Torso.Neck:Destroy()
 for _=1,40 do task.wait() near(root.Position.Y,3,0.02,"over its head") end
 "#
    ));
}
#[test]
fn jumps_need_headroom_and_keep_their_pace() {
    test(&format!(
        "{RIGS}{}",
        r#"
 local runs={}
 for i,case in {{R15,6.5,3.19},{R15,8.5,6.317},{R6,6.1,3},{R6,8.5,6.342}} do
  part(V(20,10,20),V(0,case[2]+5,i*30))
  local h,root=rig(V(0,3.2,i*30),case[1])
  local r={h,root,case[3],0,{}}
  h.StateChanged:Connect(function(_,s) table.insert(r[5],s.Name) end)
  table.insert(runs,r)
 end
 task.wait(0.5)
 for _,r in runs do table.clear(r[5]) r[1].Jump=true end
 for i=1,40 do task.wait() for _,r in runs do r[4]=math.max(r[4],r[2].Position.Y) end end
 for _,r in runs do
  near(r[4],r[3],0.05,"top")
  assert(r[5][1]=="Jumping" and r[5][2]=="Freefall",table.concat(r[5]," "))
 end
 -- A standing jump gathers speed as in the air from its second frame.
 for i,case in {{R15,47.3,10.46},{R6,48.1,10.48}} do
  local h,root=rig(V(60,3.2,i*30),case[1])
  task.wait(0.5)
  h.Jump=true h:Move(V(1,0,0))
  task.wait() task.wait()
  near(root.AssemblyLinearVelocity.Y,case[2],0.1,"rising")
  near(root.Position.X,60.02,0.01,"first frames")
  local top=0
  for i=3,16 do task.wait() top=math.max(top,root.Position.Y) if i==8 then near(root.Position.X,61.02,0.03,"eighth frame") end end
  near(top,case[3],0.02,"peak")
 end
 "#
    ));
}
#[test]
fn climbers_hang_at_arms_length_and_step_over_the_top() {
    test(&format!(
        "{RIGS}{}",
        r#"
 local runs={}
 for i,case in {{R15,7.7},{R6,8.35}} do
  part(V(2,6,2),V(10,3,i*30),"TrussPart") part(V(10,1,10),V(16,5.5,i*30))
  local h,root=rig(V(6,3.2,i*30),case[1],-90)
  table.insert(runs,{h,root,case[2],if i==1 then 9.192 else 9})
 end
 for i=0,11 do part(V(0.4,0.4,4),V(10,0.8+i*1.5,-60)) end
 local h,hands=rig(V(6,3.2,-60),R15,-90)
 task.wait(0.5)
 for _,r in runs do r[1]:Move(V(1,0,0)) end
 h:Move(V(1,0,0))
 task.wait(0.4)
 for _,r in runs do assert(r[1]:GetState()==S.Climbing) near(r[2].Position.X,r[3],0.4,"truss") end
 assert(h:GetState()==S.Climbing) near(hands.Position.X,9.05,0.25,"ladder")
 task.wait(1)
 for _,r in runs do assert(r[2].Position.X>14 and r[1]:GetState()==S.Running) near(r[2].Position.Y,r[4],0.01,"on top") end
 -- It keeps hold all the way up, and steps off within a stud of the ground.
 assert(h:GetState()==S.Climbing) near(hands.AssemblyLinearVelocity.Y,11.2,0.01,"climbing")
 h:Move(V(-1,0,0))
 repeat task.wait() until h:GetState()~=S.Climbing
 assert(hands.Position.Y>3.7 and hands.Position.Y<4.4,tostring(hands.Position))
 "#
    ));
}
#[test]
fn fallen_bodies_stay_up_and_lying_ones_bounce() {
    test(&format!(
        "{RIGS}{}",
        r#"
 local runs={}
 for i,state in {S.FallingDown,S.Ragdoll} do
  local h,root=rig(V(0,3.2,i*20)) h:SetStateEnabled(S.GettingUp,false)
  table.insert(runs,{h,root,state})
 end
 local lying,back=rig(V(0,3.2,-20))
 task.wait(0.5)
 for _,r in runs do r[1]:ChangeState(r[3]) end
 lying.PlatformStand=true
 local ys={}
 for i=1,60 do task.wait() ys[i]=back.Position.Y end
 for _,r in runs do assert(r[1]:GetState()==r[3]) near(r[2].Position.Y,3.192,0.01,r[3].Name) end
 local again=math.max(ys[11],ys[12],ys[13],ys[14])
 near(again,1.5,0.05,"bounce") near(ys[60],1,0.01,"at rest")
 "#
    ));
}
/// Measured in Studio on 2026-12-22: what counts as something to climb.
#[test]
fn characters_climb_what_their_fan_of_rays_finds() {
    test(&format!(
        "{RIGS}{}",
        r#"
 local runs={}
 local function stand(z,climbs,name,turn)
  local h,root=rig(V(1.1,3.2,z),R15,turn or -90)
  table.insert(runs,{h,root,climbs,name})
 end
 -- Bars 0.05 thick are found only at the heights of the rays, a 21st of the standing
 -- height apart from 0.3 studs over the first step.
 local z=0
 for _,bar in {{0.43,false},{0.46,true},{0.57,false},{0.64,true},{0.7,false},{0.77,true},{0.9,false}} do
  z+=12
  part(V(0.4,0.05,4),V(2.2,bar[1]-0.025,z)) part(V(0.4,6,4),V(2.2,5,z))
  stand(z,bar[2],`bar {bar[1]}`)
 end
 -- A beam in the air is a rung, a wall is not, and nothing behind the back is.
 z+=12 part(V(0.4,1,4),V(2.2,2.5,z)) stand(z,true,"beam")
 z+=12 part(V(0.4,1,4),V(2.2,2.5,z)) stand(z,false,"behind",90)
 z+=12 part(V(0.4,12,4),V(2.2,6,z)) stand(z,false,"wall")
 z+=12 part(V(2,4,2),V(3,3,z),"TrussPart") stand(z,true,"truss")
 z+=12 part(V(0.4,1,4),V(2.2,2.5,z)).CanCollide=false stand(z,false,"not solid")
 task.wait(0.3)
 for _,r in runs do assert((r[1]:GetState()==S.Climbing)==r[3],r[4]) end
 -- A jump from it goes back at 45 degrees.
 local h,root=runs[#runs-1][1],runs[#runs-1][2]
 h.Jump=true
 task.wait(0.05)
 local v=root.AssemblyLinearVelocity
 assert(v.X<-25 and v.Y>20 and v.Y<37,tostring(v))
 -- One that walks into a bar leans back, and so finds a rung a tenth of a stud higher.
 for _,bar in {{2.95,true},{3.05,false}} do
  z+=12 part(V(1,0.6,7),V(3,bar[1]+0.3,z))
  local h=rig(V(1.1,3.1924,z),R15,-90)
  task.wait(0.3)
  assert(h:GetState()~=S.Climbing,`stands at {bar[1]}`)
  h:Move(V(1,0,0))
  local climbed=false
  for _=1,30 do task.wait() climbed=climbed or h:GetState()==S.Climbing end
  assert(climbed==bar[2],`walks into {bar[1]}`)
 end
"#
    ));
}
/// Measured in Studio on 2026-12-22: how far off the ground a character still stands.
#[test]
fn legs_catch_and_hold_the_ground_as_in_studio() {
    test(&format!(
        "{RIGS}{}",
        r#"
 local runs={}
 local function add(name,kind,up,expected,kick)
  local z=#runs*14
  local r={name=name,log={},expected=expected,up=up,kick=kick,stand=if kind==R15 then 3.1924 else 3}
  if not kick then r.block=part(V(8,up,6),V(0,up/2,z)) end
  r.h,r.root=rig(V(0,r.stand+(if kick then 0 else up),z),kind)
  table.insert(runs,r)
 end
 -- The block under it goes. Frames count from the first that falls.
 add("R15 2",R15,2,"R0")
 add("R15 2.5",R15,2.5,"R0 F6 L7 R9")
 add("R15 4",R15,4,"R0 F6 L11 R13")
 add("R6 2.5",R6,2.5,"R0 F6 L8 R10")
 add("R6 8",R6,8,"R0 F6 L16 R18")
 -- Thrown up, it holds on for longer.
 add("R15 up 20",R15,0,"R0",20)
 add("R15 up 30",R15,0,"R0 F13 L16 R18",30)
 add("R6 up 45",R6,0,"R0 F9 L26 R28",45)
 task.wait(0.5)
 for _,r in runs do
  if r.kick then r.root.AssemblyLinearVelocity=V(0,r.kick,0) else r.block:Destroy() end
 end
 for i=0,40 do
  task.wait()
  for _,r in runs do
   local s=r.h:GetState().Name:sub(1,1)
   if s~=r.last then r.last=s table.insert(r.log,s..i) end
   -- FloorMaterial is Air from the first frame without ground.
   if i==0 then assert((r.h.FloorMaterial==Enum.Material.Air)==(r.kick==nil),r.name) end
  end
 end
 for _,r in runs do local log=table.concat(r.log," ") assert(log==r.expected,`{r.name}: {log}`) end
 -- Legs that start inside a block find no floor in it.
 part(V(4,2,1),V(100,3,-0.8))
 local _,inside=rig(V(100,3.2,0),R15)
 -- They reach 0.4 and 0.8 studs ahead and behind, and stand on the mean of what they find.
 local heights={}
 for i,case in {{0.35,0.2},{0.45,0.1},{0.75,0.1},{0.85,0}} do
  part(V(6,0.5,2),V(100,0.25,i*20+case[1]+1))
  local _,root=rig(V(100,3.2,i*20),if i%2==0 then R6 else R15)
  table.insert(heights,{root,(if i%2==0 then 3 else 3.192)+case[2],case[1]})
 end
 task.wait(0.8)
 assert(inside.Position.Y<3.3,"in a block "..inside.Position.Y)
 for _,r in heights do near(r[1].Position.Y,r[2],0.005,"step "..r[3]) end
"#
    ));
}
/// Steady climbs keep Studio's heights and speeds, up to where the torso scrapes, and
/// ground over MaxSlopeAngle is slid down.
#[test]
fn slopes_are_climbed_and_slid_down_as_in_studio() {
    // Recorded in Studio, each on its own slope.
    test(&format!(
        r#"{RIGS}
        local function slope(deg,z)
         local a,L=math.rad(deg),400
         local r=part(V(L,1,8),V(0,0,0))
         r.CFrame=CFrame.new(10+L/2*math.cos(a),L/2*math.sin(a)-0.5*math.cos(a),z)*CFrame.Angles(0,0,a)
         return math.tan(a)
        end
        -- The height over the slope and the velocity of a steady climb.
        local climbs,n={{}},0
        for _,case in {{{{15,16,2.892,15.45}},{{15,40,2.651,38.64}},{{30,16,2.838,13.86}},{{30,40,2.379,34.64}},
         {{45,8,3.141,5.66}},{{45,40,2.225,28.28}},{{60,16,3.175,8}},{{64,16,3.319,7.01}},{{64,40,2.865,7.31}},{{66,40,3.052,5.3}},{{68,40,3.276,3.34}}}} do
         n+=1 local z=n*14-90
         local tan=slope(case[1],z)
         local u=40*math.cos(math.rad(case[1]))
         local h,root=rig(V(10+u,3+u*tan,z),R6,-math.pi/2)
         h.WalkSpeed=case[2] table.insert(climbs,{{h,root,case,tan}})
        end
        -- Too steep: one slides down it, faster and faster, and one cannot walk up it.
        local tan=slope(20,90) local slid,down=rig(V(50,3+40*tan,90),R6,-math.pi/2) slid.MaxSlopeAngle=10
        slope(20,104) local barred,foot=rig(V(6,3,104),R6,-math.pi/2) barred.MaxSlopeAngle=0
        task.wait(0.1) local from,at=down.AssemblyLinearVelocity.X,down.Position.X
        for i=1,24 do task.wait() end
        -- Gravity along the slope, 196.2*sin*cos.
        near(down.AssemblyLinearVelocity.X-from,-24*196.2/60*math.sin(math.rad(20))*math.cos(math.rad(20)),0.3,"slide")
        assert(slid:GetState()==Enum.HumanoidStateType.Running,"sliding is "..slid:GetState().Name)
        for _,c in climbs do c[1]:Move(V(1,0,0)) end barred:Move(V(1,0,0))
        for i=1,45 do task.wait() end
        for _,c in climbs do
         local p,case=c[2].Position,c[3]
         local name=case[1].." at "..case[2]
         near(p.Y-(p.X-10)*c[4],case[3],0.05,name)
         near(c[2].AssemblyLinearVelocity.X,case[4],0.25,name.." velocity")
        end
        assert(foot.Position.X>8.8 and foot.Position.X<9.4,"foot at "..foot.Position.X)
        assert(barred:GetState()==Enum.HumanoidStateType.Running)
        "#
    ));
}
/// Measured in Studio on 2026-12-22 and 2026-12-23: characters stand on, block and climb
/// each other, and slip round the edge of a wall.
#[test]
fn characters_stand_on_and_block_each_other_as_in_studio() {
    test(&format!(
        "{RIGS}{}",
        r#"
 local function add(kind,at,yaw) local h,root=rig(at,kind,yaw or -math.pi/2) return {h=h,root=root} end
 local tops,walls,pushes,edges={},{},{},{}
 for i,kind in {R6,R15} do
  local z,stand=i*30,if kind==R6 then 3 else 3.192
  -- One stands on the head of another.
  local below=add(kind,V(0,stand,z))
  local above=add(kind,V(0,stand+(if kind==R6 then 5.1 else 5.6),z))
  table.insert(tops,{kind,above,below,if kind==R6 then 8 else 8.65})
  -- An anchored one is a wall.
  local held=add(kind,V(60,stand,z)) held.root.Anchored=true
  table.insert(walls,{kind,add(kind,V(55,stand,z)),held})
  -- A free one is pushed along, at less than walking speed.
  table.insert(pushes,{kind,add(kind,V(115,stand,z)),add(kind,V(120,stand,z))})
  -- One that walks at a wall with its middle 0.4 studs past the edge turns and slips round it.
  part(V(1,12,20),V(180.5,6,z-10))
  table.insert(edges,{kind,add(kind,V(177,stand,z+0.4))})
 end
 task.wait(0.3)
 for _,list in {walls,pushes,edges} do for _,c in list do c[2].h:Move(V(1,0,0)) end end
 task.wait(1)
 for _,c in tops do near(c[2].root.Position.Y,c[4],0.03,"on a head") assert(c[2].h.FloorMaterial==Enum.Material.Plastic) end
 for _,c in walls do
  assert(c[2].root.Position.X<c[3].root.Position.X and c[3].root.Position.X==60,"walked through "..tostring(c[2].root.Position))
 end
 for _,c in pushes do
  local moved=c[3].root.Position.X-120
  assert(moved>3 and moved<14,"pushed "..moved)
  assert(c[2].root.Position.X<c[3].root.Position.X)
 end
 for _,c in edges do assert(c[2].root.Position.X>181,"held by the edge "..tostring(c[2].root.Position)) end
"#
    ));
}
/// Measured in Studio on 2026-12-23: a jump shows Jumping for a whole frame, and
/// FloorMaterial lasts while the floor is within the legs' reach.
#[test]
fn jumps_leave_the_floor_frame_by_frame_as_in_studio() {
    test(&format!(
        "{RIGS}{}",
        r#"
 local runs={}
 for _,c in {{R6,50,"J1P F2P F4A L33P R35P"},{R6,20,"J1P F2P L8P R10P"},{R6,80,"J1P F2P F3A L53P R55P"},{R15,20,"J1P F2P L8P R10P"},{R15,5,"J1P F2P L3P R5P"},{R15,80,"J1P F2P F3A L53P R55P"}} do
  local h,root=rig(V(#runs*12,if c[1]==R6 then 3 else 3.192,0),c[1])
  h.UseJumpPower=true h.JumpPower=c[2]
  table.insert(runs,{h=h,root=root,name=c[1].Name.." "..c[2],want=c[3],log={}})
 end
 task.wait(0.4)
 for _,r in runs do r.y=r.root.Position.Y r.h.Jump=true end
 for i=1,58 do
  task.wait()
  for _,r in runs do
   local s,f=r.h:GetState().Name:sub(1,1),r.h.FloorMaterial.Name:sub(1,1)
   if s..f~=r.last then r.last=s..f table.insert(r.log,s..i..f) end
   if i==3 and r.name=="R6 50" then near(r.root.Position.Y-r.y,2.46,0.02,"rise") end
  end
 end
 for _,r in runs do assert(table.concat(r.log," ")==r.want,`{r.name}: {table.concat(r.log," ")}`) end
"#
    ));
}
/// Measured in Studio on 2026-12-22: a loose hat is worn by the first living humanoid
/// without one that touches it.
#[test]
fn humanoids_pick_up_loose_hats_by_touch() {
    test(&format!(
        "{RIGS}{}",
        r#"
 local function hat(at,class)
  local a,h=Instance.new(class or "Accessory"),Instance.new("Part")
  h.Name,h.Size,h.Position,h.Anchored,h.CanCollide="Handle",V(1,1,1),at,true,false
  local t=Instance.new("Attachment") t.Name="HatAttachment" t.Parent=h
  h.Parent=a a.Parent=workspace
  return a
 end
 local h,root=rig(V(0,3.192,0),R15,-math.pi/2)
 local first,second,shut=hat(V(6,3,0)),hat(V(10,3,0),"Hat"),hat(V(3,3,0))
 shut.Handle.CanTouch=false
 task.wait(0.2)
 h:Move(V(1,0,0))
 task.wait(1.2)
 assert(root.Position.X>12,tostring(root.Position))
 assert(first.Parent==h.Parent and second.Parent==workspace and shut.Parent==workspace)
 assert(first.Handle:FindFirstChild("AccessoryRigidConstraint"))
"#
    ));
}
/// Measured in Studio on 2026-12-23: the speeds and spins of blocks and balls right after
/// they hit a floor, in a world without gravity.
#[test]
fn impacts_give_the_speeds_and_spins_that_studio_gives() {
    test(
        r#"
 local V=Vector3.new
 workspace.Gravity=0
 local floor=Instance.new("Part") floor.Size=V(1200,10,1200) floor.Position=V(3000,195,3000) floor.Anchored=true floor.Parent=workspace
 local rng=Random.new(7) local runs={}
 local function add(name,size,cf,v,w,shape)
  local p=Instance.new("Part") p.Size=size if shape then p.Shape=shape end
  local i=#runs
  local turned=if w then CFrame.fromAxisAngle(w.Unit,w.Magnitude/240) else CFrame.identity
  p.CFrame=CFrame.new(v/240)*CFrame.new(2600+(i%10)*60,204,2700+math.floor(i/10)*60)*turned*cf p.Parent=workspace
  p.AssemblyLinearVelocity=v p.AssemblyAngularVelocity=w or Vector3.zero
  table.insert(runs,{name,p,v,w or Vector3.zero})
 end
 local A=CFrame.Angles
 add("flat x",V(2,2,2),A(0,0,0),V(16,-40,0))
 add("flat xz",V(2,2,2),A(0,0,0),V(16,-40,9))
 add("flat slow",V(2,2,2),A(0,0,0),V(3,-40,1))
 add("edge0",V(2,2,2),A(0,0,.3),V(0,-40,0))
 add("edge+",V(2,2,2),A(0,0,.3),V(16,-40,0))
 add("edge-",V(2,2,2),A(0,0,.3),V(-16,-40,0))
 add("edge1",V(2,2,2),A(0,0,.3),V(1,-40,0))
 add("edge z",V(2,2,2),A(0,0,.3),V(0,-40,5))
 add("edge xz",V(2,2,2),A(0,0,.3),V(16,-40,5))
 add("edge -xz",V(2,2,2),A(0,0,.3),V(-6,-40,5))
 add("ball x",V(2,2,2),A(0,0,0),V(16,-40,0),nil,Enum.PartType.Ball)
 add("ball spin",V(2,2,2),A(0,0,0),V(16,-40,0),V(0,0,-40),Enum.PartType.Ball)
 add("ball spin2",V(2,2,2),A(0,0,0),V(4,-40,0),V(10,0,-30),Enum.PartType.Ball)
 add("ball back",V(2,2,2),A(0,0,0),V(4,-40,0),V(0,0,20),Enum.PartType.Ball)
 for i=1,16 do add("corner"..i,V(2,2,2),A(rng:NextNumber(-1,1),rng:NextNumber(-1,1),rng:NextNumber(-1,1)),V(rng:NextNumber(-20,20),-rng:NextNumber(20,50),rng:NextNumber(-20,20)),if i>8 then V(rng:NextNumber(-10,10),rng:NextNumber(-10,10),rng:NextNumber(-10,10)) else nil) end
 -- Its velocity and spin after the blow.
 local want={
  ["flat x"]={0.03,19.95,0,0.01,-0.01,-0.02},
  ["flat xz"]={0.32,19.95,0.18,0.02,0,-0.01},
  ["flat slow"]={0,19.95,0,0.02,0,0},
  ["edge0"]={13.89,6.29,-0.01,0.01,-0.01,-20.64},
  ["edge+"]={16,-3.74,0,0,0,-35.89},
  ["edge-"]={-2.11,6.3,0,0,0,-20.65},
  ["edge1"]={1,-3.74,0,0,0,-35.89},
  ["edge z"]={0,-3.74,1.98,0.01,-2.99,-35.89},
  ["edge xz"]={16,-3.74,5,0,0,-35.89},
  ["edge -xz"]={4.03,3.51,-3.36,0.02,-4.78,-24.89},
  ["ball x"]={9.36,19.94,0,0,0,-12.46},
  ["ball spin"]={21.75,19.94,0,0,0,-29.01},
  ["ball spin2"]={11.63,19.94,3.1,4.14,0,-15.53},
  ["ball back"]={-3.85,19.94,0,0,0,5.17},
  ["corner1"]={-15.69,5.26,-11.97,5.39,0,21.84},
  ["corner2"]={-5.62,-14.95,-1.29,-41.62,9.12,-11.19},
  ["corner3"]={4.17,-7.19,6.91,12.86,11.91,38.6},
  ["corner4"]={-4.86,0.47,3.81,-11.92,1.22,-8.62},
  ["corner5"]={9.58,7.68,-4.27,15.8,0.91,-14.41},
  ["corner6"]={-4.01,-12.93,-8.54,-26.77,0,-5.21},
  ["corner8"]={-0.18,21.71,1.35,1.36,-0.35,-1.61},
  ["corner9"]={-2.85,-8.06,-13.51,10.63,-6.9,18.68},
  ["corner10"]={13.59,-2.33,-12.97,20.76,4.59,-10.06},
  ["corner11"]={2.33,4.5,-10.74,12.58,8.99,29.99},
  ["corner12"]={-4.39,20.9,-10.14,-5.32,-4.83,-13.99},
  ["corner13"]={-14.81,5.48,10.58,22.45,-5.49,15.9},
  ["corner14"]={9.97,3.12,-5.16,12.25,0.1,10.62},
  ["corner15"]={3.43,0.13,-9.62,-11.88,8.71,-40.72},
  ["corner16"]={-0.72,18.39,-0.38,-4.88,-1.88,0.18},
 }
 for _=1,14 do
  task.wait()
  for _,r in runs do
   local v,w,to=r[2].AssemblyLinearVelocity,r[2].AssemblyAngularVelocity,want[r[1]]
   if to and not r[5] and (v-r[3]).Magnitude>0.5 then
    r[5]=true
    -- Those with an edge almost flat on the floor hang on the last digits.
    local by=if r[1]=="corner11" or r[1]=="corner16" then 0.4 else 0.15
    local got=V(to[1],to[2],to[3])-v
    local spun=V(to[4],to[5],to[6])-w
    assert(got.Magnitude<by and spun.Magnitude<by,r[1]..": "..tostring(v).." "..tostring(w))
   end
  end
 end
 for _,r in runs do assert(r[5] or not want[r[1]],r[1].." hit nothing") end
 "#,
    );
}
/// Measured in Studio on 2026-12-23: heights frame by frame.
#[test]
fn small_drops_and_limp_bodies_bounce_as_in_studio() {
    test(&format!(
        "{RIGS}{}",
        r#"
 local bodies={
  R15={3.070,2.927,2.729,2.477,2.171,1.810,1.394,0.924,1.167,1.337,1.453,1.515,1.521,1.474,1.372,1.215,1.004,1.030,1.091,1.098},
  R6={2.877,2.734,2.537,2.285,1.978,1.617,1.202,1.086,1.270,1.399,1.474,1.495,1.461,1.372,1.229,1.031,1.050,1.105,1.105,1.050},
 }
 local drops={
  [0.06]={1.026,0.917,1.004,1.003,0.949,0.977,0.977,0.977,0.977,0.977,0.977,0.977},
  [0.1]={1.066,0.957,1.011,1.011,0.956,0.984,0.984,0.984,0.984,0.984,0.983,0.983},
  [0.2]={1.166,1.057,0.893,1.030,1.057,1.030,0.948,0.991,0.991,0.991,0.991,0.991},
  [0.4]={1.366,1.257,1.093,0.875,1.057,1.111,1.111,1.056,0.947,1.005,1.005,0.950},
 }
 local runs={}
 for kind,ys in bodies do
  local h,root=rig(V(0,3.2,#runs*20+20),Enum.HumanoidRigType[kind])
  table.insert(runs,{kind,root,ys,h})
 end
 task.wait(1)
 for i,r in runs do r[4].PlatformStand=true end
 -- They let go on the frame after.
 task.wait()
 for high,ys in drops do
  local p=part(V(2,2,2),V(0,1+high,-high*100-10)) p.Anchored=false
  table.insert(runs,{high,p,ys})
 end
 for i=1,21 do
  task.wait()
  for _,r in runs do
   local want=r[3][i]
   if want then near(r[2].Position.Y,want,0.02,r[1].." at frame "..i) end
  end
 end
 "#
    ));
}
/// Measured in Studio on 2026-12-23.
#[test]
fn blocks_slide_down_steep_ramps_and_piles_of_them_stand_still() {
    test(&format!(
        "{RIGS}{}",
        r#"
 local function loose(cf,size) local q=part(size or V(2,2,2),V(0,0,0)) q.CFrame=cf q.Anchored=false return q end
 -- Friction holds a block on 12 degrees, and on 25 it gains 29.6 studs a second each second.
 local function ramp(z,angle)
  local r=part(V(60,1,20),V(0,0,0)) r.CFrame=CFrame.new(0,20,z)*CFrame.Angles(0,0,math.rad(angle))
  return r,loose(r.CFrame*CFrame.new(20,1.5,0))
 end
 local _,still=ramp(40,12) local steep,slides=ramp(80,25)
 local from=still.Position
 -- One that falls onto the slope tips over, bounces and stops within a few tenths.
 local short,lands=ramp(120,12) lands.CFrame=CFrame.new(short.CFrame*V(0,1.6,0))
 local pile={} for i=1,4 do pile[i]=loose(CFrame.new(0,i*2-1,-40)) end
 for row=0,5 do for c=0,5-row do table.insert(pile,loose(CFrame.new(20+c*2.1+row*1.05,1+row*2,-40))) end end
 local was={} for i,q in pile do was[i]=q.Position end
 task.wait(0.3)
 local v=slides.AssemblyLinearVelocity.Magnitude task.wait(0.3)
 near(slides.AssemblyLinearVelocity.Magnitude-v,29.57*0.3,0.5,"the steep ramp")
 near((slides.CFrame.UpVector-steep.CFrame.UpVector).Magnitude,0,0.01,"it lies flat")
 near((still.Position-from).Magnitude,0,0.02,"the shallow ramp")
 task.wait(2)
 near((short.CFrame:PointToObjectSpace(lands.Position)-V(0,1.5,0)).Magnitude,0.45,0.35,"it stops")
 assert(lands.AssemblyLinearVelocity.Magnitude==0)
 for i,q in pile do
  assert((q.Position-was[i]).Magnitude<0.1 and q.AssemblyLinearVelocity.Magnitude==0,i..": "..tostring(q.Position))
 end
 -- What they lie on goes, and they wake and fall.
 pile[1]:Destroy() task.wait(0.3)
 assert(pile[4].Position.Y<was[4].Y-1.5,tostring(pile[4].Position))
 "#
    ));
}
/// Measured in Studio on 2026-12-23: a slow loose assembly takes one step of 1/60 second
/// a frame, except in its first frame, for 16 frames after a script moves it, and always
/// when it was part of a character. Those take four of 1/240.
#[test]
fn loose_parts_take_long_steps_and_moved_ones_short_steps() {
    test(&format!(
        "{RIGS}{}",
        r#"
 local g=workspace.Gravity
 local long,short=g/3600,10*g/57600
 local function falls(p,frames)
  local list={}
  for i=1,frames do
   local y,v=p.Position.Y,p.AssemblyLinearVelocity.Y task.wait()
   list[i]=y+v/60-p.Position.Y
  end
  return list
 end
 local p=part(V(2,2,2),V(0,900,0)) p.Anchored=false
 local list=falls(p,4)
 near(list[1],short,1e-3,"its first frame") near(list[2],long,1e-3,"its second") near(list[4],long,1e-3,"its fourth")
 p.CFrame+=V(5,0,0)
 list=falls(p,18)
 for i=1,16 do near(list[i],short,1.5e-3,"frame "..i.." after it was moved") end
 near(list[18],long,1.5e-3,"it steps long again")
 p:ApplyImpulse(V(10,0,0)) near(falls(p,2)[2],long,1.5e-3,"an impulse changes nothing")
 -- A fast one takes two steps, or four, by how far it goes for its size.
 for i,q in {{1,40,1},{1,60,2},{1,130,2},{1,160,4},{2,60,1},{2,90,2},{2,250,4},{4,120,1},{4,150,2},{4,450,4}} do
  local fast=part(V(q[1],q[1],q[1]),V(0,900,i*20)) fast.Anchored=false fast.AssemblyLinearVelocity=V(q[2],0,0)
  near(falls(fast,2)[2],g/7200*(1+1/q[3]),1.5e-3,q[1].." studs at "..q[2])
 end
 -- What moves far enough in a step passes through a floor.
 workspace.Gravity=0
 part(V(20,1,20),V(100,499.5,0)) part(V(20,8,20),V(200,496,0))
 local through={}
 for i=1,2 do
  local q=part(V(2,2,2),V(i*100,500+22.5,0)) q.Anchored=false q.AssemblyLinearVelocity=V(0,-1200,0) through[i]=q
 end
 task.wait(0.2)
 assert(through[1].Position.Y<480 and through[2].Position.Y>500,tostring(through[1].Position).." "..tostring(through[2].Position))
 "#
    ));
}
/// Measured in Studio on 2026-12-23.
#[test]
fn limp_humanoids_keep_their_momentum_and_get_up() {
    test(&format!(
        "{RIGS}{}",
        r#"
 -- How far a walking R6 body got, how high it was and how it leaned.
 local want={[4]={0.95,3.04,7},[8]={1.82,2.95,24},[12]={2.78,2.51,44},[20]={4.39,0.84,83},[30]={4.54,0.62,88},[150]={4.49,0.5,90}}
 local h,root=rig(V(0,3.2,0),R6,-90)
 local lies,back=rig(V(0,3.2,40),R6,-90)
 task.wait(0.5)
 h:Move(V(1,0,0)) lies:Move(V(1,0,0))
 for _=1,20 do task.wait() end
 local x=root.Position.X
 h:ChangeState(S.FallingDown) lies.PlatformStand=true
 local function lean() return math.deg(math.acos(math.clamp(root.CFrame.UpVector.Y,-1,1))) end
 for i=1,150 do
  task.wait()
  local to=want[i]
  if to then
   near(root.Position.X-x,to[1],0.15,"its way at "..i) near(root.Position.Y,to[2],0.06,"its height at "..i) near(lean(),to[3],1.5,"its lean at "..i)
  end
  if i==8 then near(back.Position.X-x,2.13,0.01,"one on a platform") near(back.Position.Y,1.2,0.03,"it drops") end
  if i==30 then near(back.Position.X-x,2.74,0.03,"it stops") near(back.Position.Y,1,0.02,"it lies") near(back.CFrame.UpVector.Y,1,1e-3,"flat") end
 end
 -- It gets up after 180 frames, and runs again a few later.
 assert(h:GetState()==S.FallingDown) h:Move(V(0,0,0))
 for _=1,32 do task.wait() end
 assert(h:GetState()==S.GettingUp,h:GetState().Name)
 for _=1,8 do task.wait() end
 assert(h:GetState()==S.Running,h:GetState().Name)
 task.wait(1)
 near(root.CFrame.UpVector.Y,1,1e-3,"it stands") near(root.Position.Y,3,0.02,"on its legs")
 -- A lean of 45 degrees is one it stands up from, and one of 70 fells it.
 for i,angle in {45,70} do
  local body,torso=rig(V(0,4,-40*i),R6) task.wait(0.5)
  torso.CFrame*=CFrame.Angles(math.rad(angle),0,0) task.wait() task.wait()
  assert(body:GetState()==(if i==1 then S.Running else S.FallingDown),angle.." "..body:GetState().Name)
 end
 -- Its motors still pose a limp body's limbs.
 local arm=lies.Parent.Torso["Right Shoulder"]
 lies.Parent.Animate:Destroy()
 local before=back.AssemblyLinearVelocity
 local rest=back.CFrame:ToObjectSpace(lies.Parent["Right Arm"].CFrame)
 for i=1,20 do arm.Transform=CFrame.Angles(0,0,i/20) task.wait() end
 local posed=back.CFrame:ToObjectSpace(lies.Parent["Right Arm"].CFrame)
 near(rest.YVector:Dot(posed.YVector),math.cos(1),0.02,"its arm")
 "#
    ));
}
/// Measured in Studio on 2026-12-23.
#[test]
fn walks_to_points_end_as_in_studio() {
    test(&format!(
        "{RIGS}{}",
        r#"
 local runs={}
 local frame=0
 local function add(name,fn,want,from,to)
  local h,root=rig(V(0,3.2,#runs*20-100),R6,-90)
  local r={name=name,h=h,root=root,z=#runs*20-100,want=want,from=from,to=to or from,fn=fn}
  h.MoveToFinished:Connect(function(reached) r.at=r.at or frame r.reached=reached end)
  table.insert(runs,r)
 end
 local function goal(r,x) local g=part(V(1,1,1),V(x,0,r.z)) g.CanCollide=false return g end
 add("near",function(r) r.h:MoveTo(V(10,0,r.z)) end,true,34,36)
 add("here",function(r) r.h:MoveTo(V(0.3,0,r.z)) end,true,1,2)
 add("the height does not count",function(r) r.h:MoveTo(V(10,30,r.z)) end,true,34,36)
 -- Writing the property starts a walk too.
 add("WalkToPoint",function(r) r.h.WalkToPoint=V(12,0,r.z) end,true,42,44)
 add("WalkToPart",function(r) r.h.WalkToPoint=V(3,0,0) r.h.WalkToPart=goal(r,15) end,true,60,67)
 add("wall",function(r) part(V(1,10,10),V(6,5,r.z)) r.h:MoveTo(V(20,0,r.z)) end,false,479,481)
 -- A goal that is destroyed ends the walk as if it had been reached.
 add("gone",function(r) local g=goal(r,30) r.h:MoveTo(g.Position,g) task.delay(0.3,g.Destroy,g) end,true,18,21)
 -- One that cannot walk still gives up after eight seconds.
 add("anchored",function(r) r.root.Anchored=true r.h:MoveTo(V(20,0,r.z)) end,false,479,481)
 add("dead",function(r) r.h.BreakJointsOnDeath=false r.h.Health=0 r.h:MoveTo(V(20,0,r.z)) end,false,479,481)
 -- Move ends the walk without a word, unless it gives no direction.
 add("Move",function(r) r.h:MoveTo(V(30,0,r.z)) task.delay(0.3,r.h.Move,r.h,V(0,0,1)) task.delay(0.4,r.h.Move,r.h,V(0,0,0)) end,nil)
 add("no direction",function(r) r.h:MoveTo(V(30,0,r.z)) task.delay(0.3,r.h.Move,r.h,V(0,0,0)) end,true,108,112)
 task.wait(0.5)
 for _,r in runs do r.fn(r) end
 for i=1,500 do frame=i task.wait() end
 for _,r in runs do
  assert(r.reached==r.want,r.name..": "..tostring(r.reached))
  if r.at then assert(r.at>=r.from and r.at<=r.to,r.name.." at "..r.at) end
 end
 near(runs[1].root.Position.X,9.2,0.15,"where it stops")
 "#
    ));
}

// Studio's own positions, 2026-12-23.
#[test]
fn overlapping_parts_part_as_in_studio() {
    test(
        r#"
 local V=Vector3.new
 local function pair(size, off, other, density)
  local at=V(0,500,0)
  local list={}
  for i, by in {V(0,0,0), off} do
   local p=Instance.new("Part") p.Size=if i==2 then other or size else size p.Position=at+by
   if i==2 and density then p.CustomPhysicalProperties=PhysicalProperties.new(density,0.3,0.5) end
   p.Parent=workspace table.insert(list,p)
  end
  task.wait() task.wait()
  local a, b = list[1].Position-at, list[2].Position-at
  for _, p in list do p:Destroy() end
  return a, b
 end
 local function near(got, want, what)
  assert(math.abs(got-want)<0.02, `{what}: {got}, not {want}`)
 end
 local S=V(2,2,1)
 -- They part in the air too, half each, the first of two at one place toward the
 -- positive end of their shallowest axis, or the last of those that tie.
 local a,b=pair(S,V(0,0,0)) near(a.Z,0.475,"one place") near(b.Z,-0.475,"one place")
 a,b=pair(S,V(0,0,0.2)) near(a.Z,-0.375,"apart") near(b.Z,0.575,"apart")
 a,b=pair(V(2,2,2),V(0,0,0)) near(a.Z,0.975,"cube") near(a.X,0,"cube")
 a,b=pair(V(2,1,2),V(0,0,0)) near(a.Y-b.Y,0.95,"flat")
 -- The heavier gives way less: by the 0.3rd power of the masses.
 a,b=pair(S,V(0,0,0.2),nil,2.8) near(a.Z,-0.452,"heavy") near(b.Z,0.498,"heavy")
 a,b=pair(V(4,4,4),V(2.1,0,0),V(1,1,1)) near(a.X,-0.078,"small") near(b.X,2.371,"small")
"#,
    );
}

// Studio's own answers, 2026-12-23.
#[test]
fn the_dead_weigh_and_fall_apart_as_in_studio() {
    test(&format!(
        "{RIGS}{}",
        r#"
 local function weighs(p, want, what)
  assert(math.abs(p.Mass-want)<0.01, `{what}: {p.Mass}, not {want}`)
 end
 local function made(kind, at)
  local m=game.Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"), kind)
  m.PrimaryPart=m.HumanoidRootPart m:PivotTo(CFrame.new(at)) m.Parent=workspace
  task.wait(0.1)
  return m, m.HumanoidRootPart
 end
 -- A massless part weighs nothing unless it is its assembly's root.
 local a, b = part(V(2,2,1),V(100,50,0)), part(V(2,2,1),V(100,50,1))
 a.Anchored=false b.Anchored=false a.Massless=true
 weighs(a,2.8,"alone")
 local w=Instance.new("WeldConstraint") w.Part0=a w.Part1=b w.Parent=a
 weighs(a,0,"massless") weighs(b,2.8,"root")
 -- Death makes the root weigh 10, until its own mass changes.
 local m, root = made(R6, V(0,200,0))
 local torso=m.Torso
 weighs(root,2.8,"alive")
 m.Humanoid.Health=0
 local from=root.Position
 task.wait() task.wait()
 weighs(root,10,"dead") weighs(torso,2.8,"dead torso")
 local apart=torso.Position.Z-root.Position.Z
 assert(math.abs(apart-0.947)<0.02, `parted by {apart}`)
 assert(math.abs(root.Position.Z-from.Z+0.385)<0.02, `the root by {root.Position.Z-from.Z}`)
 assert(math.abs(torso.Position.Y-root.Position.Y)<0.02, "the torso keeps its speed")
 -- What joins its parts later breaks at the next step.
 local late=Instance.new("WeldConstraint") late.Part0=root late.Part1=torso late.Parent=root
 task.wait()
 assert(late.Parent==nil, "the dead stay in pieces")
 root.Size=V(4,4,2) weighs(root,22.4,"resized")
 -- With joints kept nothing changes, and a body with no head or torso stays whole.
 m, root = made(R6, V(20,200,0))
 m.Humanoid.BreakJointsOnDeath=false m.Humanoid.Health=0
 task.wait(0.1)
 weighs(root,2.8,"kept")
 -- A dead R15 body rises as its parts leave each other, and none goes into the floor.
 m, root = made(R15, V(40,3,0))
 m.Humanoid.Health=0
 task.wait(0.1)
 assert(math.abs(root.Position.Y-4.13)<0.06, root.Position.Y)
 assert(m.LeftFoot.Position.Y>0.05, m.LeftFoot.Position.Y)
 -- One that keeps its joints stands on, its root pushed out of the body.
 m, root = made(R15, V(60,3,0))
 m.Humanoid.BreakJointsOnDeath=false m.Humanoid.Health=0
 task.wait(0.1)
 assert(math.abs(root.Position.Y-3.49)<0.06, root.Position.Y)
 assert(math.abs(m.UpperTorso.Position.Y-3.39)<0.06, m.UpperTorso.Position.Y)
 -- A body takes its pose however high up it is.
 m, root = made(R15, V(80,803,0))
 local rise=m.UpperTorso.Position.Y-root.Position.Y
 assert(math.abs(rise-0.25)<0.005, `the torso at {rise}`)
"#
    ));
}

// Studio's own answers, 2026-12-23.
#[test]
fn hard_landings_and_ledges_match_studio() {
    test(&format!(
        "{RIGS}{}",
        r#"
 -- Blocks that hit a thick enough floor bounce as high as Studio's, however fast.
 for i, case in {{0,2.1,0.1},{-240,37.1,0.3},{-480,92.3,0.6},{-960,208.8,1}} do
  local b=part(V(2,2,2),V(-130+i*12,if i==1 then 8 else 20,0))
  b.Anchored=false b.AssemblyLinearVelocity=V(0,case[1],0)
  case.b=b
  task.delay(0.5, function()
   assert(math.abs(b.Position.Y-case[2])<case[3], `{case[1]}: {b.Position.Y}, not {case[2]}`)
   case.ok=true
  end)
  if i==4 then task.wait(0.6) assert(case.ok, "checked") end
 end
 -- A body stands with its root up to 0.8 studs past an edge.
 for k, kind in {R15, R6} do
  local at={}
  for i, past in {0.5, 0.79, 0.82, 1.2} do
   part(V(4,1,4),V(i*12,19.5,k*40))
   local m=game.Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"),kind)
   m.PrimaryPart=m.HumanoidRootPart m:PivotTo(CFrame.new(i*12+2+past,23.05,k*40)) m.Parent=workspace
   at[past]=m.HumanoidRootPart
  end
  task.wait(1)
  for past, root in at do
   assert((root.Position.Y>21)==(past<0.8), `{kind.Name} {past}: {root.Position.Y}`)
  end
 end
"#
    ));
}
#[test]
fn a_jump_is_looked_for_from_one_side_as_in_studio() {
    test(&format!(
        "{TILE}{}",
        r#"
-- Two blocks 3 studs apart, 14 and 11 high, over a floor. The drop first meets the floor
-- between them; the climb does not, but it is only looked for if the low block comes first
-- on the way over the tile, row by row.
local function cross(first,second,shift)
    local parts={block(V(56,1,56),V(0,-.5,0)),block(V(12,first+6,16),V(-6,first/2-3,0)),block(V(12,second+6,16),V(9,second/2-3,shift))}
    local a,b=V(-6,first-2,0),V(9,second-2,shift)
    local there,back=go(a,b,{AgentRadius=1}),go(b,a,{AgentRadius=1})
    for _,p in parts do p:Destroy() end
    assert((there=="")==(back==""),there.." and "..back)
    return there~=""
end
assert(not cross(14,11,0) and not cross(14,11,1),"down over the floor")
assert(cross(14,11,-1) and cross(14,11,-12),"up from the block that begins sooner")
assert(cross(11,14,0) and cross(11,14,12),"up from the first")
assert(not cross(11,14,-1),"up from the second")
"#
    ));
}
#[test]
fn walls_jumped_one_way_are_not_jumped_back_as_in_studio() {
    // A wall 7 high beside a slab: from the slab it is 6, from the floor too high.
    test(&format!(
        "{TILE}{}",
        r#"
block(V(80,1,80),V(0,-.5,0))
for _,b in {{-7,15,21,3,5},{12,-12,19,19,1},{-15,22,11,15,9},{2,-23,3,24,4},{-11,-12,24,5,1},{1,-13,15,2,7}} do
    block(V(b[3],b[5],b[4]),V(b[1]+b[3]/2,b[5]/2,b[2]+b[4]/2))
end
local way=go(V(-4,0,-21),V(22,0,21),{})
assert(way=="-4.00,0.00,-21.00 0.70,0.09,1.75 22.00,0.06,21.00",way)
"#
    ));
}
#[test]
fn ground_of_a_few_studs_is_left_out_as_in_studio() {
    test(&format!(
        "{TILE}{}",
        r#"
block(V(40,1,40),V(0,-.5,0))
local function up(size)
    local wall=block(size,V(size.X/2,size.Y/2,0))
    local way=go(V(-15,0,0),V(.5,4,0),{AgentRadius=1})
    wall:Destroy()
    assert(way~="")
    return way:find("J")~=nil
end
assert(up(V(1,4,8)) and up(V(2,4,4)) and up(V(4,4,2)),"8 square studs")
assert(not up(V(1,4,6)) and not up(V(2,4,2)) and not up(V(3,4,2)),"fewer")
"#
    ));
}
#[test]
fn corners_passed_straight_are_kept_clear_of_as_in_studio() {
    test(&format!(
        "{TILE}{}",
        r#"
block(V(64,1,64),V(0,-.5,0))
local function past(x,z,from)
    local corner=block(V(10,20,10),V(-5*x,10,-5*z))
    local way=go(from,-from,{AgentRadius=1,AgentCanJump=false})
    corner:Destroy()
    return way:split(" ")[2]
end
-- The corner moves along the wall, unless that is over the block's own columns.
local function check(got,want) assert(got==want,got.." not "..want) end
check(past(1,1,V(20,0,-10)),"0.00,0.00,-0.67")
check(past(1,1,V(10,0,-20)),"-0.67,0.00,0.00")
check(past(1,-1,V(-20,0,-10)),"0.00,0.00,0.67")
check(past(1,-1,V(-10,0,-20)),"0.00,0.00,0.00")
check(past(-1,1,V(10,0,20)),"0.67,0.00,0.00")
check(past(-1,1,V(20,0,10)),"0.00,0.00,0.00")
"#
    ));
}
// Doors, areas, links and slopes as Studio had them on 2026-12-23.
const AREAS: &str = r#"
-- Off the borders between the tiles of the mesh.
local V,O=Vector3.new,Vector3.new(32,0,32)
local PS=game:GetService("PathfindingService")
local function block(size,at,material)
 local p=Instance.new("Part") p.Anchored=true p.Size=size p.Position=O+at p.Material=material or Enum.Material.Plastic p.Parent=workspace return p
end
local function zone(size,at,label,pass)
 local p=block(size,at) p.CanCollide=false
 local m=Instance.new("PathfindingModifier") m.Label=label or "" m.PassThrough=pass==true m.Parent=p return p,m
end
local function link(from,to,label)
 local l=Instance.new("PathfindingLink") l.Label=label or ""
 for i,at in {from,to} do local a=Instance.new("Attachment",workspace.Terrain) a.WorldPosition=O+at l["Attachment"..(i-1)]=a end
 l.Parent=workspace return l
end
local function go(from,to,options)
 options=options or {} options.WaypointSpacing=options.WaypointSpacing or 1000
 if options.AgentCanJump==nil then options.AgentCanJump=false end
 local path=PS:CreatePath(options) path:ComputeAsync(O+from,O+to)
 local s={}
 for _,w in path:GetWaypoints() do local at=w.Position-O s[#s+1]=string.format("%.4g,%.4g,%.4g",at.X,at.Y,at.Z)..(if w.Label=="Plastic" then "" else " "..w.Label) end
 return table.concat(s,"; ")
end
local function is(a,b) if a~=b then error(`{a}, not {b}`,2) end end
"#;
#[test]
fn a_pass_through_zone_opens_what_stands_in_it() {
    test(&format!(
        "{AREAS}{}",
        r#"
block(V(40,1,20),V(0,-.5,0))
local wall=block(V(4,8,20),V(0,4,0))
local from,to=V(-15,2,3),V(15,2,3)
is(go(from,to),"")
-- A door that reaches into the floor leaves the floor.
local door=zone(V(8,16,22),V(0,2,0),"Door",true)
is(go(from,to),"-15,0,3; 15,0,3")
is(go(from,V(0.5,2,3)),"-15,0,3; 0.5,0,3 Door")
-- What is higher than the door stays shut, unless the door only reaches down to its foot.
wall.Size=V(4,12,20) wall.Position=O+V(0,6,0)
is(go(from,to),"")
door.Size=V(8,10,22) door.Position=O+V(0,5,0)
is(go(from,to),"-15,0,3; 15,0,3")
-- A floor of 2 studs is opened down to its bottom, too deep to walk through.
wall:Destroy() door.Size=V(8,16,22) door.Position=O+V(0,2,0)
block(V(40,1,20),V(0,-1.5,0))
is(go(from,to),"")
"#
    ));
}
#[test]
fn a_path_goes_by_the_areas_of_the_ground() {
    test(&format!(
        "{AREAS}{}",
        r#"
block(V(80,1,40),V(0,-.5,0))
block(V(10,1,20),V(0,-.5,0),Enum.Material.Grass)
local part,modifier=zone(V(10,6,40),V(20,3,0),"Mud")
local from,to=V(-30,2,0),V(30,2,0)
-- A point on the way tells the ground it is on, a bend what comes next.
is(go(from,to,{WaypointSpacing=30}),"-30,0,0; 0,0,0 Grass; 30,0,0")
is(go(from,V(20,2,0),{}),"-30,0,0; 20,0,0 Mud")
-- Neither cost nor label counts for a modifier on a model.
local model=Instance.new("Model",workspace) part.Parent=model modifier.Parent=model
is(go(from,V(20,2,0),{}),"-30,0,0; 20,0,0")
is(go(from,to,{Costs={Mud=math.huge}}),"-30,0,0; 30,0,0")
modifier.Parent=part
is(go(from,to,{Costs={Mud=math.huge}}),"")
-- It keeps off ground that costs infinitely, also where it should end.
is(go(from,V(20,2,0),{Costs={Mud=math.huge}}),"-30,0,0; 15,0,0")
-- A moved modifier moves its ground.
part.Position=O+V(20,3,30)
is(go(from,to,{Costs={Mud=math.huge}}),"-30,0,0; 30,0,0")
"#
    ));
}
#[test]
fn a_jump_costs_what_the_path_says() {
    test(&format!(
        "{AREAS}{}",
        r#"
-- Two banks with 4 studs between them, joined at one end.
block(V(20,1,60),V(-12,-.5,0)) block(V(20,1,60),V(12,-.5,0)) block(V(4,1,8),V(0,-.5,26))
local function jumps(cost)
 return go(V(-10,2,0),V(10,2,0),{AgentCanJump=true,Costs={Jump=cost}}):find("Jump",1,true)~=nil
end
assert(jumps(nil) and jumps(1) and not jumps(40) and not jumps(math.huge))
"#
    ));
}
#[test]
fn links_join_the_ground_right_under_their_ends() {
    test(&format!(
        "{AREAS}{}",
        r#"
block(V(20,1,20),V(-20,-.5,0)) block(V(20,1,20),V(20,-.5,0))
local from,to=V(-20,3,0),V(20,3,0)
local way="-20,0,0; -12,0,2; 12,0,2 Boat; 20,0,0"
for _,q in {
 -- The first end no more than a stud over or under the ground, the second a little more.
 {V(-12,1,2),V(12,0,2),true},{V(-12,1.1,2),V(12,0,2),false},{V(-12,-.9,2),V(12,0,2),true},
 {V(-12,0,2),V(12,2.9,2),true},{V(-12,0,2),V(12,3.1,2),false},{V(-12,0,2),V(12,-1.9,2),true},{V(-12,0,2),V(12,-2.1,2),false},
 -- And not past the edge.
 {V(-9.9,0,2),V(12,0,2),false},{V(-12,0,2),V(12,0,10.1),false},
} do
 local l=link(q[1],q[2],"Boat")
 is(go(from,to),if q[3] then way else "")
 l:Destroy()
end
local one=link(V(-12,0,2),V(12,0,2),"Boat")
is(go(to,from),"20,0,0; 12,0,2; -12,0,2 Boat; -20,0,0")
one.IsBidirectional=false is(go(to,from),"")
-- Of two that cost the same the last one made is taken.
link(V(-12,0,-2),V(12,0,-2),"Raft")
is(go(from,to),"-20,0,0; -12,0,-2; 12,0,-2 Raft; 20,0,0")
is(go(from,to,{Costs={Raft=2}}),way)
is(go(from,to,{Costs={Raft=math.huge,Boat=math.huge}}),"")
"#
    ));
}
#[test]
fn many_zones_do_not_fill_the_memory() {
    test(&format!(
        "{AREAS}{}",
        r#"
block(V(400,1,400),V(0,-.5,0))
for i=0,399 do zone(V(4,4,4),V(i%20*18-171,2,i//20*18-171),"zone"..i%7) end
local paths={}
for i=1,300 do paths[i]=PS:CreatePath({Costs={zone1=3}}) paths[i]:ComputeAsync(V(-190,2,i-150),V(190,2,150-i)) assert(paths[i].Status==Enum.PathStatus.Success) end
"#
    ));
}
#[test]
fn cars_on_legacy_hinges_drive_from_their_seat() {
    test(
        r#"
local floor=Instance.new("Part") floor.Anchored=true floor.Size=Vector3.new(400,2,400) floor.Position=Vector3.new(0,-1,0) floor.Parent=workspace
local function car(x,class,values)
 local seat=Instance.new("VehicleSeat") seat.Size=Vector3.new(4,1,8) seat.CFrame=CFrame.new(x,1.5,0)
 for k,v in values or {} do seat[k]=v end
 local wheels={}
 for i,w in {{1,3},{-1,3},{1,-3},{-1,-3}} do
  local at=CFrame.new(w[1]*2.6,0,w[2])
  local p=Instance.new("Part") p.Shape=Enum.PartType.Cylinder p.Size=Vector3.new(1,3,3) p.CFrame=seat.CFrame*at p.Parent=workspace wheels[i]=p
  if class=="HingeConstraint" then
   local a,b=Instance.new("Attachment"),Instance.new("Attachment") a.CFrame=at a.Parent=seat b.Parent=p
   local h=Instance.new(class) h.Attachment0,h.Attachment1=a,b h.Parent=seat
  else
   local out=CFrame.fromMatrix(Vector3.zero,-w[1]*Vector3.zAxis,Vector3.yAxis,w[1]*Vector3.xAxis)
   local j=Instance.new(class) j.Part0,j.Part1,j.C0,j.C1=seat,p,at*out,out j.Parent=seat
  end
 end
 seat.Parent=workspace
 return seat,wheels
end
-- Left alone they stand still, and round wheels do not start to roll.
local parked=car(-60,"Rotate")
local plain=car(-40,"HingeConstraint")
local gentle=car(0,"Rotate",{Torque=1,MaxSpeed=12})
local turner=car(40,"Rotate",{Torque=1,TurnSpeed=1})
task.wait(.5)
for _,s in {parked,plain} do assert(math.abs(s.Position.Y-1.5)<.1 and math.abs(s.Position.Z)<.01,tostring(s.Position)) end
assert(gentle.AreHingesDetected==4 and plain.AreHingesDetected==0)
-- Throttle pushes it on to nearly its MaxSpeed, straight ahead.
gentle.ThrottleFloat=1 turner.SteerFloat=1
task.wait(2)
local v=gentle.AssemblyLinearVelocity
assert(math.abs(v.Magnitude-11.5)<.3,tostring(v))
assert(math.abs(gentle.Position.X)<.5 and gentle.Position.Y<1.7,tostring(gentle.Position))
-- Steering alone turns it where it stands.
assert(math.abs(turner.AssemblyAngularVelocity.Y)>.5 and math.abs(turner.Position.X-40)<3 and math.abs(turner.Position.Z)<3,tostring(turner.Position))
-- Without throttle the seat brakes the wheels.
gentle.ThrottleFloat=0
task.wait(1.5)
assert(gentle.AssemblyLinearVelocity.Magnitude<1,tostring(gentle.AssemblyLinearVelocity))
assert(math.abs(parked.Position.Z)<.01 and math.abs(plain.Position.Z)<.01)
"#,
    );
}
// Studio's own answers, 2026-12-25.
#[test]
fn falling_blocks_rest_on_each_other_and_on_huge_floors() {
    test(
        r#"
local V=Vector3.new
local function part(size,at,anchored)
 local p=Instance.new("Part") p.Anchored=anchored==true p.Size=size p.Position=at p.Parent=workspace return p
end
part(V(2048,4,2048),V(0,-2,0),true)
-- Blocks 0.3 studs apart fall onto each other. None goes into the floor or past another.
local stacks={}
for k,n in {3,6} do
 local s={} for i=1,n do s[i]=part(V(2,2,2),V(k*30,2.3*i-.9,0)) end
 table.insert(stacks,s)
end
-- Small parts land all over the floor.
local small={}
for i=1,16 do small[i]=part(V(1,1,1),V(i*55-470,6,(i%4)*220-330)) end
task.wait(2)
for _,s in stacks do
 for i,p in s do
  local want=2*i-1-.05*i
  assert(math.abs(p.Position.Y-want)<.12+.02*i,`block {i} of {#s}: {p.Position.Y}`)
  assert(p.AssemblyLinearVelocity.Magnitude<.2,`block {i} of {#s} moves`)
 end
end
for i,p in small do assert(math.abs(p.Position.Y-.5)<.06,`part {i}: {p.Position}`) end
"#,
    );
}
// Studio's own answers, 2026-12-25.
#[test]
fn characters_get_through_openings_of_their_own_width() {
    test(&format!(
        "{RIGS}{}",
        r#"
 local runs={}
 for i,kind in {R15,R6} do
  for j,c in {{2,0,true},{2,0.1,true},{2.05,0.4,true},{2.05,-0.7,true},{2.3,-0.7,true},{1.9,0,false}} do
   local z=(i*6+j)*30-300
   part(V(4,10,10),V(2,5,z-c[1]/2-5)) part(V(4,10,10),V(2,5,z+c[1]/2+5))
   local h,root=rig(V(-5,3.2,z+c[2]),kind)
   table.insert(runs,{h,root,c,kind.Name})
  end
 end
 task.wait(0.5)
 for _,r in runs do r[1]:Move(V(1,0,0)) end
 task.wait(1.5)
 for _,r in runs do
  assert((r[2].Position.X>5)==r[3][3],`{r[4]} at {r[3][1]} wide, {r[3][2]} aside: {r[2].Position.X}`)
 end
"#
    ));
}
// Studio's own answers, 2026-12-25.
#[test]
fn blocks_slide_down_ramps_far_from_the_origin() {
    test(
        r#"
local V=Vector3.new
local function run(a,steps,x,y)
 local o=V(-420,500,-400)
 local top=CFrame.new(o+V(10,0,0))*CFrame.Angles(0,0,math.rad(a))
 local r=Instance.new("Part") r.Anchored=true r.Size=V(24,1,12) r.CFrame=top*CFrame.new(12,-.5,0) r.Parent=workspace
 local p=Instance.new("Part") p.Size=V(4,2,4) p.CFrame=top*CFrame.new(14,1,0) p.Parent=workspace
 local low=math.huge
 for i=1,steps do
  game:GetService("RunService").Heartbeat:Wait()
  -- Its height over the ramp: it neither lifts off nor sinks in.
  local up=top:PointToObjectSpace(p.Position).Y
  assert(math.abs(up-1)<.02,`{a} degrees, frame {i}: {up}`)
 end
 r:Destroy() p:Destroy()
end
run(15,40) run(25,38) run(30,26) run(35,19) run(40,15)
"#,
    );
}
// Studio's own answers, 2026-12-25.
#[test]
fn walks_end_farther_from_the_goal_in_the_air() {
    test(&format!(
        "{RIGS}{}",
        r#"
 local runs={}
 -- The walk's speed, how far the goal is, whether it jumps, and how near Studio's walk ended.
 for i,c in {{16,0,false,.9},{40,0,false,2.38},{16,4,true,.89},{16,7,true,1.49},{16,9,true,2.43},{16,10,true,2.9},{32,8,true,2.42},{32,10,true,3.75}} do
  local h,root=rig(V(-20,3.2,i*14-60),R15) h.WalkSpeed=c[1]
  local goal=c[2]*c[1]/16
  local r={c=c,root=root,h=h,goal=goal} runs[i]=r
  h.MoveToFinished:Connect(function(k) r.near=r.near or goal-root.Position.X end)
 end
 task.wait(0.5)
 for _,r in runs do r.h:MoveTo(V(r.goal,0,r.root.Position.Z)) end
 for _=1,200 do
  for _,r in runs do if r.c[3] and not r.jumped and r.root.Position.X>=-1 then r.jumped=true r.h.Jump=true end end
  game:GetService("RunService").Heartbeat:Wait()
 end
 -- They may be a frame's walk apart.
 for _,r in runs do near(r.near,r.c[4],r.c[1]/60+.02,`{r.c[1]} studs a second to {r.c[2]}`) end
 -- Falling at 98 studs a second it is there from 6 studs away, and at 160 from 10.
 for i,c in {{6,.5,true},{10,.5,false},{10,.82,true}} do
  local h,root=rig(V(-20,150,i*14-60),R15)
  task.wait(c[2])
  local done h.MoveToFinished:Once(function(k) done=k end)
  h:MoveTo(V(c[1]-20,0,root.Position.Z)) task.wait() task.wait()
  assert((done==true)==c[3],`{c[1]} studs away after {c[2]} s: {root.AssemblyLinearVelocity.Y}`)
 end
"#
    ));
}
