--[[
	BaseZombieService

	Spawns zombies and runs their behaviour/state machine.

	States:
	  Chasing       -> LOS-aware pursuit of the closest valid target (player char or ally),
	                   damage on contact.
	  WalkingToDome -> walk to a standing point just outside the dome surface.
	  AttackingDome -> stand at the dome and damage it on an interval.

	Decision rule (re-evaluated every "think"):
	  We always target the CLOSEST valid candidate by PATH LENGTH (not raw magnitude),
	  because zombies must route around the collidable dome. "Closest" is computed with an
	  LOS fast-path: if line of sight is clear, straight distance == path length and we skip
	  ComputeAsync entirely; only LOS-blocked candidates pay for a real path compute.

	  - bestDist < domeDist            -> Chasing
	  - else, arrived at dome point    -> AttackingDome
	  - else                           -> WalkingToDome
	  - while AttackingDome, only peel off to Chasing if a valid target's path length < ATTACK_THRESHOLD

	This single rule subsumes every exit condition you listed: "someone closer", "target died",
	"target entered dome", "target too far" all fall out of re-picking the closest valid target
	(dead / in-dome candidates are filtered out) and comparing it to the dome each cycle.

	Movement/spawn/despawn/loop plumbing lives in PathfindingAgent (shared with WaiterService);
	everything below is zombie-specific decision logic layered on top of it.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

--//Packages
local PathfindingAgent = require(script.Parent.Parent.PathfindingAgent)

--//Configs
local CoinsConfig = require(ReplicatedStorage.Shared.Configs.Coins.CoinsConfig)
local ZombiesConfig = require(ReplicatedStorage.Shared.Configs.Zombies.ZombiesConfig)

--//Assets
local BaseZombie = ReplicatedStorage.Shared.Assets.NPCs.Zombie

-- Cross-service refs, set in BaseZombieService.Start; declared here (not down by
-- AddZombie) so early-defined functions like setMode can also see them.
local CoinsService = nil
local AnimationService = nil
local MatchStatsService = nil
local DomeService = nil

------------------------------------------------------------------------
-- CONFIG
------------------------------------------------------------------------

-- Cadences
local THINK_INTERVAL_MIN = 0.40 -- target selection / path-length / state decision (randomized -> staggers the horde)
local THINK_INTERVAL_MAX = 0.65
local LOCOMOTION_STEP    = 0.10 -- LOS steer / repath-staleness check / damage

-- Movement
local REPATH_DISTANCE = 6 -- only recompute a path once the target has drifted this far (studs)

-- Combat (placeholders - tune freely)
local ATTACK_RANGE        = 4   -- chase: deal damage when within this of the target
local ATTACK_INTERVAL     = 1.0 -- seconds between hits
local ATTACK_DAMAGE       = 10

-- Dome
local ZOMBIE_DOME_OFFSET       = 1  -- stand this far outside the dome surface
local ZOMBIE_ATTACK_THRESHOLD  = 25 -- AttackingDome -> Chasing when a target's path length < this
local STOP_CHASE_DISTANCE      = 40  -- if a target is this far away, stop chasing
local ARRIVE_EPSILON           = 2 -- treated as "arrived at dome point"

-- Logging
local DEBUG         = false  -- master switch: state transitions, target switches, attacks, spawn/death
local DEBUG_VERBOSE = false -- per-tick chatter: LOS-steer vs pathfind, repaths, rate-limit errors

------------------------------------------------------------------------
-- LOGGING
------------------------------------------------------------------------

local nextZombieId = 0

local function log(state, msg: string)
	if DEBUG then
		print(("[%s] %s"):format(state.tag, msg))
	end
end

local function logVerbose(state, msg: string)
	if DEBUG and DEBUG_VERBOSE then
		print(("[%s] %s"):format(state.tag, msg))
	end
end

-- Change state.mode, logging the transition only when it actually changes.
-- Also explicitly stops/resumes the base movement/combat animation on entering
-- or leaving AttackingDome (Chasing <-> WalkingToDome keeps ZombieWalk running
-- uninterrupted since both are "moving" states). Animations are mutually
-- exclusive here, not priority-blended — confirmed by observation that
-- ZombieWalk kept playing right through ZombieAttack instead of yielding to it.
local function setMode(state, newMode: string, reason: string?)
	if state.mode ~= newMode then
		log(state, ("STATE: %s -> %s%s"):format(
			tostring(state.mode), newMode, reason and (" (" .. reason .. ")") or ""))

		local wasAttackingDome = state.mode == "AttackingDome"
		state.mode = newMode

		if AnimationService then
			if newMode == "AttackingDome" and not wasAttackingDome then
				AnimationService.Stop(state.model, "ZombieWalk")
				AnimationService.Resume(state.model, "ZombieIdle")
			elseif newMode ~= "AttackingDome" and wasAttackingDome then
				AnimationService.Stop(state.model, "ZombieIdle")
				AnimationService.Resume(state.model, "ZombieWalk")
			end
		end
	end
end

-- Change state.target, logging when it switches to a different character.
local function setTarget(state, targetRoot: BasePart, dist: number)
	if state.target ~= targetRoot then
		local name = (targetRoot.Parent and targetRoot.Parent.Name) or "?"
		log(state, ("TARGET: %s (path len %.1f)"):format(name, dist))
		state.target = targetRoot
	end
end

------------------------------------------------------------------------
-- HELPERS
------------------------------------------------------------------------

local function getDome(): BasePart?
	return workspace:FindFirstChild("DomeShield") :: BasePart?
end

-- NOTE: your snippet used DomeShield.Size.X as the radius. For a Ball part Size.X is the
-- DIAMETER, so the true radius is Size.X/2. If your dome is sized so Size.X already equals
-- the radius, change this to `return dome.Size.X`.
local function getDomeRadius(dome: BasePart): number
	return dome.Size.X / 2
end

local function getRoot(model: Instance?): BasePart?
	if not model or not model:IsA("Model") then
		return nil
	end
	return model.PrimaryPart or model:FindFirstChild("HumanoidRootPart") :: BasePart?
end

-- Build raycast params that exclude every character (zombies, players, allies) so that
-- only the dome + static world can break line of sight. Without this, a dense horde would
-- block its own LOS and everyone would needlessly pathfind.
local function buildLosParams(zombieModel: Model): RaycastParams
	return PathfindingAgent.BuildLosParams(zombieModel, PathfindingAgent.BuildDefaultExcludeList())
end

-- Sum of the computed path's waypoint segments. Returns nil if no path.
local function getPathLength(path: Path, fromPos: Vector3, toPos: Vector3): number?
	local ok = pcall(function()
		path:ComputeAsync(fromPos, toPos)
	end)
	if not ok or path.Status ~= Enum.PathStatus.Success then
		return nil
	end
	local waypoints = path:GetWaypoints()
	if #waypoints < 2 then
		return (toPos - fromPos).Magnitude
	end
	local total = 0
	local prev = waypoints[1].Position
	for i = 2, #waypoints do
		total += (waypoints[i].Position - prev).Magnitude
		prev = waypoints[i].Position
	end
	return total
end

-- Path-aware distance with LOS fast-path.
--   LOS clear  -> straight distance (== path length, no ComputeAsync)
--   LOS blocked-> real path length (gated by the compute budget; falls back to straight
--                 distance for this cycle if no token is available - it's a lower bound and
--                 self-corrects next cycle)
local function pathAwareDistance(state, fromPos: Vector3, targetPos: Vector3, losParams: RaycastParams): number
	if PathfindingAgent.HasLineOfSight(state.root.CFrame, targetPos, losParams,state.model:GetExtentsSize()) then
		return (targetPos - fromPos).Magnitude
	end
	if not PathfindingAgent.TakeComputeToken() then
		return (targetPos - fromPos).Magnitude
	end
	return getPathLength(state.measurePath, fromPos, targetPos) or math.huge
end

-- Valid targets: alive players + allies, excluding anyone inside the dome (safe zone).
-- Returns a list of root BaseParts (derive humanoid via root.Parent when needed).
local function getCandidates(domeCenter: Vector3, domeRadius: number): { BasePart }
	local list: { BasePart } = {}

	local function consider(model: Instance?)
		if not model or not model:IsA("Model") then
			return
		end
		local humanoid = model:FindFirstChildOfClass("Humanoid")
		local root = getRoot(model)
		if not (humanoid and root) or humanoid.Health <= 0 then
			return
		end
		-- exclude anyone inside the dome
		if (root.Position - domeCenter).Magnitude <= domeRadius then
			return
		end
		table.insert(list, root)
	end

	for _, plr in Players:GetPlayers() do
		consider(plr.Character)
	end

	local spawns = workspace:FindFirstChild("Spawns")
	local allies = spawns and spawns:FindFirstChild("Allies")
	if allies then
		for _, ally in allies:GetChildren() do
			consider(ally)
		end
	end

	return list
end

------------------------------------------------------------------------
-- THINK: pick target + decide state
------------------------------------------------------------------------

local function think(state)
	local root = state.root
	if not root or not root.Parent then
		return
	end
	local pos = root.Position

	local dome = getDome()
	if not dome then
		return
	end
	local domeCenter = dome.Position
	local domeRadius = getDomeRadius(dome)

	-- Dome approach point (your formula, centralized). distToCenter - radius - offset lands the
	-- zombie ZOMBIE_DOME_OFFSET studs outside the surface, along the line to the dome center.
	local toDome = domeCenter - pos
	local distToCenter = toDome.Magnitude
	local domeApproachDist = distToCenter - domeRadius - ZOMBIE_DOME_OFFSET

	local domeDist = math.max(domeApproachDist, 0)

	-- Closest valid candidate by path length (LOS-aware).
	local losParams = buildLosParams(state.model)
	state._losParams = losParams -- reused by locomote between thinks

	local candidates = getCandidates(domeCenter, domeRadius)
	local bestTarget: BasePart? = nil
	local bestDist = math.huge
	for _, targetRoot in candidates do
		local d = pathAwareDistance(state, pos, targetRoot.Position, losParams)
		if d < bestDist then
			bestDist = d
			bestTarget = targetRoot
		end
	end

	-- State decision
	if state.mode == "AttackingDome" then
		-- Only peel off the dome if something valid is genuinely close (path length).
		if bestTarget and bestDist < ZOMBIE_ATTACK_THRESHOLD then
			setMode(state, "Chasing", ("target within attack threshold: %.1f < %d"):format(bestDist, ZOMBIE_ATTACK_THRESHOLD))
			setTarget(state, bestTarget, bestDist)
		end
	else
		if bestTarget and bestDist < domeDist then
			setMode(state, "Chasing", ("target closer than dome: %.1f < %.1f"):format(bestDist, domeDist))
			setTarget(state, bestTarget, bestDist)
		else
			local domeTargetCFrame = DomeService.GetFreeCFrameAroundDome(state.model)
			if not domeTargetCFrame then
				log(state, "THINK: no free dome point, will keep wandering")
				return
			end
			local distanceToTarget = (domeTargetCFrame.Position - root.Position).Magnitude
			state.domeTargetPosition = domeTargetCFrame.Position

			if distanceToTarget <= ARRIVE_EPSILON then
				setMode(state, "AttackingDome", "arrived at dome point")
			elseif not bestTarget or (bestTarget and bestDist > STOP_CHASE_DISTANCE) then
				setMode(state, "WalkingToDome", bestTarget and ("dome closer than targets: %.1f <= %.1f"):format(domeDist, bestDist) or "no valid targets")
			end
			
		
		end
	end

	logVerbose(state, ("THINK mode=%s candidates=%d bestDist=%.1f domeDist=%.1f"):format(
		state.mode, #candidates, bestDist, domeDist))
end

------------------------------------------------------------------------
-- LOCOMOTE: move / steer / attack (runs more often than think)
------------------------------------------------------------------------

local function locomote(state)
	local root = state.root
	if not root or not root.Parent then
		return
	end
	local humanoid = state.humanoid
	if not humanoid or humanoid.Health <= 0 then
		return
	end
	local now = os.clock()

	if state.mode == "Chasing" then
		local target = state.target
		if not (target and target.Parent) then
			return -- target gone; next think re-picks
		end
		PathfindingAgent.MoveToward(state, target.Position, { repathDistance = REPATH_DISTANCE })

		-- damage on contact
		if (target.Position - root.Position).Magnitude <= ATTACK_RANGE then
			if now - (state.lastAttack or 0) >= ATTACK_INTERVAL then
				state.lastAttack = now
				local targetHumanoid = target.Parent:FindFirstChildOfClass("Humanoid")
				if targetHumanoid and targetHumanoid.Health > 0 then
					targetHumanoid:TakeDamage(ATTACK_DAMAGE)
					log(state, ("ATTACK: hit %s for %d (hp now %.0f)"):format(
						target.Parent.Name, ATTACK_DAMAGE, targetHumanoid.Health))
				end
			end
		end

	elseif state.mode == "WalkingToDome" then
		local domeTargetCFrame = DomeService.GetFreeCFrameAroundDome(state.model)
		if not domeTargetCFrame then
			log(state, "THINK: no free dome point, will keep wandering")
			return
		end
		state.domeTargetPosition = domeTargetCFrame.Position
		PathfindingAgent.MoveToward(state, state.domeTargetPosition, { repathDistance = REPATH_DISTANCE })

	elseif state.mode == "AttackingDome" then
		local domeCenter = getDome().Position
		local lookTarget = Vector3.new(domeCenter.X, root.Position.Y, domeCenter.Z)
		state.model:PivotTo(CFrame.new(root.Position, lookTarget))
		PathfindingAgent.StopPath(state)
		if now - (state.lastDomeAttack or 0) >= ZombiesConfig.DOME_ATTACK_INTERVAL then
			state.lastDomeAttack = now
			log(state, "ATTACK: damaging dome")
			if AnimationService then
				AnimationService.Stop(state.model, "ZombieIdle")
				AnimationService.Play(state.model, "ZombieAttack", false, Enum.AnimationPriority.Action)

				-- Not a blocking task.wait: locomote runs on this zombie's shared cadence,
				-- so blocking it would stall its other logic for the wait duration.
				task.delay(ZombiesConfig.ATTACK_ANIMATION_DURATION, function()
					if not state._alive then
						return
					end
					-- Re-check mode fresh (may have changed mid-attack, e.g. a target
					-- wandered into range during the swing) rather than assuming it's
					-- still AttackingDome.
					if state.mode == "AttackingDome" then
						AnimationService.Resume(state.model, "ZombieIdle")
					else
						AnimationService.Resume(state.model, "ZombieWalk")
					end
				end)
			end
			if DomeService then
				DomeService.TakeDamage(ZombiesConfig.DOME_ATTACK_DAMAGE)
			end
		end
	end
end

------------------------------------------------------------------------
-- SERVICE
------------------------------------------------------------------------

local BaseZombieService = {}
BaseZombieService._zombies = {} -- [Model] = state

function BaseZombieService.AddZombie(spawnCFrame: CFrame?): Model
	nextZombieId += 1
	local id = nextZombieId

	local zombiesFolder = workspace.Spawns:FindFirstChild("Zombies")
	if not zombiesFolder then
		zombiesFolder = Instance.new("Folder")
		zombiesFolder.Name = "Zombies"
		zombiesFolder.Parent = workspace.Spawns
	end

	local state = PathfindingAgent.SpawnNPC({
		template = BaseZombie,
		name = "Zombie_" .. id,
		parent = zombiesFolder,
		spawnCFrame = spawnCFrame,
		needsMeasurePath = true, -- pathAwareDistance/getPathLength compare candidates by real path length
		registry = BaseZombieService._zombies,
		onDied = function(deadState)
			log(deadState, "DIED")
			if CoinsService then
				CoinsService.DropCoins(deadState.root.Position, CoinsConfig.ZOMBIE_KILL_REWARD, deadState.model)
			end
			if MatchStatsService then
				local killerUserId = deadState.humanoid:GetAttribute("LastAttackerUserId")
				local killer = killerUserId and Players:GetPlayerByUserId(killerUserId)
				if killer then
					MatchStatsService.RecordZombieKill(killer)
				end
			end
		end,
	})

	state.id = id
	state.mode = "WalkingToDome" -- corrected by the first think
	state.target = nil
	state.domeTargetPosition = nil
	state.thinkInterval = THINK_INTERVAL_MIN + math.random() * (THINK_INTERVAL_MAX - THINK_INTERVAL_MIN)

	for _, descendant in state.model:GetDescendants() do
		if descendant:IsA("BasePart") or descendant:IsA("MeshPart") then
			descendant.CollisionGroup = "Zombies"
		end
	end
	-- SimplePath errors (LimitReached fires often due to TIME_VARIANCE, hence verbose)
	state.trove:Connect(state.path.Error, function(errorType)
		logVerbose(state, "PATH error: " .. tostring(errorType))
	end)

	log(state, ("SPAWNED at %s (think every %.2fs)"):format(
		tostring(state.root.Position), state.thinkInterval))

	if AnimationService then
		-- Warm up both loops once (forces the tracks to load) then immediately
		-- silence them; the zombie's actual starting mode (WalkingToDome, a
		-- moving state) decides what's actually shown.
		AnimationService.Play(state.model, "ZombieIdle", true, Enum.AnimationPriority.Idle)
		AnimationService.Play(state.model, "ZombieWalk", true, Enum.AnimationPriority.Movement)
		AnimationService.Stop(state.model, "ZombieIdle")
		AnimationService.Stop(state.model, "ZombieWalk")
		AnimationService.Resume(state.model, "ZombieWalk")
	end

	pcall(think, state) -- set a correct initial state before the loop starts
	task.spawn(PathfindingAgent.RunLoop, state, think, locomote, state.thinkInterval, LOCOMOTION_STEP)

	return state.model
end

function BaseZombieService.RemoveZombie(model: Model)
	local state = BaseZombieService._zombies[model]
	if not state then
		return
	end
	log(state, "REMOVED")
	PathfindingAgent.DespawnNPC(state, BaseZombieService._zombies)
end

function BaseZombieService.RemoveAllZombies()
	local models = {}
	for model in BaseZombieService._zombies do
		table.insert(models, model)
	end
	for _, model in models do
		BaseZombieService.RemoveZombie(model)
	end
end

function BaseZombieService.Start(Services)
	CoinsService = Services.CoinsService
	AnimationService = Services.AnimationService
	MatchStatsService = Services.MatchStatsService
	DomeService = Services.DomeService
end

return BaseZombieService
