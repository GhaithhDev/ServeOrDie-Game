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
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local PathfindingService = game:GetService("PathfindingService")
local RunService = game:GetService("RunService")
local Players = game:GetService("Players")

--//Packages
local Packages = ReplicatedStorage.Shared.Packages
local SimplePath = require(Packages.SimplePath)
local Trove = require(Packages.Trove)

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

local AGENT_PARAMS = {
	AgentRadius = 2,
	AgentHeight = 5,
	AgentCanJump = true,
	AgentCanClimb = false,
	WaypointSpacing = 4,
}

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
local ARRIVE_EPSILON           = 2  -- treated as "arrived at dome point"

-- Horde safety valve: soft cap on heavy path computes per frame across ALL zombies.
local GLOBAL_COMPUTE_BUDGET = 8

-- Logging
local DEBUG         = true  -- master switch: state transitions, target switches, attacks, spawn/death
local DEBUG_VERBOSE = false -- per-tick chatter: LOS-steer vs pathfind, repaths, rate-limit errors

------------------------------------------------------------------------
-- GLOBAL COMPUTE BUDGET (soft, refilled each Heartbeat)
------------------------------------------------------------------------

local computeTokens = GLOBAL_COMPUTE_BUDGET
RunService.Heartbeat:Connect(function()
	computeTokens = GLOBAL_COMPUTE_BUDGET
end)

local function takeComputeToken(): boolean
	if computeTokens > 0 then
		computeTokens -= 1
		return true
	end
	return false
end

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
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude

	local exclude = { zombieModel }

	local zombiesFolder = workspace:FindFirstChild("Zombies")
	if zombiesFolder then
		table.insert(exclude, zombiesFolder)
	end

	local spawns = workspace:FindFirstChild("Spawns")
	local allies = spawns and spawns:FindFirstChild("Allies")
	if allies then
		table.insert(exclude, allies)
	end

	for _, plr in Players:GetPlayers() do
		if plr.Character then
			table.insert(exclude, plr.Character)
		end
	end

	params.FilterDescendantsInstances = exclude
	return params
end

local function hasLineOfSight(fromPos: Vector3, toPos: Vector3, params: RaycastParams): boolean
	local result = workspace:Raycast(fromPos, toPos - fromPos, params)
	return result == nil -- nothing solid (dome / world) in the way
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
	if hasLineOfSight(fromPos, targetPos, losParams) then
		return (targetPos - fromPos).Magnitude
	end
	if not takeComputeToken() then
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

