"use strict";
// Only these synthetic IDs are used for countermeasures: the SDK does not promise a corresponding action.
const scenarios = {
  normal: "正常飞行",
  tour: "连续演练",
  sink: "低空急降",
  alert: "导弹来袭",
  damage: "后盾受损",
  recharge: "护盾恢复",
  outage: "供电异常",
  dual: "双面护盾",
  bubble: "单面护盾",
  landing: "进近着陆",
  align: "量子校准",
  travel: "量子航行",
  turret: "炮塔席",
  away: "离座探索",
  down: "角色倒地",
  dead: "角色死亡",
  revive: "角色重生",
  menu: "主菜单",
  partial: "部分缺失",
  lost: "遥测断流",
};
const buttons = {
  v_toggle_landing_system: ["起落架", "gear"],
  v_lights: ["外部灯光", "lights"],
  v_light_amplification_toggle: ["夜视增强", "night"],
  v_toggle_all_doors: ["舱门", "doors"],
  v_ifcs_vector_decoupling_toggle: ["耦合模式", "coupled"],
  demo_cruise: ["巡航控制", "cruise"],
  v_ifcs_speed_limiter_toggle: ["速度限制", "limit"],
  v_ifcs_toggle_gforce_safety: ["过载保护", "gsafe"],
  v_power_toggle_thrusters: ["引擎", "engines"],
  v_power_toggle_weapons: ["武器", "weapons"],
  v_power_toggle_shields: ["护盾", "shield_generators"],
  v_power_toggle: ["总电源", "powerplants"],
  demo_decoy: ["诱饵弹", "decoy"],
  demo_noise: ["噪声场", "noise"],
  v_invoke_ping: ["扫描脉冲", "ping"],
  demo_lock: ["门锁", "lock"],
  v_lock_all_doors: ["锁门", "lock"],
  v_unlock_all_doors: ["解锁", "lock"],
};
const mk2Catalog =
  typeof document === "undefined"
    ? require("../../../packages/action-catalog/catalog.json")
    : JSON.parse(document.getElementById("catalog").textContent);
