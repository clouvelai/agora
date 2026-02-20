from __future__ import annotations
import math
import pybullet as p
import pybullet_data
from dataclasses import dataclass, field
from core.environments.koth.genome import CharacterGenome, GaitType


@dataclass
class CharacterState:
    """Snapshot of character state at a given tick."""
    position:     tuple[float, float, float]  # world (x, y, z)
    velocity:     tuple[float, float, float]
    on_hill:      bool
    hill_dist:    float   # meters to hill center
    energy_used:  float   # cumulative normalized energy [0,1]
    last_collision: bool  # collided with opponent this tick


@dataclass
class SimulationResult:
    """Outcome of one round simulation."""
    agent_a_control_ticks: int
    agent_b_control_ticks: int
    contested_ticks: int
    total_ticks: int
    agent_a_states: list[CharacterState]  # sampled every 10 ticks
    agent_b_states: list[CharacterState]
    events: list[dict]   # {"tick": N, "type": str, ...}


class PhysicsSimulation:
    """
    Runs one KotH round for two characters.

    Usage:
        sim = PhysicsSimulation(genome_a, genome_b, terrain_layout)
        result = sim.run(duration_ticks=3600)
        sim.close()
    """

    PHYSICS_TIMESTEP = 1.0 / 60.0   # 60 Hz
    GRAVITY = (0, 0, -9.81)

    def __init__(self, genome_a: CharacterGenome, genome_b: CharacterGenome, terrain):
        self._genome_a = genome_a
        self._genome_b = genome_b
        self._terrain = terrain
        self._physics_id = None  # initialized in _setup()

    def _setup(self) -> None:
        """Initialize PyBullet, load terrain, spawn characters."""
        self._physics_id = p.connect(p.DIRECT)  # headless
        p.setAdditionalSearchPath(
            pybullet_data.getDataPath(),
            physicsClientId=self._physics_id,
        )
        p.setGravity(
            *self.GRAVITY,
            physicsClientId=self._physics_id,
        )
        p.setTimeStep(
            self.PHYSICS_TIMESTEP,
            physicsClientId=self._physics_id,
        )

        # Load ground plane
        p.loadURDF("plane.urdf", physicsClientId=self._physics_id)

        # Spawn characters at their terrain spawn points
        self._body_a = self._spawn_character(
            self._genome_a,
            x=self._terrain.spawn_a[0],
            z=self._terrain.spawn_a[1],
        )
        self._body_b = self._spawn_character(
            self._genome_b,
            x=self._terrain.spawn_b[0],
            z=self._terrain.spawn_b[1],
        )

        # Load obstacles
        self._obstacles = self._load_obstacles()

    def _spawn_character(self, genome: CharacterGenome, x: float, z: float) -> int:
        """
        Create a character body from genome parameters.
        Returns PyBullet body ID.

        For MVP: use a simple multi-sphere approximation.
        - Main body: sphere of radius 0.4m, mass = sum of limb masses * 10kg
        - Limbs: smaller spheres attached via constraints
        - joint_stiffness -> constraint max force
        """
        total_mass = 10.0  # kg base
        body_id = p.createMultiBody(
            baseMass=total_mass,
            baseCollisionShapeIndex=p.createCollisionShape(
                p.GEOM_SPHERE, radius=0.4,
                physicsClientId=self._physics_id,
            ),
            basePosition=[x, z, 0.5],
            physicsClientId=self._physics_id,
        )
        return body_id

    def _load_obstacles(self) -> list[int]:
        obstacle_ids = []
        for obs in self._terrain.obstacles:
            half = [obs.width / 2, obs.height / 2, obs.depth / 2]
            shape = p.createCollisionShape(
                p.GEOM_BOX, halfExtents=half,
                physicsClientId=self._physics_id,
            )
            body = p.createMultiBody(
                baseMass=0,  # static
                baseCollisionShapeIndex=shape,
                basePosition=[obs.x, obs.z, obs.height / 2],
                physicsClientId=self._physics_id,
            )
            obstacle_ids.append(body)
        return obstacle_ids

    def _apply_locomotion(self, body_id: int, genome: CharacterGenome,
                          target_x: float, target_z: float,
                          speed_mult: float, anchored: bool) -> float:
        """
        PD controller: apply force toward target position.
        Returns energy consumed this tick (normalized 0-1).
        """
        if anchored:
            return 0.0

        pos, _ = p.getBasePositionAndOrientation(
            body_id, physicsClientId=self._physics_id,
        )
        dx = target_x - pos[0]
        dy = target_z - pos[1]  # terrain z maps to PyBullet Y
        dist = math.sqrt(dx * dx + dy * dy)

        if dist < 0.1:
            return 0.0

        # Scale force by genome speed parameter and speed_mult from skills
        max_force = genome.locomotion.speed * speed_mult * 80.0  # Newtons
        fx = (dx / dist) * max_force
        fy = (dy / dist) * max_force

        p.applyExternalForce(
            body_id, -1, [fx, fy, 0], [0, 0, 0], p.WORLD_FRAME,
            physicsClientId=self._physics_id,
        )
        return min(1.0, max_force / 80.0)

    def _get_character_state(self, body_id: int, opponent_id: int,
                             hill) -> CharacterState:
        pos, _ = p.getBasePositionAndOrientation(
            body_id, physicsClientId=self._physics_id,
        )
        vel, _ = p.getBaseVelocity(
            body_id, physicsClientId=self._physics_id,
        )

        hill_dx = pos[0] - hill.center_x
        hill_dy = pos[1] - hill.center_z  # terrain z maps to PyBullet Y
        hill_dist = math.sqrt(hill_dx ** 2 + hill_dy ** 2)
        on_hill = hill_dist <= hill.radius

        contacts = p.getContactPoints(
            body_id, opponent_id,
            physicsClientId=self._physics_id,
        )
        collision = len(contacts) > 0

        return CharacterState(
            position=(pos[0], pos[1], pos[2]),
            velocity=(vel[0], vel[1], vel[2]),
            on_hill=on_hill,
            hill_dist=hill_dist,
            energy_used=0.0,
            last_collision=collision,
        )

    def run(self, duration_ticks: int = 3600) -> SimulationResult:
        """Run the simulation for duration_ticks ticks. Returns results."""
        self._setup()

        from core.environments.koth.skills import SkillManager
        hill = self._terrain.hill

        sm_a = SkillManager(
            "agent-a",
            [s.value if s else None for s in self._genome_a.skills],
        )
        sm_b = SkillManager(
            "agent-b",
            [s.value if s else None for s in self._genome_b.skills],
        )

        control_a = control_b = contested = 0
        states_a: list[CharacterState] = []
        states_b: list[CharacterState] = []
        events: list[dict] = []

        for tick in range(duration_ticks):
            state_a = self._get_character_state(self._body_a, self._body_b, hill)
            state_b = self._get_character_state(self._body_b, self._body_a, hill)

            opp_dist_a = math.sqrt(
                (state_a.position[0] - state_b.position[0]) ** 2
                + (state_a.position[1] - state_b.position[1]) ** 2
            )

            # Fire skills
            effects_a = sm_a.tick(
                state_a.on_hill,
                state_a.on_hill and state_b.on_hill,
                opp_dist_a,
                state_a.last_collision,
            )
            effects_b = sm_b.tick(
                state_b.on_hill,
                state_b.on_hill and state_a.on_hill,
                opp_dist_a,
                state_b.last_collision,
            )

            for eff in effects_a:
                if tick % 60 == 0:
                    events.append({
                        "tick": tick, "type": "skill_activated", "agent": "a",
                    })

            # Apply knockback from effects
            for eff in effects_a:
                if eff.knockback_force > 0:
                    pos_b, _ = p.getBasePositionAndOrientation(
                        self._body_b, physicsClientId=self._physics_id,
                    )
                    pos_a, _ = p.getBasePositionAndOrientation(
                        self._body_a, physicsClientId=self._physics_id,
                    )
                    dx = pos_b[0] - pos_a[0]
                    dy = pos_b[1] - pos_a[1]
                    dist = max(0.1, math.sqrt(dx * dx + dy * dy))
                    p.applyExternalForce(
                        self._body_b, -1,
                        [eff.knockback_force * dx / dist,
                         eff.knockback_force * dy / dist, 0],
                        [0, 0, 0], p.WORLD_FRAME,
                        physicsClientId=self._physics_id,
                    )

            for eff in effects_b:
                if eff.knockback_force > 0:
                    pos_a, _ = p.getBasePositionAndOrientation(
                        self._body_a, physicsClientId=self._physics_id,
                    )
                    pos_b, _ = p.getBasePositionAndOrientation(
                        self._body_b, physicsClientId=self._physics_id,
                    )
                    dx = pos_a[0] - pos_b[0]
                    dy = pos_a[1] - pos_b[1]
                    dist = max(0.1, math.sqrt(dx * dx + dy * dy))
                    p.applyExternalForce(
                        self._body_a, -1,
                        [eff.knockback_force * dx / dist,
                         eff.knockback_force * dy / dist, 0],
                        [0, 0, 0], p.WORLD_FRAME,
                        physicsClientId=self._physics_id,
                    )

            # Apply locomotion
            mods_a = sm_a.get_active_modifiers()
            mods_b = sm_b.get_active_modifiers()

            self._apply_locomotion(
                self._body_a, self._genome_a,
                hill.center_x, hill.center_z,
                mods_a.speed_multiplier, mods_a.anchor_agent,
            )
            self._apply_locomotion(
                self._body_b, self._genome_b,
                hill.center_x, hill.center_z,
                mods_b.speed_multiplier, mods_b.anchor_agent,
            )

            p.stepSimulation(physicsClientId=self._physics_id)

            # Score hill control
            if state_a.on_hill and not state_b.on_hill:
                control_a += 1
            elif state_b.on_hill and not state_a.on_hill:
                control_b += 1
            elif state_a.on_hill and state_b.on_hill:
                contested += 1

            # Sample states every 10 ticks
            if tick % 10 == 0:
                states_a.append(state_a)
                states_b.append(state_b)

        self.close()
        return SimulationResult(
            agent_a_control_ticks=control_a,
            agent_b_control_ticks=control_b,
            contested_ticks=contested,
            total_ticks=duration_ticks,
            agent_a_states=states_a,
            agent_b_states=states_b,
            events=events,
        )

    def close(self) -> None:
        if self._physics_id is not None:
            try:
                p.disconnect(self._physics_id)
            except Exception:
                pass
            self._physics_id = None