local function stopPath(state)
	if state.path.Status == "Active" then
		pcall(function()
			state.path:Stop()
		end)
	end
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
	state.domeTargetPosition = toDome.Unit * domeApproachDist + pos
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
		elseif domeApproachDist <= ARRIVE_EPSILON then
			setMode(state, "AttackingDome", "arrived at dome point")
		elseif not bestTarget or (bestTarget and bestDist > STOP_CHASE_DISTANCE) then
			setMode(state, "WalkingToDome", bestTarget and ("dome closer than targets: %.1f <= %.1f"):format(domeDist, bestDist) or "no valid targets")
		end
	end

	logVerbose(state, ("THINK mode=%s candidates=%d bestDist=%.1f domeDist=%.1f"):format(
		state.mode, #candidates, bestDist, domeDist))
end

------------------------------------------------------------------------
-- LOCOMOTE: move / steer / attack (runs more often than think)
------------------------------------------------------------------------

-- Shared move helper: LOS clear -> steer straight (cheap, tracks moving targets);
-- LOS blocked -> SimplePath, recomputed only when stale or inactive.
local function moveToward(state, toPos: Vector3)
	local pos = state.root.Position
	local losParams = state._losParams or buildLosParams(state.model)

	if hasLineOfSight(pos, toPos, losParams) then
		if state.path.Status == "Active" then
			logVerbose(state, "LOS clear -> switching to direct steer (stopping path)")
		end
		stopPath(state)
		state.humanoid:MoveTo(toPos)
	else
		local moved = (toPos - (state.lastPathTarget or Vector3.zero)).Magnitude
		if state.path.Status ~= "Active" or moved > REPATH_DISTANCE then
			if takeComputeToken() then
				logVerbose(state, ("LOS blocked -> pathfinding (target drifted %.1f studs)"):format(moved))
				state.lastPathTarget = toPos
				pcall(function()
					state.path:Run(toPos)
				end)
			else
				logVerbose(state, "LOS blocked -> repath wanted but compute budget empty, holding current path")
			end
		end
	end
end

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
		moveToward(state, target.Position)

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
		if state.domeTargetPosition then
			moveToward(state, state.domeTargetPosition)
		end

	elseif state.mode == "AttackingDome" then
		stopPath(state)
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
-- PER-ZOMBIE AI LOOP
------------------------------------------------------------------------

local function runLoop(state)
	-- random phase so a wave spawned on the same frame doesn't think in lockstep
	state._lastThink = os.clock() - math.random() * state.thinkInterval

	while state._alive do
		if not state.model.Parent then
			break
		end

		local now = os.clock()
		if now - state._lastThink >= state.thinkInterval then
			state._lastThink = now
			local ok, err = pcall(think, state)
			if not ok then
				warn("[Zombie] think error:", err)
			end
		end

		local ok2, err2 = pcall(locomote, state)
		if not ok2 then
			warn("[Zombie] locomote error:", err2)
		end

		task.wait(LOCOMOTION_STEP)
	end
end

------------------------------------------------------------------------
-- SERVICE
------------------------------------------------------------------------

local BaseZombieService = {}
BaseZombieService._zombies = {} -- [Model] = state

function BaseZombieService.AddZombie(spawnCFrame: CFrame?): Model
	local model = BaseZombie:Clone()

	nextZombieId += 1
	local id = nextZombieId
	model.Name = "Zombie_" .. id

	if not model.PrimaryPart then
		model.PrimaryPart = model:FindFirstChild("HumanoidRootPart") :: BasePart
	end

	local zombiesFolder = workspace:FindFirstChild("Zombies")
	if not zombiesFolder then
		zombiesFolder = Instance.new("Folder")
		zombiesFolder.Name = "Zombies"
		zombiesFolder.Parent = workspace
	end
	model.Parent = zombiesFolder

	if spawnCFrame then
		model:PivotTo(spawnCFrame)
	end

	local root = model.PrimaryPart
	pcall(function()
		root:SetNetworkOwner(nil) -- server-authoritative movement (SimplePath also does this on :Run)
	end)

	local trove = Trove.new()
	local path = SimplePath.new(model, AGENT_PARAMS)
	trove:Add(path)
	local measurePath = PathfindingService:CreatePath(AGENT_PARAMS)
	trove:Add(measurePath)

	local state = {
		model = model,
		id = id,
		tag = model.Name,
		humanoid = model:FindFirstChildOfClass("Humanoid"),
		root = root,
		path = path,
		measurePath = measurePath,
		trove = trove,

		mode = "WalkingToDome", -- corrected by the first think
		target = nil,
		domeTargetPosition = nil,
		lastPathTarget = nil,
		_losParams = nil,

		thinkInterval = THINK_INTERVAL_MIN + math.random() * (THINK_INTERVAL_MAX - THINK_INTERVAL_MIN),
		_alive = true,
	}

	-- in-progress path got obstructed -> force a fresh path next locomote step
	trove:Connect(path.Blocked, function()
		logVerbose(state, "PATH: blocked mid-route, forcing repath")
		state.lastPathTarget = nil
	end)

	-- SimplePath errors (LimitReached fires often due to TIME_VARIANCE, hence verbose)
	trove:Connect(path.Error, function(errorType)
		logVerbose(state, "PATH error: " .. tostring(errorType))
	end)

	-- self-cleanup on death
	if state.humanoid then
		trove:Connect(state.humanoid.Died, function()
			log(state, "DIED")
			if CoinsService then
				CoinsService.DropCoins(state.root.Position, CoinsConfig.ZOMBIE_KILL_REWARD, model)
			end
			if MatchStatsService then
				local killerUserId = state.humanoid:GetAttribute("LastAttackerUserId")
				local killer = killerUserId and Players:GetPlayerByUserId(killerUserId)
				if killer then
					MatchStatsService.RecordZombieKill(killer)
				end
			end
			BaseZombieService.RemoveZombie(model)
		end)
	end

	BaseZombieService._zombies[model] = state

	log(state, ("SPAWNED at %s (think every %.2fs)"):format(
		tostring(root.Position), state.thinkInterval))

	if AnimationService then
		-- Warm up both loops once (forces the tracks to load) then immediately
		-- silence them; the zombie's actual starting mode (WalkingToDome, a
		-- moving state) decides what's actually shown.
		AnimationService.Play(model, "ZombieIdle", true, Enum.AnimationPriority.Idle)
		AnimationService.Play(model, "ZombieWalk", true, Enum.AnimationPriority.Movement)
		AnimationService.Stop(model, "ZombieIdle")
		AnimationService.Stop(model, "ZombieWalk")
		AnimationService.Resume(model, "ZombieWalk")
	end

	pcall(think, state) -- set a correct initial state before the loop starts
	task.spawn(runLoop, state)

	return model
end

function BaseZombieService.RemoveZombie(model: Model)
	local state = BaseZombieService._zombies[model]
	if not state then
		return
	end
	state._alive = false
	BaseZombieService._zombies[model] = nil
	log(state, "REMOVED")
	state.trove:Destroy() -- destroys SimplePath, measurePath; disconnects events
	if model.Parent then
		model:Destroy()
	end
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