// Only explicit switch bindings can resolve to a local quick key. Never extend the live action list.
const mk2Bindings = new Map();
for (const [key, control] of Object.entries(mk2Catalog.controls)) {
  if (!control.toggle || buttons[control.toggle]?.[1] !== key) continue;
  for (const [id, target] of [
    [control.toggle, null],
    [control.setOn, true],
    [control.setOff, false],
  ]) {
    const action = mk2Catalog.actions[id];
    if (id && action?.feedback === key && !action.holdable && !action.holdToConfirm)
      mk2Bindings.set(id, { key, target, toggle: control.toggle });
  }
}
// Each stage supplies synthetic observations only. No input or RPC is scheduled.
const tour = [
  ["normal", 6],
  ["alert", 6],
  ["damage", 5],
  ["recharge", 10],
  ["align", 15],
  ["travel", 36],
  ["landing", 24],
  ["away", 0],
];
class Demo {
  stage = -1;
  get touring() {
    return this.stage >= 0 && this.stage < tour.length - 1;
  }
  get remaining() {
    return this.touring ? tour[this.stage][1] - (this.t - this.since) : 0;
  }
  get scriptedLanding() {
    return this.scene === "landing" || this.scene === "sink";
  }
  constructor() {
    this.start = Date.now() - 61000;
    this.t = 0;
    this.ready = 0;
    this.since = 0;
    this.scene = "normal";
    this.events = [];
    this.values = {
      ...Object.fromEntries(Object.entries(mk2Catalog.controls).map(([key, c]) => [key, c.initial])),
      doors: false,
      lock: true,
      limit: true,
      engines: true,
      weapons: true,
      shield_generators: true,
      powerplants: true,
      decoy: mk2Catalog.stores.decoy.capacity,
      noise: mk2Catalog.stores.noise.capacity,
    };
    this.actions = Object.keys(buttons)
      .slice(0, 16)
      .map((action_name) => ({ action_name, holdable: action_name === "v_invoke_ping" }));
  }
  select(scene) {
    if (!Object.hasOwn(scenarios, scene)) return;
    this.stage = scene === "tour" ? 0 : -1;
    this.enter(this.touring ? tour[0][0] : scene);
  }
  enter(scene) {
    this.since = this.t;
    if (scene === this.scene) return;
    const code = { down: 6, dead: 2, revive: 5, away: 4, turret: 3 }[scene];
    if (["dead", "down"].includes(this.scene) && !["dead", "down", "revive", "menu"].includes(scene))
      this.events.push({ type: 5 });
    if (code) this.events.push({ type: code });
    else if (["away", "turret", "revive"].includes(this.scene) && scene !== "menu")
      this.events.push({ type: 3 });
    if (scene === "lost") this.events = [];
    this.scene = scene;
  }
  get manualPilot() {
    return (
      !this.touring &&
      !this.scriptedLanding &&
      !["lost", "menu", "down", "dead", "away", "turret", "revive"].includes(this.scene)
    );
  }
  mk2State(id) {
    const binding = mk2Bindings.get(id);
    if (!this.manualPilot || !binding) return null;
    const { key, target, toggle } = binding;
    const active = this.values[key];
    return {
      toggle,
      active,
      enabled: target !== active,
      status: mk2Catalog.controls[key].states[Number(active)],
    };
  }
  pressMk2(id, now) {
    const state = this.mk2State(id);
    // Resolve set-on/off only if a change is needed, then reuse the quick key's cooldown.
    return !!state?.enabled && this.trigger(state.toggle, 0, now) === 1;
  }
  trigger(name, hold, now) {
    if (!this.manualPilot) return 7;
    const item = this.actions.find((a) => a.action_name === name);
    if (!item) return 2;
    if (hold && (!item.holdable || hold > 10000 || hold < 0)) return 6;
    if (!Number.isFinite(now) || now < this.ready) return 4;
    const k = buttons[name][1];
    if (["noise", "decoy"].includes(k)) {
      if (!this.values[k] || (k === "noise" && this.scene === "partial")) return 7;
      this.values[k]--;
    } else if (k !== "ping") this.values[k] = !this.values[k];
    this.ready = now + Math.max(hold, 1000);
    return 1;
  }
  next() {
    if (this.touring && this.remaining === 0) {
      this.stage++;
      this.enter(tour[this.stage][0]);
    }
    const c = this.scene,
      z = this.values,
      t = ++this.t,
      elapsed = t - this.since,
      time = this.start + t * 1000;
    if (c === "lost") return null;
    const partial = c === "partial",
      // The impact overlaps the last missile indication while the shield debounce resolves.
      hazard = c === "alert" || (this.touring && c === "damage" && elapsed === 1),
      damage = c === "damage",
      trip = c === "travel",
      align = c === "align",
      landing = this.scriptedLanding || (!this.touring && z.gear);
    // Short final: a parabolic flare over 20 seconds. The sink exercise arrests descent and climbs away.
    const left = Math.max(0, 21 - elapsed);
    const landed = c === "landing" && left === 0;
    const goAround = c === "sink";
    const height = goAround
      ? elapsed <= 5
        ? 34 - 6 * elapsed
        : Math.min(36, 4 + 4 * (elapsed - 5))
      : 0.12 * left ** 2;
    const vertical = goAround ? (elapsed <= 5 ? -6 : elapsed <= 13 ? 4 : 0) : landed ? 0 : -0.24 * left;
    const arrived = this.stage >= 0 && (c === "landing" || c === "away" || (trip && elapsed >= 35));
    const seated = !["away", "down", "dead", "revive"].includes(c),
      turret = c === "turret";
    const loc = (display_name) => ({ display_name }),
      gauge = (current) => ({ current, max: 100 }),
      setting = (active) => ({ active, enabled: true });
    const frame = {
      header: { sequence: t, game_time_unix_ms: time },
      events: { events: this.events.splice(0) },
      game: {
        state: c === "menu" ? 1 : 3,
        menu_open: false,
        debug: partial
          ? null
          : {
              fps: 84 + Math.round(6 * Math.sin(t)),
              frame_time_ms: 12,
              main_thread_ms: 8.6,
              render_thread_ms: 5.1,
              gpu_ms: 10.8,
              vram: { used_mb: 8784, budget_mb: 12288 },
              network: {
                ping_ms: 42,
                packet_loss_percent: 0.2,
                bits_per_second_in: 481920,
                bits_per_second_out: 92000,
              },
              server: { fps: 28, hitch_count: 3 },
              shard_name: "SIM · STANTON 07",
            },
      },
    };
    if (c === "menu") return frame;
    frame.actor = {
      state: {
        locomotion: seated ? 3 : 1,
        seat_name: !seated ? "" : turret ? "背部炮塔" : "驾驶席",
        crew_role: seated ? (turret ? 2 : 1) : 0,
        player_name: "VEGA-01",
        uec_balance: "182740",
        crime_stat: 0,
        location: {
          hierarchy: arrived
            ? [loc("斯坦顿"), loc("十字军"), loc("奥丽森")]
            : [loc("斯坦顿"), loc("微科星"), loc("新巴贝奇")],
          jurisdiction: loc(arrived ? "十字军工业" : "微科技术"),
          armistice_zone: !seated,
        },
        tracked_contract: {
          revision: 1,
          details: {
            title: "低温医疗物资转运",
            giver_name: "星港物流中心",
            current_objective: { text: "将剩余两箱医疗物资送至轨道站接收区" },
            objectives_completed: 3,
            objectives_total: 5,
            ends_at_unix_ms: this.start + 3600000,
          },
        },
      },
      vitals: {
        health: gauge(c === "dead" ? 0 : c === "down" ? 8 : 96),
        oxygen: gauge(c === "down" ? 19 : 98),
        hunger: gauge(78),
        thirst: gauge(64),
        heart_rate: Math.round(82 + 7 * Math.sin(t / 5) + 4 * Math.cos(t * 1.7)),
        body_temperature: gauge(36.7),
        gravity: 1,
        pressure: 0.96,
        intoxication_level: 0,
      },
      environment: {
        external_temperature: -19.2,
        ambient_radiation_rate: 0.02,
        breathable_atmosphere: c !== "down",
      },
    };
    if (!seated) return frame;
    if (turret) frame.turret = { light_amplification: false };
    const faces =
      c === "bubble"
        ? [0.92]
        : c === "dual"
          ? [0.91, 0.75]
          : [0.98, damage ? 0.13 : c === "recharge" ? Math.min(1, 0.13 + elapsed * 0.03) : 0.76, 0.94, 0.88];
    const power = {
      powerplants: z.powerplants,
      engines: z.engines,
      weapons: c !== "outage" && z.weapons,
      coolers: true,
      life_support: true,
      gravity_generators: true,
      sensors: true,
      shield_generators: z.shield_generators,
      shield_emitters: true,
    };
    const eta = 35 - elapsed;
    const speed = this.scriptedLanding
      ? goAround
        ? 28
        : 1.4 * left
      : landing
        ? 38
        : z.cruise
          ? (this.speed ?? 160)
          : Math.round(
              174 +
                42 * Math.sin(t / 6) +
                19 * Math.sin(t / 2.4) +
                10 * Math.cos(t / 1.2) +
                5 * Math.sin(t * 3),
            );
    this.speed = speed;
    frame.vehicle = {
      state: {
        name: c === "dual" ? "夜枭 · II" : c === "bubble" ? "惊鸿 · I" : "苍隼 VX-07",
        class_name: ["dual", "bubble"].includes(c) ? c : "VX07",
        master_mode: { mode: trip || align ? 1 : 2 },
        lights_enabled: z.lights,
        doors: { open_state: z.doors ? 1 : 2, lock_state: z.lock ? 2 : 1 },
        health:
          damage || (this.touring && this.stage >= tour.findIndex(([scene]) => scene === "damage"))
            ? 0.78
            : 0.96,
        shields: { faces, level: faces.reduce((a, b) => a + b) / faces.length },
        power,
        annunciators: partial
          ? null
          : {
              pwr: 1,
              wpn: power.weapons ? 1 : 5,
              thr: 1,
              shld: damage ? 5 : 1,
              cool: 1,
              qdrv: 1,
              radr: 1,
              prox: goAround && height <= 12 ? 3 : 1,
              hit: damage ? 5 : 1,
              misl: hazard ? 5 : 1,
            },
        flight: {
          state: { is_landed: landed, gear: c === "landing" && elapsed <= 2 ? 2 : landing ? 3 : 1 },
          settings: {
            ifcs_coupled: setting(z.coupled),
            ifcs_g_safe: setting(z.gsafe),
            ifcs_cruise_mode: setting(z.cruise),
            ifcs_speed_limiter: setting(z.limit),
            flight_light_amplification: z.night,
          },
          instruments: {
            speed,
            heading: this.scriptedLanding ? 110 : 112 + 30 * Math.sin(t / 19),
            radar_altitude: this.scriptedLanding ? height : landing ? 32 : 2430 + 220 * Math.cos(t / 12),
            altitude: this.scriptedLanding ? 1260 + height : partial ? null : 12400 + 180 * Math.sin(t / 10),
            vertical_speed_indicator: this.scriptedLanding ? vertical : landing ? -2.4 : 18 * Math.cos(t / 10),
            g_meter: gauge(this.scriptedLanding ? 1 : 2.5 + Math.sin(t / 3) + 0.65 * Math.cos(t / 1.4)),
            atmospheric_density: 0.18,
            hydrogen_fuel: Math.max(0.3, 0.85 - t / 8000),
            quantum_fuel: partial ? null : arrived ? 0.61 : 0.68 - (trip ? Math.min(elapsed, 35) * 0.002 : 0),
            boost: { reserves: 0.89 + 0.08 * Math.cos(t / 8) },
          },
        },
        quantum_travel: {
          state: align ? 3 : trip ? (eta > 0 ? 4 : 5) : 2,
          spool_ratio: align ? Math.min(1, elapsed / 12) : trip ? 1 : 0,
          calibration_ratio: align ? Math.min(1, elapsed / 15) : trip ? 1 : 0,
          destination: align || (trip && eta > 0) ? loc("奥丽森") : null,
          eta_seconds: trip && eta > 0 ? eta : null,
          remaining_distance_m: trip && eta > 0 ? eta * 87000000 : null,
        },
      },
    };
    const pod = [{ type: 1, amount: z.decoy }];
    if (!partial) pod.push({ type: 2, amount: z.noise });
    frame.weapons = {
      preset_name: "齐射组 A",
      countermeasures: pod,
      weapons: ["脉冲中继炮 · 左", "脉冲中继炮 · 右", "机鼻加农炮"].map((name, j) => ({
        name,
        is_powered: power.weapons,
        ready_to_fire: power.weapons && j !== 2,
        contained_in_preset: j !== 2,
      })),
    };
    const axis = { resistance: 0.34, damping: 0.26 },
      axes = { x: axis, y: axis, z: axis };
    frame.force_feedback = { linear: axes, angular: axes, gunfire: 0, stick_shaker: damage ? 0.55 : 0 };
    return frame;
  }
}
if (typeof module !== "undefined") module.exports = { Demo, scenarios, buttons };
