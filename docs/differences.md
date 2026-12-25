# What still differs from Roblox Studio

rbx-headless is a new engine that answers as Studio does; it is not a copy of Roblox's program. This page lists what is known to come out differently, so you can tell which results to check in Studio. Each recorded case that differs is in [`tests/studio/differs.txt`](../tests/studio/differs.txt) with its reason; the test suite compares all others with Studio's answers on every run.

## Rely on it

Game logic: scripts and their order, modules, events and remotes, replication between server and clients, attributes, tags, DataStores, tweens, tools, seats, prompts, click detectors, humanoid states and health, spawning, keyboard, mouse, touch and gamepad input, and which button a click reaches.

## Check these in Studio

| What | How far off |
| --- | --- |
| Long physics: towers, piles, ragdolls, vehicles over rough ground | Falling, sliding, single joints and short pushes agree closely. Where many contacts decide, bodies come to rest elsewhere, as they do between two runs of a busy place in Studio. |
| Paths over rough ground | Waypoints agree in about 94 of 100 made-up layouts of crates, rooms, stairs and houses. On slopes, terrain and hills more paths take other corners. |
| NPCs that chase | One that plans its path anew several times a second is mostly 1 to 6 studs from Studio's at the same moment, and now and then goes another way round. |
| Crowds | Characters turn each other and slip past as in Studio, usually to within half a stud. Which of two that meet head on gives way can differ. |
| Fast projectiles | `Touched` can fire another number of times when something fast goes through a thin wall or pushes what it hits. |
| Loose things on conveyors, platforms and turntables | They ride along, but end up to a few studs elsewhere. |
| Interfaces with many nested layouts and automatic sizes | Common ones agree to the pixel. A few percent of random, deeply nested ones differ, mostly by a line of text. |
| How a place looks | Pictures are close, not equal: materials and terrain without Roblox's cloud textures, glass, small shadows, environment reflections, CharacterMeshes and videos. Judge art in Studio. |
| How a place sounds | What plays, when and how loud is modelled. Pitch shifting, reverb tails and volumetric sources are approximate. |
| Performance | Frame rate, memory and network use are Studio's and the device's alone. The simulator's own speed says nothing about them. |

| Skateboards | They drive and turn. Free fall, the shaking of light boards and slopes of 60 degrees are simpler. |
| Legacy chat | Speakers, channels, filters and commands work. The modules inside ChatMain cannot be required, tabs are simpler and there are no bubbles. |
| Rare script cases | Here a string that is not UTF-8 cannot be the value of a property, and a connection's `Connected` can be written. Studio inlines one function more, so an error level can name another line. |

## Needs Roblox's servers

These answer from what a test sets up, and say so when nothing was set up: purchases and products, badges, groups, friends, teleports between places, avatars and their items, uploaded meshes, images, sounds and animations (unless the project has the files), text filtering, AI and generation services.

Policies answer as for an unrestricted adult until a test sets `headless.policies`; those defaults are chosen, not measured. What follows a completed purchase is not measured either. Teleports act as on a live server, where Studio refuses them.

## On purpose

- `JobId` is `headless-<seed>`, and runs with the same seed are equal. Studio's frames vary in length; here they are even.
- Features that Roblox has not switched on refuse with Studio's message.
- The default player scripts are written anew: their methods and answers are Roblox's, their private fields are not.
- Studio adds a Freecam to the PlayerGui of people who may edit the place. It is not here.
